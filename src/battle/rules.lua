-- 战斗数值表（纯数据，禁止 require soluna，便于无头测试）。
--
-- 数值来源：
--   * 482 植物 / 121 僵尸的 cost/cd/hp/dmg/interval/produce/tags、hp/armor/speedCells/
--     summonLevel/summonWeight 全部由 src/battle/units.lua 从 gen/data/units.lua 投影；
--   * 5 个 M1 时手调过的植物在这里覆盖视觉标定值（嘴管偏移、首发节奏、子弹族）。
-- gen/data/units.lua 缺失时（没跑 make data）退回到 M1 手写表，老关卡仍能跑。
local Units = require "src.battle.units"

-- 嘴管开口相对脚底中心的偏移（设计像素）。按 src/view/rig.lua 的绘制公式逐帧
-- 渲染 shoot clip、量出口中心后取均值；改 actors.lua 的 PLANT_HEIGHT 后需重量。
local TUNED_PLANTS = {
	PeaShooter = {
		cost = 100, cd = 7.5, hp = 300, dmg = 20, interval = 1.4, first = 0.8,
		bullet = "pea", muzzle = { x = 40, y = -94 },
	},
	SunFlower = { cost = 50, cd = 7.5, hp = 300, sun = 25, interval = 24, first = 7 },
	WallNut = { cost = 50, cd = 30, hp = 4000 },
	CherryBomb = { cost = 150, cd = 50, hp = 300, explode = 1800, fuse = 1.2 },
	SnowPea = {
		cost = 175, cd = 7.5, hp = 300, dmg = 20, interval = 1.4, first = 0.8,
		bullet = "snow", slow = 3, muzzle = { x = 36, y = -87 },
	},
}

local FALLBACK_ZOMBIES = {
	NormalZombie = { hp = 270, speed = 28, dps = 100 },
	ConeZombie = { hp = 640, speed = 28, dps = 100 },
	FlagZombie = { hp = 270, speed = 32, dps = 100 },
}

local Rules = {}

if Units.rebuild() then
	Units.override(TUNED_PLANTS, nil)
	Rules.plants = Units.plants
	Rules.zombies = Units.zombies
	Rules.unit = Units
else
	Rules.plants = {}
	for id, def in pairs(TUNED_PLANTS) do
		local copy = {}
		for k, v in pairs(def) do
			copy[k] = v
		end
		copy.name = id
		copy.archetype = (copy.sun and "producer")
			or (copy.bullet and "shooter")
			or (copy.explode and "instant")
			or "wall"
		Rules.plants[id] = copy
	end
	Rules.zombies = {}
	for id, def in pairs(FALLBACK_ZOMBIES) do
		local copy = {}
		for k, v in pairs(def) do
			copy[k] = v
		end
		copy.name = id
		copy.speedCells = def.speed / 140
		copy.summonLevel = 1
		copy.summonWeight = 1000
		copy.dmg = 50
		Rules.zombies[id] = copy
	end
end

Rules.sky_sun_interval = 7.5
Rules.sky_sun_value = 25
Rules.sun_life = 12
Rules.pea_speed = 320
Rules.mower_speed = 620
Rules.zombie_attack_range = 26

-- 僵尸移动速度（px/s）= speedCells（格/秒）× 格宽，所以 6 行泳池与 IZ 窄格都能自动适配
function Rules.zombie_speed(def, cell_width)
	if def.speed then
		return def.speed            -- 手写表（无 units 数据时）直接给 px/s
	end
	return (def.speedCells or 0.13) * (cell_width or 140)
end

return Rules
