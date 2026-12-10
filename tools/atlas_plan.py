#!/usr/bin/env python3
"""图集规划与打包（P2）：把正式切片按「装载时机」分成少数几个大包。

为什么不做细粒度分包
--------------------
soluna 的 spritemgr 没有卸载 API；render.lua 的 load_sprites 每次都从
bank.texture_n 起新开一页、不回填旧页（详见 docs/issue-atlas-page-waste.md）。
包的数量 ≈ 页尾浪费的次数，所以这里只产出 3 个包：ui / battle / cards。

为什么要自己装箱
----------------
引擎在 load_sprites 时会用 stb_rect_pack 重新装箱（每页 texture_size²），
所以显存只取决于「精灵像素总面积」。自己装箱的作用是：
  1. 把 6000+ 个小 PNG 合成几十张页图，减少解码次数与 filecache 条目；
  2. 装箱前按屏幕尺寸裁分辨率（部件中位 0.37），把 883MB 压到 ~169MB。
.dl 用 cx/cy/cw/ch 引用页图内的子矩形（见 3rd/soluna/src/lualib/spritebundle.lua）。

输出
----
build/atlas/<group>/pNN.png     页图
build/atlas/<group>.dl          soluna sprite bundle
gen/data/atlas.lua              name -> { bundle, w, h }（sprites.size 查表用）
build/atlas/parts_plan.json     部件 sid -> { w, h, f, pad, file }（export_rig 用）
build/atlas/budget.json         每组页数 / 像素 / 显存

用法
----
  python3 tools/atlas_plan.py                 正式打包（写页图与 .dl）
  python3 tools/atlas_plan.py --report        只算预算，不写任何文件
  python3 tools/atlas_plan.py --report --all-rigs --rig-src <dir>
                                              按 297 关全量骨架口径估算
"""
import argparse
import json
import math
import re
import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "assets"
OUT = ROOT / "build" / "atlas"
GEN = ROOT / "gen" / "data"
MANIFEST = ROOT / "tools" / "manifest" / "rig_entities.json"
ALIASES = ROOT / "tools" / "manifest" / "aliases.json"

PAGE = 2048
VRAM_PER_PAGE = PAGE * PAGE * 4
# 引擎用 stb_rect_pack 重新装箱，实测填充率 ~85~90%；预算按 90% 估，宁可高估
FILL_EST = 0.90
# 实体在屏幕上的目标高度（src/view/actors.lua 的 PLANT_HEIGHT / ZOMBIE_HEIGHT）
TARGET_H = {"plants": 118, "zombies": 190}
# 卡面立绘的长边上限（HUD 里最大画到 66px，选关卡片也远小于此）
CARD_MAX = 160
# 普通 UI 切片的长边上限：1024 是 1280 屏的 0.8 倍，肉眼不可辨；用原生尺寸要 130MB
UI_CAP = 1024
# 满屏美术（主菜单/选关/场景背景）按设计分辨率保留，放大到 1280 会糊
BG_CAP = 1400
# 分辨率裁剪的上下限：太小会糊，1.0 表示不放大
DPR_MIN, DPR_MAX = 0.25, 1.0
# 裁剪前的安全余量（缩放动画、特写镜头）
DPR_HEADROOM = 1.25

# 部件贴图四周留白，单位：打包后的像素。
#
# 作用：把「内容边缘」和「sprite 矩形边界」解耦。矩形最外圈片元的采样点会越出
# 半个 texel，如果内容正好贴着矩形边，越界取样就把描边糊成一条直边（实机上表现为
# 贴着矩形的一条 1px 暗线 / L 角）。留一圈空白后，越界取到的是我们自己的空白，
# 内容边缘不再与矩形边重合。
#
# PAD_COPY=True 改成复制边缘像素（extrude）：只适用于「内容压满矩形、边缘 alpha=1」
# 的硬边贴图。对紧裁软边美术（本项目的部件）会把描边沿矩形拉直，反而画出一圈可见
# 的矩形框（同关同帧 A/B：0.30% 像素不同、全部落在四边、最大差 202）。
#
# 打开后 sprite 矩形宽高各 +2，pivot 由 parts_plan 的 pad 字段交给 export_rig 换算
# （对称留白时仍是 0.5）；内容尺寸不变，所以 `scale`（=屏上尺寸/贴图像素）不受影响。
PAD = 0
PAD_COPY = False

# 试上游 76ebe61 的 solid 机制（issue #127）：.dl 里给每个部件标 solid : true，
# 引擎负责在装箱时四边各留 1px 并从源页复制边缘（相当于引擎版 extrude）。
# 打开时 PAD 失效（矩形尺寸不变，边框由引擎管理），两边别同时开。
SOLID = False

# 代码里按短名引用的切片：其余 UI 一律 ui_<stem>
UI_SHORT = {"packetDefault": "packet", "sun": "sun",
            "seedBank": "seedBank", "seedChooser": "seedChooser"}
# 投影用的僵尸名启发式（骨架 JSON 里没有 kind 字段）
ZOMBIE_RE = re.compile(
    r"Zombie|Gargantuar|Imp|Football|Horse|Jackson|Kirov|Submarine|Dolphin|Boss"
    r"|Driver|Pickaxe|Polevaulter|Snorkle|Pogo|Ladder|Miner|Balloon|Drown|Jackbox"
    r"|Catapult|Dancer|Squalour|Present", re.I)


def lua_str(s):
    return '"%s"' % s.replace("\\", "\\\\").replace('"', '\\"')


def load_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def image_size(path):
    with Image.open(path) as im:
        return im.size


def pad_image(im, pad):
    """四周各加 pad 像素空白（PAD_COPY=True 时改为复制边缘），返回放大后的图。

    默认的「留空白」和「复制边缘」都能让矩形边与内容解耦，但后果相反：
    留空白只把矩形撑大；复制边缘会把最外一行像素的画布拉直成一条直线。
    """
    if not pad:
        return im
    if PAD_COPY:
        return extrude(im, pad)
    w, h = im.size
    out = Image.new("RGBA", (w + 2 * pad, h + 2 * pad), (0, 0, 0, 0))
    out.paste(im, (pad, pad))
    return out


def extrude(im, pad):
    """四周各复制 pad 像素（等价 numpy.pad 的 mode='edge'），返回放大后的图。"""
    if not pad:
        return im
    w, h = im.size
    out = Image.new("RGBA", (w + 2 * pad, h + 2 * pad), (0, 0, 0, 0))
    out.paste(im, (pad, pad))
    out.paste(im.crop((0, 0, w, 1)).resize((w, pad), Image.NEAREST), (pad, 0))
    out.paste(im.crop((0, h - 1, w, h)).resize((w, pad), Image.NEAREST), (pad, pad + h))
    out.paste(im.crop((0, 0, 1, h)).resize((pad, h), Image.NEAREST), (0, pad))
    out.paste(im.crop((w - 1, 0, w, h)).resize((pad, h), Image.NEAREST), (pad + w, pad))
    for sx, sy, dx, dy in ((0, 0, 0, 0), (w - 1, 0, pad + w, 0),
                           (0, h - 1, 0, pad + h), (w - 1, h - 1, pad + w, pad + h)):
        out.paste(im.crop((sx, sy, sx + 1, sy + 1)).resize((pad, pad), Image.NEAREST), (dx, dy))
    return out


# ---------------------------------------------------------------- 骨骼部件

def _parents(rig):
    """path -> 父索引（1-based，0 表示无父），与 export_rig.build_parts 一致。"""
    parts = rig["parts"]
    by_path = {p["path"]: i + 1 for i, p in enumerate(parts)}
    parents = []
    for p in parts:
        parent = 0
        if "/" in p["path"]:
            parent = by_path.get(p["path"].rsplit("/", 1)[0], 0)
        parents.append(parent)
    return parents


def _rest_world(rig):
    """静态姿态的世界变换 (x, y, sx, sy)。旋转在 rest 里按 0 处理（与 rest_metrics 一致）。"""
    parts = rig["parts"]
    parents = _parents(rig)
    root = parts[0]["path"]
    cache = {}

    def world(i):
        got = cache.get(i)
        if got is not None:
            return got
        p = parts[i]
        parent = parents[i]
        if parent:
            px, py, psx, psy = world(parent - 1)
        else:
            px, py, psx, psy = 0.0, 0.0, 1.0, 1.0
        if p["path"] == root:
            lx, ly = 0.0, 0.0
        else:
            lx, ly = p["position"][0], p["position"][1]
        sx = psx * p["scale"][0]
        sy = psy * p["scale"][1]
        cache[i] = (px + lx * psx, py + ly * psy, sx, sy)
        return cache[i]

    return world, parts


def content_height(rig, index):
    """部件贴图围成的竖直高度（Unity 单位），与 export_rig.rest_metrics 等价。"""
    world, parts = _rest_world(rig)
    min_y, max_y = float("inf"), float("-inf")
    for i, p in enumerate(parts):
        meta = index.get(str(p.get("spriteId") or 0))
        if not meta:
            continue
        _x, y, _sx, sy = world(i)
        half = (meta["height"] / 2.0 / 100.0) * abs(sy)
        min_y = min(min_y, y - half)
        max_y = max(max_y, y + half)
    if not math.isfinite(min_y):
        return 1.0
    return max_y - min_y


def rig_sprite_uses(rig, index, target_h):
    """该骨架对每个 sprite 的「最坏屏占比」：sprite 像素 * 世界缩放 * 单位换算。"""
    world, parts = _rest_world(rig)
    height = content_height(rig, index) or 1.0
    unit = target_h / height
    uses = {}
    for i, p in enumerate(parts):
        sid = str(p.get("spriteId") or 0)
        if sid == "0" or sid not in index:
            continue
        _x, _y, sx, sy = world(i)
        s = (abs(sx) + abs(sy)) * 0.5 * unit / 100.0
        if s > uses.get(sid, 0.0):
            uses[sid] = s
    # 只在换图曲线（sprites 通道）里出现的贴图不算在 parts 里，按不裁处理（保守）
    for clip in rig["clips"].values():
        for ch in clip.get("sprites") or []:
            for k in ch.get("keys") or []:
                sid = str(int(k.get("sprite") or 0))
                if sid != "0" and sid in index:
                    uses.setdefault(sid, DPR_MAX)
    return uses


def quantize_dpr(v):
    v = max(DPR_MIN, min(DPR_MAX, v * DPR_HEADROOM))
    return max(DPR_MIN, math.floor(v * 20 + 0.999) / 20.0)   # 向上取到 0.05


def plan_parts(items, index, rig_src, verbose=True):
    """遍历启用的骨架，算出每个 sprite 的全局降采样比（多实体共用取最大）。"""
    uses = {}
    for kind, key, rig_file in items:
        path = Path(rig_src) / (rig_file + ".json")
        if not path.exists():
            print("  warn: rig 缺失 %s" % path, file=sys.stderr)
            continue
        rig = load_json(path)
        if not rig.get("parts"):
            continue
        for sid, s in rig_sprite_uses(rig, index, TARGET_H.get(kind, 118)).items():
            if s > uses.get(sid, 0.0):
                uses[sid] = s
    dpr = {sid: quantize_dpr(s) for sid, s in uses.items()}
    if dpr and verbose:
        vals = sorted(dpr.values())
        print("  parts: %d sprites, dpr p10/p50/p90 = %.2f/%.2f/%.2f"
              % (len(vals), vals[len(vals) // 10],
                 vals[len(vals) // 2], vals[len(vals) * 9 // 10]))
    return dpr


# ---------------------------------------------------------------- 装箱

def pack(items, page=PAGE):
    """货架式装箱（NFDH）：按高度降序排，逐行从左到右摆。

    装箱质量只决定源页图的张数，不决定显存——引擎在 load_sprites 时
    会用 stb_rect_pack 重新装箱，显存只取决于精灵像素总面积。
    """
    order = sorted(items, key=lambda it: (-it["h"], -it["w"]))
    pages = []
    cur = None
    for it in order:
        w, h = it["w"], it["h"]
        if w > page or h > page:
            raise SystemExit("sprite 超过页尺寸: %s (%dx%d)" % (it["name"], w, h))
        if cur is None or cur["x"] + w > page:
            need_new_row = cur is None or cur["used_h"] + h > page
            if need_new_row:
                cur = {"used_h": 0, "x": 0, "row_y": 0, "items": []}
                pages.append(cur)
            cur["row_y"] = cur["used_h"]
            cur["used_h"] += h
            cur["x"] = 0
        it["x"], it["y"] = cur["x"], cur["row_y"]
        cur["x"] += w
        cur["items"].append(it)
        it["page"] = len(pages) - 1
    return pages


# ---------------------------------------------------------------- 素材清单

def _bg_items():
    out = []
    base = ASSETS / "backgrounds" / "client"
    for name, stem in (("menu_bg", "menu"), ("levelselect_bg", "levelselect")):
        src = base / (stem + ".webp")
        if src.exists():
            out.append({"name": name, "src": src, "group": "ui", "chapter": 0})
    for it in out:
        it["cap"] = BG_CAP
    scenes = base / "scenes"
    if scenes.exists():
        for src in sorted(scenes.glob("*.webp")):
            out.append({"name": "bg_" + src.stem, "src": src, "group": "battle",
                        "chapter": 0, "cap": BG_CAP})
    return out


def _ui_items():
    out = []
    for src in sorted((ASSETS / "ui").iterdir()):
        if src.suffix.lower() not in (".webp", ".png"):
            continue
        out.append({"name": UI_SHORT.get(src.stem, "ui_" + src.stem),
                    "src": src, "group": "ui", "chapter": 0, "cap": UI_CAP})
    return out


def _fx_items():
    out = []
    root = ASSETS / "fx"
    if not root.exists():
        return out
    for sub in sorted(root.iterdir()):
        if not sub.is_dir():
            continue
        for src in sorted(sub.iterdir()):
            if src.suffix.lower() not in (".webp", ".png"):
                continue
            out.append({"name": "fx_%s_%s" % (sub.name, src.stem),
                        "src": src, "group": "battle", "chapter": 0})
    return out


def _portrait_index():
    """立绘 stem -> 路径（plants / zombies 合并）。大小写不敏感：
    SnowPea 的别名目标是 SnowPeashooter，而文件名是 SnowPeaShooter.png。"""
    idx = {}
    for kind in ("plants", "zombies"):
        d = ASSETS / "portraits" / "client" / kind
        if not d.exists():
            continue
        for src in sorted(d.iterdir()):
            if src.suffix.lower() in (".png", ".webp"):
                idx.setdefault(src.stem, src)
                idx.setdefault(src.stem.lower(), src)
    return idx


def card_items(entities):
    """启用实体的卡面立绘：名字直接用实体 key，HUD 的 sprites.get(kind) 免改。"""
    idx = _portrait_index()
    aliases = {}
    if ALIASES.exists():
        for kind in ("plants", "zombies"):
            aliases.update(load_json(ALIASES).get(kind) or {})
    out = []
    for kind, key, _rig in entities:
        alias = str(aliases.get(key) or "")
        src = (idx.get(key) or idx.get(key.lower())
               or (idx.get(alias) if alias else None) or idx.get(alias.lower()))
        if not src:
            continue
        out.append({"name": key, "src": src, "group": "cards",
                    "chapter": 0, "cap": CARD_MAX})
    return out


def load_entities(path=None):
    data = load_json(path or MANIFEST)
    items = []
    for kind in ("plants", "zombies"):
        for key, rig_file in data.get(kind, {}).items():
            items.append((kind, key, rig_file))
    return items


def part_items(entities, index, dpr, parts_src, sprite_dir=None):
    """骨骼部件：全局按 spriteId 去重，名字固定 p<sid>（rig.lua 直接拼）。

    sprite_dir 允许指向工程外的完整 anim-parts（全量 11061 张）；默认用工程内
    assets/anim-parts 快照（只含被骨架引用到的 6068 张，随仓库提交）。
    """
    sprite_dir = Path(sprite_dir) if sprite_dir else (ASSETS / "anim-parts")
    kept = {}
    for _kind, _key, rig_file in entities:
        rig = load_json(Path(parts_src) / (rig_file + ".json"))
        ids = set()
        for p in rig["parts"]:
            if p.get("spriteId"):
                ids.add(str(p["spriteId"]))
        for clip in rig["clips"].values():
            for ch in clip.get("sprites") or []:
                for k in ch.get("keys") or []:
                    sid = str(int(k.get("sprite") or 0))
                    if sid != "0":
                        ids.add(sid)
        for sid in ids:
            if sid not in index:
                continue
            kept.setdefault(sid, dpr.get(sid, DPR_MAX))
    out = []
    for sid, s in sorted(kept.items(), key=lambda kv: int(kv[0])):
        meta = index[sid]
        out.append({"name": "p" + sid, "src": sprite_dir / meta["file"],
                    "group": "battle", "sid": sid, "scale": s, "chapter": 0})
    return out


# ---------------------------------------------------------------- 打包与输出

def apply_size(it):
    """补上目标像素尺寸（含降采样 / 卡面封顶）。"""
    w, h = image_size(it["src"])
    scale = it.get("scale", 1.0)
    cap = it.get("cap")
    if cap:
        longest = max(w, h)
        if longest > cap:
            scale = min(scale, cap / float(longest))
    it["w"] = max(1, int(round(w * scale)))
    it["h"] = max(1, int(round(h * scale)))
    # 降采样比只按内容算：补边进来的那几列不属于「屏上尺寸 / 贴图像素」
    it["scale"] = it["w"] / float(w)
    it["src_w"], it["src_h"] = w, h
    if "sid" in it:
        if SOLID:
            # 边界交给引擎的 solid 机制（四边各 1px + 复制边缘）
            it["solid"] = True
            it["pad"] = 0
        else:
            # 骨骼部件：四周留 1px 空白（原因见 PAD）
            it["pad"] = PAD
            it["w"] += 2 * PAD
            it["h"] += 2 * PAD
    return it


def write_group(group, pages, out_dir):
    bundle_dir = out_dir / group
    bundle_dir.mkdir(parents=True, exist_ok=True)
    entries = []
    for pi, pg in enumerate(pages):
        canvas = Image.new("RGBA", (PAGE, PAGE), (0, 0, 0, 0))
        for it in pg["items"]:
            with Image.open(it["src"]) as im:
                im = im.convert("RGBA")
                pad = it.get("pad", 0)
                cw, ch = it["w"] - 2 * pad, it["h"] - 2 * pad
                if (cw, ch) != im.size:
                    im = im.resize((cw, ch), Image.LANCZOS)
                canvas.paste(pad_image(im, pad), (it["x"], it["y"]))
            entries.append((it["name"], "%s/p%02d.png" % (group, pi),
                            it["x"], it["y"], it["w"], it["h"], it.get("solid", False)))
        canvas.save(bundle_dir / ("p%02d.png" % pi), "PNG", optimize=True)
        canvas.close()
    # 上一次打包留下的多余页（页数变少时）要清掉，免得 build/ 里越积越多
    for stale in bundle_dir.glob("p*.png"):
        if stale.name not in set(e[1].rsplit("/", 1)[-1] for e in entries):
            stale.unlink()
    dl = out_dir / (group + ".dl")
    with dl.open("w", encoding="utf-8", newline="\n") as f:
        for name, rel, x, y, w, h, solid in entries:
            f.write("--\nname : %s\nfilename : %s\ncx : %d\ncy : %d\ncw : %d\nch : %d\n"
                    % (name, rel, x, y, w, h))
            if solid:
                f.write("solid : true\n")
            f.write("\n")
    return entries


def summarize(groups):
    """按「精灵像素总面积 / 页面积 × 填充率」估显存，而不是数自己装的页：
    引擎会在 load_sprites 时重新装箱，显存只取决于总面积。"""
    rows = []
    for group in sorted(groups):
        items = groups[group]
        texels = sum(it["w"] * it["h"] for it in items)
        pages = max(1, int(math.ceil(texels / (PAGE * PAGE * FILL_EST)))) if items else 0
        rows.append({
            "group": group,
            "items": len(items),
            "source_px": sum(it["src_w"] * it["src_h"] for it in items),
            "texel_px": texels,
            "pages": pages,
            "vram_mb": round(pages * VRAM_PER_PAGE / 1048576.0, 1),
        })
    return rows, sum(r["pages"] for r in rows)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--report", action="store_true", help="只算预算，不写文件")
    ap.add_argument("--all-rigs", action="store_true",
                    help="预算里按全量骨架口径估算（需要 --rig-src 指向完整 anim-rigs）")
    ap.add_argument("--rig-src", default=str(ASSETS / "anim-rigs"))
    ap.add_argument("--parts-index", default="",
                    help="默认 assets/anim-parts/index.json；投影时可用完整快照")
    ap.add_argument("--sprite-dir", default="",
                    help="部件贴图目录（默认 assets/anim-parts；可指向工程外完整集）")
    ap.add_argument("--manifest", default="",
                    help="默认 tools/manifest/rig_entities.json；可指向 .full.json")
    ap.add_argument("--assert-mb", type=float, default=0.0,
                    help="显存估算超过该值就退出码 1（CI 门禁用）")
    args = ap.parse_args()

    index_path = args.parts_index
    sprite_dir = Path(args.sprite_dir) if args.sprite_dir else (ASSETS / "anim-parts")
    if not index_path:
        index_path = str(sprite_dir / "index.json")
        if args.all_rigs:
            sibling = Path(args.rig_src).parent / "anim-parts" / "index.json"
            if sibling.exists():
                index_path = str(sibling)
    index = load_json(index_path)
    print("parts index: %s (%d sprites)" % (index_path, len(index)))
    entities = load_entities(args.manifest or None)

    if args.all_rigs:
        # 投影：全量骨架（含未被任何关卡引用的），只用于估算分辨率裁剪后的总量。
        # 植物/僵尸没有元数据可区分，按名字启发式（误差 ~10%，不影响结论量级）。
        entities = []
        for p in sorted(Path(args.rig_src).glob("*.json")):
            if p.stem == "index":
                continue
            kind = "zombies" if ZOMBIE_RE.search(p.stem) else "plants"
            entities.append((kind, p.stem, p.stem))
        print("projection: %d rigs from %s" % (len(entities), args.rig_src))

    dpr = plan_parts([e for e in entities], index, args.rig_src)
    groups = {"ui": [], "battle": [], "cards": []}
    for it in _ui_items() + _bg_items() + _fx_items() + card_items(entities):
        if not Path(it["src"]).exists():
            continue
        groups[it["group"]].append(apply_size(it))
    if not args.all_rigs:
        parts = part_items(entities, index, dpr, args.rig_src, sprite_dir)
        for it in parts:
            if Path(it["src"]).exists():
                groups["battle"].append(apply_size(it))
    else:
        # 投影：只按 index 元数据估算，不解码
        for sid, s in dpr.items():
            meta = index.get(sid)
            if not meta:
                continue
            _pad = 0 if SOLID else PAD
            it = {"name": "p" + sid, "src_w": meta["width"], "src_h": meta["height"],
                  "scale": s, "pad": _pad, "solid": SOLID}
            it["w"] = max(1, int(round(meta["width"] * s))) + 2 * _pad
            it["h"] = max(1, int(round(meta["height"] * s))) + 2 * _pad
            groups["battle"].append(it)

    rows, total_pages = summarize(groups)
    print("")
    print("  %-8s %7s %10s %10s %6s %8s"
          % ("group", "items", "source_px", "texel_px", "pages", "vram_mb"))
    for r in rows:
        print("  %-8s %7d %10.1fM %9.1fM %6d %8.1f"
              % (r["group"], r["items"], r["source_px"] / 1e6,
                 r["texel_px"] / 1e6, r["pages"], r["vram_mb"]))
    total_vram = total_pages * VRAM_PER_PAGE / 1048576.0
    print("  %-8s %7s %10s %10s %6d %8.1f"
          % ("total", "", "", "", total_pages, total_vram))
    print("")

    if args.assert_mb and total_vram > args.assert_mb:
        print("FAIL 显存估算 %.1fMB 超过上限 %.1fMB" % (total_vram, args.assert_mb),
              file=sys.stderr)
        return 1

    if args.report:
        return 0

    OUT.mkdir(parents=True, exist_ok=True)
    GEN.mkdir(parents=True, exist_ok=True)
    atlas = []
    parts_plan = {}
    for group in sorted(groups):
        items = groups[group]
        pages = pack(items) if items else []
        write_group(group, pages, OUT)
        for it in items:
            atlas.append((it["name"], group, it["w"], it["h"]))
            if "sid" in it:
                f = 1.0 / it["scale"]
                parts_plan[it["sid"]] = {
                    "w": it["w"], "h": it["h"], "f": round(f, 6),
                    "pad": it.get("pad", 0),
                    "file": "%s/p%02d.png" % (group, it["page"]),
                }
        print("  %-8s %d items -> %d pages, %s.dl"
              % (group, len(items), len(pages), group))

    with (GEN / "atlas.lua").open("w", encoding="utf-8", newline="\n") as f:
        f.write("-- generated by tools/atlas_plan.py; do not edit\nreturn {\n")
        for name, group, w, h in atlas:
            f.write("\t[%s] = { bundle = %s, w = %d, h = %d },\n"
                    % (lua_str(name), lua_str(group), w, h))
        f.write("}\n")

    (OUT / "parts_plan.json").write_text(
        json.dumps(parts_plan, ensure_ascii=False, sort_keys=True), encoding="utf-8")
    (OUT / "budget.json").write_text(
        json.dumps({"page": PAGE, "vram_per_page_mb": round(VRAM_PER_PAGE / 1048576.0, 1),
                    "groups": rows}, ensure_ascii=False, indent=2), encoding="utf-8")
    print("ok: gen/data/atlas.lua, build/atlas/{ui,battle,cards}.dl, budget.json")
    return 0


if __name__ == "__main__":
    sys.exit(main())
