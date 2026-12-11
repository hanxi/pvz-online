-- 文本绘制 + label 缓存。
--
-- 「草坪台账」口径：正文/标题深可可棕，数字也用棕色（阳光靠黄色硬币表达），
-- 只有大标题走「青柠字 + 深棕粗描边 + 硬投影」。普通文字不加描边，保持纸面干净。
-- 颜色可通过 draw 的 color 参数覆盖（棕色面板上用奶油色、标题用青柠色）。
local mattext = require "soluna.material.text"

local M = {
	ready = false,
	cache = {},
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

function M.init(fontcobj, ids)
	if not (fontcobj and ids and ids.body) then
		print "warning: no font available, text disabled"
		return false
	end

	local styles, stroke_styles = {}, {}
	for i, s in ipairs(STYLES) do
		local id = ids[s.key] or ids.body
		styles[i] = { font = id, size = s.size, color = s.color }
		stroke_styles[i] = { font = id, size = s.size, color = STROKE_COLOR }
	end

	M.fontcobj = fontcobj
	M.styles = mattext.styles(fontcobj, styles)
	M.stroke_styles = mattext.styles(fontcobj, stroke_styles)
	-- 引擎对齐码：L/C/R 是水平，T/V/B 是垂直（C 不是垂直居中，V 才是）。
	-- 三种常用组合：CV 卡片/按钮居中，LV 正文左对齐，RV 页码右对齐。
	M.blocks = {
		c = mattext.block(M.styles, "CV"),
		l = mattext.block(M.styles, "LV"),
		r = mattext.block(M.styles, "RV"),
	}
	M.stroke_blocks = {
		c = mattext.block(M.stroke_styles, "CV"),
		l = mattext.block(M.stroke_styles, "LV"),
		r = mattext.block(M.stroke_styles, "RV"),
	}
	M.ready = true
	-- 切换语言会重建 styles；旧 label 是按旧字体烘的，必须丢掉。
	M.cache = {}
	return true
end

-- style 是 STYLES 的 1-based 下标；color 是可选的十六进制覆盖（大写、无 #）；
-- align 是 "c"（默认，按钮/卡面）、"l"（正文左对齐）或 "r"（页码右对齐）。
-- 缓存 key 不含 x/y：label 只由 (style, 宽高, 颜色, 对齐, 文本) 决定，
-- 按钮回弹/卡片悬停时坐标每帧变，不能因此反复烘新 label。
function M.draw(batch, style, str, x, y, w, h, color, align)
	if not M.ready then
		return
	end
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
	local block = M.blocks[align] or M.blocks.c
	local stroke_block = M.stroke_blocks[align] or M.stroke_blocks.c
	local key = table.concat({ style, w, h, color or "", align, str }, "|")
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

function M.clear()
	M.cache = {}
end

return M
