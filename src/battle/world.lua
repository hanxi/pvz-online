-- 战斗世界：固定步进的纯逻辑层（禁止 require soluna）。
-- 关卡 = 初始阳光 + 卡组 + 波次 + 场景棋盘；World 负责植物/僵尸/子弹/阳光/割草机与胜负。
-- 棋盘几何全部走 self.board（src/core/board.lua 的场景实例），不再引用 Grid 常量。
-- 两种玩法共用同一个 World：
--   mode=level  玩家种植物、僵尸按波次来
--   mode=iz     玩家花阳光放僵尸、防守植物是预置的（我是僵尸 92 关）
local Rules = require "src.battle.rules"
local Board = require "src.core.board"

-- 未在 Rules.plants[kind].muzzle 里声明的射手，退回到豌豆射手的嘴管开口位置
local MUZZLE_FALLBACK = { x = 40, y = -94 }

local World = {}
World.__index = World

local function emit(self, ev)
	self.events[#self.events + 1] = ev
end

-- IZ 关吃掉一棵植物给多少阳光。
-- 客户端字段 dropSunPerPlant 几乎全是 0（少数关卡自定义），为 0 时按植物售价的一半
-- 结算并保底 25：向日葵类便宜但产出多、射手类贵但给得多，和客户端tips
-- 「吃掉向日葵/双子向日葵可以获取额外阳光」方向一致，也不会让高价值植物直接送超额阳光。
-- PVZ_IZ_DROP_FACTOR 仅用于调平衡时扫描参数，不参与常规玩法。
local IZ_DROP_FACTOR = math.max(0, tonumber(os.getenv("PVZ_IZ_DROP_FACTOR") or "") or 0.5)

local function iz_plant_sun(level, kind)
	local custom = level.dropSunPerPlant or 0
	if custom > 0 then
		return custom
	end
	local def = Rules.plants[kind]
	local cost = def and def.cost or 50
	return math.max(25, math.floor(cost * IZ_DROP_FACTOR + 0.5))
end

local function make_rng(seed)
	local s = (seed or 20261209) % 2147483647
	if s <= 0 then
		s = s + 2147483646
	end
	return function(n)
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
		sun = level.sun or 500,
		plants = {},
		zombies = {},
		projectiles = {},
		suns = {},
		mowers = {},
		grid = {},              -- [col * 100 + row] = plant
		cooldowns = {},
		next_id = 1,
		next_wave = 1,
		state = "playing",      -- playing / won / lost
		events = {},
		sun_timer = Rules.sky_sun_interval,
		rng = make_rng(level.seed),
		stats = { planted = 0, killed = 0, sun = 0 },
	}, World)

	for row = 1, board.rows do
		self.mowers[row] = { row = row, x = board.left - 46, used = false, active = false }
	end
	for _, kind in ipairs(level.deck) do
		self.cooldowns[kind] = 0
	end
	if level.conveyor then
		self.conveyor = { timer = 1, interval = level.conveyor.interval or 5, items = {} }
	end
	for _, item in ipairs(level.pre or {}) do
		self:place_preplant(item)
	end

	-- 我是僵尸：没有割草机，防守方植物是预置的，玩家花阳光放僵尸
	if level.mode == "iz" then
		self.iz = true
		self.mowers = {}
		self.sun = level.sun or 0
		self.brains = 0
		-- 每条道尽头一个脑子（客户端 IZ 关："吃掉最左侧的所有脑子"）
		self.brain_rows = {}
		self.brain_total = board.rows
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
	return self
end

-- IZ：能不能把僵尸放到这个格子。
-- 客户端给了 redlineColumn（0 基）：红线以右才是可投放区，
-- 这就是 1-5-x 里「在右侧超级坚果上放植物僵尸」的前提。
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
		local min_col = math.max(1, (self.level.redlineColumn or 0) + 1)
		if col < min_col then
			return false, "只能放在红线右侧"
		end
	end
	if (self.cooldowns[kind] or 0) > 0 then
		return false, "冷却中"
	end
	if self.sun < (def.cost or 50) then
		return false, "阳光不足"
	end
	return true
end

-- col 可选：IZ 允许把僵尸直接放到指定格（可与格子上已有的植物重叠）
function World:place_zombie(kind, row, col)
	local ok, reason = self:can_place_zombie(kind, row, col)
	if not ok then
		return false, reason
	end
	local def = Rules.zombies[kind]
	self.sun = self.sun - (def.cost or 50)
	self.cooldowns[kind] = def.cd and def.cd > 0 and def.cd or 0.5
	local zombie = self:spawn_zombie(kind, row)
	if zombie then
		zombie.x = (col and self.board:col_center(col) + self.board.cw * 0.3) or (self.board.right - 12)
		emit(self, { type = "spawn", kind = kind, row = row, col = col })
	end
	return zombie ~= nil
end

-- 预置植物：不耗阳光、不进冷却，直接落格（IZ 与配方关大量使用）
function World:place_preplant(item)
	local def = Rules.plants[item.id]
	if not def then
		return nil
	end
	local hp = item.hp or def.hp
	local plant = {
		id = self.next_id,
		kind = item.id,
		col = item.col,
		row = item.row,
		x = self.board:col_center(item.col),
		y = self.board:row_bottom(item.row),
		hp = hp,
		max_hp = hp,
		timer = def.first or (def.interval or 0),
		anim = "idle",
		anim_timer = 0,
		fuse = def.fuse,
		pre = true,
	}
	self.next_id = self.next_id + 1
	self.plants[#self.plants + 1] = plant
	self.grid[item.col * 100 + item.row] = plant
	return plant
end

function World:cooldown_left(kind)
	return self.cooldowns[kind] or 0
end

function World:affordable(kind)
	local def = Rules.plants[kind]
	return def ~= nil and self.sun >= def.cost and (self.cooldowns[kind] or 0) <= 0
end

function World:can_plant(col, row, kind)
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
	if self.grid[col * 100 + row] then
		return false, "这里有植物了"
	end
	if self.conveyor then
		if not self:conveyor_has(kind) then
			return false, "传送带上没有这张卡"
		end
		return true
	end
	if (self.cooldowns[kind] or 0) > 0 then
		return false, "冷却中"
	end
	if self.sun < def.cost then
		return false, "阳光不足"
	end
	return true
end

-- 传送带关卡：卡不从阳光买，从带上取
function World:conveyor_has(kind)
	if not self.conveyor then
		return true
	end
	for i, item in ipairs(self.conveyor.items) do
		if item == kind then
			return i
		end
	end
	return false
end

function World:take_conveyor(kind)
	if not self.conveyor then
		return true
	end
	local idx = self:conveyor_has(kind)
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
	local list = self.level.conveyor.list
	if not list or #list == 0 then
		return
	end
	local kind = list[self.rng(#list)]
	self.conveyor.items[#self.conveyor.items + 1] = kind
end

function World:plant(col, row, kind)
	local ok, reason = self:can_plant(col, row, kind)
	if not ok then
		return false, reason
	end
	local def = Rules.plants[kind]
	if self.conveyor then
		self:take_conveyor(kind)
	else
		self.sun = self.sun - def.cost
		self.cooldowns[kind] = def.cd
	end
	local plant = {
		id = self.next_id,
		kind = kind,
		col = col,
		row = row,
		x = self.board:col_center(col),
		y = self.board:row_bottom(row),
		hp = def.hp,
		max_hp = def.hp,
		timer = def.first or (def.interval or 0),
		anim = "idle",
		anim_timer = 0,
		fuse = def.fuse,
	}
	self.next_id = self.next_id + 1
	self.plants[#self.plants + 1] = plant
	self.grid[col * 100 + row] = plant
	self.stats.planted = self.stats.planted + 1
	emit(self, { type = "plant", kind = kind, col = col, row = row })
	return true
end

function World:plant_at(col, row)
	return self.grid[col * 100 + row]
end

function World:remove_plant(plant)
	for i = #self.plants, 1, -1 do
		if self.plants[i] == plant then
			table.remove(self.plants, i)
			break
		end
	end
	if self.grid[plant.col * 100 + plant.row] == plant then
		self.grid[plant.col * 100 + plant.row] = nil
	end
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

function World:collect(sun)
	for i = #self.suns, 1, -1 do
		if self.suns[i] == sun then
			table.remove(self.suns, i)
			self.sun = self.sun + sun.value
			self.stats.sun = self.stats.sun + sun.value
			emit(self, { type = "sun_collect", x = sun.x, y = sun.y, value = sun.value })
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
		if dx * dx + dy * dy <= 46 * 46 then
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

function World:alive_zombies()
	local n = 0
	for _, z in ipairs(self.zombies) do
		if z.state ~= "die" then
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

local function find_target(self, zombie, rows)
	-- 同行的植物里，挡住僵尸去路（植物中心在僵尸左侧 30px 内）的那个
	local b = rows[zombie.row]
	if not b then
		return nil
	end
	local best
	for i = 1, b.n do
		local plant = b[i]
		if plant.hp > 0 then
			local gap = zombie.x - plant.x
			if gap >= -20 and gap <= Rules.zombie_attack_range + 14 then
				if not best or plant.x > best.x then
					best = plant
				end
			end
		end
	end
	return best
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
		if plant.hp > 0 and plant.x <= zombie.x + 20 then
			if not best or plant.x > best.x then
				best = plant
			end
		end
	end
	return best
end

-- 高大家伙（高坚果/超级坚果）挡撑杆跳：客户端 tips「可以翻越一颗植物，但会被高坚果阻挡」
local VAULT_BLOCK_HP = 3000

local function kill_zombie(self, zombie, reason)
	if zombie.state == "die" then
		return
	end
	zombie.state = "die"
	zombie.hp = 0
	zombie.die_timer = 1.3
	self.stats.killed = self.stats.killed + 1
	emit(self, { type = "zombie_die", kind = zombie.kind, row = zombie.row, x = zombie.x, reason = reason })
end

function World:spawn_zombie(kind, row)
	local def = Rules.zombies[kind]
	if not def then
		return nil
	end
	local hp = math.floor(def.hp * (self.level.hp_mult or 1) + 0.5)
	local zombie = {
		id = self.next_id,
		kind = kind,
		row = row,
		x = self.board.right + 40,
		y = self.board:row_bottom(row),
		hp = hp,
		max_hp = hp,
		state = "walk",           -- walk / attack / shoot / die
		anim = "walk",
		die_timer = 0,
		slow_timer = 0,
		shoot_timer = 0,
		vaulted = false,
	}
	self.next_id = self.next_id + 1
	self.zombies[#self.zombies + 1] = zombie
	return zombie
end

function World:update_waves()
	local waves = self.level.waves
	while self.next_wave <= #waves and self.time >= waves[self.next_wave].at do
		local wave = waves[self.next_wave]
		for i, kind in ipairs(wave.list) do
			local row = wave.rows and wave.rows[i] or self.rng(self.board.rows)
			local zombie = self:spawn_zombie(kind, row)
			if zombie then
				emit(self, { type = "spawn", kind = kind, row = row })
			end
		end
		-- 波次事件给表现层（警报/大波/BGM），不进 hash；大波与末波判定与 build.lua 一致。
		emit(self, {
			type = "wave",
			wave = self.next_wave,
			big = wave.big and true or false,
			last = self.next_wave == #waves,
		})
		self.next_wave = self.next_wave + 1
	end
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

function World:update_plants(dt)
	local zombie_rows = row_buckets(self, "_zombie_rows", self.zombies)
	for i = #self.plants, 1, -1 do
		local plant = self.plants[i]
		local def = Rules.plants[plant.kind]
		if not def then
			self:remove_plant(plant)
		elseif plant.fuse then
			plant.fuse = plant.fuse - dt
			if plant.fuse <= 0 then
				self:explode(plant, def)
			end
		elseif def.bullet then
			plant.timer = plant.timer - dt
			if plant.timer <= 0 and row_has_zombie(self, plant.row, plant.x, zombie_rows) then
				plant.timer = def.interval
				plant.anim = "shoot"
				plant.anim_timer = 0.5
				-- 子弹从嘴管开口冒出（而不是脚下），偏移见 Rules.plants[kind].muzzle
				local muzzle = def.muzzle or MUZZLE_FALLBACK
				self.projectiles[#self.projectiles + 1] = {
					id = self.next_id,
					kind = def.bullet,
					row = plant.row,
					x = plant.x + muzzle.x,
					y = plant.y + muzzle.y,
					dmg = def.dmg,
					slow = def.slow,
				}
				self.next_id = self.next_id + 1
				-- 事件里也带上枪口坐标：表现层要在嘴管处画一发火光，不能画在脚下。
				emit(self, { type = "shoot", kind = plant.kind, row = plant.row,
					x = plant.x + muzzle.x, y = plant.y + muzzle.y })
			elseif plant.timer <= 0 then
				plant.timer = 0.2    -- 没目标时每 0.2s 再看一眼
			end
		elseif def.sun and not self.iz then
			-- IZ 里防守方的向日葵不产阳光：玩家只能靠啃掉植物拿阳光
			plant.timer = plant.timer - dt
			if plant.timer <= 0 then
				plant.timer = def.interval
				plant.anim = "shoot"
				plant.anim_timer = 0.5
				self:spawn_sun(plant.x, plant.y - 70, plant.y - 70, def.sun)
				emit(self, { type = "sun", kind = plant.kind, x = plant.x, y = plant.y })
			end
		end
		if plant.anim_timer and plant.anim_timer > 0 then
			plant.anim_timer = plant.anim_timer - dt
			if plant.anim_timer <= 0 then
				plant.anim = "idle"
			end
		end
	end
end

function World:explode(plant, def)
	emit(self, { type = "explode", x = plant.x, y = plant.y })
	for _, z in ipairs(self.zombies) do
		if z.state ~= "die" then
			local dx = math.abs(z.x - plant.x)
			local dy = math.abs(z.y - plant.y)
			if dx <= self.board.cw * 1.5 and dy <= self.board.ch * 1.5 then
				z.hp = z.hp - def.explode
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

function World:update_projectiles(dt)
	local zombie_rows = row_buckets(self, "_zombie_rows", self.zombies)
	local plant_rows = row_buckets(self, "_plant_rows", self.plants)
	for i = #self.projectiles, 1, -1 do
		local p = self.projectiles[i]
		local dir = p.dir or 1
		p.x = p.x + Rules.pea_speed * dir * dt
		if dir < 0 then
			-- 僵尸子弹（植物僵尸）：向左飞，打中该行最靠右的植物
			local hit
			for i = 1, (plant_rows[p.row] and plant_rows[p.row].n or 0) do
				local plant = plant_rows[p.row][i]
				if plant.hp > 0 and p.x <= plant.x + 26 and p.x >= plant.x - 26 then
					if not hit or plant.x > hit.x then
						hit = plant
					end
				end
			end
			if hit then
				hit.hp = hit.hp - p.dmg
				emit(self, { type = "hit", kind = p.kind, x = p.x, y = p.y })
				if hit.hp <= 0 then
					emit(self, { type = "plant_eaten", kind = hit.kind, x = hit.x, y = hit.y })
					if self.iz then
						self.sun = self.sun + iz_plant_sun(self.level, hit.kind)
					end
					self:remove_plant(hit)
				end
				table.remove(self.projectiles, i)
			elseif p.x < self.board.left - 80 then
				table.remove(self.projectiles, i)
			end
		else
			local hit
			for i = 1, (zombie_rows[p.row] and zombie_rows[p.row].n or 0) do
				local z = zombie_rows[p.row][i]
				if z.state ~= "die" then
					if p.x >= z.x - 14 and p.x <= z.x + 34 then
						if not hit or z.x < hit.x then
							hit = z
						end
					end
				end
			end
			if hit then
				hit.hp = hit.hp - p.dmg
				if p.slow then
					hit.slow_timer = p.slow
				end
				emit(self, { type = "hit", kind = p.kind, x = p.x, y = p.y })
				if hit.hp <= 0 then
					kill_zombie(self, hit, "shot")
				end
				table.remove(self.projectiles, i)
			elseif p.x > self.board.right + 80 then
				table.remove(self.projectiles, i)
			end
		end
	end
end

function World:update_zombies(dt)
	local plant_rows = row_buckets(self, "_plant_rows", self.plants)
	for i = #self.zombies, 1, -1 do
		local z = self.zombies[i]
		local def = Rules.zombies[z.kind]
		if z.state == "die" then
			z.die_timer = z.die_timer - dt
			if z.die_timer <= 0 then
				table.remove(self.zombies, i)
			end
		elseif def then
			if z.slow_timer > 0 then
				z.slow_timer = z.slow_timer - dt
			end
			local target = find_target(self, z, plant_rows)
			if target and def.vault and not z.vaulted and target.max_hp < VAULT_BLOCK_HP then
				-- 撑杆僵尸：跳过第一棵普通植物，落到它左侧（高坚果挡不住）
				z.vaulted = true
				z.x = math.min(z.x, target.x - self.board.cw * 0.7)
				emit(self, { type = "vault", kind = z.kind, row = z.row, x = z.x })
				target = nil
			end
			-- 植物僵尸：边走边朝左开火（与行走/啃咬独立，所以被坚果墙挡住时也能隔墙打）
			if def.shooter then
				z.shoot_timer = z.shoot_timer - dt
				if z.shoot_timer <= 0 and find_shoot_target(self, z, plant_rows) then
					z.shoot_timer = def.interval or 1.4
					self.projectiles[#self.projectiles + 1] = {
						id = self.next_id,
						kind = "zpea",
						row = z.row,
						x = z.x - 18,
						y = z.y - 60,
						dmg = def.dmg,
						dir = -1,          -- 向左飞，打植物
					}
					self.next_id = self.next_id + 1
					emit(self, { type = "zombie_shoot", kind = z.kind, row = z.row, x = z.x, y = z.y })
				end
			end
			if target then
				z.state = "attack"
				target.hp = target.hp - def.dps * dt
				if target.hp <= 0 then
					emit(self, { type = "plant_eaten", kind = target.kind, x = target.x, y = target.y })
					-- IZ：啃掉植物换阳光。客户端大多把 dropSunPerPlant 填 0，
					-- 此时按植物自身价值结算（吃掉向日葵/双子向日葵自然更多），
					-- 否则 IZ 关就只有开场那点固定阳光，绝大多数关卡不可能通关。
					if self.iz then
						self.sun = self.sun + iz_plant_sun(self.level, target.kind)
					end
					self:remove_plant(target)
					z.state = "walk"
				end
			else
				z.state = "walk"
				-- zombieSpeedAdder 是"速度加成"（0 = 基础速度，1.0 = 再快一倍），
				-- 不是每秒加 1 格：按格/秒直接相加会让 1.0 的关卡僵尸快到没法玩。
				local cells = (def.speedCells or 0.13) * (1 + (self.level.speed_adder or 0))
				local speed = cells * self.board.cw * (z.slow_timer > 0 and 0.5 or 1)
				z.x = z.x - speed * dt
			end
			-- 到家门口：IZ 是吃脑子（玩家的目标），普通关是割草机/失败
			if self.iz then
				if z.x <= self.board.left - 12 then
					if not self.brain_rows[z.row] then
						self.brain_rows[z.row] = true
						self.brains = (self.brains or 0) + 1
						emit(self, { type = "brain", row = z.row, kind = z.kind })
					end
					table.remove(self.zombies, i)
				end
			elseif z.x <= self.board.left + 8 then
				local mower = self.mowers[z.row]
				if mower and not mower.used then
					mower.used = true
					mower.active = true
					emit(self, { type = "mower", row = z.row })
				elseif z.x <= self.board.left - 30 then
					self.state = "lost"
					emit(self, { type = "lose" })
					return
				end
			end
		end
	end
end

function World:update_suns(dt)
	for i = #self.suns, 1, -1 do
		local sun = self.suns[i]
		if sun.y < sun.ty then
			sun.y = math.min(sun.ty, sun.y + 200 * dt)
		else
			sun.life = sun.life - dt
		end
		if sun.life <= 0 then
			table.remove(self.suns, i)
		end
	end
end

function World:update_mowers(dt)
	for row = 1, self.board.rows do
		local mower = self.mowers[row]
		if mower and mower.active then
			mower.x = mower.x + Rules.mower_speed * dt
			for _, z in ipairs(self.zombies) do
				if z.row == row and z.state ~= "die" and math.abs(z.x - mower.x) < 70 then
					kill_zombie(self, z, "mower")
				end
			end
			if mower.x > self.board.right + 60 then
				mower.active = false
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
	mix(q(self.sun))
	mix(self.next_wave or 0)
	mix(code_of(self.state or ""))
	mix(#self.plants)
	for _, p in ipairs(self.plants) do
		mix(code_of(p.kind))
		mix(p.col * 100 + p.row)
		mix(q(p.hp))
	end
	mix(#self.zombies)
	for _, z in ipairs(self.zombies) do
		mix(code_of(z.kind))
		mix(z.row)
		mix(q(z.x))
		mix(q(z.hp))
		mix(code_of(z.state))
		mix(q(z.slow_timer))
	end
	mix(#self.projectiles)
	for _, p in ipairs(self.projectiles) do
		mix(code_of(p.kind))
		mix(p.row)
		mix(q(p.x))
	end
	mix(#self.suns)
	for _, s in ipairs(self.suns) do
		mix(q(s.x))
		mix(q(s.y))
	end
	mix(#self.mowers)
	for _, m in ipairs(self.mowers) do
		mix(q(m.x))
		mix(m.used and 1 or 0)
	end
	mix(self.brains or 0)
	return h
end

function World:tick(dt)
	if self.state ~= "playing" then
		return
	end
	self.events = {}
	self.time = self.time + dt

	for kind, cd in pairs(self.cooldowns) do
		if cd > 0 then
			self.cooldowns[kind] = math.max(0, cd - dt)
		end
	end

	-- 传送带关没有阳光经济，不天降阳光；IZ 也一样（只能靠啃植物拿阳光）
	if not self.conveyor and not self.iz then
		self.sun_timer = self.sun_timer - dt
		if self.sun_timer <= 0 then
			self.sun_timer = Rules.sky_sun_interval
			local left, right = self.board.left, self.board.right
			local top, bottom = self.board.top, self.board.bottom
			local x = left + 40 + self.rng(right - left - 80)
			local ty = top + 60 + self.rng(bottom - top - 80)
			self:spawn_sun(x, top - 60, ty, Rules.sky_sun_value)
		end
	end

	if self.conveyor then
		self.conveyor.timer = self.conveyor.timer - dt
		if self.conveyor.timer <= 0 then
			self.conveyor.timer = self.conveyor.interval
			self:conveyor_add()
		end
	end

	self:update_waves()
	self:update_plants(dt)
	self:update_projectiles(dt)
	self:update_zombies(dt)
	self:update_suns(dt)
	self:update_mowers(dt)

	if self.state == "playing" then
		if self.iz then
			-- IZ：吃掉所有脑子就赢；没阳光且场上没僵尸就输（已经打不下去了）
			if self.brains >= self.brain_total then
				self.state = "won"
				emit(self, { type = "win" })
			elseif #self.zombies == 0 and self.sun < self.iz_min_cost then
				self.state = "lost"
				emit(self, { type = "lose" })
			end
		elseif self.next_wave > #self.level.waves
			and self:alive_zombies() == 0
			and #self.zombies == 0 then
			self.state = "won"
			emit(self, { type = "win" })
		end
	end
end

return World