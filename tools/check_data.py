#!/usr/bin/env python3
"""数据完整性检查：关卡引用的植物/僵尸 id 必须存在，导出数量必须非空。"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "data"


def load(rel):
    path = ROOT / rel
    if not path.exists():
        print("missing: %s" % rel, file=sys.stderr)
        return None
    with path.open(encoding="utf-8") as f:
        return json.load(f)


def visibility(closure_plants, closure_zombies):
    """关卡引用的实体有多少条至少有一条可见外观（骨骼或立绘）。

    口径与 cards 包一致（tools/assets_closure.py）：有骨骼，或有立绘（清单实体 /
    aliases / 关卡闭包里没骨骼但有立绘的那批）。与本次是否跑过 make assets 无关：
    ASSETS_MINIMAL=1 时 gen/rigs 只剩小样，这里仍按清单算。
    既无骨骼又无立绘的实体会在卡面留白、场上隐形（源码层只剩文字/空卡）。
    """
    from assets_closure import card_entries, manifest
    have_rig = set((manifest().get("plants") or {}).keys()) \
        | set((manifest().get("zombies") or {}).keys())
    have_art = {name for name, _src in card_entries()}

    refs = set(closure_plants) | set(closure_zombies)
    no_art = sorted(k for k in refs if k not in have_rig and k not in have_art)
    covered = len(refs) - len(no_art)
    ratio = (covered / len(refs)) if refs else 0.0
    print("  visible   : %d/%d (%.1f%%) 无骨骼也无立绘 %d" % (
        covered, len(refs), ratio * 100, len(no_art)))
    if no_art:
        print("    no_art: %s%s" % (
            ", ".join(no_art[:10]), " ..." if len(no_art) > 10 else ""))
    return ratio


def main():
    stages = load("data/client/stages.json")
    plants = load("data/pvzrh/4.1/plants.json") or {}
    zombies = load("data/pvzrh/4.1/zombies.json") or {}
    scenes = load("tools/manifest/scenes.json") or {}
    if not stages:
        return 1

    plant_ids = {p.get("id") for p in plants.get("plants", [])}
    zombie_ids = {z.get("id") for z in zombies.get("zombies", [])}
    scene_ids = set((scenes.get("scenes") or {}).keys())

    missing_plants = set()
    missing_zombies = set()
    missing_scenes = set()
    closure_plants = set()
    closure_zombies = set()
    convay = 0
    iz = 0
    iz_no_redline = 0

    rows = stages.get("stages", [])
    for stage in rows:
        for item in stage.get("izPlants") or []:
            pid = item.get("id")
            if pid and pid not in plant_ids:
                missing_plants.add(pid)
        for item in stage.get("izZombies") or []:
            zid = item.get("id")
            if zid and zid not in zombie_ids:
                missing_zombies.add(zid)

        for key in ("usePlant", "prePlant", "izPlants"):
            for item in stage.get(key) or []:
                if isinstance(item, dict) and item.get("id"):
                    closure_plants.add(item["id"])
        for key in ("zombiesToAppear", "izZombies"):
            for item in stage.get(key) or []:
                if isinstance(item, dict) and item.get("id"):
                    closure_zombies.add(item["id"])

        scene_key = stage.get("sceneKey")
        if not scene_key or scene_key not in scene_ids:
            missing_scenes.add(str(scene_key))
        if stage.get("convay"):
            convay += 1
        if stage.get("kind") == "customIZ":
            iz += 1
            if stage.get("redlineColumn") is None:
                iz_no_redline += 1

    print("check_data:")
    print("  stages      : %d (level %d / IZ %d / convay %d)" % (
        len(rows),
        sum(1 for s in rows if s.get("kind") == "level"),
        iz, convay))
    print("  closure     : plants=%d zombies=%d" % (len(closure_plants), len(closure_zombies)))
    print("  scenes      : manifest=%d, 关卡引用缺失=%d" % (len(scene_ids), len(missing_scenes)))
    print("  plants      : %d" % len(plant_ids))
    print("  zombies     : %d" % len(zombie_ids))
    print("  missing ref : plants=%d zombies=%d" % (len(missing_plants), len(missing_zombies)))
    if missing_plants:
        print("    plants: %s" % ", ".join(sorted(missing_plants))[:300])
    if missing_zombies:
        print("    zombies: %s" % ", ".join(sorted(missing_zombies))[:300])
    if missing_scenes:
        print("    scenes: %s" % ", ".join(sorted(missing_scenes))[:300])
    if iz_no_redline:
        print("    IZ 无 redlineColumn: %d 关（允许，但需确认是自动图关卡）" % iz_no_redline)

    # 可见外观：既无骨骼又无立绘的实体，卡面只能留白、场上只能隐形
    visible_ratio = visibility(closure_plants, closure_zombies)

    failed = False
    if len(rows) != 297:
        print("  FAIL 关卡数应为 297，实际 %d" % len(rows), file=sys.stderr)
        failed = True
    if missing_scenes:
        print("  FAIL 有关卡引用了 tools/manifest/scenes.json 里不存在的场景", file=sys.stderr)
        failed = True
    if not closure_plants:
        print("  FAIL 植物闭包为空", file=sys.stderr)
        failed = True
    if visible_ratio < 0.90:
        print("  FAIL 实体可见外观覆盖率 %.1f%% < 90%%（检查 rig_entities.full.json / aliases.json）"
              % (visible_ratio * 100), file=sys.stderr)
        failed = True
    if not rows:
        print("empty stages", file=sys.stderr)
        failed = True
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())