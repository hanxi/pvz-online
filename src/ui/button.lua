-- 按钮：青柠/黄/薄荷实心块 + 3px 深棕描边 + 右下沉影，棕色文字（参考图按钮口径）。
-- 默认是胶囊（radius = 高/2），需要方一点的圆角矩形时传 opts.radius。
-- 悬停时整块轻抬并带一点回弹；四态底色（常态/悬停/按下/选中）都在构造时预生成。
-- 选中态不等同于悬停：分页签这类场景需要一眼能看出当前项，用 active_color/active_text。
-- 注意：不要加 2px 白色高光条——在深色/绿色底上就是一道多余的白横线（见 theme.lua 文件头）。
local text = require "src.ui.text"
local theme = require "src.ui.theme"

local Button = {}
Button.__index = Button

local HOVER_LIFT = 3

function Button.new(opts)
	local w = opts.w or 460
	local h = opts.h or 92
	local c = theme.colors
	local r = opts.radius or math.floor(h / 2)
	return setmetatable({
		x = opts.x,
		y = opts.y,
		w = w,
		h = h,
		label = opts.label,
		style = opts.style or 4,
		text_color = opts.text_color or c.text_ink,
		active = opts.active or false,
		active_text = opts.active_text,
		on_click = opts.on_click,
		hover = false,
		pressed = false,
		hover_t = nil,
		shadow = theme.chunk(w + 4, h + 4, 0x33000000, r + 2),
		rim = theme.chunk(w + 6, h + 6, c.ink, r + 3),
		base = theme.chunk(w, h, opts.color or c.lime, r),
		hover_s = theme.chunk(w, h, opts.hover or c.lime_hi, r),
		press_s = theme.chunk(w, h, opts.press or c.lime_lo, r),
		active_s = opts.active_color and theme.chunk(w, h, opts.active_color, r) or nil,
	}, Button)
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

	self.shadow:draw(batch, x + 5, self.y + 7)
	self.rim:draw(batch, x - 3, y - 3)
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
	text.draw(batch, self.style, self.label, x, y, self.w, self.h, color)
end

return Button
