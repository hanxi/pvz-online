-- 按钮：叶绿主色 / 薄荷 / 桃色实心块 + 1px 细描边，深墨绿或浅色文字（轻扁平口径，无硬投影）。
-- 默认是小圆角矩形，需要胶囊时传 opts.radius = 高/2。
-- 悬停时整块轻抬并带一点回弹；四态底色（常态/悬停/按下/选中）都在构造时预生成。
-- 选中态不等同于悬停：分页签这类场景需要一眼能看出当前项，用 active_color/active_text。
-- 注意：不要加 2px 白色高光条——在深色/绿色底上就是一道多余的白横线（见 theme.lua 文件头）。
local text = require "src.ui.text"
local theme = require "src.ui.theme"
local Touch = require "src.ui.touch"

local Button = {}
Button.__index = Button

local HOVER_LIFT = 1

-- 触达兜底见 src/ui/touch.lua：构造/重排时把短边不足的按钮以中心为基准加到 Touch.min
--（设计像素），画面与命中区始终一致，不做看不见的命中区。
local function fit(x, y, w, h)
	return Touch.fit(x, y, w, h)
end

function Button.new(opts)
	local w = opts.w or 460
	local h = opts.h or 92
	local x, y, w, h = fit(opts.x, opts.y, w, h)
	local c = theme.colors
	local r = opts.radius or 12
	local primary = opts.color == nil or opts.color == c.primary
	return setmetatable({
		opts = opts,
		x = x,
		y = y,
		w = w,
		h = h,
		label = opts.label,
		style = opts.style or 4,
		text_color = opts.text_color or (primary and c.text_light or c.text_ink),
		active = opts.active or false,
		active_text = opts.active_text,
		on_click = opts.on_click,
		hover = false,
		pressed = false,
		hover_t = nil,
		rim = theme.chunk(w + 2, h + 2, c.border, r + 1),
		base = theme.chunk(w, h, opts.color or c.primary, r),
		hover_s = theme.chunk(w, h, opts.hover or (primary and c.primary_hi or c.mint_hi), r),
		press_s = theme.chunk(w, h, opts.press or (primary and c.primary_lo or c.mint_lo), r),
		active_s = opts.active_color and theme.chunk(w, h, opts.active_color, r) or nil,
	}, Button)
end

-- 重排只重建改变尺寸的形状，保留选择状态和回调，不在每帧生成图元。
function Button:set_bounds(x, y, w, h)
	local fx, fy, fw, fh = fit(x, y, w, h)
	if fw ~= self.w or fh ~= self.h then
		local opts = {}
		for k, v in pairs(self.opts) do opts[k] = v end
		opts.x, opts.y, opts.w, opts.h = fx, fy, fw, fh
		opts.active = self.active
		opts.label = self.label
		local resized = Button.new(opts)
		for k, v in pairs(resized) do self[k] = v end
	else
		self.x, self.y = fx, fy
	end
	self.pressed, self.hover, self.hover_t = false, false, nil
end

function Button:contains(x, y)
	return x >= self.x and x < self.x + self.w and y >= self.y and y < self.y + self.h
end

function Button:mouse_move(x, y)
	self.hover = self:contains(x, y)
end

function Button:mouse_button(button, state, x, y)
	if button ~= 0 then
		return false
	end
	if state == 1 then
		self.pressed = self:contains(x, y)
		return self.pressed
	end
	local hit = self.pressed and self:contains(x, y)
	self.pressed = false
	if hit and self.on_click then
		self.on_click()
	end
	return hit
end

-- 抬起量：按下时下沉 1px，悬停时轻抬 + 阻尼回弹
local function lift_of(self, t)
	if self.pressed then
		return -1
	end
	if not self.hover then
		return 0
	end
	if not t then
		return HOVER_LIFT
	end
	if self.hover_t == nil then
		self.hover_t = t
	end
	local dt = math.max(0, t - self.hover_t)
	return HOVER_LIFT + 2 * math.exp(-dt * 10) * math.sin(dt * 34)
end

function Button:draw(batch, t)
	if not self.hover then
		self.hover_t = nil
	end
	local lift = lift_of(self, t)
	local x = self.x
	local y = self.y - lift

	self.rim:draw(batch, x - 1, y - 1)
	-- 优先序：按下 > 选中 > 悬停 > 常态；选中项悬停时只抬起、不换色，避免误解选中
	local fill
	if self.pressed then
		fill = self.press_s
	elseif self.active and self.active_s then
		fill = self.active_s
	elseif self.hover then
		fill = self.hover_s
	elseif self.active then
		fill = self.hover_s
	else
		fill = self.base
	end
	fill:draw(batch, x, y)
	local color = (self.active and self.active_text) or self.text_color
	-- 文案带换行时走 text 的多行 style：引擎默认行距 = 字号（OS/2 typo metrics），
	-- 两行会上下贴死甚至叠在一起（见 src/ui/text.lua 的 MULTILINE_RATIO）。
	local multiline = type(self.label) == "string" and self.label:find("\n", 1, true) ~= nil
	text.draw(batch, self.style, self.label, x, y, self.w, self.h, color, nil, multiline)
end

return Button
