-- 自绘 UI 主题：PvZ 2009「草坪台账」设计系统（参考 designbycurio 的取色与版式）。
--
-- 语言：亮绿草坪底（大格棋盘很低对比）、奶油/薄荷纸面卡片、深可可棕描边与文字、
-- 酸性青柠主色、桃色提示卡、全宽棕/灰横带。
-- 形状只有两种：胶囊（radius = 高/2）与圆角矩形（radius 12~30），没有斜切与尖角。
-- 圆角用逐行采样四分之一圆生成，几何在构造期建一次，帧里不 new quad。
--
-- 对比度 / 色弱口径（WCAG 2.1，已逐对验算）：
-- * 文字与底色 ≥ 4.5:1（大号字 / 非文字元件 ≥ 3:1）；ink 压 lime/mint/cream/yellow
--   都在 8.7~11.7:1，奶油字压页脚石板灰 ≥ 5.4:1。
-- * 状态差异不能只靠色相：选中页签是深棕反底（亮暗差 ~9:1）、已通关徽标=黄底
--   + 3px 深棕描边（描边对薄荷卡 11.6:1），悬停靠描边+抬起+投影而不是换色。
-- * lime/yellow 在红绿/蓝黄色弱下几乎同色，所以它们只当“填充色 + ink 字/描边”用，
--   不当文字色互相区分；需要区分的状态一律走亮暗（反底 / 描边）。
-- * 不要再加 2~3px 的白色高光条（0x33ffffff 那类）：在深色底上就是一道白横线，
--   被当成脏东西；想要立体感用描边 + 硬投影 + 颜色档位。
local quad = require "soluna.material.quad"
local config = require "src.config"

local M = {}

local function rgba(r, g, b, a)
	return (a or 255) * 0x1000000 + r * 0x10000 + g * 0x100 + b
end

-- 色板（十六进制取自参考图）。文字颜色单独给 text.draw 的覆盖参数（大写、无 #）。
M.colors = {
	ink = 0xff4a2412,        -- 深可可棕：文字、描边
	ink_dark = 0xff3a1b0c,
	ink_soft = 0x994a2412,

	header = 0xff5a2f12,     -- 全宽导航带；也当进度条轨道（lime 压它 7.3:1）
	header_dark = 0xff3a1b0c,
	header_hi = 0xff7a4522,
	slate = 0xff5a5e7a,      -- 页脚：原来的 #6e7290 压奶油字只有 4.07:1，调深到 5.5:1

	cream = 0xfff6efd2,      -- 文章/内容卡
	cream_hi = 0xfffbf6e4,
	mint = 0xffdceab4,       -- 薄荷卡（关卡/列表行）
	mint_hi = 0xffe9f2c9,
	mint_lo = 0xffc8db9a,

	lime = 0xffa8e22f,       -- 主色：按钮、高亮
	lime_hi = 0xffbdf04d,
	lime_lo = 0xff8cc81f,
	yellow = 0xffffd84a,
	yellow_hi = 0xffffe370,
	peach = 0xfff6c09c,      -- 提示卡
	peach_hi = 0xfff9d0b3,
	sun = 0xffffd400,

	grass = 0xff1fa818,      -- 背景草坪
	grass_dark = 0xff1a9512,
	board = 0xff1f8f19,      -- 草坪预览格
	board_alt = 0xff178113,
	board_edge = 0xff0f5c0c,

	text_cream = "F6EFD2",
	text_ink = "4A2412",
	text_dim = "7A4A26",
	text_lime = "A8E22F",
	text_yellow = "FFD84A",
}

M.HEADER_H = 104
M.FOOTER_H = 64

-- 圆角规格：胶囊一律取 h/2，卡片/面板用固定值，调用点不要再各写各的。
M.RADIUS = {
	tag = 10,        -- 价签、小徽标
	card_sm = 18,    -- 种子卡、关卡卡
	card = 24,       -- 文章/内容卡
	panel = 30,      -- 大面板、加载卡
}

-- 圆角矩形：按「整设备像素」建横条（band），内缩量相同的相邻行合并成一条 quad。
--   radius = 0     → 单个矩形
--   radius = h/2   → 胶囊（两端是半圆）
--
-- 为什么按设备像素建、而不是设计像素：
-- * 引擎对 quad 的「位置」按层缩放做 1/256 定点、右移截断，「尺寸」却是 shader 里的浮点乘。
--   设计坐标里 1px 一行的 band 因此和下一行错开 ≤1/256 设备 px：跨过某个像素中心就是
--   一道 1px 横线（透出后面的描边，悬停回弹时边界逐帧扫过中心，看着像“横线在闪”）；
--   半透明色（投影/遮罩）则会把 alpha 叠两遍，投影上多一道深线。
-- * 现在：行边界直接取整到设备 px（相邻 band 共用同一条边），再在一个把缩放抵消成 1 的
--   layer 里画（K = 1.0001 / S；1.0001 是为了让引擎的 fix12 落在 4096 而不是 4095）。
--   位置和尺寸落回同一个整数网格，相邻 band 严丝合缝：既不漏缝、也不重复叠 alpha；
--   顺带在设备分辨率上采样圆弧，台阶最大就是 1 个设备 px 的粗细。
-- S 由 Canvas:resize 通过 src/core/screen.lua 同步；换了窗口比例，几何在下一帧懒重建一次。
local screen = require "src.core.screen"

function M.set_scale(s)
	screen.set_scale(s)
end

function M.get_scale()
	return screen.scale
end

local DRAW_SCALE_FIX = 1.0001   -- 见上：把 fix12 钉在 4096

-- 每设计 px 最多采几行：S ≤ 2 时就是设备行数；更大的窗口封顶，避免 4K 下 quad 翻倍。
local ROWS_PER_DESIGN_PX = 2

-- 只算几何，不建 quad：返回 W、H（设备 px）与 bands（dx/y0/y1 全是整数设备 px）
local function plan_bands(w, h, r, S)
	local W = math.max(1, math.floor(w * S + 0.5))
	local H = math.max(1, math.floor(h * S + 0.5))
	local rows = math.max(1, math.min(H, math.ceil(h * ROWS_PER_DESIGN_PX)))
	local r2 = r * r
	local bands = {}
	local y = 0
	for i = 0, rows - 1 do
		local y1 = math.floor((i + 1) * H / rows + 0.5)
		if y1 > y then
			local dx = 0
			if r > 0 then
				local yc = (y + y1) / (2 * S)        -- 这一行中心在设计坐标里的位置
				local d = math.min(yc, h - yc)        -- 到最近水平边的距离
				if d < r then
					local dy = r - d
					dx = math.floor((r - math.sqrt(r2 - dy * dy)) * S + 0.5)
				end
				local cap = math.floor((W - 1) / 2)
				if dx > cap then
					dx = cap
				end
			end
			local last = bands[#bands]
			if last and last.dx == dx then
				last.y1 = y1
			else
				bands[#bands + 1] = { dx = dx, y0 = y, y1 = y1 }
			end
			y = y1
		end
	end
	return W, H, bands
end

local function round_rect(w, h, color, radius)
	w = math.max(1, math.floor(w + 0.5))
	h = math.max(1, math.floor(h + 0.5))
	local r = math.max(0, math.floor(math.min(radius or 12, w / 2, h / 2)))
	local shape = {
		w = w,              -- 设计尺寸（进度条、布局按它算）
		h = h,
		radius = r,         -- 设计半径（调试/测试看）
		scale = nil,        -- 当前几何是按哪个设备比例建的
		W = w,              -- 当前几何的设备尺寸
		H = h,
		bands = {},         -- 设备 px，从 0 连续铺到 H
		quads = {},
	}
	local function build(S)
		local W, H, bands = plan_bands(w, h, r, S)
		local quads = {}
		for i = 1, #bands do
			local b = bands[i]
			quads[i] = {
				quad.quad(math.max(1, W - b.dx * 2), b.y1 - b.y0, color),
				b.dx,
				b.y0,
			}
		end
		shape.scale, shape.W, shape.H, shape.bands, shape.quads = S, W, H, bands, quads
	end
	shape.draw = function(self, batch, x, y)
		local S = screen.scale
		if self.scale ~= S then
			build(S)        -- 只在换了窗口比例后重建一次，不在帧里 new quad
		end
		batch:layer(DRAW_SCALE_FIX / S, x, y)
		local quads = self.quads
		for i = 1, #quads do
			local q = quads[i]
			batch:add(q[1], q[2], q[3])
		end
		batch:layer()
	end
	return shape
end

M.chunk = round_rect

-- 胶囊：半径固定取一半高度
function M.pill(w, h, color)
	return round_rect(w, h, color, h / 2)
end

-- 描边容器：外圈描边 + 本体。radius = h/2 时就是胶囊。
-- （原来的 2px 白色高光条已删：在深色底上就是一道白横线，见文件头。）
function M.frame(x, y, w, h, fill, radius, opts)
	opts = opts or {}
	local rim = opts.rim or 3
	local rim_color = opts.rim_color or M.colors.ink
	local body = round_rect(w, h, fill, radius)
	local border = round_rect(w + rim * 2, h + rim * 2, rim_color, (radius or 12) + rim)
	return {
		w = w,
		h = h,
		draw = function(self, batch)
			border:draw(batch, x - rim, y - rim)
			body:draw(batch, x, y)
		end,
	}
end

-- 进度条：胶囊轨道 + 100 档胶囊填充（帧里只挑一块，不新建 quad）。
-- draw(batch, x, y, ratio) 里 ratio ∈ [0,1]；边框可选（draw_rim）。
-- 轨道默认深棕（header）：青柠压薄荷/奶油只有 1.0~1.3:1，色弱或灰度下看不出进度。
function M.bar(w, h, opts)
	opts = opts or {}
	local c = M.colors
	local rim = opts.rim or 3
	local inset = opts.inset or 4
	local inner_w = math.max(1, w - inset * 2)
	local inner_h = math.max(1, h - inset * 2)
	local fills = {}
	for i = 1, 100 do
		fills[i] = round_rect(math.max(1, inner_w * i / 100), inner_h, opts.fill or c.lime, inner_h / 2)
	end
	return {
		w = w,
		h = h,
		inset = inset,
		rim = opts.rim_color == false and nil
			or round_rect(w + rim * 2, h + rim * 2, opts.rim_color or c.ink, h / 2 + rim),
		track = round_rect(w, h, opts.track or c.header, h / 2),
		fills = fills,
		draw = function(self, batch, x, y, ratio, draw_rim)
			if draw_rim and self.rim then
				self.rim:draw(batch, x - rim, y - rim)
			end
			self.track:draw(batch, x, y)
			local idx = math.floor(math.max(0, math.min(1, ratio or 0)) * 100 + 0.5)
			if idx > 0 then
				-- fills 是圆角形状（带 draw），不能直接 batch:add
				self.fills[math.min(100, idx)]:draw(batch, x + inset, y + inset)
			end
		end,
	}
end

-- 全屏背景：亮绿草坪 + 9×5 低对比棋盘（与参考图一样只做暗一档的方阵）。
-- 每格向右/下各多 1px：相邻格的边界同样有 ≤1/256px 的亚像素缝（非整数缩放下
-- 会露出清屏色，看起来是一道横线/竖线），多出来的 1px 被后画的隔壁格盖住。
-- 最后一列/行不多，否则会溢出设计区域、在 letterbox 里多出一条色边。
function M.backdrop()
	local w, h = config.design.w, config.design.h
	local cols, rows = 9, 5
	local cw = math.ceil(w / cols)
	local ch = math.ceil(h / rows)
	local tiles = {}
	for row = 1, rows do
		for col = 1, cols do
			local color = ((row + col) % 2 == 0) and M.colors.grass_dark or M.colors.grass
			local tw = cw + (col < cols and 1 or 0)
			local th = ch + (row < rows and 1 or 0)
			tiles[#tiles + 1] = { quad.quad(tw, th, color), (col - 1) * cw, (row - 1) * ch }
		end
	end
	return {
		draw = function(batch)
			for _, tile in ipairs(tiles) do
				batch:add(tile[1], tile[2], tile[3])
			end
		end,
	}
end

-- 纸面卡片：硬投影 + 3px 棕描边 + 圆角本体。
-- （原来的顶部 2px 白条已删：深/浅底上都是一道多余的白横线，见文件头。）
function M.card(x, y, w, h, fill, radius)
	local c = M.colors
	radius = radius or M.RADIUS.card
	local shadow = round_rect(w + 6, h + 6, 0x40000000, radius + 4)
	local border = round_rect(w + 6, h + 6, c.ink, radius + 3)
	local body = round_rect(w, h, fill or c.cream, radius)
	return {
		draw = function(batch)
			shadow:draw(batch, x + 7, y + 9)
			border:draw(batch, x - 3, y - 3)
			body:draw(batch, x, y)
		end,
	}
end

-- 深棕面板：种子槽/侧栏这类深色容器。
function M.panel(x, y, w, h, fill, radius)
	local c = M.colors
	radius = radius or M.RADIUS.card_sm
	local shadow = round_rect(w + 6, h + 6, 0x40000000, radius + 4)
	local border = round_rect(w + 6, h + 6, c.ink_dark, radius + 3)
	local body = round_rect(w, h, fill or c.header, radius)
	return {
		draw = function(batch)
			shadow:draw(batch, x + 7, y + 9)
			border:draw(batch, x - 3, y - 3)
			body:draw(batch, x, y)
		end,
	}
end

-- 全宽导航带：棕色底 + 顶部一档浅棕（颜色档位，不是白线）+ 底部深色压边。
function M.header(h)
	h = h or M.HEADER_H
	local w = config.design.w
	local band = quad.quad(w, h, M.colors.header)
	local glow = quad.quad(w, 10, M.colors.header_hi)
	local edge = quad.quad(w, 4, M.colors.header_dark)
	return {
		h = h,
		draw = function(batch)
			batch:add(band, 0, 0)
			batch:add(glow, 0, 0)
			batch:add(edge, 0, h - 4)
		end,
	}
end

-- 页脚带：石板灰紫 + 顶部描边 + 左侧青柠短杠。
function M.footer()
	local w, h = config.design.w, M.FOOTER_H
	local y = config.design.h - h
	local band = quad.quad(w, h, M.colors.slate)
	local edge = quad.quad(w, 3, M.colors.ink_dark)
	local dash = round_rect(40, 6, M.colors.lime, 3)
	return {
		y = y,
		draw = function(batch)
			batch:add(band, 0, y)
			batch:add(edge, 0, y)
			dash:draw(batch, 36, y + 29)
		end,
	}
end

-- 品牌图标：2×2 小方块（青柠/黄/奶油），参考图左上角的小图形。
function M.logo(x, y)
	local s = 18
	local a = quad.quad(s, s, M.colors.lime)
	local b = quad.quad(s, s, M.colors.yellow)
	local d = quad.quad(s, s, M.colors.cream)
	return {
		draw = function(batch)
			batch:add(a, x, y)
			batch:add(b, x + s + 4, y)
			batch:add(d, x, y + s + 4)
			batch:add(a, x + s + 4, y + s + 4)
		end,
	}
end

-- 草坪预览板：深绿格子 + 棕色圆角边框（主菜单/结算用）。
-- （每格原来的 2px 白色顶部高光已删：45 格就是 45 道白横线，见文件头。）
function M.board(x, y, w, h, cols, rows)
	local c = M.colors
	cols, rows = cols or 9, 5
	local gap = 4
	local border = round_rect(w + 12, h + 12, c.ink, 18)
	local base = round_rect(w, h, c.board_edge, 12)
	local tw = math.floor((w - gap * (cols + 1)) / cols)
	local th = math.floor((h - gap * (rows + 1)) / rows)
	local tiles = {}
	for row = 1, rows do
		for col = 1, cols do
			local color = ((row + col) % 2 == 0) and c.board_alt or c.board
			tiles[#tiles + 1] = {
				quad.quad(tw, th, color),
				x + gap + (col - 1) * (tw + gap),
				y + gap + (row - 1) * (th + gap),
			}
		end
	end
	return {
		draw = function(batch)
			border:draw(batch, x - 6, y - 6)
			base:draw(batch, x, y)
			for _, tile in ipairs(tiles) do
				batch:add(tile[1], tile[2], tile[3])
			end
		end,
	}
end

-- 细分隔线：深棕 2px，用于卡片内分组。
function M.rule(x, y, w)
	local line = quad.quad(w, 2, M.colors.ink_soft)
	return function(batch)
		batch:add(line, x, y)
	end
end

M.rgba = rgba

return M
