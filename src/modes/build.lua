-- 关卡构建：把 gen/data 里的「关卡数据」变成 World 能直接吃的 level 表（纯 Lua）。
--
-- 数据真值来自 stage_units 的字段：sceneKey / maxWave / theSun / usePlant / zombiesToAppear
-- / prePlant / convay / firstWaveCountdown / nextWaveInterval / zombieHealthMultiplier
-- / zombieSpeedAdder / convayTimer / redlineColumn / izPlants / izZombies / dropSunPerPlant。
--
-- 波次不是逐波真值（客户端只给总波数），这里用一套固定调度，全部集中在本文件：
--   第 i 波时间 = firstWaveCountdown + (i-1) × nextWaveInterval
--   每 10 波与最后一波是大波（敌人翻倍）
--   僵尸按 summonLevel 解锁：unlock_at = ceil(summonLevel × maxWave / 10)
--   同波内按 summonWeight 加权随机（seed 驱动，可重放）
local Catalog = require "src.data.catalog"
local Board = require "src.core.board"

local M = {}

-- 关卡没给卡池时（客户端教程关的 usePlant 为空）用这套起步卡组，避免"无卡可种"
local STARTER_DECK = { "PeaShooter", "SunFlower", "WallNut", "CherryBomb", "SnowPea" }
local DEFAULT_SUN = 50
-- 客户端编辑器允许 10..100 波（LevelCreatorHelp 原文），不要按 60 截断
local MAX_WAVES = 100
-- 客户端单关最多 17 个 usePlant 条目、11 个不同植物；经典 PvZ 是 10 槽，
-- 融合版会多给 1~2 槽。按 12 收，保证 11 种不同的关卡不会被截掉最后一张。
local DECK_CAP = 12
local WAVE_ZOMBIE_CAP = 12

-- 客户端关卡只写"没改过的字段"：theSun 缺失时用地图默认初始阳光（
-- data/client/scene-settings.json 的 SceneSettings）。以前一律 50 阳光，
-- 夜晚/泳池关会和客户端开局差 5~6 倍。
local SCENE_SUN = {
	Day = 150, Day_6 = 150, Night = 300, Night_6 = 300,
	Pool = 150, NightPool = 150, ReversalPool = 300, BigPool = 300,
	Roof = 150, NightRoof = 300,
	Travel_roof = 150, Travel_roof_dusk = 150, Travel_roof_night = 300,
	IZDay = 300, TreasureBeach = 300, NormalBeach = 300,
	MidMap = 150, LavaBeach = 150, River = 150,
}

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

-- 纯函数：波次时间表与每波构成。seed 只影响同波内的选兵，不影响时间。
local function plan_waves(stage, rules, seed)
	local max_wave = clamp(math.floor((stage.maxWave or 20) + 0.5), 1, MAX_WAVES)
	-- 客户端把"没填"写成 0（或负数）。0 不是"立刻出怪"，而是"用默认节奏"：
	-- 首波 20s、间隔 20s。少数关卡真的用 0.1s/3s，正数照旧保留。
	local first = tonumber(stage.firstWaveCountdown) or 0
	if first <= 0 then
		first = 20
	end
	local interval = tonumber(stage.nextWaveInterval) or 0
	if interval <= 0 then
		interval = 20
	end
	local pool = dedupe(stage.zombiesToAppear, 64)
	if #pool == 0 then
		pool = { "NormalZombie" }
	end

	-- 解锁波次：summonLevel 1..10 → 1..maxWave
	local unlocked_at = {}
	local min_level = 99
	for i, id in ipairs(pool) do
		local def = rules.zombies[id]
		local lv = (def and def.summonLevel) or 1
		unlocked_at[i] = math.max(1, math.ceil(lv * max_wave / 10))
		if lv < min_level then
			min_level = lv
		end
	end

	local s = (seed or 1) % 2147483647
	if s <= 0 then
		s = 1
	end
	local function rnd(n)
		s = (s * 16807) % 2147483647
		return (s % n) + 1
	end

	local waves = {}
	for i = 1, max_wave do
		local final = i == max_wave
		local big = final or (i % 10 == 0)
		local count = 1 + math.floor(i / 3)
		if big then
			count = count * 2 + 2
		end
		count = math.min(count, WAVE_ZOMBIE_CAP)

		-- 候选池：已解锁的僵尸；一个都没解锁时退回 summonLevel 最低的
		local cands, weights, total = {}, {}, 0
		for idx, id in ipairs(pool) do
			local def = rules.zombies[id]
			local lv = (def and def.summonLevel) or 1
			if unlocked_at[idx] <= i or lv == min_level then
				cands[#cands + 1] = id
				local w = (def and def.summonWeight) or 1000
				weights[#weights + 1] = w
				total = total + w
			end
		end
		if #cands == 0 then
			cands[1], weights[1], total = pool[1], 1000, 1000
		end

		local list = {}
		for _ = 1, count do
			local pick = rnd(math.max(1, total))
			local acc, chosen = 0, cands[#cands]
			for k, w in ipairs(weights) do
				acc = acc + w
				if pick <= acc then
					chosen = cands[k]
					break
				end
			end
			list[#list + 1] = chosen
		end

		-- 大波固定带一个旗帜僵尸（客户端大波旗手），池里有才加
		if big then
			for _, id in ipairs(pool) do
				if string.find(id, "Flag", 1, true) then
					list[#list + 1] = id
					break
				end
			end
		end

		waves[i] = {
			at = first + (i - 1) * interval,
			list = list,
			final = final or nil,
			big = big or nil,
		}
	end
	return waves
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
function M.plan(stage_id, seed_override)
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
	local level = {
		id = stage.id,
		name = stage.name or stage.file,
		file = stage.file,
		kind = stage.kind,
		mode = iz and "iz" or "level",
		sceneKey = stage.sceneKey,
		board = board,
		seed = seed,
		sun = (stage.theSun ~= nil) and stage.theSun
			or SCENE_SUN[stage.sceneKey] or (iz and 0 or DEFAULT_SUN),
		deck = deck,
		deck_dropped = dropped,
		waves = plan_waves(stage, rules, seed),
		pre = pre,
		pre_dropped = pre_dropped,
		tips = detail.tips,
		-- 手套移动：客户端未填/填 0 都按缺省处理，统一 10s 冷却；
		-- 否则 0 值关卡会变成无限免费搬植物，锁步下也难与回放对齐。
		glove_cd = (tonumber(detail.gloveCD) or 0) > 0 and tonumber(detail.gloveCD) or 10,
		-- levelType 11 是教程关（仅 level1）；提示浮层停得更久一些。
		tutorial = detail.levelType == 11 or nil,
		hp_mult = 1 + (detail.zombieHealthMultiplier or 0),
		speed_adder = detail.zombieSpeedAdder or 0,
	}
	level.features = plan_graves(level, board, seed)

	if detail.convay then
		level.conveyor = {
			interval = detail.convayTimer or 5,
			list = deck,
		}
		level.sun = 0
	end

	if iz then
		level.waves = {}
		level.izPlants = detail.izPlants or {}
		level.izZombies = dedupe(detail.izZombies, DECK_CAP)
		level.dropSunPerPlant = detail.dropSunPerPlant or 0
		level.redlineColumn = detail.redlineColumn
		level.sun = (stage.theSun ~= nil) and stage.theSun or (SCENE_SUN[stage.sceneKey] or 0)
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
