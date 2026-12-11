-- 字体加载：系统字体优先（与 cloudwu/deepfuture 同一套策略），
-- 找不到再用工程内裁剪过的 Noto Sans SC 兜底（Web / 无中文字体的机器）。
--
-- 中英共用一份 CJK 字体：soluna 的 text block 一个字号只绑一个字体，没有逐字回退；
-- 英文界面里仍有“简体中文”这类汉字标签，用纯拉丁字体会出方框。
-- 语言 → 候选字体列表在 src/config.lua 的 font.families（zh/en 同一组）。
--
-- 注意：soluna 的 font.import 是全局注册，已导入的字体不能卸载；这里只切换
-- 「当前语言用哪个好了的 id」，不会重复 import 同一族（font.name 能查到就直接用）。
local font = require "soluna.font"
local file = require "soluna.file"
local config = require "src.config"
local i18n = require "src.ui.i18n"

local ok_sys, sysfont = pcall(require, "soluna.font.system")

local M = {
	ids = {},
	lang = nil,
	family = nil,   -- 当前实际使用的字体族名（设置页展示）
	source = nil,   -- "system" / "bundled" / "default"
	by_lang = {},
}

local DEFAULT_FAMILIES = {
	"Noto Sans SC",
	"SimHei",
	"Microsoft YaHei",
	"PingFang SC",
	"Noto Sans CJK SC",
}

local function registry()
	local ok, reg = pcall(require, "gen.fonts")
	if ok and type(reg) == "table" then
		return reg
	end
	return nil
end

local function name_id(family)
	if type(family) ~= "string" or family == "" then
		return nil
	end
	local ok, id = pcall(font.name, family)
	if ok and id then
		return id
	end
	return nil
end

local function import_file(path)
	if type(path) ~= "string" then
		return false
	end
	local ok, data = pcall(file.load, path)
	if not ok or not data then
		return false
	end
	pcall(font.import, data)
	return true
end

local function families_of(lang)
	return config.font.families[lang] or {}
end

-- 1) 已经导入过的字体（比如启动时导过、切换语言回来）
local function find_imported(lang)
	for _, family in ipairs(families_of(lang)) do
		local id = name_id(family)
		if id then
			return id, family
		end
	end
	-- 内置兜底字体已导入时，gen/fonts.lua 登记的 family 能查到它
	local reg = registry()
	local keys = { "body" }
	for _, key in ipairs(keys) do
		local entry = reg and reg[key]
		if entry and entry.family then
			local id = name_id(entry.family)
			if id then
				return id, entry.family
			end
		end
	end
	return nil
end

-- 2) 读系统字体并导入
local function import_system(lang)
	if not (ok_sys and sysfont and sysfont.ttfdata) then
		return nil
	end
	for _, family in ipairs(families_of(lang)) do
		local ok, data = pcall(sysfont.ttfdata, family)
		if ok and data then
			pcall(font.import, data)
			local id = name_id(family)
			if id then
				return id, family
			end
		end
	end
	return nil
end

-- 3) 工程内兜底：该语言的 fallback 文件 + gen/fonts.lua 里同语言的登记文件
local function import_bundled(lang)
	local reg = registry()
	local keys = { "body" }
	local paths, families, seen_path = {}, {}, {}
	local function add_path(path)
		if path and not seen_path[path] then
			seen_path[path] = true
			paths[#paths + 1] = path
		end
	end
	local fallback = config.font.fallback[lang]
	if fallback then
		add_path(fallback)
	end
	for _, key in ipairs(keys) do
		local entry = reg and reg[key]
		if entry and entry.file then
			add_path(entry.file)
		end
		if entry and entry.family then
			families[#families + 1] = entry.family
		end
	end
	for _, family in ipairs(families_of(lang)) do
		families[#families + 1] = family
	end
	for _, family in ipairs(DEFAULT_FAMILIES) do
		families[#families + 1] = family
	end

	for _, path in ipairs(paths) do
		import_file(path)
	end
	for _, family in ipairs(families) do
		local id = name_id(family)
		if id then
			return id, family
		end
	end
	return nil
end

-- 4) 跨语言兜底 + 引擎默认字体
local function pick(lang)
	local id, family = find_imported(lang)
	if id then
		return id, family, "system"
	end
	id, family = import_system(lang)
	if id then
		return id, family, "system"
	end
	id, family = import_bundled(lang)
	if id then
		return id, family, "bundled"
	end
	local other = (lang == "zh") and "en" or "zh"
	id, family = find_imported(other)
	if id then
		return id, family, "system"
	end
	id, family = import_bundled(other)
	if id then
		return id, family, "bundled"
	end
	local ok, fallback_id = pcall(font.name, "")
	if ok and fallback_id then
		return fallback_id, "default", "default"
	end
	return nil
end

-- 加载/切换语言字体，返回 text.init 需要的东西。
function M.load(lang)
	lang = lang or i18n.lang()
	local cached = M.by_lang[lang]
	if not cached then
		local id, family, source = pick(lang)
		cached = { id = id, family = family, source = source }
		M.by_lang[lang] = cached
		if id then
			print(("[FONT] lang=%s family=%s source=%s"):format(lang, tostring(family), tostring(source)))
		else
			print(("[FONT] lang=%s 找不到可用字体，文本将禁用"):format(lang))
		end
	end

	M.lang = lang
	M.family = cached.family
	M.source = cached.source
	if cached.id then
		M.ids = {
			body = cached.id,
			title = cached.id,
			num = cached.id,
			card = cached.id,
		}
	else
		M.ids = {}
	end
	return {
		ids = M.ids,
		cobj = font.cobj(),
		lang = lang,
		family = M.family,
		source = M.source,
	}
end

-- 兼容旧调用点（Web 流式下 cards 包就绪时调用）；现在只保证当前语言字体已载入。
function M.ensure(key)
	local loaded = M.load(i18n.lang())
	return loaded.ids[key] or loaded.ids.body
end

function M.current()
	return {
		lang = M.lang,
		family = M.family,
		source = M.source,
	}
end

-- 测试用
function M.reset()
	M.ids = {}
	M.lang = nil
	M.family = nil
	M.source = nil
	M.by_lang = {}
end

return M
