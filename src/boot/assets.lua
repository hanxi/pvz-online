-- Web 边玩边下与 Android 按需装包共用场景资源门控。
--
-- 分工：
--   场景按实际需要把缺失文件交给 Web 壳，由壳下载并写进 MEMFS；
--   门控只做就绪检查、进度和超时降级，避免在渲染任务里等待网络。
--
-- Android 从 APK 读取场景所需的包，避免启动时让全量图集和字形图集一起上传。
-- 桌面默认由 src/main.lua 走 sprites.load() 装入全部包。
-- 开关口径（优先级从高到低）：
--   PVZ_STREAM=0            强制关（任何端）
--   PVZ_STREAM=1            强制开（其它端也能做边玩边下）
--   gen/data/stream.lua 的 mode
--                           stream = 启动只拿 boot（Web 默认）；all = 这个构建不走流式
--
-- 口径来自 gen/data/stream.lua（tools/atlas_plan.py 生成）：
--   streams.mode                   "stream" | "all"
--   streams.common = "battle_00"   任何一关都要的包（背景/弹道/特效）
--   streams.bundles[name].initial  是否属于「小包预置」（--initial-levels N）
--   streams.entities[id].bundles   实体部件所在的包（共享部件可能在更早的包）
--   streams.entities[id].rig       骨架表（gen/rigs/tier_<包>.lua，随包下载）
--   streams.scenes[sceneKey]       场景背景所在的包
local M = {}

M.timeout = tonumber(os.getenv("PVZ_STREAM_TIMEOUT") or "") or 60
-- 连续超时几次才全局降级：一次网络抖动不该把整局都变成「缺资源模式」。
-- PVZ_STREAM_STRICT=1 则永不降级（宁可等，不错图）。
M.strikes = tonumber(os.getenv("PVZ_STREAM_STRIKES") or "") or 2
M.strict = os.getenv("PVZ_STREAM_STRICT") == "1"
M.degraded = false
M.timeouts = 0
-- 就绪检查频率（帧）。每次检查都是 cross-thread 的 stat，60Hz 全扇没必要
M.poll = 6

local stream_data

local function load_stream()
	if stream_data == nil then
		local ok, data = pcall(require, "gen.data.stream")
		stream_data = (ok and type(data) == "table") and data or false
	end
	return stream_data or nil
end

local ok_soluna, soluna = pcall(require, "soluna")
local platform = (ok_soluna and type(soluna) == "table") and soluna.platform or nil
local force = os.getenv("PVZ_STREAM")
local stream_table = load_stream()
local mode = (stream_table and stream_table.mode) or "stream"

M.platform = platform
M.mode = mode
M.enabled = mode == "stream" and force ~= "0"
	and (force == "1" or platform == "wasm" or platform == "android")

local ready_cache = {}

local function file_exists(path)
	if platform == "android" then
		return require("soluna.file").exist(path) == true
	end
	local ok, lfs = pcall(require, "soluna.lfs")
	if not ok or type(lfs) ~= "table" then
		return false
	end
	local ok2, attr = pcall(lfs.attributes, path)
	return ok2 and attr ~= nil
end

-- 测试替换点：默认用 soluna.lfs 探文件
M.check = file_exists

function M.stream()
	return load_stream()
end

-- 连续超时计数；返回「是否已全局降级」
function M.note_timeout()
	M.timeouts = M.timeouts + 1
	if not M.strict and M.timeouts >= M.strikes then
		M.degraded = true
	end
	return M.degraded
end

-- 一次成功门控就把连续计数清零（只有「连着失败」才降级）
function M.note_ready()
	M.timeouts = 0
end

function M.ready(path)
	if ready_cache[path] then
		return true
	end
	local ok = M.check(path)
	if ok then
		ready_cache[path] = true
	end
	return ok
end

function M.request(files, prefetch)
	if not M.enabled or M.platform ~= "wasm" then
		return
	end
	local missing = {}
	for _, path in ipairs(files) do
		if not M.ready(path) then
			missing[#missing + 1] = path
		end
	end
	if #missing > 0 then
		local json = require "3rd.jsonlua.json"
		local tag = prefetch and "[ASSET-PREFETCH]" or "[ASSET-NEED]"
		print(tag .. " " .. json.encode(missing))
	end
end

function M.bundle(name)
	local s = M.stream()
	return s and s.bundles and s.bundles[name] or nil
end

function M.bundle_files(name)
	local info = M.bundle(name)
	if not info then
		return { "build/atlas/" .. name .. ".dl" }
	end
	return info.files or { info.dl }
end

function M.bundle_bytes(name)
	local info = M.bundle(name)
	return info and info.bytes or 0
end

local ENTITY_LISTS = { "usePlant", "zombiesToAppear", "izZombies", "presentPlants" }
local PLACEMENT_LISTS = { "prePlant", "izPlants" }

local function make_need(files, bundles, label, fonts)
	return { files = files, bundles = bundles, label = label, fonts = fonts }
end

M.make_need = make_need

-- 关卡需要的文件；不启用流式时返回 nil（调用方直接进场景）
function M.level_need(stage_id, authored, extra_zombies)
	if not M.enabled then
		return nil
	end
	local s = M.stream()
	if not s then
		return nil
	end
	local Catalog = require "src.data.catalog"
	local stage, detail = authored, authored
	if not authored and stage_id then
		stage = Catalog.stage(stage_id)
		detail = Catalog.stage_detail(stage_id)
	end
	detail = detail or {}

	local files, bundles, seen_bundle, seen_file = {}, {}, {}, {}
	local function add_file(path)
		if path and not seen_file[path] then
			seen_file[path] = true
			files[#files + 1] = path
		end
	end
	local function add_bundle(name)
		if not name or seen_bundle[name] then
			return
		end
		seen_bundle[name] = true
		bundles[#bundles + 1] = name
		for _, path in ipairs(M.bundle_files(name)) do
			add_file(path)
		end
	end

	if not stage then
		-- PVZ_SCENE=battle 这类调试入口没有关卡 id：保守地等全部包
		for _, name in ipairs(s.order or {}) do
			add_bundle(name)
		end
		return make_need(files, bundles, "正在准备资源")
	end

	add_bundle(s.common)
	add_bundle "cards"     -- HUD 卡面立绘

	local ids = {}
	for _, kind in ipairs(extra_zombies or {}) do
		ids[#ids + 1] = kind
	end
	for _, key in ipairs(ENTITY_LISTS) do
		for _, id in ipairs(detail[key] or {}) do
			ids[#ids + 1] = id
		end
	end
	-- 配方关也可能刷出候选表之外的保底普僵和固定旗手。
	if stage.kind == "level" and detail.levelType ~= 11 then
		ids[#ids + 1] = "NormalZombie"
		if (detail.maxWave or 20) >= 10 then
			ids[#ids + 1] = "FlagZombie"
		end
	end
	for _, key in ipairs(PLACEMENT_LISTS) do
		for _, item in ipairs(detail[key] or {}) do
			if item.id then
				ids[#ids + 1] = item.id
			end
		end
	end

	local ok_rules, Rules = pcall(require, "src.battle.rules")
	-- 客户端教程关 / 空卡池会走 Build 的起步卡组；need 必须跟同一份卡组对齐，
	-- 否则起步卡组里的向日葵、寒冰射手（部件在 battle_01）不会被装载。
	local playable = false
	for _, id in ipairs(detail.usePlant or {}) do
		if ok_rules and Rules.plants and Rules.plants[id] then
			playable = true
			break
		end
	end
	if not playable and (not stage or stage.kind ~= "customIZ") then
		local ok_build, Build = pcall(require, "src.modes.build")
		if ok_build and Build.starter_deck then
			for _, id in ipairs(Build.starter_deck()) do
				ids[#ids + 1] = id
			end
		end
	end
	-- 波次会按地形切换陆地和泳圈形态，套娃脱甲也会换形。
	if ok_rules and type(Rules.zombies) == "table" then
		local seen = {}
		for _, id in ipairs(ids) do
			seen[id] = true
		end
		local function add_entity(id)
			if id and not seen[id] then
				seen[id] = true
				ids[#ids + 1] = id
			end
		end
		for _, id in ipairs(ids) do
			local def = Rules.zombies[id]
			add_entity(def and def.water_form)
			add_entity(Rules.wave_routes.land_forms[id])
			add_entity(Rules.doll_next[id])
			add_entity(def and (def.vault_minion or def.dance_minion))
			if id == "SuperDriver" then
				add_entity("DriverZombie")
			elseif id == "JacksonDriver" then
				for _, child in ipairs(Rules.jackson_driver_summons) do add_entity(child.kind) end
			end
			if id == "MachineNutZombie" then
				add_entity("ImpZombie")
				add_entity("MachineNut-3")
			elseif id == "PresentZombie" then
				add_entity(Rules.zombie_gift.land)
				for _, form in ipairs(Rules.zombie_gift.water) do
					add_entity(form)
				end
			elseif id == Rules.zombie_gift.land then
				for _, kind in ipairs(Rules.zombie_gift.contents) do
					add_entity(kind)
				end
			elseif id == "ProtalZombie" then
				for _, kind in ipairs(Rules.chrono_zombie.summons) do
					add_entity(kind)
				end
			end
			if Rules.portal_heart_carriers[id] then
				add_entity("PortalPlant")
			end
		end
		if seen.PortalPlant then
			for _, id in ipairs(ids) do
				local result = Rules.portal_heart_fusions[id]
				if result and Rules.plants[result] then
					add_entity(result)
				end
			end
		end
	end
	for _, id in ipairs(ids) do
		local info = s.entities and s.entities[id]
		if not info and s.entities and ok_rules then
			info = s.entities[Rules.plant_art_fallback[id]]
		end
		if info then
			for _, name in ipairs(info.bundles or {}) do
				add_bundle(name)
			end
			add_file(info.rig)
		end
	end
	if stage.sceneKey and s.scenes then
		local art_key = require("src.core.scenes").art_key(stage.sceneKey)
		add_bundle(s.scenes[art_key])
		-- 旅行换位面不会重新进入战斗，首屏就要带齐后续位面背景。
		for _, key in pairs(stage.mapScenes or {}) do
			add_bundle(s.scenes[key])
		end
	end

	return make_need(files, bundles, "正在准备本关资源")
end

-- 选关页：卡面立绘（字体已走系统字体，不再单独等字体包）
function M.hub_need()
	if not M.enabled then
		return nil
	end
	local s = M.stream()
	if not s then
		return nil
	end
	local files = {}
	for _, path in ipairs(M.bundle_files "cards") do
		files[#files + 1] = path
	end
	return make_need(files, { "cards" }, "正在准备关卡列表")
end

local function files_ready(files)
	for _, path in ipairs(files) do
		if not M.ready(path) then
			return false
		end
	end
	return true
end

-- 所有文件都到本地了吗（到了就不用挂起场景）
function M.all_ready(need)
	return not need or files_ready(need.files or {})
end

local Gate = {}
Gate.__index = Gate

-- 挂起门：返回 nil 表示不用等（未启用/无需资源/已经全就绪）
function M.gate(need, opts)
	if not M.enabled or not need or #(need.files or {}) == 0 then
		return nil
	end
	if M.all_ready(need) then
		return nil
	end
	-- 降级只跳过等待，后续仍可下载并在下次进场时装载。
	M.request(need.files)
	if M.degraded then
		return nil
	end
	return setmetatable({
		files = need.files,
		bundles = need.bundles or {},
		label = need.label or "正在准备资源",
		elapsed = 0,
		done = 0,
		total = #need.files,
		timeout = (opts and opts.timeout) or M.timeout,
	}, Gate)
end

function Gate:update(dt)
	self.elapsed = self.elapsed + (dt or 0)
	self.ticks = (self.ticks or 0) + 1
	local poll = M.poll or 1
	-- 降频检查：ready 最多晚 poll 帧（~poll/60 秒）被发现
	if self.ticks == 1 or self.ticks % poll == 0 then
		local done = 0
		for i = 1, #self.files do
			if M.ready(self.files[i]) then
				done = done + 1
			end
		end
		self.done = done
		if done >= #self.files then
			return "ready"
		end
	end
	if self.elapsed >= self.timeout then
		return "timeout"
	end
	return "waiting"
end

-- 超时或降级时也会进场景，只把清单和页图都到齐的包装进引擎。
-- 否则引擎读不到文件，sprites.ensure 还会把这次失败记到本次运行结束。
-- 图集页上传发生在下一帧 render.frame 开头，所以调用方要隔一帧再进场景
-- （见 src/app.lua 的 settle 分支）。
function M.install(need)
	if not need then
		return
	end
	local sprites = require "src.view.sprites"
	for _, name in ipairs(need.bundles or {}) do
		if sprites.ensure and files_ready(M.bundle_files(name)) then
			sprites.ensure(name)
		end
	end
	if need.fonts then
		local fonts = require "src.boot.fonts"
		for _, key in ipairs(need.fonts) do
			fonts.ensure(key)
		end
	end
end

function Gate:progress()
	return self.done, self.total
end

function Gate:draw(batch)
	local Progress = require "src.ui.progress"
	Progress.draw(batch, self.label, self.done, self.total)
end

-- 跨线程写入探针：站点壳在 soluna 启动之后写这个文件（platform/web/src/main.ts），
-- 两秒内读不到就说明「主线程后写的文件 Lua worker 看不见」，边玩边下不成立，
-- 直接报错并降级，而不是让玩家对着进度条等到 60s 超时。
local PROBE = "__pvz_stream_probe"
local probe_frames, probe_done = 0, false

function M.tick()
	if probe_done or platform ~= "wasm" or not M.enabled or not M.stream() then
		return
	end
	probe_frames = probe_frames + 1
	if probe_frames < 120 then
		return
	end
	probe_done = true
	if M.check(PROBE) then
		print("[assets] 跨线程写入可见，运行期预取可用")
	else
		print("[assets] 读不到启动后写入的文件，边玩边下不可用，已降级")
		M.degraded = true
	end
end

-- 测试用：清掉就绪缓存与流式表缓存
function M.reset()
	ready_cache = {}
	stream_data = nil
	M.degraded = false
	M.timeouts = 0
	probe_frames, probe_done = 0, false
end

return M
