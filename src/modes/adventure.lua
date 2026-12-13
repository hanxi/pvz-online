-- 玩家进度只记录已完成的关数，奖励由顺序关卡定义推导。
local Board = require "src.core.board"
local Day = require "src.modes.day"
local Rules = require "src.battle.rules"

local M = { max_cards = 10 }
local GLOVE_UNLOCK_STAGE = 3
local PRESENT_PLANTS = { "PeaShooter", "SunFlower", "WallNut", "PotatoMine", "CherryBomb", "Chomper" }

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

local function third_lawn()
	return {
		sun = 500,
		seed = 20261211,
		waves = {
			{ at = 16, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 34, list = { "ConeZombie", "NormalZombie" }, rows = { 2, 4 } },
			{ at = 52, list = { "BucketZombie", "NormalZombie" }, rows = { 3, 5 } },
			{ at = 76, list = { "FlagZombie", "ConeZombie", "NormalZombie", "NormalZombie" },
				rows = { 1, 2, 4, 5 }, big = true },
			{ at = 100, list = { "ConeZombie", "BucketZombie", "NormalZombie" }, rows = { 1, 4, 5 } },
			{ at = 127, list = { "FlagZombie", "BucketZombie", "ConeZombie", "ConeZombie", "NormalZombie" },
				rows = { 5, 2, 1, 3, 4 }, big = true, final = true },
		},
	}
end

local function fourth_lawn()
	return {
		sun = 500,
		seed = 20261212,
		pre = { { id = "WallNut", col = 7, row = 2 } },
		wave_start_move = true,
		waves = {
			{ at = 12, list = { "NormalZombie" }, rows = { 2 } },
			{ at = 31, list = { "PolevaulterZombie", "NormalZombie" }, rows = { 2, 4 } },
			{ at = 50, list = { "ConeZombie", "NormalZombie", "PolevaulterZombie" }, rows = { 3, 1, 5 } },
			{ at = 73, list = { "FlagZombie", "PolevaulterZombie", "ConeZombie", "NormalZombie" },
				rows = { 3, 4, 2, 5 }, big = true },
			{ at = 96, list = { "PolevaulterZombie", "ConeZombie", "NormalZombie" }, rows = { 1, 5, 3 } },
			{ at = 123, list = { "FlagZombie", "ConeZombie", "PolevaulterZombie", "PolevaulterZombie", "ConeZombie" },
				rows = { 2, 1, 3, 4, 5 }, big = true, final = true },
		},
	}
end

local function fifth_lawn()
	return {
		sun = 500,
		seed = 20261213,
		waves = {
			{ at = 17, list = { "NormalZombie" }, rows = { 4 } },
			{ at = 34, list = { "ConeZombie", "NormalZombie" }, rows = { 2, 3 } },
			{ at = 54, list = { "PeaShooterZombie", "NormalZombie", "ConeZombie" }, rows = { 4, 1, 5 } },
			{ at = 78, list = { "FlagZombie", "BucketZombie", "ConeZombie", "PeaShooterZombie" },
				rows = { 1, 2, 3, 5 }, big = true },
			{ at = 101, list = { "NormalZombie", "PeaShooterZombie", "BucketZombie" }, rows = { 5, 2, 4 } },
			{ at = 130, list = { "FlagZombie", "PeaShooterZombie", "ConeZombie", "BucketZombie", "PeaShooterZombie" },
				rows = { 3, 1, 2, 4, 5 }, big = true, final = true },
		},
	}
end

local function sixth_lawn()
	return {
		sun = 500,
		seed = 20261214,
		waves = {
			{ at = 19, list = { "NormalZombie" }, rows = { 2 } },
			{ at = 37, list = { "ConeZombie", "NormalZombie" }, rows = { 5, 1 } },
			{ at = 58, list = { "BucketZombie", "NormalZombie" }, rows = { 3, 4 } },
			{ at = 81, list = { "FlagZombie", "ConeZombie", "ConeZombie", "NormalZombie" },
				rows = { 2, 3, 5, 1 }, big = true },
			{ at = 102, list = { "DollDiamond", "NormalZombie" }, rows = { 2, 4 } },
			{ at = 137, list = { "FlagZombie", "BucketZombie", "ConeZombie", "BucketZombie", "NormalZombie" },
				rows = { 5, 1, 3, 4, 2 }, big = true, final = true },
		},
	}
end

local function seventh_lawn()
	return {
		sun = 500,
		seed = 20261215,
		waves = {
			{ at = 15, list = { "NormalZombie" }, rows = { 5 } },
			{ at = 35, list = { "ConeZombie", "NormalZombie" }, rows = { 4, 2 } },
			{ at = 60, list = { "FlagZombie", "ConeZombie", "BucketZombie" }, rows = { 5, 1, 3 }, big = true },
			{ at = 83, list = { "CherryPaperZombie", "NormalZombie" }, rows = { 2, 4 } },
			{ at = 108, list = { "FlagZombie", "BucketZombie", "DollDiamond" }, rows = { 3, 5, 1 }, big = true },
			{ at = 132, list = { "ConeZombie", "CherryPaperZombie", "NormalZombie" }, rows = { 3, 4, 2 } },
			{ at = 164, list = { "FlagZombie", "BucketZombie", "ConeZombie", "CherryPaperZombie", "ConeZombie" },
				rows = { 1, 2, 5, 3, 4 }, big = true, final = true },
		},
	}
end

local function eighth_lawn()
	return {
		sun = 500,
		seed = 20261216,
		waves = {
			{ at = 18, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 40, list = { "NormalZombie", "BucketZombie" }, rows = { 5, 2 } },
			{ at = 64, list = { "FlagZombie", "DoorZombie", "NormalZombie" }, rows = { 4, 1, 3 }, big = true },
			{ at = 85, list = { "IronPeaZombie", "DoorZombie" }, rows = { 5, 2 } },
			{ at = 110, list = { "FlagZombie", "BucketNutZombie", "BucketZombie" }, rows = { 1, 3, 4 }, big = true },
			{ at = 134, list = { "IronPeaZombie", "NormalZombie", "BucketNutZombie" }, rows = { 2, 3, 5 } },
			{ at = 166, list = { "FlagZombie", "DoorZombie", "IronPeaZombie", "BucketNutZombie", "BucketZombie" },
				rows = { 5, 2, 1, 4, 3 }, big = true, final = true },
		},
	}
end

local stages = {
	{ level = Day.level_1_1, reward = "CherryBomb", wave_start_plant = "SunFlower" },
	{ level = second_lawn, reward = "WallNut" },
	{ level = third_lawn, reward = "glove" },
	{ level = fourth_lawn, reward = "PotatoMine" },
	{ level = fifth_lawn, reward = "Chomper" },
	{ level = sixth_lawn, reward = "Present" },
	{ level = seventh_lawn, wave_start_present = true },
	{ level = eighth_lawn, reward = "TallNut" },
}

function M.can_enter(stage, cleared)
	return stages[stage] ~= nil and stage <= cleared + 1
end

function M.resume(cleared)
	return math.min(cleared + 1, #stages)
end

function M.next_stage(stage)
	return stages[stage + 1] and stage + 1 or nil
end

function M.reward(stage)
	return stages[stage] and stages[stage].reward or nil
end

function M.required_plant(stage)
	local spec = stages[stage]
	return spec and (spec.wave_start_plant or spec.wave_start_present and "Present") or nil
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
	if not M.can_enter(stage, cleared) or type(picks) ~= "table"
		or #picks == 0 or #picks > M.max_cards then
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
	local required = M.required_plant(stage)
	if required and not mains[required] then
		return nil
	end
	local spec = stages[stage]
	local level = spec.level()
	level.board = Board.of("Day")
	level.sceneKey = "Day"
	level.deck = deck
	level.card_slots = slots
	level.wave_start_plant = spec.wave_start_plant
	level.wave_start_present = spec.wave_start_present
	level.present_plants = mains.Present and PRESENT_PLANTS or nil
	level.glove_enabled = cleared >= GLOVE_UNLOCK_STAGE
	level.glove_cd = 10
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
	return {
		kind = "adventure",
		sceneKey = level.sceneKey,
		usePlant = level.deck,
		prePlant = level.pre,
		presentPlants = level.present_plants,
		zombiesToAppear = zombies,
	}
end

return M
