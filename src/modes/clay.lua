-- 美术试验关不关联冒险进度。两种屏幕方向使用相同的格子和战斗逻辑。
local M = {}

function M.level()
	local level = require("src.modes.day").portrait_demo()
	level.name = "果园"
	level.clay = true
	level.card_names = {
		PeaShooter = "豌豆射手", WallNut = "坚果", SunFlower = "向日葵", CherryBomb = "樱桃炸弹",
		SnowPea = "寒冰射手", DoubleShooter = "双发射手", Chomper = "大嘴花", PotatoMine = "土豆雷",
	}
	level.board = require("src.core.board").of("Day")
	level.deck = { "PeaShooter", "WallNut", "SunFlower", "CherryBomb",
		"SnowPea", "DoubleShooter", "Chomper", "PotatoMine" }
	level.usePlant = level.deck
	level.zombiesToAppear = { "NormalZombie", "BucketZombie", "ConeZombie", "FlagZombie",
		"PolevaulterZombie", "PaperZombie", "DoorZombie", "FootballZombie" }
	level.waves = {
		{ at = 12, list = { "ConeZombie", "BucketZombie", "PaperZombie" } },
		{ at = 28, final = true, list = { "FlagZombie", "BucketZombie", "NormalZombie" } },
	}
	return level
end

function M.populate(world)
	world.mowers = {}
	local enemies = { "PolevaulterZombie", "DoorZombie", "PaperZombie", "NormalZombie", "FootballZombie" }
	local shooters = { "SnowPea", "DoubleShooter", "PeaShooter", "SnowPea", "DoubleShooter" }
	world:place_preplant { id = "Chomper", row = 3, col = 5 }
	world:place_preplant { id = "PotatoMine", row = 5, col = 4 }
	for row, col in ipairs { 2, 1, 3, 2, 1 } do
		if col > 1 then world:place_preplant { id = "SunFlower", row = row, col = 1 } end
		world:place_preplant { id = shooters[row], row = row, col = col }
		if row % 2 == 0 then
			world:place_preplant { id = "WallNut", row = row, col = 5 }
		end
		local z = world:spawn_zombie(enemies[row], row)
		z.x = world.board:col_center(({ 9, 8, 9, 6, 9 })[row])
	end
end

return M
