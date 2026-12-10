#!/opt/homebrew/bin/python3.14
"""离线渲染 rig 逐帧动画联系表（用于肉眼检查部件位置/姿态）。

用法: python3.14 tools/render_rig_frames.py [Key ...]
输出: build/frames/<Key>.png（行=状态，列=该状态的均匀采样帧）
"""
import json
import math
import sys
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
RIG_FILES = {
    "PeaShooter": "PeashooterPrefab", "SunFlower": "SunflowerPrefab",
    "WallNut": "WallNutPrefab", "CherryBomb": "CherryBombPrefab",
    "SnowPea": "SnowPeashooterPrefab",
    "NormalZombie": "NormalZombie", "ConeZombie": "ConeZombie", "FlagZombie": "FlagZombie",
}
U = 95.0          # 像素/单位
CELL_W, CELL_H = 150, 210
COLS = 8          # 每个状态采样帧数
STATE_ORDER = ["idle", "walk", "walk2", "attack", "attack_lose", "shoot", "Bomb",
               "shake", "nothing", "flag", "die"]
OUT = ROOT / "build/frames"


def lerp(a, b, u):
    return a + (b - a) * u


def sample_vec(keys, t, dims):
    if not keys:
        return None
    if len(keys) == 1 or t <= keys[0]["t"]:
        return keys[0]["v"]
    if t >= keys[-1]["t"]:
        return keys[-1]["v"]
    for i in range(1, len(keys)):
        if keys[i]["t"] > t:
            a, b = keys[i - 1], keys[i]
            span = b["t"] - a["t"]
            u = (t - a["t"]) / span if span > 0 else 0
            return [lerp(a["v"][d], b["v"][d], u) for d in range(dims)]
    return keys[-1]["v"]


def sample_step(keys, t):
    if not keys:
        return None
    if t < keys[0]["t"]:
        # Unity 的 ObjectReference 曲线首键前 clamp 到首键值
        return keys[0]
    v = keys[0]
    for k in keys:
        if k["t"] <= t:
            v = k
        else:
            break
    return v


class Rig:
    def __init__(self, key):
        self.key = key
        self.data = json.loads((ROOT / "assets/anim-rigs" / (RIG_FILES[key] + ".json")).read_text())
        self.parts = self.data["parts"]
        self.by_path = {p["path"]: i for i, p in enumerate(self.parts)}
        self.parent = []
        for p in self.parts:
            path = p["path"]
            self.parent.append(self.by_path.get(path.rsplit("/", 1)[0], -1) if "/" in path else -1)
        self.root = 0
        self.img_dir = ROOT / "build/parts" / key
        self._cache = {}
        f = ROOT / "assets/anim-parts/index.json"
        self.meta = json.loads(f.read_text()) if f.exists() else {}

    def part_img(self, sid):
        if sid in self._cache:
            return self._cache[sid]
        f = self.img_dir / (str(sid) + ".png")
        img = Image.open(f).convert("RGBA") if f.exists() else None
        self._cache[sid] = img
        return img

    def sample(self, clip, t):
        pos, rot, sc, act, spr = {}, {}, {}, {}, {}
        by_path = {c["path"]: c for c in clip.get("position", [])}
        for i, p in enumerate(self.parts):
            c = by_path.get(p["path"])
            if c:
                v = sample_vec(c["keys"], t, 2)
                if v:
                    pos[i] = (v[0], v[1])
        for c in clip.get("euler", []):
            i = self.by_path.get(c["path"])
            if i is not None:
                v = sample_vec(c["keys"], t, 3)
                if v:
                    rot[i] = math.radians(v[2])
        for c in clip.get("scale", []):
            i = self.by_path.get(c["path"])
            if i is not None:
                v = sample_vec(c["keys"], t, 2)
                if v:
                    sc[i] = (v[0], v[1])
        for c in clip.get("active", []):
            i = self.by_path.get(c["path"])
            if i is not None:
                v = sample_step(c["keys"], t)
                if v:
                    act[i] = v["v"] >= 0.5
        for c in clip.get("sprites", []):
            i = self.by_path.get(c["path"])
            if i is not None:
                v = sample_step(c["keys"], t)
                if v and v.get("sprite"):
                    spr[i] = int(v["sprite"])
        return pos, rot, sc, act, spr

    def active(self, act, i):
        v = act.get(i)
        if v is None:
            v = self.parts[i].get("active", True) is not False
        if not v:
            return False
        par = self.parent[i]
        return True if par < 0 else self.active(act, par)

    def world(self, pos, rot, sc):
        cache = {}

        def w(i):
            if i in cache:
                return cache[i]
            p = self.parts[i]
            bx = by = br = 0.0
            bsx = bsy = 1.0
            par = self.parent[i]
            if par >= 0:
                bx, by, br, bsx, bsy = w(par)
            is_root = i == self.root
            lx, ly = (0.0, 0.0) if is_root else (pos.get(i) or p["position"][:2])
            lr = 0.0 if is_root else rot.get(i, 0.0)
            s = sc.get(i) or (p["scale"][0], p["scale"][1])
            c, s2 = math.cos(br), math.sin(br)
            wx = bx + c * lx * bsx - s2 * ly * bsy
            wy = by + s2 * lx * bsx + c * ly * bsy
            cache[i] = (wx, wy, br + lr, bsx * s[0], bsy * s[1])
            return cache[i]
        return {i: w(i) for i in range(len(self.parts))}

    def bbox(self):
        """静态姿态的可见包围盒（世界单位）。"""
        world = self.world({}, {}, {})
        minx = miny = 1e9
        maxx = maxy = -1e9
        for i, p in enumerate(self.parts):
            if not self.active({}, i):
                continue
            sid = int(p.get("spriteId") or 0)
            meta = self.meta.get(str(sid)) or {}
            w = meta.get("width", 0)
            h = meta.get("height", 0)
            if not w:
                continue
            wx, wy, _, sx, sy = world[i]
            s = (abs(sx) + abs(sy)) / 2
            # 部件图尺寸是像素（PPU=100），换算成世界单位
            hw = w * s / 200.0
            hh = h * s / 200.0
            minx = min(minx, wx - hw)
            maxx = max(maxx, wx + hw)
            miny = min(miny, wy - hh)
            maxy = max(maxy, wy + hh)
        return minx, miny, maxx, maxy

    def render(self, clip, t):
        pos, rot, sc, act, spr = self.sample(clip, t)
        return self.render_pose(pos, rot, sc, act, spr)

    def render_pose(self, pos, rot, sc, act, spr):
        world = self.world(pos, rot, sc)
        minx, miny, maxx, maxy = self.bbox()
        kx = (CELL_W - 16) / max(0.001, maxx - minx)
        ky = (CELL_H - 20) / max(0.001, maxy - miny)
        k = min(kx, ky)                    # 世界单位 -> 像素
        ox0 = (minx + maxx) / 2
        canvas = Image.new("RGBA", (CELL_W, CELL_H), (0, 0, 0, 0))
        order = sorted(range(len(self.parts)), key=lambda i: (self.parts[i].get("order") or 0, i))
        for i in order:
            if not self.active(act, i):
                continue
            p = self.parts[i]
            sid = spr.get(i) or int(p.get("spriteId") or 0)
            if not sid:
                continue
            img = self.part_img(sid)
            if img is None:
                continue
            wx, wy, wr, wsx, wsy = world[i]
            s = (abs(wsx) + abs(wsy)) * 0.5
            scale = s * k / 100.0
            tw = max(1, int(round(img.width * scale)))
            th = max(1, int(round(img.height * scale)))
            img2 = img.resize((tw, th), Image.LANCZOS)
            img2 = img2.rotate(-math.degrees(wr), resample=Image.BICUBIC, expand=True)
            meta = self.meta.get(str(sid)) or {}
            px, py = (meta.get("pivot") or [0.5, 0.5])
            ox = (0.5 - px) * img2.width
            oy = (0.5 - py) * img2.height
            cx = CELL_W / 2 + (wx - ox0) * k + ox
            cy = CELL_H - 10 - (wy - miny) * k + oy
            canvas.alpha_composite(
                img2, (int(round(cx - img2.width / 2)), int(round(cy - img2.height / 2))))
        return canvas


def main(keys):
    OUT.mkdir(exist_ok=True)
    for key in keys:
        rig = Rig(key)
        states = [s for s in STATE_ORDER if s in rig.data["states"]] + \
                 [s for s in rig.data["states"] if s not in STATE_ORDER]
        rows = []
        for state in states:
            names = rig.data["states"][state]
            if not names:
                continue
            clip = rig.data["clips"].get(names[0])
            if not clip or not clip.get("length"):
                continue
            length = clip["length"]
            cells = []
            for c in range(COLS):
                t = length * c / max(1, COLS - 1)
                cells.append(rig.render(clip, t))
            rows.append((state, cells))
        if not rows:
            continue
        img = Image.new("RGBA", (COLS * CELL_W, len(rows) * CELL_H), (40, 44, 40, 255))
        for r, (state, cells) in enumerate(rows):
            for c, cell in enumerate(cells):
                img.alpha_composite(cell, (c * CELL_W, r * CELL_H))
        out = OUT / (key + ".png")
        img.save(out)
        print("wrote", out, "states:", [r[0] for r in rows])


if __name__ == "__main__":
    main(sys.argv[1:] or list(RIG_FILES))