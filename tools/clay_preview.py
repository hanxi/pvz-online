"""Stage a complete clay theme without overlaying a previous build."""
import json
import shutil
import subprocess
import clay_mowers
import clay_catalog
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
source = root / "assets/art"
stage = tempfile.TemporaryDirectory(prefix="clay-")
out = Path(stage.name) / "theme"
manifest = clay_catalog.prepare(out)
convert = shutil.which("magick") or "convert"
clay_mowers.build(source / "items", out, convert)

# 两个方向的工具栏和指针共用图集键，等大留边以保持原有点击位置。
for col, tool in enumerate(("glove", "shovel")):
    dest = out / "fx" / tool / f"{tool}.png"
    subprocess.run([convert, str(source / "items/tools.png"), "-crop", f"887x887+{887*col}+0",
                    "+repage", "-channel", "A", "-level", "10%,100%", "+channel",
                    "-trim", "+repage", "-resize", "90x90", "-gravity", "center",
                    "-background", "none", "-extent", "96x96", str(dest)], check=True)

# 各条图按角色轮廓分别取分界，避免裁掉铁桶僵尸的手指或旗帜。
sheets = [
    ("", ("PeaShooter", "WallNut", "NormalZombie", "BucketZombie"),
     (0, 560, 1100, 1620, 2172), (0, 550, 1070, 1490, 2172)),
    ("-2", ("SunFlower", "CherryBomb", "ConeZombie", "FlagZombie"),
     (0, 542, 1140, 1600, 2172), (0, 537, 1056, 1607, 2172)),
    ("-3", ("SnowPea", "DoubleShooter", "Chomper", "PotatoMine"),
     (0, 563, 1080, 1634, 2172), (0, 540, 1060, 1610, 2172)),
    ("-4", ("PolevaulterZombie", "PaperZombie", "DoorZombie", "FootballZombie"),
     (0, 592, 1100, 1627, 2172), (0, 530, 1070, 1590, 2172)),
]


def stage_actor(name, col, suffix, side_bounds, facing_bounds):
    group, direction = ("plants", "up") if name in manifest["plants"] else ("zombies", "down")
    rig = json.loads((out / "anim-rigs" / (manifest[group][name] + ".json")).read_text())
    sid = rig["parts"][1]["spriteId"]
    side = out / "anim-parts" / f"{sid}.png"
    facing = out / "fx/facing" / f"{name}_{direction}.png"
    for row, dest in enumerate((side, facing)):
        bounds = facing_bounds if row else side_bounds
        x, right = bounds[col:col+2]
        sheet = source / "characters" / (("facing" if row else "side") + suffix + ".png")
        size = 192 if row else 128
        limit = int(size * (.84 if not row and group == "zombies" else .92))
        subprocess.run([convert, str(sheet), "-crop", f"{right-x}x724+{x}+0",
                        "+repage", "-fuzz", "6%", "-trim", "+repage", "-resize", f"{limit}x{limit}",
                        "-background", "none", "-gravity", "south", "-extent", f"{size}x{size}",
                        "(", "-size", f"{size}x{size}", "xc:none", "-fill", "#2c220869",
                        "-draw", f"ellipse {size//2},{size-7} {limit//3},6 0,360", "-blur", "0x3", ")",
                        "+swap", "-compose", "over", "-composite", str(dest)], check=True)
    # 同一骨架可能由不同关卡 ID 引用。卡面与方向图按 ID 加载。
    for alias, file in manifest[group].items():
        if file == manifest[group][name]:
            shutil.copyfile(side, out / "cards" / f"{alias}.png")
            if alias != name:
                shutil.copyfile(facing, out / "fx/facing" / f"{alias}_{direction}.png")



for suffix, names, side_bounds, facing_bounds in sheets:
    for col, name in enumerate(names):
        stage_actor(name, col, suffix, side_bounds, facing_bounds)

# 夜间草坪的首行和格高与白天不同，分别按场景标定。
scenes = json.loads((root / "tools/manifest/scenes.json").read_text())["scenes"]
for key, image, edge, light, dark in (
        ("Day", "orchard", "#35450940", "#ffffcc12", "#273e0410"),
        ("Night", "night", "#03234158", "#a1fff523", "#09244122")):
    scene = scenes[key]
    a = scene["art"]
    cmd = [convert, str(source / "scenes" / (image + ".png")), "-resize", "1200x620!", "-roll", "+62+0"]
    for row in range(scene["rows"]):
        for col in range(10):
            x, y = a["x"] + col*a["cw"], a["y"] + row*a["ch"]
            cmd.extend(["-stroke", edge, "-fill", light if (row+col)%2 else dark,
                        "-draw", f"roundrectangle {x},{y} {x+a['cw']-1},{y+a['ch']-1} 6,6"])
    subprocess.run(cmd + ["-quality", "96", str(out / f"backgrounds/client/scenes/{key}.webp")], check=True)
# 横版每列按中心脚点落瓦，竖版按同一偏移逐列转置并拉平。
scene = scenes["Roof"]
a = scene["art"]
cmd = [convert, str(source / "scenes/roof.png"), "-resize", "1280x660!"]
for col in range(10):
    x = a["x"] + col * a["cw"]
    slope = -scene["slope"] * max(0, scene["slopeColumns"] - col - .5)
    top = a["y"] + slope * a["ch"] / scene["grid"]["ch"]
    for row in range(scene["rows"]):
        y = round(top + row * a["ch"])
        right, bottom = x + a["cw"] - 1, y + a["ch"] - 1
        fill = "#ffefbc32" if (col + row) % 2 else "#762e1a26"
        cmd.extend(["-stroke", "#5721118c", "-fill", fill,
                    "-draw", f"roundrectangle {x},{y} {right},{bottom} 7,7",
                    "-stroke", "#ffe2a674", "-draw", f"line {x+7},{y+2} {right-7},{y+2}"])
subprocess.run(cmd + ["-quality", "96", str(out / "backgrounds/client/scenes/Roof.webp")], check=True)

# 泳池两种朝向都从相同的水陆分界投影。与 battle.lua 的 pool 锚点一致。
for key, lawn, offset in (("Pool", "orchard", 0), ("NightPool", "night", 627)):
    scene = scenes[key]
    top, left = 121.9, 223
    cw, ch = scene["grid"]["cw"] / 1.8, (660 - top) / scene["rows"]
    y0 = round(top + (min(scene["waterRows"]) - 1) * ch)
    y1 = round(top + max(scene["waterRows"]) * ch)
    cmd = [convert, str(source / "scenes" / (lawn + ".png")), "-resize", "1280x660!", "-roll", "+40+0",
           "(", str(source / "scenes/water.png"), "-crop", f"1254x620+0+{offset+3}", "+repage",
           "-resize", f"1090x{y1-y0}!", ")", "-geometry", f"+190+{y0}", "-composite"]
    for row in range(scene["rows"]):
        for col in range(10):
            x, y = left + col*cw, top + row*ch
            cmd += ["-stroke", "#17384342", "-fill", "#ffffdd1c" if (row+col)%2 else "#12344b19",
                    "-draw", f"roundrectangle {x},{y} {x+cw-1},{y+ch-1} 5,5"]
    for y in (y0-4, y1):
        cmd += ["-stroke", "#2c5046", "-fill", "#96ab69" if offset == 0 else "#436886",
                "-draw", f"rectangle 190,{y} 1279,{y+3}"]
    subprocess.run(cmd + ["-quality", "96", str(out / f"backgrounds/client/scenes/{key}.webp")], check=True)

shutil.copyfile(source / "characters/facing_layers.json", out / "facing_layers.json")

# 动作帧和待机共用脚底锚点。倒地、埋雷和爆炸保留各自的宽高比。
action_dir = out / "fx" / "clay"
action_dir.mkdir(exist_ok=True)
plants = sheets[0][1][:2] + sheets[1][1][:2] + sheets[2][1]
zombies = sheets[0][1][2:] + sheets[1][1][2:] + sheets[3][1]
for view in ("side", "facing"):
    for kind, names in (("p", plants), ("z", zombies)):
        for row, name in enumerate(names):
            front = view == "facing" and kind == "z"
            suffix = "2" if front and row >= 4 else ""
            sheet = source / "actions" / f"{view}-{kind}{suffix}.png"
            width = 1254 if front else 887
            y = row % 4 if front else row
            for col in range(4):
                x0, x1, y0, y1 = [round(i * width / 4) for i in (col, col+1, y, y+1)]
                if front and row >= 4:
                    x0, x1 = (0, 303, 610, 900, width)[col:col+2]
                if front and row < 4:
                    x0, x1 = (0, 307, 609, 928, width)[col:col+2]
                cmd = [convert, str(sheet), "-crop", f"{x1-x0}x{y1-y0}+{x0}+{y0}", "+repage"]
                if view == "side" and kind == "p":
                    cmd += ["-channel", "A", "-level", "73%,92%", "+channel"]
                cmd += ["-channel", "A", "-level", "15%,100%", "+channel",
                        "-trim", "+repage"]
                limit = 133 if kind == "z" and view == "side" else 146
                if name == "PotatoMine" and col < 3:
                    limit = 142
                dest = action_dir / f"{view}_{name}_{col+1}.png"
                subprocess.run(cmd + ["-resize", f"{limit}x{limit}", "-background", "none",
                                      "-gravity", "south", "-extent", "160x160", str(dest)], check=True)

# 失去防具后仍要有对应的啃咬姿势；西装僵尸共用一套。
for row, name in enumerate(("NormalZombie", "PolevaulterZombie", "PaperZombie", "FootballZombie")):
    for col, key in enumerate(("side_bite", "facing_bite", "facing_bare", "side_hurt")):
        x, y = round(col * 313.5), round(row * 313.5)
        dest = action_dir / f"{key}_{name}.png"
        limit = 133 if key.startswith("side") else 146
        subprocess.run([convert, str(source / "actions/unarmed.png"), "-crop", f"313x{296 if row == 0 else 313}+{x}+{y}",
                        "+repage", "-channel", "A", "-level", "45%,85%", "+channel",
                        "-trim", "+repage", "-resize", f"{limit}x{limit}", "-background", "none",
                        "-gravity", "south", "-extent", "160x160", str(dest)], check=True)

# 修正原条图中带弹丸的后坐帧、朝向和多余道具。
special = [
    ("side_PeaShooter_3", "side_SnowPea_3", "side_DoubleShooter_3", "facing_Chomper_2"),
    ("facing_ConeZombie_2", None, None, None),
    ("facing_FootballZombie_3", "facing_bite_FootballZombie", None, "facing_FootballZombie_4"),
    tuple("facing_hurt_" + k for k in ("NormalZombie", "PolevaulterZombie", "PaperZombie", "FootballZombie")),
]
for row, keys in enumerate(special):
    for col, key in enumerate(keys):
        if key:
            x, y = round(col * 313.5), round(row * 313.5)
            subprocess.run([convert, str(source / "actions/special.png"), "-crop", f"313x{296 if row == 0 else 313}+{x}+{y}",
                            "+repage", "-channel", "A", "-level", "45%,85%", "+channel",
                            "-trim", "+repage", "-resize", "146x146", "-background", "none",
                            "-gravity", "south", "-extent", "160x160", str(action_dir / (key + ".png"))],
                           check=True)

# 冒险前四关的融合产物。首格同时作为骨架、方向图、卡面的待机姿势。
fusions = ("TwinFlower", "PeaSunflower", "SplitPea", "GatlingPea", "SunNut", "PeaNut", "CherryNut")


def adventure_cell(view, row, col, dest, size=160, gravity="south", series="adventure"):
    if series in ("giants", "pick", "reinforcements", "box"):
        sheet = source / "actions" / f"{series}.png"
        row = row * 2 + int(view == "facing")
    elif series == "nocturnal":
        sheet = source / "actions/nocturnal.png"
        if view != "fx":
            row = row * 2 + int(view == "facing")
    else:
        sheet = source / "actions" / f"{series}-{view}.png"
    x, y = round(col * 887 / 4), round(row * 887 / 4)
    w, h = round((col+1) * 887 / 4)-x, round((row+1) * 887 / 4)-y
    limit = round(size * (.84 if series in ("lawn", "moon", "divers", "fog", "siege", "giants", "reinforcements") and view == "side" else .92))
    # 各排的水花、杆尖和火焰伸出等分线，按透明间隙切图。
    boundaries = {
        "box": (0, 222, 444, 665, 887, 1107, 1330, 1552, 1774),
        "reinforcements": (0, 222, 451, 665, 887, 1108, 1330, 1548, 1774),
        "pick": (0, 314, 627, 940, 1254),
        "metal": (0, 222, 444, 665, 887, 1109, 1330, 1547 if view == "side" else 1552, 1774),
        "lily": (0, 222, 444, 659, 887, 1109, 1330, 1543, 1774) if view == "side"
                else (0, 222, 444, 665, 887, 1109, 1330, 1552, 1774),
        "torch": (0, 222, 444, 665, 883, 1107, 1325, 1551, 1774),
        "gear": (0, 222, 439, 665, 887, 1109, 1330, 1539 if view == "side" else 1550, 1774),
        "finale": (0, 222, 438, 665, 887, 1109, 1329, 1544, 1774),
        "giants": (0, 256, 512, 768, 1024, 1274, 1536),
        "roof": (0, 222, 444, 665, 887, 1103, 1330, 1545, 1774),
        "siege": (0, 222, 442, 665, 887, 1108, 1326, 1552, 1774),
        "pool": (0, 196, 440, 664, 882, 1105, 1270, 1550, 1774),
        "mist": (0, 210, 432, 660, 885, 1108, 1310, 1545, 1774),
        "lesson": (0, 222, 444, 658, 879, 1098, 1308, 1550, 1774),
        "divers": (0, 222, 440, 665, 887, 1080 if view == "side" else 1109, 1330, 1552, 1774),
    }
    if series in boundaries:
        y, end = boundaries[series][row:row+2]
        h = end - y
    # 勺柄、火光与梯子跨越等宽分栏，按每排实际留白切开。
    cuts = {
        ("reinforcements", view): [(222, 432, 665), (222, 444, 665), (211, 444, 665), (222, 444, 665),
                                   (222, 444, 660), (221, 444, 653), (220, 444, 663), (216, 444, 664)],
        ("roof", "side"): [(222, 444, 665), (208, 444, 681), (205, 444, 677), (222, 444, 663),
                           (218, 437, 666), (216, 446, 657), (204, 444, 688), (222, 444, 679)],
        ("roof", "facing"): [(222, 444, 665), (222, 443, 666), (222, 430, 665), (222, 444, 665),
                             (222, 431, 665), (222, 444, 651), (222, 427, 667), (222, 427, 663)],
        ("siege", "side"): [(236, 452, 665), (222, 444, 659), (222, 444, 660), (222, 444, 669),
                            (222, 431, 665), (222, 444, 659), (222, 431, 660), (222, 443, 657)],
        ("siege", "facing"): [(222, 444, 665), (212, 444, 665), (220, 441, 665), (224, 444, 653),
                              (220, 444, 659), (222, 444, 665), (222, 444, 652), (222, 444, 665)],
    }
    if series == "giants":
        edges = (0, 256, 498 if row == 0 else 512, (768, 768, 768, 765, 763, 766)[row], 1024)
        x, w = edges[col], edges[col+1] - edges[col]
    elif (series, view) in cuts:
        edges = (0, *cuts[series, view][row], 887)
        x, w = edges[col], edges[col+1] - edges[col]
    if series == "box" and row == 6:
        edges = (0, 222, 444, 657, 887)
        x, w = edges[col], edges[col+1] - edges[col]
    if series == "pick":
        edges = boundaries["pick"]
        x, w = edges[col], edges[col+1] - edges[col]
    if series == "umbrella" and row in (1, 2, 3, 4):
        middle = (442, 438, 439, 444) if view == "side" else (440, 444, 441, 443)
        edges = (0, 222, middle[row-1], 666 if row == 2 and view == "side" else 665, 887)
        x, w = edges[col], edges[col+1] - edges[col]
    if series == "lily" and view == "side" and row in (2, 6):
        edges = (0, 220 if row == 2 else 222, 444, 673, 887)
        x, w = edges[col], edges[col+1] - edges[col]
    if series == "torch" and row in (0, 3):
        edge = (662 if view == "side" else 665) if row == 0 else (679 if view == "side" else 667)
        edges = (0, 222, 444, edge, 887)
        x, w = edges[col], edges[col+1] - edges[col]
    if series == "gear" and row == 6:
        edges = (0, 222, 444, 673 if view == "side" else 677, 887)
        x, w = edges[col], edges[col+1] - edges[col]
    if series == "finale" and view == "side" and row == 6:
        edges = (0, 222, 442, 683, 887)
        x, w = edges[col], edges[col+1] - edges[col]
    if series == "gold" and row >= 6:
        edges = (0, 222, 436 if view == "side" else 442, 665, 887)
        x, w = edges[col], edges[col+1] - edges[col]
    if series == "divers" and view == "side" and row == 4:
        x, end = (0, 222, 432, 696, 887)[col:col+2]
        w = end - x
    if series == "mist" and view == "side" and row in (0, 2, 7):
        x, end = (0, 222, 436, 680 if row != 7 else 671, 887)[col:col+2]
        w = end - x
    if series == "moon" and row >= 6:
        # 撑杆跳的杆尖越过等分线，给起跳帧多留一段透明边。
        x, end = (0, 205, 444, 665, 887)[col:col+2]
        w = end - x
    if series == "nocturnal" and row < 2 and col == 0:
        limit = round(size * .66)
    if series == "rewards":
        # 蘑菇烟气和礼盒盖超过等分线；单独按各列的透明间隙切分。
        ys = (0, 220, 437 if view == "facing" else 424, 660, 873, 1092, 1300, 1540, 1774)
        y, end = ys[row:row+2]
        h = end - y
        if row == 6 and view == "side":
            x, end = (0, 205, 412, 664, 887)[col:col+2]
            w = end - x
    # 去掉豌豆雷发射帧远端的独立弹丸，弹道由战斗绘制。
    if series == "rewards" and row == 0 and col == 3:
        if view == "side":
            w -= 46
        else:
            y += 53
            h -= 53
    if series == "siege" and row == 2:
        # 蹦极僵尸两种视角共用新动作表，避免待机和抓取切换服装。
        sheet = source / "actions/bungee.png"
        x, y = round(col * 443.5), 444 if view == "facing" else 0
        w, h = round((col + 1) * 443.5) - x, 443
    alpha = "80%,98%" if series == "fog" and view == "facing" else "23%,98%"
    if series == "box":
        alpha = "89%,95%"
    subprocess.run([convert, str(sheet), "-crop", f"{w}x{h}+{x}+{y}", "+repage",
                    "-channel", "A", "-level", alpha, "+channel", "-trim", "+repage",
                    "-resize", f"{limit}x{limit}", "-background", "none", "-gravity", gravity,
                    "-extent", f"{size}x{size}", str(dest)], check=True)


rewards = ("PeaMine", "PotatoNut", "Present", "TallNut", "EndoFlame", "SmallPuff", "FumeShroom", "HypnoShroom")
enemies = ("PeaShooterZombie", "DollDiamond", "DollGold", "DollSilver", "CherryPaperZombie",
           "BucketNutZombie", "IronPeaZombie", "CherryNutZombie")
moon = ("TallIceNutZombie", "TallNutFootballZombie", "ZombieDuck", "ConeZombieDuck", "BucketZombieDuck",
        "JacksonZombie", "DancerPolZombie", "DancePolZombie2")
night = ("Gravebuster", "ScaredyShroom", "IceShroom", "DoomShroom", "GloomShroom", "DoomFume",
         "IceFumeShroom", "IceScaredyShroom")
nocturnal = ("SunShroom", "NutChomper", "PresentZombie")
pool = ("LilyPad", "Squash", "ThreePeater", "Tanglekelp", "Jalapeno", "Caltrop", "TorchWood", "SpikeRock")
mist = ("SeaShroom", "Plantern", "Cactus", "Blover", "StarFruit", "Pumpkin", "Magnetshroom", "CattailPlant")
divers = ("SnorkleZombie", "SubmarineZombie", "DriverZombie", "SuperDriver", "DrownZombie",
          "Dolphinrider", "ElitePaperZombie", "LandSubmarine")
fog = ("JackboxZombie", "BalloonZombie", "KirovZombie", "MinerZombie", "SnowDolphinrider",
       "SuperJackboxZombie", "IronBalloonZombie")
lesson = ("Threekelp", "JalaSpike", "CherrySplit", "LanternCactus", "SeaMagnet", "MagnetStar",
          "MagnetCactus", "SunSeaShroom")
roof = ("Pot", "Cabbagepult", "Cornpult", "Garlic", "Umbrellaleaf", "Marigold", "Melonpult", "CobCannon")
siege = ("PogoZombie", "LadderZombie", "BungiZombie", "CatapultZombie", "MachineNutZombie",
         "SuperPogoZombie", "Gargantuar", "ImpZombie")
giants = ("IronGargantuar", "RedGargantuar", "CherryCatapultZombie")
gold = ("SilverPot", "GoldPot", "SilverCabbage", "GoldCabbage", "SilverCorn", "GoldCorn",
        "SilverUmbrella", "GoldUmbrella")
finale = ("PineFurnace", "Bamboo", "ElectricOnion", "Chrysantheautumn", "IcePeach", "FrozenPear",
          "PassionFruit", "TwinMarigold")
gear = ("IronNut", "IronPea", "IronSquash", "HelmetGatling", "TallNutFootball", "BigSunShroom",
        "NutFume", "SunSquash")
lily = ("SquashNut", "ThreeNut1", "ThreeFume", "ThreeSquash", "SunJalapeno", "FireNut", "FireFume", "JalaSquash")
torch = ("DarkThreePeater", "TorchSunflower", "NutTorch", "TorchFume", "SquashTorch",
         "ThreeTorch", "JalaTorch", "WinterMelon")
umbrella = ("NutUmbrella", "UmbrellaPot", "CornUmbrella", "CabbageUmbrella", "MelonUmbrella",
            "CaltropPumpkin", "IceCaltrop", "IceSpikeRock")
metal = ("FireSpikeRock", "MagnetBlover", "LaternMagnet", "MagnetPumpkin",
         "IronPumpkin", "JackboxPumpkin", "IronStar", "JackboxStar")
pick = ("PickaxePumpkin", "PickaxeStar")
reinforcements = ("SuperGargantuar", "CherryPaperZ95", "JacksonDriver", "BlackFootball")
for series, names in (("reinforcements", reinforcements), ("box", ("MachineNut-3", "RandomPlusZombie")),
                      ("umbrella", umbrella), ("metal", metal), ("pick", pick), ("lily", lily),
                      ("torch", torch), ("gear", gear), ("finale", finale), ("gold", gold),
                      ("giants", giants), ("roof", roof), ("siege", siege),
                      ("pool", pool), ("mist", mist), ("divers", divers), ("fog", fog), ("lesson", lesson),
                      ("adventure", fusions), ("rewards", rewards), ("lawn", enemies),
                      ("night", night), ("nocturnal", nocturnal), ("moon", moon)):
    for row, name in enumerate(names):
        group, direction = ("zombies", "down") if name in manifest["zombies"] else ("plants", "up")
        if name == "RandomPlusZombie":
            row = 3
        rig_file = manifest[group][name]
        rig = json.loads((out / "anim-rigs" / (rig_file + ".json")).read_text())
        side = out / "anim-parts" / f'{rig["parts"][1]["spriteId"]}.png'
        idle = 2 if name == "PeaMine" else 0
        adventure_cell("side", row, idle, side, 128, series=series)
        shutil.copyfile(side, out / "cards" / f"{name}.png")
        adventure_cell("facing", row, idle, out / "fx/facing" / f"{name}_{direction}.png", 192, series=series)
        for view in ("side", "facing"):
            # 机械坚果三组色板各四帧，使用同一实体 ID 以便一起分包。
            for index in range(12 if name == "MachineNut-3" else 4):
                adventure_cell(view, row + index // 4, index % 4,
                               action_dir / f"{view}_{name}_{index+1}.png", series=series)

# 保留三层太阳的绘制顺序，中心亮球和内圈比外圈小。
for col, pattern, size in [(0, "sun/Sun3_*", 100), (0, "sun/Sun2_*", 76),
                           (3, "sun/Sun1_*", 52), (1, "projectiles/ProjectilePea*", 96),
                           (2, "projectiles/ProjectileSnowPea*", 96), (1, "projectiles/ProjectileZombie*", 96)]:
    for path in (out / "fx").glob(pattern + ".webp"):
        adventure_cell("side", 7, col, path, size, "center")
for col, prefix in enumerate(("dirtbig", "dirtsmall", "peaSplat", "SnowPea_splats")):
    for path in (out / "fx/particles").glob(prefix + "_*.webp"):
        adventure_cell("facing", 7, col, path, 96, "center")

for col in range(4):
    adventure_cell("fx", 6, col, action_dir / f"grave_{col+1}.png", 128, series="nocturnal")
adventure_cell("fx", 7, 0, action_dir / "crater.png", 128, "center", "nocturnal")
for col, path in enumerate(("projectiles/PuffShroom_puff1_15072", "particles/PuffShroom_puff2"), 1):
    adventure_cell("fx", 7, col, out / "fx" / (path + ".webp"), 96, "center", "nocturnal")

# 弹丸、装备和命中碎片共用首包。连续帧保留原图留白，避免小火星和爆炸同样大。
effects = {
    "shots": ("cabbage", "kernel", "butter", "basketball", "cherry_basketball", "melon",
              "winter_melon", "cannon", "gold_cabbage", "gold_bomb", "star", "cactus",
              "firepea", "cherry", "iron", "spore"),
    "hits": ("explode1", "explode2", "explode3", "explode4", "muzzle1", "muzzle2", "muzzle3", "muzzle4",
             "slice", "grain", "spark", "pulp", "leaf", "crystal", "ember", "drop"),
    "equipment": ("machine", "bucket", "helmet", "ladder", "door", "jackbox", "pickaxe", "portal_heart",
                  "pole1", "pole2", "target", "fertilizer", "fire", "ice", "trident", "bomb"),
}
edges = (0, 314, 627, 940, 1254)
for sheet, names in effects.items():
    folder = "items" if sheet == "equipment" else "effects"
    for i, name in enumerate(names):
        row, col = divmod(i, 4)
        w, h = edges[col+1] - edges[col], edges[row+1] - edges[row]
        crop = f"{w}x{h}+{edges[col]}+{edges[row]}"
        cmd = [convert, str(source / folder / (sheet + ".png")), "-crop", crop, "+repage",
               "-channel", "A", "-level", "23%,98%", "+channel"]
        if sheet == "hits" and row < 2:
            cmd += ["-resize", "96x96!" if row == 0 else "52x52!"]
        else:
            cmd += ["-trim", "+repage", "-resize", "110x110" if name.startswith("pole") else "96x96"]
        subprocess.run(cmd + [str(action_dir / f"{sheet}_{name}.png")], check=True)

# 每一阶段保留同一像素比例；仅重置中心，避免小帧被放大到和峰值等宽。
rows = (0, 267, 478, 705, 895, 1110, 1302, 1540, 1774)
for row, name in enumerate(("freeze", "chomp", "charm", "splash", "flash", "spike", "spore", "dust")):
    cols = (0, 209, 398 if row == 7 else 407, 646 if row == 0 else 642, 887)
    for col in range(4):
        w, h = cols[col+1] - cols[col], rows[row+1] - rows[row]
        crop = f"{w}x{h}+{cols[col]}+{rows[row]}"
        subprocess.run([convert, str(source / "effects/bursts.png"), "-crop", crop, "+repage",
                        "-channel", "A", "-level", "21%,98%", "+channel", "-trim", "+repage",
                        "-gravity", "center", "-background", "none", "-extent", "256x256",
                        "-resize", "104x104", str(action_dir / f"burst_{name}{col+1}.png")], check=True)

# 特殊僵尸的四个常规动作都在用，倒地单独切图。横版卧倒后按宽度保留体型。
fallen = "SnorkleZombie Dolphinrider SnowDolphinrider DrownZombie JackboxZombie SuperJackboxZombie BalloonZombie IronBalloonZombie MinerZombie".split()
for index, name in enumerate(fallen):
    row, pair = divmod(index, 2)
    for offset, view in enumerate(("side", "facing")):
        x = (pair * 2 + offset) * 280
        subprocess.run([convert, str(source / "actions/fallen.png"), "-crop", f"280x280+{x}+{row*280}",
                        "+repage", "-channel", "A", "-level", "22%,98%", "+channel",
                        "-trim", "+repage", "-resize", "160x160",
                        str(action_dir / f"{view}_fallen_{name}.png")], check=True)

subprocess.run([convert, str(source / "items/hammer.png"), "-channel", "A", "-level", "20%,98%",
                "+channel", "-trim", "+repage", "-resize", "128x128", str(action_dir / "hammer.png")],
               check=True)

# 银币、金币旋转时保持高度，边缘帧按实际宽度裁剪。咖啡豆最后一帧保留空心光环。
for row, key in enumerate(("silver_coin", "gold_coin", "coffee")):
    for col in range(4):
        size = "104x104" if row == 2 else "80x80"
        subprocess.run([convert, str(source / "items/treasury.png"), "-crop",
                        f"362x362+{col * 362}+{row * 362}", "+repage",
                        "-channel", "A", "-level", "16%,98%", "+channel", "-trim", "+repage",
                        "-resize", size, str(action_dir / f"{key}_{col + 1}.png")], check=True)

# 从第一帧上方截取绳结前的直段，供运行时向上接长。
subprocess.run([convert, str(source / "actions/bungee.png"), "-crop", "24x60+212+40", "+repage",
                "-channel", "A", "-level", "23%,98%", "+channel", "-trim", "+repage",
                str(action_dir / "bungee_rope.png")], check=True)

clay_catalog.joints(source / "characters", out)
clay_catalog.complete(out, manifest)
clay_catalog.attach(out)
clay_catalog.articulate(out, manifest)
clay_catalog.terrain(source / "scenes", out, scenes)
clay_catalog.publish(out, root)
stage.cleanup()
