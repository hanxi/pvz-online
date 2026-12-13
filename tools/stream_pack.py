#!/usr/bin/env python3
"""把站点 manifest 拆成「首包」与「更新包」清单（手机小包 / 应用内更新用）。

口径只有一份：platform/web/public/game/manifest.json（prepare-runtime.mjs 生成，
boot 来自站点文件集减去各层，tiers 来自 build/stream_plan.json）。
Web 按场景需求下载，initial 标记给端上的打包/更新器用。

两种打包形态，显式二选一（`--package`，默认 auto → 有 initial 层就当小包）：
    full   首包 = 全部文件，没有更新包（传统整包安装）
    small  首包 = boot + initial=true 的层，其余层是后台下载的更新包
打法不对会直接报错（比如没跑 INITIAL_LEVELS 却要小包），不静默降级。

用法：
    python3 tools/stream_pack.py --package full            # 汇总
    python3 tools/stream_pack.py --package small --files   # 首包文件清单
    python3 tools/stream_pack.py --package small --update-files
    python3 tools/stream_pack.py --manifest <path> ...     # 默认 platform/web/public/game/manifest.json
"""
import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

GAME = ROOT / "platform" / "web" / "public" / "game"


def split(manifest, package):
    """返回 (首包文件, 更新包文件)；口径不成立时返回 (None, 错误说明)。"""
    boot = list(manifest.get("boot") or [])
    tiers = manifest.get("tiers") or []
    mode = manifest.get("mode") or "all"
    initial, rest = [], []
    for tier in tiers:
        (initial if tier.get("initial") else rest).extend(tier.get("files") or [])

    if package == "auto":
        package = "small" if initial else "full"
    if package == "small":
        if mode != "stream":
            return None, "这个构建是 mode=all（不分层），打不了小包：用 make assets INITIAL_LEVELS=N 重建"
        if not initial:
            return None, "manifest 里没有 initial 层：用 make assets INITIAL_LEVELS=N 重建"
        return boot + initial, rest
    # full：所有层都进首包（initial 标记只是给小包用的，整包忽略它）
    return boot + initial + rest, []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--manifest", default=str(GAME / "manifest.json"))
    ap.add_argument("--package", choices=("auto", "small", "full"), default="auto",
                    help="small=前 N 关小包；full=整包（无更新包）；auto=有 initial 层就当小包")
    ap.add_argument("--files", action="store_true", help="只列首包文件")
    ap.add_argument("--update-files", action="store_true", help="只列更新包文件")
    args = ap.parse_args()

    path = Path(args.manifest)
    if not path.is_absolute():
        path = ROOT / path
    if not path.exists():
        print("缺少 %s：先跑 make assets rigs && (cd website && pnpm run prepare:runtime)"
              % path, file=sys.stderr)
        return 1
    manifest = json.loads(path.read_text(encoding="utf-8"))
    urls = manifest.get("urls") or {}

    def total(files):
        size = 0
        for file in files:
            url = urls.get(file, file)
            candidates = (path.parent / url, GAME / url, ROOT / file, GAME / file)
            source = next((candidate for candidate in candidates if candidate.is_file()), None)
            if source is not None:
                size += source.stat().st_size
        return size

    package = args.package
    if package == "auto":
        package = "small" if any(t.get("initial") for t in manifest.get("tiers") or []) else "full"
    first, update = split(manifest, package)
    if first is None:
        print("错误：%s" % update, file=sys.stderr)
        return 1

    if args.files:
        for f in first:
            print(f)
        return 0
    if args.update_files:
        for f in update:
            print(f)
        return 0

    mode = manifest.get("mode") or "all"
    shown = path.relative_to(ROOT) if path.is_relative_to(ROOT) else path
    print("manifest: %s（mode=%s）  打包形态：%s"
          % (shown, mode, "小包" if package == "small" else "整包"))
    print("  首包      %5d 文件  %6.1fMB" % (len(first), total(first) / 1e6))
    if package == "full":
        print("  更新包        0 文件（整包安装，版本升级靠整体替换）")
        return 0
    print("  更新包    %5d 文件  %6.1fMB" % (len(update), total(update) / 1e6))
    for tier in manifest.get("tiers") or []:
        files = tier.get("files") or []
        print("   %-14s %-6s %4d 文件  %5.1fMB"
              % (tier.get("name"), "首包" if tier.get("initial") else "更新",
                 len(files), total(files) / 1e6))
    return 0


if __name__ == "__main__":
    sys.exit(main())
