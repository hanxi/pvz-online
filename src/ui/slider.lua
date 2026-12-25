-- 音量滑条：深棕胶囊槽（深棕描边）+ 青柠胶囊填充 + 黄色胶囊钮（参考图控件口径）。
-- 轨道用深棕而不是薄荷：青柠压薄荷只有 1.03:1，色弱/灰度下滑条看不出音量；
-- 青柠压深棕 7.3:1（与 HUD 波次条同口径）。
-- 轨道 / 填充 / 滑块都在构造时预生成，拖动只改「用哪一块 fill」，
-- 不在帧里 new quad（soluna 每帧新建 quad 会漏 GPU 资源）。
local theme = require "src.ui.theme"
local Touch = require "src.ui.touch"

local Slider = {}
Slider.__index = Slider

local STEPS = 100

function Slider.new(opts)
	local w = opts.w or 420
	local h = opts.h or 18
	local knob_w = opts.knob_w or 20
	local c = theme.colors
	local fills = {}
	for i = 1, STEPS do
		fills[i] = theme.pill(math.max(1, math.floor(w * i / STEPS + 0.5)), h - 6,
			opts.fill or c.lime)
	end
	return setmetatable({
		x = opts.x or 0,
		y = opts.y or 0,
		w = w,
		h = h,
		knob_w = knob_w,
		hit_pad = opts.hit_pad or 16,
		step = opts.step or 0.05,
		value = opts.value or 0,
		on_change = opts.on_change,
		dragging = false,
		rim = theme.pill(w + 6, h + 6, c.ink),
		track = theme.pill(w, h, opts.track or c.header),
		knob_rim = theme.pill(knob_w + 8, h + 12, c.ink),
		knob = theme.pill(knob_w, h + 8, opts.knob or c.yellow),
		fills = fills,
	}, Slider)
end

function Slider:set_bounds(x, y, w, portrait)
	local resized = Slider.new {
		x = x, y = y, w = w, h = portrait and 30 or 18,
		knob_w = portrait and 40 or 20, hit_pad = portrait and 40 or 16,
		value = self.value, step = self.step, on_change = self.on_change,
	}
	for k, v in pairs(resized) do self[k] = v end
end

function Slider:contains(x, y)
	-- 命中区上下外扩到触达兜底（src/ui/touch.lua）：滑条本身只有 18~30 设计像素高，
	-- 按屏幕逻辑像素验收时必须把可拖动的范围加到 min_touch。
	local pad = Touch.pad(self.h, self.hit_pad)
	return x >= self.x and x < self.x + self.w
		and y >= self.y - pad and y < self.y + self.h + pad
end

local function clamp(v)
	if v < 0 then
		return 0
	elseif v > 1 then
		return 1
	end
	return v
end

function Slider:set_value(v, notify)
	v = clamp(tonumber(v) or 0)
	if self.step > 0 then
		v = math.floor(v / self.step + 0.5) * self.step
		v = clamp(v)
	end
	local changed = math.abs(v - self.value) > 1e-6
	self.value = v
	if changed and notify and self.on_change then
		self.on_change(v)
	end
	return v
end

function Slider:set_from_x(x)
	return self:set_value((x - self.x) / self.w, true)
end

function Slider:mouse_move(x, y)
	if self.dragging then
		self:set_from_x(x)
	end
end

function Slider:mouse_button(button, state, x, y)
	if button ~= 0 then
		return false
	end
	if state == 1 then
		if self:contains(x, y) then
			self.dragging = true
			self:set_from_x(x)
			return true
		end
	elseif self.dragging then
		self.dragging = false
		return true
	end
	return false
end

function Slider:draw(batch)
	self.rim:draw(batch, self.x - 3, self.y - 3)
	self.track:draw(batch, self.x, self.y)
	local idx = math.floor(self.value * STEPS + 0.5)
	if idx > 0 then
		-- fills 是圆角形状（带 draw），不能直接 batch:add（那里只收引擎的 quad/stream）
		self.fills[math.min(STEPS, idx)]:draw(batch, self.x + 3, self.y + 3)
	end
	local kx = self.x + self.value * self.w - self.knob_w / 2
	self.knob_rim:draw(batch, kx - 4, self.y - 4)
	self.knob:draw(batch, kx, self.y)
end

return Slider
