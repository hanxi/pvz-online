-- 竖版方向美术的分层绘制：把 tools/facing_layers.py 切出来的层按父子关系摆出来。
--
-- 每层有自己的挂点（美术像素、整图坐标）和父层：最下层是根，上层挂在下层的接缝上，
-- 于是头、躯干、茎、叶能相对运动。动作不是关键帧，而是每层一组正弦参数
-- （sway 摆角 / bob 位移 / squash 挤压），按世界时间连续求值；射击、啃咬这类
-- 一次性动作由调用方传 action_u 叠加一次前冲。
--
-- 层图与静态方向图同一条链：走图集与流式分包（tools/atlas_plan.py 把
-- fx_facing_<实体>_<朝向>_l<层号> 并进该实体自己的包）。任何一层没装上时整层都不画，
-- 返回 false 让调用方退回静态方向图——宁可这一帧不动，也不要画一半层。
local sprites = require "src.view.sprites"
local pq_stream = require "src.view.pq_stream"

local M = {}

local DEG = math.pi / 180
local TWO_PI = math.pi * 2
-- 一次性动作的前冲幅度（占整图高度的比例）与伴随的挤压
local ACTION_PUSH, ACTION_SQUASH = 0.07, 0.06
-- 挤压小于这个幅度就不走外部材质（1% 以内屏幕上看不出来，省一次 stream）
local SQUASH_EPS = 0.004

local epoch = -1
local resolved = {}   -- [层表] = { [层号] = sprite id }；false = 图集里根本没有这套层

local function resolve(set)
	-- 图集代数变了（换关/补包会重排末页）就整体重解析
	if sprites.epoch ~= epoch then
		epoch = sprites.epoch
		resolved = {}
	end
	local got = resolved[set]
	if got ~= nil then
		return got or nil
	end
	local ids = {}
	for i, layer in ipairs(set.layers) do
		local id = sprites.get(layer.sprite)
		if not id then
			if not sprites.known(layer.sprite) then
				resolved[set] = false   -- 图集里没有：这套层永远用不了
			end
			return nil                  -- 只是包还没装上：这一帧先不画
		end
		ids[i] = id
	end
	resolved[set] = ids
	return ids
end

-- 一层的周期参数：返回 (摆角弧度, 纵向位移像素, 挤压量)
local function wave(period, t, sway, bob, wave_kind, freq, phase, squash, s)
	local a = TWO_PI * (t / period * freq + phase)
	local sn = math.sin(a)
	local w = wave_kind == 1 and math.abs(sn) or sn
	return sway * DEG * sn, -bob * w * s, squash * sn
end

-- 画一层：绕挂点旋转，挤压/亮度走 perspective_quad 外部材质
local function draw_layer(batch, id, s, rot, px, py, offx, offy, squash, brightness)
	local stream
	if math.abs(squash) > SQUASH_EPS or brightness then
		local sx, sy = 1 + squash, 1 - squash
		stream = pq_stream.sprite(id, {
			sin_angle = 0, cos_angle = 1, scale_x = sx, scale_y = sy, brightness = brightness,
		})
		if stream then
			batch:layer(s, rot, px, py)
			batch:add(stream, offx * sx, offy * sy)
			batch:layer()
			return
		end
	end
	-- 材质不可用（宿主单测 / 没编 pvzmat）：退核心批处理，挤压与亮度丢掉但位置不变
	batch:layer(s, rot, px, py)
	batch:add(id, offx, offy)
	batch:layer()
end

-- opts: { brightness = 数值, action_u = 0..1（一次性动作进度，可为 nil）,
--         action_dir = -1（植物朝上冲）/ 1（僵尸朝下扑），默认 -1 }
-- 返回 true 表示真的画出来了；false 表示层图/静态图还没就绪，调用方自己退回静态方向图。
function M.draw(batch, set, art, x, y, height, t, opts)
	opts = opts or {}
	local s = height / set.h
	-- 静态方向图的口径：脚底中心对齐 (x, y)（与 actors 的 draw_portrait 一致）
	local left = x - set.w * s / 2
	local top = y - set.h * s
	local brightness = opts.brightness

	local push, action_squash = 0, 0
	if opts.action_u then
		local k = math.sin(math.pi * math.min(1, math.max(0, opts.action_u)))
		push = (opts.action_dir or -1) * ACTION_PUSH * set.h * k
		action_squash = ACTION_SQUASH * k
	end

	if #set.layers == 0 then
		-- 整块角色（坚果、花盆这类找不到接缝的）：一张静态图按整身参数绕脚底摆
		local id = sprites.get(art)
		if not id then
			return false
		end
		local w = set.whole
		local rot, dy, squash = wave(set.period, t, w.sway, w.bob, w.wave, w.freq, w.phase,
			w.squash, s)
		draw_layer(batch, id, s, rot, left + set.w * s / 2, top + set.h * s + dy + push * s,
			-set.w / 2, -set.h, squash + action_squash, brightness)
		return true
	end

	local ids = resolve(set)
	if not ids then
		return false
	end
	local n = #set.layers
	local rot, wx, wy, squash = {}, {}, {}, {}
	for i = 1, n do
		local layer = set.layers[i]
		local r, dy, q = wave(set.period, t, layer.sway, layer.bob, layer.wave, layer.freq,
			layer.phase, layer.squash, s)
		if push ~= 0 and (layer.role == "body" or layer.role == "head") then
			-- 动作只推躯干与头（腿和叶留在原地），子层跟着父层走
			dy = dy + push * s
			q = q + action_squash
		end
		local parent = layer.parent
		if parent == 0 then
			rot[i] = r
			wx[i] = left + layer.px * s
			wy[i] = top + layer.py * s + dy
		else
			local p = set.layers[parent]
			local dx, ddy = (layer.px - p.px) * s, (layer.py - p.py) * s
			local c, sn = math.cos(rot[parent]), math.sin(rot[parent])
			rot[i] = rot[parent] + r
			wx[i] = wx[parent] + c * dx - sn * ddy
			wy[i] = wy[parent] + sn * dx + c * ddy + dy
		end
		squash[i] = q
	end
	for i = 1, n do
		local layer = set.layers[i]
		draw_layer(batch, ids[i], s, rot[i], wx[i], wy[i],
			-(layer.px - layer.x), -(layer.py - layer.y), squash[i], brightness)
	end
	return true
end

-- 给门禁/单测用：层表是否可用（图集里有全部层图）
function M.ready(set)
	if not set or #set.layers == 0 then
		return false
	end
	return resolve(set) ~= nil
end

return M
