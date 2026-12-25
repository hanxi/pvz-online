-- 冒险模式关卡定义（M1 只做白天草坪 1-1；后续从 gen/data/stages.lua 读 297 关）。
local Day = {}

function Day.level_1_1()
	return {
		name = "冒险模式 · 第 1 关",
		scene = "day",
		seed = 20261209,
		sun = 500,
		deck = { "PeaShooter", "SunFlower", "WallNut", "CherryBomb", "SnowPea" },
		waves = {
			{ at = 10, list = { "NormalZombie" } },
			{ at = 30, list = { "NormalZombie", "NormalZombie" } },
			{ at = 52, list = { "NormalZombie", "ConeZombie", "NormalZombie" } },
			{ at = 76, list = { "ConeZombie", "NormalZombie", "NormalZombie" } },
			{
				at = 100,
				final = true,
				list = { "FlagZombie", "NormalZombie", "ConeZombie", "NormalZombie", "NormalZombie" },
			},
		},
	}
end

-- 独立试玩关不写通关进度，用于先验证竖版投影与触摸交互。
function Day.portrait_demo()
	return {
		name = "竖版草坪原型", sceneKey = "Day", seed = 20261209, sun = 500,
		deck = { "PeaShooter", "SunFlower" },
		usePlant = { "PeaShooter", "SunFlower" }, zombiesToAppear = { "NormalZombie" },
		board = require("src.core.board").legacy(),
		waves = {
			{ at = 10, list = { "NormalZombie" } },
			{ at = 30, list = { "NormalZombie", "NormalZombie" } },
			{ at = 52, final = true, list = { "NormalZombie", "NormalZombie", "NormalZombie" } },
		},
	}
end

return Day