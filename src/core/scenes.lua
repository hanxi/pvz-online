-- 场景目录：gen/data/scenes.lua 的访问层（纯 Lua，不依赖 soluna）。
-- 19 个已用场景 + NightRoof；几何来自 tools/manifest/scenes.json（逐场景实测）。
local M = {}

local cache = nil
local index = nil

local function load()
	if cache ~= nil then
		return cache or nil
	end
	local ok, data = pcall(require, "gen.data.scenes")
	if not ok or type(data) ~= "table" or type(data.list) ~= "table" then
		cache = false
		return nil
	end
	cache = data
	return cache
end

local function build_index()
	if index then
		return index
	end
	local data = load()
	index = {}
	for key, scene in pairs((data and data.list) or {}) do
		index[key] = scene
		index[string.lower(key)] = scene
	end
	return index
end

function M.all()
	local data = load()
	return data and data.list or nil
end

function M.count()
	local data = load()
	return data and data.count or 0
end

-- 按 sceneKey 取场景；返回 nil, err
function M.get(key)
	if type(key) ~= "string" or key == "" then
		return nil, "场景 key 为空"
	end
	local scene = build_index()[key] or build_index()[string.lower(key)]
	if not scene then
		return nil, "未知场景: " .. tostring(key)
	end
	return scene
end

-- NightRoof 没有独立快照美术，复用已有夜间屋顶；几何和规则仍保留原场景。
function M.art_key(key)
	if type(key) == "string" and key:lower() == "nightroof" then return "Travel_roof_night" end
	return key
end

function M.reset()
	cache = nil
	index = nil
end

return M
