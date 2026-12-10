#!/usr/bin/env python3
"""生成 soluna 音频 bundle（build/audio/sounds.dl）。

soluna 用 miniaudio 解码，ogg 可直接播放；filename 相对工程根（音频服务不做路径拼接）。
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
AUDIO = ROOT / "assets" / "audio"
OUT = ROOT / "build" / "audio"


def scan(sub):
    folder = AUDIO / sub
    if not folder.exists():
        return []
    return sorted(folder.glob("*.ogg"))


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    entries = []
    for name, sub, extra in [
        ("music", "bgm", "group : music\nloop : true\nstream : true\nvolume : 0.6"),
        ("sfx", "sfx", "group : sfx"),
    ]:
        for path in scan(sub):
            entries.append((
                path.stem,
                "assets/audio/%s/%s" % (sub, path.name),
                extra,
            ))

    dl = OUT / "sounds.dl"
    with dl.open("w", encoding="utf-8", newline="\n") as f:
        for name, filename, extra in entries:
            f.write("--\nname : %s\nfilename : %s\n%s\n\n" % (name, filename, extra))
    print("pack_audio: %d sounds -> %s" % (len(entries), dl.relative_to(ROOT)))
    return 0


if __name__ == "__main__":
    sys.exit(main())