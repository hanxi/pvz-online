-- 禅境花园：6 个花盆的纯逻辑（浇水/施肥/除草/收获），状态存 Save.garden。
--
-- 单独成模块，场景只负责点击与绘制；tests/meta.lua 可以直接驱动这里。
local Save = require "src.save"

local M = {}

M.SLOTS = 6
M.FULL = 100
M.HARVEST_COINS = 50
M.BASIC = { "SunFlower", "PeaShooter", "WallNut", "SnowPea", "Cabbagepult" }

local function blank(index)
	return {
		kind = M.BASIC[(index - 1) % #M.BASIC + 1],
		growth = 0,
		weed = false,
		watered = 0,
	}
end

-- 读档并补齐 6 盆；首次进入只给第一盆一株基础植物，其余空盆等收获后补种。
function M.load()
	local list = Save.garden()
	local out = {}
	for i = 1, M.SLOTS do
		local pot = list and list[i]
		if type(pot) == "table" and pot.kind then
			out[i] = {
				kind = pot.kind,
				growth = tonumber(pot.growth) or 0,
				weed = pot.weed == true,
				watered = tonumber(pot.watered) or 0,
			}
		else
			out[i] = { kind = nil, growth = 0, weed = false, watered = 0 }
		end
	end
	if not out[1].kind then
		out[1] = blank(1)
		-- 首次进入给一盆随机基础植物；一旦落盘就固定下来。
		out[1].kind = M.BASIC[math.random(#M.BASIC)]
	end
	return out
end

function M.save(list)
	Save.save_garden(list)
end

function M.plant(list, index, kind)
	local pot = list[index]
	if not pot or pot.kind then
		return false, "花盆已被占用"
	end
	pot.kind = kind or M.BASIC[(index - 1) % #M.BASIC + 1]
	pot.growth = 0
	pot.weed = false
	pot.watered = 0
	return true
end

-- 浇水：立刻 +1，并把“已浇水秒数”记在 watered 上；tick 每满 10s 再 +1。
function M.water(list, index)
	local pot = list[index]
	if not pot or not pot.kind then
		return false, "空花盆"
	end
	pot.growth = math.min(M.FULL, pot.growth + 1)
	pot.watered = (pot.watered or 0) + 1
	return true
end

function M.tick(list, seconds)
	for _, pot in ipairs(list) do
		if pot.kind and (pot.watered or 0) > 0 then
			local total = (pot.watered or 0) + seconds
			local steps = math.floor(total / 10)
			if steps > 0 then
				pot.growth = math.min(M.FULL, pot.growth + steps)
				pot.watered = total - steps * 10
			else
				pot.watered = total
			end
		end
	end
end

function M.fertilize(list, index)
	local pot = list[index]
	if not pot or not pot.kind then
		return false, "空花盆"
	end
	if not Save.use_item("fertilizer", 1) then
		return false, "没有肥料"
	end
	pot.growth = math.min(M.FULL, pot.growth + 20)
	return true
end

function M.weed(list, index)
	local pot = list[index]
	if not pot or not pot.kind then
		return false, "空花盆"
	end
	if not pot.weed then
		return false, "没有杂草"
	end
	if not Save.use_item("herbicide", 1) then
		return false, "没有除草剂"
	end
	pot.weed = false
	return true
end

function M.grow_weed(list, index)
	local pot = list[index]
	if pot and pot.kind and math.random() < 0.15 then
		pot.weed = true
	end
end

function M.harvest(list, index)
	local pot = list[index]
	if not pot or not pot.kind then
		return false, "空花盆"
	end
	if pot.weed then
		return false, "先除草"
	end
	if pot.growth < M.FULL then
		return false, "还没成熟"
	end
	Save.add_coins(M.HARVEST_COINS)
	Save.add_stat("harvests", 1)
	pot.kind = nil
	pot.growth = 0
	pot.weed = false
	pot.watered = 0
	return true
end

return M
