-- 棋盘几何：设计坐标（1920×1080）下的格子换算。
-- col 1..10（左→右），row 1..5（上→下）。
local config = require "src.config"

local b = config.board

local Grid = {}

function Grid.cell_rect(col, row)
	return b.x + (col - 1) * b.cw, b.y + (row - 1) * b.ch, b.cw, b.ch
end

function Grid.col_center(col)
	return b.x + (col - 0.5) * b.cw
end

function Grid.row_bottom(row)
	return b.y + row * b.ch
end

function Grid.cell_at(x, y)
	local col = math.floor((x - b.x) / b.cw) + 1
	local row = math.floor((y - b.y) / b.ch) + 1
	if col >= 1 and col <= b.cols and row >= 1 and row <= b.rows then
		return col, row
	end
	return nil
end

Grid.left = b.x
Grid.right = b.x + b.cols * b.cw
Grid.top = b.y
Grid.bottom = b.y + b.rows * b.ch
Grid.cols = b.cols
Grid.rows = b.rows
Grid.cw = b.cw
Grid.ch = b.ch

return Grid