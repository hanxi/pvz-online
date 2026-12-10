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

return Day