#!/usr/bin/env python3
# 把完整 Noto Sans SC 裁成游戏 runtime 用的小字库。
#
# 源字体只入库、不直接进游戏：assets/fonts/NotoSansSC-Regular.ttf
# 产物只包含 src/ 与配表里真正出现的字，写到 build/fonts/ 后由站点/原生运行时加载。
# 新增文案后重跑 `make font`；缺字会直接报错，避免上线后出现方框。
#
# `--check`（make audit-font）是另一件事：校验「已经构建出来的产物」是否还覆盖
# 「当前文案」。裁剪本身不会因为文案变多而自动重跑，所以必须有这个门禁。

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


def wanted_chars(source_cps: set[int]) -> tuple[set[str], set[str], set[str]]:
    """按当前文案算出子集应包含的字符：(硬要求, 全部候选, 实际保留)。

    硬要求 = REQUIRED_DIRS 里的界面/配表文案，源字体缺任何一个都必须报错；
    候选 = src/ 全量（含注释）+ 基础符号，源字体没有的那些不写进子集。
    build 与 --check 都走这一份口径，避免两边判定不一致。
    """
    required = collect_chars(REQUIRED_DIRS)
    extras = collect_chars((ROOT / "src",)) | base_chars()
    kept = required | {ch for ch in extras if ord(ch) in source_cps}
    return required, extras, kept


def locate(chars: list[str]) -> list[str]:
    """把缺字回溯到来源文件：一眼看出是哪条新增文案没进字库。

    同一个字可能同时出现在注释和 i18n 里，所以每个字最多记两个来源，避免只看到注释。
    """
    wanted = set(chars)
    hits: dict[str, list[str]] = {}
    for base in REQUIRED_DIRS + (ROOT / "src",):
        if not base.exists():
            continue
        for path in sorted(base.rglob("*")):
            if not path.is_file() or path.suffix.lower() not in TEXT_SUFFIXES:
                continue
            text = read_text(path)
            for ch in list(wanted):
                found = hits.setdefault(ch, [])
                if len(found) >= 2:
                    continue
                if ch in text:
                    found.append(path.relative_to(ROOT).as_posix())
    return ["%s -> %s" % (ch, ", ".join(hits.get(ch) or ["(基础符号范围，不在文案文件里)"]))
            for ch in chars]


def check(args: argparse.Namespace) -> int:
    """校验已有字库是否覆盖当前文案；改了文案却没重跑 make font 时失败。

    比的是产物 cmap，不看 build/fonts/charset.txt：运行时加载的只有这个 ttf，
    charset.txt 是副产物，不能当作「字库已更新」的证据。
    """
    if not args.output.exists():
        print("font: 尚未构建 %s，跳过校验（make font 会生成）" % args.output)
        return 0
    if not args.source.exists():
        print("源字体不存在: %s" % args.source, file=sys.stderr)
        return 1

    source_cps = font_codepoints(args.source)
    required, _extras, want = wanted_chars(source_cps)
    have = {chr(cp) for cp in font_codepoints(args.output)}
    missing = sorted(ch for ch in want if ch not in have)
    if not missing:
        print("font: %s 覆盖当前文案 %d 个字符" % (args.output, len(want)))
        return 0

    hard = [ch for ch in missing if ch in required]
    print(
        "字库过期：%s 缺 %d 个当前文案里的字符（其中 %d 个是界面/配表硬要求），"
        "游戏里会渲染成方框" % (args.output, len(missing), len(hard)),
        file=sys.stderr,
    )
    print("  缺字: %s%s" % ("".join(missing[:40]), " ..." if len(missing) > 40 else ""),
          file=sys.stderr)
    for line in locate(missing[:5]):
        print("  " + line, file=sys.stderr)
    print("重跑 `make font` 重建字库（Web 还要重新出站点/镜像才会生效）。", file=sys.stderr)
    return 1


def main() -> int:
    parser = argparse.ArgumentParser(description="按游戏文案裁剪 Noto Sans SC")
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--output", type=Path, default=OUTPUT)
    parser.add_argument("--charset-out", type=Path, default=ROOT / "build/fonts/charset.txt")
    parser.add_argument("--check", action="store_true",
                        help="只校验已有字库是否覆盖当前文案，不重建")
    args = parser.parse_args()

    if args.check:
        return check(args)

    if not args.source.exists():
        print("源字体不存在: %s" % args.source, file=sys.stderr)
        return 1

    source_cps = font_codepoints(args.source)
    # 只把配表/运行时文案里出现的字视为硬要求；基础符号按字体实际覆盖情况保留。
    required, extras, kept = wanted_chars(source_cps)
    missing = sorted(ch for ch in required if ord(ch) not in source_cps)
    if missing:
        print("源字体缺字 %d 个: %s" % (len(missing), "".join(missing)), file=sys.stderr)
        print("请换完整 Noto Sans SC，或把未使用字符从文案中移走。", file=sys.stderr)
        return 1

    # 源字体没有的基础符号/注释字符不写进子集；上面的 required 已严格检查运行时文案。
    skipped = sorted(ch for ch in extras if ord(ch) not in source_cps)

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
