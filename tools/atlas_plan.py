#!/usr/bin/env python3
"""图集规划与打包（P2）：把正式切片按「装载时机」分成少数几个大包。

分包口径（Web 边玩边下，见 docs/asset-streaming.md）
--------------------------------------------------
soluna 的 spritemgr 没有卸载 API，页只增不减；但 load_sprites 会往「最后一页」
里继续装（装不下才新开页），所以按需追加包只多一次页尾重排重传，不会每包浪费
一整页（详见 docs/issue-atlas-page-waste.md）。据此把战斗素材按「297 关播放序
首次使用」切成一串小包：
  ui / cards 保持单包（首屏、选关）
  battle_00.. 每包 ≈ 1 页原始像素，关卡需要时再下载
  battle_extra 未被任何关卡引用的素材，正常流程不下载
每个 sprite 只归属一个包（同名 sprite 在引擎里只能有一份）。native 与
PVZ_STREAM=0 仍可一次 ensure 全部包（src/view/sprites.lua 的 load()）。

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
gen/data/stream.lua             流式加载：包顺序 / 每包文件 / 实体 -> 包（运行时门控用）
build/stream_plan.json          同一份数据的 JSON（website 生成分层 manifest 用）
build/atlas/parts_plan.json     部件 sid -> { w, h, f, pad, file }（export_rig  用）
build/atlas/entity_bundles.json 实体 id -> { bundles, rig }（export_rig 写 bundle 字段用）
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
import os
import re
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

from PIL import Image

from assets_closure import card_entries

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "assets"
OUT = ROOT / "build" / "atlas"
GEN = ROOT / "gen" / "data"
MANIFEST = ROOT / "tools" / "manifest" / "rig_entities.json"

PAGE = 2048
VRAM_PER_PAGE = PAGE * PAGE * 4
# 引擎用 stb_rect_pack 重新装箱，实测填充率 ~85~90%；预算按 90% 估，宁可高估
FILL_EST = 0.90
# 实体在屏幕上的目标高度（src/view/actors.lua 的 PLANT_HEIGHT / ZOMBIE_HEIGHT）
TARGET_H = {"plants": 118, "zombies": 190}
# 卡面立绘的长边上限（HUD 里最大画到 66px，选关卡片也远小于此）
CARD_MAX = 160
# 满屏场景背景按设计分辨率保留，放大到 1280 会糊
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

# 流式分包：每个战斗包的像素预算（≈1 页原始像素）。超出就切下一个包。
# 包越小，进关要下的字节越少；页尾重排重传的次数变多（每次进关 1~2 次，毫秒级）。
BUNDLE_TEXEL = int(PAGE * PAGE * FILL_EST)
# 任何一关都要的包：特效/弹道在这里，也保证第一包总是最早被下载
STREAM_COMMON = "battle_00"
# 客户端关卡里的实体字段（与 tools/assets_closure.py / gen_data.py 同口径）
STAGE_ENTITY_FIELDS = ("usePlant", "zombiesToAppear", "prePlant", "izPlants", "izZombies")
STREAM_PLAN = ROOT / "build" / "stream_plan.json"
ENTITY_BUNDLES = OUT / "entity_bundles.json"
# 延迟到选关前才需要的美术字体。字体已改为优先系统字体（见 src/boot/fonts.lua），
# 内置 Noto 小字库随站点 boot 一起交付（make font），不占图集。
DEFER_FONTS = []
_STAGE_REQUESTS = None

# 试上游 76ebe61 的 solid 机制（issue #127）：.dl 里给每个部件标 solid : true，
# 引擎负责在装箱时四边各留 1px 并从源页复制边缘（相当于引擎版 extrude）。
# 打开时 PAD 失效（矩形尺寸不变，边框由引擎管理），两边别同时开。
SOLID = False

# 自绘 UI 不再打包客户端 UI 切片；图集只剩 cards + battle_*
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
    scenes = base / "scenes"
    if scenes.exists():
        for src in sorted(scenes.glob("*.webp")):
            out.append({"name": "bg_" + src.stem, "src": src, "group": "battle",
                        "chapter": 0, "cap": BG_CAP})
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
            # 玩法单图（mower/mower.webp）用 fx_<目录名>，其余保持 fx_<目录>_<文件名>
            if src.stem.lower() == sub.name.lower():
                name = "fx_" + sub.name
            else:
                name = "fx_%s_%s" % (sub.name, src.stem)
            out.append({"name": name, "src": src, "group": "battle", "chapter": 0})
    return out


def card_items():
    """cards 包的卡面立绘：名字直接用实体 id（HUD 的 sprites.get(kind) 免改）。

    口径统一放在 tools/assets_closure.py：骨架清单 + 关卡引用里没有骨架但有立绘的实体
    （IceZombie / DancerPolZombie / plant-0222 …），否则这些卡永远没有图。
    """
    out = []
    for name, src in card_entries():
        out.append({"name": name, "src": src, "group": "cards",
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

    返回 (items, rig_sids)：rig_sids[rig 文件] = {sid...}，流式分包按它算
    「某实体需要哪些包」。
    """
    sprite_dir = Path(sprite_dir) if sprite_dir else (ASSETS / "anim-parts")
    kept = {}
    rig_sids = {}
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
        rig_sids[rig_file] = {sid for sid in ids if sid in index}
        for sid in ids:
            if sid not in index:
                continue
            kept.setdefault(sid, dpr.get(sid, DPR_MAX))
    out = []
    for sid, s in sorted(kept.items(), key=lambda kv: int(kv[0])):
        meta = index[sid]
        out.append({"name": "p" + sid, "src": sprite_dir / meta["file"],
                    "group": "battle", "sid": sid, "scale": s, "chapter": 0})
    return out, rig_sids


# ---------------------------------------------------------------- 流式分包

def stage_requests():
    """297 关的需求：[(sceneKey, [实体 id...])]，按「冒险 205 后 IZ 92」排。

    顺序只影响「某个部件第一次被哪一关用到」的归属（也就是下载顺序）：
    选关页默认先开冒险，所以冒险在前，玩家顺着玩时每关新增的包最少。
    直接读客户端原始表，不需要 gen_data 的关卡 id（运行时的关卡->包映射
    按实体算，见 gen/data/stream.lua）。
    """
    global _STAGE_REQUESTS
    if _STAGE_REQUESTS is not None:
        return _STAGE_REQUESTS
    data = load_json(ROOT / "data" / "client" / "stages.json") or {}
    adv, iz = [], []
    for stage in data.get("stages") or []:
        ids = []
        for key in STAGE_ENTITY_FIELDS:
            for it in (stage.get(key) or []):
                if isinstance(it, dict) and it.get("id"):
                    ids.append(it["id"])
        row = (stage.get("sceneKey"), ids)
        (adv if stage.get("kind") == "level" else iz).append(row)
    _STAGE_REQUESTS = adv + iz
    return _STAGE_REQUESTS


def entity_rig_files(manifest_data, aliases):
    """实体 id -> { rig: 骨架文件, key: 清单键 }。

    rig 用于查 rig_sids（部件归属）；key 决定 gen/rigs/<key>.lua 的文件名
    （export_rig 按清单键写文件，别名源没有自己的 lua）。
    """
    out = {}
    for kind in ("plants", "zombies"):
        for key, rig in (manifest_data.get(kind) or {}).items():
            out[key] = {"rig": rig, "key": key}
    for kind in ("plants", "zombies"):
        for src, dst in (aliases.get(kind + "s") or {}).items():
            if dst and dst in out:
                out.setdefault(src, out[dst])
    return out


def split_battle(parts, bgs, fxs, rig_sids, manifest_data, aliases):
    """按「关卡顺序首次使用」把战斗素材分到 battle_00.. / battle_extra。

    - 特效/弹道（fx）任何一关都要用，放第一包；
    - 场景背景按其场景第一次出现的那一关归包；
    - 同一实体的部件只进同一包（切包只发生在实体之间）；
    - 没被任何关卡引用的部件/背景单独 battle_extra（正常流程不下载）。
    """
    rig_of = entity_rig_files(manifest_data, aliases)
    by_name = {it["name"]: it for it in parts}
    bg_by_name = {it["name"]: it for it in bgs}
    bundles = []
    cur = {"items": [], "texel": 0}
    taken = {}

    def flush():
        nonlocal cur
        if cur["items"]:
            bundles.append(cur)
        cur = {"items": [], "texel": 0}

    def take(group):
        """group: [item]；整组一起进当前包（保证同一实体不被切到两个包）。"""
        nonlocal cur
        group = [it for it in group if it is not None and it["name"] not in taken]
        if not group:
            return
        size = sum(it.get("w", 0) * it.get("h", 0) for it in group)
        if cur["items"] and cur["texel"] + size > BUNDLE_TEXEL:
            flush()
        for it in group:
            cur["items"].append(it)
            taken[it["name"]] = True
        cur["texel"] += size

    take(fxs)
    for scene, ids in stage_requests():
        take([bg_by_name.get("bg_" + scene)] if scene else [])
        seen = set()
        for eid in ids:
            info = rig_of.get(eid)
            if not info or info["rig"] in seen:
                continue
            seen.add(info["rig"])
            take([by_name.get("p" + sid) for sid in sorted(rig_sids.get(info["rig"], ()))])
    flush()

    extra = [it for it in parts + bgs if it["name"] not in taken]
    if extra:
        bundles.append({"items": extra, "texel": 0, "extra": True})

    out = []
    for i, b in enumerate(bundles):
        name = "battle_extra" if b.get("extra") else "battle_%02d" % i
        out.append((name, b["items"]))
    return out, rig_of


def stream_index(groups, order, rig_of, rig_sids):
    """生成运行时门控数据：实体 -> { bundles, rig }、场景 -> 包。"""
    item_bundle = {}
    for group, items in groups.items():
        for it in items:
            item_bundle[it["name"]] = group
    rank = {name: i for i, name in enumerate(order)}

    entities = {}
    for eid, info in rig_of.items():
        got = []
        for sid in sorted(rig_sids.get(info["rig"], ())):
            b = item_bundle.get("p" + sid)
            if b and b not in got:
                got.append(b)
        if not got:
            continue
        got.sort(key=lambda name: rank.get(name, 999))
        # 骨架按包聚合成一个 gen/rigs/tier_<包>.lua（显小请求数）：门控时只看这个文件
        entities[eid] = {"bundles": got, "rig": rig_tier_file(got[0])}

    scenes = {}
    for scene, _ids in stage_requests():
        if scene and scene not in scenes:
            b = item_bundle.get("bg_" + scene)
            if b:
                scenes[scene] = b
    return entities, scenes


def rig_tier_file(bundle):
    return "gen/rigs/tier_%s.lua" % bundle


def initial_bundles(entities, scenes, count):
    """前 count 关（播放序）用到的包 + 公共包 + 卡面：手机小包里预置的部分。"""
    need = {STREAM_COMMON, "cards"}
    if count <= 0:
        return set()
    for scene, ids in stage_requests()[:count]:
        bg = scenes.get(scene) if scene else None
        if bg:
            need.add(bg)
        for eid in ids:
            info = entities.get(eid)
            if info:
                need.update(info["bundles"])
    return need


def lua_bundle_files(group):
    """包的文件清单（.dl + 页图），运行时用来看「是否已经到本地」。"""
    files = ["build/atlas/%s.dl" % group]
    pages = sorted((OUT / group).glob("p*.png")) if (OUT / group).exists() else []
    files += [str(p.relative_to(ROOT)).replace("\\", "/") for p in pages]
    return files


def bytes_of(paths):
    total = 0
    for p in paths:
        path = ROOT / p
        if path.exists():
            total += path.stat().st_size
    return total


def write_stream(groups, order, rig_of, rig_sids, mode="stream", initial_levels=0):
    """gen/data/stream.lua + build/stream_plan.json + entity_bundles.json。

    mode 只决定「怎么交付」（运行时是否流式），分包口径不变：
      stream  启动只拿 boot，其余按需 + 后台预取（Web 默认）
      all     启动拿全部（不做边玩边下的构建）；Lua 走 sprites.load()
    initial_levels > 0 时把「前 N 关用到的包」标 initial=true，给手机小包预置用。
    """
    entities, scenes = stream_index(groups, order, rig_of, rig_sids)
    initial = initial_bundles(entities, scenes, initial_levels)

    meta = {}
    for group in order:
        files = lua_bundle_files(group)
        meta[group] = {
            "dl": "build/atlas/%s.dl" % group,
            "files": files,
            "bytes": bytes_of(files),
            "items": len(groups.get(group) or []),
        }

    # 每包的 rig lua：骨架已按包聚合成一个文件，随包下载（见 export_rig.py）
    rig_files = {group: [] for group in order}
    for _eid, info in entities.items():
        rig_files.setdefault(info["bundles"][0], [])
        if info["rig"] not in rig_files[info["bundles"][0]]:
            rig_files[info["bundles"][0]].append(info["rig"])

    with (GEN / "stream.lua").open("w", encoding="utf-8", newline="\n") as f:
        f.write("-- generated by tools/atlas_plan.py; do not edit\n")
        f.write("-- Web 边玩边下：包顺序 / 每包文件 / 实体 -> 包。见 docs/asset-streaming.md\n")
        f.write("return {\n")
        f.write("\tmode = %s,\n" % lua_str(mode))
        f.write("\tboot = { },\n")
        f.write("\tcommon = %s, -- 任何一关都要的包（背景/弹道/特效）\n" % lua_str(STREAM_COMMON))
        f.write("\torder = { %s },\n" % ", ".join(lua_str(b) for b in order))
        f.write("\tbundles = {\n")
        for group in order:
            info = meta[group]
            f.write("\t\t[%s] = { initial = %s, dl = %s, bytes = %d, items = %d, files = {\n"
                    % (lua_str(group), "true" if group in initial else "false",
                       lua_str(info["dl"]), info["bytes"], info["items"]))
            for path in info["files"]:
                f.write("\t\t\t%s,\n" % lua_str(path))
            f.write("\t\t} },\n")
        f.write("\t},\n")
        f.write("\tentities = {\n")
        for eid in sorted(entities):
            info = entities[eid]
            f.write("\t\t[%s] = { bundles = { %s }, rig = %s },\n"
                    % (lua_str(eid), ", ".join(lua_str(b) for b in info["bundles"]),
                       lua_str(info["rig"])))
        f.write("\t},\n")
        f.write("\tscenes = {\n")
        for scene in sorted(scenes):
            f.write("\t\t[%s] = %s,\n" % (lua_str(scene), lua_str(scenes[scene])))
        f.write("\t},\n")
        f.write("}\n")

    # 站点清单只留「怎么拉」这一件事；boot/order 的口径在 stream.lua，不在此重复
    plan = {
        "mode": mode,
        "initial_levels": int(initial_levels),
        "tiers": [],
    }
    for group in order:
        files = list(meta[group]["files"]) + sorted(rig_files.get(group) or [])
        if group == "cards":
            files += [f for f in DEFER_FONTS if (ROOT / f).exists()]
        plan["tiers"].append({"name": group,
                              "initial": group in initial,
                              "files": files})
    STREAM_PLAN.parent.mkdir(parents=True, exist_ok=True)
    STREAM_PLAN.write_text(json.dumps(plan, ensure_ascii=False, indent=2), encoding="utf-8")

    ENTITY_BUNDLES.write_text(
        json.dumps({k: v for k, v in sorted(entities.items())},
                   ensure_ascii=False, indent=1), encoding="utf-8")

    boot_bytes = 0
    tier_bytes = {g: meta[g]["bytes"] + bytes_of(rig_files.get(g) or []) + (
        bytes_of(DEFER_FONTS) if g == "cards" else 0) for g in order if g in meta}
    print("  stream: %d tiers, boot %.1fMB, cards %.1fMB, battle avg %.1fMB"
          % (len(plan["tiers"]), boot_bytes / 1e6, tier_bytes.get("cards", 0) / 1e6,
             sum(v for k, v in tier_bytes.items() if k.startswith("battle"))
             / max(1, sum(1 for k in tier_bytes if k.startswith("battle"))) / 1e6))

    # 单关下载预算（冷启动直接进这一关时要拉多少）：按实体包 + 公共包 + 卡面 + 背景取并集
    worst, worst_mb = None, 0.0
    for scene, ids in stage_requests():
        need = {STREAM_COMMON, "cards"}
        bg = scenes.get(scene) if scene else None
        if bg:
            need.add(bg)
        for eid in ids:
            info = entities.get(eid)
            if info:
                need.update(info["bundles"])
        total = sum(tier_bytes.get(g, 0) for g in need)
        if total > worst_mb:
            worst, worst_mb = scene, total
    print("  stream: 冷启动单关最多 %.1fMB（背景 %s，含公共包与卡面）"
          % (worst_mb / 1e6, str(worst)))
    return plan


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


# ---------------------------------------------------------------- 并行落盘

# 全量口径 41 个包、6000 多张部件贴图，位图渲染（open→Lanczos→paste→PNG
# optimize）是纯 CPU 活，单进程要 100s 量级。包与包之间不共享任何状态（各自写
# build/atlas/<包>/ 与 <包>.dl），所以按包并行最安全；装箱（pack）必须留在
# 主进程，因为 item 的 x/y/page 后面还要用来写 parts_plan / atlas.lua。
def _write_group_job(plan):
    group, pages, out_dir = plan
    return write_group(group, pages, Path(out_dir))


def write_groups(order, groups, out_dir, jobs=0):
    """按 order 逐包落盘；能并行时把任务交给进程池，日志仍按 order 顺序输出。"""
    plans = []
    for group in order:
        items = groups[group]
        plans.append((group, pack(items) if items else [], len(items)))
    workers = jobs if jobs > 0 else (os.cpu_count() or 1)
    workers = max(1, min(workers, len(plans)))
    if workers > 1:
        with ProcessPoolExecutor(max_workers=workers) as pool:
            # map 保序：某个包失败时先拿到的就是靠前那个包的异常，好定位
            for _ in pool.map(_write_group_job,
                              [(g, pages, str(out_dir)) for g, pages, _ in plans]):
                pass
    else:
        for group, pages, _ in plans:
            write_group(group, pages, out_dir)
    for group, pages, count in plans:
        print("  %-12s %d items -> %d pages, %s.dl"
              % (group, count, len(pages), group))


def summarize(groups, order=None):
    """按「精灵像素总面积 / 页面积 × 填充率」估显存，而不是数自己装的页：
    引擎会在 load_sprites 时重新装箱，显存只取决于总面积。

    流式分包后 battle_* 共用一个 sprite bank，按 order 顺序累积装箱：每包的
    页数取「累积后的总页数 - 之前的页数」，否则会把每个小包都算成整页，
    把显存估成包数 × 16MB。"""
    rank = {name: i for i, name in enumerate(order)} if order else {}
    banks = {}
    rows = []
    for group in sorted(groups, key=lambda g: (rank.get(g, 10 ** 6), g)):
        items = groups[group]
        texels = sum(it["w"] * it["h"] for it in items)
        # battle_* 同 bank（引擎里是一个 sprite_bank 连续装）；其他包各自独立
        bank = "battle" if group.startswith("battle") else group
        before = banks.get(bank, 0)
        after = before + texels
        pages = 0
        if items:
            unit = PAGE * PAGE * FILL_EST
            pages = int(math.ceil(after / unit)) - int(math.ceil(before / unit))
            pages = max(pages, 0)
        banks[bank] = after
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
    ap.add_argument("--mode", choices=("stream", "all"), default="stream",
                    help="交付模式：stream=启动只拿 boot（Web 默认）；all=启动拿全部")
    ap.add_argument("--initial-levels", type=int, default=0,
                    help="把前 N 关（播放序）用到的包标为 initial，供手机小包预置")
    ap.add_argument("--jobs", type=int, default=0,
                    help="打包进程数（默认按 CPU 核数；1 = 串行）")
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
    # 先按“归属”分类：cards 单包，战斗素材再按关卡首用分包
    battle_items, card_list = [], []
    for it in _bg_items() + _fx_items() + card_items():
        if not Path(it["src"]).exists():
            continue
        it = apply_size(it)
        if it["group"] == "cards":
            card_list.append(it)
        else:
            battle_items.append(it)

    groups = {"cards": card_list}
    order = ["cards"]
    rig_of, rig_sids = {}, {}
    if not args.all_rigs:
        parts, rig_sids = part_items(entities, index, dpr, args.rig_src, sprite_dir)
        parts = [apply_size(it) for it in parts if Path(it["src"]).exists()]
        bgs = [it for it in battle_items if it["name"].startswith("bg_")]
        fxs = [it for it in battle_items if not it["name"].startswith("bg_")]
        manifest_id = args.manifest or MANIFEST
        manifest_data = load_json(manifest_id)
        aliases = load_json(ROOT / "tools" / "manifest" / "aliases.json") or {}
        battle_groups, rig_of = split_battle(parts, bgs, fxs, rig_sids, manifest_data, aliases)
        for name, items in battle_groups:
            groups[name] = items
            order.append(name)
    else:
        # 投影：只按 index 元数据估算，不解码
        groups = {"cards": card_list, "battle": []}
        order = ["cards", "battle"]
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

    rows, total_pages = summarize(groups, order)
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
    # 落盘（页图 + .dl）按包并行；pack 在里面同步做，所以下面还能读 it["page"]
    write_groups(order, groups, OUT, args.jobs)
    atlas = []
    parts_plan = {}
    for group in order:
        items = groups[group]
        for it in items:
            atlas.append((it["name"], group, it["w"], it["h"]))
            if "sid" in it:
                f = 1.0 / it["scale"]
                parts_plan[it["sid"]] = {
                    "w": it["w"], "h": it["h"], "f": round(f, 6),
                    "pad": it.get("pad", 0),
                    "file": "%s/p%02d.png" % (group, it["page"]),
                }
    # 上一次打包留下、这次不再产出的包（目录与 .dl）要清掉：
    # website 的 prepare-runtime 会整目录搬 build/atlas，残留页图会白白进首屏清单。
    keep = set(order)
    for stale in sorted(OUT.glob("*")):
        if stale.is_dir() and stale.name not in keep:
            for f in stale.glob("*"):
                f.unlink()
            stale.rmdir()
        elif stale.suffix == ".dl" and stale.stem not in keep:
            stale.unlink()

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
                    "order": order, "groups": rows}, ensure_ascii=False, indent=2),
        encoding="utf-8")
    if not args.all_rigs:
        write_stream(groups, order, rig_of, rig_sids,
                     mode=args.mode, initial_levels=args.initial_levels)
    print("ok: gen/data/atlas.lua + stream.lua, build/atlas/*.dl（%d 包）, budget.json"
          % len(order))
    return 0


if __name__ == "__main__":
    sys.exit(main())
