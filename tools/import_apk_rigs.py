#!/usr/bin/env python3
"""从 APK 的 Unity prefab 补导骨架（rest pose）与部件贴图到 assets/。

为什么需要它：
  297 关引用的植物里有 14 个在 APK 里美术名和关卡 id 不一致（客户端自己的拼写错误，
  如 BloverPumpkin / LaternMagnet / PiackaxeStar），按名字匹配会一律判成"没有美术"；
  另外 3 个（SuperFume / Present / UltimateFume）没有 <Name>Prefab 根节点，只能按裸名找。

口径：
  - 输出的骨架 JSON 与仓内 assets/anim-rigs/<Key>.json 完全同构（parts/states/clips），
    但只导 rest pose：APK 的 prefab 由 Animator + AnimatorController 驱动，没有独立
    AnimationClip，要导动画得先解 controller，本工具不做——rig.lua 对没有 states 的骨架
    会退回静态姿态，不会报错。
  - 骨架文件一律以「关卡 id」命名（不是 APK 名），这样 gen_data / Rules 不需要别名。
  - 部件贴图写 assets/anim-parts/<sprite path_id>.webp 并补 assets/anim-parts/index.json。

自查：对已存在的 PeaShooter 跑一遍，parts 的 name/path/position/scale/order/spriteId
与仓内版本应逐字段一致（本工具就是这么验出来的）。

用法：
  pip3 install "UnityPy==1.10.18"
  python3 tools/import_apk_rigs.py                 # 只报告
  python3 tools/import_apk_rigs.py --write         # 写回 assets/（之后跑 make assets rigs assets-update）
  python3 tools/import_apk_rigs.py --apk /path/to.apk --only BlowerPumpkin
"""
import argparse
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# 关卡 id -> APK prefab 根节点名。名字全部人工对照 wiki 立绘核对过，不要靠模糊匹配。
MAPPING = [
    ("BlowerPumpkin", "BloverPumpkinPrefab"),
    ("LaternMagnet", "LanternMagnetPrefab"),
    ("SqusahPumpkin", "SquashPumpkinPrefab"),
    ("ScaredSun", "ScaredySunPrefab"),
    ("SuperFume", "SuperFume"),          # 只有裸名根节点，没有 SuperFumePrefab
    ("Present", "PresentPrefab"),
    ("BigGatling", "BigGatlingPeaPrefab"),
    ("CacstusStar", "CactusStarPrefab"),
    ("HugeWallNut", "HugeNutPrefab"),
    ("PickaxeStar", "PiackaxeStarPrefab"),
    ("ThreeNut1", "ThreeNutPrefab"),
    ("IronFume", "BucketFumePrefab"),
    ("TorchSpike", "TorchMinePrefab"),
    ("UltimateFume", "UltimateFume"),
]

RIGS = os.path.join(ROOT, "assets", "anim-rigs")
PARTS = os.path.join(ROOT, "assets", "anim-parts")
INDEX = os.path.join(PARTS, "index.json")
MANIFEST = os.path.join(ROOT, "tools", "manifest", "rig_entities.full.json")


def vec(v, keys):
    """typetree 里 Vector3/Quaternion 是 dict；保留 6 位小数与仓内一致。"""
    if hasattr(v, keys[0]):
        return [round(float(getattr(v, k)), 6) for k in keys]
    return [round(float(v.get(k, 0)), 6) for k in keys]


class Apk:
    def __init__(self, path):
        import UnityPy

        self.env = UnityPy.load(path)
        self.by_key = {}
        self.go_by_name = {}
        self.sprite_cache = {}
        for obj in self.env.objects:
            self.by_key[(obj.assets_file.name, obj.path_id)] = obj
            if obj.type.name != "GameObject":
                continue
            try:
                name = obj.read_typetree().get("m_Name")
            except Exception:
                continue
            if name:
                self.go_by_name.setdefault(name, []).append(obj)

    def components(self, go_obj):
        out = []
        for pair in go_obj.read_typetree().get("m_Component") or []:
            # 跨包引用（m_FileID != 0）在 prefab 层级里不出现，忽略即可
            ptr = pair.get("component") or {}
            if ptr.get("m_FileID"):
                continue
            obj = self.by_key.get((go_obj.assets_file.name, ptr.get("m_PathID")))
            if obj is not None:
                out.append(obj)
        return out

    def sprite_info(self, sprite_obj):
        if sprite_obj.path_id not in self.sprite_cache:
            tt = sprite_obj.read_typetree()
            rect = tt["m_RD"]["textureRect"]
            pivot = tt.get("m_Pivot") or {"x": 0.5, "y": 0.5}
            self.sprite_cache[sprite_obj.path_id] = {
                "name": tt.get("m_Name"),
                "rect": [round(float(rect.get(k, 0)), 2) for k in ("x", "y", "width", "height")],
                "pivot": [round(float(pivot.get("x", 0.5)), 4), round(float(pivot.get("y", 0.5)), 4)],
            }
        return self.sprite_cache[sprite_obj.path_id]


def export_entity(apk, entity, go_name):
    candidates = apk.go_by_name.get(go_name) or []
    if not candidates:
        return None
    go_obj = candidates[0]
    root = None
    for comp in apk.components(go_obj):
        if comp.type.name in ("Transform", "RectTransform"):
            root = comp
            break
    if root is None:
        return None

    parts = []

    def walk(tr, path):
        tt = tr.read_typetree()
        go = apk.by_key.get((tr.assets_file.name, (tt.get("m_GameObject") or {}).get("m_PathID")))
        if go is None:
            return
        gtt = go.read_typetree()
        name = gtt.get("m_Name") or "part"
        full = path + "/" + name if path else name
        active = bool(gtt.get("m_IsActive", True))

        sprite, sprite_id, order, color = None, 0, 0, None
        for comp in apk.components(go):
            if comp.type.name != "SpriteRenderer":
                continue
            sr = comp.read_typetree()
            order = int(sr.get("m_SortingOrder", 0) or 0)
            if not sr.get("m_Enabled", True):
                active = False
            sp = apk.by_key.get((go.assets_file.name, (sr.get("m_Sprite") or {}).get("m_PathID")))
            if sp is not None:
                sprite, sprite_id = apk.sprite_info(sp)["name"], sp.path_id
            k = sr.get("m_Color") or {}
            if k:
                color = [round(float(k.get(x, 1)), 4) for x in ("r", "g", "b", "a")]

        parts.append({
            "name": name,
            "path": full,
            "position": vec(tt.get("m_LocalPosition") or {}, ("x", "y")),
            "rotation": vec(tt.get("m_LocalRotation") or {}, ("x", "y", "z", "w")),
            "scale": vec(tt.get("m_LocalScale") or {}, ("x", "y")),
            "active": active,
            "sprite": sprite,
            "spriteId": sprite_id,
            "order": order,
            "color": color,
        })
        for ch in tt.get("m_Children") or []:
            child = apk.by_key.get((tr.assets_file.name, ch.get("m_PathID")))
            if child is not None:
                walk(child, full)

    walk(root, "")
    return {"entity": entity, "parts": parts, "states": {}, "clips": {}}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--apk", default=os.path.join(ROOT, "tmp", "pvz4.1.apk"))
    ap.add_argument("--only", action="append", help="只处理指定关卡 id（可多次）")
    ap.add_argument("--write", action="store_true", help="真的写文件；默认只报告")
    args = ap.parse_args()

    if not os.path.exists(args.apk):
        print("找不到 APK：%s（源层不在仓库内，见 assets/SOURCE.json）" % args.apk)
        return 2

    import UnityPy  # noqa: F401  延迟导入：没装时给出清晰报错
    from PIL import Image

    todo = [m for m in MAPPING if not args.only or m[0] in args.only]
    apk = Apk(args.apk)
    sprites = {}
    for obj in apk.by_key.values():
        if obj.type.name == "Sprite":
            sprites.setdefault(obj.path_id, obj)

    index = json.load(open(INDEX, encoding="utf-8"))
    manifest = json.load(open(MANIFEST, encoding="utf-8"))
    done, new_parts = [], 0
    for entity, go_name in todo:
        rig = export_entity(apk, entity, go_name)
        if not rig:
            print("MISS %-16s %s" % (entity, go_name))
            continue
        have = sum(1 for p in rig["parts"] if p["spriteId"])
        print("ok   %-16s parts=%-3d sprites=%-3d <- %s" % (entity, len(rig["parts"]), have, go_name))
        if args.write:
            with open(os.path.join(RIGS, entity + ".json"), "w", encoding="utf-8") as fh:
                json.dump(rig, fh, ensure_ascii=False)
            for part in rig["parts"]:
                pid = part["spriteId"]
                if not pid or str(pid) in index:
                    continue
                obj = sprites.get(pid)
                if obj is None:
                    continue
                img = obj.read().image
                if img is None:
                    continue
                key = str(pid)
                img.convert("RGBA").save(os.path.join(PARTS, key + ".webp"), "WEBP", quality=90, method=6)
                info = apk.sprite_info(obj)
                index[key] = {
                    "name": info["name"],
                    "file": key + ".webp",
                    "width": int(img.width),
                    "height": int(img.height),
                    "pivot": info["pivot"],
                    "rect": info["rect"],
                }
                new_parts += 1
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
        print("写入 %d 套骨架 / %d 张新部件；记得跑 make assets rigs assets-update" % (len(done), new_parts))
    else:
        print("（只报告）%d 套可导出" % len(done))
    return 0


if __name__ == "__main__":
    sys.exit(main())
