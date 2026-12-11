#!/usr/bin/env python3
"""素材快照门禁与裁剪：assets/ 只应保留「构建引用闭包」里的文件。

为什么要有它
------------
assets/ 是随仓库提交的快照层（生成物在 gen/ build/，解包源在仓库外），判据是
「被 tools/manifest 的清单与构建脚本引用」。过去 portraits / backgrounds 是整目录
rsync 进来的，必然带冗余（实测未引用 20+MB），而且没有门禁阻止它继续长。

闭包口径（与构建脚本一一对应）
------------------------------
  anim-rigs        = rig_entities.full.json 的 rig 文件名（refs_manifest.py）
  anim-parts       = index.json 收录的 <sid>.webp（export_rig.py 维护的子集）
  portraits/client = cards 包会打包的立绘：清单实体 + 关卡闭包里没骨骼但有立绘的实体
                     （与 tools/assets_closure.py 同一口径）
  backgrounds/client = menu/levelselect + scenes/*.webp（atlas_plan._bg_items）
其余目录（ui/fx/audio/fonts/tls/wiki）按全量引用处理，只做体积指纹。

assets.lock.json 记录每目录 files/bytes 与清单 sha256：素材升级后必须 --update，
否则 audit-assets 报漂移——用来发现「悄悄塞进仓库的未引用素材」。

用法
----
  python3 tools/check_assets.py                  # 校验（make audit-assets / verify）
  python3 tools/check_assets.py --update         # 重写 assets.lock.json
  python3 tools/check_assets.py --prune          # 只列出闭包外文件（dry-run）
  python3 tools/check_assets.py --prune --write  # 删除闭包外文件
"""
import argparse
import hashlib
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

from assets_closure import card_entries, load_json, manifest

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "assets"
LOCK = ASSETS / "assets.lock.json"
MANIFEST = ROOT / "tools" / "manifest" / "rig_entities.full.json"
FALLBACK_MANIFEST = ROOT / "tools" / "manifest" / "rig_entities.json"
PARTS_INDEX = ASSETS / "anim-parts" / "index.json"

# 只做指纹、不参与闭包裁剪的目录（全量引用 / 路径溯源）
FINGERPRINT_ONLY = ("assets/ui", "assets/fx", "assets/audio", "assets/fonts", "assets/tls",
                    "assets/portraits/wiki", "assets/backgrounds/wiki")

# 目录里的非素材文件（索引/说明）：不参与裁剪，否则 --write 会把索引当冗余删掉
KEEP_FILES = {"assets/anim-parts/index.json"}


def closure():
    """返回 {目录: 该目录下应保留的文件集合}。

    portraits 的口径与 cards 包完全一致（tools/assets_closure.py），否则会出现
    「文件被裁掉但构建还想打它」或反过来。
    """
    m = manifest()

    rigs = set()
    for kind in ("plants", "zombies"):
        for rig in (m.get(kind) or {}).values():
            rigs.add((ASSETS / "anim-rigs" / (str(rig) + ".json")).resolve())

    parts = set()
    for meta in load_json(PARTS_INDEX).values():
        name = (meta or {}).get("file")
        if name:
            parts.add((ASSETS / "anim-parts" / name).resolve())

    portraits = {Path(src).resolve() for _, src in card_entries()}

    bgs = set()
    base = ASSETS / "backgrounds" / "client"
    for name in ("menu", "levelselect"):
        p = base / (name + ".webp")
        if p.exists():
            bgs.add(p.resolve())
    for p in sorted((base / "scenes").glob("*.webp")):
        bgs.add(p.resolve())

    return {
        "assets/anim-rigs": rigs,
        "assets/anim-parts": parts,
        "assets/portraits/client": portraits,
        "assets/backgrounds/client": bgs,
    }


def dir_files(rel):
    """目录下所有文件（递归），返回 {abs_path: size}。"""
    d = ROOT / rel
    out = {}
    if not d.exists():
        return out
    for f in d.rglob("*"):
        if f.is_file():
            out[f.resolve()] = f.stat().st_size
    return out


def prune_candidates():
    """闭包外的文件：[(rel_path, size)]。"""
    out = []
    for rel, keep in closure().items():
        for path, size in dir_files(rel).items():
            name = path.relative_to(ROOT).as_posix()
            if path not in keep and name not in KEEP_FILES:
                out.append((name, size))
    out.sort()
    return out


def snapshot():
    """每目录 files/bytes 指纹（含仅指纹目录）。"""
    dirs = {}
    for rel, files in [(r, dir_files(r)) for r in
                       ("assets/anim-rigs", "assets/anim-parts",
                        "assets/portraits/client", "assets/backgrounds/client")]:
        dirs[rel] = {"files": len(files), "bytes": sum(files.values())}
    for rel in FINGERPRINT_ONLY:
        files = dir_files(rel)
        dirs[rel] = {"files": len(files), "bytes": sum(files.values())}
    return dirs


def manifest_sha():
    path = MANIFEST if MANIFEST.exists() else FALLBACK_MANIFEST
    if not path.exists():
        return ""
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def write_lock():
    data = {
        "note": "assets/ 快照指纹：素材变动后跑 make assets-update（tools/check_assets.py --update）",
        "updatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "manifest": MANIFEST.relative_to(ROOT).as_posix(),
        "manifestSha256": manifest_sha(),
        "dirs": snapshot(),
    }
    LOCK.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    total_files = sum(v["files"] for v in data["dirs"].values())
    total_mb = sum(v["bytes"] for v in data["dirs"].values()) / 1e6
    print("assets.lock.json: %d 目录 / %d 文件 / %.1f MB" % (len(data["dirs"]), total_files, total_mb))


def check():
    failed = False
    lock = load_json(LOCK)
    if not lock:
        print("  FAIL 缺 assets/assets.lock.json（先跑 make assets-update）", file=sys.stderr)
        return False

    # 1) 闭包外文件（未引用素材）
    stray = prune_candidates()
    stray_mb = sum(s for _, s in stray) / 1e6
    if stray:
        failed = True
        print("  FAIL 闭包外文件 %d 个 / %.1f MB（make assets-prune 查看，--write 删除）"
              % (len(stray), stray_mb), file=sys.stderr)
        for rel, size in stray[:8]:
            print("    %7.1f KB  %s" % (size / 1e3, rel), file=sys.stderr)
    else:
        print("  闭包外文件: 0")

    # 2) 指纹漂移（新增/删除了被引用的素材，或改了清单）
    now = snapshot()
    diffs = []
    if lock.get("manifestSha256") and lock["manifestSha256"] != manifest_sha():
        diffs.append("清单 sha256 变了（%s）" % lock.get("manifest", "rig_entities.full.json"))
    for rel, got in sorted(now.items()):
        want = (lock.get("dirs") or {}).get(rel)
        if want is None:
            diffs.append("%s 不在 lock 里" % rel)
        elif (want.get("files"), want.get("bytes")) != (got["files"], got["bytes"]):
            diffs.append("%s %d 文件/%.1fMB → %d 文件/%.1fMB"
                         % (rel, want.get("files") or 0, (want.get("bytes") or 0) / 1e6,
                            got["files"], got["bytes"] / 1e6))
    for rel in sorted((lock.get("dirs") or {})):
        if rel not in now:
            diffs.append("%s 目录没了（lock 里还有）" % rel)
    if diffs:
        failed = True
        print("  FAIL 素材指纹与 assets.lock.json 不一致（素材升级后跑 make assets-update）",
              file=sys.stderr)
        for d in diffs[:8]:
            print("    " + d, file=sys.stderr)
    else:
        print("  指纹: 与 assets.lock.json 一致")
    return not failed


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--update", action="store_true", help="重写 assets.lock.json")
    ap.add_argument("--prune", action="store_true", help="列出闭包外文件")
    ap.add_argument("--write", action="store_true", help="配合 --prune 真删除")
    args = ap.parse_args()

    print("check_assets:")
    if args.update:
        write_lock()
        return 0
    if args.prune:
        stray = prune_candidates()
        for rel, size in stray:
            print("  %7.1f KB  %s" % (size / 1e3, rel))
        print("  闭包外 %d 个 / %.1f MB" % (len(stray), sum(s for _, s in stray) / 1e6))
        if args.write and stray:
            for rel, _ in stray:
                (ROOT / rel).unlink()
            print("  已删除 %d 个（记得跑 make assets-update 更新指纹）" % len(stray))
        elif stray:
            print("  加 --write 才删除")
        return 0
    return 0 if check() else 1


if __name__ == "__main__":
    sys.exit(main())
