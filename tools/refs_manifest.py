#!/usr/bin/env python3
"""统计「297 关真正引用的实体」，生成 tools/manifest/rig_entities.json。

为什么需要它：
  rig_entities.json 决定了导出哪些骨架 / 哪些部件进图集。M1 时只手工列了 5 植物 + 3 僵尸；
  297 关的卡池、出怪、预置、IZ 防守植物合起来引用 573 个实体，手工维护必然漏。

做法：
  1. 从 gen/data/stage_units.lua 里抓所有 "XxxYyy" 形式的实体 id（卡池/出怪/预置/IZ 都是字面量）；
  2. 只保留在 anim-rigs 里真有骨架的（其余是纯数据实体）；
  3. 按名字启发式分植物/僵尸（与 atlas_plan.ZOMBIE_RE 同一条规则）。

用法：
  python3 tools/refs_manifest.py                 # 只报告
  python3 tools/refs_manifest.py --write         # 写回 tools/manifest/rig_entities.json
  python3 tools/refs_manifest.py --rig-src assets/anim-rigs --out tools/manifest/rig_entities.full.json --write
"""
import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "tools" / "manifest" / "rig_entities.json"
STAGE_UNITS = ROOT / "gen" / "data" / "stage_units.lua"
SCENES = ROOT / "gen" / "data" / "scenes.lua"
DEFAULT_RIG_SRC = ROOT / "assets" / "anim-rigs"

ZOMBIE_RE = re.compile(r"Zombie|Gargantuar|Imp|Boss|Dolphin|Pogo|Balloon", re.I)
NAME_RE = re.compile(r'"([A-Z][A-Za-z0-9_-]+)"')
ALIASES = ROOT / "tools" / "manifest" / "aliases.json"


def build_resolver(have):
    """与 tools/gen_data.py 同一套解析：精确 → Prefab → 小写 → 去符号 → 显式别名。"""
    lower = {}
    norm = {}
    for name in have:
        lower.setdefault(name.lower(), name)
        norm.setdefault(re.sub(r"[^a-z0-9]", "", name.lower()), name)
    table = {"plants": {}, "zombies": {}}
    if ALIASES.exists():
        data = json.loads(ALIASES.read_text(encoding="utf-8"))
        for kind in ("plants", "zombies"):
            for src, dst in (data.get(kind) or {}).items():
                table[kind][src] = dst

    def resolve(name, kind):
        for cand in (name, name + "Prefab"):
            if cand in have:
                return cand
        if name.lower() in lower:
            return lower[name.lower()]
        n = re.sub(r"[^a-z0-9]", "", name.lower())
        if n in norm:
            return norm[n]
        alias = table[kind].get(name)
        if alias:
            if alias in have:
                return alias
            # 别名目标本身也可能大小写/符号不一致（SnowPeashooter -> SnowPeaShooter）
            if alias.lower() in lower:
                return lower[alias.lower()]
            an = re.sub(r"[^a-z0-9]", "", alias.lower())
            if an in norm:
                return norm[an]
        return None

    return resolve

# M1 演示关的卡组不在 stage_units 里（src/modes/day.lua 手写），单独补上
BUILTIN = ["PeaShooter", "SunFlower", "WallNut", "CherryBomb", "SnowPea",
           "NormalZombie", "ConeZombie", "FlagZombie"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--rig-src", default=str(DEFAULT_RIG_SRC))
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--out", default="",
                    help="默认 tools/manifest/rig_entities.json；全量清单写 .full.json")
    ap.add_argument("--all-rigs", action="store_true",
                    help="不按关卡引用过滤，直接把 rig-src 里所有骨架都列进去（做全量投影用）")
    args = ap.parse_args()

    rig_src = Path(args.rig_src)
    if not rig_src.exists():
        print("no rig dir: %s" % rig_src, file=sys.stderr)
        return 2
    have = {p.stem for p in rig_src.glob("*.json") if p.stem != "index"}

    if args.all_rigs:
        wanted = have
        text = None
    else:
        if not STAGE_UNITS.exists():
            print("no %s（先跑 make data）" % STAGE_UNITS.relative_to(ROOT), file=sys.stderr)
            return 2
        text = STAGE_UNITS.read_text(encoding="utf-8")
        wanted = set(NAME_RE.findall(text)) | set(BUILTIN)

    resolve = build_resolver(have)
    # stage_units 里也有 sceneKey（"Day"/"IZDay" 等），它们不是实体，先排除
    scenes = set()
    if SCENES.exists():
        scenes = set(re.findall(r'key = "([A-Za-z0-9_]+)"', SCENES.read_text(encoding="utf-8")))

    # 显式 null 的实体 = 已确认无美术（aliases.json 里登记过），单独统计
    alias_table = {"plants": {}, "zombies": {}}
    if ALIASES.exists():
        data = json.loads(ALIASES.read_text(encoding="utf-8"))
        for kind in ("plants", "zombies"):
            alias_table[kind] = data.get(kind) or {}

    def table_gaps(kind):
        return {k for k, v in alias_table[kind].items() if v is None}

    plants, zombies = {}, {}
    unresolved, gaps = [], []
    if args.all_rigs:
        for key in sorted(have):
            (zombies if ZOMBIE_RE.search(key) else plants)[key] = key
    else:
        for key in sorted(wanted):
            if key in scenes:
                continue
            kind = "zombies" if ZOMBIE_RE.search(key) else "plants"
            rig = resolve(key, kind)
            if rig:
                (zombies if kind == "zombies" else plants)[key] = rig
            elif key in table_gaps(kind):
                gaps.append(key)
            else:
                unresolved.append(key)

    print("rigs available: %d, referenced: %d (plants %d / zombies %d, 未知 %d, 已知无美术 %d)"
          % (len(have), len(plants) + len(zombies), len(plants), len(zombies),
             len(unresolved), len(gaps)))
    if unresolved:
        print("  仅数据无美术（%d）：%s" % (len(unresolved), ", ".join(unresolved[:20])))
    if not args.write:
        print("(dry-run) 加 --write 写回 %s" % MANIFEST.relative_to(ROOT))
        return 0

    out = Path(args.out) if args.out else MANIFEST
    out.parent.mkdir(parents=True, exist_ok=True)
    # props（割草机/清洁车）不是关卡实体，本脚本推不出来；重写清单时按原样保留，
    # 否则 make assets-full 会把它们连同骨架一起丢出闭包。
    props = {}
    if out.exists():
        props = (json.loads(out.read_text(encoding="utf-8")) or {}).get("props") or {}
    data = {"plants": plants, "zombies": zombies}
    if props:
        data["props"] = dict(sorted(props.items()))
    out.write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print("wrote %s（接着跑 make rigs assets atlas-report 看预算）" % out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
