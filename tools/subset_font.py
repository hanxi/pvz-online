#!/usr/bin/env python3
# 把完整 Noto Sans SC 裁成游戏 runtime 用的小字库。
#
# 源字体只入库、不直接进游戏：assets/fonts/NotoSansSC-Regular.ttf
# 产物只包含 src/ 与配表里真正出现的字，写到 build/fonts/ 后由站点/原生运行时加载。
# 新增文案后重跑 `make font`；缺字会直接报错，避免上线后出现方框。

from __future__ import annotations

import argparse
import sys
from pathlib import Path

try:
    from fontTools import subset
    from fontTools.ttLib import TTFont
except ImportError:
    print("缺少 fonttools，请先执行: pip3 install fonttools", file=sys.stderr)
    raise SystemExit(2)

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "assets/fonts/NotoSansSC-Regular.ttf"
OUTPUT = ROOT / "build/fonts/NotoSansSC-Regular.ttf"

# 不管当前文案有没有用到，这些基础字符都保留：ASCII、拉丁补充、标点、箭头、数学符号、全角。
BASE_RANGES = (
    (0x20, 0x7E),      # ASCII
    (0xA0, 0xFF),      # Latin-1 supplement
    (0x2000, 0x206F),  # General punctuation
    (0x2190, 0x21FF),  # Arrows
    (0x2200, 0x22FF),  # Mathematical operators
    (0x25A0, 0x25FF),  # Geometric shapes
    (0x3000, 0x303F),  # CJK punctuation
    (0xFE10, 0xFE1F),  # Vertical forms
    (0xFF00, 0xFFEF),  # Halfwidth and fullwidth forms
)

# 这些文件是运行时文案/配表；这里出现的字必须全部被源字体覆盖。
# 不扫 gen/data：它是生成物，先跑 font 再跑 gen_data，避免旧产物里的缺字卡住构建。
REQUIRED_DIRS = (
    ROOT / "data/client",
    ROOT / "data/pvzrh/4.1",
    ROOT / "src/ui",
    ROOT / "src/scenes",
    ROOT / "src/boot",
)
TEXT_SUFFIXES = {".lua", ".json", ".txt"}


def read_text(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8", errors="ignore")
    except OSError:
        return ""


def collect_chars(paths: tuple[Path, ...]) -> set[str]:
    chars: set[str] = set()
    for base in paths:
        if not base.exists():
            continue
        for path in base.rglob("*"):
            if not path.is_file() or path.suffix.lower() not in TEXT_SUFFIXES:
                continue
            for ch in read_text(path):
                cp = ord(ch)
                if cp >= 0x20 and cp != 0x7F:
                    chars.add(ch)
    return chars


def base_chars() -> set[str]:
    chars: set[str] = set()
    for start, end in BASE_RANGES:
        chars.update(chr(cp) for cp in range(start, end + 1))
    return chars


def font_codepoints(path: Path) -> set[int]:
    font = TTFont(str(path), lazy=True)
    try:
        cmap = font.getBestCmap() or {}
        return set(cmap)
    finally:
        font.close()


def main() -> int:
    parser = argparse.ArgumentParser(description="按游戏文案裁剪 Noto Sans SC")
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--output", type=Path, default=OUTPUT)
    parser.add_argument("--charset-out", type=Path, default=ROOT / "build/fonts/charset.txt")
    args = parser.parse_args()

    if not args.source.exists():
        print("源字体不存在: %s" % args.source, file=sys.stderr)
        return 1

    source_cps = font_codepoints(args.source)
    # 只把配表/运行时文案里出现的字视为硬要求；基础符号按字体实际覆盖情况保留。
    required = collect_chars(REQUIRED_DIRS)
    missing = sorted(ch for ch in required if ord(ch) not in source_cps)
    if missing:
        print("源字体缺字 %d 个: %s" % (len(missing), "".join(missing)), file=sys.stderr)
        print("请换完整 Noto Sans SC，或把未使用字符从文案中移走。", file=sys.stderr)
        return 1

    # 源字体没有的基础符号/注释字符不写进子集；上面的 required 已严格检查运行时文案。
    extras = collect_chars((ROOT / "src",)) | base_chars()
    skipped = sorted(ch for ch in extras if ord(ch) not in source_cps)
    kept = required | {ch for ch in extras if ord(ch) in source_cps}

    text = "".join(sorted(kept))
    options = subset.Options()
    options.layout_features = ["*"]
    options.name_IDs = ["*"]
    options.name_legacy = True
    options.name_languages = ["*"]
    options.notdef_outline = True
    options.recalc_bounds = True

    font = subset.load_font(str(args.source), options)
    try:
        subsetter = subset.Subsetter(options=options)
        subsetter.populate(text=text)
        subsetter.subset(font)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        subset.save_font(font, str(args.output), options)
    finally:
        font.close()

    out_cps = font_codepoints(args.output)
    out_missing = sorted(ch for ch in required if ord(ch) not in out_cps)
    if out_missing:
        print("子集字体缺字 %d 个: %s" % (len(out_missing), "".join(out_missing)), file=sys.stderr)
        return 1

    if args.charset_out:
        args.charset_out.parent.mkdir(parents=True, exist_ok=True)
        args.charset_out.write_text(text, encoding="utf-8")

    print(
        "font: %s -> %s (%d chars, %.2fMB -> %.2fMB)"
        % (
            args.source.name,
            args.output,
            len(kept),
            args.source.stat().st_size / (1024 * 1024),
            args.output.stat().st_size / (1024 * 1024),
        )
    )
    if skipped:
        print("font: 跳过源字体没有的基础符号 %d 个" % len(skipped))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
