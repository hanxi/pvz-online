-- 字体加载：优先用构建期生成的注册表（gen/fonts.lua），失败回退系统字体。
-- 注意：实测 PingFang SC 在 soluna 里会花字，回退统一用 Yuanti SC。
local font = require "soluna.font"
local file = require "soluna.file"
local sysfont = require "soluna.font.system"
local config = require "src.config"

local M = { ids = {} }

local function import(registry, key)
	local entry = registry and registry[key]
	local path = (entry and entry.file) or config.font_files[key]
	if not path then
		return
	end
	local data = file.load(path)
	if not data then
		print("warning: font missing " .. path)
		return
	end
	font.import(data)
	if entry and entry.family then
		local ok, id = pcall(font.name, entry.family)
		if ok and id then
			M.ids[key] = id
		end
	end
end

function M.load()
	local registry
	local ok, reg = pcall(require, "gen.fonts")
	if ok and type(reg) == "table" then
		registry = reg
	end

	for _, key in ipairs { "title", "card", "body", "num" } do
		import(registry, key)
	end

	if not M.ids.body then
		local ok2, data = pcall(sysfont.ttfdata, "Yuanti SC")
		if ok2 and data then
			font.import(data)
			local ok3, id = pcall(font.name, "Yuanti SC")
			if ok3 and id then
				M.ids.body = id
				M.ids.title = M.ids.title or id
				M.ids.card = M.ids.card or id
				M.ids.num = M.ids.num or id
			end
		end
	end

	return { ids = M.ids, cobj = font.cobj() }
end

return M