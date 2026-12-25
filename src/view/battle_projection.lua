-- 战场呈现坐标：只转换视图，不改变 Board 的规则、缓存或 World 的位置。
local M = {}
local Projection = {}
Projection.__index = Projection

function M.new(board, viewport)
	return setmetatable({ board = board, x = viewport.x, y = viewport.y,
		w = viewport.w, h = viewport.h, cw = viewport.w / board.rows,
		ch = viewport.h / board.cols }, Projection)
end

-- 原行映射为竖直路线，原右端入口映射为上端。实体 y 是脚底，路线居中显示。
function Projection:point(x, y)
	local b = self.board
	return self.x + ((y - b.top) / b.ch - 0.5) * self.cw,
		self.y + (b.right - x) / b.cw * self.ch
end

function Projection:unproject(x, y)
	local b = self.board
	return b.right - (y - self.y) / self.ch * b.cw,
		b.top + ((x - self.x) / self.cw + 0.5) * b.ch
end

function Projection:cell_rect(col, row)
	return self.x + (row - 1) * self.cw,
		self.y + (self.board.cols - col) * self.ch, self.cw, self.ch
end

function Projection:cell_at(x, y)
	if x < self.x or x >= self.x + self.w or y < self.y or y >= self.y + self.h then return nil end
	return self.board.cols - math.floor((y - self.y) / self.ch),
		math.floor((x - self.x) / self.cw) + 1
end

-- 点格使用格内坐标，不能把脚底锚点 row_bottom 直接交给 cell_at（那在下一行边界）。
function Projection:input_point(x, y)
	local wx, wy = self:unproject(x, y)
	wy = wy - self.board.ch * 0.5
	return wx, self.board:screen_y(wx, wy)
end

-- 地面物件使用格内位置，角色则使用脚底位置，两者不能混用半格偏移。
function Projection:surface_point(x, y, height)
	return self:elevated(x, y + self.board.ch * 0.5, height or 0)
end

function Projection:foot(x, y, height)
	local sx, sy = self:elevated(x, y, height or 0)
	return sx, sy + self.ch * 0.32
end

-- 抛物高度沿屏幕向上，不能随地面轴旋转到相邻路线。
function Projection:elevated(x, ground_y, height)
	local sx, sy = self:point(x, ground_y)
	return sx, sy - height * self.cw / self.board.ch
end

return M
