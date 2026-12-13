"""开发模式（`tools/run_web.sh --dev`）的站点清单生成器。

正式构建走 `platform/web/scripts/prepare-runtime.mjs`（拷贝文件 + 写清单）；本地开发
不想为了改一行 Lua 重建镜像，所以这里只做「算清单」这一件事：

  build/dev/html/game/manifest.json  ← 仓库里的文件集合 + build/stream_plan.json

游戏文件本身一个字节都不拷：`--dev` 启动的 nginx 容器把 `src/`、`gen/`、
`build/atlas` 等目录直接挂到 `/usr/share/nginx/html/game/` 下面，改完存盘刷新
浏览器就生效；只有**新增/删除文件**（新 Lua 模块、图集页数变化）需要重跑本脚本
或加 `--watch` 让它自己盯着。

口径必须与 `platform/web/scripts/prepare-runtime.mjs` 的 GAME_ENTRIES / skipFile /
buildManifest 保持一致。那边是交付口径，这边是开发口径；改了一处记得改另一处
（`make audit-stream` 只校验 stream.lua 与 stream_plan.json，管不到这里）。

  python3 tools/web_root.py                          # 写一次清单
  python3 tools/web_root.py --watch                  # 文件集变化时自动重写
  python3 tools/web_root.py --out <path> --root <dir>
"""
import argparse
import json
import time
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parent.parent

# 与 prepare-runtime.mjs 的 GAME_ENTRIES 同序同义
GAME_ENTRIES = [
    "main.game",
    "src",
    "gen",
    # src/save.lua 运行期 require "3rd.jsonlua.json"
    "3rd/jsonlua/json.lua",
    # 系统字体优先；Web 只带 make font 裁出的 Noto 小字库（同 prepare-runtime）
    "build/fonts/NotoSansSC-Regular.ttf",
    # sounds.dl 的 filename 相对工程根，音频文件也要进站点（同 prepare-runtime）
    "assets/audio",
    "build/atlas",
    "build/audio",
    # 工具缓存，默认管线不产出；有就带上
    "build/parts",
    # extlua side module（材质 + 网络桥）
    "bin/wasm/pvzmat.wasm",
]
OPTIONAL_ENTRIES = {"build/parts"}


def skip_file(rel):
    """build/atlas 下的构建元数据 json 与逐实体骨架不进站点（同 prepare-runtime）。"""
    if rel.startswith("build/atlas/") and rel.endswith(".json"):
        return True
    base = PurePosixPath(rel).name
    return rel.startswith("gen/rigs/") and not base.startswith("tier_")


def collect(root, fallback, release_urls):
    """按 GAME_ENTRIES 收集站点文件，选择工作区路径或镜像中的版本化 URL。

    fallback 是解包出来的镜像站点目录（build/dev/html/game）：工作区里没有的条目
    （典型是 bin/wasm/pvzmat.wasm）就用镜像里那份。"""
    paths = []
    urls = {}
    for entry in GAME_ENTRIES:
        source = root / entry
        if not source.exists():
            packaged = {
                file: url for file, url in release_urls.items()
                if file == entry or file.startswith(entry + "/")
            }
            if packaged:
                paths.extend(packaged)
                urls.update(packaged)
                continue
            alt = Path(fallback) / entry if fallback else None
            if alt is not None and alt.exists():
                source = alt
            elif entry in OPTIONAL_ENTRIES:
                continue
            else:
                raise SystemExit("缺少 %s：%s（先跑 make data assets rigs）" % (entry, source))
        if source.is_dir():
            for file in sorted(source.rglob("*")):
                if not file.is_file():
                    continue
                rel = PurePosixPath(entry, file.relative_to(source).as_posix()).as_posix()
                if not skip_file(rel):
                    paths.append(rel)
        else:
            paths.append(entry)
    paths.sort()
    return paths, urls


def snapshot(root, fallback, release_urls):
    """文件集合 + stream_plan.json 的 mtime；--watch 用它判断清单要不要重写。"""
    plan = root / "build" / "stream_plan.json"
    plan_mtime = plan.stat().st_mtime_ns if plan.exists() else 0
    paths, urls = collect(root, fallback, release_urls)
    return tuple(paths), urls, plan_mtime


def split_audio(paths, tiers, deferred):
    """音频拆出 boot（与 prepare-runtime.mjs 的 addAudioTiers 同口径）：
    audio = 菜单曲 + 音效；audio_bgm = 其余 BGM（选曲时请求）。"""
    head, tail = [], []
    for file in paths:
        if not file.startswith("assets/audio/"):
            continue
        if file == "assets/audio/bgm/menu.ogg" or file.startswith("assets/audio/sfx/"):
            head.append(file)
        else:
            tail.append(file)
        deferred.add(file)
    out = list(tiers)
    at = 1 if out else 0
    if head:
        out.insert(at, {"name": "audio", "initial": False, "files": head})
    if tail:
        out.append({"name": "audio_bgm", "initial": False, "files": tail})
    return out


def build_manifest(root, paths, release):
    """工作区缺少分包计划时用镜像的分包口径。"""
    plan_path = root / "build" / "stream_plan.json"
    if plan_path.exists():
        plan = json.loads(plan_path.read_text(encoding="utf-8"))
    elif release:
        plan = release
    else:
        return {"mode": "all", "boot": paths, "tiers": []}
    mode = "all" if plan.get("mode") == "all" else "stream"
    if mode == "all":
        return {"mode": mode, "boot": paths, "tiers": []}
    known = set(paths)
    deferred = set()
    tiers = []
    missing = []
    for tier in plan.get("tiers") or []:
        if tier.get("name") in ("audio", "audio_bgm"):
            continue
        files = []
        for file in tier.get("files") or []:
            if file not in known:
                missing.append("%s: %s" % (tier.get("name"), file))
                continue
            files.append(file)
            deferred.add(file)
        if files:
            tiers.append({"name": tier.get("name"), "initial": tier.get("initial") is True,
                          "files": files})
    if missing:
        raise SystemExit("stream_plan 引用的文件不在工作区里（先跑 make data assets rigs）：\n  "
                         + "\n  ".join(missing[:8])
                         + ("\n  …共 %d 个" % len(missing) if len(missing) > 8 else ""))
    tiers = split_audio(paths, tiers, deferred)
    boot = [file for file in paths if file not in deferred]
    return {"mode": mode, "boot": boot, "tiers": tiers}


def write_manifest(root, out, fallback, release):
    paths, urls = collect(root, fallback, release.get("urls", {}))
    manifest = build_manifest(root, paths, release)
    if urls:
        manifest["urls"] = urls
    if release.get("runtime"):
        manifest["runtime"] = release["runtime"]
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
                   encoding="utf-8")
    print("dev manifest: game %d files（mode %s，boot %d，%d 个延迟层）-> %s"
          % (len(paths), manifest["mode"], len(manifest["boot"]), len(manifest["tiers"]), out))
    return manifest


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=str(ROOT), help="仓库根（默认本文件上一级）")
    ap.add_argument("--out", default=str(ROOT / "build" / "dev" / "html" / "game" / "manifest.json"),
                    help="写到哪里（默认 build/dev/html/game/manifest.json）")
    ap.add_argument("--watch", action="store_true",
                    help="常驻：文件集合变化（新增/删除）时重写清单，内容改动不用管")
    ap.add_argument("--interval", type=float, default=1.0, help="--watch 的轮询间隔秒")
    ap.add_argument("--fallback", default="",
                    help="工作区缺文件时去这里找（--dev 传解包出来的 build/dev/html/game）")
    args = ap.parse_args()

    root = Path(args.root).resolve()
    fallback = Path(args.fallback) if args.fallback else None
    out = Path(args.out)
    if not out.is_absolute():
        out = Path.cwd() / out

    release = {}
    if fallback:
        for path in (fallback / ".release-manifest.json", fallback / "manifest.json"):
            if path.exists():
                data = json.loads(path.read_text(encoding="utf-8"))
                if isinstance(data, dict):
                    release = data
                break
    write_manifest(root, out, fallback, release)
    if not args.watch:
        return 0

    print("监听文件集变化（%s，Ctrl+C 停止；容器不受影响）…" % out)
    last = snapshot(root, fallback, release.get("urls", {}))
    try:
        while True:
            now = snapshot(root, fallback, release.get("urls", {}))
            if now != last:
                last = now
                write_manifest(root, out, fallback, release)
            time.sleep(args.interval)
    except KeyboardInterrupt:
        print("")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
