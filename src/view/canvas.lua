-- 设计坐标（1920×1080）与窗口像素的映射：等比缩放 + 居中 letterbox。
local config = require "src.config"
local screen = require "src.core.screen"

local Canvas = {}
Canvas.__index = Canvas

function Canvas.new(w, h)
	local self = setmetatable({}, Canvas)
	self:resize(w, h)
	return self
end

function Canvas:resize(w, h)
	self.w = math.max(1, w or 1)
	self.h = math.max(1, h or 1)
	local dw, dh = config.design.w, config.design.h
	self.scale = math.min(self.w / dw, self.h / dh)
	self.ox = (self.w - dw * self.scale) / 2
	self.oy = (self.h - dh * self.scale) / 2
	-- 自绘 UI 按设备像素建圆角几何（见 src/ui/theme.lua 的 round_rect）：缩放比例得让它
	-- 知道，否则形状的横条边界会落在半像素上，非整数缩放下会漏出 1px 横线。
	screen.set_scale(self.scale)
end

-- 场景绘制期间套一层 layer，之后所有坐标都是设计坐标
function Canvas:begin_(batch)
	batch:layer(self.scale, self.ox, self.oy)
end

function Canvas:finish_(batch)
	batch:layer()
end

function Canvas:to_design(x, y)
	return (x - self.ox) / self.scale, (y - self.oy) / self.scale
end

return Canvas