#!/usr/bin/env python3
"""从 APK 的 Unity prefab 补导骨架（含动画状态与曲线）与部件贴图到 assets/。

为什么需要它：
  297 关引用的植物/僵尸里有一批在 APK 里美术名和关卡 id 不一致（客户端自己的拼写，
  如 BloverPumpkin / LanternMagnet / PiackaxeStar），按名字匹配会一律判成"没有美术"，
  于是既没进图集也没有骨架。本工具按人工核对表把它们补进闭包。

口径（与 assets/anim-rigs 里既有的 554 套完全同构，脚本由此前的网页版导出器移植）：
  parts   节点树（名字、完整路径、局部 TRS、SpriteRenderer 的 sprite pathId、排 序号、颜色）
  states  状态名 → clip 名列表（状态名用 CRC32 词表反查 idle/walk/shoot…）
  clips   曲线（position/euler/scale/rotation + 显隐/换图/排序），解码见 tools/decode_curves.py
  anim-parts 里按 <sprite pathId>.webp 无损落盘，并补 assets/anim-parts/index.json

骨架文件一律以「关卡 id」命名（不是 APK 名），所以 gen_data / Rules 不需要别名。
自检：对 PeashooterPrefab 跑一遍，产物与仓内 assets/anim-rigs/PeaShooter.json 逐字段一致。

用法：
  pip3 install "UnityPy==1.10.18"
  python3 tools/import_apk_rigs.py                       # 只报告
  python3 tools/import_apk_rigs.py --write               # 写回 assets/，之后跑 make assets rigs assets-update
  python3 tools/import_apk_rigs.py --only PortalPea      # 只处理指定实体
  python3 tools/import_apk_rigs.py --apk /path/to.apk    # 换 APK
"""
import argparse
import json
import os
import sys
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from decode_curves import decode_clip  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RIGS = os.path.join(ROOT, "assets", "anim-rigs")
PARTS = os.path.join(ROOT, "assets", "anim-parts")
INDEX = os.path.join(PARTS, "index.json")
MANIFEST = os.path.join(ROOT, "tools", "manifest", "rig_entities.full.json")
CLASS_TRANSFORM = 4

# 关卡 id -> APK 里 Animator prefab 的根节点名。全部人工对照 wiki 立绘核对过。
ANIMATED = [
    ("BlowerPumpkin", "BloverPumpkinPrefab"),
    ("LaternMagnet", "LanternMagnetPrefab"),
    ("SqusahPumpkin", "SquashPumpkinPrefab"),
    ("ScaredSun", "ScaredySunPrefab"),
    ("Present", "PresentPrefab"),
    ("BigGatling", "BigGatlingPeaPrefab"),
    ("CacstusStar", "CactusStarPrefab"),
    ("HugeWallNut", "HugeNutPrefab"),
    ("PickaxeStar", "PiackaxeStarPrefab"),
    ("ThreeNut1", "ThreeNutPrefab"),
    ("IronFume", "BucketFumePrefab"),
    ("TorchSpike", "TorchMinePrefab"),
    ("PortalPea", "ProtalPeaPrefab"),
    ("UltimateFume", "Ultimatefume1Prefab"),
    ("DancerPolZombie", "DancePolZombie"),
    ("SuperPolevault", "SuperPolevaulter"),
    ("YellowFootbal", "YellowFootball"),
]

# 自检用：仓内已有一套 PeaShooter 骨架，用本工具重导后应逐字段一致。
SELF_CHECK = ("PeaShooter", "PeashooterPrefab")

# 没有 Animator 根节点的实体：只能导 rest pose（静态姿势，rig.lua 会停在第一帧）。
REST_ONLY = [
    ("SuperFume", "SuperFume"),
]

KIND = {"plants": "plants", "zombies": "zombies"}
ZOMBIE_HINT = ("Zombie", "Gargantuar", "Imp", "Pol", "Polevault", "Football")


def crc32(text):
    return zlib.crc32(text.encode("utf-8")) & 0xFFFFFFFF


class Extractor:
    def __init__(self, apk):
        import UnityPy

        self.env = UnityPy.load(apk)
        self.byid = {}
        self.sprite_name = {}
        self.sprite_rect = {}
        self.sprite_pivot = {}
        for obj in self.env.objects:
            self.byid[obj.path_id] = obj
            if obj.type.name != "Sprite":
                continue
            tree = obj.read_typetree()
            self.sprite_name[obj.path_id] = tree["m_Name"]
            rect = tree.get("m_Rect") or {}
            pivot = tree.get("m_Pivot") or {}
            self.sprite_rect[obj.path_id] = tuple(
                rect.get(k, 0.0) for k in ("x", "y", "width", "height"))
            self.sprite_pivot[obj.path_id] = (pivot.get("x", 0.0), pivot.get("y", 0.0))

    def transform_of(self, go_id):
        go = self.byid.get(go_id)
        if go is None:
            return None
        for c in go.read_typetree().get("m_Component", []):
            co = self.byid.get(c["component"]["m_PathID"])
            if co is not None and co.type.name in ("Transform", "RectTransform"):
                return c["component"]["m_PathID"]
        return None

    def root_prefabs(self):
        """根 prefab 名 → (AnimatorController pathId, 根 Transform pathId)。"""
        roots = {}
        for obj in self.env.objects:
            if obj.type.name != "Animator":
                continue
            tree = obj.read_typetree()
            ctrl_id = (tree.get("m_Controller") or {}).get("m_PathID", 0)
            if not ctrl_id:
                continue
            go_id = tree["m_GameObject"]["m_PathID"]
            tr_id = self.transform_of(go_id)
            if tr_id is None:
                continue
            tr = self.byid[tr_id].read_typetree()
            if tr["m_Father"]["m_PathID"] != 0:
                continue      # 只要 prefab 根：父节点为空的才收
            go = self.byid[go_id].read_typetree()
            roots.setdefault(go.get("m_Name", ""), (ctrl_id, tr_id))
        return roots

    def hierarchy(self, tr_id):
        """返回（节点列表, 绑定 path hash → 完整路径）。

        Unity 的动画绑定路径是「相对 Animator 根节点」的路径（不含根节点自身名字）：
        根节点的直接子节点就是 "Child"，再往下 "Child/GrandChild"；绑定到根自身时是空串，
        CRC32("") == 0。必须按这个约定反查，否则嵌套节点（身体下的手臂、叶子下的叶尖）的
        曲线会全部丢。
        """
        nodes = []
        paths = {}

        def walk(tr, parent, rel_parent):
            tree = self.byid[tr].read_typetree()
            go = self.byid[tree["m_GameObject"]["m_PathID"]].read_typetree()
            name = go.get("m_Name", "")
            path = f"{parent}/{name}" if parent else name
            if rel_parent is None:
                rel = ""
            elif rel_parent == "":
                rel = name
            else:
                rel = f"{rel_parent}/{name}"
            paths[crc32(rel)] = path
            node = {
                "name": name,
                "path": path,
                "position": [round(tree["m_LocalPosition"][k], 5) for k in ("x", "y")],
                "rotation": [round(tree["m_LocalRotation"][k], 5) for k in ("x", "y", "z", "w")],
                "scale": [round(tree["m_LocalScale"][k], 5) for k in ("x", "y")],
                # prefab 里 GameObject 的初始显隐（裂纹变体、眨眼帧等默认是关的）
                "active": bool(go.get("m_IsActive", True)),
                "sprite": None,
                "spriteId": 0,
                "order": 0,
                "color": None,
            }
            for c in go.get("m_Component", []):
                co = self.byid.get(c["component"]["m_PathID"])
                if co is None or co.type.name != "SpriteRenderer":
                    continue
                sr = co.read_typetree()
                sid = sr["m_Sprite"]["m_PathID"]
                node["sprite"] = self.sprite_name.get(sid)
                node["spriteId"] = sid
                node["order"] = sr.get("m_SortingOrder", 0)
                col = sr.get("m_Color") or {}
                node["color"] = [col.get(k, 1.0) for k in ("r", "g", "b", "a")]
            nodes.append(node)
            for ch in tree["m_Children"]:
                walk(ch["m_PathID"], path, rel)

        walk(tr_id, "", None)
        paths[0] = nodes[0]["path"] if nodes else ""
        return nodes, paths

    def controller_states(self, ctrl_path_id):
        """状态 nameID → 该状态引用的 AnimationClip pathId 列表。"""
        ctrl = self.byid[ctrl_path_id].read_typetree()
        clips = ctrl.get("m_AnimationClips") or []
        states = {}
        for sm in ctrl.get("m_Controller", {}).get("m_StateMachineArray") or []:
            for st in sm["data"]["m_StateConstantArray"]:
                d = st["data"]
                ids = states.setdefault(d["m_NameID"], [])
                for bt in d["m_BlendTreeConstantArray"]:
                    for node in bt["data"]["m_NodeArray"]:
                        clip_id = node["data"]["m_ClipID"]
                        if 0 <= clip_id < len(clips):
                            pid = clips[clip_id]["m_PathID"]
                            if pid and pid not in ids:
                                ids.append(pid)
        return states

    @staticmethod
    def state_names(states):
        """状态 nameID → 状态名（候选词表 CRC32 反查）。"""
        candidates = [
            "idle", "walk", "run", "eat", "die", "attack", "hit", "swim", "water",
            "sleep", "jump", "fall", "spawn", "die2", "big", "boom", "explode",
            "spin", "rotate", "hurt", "frozen", "burn", "fume", "crush", "lose",
            "put", "ball", "crash", "drive", "walkrun", "idle2", "special",
            "shock", "shield", "shoot", "charge", "spit", "bite", "walk2",
            "attack_lose", "raise", "catch", "push", "pop", "appear", "disappear",
        ]
        table = {crc32(c): c for c in candidates}
        return {h: table.get(h, f"state_{h}") for h in states}


def slim_keys(keys):
    """只保留时间与数值（斜率在渲染端用线性插值近似，体积小得多）。"""
    return [{"t": round(k["time"], 5), "v": [round(v, 5) for v in k["value"]]} for k in keys]


def group_keys(items, value_key):
    """把扁平的 {path, t, v} 列表按 path 聚成 {path, keys:[{t, v}]}。"""
    grouped = {}
    for item in items:
        grouped.setdefault(item["path"], []).append(
            {"t": round(item["t"], 5), value_key: item[value_key]})
    return [{"path": path, "keys": sorted(keys, key=lambda k: k["t"])}
            for path, keys in grouped.items()]


def export_entity(ex, name, ctrl_id, tr_id):
    nodes, paths = ex.hierarchy(tr_id)
    if not any(n["sprite"] for n in nodes):
        return None
    states = ex.controller_states(ctrl_id)
    name_of_hash = ex.state_names(states)
    clips = {}
    state_clips = {}
    for h, clip_ids in states.items():
        names_for_state = []
        for cid in clip_ids:
            if not cid or cid not in ex.byid:
                continue
            clip = ex.byid[cid].read_typetree()
            cname = clip.get("m_Name", f"clip_{cid}")
            names_for_state.append(cname)
            if cname in clips:
                continue
            decoded = decode_clip(clip, paths)
            clips[cname] = {
                "length": decoded.length,
                "position": [{"path": c.path, "keys": slim_keys(c.keys)} for c in decoded.position],
                "euler": [{"path": c.path, "keys": slim_keys(c.keys)} for c in decoded.euler],
                "scale": [{"path": c.path, "keys": slim_keys(c.keys)} for c in decoded.scale],
                "rotation": [{"path": c.path, "keys": slim_keys(c.keys)} for c in decoded.rotation],
                # GameObject 显隐 / SpriteRenderer 换图与排序
                "active": group_keys(decoded.active, "v"),
                "sprites": group_keys(decoded.sprites, "sprite"),
                "sorting": group_keys(decoded.sorting, "v"),
                "floats": [
                    {"path": f["path"], "attribute": f["attribute"],
                     "time": f["time"], "value": f["value"]}
                    for f in decoded.floats
                ],
            }
        known = name_of_hash.get(h, "")
        if known and not known.startswith("state_"):
            state_name = known
        elif len(names_for_state) == 1:
            state_name = names_for_state[0]
        else:
            state_name = f"state_{h}"
        state_clips[state_name] = names_for_state
    return {"entity": name, "parts": nodes, "states": state_clips, "clips": clips}


def rest_pose_entity(ex, name, go_name):
    """没有 Animator 的 prefab：只导 Transform 层级（无 states/clips）。"""
    go_ids = [i for i, o in ex.byid.items()
              if o.type.name == "GameObject"
              and o.read_typetree().get("m_Name") == go_name]
    if not go_ids:
        return None
    tr_id = ex.transform_of(go_ids[0])
    if tr_id is None:
        return None
    nodes, _ = ex.hierarchy(tr_id)
    if not any(n["sprite"] for n in nodes):
        return None
    return {"entity": name, "parts": nodes, "states": {}, "clips": {}}


def used_sprites(rig):
    """骨架引用到的所有 sprite id（parts + 动画换图）。"""
    out = set()
    for part in rig.get("parts", []):
        if part.get("spriteId"):
            out.add(part["spriteId"])
    for clip in rig.get("clips", {}).values():
        for curve in clip.get("sprites", []):
            for key in curve.get("keys", []):
                if key.get("sprite"):
                    out.add(key["sprite"])
    return out


def write_parts(ex, ids, index):
    """把 sprite 落成无损 webp 并补索引；已存在的 id 不动。"""
    added = 0
    for sprite_id in sorted(ids):
        key = str(sprite_id)
        if key in index:
            continue
        obj = ex.byid.get(sprite_id)
        if obj is None or obj.type.name != "Sprite":
            continue
        image = obj.read().image
        if image is None or image.width < 2 or image.height < 2:
            continue
        image = image.convert("RGBA")
        # 部件贴图是像素画，有损压缩会出现杂色边，这里一律无损
        image.save(os.path.join(PARTS, key + ".webp"), "WEBP", lossless=True, quality=100)
        rect = ex.sprite_rect.get(sprite_id) or (0.0, 0.0, image.width, image.height)
        index[key] = {
            "name": ex.sprite_name.get(sprite_id),
            "file": key + ".webp",
            "width": image.width,
            "height": image.height,
            "pivot": list(ex.sprite_pivot.get(sprite_id) or (0.0, 0.0)),
            "rect": list(rect),
        }
        added += 1
    return added


def self_check(apk):
    """重导 PeaShooter 并与仓内骨架比对，验证解码/层级/状态提取没跑偏。"""
    ex = Extractor(apk)
    name, prefab = SELF_CHECK
    hit = ex.root_prefabs().get(prefab)
    if not hit:
        print("SELF-CHECK FAIL: 找不到 %s" % prefab)
        return 1
    got = export_entity(ex, name, hit[0], hit[1])
    ref_path = os.path.join(RIGS, name + ".json")
    ref = json.load(open(ref_path, encoding="utf-8"))
    bad = []
    for field in ("parts", "states", "clips"):
        if json.dumps(got[field], sort_keys=True) != json.dumps(ref[field], sort_keys=True):
            bad.append(field)
    if bad:
        print("SELF-CHECK FAIL: %s 与 %s 不一致" % (",".join(bad), ref_path))
        return 1
    print("SELF-CHECK OK: %s 与仓内 %s 逐字段一致" % (prefab, os.path.relpath(ref_path, ROOT)))
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--apk", default=os.path.join(ROOT, "tmp", "pvz4.1.apk"))
    ap.add_argument("--only", action="append", help="只处理指定实体（可多次）")
    ap.add_argument("--write", action="store_true", help="真的写文件；默认只报告")
    ap.add_argument("--self-check", action="store_true",
                    help="用 PeashooterPrefab 重导并与仓内 PeaShooter.json 逐字段比对")
    args = ap.parse_args()

    if not os.path.exists(args.apk):
        print("找不到 APK：%s（源层不在仓库内，见 assets/SOURCE.json）" % args.apk)
        return 2

    if args.self_check:
        return self_check(args.apk)

    def wanted(name):
        return not args.only or name in args.only

    ex = Extractor(args.apk)
    roots = ex.root_prefabs()
    index = json.load(open(INDEX, encoding="utf-8"))
    manifest = json.load(open(MANIFEST, encoding="utf-8"))

    done, new_parts = [], 0
    for entity, prefab in ANIMATED:
        if not wanted(entity):
            continue
        hit = roots.get(prefab)
        if not hit:
            print("MISS %-18s %s（没有带 Animator 的 prefab 根）" % (entity, prefab))
            continue
        rig = export_entity(ex, entity, hit[0], hit[1])
        if rig is None:
            print("MISS %-18s %s（节点上没有贴图）" % (entity, prefab))
            continue
        print("ok   %-18s parts=%-3d states=%-46s clips=%d ← %s" % (
            entity, len(rig["parts"]), ",".join(sorted(rig["states"])),
            len(rig["clips"]), prefab))
        if args.write:
            with open(os.path.join(RIGS, entity + ".json"), "w", encoding="utf-8") as fh:
                json.dump(rig, fh, ensure_ascii=False)
            new_parts += write_parts(ex, used_sprites(rig), index)
            kind = "zombies" if any(k in entity for k in ZOMBIE_HINT) else "plants"
            manifest.setdefault(kind, {})[entity] = entity
        done.append(entity)

    for entity, go_name in REST_ONLY:
        if not wanted(entity):
            continue
        rig = rest_pose_entity(ex, entity, go_name)
        if rig is None:
            print("MISS %-18s %s（rest pose）" % (entity, go_name))
            continue
        print("ok   %-18s parts=%-3d rest pose（APK 里没有 Animator） ← %s" % (
            entity, len(rig["parts"]), go_name))
        if args.write:
            with open(os.path.join(RIGS, entity + ".json"), "w", encoding="utf-8") as fh:
                json.dump(rig, fh, ensure_ascii=False)
            new_parts += write_parts(ex, used_sprites(rig), index)
            manifest.setdefault("plants", {})[entity] = entity
        done.append(entity)

    if args.write and done:
        with open(INDEX, "w", encoding="utf-8") as fh:
            json.dump(index, fh, ensure_ascii=False)
        for kind in ("plants", "zombies"):
            if isinstance(manifest.get(kind), dict):
                manifest[kind] = dict(sorted(manifest[kind].items()))
        with open(MANIFEST, "w", encoding="utf-8") as fh:
            json.dump(manifest, fh, ensure_ascii=False, indent=1)
            fh.write("\n")
        print("写入 %d 套骨架 / %d 张新部件；记得跑 make assets rigs assets-update" % (
            len(done), new_parts))
    else:
        print("（只报告）%d 套可导出" % len(done))
    return 0


if __name__ == "__main__":
    sys.exit(main())
