-- 实体数值层：把 gen/data/units.lua 的配方关和冒险实体投影成运行时数值表。
--
-- 为什么从生成物投影而不是手写：
--   客户端 plant-stats / zombie-stats 里已经有 cost/cd/hp/dmg/interval/produce/tags
--   与 hp/armor/speedCells/summonLevel/summonWeight，手抄 603 条必然漂移。
--   这里只补「数据里没有的语义」（archetype、子弹族、射速兜底），并把缺字段的
--   情况显式兜底，绝不留 nil（nil 会让 World 静默跳过整棵植物）。
--
-- archetype（行为分派的唯一依据，禁止在 world 里按名字特判）：
--   producer  produce>0                      产阳光
--   instant   tags 含「爆发」且非输出        接触/落地即爆（樱桃、土豆雷、大嘴花…）
--   shooter   tags 含「输出」且 interval>0   直线弹道
--   wall      hp>=1000 或 tags 含「防御」    只挡不打
--   platform  tags 含「载具」                睡莲/花盆
--   support   其余                           静态阻挡（未知机制的最小可玩兜底）
local M = {}
local VAULT_LANDED_SPEED = {
	SnowDolphinrider = 0.19, Dolphinrider = 0.19,
}

local Traits = require "src.battle.traits"

M.plants = {}
M.zombies = {}

-- 枪口偏移由 tools/export_rig.py 从骨架的 Shoot/mouth 部件静态坐标算好，
-- 存在 gen/rigs.lua 索引里（导出产物；缺失时整段跳过，不影响没跑 make rigs 的干净克隆）。
local function rig_index()
	local ok, rigs = pcall(require, "gen.rigs")
	return ok and type(rigs) == "table" and rigs or nil
end

local DEFAULT = {
	plant_cost = 100,
	plant_cd = 7.5,
	plant_hp = 300,
	plant_interval = 1.5,
	zombie_speed_cells = 0.13,
	zombie_dmg = 50,
}

local SNOW_WORDS = { "snow", "ice", "frozen", "寒", "冰", "雪" }

-- { 别名, 真值 id }：同一实体的历史叫法
local ALIASES = {
	{ "SnowPea", "SnowPeaShooter" },
}

local function lower(s)
	return type(s) == "string" and string.lower(s) or ""
end

local function contains_id(id, word)
	return string.find(lower(id), word, 1, true) ~= nil
end

local function has_tag(tags, want)
	for _, t in ipairs(tags or {}) do
		if t == want then
			return true
		end
	end
	return false
end

-- 种植环境：wiki 的 planting 是「草坪 / 水路 / 坚实地面 / 厚实土壤 / 空中 / 可以叠种 …」。
-- 原始条目偶尔带前后空白（" 坚实地面"），统一去空白后再当集合用。
local function env_set(p)
	local set = {}
	for _, raw in ipairs(p.planting or {}) do
		local env = type(raw) == "string" and raw:match("^%s*(.-)%s*$") or nil
		if env and env ~= "" then
			set[env] = true
		end
	end
	return set
end

-- 个别实体缺 planting 时退回客户端 WaterPlants / KelpPlants 分类。
local function is_water_plant(p, env)
	if env["水路"] then
		return true
	end
	if next(env) then
		return false
	end
	return has_tag(p.categories, "WaterPlants") or has_tag(p.categories, "KelpPlants")
end

-- 生成物里少数实体把数值写成了字符串（如 hp="300"），统一在这里收口
local function num(v, default)
	if type(v) == "number" then
		return v
	end
	local n = tonumber(v)
	if n then
		return n
	end
	return default or 0
end

local function looks_snow(unit)
	local hay = lower(unit.id) .. lower(unit.name) .. lower(unit.en)
	for _, t in ipairs(unit.tags or {}) do
		hay = hay .. lower(t)
	end
	for _, t in ipairs(unit.categories or {}) do
		hay = hay .. lower(t)
	end
	for _, w in ipairs(SNOW_WORDS) do
		if string.find(hay, w, 1, true) then
			return true
		end
	end
	return false
end

-- 单个植物的 archetype；输出顺序即优先级
function M.archetype_of(p)
	if p.id == "LotusSpruce" then
		return "support"
	end
	if p.id == "CaltropPumpkin" then
		return "wall"
	end
	-- 究极火焰帝果同时带「防御」「爆发」「反伤」tag，本体是反伤坚果墙，
	-- 不能按一次性植物分派。
	if p.id == "UltimateJalaNut" then
		return "wall"
	end
	if num(p.produce, 0) > 0 or p.id == "SunSeaShroom" then
		return "producer"
	end
	-- 爆发型（毁灭菇/火爆辣椒/窝瓜/土豆雷）在客户端数据里 attackInterval 是 0，
	-- 同时带「输出」与「爆发」两个 tag。必须先判爆发，否则会被下面的
	-- 「有 输出 tag 就是射手」抢走，变成每 1.5s 射一发 1800 伤害的豌豆。
	-- 混合体（毁灭机枪射手等）自己有真实攻击间隔（1.5），仍走射手分支。
	if has_tag(p.tags, "爆发") and num(p.interval, 0) <= 0 then
		return "instant"
	end
	if has_tag(p.tags, "载具") then
		return "platform"
	end
	if (num(p.dmg, 0) > 0 and num(p.interval, 0) > 0) or has_tag(p.tags, "输出") then
		return "shooter"
	end
	if has_tag(p.tags, "爆发") then
		return "instant"
	end
	if num(p.hp, 0) >= 1000 or has_tag(p.tags, "防御") or has_tag(p.tags, "守护") then
		return "wall"
	end
	return "support"
end

local function project_plant(id, p)
	local arch = M.archetype_of(p)
	local interval = num(p.interval, 0)
	local cost = math.floor(num(p.cost, DEFAULT.plant_cost) + 0.5)
	if id ~= "PresentZombie" then
		cost = math.max(0, cost)
	end
	local cd = num(p.cd, DEFAULT.plant_cd)
	if cd <= 0 then
		cd = DEFAULT.plant_cd
	end
	local hp = math.max(1, math.floor(num(p.hp, DEFAULT.plant_hp) + 0.5))
	local dmg = num(p.dmg, 0)
	local env = env_set(p)
	-- 客户端 layer 优先；缺记录时才退回 wiki 的「空中 / 可以叠种」标签
	-- （Imitater 这类带「可以叠种」但不是南瓜壳的实体不能因此允许叠在植物上）。
	local layer_known = p.layer ~= nil

	local def = {
		id = id,
		name = p.name or id,
		archetype = arch,
		tags = p.tags or {},
		cost = cost,
		cd = cd,
		hp = hp,
		max_hp = hp,
		dmg = dmg,
		produce = num(p.produce, 0),
		interval = interval,
		art = p.art,
		-- 种植层与地形：layer 来自客户端 plant-stats，planting 来自 wiki 的
		-- 「种植环境」，两者都是真值，layer 已知时以 layer 为准。
		--   Default 普通层；Lily 睡莲（水面承托）；Pot 花盆；Pumpkin 南瓜壳；Fly 浮空。
		layer = p.layer or "Default",
		water = is_water_plant(p, env),
		-- 地形约束（口径对齐原版 Board::CanPlantAt，规则本身仍由本项目的
		-- 判定层执行，见 src/battle/world.lua：can_plant）：
		--   ground 坚实地面：地刺/地刺王这类要贴地，不能垫睡莲/花盆，也不能下水；
		--   soil   厚实土壤：土豆雷这类要裸土，不能垫睡莲；
		--   air    空中层：不占地形，可悬在水面或叠在植物上方；
		--   stack  可以叠种：南瓜壳这类可以压在已有植物上；
		--   dense  合理密植：小喷菇家族每格可叠多株（上限见 world.lua DENSE_MAX）。
		-- 尚未参与判定的标签：可种裸地（花盆）、可种墓碑（墓碑吞噬者）——
		-- 本版没有墓地等格子，先不引入空字段。
		ground = env["坚实地面"] == true,
		soil = env["厚实土壤"] == true,
		air = (p.layer == "Fly") or (not layer_known and env["空中"] == true),
		stack = (p.layer == "Pumpkin") or (not layer_known and env["可以叠种"] == true),
		dense = env["合理密植"] == true,
		blocks_vault = contains_id(p.bodySize, "高耸") or id == "TallNut",
		low_profile = p.bodySize == "低矮" or id == "CaltropPumpkin",
		giant = p.bodySize == "巨型",
	}

	-- 机制分类：一次性植物的效果族、射手弹道族、夜间植物。
	-- 这些字段只描述行为族，具体数值仍用上面的客户端数据。
	local tp = {
		id = id, name = p.name, en = p.en,
		tags = p.tags, categories = p.categories, kinds = p.kinds,
		archetype = arch,
	}
	def.effect = Traits.effect_of(id, tp)
	def.extra = Traits.extra_of(id)
	def.span = Traits.span(id)
	def.nocturnal = Traits.nocturnal(id, tp)
	def.air_target = Traits.air_target(tp)
	def.control = Traits.control(tp)
	def.magnet = has_tag(p.tags, "磁力")
	def.umbrella = has_tag(p.categories, "UmbrellaPlants") or id == "Umbrellaleaf"
	def.spike_rock = has_tag(p.categories, "SpikeRockPlants")
	def.caltrop = has_tag(p.categories, "CaltropPlants") or def.spike_rock or id == "JalaSpike"
	def.pickaxe_star = has_tag(p.categories, "PickaxeStars")
	def.double_box = has_tag(p.categories, "DoubleBoxPlants")
	def.snow_plant = has_tag(p.categories, "SnowSources") or has_tag(p.categories, "SnowExtras")
	def.fire_plant = has_tag(p.categories, "FirePlants")
	def.attack_freeze_immune = def.snow_plant or has_tag(p.categories, "IcePlants")
		or def.fire_plant or has_tag(p.categories, "TorchPlants")
	-- 客户端先判小路灯和火炬类，再判可照亮大片迷雾的路灯类。
	if has_tag(p.categories, "TorchPlants") or has_tag(p.categories, "SmallPlanternPlants") then
		def.fog_light = "cross"
	elseif has_tag(p.categories, "PlanternPlants") then
		def.fog_light = "wide"
	end
	def.uncrushable = has_tag(p.categories, "UncrashablePlants")
	local nut = has_tag(p.categories, "WallNutPlants") or has_tag(p.categories, "TallNutPlants")
	def.nut = nut
	def.big_nut = has_tag(p.categories, "BigNutPlants")
	def.rolling_ball_blocker = def.uncrushable or def.layer == "Pumpkin" or nut
	def.ladder_target = (nut or has_tag(p.categories, "PumpkinPlants")) and not def.big_nut
	def.charm = has_tag(p.tags, "魅惑")
	def.summon = has_tag(p.tags, "召唤")
	def.thorns = has_tag(p.tags, "反伤")
	def.heal = has_tag(p.tags, "治疗")
	def.deathrattle = has_tag(p.tags, "亡语")
	def.battlecry = has_tag(p.tags, "战吼")
	def.ultimate = has_tag(p.tags, "大招")

	if arch == "shooter" then
		def.projectile = Traits.projectile_of(id, tp) or def.bullet or "pea"
		if def.projectile == "snow" then
			def.bullet = "snow"
			def.slow = 3
		end
		if def.control and not def.slow then
			def.slow = 3
		end
		if def.projectile == "lob" then
			def.splash = true
			def.air_target = true
		elseif def.projectile == "fume" then
			def.pierce = true
			def.aoe = contains_id(id, "gloom")
		elseif def.projectile == "multi" then
			def.rows_span = 1
		elseif def.projectile == "star" then
			def.dirs = 5
		elseif def.projectile == "split" then
			def.split = true
		elseif def.projectile == "homing" then
			def.homing = true
			def.air_target = true
		elseif def.projectile == "spike" then
			def.spike = true
			def.bullet = nil
		elseif def.projectile == "cannon" then
			def.splash = true
			def.cannon = true
			def.air_target = true
		end
	end

	-- 特殊非 instant 植物：寒冰菇/魅惑菇/咖啡豆仍走 effect 字段，但不进 explode。
	if def.effect == "freeze" and arch ~= "instant" and not def.caltrop then
		def.fuse = 1.5
	end

	if arch == "producer" then
		def.sun = def.produce
		if id == "SunSeaShroom" then
			def.sun, def.produce = 15, 15
			def.interval, def.first = 15, 4
		elseif id == "PeaSunflower" then
			def.projectile = "pea"
			def.interval = interval > 0 and interval or DEFAULT.plant_interval
			def.first = math.min(0.8, def.interval)
			def.sun_interval = def.produce
		else
			def.interval = 24
			def.first = 7
		end
	elseif arch == "instant" then
		def.explode = dmg > 0 and dmg or 1800
		def.fuse = 1.2
	elseif arch == "shooter" then
		def.interval = interval > 0 and interval or DEFAULT.plant_interval
		def.first = math.min(0.8, def.interval)
		def.bullet = looks_snow(p) and "snow" or "pea"
		if def.bullet == "snow" then
			-- 0 级寒冷一般持续 10s；移动与攻击速度都减半（见 world 的 COLD_SPEED）。
			def.slow = 10
		end
		-- 骨骼里的枪口（Shoot/mouth 部件）→ 子弹出生点，按 118px 植物高度归一。
		local rigs = rig_index()
		local m = rigs and rigs[id] and rigs[id].muzzle
		if m then
			def.muzzle = { x = m[1], y = m[2] }
		end
	elseif arch == "wall" or arch == "platform" or arch == "support" then
		def.hp = math.max(hp, arch == "wall" and hp or 300)
		def.max_hp = def.hp
	end
	if id == "Blover" then
		def.fuse = 1
	elseif id == "SeaShroom" then
		def.range_cells = 2.5
		def.sight_cells = 450 / 135
	end
	return def
end

local function has_tag(tags, want)
	for _, t in ipairs(tags or {}) do
		if t == want then
			return true
		end
	end
	return false
end

-- 坚果头的植物僵尸只有啃咬，植物僵尸标签也用于识别防具类。
local NUT_ZOMBIES = {
	BucketNutZombie = true, CherryNutZombie = true, IronBalloonZombie = true,
	SuperPogoZombie = true, TallIceNutZombie = true, TallNutFootballZombie = true, BlackFootball = true,
	PortalPolevaulter = true,
}

local function project_zombie(id, z)
	-- 装甲并入血量池：客户端是「先掉装甲再掉本体」，本版先按总量算，
	-- 装甲破损的换图交给 P5 的 art 层（art.rig 里有 armor 部件曲线）。
	local armor1, armor2 = num(z.armor1, 0), num(z.armor2, 0)
	local armor = armor1 + armor2
	local body = math.max(1, math.floor(num(z.hp, 270) + 0.5))
	local dmg = num(z.dmg, DEFAULT.zombie_dmg)
	local cells = num(z.speedCells, DEFAULT.zombie_speed_cells)
	if cells <= 0 then
		cells = DEFAULT.zombie_speed_cells
	end
	local tags = z.tags or {}
	local crushes = Traits.ice_rider(id) or id == "CatapultZombie"
		or id == "CherryCatapultZombie" or id == "SubmarineZombie"
		or id == "IronGargantuar"
	local size = z.bodySize
	return {
		id = id,
		name = z.name or id,
		hp = body + armor,
		body = body,
		armor = armor,
		armor1 = armor1,
		armor2 = armor2,
		speedCells = cells,
		dmg = dmg,
		dps = dmg * 2,          -- 一次啃咬 0.5s
		summonLevel = num(z.summonLevel, 1),
		summonWeight = math.max(1, num(z.summonWeight, 1000)),
		elite = has_tag(z.categories, "EliteZombie"),
		-- IZ 用：僵尸当卡买
		cost = num(z.cost, 50),
		cd = num(z.cd, 0),
		tags = tags,
		-- 地形：wiki environment 的「水路」僵尸只能刷在有水的行（泳池/河道）；
		-- 「地面」僵尸可以涉水（原版就是涉水/泳圈形态），「空中」不受地形限制。
		-- 「地面、水路」这种双地形（究极小鬼快艇）按不限制处理。
		water = z.environment == "水路" or id == "SnowDolphinrider",
		-- 派兵查 TypeMgr 的客户端类别。水路卡限制和飞行战斗状态仍走各自的定义。
		wave_water = z.categories and has_tag(z.categories, "WaterZombie"),
		wave_air = z.categories and has_tag(z.categories, "IsAirZombie"),
		-- 泳圈形态：客户端 waterForm 把普僵/路障/铁桶下水换成 *Duck（更快、带泳圈骨架）；
		-- 指向自己的条目（究极僵尸等）不换形。这不是“能不能下水”的许可表。
		water_form = (z.waterForm and z.waterForm ~= "Nothing" and z.waterForm ~= id) and z.waterForm or nil,
		-- 「植物僵尸」会边走向左开火；「冲刺」遇到普通植物可以翻越一次
		shooter = not NUT_ZOMBIES[id] and has_tag(tags, "植物僵尸"),
		vehicle = id == "SubmarineZombie" or has_tag(z.categories, "IsDriverZombie") or (not z.categories and size == "载具"),
		vault = id == "SuperPogoZombie"
			or (not crushes and id ~= "LadderZombie" and id ~= "JacksonZombie" and id ~= "DrownZombie"
				and id ~= "SnowDrownZombie"
				and has_tag(tags, "冲刺")),
		vault_minion = id == "DancerPolZombie" and "DancePolZombie2" or nil,
		dance_minion = id == "JacksonZombie" and "DancerPolZombie" or nil,
		vault_landed_speed = VAULT_LANDED_SPEED[id],
		-- tag 消费：磁力吸铁、召唤/亡语、玩偶匣/樱桃爆炸、暴怒、沉默。
		metal = id == "IronGargantuar" or has_tag(tags, "铁器僵尸"),
		summoner = has_tag(tags, "召唤"),
		deathrattle = has_tag(tags, "亡语"),
		jackbox = has_tag(tags, "玩偶匣爆炸"),
		cherry_bomb = has_tag(tags, "樱桃爆炸"),
		rage = id ~= "ElitePaperZombie" and has_tag(tags, "暴怒"),
		silence = has_tag(tags, "沉默"),
		summon_level = num(z.summonLevel, 1),
		-- 飞行（气球僵尸）：普通子弹打不到，防空/抛物线/猫尾草可以。
		flying = id == "KirovZombie" or contains_id(id, "balloon") or contains_id(z.name, "气球"),
		chomper_resistant = has_tag(z.categories, "IsGargantuar") or has_tag(z.categories, "BossZombies"),
		leader = has_tag(z.kinds, "领袖僵尸") or id == "ZombieBoss2",
		-- 冰车类别供冰面移动与火焰溅射判定使用。
		ice_rider = Traits.ice_rider(id),
		crushes = crushes,
		-- 旧配表缺体型时沿用原有的巨人与碾压单位判定。
		uses_ladders = not crushes and (size == "标准" or size == "小鬼" or size == "标准/低矮"
			or not size and not id:find("Gargantuar", 1, true)),
		art = z.art,
	}
end

function M.rebuild()
	local ok, data = pcall(require, "gen.data.units")
	if not ok or type(data) ~= "table" then
		return nil, "gen/data/units.lua 不可用（先 make data）"
	end
	M.plants = {}
	for id, p in pairs(data.plants or {}) do
		M.plants[id] = project_plant(id, p)
	end
	M.zombies = {}
	for id, z in pairs(data.zombies or {}) do
		M.zombies[id] = project_zombie(id, z)
	end
	-- 诸神：进化：图鉴植物/领袖不在关卡闭包里，按 god 生成物补投影。
	local gok, god = pcall(require, "gen.data.god")
	if gok and type(god) == "table" and type(god.stats) == "table" then
		for id, p in pairs(god.stats.plants or {}) do
			if not M.plants[id] then
				M.plants[id] = project_plant(id, p)
			end
		end
		for id, z in pairs(god.stats.zombies or {}) do
			if not M.zombies[id] then
				M.zombies[id] = project_zombie(id, z)
			end
		end
	end
	-- 别名：M1 卡组/旧代码用 SnowPea，客户端真值是 SnowPeaShooter（同一实体）
	for _, pair in ipairs(ALIASES) do
		local from, to = pair[1], pair[2]
		if M.plants[to] and not M.plants[from] then
			M.plants[from] = M.plants[to]
		end
	end
	return M.plants, M.zombies
end

function M.plant(id)
	return M.plants[id]
end

function M.zombie(id)
	return M.zombies[id]
end

-- 供 rules.lua 覆盖个别手工调过的实体（数值/嘴管偏移等）
function M.override(plants, zombies)
	for id, patch in pairs(plants or {}) do
		local def = M.plants[id]
		if def then
			for k, v in pairs(patch) do
				def[k] = v
			end
		end
	end
	for id, patch in pairs(zombies or {}) do
		local def = M.zombies[id]
		if def then
			for k, v in pairs(patch) do
				def[k] = v
			end
		end
	end
end

return M
