-- UI 形状门禁：圆角/胶囊的几何必须连续、对称、不越界，相邻横条严丝合缝。
--
-- `round_rect` 有两条路径（见 src/ui/theme.lua）：默认是片元 SDF（1 个 quad，下面单独验
-- 它的单位换算与不重建）；回退是逐行横条——引擎给 quad 的「位置」做 1/256 定点截断、
-- 尺寸走浮点乘，所以横条边界必须取整到整窗口像素、在 K = 1.0001/S 的 layer 里画，
-- 圆弧左右沿的不足一像素部分用 alpha 打折的 1px 边条补（覆盖率抗锯齿）。
-- 本文件先 `theme.use_sdf(false)` 锁回退路径，最后再验 SDF 路径。
-- 这份用例锁住：边界整数且首尾覆盖 0..H、相邻严格相接、左右/上下对称、最宽等于外框、
-- 每行 quad 不重叠且铺满该行、圆弧处确实有抗锯齿边条、换比例后重建成新的窗口尺寸、
-- 半透明色与不透明色同一条路径、以及进度条/背景的拼缝。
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
-- Hud 会连带 require 精灵注册表；单测没有引擎，给一个不会装载图集的替身。
package.loaded["soluna"] = {
	load_sprites = function()
		return nil
	end,
}

-- extlua 材质（圆角矩形 SDF）：单测里没有 cpath，用 mock 代替真正的 C 模块。
-- rrect 只记录参数并返回一个假 stream（真模块返回 32B 的 batch stream）。
local rrect_calls = {}
package.loaded["ext.material.sdf_rrect"] = {
	rrect = function(w, h, radius, rim, fill, rim_color)
		rrect_calls[#rrect_calls + 1] = {
			w = w, h = h, radius = radius, rim = rim, fill = fill, rim_color = rim_color,
		}
		return "rrect:" .. #rrect_calls
	end,
}

local theme = require "src.ui.theme"

-- 下面的断言锁的是 band 回退路径的几何；SDF 路径单独在第 10 组验。
theme.use_sdf(false)
check("可显式关掉 SDF 退回 band", theme.uses_sdf() == false)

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

-- 行覆盖表：每个窗口行恰好被一条 band 覆盖（重叠 = 同一行画两遍，漏行 = 横缝）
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

-- 行内拼块：一行里的 quad 必须左右不重叠，且「覆盖量」之和等于这一行应当覆盖的宽度。
-- 圆弧处两头的抗锯齿边条按 1 窗口 px 宽、alpha 打折画，所以几何宽度会略超；
-- 用 alpha 加权后的覆盖量校验（可见面积 = 弧线扫过的面积）。
local function row_tiles(shape, rects, rows)
	local by_row = {}
	for _, q in ipairs(rects) do
		for r = q.y, q.y + q.h - 1 do
			local list = by_row[r]
			if not list then
				list = {}
				by_row[r] = list
			end
			list[#list + 1] = q
		end
	end
	for r = 0, shape.H - 1 do
		local list = by_row[r]
		if not list then
			return false, ("第 %d 行没有 quad"):format(r)
		end
		table.sort(list, function(a, b)
			return a.x < b.x
		end)
		local cov = 0
		local maxa = 1
		for _, q in ipairs(list) do
			local a = (q.c >> 24) & 0xff
			if a > maxa then
				maxa = a
			end
		end
		for i, q in ipairs(list) do
			if i > 1 and q.x < list[i - 1].x + list[i - 1].w - 1e-6 then
				return false, ("第 %d 行 quad 在 x=%d 处重叠"):format(r, q.x)
			end
			-- 归一化到这一行的本体 alpha：遮罩/投影整体半透明，不能直接把 alpha 当覆盖率
			cov = cov + q.w * (((q.c >> 24) & 0xff) / maxa)
		end
		if math.abs(cov - rows[r]) > 0.5 then
			return false, ("第 %d 行覆盖 %.2f，应为 %.2f"):format(r, cov, rows[r])
		end
	end
	return true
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
	local rects, layers = capture(shape, 10, 20)
	check("胶囊按当前比例建了窗口几何", shape.scale == theme.get_scale() and shape.W == w and shape.H == h,
		("%s / %dx%d"):format(tostring(shape.scale), shape.W, shape.H))
	check("胶囊绘制套了 1 层（缩放到 1）", #layers == 2
		and math.abs(layers[1].s * theme.get_scale() - 1) < 0.01
		and layers[1].x == 10 and layers[1].y == 20 and layers[2].x == nil,
		("%d 次 layer"):format(#layers))

	local rows, why = row_map(shape)
	check("胶囊每行都只被一条 band 覆盖", rows ~= nil, why)

	local ok, detail = abut(shape)
	check("胶囊相邻 band 严丝合缝", ok, detail)

	local tiled, tdetail = row_tiles(shape, rects, rows or {})
	check("胶囊每行 quad 不重叠且铺满", tiled, tdetail)

	local widest = 0
	for _, bw in pairs(rows or {}) do
		widest = math.max(widest, bw)
	end
	check("胶囊最宽处等于外框", math.abs(widest - shape.W) < 0.5, ("%.2f vs %d"):format(widest, shape.W))

	local symmetric = true
	for y = 0, shape.H - 1 do
		if math.abs(rows[y] - rows[shape.H - 1 - y]) > 1e-6 then
			symmetric = false
			break
		end
	end
	check("胶囊上下对称", symmetric)
	check("胶囊首行比最宽处窄", rows[0] < widest, ("%.2f vs %.2f"):format(rows[0], widest))

	-- 圆弧上确实有「半透明覆盖率边条」：没有它就是一格一格的硬台阶（锯齿）
	local aa = 0
	for _, r in ipairs(rects) do
		if ((r.c >> 24) & 0xff) < 0xff then
			aa = aa + 1
		end
	end
	check("胶囊圆弧有抗锯齿边条", aa > 0, tostring(aa))
end

-- 2) 位置与 quad 都是整数：引擎按 1/256 定点截断位置，非整数 quad 边界就会错行
do
	local shape = theme.chunk(96, 112, 0xff000000, 18)
	local rects = capture(shape)
	local integral = true
	for _, b in ipairs(shape.bands) do
		if b.y0 % 1 ~= 0 or b.y1 % 1 ~= 0 then
			integral = false
		end
	end
	for _, r in ipairs(rects) do
		if r.x % 1 ~= 0 or r.y % 1 ~= 0 or r.w % 1 ~= 0 or r.h % 1 ~= 0 then
			integral = false
		end
	end
	check("band 行边界与 quad 都落在整窗口像素上", integral)
	local rows = row_map(shape)
	local tiled = row_tiles(shape, rects, rows or {})
	-- 直边段会并成一条 quad，所以 quad 数少于 band 数；圆角段一行至少 2 条
	check("radius>0 的形状是多条 band 且有边条", #shape.bands > 1 and #rects > 20 and tiled,
		("%d / %d"):format(#shape.bands, #rects))
end

-- 3) 换窗口比例：按新比例重建，边界仍是整数且相接（Web 1168x718 = 0.61x 这类）
do
	local shape = theme.pill(240, 92, 0xff000000)
	capture(shape)
	local w1, h1 = shape.W, shape.H

	theme.set_scale(0.5)
	capture(shape)
	check("缩到 0.5x 后窗口尺寸减半", shape.scale == 0.5 and shape.W == 120 and shape.H == 46,
		("%s %dx%d"):format(tostring(shape.scale), shape.W, shape.H))
	local ok, detail = abut(shape)
	check("0.5x 下相邻 band 仍严丝合缝", ok, detail)
	local rects = capture(shape)
	local rows = row_map(shape)
	local tiled, tdetail = row_tiles(shape, rects, rows or {})
	check("0.5x 下每行 quad 仍铺满", tiled, tdetail)

	theme.set_scale(2)
	capture(shape)
	check("放大到 2x 后窗口尺寸翻倍", shape.W == 480 and shape.H == 184,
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
	local rects = capture(shape)
	local ok, detail = abut(shape)
	check("半透明形状相邻 band 也严丝合缝", ok, detail)
	local rows, why = row_map(shape)
	check("半透明形状每行只覆盖一次", rows ~= nil, why)
	local tiled, tdetail = row_tiles(shape, rects, rows or {})
	check("半透明形状每行 quad 不重叠且铺满", tiled, tdetail)

	-- 同一行里不允许出现两块互相覆盖的实体（旧做法是画一条更宽的“压缝条”）
	local repeated = false
	for _, q in ipairs(rects) do
		if q.w <= 0 or q.h <= 0 then
			repeated = true
			break
		end
	end
	check("没有额外的压缝条（quad 尺寸为正）", not repeated)
end

-- 5) radius 0：退化成单个矩形
do
	local shape = theme.chunk(100, 60, 0xff000000, 0)
	local rects = capture(shape)
	check("radius=0 只有一条矩形", #rects == 1 and math.abs(shape.bands[1].dx) < 1e-6,
		tostring(#rects))
	check("radius=0 尺寸等于外框", rects[1].w == 100 and rects[1].h == 60,
		("%dx%d"):format(rects[1].w, rects[1].h))
end

-- 6) 半径超过高度一半时按高度夹取：不会算到负宽
-- （几何是 draw 时按当前比例懒建的，所以先画一次再检查）
do
	local shape = theme.chunk(80, 40, 0xff000000, 999)
	local rects = capture(shape)
	local rows, why = row_map(shape)
	check("超大半径按高度夹取", rows ~= nil, why)
	local width_ok = true
	for _, q in ipairs(rects) do
		if q.w < 1 then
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
	local shape = theme.lawn()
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

	local Canvas = require "src.view.canvas"
	local canvas = Canvas.new(1920, 1080)
	local band = theme.full_width_band(104, theme.colors.header)
	-- 1367×768 这类非整除窗口宽高比会让 margin_x 成为小数，quad 宽必须取整
	for _, size in ipairs { {3440, 1440}, {5120, 1440}, {1280, 1024}, {1367, 768} } do
		canvas:resize(size[1], size[2])
		local left, top = canvas:to_design(0, 0)
		local right, bottom = canvas:to_design(size[1], size[2])
		rects = {}
		shape.draw(batch)
		local first, last = rects[1], rects[#rects]
		check(("背景铺满 %d×%d 窗口"):format(size[1], size[2]),
			first.x <= left and first.y <= top
				and last.x + last.w >= right and last.y + last.h >= bottom)

		rects = {}
		band(batch, 0)
		first = rects[1]
		check(("横带铺满 %d×%d 窗口宽度"):format(size[1], size[2]),
			#rects == 1 and first.x <= left and first.x + first.w >= right)
	end
	canvas:resize(1920, 1080)
end

-- 9) 描边容器（theme.frame / theme.bar 的 track 都走这条 rim 路径）：填充必须整整齐齐
-- 缩在描边带内侧，而且上下描边必须是**同一个整窗口像素厚度**。
-- 历史坑：build() 曾把「内圈高度」当成 h（应为 h - rim*2），底部内圈多伸出 rim 厚，
-- 整条底边描边被填充盖掉——胶囊看着「底边是错的」；后来又按设计坐标判窗口，rim*S
-- 带小数时（Web 超采样下 S≈0.857，3*S=2.57）一侧进 3 行、另一侧只进 2 行，底部仍比
-- 顶部细一档。这里锁住：上下等厚（窗口 px 严格相等）。
do
	local rim, w, h = 3, 240, 92
	local fill, rim_color = 0xff00ff00, 0xff0000ff
	local shape = theme.chunk(w, h, fill, h / 2, { rim = rim, rim_color = rim_color })
	local bad = nil
	for _, S in ipairs({ 1, 0.6648, 0.8567, 0.4204, 2, 3 }) do
		theme.set_scale(S)
		local rects = capture(shape)
		local top, bottom = math.huge, -math.huge
		for _, q in ipairs(rects) do
			if q.c == fill then
				top = math.min(top, q.y)
				bottom = math.max(bottom, q.y + q.h)
			end
		end
		local want = math.max(1, math.floor(rim * S + 0.5))
		if top < want then
			bad = ("S=%.4f 填充顶端 %d 压进顶部描边（应 ≥ %d 窗口 px）"):format(S, top, want)
		elseif shape.H - bottom < want then
			bad = ("S=%.4f 填充底端 %d 盖过底部描边（应 ≤ %d 窗口 px）"):format(S, shape.H - bottom, want)
		elseif math.abs(top - (shape.H - bottom)) > 0.001 then
			bad = ("S=%.4f 上下描边不等厚：顶 %.2f / 底 %.2f 窗口 px"):format(S, top, shape.H - bottom)
		end
		if bad then
			break
		end
	end
	theme.set_scale(1)
	capture(shape)
	check("描边容器：填充不盖住顶部/底部描边且上下等厚", bad == nil, bad)
end

-- 10) SDF 路径（extlua 材质）：一个圆角矩形只发 1 个 quad，尺寸/半径/描边按
--    「整窗口像素」算，位置直接用窗口坐标，不能再开 layer（layer 会把位置也乘上 K）。
-- 差异：band 路径一个胶囊在 2x 下是几十个 quad，SDF 路径 1 个；两者尺寸同口径（
-- W/H 都是窗口 px），所以同一个形状只需在换比例时重建一次。
do
	theme.use_sdf(true)
	check("SDF 开关生效", theme.uses_sdf() == true)

	local c = theme.colors
	local probe = { add = function() end, layer = function() end }
	theme.tile(180, 96, c.cream):draw(probe, 0, 0)
	local function has_layer(first, color)
		for i = first, #rrect_calls do
			if rrect_calls[i].fill == color then return true end
		end
	end
	check("列表卡有软陶底边、高光和奶油面", has_layer(1, 0xffcf8841)
		and has_layer(1, 0xfffff6d2) and has_layer(1, c.cream))
	local first = #rrect_calls + 1
	theme.card(0, 0, 460, 240).draw(probe)
	check("内容卡共用木框和软陶内衬", has_layer(first, 0xffc67940) and has_layer(first, c.cream))
	local old_text = package.loaded["src.ui.text"]
	package.loaded["src.ui.text"] = { draw = function() end }
	local Button = require "src.ui.button"
	package.loaded["src.ui.text"] = old_text
	package.loaded["src.ui.button"] = nil
	local b = Button.new { x = 0, y = 0, color = c.mint, active_color = c.primary, active_text = c.text_light }
	b:set_bounds(0, 0, 280, 72)
	b.active, b.pressed = true, true
	first = #rrect_calls + 1
	b:draw(probe)
	check("重排后选中按钮按下仍为深绿", has_layer(first, c.primary_lo) and has_layer(first, c.primary))

	local base = #rrect_calls
	local shape = theme.pill(240, 92, 0xff00ff00)
	local adds, opened = {}, 0
	local batch = {
		add = function(_, prim, px, py)
			adds[#adds + 1] = { prim = prim, x = px, y = py }
		end,
		layer = function()
			opened = opened + 1
		end,
	}
	theme.set_scale(2)
	shape:draw(batch, 100, 50)
	local call = rrect_calls[#rrect_calls]
	check("SDF：一个胶囊 = 1 个 quad", #adds == 1 and #rrect_calls == base + 1, tostring(#adds))
	check("SDF：位置直接用窗口坐标且不开 layer", opened == 0 and adds[1].x == 100 and adds[1].y == 50,
		("layer=%d x=%s y=%s"):format(opened, tostring(adds[1] and adds[1].x), tostring(adds[1] and adds[1].y)))
	check("SDF：尺寸/半径按整像素（2x）",
		call.w == 480 and call.h == 184 and call.radius == 92 and call.rim == 0 and call.fill == 0xff00ff00,
		("%dx%d r=%d rim=%d"):format(call.w, call.h, call.radius, call.rim))

	-- 同一比例下重画不重建（不在帧里白调 C）
	local n = #rrect_calls
	shape:draw(batch, 100, 50)
	check("SDF：同比例重画不重建", #rrect_calls == n)

	-- 换比例→窗口尺寸/描边跟着变；描边按 round(rim*S) 取整（与 band 路径同口径）
	local framed = theme.chunk(240, 92, 0xff00ff00, 46, { rim = 3, rim_color = 0xff0000ff })
	local bad = nil
	for _, S in ipairs({ 1, 0.6648, 0.8567, 2, 3 }) do
		theme.set_scale(S)
		framed:draw(batch, 0, 0)
		local c = rrect_calls[#rrect_calls]
		local want_rim = math.max(1, math.floor(3 * S + 0.5))
		if c.w ~= math.floor(240 * S + 0.5) or c.h ~= math.floor(92 * S + 0.5) then
			bad = ("S=%.4f 尺寸不对：%dx%d"):format(S, c.w, c.h)
		elseif c.radius ~= math.floor(46 * S + 0.5) or c.rim ~= want_rim then
			bad = ("S=%.4f 半径/描边不对：r=%d rim=%d（应 %d/%d）"):format(S, c.radius, c.rim,
				math.floor(46 * S + 0.5), want_rim)
		elseif c.rim_color ~= 0xff0000ff then
			bad = ("S=%.4f 描边色丢了"):format(S)
		end
		if bad then
			break
		end
	end
	check("SDF：换比例后按窗口像素重建半径/描边", bad == nil, bad)

	theme.set_scale(1)
	theme.use_sdf(false)
	check("关掉 SDF 后回到 band", theme.uses_sdf() == false)
end

-- 骨骼贴图与圆角按材质 ID 分批。圆角先画时也必须有合法的纹理绑定。
do
	local function bindings()
		return {
			vbuffer = function() end,
			sampler = function() end,
			view = function(self, slot, view) self[slot] = view end,
		}
	end
	package.loaded["soluna.render"] = {
		buffer = function(def) return def end,
		bindings = bindings,
		image = function(def) return def end,
		view = function(def) return def end,
	}
	package.loaded["soluna.material.ext"] = { new = function(def) return def end }

	local sprite_id, rrect_id
	package.loaded["ext.material.perspective_quad"] = {
		instance_size = 64,
		set_material_id = function(id) sprite_id = id end,
	}
	local rrect = package.loaded["ext.material.sdf_rrect"]
	rrect.instance_size = 64
	rrect.set_material_id = function(id) rrect_id = id end

	local ctx = { id = 256, settings = { draw_instance = 4 }, views = { storage = {} }, bank_ptr = {} }
	local sprite = assert(loadfile("src/material/perspective_quad.lua"))(ctx)
	ctx.id = 257
	local rounded = assert(loadfile("src/material/sdf_rrect.lua"))(ctx)
	check("骨骼贴图与圆角分别注册材质", sprite_id == 256 and rrect_id == 257
		and sprite.cobj.id == sprite_id and rounded.cobj.id == rrect_id)
	check("骨骼贴图保留图集绑定", sprite.cobj.sprite_bank == ctx.bank_ptr and sprite.cobj.texture_view_slot == 1)
	local img, view = table.unpack(rounded.keepalive)
	check("圆角持有独立的占位纹理", rounded.cobj.sprite_bank == nil and rounded.cobj.bindings[1] == view
		and view.texture == img and img.width == 1 and img.height == 1)
end

-- 文字烘 label：调用方常按比例算宽（BAR_W * 0.7 = 543.2 这种），
-- 而引擎 block(str, w, h) 的宽高是 luaL_optinteger，Lua 5.5 不会隐式截断。
-- 这里用替身模拟「非整数就报错」，锁住 text.draw 会先取整。
do
	package.loaded["soluna.material.text"] = {
		styles = function(_, list) return list end,
		block = function(list, align)
			return function(str, w, h)
				assert(math.type(w) == "integer",
					"bad argument #2 to 'block' (number has no integer representation)")
				assert(h == nil or math.type(h) == "integer",
					"bad argument #3 to 'block' (number has no integer representation)")
				return { str = str, w = w, h = h, style = list[1], align = align }
			end
		end,
	}

	local text = require "src.ui.text"
	text.init("font", { body = 1, title = 1, num = 1 })

	local adds = {}
	local batch = { add = function(_, prim) adds[#adds + 1] = prim end }

	local ok, err = pcall(text.draw, batch, 2, "hint", 0, 0, 543.2, 28, 0xff000000, "l")
	check("text.draw 接受小数宽高", ok, tostring(err))
	check("小数宽度向上取整后烘 label", ok and #adds == 1 and adds[1].w == 543 and adds[1].h == 28,
		ok and ("w=%s h=%s"):format(tostring(adds[1].w), tostring(adds[1].h)) or tostring(err))

	-- 缓存 key 也按取整后的宽高，同一次绘制不应重复烘
	local n = #adds
	text.draw(batch, 2, "hint", 0, 0, 543.2, 28, 0xff000000, "l")
	check("同宽高再次绘制命中缓存", #adds == n + 1 and adds[#adds] == adds[1])

	text.clear()
end

-- 量字宽：引擎 block() 返回 (label, layout) 两个闭包，量宽必须用 layout。
-- label 的第二个返回值是行高（数字）：把它当 layout 调 :line(1) 会抛错并被
-- pcall 吞掉，measure 就永远返回 nil（设置页外链高亮退化成固定宽度）。
do
	local calls = { label = 0, layout = 0 }
	package.loaded["soluna.material.text"] = {
		styles = function(_, list) return list end,
		block = function(_, _align)
			return function(str)          -- label：返回 (图元, 行高)
					calls.label = calls.label + 1
					return { str = str }, 24
				end,
				function(str)             -- layout：返回行矩形
					calls.layout = calls.layout + 1
					return {
						line = function(_, n)
							return n == 1 and { width = #str * 10 } or nil
						end,
					}
				end
		end,
	}

	-- text.lua 顶部自己 require 了 mattext，换替身必须连模块一起重载
	package.loaded["src.ui.text"] = nil
	local text = require "src.ui.text"
	text.init("font", { body = 1, title = 1, num = 1 })

	-- 前缀 [s1] 四个字符 + "abcd" 四个字符 = 80
	local w = text.measure(2, "abcd")
	check("measure 用 layout 量出行宽", w == 80, tostring(w))
	local before = calls.layout
	check("measure 同文案命中缓存", text.measure(2, "abcd") == 80 and calls.layout == before,
		("%s/%d"):format(tostring(w), calls.layout - before))
	text.clear()
	check("measure 换文案重新量", text.measure(2, "abcde") == 90, tostring(text.measure(2, "abcde")))
	text.clear()
end

-- 关卡 tips：Unity 富文本必须清干净，分页不能超宽。
-- 这里不依赖字体/渲染，纯字符串口径。
do
	local Tips = require "src.ui.tips"
	local raw = "<size=18>标题</size><br><color=#ff0000>红色</color> &amp; <u>下划线</u>\n\n\n\n第二段"
	local clean = Tips.clean(raw)
	check("tips 去掉富文本标签", not clean:find("<", 1, true), clean)
	check("tips 还原实体", not clean:find("&amp;", 1, true) and clean:find(" & ", 1, true) ~= nil, clean)
	check("tips 保留换行", clean:find("\n", 1, true) ~= nil, clean)
	check("tips 压缩空行", not clean:find("\n\n\n", 1, true), clean)

	local pages = Tips.pages(raw, 20)
	check("tips 分页非空", #pages >= 1, tostring(#pages))
	local oversize = 0
	for _, page in ipairs(pages) do
		if #page > 20 then
			oversize = oversize + 1
		end
	end
	check("tips 每页不超长", oversize == 0, tostring(oversize))

	check("空 tips 返回空页", #Tips.pages(nil, 20) == 0 and #Tips.pages("  ", 20) == 0)

	local long = string.rep("僵尸来了。", 30)
	local many = Tips.pages(long, 40)
	check("长文自动分多页", #many > 1, tostring(#many))

	-- 切点必须落在完整 UTF-8 字符上：按字节硬切会把中文截成半个字符。
	local mixed = "僵尸来了！Sun 25. 向日葵；继续防守。"
	for _, budget in ipairs { 4, 7, 11, 20, 40 } do
		local chunks = Tips.pages(mixed, budget)
		local broken = 0
		for _, page in ipairs(chunks) do
			if utf8.len(page) == nil then broken = broken + 1 end
		end
		check("tips 分页不切断 UTF-8 字符 " .. budget, #chunks > 0 and broken == 0, tostring(broken))
	end
	local joined = table.concat(many, ""):gsub("\n", "")
	check("tips 分页不丢字", joined == long, joined:sub(1, 40))
	local oversize_utf8 = 0
	for _, page in ipairs(Tips.pages(mixed, 11)) do
		if #page > 11 then oversize_utf8 = oversize_utf8 + 1 end
	end
	check("tips 仍守住字节预算", oversize_utf8 == 0, tostring(oversize_utf8))
end

-- 顶栏卡牌冷却遮罩：按已充能进度从底部往上长（cd 是剩余时间）。
do
	local Hud = require "src.ui.hud"
	check("冷却遮罩刚用时只露底部一层",
		Hud.cooldown_mask_step(50, 50) == 1, tostring(Hud.cooldown_mask_step(50, 50)))
	check("冷却遮罩过半时长到半张卡",
		Hud.cooldown_mask_step(25, 50) == 10, tostring(Hud.cooldown_mask_step(25, 50)))
	check("冷却遮罩快充满时覆盖整张卡",
		Hud.cooldown_mask_step(0.1, 50) == 20, tostring(Hud.cooldown_mask_step(0.1, 50)))
end

if failures == 0 then
	print("\nUI OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
