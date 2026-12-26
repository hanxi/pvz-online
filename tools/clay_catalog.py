"""Build theme metadata from gameplay IDs. Never copy another theme's textures."""
import json
import os
import subprocess
from pathlib import Path

MANIFEST = Path(__file__).resolve().parent / "manifest"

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



def prepare(out):
    groups = json.loads((MANIFEST / "rig_entities.full.json").read_text())
    units = playable()
    for name, group in sorted(units.items()):
        other = "plants" if group == "zombies" else "zombies"
        groups[group].setdefault(name, groups[other].pop(name, name))
    for folder in ("cards", "anim-parts", "anim-rigs", "backgrounds/client/scenes",
                   "fx/facing", "fx/mower", "fx/shovel", "fx/glove"):
        (out / folder).mkdir(parents=True, exist_ok=True)
    for path in (MANIFEST.parents[1]/"assets/fx").glob("*/*"):
        if path.parent.name in ("particles", "projectiles", "sun") and path.suffix in (".webp", ".png"):
            dest = out / "fx" / path.parent.name / path.name
            dest.parent.mkdir(exist_ok=True)
            dest.touch()
    index, files = {}, set()
    for group, names in groups.items():
        for name, file in names.items():
            if file in files:
                continue
            files.add(file)
            sid = 900000 + len(files)
            index[str(sid)] = dict(name=name, file=f"{sid}.png", width=128, height=128,
                                   pivot=[.5,.5], rect=[0,0,128,128])
            (out/"anim-rigs"/f"{file}.json").write_text(json.dumps(rig(name,sid,group)))
    (out/"anim-parts/index.json").write_text(json.dumps(index))
    (out/"manifest.json").write_text(json.dumps(groups, indent=2))
    (out/"playable.json").write_text(json.dumps(sorted(units), indent=2))
    return groups


def render(*args):
    import shutil
    subprocess.run([shutil.which("magick") or "convert", *map(str, args)], check=True)


def joints(source, out):
    folder = out/"fx/joint"
    folder.mkdir(exist_ok=True)
    for sheet, names, xs, ys in (
        ("joints", "face front coat jacket far near shoe boot pea peaBack sun sunBack left right stem cone",
         (0,326,618,948,1261), (0,312,618,927,1247)),
        ("gear-joints", "gatling gatlingBack ice iceBack double doubleBack bucket flag football helmet armor door glove cleat foot news",
         (0,314,627,942,1254), (0,304,623,940,1254)),
        ("travel", "cracker crackerUp clover cloverUp speedboat speedboatUp saucer saucerUp general generalUp marshal marshalUp king kingUp doctor doctorUp",
         (0,314,627,949,1254), (0,301,610,930,1254)),
        ("exotics-front", "appleUp burgerUp bambooUp spruceUp springUp ghostUp portalUp lotusUp horseUp elephantUp penguinUp monsterUp trainUp chickenUp sandUp robotUp",
         (0,314,627,940,1254), (0,314,627,940,1254)),
        ("exotics", "apple burger bamboo spruce spring ghost portal lotus horse elephant penguin monster train chicken sand robot",
         (0,314,627,940,1254), (0,314,627,940,1254)),
    ):
        for i, name in enumerate(names.split()):
            y, x = divmod(i, 4)
            box = f"{xs[x+1]-xs[x]}x{ys[y+1]-ys[y]}+{xs[x]}+{ys[y]}"
            render(source/f"{sheet}.png", "-crop", box, "+repage", "-channel", "A",
                   "-level", "18%,98%", "+channel", "-trim", "+repage", "-resize", "112x112",
                   folder/f"{name}.png")


# 按融合体的组成选择主造型和附属部件，长名称优先匹配。
PLANTS = {
    "threepeater": "ThreePeater", "gatling": "GatlingPea", "minigun": "GatlingPea",
    "shooter": "PeaShooter", "repeater": "DoubleShooter", "doubleshooter": "DoubleShooter",
    "peashooter": "PeaShooter", "pea": "PeaShooter", "umbrella": "Umbrellaleaf",
    "blover": "Blover", "cabbage": "Cabbagepult", "caltrop": "Caltrop",
    "spike": "SpikeRock", "nut": "WallNut", "cactus": "Cactus",
    "pumpkin": "Pumpkin", "cherry": "CherryBomb", "chomper": "Chomper",
    "fume": "FumeShroom", "garlic": "Garlic", "hypno": "HypnoShroom",
    "jalapeno": "Jalapeno", "jala": "Jalapeno", "mine": "PotatoMine",
    "pot": "Pot", "puff": "SmallPuff", "scared": "ScaredyShroom",
    "squash": "Squash", "torch": "TorchWood", "corn": "Cornpult",
    "melon": "Melonpult", "doom": "DoomShroom", "kelp": "Tanglekelp",
    "plantern": "Plantern", "lantern": "Plantern", "sea": "SeaShroom",
    "shroom": "SunShroom", "star": "StarFruit", "sunflower": "SunFlower",
    "sun": "SunFlower", "gloom": "GloomShroom", "magnet": "Magnetshroom",
    "ice": "IceShroom", "snow": "SnowPea", "cannon": "CobCannon",
    "cattail": "CattailPlant", "iron": "IronNut", "helmet": "HelmetGatling",
    "split": "SplitPea", "bamboo": "bamboo", "spruce": "spruce",
    "apple": "apple", "hamburger": "burger", "spring": "spring",
    "imitater": "ghost", "portal": "portal", "protal": "portal",
    "lotus": "lotus", "coffee": "coffee", "bean": "coffee",
    "fire": "EndoFlame", "furnace": "PineFurnace", "potato": "PotatoMine",
    "onion": "ElectricOnion", "sniper": "IronPea", "mushroom": "FumeShroom",
    "tallnut": "TallNut", "bomb": "CherryBomb", "blower": "Blover",
    "pepper": "Jalapeno",
}
ZOMBIES = {
    "football": "FootballZombie", "footbal": "FootballZombie", "flag": "FlagZombie",
    "gargantuar": "Gargantuar", "imp": "ImpZombie", "dolphin": "Dolphinrider",
    "paper": "PaperZombie", "drown": "DrownZombie", "bungi": "BungiZombie",
    "balloon": "BalloonZombie", "cone": "ConeZombie", "bucket": "BucketZombie",
    "door": "DoorZombie", "jackson": "JacksonZombie", "driver": "DriverZombie",
    "polevault": "PolevaulterZombie", "pol": "PolevaulterZombie", "ladder": "LadderZombie",
    "machine": "MachineNutZombie", "train": "train", "chicken": "chicken",
    "horse": "horse", "elephant": "elephant", "penguin": "penguin",
    "snowmonster": "monster", "sandmonster": "sand", "monster": "monster",
    "levatation": "robot", "boss": "robot", "jackbox": "JackboxZombie",
    "kirov": "KirovZombie", "robot": "robot", "shooter": "PeaShooterZombie",
    "gatling": "GatlingPea", "pea": "IronPeaZombie",
}
SPECIAL = {
    "HorseBoss": ["marshal"], "FootballBoss": ["general"], "SnowBoss": ["monster"],
    "DrownBoss": ["king"], "JacksonDriverBoss": ["JacksonDriver"],
    "UltimateFootballDrownBoss": ["king"],
    "ZombieBoss": ["doctor"], "ZombieBoss2": ["doctor","StarFruit"], "BoatImp": ["speedboat"],
    "LevatationZombie": ["saucer"], "SuperLevatation": ["saucer","shots_star"],
    "MachineLevatation": ["saucer","equipment_machine"],
    "BlackFootball_a": ["general"], "BlackFootball_b": ["general","flag"],
    "BlackFootball_c": ["general","helmet"], "BlackFootball_c2": ["general","gatling"],
    "BlackFlagFootball": ["general","flag"], "BlackHorse": ["marshal"],
    "UltimateHorse2": ["marshal"], "SuperHorse": ["marshal","gatling"],
    "DrownGargantuar": ["Gargantuar","equipment_trident"], "UltiWaterGargantuar": ["king","IronNut"],
    "IronPeaDoorZombie": ["IronPeaZombie","door"], "IronConeZombie": ["ConeZombie","bucket"],
    "Jackbox_a": ["PogoZombie","equipment_jackbox"], "Jackbox_b": ["SuperPogoZombie","equipment_jackbox"],
    "Jackbox_c": ["SuperPogoZombie","JackboxZombie"], "IceZombie": ["NormalZombie","hits_crystal"],
    "IronBalloonZombie2": ["IronBalloonZombie","IronPea"], "GoldZombie": ["DollGold"],
    "SilverZombie": ["DollSilver"], "SnowGunZombie": ["monster","ice"],
    "SnowShieldZombie": ["monster","door"], "SnowMonsterRider": ["monster","ImpZombie"],
    "GatlingPeaZombie": ["PeaShooterZombie","gatling"], "GatlingBlackFootball": ["general","gatling"],
    "GatlingFootballZombie": ["FootballZombie","gatling"], "BlackTrain": ["train","gatling"],
    "ZombieLoonNut": ["MachineNutZombie"], "RedZombieLoonNut": ["MachineNutZombie","FireNut"],
    "ElephantZombie_b": ["elephant","general"], "ElephantZombie_c": ["elephant","gatling"],
    "SnowZombie": ["monster"], "Firecracker": ["cracker"],
    "BigCoinShroom": ["BigSunShroom","gold_coin_1"], "CoinShroom": ["SunShroom","gold_coin_1"],
    "HypnoJalapenoPickaxeZombie": ["MinerZombie","HypnoShroom","Jalapeno"],
    "BambooDragon": ["bamboo","EndoFlame"], "ShulkBamboo": ["bamboo","IronNut"],
    "LegionZombie": ["BucketZombie","flag"], "NewYearZombie": ["NormalZombie","Present"],
    "PickaxeZombie": ["MinerZombie"], "StoneDancer": ["JacksonZombie"],
    "ZombieEndoFlame": ["NormalZombie","EndoFlame"], "RandomZombie": ["PresentZombie"],
    "UltimateFly": ["Blover","StarFruit"], "WaterBallista": ["CobCannon","LilyPad"],
    "SnowPeaShooter": ["SnowPea"], "ExtraPot": ["Pot"], "CacstusStar": ["Cactus","StarFruit"],
    "CoffeeBean": ["coffee"], "AllPeater": ["ThreePeater","GatlingPea"],
    "plant-0222": ["cracker"], "plant-1426": ["clover"],
    "SqusahPumpkin": ["Squash","Pumpkin"], "Squalour": ["Squash","CattailPlant"],
    "BucketPlant": ["equipment_bucket"], "HelmetPlant": ["equipment_helmet"],
    "TreasureMine": ["PotatoMine","gold_coin_1"], "Tower_peasunflower": ["PeaSunflower"],
}


def components(name, zombie):
    import re
    if name in SPECIAL:
        return SPECIAL[name]
    table = {**PLANTS, **ZOMBIES} if zombie else PLANTS
    key = name.lower().removeprefix("tower_")
    parts = [table[token] for token in re.findall("|".join(sorted(table, key=len, reverse=True)), key)]
    if zombie and not any(p in ZOMBIES.values() for p in parts):
        parts.insert(0, "NormalZombie")
    if not parts:
        raise ValueError(f"missing clay recipe: {name}")
    if key.startswith(("three","double","twin")) and len(parts) == 1:
        parts *= 3 if key.startswith("three") else 2
    return parts


def branches(out, file, sid, layers, palette):
    # 根节点沿用整株的逻辑尺寸。每个组合枝条单独入图集，绕挂点转动。
    path = out/f"anim-rigs/{file}.json"
    data = json.loads(path.read_text())
    body = data["parts"][1]
    additions = {}
    for i, (src, x, y, size) in enumerate(layers):
        part = sid if i == 0 else 920000 + (sid-900000)*3+i
        args = [src, "-resize", f"{size}x{size}", "-gravity", "south", "-background", "none",
                "-extent", f"{size}x{size}", *palette]
        if i == 0:
            args.extend(["-gravity","northwest","-extent",f"128x128-{x}-{y}"])
        else:
            name = f"branch{i}"
            bone = f"root/body/{name}"
            data["parts"].append(dict(body, name=name, path=bone, sprite=name, spriteId=part,
                                      position=[(x+size/2-64)/100,(64-y-size/2)/100], order=i))
            additions[str(part)] = dict(name=name,file=f"{part}.png",width=size,height=size,
                                         pivot=[.5,.5],rect=[0,0,size,size])
            for state, clip in data["clips"].items():
                amplitude = 4 if state=="idle" else 10
                keys = [dict(t=clip["length"]*j/8, v=[0,0,amplitude*v*(-1)**i])
                        for j,v in enumerate((0,.707,1,.707,0,-.707,-1,-.707,0))]
                clip.setdefault("euler",[]).append(dict(path=bone, keys=keys))
        render(*args,out/f"anim-parts/{part}.png")
    path.write_text(json.dumps(data))
    return additions


def complete(out, groups):
    from concurrent.futures import ThreadPoolExecutor
    import hashlib
    fx = out/"fx"
    special = fx/"joint"
    cards = out/"cards"
    recipes = {}
    for group in ("plants","zombies"):
        for name, file in groups[group].items():
            if not (cards/f"{name}.png").exists():
                recipes[name] = components(name, group == "zombies")

    index_file = out/"anim-parts/index.json"
    index = json.loads(index_file.read_text())

    def draw(name):
        zombie = name in groups["zombies"]
        parts = recipes[name]
        file = groups["zombies" if zombie else "plants"][name]
        sid = json.loads((out/f"anim-rigs/{file}.json").read_text())["parts"][1]["spriteId"]
        direction = "down" if zombie else "up"
        additions = {}
        for front in (False, True):
            layers = []
            dest = fx/f"facing/{name}_{direction}.png" if front else cards/f"{name}.png"
            args = ["-size","128x128","xc:none"]
            sizes = {1: [(0,0,128)], 2: [(0,10,117),(59,0,68)], 3: [(34,0,60),(0,47,76),(53,47,76)]}
            for part, (x,y,size) in zip(parts, sizes[min(3,len(parts))]):
                path = special/f"{part}.png"
                if front and part in ("gatling","ice"):
                    path = special/f"{part}Back.png"
                if front and (special/f"{part}Up.png").exists():
                    path = special/f"{part}Up.png"
                if not path.exists():
                    if part.startswith(("equipment_", "shots_", "hits_")):
                        path = fx/f"clay/{part}.png"
                    elif part in ("coffee","gold_coin_1"):
                        path = fx/("clay/coffee_1.png" if part=="coffee" else "clay/gold_coin_1.png")
                    else:
                        face = "down" if part in groups["zombies"] else "up"
                        path = fx/f"facing/{part}_{face}.png" if front else cards/f"{part}.png"
                if not path.is_file() or part in recipes:
                    raise ValueError(f"{name}: unavailable source {part}")
                layers.append((path,x,y,size))
                args.extend(["(",path,"-resize",f"{size}x{size}","-gravity","south","-background","none",
                             "-extent",f"{size}x{size}",")","-gravity","northwest","-geometry",f"+{x}+{y}","-composite"])
            # 级别用材质明暗与元素色区分，两种朝向共用色板。
            key = name.lower()
            colors = dict(gold="#ffc524", silver="#d0e5ff", iron="#8995a0", black="#271831", white="#fffdeb",
                          obsidian="#463657", red="#ef4226", blue="#427aff", green="#59c43c", yellow="#ffda46",
                          snow="#94e8ff", ice="#9feaff", fire="#ff6524", doom="#7726af", super="#ffad42",
                          ultimate="#ffc344", pink="#ff8ccc", emerald="#28db9a", magic="#977aff")
            color = next((c for word,c in colors.items() if word in key), None)
            start = len(args)
            if color:
                args.extend(["-channel","RGB","-fill",color,"-colorize","25%","+channel"])
            seed = hashlib.sha256(name.encode()).digest()
            args.extend(["-modulate",f"{96+seed[0]%10},{96+seed[1]%16},{97+seed[2]%7}"])
            render(*args,dest)
            if not front and len(layers)>1 and index[str(sid)]["name"]==name:
                additions = branches(out,file,sid,layers,args[start:])
        return sid, additions

    with ThreadPoolExecutor(max_workers=4) as pool:
        for name, (sid, additions) in zip(recipes, pool.map(draw, recipes)):
            index.update(additions)
            target = out/f"anim-parts/{sid}.png"
            if not target.exists():
                target.write_bytes((cards/f"{name}.png").read_bytes())
    index_file.write_text(json.dumps(index))
    # 合成素材已经进入卡面与骨架，无需额外塞入战斗公共包。
    for part in special.glob("*.png"):
        if part.name.endswith("Up.png"):
            (special/(part.stem[:-2]+".png")).unlink()
            part.unlink()
    (out/"recipes.json").write_text(json.dumps(recipes, indent=2))
    print("clay composite variants:", len(recipes))
    for folder in ("particles","projectiles","sun"):
        for target in (fx/folder).iterdir():
            if target.stat().st_size:
                continue
            key = target.stem.lower()
            choices = {"star":"shots_star","fire":"shots_firepea","iron":"shots_iron","cherry":"shots_cherry",
                       "cactus":"shots_cactus","corn":"shots_kernel","melon":"hits_pulp","ice":"hits_crystal",
                       "spore":"shots_spore","splat":"hits_drop","butter":"shots_butter","leaf":"hits_leaf",
                       "puff":"shots_spore","sun":"gold_coin_1","spark":"hits_spark"}
            item = next((v for k,v in choices.items() if k in key), "hits_explode3" if folder=="particles" else "shots_spore")
            render(fx/f"clay/{item}.png",target)


def terrain(source, out, scenes):
    directory = out/"backgrounds/client/scenes"
    for name, scene in scenes.items():
        path = directory/f"{name}.webp"
        if path.exists():
            continue
        roof = scene["geometry"] == "roof"
        pool = scene["geometry"] == "pool"
        art = scene.get("art", {})
        grid = scene["grid"]
        left = art.get("x", 223)
        top = art.get("y", 121.9 if pool else 86.3)
        cw = art.get("cw", grid["cw"]/1.8)
        ch = art.get("ch", (660-top)/scene["rows"] if pool else grid["ch"]/1.8)
        height = max(660, round(top + scene["rows"]*ch))
        args = []
        if roof or "Beach" in name:
            x, y = (0,627) if roof else (627 if name == "LavaBeach" else 0,0)
            args.extend([source/"terrain.png","-crop",f"617x617+{x+5}+{y+5}","+repage"])
        else:
            args.append(source/("night.png" if scene["nightTint"] else "orchard.png"))
        args.extend(["-resize",f"1280x{height}!"])
        water = {(p["row"],p["col"]) for p in scene.get("waterCells",[])}
        if water or scene["waterRows"]:
            args.extend(["(",source/"terrain.png","-crop","617x617+632+632","+repage",
                         "-resize",f"{round(cw)}x{round(ch)}!","-write","mpr:water","+delete",")"])
        for row in range(scene["rows"]):
            for col in range(10):
                x = round(left + col*cw)
                rise = -scene["slope"] * max(0,scene.get("slopeColumns",0)-col-.5)
                y = round(top + row*ch + rise*ch/grid["ch"])
                if row+1 in scene["waterRows"] or (row+1,col+1) in water:
                    args.extend(["mpr:water","-geometry",f"+{x}+{y}","-composite"])
                args.extend(["-stroke","#30261e66","-fill","#fffae21f" if (row+col)%2 else "#20170718",
                             "-draw",f"roundrectangle {x},{y} {x+round(cw)-1},{y+round(ch)-1} 5,5"])
        if "night" in name.lower() and roof:
            args.extend(["-fill","#0c154e","-colorize","50%"])
        if name.endswith("dusk"):
            args.extend(["-fill","#bd4838","-colorize","27%"])
        render(*args,"-quality","94",path)


def publish(out, root):
    import shutil
    # 只替换此管线的生成目录；构建失败时保留上次可用的素材。
    dest = root/"build/clay"
    if dest.exists():
        if not (dest/"manifest.json").is_file() or dest.is_symlink():
            raise ValueError(f"unexpected output directory: {dest}")
        shutil.move(dest, out.parent/"previous")
    try:
        shutil.move(out, dest)
    except Exception:
        if (out.parent/"previous").exists():
            shutil.move(out.parent/"previous", dest)
        raise


def attach(out):
    import shutil
    # 方向图自动切层使用 0–2 层；7 是独立制作的头部层，和该实体一起分包。
    heads = {"PeaShooter":"peaBack", "DoubleShooter":"doubleBack", "SnowPea":"iceBack",
             "SnowPeaShooter":"iceBack", "GatlingPea":"gatlingBack", "SunFlower":"sunBack",
             "TwinFlower":"sunBack", "ThreePeater":"peaBack", "PeaSunflower":"sunBack"}
    joints = out/"fx/joint"
    for name in ("NormalZombie","BucketZombie","ConeZombie","DoorZombie","FlagZombie","PaperZombie","FootballZombie"):
        heads[name] = "helmet" if name=="FootballZombie" else "front"
    for name, part in heads.items():
        direction = "down" if name.endswith("Zombie") else "up"
        shutil.copyfile(joints/f"{part}.png",out/f"fx/facing/{name}_{direction}_l7.png")
    # 后坐时只换头部高光，不替换茎和根。两种连射的出弹时刻仍由战斗事件控制。
    for actor, part, frame in (("DoubleShooter","double",2),("GatlingPea","gatling",3)):
        for view in ("side","facing"):
            head = part + ("Back" if view=="facing" else "")
            render(joints/f"{head}.png", "-modulate", "110,108,100", "-resize", "160x160",
                   "-gravity", "center", "-background", "none", "-extent", "160x160", out/f"fx/clay/{view}_{actor}_{frame}.png")


def articulate(out, groups):
    """Reuse the facing seam detector for side-view necks, stems and hips."""
    import facing_layers
    import tempfile
    root = out/"anim-parts"
    index_file = root/"index.json"
    index = json.loads(index_file.read_text())
    count = 0
    with tempfile.TemporaryDirectory(prefix="bones-") as tmp:
        work = Path(tmp)
        for file in sorted((out/"anim-rigs").glob("*.json")):
            data = json.loads(file.read_text())
            name, parts = data["entity"], data["parts"]
            if len(parts) != 2 or name in ("LilyPad", "Pot", "ExtraPot"):
                continue
            base = parts[1]
            sid = base["spriteId"]
            plant = name in groups["plants"]
            path = work/("source_up.png" if plant else "source_down.png")
            path.write_bytes((root/f"{sid}.png").read_bytes())
            entry = facing_layers.build_one(path, {})
            layers = entry["layers"]
            if not layers:
                continue
            facing_layers.write_layers("side", entry, work)
            # 保留整株的归一化范围。根骨使用原始画布，子图只存可见区域。
            render(work/"side_l0.png", "-background", "none", "-gravity", "northwest",
                   "-extent", f"128x128-{layers[0]['x']}-{layers[0]['y']}", root/f"{sid}.png")
            parent, px, py = base["path"], 64, 64
            for i, layer in enumerate(layers[1:], 1):
                part = 930000 + (sid - 900000)*4 + i
                w, h = layer["arr_w"], layer["arr_h"]
                (root/f"{part}.png").write_bytes((work/f"side_l{i}.png").read_bytes())
                role = layer["role"]
                index[str(part)] = dict(name=role,file=f"{part}.png",width=w,height=h,
                                        pivot=[.5,.5],rect=[0,0,w,h])
                joint = parent + f"/joint{i}"
                x, y = layer["px"], layer["py"]
                parts.append(dict(base, name=f"joint{i}", path=joint, sprite=None, spriteId=0,
                                  position=[(x-px)/100, (py-y)/100]))
                parts.append(dict(base, name=role, path=joint+"/"+role, sprite=role, spriteId=part,
                                  order=i, position=[(layer["x"]+w/2-x)/100, (y-layer["y"]-h/2)/100]))
                for state, clip in data["clips"].items():
                    amount = (2 if state.startswith("idle") else 4) * (1 if plant else -1)
                    values = (0,.7,1,.7,0,-.7,-1,-.7,0) if i==1 else (0,.3,.8,1,.5,-.3,-.8,-.6,0)
                    keys = [dict(t=clip["length"]*j/8, v=[0,0,amount*v]) for j,v in enumerate(values)]
                    clip.setdefault("euler",[]).append(dict(path=joint, keys=keys))
                parent, px, py = joint, x, y
            file.write_text(json.dumps(data))
            count += 1
    print("articulated side silhouettes:", count)
    index_file.write_text(json.dumps(index))
