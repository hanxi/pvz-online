-- 多包精灵注册表：build/atlas/<包名>.dl
--
-- 图集页只增不减：引擎没有卸载 API，每次 load_sprites 会重排并整页重传最后一页
-- （texture_n 是最后一页的页号）。包因此按「装载时机」分：cards 单包，
-- battle_00.. 是同一 bank 里顺序追加的小包。口径与代价见 docs/engine-notes.md 第 5 节。
-- UI 已完全自绘（src/ui/theme.lua），不再有 ui 图集。
-- native 与 PVZ_STREAM=0 一帧内 load() 全部（已验证）；Web 首屏 boot 为空，
-- cards/battle 由 src/boot/assets.lua 门控在进关/进选关前 ensure。
--
-- 上游 issue #128（同帧多次 load_sprites 只保留一个上传槽位、前面的页静默丢失）
-- 已由 f5b0ece 修好（改成按 texid 合并待上传页），当前 pin（bf26cfc）已包含，
-- 不需要「一帧一包」的串行化。详见 docs/issue-image-upload-slot.md。
--
-- 多包加载曾依赖 patches/soluna/0001-spritemgr-repack-coords.patch
-- （上游 76ebe61 的 gen_rect_uv 会把旧 x 留在高 16 位，第二个包起坐标越界）；
-- 该 bug 已由上游 aad3079 修好，补丁已删，pin 不要再降回 eaf1577 及以下。
--
-- gen/data/atlas.lua 由 tools/atlas_plan.py 生成：name -> { bundle, w, h }。
local soluna = require "soluna"

local function stream_data()
	local ok, data = pcall(require, "gen.data.stream")
	return (ok and type(data) == "table") and data or nil
end

local STREAM = stream_data()
-- 包顺序（也是预取顺序）来自构建期；缺 stream.lua 的老构建退回战斗包口径
local ORDER = (STREAM and STREAM.order) or { "cards", "battle_00" }
local BOOT = (STREAM and STREAM.boot) or {}

local M = {
	bundles = {},   -- 包名 -> { [sprite 名] = id }
	atlas = nil,    -- name -> { bundle, w, h }；false 表示加载失败
	order = ORDER,
	boot = BOOT,
	-- 图集代数：每成功装入一个包 +1。引擎每次 load_sprites 都会把最后一页重排，
	-- 已注册 sprite 的 rect/uv 随之改变；把 uv 烘进外部材质 stream 的缓存
	-- （rig.lua 的 ext_streams、battle 的 bg_streams）必须按这个代数失效，
	-- 否则换关/补包后继续用旧 uv，会采样到图集别处（植物周围多一块淡色矩形）。
	epoch = 0,
	-- PROBE: PVZ_ATLAS_ONLY=battle 时只加载一个包
	warned = {},
}

local TRACE = os.getenv("PVZ_ATLAS_TRACE") ~= nil

-- PROBE: 调试用，只载指定包，例如 PVZ_ATLAS_ONLY=battle_00
local only = os.getenv("PVZ_ATLAS_ONLY")
if only then
	M.order = { only }
	M.boot = { only }
end

local function atlas_table()
	if M.atlas == nil then
		local ok, t = pcall(require, "gen.data.atlas")
		M.atlas = (ok and type(t) == "table") and t or false
	end
	return M.atlas or nil
end

-- 载入某个包（已载入返回缓存，失败返回 nil，同一个包只警告一次）
function M.ensure(name)
	local cached = M.bundles[name]
	if cached ~= nil then
		return cached or nil
	end
	local t0 = os.clock()
	local ok, bundle = pcall(soluna.load_sprites, "build/atlas/" .. name .. ".dl")
	if TRACE then
		local n = 0
		if ok and type(bundle) == "table" then
			for _ in pairs(bundle) do
				n = n + 1
			end
		end
		print(("[ATLAS] %s ok=%s %d sprites %.3fs"):format(
			name, tostring(ok), n, os.clock() - t0))
	end
	if ok and type(bundle) == "table" then
		M.bundles[name] = bundle
		M.epoch = M.epoch + 1
		return bundle
	end
	if not M.warned[name] then
		M.warned[name] = true
		print(("warning: 图集包未加载: build/atlas/%s.dl: %s"):format(name, tostring(bundle)))
	end
	M.bundles[name] = false
	return nil
end

-- 启动时载入全部包（native / PVZ_STREAM=0）。同一帧里连续 load 是安全的
-- （见文件头），纹理在 render.frame 开头统一上传，之后本帧即可绘制。
function M.load()
	for _, name in ipairs(M.order) do
		M.ensure(name)
	end
	return true
end

-- Web 首屏不载任何图集（已无 ui 包）；cards/battle 由 src/boot/assets.lua 按场景 ensure
function M.load_boot()
	for _, name in ipairs(M.boot) do
		M.ensure(name)
	end
	return true
end

-- 包是否已载入；返回 bundle 或 nil（骨骼部件用）
function M.bundle(name)
	return M.bundles[name] or nil
end

-- 还没载入完的包数（调试/门禁用）
function M.pending()
	local n = 0
	for _, name in ipairs(M.order) do
		if M.bundles[name] == nil then
			n = n + 1
		end
	end
	return n
end

function M.get(name)
	local atlas = atlas_table()
	local info = atlas and atlas[name]
	if info then
		local bundle = M.bundles[info.bundle]
		return bundle and bundle[name] or nil
	end
	-- 表里没有的（如骨骼部件 p<sid> 漏配）再退化为顺序查已载入的包
	for _, b in ipairs(M.order) do
		local bundle = M.bundles[b]
		if bundle and bundle[name] then
			return bundle[name]
		end
	end
	return nil
end

function M.size(name)
	local atlas = atlas_table()
	local info = atlas and atlas[name]
	if info then
		return info.w, info.h
	end
	return 0, 0
end

-- 图集里是否登记过这个名字（不代表所在包已载入）。
-- 用来区分"本帧还没轮到上传"与"确实没有这张图"，前者不能缓存成无外观。
function M.known(name)
	local atlas = atlas_table()
	return atlas ~= nil and atlas[name] ~= nil
end

-- 预算记账：引擎无卸载，只能统计不能释放，超预算靠构建期判定
function M.budget()
	local rows, total = {}, 0
	for _, name in ipairs(M.order) do
		local bundle = M.bundles[name]
		local n = 0
		if bundle then
			for _ in pairs(bundle) do
				n = n + 1
			end
		end
		total = total + n
		rows[#rows + 1] = { name = name, sprites = n, loaded = bundle ~= nil }
	end
	return rows, total
end

return M
