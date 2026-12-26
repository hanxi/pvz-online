#!/usr/bin/env python3
"""竖版方向美术切层：把单张静态方向图切成可以分别运动的层。

背景
----
竖版角色朝向（植物朝上 / 僵尸朝下）目前是 `assets/fx/facing/<实体>_<up|down>.png`
单张静态图，运行时只能整张贴出去，所以竖版角色完全不动。这里把每张图按「接缝」
（行宽的谷底：脖子、腰、茎）切成 2~3 层，僵尸的腿再按连通域拆成左右两条，
每层带自己的挂点（pivot）与父层，运行时（src/view/facing_rig.lua）按父子关系
做仿射：下层是根，上层绕接缝处的挂点摆动，于是头、躯干、腿、茎、叶能相对运动。

为什么是切层而不是烘焙多帧
--------------------------
烘焙帧序列会把图集显存按帧数翻倍（当前方向图约 30MB，6 帧就接近 +150MB，
而 audit-atlas 门禁是 512MB、总占用已 416MB）。切层只把同样的像素拆开，
显存几乎不增，动作还由运行时连续插值（60Hz），比 6~8 帧的循环顺。

输出
----
build/facing/<stem>_l<i>.png     层图（build/ 是生成物，不入库）
gen/data/facing_layers.lua       每张方向图的层表（挂点 / 父层 / 动画参数）

切层口径
--------
* 接缝 = 透明度行宽的局部谷底，且谷底宽度 <= 邻域峰值的 72%；
  最多取 2 条（头/躯干/腿 或 叶/茎/头），两条之间至少隔 20% 图高。
* 下层向上多留一段「出血带」（约 7% 图高），只留肉不留描边；上层的底边在下层盖得到的
  列上做软渐隐。静止时两层像素完全一致（看不出接缝），上层摆开后由出血带补位：
  既不会露底，也不会在接缝两端冒出描边的尖刺。
* 僵尸（下朝向）的最下层默认不拆左右腿：正面视角下两腿在胯部粘连，按连通域拆不出来，
  硬按中线竖切会在胯上留下一道明显的裂缝。确实分得开的实体可以在覆盖里写
  `"split_legs": true` 打开（拆出的两条腿各自绕胯部摆动）。
* 找不到接缝的整块角色（坚果等）不切层，只给整身参数（呼吸挤压 + 轻微摇摆），
  运行时直接用原来的静态图，省图集。

逐实体调参
----------
自动切层对绝大多数实体够用；个别实体接缝位置不对时，在
tools/manifest/facing_layers.json 里覆盖：
  {"NormalZombie_down": {"seams": [118, 214], "split_legs": true, "period": 0.9}}
seams 为空数组表示强制不切层；split_legs 写 true 才拆左右腿（默认不拆）。

用法
----
  python3 tools/facing_layers.py                     # 全量切层 + 写元数据
  python3 tools/facing_layers.py --only PeaShooter_up,NormalZombie_down
  python3 tools/facing_layers.py --preview <目录>     # 额外渲染预览联系表
"""
import argparse
import json
import math
import zlib
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets" / "fx" / "facing"
OUT = ROOT / "build" / "facing"
GEN = ROOT / "gen" / "data"
OVERRIDES = ROOT / "tools" / "manifest" / "facing_layers.json"

# alpha 超过它才算「有像素」：抠底残留的淡边不算主体
ALPHA_T = 24
# 接缝谷底相对邻域峰值的最大宽度比
SEAM_RATIO = 0.72
# 第二条接缝要更严：只比最窄处宽一点的「谷」多半是同一块肉里的凹陷
# （豌豆射手帽子与头之间的那道），切开会得到一个在头中间摆动的假关节
SEAM_RATIO_SECOND = 0.5
# 接缝上面必须有一个明显更宽的鼓包：火焰/帽子/头这类「小部件坐在大块上」是真关节，
# 而三线射手三个头之间那道凹槽上面只剩一个头的尖，不是
SEAM_UPPER_BULGE = 1.15
# 两条接缝的最小间距（图高比例）
SEAM_GAP = 0.20
# 下层向上出血带的长度（图高比例与像素上下限）
BLEED_RATIO, BLEED_MIN, BLEED_MAX = 0.07, 6, 22
# 拆左右腿：每条腿至少占最下层不透明面积的这么大
LEG_MIN_AREA = 0.14
# 预览用的草地底色（与战斗场景接近，便于看接缝）
PREVIEW_BG = (86, 140, 74, 255)


def lua_str(s):
    return '"%s"' % s.replace("\\", "\\\\").replace('"', '\\"')


def lua_num(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    s = ("%.4f" % float(v)).rstrip("0").rstrip(".")
    return s or "0"


def stable01(name, salt=0):
    """按名字取一个稳定的 0..1 伪随机数：同一实体每次构建结果一致。"""
    return (zlib.crc32(("%s|%d" % (name, salt)).encode("utf-8")) % 10000) / 10000.0


# ---------------------------------------------------------------- 切层

def load_rgba(path):
    return np.asarray(Image.open(path).convert("RGBA")).astype(np.float32)


def opaque(img):
    return img[..., 3] > ALPHA_T


def row_widths(mask):
    return mask.sum(axis=1).astype(np.float64)


def smooth(values, k):
    if k <= 1:
        return values
    return np.convolve(values, np.ones(k) / k, mode="same")


def find_seams(mask, want):
    """行宽谷底 = 接缝候选；返回升序的接缝行号。

    两个约束避免切出「假关节」：
    * 谷底相对上下两侧较宽的一侧要明显变窄（否则只是同一块肉上的凹陷）；
    * 谷底上面必须还有一个更宽的鼓包——三线射手三个头之间的凹槽上面只剩一个头的尖，
      切下来只会得到一小截在头上乱摆的碎片；而火炇上的火焰、花盆上的帽子
      上面都有鼓包，是真关节。
    """
    h = mask.shape[0]
    rows = smooth(row_widths(mask), max(3, int(h * 0.02) | 1))
    win = max(6, int(h * 0.16))
    cands = []
    for y in range(int(h * 0.16), int(h * 0.84)):
        up = rows[max(0, y - win):y].max() if y > 0 else 0.0
        down = rows[y:min(h, y + win + 1)].max()
        if up < 4 or down < 4 or up < rows[y] * SEAM_UPPER_BULGE:
            continue
        ratio = rows[y] / max(up, down)
        if ratio > SEAM_RATIO:
            continue
        # 必须是真正的谷底：邻域内没有更窄的行
        if rows[y] > rows[max(0, y - 3):y + 4].min() + 1e-9:
            continue
        cands.append((ratio, y))
    cands.sort()
    picked = []
    for ratio, y in cands:
        # 第一条按常规阈值；之后的必须明显更窄，否则宁可少切一层
        if picked and ratio > SEAM_RATIO_SECOND:
            continue
        if all(abs(y - p) >= h * SEAM_GAP for p in picked):
            picked.append(y)
        if len(picked) >= want:
            break
    return sorted(picked)


def components(mask):
    """4 连通域标记（纯 numpy 环境没有 scipy，图像很小直接遍历）。"""
    h, w = mask.shape
    labels = np.zeros((h, w), dtype=np.int32)
    sizes = [0]
    cur = 0
    for y in range(h):
        row = mask[y]
        for x in range(w):
            if row[x] and labels[y, x] == 0:
                cur += 1
                stack = [(y, x)]
                labels[y, x] = cur
                n = 0
                while stack:
                    cy, cx = stack.pop()
                    n += 1
                    for ny, nx in ((cy + 1, cx), (cy - 1, cx), (cy, cx + 1), (cy, cx - 1)):
                        if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and labels[ny, nx] == 0:
                            labels[ny, nx] = cur
                            stack.append((ny, nx))
                sizes.append(n)
    return labels, sizes


def erode(mask, r=2):
    """四邻域腐蚀 r 次：用来把出血带里的描边去掉，只留「肉」。"""
    out = mask.copy()
    for _ in range(r):
        p = np.pad(out, 1, constant_values=False)
        out = (p[:-2, 1:-1] & p[2:, 1:-1] & p[1:-1, :-2] & p[1:-1, 2:]
               & p[:-2, :-2] & p[:-2, 2:] & p[2:, :-2] & p[2:, 2:])
    return out


def centroid_x(mask, y0, y1, default):
    seg = mask[max(0, y0):max(1, y1)]
    cols = np.nonzero(seg.any(axis=0))[0]
    if cols.size == 0:
        return float(default)
    return float(cols.mean())


def crop_art(art):
    """整图坐标的 RGBA → 按 alpha 包围盒裁剪，返回 (像素, x, y)；空则 (None, 0, 0)。"""
    mask = art[..., 3] > 2
    if not mask.any():
        return None, 0, 0
    ys = np.nonzero(mask.any(axis=1))[0]
    xs = np.nonzero(mask.any(axis=0))[0]
    x, w = int(xs[0]), int(xs[-1] - xs[0] + 1)
    y, h = int(ys[0]), int(ys[-1] - ys[0] + 1)
    return art[y:y + h, x:x + w], x, y


def split_legs(mask, y0, y1):
    """最下层按连通域拆左右腿：返回 [(整图掩码, 中心 x)]，拆不出返回 None。"""
    part = mask[y0:y1]
    total = float(part.sum())
    if total < 200:
        return None
    labels, sizes = components(part)
    ranked = sorted(range(1, len(sizes)), key=lambda i: -sizes[i])
    # 只认最大的两块，且第三块必须是零碎（影子/道具），否则说明这条最下层不是「两条腿」
    if len(ranked) < 2 or sizes[ranked[1]] < total * LEG_MIN_AREA:
        return None
    if len(ranked) > 2 and sizes[ranked[2]] >= total * 0.08:
        return None
    keep = ranked[:2]
    keep.sort(key=lambda i: np.nonzero((labels == i).any(axis=0))[0].mean())
    boxes = []
    for i in keep:
        sel = labels == i
        xs = np.nonzero(sel.any(axis=0))[0]
        boxes.append((int(xs[0]), int(xs[-1])))
    # 两腿水平重叠超过三分之一说明其实是一条腿或粘在一起，不拆
    overlap = min(boxes[0][1], boxes[1][1]) - max(boxes[0][0], boxes[1][0])
    span = max(boxes[0][1], boxes[1][1]) - min(boxes[0][0], boxes[1][0])
    if overlap > span * 0.35:
        return None
    out = []
    for i, box in zip(keep, boxes):
        full = np.zeros(mask.shape, dtype=bool)
        full[y0:y1] = labels == i
        out.append((full, (box[0] + box[1]) / 2.0))
    return out


# ---------------------------------------------------------------- 动画参数

def anim_params(key, direction, roles, has_parent):
    """按朝向与角色部位给默认动画参数（运行时按正弦驱动）。

    sway：绕挂点的摆动角（度）；bob：沿屏幕 y 的位移（美术像素）；
    wave：0=有符号正弦（左右腿交替），1=绝对值正弦（颠步，只向上）；
    freq：相对整循环的频率倍数；squash：纵向挤压幅度（0.03 = ±3%）。

    幅度按「一眼能看出在动」定：子层的角度是累加的（facing_rig 里 rot = 父层 + 自身），
    三层角色最坏情况是 base+body+head，所以三者之和必须留在门禁的 20° 以内。
    """
    rnd = stable01(key)
    if direction == "up":
        period = 1.7 + rnd * 0.7
        table = {
            "base": dict(sway=2.4, bob=0.0, wave=0, freq=1, phase=0.0, squash=0.03),
            "body": dict(sway=4.2, bob=1.6, wave=0, freq=1, phase=0.12, squash=0.02),
            "head": dict(sway=7.5, bob=3.0, wave=0, freq=1, phase=0.25, squash=0.06),
            # 整块角色（坚果等）不切层：整身呼吸 + 轻微摇摆
            "whole": dict(sway=4.5, bob=2.0, wave=0, freq=1, phase=0.0, squash=0.07),
        }
    else:
        period = 0.72 + rnd * 0.12
        table = {
            "base": dict(sway=3.0, bob=6.0, wave=1, freq=2, phase=0.0, squash=0.0),
            "leg": dict(sway=10.0, bob=5.0, wave=0, freq=1, phase=0.0, squash=0.0),
            "body": dict(sway=5.0, bob=4.5, wave=1, freq=2, phase=0.1, squash=0.0),
            "head": dict(sway=7.0, bob=3.5, wave=1, freq=2, phase=0.3, squash=0.0),
            "whole": dict(sway=4.5, bob=5.0, wave=1, freq=2, phase=0.0, squash=0.04),
        }
    out = []
    for i, role in enumerate(roles):
        p = dict(table.get(role, table["base"]))
        if role == "leg":
            # 左右腿相位差半个循环
            p["phase"] = 0.0 if i % 2 == 0 else 0.5
        out.append(p)
    return period, out


# ---------------------------------------------------------------- 主流程

def build_one(path, override):
    stem = path.stem
    direction = "up" if stem.endswith("_up") else "down"
    img = load_rgba(path)
    h, w = img.shape[:2]
    mask = opaque(img)
    if override.get("seams") is not None:
        seams = [int(v) for v in override["seams"]]
    else:
        seams = find_seams(mask, 2)
    bleed = int(min(BLEED_MAX, max(BLEED_MIN, round(h * BLEED_RATIO))))
    # 上层软底边长度：不能超过下层的出血带，否则渐隐的那几行没人接
    soft = int(min(bleed, max(4, round(h * 0.03))))

    def whole_entry():
        period, params = anim_params(stem, direction, ["whole"], False)
        return {"w": w, "h": h, "period": period, "whole": params[0], "layers": [],
                "img": img, "seams": seams}

    if not seams:
        return whole_entry()

    # 自下而上的角色部位：植物是 叶/茎 + 头，僵尸是 腿 + 躯干（含头）+ 头
    if len(seams) == 2:
        roles = ["base", "body", "head"]
    else:
        roles = ["base", "head"] if direction == "up" else ["base", "body"]
    # 行区间（自上而下）：顶层到第一条接缝；中层从上一条接缝向上出血；底层同理
    bounds = []
    for i, seam in enumerate(seams):
        top = 0 if i == 0 else seams[i - 1] - bleed
        bounds.append((top, seam))
    bounds.append((seams[-1] - bleed, h))

    body_px = [centroid_x(mask, s - 2, s + 3, w / 2.0) for s in seams]
    foot_px = centroid_x(mask, h - 6, h, w / 2.0)
    # 出血带只要「肉」不要描边：上层摆开后，露出来的是下层多留的那一段，
    # 带上描边会在接缝两端变成两根突出来的尖刺
    inner = erode(mask, 2)

    def region(y0, y1, sel=None, band=None):
        art = np.zeros_like(img)
        art[y0:y1] = img[y0:y1]
        if sel is not None:
            art[~sel] = 0
        if band:
            for y in range(max(0, band[0]), min(h, band[1])):
                art[y, ~inner[y]] = 0
        return art

    layers = []   # 按绘制顺序（父层在前），先存整图坐标，最后统一裁剪
    legs = None
    if direction == "down" and override.get("split_legs") is True:
        legs = split_legs(mask, bounds[-1][0], h)

    low_band = (bounds[-1][0], seams[-1])
    # 底层：拆腿时是两条各自为根的腿，否则整层做根
    chain_root = 0
    if legs:
        for sel, cx in legs:
            layers.append({"role": "leg", "art": region(bounds[-1][0], h, sel, low_band),
                           "px": cx, "py": float(seams[-1]), "parent": 0})
        # 躯干不挂在任何一条腿上（否则会跟着单条腿摆），自己做根
    else:
        layers.append({"role": "base", "art": region(bounds[-1][0], h, None, low_band),
                       "px": foot_px, "py": float(h), "parent": 0})
        chain_root = 1   # 底层在列表首位（1-based）

    # 中层 / 顶层：自下而上逐层挂到下一层上，挂点落在它与下层相接的那条接缝上
    parent = chain_root
    for idx in range(len(seams) - 1, -1, -1):
        top, bottom = bounds[idx]
        band = (top, seams[idx - 1]) if idx > 0 else None
        art = region(top, bottom, None, band)
        # 软底边：只在下层盖得到的列上把最下面 soft 行渐隐。静止时下层的出血带
        # （同一批像素）接管，摆动时不会露出硬切边；下层盖不到的列（两腿之间的胯）
        # 保持原样，否则静止时身体底边会缺一块。
        cover = np.zeros((h, w), dtype=bool)
        for below in layers:
            cover |= below["art"][..., 3] > 2
        y_from = max(top, bottom - soft)
        span = max(1, bottom - 1 - y_from)
        for y in range(y_from, bottom):
            u = 1.0 - (y - y_from) / float(span)
            row = art[y, :, 3]
            art[y, :, 3] = np.where(cover[y], row * u, row)
        layers.append({"role": roles[len(seams) - idx], "art": art,
                       "px": body_px[idx], "py": float(bottom), "parent": parent})
        parent = len(layers)   # 1-based：再上一层挂在自己身上

    # 裁剪到包围盒；空层丢掉后重排父层下标（父层先于子层，重排后仍成立）
    kept, remap = [], {}
    for i, layer in enumerate(layers):
        arr, x, y = crop_art(layer.pop("art"))
        if arr is None:
            continue
        remap[i + 1] = len(kept) + 1
        layer.update({"arr": arr, "x": x, "y": y,
                      "arr_w": int(arr.shape[1]), "arr_h": int(arr.shape[0])})
        kept.append(layer)
    for layer in kept:
        layer["parent"] = remap.get(layer["parent"], 0)

    if len(kept) < 2:
        return whole_entry()

    period, params = anim_params(stem, direction, [l["role"] for l in kept], True)
    if override.get("period"):
        period = float(override["period"])
    for layer, p in zip(kept, params):
        layer.update(p)
    return {"w": w, "h": h, "period": period, "whole": None, "layers": kept,
            "img": img, "seams": seams}


def write_layers(stem, entry, out_dir):
    """写层图并把 arr 换成精灵名。"""
    for i, layer in enumerate(entry["layers"]):
        name = "%s_l%d" % (stem, i)
        arr = np.clip(layer.pop("arr"), 0, 255).astype(np.uint8)
        Image.fromarray(arr, "RGBA").save(out_dir / (name + ".png"), optimize=True)
        layer["sprite"] = "fx_facing_" + name


def emit_lua(entries, path):
    lines = ["-- generated by tools/facing_layers.py; do not edit",
             "-- 竖版方向美术的切层表：挂点 / 父层 / 动画参数（见 tools/facing_layers.py）",
             "return {"]
    for key in sorted(entries):
        e = entries[key]
        lines.append("\t[%s] = {" % lua_str(key))
        lines.append("\t\tw = %d, h = %d, period = %s,"
                     % (e["w"], e["h"], lua_num(e["period"])))
        if e["whole"]:
            w = e["whole"]
            lines.append("\t\twhole = { sway = %s, bob = %s, wave = %d, freq = %d,"
                         " phase = %s, squash = %s },"
                         % (lua_num(w["sway"]), lua_num(w["bob"]), w["wave"], w["freq"],
                            lua_num(w["phase"]), lua_num(w["squash"])))
        lines.append("\t\tlayers = {")
        for layer in e["layers"]:
            lines.append(
                "\t\t\t{ sprite = %s, x = %d, y = %d, w = %d, h = %d, px = %s, py = %s,"
                " parent = %d, role = %s, sway = %s, bob = %s, wave = %d, freq = %d,"
                " phase = %s, squash = %s },"
                % (lua_str(layer["sprite"]), layer["x"], layer["y"],
                   layer["arr_w"], layer["arr_h"], lua_num(layer["px"]), lua_num(layer["py"]),
                   layer["parent"], lua_str(layer["role"]), lua_num(layer["sway"]),
                   lua_num(layer["bob"]), layer["wave"], layer["freq"],
                   lua_num(layer["phase"]), lua_num(layer["squash"])))
        lines.append("\t\t},")
        lines.append("\t},")
    lines.append("}")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


# ---------------------------------------------------------------- 预览

def pose(entry, t):
    """与 src/view/facing_rig.lua 同一套换算：返回每层的 (角度弧度, 挂点 x, 挂点 y)。"""
    out = []
    for layer in entry["layers"]:
        a = 2 * math.pi * (t / entry["period"] * layer["freq"] + layer["phase"])
        s = math.sin(a)
        wave = abs(s) if layer["wave"] == 1 else s
        rot = math.radians(layer["sway"]) * s
        dy = -layer["bob"] * wave          # 屏幕 y 向下，颠步向上
        if layer["parent"] == 0:
            out.append((rot, layer["px"], layer["py"] + dy))
        else:
            prot, ppx, ppy = out[layer["parent"] - 1]
            dx, ddy = layer["px"] - ppx, layer["py"] - ppy
            c, sn = math.cos(prot), math.sin(prot)
            out.append((prot + rot, ppx + c * dx - sn * ddy,
                        ppy + sn * dx + c * ddy + dy))
    return out


def render_frame(entry, t):
    """把一层层图按姿态合成一张整图（仅预览用）。"""
    w, h = entry["w"], entry["h"]
    canvas = Image.new("RGBA", (w + 40, h + 40), (0, 0, 0, 0))
    if not entry["layers"]:
        # 整块角色：不切层，直接把原图按整身参数绕脚底摆一下
        p = entry["whole"]
        a = 2 * math.pi * (t / entry["period"] * p["freq"] + p["phase"])
        s = math.sin(a)
        wave = abs(s) if p["wave"] == 1 else s
        img = Image.fromarray(np.clip(entry["img"], 0, 255).astype(np.uint8), "RGBA")
        layer_canvas = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        layer_canvas.paste(img, (20, 20))
        moved = layer_canvas.rotate(-math.degrees(math.radians(p["sway"]) * s),
                                    resample=Image.BICUBIC, center=(w / 2.0 + 20, h + 20))
        canvas.alpha_composite(moved, (0, int(round(-p["bob"] * wave))))
        return canvas
    for layer, (rot, px, py) in zip(entry["layers"], pose(entry, t)):
        img = Image.fromarray(np.clip(layer["arr"], 0, 255).astype(np.uint8), "RGBA")
        layer_canvas = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        layer_canvas.paste(img, (layer["x"] + 20, layer["y"] + 20))
        # 屏幕 y 向下：运行时正角度为顺时针，PIL 的 rotate 正角度为逆时针
        moved = layer_canvas.rotate(-math.degrees(rot), resample=Image.BICUBIC,
                                    center=(px + 20, py + 20))
        canvas.alpha_composite(moved)
    return canvas


def debug_sheet(entries, path, per_row=8):
    """把接缝行画在原图上：用来人工核对自动切层是否切在脖子上/腰上。"""
    cells = []
    for key in sorted(entries):
        entry = entries[key]
        img = Image.fromarray(np.clip(entry["img"], 0, 255).astype(np.uint8), "RGBA")
        bg = Image.new("RGBA", img.size, PREVIEW_BG)
        bg.alpha_composite(img)
        draw = ImageDraw.Draw(bg)
        for seam in entry.get("seams") or []:
            draw.line([(0, seam), (img.width, seam)], fill=(255, 0, 0, 255), width=1)
        roles = "/".join(l["role"] for l in entry["layers"]) or "whole"
        draw.text((2, 2), "%s\n%s" % (key, roles), fill=(255, 255, 255))
        cells.append(bg)
    if not cells:
        return
    cw = max(c.width for c in cells) + 6
    ch = max(c.height for c in cells) + 6
    rows = (len(cells) + per_row - 1) // per_row
    sheet = Image.new("RGBA", (cw * per_row, ch * rows), (20, 20, 20, 255))
    for i, cell in enumerate(cells):
        sheet.paste(cell, ((i % per_row) * cw + 3, (i // per_row) * ch + 3))
    path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(path)
    print("debug:", path, sheet.size)


def preview_sheet(entries, path, frames=6):
    tiles = []
    for key in sorted(entries):
        entry = entries[key]
        row = Image.new("RGBA", (0, 0), PREVIEW_BG)
        cells = []
        for i in range(frames):
            t = entry["period"] * i / frames
            frame = render_frame(entry, t)
            bg = Image.new("RGBA", frame.size, PREVIEW_BG)
            bg.alpha_composite(frame)
            cells.append(bg)
        cw = sum(c.width for c in cells)
        ch = max(c.height for c in cells)
        row = Image.new("RGBA", (cw, ch + 18), (30, 30, 30, 255))
        x = 0
        for c in cells:
            row.paste(c, (x, 18))
            x += c.width
        draw = ImageDraw.Draw(row)
        draw.text((4, 3), "%s  %d 层  %.2fs" % (key, len(entry["layers"]) or 1, entry["period"]),
                  fill=(255, 255, 255))
        tiles.append(row)
    if not tiles:
        return
    width = max(t.width for t in tiles)
    height = sum(t.height for t in tiles)
    sheet = Image.new("RGBA", (width, height), (20, 20, 20, 255))
    y = 0
    for t in tiles:
        sheet.paste(t, (0, y))
        y += t.height
    path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(path)
    print("preview:", path, sheet.size)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="", help="只处理这些 stem（逗号分隔）")
    ap.add_argument("--preview", default="", help="把预览联系表写到这个目录")
    ap.add_argument("--debug", default="", help="把接缝标注图写到这个目录")
    ap.add_argument("--no-write", action="store_true", help="只算不写文件（配合 --preview）")
    ap.add_argument("--lantern", type=Path, help="灯笼主题资源目录")
    args = ap.parse_args()
    source = args.lantern / "fx" / "facing" if args.lantern else SRC

    overrides = {}
    override_file = args.lantern / "facing_layers.json" if args.lantern else OVERRIDES
    if override_file.is_file():
        overrides = json.loads(override_file.read_text(encoding="utf-8")) or {}

    sources = sorted(p for p in source.glob("*.png") if not p.stem.endswith(tuple("_l%d" % i for i in range(8))))
    if args.only:
        want = {s for s in args.only.split(",") if s}
        sources = [p for p in sources if p.stem in want]
    if not sources:
        raise SystemExit("assets/fx/facing 下没有方向图")

    entries = {}
    for path in sources:
        entries[path.stem] = build_one(path, overrides.get(path.stem) or {})

    layered = sum(1 for e in entries.values() if e["layers"])
    print("facing: %d 张方向图，切层 %d 张，合计 %d 层"
          % (len(entries), layered, sum(len(e["layers"]) for e in entries.values())))

    if args.debug:
        debug_sheet(entries, Path(args.debug) / "facing_seams.png")
    if args.preview:
        preview_sheet(entries, Path(args.preview) / "facing_preview.png")

    if args.no_write:
        return 0

    OUT.mkdir(parents=True, exist_ok=True)
    keep = set()
    for stem, entry in entries.items():
        write_layers(stem, entry, OUT)
        for layer in entry["layers"]:
            keep.add(layer["sprite"].split("fx_facing_", 1)[1] + ".png")
    # 上一次切层留下、这次不再产出的层图要清掉，否则会被 atlas_plan 当成新精灵打进图集
    for stale in OUT.glob("*.png"):
        if stale.name not in keep:
            stale.unlink()
    emit_lua(entries, GEN / "facing_layers.lua")
    print("ok: build/facing/*.png（%d 张）+ gen/data/facing_layers.lua" % len(keep))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
