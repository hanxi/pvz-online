-- 成就定义与解锁检查（纯 Lua，可无头测试）。
--
-- 解锁只写 Save.achievements；奖励在成就页手动领取，避免战斗中弹窗打断。
local Save = require "src.save"

local M = {}

local function cleared(s)
	local n = 0
	for _ in pairs(s.cleared or {}) do
		n = n + 1
	end
	return n
end

M.list = {
	{
		id = "first_win",
		name = "初战告捷",
		name_en = "First Blood",
		desc = "赢下第一场战斗",
		desc_en = "Win your first battle",
		reward = 50,
		need = 1,
		get = function(s)
			return s.stats.wins or 0
		end,
	},
	{
		id = "win10",
		name = "草坪常客",
		name_en = "Lawn Regular",
		desc = "累计获胜 10 场",
		desc_en = "Win 10 battles in total",
		reward = 100,
		need = 10,
		get = function(s)
			return s.stats.wins or 0
		end,
	},
	{
		id = "clear20",
		name = "巡游园丁",
		name_en = "Touring Gardener",
		desc = "通关 20 张关卡",
		desc_en = "Clear 20 levels",
		reward = 150,
		need = 20,
		get = cleared,
	},
	{
		id = "iz1",
		name = "反向操作",
		name_en = "Role Reversal",
		desc = "通关 1 张我是僵尸关卡",
		desc_en = "Clear 1 I, Zombie level",
		reward = 80,
		need = 1,
		get = function(s)
			return s.stats.iz_cleared or 0
		end,
	},
	{
		id = "iz10",
		name = "僵尸指挥官",
		name_en = "Zombie Commander",
		desc = "通关 10 张我是僵尸关卡",
		desc_en = "Clear 10 I, Zombie levels",
		reward = 200,
		need = 10,
		get = function(s)
			return s.stats.iz_cleared or 0
		end,
	},
	{
		id = "no_mower",
		name = "一尘不染",
		name_en = "Spotless",
		desc = "不用割草机通关一次",
		desc_en = "Win without using a mower",
		reward = 120,
		need = 1,
		get = function(s)
			return s.stats.no_mower_wins or 0
		end,
	},
	{
		id = "plant100",
		name = "辛勤播种",
		name_en = "Green Thumb",
		desc = "累计种下 100 株植物",
		desc_en = "Plant 100 plants in total",
		reward = 100,
		need = 100,
		get = function(s)
			return s.stats.planted or 0
		end,
	},
	{
		id = "harvest1",
		name = "第一桶金",
		name_en = "First Harvest",
		desc = "在禅境花园收获一次",
		desc_en = "Harvest once in the Zen Garden",
		reward = 60,
		need = 1,
		get = function(s)
			return s.stats.harvests or 0
		end,
	},
}

function M.get(id)
	for _, a in ipairs(M.list) do
		if a.id == id then
			return a
		end
	end
	return nil
end

function M.progress(a, state)
	local have = math.max(0, math.floor(a.get(state or Save.load()) or 0))
	return math.min(have, a.need), a.need
end

-- 检查所有未解锁成就；返回本次新解锁的条目（供 toast/battle 使用）。
function M.refresh()
	local state = Save.load()
	local fresh = {}
	for _, a in ipairs(M.list) do
		local have = a.get(state) or 0
		if have >= a.need and Save.unlock_achievement(a.id) then
			fresh[#fresh + 1] = a
		end
	end
	return fresh
end

return M
