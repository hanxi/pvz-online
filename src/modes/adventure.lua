-- 玩家进度只记录已完成的关数，奖励由顺序关卡定义推导。
local Board = require "src.core.board"
local Day = require "src.modes.day"
local Rules = require "src.battle.rules"
local Catalog = require "src.data.catalog"

local M = { max_cards = 10 }
local GLOVE_UNLOCK_STAGE = 3
local FERTILIZER_UNLOCK_STAGE = 12
local PRESENT_PLANTS = { "PeaShooter", "SunFlower", "WallNut", "PotatoMine", "CherryBomb", "Chomper" }

local function first_lawn()
	local level = Day.level_1_1()
	-- 冒险首关的敌人预览只有普通僵尸和旗帜僵尸，路障从下一关引入。
	for _, wave in ipairs(level.waves) do
		for index, kind in ipairs(wave.list) do
			if kind == "ConeZombie" then
				wave.list[index] = "NormalZombie"
			end
		end
	end
	level.waves[#level.waves].big = true
	return level
end

local function second_lawn()
	return {
		sun = 500,
		seed = 20261210,
		waves = {
			{ at = 14, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 32, list = { "NormalZombie", "ConeZombie" }, rows = { 2, 4 } },
			{ at = 51, list = { "ConeZombie", "NormalZombie", "NormalZombie" }, rows = { 3, 1, 5 } },
			{ at = 72, list = { "NormalZombie", "ConeZombie", "NormalZombie" }, rows = { 4, 4, 2 } },
			{ at = 96, list = { "FlagZombie", "NormalZombie", "ConeZombie", "ConeZombie" }, big = true, final = true },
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

local function ninth_lawn()
	return {
		sun = 500,
		seed = 20261217,
		pre = { { id = "WallNut", col = 5, row = 3 } },
		waves = {
			{ at = 16, list = { "NormalZombie" }, rows = { 2 } },
			{ at = 36, list = { "ConeZombie", "PolevaulterZombie" }, rows = { 1, 3 } },
			{ at = 60, list = { "FlagZombie", "BucketZombie", "CherryNutZombie" },
				rows = { 5, 4, 2 }, big = true },
			{ at = 83, list = { "CherryPaperZombie", "ConeZombie" }, rows = { 4, 5 } },
			{ at = 109, list = { "FlagZombie", "DollDiamond", "NormalZombie" },
				rows = { 2, 3, 1 }, big = true },
			{ at = 136, list = { "BucketNutZombie", "PolevaulterZombie", "ConeZombie" }, rows = { 5, 2, 3 } },
			{ at = 171, list = { "FlagZombie", "CherryNutZombie", "ConeZombie", "BucketZombie", "PolevaulterZombie" },
				rows = { 4, 1, 2, 3, 5 }, big = true, final = true },
		},
	}
end

local function tenth_lawn()
	return {
		sun = 150,
		seed = 20261218,
		features = {
			{ kind = "grave", col = 8, row = 1 },
			{ kind = "grave", col = 7, row = 3 },
			{ kind = "grave", col = 9, row = 5 },
		},
		waves = {
			{ at = 13, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 32, list = { "NormalZombie", "NormalZombie" }, rows = { 2, 4 } },
			{ at = 55, list = { "ConeZombie", "NormalZombie" }, rows = { 1, 5 } },
			{ at = 79, list = { "ConeZombie", "NormalZombie", "NormalZombie" }, rows = { 2, 3, 4 } },
			{ at = 113, list = { "FlagZombie", "NormalZombie", "ConeZombie" },
				rows = { 5, 2, 4 }, grave_pool = { "NormalZombie", "ConeZombie" }, big = true, final = true },
		},
	}
end

local function eleventh_lawn()
	return {
		sun = 150,
		seed = 20261219,
		features = {
			{ kind = "grave", col = 9, row = 1 },
			{ kind = "grave", col = 8, row = 4 },
		},
		waves = {
			{ at = 16, list = { "NormalZombie" }, rows = { 2 } },
			{ at = 37, list = { "NormalZombie", "ConeZombie" }, rows = { 4, 2 } },
			{ at = 63, list = { "DoorZombie", "NormalZombie" }, rows = { 4, 5 } },
			{ at = 89, list = { "ConeZombie", "DoorZombie" }, rows = { 1, 2 } },
			{ at = 123, list = { "FlagZombie", "DoorZombie", "ConeZombie", "NormalZombie" },
				rows = { 3, 4, 5, 2 }, grave_pool = { "NormalZombie" }, big = true, final = true },
		},
	}
end

local function twelfth_lawn()
	return {
		sun = 150,
		seed = 20261220,
		features = {
			{ kind = "grave", col = 6, row = 2 },
			{ kind = "grave", col = 7, row = 3 },
			{ kind = "grave", col = 8, row = 5 },
		},
		waves = {
			{ at = 18, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 40, list = { "NormalZombie", "ConeZombie" }, rows = { 1, 5 } },
			{ at = 68, list = { "PaperZombie", "NormalZombie" }, rows = { 2, 4 } },
			{ at = 96, list = { "FootballZombie", "ConeZombie" }, rows = { 3, 5 } },
			{ at = 133, list = { "FlagZombie", "PaperZombie", "ConeZombie", "NormalZombie" },
				rows = { 4, 2, 5, 3 }, grave_pool = { "NormalZombie", "ConeZombie" }, big = true, final = true },
		},
	}
end

local function thirteenth_lawn()
	return {
		sun = 150,
		seed = 20261221,
		fertilizer_start = 1,
		pre = { { id = "WallNut", col = 5, row = 3 } },
		features = {
			{ kind = "grave", col = 8, row = 2 },
			{ kind = "grave", col = 9, row = 4 },
		},
		waves = {
			{ at = 19, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 40, list = { "NormalZombie", "ConeZombie" }, rows = { 1, 5 } },
			{ at = 64, list = { "PolevaulterZombie", "PaperZombie" }, rows = { 3, 2 } },
			{ at = 92, list = { "FlagZombie", "ConeZombie", "NormalZombie" }, rows = { 4, 3, 5 }, big = true },
			{ at = 118, list = { "FootballZombie", "ConeZombie" }, rows = { 3, 1 } },
			{ at = 147, list = { "PaperZombie", "PolevaulterZombie", "NormalZombie" }, rows = { 5, 2, 4 } },
			{ at = 183, list = { "FlagZombie", "FootballZombie", "PaperZombie", "ConeZombie", "NormalZombie" },
				rows = { 4, 3, 5, 1, 2 }, grave_pool = { "NormalZombie", "ConeZombie" }, big = true, final = true },
		},
	}
end

local function fourteenth_lawn()
	return {
		sun = 150,
		seed = 20261222,
		features = {
			{ kind = "grave", col = 9, row = 2 },
			{ kind = "grave", col = 7, row = 4 },
			{ kind = "grave", col = 8, row = 5 },
		},
		waves = {
			{ at = 18, list = { "NormalZombie" }, rows = { 5 } },
			{ at = 40, list = { "NormalZombie", "ConeZombie" }, rows = { 1, 3 } },
			{ at = 64, list = { "BucketZombie", "PolevaulterZombie" }, rows = { 5, 2 } },
			{ at = 94, list = { "FlagZombie", "PaperZombie", "NormalZombie" }, rows = { 3, 4, 1 }, big = true },
			{ at = 120, list = { "FootballZombie", "ConeZombie" }, rows = { 2, 4 } },
			{ at = 148, list = { "PolevaulterZombie", "PaperZombie", "ConeZombie" }, rows = { 3, 1, 5 } },
			{ at = 184, list = { "FlagZombie", "BucketZombie", "PolevaulterZombie", "FootballZombie", "NormalZombie" },
				rows = { 5, 4, 2, 3, 1 }, grave_pool = { "NormalZombie", "ConeZombie" }, big = true, final = true },
		},
	}
end

local function fifteenth_lawn()
	return {
		sun = 150,
		seed = 20261223,
		pre = {
			{ id = "SnowPeaShooter", col = 1, row = 2 },
			{ id = "SnowPeaShooter", col = 4, row = 2 },
		},
		features = {
			{ kind = "grave", col = 8, row = 1 },
			{ kind = "grave", col = 9, row = 3 },
			{ kind = "grave", col = 7, row = 5 },
		},
		waves = {
			{ at = 16, list = { "ConeZombie" }, rows = { 2 } },
			{ at = 39, list = { "NormalZombie", "ConeZombie" }, rows = { 4, 1 } },
			{ at = 65, list = { "PaperZombie", "BucketZombie" }, rows = { 3, 5 } },
			{ at = 96, list = { "FlagZombie", "DancerPolZombie", "NormalZombie" }, rows = { 4, 2, 1 }, big = true },
			{ at = 123, list = { "FootballZombie", "PaperZombie" }, rows = { 5, 3 } },
			{ at = 151, list = { "DancerPolZombie", "ConeZombie", "NormalZombie" }, rows = { 4, 2, 1 } },
			{ at = 188, list = { "FlagZombie", "DancerPolZombie", "FootballZombie", "BucketZombie", "PaperZombie" },
				rows = { 1, 2, 3, 5, 4 }, grave_pool = { "NormalZombie", "ConeZombie" }, big = true, final = true },
		},
	}
end

local function sixteenth_lawn()
	return {
		sun = 150,
		seed = 20261224,
		features = {
			{ kind = "grave", col = 8, row = 2 },
			{ kind = "grave", col = 9, row = 4 },
		},
		waves = {
			{ at = 18, list = { "NormalZombie" }, rows = { 4 } },
			{ at = 40, list = { "NormalZombie", "ConeZombie" }, rows = { 2, 1 } },
			{ at = 64, list = { "BucketZombie", "PaperZombie" }, rows = { 3, 5 } },
			{ at = 89, list = { "FlagZombie", "PaperZombie", "ConeZombie" }, rows = { 1, 3, 4 }, big = true },
			{ at = 113, list = { "FootballZombie", "NormalZombie" }, rows = { 2, 5 } },
			{ at = 143, list = { "FlagZombie", "DancerPolZombie", "PaperZombie" }, rows = { 3, 5, 1 }, big = true },
			{ at = 174, list = { "BucketZombie", "NormalZombie", "ConeZombie" }, rows = { 4, 3, 2 } },
			{ at = 208, list = { "FlagZombie", "ConeZombie", "JacksonZombie", "NormalZombie" },
				rows = { 5, 4, 1, 3 }, grave_pool = { "NormalZombie", "ConeZombie" }, big = true, final = true },
		},
	}
end

local function seventeenth_lawn()
	return {
		sun = 150,
		seed = 20261225,
		features = {
			{ kind = "grave", col = 8, row = 1 },
			{ kind = "grave", col = 7, row = 3 },
			{ kind = "grave", col = 9, row = 5 },
		},
		waves = {
			{ at = 17, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 42, list = { "ConeZombie", "NormalZombie" }, rows = { 5, 2 } },
			{ at = 67, list = { "PaperZombie", "BucketZombie" }, rows = { 1, 4 } },
			{ at = 95, list = { "FlagZombie", "DancerPolZombie", "ConeZombie" }, rows = { 2, 5, 3 }, big = true },
			{ at = 121, list = { "TallNutFootballZombie", "NormalZombie" }, rows = { 4, 1 } },
			{ at = 151, list = { "FlagZombie", "JacksonZombie", "PaperZombie" }, rows = { 5, 2, 3 }, big = true },
			{ at = 181, list = { "BucketZombie", "DancerPolZombie", "NormalZombie" }, rows = { 3, 1, 5 } },
			{ at = 215, list = { "FlagZombie", "TallNutFootballZombie", "PaperZombie", "ConeZombie" },
				rows = { 3, 5, 2, 4 }, grave_pool = { "NormalZombie", "ConeZombie" }, big = true, final = true },
		},
	}
end

local function eighteenth_lawn()
	return {
		sun = 150,
		seed = 20261226,
		pre = { { id = "FumeShroom", col = 5, row = 3 } },
		features = {
			{ kind = "grave", col = 9, row = 1 },
			{ kind = "grave", col = 7, row = 4 },
			{ kind = "grave", col = 8, row = 5 },
		},
		waves = {
			{ at = 16, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 41, list = { "ConeZombie", "NormalZombie" }, rows = { 2, 5 } },
			{ at = 65, list = { "DoorZombie", "PaperZombie" }, rows = { 4, 1 } },
			{ at = 92, list = { "FlagZombie", "BucketZombie", "TallIceNutZombie" }, rows = { 5, 2, 3 }, big = true },
			{ at = 120, list = { "DollDiamond", "NormalZombie" }, rows = { 4, 1 } },
			{ at = 147, list = { "FlagZombie", "FootballZombie", "DoorZombie" }, rows = { 3, 5, 2 }, big = true },
			{ at = 176, list = { "TallNutFootballZombie", "ConeZombie", "PaperZombie" }, rows = { 4, 1, 5 } },
			{ at = 213, list = { "FlagZombie", "TallIceNutZombie", "DollDiamond", "BucketZombie", "NormalZombie" },
				rows = { 1, 3, 5, 2, 4 }, grave_pool = { "NormalZombie", "ConeZombie" }, big = true, final = true },
		},
	}
end

local function nineteenth_lawn()
	return {
		sun = 300,
		seed = 20261227,
		waves = {
			{ at = 16, list = { "NormalZombie" }, rows = { 2 } },
			{ at = 34, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 54, list = { "ConeZombie", "NormalZombie" }, rows = { 4, 5 } },
			{ at = 75, list = { "ConeZombie", "NormalZombie" }, rows = { 1, 6 } },
			{ at = 104, list = { "FlagZombie", "ConeZombie", "NormalZombie", "ConeZombie" },
				rows = { 5, 3, 4, 2 }, big = true, final = true },
		},
	}
end

local function twentieth_lawn()
	return {
		sun = 300,
		seed = 20261228,
		waves = {
			{ at = 17, list = { "NormalZombie" }, rows = { 4 } },
			{ at = 37, list = { "NormalZombie", "NormalZombie" }, rows = { 1, 6 } },
			{ at = 59, list = { "ConeZombie", "NormalZombie" }, rows = { 3, 2 } },
			{ at = 83, list = { "FootballZombie", "ConeZombie" }, rows = { 2, 4 } },
			{ at = 114, list = { "FlagZombie", "FootballZombie", "ConeZombie", "NormalZombie" },
				rows = { 6, 5, 3, 1 }, big = true, final = true },
		},
	}
end

local function twenty_first_lawn()
	return {
		sun = 300,
		seed = 20261229,
		waves = {
			{ at = 19, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 41, list = { "NormalZombie", "ConeZombie" }, rows = { 1, 4 } },
			{ at = 67, list = { "SnorkleZombie", "BucketZombie" }, rows = { 4, 2 } },
			{ at = 95, list = { "FlagZombie", "ConeZombie", "NormalZombie" }, rows = { 5, 3, 6 }, big = true },
			{ at = 120, list = { "SnorkleZombie", "NormalZombie" }, rows = { 3, 1 } },
			{ at = 145, list = { "BucketZombie", "ConeZombie" }, rows = { 4, 2 } },
			{ at = 179, list = { "FlagZombie", "SnorkleZombie", "BucketZombie", "NormalZombie", "ConeZombie" },
				rows = { 6, 4, 3, 5, 2 }, big = true, final = true },
		},
	}
end

local function twenty_second_lawn()
	return {
		sun = 300,
		seed = 20261230,
		waves = {
			{ at = 18, list = { "NormalZombie", "NormalZombie" }, rows = { 2, 4 } },
			{ at = 40, list = { "SubmarineZombie", "ConeZombie" }, rows = { 3, 6 } },
			{ at = 64, list = { "PolevaulterZombie", "PaperZombie" }, rows = { 1, 5 } },
			{ at = 90, list = { "FlagZombie", "SubmarineZombie", "ConeZombie", "NormalZombie" },
				rows = { 2, 4, 3, 6 }, big = true },
			{ at = 123, list = { "PaperZombie", "PolevaulterZombie", "ConeZombie" }, rows = { 5, 6, 3 } },
			{ at = 161, list = { "FlagZombie", "SubmarineZombie", "PolevaulterZombie", "PaperZombie", "ConeZombie" },
				rows = { 1, 3, 5, 2, 4 }, big = true, final = true },
		},
	}
end

local function twenty_third_lawn()
	return {
		sun = 300,
		seed = 20261231,
		waves = {
			{ at = 18, list = { "NormalZombie", "ConeZombie" }, rows = { 6, 3 } },
			{ at = 42, list = { "PaperZombie", "BucketZombie" }, rows = { 1, 4 } },
			{ at = 66, list = { "DriverZombie" }, rows = { 5 } },
			{ at = 88, list = { "FlagZombie", "SubmarineZombie", "ConeZombie" }, rows = { 6, 3, 2 }, big = true },
			{ at = 116, list = { "DriverZombie", "NormalZombie", "BucketZombie" }, rows = { 2, 4, 5 } },
			{ at = 145, list = { "FlagZombie", "PaperZombie", "SubmarineZombie", "ConeZombie" },
				rows = { 1, 5, 4, 3 }, big = true },
			{ at = 194, list = { "FlagZombie", "DriverZombie", "BucketZombie", "ConeZombie", "SubmarineZombie" },
				rows = { 6, 1, 2, 4, 3 }, big = true, final = true },
		},
	}
end

local function twenty_fourth_lawn()
	return {
		sun = 300,
		seed = 20270101,
		waves = {
			{ at = 16, list = { "NormalZombie", "ConeZombie" }, rows = { 1, 4 } },
			{ at = 39, list = { "SuperDriver", "DoorZombie" }, rows = { 2, 5 } },
			{ at = 65, list = { "FlagZombie", "SubmarineZombie", "BucketZombie" }, rows = { 6, 4, 3 }, big = true },
			{ at = 93, list = { "SuperDriver", "DoorZombie", "ConeZombie" }, rows = { 6, 1, 4 } },
			{ at = 127, list = { "FlagZombie", "SubmarineZombie", "SuperDriver", "BucketZombie" },
				rows = { 5, 3, 2, 6 }, big = true },
			{ at = 155, list = { "DoorZombie", "ConeZombie", "BucketZombie" }, rows = { 2, 4, 1 } },
			{ at = 192, list = { "FlagZombie", "SuperDriver", "DoorZombie", "SubmarineZombie", "BucketZombie" },
				rows = { 6, 6, 1, 4, 3 }, big = true, final = true },
		},
	}
end

local function twenty_fifth_lawn()
	return {
		sun = 300,
		seed = 20270102,
		waves = {
			{ at = 17, list = { "ConeZombie" }, rows = { 2 } },
			{ at = 39, list = { "NormalZombie", "NormalZombie" }, rows = { 3, 6 } },
			{ at = 62, list = { "FlagZombie", "DoorZombie", "ConeZombie" }, rows = { 1, 2, 4 }, big = true },
			{ at = 86, list = { "SubmarineZombie", "DrownZombie" }, rows = { 3, 5 } },
			{ at = 111, list = { "FlagZombie", "BucketZombie", "NormalZombie" }, rows = { 5, 4, 1 }, big = true },
			{ at = 135, list = { "SuperDriver", "ConeZombie" }, rows = { 6, 4 } },
			{ at = 158, list = { "FlagZombie", "DoorZombie", "BucketZombie" }, rows = { 6, 2, 1 }, big = true },
			{ at = 187, list = { "SubmarineZombie", "DrownZombie" }, rows = { 4, 5 } },
			{ at = 220, list = { "FlagZombie", "SubmarineZombie", "BucketZombie", "NormalZombie", "DoorZombie" },
				rows = { 1, 3, 6, 4, 2 }, big = true, final = true },
		},
	}
end

local function twenty_sixth_lawn()
	return {
		sun = 300,
		seed = 20270103,
		waves = {
			{ at = 19, list = { "NormalZombie", "ConeZombie" }, rows = { 2, 3 } },
			{ at = 42, list = { "DriverZombie", "ConeZombie" }, rows = { 5, 1 } },
			{ at = 69, list = { "FlagZombie", "NormalZombie", "BucketZombie" }, rows = { 2, 4, 6 }, big = true },
			{ at = 95, list = { "SuperDriver", "NormalZombie" }, rows = { 5, 3 } },
			{ at = 121, list = { "FlagZombie", "SubmarineZombie", "ConeZombie" }, rows = { 1, 4, 2 }, big = true },
			{ at = 146, list = { "DriverZombie", "ConeZombie" }, rows = { 2, 4 } },
			{ at = 168, list = { "FlagZombie", "BucketZombie", "SubmarineZombie" }, rows = { 6, 5, 3 }, big = true },
			{ at = 194, list = { "DriverZombie", "DrownZombie" }, rows = { 5, 1 } },
			{ at = 226, list = { "FlagZombie", "SubmarineZombie", "ConeZombie", "BucketZombie" },
				rows = { 2, 4, 3, 6 }, big = true, final = true },
		},
	}
end

local function twenty_seventh_lawn()
	return {
		sun = 0,
		seed = 20270104,
		conveyor = { interval = 3, list = {
			"LilyPad", "LilyPad", "Squash", "ThreePeater", "ThreePeater",
			"TorchWood", "Jalapeno", "Caltrop", "Tanglekelp", "WallNut",
		} },
		waves = {
			{ at = 27, list = { "NormalZombie" }, rows = { 2 } },
			{ at = 48, list = { "ConeZombie", "NormalZombie" }, rows = { 3, 4 } },
			{ at = 71, list = { "DriverZombie", "NormalZombie" }, rows = { 5, 6 } },
			{ at = 97, list = { "FlagZombie", "SnorkleZombie", "NormalZombie" }, rows = { 2, 4, 1 }, big = true },
			{ at = 126, list = { "Dolphinrider", "ElitePaperZombie" }, rows = { 3, 5 } },
			{ at = 153, list = { "FlagZombie", "DriverZombie", "ConeZombie", "SnorkleZombie" },
				rows = { 1, 6, 2, 3 }, big = true },
			{ at = 182, list = { "SubmarineZombie", "SuperDriver" }, rows = { 4, 6 } },
			{ at = 210, list = { "FlagZombie", "Dolphinrider", "SnorkleZombie", "ConeZombie", "DrownZombie" },
				rows = { 5, 4, 3, 6, 1 }, big = true },
			{ at = 235, list = { "ConeZombie", "SnorkleZombie", "DriverZombie" }, rows = { 2, 4, 1 } },
			{ at = 267, list = { "FlagZombie", "DriverZombie", "Dolphinrider", "SnorkleZombie", "ConeZombie" },
				rows = { 2, 5, 3, 4, 6 }, big = true, final = true },
		},
	}
end

local function twenty_eighth_lawn()
	return {
		sun = 150,
		seed = 20270105,
		waves = {
			{ at = 21, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 45, list = { "NormalZombie", "ConeZombie" }, rows = { 2, 4 } },
			{ at = 74, list = { "ConeZombie", "NormalZombie", "NormalZombie" }, rows = { 3, 5, 1 } },
			{ at = 106, list = { "ConeZombie", "NormalZombie" }, rows = { 6, 4 } },
			{ at = 139, list = { "FlagZombie", "ConeZombie", "ConeZombie", "NormalZombie" },
				rows = { 1, 3, 5, 6 }, big = true, final = true },
		},
	}
end

local function twenty_ninth_lawn()
	return {
		sun = 150,
		seed = 20270106,
		waves = {
			{ at = 22, list = { "NormalZombie" }, rows = { 5 } },
			{ at = 48, list = { "ConeZombie", "NormalZombie" }, rows = { 6, 4 } },
			{ at = 76, list = { "JackboxZombie", "NormalZombie", "ConeZombie" }, rows = { 1, 3, 2 } },
			{ at = 111, list = { "ConeZombie", "JackboxZombie" }, rows = { 4, 6 } },
			{ at = 146, list = { "FlagZombie", "NormalZombie", "JackboxZombie", "ConeZombie", "NormalZombie" },
				rows = { 5, 4, 2, 1, 3 }, big = true, final = true },
		},
	}
end

local function thirtieth_lawn()
	return {
		sun = 150,
		seed = 20270107,
		waves = {
			{ at = 24, list = { "NormalZombie" }, rows = { 4 } },
			{ at = 51, list = { "BalloonZombie", "ConeZombie" }, rows = { 6, 3 } },
			{ at = 81, list = { "PaperZombie", "NormalZombie", "ConeZombie" }, rows = { 1, 2, 5 } },
			{ at = 108, list = { "FlagZombie", "BalloonZombie", "ConeZombie" }, rows = { 5, 2, 6 }, big = true },
			{ at = 137, list = { "PaperZombie", "ConeZombie", "BalloonZombie" }, rows = { 5, 3, 6 } },
			{ at = 165, list = { "NormalZombie", "ConeZombie", "PaperZombie" }, rows = { 1, 4, 2 } },
			{ at = 202, list = { "FlagZombie", "BalloonZombie", "PaperZombie", "ConeZombie", "NormalZombie" },
				rows = { 1, 2, 5, 4, 3 }, big = true, final = true },
		},
	}
end

local function lumos_lesson()
	return {
		{ at = 0, hint = "adventure.lumos_fog" },
		{ at = 4, hint = "adventure.lumos_light" },
		{ at = 8, hint = "adventure.lumos_radius", plants = { { id = "Plantern", col = 6, row = 1 } } },
		{ at = 13, hint = "adventure.lumos_fusion", plants = { { id = "LanternCactus", col = 5, row = 1 } } },
		{
			at = 17, hint = "adventure.lumos_compare", rows = { 1, 6 },
			plants = {
				{ id = "LanternCactus", col = 5, row = 6 }, { id = "Plantern", col = 6, row = 6 },
				{ id = "Plantern", col = 5, row = 5 }, { id = "Plantern", col = 6, row = 5 },
				{ id = "Blover", col = 8, row = 2 },
			},
		},
		{ at = 32, hint = "adventure.lumos_end", first_wave_delay = 5 },
	}
end

local function thirty_first_lawn()
	return {
		sun = 150,
		seed = 20270108,
		waves = {
			{ at = 22, list = { "NormalZombie" }, rows = { 4 } },
			{ at = 50, list = { "DoorZombie", "ConeZombie" }, rows = { 5, 3 } },
			{ at = 78, list = { "BalloonZombie", "PaperZombie" }, rows = { 2, 6 } },
			{ at = 105, list = { "FlagZombie", "DoorZombie", "ConeZombie" }, rows = { 1, 2, 4 }, big = true },
			{ at = 137, list = { "NormalZombie", "PaperZombie" }, rows = { 3, 5 } },
			{ at = 176, list = { "FlagZombie", "DoorZombie", "BalloonZombie", "ConeZombie", "NormalZombie" },
				rows = { 6, 2, 5, 4, 1 }, big = true, final = true },
		},
	}
end

local function thirty_second_lawn()
	return {
		sun = 150,
		seed = 20270109,
		waves = {
			{ at = 21, list = { "NormalZombie" }, rows = { 4 } },
			{ at = 47, list = { "ConeZombie", "NormalZombie" }, rows = { 6, 2 } },
			{ at = 72, list = { "FlagZombie", "KirovZombie", "ConeZombie" }, rows = { 2, 5, 3 }, big = true },
			{ at = 96, list = { "JackboxZombie", "NormalZombie" }, rows = { 1, 4 } },
			{ at = 121, list = { "BucketZombie", "ConeZombie" }, rows = { 3, 5 } },
			{ at = 145, list = { "FlagZombie", "NormalZombie", "BucketZombie" }, rows = { 1, 3, 6 }, big = true },
			{ at = 179, list = { "JackboxZombie", "ConeZombie" }, rows = { 2, 4 } },
			{ at = 214, list = { "FlagZombie", "KirovZombie", "BucketZombie", "NormalZombie", "ConeZombie" },
				rows = { 6, 5, 4, 1, 2 }, big = true, final = true },
		},
	}
end

local function thirty_third_lawn()
	return {
		sun = 150,
		seed = 20270110,
		waves = {
			{ at = 20, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 44, list = { "ConeZombie", "NormalZombie" }, rows = { 6, 4 } },
			{ at = 69, list = { "MinerZombie", "ConeZombie" }, rows = { 2, 1 } },
			{ at = 96, list = { "FlagZombie", "PolevaulterZombie", "ConeZombie" }, rows = { 5, 6, 3 }, big = true },
			{ at = 123, list = { "BalloonZombie", "NormalZombie" }, rows = { 5, 4 } },
			{ at = 152, list = { "FlagZombie", "MinerZombie", "JackboxZombie" }, rows = { 1, 2, 6 }, big = true },
			{ at = 177, list = { "PolevaulterZombie", "ConeZombie", "NormalZombie" }, rows = { 2, 4, 5 } },
			{ at = 211, list = { "FlagZombie", "MinerZombie", "BalloonZombie", "NormalZombie", "ConeZombie" },
				rows = { 6, 2, 5, 1, 3 }, big = true, final = true },
		},
	}
end

local function thirty_fourth_lawn()
	return {
		sun = 150,
		seed = 20270111,
		waves = {
			{ at = 23, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 46, list = { "ConeZombie", "NormalZombie" }, rows = { 4, 2 } },
			{ at = 63, list = { "FlagZombie", "SnowDolphinrider", "NormalZombie" }, rows = { 5, 3, 6 }, big = true },
			{ at = 86, list = { "MinerZombie", "ConeZombie" }, rows = { 2, 1 } },
			{ at = 107, list = { "FlagZombie", "BalloonZombie", "ConeZombie" }, rows = { 2, 5, 4 }, big = true },
			{ at = 133, list = { "JackboxZombie", "NormalZombie" }, rows = { 6, 3 } },
			{ at = 157, list = { "FlagZombie", "MinerZombie", "SnowDolphinrider" }, rows = { 6, 1, 4 }, big = true },
			{ at = 183, list = { "NormalZombie", "BalloonZombie" }, rows = { 3, 5 } },
			{ at = 208, list = { "FlagZombie", "SnowDolphinrider", "ConeZombie", "BalloonZombie", "JackboxZombie" },
				rows = { 1, 4, 2, 6, 5 }, big = true, final = true },
		},
	}
end

local function thirty_fifth_lawn()
	return {
		sun = 150,
		seed = 20270112,
		waves = {
			{ at = 22, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 49, list = { "BucketZombie", "ConeZombie" }, rows = { 4, 2 } },
			{ at = 68, list = { "FlagZombie", "DoorZombie", "NormalZombie" }, rows = { 2, 2, 6 }, big = true },
			{ at = 88, list = { "BucketNutZombie", "NormalZombie" }, rows = { 5, 4 } },
			{ at = 111, list = { "FlagZombie", "KirovZombie", "ConeZombie" }, rows = { 1, 5, 3 }, big = true },
			{ at = 138, list = { "SuperJackboxZombie", "ConeZombie" }, rows = { 6, 5 } },
			{ at = 161, list = { "FlagZombie", "BucketZombie", "DoorZombie" }, rows = { 2, 3, 6 }, big = true },
			{ at = 184, list = { "NormalZombie", "BucketNutZombie" }, rows = { 4, 2 } },
			{ at = 212, list = { "FlagZombie", "SuperJackboxZombie", "KirovZombie", "ConeZombie", "NormalZombie" },
				rows = { 4, 6, 5, 2, 3 }, big = true, final = true },
		},
	}
end

local function magnet_lesson()
	return {
		{ at = 0, hint = "adventure.magnet_intro" },
		{
			at = 5, hint = "adventure.magnet_neighbors",
			plants = {
				{ id = "Magnetshroom", col = 4, row = 1 }, { id = "Magnetshroom", col = 3, row = 2 },
				{ id = "Blover", col = 9, row = 1 },
			},
		},
		{
			at = 17, hint = "adventure.magnet_chain",
			plants = { { id = "SeaMagnet", col = 3, row = 3 }, { id = "SeaMagnet", col = 4, row = 4 } },
		},
		{
			at = 29, hint = "adventure.magnet_group",
			plants = { { id = "MagnetStar", col = 4, row = 5 }, { id = "MagnetStar", col = 5, row = 6 } },
		},
		{
			at = 41, hint = "adventure.magnet_split",
			plants = {
				{ id = "MagnetCactus", col = 7, row = 5 }, { id = "Magnetshroom", col = 8, row = 6 },
				{ id = "Blover", col = 9, row = 1 },
			},
		},
		{
			at = 47, hint = "adventure.magnet_join",
			plants = { { id = "SeaMagnet", col = 5, row = 3 }, { id = "SeaMagnet", col = 6, row = 4 } },
		},
		{ at = 53, hint = "adventure.magnet_end", first_wave_delay = 5 },
	}
end

local function thirty_sixth_lawn()
	return {
		sun = 0,
		seed = 20270113,
		conveyor = { interval = 4, list = {
			"LilyPad", "SeaShroom", "StarFruit", "StarFruit", "Cactus", "Plantern",
			"Plantern", "Blover", "Pumpkin", "IceShroom", "Magnetshroom",
		} },
		waves = {
			{ at = 34, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 54, list = { "ConeZombie", "NormalZombie" }, rows = { 2, 4 } },
			{ at = 75, list = { "FlagZombie", "SnowDolphinrider", "BalloonZombie" }, rows = { 3, 4, 5 }, big = true },
			{ at = 96, list = { "MinerZombie", "JackboxZombie" }, rows = { 2, 6 } },
			{ at = 116, list = { "FlagZombie", "IronBalloonZombie", "NormalZombie" },
				rows = { 2, 5, 3 }, big = true },
			{ at = 142, list = { "BucketZombie", "KirovZombie" }, rows = { 4, 5 } },
			{ at = 163, list = { "FlagZombie", "SuperJackboxZombie", "ConeZombie" }, rows = { 6, 6, 2 }, big = true },
			{ at = 187, list = { "SnowDolphinrider", "JackboxZombie" }, rows = { 3, 5 } },
			{ at = 214, list = { "FlagZombie", "IronBalloonZombie", "KirovZombie", "MinerZombie", "NormalZombie" },
				rows = { 2, 4, 5, 6, 3 }, big = true, final = true },
		},
	}
end

local function roof_pots(first, second)
	local pre = {}
	for row = 1, 5 do
		pre[#pre + 1] = { id = "Pot", col = first, row = row }
		pre[#pre + 1] = { id = "Pot", col = second, row = row }
	end
	return pre
end

local function thirty_seventh_lawn()
	return {
		sun = 300,
		seed = 20270114,
		-- 玩家这时还没有花盆卡，开局提供两道承托格让每一行都能防守。
		pre = roof_pots(2, 4),
		waves = {
			{ at = 24, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 49, list = { "NormalZombie", "ConeZombie" }, rows = { 1, 4 } },
			{ at = 77, list = { "ConeZombie", "NormalZombie" }, rows = { 2, 5 } },
			{ at = 108, list = { "NormalZombie", "ConeZombie", "NormalZombie" }, rows = { 3, 4, 1 } },
			{ at = 141, list = { "FlagZombie", "ConeZombie", "NormalZombie", "ConeZombie" },
				rows = { 1, 2, 3, 5 }, big = true, final = true },
		},
	}
end

local function thirty_eighth_lawn()
	return {
		sun = 300,
		seed = 20270115,
		pre = roof_pots(2, 5),
		waves = {
			{ at = 22, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 47, list = { "ConeZombie", "NormalZombie" }, rows = { 2, 5 } },
			{ at = 72, list = { "PogoZombie", "NormalZombie" }, rows = { 2, 4 } },
			{ at = 103, list = { "NormalZombie", "ConeZombie", "NormalZombie" }, rows = { 1, 3, 5 } },
			{ at = 134, list = { "FlagZombie", "PogoZombie", "ConeZombie", "NormalZombie" },
				rows = { 4, 5, 2, 1 }, big = true, final = true },
		},
	}
end

local function thirty_ninth_lawn()
	return {
		sun = 300,
		seed = 20270116,
		pre = roof_pots(3, 4),
		waves = {
			{ at = 23, list = { "NormalZombie" }, rows = { 1 } },
			{ at = 46, list = { "ConeZombie", "NormalZombie" }, rows = { 3, 4 } },
			{ at = 73, list = { "BucketZombie", "NormalZombie" }, rows = { 4, 5 } },
			{ at = 100, list = { "FlagZombie", "ConeZombie", "BucketZombie" }, rows = { 4, 1, 2 }, big = true },
			{ at = 127, list = { "NormalZombie", "BucketZombie" }, rows = { 2, 3 } },
			{ at = 159, list = { "BucketZombie", "ConeZombie", "NormalZombie" }, rows = { 5, 4, 1 } },
			{ at = 190, list = { "FlagZombie", "ConeZombie", "BucketZombie", "NormalZombie", "ConeZombie" },
				rows = { 5, 2, 3, 4, 1 }, big = true, final = true },
		},
	}
end

local function fortieth_lawn()
	return {
		sun = 300, seed = 20270117, pre = roof_pots(2, 4),
		waves = {
			{ at = 24, list = { "NormalZombie" }, rows = { 2 } },
			{ at = 49, list = { "ConeZombie", "NormalZombie" }, rows = { 3, 1 } },
			{ at = 72, list = { "LadderZombie", "BucketZombie" }, rows = { 2, 4 } },
			{ at = 94, list = { "FlagZombie", "DoorZombie", "NormalZombie" }, rows = { 1, 3, 5 }, big = true },
			{ at = 118, list = { "BucketNutZombie", "ConeZombie" }, rows = { 4, 5 } },
			{ at = 146, list = { "DoorZombie", "LadderZombie" }, rows = { 3, 2 } },
			{ at = 176, list = { "FlagZombie", "LadderZombie", "BucketNutZombie", "ConeZombie", "NormalZombie" },
				rows = { 3, 2, 4, 1, 5 }, big = true, final = true },
		},
	}
end

local function forty_first_lawn()
	local pre = roof_pots(2, 4)
	pre[#pre + 1] = { id = "Pot", col = 3, row = 3 }
	return {
		sun = 300, seed = 20270118, pre = pre,
		waves = {
			{ at = 25, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 49, list = { "ConeZombie", "NormalZombie" }, rows = { 4, 2 } },
			{ at = 73, list = { "FlagZombie", "CatapultZombie", "BungiZombie" }, rows = { 5, 3, 2 }, big = true },
			{ at = 101, list = { "NormalZombie", "ConeZombie" }, rows = { 2, 1 } },
			{ at = 127, list = { "FlagZombie", "MachineNutZombie", "ConeZombie" }, rows = { 1, 4, 5 }, big = true },
			{ at = 157, list = { "BungiZombie", "NormalZombie" }, rows = { 2, 3 } },
			{ at = 192, list = { "FlagZombie", "CatapultZombie", "MachineNutZombie", "ConeZombie", "NormalZombie" },
				rows = { 5, 3, 2, 4, 1 }, big = true, final = true },
		},
	}
end

local function forty_second_lawn()
	return {
		sun = 300, seed = 20270119, pre = roof_pots(2, 4),
		waves = {
			{ at = 25, list = { "NormalZombie" }, rows = { 4 } },
			{ at = 51, list = { "ConeZombie", "BucketZombie" }, rows = { 1, 5 } },
			{ at = 74, list = { "FlagZombie", "CatapultZombie", "SuperPogoZombie" }, rows = { 3, 2, 4 }, big = true },
			{ at = 105, list = { "NormalZombie", "ConeZombie" }, rows = { 5, 3 } },
			{ at = 134, list = { "FlagZombie", "SuperPogoZombie", "BucketZombie" }, rows = { 1, 3, 2 }, big = true },
			{ at = 163, list = { "CatapultZombie", "NormalZombie" }, rows = { 4, 5 } },
			{ at = 199, list = { "FlagZombie", "SuperPogoZombie", "CatapultZombie", "ConeZombie", "BucketZombie" },
				rows = { 1, 3, 2, 4, 5 }, big = true, final = true },
		},
	}
end

local function forty_third_lawn()
	return {
		sun = 300, seed = 20270120, pre = roof_pots(3, 5),
		waves = {
			{ at = 26, list = { "NormalZombie" }, rows = { 3 } },
			{ at = 51, list = { "ConeZombie", "NormalZombie" }, rows = { 1, 4 } },
			{ at = 75, list = { "FlagZombie", "Gargantuar", "ConeZombie" }, rows = { 3, 2, 5 }, big = true },
			{ at = 101, list = { "BucketNutZombie", "BucketZombie" }, rows = { 1, 4 } },
			{ at = 126, list = { "FlagZombie", "Gargantuar", "ConeZombie" }, rows = { 4, 5, 3 }, big = true },
			{ at = 158, list = { "FlagZombie", "BucketZombie", "Gargantuar" }, rows = { 2, 4, 1 }, big = true },
			{ at = 187, list = { "BucketNutZombie", "ConeZombie" }, rows = { 2, 5 } },
			{ at = 216, list = { "FlagZombie", "Gargantuar", "BucketZombie", "NormalZombie", "ConeZombie" },
				rows = { 5, 3, 1, 2, 4 }, big = true, final = true },
		},
	}
end

local function forty_fourth_lawn()
	local pre = roof_pots(2, 5)
	for row = 1, 5 do
		pre[#pre + 1] = { id = "Pot", col = 4, row = row }
		pre[#pre + 1] = { id = "Pot", col = 3, row = row }
	end
	return {
		sun = 300, seed = 20270121, pre = pre,
		waves = {
			{ at = 24, list = { "NormalZombie", "ConeZombie" }, rows = { 2, 3 } },
			{ at = 51, list = { "PogoZombie", "NormalZombie" }, rows = { 1, 4 } },
			{ at = 77, list = { "FlagZombie", "CherryCatapultZombie", "ConeZombie" }, rows = { 5, 4, 3 }, big = true },
			{ at = 104, list = { "BucketZombie", "NormalZombie" }, rows = { 5, 2 } },
			{ at = 133, list = { "FlagZombie", "IronGargantuar", "PogoZombie" }, rows = { 2, 4, 3 }, big = true },
			{ at = 166, list = { "FlagZombie", "CherryCatapultZombie", "PogoZombie" }, rows = { 1, 5, 2 }, big = true },
			{ at = 191, list = { "BucketZombie", "ConeZombie" }, rows = { 3, 4 } },
			{ at = 222, list = { "FlagZombie", "IronGargantuar", "CherryCatapultZombie", "BucketZombie", "ConeZombie" },
				rows = { 4, 2, 3, 1, 5 }, big = true, final = true },
		},
	}
end

local function forty_fifth_lawn()
	return {
		sun = 0, seed = 20270122, pre = roof_pots(2, 4),
		conveyor = { interval = 3, list = {
			"Pot", "Cornpult", "Melonpult", "Cabbagepult", "Umbrellaleaf",
			"Pot", "Cornpult", "Melonpult", "Cabbagepult", "Umbrellaleaf",
			"Pot", "Melonpult", "IceShroom", "Jalapeno",
		} },
		waves = {
			{ at = 41, list = { "NormalZombie", "ConeZombie" }, rows = { 3, 1 } },
			{ at = 64, list = { "PogoZombie", "NormalZombie", "LadderZombie" }, rows = { 2, 4, 5 } },
			{ at = 87, list = { "FlagZombie", "CatapultZombie", "BungiZombie" }, rows = { 2, 3, 4 }, big = true },
			{ at = 118, list = { "Gargantuar", "SuperPogoZombie", "ConeZombie" }, rows = { 1, 5, 2 } },
			{ at = 147, list = { "FlagZombie", "MachineNutZombie", "CherryCatapultZombie" }, rows = { 4, 5, 2 }, big = true },
			{ at = 174, list = { "LadderZombie", "PogoZombie", "NormalZombie" }, rows = { 4, 3, 1 } },
			{ at = 200, list = { "FlagZombie", "IronGargantuar", "BungiZombie" }, rows = { 1, 2, 4 }, big = true },
			{ at = 226, list = { "FlagZombie", "Gargantuar", "CherryCatapultZombie", "SuperPogoZombie", "NormalZombie" },
				rows = { 2, 4, 3, 1, 5 }, big = true, final = true },
		},
	}
end

local stages = {
	{ level = first_lawn, rewards = { "CherryBomb" }, wave_start_plant = "SunFlower" },
	{ level = second_lawn, rewards = { "WallNut" } },
	{ level = third_lawn, rewards = { "glove" } },
	{ level = fourth_lawn, rewards = { "PotatoMine" } },
	{ level = fifth_lawn, rewards = { "Chomper" } },
	{ level = sixth_lawn, rewards = { "Present" } },
	{ level = seventh_lawn, wave_start_present = true },
	{ level = eighth_lawn, rewards = { "TallNut" } },
	{ level = ninth_lawn, rewards = { "EndoFlame", "SmallPuff" } },
	{ level = tenth_lawn, scene = "Night", rewards = { "FumeShroom" }, wave_start_plant = "SmallPuff" },
	{ level = eleventh_lawn, scene = "Night", rewards = { "HypnoShroom", "Gravebuster" } },
	{ level = twelfth_lawn, scene = "Night", rewards = { "fertilizer" } },
	{ level = thirteenth_lawn, scene = "Night", rewards = { "ScaredyShroom" } },
	{ level = fourteenth_lawn, scene = "Night", rewards = { "IceShroom" } },
	{ level = fifteenth_lawn, scene = "Night", rewards = { "DoomShroom" }, hint = "adventure.freeze_lesson" },
	{ level = sixteenth_lawn, scene = "Night", rewards = { "PresentZombie" },
		hint = "adventure.doom_lesson", pause_for_hint = true },
	{ level = seventeenth_lawn, scene = "Night", rewards = { "GloomShroom" }, hint = "adventure.helmet_lesson", pause_for_hint = true },
	{ level = eighteenth_lawn, scene = "Night", rewards = { "LilyPad" }, hint = "adventure.gloom_lesson", pause_for_hint = true },
	{ level = nineteenth_lawn, scene = "Pool", rewards = { "Squash" }, hint = "adventure.pool_lesson", pause_for_hint = true },
	{ level = twentieth_lawn, scene = "Pool", rewards = { "ThreePeater" } },
	{ level = twenty_first_lawn, scene = "Pool", rewards = { "Tanglekelp" } },
	{ level = twenty_second_lawn, scene = "Pool", rewards = { "Jalapeno" }, kelp_lesson = true },
	{ level = twenty_third_lawn, scene = "Pool", rewards = { "Caltrop" }, hint = "adventure.ice_trail_lesson" },
	{ level = twenty_fourth_lawn, scene = "Pool", rewards = { "TorchWood" }, heat_lesson = true },
	{ level = twenty_fifth_lawn, scene = "Pool", rewards = { "SpikeRock" } },
	{ level = twenty_sixth_lawn, scene = "Pool", opening_hint = "adventure.spikerock_lesson" },
	{ level = twenty_seventh_lawn, scene = "Pool", conveyor = true, rewards = { "SeaShroom" } },
	{ level = twenty_eighth_lawn, scene = "NightPool", rewards = { "Plantern" }, opening_hint = "adventure.sun_sea_lesson" },
	{ level = twenty_ninth_lawn, scene = "NightPool", rewards = { "Cactus" } },
	{ level = thirtieth_lawn, scene = "NightPool", rewards = { "hammer" }, lumos_lesson = true },
	{ level = thirty_first_lawn, scene = "NightPool", rewards = { "Blover" }, first_opening_hint = "adventure.hammer_lesson" },
	{ level = thirty_second_lawn, scene = "NightPool", rewards = { "StarFruit" } },
	{ level = thirty_third_lawn, scene = "NightPool", rewards = { "Pumpkin" } },
	{ level = thirty_fourth_lawn, scene = "NightPool", rewards = { "Magnetshroom" } },
	{ level = thirty_fifth_lawn, scene = "NightPool", rewards = { "CattailPlant" }, magnet_lesson = true },
	{ level = thirty_sixth_lawn, scene = "NightPool", conveyor = true, rewards = { "Cabbagepult" },
		hint = "adventure.fog_belt_lesson" },
	{ level = thirty_seventh_lawn, scene = "Roof", rewards = { "Pot" }, hint = "adventure.roof_lesson" },
	{ level = thirty_eighth_lawn, scene = "Roof", rewards = { "Cornpult" }, hint = "adventure.pogo_lesson" },
	{ level = thirty_ninth_lawn, scene = "Roof", rewards = { "Garlic" }, hint = "adventure.corn_lesson" },
	{ level = fortieth_lawn, scene = "Roof", rewards = { "Umbrellaleaf" }, hint = "adventure.ladder_lesson" },
	{ level = forty_first_lawn, scene = "Roof", rewards = { "Marigold" }, hint = "adventure.umbrella_lesson" },
	{ level = forty_second_lawn, scene = "Roof", rewards = { "Melonpult" }, hint = "adventure.gold_lesson", gold_lesson = true },
	{ level = forty_third_lawn, scene = "Roof", rewards = { "CobCannon" } },
	{ level = forty_fourth_lawn, scene = "Roof" },
	{ level = forty_fifth_lawn, scene = "Roof", conveyor = true,
		rewards = { "ElectricOnion", "Chrysantheautumn", "IcePeach", "FrozenPear", "PassionFruit", "PineFurnace" } },
}

function M.can_enter(stage, cleared)
	return stages[stage] ~= nil and stage <= cleared + 1
end

function M.round(cleared)
	return cleared // #stages + 1
end

function M.resume(cleared)
	return cleared % #stages + 1
end

function M.next_stage(stage)
	return stages[stage + 1] and stage + 1 or nil
end

function M.rewards(stage)
	return stages[stage] and stages[stage].rewards or nil
end

function M.is_conveyor(stage)
	return stages[stage] and stages[stage].conveyor
end

function M.required_plant(stage)
	local spec = stages[stage]
	return spec and (spec.wave_start_plant or spec.wave_start_present and "Present") or nil
end

local function lock_dave_cards(cards, cleared, stage)
	local candidates = {}
	for index = 1, #cards, 2 do
		local plant = Catalog.plant(cards[index].kind)
		for _, kind in ipairs(plant and plant.kinds or {}) do
			if kind == "基础植物" then
				candidates[#candidates + 1] = index
				break
			end
		end
	end
	-- 从当前进度抽样，返回选卡或读档时保持同一组。
	local seed = (cleared * 20270123 + stage * 193) % 0x7ffffffe + 1
	for _ = 1, math.min(7, #candidates) do
		seed = (seed * 48271) % 0x7fffffff
		local position = seed % #candidates + 1
		cards[candidates[position]].locked = true
		table.remove(candidates, position)
	end
end

function M.cards(cleared, stage, dave_enabled)
	local kinds = { "PeaShooter", "SunFlower" }
	for i = 1, math.min(cleared, #stages) do
		for _, reward in ipairs(stages[i].rewards or {}) do
			kinds[#kinds + 1] = reward
		end
	end
	local cards = {}
	local spec = stages[stage]
	local board = spec and Board.of(spec.scene or "Day")
	for _, kind in ipairs(kinds) do
		local def = Rules.plants[kind]
		if def then
			local extra = board and not board.nightTint and def.nocturnal and 75 or 0
			local cost = def.cost + extra
			cards[#cards + 1] = { kind = kind, cost = cost }
			cards[#cards + 1] = { kind = kind, cost = cost * 2, secondary = true }
		end
	end
	if cleared >= #stages and stage and not M.is_conveyor(stage) and dave_enabled ~= false then
		lock_dave_cards(cards, cleared, stage)
	end
	return cards
end

local function choose_cards(stage, cleared, picks, dave_enabled)
	if type(picks) ~= "table" or #picks == 0 or #picks > M.max_cards then
		return nil
	end
	local available = M.cards(cleared, stage, dave_enabled)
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
	for i, card in ipairs(available) do
		if card.locked and not seen[i] then
			return nil
		end
	end
	local required = cleared < #stages and M.required_plant(stage)
	if required and not mains[required] then
		return nil
	end
	return slots, deck, mains
end

local function add_replay_waves(level)
	local regular = {}
	for _, wave in ipairs(level.waves) do
		for i, kind in ipairs(wave.list) do
			if kind ~= "FlagZombie" then
				regular[#regular + 1] = { kind = kind, row = wave.rows and wave.rows[i] }
			end
		end
	end
	-- 二周目起固定增加十波，每十波增加一面旗。
	local final = table.remove(level.waves)
	local at = level.waves[#level.waves].at
	local gap = final.at - at
	for i = 1, 10 do
		local index = 1 + (level.seed + i - 1) % #regular
		local entry = regular[index]
		at = at + gap
		local wave = { at = at, list = { entry.kind }, rows = entry.row and { entry.row } }
		if i == 1 then
			wave.list[2] = "FlagZombie"
			wave.big = true
		end
		level.waves[#level.waves + 1] = wave
	end
	final.at = at + gap
	level.waves[#level.waves + 1] = final
end

function M.plan(stage, cleared, picks, dave_enabled)
	if not M.can_enter(stage, cleared) then
		return nil
	end
	local spec = stages[stage]
	local slots, deck, mains
	if spec.conveyor then
		if picks ~= nil then
			return nil
		end
	else
		slots, deck, mains = choose_cards(stage, cleared, picks, dave_enabled)
		if not slots then
			return nil
		end
	end
	local level = spec.level()
	local replay = cleared >= #stages
	if replay then
		add_replay_waves(level)
		level.seed = (level.seed + cleared) & 0x7fffffff
		level.wave_start_move = nil
	end
	level.adventure = true
	level.sceneKey = spec.scene or "Day"
	level.roof_rules = level.sceneKey == "Roof"
	level.board = Board.of(level.sceneKey)
	level.mushrooms_awake = true
	if level.conveyor then
		level.conveyor.first_delay = 0
		level.conveyor.capacity = 13
		deck = level.conveyor.list
	end
	level.deck = deck
	level.card_slots = slots
	level.wave_start_plant = not replay and spec.wave_start_plant or nil
	if stage == 1 and cleared == 0 and mains.PeaShooter then
		level.pea_lesson = true
		for _ = 1, 3 do
			slots[#slots + 1] = { kind = "PeaShooter", cost = 1, lesson = true }
		end
	end
	level.wave_start_present = not replay and spec.wave_start_present or nil
	level.present_plants = mains and mains.Present and PRESENT_PLANTS or nil
	level.glove_enabled = cleared >= GLOVE_UNLOCK_STAGE
	level.glove_cd = 10
	level.hammer_enabled = (replay or stage > 30) and cleared >= 30
	level.cattail_unlocked = cleared >= 35
	level.adventure_hint = cleared < stage and spec.hint or nil
	level.opening_hint = spec.opening_hint or (cleared < stage and spec.first_opening_hint or nil)
	level.pause_for_hint = spec.gold_lesson or spec.pause_for_hint
	level.money = (stage >= 42 or mains and mains.Marigold) and 3000 or nil
	if spec.kelp_lesson and cleared < stage then
		level.kelp_lesson = 4
		level.pre = {
			{ id = "Threekelp", col = 2, row = 3 }, { id = "Threekelp", col = 5, row = 3 },
			{ id = "Threekelp", col = 3, row = 4 }, { id = "Threekelp", col = 5, row = 4 },
		}
	end
	if spec.heat_lesson and cleared < stage then
		level.heat_lesson = {
			{
				rows = { 2, 5 }, col = 8, count = 1, spacing = 0,
				plants = {
					{ id = "PeaShooter", col = 4, row = 2 }, { id = "PeaShooter", col = 4, row = 5 },
					{ id = "JalaSpike", col = 7, row = 2 }, { id = "Caltrop", col = 7, row = 5 },
				},
			},
			{
				rows = { 2, 5 }, col = 8, count = 6, spacing = 0.16,
				plants = { { id = "CherrySplit", col = 4, row = 2 } },
			},
		}
	end
	if spec.lumos_lesson and cleared < stage then
		level.lumos_lesson = lumos_lesson()
	end
	if spec.magnet_lesson and not replay then
		level.magnet_lesson = magnet_lesson()
	end
	if spec.gold_lesson and cleared < stage then
		level.gold_lesson = true
		level.money = level.money + 1000
		local demo = {
			{ id = "Marigold", col = 2, row = 3 },
			{ id = "GoldPot", col = 3, row = 2 }, { id = "SilverCabbage", col = 3, row = 2 },
			{ id = "GoldPot", col = 3, row = 4 }, { id = "GoldCorn", col = 3, row = 4 },
			{ id = "GoldPot", col = 5, row = 3 }, { id = "GoldCorn", col = 5, row = 3 },
		}
		table.move(demo, 1, #demo, #level.pre + 1, level.pre)
	end
	if replay or stage > FERTILIZER_UNLOCK_STAGE then
		level.fertilizer_interval = 70
	end
	return level
end

function M.assets(level)
	local zombies, seen = {}, {}
	local function add_zombies(kinds)
		for _, kind in ipairs(kinds) do
			if not seen[kind] then
				seen[kind] = true
				zombies[#zombies + 1] = kind
			end
		end
	end
	for _, wave in ipairs(level.waves) do
		add_zombies(wave.list)
		if wave.grave_pool then
			add_zombies(wave.grave_pool)
		end
	end
	if seen.Gargantuar or seen.IronGargantuar then
		add_zombies({ "ImpZombie" })
	end
	if seen.SuperJackboxZombie then
		add_zombies({ "JackboxZombie" })
	end
	if seen.SuperDriver then
		add_zombies({ "DriverZombie" })
	end
	local plants = table.move(level.deck, 1, #level.deck, 1, {})
	local available = {}
	for _, p in ipairs(level.pre or {}) do
		available[p.id] = true
	end
	for _, kind in ipairs(level.deck) do
		available[kind] = true
	end
	for _, lesson in ipairs({ "heat_lesson", "lumos_lesson", "magnet_lesson" }) do
		for _, phase in ipairs(level[lesson] or {}) do
			for _, item in ipairs(phase.plants or {}) do
				plants[#plants + 1] = item.id
				available[item.id] = true
			end
		end
	end
	if available.Caltrop and available.Jalapeno then
		plants[#plants + 1] = "JalaSpike"
	end
	if available.FumeShroom and available.DoomShroom then
		plants[#plants + 1] = "DoomFume"
	end
	if available.Tanglekelp and available.ThreePeater then
		plants[#plants + 1] = "Threekelp"
	end
	if available.SeaShroom and available.SunFlower then
		plants[#plants + 1] = "SunSeaShroom"
	end
	for _, recipe in ipairs(Rules.lily_fusions) do
		local result = recipe[3]
		if (available.LilyPad or result == "SquashNut")
			and available[recipe[1]] and available[recipe[2]] and Rules.plants[result] then
			plants[#plants + 1] = result
		end
	end
	if available.PeaShooter then
		for _, fusion in ipairs({ "PeaSunflower", "DoubleShooter", "SplitPea", "GatlingPea" }) do
			plants[#plants + 1] = fusion
		end
		available.GatlingPea = true
	end
	if level.fertilizer_interval then
		-- 施肥升级不要求把进阶植物放进卡槽，仍须提前下载外观。
		plants[#plants + 1] = "TallNut"
		available.TallNut = available.TallNut or available.WallNut
		plants[#plants + 1] = "GloomShroom"
		if available.Caltrop then
			plants[#plants + 1] = "SpikeRock"
		end
		if available.Plantern and available.Cactus then
			plants[#plants + 1] = "LanternCactus"
		end
		if available.Magnetshroom then
			for kind, fused in pairs(Rules.magnet_fusions) do
				if available[kind] then
					plants[#plants + 1] = fused
					available[fused] = true
				end
			end
		end
		if level.cattail_unlocked and available.LilyPad then
			plants[#plants + 1] = "CattailPlant"
		end
		if level.gold_lesson or (level.money and available.Marigold) then
			for _, kind in ipairs({ "Cabbagepult", "GoldCabbage", "SilverCorn", "GoldCorn", "SilverPot", "GoldPot" }) do
				plants[#plants + 1] = kind
			end
		end
	end
	local can_pull_bucket = available.Magnetshroom or available.LaternMagnet or available.SeaMagnet or available.MagnetBlover
	local bucket
	for kind in pairs(seen) do
		if Rules.bucket_drop_zombies[kind] or can_pull_bucket and Rules.bucket_carriers[kind] then
			bucket = true
			break
		end
	end
	if bucket then
		-- 铁桶道具与铁桶僵尸共用贴图，融合产物无需事先带卡。
		add_zombies({ "BucketZombie" })
		for material, fused in pairs(Rules.bucket_fusions) do
			if available[material] and Rules.plants[fused] then
				plants[#plants + 1] = fused
				available[fused] = true
			end
		end
	end
	if seen.TallNutFootballZombie or seen.FootballZombie or available.PresentZombie then
		-- 橄榄帽道具复用普通橄榄球僵尸的防具部件。
		add_zombies({ "FootballZombie" })
		for material, fused in pairs(Rules.helmet_fusions) do
			if available[material] and Rules.plants[fused] then
				plants[#plants + 1] = fused
			end
		end
	end
	return {
		kind = "adventure",
		sceneKey = level.sceneKey,
		usePlant = plants,
		prePlant = level.pre,
		presentPlants = level.present_plants,
		zombiesToAppear = zombies,
	}
end

return M
