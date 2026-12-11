-- 多包精灵注册表：build/atlas/{ui,battle,cards}.dl
--
-- 引擎（soluna spritemgr）没有图集卸载 API；每次 load_sprites 会把最后一页
-- 整体重排、整页重传（不新开页，装不下才溢出）。所以包数固定为 3 个、
-- 启动时一次装满；这里只做「加载 + 查表」，不做释放。
--
-- 上游 issue #128（同帧多次 load_sprites 只保留一个上传槽位、前面的页静默丢失）
-- 已由 f5b0ece 修好（改成按 texid 合并待上传页），当前 pin（899cca4）已包含；
-- 实测同一帧连续 load 三个包正常（3rd/soluna/test/load_sprites_multicall.game），
-- 因此不再需要「一帧一包」的串行化。详见 docs/issue-image-upload-slot.md。
--
-- 多包加载曾依赖 patches/soluna/0001-spritemgr-repack-coords.patch
-- （上游 76ebe61 的 gen_rect_uv 会把旧 x 留在高 16 位，第二个包起坐标越界）；
-- 该 bug 已由上游 aad3079 修好，补丁已删，pin 不要再降回 eaf1577 及以下。
--
-- gen/data/atlas.lua 由 tools/atlas_plan.py 生成：name -> { bundle, w, h }。
local soluna = require "soluna"

local M = {
	bundles = {},   -- 包名 -> { [sprite 名] = id }
	atlas = nil,    -- name -> { bundle, w, h }；false 表示加载失败
	order = { "ui", "battle", "cards" },
	-- PROBE: PVZ_ATLAS_ONLY=battle 时只加载一个包
	warned = {},
}

local TRACE = os.getenv("PVZ_ATLAS_TRACE") ~= nil

-- PROBE: 调试用，只载指定包，例如 PVZ_ATLAS_ONLY=battle
local only = os.getenv("PVZ_ATLAS_ONLY")
if only then
	M.order = { only }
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
		return bundle
	end
	if not M.warned[name] then
		M.warned[name] = true
		print(("warning: 图集包未加载: build/atlas/%s.dl: %s"):format(name, tostring(bundle)))
	end
	M.bundles[name] = false
	return nil
end

-- 启动时载入全部包。同一帧里连续 load 是安全的（见文件头），
-- 纹理在 render.frame 开头统一上传，之后本帧即可绘制。
function M.load()
	for _, name in ipairs(M.order) do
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
