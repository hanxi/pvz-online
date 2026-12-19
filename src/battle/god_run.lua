-- 「诸神：进化」局内运行状态：波次/位面、奖励窗口、品质保底、护盾/复活、战术与结算。
-- 挂在 World.god 上；所有随机都走 World.rng，保证可回放。
local God = require "src.modes.god"
local Save = require "src.save"

local GodRun = {}
GodRun.__index = GodRun

local GOD_ATTACK = {
	PeaShooter = 200,
	CherryGatling = 400,
	UltimateGatling = 600,
	UltimateMinigun = 1800,
	UltimateStarTorch = 1800,
}

-- 植物专属词条：力量/速度走品质倍率（1/2/3/5），其余专属词条按图鉴 buff 生成。
local PLANT_BUFF_INFO = {
	DamageBuff = { title = "力量", key = "DamageBuff", base = 0.30, max = 1000, global = true },
	SpeedBuff = { title = "速度", key = "SpeedBuff", base = 0.20, max = 50, global = true },
	["UltimateGatling+UniqueUpgrade"] = { title = "弹道", key = "UltimateGatling+弹道", max = 10,
		quality = "gold", desc = "究极樱桃射手每次攻击额外发射1发子弹" },
	["UltimateGatling+SuperForceUpgrade"] = { title = "质变：力量", key = "UltimateGatling+SuperForceUpgrade",
		max = 1, quality = "iridescent", meta = true,
		desc = "力大砖飞：究极樱桃射手的爆炸伤害变为3倍（限同一株选一种质变）" },
	["UltimateGatling+CherryCurse"] = { title = "诅咒·争强好胜", key = "UltimateGatling+CherryCurse",
		max = 1, quality = "curse",
		desc = "究极樱桃射手子弹伤害降低50%，累计造成3亿伤害后反转诅咒" },
}

local ZOMBIE_POOL = {
	"NormalZombie", "ConeZombie", "BucketZombie", "DoorZombie",
	"PaperZombie", "FootballZombie", "PolevaulterZombie", "JacksonZombie",
}

-- 超质变四种：每次 0.01% 判定后从尚未获得的条目里抽取一条。
local SUPER_UPGRADES = {
	{ key = "super_corrupt", id = "SuperUpgrade:超质变：腐化:0" },
	{ key = "super_step", id = "SuperUpgrade:超质变：步步高升:0" },
	{ key = "super_hope", id = "SuperUpgrade:超质变：力量会给予希望:0" },
	{ key = "super_cannon", id = "SuperUpgrade:超质变：神秘大炮:0" },
}

local TREASURE_LUCK = { [1] = 500, [2] = 1000, [3] = 1500 }
local TREASURE_MULT = { [1] = 2, [2] = 3, [3] = 4 }

-- 明月满阶月华只秒杀普通僵尸（含基础防具变体），不秒领袖。
local NORMAL_ZOMBIE = {
	NormalZombie = true, ConeZombie = true, BucketZombie = true, DoorZombie = true,
	PaperZombie = true, FootballZombie = true, PolevaulterZombie = true, JacksonZombie = true,
}
local function Rules_normal_zombie(kind)
	return NORMAL_ZOMBIE[kind] == true
end

local MAP_SCENES = {
	[0] = "NormalBeach",
	[1] = "Night",
	[31] = "Day",
	[41] = "Day",
	[42] = "Night",
	[43] = "NormalBeach",
	[46] = "LavaBeach",
}

local BOSS_HP = {
	UltimateFootballDrownBoss = 9000000,
	HorseBoss = 9000000,
	UltimateHorse2 = 9000000,
	ZombieBoss = 9000000,
	JeanBoss = 9000000,
	FootballBoss = 9000000,
	JacksonDriverBoss = 9000000,
	SnowBoss = 9000000,
	DrownBoss = 9000000,
	ZombieBoss2 = 63000000,
}

local function plant_name(name)
	local st = God.plant_stat(name)
	return (st and st.name) or name
end

function GodRun.new(world, cfg)
	cfg = cfg or {}
	local self = setmetatable({}, GodRun)
	self.world = world
	self.difficulty = cfg.difficulty or "easy"
	self.process = cfg.process or "god"
	self.hell = cfg.hell == true
	self.endless = (not self.hell) and (self.process == "endless")
	self.starter = cfg.starter or "Peashooter"
	self.diff = God.DIFFICULTY[self.difficulty] or God.DIFFICULTY.easy
	self.luck = 0
	self.luck_cap = 300
	self.refresh = self.diff.refresh
	self.shield_total = 0
	self.standard_ms = 3000
	self.add_damage = 0
	self.add_speed = 0
	self.plane = 1
	self.wave = 0
	self.wave_interval = cfg.wave_interval or 4
	self.first_delay = cfg.first_delay or 2
	self.wave_timer = self.first_delay
	self.started = false
	self.finished = false
	self.menu = nil
	self.pending = {}
	self.tactics = {}
	self.flags = {}
	self.buff_counts = {}
	self.meta_buff = {}
	self.experts_gained = {}
	self.quality = { drought = 0 }
	self.fire_level = 0
	self.fire_cd = 0
	self.stump_tier = 0
	self.stump_count = 0
	self.trade = false
	self.super_step = false
	self.nerve_unstable = false
	self.heavy_debt = false
	self.crush_protect = false
	self.explosion_protect = false
	self.shield_regen = false
	self.total_damage = 0
	self.cherry_type_damage = 0
	self.cherry_curse = false
	self.cherry_curse_start = 0
	self.cherry_curse_reversed = false
	self.curse_timer = 1
	self.big_brick = false
	-- 战术组等级（0 未获得；1..4 对应图鉴层级）。
	self.hardening = 0
	self.omni = 0
	self.iron_guard = 0
	self.treasure = 0
	self.sun_reactor = 0
	self.moon_reactor = 0
	self.thunder = 0
	self.prism = 0
	self.split_air = 0
	self.war_hammer = 0
	-- 词条与试炼带来的全局修正。
	self.just_defense = false
	self.hp_mult = 1
	self.crit_chance = 0
	self.crit_damage = 0
	self.cannon_bonus = false
	self.corrupt = false
	self.super_taken = {}
	self.treasure_wave = nil
	self.trial_break_wave = nil
	self.pending_bonus = nil
	-- 战术实体计时器。
	self.stumps = {}
	self.stump_spawned = 0
	self.sun_reactor_timer = 0
	self.moon_reactor_timer = 0
	self.thunder_cycle = 0
	self.thunder_timer = 0
	self.prism_timer = 0
	self.mecha_timer = 0
	self.mecha_attacks = 0
	self.hammer_zones = {}
	self.endless_paid_round = 0
	self.map_id = self:map_for_plane(1)
	self.finish_coins = 0
	self.finish_reason = nil
	self.pending_clear = nil
	world.mowers = {}
	self:sync_level()
	return self
end

function GodRun:plane_list()
	if self.hell then
		return { [1] = { map = 0, boss = "HorseBoss" }, [2] = { map = 1, boss = "ZombieBoss" },
			[3] = { map = 41, boss = "ZombieBoss2" } }
	end
	if self.endless then
		local out = {}
		for i = 1, 64 do
			if i == 1 then
				out[i] = { map = 0, boss = "HorseBoss" }
			elseif i == 2 then
				out[i] = { map = 1, boss = "ZombieBoss" }
			else
				out[i] = { map = 43, boss = "JacksonDriverBoss" }
			end
		end
		return out
	end
	local proc = God.PROCESS[self.process] or God.PROCESS.god
	local out = {}
	for i = 1, #(proc.bosses or {}) do
		out[i] = { map = (proc.matches or {})[i] or 0, boss = proc.bosses[i] }
	end
	return out
end

function GodRun:map_for_plane(plane)
	local list = self:plane_list()
	local entry = list[plane] or list[#list]
	return entry and entry.map or 0
end

function GodRun:boss_for_plane(plane)
	local list = self:plane_list()
	local entry = list[plane] or list[#list]
	return entry and entry.boss or "HorseBoss"
end

function GodRun:total_planes()
	if self.endless then
		return math.huge
	end
	return #self:plane_list()
end

function GodRun:sync_level()
	local level = self.world.level
	level.hp_mult = self.diff.hp_mult * (1 + 0.35 * (self.plane - 1))
	level.speed_mult = 1
	self.map_id = self:map_for_plane(self.plane)
	if level.god then
		level.god.map = self.map_id
	end
end

function GodRun:blocks_tick()
	return self.menu ~= nil or self.paused == true
end

-- 开局：开场动画结束后直接创建首株（左上格，1 基 1,1）。
function GodRun:begin()
	if self.started then return false end
	self.started = true
	self:create_plant(God.unit_id(self.starter), 1, 1)
	self:sync_level()
	return true
end

function GodRun:owned_count()
	local n = 0
	for _, p in ipairs(self.world.plants) do
		if p.god_slot and not p._removed then
			n = n + 1
		end
	end
	return n + #self.pending
end

function GodRun:owned_kinds()
	local seen, out = {}, {}
	local function add(kind)
		if kind and not seen[kind] then
			seen[kind] = true
			out[#out + 1] = kind
		end
	end
	for _, p in ipairs(self.world.plants) do
		if p.god_slot and not p._removed then add(p.kind) end
	end
	for _, p in ipairs(self.pending) do add(p.kind) end
	return out
end

function GodRun:has_live_plant(kind)
	for _, p in ipairs(self.world.plants) do
		if p.god_slot and not p._removed and p.kind == kind and p.hp > 0 then
			return p
		end
	end
	return nil
end

function GodRun:create_plant(kind, col, row)
	col = col or 1
	row = row or 1
	local ok, reason = self.world:plant(col, row, kind, "god")
	if not ok then
		return nil, reason
	end
	for i = #self.world.plants, 1, -1 do
		local p = self.world.plants[i]
		if p.kind == kind and p.god_slot and p.god_slot._new then
			p.god_slot._new = nil
			return p
		end
	end
	return true
end

-- GetNewPlant：默认落点左上格，满员/专家共用一个入口。
function GodRun:get_new_plant(kind)
	kind = God.unit_id(kind)
	return self:create_plant(kind, 1, 1)
end

function GodRun:on_plant_created(plant)
	local slot = plant.god_slot or { kind = plant.kind, words = 0, _new = true }
	slot.kind = plant.kind
	slot.alive = true
	plant.god_slot = slot
	local def = require("src.battle.rules").plants[plant.kind]
	local base_hp = math.max((def and def.hp) or 300, 1500) * (self.hp_mult or 1)
	plant.max_hp = base_hp
	plant.hp = base_hp
	plant.god_dmg = GOD_ATTACK[plant.kind] or (def and def.dmg) or 200
	plant.god_speed_mult = 1 + (self.add_speed or 0)
	if self.shield_total > 0 then
		plant.shield = (plant.shield or 0) + self.shield_total
		plant.god_shield_max = (plant.god_shield_max or 0) + self.shield_total
	end
	if plant.kind == "UltimateGatling" then
		plant.god_extra_shots = self.buff_counts["UltimateGatling+弹道"] or 0
	end
end

function GodRun:on_plant_removed(plant, reason)
	if not plant or not plant.god_slot then return end
	local slot = plant.god_slot
	slot.alive = false
	if self.upgrading then return end
	if reason == "upgrade" or reason == "shovel" or reason == "freeze" or reason == "graveyard" then
		return
	end
	if self.world.state ~= "playing" or self.finished then return end
	-- 同一实例只排一次复活。
	if slot._pending then return end
	local delay = self.standard_ms
	if self.nerve_unstable then
		delay = delay * 1.5
	end
	if delay <= 0 then delay = 1 end
	local pending = { kind = plant.kind, left = delay, total = delay, slot = slot }
	slot._pending = pending
	self.pending[#self.pending + 1] = pending
end

function GodRun:hardening_reduction()
	local tier = self.hardening or 0
	if tier >= 4 then
		return self.just_defense and 0.99 or 0.90
	elseif tier == 3 then
		return 0.60
	elseif tier == 2 then
		return 0.40
	elseif tier == 1 then
		return 0.20
	end
	return 0
end

-- 硬化满阶：生命值降低时原地发射一枚攻击力等同于自身最大生命值的豌豆子弹。
function GodRun:fire_defense_pea(plant)
	if not plant or plant._removed then return end
	local world = self.world
	local board = world.board
	local row = plant.row
	if not row or row < 1 or row > board.rows then return end
	local p = {
		id = world.next_id,
		kind = "pea",
		row = row,
		x = plant.x + board.cw * 0.25,
		end_x = plant.x + board.cw * 12,
		y = board:row_bottom(row) + board.ch * 0.35,
		dmg = plant.max_hp or 1500,
		god_source = plant.kind,
		god_plant = plant,
		art = "fx_projectiles_PeaBullet",
		hit_kind = "pea",
		dir = 1,
		flat_speed = board.cw * 0.55,
	}
	world.next_id = world.next_id + 1
	world.projectiles[#world.projectiles + 1] = p
	world.events[#world.events + 1] = { type = "shoot", x = p.x, y = p.y }
end

function GodRun:absorb_damage(plant, damage, reason)
	if not plant or damage <= 0 then return damage end
	if reason == "crush" and self.crush_protect then
		return 0
	end
	if self.explosion_protect and (reason == "jackbox" or reason == "explosion") then
		if damage > 1000 then damage = 1000 end
	end
	local reduction = self:hardening_reduction()
	if reduction > 0 then
		damage = damage * (1 - reduction)
	end
	if plant.god_invincible_until and (self.world.time or 0) < plant.god_invincible_until then
		return 0
	end
	local shield = plant.shield or 0
	if shield > 0 then
		local absorbed = math.min(shield, damage)
		plant.shield = shield - absorbed
		damage = damage - absorbed
	end
	if damage > 0 and (self.hardening or 0) >= 4 then
		self:fire_defense_pea(plant)
	end
	return damage
end

function GodRun:add_shield(amount)
	amount = math.max(0, math.floor(amount + 0.5))
	if amount <= 0 then return end
	self.shield_total = self.shield_total + amount
	for _, p in ipairs(self.world.plants) do
		if p.god_slot and not p._removed then
			p.shield = (p.shield or 0) + amount
			p.god_shield_max = (p.god_shield_max or 0) + amount
		end
	end
end

function GodRun:projectile_damage(plant, def, base, kind)
	local dmg = base
	dmg = dmg * (1 + (self.add_damage or 0))
	if plant and (self.iron_guard or 0) >= 1 and plant.col
		and plant.col >= self.world.board.cols - 3 then
		dmg = dmg * (self.iron_guard >= 2 and 2.0 or 1.3)
	end
	if plant and self.cannon_bonus and plant.kind == "UltimateExplodeCannon" then
		dmg = dmg * 7
	end
	if plant and plant.kind == "UltimateGatling" and self.cherry_curse and not self.cherry_curse_reversed then
		dmg = dmg * 0.5
	end
	if (self.crit_chance or 0) > 0 and self.world.rng(10000) <= self.crit_chance * 10000 then
		dmg = dmg * (1 + (self.crit_damage or 0))
	end
	return dmg
end

function GodRun:extra_shots(plant, kind)
	if plant and plant.kind == "UltimateGatling" then
		return plant.god_extra_shots or 0
	end
	return 0
end

function GodRun:find_source_plant(kind, zombie)
	if not kind then return nil end
	local best, best_d
	for _, p in ipairs(self.world.plants) do
		if p.god_slot and not p._removed and p.kind == kind and (p.hp or 0) > 0 then
			local d = math.abs((p.row or 0) - (zombie.row or 0)) * 100 + math.abs((p.col or 0) - 1)
			if not best or d < best_d then
				best, best_d = p, d
			end
		end
	end
	return best
end

-- 返回修正后的伤害；调用方（World.damage_zombie）用返回值结算。
function GodRun:on_zombie_damage(world, zombie, amount, reason, impact)
	if not amount or amount <= 0 then return amount end
	local plant = impact and impact.god_plant
	if not plant and impact and impact.god_source then
		plant = self:find_source_plant(impact.god_source, zombie)
	end
	-- 试炼：嫉妒（血量高于 50% 增伤，低于 50% 减伤）。
	if self.flags.trial_envy and plant then
		local max_hp = zombie.max_hp or 0
		if max_hp > 0 then
			local ratio = (zombie.hp or 0) / max_hp
			if ratio > 0.5 then
				amount = amount * 1.3
			elseif ratio < 0.5 then
				amount = amount * 0.7
			end
		end
	end
	-- 试炼：傲慢（植物在僵尸上方增伤，下方减伤；行号越大越靠上）。
	if self.flags.trial_pride and plant and plant.row and zombie.row then
		if plant.row > zombie.row then
			amount = amount * 1.3
		elseif plant.row < zombie.row then
			amount = amount * 0.7
		end
	end
	-- 铁卫满阶：3 格内造成伤害时回复生命与护盾（有上限）。
	if (self.iron_guard or 0) >= 4 and plant and plant.god_slot and not plant._removed then
		local board = world.board
		local zcol = math.floor((zombie.x - board.left) / board.cw) + 1
		if math.abs((plant.col or 1) - zcol) <= 3 and math.abs((plant.row or 1) - (zombie.row or 1)) <= 3 then
			local heal = math.max(1, math.floor(amount * 0.1))
			if plant.hp and plant.max_hp then
				plant.hp = math.min(plant.max_hp, plant.hp + heal)
			end
			local cap = plant.god_shield_max or plant.shield or 0
			plant.shield = math.min(cap, (plant.shield or 0) + heal)
		end
	end
	-- 超质变：腐化（僵尸每次受伤后，此后受到的伤害 +5%，逐次叠加）。
	if self.corrupt then
		local stacks = zombie.god_corrupt or 0
		amount = amount * (1 + 0.05 * stacks)
		zombie.god_corrupt = stacks + 1
	end
	self.total_damage = self.total_damage + amount
	if impact and impact.god_source == "UltimateGatling" then
		self.cherry_type_damage = self.cherry_type_damage + amount
	end
	return amount
end

function GodRun:cherry_explode_damage(base, kind)
	if self.big_brick and (kind == 2 or kind == 5) then
		return base + 1200
	end
	return base
end

function GodRun:curse_extra_damage()
	local diff = math.max(0, (self.total_damage or 0) - (self.cherry_type_damage or 0))
	return math.max(1, math.floor(diff * 0.000001))
end

function GodRun:curse_tick(dt)
	if not self.cherry_curse or self.cherry_curse_reversed then return end
	self.curse_timer = self.curse_timer - dt
	if self.curse_timer > 0 then return end
	self.curse_timer = self.curse_timer + 1
	if self.curse_timer <= 0 then self.curse_timer = 1 end
	if self.cherry_type_damage - self.cherry_curse_start > 300000000 then
		self.cherry_curse_reversed = true
	end
end

function GodRun:on_ultimate_gatling_fire(world, plant, add)
	if not self.cherry_curse_reversed then return end
	local dmg = self:curse_extra_damage()
	local board = world.board
	for row = 1, board.rows do
		add(row, { x = board.left, dmg = dmg, god_raw = true, _god_extra = true })
	end
end

-- 超质变：力量会给予希望 —— 究极爆破加农炮每 8 发炮弹形成一颗爆破陨石打击全场。
function GodRun:on_explode_cannon_fire(world, plant, def)
	if not self.cannon_bonus then return end
	self.cannon_shots = (self.cannon_shots or 0) + 1
	if self.cannon_shots % 8 ~= 0 then return end
	local shell = self:projectile_damage(plant, def, (def and def.dmg) or 3600, "lob")
	local dmg = shell * 8
	for _, z in ipairs(world.zombies) do
		if self:zombie_alive(z) and not z.charmed and not z.god_stump then
			world:god_damage_zombie(z, dmg, "god_cannon_meteor")
		end
	end
	world.events[#world.events + 1] = { type = "god_cannon_meteor", dmg = dmg, shots = self.cannon_shots }
end

-- 业火伤害：500/1000 ×(1+49×波次占比)×sqrt(韧性倍率)，单精度后取整。
function GodRun:fire_damage_value(wave, max_wave, hp_mult, level)
	wave = math.max(0, tonumber(wave) or 0)
	max_wave = math.max(1, tonumber(max_wave) or 100)
	local ratio = math.max(0, math.min(1, wave / max_wave))
	local base = (level or self.fire_level or 1) >= 2 and 1000 or 500
	local v = base * (1 + 49 * ratio) * math.sqrt(tonumber(hp_mult) or 1)
	return math.floor(v + 1e-6)
end

function GodRun:fire_in_radius(world, x, y, row)
	local board = world.board
	local ux, uy = 1.35 / board.cw, board:unity_row_height() / board.ch
	local function hit(px, py)
		local dx = (px - x) * ux
		local dy = (py - y) * uy
		return dx * dx + dy * dy <= 1.0
	end
	return hit
end

function GodRun:cast_fire(x, y)
	if self.finished or self.menu or self.paused or self.world.state ~= "playing" then
		return false
	end
	if self.fire_level <= 0 or self.fire_cd > 0 then
		return false
	end
	if next(self.world.held_equipment) ~= nil then
		return false
	end
	local world = self.world
	local board = world.board
	local hp_mult = world.level.hp_mult or 1
	local dmg = self:fire_damage_value(self.wave, 100, hp_mult, self.fire_level)
	local hit = self:fire_in_radius(world, x, y)
	local killed = 0
	for _, z in ipairs(world.zombies) do
		if z.state ~= "die" and not z.charmed and hit(z.x, z.y) then
			local before = z.hp
			world:god_damage_zombie(z, dmg, "god_fire")
			if z.hp <= 0 or z.state == "die" then
				killed = killed + 1
			end
		end
	end
	local killed_words = 0
	if self.fire_level >= 4 then
		for _, p in ipairs(world.plants) do
			if p.god_slot and not p._removed and hit(p.x, p.y) then
				local was_alive = p.hp > 0 and not p._removed
				world:god_damage_plant(p, dmg, "god_fire")
				if was_alive and (p._removed or p.hp <= 0) then
					killed_words = killed_words + 1
				end
			end
		end
		if killed_words > 0 then
			local line_dmg = math.floor(dmg * (1 + killed_words) * 0.1)
			for _, z in ipairs(world.zombies) do
				if z.state ~= "die" and not z.charmed then
					world:god_damage_zombie(z, line_dmg, "god_fire_line")
					if z.hp <= 0 or z.state == "die" then
						killed = killed + 1
					end
				end
			end
		end
	end
	if killed_words > 0 then
		self.fire_cd = 0
	elseif killed > 0 then
		self.fire_cd = 1
	else
		self.fire_cd = 10
	end
	world.events[#world.events + 1] = { type = "god_fire", x = x, y = y, dmg = dmg }
	return true, dmg, killed
end

function GodRun:stump_tier_value()
	return self.stump_tier or 0
end

-- 木桩受击分摊：按当前木桩阶数过滤可分摊僵尸并结算。
function GodRun:damage_stumps(world, amount)
	local tier = self.stump_tier or 0
	if tier <= 0 then return nil end
	local targets = {}
	for _, z in ipairs(world.zombies) do
		if z.state ~= "die" and not z.charmed and not z.god_stump then
			targets[#targets + 1] = { zombie = z, hp = z.hp }
		end
	end
	local each = God.stump_split(amount, targets, tier)
	for _, t in ipairs(targets) do
		world:god_damage_zombie(t.zombie, t.damage, "god_stump")
	end
	return each, targets
end

-- 菜单选项所需的随机/品质 ----------------------------------------------------

function GodRun:roll(rng, n)
	return self.world.rng(n)
end

function GodRun:upgrade_options(shooting)
	local opts = {}
	for _, kind in ipairs(self:owned_kinds()) do
		local almanac = God.almanac_name(kind)
		for _, to in ipairs(God.available_upgrades(shooting, almanac)) do
			opts[#opts + 1] = {
				type = "upgrade", from = kind, to = God.unit_id(to),
				from_name = almanac, to_name = to,
				title = "升级", desc = ("将 %s 升级为 %s"):format(plant_name(almanac), plant_name(to)),
			}
		end
	end
	return opts
end

function GodRun:recruit_options(shooting)
	local owned = {}
	for _, kind in ipairs(self:owned_kinds()) do owned[God.almanac_name(kind)] = true end
	local out = {}
	for _, root in ipairs(God.INITIAL_PLANTS) do
		if not owned[root] then out[#out + 1] = root end
	end
	for _, root in ipairs(God.roots) do
		if not owned[root] and God.plant_unlocked(shooting, root) then
			local dup = false
			for _, x in ipairs(out) do if x == root then dup = true end end
			if not dup then out[#out + 1] = root end
		end
	end
	return out
end

function GodRun:other_available(shooting)
	local out = {}
	local function once(flag) return not self.flags[flag] end
	if self.luck < self.luck_cap and not self.trade then
		out[#out + 1] = { type = "other", key = "luck", title = "幸运", desc = "提高25幸运",
			quality = "default" }
	end
	out[#out + 1] = { type = "other", key = "damage", title = "伤害增幅",
		desc = "全体植物获得10%伤害增幅", quality = "default" }
	if not self.trade then
		out[#out + 1] = { type = "other", key = "invest", title = "合理投资",
			desc = "获得1次词条刷新的机会", quality = "default" }
	end
	if once("crush") then
		out[#out + 1] = { type = "protection_special", key = "crush", title = "碾压保护",
			desc = "全体植物获得抵御碾压的能力，复活后依然生效，并立即获得3000护盾",
			quality = "silver", shield = 3000 }
	end
	if once("explosion") then
		out[#out + 1] = { type = "protection_special", key = "explosion", title = "爆炸保护",
			desc = "僵尸方的小丑爆炸伤害降低至1000，并立即获得3000护盾",
			quality = "silver", shield = 3000 }
	end
	if once("shield_regen") then
		out[#out + 1] = { type = "protection_special", key = "shield_regen", title = "护盾保护",
			desc = "持有护盾的植物每秒回复0.1%护盾量的生命值，并立即获得6000护盾",
			quality = "silver", shield = 6000 }
	end
	return out
end

-- 植物专属词条候选：按已拥有形态的图鉴 buff 列表生成。
function GodRun:plant_buff_options(shooting)
	local out = {}
	local seen_global = {}
	for _, kind in ipairs(self:owned_kinds()) do
		local almanac = God.almanac_name(kind)
		local def = God.plants[almanac]
		for _, buff in ipairs((def and def.buffs) or {}) do
			local bt = buff.type
			if bt ~= "UpgradeBuff" then
				local info = PLANT_BUFF_INFO[bt]
				local is_meta = info and info.meta
					or (bt:find("Super", 1, true) ~= nil) or (buff.description or ""):sub(1, 6) == "质变"
				local skip = false
				if info and info.global then
					if seen_global[bt] then skip = true end
					seen_global[bt] = true
				end
				local max = info and info.max or (tonumber(buff.maxCount) or 0)
				if not info or max <= 0 then max = 1 end
				local count
				if info and info.global then
					count = self.buff_counts[bt] or 0
				elseif info and info.key then
					if info.key == "UltimateGatling+弹道" then
						count = self.buff_counts[info.key] or 0
					else
						count = self.flags[bt] and 1 or 0
					end
				else
					count = self.buff_counts[bt] or (self.flags[bt] and 1 or 0)
				end
				if is_meta and self.meta_buff[almanac] and self.meta_buff[almanac] ~= bt then
					skip = true
				end
				if not skip and count < max then
					local opt
					if info and info.base then
						local quality, q = self:draw_quality(self.super_step and "diamond" or nil)
						local amount = info.base * (q and q.mult or 1) * (self.super_step and 5 or 1)
						opt = {
							type = "plant_buff", plant = almanac, buff = bt, key = info.key,
							quality = quality, qmult = q and q.mult or 1, amount = amount,
							title = info.title,
							desc = ("%s获得%d%%%s"):format(plant_name(almanac),
								math.floor(amount * 100 + 0.5),
								bt == "DamageBuff" and "独立伤害增幅" or "速度增幅"),
						}
					else
						local quality = info and info.quality or "gold"
						local desc = buff.description and buff.description ~= ""
							and buff.description
							or (info and info.desc)
							or ("%s获得专属词条 %s"):format(plant_name(almanac), bt)
						if bt == "UltimateGatling+UniqueUpgrade" then
							desc = ("%s（已选 %d/%d）"):format(desc, count, max)
						end
						opt = {
							type = "plant_buff", plant = almanac, buff = bt,
							key = info and info.key or bt, max = max, meta = is_meta,
							quality = quality, title = info and info.title or bt, desc = desc,
						}
					end
					out[#out + 1] = opt
				end
			end
		end
	end
	return out
end

function GodRun:tactic_available(shooting)
	local out = {}
	local groups = {}
	for group in pairs(God.tactics_groups) do groups[#groups + 1] = group end
	table.sort(groups)
	for _, group in ipairs(groups) do
		local tiers = God.tactics_groups[group]
		local owned = self.tactics[group] or 0
		if owned < 3 then
			local entry = tiers[owned + 1]
			if entry then out[#out + 1] = { type = "tactic", entry = entry, group = group, tier = owned + 1 } end
		elseif owned == 3 then
			local entry = tiers[4]
			if entry and (shooting.unlockedTacticMaxEntries or {})[entry.id] and not self.flags[entry.id] then
				out[#out + 1] = { type = "tactic", entry = entry, group = group, tier = 4 }
			end
		end
	end
	return out
end

-- 品质抽取：接入试炼「两极分化」（非保底时白银/黄金降木头，钻石升棱彩）。
function GodRun:draw_quality(force)
	local key, q, guaranteed = God.quality_draw(function(n) return self.world.rng(n) end,
		self.luck, self.quality, force)
	if self.flags.trial_split and not guaranteed then
		if key == "silver" or key == "gold" then
			key, q = "wood", God.QUALITY.wood
		elseif key == "diamond" then
			key, q = "iridescent", God.QUALITY.iridescent
		end
	end
	return key, q, guaranteed
end

function GodRun:make_protection_option(shooting)
	local quality, q
	if self.super_step then
		quality, q = "diamond", God.QUALITY.diamond
	else
		quality, q = self:draw_quality()
	end
	local variant = false
	-- 豌豆僵尸/随机僵尸编队：本模式用标志位区分（默认普通编队）。
	if self.variant_quality then variant = true end
	local amount = God.shield_for_quality(quality, { variant = variant, super_step = self.super_step })
	return {
		type = "protection", quality = quality, qpower = q, shield = amount, variant = variant,
		title = "保护",
		desc = ("全体植物获得 %d 护盾，复活后依然生效"):format(amount),
	}
end

function GodRun:make_revive_option()
	if self.super_step then
		return { type = "revive", quality = "diamond", special = true, reduction = 0.99,
			title = "复活", desc = "复活时间降低99%" }
	end
	local quality = self:draw_quality()
	local red = God.revive_reduction(quality)
	return {
		type = "revive", quality = quality, reduction = red,
		title = "复活",
		desc = ("复活时间降低%d%%（当前标准 %.1f 秒）"):format(
			math.floor(red * 100 + 0.5), self.standard_ms / 1000),
	}
end

-- 生成候选：先登记升级/保护/复活/招募/专家，再补战术与其他词条，每页最多 5 项。
function GodRun:build_reward_options()
	local shooting = Save.shooting()
	local opts = {}
	local function add(opt)
		if #opts < 5 and opt then opts[#opts + 1] = opt end
	end
	for _, o in ipairs(self:upgrade_options(shooting)) do add(o) end
	if #opts < 5 then
		if self.world.rng(1000000) <= God.luck_chance(0.15, self.luck) * 1000000 then
			add(self:make_protection_option(shooting))
		end
		if #opts < 5 and self.world.rng(1000000) <= God.luck_chance(0.15, self.luck) * 1000000 then
			add(self:make_revive_option())
		end
	end
	if #opts < 5 and self:owned_count() < 5 and #self:recruit_options(shooting) > 0 then
		add({ type = "recruit", title = "获得新植物", desc = "从已解锁的可选植物中选一个" })
	end
	-- 专家邀请独立注册（普通招募名额检查之前），确认后仍可加植物。
	if #opts < 5 and #self:expert_candidates() > 0
		and self.world.rng(1000000) <= God.expert_chance(self.luck) * 1000000 then
		add({ type = "expert_invite", title = "专家邀请", desc = "从专家池中邀请一名专家植物",
			quality = "diamond" })
	end
	-- 超质变（0.01%）：从尚未获得的条目中抽取一条。
	if #opts < 5 and self.world.rng(1000000) <= 0.0001 * 1000000 then
		local avail = {}
		for _, s in ipairs(SUPER_UPGRADES) do
			if not self.super_taken[s.key] then
				local entry = God.entry_by_id[s.id]
				if entry then avail[#avail + 1] = { entry = entry, key = s.key } end
			end
		end
		if #avail > 0 then
			local pick = avail[self.world.rng(#avail)]
			add({ type = "super", entry = pick.entry, key = pick.key, quality = "iridescent",
				title = pick.entry.title, desc = pick.entry.description })
		end
	end
	-- 植物专属词条（力量/速度/弹道/质变/诅咒等）。
	if #opts < 5 then
		local pbuffs = self:plant_buff_options(shooting)
		if #pbuffs > 0 and self.world.rng(1000000) <= 550000 then
			add(pbuffs[self.world.rng(#pbuffs)])
		end
	end
	-- 战术与其他词条按幸运/刷新概率补位。
	if #opts < 5 then
		local tactics = self:tactic_available(shooting)
		if #tactics > 0 and self.world.rng(1000000) <= 550000 then
			local pick = tactics[self.world.rng(#tactics)]
			local e = pick.entry
			add({ type = "tactic", entry = e, group = pick.group, tier = pick.tier,
				quality = e.quality or "gold", title = e.title or e.id,
				desc = e.description or "" })
		end
	end
	if #opts < 5 then
		local others = self:other_available(shooting)
		if #others > 0 and self.world.rng(1000000) <= 550000 then
			local pick = others[self.world.rng(#others)]
			add(pick)
		end
	end
	-- 炼狱试炼：仅 hell 模式、四档波次条件出现。
	if #opts < 5 and self.hell then
		for _, id in ipairs({ "Trials:Shooting_不破不立", "Trials:Shooting_两极分化",
			"Trials:Shooting_傲慢之罚", "Trials:Shooting_嫉妒之惩" }) do
			local entry = God.entry_by_id[id]
			if entry and not self.flags[id] then
				local ok = true
				if id == "Trials:Shooting_不破不立" then
					ok = self.plane <= 1 and (self.wave == 20 or self.wave == 40
						or self.wave == 60 or self.wave == 80)
				end
				if ok and self.world.rng(1000000) <= 300000 then
					add({ type = "trial", entry = entry, quality = "curse",
						title = entry.title, desc = entry.description })
				end
			end
		end
	end
	return opts
end

function GodRun:expert_candidates()
	local out = {}
	for _, e in ipairs(God.experts) do
		local plant = e.relatedPlant or e.id
		if not self.experts_gained[plant] then out[#out + 1] = e end
	end
	return out
end

function GodRun:build_expert_options()
	local avail = self:expert_candidates()
	if #avail == 0 then return {} end
	local opts = {}
	for i = 1, 3 do
		-- 允许同屏重复；红卡以更高品质展示。
		local entry = avail[self.world.rng(#avail)]
		opts[i] = {
			type = "expert", entry = entry, plant = entry.relatedPlant or "WallNut",
			title = entry.title, desc = entry.description or "",
			quality = entry.quality or "iridescent",
		}
	end
	return opts
end

function GodRun:open_reward(reason, opts)
	opts = opts or {}
	local saved_luck = self.luck
	if reason == "lucky" then
		-- 独立炼狱：按诅咒积分临时提高本次幸运，生成后恢复；额外窗口刷新 0。
		self.luck = self.luck + (self.curse_points or 0)
	end
	if opts.keep_refresh ~= true then
		if self.trade then
			self.refresh = God.trade_refresh_limit(self.luck)
		else
			self.refresh = self.diff.refresh
		end
	end
	local options = self:build_reward_options()
	if reason == "lucky" then
		self.luck = saved_luck
	end
	local refresh = reason == "lucky" and 0 or self.refresh
	self.menu = {
		kind = "reward", reason = reason, options = options,
		refresh = refresh, can_refresh = reason ~= "lucky",
	}
	return self.menu
end

function GodRun:regenerate_reward(keep_refresh)
	local reason = self.menu and self.menu.reason or "normal"
	local options = self:build_reward_options()
	self.menu.options = options
	if not keep_refresh then
		self.refresh = self.menu.refresh
	end
end

function GodRun:refresh_menu()
	if not self.menu then return false end
	if (self.menu.refresh or 0) <= 0 then return false end
	if self.trade then
		-- 孤注一掷：刷新扣 50 幸运，预算按刷新后的实际幸运重算（ShowBuff 口径）。
		self.luck = math.max(0, self.luck - 50)
		self.menu.refresh = God.trade_refresh_limit(self.luck)
	else
		self.menu.refresh = self.menu.refresh - 1
	end
	self.refresh = self.menu.refresh
	if self.menu.kind == "reward" then
		local reason = self.menu.reason
		local saved_luck = self.luck
		if reason == "lucky" then self.luck = self.luck + (self.curse_points or 0) end
		self.menu.options = self:build_reward_options()
		if reason == "lucky" then self.luck = saved_luck end
		return true
	elseif self.menu.kind == "expert" then
		self.menu.options = self:build_expert_options()
		return true
	end
	return false
end

function GodRun:trade_adjust(quality)
	if not self.trade then return end
	local gain = 25 + math.min(100, self.luck * 0.2)
	self.luck = math.min(self.luck_cap or 300, self.luck + gain)
	local cost = 20
	if quality == "silver" then
		cost = 40
	elseif quality == "gold" then
		cost = 60
	elseif quality == "diamond" or quality == "iridescent" or quality == "curse" then
		cost = 100
	end
	self.luck = math.max(0, self.luck - cost)
end

function GodRun:apply_protection(opt)
	local amount = opt.shield or God.shield_for_quality(opt.quality or "wood",
		{ variant = opt.variant, super_step = self.super_step })
	self:add_shield(amount)
	return amount
end

function GodRun:apply_revive(opt)
	if opt.special or (self.super_step and opt.reduction == 0.99) then
		self.standard_ms = 1
	else
		local red = opt.reduction or God.revive_reduction(opt.quality or "wood")
		self.standard_ms = self.standard_ms * (1 - red)
	end
	if self.standard_ms < 1 then self.standard_ms = 1 end
	return self.standard_ms
end

function GodRun:apply_protection_special(opt)
	if opt.key == "crush" then
		self.crush_protect = true
		self.flags.crush = true
	elseif opt.key == "explosion" then
		self.explosion_protect = true
		self.flags.explosion = true
	elseif opt.key == "shield_regen" then
		self.shield_regen = true
		self.flags.shield_regen = true
	end
	self:add_shield(opt.shield or 0)
end

function GodRun:apply_plant_buff(opt)
	local bt = opt.buff
	local almanac = opt.plant
	if bt == "DamageBuff" then
		local amount = opt.amount or 0.30 * (tonumber(opt.qmult) or 1)
		self.add_damage = self.add_damage + amount
		self.buff_counts[bt] = (self.buff_counts[bt] or 0) + 1
		self.flags[bt] = true
		return amount
	elseif bt == "SpeedBuff" then
		local amount = opt.amount or 0.20 * (tonumber(opt.qmult) or 1)
		self.add_speed = self.add_speed + amount
		self.buff_counts[bt] = (self.buff_counts[bt] or 0) + 1
		self.flags[bt] = true
		-- 速度回调同步当前植株，新创建/复活的植株在 on_plant_created 中继承。
		for _, p in ipairs(self.world.plants) do
			if p.god_slot and not p._removed and p.hp > 0 then
				p.god_speed_mult = 1 + self.add_speed
			end
		end
		return amount
	elseif bt == "UltimateGatling+UniqueUpgrade" then
		local key = "UltimateGatling+弹道"
		local n = (self.buff_counts[key] or 0) + 1
		self.buff_counts[key] = n
		self.flags[bt] = true
		for _, p in ipairs(self.world.plants) do
			if p.god_slot and not p._removed and p.kind == "UltimateGatling" then
				p.god_extra_shots = n
			end
		end
		return n
	elseif bt == "UltimateGatling+SuperForceUpgrade" then
		self.big_brick = true
		self.flags[bt] = true
		self.meta_buff[almanac] = bt
		return true
	elseif bt == "UltimateGatling+CherryCurse" then
		self.cherry_curse = true
		self.cherry_curse_start = self.cherry_type_damage or 0
		self.cherry_curse_reversed = false
		self.flags[bt] = true
		return true
	end
	local count = (self.buff_counts[bt] or 0) + 1
	self.buff_counts[bt] = count
	self.flags[bt] = true
	if opt.meta then self.meta_buff[almanac] = bt end
	return count
end

function GodRun:apply_other(opt)
	if opt.key == "luck" then
		self.luck = math.min(self.luck_cap or 300, self.luck + 25)
	elseif opt.key == "damage" then
		self.add_damage = self.add_damage + 0.10
	elseif opt.key == "invest" then
		self.refresh = self.refresh + 1
		if self.menu then self.menu.refresh = self.menu.refresh + 1 end
	end
end

function GodRun:sync_plant_speed()
	local mult = 1 + (self.add_speed or 0)
	for _, p in ipairs(self.world.plants) do
		if p.god_slot and not p._removed and (p.hp or 0) > 0 then
			p.god_speed_mult = mult
		end
	end
end

function GodRun:kill_all_plants()
	local list = {}
	for i, p in ipairs(self.world.plants) do list[i] = p end
	for _, p in ipairs(list) do
		if p.god_slot and not p._removed then
			self.world:god_damage_plant(p, (p.hp or 0) + (p.shield or 0) + 1000000, "trial")
		end
	end
end

-- 额外词条窗口：临时加幸运生成候选，关闭时再扣除幸运（交易）或不扣（宝藏）。
function GodRun:open_bonus_window(add_luck, deduct, reason)
	local saved = self.luck
	self.luck = saved + (add_luck or 0)
	local options = self:build_reward_options()
	self.luck = saved
	self.menu = {
		kind = "reward", reason = reason or "bonus", options = options,
		refresh = 0, can_refresh = false,
		bonus = { add_luck = add_luck or 0, deduct = deduct or 0 },
	}
	return self.menu
end

function GodRun:spawn_treasure_wave(tier)
	local mult = TREASURE_MULT[tier] or 2
	local world = self.world
	local board = world.board
	local pool = {}
	for _, kind in ipairs(ZOMBIE_POOL) do
		if require("src.battle.rules").zombies[kind] then pool[#pool + 1] = kind end
	end
	if #pool == 0 then pool[1] = "NormalZombie" end
	local zombies = {}
	for _ = 1, 8 do
		local row = world.rng(board.rows)
		local kind = pool[world.rng(#pool)]
		local z = world:spawn_zombie(kind, row)
		if z then
			z.hp = (z.hp or 0) * mult
			z.max_hp = (z.max_hp or 0) * mult
			z.body_max_hp = (z.body_max_hp or 0) * mult
			z.armor_hp = (z.armor_hp or 0) * mult
			z.armor2_hp = (z.armor2_hp or 0) * mult
			if z.body then z.body = z.body * mult end
			if z.armor then z.armor = z.armor * mult end
			z.god_treasure = true
			z.god_speed_mult = mult
			zombies[#zombies + 1] = z
		end
	end
	self.treasure_wave = { tier = tier, reward = TREASURE_LUCK[tier] or 500, zombies = zombies }
	world.events[#world.events + 1] = { type = "god_treasure", tier = tier, mult = mult, count = #zombies }
	return self.treasure_wave
end

-- 战术实体与周期效果 -------------------------------------------------------

function GodRun:tactic_scale()
	local plane = math.max(1, self.plane or 1)
	local hp_mult = (self.world.level and self.world.level.hp_mult) or 1
	return (1 + 0.5 * (plane - 1)) * math.sqrt(hp_mult)
end

function GodRun:spawn_stump(index)
	local world = self.world
	local board = world.board
	local row = math.min(board.rows, math.max(1, index == 1 and math.ceil(board.rows / 2) or 2))
	local col = math.max(1, board.cols - 1)
	local z = world:spawn_zombie("NormalZombie", row)
	if not z then return nil end
	z.god_stump = true
	z.god_stump_index = index
	z.hp, z.max_hp, z.body_max_hp, z.body = 100000000, 100000000, 100000000, 100000000
	z.armor_hp, z.armor2_hp, z.armor = 0, 0, 0
	z.x = board:col_center(col)
	z.y = board:row_bottom(row)
	z.col = col
	z.state = "walk"
	self.stumps[index] = z
	self.stump_spawned = math.max(self.stump_spawned or 0, index)
	world.events[#world.events + 1] = { type = "god_stump", x = z.x, y = z.y, index = index }
	return z
end

function GodRun:ensure_stumps(count)
	count = count or self.stump_count or 1
	for i = 1, count do
		if not self.stumps[i] or not self:zombie_alive(self.stumps[i]) or self.stumps[i]._removed then
			self:spawn_stump(i)
		end
	end
end

function GodRun:sun_reactor_pulse()
	local world = self.world
	local dmg = ((self.sun_reactor or 0) >= 3 and 1600 or 800) * self:tactic_scale()
	local hit = 0
	for _, z in ipairs(world.zombies) do
		if self:zombie_alive(z) and not z.charmed and not z.god_stump then
			world:god_damage_zombie(z, dmg, "god_sun_reactor")
			hit = hit + 1
		end
	end
	local meteor = 0
	if (self.sun_reactor or 0) >= 4 and hit > 0 then
		meteor = dmg * 2
		for _, z in ipairs(world.zombies) do
			if self:zombie_alive(z) and not z.charmed and not z.god_stump then
				world:god_damage_zombie(z, meteor, "god_sun_meteor")
			end
		end
	end
	world.events[#world.events + 1] = {
		type = "god_sun_reactor", x = world.board.left + world.board.cw * 1.2,
		y = world.board.top + world.board.ch * 0.6, dmg = dmg, meteor = meteor,
	}
end

function GodRun:moon_reactor_pulse()
	local world = self.world
	local board = world.board
	local heal = ((self.moon_reactor or 0) >= 2 and 1200 or 300)
	local plants = {}
	for i, p in ipairs(world.plants) do
		if p.god_slot and not p._removed and (p.hp or 0) > 0 then plants[#plants + 1] = p end
	end
	for _, p in ipairs(plants) do
		p.hp = math.min(p.max_hp or p.hp, (p.hp or 0) + heal)
	end
	if (self.moon_reactor or 0) >= 3 then
		self:add_shield(1000)
	end
	if (self.moon_reactor or 0) >= 4 then
		for _, p in ipairs(plants) do
			p.god_invincible_until = (world.time or 0) + 3
			local targets = {}
			for _, z in ipairs(world.zombies) do
				if self:zombie_alive(z) and not z.god_stump then
					local col = math.floor((z.x - board.left) / board.cw) + 1
					if math.abs(col - (p.col or 1)) <= 1 and math.abs((z.row or 1) - (p.row or 1)) <= 1
						and Rules_normal_zombie(z.kind) then
						targets[#targets + 1] = z
					end
				end
			end
			for _, z in ipairs(targets) do
				world:god_damage_zombie(z, (z.hp or 0) + (z.armor_hp or 0) + (z.armor2_hp or 0) + 1000000, "god_moonbeam")
			end
		end
	end
	world.events[#world.events + 1] = {
		type = "god_moon_reactor", x = board.left + board.cw * 1.2,
		y = board.top + board.ch * 0.6, heal = heal,
	}
end

function GodRun:thunder_strike()
	local world = self.world
	local dmg = 1000 * self:tactic_scale()
	local pool = {}
	for _, z in ipairs(world.zombies) do
		if self:zombie_alive(z) and not z.charmed and not z.god_stump then pool[#pool + 1] = z end
	end
	if #pool == 0 then return end
	for _ = 1, math.min(3, #pool) do
		local idx = world.rng(#pool)
		local z = table.remove(pool, idx)
		if z then world:god_damage_zombie(z, dmg, "god_thunder") end
	end
	world.events[#world.events + 1] = { type = "god_thunder", dmg = dmg }
end

function GodRun:prism_pulse()
	local world = self.world
	local dmg = 500 * self:tactic_scale()
	local alive = {}
	for _, z in ipairs(world.zombies) do
		if self:zombie_alive(z) and not z.charmed and not z.god_stump then alive[#alive + 1] = z end
	end
	if #alive == 0 then return end
	table.sort(alive, function(a, b) return (a.x or 0) < (b.x or 0) end)
	local level = self.prism or 1
	if level >= 4 then
		for _, z in ipairs(alive) do
			world:god_damage_zombie(z, dmg, "god_prism")
		end
		-- 折射可重复命中同一目标：最靠左的目标再吃一次折射。
		world:god_damage_zombie(alive[1], dmg, "god_prism")
		world.events[#world.events + 1] = { type = "god_prism", x = alive[1].x, y = alive[1].y, hits = #alive + 1 }
		return
	end
	local hits = 1 + (level >= 2 and 1 or 0) + (level >= 3 and 2 or 0)
	local hit = {}
	for i = 1, math.min(hits, #alive) do
		local z = alive[i]
		hit[#hit + 1] = z
		world:god_damage_zombie(z, dmg, "god_prism")
	end
	if hit[1] then
		world.events[#world.events + 1] = { type = "god_prism", x = hit[1].x, y = hit[1].y, hits = #hit }
	end
end

function GodRun:mecha_attack()
	local world = self.world
	local dmg = 300 * self:tactic_scale()
	local alive = {}
	for _, z in ipairs(world.zombies) do
		if self:zombie_alive(z) and not z.charmed and not z.god_stump then alive[#alive + 1] = z end
	end
	if #alive == 0 then return end
	table.sort(alive, function(a, b) return (a.x or 0) < (b.x or 0) end)
	self.mecha_attacks = (self.mecha_attacks or 0) + 1
	world:god_damage_zombie(alive[1], dmg, "god_mecha")
	local need = (self.split_air or 0) >= 2 and 4 or 5
	if self.mecha_attacks % need == 0 then
		local volley = 500 * self:tactic_scale()
		for i = 1, 5 do
			local z = alive[((i - 1) % #alive) + 1]
			if z and self:zombie_alive(z) then
				world:god_damage_zombie(z, volley, "god_mecha_volley")
				if (self.split_air or 0) >= 4 and self:zombie_alive(z) then
					world:god_damage_zombie(z, dmg, "god_mecha_split")
				end
			end
		end
		world.events[#world.events + 1] = { type = "god_mecha", x = alive[1].x, y = alive[1].y, volley = true }
	end
end

function GodRun:hammer_cooldown()
	local level = self.war_hammer or 0
	if level >= 3 then return 1.5 end
	if level >= 1 then return 3 end
	return 60
end

function GodRun:hammer_radius()
	if (self.war_hammer or 0) >= 2 then return 1.25 end
	return 0.5
end

function GodRun:hammer_damage(amount)
	if (self.war_hammer or 0) >= 1 then return amount * 0.5 end
	return amount
end

function GodRun:on_hammer_hit(x, y)
	if (self.war_hammer or 0) >= 4 then
		self.hammer_zones[#self.hammer_zones + 1] = { x = x, y = y, left = 3, timer = 0 }
		self.world.events[#self.world.events + 1] = { type = "god_big_hammer", x = x, y = y }
	end
end

function GodRun:update_tactics(dt)
	local world = self.world
	local board = world.board
	-- 木桩秒杀接触到的魅惑僵尸。
	for _, s in pairs(self.stumps) do
		if s and self:zombie_alive(s) and not s._removed then
			for _, z in ipairs(world.zombies) do
				if z.charmed and self:zombie_alive(z) and z.row == s.row
					and math.abs((z.x or 0) - (s.x or 0)) <= board.cw * 0.6 then
					world:god_damage_zombie(z, (z.hp or 0) + (z.armor_hp or 0) + (z.armor2_hp or 0) + 1000000,
						"god_stump")
				end
			end
		end
	end
	if (self.sun_reactor or 0) > 0 then
		self.sun_reactor_timer = (self.sun_reactor_timer or 0) - dt
		if self.sun_reactor_timer <= 0 then
			self.sun_reactor_timer = (self.sun_reactor >= 2 and 2 or 4)
			self:sun_reactor_pulse()
		end
	end
	if (self.moon_reactor or 0) > 0 then
		self.moon_reactor_timer = (self.moon_reactor_timer or 0) - dt
		if self.moon_reactor_timer <= 0 then
			self.moon_reactor_timer = 4
			self:moon_reactor_pulse()
		end
	end
	if (self.thunder or 0) > 0 then
		local dur = self.thunder >= 2 and 8 or 4
		local cycle = dur + 4
		self.thunder_cycle = ((self.thunder_cycle or 0) + dt) % cycle
		local active = self.thunder >= 4 or self.thunder_cycle < dur
		if active then
			self.thunder_timer = (self.thunder_timer or 0) - dt
			if self.thunder_timer <= 0 then
				self.thunder_timer = self.thunder >= 3 and 0.5 or 1
				self:thunder_strike()
			end
		else
			self.thunder_timer = 0
		end
	end
	if (self.prism or 0) > 0 then
		self.prism_timer = (self.prism_timer or 0) - dt
		if self.prism_timer <= 0 then
			self.prism_timer = 1.5
			self:prism_pulse()
		end
	end
	if (self.split_air or 0) > 0 then
		self.mecha_timer = (self.mecha_timer or 0) - dt
		if self.mecha_timer <= 0 then
			self.mecha_timer = self.split_air >= 3 and 0.6 or 1.0
			self:mecha_attack()
		end
	end
	if #self.hammer_zones > 0 then
		for i = #self.hammer_zones, 1, -1 do
			local zone = self.hammer_zones[i]
			zone.left = zone.left - dt
			zone.timer = zone.timer - dt
			if zone.timer <= 0 and zone.left > 0 then
				zone.timer = 0.5
				local dmg = 500 * self:tactic_scale()
				local radius = self:hammer_radius()
				for _, z in ipairs(world.zombies) do
					if self:zombie_alive(z) and not z.god_stump then
						local d2 = world:zombie_body_distance_sq(zone.x, zone.y, z)
						if d2 and d2 <= radius * radius then
							world:god_damage_zombie(z, dmg, "god_big_hammer")
						end
					end
				end
			end
			if zone.left <= 0 then table.remove(self.hammer_zones, i) end
		end
	end
end

-- 规则层尚未收录的超质变植物：用图鉴/统计兜底，至少保证能落地。
function GodRun:grant_super_plant(kind)
	local Rules = require "src.battle.rules"
	if not Rules.plants[kind] then
		-- 规则层尚未收录的超质变植物：用图鉴/统计兜底，至少保证能落地。
		local st = God.plant_stat(kind)
		local hp = (st and (st.hp or st.maxHealth)) or 1500
		local dmg = (st and (st.dmg or st.attackDamage)) or 200
		local interval = (st and (st.interval or st.attackInterval)) or 1.5
		local art = (st and st.art) or {}
		Rules.plants[kind] = {
			id = kind, name = (st and st.name) or kind,
			cost = (st and st.cost) or 0, cd = (st and st.cd) or 0,
			hp = hp, dmg = dmg, interval = interval, produce = (st and st.produce) or 0,
			layer = (st and st.layer) or "Default", tags = {},
			categories = (st and st.categories) or {},
			planting = (st and st.planting) or { "草坪" }, kinds = (st and st.kinds) or {},
			bodySize = (st and st.bodySize) or "标准", desc = (st and st.desc) or "",
			art = { rig = art.rig or kind, portrait = art.portrait or kind },
		}
	end
	return self:get_new_plant(kind)
end

function GodRun:apply_tactic(entry)
	local group, tier = entry.group, tonumber(entry.tier) or 1
	self.tactics[group] = tier
	self.flags[entry.id] = true
	if group == "木桩" then
		self.stump_tier = tier
		self.stump_count = tier >= 3 and 2 or 1
		self:ensure_stumps(self.stump_count)
		if tier >= 4 then self.flags[entry.id] = true end
	elseif group == "业火" then
		self.fire_level = tier
	elseif group == "交易" then
		if tier >= 4 then
			self.trade = true
			self.luck = 250
			self.luck_cap = (self.luck_cap or 300) * 3
			self.refresh = 5
			if self.menu then self.menu.refresh = 5 end
		else
			self.pending_bonus = { add_luck = tier * 500, deduct = tier * 25, reason = "trade_bonus" }
		end
	elseif group == "硬化" then
		self.hardening = tier
	elseif group == "全能" then
		self.omni = tier
		if tier <= 3 then
			local g = ({ { 25, 0.10, 1, 0.10 }, { 50, 0.20, 2, 0.20 }, { 75, 0.30, 3, 0.30 } })[tier]
			self.luck = self.luck + g[1]
			self.add_damage = self.add_damage + g[2]
			self.refresh = self.refresh + g[3]
			if self.menu then self.menu.refresh = (self.menu.refresh or 0) + g[3] end
			self.standard_ms = math.max(1, self.standard_ms * (1 - g[4]))
		else
			self.hp_mult = 6
			for _, p in ipairs(self.world.plants) do
				if p.god_slot and not p._removed then
					p.max_hp = (p.max_hp or 0) * 6
					p.hp = p.max_hp
				end
			end
			self.add_damage = self.add_damage + 3.0
			self.add_speed = self.add_speed + 2.0
			self:sync_plant_speed()
			self.crit_chance = 0.6
			self.crit_damage = 1.5
		end
	elseif group == "铁卫" then
		self.iron_guard = tier
		if tier == 3 then
			if not self.crush_protect then
				self.crush_protect = true
				self.flags.crush = true
			end
			if not self.explosion_protect then
				self.explosion_protect = true
				self.flags.explosion = true
			end
			self:add_shield(25000)
		end
	elseif group == "宝藏" then
		self.treasure = tier
		if tier <= 3 then
			self:spawn_treasure_wave(tier)
		else
			local luck = self.luck or 0
			if luck < 0 then luck = -luck end
			self.luck = luck * 2
			self.luck_cap = (self.luck_cap or 300) * 2
		end
	elseif group == "烈阳" then
		self.sun_reactor = tier
	elseif group == "明月" then
		self.moon_reactor = tier
	elseif group == "天罚" then
		self.thunder = tier
	elseif group == "光棱" then
		self.prism = tier
	elseif group == "裂空" then
		self.split_air = tier
	elseif group == "战锤" then
		self.war_hammer = tier
	end
end

function GodRun:apply_trial(entry)
	local id = entry.id
	self.flags[id] = true
	if id == "Trials:Shooting_不破不立" then
		self.flags.trial_break = true
		self:kill_all_plants()
		self.add_damage = self.add_damage * 0.5
		self.add_speed = self.add_speed * 0.5
		self:sync_plant_speed()
		self.trial_break_wave = (self.wave or 0) + 20
	elseif id == "Trials:Shooting_两极分化" then
		if self.luck < 75 then self.luck = 75 end
		self.flags.trial_split = true
	elseif id == "Trials:Shooting_傲慢之罚" then
		self.flags.trial_pride = true
	elseif id == "Trials:Shooting_嫉妒之惩" then
		self.flags.trial_envy = true
	end
end

function GodRun:apply_super(opt)
	local key = opt.key
	if not key then return end
	self.super_taken[key] = true
	self.flags[key] = true
	if key == "super_step" then
		self.super_step = true
	elseif key == "super_corrupt" then
		self.corrupt = true
	elseif key == "super_hope" then
		self.cannon_bonus = true
		self:grant_super_plant("UltimateJalaNut")
		self:grant_super_plant("UltimateExplodeCannon")
	elseif key == "super_cannon" then
		self:grant_super_plant("UltimateCannon")
	end
end

function GodRun:apply_upgrade(from, to)
	from = God.unit_id(from)
	to = God.unit_id(to)
	local live = self:has_live_plant(from)
	if live then
		local col, row = live.col, live.row
		self.upgrading = true
		self.world:remove_plant(live, "upgrade")
		self.upgrading = false
		return self:create_plant(to, col, row)
	end
	for _, p in ipairs(self.pending) do
		if p.kind == from then
			p.kind = to
			if p.slot then p.slot.kind = to end
			return true
		end
	end
	return self:create_plant(to, 1, 1)
end

-- 选择奖励（index 为当前菜单项序号） ----------------------------------------
function GodRun:choose(index)
	local menu = self.menu
	if not menu then return false end
	if menu.kind == "recruit" then
		return self:choose_recruit(index)
	elseif menu.kind == "expert" then
		return self:choose_expert(index)
	end
	local opt = menu.options[index]
	if not opt then return false end
	local quality = opt.quality
	local bonus = menu.bonus
	if opt.type == "upgrade" then
		self:apply_upgrade(opt.from_name or opt.from, opt.to_name or opt.to)
	elseif opt.type == "protection" or opt.type == "protection_special" then
		if opt.type == "protection" then
			self:apply_protection(opt)
		else
			self:apply_protection_special(opt)
		end
	elseif opt.type == "revive" then
		self:apply_revive(opt)
	elseif opt.type == "plant_buff" then
		self:apply_plant_buff(opt)
	elseif opt.type == "other" then
		self:apply_other(opt)
	elseif opt.type == "tactic" then
		self:apply_tactic(opt.entry)
	elseif opt.type == "trial" then
		self:apply_trial(opt.entry)
	elseif opt.type == "super" then
		self:apply_super(opt)
	elseif opt.type == "recruit" then
		self.menu = {
			kind = "recruit", refresh = 0, can_refresh = false, bonus = bonus,
			options = self:recruit_options(Save.shooting()),
		}
		return true
	elseif opt.type == "expert_invite" then
		self.menu = {
			kind = "expert", refresh = menu.refresh, can_refresh = menu.can_refresh, bonus = bonus,
			options = self:build_expert_options(),
		}
		return true
	end
	self:trade_adjust(quality)
	if bonus and (bonus.deduct or 0) > 0 then
		self.luck = math.max(0, self.luck - bonus.deduct)
	end
	self.menu = nil
	if self.pending_bonus then
		local b = self.pending_bonus
		self.pending_bonus = nil
		self:open_bonus_window(b.add_luck, b.deduct, b.reason)
	end
	return true
end

function GodRun:choose_recruit(index)
	local menu = self.menu
	local root = type(index) == "string" and index or (menu.options[index])
	if not root then return false end
	if self:owned_count() >= 5 then return false end
	local bonus = menu.bonus
	self:get_new_plant(root)
	if bonus and (bonus.deduct or 0) > 0 then
		self.luck = math.max(0, self.luck - bonus.deduct)
	end
	self.menu = nil
	-- 招募成功后由关闭回调同波再次 ShowBuff。
	self:open_reward("recruit_followup", { keep_refresh = true })
	if self.menu then
		self.menu.refresh = menu.refresh or 0
	end
	if self.pending_bonus then
		local b = self.pending_bonus
		self.pending_bonus = nil
		self:open_bonus_window(b.add_luck, b.deduct, b.reason)
	end
	return true
end

function GodRun:choose_expert(index)
	local menu = self.menu
	local opt = type(index) == "table" and index or menu.options[index]
	if not opt then return false end
	local plant = opt.plant or (opt.entry and opt.entry.relatedPlant) or "WallNut"
	local bonus = menu.bonus
	self.experts_gained[plant] = true
	self:get_new_plant(plant)
	if bonus and (bonus.deduct or 0) > 0 then
		self.luck = math.max(0, self.luck - bonus.deduct)
	end
	self.menu = nil
	return true
end

-- 波次与位面 ---------------------------------------------------------------
function GodRun:zombie_alive(z)
	if not z or z._removed then return false end
	if z.state == "die" then return false end
	return (z.hp or 0) > 0
end

-- 4.1 出怪：按地图所属编队取「不大于当前波次的最高档位」名单。
-- wiki 档位为 1 / 5 / 10 / … / 95，名单已是替换规则生效后的最终僵尸。
function GodRun:wave_roster(number)
	local waves = God.raw and God.raw.waves
	local formations = waves and waves.formations
	if not formations then return nil end
	local key = waves.maps and waves.maps[tostring(self.map_id)] or "mixed"
	local formation = formations[key] or formations.mixed
	if not formation or not formation.waves then return nil end
	local best_at, best
	for at, list in pairs(formation.waves) do
		local wave = tonumber(at)
		if wave and wave <= number and (not best_at or wave > best_at) then
			best_at, best = wave, list
		end
	end
	return best
end

function GodRun:spawn_random_wave(number)
	local world = self.world
	local board = world.board
	local rules = require("src.battle.rules").zombies
	local pool = {}
	local roster = self:wave_roster(number)
	if roster then
		for _, kind in ipairs(roster) do
			local def = rules[kind]
			-- 缺骨架的僵尸暂不入池，避免局内出现无外观实体。
			if def and def.art and def.art.rig then pool[#pool + 1] = kind end
		end
	end
	if #pool == 0 then
		for _, kind in ipairs(ZOMBIE_POOL) do
			if rules[kind] then pool[#pool + 1] = kind end
		end
	end
	if #pool == 0 then pool[1] = "NormalZombie" end
	local count = math.min(12, 1 + math.floor(number / 3) + (number % 10 == 0 and 3 or 0))
	for _ = 1, count do
		local row = self.world.rng(board.rows)
		local kind = pool[self.world.rng(#pool)]
		self.world:spawn_zombie(kind, row)
	end
end

function GodRun:spawn_boss_kind(kind, row)
	local world = self.world
	row = row or math.min(world.board.rows, math.max(1, 3))
	local z = world:spawn_zombie(kind, row)
	if not z then return nil end
	local hp = BOSS_HP[kind] or 9000000
	z.hp = hp
	z.max_hp = hp
	z.body_max_hp = hp
	z.armor_hp = 0
	z.armor2_hp = 0
	z.armor = 0
	z.body = hp
	z.leader = true
	z.god_boss = true
	z.god_plane = self.plane
	self.boss = z
	world.events[#world.events + 1] = { type = "god_boss", kind = kind, hp = hp, plane = self.plane }
	return z
end

function GodRun:spawn_boss_for_plane()
	local kind = self:boss_for_plane(self.plane)
	return self:spawn_boss_kind(kind)
end

function GodRun:start_wave(number)
	if number > 100 or self.finished then return false end
	self.wave = number
	self.world.next_wave = number + 1
	if self.trial_break_wave and number >= self.trial_break_wave then
		self.trial_break_wave = nil
		self:kill_all_plants()
		self.add_damage = self.add_damage * 2
		self.add_speed = self.add_speed * 2
		self:sync_plant_speed()
	end
	if number >= 100 then
		self:spawn_boss_for_plane()
	else
		self:spawn_random_wave(number)
	end
	self.world.events[#self.world.events + 1] = {
		type = "god_wave", wave = number, plane = self.plane, map = self.map_id,
	}
	if self.hell and self.plane == 1 and God.HELL.extra_waves[number] then
		self:open_reward("lucky")
	elseif number % 4 == 0 then
		self:open_reward("normal")
	end
	return true
end

function GodRun:update_waves(dt)
	if self.menu or self.paused or self.finished then return end
	self.wave_timer = self.wave_timer - dt
	while self.wave_timer <= 0 and self.wave < 100 and not self.finished do
		self.wave_timer = self.wave_timer + self.wave_interval
		self:start_wave(self.wave + 1)
		if self.menu then break end
	end
end

function GodRun:advance_plane()
	local world = self.world
	if self.endless then
		local coins, paid = God.endless_round_settle(self.endless_paid_round, self.plane, self.wave)
		if coins > 0 then
			self.endless_paid_round = paid
			Save.god_award(coins)
		end
	end
	self.plane = self.plane + 1
	self.wave = 0
	self.wave_timer = self.first_delay
	self.boss = nil
	self.boss_revived = false
	self.menu = nil
	world.zombies = {}
	world.projectiles = {}
	world.next_wave = 1
	Save.god_set_max_stage(self.plane - 1)
	self:sync_level()
	local scene_key = MAP_SCENES[self.map_id] or "Day"
	local ok, Board = pcall(require, "src.core.board")
	if ok and type(Board) == "table" and Board.of then
		local board = Board.of(scene_key)
		if board then
			world.board = board
			world.level.board = board
		end
	end
	world.level.sceneKey = scene_key
	world.events[#world.events + 1] = {
		type = "god_plane", plane = self.plane, map = self.map_id, scene = scene_key,
	}
	return true
end

function GodRun:check_boss_death()
	local boss = self.boss
	if not boss then return end
	if self:zombie_alive(boss) and not boss._removed then return end
	local kind, row = boss.kind, boss.row
	self.boss = nil
	-- 白天领袖 HorseBoss 的死亡回调会移交给 AnimRevive 生成的后续形态，所有进程一致。
	if kind == "HorseBoss" and not self.boss_revived then
		self.boss_revived = true
		return self:spawn_boss_kind("UltimateHorse2", row)
	end
	self.boss_revived = false
	if self.plane < self:total_planes() then
		return self:advance_plane()
	end
	return self:finish("win")
end

function GodRun:finish(outcome)
	if self.finished then return self.finish_coins end
	self.finished = true
	self.finish_reason = outcome
	self.menu = nil
	if outcome == "win" then
		self.pending_clear = {
			difficulty = self.hell and "hell" or self.difficulty,
			process = self.hell and "god" or self.process,
			hell = self.hell,
		}
	end
	local coins
	if outcome == "win" then
		if self.endless or (God.PROCESS[self.process] and God.PROCESS[self.process].endless) then
			coins = 0
		else
			coins = God.settle(self.process, self.plane, self.wave, "win", { hell = self.hell })
		end
	elseif outcome == "lose" then
		coins = God.settle(self.process, self.plane, self.wave, "lose",
			{ hell = self.hell, endless = self.endless })
	else
		coins = 0
	end
	self.finish_coins = coins
	if coins > 0 then
		Save.god_award(coins)
	end
	if outcome == "win" then
		self.world.state = "won"
		self.world.events[#self.world.events + 1] = {
			type = "god_finish", outcome = "win", coins = coins, wave = self.wave, plane = self.plane,
		}
	else
		self.world.state = "lost"
		self.world.events[#self.world.events + 1] = {
			type = "god_finish", outcome = "lose", coins = coins, wave = self.wave, plane = self.plane,
		}
	end
	return coins
end

function GodRun:claim_trophy()
	if not self.pending_clear then return false end
	local c = self.pending_clear
	self.pending_clear = nil
	return Save.god_record_clear(c.difficulty, c.process)
end

function GodRun:check_end()
	if self.finished or self.menu then return end
	local world = self.world
	if world.state ~= "playing" then return end
	for _, z in ipairs(world.zombies) do
		if self:zombie_alive(z) and not z.charmed and not z.god_stump then
			local board = world.board
			local left = board.left or board.x
			if z.x <= left - board.cw * 0.5 then
				self:finish("lose")
				return
			end
		end
	end
	if self.boss then
		self:check_boss_death()
	end
end

function GodRun:update(dt)
	if self.finished then return end
	local world = self.world
	if self.treasure_wave then
		local alive = 0
		for _, z in ipairs(self.treasure_wave.zombies) do
			if self:zombie_alive(z) and not z._removed then alive = alive + 1 end
		end
		if alive == 0 then
			local reward = self.treasure_wave.reward
			self.treasure_wave = nil
			self:open_bonus_window(reward, 0, "treasure")
		end
	end
	self:update_tactics(dt)
	-- 复活等待按游戏时间推进；奖励窗暂停时 World:tick 根本不进来。
	for i = #self.pending, 1, -1 do
		local p = self.pending[i]
		p.left = p.left - dt * 1000
		if p.left <= 0 then
			table.remove(self.pending, i)
			if p.slot then p.slot._pending = nil end
			self:downed_create(p.kind)
		end
	end
	if self.fire_level > 0 and self.fire_cd > 0 then
		local speed = self.fire_level >= 3 and 2 or 1
		self.fire_cd = math.max(0, self.fire_cd - dt * speed)
	end
	if self.shield_regen then
		for _, p in ipairs(world.plants) do
			if p.god_slot and not p._removed and p.hp > 0 and p.hp < p.max_hp and (p.shield or 0) > 0 then
				p.hp = math.min(p.max_hp, p.hp + p.shield * 0.001 * dt)
			end
		end
	end
	self:curse_tick(dt)
	self:check_end()
end

function GodRun:downed_create(kind)
	local p = self:create_plant(kind, 1, 1)
	if self.heavy_debt then
		self.standard_ms = self.standard_ms + 500
	end
	return p
end

return GodRun
