"""Assemble the clay lawn and pool vehicles from independently animated parts."""
import json
import subprocess

# 部件在原画格中的编号、装配中心和尺寸。向右行驶，原点位于车身中心。
LAND = [
    ("handle", 2, -48, 27, 72, 73), ("pipe", 7, -34, 13, 29, 29),
    ("blade", 6, 50, -31, 41, 41), ("deck", 0, 4, -17, 137, 49),
    ("motor", 3, 7, 12, 66, 55), ("starter", 4, 6, 38, 24, 14),
    ("lamp", 5, 42, 11, 21, 25), ("grille", 7, -15, -16, 26, 15),
    ("rear", 1, -37, -34, 48, 48), ("front", 1, 26, -36, 43, 43),
    ("smoke", 15, -53, 35, 32, 23),
]
WATER = [
    ("motor", 3, -60, -4, 34, 32), ("propeller", 11, -72, -37, 34, 34),
    ("flag", 13, 3, 46, 33, 40), ("cabin", 9, -5, 3, 88, 51),
    ("roof", 10, -7, 31, 88, 26), ("hull", 8, 4, -25, 154, 58),
    ("ring", 12, -35, -20, 35, 35), ("lamp", 5, 39, 1, 16, 20),
    ("port", 5, 8, -25, 12, 13), ("starboard", 5, 26, -23, 12, 13),
    ("wake", 14, -80, -37, 42, 26),
]


def track(name, duration, values):
    return {"path": "root/" + name, "keys": [
        {"t": duration * i / (len(values) - 1), "v": v} for i, v in enumerate(values)]}


def motion(parts, water, state, duration):
    moving = state in ("move", "water")
    starting = state == "shoot"
    clip = dict(length=duration, position=[], euler=[], active=[])
    for name, _, x, y, *_ in parts:
        if name in ("smoke", "wake"):
            clip["active"].append(track(name, duration, [int(moving or starting)] * 2))
            offsets = [(0, 0), (-9, 5), (-14, 10), (-9, 5), (0, 0)]
        elif water:
            offsets = [(0, 0), (0, 3 if moving else 1.5), (0, 0)]
        elif name in ("rear", "front", "blade"):
            offsets = [(0, 0), (0, 0)]
        elif starting:
            pull = (-12, 10) if name == "starter" else (-4, -3)
            offsets = [(0, 0), pull, (1, 2), (0, 0)]
        elif moving:
            offsets = [(0, 0), (0, 2), (0, 0), (0, 2), (0, 0)]
        else:
            continue
        clip["position"].append(track(name, duration, [[(x+dx)/100, (y+dy)/100, 0] for dx, dy in offsets]))
        if moving and name in ("rear", "front", "blade", "propeller"):
            turns = 2 if name in ("blade", "propeller") else 1
            angles = range(0, -360 * turns - 1, -90)
        elif name == "flag":
            angles = (0, 9 if moving else 3, 0)
        elif starting and name == "handle":
            angles = (0, 7, -3, 0)
        else:
            continue
        clip["euler"].append(track(name, duration, [[0, 0, angle] for angle in angles]))
    return clip


def build(source, out, convert):
    directory = out / "anim-parts"
    index_path = directory / "index.json"
    index = json.loads(index_path.read_text())
    for water, entity, parts in ((False, "LawnMower", LAND), (True, "PoolCleaner", WATER)):
        path = out / "anim-rigs" / (entity + ".json")
        rig = json.loads(path.read_text())
        root, template = rig["parts"]
        rig["parts"] = [root]
        icon = [convert, "-size", "206x144", "xc:none"]
        for order, (name, cell, x, y, w, h) in enumerate(parts):
            sid = 910000 + 100 * int(water) + order
            file = directory / f"{sid}.png"
            col, row = cell % 4, cell // 4
            left, top = round(313.5 * col), round(313.5 * row)
            subprocess.run([convert, str(source / "mower-parts.png"), "-crop", f"313x313+{left}+{top}",
                            "+repage", "-channel", "A", "-level", "94%,99%", "+channel",
                            "-trim", "+repage", "-resize", f"{w}x{h}!", str(file)], check=True)
            index[str(sid)] = dict(name=entity + "_" + name, file=file.name, width=w, height=h,
                                   pivot=[.5, .5], rect=[0, 0, w, h])
            visible = name not in ("smoke", "wake")
            rig["parts"].append(dict(template, name=name, path="root/"+name, position=[x/100, y/100],
                                     sprite=name, spriteId=sid, order=order, active=visible))
            if visible:
                icon.extend([str(file), "-geometry", f"+{103+x-w//2}+{72-y-h//2}", "-composite"])
        states = {"idle_water": 1.6, "water": .48} if water else {"idle": 1.6, "shoot": .42, "move": .42}
        rig["states"] = {key: [key] for key in states}
        rig["clips"] = {key: motion(parts, water, key, duration) for key, duration in states.items()}
        path.write_text(json.dumps(rig))
        dest = out / "fx/mower" / ("pool_cleaner.png" if water else "mower.webp")
        subprocess.run(icon + ["-trim", "+repage", str(dest)], check=True)
    index_path.write_text(json.dumps(index))
