-- 关卡 tips：清洗 Unity 富文本并按段落分页（纯 Lua，便于无头测试）。
--
-- 客户端 tips 里混着 <size=18> / <color=#...> / <u> / <b> / <br>，
-- 直接喂给 text.draw 会把标签也画出来；这里只保留文字与换行。
local M = {}

local function trim(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- 清洗：标签去掉，<br> 转换行，常见实体还原，连续空行压成一个。
function M.clean(raw)
	if type(raw) ~= "string" then
		return ""
	end
	local s = raw:gsub("\r\n", "\n"):gsub("\r", "\n")
	s = s:gsub("<br%s*/?>", "\n")
	s = s:gsub("<[^>]->", "")
	s = s:gsub("&nbsp;", " "):gsub("&amp;", "&")
		:gsub("&lt;", "<"):gsub("&gt;", ">")
	s = s:gsub("\n[ \t]+", "\n"):gsub("[ \t]+\n", "\n")
	s = s:gsub("\n\n\n+", "\n\n")
	return trim(s)
end

-- 句末标点：优先在它们之后断开，避免把一句话劈成两页。
local SENTENCE_END = {
	["。"] = true, ["！"] = true, ["？"] = true, ["；"] = true,
	["."] = true, ["!"] = true, ["?"] = true, [";"] = true,
}

-- 当前字节位置上的 UTF-8 字符长度；续字节（非法起点）按 1 算，避免死循环。
local function char_len(s, pos)
	local b = s:byte(pos)
	if not b or b < 0x80 then return 1 end
	if b >= 0xF0 then return 4 end
	if b >= 0xE0 then return 3 end
	if b >= 0xC0 then return 2 end
	return 1
end

-- 返回不超过 max_bytes、且不切断 UTF-8 字符的切点（字节下标）。
-- 预算按字节算（面板宽度是像素），但切点必须落在完整字符上：
-- 按字节硬切会把中文截成半个字符，文字层直接画出乱码。
local function cut_length(block, max_bytes)
	local limit = math.min(max_bytes, #block)
	-- 下一个字节是续字节说明 limit 落在字符中间，往回退到字符起点。
	while limit > 0 and limit < #block do
		local b = block:byte(limit + 1)
		if b < 0x80 or b >= 0xC0 then break end
		limit = limit - 1
	end
	local best, pos = 0, 1
	while pos <= limit do
		local stop = pos + char_len(block, pos) - 1
		if stop > limit then break end
		if SENTENCE_END[block:sub(pos, stop)] then best = stop end
		pos = stop + 1
	end
	if best > 0 then return best end
	-- 预算比首字符还小：至少给出一个完整字符，避免死循环。
	if limit == 0 then return math.min(#block, char_len(block, 1)) end
	return limit
end

-- 按空行拆段；过长的段落再按字节预算切，保证一页能放进面板。
local function split_paragraphs(text, max_chars)
	local out = {}
	for raw_block in (text .. "\n\n"):gmatch("(.-)\n\n") do
		local block = trim(raw_block)
		if block ~= "" then
			while #block > max_chars do
				local n = cut_length(block, max_chars)
				out[#out + 1] = trim(block:sub(1, n))
				block = trim(block:sub(n + 1))
			end
			if block ~= "" then
				out[#out + 1] = block
			end
		end
	end
	return out
end

-- 分页：段落尽量装进同一页，超出 max_chars 才开新页。
-- auto 为 true 时再按换行拆细，适合没有空行、整段长文的数据。
function M.pages(raw, max_chars, auto)
	max_chars = max_chars or 280
	local text = M.clean(raw)
	if text == "" then
		return {}
	end
	local pages, current = {}, ""
	local function flush()
		current = trim(current)
		if current ~= "" then
			pages[#pages + 1] = current
		end
		current = ""
	end

	local blocks
	if auto then
		blocks = {}
		for raw_line in (text .. "\n"):gmatch("(.-)\n") do
			local line = trim(raw_line)
			if line ~= "" then
				blocks[#blocks + 1] = line
			end
		end
	else
		blocks = split_paragraphs(text, max_chars)
	end

	for _, block in ipairs(blocks) do
		if current == "" then
			current = block
		elseif #current + 2 + #block <= max_chars then
			current = current .. "\n\n" .. block
		else
			flush()
			current = block
		end
		if #current >= max_chars then
			flush()
		end
	end
	flush()
	return pages
end

return M
