#!/usr/bin/env python3
"""实体台账：统计 297 关真正需要的植物/僵尸，以及骨架、立绘、数值的齐备度。

产物：docs/units-ledger.md
用法：
  python3 tools/report_units.py            # 写 docs/units-ledger.md
  python3 tools/report_units.py --stdout   # 只打印摘要

口径：
- 实体闭包 = usePlant ∪ prePlant ∪ izPlants（植物）
                zombiesToAppear ∪ izZombies（僵尸）
  只用卡池统计会漏掉 prePlant/izPlants 额外引入的约 170 个植物。
- 骨架命中：assets/anim-rigs/<id>.json 或 <id>Prefab.json
- 立绘命中：assets/portraits/client/{plants,zombies}/<id>.png
- 数值命中：data/client/{plant,zombie}-stats.json 的 plantType / zombieType
"""
import argparse
import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"


def load_json(rel):
    path = ROOT / rel
    if not path.exists():
        print("missing: %s" % rel, file=sys.stderr)
        return None
    with path.open(encoding="utf-8") as fh:
        return json.load(fh)


def rig_names():
    """骨架来源取并集：工程快照 assets/anim-rigs（已随仓库提交 554 套）与
    可能存在的上游 ../public/assets/anim-rigs（网页版工作区，不在时忽略）。

    工程内快照已是被引用实体的超集，并集只为兼容在网页版工作区里直接跑时
    看到的更大范围。
    """
    names = set()
    for base in (ROOT / "assets" / "anim-rigs", ROOT.parent / "public" / "assets" / "anim-rigs"):
        if base.is_dir():
            names |= {os.path.splitext(x)[0] for x in os.listdir(base) if x.endswith(".json")}
    return names


def portrait_names(kind):
    base = ROOT / "assets" / "portraits" / "client" / kind
    if not base.is_dir():
        return set()
    return {os.path.splitext(x)[0] for x in os.listdir(base) if x.lower().endswith(".png")}


def stat_names(rel, field):
    data = load_json(rel) or {}
    out = set()
    for row in data.get("plants") or data.get("zombies") or []:
        for key in (field, "name", "plantType", "zombieType"):
            value = row.get(key)
            if isinstance(value, str) and value:
                out.add(value)
    return out


def collect(stages):
    """返回 {kind: {id: set(level_id)}}，以及每关的实体集合。"""
    need = {"plant": {}, "zombie": {}}
    per_level = {}
    for stage in stages:
        sid = stage.get("file") or stage.get("name")
        plants, zombies = set(), set()
        for key in ("usePlant", "prePlant", "izPlants"):
            for ref in stage.get(key) or []:
                if isinstance(ref, dict) and ref.get("id"):
                    plants.add(ref["id"])
        for key in ("zombiesToAppear", "izZombies"):
            for ref in stage.get(key) or []:
                if isinstance(ref, dict) and ref.get("id"):
                    zombies.add(ref["id"])
        per_level[sid] = {"plant": plants, "zombie": zombies, "kind": stage.get("kind")}
        for pid in plants:
            need["plant"].setdefault(pid, set()).add(sid)
        for zid in zombies:
            need["zombie"].setdefault(zid, set()).add(sid)
    return need, per_level


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=str(DOCS / "units-ledger.md"))
    ap.add_argument("--stdout", action="store_true")
    args = ap.parse_args()

    doc = load_json("data/client/stages.json")
    if doc is None:
        return 2
    stages = doc.get("stages") or []

    rigs = rig_names()
    porta = {"plant": portrait_names("plants"), "zombie": portrait_names("zombies")}
    stats = {
        "plant": stat_names("data/client/plant-stats.json", "plantType"),
        "zombie": stat_names("data/client/zombie-stats.json", "zombieType"),
    }

    need, per_level = collect(stages)

    def has_rig(uid):
        return uid in rigs or (uid + "Prefab") in rigs

    def has_portrait(kind, uid):
        return uid in porta[kind]

    def has_stat(kind, uid):
        return uid in stats[kind]

    rows = {}
    for kind in ("plant", "zombie"):
        items = []
        for uid, levels in need[kind].items():
            items.append({
                "id": uid,
                "levels": len(levels),
                "rig": has_rig(uid),
                "portrait": has_portrait(kind, uid),
                "stat": has_stat(kind, uid),
            })
        items.sort(key=lambda x: (-x["levels"], x["id"]))
        rows[kind] = items

    def ready(level, mode):
        """mode=any：有骨架或立绘即可显示；mode=rig：必须有骨架。"""
        units = [(k, uid) for k in ("plant", "zombie") for uid in level[k]]
        if not units:
            return True
        for kind, uid in units:
            if mode == "rig":
                if not has_rig(uid):
                    return False
            elif not (has_rig(uid) or has_portrait(kind, uid)):
                return False
        return True

    summary = {}
    for kind in ("level", "customIZ"):
        subset = [v for v in per_level.values() if v["kind"] == kind]
        summary[kind] = {
            "total": len(subset),
            "any": sum(1 for lv in subset if ready(lv, "any")),
            "rig": sum(1 for lv in subset if ready(lv, "rig")),
        }

    missing_both = [r for r in rows["plant"] if not r["rig"] and not r["portrait"]]
    missing_both += [r for r in rows["zombie"] if not r["rig"] and not r["portrait"]]

    lines = []
    lines.append("# 实体台账（自动生成）\n")
    lines.append("> 由 `tools/report_units.py` 生成，不要手改。口径见脚本头部注释。\n")
    lines.append("## 概览\n")
    lines.append("| 指标 | 植物 | 僵尸 |")
    lines.append("| --- | --- | --- |")
    lines.append("| 实体闭包 | %d | %d |" % (len(rows["plant"]), len(rows["zombie"])))
    lines.append("| 有骨架 | %d | %d |" % (
        sum(1 for r in rows["plant"] if r["rig"]),
        sum(1 for r in rows["zombie"] if r["rig"]),
    ))
    lines.append("| 有立绘 | %d | %d |" % (
        sum(1 for r in rows["plant"] if r["portrait"]),
        sum(1 for r in rows["zombie"] if r["portrait"]),
    ))
    lines.append("| 有数值 | %d | %d |" % (
        sum(1 for r in rows["plant"] if r["stat"]),
        sum(1 for r in rows["zombie"] if r["stat"]),
    ))
    lines.append("")

    lines.append("## 关卡就绪度\n")
    lines.append("「可显示」= 每个实体至少有骨架或立绘；「全骨架」= 每个实体都有骨架。\n")
    lines.append("| 类型 | 总数 | 可显示 | 全骨架 |")
    lines.append("| --- | --- | --- | --- |")
    for kind, label in (("level", "植物挑战"), ("customIZ", "IZ")):
        s = summary[kind]
        lines.append("| %s | %d | %d | %d |" % (label, s["total"], s["any"], s["rig"]))
    lines.append("")

    lines.append("## 既无骨架也无立绘（必须补资源或别名）\n")
    if missing_both:
        for r in missing_both:
            lines.append("- `%s`（%d 关需要）" % (r["id"], r["levels"]))
    else:
        lines.append("无。")
    lines.append("")

    for kind, label in (("plant", "植物"), ("zombie", "僵尸")):
        lines.append("## %s（按需要的关卡数排序，Top 60）\n" % label)
        lines.append("| id | 关卡数 | 骨架 | 立绘 | 数值 |")
        lines.append("| --- | --- | --- | --- | --- |")
        for r in rows[kind][:60]:
            mark = lambda ok: "✓" if ok else "—"
            lines.append("| `%s` | %d | %s | %s | %s |" % (
                r["id"], r["levels"], mark(r["rig"]), mark(r["portrait"]), mark(r["stat"])))
        if len(rows[kind]) > 60:
            lines.append("\n> 其余 %d 项省略。" % (len(rows[kind]) - 60))
        lines.append("")

    text = "\n".join(lines) + "\n"
    if args.stdout:
        print(text)
        return 0

    DOCS.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text(text, encoding="utf-8")
    print("[units] %s" % os.path.relpath(args.out, ROOT))
    print("  plants %d (rig %d, portrait %d) / zombies %d (rig %d, portrait %d)" % (
        len(rows["plant"]), sum(1 for r in rows["plant"] if r["rig"]),
        sum(1 for r in rows["plant"] if r["portrait"]),
        len(rows["zombie"]), sum(1 for r in rows["zombie"] if r["rig"]),
        sum(1 for r in rows["zombie"] if r["portrait"]),
    ))
    print("  levels ready: challenge %d/%d, IZ %d/%d" % (
        summary["level"]["any"], summary["level"]["total"],
        summary["customIZ"]["any"], summary["customIZ"]["total"],
    ))
    if missing_both:
        print("  missing rig+portrait: %d" % len(missing_both))
    return 0


if __name__ == "__main__":
    sys.exit(main())
