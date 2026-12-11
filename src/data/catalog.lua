-- 内容访问层：把 gen/data/*.lua 包成稳定接口。
-- 场景层只 require 本模块，不直接 require 生成物；生成物缺字段由 src/data/validate.lua 拦截。
-- 约定：查询失败返回 nil, err，不抛错。
local M = {}

M.cache = {}

local function load(name)
	local cached = M.cache[name]
	if cached ~= nil then
		if cached == false then
			return nil, "缺少 gen/data/" .. name .. ".lua（先跑 make data）"
		end
		return cached
	end
	local ok, data = pcall(require, "gen.data." .. name)
	if not ok or type(data) ~= "table" then
		M.cache[name] = false
		return nil, "缺少 gen/data/" .. name .. ".lua（先跑 make data）"
	end
	M.cache[name] = data
	return data
end

-- 原始生成表（老代码兼容用）；新代码请用下面带语义的接口
function M.raw(name)
	return load(name)
end

local stage_index
local stage_units_index

local function index_stages()
	if stage_index then
		return stage_index
	end
	local data = load "stages"
	if not data then
		return nil
	end
	stage_index = {}
	for _, stage in ipairs(data.list or {}) do
		stage_index[stage.id] = stage
	end
	return stage_index
end

local function stage_order(stage)
	-- order 来自构建期（文件名里的关卡序，小关在前）；老数据没有 order 时退回 id
	return tonumber(stage.order) or tonumber(stage.id) or 0, tonumber(stage.id) or 0
end

function M.stages(kind)
	local data, err = load "stages"
	if not data then
		return nil, err
	end
	if not kind then
		return data.list
	end
	local out = {}
	for _, stage in ipairs(data.list or {}) do
		if stage.kind == kind then
			out[#out + 1] = stage
		end
	end
	table.sort(out, function(a, b)
		local oa, ia = stage_order(a)
		local ob, ib = stage_order(b)
		if oa ~= ob then
			return oa < ob
		end
		return ia < ib
	end)
	return out
end

function M.stage(id)
	local index = index_stages()
	if not index then
		return nil, "缺少 gen/data/stages.lua（先跑 make data）"
	end
	local stage = index[id]
	if not stage then
		return nil, ("未知关卡 id: %s"):format(tostring(id))
	end
	return stage
end

-- 关卡的卡池/预置/出怪/IZ/tips；缺失时返回空表（老数据或尚未生成）
function M.stage_detail(id)
	local data = load "stage_units"
	if not data then
		return nil, "缺少 gen/data/stage_units.lua（先跑 make data）"
	end
	if not stage_units_index then
		stage_units_index = data.list or {}
	end
	return stage_units_index[id] or {}
end

function M.scenes()
	local data, err = load "scenes"
	if not data then
		return nil, err
	end
	return data.list
end

function M.scene(key)
	local list, err = M.scenes()
	if not list then
		return nil, err
	end
	local scene = list[key]
	if not scene then
		return nil, ("未知场景: %s"):format(tostring(key))
	end
	return scene
end

function M.plant(id)
	local data, err = load "units"
	if not data then
		return nil, err
	end
	local unit = data.plants and data.plants[id]
	if not unit then
		return nil, ("未知植物: %s"):format(tostring(id))
	end
	return unit
end

function M.zombie(id)
	local data, err = load "units"
	if not data then
		return nil, err
	end
	local unit = data.zombies and data.zombies[id]
	if not unit then
		return nil, ("未知僵尸: %s"):format(tostring(id))
	end
	return unit
end

function M.unit(kind, id)
	if kind == "plant" then
		return M.plant(id)
	elseif kind == "zombie" then
		return M.zombie(id)
	end
	return nil, "未知实体类型: " .. tostring(kind)
end

function M.counts()
	local stages = load "stages"
	local units = load "units"
	local scenes = load "scenes"
	local plants, zombies = 0, 0
	if units then
		for _ in pairs(units.plants or {}) do
			plants = plants + 1
		end
		for _ in pairs(units.zombies or {}) do
			zombies = zombies + 1
		end
	end
	return {
		stages = stages and stages.count or 0,
		plants = plants,
		zombies = zombies,
		scenes = scenes and scenes.count or 0,
	}
end

-- 测试与热重载用
function M.reset()
	M.cache = {}
	stage_index = nil
	stage_units_index = nil
end

return M
