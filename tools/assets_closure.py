#!/usr/bin/env python3
"""素材闭包口径（单一真值）。

同一份「哪些实体有立绘 / 哪些文件算构建引用」被三处共用，避免口径漂移：
  tools/atlas_plan.py    cards 包打哪些立绘
  tools/check_assets.py  assets/ 里哪些立绘/背景是闭包内
  tools/check_data.py    可见外观覆盖率（骨架或立绘）

为什么 cards 要遍历「关卡引用闭包」而不只是骨架清单：
  有 10 来个实体（IceZombie / DancerPolZombie / plant-0222 …）没有骨架但有立绘，
  旧逻辑只按 rig_entities.full.json 打包，它们既进不了图集、又被台账算成缺美术。
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "tools" / "manifest" / "rig_entities.full.json"
FALLBACK_MANIFEST = ROOT / "tools" / "manifest" / "rig_entities.json"
ALIASES = ROOT / "tools" / "manifest" / "aliases.json"
STAGES = ROOT / "data" / "client" / "stages.json"
PORTRAITS = ROOT / "assets" / "portraits" / "client"


def load_json(path, default=None):
    if not path.exists():
        return default if default is not None else {}
    with Path(path).open(encoding="utf-8") as f:
        return json.load(f)


def manifest():
    """构建清单：full 优先，缺了退回 M1 小清单（干净环境仍能跑）。"""
    return load_json(MANIFEST if MANIFEST.exists() else FALLBACK_MANIFEST)


def manifest_ids(kind):
    return set((manifest().get(kind) or {}).keys())


def rig_ids():
    return manifest_ids("plants") | manifest_ids("zombies")


def stage_refs():
    """297 关引用的实体 id：卡池 / 出怪 / 预置 / IZ 防守（与 check_data 同口径）。"""
    refs = set()
    for st in (load_json(STAGES).get("stages") or []):
        for key in ("usePlant", "zombiesToAppear", "izZombies", "prePlant", "izPlants"):
            for it in (st.get(key) or []):
                if isinstance(it, dict) and it.get("id"):
                    refs.add(it["id"])
    return refs


def portrait_index():
    """stem(lower) -> [文件]；大小写不敏感（SunFlower.png / SnowPeaShooter.png）。

    用 list 不用单值：同一 stem 可能有大小写不同的多份，单值会把另一份误判成冗余。
    """
    idx = {}
    if not PORTRAITS.exists():
        return idx
    for f in sorted(PORTRAITS.rglob("*")):
        if f.suffix.lower() in (".png", ".webp"):
            idx.setdefault(f.stem.lower(), []).append(f)
    return idx


def resolve_portraits(key, kind, idx=None, aliases=None):
    """实体 id -> 立绘文件列表；先 id 本身，再 aliases 里的目标（大小写不敏感）。"""
    idx = idx if idx is not None else portrait_index()
    aliases = aliases if aliases is not None else load_json(ALIASES)
    for cand in (key, (aliases.get(kind) or {}).get(key)):
        if not cand:
            continue
        got = idx.get(cand.lower())
        if got:
            return got
    return []


def card_entries():
    """cards 包的 [(sprite 名, 立绘路径)]。

    sprite 名必须是 HUD 查询用的实体 id（`sprites.get(card.kind)`）。顺序：
      1. 骨架清单里的实体（297 关能种/能刷出来的主体）；
      2. 关卡引用闭包里「没有骨架但有立绘」的实体（补漏）。
    """
    m = manifest()
    aliases = load_json(ALIASES)
    idx = portrait_index()
    out, seen = [], set()

    def add(name, kind):
        if name in seen:
            return
        paths = resolve_portraits(name, kind, idx, aliases)
        if paths:
            out.append((name, paths[0]))
            seen.add(name)

    for kind in ("plants", "zombies"):
        for key in (m.get(kind) or {}):
            add(key, kind)
    for ref in sorted(stage_refs()):
        if ref not in seen:
            add(ref, "plants")
            add(ref, "zombies")
    return out
