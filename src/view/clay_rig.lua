-- 软陶分件骨架。局部坐标以脚底为原点，高度 100，父骨的转角传递到所有子挂点。
local sprites = require "src.view.sprites"
local pq = require "src.view.pq_stream"
local action = require "src.view.clay_actions"
local M = {}
local sin, cos, tau = math.sin, math.cos, 2 * math.pi

-- 黏土图挂点按 128×128 图左上角量取。前两项是侧视坐标，后两项覆盖竖版默认的顶部中心。
-- 组合植物的嘴常在顶部小枝上，不能沿用底座或旧骨架的 Shoot 挂点。
M.muzzles = {
	AllPeater = { 121, 24, 94, 9 }, BambooDragon = { 73, 29, 48, 25 },
	BambooSpruce = { 80, 40, 48, 25 }, BigGatling = { 119, 58 },
	BigSeaShroom = { 118, 96, 94, 30 }, Cactus = { 110, 68 },
	CactusBlover = { 100, 66 }, CattailLour = { 24, 29, 106, 32 },
	CattailPlant = { 24, 29, 106, 32 }, CherryBlover = { 99, 40, 94, 23 },
	CherryGatling = { 117, 27, 94, 9 }, CherryMagnet = { 89, 42, 94, 23 },
	CherryScaredy = { 118, 36, 94, 9 }, Cherryshooter = { 116, 23, 94, 9 },
	CherrySplit = { 119, 61, 107, 65 }, CherryThreePeater = { 117, 33, 94, 9 },
	ChomperScaredy = { 113, 38, 94, 9 }, DarkThreePeater = { 110, 67 },
	DoomCactus = { 118, 45, 94, 9 }, DoomGatling = { 118, 25, 94, 9 },
	DoomPeashooter = { 117, 20, 94, 9 }, DoomSniper = { 116, 30, 94, 9 },
	DoubleCherry = { 103, 42, 94, 23 }, DoubleSnow = { 117, 23, 94, 9 },
	ElectricOnion = { 80, 57 }, FireSniper = { 116, 26, 94, 9 },
	FrozenPear = { 64, 41 }, GarlicDoubleShooter = { 114, 26, 94, 9 },
	GarlicGatling = { 119, 31, 94, 9 }, GarlicPea = { 118, 20, 94, 9 },
	GarlicThreePeater = { 117, 32, 94, 9 }, GarlicUltimateChomper = { 111, 28, 94, 9 },
	GatlingPuff = { 118, 56, 94, 9 }, HelmetGatling = { 119, 56, 109, 49 },
	HypnoGatling = { 118, 29, 94, 9 }, HypnoPeashooter = { 116, 23, 94, 9 },
	HypnoRepeater = { 115, 23, 94, 9 }, HypnoSplit = { 118, 33, 94, 9 },
	IceCactus = { 115, 45, 94, 9 }, IceCattail = { 67, 35, 94, 9 },
	IcePeach = { 64, 56 }, IcePuff = { 117, 60, 94, 9 },
	IceScaredyShroom = { 92, 70 }, IFVIronPuff = { 119, 60, 94, 9 },
	IronPea = { 113, 52, 105, 55 }, IronPuff = { 119, 60, 94, 9 },
	JalaDoubleshooter = { 115, 25, 94, 9 }, JalaGatling = { 120, 28, 94, 9 },
	JalaPeashooter = { 116, 24, 94, 9 }, JalaPumpkin = { 117, 40, 94, 23 },
	LanternCactus = { 108, 70 }, LanternGatling = { 118, 28, 94, 9 },
	LanternPea = { 119, 22, 94, 9 }, LanternRepeater = { 115, 26, 94, 9 },
	LanternSplit = { 119, 32, 94, 9 }, LaserUmbrella = { 83, 41 },
	MagicSnowPea2 = { 118, 23, 94, 9 }, MagnetCactus = { 105, 67 },
	PassionFruit = { 115, 35, 94, 23 }, PeaBlover = { 100, 50, 94, 23 },
	PeaChomper = { 110, 47, 94, 9 }, PeaNut = { 115, 47 },
	PeaPuff = { 118, 58, 94, 9 }, PeaPumpkin = { 118, 48, 94, 23 },
	PinkOnion = { 80, 57 }, ["plant-0222"] = { 89, 43 },
	PortalPea = { 115, 30, 94, 9 }, PotatoPuff = { 116, 58, 94, 9 },
	PuffSeaShroom = { 65, 56 }, ScaredyDoom = { 76, 80, 94, 23 },
	ScaredyHypno = { 78, 80, 94, 23 }, ScaredyNut = { 76, 80, 94, 23 },
	ScaredyPotato = { 76, 80, 94, 23 }, ScaredyShroom = { 91, 78 },
	SeaCactus = { 111, 91, 94, 30 }, SeaScaedyshroom = { 108, 90, 94, 30 },
	SeaShroom = { 118, 95, 111, 72 }, SmallPuff = { 115, 90 },
	SniperPea = { 116, 24, 94, 9 }, SnowGatling = { 118, 28, 94, 9 },
	SnowGatlingPuff = { 118, 93, 98, 56 }, SnowSplit = { 117, 32, 94, 9 },
	SplitPea = { 119, 61, 107, 65 }, SplitPuff = { 112, 59, 94, 9 },
	SpruceShooter = { 117, 22, 94, 9 }, SquashNut = { 92, 42 },
	SqusahPumpkin = { 116, 41, 94, 23 }, SunBlover = { 106, 36, 94, 23 },
	SunGatlingPuff = { 118, 94, 98, 56 }, SuperCherryShooter = { 118, 23, 94, 9 },
	SuperGatling = { 120, 57 }, SuperHypno = { 104, 49 },
	SuperHypnoGatling = { 118, 28, 94, 9 }, SuperKelp = { 104, 50 },
	SuperSnowGatling = { 118, 28, 94, 9 }, SuperSpruce = { 96, 57 },
	SuperThreePeater = { 110, 67 }, SuperThreePeater_sp = { 110, 67 },
	Threekelp = { 115, 55 }, ThreeNut1 = { 110, 67 },
	ThreeSquash = { 110, 67 }, Tower_cherryShooter = { 118, 23, 94, 9 },
	Tower_peaPuff = { 118, 58, 94, 9 }, Tower_peasunflower = { 118, 58, 94, 23 },
	Tower_squashNut = { 92, 42, 94, 23 }, UltimateBigGatling = { 120, 57 },
	UltimateBigSniper = { 112, 55, 105, 55 }, UltimateCactus = { 110, 68 },
	UltimateChomper = { 104, 52 }, UltimateDoomGatling = { 118, 28, 94, 9 },
	UltimateDoomScaredy = { 115, 36, 94, 9 }, UltimateFly = { 104, 35, 94, 23 },
	UltimateGatling = { 120, 57 }, UltimateGatlingBlover = { 119, 57, 94, 23 },
	UltimateHelmetGatling = { 118, 27, 94, 9 }, UltimateHypno = { 104, 49 },
	UltimateHypnoPumpkin = { 117, 47, 94, 23 }, UltimateJalaGatling = { 119, 30, 94, 9 },
	UltimateLanternSplit = { 119, 32, 94, 9 }, UltimateMagnet = { 95, 43 },
	UltimateMinigun = { 120, 57 }, UltimatePlantern = { 91, 57 },
	["UltimateSeaShroom-3"] = { 108, 90, 94, 30 }, UltimateSniperGatling = { 118, 28, 94, 9 },
	UltimateSpring = { 99, 46 }, UltimateSpruce = { 96, 57 },
	WaterBallista = { 102, 80, 94, 23 }, WaterSpruce = { 96, 57 },
}

local plants = {
	PeaShooter = "pea", SnowPea = "ice", SnowPeaShooter = "ice", DoubleShooter = "double",
	GatlingPea = "gatling", SunFlower = "sun", TwinFlower = "sun", ThreePeater = "pea", PeaSunflower = "sun",
}
local zombies = { NormalZombie = true, ConeZombie = true, BucketZombie = true, DoorZombie = true,
	FlagZombie = true, PaperZombie = true, FootballZombie = true }

-- 按实例复用骨骼表，不在帧间保存可能已被分包重排的图集 UV。
local function begin(actor)
	local pose = actor.pose or {}
	actor.pose = pose
	pose.n, pose.missing = 0, false
	return pose
end

local function bone(pose, parent, x, y, angle, name, size, px, py)
	local i = pose.n + 1
	pose.n = i
	local b = pose[i] or {}
	pose[i] = b
	if parent then
		local c, s = cos(parent.a), sin(parent.a)
		x, y = parent.x + c*x - s*y, parent.y + s*x + c*y
		angle = angle + parent.a
	end
	b.x, b.y, b.a = x, y, angle
	b.id = nil
	if name then
		local key = name:sub(1, 3) == "fx_" and name or "fx_joint_" .. name
		b.id = sprites.get(key)
		if not b.id then
			pose.missing = true
		else
			local w, h = sprites.size(key)
			b.scale = size / math.max(w, h)
			b.dx, b.dy = -w * px, -h * py
		end
	end
	return b
end

local function submit(pose, batch, x, y, height, brightness)
	if pose.missing then return false end
	local s = height / 100
	for i = 1, pose.n do
		local b = pose[i]
		if b.id then
			local stream = brightness and pq.sprite(b.id, { brightness = brightness })
			batch:layer(s*b.scale, b.a, x + s*b.x, y + s*b.y)
			batch:add(stream or b.id, b.dx, b.dy)
			batch:layer()
		end
	end
	return true
end

function M.plant(batch, actor, p, t, front, x, y, h, brightness)
	local head = plants[p.kind]
	if not head or not actor or not sprites.get("fx_joint_stem") then return false end
	local pose = begin(actor)
	local a = t * 3.8 + p.id * 2.4
	local kick = action.recoil(t - (actor.released or -1)) + action.recoil(t - (actor.previous_release or -1))
	local count = p.kind == "ThreePeater" and 3 or (p.kind == "TwinFlower" or p.kind == "PeaSunflower") and 2 or 1
	local root = bone(pose, nil, 0, -9, 0)
	for i = 1, count do
		local branch = (i - (count+1)/2) * (count == 2 and 0.85 or 0.55)
		local sway = 0.07 * sin(a + branch) - (front and 0 or 0.17 * kick)
		local stem = bone(pose, root, 0, 0, branch + sway, "stem", count == 1 and 52 or 62, .5, .96)
		local part = front and "fx_facing_" .. p.kind .. "_up_l7" or head
		if p.kind == "PeaSunflower" and i == 2 then part = front and "peaBack" or "pea" end
		if (p.kind == "DoubleShooter" or p.kind == "GatlingPea") and t - (actor.released or -1) < 5/60 then
			part = action.frame(p.kind, p.kind == "DoubleShooter" and 2 or 3, front)
		end
		local nod = 0.047 * sin(a - .8) - branch - sway * .65 + .11 * kick
		local neck = (count == 1 and 48 or 55) - (front and 7 or 1) * kick
		local size = count == 1 and 77 or count == 2 and 48 or 38
		local face = bone(pose, stem, 0, -neck, nod, part, size, .5, .6)
		-- 侧面嘴沿相对头部挂点的位置，随茎和头的旋转一起变换。
		if head ~= "sun" or p.kind == "PeaSunflower" and i == 2 then
			local dx = front and 0 or size * .45
			local dy = size * (front and -.38 or head == "gatling" and .02 or -.09)
			local c, s = cos(face.a), sin(face.a)
			local slot = count == 3 and i - 2 or 0
			actor.mouths = actor.mouths or {}
			local mouth = actor.mouths[slot] or {}
			actor.mouths[slot] = mouth
			mouth.x = x + (face.x + c*dx - s*dy) * h / 100
			mouth.y = y + (face.y + s*dx + c*dy) * h / 100
		end
	end
	-- 叶柄始终连在根部，左右叶片的回弹稍微错开。
	bone(pose, root, 2, 1, .048*sin(a-.7), "left", 44, .92, .70)
	bone(pose, root, -2, 1, -.052*sin(a-1.2), "right", 44, .08, .70)
	return submit(pose, batch, x, y, h, brightness)
end

function M.zombie(batch, actor, z, front, x, y, h, brightness, phase)
	local k = z.kind
	if not actor or not zombies[k] or not sprites.get("fx_joint_coat") then return false end
	if z.state ~= "walk" and z.state ~= "attack" then return false end
	local pose = begin(actor)
	local football = k == "FootballZombie" and z.armor_hp ~= 0
	local a = (actor.stride or 0) * tau
	local walk = actor.walk_weight or (z.state == "walk" and 1 or 0)
	local swing = sin(a) * walk
	local bite = (1 - walk) * (1 + sin(phase * tau)) * .5
	local hip = bone(pose, nil, front and swing*1.5 or 0, -30 + 1.5*swing*swing, 0)
	local leg = football and (front and "foot" or "cleat") or (front and "boot" or "shoe")
	for side = -1, 1, 2 do
		local lift = math.max(0, side*cos(a))^2 * walk
		bone(pose, hip, side*(front and 7 or 5), -lift*3 + (front and side*swing*2 or 0),
			(front and .065 or .29)*side*swing, leg, 33, front and .5 or .68, .12)
	end
	local torso = bone(pose, hip, 0, -1, .04*swing - (front and 0 or .18*bite))
	local hand = football and "glove" or "far"
	bone(pose, torso, front and -12 or -7, -25, -.19*swing + .30*bite, hand, 35, .75, .10)
	bone(pose, torso, 0, 4, 0, football and "armor" or front and "jacket" or "coat", 39, .5, .94)
	local face = front and "fx_facing_" .. k .. "_down_l7" or football and "football" or "face"
	if front and k == "FootballZombie" and not football then face = "front" end
	local skull = bone(pose, torso, front and 0 or -9, -27 + (front and bite*4 or 0),
		.034*sin(a-.6)*walk + .08*bite, face, 37, .54, .83)
	if z.armor_hp ~= 0 then
		if k == "BucketZombie" then bone(pose, skull, 0, -20, -.08, "bucket", 32, .5, .67) end
		if k == "ConeZombie" then bone(pose, skull, 1, -22, .09, "cone", 33, .5, .9) end
	end
	if not z.lose_hand then
		local equipment = k == "FlagZombie" and "flag" or z.armor2_hp ~= 0 and
			(k == "DoorZombie" and "door" or k == "PaperZombie" and "news")
		local arm_angle = .24*swing + (front and 0 or .18) + (front and .22 or .81)*bite
		if equipment and not front then arm_angle = 1.09 + .07*swing + .14*bite end
		local arm = bone(pose, torso, front and 12 or 8, -25, arm_angle,
			football and "glove" or "near", 37, football and .7 or .23, .1)
		if equipment then
			local flag = equipment == "flag"
			bone(pose, arm, 9, 28, -arm.a + .05*swing, equipment,
				flag and 74 or equipment == "door" and 61 or 37, flag and .15 or .5, flag and .88 or .62)
		end
	end
	return submit(pose, batch, x, y, h, brightness)
end

return M
