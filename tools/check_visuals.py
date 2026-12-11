#!/usr/bin/env python3
"""视觉资源门禁：统计 src/ 里彩色 quad 的用法，用基线做"只减不增"的棘轮。

背景：玩法里的草坪格、子弹、阳光底等仍有一批 quad 占位，P2~P4 会逐项替换。
菜单/选关/设置/HUD/进度条已改为自绘 UI（src/ui/theme.lua），这些 quad 是最终设计，
不再对应客户端 UI 切片；基线仍锁住总量，避免顺手新增未设计的占位。

用法：
  python3 tools/check_visuals.py            # 报告并对比基线（退出码 0）
  python3 tools/check_visuals.py --strict   # 超过基线则退出码 1（CI 用）
  python3 tools/check_visuals.py --update   # 用当前计数重写基线
"""
import argparse
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASELINE = ROOT / "tools" / "manifest" / "visual_baseline.txt"
SRC = ROOT / "src"

QUAD_RE = re.compile(r"\bquad\.quad\s*\(")
# 构建期程序化画出来的图形也算占位（页画布 Image.new 是合法的，逐图元绘制不是）
PROCEDURAL = [
    (ROOT / "tools" / "atlas_plan.py", re.compile(r"ImageDraw|\.ellipse\(|\.rectangle\(")),
]


def scan():
    counts = {}
    for path in sorted(SRC.rglob("*.lua")):
        text = path.read_text(encoding="utf-8", errors="replace")
        n = len(QUAD_RE.findall(text))
        if n:
            counts[str(path.relative_to(ROOT))] = n
    return counts


def load_baseline():
    if not BASELINE.exists():
        return None
    out = {}
    for line in BASELINE.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        path, _, value = line.partition("\t")
        if path and value.isdigit():
            out[path] = int(value)
    return out


def save_baseline(counts):
    BASELINE.parent.mkdir(parents=True, exist_ok=True)
    lines = [
        "# 由 tools/check_visuals.py --update 生成；每个文件允许的 quad.quad 次数。",
        "# 自绘 UI（theme/hud/progress）的 quad 是最终设计；只减不增，新增后同步基线。",
    ]
    for path in sorted(counts):
        lines.append("%s\t%d" % (path, counts[path]))
    BASELINE.write_text("\n".join(lines) + "\n", encoding="utf-8")


def procedural_hits():
    hits = []
    for path, pattern in PROCEDURAL:
        if not path.exists():
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        n = len(pattern.findall(text))
        if n:
            hits.append((str(path.relative_to(ROOT)), n))
    return hits


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--strict", action="store_true")
    ap.add_argument("--update", action="store_true")
    args = ap.parse_args()

    counts = scan()
    total = sum(counts.values())
    print("quad.quad: %d 处，分布在 %d 个文件" % (total, len(counts)))
    for path in sorted(counts, key=lambda p: -counts[p]):
        print("  %-40s %d" % (path, counts[path]))

    proc = procedural_hits()
    if proc:
        print("构建期程序化图形（应替换为正式素材）：")
        for path, n in proc:
            print("  %-40s %d" % (path, n))

    if args.update:
        save_baseline(counts)
        print("baseline 已更新: %s" % os.path.relpath(BASELINE, ROOT))
        return 0

    baseline = load_baseline()
    if baseline is None:
        print("baseline 不存在，先跑 --update")
        return 0

    grown = []
    for path, n in counts.items():
        if n > baseline.get(path, 0):
            grown.append((path, baseline.get(path, 0), n))
    for path, n in baseline.items():
        if n and path not in counts:
            print("  (已清空) %s: %d -> 0" % (path, n))

    if grown:
        print("超过基线（新增占位）：")
        for path, old, new in grown:
            print("  %s: %d -> %d" % (path, old, new))
    else:
        print("基线对比：未新增占位")

    if args.strict and (grown or proc):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
