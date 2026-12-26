#!/usr/bin/env python3
"""导出客户端骨骼动画（rig JSON + 部件贴图）为 soluna 可用的 Lua 表与 PNG bundle。

数据来源（网页版工作区，首次会同步进 assets/ 快照，保证工程自包含）：
  <src>/anim-rigs/<file>.json
  <src>/anim-parts/<spriteId>.webp + index.json

输出：
  assets/anim-rigs/<file>.json      快照
  assets/anim-parts/<id>.webp       快照 + index.json（仅含被引用 sprite）
  gen/rigs/<Key>.lua                运行时骨架数据（曲线已按部件索引压缩）
  gen/rigs.lua                      索引：内容高度 / 脚底偏移 / bundle

部件贴图不再按实体分包：引擎没有图集卸载 API，但会往最后一页里继续装，所以部件与
背景/特效按「297 关播放序首次使用」切成 build/atlas/battle_NN（Web 边玩边下，见
docs/asset-streaming.md），名字固定 p<sid>，由 tools/atlas_plan.py 全局去重 + 分辨率裁剪。
包名从 build/atlas/entity_bundles.json 读；缺它时退回单包 battle。
本脚本只写 gen/rigs，需要先跑 make assets。

用法：python3 tools/export_rig.py [--src /path/to/public/assets]

默认只读工程内快照 assets/anim-rigs 与 assets/anim-parts，不动快照；
只有显式给 --src（网页版工作区）时才把清单引用到的 rig/部件回写进 assets/。
"""
import argparse
import copy
import json
import math
import shutil
from pathlib import Path

from arm_loss import arm_loss

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "tools" / "manifest" / "rig_entities.json"
# 画序纠正白名单：叶尖类部件压到叶片之下（见 docs/anim-review.md「叶尖缝」）。
# 结构 { rig_file: { 部件名: 新 order } }；由 tools/seam_scan.py 产候选、人工确认。
SEAM_FIXES = ROOT / "tools" / "manifest" / "seam_order_fixes.json"

ANIM_RIGS = ROOT / "assets" / "anim-rigs"
ANIM_PARTS = ROOT / "assets" / "anim-parts"
# 运行时目录（可用 --rig-dir / --parts-dir 指向工程外的全量集；工程内快照已含
# 被清单引用到的全部骨架与部件，随仓库提交）
RIG_DIR = ANIM_RIGS
PARTS_DIR = ANIM_PARTS
GEN_RIGS = ROOT / "gen" / "rigs"
# atlas_plan.py 产出：sid -> { w, h, f, file }（w/h 是裁过分辨率的贴图尺寸，f 是放大倍数）
PARTS_PLAN = ROOT / "build" / "atlas" / "parts_plan.json"
# 实体 -> 所属流式包（Web 边玩边下）；缺这个文件时退回旧的单包口径
ENTITY_BUNDLES = ROOT / "build" / "atlas" / "entity_bundles.json"
BATTLE_BUNDLE = "battle"


def load_plan():
	if not PARTS_PLAN.exists():
		raise SystemExit("缺少 %s（先跑 make assets）" % PARTS_PLAN.relative_to(ROOT))
	return json.loads(PARTS_PLAN.read_text(encoding="utf-8"))


def num(v):
    """紧凑数字：去掉多余小数，保留 4 位。"""
    r = round(float(v), 4)
    if r == int(r):
        return str(int(r))
    return ("%.4f" % r).rstrip("0").rstrip(".")


def lua_str(s):
    return '"%s"' % s.replace("\\", "\\\\").replace('"', '\\"')


def load_manifest(path=None):
    data = json.loads(Path(path or MANIFEST).read_text(encoding="utf-8"))
    items = []
    # props：割草机/泳池清洁车这类玩法道具，骨架结构与实体一致，只是没有关卡引用
    for kind in ("plants", "zombies", "props"):
        for key, rig_file in data.get(kind, {}).items():
            items.append((kind, key, rig_file))
    return items


def sync_assets(items, src):
    """把用到的 rig JSON 与部件贴图拷进工程快照。"""
    rig_src = src / "anim-rigs"
    parts_src = src / "anim-parts"
    index = json.loads((parts_src / "index.json").read_text(encoding="utf-8"))
    ANIM_RIGS.mkdir(parents=True, exist_ok=True)
    ANIM_PARTS.mkdir(parents=True, exist_ok=True)

    wanted = {}
    for kind, _key, rig_file in items:
        rig = json.loads((rig_src / (rig_file + ".json")).read_text(encoding="utf-8"))
        for part in rig["parts"]:
            if part.get("spriteId"):
                wanted[str(part["spriteId"])] = True
        for clip in rig["clips"].values():
            for ch in clip.get("sprites") or []:
                for k in ch.get("keys") or []:
                    sid = int(k.get("sprite") or 0)
                    if sid:
                        wanted[str(sid)] = True
        arm = arm_loss(rig) if kind == "zombies" else None
        if arm:
            for sid in arm["replace"].values():
                wanted[str(sid)] = True
        dst = ANIM_RIGS / (rig_file + ".json")
        shutil.copyfile(rig_src / (rig_file + ".json"), dst)

    subset = {}
    for sid in wanted:
        meta = index.get(sid)
        if not meta:
            continue
        subset[sid] = meta
        shutil.copyfile(parts_src / meta["file"], ANIM_PARTS / meta["file"])
    (ANIM_PARTS / "index.json").write_text(
        json.dumps(subset, ensure_ascii=False), encoding="utf-8")
    print("sync: %d rigs, %d parts -> assets/" % (len(items), len(subset)))
    return subset


def load_index():
    path = PARTS_DIR / "index.json"
    return json.loads(path.read_text(encoding="utf-8"))


def build_parts(rig):
    """建立 path -> 索引 / 父索引 表（1-based，0 表示无父）。"""
    parts = rig["parts"]
    by_path = {}
    for i, p in enumerate(parts):
        by_path[p["path"]] = i + 1
    parents, order_list = [], []
    for i, p in enumerate(parts):
        path = p["path"]
        parent = 0
        if "/" in path:
            parent = by_path.get(path.rsplit("/", 1)[0], 0)
        parents.append(parent)
        order_list.append(p.get("order") or 0)
    return by_path, parents


def _sample_curve(curves, path, t, dims):
    """线性采样 curves 里 path 对应通道在 t 时刻的分量；无该通道返回 None。"""
    for ch in curves or []:
        if ch.get("path") != path:
            continue
        keys = ch.get("keys") or []
        if not keys:
            return None
        if t <= keys[0]["t"]:
            return [float(keys[0]["v"][d]) for d in dims]
        if t >= keys[-1]["t"]:
            return [float(keys[-1]["v"][d]) for d in dims]
        for i in range(1, len(keys)):
            if keys[i]["t"] >= t:
                a, b = keys[i - 1], keys[i]
                span = float(b["t"]) - float(a["t"])
                u = (t - float(a["t"])) / span if span > 0 else 0.0
                return [float(a["v"][d]) + (float(b["v"][d]) - float(a["v"][d])) * u
                        for d in dims]
    return None


def chain_stalks(rig):
    """把茎上下两节、头和茎顶链化，并把曲线转成相对父的局部量。

    原始动画里茎的两节和头是各自独立的节点，各绕自身中心运动，而部件图
    都是紧裁的（无重叠），播放时接口会错开几个像素（豌豆 idle 实测茎 4px、
    头 5px）。链化后上节/头继承下节的变换，接口始终对齐；头的旋转再反向
    补偿父旋转，保持竖直。
    """
    parts = rig["parts"]
    clips = list(rig["clips"].values())
    by_name = {p["name"]: p for p in parts}
    # 转换要读“改动前”的世界量，先留一份原始数据
    orig_pos = {id(c): copy.deepcopy(c.get("position") or []) for c in clips}
    orig_scale = {id(c): copy.deepcopy(c.get("scale") or []) for c in clips}
    orig_path = {p["name"]: p["path"] for p in parts}
    orig_static = {p["name"]: (list(p["position"]), list(p["scale"])) for p in parts}

    def reprefix(old, new):
        """子孙节点的 path 前缀一并更新，否则会失去父节点（被画到世界原点）。"""
        prefix = old + "/"
        for q in parts:
            if q["path"].startswith(prefix):
                q["path"] = new + q["path"][len(old):]
        for c in clips:
            for ch_name in ("position", "euler", "scale", "active", "sprites", "sorting"):
                for ch in c.get(ch_name) or []:
                    pth = ch.get("path") or ""
                    if pth.startswith(prefix):
                        ch["path"] = new + pth[len(old):]

    # --- 茎：上节挂到下节 ---
    pairs = []
    for p in parts:
        name = p["name"]
        if not name.endswith("_top"):
            continue
        bottom = by_name.get(name[:-4] + "_bottom")
        if not bottom:
            continue
        if orig_path[name].rsplit("/", 1)[0] != orig_path[bottom["name"]].rsplit("/", 1)[0]:
            continue  # 只处理平级兄弟
        pairs.append((p, bottom))
    bot_of_top = {}

    for top, bottom in pairs:
        old_path, bot_path = orig_path[top["name"]], orig_path[bottom["name"]]
        new_path = bot_path + "/" + top["name"]
        bot_of_top[top["name"]] = bottom
        bx0, by0 = orig_static[bottom["name"]][0][:2]
        bs0 = orig_static[bottom["name"]][1]

        def bstate(clip, t):
            bp = _sample_curve(clip.get("position"), bot_path, t, (0, 1)) or [bx0, by0]
            be = _sample_curve(clip.get("euler"), bot_path, t, (2,)) or [0.0]
            bs = _sample_curve(clip.get("scale"), bot_path, t, (0, 1)) or bs0
            return bp, be[0], bs

        for clip in clips:
            # 上节作为下节的刚性延伸：相对偏移取 clip 起始时刻，全程不变
            bp0, _, _ = bstate(clip, 0.0)
            wt0 = _sample_curve(orig_pos[id(clip)], old_path, 0.0, (0, 1)) or orig_static[top["name"]][0][:2]
            d0x, d0y = wt0[0] - bp0[0], wt0[1] - bp0[1]
            for ch_name in ("position", "euler", "scale"):
                for ch in clip.get(ch_name) or []:
                    if ch.get("path") != old_path:
                        continue
                    for k in ch.get("keys") or []:
                        t, v = float(k["t"]), k["v"]
                        _, _, bs = bstate(clip, t)
                        if ch_name == "position":
                            # 偏移恒定；除父缩放抵消“父拉伸推动子节点”的副作用
                            k["v"] = [round(d0x / bs[0], 6), round(d0y / bs[1], 6),
                                      v[2] if len(v) > 2 else 0.0]
                        elif ch_name == "euler":
                            # 整根茎的弯曲由下节的旋转表达，上节不再独立扭
                            k["v"] = [0.0, 0.0, 0.0]
                        else:
                            k["v"] = [round(float(v[0]) / bs[0], 6),
                                      round(float(v[1]) / bs[1], 6),
                                      v[2] if len(v) > 2 else 1.0]
                    ch["path"] = new_path
            for ch_name in ("active", "sprites", "sorting"):
                for ch in clip.get(ch_name) or []:
                    if ch.get("path") == old_path:
                        ch["path"] = new_path

        reprefix(old_path, new_path)

        p_z = orig_static[top["name"]][0][2] if len(orig_static[top["name"]][0]) > 2 else 0.0
        s_z = orig_static[top["name"]][1][2] if len(orig_static[top["name"]][1]) > 2 else 1.0
        top["position"] = [round((orig_static[top["name"]][0][0] - bx0) / bs0[0], 6),
                           round((orig_static[top["name"]][0][1] - by0) / bs0[1], 6), p_z]
        top["scale"] = [round(orig_static[top["name"]][1][0] / bs0[0], 6),
                        round(orig_static[top["name"]][1][1] / bs0[1], 6), s_z]
        top["path"] = new_path

    # --- 头：挂到茎顶，跟随茎顶并反向补偿旋转 ---
    head_pairs = []
    for p in parts:
        if not p["name"].lower().endswith("head"):
            continue
        top = by_name.get(p["name"][:-4] + "stalk_top")
        if not top or top["name"] not in bot_of_top:
            continue
        head_pairs.append((p, top, bot_of_top[top["name"]]))

    for head, top, bottom in head_pairs:
        head_path = orig_path[head["name"]]
        bot_path = orig_path[bottom["name"]]
        top_path = orig_path[top["name"]]
        new_path = top["path"] + "/" + head["name"]
        st_static = orig_static[top["name"]][1]

        for clip in clips:
            hch = None
            for ch in clip.get("position") or []:
                if ch.get("path") == head_path:
                    hch = ch
                    break
            if not hch:
                continue
            h0 = _sample_curve(orig_pos[id(clip)], head_path, 0.0, (0, 1)) or orig_static[head["name"]][0][:2]
            t0 = _sample_curve(orig_pos[id(clip)], top_path, 0.0, (0, 1)) or orig_static[top["name"]][0][:2]
            offx, offy = h0[0] - t0[0], h0[1] - t0[1]

            ekeys, skeys = [], []
            for k in hch.get("keys") or []:
                t = float(k["t"])
                be = (_sample_curve(clip.get("euler"), bot_path, t, (2,)) or [0.0])[0]
                st = _sample_curve(orig_scale[id(clip)], top_path, t, (0, 1)) or st_static[:2]
                th = math.radians(float(be))
                c, s = math.cos(th), math.sin(th)
                # 世界偏移恒定，转成父局部：R(-θ)·off / S_top
                k["v"] = [round((c * offx + s * offy) / st[0], 6),
                          round((-s * offx + c * offy) / st[1], 6),
                          k["v"][2] if len(k["v"]) > 2 else 0.0]
                ekeys.append({"t": t, "v": [0.0, 0.0, round(-float(be), 4)]})
                skeys.append({"t": t, "v": [round(1.0 / st[0], 6), round(1.0 / st[1], 6), 1.0]})
            hch["path"] = new_path

            for ch_name, keys in (("euler", ekeys), ("scale", skeys)):
                bucket = clip.setdefault(ch_name, [])
                for ch in bucket:
                    if ch.get("path") in (head_path, new_path):
                        ch["path"] = new_path
                        ch["keys"] = copy.deepcopy(keys)
                        break
                else:
                    bucket.append({"path": new_path, "keys": copy.deepcopy(keys)})
            for ch_name in ("active", "sprites", "sorting"):
                for ch in clip.get(ch_name) or []:
                    if ch.get("path") == head_path:
                        ch["path"] = new_path

        reprefix(head_path, new_path)

        hx0, hy0 = orig_static[head["name"]][0][:2]
        tx0, ty0 = orig_static[top["name"]][0][:2]
        head["position"] = [round((hx0 - tx0) / st_static[0], 6),
                            round((hy0 - ty0) / st_static[1], 6),
                            head["position"][2] if len(head["position"]) > 2 else 0.0]
        head["scale"] = [round(1.0 / st_static[0], 6), round(1.0 / st_static[1], 6), 1.0]
        head["path"] = new_path

    if pairs or head_pairs:
        msg = ", ".join(t["name"] + "->" + b["name"] for t, b in pairs)
        if head_pairs:
            msg += "; " + ", ".join(h["name"] + "->" + t["name"] for h, t, _ in head_pairs)
        print("  chain:", rig.get("file") or rig.get("key") or "?", msg)


def rest_metrics(rig, index):
    """静态姿态下的内容高度与脚底偏移（Unity 单位）。"""
    parts = rig["parts"]
    root_path = parts[0]["path"]
    _by_path, parents = build_parts(rig)
    cache = {}

    def world(i):
        if i in cache:
            return cache[i]
        p = parts[i]
        parent = parents[i]
        if parent:
            px, py, psx, psy, pr = world(parent - 1)
        else:
            px, py, psx, psy, pr = 0.0, 0.0, 1.0, 1.0, 0.0
        is_root = p["path"] == root_path
        lx, ly = (0.0, 0.0) if is_root else (p["position"][0], p["position"][1])
        sx, sy = p["scale"][0], p["scale"][1]
        c, s = math.cos(pr), math.sin(pr)
        x = px + c * lx * psx - s * ly * psy
        y = py + s * lx * psx + c * ly * psy
        cache[i] = (x, y, psx * sx, psy * sy, pr)
        return cache[i]

    min_y, max_y = float("inf"), float("-inf")
    for i, p in enumerate(parts):
        sid = str(p.get("spriteId") or 0)
        meta = index.get(sid)
        if not meta:
            continue
        _x, y, _sx, sy, _r = world(i)
        half = (meta["height"] / 2.0 / 100.0) * abs(sy)
        min_y = min(min_y, y - half)
        max_y = max(max_y, y + half)
    if not math.isfinite(min_y):
        return 1.0, 0.0, world
    return max_y - min_y, min_y, world


def muzzle_offset(rig, index, height, foot, world):
    """枪口/嘴管开口相对脚底中心的屏幕偏移（118px 高的植物基准）。

    客户端骨架里射手普遍有一个 `Shoot`/`*_mouth` 部件；它的静态世界坐标就是
    子弹该出现的位置。逻辑层以前只手调了豌豆/寒冰两套，其余射手全部退回
    豌豆的 (40,-94)，所以子弹会从身体中间或脚下冒出来。这里按骨架统一量。
    返回 None 表示这套骨架没有可用的枪口部件。
    """
    parts = rig["parts"]
    best = None
    for i, p in enumerate(parts):
        if p.get("active") is False:
            continue
        name = str(p.get("name") or "")
        low = name.lower()
        score = 0
        if name == "Shoot":
            score = 100
        elif name.startswith("Shoot"):
            score = 90
        elif "mouth" in low:
            score = 70
        elif "muzzle" in low:
            score = 80
        elif "barrel" in low:
            score = 60
        elif "fire" in low:
            score = 40
        if score and (best is None or score > best[0]):
            best = (score, i)
    if not best:
        return None
    wx, wy, _sx, _sy, _r = world(best[1])
    # PLANT_HEIGHT=118 design px（5 行草坪），与 src/view/actors.lua 同一口径。
    unit = 118.0 / height if height > 0 else 90.0
    mx, my = wx * unit, (foot - wy) * unit
    if abs(mx) > 260 or my > 40 or my < -320:
        return None
    return round(mx, 1), round(my, 1)


def pack_curve(ch):
    keys = []
    for k in ch.get("keys") or []:
        v = k["v"]
        keys.append([round(float(k["t"]), 4)] + [round(float(x), 4) for x in v])
    return keys


def sprite_table(curves, path_index):
    """换图曲线：keys 是 {t, sprite}，不是 v。"""
    out = {}
    for ch in curves or []:
        idx = path_index.get(ch["path"])
        if not idx:
            continue
        keys = []
        for k in ch.get("keys") or []:
            keys.append([round(float(k["t"]), 4), int(k.get("sprite") or 0)])
        if keys:
            out[idx] = keys
    return out


def scalar_table(curves, path_index):
    """标量曲线（显隐 / 排序）：keys 是 {t, v}，v 不是数组。"""
    out = {}
    for ch in curves or []:
        idx = path_index.get(ch["path"])
        if not idx:
            continue
        keys = []
        for k in ch.get("keys") or []:
            keys.append([round(float(k["t"]), 4), round(float(k["v"]), 4)])
        if keys:
            out[idx] = keys
    return out


def channel_table(curves, path_index, dims):
    """把 {path, keys} 列表转成按部件索引的紧凑表。dims 指定取 v 的哪几维。"""
    out = {}
    for ch in curves or []:
        idx = path_index.get(ch["path"])
        if not idx:
            continue
        keys = []
        for k in ch.get("keys") or []:
            v = k["v"]
            row = [round(float(k["t"]), 4)]
            for d in dims:
                row.append(round(float(v[d]), 4))
            keys.append(row)
        if keys:
            out[idx] = keys
    return out


def load_seam_fixes():
    """读画序纠正白名单；缺文件时返回空表（不影响正常导出）。"""
    if not SEAM_FIXES.exists():
        return {}
    try:
        return (json.loads(SEAM_FIXES.read_text(encoding="utf-8")) or {}).get("rigs") or {}
    except Exception as exc:   # 白名单写错时要看得见，不能默默失效
        raise SystemExit("seam_order_fixes.json 解析失败: %s" % exc)


def export_rig(key, rig_file, kind, index, plan, gameplay, dest):
    rig = json.loads((RIG_DIR / (rig_file + ".json")).read_text(encoding="utf-8"))
    # 注意：不要再对茎/头做链化。原始动画的平级结构在正确渲染下就是对的：
    # 早期把"茎两节各自绕中心旋转导致错位"归因于结构，实际是 Lua 播放器只有
    # 单标量缩放、茎的纵向拉伸被平均掉所致（JS 版非均匀缩放下无任何脱节）。
    # 链化头会把嘴巴等挂在头前面的部件拉开，已回退。
    parts = rig["parts"]
    by_path, parents = build_parts(rig)
    height, foot, rest_world = rest_metrics(rig, index)
    muzzle = gameplay[key] if key in gameplay else muzzle_offset(rig, index, height, foot, rest_world)
    root_path = parts[0]["path"]

    lines = []
    lines.append("-- generated by tools/export_rig.py; do not edit")
    lines.append("return {")
    lines.append("\tkey = %s," % lua_str(key))
    lines.append("\tfile = %s," % lua_str(rig_file))
    lines.append("\tkind = %s," % lua_str(kind))
    lines.append("\theight = %s," % num(height))
    lines.append("\tfoot = %s," % num(foot))
    if muzzle:
        lines.append("\tmuzzle = { %s, %s }," % (num(muzzle[0]), num(muzzle[1])))
    lines.append("\tparts = {")
    # 白名单按 rig JSON 文件名记录；快照里的 rig_file 可能带 Prefab 后缀
    # （实体 SunFlower -> 文件 SunflowerPrefab），按实体键再查一次。
    seam = load_seam_fixes()
    fixes = seam.get(rig_file) or seam.get(key) or {}
    fixed = 0
    for i, p in enumerate(parts):
        sid = int(p.get("spriteId") or 0)
        meta = index.get(str(sid)) if sid else None
        w = meta["width"] if meta else 0
        h = meta["height"] if meta else 0
        px, py = (meta["pivot"][0], meta["pivot"][1]) if meta else (0.5, 0.5)
        is_root = p["path"] == root_path
        lx, ly = (0.0, 0.0) if is_root else (p["position"][0], p["position"][1])
        active = "true" if p.get("active", True) is not False else "false"
        order = int(p.get("order") or 0)
        if p["name"] in fixes:
            v = fixes[p["name"]]
            order = int(v["order"] if isinstance(v, dict) else v)
            fixed += 1
        lines.append(
            '\t\t{ name = %s, parent = %d, order = %d, sprite = %d, w = %s, h = %s,'
            ' px = %s, py = %s, pos = { %s, %s }, scale = { %s, %s }, active = %s },'
            % (lua_str(p["name"]), parents[i], order, sid,
               num(w), num(h), num(px), num(py), num(lx), num(ly),
               num(p["scale"][0]), num(p["scale"][1]), active))
    if fixed:
        lines.insert(1, "-- order fixes: %d (tools/manifest/seam_order_fixes.json)" % fixed)
    lines.append("\t},")
    arm = arm_loss(rig) if kind == "zombies" else None
    if arm:
        hide = ", ".join("[%d] = true" % i for i in arm["hide"])
        repl = ", ".join("[%d] = %d" % (old, new)
                         for old, new in sorted(arm["replace"].items()))
        lines.append("\tarm_loss = { hide = { %s }, replace = { %s } }," % (hide, repl))
    # 换图（sprites 通道）时新贴图的尺寸/pivot 可能与静态部件不同，一并导出。
    # 尺寸取 atlas_plan 裁过分辨率的实际值，f = 屏上尺寸 / 贴图像素（降采样后 > 1）。
    sprite_ids = set()
    for p in parts:
        sid = int(p.get("spriteId") or 0)
        if sid:
            sprite_ids.add(sid)
    for clip in rig["clips"].values():
        for ch in clip.get("sprites") or []:
            for k in ch.get("keys") or []:
                sid = int(k.get("sprite") or 0)
                if sid:
                    sprite_ids.add(sid)
    if arm:
        sprite_ids.update(arm["replace"].values())
    if sprite_ids:
        lines.append("\tsprites = {")
        for sid in sorted(sprite_ids):
            meta = index.get(str(sid))
            if not meta:
                continue
            trim = plan.get(str(sid)) or {}
            w = trim.get("w", meta["width"])
            h = trim.get("h", meta["height"])
            f = trim.get("f", 1.0)
            px, py = meta["pivot"]
            lines.append("\t\t[%d] = { %d, %d, %s, %s, %s }," % (
                sid, w, h, num(px), num(py), num(f)))
        lines.append("\t},")
    lines.append("\tstates = {")
    for state, clips in rig.get("states", {}).items():
        names = ", ".join(lua_str(c) for c in clips)
        # 状态名可能不是合法标识符（如 "2to1"），统一用 ["..."] 形式
        lines.append("\t\t[%s] = { %s }," % (lua_str(state), names))
    lines.append("\t},")
    lines.append("\tclips = {")

    used = set()
    for clips in rig.get("states", {}).values():
        used.update(clips)
    for clip_name in sorted(used):
        clip = rig["clips"].get(clip_name)
        if not clip:
            continue
        lines.append("\t\t[%s] = {" % lua_str(clip_name))
        lines.append("\t\t\tlen = %s," % num(clip.get("length") or 0))
        pos = channel_table(clip.get("position"), by_path, (0, 1))
        rot = channel_table(clip.get("euler"), by_path, (2,))
        scl = channel_table(clip.get("scale"), by_path, (0, 1))
        act = scalar_table(clip.get("active"), by_path)
        spr = sprite_table(clip.get("sprites"), by_path)
        srt = scalar_table(clip.get("sorting"), by_path)
        for label, table in (("pos", pos), ("rot", rot), ("scale", scl),
                             ("active", act), ("sprites", spr), ("sort", srt)):
            if not table:
                continue
            lines.append("\t\t\t%s = {" % label)
            for idx in sorted(table):
                rows = ", ".join("{ %s }" % ", ".join(num(x) for x in row)
                                 for row in table[idx])
                lines.append("\t\t\t\t[%d] = { %s }," % (idx, rows))
            lines.append("\t\t\t},")
        lines.append("\t\t},")
    lines.append("\t},")
    lines.append("}")

    out = dest / (key + ".lua")
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    # 返回表体（去掉文件头与 `return {` / 收尾 `}`），供按包聚合时内联。
    # 注意 `-- order fixes` 注释会被插到 return 之前，不能写死下标。
    start = 0
    for i, line in enumerate(lines):
        if line == "return {":
            start = i
            break
    return height, foot, muzzle, lines[start + 1:-1]


def main():
    global RIG_DIR, PARTS_DIR
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default="",
                    help="网页版工作区 assets 目录；给了才把引用的 rig/部件回写进 assets/ 快照")
    ap.add_argument("--no-sync", action="store_true")
    ap.add_argument("--rig-dir", default="", help="骨架 JSON 目录（默认 assets/anim-rigs）")
    ap.add_argument("--parts-dir", default="", help="部件贴图目录（默认 assets/anim-parts）")
    ap.add_argument("--manifest", default="",
                    help="默认 tools/manifest/rig_entities.json；可指向 .full.json")
    ap.add_argument("--gameplay-manifest", help="换装时沿用快照中植物的逻辑发射点")
    args = ap.parse_args()

    if args.rig_dir:
        RIG_DIR = Path(args.rig_dir)
    if args.parts_dir:
        PARTS_DIR = Path(args.parts_dir)

    items = load_manifest(args.manifest or None)
    # 快照已随仓库提交：默认只读工程内 assets/，不因跑一次 make rigs 就把
    # 部件索引写成当前清单的子集（全量清单的条目会被裁掉）。
    if args.src and not args.no_sync:
        index = sync_assets(items, Path(args.src))
    else:
        index = load_index()
    plan = load_plan()

    # 逻辑层通过 gen.rigs 读发射点；主题的单图骨架没有 Shoot 节点。
    # 按实体键关联快照，避免同一关换皮后弹道和命中时刻改变。
    gameplay = {}
    if args.gameplay_manifest:
        source_index = json.loads((ANIM_PARTS / "index.json").read_text(encoding="utf-8"))
        for group, entity, filename in load_manifest(args.gameplay_manifest):
            if group == "plants":
                source = json.loads((ANIM_RIGS / (filename + ".json")).read_text(encoding="utf-8"))
                gameplay[entity] = muzzle_offset(source, source_index, *rest_metrics(source, source_index))
    write_rigs(items, index, plan, gameplay, GEN_RIGS)


def write_rigs(items, index, plan, gameplay, dest, verbose=True):
    dest.mkdir(parents=True, exist_ok=True)
    rows = []
    bodies = {}
    for kind, key, rig_file in items:
        height, foot, muzzle, body = export_rig(key, rig_file, kind, index, plan, gameplay, dest)
        rows.append((kind, key, rig_file, height, foot, muzzle))
        bodies[key] = body
        if verbose:
            print("  %-14s %-22s height=%.2fu foot=%.2fu muzzle=%s" % (
                key, rig_file, height, foot, ("(%.0f,%.0f)" % muzzle) if muzzle else "-"))

    index_lines = ["-- generated by tools/export_rig.py; do not edit", "return {"]
    bundles = {}
    if ENTITY_BUNDLES.exists():
        bundles = json.loads(ENTITY_BUNDLES.read_text(encoding="utf-8"))
    by_tier = {}
    for kind, key, rig_file, height, foot, muzzle in rows:
        # 包名来自 atlas_plan 的分包（battle_XX / battle_extra）；没有就退回单包
        info = bundles.get(key)
        bundle = info["bundles"][0] if info and info.get("bundles") else BATTLE_BUNDLE
        by_tier.setdefault(bundle, []).append(key)
        # 实体 id 可能带 '-'（如 DoomTorch-2），统一用 ["..."] 键
        index_lines.append(
            '\t[%s] = { kind = %s, file = %s, height = %s, foot = %s,'
            ' muzzle = %s, bundle = %s, tier = %s, lua = %s },'
            % (lua_str(key), lua_str(kind), lua_str(rig_file), num(height), num(foot),
               ("{ %s, %s }" % (num(muzzle[0]), num(muzzle[1]))) if muzzle else "nil",
               lua_str(bundle), lua_str("gen.rigs.tier_%s" % bundle),
               lua_str("gen.rigs.%s" % key)))
    index_lines.append("}")
    (dest.parent / "rigs.lua").write_text("\n".join(index_lines) + "\n", encoding="utf-8")

    # 按流式包聚合的骨架表：运行时一个包 require 一次（606 个小请求 → 每包 1 个）
    tier_lines = 0
    for bundle, keys in sorted(by_tier.items()):
        out = ["-- generated by tools/export_rig.py; do not edit",
               "-- 按流式包聚合的骨架表（见 docs/asset-streaming.md）",
               "return {"]
        for key in keys:
            out.append("\t[%s] = {" % lua_str(key))
            out.extend(bodies[key])
            out.append("\t},")
        out.append("}")
        path = dest / ("tier_%s.lua" % bundle)
        path.write_text("\n".join(out) + "\n", encoding="utf-8")
        tier_lines += 1
    print("ok: %d rigs -> gen/rigs, %d tier 聚合表 (bundles from %s)"
          % (len(rows), tier_lines, ENTITY_BUNDLES.relative_to(ROOT)))


if __name__ == "__main__":
    main()
