#!/usr/bin/env python3
"""Assemble the desktop and offline Web downloads from built runtime files."""

import argparse
import io
import json
import tarfile
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile


ROOT = Path(__file__).resolve().parents[1]
BRANDING = ROOT / "platform/branding"
NATIVE = {
    "windows": ("soluna.exe", "dll", "Play.cmd"),
    "macos": ("soluna", "dylib", "Play.command"),
    "linux": ("soluna", "so", "play.sh"),
}


def licenses(network=False):
    files = {
        "PVZ.txt": "LICENSE",
        "Soluna.txt": "3rd/soluna/LICENSE",
        "jsonlua.txt": "3rd/jsonlua/LICENSE",
        "NotoSansSC.txt": "assets/fonts/OFL.txt",
        "lsocket.txt": "3rd/lsocket/doc/LICENSE",
        "MbedTLS.txt": "3rd/mbedtls/LICENSE",
        "CA-bundle.txt": "assets/tls/LICENSE.certifi",
        "miniaudio.txt": "3rd/soluna/3rd/miniaudio/LICENSE",
        "sokol.txt": "3rd/soluna/3rd/sokol/LICENSE",
        "yoga.txt": "3rd/soluna/3rd/yoga/LICENSE",
        "zlib.txt": "3rd/soluna/3rd/zlib/LICENSE",
        "minizip.txt": "3rd/soluna/3rd/zlib/contrib/minizip/LICENSE.Info-Zip",
        "stb.txt": "3rd/soluna/3rd/stb/LICENSE",
        "stb_image_resize.txt": "3rd/soluna/3rd/stb_image_resize/LICENSE",
    }
    desktop_only = {"lsocket.txt", "MbedTLS.txt", "CA-bundle.txt"}
    for name, path in files.items():
        if name not in desktop_only or network:
            yield ROOT / path, f"licenses/{name}"


def game_files():
    required = [
        "main.game", "3rd/jsonlua/json.lua", "gen/fonts.lua", "gen/rigs.lua",
        "gen/data/plants.lua", "build/atlas/battle_00.dl", "build/atlas/cards.dl",
        "build/audio/sounds.dl", "build/fonts/NotoSansSC-Regular.ttf",
        "assets/tls/cacert.pem", "assets/audio/bgm/menu.ogg",
    ]
    files = {path: ROOT / path for path in required}
    for directory, pattern in (
        ("src", "*.lua"), ("gen/data", "*.lua"), ("gen/rigs", "tier_*.lua"),
        ("build/atlas", "*.dl"), ("build/atlas", "*.png"), ("assets/audio", "*.ogg"),
    ):
        for path in sorted((ROOT / directory).rglob(pattern)):
            files[path.relative_to(ROOT).as_posix()] = path
    files.update((name, path) for path, name in licenses(network=True))
    return files


def require_files(files):
    for path in files.values():
        if not path.is_file():
            raise FileNotFoundError(path)


def desktop(platform, output):
    engine, extension, launcher = NATIVE[platform]
    files = game_files()
    # Windows Nightly 使用 MSVC，Soluna 按编译器名区分 Windows 构建目录。
    engine_platform = "msvc" if platform == "windows" else platform
    files[engine] = ROOT / "3rd/soluna/bin" / engine_platform / "release" / engine
    files["platform/branding/icon-192.png"] = BRANDING / "icon-192.png"
    for name in ("pvzmat", "lsocket", "tls"):
        relative = f"build/lib/{name}.{extension}"
        files[relative] = ROOT / relative
    require_files(files)
    if platform == "windows":
        script = '@echo off\r\ncd /d "%~dp0" || exit /b 1\r\nsoluna.exe main.game cpath=./build/lib/?.dll\r\n'
        with ZipFile(output, "w", ZIP_DEFLATED, compresslevel=3) as archive:
            for name, path in files.items():
                archive.write(path, f"pvz/{name}")
            archive.writestr(f"pvz/{launcher}", script)
    else:
        script = '#!/bin/sh\ncd "$(dirname "$0")" || exit 1\n'
        script += f'exec ./soluna main.game "cpath=./build/lib/?.{extension}" "$@"\n'
        with tarfile.open(output, "w:gz", compresslevel=3) as archive:
            for name, path in files.items():
                archive.add(path, f"pvz/{name}")
            data = script.encode()
            entry = tarfile.TarInfo(f"pvz/{launcher}")
            entry.mode = 0o755
            entry.size = len(data)
            archive.addfile(entry, io.BytesIO(data))


def android_assets(output):
    files = game_files()
    require_files(files)
    # Soluna 用 ZIP 中的相对路径读取游戏，APK 的 manifest、DEX 和原生库保留在标准位置。
    with ZipFile(output, "a", ZIP_DEFLATED, compresslevel=3) as archive:
        for name, path in files.items():
            archive.write(path, name)


def android_icon(resources):
    from PIL import Image

    # 自适应图标图层是 108 dp，把完整图案放进 66 dp 的安全区。
    directory = resources / "drawable-nodpi"
    directory.mkdir(parents=True, exist_ok=True)
    with Image.open(BRANDING / "icon-512.png") as source:
        foreground = source.resize((192, 192), Image.Resampling.LANCZOS)
    layer = Image.new("RGBA", (324, 324))
    layer.paste(foreground, (66, 66))
    layer.save(directory / "ic_launcher_foreground.png")


def web(site, output):
    manifest = json.loads((site / "play/game/manifest.json").read_text(encoding="utf-8"))
    required = [
        "index.html", "icon.svg", "_headers", "play/index.html", "play/manifest.json",
        "play/game/manifest.json",
        "play/icon.svg", "play/icon-192.png", "play/icon-512.png",
    ]
    required += [f"play/{manifest['runtime']}{name}" for name in ("soluna.js", "soluna.wasm")]
    required += [f"play/game/{file}" for file in manifest["urls"].values()]
    entries = manifest["boot"] + [file for tier in manifest["tiers"] for file in tier["files"]]
    if not {"main.game", "src/main.lua", "bin/wasm/pvzmat.wasm"} <= set(entries):
        raise ValueError("Web manifest is missing the game entry points")
    if set(entries) != manifest["urls"].keys():
        raise ValueError("Web manifest lists different files in tiers and URL mappings")
    for name in required:
        if not (site / name).is_file():
            raise FileNotFoundError(site / name)

    with ZipFile(output, "w", ZIP_DEFLATED, compresslevel=3) as archive:
        for path in sorted(site.rglob("*")):
            if path.is_file():
                archive.write(path, f"site/{path.relative_to(site).as_posix()}")
        for path, name in licenses():
            archive.write(path, name)
        archive.write(ROOT / "platform/web/serve-offline.py", "serve.py")
        archive.writestr("README.txt", """解压后运行 python3 serve.py（Windows 用 py -3 serve.py）。
在支持 WebGPU 的浏览器打开 http://127.0.0.1:8090/play/。
游戏资源均在压缩包里，可断网玩单机。存档保存在该地址对应的浏览器存储里。

Extract the ZIP, then run python3 serve.py (Windows: py -3 serve.py).
Open http://127.0.0.1:8090/play/ in a browser with WebGPU. Single-player works offline.
""")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="kind", required=True)
    native = subparsers.add_parser("desktop")
    native.add_argument("platform", choices=NATIVE)
    browser = subparsers.add_parser("web")
    browser.add_argument("site", type=Path)
    android = subparsers.add_parser("android-assets")
    icon = subparsers.add_parser("android-icon")
    for subparser in (native, browser, android, icon):
        subparser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    if args.kind == "desktop":
        desktop(args.platform, args.output)
    elif args.kind == "web":
        web(args.site, args.output)
    elif args.kind == "android-assets":
        android_assets(args.output)
    else:
        android_icon(args.output)


if __name__ == "__main__":
    main()
