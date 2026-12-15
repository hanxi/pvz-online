-- 棋盘几何实例：把「场景行列表」变成可换算的格子坐标系（纯 Lua）。
--
-- 为什么要有两层：
--   * Grid（src/core/grid.lua）是 M1 遗留的模块级常量棋盘（10×5 / 140×120），
--     Day.level_1_1 与旧测试依赖它，保持不变；
--   * Board 是按场景数据化的实例，任意行列/格宽/水路，World 只用 Board 接口，
--     所以同一个 World 既能跑旧关也能跑 297 关里的任意场景。
local Scenes = require "src.core.scenes"
local config = require "src.config"

local Board = {}
Board.__index = Board

local function finish(b)
	b.left = b.x
	b.right = b.x + b.cols * b.cw
	b.top = b.y
	b.bottom = b.y + b.rows * b.ch
	return setmetatable(b, Board)
end

-- M1 遗留棋盘（与 src/config.lua 的 board 一致），供 Day.level_1_1 与旧测试使用
function Board.legacy()
	return finish({
		key = "Day",
		label = "白天草坪（M1 遗留）",
		cols = 10,
		rows = 5,
		cw = 140,
		ch = 120,
		x = 260,
		y = 240,
		slope = 0,
		nightTint = false,
		fog = false,
		waterRows = {},
		waterCells = {},
	})
end

local cache = {}

-- 按场景 key 取棋盘（带缓存；几何是只读的，多处共享同一实例）
function Board.of(key)
	if not key then
		return Board.legacy()
	end
	local got = cache[key]
	if got then
		return got
	end
	local scene, err = Scenes.get(key)
	if not scene then
		return Board.legacy(), err
	end
	local cw = (scene.grid and scene.grid.cw) or 153
	local ch = (scene.grid and scene.grid.ch) or 180
	local x = (scene.grid and scene.grid.x) or 294
	local y = (scene.grid and scene.grid.y) or 155
	local rows = scene.rows or 5
	local cols = scene.cols or 10
	-- 客户端场景表里有几套 6 行 / 7 行地图的格高没有跟着行数改（旅行屋顶是
	-- 6×180=1080，底行会整个落到画布外）。这里按设计画布兜底裁格：宁可每格
	-- 略矮，也不能让最下一行种下去看不见。横向同理（中段地图 10 列会越右边界）。
	-- 但只容忍「一格以内」的溢出：6 行泳池 172+6×156=1108 只是底行被画布切掉
	-- 28px（背景美术自己也是按这个裁的）。以前只要超出 1px 就整格缩，第 2 行起
	-- 每行往上漂 4~5px，植物落点和背景画的地砖格线对不上。
	local max_h = config.design.h - y
	if max_h > 0 and rows * ch > max_h + ch * 0.5 then
		ch = max_h / rows
	end
	local max_w = config.design.w - x
	if max_w > 0 and cols * cw > max_w + cw * 0.5 then
		cw = max_w / cols
	end
	local b = finish({
		key = scene.key or key,
		label = scene.label,
		cols = cols,
		rows = rows,
		cw = cw,
		ch = ch,
		x = x,
		y = y,
		art = scene.art,   -- 背景贴图的网格锚点与可选的草纹格距
		slope = scene.slope or 0,
		slope_columns = scene.slopeColumns or 0,
		nightTint = scene.nightTint and true or false,
		fog = scene.fog and true or false,
		waterRows = scene.waterRows or {},
		waterCells = scene.waterCells or {},
	})
	cache[key] = b
	return b
end

function Board:cell_rect(col, row)
	return self.x + (col - 1) * self.cw, self.y + (row - 1) * self.ch, self.cw, self.ch
end

function Board:col_center(col)
	return self.x + (col - 0.5) * self.cw
end

function Board:row_bottom(row)
	return self.y + row * self.ch
end

function Board:cell_at(x, y)
	local col = math.floor((x - self.x) / self.cw) + 1
	local row = math.floor((y - self.y) / self.ch) + 1
	if col >= 1 and col <= self.cols and row >= 1 and row <= self.rows then
		return col, row
	end
	return nil
end

-- 战斗逻辑仍在等距的行内结算，屋顶的前五列在屏幕上往左下方延伸。
function Board:slope_offset(x)
	local cols = self.slope_columns or 0
	if cols == 0 then
		return 0
	end
	return -self.slope * math.max(0, math.min(cols, cols - (x - self.left) / self.cw))
end

function Board:screen_y(x, y)
	return y + self:slope_offset(x)
end

function Board:unity_row_height()
	-- GetBoxYFromRow 用 1.45 换算屋顶和六路，其余场地用 1.67。
	return (self.key == "Roof" or self.rows == 6) and 1.45 or 1.67
end

function Board:roof_land_height(x)
	if self.key ~= "Roof" then return 0 end
	-- 原版首列中心为 -4.8，屋顶的物理坡顶横坐标为 1.5。
	local world_x = -4.8 + (x - self:col_center(1)) * 1.35 / self.cw
	return math.min(0, world_x - 1.5) * 0.22
end

function Board:physics_y(x, y)
	return y - self:roof_land_height(x) * self.ch / self:unity_row_height()
end

function Board:roof_zombie_lift()
	return self.key == "Roof" and 0.3 * self.ch / self:unity_row_height() or 0
end

function Board:zombie_shadow_y(zombie)
	if zombie.roof_shadow_y then
		-- 转回棋盘行坐标，由调用方选择物理高度或背景投影。
		return zombie.roof_shadow_y - self:physics_y(zombie.x, 0)
	end
	return zombie.y - self:roof_zombie_lift()
end

function Board:screen_cell_at(x, y)
	return self:cell_at(x, y - self:slope_offset(x))
end

function Board:screen_cell_rect(col, row)
	local x, y, w, h = self:cell_rect(col, row)
	return x, self:screen_y(x + w / 2, y), w, h
end

-- 水面判定：整行水（泳池）或逐格水（River 竖向河道）
function Board:is_water(row, col)
	for _, r in ipairs(self.waterRows) do
		if r == row then
			return true
		end
	end
	for _, cell in ipairs(self.waterCells) do
		if cell.row == row and cell.col == col then
			return true
		end
	end
	return false
end

-- 行是否整行可种（水面需要睡莲/花盆，普通关没有它们时这些格子不可种）
function Board:row_is_water(row)
	for _, r in ipairs(self.waterRows) do
		if r == row then
			return true
		end
	end
	return false
end

function Board:describe()
	return ("%s %d×%d %.0f×%.0f @ %d,%d"):format(
		tostring(self.key), self.cols, self.rows, self.cw, self.ch, self.x, self.y)
end

function Board.reset()
	cache = {}
end

return Board
