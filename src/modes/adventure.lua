-- 玩家进度只记录已完成的关数，奖励由顺序关卡定义推导。
local Board = require "src.core.board"
local Day = require "src.modes.day"
local Rules = require "src.battle.rules"

local M = {}

local function second_lawn()
	return {
		sun = 500,
		seed = 20261210,
		waves = {
			{ at = 14, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 32, list = { "NormalZombie", "ConeZombie" }, rows = { 2, 4 } },
			{ at = 51, list = { "ConeZombie", "NormalZombie", "NormalZombie" }, rows = { 3, 1, 5 } },
			{ at = 72, list = { "NormalZombie", "ConeZombie", "NormalZombie" }, rows = { 4, 4, 2 } },
			{ at = 96, list = { "FlagZombie", "NormalZombie", "ConeZombie", "ConeZombie" }, final = true },
		},
	}
end

local stages = {
	{ level = Day.level_1_1, reward = "CherryBomb", wave_start_plant = "SunFlower" },
	{ level = second_lawn, reward = "WallNut" },
}

function M.resume(cleared)
	return math.min(cleared + 1, #stages)
end

function M.next_stage(stage)
	return stages[stage + 1] and stage + 1 or nil
end

function M.reward(stage)
	return stages[stage] and stages[stage].reward or nil
end

function M.wave_start_plant(stage)
	return stages[stage] and stages[stage].wave_start_plant or nil
end

function M.cards(cleared)
	local kinds = { "PeaShooter", "SunFlower" }
	for i = 1, math.min(cleared, #stages) do
		kinds[#kinds + 1] = stages[i].reward
	end
	local cards = {}
	for _, kind in ipairs(kinds) do
		local def = Rules.plants[kind]
		if def then
			cards[#cards + 1] = { kind = kind, cost = def.cost }
			cards[#cards + 1] = { kind = kind, cost = def.cost * 2, secondary = true }
		end
	end
	return cards
end

function M.plan(stage, cleared, picks)
	if not stages[stage] or stage > cleared + 1 or type(picks) ~= "table" or #picks == 0 then
		return nil
	end
	local available = M.cards(cleared)
	local slots, deck, seen, mains = {}, {}, {}, {}
	for _, index in ipairs(picks) do
		local card = available[index]
		if not card or seen[index] then
			return nil
		end
		seen[index] = true
		slots[#slots + 1] = card
		if not card.secondary then
			deck[#deck + 1] = card.kind
			mains[card.kind] = true
		end
	end
	for _, card in ipairs(slots) do
		if not mains[card.kind] then
			return nil
		end
	end
	local wave_start_plant = M.wave_start_plant(stage)
	if wave_start_plant and not mains[wave_start_plant] then
		return nil
	end
	local level = stages[stage].level()
	level.board = Board.of("Day")
	level.sceneKey = "Day"
	level.deck = deck
	level.card_slots = slots
	level.wave_start_plant = wave_start_plant
	return level
end

function M.assets(level)
	local zombies, seen = {}, {}
	for _, wave in ipairs(level.waves) do
		for _, kind in ipairs(wave.list) do
			if not seen[kind] then
				seen[kind] = true
				zombies[#zombies + 1] = kind
			end
		end
	end
	return { kind = "adventure", sceneKey = level.sceneKey, usePlant = level.deck, zombiesToAppear = zombies }
end

return M
