-- 存档：通关记录 / 最近关卡 / 设置（纯 Lua，不依赖 soluna）。
--
-- 落盘位置是工作目录下的 save.json（已进 .gitignore），格式是 actboy168/json.lua。
-- 写失败（只读目录、沙箱）只告警不抛错：存档坏了不能让游戏起不来。
--
-- Web（wasm）端的 io 只落在 MEMFS，刷新即失：站点壳用浏览器 localStorage 做镜像
-- （platform/web/src/save.ts）。壳侧没有跨层调用入口，只能靠 print 标记通信，所以
-- 写成功后打一行 [SAVE-OK]；native 不注入 PVZ_SAVE_STORE，免得每次落盘都刷日志。
local json = require "3rd.jsonlua.json"
local God = require "src.modes.god"

local M = {}

M.PATH = "save.json"
M.data = nil

local save_store = os.getenv("PVZ_SAVE_STORE") == "1"

local function empty()
	return {
		version = 2,
		cleared = {},     -- [1018] = { stars = 1, time = 123.4 }；落盘时键转字符串
		last_stage = nil,
		adventure_cleared = 0, -- 累计通关数，一周目旧档可直接接续
		stats = { plays = 0, wins = 0, iz_cleared = 0, no_mower_wins = 0, planted = 0, harvests = 0 },
		settings = {},
		coins = 0,
		inventory = { fertilizer = 0, herbicide = 0, record = 0 },
		garden = {},       -- 6 盆：{ kind, growth, weed, watered }
		achievements = {}, -- id -> { unlocked = true, claimed = true }
		tips_seen = {},
		shooting = God.ensure_shooting(God.default_shooting()),
	}
end

local function copy_shooting(src)
	if type(src) ~= "table" then
		return God.ensure_shooting(God.default_shooting())
	end
	local out = {
		godCoins = src.godCoins,
		unlockedPlants = {},
		unlockedRoutes = {},
		unlockedTacticMaxEntries = {},
		difficultyClears = {},
		processClears = {},
		totalClears = src.totalClears,
		maxStage = src.maxStage,
		_initialized = src._initialized,
	}
	for k, v in pairs(type(src.unlockedPlants) == "table" and src.unlockedPlants or {}) do
		if v == true then out.unlockedPlants[k] = true end
	end
	for k, v in pairs(type(src.unlockedRoutes) == "table" and src.unlockedRoutes or {}) do
		if v == true then out.unlockedRoutes[k] = true end
	end
	for k, v in pairs(type(src.unlockedTacticMaxEntries) == "table" and src.unlockedTacticMaxEntries or {}) do
		if v == true then out.unlockedTacticMaxEntries[k] = true end
	end
	for k, v in pairs(type(src.difficultyClears) == "table" and src.difficultyClears or {}) do
		out.difficultyClears[k] = v
	end
	for k, v in pairs(type(src.processClears) == "table" and src.processClears or {}) do
		out.processClears[k] = v
	end
	return God.ensure_shooting(out)
end

-- 内容表里的真实关卡 id 白名单。缺 gen/data（宿主工具、最小构建）时返回空集，
-- 此时只按「0 秒 = 假记录」裁剪，不因 id 不存在而丢真档。
local stage_ids
local function known_stage(id)
	if not stage_ids then
		local ok, Catalog = pcall(require, "src.data.catalog")
		if ok and type(Catalog) == "table" and type(Catalog.stages) == "function" then
			local stages = Catalog.stages()
			if type(stages) == "table" and #stages > 0 then
				local set = {}
				for _, stage in ipairs(stages) do
					local sid = tonumber(stage.id)
					if sid then
						set[sid] = true
					end
				end
				stage_ids = set
			end
		end
	end
	if not stage_ids then
		return true
	end
	return stage_ids[id] == true
end

local function normalize(t)
	local d = empty()
	local pruned = false
	if type(t) ~= "table" then
		return d, pruned
	end
	d.version = 2
	if type(t.cleared) == "table" then
		for k, v in pairs(t.cleared) do
			local id = tonumber(k)
			local time = type(v) == "table" and tonumber(v.time) or nil
			local stars = type(v) == "table" and tonumber(v.stars) or nil
			-- 只认 mark_cleared 写出的形状：真实通关一定有用时（world.time），并且 id
			-- 必须是内容表里存在的关卡。旧版本把 json.null 占位当成记录写成 {stars=1,
			-- time=0}，再被落成稀疏数组/对象，于是 1..100092 全是 0 秒的假通关。
			if id and time and time > 0 and known_stage(id) then
				d.cleared[id] = { stars = stars or 1, time = time }
			else
				pruned = true
			end
		end
	end
	d.last_stage = tonumber(t.last_stage) or nil
	d.adventure_cleared = math.max(0, math.tointeger(tonumber(t.adventure_cleared) or 0) or 0)
	if type(t.stats) == "table" then
		for key in pairs(d.stats) do
			d.stats[key] = math.max(0, tonumber(t.stats[key]) or 0)
		end
	end
	if type(t.settings) == "table" then
		for k, v in pairs(t.settings) do
			d.settings[k] = v
		end
	end
	if d.settings.display_mode ~= nil and d.settings.display_mode ~= "landscape"
		and d.settings.display_mode ~= "portrait" then
		d.settings.display_mode = "landscape"
		pruned = true
	end
	d.coins = math.max(0, tonumber(t.coins) or 0)
	if type(t.inventory) == "table" then
		for k, v in pairs(d.inventory) do
			d.inventory[k] = math.max(0, tonumber(t.inventory[k]) or v)
		end
	end
	if type(t.garden) == "table" then
		for i, pot in ipairs(t.garden) do
			if type(pot) == "table" then
				d.garden[i] = {
					kind = pot.kind,
					growth = math.max(0, math.min(100, tonumber(pot.growth) or 0)),
					weed = pot.weed == true,
					watered = tonumber(pot.watered) or 0,
				}
			end
		end
	end
	if type(t.achievements) == "table" then
		for id, state in pairs(t.achievements) do
			if type(state) == "table" and state.unlocked then
				d.achievements[id] = { unlocked = true, claimed = state.claimed == true }
			end
		end
	end
	if type(t.tips_seen) == "table" then
		for id, v in pairs(t.tips_seen) do
			d.tips_seen[id] = v == true
		end
	end
	d.shooting = copy_shooting(t.shooting)
	return d, pruned
end

function M.load()
	if M.data then
		return M.data
	end
	local f = io.open(M.PATH, "rb")
	if not f then
		M.data = empty()
		return M.data
	end
	local raw = f:read("a")
	f:close()
	local ok, decoded = pcall(json.decode, raw or "")
	if ok and type(decoded) == "table" then
		local d, pruned = normalize(decoded)
		M.data = d
		if pruned then
			-- 旧档里的假通关/非法 id 只清内存不够：Web 关页时站点壳会把 MEMFS 里的
			-- 旧文件镜像回 localStorage，不重写就一直在。M.data 已就位，save 不会再
			-- 递归进 load；[SAVE-OK] 也能把干净档推回浏览器存储。
			M.save()
		end
	else
		print("[SAVE] save.json 解析失败，按空存档处理")
		M.data = empty()
	end
	return M.data
end

-- 落盘视图：cleared 的 id 键必须是字符串。actboy168/json.lua 按「首个 key 是不是
-- 字符串」判断表/数组，数字键会被写成稀疏数组（id 100093 就生成 10 万个 null、
-- 约 500KB），回读再把占位符当记录，打赢一关就会让所有更小的 id 显示已通关。
local function to_disk(d)
	local cleared = {}
	for id, rec in pairs(d.cleared) do
		if type(id) == "number" or type(id) == "string" then
			cleared[tostring(id)] = rec
		end
	end
	local out = {}
	for k, v in pairs(d) do
		out[k] = v
	end
	out.cleared = cleared
	return out
end

function M.save()
	local d = M.load()
	local ok, raw = pcall(json.encode, to_disk(d))
	if not ok then
		print("[SAVE] 编码失败: " .. tostring(raw))
		return false
	end
	local f = io.open(M.PATH, "wb")
	if not f then
		print("[SAVE] 无法写入 " .. M.PATH)
		return false
	end
	f:write(raw)
	f:close()
	if save_store then
		-- 标记必须在 f:close() 之后：壳侧读到就去 MEMFS 读文件，不能读到半截
		print "[SAVE-OK]"
	end
	return true
end

function M.cleared(id)
	local d = M.load()
	return d.cleared[tonumber(id) or id] ~= nil
end

function M.adventure_cleared()
	return M.load().adventure_cleared or 0
end

function M.complete_adventure(number)
	local d = M.load()
	if number ~= M.adventure_cleared() + 1 then
		return false
	end
	d.adventure_cleared = number
	if M.save() then
		return true
	end
	d.adventure_cleared = number - 1
	return false
end

function M.stars(id)
	local d = M.load()
	local rec = d.cleared[tonumber(id) or id]
	return rec and rec.stars or 0
end

function M.cleared_count()
	local d = M.load()
	local n = 0
	for _ in pairs(d.cleared) do
		n = n + 1
	end
	return n
end

function M.mark_play(id)
	local d = M.load()
	d.last_stage = tonumber(id) or id
	d.stats.plays = (d.stats.plays or 0) + 1
	M.save()
end

-- 通关：记录最好成绩（时间越短越好），星星按"没掉割草机 = 3"简化
function M.mark_cleared(id, seconds, stars, opts)
	opts = opts or {}
	local d = M.load()
	local sid = tonumber(id) or id
	local first = d.cleared[sid] == nil
	local prev = d.cleared[sid]
	local rec = {
		stars = math.max(1, math.min(3, stars or 1)),
		time = seconds or 0,
	}
	if prev and prev.stars and prev.stars > rec.stars then
		rec.stars = prev.stars
	end
	if prev and prev.time and prev.time > 0 and rec.time > 0 and prev.time < rec.time then
		rec.time = prev.time
	end
	d.cleared[sid] = rec
	d.stats.wins = (d.stats.wins or 0) + 1
	d.stats.iz_cleared = (d.stats.iz_cleared or 0) + (opts.iz and 1 or 0)
	if opts.mowers_used ~= nil and opts.mowers_used == 0 then
		d.stats.no_mower_wins = (d.stats.no_mower_wins or 0) + 1
	end
	d.stats.planted = (d.stats.planted or 0) + (tonumber(opts.planted) or 0)
	-- 金币：首次通关 +20，重复 +5；IZ 首次 +30，重复 +5。
	local gain = first and (opts.iz and 30 or 20) or 5
	d.coins = (d.coins or 0) + gain
	d.last_stage = sid
	M.save()
	return rec
end

function M.last_stage()
	return M.load().last_stage
end

-- 值没变就不落盘：音量滑条每次拖动都会调进来，写文件和 Web 端镜像都不该按帧触发。
function M.set(key, value)
	local d = M.load()
	if d.settings[key] == value then
		return
	end
	d.settings[key] = value
	M.save()
end

function M.get(key, default)
	local d = M.load()
	local v = d.settings[key]
	if v == nil then
		return default
	end
	return v
end

-- 显示模式只影响呈现；旧档和非法值始终退回横版。
function M.display_mode()
	return M.get("display_mode", "landscape") == "portrait" and "portrait" or "landscape"
end

-- 关卡 tips 只弹一次；旧档仍读 settings 里的 tip_seen_*。
function M.tip_seen(id)
	local d = M.load()
	local key = tostring(id)
	if d.tips_seen[key] then
		return true
	end
	return d.settings["tip_seen_" .. key] == true
end

function M.mark_tip_seen(id)
	local d = M.load()
	d.tips_seen[tostring(id)] = true
	M.save()
end

function M.coins()
	return M.load().coins or 0
end

function M.add_coins(n)
	local d = M.load()
	d.coins = math.max(0, (d.coins or 0) + (tonumber(n) or 0))
	M.save()
	return d.coins
end

function M.spend_coins(n)
	local d = M.load()
	n = math.max(0, tonumber(n) or 0)
	if (d.coins or 0) < n then
		return false, "金币不足"
	end
	d.coins = d.coins - n
	M.save()
	return true, d.coins
end

function M.inventory(key)
	return M.load().inventory[key] or 0
end

function M.add_item(key, n)
	local d = M.load()
	d.inventory[key] = (d.inventory[key] or 0) + (tonumber(n) or 0)
	M.save()
	return d.inventory[key]
end

function M.use_item(key, n)
	local d = M.load()
	n = math.max(1, tonumber(n) or 1)
	if (d.inventory[key] or 0) < n then
		return false
	end
	d.inventory[key] = d.inventory[key] - n
	M.save()
	return true
end

function M.add_stat(key, n)
	local d = M.load()
	d.stats[key] = (d.stats[key] or 0) + (tonumber(n) or 0)
	M.save()
	return d.stats[key]
end

function M.garden()
	return M.load().garden
end

function M.save_garden(list)
	local d = M.load()
	d.garden = list or {}
	M.save()
end

function M.achievement(id)
	return M.load().achievements[id]
end

function M.unlock_achievement(id)
	local d = M.load()
	local got = d.achievements[id]
	if got and got.unlocked then
		return false
	end
	d.achievements[id] = { unlocked = true, claimed = false }
	M.save()
	return true
end

function M.claim_achievement(id)
	local d = M.load()
	local got = d.achievements[id]
	if not (got and got.unlocked) or got.claimed then
		return false
	end
	got.claimed = true
	M.save()
	return true
end

-- 清除进度：通关记录 / 统计 / 金币 / 库存 / 花园 / 成就 / tips 归零，重新落盘。
-- 设置（语言、音量、静音、自动拾取）原样保留：这是「重置进度」而不是「恢复出厂」，
-- 玩家想连设置一起清就去删 save.json（Web 端清站点数据）。
function M.clear_progress()
	local d = M.load()
	local settings = d.settings
	M.data = empty()
	M.data.settings = settings or {}
	M.save()
	return M.data
end

-- 诸神：进化存档读写。余额与解锁都落在这里，购买/结算写盘失败可回滚。
function M.shooting()
	return M.load().shooting
end

function M.god_coins()
	return M.shooting().godCoins or 0
end

function M.god_add_coins(n)
	local s = M.shooting()
	s.godCoins = math.max(0, (s.godCoins or 0) + (tonumber(n) or 0))
	M.save()
	return s.godCoins
end

-- 胜利第一阶段：先给币并落盘（拾取奖杯前余额就要更新）。
function M.god_award(coins)
	local s = M.shooting()
	s.godCoins = math.max(0, (s.godCoins or 0) + (tonumber(coins) or 0))
	local ok = M.save()
	if not ok then
		s.godCoins = math.max(0, s.godCoins - (tonumber(coins) or 0))
	end
	return ok
end

-- 胜利第二阶段：拾取奖杯后才写通关次数/难度/进程记录。
function M.god_record_clear(difficulty, process)
	local s = M.shooting()
	s.difficultyClears[difficulty] = (s.difficultyClears[difficulty] or 0) + 1
	if process and God.PROCESS[process] and not God.PROCESS[process].endless then
		s.processClears[process] = (s.processClears[process] or 0) + 1
	end
	s.totalClears = (s.totalClears or 0) + 1
	local ok = M.save()
	if not ok then
		s.difficultyClears[difficulty] = math.max(0, (s.difficultyClears[difficulty] or 1) - 1)
		if process and God.PROCESS[process] and not God.PROCESS[process].endless then
			s.processClears[process] = math.max(0, (s.processClears[process] or 1) - 1)
		end
		s.totalClears = math.max(0, (s.totalClears or 1) - 1)
	end
	return ok
end

function M.god_set_max_stage(stage)
	local s = M.shooting()
	stage = math.max(0, math.floor(tonumber(stage) or 0))
	if stage <= (s.maxStage or 0) then
		return true
	end
	s.maxStage = stage
	local ok = M.save()
	if not ok then
		s.maxStage = math.max(0, stage - 1)
	end
	return ok
end

-- 图鉴购买：先扣币+记解锁，存盘失败恢复原币与解锁集合。
function M.god_buy(kind, key)
	local s = M.shooting()
	local snapshot = copy_shooting(s)
	local ok, cost, reason = God.buy(s, kind, key)
	if not ok then
		return false, cost, reason
	end
	if not M.save() then
		M.data.shooting = snapshot
		return false, cost, "save"
	end
	return true, cost, nil
end

-- 测试用：清空内存态（不删文件）
function M.reset()
	M.data = nil
end

return M
