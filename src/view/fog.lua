local theme = require "src.ui.theme"

local M = {}

function M.new(board)
	local w, h = board.cw, board.ch
	-- 低透明度的圆角层叠在一起，边缘逐渐变淡。每种形状整局复用。
	return {
		{ shape = theme.pill(w * 2.14, h * 1.92, 0x3ac7d4dd), dx = -1.07 * w, dy = -0.96 * h },
		{ shape = theme.pill(w * 1.86, h * 1.68, 0x75bfcfd7), dx = -0.93 * w, dy = -0.84 * h },
		{ shape = theme.pill(w * 1.52, h * 1.30, 0xb4c2d0d8), dx = -0.76 * w, dy = -0.65 * h },
		{ shape = theme.pill(w * 1.21, h * 1.02, 0x5cd8e1e5), dx = -0.63 * w, dy = -0.54 * h },
	}
end

function M.draw(batch, shapes, clouds, time)
	for _, cloud in ipairs(clouds) do
		if cloud.covered then
			local phase = cloud.col * 1.8 + cloud.row * 2.7 + time * 0.5
			local x = cloud.x + 14 * math.sin(phase)
			local y = cloud.y + 10 * math.cos(phase * 0.8)
			for _, item in ipairs(shapes) do
				item.shape:draw(batch, x + item.dx, y + item.dy)
			end
		end
	end
end

return M
