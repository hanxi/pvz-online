-- 简易按钮：矩形底板 + 文字，带 hover/press 状态。
local quad = require "soluna.material.quad"
local text = require "src.ui.text"

local Button = {}
Button.__index = Button

function Button.new(opts)
	local w = opts.w or 460
	local h = opts.h or 92
	return setmetatable({
		x = opts.x,
		y = opts.y,
		w = w,
		h = h,
		label = opts.label,
		style = opts.style or 5,
		on_click = opts.on_click,
		hover = false,
		pressed = false,
		base = quad.quad(w, h, opts.color or 0xff2f6b2f),
		hover_s = quad.quad(w, h, opts.hover or 0xff3d8a3d),
		press_s = quad.quad(w, h, opts.press or 0xff275227),
		outline = quad.quad(w + 6, h + 6, opts.outline or 0x33ffd93d),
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

function Button:draw(batch)
	batch:add(self.outline, self.x - 3, self.y - 3)
	batch:add(self.pressed and self.press_s or (self.hover and self.hover_s or self.base), self.x, self.y)
	text.draw(batch, self.style, self.label, self.x, self.y, self.w, self.h)
end

return Button