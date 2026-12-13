local config = require "src.config"
local theme = require "src.ui.theme"

local M = {}

local OPACITY_STEPS = 16
local LAYERS = {
	{ w = 2.14, h = 1.92, color = 0x3ac7d4dd },
	{ w = 1.86, h = 1.68, color = 0x75bfcfd7 },
	{ w = 1.52, h = 1.30, color = 0xb4c2d0d8 },
	{ w = 1.21, h = 1.02, color = 0x5cd8e1e5, dx = -0.63, dy = -0.54 },
}

function M.new(board)
	local w, h = board.cw, board.ch
	-- 整局复用雾团的形状和透明度，光源变化时只切换引用。
	local shapes = { unit = w / 1.35, reach = LAYERS[1].w * w / 2 }
	for step = 1, OPACITY_STEPS do
		local group = {}
		for i, layer in ipairs(LAYERS) do
			local alpha = math.floor((layer.color >> 24) * step / OPACITY_STEPS + 0.5)
			local color = (alpha << 24) | (layer.color & 0xffffff)
			group[i] = {
				shape = theme.pill(w * layer.w, h * layer.h, color),
				dx = w * (layer.dx or -layer.w / 2),
				dy = h * (layer.dy or -layer.h / 2),
			}
		end
		shapes[step] = group
	end
	return shapes
end

function M.draw(batch, shapes, clouds, time)
	local shift = clouds.offset * shapes.unit
	for _, cloud in ipairs(clouds) do
		local opacity = math.floor(cloud.alpha * OPACITY_STEPS + 0.5)
		if opacity > 0 and cloud.x + shift - shapes.reach < config.design.w + 14 then
			local phase = cloud.col * 1.8 + cloud.row * 2.7 + time * 0.5
			local x = cloud.x + shift + 14 * math.sin(phase)
			local y = cloud.y + 10 * math.cos(phase * 0.8)
			for _, item in ipairs(shapes[opacity]) do
				item.shape:draw(batch, x + item.dx, y + item.dy)
			end
		end
	end
end

return M
