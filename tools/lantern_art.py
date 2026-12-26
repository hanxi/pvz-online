"""Generate the lantern theme from gameplay IDs, scene geometry and effect names."""
import argparse
import colorsys
import hashlib
import json
import math
import os
import random
import subprocess
from pathlib import Path

from PIL import Image, ImageDraw

MANIFEST = Path(__file__).resolve().parent / "manifest"
INK = "#19233d"
GOLD = "#ffbd57"
LIGHT = "#fff7cb"


def sprite(group, name, front):
    seed = hashlib.sha256(name.encode()).digest()
    hue = seed[0] / 256

    def tint(value):
        return tuple(round(v * 255) for v in colorsys.hsv_to_rgb(hue, .64, value))

    base, shade = tint(.94), tint(.55)
    im = Image.new("RGBA", (384, 384))
    d = ImageDraw.Draw(im)

    def poly(points, color):
        d.polygon(points, color)
        d.line(points + [points[0]], INK, 9, joint="curve")

    def oval(x, y, a, b, color, edge=INK):
        d.ellipse((x-a, y-b, x+a, y+b), color, edge, 8)

    def bar(points, color, width):
        d.line(points, INK, width+14, "curve")
        d.line(points, color, width, "curve")

    oval(192, 337, 125, 20, (10, 19, 44, 65), None)
    key = name.lower()
    def has(words):
        return any(w in key for w in words.split())

    if group == "zombies":
        # 正面双翼展开，侧面收翼并露出尾穗。
        x = 192 if front else 128
        for s in (-1, 1) if front else (1,):
            reach = 143 if front else 209
            tip = 55 + seed[1] % 78
            oval(x+s*82, 240, 60, 65, shade)
            poly([(x, 215), (x+s*reach, tip), (x+s*(reach-16), 203),
                  (x+s*96, 260), (x+s*48, 236)], base)
            oval(x+s*(reach-54), 182, 30, 29, GOLD)
            oval(x+s*(reach-54), 182, 14, 14, INK)
            for j in range(1 + seed[2] % 4):
                oval(x+s*(reach-38-j*15), 217-j*3, 6, 6, LIGHT, None)
        for i in range(3):
            oval(x+(0 if front else 30)*(2-i), 299-35*i, 35+i*9, 29, GOLD if i == 1 else shade)
        for s in (-1, 1):
            bar([(x, 151), (x+s*47, 59), (x+s*73, 45)], GOLD, 8)
            oval(x+s*73, 45, 14, 14, base)
        oval(x, 166, 78, 69, LIGHT)
        oval(x, 181, 66, 44, INK)
        for dx in (-29, 29) if front else (-39,):
            oval(x+dx, 175, 12, 22, GOLD, None)
        if has("boss gargantuar king queen"):
            poly([(x-71,112),(x-91,33),(x-36,69),(x,15),(x+36,69),(x+91,33),(x+71,112)],GOLD)
            oval(x,80,14,17,base)
        elif has("bucket football iron helmet shield door"):
            poly([(x-91,157),(x-63,77),(x+51,75),(x+94,151)],shade)
            d.line((x-68,136,x+68,129),LIGHT,10)
        elif has("drown duck snork dolphin"):
            oval(x,286,111,42,base)
            oval(x,274,72,21,shade)
        elif has("snow ice"):
            for dx in (-42,0,42):
                poly([(x+dx-22,118),(x+dx,49),(x+dx+22,118)],"#82dcff")
        elif has("imp jack paper"):
            poly([(x-83,212),(x-54,253),(x+59,253),(x+87,212),(x,232)],base)
    elif name in ("LilyPad", "Pot", "ExtraPot"):
        poly([(22,145),(362,145),(302,273),(82,273)],shade)
        oval(192,144,171,78,base)
        oval(192,144,130,53,INK)
        oval(192,144,111,40,GOLD if front else LIGHT)
        for x in (121,192,263):
            oval(x,247,13,13,GOLD)
    elif group == "plants":
        x = 192 if front else 236
        for s in (-1, 1):
            bar([(192, 253), (192+s*83, 290), (192+s*100, 327)], shade, 28)
        oval(192, 272, 81, 36, GOLD)
        poly([(99, 134), (285, 134), (257, 262), (127, 262)], shade)
        if front:
            poly([(150, 118), (192, 24), (234, 118)], GOLD)
            x = 192
        oval(x, 191, 61, 62, GOLD)
        oval(x, 191, 46, 47, INK)
        for dx in (-19, 19) if front else (14,):
            oval(x+dx, 186, 9, 18, LIGHT, None)
        top = 43 + seed[1] % 50
        oval(192, top, 24, 26, GOLD)
        span = 112 + seed[2] % 48
        poly([(192-span, 141), (123, top+21), (192, top), (261, top+21),
              (192+span, 141), (192, 124)], base)
        d.line([(115, 113), (153, top+22), (186, top+13)], LIGHT, 9)
        for s in (-1, 1):
            y = 188 + seed[3] % 57
            bar([(192+s*(span-12), 142), (192+s*(span-12), y)], GOLD, 5)
            oval(192+s*(span-12), y, 15, 21, GOLD)
        if has("nut pumpkin shield"):
            for s in (-1,1):
                poly([(192+s*78,160),(192+s*148,144),(192+s*152,246),
                      (192+s*94,290)],shade)
                oval(192+s*118,201,12,12,GOLD)
        elif has("sun coin gold"):
            for j in range(8):
                a = j*math.pi/4
                oval(192+int(59*math.cos(a)),84+int(56*math.sin(a)),20,20,GOLD)
            oval(192,84,44,44,LIGHT)
        elif has("mine bomb doom cherry"):
            bar([(192,85),(216,35),(257,43)],GOLD,10)
            oval(265,45,31,31,"#ff6048")
            oval(265,45,13,13,LIGHT,None)
        elif has("ice snow winter"):
            for j in (-1,0,1):
                u = 192+54*j
                poly([(u-28,102),(u,16+27*abs(j)),(u+28,102)],"#89edff")
        elif has("pea shoot gatling cannon"):
            for j in range(3 if has("gatling three") else 1):
                u,v = (155+j*40,53) if front else (322,141+40*j)
                oval(u,v,26,26,GOLD)
                oval(u,v,13,13,INK)
        elif has("puff shroom fume"):
            for j in (-1,0,1):
                oval(192+j*73,95+abs(j)*16,28,18,LIGHT)
        elif has("star torch fire"):
            poly([(139,102),(115,33),(170,64),(192,13),(224,69),(274,27),(244,108)],"#ff7047")
        else:
            for j in range(1+seed[4]%4):
                oval(119+j*47,112,13,13,LIGHT)
    else:
        for x in (103, 281):
            oval(x, 236, 52, 83, INK)
            oval(x, 236, 33, 52, GOLD)
        poly([(70, 215), (192, 67), (314, 215), (192, 297)], base)
        oval(192 if front else 252, 197, 47, 47, LIGHT)
    return im.resize((128, 128), Image.Resampling.LANCZOS)


def save(im, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path, lossless=True)


def scene(key, info, vertical=False):
    rng = random.Random(key)
    geom = info["geometry"]
    grid = info["grid"]
    rows = info["rows"]
    w, h = 1280, 660
    anchor = info.get("art", {})
    left = anchor.get("x", 223)
    top = anchor.get("y", 122 if geom == "pool" else 86)
    cw = anchor.get("cw", grid["cw"]/1.8)
    ch = anchor.get("ch", (h-top)/rows if geom == "pool" else grid["ch"]/1.8)
    if vertical:
        w, h = 720, 1280
        left, top, cw, ch = 48, 120, 104, 624/rows
    night = info["nightTint"] or "night" in key.lower()
    hue = rng.uniform(.48, .73) if night else rng.uniform(.08, .46)
    if "Lava" in key:
        hue = .02

    def tone(v):
        return tuple(round(255*i) for i in colorsys.hsv_to_rgb(hue, .54, v))

    im = Image.new("RGB", (w, h), tone(.31))
    d = ImageDraw.Draw(im)
    for i in range(350):
        x, y = rng.randrange(w), rng.randrange(h)
        r = rng.randrange(5, 45)
        d.polygon([(x-r,y), (x,y-r), (x+r,y), (x,y+r)], tone(rng.uniform(.28,.43)))
    for i in range(35):
        x, y = rng.randrange(w), rng.randrange(h)
        d.line((x,y-40,x,y), INK, 3)
        d.rounded_rectangle((x-8,y-11,x+8,y+11), 5, GOLD, INK, 2)
        d.line((x,y-7,x,y+6), LIGHT, 4)
    for row in range(rows):
        for col in range(10):
            water = row+1 in info["waterRows"] or dict(row=row+1, col=col+1) in info.get("waterCells", [])
            x, y = left+cw*col, top+ch*row
            y -= info["slope"] * max(0, info.get("slopeColumns",0)-col-.5) * ch/grid["ch"]
            a, b = cw, ch
            if vertical:
                x, y, a, b = left+ch*row, top+cw*(9-col), ch, cw
            v = (.47 if night else .73) + .055*((row+col)%2)
            tile = ("#388aa5" if night else "#55bbce") if water else tone(v)
            d.rounded_rectangle((x,y,x+a-2,y+b-2), 9, tile, tone(.39), 2)
            d.line((x+9,y+5,x+a-10,y+5), "#98d8e6" if water else tone(v+.1), 2)
            for j in range(4):
                u, t = x+rng.randint(11,int(a)-22), y+rng.randint(13,int(b)-14)
                if water:
                    d.arc((u-6,t-6,u+10,t+4), 10, 170, "#adebf4", 2)
                else:
                    d.line((u-3,t-3,u,t,u+4,t-6), tone(v-.08), 2)
    return im


def effect(group, name):
    key = name.lower()
    seed = hashlib.sha256(name.encode()).digest()
    im = Image.new("RGBA", (192,192))
    d = ImageDraw.Draw(im)
    color = GOLD
    for words, tint in [("snow ice freeze winter splash", "#69dcff"), ("fire cherry red explode", "#ff674d"),
                        ("pea cactus melon", "#9de445"), ("puff curse doom hypno", "#bd8afb"),
                        ("iron silver", "#abbcd5"), ("dirt", "#9d6446")]:
        if any(word in key for word in words.split()):
            color = tint
            break

    def star(r, ratio, count, fill, outline=None):
        pts = []
        for i in range(count*2):
            angle = i*math.pi/count
            length = r*(ratio if i%2 else 1)
            pts.append((96+length*math.cos(angle),96+length*math.sin(angle)))
        d.polygon(pts, fill, outline, width=5)

    if group == "mower":
        return sprite("props", "PoolCleaner" if "pool" in key else "LawnMower", False)
    if group == "glove":
        for i in range(4):
            x = 40+31*i
            d.rounded_rectangle((x, 14+abs(i-1)*12,x+30,120),14,GOLD,INK,5)
        d.rounded_rectangle((39,78,159,174),30,GOLD,INK,6)
        d.rounded_rectangle((10,74,58,137),22,GOLD,INK,5)
        star(29,.4,4,LIGHT)
    elif group == "shovel":
        d.line((35,156,155,36),INK,31)
        d.line((35,156,155,36),GOLD,17)
        d.polygon([(12,180),(18,118),(58,83),(109,134),(74,174)],"#89ded8",INK,7)
        d.ellipse((126,7,185,66),GOLD,INK,6)
    elif group == "sun":
        if key.startswith("sun1"):
            star(94,.63,12,(255,190,40,160))
        elif key.startswith("sun2"):
            star(77,.81,8,GOLD,INK)
        else:
            star(58,.54,4,LIGHT)
    elif "explo" in key or "powie" in key or "spudow" in key or "muzzle" in key:
        star(94,.56,8+seed[0]%6,color)
        star(69,.48,7,LIGHT)
        star(37,.65,5,color)
    elif group == "particles":
        star(85,.55+seed[0]/600,3+seed[1]%5,color)
        d.ellipse((58,49,87,76),(255,255,255,155))
    else:
        star(93,.49 if "star" in key else .85, 5 if "star" in key else 6, color,INK)
        star(57,.48,4,LIGHT)
        d.ellipse((75,75,117,117),color)
    return im.resize((96,96),Image.Resampling.LANCZOS)


def rig(name, sid, group):
    parts = []
    for path, num in [("root",0), ("root/body",sid)]:
        parts.append(dict(name=path.split("/")[-1], path=path, position=[0,0],
                          rotation=[0,0,0,1], scale=[1,1], active=True,
                          sprite=name if num else None, spriteId=num, order=0, color=None))
    if name in ("LilyPad", "Pot", "ExtraPot"):
        parts[1]["scale"] = [.76,.76]
    clips = {}
    sign = -1 if group == "zombies" else 1
    for state, duration, dx, dy in [("idle",1.6,0,.04), ("walk",.6,0,.09),
                                    ("attack",.45,.13,.02), ("shoot",.32,-.08,.02),
                                    ("die",.5,0,-.26)]:
        keys = [{"t":0,"v":[0,0,0]}, {"t":duration/2,"v":[sign*dx,dy,0]},
                {"t":duration,"v":[0,-.55 if state=="die" else 0,0]}]
        clips[state] = dict(length=duration,position=[dict(path="root/body",keys=keys)])
    # 保留控制器依赖的状态名。所有曲线按动作类型重新生成。
    source = MANIFEST.parents[1]/"assets"/"anim-rigs"/f"{name}.json"
    if source.exists():
        for state in json.loads(source.read_text())["states"]:
            if state.startswith("state_") or state in clips:
                continue
            motion = "attack"
            if any(w in state.lower() for w in ("walk","jump","ride","swim","rise","fly")):
                motion = "walk"
            elif any(w in state.lower() for w in ("idle","stand","sleep","wait")):
                motion = "idle"
            elif any(w in state.lower() for w in ("shoot","fire","throw","blow")):
                motion = "shoot"
            elif state in ("death","crash","fall"):
                motion = "die"
            clips[state] = clips[motion]
    return dict(entity=name, parts=parts, states={k:[k] for k in clips}, clips=clips)


def playable():
    root = MANIFEST.parents[1]
    lua = root / "build/bin" / ("lua.exe" if os.name == "nt" else "lua")
    script = """
        local rules = require "src.battle.rules"
        for _, group in ipairs {"plants", "zombies"} do
            for id in pairs(rules[group]) do print(group, id) end
        end
    """
    rows = subprocess.check_output([lua, "-e", script], cwd=root, text=True)
    return {name: group for group, name in (line.split() for line in rows.splitlines())}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    out = parser.parse_args().output
    groups = json.loads((MANIFEST / "rig_entities.full.json").read_text())
    # 关卡中还有仅有卡面或完全没有旧图的实体，统一补齐。
    units = playable()
    # 原清单部分阵营按文件名猜测，方向以战斗表为准。
    for name, group in sorted(units.items()):
        other = "plants" if group == "zombies" else "zombies"
        file = groups[other].pop(name, name)
        groups[group].setdefault(name, file)
    out.mkdir(parents=True, exist_ok=True)
    (out/"manifest.json").write_text(json.dumps(groups,indent=2))
    (out/"playable.json").write_text(json.dumps(sorted(units),indent=2))
    preview = Image.new("RGB", (768, 512), "#d5e7df")
    seen, index, files = set(), {}, set()
    (out/"anim-rigs").mkdir(parents=True,exist_ok=True)
    for group, names in groups.items():
        for i, (name, file) in enumerate(names.items()):
            for front in (False, True):
                im = sprite(group, name, front)
                digest = hashlib.sha256(im.tobytes()).digest()
                if digest in seen:
                    raise ValueError(f"duplicate sprite {group}/{name}")
                seen.add(digest)
                if i < 6 and group != "props":
                    preview.paste(im, (128*i, 256*front + 128*(group == "zombies")), im)
                if front:
                    direction = "down" if group == "zombies" else "up"
                    save(im,out/"fx"/"facing"/f"{name}_{direction}.png")
                elif file not in files:
                    files.add(file)
                    sid = 900000+len(files)
                    save(im,out/"anim-parts"/f"{sid}.png")
                    index[str(sid)] = dict(name=name,file=f"{sid}.png",width=128,height=128,
                                           pivot=[.5,.5],rect=[0,0,128,128])
                    (out/"anim-rigs"/f"{file}.json").write_text(json.dumps(rig(name,sid,group)))
                if not front:
                    save(im,out/"cards"/f"{name}.png")
    (out/"anim-parts"/"index.json").write_text(json.dumps(index))
    for key, info in json.loads((MANIFEST/"scenes.json").read_text())["scenes"].items():
        save(scene(key,info),out/"backgrounds"/"client"/"scenes"/f"{key}.webp")
        save(scene(key,info,True),out/"vertical"/f"{key}.webp")
    for path in (MANIFEST.parents[1]/"assets"/"fx").glob("*/*"):
        group = path.parent.name
        if group == "facing":
            name, direction = path.stem.rsplit("_",1)
            category = "plants" if direction == "up" else "zombies"
            if name not in groups[category]:
                save(sprite(category,name,True),out/"fx"/group/path.name)
        elif path.suffix in (".webp",".png"):
            save(effect(group,path.stem),out/"fx"/group/path.name)
    preview.save(out/"preview.png")
    print(len(seen), "unique sprites",len(files),"rigs")


if __name__ == "__main__":
    main()
