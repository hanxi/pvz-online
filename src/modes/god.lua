-- 「诸神：进化」静态规则层：图鉴数据、品质/保底、难度/进程、结算与购买校验。
-- 纯 Lua，不依赖 soluna；运行期状态在 src/battle/god_run.lua。
local M = {}

local ok, raw = pcall(require, "gen.data.god")
if not ok or type(raw) ~= "table" then
	raw = { roots = {}, firstRoutes = {}, edges = {}, routes = {}, plants = {}, entries = {},
		stats = { plants = {}, zombies = {} } }
end

M.raw = raw
M.roots = raw.roots or {}
M.firstRoutes = raw.firstRoutes or {}
M.edges = {}
for from, list in pairs(raw.edges or {}) do
	local copy = {}
	for i, to in ipairs(list) do copy[i] = to end
	M.edges[from] = copy
end
M.routes = raw.routes or {}
M.plants = raw.plants or {}
M.entries = raw.entries or {}
M.stats = raw.stats or { plants = {}, zombies = {} }
M.plant_stats = M.stats.plants or {}
M.zombie_stats = M.stats.zombies or {}

-- 客户端图鉴用 Peashooter，关卡/units 用 PeaShooter；对外仍保留图鉴名。
M.ROOT_ALIAS = { Peashooter = "PeaShooter" }

function M.unit_id(name)
	if type(name) ~= "string" then return name end
	return M.ROOT_ALIAS[name] or name
end

function M.almanac_name(unit)
	if type(unit) ~= "string" then return unit end
	if unit == "PeaShooter" then return "Peashooter" end
	return unit
end

function M.plant_stat(name)
	return M.plant_stats[M.unit_id(name)] or M.plant_stats[name]
end

-- 难度：刷新预算与基础僵尸韧性倍率。
M.DIFFICULTY = {
	easy = { key = "easy", name = "简单", refresh = 5, hp_mult = 1 },
	normal = { key = "normal", name = "普通", refresh = 4, hp_mult = 2 },
	hard = { key = "hard", name = "困难", refresh = 3, hp_mult = 3 },
	hell = { key = "hell", name = "炼狱", refresh = 2, hp_mult = 4 },
}
M.DIFFICULTY_ORDER = { "easy", "normal", "hard", "hell" }

-- 挑战进程：总波数、胜利诸神币与每轮位面数。
M.PROCESS = {
	god = { key = "god", name = "诸神的挑战", desc = "经典进程", waves = 100, coins = 25,
		matches = { 0 }, bosses = { "HorseBoss" } },
	marshal = { key = "marshal", name = "大帅的复仇", desc = "最终面对大帅", waves = 100, coins = 50,
		matches = { 46 }, bosses = { "UltimateFootballDrownBoss" } },
	king = { key = "king", name = "僵王的复仇", desc = "1 次轮回，最终面对僵王", waves = 200, coins = 75,
		matches = { 0, 1 }, bosses = { "HorseBoss", "ZombieBoss" } },
	gold = { key = "gold", name = "黄金僵王的复仇", desc = "2 次轮回，最终面对黄金僵王", waves = 300,
		coins = 100, matches = { 0, 1, 41 }, bosses = { "HorseBoss", "ZombieBoss", "ZombieBoss2" } },
	endless = { key = "endless", name = "无尽的复仇", desc = "每完成一轮 25 币，最大轮数初始为 0",
		waves = 100, coins = 25, endless = true },
}
M.PROCESS_ORDER = { "god", "marshal", "king", "gold", "endless" }
M.ENDLESS_ROUND_COINS = 25
M.ENDLESS_UNLOCK_CLEARS = 20

-- 独立关卡「诸神进化：炼狱」
M.HELL = {
	stage_id = 194,
	waves = 300,
	coins = 150,
	extra_waves = { [10] = true, [50] = true, [90] = true },
}

M.INITIAL_PLANTS = { "Peashooter", "WallNut", "SmallPuff", "Cactus", "StarFruit" }

M.QUALITY = {
	wood = { key = "wood", name = "木头", weight = 65, power = 1.15, mult = 1, shield = 5000, revive = 0.10 },
	silver = { key = "silver", name = "白银", weight = 23, power = 1.25, mult = 2, shield = 10000, revive = 0.20 },
	gold = { key = "gold", name = "黄金", weight = 10, power = 1.35, mult = 3, shield = 15000, revive = 0.30 },
	diamond = { key = "diamond", name = "钻石", weight = 2, power = 1.75, mult = 5, shield = 25000, revive = 0.50 },
	-- 棱彩：试炼「两极分化」把非保底钻石升级到的品质，数值与钻石同档，不参与权重抽取。
	iridescent = { key = "iridescent", name = "棱彩", weight = 0, power = 1.75, mult = 5, shield = 25000, revive = 0.50 },
}
M.QUALITY_ORDER = { "wood", "silver", "gold", "diamond" }

-- 条目索引
M.entry_by_id = {}
M.tactics_groups = {}
M.experts = {}
for _, e in ipairs(M.entries) do
	if e.id then
		M.entry_by_id[e.id] = e
	end
	if e.category == "Tactics" and e.group then
		local g = M.tactics_groups[e.group] or {}
		M.tactics_groups[e.group] = g
		local tier = tonumber(e.tier) or 0
		if tier > 0 then g[tier] = e end
	end
	if e.category == "Expert" and e.id ~= "Expert:invitation:专家邀请" then
		M.experts[#M.experts + 1] = e
	end
end

-- 边 -> 包含它的路线（字符串 "A>B>C"）；路线解锁按整条路径判断。
M.edge_routes = {}
for _, path in ipairs(M.routes) do
	local route = table.concat(path, ">")
	for i = 1, #path - 1 do
		local key = path[i] .. ">" .. path[i + 1]
		local list = M.edge_routes[key] or {}
		M.edge_routes[key] = list
		list[#list + 1] = route
	end
end

function M.route_string(path)
	if type(path) == "string" then return path end
	if type(path) == "table" then return table.concat(path, ">") end
	return nil
end

function M.first_route(root)
	local path = M.firstRoutes[root]
	if path then
		local copy = {}
		for i, v in ipairs(path) do copy[i] = v end
		return copy
	end
	return { root }
end

function M.first_route_string(root)
	return M.route_string(M.first_route(root))
end

function M.routes_for_root(root)
	local out = {}
	for _, path in ipairs(M.routes) do
		if path[1] == root then
			out[#out + 1] = path
		end
	end
	return out
end

function M.default_shooting()
	local plants = {}
	for _, root in ipairs(M.INITIAL_PLANTS) do plants[root] = true end
	local routes = {}
	for _, root in ipairs(M.INITIAL_PLANTS) do
		routes[M.first_route_string(root)] = true
	end
	return {
		godCoins = 0,
		unlockedPlants = plants,
		unlockedRoutes = routes,
		unlockedTacticMaxEntries = {},
		difficultyClears = { easy = 0, normal = 0, hard = 0, hell = 0 },
		processClears = { god = 0, marshal = 0, king = 0, gold = 0 },
		totalClears = 0,
		maxStage = 0,
	}
end

function M.ensure_shooting(s)
	if type(s) ~= "table" then s = M.default_shooting() end
	local d = M.default_shooting()
	s.godCoins = math.max(0, math.floor(tonumber(s.godCoins) or 0))
	if type(s.unlockedPlants) ~= "table" then s.unlockedPlants = {} end
	if type(s.unlockedRoutes) ~= "table" then s.unlockedRoutes = {} end
	if type(s.unlockedTacticMaxEntries) ~= "table" then s.unlockedTacticMaxEntries = {} end
	if type(s.difficultyClears) ~= "table" then s.difficultyClears = {} end
	if type(s.processClears) ~= "table" then s.processClears = {} end
	for k in pairs(d.difficultyClears) do
		s.difficultyClears[k] = math.max(0, math.floor(tonumber(s.difficultyClears[k]) or 0))
	end
	for k in pairs(d.processClears) do
		s.processClears[k] = math.max(0, math.floor(tonumber(s.processClears[k]) or 0))
	end
	-- 只在完全新档时补初始植物；已有档保留玩家解锁状态。
	if not s._initialized then
		for name, v in pairs(d.unlockedPlants) do
			if s.unlockedPlants[name] == nil then s.unlockedPlants[name] = v end
		end
		for route in pairs(d.unlockedRoutes) do
			if s.unlockedRoutes[route] == nil then s.unlockedRoutes[route] = true end
		end
		s._initialized = true
	end
	s.totalClears = math.max(0, math.floor(tonumber(s.totalClears) or 0))
	s.maxStage = math.max(0, math.floor(tonumber(s.maxStage) or 0))
	return s
end

function M.difficulty_unlocked(shooting, key)
	if key == "easy" then return true end
	local order = M.DIFFICULTY_ORDER
	for i = 2, #order do
		if order[i] == key then
			local prev = order[i - 1]
			return ((shooting.difficultyClears or {})[prev] or 0) > 0
		end
	end
	return false
end

function M.process_unlocked(shooting, key)
	if key == "god" then return true end
	if key == "endless" then
		return (tonumber(shooting.totalClears) or 0) >= M.ENDLESS_UNLOCK_CLEARS
	end
	local order = M.PROCESS_ORDER
	for i = 2, #order do
		if order[i] == key then
			local prev = order[i - 1]
			return ((shooting.processClears or {})[prev] or 0) > 0
		end
	end
	return false
end

function M.plant_unlocked(shooting, root)
	return ((shooting.unlockedPlants or {})[root] == true) or false
end

function M.route_unlocked(shooting, route)
	route = M.route_string(route)
	if not route or route == "" then return false end
	local root = route:match("^([^>]+)>")
	if not root or not M.plant_unlocked(shooting, root) then return false end
	if (shooting.unlockedRoutes or {})[route] then return true end
	return route == M.first_route_string(root)
end

function M.edge_unlocked(shooting, from, to)
	local routes = M.edge_routes[from .. ">" .. to]
	if not routes then return false end
	for _, route in ipairs(routes) do
		if M.route_unlocked(shooting, route) then return true end
	end
	return false
end

function M.available_upgrades(shooting, kind)
	local out = {}
	for _, to in ipairs(M.edges[kind] or {}) do
		if M.edge_unlocked(shooting, kind, to) then
			out[#out + 1] = to
		end
	end
	return out
end

-- 品质权重：四档基础 65/23/10/2，分别乘 1.15/1.25/1.35/1.75 的 (幸运/100) 次幂。
function M.quality_weights(luck)
	luck = math.max(0, tonumber(luck) or 0)
	local out, sum = {}, 0
	for _, key in ipairs(M.QUALITY_ORDER) do
		local q = M.QUALITY[key]
		local w = q.weight * (q.power ^ (luck / 100))
		out[key] = w
		sum = sum + w
	end
	return out, sum
end

function M.luck_factor(luck)
	return 1 + 0.3 * math.max(0, tonumber(luck) or 0) / 100
end

-- 稀有/普通概率随幸运修正（基础 15% 或专家 1%）。
function M.luck_chance(base, luck)
	return math.min(1, base * M.luck_factor(luck))
end

function M.guarantee_threshold(luck)
	local need = 50 / M.luck_factor(luck)
	return math.max(1, math.floor(need + 0.5))
end

-- 品质抽取：state.drought 记录连续未出钻石次数（保底按抽取计）。
-- rng(n) 返回 1..n 的整数，与 World.rng 同签名。
function M.quality_draw(rng, luck, state, force_quality)
	state = state or {}
	state.drought = state.drought or 0
	local key = force_quality
	local guaranteed = force_quality ~= nil
	if not key then
		local weights, sum = M.quality_weights(luck)
		local roll = rng and rng(1000000) or ((state._seed or 0) % 999999 + 1)
		local point = roll / 1000000 * sum
		local acc = 0
		for _, q in ipairs(M.QUALITY_ORDER) do
			acc = acc + weights[q]
			if point <= acc then
				key = q
				break
			end
		end
		key = key or "wood"
		if key ~= "diamond" then
			state.drought = state.drought + 1
			if state.drought >= M.guarantee_threshold(luck) then
				key = "diamond"
				guaranteed = true
			end
		end
	end
	if key == "diamond" then
		state.drought = 0
	end
	return key, M.QUALITY[key], guaranteed
end

function M.shield_for_quality(quality_key, opts)
	opts = opts or {}
	local q = M.QUALITY[quality_key] or M.QUALITY.wood
	local amount = q.shield
	if opts.variant then
		amount = amount * 10
	end
	amount = amount + (opts.extra or 0)
	if opts.super_step and quality_key == "diamond" then
		amount = amount * 5
	end
	return math.floor(amount + 0.5)
end

function M.revive_reduction(quality_key)
	local q = M.QUALITY[quality_key] or M.QUALITY.wood
	return q.revive
end

-- 中点取偶。
function M.round_half_even(x)
	local f = math.floor(x)
	local frac = x - f
	if frac > 0.5 then return f + 1 end
	if frac < 0.5 then return f end
	return (f % 2 == 0) and f or f + 1
end

function M.trade_refresh_limit(luck)
	return math.max(0, M.round_half_even((tonumber(luck) or 0) / 50) - 1)
end

function M.expert_chance(luck)
	return M.luck_chance(0.01, luck)
end

-- 诸神币结算（纯函数）。
-- process_key: 挑战进程；plane 从 1 起算；wave 为当前波；outcome: win / lose / abandon。
function M.settle(process_key, plane, wave, outcome, opts)
	opts = opts or {}
	plane = math.max(1, tonumber(plane) or 1)
	wave = math.max(0, tonumber(wave) or 0)
	if opts.hell then
		if outcome == "win" then return M.HELL.coins end
		if outcome == "abandon" then return 0 end
		local total = M.HELL.waves
		local cumulative = (plane - 1) * 100 + math.min(wave, 100)
		if cumulative < 15 then return 0 end
		return math.floor(M.HELL.coins * math.min(cumulative, total) / (2 * total))
	end
	local proc = M.PROCESS[process_key] or M.PROCESS.god
	if proc.endless or opts.endless then
		return 0
	end
	if outcome == "win" then return proc.coins end
	if outcome == "abandon" then return 0 end
	local cumulative = (plane - 1) * 100 + math.min(wave, 100)
	if cumulative < 15 then return 0 end
	return math.floor(proc.coins * math.min(cumulative, proc.waves) / (2 * proc.waves))
end

-- 无尽每完成一轮（当前波达 100）发 25 币；同一轮只发一次。
function M.endless_round_settle(paid_round, round, wave)
	if (tonumber(wave) or 0) < 100 then return 0, paid_round end
	if paid_round and paid_round >= round then return 0, paid_round end
	return M.ENDLESS_ROUND_COINS, round
end

-- 图鉴购买校验：不落盘，由调用方 Save.save 并在失败时回滚快照。
function M.buy(shooting, kind, key)
	shooting = M.ensure_shooting(shooting)
	local cost, ok, reason
	if kind == "plant" then
		cost = 100
		if M.plant_unlocked(shooting, key) then return false, cost, "owned" end
		if not M.plants[key] and not M.plant_stat(key) then return false, cost, "invalid" end
	elseif kind == "route" then
		cost = 50
		local route = M.route_string(key)
		if not route then return false, cost, "invalid" end
		if M.route_unlocked(shooting, route) then return false, cost, "owned" end
		local root = route:match("^([^>]+)>")
		if not root or not M.plant_unlocked(shooting, root) then return false, cost, "locked" end
	elseif kind == "tactic_max" then
		cost = 300
		local entry = M.entry_by_id[key]
		if not entry or (tonumber(entry.tier) or 0) < 4 then return false, cost, "invalid" end
		if (shooting.unlockedTacticMaxEntries or {})[key] then return false, cost, "owned" end
	else
		return false, 0, "invalid"
	end
	if (shooting.godCoins or 0) < cost then
		return false, cost, "coins"
	end
	shooting.godCoins = shooting.godCoins - cost
	if kind == "plant" then
		shooting.unlockedPlants[key] = true
		shooting.unlockedRoutes[M.first_route_string(key)] = true
	elseif kind == "route" then
		shooting.unlockedRoutes[M.route_string(key)] = true
	else
		shooting.unlockedTacticMaxEntries[key] = true
	end
	return true, cost, nil
end

-- 木桩分摊：按文档的两档比例与满阶追击，返回每个目标实际伤害。
-- targets: 数组 { {unit=..., hp=...}, ... }（会被写成 order/damage 供测试）。
function M.stump_split(amount, targets, tier)
	tier = math.max(1, math.min(4, math.floor(tonumber(tier) or 1)))
	local count = #targets
	if count == 0 then return 0 end
	local quotient = math.floor(amount / count)
	local each
	if tier == 1 then
		each = math.floor(quotient * 0.6)
	else
		each = quotient
	end
	if each < 1 then each = 1 end
	for _, target in ipairs(targets) do
		target.damage = each
	end
	if tier >= 4 then
		local best
		for _, target in ipairs(targets) do
			if not best or (target.hp or 0) > (best.hp or 0) then
				best = target
			end
		end
		if best then
			best.damage = best.damage + amount
		end
	end
	return each
end

-- 构建 God World 的 level 表：固定 5x10 海滩，100 个占位波次由 GodRun 接管。
function M.plan(opts)
	opts = opts or {}
	local difficulty = opts.difficulty or "easy"
	local process = opts.process or "god"
	local hell = opts.hell == true
	local starter = opts.starter or "Peashooter"
	local seed = tonumber(opts.seed) or 20261218
	local scene_key = hell and "LavaBeach" or "NormalBeach"
	local ok, Board = pcall(require, "src.core.board")
	local board = ok and Board.of and Board.of(scene_key) or nil
	local waves = {}
	for i = 1, 100 do waves[i] = { at = 0, list = {} } end
	return {
		id = hell and M.HELL.stage_id or nil,
		name = hell and "诸神进化：炼狱" or "诸神：进化",
		kind = hell and "god_hell" or "god",
		mode = "god",
		sceneKey = scene_key,
		board = board,
		seed = seed,
		sun = 500,
		deck = { M.unit_id(starter) },
		waves = waves,
		hp_mult = (M.DIFFICULTY[difficulty] or M.DIFFICULTY.easy).hp_mult,
		speed_mult = 1,
		glove_enabled = true,
		glove_cd = 10,
		hammer_enabled = true,
		card_slots = nil,
		god = {
			difficulty = difficulty, process = process, hell = hell,
			starter = starter, seed = seed,
		},
	}
end

M.MAP_SCENES = {
	[0] = "NormalBeach",
	[1] = "Night",
	[31] = "Day",
	[41] = "Day",
	[42] = "Night",
	[43] = "NormalBeach",
	[46] = "LavaBeach",
}

function M.assets(level)
	local plants, seen = {}, {}
	local function add_plant(kind)
		if kind and not seen[kind] then seen[kind] = true; plants[#plants + 1] = kind end
	end
	-- 诸神可在局内招募任何已解锁植物，换位面后还会出全部领袖；
	-- 流式门控要一次带齐图鉴植物/领袖，避免未预载的实体隐形。
	for id, st in pairs(M.plant_stats or {}) do
		-- 缺美术的植物（如尚未导入骨架的超质变植物）不进入预载清单。
		if not (st.art and st.art.missing) then add_plant(M.unit_id(id)) end
	end
	for _, kind in ipairs(M.INITIAL_PLANTS) do add_plant(M.unit_id(kind)) end
	local zombies = {}
	local zseen = {}
	local function add_z(kind)
		if kind and not zseen[kind] then zseen[kind] = true; zombies[#zombies + 1] = kind end
	end
	for _, kind in ipairs({ "NormalZombie", "ConeZombie", "BucketZombie", "DoorZombie",
		"PaperZombie", "FootballZombie", "PolevaulterZombie", "JacksonZombie" }) do add_z(kind) end
	for id in pairs((M.stats and M.stats.zombies) or {}) do add_z(id) end
	-- 4.1 各编队每档波次名单里的僵尸都要预载，否则未进图鉴的编队专属僵尸会隐形。
	local waves = M.raw.waves
	if waves and waves.formations then
		for _, formation in pairs(waves.formations) do
			for _, roster in pairs(formation.waves or {}) do
				for _, kind in ipairs(roster) do add_z(kind) end
			end
		end
	end
	for _, kind in ipairs({ "HorseBoss", "UltimateHorse2", "ZombieBoss", "ZombieBoss2",
		"FootballBoss", "JacksonDriverBoss", "SnowBoss", "DrownBoss", "UltimateFootballDrownBoss" }) do
		add_z(kind)
	end
	return {
		kind = "god",
		sceneKey = level and level.sceneKey or "NormalBeach",
		mapScenes = M.MAP_SCENES,
		usePlant = plants,
		zombiesToAppear = zombies,
		prePlant = {},
	}
end

return M
