#!/usr/bin/env python3
"""枚举 APK 里的命中/溅射粒子系统，并导出它们用的精灵。

客户端的命中特效大多是 ParticleSystem：UVModule 用 Sprite 模式列出若干张精灵，
粒子数量/寿命/速度/尺寸写在 InitialModule 里，而不是一张整帧翻页图。
UnityPy 1.10 读 ParticleSystem typetree 会在末尾越界，需要 1.25+。

用法:
  python3 tools/inspect_apk_effects.py --list                 # 列出所有含 Splat 的粒子系统
  python3 tools/inspect_apk_effects.py --list 命中|Splat       # 按正则过滤
  python3 tools/inspect_apk_effects.py --find 豌豆破裂          # 反查哪些粒子系统引用了该精灵
  python3 tools/inspect_apk_effects.py --export assets/fx/particles PuffShroom_puff2 Star_particles_0
  python3 tools/inspect_apk_effects.py --export /tmp/out 豌豆破裂_6

--export 默认从所有同名精灵里导出（同名精灵可能挂在不同的图集上，文件名带 pathId 区分），
用 --sprite-id 精确指定 Unity Sprite 的 pathId。素材按无损 webp 写入，与 assets/fx 口径一致。
"""
import argparse
import os
import re
import sys

try:
    import UnityPy
except ImportError:
    sys.exit("缺少 UnityPy，请先 pip3 install 'UnityPy>=1.25'")

DEFAULT_APK = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                           "tmp", "pvz4.1.apk")


class Effects:
    def __init__(self, apk):
        self.env = UnityPy.load(apk)
        self.byid = {o.path_id: o for o in self.env.objects}
        self.sprites = {}
        for o in self.env.objects:
            if o.type.name == "Sprite":
                try:
                    d = o.read_typetree()
                except Exception:
                    continue
                r = d.get("m_Rect", {})
                self.sprites[o.path_id] = {
                    "name": d.get("m_Name", ""),
                    "rect": (int(r.get("x", 0)), int(r.get("y", 0)),
                             int(r.get("width", 0)), int(r.get("height", 0))),
                    "texture": (d.get("m_RD") or {}).get("texture", {}).get("m_PathID", 0),
                }
        self.rows = self._particles()

    def go_name(self, pid):
        try:
            return self.byid[pid].read_typetree().get("m_Name", "")
        except Exception:
            return ""

    def _particles(self):
        rows = []
        for o in self.env.objects:
            if o.type.name != "ParticleSystem":
                continue
            try:
                t = o.read_typetree()
            except Exception:
                continue
            go = t.get("m_GameObject", {}).get("m_PathID", 0)
            im = t.get("InitialModule", {}) or {}
            uv = t.get("UVModule", {}) or {}
            size = im.get("startSize")
            rows.append({
                "ps": o.path_id,
                "name": self.go_name(go),
                "max": im.get("maxNumParticles"),
                "life": im.get("startLifetime", {}).get("scalar"),
                "speed": im.get("startSpeed", {}).get("scalar"),
                "size": size.get("scalar") if isinstance(size, dict) else size,
                "gravity": (t.get("ForceModule") or {}).get("y", {}).get("scalar"),
                "sprites": [s["sprite"]["m_PathID"] for s in (uv.get("sprites") or [])],
            })
        rows.sort(key=lambda r: (r["name"], r["ps"]))
        return rows

    def sprite_label(self, pid):
        s = self.sprites.get(pid)
        return s["name"] + " #%d %dx%d" % (pid, s["rect"][2], s["rect"][3]) if s else "#%d" % pid

    def list(self, pattern):
        rx = re.compile(pattern, re.I) if pattern else None
        for r in self.rows:
            if rx and not re.search(rx, r["name"]):
                continue
            print("%-22s ps=%-7s max=%-3s life=%-4s spd=%-4s size=%-4s grav=%-4s sprites=%s" % (
                r["name"], r["ps"], r["max"], r["life"], r["speed"], r["size"], r["gravity"],
                [self.sprite_label(p) for p in r["sprites"]]))

    def find(self, name):
        rx = re.compile(name, re.I)
        seen = set()
        for r in self.rows:
            names = [self.sprites[p]["name"] for p in r["sprites"] if p in self.sprites]
            if not any(rx.search(n) for n in names):
                continue
            key = (r["name"], tuple(r["sprites"]))
            if key in seen:
                continue
            seen.add(key)
            print("%-22s ps=%-7s max=%-3s life=%-4s size=%-4s sprites=%s" % (
                r["name"], r["ps"], r["max"], r["life"], r["size"],
                [self.sprite_label(p) for p in r["sprites"]]))

    def export(self, outdir, names, ids):
        os.makedirs(outdir, exist_ok=True)
        picks = []
        if ids:
            picks = [int(i) for i in ids if int(i) in self.sprites]
        else:
            rx = re.compile("|".join(re.escape(n) for n in names))
            picks = [pid for pid, s in self.sprites.items() if rx.fullmatch(s["name"])]
        if not picks:
            sys.exit("没有匹配的精灵；先用 --find / --list 确认名字")
        textures = {}
        for pid in picks:
            s = self.sprites[pid]
            tid = s["texture"]
            if tid not in self.byid or self.byid[tid].type.name != "Texture2D":
                print("skip %s #%d：无独立贴图（只存在于 SpriteAtlas，改用同名独立精灵）" % (s["name"], pid))
                continue
            if tid not in textures:
                tex = self.byid[tid].read().image.convert("RGBA")
                textures[tid] = tex
            tex = textures[tid]
            x, y, w, h = s["rect"]
            # Unity 纹理坐标原点在左下，PIL 在左上
            crop = tex.crop((x, tex.height - y - h, x + w, tex.height - y))
            stem = re.sub(r'[\\/:*?"<>| ]+', "_", s["name"])
            path = os.path.join(outdir, "%s.webp" % stem)
            same = [p for p in picks if self.sprites[p]["name"] == s["name"]]
            if len(same) > 1:
                path = os.path.join(outdir, "%s_%d.webp" % (stem, pid))
            crop.save(path, "WEBP", lossless=True, quality=100, method=6)
            print("%s <- %s #%d %dx%d" % (path, s["name"], pid, w, h))


def main():
    ap = argparse.ArgumentParser(description="枚举/反查/导出 APK 命中特效粒子")
    ap.add_argument("--apk", default=DEFAULT_APK)
    ap.add_argument("--list", nargs="?", const="", metavar="REGEX")
    ap.add_argument("--find", nargs="+", metavar="SPRITE")
    ap.add_argument("--export", nargs="+", metavar="OUTDIR SPRITE...")
    ap.add_argument("--sprite-id", nargs="*", help="配合 --export 按 Sprite pathId 精确导出")
    args = ap.parse_args()

    fx = Effects(args.apk)
    if args.list is not None:
        fx.list(args.list)
    if args.find:
        for n in args.find:
            fx.find(n)
    if args.export:
        if len(args.export) < 2 and not args.sprite_id:
            sys.exit("--export 需要 输出目录 + 至少一个精灵名（或用 --sprite-id）")
        fx.export(args.export[0], args.export[1:], args.sprite_id)
    if args.list is None and not args.find and not args.export:
        ap.print_help()


if __name__ == "__main__":
    main()
