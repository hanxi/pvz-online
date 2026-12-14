-- 外部材质（perspective_quad）command stream 的缓存层。
--
-- 为什么要单独一层：pqmat.sprite() 在创建时就把 sprite 的 rect/uv 烘进 stream，
-- 而引擎每次 load_sprites 都会重排图集最后一页，同一个 sprite id 的 uv 会变
-- （见 docs/engine-notes.md 第 5 节）。所以任何缓存都必须按图集代数
-- （src/view/sprites.lua 的 epoch）整体失效，否则换关/补包后会用旧坐标采样到
-- 图集别处——实机表现为植物或背景周围多出一块淡色矩形。
--
-- 以前 rig.lua 与 battle.lua 各自实现一份，新增调用点很容易漏掉失效逻辑；
-- 现在统一从 M.sprite 取 stream，缓存与失效只在这里发生。
local sprites = require "src.view.sprites"

local M = {}

local cache = {}
local epoch = -1

local function material()
	local ok, mod = pcall(require, "ext.material.perspective_quad")
	return ok and mod or nil
end

-- 参数量化：动画曲线逐帧变化，不量化会把缓存撑爆；1% 的误差在屏幕上不可见。
local function quant(v, scale)
	return math.floor((v or 0) * scale + (v and v < 0 and -0.5 or 0.5))
end

-- 返回可交给 batch:add(stream, x, y) 的 stream；材质不可用/创建失败返回 nil。
-- opts: { sin_angle, cos_angle, scale_x, scale_y, brightness }，与材质载荷同口径。
function M.sprite(id, opts)
	local pqmat = material()
	if not pqmat or not id or (opts.brightness and not pqmat.supports_brightness) then
		return nil
	end
	if sprites.epoch ~= epoch then
		epoch = sprites.epoch
		cache = {}
	end
	local key = string.format("%d|%d|%d|%d|%d|%d",
		id,
		quant(opts.sin_angle, 1000),
		quant(opts.cos_angle, 1000),
		quant(opts.scale_x, 100),
		quant(opts.scale_y, 100),
		quant(opts.brightness or 1, 10))
	local got = cache[key]
	if got == nil then
		local ok, stream = pcall(pqmat.sprite, id, opts)
		got = (ok and stream) or false
		cache[key] = got
	end
	return got or nil
end

-- 给单测用：当前缓存的条目数
function M.count()
	local n = 0
	for _ in pairs(cache) do
		n = n + 1
	end
	return n
end

return M
