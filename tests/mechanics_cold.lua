-- 寒冰子弹的状态机制：0 级寒冷（10s、移速/攻速减半）、冻结值（10/发，满 100 冻 4s、
-- 上限逐次 +100 最高 400）、冰豆对冻结目标 4 倍伤害。
package.path = "./?.lua;" .. package.path

local H = require "tests.lib.harness"
local Rules = require "src.battle.rules"

local function world(deck)
	return H.world({ scene = "Day", deck = deck or {} })
end

-- 直接塞一发冰豆再推进弹道：避免技能/冷却/弹速让命中时机不可控。
local function snow_hit(w, zombie, dmg)
	w.projectiles[#w.projectiles + 1] = {
		id = 9000 + #w.projectiles,
		kind = "snow",
		row = zombie.row,
		x = zombie.x,
		y = zombie.y - 40,
		dmg = dmg or 20,
		slow = Rules.plants.SnowPea.slow,
		freeze_value = 10,
		dir = 1,
	}
	w:update_projectiles(1 / 60)
end

H.section("寒冷")
do
	local w = world()
	local normal = H.spawn(w, "NormalZombie", 2)
	local cold = H.spawn(w, "NormalZombie", 3)
	normal.x, cold.x = 900, 900
	cold.slow_timer = 10
	local n0, c0 = normal.x, cold.x
	H.tick(w, 1.0)
	local nd, cd = n0 - normal.x, c0 - cold.x
	H.check("寒冷移速减半", cd > 0 and math.abs(nd / cd - 2) < 0.15,
		("normal=%.1f cold=%.1f"):format(nd, cd))
end

do
	-- 寒冷同时降低啃咬速度：同一段墙在同一秒内掉的 HP 应该约一半。
	local function bite(slow)
		local w = world()
		local plant = H.plant(w, "WallNut", 1, 2)
		local zombie = H.spawn(w, "NormalZombie", 2)
		zombie.x = plant.x + 20
		if slow then
			zombie.slow_timer = 10
		end
		local hp0 = plant.hp
		H.tick(w, 1.0)
		return hp0 - plant.hp
	end
	local normal = bite(false)
	local cold = bite(true)
	H.check("寒冷啃咬速度减半", cold > 0 and math.abs(normal / cold - 2) < 0.15,
		("normal=%.1f cold=%.1f"):format(normal, cold))
end

do
	-- 真链路：射手自己生成的冰豆必须带上冻结值，而不是只有手工弹道有效。
	local w = world({ "SnowPea" })
	H.plant(w, "SnowPea", 1, 3)
	local zombie = H.spawn(w, "ConeZombie", 3)
	H.tick(w, 20.0)
	H.check("实战冰豆触发过冻结", (zombie.freeze_cap or 100) > 100,
		("cap=%s value=%s"):format(tostring(zombie.freeze_cap), tostring(zombie.freeze_value)))
end

H.section("冻结值")
do
	local w = world({ "IceShroom" })
	local car = H.spawn(w, "DriverZombie", 3)
	car.x = w.board:col_center(8)
	snow_hit(w, car)
	local ice = H.plant(w, "IceShroom", 2, 3)
	w:trigger_instant(ice, Rules.plants.IceShroom)
	H.check("雪橇车受到冰系伤害，免疫寒冷和冻结", car.hp < car.max_hp and not car.cold
		and car.slow_timer == 0 and car.freeze_timer == 0 and car.freeze_value == 0)
end

do
	local w = world()
	local zombie = H.spawn(w, "Gargantuar", 3)
	zombie.x = 700
	snow_hit(w, zombie)
	H.check("冰豆施加 10s 寒冷", (zombie.slow_timer or 0) > 9,
		tostring(zombie.slow_timer))
	H.check("冰豆点亮寒冷标记", zombie.cold == true)
	H.eq("首发生成 10 冻结值", zombie.freeze_value, 10)
	H.eq("初始冻结上限 100", zombie.freeze_cap, 100)

	for _ = 2, 10 do
		snow_hit(w, zombie)
	end
	H.check("满 100 触发冻结", (zombie.freeze_timer or 0) > 3.5,
		tostring(zombie.freeze_timer))
	H.eq("触发后冻结值清零", zombie.freeze_value, 0)
	H.eq("冻结上限提升到 200", zombie.freeze_cap, 200)
end

do
	local w = world()
	local zombie = H.spawn(w, "Gargantuar", 3)
	zombie.x = 700
	zombie.freeze_timer = 4
	local hp0 = zombie.hp
	snow_hit(w, zombie)
	H.eq("冻结目标吃 4 倍冰豆伤害", hp0 - zombie.hp, 80)
	snow_hit(w, zombie)
	H.eq("冻结期间不累计冻结值", zombie.freeze_value, 0)
end

do
	-- 非冰豆不吃 4 倍。
	local w = world()
	local zombie = H.spawn(w, "Gargantuar", 3)
	zombie.x = 700
	zombie.freeze_timer = 4
	local hp0 = zombie.hp
	w.projectiles[1] = {
		id = 1, kind = "pea", row = zombie.row, x = zombie.x, y = zombie.y - 40,
		dmg = 20, dir = 1,
	}
	w:update_projectiles(1 / 60)
	H.eq("普通豌豆对冻结目标仍是原伤害", hp0 - zombie.hp, 20)
end

do
	local w = world()
	local zombie = H.spawn(w, "Gargantuar", 3)
	zombie.x = 700
	zombie.freeze_cap = 200
	zombie.freeze_value = 190
	snow_hit(w, zombie)
	H.check("第二次满值触发冻结", (zombie.freeze_timer or 0) > 3.5,
		tostring(zombie.freeze_timer))
	H.eq("上限继续提升到 300", zombie.freeze_cap, 300)

	zombie.freeze_timer = 0
	zombie.freeze_value = 390
	zombie.freeze_cap = 400
	snow_hit(w, zombie)
	H.check("400 上限仍可触发冻结", (zombie.freeze_timer or 0) > 3.5,
		tostring(zombie.freeze_timer))
	H.eq("冻结上限不超过 400", zombie.freeze_cap, 400)
end

do
	local w = world()
	local zombie = H.spawn(w, "NormalZombie", 3)
	zombie.slow_timer = 10
	zombie.freeze_timer = 2
	H.tick(w, 1.0)
	H.check("冻结期间寒冷计时不流失", (zombie.slow_timer or 0) > 9.9,
		tostring(zombie.slow_timer))
end

H.finish()
