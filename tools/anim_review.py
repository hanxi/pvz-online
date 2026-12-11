#!/opt/homebrew/bin/python3.14
"""骨骼动画审核工具：把 gen/rigs/*.lua 离线逐帧渲染成图，并自动挑出可疑帧。

用途
----
1) 人工审核：build/review/index.html 汇总所有实体/状态，viewer.html 可逐帧播放，
   对照接触表（sheet）肉眼确认动作是否连贯、部件是否脱节。
2) Agent 审核：report.json / report.md 给出每个状态的可疑帧、指标数值与截图路径，
   `--check` 模式下发现可疑项时以退出码 1 结束，可直接接进 CI 或让 agent 读报告。

渲染语义与运行时一致（tools/anim_review.lua 逐帧导出 src/view/rig.lua 的绘制参数）：
部件树世界变换、根节点作锚点、pivot、非均匀缩放走 ext 材质的 per-axis 几何缩放、
显隐沿父链传播、绘制顺序按 sortingOrder。

用法
----
    python3.14 tools/anim_review.py [Key ...] [--fps 20] [--zoom 3]
                                   [--states idle,walk] [--check]
                                   [--hole-max 200] [--jump-px 6] [--out build/review]

输出（默认 build/review/）
--------------------------
    index.html                 总入口（各实体/状态一览 + 可疑计数）
    <Key>/viewer.html          逐帧播放器（可跳可疑帧、显示指标）
    <Key>/<state>/sheet.png    接触表（带帧号）
    <Key>/<state>/f000.png …   单帧（已按状态统一裁剪，可直接 diff）
    <Key>/<state>/suspect_*.png 标注了问题位置的可疑帧
    report.json / report.md    机器可读 / 人读报告
"""
import argparse
import json
import math
import os
import subprocess
import sys
from datetime import datetime
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
PARTS_DIR = ROOT / "build/parts"
SRC_PARTS_DIR = ROOT / "assets/anim-parts"   # 原始部件贴图（atlas_plan 会再按屏占比裁一份进 battle.dl）

# 留白用打包侧的同一份实现：gen/rigs 的 w/h 里已经含了那 2px，
# 离线工具必须复刻同样的像素，否则会与图集差 2px（历史踩点：f 因子漏乘同理）。
sys.path.insert(0, str(Path(__file__).resolve().parent))
from atlas_plan import pad_image  # noqa: E402
DEFAULT_OUT = ROOT / "build/review"
BG = (34, 40, 32, 255)          # 展示用底色（深草绿），接近战斗场景
ALPHA_ON = 64                   # alpha >= 该值视为不透明（部件边缘有抗锯齿）
LUAS = [ROOT / "build/bin/lua", ROOT / "3rd/soluna/bin/macos/release/lua",
        Path(os.environ.get("LUA", "lua"))]


# ---------------------------------------------------------------- 导出与解析

def find_lua():
    for cand in LUAS:
        if cand.is_absolute():
            if cand.exists():
                return str(cand)
        else:
            from shutil import which
            p = which(str(cand))
            if p:
                return p
    return None


def run_dump(args, state_filter):
    lua = find_lua()
    if not lua:
        sys.exit("找不到 lua（make host-lua，或 PATH 里的 lua）")
    cmd = [lua, "tools/anim_review.lua", "--fps", str(args.fps)]
    if state_filter:
        cmd += ["--states", ",".join(state_filter)]
    cmd += args.keys
    proc = subprocess.run(cmd, cwd=str(ROOT), capture_output=True, text=True)
    if proc.returncode != 0:
        sys.exit("anim_review.lua 失败:\n" + proc.stderr)
    if proc.stderr.strip():
        print(proc.stderr.strip(), file=sys.stderr)
    return proc.stdout


def parse_dump(text):
    rigs = {}
    cur = None
    for line in text.splitlines():
        if not line:
            continue
        f = line.split("\t")
        kind = f[0]
        if kind == "RIG":
            key, rkind, height, foot, unit = f[1], f[2], float(f[3]), float(f[4]), float(f[5])
            cur = rigs.setdefault(key, {"key": key, "kind": rkind, "height": height,
                                        "foot": foot, "unit": unit, "states": {}})
        elif kind == "STATE" and cur:
            cur["states"][f[2]] = {"clip": f[3], "len": float(f[4]), "frames": []}
        elif kind == "FRAME" and cur:
            cur["_state"] = cur["states"][f[2]]
            cur["_state"]["frames"].append({"f": int(f[3]), "t": float(f[4]), "parts": []})
        elif kind == "PART" and cur:
            fr = cur["_state"]["frames"][-1]
            fr["parts"].append({
                "i": int(f[1]), "name": f[2], "sid": int(f[3]), "order": int(f[4]),
                "cx": float(f[5]), "cy": float(f[6]), "r": float(f[7]), "ls": float(f[8]),
                "gx": float(f[9]), "gy": float(f[10]),
                "sw": int(f[11]), "sh": int(f[12]),
                "spx": float(f[13]), "spy": float(f[14]),
                "parent": int(f[15]) if len(f) > 15 else 0,
            })
    for rig in rigs.values():
        rig.pop("_state", None)
    return rigs


# ---------------------------------------------------------------- 光栅化

def part_affine(p, zoom, bx0, by0, quantize=False):
    """返回 (M, T)：输出像素 = T + M · 贴图像素。

    rig.lua 的绘制语义（y 向下）：先 pivot 偏移 (-spx*sw, -(1-spy)*sh)，
    乘几何缩放 S(gx,gy) 与层变换 ls·R(r)，再加锚点。

    quantize=True 时复刻运行时 clibs/pvzmat 的定点行为：非均匀部件的几何缩放
    按世界缩放取整到 1%（quant_scale），用于排查只在实机上出现的跳变。
    """
    cos, sin = math.cos(p["r"]), math.sin(p["r"])
    R = np.array([[cos, -sin], [sin, cos]])
    gx, gy = p["gx"], p["gy"]
    if quantize and (gx != 1.0 or gy != 1.0):
        gx = round(gx * 100) / 100.0
        gy = round(gy * 100) / 100.0
    S = np.diag([gx, gy])
    A = p["ls"] * R @ S
    off = np.array([-p["spx"] * p["sw"], -(1.0 - p["spy"]) * p["sh"]])
    T = np.array([p["cx"] - bx0, p["cy"] - by0]) + A @ off
    return zoom * A, zoom * T


def frame_bbox(frames, quantize=False):
    x0 = y0 = 1e9
    x1 = y1 = -1e9
    for fr in frames:
        for p in fr["parts"]:
            M, T = part_affine(p, 1.0, 0.0, 0.0, quantize)
            for ix, iy in ((0, 0), (p["sw"], 0), (0, p["sh"]), (p["sw"], p["sh"])):
                x, y = M @ (ix, iy) + T
                x0, y0 = min(x0, x), min(y0, y)
                x1, y1 = max(x1, x), max(y1, y)
    if x0 > x1:
        return 0.0, 0.0, 1.0, 1.0
    return x0, y0, x1, y1


def load_part_images(key, frames):
    cache = {}
    for fr in frames:
        for p in fr["parts"]:
            if p["sid"] in cache:
                continue
            # build/parts 是可选缓存；没有就直接读 assets/anim-parts 原图
            path = PARTS_DIR / key / (str(p["sid"]) + ".png")
            if not path.exists():
                path = SRC_PARTS_DIR / (str(p["sid"]) + ".webp")
            if not path.exists():
                sys.exit(f"缺少部件贴图 {PARTS_DIR / key}/*.png 与 {path}（先跑 make assets）")
            img = Image.open(path).convert("RGBA")
            # 统一压到元数据里的屏上像素尺寸（w,h），与运行时用的图集格子一致；
            # 其中四周各 pad 像素是 atlas_plan 留的白（或复制的边缘），这里同样要留
            pad = max(0, (p["sw"] - img.width) // 2)
            cw, ch = p["sw"] - 2 * pad, p["sh"] - 2 * pad
            if img.size != (cw, ch):
                img = img.resize((cw, ch), Image.LANCZOS)
            img = pad_image(img, pad)
            cache[p["sid"]] = img
    return cache


def render_frame(fr, images, zoom, bx0, by0, iw, ih, quantize=False, ss=1):
    """按绘制顺序合成一帧。ss>1 时先在 zoom·ss 下合成再做盒式降采样。

    为什么要超采样：两块相邻贴图在亚像素边界上各自只有部分覆盖，如果直接按
    非整数倍做双线性放大再合成，两边半透明像素凑不出 1，会凭空出现 1px 暗缝
    （曾被误当成“叶子裂缝”）。超采样后按面积平均，盖度相加为 1，缝就消失。
    """
    z = zoom * ss
    w, h = iw * ss, ih * ss
    canvas = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    for p in fr["parts"]:
        img = images[p["sid"]]
        M, T = part_affine(p, z, bx0, by0, quantize)
        inv = np.linalg.inv(M)
        data = (inv[0, 0], inv[0, 1], -inv[0, 0] * T[0] - inv[0, 1] * T[1],
                inv[1, 0], inv[1, 1], -inv[1, 0] * T[0] - inv[1, 1] * T[1])
        canvas.alpha_composite(img.transform((w, h), Image.AFFINE, data,
                                             resample=Image.BILINEAR))
    if ss > 1:
        canvas = canvas.resize((iw, ih), Image.BOX)
    return canvas


def part_masks(fr, images, bx0, by0, iw, ih, quantize=False):
    """每个部件单独渲染成设计分辨率（1x）的布尔遮罩，用于部件间的接缝检测。"""
    out = {}
    for p in fr["parts"]:
        img = images[p["sid"]]
        M, T = part_affine(p, 1.0, bx0, by0, quantize)
        inv = np.linalg.inv(M)
        data = (inv[0, 0], inv[0, 1], -inv[0, 0] * T[0] - inv[0, 1] * T[1],
                inv[1, 0], inv[1, 1], -inv[1, 0] * T[0] - inv[1, 1] * T[1])
        alpha = np.array(img.transform((iw, ih), Image.AFFINE, data,
                                       resample=Image.BILINEAR).getchannel("A"))
        mask = alpha >= ALPHA_ON
        if not mask.any():
            continue
        ys, xs = np.nonzero(mask)
        out[p["i"]] = (mask, [p["name"], int(xs.min()), int(ys.min()),
                               int(xs.max()) + 1, int(ys.max()) + 1])
    return out


def dilate(mask, r):
    out = mask.copy()
    for _ in range(r):
        g = out.copy()
        g[1:, :] |= out[:-1, :]
        g[:-1, :] |= out[1:, :]
        g[:, 1:] |= out[:, :-1]
        g[:, :-1] |= out[:, 1:]
        out = g
    return out


# ---------------------------------------------------------------- 指标分析

def transparent_holes(alpha, hole_max, zoom=1, min_area=2):
    """找出被不透明像素包围的**细长**透明块（= 部件之间的裂缝 / 空洞）。

    只保留“窄缝”：美术上花瓣之间、叶子之间的圆形镂空是背景可见区，不是 bug；
    裂缝的特征是宽度只有 1～3px、但有一定长度，所以用最小边长和填充率过滤。
    """
    opaque = (alpha >= ALPHA_ON)
    if opaque.all():
        return []
    h, w = alpha.shape
    # 外部透明区一定连通到画布边缘：从四角做一次形态学扩散即可标出“外部”
    outside = np.zeros((h, w), bool)
    free = ~opaque
    seed = np.zeros((h, w), bool)
    seed[0, :] = free[0, :]
    seed[-1, :] = free[-1, :]
    seed[:, 0] = free[:, 0]
    seed[:, -1] = free[:, -1]
    outside |= seed
    while True:
        grown = outside.copy()
        grown[1:, :] |= outside[:-1, :]
        grown[:-1, :] |= outside[1:, :]
        grown[:, 1:] |= outside[:, :-1]
        grown[:, :-1] |= outside[:, 1:]
        grown &= free
        if np.array_equal(grown, outside):
            break
        outside = grown
    holes_mask = free & ~outside
    if not holes_mask.any():
        return []
    # 逐个连通块（数量少、面积小）
    holes = []
    seen = np.zeros((h, w), bool)
    ys, xs = np.nonzero(holes_mask)
    for sy, sx in zip(ys, xs):
        if seen[sy, sx]:
            continue
        stack = [(sy, sx)]
        seen[sy, sx] = True
        pts = []
        while stack:
            y, x = stack.pop()
            pts.append((y, x))
            for ny, nx in ((y - 1, x), (y + 1, x), (y, x - 1), (y, x + 1)):
                if 0 <= ny < h and 0 <= nx < w and holes_mask[ny, nx] and not seen[ny, nx]:
                    seen[ny, nx] = True
                    stack.append((ny, nx))
        if len(pts) < 2:
            continue
        if len(pts) < min_area:
            continue
        py = [q[0] for q in pts]
        px = [q[1] for q in pts]
        x0, y0, x1, y1 = min(px), min(py), max(px), max(py)
        bw, bh = x1 - x0 + 1, y1 - y0 + 1
        thin = max(3, int(round(zoom * 1.5)))
        if min(bw, bh) > thin:
            continue                          # 圆形镂空（花瓣/叶子间露背景），不是裂缝
        # 细长裂缝：一个方向明显比另一个方向长（1px 宽的长条填充率也是 1，
        # 所以不能用填充率判断），且面积不能只是抗锯齿的小点子
        if max(bw, bh) < min(bw, bh) * 2.5:
            continue
        holes.append({
            "area": int(len(pts)),
            "x0": int(x0), "y0": int(y0), "x1": int(x1), "y1": int(y1),
            "cx": float(sum(px) / len(pts)), "cy": float(sum(py) / len(pts)),
        })
    holes.sort(key=lambda hh: -hh["area"])
    return [hh for hh in holes if hh["area"] <= hole_max]


def group_of(name):
    return name.rsplit("_", 1)[0] if name.rsplit("_", 1)[-1].isdigit() else name


def related_pairs(frames):
    """挑出可能互相拼接的部件对：父子、同名变体（_1/_2）、名字前缀关系。"""
    latest = {}
    for fr in frames:
        for p in fr["parts"]:
            latest[p["i"]] = p
    parent = {}
    for fr in frames:
        for p in fr["parts"]:
            parent[p["i"]] = p.get("parent")
    pairs = []
    idxs = sorted(latest)
    for a in range(len(idxs)):
        for b in range(a + 1, len(idxs)):
            i, j = idxs[a], idxs[b]
            na, nb = latest[i]["name"], latest[j]["name"]
            if (na.startswith(nb) or nb.startswith(na)
                    or group_of(na) == group_of(nb)
                    or parent.get(i) == j or parent.get(j) == i):
                pairs.append((i, j))
    return pairs


def contact_area(ma, ba, mb, bb):
    """两个部件遮罩的相邻/重叠像素数（一个膨胀 1px 后相交）。"""
    x0 = min(ba[1], bb[1]); y0 = min(ba[2], bb[2])
    x1 = max(ba[3], bb[3]); y1 = max(ba[4], bb[4])
    ca = ma[y0:y1, x0:x1]
    cb = mb[y0:y1, x0:x1]
    return int((dilate(ca, 1) & cb).sum())


def analyse_seams(frames, masks_per_frame, args):
    """接缝检测：原本相互重叠/相邻的部件，某一帧突然分开 → 视觉上就是一瞬裂缝。"""
    pairs = related_pairs(frames)
    suspects = []
    for i, j in pairs:
        series = []
        for idx, masks in enumerate(masks_per_frame):
            if i not in masks or j not in masks:
                series.append(None)
                continue
            series.append(contact_area(masks[i][0], masks[i][1], masks[j][0], masks[j][1]))
        vals = [v for v in series if v is not None]
        if len(vals) < 5:
            continue
        vals.sort()
        base = vals[len(vals) // 2]
        if base < 20:
            continue                      # 本来就不相接的部件对，没参考价值
        for idx, v in enumerate(series):
            if v is None or v >= base * args.seam_ratio:
                continue
            names = masks_per_frame[idx][i][1][0], masks_per_frame[idx][j][1][0]
            suspects.append({
                "kind": "seam", "frame": frames[idx]["f"],
                "t": round(frames[idx]["t"], 4),
                "detail": "%s ↔ %s 接触面积 %d（常态 %d）" % (names[0], names[1], v, base),
                "value": v, "part": names[0],
            })
    return suspects


def analyse_lines(frames, rgbs, zoom):
    """暗线闪现检测：叶片内部在某一帧突然多出一条深色线（两块贴图交界/描边穿帮）。

    与 hole 互补：裂缝不一定透明，也可能露出后面另一片叶子（仍是结实像素）。
    做法：找“四周被亮色叶片夹住的深色像素”，再用逐像素的时间中位数
    剥掉美术自带、长期存在的折痕线，只留一闪而过的。
    """
    if len(rgbs) < 5:
        return []
    arr = np.stack(rgbs).astype(np.int16)
    r, g, b = arr[..., 0], arr[..., 1], arr[..., 2]
    leaf = (g > 120) & (g > r + 40)
    dark = (r < 90) & (g < 110)
    reach = max(3, int(round(zoom * 1.5)))

    def shift(m, dx, dy):
        out = np.zeros_like(m)
        h, w = m.shape
        out[max(0, dy):h + min(0, dy), max(0, dx):w + min(0, dx)] = \
            m[max(0, -dy):h + min(0, -dy), max(0, -dx):w + min(0, -dx)]
        return out

    lines = []
    for i in range(len(rgbs)):
        L, D = leaf[i], dark[i]
        hl = D & shift(L, -reach, 0) & shift(L, reach, 0)
        vl = D & shift(L, 0, -reach) & shift(L, 0, reach)
        lines.append(hl | vl)
    lines = np.stack(lines)
    persist = lines.mean(axis=0) > 0.35          # 长期存在的 = 美术折痕
    counts = np.array([int((lines[i] & ~persist).sum()) for i in range(len(rgbs))])
    base = float(np.median(counts))
    limit = max(24, base * 4)
    out = []
    for i, n in enumerate(counts):
        if n <= limit:
            continue
        mask = lines[i] & ~persist
        ys, xs = np.nonzero(mask)
        out.append({
            "kind": "line", "frame": frames[i]["f"], "t": round(frames[i]["t"], 4),
            "detail": "叶片内闪现深色线 %d px（常态 %.0f）" % (n, base),
            "value": int(n),
            "boxes": [[int(xs.min()), int(ys.min()), int(xs.max()), int(ys.max())]],
        })
    return out


def analyse_state(key, state, frames, alphas, masks_per_frame, rgbs, args):
    """返回 (suspects, metrics)。suspects 里每项带帧号与原因，供报告/标注用。"""
    suspects = []
    metrics = {"frames": len(frames), "parts": 0, "max_jump_px": 0.0,
               "max_jump_part": None, "max_jump_frame": None,
               "max_scale_step": 0.0, "hole_frames": 0, "max_hole_area": 0}
    # 位移阈值是“每秒多少像素”，按采样帧率换算成每帧，避免换 fps 就变噪声
    jump_limit = args.jump_px * (60.0 / max(1.0, args.fps))

    # 1) 裂缝 / 空洞：逐帧统计，静态孔洞（多数帧都有）视为设计特性
    hole_per_frame = []
    for fr, alpha in zip(frames, alphas):
        holes = transparent_holes(alpha, args.hole_max, args.zoom, args.min_hole)
        hole_per_frame.append(holes)
        total = sum(hh["area"] for hh in holes)
        if total:
            metrics["hole_frames"] += 1
            metrics["max_hole_area"] = max(metrics["max_hole_area"], total)
    counts = [1 if hh else 0 for hh in hole_per_frame]
    static_holes = sum(counts) > len(counts) * 0.6 and len(counts) >= 4
    for idx, holes in enumerate(hole_per_frame):
        if not holes:
            continue
        fr = frames[idx]
        kinds = "hole"
        if static_holes:
            kinds = "hole_static"
        suspects.append({
            "kind": kinds, "frame": fr["f"], "t": round(fr["t"], 4),
            "detail": "透明裂缝 %d 处，最大 %d px²" % (len(holes), holes[0]["area"]),
            "value": sum(hh["area"] for hh in holes),
            "boxes": [[hh["x0"], hh["y0"], hh["x1"], hh["y1"]] for hh in holes[:4]],
        })

    # 2) 单帧跳变：跟踪部件 idx（同一部件在不同帧的绘制记录）
    tracks = {}
    for idx, fr in enumerate(frames):
        for p in fr["parts"]:
            tracks.setdefault(p["i"], []).append((idx, p))
    jumps = {}
    for i, seq in tracks.items():
        seq.sort()
        deltas = []
        for a, b in zip(seq, seq[1:]):
            pa, pb = a[1], b[1]
            if b[0] - a[0] > 2:        # 中间几帧不可见，不算连续帧跳变
                continue
            if pa["sid"] != pb["sid"] or pa["sw"] != pb["sw"]:
                continue               # 换图（尺寸/贴图变了）不算跳变
            d = math.hypot(pb["cx"] - pa["cx"], pb["cy"] - pa["cy"])
            # 有效尺寸用层缩放 × 几何缩放：均匀部件走 ls，非均匀部件走 ls·gx/gy
            wa, ha = pa["ls"] * pa["gx"] * pa["sw"], pa["ls"] * pa["gy"] * pa["sh"]
            wb, hb = pb["ls"] * pb["gx"] * pb["sw"], pb["ls"] * pb["gy"] * pb["sh"]
            ds = max(abs(wb - wa) / max(1e-6, wa), abs(hb - ha) / max(1e-6, ha))
            deltas.append((b[0], d, ds, pb["order"] != pa["order"]))
        metrics["parts"] = max(metrics["parts"], len(seq))
        if not deltas:
            continue
        ds_sorted = sorted(d for _, d, _, _ in deltas)
        median = ds_sorted[len(ds_sorted) // 2]
        for fidx, d, ds, reordered in deltas:
            if d > metrics["max_jump_px"]:
                metrics["max_jump_px"] = d
                metrics["max_jump_part"] = seq[0][1]["name"]
                metrics["max_jump_frame"] = frames[fidx]["f"]
            limit = max(jump_limit, median * 4.0)
            if d > limit or ds > args.scale_step:
                jumps.setdefault(fidx, []).append({
                    "part": seq[0][1]["name"], "dp": round(d, 2),
                    "ds": round(ds * 100, 1), "order": reordered,
                })
    for fidx, items in jumps.items():
        worst = max(items, key=lambda it: it["dp"])
        metrics["max_scale_step"] = max(metrics["max_scale_step"],
                                        max(it["ds"] for it in items))
        suspects.append({
            "kind": "jump", "frame": frames[fidx]["f"], "t": round(frames[fidx]["t"], 4),
            "detail": "%s 单帧位移 %.1fpx / 缩放变化 %.0f%%" % (
                worst["part"], worst["dp"], worst["ds"]),
            "value": worst["dp"], "part": worst["part"],
        })

    # 3) 显隐闪烁：同一部件在 3 帧内消失又出现
    for i, seq in tracks.items():
        idxs = [s[0] for s in seq]
        for a in range(len(idxs) - 1):
            gap = idxs[a + 1] - idxs[a]
            if 1 < gap <= 3:
                suspects.append({
                    "kind": "flicker", "frame": frames[idxs[a + 1]]["f"],
                    "t": round(frames[idxs[a + 1]]["t"], 4),
                    "detail": "%s 消失 %d 帧后重现" % (seq[a][1]["name"], gap - 1),
                    "value": gap, "part": seq[a][1]["name"],
                })

    # 4) 绘制顺序抖动
    reorder = {}
    for fr in frames:
        reorder.setdefault(fr["f"], {})
        for p in fr["parts"]:
            reorder[fr["f"]][p["i"]] = p["order"]
    prev = None
    flips = 0
    for fr in frames:
        cur = reorder[fr["f"]]
        if prev is not None:
            changed = [cur[k] != prev[k] for k in cur if k in prev]
            if any(changed):
                flips += 1
        prev = cur
    if flips > 2:
        suspects.append({
            "kind": "sort", "frame": None, "t": None,
            "detail": "绘制顺序在 %d 帧内被动画改写" % flips, "value": flips,
        })

    # 5) 接缝分离：原本相接的部件在某一帧分开（“一帧裂缝”这类问题）
    seam_sus = analyse_seams(frames, masks_per_frame, args)
    suspects.extend(seam_sus)
    metrics["seam_frames"] = len(seam_sus)

    # 6) 暗线闪现（裂缝不透明、只是露出后面另一块叶子/描边的情况）
    line_sus = analyse_lines(frames, rgbs, args.zoom)
    suspects.extend(line_sus)
    metrics["line_frames"] = len(line_sus)

    suspects.sort(key=lambda s: (s["frame"] is None, s["frame"] or 0))
    return suspects, metrics


# ---------------------------------------------------------------- 输出

def sheet(frames_img, cols, cell, labels):
    rows = (len(frames_img) + cols - 1) // cols
    out = Image.new("RGBA", (cols * cell[0], rows * cell[1]), BG)
    d = ImageDraw.Draw(out)
    for k, img in enumerate(frames_img):
        x = (k % cols) * cell[0]
        y = (k // cols) * cell[1]
        out.alpha_composite(img, (x, y))
        d.text((x + 4, y + 2), labels[k], fill=(210, 220, 190, 255))
        d.rectangle((x, y, x + cell[0] - 1, y + cell[1] - 1), outline=(60, 70, 58, 255))
    return out


def mark_suspect(img, sus):
    out = img.copy()
    d = ImageDraw.Draw(out)
    for box in sus.get("boxes") or []:
        x0, y0, x1, y1 = box
        d.rectangle((x0 - 6, y0 - 6, x1 + 6, y1 + 6), outline=(255, 40, 40, 255), width=2)
    d.rectangle((0, 0, out.width - 1, 18), fill=(0, 0, 0, 190))
    text = "f%s %s: %s" % (sus["frame"], sus["kind"], sus["detail"])
    d.text((4, 3), text, fill=(255, 210, 210, 255))
    return out


VIEWER_TMPL = """<!doctype html>
<html lang="zh-CN"><meta charset="utf-8">
<title>__KEY__ 动画审核</title>
<style>
 body{margin:0;background:#15170f;color:#d8dcc8;font:13px/1.5 -apple-system,sans-serif}
 header{padding:8px 12px;background:#20241a;border-bottom:1px solid #333a2b}
 h1{font-size:15px;margin:0 8px 0 0;display:inline}
 .row{display:flex;gap:8px;align-items:center;flex-wrap:wrap;margin:6px 0}
 select,button{background:#2b3122;color:#d8dcc8;border:1px solid #46503a;border-radius:4px;padding:3px 8px}
 button:hover{background:#39412c}
 #stage{display:flex;gap:12px;padding:10px 12px;align-items:flex-start}
 #frame{background:#22281c;border:1px solid #3a4430;image-rendering:pixelated}
 #side{min-width:280px;max-width:46vw}
 #meta{font-family:ui-monospace,monospace;font-size:12px;color:#aab394;white-space:pre-wrap}
 .sus{color:#ff8a8a;cursor:pointer}
 .sus:hover{text-decoration:underline}
 .ok{color:#8fd18f}
 input[type=range]{width:340px}
</style>
<header>
 <h1>__KEY__</h1><span id="kind"></span>
 <div class="row">
  <label>状态 <select id="state"></select></label>
  <button id="play">▶ 播放</button>
  <button id="prev">◀ 上一帧</button>
  <button id="next">下一帧 ▶</button>
  <label>速度 <select id="speed"><option>0.5</option><option selected>1</option><option>2</option><option>4</option></select></label>
  <label>放大 <select id="zoom"><option>1</option><option>2</option><option selected>3</option><option>4</option><option>6</option><option>8</option></select></label>
  <input type="range" id="slider" min="0" value="0">
  <span id="pos"></span>
 </div>
</header>
<div id="stage">
 <img id="frame" alt="frame">
 <div id="side">
  <div class="row"><b>指标</b></div>
  <div id="metrics"></div>
  <div class="row"><b>可疑项</b><span id="suscount"></span></div>
  <div id="suspects"></div>
 </div>
</div>
<script>
const DATA = __DATA__;
const $ = (id) => document.getElementById(id);
let state = Object.keys(DATA.states)[0], frame = 0, playing = false, timer = null, zoom = 3;
function st(){ return DATA.states[state]; }
function show(){
  const s = st(), fr = s.frames[frame];
  $('frame').src = fr.src;
  $('frame').style.width = fr.w ? (fr.w * zoom) + 'px' : '';
  $('slider').max = s.frames.length - 1;
  $('slider').value = frame;
  $('pos').textContent = `帧 ${frame+1}/${s.frames.length} · t=${fr.t.toFixed(3)}s`;
  const sus = s.suspects.filter(x => x.frame === fr.f);
  $('suscount').textContent = sus.length ? `（本帧 ${sus.length}）` : '';
  $('metrics').innerHTML = `<div id="meta">` + s.metrics.map(([k,v]) => `${k}: ${v}`).join('\\n') + `</div>`;
  $('suspects').innerHTML = s.suspects.length
    ? s.suspects.map(x => `<div class="sus" data-f="${x.frame ?? 0}">`
        + (x.frame === null ? '全局' : 'f' + x.frame) + ` ${x.kind}: ${x.detail}</div>`).join('')
    : '<div class="ok">无自动检出的可疑项</div>';
  document.querySelectorAll('.sus').forEach(el => el.onclick = () => { frame = +el.dataset.f; show(); });
}
function selectState(){
  $('state').innerHTML = Object.keys(DATA.states).map(k => `<option>${k}</option>`).join('');
  $('state').value = state;
  frame = 0; show();
}
$('state').onchange = e => { state = e.target.value; frame = 0; show(); };
$('zoom').onchange = e => { zoom = +e.target.value; show(); };
$('slider').oninput = e => { frame = +e.target.value; show(); };
$('prev').onclick = () => { frame = Math.max(0, frame - 1); show(); };
$('next').onclick = () => { frame = Math.min(st().frames.length - 1, frame + 1); show(); };
$('play').onclick = () => {
  playing = !playing;
  $('play').textContent = playing ? '❚❚ 暂停' : '▶ 播放';
  if (playing) tick(); else clearTimeout(timer);
};
function tick(){
  const s = st(), fps = DATA.fps * (+$('speed').value || 1);
  frame = (frame + 1) % s.frames.length; show();
  timer = setTimeout(tick, 1000 / fps);
}
document.onkeydown = e => {
  if (e.key === 'ArrowLeft') { frame = Math.max(0, frame-1); show(); }
  if (e.key === 'ArrowRight') { frame = Math.min(st().frames.length-1, frame+1); show(); }
  if (e.key === ' ') { e.preventDefault(); $('play').click(); }
};
selectState();
</script>
</html>
"""

INDEX_TMPL = """<!doctype html>
<html lang="zh-CN"><meta charset="utf-8">
<title>PVZ 骨骼动画审核</title>
<style>
 body{margin:0;background:#15170f;color:#d8dcc8;font:13px/1.55 -apple-system,sans-serif}
 header{padding:14px 18px;background:#20241a;border-bottom:1px solid #333a2b}
 h1{font-size:17px;margin:0 0 4px}
 .sub{color:#96a085;font-size:12px}
 section{padding:12px 18px;border-bottom:1px solid #262c1e}
 h2{font-size:14px;margin:0 0 8px}
 table{border-collapse:collapse;width:100%}
 td,th{text-align:left;padding:4px 10px 4px 0;vertical-align:top}
 th{color:#96a085;font-weight:500}
 img{max-width:100%;border:1px solid #333a2b;border-radius:4px;background:#1b1f16}
 a{color:#9fd08f}
 .bad{color:#ff8a8a}.ok{color:#8fd18f}
 .thumb{max-width:520px}
</style>
<header>
 <h1>骨骼动画审核</h1>
 <div class="sub">__GENERATED__ · 帧率 __FPS__ fps · __SUMMARY__ ·
  <a href="report.md">report.md</a> · <a href="report.json">report.json</a></div>
</header>
__BODY__
</html>
"""


def write_viewer(path, key, kind, states, fps):
    data = {"kind": kind, "fps": fps, "states": states}
    html = VIEWER_TMPL.replace("__KEY__", key).replace(
        "__DATA__", json.dumps(data, ensure_ascii=False))
    path.write_text(html, encoding="utf-8")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("keys", nargs="*")
    ap.add_argument("--fps", type=int, default=20, help="逐帧采样帧率（默认 20）")
    ap.add_argument("--zoom", type=int, default=3, help="渲染放大倍数（默认 3）")
    ap.add_argument("--ss", type=int, default=2,
                    help="超采样倍数（默认 2；接缝检测需要真实覆盖度，设 1 会凭空出 1px 暗缝）")
    ap.add_argument("--states", default="", help="只审核这些状态，逗号分隔")
    ap.add_argument("--check", action="store_true", help="只分析不落图（可疑项退出码 1）")
    ap.add_argument("--hole-max", type=int, default=200, help="裂缝面积上限 px²（默认 200）")
    ap.add_argument("--min-hole", type=int, default=8, help="裂缝最小面积（设备像素²）")
    ap.add_argument("--jump-px", type=float, default=6.0,
                    help="单帧位移阈值（60fps 下的设计像素，默认 6；会按 fps 换算）")
    ap.add_argument("--scale-step", type=float, default=0.15, help="单帧缩放变化阈值（比例）")
    ap.add_argument("--seam-ratio", type=float, default=0.5,
                    help="部件接触面积低于常态的该比例判为分离（默认 0.5）")
    ap.add_argument("--quantize", action="store_true",
                    help="复刻实机 ext 材质的 1%% 缩放取整（默认关，用于查实机才有的跳变）")
    ap.add_argument("--out", default=str(DEFAULT_OUT))
    args = ap.parse_args()

    out_root = Path(args.out)
    state_filter = [s for s in args.states.split(",") if s] or None
    rigs = parse_dump(run_dump(args, state_filter))
    if not rigs:
        sys.exit("没有可审核的 rig（先跑 make rigs）")

    out_root.mkdir(parents=True, exist_ok=True)
    report = {"generated_at": datetime.now().isoformat(timespec="seconds"),
              "fps": args.fps, "zoom": args.zoom, "keys": {}}
    index_rows = []
    total_sus = 0

    for key, rig in sorted(rigs.items()):
        key_dir = out_root / key
        key_dir.mkdir(parents=True, exist_ok=True)
        states_json = {}
        for state, st in sorted(rig["states"].items()):
            frames = st["frames"]
            if not frames:
                continue
            images = load_part_images(key, frames)
            x0, y0, x1, y1 = frame_bbox(frames, args.quantize)
            pad = 4
            bx0, by0 = x0 - pad, y0 - pad
            iw = max(1, int(math.ceil((x1 - x0 + 2 * pad) * args.zoom)))
            ih = max(1, int(math.ceil((y1 - y0 + 2 * pad) * args.zoom)))
            # 接缝检测用 1x（设计像素）遮罩，够 1px 级精度且算得快
            dw = max(1, int(math.ceil(x1 - x0 + 2 * pad)))
            dh = max(1, int(math.ceil(y1 - y0 + 2 * pad)))
            state_dir = key_dir / state
            if not args.check:
                state_dir.mkdir(parents=True, exist_ok=True)

            rendered, alphas, masks_all, rgbs = [], [], [], []
            for fr in frames:
                img = render_frame(fr, images, args.zoom, bx0, by0, iw, ih,
                                   args.quantize, args.ss)
                if not args.check:
                    img.save(state_dir / ("f%03d.png" % fr["f"]))
                rendered.append(img)
                alphas.append(np.array(img.getchannel("A")))
                flat = Image.new("RGBA", img.size, BG)
                flat.alpha_composite(img)
                rgbs.append(np.array(flat.convert("RGB")))
                masks_all.append(part_masks(fr, images, bx0, by0, dw, dh, args.quantize))
            suspects, metrics = analyse_state(key, state, frames, alphas, masks_all, rgbs, args)

            entry = {
                "clip": st["clip"], "len": round(st["len"], 4), "fps": args.fps,
                "frames": [{"f": fr["f"], "t": round(fr["t"], 4), "w": iw // args.zoom,
                            "src": "../%s/%s/f%03d.png" % (key, state, fr["f"])
                            if not args.check else None}
                           for fr in frames],
                "suspects": suspects,
                "metrics": [[k, (round(v, 2) if isinstance(v, float) else v)]
                            for k, v in metrics.items()],
            }
            states_json[state] = entry
            total_sus += len([s for s in suspects if s["kind"] != "hole_static"])

            if not args.check:
                cell = (iw, ih + 16)
                cols = min(8, len(rendered))
                labels = ["f%d" % fr["f"] for fr in frames]
                sheet(rendered, cols, cell, labels).save(state_dir / "sheet.png")
                for sus in suspects:
                    if sus["frame"] is None:
                        continue
                    for fr, img in zip(frames, rendered):
                        if fr["f"] == sus["frame"]:
                            mark_suspect(img, sus).save(
                                state_dir / ("suspect_%s_f%03d.png" % (sus["kind"], fr["f"])))
                            break

            bad = [s for s in suspects if s["kind"] != "hole_static"]
            print("%-12s %-12s %3d 帧  可疑 %d" % (key, state, len(frames), len(bad)))
            for s in bad[:6]:
                print("    f%-4s %-8s %s" % (s["frame"], s["kind"], s["detail"]))

        if not args.check:
            write_viewer(key_dir / "viewer.html", key, rig["kind"], states_json, args.fps)
        report["keys"][key] = {"kind": rig["kind"], "height": rig["height"],
                               "states": {k: {"suspects": v["suspects"],
                                              "metrics": v["metrics"]}
                                          for k, v in states_json.items()}}
        index_rows.append((key, rig["kind"], states_json))

    # 报告
    (out_root / "report.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")
    lines = ["# 骨骼动画审核报告", "",
             "生成时间 %s · 帧率 %d fps · 放大 %dx" % (
                 report["generated_at"], args.fps, args.zoom), "",
             "| 实体 | 状态 | 帧数 | 可疑项 |", "| --- | --- | --- | --- |"]
    for key, rig in sorted(rigs.items()):
        for state, st in sorted(rig["states"].items()):
            if not st["frames"]:
                continue
            sus = [s for s in report["keys"][key]["states"][state]["suspects"]
                   if s["kind"] != "hole_static"]
            lines.append("| %s | %s | %d | %s |" % (
                key, state, len(st["frames"]),
                ("**%d**" % len(sus)) if sus else "—"))
            for s in sus:
                where = ("f%s t=%.3fs" % (s["frame"], s["t"])) if s["frame"] is not None else "全状态"
                lines.append("|  | %s | %s | %s |" % (where, s["kind"], s["detail"]))
    (out_root / "report.md").write_text("\n".join(lines) + "\n", encoding="utf-8")

    if not args.check:
        body = []
        for key, kind, states in index_rows:
            body.append('<section><h2>%s <span class="sub">%s · <a href="%s/viewer.html">播放器</a></span></h2>'
                        % (key, kind, key))
            body.append("<table><tr><th>状态</th><th>帧数</th><th>可疑项</th><th>接触表</th></tr>")
            for state, entry in sorted(states.items()):
                bad = [s for s in entry["suspects"] if s["kind"] != "hole_static"]
                body.append("<tr><td>%s</td><td>%d</td><td class=\"%s\">%s</td>"
                            "<td><a href=\"%s/%s/sheet.png\">sheet.png</a></td></tr>"
                            % (state, len(entry["frames"]),
                               "bad" if bad else "ok",
                               ("<br>".join("%s %s: %s" % (
                                   (("f%s" % s["frame"]) if s["frame"] is not None else "—"),
                                   s["kind"], s["detail"]) for s in bad)) or "—",
                               key, state))
            body.append("</table>")
            first_state = sorted(states)[0]
            body.append('<p><img class="thumb" src="%s/%s/sheet.png" alt="sheet"></p>' % (key, first_state))
            body.append("</section>")
        (out_root / "index.html").write_text(
            INDEX_TMPL.replace("__GENERATED__", report["generated_at"])
                      .replace("__FPS__", str(args.fps))
                      .replace("__SUMMARY__", "%d 个实体 · %d 个可疑项" % (len(rigs), total_sus))
                      .replace("__BODY__", "\n".join(body)),
            encoding="utf-8")

    print("\n输出目录: %s（可疑项 %d）" % (out_root, total_sus))
    if args.check and total_sus:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
