#!/usr/bin/env python3
"""检查黏土原画及公共资源，禁止旧图集输入重新进入仓库。"""
import argparse
import hashlib
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "assets"
LOCK = ASSETS / "assets.lock.json"
MANIFEST = ROOT / "tools/manifest/clay.json"
ART = ASSETS / "art"
SHARED = ("assets/audio", "assets/fonts", "assets/tls")


def load_json(path):
    return json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}


def sources():
    return {ART / name for name in load_json(MANIFEST)["sources"]}


def prune_candidates():
    keep = sources() | {LOCK, ASSETS / "SOURCE.json"}
    stray = []
    # 同时检测迁移前的顶层原画目录，防止旧副本重新入库。
    for root in (ASSETS, ROOT / "art"):
        for path in root.rglob("*"):
            if not path.is_file() or path in keep:
                continue
            if any(path.is_relative_to(ROOT / folder) for folder in SHARED):
                continue
            stray.append((path.relative_to(ROOT).as_posix(), path.stat().st_size))
    return sorted(stray)


def snapshot():
    result = {}
    for rel in (*SHARED, ART.relative_to(ROOT).as_posix()):
        files = sorted(p for p in (ROOT / rel).rglob("*") if p.is_file())
        digest = hashlib.sha256()
        for path in files:
            digest.update(path.relative_to(ROOT).as_posix().encode() + b"\0")
            digest.update(hashlib.sha256(path.read_bytes()).digest())
        result[rel] = {"files": len(files), "bytes": sum(p.stat().st_size for p in files),
                       "sha256": digest.hexdigest()}
    return result


def manifest_sha():
    return hashlib.sha256(MANIFEST.read_text(encoding="utf-8").encode()).hexdigest()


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
    if lock.get("manifestSha256") != manifest_sha():
        diffs.append("清单 sha256 变了（%s）" % lock.get("manifest", MANIFEST.name))
    for rel, got in sorted(now.items()):
        want = (lock.get("dirs") or {}).get(rel)
        if want is None:
            diffs.append("%s 不在 lock 里" % rel)
        elif (want.get("files"), want.get("bytes")) != (got["files"], got["bytes"]):
            diffs.append("%s %d 文件/%.1fMB → %d 文件/%.1fMB"
                         % (rel, want.get("files") or 0, (want.get("bytes") or 0) / 1e6,
                            got["files"], got["bytes"] / 1e6))
        elif want.get("sha256") != got["sha256"]:
            diffs.append(f"{rel} 文件名或内容变了")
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
    missing = sorted(str(p.relative_to(ROOT)) for p in sources() if not p.is_file())
    if missing:
        print("缺少原画或切层配置", *missing, sep="\n", file=sys.stderr)
        return 1
    if args.update:
        if prune_candidates():
            sys.exit("存在未引用素材，请先运行 make assets-prune")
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
