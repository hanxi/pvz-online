-- 关卡构建：把 gen/data 里的「关卡数据」变成 World 能直接吃的 level 表（纯 Lua）。
--
-- 数据真值来自 stage_units 的字段：sceneKey / maxWave / theSun / usePlant / zombiesToAppear
-- / prePlant / convay / firstWaveCountdown / nextWaveInterval / zombieHealthMultiplier
-- / zombieSpeedAdder / convayTimer / redlineColumn / izPlants / izZombies / dropSunPerPlant。
--
-- Explore 用种子和波次预算生成名单，实际发怪时点由 World 处理。
local Catalog = require "src.data.catalog"
local Board = require "src.core.board"

local M = {}

-- 关卡没给卡池时（客户端教程关的 usePlant 为空）用这套起步卡组，避免"无卡可种"
local STARTER_DECK = { "PeaShooter", "SunFlower", "WallNut", "CherryBomb", "SnowPea" }
-- 客户端编辑器允许 10..100 波（LevelCreatorHelp 原文），不要按 60 截断
local MAX_WAVES = 100
-- 客户端单关最多 17 个 usePlant 条目、11 个不同植物；经典 PvZ 是 10 槽，
-- 融合版会多给 1~2 槽。按 12 收，保证 11 种不同的关卡不会被截掉最后一张。
local DECK_CAP = 12
-- 采用 1034 实测的普通难度 2 作为默认，4 及以上使用相同的基础派兵倍率。
local BUDGET_MULT = { [0] = 1, [1] = 3, [2] = 5, [3] = 7 }
local FIRST_REINFORCEMENTS = { "SuperGargantuar" }
local LATER_REINFORCEMENTS = { "CherryPaperZ95", "JacksonDriver", "BlackFootball" }
local DEFAULT_FIRST_WAVE = 15
local DEFAULT_WAVE_INTERVAL = 30

function M.starter_deck()
	local out = {}
	for i, id in ipairs(STARTER_DECK) do
		out[i] = id
	end
	return out
end

local function dedupe(list, cap)
	local seen, out = {}, {}
	for _, id in ipairs(list or {}) do
		if type(id) == "string" and id ~= "" and not seen[id] then
			seen[id] = true
			out[#out + 1] = id
			if cap and #out >= cap then
				break
			end
		end
	end
	return out
end

local function clamp(n, lo, hi)
	if n < lo then
		return lo
	elseif n > hi then
		return hi
	end
	return n
end

local function weighted_zombies(kinds, rules, exclude_elites)
	local pool, total = {}, 0
	for _, id in ipairs(dedupe(kinds)) do
		local def = rules.zombies[id]
		if def and not (exclude_elites and def.elite) then
			total = total + math.max(1, math.floor(def.summonWeight or 1000))
			pool[#pool + 1] = { id = id, weight_end = total,
				cost = math.max(1, math.floor(def.summonLevel or 1)) }
		end
	end
	return pool
end

local function seeded_pick(seed)
	local s = (seed or 1) % 2147483647
	if s <= 0 then
		s = 1
	end
	return function(count)
		s = (s * 16807) % 2147483647
		return (s % count) + 1
	end
end

local function zombie_sampler(seed)
	local sample = seeded_pick(seed)
	return function(pool)
		if #pool == 0 then
			return "NormalZombie", 1
		end
		local pick = sample(pool[#pool].weight_end)
		for _, entry in ipairs(pool) do
			if pick <= entry.weight_end then
				return entry.id, entry.cost
			end
		end
	end
end

function M.classic_graves(board, seed)
	local sample = seeded_pick(seed)
	local cells = {}
	for col = board.cols - 4, board.cols do
		for row = 1, board.rows do
			cells[#cells + 1] = { kind = "grave", col = col, row = row }
		end
	end
	-- 普通难度加八座，生成完十一座后以等概率决定是否再放一座。
	local count = 10 + sample(2)
	local graves = {}
	for i = 1, count do
		graves[i] = table.remove(cells, sample(#cells))
	end
	return graves
end

local function plan_lava_cells(board, seed, count)
	local sample = seeded_pick(seed)
	local available, lava = {}, {}
	for col = 1, board.cols do
		for row = 1, board.rows do
			available[#available + 1] = { col = col, row = row }
		end
	end
	for _ = 1, math.min(count, #available) do
		lava[#lava + 1] = table.remove(available, sample(#available))
	end
	return lava
end

function M.difficulty(value)
	local difficulty = math.tointeger(value)
	return difficulty and difficulty >= 0 and difficulty <= 6 and difficulty or 2
end

function M.add_final_reinforcements(waves, difficulty, adventure_round)
	if difficulty ~= 5 or #waves < 40 then return end
	local kinds = (adventure_round or 1) < 2 and FIRST_REINFORCEMENTS or LATER_REINFORCEMENTS
	local wave = waves[#waves]
	wave.reinforcement_start = #wave.list + 1
	table.move(kinds, 1, #kinds, wave.reinforcement_start, wave.list)
end

local function plan_waves(stage, rules, seed, tutorial, difficulty)
	local max_wave = clamp(math.floor((stage.maxWave or 20) + 0.5), 1, MAX_WAVES)
	-- Explore 的 0 沿用 BoardConfig 的普通初始值。教程有单独的入场脚本。
	local first = tonumber(stage.firstWaveCountdown) or 0
	if first <= 0 then
		first = tutorial and 20 or DEFAULT_FIRST_WAVE
	end
	local interval = tonumber(stage.nextWaveInterval) or 0
	if interval <= 0 then
		interval = tutorial and 20 or DEFAULT_WAVE_INTERVAL
	end
	local pool = weighted_zombies(stage.zombiesToAppear, rules)
	local pick_zombie = zombie_sampler(seed)

	local waves = {}
	local budget_mult = BUDGET_MULT[difficulty] or 10
	for i = 1, max_wave do
		local final = i == max_wave
		local big = i % 10 == 0 or (tutorial and final)
		local budget = math.max(1, budget_mult * i // 3)
		local list = {}
		if tutorial then
			-- level1 仍走自己的固定出怪路径。
			local count = 1 + i // 3
			for _ = 1, math.min(big and count * 2 + 2 or count, 12) do
				list[#list + 1] = pick_zombie(pool)
			end
		else
			local remaining = budget
			while remaining > 0 do
				local kind, cost = pick_zombie(pool)
				if cost > remaining then
					kind, cost = "NormalZombie", 1
				end
				list[#list + 1] = kind
				remaining = remaining - cost
			end
			if big and rules.zombies.FlagZombie then
				list[#list + 1] = "FlagZombie"
			end
		end

		waves[i] = {
			at = first + (i - 1) * interval,
			list = list,
			budget = not tutorial and budget or nil,
			final = final or nil,
			big = big or nil,
		}
	end
	return waves, not tutorial and interval or nil
end

function M.classic_waves(kinds, rules, seed, count, difficulty)
	local pool = weighted_zombies(kinds, rules)
	local opening_pool = weighted_zombies(kinds, rules, true)
	local pick_zombie = zombie_sampler(seed)
	local waves = {}
	local budget_mult = BUDGET_MULT[M.difficulty(difficulty)] or 10
	for number = 1, count do
		local flag = number % 10 == 0
		local budget = math.max(1, budget_mult * number // 3) * (flag and 2 or 1)
		local eligible = number < 10 and opening_pool or pool
		local list = flag and { "FlagZombie" } or {}
		local remaining = budget
		while remaining > 0 do
			local kind, cost = pick_zombie(eligible)
			-- 点数不足时实际派普僵，仍按原来抽中的候选扣预算。
			list[#list + 1] = cost <= remaining and kind or "NormalZombie"
			remaining = remaining - cost
		end
		waves[number] = {
			at = DEFAULT_FIRST_WAVE + (number - 1) * DEFAULT_WAVE_INTERVAL,
			list = list, budget = budget, big = flag or nil, final = number == count or nil,
		}
	end
	return waves, DEFAULT_WAVE_INTERVAL
end

-- 墓碑：原版 Night 关的卡池带墓碑吞噬者时，右侧列会预置 2~4 个墓碑。
-- 按关卡 seed 确定性生成，避开预置植物格与水面，保证联机/回放两端一致。
local function plan_graves(level, board, seed)
	local deck = level.deck or {}
	local has_buster = false
	for _, id in ipairs(deck) do
		if string.find(string.lower(id), "gravebuster", 1, true) then
			has_buster = true
			break
		end
	end
	if not has_buster or not string.find(string.lower(level.sceneKey or ""), "night", 1, true) then
		return nil
	end

	local blocked = {}
	for _, item in ipairs(level.pre or {}) do
		blocked[item.col * 100 + item.row] = true
	end
	local s = (seed or 1) % 2147483647
	if s <= 0 then
		s = 1
	end
	local function rnd(n)
		s = (s * 16807) % 2147483647
		return (s % n) + 1
	end

	local want = 1 + rnd(3)
	local out, used = {}, {}
	local tries = 0
	while #out < want and tries < 200 do
		tries = tries + 1
		local col = math.min(board.cols, 5 + rnd(4))    -- 6..9 列
		local row = rnd(board.rows)
		local key = col * 100 + row
		if not blocked[key] and not used[key] and not board:is_water(row, col) then
			used[key] = true
			out[#out + 1] = { kind = "grave", col = col, row = row }
		end
	end
	return out
end

local function trim_pre(pre, board)
	local out = {}
	local dropped = 0
	for _, item in ipairs(pre or {}) do
		if item and item.id and item.col and item.row
			and item.col >= 1 and item.col <= board.cols
			and item.row >= 1 and item.row <= board.rows then
			out[#out + 1] = { id = item.id, col = item.col, row = item.row, hp = item.hp }
		else
			dropped = dropped + 1
		end
	end
	return out, dropped
end

-- seed 可选：联机/每日挑战用服务端下发的种子，两端必须拿到同一份波次才不跑偏。
function M.plan(stage_id, seed_override, options)
	local id = tonumber(stage_id) or stage_id
	local stage, err = Catalog.stage(id)
	if not stage then
		return nil, err or ("找不到关卡 " .. tostring(stage_id))
	end
	local detail, derr = Catalog.stage_detail(id)
	if not detail then
		return nil, derr or ("关卡 " .. tostring(stage_id) .. " 缺少明细")
	end
	local board, berr = Board.of(stage.sceneKey)
	if berr then
		return nil, berr
	end

	local rules = require "src.battle.rules"
	local seed = tonumber(seed_override) or ((stage.id or 1) * 7919) % 2147483647
	seed = seed % 2147483647
	if seed <= 0 then
		seed = seed + 2147483646
	end

	local iz = stage.kind == "customIZ"
	-- levelType 11 走教程入口，独立于配方关的 Explore 配置。
	local tutorial = detail.levelType == 11

	-- 卡池只留数值表里真有定义的植物：否则卡牌点下去只会报「未知植物」
	local raw_deck = dedupe(detail.usePlant, 64)
	local deck, dropped = {}, 0
	for _, pid in ipairs(raw_deck) do
		if rules.plants[pid] then
			deck[#deck + 1] = pid
			if #deck >= DECK_CAP then
				break
			end
		else
			dropped = dropped + 1
		end
	end
	if not iz and #deck == 0 then
		deck = M.starter_deck()
	end

	local pre, pre_dropped = trim_pre(detail.prePlant, board)
	local hp_mult = detail.zombieHealthMultiplier or 0
	local speed_mult = detail.zombieSpeedAdder or 0
	local difficulty = M.difficulty(options and options.difficulty)
	local waves, wave_interval = {}, nil
	if not iz then
		waves, wave_interval = plan_waves(detail, rules, seed, tutorial, difficulty)
		M.add_final_reinforcements(waves, difficulty, options and options.adventure_round)
	end
	local level = {
		id = stage.id,
		name = stage.name or stage.file,
		file = stage.file,
		kind = stage.kind,
		mode = iz and "iz" or "level",
		difficulty = difficulty,
		sceneKey = stage.sceneKey,
		board = board,
		seed = seed,
		-- Explore 与 CustomIZ 都使用反序列化后的值，省略字段时整数为 0。
		sun = stage.theSun or (tutorial and 300 or 0),
		deck = deck,
		deck_dropped = dropped,
		waves = waves,
		wave_interval = wave_interval,
		pre = pre,
		pre_dropped = pre_dropped,
		tips = detail.tips,
		-- 手套移动：客户端未填/填 0 都按缺省处理，统一 10s 冷却；
		-- 否则 0 值关卡会变成无限免费搬植物，锁步下也难与回放对齐。
		glove_cd = (tonumber(detail.gloveCD) or 0) > 0 and tonumber(detail.gloveCD) or 10,
		-- levelType 11 是教程关（仅 level1）；提示浮层停得更久一些。
		tutorial = tutorial or nil,
		-- Explore 直接写倍率。速度字段是旧命名，0 沿用基础速度。
		hp_mult = hp_mult > 0 and hp_mult or 1,
		speed_mult = speed_mult ~= 0 and speed_mult or 1,
	}
	level.features = plan_graves(level, board, seed)
	if board.key == "LavaBeach" then
		level.lava_cells = plan_lava_cells(board, seed, rules.lava_beach.count)
	end

	if detail.convay then
		local pool = {}
		for _, kind in ipairs(detail.usePlant or {}) do
			if rules.plants[kind] then
				pool[#pool + 1] = kind
			end
		end
		level.conveyor = {
			interval = detail.convayTimer or 6,
			list = #pool > 0 and pool or deck,
		}
	end

	if iz then
		level.izPlants = detail.izPlants or {}
		level.izZombies = dedupe(detail.izZombies, DECK_CAP)
		level.dropSunPerPlant = detail.dropSunPerPlant or 0
		level.redlineColumn = detail.redlineColumn
	end
	return level
end

-- 关卡名给 UI 用：优先客户端名，退化到文件名
function M.title(level)
	if not level then
		return ""
	end
	return level.name or level.file or ("关卡 " .. tostring(level.id))
end

return M
