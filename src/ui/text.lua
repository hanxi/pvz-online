-- 文本绘制 + label 缓存。
-- styles 固定一组（body/title/num 多个字号），文本用 [sN] 前缀切样式。
local mattext = require "soluna.material.text"

local M = {
	ready = false,
	cache = {},
}

local STYLES = {
	{ key = "body", size = 28 },
	{ key = "body", size = 22 },
	{ key = "title", size = 96 },
	{ key = "num", size = 32 },
	{ key = "body", size = 40 },
	{ key = "num", size = 56 },
}

function M.init(fontcobj, ids)
	if not (fontcobj and ids and ids.body) then
		print "warning: no font available, text disabled"
		return false
	end

	local styles = {}
	for i, s in ipairs(STYLES) do
		local id = ids[s.key] or ids.body
		styles[i] = { font = id, size = s.size, color = 0xffffffff }
	end

	M.fontcobj = fontcobj
	M.styles = mattext.styles(fontcobj, styles)
	M.block = mattext.block(M.styles, "CC")
	M.ready = true
	return true
end

-- style 是 STYLES 的 1-based 下标
function M.draw(batch, style, str, x, y, w, h)
	if not M.ready then
		return
	end
	local key = table.concat({ style, x, y, w, h, str }, "|")
	local label = M.cache[key]
	if not label then
		label = M.block(("[s%d]%s"):format(style - 1, str), w, h)
		M.cache[key] = label
	end
	batch:add(label, x, y)
end

function M.clear()
	M.cache = {}
end

return M