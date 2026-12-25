-- 文本绘制 + label 缓存。
--
-- 轻扁平口径：正文/标题默认深可可棕（没传 color 时的兜底色），界面调用方一般会
-- 显式传 theme.colors.text_ink / text_cream 等覆盖色；只有大标题档保留描边样式，
-- 普通文字不加描边、不加硬投影，保持纸面干净。
-- 颜色可通过 draw 的 color 参数覆盖（棕色面板上用奶油色、标题用青柠色）。
local mattext = require "soluna.material.text"

local M = {
	ready = false,
	cache = {},
	measures = {},
	warned = {},
}

-- stroke 是描边半径，drop 是硬投影偏移（都只在 display 上开）。
local STYLES = {
	{ key = "body", size = 26, color = 0xff4a2412 },
	{ key = "body", size = 18, color = 0xff4a2412 },
	{ key = "title", size = 128, color = 0xff4a2412, stroke = 6, drop = { 10, 12 } },
	{ key = "body", size = 28, color = 0xff4a2412 },
	{ key = "body", size = 44, color = 0xff4a2412 },
	{ key = "num", size = 56, color = 0xff4a2412 },
	{ key = "title", size = 72, color = 0xff4a2412 },
	{ key = "body", size = 22, color = 0xff4a2412 },
	-- 英文长标题（如 Plants vs. Zombies）降一档，保证单行不换行
	{ key = "title", size = 96, color = 0xff4a2412, stroke = 5, drop = { 8, 10 } },
}

local STROKE_COLOR = 0xff3a1b0c

-- 多行 label（文案里带 \n）专用的一套 style：行距按这个倍率放大。
--
-- 引擎默认用 OS/2 的 sTypoAscender / sTypoDescender 算行高，Noto Sans SC 这组值正好
-- 是 1em（880 / -120 / lineGap 0），于是行距 = 字号：带 \n 的按钮两行字上下贴死甚至
-- 叠在一起（竖版设置页的「静音 / 关」）。传 line_height 后引擎把多出来的 leading
-- 上下平分，单行文字的基线位置与行高无关（数学上恒等），所以只有「文案里真的带换行」
-- 的调用才走这一套；自动折行的长文本（关卡 tips / 图鉴）仍用默认 style，能容纳的
-- 行数不变，不会因为行距变大被直接截掉。
--
-- 取 1.3 而不是字体 hhea 的 1.448：竖版按钮只有 112 设计像素高，英文标签在别的系统
-- 字体下可能折成三行，1.448 倍的 28px 字号要 123px，第三行会被引擎整行丢掉（连状态
-- 「On/Off」一起没）。1.3 倍留出 8px 行间空档已经不再贴在一起，三行 108px 仍放得下。
local MULTILINE_RATIO = 1.3

-- 引擎 block() 返回两个闭包：label（把文字烘成图元）与 layout（算行矩形）。
-- 量字宽必须用 layout：label 调出来的第二个返回值是行高（数字），不是 layout 对象，
-- 拿它去 :line(1) 会抛错（会被 pcall 吞掉，表现为永远量不到宽度）。
local ALIGNS = {
	{ key = "c", code = "CV" },
	{ key = "l", code = "LV" },
	{ key = "r", code = "RV" },
}

-- 宿主测试的替身 block 只返回 label（没有 layout），此时 layouts 里是 nil，
-- 调用方按「量不到字宽」处理，别把替身塞来的数字当 layout 用。
local function make_blocks(styles)
	local blocks, layouts = {}, {}
	for _, a in ipairs(ALIGNS) do
		local label, layout = mattext.block(styles, a.code)
		blocks[a.key] = label
		layouts[a.key] = layout
	end
	return blocks, layouts
end

function M.init(fontcobj, ids)
	if not (fontcobj and ids and ids.body) then
		print "warning: no font available, text disabled"
		return false
	end

	local styles, stroke_styles = {}, {}
	local multi_styles, multi_stroke_styles = {}, {}
	for i, s in ipairs(STYLES) do
		local id = ids[s.key] or ids.body
		-- line_height 必须是整数：引擎侧按 lua_tointegerx 取值
		local line_height = math.floor(s.size * MULTILINE_RATIO + 0.5)
		styles[i] = { font = id, size = s.size, color = s.color }
		stroke_styles[i] = { font = id, size = s.size, color = STROKE_COLOR }
		multi_styles[i] = { font = id, size = s.size, color = s.color, line_height = line_height }
		multi_stroke_styles[i] = { font = id, size = s.size, color = STROKE_COLOR, line_height = line_height }
	end

	M.fontcobj = fontcobj
	M.styles = mattext.styles(fontcobj, styles)
	M.stroke_styles = mattext.styles(fontcobj, stroke_styles)
	M.multiline_styles = mattext.styles(fontcobj, multi_styles)
	M.multiline_stroke_styles = mattext.styles(fontcobj, multi_stroke_styles)
	-- 引擎对齐码：L/C/R 是水平，T/V/B 是垂直（C 不是垂直居中，V 才是）。
	-- 三种常用组合：CV 卡片/按钮居中，LV 正文左对齐，RV 页码右对齐。
	M.blocks, M.layouts = make_blocks(M.styles)
	M.stroke_blocks = make_blocks(M.stroke_styles)
	M.multiline_blocks, M.multiline_layouts = make_blocks(M.multiline_styles)
	M.multiline_stroke_blocks = make_blocks(M.multiline_stroke_styles)
	M.ready = true
	-- 切换语言会重建 styles；旧 label 是按旧字体烘的，必须丢掉。
	M.cache = {}
	return true
end

-- style 是 STYLES 的 1-based 下标；color 是可选的十六进制覆盖（大写、无 #）；
-- align 是 "c"（默认，按钮/卡面）、"l"（正文左对齐）或 "r"（页码右对齐）；
-- multiline 为真时改用行距放大的那套 style（文案里带 \n 的按钮用，见 MULTILINE_RATIO）。
-- 缓存 key 不含 x/y：label 只由 (style, 宽高, 颜色, 对齐, 文本) 决定，
-- 按钮回弹/卡片悬停时坐标每帧变，不能因此反复烘新 label。
function M.draw(batch, style, str, x, y, w, h, color, align, multiline)
	if not M.ready then
		return
	end
	-- block 的宽高是整数像素（引擎侧 luaL_optinteger），而调用方常按比例算
	-- （如 BAR_W * 0.7 = 543.2），Lua 5.5 不会隐式截断，取整后再烘 label。
	w = w and math.floor(w + 0.5)
	h = h and math.floor(h + 0.5)
	local cfg = STYLES[style]
	if not cfg then
		-- 越界样式会让文字静静消失，打一次 warn 方便定位调用点
		if not M.warned[style] then
			M.warned[style] = true
			print(("warning: text.draw 未知 style %s"):format(tostring(style)))
		end
		return
	end
	local align = align or "c"
	local blocks = multiline and M.multiline_blocks or M.blocks
	local stroke_blocks = multiline and M.multiline_stroke_blocks or M.stroke_blocks
	local block = blocks[align] or blocks.c
	local stroke_block = stroke_blocks[align] or stroke_blocks.c
	local key = table.concat({ style, w, h, color or "", align, multiline and "m" or "", str }, "|")
	local entry = M.cache[key]
	if not entry then
		local prefix = ("[s%d]"):format(style - 1)
		local wrap = color and prefix .. "[" .. color .. "]" or prefix
		entry = {
			main = block(wrap .. str, w, h),
		}
		if cfg.stroke then
			entry.stroke = stroke_block(prefix .. str, w, h)
		end
		M.cache[key] = entry
	end
	if entry.stroke then
		local r = cfg.stroke
		for _, off in ipairs({ { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r },
			{ r, r }, { -r, -r }, { r, -r }, { -r, r } }) do
			batch:add(entry.stroke, x + off[1], y + off[2])
		end
		-- 描边之后再来一道同色硬投影，方向与参考图的右下阴影一致
		local drop = cfg.drop or { r, r }
		batch:add(entry.stroke, x + drop[1], y + drop[2])
	end
	batch:add(entry.main, x, y)
end

-- 量一行文本的自然宽度：引擎 block 除了 label 还返回 layout，line(1).width 就是这一行
-- 的行矩形宽度。文字链接这类要「贴着字面」画高亮的图元用它定宽；没有字体、或宿主
-- 机替身只返回假 label 时给 nil，调用方自己退回固定宽度。
-- 结果按 (style, 文案) 缓一份：measure 会多烘一个 label，不能每帧都调。
function M.measure(style, str)
	if not M.ready or type(str) ~= "string" or not STYLES[style] then
		return nil
	end
	local key = style .. "|" .. str
	local cached = M.measures[key]
	if cached then
		return cached
	end
	local layout = M.layouts and M.layouts.l
	if not layout then
		return nil
	end
	local prefix = ("[s%d]"):format(style - 1)
	local ok, width = pcall(function()
		local pos = layout(prefix .. str)
		local line = pos and pos:line(1)
		return line and line.width
	end)
	-- 只缓存量成功的结果：字体未就绪 / 替身返回假 label 时下帧再试，别把 nil 钉死
	if ok and type(width) == "number" and width > 0 then
		M.measures[key] = width
		return width
	end
	return nil
end

function M.clear()
	M.cache = {}
	M.measures = {}
end

return M
