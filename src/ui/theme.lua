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

-- 圆角矩形（chunk/pill/frame/card/bar/panel/board/footer 都走这里）：
--   radius = 0     → 单个矩形
--   radius = h/2   → 胶囊（两端是半圆）
--   第 5 个参数 opts = { rim = 3, rim_color = 0xff... } → 带描边的容器。
--
-- 首选路径：extlua 材质（clibs/pvzmat）里的 SDF 分支。片元里算圆角矩形的有向距离场，
-- 1px 解析覆盖 = 任意缩放比都平滑（等价 CSS/Cairo 的矢量光栅化）；一个形状只占 1 个
-- quad，也不依赖超采样。拿不到模块（单测 / 没编 side module）时退回下面的 band。
-- 回退路径 band：按「整设备像素」建横条，几何相同的相邻行合并成一条 quad。
-- 为什么按设备像素建、而不是设计像素：
-- * 引擎对 quad 的「位置」按层缩放做 1/256 定点、右移截断，「尺寸」却是 shader 里的浮点乘。
--   设计坐标里 1px 一行的 band 因此和下一行错开 ≤1/256 设备 px：跨过某个像素中心就是
--   一道 1px 横线（透出后面的描边，悬停回弹时边界逐帧扫过中心，看着像“横线在闪”）；
--   半透明色（投影/遮罩）则会把 alpha 叠两遍，投影上多一道深线。
-- * 现在：行边界直接取整到设备 px（相邻 band 共用同一条边），再在一个把缩放抵消成 1 的
--   layer 里画（K = 1.0001 / S；1.0001 是为了让引擎的 fix12 落在 4096 而不是 4095）。
--   位置和尺寸落回同一个整数网格，相邻 band 严丝合缝：既不漏缝、也不重复叠 alpha。
-- * 圆弧的左右边界不再取整：每行的左/右沿是浮点设备 px，落在整像素之外的覆盖量用一条
--   1px、alpha 打折的边条补出来（覆盖率抗锯齿）。只靠 1px 台阶的硬边在 1080p 上看着就是
--   锯齿，加了边条之后轮廓是连续的。
-- S 由 Canvas:resize 通过 src/core/screen.lua 同步；换了窗口比例，几何在下一帧懒重建一次。
local has_sdf, sdfmat = pcall(require, "ext.material.perspective_quad")
local SDF = has_sdf and sdfmat.rrect ~= nil
local TRACE = os.getenv("PVZ_UI_TRACE") ~= nil
if os.getenv("PVZ_UI_SDF") == "0" then
	SDF = false   -- 回退开关：SDF 材质出问题时先关这里，不用重编
end

function M.use_sdf(on)
	SDF = (on ~= false) and has_sdf and sdfmat.rrect ~= nil
	if TRACE then
		print(("[UI] round_rect path = %s"):format(SDF and "sdf" or "band"))
	end
end

function M.uses_sdf()
	return SDF
end

if TRACE then
	print(("[UI] round_rect path = %s"):format(SDF and "sdf" or "band"))
end

local screen = require "src.core.screen"

function M.set_scale(s)
	screen.set_scale(s)
end

function M.get_scale()
	return screen.scale
end

local DRAW_SCALE_FIX = 1.0001   -- 见上：把 fix12 钉在 4096

-- 每设计 px 最多采几行：S ≤ 4 时恰好就是「一设备像素一行」（采样粒度最细）；
-- 封顶是为了 4K/8K 下别让 quad 数跟着屏幕线性翻倍。
-- 曾经是 2：DPR=3 的手机/Retina 上一行会摊到 1.5 设备 px，圆弧台阶变成 2px 一级，
-- 肉眼就是「锯齿明显」——这也是把上限抬到 4 的原因。
local ROWS_PER_DESIGN_PX = 4

-- 覆盖率抗锯齿：把颜色 alpha 乘上这一像素被形状覆盖的比例
local function cover(color, cov)
	if cov >= 0.996 then
		return color
	end
	if cov <= 0.004 then
		return nil
	end
	local a = math.floor(((color >> 24) & 0xff) * cov + 0.5)
	if a <= 0 then
		return nil
	end
	return (a << 24) | (color & 0xffffff)
end

-- 画一条横带里的 [x0, x1) 覆盖区间（设备 px 浮点）：整像素部分用一条 quad，
-- 两头不足一像素的用 1px、alpha 打折的边条补，轮廓因此没有硬台阶。
local function span(quads, color, x0, x1, y0, y1)
	local hy = y1 - y0
	if hy <= 0 or x1 - x0 <= 0.004 then
		return
	end
	local l = math.floor(x0)
	local full0 = math.ceil(x0)
	local full1 = math.floor(x1)
	if full1 <= full0 then
		-- 这一行窄到不足一个整像素：按覆盖率画一条（最多两像素，够用且不叠 alpha）
		local c = cover(color, math.min(1, x1 - x0))
		if c then
			quads[#quads + 1] = { quad.quad(math.max(1, math.ceil(x1) - l), hy, c), l, y0 }
		end
		return
	end
	local c0 = cover(color, full0 - x0)
	if c0 then
		quads[#quads + 1] = { quad.quad(1, hy, c0), l, y0 }
	end
	quads[#quads + 1] = { quad.quad(full1 - full0, hy, color), full0, y0 }
	local c1 = cover(color, x1 - full1)
	if c1 then
		quads[#quads + 1] = { quad.quad(1, hy, c1), full1, y0 }
	end
end

-- 只算几何：返回 W、H（设备 px）与每行的 y0/y1（整数设备 px）
local function plan_bands(w, h, S)
	local W = math.max(1, math.floor(w * S + 0.5))
	local H = math.max(1, math.floor(h * S + 0.5))
	local rows = math.max(1, math.min(H, math.ceil(h * ROWS_PER_DESIGN_PX)))
	local bands = {}
	local y = 0
	for i = 0, rows - 1 do
		local y1 = math.floor((i + 1) * H / rows + 0.5)
		if y1 > y then
			bands[#bands + 1] = { y0 = y, y1 = y1, yc = (y + y1) / (2 * S) }
			y = y1
		end
	end
	return W, H, bands
end

-- 圆角在某一行的左右边界（设备 px）：从形状自己的坐标算，yc 是这一行的中心
local function edges(r, h, W, S, yc)
	if r <= 0 then
		return 0, W
	end
	local d = math.min(yc, h - yc)        -- 到最近水平边的距离（设计 px）
	if d >= r then
		return 0, W
	end
	local dy = r - d
	local dx = (r - math.sqrt(r * r - dy * dy)) * S
	local cap = math.floor((W - 1) / 2)
	if dx > cap then
		dx = cap
	end
	if dx < 0 then
		dx = 0
	end
	return dx, W - dx
end

local function round_rect(w, h, color, radius, opts)
	w = math.max(1, math.floor(w + 0.5))
	h = math.max(1, math.floor(h + 0.5))
	local r = math.max(0, math.floor(math.min(radius or 12, w / 2, h / 2)))
	local rim = opts and opts.rim or 0
	local rim_color = opts and opts.rim_color or color
	local shape = {
		w = w,              -- 设计尺寸（进度条、布局按它算）
		h = h,
		radius = r,         -- 设计半径（调试/测试看）
		scale = nil,        -- 当前几何是按哪个设备比例建的
		W = w,              -- 当前几何的设备尺寸
		H = h,
		bands = {},         -- 设备 px，从 0 连续铺到 H
		quads = {},
		sdf = nil,          -- SDF 路径：预打包的材质 stream
		sdf_scale = nil,
	}
	-- SDF 路径：尺寸/半径/描边都换算成整设备像素，颜色沿用主题的 0xAARRGGBB
	local function build_sdf(S)
		local W = math.max(1, math.floor(w * S + 0.5))
		local H = math.max(1, math.floor(h * S + 0.5))
		local rdev = math.max(0, math.floor(r * S + 0.5))
		local rimdev = 0
		if rim > 0 then
			rimdev = math.max(1, math.floor(rim * S + 0.5))
		end
		shape.sdf_scale = S
		shape.sdf = sdfmat.rrect(W, H, rdev, rimdev, color, rim_color)
	end
	local function build(S)
		local W, H, bands = plan_bands(w, h, S)
		-- 上下描边必须取同一个「整设备像素」厚度。rim*S 常带小数（S≈0.857 时 3*S=2.57），
		-- 如果上下各自按设计坐标判窗口，一侧进 3 行、另一侧只进 2 行，底部描边就比顶部
		-- 细一档，看着还是「底边不对」。四舍五入成整数后两侧共用。
		local rim_px = 0
		if rim > 0 then
			rim_px = math.min(math.floor(H / 2), math.max(1, math.floor(rim * S + 0.5)))
		end
		local inner_h_dev = H - rim_px * 2
		local dri = math.max(0, r - rim) * S      -- 内圈圆角半径（设备 px）
		-- 先把几何相同（直边段）的相邻行并成一条，再建 quad
		local merged = {}
		for i = 1, #bands do
			local b = bands[i]
			local lo, ro = edges(r, h, W, S, b.yc)
			b.dx = lo                      -- 调试/测试用：这一行左侧内缩量（设备 px，浮点）
			local li, ri
			if rim_px > 0 then
				-- uc 是「相对内圈顶边」的带中心（设备 px）；到底边的距离必须用 inner_h_dev - uc，
				-- 不能用 H - uc：那样底部的内圈会多伸出 rim 厚，把整条底部描边盖掉
				-- （表现是胶囊底边没有深棕边、直接是填充色，看起来「底边是错的」）。
				local uc = (b.y0 + b.y1) / 2 - rim_px
				if uc > 0.001 and uc < inner_h_dev - 0.001 then
					local di = math.min(uc, inner_h_dev - uc)
					if di >= dri then
						li, ri = rim_px, W - rim_px
					else
						local dy = dri - di
						local dx = (dri - math.sqrt(dri * dri - dy * dy)) + rim_px
						local cap = math.floor((W - 1) / 2)
						if dx > cap then
							dx = cap
						end
						li, ri = dx, W - dx
					end
				end
			end
			local last = merged[#merged]
			if last and last.lo == lo and last.ro == ro and last.li == li and last.ri == ri then
				last.y1 = b.y1
			else
				merged[#merged + 1] = { y0 = b.y0, y1 = b.y1, lo = lo, ro = ro, li = li, ri = ri }
			end
		end
		local quads = {}
		for i = 1, #merged do
			local b = merged[i]
			if rim > 0 then
				span(quads, rim_color, b.lo, b.ro, b.y0, b.y1)
			end
			if b.li then
				span(quads, color, b.li, b.ri, b.y0, b.y1)
			elseif rim <= 0 then
				span(quads, color, b.lo, b.ro, b.y0, b.y1)
			end
		end
		shape.scale, shape.W, shape.H, shape.bands, shape.quads = S, W, H, bands, quads
	end
	shape.draw = function(self, batch, x, y)
		local S = screen.scale
		if SDF then
			-- 一个 quad 画完：尺寸/圆角/描边都是设备像素，位置交给 canvas layer（不能再套 K layer，
			-- 那会把位置也乘上 K）。边缘由片元里的 SDF 解析覆盖，不依赖超采样。
			if self.sdf_scale ~= S then
				build_sdf(S)
			end
			batch:add(self.sdf, x, y)
			return
		end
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

-- chunk(w, h, color, radius [, opts])；opts.rim/opts.rim_color 时是同网格描边
M.chunk = round_rect

-- 胶囊：半径固定取一半高度
function M.pill(w, h, color)
	return round_rect(w, h, color, h / 2)
end

-- 描边容器：外圈描边 + 本体。radius = h/2 时就是胶囊。
-- 描边和填充共用同一套横条几何（先描边、后填充），所以圆角处的描边粗细逐行一致；
-- 之前把描边和本体当两个独立形状画，两套行边界对不齐，边缘会忽粗忽细。
-- （原来的 2px 白色高光条已删：在深色底上就是一道白横线，见文件头。）
function M.frame(x, y, w, h, fill, radius, opts)
	opts = opts or {}
	local rim = opts.rim or 3
	local rim_color = opts.rim_color or M.colors.ink
	local body = round_rect(w + rim * 2, h + rim * 2, fill, (radius or 12) + rim, {
		rim = rim,
		rim_color = rim_color,
	})
	return {
		w = w,
		h = h,
		draw = function(self, batch)
			body:draw(batch, x - rim, y - rim)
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
	-- 轨道与描边：不画描边时用裸胶囊，否则用「同一网格里先描边后填充」的形状
	local track = round_rect(w, h, opts.track or c.header, h / 2)
	local rimmed
	if opts.rim_color ~= false then
		rimmed = round_rect(w + rim * 2, h + rim * 2, opts.track or c.header, h / 2 + rim,
			{ rim = rim, rim_color = opts.rim_color or c.ink })
	end
	return {
		w = w,
		h = h,
		inset = inset,
		rim = rim,
		track = track,
		rimmed = rimmed,
		fills = fills,
		draw = function(self, batch, x, y, ratio, draw_rim)
			if draw_rim and self.rimmed then
				self.rimmed:draw(batch, x - self.rim, y - self.rim)
			else
				self.track:draw(batch, x, y)
			end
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
	local body = round_rect(w + 6, h + 6, fill or c.cream, radius + 3,
		{ rim = 3, rim_color = c.ink })
	return {
		draw = function(batch)
			shadow:draw(batch, x + 7, y + 9)
			body:draw(batch, x - 3, y - 3)
		end,
	}
end

-- 深棕面板：种子槽/侧栏这类深色容器。
function M.panel(x, y, w, h, fill, radius)
	local c = M.colors
	radius = radius or M.RADIUS.card_sm
	local shadow = round_rect(w + 6, h + 6, 0x40000000, radius + 4)
	local body = round_rect(w + 6, h + 6, fill or c.header, radius + 3,
		{ rim = 3, rim_color = c.ink_dark })
	return {
		draw = function(batch)
			shadow:draw(batch, x + 7, y + 9)
			body:draw(batch, x - 3, y - 3)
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
