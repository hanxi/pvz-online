-- 战斗世界：固定步进的纯逻辑层（禁止 require soluna）。
-- 关卡 = 初始阳光 + 卡组 + 波次 + 场景棋盘；World 负责植物/僵尸/子弹/阳光/割草机与胜负。
-- 棋盘几何全部走 self.board（src/core/board.lua 的场景实例），不再引用 Grid 常量。
-- 两种玩法共用同一个 World：
--   mode=level  玩家种植物、僵尸按波次来
--   mode=iz     玩家花阳光放僵尸、防守植物是预置的（我是僵尸 92 关）
local Rules = require "src.battle.rules"
local Fog = require "src.battle.fog"
local Board = require "src.core.board"
local config = require "src.config"

-- 升级关系由 gen/data/evolve.lua 生成（客户端进化路线 + 原版经典升级对）。
-- 数据未生成时退化成空表，不影响老关卡开跑。
local ok_evolve, EvolveData = pcall(require, "gen.data.evolve")
local EVOLVE_NEXT = (ok_evolve and type(EvolveData) == "table" and EvolveData.next) or {}
local FERTILIZER_UPGRADES = Rules.fertilizer_upgrades
local ADVENTURE_FUSION = { Cactus = "Plantern", Plantern = "Cactus" }
local BALLOON_GROUND_ARMOR = { BalloonZombie = 0, IronBalloonZombie = 2200 }
local POGO_ZOMBIES = { PogoZombie = true, SuperPogoZombie = true }
local SILVER_FUSIONS = { Cabbagepult = "SilverCabbage", Cornpult = "SilverCorn", Pot = "SilverPot" }
local GOLD_UPGRADE = { SilverCabbage = "GoldCabbage", SilverCorn = "GoldCorn", SilverPot = "GoldPot" }
local GOLD_COST = { GoldCabbage = 1000, GoldCorn = 3000 }
local MACHINE_NUT = "MachineNut-3"
local MACHINE_TYPES = { "red", "blue", "yellow" }
local ROLLING_SPEED_SCALE = 100 / 135
local LADDER_CLIMB_SPEED = 100 / 135
local CORN_PULTS = { Cornpult = 40, SilverCorn = 60, GoldCorn = 80 }
local CANNON_PUSH_READY = 65 / 60
local CANNON_PUSH_EXIT = 75 / 60
local CANNON_RELEASE = 104 / 60
local CANNON_SHOOT_EXIT = 135 / 60
local DOOM_FUME_RELOAD = 30
local DOOM_FUME_HIT = 21 / 60
local DOOM_FUME_SHOOT_TIME = 1.55 * 0.8773655
local IMP_THROW_MIN_COLUMN = (3 + 5.6) / 1.35 -- 原版 Unity 横坐标须大于 3，首列左边界为 −5.6。
local IMP_THROW_OFFSET = 8.15 * 0.38 / 1.35 -- 巨人的 Shoot 挂点按骨架根节点比例换算。
local IMP_RELEASE_TIME = 135 / 60
local GARGANTUAR_THROW_TIME = 170 / 60
local IMP_LAND_TIME = 20 / 60
local GARGANTUAR_SMASH_TIME = 170 / 60
local GARGANTUAR_IMPACT_TIME = 110 / 60
local GARGANTUAR_SMASH_EXIT_TIME = 155 / 60
local GARGANTUAR_CRUSH_RESISTANT = { ObsidianWallNut = true, IFVStar = true, PickaxeStar = true }
local CRUSH_DAMAGE_SPIKES = {
	SpikeRock = true, IceSpikeRock = true, FireSpikeRock = true, BigSpikeRock = true, ObsidianSpike = true,
}
local TORCH_PEAS = {
	PeaShooter = true, ThreePeater = true, DoubleShooter = true, GatlingPea = true,
	SplitPea = true, SnowPea = true, PeaSunflower = true, DarkThreePeater = true,
}

local function lower(s)
	return type(s) == "string" and string.lower(s) or ""
end

-- 未在 Rules.plants[kind].muzzle 里声明的射手，退回到豌豆射手的嘴管开口位置。
-- 与 gen/rigs.lua 的 muzzle 同一口径：设计像素，按 118px 株高标定。
local MUZZLE_FALLBACK = { x = 40, y = -94 }

-- 承托层：睡莲（水面）、花盆。这样的格子可以再种一株，格子对外只暴露上面那株；
-- 下面的承托层等载荷死后再被攻击。南瓜/浮空层不是承托层，它们是叠在上面的。
local PLATFORM_LAYER = { Lily = true, Pot = true }

-- 合理密植（小喷菇家族）每格上限。wiki mechanics：「所有种类的小喷菇每格可种 3 株」；
-- 关卡预置偶有 4 株的写法，预置走 place_preplant 不受这个上限约束。
local DENSE_MAX = 3

-- 枪口偏移按 118px 株高标定，而实体实际绘制高度随格高等比缩放
-- （src/view/actors.lua 的 plant_h）。出生点必须乘同一个比例，否则换成 6 行泳池、
-- 屋顶等格高更大的场景后，子弹会从身体中间/脖子处冒出来。
local function muzzle_at(self, plant, def)
	local m = def.muzzle or MUZZLE_FALLBACK
	local s = self.board.ch / config.entity.base_cell_h
	return plant.x + m.x * s, plant.y + m.y * s
end

local World = {}
World.__index = World

local function emit(self, ev)
	self.events[#self.events + 1] = ev
end

local IZ_SUN_COUNTS = { SunFlower = 8, TwinFlower = 12 }
local BRAIN_HP = 300
local BRAIN_BITE_INTERVAL = 0.5

-- 召唤/亡语的显式映射；未列出的实体用普通僵尸/小范围爆炸兜底，
-- 但 audit-mechanics 会要求每个带 tag 的实体至少能命中这两张表之一。
local SUMMON_TABLE = {
	PresentZombie = { land = "NormalZombie", water = "ConeZombieDuck" },
	HypnoEmperor = { land = "Gargantuar", water = "ZombieDuck" },
	IceHypno = { land = "NormalZombie", water = "ZombieDuck" },
}

-- 僵尸召唤/亡语：只列有明确产物的实体，其余走普通僵尸兜底（数量有上限）。
local ZOMBIE_SUMMON_TABLE = {
	UltimateJacksonDriver = { land = "JacksonDriver", water = "JacksonDriver" },
	BossJacksonDriver = { land = "JacksonDriver", water = "JacksonDriver" },
	JacksonDriver = { land = "NormalZombie", water = "ZombieDuck" },
}

local function zombie_death_kind(id)
	local s = lower(id)
	if string.find(s, "jackson", 1, true) or string.find(s, "driver", 1, true) then
		return "NormalZombie"
	elseif string.find(s, "jackbox", 1, true) or string.find(s, "kirov", 1, true) then
		return nil
	end
	return "NormalZombie"
end

local function plant_death_effect(id)
	local s = lower(id)
	if string.find(s, "doom", 1, true) or string.find(s, "cherry", 1, true)
		or string.find(s, "jala", 1, true) or string.find(s, "mine", 1, true) then
		return "bomb"
	elseif string.find(s, "ice", 1, true) or string.find(s, "freeze", 1, true) then
		return "freeze"
	elseif string.find(s, "sun", 1, true) then
		return "sun"
	end
	return "splash"
end

local function is_water_row(self, row)
	return self:row_all_water(row)
end

local function starts_asleep(self, def)
	return def.nocturnal and not self.level.mushrooms_awake and not self.board.nightTint or false
end

local function make_rng(seed)
	local s = (seed or 20261209) % 2147483647
	if s <= 0 then
		s = s + 2147483646
	end
	return function(n)
		if not n then return s end
		s = (s * 16807) % 2147483647
		return (s % n) + 1
	end
end

function World.new(level)
	local board = level.board or Board.legacy()
	local self = setmetatable({
		level = level,
		board = board,
		time = 0,
		zombie_physics_time = 0,
		projectile_physics_time = 0,
		sun = level.sun or 500,
		money = level.money,
		gold_tool = false,
		gold_lesson = level.gold_lesson and "intro" or nil,
		gold_lesson_at = level.gold_lesson and 5 or nil,
		plants = {},
		plant_ice = {},
		furnace_heals = {},
		_plant_updates = {},
		zombies = {},
		projectiles = {},
		portal_holes = {},
		kirov_bombs = {},
		suns = {},
		mowers = {},
		grid = {},              -- [col * 100 + row] = plant
		cooldowns = {},
		next_id = 1,
		next_wave = 1,
		wave_start_time = not (level.wave_start_plant or level.wave_start_move or level.practice
			or level.gold_lesson or level.kelp_lesson or level.heat_lesson
			or level.lumos_lesson or level.magnet_lesson or level.glove_lesson or level.puff_lesson or level.night_lesson)
			and 0 or nil,
		state = "playing",      -- playing / won / lost
		events = {},
		-- 格子特性：墓碑/弹坑/冰道，key = col * 100 + row。
		features = {},
		ice_roads = {},         -- 按行记录车铺冰道的连续左缘和消退时间。
		ladders = {},
		rolling_balls = {},
		equipment = {},
		held_equipment = {},
		machine_nut_count = 0,
		glove_timer = 0,
		hammer_ready_at = level.hammer_enabled and 0 or nil,
		fertilizer_stock = not level.fertilizer_on_field and level.fertilizer_interval and (level.fertilizer_start or 0) or nil,
		fertilizer_due = level.fertilizer_first or level.fertilizer_interval,
		-- 自动拾取阳光：设置页开关，建关时写入 level.auto_sun。
		-- 必须在 World.tick 内结算，联机/回放才能得到同一份状态与哈希。
		auto_sun = level.auto_sun and true or false,
		sun_timer = Rules.sky_sun_interval,
		rng = make_rng(level.seed),
		spike_rng = make_rng(level.seed and level.seed + 1 or 20261210),
		sun_rng = level.adventure and level.mode ~= "iz" and make_rng((level.seed or 20261209) + 2),
		mine_rng = make_rng((level.seed or 20261209) + 3),
		zombie_shoot_rng = make_rng((level.seed or 20261209) + 4),
		plant_shoot_rng = make_rng((level.seed or 20261209) + 5),
		zombie_bite_rng = make_rng((level.seed or 20261209) + 6),
		pea_lesson = level.pea_lesson and 1 or nil,
		glove_lesson = level.glove_lesson and 1 or nil,
		puff_lesson = level.puff_lesson and 1 or nil,
		night_lesson = level.night_lesson and 1 or nil,
		night_lesson_until = level.night_lesson and 4 or nil,
		heat_lesson = level.heat_lesson and 1 or nil,
		heat_lesson_hint_until = level.heat_lesson and 4 or nil,
		kelp_lesson = level.kelp_lesson and 1 or nil,
		lumos_lesson = level.lumos_lesson and 1 or nil,
		magnet_lesson = level.magnet_lesson and 1 or nil,
		practice_step = level.practice and "intro" or nil,
		practice_at = level.practice and level.practice.delay or nil,
		lesson_used = (level.pea_lesson or level.practice) and {} or nil,
		stats = { planted = 0, killed = 0, sun = 0 },
	}, World)

	local mower_x = board:col_center(1) + (Rules.mower.parked_x + 4.8) * board.cw / 1.35
	for row = 1, board.rows do
		self.mowers[row] = { row = row, x = mower_x, used = false, active = false }
	end
	for index, entry in ipairs(level.card_slots or level.deck) do
		local key = level.card_slots and index or entry
		self.cooldowns[key] = level.card_slots and entry.initial_cd or 0
	end
	if level.wave_interval and level.waves[1] then
		self.wave_clock = { countdown = level.waves[1].at, held = 0, sample = 0, health = 0 }
	end
	if level.conveyor then
		self.conveyor = { timer = level.conveyor.first_delay or 1, interval = level.conveyor.interval or 5, items = {} }
	end
	for _, item in ipairs(level.pre or {}) do
		self:place_preplant(item)
	end
	for _, feature in ipairs(level.features or {}) do
		self:set_feature(feature.col, feature.row, feature.kind, feature.timer)
	end
	if level.lava_cells and level.lava_cells[1] then
		self.lava_due = Rules.lava_beach.interval
	end
	if board.fog then
		self.fog = Fog.new(board)
		Fog.update(self.fog, self.plants, self.time, 0)
	end

	-- 我是僵尸：没有割草机，防守方植物是预置的，玩家花阳光放僵尸
	if level.mode == "iz" then
		self.iz = true
		self.mowers = {}
		self.sun = level.sun or 0
		self.brains = 0
		-- 每条道尽头一个脑子（客户端 IZ 关："吃掉最左侧的所有脑子"）
		self.brain_rows = {}
		self.brain_hp = {}
		self.brain_total = board.rows
		for row = 1, board.rows do
			self.brain_hp[row] = BRAIN_HP
		end
		for _, kind in ipairs(level.izZombies or {}) do
			self.cooldowns[kind] = 0
		end
		local cheapest
		for _, kind in ipairs(level.izZombies or {}) do
			local def = Rules.zombies[kind]
			local cost = def and def.cost or 50
			if not cheapest or cost < cheapest then
				cheapest = cost
			end
		end
		self.iz_min_cost = cheapest or 50
		for _, item in ipairs(level.izPlants or {}) do
			self:place_preplant(item)
		end
	end
	if level.god then
		self.god = require("src.battle.god_run").new(self, level.god)
	end
	return self
end

-- 原版 SetRedLine 收配置值减 1（0 基）；Lua 棋盘用原配置值即可。
function World:can_place_zombie(kind, row, col)
	local def = Rules.zombies[kind]
	if not def then
		return false, "未知僵尸"
	end
	if not row or row < 1 or row > self.board.rows then
		return false, "请选择行"
	end
	if col then
		if col < 1 or col > self.board.cols then
			return false, "超出 Lawn"
		end
		if kind ~= "BungiZombie" and kind ~= "GoldBungiZombie" then
			col = math.max(col, self.level.redlineColumn or 1)
			if col > self.board.cols then
				return false, "超出 Lawn"
			end
		end
	end
	-- 水路僵尸（wiki environment=水路：潜水/海豚/潜艇…）不能上岸；
	-- 地面僵尸反过来可以涉水，空中僵尸不受地形限制。
	if def.water then
		local wet = (col and self.board:is_water(row, col))
			or (not col and self:row_has_water(row))
		if not wet then
			return false, "只能放在水里"
		end
	end
	if (self.cooldowns[kind] or 0) > 0 then
		return false, "冷却中"
	end
	if self.sun < (def.cost or 50) then
		return false, "阳光不足"
	end
	return true, nil, col
end

-- col 可选：IZ 允许把僵尸直接放到指定格（可与格子上已有的植物重叠）
function World:place_zombie(kind, row, col)
	local ok, reason, spawn_col = self:can_place_zombie(kind, row, col)
	if not ok then
		return false, reason
	end
	local def = Rules.zombies[kind]
	self.sun = self.sun - (def.cost or 50)
	self.cooldowns[kind] = def.cd and def.cd > 0 and def.cd or 0.5
	local zombie = self:spawn_zombie(kind, row)
	if zombie then
		zombie.x = spawn_col and self.board:col_center(spawn_col) or (self.board.right - 12)
		emit(self, { type = "spawn", kind = zombie.kind, row = row, col = spawn_col })
	end
	return zombie ~= nil
end

function World:init_sun_production(plant)
	if self.sun_rng and Rules.adventure_sun_producers[plant.kind] then
		plant.production_timer = 4 + (self.sun_rng(3001) - 1) / 1000
	end
end

function World:initial_plant_attack_timer(kind, def)
	if Rules.pea_shot_frames[kind] or Rules.star_flight.kinds[kind]
		or kind == "ThreePeater" or Rules.throwers[kind] then
		return def.interval * (0.2 + (self.plant_shoot_rng(601) - 1) / 1000)
	end
	return def.first or def.interval or 0
end

function World:init_mine(plant, base)
	local timing = Rules.mine
	if not timing.arm_rate[plant.kind] then return end
	if base then
		-- 出土中的雷和已出土的雷在原版融合时都只剩零秒准备时间。
		local remaining = base.arm_timer or 15
		plant.arm_timer = remaining > 0 and remaining or 0.5
	else
		-- 单独采样以保持出波和抽卡的原有随机序列。
		local steps = (timing.prepare_max - timing.prepare_min) * 1000
		plant.arm_timer = timing.prepare_min + (self.mine_rng(steps + 1) - 1) / 1000
	end
end

function World.planting_base(top, layer)
	local cover
	if layer ~= "Fly" then
		while top and top.layer == "Fly" do
			cover, top = top, top.on
		end
	end
	return top, cover
end

function World:insert_plant_below(plant, cover, moving)
	local below = cover.on
	plant.on, plant.occupant, cover.on = below, cover, plant
	if below then below.occupant = plant end
	if moving then
		for i, placed in ipairs(self.plants) do
			if placed == plant then
				table.remove(self.plants, i)
				break
			end
		end
	end
	for i, placed in ipairs(self.plants) do
		if placed == cover then
			table.insert(self.plants, i, plant)
			return
		end
	end
end

-- 预置植物：不耗阳光、不进冷却，直接落格（IZ 与配方关大量使用）。
-- 客户端同一格可能有层叠条目（睡莲 + 载荷、花盆/南瓜 + 植物），这里按 layer 挂接：
-- 睡莲先到时载荷站在它上面；若数据把睡莲写在后面，把它补到底座。
function World:place_preplant(item, carrier)
	local def = Rules.plants[item.id]
	if not def then
		return nil
	end
	local hp = item.hp or def.hp
	local key = item.col * 100 + item.row
	local existing = self.grid[key]
	local plant = {
		id = self.next_id,
		kind = item.id,
		col = item.col,
		row = item.row,
		x = self.board:col_center(item.col),
		y = self.board:row_bottom(item.row),
		hp = hp,
		max_hp = hp,
		timer = self:initial_plant_attack_timer(item.id, def),
		anim = "idle",
		anim_timer = 0,
		fuse = def.fuse,
		layer = def.layer or "Default",
		dense = def.dense == true,
		-- 冒险对白天蘑菇使用加价规则，其他模式仍由关卡的睡眠规则决定。
		asleep = starts_asleep(self, def),
		pre = true,
	}
	if item.id == "CobCannon" then
		local load_time = self.iz and Rules.iz_cannon_first_load or def.interval
		plant.cannon_ready_at = self.time + load_time + CANNON_PUSH_READY
	end
	self:init_sun_production(plant)
	self:init_mine(plant)
	self.next_id = self.next_id + 1
	local _, air_cover = World.planting_base(existing, plant.layer)
	if carrier and carrier.occupant then
		-- 睡莲可把新产出的植物夹在承托层和同格外壳之间。
		self:insert_plant_below(plant, carrier.occupant)
	elseif not existing then
		self.plants[#self.plants + 1] = plant
		self.grid[key] = plant
	elseif PLATFORM_LAYER[plant.layer] then
		-- 承托层永远垫在最下面（客户端偶尔把睡莲写在载荷之后，如 1216）。
		-- 绘制顺序就是 self.plants 的顺序，所以也要插到它压住的链底之前，
		-- 否则后插入的睡莲会盖住上面的载荷。
		local bottom = existing
		while bottom.on do
			bottom = bottom.on
		end
		plant.occupant = bottom
		bottom.on = plant
		local at
		for i = #self.plants, 1, -1 do
			if self.plants[i] == bottom then
				at = i
				break
			end
		end
		table.insert(self.plants, at or (#self.plants + 1), plant)
	elseif air_cover then
		self:insert_plant_below(plant, air_cover)
	else
		plant.on = existing
		existing.occupant = plant
		self.grid[key] = plant
		self.plants[#self.plants + 1] = plant
	end
	if plant.kind == MACHINE_NUT then
		self.machine_nut_count = self.machine_nut_count + 1
	end
	return plant
end

function World:cooldown_left(kind, slot)
	local key = kind
	if self.level.card_slots then
		local _, card_key = self:plant_price(kind, slot)
		key = card_key
	end
	return self.cooldowns[key] or 0
end

function World:card_active(slot)
	local card = self.level.card_slots and self.level.card_slots[slot]
	if not card or not card.lesson then
		return true
	end
	if self.lesson_used[slot] then
		return false
	end
	if card.lesson == true then
		return (self.pea_lesson or 0) >= 3
	end
	return card.lesson == self.practice_step
end

function World:plant_price(kind, slot)
	local cards = self.level.card_slots
	if not cards then
		local def = Rules.plants[kind]
		return def and def.cost or nil, kind
	end
	if slot then
		local card = cards[slot]
		if card and card.kind == kind and self:card_active(slot) then
			return card.cost, slot
		end
		return nil
	end
	-- 自动打法与旧命令不指定卡槽时走主卡，仍受本局所选卡组约束。
	for index, card in ipairs(cards) do
		if card.kind == kind and not card.secondary and not card.lesson then
			return card.cost, index
		end
	end
end

function World:affordable(kind)
	local cost, cooldown_key = self:plant_price(kind)
	return cost ~= nil and self.sun >= cost and (self.cooldowns[cooldown_key] or 0) <= 0
end

-- 同格层叠用 plant.on 串成链（底 -> 顶），grid 只指向最上面那株。
-- 南瓜套南瓜这类同层叠加原版也不允许，这里按层判重。
local function chain_has_layer(plant, layer)
	while plant do
		if (plant.layer or "Default") == layer then
			return true
		end
		plant = plant.on
	end
	return false
end

-- 同层里「合理密植株」与「普通株」各多少。密植只允许和同层密植株共存。
local function chain_layer_counts(plant, layer)
	local dense, solid = 0, 0
	while plant do
		if (plant.layer or "Default") == layer then
			if plant.dense then
				dense = dense + 1
			else
				solid = solid + 1
			end
		end
		plant = plant.on
	end
	return dense, solid
end

function World:feature_at(col, row)
	return self.features[col * 100 + row]
end

-- 格子特性：grave 永久，crater/ice 默认 30s。墓碑不被冰道覆盖。
function World:set_feature(col, row, kind, timer, ice_road)
	if not col or not row then
		return
	end
	local key = col * 100 + row
	local current = self.features[key]
	if current and current.kind == "grave" and kind ~= "grave" then
		return
	end
	if timer == nil and kind ~= "grave" then
		timer = 30
	end
	self.features[key] = {
		kind = kind,
		col = col,
		row = row,
		timer = timer,
		ice_road = ice_road,
	}
end

function World:clear_feature(col, row)
	local key = col * 100 + row
	local current = self.features[key]
	local road = self.ice_roads[row]
	if road and self.board:col_center(col) > road.edge then
		self.features[key] = { kind = "ice", col = col, row = row, timer = road.timer, ice_road = true }
	else
		self.features[key] = nil
	end
	return current
end

function World:update_features(dt)
	for row, road in pairs(self.ice_roads) do
		road.timer = road.timer - dt
		if road.timer <= 1e-9 then self.ice_roads[row] = nil end
	end
	for _, feature in pairs(self.features) do
		if feature.timer then
			feature.timer = feature.timer - dt
			if feature.timer <= 1e-9 then
				self:clear_feature(feature.col, feature.row)
			end
		end
	end
end

function World:extend_ice_road(row, x)
	local board, rules = self.board, Rules.ice_road
	local start = board:col_center(1 + (rules.start_x + 4.8) / 1.35)
	if board.key == "Roof" then
		x = math.max(x, board:col_center(1 + (rules.roof_min_x + 4.8) / 1.35))
	end
	local road = self.ice_roads[row]
	if road then
		road.edge = math.min(road.edge, x)
		road.timer = rules.fade
	elseif x < start then
		road = { edge = x, timer = rules.fade }
		self.ice_roads[row] = road
	end
	-- 格心进入冰道后限制种植。车速和波次判断直接使用行内左缘。
	for col = 1, board.cols do
		local feature = self:feature_at(col, row)
		if feature and feature.kind == "ice" then
			feature.timer = rules.fade
		elseif not feature and road and board:col_center(col) > road.edge then
			self:set_feature(col, row, "ice", road.timer, true)
		end
	end
end

function World:has_ice_road(row)
	if self.ice_roads[row] then return true end
	for col = 1, self.board.cols do
		local feature = self:feature_at(col, row)
		if feature and feature.kind == "ice" then return true end
	end
	return false
end

function World:ice_at_x(row, x)
	local road = self.ice_roads[row]
	if road and x >= road.edge then return true end
	-- 保留配置预置的离散冰面。
	local board = self.board
	local col = math.min(board.cols, math.floor((x - board.left) / board.cw) + 1)
	local feature = self:feature_at(col, row)
	return feature and feature.kind == "ice" and not feature.ice_road
end

-- 地形判定（不含已有植物）：水路/坚实地面/厚实土壤/空中层。
local function terrain_ok(self, col, row, def, carrier)
	local layer = def.layer or "Default"
	local water = self.board:is_water(row, col)
	if self.level.roof_rules and not def.air and layer ~= "Pot" then
		if def.ground or def.soil then
			return false, "屋顶没有土壤"
		end
		if not carrier or carrier.layer ~= "Pot" then
			return false, "屋顶需要花盆"
		end
	end
	if water and def.ground then
		return false, "地刺不能种在水里"
	end
	if water and def.soil then
		return false, "需要种在土壤上"
	end
	if def.air then
		-- 空中层悬空，水面/裸地都能放
	elseif water then
		-- 水路植物可以直接下水；本作数据里也存在垫在睡莲上的写法，不额外禁
		if not (def.water or layer == "Lily") and not carrier then
			return false, "水里需要睡莲"
		end
	elseif def.water or layer == "Lily" then
		return false, "只能种在水里"
	end
	if def.ground and carrier then
		return false, "地刺要种在地面"
	end
	if def.soil and carrier and carrier.layer == "Lily" then
		return false, "需要种在土壤上"
	end
	return true
end

-- 两格植物：优先占右边，右边不可用再占左边。两格都必须空且地形合法。
local function span_partner(self, col, row, def)
	local function usable(c)
		if c < 1 or c > self.board.cols then
			return false
		end
		if self.grid[c * 100 + row] or self.features[c * 100 + row] then
			return false
		end
		return terrain_ok(self, c, row, def, nil) == true
	end
	if usable(col + 1) then
		return col + 1
	end
	if usable(col - 1) then
		return col - 1
	end
	return nil
end

local function cannon_partner(self, col, row)
	local plant = World.planting_base(self:plant_at(col, row), "Default")
	if not plant or plant.kind ~= "Cornpult" or self:feature_at(col, row) then
		return nil
	end
	for _, other_col in ipairs({ col + 1, col - 1 }) do
		local other = self:plant_at(other_col, row)
		if other and other.kind == "Cornpult" and not self:feature_at(other_col, row)
			and terrain_ok(self, other_col, row, Rules.plants.CobCannon, other.on) then
			return other
		end
	end
end

local function upgrade_result(level, existing, kind)
	if not existing or (level.adventure and kind == "CobCannon") then
		return nil
	end
	if (level.adventure or level.card_slots) and ADVENTURE_FUSION[existing.kind] == kind then
		return "LanternCactus"
	end
	local portal_result = kind == "PortalPlant" and Rules.portal_heart_fusions[existing.kind]
	if portal_result and Rules.plants[portal_result] then
		return portal_result
	end
	if level.adventure then
		if existing.kind == "SunFlower" and kind == "SunFlower" then
			return "TwinFlower"
		end
		if (existing.kind == "WallNut" and kind == "SunFlower")
			or (existing.kind == "SunFlower" and kind == "WallNut") then
			return "SunNut"
		end
		if (existing.kind == "Melonpult" and kind == "IceShroom")
			or (existing.kind == "IceShroom" and kind == "Melonpult") then
			return "WinterMelon"
		end
		if (existing.kind == "Umbrellaleaf" and kind == "Cornpult")
			or (existing.kind == "Cornpult" and kind == "Umbrellaleaf") then
			return "CornUmbrella"
		end
		if (existing.kind == "FumeShroom" and kind == "DoomShroom")
			or (existing.kind == "DoomShroom" and kind == "FumeShroom") then
			return "DoomFume"
		end
		if (existing.kind == "WallNut" and kind == "Squash")
			or (existing.kind == "Squash" and kind == "WallNut") then
			return "SquashNut"
		end
		if existing.kind == "Tanglekelp" and kind == "ThreePeater" then
			return "Threekelp"
		end
		if existing.kind == "SeaShroom" and kind == "SunFlower" then
			return "SunSeaShroom"
		end
		local lawn_recipe = Rules.lawn_fusions[existing.kind]
		if lawn_recipe and lawn_recipe[kind] and Rules.plants[lawn_recipe[kind]] then
			return lawn_recipe[kind]
		end
		-- 海蘑菇与南瓜需要留在底座位置。
		local material = kind == "Magnetshroom" and existing.kind
			or existing.kind == "Magnetshroom" and kind ~= "SeaShroom" and kind ~= "Pumpkin" and kind
		if material and Rules.magnet_fusions[material] then
			return Rules.magnet_fusions[material]
		end
		if level.money and kind == "Marigold" and SILVER_FUSIONS[existing.kind] then
			return SILVER_FUSIONS[existing.kind]
		end
	end
	if EVOLVE_NEXT[existing.kind] and EVOLVE_NEXT[existing.kind][kind] then
		return kind
	end
end

function World:plant_fusion(existing, kind)
	local def = Rules.plants[kind]
	if not def then return nil end
	local result = upgrade_result(self.level, existing, kind)
	if result then
		return existing, result
	end
	local lower = World.planting_base(existing, def.layer)
	if lower ~= existing then
		result = upgrade_result(self.level, lower, kind)
		if result then return lower, result end
	end
	if self.level.adventure then
		local shell = existing
		while shell and shell.layer == "Fly" do shell = shell.on end
		if shell and shell ~= existing and shell.kind == "Pumpkin" and kind == "Magnetshroom" then
			return shell, "MagnetPumpkin"
		end
		if shell and shell.kind == "CaltropPumpkin" then
			if kind == "Pumpkin" and shell.hp * 3 < shell.max_hp * 2 then
				return shell, shell.kind
			end
			local core = shell.on
			if core and Rules.spike_attacks[core.kind] then
				result = upgrade_result(self.level, core, kind)
				if result then return core, result end
			end
		end
	end
	if self.level.adventure and kind == "Umbrellaleaf" and existing then
		-- 空花盆先承托叶子。上层没有配方时，才允许融合下方的普通花盆。
		local occupied = existing.layer == "Default"
		local carrier = existing.on
		while carrier do
			if carrier.kind == "Pot" then
				if occupied then return carrier, "UmbrellaPot" end
				return
			end
			if carrier.layer == "Default" then
				occupied = true
				result = upgrade_result(self.level, carrier, kind)
				if result then return carrier, result end
			end
			carrier = carrier.on
		end
	end
end

function World:gift_candidates(col, row)
	local options = {}
	local target = self:plant_at(col, row)
	local ground = World.planting_base(target, "Default")
	local empty = not ground or PLATFORM_LAYER[ground.layer]
	for _, material in ipairs(self.level.present_plants) do
		if (empty or self:plant_fusion(target, material)) and self:can_plant(col, row, material, true) then
			options[#options + 1] = material
		end
	end
	return options
end

function World:empty_spike_shell(top, kind)
	if not Rules.spike_attacks[kind] then return nil end
	while top and top.layer == "Fly" do top = top.on end
	if top and top.kind == "CaltropPumpkin" and not top.on then return top end
end

-- free=true 时跳过阳光/冷却/传送带：只校验格子与层叠（手套移动用）。
function World:can_plant(col, row, kind, free, slot)
	local def = Rules.plants[kind]
	if not def then
		return false, "未知植物"
	end
	if not col or not row then
		return false, "请选择草坪"
	end
	if col < 1 or col > self.board.cols or row < 1 or row > self.board.rows then
		return false, "超出 Lawn"
	end
	if kind == "Present" and self.level.present_plants then
		local options = self:gift_candidates(col, row)
		if #options == 0 then
			return false, "礼盒在这里无法开出植物"
		end
		local ok, reason, cost, key = self:can_buy_plant(kind, free, slot)
		return ok, reason, cost, key, options
	end
	-- 地形与叠层用 def.water/ground/soil/air/stack（src/battle/units.lua 投影，真值是
	-- 客户端 layer 与 wiki 的「种植环境」），口径对齐原版 Board::CanPlantAt：
	--   水路植物只能下水；陆生植物下水要站在睡莲上；空中层悬空、不看地形；
	--   坚实地面（地刺类）不能下水，也不能垫睡莲/花盆；
	--   厚实土壤（土豆雷类）要裸土，不能垫睡莲；
	--   南瓜/浮空层可以压在已有植物上，同一层每格只一株；
	--   合理密植（小喷菇家族）同层每格最多 3 株，且不和普通植物混种。
	-- 屋顶冒险启用花盆约束，配方关由各关自己的卡池和地形决定。
	local key = col * 100 + row
	local top = self.grid[key]
	local layer = def.layer or "Default"
	local existing = World.planting_base(top, layer)
	if self.plant_ice[key] and layer ~= "Fly" and layer ~= "Pumpkin" then
		return false, "这里有植物了"
	end
	local fusion_target, upgrade = self:plant_fusion(top, kind)
	local planting_def = upgrade and Rules.plants[upgrade] or def
	local partner
	if self.level.adventure and kind == "CobCannon" then
		partner = cannon_partner(self, col, row)
		if not partner then
			return false, "需要同一行的两株相邻玉米投手"
		end
	end
	-- 空着的承托层（睡莲/花盆）：这一格还能再站一株
	local carrier = existing and PLATFORM_LAYER[existing.layer] and existing or nil
	local base = fusion_target or existing
	if (upgrade or partner) and base.on and PLATFORM_LAYER[base.on.layer] then
		carrier = base.on
	end
	if planting_def.stack and not carrier then
		local support_layer = self.level.roof_rules and "Pot" or self.board:is_water(row, col) and "Lily"
		if support_layer then
			local lower = existing
			while lower and lower.layer ~= support_layer do lower = lower.on end
			carrier = lower
		end
	end
	if existing and existing.cannon_ready_at then
		return false, "玉米炮占用两个格子"
	end
	if top and kind == "PresentZombie" then
		return false, "礼盒需放在空格"
	end

	local feature = self.features[key]
	if feature then
		if feature.kind == "grave" then
			if kind ~= "Gravebuster" and kind ~= "GraveBuster" then
				return false, "先清除墓碑"
			end
		elseif feature.kind == "crater" then
			return false, "弹坑不能种植"
		else
			return false, "冰道不能种植"
		end
	elseif kind == "Gravebuster" or kind == "GraveBuster" then
		return false, "只能种在墓碑上"
	end

	if kind ~= "PresentZombie" then
		local ok, reason = terrain_ok(self, col, row, planting_def, carrier)
		if not ok then
			return false, reason
		end
	end
	if kind == "CattailPlant" and not (carrier and carrier.kind == "LilyPad") then
		return false, "猫尾草需要睡莲底座"
	end

	if self.level.card_slots and not free and not upgrade then
		if kind == "TallNut" then
			return false, "高坚果需要坚果底座"
		elseif kind == "GloomShroom" then
			return false, "忧郁菇需要大喷菇底座"
		elseif kind == "SpikeRock" then
			return false, "地刺王需要地刺底座"
		end
	end
	if upgrade or partner then
		if (base.layer or "Default") ~= (Rules.plants[upgrade or kind].layer or "Default") then
			return false, "升级植物层不一致"
		end
	elseif existing then
		if PLATFORM_LAYER[layer] then
			return false, "这里有植物了"
		elseif def.dense then
			-- 密植株占用地面层，南瓜仍限制继续补种。
			if existing.layer ~= layer and not carrier then
				return false, "这里有植物了"
			end
			local dense, solid = chain_layer_counts(existing, layer)
			if solid > 0 or dense >= DENSE_MAX then
				return false, "这里有植物了"
			end
		elseif def.stack or def.air then
			if chain_has_layer(existing, layer) then
				return false, "这里有植物了"
			end
		elseif not carrier and not self:empty_spike_shell(existing, kind) then
			return false, "这里有植物了"
		end
	end

	if def.span == 2 and not upgrade and not partner and not span_partner(self, col, row, def) then
		return false, "需要相邻的空格"
	end
	return self:can_buy_plant(kind, free, slot)
end

function World:can_buy_plant(kind, free, slot)
	if free then
		return true
	end
	if self.conveyor then
		if not self:conveyor_has(kind, slot) then
			return false, "传送带上没有这张卡"
		end
		return true
	end
	local cost, cooldown_key = self:plant_price(kind, slot)
	if not cost then
		return false, "没有携带这张卡"
	end
	if (self.cooldowns[cooldown_key] or 0) > 0 then
		return false, "冷却中"
	end
	if self.sun < cost then
		return false, "阳光不足"
	end
	return true, nil, cost, cooldown_key
end

function World:can_fuse(col, row, kind, slot)
	local target = self:plant_at(col, row)
	if kind == "Present" and self.level.present_plants then
		local ground = World.planting_base(target, "Default")
		return ground and not PLATFORM_LAYER[ground.layer] and self:can_plant(col, row, kind, false, slot) or false
	end
	if not (self:plant_fusion(target, kind)
		or kind == "CobCannon" and cannon_partner(self, col, row)) then
		return false
	end
	return self:can_plant(col, row, kind, false, slot)
end

-- 传送带关卡：卡不从阳光买，从带上取
function World:conveyor_has(kind, slot)
	if not self.conveyor then
		return true
	end
	if slot then
		return self.conveyor.items[slot] == kind and slot or false
	end
	for i, item in ipairs(self.conveyor.items) do
		if item == kind then
			return i
		end
	end
	return false
end

function World:take_conveyor(kind, slot)
	if not self.conveyor then
		return true
	end
	local idx = self:conveyor_has(kind, slot)
	if not idx then
		return false
	end
	table.remove(self.conveyor.items, idx)
	return true
end

function World:conveyor_add()
	if not self.conveyor then
		return
	end
	local spec = self.level.conveyor
	local list, capacity = spec.list, spec.capacity
	if not list or #list == 0 or (capacity and #self.conveyor.items >= capacity) then
		return
	end
	local items = self.conveyor.items
	local kind = list[self.rng(#list)]
	if self.level.adventure then
		local counts = {}
		for _, id in ipairs(items) do
			counts[id] = (counts[id] or 0) + 1
		end
		-- 每次抽到重复卡都按带上同种卡数量判定重抽，移除本次候选中的所有同种条目。
		while self.rng(3) <= (counts[kind] or 0) do
			local remaining = {}
			for _, id in ipairs(list) do
				if id ~= kind then
					remaining[#remaining + 1] = id
				end
			end
			if #remaining == 0 then
				break
			end
			list = remaining
			kind = list[self.rng(#list)]
		end
	end
	items[#items + 1] = kind
end

-- 升级保留链底，换成新植物并回满韧性。
local function upgrade_plant(self, existing, kind)
	local col, row = existing.col, existing.row
	local key = col * 100 + row
	local def = Rules.plants[kind]
	local on = existing.on
	local occupant = existing.occupant
	existing.occupant = nil
	self:remove_plant(existing, "upgrade")
	local plant = {
		id = self.next_id,
		kind = kind,
		col = col,
		row = row,
		x = self.board:col_center(col),
		y = self.board:row_bottom(row),
		hp = def.hp,
		max_hp = def.hp,
		timer = self:initial_plant_attack_timer(kind, def),
		anim = "idle",
		anim_timer = 0,
		fuse = def.fuse,
		layer = existing.layer or def.layer or "Default",
		dense = def.dense == true,
		on = on,
		occupant = occupant,
		asleep = existing.asleep == true,
		cannon_ready_at = kind == "CobCannon" and self.time + def.interval + CANNON_PUSH_READY or nil,
	}
	self:init_sun_production(plant)
	self:init_mine(plant, existing)
	self.next_id = self.next_id + 1
	local index = #self.plants + 1
	if occupant then
		for i, planted in ipairs(self.plants) do
			if planted == occupant then
				index = i
				break
			end
		end
	end
	table.insert(self.plants, index, plant)
	if plant.kind == MACHINE_NUT then
		self.machine_nut_count = self.machine_nut_count + 1
	end
	if on then
		on.occupant = plant
	end
	if occupant then
		occupant.on = plant
	else
		self.grid[key] = plant
	end
	emit(self, { type = "upgrade", from = existing.kind, to = kind, col = col, row = row })
	if kind == "DarkThreePeater" then
		self:trigger_battlecry(plant, def)
	end
	return plant
end

function World:fuse_plant(existing, material, result)
	if existing.kind == "CaltropPumpkin" and result == existing.kind then
		existing.hp = existing.max_hp
		return existing
	end
	local base_kind = existing.kind
	local plant = upgrade_plant(self, existing, result)
	if result == "SunShroom" then
		-- 一张向日葵卡融合本格里所有兼容的小喷菇。其他密植株和承托层继续留在链上。
		local member = plant.on
		while member and member.dense and member.layer == plant.layer do
			local below = member.on
			if member.kind == "SmallPuff" then
				upgrade_plant(self, member, result)
			end
			member = below
		end
	end
	if result == "SunSeaShroom" then
		self:spawn_plant_sun(plant, 25)
		self:spawn_plant_sun(plant, 25)
	end
	if material == "Marigold" and SILVER_FUSIONS[existing.kind] == result then
		self.gold_tool = true
	end
	if existing.kind == "Pot" and plant.layer == "Pot" then
		self:spawn_plant_sun(plant, 25)
	end
	if result == "PeaMine" and not self.iz then
		self.sun = self.sun + 50
	end
	if material == "CherryBomb" then
		self:cherry_fusion_blast(plant, base_kind)
	end
	return plant
end

function World:dye_lily(lily, kind)
	lily.lily_crop = kind
	if kind == "DoomShroom" then
		lily.lily_growth = 0
		lily.doom_pad_wait = 91
	end
end

function World:grow_lily_crop(lily)
	local kind, col, row = lily.lily_crop, lily.col, lily.row
	local target = lily.occupant
	while target and target.layer ~= "Default" do
		target = target.occupant
	end
	if self:feature_at(col, row) then
		return
	end
	if target then
		local result = upgrade_result(self.level, target, kind)
		if not result then
			for _, recipe in ipairs(Rules.lily_fusions) do
				local a, b = recipe[1], recipe[2]
				if a == kind and b == target.kind or b == kind and a == target.kind then
					result = recipe[3]
					break
				end
			end
		end
		if result and Rules.plants[result] then
			upgrade_plant(self, target, result)
		end
	elseif terrain_ok(self, col, row, Rules.plants[kind], lily) then
		local crop = self:place_preplant({ id = kind, col = col, row = row }, lily)
		emit(self, { type = "plant", kind = kind, col = col, row = row })
		self:trigger_battlecry(crop, Rules.plants[kind])
	end
end

function World:update_lily(lily, dt)
	if lily.lily_crop == "DoomShroom" then
		local occupant = lily.occupant
		while occupant do
			local next_plant = occupant.occupant
			if not Rules.doom_pad_allowed[occupant.kind] and not Rules.plants[occupant.kind].air then
				self:remove_plant(occupant, "doom_pad", true)
			end
			occupant = next_plant
		end
		lily.doom_pad_wait = lily.doom_pad_wait - dt
		if lily.doom_pad_wait <= 1e-9 then
			lily.doom_pad_wait = lily.doom_pad_wait + 1
			local count = 0
			for _, plant in ipairs(self.plants) do
				if plant.lily_crop == "DoomShroom" then
					count = count + 1
				end
			end
			if self.rng(200 * count) == 1 then
				self:grow_lily_crop(lily)
			end
		end
		return
	end
	local occupant = lily.occupant
	while occupant do
		local kind = occupant.kind
		if Rules.lily_crops[kind] and not Rules.plants[kind].air then
			if lily.lily_crop ~= kind then
				self:dye_lily(lily, kind)
			end
			break
		end
		occupant = occupant.occupant
	end
	if lily.lily_crop and lily.lily_crop ~= "DoomShroom" then
		lily.lily_growth = (lily.lily_growth or 0) + dt
		if lily.lily_growth > 90 + 1e-9 then
			-- 原版先清零再尝试落格，放置失败也重新计时。
			lily.lily_growth = 0
			self:grow_lily_crop(lily)
		end
	end
end

local function spawn_equipment(self, kind, source, magnet, stationary)
	local board = self.board
	local y_unit = kind == "portal_heart" and board.ch / board:unity_row_height()
		or ROLLING_SPEED_SCALE * board.ch
	local part = {
		id = self.next_id, kind = kind,
		x = source.x, y = source.y - y_unit,
		ground = source.y, life = kind == "fertilizer" and Rules.endoflame.fertilizer_life or 8,
		magnet = magnet,
	}
	if stationary then
		part.y = source.y
	elseif kind == "machine" then
		part.ground = math.min(source.y, board.bottom - 2 * ROLLING_SPEED_SCALE * board.ch)
	elseif kind == "fertilizer" then
		part.y = source.y - board.ch / board:unity_row_height()
	elseif kind == "portal_heart" then
		part.start_x, part.start_y = part.x, part.y
		part.ground = math.min(source.y, board.bottom - 2 * y_unit)
	end
	if magnet then
		magnet.magnet_item = part
	elseif not stationary then
		-- 铁桶的弹跳方向跟随来源编号，避免改变抽卡和战斗所用的随机序列。
		local spread = kind == "machine" and self.rng(301) - 1 or source.id * 137 % 301
		part.vx = (spread - 150) / 100 * ROLLING_SPEED_SCALE * board.cw
		part.vy = -4 * y_unit
	end
	self.next_id = self.next_id + 1
	self.equipment[#self.equipment + 1] = part
	return part
end

function World:spawn_fertilizer(x, y)
	return spawn_equipment(self, "fertilizer", { x = x, y = y }, nil, true)
end

local function detach_equipment(part)
	local magnet = part.magnet
	if magnet then
		magnet.magnet_item = nil
		part.magnet = nil
	end
end

local function drop_magnet_item(self, plant)
	local part = plant.magnet_item
	part.x = plant.x
	part.y = plant.y - ROLLING_SPEED_SCALE * self.board.ch
	part.ground = plant.y
	part.life, part.vx, part.vy = 8, 0, 0
	detach_equipment(part)
end

function World:equipment_at(x, y)
	for i = #self.equipment, 1, -1 do
		local part = self.equipment[i]
		if not part.held_by and part.life > 0 and (part.x - x)^2 + (part.y - y)^2 <= 38^2 then
			return part
		end
	end
end

function World:pick_equipment(id, slot)
	slot = slot or 1
	if self.state ~= "playing" or self.held_equipment[slot] then
		return false
	end
	for _, part in ipairs(self.equipment) do
		if part.id == id and part.life > 0 and not part.held_by then
			detach_equipment(part)
			if part.start_x then
				part.x, part.y = part.start_x, part.start_y
				part.start_x, part.start_y = nil, nil
			end
			part.vx, part.vy = nil, nil
			part.held_by = slot
			self.held_equipment[slot] = part
			return true
		end
	end
	return false
end

function World:drop_equipment(slot)
	slot = slot or 1
	local part = self.held_equipment[slot]
	if not part then
		return false
	end
	part.held_by = nil
	self.held_equipment[slot] = nil
	return true
end

local function heal_machine_nut(plant, amount)
	plant.hp = math.min(plant.hp + amount, plant.max_hp * 4)
end

-- Plant.UseItem 为可修补植物共用同一份名单，铁桶对部分植物有额外回复量。
local IRON_REPAIRS = {
	IFVPumpkin = true, UltimateSpring = true, IFVIronPuff = true, UltimateCorn = true,
	UltimatePortalNut = true, UltimateWinterMelon = true, IFVBlover = true, IFVStar = true,
	UltimateHelmetGatling = true, UltimatePortalSniper = true, UltimateCornFume = true,
	IronPea = true, TallNutFootball = true, IronNut = true, JackboxStar = true, PickaxeStar = true,
	IronStar = true, IronPumpkin = true, JackboxPumpkin = true, PickaxePumpkin = true,
	MachineNut = true, [MACHINE_NUT] = true, IronPuff = true, IronFume = true, HelmetFume = true,
	BigPumpkin = true, PortalPea = true, PortalCorn = true, IronCorn = true, PortalNut = true,
	IronSquash = true, HelmetGatling = true, IronMelon = true, PortalMelon = true,
}
local BUCKET_HALF_HEAL = { IFVPumpkin = true, IronNut = true, IronPumpkin = true }

function World:equipment_target(col, row, slot)
	col, row = math.tointeger(col), math.tointeger(row)
	local part = self.held_equipment[slot or 1]
	if not part or self.state ~= "playing"
		or not col or col < 1 or col > self.board.cols or not row or row < 1 or row > self.board.rows then
		return nil
	end
	if part.kind == "fertilizer" then
		return self:fertilizer_candidate(col, row)
	end
	local fusions = Rules.equipment_fusions[part.kind]
	local plant = self:plant_at(col, row)
	while plant do
		if part.kind == "machine" then
			if plant.kind == "WallNut" and Rules.plants[MACHINE_NUT] then
				return plant, MACHINE_NUT
			elseif plant.kind == MACHINE_NUT and plant.hp <= plant.max_hp * 4 - 500 then
				return plant, nil, 500
			end
		else
			local result = fusions and fusions[plant.kind]
			if result and Rules.plants[result] then
				return plant, result
			elseif part.kind == "helmet" and plant.kind == "TallNutFootball" then
				return plant, nil, plant.max_hp
			elseif IRON_REPAIRS[plant.kind] then
				local repair = part.kind == "bucket" and BUCKET_HALF_HEAL[plant.kind] and plant.max_hp // 2 or 500
				return plant, nil, repair
			end
		end
		plant = plant.on
	end
end

function World:use_equipment(col, row, slot)
	slot = slot or 1
	local target, result, repair = self:equipment_target(col, row, slot)
	if not target then
		return false
	end
	local kind = self.held_equipment[slot].kind
	for i, part in ipairs(self.equipment) do
		if part == self.held_equipment[slot] then
			table.remove(self.equipment, i)
			self.held_equipment[slot] = nil
			break
		end
	end
	if kind == "fertilizer" then
		self:apply_fertilizer(target)
	elseif result then
		upgrade_plant(self, target, result)
	elseif target.kind == MACHINE_NUT then
		heal_machine_nut(target, repair)
	else
		target.hp = math.min(target.max_hp, target.hp + repair)
	end
	return true
end

function World:plant(col, row, kind, slot)
	local god_mode = self.god ~= nil and slot == "god"
	local ok, reason, cost, cooldown_key, gift
	if god_mode then
		ok, cost, cooldown_key = true, 0, kind
	else
		ok, reason, cost, cooldown_key, gift = self:can_plant(col, row, kind, false, slot)
	end
	if not ok then
		return false, reason
	end
	local def = Rules.plants[kind]
	if not def then
		return false, "未知植物"
	end
	local recharge = self.level.adventure and Rules.adventure_card_cooldown[kind] or def.cd
	local key = col * 100 + row

	-- 咖啡豆：不占格，只唤醒同格最上层的睡眠蘑菇。
	if kind == "CoffeeBean" then
		local target = self.grid[key]
		if not (target and target.asleep) then
			return false, "只能对睡眠植物使用"
		end
		if self.conveyor then
			self:take_conveyor(kind, slot)
		else
			self.sun = self.sun - cost
			self.cooldowns[cooldown_key] = recharge
		end
		target.asleep = false
		emit(self, { type = "wake", kind = target.kind, col = col, row = row })
		return true
	end

	if god_mode then
		self.cooldowns[cooldown_key] = 0
	elseif self.conveyor then
		self:take_conveyor(kind, slot)
	else
		self.sun = self.sun - cost
		local card = self.level.card_slots and self.level.card_slots[cooldown_key]
		if card and card.lesson then
			self.lesson_used[cooldown_key] = true
		else
			self.cooldowns[cooldown_key] = recharge
		end
	end
	if kind == "PresentZombie" then
		if self.conveyor then
			self.sun = self.sun - def.cost
		end
		self:open_zombie_gift(col, row)
		self.stats.planted = self.stats.planted + 1
		emit(self, { type = "plant", kind = kind, col = col, row = row })
		return true
	end
	if gift then
		-- 礼盒会立即替换为抽中的植物，表现层用独立事件播放开盒过程。
		emit(self, { type = "gift_open", kind = "Present", x = self.board:col_center(col), y = self.board:row_bottom(row) })
		kind = gift[self.rng(#gift)]
		def = Rules.plants[kind]
	end
	local top = self.grid[key]
	local existing, air_cover
	if god_mode then
		existing, air_cover = top, nil
	else
		existing, air_cover = World.planting_base(top, def.layer)
	end
	local fusion_target, upgrade
	if not god_mode then
		fusion_target, upgrade = self:plant_fusion(top, kind)
	end

	if upgrade then
		self:fuse_plant(fusion_target, kind, upgrade)
		return true
	end
	if kind == "CattailPlant" and existing and existing.lily_crop == "DoomShroom" then
		self:remove_plant(existing, "upgrade")
		existing, air_cover = World.planting_base(self.grid[key], def.layer)
	end

	local partner, second_pot
	if self.level.adventure and kind == "CobCannon" then
		partner = cannon_partner(self, col, row)
		second_pot = partner.on
		self:remove_plant(existing, "upgrade")
		self:remove_plant(partner, "upgrade")
		existing, air_cover = World.planting_base(self.grid[key], def.layer)
	end
	-- 按占用层挂接。地面层插入浮空层下，grid 仍指向同格最上面那株。
	local plant = {
		id = self.next_id,
		kind = kind,
		col = col,
		row = row,
		x = self.board:col_center(col),
		y = self.board:row_bottom(row),
		hp = def.hp,
		max_hp = def.hp,
		timer = self:initial_plant_attack_timer(kind, def),
		anim = "idle",
		anim_timer = 0,
		fuse = def.fuse,
		layer = def.layer or "Default",
		dense = def.dense == true,
		on = existing,
		asleep = starts_asleep(self, def),
		clear_timer = (kind == "Gravebuster" or kind == "GraveBuster") and 5 or nil,
		cannon_ready_at = kind == "CobCannon" and self.time + def.interval + CANNON_PUSH_READY or nil,
	}
	self:init_sun_production(plant)
	self:init_mine(plant)
	if partner then
		plant.span_cells = { key, partner.col * 100 + row }
		plant.span_on = second_pot
		if second_pot then
			second_pot.occupant = plant
		end
	elseif def.span == 2 then
		local partner = span_partner(self, col, row, def)
		if partner then
			plant.span_cells = { key, partner * 100 + row }
		end
	end
	self.next_id = self.next_id + 1
	local cover = god_mode and nil or (self:empty_spike_shell(existing, kind) or air_cover)
	if cover then
		self:insert_plant_below(plant, cover)
	else
		self.plants[#self.plants + 1] = plant
		if existing then existing.occupant = plant end
		self.grid[key] = plant
	end
	if plant.kind == MACHINE_NUT then
		self.machine_nut_count = self.machine_nut_count + 1
	end
	if plant.span_cells then
		self.grid[plant.span_cells[2]] = plant
	end
	self.stats.planted = self.stats.planted + 1
	if kind == "PeaMine" and not self.iz and not god_mode then
		self.sun = self.sun + 50
	end
	if self.god then
		self.god:on_plant_created(plant)
	end
	emit(self, { type = "plant", kind = kind, col = col, row = row })
	self:trigger_battlecry(plant, def)
	return true
end

function World:plant_at(col, row)
	return self.grid[col * 100 + row]
end

function World:shovel_target(col, row)
	local plant = self:plant_at(col, row)
	if not plant then
		return nil, "这里没有植物"
	end
	if plant.lily_crop == "DoomShroom" then
		return nil, "毁灭睡莲不能铲除"
	end
	return plant
end

-- 只访问右侧和下一行的四个相邻格，每条磁力连线只画一次。
local MAGNET_NEIGHBORS = { { 1, 0 }, { -1, 1 }, { 0, 1 }, { 1, 1 } }

function World:magnet_links(visit)
	for _, plant in ipairs(self.plants) do
		if Rules.plants[plant.kind].magnet then
			for _, offset in ipairs(MAGNET_NEIGHBORS) do
				local neighbor = self:plant_at(plant.col + offset[1], plant.row + offset[2])
				while neighbor do
					if Rules.plants[neighbor.kind].magnet then
						visit(plant, neighbor)
						break
					end
					neighbor = neighbor.on
				end
			end
		end
	end
end

function World:magnet_group_size(plant)
	local group = { plant }
	local seen = { [plant] = true }
	local i = 1
	while i <= #group do
		local member = group[i]
		for col = member.col - 1, member.col + 1 do
			for row = member.row - 1, member.row + 1 do
				local other = self:plant_at(col, row)
				while other do
					if not seen[other] and Rules.plants[other.kind].magnet then
						seen[other] = true
						group[#group + 1] = other
					end
					other = other.on
				end
			end
		end
		i = i + 1
	end
	return #group
end

local function can_fertilize_cattail(self, plant)
	return self.level.cattail_unlocked and plant and plant.kind == "LilyPad" and not plant.occupant
end

function World:fertilizer_target(top)
	local shell = top
	while shell and shell.layer == "Fly" do shell = shell.on end
	if shell and shell.kind == "CaltropPumpkin" and shell.on and Rules.spike_attacks[shell.on.kind] then
		return shell.on
	end
	return top
end

function World:fertilizer_candidate(col, row)
	if type(col) ~= "number" or col % 1 ~= 0 or col < 1 or col > self.board.cols
		or type(row) ~= "number" or row % 1 ~= 0 or row < 1 or row > self.board.rows then
		return nil
	end
	local top = self:plant_at(col, row)
	local upgrade_target = self:fertilizer_target(top)
	local upgrade = upgrade_target and FERTILIZER_UPGRADES[upgrade_target.kind]
	local plant = top
	while plant do
		if plant.hp < plant.max_hp or (plant.chew_cd or 0) > 0 or (plant.magnet_timer or 0) > 0
			or Rules.magnet_pumpkin.kinds[plant.kind]
			or (plant.cannon_ready_at and plant.cannon_ready_at > self.time + CANNON_PUSH_READY + 1e-9)
			or (plant.doom_fume_ready_at or 0) > self.time + 1e-9
			or (Rules.furnace.melt_range[plant.kind]
				and (plant.furnace_melt_left or Rules.furnace.melt_interval) > 0.5 + 1e-9)
			or (plant.kind == "LotusSpruce"
				and (plant.lotus_charge_left or Rules.lotus_spruce.charge_interval) > 0.5 + 1e-9)
			or (plant.kind == "SunSeaShroom" and (plant.sun_sea_stage or 1) < 3)
			or (plant.kind == "SunShroom" and not plant.sun_shroom_mature)
			or can_fertilize_cattail(self, plant)
			or (Rules.mine.arm_rate[plant.kind] and (plant.arm_timer or 0) > 0 and not plant.armed)
			or (plant == upgrade_target and upgrade and Rules.plants[upgrade]) then
			return top
		end
		plant = plant.on
	end
end

function World:can_fertilize(col, row)
	return self.state == "playing" and (self.fertilizer_stock or 0) > 0
		and self:fertilizer_candidate(col, row) ~= nil
end

function World:apply_fertilizer(top)
	-- 原版缩短正在进行的属性倒计时，植物仍在各自的更新中完成动作。
	local max_delay = 0.5
	local plant = top
	while plant do
		plant.hp = plant.max_hp
		if (plant.chew_cd or 0) > 0 then
			plant.chew_cd = math.min(plant.chew_cd, max_delay)
		end
		if plant.magnet_timer then
			plant.magnet_timer = math.min(plant.magnet_timer, max_delay)
		elseif Rules.magnet_pumpkin.kinds[plant.kind] then
			plant.magnet_timer = max_delay
		end
		if plant.cannon_ready_at then
			local charge_at = self.time + max_delay
			if plant.cannon_shot then
				charge_at = math.max(charge_at, plant.cannon_shot.start_at + CANNON_SHOOT_EXIT)
			end
			plant.cannon_ready_at = math.min(plant.cannon_ready_at, charge_at + CANNON_PUSH_READY)
		end
		if plant.doom_fume_ready_at then
			plant.doom_fume_ready_at = math.min(plant.doom_fume_ready_at, self.time + max_delay)
		end
		if Rules.furnace.melt_range[plant.kind] then
			plant.furnace_melt_left = math.min(plant.furnace_melt_left or Rules.furnace.melt_interval, max_delay)
		end
		if plant.kind == "LotusSpruce" then
			plant.lotus_charge_left = math.min(plant.lotus_charge_left or Rules.lotus_spruce.charge_interval, max_delay)
		end
		if plant.kind == "SunSeaShroom" and (plant.sun_sea_stage or 1) < 3 then
			plant.sun_sea_growth_left = math.min(plant.sun_sea_growth_left or Rules.sun_sea_shroom.growth[1], max_delay)
		end
		if plant.kind == "SunShroom" and not plant.sun_shroom_mature then
			plant.sun_shroom_growth_left = math.min(plant.sun_shroom_growth_left or Rules.sun_shroom.growth, max_delay)
		end
		if Rules.mine.arm_rate[plant.kind] and (plant.arm_timer or 0) > 0 and not plant.armed then
			plant.arm_timer = math.min(plant.arm_timer, max_delay)
		end
		plant = plant.on
	end
	local upgrade_target = self:fertilizer_target(top)
	local upgrade = FERTILIZER_UPGRADES[upgrade_target.kind]
	if upgrade and Rules.plants[upgrade] then
		upgrade_plant(self, upgrade_target, upgrade)
	elseif can_fertilize_cattail(self, top) then
		if top.lily_crop == "DoomShroom" then
			self:remove_plant(top, "upgrade")
		end
		self:place_preplant { id = "CattailPlant", col = top.col, row = top.row }
	end
end

function World:fertilize(col, row)
	if not self:can_fertilize(col, row) then
		return false
	end
	self:apply_fertilizer(self:plant_at(col, row))
	self.fertilizer_stock = self.fertilizer_stock - 1
	return true
end

-- 手套移动：只校验目标格，不耗阳光、不进卡片冷却。
-- 两格植物（加农炮）不参与移动，避免一半身体留在原位。
function World:can_move_plant(from_col, from_row, to_col, to_row)
	if self.level.glove_enabled == false then
		return false, "手套尚未解锁"
	end
	if (self.glove_timer or 0) > 0 then
		return false, "手套冷却中"
	end
	local plant = from_col and self:plant_at(from_col, from_row)
	if not plant then
		return false, "这里没有植物"
	end
	if plant.lily_crop == "DoomShroom" then
		return false, "毁灭睡莲不能移动"
	end
	if self.ladders[plant.col * 100 + plant.row] then
		return false, "有扶梯的格子不能移动植物"
	end
	if plant.span_cells then
		return false, "占两格的植物不能移动"
	end
	if from_col == to_col and from_row == to_row then
		return false, "已经在目标格"
	end
	local target = to_col and to_row and self:plant_at(to_col, to_row)
	if not self.level.adventure and self:plant_fusion(target, plant.kind) then
		return false, "目标格是升级底座，请直接种植升级"
	end
	return self:can_plant(to_col, to_row, plant.kind, true)
end

function World:move_plant(from_col, from_row, to_col, to_row)
	local ok, reason = self:can_move_plant(from_col, from_row, to_col, to_row)
	if not ok then
		return false, reason
	end
	local plant = self:plant_at(from_col, from_row)
	local to_key = to_col * 100 + to_row
	local top = self.grid[to_key]
	local existing, air_cover = World.planting_base(top, plant.layer)
	local fusion_target, upgrade = self:plant_fusion(top, plant.kind)
	local fast_recharge = plant.layer == "Fly" or PLATFORM_LAYER[plant.layer]

	if upgrade then
		local material = plant.kind
		self:remove_plant(plant, "upgrade")
		plant = self:fuse_plant(fusion_target, material, upgrade)
	else
		-- 摘下源格植物时把格子让回原有承托层，挂到目标格时沿用种植的层叠规则。
		local below = plant.on
		if below then
			below.occupant = nil
		end
		self.grid[from_col * 100 + from_row] = below

		plant.col = to_col
		plant.row = to_row
		plant.x = self.board:col_center(to_col)
		plant.y = self.board:row_bottom(to_row)
		local cover = self:empty_spike_shell(existing, plant.kind) or air_cover
		if cover then
			self:insert_plant_below(plant, cover, true)
		else
			plant.on = existing
			if existing then existing.occupant = plant end
			self.grid[to_key] = plant
		end
	end
	if (self.level.glove_cd or 0) > 0 then
		-- 原版移动承托层或浮空层后，直接完成三分之二的冷却。
		self.glove_timer = fast_recharge and self.level.glove_cd / 3 or self.level.glove_cd
	end
	if self.level.wave_start_move and not self.wave_start_time then
		self.wave_start_time = self.time
	end
	emit(self, {
		type = "move",
		kind = plant.kind,
		from_col = from_col, from_row = from_row,
		to_col = to_col, to_row = to_row,
	})
	return true
end

function World:remove_plant(plant, reason, keep_occupant)
	if not plant or plant._removed or (plant.lily_crop == "DoomShroom" and reason ~= "upgrade") then
		return
	end
	plant._removed = true
	if self.god then
		self.god:on_plant_removed(plant, reason)
	end
	if plant.magnet_item and reason ~= "freeze" then
		drop_magnet_item(self, plant)
	end
	if plant.kind == MACHINE_NUT then
		self.machine_nut_count = self.machine_nut_count - 1
	end
	if self.iz and (reason == "zombie_damage" or reason == "steal") then
		local count = IZ_SUN_COUNTS[plant.kind] or self.level.dropSunPerPlant or 0
		for _ = 1, count do
			local sun = self:spawn_plant_sun(plant, 25)
			sun.iz_drop = true
		end
	end
	-- 两格植物：两格的 grid 都指向同一株，移除时一起释放。
	if plant.span_cells then
		for i, key in ipairs(plant.span_cells) do
			local carrier = i == 1 and plant.on or i == 2 and plant.span_on
			if self.grid[key] == plant then
				self.grid[key] = carrier and not carrier._removed and carrier or nil
			end
		end
		if plant.span_on then
			plant.span_on.occupant = nil
			plant.span_on = nil
		end
		plant.span_cells = nil
	end
	-- 铲除仍会触发豌豆雷散射和火红莲掉肥料。
	if not plant._rattle_done and (reason ~= "shovel" or plant.kind == "PeaMine" or plant.kind == "EndoFlame") and reason ~= "upgrade"
		and reason ~= "graveyard" and reason ~= "freeze" then
		local def = Rules.plants[plant.kind]
		if def and def.deathrattle then
			plant._rattle_done = true
			self:trigger_plant_deathrattle(plant, def)
		end
	end
	local key = plant.col * 100 + plant.row
	-- 扶梯挂在格子上。任意一层植物死亡或融合都会清除本格扶梯。
	if not plant.squash_flight then
		self.ladders[key] = nil
	end
	-- 承托失效会移除依赖它的植物，浮空层有独立格位。递归清理后重新接好幸存层。
	local top = plant.occupant
	if top and reason ~= "steal" and not keep_occupant and (top.layer ~= "Fly" or plant.layer == "Fly") then
		self:remove_plant(top, reason)
	end
	if plant.occupant then
		top = plant.occupant
		plant.occupant = nil
		top.on = plant.on
		if plant.on then
			plant.on.occupant = top
		end
		plant.on = nil
	end
	for i = #self.plants, 1, -1 do
		if self.plants[i] == plant then
			table.remove(self.plants, i)
			break
		end
	end
	if plant.on then
		plant.on.occupant = nil
		if self.grid[key] == plant then
			self.grid[key] = plant.on
		end
		plant.on = nil
	elseif self.grid[key] == plant then
		self.grid[key] = nil
	end
end

function World:freeze_plant(plant)
	local def = Rules.plants[plant.kind]
	local key = plant.col * 100 + plant.row
	if plant._removed or plant.hp <= 0 or self.plant_ice[key] or plant.span_cells or def.double_box
		or def.air or def.water or def.snow_plant or Rules.plant_ice.snow_fusions[plant.kind]
		or plant.layer == "Pot" or plant.layer == "Pumpkin"
		or plant.kind == "PickaxeStar" or plant.lily_crop == "DoomShroom" then
		return false
	end
	self.plant_ice[key] = {
		key = key, col = plant.col, row = plant.row, x = plant.x, y = plant.y, hp = Rules.plant_ice.hp,
		kind = plant.kind, plant_hp = plant.hp, plant_max_hp = plant.max_hp, cover = plant.occupant,
		sun_shroom_mature = plant.sun_shroom_mature, sun_sea_stage = plant.sun_sea_stage,
	}
	self:remove_plant(plant, "freeze", true)
	return true
end

function World:furnace_covers(col, row, super_only)
	for _, plant in ipairs(self.plants) do
		local range = Rules.furnace.melt_range[plant.kind]
		if range and (not super_only or plant.kind == "SuperFurnace") and not plant._removed and plant.hp > 0
			and math.abs(plant.col - col) <= range and math.abs(plant.row - row) <= range then
			return true
		end
	end
	return false
end

function World:damage_plant_ice(ice, damage, enemy)
	if self.plant_ice[ice.key] ~= ice then return end
	ice.hp = ice.hp - damage
	if ice.hp > 0 then return end
	self.plant_ice[ice.key] = nil
	if enemy and not self:furnace_covers(ice.col, ice.row, true) then
		local pool = Rules.plant_ice.hostile_break
		local zombie = self:spawn_zombie(pool[self.rng(#pool)], ice.row)
		zombie.x = ice.x
		emit(self, { type = "summon", kind = zombie.kind, row = ice.row, x = ice.x })
		return
	end
	local top = self.grid[ice.key]
	local cover = ice.cover
	if not cover or cover._removed or cover.col ~= ice.col or cover.row ~= ice.row then
		cover = top
		while cover and cover.on and (cover.on.layer == "Fly" or cover.on.layer == "Pumpkin") do
			cover = cover.on
		end
		if cover and cover.layer ~= "Fly" and cover.layer ~= "Pumpkin" then cover = nil end
	end
	local at_bottom = cover and not cover.on
	if at_bottom then self.grid[ice.key] = nil end
	local p = self:place_preplant({ id = ice.kind, col = ice.col, row = ice.row, hp = ice.plant_hp }, cover and cover.on)
	if at_bottom then
		p.occupant, cover.on = cover, p
		self.grid[ice.key] = top
	end
	p.max_hp = ice.plant_max_hp
	p.sun_shroom_mature, p.sun_sea_stage = ice.sun_shroom_mature, ice.sun_sea_stage
end

local function remove_crushed_plant(self, plant, damage_only, keep_occupant)
	if plant._removed then return end
	if not damage_only and plant.armed and Rules.mine.trigger_boxes[plant.kind] then
		self:detonate_mine(plant, "zombie_damage", keep_occupant)
		return
	end
	local ev = {
		type = damage_only and "plant_eaten" or "plant_crushed",
		kind = plant.kind, layer = plant.layer, x = plant.x, y = plant.y, at = self.time,
	}
	self:remove_plant(plant, "zombie_damage", keep_occupant)
	if plant._removed then emit(self, ev) end
end

function World:spawn_sun(x, y, ty, value)
	local sun = {
		id = self.next_id,
		x = x,
		y = y,
		ty = ty,
		value = value or Rules.sky_sun_value,
		life = Rules.sun_life,
	}
	self.next_id = self.next_id + 1
	self.suns[#self.suns + 1] = sun
	return sun
end

function World:adventure_sun_unit_y()
	local board, rules = self.board, Rules.adventure_sun
	local row_height = (board.key == "Roof" or board.rows == 6) and rules.pool_roof_grid_height or rules.land_grid_height
	return board.ch / row_height
end

function World:pop_adventure_resource(item)
	-- 物件自身的横向初速不消耗出怪随机序列。
	local sway = ((item.id * 1103515245 + 12345) % 3001) / 1500 - 1
	local unit_y = self:adventure_sun_unit_y()
	item.vx = sway * Rules.sun_pop_sway * self.board.cw / Rules.adventure_sun.grid_width
	item.vy = -Rules.sun_pop_up * unit_y
	item.ty = self.board:screen_y(item.x, item.y) + Rules.sun_pop_drop * unit_y
end

function World:spawn_adventure_sun(x, y, value, pop)
	local rules = Rules.adventure_sun
	local sun = self:spawn_sun(x, y, y, value)
	sun.auto_scale = rules.scales[sun.value] or rules.scales[Rules.sky_sun_value]
	if pop then
		self:pop_adventure_resource(sun)
	end
	return sun
end

function World:spawn_adventure_coin(x, y, value, small)
	local rules = Rules.adventure_coin
	local coin = self:spawn_sun(x, y, y, value)
	coin.coin = true
	coin.auto_scale = small and rules.small_scale or rules.base_scale
	coin.fly_speed = rules.fly_speed
	self:pop_adventure_resource(coin)
	return coin
end

function World:spawn_sky_sun()
	local board = self.board
	if self.level.adventure then
		local rules = Rules.adventure_sun
		local col = rules.first_col - 1 + self.rng(rules.last_col - rules.first_col + 1)
		local x = board:col_center(col)
		local y = board.top - 0.5 * board.ch - rules.spawn_height * self:adventure_sun_unit_y()
		-- CoinSun.Start 在移动类型分流前也会抽取一次抛体的初始横速。
		self.rng(3001)
		self:spawn_adventure_sun(x, y)
	else
		local left, right = board.left, board.right
		local top, bottom = board.top, board.bottom
		local x = left + 40 + self.rng(right - left - 80)
		local ty = top + 60 + self.rng(bottom - top - 80)
		self:spawn_sun(x, top - 60, ty)
	end
end

function World:spawn_plant_sun(plant, value, coin)
	local board = self.board
	local y = board:row_bottom(plant.row) - board.ch * 0.5
	if self.level.adventure and not self.iz then
		-- SetCoin 的默认起点是列中心、该行地面上方 1 Unity 单位。
		y = y - Rules.adventure_sun.spawn_height * self:adventure_sun_unit_y()
		local x = board:col_center(plant.col)
		if coin then return self:spawn_adventure_coin(x, y, value, value == 25) end
		return self:spawn_adventure_sun(x, y, value, true)
	end
	local sun = self:spawn_sun(plant.x, y, y + board.ch * Rules.sun_pop_drop, value)
	local sway = ((sun.id * 1103515245 + 12345) % 2001) / 1000 - 1   -- [-1, 1]
	sun.vx = sway * Rules.sun_pop_sway * board.cw
	sun.vy = -Rules.sun_pop_up * board.ch
	sun.coin = coin
	return sun
end

function World:spawn_projectile_sun(projectile, hit)
	if self.level.adventure then
		self:spawn_adventure_sun(projectile.x, projectile.y, 5, true)
	else
		local board = self.board
		local x = hit and projectile.x or math.min(projectile.x, board.right)
		local landing = hit and hit.y - board.ch * 0.25 or board:row_bottom(projectile.row)
		self:spawn_sun(x, projectile.y, landing, 5)
	end
end

function World:collect(sun, arrived)
	if not sun or (sun.auto_scale and not arrived) then return false end
	for i = #self.suns, 1, -1 do
		if self.suns[i] == sun then
			table.remove(self.suns, i)
			if sun.coin then
				self.money = math.min(Rules.adventure_coin.max_balance, self.money + sun.value)
				emit(self, { type = "coin_collect", x = sun.x, y = sun.y, value = sun.value })
				return true
			end
			local before = self.sun
			self.sun = before + sun.value
			if self.level.adventure and not self.iz then
				self.sun = math.min(Rules.adventure_sun.max_balance, self.sun)
			end
			self.stats.sun = self.stats.sun + sun.value
			emit(self, { type = "sun_collect", x = sun.x, y = sun.y, value = sun.value,
				credited = math.max(0, self.sun - before), arrived = arrived })
			return true
		end
	end
	return false
end

-- 找到点击位置下的阳光（供 UI 高亮）
function World:sun_at(x, y)
	for i = #self.suns, 1, -1 do
		local sun = self.suns[i]
		local dx, dy = x - sun.x, y - sun.y
		if not sun.auto_scale and dx * dx + dy * dy <= 46 * 46 then
			return sun
		end
	end
	return nil
end

-- 按 id 收集：联机/回放时双方只能用 id 对齐，不能用内存引用
function World:collect_id(id)
	for i = #self.suns, 1, -1 do
		if self.suns[i].id == id then
			return self:collect(self.suns[i])
		end
	end
	return false
end

function World:click(x, y)
	local sun = self:sun_at(x, y)
	if sun then
		return self:collect(sun)
	end
	return false
end

function World:alive_zombies(include_pending_deaths)
	local n = 0
	for _, z in ipairs(self.zombies) do
		-- 魅惑僵尸不再算敌人：否则最后一只被魅惑会卡住胜负结算
		if (z.state ~= "die" and not z.charmed)
			or (include_pending_deaths and (z.catapult_puncture_at or z.driver_puncture_at)) then
			n = n + 1
		end
	end
	return n
end

function World:wave_progress()
	local waves = self.level.waves
	if #waves == 0 then
		return 1
	end
	local spawned = self.next_wave - 1
	return math.min(1, spawned / #waves)
end

local function zombie_contact(zombie)
	return zombie.x
end

-- 承托层（睡莲/花盆）上有植物时，僵尸/子弹先打上面那株；承托层在载荷死掉前不可被选中。
local function targetable(plant, include_platform)
	return not plant._removed and plant.lily_crop ~= "DoomShroom"
		and not plant.squash_airborne and not (plant.kind == "Squash" and plant.squash_started)
		and (include_platform or not (PLATFORM_LAYER[plant.layer] and plant.occupant))
end

-- 同一格层叠时按 x 相等比 id：后放的在上层，先被攻击。
local function higher(a, b)
	return a.x > b.x or (a.x == b.x and a.id > b.id)
end

-- 每帧把实体按行分桶：僵尸找植物、子弹找目标、植物找僵尸都是 O(同行数量)
-- 而不是 O(全场)。表挂在 world 上跨帧复用（只清计数，不重建），
-- 所以小关卡也不会每帧 new 一堆表去麻烦 GC。
local function row_buckets(world, key, list)
	local idx = world[key]
	if not idx then
		idx = {}
		world[key] = idx
	end
	for _, b in pairs(idx) do
		b.n = 0
	end
	for i = 1, #list do
		local e = list[i]
		local row = e.row
		local b = idx[row]
		if not b then
			b = { n = 0 }
			idx[row] = b
		end
		local n = b.n + 1
		b.n = n
		b[n] = e
	end
	return idx
end

local function find_target(self, zombie, rows, def)
	-- 同行的植物里，挡住僵尸去路（植物中心在僵尸左侧 30px 内）的那个
	local b = rows[zombie.row]
	local best, best_x
	local ladder_key, ladder_x
	local facing = zombie.moving_right and -1 or 1
	local climbs = def.uses_ladders and not zombie.flying
	for i = 1, b and b.n or 0 do
		local plant = b[i]
		if plant.hp > 0 and targetable(plant)
			and not Rules.spike_attacks[plant.kind] and plant.kind ~= "CaltropPumpkin" then
			local front = plant.x * facing
			local gap = zombie.x * facing - front
			if gap >= -20 and gap <= Rules.zombie_attack_range + 14 then
				local key = climbs and plant.col * 100 + plant.row
				if key and self.ladders[key] then
					if not ladder_x or front > ladder_x then
						ladder_key, ladder_x = key, front
					end
				elseif not best or front > best_x or (front == best_x and plant.id > best.id) then
					best, best_x = plant, front
				end
			end
		end
	end
	local ice
	if next(self.plant_ice) then
		for col = 1, self.board.cols do
			local block = self.plant_ice[col * 100 + zombie.row]
			if block then
				local front = block.x * facing
				local gap = zombie.x * facing - front
				if gap >= -20 and gap <= Rules.zombie_attack_range + 14 and (not best_x or front > best_x) then
					best, best_x, ice = nil, front, block
				end
			end
		end
	end
	if ladder_key and (not best_x or ladder_x > best_x) and not zombie.ladder_climb_left
		and zombie.last_ladder ~= ladder_key then
		zombie.last_ladder, zombie.ladder_climb_left = ladder_key, 1
	end
	return best, ice
end

-- 射击僵尸（"植物僵尸" tag）的行内目标：该行最靠右、且在僵尸左侧的植物。
-- 距离不限制：关卡设计里就是让你把它们抵在坚果墙上隔行开火。
local function find_shoot_target(self, zombie, rows)
	local b = rows[zombie.row]
	if not b then
		return nil
	end
	local best
	for i = 1, b.n do
		local plant = b[i]
		if plant.hp > 0 and targetable(plant) and plant.x <= zombie.x + 20 then
			if not best or higher(plant, best) then
				best = plant
			end
		end
	end
	return best
end

local function blocks_vault(plant)
	-- 南瓜会先被啃咬，里面的高耸植物仍能挡住翻越。
	while plant do
		local def = Rules.plants[plant.kind]
		if def and def.blocks_vault then
			return true
		end
		plant = plant.on
	end
	return false
end

function World.umbrella_active(plant)
	return not plant.asleep and not plant.snow_frozen_left
end

local function umbrella_for(self, col, row)
	-- 投掷物和蹦极共用原版三乘三查询，先遍历列，再遍历每列的行。
	for c = math.max(1, col - 1), math.min(self.board.cols, col + 1) do
		for r = math.max(1, row - 1), math.min(self.board.rows, row + 1) do
			local plant = self:plant_at(c, r)
			while plant do
				if plant.hp > 0 then
					if Rules.plants[plant.kind].umbrella and World.umbrella_active(plant) then
						return plant
					end
					if plant.kind == "BloverUmbrella" and c == col and r == row then
						return plant
					end
				end
				plant = plant.on
			end
		end
	end
end

local function umbrella_block(self, plant, relay)
	local anim = relay and "block2" or "block"
	if plant.anim ~= anim then
		plant.anim, plant.anim_timer = anim, relay and Rules.umbrella_relay_time or Rules.umbrella_block_time
	end
	emit(self, { type = "umbrella", x = plant.x, y = plant.y })
end

local function has_jackbox(kind)
	return kind == "JackboxZombie" or kind == "SuperJackboxZombie"
end

local function spawn_machine_deathrattle(self, zombie)
	local board = self.board
	if zombie.machine_type == "yellow" then
		spawn_equipment(self, "machine", zombie)
		return
	end
	if zombie.reroute_row then
		return
	end
	if not zombie.charmed then
		local col = math.max(1, math.min(board.cols, math.floor((zombie.x - board.left) / board.cw) + 1))
		self.rolling_balls[#self.rolling_balls + 1] = {
			id = self.next_id, kind = zombie.machine_type == "red" and "fire" or "ice",
			x = board:col_center(col), y = board:row_bottom(zombie.row), row = zombie.row,
			life = 30, blocks = 31, speed = self.iz and 1 or 0.5, hit = {},
		}
		self.next_id = self.next_id + 1
	end
	for _ = 1, 5 do
		local child = self:spawn_zombie("ImpZombie", zombie.row)
		local offset = (self.rng(201) - 101) / 100 * ROLLING_SPEED_SCALE * board.cw
		child.x = math.max(board.left, zombie.x + offset)
		child.charmed = zombie.charmed
	end
end

-- 受伤和被移除分开，调用方可先处理魅惑、啃咬事件和攻击状态。
local function damage_plant(self, plant, damage, reason)
	if plant.kind == "PickaxeStar" or plant.lily_crop == "DoomShroom"
		or plant.kind == "Squash" and plant.squash_started
		or plant.portal_nut_until and self.time + 1e-9 < plant.portal_nut_until then
		return
	end
	if self.god then
		damage = self.god:absorb_damage(plant, damage, reason)
		if damage <= 0 then return end
	end
	if plant.kind == "RedEmeraldUmbrella" and damage >= 1 then
		damage = math.floor(damage * 0.1)
	end
	local carrier = plant
	while carrier and carrier.kind ~= "NutPot" do carrier = carrier.on end
	if carrier and damage > 0 then
		local reduced = damage * Rules.nut_pot_damage_scale
		damage = math.tointeger(damage) and math.max(1, math.floor(reduced)) or reduced
	end
	local guard
	if plant.kind ~= MACHINE_NUT and self.machine_nut_count > 0 then
		for _, candidate in ipairs(self.plants) do
			if candidate.kind == MACHINE_NUT and candidate.hp > 0 and not candidate._removed
				and math.abs(candidate.col - plant.col) <= 1 and math.abs(candidate.row - plant.row) <= 1
				and (not guard or candidate.col < guard.col or candidate.col == guard.col and candidate.row < guard.row) then
				guard = candidate
			end
		end
	end
	if guard then
		guard.hp = guard.hp - math.min(guard.max_hp, damage * 2)
		if guard.hp <= 0 then
			self:remove_plant(guard, reason)
		end
	elseif plant.kind == MACHINE_NUT then
		plant.hp = plant.hp - math.min(damage, plant.max_hp)
	else
		plant.hp = plant.hp - damage
		if plant.hp <= 0 and plant.portal_nut_history then
			plant.hp = plant.portal_nut_history[1].hp
			plant.portal_nut_history = nil
			plant.portal_nut_until = self.time + Rules.portal_nut.invincible
		end
	end
	if plant.kind == "SunNut" and not self.iz then
		if self.level.adventure then
			-- 两个破损区间各自只触发一次。一次伤害跨过中间区间时只触发当前档。
			local third = plant.max_hp // 3
			local crack = plant.hp < third and 2
				or (plant.hp > third and plant.hp < 2 * plant.max_hp // 3 and 1 or 0)
			local triggered = plant.sun_nut_cracks or 0
			if crack ~= 0 and (triggered & crack) == 0 then
				self:spawn_plant_sun(plant, 25)
				plant.sun_nut_cracks = triggered | crack
			end
		elseif plant.hp > 0 then
			local cracks = math.floor((plant.max_hp - plant.hp) * 3 / plant.max_hp)
			local previous = plant.sun_nut_cracks or 0
			if cracks > previous then
				for _ = previous + 1, cracks do
					self:spawn_plant_sun(plant, 25)
				end
				plant.sun_nut_cracks = cracks
			end
		end
	end
	if plant.kind == "PotatoNut" and plant.hp > 0 then
		local crack = plant.hp < plant.max_hp // 3 and 2 or (plant.hp < 2 * plant.max_hp // 3 and 1 or 0)
		local triggered = plant.potato_nut_cracks or 0
		if crack ~= 0 and (triggered & crack) == 0 then
			plant.potato_nut_cracks = triggered | crack
			self:mine_blast(plant, 500)
		end
	end
end

function World:damage_spike_shell(shell, per_tire)
	-- 碾压走外壳回调，同次更新只扣一次。地刺王扎胎直接扣韧性。
	if per_tire or shell.crushed_at ~= self.time then
		if not per_tire then shell.crushed_at = self.time end
		damage_plant(self, shell, Rules.spike_shell_damage, "zombie_damage")
		if shell.hp <= 0 then
			emit(self, { type = "plant_eaten", kind = shell.kind, x = shell.x, y = shell.y })
			self:remove_plant(shell, "zombie_damage", true)
		end
	end
end

function World:protect_spike(plant, per_tire)
	if not (Rules.spike_attacks[plant.kind] or CRUSH_DAMAGE_SPIKES[plant.kind]
		or plant.kind == "CaltropNut" or plant.kind == "CaltropPot" or plant.kind == "CornCaltrop") then
		return false
	end
	local shell = plant.occupant
	while shell and shell.layer ~= "Pumpkin" do shell = shell.occupant end
	if shell and shell.kind == "CaltropPumpkin" and shell.hp > 0 and not shell._removed then
		self:damage_spike_shell(shell, per_tire)
		return true
	end
	return false
end

local function kill_zombie(self, zombie, reason, normal_death)
	if (zombie.state == "die" and not zombie.driver_puncture_at) or zombie._death_done or zombie.kirov_crash_at then
		return
	end
	zombie._death_done = true
	zombie.state = "die"
	zombie.driver_puncture_at = nil
	zombie.jackbox_open_left = nil
	zombie.kirov_reload_left = nil
	zombie.kirov_idle_until, zombie.kirov_throw_queued = nil, nil
	zombie.miner_phase, zombie.miner_clip_time, zombie.miner_phase_at = nil, nil, nil
	zombie.bite_clip_time = nil
	zombie.whale_jump, zombie.whale_jump_x = nil, nil
	zombie.hp = 0
	zombie.die_timer = 1.3
	if not zombie.charmed then
		self.stats.killed = self.stats.killed + 1
	end
	emit(self, { type = "zombie_die", kind = zombie.kind, row = zombie.row, x = zombie.x, reason = reason })
	if reason == "swallowed" then
		return
	end
	if zombie.red_heat and not zombie.charmed then
		self:spread_red_heat(zombie)
	end
	if reason == "portal" then
		return
	end
	local def = Rules.zombies[zombie.kind]
	if def then
		if def.cherry_bomb then
			self:zombie_explode(zombie, "cherry")
		end
		if zombie.kind == Rules.zombie_gift.land then
			if reason ~= "chew" and reason ~= "squash" and reason ~= "ash" then
				self:open_blind_box(zombie)
			end
		elseif zombie.kind == "SuperJackboxZombie" and normal_death and zombie.metal then
			local sample = (self.rng(1000000) - 1) / 999999
			if sample * zombie.jackbox_duration > zombie.jackbox_timer then
				self:zombie_explode(zombie, "jackbox")
				local child = self:spawn_zombie("JackboxZombie", zombie.row)
				child.x, child.charmed = zombie.x, zombie.charmed
				child.jackbox_timer = 4.40 + (self.rng(1000000) - 1) / 999999 * 3.14
			end
		elseif zombie.kind == "MachineNutZombie" then
			spawn_machine_deathrattle(self, zombie)
		elseif def.deathrattle and not Rules.doll_next[zombie.kind] then
			self:summon_deathrattle(zombie, def)
		end
	end
end

local function zombie_health(self, def)
	-- 客户端分别缩放本体与两层护甲，再把每个血池截成整数。
	local mult = self.level.hp_mult or 1
	local body = def.body or (def.hp - (def.armor or 0))
	local armor2 = math.floor((def.armor2 or 0) * mult)
	local armor = math.floor((def.armor1 or def.armor or 0) * mult) + armor2
	return math.floor(body * mult) + armor, armor, armor2
end

function World.paper_body_protected(zombie)
	return zombie.kind == "ElitePaperZombie" and not zombie.scholar_angry
		or zombie.kind == "CherryPaperZ95" and not zombie.paper_angry
end

function World:reinforce_bucket_paper_row(row, armor)
	for _, zombie in ipairs(self.zombies) do
		if zombie.row == row and not zombie.charmed and zombie.state ~= "die"
			and Rules.bucket_paper.recipients[zombie.kind] then
			-- 同一来源写入替换值，重复施加不会累加。
			zombie.bucket_paper_armor = armor
		end
	end
end

function World.zombie_damage_after_armor(zombie, amount)
	if not zombie.bucket_paper_armor then return amount end
	local reduced = amount * (100 / (100 + zombie.bucket_paper_armor))
	-- 离散伤害在分配给各层韧性前截断，连续接触伤害仍按固定步累计。
	return math.tointeger(amount) and math.floor(reduced) or reduced
end

-- 伤害结算统一入口：命中事件、死亡与后续亡语都从里走，避免各分支漏结算。
local function reduce_zombie_hp(zombie, amount, bypass_second)
	if zombie.jackbox_open_left or zombie.kirov_crash_at
		or zombie.paper_roar_left and (zombie.kind == "CherryPaperZombie" or zombie.kind == "CherryPaperZ95") then
		return
	end
	local armor2 = zombie.armor2_hp
	local reading = World.paper_body_protected(zombie)
	if reading then
		amount, bypass_second = math.min(armor2, amount), false
	elseif bypass_second then
		-- 绕过二类护甲时只消耗后方血池。
		amount = math.min(amount, math.max(0, zombie.hp - armor2))
	end
	local armor_hit = math.min(amount, zombie.armor_hp - (bypass_second and armor2 or 0))
	zombie.hp = zombie.hp - amount
	zombie.armor_hp = math.min(zombie.armor_hp - armor_hit, math.max(0, zombie.hp))
	zombie.armor2_hp = math.min(bypass_second and armor2 or math.max(0, armor2 - amount), zombie.armor_hp)
	local body_hit = amount > armor_hit and not Rules.zombie_independent_body_damage[zombie.kind]
	if body_hit and not zombie.lose_hand and (zombie.armor2_hp or 0) <= 0 then
		local body = zombie.hp - zombie.armor_hp
		if 3 * body < 2 * zombie.body_max_hp then
			-- 原版 Zombie.BodyTakeDamage：本体严格低于三分之二且没有二类护甲时只掉一次外侧手臂。
			zombie.lose_hand = true
		end
	end
	if body_hit and not zombie.headless then
		local body = zombie.hp - zombie.armor_hp
		if body > 0 and 3 * body < zombie.body_max_hp then
			-- 掉头只触发一次。之后恢复本体韧性也保留濒死状态。
			zombie.headless, zombie.butter_timer = true, nil
			zombie.shoot_windup = nil
			if zombie.shoot_burst_age then
				zombie.shoot_burst_age, zombie.shoot_blend_left = nil, nil
			end
		end
	end
	if zombie.kind == "IronGargantuar" and zombie.hp * 3 < zombie.max_hp then
		zombie.metal = false
	end
	if zombie.kind == "ElitePaperZombie" and reading and armor2 > 0 and zombie.armor2_hp == 0 then
		zombie.state = "losePaper"
		zombie.scholar_roar_left = Rules.scholar.roar
		zombie.scholar_bite_left = nil
	elseif Rules.newspaper_zombies[zombie.kind] and armor2 > 0 and zombie.armor2_hp == 0 and zombie.hp > 0 then
		local timing = zombie.kind == "CherryPaperZ95" and Rules.gatling_paper or Rules.newspaper
		zombie.state, zombie.paper_roar_left, zombie.bite_clip_time = "losePaper", timing.roar, nil
	end
end

local BUCKET_BREAK_REASONS = { ash = true, bomb = true, gold_bomb = true, chew = true, row = true, squash = true }
local HELMET_BREAK_REASONS = { ash = true, chew = true, squash = true }

local function drop_helmet(self, zombie, magnet)
	zombie.helmet_dropped = true
	spawn_equipment(self, "helmet", magnet or zombie, magnet)
end

local function lose_pogo_jumper(zombie)
	zombie.metal, zombie.vault_blocked = false, true
	zombie.big_jump_left, zombie.big_jump_vy, zombie.big_jump_height = nil, nil, nil
	zombie.pogo_clip_time, zombie.pogo_wait = nil, nil
	zombie.pogo_paused, zombie.pogo_started = nil, nil
	if zombie.state == "pogo_charge" then
		zombie.state = "walk"
	end
end

local COLD_TIME = 10

local function snorkel_in_water(self, zombie)
	local col = math.floor((zombie.x - self.board.left) / self.board.cw) + 1
	return zombie.in_water or self.board:is_water(zombie.row, col)
end

local function submerged(self, zombie)
	return zombie.kind == "SnorkleZombie" and not zombie.snorkel_exposed and snorkel_in_water(self, zombie)
end

local function apply_cold(zombie, seconds, projectile_hit, level)
	if zombie.state == "die" or zombie.underground and not zombie.miner_phase
		or zombie.scholar_roar_left or Rules.zombies[zombie.kind].ice_rider
		or zombie.kind == "IronGargantuar"
		or (level or 0) < 1 and Rules.deep_cold_zombies[zombie.kind]
		or projectile_hit and zombie.kind == "ElitePaperZombie" and not zombie.scholar_angry then
		return
	end
	zombie.red_heat = nil
	zombie.cold = true
	local duration = seconds or COLD_TIME
	if zombie.kind == "SuperGargantuar" then duration = duration / 2 end
	zombie.slow_timer = math.max(zombie.slow_timer or 0, duration)
end

-- 伤害结算共用 melon 弹种，保留冰瓜标记供两个视角选择碎片。
local function emit_impact(self, shot)
	emit(self, { type = "hit", kind = shot.hit_kind or shot.kind, x = shot.x, y = shot.y,
		winter_melon = shot.winter_melon })
end

local function damage_zombie(self, zombie, amount, reason, bypass_second, impact, split_armor)
	if not zombie or zombie.state == "die" or zombie.kirov_crash_at then
		return false
	end
	-- 木桩受击：把本次伤害按当前木桩阶数分摊给全场僵尸。
	if zombie.god_stump and self.god and reason ~= "god_stump" then
		self.god:damage_stumps(self, amount)
	end
	if zombie.underground and reason ~= "bomb" and reason ~= "ash" and reason ~= "row" and reason ~= "mine"
		and not (zombie.miner_phase and (reason == "ice_shroom" or reason == "gold_bomb")) then
		return false
	end
	if self.god then
		amount = self.god:on_zombie_damage(self, zombie, amount, reason, impact) or amount
	end
	if Rules.mini_roll.kinds[zombie.kind] and self.rng(3) == 1 then
		return false
	end
	if impact and impact.magnetic then
		if impact.kind == "star" then
			local armor = Rules.magnet_star_armor
			if armor.second[zombie.kind] and zombie.armor2_hp > 0
				or armor.first[zombie.kind] and zombie.armor_hp > zombie.armor2_hp
					and (zombie.kind ~= "IronBalloonZombie" or not zombie.flying) then
				amount = amount * 2
			end
		elseif zombie.kind == "IronBalloonZombie" and zombie.flying then
			amount = math.max(500, amount * 10)
		elseif zombie.metal and zombie.armor_hp > 0 and not has_jackbox(zombie.kind) then
			amount = amount * 2
		end
		if impact.kind == "cactus" and zombie.kind == "KirovZombie" then
			zombie.interference = (zombie.interference or 0) + 1
		end
	end
	if zombie.red_heat then
		local amplified = amount * 1.5
		-- 原版离散伤害取整，保留 Lua 按固定帧结算的连续伤害精度。
		amount = math.tointeger(amount) and math.floor(amplified) or amplified
	end
	if zombie.kind == "SuperGargantuar" and (reason == "hammer" or reason == "max_damage") then
		amount = math.min(amount, Rules.armored_giant.max_execution_damage)
	end
	amount = World.zombie_damage_after_armor(zombie, amount)
	if reason == "ice_spike" or reason == "winter_melon"
		or impact and impact.zombie_pea == "SnowGatlingPeaZombie" and zombie.armor2_hp <= 0 then
		apply_cold(zombie, COLD_TIME, true)
	end
	local ground_armor = BALLOON_GROUND_ARMOR[zombie.kind]
	if ground_armor and zombie.flying then
		if zombie.kind == "IronBalloonZombie" and (reason == "bomb" or reason == "row") and amount >= 1800 then
			kill_zombie(self, zombie, reason)
			return true
		end
		reduce_zombie_hp(zombie, math.min(amount, zombie.armor_hp))
		if impact then
			emit_impact(self, impact)
		end
		if zombie.armor_hp <= 0 then
			zombie.flying = false
			-- 原版用坠落位置的格子，草坪外沿用最近一列的地形。
			local board = self.board
			local col = math.floor((zombie.x - board.left) / board.cw) + 1
			col = math.max(1, math.min(col, board.cols))
			if board:is_water(zombie.row, col) then
				kill_zombie(self, zombie, "drown")
				return true
			end
			if zombie.kind == "BalloonZombie" then
				zombie.balloon_fall_left = Rules.balloon_fall.duration
			else
				zombie.balloon_fall_left = Rules.balloon_fall.iron_duration
				-- 坠落时写入固定的新防具，初始韧性倍率只作用于原来的血池。
				zombie.armor_hp = ground_armor
				zombie.hp = zombie.hp + ground_armor
				zombie.max_hp = zombie.hp
			end
		end
		return false
	end
	local next_doll = Rules.doll_next[zombie.kind]
	local first_armor = next_doll and zombie.armor_hp - zombie.armor2_hp
	local was_headless = zombie.headless
	local armored_body_before = zombie.armored_speed and zombie.hp - zombie.armor_hp
	if World.paper_body_protected(zombie) then
		bypass_second = false
	elseif split_armor or reason == "gold_bomb" or reason == "winter_melon" or reason == "mine" or reason == "ice_shroom"
		or reason == "melon" or reason == "melon_splash" or reason == "super_cherry"
		or reason == "lotus_spruce" or reason == "snowball" or reason == "kirov" or reason == "crash" then
		-- 二类护甲和后方的本体路径分别接收完整伤害。
		reduce_zombie_hp(zombie, math.min(amount, zombie.armor2_hp))
		bypass_second = bypass_second or split_armor or reason == "mine"
	end
	local bypassed_hp = bypass_second and zombie.armor2_hp or 0
	reduce_zombie_hp(zombie, amount, bypass_second)
	if Rules.portal_heart_carriers[zombie.kind] and not zombie.charmed and not was_headless
		and amount > 0 and 3 * (zombie.hp - zombie.armor_hp) < zombie.body_max_hp then
		-- 原版扣本体韧性时先执行掉头事件，随后才检查致死。
		spawn_equipment(self, "portal_heart", zombie)
	end
	if not self.iz and Rules.bucket_drop_zombies[zombie.kind] and not zombie.bucket_dropped
		and not BUCKET_BREAK_REASONS[reason] then
		local body = Rules.zombies[zombie.kind].body
		local max_body = math.floor(body * (self.level.hp_mult or 1))
		if 3 * (zombie.hp - zombie.armor_hp) < max_body then
			zombie.bucket_dropped = true
			spawn_equipment(self, "bucket", zombie)
		end
	end
	if self.level.adventure and not self.iz and zombie.kind == "TallNutFootballZombie"
		and not zombie.helmet_dropped and not HELMET_BREAK_REASONS[reason] then
		-- 橄榄高坚果僵尸掉帽看的是本体断头阈值。
		local max_body = math.floor(Rules.zombies[zombie.kind].body * (self.level.hp_mult or 1))
		if 3 * (zombie.hp - zombie.armor_hp) < max_body then
			drop_helmet(self, zombie)
		end
	end
	-- 直射命中使用子弹的落点，避免给同一发子弹额外生成脚底特效。
	if impact then
		emit_impact(self, impact)
	end
	if zombie.interference == Rules.kirov.interference then
		zombie.kirov_crash_at = self.time + Rules.kirov.crash
		zombie.kirov_reload_left = nil
		return true
	end
	if zombie.hp <= bypassed_hp then
		kill_zombie(self, zombie, reason or "hit", true)
		return true
	end
	if zombie.headless and not was_headless then
		if submerged(self, zombie) then
			kill_zombie(self, zombie, "drown")
			return true
		end
		if POGO_ZOMBIES[zombie.kind] then
			zombie.pogo_headless = true
			lose_pogo_jumper(zombie)
		end
	end
	if armored_body_before and not zombie.armored_ball_used and not zombie.charmed
		and zombie.hp - zombie.armor_hp < armored_body_before
		and zombie.hp - zombie.armor_hp < zombie.body_max_hp / 2
		and zombie.x > self.board.left + IMP_THROW_MIN_COLUMN * self.board.cw then
		zombie.armored_ball_used, zombie.armored_ball_elapsed = true, 0
		if not zombie.smash_elapsed then zombie.state = "throw" end
	elseif Rules.throwing_gargantuars[zombie.kind] and not zombie.imp_thrown and not zombie.imp_throw_elapsed and not zombie.charmed
		and zombie.hp < zombie.max_hp / 2 and zombie.x > self.board.left + IMP_THROW_MIN_COLUMN * self.board.cw then
		-- 受伤时锁定投掷动作，小鬼留在背上直到动画的离手帧。
		zombie.imp_throw_elapsed = 0
		if not zombie.smash_elapsed then
			zombie.state = "throw"
		end
	elseif zombie.kind == "DrownGargantuar" and not zombie.trident_spent and not zombie.trident_giant_elapsed
		and not zombie.charmed and zombie.hp - zombie.armor_hp < (zombie.body_max_hp + 1) // 2 then
		-- 持戟时本体韧性低于阈值即排队，砸击中的巨人到动画退出点再开始投掷。
		zombie.trident_giant_elapsed = 0
		if not zombie.smash_elapsed then
			zombie.state = "throw"
		end
	end
	if zombie.kind == Rules.zombie_gift.land then
		local max_hp, armor = zombie_health(self, Rules.zombies[zombie.kind])
		if zombie.armor_hp == zombie.armor2_hp
			or (zombie.hp - zombie.armor_hp) * 3 < max_hp - armor then
			kill_zombie(self, zombie, reason or "hit")
			return true
		end
	end
	if next_doll and first_armor > 0 and zombie.armor_hp == zombie.armor2_hp then
		-- 套娃脱甲后换形。沿用实体 id 和波次，单发穿透与波次计数不会多记一只。
		local def = Rules.zombies[next_doll]
		if zombie.in_water and def.water_form then
			next_doll = def.water_form
			def = Rules.zombies[next_doll]
		end
		zombie.kind = next_doll
		zombie.hp, zombie.armor_hp, zombie.armor2_hp = zombie_health(self, def)
		zombie.max_hp = zombie.hp
		zombie.body_max_hp = zombie.hp - zombie.armor_hp
		zombie.headless = nil
		zombie.metal = def.metal == true
	end
	if not impact and reason ~= "melon_splash" and reason ~= "winter_melon" and reason ~= "kelp" then
		emit(self, { type = "hit", kind = zombie.kind, x = zombie.x, y = zombie.y })
	end
	return false
end

function World:knockback_zombie(zombie, distance)
	local board = self.board
	local unit = board.cw / 1.35
	local limit = board:col_center(board.cols) + Rules.zombie_knockback_right_margin * unit
	if zombie.kind ~= "SuperGargantuar" and zombie.x <= limit then
		zombie.x = math.min(limit, zombie.x + distance * unit)
	end
end

function World:hit_iron_pea(zombie, shot)
	-- 铁豆先把目标剩余的二类防具韧性计入弹伤，再按目标阵营击退。
	damage_zombie(self, zombie, shot.dmg + zombie.armor2_hp, "zombie_damage", false, shot)
	self:knockback_zombie(zombie, (zombie.charmed and -1 or 1) * Rules.iron_pea.knockback)
end

local function damage_fume(self, zombie, amount, reason)
	-- 贯穿喷击分别伤害二类防具和其后的护甲或本体。
	if zombie.armor2_hp > 0 then
		reduce_zombie_hp(zombie, math.min(World.zombie_damage_after_armor(zombie, amount), zombie.armor2_hp))
	end
	damage_zombie(self, zombie, amount, reason or "fume", true)
end

function World:apply_kelp(zombie, seconds)
	local def = Rules.zombies[zombie.kind]
	local col = math.floor((zombie.x - self.board.left) / self.board.cw) + 1
	if def.leader or not (zombie.in_water or self.board:is_water(zombie.row, col)) then
		return
	end
	zombie.kelp_until = math.max(self.time, zombie.kelp_until or self.time) + seconds
	local hits = zombie.kelp_hits or 0
	zombie.kelp_hits = hits + 1
	-- 水草按命中前的层数结算，伤害基数不包含二类防具。
	if hits >= 6 then
		local upper = zombie.max_hp - math.floor((def.armor2 or 0) * (self.level.hp_mult or 1))
		damage_fume(self, zombie, upper // 100, "kelp")
		if hits >= 30 and zombie.state ~= "die" then
			damage_fume(self, zombie, upper, "kelp")
		end
	end
end

function World:hit_kelp(projectile, zombie)
	if not damage_zombie(self, zombie, projectile.dmg, "kelp", false, projectile) then
		self:apply_kelp(zombie, 2)
	end
end

-- 寒冷：移动与攻击速度都减半，持续 10s（客户端 0 级寒冷 coldSpeed = 0.5）。
local COLD_SPEED = 0.5
local FREEZE_TIME = 4
local FREEZE_CAP_START = 100
local FREEZE_CAP_STEP = 100
local FREEZE_CAP_MAX = 1000
local ICE_PEA_FREEZE_VALUE = 10
local MELON_RADIUS = 1.5
local THROW_GRAVITY = 9.81 * 1.5 / 1.35 -- Unity 重力换算成格/秒²。

local function pogo_armed(zombie)
	return POGO_ZOMBIES[zombie.kind] and zombie.metal
end

local function can_butter(zombie)
	return not (zombie.headless or pogo_armed(zombie) or zombie.underground or zombie.bungi_timer or zombie.scholar_roar_left
		or zombie.kind == "CherryPaperZ95" and zombie.paper_roar_left
		or zombie.state == "thrown" or zombie.state == "land" or zombie.pole_jump_time
		or zombie.kind == "MachineNutZombie" or zombie.kind == "IronGargantuar" or Rules.zombies[zombie.kind].ice_rider)
end

local function thaw_zombie(zombie)
	-- 冻结值由冰块解除时清零，单独解除寒冷时保留积累。
	if (zombie.freeze_timer or 0) > 0 then
		zombie.freeze_value = 0
	end
	zombie.freeze_timer = 0
	zombie.slow_timer = 0
	zombie.cold = false
end

local function freeze_zombie(self, zombie, seconds, level)
	if POGO_ZOMBIES[zombie.kind] and (zombie.metal or zombie.headless) then
		apply_cold(zombie, 15)
		return
	end
	if zombie.state == "die" or zombie.underground and not zombie.miner_phase or zombie.scholar_roar_left
		or zombie.kind == "CherryPaperZ95" and zombie.paper_roar_left
		or Rules.zombies[zombie.kind].ice_rider or zombie.kind == "KirovZombie"
		or zombie.kind == "IronGargantuar" or zombie.kind == "MiniSnowMonster"
		or (level or 0) < 1 and Rules.deep_cold_zombies[zombie.kind]
		or pogo_armed(zombie) or (BALLOON_GROUND_ARMOR[zombie.kind] ~= nil and zombie.flying) then
		return
	end
	if zombie.state == "thrown" or zombie.pole_jump_time or zombie.whale_jump then
		apply_cold(zombie, COLD_TIME, nil, level)
		return
	end
	local duration = seconds or FREEZE_TIME
	if zombie.kind == "SuperGargantuar" then duration = duration / 2 end
	zombie.freeze_timer = math.max(zombie.freeze_timer or 0, duration)
	apply_cold(zombie, duration + COLD_TIME, nil, level)
	emit(self, { type = "freeze", kind = zombie.kind, row = zombie.row, x = zombie.x, y = zombie.y })
end

-- 冻结值：每次达到上限触发 4s 冻结，随后上限 +100（最高 1000）。
-- 已冻结时仍累计，解冻时清零，期间不会再次触发。
local function add_freeze_value(self, zombie, amount, level)
	if not zombie or zombie.state == "die" or Rules.zombies[zombie.kind].ice_rider or zombie.kind == "IronGargantuar" then
		return
	end
	if zombie.underground or zombie.kind == "KirovZombie" or pogo_armed(zombie)
		or (BALLOON_GROUND_ARMOR[zombie.kind] ~= nil and zombie.flying) then
		return
	end
	zombie.freeze_cap = zombie.freeze_cap or FREEZE_CAP_START
	zombie.freeze_value = (zombie.freeze_value or 0) + amount
	if zombie.freeze_value >= zombie.freeze_cap and (zombie.freeze_timer or 0) == 0 then
		zombie.freeze_value = 0
		zombie.freeze_cap = math.min(FREEZE_CAP_MAX, zombie.freeze_cap + FREEZE_CAP_STEP)
		freeze_zombie(self, zombie, FREEZE_TIME, level)
	end
end

-- 冰豆对冻结目标造成 4 倍伤害（客户端图鉴「对冻住的僵尸造成4倍伤害」）。
local function projectile_damage(p, zombie)
	if p.kind == "snow" and (zombie.freeze_timer or 0) > 0 then
		return p.dmg * 4
	end
	return p.dmg
end

local function charm_zombie(self, zombie)
	if not zombie or zombie.underground or zombie.state == "die" or zombie.charmed or zombie.kirov_crash_at
		or zombie.kind == "IronGargantuar" or zombie.kind == "SuperGargantuar" then
		return false
	end
	zombie.charmed = true
	zombie.state = zombie.pole_jump_time and "vault" or "walk"
	zombie.anim = "walk"
	zombie.smash_elapsed = nil
	zombie.bite_clip_time = nil
	zombie.catapult_target, zombie.catapult_clip, zombie.catapult_time = nil, nil, nil
	zombie.catapult_walk_tail = nil
	zombie.trident_delay, zombie.trident_throw_time = nil, nil
	zombie.trident_giant_elapsed = nil
	zombie.big_jump_left, zombie.big_jump_vy, zombie.big_jump_height = nil, nil, nil
	zombie.imp_height, zombie.imp_vx, zombie.imp_vy, zombie.imp_land_left, zombie.imp_throw_elapsed = nil, nil, nil, nil, nil
	-- 魅惑清除阵营提供的护甲和红温，寒冷与冻结仍按原计时结束。
	zombie.bucket_paper_armor, zombie.red_heat = nil, nil
	zombie.hp = math.max(zombie.hp, 1)
	emit(self, { type = "charm", kind = zombie.kind, row = zombie.row, x = zombie.x, y = zombie.y })
	return true
end

local function hostile(zombie)
	return zombie.state ~= "die" and not zombie.charmed and not zombie.kirov_crash_at
end

function World.bite_clip(before, advance, length, events)
	local age = before + advance
	local bites = 0
	for _, event in ipairs(events) do
		bites = bites + (math.floor((age - event + 1e-9) / length) - math.floor((before - event + 1e-9) / length))
	end
	return age % length, bites
end

function World:zombie_animation_rate(zombie)
	local origin = zombie.bite_speed or zombie.gatling_speed or 1
	local kelp = (zombie.kelp_until or 0) > self.time and 0.5 or 1
	local multiplier = self.level.speed_mult or 1
	local speed = origin * multiplier
	if multiplier ~= 0 and not self.iz and Rules.zombie_walk[zombie.kind] then
		-- 难度加值在选定出生步态之后才写入初始动画速率。
		speed = speed + (Rules.zombie_difficulty_speed[self.level.difficulty] or 0)
	end
	if zombie.jackbox_rage then speed = speed * 2 end
	return speed * kelp
end

function World:animated_bites(zombie, timing, dt)
	local rate = zombie.paper_angry and timing.angry_rate or timing.rate
	if zombie.bite_speed or zombie.gatling_speed then
		rate = rate * self:zombie_animation_rate(zombie)
	end
	local time, bites = World.bite_clip(zombie.bite_clip_time or 0, dt * rate, timing.length, timing.events)
	zombie.bite_clip_time = time
	return bites
end

local function update_snorkel(self, zombie, attacking, dt)
	if not snorkel_in_water(self, zombie) then
		zombie.snorkel_phase, zombie.snorkel_time, zombie.snorkel_exposed = nil, nil, nil
		return nil
	end
	local phase = zombie.snorkel_phase
	if not phase then
		if attacking then
			zombie.snorkel_phase, zombie.snorkel_time = "uptoeat", 0
		end
	elseif phase == "uptoeat" then
		local age = zombie.snorkel_time + dt * 0.75
		if age + 1e-9 >= 50 / 60 then
			zombie.snorkel_phase, zombie.snorkel_time = attacking and "eat" or "backtoswim", 0
			if attacking then
				zombie.snorkel_exposed = true
			end
		else
			zombie.snorkel_time = age
		end
	elseif phase == "backtoswim" then
		local age = zombie.snorkel_time + dt * 0.75
		local exit = attacking and 0.99367386 or 0.94539380
		if age + 1e-9 >= (51 / 60) * exit then
			zombie.snorkel_phase = attacking and "uptoeat" or nil
			zombie.snorkel_time = attacking and 0 or nil
			if not attacking then
				zombie.snorkel_exposed = nil
			end
		else
			zombie.snorkel_time = age
		end
	elseif not attacking then
		zombie.snorkel_phase, zombie.snorkel_time = "backtoswim", 0
	else
		-- eat 每个循环只在两个 PlayEatSound 事件上结算啃咬。
		local time, bites = World.bite_clip(zombie.snorkel_time, dt * 1.5, 2, Rules.snorkel_bites)
		zombie.snorkel_time = time
		return bites
	end
	return 0
end

local function flat_target(self, zombie, air_target, charmed)
	return (zombie.charmed == true) == (charmed == true)
		and zombie.state ~= "die" and not zombie.kirov_crash_at
		and zombie.state ~= "thrown" and not zombie.underground and not zombie.whale_jump
		and (air_target or not zombie.flying and not zombie.squash_launch_vy and not zombie.pole_jump_time)
		and not submerged(self, zombie)
end

local function boxes_overlap(cx, cy, half_width, half_height, x, y, target_half_width, target_half_height)
	return math.abs(cx - x) <= half_width + target_half_width
		and math.abs(cy - y) <= half_height + target_half_height
end

local function circle_overlaps_box(x, y, units_per_x, units_per_y, radius_sq, cx, cy, half_width, half_height)
	local dx = math.max(0, math.abs(cx - x) - half_width) * units_per_x
	local dy = math.max(0, math.abs(cy - y) - half_height) * units_per_y
	return dx * dx + dy * dy <= radius_sq
end

do
	local timing = Rules.squash

	local function squash_target(self, zombie, row, dives, allows_rising_miner)
		return zombie.row == row and hostile(zombie) and not zombie.flying
			and (not zombie.underground or allows_rising_miner and zombie.miner_phase == "rise")
			and not zombie.big_jump_vy and not zombie.pole_jump_time
			and not zombie.bungi_timer and not zombie.whale_jump and zombie.state ~= "thrown"
			and zombie.kind ~= "ZombieBoss" and zombie.kind ~= "ZombieBoss2"
			and (dives or not submerged(self, zombie))
	end

	local function squash_damage(self, zombie, amount)
		-- 压扁阈值只计本体和一类护甲。达到阈值时按 NormalAll 分别结算两套血池。
		local reduced = World.zombie_damage_after_armor(zombie, amount)
		if zombie.jackbox_open_left or World.paper_body_protected(zombie) then
			damage_zombie(self, zombie, amount, "squash")
		elseif zombie.hp - zombie.armor2_hp < reduced then
			kill_zombie(self, zombie, "squash")
		else
			reduce_zombie_hp(zombie, math.min(reduced, zombie.armor2_hp))
			damage_zombie(self, zombie, amount, "squash", true)
		end
	end

	local function squash_nut_contact(self, zombie, row, x, y, ux, uy)
		return squash_target(self, zombie, row, false)
			and circle_overlaps_box(x, y, 1 / ux, 1 / uy, timing.nut_radius ^ 2, self:zombie_collision_box(zombie))
	end

	local function squash_impact(self, plant, x, y, row, amount)
		emit(self, { type = "squash", kind = plant.kind, row = row, x = x, y = self.board:row_bottom(row) })
		local board = self.board
		local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
		local launches = plant.kind == "SquashNut"
		for i = 1, #self.zombies do
			local zombie = self.zombies[i]
			local contact
			if launches then
				contact = squash_nut_contact(self, zombie, row, x, y, ux, uy)
			else
				contact = squash_target(self, zombie, row, true, true)
					and boxes_overlap(x, y, timing.hit_half_width * ux, timing.hit_half_height * uy,
						self:zombie_collision_box(zombie))
			end
			if contact then
				squash_damage(self, zombie, amount)
				local def = Rules.zombies[zombie.kind]
				if launches and hostile(zombie) and not zombie.squash_launch_vy and not def.vehicle and not def.leader then
					local giant = Rules.throwing_gargantuars[zombie.kind] or zombie.kind == "IronGargantuar"
					zombie.squash_launch_vy = giant and 1.5 or 3.5
					zombie.squash_launch_height = 0
					zombie.ladder_climb_left = nil
				end
			end
		end
	end

	local function detach_squash(self, plant)
		local key = plant.col * 100 + plant.row
		local below, above = plant.on, plant.occupant
		if below then
			below.occupant = above
		end
		if above then
			above.on = below
		end
		if self.grid[key] == plant then
			self.grid[key] = below
		end
		plant.on, plant.occupant = nil, nil
	end

	function World:update_squash(plant, def, physics_steps)
		local board = self.board
		local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
		local started = plant.squash_started
		if not started then
			if physics_steps == 0 then return end
			local x = plant.x + timing.search_offset * ux
			local y = board:physics_y(plant.x, plant.y)
			local nearest, distance = nil, math.huge
			for _, zombie in ipairs(self.zombies) do
				local dx = math.abs(zombie.x - plant.x)
				if dx < distance and squash_target(self, zombie, plant.row, true)
					and boxes_overlap(x, y, timing.search_half_extent * ux, timing.search_half_extent * uy,
						self:zombie_collision_box(zombie)) then
					nearest, distance = zombie, dx
				end
			end
			if nearest then
				plant.squash_started, plant.squash_target, plant.squash_target_x = self.time, nearest, nearest.x
			end
			return
		end

		local elapsed = self.time - started
		if not plant.squash_flight and elapsed + 1e-9 >= timing.look + timing.takeoff then
			local zombie = plant.squash_target
			local x, row = plant.squash_target_x, plant.row
			local shadow_y = board:physics_y(plant.x, plant.y)
			if zombie.state ~= "die" or (zombie.die_timer or 0) > 0 then
				-- 用观察开始和起跳两次采样估计目标再走半秒的位置。
				x = zombie.x + (zombie.x - x) * 0.5 / elapsed
				row = zombie.row
				shadow_y = board:physics_y(zombie.x, board:zombie_shadow_y(zombie))
					- (zombie.squash_launch_height or 0) * uy
			end
			local y = board:row_bottom(row)
			local dx, dy = (x - plant.x) / ux, (plant.y - y) / ux + timing.jump_height
			plant.squash_flight = {
				x = x, y = y, row = row, hit_y = shadow_y - timing.jump_height * uy,
				duration = math.max(1 / 60, math.min(2, math.sqrt(dx * dx + dy * dy)) / 8),
			}
			plant.squash_target, plant.squash_target_x = nil, nil
			detach_squash(self, plant)
		end

		local pop_age = elapsed - timing.look - timing.pop
		local flight = plant.squash_flight
		if flight and not flight.hit and pop_age + 1e-9 >= timing.hit then
			flight.hit = true
			squash_impact(self, plant, flight.x, flight.hit_y, flight.row, def.explode or 1800)
		end
		if pop_age + 1e-9 >= timing.finish then
			self:remove_plant(plant)
		end
	end

	function World:update_squash_nut(plant, def, physics_steps)
		local board = self.board
		if plant.squash_started then
			local age = self.time - plant.squash_started
			if age + 1e-9 < timing.nut_finish then
				if age + 1e-9 >= timing.nut_hit then
					if plant.squash_airborne then
						plant.squash_airborne = nil
						squash_impact(self, plant, plant.x, board:physics_y(plant.x, plant.y), plant.row, def.dmg)
					end
				elseif age + 1e-9 >= timing.nut_takeoff then
					plant.squash_airborne = true
				end
				return
			end
			plant.squash_started = nil
		end
		if physics_steps == 0 then return end
		local y = board:physics_y(plant.x, plant.y)
		local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
		for _, zombie in ipairs(self.zombies) do
			if squash_nut_contact(self, zombie, plant.row, plant.x, y, ux, uy) then
				plant.squash_started = self.time
				break
			end
		end
	end
end

local function in_circle(self, plant, zombie, radius)
	local dx = (zombie.x - plant.x) / self.board.cw
	local dy = (zombie.y - plant.y) / self.board.ch
	return dx * dx + dy * dy <= radius * radius
end

function World:blast_plant_ice(blast, x, y, row, damage)
	if not next(self.plant_ice) then return end
	local board = self.board
	local radius_sq = blast.radius and blast.radius ^ 2
	local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
	if radius_sq then
		-- 原版爆圈碰撞按世界坐标查询，斜坡高度与冰块的碰撞框都参与判断。
		x = x + (blast.offset_x or 0) / ux
		y = board:physics_y(x, y) - (blast.height or 0) / uy
	end
	local gap = blast.row_gap or board.rows
	for r = math.max(1, row - gap), math.min(board.rows, row + gap) do
		for col = 1, board.cols do
			local ice = self.plant_ice[col * 100 + r]
			if ice then
				local hit = true
				if radius_sq then
					local cx, cy, hw, hh = self:plant_collision_box(ice, nil, Rules.plant_ice.box)
					hit = circle_overlaps_box(x, y, ux, uy, radius_sq, cx, cy, hw, hh)
				end
				if hit then self:damage_plant_ice(ice, damage) end
			end
		end
	end
end

do
	local function mine_target(plant, zombie)
		return zombie.row == plant.row and hostile(zombie) and not zombie.flying and zombie.state ~= "thrown"
	end

	function World:mine_touched(plant, trigger_box)
		local x, y, half_width, half_height = self:plant_collision_box(plant, nil, trigger_box)
		for _, zombie in ipairs(self.zombies) do
			if mine_target(plant, zombie) and not zombie.headless and not zombie.pole_jump_time
				and (not pogo_armed(zombie) or zombie.big_jump_vy)
				and (not Rules.pole_vault.kinds[zombie.kind] or zombie.vaulted or zombie.vault_blocked)
				and boxes_overlap(x, y, half_width, half_height, self:zombie_collision_box(zombie)) then
				return true
			end
		end
		return false
	end

	function World:mine_blast(plant, damage)
		emit(self, { type = "mine", kind = plant.kind, row = plant.row, x = plant.x, y = plant.y })
		local board = self.board
		local units_per_x, units_per_y = 1.35 / board.cw, board:unity_row_height() / board.ch
		local y = board:physics_y(plant.x, plant.y)
		for index = 1, #self.zombies do
			local zombie = self.zombies[index]
			if mine_target(plant, zombie) and circle_overlaps_box(plant.x, y, units_per_x, units_per_y,
				Rules.mine.blast_radius ^ 2, self:zombie_collision_box(zombie)) then
				damage_zombie(self, zombie, damage, "mine")
			end
		end
	end
end

function World:detonate_mine(plant, reason, keep_occupant)
	local def = Rules.plants[plant.kind]
	local damage = plant.kind == "PeaMine" and 60 * def.dmg or def.explode
	-- 先移除雷，爆炸引发的其他亡语就不会再次结算这株雷。
	self:remove_plant(plant, reason, keep_occupant)
	self:mine_blast(plant, damage)
end

local function apply_red_heat(zombie)
	thaw_zombie(zombie)
	zombie.red_heat = true
end

function World:spread_red_heat(source)
	emit(self, { type = "explode", x = source.x, y = source.y })
	local radius = Rules.red_heat.radius
	local y = source.y - Rules.red_heat.center_above_foot * self.board.ch / self.board:unity_row_height()
	for i = 1, #self.zombies do
		local target = self.zombies[i]
		if hostile(target) and not target.flying and not target.underground and not target.bungi_timer then
			-- 爆发查找与碰撞体重叠的目标，贴近的邻行僵尸也可能被波及。
			local distance_sq = self:zombie_body_distance_sq(source.x, y, target)
			if (distance_sq and distance_sq <= radius ^ 2)
				or (not distance_sq and in_circle(self, source, target, radius / 1.35)) then
				-- 已经红温的目标会放大爆发伤害，幸存的目标在扣血后才承接红温。
				damage_zombie(self, target, 100, "red_heat", true)
				if target.state ~= "die" then
					apply_red_heat(target)
				end
			end
		end
	end
end

local function lob_target(zombie, search, charmed)
	-- 投手不再瞄准濒死僵尸，已飞出的投掷物仍检查同一个碰撞体。
	return (zombie.charmed == true) == (charmed == true)
		and zombie.state ~= "die" and not zombie.kirov_crash_at
		and (not search or not zombie.headless and zombie.state ~= "thrown"
		and zombie.kind ~= "ZombieBoss" and zombie.kind ~= "ZombieBoss2" and zombie.kind ~= "GoldBungiZombie")
		and not zombie.flying and not zombie.underground
		and not zombie.big_jump_vy and not zombie.bungi_timer and not zombie.whale_jump and not zombie.pole_jump_time
end

function World:can_hammer()
	return self.hammer_ready_at ~= nil and not self.hammer_strike
		and self.state == "playing" and self.time + 1e-9 >= self.hammer_ready_at
end

function World:hammer(x, y)
	if not self:can_hammer()
		or not math.tointeger(x) or not math.tointeger(y) or not self.board:cell_at(x, y) then
		return false
	end
	self.hammer_strike = { x = x, y = y, at = self.time + Rules.hammer.windup }
	return true
end

function World:zombie_body_distance_sq(x, y, zombie)
	local board = self.board
	local box = Rules.zombie_body_boxes[zombie.kind]
	if not box then return nil end
	-- 对齐 Lua 的脚底锚点和骨架绘制比例，再用原版草坪的横纵格距计算圆与矩形的距离。
	local scale = board.ch / config.entity.base_cell_h
	local unit = config.entity.zombie_h * scale / box[6]
	local cx = zombie.x + box[1] * unit * (zombie.flip and -1 or 1)
	local cy = zombie.y - (box[2] - box[5]) * unit - (zombie.flying and 26 * scale or 0)
	local dx = math.max(0, math.abs(x - cx) - box[3] * unit / 2) * 1.35 / board.cw
	local dy = math.max(0, math.abs(y - cy) - box[4] * unit / 2) * board:unity_row_height() / board.ch
	return dx * dx + dy * dy
end

local function roof_shadow_target(board, zombie)
	local y = zombie.garlic_shift and board:row_bottom(zombie.row) or zombie.y
	return board:physics_y(zombie.x, y) - board:roof_zombie_lift()
end

do
	local function snorkel_body(self, zombie)
		local body = Rules.snorkel_body
		if not snorkel_in_water(self, zombie) then return body.x, body.rest[1], body.width, body.rest[2] end
		local phase = zombie.snorkel_phase
		local box, from = body.rest
		local duration
		if phase == "eat" or not phase and zombie.snorkel_exposed then
			box = body.eat
		elseif not phase then
			box = body.swim
		elseif phase == "uptoeat" and not zombie.snorkel_exposed then
			from, duration = body.swim, body.rise_blend
		elseif phase == "backtoswim" and zombie.snorkel_exposed then
			from, duration = body.eat, body.dive_blend
		end
		if from then
			-- 两个过渡返回预制体默认框。阶段时钟按 0.75 倍推进。
			local mix = math.min(1, (zombie.snorkel_time or 0) / (0.75 * duration))
			return body.x, from[1] + (box[1] - from[1]) * mix,
				body.width, from[2] + (box[2] - from[2]) * mix
		end
		return body.x, box[1], body.width, box[2]
	end

	function World:lob_body_box(zombie)
		local rules, board = Rules.throw_lob, self.board
		local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
		local boxes = rules.shadow_boxes
		local bx, by, width, height
		if zombie.kind == "SnorkleZombie" then
			bx, by, width, height = snorkel_body(self, zombie)
		else
			local box = boxes[zombie.kind] or boxes.NormalZombie
			bx, by, width, height = box[1], box[2], box[3], box[4]
		end
		local x = zombie.x + bx * ux * ((zombie.flip or zombie.charmed) and -1 or 1)
		local lift = (zombie.squash_launch_height or 0) + (zombie.big_jump_height or 0) + (zombie.imp_height or 0)
		local y = board:zombie_shadow_y(zombie) - (by + lift) * uy
		return x, y, width * ux, height * uy
	end
end

function World:zombie_collision_box(zombie)
	-- 接触查询采用物理高度，范围用半宽和半高表示。
	local x, y, width, height = self:lob_body_box(zombie)
	return x, self.board:physics_y(zombie.x, y), width / 2, height / 2
end

do
	local function lava_damage_plant(self, plant, damage)
		damage_plant(self, plant, damage, "lava")
		if plant.hp <= 0 then
			-- 沙滩上的植株失去花盆后可以留在地面，下次结算才开始承伤。
			self:remove_plant(plant, "lava", plant.layer == "Pot")
		end
	end

	local function lava_affects_plant(plant)
		local def = Rules.plants[plant.kind]
		return not plant._removed and plant.layer ~= "Fly" and not def.fire_plant
	end

	local function lava_damage_stack(self, top, spec)
		local plant = top
		while plant do
			if plant.layer == "Pot" and lava_affects_plant(plant) then
				if plant.kind ~= "NutPot" then lava_damage_plant(self, plant, spec.pot_damage) end
				return
			end
			plant = plant.on
		end
		while top do
			local below = top.on
			if lava_affects_plant(top) then lava_damage_plant(self, top, spec.plant_damage) end
			top = below
		end
	end

	local function lava_ground_target(self, zombie)
		return zombie.state ~= "die" and not zombie.flying and not zombie.underground
			and zombie.state ~= "thrown" and not zombie.big_jump_vy and not zombie.pole_jump_time
			and not zombie.whale_jump and not zombie.bungi_timer and not zombie.squash_launch_vy
			and not submerged(self, zombie) and zombie.miner_phase ~= "rise"
			and zombie.kind ~= "ZombieBoss" and zombie.kind ~= "ZombieBoss2"
	end

	function World:update_lava()
		local board, spec = self.board, Rules.lava_beach
		self.lava_due = self.time + spec.interval
		local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
		for _, cell in ipairs(self.level.lava_cells) do
			lava_damage_stack(self, self:plant_at(cell.col, cell.row), spec)
			local x = board:col_center(cell.col)
			local y = board:physics_y(x, board:row_bottom(cell.row)) - spec.center_height / uy
			-- 熔岩的圆形查询同时命中原阵营和魅惑僵尸，再按行和落地状态判定。
			for i = 1, #self.zombies do
				local zombie = self.zombies[i]
				if zombie.row == cell.row and lava_ground_target(self, zombie)
					and circle_overlaps_box(x, y, ux, uy, spec.radius ^ 2, self:zombie_collision_box(zombie)) then
					damage_zombie(self, zombie, spec.zombie_damage, "lava", true)
				end
			end
		end
	end
end

function World:hammer_overlaps(strike, zombie)
	local distance_sq = self:zombie_body_distance_sq(strike.x, strike.y, zombie)
	if distance_sq then
		local radius = Rules.hammer.radius
		if self.god then radius = self.god:hammer_radius() end
		return distance_sq <= radius ^ 2
	end
	return in_circle(self, { x = strike.x, y = strike.y + self.board.ch * 0.45 }, zombie, 100 / 135)
end

function World:resolve_hammer()
	local strike = self.hammer_strike
	self.hammer_strike = nil
	local x, y = strike.x, strike.y
	emit(self, { type = "hammer", x = x, y = y })
	local hit_any = false
	-- 只结算落锤瞬间在场的目标，避免把同一次锤击生成的盲盒产物也打掉。
	for index = 1, #self.zombies do
		local zombie = self.zombies[index]
		if hostile(zombie) and not zombie.underground and self:hammer_overlaps(strike, zombie) then
			hit_any = true
			self.hammer_ready_at = self.time + (self.god and self.god:hammer_cooldown()
				or Rules.hammer.cooldown)
			local def = Rules.zombies[zombie.kind]
			if zombie.kind == "KirovZombie" or zombie.bungi_timer then
				kill_zombie(self, zombie, "hammer")
			elseif zombie.flying and BALLOON_GROUND_ARMOR[zombie.kind] == nil then
				reduce_zombie_hp(zombie, zombie.armor_hp)
				zombie.flying = false
				local col = self.board:cell_at(zombie.x, zombie.y - 1)
				if col and self.board:is_water(zombie.row, col) then
					kill_zombie(self, zombie, "drown")
				end
			else
				local amount = def.leader and 5000 or 1000000
				if self.god then amount = self.god:hammer_damage(amount) end
				if Rules.doll_next[zombie.kind] and zombie.armor_hp > zombie.armor2_hp then
					amount = math.min(amount, zombie.armor_hp - zombie.armor2_hp)
				end
				damage_zombie(self, zombie, amount, "hammer")
			end
		end
	end
	if hit_any and self.god then
		self.god:on_hammer_hit(x, y)
	end
end

local function zombies_in_rect(self, x, y, rx, ry)
	local out = {}
	for _, z in ipairs(self.zombies) do
		if hostile(z) and math.abs(z.x - x) <= rx and math.abs(z.y - y) <= ry then
			out[#out + 1] = z
		end
	end
	return out
end

local function zombies_in_row(self, row, include_punctured_drivers)
	local out = {}
	for _, z in ipairs(self.zombies) do
		if z.row == row and (hostile(z) or (include_punctured_drivers and z.driver_puncture_at and not z.charmed)) then
			out[#out + 1] = z
		end
	end
	return out
end

local function nearest_in_row(self, row, min_x, max_x, skip_headless)
	local best
	for _, z in ipairs(self.zombies) do
		if hostile(z) and z.row == row
			and (not skip_headless or not z.headless)
			and z.x >= (min_x or -math.huge) and z.x <= (max_x or math.huge) then
			if not best or z.x < best.x then
				best = z
			end
		end
	end
	return best
end

-- 射手索敌：只认前方同一行的敌对目标（允许半个格的贴身容差）；
-- 飞行僵尸只有带 air_target 的植物能打，否则豌豆会对着气球空放。
local function flat_range(self, x, def, range, air)
	if self.level.roof_rules and not Rules.pea_shot_frames[def.id] and def.id ~= "ThreePeater"
		and self.board:roof_land_height(x) < 0 then
		local cap = air and 1.5 or def.id == "SmallPuff" and 1 or 1.2
		return math.min(range or math.huge, cap)
	end
	return range
end

local function target_in_row(self, row, x, def, min_x)
	min_x = min_x or x - self.board.cw * 0.2
	local sight = flat_range(self, x, def, def.sight_cells or def.range_cells, false)
	local max_x = sight and x + self.board.cw * sight or self.board.right + 80
	for _, z in ipairs(self.zombies) do
		if z.row == row and z.x >= min_x and z.x <= max_x and flat_target(self, z, def.air_target) then
			return true
		end
	end
	return false
end

function World:pea_has_target(plant, def, row_gap)
	-- 平射和投手的默认右边界来自同一块棋盘。
	local max_x = self:thrower_vision_x()
	local sight = flat_range(self, plant.x, def, def.sight_cells or def.range_cells, false)
	if sight then
		max_x = math.min(max_x, plant.x + self.board.cw * sight)
	end
	for _, zombie in ipairs(self.zombies) do
		if math.abs(zombie.row - plant.row) <= (row_gap or 0) and zombie.x < max_x
			and (def.projectile == "split" or zombie.x > plant.x)
			and flat_target(self, zombie, def.air_target) then
			return true
		end
	end
	return false
end

local function target_anywhere(self, def)
	for _, z in ipairs(self.zombies) do
		if flat_target(self, z, def.air_target) then
			return true
		end
	end
	return false
end

-- 一次性植物的额外效果：冻结/魅惑/产阳光。targets 是主效果命中的僵尸表。
function World:apply_instant_extra(plant, def, targets)
	for _, extra in ipairs(def.extra or {}) do
		if extra == "freeze" then
			if def.effect == "global" then
				for _, z in ipairs(self.zombies) do
					if hostile(z) then
						freeze_zombie(self, z, 4)
					end
				end
			else
				for _, z in ipairs(targets or {}) do
					freeze_zombie(self, z, 4)
				end
			end
		elseif extra == "charm" then
			for _, z in ipairs(targets or {}) do
				charm_zombie(self, z)
			end
		elseif extra == "sun" then
			self:spawn_plant_sun(plant, def.sun)
		end
	end
end

local function apply_bowling_element(self, kind, row)
	for _, ball in ipairs(self.rolling_balls) do
		if kind == "ice" or ball.row == row then
			ball.life = 0
		end
	end
	for _, plant in ipairs(self.plants) do
		if plant.kind == MACHINE_NUT and (kind == "ice" or plant.row == row)
			and not plant._removed and plant.machine_element ~= kind then
			plant.machine_element = kind
			heal_machine_nut(plant, 3000)
		end
	end
end

local function blow_field(self, include_charmed)
	if self.fog then
		Fog.blow(self.fog, self.time)
	end
	for _, z in ipairs(self.zombies) do
		if z.state ~= "die" and z.flying and not z.kirov_crash_at and (include_charmed or not z.charmed) then
			if z.kind == "BalloonZombie" then
				kill_zombie(self, z, "wind")
			elseif z.kind == "KirovZombie" then
				z.x = z.x + self.board.cw * (29.5 / 135)
			end
		end
	end
end

function World:clear_row_ice(row)
	self.ice_roads[row] = nil
	for col = 1, self.board.cols do
		local key = col * 100 + row
		local feature = self.features[key]
		if feature and feature.kind == "ice" then
			self.features[key] = nil
		end
	end
end

function World:jalapeno_fire(row, x, kind, damage)
	apply_bowling_element(self, "fire", row)
	-- 火线按存活对象遍历，三种冰车的待爆阶段也会直接触发死亡。
	for _, zombie in ipairs(zombies_in_row(self, row, true)) do
		thaw_zombie(zombie)
		if zombie.kind == "DriverZombie" or zombie.kind == "SuperDriver" or zombie.kind == "JacksonDriver" then
			kill_zombie(self, zombie, "row")
		elseif zombie.kind == "TallIceNutZombie" then
			-- 火线按寒冰高坚果僵尸的最大本体与一类防具总和的三分之一结算。
			damage_zombie(self, zombie, zombie.max_hp // 3, "row")
		elseif zombie.hp - zombie.armor_hp <= damage and not World.paper_body_protected(zombie)
			and zombie.kind ~= "SuperGargantuar" then
			kill_zombie(self, zombie, "ash")
		else
			damage_zombie(self, zombie, damage, "row")
		end
	end
	local y = self.board:row_bottom(row)
	self:blast_plant_ice(Rules.plant_ice.blasts.Jalapeno, x, y, row, damage)
	emit(self, { type = "explode", x = x, y = y })
	for key, ladder in pairs(self.ladders) do
		if ladder.row == row then self.ladders[key] = nil end
	end
	self:clear_row_ice(row)
	emit(self, { type = "instant", effect = "row", kind = kind, row = row, x = x, y = y })
end

function World:hit_ice_shroom(zombie)
	if not hostile(zombie) or zombie.underground and not zombie.miner_phase then
		return
	end
	if zombie.flying or zombie.big_jump_vy or zombie.bungi_timer then
		apply_cold(zombie, 15)
		return
	end
	if zombie.kind == "TallFireNutZombie" or zombie.kind == "ObsidianTallNutZombie" then
		-- 两种高坚果只有一类防具，按初始本体和防具的总韧性取三分之一。
		damage_zombie(self, zombie, zombie.max_hp // 3, "ice_shroom", true)
		return
	end
	if not zombie.underground then
		freeze_zombie(self, zombie, FREEZE_TIME)
	end
	-- 先施加寒冷，已有红温可在本次伤害结算前解除。
	damage_zombie(self, zombie, 20, "ice_shroom", true)
end

function World:trigger_instant(plant, def)
	if plant.kind == "Blover" then
		blow_field(self, false)
		self:remove_plant(plant)
		return
	elseif plant.kind == "Jalapeno" then
		self:jalapeno_fire(plant.row, plant.x, plant.kind, def.explode or 1800)
		self:remove_plant(plant)
		return
	end
	local effect = def.effect or "bomb"
	local doom = plant.kind == "DoomShroom"
	local portal_doom = plant.kind == "PortalDoom" and Rules.portal_doom
	local ice = plant.kind == "IceShroom"
	if ice then
		apply_bowling_element(self, "ice", plant.row)
	end
	local targets = {}
	local damage = def.explode or 1800
	if portal_doom then
		local board = self.board
		local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
		local y = board:physics_y(plant.x, plant.y) - portal_doom.height / uy
		for _, z in ipairs(self.zombies) do
			if hostile(z) and not z.underground and circle_overlaps_box(plant.x, y, ux, uy, portal_doom.radius ^ 2,
				self:zombie_collision_box(z)) then
				targets[#targets + 1] = z
			end
		end
	elseif doom then
		for _, z in ipairs(self.zombies) do
			if hostile(z) and in_circle(self, plant, z, 500 / 135) then
				targets[#targets + 1] = z
			end
		end
	elseif effect == "row" then
		targets = zombies_in_row(self, plant.row)
	elseif effect == "global" then
		for _, z in ipairs(self.zombies) do
			if hostile(z) then
				targets[#targets + 1] = z
			end
		end
	elseif effect == "freeze" then
		for _, z in ipairs(self.zombies) do
			if hostile(z) and not (ice and z.kind == "TallIceNutZombie") then
				targets[#targets + 1] = z
			end
		end
		damage = 0
	elseif effect == "charm" then
		targets = zombies_in_rect(self, plant.x, plant.y, self.board.cw * 1.5, self.board.ch * 1.5)
		damage = 0
	else
		-- bomb / mine / sun 都是本格 1.5 格矩形
		targets = zombies_in_rect(self, plant.x, plant.y, self.board.cw * 1.5, self.board.ch * 1.5)
		if effect == "mine" then
			targets = zombies_in_rect(self, plant.x, plant.y, self.board.cw * 0.6, self.board.ch * 0.6)
		end
	end

	for _, z in ipairs(targets) do
		if ice then
			self:hit_ice_shroom(z)
		elseif portal_doom then
			local rate = Rules.charred_hp_scale[self.level.difficulty]
			local hp = rate and z.hp - z.armor2_hp or z.hp - z.armor_hp
			if hp <= damage * (rate or 1) and z.kind ~= "SuperGargantuar" then
				kill_zombie(self, z, "ash")
			else
				damage_zombie(self, z, damage, "ash", true)
			end
			if z.state ~= "die" then
				if z.portal_left then
					z.portal_elapsed = z.portal_elapsed + portal_doom.elapsed
				else
					self:set_portaled(z, portal_doom.duration)
				end
			end
		elseif doom and z.hp - z.armor_hp <= damage and not World.paper_body_protected(z)
			and z.kind ~= "SuperGargantuar" then
			kill_zombie(self, z, "ash")
		elseif damage > 0 then
			damage_zombie(self, z, damage, effect)
		end
	end
	if effect == "freeze" and not ice then
		for _, z in ipairs(targets) do
			freeze_zombie(self, z, FREEZE_TIME)
		end
	elseif effect == "charm" then
		for _, z in ipairs(targets) do
			charm_zombie(self, z)
		end
	end
	self:apply_instant_extra(plant, def, targets)
	if effect == "sun" then
		self:spawn_plant_sun(plant, def.sun)
	end
	local ice_blast = Rules.plant_ice.blasts[plant.kind]
	if ice_blast then
		self:blast_plant_ice(ice_blast, plant.x, plant.y, plant.row, damage)
	end
	if effect ~= "freeze" and effect ~= "charm" then
		emit(self, { type = "explode", x = plant.x, y = plant.y })
	end
	for key, ladder in pairs(self.ladders) do
		if ((doom or portal_doom) and in_circle(self, plant, ladder, 500 / 135))
			or (effect == "row" and plant.row == ladder.row)
			or (not doom and not portal_doom and (effect == "global" or
				effect == "bomb" and math.abs(ladder.col - plant.col) <= 1 and math.abs(ladder.row - plant.row) <= 1)) then
			self.ladders[key] = nil
		end
	end
	-- 原版毁灭菇留弹坑；火爆辣椒清掉整行冰道。
	if doom or portal_doom then
		local water = self.board:is_water(plant.row, plant.col)
		if not water then
			self:set_feature(plant.col, plant.row, "crater", 180)
			emit(self, { type = "crater", col = plant.col, row = plant.row })
		end
		-- 从顶层移除，避免先删底座时留下悬空植物。
		local same_tile = self:plant_at(plant.col, plant.row)
		while same_tile and same_tile.lily_crop ~= "DoomShroom" do
			self:remove_plant(same_tile)
			same_tile = self:plant_at(plant.col, plant.row)
		end
		if doom and water and self.level.adventure and not same_tile then
			local lily = self:place_preplant { id = "LilyPad", col = plant.col, row = plant.row }
			self:dye_lily(lily, "DoomShroom")
		end
	elseif effect == "row" then
		self:clear_row_ice(plant.row)
	end
	emit(self, { type = "instant", effect = effect, kind = plant.kind, row = plant.row, x = plant.x, y = plant.y })
	self:remove_plant(plant)
end

-- 原版体系机制①：把樱桃炸弹放到大多数植物上融合时跳过引信，立即结算一次爆炸。
-- 向日葵（阳光炸弹）和毁灭菇（毁灭樱桃）除外；爆炸只清僵尸，不动融合产物本身。
function World:cherry_fusion_blast(plant, base_kind)
	if base_kind == "SunFlower" or base_kind == "DoomShroom" then
		return
	end
	local def = Rules.plants.CherryBomb
	local damage = def.explode or 1800
	for _, z in ipairs(zombies_in_rect(self, plant.x, plant.y, self.board.cw * 1.5, self.board.ch * 1.5)) do
		damage_zombie(self, z, damage, "bomb")
	end
	local ice_blast = Rules.plant_ice.blasts.CherryBomb
	if ice_blast then
		self:blast_plant_ice(ice_blast, plant.x, plant.y, plant.row, damage)
	end
	for key, ladder in pairs(self.ladders) do
		if math.abs(ladder.col - plant.col) <= 1 and math.abs(ladder.row - plant.row) <= 1 then
			self.ladders[key] = nil
		end
	end
	emit(self, { type = "explode", x = plant.x, y = plant.y })
	emit(self, { type = "instant", effect = "bomb", kind = "CherryBomb", row = plant.row, x = plant.x, y = plant.y })
end

function World:explode_jackbox(zombie)
	local board, spec = self.board, Rules.jackbox
	local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
	local x = zombie.x
	local y = board:physics_y(x, board:zombie_shadow_y(zombie)) - spec.blast_height / uy
	local radius_sq = spec.blast_radius ^ 2
	local plants, zombies = {}, {}
	-- 原版只查询一次爆圈，再判定阵营和行号。爆炸引发的亡语不加入这次查询。
	if not zombie.charmed then
		for i = #self.plants, 1, -1 do
			local plant = self.plants[i]
			if math.abs(plant.row - zombie.row) <= spec.blast_row_gap and targetable(plant, true)
				and not Rules.plants[plant.kind].caltrop
				and circle_overlaps_box(x, y, ux, uy, radius_sq, self:plant_collision_box(plant)) then
				local shell = self:plant_at(plant.col, plant.row)
				while shell and shell.layer ~= "Pumpkin" do shell = shell.on end
				if not shell or shell.kind ~= "JackboxPumpkin" then plants[#plants + 1] = plant end
			end
		end
	end
	for _, other in ipairs(self.zombies) do
		if math.abs(other.row - zombie.row) <= spec.blast_row_gap and other.state ~= "die"
			and other.charmed ~= zombie.charmed
			and circle_overlaps_box(x, y, ux, uy, radius_sq, self:zombie_collision_box(other)) then
			zombies[#zombies + 1] = other
		end
	end
	for _, plant in ipairs(plants) do
		if not plant._removed then
			damage_plant(self, plant, spec.plant_damage, "jackbox")
			if plant.hp <= 0 then self:remove_plant(plant, "jackbox") end
		end
	end
	for _, other in ipairs(zombies) do
		damage_zombie(self, other, spec.zombie_damage, "jackbox")
	end
end

function World:zombie_explode(zombie, reason)
	emit(self, { type = "explode", x = zombie.x, y = zombie.y })
	if has_jackbox(zombie.kind) and reason == "jackbox" then
		self:explode_jackbox(zombie)
		return
	end
	local targets = {}
	for i = #self.plants, 1, -1 do
		local plant = self.plants[i]
		if math.abs(plant.x - zombie.x) <= self.board.cw * 1.5
			and math.abs(plant.y - zombie.y) <= self.board.ch * 1.5 then
			targets[#targets + 1] = plant
		end
	end
	for _, plant in ipairs(targets) do
		if not plant._removed then
			damage_plant(self, plant, 1800, reason or "zombie_explode")
			if plant.hp <= 0 then self:remove_plant(plant, reason or "zombie_explode") end
		end
	end
end

function World:summon_deathrattle(zombie, def)
	if zombie.kind == "JacksonDriver" then
		if zombie.charmed then return end
		local origin = zombie.x
		local ux = self.board.cw / 1.35
		for _, item in ipairs(Rules.jackson_driver_summons) do
			local child = self:spawn_zombie(item.kind, zombie.row)
			-- 亡语生成的敌人参与清场，当波的刷怪血量由独立名单统计。
			child.x, child.summoned = origin + item.offset * ux, true
			emit(self, { type = "summon", kind = zombie.kind, row = child.row, x = child.x })
		end
		return
	end
	local entry = ZOMBIE_SUMMON_TABLE[zombie.kind]
	local kind = entry and (is_water_row(self, zombie.row) and entry.water or entry.land)
		or zombie_death_kind(zombie.kind)
	if not kind or not Rules.zombies[kind] then
		return
	end
	local z = self:spawn_zombie(kind, zombie.row)
	if not z then
		return
	end
	z.x = zombie.x
	z.summoned = true
	emit(self, { type = "summon", kind = zombie.kind, row = zombie.row, x = z.x })
end

function World:open_zombie_gift(col, row)
	local gift = Rules.zombie_gift
	local kind = gift.land
	if self.board:is_water(row, col) then
		kind = gift.water[self.rng(#gift.water)]
	end
	local z = self:spawn_zombie(kind, row)
	z.x = self.board:col_center(col)
	emit(self, { type = "summon", kind = "PresentZombie", row = row, x = z.x })
end

function World:open_blind_box(zombie)
	local pool = Rules.zombie_gift.contents
	local z = self:spawn_zombie(pool[self.rng(#pool)], zombie.row)
	-- 开箱时才把产物登记到棋盘的当前波。
	z.x, z.charmed, z.wave = zombie.x, zombie.charmed, self.next_wave - 1
	emit(self, { type = "summon", kind = zombie.kind, row = zombie.row, x = z.x })
end

function World:summon_zombie_minion(zombie, def)
	local n = 0
	for _, z in ipairs(self.zombies) do
		if z.summoned then
			n = n + 1
		end
	end
	if n >= 3 then
		return
	end
	local entry = ZOMBIE_SUMMON_TABLE[zombie.kind]
	local kind = entry and (is_water_row(self, zombie.row) and entry.water or entry.land) or "NormalZombie"
	if not Rules.zombies[kind] then
		kind = "NormalZombie"
	end
	local z = self:spawn_zombie(kind, zombie.row)
	if not z then
		return
	end
	z.x = zombie.x + 20
	z.summoned = true
	emit(self, { type = "summon", kind = zombie.kind, row = zombie.row, x = z.x })
end

local DANCE_OFFSETS = { { 0, -1 }, { -1, 0 }, { 1, 0 }, { 0, 1 } }

local function summon_dancers(self, zombie, kind, party)
	local board = self.board
	local col = board:cell_at(zombie.x, zombie.y - 1)
	if not col then
		return
	end
	for index, offset in ipairs(DANCE_OFFSETS) do
		local c, r = col + offset[1], zombie.row + offset[2]
		local member = party and party[index]
		if (not member or not hostile(member)) and c >= 1 and c <= board.cols
			and r >= 1 and r <= board.rows and not board:is_water(r, c) then
			local minion = self:spawn_zombie(kind, r)
			minion.x = board:col_center(c)
			minion.summoned = true
			if party then
				party[index] = minion
			end
			emit(self, { type = "summon", kind = zombie.kind, row = r, x = minion.x })
		end
	end
end

local DANCE_SPEED = 0.37

local function dance_speed(self, zombie, def, target, dt)
	if not zombie.dance_party then
		zombie.dance_timer = (zombie.dance_timer or 3) - dt
		if zombie.dance_timer > 1e-9 and not target then
			return def.speedCells
		end
		zombie.dance_party = {}
		summon_dancers(self, zombie, def.dance_minion, zombie.dance_party)
		zombie.dance_timer = 3
	elseif not target then
		zombie.dance_timer = zombie.dance_timer - dt
		if zombie.dance_timer <= 1e-9 then
			if zombie.dance_walking then
				summon_dancers(self, zombie, def.dance_minion, zombie.dance_party)
				zombie.dance_timer = 3
			else
				zombie.dance_timer = (91 / 135) / DANCE_SPEED
			end
			zombie.dance_walking = not zombie.dance_walking
		end
	end
	return zombie.dance_walking and DANCE_SPEED or 0
end

function World:spawn_zombie(kind, row)
	local def = Rules.zombies[kind]
	if not def then
		return nil
	end
	-- 地面僵尸下水换泳圈形态（客户端 waterForm：普僵/路障/铁桶 → *Duck）。
	-- 只有整行都是水（泳池）才算「下水」：河道是逐格水，干格上的僵尸不该被
	-- 换成水形态并进入游泳步态，只是涉水经过。
	local wet_row = self:row_all_water(row)
	if def.water_form and wet_row then
		local wet = Rules.zombies[def.water_form]
		if wet then
			kind = def.water_form
			def = wet
		end
	end
	local hp, armor, armor2 = zombie_health(self, def)
	if kind == "IronBalloonZombie" then
		local body = hp - armor
		armor = math.floor(500 * (self.level.hp_mult or 1))
		hp = body + armor
	end
	local jackbox_timer = 4
	if has_jackbox(kind) then
		if self.rng(100) <= 5 then
			jackbox_timer = (439 + self.rng(315)) / 100
		else
			jackbox_timer = (1321 + self.rng(947)) / 100
		end
	end
	local shooting = Rules.zombie_shoot_timing[kind]
	local first_shot = shooting and shooting.first_min
	if shooting and shooting.first_max then
		first_shot = first_shot + (shooting.first_max - first_shot) * (self.zombie_shoot_rng(1001) - 1) / 1000
	end
	local mini = Rules.mini_roll
	local mini_speed
	if mini.kinds[kind] then
		local sample = (self.rng(1000000) - 1) / 999999
		mini_speed = mini.speed * (mini.speed_min + (mini.speed_max - mini.speed_min) * sample)
	end
	local bite_timing = Rules.zombie_bite_clips[kind]
	local bite_speed
	if kind == "KirovZombie" or (bite_timing and bite_timing.origin_speed) then
		-- IZ 初始化固定个体速度。普通关用独立随机序列保持出波和卡带抽样。
		bite_speed = self.iz and 1.3 or 1 + (self.zombie_bite_rng(401) - 1) / 1000
	end
	local walk = Rules.zombie_walk[kind]
	local fast_walk
	if walk and walk.fast then
		local initial = string.unpack("<f", string.pack("<f", bite_speed * (self.level.speed_mult or 1)))
		fast_walk = initial > Rules.zombie_fast_walk_threshold
	end
	local zombie = {
		id = self.next_id,
		kind = kind,
		row = row,
		x = self.board.right + 40,
		y = self.board:row_bottom(row),
		hp = hp,
		max_hp = hp,
		body_max_hp = hp - armor,
		state = "walk",           -- walk / attack / shoot / die
		anim = "walk",
		-- 水行标记：渲染层据此选 swim / attack_water / drowning（泳圈形态的
		-- 这几个 clip 里腿是 active=0，画出来才是半截入水）。
		in_water = wet_row,
		die_timer = 0,
		slow_timer = 0,
		cold = false,            -- 寒冰施加的寒冷标记；战吼等普通减速不会点亮状态罩
		freeze_value = 0,       -- 冻结值：冰豆每次 +10，满上限触发冻结
		freeze_cap = FREEZE_CAP_START,
		-- 冻结/魅惑/沉默/铁器：机制层字段，渲染层只读。
		freeze_timer = 0,
		charmed = false,
		silenced = 0,
		armor_hp = armor,
		armor2_hp = armor2,
		metal = def.metal == true or POGO_ZOMBIES[kind] == true,
		pogo_speed = POGO_ZOMBIES[kind] and (1.1 + (self.rng(301) - 1) / 1000) or nil,
		pogo_clip_time = POGO_ZOMBIES[kind] and 0 or nil,
		mini_speed = mini_speed,
		bite_speed = bite_speed,
		fast_walk = fast_walk or nil,
		stride_door = kind == "DoorZombie" and armor2 > 0 or nil,
		stride_vx = walk and walk.stride and (walk.stride.normal or wet_row and walk.stride.swim) and 0 or nil,
		mini_passed = kind == "MiniSandMonster" and {} or nil,
		flying = def.flying == true,
		machine_type = kind == "MachineNutZombie" and
			MACHINE_TYPES[self.rng(self.iz and 2 or 3)] or nil,
		bungi_timer = kind == "BungiZombie" and (599 + self.rng(201)) / 100 or nil,
		basketballs = (kind == "CatapultZombie" or kind == "CherryCatapultZombie") and 25 or nil,
		trident_delay = Rules.trident_zombies[kind] and self.rng(5) + 4 or nil,
		underground = kind == "MinerZombie",
		summon_timer = 12,
		jackbox_timer = jackbox_timer,
		jackbox_duration = kind == "SuperJackboxZombie" and jackbox_timer or nil,
		kirov_idle_until = kind == "KirovZombie" and self.time + Rules.kirov.idle or nil,
		shoot_timer = first_shot or 0,
		gatling_speed = kind == "CherryPaperZ95" and (1 + (self.rng(401) - 1) / 1000) or nil,
		gatling_bursts = kind == "CherryPaperZ95" and {} or nil,
		armored_speed = kind == "SuperGargantuar" and (1 + (self.rng(401) - 1) / 1000) or nil,
		vaulted = false,
		driver_spawn_time = kind == "DriverZombie" and self.time or nil,
	}
	self.next_id = self.next_id + 1
	self.zombies[#self.zombies + 1] = zombie
	if kind == "BucketPaper" then
		self.bucket_paper_starts = self.bucket_paper_starts or {}
		self.bucket_paper_starts[#self.bucket_paper_starts + 1] = zombie
	end
	return zombie
end

-- 这一行里有没有水：泳池是整行水，河道是逐格水（按列扫）。
-- 用于「水路僵尸该进哪一行」这类行级问题。
function World:row_has_water(row)
	for col = 1, self.board.cols do
		if self.board:is_water(row, col) then
			return true
		end
	end
	return false
end

-- 整行都是水：「下水」（换泳圈形态、标半截入水）只认这个。
-- 逐格河道里僵尸走过水格仍是干格出身，按行判会把它
-- 误换成水形态并提速；与 Board:is_water 的逐格口径对齐后，这类关卡按注释
-- 「没泳圈形态的僵尸直接涉水」处理。
function World:row_all_water(row)
	for col = 1, self.board.cols do
		if not self.board:is_water(row, col) then
			return false
		end
	end
	return self.board.cols > 0
end

-- 挑一行刷僵尸：水路僵尸只进有水的行；地面/空中僵尸照常随机。
-- 地面僵尸下水是原版行为（涉水，客户端另有 waterForm 泳圈形态），不拦。
function World:pick_zombie_row(kind)
	local def = Rules.zombies[kind]
	if not (def and def.water) then
		return self.rng(self.board.rows)
	end
	local water = {}
	for row = 1, self.board.rows do
		if self:row_has_water(row) then
			water[#water + 1] = row
		end
	end
	if #water == 0 then
		-- 数据上不会出现（水路僵尸只配水关）；兜底仍给一行，免得不刷怪
		return self.rng(self.board.rows)
	end
	return water[self.rng(#water)]
end

do
	local function wave_terrain(board, row)
		if board:row_is_water(row) then return "water" end
		-- 原版河道将第 2–4 行标为 River，派兵行类型独立于种植格。
		if board.key == "River" and row >= 2 and row <= 4 then return "river" end
		return "land"
	end

	local function pick_wave_candidate(self, counts, terrain)
		local best, fewest, protected = {}, math.huge, true
		for row = 1, self.board.rows do
			if not terrain or wave_terrain(self.board, row) == terrain then
				local mower = self.mowers[row]
				local mower_wave = mower and mower.started_wave
				local blocked = mower_wave ~= nil and self.next_wave - mower_wave < 3
				if not (terrain and blocked) then
					if protected and not blocked then
						best, fewest, protected = {}, math.huge, false
					end
					local count = counts[row] or 0
					if blocked == protected and count <= fewest then
						if count < fewest then
							best, fewest = {}, count
						end
						best[#best + 1] = row
					end
				end
			end
		end
		return #best > 0 and best[self.rng(#best)] or nil
	end

	function World:pick_wave_row(kind, counts, explicit_row)
		local board, routes = self.board, Rules.wave_routes
		-- 默认先在全场抽一次。指定行覆盖抽样结果，随后共用地形调整。
		local row = pick_wave_candidate(self, counts)
		if explicit_row and explicit_row >= 1 and explicit_row <= board.rows then row = explicit_row end
		local def = Rules.zombies[kind]
		if not def then return row, kind end
		local terrain = wave_terrain(board, row)
		local water = def.wave_water
		if water == nil then water = def.water end
		local air = def.wave_air
		if air == nil then air = def.flying end
		local land_form = routes.land_forms[kind]
		local preferred
		if terrain == "water" and not (water or air or land_form or def.water_form) then
			preferred = "land"
		elseif terrain == "river" and def.vehicle then
			preferred = "land"
		elseif terrain == "land" and water and not land_form then
			preferred = "water"
		end
		if preferred then
			row = pick_wave_candidate(self, counts, preferred) or pick_wave_candidate(self, counts)
		end
		if kind == "SuperDriver" and not self:has_ice_road(row) then
			kind = "DriverZombie"
		elseif kind == "UltimateSwordZombie" then
			row = board.rows // 2 + 1
		elseif row == 1 and routes.first_row_aircraft[kind] and board.rows > 1 then
			row = 1 + self.rng(board.rows - 1)
		elseif row == 1 and routes.first_row_heavy[kind] then
			row = pick_wave_candidate(self, counts, "land") or row
		end
		if land_form and wave_terrain(board, row) ~= "water" then kind = land_form end
		return row, kind
	end
end

local function wave_health(zombie)
	return zombie.hp - 0.8 * zombie.armor2_hp
end

function World:spawn_wave(wave)
	local number = self.next_wave
	emit(self, { type = "wave", wave = number, big = wave.big == true,
		last = number == #self.level.waves, warned = self.wave_clock and self.wave_clock.warning })
	-- 冒险波次从最右列中心外 2.6 Unity 单位入场，每格宽 1.35 单位。
	local board = self.board
	local entry_x = self.level.adventure and board:col_center(board.cols + 2.6 / 1.35)
	local health = 0
	local function spawn(kind, row, x, routed)
		if not routed and self.level.adventure and kind == "SuperDriver" and not self:has_ice_road(row) then
			kind = "DriverZombie"
		end
		if not routed and Rules.zombies[kind] and Rules.zombies[kind].water and not self:row_has_water(row) then
			row = self:pick_zombie_row(kind)
		end
		local zombie = self:spawn_zombie(kind, row)
		if zombie then
			zombie.wave = number
			zombie.x = x or entry_x or zombie.x
			health = health + wave_health(zombie)
			emit(self, { type = "spawn", kind = zombie.kind, row = row })
		end
	end
	local native_routes = self.wave_clock or self.level.wave_pool
	local row_counts = (native_routes or wave.reinforcement_start) and {}
	for i, kind in ipairs(wave.list) do
		local row = wave.rows and wave.rows[i]
		local routed = native_routes or wave.reinforcement_start and i >= wave.reinforcement_start
		if routed then
			row, kind = self:pick_wave_row(kind, row_counts, row)
		else
			row = row or self:pick_zombie_row(kind)
		end
		spawn(kind, row, nil, routed)
		if row_counts then
			row_counts[row] = (row_counts[row] or 0) + 1
		end
	end
	local pool = wave.grave_pool
	if pool and #pool > 0 then
		local rising = self.level.grave_rise and {}
		-- 墓碑按行列顺序出怪，回放与同种子重试保持一致。
		for row = 1, self.board.rows do
			for col = 1, self.board.cols do
				local grave = self:feature_at(col, row)
				if grave and grave.kind == "grave" then
					local kind = pool[self.rng(#pool)]
					local x = self.board:col_center(col)
					if rising then
						rising[#rising + 1] = { kind = kind, row = row, x = x }
					else
						spawn(kind, row, x)
					end
				end
			end
		end
		if rising and #rising > 0 then
			self.grave_rise = { items = rising, at = self.time, wave = number }
		end
	end
	self.next_wave = number + 1
	return health
end

function World:finish_grave_rise()
	local rise = self.grave_rise
	if not rise or self.time + 1e-9 < rise.at + Rules.grave_rise.duration then
		return
	end
	self.grave_rise = nil
	-- 等模型到达地面才加入碰撞、受击和行走。
	for _, item in ipairs(rise.items) do
		local zombie = self:spawn_zombie(item.kind, item.row)
		if zombie then
			zombie.wave, zombie.x = rise.wave, item.x
			emit(self, { type = "spawn", kind = zombie.kind, row = zombie.row })
		end
	end
end

function World:clear_lesson_tile(col, row)
	local plant = self:plant_at(col, row)
	while plant do
		self:remove_plant(plant, "upgrade")
		plant = self:plant_at(col, row)
	end
end

function World:place_lesson_plant(item)
	self:clear_lesson_tile(item.col, item.row)
	for _ = 2, item.count or 1 do
		self:place_preplant(item)
	end
	return self:place_preplant(item)
end

do
	local function show_fertilizer_target(self, item)
		local plant = self:place_lesson_plant(item)
		self.night_lesson_plant = plant
		if item.wounded then
			plant.hp = 1
		end
		self:spawn_fertilizer(plant.x, plant.y - self.board.ch * 0.55)
	end

	local function update_fertilizer_lesson(self, lesson, step)
		if step == 4 then
			show_fertilizer_target(self, lesson.nut)
		elseif step == 5 then
			for _, plant in ipairs(self.plants) do
				if plant.kind == "TallNut" then return true end
			end
			if self.night_lesson_plant._removed then
				self.night_lesson_plant = self:place_lesson_plant(lesson.nut)
			end
			return false
		elseif step == 6 then
			show_fertilizer_target(self, lesson.wounded)
		elseif step == 7 then
			local target = self.night_lesson_plant
			if target._removed then
				target = self:place_lesson_plant(lesson.wounded)
				target.hp = 1
				self.night_lesson_plant = target
			end
			if target.hp < target.max_hp then
				return false
			end
		end
		return true
	end

	local function update_freeze_lesson(self, lesson, step)
		if step == 1 then
			for _, item in ipairs(lesson.plants) do
				if not self:feature_at(item.col, item.row) then
					self:place_lesson_plant(item)
				end
			end
			for _, row in ipairs(lesson.rows) do
				local zombie = self:spawn_zombie("ConeZombie", row)
				zombie.x = self.board:col_center(self.board.cols)
				emit(self, { type = "spawn", kind = zombie.kind, row = row })
			end
		elseif step == 2 then
			return self:alive_zombies() == 0
		elseif step == 3 then
			for _, item in ipairs(lesson.plants) do
				self:clear_lesson_tile(item.col, item.row)
			end
		end
		return true
	end

	function World:update_night_lesson()
		local step, lesson = self.night_lesson, self.level.night_lesson
		if self.wave_start_time then
			if self.time + 1e-9 >= self.night_lesson_until then
				self.night_lesson, self.night_lesson_until = nil, nil
			end
			return false
		end
		if self.time + 1e-9 < self.night_lesson_until then
			return true
		end
		local advance
		if lesson.kind == "fertilizer" then
			advance = update_fertilizer_lesson(self, lesson, step)
		else
			advance = update_freeze_lesson(self, lesson, step)
		end
		if advance then
			step = step + 1
			self.night_lesson = step
			if step == #lesson.hints then
				self.night_lesson_plant = nil
				self.wave_start_time = self.time
				self.wave_clock.countdown = 5
				self.night_lesson_until = self.time + 5
			else
				local waits_for_action = lesson.kind == "fertilizer" and (step == 5 or step == 7)
					or lesson.kind == "freeze" and step == 2
				self.night_lesson_until = self.time + (waits_for_action and 0 or 4)
			end
		end
		return true
	end
end

function World:update_practice_lesson()
	local step, practice = self.practice_step, self.level.practice
	if step == "done" then
		if self.next_wave > 1 then
			self.practice_step, self.practice_zombie = nil, nil
		end
		return false
	end
	if self.time + 1e-9 < (self.practice_at or 0) then
		return true
	end

	if step == "intro" and practice.kind == "gift" then
		self.practice_plant = self:place_lesson_plant(practice.plant)
		self.practice_step = "fuse_gift"
	elseif step == "fuse_gift" and self.practice_plant._removed then
		self.practice_plant = nil
		self.practice_step, self.practice_at = "gift_ready", self.time + 3
	elseif step == "intro" or step == "gift_ready" then
		self.practice_zombie = self:spawn_zombie(practice.zombie, practice.row)
		self.practice_step, self.practice_at = "defeat", nil
	elseif step == "defeat" then
		local zombie = self.practice_zombie
		if zombie.state == "die" or zombie.charmed then
			self.practice_step = practice.kind == "gift" and "done" or "equip"
		end
	elseif step == "equip" then
		local has_base = false
		for _, plant in ipairs(self.plants) do
			if not plant._removed then
				if plant.kind == "IronPea" or plant.kind == "IronNut" then
					self.practice_step = "done"
					break
				end
				has_base = has_base or plant.kind == "PeaShooter" or plant.kind == "WallNut"
			end
		end
		if self.practice_step ~= "done" then
			if not has_base then
				local item = practice.plant
				for offset = 0, self.board.cols - 1 do
					local col = (item.col - 1 + offset) % self.board.cols + 1
					if not self:plant_at(col, item.row) and self:can_plant(col, item.row, item.id, true) then
						self:place_preplant { id = item.id, col = col, row = item.row }
						break
					end
				end
			end
			-- 普通桶会过期，灰烬伤害也可能烧掉桶。教程需要一直有一件道具可用。
			for _, part in ipairs(self.equipment) do
				if part.kind == "bucket" then return true end
			end
			local zombie = self.practice_zombie
			spawn_equipment(self, "bucket", { id = zombie.id, y = zombie.y,
				x = math.max(self.board:col_center(1), math.min(zombie.x, self.board:col_center(self.board.cols))) })
		end
	end
	if self.practice_step == "done" then
		self.wave_start_time = self.time
		self.wave_clock.countdown = 5
	end
	return true
end

function World:update_heat_lesson()
	local step = self.heat_lesson
	if (step == 1 and self.time + 1e-9 < 4) or (step > 1 and self:alive_zombies() > 0) then
		return true
	end
	local phase = self.level.heat_lesson[step]
	if not phase then
		self.heat_lesson = nil
		self.wave_start_time = self.time
		self.wave_clock.countdown = 5
		return true
	end
	for _, item in ipairs(phase.plants) do
		self:place_lesson_plant(item)
	end
	for _, row in ipairs(phase.rows) do
		for _ = 1, phase.count do
			local zombie = self:spawn_zombie("NormalZombie", row)
			zombie.x = self.board:col_center(phase.col)
		end
	end
	self.heat_lesson = step + 1
	self.heat_lesson_hint_until = self.time + 4
	return true
end

function World:update_kelp_lesson()
	local step = self.kelp_lesson
	local lesson = self.level.kelp_lesson
	if step == 1 then
		for _, plant in ipairs(lesson.plants) do
			self:place_lesson_plant(plant)
		end
		self.kelp_lesson, self.kelp_lesson_until = 2, self.time + 4
	elseif step == 2 and self.time + 1e-9 >= self.kelp_lesson_until then
		local demo = self:spawn_zombie("SubmarineZombie", lesson.row)
		demo.hp, demo.max_hp = 1000000, 1000000
		self.kelp_demo = demo
		self.kelp_lesson, self.kelp_lesson_until = 3, self.time + 4
	elseif step == 3 then
		-- 倒地动作结束后再提示伤害结算，避免第一波盖住演示。
		for _, zombie in ipairs(self.zombies) do
			if zombie == self.kelp_demo then return end
		end
		self.kelp_demo = nil
		self.kelp_lesson, self.kelp_lesson_until = 4, self.time + 4
	elseif step == 4 and self.time + 1e-9 >= self.kelp_lesson_until then
		self.kelp_lesson, self.kelp_lesson_until = nil, nil
		self.wave_start_time = self.time
		self.wave_clock.countdown = 5
	end
end

function World:update_timed_lesson(field)
	local lesson = self.level[field]
	local step = self[field]
	local phase = lesson[step + 1]
	if not phase then
		local finish = lesson[step]
		if self.time + 1e-9 >= finish.at + finish.first_wave_delay then
			self[field] = nil
		end
		return
	end
	if self.time + 1e-9 < phase.at then
		return
	end
	self[field] = step + 1
	for _, item in ipairs(phase.plants or {}) do
		self:place_lesson_plant(item)
	end
	if phase.fusion then
		local item = phase.fusion
		local plant = self:plant_at(item.col, item.row)
		local result = upgrade_result(self.level, plant, item.material)
		if result then
			self:fuse_plant(plant, item.material, result)
		end
	end
	for _, row in ipairs(phase.rows or {}) do
		local zombie = self:spawn_zombie("NormalZombie", row)
		zombie.x = self.board:col_center(self.board.cols)
	end
	if phase.first_wave_delay then
		if self.wave_clock then
			self.wave_start_time = self.time
			self.wave_clock.countdown = phase.first_wave_delay
		else
			self.wave_start_time = phase.at + phase.first_wave_delay - self.level.waves[1].at
		end
	end
end

function World:update_glove_lesson()
	if self.glove_lesson == 4 then
		if self.next_wave > 1 then
			self.glove_lesson = nil
		end
		return false
	end
	local lesson = self.level.glove_lesson
	if self.glove_lesson < 3 then
		self:update_timed_lesson("glove_lesson")
		if self.glove_lesson == 3 then
			local item = lesson[3].plants[1]
			self.glove_demo = self:plant_at(item.col, item.row)
		end
	elseif self.glove_demo._removed then
		-- 误铲教学双子后仍能练习，避免首波一直等待已移除的植物。
		local item = lesson[3].plants[1]
		self:place_lesson_plant(item)
		self.glove_demo = self:plant_at(item.col, item.row)
	elseif self.glove_demo.col <= self.board.cols // 2 then
		-- 只认教学植株，无论玩家把它挪到左半边的哪一行。
		self.glove_lesson, self.glove_demo, self.wave_start_time = 4, nil, self.time
		self.wave_clock.countdown = lesson[4].first_wave_delay
	end
	return true
end

do
	local function clear_tile(self, col, row)
		local plant = self:plant_at(col, row)
		while plant do
			local below = plant.on
			self:remove_plant(plant, "shovel")
			plant = below
		end
	end

	local function plant_demo(self, item, pot)
		clear_tile(self, item.col, item.row)
		self:place_preplant { id = pot, col = item.col, row = item.row }
		self:place_preplant(item)
	end

	function World:update_gold_lesson()
		local step = self.gold_lesson
		local demo = self.level.gold_lesson
		if self.time + 1e-9 < (self.gold_lesson_at or 0) then
			return
		end
		if step == "intro" then
			plant_demo(self, demo.marigold, "Pot")
			self.gold_lesson = "marigold"
		elseif step == "marigold" then
			for row = 1, self.board.rows do
				self:spawn_zombie("NormalZombie", row).x = self.board.right + 0.1 * self.board.cw
			end
			plant_demo(self, demo.cabbage, "Pot")
			self.money = math.min(99999, self.money + 1000)
			self.gold_tool, self.gold_lesson = true, "upgrade"
			emit(self, { type = "gold_lesson", step = "upgrade" })
		elseif step == "upgrade" then
			for _, plant in ipairs(self.plants) do
				if plant.kind == "GoldCabbage" then
					self.gold_lesson, self.gold_lesson_at = "link_hint", self.time + 4
					emit(self, { type = "gold_lesson", step = "link_hint" })
					break
				end
			end
		elseif step == "link_hint" then
			local middle = (self.board.rows + 1) // 2
			for row = 1, self.board.rows do
				plant_demo(self, { id = "GoldCorn", col = demo.corn_column, row = row }, "GoldPot")
				self:spawn_zombie("RedGargantuar", middle).x = self.board.right + 0.8 * self.board.cw
			end
			self.money = math.min(99999, self.money + 4000)
			self.gold_lesson, self.gold_lesson_at = "defend", nil
			emit(self, { type = "gold_lesson", step = "defend" })
		else
			for _, zombie in ipairs(self.zombies) do
				if hostile(zombie) then
					return
				end
			end
			for row = 1, self.board.rows do
				clear_tile(self, demo.corn_column, row)
			end
			self.gold_lesson, self.gold_lesson_at = nil, nil
			if self.wave_clock then
				self.wave_start_time = self.time
				self.wave_clock.countdown = 5
			else
				self.wave_start_time = self.time + 5 - self.level.waves[1].at
			end
			emit(self, { type = "gold_lesson", step = "done" })
		end
	end
end

function World:update_waves(dt)
	if self.god then return self.god:update_waves(dt) end
	local clock = self.wave_clock
	if clock then
		-- 棋盘按独立时钟采样，刷怪和旗帜警报都不重置采样周期。
		clock.sample = clock.sample + dt
		if clock.sample > 1 + 1e-9 then
			clock.sample, clock.health = 0, 0
			for _, z in ipairs(self.zombies) do
				-- 车辆扎胎后依然保有韧性，实际死亡才从当波采样中扣除。
				if z.wave == self.next_wave - 1
					and (hostile(z) or ((z.driver_puncture_at or z.catapult_puncture_at) and not z.charmed)) then
					clock.health = clock.health + wave_health(z)
				end
			end
		end
	end
	if self.practice_step and self:update_practice_lesson() then
		return
	end
	if self.glove_lesson and self:update_glove_lesson() then
		return
	end
	if self.night_lesson and self:update_night_lesson() then
		return
	end
	local lesson = self.puff_lesson and "puff_lesson" or self.lumos_lesson and "lumos_lesson"
		or self.magnet_lesson and "magnet_lesson"
	if lesson then
		local started = self.wave_start_time
		self:update_timed_lesson(lesson)
		-- 清场提示出现后，从下一帧起才扣首波等待时间。
		if not started then
			return
		end
	end
	if self.heat_lesson and self:update_heat_lesson() then
		return
	end
	if self.kelp_lesson then
		self:update_kelp_lesson()
		return
	end
	if self.pea_lesson and self.pea_lesson < 4 then
		for _, plant in ipairs(self.plants) do
			if plant.kind == "SunFlower" and self.pea_lesson == 1 then
				self.pea_lesson = 2
			elseif plant.kind == "PeaSunflower" and self.pea_lesson < 3 then
				self.pea_lesson = 3
			elseif plant.kind == "GatlingPea" and self.pea_lesson == 3 then
				self.pea_lesson, self.wave_start_time = 4, self.time
				-- 教程结束时重置首波。下一帧才开始扣减这五秒。
				if self.wave_clock then
					self.wave_clock.countdown = 5
				end
				break
			end
		end
		return
	end
	if self.gold_lesson then
		self:update_gold_lesson()
		return
	end
	if not self.wave_start_time and self.level.wave_start_plant then
		for _, plant in ipairs(self.plants) do
			if plant.kind == self.level.wave_start_plant then
				self.wave_start_time = self.time
				if self.wave_clock then
					return
				end
				break
			end
		end
	end
	if not self.wave_start_time then
		return
	end
	local waves = self.level.waves
	if not clock then
		-- 手写波次以解锁出怪的时刻为起点，教学期间场上的阳光和卡片照常更新。
		local elapsed = self.time - self.wave_start_time
		while self.next_wave <= #waves and elapsed + 1e-9 >= waves[self.next_wave].at do
			self:spawn_wave(waves[self.next_wave])
		end
		return
	end
	local wave = waves[self.next_wave]
	if not wave then
		return
	end
	clock.held = clock.held + dt
	clock.countdown = clock.countdown - dt
	if clock.threshold and clock.held > 4.2 + 1e-9 and clock.health <= clock.threshold then
		-- 旗帜警报有自己的等待时间，清场仍会重置提前出波的累计时钟。
		if not clock.warning then
			clock.countdown = math.min(clock.countdown, 1.8)
		end
		clock.held = 0
	end
	if clock.countdown > 1e-9 then
		return
	end
	if wave.big and not clock.warning then
		clock.warning = true
		clock.countdown = 5
		emit(self, { type = "wave_warning", wave = self.next_wave, last = wave.final == true })
		return
	end
	local spawned_health = self:spawn_wave(wave)
	-- 先计入新刷出的韧性，下次采样再按当前波重算。
	clock.health = clock.health + spawned_health
	clock.threshold = self.next_wave % 10 ~= 0
		and spawned_health * (0.4 + (self.rng(2501) - 1) / 10000) or 0
	clock.countdown = self.level.wave_interval
	clock.warning = nil
end

local function row_has_zombie(self, row, min_x, rows)
	local b = rows[row]
	if not b then
		return false
	end
	for i = 1, b.n do
		local z = b[i]
		if z.state ~= "die" and z.x >= min_x then
			return true
		end
	end
	return false
end

function World:chomper_target(plant)
	local timing = Rules.chomper
	local board = self.board
	local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
	local half_width, half_height = timing.width * ux / 2, timing.height * uy / 2
	local cx = plant.x + half_width
	local cy = board:physics_y(plant.x, plant.y) - timing.center_height * uy
	local target
	for _, zombie in ipairs(self.zombies) do
		if hostile(zombie) and not zombie.headless and not zombie.flying
			and (not zombie.underground or zombie.miner_phase)
			and not zombie.bungi_timer and not zombie.big_jump_vy and not zombie.squash_launch_vy
			and zombie.state ~= "thrown" and not submerged(self, zombie)
			and zombie.kind ~= "ZombieBoss" and zombie.kind ~= "ZombieBoss2" then
			if zombie.state == "attack" and zombie.eat_target == plant then
				return zombie
			end
			if zombie.row == plant.row and (not target or zombie.x < target.x)
				and boxes_overlap(cx, cy, half_width, half_height, self:zombie_collision_box(zombie)) then
				target = zombie
			end
		end
	end
	return target
end

function World:update_chomper(plant, def, dt)
	local timing = Rules.chomper
	if plant.chomp_chew_age then
		local before = plant.chomp_chew_age
		local age = before + dt
		plant.chomp_chew_age = age
		plant.chew_cd = math.max(0, plant.chew_cd - dt)
		if plant.chew_cd <= 1e-9 then
			plant.chew_cd = 0
			-- 消化归零时请求吞咽，需等到咀嚼循环的 75% 出口。
			local exit = timing.chew_exit
			if age >= exit - 1e-9 and (age - exit + 1e-9) // timing.chew_loop > (before - exit + 1e-9) // timing.chew_loop then
				plant.chomp_chew_age = nil
				plant.chomp_left = timing.swallow
			end
		end
		return
	end
	if not plant.chomp_left then
		local target = self:chomper_target(plant)
		if target then
			plant.chomp_target, plant.chomp_left = target, timing.bite_at
			plant.anim, plant.anim_timer = "shoot", 0.5
		end
		return
	end
	local remaining = plant.chomp_left - dt
	if remaining > 1e-9 then
		plant.chomp_left = remaining
		return
	end
	local target = plant.chomp_target
	plant.chomp_target, plant.chomp_left = nil, nil
	if not target then return end
	local resistant = Rules.zombies[target.kind].chomper_resistant
	if target.state == "die" or target.kirov_crash_at
		or not resistant and (target.charmed or target.headless or target.pole_jump_time
			or Rules.pole_vault.kinds[target.kind] and not target.vaulted and not target.vault_blocked) then
		plant.chomp_left = timing.bite_end - timing.bite_at
		return
	end
	emit(self, { type = "chew", kind = plant.kind, row = plant.row, x = target.x, y = target.y })
	if resistant then
		plant.chomp_left = timing.bite_end - timing.bite_at
		damage_zombie(self, target, timing.damage, "chew", true)
	else
		plant.chew_cd = timing.digest
		plant.chomp_chew_age = timing.bite_at - timing.chew_at
		kill_zombie(self, target, "swallowed")
	end
	self:apply_instant_extra(plant, def, { target })
end

function World:update_effect_plant(plant, def, dt)
	local effect = def.effect
	if effect == "chew" then
		if plant.kind == "Chomper" then
			self:update_chomper(plant, def, dt)
			return
		end
		if (plant.chew_cd or 0) > 0 then
			plant.chew_cd = math.max(0, plant.chew_cd - dt)
			if plant.chew_cd <= 1e-9 then plant.chew_cd = 0 end
			return
		end
		local z = nearest_in_row(self, plant.row, plant.x - self.board.cw * 0.2,
			plant.x + self.board.cw * 1.2)
		if z then
			plant.anim = "shoot"
			plant.anim_timer = 0.5
			plant.chew_cd = 20
			emit(self, { type = "chew", kind = plant.kind, row = plant.row, x = z.x, y = z.y })
			local targets = { z }
			if z.max_hp < 3000 then
				kill_zombie(self, z, "chew")
			else
				damage_zombie(self, z, def.explode or 1800, "chew")
			end
			self:apply_instant_extra(plant, def, targets)
		end
	elseif effect == "squash" then
		if plant.lunge then
			plant.lunge = plant.lunge - dt
			if plant.lunge <= 0 then
				local targets = zombies_in_rect(self, plant.target_x or plant.x, plant.y,
					self.board.cw * 0.7, self.board.ch * 0.6)
				emit(self, { type = "squash", kind = plant.kind, row = plant.row, x = plant.target_x or plant.x, y = plant.y })
				emit(self, { type = "explode", x = plant.target_x or plant.x, y = plant.y })
				for _, z in ipairs(targets) do
					damage_zombie(self, z, def.explode or 1800, "squash")
				end
				self:apply_instant_extra(plant, def, targets)
				self:remove_plant(plant)
			end
		else
			local z = nearest_in_row(self, plant.row,
				plant.x - self.board.cw * 0.2, plant.x + self.board.cw * 1.1)
			if z then
				plant.lunge = 0.4
				plant.target_x = z.x
				plant.anim = "shoot"
				plant.anim_timer = 0.4
			end
		end
	elseif effect == "mine" then
		if plant.kind == "PotatoNut" then
			-- 土豆坚果只在破损和死亡时爆炸，仍可站在敌人面前阻挡。
			return
		end
		if plant.kind == "PeaMine" then
			plant.timer = plant.timer - dt
			if plant.timer <= 1e-9 then
				local zombie = nearest_in_row(self, plant.row, plant.x, math.huge)
				if zombie and self:fire_projectile(plant, def) then
					local distance = (zombie.x - plant.x) * 1.35 / self.board.cw
					plant.timer = math.max(0.5, math.min(1.5, (distance - 1) / 5 + 0.5))
				else
					plant.timer = 0.2
				end
			end
		end
		if plant.mine_rise_left then
			plant.mine_rise_left = plant.mine_rise_left - dt
			if plant.mine_rise_left <= 1e-9 then
				plant.mine_rise_left, plant.armed = nil, true
			end
		elseif not plant.armed then
			local rate = Rules.mine.arm_rate[plant.kind]
			plant.arm_timer = (plant.arm_timer or 15) - dt * (rate or 1)
			if plant.arm_timer <= 1e-9 then
				plant.arm_timer = 0
				if rate then
					plant.mine_rise_left = Rules.mine.rise_time
				else
					plant.armed = true
				end
			end
		elseif Rules.mine.trigger_boxes[plant.kind] then
			if self:mine_touched(plant, Rules.mine.trigger_boxes[plant.kind]) then
				self:detonate_mine(plant)
			end
		else
			local targets = zombies_in_rect(self, plant.x, plant.y,
				self.board.cw * 0.6, self.board.ch * 0.6)
			if #targets > 0 then
				emit(self, { type = "mine", kind = plant.kind, row = plant.row, x = plant.x, y = plant.y })
				emit(self, { type = "explode", x = plant.x, y = plant.y })
				for _, z in ipairs(targets) do
					damage_zombie(self, z, def.explode or 1800, "mine")
				end
				self:apply_instant_extra(plant, def, targets)
				self:remove_plant(plant)
			end
		end
	elseif effect == "pull" then
		if self.board:is_water(plant.row, plant.col) then
			local z = nearest_in_row(self, plant.row,
				plant.x - self.board.cw * 0.2, plant.x + self.board.cw * 1.5)
			if z then
				emit(self, { type = "pull", kind = plant.kind, row = plant.row, x = z.x, y = z.y })
				kill_zombie(self, z, "pull")
				self:apply_instant_extra(plant, def, { z })
				self:remove_plant(plant)
			end
		end
	end
end

local function nearest_any(self, x, flat)
	local best
	for _, z in ipairs(self.zombies) do
		if hostile(z) and z.x >= x and (not flat or not submerged(self, z)) then
			if not best or z.x < best.x then
				best = z
			end
		end
	end
	return best
end

local function cattail_target(self)
	local air, ground
	for _, zombie in ipairs(self.zombies) do
		if flat_target(self, zombie, true) then
			if zombie.flying then
				if not air or zombie.x < air.x then
					air = zombie
				end
			elseif not ground or zombie.x < ground.x then
				ground = zombie
			end
		end
	end
	return air or ground
end

local function aim_arc(p, target, travel)
	p.arc_target, p.progress = target, 0
	p.travel = travel or math.max(0.35, math.abs(target.x - p.x) / Rules.pea_speed)
	p.start_x, p.start_y = p.x, p.y
	p.lob_vx, p.lob_vy = nil, nil
	return p
end

local function zombie_move_cells(self, zombie, def, dancing_speed)
	if zombie.driver_spawn_time then
		local age = self.time - zombie.driver_spawn_time
		return math.max(0.2, 0.8 - 0.05 * age) / 1.35
	end
	if zombie.kind == "SuperDriver" or zombie.kind == "JacksonDriver" then
		local direction = (zombie.moving_right or zombie.charmed) and -1 or 1
		local x = zombie.x + direction * Rules.ice_road.sled_offset * self.board.cw / 1.35
		local dry_speed = zombie.kind == "JacksonDriver" and 0.5 or 0.2
		return (self:ice_at_x(zombie.row, x) and 0.8 or dry_speed) / 1.35
	end
	local pole_lost = zombie.vaulted or zombie.vault_blocked
	local speed = zombie.mini_speed or dancing_speed or (pole_lost and def.vault_landed_speed) or def.speedCells or 0.13
	if zombie.kind == "LadderZombie" and zombie.armor2_hp <= 0 then
		speed = 0.09
	elseif zombie.kind == "MinerZombie" and not zombie.underground then
		speed = 0.13
	elseif zombie.armored_speed then
		speed = Rules.armored_giant.walk_cells * zombie.armored_speed
	elseif zombie.scholar_angry then
		speed = speed * 10
	end
	local kelped = (zombie.kelp_until or 0) > self.time and 0.5 or 1
	return speed * kelped * (zombie.gatling_speed or 1) * (self.level.speed_mult or 1)
		* (zombie.god_speed_mult or 1)
end

local function zombie_rage(zombie, def)
	if Rules.newspaper_zombies[zombie.kind] then
		local timing = zombie.gatling_speed and Rules.gatling_paper or Rules.newspaper
		return zombie.paper_angry and timing.angry_speed or 1
	end
	return def.rage and zombie.hp < zombie.max_hp * 0.5 and 1.5 or 1
end

local function zombie_walk_speed(self, zombie, def, cold, rage, dancing_speed)
	local walk = Rules.zombie_walk[zombie.kind]
	local cells
	if walk then
		local base = (zombie.in_water and walk.swim)
			or (zombie.flying and walk.airborne)
			or (zombie.fast_walk and walk.fast)
			or (zombie.paper_angry and walk.angry)
			or (zombie.armor2_hp <= 0 and walk.disarmed)
			or ((zombie.vaulted or zombie.vault_blocked or zombie.trident_spent) and walk.unarmed)
			or walk.normal
		if walk.bounce and pogo_armed(zombie) then
			base = zombie.pogo_paused and 0 or (zombie.pogo_wait or 0) > 0 and walk.crossing or walk.bounce
		end
		cells = base * self:zombie_animation_rate(zombie)
	else
		cells = zombie_move_cells(self, zombie, def, dancing_speed) * rage
	end
	if zombie.charmed and zombie.kind == "MachineNutZombie" then
		local slope = self.board:roof_land_height(zombie.x) < 0 and 0.5 or 1
		return cells * slope * (zombie.roll_factor or 1) * self.board.cw * cold
	end
	return cells * self.board.cw * cold
		* (zombie.roll_factor or 1) * (1 + (zombie.roll_boost or 0))
end

do
	function World.sample_hermite(curve, frame)
		for i = 2, #curve do
			local right = curve[i]
			if frame < right[1] then
				local left = curve[i - 1]
				local span = right[1] - left[1]
				local t = (frame - left[1]) / span
				local u = 1 - t
				return (1 + 2 * t) * u * u * left[2] + t * u * u * span * left[3]
					+ (3 - 2 * t) * t * t * right[2] - u * t * t * span * (right[4] or right[3])
			end
		end
		return curve[#curve][2]
	end

	local function stride_delta(curve, frame, advance)
		if advance == 0 then return frame, 0 end
		local next_frame = frame + advance
		local loops = next_frame // curve.frames
		next_frame = next_frame % curve.frames
		return next_frame, loops + World.sample_hermite(curve, next_frame) - World.sample_hermite(curve, frame)
	end

	function World:advance_zombie_stride(zombie, dt, cold, walking)
		local walk = Rules.zombie_walk[zombie.kind]
		if not walk or not walk.stride then return false end
		local mode = zombie.in_water and walk.swim and "swim" or zombie.fast_walk and "fast" or "normal"
		local curve = walk.stride[mode]
		if not curve then return false end
		local frames_per_second = 60 * curve.rate
		local rate = frames_per_second * self:zombie_animation_rate(zombie) * cold
		if rate == 0 then return true end

		local frame = (zombie.stride_frame or 0) % curve.frames
		local weight = zombie.stride_weight or (zombie.stride_frame and 1 or (walking and 1 or 0))
		local losewalk_phase = zombie.fast_walk and 7.5 or 6
		if zombie.stride_door and zombie.armor2_hp <= 0 then
			-- 行走中丢门立即切到 losewalk 相位；啃咬中丢门等攻击片段退出后再切。
			-- 切换本身不产生位移。
			if walking and not zombie.stride_stopping then
				frame = losewalk_phase
			else
				zombie.stride_losewalk = true
			end
			zombie.stride_door = nil
		end
		if walking and zombie.stride_losewalk then
			frame = losewalk_phase
			zombie.stride_losewalk = nil
		elseif walking and zombie.stride_stopping then
			frame = 0
		end
		zombie.stride_stopping = not walking or nil
		if not walking and weight == 0 then
			zombie.stride_frame, zombie.stride_weight = frame, 0
			return true
		end

		local goal = walking and 1 or 0
		local blend_time = math.min(dt, math.abs(goal - weight) * 0.25)
		local next_weight = weight + (walking and 1 or -1) * blend_time / 0.25
		local blend, steady
		frame, blend = stride_delta(curve, frame, rate * blend_time)
		frame, steady = stride_delta(curve, frame, walking and rate * (dt - blend_time) or 0)
		-- 啃咬与走路的混合只保留走路一侧的位移。累计后交给下一次物理步。
		local distance = (blend * (weight + next_weight) * 0.5 + steady) * walk[mode] * curve.frames / frames_per_second
		local direction = (zombie.moving_right or zombie.charmed) and 1 or -1
		zombie.stride_frame, zombie.stride_weight = frame, next_weight
		local dx = direction * distance * self.board.cw
			* (zombie.roll_factor or 1) * (1 + (zombie.roll_boost or 0))
		zombie.stride_dx = (zombie.stride_dx or 0) + dx
		-- 投手读取单次动画更新的根位移速率，物理步结算前后都使用同一份样本。
		zombie.stride_vx = math.abs(dx) * 1.35 / self.board.cw >= 0.00001 and dx / dt or 0
		return true
	end
end

local function aim_lob(self, shot, target, duration)
	local board = self.board
	-- ColliderPosition 是碰撞框顶边中心，屋顶的高度差也参与近身判定。
	local x, cy, _, height = self:lob_body_box(target)
	local y = board:physics_y(target.x, cy - height / 2)
	local dx = (x - shot.x) * 1.35 / board.cw
	local dy = (y - board:physics_y(shot.x, shot.y)) * board:unity_row_height() / board.ch
	local close = dx * dx + dy * dy < 1.5 ^ 2
	local travel = shot.kind ~= "gold_bomb" and close and 0.1 or duration or 1.5
	-- 击飞时刚体横向停住，当前竖速参与预判。普通步态的原始根位移沿水平方向。
	if target.squash_launch_vy then
		y = y - target.squash_launch_vy * travel * board.ch / board:unity_row_height()
	elseif target.stride_vx ~= nil then
		x = x + travel * target.stride_vx
	else
		if target.state == "walk" and not target.reroute_row and not target.garlic_wait and not target.ladder_target
			and not target.roll_stopped and not target.brain_bite_timer and not target.balloon_fall_left and not target.portal_left
			and (target.freeze_timer or 0) <= 0 and (target.butter_timer or 0) <= 1e-9 then
			local def = Rules.zombies[target.kind]
			local cold = (target.slow_timer > 0 and COLD_SPEED or 1) * (target.portal_hole_speed or 1)
			local speed = zombie_walk_speed(self, target, def, cold, zombie_rage(target, def))
			x = x + travel * speed * (target.moving_right and 1 or -1)
		end
		if target.roof_shadow_y then
			y = y + (roof_shadow_target(board, target) - target.roof_shadow_y) * travel
		end
	end
	y = y - board:physics_y(x, 0)
	-- 以发射时的位置和速度算落点，后续击退或冻结只影响僵尸。
	aim_arc(shot, { id = target.id, x = x, y = y, row = target.row }, travel)
end

function World:thrower_vision_x()
	local board = self.board
	return board:col_center(board.cols + Rules.thrower_vision_cells)
end

function World:lob_umbrella_for(row, x)
	local board = self.board
	local first_col = math.floor((x - board.left) / board.cw + 0.5) + 1
	for col = math.max(1, first_col), board.cols do
		local plant = self:plant_at(col, row)
		while plant do
			if plant.kind == "CabbageUmbrella" and targetable(plant) then
				return plant
			end
			plant = plant.on
		end
	end
end

local function launch_arc(self, kind, source, target, damage)
	local p = aim_arc({
		id = self.next_id, kind = kind, x = source.x, y = source.y - self.board.ch * 0.65,
		row = target.row, dmg = damage,
	}, target)
	self.next_id = self.next_id + 1
	self.projectiles[#self.projectiles + 1] = p
	return p
end

function World:cannon_is_ready(col, row)
	col, row = math.tointeger(col), math.tointeger(row)
	if not col or not row or col < 1 or col > self.board.cols or row < 1 or row > self.board.rows then
		return false
	end
	local plant = self:plant_at(col, row)
	while plant and not plant.cannon_ready_at do
		plant = plant.on
	end
	return self.state == "playing" and plant and not plant.cannon_shot
		and plant.cannon_ready_at <= self.time + 1e-9, plant
end

function World:fire_cannon(from_col, from_row, col, row, x, y)
	col, row = math.tointeger(col), math.tointeger(row)
	local ready, plant = self:cannon_is_ready(from_col, from_row)
	local board = self.board
	if not ready or not col or not row or col < 1 or col > board.cols or row < 1 or row > board.rows then
		return false
	end
	if x == nil and y == nil then
		-- 旧命令只给行列，仍按格中心瞄准。
		x, y = board:col_center(col), board:row_bottom(row) - board.ch / 2
	else
		x, y = math.tointeger(x), math.tointeger(y)
		if not x or not y then
			return false
		end
		local aim_col, aim_row = board:cell_at(x, y)
		if aim_col ~= col or aim_row ~= row then
			return false
		end
	end
	-- 入膛事件会先开放瞄准，射击动作仍须等入膛状态退出。
	local push_exit_at = plant.cannon_ready_at - CANNON_PUSH_READY + CANNON_PUSH_EXIT
	plant.cannon_shot = {
		-- 炮弹目标沿用行底坐标存储，落地时还原玩家选中的格内点。
		target = { id = 0, x = x, y = y + board.ch / 2, row = row },
		start_at = math.max(self.time, push_exit_at),
	}
	plant.cannon_ready_at = self.time + Rules.plants[plant.kind].interval + CANNON_PUSH_READY
	return true
end

function World:ready_doom_fume(col, row)
	if not self.level.adventure or self.state ~= "playing" then
		return nil
	end
	col, row = math.tointeger(col), math.tointeger(row)
	if not col or not row or col < 1 or col > self.board.cols or row < 1 or row > self.board.rows then
		return nil
	end
	local plant = self:plant_at(col, row)
	while plant and plant.kind ~= "DoomFume" do
		plant = plant.on
	end
	if plant and plant.hp > 0 and not plant.asleep
		and (plant.doom_fume_ready_at or 0) <= self.time + 1e-9
		and (plant.doom_fume_shoot_until or 0) <= self.time + 1e-9 then
		return plant
	end
	return nil
end

function World:fire_doom_fume(col, row)
	local plant = self:ready_doom_fume(col, row)
	if not plant then
		return false
	end
	plant.doom_fume_ready_at = self.time + DOOM_FUME_RELOAD
	plant.doom_fume_hit_at = self.time + DOOM_FUME_HIT
	plant.doom_fume_shoot_until = self.time + DOOM_FUME_SHOOT_TIME
	plant.anim = "shoot"
	return true
end

local function update_doom_fume(self, plant, def)
	if plant.doom_fume_hit_at and self.time >= plant.doom_fume_hit_at - 1e-9 then
		plant.doom_fume_hit_at = nil
		-- 动画事件发生时才查找目标。倒序遍历，避免同一喷击命中新生成的敌人。
		for index = #self.zombies, 1, -1 do
			local zombie = self.zombies[index]
			if zombie.row == plant.row and zombie.x >= plant.x and flat_target(self, zombie, false)
				and not zombie.big_jump_vy and not zombie.bungi_timer then
				damage_fume(self, zombie, def.dmg)
			end
		end
		local x, y = muzzle_at(self, plant, def)
		emit(self, { type = "shoot", kind = plant.kind, row = plant.row, x = x, y = y, fume_end = self.board.right })
	end
	if (plant.doom_fume_shoot_until or 0) > self.time + 1e-9 then
		plant.anim = "shoot"
	elseif (plant.doom_fume_ready_at or 0) > self.time + 1e-9 then
		plant.anim = "rest"
	else
		plant.anim = "idle"
	end
end

local function launch_cannon(self, plant, target, damage)
	local spec = Rules.cannon_flight
	local x, y = self:lob_muzzle(plant, spec)
	self.projectiles[#self.projectiles + 1] = {
		id = self.next_id, kind = "cannon", x = x, y = y, row = target.row, dmg = damage,
		arc_target = target, cannon_ascent_steps = spec.ascent_steps,
	}
	self.next_id = self.next_id + 1
end

local function update_cannon(self, plant, def)
	local shot = plant.cannon_shot
	if shot then
		local elapsed = self.time - shot.start_at
		if elapsed < -1e-9 then
			plant.anim = "charge"
			return
		end
		if shot.target and elapsed >= CANNON_RELEASE - 1e-9 then
			launch_cannon(self, plant, shot.target, def.dmg)
			emit(self, { type = "shoot", kind = plant.kind, x = plant.x, y = plant.y })
			shot.target = nil
		end
		if elapsed < CANNON_SHOOT_EXIT - 1e-9 then
			plant.anim = "shooting"
			return
		end
		plant.cannon_shot = nil
	end

	local charge_elapsed = self.time - plant.cannon_ready_at + CANNON_PUSH_READY
	if charge_elapsed < -1e-9 then
		plant.anim = "idle"
	elseif charge_elapsed < CANNON_PUSH_EXIT - 1e-9 then
		plant.anim = "charge"
	else
		plant.anim = "idle2"
	end
end

local function coffee_target(self, col, row)
	col, row = math.tointeger(col), math.tointeger(row)
	if not self.money or not self.gold_tool or not col or not row
		or col < 1 or col > self.board.cols or row < 1 or row > self.board.rows or self.state ~= "playing" then
		return nil
	end
	local plant = self:plant_at(col, row)
	while plant do
		local upgrade = GOLD_UPGRADE[plant.kind]
		local cost = upgrade and 1000 or GOLD_COST[plant.kind]
		if upgrade == "GoldCorn" then
			cost = 2000
		elseif upgrade == "GoldPot" then
			cost = 2000
			for _, other in ipairs(self.plants) do
				if other.kind == "GoldPot" then
					cost = cost * 2
				end
			end
		end
		if cost and self.money >= cost and (plant.gold_ready_at or 0) <= self.time + 1e-9 then
			return plant, cost, upgrade
		end
		plant = plant.on
	end
end

function World:can_gold_coffee(col, row)
	return coffee_target(self, col, row) ~= nil
end

function World:lob_muzzle(plant, spec)
	local board = self.board
	local x = plant.x + spec.muzzle_x * board.cw / 1.35
	-- 先在植株落点上加枪口高度，再换算为出弹横坐标处的棋盘纵坐标。
	local y = board:physics_y(plant.x, plant.y) - spec.muzzle_y * board.ch / board:unity_row_height()
	return x, y - board:physics_y(x, 0)
end

local function gold_power(self, plant)
	local def = Rules.plants[plant.kind]
	local timing = Rules.gold_casts[plant.kind]
	plant.gold_ready_at, plant.hp = self.time + 2, def.hp
	plant.gold_cast_at, plant.gold_release = self.time, 1
	-- 大招切换攻击动作，普通攻击尚未到达的动画事件随之取消。
	plant.lob_shot_at, plant.lob_kind = nil, nil
	plant.anim, plant.anim_timer = timing.anim, 0
	emit(self, { type = "gold_power", x = plant.x, y = plant.y })
end

function World:release_gold_power(plant, def)
	if plant.kind == "GoldCabbage" then
		local spec = Rules.gold_cabbage
		local x, y = self:lob_muzzle(plant, spec)
		for _, z in ipairs(self.zombies) do
			if lob_target(z, true) then
				local shot = launch_arc(self, "gold_cabbage", plant, z, def.dmg * 2)
				shot.x, shot.y = x, y
				shot.execution, shot.lob_flight = spec.execution, true
				aim_lob(self, shot, z, spec.flight)
			end
		end
	else
		local target, distance
		local board = self.board
		local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
		local from_y = board:physics_y(plant.x, plant.y)
		local vision = self:thrower_vision_x()
		for _, z in ipairs(self.zombies) do
			if z.x >= vision or not lob_target(z, true) then
				goto next_target
			end
			-- 索敌比较实体轴点的距离，屋顶需包含坡度和僵尸实时高度。
			local dx = (z.x - plant.x) * ux
			local dy = (board:physics_y(z.x, board:zombie_shadow_y(z)) - from_y) * uy
				- (z.squash_launch_height or 0)
			local dist = dx * dx + dy * dy
			if not target or z.row == plant.row and target.row ~= plant.row
				or (z.row == plant.row) == (target.row == plant.row) and dist < distance then
				target, distance = z, dist
			end
			::next_target::
		end
		if target then
			local spec = Rules.gold_bomb
			local shot = launch_arc(self, "gold_bomb", plant, target, spec.damage)
			shot.x, shot.y = self:lob_muzzle(plant, spec)
			shot.lob_flight = true
			aim_lob(self, shot, target, spec.flight)
		end
	end
end

function World:update_gold_cast(plant, def)
	local timing = Rules.gold_casts[plant.kind]
	local elapsed = self.time - plant.gold_cast_at
	local release = timing.release[plant.gold_release]
	while release and elapsed + 1e-9 >= release do
		self:release_gold_power(plant, def)
		plant.gold_release = plant.gold_release + 1
		release = timing.release[plant.gold_release]
	end
	if elapsed + 1e-9 >= timing.duration then
		plant.gold_cast_at, plant.gold_release, plant.anim = nil, nil, "idle"
	end
end

function World:gold_coffee(col, row)
	local plant, cost, upgrade = coffee_target(self, col, row)
	if not plant then
		return false, "目前无法使用金咖啡豆"
	end
	self.money = self.money - cost
	self.sun = math.min(Rules.adventure_sun.max_balance, self.sun + cost // 500 * 25)
	if upgrade == "GoldPot" then
		-- 花盆升级需要保留上方植株和罩壳，不能调用移除整个地块的升级流程。
		plant.kind = upgrade
		plant.max_hp = Rules.plants[upgrade].hp
		plant.hp = plant.max_hp
		if plant.occupant and GOLD_COST[plant.occupant.kind] then
			gold_power(self, plant.occupant)
		end
	elseif upgrade then
		gold_power(self, upgrade_plant(self, plant, upgrade))
	else
		gold_power(self, plant)
		if plant.on and plant.on.kind == "GoldPot" then
			for _, other in ipairs(self.plants) do
				local price = GOLD_COST[other.kind]
				if other ~= plant and price and price <= cost and other.on and other.on.kind == "GoldPot"
					and (other.gold_ready_at or 0) <= self.time + 1e-9 then
					gold_power(self, other)
				end
			end
		end
	end
	return true
end

-- 攻击动画在第 36、52、68、84 帧触发喷击。
local GLOOM_FIRST_PULSE = 36 / 60
local GLOOM_PULSE_GAP = 16 / 60
local function star_target(self, x, y, vx, vy, length)
	local best, distance
	for _, zombie in ipairs(self.zombies) do
		if flat_target(self, zombie, false) then
			local dx = zombie.x - x
			local dy = zombie.y - self.board.ch * 0.45 - y
			local ahead = dx * vx + dy * vy
			if ahead >= 0 and ahead <= length and math.abs(dx * vy - dy * vx) <= self.board.cw * 0.22
				and (not distance or ahead < distance) then
				best, distance = zombie, ahead
			end
		end
	end
	return best, distance
end

local function gloom_target(self, plant, zombie)
	return flat_target(self, zombie, false) and math.abs(plant.row - zombie.row) <= 1
		and in_circle(self, plant, zombie, 200 / 135)
end

local function gloom_pulse(self, plant, def)
	emit(self, { type = "gloom_pulse", row = plant.row, x = plant.x, y = plant.y })
	-- 破甲等亡语生成的敌人等下一次喷击再结算。
	local count = #self.zombies
	for i = 1, count do
		local z = self.zombies[i]
		if gloom_target(self, plant, z) then
			damage_fume(self, z, def.dmg)
		end
	end
end

-- 射手开火：按 projectile 族生成子弹，或直接结算喷菇/地刺。
function World:fire_projectile(plant, def, phase, pea_shot)
	local proj = def.projectile or "pea"
	local mx, my = muzzle_at(self, plant, def)
	local thrower = Rules.throwers[plant.kind]
	local pea_shot_frames = Rules.pea_shot_frames[plant.kind]
	local flat_muzzle = Rules.flat_pea_muzzles[plant.kind]
	local flat_speed = (pea_shot_frames or plant.kind == "ThreePeater")
		and self.board.cw * Rules.flat_pea_speed_cells or nil
	local kind = plant.kind == "Threekelp" and "kelp" or plant.kind == "CherrySplit" and "cherry"
		or proj == "snow" and "snow" or plant.kind == "SeaShroom" and "spore"
		or plant.kind == "PeaSunflower" and "sun_pea" or plant.kind == "PortalPea" and "portal_pea" or "pea"
	local muzzle_dy = my - plant.y
	local function add(row, opts)
		if row < 1 or row > self.board.rows then
			return nil
		end
		opts = opts or {}
		local shot_dmg = opts.dmg or plant.god_dmg or def.dmg
		if self.god and not opts.god_raw then
			shot_dmg = self.god:projectile_damage(plant, def, shot_dmg, opts.kind or kind)
		end
		local range = def.range_cells
		if not (opts.arc or opts.arc_target or opts.homing or opts.cattail_target or opts.vx or opts.dir == -1) then
			range = flat_range(self, plant.x, def, range, opts.air_only)
		end
		local p = {
			id = self.next_id,
			kind = opts.kind or kind,
			row = row,
			x = opts.x or (mx + (opts.x_offset or 0)),
			end_x = range and plant.x + self.board.cw * range,
			-- 跨行弹道要跟着目标行走：只改 row 不改 y 会把三发豌豆叠在同一行。
			y = opts.y or (self.board:row_bottom(row) + muzzle_dy),
			contact_y = opts.contact_y,
			dmg = shot_dmg,
			god_source = plant.kind,
			god_plant = self.god and plant or nil,
			art = Rules.shot_art[plant.kind],
			hit_kind = Rules.shot_hit[plant.kind],
			slow = def.slow,
			-- 冰豆每次命中累计 10 点冻结值；其他弹道不参与。
			freeze_value = kind == "snow" and ICE_PEA_FREEZE_VALUE or nil,
			dir = opts.dir or 1,
			rebound = opts.rebound,
			flat_speed = flat_speed,
			roof_height = (flat_speed or opts.star_flight) and self.board.key == "Roof" and Rules.roof_pea.height or nil,
			vx = opts.vx,
			vy = opts.vy,
			splash = opts.splash,
			splash_radius = opts.splash_radius,
			pierce = opts.pierce,
			pierce_left = opts.pierce_left,
			arc = opts.arc,
			arc_target = opts.arc_target,
			target_x = opts.target_x,
			threepeater_y = opts.threepeater_y,
			threepeater = opts.threepeater,
			homing = opts.homing,
			cattail_target = opts.cattail_target,
			magnetic = plant.kind == "MagnetCactus" or plant.kind == "MagnetStar",
			iron_star = plant.kind == "IronStar" or nil,
			iron_pea = plant.kind == "IronPea" or nil,
			star_weapon = opts.star_weapon,
			star_flight = opts.star_flight,
			air_target = opts.air_target or def.air_target,
			air_only = opts.air_only,
			charm = def.charm == true,
			can_ignite = TORCH_PEAS[plant.kind],
		}
		if flat_muzzle then
			local board = self.board
			local anchor = p.dir < 0 and Rules.flat_pea_rear_muzzle or flat_muzzle
			p.x = plant.x + anchor[1] * board.cw / 1.35
			p.contact_y = board:physics_y(plant.x, plant.y) - anchor[2] * board.ch / board:unity_row_height()
		end
		self.next_id = self.next_id + 1
		self.projectiles[#self.projectiles + 1] = p
		-- 碰撞挂点沿用物理坐标，画面从当前姿态的嘴口接入弹道。保留专用投掷、星弹和整行齐射的起点。
		if not (thrower or proj == "star" or opts._god_extra or opts.arc or opts.arc_target or opts.vx) then
			p.launch_id, p.launch_time = plant.id, self.time
			p.launch_x, p.launch_y = p.x - (opts.x_offset or 0), p.y
			p.launch_row = plant.row
		end
		if self.god and not opts._god_extra then
			local extra = self.god:extra_shots(plant, kind)
			for i = 1, extra do
				local ep = {}
				for k, v in pairs(p) do ep[k] = v end
				ep.id = self.next_id
				ep.x = p.x + i * 6
				ep._god_extra = true
				self.next_id = self.next_id + 1
				self.projectiles[#self.projectiles + 1] = ep
			end
		end
		return p
	end

	if self.god and plant.kind == "UltimateGatling" then
		self.god:on_ultimate_gatling_fire(self, plant, add)
	elseif self.god and plant.kind == "UltimateExplodeCannon" then
		self.god:on_explode_cannon_fire(self, plant, def)
	end

	local fired, shot_anim, fume_end = false, "shoot", nil
	if pea_shot_frames then
		if phase == "pea_release" or self:pea_has_target(plant, def) then
			if proj == "split" then
				if pea_shot ~= 2 then add(plant.row) end
				fired = add(plant.row, { x = plant.x, dir = -1, rebound = true }) ~= nil
			else
				local shot = add(plant.row)
				if shot and plant.kind == "PeaSunflower" then
					plant.sun_shots = ((plant.sun_shots or 0) + 1) % 3
					shot.sun_on_hit = plant.sun_shots == 0
				end
				fired = shot ~= nil
			end
		end
	elseif plant.kind == "GloomShroom" then
		for _, zombie in ipairs(self.zombies) do
			if gloom_target(self, plant, zombie) then
				plant.gloom_left = 4
				plant.gloom_wait = GLOOM_FIRST_PULSE
				fired, shot_anim = true, "attack"
				break
			end
		end
	elseif proj == "fume" then
		local ice_fume = plant.kind == "IceFumeShroom"
		local through_shield = plant.kind == "FumeShroom" or ice_fume
		local range = (ice_fume and 700 / 135 or 4) * self.board.cw
		fume_end = plant.x + range
		-- 同一喷只结算开火时已经在场的目标。
		local zombie_count = #self.zombies
		local rows = { plant.row }
		if def.aoe then
			rows[2] = plant.row - 1
			rows[3] = plant.row + 1
		end
		for _, row in ipairs(rows) do
			if row >= 1 and row <= self.board.rows then
				for i = 1, zombie_count do
					local z = self.zombies[i]
					if hostile(z) and z.state ~= "thrown" and z.row == row
						and z.x >= plant.x - self.board.cw * 0.2
						and z.x <= plant.x + range
						and (not z.flying or def.air_target) then
						if through_shield then
							damage_fume(self, z, def.dmg)
						else
							damage_zombie(self, z, def.dmg, "fume")
						end
						if ice_fume and z.state ~= "die" then
							apply_cold(z, def.slow)
							add_freeze_value(self, z, 5)
						end
						fired = true
					end
				end
			end
		end
	elseif thrower then
		local target
		local winter = plant.kind == "WinterMelon"
		local portal_melon = plant.kind == "PortalMelon"
		local melon = plant.kind == "Melonpult" or winter or portal_melon
		local ordinary_corn = plant.kind == "Cornpult"
		local portal_corn = plant.kind == "PortalCorn" and Rules.portal_corn
		local vision = self:thrower_vision_x()
		for _, zombie in ipairs(self.zombies) do
			if zombie.row == plant.row and lob_target(zombie, true)
				and zombie.x > plant.x and zombie.x < vision and (not target or zombie.x < target.x) then
				target = zombie
			end
		end
		local pending = phase == "lob_release" and plant.lob_kind
		if target or pending then
			local corn = portal_corn and def.dmg + portal_corn.butter_bonus or CORN_PULTS[plant.kind]
			local lob = corn and Rules.corn or melon and Rules.melon or Rules.cabbage
			local kind = pending or "cabbage"
			if not pending then
				if corn then
					local pot = plant.on and plant.on.kind
					local odds = (pot == "CornPot" or pot == "SuperCaltropPot") and 2 or 4
					kind = self.rng(odds) == 1 and "butter" or "kernel"
				elseif melon then
					kind = "melon"
				elseif plant.kind == "GoldCabbage" then
					kind = "gold_cabbage"
				end
			end
			shot_anim = kind == "butter" and "shoot2" or "shoot"
			if phase == "windup" then
				plant.lob_shot_at, plant.lob_kind = self.time + thrower.release, kind
				plant.anim, plant.anim_timer = shot_anim, thrower.shoot_exit
				return true
			end
			local opts = { kind = kind, dmg = kind == "butter" and corn or def.dmg }
			if portal_corn then
				local board = self.board
				opts.x = plant.x + portal_corn.muzzle_x * board.cw / 1.35
				opts.y = plant.y - portal_corn.muzzle_y * board.ch / board:unity_row_height()
			else
				opts.x, opts.y = self:lob_muzzle(plant, lob)
			end
			local shot = add(plant.row, opts)
			shot.lob_flight = true
			shot.lob_large_corn = ordinary_corn or nil
			shot.portal_corn = portal_corn and true or nil
			shot.winter_melon = winter or nil
			shot.portal_melon = portal_melon or nil
			if kind == "butter" and not portal_corn and self.money and (self.level.adventure or plant.kind == "GoldCorn") then
				shot.coin_value = Rules.adventure_coin.butter_values[plant.kind]
			end
			shot.melon_pot = melon and plant.on and plant.on.kind == "MelonPot" or nil
			local umbrella = self:lob_umbrella_for(plant.row, shot.x)
			local flight = portal_corn and portal_corn.flight or 1.5
			if umbrella then
				shot.lob_umbrella = umbrella
				aim_arc(shot, { id = umbrella.id, x = umbrella.x, y = umbrella.y, row = umbrella.row }, flight)
			elseif not target then
				local x = self.board:col_center(self.board.cols)
				aim_arc(shot, { id = 0, x = x, y = plant.y, row = plant.row }, flight)
			else
				aim_lob(self, shot, target, flight)
			end
			fired = true
		end
	elseif proj == "lob" or proj == "cannon" then
		local z = proj == "cannon" and nearest_any(self, plant.x)
			or nearest_in_row(self, plant.row, plant.x, self.board.right + 80)
		if z then
			fired = add(z.row, {
				arc = true,
				target_x = z.x,
				splash = true,
				splash_radius = proj == "cannon" and self.board.cw * 1.5 or self.board.cw,
			}) ~= nil
		end
	elseif plant.kind == "Cactus" or plant.kind == "LanternCactus" or plant.kind == "MagnetCactus" then
		local lantern = plant.kind == "LanternCactus"
		local release = phase == "lantern_release"
		local air = release and plant.lantern_air or false
		local range = flat_range(self, plant.x, def, def.range_cells, true)
		local limit = range and plant.x + range * self.board.cw or math.huge
		if not release then
			for _, z in ipairs(self.zombies) do
				if hostile(z) and z.flying and z.row == plant.row and z.x >= plant.x and z.x <= limit then
					air = true
					break
				end
			end
		end
		if release or air or target_in_row(self, plant.row, plant.x, def) then
			local options = { kind = "cactus", air_only = air }
			shot_anim = air and "shoot2" or "shoot1"
			if lantern then
				if phase == "windup" then
					local timing = Rules.lantern_cactus
					-- 按 Animator 的播放速率换算片段事件时刻。
					plant.lantern_air = air
					plant.lantern_shot_at = self.time + (air and timing.air_release or timing.ground_release)
					plant.lantern_second_at = air and self.time + timing.air_second or nil
					plant.anim, plant.anim_timer = shot_anim, air and timing.air_clip or timing.ground_clip
					return true
				end
				local light = Fog.light_at(self.plants, plant.col, plant.row)
				if light >= 2 then
					local damage = def.dmg * (air and 3 or 1) * (light >= 3 and 2 or 1)
					-- 光束在发射时命中同行前方的合格目标，并分别结算二类防具与本体一侧。
					for index = #self.zombies, 1, -1 do
						local zombie = self.zombies[index]
						if zombie.row == plant.row and zombie.x >= plant.x and zombie.x <= limit
							and air == zombie.flying and flat_target(self, zombie, air) then
							damage_fume(self, zombie, damage, "lantern_laser")
						end
					end
					local end_x = math.min(self.board.right + 80, limit)
					emit(self, { type = "lantern_laser", x = math.min(mx, end_x), y = my, end_x = end_x })
					emit(self, { type = "shoot", kind = plant.kind, row = plant.row, x = mx, y = my })
					return true
				end
				options.pierce = light == 1
				options.pierce_left = light == 1 and 2 or nil
				if release then
					add(plant.row, options)
					emit(self, { type = "shoot", kind = plant.kind, row = plant.row, x = mx, y = my })
					return true
				end
			end
			fired = add(plant.row, options) ~= nil
		end
	elseif plant.kind == "ThreePeater" then
		local board, timing = self.board, Rules.threepeater
		if phase == "extra" or phase == "volley" then
			local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
			local extra = phase == "extra"
			local x = plant.x + (extra and timing.extra_x or timing.muzzle_x + timing.straight_offset) * ux
			local y = board:physics_y(plant.x, plant.y) - (extra and timing.extra_y or timing.muzzle_y) * uy
			add(plant.row, { x = x, y = y - board:physics_y(x, 0), contact_y = y, threepeater = "straight" })
			if extra then return true end
			local side_x = plant.x + timing.muzzle_x * ux
			for row = plant.row - 1, plant.row + 1, 2 do
				if row >= 1 and row <= board.rows then
					add(row, { x = side_x, y = y - board:physics_y(side_x, 0), contact_y = y, threepeater = "side" })
				else
					plant.threepeater_extra_at = self.time + timing.extra
				end
			end
			emit(self, { type = "shoot", kind = plant.kind, row = plant.row, x = x, y = y - board:physics_y(x, 0) })
			return true
		end
		if not plant.threepeater_shot_at and self:pea_has_target(plant, def, 1) then
			plant.threepeater_shot_at = self.time + timing.release
			plant.anim, plant.anim_timer = "shoot", timing.shoot_exit
			return true
		end
		return false
	elseif proj == "multi" then
		-- 三线射手：三行里任意一路有目标才开火，不能空放三发。
		local any = false
		local first_row = math.max(1, plant.row - 1)
		local last_row = math.min(self.board.rows, plant.row + 1)
		for r = first_row, last_row do
			if target_in_row(self, r, plant.x, def) then
				any = true
			end
		end
		if any then
			local unit = self.board.cw / 1.35
			for r = first_row, last_row do
				if plant.kind == "Threekelp" and r ~= plant.row then
					fired = add(r, { y = my, threepeater_y = self.board:row_bottom(r) - unit }) ~= nil or fired
				else
					fired = add(r) ~= nil or fired
				end
			end
			for extra = 1, 2 - (last_row - first_row) do
				local offset = plant.kind == "Threekelp" and unit * 0.5 or -18 * extra
				add(plant.row, { x_offset = offset })
			end
		end
	elseif Rules.star_flight.kinds[plant.kind] then
		if phase == "star_release" or self:star_search_target(plant) then
			local board = self.board
			local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
			local shadow_y = board:physics_y(plant.x, plant.y)
			local weapon = plant.kind == "JackboxStar" and "jackbox" or plant.kind == "PickaxeStar" and "pickaxe" or nil
			for _, muzzle in ipairs(Rules.star_flight.muzzles) do
				local x, y = plant.x + muzzle[1] * ux, shadow_y - muzzle[2] * uy
				add(plant.row, { kind = "star", x = x, y = y - board:physics_y(x, 0), contact_y = y,
					vx = muzzle[3], vy = muzzle[4], star_weapon = weapon, star_flight = true })
			end
			fired = true
		end
	elseif proj == "star" then
		-- 五向：任意一行有目标才发；五个方向在当前可用的行里各发一发。
		if target_anywhere(self, def) then
			for r = 1, self.board.rows do
				fired = add(r) ~= nil or fired
			end
		end
	elseif plant.kind == "CattailPlant" then
		local target = cattail_target(self)
		if target then
			add(plant.row, { kind = "cactus", x_offset = -20, cattail_target = target })
			add(plant.row, { kind = "cactus", cattail_target = target })
			fired = true
		end
	elseif proj == "homing" then
		local z = nearest_any(self, plant.x, true)
		if z then
			fired = add(z.row, { homing = true }) ~= nil
		end
	else
		-- 直线射手：本行前方必须有目标。
		if target_in_row(self, plant.row, plant.x, def) then
			fired = add(plant.row) ~= nil
		end
	end

	if fired then
		if phase ~= "lob_release" and (not pea_shot or pea_shot == 1) then
			plant.anim = shot_anim
			plant.anim_timer = plant.kind == "GloomShroom" and def.interval or 0.5
		end
		if plant.kind ~= "GloomShroom" then
			emit(self, { type = "shoot", kind = plant.kind, row = plant.row, x = mx, y = my, fume_end = fume_end })
		end
	end
	return fired
end

function World:summon_ally(plant, def)
	local n = 0
	for _, z in ipairs(self.zombies) do
		if z.charmed and z.summoned then
			n = n + 1
		end
	end
	if n >= 2 then
		return false
	end
	local entry = SUMMON_TABLE[plant.kind]
	local kind = entry and (is_water_row(self, plant.row) and entry.water or entry.land) or "NormalZombie"
	if not Rules.zombies[kind] then
		kind = "NormalZombie"
	end
	local z = self:spawn_zombie(kind, plant.row)
	if not z then
		return false
	end
	z.x = plant.x + self.board.cw * 0.5
	z.charmed = true
	z.summoned = true
	z.state = "walk"
	z.anim = "walk"
	emit(self, { type = "summon", kind = plant.kind, row = plant.row, x = z.x })
	return true
end

local MAGNET_FATAL_ARMOR = { BucketNutZombie = true, IronBalloonZombie = true, TallNutFootballZombie = true }
local MAGNET_BLOWER_WIND_AT = 23 / 60
local MAGNET_BLOWER_EXPIRES_AT = MAGNET_BLOWER_WIND_AT + 10
local LUMOS_MAGNET = {
	[0] = { radius_sq = 2 ^ 2, rows = 2, digest = 15 },
	[1] = { radius_sq = 5 ^ 2, rows = 3, digest = 11 },
	[2] = { radius_sq = 6 ^ 2, rows = 4, digest = 7.5 },
	[3] = { radius_sq = 7 ^ 2, rows = 5, digest = 5 },
}

function World:start_miner_phase(zombie, phase)
	zombie.miner_phase = phase
	zombie.miner_clip_time = Rules.miner[phase].from
	zombie.miner_phase_at = self.time
end

function World:touch_miner_barrier(zombie, row)
	if not row then
		return false
	end
	for i = 1, row.n do
		local plant = row[i]
		if Rules.miner.barriers[plant.kind] and targetable(plant)
			and math.abs(plant.x - zombie.x) <= Rules.zombie_attack_range + 14 then
			self:start_miner_phase(zombie, "surprise")
			return true
		end
	end
	return false
end

function World:update_miner_phase(zombie, dt, anim_speed)
	-- 磁力菇先于僵尸更新。记录阶段的起始帧，避免同一逻辑帧提前跑完整帧动画。
	if self.time <= zombie.miner_phase_at then
		return
	end
	local phase = zombie.miner_phase
	local timing = Rules.miner[phase]
	zombie.miner_clip_time = zombie.miner_clip_time + dt * timing.rate * (phase == "dizzy" and anim_speed or 1)
	if zombie.miner_clip_time + 1e-9 >= timing.to then
		zombie.underground = false
		if phase == "rise" then
			self:start_miner_phase(zombie, "dizzy")
		else
			zombie.miner_phase, zombie.miner_clip_time, zombie.miner_phase_at = nil, nil, nil
		end
	end
end

local function magnet_equipment(zombie)
	local kind = zombie.kind
	if kind == "MinerZombie" then
		return zombie.metal and zombie.underground and not zombie.miner_phase and "tool" or nil
	end
	-- 铁桶读报的报纸留在二类血池，武装铁桶豌豆的铁门可在下一次吸取。
	if Rules.bucket_carriers[kind] and zombie.armor_hp > zombie.armor2_hp then
		return "first"
	end
	if Rules.magnet_second_items[kind] and zombie.armor2_hp > 0 then
		return "second"
	end
	if not zombie.metal then
		return
	end
	if has_jackbox(kind) or POGO_ZOMBIES[kind] or zombie.underground or kind == "IronGargantuar" then
		return "tool"
	end
	if zombie.armor_hp > zombie.armor2_hp then
		return "first"
	end
end

local function update_magnet(self, plant, dt, basic)
	local remaining = (plant.magnet_timer or 0) - dt
	if remaining > 1e-9 then
		plant.magnet_timer = remaining
		return
	end
	local whole_lawn = plant.kind == "MagnetBlover"
	if plant.magnet_item then
		if whole_lawn then
			drop_magnet_item(self, plant)
		else
			for i, part in ipairs(self.equipment) do
				if part == plant.magnet_item then
					table.remove(self.equipment, i)
					break
				end
			end
			detach_equipment(plant.magnet_item)
		end
	end
	if plant.kind == "SeaMagnet" and (plant.magnet_timer or 0) > 0 then
		plant.magnet_digested = math.min((plant.magnet_digested or 0) + 1, 3)
	end
	local light = plant.kind == "LaternMagnet" and Fog.light_at(self.plants, plant.col, plant.row)
	local radius_sq, rows = 4 ^ 2, 2
	local digest = whole_lawn and 1 or plant.magnet_digested == 3 and 10 or 15
	if light then
		local params = LUMOS_MAGNET[math.min(3, light)]
		radius_sq, rows, digest = params.radius_sq, params.rows, params.digest
	end
	local board = self.board
	local units_per_x, units_per_y = 1.35 / board.cw, board:unity_row_height() / board.ch
	local center_x, center_y = plant.x, board:physics_y(plant.x, plant.y) - 0.5 / units_per_y
	local best, equipment, distance
	for _, zombie in ipairs(self.zombies) do
		local item = hostile(zombie) and magnet_equipment(zombie)
		if item and (not zombie.flying or not basic and zombie.kind ~= "IronBalloonZombie") then
			if whole_lawn then
				best, equipment = zombie, item
				break
			end
			if basic then
				if math.abs(zombie.row - plant.row) <= rows
					and circle_overlaps_box(center_x, center_y, units_per_x, units_per_y, radius_sq,
						self:zombie_collision_box(zombie)) then
					best, equipment = zombie, item
					break
				end
			else
				local gap = math.abs(zombie.x - plant.x) / board.cw
				if gap <= 3.5 and math.abs(zombie.y - plant.y) <= board.ch and (not distance or gap < distance) then
					best, equipment, distance = zombie, item, gap
				end
			end
		end
	end
	local ladder_key, ladder_id
	if basic and not best then
		for key, ladder in pairs(self.ladders) do
			if not ladder_key or key < ladder_key then
				-- 普通扶梯的中心相对格点右移 0.3、上移 0.6，盒宽高已乘 0.7 缩放。
				local ladder_x = ladder.x + 0.3 / units_per_x
				local ladder_y = board:physics_y(ladder.x, ladder.y) - 0.6 / units_per_y
				if whole_lawn or math.abs(ladder.row - plant.row) <= rows
					and circle_overlaps_box(center_x, center_y, units_per_x, units_per_y, radius_sq,
						ladder_x, ladder_y, 0.7315 / units_per_x, 0.343 / units_per_y) then
					ladder_key, ladder_id = key, ladder
				end
			end
		end
	end
	plant.magnet_timer = basic and 0 or 12
	if not best and not ladder_key then
		return
	end
	if basic then
		plant.magnet_timer = digest
	end
	if ladder_key then
		self.ladders[ladder_key] = nil
	elseif equipment == "first" then
		-- 总池扣掉被吸走的护甲血量，保留其他护甲与本体。
		best.hp = best.hp - (best.armor_hp - best.armor2_hp)
		best.armor_hp = best.armor2_hp
		if not self.iz and Rules.bucket_carriers[best.kind] and not best.bucket_dropped then
			best.bucket_dropped = true
			spawn_equipment(self, "bucket", plant, plant)
		elseif self.level.adventure and not self.iz and Rules.helmet_carriers[best.kind] and not best.helmet_dropped then
			drop_helmet(self, best, plant)
		end
	elseif equipment == "second" then
		best.hp = best.hp - best.armor2_hp
		best.armor_hp = best.armor_hp - best.armor2_hp
		best.armor2_hp = 0
	end
	local item_kind = ladder_key and "ladder" or equipment == "second" and Rules.magnet_second_items[best.kind]
		or equipment == "tool" and Rules.magnet_tool_items[best.kind]
	if basic and not self.iz and item_kind then
		spawn_equipment(self, item_kind, plant, plant)
	end
	if item_kind == "jackbox" then
		-- 光爆可能打死刚失去玩偶匣的小丑王，此时不会触发持匣亡语。
		best.metal = false
		if best.jackbox_open_left then
			best.jackbox_open_left, best.state = nil, "walk"
		end
	end
	local target = ladder_id or best
	if light and light >= 2 then
		emit(self, { type = "magnet_flash", x = target.x, y = target.y - self.board.ch * 0.45 })
		for index = 1, #self.zombies do
			local zombie = self.zombies[index]
			if zombie.row == target.row and flat_target(self, zombie, false)
				and in_circle(self, target, zombie, 100 / 135) then
				damage_zombie(self, zombie, Rules.plants.LaternMagnet.dmg, "magnet", true)
			end
		end
	end
	emit(self, { type = "magnet", kind = ladder_id and "LadderZombie" or best.kind,
		row = target.row, x = target.x, y = target.y })
	if ladder_key then
		return
	end
	if best.kind == "IronGargantuar" then
		best.hp = math.min(best.hp, best.max_hp // 3)
	elseif best.kind == "MinerZombie" and best.underground and not best.miner_phase then
		self:start_miner_phase(best, "surprise")
	elseif POGO_ZOMBIES[best.kind] then
		lose_pogo_jumper(best)
	end
	best.metal = false
	if best.hp <= 0 or MAGNET_FATAL_ARMOR[best.kind] then
		kill_zombie(self, best, "magnet")
	end
end

local function update_magnet_blover(self, plant, dt)
	local age = plant.magnet_blover_age or 0
	if not plant.magnet_blover_age then
		plant.magnet_timer = 0.5
	end
	local elapsed = age + dt
	if elapsed >= MAGNET_BLOWER_EXPIRES_AT - 1e-9 then
		self:remove_plant(plant)
		return false
	end
	plant.magnet_blover_age = elapsed
	if age < MAGNET_BLOWER_WIND_AT - 1e-9 and elapsed >= MAGNET_BLOWER_WIND_AT - 1e-9 then
		blow_field(self, true)
	end
	return true
end

function World:update_plant_tags(plant, def, dt)
	if plant.asleep then
		return
	end
	local magnet_blover = plant.kind == "MagnetBlover"
	if magnet_blover and not update_magnet_blover(self, plant, dt) then
		return
	end
	if (plant.silenced or 0) > 0 then
		plant.silenced = plant.silenced - dt
		return
	end
	if Rules.magnet_pumpkin.kinds[plant.kind] then
		self:update_magnet_pumpkin(plant, dt)
	elseif magnet_blover or plant.kind == "Magnetshroom" or plant.kind == "SeaMagnet" or plant.kind == "LaternMagnet" then
		update_magnet(self, plant, dt, true)
	elseif def.magnet and plant.kind ~= "MagnetStar" and plant.kind ~= "MagnetCactus" then
		-- 其他磁力分支沿用原有吸取周期，等单株规则核对后再细分。
		plant.magnet_timer = plant.magnet_timer or 12
		update_magnet(self, plant, dt, false)
	end
	if def.summon and (plant.kind ~= "PresentZombie" or self.iz) then
		plant.summon_timer = (plant.summon_timer or 15) - dt
		if plant.summon_timer <= 0 then
			plant.summon_timer = 15
			self:summon_ally(plant, def)
		end
	end
	if Rules.furnace.melt_range[plant.kind] then
		self:update_furnace(plant, dt)
	elseif plant.kind == "LotusSpruce" then
		self:update_lotus_spruce(plant, def, dt)
	elseif def.heal then
		plant.heal_timer = (plant.heal_timer or 3) - dt
		if plant.heal_timer <= 0 then
			plant.heal_timer = 3
			local best
			for _, other in ipairs(self.plants) do
				if other ~= plant and (other.hp or 0) < (other.max_hp or 0)
					and math.abs(other.row - plant.row) <= 1
					and math.abs(other.col - plant.col) <= 1 then
					if not best or other.hp / other.max_hp < best.hp / best.max_hp then
						best = other
					end
				end
			end
			if best then
				best.hp = math.min(best.max_hp, best.hp + 50)
				emit(self, { type = "heal", kind = best.kind, row = best.row, x = best.x, y = best.y })
			end
		end
	end
	if def.ultimate then
		plant.ult_timer = (plant.ult_timer or 30) - dt
		if plant.ult_timer <= 0 then
			plant.ult_timer = 30
			local targets = zombies_in_rect(self, plant.x, plant.y,
				self.board.cw * 1.5, self.board.ch * 1.5)
			for _, z in ipairs(targets) do
				damage_zombie(self, z, 1800, "ultimate")
			end
			emit(self, { type = "ultimate", kind = plant.kind, row = plant.row, x = plant.x, y = plant.y })
		end
	end
end

function World:update_furnace(plant, dt)
	local furnace = Rules.furnace
	local range = furnace.melt_range[plant.kind]
	plant.furnace_melt_left = (plant.furnace_melt_left or furnace.melt_interval) - dt
	if plant.furnace_melt_left <= 1e-9 then
		plant.furnace_melt_left = furnace.melt_interval
		local board = self.board
		local damage = math.floor(Rules.plant_ice.hp * furnace.melt_fraction) + 1
		for row = math.max(1, plant.row - range), math.min(board.rows, plant.row + range) do
			for col = math.max(1, plant.col - range), math.min(board.cols, plant.col + range) do
				local ice = self.plant_ice[col * 100 + row]
				if ice then
					self:damage_plant_ice(ice, damage)
					if plant.kind == "PineFurnace" then
						self:spawn_plant_sun(ice, furnace.sun_per_melt)
					end
				end
			end
		end
		if plant.kind == "SuperFurnace" then
			for _, nearby in ipairs(self.plants) do
				if nearby.kind == "LotusSpruce" and not nearby._removed and nearby.hp > 0
					and math.abs(nearby.col - plant.col) <= range and math.abs(nearby.row - plant.row) <= range then
					self:charge_lotus_spruce(nearby)
				end
			end
		end
	end
	if plant.kind ~= "SuperFurnace" then return end
	if plant.furnace_shot_left then
		plant.furnace_shot_left = plant.furnace_shot_left - dt
		if plant.furnace_shot_left <= 1e-9 then
			plant.furnace_shot_left = nil
			-- 精华离手后固定落点，松炉移走或被毁仍可完成治疗。
			self.furnace_heals[#self.furnace_heals + 1] = {
				col = plant.col, row = plant.row, at = self.time + furnace.heal_landing,
			}
		end
	end
	plant.furnace_heal_left = (plant.furnace_heal_left or 0) - dt
	if plant.furnace_heal_left <= 1e-9 then
		plant.furnace_heal_left, plant.furnace_shot_left = furnace.heal_interval, furnace.heal_release
	end
end

function World:heal_nearby(col, row, amount)
	for _, plant in ipairs(self.plants) do
		if not plant._removed and plant.hp > 0 and plant.hp < plant.max_hp
			and math.abs(plant.col - col) <= 1 and math.abs(plant.row - row) <= 1 then
			plant.hp = math.min(plant.max_hp, plant.hp + amount)
			emit(self, { type = "heal", kind = plant.kind, row = plant.row, x = plant.x, y = plant.y })
		end
	end
end

function World:update_furnace_heals()
	for i = #self.furnace_heals, 1, -1 do
		local heal = self.furnace_heals[i]
		if self.time + 1e-9 >= heal.at then
			table.remove(self.furnace_heals, i)
			self:heal_nearby(heal.col, heal.row, Rules.furnace.heal_amount)
		end
	end
end

function World:charge_lotus_spruce(plant)
	local spec = Rules.lotus_spruce
	plant.lotus_charge = (plant.lotus_charge or 0) + 1
	if plant.lotus_charge >= spec.wake_charge and not plant.lotus_awake then
		plant.lotus_awake = true
		plant.lotus_shot_at = self.time + spec.release
	end
end

function World:update_lotus_spruce(plant, def, dt)
	local spec = Rules.lotus_spruce
	plant.lotus_charge_left = (plant.lotus_charge_left or spec.charge_interval) - dt
	if plant.lotus_charge_left <= 1e-9 then
		plant.lotus_charge_left = spec.charge_interval
		self:charge_lotus_spruce(plant)
	end
	if plant.lotus_shot_at and self.time + 1e-9 >= plant.lotus_shot_at then
		plant.lotus_shot_at = nil
		local board = self.board
		local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
		local x = plant.x + spec.muzzle_x * ux
		local y = plant.y - spec.muzzle_y * uy + board:slope_offset(plant.x) - board:slope_offset(x)
		self.projectiles[#self.projectiles + 1] = {
			id = self.next_id, kind = "lotus_spruce", row = plant.row, x = x, y = y, dmg = def.dmg,
			flat_speed = spec.speed * ux, contact_y = board:physics_y(plant.x, plant.y) - spec.muzzle_y * uy,
			roof_height = board.key == "Roof" and spec.muzzle_y or nil,
		}
		self.next_id = self.next_id + 1
	end
	if plant.lotus_awake then
		plant.lotus_heal_left = (plant.lotus_heal_left or 0) - dt
		if plant.lotus_heal_left <= 1e-9 then
			plant.lotus_heal_left = spec.heal_interval
			self:heal_nearby(plant.col, plant.row, spec.heal_amount)
			plant.lotus_charge = plant.lotus_charge - 1
			if plant.lotus_charge == 0 then plant.lotus_awake = nil end
		end
	end
end

function World:hit_lotus_spruce(projectile, x)
	local spec, board = Rules.lotus_spruce, self.board
	local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
	for i = 1, #self.zombies do
		local zombie = self.zombies[i]
		if math.abs(zombie.row - projectile.row) <= 1 and flat_target(self, zombie)
			and circle_overlaps_box(x, projectile.contact_y, ux, uy, spec.splash_radius ^ 2,
				self:zombie_collision_box(zombie)) then
			apply_cold(zombie, spec.cold_time, nil, spec.cold_level)
			freeze_zombie(self, zombie, spec.freeze_time, spec.cold_level)
			damage_zombie(self, zombie, projectile.dmg, projectile.kind, true)
		end
	end
end

function World:apply_plant_attack_freeze(plant, seconds)
	if Rules.plants[plant.kind].attack_freeze_immune or Rules.plant_ice.snow_fusions[plant.kind] then return end
	if self:furnace_covers(plant.col, plant.row) then seconds = seconds * Rules.furnace.disable_time_scale end
	plant.snow_frozen_left = math.max(plant.snow_frozen_left or 0, seconds)
end

function World:hit_snowball_plant(projectile, target)
	local spec = Rules.snow_gun
	damage_plant(self, target, projectile.dmg, "zombie_damage")
	if target.hp <= 0 then self:remove_plant(target, "zombie_damage") end
	if spec.direct_only[target.kind] then return end
	for _, plant in ipairs(self.plants) do
		local def = Rules.plants[plant.kind]
		if not plant._removed and plant.hp > 0 and not def.air
			and math.abs(target.col - plant.col) <= 1 and math.abs(target.row - plant.row) <= 1 then
			if plant.kind == "LotusSpruce" then self:charge_lotus_spruce(plant) end
			self:apply_plant_attack_freeze(plant, spec.plant_freeze)
		end
	end
end

function World:hit_snowball_zombie(projectile, target)
	local spec = Rules.snow_gun
	damage_zombie(self, target, projectile.dmg, "snowball", true)
	add_freeze_value(self, target, spec.freeze_value, spec.cold_level)
	apply_cold(target, spec.cold_time, nil, spec.cold_level)
end

function World:trigger_battlecry(plant, def)
	if not def.battlecry or plant.asleep then
		return
	end
	if plant.kind == "DarkThreePeater" then
		local damage = Rules.plants.Jalapeno.explode or 1800
		for row = math.max(1, plant.row - 1), math.min(self.board.rows, plant.row + 1) do
			self:jalapeno_fire(row, plant.x, plant.kind, damage)
		end
		emit(self, { type = "battlecry", kind = plant.kind, row = plant.row, x = plant.x, y = plant.y })
		return
	end
	local targets = zombies_in_row(self, plant.row)
	for _, z in ipairs(targets) do
		if not z.freeze_timer or z.freeze_timer <= 0 then
			z.slow_timer = math.max(z.slow_timer or 0, 3)
		end
	end
	emit(self, { type = "battlecry", kind = plant.kind, row = plant.row, x = plant.x, y = plant.y })
end

function World:trigger_plant_deathrattle(plant, def)
	if plant.kind == "EndoFlame" then
		spawn_equipment(self, "fertilizer", plant)
		return
	elseif plant.kind == "PotatoNut" then
		self:mine_blast(plant, 1800)
		return
	elseif plant.kind == "PeaMine" then
		for index = 0, 35 do
			local angle = index * math.pi / 18
			self.projectiles[#self.projectiles + 1] = {
				id = self.next_id, kind = "pea", radial = true,
				x = plant.x, y = plant.y - self.board.ch * 0.45, dmg = def.dmg,
				vx = math.cos(angle), vy = math.sin(angle),
			}
			self.next_id = self.next_id + 1
		end
		return
	end
	if plant.kind == MACHINE_NUT then
		local element = plant.machine_element
		if element then
			apply_bowling_element(self, element, plant.row)
			for index = 1, #self.zombies do
				local z = self.zombies[index]
				if hostile(z) and (element == "ice" or z.row == plant.row) then
					if element == "ice" then
						if not z.flying then
							damage_zombie(self, z, 20, "freeze")
						end
						apply_cold(z, COLD_TIME)
						freeze_zombie(self, z, 4)
					else
						damage_zombie(self, z, 1800, "row")
					end
				end
			end
			emit(self, { type = "instant", effect = element == "fire" and "row" or "freeze",
				kind = plant.kind, row = plant.row, x = plant.x, y = plant.y })
		end
		return
	end
	local effect = plant_death_effect(plant.kind)
	local targets = zombies_in_rect(self, plant.x, plant.y, self.board.cw * 1.5, self.board.ch * 1.5)
	if effect == "freeze" then
		for _, z in ipairs(targets) do
			freeze_zombie(self, z, 4)
		end
	elseif effect == "sun" then
		if plant.kind == "SunNut" and self.level.adventure and not self.iz then
			self:spawn_plant_sun(plant, 25)
			self:spawn_plant_sun(plant, 25)
		else
			self:spawn_plant_sun(plant, plant.kind == "SunNut" and 50 or nil)
		end
	else
		local amount = effect == "bomb" and 1800 or 300
		for _, z in ipairs(targets) do
			damage_zombie(self, z, amount, "deathrattle")
		end
	end
	emit(self, { type = "deathrattle", kind = plant.kind, row = plant.row, x = plant.x, y = plant.y })
end

local function scares_plant(self, plant)
	for _, z in ipairs(self.zombies) do
		if hostile(z) and math.abs(z.row - plant.row) <= 1
			and math.abs(z.x - plant.x) <= self.board.cw * 1.5 then
			return true
		end
	end
	return false
end

function World:freeze_around_scaredy(plant)
	local count = #self.zombies
	for i = 1, count do
		local z = self.zombies[i]
		if flat_target(self, z, false) and math.abs(z.row - plant.row) <= 1
			and math.abs(z.x - plant.x) <= self.board.cw * (1.5 / 1.35) then
			freeze_zombie(self, z, 4)
			damage_zombie(self, z, 20, "ice_fright")
		end
	end
end

local function umbrella_push_target(self, plant, zombie)
	return zombie.row == plant.row and flat_target(self, zombie, false) and not zombie.bungi_timer
		and not zombie.big_jump_vy and not Rules.zombies[zombie.kind].vehicle
end

local function update_push_umbrella(self, plant)
	if self.time + 1e-9 < (plant.umbrella_ready_at or 0) then return end
	-- 接触触发与随后的范围伤害使用不同的筛选，濒死僵尸只能被后者命中。
	local triggered = false
	local cx, cy, hw, hh = self:plant_collision_box(plant)
	for _, zombie in ipairs(self.zombies) do
		if not zombie.headless and umbrella_push_target(self, plant, zombie)
			and boxes_overlap(cx, cy, hw, hh, self:zombie_collision_box(zombie)) then
			triggered = true
			break
		end
	end
	if not triggered then return end
	local board, spec = self.board, Rules.umbrella_push
	local variant = spec.kinds[plant.kind]
	local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
	local y = board:physics_y(plant.x, plant.y) - spec.height / uy
	local damage = variant.damage or Rules.plants[plant.kind].dmg + (plant.umbrella_energy or 0)
	local pot = plant.on and plant.on.kind == "UmbrellaPot"
	local push = pot and spec.pot_push or spec.push
	local butter = pot and variant.pot_butter or variant.butter
	plant.umbrella_ready_at, plant.umbrella_energy = self.time + spec.cooldown, nil
	umbrella_block(self, plant)
	local hit = 0
	for i = 1, #self.zombies do
		local zombie = self.zombies[i]
		if umbrella_push_target(self, plant, zombie)
			and circle_overlaps_box(plant.x, y, ux, uy, spec.radius ^ 2, self:zombie_collision_box(zombie)) then
			hit = hit + 1
			if damage == 0 or not damage_zombie(self, zombie, damage, "umbrella", true) then
				if butter and can_butter(zombie) then
					local duration = zombie.armored_speed and butter / 2 or butter
					zombie.butter_timer = math.max(zombie.butter_timer or 0, duration)
				end
				self:knockback_zombie(zombie, push)
				if POGO_ZOMBIES[zombie.kind] then
					lose_pogo_jumper(zombie)
				elseif zombie.kind == "MachineNutZombie" then
					zombie.roll_stopped = true
				end
			end
		end
	end
	if hit > 0 then
		-- 西瓜伞有独立的 BlockZombies，自伤 250 的档位晚一只。
		local group_limit = variant.group_limit or 4
		local cost = hit == 1 and spec.self_cost.one or hit <= group_limit and spec.self_cost.group or spec.self_cost.crowd
		damage_plant(self, plant, cost, "zombie_damage")
		if plant.hp <= 0 then self:remove_plant(plant, "zombie_damage") end
	end
end

function World:update_sun_sea_shroom(plant, def, work_dt, frame_dt)
	local timing = Rules.sun_sea_shroom
	if not plant.sun_sea_stage then
		plant.sun_sea_stage = 1
		plant.sun_sea_growth_left = plant.sun_sea_growth_left or timing.growth[1]
		if not self.iz and not self.sun_rng then
			plant.timer = def.first + (self.rng(3001) - 1) / 1000
		end
	end
	if plant.sun_sea_growth_left then
		local left = plant.sun_sea_growth_left - work_dt
		if left <= 1e-9 then
			plant.anim = "grow" .. plant.sun_sea_stage
			plant.anim_timer = timing.growth_clip + work_dt
			plant.sun_sea_stage = plant.sun_sea_stage + 1
			local next_growth = timing.growth[plant.sun_sea_stage]
			left = next_growth and left + next_growth
		end
		plant.sun_sea_growth_left = left
	end
	if self.iz or self.sun_rng then
		return
	end
	-- 生长按工作速度，生产与延时出光按游戏时间各自结算。
	if plant.sun_sea_release_left then
		plant.sun_sea_release_left = plant.sun_sea_release_left - frame_dt
		if plant.sun_sea_release_left <= 1e-9 then
			plant.sun_sea_release_left = nil
			self:spawn_plant_sun(plant, timing.suns[plant.sun_sea_stage])
		end
	end
	plant.timer = plant.timer - frame_dt
	if plant.timer <= 1e-9 then
		plant.timer = plant.timer + def.interval * (0.95 + (self.rng(1001) - 1) / 10000)
		plant.sun_sea_release_left = timing.release
	end
end

function World:update_sun_shroom(plant, def, work_dt, frame_dt)
	local timing = Rules.sun_shroom
	if not plant.sun_shroom_producing and not self.iz and not self.sun_rng then
		plant.sun_shroom_producing = true
		plant.timer = def.first + (self.rng(3001) - 1) / 1000
	end
	if not plant.sun_shroom_mature then
		local left = (plant.sun_shroom_growth_left or timing.growth) - work_dt
		if left <= 1e-9 then
			plant.sun_shroom_mature = true
			plant.sun_shroom_growth_left = nil
		else
			plant.sun_shroom_growth_left = left
		end
	end
	if self.iz or self.sun_rng then
		return
	end
	if plant.sun_shroom_release_left then
		plant.sun_shroom_release_left = plant.sun_shroom_release_left - frame_dt
		if plant.sun_shroom_release_left <= 1e-9 then
			plant.sun_shroom_release_left = nil
			self:spawn_plant_sun(plant, plant.sun_shroom_mature and timing.mature_sun or def.sun)
		end
	end
	plant.timer = plant.timer - frame_dt
	if plant.timer <= 1e-9 then
		plant.timer = plant.timer + def.interval * (0.95 + (self.rng(1001) - 1) / 10000)
		plant.sun_shroom_release_left = timing.release
	end
end

function World:update_adventure_sun_production(plant, def, dt)
	if plant.sun_release_left then
		plant.sun_release_left = plant.sun_release_left - dt
		if plant.sun_release_left <= 1e-9 then
			plant.sun_release_left = nil
			local value = def.sun
			if plant.kind == "SunSeaShroom" then
				value = Rules.sun_sea_shroom.suns[plant.sun_sea_stage]
			elseif plant.sun_shroom_mature then
				value = Rules.sun_shroom.mature_sun
			end
			self:spawn_plant_sun(plant, value)
			if plant.kind == "TwinFlower" then
				self:spawn_plant_sun(plant, value)
			end
		end
	end
	if plant.asleep then return end
	plant.production_timer = plant.production_timer - dt
	if plant.production_timer < -1e-9 then
		local interval = def.produce or Rules.adventure_sun_producers[plant.kind]
		if plant.kind == "PeaSunflower" then
			plant.production_timer = interval + self.sun_rng(5) - 3
		else
			plant.production_timer = interval * (0.95 + (self.sun_rng(1001) - 1) / 10000)
		end
		plant.sun_release_left = 0.5
	plant.production_bright_at = self.time
	end
end

function World:update_magnet_pumpkin(plant, dt)
	local rule = Rules.magnet_pumpkin
	plant.magnet_timer = (plant.magnet_timer or rule.interval) - dt
	if plant.magnet_timer > 1e-9 then
		return
	end
	plant.magnet_timer = rule.interval
	local board = self.board
	local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
	local y = board:physics_y(plant.x, plant.y) - rule.height * uy
	local group_damage
	for i = 1, #self.zombies do
		local zombie = self.zombies[i]
		local kind = zombie.kind
		if math.abs(zombie.row - plant.row) <= 1 and flat_target(self, zombie, false)
			and boxes_overlap(plant.x, y, rule.half_extent * ux, rule.half_extent * uy,
				self:zombie_collision_box(zombie)) then
			local first_armor = zombie.armor_hp > zombie.armor2_hp
				and (Rules.bucket_carriers[kind] or Rules.helmet_carriers[kind])
			local second_armor = zombie.armor2_hp > 0 and Rules.magnet_second_items[kind]
			local tool = zombie.metal and (has_jackbox(kind) or POGO_ZOMBIES[kind])
			if (first_armor or second_armor or tool or rule.chassis[kind])
				and (zombie.freeze_timer or 0) <= 0 and (zombie.butter_timer or 0) <= 0 then
				group_damage = group_damage or rule.damage_per_plant * self:magnet_group_size(plant)
				-- 原版使用僵尸的动画速度倍率，停步啃咬也会受辐射。
				local cold = zombie.slow_timer > 0 and COLD_SPEED or 1
				local kelp = (zombie.kelp_until or 0) > self.time and 0.5 or 1
				local speed = cold * kelp * zombie_rage(zombie, Rules.zombies[kind])
					* (self.level.speed_mult or 1)
				local damage = math.floor(group_damage * speed)
				local col = math.min(board.cols, math.max(1, math.floor((zombie.x - board.left) / board.cw) + 1))
				if board:is_water(zombie.row, col) then damage = damage * 2 end
				if damage > 0 then damage_zombie(self, zombie, damage, "magnet", true) end
			end
		end
	end
end

function World:start_spike_attack(plant)
	if plant.three_spike_shot_age then
		plant.spike_attack_queued = true
	elseif plant.spike_attack_age then
		-- 同一逻辑帧的多个进入事件共用一次动画触发。
		if plant.spike_attack_age > 0 then plant.spike_attack_queued = true end
	else
		plant.spike_attack_age, plant.anim = 0, "attack"
	end
end

function World:puncture_vehicle(zombie)
	-- 客户端先标记车辆退战，震动结束才执行死亡事件。
	zombie.state = "die"
	if zombie.basketballs then
		zombie.die_timer = Rules.catapult.puncture_delay
		zombie.catapult_puncture_at = self.time + zombie.die_timer
		zombie.catapult_clip, zombie.catapult_time, zombie.catapult_target = nil, nil, nil
	else
		zombie.die_timer = Rules.driver_puncture_delay
		zombie.driver_puncture_at = self.time + zombie.die_timer
	end
end

function World:resolve_spike_attack(plant, def)
	local cx, cy, half_width, half_height = self:plant_collision_box(plant, nil, Rules.spike_attack_query)
	local exposed_puncture = false
	for i = 1, #self.zombies do
		local zombie = self.zombies[i]
		local vehicle = Rules.zombies[zombie.kind]
		if hostile(zombie) and zombie.row == plant.row and vehicle.vehicle
			and boxes_overlap(cx, cy, half_width, half_height, self:zombie_collision_box(zombie)) then
			if Rules.half_health_puncture[zombie.kind] and zombie.hp > zombie.max_hp / 2 then
				damage_zombie(self, zombie, zombie.max_hp // 2, "spike")
			elseif zombie.basketballs or vehicle.ice_rider then
				self:puncture_vehicle(zombie)
			end
			if not self:protect_spike(plant, def.spike_rock) then
				exposed_puncture = true
				if def.spike_rock then
					damage_plant(self, plant, 50, "zombie_damage")
				end
			end
		end
	end

	-- 扎胎后再查找刺击目标，寒冰和火焰地刺使用贴近脚底的伤害框。
	local ice = plant.kind == "IceCaltrop"
	local ice_rock = plant.kind == "IceSpikeRock"
	local heat = plant.kind == "JalaSpike" or plant.kind == "FireSpikeRock"
	if ice or plant.kind == "JalaSpike" then
		cx, cy, half_width, half_height = self:plant_collision_box(plant, nil, Rules.elemental_caltrop_damage_query)
	end
	-- 每次查询只处理当时在场的碰撞体，刺击触发的新单位留到下一击。
	for i = 1, #self.zombies do
		local zombie = self.zombies[i]
		if zombie.row == plant.row and not zombie.big_jump_vy and not zombie.bungi_timer
			and flat_target(self, zombie, false)
			and boxes_overlap(cx, cy, half_width, half_height, self:zombie_collision_box(zombie)) then
			local killed = damage_zombie(self, zombie, def.dmg, ice and "ice_spike" or "spike", true)
			if not killed then
				if ice then
					add_freeze_value(self, zombie, 10)
				elseif ice_rock then
					apply_cold(zombie, 15)
					add_freeze_value(self, zombie, 5)
				elseif heat then
					apply_red_heat(zombie)
				end
			end
		end
	end
	if exposed_puncture and (not def.spike_rock or plant.hp <= 0) then
		emit(self, { type = "plant_eaten", kind = plant.kind, x = plant.x, y = plant.y })
		self:remove_plant(plant, "zombie_damage", true)
	end
end

function World:update_spike_attack(plant, def, clip, dt)
	local before = plant.spike_attack_age
	if before then
		local after = before + dt * clip.rate
		for _, hit in ipairs(clip.hits) do
			if before < hit - 1e-9 and after >= hit - 1e-9 then
				self:resolve_spike_attack(plant, def)
				if plant._removed then return end
			end
		end
		if after >= clip.duration - 1e-9 then
			plant.spike_attack_age, plant.anim = nil, "idle"
			if plant.spike_attack_queued then
				plant.spike_attack_queued = nil
				self:start_spike_attack(plant)
			end
		else
			plant.spike_attack_age = after
		end
	end
	plant.timer = plant.timer - dt
	if plant.timer <= 1e-9 then
		-- 地刺以自己的随机序列调整查找间隔，防止空场检查改变出怪选行。
		plant.timer = def.interval + (self.spike_rng(201) - 101) / 1000
		local cx, cy, half_width, half_height = self:plant_collision_box(plant, nil, Rules.spike_attack_query)
		for _, zombie in ipairs(self.zombies) do
			if zombie.row == plant.row and not zombie.big_jump_vy and not zombie.bungi_timer
				and flat_target(self, zombie, false)
				and boxes_overlap(cx, cy, half_width, half_height, self:zombie_collision_box(zombie)) then
				self:start_spike_attack(plant)
				break
			end
		end
	end
end

function World:fire_three_spike(plant, def, row, offset)
	local board, spec = self.board, Rules.three_spike
	local x = plant.x + (spec.muzzle[1] + offset) * board.cw / 1.35
	local y = plant.y - spec.muzzle[2] * board.ch / board:unity_row_height()
	self.projectiles[#self.projectiles + 1] = {
		id = self.next_id, kind = "three_spike", row = row, x = x, y = y, dmg = def.dmg, hits = {},
		flat_speed = board.cw * Rules.flat_pea_speed_cells,
		roof_height = board.key == "Roof" and Rules.roof_pea.height or nil,
		threepeater_y = row ~= plant.row and board:row_bottom(row) - board.ch / board:unity_row_height() or nil,
	}
	self.next_id = self.next_id + 1
end

function World:update_three_spike_shot(plant, def, dt)
	local spec = Rules.three_spike
	if plant.threepeater_extra_at and self.time + 1e-9 >= plant.threepeater_extra_at then
		plant.threepeater_extra_at = nil
		self:fire_three_spike(plant, def, plant.row, 0)
	end
	local before = plant.three_spike_shot_age
	if before then
		local after = before + dt
		if before < spec.release - 1e-9 and after >= spec.release - 1e-9 then
			self:fire_three_spike(plant, def, plant.row, 0.1)
			for row = plant.row - 1, plant.row + 1, 2 do
				if row < 1 or row > self.board.rows then
					plant.threepeater_extra_at = self.time + spec.edge_delay
				elseif not self.board:is_water(row, plant.col) then
					self:fire_three_spike(plant, def, row, 0.1)
				end
			end
			emit(self, { type = "shoot", kind = plant.kind, row = plant.row, x = plant.x, y = plant.y })
		end
		plant.three_spike_shot_age = after < spec.duration - 1e-9 and after or nil
		if not plant.three_spike_shot_age then
			plant.anim = "idle"
			if plant.spike_attack_queued then
				plant.spike_attack_queued = nil
				self:start_spike_attack(plant)
			end
		end
	end
	plant.three_spike_timer = (plant.three_spike_timer or 0) - dt
	if plant.three_spike_timer < -1e-9 then
		plant.three_spike_timer = def.interval + spec.interval_variance * (self.spike_rng(201) - 101) / 100
		local limit = self:thrower_vision_x()
		for _, zombie in ipairs(self.zombies) do
			if math.abs(zombie.row - plant.row) <= 1 and zombie.x > plant.x and zombie.x < limit
				and not zombie.big_jump_vy and not zombie.bungi_timer and flat_target(self, zombie, false) then
				plant.three_spike_shot_queued = true
				break
			end
		end
	end
	if plant.three_spike_shot_queued and not (plant.spike_attack_age or plant.three_spike_shot_age) then
		plant.three_spike_shot_queued = nil
		plant.three_spike_shot_age, plant.anim = 0, "shoot"
	end
end

do
	local function endoflame_overlaps(board, shot, x, y, ux, uy, radius)
		if not shot.y or shot.kind == "gold_bomb" then
			return false
		end
		local dx = (shot.x - x) * ux
		local dy = (board:physics_y(shot.x, shot.y) - y) * uy
		if shot.lob_flight then
			local rules = Rules.throw_lob
			local box = shot.lob_large_corn and rules.corn or rules[shot.kind] or rules.cabbage
			dx = math.max(0, math.abs(dx + box[1]) - box[3] / 2)
			dy = math.max(0, math.abs(dy - box[2]) - box[4] / 2)
		elseif Rules.basketball.boxes[shot.kind] then
			local box = Rules.basketball.boxes[shot.kind]
			dx = math.max(0, math.abs(dx + (box.offset_x or 0)) - box.width / 2)
			dy = math.max(0, math.abs(dy - box.offset_y) - box.height / 2)
		elseif shot.kind == "pea" or shot.kind == "zpea" then
			dx = math.max(0, math.abs(dx) - 0.2)
			dy = math.max(0, math.abs(dy) - 0.2)
		end
		return dx * dx + dy * dy <= radius * radius
	end

	function World:update_endoflame(plant)
		local spec, board = Rules.endoflame, self.board
		local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
		local x, y = plant.x, board:physics_y(plant.x, plant.y) - spec.height / uy
		local absorbed = 0
		-- 双方弹丸都按实际碰撞位置判定。
		for i = #self.projectiles, 1, -1 do
			local shot = self.projectiles[i]
			if endoflame_overlaps(board, shot, x, y, ux, uy, spec.radius) then
				table.remove(self.projectiles, i)
				absorbed = absorbed + 1
				if self.level.adventure then
					local sx = x + spec.sun_x / ux
					local sy = board:physics_y(x, plant.y) + spec.sun_y / uy - board:physics_y(sx, 0)
					self:spawn_adventure_sun(sx, sy, spec.sun_value, true)
				else
					self:spawn_plant_sun(plant, spec.sun_value)
				end
			end
		end
		if absorbed == 0 then return end
		plant.endoflame_charges = (plant.endoflame_charges or spec.charges) - absorbed
		if plant.endoflame_charges <= 0 then
			self:remove_plant(plant, "endoflame_spent", true)
		end
	end
end

local function plant_shoot_ready(self, plant, def, dt)
	plant.timer = plant.timer - dt
	if plant.timer > 1e-9 then return false end
	-- 先重置间隔再查目标，空场也要等待完整的下一轮。
	plant.timer = def.interval * (0.95 + (self.plant_shoot_rng(1001) - 1) / 10000)
	return true
end

function World:update_pea_shoot(plant, def, dt, frames)
	local shot = plant.pea_shot_index
	if shot then
		local age = plant.pea_shot_age + dt * 60
		while frames[shot] and age + 1e-9 >= frames[shot] do
			-- 弹丸由出弹事件发射，这时起手时的目标可能已经退场。
			self:fire_projectile(plant, def, "pea_release", shot)
			shot = shot + 1
		end
		plant.pea_shot_index = frames[shot] and shot or nil
		plant.pea_shot_age = frames[shot] and age or nil
	end
	if plant_shoot_ready(self, plant, def, dt) and self:pea_has_target(plant, def) then
		plant.pea_shot_index, plant.pea_shot_age = 1, 0
	end
end

function World:update_star_shoot(plant, def, dt)
	if plant.star_shot_left then
		plant.star_shot_left = plant.star_shot_left - dt
		if plant.star_shot_left <= 1e-9 then
			-- 动画事件从当前枪口放弹，起手后目标离场也照常发射。
			plant.star_shot_left = nil
			self:fire_projectile(plant, def, "star_release")
		end
	end
	if plant_shoot_ready(self, plant, def, dt) and self:star_search_target(plant) then
		plant.star_shot_left = Rules.star_flight.release
	end
end

do
	local frozen_attack_timers = {
		"threepeater_shot_at", "threepeater_extra_at", "lob_shot_at", "lantern_shot_at", "lantern_second_at",
		"gold_cast_at", "doom_fume_hit_at", "spike_at",
	}
	function World.snow_attack_dt(plant, dt)
		local paused = math.min(dt, plant.snow_frozen_left)
		local left = plant.snow_frozen_left - paused
		plant.snow_frozen_left = left > 1e-9 and left or nil
		-- 已经开始的攻击在解冻后继续剩余的起手时间。
		for _, name in ipairs(frozen_attack_timers) do
			if plant[name] then plant[name] = plant[name] + paused end
		end
		return dt - paused
	end
end

function World:update_plants(dt, physics_steps)
	-- 连锁爆炸可能在一株植物更新时移除多株，保留本帧的遍历顺序。
	local updates, count = self._plant_updates, #self.plants
	local frame_dt = dt
	table.move(self.plants, 1, count, 1, updates)
	for i = count, 1, -1 do
		local plant = updates[i]
		updates[i] = nil
		if plant._removed then
			goto continue
		end
		if plant.kind == "PortalNut" and not plant.portal_nut_until then
			local time, spec = self.time, Rules.portal_nut
			local history = plant.portal_nut_history or {}
			local last = history[#history]
			if not last or time + 1e-9 >= last.at + spec.sample then
				history[#history + 1] = { at = time, hp = plant.hp }
				plant.portal_nut_history = history
			end
			while history[1].at + spec.history + 1e-9 < time do table.remove(history, 1) end
		end
		local dt = dt
		if plant.god_speed_mult then dt = dt * plant.god_speed_mult end
		if plant.snow_frozen_left then
			dt = World.snow_attack_dt(plant, dt)
			if dt <= 1e-9 then goto continue end
		end
		if plant.wet_until then
			local slowed = math.max(0, math.min(dt, plant.wet_until - (self.time - dt))) * 0.25
			dt = dt - slowed
			if plant.threepeater_shot_at then
				plant.threepeater_shot_at = plant.threepeater_shot_at + slowed
			end
			if plant.threepeater_extra_at then
				plant.threepeater_extra_at = plant.threepeater_extra_at + slowed
			end
			if plant.lob_shot_at then
				plant.lob_shot_at = plant.lob_shot_at + slowed
			end
			if plant.lantern_shot_at then
				plant.lantern_shot_at = plant.lantern_shot_at + slowed
			end
			if plant.lantern_second_at then
				plant.lantern_second_at = plant.lantern_second_at + slowed
			end
			if self.time + 1e-9 >= plant.wet_until then
				plant.wet_until = nil
			end
		end
		local def = Rules.plants[plant.kind]
		local pea_shot_frames = Rules.pea_shot_frames[plant.kind]
		local twin_marigold = plant.kind == "TwinMarigold"
		local marigold = plant.kind == "Marigold" or twin_marigold
		local produces_money = self.money and (marigold or plant.kind == "SilverPot" or plant.kind == "GoldPot")
		if not def then
			self:remove_plant(plant)
		elseif plant.kind == "EndoFlame" then
			if not plant.asleep and plant.hp > 0 and self.projectiles[1] then
				self:update_endoflame(plant)
			end
		elseif plant.kind == "PresentZombie" and not self.iz then
			self:open_zombie_gift(plant.col, plant.row)
			self:remove_plant(plant, "upgrade")
		elseif plant.clear_timer then
			-- 墓碑吞噬者完成 5 秒吞噬后清除墓碑并消耗自身。
			plant.clear_timer = plant.clear_timer - dt
			if plant.clear_timer <= 1e-9 then
				local feature = self:clear_feature(plant.col, plant.row)
				if feature then
					emit(self, { type = "grave_clear", col = plant.col, row = plant.row })
				end
				self:remove_plant(plant, "graveyard")
			end
		elseif plant.asleep then
			-- 白天睡觉的蘑菇：不射击、不生产、不跑 tag 周期。
			plant.anim = "idle"
		elseif plant.gold_cast_at then
			self:update_gold_cast(plant, def)
		elseif plant.kind == "SunSeaShroom" then
			self:update_sun_sea_shroom(plant, def, dt, frame_dt)
		elseif plant.kind == "SunShroom" then
			self:update_sun_shroom(plant, def, dt, frame_dt)
		elseif plant.cannon_ready_at then
			update_cannon(self, plant, def)
		elseif self.level.adventure and plant.kind == "DoomFume" then
			update_doom_fume(self, plant, def)
		elseif self.level.adventure and plant.kind == "LilyPad" then
			self:update_lily(plant, dt)
		elseif plant.kind == "Squash" then
			self:update_squash(plant, def, physics_steps)
		elseif plant.kind == "SquashNut" then
			self:update_squash_nut(plant, def, physics_steps)
		elseif Rules.umbrella_push.kinds[plant.kind] then
			update_push_umbrella(self, plant)
		elseif def.effect == "chew" or def.effect == "squash" or def.effect == "mine"
			or def.effect == "pull" and plant.kind ~= "Threekelp" then
			self:update_effect_plant(plant, def, dt)
		elseif plant.fuse then
			plant.fuse = plant.fuse - dt
			if plant.fuse <= 0 then
				self:trigger_instant(plant, def)
			end
		elseif Rules.spike_attacks[plant.kind] then
			self:update_spike_attack(plant, def, Rules.spike_attacks[plant.kind], dt)
			if plant.kind == "ThreeSpike" and not plant._removed then
				self:update_three_spike_shot(plant, def, dt)
			end
		elseif def.spike then
			plant.timer = plant.timer - dt
			if plant.timer <= 0 then
				plant.timer = def.interval or 1
				for _, zombie in ipairs(self.zombies) do
					if hostile(zombie) and zombie.row == plant.row and not zombie.flying
						and math.abs(zombie.x - plant.x) <= self.board.cw * 0.6 then
						damage_zombie(self, zombie, def.dmg, "spike")
					end
				end
			end
		elseif (plant.kind == "ScaredyShroom" or plant.kind == "IceScaredyShroom") and scares_plant(self, plant) then
			if plant.kind == "IceScaredyShroom" and plant.anim ~= "scaredidle" then
				self:freeze_around_scaredy(plant)
			end
			plant.anim = "scaredidle"
			plant.anim_timer = 0
		elseif Rules.throwers[plant.kind] then
			if plant.lob_shot_at and self.time + 1e-9 >= plant.lob_shot_at then
				self:fire_projectile(plant, def, "lob_release")
				plant.lob_shot_at, plant.lob_kind = nil, nil
			end
			plant.timer = plant.timer - dt
			if plant.timer < -1e-9 then
				-- 空行也等到下一次攻击检查，特种弹只在允许出手时抽取。
				plant.timer = def.interval * (0.95 + (self.rng(1001) - 1) / 10000)
				self:fire_projectile(plant, def, "windup")
			end
		elseif plant.kind == "ThreePeater" then
			if plant.threepeater_shot_at and self.time + 1e-9 >= plant.threepeater_shot_at then
				plant.threepeater_shot_at = nil
				self:fire_projectile(plant, def, "volley")
			end
			if plant.threepeater_extra_at and self.time + 1e-9 >= plant.threepeater_extra_at then
				plant.threepeater_extra_at = nil
				self:fire_projectile(plant, def, "extra")
			end
			if plant_shoot_ready(self, plant, def, dt) then
				self:fire_projectile(plant, def)
			end
		elseif plant.kind == "LanternCactus" then
			if plant.lantern_shot_at and self.time + 1e-9 >= plant.lantern_shot_at then
				self:fire_projectile(plant, def, "lantern_release")
				plant.lantern_shot_at = plant.lantern_second_at
				plant.lantern_second_at = nil
				if not plant.lantern_shot_at then plant.lantern_air = nil end
			end
			plant.timer = plant.timer - dt
			if plant.timer <= 1e-9 and not plant.lantern_shot_at then
				plant.timer = self:fire_projectile(plant, def, "windup") and def.interval or 0.2
			end
		elseif def.projectile then
			if plant.kind == "Threekelp" then
				self:update_effect_plant(plant, def, dt)
				if plant._removed then
					goto continue
				end
			end
			if def.sun_interval and not self.iz and not self.sun_rng then
				-- 混合植物用独立计时器，开火或没有目标都不会重置生产倒计时。
				plant.production_timer = (plant.production_timer or 7) - dt
				if plant.production_timer <= 1e-9 then
					plant.production_timer = plant.production_timer + def.sun_interval + self.rng(5) - 3
					self:spawn_plant_sun(plant, def.sun)
				end
			end
			if plant.gloom_left then
				plant.gloom_wait = plant.gloom_wait - dt
				if plant.gloom_wait <= 1e-9 then
					gloom_pulse(self, plant, def)
					plant.gloom_wait = plant.gloom_wait + GLOOM_PULSE_GAP
					plant.gloom_left = plant.gloom_left > 1 and plant.gloom_left - 1 or nil
				end
			end
			if plant.anim == "scaredidle" then
				plant.anim = "idle"
			end
			if pea_shot_frames then
				self:update_pea_shoot(plant, def, dt, pea_shot_frames)
			elseif Rules.star_flight.kinds[plant.kind] then
				self:update_star_shoot(plant, def, dt)
			else
				plant.timer = plant.timer - dt
				if plant.timer <= 0 then
					if self:fire_projectile(plant, def) then
						plant.timer = def.interval
					else
						plant.timer = 0.2    -- 没目标时每 0.2s 再看一眼
					end
				end
			end
		elseif def.sun and not self.iz and not produces_money and not plant.production_timer then
			-- IZ 里防守方的向日葵不产阳光：玩家只能靠啃掉植物拿阳光
			plant.timer = plant.timer - dt
			if plant.timer <= 0 then
				plant.timer = def.interval
				plant.anim = "shoot"
				plant.anim_timer = 0.5
				self:spawn_plant_sun(plant, def.sun)
				if plant.kind == "TwinFlower" then
					self:spawn_plant_sun(plant, def.sun)
				end
			end
		end
		if produces_money then
			self.gold_tool = true
			if plant.coin_release_left then
				plant.coin_release_left = plant.coin_release_left - dt
				if plant.coin_release_left <= 1e-9 then
					plant.coin_release_left = nil
					local count = twin_marigold and 2 or 1
					for _ = 1, count do
						local roll = marigold and self.rng(100) or 0
						local value = roll == 0 and 25 or roll <= 20 and 300 or roll <= 95 and 100 or 1000
						self:spawn_plant_sun(plant, value, true)
					end
				end
			end
			local interval = def.produce or (twin_marigold and 20 or 25)
			plant.coin_timer = (plant.coin_timer or interval) - dt
			if plant.coin_timer <= 1e-9 then
				-- 重新抽取下一周期，当前产物留到半秒后的出币帧。
				local sample = (self.rng(1000001) - 1) / 1000000
				plant.coin_timer = marigold and interval - 2 + 4 * sample or interval * 0.9 + interval * 0.2 * sample
				plant.coin_release_left = 0.5
				plant.production_bright_at = self.time
			end
		end
		if plant.anim_timer and plant.anim_timer > 0 then
			plant.anim_timer = plant.anim_timer - dt
			if plant.anim_timer <= 0 then
				plant.anim = "idle"
			end
		end
		if not plant._removed then
			if self.sun_rng and plant.production_timer then
				self:update_adventure_sun_production(plant, def, frame_dt)
			end
			self:update_plant_tags(plant, def, dt)
		end
		::continue::
	end
end

function World:explode(plant, def)
	emit(self, { type = "explode", x = plant.x, y = plant.y })
	for _, z in ipairs(self.zombies) do
		if z.state ~= "die" then
			local dx = math.abs(z.x - plant.x)
			local dy = math.abs(z.y - plant.y)
			if dx <= self.board.cw * 1.5 and dy <= self.board.ch * 1.5 then
				reduce_zombie_hp(z, def.explode)
				if z.hp <= 0 then
					kill_zombie(self, z, "explode")
				else
					emit(self, { type = "hit", x = z.x, y = z.y })
				end
			end
		end
	end
	self:remove_plant(plant)
end

do
	local function crossed_torch(row, start_x, end_x, direction, kind)
		local nearest
		for j = 1, row.n do
			local plant = row[j]
			if (plant.kind == "TorchWood" or kind == "pea" and plant.kind == "ThreeTorch")
				and not plant._removed and plant.hp > 0 and (plant.x - start_x) * direction > 0
				and (end_x - plant.x) * direction >= 0
				and (not nearest or (plant.x - nearest.x) * direction < 0) then
				nearest = plant
			end
		end
		return nearest
	end

	function World:pass_torchwood(projectile, row, start_x, end_x, direction)
		if not row or not projectile.can_ignite or projectile.kind == "firepea" then
			return
		end
		-- 同一小步内先融化冰豌豆，再检查是否经过了下一株树桩。
		if projectile.kind == "snow" then
			local torch = crossed_torch(row, start_x, end_x, direction, "snow")
			if not torch then return end
			projectile.kind = "pea"
			projectile.dmg = 20
			projectile.slow = nil
			projectile.freeze_value = nil
			start_x = torch.x
		end
		if projectile.kind ~= "pea" then return end
		local torch = crossed_torch(row, start_x, end_x, direction, "pea")
		if not torch then return end
		if torch.kind == "TorchWood" then
			projectile.kind, projectile.dmg = "firepea", projectile.dmg + 20
			return
		end

		-- 三线火炬依次发送本行、两侧、三行。越界的侧发改从本行前方出膛。
		local phase = torch.torch_phase or 0
		torch.torch_phase = (phase + 1) % 3
		local unit = self.board.cw / 1.35
		local function split(row_index)
			local shot = {}
			for key, value in pairs(projectile) do shot[key] = value end
			shot.id, shot.kind, shot.dmg = self.next_id, "firepea", projectile.dmg + 20
			shot.x, shot.y, shot.row = torch.x, self.board:row_bottom(torch.row) - unit, torch.row
			shot.threepeater_y = nil
			shot.threepeater = nil
			shot.launch_id = nil
			shot.contact_y = nil
			shot.hits = nil
			if shot.roof_height then
				shot.roof_height = Rules.roof_pea.height
			end
			if row_index < 1 or row_index > self.board.rows then
				shot.x = shot.x + 0.5 * unit
			elseif row_index ~= torch.row then
				shot.row = row_index
				shot.threepeater_y = self.board:row_bottom(row_index) - unit
			end
			self.next_id = self.next_id + 1
			self.projectiles[#self.projectiles + 1] = shot
		end
		if phase ~= 1 then split(torch.row) end
		if phase ~= 0 then
			split(torch.row - 1)
			split(torch.row + 1)
		end
		return true
	end
end

local function fire_splash_immune(zombie)
	return zombie.armor2_hp > 0 or Rules.zombies[zombie.kind].ice_rider
		or zombie.kind == "CatapultZombie" or zombie.kind == "CherryCatapultZombie"
		or zombie.kind == "LadderZombie" or zombie.kind == "SuperLadderZombie" or zombie.kind == "MachineNutZombie"
		or zombie.kind == "IronGargantuar" or zombie.kind == "SubmarineZombie"
end

local function hit_firepea(self, projectile, hit)
	-- 开盒等亡语生成的新单位不计入这次溅射。
	local count = #self.zombies
	damage_zombie(self, hit, projectile.dmg, "firepea", (projectile.dir or 1) < 0, projectile)
	thaw_zombie(hit)
	-- 原版先扣除直击伤害，再用目标此时的防具决定是否溅射。
	if fire_splash_immune(hit) then
		return
	end
	local nearby = {}
	for index = 1, count do
		local z = self.zombies[index]
		if z ~= hit and flat_target(self, z, false) and not fire_splash_immune(z)
			and in_circle(self, hit, z, 100 / 135) then
			nearby[#nearby + 1] = z
		end
	end
	local split = math.max(1, projectile.dmg // math.max(1, #nearby))
	local damage = math.min(split, math.floor(projectile.dmg * 0.33))
	for _, z in ipairs(nearby) do
		damage_zombie(self, z, damage, "firepea")
		thaw_zombie(z)
	end
end

local GENERIC_PLANT_BOX = { 0, 0.45, 1, 1 }

function World:plant_collision_box(plant, x, box)
	local board = self.board
	box = box or Rules.plant_shadow_boxes[plant.kind] or GENERIC_PLANT_BOX
	local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
	x = x or plant.x
	return x + box[1] * ux, board:physics_y(x, plant.y) - box[2] * uy, box[3] * ux / 2, box[4] * uy / 2
end

do
	local function collision_interval(from, delta, center, half)
		local low, high = center - half - from, center + half - from
		if delta == 0 then
			if low <= 0 and high >= 0 then return -math.huge, math.huge end
			return math.huge, -math.huge
		end
		if delta < 0 then return high / delta, low / delta end
		return low / delta, high / delta
	end
	local function box_entry(x, y, dx, dy, hw, hh, cx, cy, zw, zh)
		local x0, x1 = collision_interval(x, dx, cx, hw + zw)
		local y0, y1 = collision_interval(y, dy, cy, hh + zh)
		local at = math.max(0, x0, y0)
		if at <= math.min(1, x1, y1) then return at end
	end

	function World:plant_ice_contact(row, x, y, to_x, to_y, half_w, half_h)
		if not next(self.plant_ice) then return end
		local dx, dy = to_x - x, to_y - y
		local hit, first
		for r = row or 1, row or self.board.rows do
			for col = 1, self.board.cols do
				local ice = self.plant_ice[col * 100 + r]
				if ice then
					local at = box_entry(x, y, dx, dy, half_w, half_h,
						self:plant_collision_box(ice, nil, Rules.plant_ice.box))
					if at and (not first or at < first) then hit, first = ice, at end
				end
			end
		end
		return hit, first
	end

	local function star_land_target(self, zombie)
		-- 瓜跳的大跳排除在地面弹道外，窝瓜击飞则仍可用抬起后的框承伤。
		return zombie.hp > 0 and flat_target(self, zombie, true)
			and not zombie.flying and not zombie.pole_jump_time and not zombie.big_jump_vy
	end

	function World:star_search_target(plant)
		local board, spec = self.board, Rules.star_flight
		local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
		local y = board:physics_y(plant.x, plant.y) - spec.search_height * uy
		for _, zombie in ipairs(self.zombies) do
			if star_land_target(self, zombie) then
				local cx, cy, zw, zh = self:zombie_collision_box(zombie)
				local dx, dy = (cx - plant.x) / ux, (cy - y) / uy
				for _, dir in ipairs(spec.search) do
					local x0, x1 = collision_interval(0, dir[1], dx, zw / ux)
					local y0, y1 = collision_interval(0, dir[2], dy, zh / uy)
					if math.max(0, x0, y0) <= math.min(x1, y1) then return true end
				end
			end
		end
		return false
	end

	local function star_box_edge(vx, vy, dx, dy, zw, zh)
		local spec = Rules.star_flight
		local ax, ay = math.abs(vx), math.abs(vy)
		local hw, hh = spec.half_width, spec.half_height
		local broad_w, broad_h = ax * hw + ay * hh, ay * hw + ax * hh
		if math.abs(dx) > zw + broad_w or math.abs(dy) > zh + broad_h then return end
		-- 再沿弹框的两条轴检查，避免斜星只擦到外接矩形的角也被拦住。
		local along = dx * vx + dy * vy
		local reach = zw * ax + zh * ay
		if math.abs(along) <= hw + reach and math.abs(dy * vx - dx * vy) <= hh + zw * ay + zh * ax then
			return along - reach
		end
	end

	function World:star_flight_contact(shot, x, y, ux, uy)
		local vx, vy = shot.vx, shot.vy
		-- 左向星按 Left 的同行规则接触，另外四向按 Free 规则允许跨行。
		local straight_row = vy == 0 and shot.row or nil
		local target, ice, first
		if next(self.plant_ice) then
			for row = straight_row or 1, straight_row or self.board.rows do
				for col = 1, self.board.cols do
					local block = self.plant_ice[col * 100 + row]
					if block then
						local cx, cy, zw, zh = self:plant_collision_box(block, nil, Rules.plant_ice.box)
						local edge = star_box_edge(vx, vy, (cx - x) / ux, (cy - y) / uy, zw / ux, zh / uy)
						if edge and (not first or edge < first) then ice, first = block, edge end
					end
				end
			end
		end
		for _, zombie in ipairs(self.zombies) do
			if star_land_target(self, zombie)
				and (not straight_row or zombie.row == straight_row
					or zombie.kind == "ZombieBoss" or zombie.kind == "ZombieBoss2") then
				local cx, cy, zw, zh = self:zombie_collision_box(zombie)
				local edge = star_box_edge(vx, vy, (cx - x) / ux, (cy - y) / uy, zw / ux, zh / uy)
				-- 同位置的两个僵尸都接触同一颗星时，复现重叠样本中后入场者承伤的顺序。
				if edge and (not first or edge < first or target and edge == first) then
					target, ice, first = zombie, nil, edge
				end
			end
		end
		return target, ice
	end

	function World:threepeater_contact(shot, to_x, to_y)
		local board = self.board
		local box = Rules.flat_pea_boxes[shot.kind]
		local half_w = box[1] * board.cw / 2.7
		local half_h = box[2] * board.ch / board:unity_row_height() / 2
		local x, y = shot.x, shot.contact_y
		local dx, dy = to_x - x, to_y - y
		local ice, first = self:plant_ice_contact(shot.row, x, y, to_x, to_y, half_w, half_h)
		local target
		-- 主弹和侧弹都要求同行，命中时刻由碰撞框实际接触决定。
		for _, zombie in ipairs(self.zombies) do
			if zombie.row == shot.row and flat_target(self, zombie, false) then
				local at = box_entry(x, y, dx, dy, half_w, half_h, self:zombie_collision_box(zombie))
				if at and (not first or at < first) then target, ice, first = zombie, nil, at end
			end
		end
		return target, ice, first or 1
	end

	function World:three_spike_contact(shot, from_x, from_y)
		local spec, board = Rules.three_spike, self.board
		local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
		local half_w, half_h = spec.box[3] * ux / 2, spec.box[4] * uy / 2
		local x = from_x + spec.box[1] * ux
		local y = board:physics_y(from_x, from_y) - spec.box[2] * uy
		local dx, dy = shot.x - from_x, board:physics_y(shot.x, shot.y) - spec.box[2] * uy - y
		local ice, stop = self:plant_ice_contact(shot.row, x, y, x + dx, y + dy, half_w, half_h)
		local contacts = {}
		for _, zombie in ipairs(self.zombies) do
			if zombie.row == shot.row and not shot.hits[zombie.id] and not zombie.big_jump_vy
				and not zombie.bungi_timer and flat_target(self, zombie, false) then
				local at = box_entry(x, y, dx, dy, half_w, half_h, self:zombie_collision_box(zombie))
				if at and (not stop or at < stop) then
					contacts[#contacts + 1] = { zombie = zombie, at = at }
				end
			end
		end
		table.sort(contacts, function(a, b)
			return a.at < b.at or a.at == b.at and a.zombie.id < b.zombie.id
		end)
		for _, contact in ipairs(contacts) do
			local target = contact.zombie
			if flat_target(self, target, false) then
				shot.hits[target.id] = true
				damage_zombie(self, target, shot.dmg, "spike", true)
				if spec.vehicles[target.kind] then
					damage_zombie(self, target, target.body_max_hp * spec.vehicle_percent // 100, "spike", true, shot)
					return true
				end
			end
		end
		if ice then
			self:damage_plant_ice(ice, shot.dmg)
			return true
		end
	end
end

do
	local spec = Rules.cherry_impact
	local cherry_healing = {
		CherryNut = true, CherryPumpkin = true, CherryUltimatePumpkin = true, BigPumpkin = true,
	}

	local function hit(self, plant, damage)
		local def = Rules.plants[plant.kind]
		if not targetable(plant, true) or plant.hp <= 0 or def.air or def.caltrop then return end
		if cherry_healing[plant.kind] then
			plant.hp = math.min(plant.max_hp, plant.hp + spec.heal)
			return
		end
		local shell = self:plant_at(plant.col, plant.row)
		while shell and shell.layer ~= "Pumpkin" do shell = shell.on end
		if shell and cherry_healing[shell.kind] then return end
		damage_plant(self, plant, plant.kind == MACHINE_NUT and damage // 2 or damage, "zombie_damage")
		return plant.hp <= 0
	end

	function World:explode_super_cherry(p, target, row)
		local board = self.board
		local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
		local x = p.x
		local y = p.contact_y or board:physics_y(x, p.y)
		local enemy = p.zombie_bullet or p.kind == "cherry_basketball"
		local plant_damage = p.super_cherry and spec.plant_damage or p.dmg
		local zombie_damage = p.super_cherry and p.dmg or spec.zombie_damage
		local splash = true
		local nearby = {}
		row = row or p.row
		if target then
			local def = Rules.plants[target.kind]
			x, y, row = x + spec.plant_hit_dx / ux, y - spec.plant_hit_dy / uy, target.row
			splash = target.layer ~= "Pumpkin" and not def.big_nut and target.kind ~= "Firecracker"
				and target.kind ~= "CherryJalapeno" and (not def.nut or self.level.difficulty == 5)
			if hit(self, target, plant_damage) then
				if p.owner and target.kind ~= "HypnoShroom" and def.effect == "charm" then
					charm_zombie(self, p.owner)
				end
				self:remove_plant(target, "zombie_damage")
			end
			if splash then
				for _, plant in ipairs(self.plants) do
					if math.abs(plant.col - target.col) + math.abs(plant.row - target.row) == 1 then
						nearby[#nearby + 1] = plant
					end
				end
			end
		else
			-- 己方爆炸只作用于可吸收樱桃的植株。敌方爆炸还伤及圈内其他植株。
			for _, plant in ipairs(self.plants) do
				if (enemy or cherry_healing[plant.kind]) and math.abs(plant.row - row) <= 1 then
					local cx, cy, hw, hh = self:plant_collision_box(plant)
					if circle_overlaps_box(x, y, ux, uy, spec.radius ^ 2, cx, cy, hw, hh) then
						nearby[#nearby + 1] = plant
					end
				end
			end
		end
		-- 同一次爆炸先结算每一层伤害，再拆除被炸毁的花盆和载荷。
		local dead = {}
		for _, plant in ipairs(nearby) do
			if hit(self, plant, plant_damage) then dead[#dead + 1] = plant end
		end
		for _, plant in ipairs(dead) do self:remove_plant(plant, "zombie_damage") end

		if splash then
			for i = 1, #self.zombies do
				local zombie = self.zombies[i]
				if math.abs(zombie.row - row) <= 1 and flat_target(self, zombie, true, enemy)
					and not zombie.flying and not zombie.big_jump_vy and not zombie.bungi_timer then
					local cx, cy, hw, hh = self:zombie_collision_box(zombie)
					if circle_overlaps_box(x, y, ux, uy, spec.radius ^ 2, cx, cy, hw, hh) then
						local damage = zombie.kind == "CherryNutZombie" and zombie_damage // 2 or zombie_damage
						damage_zombie(self, zombie, damage, "super_cherry", true)
					end
				end
			end
		end
		emit(self, { type = (splash or p.kind == "cherry_basketball") and "explode" or "hit",
			kind = p.kind, x = p.x, y = p.y })
	end
end

local function basketball_impact(self, p, target)
	local cherry = p.kind == "cherry_basketball"
	local umbrella = target and umbrella_for(self, target.col, target.row)
	if umbrella then
		local rebound = Rules.umbrella_rebound
		local returns_melon = rebound.kinds[umbrella.kind]
		local pot = umbrella.on and umbrella.on.kind == "UmbrellaPot"
		umbrella_block(self, umbrella)
		if umbrella.kind == "MelonUmbrella" then
			umbrella.umbrella_energy = (umbrella.umbrella_energy or 0) + p.dmg
		elseif umbrella.kind == "RedEmeraldUmbrella" and self.money then
			self:spawn_plant_sun(umbrella, 25, true)
			self:spawn_plant_sun(umbrella, 25, true)
		end
		if cherry and umbrella.kind ~= "CherryUmbrella" then
			damage_plant(self, umbrella, rebound.lob_cherry_cost, "zombie_damage")
			if umbrella.hp <= 0 then
				self:remove_plant(umbrella, "zombie_damage")
			end
		end
		if umbrella.kind == "BloverUmbrella" then
			-- 浮空伞直接改速度，弹体从接触时刻起停止碰撞。
			p.vx, p.vy = p.vx * 2, -p.vy
			p.reflect_wait, p.arc_target = 0, nil
			return true
		end
		if returns_melon then
			-- 原版在接触点生成一个西瓜，反转两轴速度并保留抛投移动方式。
			p.kind, p.dmg = "melon", Rules.plants[umbrella.kind].dmg * (pot and 2 or 1)
			p.lob_flight, p.lob_vx, p.lob_vy = true, -p.vx, -p.vy
			p.vx, p.vy, p.arc_target, p.super_cherry = nil, nil, nil, nil
			return true
		end
		-- 拦截时保留当前位置和落地速度，禁用碰撞后再施加反弹。
		p.reflect_wait, p.arc_target = Rules.basketball.reflect_wait, nil
		return true
	end
	if cherry then
		self:explode_super_cherry(p, target)
		return
	end
	if target then
		damage_plant(self, target, p.dmg, "zombie_damage")
		if target.hp <= 0 then self:remove_plant(target, "zombie_damage") end
		emit(self, { type = "hit", kind = p.hit_kind or p.kind, x = p.x, y = p.y })
	end
end

function World:update_reflected_basketball(p, dt)
	local board = self.board
	local uy = board:unity_row_height() / board.ch
	local gravity = Rules.basketball.gravity / uy
	local y = board:physics_y(p.x, p.y)
	local wait = math.min(p.reflect_wait, dt)
	if p.reflect_wait > 0 then
		p.x = p.x + p.vx * wait
		y = y + (p.vy + gravity * wait / 2) * wait
		p.vy = p.vy + gravity * wait
		p.reflect_wait = p.reflect_wait - wait
		if p.reflect_wait <= 1e-9 then
			p.reflect_wait = 0
			p.vx, p.vy = p.vx * 2, -p.vy
		end
	end
	local flight = dt - wait
	p.x = p.x + p.vx * flight
	y = y + (p.vy + gravity * flight / 2) * flight
	p.y = y - board:physics_y(p.x, 0)
	p.vy = p.vy + gravity * flight
	return p.x < board.left - board.cw or p.x > board.right + board.cw
		or p.reflect_wait == 0 and p.vy >= 0 and p.y >= board:row_bottom(p.row) - Rules.basketball.ground_height / uy
end

do
	local rules = Rules.trident

	local function trident_hittable(plant)
		return plant.hp > 0 and targetable(plant, true) and not Rules.plants[plant.kind].air
	end

	local function trident_targetable(plant)
		-- 花盆和南瓜不参与瞄准，没有锁定目标的叉仍会与它们碰撞。
		return trident_hittable(plant) and plant.layer ~= "Pumpkin" and plant.layer ~= "Pot"
	end

	function World:touches_trident_plant(zombie, row)
		local x, y, hw, hh = self:zombie_collision_box(zombie)
		for i = 1, row and row.n or 0 do
			local plant = row[i]
			local def = Rules.plants[plant.kind]
			if plant.hp > 0 and plant.row == zombie.row and targetable(plant, true) and not def.caltrop
				and not def.air and boxes_overlap(x, y, hw, hh, self:plant_collision_box(plant)) then
				return true
			end
		end
		return false
	end

	local function hit_trident(self, p, target)
		local damage = math.max(60, target.hp // 5)
		if target.kind == "EmeraldUmbrella" or target.kind == "RedEmeraldUmbrella" then
			damage = damage // 4
		end
		damage_plant(self, target, damage, "zombie_damage")
		if target.hp <= 0 then
			self:remove_plant(target, "zombie_damage")
		elseif not p.trident_cold or not self:freeze_plant(target) then
			target.wet_until = self.time + 5
		end
		emit(self, { type = "hit", kind = p.hit_kind or p.kind, x = p.x, y = p.y })
	end

	local function trident_contact(self, p, row, y, ux, uy)
		local box = p.trident_cold and Rules.snow_trident or rules
		local speed = math.sqrt(p.vx * p.vx + p.vy * p.vy)
		-- 刚体朝向取速度角加 180 度。把碰撞框转到 y 向下的物理坐标，再做分离轴查询。
		local c, s = -p.vx / speed, p.vy / speed
		local ac, as = math.abs(c), math.abs(s)
		local x = p.x / ux + box.box_x * c + box.box_y * s
		y = y / uy + box.box_x * s - box.box_y * c
		local target = p.trident_target
		local locked = target and not target._removed
		for i = 1, row and row.n or 0 do
			local plant = row[i]
			if (not locked or plant == target) and plant.row == p.row and trident_hittable(plant) then
				local cx, cy, hw, hh = self:plant_collision_box(plant)
				local dx, dy = cx / ux - x, cy / uy - y
				hw, hh = hw / ux, hh / uy
				if math.abs(dx) <= hw + box.half_width * ac + box.half_height * as
					and math.abs(dy) <= hh + box.half_width * as + box.half_height * ac
					and math.abs(dx * c + dy * s) <= box.half_width + hw * ac + hh * as
					and math.abs(dx * s - dy * c) <= box.half_height + hw * as + hh * ac then
					return plant
				end
			end
		end
	end

	function World:update_trident(p, row, dt, physics_phase)
		local age = p.trident_age
		p.trident_age = age + dt
		if not p.trident_landed then
			local board = self.board
			local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
			local step = Rules.zombie_physics_step
			local elapsed = physics_phase + math.min(dt, math.max(0, rules.lifetime - age))
			local steps = (elapsed + 1e-9) // step
			local y = board:physics_y(p.x, p.y)
			for _ = 1, steps do
				p.vy = p.vy - p.gravity * step
				p.x, y = p.x + p.vx * ux * step, y - p.vy * uy * step
				p.y = y - board:physics_y(p.x, 0)
				p.angle = math.atan(-p.vy * uy, p.vx * ux)
				local target = trident_contact(self, p, row, y, ux, uy)
				if target then
					hit_trident(self, p, target)
					return true
				end
				if p.y > board:row_bottom(p.row) then
					if is_water_row(self, p.row) then return true end
					p.trident_landed = true
					break
				end
			end
		end
		return p.trident_age > rules.lifetime + 1e-9
	end

	local function spawn_trident(self, zombie, x, y, target, horizontal_vx)
		local board = self.board
		local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
		local p = {
			id = self.next_id, kind = "trident", row = zombie.row, x = x, y = y - board:physics_y(x, 0),
			trident_target = target, trident_age = 0,
			trident_cold = zombie.kind == "SnowDrownZombie",
			vx = horizontal_vx or rules.free_vx,
			vy = horizontal_vx and Rules.trident_giant.vy or rules.free_vy, gravity = rules.free_gravity,
		}
		if target then
			p.travel, p.gravity = rules.aim_time, rules.aimed_gravity
			local aim_y = board:physics_y(target.x, target.y) - rules.aim_height * uy
			p.vx = (target.x - x) / (p.travel * ux)
			p.vy = (y - aim_y) / (p.travel * uy) + p.gravity * p.travel / 2
		end
		p.angle = math.atan(-p.vy * uy, p.vx * ux)
		self.next_id = self.next_id + 1
		self.projectiles[#self.projectiles + 1] = p
	end

	function World:launch_trident(zombie, row)
		local board = self.board
		local col = math.floor((zombie.x - board.left) / board.cw) + 1
		local target
		local priority = -1
		for i = 1, row and row.n or 0 do
			local plant = row[i]
			if plant.col <= col - 4 and trident_targetable(plant) then
				local rank = (plant.kind == "SuperUmbrella" or plant.kind == "EmeraldUmbrella") and 1 or 0
				if rank > priority or rank == priority and plant.col > target.col then
					target, priority = plant, rank
				end
			end
		end
		local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
		local muzzle = zombie.kind == "SnowDrownZombie" and Rules.snow_trident or rules
		local x = zombie.x + muzzle.muzzle_x * ux
		local y = board:physics_y(zombie.x, board:zombie_shadow_y(zombie)) - muzzle.muzzle_y * uy
		spawn_trident(self, zombie, x, y, target)
		emit(self, { type = "zombie_shoot", kind = zombie.kind, x = zombie.x, y = zombie.y })
	end

	function World:update_giant_trident(zombie, dt)
		local giant = Rules.trident_giant
		local elapsed = zombie.trident_giant_elapsed + dt
		if not zombie.trident_spent and elapsed >= giant.release - 1e-9 then
			zombie.trident_spent = true
			local board = self.board
			local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
			local x = zombie.x + giant.muzzle_x * ux
			local y = board:physics_y(zombie.x, board:zombie_shadow_y(zombie)) - giant.muzzle_y * uy
			local rng = self.zombie_shoot_rng
			local spread = {}
			for i = 1, giant.count do
				spread[i] = {
					x = x + (rng(1001) - 501) / 500 * giant.spread_x * ux,
					y = y - (rng(1001) - 501) / 500 * giant.spread_y * uy,
				}
			end
			-- 原版先生成带随机偏移的弹体，再在各自的 Start 中抽取水平速度。
			for _, origin in ipairs(spread) do
				local speed = giant.min_speed + (giant.max_speed - giant.min_speed) * (rng(1001) - 1) / 1000
				spawn_trident(self, zombie, origin.x, origin.y, nil, -speed)
			end
			emit(self, { type = "zombie_shoot", kind = zombie.kind, x = zombie.x, y = zombie.y })
		end
		if elapsed >= giant.exit - 1e-9 then
			zombie.trident_giant_elapsed, zombie.state = nil, "walk"
		else
			zombie.trident_giant_elapsed = elapsed
		end
	end
end

function World:hit_lob_ground(p)
	emit(self, { type = "hit", kind = p.hit_kind or p.kind, x = p.x, y = p.y })
	if p.coin_value and self.level.adventure then
		self:spawn_adventure_coin(p.x, p.y, p.coin_value, true)
	end
end

function World:hit_lob_landing(p, landing)
	local direct, distance
	for _, zombie in ipairs(self.zombies) do
		if zombie.row == landing.row and zombie.state ~= "thrown" and lob_target(zombie) then
			local gap = landing.x - zombie.x
			if gap >= -14 and gap <= 34 and (not direct or math.abs(gap) < distance) then
				direct, distance = zombie, math.abs(gap)
			end
		end
	end
	if direct then
		self:damage_lob_target(p, direct)
	else
		self:hit_lob_ground(p)
	end
	return direct
end

function World:spawn_portal_hole(p, target)
	local board, spec = self.board, Rules.portal_corn
	local row = target and target.row or p.row
	local x = target and target.x or p.x
	local y = target and board:row_bottom(row) - spec.hit_height * board.ch / board:unity_row_height() or p.y
	self.portal_holes[#self.portal_holes + 1] = {
		x = x, y = y, row = row, damage = p.dmg, blast_at = self.time + spec.blast_at, contacts = {},
	}
end

function World:update_portal_hole_speed(zombie)
	local eligible = hostile(zombie) and not (zombie.flying or zombie.underground or submerged(self, zombie)
		or zombie.bungi_timer or zombie.state == "thrown" or zombie.big_jump_vy
		or zombie.whale_jump or Rules.zombies[zombie.kind].leader)
	local board, spec = self.board, Rules.portal_corn
	local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
	local cx, cy, hw, hh = self:zombie_collision_box(zombie)
	local speed, exited = 1, false
	for _, hole in ipairs(self.portal_holes) do
		if boxes_overlap(cx, cy, hw, hh,
			hole.x, board:physics_y(hole.x, hole.y), spec.slow_half_width * ux, spec.slow_half_height * uy) then
			hole.contacts[zombie] = true
			if eligible and hole.row == zombie.row then
				local distance = math.abs(zombie.x - hole.x) / (spec.slow_half_width * ux)
				speed = math.min(speed, spec.min_speed + (1 - spec.min_speed) * math.min(distance, 1))
			end
		elseif hole.contacts[zombie] then
			exited = true
			hole.contacts[zombie] = nil
		end
	end
	-- 原版持续接触时保留最低乘数，退出触发框才重置。
	if not exited then speed = math.min(speed, zombie.portal_hole_speed or 1) end
	zombie.portal_hole_speed = speed < 1 and speed or nil
end

function World:update_portal_holes()
	local board, spec = self.board, Rules.portal_corn
	local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
	for i = #self.portal_holes, 1, -1 do
		local hole = self.portal_holes[i]
		if self.time + 1e-9 >= hole.blast_at then
			table.remove(self.portal_holes, i)
			for zombie in pairs(hole.contacts) do zombie.portal_hole_speed = nil end
			local y = board:physics_y(hole.x, hole.y)
			emit(self, { type = "explode", x = hole.x, y = hole.y })
			for j = 1, #self.zombies do
				local zombie = self.zombies[j]
				if hostile(zombie) and not zombie.underground
					and circle_overlaps_box(hole.x, y, ux, uy, spec.blast_radius ^ 2, self:zombie_collision_box(zombie)) then
					local killed = damage_zombie(self, zombie, hole.damage, "melon_splash", true)
					if not killed and zombie.portal_left then
						zombie.portal_elapsed = zombie.portal_elapsed + spec.portal_elapsed
					end
				end
			end
		end
	end
end

function World:damage_lob_target(p, zombie)
	if p.portal_corn and p.kind == "butter" then
		self:spawn_portal_hole(p, zombie)
	end
	if p.coin_value and self.level.adventure then
		-- CoinMoney 先在黄油触碰处创建，再结算伤害和定身。
		self:spawn_adventure_coin(p.x, p.y, p.coin_value, true)
	end
	local executes = p.execution and zombie.hp - zombie.armor2_hp <= p.execution
	local damage = executes and 1000000 or p.dmg
	local killed
	if p.winter_melon then
		if zombie.freeze_timer > 0 then damage = damage * 4 end
		killed = damage_zombie(self, zombie, damage, "winter_melon", true, p)
		add_freeze_value(self, zombie, 50)
	else
		local reason = p.kind == "melon" and "melon"
			or executes and zombie.kind == "SuperGargantuar" and "max_damage" or "lob"
		killed = damage_zombie(self, zombie, damage, reason, true, p)
	end
	if not killed and p.kind == "butter" and not p.portal_corn and can_butter(zombie) then
		zombie.butter_timer = zombie.armored_speed and math.max(zombie.butter_timer or 0, 2) or 4
	end
	if p.coin_value and not self.level.adventure then
		self:spawn_sun(p.x, p.y, zombie.y, p.coin_value).coin = true
	end
end

function World:relay_lob(p)
	local umbrella = p.lob_umbrella
	p.lob_umbrella = nil
	umbrella_block(self, umbrella, true)
	local row_range = umbrella.on and umbrella.on.kind == "UmbrellaPot" and 1 or 0
	local vision = self:thrower_vision_x()
	local target, nearest
	for _, zombie in ipairs(self.zombies) do
		if math.abs(zombie.row - umbrella.row) <= row_range and zombie.x < vision and lob_target(zombie, true) then
			local distance = math.abs(zombie.x - umbrella.x)
			if not target or distance < nearest then
				target, nearest = zombie, distance
			end
		end
	end
	if target then
		p.row = target.row
		p.dmg = math.floor(p.dmg * 1.75)
		p.lob_relayed = true
		aim_lob(self, p, target, 0.5)
	else
		local board = self.board
		aim_arc(p, { id = 0, x = board:col_center(board.cols), y = umbrella.y, row = umbrella.row }, 0.5)
	end
end

local function melon_impact(self, p, direct)
	if not direct or p.portal_melon then
		emit_impact(self, p)
	end
	-- 原版按碰撞查询回报的总数衰减，再筛选可受溅射的目标。每次查询最多 50 个碰撞体。
	local board = self.board
	local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
	local y = board:physics_y(p.x, p.y) + Rules.throw_lob.ground_height / uy
	local nearby, overlaps, has_portaled = {}, 0, false
	for _, zombie in ipairs(self.zombies) do
		if zombie.state ~= "die" then
			if circle_overlaps_box(p.x, y, ux, uy, MELON_RADIUS ^ 2, self:zombie_collision_box(zombie)) then
				overlaps = overlaps + 1
				-- 普通溅射允许空中小鬼，传送西瓜另走 ThrowLandStatus。
				if (p.portal_melon and zombie.state ~= "thrown" or not p.portal_melon and zombie ~= direct)
					and math.abs(zombie.row - p.row) <= 1 and lob_target(zombie) then
					nearby[#nearby + 1] = zombie
					has_portaled = has_portaled or zombie.portal_left ~= nil
				end
				if not p.portal_melon and overlaps == 50 then break end
			end
		end
	end
	if p.portal_melon then
		if has_portaled then
			local spec = Rules.portal_melon
			local cap = p.melon_pot and spec.pot_transfers or spec.transfers
			for i = 1, math.min(cap, #nearby) do
				self:set_portaled(nearby[i], Rules.portal_pea.portal_duration)
			end
		end
		for _, zombie in ipairs(nearby) do
			damage_zombie(self, zombie, p.dmg, "melon_splash", true)
		end
		return
	end
	if #nearby == 0 then
		return
	end
	local damage = p.melon_pot and p.dmg * 0.67
		or math.min(p.dmg * 0.33, math.max(1, p.dmg * 8 // overlaps))
	for _, zombie in ipairs(nearby) do
		if p.winter_melon then
			-- 冰瓜溅射先累计冻结值，伤害乘四后再取整。
			add_freeze_value(self, zombie, 5)
			local cold_damage = zombie.freeze_timer > 0 and damage * 4 or damage
			damage_zombie(self, zombie, math.floor(cold_damage), "winter_melon", true)
		else
			damage_zombie(self, zombie, math.floor(damage), "melon_splash", true)
		end
	end
end

function World:explode_gold_bomb(p)
	local board = self.board
	local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
	local y = board:physics_y(p.x, p.y)
	-- 圆形查询以落地弹体为中心，碰撞框擦到圆边也会受伤。
	for index = 1, #self.zombies do
		local zombie = self.zombies[index]
		if math.abs(zombie.row - p.row) <= 1 and hostile(zombie) and not submerged(self, zombie)
			and (not zombie.underground or zombie.miner_phase) and not zombie.flying
			and zombie.state ~= "thrown" and not zombie.big_jump_vy and not zombie.bungi_timer
			and zombie.kind ~= "GoldBungiZombie" and zombie.kind ~= "ZombieBoss" and zombie.kind ~= "ZombieBoss2" then
			if circle_overlaps_box(p.x, y, ux, uy, 2 ^ 2, self:zombie_collision_box(zombie)) then
				damage_zombie(self, zombie, Rules.gold_bomb.damage, "gold_bomb", true)
			end
		end
	end
	emit(self, { type = "explode", x = p.x, y = p.y })
end

do
	local function axis_interval(start, finish, center, half)
		local delta = finish - start
		if math.abs(delta) < 1e-9 then
			if math.abs(start - center) <= half then return 0, 1 end
			return 1, 0
		end
		local enter = (center - half - start) / delta
		local leave = (center + half - start) / delta
		return math.min(enter, leave), math.max(enter, leave)
	end

	local function contact_fraction(x, y, to_x, to_y, cx, cy, half_width, half_height)
		local x_enter, x_leave = axis_interval(x, to_x, cx, half_width)
		local y_enter, y_leave = axis_interval(y, to_y, cy, half_height)
		local enter = math.max(0, x_enter, y_enter)
		if enter <= math.min(1, x_leave, y_leave) then return enter end
	end

	local function sampled_contact_fraction(x, y, to_x, to_y, cx, cy, half_width, half_height)
		-- 抛投刚体只在采样位置触发接触。入框比例仅用来给已接触的目标排序。
		if math.abs(to_x - cx) <= half_width and math.abs(to_y - cy) <= half_height then
			return contact_fraction(x, y, to_x, to_y, cx, cy, half_width, half_height) or 1
		end
	end

	function World:update_snowball(p, row, steps)
		local board, spec = self.board, Rules.snow_gun
		local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
		local half_width, half_height = spec.box[1] * ux / 2, spec.box[2] * uy / 2
		local offset_y, gravity = spec.box[3] * uy, spec.gravity * uy
		local ground = board:row_bottom(p.row) - spec.ground_height * uy
		local step = Rules.zombie_physics_step
		for _ = 1, steps do
			-- 抛投落地检查读取上一物理步的采样点。
			if p.y > ground and p.vy > 0 then
				emit(self, { type = "hit", kind = p.hit_kind or p.kind, x = p.x, y = p.y })
				return true
			end
			local x, y = p.x, board:physics_y(p.x, p.y)
			p.vy = p.vy + gravity * step
			local to_x = x + p.vx * step
			local to_y = y + p.vy * step
			p.x, p.y = to_x, to_y - board:physics_y(to_x, 0)
			local fraction, hit, hit_zombie = 1
			for i = 1, row and row.n or 0 do
				local plant = row[i]
				if targetable(plant) and plant.hp > 0 and not Rules.plants[plant.kind].air then
					local cx, cy, hw, hh = self:plant_collision_box(plant)
					local contact = sampled_contact_fraction(x, y - offset_y, to_x, to_y - offset_y,
						cx, cy, hw + half_width, hh + half_height)
					if contact and contact <= fraction then
						fraction, hit = contact, plant
					end
				end
			end
			for _, zombie in ipairs(self.zombies) do
				if zombie.row == p.row and zombie.state ~= "thrown" and zombie.hp > zombie.armor_hp
					and lob_target(zombie, false, true) then
					local cx, cy, hw, hh = self:zombie_collision_box(zombie)
					local contact = sampled_contact_fraction(x, y - offset_y, to_x, to_y - offset_y,
						cx, cy, hw + half_width, hh + half_height)
					if contact and (contact < fraction or contact == fraction and not hit and not hit_zombie) then
						fraction, hit, hit_zombie = contact, nil, zombie
					end
				end
			end
			if hit then self:hit_snowball_plant(p, hit) end
			if hit_zombie then self:hit_snowball_zombie(p, hit_zombie) end
			if hit or hit_zombie then
				emit(self, { type = "hit", kind = p.hit_kind or p.kind, x = p.x, y = p.y })
				return true
			end
		end
	end

	function World:update_catapult_flight(p, row, dt, phase)
		local board, rules = self.board, Rules.basketball
		local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
		local gravity = rules.gravity / uy
		local box = rules.boxes[p.kind]
		local offset_x, offset_y = (box.offset_x or 0) / ux, -box.offset_y / uy
		local half_width, half_height = box.width / (2 * ux), box.height / (2 * uy)
		local ground = board:row_bottom(p.row) - rules.ground_height / uy
		local step = Rules.zombie_physics_step
		local elapsed = phase + dt
		local steps = (elapsed + 1e-9) // step
		for i = 1, steps do
			-- MoveWay_throw 先检查当前高度，再由 Bullet.FixedUpdate 写入本步速度。
			if p.y > ground and p.vy > 0 then
				basketball_impact(self, p)
				return true
			end
			local x, y = p.x, board:physics_y(p.x, p.y)
			p.vy = p.vy + gravity * step
			local to_x = x + p.vx * step
			local to_y = y + p.vy * step
			p.x, p.y = to_x, to_y - board:physics_y(to_x, 0)
			local fraction, hit, hit_zombie = 1
			-- 瞄点只参与初速解算。真实触发由当前同行的植物碰撞框决定。
			for i = 1, row and row.n or 0 do
				local plant = row[i]
				local def = Rules.plants[plant.kind]
				if targetable(plant, true) and plant.hp > 0 and not def.air and not def.caltrop then
					local cx, cy, hw, hh = self:plant_collision_box(plant)
					local contact = sampled_contact_fraction(x + offset_x, y + offset_y, to_x + offset_x, to_y + offset_y,
						cx, cy, hw + half_width, hh + half_height)
					if contact and (contact < fraction or contact == fraction and not hit) then
						fraction, hit = contact, plant
					end
				end
			end
			for _, zombie in ipairs(self.zombies) do
				if zombie.row == p.row and zombie.hp > 0 and flat_target(self, zombie, false, true)
					and not zombie.big_jump_vy and not zombie.bungi_timer then
					local cx, cy, hw, hh = self:zombie_collision_box(zombie)
					local contact = sampled_contact_fraction(x + offset_x, y + offset_y, to_x + offset_x, to_y + offset_y,
						cx, cy, hw + half_width, hh + half_height)
					if contact and (contact < fraction or contact == fraction and not hit and not hit_zombie) then
						fraction, hit, hit_zombie = contact, nil, zombie
					end
				end
			end
			if hit_zombie then
				if p.super_cherry then
					self:explode_super_cherry(p, nil, hit_zombie.row)
				else
					damage_zombie(self, hit_zombie, p.dmg, p.kind)
				end
				return true
			end
			if hit then
				if basketball_impact(self, p, hit) then
					if p.lob_flight then return self:update_lob_flight(p, steps - i) end
					local remaining = math.max(0, elapsed - i * step)
					return self:update_reflected_basketball(p, remaining)
				end
				return true
			end
		end
	end

	local function start_lob_flight(board, shot, gravity, uy)
		local aim = shot.arc_target
		local aim_y = board:physics_y(aim.x, aim.y)
		if shot.lob_umbrella then aim_y = aim_y - Rules.throw_lob.plant_aim_height / uy end
		shot.lob_vx = (aim.x - shot.x) / shot.travel
		shot.lob_vy = (aim_y - board:physics_y(shot.x, shot.y)) / shot.travel - gravity * shot.travel / 2
	end

	local function lob_contacts(self, p, from_x, from_y, x, y, box, ux, uy)
		local board = self.board
		local hw, hh = box[3] / (2 * ux), box[4] / (2 * uy)
		local ox, oy = box[1] / ux, box[2] / uy
		from_x, from_y = from_x + ox, from_y - oy
		x, y = x + ox, y - oy
		local contacts
		local umbrella = p.lob_umbrella
		if umbrella and targetable(umbrella) and umbrella.row == p.row then
			local canopy = Rules.throw_lob.canopy
			local cx = umbrella.x + canopy[1] / ux
			local cy = board:physics_y(umbrella.x, umbrella.y) - canopy[2] / uy
			local target_hw, target_hh = canopy[3] / (2 * ux), canopy[4] / (2 * uy)
			local at = sampled_contact_fraction(from_x, from_y, x, y, cx, cy, hw + target_hw, hh + target_hh)
			if at then
				contacts = { { umbrella = true, at = at, order = 0 } }
			end
		end
		for index, zombie in ipairs(self.zombies) do
			if zombie.row == p.row and (not p.lob_hits or not p.lob_hits[zombie.id])
				and zombie.state ~= "thrown" and lob_target(zombie) then
				local cx, cy, width, height = self:lob_body_box(zombie)
				cy = board:physics_y(zombie.x, cy)
				local at = sampled_contact_fraction(from_x, from_y, x, y, cx, cy, hw + width / 2, hh + height / 2)
				if at then
					contacts = contacts or {}
					contacts[#contacts + 1] = { zombie = zombie, at = at, order = index }
				end
			end
		end
		if contacts and #contacts > 1 then
			-- 只给同一步已重叠的对象排序，各回调使用物理步结束后的位置。
			table.sort(contacts, function(a, b) return a.at < b.at or a.at == b.at and a.order < b.order end)
		end
		return contacts
	end

	function World:update_lob_flight(p, steps)
		local board, rules = self.board, Rules.throw_lob
		local gold_bomb = p.kind == "gold_bomb"
		local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
		local gravity = rules.gravity / uy
		local box = p.portal_corn and rules.portal_corn or p.lob_large_corn and rules.corn or rules[p.kind] or rules.cabbage
		local ground = board:row_bottom(p.row) - rules.ground_height / uy
		local step = Rules.zombie_physics_step
		for _ = 1, steps do
			if not p.lob_vx then start_lob_flight(board, p, gravity, uy) end
			-- MoveWay_throw 先检测上一物理步的落点，再更新本步的速度与坐标。
			if p.y > ground and p.lob_vy > 0 then
				if gold_bomb then
					self:explode_gold_bomb(p)
				elseif p.kind == "melon" then
					melon_impact(self, p)
				else
					self:hit_lob_ground(p)
					if p.portal_corn and p.kind == "butter" then self:spawn_portal_hole(p) end
				end
				return true
			end
			local from_x, from_y = p.x, board:physics_y(p.x, p.y)
			p.lob_vy = p.lob_vy + gravity * step
			p.x = p.x + p.lob_vx * step
			local y = from_y + p.lob_vy * step
			p.y = y - board:physics_y(p.x, 0)
			if p.travel then p.progress = p.progress + step / p.travel end
			if gold_bomb then goto continue end

			local contacts = lob_contacts(self, p, from_x, from_y, p.x, y, box, ux, uy)
			for i = 1, contacts and #contacts or 0 do
				local hit = contacts[i]
				if hit.umbrella then
					if not targetable(p.lob_umbrella) then goto next_contact end
					self:relay_lob(p)
					ground = board:row_bottom(p.row) - rules.ground_height / uy
					break
				end
				local zombie = hit.zombie
				if not lob_target(zombie) then goto next_contact end
				if not p.portal_melon then self:damage_lob_target(p, zombie) end
				if p.kind == "melon" then melon_impact(self, p, zombie) end
				if not p.lob_large_corn then return true end
				p.lob_hits = p.lob_hits or {}
				p.lob_hits[zombie.id] = true
				p.lob_hit_count = (p.lob_hit_count or 0) + 1
				if p.lob_hit_count == rules.corn_hits then return true end
				if p.lob_vy > 0 then
					p.lob_vy = -p.lob_vy * rules.corn_bounce_speed
					p.lob_vx = p.lob_vx * rules.corn_bounce_speed
				end
				::next_contact::
			end
			::continue::
		end
		return false
	end
end

local function hit_rolling_ball(self, p, x, y, to_x, to_y)
	if not self.rolling_balls[1] or p.air_only then
		return false
	end
	local cw, ch = self.board.cw, self.board.ch
	local dx, dy = (to_x - x) / cw, (to_y - y) / ch
	local length = math.max(dx * dx + dy * dy, 1e-12)
	local hit_index, nearest
	for index, ball in ipairs(self.rolling_balls) do
		if ball.life > 0 and (ball.row == p.row or p.kind == "star" or p.cattail_target) then
			local ox, oy = (ball.x - x) / cw, (ball.y - y) / ch - 0.45
			local t = math.max(0, math.min(1, (ox * dx + oy * dy) / length))
			if (ox - t * dx)^2 + (oy - t * dy)^2 <= 0.32^2 and (not nearest or t < nearest) then
				hit_index, nearest = index, t
			end
		end
	end
	if hit_index then
		local ball = self.rolling_balls[hit_index]
		ball.blocks = ball.blocks - 1
		emit(self, { type = "hit", kind = ball.kind == "ice" and "snow" or "firepea", x = ball.x, y = ball.y - ch * 0.45 })
		if ball.blocks == 0 then
			table.remove(self.rolling_balls, hit_index)
		end
		return true
	end
	return false
end

local function roof_height_exhausted(board, shot, travel)
	if not shot.roof_height or board:roof_land_height(shot.x) >= 0 then return false end
	shot.roof_height = shot.roof_height - travel * 1.35 / board.cw * Rules.roof_pea.rise_per_unit
	return shot.roof_height < -1e-9
end

function World:update_threepeater_projectile(shot, row, steps)
	local board, timing = self.board, Rules.threepeater
	local step = Rules.roof_pea.physics_step
	local dx = shot.flat_speed * step
	for _ = 1, steps do
		local x, y, display_y = shot.x, shot.contact_y, shot.y
		if roof_height_exhausted(board, shot, dx) then return true end
		local to_x, to_y = math.min(x + dx, shot.end_x or math.huge), y
		if shot.threepeater == "side" then
			local lane_y = board:physics_y(x, board:row_bottom(shot.row))
				- timing.side_height * board.ch / board:unity_row_height()
			to_y = y + (lane_y - y) * dx * 1.35 / board.cw
		end
		local target, ice, at = self:threepeater_contact(shot, to_x, to_y)
		shot.x = x + (to_x - x) * at
		shot.contact_y = y + (to_y - y) * at
		shot.y = shot.contact_y - board:physics_y(shot.x, 0)
		if hit_rolling_ball(self, shot, x, display_y, shot.x, shot.y)
			or self:pass_torchwood(shot, row, x, shot.x, 1) then return true end
		if target then
			if shot.kind == "firepea" then
				hit_firepea(self, shot, target)
			else
				damage_zombie(self, target, projectile_damage(shot, target), shot.kind, false, shot)
			end
			return true
		elseif ice then
			self:damage_plant_ice(ice, shot.dmg)
			emit(self, { type = "hit", kind = shot.hit_kind or shot.kind, x = shot.x, y = shot.y })
			return true
		end
		if shot.x > board.right + 80 or shot.x == shot.end_x then return true end
	end
	return false
end

function World:update_cannon_projectile(shot, steps)
	local board, spec = self.board, Rules.cannon_flight
	local target = shot.arc_target
	local unit = board.ch / board:unity_row_height()
	local step_distance = board.rows * unit * Rules.zombie_physics_step
	local target_y = board:physics_y(target.x, target.y - board.ch / 2)
	for _ = 1, steps do
		if shot.cannon_ascent_steps > 0 then
			shot.y = shot.y - spec.ascent_per_row * step_distance
			shot.cannon_ascent_steps = shot.cannon_ascent_steps - 1
		else
			local y = board:physics_y(shot.x, shot.y)
			shot.x = target.x
			-- 切换横坐标时保留物理高度，本步位移前先检查下降的炮尖。
			if y + spec.tip_offset * unit > target_y + 1e-9 then
				self:explode_cannon(shot, target)
				return true
			end
			shot.y = y + spec.descent_per_row * step_distance - board:physics_y(shot.x, 0)
		end
	end
	return false
end

function World:explode_cannon(shot, target)
	local board, spec = self.board, Rules.cannon_blast
	local x, y = target.x, target.y - board.ch / 2
	local world_y = board:physics_y(x, y)
	local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
	local rate = Rules.charred_hp_scale[self.level.difficulty]
	local limit = shot.dmg * (rate or 1)
	for index = 1, #self.zombies do
		local zombie = self.zombies[index]
		if hostile(zombie) and math.abs(zombie.row - target.row) <= spec.row_gap
			and circle_overlaps_box(x, world_y, ux, uy, spec.radius ^ 2, self:zombie_collision_box(zombie)) then
			-- 难度 4、5 的灰化门槛把一类护甲计入韧性。
			local hp = zombie.hp - (rate and zombie.armor2_hp or zombie.armor_hp)
			if World.paper_body_protected(zombie) or zombie.kind == "SuperGargantuar" then
				damage_zombie(self, zombie, shot.dmg, "bomb", true, nil, true)
			elseif hp <= limit then
				kill_zombie(self, zombie, "ash")
			else
				damage_zombie(self, zombie, shot.dmg, "ash", true, nil, true)
			end
		end
	end
	self:blast_plant_ice(Rules.plant_ice.blasts.cannon, x, y, target.row, shot.dmg)
	emit(self, { type = "explode", x = x, y = y })
end

function World:explode_jackbox_star(p, hit)
	local board = self.board
	local units_per_x, units_per_y = 1.35 / board.cw, board:unity_row_height() / board.ch
	local y = board:physics_y(p.x, p.y)
	local row = hit and hit.row or p.row
	emit(self, { type = "explode", x = p.x, y = p.y })
	for i = 1, #self.zombies do
		local zombie = self.zombies[i]
		if zombie.row == row and flat_target(self, zombie, zombie.squash_launch_vy ~= nil)
			and not zombie.big_jump_vy and not zombie.bungi_timer and zombie.kind ~= "ZombieBoss2"
			and (zombie == hit or circle_overlaps_box(p.x, y, units_per_x, units_per_y, 1.5 ^ 2,
				self:zombie_collision_box(zombie))) then
			damage_zombie(self, zombie, p.dmg, "bomb", false, nil, true)
		end
	end
end

local function advance_roof_pea(board, shot, direction)
	local travel = direction * shot.flat_speed * Rules.roof_pea.physics_step
	-- 原版在刚体前进前查坡面。落地时仍在当前物理步的起点。
	if roof_height_exhausted(board, shot, travel) then return shot.x, true end
	return shot.x + travel, false
end

function World:update_three_spike_projectile(shot, dt)
	local board = self.board
	local x, y = shot.x, shot.y
	local landed
	if shot.roof_height then
		shot.x, landed = advance_roof_pea(board, shot, 1)
		if shot.x == x then return landed end
		shot.y = y + board:slope_offset(x) - board:slope_offset(shot.x)
	else
		shot.x = x + shot.flat_speed * dt
	end
	if shot.threepeater_y then
		local progress = (shot.x - x) * 1.35 / board.cw
		shot.y = shot.y + (shot.threepeater_y - shot.y) * math.min(1, progress)
	end
	return self:three_spike_contact(shot, x, y) or landed or shot.x > board.right + 80
end

function World:rebound_flat_shot(p, plant)
	local spec = Rules.umbrella_rebound
	local board = self.board
	local pot = plant.on and plant.on.kind == "UmbrellaPot"
	p.dir, p.zombie_bullet, p.owner = 1, nil, nil
	p.contact_y = p.contact_y or board:physics_y(p.x, p.y)
	p.flat_speed = board.cw * Rules.flat_pea_speed_cells
	-- 反弹只改变弹道和阵营，沿途累计的屋顶高度由同一枚弹保留。
	if board.key == "Roof" and not p.roof_height then p.roof_height = Rules.roof_pea.height end
	if p.kind == "cherry" then
		p.super_cherry, p.dmg = true, spec.cherry_damage
	elseif p.kind == "zpea" then
		p.zombie_pea = p.zombie_pea or "PeaShooterZombie"
	end
	-- 西瓜伞先储存反弹弹伤，再应用花盆增幅。
	if plant.kind == "MelonUmbrella" then
		plant.umbrella_energy = (plant.umbrella_energy or 0) + p.dmg
	end
	if pot then p.dmg = p.dmg * 2 end
	umbrella_block(self, plant)
	if p.super_cherry then
		damage_plant(self, plant, spec.cherry_cost, "zombie_damage")
		if plant.hp <= 0 then self:remove_plant(plant, "zombie_damage") end
	end
end

function World:update_armored_ball(ball, dt)
	local board, spec = self.board, Rules.armored_giant
	ball.vy = ball.vy - spec.ball_gravity * dt
	ball.x = ball.x + spec.ball_vx * board.cw / 1.35 * dt
	local unit_y = board.ch / board:unity_row_height()
	ball.y = ball.y - ball.vy * unit_y * dt
	local ground = board:physics_y(ball.x, board:row_bottom(ball.row))
	if ball.vy >= 0 or ball.y <= ground - spec.ball_ground_height * unit_y then return false end
	local scatter = (self.rng(2001) - 1001) / 1000
	local roller = self:spawn_zombie("MachineNutZombie", ball.row)
	roller.x = ball.x + scatter * board.cw / 1.35
	return true
end

function World:set_portaled(target, duration, impact)
	if Rules.zombies[target.kind].leader then
		damage_zombie(self, target, Rules.portal_pea.leader_damage, "portal_damage", false, impact)
	else
		target.portal_left = math.max(target.portal_left or 0, duration)
		target.portal_elapsed = target.portal_elapsed or 0
		return true
	end
end

function World:hit_portal_pea(target, shot)
	if self:set_portaled(target, Rules.portal_pea.portal_duration, shot) then
		emit(self, { type = "hit", kind = shot.hit_kind or shot.kind, x = shot.x, y = shot.y })
	end
end

function World:update_projectiles(dt, first_plant_spawn)
	local plant_rows = row_buckets(self, "_plant_rows", self.plants)
	-- 固定物理步在战斗中连续推进，投掷物离手时沿用当前相位。
	local physics_phase = self.projectile_physics_time
	local elapsed = physics_phase + dt
	local step = Rules.zombie_physics_step
	local physics_steps = (elapsed + 1e-9) // step
	self.projectile_physics_time = math.max(0, elapsed - physics_steps * step)
	for i = #self.projectiles, 1, -1 do
		local p = self.projectiles[i]
		local roof_step = p.roof_height and not p.threepeater
		local steps_left = (roof_step or p.star_flight) and physics_steps or 1
		if steps_left == 0 or first_plant_spawn and (p.roof_height or p.star_flight) and p.id >= first_plant_spawn then
			goto skip_projectile
		end
		-- 屋顶弹每步检查落地与命中，折返后的下一步才能改变位移方向。
		::projectile_step::
		local dir = p.dir or 1

		if p.reflect_wait then
			if self:update_reflected_basketball(p, dt) then
				table.remove(self.projectiles, i)
			end
		elseif p.threepeater then
			if self:update_threepeater_projectile(p, plant_rows[p.row], physics_steps) then
				table.remove(self.projectiles, i)
			end
		elseif p.kind == "three_spike" then
			if self:update_three_spike_projectile(p, dt) then
				table.remove(self.projectiles, i)
			end
		elseif p.kind == "armored_ball" then
			if self:update_armored_ball(p, dt) then
				table.remove(self.projectiles, i)
			end
		elseif p.kind == "snowball" then
			if self:update_snowball(p, plant_rows[p.row], physics_steps) then
				table.remove(self.projectiles, i)
			end
		elseif Rules.basketball.boxes[p.kind] then
			if self:update_catapult_flight(p, plant_rows[p.row], dt, physics_phase) then
				table.remove(self.projectiles, i)
			end
		elseif p.lob_flight then
			if (not first_plant_spawn or p.id < first_plant_spawn) and self:update_lob_flight(p, physics_steps) then
				table.remove(self.projectiles, i)
			end
		elseif p.kind == "cannon" then
			if (not first_plant_spawn or p.id < first_plant_spawn) and self:update_cannon_projectile(p, physics_steps) then
				table.remove(self.projectiles, i)
			end
		elseif p.kind == "trident" then
			if self:update_trident(p, plant_rows[p.row], dt, physics_phase) then
				table.remove(self.projectiles, i)
			end
		elseif p.arc_target then
			local target = p.arc_target
			local progress = p.progress + dt / p.travel
			local t = progress >= 1 - 1e-9 and 1 or progress
			p.progress = t
			local board = self.board
			p.x = p.start_x + (target.x - p.start_x) * t
			local ty = target.y - board.ch * 0.45
			local lift = 4
			if p.kind == "melon" or p.kind == "cabbage" then
				lift = THROW_GRAVITY / 2 * p.travel^2
			end
			p.y = p.start_y + (ty - p.start_y) * t - board.ch * lift * t * (1 - t)
			if t == 1 then
				if p.kind == "melon" then
					melon_impact(self, p, self:hit_lob_landing(p, target))
				elseif p.kind == "cabbage" then
					self:hit_lob_landing(p, target)
				elseif hostile(target) and target.state ~= "thrown" and not target.flying then
					self:damage_lob_target(p, target)
				elseif p.coin_value and self.level.adventure then
					self:hit_lob_ground(p)
				end
				table.remove(self.projectiles, i)
			end
		-- 通用投掷弹在落点结算溅射。
		elseif p.arc then
			local tx = p.target_x or p.x
			local step = Rules.pea_speed * dt
			if tx > p.x then
				p.x = math.min(tx, p.x + step)
			else
				p.x = math.max(tx, p.x - step)
			end
			if p.x == tx then
				local radius = p.splash_radius or self.board.cw
				-- 记录落点结算前的数量，避免刚开出的盲盒产物被同一发击中。
				for index = 1, #self.zombies do
					local z = self.zombies[index]
					if hostile(z) and z.state ~= "thrown" and math.abs(z.x - p.x) <= radius
						and math.abs(z.y - self.board:row_bottom(p.row)) <= self.board.ch * 1.1
						and (not z.flying or p.air_target) then
						if p.freeze_value then
							add_freeze_value(self, z, p.freeze_value)
						end
						damage_zombie(self, z, projectile_damage(p, z), "lob", true)
						if z.state ~= "die" and p.slow then
							apply_cold(z, p.slow, true)
						end
					end
				end
				emit(self, { type = "explode", x = p.x, y = p.y })
				table.remove(self.projectiles, i)
			end
		elseif p.cattail_target then
			local target = p.cattail_target
			if not flat_target(self, target, true) then
				target = cattail_target(self)
			end
			if not target then
				table.remove(self.projectiles, i)
			else
				p.cattail_target = target
				local dx, dy = target.x - p.x, target.y - self.board.ch * 0.45 - p.y
				local distance = math.sqrt(dx * dx + dy * dy)
				local step = Rules.pea_speed * dt
				local scale = distance > step and step / distance or 1
				local to_x, to_y = p.x + dx * scale, p.y + dy * scale
				if hit_rolling_ball(self, p, p.x, p.y, to_x, to_y) then
					table.remove(self.projectiles, i)
				elseif distance <= step then
					p.x, p.y = to_x, to_y
					damage_zombie(self, target, p.dmg, p.kind, false, p)
					table.remove(self.projectiles, i)
				else
					p.x, p.y = to_x, to_y
				end
			end
		elseif p.kind == "star" or p.radial then
			local board = self.board
			local x, y, hit, ice
			if p.star_flight then
				local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
				local travel = Rules.star_flight.speed * step
				local dx = p.vx * travel * ux
				if roof_height_exhausted(board, p, dx) then
					if p.star_weapon == "jackbox" then self:explode_jackbox_star(p) end
					table.remove(self.projectiles, i)
					goto next_projectile
				end
				x = p.x + dx
				p.contact_y = p.contact_y + p.vy * travel * uy
				y = p.contact_y - board:physics_y(x, 0)
				hit, ice = self:star_flight_contact(p, x, p.contact_y, ux, uy)
			else
				local distance = Rules.pea_speed * dt
				local at, entry
				hit, at = star_target(self, p.x, p.y, p.vx, p.vy, distance)
				local travel = at or distance
				x, y = p.x + p.vx * travel, p.y + p.vy * travel
				ice, entry = self:plant_ice_contact(nil, p.x, board:physics_y(p.x, p.y),
					x, board:physics_y(x, y), 0, 0)
				if ice then x, y = p.x + entry * (x - p.x), p.y + entry * (y - p.y) end
			end
			local blocked = hit_rolling_ball(self, p, p.x, p.y, x, y)
			p.x, p.y = x, y
			if blocked then
				table.remove(self.projectiles, i)
			elseif ice then
				if p.star_weapon == "jackbox" then self:explode_jackbox_star(p) end
				self:damage_plant_ice(ice, p.dmg)
				table.remove(self.projectiles, i)
			elseif hit then
				if p.star_weapon == "jackbox" then
					self:explode_jackbox_star(p, hit)
				else
					-- 铁星把二类防具韧性加入伤害。磁性星和矿工星始终走普通防具顺序。
					local damage = p.iron_star and p.dmg + hit.armor2_hp or p.dmg
					local bypass = not p.iron_star and not p.magnetic and p.star_weapon ~= "pickaxe" and p.vx < 0
					damage_zombie(self, hit, damage, p.kind, bypass, p)
				end
				table.remove(self.projectiles, i)
			elseif p.x < self.board.left - 80 or p.x > self.board.right + 80
				or p.y < self.board.top - 80 or p.y > self.board.bottom + 80 then
				table.remove(self.projectiles, i)
			end
		elseif p.zombie_bullet or p.zombie_pea or p.super_cherry then
			local start_x = p.x
			local landed
			if p.roof_height then
				p.x, landed = advance_roof_pea(self.board, p, dir)
				if p.x == start_x then
					if landed then
						if p.super_cherry then self:explode_super_cherry(p) end
						table.remove(self.projectiles, i)
					end
					goto next_projectile
				end
				p.y = p.y + self.board:slope_offset(start_x) - self.board:slope_offset(p.x)
			else
				p.x = p.x + (p.flat_speed or Rules.pea_speed) * dir * dt
			end
			local left = math.min(p.flat_speed and start_x or p.x, p.x)
			local right = math.max(p.flat_speed and start_x or p.x, p.x)
			local cherry = p.kind == "cherry"
			local pea = p.zombie_pea and Rules.zombie_peas[p.zombie_pea]
			local snow = pea == Rules.zombie_snow_pea and pea
			local chrono = p.zombie_pea == "ProtalZombie"
			local box = pea or p.super_cherry and Rules.cherry_impact.box
			local bullet_y, offset_x, bullet_hw, bullet_hh
			if box then
				local board = self.board
				local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
				bullet_y = p.contact_y - (box.offset_y or 0) * uy
				offset_x = (box.offset_x or 0) * ux
				bullet_hw, bullet_hh = box.width * ux / 2, box.height * uy / 2
			end
			local hit, hit_edge
			if p.zombie_bullet then
				local row = plant_rows[p.row]
				for j = 1, row and row.n or 0 do
					local plant = row[j]
					-- 浮空伞只在抛投拦截时承受爆炸樱桃伤害，平射可继续飞行。
					if plant.hp > 0 and targetable(plant) and not Rules.plants[plant.kind].low_profile
						and plant.kind ~= "BloverUmbrella" then
						local x, half_width, aligned = plant.x, 26, true
						if box and (chrono or Rules.plant_shadow_boxes[plant.kind]) then
							local cx, cy, hw, hh = self:plant_collision_box(plant)
							x, half_width = cx - offset_x, hw + bullet_hw
							aligned = math.abs(bullet_y - cy) <= hh + bullet_hh
						end
						local contact = x * dir - half_width
						if aligned and left <= x + half_width and right >= x - half_width
							and (not hit or contact < hit_edge or contact == hit_edge and plant.id > hit.id) then
							hit, hit_edge = plant, contact
						end
					end
				end
			end
			if box then
				local target, edge
				local first_plant_edge = hit_edge or math.huge
				local ice
				if pea then
					local block, at = self:plant_ice_contact(p.row, start_x + offset_x, bullet_y,
						p.x + offset_x, bullet_y, bullet_hw, bullet_hh)
					if block then
						local contact = (start_x + at * (p.x - start_x)) * dir
						if contact < first_plant_edge then
							ice, first_plant_edge = block, contact
						end
					end
				end
				for _, z in ipairs(self.zombies) do
					if z.row == p.row and z.hp > 0 and flat_target(self, z, false, p.zombie_bullet)
						and not z.big_jump_vy and not z.bungi_timer then
						local x, y, zw, zh = self:zombie_collision_box(z)
						x = x - offset_x
						local contact = x * dir - zw - bullet_hw
						if contact < first_plant_edge and (not edge or contact < edge)
							and left <= x + zw + bullet_hw and right >= x - zw - bullet_hw
							and math.abs(bullet_y - y) <= zh + bullet_hh then
							target, edge = z, contact
						end
					end
				end
				if target then
					if not roof_step then p.x = dir * math.max(start_x * dir, edge) end
					if p.super_cherry then
						self:explode_super_cherry(p, nil, target.row)
						table.remove(self.projectiles, i)
						goto next_projectile
					end
					if pea.knockback then
						self:hit_iron_pea(target, p)
					elseif chrono then
						self:hit_portal_pea(target, p)
					elseif snow then
						add_freeze_value(self, target, snow.freeze_value)
						local damage = target.freeze_timer > 0 and p.dmg * snow.frozen_damage or p.dmg
						damage_zombie(self, target, damage, "zombie_damage", false, p)
					else
						damage_zombie(self, target, p.dmg, "zombie_damage", false, p)
					end
					table.remove(self.projectiles, i)
					goto next_projectile
				end
				if ice then
					self:damage_plant_ice(ice, p.dmg, p.zombie_bullet)
					emit(self, { type = "hit", kind = p.hit_kind or p.kind, x = first_plant_edge * dir, y = p.y })
					table.remove(self.projectiles, i)
					goto next_projectile
				end
			end
			if hit then
				local shell = self:plant_at(hit.col, hit.row)
				while shell and shell.layer ~= "Pumpkin" do shell = shell.on end
				if shell and shell.hp > 0 and targetable(shell) and not Rules.plants[shell.kind].low_profile then
					hit = shell
				end
				if Rules.umbrella_rebound.kinds[hit.kind] and World.umbrella_active(hit) then
					if not roof_step then p.x = dir * math.max(start_x * dir, hit_edge) end
					self:rebound_flat_shot(p, hit)
					goto next_projectile
				end
				if cherry then
					if not roof_step then p.x = dir * math.max(start_x * dir, hit_edge) end
					self:explode_super_cherry(p, hit)
					table.remove(self.projectiles, i)
					goto next_projectile
				end
				local damage = snow and hit.snow_frozen_left and p.dmg * snow.frozen_damage or p.dmg
				damage_plant(self, hit, damage, "zombie_damage")
				if snow and self.rng(snow.plant_freeze_roll) == 1 and hit.hp > 0 then
					self:apply_plant_attack_freeze(hit, snow.plant_freeze)
				end
				emit(self, { type = "hit", kind = p.hit_kind or p.kind, x = p.x, y = p.y })
				if hit.hp <= 0 then
					emit(self, { type = "plant_eaten", kind = hit.kind, x = hit.x, y = hit.y })
					-- 魅惑陷阱：被子弹打掉时也要翻转开火者
					if p.owner and hit.kind ~= "HypnoShroom" then
						local hd = Rules.plants[hit.kind]
						if hd and hd.effect == "charm" then
							charm_zombie(self, p.owner)
						end
					end
					self:remove_plant(hit, "zombie_damage")
				end
				table.remove(self.projectiles, i)
			elseif landed or p.x < self.board.left - 80 or p.x > self.board.right + 80 and dir > 0 then
				if landed and p.super_cherry then self:explode_super_cherry(p) end
				table.remove(self.projectiles, i)
			end
		else
			local start_x, start_y = p.x, p.y
			local step = (p.flat_speed or Rules.pea_speed) * dt
			local landed
			if p.roof_height then
				p.x, landed = advance_roof_pea(self.board, p, dir)
				step = math.abs(p.x - start_x)
				if step == 0 and not landed then goto next_projectile end
			else
				p.x = p.x + step * dir
			end
			if p.end_x then
				p.x = math.min(p.x, p.end_x)
			end
			if self.level.roof_rules or p.roof_height then
				-- 斜坡移动的是地面投影，平射弹在屏幕上保持出膛时的高度。
				p.y = p.y + self.board:slope_offset(start_x) - self.board:slope_offset(p.x)
			end
			local in_lane = not landed or p.x ~= start_x
			if p.threepeater_y then
				local unit = self.board.cw / 1.35
				p.y = p.y + (p.threepeater_y - p.y) * math.min(1, step / unit)
				in_lane = in_lane and math.abs(p.threepeater_y - p.y) <= self.board.ch / 2
			end
			-- 扫过本步行程，避免快速子弹跳过较窄的碰撞区间。
			local left = math.min(p.flat_speed and start_x or p.x, p.x)
			local right = math.max(p.flat_speed and start_x or p.x, p.x)
			local box = p.contact_y and Rules.flat_pea_boxes[p.iron_pea and "iron_pea" or p.kind]
			local offset_x = box and (box[4] or 0) * self.board.cw / 1.35 or 0
			local half_w, half_h, center_y
			if box then
				local uy = self.board.ch / self.board:unity_row_height()
				half_w, half_h = box[1] * self.board.cw / 2.7, box[2] * uy / 2
				center_y = p.contact_y - box[3] * uy
			end
			local hit, hit_x
			for _, z in ipairs(self.zombies) do
				if in_lane and z.row == p.row and (not p.air_only or z.flying)
					and flat_target(self, z, p.air_target) and not (p.hits and p.hits[z.id])
					and (box or not p.end_x or z.x <= p.end_x) then
					local low, high = z.x - 14, z.x + 34
					local overlaps_y = true
					if box then
						local cx, cy, zw, zh = self:zombie_collision_box(z)
						low, high = cx - offset_x - zw - half_w, cx - offset_x + zw + half_w
						overlaps_y = math.abs(center_y - cy) <= zh + half_h
					end
					if overlaps_y and right >= low and left <= high then
						local contact = dir > 0 and low or high
						if not hit_x or (contact - hit_x) * dir < 0 then
							hit, hit_x = z, contact
						end
					end
				end
			end
			local end_x = p.x
			if hit then
				end_x = math.max(math.min(start_x, p.x), math.min(math.max(start_x, p.x), hit_x))
			end
			local ice
			if in_lane and not p.air_only then
				local y = center_y or self.board:physics_y(p.x, p.y)
				local entry
				ice, entry = self:plant_ice_contact(p.row, start_x + offset_x, y, end_x + offset_x, y, half_w or 0, half_h or 0)
				if ice then end_x = start_x + entry * (end_x - start_x) end
			end
			if in_lane and hit_rolling_ball(self, p, start_x, start_y, end_x, p.y) then
				table.remove(self.projectiles, i)
				goto next_projectile
			end
			if in_lane and self:pass_torchwood(p, plant_rows[p.row], start_x, end_x, dir) then
				table.remove(self.projectiles, i)
				goto next_projectile
			end
			if ice then
				self:damage_plant_ice(ice, p.dmg)
				emit(self, { type = "hit", kind = p.hit_kind or p.kind, x = end_x, y = p.y })
				table.remove(self.projectiles, i)
				goto next_projectile
			end
			if hit then
				p.hits = p.hits or {}
				p.hits[hit.id] = true
				if p.sun_on_hit then
					self:spawn_projectile_sun(p, hit)
					p.sun_on_hit = nil
				end
				if p.kind == "firepea" then
					hit_firepea(self, p, hit)
				elseif p.iron_pea then
					self:hit_iron_pea(hit, p)
				elseif p.kind == "portal_pea" then
					p.x = end_x
					self:hit_portal_pea(hit, p)
				elseif p.kind == "lotus_spruce" then
					self:hit_lotus_spruce(p, end_x)
				elseif p.kind == "kelp" then
					self:hit_kelp(p, hit)
				elseif p.splash then
					local radius = p.splash_radius or self.board.cw * 0.6
					for index = 1, #self.zombies do
						local z = self.zombies[index]
						if hostile(z) and math.abs(z.x - hit.x) <= radius
							and math.abs(z.y - hit.y) <= self.board.ch * 0.75 then
							if p.charm and z.hp <= World.zombie_damage_after_armor(z, p.dmg)
								and z.kind ~= "SuperGargantuar" then
								z.hp = 1
								charm_zombie(self, z)
							else
								if p.freeze_value then
									add_freeze_value(self, z, p.freeze_value)
								end
								damage_zombie(self, z, projectile_damage(p, z), p.kind, p.homing or dir < 0)
							end
							if z.state ~= "die" and p.slow then
								apply_cold(z, p.slow, true)
							end
						end
					end
				else
					if p.charm and hit.hp <= World.zombie_damage_after_armor(hit, p.dmg)
						and hit.kind ~= "SuperGargantuar" then
						hit.hp = 1
						charm_zombie(self, hit)
						emit(self, { type = "hit", kind = p.hit_kind or p.kind, x = p.x, y = p.y })
					else
						-- 先加冻结值，触发冻结的这发冰豆也按四倍结算。
						if p.freeze_value then
							add_freeze_value(self, hit, p.freeze_value)
						end
						damage_zombie(self, hit, projectile_damage(p, hit), p.kind, p.homing or dir < 0, p)
					end
					if hit.state ~= "die" and p.slow then
						apply_cold(hit, p.slow, true)
					end
				end
				if not p.pierce or p.pierce_left == 0 then
					table.remove(self.projectiles, i)
				elseif p.pierce_left then
					p.pierce_left = p.pierce_left - 1
				end
			elseif p.rebound and dir < 0
				and p.x < self.board:col_center(1) - Rules.pea_rebound_left_cells * self.board.cw then
				p.dir = 1
			elseif landed or (p.end_x and p.x >= p.end_x) or p.x > self.board.right + 80
				or (not p.rebound and p.x < self.board.left - 80) then
				if landed and p.kind == "lotus_spruce" then self:hit_lotus_spruce(p, p.x) end
				if p.sun_on_hit then
					self:spawn_projectile_sun(p)
				end
				table.remove(self.projectiles, i)
			end
		end
		::next_projectile::
		steps_left = steps_left - 1
		if steps_left > 0 and self.projectiles[i] == p then goto projectile_step end
		::skip_projectile::
	end
end

function World.scholar_bites(zombie, dt)
	local timing = Rules.scholar
	local rate = zombie.scholar_angry and timing.angry_rate or timing.reading_rate
	local left = (zombie.scholar_bite_left or timing.bite_event / rate) - dt
	if left > 1e-9 then
		zombie.scholar_bite_left = left
		return 0
	end
	zombie.scholar_bite_left = left + timing.bite_clip / rate
	return 1
end

-- 返回本道是否已吃空。每只僵尸分别累计啃咬时间，冻结时由调用方暂停更新。
function World:attack_brain(z, damage, dt)
	local row = z.row
	if self.brain_rows[row] then
		return true
	end
	z.state = "attack"
	if z.kind == "SnorkleZombie" and snorkel_in_water(self, z) then
		local bites = update_snorkel(self, z, true, dt)
		if bites == 0 then
			return false
		end
		damage = damage * bites
	elseif z.kind == "ElitePaperZombie" then
		if World.scholar_bites(z, dt) == 0 then
			return false
		end
	elseif z.bite_speed or z.gatling_speed then
		local bites = self:animated_bites(z, Rules.zombie_bite_clips[z.kind], dt)
		if bites == 0 then return false end
		damage = damage * bites
	else
		if not z.brain_bite_timer then
			z.brain_bite_timer = BRAIN_BITE_INTERVAL
			return false
		end
		z.brain_bite_timer = z.brain_bite_timer - dt
		if z.brain_bite_timer > 1e-9 then
			return false
		end
		z.brain_bite_timer = z.brain_bite_timer + BRAIN_BITE_INTERVAL
	end
	local hp = math.max(0, self.brain_hp[row] - damage)
	self.brain_hp[row] = hp
	if hp > 0 then
		return false
	end
	self.brain_rows[row] = true
	self.brains = self.brains + 1
	emit(self, { type = "brain", row = row, kind = z.kind })
	return true
end

local function find_duel_target(zombie, rows)
	local row = rows and rows[zombie.row]
	if not row then
		return nil
	end
	local facing = (zombie.charmed or zombie.moving_right) and 1 or -1
	local best, distance = nil, Rules.zombie_attack_range + 10
	for i = 1, row.n do
		local other = row[i]
		if other.charmed ~= zombie.charmed and other.state ~= "die" and not other.kirov_crash_at
			and not other.whale_jump then
			local gap = (other.x - zombie.x) * facing
			if gap >= -20 and math.abs(gap) <= distance then
				best, distance = other, math.abs(gap)
			end
		end
	end
	return best
end

local function kirov_ground_target(zombie)
	return hostile(zombie) and not zombie.flying and not zombie.underground and not zombie.bungi_timer
		and not zombie.big_jump_left and zombie.kind ~= "ZombieBoss2"
end

do
	local function kirov_has_target(self, zombie, row, x, y, hw, hh)
		for i = 1, row and row.n or 0 do
			local target = row[i]
			local hit
			if zombie.charmed then
				hit = kirov_ground_target(target) and boxes_overlap(x, y, hw, hh, self:zombie_collision_box(target))
			else
				hit = targetable(target, true) and not Rules.plants[target.kind].pickaxe_star
					and boxes_overlap(x, y, hw, hh, self:plant_collision_box(target))
			end
			if hit then return true end
		end
		return false
	end

	function World:try_kirov_drop(zombie, row, dt)
		local board, rules = self.board, Rules.kirov
		if zombie.kirov_reload_left then
			local left = zombie.kirov_reload_left - dt
			if left > 1e-9 then
				zombie.kirov_reload_left = left
				return
			end
			zombie.kirov_reload_left = nil
			-- 装弹动画结束后回到空状态，投弹触发留到这个状态的退出点。
			zombie.kirov_idle_until = self.time + rules.idle
		end
		local ux, uy = board.cw / rules.cell_width, board.ch / board:unity_row_height()
		local x = zombie.x
		local y = board:physics_y(x, board:zombie_shadow_y(zombie))
		if not zombie.kirov_throw_queued then
			local hw, hh = rules.trigger_half_width * ux, rules.trigger_half_width * uy
			if not kirov_has_target(self, zombie, row, x, y, hw, hh) then return end
			zombie.kirov_throw_queued = true
		end
		if self.time + 1e-9 < (zombie.kirov_idle_until or 0) then return end
		zombie.kirov_idle_until, zombie.kirov_throw_queued = nil, nil
		zombie.kirov_reload_left = rules.reload
		local bombs = self.kirov_bombs
		local facing = zombie.charmed and -1 or 1
		bombs[#bombs + 1] = {
			x = x + rules.bomb_offset_x * ux * facing, y = y - rules.bomb_height * uy,
			row = zombie.row, time = 0, charmed = zombie.charmed,
		}
	end
end

function World:update_kirov_bombs(dt)
	local board, rules = self.board, Rules.kirov
	local uy = board.ch / board:unity_row_height()
	local hw, hh = rules.bomb_half_width * board.cw / rules.cell_width, rules.bomb_half_width * uy
	local bombs = self.kirov_bombs
	local index = 1
	while index <= #bombs do
		local bomb = bombs[index]
		bomb.time = bomb.time + dt
		bomb.y = bomb.y + rules.fall_acceleration * bomb.time * dt * uy
		if bomb.time <= rules.fall + 1e-9 then
			index = index + 1
			goto continue
		end
		table.remove(bombs, index)
		emit(self, { type = "explode", x = bomb.x, y = board:row_bottom(bomb.row) })
		if bomb.charmed then
			for i = 1, #self.zombies do
				local zombie = self.zombies[i]
				if zombie.row == bomb.row and kirov_ground_target(zombie)
					and boxes_overlap(bomb.x, bomb.y, hw, hh, self:zombie_collision_box(zombie)) then
					damage_zombie(self, zombie, rules.bomb_damage, "kirov", true)
				end
			end
		else
			-- 先锁定爆炸范围内的暴露层。外壳这一击被炸掉时，内株不会再受同一枚炸弹伤害。
			local hits = {}
			for _, plant in ipairs(self.plants) do
				if plant.row == bomb.row and targetable(plant, true) and not Rules.plants[plant.kind].air
					and boxes_overlap(bomb.x, bomb.y, hw, hh, self:plant_collision_box(plant)) then
					local shell = self:plant_at(plant.col, plant.row)
					while shell and shell.layer ~= "Pumpkin" do shell = shell.on end
					if not shell or shell == plant and shell.kind ~= "JackboxPumpkin" then
						hits[#hits + 1] = plant
					end
				end
			end
			for _, plant in ipairs(hits) do
				if not plant._removed then
					damage_plant(self, plant, rules.bomb_damage, "zombie_damage")
					if plant.hp <= 0 then
						self:remove_plant(plant, "zombie_damage")
					end
				end
			end
		end
		::continue::
	end
end

function World:update_kirov_crash(zombie)
	if self.time + 1e-9 < zombie.kirov_crash_at then
		return
	end
	local board, rules = self.board, Rules.kirov
	local ux, uy = rules.cell_width / board.cw, board:unity_row_height() / board.ch
	local y = board:physics_y(zombie.x, board:zombie_shadow_y(zombie))
	emit(self, { type = "explode", x = zombie.x, y = zombie.y })
	for i = 1, #self.zombies do
		local target = self.zombies[i]
		if kirov_ground_target(target) and target.state ~= "thrown" and not submerged(self, target)
			and math.abs(target.row - zombie.row) <= 1
			and circle_overlaps_box(zombie.x, y, ux, uy, rules.crash_radius ^ 2, self:zombie_collision_box(target)) then
			damage_zombie(self, target, rules.crash_damage, "crash", true)
		end
	end
	zombie.kirov_crash_at = nil
	kill_zombie(self, zombie, "crash")
end

function World:try_whale_jump(zombie, row)
	if not row then
		return false
	end
	local board = self.board
	local rules = Rules.whale
	-- 用植物在棋盘上的中心及通用接触半宽近似原版的植物碰撞体。
	local center = zombie.x - rules.trigger_offset * board.cw / 1.35
	local half_width = (rules.trigger_half_width + rules.plant_half_width) * board.cw / 1.35
	for i = 1, row.n do
		local plant = row[i]
		local def = Rules.plants[plant.kind]
		if targetable(plant, true) and not def.air and def.effect ~= "pull"
			and math.abs(plant.x - center) <= half_width then
			zombie.state = "walk"
			zombie.whale_jump, zombie.whale_jump_x = 0, zombie.x
			emit(self, { type = "vault", kind = zombie.kind, row = zombie.row, x = zombie.x })
			return true
		end
	end
	return false
end

function World:update_whale_jump(zombie, dt)
	local rules = Rules.whale
	-- 跳跃状态不读取普通移动速度和冷控制倍率。
	local before = zombie.whale_jump
	local age = math.min(rules.turn, before + dt)
	zombie.whale_jump = age
	local distance = 1
	for i = 2, #rules.travel do
		local point = rules.travel[i]
		if age < point[1] then
			local prev = rules.travel[i - 1]
			local progress = (age - prev[1]) / (point[1] - prev[1])
			distance = prev[2] + (point[2] - prev[2]) * progress
			break
		end
	end
	local board = self.board
	zombie.x = math.max(board.left + 8, zombie.whale_jump_x - rules.travel_cells * board.cw * distance)
	if before + 1e-9 < rules.splash and age + 1e-9 >= rules.splash then
		emit(self, { type = "splash", kind = zombie.kind, row = zombie.row, x = zombie.x, y = zombie.y })
	end
	if age + 1e-9 >= rules.turn then
		zombie.whale_jump, zombie.whale_jump_x = nil, nil
		zombie.vaulted, zombie.moving_right, zombie.flip = true, true, true
	end
end

local ROLLING_TURN_TIME = 0.5

local function adjacent_lane(self, row, col, toward_center)
	local board = self.board
	local wet = board:is_water(row, col)
	local before = row > 1 and board:is_water(row - 1, col) == wet
	local after = row < board.rows and board:is_water(row + 1, col) == wet
	if before and after then
		local middle = (board.rows + 1) / 2
		if toward_center and row ~= middle then
			return row + (row < middle and 1 or -1)
		end
		return row + (self.rng(2) == 1 and -1 or 1)
	elseif before then
		return row - 1
	elseif after then
		return row + 1
	end
end

local function bungi_target(self, col, row)
	local candidates, flowers, flower_index = {}, 0, nil
	for _, plant in ipairs(self.plants) do
		local def = Rules.plants[plant.kind]
		if (not col or plant.col == col and plant.row == row) and plant.hp > 0 and targetable(plant)
			and not def.air and not def.giant and not def.double_box and not plant.span_cells then
			candidates[#candidates + 1] = plant
			if not col and (plant.kind == "SunFlower" or plant.kind == "TwinFlower") then
				flowers, flower_index = flowers + 1, #candidates
			end
		end
	end
	if flowers == 1 then
		table.remove(candidates, flower_index)
	end
	if #candidates > 0 then
		return candidates[self.rng(#candidates)]
	end
end

-- 下降到离地 2 单位开始查伞，在 0.5 单位处进入抓取动画。
local BUNGI_BLOCK_START = Rules.bungi_grab_time + (2 - 0.5) / Rules.bungi_drop_speed

local function update_bungi(self, zombie, dt)
	if not zombie.bungi_col then
		if self.iz then
			zombie.bungi_col = self.board:cell_at(zombie.x, zombie.y - 1)
		else
			local plant = bungi_target(self)
			if plant then
				zombie.x, zombie.y, zombie.row = plant.x, plant.y, plant.row
				zombie.bungi_col = plant.col
			end
		end
		if not zombie.bungi_col then
			return true
		end
	end
	local before = zombie.bungi_timer
	zombie.bungi_timer = before - dt
	if before > Rules.bungi_grab_time + 1e-9 and zombie.bungi_timer <= BUNGI_BLOCK_START + 1e-9 then
		local umbrella = umbrella_for(self, zombie.bungi_col, zombie.row)
		if umbrella then
			umbrella_block(self, umbrella)
			emit(self, { type = "bungi_exit", x = zombie.x, y = self.board:zombie_shadow_y(zombie), blocked_at = zombie.bungi_timer })
			return true
		end
	end
	if zombie.bungi_timer <= 1e-9 then
		-- AnimCatch 重新读取标靶格，期间的换位和补种会改变可以被带走的植物。
		local plant = not zombie.charmed and bungi_target(self, zombie.bungi_col, zombie.row)
		emit(self, { type = "bungi_exit", x = zombie.x, y = self.board:zombie_shadow_y(zombie), carried = plant and plant.kind })
		if plant then
			emit(self, { type = "plant_eaten", kind = plant.kind, x = plant.x, y = plant.y })
			self:remove_plant(plant, "steal")
		end
		return true
	end
end

local function launch_catapult(self, zombie, target, cherry)
	local board, rules = self.board, Rules.basketball
	local uy = board:unity_row_height() / board.ch
	local x = zombie.x + rules.muzzle_x * board.cw / 1.35
	local muzzle_y = board:physics_y(zombie.x, board:zombie_shadow_y(zombie)) - rules.muzzle_y / uy
	local aim_y = board:physics_y(target.x, target.y) - rules.aim_height / uy
	self.projectiles[#self.projectiles + 1] = {
		id = self.next_id, kind = cherry and "cherry_basketball" or "basketball", row = zombie.row,
		dmg = 60, super_cherry = cherry or nil,
		x = x, y = muzzle_y - rules.spawn_lift / uy - board:physics_y(x, 0),
		vx = (target.x - x) / rules.flight,
		vy = ((aim_y - muzzle_y) / rules.flight) - rules.gravity * rules.flight / (2 * uy),
		arc_target = { id = target.id, col = target.col, row = target.row, x = target.x, y = target.y },
	}
	self.next_id = self.next_id + 1
end

local function catapult_fire(self, zombie, row, dt)
	local timing = Rules.catapult
	local limit = self.board:col_center(self.board.cols) + self.board.cw * timing.start_offset
	local candidate
	if row and zombie.basketballs > 0 and zombie.x < limit then
		for i = 1, row.n do
			local plant = row[i]
			local def = Rules.plants[plant.kind]
			if targetable(plant) and plant.hp > 0 and plant.x <= zombie.x
				and not def.air and not def.caltrop and not def.pickaxe_star
				and (not candidate or plant.x < candidate.x) then
				candidate = plant
			end
		end
	end
	local target = zombie.catapult_target
	-- 只在空锁定时换目标，植物移动后仍按出手这一刻的位置起算弹道。
	zombie.catapult_target = candidate and (target and not target._removed and target or candidate) or nil
	local cherry = zombie.kind == "CherryCatapultZombie" and zombie.basketballs <= 20
	local shot_clip = cherry and "shoot2" or "shoot"
	local clip = zombie.catapult_clip
	if not clip then
		if not candidate then return false end
		clip = shot_clip
		zombie.catapult_walk_tail = cherry or nil
	end
	local before = zombie.catapult_time or 0
	local age = before + dt
	local walk_time = 0
	if clip == "rest" then
		local exit = cherry and timing.cherry_blend or timing.rest_exit
		if age >= exit - 1e-9 then
			-- 普通投篮过渡到装填后，红车由装填转入步态，再进入爆破投掷。
			clip, age = cherry and "walk1" or candidate and shot_clip or nil, math.max(0, age - exit)
			if clip == "walk1" then walk_time = math.min(age, timing.cherry_blend) end
		end
	elseif clip == "walk1" then
		walk_time = math.min(age, timing.cherry_blend) - before
		if age >= timing.cherry_blend - 1e-9 then
			clip, age = candidate and "shoot2" or nil, math.max(0, age - timing.cherry_blend)
			zombie.catapult_walk_tail = candidate and true or nil
			if clip then walk_time = walk_time + math.min(age, timing.cherry_blend) end
		end
	else
		if zombie.catapult_walk_tail then
			-- 步态到投掷的混合期仍有位移，持续投掷的后续循环停在原地。
			walk_time = math.min(age, timing.cherry_blend) - before
			zombie.catapult_walk_tail = age < timing.cherry_blend - 1e-9 or nil
		end
		target = zombie.catapult_target
		if target and before < timing.release - 1e-9 and age >= timing.release - 1e-9 then
			zombie.basketballs = zombie.basketballs - 1
			zombie.catapult_target = nil
			launch_catapult(self, zombie, target, cherry)
		end
		local exit = clip == "shoot2" and candidate and timing.cherry_loop or timing.shoot_exit
		if age >= exit - 1e-9 then
			-- 普通投篮后装填。爆破片段在持续锁定时循环。
			if clip == "shoot2" then
				clip = candidate and "shoot2" or nil
			else
				clip = zombie.basketballs > 0 and "rest" or nil
			end
			age = math.max(0, age - exit)
		end
	end
	zombie.catapult_clip, zombie.catapult_time = clip, clip and age
	zombie.x = zombie.x - walk_time * timing.cherry_step_speed * self.board.cw
	if clip == "walk1" or walk_time > 0 and clip == nil then
		zombie.state = "walk"
		return true
	end
	if candidate or walk_time > 0 or cherry and zombie.basketballs == 20 and (clip == "shoot" or clip == "rest") then
		zombie.state = "shoot"
		return true
	end
	return false
end

local function place_ladder(self, zombie, plant)
	local key = plant.col * 100 + plant.row
	self.ladders[key] = plant
	zombie.hp = zombie.hp - zombie.armor2_hp
	zombie.armor_hp = zombie.armor_hp - zombie.armor2_hp
	zombie.armor2_hp, zombie.metal = 0, false
	emit(self, { type = "ladder", x = plant.x, y = plant.y })
end

local function roll_collision(self, zombie, target)
	if zombie.roll_ready_at and self.time + 1e-9 < zombie.roll_ready_at then
		return
	end
	local plant = target
	while plant do
		if Rules.plants[plant.kind].umbrella and not Rules.plants[plant.kind].air then
			umbrella_block(self, plant)
			zombie.roll_stopped = true
			return
		end
		plant = plant.on
	end
	local solid = target.hp >= 1000
	local uncrushable = Rules.plants[target.kind].uncrushable
	if solid or uncrushable then
		damage_plant(self, target, solid and 1000 or 500, "zombie_damage")
	end
	if target.hp <= 0 or not solid and not uncrushable then
		if solid or uncrushable then
			self:remove_plant(target, "zombie_damage")
		else
			remove_crushed_plant(self, target)
		end
	end
	zombie.roll_ready_at = self.time + 1
	if solid then
		local base_speed = Rules.zombies[zombie.kind].speedCells
		zombie.roll_factor = math.max(0.2 * ROLLING_SPEED_SCALE / base_speed, (zombie.roll_factor or 1) * 0.6)
	end
	local row = adjacent_lane(self, target.row, target.col)
	if row then
		zombie.reroute_row, zombie.reroute_left = row, ROLLING_TURN_TIME
	end
end

do
	local timing = Rules.pole_vault
	local partner_offsets = { { 1, 0 }, { -1, 0 }, { 0, -1 }, { 0, 1 } }

	local function obstacle(self, zombie, plants, center, half_width, tall_only)
		if not plants then return end
		local box_min, box_max = center - half_width, center + half_width
		local board = self.board
		local scale = board.cw / 1.35
		local unit_y = board.ch / board:unity_row_height()
		local center_y = board:physics_y(zombie.x, board:zombie_shadow_y(zombie))
			- (tall_only and 0 or timing.start_height) * unit_y
		local half_height = timing.half_height * unit_y
		local nearest, distance
		for i = 1, plants.n do
			local plant = plants[i]
			local def = Rules.plants[plant.kind]
			local gap = (plant.x - zombie.x) * (zombie.moving_right and 1 or -1)
			local in_front = tall_only or gap > 0
			local eligible = tall_only and def.blocks_vault
				or not tall_only and not def.air and not def.caltrop
			if in_front and eligible and plant.hp > 0 and targetable(plant, true)
				and not self.ladders[plant.col * 100 + plant.row] then
				local bounds = timing.plant_bounds[plant.kind]
				local x, y, hw, hh = self:plant_collision_box(plant)
				local hit
				if bounds and bounds.second then
					-- OverlapBoxAll 分别查询每个碰撞框，两个框外缘围成的空角不算接触。
					hit = boxes_overlap(center, center_y, half_width, half_height, x, y, hw, hh)
						or boxes_overlap(center, center_y, half_width, half_height,
							self:plant_collision_box(plant, nil, bounds.second))
				else
					local left = bounds and plant.x + bounds[1] * scale or x - hw
					local right = bounds and plant.x + bounds[2] * scale or x + hw
					hit = right >= box_min and left <= box_max and math.abs(y - center_y) <= half_height + hh
				end
				if hit and (not distance or math.abs(gap) < distance) then
					nearest, distance = plant, math.abs(gap)
				end
			end
		end
		return nearest
	end

	function World:try_pole_jump(zombie, plants)
		if zombie.vault_blocked or zombie.vaulted or zombie.charmed or zombie.garlic_shift then return false end
		local scale = self.board.cw / 1.35
		local direction = zombie.moving_right and 1 or -1
		local center = zombie.x + direction * timing.start_offset * scale
		if not obstacle(self, zombie, plants, center, timing.start_half_width * scale, false) then return false end
		zombie.state, zombie.pole_jump_time = "vault", 0
		emit(self, { type = "vault", kind = zombie.kind, row = zombie.row, x = zombie.x })
		return true
	end

	local function root_x(profile, age)
		if profile.root then return World.sample_hermite(profile.root, age) end
		return (timing.root_cubic * age + timing.root_quadratic) * age * age
	end

	local function portal_jump(self, zombie)
		local board, portal = self.board, timing.portal
		local rng = self.zombie_shoot_rng
		self:knockback_zombie(zombie, portal.x_offsets[rng(#portal.x_offsets)])
		if rng(3) == 1 then return end
		local row = zombie.row
		local col = math.floor((zombie.x - board.left) / board.cw) + 1
		local water = board:is_water(row, col)
		local upper = row > 1 and board:is_water(row - 1, col) == water
		local lower = row < board.rows and board:is_water(row + 1, col) == water
		if upper and lower then
			row = row + (rng(2) == 1 and -1 or 1)
		elseif upper or lower then
			row = row + (upper and -1 or 1)
		else
			return
		end
		zombie.row, zombie.y = row, board:row_bottom(row)
		if board.key == "Roof" then zombie.roof_shadow_y = roof_shadow_target(board, zombie) end
	end

	local function summon_partners(self, zombie, kind)
		local board = self.board
		for _, offset in ipairs(partner_offsets) do
			local x = zombie.x + offset[1] * timing.partner_offset * board.cw / 1.35
			local row = zombie.row + offset[2]
			local col = board:cell_at(x, board:row_bottom(row) - 1)
			if col and not board:is_water(row, col) then
				local child = self:spawn_zombie(kind, row)
				child.x, child.summoned, child.charmed = x, true, zombie.charmed
				emit(self, { type = "summon", kind = zombie.kind, row = row, x = x })
			end
		end
	end

	local function coach_push_speed(self, zombie)
		if zombie.charmed then return nil end
		local push = 0
		for _, coach in ipairs(self.zombies) do
			if coach.kind == "CoachPaper" and coach.row == zombie.row and not coach.charmed
				and coach.state ~= "die" then
				local speed = zombie_rage(coach, Rules.zombies[coach.kind]) > 1
					and timing.coach_push.angry or timing.coach_push.normal
				-- 多名教练只保留各自提供的最大值，不叠加。
				if speed > push then push = speed end
			end
		end
		return push > 0 and push or nil
	end

	function World:update_pole_jump(zombie, plant_rows, def, dt)
		local profile = zombie.kind == "PolFootballZombie" and timing.football or timing
		-- 教练的推力沿用原版：逻辑帧写入，下一次 0.02 秒物理步消费并清零。
		zombie.coach_push_speed = coach_push_speed(self, zombie)
		local before = zombie.pole_jump_time
		local age = math.min(profile.end_at, before + dt * timing.rate)
		local scale = self.board.cw / 1.35
		local direction = (zombie.moving_right or zombie.charmed) and -1 or 1
		local root_scale = scale * profile.root_scale * direction
		local portal = timing.portal
		if zombie.kind == "PortalPolevaulter" and before < portal.at and age >= portal.at - 1e-9 then
			age = math.max(age, portal.at)
			zombie.x = zombie.x + (root_x(profile, portal.at) - root_x(profile, before)) * root_scale
			before = portal.at
			portal_jump(self, zombie)
		end
		if before < timing.check_at and age >= timing.check_at - 1e-9 then
			age = math.max(age, timing.check_at)
			zombie.x = zombie.x + (root_x(profile, timing.check_at) - root_x(profile, before)) * root_scale
			before = timing.check_at
		local blocker = obstacle(self, zombie, plant_rows[zombie.row], zombie.x, timing.block_half_width * scale, true)
		if blocker then
			zombie.x = blocker.x + direction * timing.block_offset * scale
			zombie.vault_blocked, zombie.pole_jump_time, zombie.state = true, nil, "walk"
			-- JumpFail 同样转入失杆慢走：落点处发出掉杆表现事件。
			emit(self, { type = "pole_drop", x = zombie.x, row = zombie.row })
			return
		end
	end
	zombie.x = zombie.x + (root_x(profile, age) - root_x(profile, before)) * root_scale
	if age < profile.end_at - 1e-9 then
		zombie.pole_jump_time = age
		return
	end
	zombie.vaulted, zombie.pole_jump_time, zombie.state = true, nil, "walk"
	-- JumpOver 落地：杆掉在草坪上，约 0.1 秒后消失（MuMu 实测）。
	emit(self, { type = "pole_drop", x = zombie.x, row = zombie.row })
	if def.vault_minion then summon_partners(self, zombie, def.vault_minion) end
	end
end

do
	local timing = Rules.pogo
	local function pogo_obstacle(self, zombie, row, high_only)
		local unit = self.board.cw / 1.35
		local candidate
		for i = 1, row and row.n or 0 do
			local plant = row[i]
			local def = Rules.plants[plant.kind]
			local gap = zombie.x - plant.x
			local bounds = Rules.pole_vault.plant_bounds[plant.kind]
			local right = bounds and bounds[2] or 0.5
			if gap > 0 and gap <= (timing.half_width + right) * unit and plant.hp > 0 and targetable(plant, true)
				and not def.air and not def.caltrop and (not high_only or def.blocks_vault)
				and (not candidate or higher(plant, candidate)) then
				candidate = plant
			end
		end
		return candidate
	end

	function World:update_pogo_jump(zombie, row, dt)
		local wait = zombie.pogo_wait or 0
		if zombie.charmed then
			zombie.pogo_paused = nil
			wait = 0
		elseif wait == 0 and pogo_obstacle(self, zombie, row, false) then
			zombie.pogo_paused, wait = true, 2
		end
		local previous = zombie.pogo_clip_time
		-- 小跳使用独立的 jumpSpeed。寒冷影响横移和落地后的走路及啃咬。
		local phase = previous + dt * zombie.pogo_speed
		if phase >= timing.cycle - 1e-9 then
			phase = math.max(0, phase - timing.cycle)
			previous = 0
			if zombie.pogo_paused then
				if zombie.pogo_started then
					zombie.pogo_paused = nil
					wait = 2
					emit(self, { type = "vault", kind = zombie.kind, row = zombie.row, x = zombie.x })
				else
					-- 首次停住后，落地回调先准备起跳，再等一次落地恢复横移。
					zombie.pogo_started = true
				end
			end
			wait = math.max(0, wait - 1)
		end
		zombie.pogo_clip_time, zombie.pogo_wait = phase, wait
		if wait == 1 and not zombie.pogo_paused
			and previous < timing.block_at - 1e-9 and phase >= timing.block_at - 1e-9 then
			local obstacle = pogo_obstacle(self, zombie, row, true)
			if obstacle then
				lose_pogo_jumper(zombie)
				zombie.x = obstacle.x + self.board.cw * (timing.block_offset / 1.35)
			end
		end
	end
end

local function update_pogo_big_jump(self, zombie, dt)
	local board = self.board
	local vy = zombie.big_jump_vy
	if vy then
		local start_x, start_height = zombie.x, zombie.big_jump_height
		local end_x = start_x - board.cw * (4.25 / 1.35) * dt
		local height = start_height + vy * dt - 5 * dt * dt
			+ board:roof_land_height(start_x) - board:roof_land_height(end_x)
		zombie.big_jump_vy = vy - 10 * dt
		if zombie.big_jump_vy < 0 and height <= 1e-9 then
			-- 在帧内落地时只推进到轨迹与地面的交点。
			local fraction = start_height > 0 and math.min(1, start_height / (start_height - height)) or 0
			zombie.x = start_x + (end_x - start_x) * fraction
			zombie.big_jump_vy, zombie.big_jump_height = nil, nil
		else
			zombie.x, zombie.big_jump_height = end_x, height
		end
		return true
	end
	local world_x = -4.8 + (zombie.x - board:col_center(1)) * 1.35 / board.cw
	local right = board:col_center(board.cols) - board.cw * Rules.pogo.charge_end_margin / 1.35
	if zombie.big_jump_done or zombie.x >= right or world_x <= Rules.pogo.charge_min_x then
		return false
	end
	zombie.state = "pogo_charge"
	zombie.big_jump_left = (zombie.big_jump_left or 5) - dt
	if zombie.big_jump_left <= 1e-9 then
		zombie.state = "walk"
		zombie.big_jump_done, zombie.big_jump_left = true, nil
		-- jump2 第 0 帧触发 BigJump，下一逻辑帧开始以初速推进。
		local shadow = board:physics_y(zombie.x, board:zombie_shadow_y(zombie))
		zombie.big_jump_height = (roof_shadow_target(board, zombie) - shadow) * board:unity_row_height() / board.ch
		zombie.big_jump_vy, zombie.roof_shadow_y = 6, nil
		emit(self, { type = "vault", kind = zombie.kind, row = zombie.row, x = zombie.x })
	end
	return true
end

local function update_gargantuar_throw(self, zombie, dt)
	local before = zombie.imp_throw_elapsed
	local elapsed = before + dt
	if before < IMP_RELEASE_TIME - 1e-9 and elapsed >= IMP_RELEASE_TIME - 1e-9 then
		zombie.imp_thrown = true
		local child = self:spawn_zombie("ImpZombie", zombie.row)
		child.x = zombie.x - IMP_THROW_OFFSET * self.board.cw
		local col = math.floor((child.x - self.board.left) / self.board.cw) + 1
		child.state = "thrown"
		child.imp_height, child.imp_vy = 1.5, 1
		child.imp_vx = col <= 6 and -2 or -3
	end
	if elapsed >= GARGANTUAR_THROW_TIME - 1e-9 then
		zombie.imp_throw_elapsed, zombie.state = nil, "walk"
	else
		zombie.imp_throw_elapsed = elapsed
	end
end

function World:update_armored_throw(zombie, dt)
	local spec, board = Rules.armored_giant, self.board
	local before = zombie.armored_ball_elapsed
	local elapsed = before + dt
	if before < spec.throw_release - 1e-9 and elapsed >= spec.throw_release - 1e-9 then
		local shadow = board:physics_y(zombie.x, board:zombie_shadow_y(zombie))
		self.projectiles[#self.projectiles + 1] = {
			kind = "armored_ball", row = zombie.row,
			x = zombie.x + spec.ball_x * board.cw / 1.35,
			y = shadow - spec.ball_height * board.ch / board:unity_row_height(),
			vy = spec.ball_vy,
		}
	end
	if elapsed >= spec.throw_exit - 1e-9 then
		zombie.armored_ball_elapsed, zombie.state = nil, "walk"
	else
		zombie.armored_ball_elapsed = elapsed
	end
end

local function update_thrown_imp(self, zombie, dt)
	local board = self.board
	if zombie.state == "land" then
		local travel = math.min(dt, zombie.imp_land_left)
		zombie.x = zombie.x - 1.5 / 1.35 * board.cw * travel
		zombie.imp_land_left = zombie.imp_land_left - travel
		if zombie.imp_land_left <= 1e-9 then
			zombie.imp_land_left, zombie.state = nil, "walk"
		end
		return
	end
	local next_x = zombie.x + zombie.imp_vx / 1.35 * board.cw * dt
	local height = zombie.imp_height + zombie.imp_vy * dt - 2.25 * dt * dt
		+ board:roof_land_height(zombie.x) - board:roof_land_height(next_x)
	zombie.imp_vy = zombie.imp_vy - 4.5 * dt
	if height <= 0 and zombie.imp_vy < 0 then
		-- 斜坡上用本帧的交点校正横坐标，落地动作从接触地面开始。
		local fraction = zombie.imp_height / (zombie.imp_height - height)
		zombie.x = zombie.x + (next_x - zombie.x) * fraction
		zombie.state, zombie.imp_land_left = "land", IMP_LAND_TIME
		zombie.imp_height, zombie.imp_vx, zombie.imp_vy = nil, nil, nil
	else
		zombie.x, zombie.imp_height = next_x, height
	end
end

local function smash_overlaps(board, armored, cx, cy, x, y, half_width, half_height)
	-- 武装巨人的查询框为 2×2。同行实体以碰撞框边缘参与查询。
	return math.abs(cx - x) <= half_width + (armored and 1 or 0.65) * board.cw / 1.35
		and math.abs(cy - y) <= half_height + board.ch / board:unity_row_height()
end

local function next_in_smash_cell(plant, col)
	if plant.span_cells and plant.col ~= col then
		return plant.span_on
	end
	return plant.on
end

local function gargantuar_crush_resistant(plant)
	local def = Rules.plants[plant.kind]
	return def.uncrushable or GARGANTUAR_CRUSH_RESISTANT[plant.kind]
end

local function gargantuar_duel(self, zombie, row, cx, cy, damage)
	if not row then
		return false
	end
	for i = 1, row.n do
		local other = row[i]
		if other.charmed ~= zombie.charmed and other.state ~= "die" and not other.flying and not other.underground then
			if smash_overlaps(self.board, zombie.armored_speed, cx, cy, self:zombie_collision_box(other)) then
				if not damage then return true end
				damage_zombie(self, other, damage, "charmed", true)
			end
		end
	end
	return false
end

local function gargantuar_plant_cells(self, zombie, cx, cy, hits)
	if zombie.charmed then
		return false
	end
	local seen
	if hits then seen = {} end
	local board = self.board
	for col = 1, board.cols do
		local top = self:plant_at(col, zombie.row)
		local plant = top
		local has_target, keep_lily = false, false
		while plant do
			local def = Rules.plants[plant.kind]
			if not has_target and plant.hp > 0 and targetable(plant, true) and not def.air and not def.pickaxe_star then
				local x = plant.col ~= col and board:col_center(col) or plant.x
				if smash_overlaps(board, zombie.armored_speed, cx, cy, self:plant_collision_box(plant, x)) then
					if not hits then return true end
					has_target = true
				end
			end
			keep_lily = keep_lily or gargantuar_crush_resistant(plant)
			plant = next_in_smash_cell(plant, col)
		end
		if has_target then
			-- 落锤取受影响格的各层。格内有抗压植物时，原版跳过该格的睡莲。
			plant = top
			local spike_shell
			while plant do
				if plant.hp > 0 and targetable(plant, true) and not Rules.plants[plant.kind].air and not seen[plant]
					and not (keep_lily and plant.layer == "Lily") then
					if plant.kind == "CaltropPumpkin" then
						spike_shell = plant
					else
						hits[#hits + 1] = plant
					end
					seen[plant] = true
				end
				plant = next_in_smash_cell(plant, col)
			end
			if spike_shell then hits[#hits + 1] = spike_shell end
		end
	end
	return false
end

local function gargantuar_has_target(self, zombie, duel_row, cx, cy)
	return gargantuar_duel(self, zombie, duel_row, cx, cy) or gargantuar_plant_cells(self, zombie, cx, cy)
end

local function update_gargantuar_smash(self, zombie, duel_row, dt)
	local board = self.board
	local armored = zombie.armored_speed and Rules.armored_giant
	local reach = armored and 1.5 or 1
	local cx = zombie.x + (zombie.charmed and reach or -reach) * board.cw / 1.35
	local cy = board:physics_y(zombie.x, board:zombie_shadow_y(zombie)) - board.ch / board:unity_row_height()
	local before = zombie.smash_elapsed
	if not before then
		if dt > 0 and gargantuar_has_target(self, zombie, duel_row, cx, cy) then
			zombie.smash_elapsed, zombie.state = 0, "attack"
			return true
		end
		return false
	end
	local elapsed = before + dt
	local drowned = zombie.kind == "DrownGargantuar" and Rules.trident_giant
	local timing = drowned or armored
	local hit_time = timing and timing.smash_hit or GARGANTUAR_IMPACT_TIME
	local exit_time = timing and timing.smash_exit or GARGANTUAR_SMASH_EXIT_TIME
	local length = timing and timing.smash_length or GARGANTUAR_SMASH_TIME
	if before < hit_time - 1e-9 and elapsed >= hit_time - 1e-9 then
		gargantuar_duel(self, zombie, duel_row, cx, cy, Rules.zombies[zombie.kind].dmg)
		local hits = {}
		gargantuar_plant_cells(self, zombie, cx, cy, hits)
		for _, plant in ipairs(hits) do
			if not plant._removed then
				if plant.kind == "CaltropPumpkin" then
					self:damage_spike_shell(plant)
				elseif not self:protect_spike(plant) then
					local kelp_nut = drowned and plant.kind == "KelpNut"
					if kelp_nut then
						self:apply_kelp(zombie, 1)
					end
					local damage = gargantuar_crush_resistant(plant) and 500
						or (kelp_nut or CRUSH_DAMAGE_SPIKES[plant.kind]) and 50
					if damage then
						damage_plant(self, plant, damage, "zombie_damage")
					end
					if not damage or plant.hp <= 0 then
						remove_crushed_plant(self, plant, damage ~= nil, true)
					end
				end
			end
		end
		if armored and not zombie.charmed then
			for _ = 1, self.rng(3) do
				local scatter = (self.rng(2001) - 1001) / 1000
				local imp = self:spawn_zombie("ImpZombie", zombie.row)
				imp.x = zombie.x + (scatter - 3) * board.cw / 1.35
			end
		end
		-- 砸中的植物可能以亡语击杀或魅惑巨人。
		if zombie.state ~= "attack" then
			return true
		end
	end
	-- 攻击动画循环播放，达到退出点才检查行走与投掷的转换条件。
	if before < exit_time - 1e-9 and elapsed >= exit_time - 1e-9 then
		if zombie.imp_throw_elapsed or zombie.trident_giant_elapsed or zombie.armored_ball_elapsed then
			zombie.smash_elapsed, zombie.state = nil, "throw"
			return true
		elseif not gargantuar_has_target(self, zombie, duel_row, cx, cy) then
			zombie.smash_elapsed, zombie.state = nil, "walk"
			return true
		end
	end
	zombie.smash_elapsed = elapsed >= length - 1e-9 and math.max(0, elapsed - length) or elapsed
	return true
end

function World:remember_spike_contact(zombie, plant, contacts)
	contacts = contacts or {}
	contacts[#contacts + 1] = plant.id
	if zombie.spike_contacts then
		for _, id in ipairs(zombie.spike_contacts) do
			if id == plant.id then return contacts, false end
		end
	end
	return contacts, true
end

function World:mini_roller_contact(zombie, row)
	if not row or row.n == 0 then return end
	local x, y, hw, hh = self:zombie_collision_box(zombie)
	local passed = zombie.mini_passed
	while true do
		local target
		for i = 1, row.n do
			local plant = row[i]
			local def = Rules.plants[plant.kind]
			if plant.hp > 0 and targetable(plant, true) and not (def.air or def.caltrop
				or Rules.mini_roll.bamboo[plant.kind]) then
				if passed then
					local ignored = false
					for _, id in ipairs(passed) do
						if id == plant.id then
							ignored = true
							break
						end
					end
					if ignored then goto next_plant end
				end
				local touching = boxes_overlap(x, y, hw, hh, self:plant_collision_box(plant))
				if not touching and plant.span_cells then
					local other_x = self.board:col_center(plant.span_cells[2] // 100)
					touching = boxes_overlap(x, y, hw, hh, self:plant_collision_box(plant, other_x))
				end
				if touching and (not target or higher(plant, target)) then target = plant end
			end
			::next_plant::
		end
		if not target then return end
		if passed and self.rng(3) ~= 1 and #passed < Rules.mini_roll.pass_limit then
			-- 原版忽略该株的碰撞体，重叠期间只扣一次穿过次数。
			passed[#passed + 1] = target.id
		else
			local damage = math.min(0x7fffffff, math.floor(zombie.hp - zombie.armor_hp))
			damage_plant(self, target, damage, "zombie_damage")
			if target.hp <= 0 then self:remove_plant(target, "zombie_damage") end
			kill_zombie(self, zombie, "mini_impact", true)
			return
		end
	end
end

function World:crush_plants_in_contact(zombie, row, spikes_only)
	local contacts
	local shells
	local submarine = zombie.kind == "SubmarineZombie"
	local driver = Rules.zombies[zombie.kind].ice_rider
	local half_health_puncture = Rules.half_health_puncture[zombie.kind]
	local iron_giant = zombie.kind == "IronGargantuar"
	local catapult = zombie.basketballs ~= nil
	local x = zombie.x
	local reach = Rules.zombie_attack_range + 14
	local cx, cy, half_width, half_height
	if driver or submarine or catapult or iron_giant then
		cx, cy, half_width, half_height = self:zombie_collision_box(zombie)
	end
	for i = row and row.n or 0, 1, -1 do
		local plant = row[i]
		if plant.hp > 0 and targetable(plant, true) then
			local def = Rules.plants[plant.kind]
			local clip = (driver or submarine or catapult) and Rules.spike_attacks[plant.kind]
			if clip then
				if boxes_overlap(cx, cy, half_width, half_height, self:plant_collision_box(plant, nil, clip.trigger)) then
					local entered
					contacts, entered = self:remember_spike_contact(zombie, plant, contacts)
					if entered then self:start_spike_attack(plant) end
				end
				goto next_plant
			end
			if spikes_only or catapult and def.caltrop then goto next_plant end
			local contact
			if iron_giant or catapult then
				contact = boxes_overlap(cx, cy, half_width, half_height, self:plant_collision_box(plant))
				if not contact and plant.span_cells then
					local other_x = self.board:col_center(plant.span_cells[2] // 100)
					contact = boxes_overlap(cx, cy, half_width, half_height,
						self:plant_collision_box(plant, other_x))
				end
			else
				local gap = x - plant.x
				if plant.span_cells and (gap < -20 or gap > reach) then
					gap = x - self.board:col_center(plant.span_cells[2] // 100)
				end
				contact = gap >= -20 and gap <= reach
			end
			if contact and iron_giant and def.caltrop then
				local entered
				contacts, entered = self:remember_spike_contact(zombie, plant, contacts)
				if not entered then goto next_plant end
			end
			if contact and plant.kind == "CaltropPumpkin" then
				if not driver and not submarine then
					shells = shells or {}
					shells[#shells + 1] = plant
				end
			elseif contact and not def.air and (not submarine or not def.caltrop) then
				local damage
				if def.caltrop and (driver or def.spike_rock) then
					-- 黄油地刺使用独立的接触控制，没有地刺的扎胎事件。
					if plant.kind == "CornCaltrop" then
						goto next_plant
					end
					if def.spike_rock then
						-- 走旧扎胎入口的地刺王仍只在重新接触时扣血。
						if not iron_giant then
							local entered
							contacts, entered = self:remember_spike_contact(zombie, plant, contacts)
							if not entered then goto next_plant end
						end
						damage = driver and 50 or 150
					end
					if half_health_puncture and zombie.hp > zombie.max_hp / 2 then
						damage_zombie(self, zombie, zombie.max_hp // 2, "spike")
					elseif driver then
						self:puncture_vehicle(zombie)
					end
				elseif plant.kind == "Jalapeno" then
					self:trigger_instant(plant, def)
					if zombie.state == "die" then
						break
					end
					goto next_plant
				elseif def.uncrushable or catapult and (plant.kind == "CaltropNut" or plant.kind == "ObsidianWallNut") then
					if catapult and not def.uncrushable then self:puncture_vehicle(zombie) end
					damage = 500
					zombie.x = zombie.x + self.board.cw / 1.35
				end
				if def.spike_rock or not self:protect_spike(plant) then
					if damage then
						damage_plant(self, plant, damage, "zombie_damage")
					end
					if not damage or plant.hp <= 0 then
						remove_crushed_plant(self, plant, damage ~= nil, true)
					end
				end
				if zombie.state == "die" then
					break
				end
			end
		end
		::next_plant::
	end
	zombie.spike_contacts = contacts
	if shells then
		for _, shell in ipairs(shells) do
			if not shell._removed then self:damage_spike_shell(shell) end
		end
	end
end

function World:crush_duel_targets(zombie, row, dt, ticks)
	if not row then
		return
	end
	if not ticks then
		-- 其余载具沿用各自的接触计时。
		local elapsed = (zombie.crush_duel_time or 0) + dt
		ticks = (elapsed + 1e-9) // 0.02
		zombie.crush_duel_time = math.max(0, elapsed - ticks * 0.02)
	end
	if ticks == 0 then
		return
	end
	local cx, cy, half_width, half_height
	if zombie.kind == "IronGargantuar" or zombie.basketballs then
		cx, cy, half_width, half_height = self:zombie_collision_box(zombie)
	end
	for i = 1, row.n do
		local other = row[i]
		if other.state ~= "die" and other.charmed ~= zombie.charmed and not other.flying and not other.underground then
			local contact = cx and boxes_overlap(cx, cy, half_width, half_height, self:zombie_collision_box(other))
				or not cx and math.abs(other.x - zombie.x) <= Rules.zombie_attack_range + 14
			if contact then damage_zombie(self, other, 20 * ticks, "charmed", true) end
		end
	end
end

function World:update_zombie_flat_shot(zombie, def, dt, anim_dt, timing, cherry_paper)
	local windup = zombie.shoot_windup
	-- 豌豆在速率为零时暂停起手计时。读报的独立计时器在愤怒期间继续走。
	if anim_dt > 0 or cherry_paper then
		zombie.shoot_timer = zombie.shoot_timer - dt
		if zombie.shoot_timer <= 1e-9 then
			zombie.shoot_timer = def.interval
			if timing.trigger_blend then
				zombie.shoot_trigger = true
			else
				zombie.shoot_windup = windup or timing.release
			end
		end
	end
	if windup and anim_dt > 0 then
		zombie.shoot_windup = windup - anim_dt
		if zombie.shoot_windup <= 1e-9 then
			zombie.shoot_windup = nil
			zombie.shoot_blend_left = timing.trigger_blend
			if not timing.trigger_blend or not (zombie.garlic_wait or zombie.garlic_shift) then
				self:fire_zombie_flat(zombie, def, cherry_paper and "cherry" or "zpea")
			end
		end
	elseif zombie.shoot_blend_left then
		local left = zombie.shoot_blend_left - dt
		zombie.shoot_blend_left = left > 1e-9 and left or nil
	end
	-- 射击触发在上一段退出混合后消费。等待中的多次触发只保留一次。
	if zombie.shoot_trigger and not (zombie.shoot_windup or zombie.shoot_blend_left) and anim_dt > 0 then
		zombie.shoot_windup, zombie.shoot_trigger = timing.release, nil
	end
end

function World:update_zombie_pea_burst(zombie, def, dt, anim_dt, timing, changing_row)
	if anim_dt <= 0 then return end
	local age = zombie.shoot_burst_age
	zombie.shoot_timer = zombie.shoot_timer - dt
	if zombie.shoot_timer <= 1e-9 then
		zombie.shoot_timer = def.interval
		-- 同一射击状态尚未退出时，Play 不会从头播放，也不保留请求。
		zombie.shoot_burst_age = age or 0
	end
	if not age then return end

	local next_age = age + anim_dt
	local blend = zombie.shoot_blend_left
	if not blend and next_age >= timing.exit_at then
		-- 本步越过退出点后，只有余下的游戏时间进入固定时长的混合。
		blend = timing.blend + dt * (timing.exit_at - age) / anim_dt
	end
	if blend then
		next_age = math.min(next_age, age + anim_dt * blend / dt)
	end
	if not changing_row then
		for _, event in ipairs(timing.events) do
			if age < event - 1e-9 and next_age >= event - 1e-9 then
				self:fire_zombie_flat(zombie, def, "zpea")
			end
		end
	end
	if blend and blend <= dt + 1e-9 then
		zombie.shoot_blend_left, zombie.shoot_burst_age = nil, nil
	else
		zombie.shoot_blend_left = blend and blend - dt
		zombie.shoot_burst_age = next_age
	end
end

function World:update_chrono_shot(zombie, def, dt, anim_dt, timing)
	if anim_dt <= 0 then return end
	zombie.shoot_timer = zombie.shoot_timer - dt
	if zombie.shoot_timer <= 1e-9 then
		local spec = Rules.chrono_zombie
		zombie.shoot_timer = def.interval
		zombie.shoot_windup = timing.release
		if zombie.armor2_hp > 0 then
			local count = (zombie.chrono_requests or 0) + 1
			zombie.chrono_requests = count % spec.summon_every
			-- 召唤在登记射击请求时结算。没有离手时也消耗这次计数。
			if count == spec.summon_every then
				local kind = spec.summons[self.rng(#spec.summons)]
				local child = self:spawn_zombie(kind, zombie.row)
				if child then
					local dir = (zombie.charmed or zombie.moving_right) and 1 or -1
					child.x = zombie.x + dir * timing.muzzle_x * self.board.cw / 1.35
					child.charmed = zombie.charmed
					emit(self, { type = "summon", kind = kind, row = child.row, x = child.x })
				end
			end
		end
	elseif zombie.shoot_windup then
		local remaining = zombie.shoot_windup - anim_dt
		zombie.shoot_windup = remaining > 1e-9 and remaining or nil
		if not zombie.shoot_windup and not zombie.headless then
			self:fire_zombie_flat(zombie, def, "zpea")
		end
	end
end

function World:fire_zombie_flat(zombie, def, kind)
	local board = self.board
	local pea = Rules.zombie_peas[zombie.kind] and zombie.kind
	local cherry = kind == "cherry"
	local roof = (pea or cherry) and board.key == "Roof"
	local dir = (pea or cherry) and (zombie.charmed or zombie.moving_right) and 1 or -1
	local x = zombie.x + 18 * dir + (cherry and 0.1 or dir == 1 and 0.4 or 0) * board.cw / 1.35
	local y = zombie.y - 60 + (cherry and 0.1 * board.ch / board:unity_row_height() or 0)
	local contact_y
	local timing = Rules.zombie_shoot_timing[zombie.kind]
	local muzzle = timing and timing.muzzle_x and timing or zombie.kind == "CherryPaperZ95" and Rules.gatling_paper
	if muzzle then
		local offset = dir * muzzle.muzzle_x + (dir == 1 and muzzle.right_extra or 0)
		x = zombie.x + offset * board.cw / 1.35
		local shadow_y = board:zombie_shadow_y(zombie) - muzzle.muzzle_y * board.ch / board:unity_row_height()
		contact_y = board:physics_y(zombie.x, shadow_y)
		y = contact_y - board:physics_y(x, 0)
	end
	self.projectiles[#self.projectiles + 1] = {
		id = self.next_id,
		kind = kind,
		row = zombie.row,
		x = x,
		y = y,
		dmg = def.shot_damage or def.dmg,
		dir = dir,
		flat_speed = (contact_y or timing or roof) and board.cw * Rules.flat_pea_speed_cells or nil,
		zombie_pea = pea,
		super_cherry = cherry or nil,
		contact_y = contact_y or (pea or cherry) and board:physics_y(x, y) or nil,
		roof_height = roof and Rules.roof_pea.height or nil,
		owner = zombie,
		zombie_bullet = not zombie.charmed,
	}
	self.next_id = self.next_id + 1
	emit(self, { type = "zombie_shoot", kind = zombie.kind, row = zombie.row, x = zombie.x, y = zombie.y })
end

function World:update_gatling_paper(zombie, def, dt, clip_dt)
	local spec = Rules.gatling_paper
	local bursts = zombie.gatling_bursts
	for i, before in ipairs(bursts) do
		local age = before + clip_dt * spec.shoot_rate
		for _, event in ipairs(spec.shots) do
			if age + 1e-9 >= event and before + 1e-9 < event and not (zombie.garlic_shift or zombie.reroute_row) then
				self:fire_zombie_flat(zombie, def, "cherry")
			end
		end
		bursts[i] = age
	end
	local last = spec.shots[#spec.shots]
	while bursts[1] and bursts[1] + 1e-9 >= last do table.remove(bursts, 1) end

	zombie.shoot_timer = zombie.shoot_timer - dt
	if zombie.shoot_timer <= 1e-9 then
		zombie.shoot_timer = spec.reload
		if (bursts[#bursts] or spec.shoot_exit) + 1e-9 >= spec.shoot_exit then
			bursts[#bursts + 1] = 0
		end
	end
end

function World:update_snow_gun(zombie, row, dt, attack_dt)
	local spec, board = Rules.snow_gun, self.board
	local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
	local can_shoot = not (zombie.charmed or zombie.headless or zombie.moving_right)
		and zombie.x < board:col_center(board.cols) + spec.entry_margin * ux
	if zombie.snow_gun_windup then
		zombie.snow_gun_windup = can_shoot and zombie.snow_gun_windup - attack_dt or nil
		if zombie.snow_gun_windup and zombie.snow_gun_windup <= 1e-9 then
			zombie.snow_gun_windup = nil
			local x = zombie.x + spec.muzzle_x * ux
			local y = board:zombie_shadow_y(zombie) - spec.muzzle_y * uy
			local drop = math.abs(board:physics_y(x, y) - zombie.snow_gun_aim_y)
			local flight = math.max(Rules.zombie_physics_step, math.sqrt(2 * drop / (spec.gravity * uy)))
			self.projectiles[#self.projectiles + 1] = {
				id = self.next_id, kind = "snowball", zombie_bullet = true, row = zombie.row, x = x, y = y,
				vx = (zombie.snow_gun_aim_x - x) / flight, vy = 0,
				dmg = math.floor(Rules.zombies[zombie.kind].dmg * spec.damage_fraction),
			}
			self.next_id = self.next_id + 1
		end
	end
	zombie.snow_gun_left = (zombie.snow_gun_left or spec.first) - dt
	local ready = zombie.snow_gun_left <= 1e-9
	if ready then
		zombie.snow_gun_left = spec.interval
	end
	if not can_shoot or not (ready or zombie.snow_gun_windup) then return end
	local target, ahead = nil, zombie.x + spec.search_x * ux
	for i = 1, row and row.n or 0 do
		local plant = row[i]
		local def = Rules.plants[plant.kind]
		if plant.x < ahead and plant.hp > 0 and targetable(plant, true) and not (def.air or def.pickaxe_star)
			and (not target or higher(plant, target)) then
			target = plant
		end
	end
	if target then
		zombie.snow_gun_aim_x = target.x
		zombie.snow_gun_aim_y = board:physics_y(target.x, target.y) - spec.aim_height * uy
		if ready then zombie.snow_gun_windup = spec.release end
	end
end

function World:step_zombie_physics(dt)
	local step = Rules.zombie_physics_step
	local elapsed = self.zombie_physics_time + dt
	local physics_steps = (elapsed + 1e-9) // step
	self.zombie_physics_time = math.max(0, elapsed - physics_steps * step)
	if physics_steps > 0 then
		for _, z in ipairs(self.zombies) do
			if z.stride_dx then
				if z.state ~= "die" and not z.squash_launch_vy then z.x = z.x + z.stride_dx end
				z.stride_dx = nil
			end
			if z.coach_push_speed then
				if z.pole_jump_time and z.state ~= "die" then
					z.x = z.x - z.coach_push_speed * step * self.board.cw / 1.35
				end
				z.coach_push_speed = nil
			end
			if z.squash_launch_vy and z.state ~= "die" then
				for _ = 1, physics_steps do
					z.squash_launch_vy = z.squash_launch_vy - 9.81 * step
					z.squash_launch_height = z.squash_launch_height + z.squash_launch_vy * step
				end
			end
		end
	end
	return physics_steps
end

function World:update_zombies(dt, physics_steps)
	local plant_rows = row_buckets(self, "_plant_rows", self.plants)
	local duel_rows
	for _, z in ipairs(self.zombies) do
		if z.charmed and z.state ~= "die" then
			duel_rows = row_buckets(self, "_duel_rows", self.zombies)
			break
		end
	end
	-- 车身持续接触、击飞和濒死扣血共用原版 50 Hz 物理步。
	physics_steps = physics_steps or self:step_zombie_physics(dt)
	local active_holes = #self.portal_holes > 0
	local board = self.board
	local roof = board.key == "Roof"
	local brain_x = board.left - 12
	for i = #self.zombies, 1, -1 do
		local z = self.zombies[i]
		local def = Rules.zombies[z.kind]
		if z.stride_vx then z.stride_vx = 0 end
		if roof and z.state ~= "die" and not z.squash_launch_vy then
			if z.flying or z.underground or z.bungi_timer or z.reroute_row or z.whale_jump
				or z.state == "thrown" or z.big_jump_vy then
				z.roof_shadow_y = nil
			else
				-- 生成时已对齐地面。此后原版每帧把高度差乘以 deltaTime 加到根位移。
				local target = roof_shadow_target(board, z)
				local shadow = z.roof_shadow_y or target
				z.roof_shadow_y = shadow + (target - shadow) * dt
			end
		end
		if z.state == "die" then
			local puncture_at = z.catapult_puncture_at or z.driver_puncture_at
			z.die_timer = puncture_at and puncture_at - self.time or z.die_timer - dt
			if z.die_timer <= 1e-9 then
				if z.catapult_puncture_at then
					z.catapult_puncture_at, z.state = nil, "walk"
				end
				if puncture_at then kill_zombie(self, z, "spike") end
				table.remove(self.zombies, i)
			end
		elseif z.kirov_crash_at then
			self:update_kirov_crash(z)
		elseif z.god_stump then
			-- 木桩固定原地，不移动、不啃咬，只参与受击与分摊。
		elseif def then
			-- 落地检查放在物理接触之后，屋顶从击飞前的实时高度下落至坡面。
			if z.squash_launch_vy and z.squash_launch_vy <= 0 then
				local height = z.squash_launch_height
				if z.roof_shadow_y then
					height = height + (roof_shadow_target(board, z) - z.roof_shadow_y) * board:unity_row_height() / board.ch
				end
				if height <= 0.01 then
					z.squash_launch_vy, z.squash_launch_height = nil, nil
					if roof then z.roof_shadow_y = roof_shadow_target(board, z) end
				end
			end
			if physics_steps > 0 and (active_holes or z.portal_hole_speed) then
				self:update_portal_hole_speed(z)
			end
			if z.headless and physics_steps > 0 then
				local loss = math.max(1, z.body_max_hp // Rules.headless_damage_divisor)
				z.hp = z.hp - loss * physics_steps
				if z.hp - z.armor_hp < 1 then
					kill_zombie(self, z, "headless", true)
					goto continue
				end
			end
			local mini_roll = z.mini_speed ~= nil
			if mini_roll and not z.charmed and physics_steps > 0 then
				self:mini_roller_contact(z, plant_rows[z.row])
				if z.state == "die" then goto continue end
			end
			if z.basketballs then
				if not z.charmed then
					self:crush_plants_in_contact(z, plant_rows[z.row], physics_steps == 0)
				end
				if z.state == "die" then goto continue end
				self:crush_duel_targets(z, duel_rows and duel_rows[z.row], dt, physics_steps)
				if z.state == "die" then goto continue end
			end
			local climbing = z.ladder_climb_left
			if climbing then
				-- 扶梯的根运动按实际帧时间推进，不乘普通走路的速度倍率。
				local elapsed = math.min(dt, climbing)
				z.x = z.x - LADDER_CLIMB_SPEED * self.board.cw * elapsed
				local left = climbing - elapsed
				z.ladder_climb_left = left > 1e-9 and left or nil
			end
			local buttered = (z.butter_timer or 0) > 1e-9
			if buttered then
				z.butter_timer = math.max(0, z.butter_timer - dt)
			end
			local frozen = (z.freeze_timer or 0) > 0
			if z.trident_delay and not z.headless then
				z.trident_delay = math.max(0, z.trident_delay - dt)
			end
			if frozen then
				local remaining = z.freeze_timer - dt
				z.freeze_timer = remaining > 1e-9 and remaining or 0
				if z.freeze_timer == 0 then
					z.freeze_value = 0
				end
			end
			-- 寒冷与冻结、黄油同时计时，因此可能在硬控期间结束。
			if z.slow_timer > 0 then
				local remaining = z.slow_timer - dt
				z.slow_timer = remaining > 1e-9 and remaining or 0
				if z.slow_timer == 0 then
					z.cold = false
				end
			end
			if z.portal_left then
				local rate = Rules.portal_pea.damage_per_second
				local age = z.portal_elapsed + math.min(dt, z.portal_left)
				z.portal_left = z.portal_left - dt
				z.portal_elapsed = age
				if age > (z.hp // rate) + 1e-9 then
					z.portal_left, z.portal_elapsed = nil, nil
					kill_zombie(self, z, "portal")
				elseif z.portal_left <= 1e-9 then
					z.portal_left, z.portal_elapsed = nil, nil
					damage_zombie(self, z, math.floor(rate * age + 1e-9), "portal_damage", true)
				end
				goto continue
			end
			if z.whale_jump then
				self:update_whale_jump(z, dt)
				goto continue
			end
			if z.squash_launch_vy then goto continue end
			if z.miner_phase then
				local speed = z.slow_timer > 0 and COLD_SPEED or 1
				self:update_miner_phase(z, dt, (frozen or buttered) and 0 or speed * (self.level.speed_mult or 1))
				goto continue
			end
			local garlic_wait = z.garlic_wait
			if garlic_wait then
				z.garlic_wait = z.garlic_wait - dt
				if z.garlic_wait <= 1e-9 then
					local board = self.board
					local col = math.floor((z.x - board.left) / board.cw) + 1
					col = math.max(1, math.min(board.cols, col))
					local row = adjacent_lane(self, z.row, col, z.garlic_pot)
					if row then
						z.row, z.garlic_shift = row, true
					end
					z.garlic_wait, z.garlic_pot = nil, nil
				end
			elseif z.garlic_shift then
				-- 逻辑行即时更新，纵坐标按距离逐帧靠近行底。
				local y = self.board:row_bottom(z.row)
				local gap = y - z.y
				if math.abs(gap) <= 0.01 then
					z.y, z.garlic_shift = y, nil
				else
					z.y = z.y + gap * dt
				end
			end
			local cold = (z.slow_timer > 0 and COLD_SPEED or 1) * (z.portal_hole_speed or 1)
			local gatling_rate = z.gatling_speed and self:zombie_animation_rate(z)
			if gatling_rate and z.paper_angry and not z.headless and not garlic_wait then
				self:update_gatling_paper(z, def, dt, (frozen or buttered) and 0 or dt * cold * gatling_rate)
			end
			local cherry_paper = z.kind == "CherryPaperZombie"
			local shot_timing = Rules.zombie_shoot_timing[z.kind]
			local chrono_shooter = z.kind == "ProtalZombie"
			if shot_timing and (not cherry_paper or z.paper_angry) and (not z.headless or chrono_shooter)
				and (not garlic_wait or shot_timing.trigger_blend or shot_timing.events or chrono_shooter) then
				local anim_dt = (frozen or buttered) and 0 or dt * cold * self:zombie_animation_rate(z)
				if chrono_shooter then
					self:update_chrono_shot(z, def, dt, anim_dt, shot_timing)
				elseif shot_timing.events then
					self:update_zombie_pea_burst(z, def, dt, anim_dt, shot_timing, garlic_wait or z.garlic_shift)
				else
					self:update_zombie_flat_shot(z, def, dt, anim_dt, shot_timing, cherry_paper)
				end
			end
			if garlic_wait or frozen or buttered then
				goto continue
			end
			if z.reroute_row then
				z.reroute_left = math.max(0, z.reroute_left - dt)
				local from = self.board:row_bottom(z.row)
				local to = self.board:row_bottom(z.reroute_row)
				z.y = to + (from - to) * (z.reroute_left / ROLLING_TURN_TIME)
				if z.reroute_left <= 1e-9 then
					z.row, z.y = z.reroute_row, to
					z.reroute_row, z.reroute_left = nil, nil
				end
				goto continue
			end
			if z.pole_jump_time then
				self:update_pole_jump(z, plant_rows, def, dt)
				goto continue
			end
			if z.balloon_fall_left then
				-- 坠落期间保留地面碰撞，等坠落动作结束再恢复移动和啃咬。
				local left = z.balloon_fall_left - dt * cold * self:zombie_animation_rate(z)
				z.balloon_fall_left = left > 1e-9 and left or nil
				goto continue
			end
			if z.jackbox_open_left then
				z.jackbox_open_left = z.jackbox_open_left - dt * cold * self:zombie_animation_rate(z)
				if z.jackbox_open_left <= 1e-9 then
					z.jackbox_open_left = nil
					if z.kind == "JackboxZombie" then
						kill_zombie(self, z, "jackbox")
					else
						z.metal, z.jackbox_rage, z.state = false, true, "walk"
					end
					self:zombie_explode(z, "jackbox")
				end
				goto continue
			end
			if z.scholar_roar_left then
				z.scholar_roar_left = z.scholar_roar_left - dt * cold
				if z.scholar_roar_left <= 1e-9 then
					z.scholar_roar_left, z.scholar_angry, z.state = nil, true, "walk"
				end
				goto continue
			end
			if z.paper_roar_left then
				z.paper_roar_left = z.paper_roar_left - dt * cold * self:zombie_animation_rate(z)
				if z.paper_roar_left <= 1e-9 then
					z.paper_roar_left, z.paper_angry, z.state = nil, true, "walk"
					if z.kind == "BucketPaper" and not z.charmed then
						self:reinforce_bucket_paper_row(z.row, Rules.bucket_paper.angry_armor)
					end
				end
				goto continue
			end
			local rage = zombie_rage(z, def)
			local bite_rage = (Rules.newspaper_zombies[z.kind] or z.jackbox_rage) and 1 or rage
			local ladder_target = z.ladder_target
			if ladder_target then
				if z.charmed or z.armor2_hp <= 0 or ladder_target._removed
					or self.ladders[ladder_target.col * 100 + ladder_target.row] then
					z.ladder_target, z.ladder_left = nil, nil
				else
					z.ladder_left = z.ladder_left - dt * cold
					if z.ladder_left <= 1e-9 then
						place_ladder(self, z, ladder_target)
						z.ladder_target, z.ladder_left = nil, nil
					end
					goto continue
				end
			end
			if z.state == "thrown" or z.state == "land" then
				update_thrown_imp(self, z, dt)
				goto continue
			end
			if z.bungi_timer then
				if update_bungi(self, z, dt) then
					table.remove(self.zombies, i)
				end
				goto continue
			end
			if z.roll_stopped then
				goto continue
			end
			local armored_dt = z.armored_speed and dt * cold * z.armored_speed * (self.level.speed_mult or 1)
			if z.state == "throw" then
				if Rules.trident_zombies[z.kind] then
					local trident = Rules.trident
					local elapsed = z.trident_throw_time + dt * cold * self:zombie_animation_rate(z)
					if z.trident_throw_time < trident.release - 1e-9 and elapsed >= trident.release - 1e-9 then
						if not z.headless then
							self:launch_trident(z, plant_rows[z.row])
							z.trident_spent = true
						end
					end
					-- 离手只结算弹道，投掷片段结束后才切到慢走。
					if elapsed >= trident.throw_duration - 1e-9 then
						z.trident_throw_time, z.state = nil, "walk"
					else
						z.trident_throw_time = elapsed
					end
				elseif not (frozen or buttered) then
					if armored_dt then
						self:update_armored_throw(z, armored_dt)
					elseif z.kind == "DrownGargantuar" then
						self:update_giant_trident(z, dt * cold)
					else
						update_gargantuar_throw(self, z, dt * cold)
					end
				end
				goto continue
			end
			local smashing_giant = armored_dt or Rules.throwing_gargantuars[z.kind] or z.kind == "DrownGargantuar"
			if smashing_giant and update_gargantuar_smash(self, z, duel_rows and duel_rows[z.row],
				armored_dt or dt * cold) then
				goto continue
			end
			if z.underground then
				z.x = z.x - zombie_move_cells(self, z, def) * self.board.cw * dt
				if self:touch_miner_barrier(z, plant_rows[z.row]) then
					goto continue
				end
				if z.x <= self.board.left + 8 then
					z.x = self.board.left + 8
					z.moving_right, z.flip, z.metal = true, true, false
					self:start_miner_phase(z, "rise")
				end
				goto continue
			end
			if has_jackbox(z.kind) and z.metal and not z.headless and self:zombie_animation_rate(z) ~= 0 then
				z.jackbox_timer = z.jackbox_timer - dt
				if z.jackbox_timer <= 1e-9 then
					z.jackbox_open_left, z.state, z.bite_clip_time = Rules.jackbox.open, "pop", nil
					goto continue
				end
			end
			local whale_riding = z.kind == "SnowDolphinrider" and not z.vaulted
				and not z.charmed and snorkel_in_water(self, z)
			if whale_riding and self:try_whale_jump(z, plant_rows[z.row]) then
				goto continue
			end
			local pogo_bouncing = pogo_armed(z)
			if pogo_bouncing then
				-- 瓜跳只在蓄力和大跳时接管移动，落地后继续使用小跳事件。
				if z.kind == "SuperPogoZombie" and not z.charmed and update_pogo_big_jump(self, z, dt) then
					goto continue
				end
				self:update_pogo_jump(z, plant_rows[z.row], dt)
				if not z.metal then
					goto continue
				end
			end
			local bite_timing = Rules.zombie_bite_clips[z.kind]
				local contact_crusher = z.kind == "IronGargantuar" or z.kind == "SubmarineZombie" or def.ice_rider
				if contact_crusher then
					self:crush_duel_targets(z, duel_rows and duel_rows[z.row], dt)
					if z.state == "die" then
						goto continue
					end
				end
				if z.kind == "KirovZombie" then
					local rows = z.charmed and duel_rows or plant_rows
					self:try_kirov_drop(z, rows[z.row], dt * cold * self:zombie_animation_rate(z))
				end
				local snow_gun = z.kind == "SnowGunZombie"
				if snow_gun then
					self:update_snow_gun(z, plant_rows[z.row], dt, dt * cold)
				end
				local target = not mini_roll and not snow_gun and not smashing_giant and z.kind ~= "KirovZombie"
					and not contact_crusher and not z.basketballs and not whale_riding and not (z.charmed and pogo_bouncing)
					and find_duel_target(z, duel_rows)
				if target then
					z.state = "attack"
					z.brain_bite_timer = nil
					self:advance_zombie_stride(z, dt, cold, false)
					local bites = z.kind == "SnorkleZombie" and update_snorkel(self, z, true, dt * cold)
					if z.kind == "ElitePaperZombie" then
						bites = World.scholar_bites(z, dt * cold)
					elseif bite_timing then
						bites = self:animated_bites(z, bite_timing, dt * cold)
					end
					if bites ~= 0 then
						damage_zombie(self, target, (bites and def.dmg * bites or def.dps * cold * dt) * bite_rage, "charmed")
					end
					goto continue
				elseif z.charmed then
					z.state = "walk"
					z.scholar_bite_left = nil
					z.bite_clip_time = nil
					if z.kind == "SnorkleZombie" then
						update_snorkel(self, z, false, dt * cold)
					end
					if not self:advance_zombie_stride(z, dt, cold, true) then
						z.x = z.x + zombie_walk_speed(self, z, def, cold, rage) * dt
					end
					if z.x > self.board.right + 40 then
						table.remove(self.zombies, i)
					end
					goto continue
				end
				if z.silenced > 0 then
					z.silenced = z.silenced - dt
				end
				if def.summoner and not (def.vault_minion or def.dance_minion or z.summoned or smashing_giant)
					and z.kind ~= Rules.zombie_gift.land then
					z.summon_timer = (z.summon_timer or 12) - dt
					if z.summon_timer <= 0 then
						z.summon_timer = 12
						self:summon_zombie_minion(z, def)
					end
				end
				-- 普通飞艇的炸弹独立结算，飞行本体没有玩偶匣自爆计时。
				if def.jackbox and not has_jackbox(z.kind) and z.kind ~= "KirovZombie" then
					z.jackbox_timer = (z.jackbox_timer or 4) - dt
					if z.jackbox_timer <= 0 then
						self:zombie_explode(z, "jackbox")
						kill_zombie(self, z, "jackbox")
					end
				end
				if z.state ~= "die" then
					if z.basketballs then
						if catapult_fire(self, z, plant_rows[z.row], dt * cold * (self.level.speed_mult or 1)) then
							goto continue
						end
					end
					if z.kind == "MachineNutZombie" then
						z.roll_boost = self.board:roof_land_height(z.x) < 0 and (z.roll_boost or 0) + dt or nil
					end
					if z.kind == "DriverZombie" and not z.moving_right then
						self:extend_ice_road(z.row, z.x + Rules.ice_road.driver_offset * board.cw / 1.35)
					end
					local target, ice
					if contact_crusher then
						self:crush_plants_in_contact(z, plant_rows[z.row])
						if z.state == "die" then
							goto continue
						end
					elseif not mini_roll and not snow_gun and not z.basketballs
						and not smashing_giant and not whale_riding and not pogo_bouncing
						and not ((BALLOON_GROUND_ARMOR[z.kind] ~= nil or z.kind == "KirovZombie") and z.flying) then
						target, ice = find_target(self, z, plant_rows, def)
					end
					if z.trident_delay and not z.headless and (z.trident_delay <= 1e-9
						or self:touches_trident_plant(z, plant_rows[z.row])) then
						z.state, z.trident_delay, z.trident_throw_time = "throw", nil, 0
						goto continue
					end
					if target and z.kind == "LadderZombie" and z.armor2_hp > 0 and not z.charmed
						and Rules.plants[target.kind].ladder_target
						and not z.headless then
						-- 扶梯在原版放置动画的第 0.5 秒离手，期间可以被磁力菇吸走。
						z.state = "walk"
						z.ladder_target, z.ladder_left = target, 0.5
						goto continue
					end
					if target and z.kind == "MachineNutZombie" then
						roll_collision(self, z, target)
						if z.reroute_row or z.roll_stopped then
							goto continue
						end
						target = nil
					end
					local dancing_speed
					if def.dance_minion then
						dancing_speed = dance_speed(self, z, def, target or ice, dt * cold)
					end
					if Rules.pole_vault.kinds[z.kind] then
						if physics_steps > 0 and self:try_pole_jump(z, plant_rows[z.row]) then goto continue end
					elseif target and def.vault and z.kind ~= "SnowDolphinrider" and not POGO_ZOMBIES[z.kind]
						and not z.vault_blocked and not z.vaulted then
						if blocks_vault(target) then
							z.vault_blocked = true
						else
							z.vaulted = true
							z.x = math.min(z.x, target.x - self.board.cw * 0.7)
							emit(self, { type = "vault", kind = z.kind, row = z.row, x = z.x })
							target = nil
						end
					end
					-- 植物僵尸：边走边朝左开火（与行走/啃咬独立，所以被坚果墙挡住时也能隔墙打）
					if def.shooter and not Rules.zombie_peas[z.kind] and not cherry_paper
						and not (z.headless and Rules.zombie_shooting_needs_head[z.kind]) then
						z.shoot_timer = z.shoot_timer - dt
						if z.shoot_timer <= 1e-9 and find_shoot_target(self, z, plant_rows) then
							z.shoot_timer = (def.interval or 1.4) / cold
							self:fire_zombie_flat(z, def, "zpea")
						end
					end
					local bites
					local biting = target or ice
					if biting then self:advance_zombie_stride(z, dt, cold, false) end
					if z.kind == "SnorkleZombie" and (biting or not (self.iz and z.x <= brain_x and not z.moving_right)) then
						bites = update_snorkel(self, z, biting ~= nil, dt * cold)
					elseif z.kind == "ElitePaperZombie" and biting then
						bites = World.scholar_bites(z, dt * cold)
					elseif bite_timing and biting then
						bites = self:animated_bites(z, bite_timing, dt * cold)
					end
					z.eat_target = target and target.kind == "Chomper" and target or nil
					if ice then
						z.state, z.brain_bite_timer = "attack", nil
						if bites ~= 0 then
							self:damage_plant_ice(ice, (bites and def.dmg * bites or def.dps * cold * dt) * bite_rage, true)
							if ice.hp <= 0 then
								z.state, z.scholar_bite_left = "walk", nil
								if not (z.bite_speed or z.gatling_speed) then z.bite_clip_time = nil end
							end
						end
						goto continue
					end
					if target then
						z.state = "attack"
						z.brain_bite_timer = nil
						if bites == 0 then
							if (z.bite_speed or z.gatling_speed) and Rules.plants[target.kind].thorns then
								damage_zombie(self, z, 20 * dt, "thorns")
							end
							goto continue
						end
						-- 寒冷同时降低啃咬速度（客户端 0 级寒冷攻击速度减半）。
						local hypnotized = target.kind == "HypnoShroom" and not target.asleep
						if hypnotized then
							target.hp = 0
						elseif target.kind == "Garlic" then
							if z.headless then goto continue end
							z.garlic_pot = target.on and target.on.kind == "GarlicPot"
							damage_plant(self, target, z.garlic_pot and 10 or 15, "zombie_damage")
							z.garlic_wait, z.state = 1, "walk"
							z.bite_clip_time = nil
						else
							damage_plant(self, target, (bites and def.dmg * bites or def.dps * cold * dt) * bite_rage, "zombie_damage")
						end
						local target_def = Rules.plants[target.kind]
						if target_def and target_def.thorns then
							damage_zombie(self, z, 20 * dt, "thorns")
						end
						if def.silence then
							target.silenced = 5
						end
						if target.hp <= 0 and not target._removed then
							emit(self, { type = "plant_eaten", kind = target.kind, x = target.x, y = target.y })
							-- 魅惑菇/魅惑陷阱：被啃掉时翻转啃食者，植物本身仍被吃掉。
							if hypnotized or (target.kind ~= "HypnoShroom"
								and target_def and target_def.effect == "charm") then
								charm_zombie(self, z)
							end
							self:remove_plant(target, "zombie_damage")
							z.scholar_bite_left = nil
							-- 保留攻击周期，下一帧仍可锁定同格内株。脱离攻击范围才重计。
							if not (z.bite_speed or z.gatling_speed) then z.bite_clip_time = nil end
							if z.state ~= "die" then z.state = "walk" end
						end
						-- 土豆坚果等植物的破损或亡语会在这一口内击杀啃食者。
						if z.state == "die" then goto continue end
					elseif not z.brain_bite_timer and not ((z.bite_speed or z.gatling_speed)
						and self.iz and z.x <= brain_x and not z.moving_right) then
						z.bite_clip_time = nil
						if not (self.iz and z.x <= brain_x and not z.moving_right) then
							z.scholar_bite_left = nil
						end
						z.state = "walk"
						if not self:advance_zombie_stride(z, dt, cold, true) then
							local speed = zombie_walk_speed(self, z, def, cold, rage, dancing_speed)
							z.x = z.x + speed * dt * (z.moving_right and 1 or -1)
						end
					end
					-- IZ 到家门口后留在原路啃脑子。普通关的碰撞区由清理车更新统一结算。
					if z.moving_right then
						if z.x > self.board.right + 40 then
							table.remove(self.zombies, i)
						end
					elseif self.iz then
						if not target and z.x <= brain_x then
							z.x = brain_x
							if z.stride_frame then
								z.stride_dx, z.stride_frame, z.stride_weight, z.stride_stopping, z.stride_losewalk = nil, nil, nil, true, nil
								z.stride_vx = 0
							end
							if self:attack_brain(z, def.dmg * bite_rage, dt * cold) then
								table.remove(self.zombies, i)
							end
						end
					end
				end
		end
		::continue::
	end
	return physics_steps
end

function World:advance_adventure_pop(item, y, unit_y, gravity, dt)
	item.vy = item.vy + gravity * unit_y * dt
	item.x = item.x + item.vx * dt
	y = y + item.vy * dt
	item.y = y - self.board:slope_offset(item.x)
	-- 越过落地高度的这一帧保留抛体位置，从下一帧才向顶栏飞行。
	if y > item.ty then item.vx, item.vy = nil, nil end
end

function World:advance_adventure_sun(sun, dt)
	local board, rules, hud = self.board, Rules.adventure_sun, config.sun_hud
	local unit_y = self:adventure_sun_unit_y()
	local y = board:screen_y(sun.x, sun.y)
	if sun.vy then
		self:advance_adventure_pop(sun, y, unit_y, Rules.sun_pop_gravity, dt)
		return false
	end
	local dx, dy = hud.icon_x - sun.x, hud.icon_y - y
	local step = math.min(1, rules.fly_rate * dt)
	sun.x = sun.x + step * dx
	sun.y = y + step * dy - board:slope_offset(sun.x)
	-- 原版先用移动前的世界坐标判断是否进入收缩范围，再在收缩结束时入账。
	local ux, uy = dx * rules.grid_width / board.cw, dy / unit_y
	if ux * ux + uy * uy <= rules.shrink_distance ^ 2 then
		sun.auto_scale = sun.auto_scale * (1 - math.min(1, rules.shrink_rate * dt))
	end
	return sun.auto_scale <= rules.arrival_scale
end

function World:advance_adventure_coin(coin, dt)
	local board, rules, hud = self.board, Rules.adventure_coin, config.money_hud
	local unit_y = self:adventure_sun_unit_y()
	local y = board:screen_y(coin.x, coin.y)
	if coin.vy then
		self:advance_adventure_pop(coin, y, unit_y, rules.gravity, dt)
		return false
	end
	local dx, dy = hud.x + hud.w / 2 - coin.x, hud.y + hud.h / 2 - y
	local ux, uy = dx * Rules.adventure_sun.grid_width / board.cw, dy / unit_y
	local distance = math.sqrt(ux * ux + uy * uy)
	if distance <= rules.slow_distance then
		coin.fly_speed = math.max(0, coin.fly_speed - rules.deceleration * dt)
		coin.auto_scale = coin.auto_scale - rules.shrink_rate * dt
	end
	local step = distance > 0 and math.min(1, coin.fly_speed * dt / distance) or 0
	coin.x = coin.x + step * dx
	coin.y = y + step * dy - board:slope_offset(coin.x)
	return coin.auto_scale < rules.arrival_scale
end

function World:update_suns(dt)
	for i = #self.suns, 1, -1 do
		local sun = self.suns[i]
		if sun.auto_scale then
			local arrived
			if sun.coin then
				arrived = self:advance_adventure_coin(sun, dt)
			else
				arrived = self:advance_adventure_sun(sun, dt)
			end
			if arrived then
				self:collect(sun, true)
			end
			goto next_sun
		end
		if sun.vy then
			-- 旧关卡的掉落物在目标位置停留，供拾取或结算 IZ 击杀。
			sun.vy = sun.vy + Rules.sun_pop_gravity * self.board.ch * dt
			sun.x = sun.x + sun.vx * dt
			sun.y = sun.y + sun.vy * dt
			if sun.y >= sun.ty then
				sun.y = sun.ty
				sun.vx, sun.vy = nil, nil
			end
		elseif sun.y < sun.ty then
			sun.y = math.min(sun.ty, sun.y + 200 * dt)
		else
			sun.life = sun.life - dt
		end
		if sun.life <= 0 then
			table.remove(self.suns, i)
		elseif sun.iz_drop and not sun.vy then
			self:collect(sun)
		end
		::next_sun::
	end
end

local function advance_rolling_ball(self, ball, dt)
	local board = self.board
	local decel = board:roof_land_height(ball.x) < 0 and -0.20 or 0.25
	ball.life = ball.life - dt
	ball.speed = math.max(0, ball.speed - decel * dt)
	ball.x = ball.x - ball.speed * ROLLING_SPEED_SCALE * board.cw * dt
	if ball.life <= 1e-9 or ball.x < board.left - 2 * ROLLING_SPEED_SCALE * board.cw then
		return true
	end
	local radius = 0.32 * board.cw
	local target
	for _, plant in ipairs(self.plants) do
		if plant.row == ball.row and math.abs(plant.x - ball.x) <= radius and targetable(plant)
			and not Rules.plants[plant.kind].air
			and (not target or plant.x > target.x or plant.x == target.x and plant.id > target.id) then
			target = plant
		end
	end
	if target then
		if Rules.plants[target.kind].rolling_ball_blocker then
			damage_plant(self, target, 500, "zombie_damage")
			if target.hp <= 0 then
				self:remove_plant(target, "zombie_damage")
			end
			return true
		end
		self:remove_plant(target, "zombie_damage")
		if ball.life <= 0 then
			return true
		end
	end
	for i = 1, #self.zombies do
		local zombie = self.zombies[i]
		local touching = zombie.row == ball.row and flat_target(self, zombie, false)
			and math.abs(zombie.x - ball.x) <= radius
		if touching and not ball.hit[zombie.id] then
			ball.hit[zombie.id] = true
			damage_zombie(self, zombie, 20, "rolling_ball")
		elseif not touching then
			ball.hit[zombie.id] = nil
		end
	end
	return false
end

function World:update_bowling(dt)
	for i = #self.rolling_balls, 1, -1 do
		if advance_rolling_ball(self, self.rolling_balls[i], dt) then
			table.remove(self.rolling_balls, i)
		end
	end
	for i = #self.equipment, 1, -1 do
		local part = self.equipment[i]
		if part.magnet then
			part.x = part.magnet.x
			part.y = part.magnet.y - ROLLING_SPEED_SCALE * self.board.ch
			goto continue
		end
		if part.kind ~= "fertilizer" or not part.held_by then
			part.life = math.max(0, part.life - dt)
		end
		if part.vy then
			-- 按格宽和格高换算抛体，拾取判定跟随道具的当前位置。
			local board = self.board
			local x = part.x + part.vx * dt
			local y_unit = ROLLING_SPEED_SCALE * board.ch
			if part.kind == "portal_heart" then
				y_unit = board.ch / board:unity_row_height()
			else
				x = math.max(board.left, math.min(board.right, x))
			end
			part.vy = part.vy + 9.8 * y_unit * dt
			part.x = x
			part.y = part.y + part.vy * dt
			if part.y >= part.ground then
				part.y, part.vx, part.vy = part.ground, nil, nil
				part.start_x, part.start_y = nil, nil
			end
		end
		if part.life <= 1e-9 and not part.held_by then
			table.remove(self.equipment, i)
			if part.kind ~= "machine" or self.machine_nut_count == 0 then
				goto continue
			end
			local super = false
			for _, plant in ipairs(self.plants) do
				if plant.kind == "SuperMachineNut" and not plant._removed then
					super = true
					break
				end
			end
			if not super then
				local amount = 1000 / self.machine_nut_count
				for _, plant in ipairs(self.plants) do
					if plant.kind == MACHINE_NUT then
						heal_machine_nut(plant, amount)
					end
				end
			end
		end
		::continue::
	end
end

function World:update_mowers()
	if self.iz then return end
	local board, rules = self.board, Rules.mower
	local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
	local travel = rules.speed * ux * Rules.zombie_physics_step
	local exit_x = board:col_center(board.cols) + rules.exit_after_last_col * ux
	local breach = board.key == "MidMap" and rules.midmap_breach_x or rules.breach_x
	local breach_x = board:col_center(1) + (breach + 4.8) * ux
	local roof = board.key == "Roof"
	for row = 1, self.board.rows do
		local mower = self.mowers[row]
		if mower and (mower.active or not mower.used) then
			if mower.active then mower.x = mower.x + travel end
			local box = board:row_is_water(row) and rules.pool or rules.lawn
			local x = mower.x + box[1] * ux
			local axis_x = mower.x + box[5] * ux
			local y = board:physics_y(axis_x, board:row_bottom(row)) - (box[2] + (roof and 0.3 or 0.1)) * uy
			local hw, hh = box[3] * ux / 2, box[4] * uy / 2
			for index = 1, #self.zombies do
				local z = self.zombies[index]
				if z.row == row and hostile(z) and not z.underground and not rules.immune[z.kind]
					and (mower.active or not (z.headless or rules.never_starts[z.kind])) then
					local zx, zy, zw, zh = self:zombie_collision_box(z)
					if boxes_overlap(x, y, hw, hh, zx, zy, zw, zh) then
						if not mower.active then
							mower.used, mower.active = true, true
							if self.level.wave_pool then mower.started_wave = self.next_wave - 1 end
							emit(self, { type = "mower", row = row })
						end
						kill_zombie(self, z, "mower")
					end
				end
			end
			if mower.active and axis_x > exit_x then mower.active = false end
		end
	end
	for _, z in ipairs(self.zombies) do
		if hostile(z) and not (z.headless or z.underground or rules.never_starts[z.kind] or rules.breach_immune[z.kind]) then
			local x, _, hw = self:zombie_collision_box(z)
			if x - hw <= breach_x then
				self.state = "lost"
				emit(self, { type = "lose" })
				return
			end
		end
	end
end

local function str_code(s)
	local h = 2166136261
	for i = 1, #s do
		h = (h ~ s:byte(i)) * 16777619 % 4294967296
	end
	return h % 2147483647
end

local str_cache = {}

local function code_of(s)
	local c = str_cache[s]
	if not c then
		c = str_code(s)
		str_cache[s] = c
	end
	return c
end

-- 量化：1e-3 精度。浮点累加在不同帧序下会有尾差，量化后才能跨实例比对。
local function q(v)
	return math.floor((v or 0) * 1000 + 0.5)
end

-- 世界快照哈希（FNV-1a 风格，32 位）。
-- 只纳入会影响后续演化的量；按数组下标顺序（不用 pairs）保证同一状态得同一值。
function World:hash()
	local h = 2166136261
	local function mix(n)
		h = (h * 16777619 + n) % 4294967296
	end
	mix(q(self.time))
	mix(q(self.zombie_physics_time))
	mix(q(self.projectile_physics_time))
	mix(q(self.sun))
	mix(self.spike_rng())
	if self.sun_rng then mix(self.sun_rng()) end
	mix(self.mine_rng())
	mix(self.zombie_shoot_rng())
	mix(self.plant_shoot_rng())
	mix(self.zombie_bite_rng())
	if self.lava_due then
		mix(q(self.lava_due))
		mix(#self.level.lava_cells)
		for _, cell in ipairs(self.level.lava_cells) do mix(cell.col * 100 + cell.row) end
	end
	if self.bucket_paper_starts then
		mix(#self.bucket_paper_starts)
		for _, source in ipairs(self.bucket_paper_starts) do mix(source.id) end
	end
	if next(self.plant_ice) then
		for col = 1, self.board.cols do
			for row = 1, self.board.rows do
				local ice = self.plant_ice[col * 100 + row]
				if ice then
					mix(ice.key)
					mix(q(ice.hp))
					mix(code_of(ice.kind))
					mix(q(ice.plant_hp))
					mix(q(ice.plant_max_hp))
					mix(ice.cover and not ice.cover._removed and ice.cover.id or 0)
					mix(ice.sun_shroom_mature and 1 or 0)
					mix(ice.sun_sea_stage or 0)
				end
			end
		end
	end
	if self.furnace_heals[1] then
		mix(#self.furnace_heals)
		for _, heal in ipairs(self.furnace_heals) do
			mix(heal.col)
			mix(heal.row)
			mix(q(heal.at))
		end
	end
	if self.money then
		mix(self.money)
		mix(self.gold_tool and 1 or 0)
		mix(self.gold_lesson and code_of(self.gold_lesson) or 0)
		mix(q(self.gold_lesson_at))
	end
	mix(self.next_wave or 0)
	if self.fog and self.fog.blown_at then
		mix(q(self.fog.blown_at))
		mix(q(self.fog.blow_from))
	end
	if self.conveyor then
		mix(q(self.conveyor.timer))
		mix(#self.conveyor.items)
		for _, kind in ipairs(self.conveyor.items) do
			mix(code_of(kind))
		end
	end
	if self.level.card_slots then
		for index = 1, #self.level.card_slots do
			mix(q(self.cooldowns[index]))
			if self.level.card_slots[index].lesson then
				mix(self.lesson_used[index] and 1 or 0)
			end
		end
	end
	if self.pea_lesson then
		mix(self.pea_lesson)
	end
	if self.level.glove_lesson then
		mix(self.glove_lesson or 0)
		mix(self.glove_demo and self.glove_demo.id or 0)
		mix(q(self.wave_start_time or -1))
	end
	if self.level.night_lesson then
		mix(self.night_lesson or 0)
		mix(q(self.night_lesson_until))
		mix(self.night_lesson_plant and self.night_lesson_plant.id or 0)
		mix(q(self.wave_start_time or -1))
	end
	if self.level.practice then
		mix(self.practice_step and code_of(self.practice_step) or 0)
		mix(q(self.practice_at))
		mix(self.practice_plant and self.practice_plant.id or 0)
		mix(self.practice_zombie and self.practice_zombie.id or 0)
		mix(q(self.wave_start_time or -1))
	end
	if self.level.wave_start_plant or self.level.wave_start_move or self.level.gold_lesson then
		mix(q(self.wave_start_time or -1))
	end
	if self.level.kelp_lesson then
		mix(self.kelp_lesson or 0)
		mix(self.kelp_demo and self.kelp_demo.id or 0)
		mix(q(self.kelp_lesson_until))
		mix(q(self.wave_start_time or -1))
	end
	if self.level.heat_lesson or self.level.lumos_lesson or self.level.magnet_lesson or self.level.puff_lesson then
		mix(self.heat_lesson or self.lumos_lesson or self.magnet_lesson or self.puff_lesson or 0)
		mix(q(self.wave_start_time or -1))
	end
	local clock = self.wave_clock
	if clock then
		mix(q(clock.countdown))
		mix(q(clock.held))
		mix(q(clock.sample))
		mix(q(clock.health))
		mix(q(clock.threshold))
		mix(clock.warning and 1 or 0)
	end
	mix(code_of(self.state or ""))
	mix(#self.plants)
	for _, p in ipairs(self.plants) do
		mix(code_of(p.kind))
		mix(p.col * 100 + p.row)
		mix(q(p.hp))
		mix(p.armed and 1 or 0)
		if p.endoflame_charges then mix(p.endoflame_charges) end
		if p.kind == "PotatoNut" then mix(p.potato_nut_cracks or 0) end
		if p.kind == "PortalNut" then
			mix(q(p.portal_nut_until))
			local history = p.portal_nut_history
			local count = history and #history or 0
			mix(count)
			for i = 1, count do
				mix(q(history[i].at))
				mix(q(history[i].hp))
			end
		end
		if Rules.mine.arm_rate[p.kind] then
			mix(q(p.arm_timer))
			mix(q(p.mine_rise_left))
		end
		if p.kind == "ThreeTorch" then mix(p.torch_phase or 0) end
		mix(q(p.chew_cd))
		if p.kind == "Chomper" then
			mix(q(p.chomp_left))
			mix(q(p.chomp_chew_age))
			mix(p.chomp_target and p.chomp_target.id or 0)
		end
		if p.magnet_timer then
			mix(q(p.magnet_timer))
			mix(p.magnet_digested or 0)
		end
		if p.magnet_blover_age then
			mix(q(p.magnet_blover_age))
		end
		mix(q(p.lunge))
		if p.wet_until then
			mix(q(p.wet_until))
		end
		if Rules.spike_attacks[p.kind] then
			mix(q(p.timer))
			mix(p.spike_attack_age and 1 or 0)
			mix(q(p.spike_attack_age))
			mix(p.spike_attack_queued and 1 or 0)
		end
		if Rules.pea_shot_frames[p.kind] then
			mix(q(p.timer))
			mix(p.pea_shot_index or 0)
			mix(q(p.pea_shot_age))
		elseif Rules.star_flight.kinds[p.kind] then
			mix(q(p.timer))
			mix(p.star_shot_left and 1 or 0)
			mix(q(p.star_shot_left))
		elseif p.kind == "ThreeSpike" then
			mix(q(p.three_spike_timer))
			mix(p.three_spike_shot_age and 1 or 0)
			mix(q(p.three_spike_shot_age))
			mix(p.three_spike_shot_queued and 1 or 0)
			mix(q(p.threepeater_extra_at))
		elseif p.kind == "ThreePeater" then
			mix(q(p.timer))
			mix(q(p.threepeater_shot_at))
			mix(q(p.threepeater_extra_at))
		elseif Rules.throwers[p.kind] then
			mix(q(p.timer))
			mix(q(p.lob_shot_at))
			mix(p.lob_kind and code_of(p.lob_kind) or 0)
		elseif p.kind == "LanternCactus" then
			mix(q(p.timer))
			mix(q(p.lantern_shot_at))
			mix(q(p.lantern_second_at))
			mix(p.lantern_air and 1 or 0)
		end
		if p.squash_started then
			mix(q(p.squash_started))
			mix(p.squash_target and p.squash_target.id or 0)
			mix(q(p.squash_target_x))
			mix(p.squash_airborne and 1 or 0)
			if p.squash_flight then
				mix(q(p.squash_flight.x))
			mix(q(p.squash_flight.hit_y))
				mix(p.squash_flight.row)
				mix(p.squash_flight.hit and 1 or 0)
			end
		end
		if p.machine_element then
			mix(code_of(p.machine_element))
		end
		if p.lily_crop then
			mix(code_of(p.lily_crop))
			mix(q(p.lily_growth))
			mix(q(p.doom_pad_wait))
		end
		if p.cannon_ready_at then
			mix(q(p.cannon_ready_at))
			mix(p.span_cells and p.span_cells[2] or 0)
			if p.cannon_shot then
				mix(q(p.cannon_shot.start_at))
				local target = p.cannon_shot.target
				mix(target and target.row or 0)
				if target then
					mix(q(target.x))
					mix(q(target.y))
				end
			end
		end
		if p.doom_fume_ready_at then
			mix(q(p.doom_fume_ready_at))
			mix(q(p.doom_fume_hit_at))
			mix(q(p.doom_fume_shoot_until))
		end
		if p.kind == "SunNut" then
			mix(p.sun_nut_cracks or 0)
		end
		if self.money then
			mix(q(p.coin_timer))
			mix(q(p.coin_release_left))
			mix(q(p.gold_cast_at))
			mix(p.gold_release or 0)
			mix(q(p.gold_ready_at))
		end
		if p.gloom_left then
			mix(p.gloom_left)
			mix(q(p.gloom_wait))
		end
		if p.umbrella_ready_at then
			mix(q(p.umbrella_ready_at))
		end
		if p.umbrella_energy then
			mix(p.umbrella_energy)
		end
		if Rules.furnace.melt_range[p.kind] then
			mix(q(p.furnace_melt_left))
			mix(q(p.furnace_heal_left))
			mix(p.furnace_shot_left and q(p.furnace_shot_left) + 1 or 0)
		end
		if p.kind == "LotusSpruce" then
			mix(p.lotus_charge or 0)
			mix(q(p.lotus_charge_left))
			mix(q(p.lotus_heal_left))
			mix(q(p.lotus_shot_at))
			mix(p.lotus_awake and 1 or 0)
		end
		if p.snow_frozen_left then mix(q(p.snow_frozen_left)) end
		if self.sun_rng and p.production_timer then
			mix(q(p.production_timer))
			mix(q(p.sun_release_left))
		end
		if p.kind == "PeaSunflower" then
			mix(p.sun_shots or 0)
			if not self.sun_rng then mix(q(p.production_timer)) end
		elseif p.kind == "SunSeaShroom" then
			mix(q(p.timer))
			mix(p.sun_sea_stage or 0)
			mix(q(p.sun_sea_growth_left))
			mix(q(p.sun_sea_release_left))
			mix(p.asleep and 1 or 0)
		elseif p.kind == "SunShroom" then
			mix(q(p.timer))
			mix(p.sun_shroom_producing and 1 or 0)
			mix(q(p.sun_shroom_release_left))
			mix(q(p.sun_shroom_growth_left))
			mix(p.sun_shroom_mature and 1 or 0)
			mix(p.asleep and 1 or 0)
		elseif p.kind == "IceScaredyShroom" then
			mix(p.anim == "scaredidle" and 1 or 0)
		end
	end
	mix(q(self.glove_timer))
	if self.hammer_ready_at then
		mix(q(self.hammer_ready_at))
		if self.hammer_strike then
			mix(self.hammer_strike.x)
			mix(self.hammer_strike.y)
			mix(q(self.hammer_strike.at))
		end
	end
	if self.fertilizer_due then
		mix(self.fertilizer_stock or 0)
		mix(q(self.fertilizer_due))
	end
	local feature_keys = {}
	for key in pairs(self.features) do
		feature_keys[#feature_keys + 1] = key
	end
	table.sort(feature_keys)
	mix(#feature_keys)
	for _, key in ipairs(feature_keys) do
		local feature = self.features[key]
		mix(key)
		mix(code_of(feature.kind))
		mix(q(feature.timer))
		if feature.ice_road then mix(1) end
	end
	for row = 1, self.board.rows do
		local road = self.ice_roads[row]
		if road then
			mix(row)
			mix(q(road.edge))
			mix(q(road.timer))
		end
	end
	if next(self.ladders) then
		for row = 1, self.board.rows do
			for col = 1, self.board.cols do
				local key = col * 100 + row
				local plant = self.ladders[key]
				if plant then
					mix(key)
					mix(plant.id)
				end
			end
		end
	end
	if self.grave_rise then
		local rise = self.grave_rise
		mix(q(rise.at))
		mix(rise.wave)
		mix(#rise.items)
		for _, item in ipairs(rise.items) do
			mix(code_of(item.kind))
			mix(item.row)
			mix(q(item.x))
		end
	end
	mix(#self.zombies)
	for _, z in ipairs(self.zombies) do
		mix(code_of(z.kind))
		mix(z.row)
		mix(q(z.x))
		mix(q(z.hp))
		mix(q(z.body_max_hp))
		mix(z.headless and 1 or 0)
		mix(code_of(z.state))
		if z.bite_speed then
			mix(q(z.bite_speed))
			mix(q(z.bite_clip_time))
		end
		if z.fast_walk then mix(1) end
		if z.stride_frame or z.stride_door or z.stride_losewalk or z.stride_stopping then
			mix(q(z.stride_frame))
			mix(q(z.stride_weight))
			mix(q(z.stride_dx))
			mix(q(z.stride_vx))
			mix(z.stride_stopping and 1 or 0)
			mix(z.stride_door and 1 or 0)
			mix(z.stride_losewalk and 1 or 0)
		end
		if z.eat_target then mix(z.eat_target.id) end
		if z.roof_shadow_y then
			mix(q(z.roof_shadow_y))
		end
		mix(q(z.slow_timer))
		mix(q(z.freeze_timer))
		if z.kelp_hits then
			mix(z.kelp_hits)
			mix(q(z.kelp_until))
		end
		if z.snorkel_phase then
			mix(code_of(z.snorkel_phase))
			mix(q(z.snorkel_time))
			mix(z.snorkel_exposed and 1 or 0)
		end
		if z.squash_launch_vy then
			mix(q(z.squash_launch_vy))
			mix(q(z.squash_launch_height))
		end
		if z.butter_timer then
			mix(q(z.butter_timer))
		end
		if z.reroute_row then
			mix(z.reroute_row)
			mix(q(z.reroute_left))
		end
		if z.garlic_wait then
			mix(q(z.garlic_wait))
			mix(z.garlic_pot and 1 or 0)
		end
		if z.garlic_shift then
			mix(q(z.y))
		end
		mix(z.cold and 1 or 0)
		if z.red_heat then
			mix(1)
		end
		mix(q(z.freeze_value))
		mix(q(z.freeze_cap))
		mix(z.charmed and 1 or 0)
		mix(q(z.armor_hp))
		mix(q(z.armor2_hp))
		if z.bucket_dropped then
			mix(1)
		end
		if z.helmet_dropped then
			mix(1)
		end
		mix(z.wave or 0)
		mix(z.flying and 1 or 0)
		if z.balloon_fall_left then mix(q(z.balloon_fall_left)) end
		if has_jackbox(z.kind) then
			mix(z.metal and 1 or 0)
			mix(q(z.jackbox_timer))
			if z.jackbox_open_left then
				mix(q(z.jackbox_open_left))
			end
			if z.jackbox_duration then
				mix(q(z.jackbox_duration))
				mix(z.jackbox_rage and 1 or 0)
			end
		end
		if z.kind == "KirovZombie" then
			mix(q(z.kirov_reload_left))
			mix(q(z.kirov_idle_until))
			mix(z.kirov_throw_queued and 1 or 0)
			mix(q(z.kirov_crash_at))
			mix(z.interference or 0)
		end
		if z.kind == "MinerZombie" or z.kind == "SnowDolphinrider" then
			mix(z.underground and 1 or 0)
			mix(z.moving_right and 1 or 0)
			if z.miner_phase then
				mix(code_of(z.miner_phase))
				mix(q(z.miner_clip_time))
				mix(q(z.miner_phase_at))
			end
			if z.bite_clip_time then
				mix(q(z.bite_clip_time))
			end
		end
		if z.whale_jump then
			mix(q(z.whale_jump))
			mix(q(z.whale_jump_x))
		end
		if POGO_ZOMBIES[z.kind] then
			mix(z.metal and 1 or 0)
			mix(q(z.pogo_speed))
			mix(q(z.pogo_clip_time))
			mix(z.pogo_wait or 0)
			mix(z.pogo_paused and 1 or 0)
			mix(z.pogo_started and 1 or 0)
			if z.kind == "SuperPogoZombie" then
				mix(q(z.big_jump_left))
				mix(z.big_jump_done and 1 or 0)
				if z.big_jump_vy then
					mix(q(z.big_jump_vy))
					mix(q(z.big_jump_height))
				end
			else
				mix(z.pogo_headless and 1 or 0)
			end
		end
		if z.bungi_timer then
			mix(q(z.bungi_timer))
			mix(z.bungi_col or 0)
		end
		if z.driver_puncture_at then mix(q(z.driver_puncture_at)) end
		if z.basketballs then
			mix(z.basketballs)
			if z.catapult_puncture_at then
				mix(q(z.catapult_puncture_at))
			end
			mix(z.catapult_clip == "rest" and 1 or z.catapult_clip == "shoot" and 2
				or z.catapult_clip == "shoot2" and 3 or z.catapult_clip == "walk1" and 4 or 0)
			mix(q(z.catapult_time))
			mix(z.catapult_walk_tail and 1 or 0)
			mix(z.catapult_target and z.catapult_target.id or 0)
		end
		if Rules.trident_zombies[z.kind] then
			mix(q(z.trident_delay or -1))
			mix(q(z.trident_throw_time))
			mix(z.trident_spent and 1 or 0)
		end
		if z.kind == "ElitePaperZombie" then
			mix(q(z.scholar_roar_left))
			mix(q(z.scholar_bite_left))
			mix(z.scholar_angry and 1 or 0)
		end
		if Rules.newspaper_zombies[z.kind] then
			mix(q(z.paper_roar_left))
			mix(z.paper_angry and 1 or 0)
		end
		if z.bucket_paper_armor then mix(z.bucket_paper_armor) end
		local shot_timing = Rules.zombie_shoot_timing[z.kind]
		if shot_timing then
			mix(q(z.shoot_timer))
			mix(q(z.shoot_windup))
			if shot_timing.events then
				mix(z.shoot_burst_age ~= nil and 1 or 0)
				mix(q(z.shoot_burst_age))
				mix(q(z.shoot_blend_left))
			end
		end
		if z.kind == "IronPeaDoorZombie" then
			mix(q(z.shoot_blend_left))
			mix(z.shoot_trigger and 1 or 0)
		end
		if z.kind == "ProtalZombie" then mix(z.chrono_requests or 0) end
		if z.portal_left then
			mix(q(z.portal_left))
			mix(q(z.portal_elapsed))
		end
		if z.portal_hole_speed then mix(q(z.portal_hole_speed)) end
		if z.gatling_bursts then
			mix(q(z.gatling_speed))
			mix(q(z.bite_clip_time))
			mix(q(z.shoot_timer))
			mix(#z.gatling_bursts)
			for _, age in ipairs(z.gatling_bursts) do mix(q(age)) end
		end
		if z.kind == "SnowGunZombie" then
			mix(q(z.snow_gun_left))
			mix(q(z.snow_gun_windup))
			if z.snow_gun_windup then
				mix(q(z.snow_gun_aim_x))
				mix(q(z.snow_gun_aim_y))
			end
		end
		if z.ladder_target then
			mix(z.ladder_target.id)
			mix(q(z.ladder_left))
		end
		if z.last_ladder then
			mix(z.last_ladder)
			mix(q(z.ladder_climb_left))
		end
		if z.armored_speed then
			mix(q(z.armored_speed))
			mix(z.armored_ball_used and 1 or 0)
			mix(z.armored_ball_elapsed and q(z.armored_ball_elapsed) + 1 or 0)
			mix(z.smash_elapsed and q(z.smash_elapsed) + 1 or 0)
		elseif Rules.throwing_gargantuars[z.kind] then
			mix(z.imp_thrown and 1 or 0)
			if z.imp_throw_elapsed then
				mix(q(z.imp_throw_elapsed))
			end
			if z.smash_elapsed then
				mix(q(z.smash_elapsed))
			end
		elseif z.kind == "DrownGargantuar" then
			mix(z.trident_spent and 1 or 0)
			mix(z.trident_giant_elapsed and q(z.trident_giant_elapsed) + 1 or 0)
			mix(q(z.smash_elapsed))
		elseif z.kind == "IronGargantuar" then
			mix(z.metal and 1 or 0)
			mix(q(z.crush_duel_time))
		end
		if z.spike_contacts then
			mix(#z.spike_contacts)
			for _, id in ipairs(z.spike_contacts) do
				mix(id)
			end
		end
		if z.mini_speed then
			mix(q(z.mini_speed))
			if z.mini_passed then
				mix(#z.mini_passed)
				for _, id in ipairs(z.mini_passed) do mix(id) end
			end
		end
		if z.imp_height then
			mix(q(z.imp_height))
			mix(q(z.imp_vx))
			mix(q(z.imp_vy))
		elseif z.imp_land_left then
			mix(q(z.imp_land_left))
		end
		if z.kind == "MachineNutZombie" then
			mix(code_of(z.machine_type))
			mix(q(z.roll_ready_at))
			mix(q(z.roll_factor))
			mix(q(z.roll_boost))
			mix(z.roll_stopped and 1 or 0)
		end
		mix(z.vaulted and 1 or z.vault_blocked and 2 or 0)
		if z.pole_jump_time then
			mix(q(z.pole_jump_time))
			mix(q(z.coach_push_speed))
		end
		if z.driver_spawn_time then
			mix(q(z.driver_spawn_time))
		end
		if z.dance_timer then
			mix(q(z.dance_timer))
			mix(z.dance_walking and 1 or 0)
			for i = 1, #DANCE_OFFSETS do
				local member = z.dance_party and z.dance_party[i]
				mix(member and member.id or 0)
			end
		end
		if self.iz then
			mix(q(z.brain_bite_timer))
		end
	end
	if self.rolling_balls[1] or self.equipment[1] then
		mix(#self.rolling_balls)
		for _, ball in ipairs(self.rolling_balls) do
			mix(ball.id)
			mix(code_of(ball.kind))
			mix(ball.row)
			mix(q(ball.x))
			mix(q(ball.speed))
			mix(q(ball.life))
			mix(ball.blocks)
			for _, z in ipairs(self.zombies) do
				if ball.hit[z.id] then
					mix(z.id)
				end
			end
		end
		mix(#self.equipment)
		for _, part in ipairs(self.equipment) do
			mix(part.id)
			mix(code_of(part.kind))
			mix(part.magnet and part.magnet.id or 0)
			mix(q(part.x))
			mix(q(part.y))
			mix(q(part.ground))
			mix(q(part.vx))
			mix(q(part.vy))
			mix(q(part.life))
			mix(part.held_by or 0)
			if part.start_x then
				mix(q(part.start_x))
				mix(q(part.start_y))
			end
		end
	end
	if #self.portal_holes > 0 then
		mix(#self.portal_holes)
		for _, hole in ipairs(self.portal_holes) do
			mix(hole.row)
			mix(q(hole.x))
			mix(q(hole.y))
			mix(q(hole.damage))
			mix(q(hole.blast_at))
			for _, zombie in ipairs(self.zombies) do
				if hole.contacts[zombie] then mix(zombie.id) end
			end
			mix(0)
		end
	end
	mix(#self.projectiles)
	for _, p in ipairs(self.projectiles) do
		mix(code_of(p.kind))
		mix(p.row)
		mix(q(p.x))
		if p.flat_speed then mix(q(p.flat_speed)) end
		if p.contact_y then mix(q(p.contact_y)) end
		if p.threepeater then mix(code_of(p.threepeater)) end
		if p.iron_pea then
			mix(code_of("iron_pea"))
			mix(q(p.dmg))
		end
		if p.zombie_pea then
			mix(code_of(p.zombie_pea))
			mix(p.zombie_bullet and 1 or 0)
			mix(p.dir)
			mix(q(p.dmg))
		end
		if p.super_cherry then
			mix(p.zombie_bullet and 1 or 0)
			mix(p.dir or 0)
			mix(q(p.dmg))
		end
		if p.roof_height then
			mix(q(p.roof_height))
		end
		if p.lob_flight then
			mix(p.lob_umbrella and p.lob_umbrella.id or 0)
			mix(p.lob_large_corn and 1 or 0)
			if p.arc_target then
				mix(q(p.arc_target.x))
				mix(q(p.arc_target.y))
			else
				mix(q(p.dmg))
			end
			mix(q(p.y))
			mix(q(p.lob_vx))
			mix(q(p.lob_vy))
			mix(p.lob_hit_count or 0)
			if p.portal_melon then mix(p.melon_pot and 2 or 1) end
			if p.portal_corn then mix(q(p.dmg)) end
			if p.lob_hits then
				for _, zombie in ipairs(self.zombies) do
					if p.lob_hits[zombie.id] then mix(zombie.id) end
				end
			end
		end
		if p.lob_relayed then
			mix(q(p.dmg))
		end
		if Rules.basketball.boxes[p.kind] then
			mix(q(p.reflect_wait))
			mix(q(p.y))
			mix(q(p.vx))
			mix(q(p.vy))
		end
		if p.kind == "trident" then
			mix(q(p.trident_age))
			mix(p.trident_cold and 1 or 0)
			mix(q(p.y))
			mix(q(p.vx))
			mix(q(p.vy))
			mix(q(p.gravity))
			mix(p.trident_target and not p.trident_target._removed and p.trident_target.id or 0)
			mix(p.trident_landed and 1 or 0)
		elseif p.kind == "snowball" then
			mix(q(p.y))
			mix(q(p.vx))
			mix(q(p.vy))
		elseif p.kind == "armored_ball" then
			mix(q(p.y))
			mix(q(p.vy))
		end
		if p.cattail_target then
			mix(p.cattail_target.id)
			mix(q(p.y))
		end
		if p.kind == "cannon" then
			mix(p.cannon_ascent_steps)
			mix(q(p.y))
			mix(q(p.arc_target.x))
			mix(q(p.arc_target.y))
		elseif p.arc_target then
			mix(p.arc_target.id)
			mix(q(p.progress))
			mix(q(p.travel))
			if p.kind == "melon" or p.kind == "cabbage" or p.kind == "gold_bomb" then
				mix(q(p.arc_target.x))
				mix(q(p.arc_target.y))
				if p.kind == "melon" then
					mix(p.melon_pot and 1 or 0)
					if p.winter_melon then mix(1) end
				end
			end
			if self.money then
				mix(p.execution or 0)
				mix(p.coin_value or 0)
			end
		end
		if p.magnetic then
			mix(1)
		end
		if p.kind == "firepea" then
			mix(q(p.dmg))
		end
		if p.kind == "three_spike" then
			mix(q(p.y))
			for _, zombie in ipairs(self.zombies) do
				if p.hits[zombie.id] then mix(zombie.id) end
			end
		end
		if p.kind == "cactus" then
			mix(q(p.dmg))
			mix(p.air_only and 1 or 0)
			mix(p.pierce_left or -1)
		end
		if p.kind == "star" or p.radial then
			mix(q(p.y))
			mix(q(p.vx))
			mix(q(p.vy))
			if p.iron_star then mix(1) end
			if p.star_weapon then mix(code_of(p.star_weapon)) end
			if p.star_flight then mix(1) end
		end
		if p.kind == "sun_pea" or p.sun_on_hit then
			mix(p.sun_on_hit and 1 or 0)
		end
		if p.rebound then
			mix(p.dir or 1)
		end
		if p.end_x then
			mix(q(p.end_x))
		end
		if p.threepeater_y then
			mix(q(p.threepeater_y))
		end
	end
	if #self.kirov_bombs > 0 then
		mix(#self.kirov_bombs)
		for _, bomb in ipairs(self.kirov_bombs) do
			mix(q(bomb.x))
			mix(q(bomb.y))
			mix(bomb.row)
			mix(q(bomb.time))
			mix(bomb.charmed and 1 or 0)
		end
	end
	mix(#self.suns)
	for _, s in ipairs(self.suns) do
		mix(q(s.x))
		mix(q(s.y))
		if s.auto_scale then
			mix(q(s.auto_scale))
			mix(q(s.vx))
			mix(q(s.vy))
			mix(q(s.ty))
			mix(s.value)
		end
		if self.money then
			mix(s.coin and s.value or 0)
			if s.fly_speed then mix(q(s.fly_speed)) end
		end
		if self.iz then
			mix(s.value)
			mix(s.iz_drop and 1 or 0)
		end
	end
	mix(#self.mowers)
	for _, m in ipairs(self.mowers) do
		mix(q(m.x))
		mix(m.active and 2 or m.used and 1 or 0)
		if m.started_wave ~= nil then
			mix(m.started_wave)
		end
	end
	mix(self.brains or 0)
	if self.iz then
		for _, hp in ipairs(self.brain_hp) do
			mix(q(hp))
		end
	end
	return h
end

function World:tick(dt)
	if self.state ~= "playing" then
		return
	end
	if self.god and self.god:blocks_tick() then
		return
	end
	self.events = {}
	self.time = self.time + dt
	if self.god then
		self.god:update(dt)
	end

	local slots = self.level.card_slots
	for kind, cd in pairs(self.cooldowns) do
		if cd > 0 then
			cd = math.max(0, cd - dt)
			local slot = slots and slots[kind]
			if cd < 1e-9 and slot and (slot.initial_cd
				or self.level.adventure and Rules.adventure_card_cooldown[slot.kind]) then
				cd = 0
			end
			self.cooldowns[kind] = cd
		end
	end
	if self.glove_timer > 0 then
		local left = self.glove_timer - dt
		self.glove_timer = left > 1e-9 and left or 0
	end
	if self.fertilizer_due and self.time >= self.fertilizer_due - 1e-9 then
		if self.level.fertilizer_on_field then
			local board = self.board
			-- 用项目的草坪左侧留白放置道具，使屋顶和泳池上的袋子都可以点到。
			self:spawn_fertilizer(math.max(54, board.left - 0.6 * board.cw), board.top + 0.4 * board.ch)
		else
			self.fertilizer_stock = self.fertilizer_stock + 1
		end
		self.fertilizer_due = self.fertilizer_due + self.level.fertilizer_interval
	end
	self:update_features(dt)

	-- 夜间、传送带与 IZ 跳过普通天降阳光。
	if not self.board.nightTint and not self.conveyor and not self.iz then
		self.sun_timer = self.sun_timer - dt
		-- 经典冒险的计时严格小于零才触发。
		local threshold = self.level.adventure and -1e-9 or 0
		if self.sun_timer <= threshold then
			self.sun_timer = Rules.sky_sun_interval
			self:spawn_sky_sun()
		end
	end

	local capacity = self.conveyor and self.level.conveyor.capacity
	-- 满带时暂停发卡倒计时，取走一张后继续计时。
	if self.conveyor and not (self.level.adventure and capacity and #self.conveyor.items >= capacity) then
		self.conveyor.timer = self.conveyor.timer - dt
		if self.conveyor.timer <= 1e-9 then
			self.conveyor.timer = self.conveyor.interval
			self:conveyor_add()
		end
	end

	self:update_waves(dt)
	if self.grave_rise then
		self:finish_grave_rise()
	end
	-- 原版先将同帧生成的僵尸全部登记进棋盘，再执行入场回调。
	if self.bucket_paper_starts then
		for _, source in ipairs(self.bucket_paper_starts) do
			if source.state ~= "die" then
				self:reinforce_bucket_paper_row(source.row, Rules.bucket_paper.initial_armor)
			end
		end
		self.bucket_paper_starts = nil
	end
	-- 先更新已离地的刚体。动画在本帧击飞的僵尸和新投出的弹从下一物理步开始推进。
	local physics_steps = self:step_zombie_physics(dt)
	local first_plant_spawn = self.next_id
	self:update_plants(dt, physics_steps)
	self:update_projectiles(dt, first_plant_spawn)
	if self.portal_holes[1] then self:update_portal_holes() end
	self:update_furnace_heals()
	self:update_kirov_bombs(dt)
	self:update_zombies(dt, physics_steps)
	if self.lava_due and self.time >= self.lava_due - 1e-9 then self:update_lava() end
	self:update_bowling(dt)
	if self.hammer_strike and self.state == "playing" and self.time + 1e-9 >= self.hammer_strike.at then
		self:resolve_hammer()
	end
	if self.fog then
		Fog.update(self.fog, self.plants, self.time, dt)
	end
	self:update_suns(dt)
	for _ = 1, physics_steps do
		self:update_mowers()
		if self.state == "lost" then break end
	end

	-- 自动拾取：每帧收走场上当前阳光。倒序删除，collect 自己会从表里移除。
	if self.auto_sun then
		for i = #self.suns, 1, -1 do
			local sun = self.suns[i]
			if not sun.iz_drop then
				self:collect(sun)
			end
		end
	end

	if self.state == "playing" then
		if self.iz then
			-- IZ：吃掉所有脑子就赢；没阳光且场上没僵尸就输（已经打不下去了）
			if self.brains >= self.brain_total then
				self.state = "won"
				emit(self, { type = "win" })
			elseif #self.zombies == 0 and #self.suns == 0 and self.sun < self.iz_min_cost then
				self.state = "lost"
				emit(self, { type = "lose" })
			end
		elseif not self.god and self.next_wave > #self.level.waves
			and self:alive_zombies(true) == 0 and #self.kirov_bombs == 0 and not self.grave_rise then
			self.state = "won"
			emit(self, { type = "win" })
		end
	end
	if self.god and self.state == "playing" then
		self.god:check_end()
	end
end

function World:god_damage_zombie(zombie, amount, reason)
	return damage_zombie(self, zombie, amount, reason or "god_fire", true)
end

function World:god_damage_plant(plant, amount, reason)
	damage_plant(self, plant, amount, reason or "god_fire")
	if plant.hp <= 0 and not plant._removed then
		self:remove_plant(plant, reason or "god_fire")
	end
	return plant._removed or plant.hp <= 0
end

return World
