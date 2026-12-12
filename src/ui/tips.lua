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

-- 按空行拆段；过长的段落再按字符数硬切，保证一页能放进面板。
local function split_paragraphs(text, max_chars)
	local out = {}
	for raw_block in (text .. "\n\n"):gmatch("(.-)\n\n") do
		local block = trim(raw_block)
		if block ~= "" then
			while #block > max_chars do
				local cut = block:sub(1, max_chars)
				local at = cut:match(".*[。！？；.!?;]")
				local n = at and #at or max_chars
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
