-- UI 形状门禁：圆角/胶囊的几何必须连续、对称、不越界，而且「相邻横条严丝合缝」。
--
-- 背景：theme.round_rect 把圆角矩形切成逐行横条（band）。引擎给 quad 的「位置」做
-- 1/256 定点截断、尺寸却走 shader 浮点乘，所以设计坐标里 1px 一行的 band 会和下一行
-- 错开 ≤1/256 设备 px：跨过像素中心就漏一道横线（透出后面描边），半透明色还会把
-- alpha 叠两遍（投影上多一道深线）。
-- 现在的做法（见 src/ui/theme.lua）：
--   * band 边界直接算在「整设备像素」上，相邻 band 共用同一条边；
--   * 画的时候在一个把缩放抵消成 1 的 layer 里画（K = 1.0001 / S），位置和尺寸回到
--     同一个整数网格；
--   * S 由 Canvas:resize 通过 theme.set_scale 同步，几何只在换比例后重建。
-- 这份用例锁住：边界整数且首尾覆盖 0..H、相邻严格相接、左右/上下对称、最宽等于外框、
-- 换比例后重建成新的设备尺寸、半透明色与不透明色同一条路径、以及进度条/背景的拼缝。
package.path = "./?.lua;" .. package.path

local failures = 0
local function check(name, ok, detail)
	if ok then
		print(("  ok    %s"):format(name))
	else
		failures = failures + 1
		print(("  FAIL  %s  %s"):format(name, detail or ""))
	end
end

package.loaded["soluna.material.quad"] = {
	quad = function(w, h, c)
		return { w = w, h = h, c = c }
	end,
}

local theme = require "src.ui.theme"

-- 把形状画进假 batch：收集 quad 矩形与 layer 开合
local function capture(shape, x, y)
	local rects, layers = {}, {}
	local batch = {
		add = function(_, prim, px, py)
			rects[#rects + 1] = { w = prim.w, h = prim.h, c = prim.c, x = px, y = py }
		end,
		layer = function(_, s, lx, ly)
			layers[#layers + 1] = { s = s, x = lx, y = ly }
		end,
	}
	shape:draw(batch, x or 0, y or 0)
	return rects, layers
end

-- 行覆盖表：每个设备行只允许被一条 band 覆盖（重叠 = 半透明叠两遍，漏行 = 横缝）
local function row_map(shape)
	local rows = {}
	for _, b in ipairs(shape.bands) do
		for r = b.y0, b.y1 - 1 do
			if rows[r] then
				return nil, ("第 %d 行被两条 band 覆盖"):format(r)
			end
			rows[r] = shape.W - b.dx * 2
		end
	end
	for r = 0, shape.H - 1 do
		if not rows[r] then
			return nil, ("第 %d 行没有 band"):format(r)
		end
	end
	return rows
end

-- 相邻 band 必须共用同一条边（整数且严格相等）——这就是「不漏缝也不叠 alpha」的不变量
local function abut(shape)
	if shape.bands[1].y0 ~= 0 then
		return false, ("首条 band 从 %d 开始"):format(shape.bands[1].y0)
	end
	for i = 1, #shape.bands - 1 do
		local a, b = shape.bands[i], shape.bands[i + 1]
		if a.y1 ~= b.y0 then
			return false, ("第 %d/%d 条之间断开：%d ~ %d"):format(i, i + 1, a.y1, b.y0)
		end
	end
	if shape.bands[#shape.bands].y1 ~= shape.H then
		return false, ("末条 band 到 %d，应为 %d"):format(shape.bands[#shape.bands].y1, shape.H)
	end
	return true
end

-- 1) 胶囊：radius = h/2，两端是半圆
do
	local w, h = 240, 92
	local shape = theme.pill(w, h, 0xff000000)
	local _, layers = capture(shape, 10, 20)
	check("胶囊按当前比例建了设备几何", shape.scale == theme.get_scale() and shape.W == w and shape.H == h,
		("%s / %dx%d"):format(tostring(shape.scale), shape.W, shape.H))
	check("胶囊绘制套了 1 层（缩放到 1）", #layers == 2
		and math.abs(layers[1].s * theme.get_scale() - 1) < 0.01
		and layers[1].x == 10 and layers[1].y == 20 and layers[2].x == nil,
		("%d 次 layer"):format(#layers))

	local rows, why = row_map(shape)
	check("胶囊每行都只被一条 band 覆盖", rows ~= nil, why)

	local ok, detail = abut(shape)
	check("胶囊相邻 band 严丝合缝", ok, detail)

	local widest = 0
	for _, bw in pairs(rows or {}) do
		widest = math.max(widest, bw)
	end
	check("胶囊最宽处等于外框", widest == shape.W, ("%d vs %d"):format(widest, shape.W))

	local symmetric = true
	for y = 0, shape.H - 1 do
		if rows[y] ~= rows[shape.H - 1 - y] then
			symmetric = false
			break
		end
	end
	check("胶囊上下对称", symmetric)
	check("胶囊首行比最宽处窄", rows[0] < widest, ("%d vs %d"):format(rows[0], widest))
end

-- 2) 边界与 quad 都是整数：引擎按 1/256 定点截断位置，非整数边界就会错行
do
	local shape = theme.chunk(96, 112, 0xff000000, 18)
	local rects = capture(shape)
	local integral = true
	for _, b in ipairs(shape.bands) do
		if b.dx % 1 ~= 0 or b.y0 % 1 ~= 0 or b.y1 % 1 ~= 0 then
			integral = false
		end
	end
	for _, r in ipairs(rects) do
		if r.x % 1 ~= 0 or r.y % 1 ~= 0 or r.w % 1 ~= 0 or r.h % 1 ~= 0 then
			integral = false
		end
	end
	check("band 与 quad 都落在整数设备像素上", integral)
	check("radius>0 的形状是多条 band", #shape.bands > 1 and #rects == #shape.bands,
		("%d / %d"):format(#shape.bands, #rects))
end

-- 3) 换窗口比例：按新比例重建，边界仍是整数且相接（Web 1168x718 = 0.61x 这类）
do
	local shape = theme.pill(240, 92, 0xff000000)
	capture(shape)
	local w1, h1 = shape.W, shape.H

	theme.set_scale(0.5)
	capture(shape)
	check("缩到 0.5x 后设备尺寸减半", shape.scale == 0.5 and shape.W == 120 and shape.H == 46,
		("%s %dx%d"):format(tostring(shape.scale), shape.W, shape.H))
	local ok, detail = abut(shape)
	check("0.5x 下相邻 band 仍严丝合缝", ok, detail)

	theme.set_scale(2)
	capture(shape)
	check("放大到 2x 后设备尺寸翻倍", shape.W == 480 and shape.H == 184,
		("%dx%d"):format(shape.W, shape.H))
	ok, detail = abut(shape)
	check("2x 下相邻 band 仍严丝合缝", ok, detail)
	check("换比例前的几何与现在不同", w1 ~= shape.W or h1 ~= shape.H)

	theme.set_scale(1)
	capture(shape)
	check("回到 1x 复原", shape.W == 240 and shape.H == 92, ("%dx%d"):format(shape.W, shape.H))
end

-- 4) 半透明色（投影/遮罩）走同一条路径：不能压边、不能漏行，否则 alpha 会叠两遍/透底
do
	local shape = theme.chunk(96, 60, 0x33000000, 12)
	capture(shape)
	local ok, detail = abut(shape)
	check("半透明形状相邻 band 也严丝合缝", ok, detail)
	local rows, why = row_map(shape)
	check("半透明形状每行只覆盖一次", rows ~= nil, why)
	local repeated = false
	for i = 2, #shape.quads do
		-- 不透明色靠重复画盖缝的旧做法已删：每条 quad 的高度必须等于它负责的行数
		if shape.quads[i][1].h ~= shape.bands[i].y1 - shape.bands[i].y0 then
			repeated = true
			break
		end
	end
	check("没有额外的压缝条（quad 高度 = band 行数）", not repeated)
end

-- 5) radius 0：退化成单个矩形
do
	local shape = theme.chunk(100, 60, 0xff000000, 0)
	local rects = capture(shape)
	check("radius=0 只有一条矩形", #rects == 1 and shape.bands[1].dx == 0,
		tostring(#rects))
	check("radius=0 尺寸等于外框", rects[1].w == 100 and rects[1].h == 60,
		("%dx%d"):format(rects[1].w, rects[1].h))
end

-- 6) 半径超过高度一半时按高度夹取：不会算到负宽
-- （几何是 draw 时按当前比例懒建的，所以先画一次再检查）
do
	local shape = theme.chunk(80, 40, 0xff000000, 999)
	capture(shape)
	local rows, why = row_map(shape)
	check("超大半径按高度夹取", rows ~= nil, why)
	local width_ok = true
	for _, b in ipairs(shape.bands) do
		if shape.W - b.dx * 2 < 1 then
			width_ok = false
		end
	end
	check("每行宽度至少 1px", width_ok)
end

-- 7) 进度条：100 档填充都在轨道里，满档等于内宽
do
	local bar = theme.bar(380, 28, {})
	check("进度条有 100 档", #bar.fills == 100, tostring(#bar.fills))
	local inner = 380 - bar.inset * 2
	check("满档填充等于内宽", bar.fills[100].w == inner,
		("%d vs %d"):format(bar.fills[100].w, inner))
	check("半档填充宽约一半", bar.fills[50].w == math.floor(inner * 0.5 + 0.5),
		tostring(bar.fills[50].w))

	local opened, layers = 0, {}
	local widest = 0
	local batch = {
		add = function(_, prim)
			widest = math.max(widest, prim.w)
		end,
		layer = function(_, s, lx, ly)
			if s then
				opened = opened + 1
				layers[opened] = { x = lx, y = ly }
			end
		end,
	}
	bar:draw(batch, 0, 0, 0.5, false)
	check("轨道 + 填充各开一层", opened == 2, tostring(opened))
	check("填充 layer 缩进在轨道内", layers[2] and layers[2].x == bar.inset,
		tostring(layers[2] and layers[2].x))
	check("填充不超出轨道宽度", widest <= bar.w, tostring(widest))
end

-- 8) 背景棋盘：格子互相压 1px，避免相邻格边界漏出清屏色
do
	local shape = theme.backdrop()
	local rects = {}
	local batch = {
		add = function(_, prim, px, py)
			rects[#rects + 1] = { w = prim.w, h = prim.h, x = px, y = py }
		end,
	}
	-- backdrop.draw 不带 self（场景里就是 .draw(batch) 这么调）
	shape.draw(batch)
	local cw = math.ceil(1920 / 9)
	local ch = math.ceil(1080 / 5)
	local overlapped = true
	for i, r in ipairs(rects) do
		-- 只有不是最后一行/列才多压 1px（否则会溢出设计区域）
		local row = math.floor((i - 1) / 9) + 1
		local col = (i - 1) % 9 + 1
		local tw = cw + (col < 9 and 1 or 0)
		local th = ch + (row < 5 and 1 or 0)
		if r.w ~= tw or r.h ~= th then
			overlapped = false
			break
		end
	end
	check("背景格多压 1px 缝", #rects == 45 and overlapped, tostring(#rects))
end

if failures == 0 then
	print("\nUI OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
