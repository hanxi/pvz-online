-- 寒冰子弹的状态机制：0 级寒冷（10s、移速/攻速减半）、冻结值（10/发，满 100 冻 4s、
-- 上限逐次 +100 最高 1000）、冰豆对冻结目标 4 倍伤害。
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
	cold.bite_speed, cold.fast_walk = normal.bite_speed, normal.fast_walk
	normal.x, cold.x = 900, 900
	cold.slow_timer = 10
	-- 相同步态速度减半后，两秒应走完常速一秒的片段，并交给物理步结算。
	H.tick(w, 1.0)
	w:step_zombie_physics(0.02)
	local normal_one_second = normal.x
	H.tick(w, 1.0)
	w:step_zombie_physics(0.02)
	H.check("寒冷移速减半", normal_one_second < 900 and math.abs(normal_one_second - cold.x) < 1e-6,
		("normal=%.3f cold=%.3f"):format(normal_one_second, cold.x))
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
	local w = world({ "IceShroom", "Jalapeno", "Magnetshroom" })
	local tall = H.spawn(w, "TallIceNutZombie", 3)
	local normal = H.spawn(w, "NormalZombie", 2)
	tall.x = w.board:col_center(8)
	for _ = 1, 10 do
		snow_hit(w, tall)
	end
	H.check("寒冰高坚果僵尸承受冰豆伤害，阻挡普通寒冷和冻结",
		tall.armor_hp == 2000 and not tall.cold and tall.slow_timer == 0
		and tall.freeze_timer == 0 and tall.freeze_value == 0 and tall.freeze_cap == 200)

	local hp = tall.hp
	local magnet = H.plant(w, "Magnetshroom", 7, 3)
	w:update_plant_tags(magnet, Rules.plants.Magnetshroom, 1 / 60)
	H.check("寒冰高坚果僵尸的防具无磁性", tall.hp == hp and tall.armor_hp == 2000 and not magnet.magnet_item)
	local ice = H.plant(w, "IceShroom", 2, 3)
	w:trigger_instant(ice, Rules.plants.IceShroom)
	H.check("寒冰菇跳过寒冰高坚果僵尸，普通僵尸承伤并冻结",
		tall.hp == hp and tall.freeze_timer == 0 and normal.hp == 250 and normal.freeze_timer == 4)

	local pepper = H.plant(w, "Jalapeno", 2, 3)
	w:trigger_instant(pepper, Rules.plants.Jalapeno)
	H.check("火爆辣椒按寒冰高坚果僵尸满韧性的三分之一破甲",
		hp - tall.hp == 823 and tall.armor_hp == 1177 and tall.hp - tall.armor_hp == 270)
	snow_hit(w, tall, tall.armor_hp)
	snow_hit(w, tall)
	H.check("寒冰高坚果僵尸破甲后仍抵抗普通寒冷",
		tall.hp == 250 and tall.armor_hp == 0 and not tall.cold and tall.freeze_timer == 0)
end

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

	for _ = 2, 9 do
		snow_hit(w, zombie)
	end
	local hp = zombie.hp
	snow_hit(w, zombie)
	H.eq("达到冻结阈值的同一发冰豆造成 4 倍伤害", hp - zombie.hp, 80)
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
	zombie.freeze_value = 90
	local hp0 = zombie.hp
	snow_hit(w, zombie)
	H.eq("冻结目标吃 4 倍冰豆伤害", hp0 - zombie.hp, 80)
	snow_hit(w, zombie)
	H.eq("冻结期间仍累计冻结值", zombie.freeze_value, 110)
	H.eq("冻结期间达到阈值不会提升上限", zombie.freeze_cap, 100)
	H.tick(w, 4)
	H.eq("冻结自然结束", zombie.freeze_timer, 0)
	H.eq("自然解冻时清除冻结值", zombie.freeze_value, 0)
	snow_hit(w, zombie)
	H.eq("解冻后从零开始累计", zombie.freeze_value, 10)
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
	local function target()
		local w = H.world { scene = "Night", deck = { "ScaredyHypno" } }
		H.plant(w, "ScaredyHypno", 2, 3)
		local zombie = H.spawn(w, "NormalZombie", 3)
		zombie.x = w.board:col_center(5)
		zombie.hp = 20
		return w, zombie
	end
	local w_hot, hot = target()
	hot.red_heat = true
	H.tick(w_hot, 2.5)
	H.check("魅惑弹改变阵营并解除红温", hot.charmed and not hot.red_heat)

	local w_frozen, frozen = target()
	frozen.freeze_timer, frozen.slow_timer, frozen.freeze_value = 4, 10, 10
	frozen.cold = true
	H.tick(w_frozen, 2.5)
	H.check("魅惑弹改变阵营后保留寒冷、冻结和冻结值",
		frozen.charmed and frozen.cold and frozen.slow_timer > 0
		and frozen.freeze_timer > 0 and frozen.freeze_value == 10)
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
	H.eq("达到 400 后下一次冻结阈值为 500", zombie.freeze_cap, 500)

	zombie.freeze_timer = 0
	zombie.freeze_value = 990
	zombie.freeze_cap = 1000
	snow_hit(w, zombie)
	H.check("1000 阈值可以触发冻结，后续阈值仍为 1000",
		zombie.freeze_timer > 3.5 and zombie.freeze_cap == 1000 and zombie.freeze_value == 0)
end

H.section("叠加控制计时")
do
	local w = H.world { scene = "Night", deck = { "IceShroom" } }
	local mushroom = H.plant(w, "IceShroom", 2, 3)
	local ordinary = H.spawn(w, "NormalZombie", 2)
	local chilled = H.spawn(w, "NormalZombie", 3)
	local frozen = H.spawn(w, "NormalZombie", 4)
	chilled.slow_timer, chilled.cold = 15, true
	frozen.freeze_timer, frozen.slow_timer, frozen.cold = 6, 16, true
	w:trigger_instant(mushroom, Rules.plants.IceShroom)
	H.eq("寒冰菇施加 4 秒冻结", ordinary.freeze_timer, 4)
	H.eq("寒冰菇在冻结时一并施加 14 秒寒冷", ordinary.slow_timer, 14)
	H.eq("寒冰菇保留剩余 15 秒的寒冷", chilled.slow_timer, 15)
	H.check("再次冻结保留较长的冻结与寒冷",
		frozen.freeze_timer == 6 and frozen.slow_timer == 16)

	H.tick(w, 4)
	H.eq("冻结经过 4 秒自然结束", ordinary.freeze_timer, 0)
	H.near("普通目标解冻时仍有 10 秒寒冷", ordinary.slow_timer, 10)
	H.near("已有较长寒冷的目标解冻时剩余 11 秒", chilled.slow_timer, 11)
	H.near("较长冻结继续剩余 2 秒", frozen.freeze_timer, 2)
	H.near("较长冻结期间寒冷也经过 4 秒", frozen.slow_timer, 12)
end

do
	local w = world()
	local zombie = H.spawn(w, "NormalZombie", 3)
	zombie.slow_timer, zombie.cold = 1, true
	w:damage_lob_target({ kind = "butter", dmg = 40 }, zombie)
	H.eq("黄油命中时定身 4 秒", zombie.butter_timer, 4)
	local x = zombie.x
	H.tick(w, 1)
	H.near("寒冷耗尽时黄油还剩 3 秒", zombie.butter_timer, 3)
	H.check("黄油定身期间寒冷会结束", zombie.slow_timer == 0 and not zombie.cold)
	H.eq("寒冷结束后黄油仍使目标保持定身", zombie.x, x)
end

H.section("寒冰蘑菇")
do
	local w = H.world { scene = "Night", deck = { "IceFumeShroom" } }
	local shroom = H.plant(w, "IceFumeShroom", 3, 3)
	local near = H.spawn(w, "DoorZombie", 3)
	local far = H.spawn(w, "NormalZombie", 3)
	near.x, far.x = shroom.x + 4.5 * w.board.cw, shroom.x + 5.3 * w.board.cw
	w:fire_projectile(shroom, Rules.plants.IceFumeShroom)
	H.check("寒冰大喷菇在五格范围贯穿铁门并施加寒冷与 5 点冻结值",
		near.armor2_hp < near.max_hp - 270 and near.hp - near.armor2_hp < 270
		and near.slow_timer > 0 and near.freeze_value == 5)
	H.check("超过 700 像素的敌人不受寒冰喷吐", far.hp == far.max_hp and far.freeze_value == 0)
end

do
	local w = H.world { scene = "Night", deck = { "IceScaredyShroom" } }
	local shroom = H.plant(w, "IceScaredyShroom", 3, 3)
	local near = H.spawn(w, "NormalZombie", 4)
	local far = H.spawn(w, "NormalZombie", 5)
	near.x, far.x = shroom.x + w.board.cw * 0.75, shroom.x + w.board.cw * 0.75
	H.tick(w, 1 / 60)
	H.check("寒冰胆小菇受惊时冻结相邻行的近敌并扣 20 韧性",
		shroom.anim == "scaredidle" and near.freeze_timer > 3.9 and near.hp == near.max_hp - 20
		and far.hp == far.max_hp and far.freeze_timer == 0)
	H.tick(w, 0.5)
	H.check("维持缩头期间不反复冰冻或伤害", near.hp == near.max_hp - 20 and near.freeze_timer < 3.6)
end

H.section("松炉融冰")
do
	local w = world({ "SuperFurnace" })
	local inner = w:place_preplant { id = "PeaShooter", col = 4, row = 3 }
	inner.hp = 170
	w:freeze_plant(inner)
	w:freeze_plant(w:place_preplant { id = "PeaShooter", col = 5, row = 4 })
	w:freeze_plant(w:place_preplant { id = "PeaShooter", col = 6, row = 3 })
	local furnace = H.plant(w, "SuperFurnace", 4, 3)
	H.tick(w, 179 / 60)
	H.eq("超级小松炉的首轮融冰在满三秒时发生", w.plant_ice[403].hp, 2000)
	H.tick(w, 1 / 60)
	H.eq("超级小松炉首轮扣除冰块最大韧性的四分之一加一", w.plant_ice[403].hp, 1499)
	H.eq("范围包含相邻行列的斜角冰块", w.plant_ice[504].hp, 1499)
	H.eq("三乘三外的冰块不受融冰", w.plant_ice[603].hp, 2000)
	w:damage_plant_ice(w.plant_ice[504], 1600, true)
	H.check("敌方击碎受保护冰块时还原植物",
		not w.plant_ice[504] and w:plant_at(5, 4) and #w.zombies == 0)
	H.tick(w, 9)
	H.check("第四轮融冰在原空中层下面还原韧性",
		not w.plant_ice[403] and w:plant_at(4, 3) == furnace and furnace.on
		and furnace.on.kind == "PeaShooter" and furnace.on.hp == 170 and furnace.on.occupant == furnace)
	w:damage_plant_ice(w.plant_ice[603], 2000, true)
	H.check("范围外敌方击碎冰块仍会召唤僵尸", #w.zombies == 1 and not w:plant_at(6, 3))
end

do
	local w = H.world { scene = "Night", deck = { "PineFurnace" } }
	w:freeze_plant(w:place_preplant { id = "PeaShooter", col = 4, row = 3 })
	w:freeze_plant(w:place_preplant { id = "PeaShooter", col = 5, row = 3 })
	H.plant(w, "PineFurnace", 4, 3)
	H.tick(w, 3)
	H.check("普通小松炉只融同格冰并在该格掉落 25 阳光",
		w.plant_ice[403].hp == 1499 and w.plant_ice[503].hp == 2000
		and #w.suns == 1 and w.suns[1].value == 25
		and math.abs(w.suns[1].x - w.board:col_center(4)) < w.board.cw / 2)
	w.fertilizer_stock = 1
	H.check("施肥把正在等待的松炉融冰周期缩到半秒", w:fertilize(4, 3) and w.fertilizer_stock == 0)
	H.tick(w, 29 / 60)
	H.eq("半秒前没有额外融冰", w.plant_ice[403].hp, 1499)
	H.tick(w, 1 / 60)
	H.eq("施肥后的融冰仍从最大韧性计算", w.plant_ice[403].hp, 998)
end

H.section("超级小松炉治疗")
do
	local w = world({ "SuperFurnace" })
	local a = w:place_preplant { id = "PeaShooter", col = 3, row = 2 }
	local b = w:place_preplant { id = "PeaShooter", col = 4, row = 4 }
	local outside = w:place_preplant { id = "PeaShooter", col = 6, row = 3 }
	a.hp, b.hp, outside.hp = 100, 140, 120
	H.plant(w, "SuperFurnace", 4, 3)
	H.tick(w, 74 / 60)
	H.check("雪莲精华落地前仍不治疗", a.hp == 100 and b.hp == 140 and outside.hp == 120)
	H.tick(w, 1 / 60)
	H.check("一次治疗给范围内各株恢复 50 韧性", a.hp == 150 and b.hp == 190 and outside.hp == 120)
	H.tick(w, 899 / 60)
	H.check("融冰循环不会提前触发下一次治疗", a.hp == 150 and b.hp == 190)
	H.tick(w, 1 / 60)
	H.check("相邻两次治疗间隔 15 秒", a.hp == 200 and b.hp == 240)
end

H.section("莲花云杉蓄能")
do
	local w = H.world { scene = "Night", deck = { "LotusSpruce", "SuperFurnace" } }
	local lotus = H.plant(w, "LotusSpruce", 3, 3)
	local outside = w:place_preplant { id = "LotusSpruce", col = 1, row = 3 }
	local target = w:place_preplant { id = "PeaShooter", col = 2, row = 2 }
	target.hp = 100
	H.plant(w, "SuperFurnace", 4, 4)
	H.tick(w, 3)
	H.check("莲花云杉可种植并留场，相邻斜格的松炉按 3 秒提供 1 层",
		w:plant_at(3, 3) == lotus and lotus.lotus_charge == 1)
	H.check("第 1 层不会苏醒，松炉范围外没有获得蓄能",
		not lotus.lotus_awake and not outside.lotus_charge and target.hp == 100)
	H.tick(w, 9 - 1 / 60)
	H.check("自身满 10 秒加 1 层，达到 5 层前不治疗", lotus.lotus_charge == 4 and target.hp == 100)
	H.tick(w, 1 / 60)
	H.check("第 5 层苏醒，立即消耗 1 层给范围内各株治疗 50",
		lotus.lotus_awake and lotus.lotus_charge == 4 and target.hp == 150)
	H.tick(w, 1.5 - 1 / 60)
	H.check("苏醒后每秒治疗一次，出弹前无莲花弹", target.hp == 200 and #w.projectiles == 0)
	H.tick(w, 1 / 60)
	local shot = w.projectiles[1]
	H.check("在第 90 帧释放 100 伤害并以每秒 12 Unity 单位飞行的莲花弹",
		shot and shot.kind == "lotus_spruce" and shot.dmg == 100
		and math.abs(shot.flat_speed / w.board.cw * 1.35 - 12) < 1e-9)
	local normal = H.spawn(w, "NormalZombie", 3)
	local deep_cold = H.spawn(w, "SnowDrownZombie", 4)
	local door = H.spawn(w, "DoorZombie", 2)
	local far = H.spawn(w, "NormalZombie", 5)
	normal.x, deep_cold.x, far.x = w.board:col_center(5), w.board:col_center(5), w.board:col_center(5)
	door.x = normal.x
	local door_armor, door_body = door.armor2_hp, door.hp - door.armor_hp
	w:update_projectiles(0.5)
	H.check("莲花弹一次命中造成本排和相邻排相同伤害，并施加 15 秒寒冷和 4 秒冻结",
		normal.hp == normal.max_hp - 100 and deep_cold.hp == deep_cold.max_hp - 100
		and normal.slow_timer == 15 and deep_cold.slow_timer == 15
		and normal.freeze_timer == 4 and deep_cold.freeze_timer == 4 and far.hp == far.max_hp)
	H.check("莲花弹对二类防具和后方血池分别造成 100 伤害",
		door.armor2_hp == door_armor - 100 and door.hp - door.armor_hp == door_body - 100)
	H.tick(w, 3.5)
	H.check("蓄能耗尽回到休眠，松炉的额外蓄能多维持一次治疗",
		not lotus.lotus_awake and lotus.lotus_charge == 0 and target.hp == target.max_hp)
end

do
	local w = world({ "LotusSpruce" })
	local lotus = H.plant(w, "LotusSpruce", 3, 3)
	w.fertilizer_stock = 1
	H.check("满韧性莲花云杉也可以用肥料缩短自身蓄能倒计时",
		w:fertilize(3, 3) and w.fertilizer_stock == 0)
	H.tick(w, 29 / 60)
	H.check("施肥后等待半秒才得到一层蓄能", not lotus.lotus_charge)
	H.tick(w, 1 / 60)
	H.check("完成施肥缩短的蓄能后恢复十秒周期",
		lotus.lotus_charge == 1 and lotus.lotus_charge_left == 10 and not lotus.lotus_awake)
end

H.section("雪枪僵尸的白雪球")
do
	local w = world()
	local front = w:place_preplant { id = "PeaShooter", col = 5, row = 3 }
	local rear = w:place_preplant { id = "WallNut", col = 2, row = 3 }
	local neighbour = w:place_preplant { id = "SunFlower", col = 4, row = 2 }
	local lotus = w:place_preplant { id = "LotusSpruce", col = 5, row = 2 }
	local outside = w:place_preplant { id = "PeaShooter", col = 5, row = 5 }
	local gun = H.spawn(w, "SnowGunZombie", 3)
	gun.x = w.board:col_center(8)
	for _ = 1, 39 do w:update_zombies(1 / 60) end
	H.eq("雪枪首轮先等半秒，再等十帧出弹", #w.projectiles, 0)
	w:update_zombies(1 / 60)
	local shot = w.projectiles[1]
	H.check("射出 20 伤害白雪球，初始纵向速度为零并向枪口前方飞行",
		shot and shot.kind == "snowball" and shot.dmg == 20 and shot.vy == 0 and shot.vx < 0)
	w:update_projectiles(1)
	H.check("先命中枪口前最近的植物，直击扣 20，范围内其余植物不掉血",
		front.hp == front.max_hp - 20 and rear.hp == rear.max_hp
		and neighbour.hp == neighbour.max_hp and lotus.hp == lotus.max_hp)
	H.check("攻击冻结覆盖斜邻格，莲花云杉充能，隔两行的植物不受影响",
		front.snow_frozen_left == 5 and neighbour.snow_frozen_left == 5
		and lotus.lotus_charge == 1 and not lotus.snow_frozen_left and not outside.snow_frozen_left)
	local wait = front.timer
	w:update_plants(1 / 60)
	H.check("攻击冻结暂停植物的主动攻击计时", front.timer == wait)
	w:update_plants(299 / 60)
	H.check("五秒到期才恢复攻击更新", front.timer == wait and not front.snow_frozen_left)
	w:update_plants(1 / 60)
	H.check("解冻后从保留的攻击计时继续", front.timer < wait)
end

do
	local w = world()
	local target = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	w:place_preplant { id = "SuperFurnace", col = 4, row = 2 }
	local torch = w:place_preplant { id = "TorchWood", col = 6, row = 3 }
	w:hit_snowball_plant({ dmg = 20 }, target)
	H.check("松炉覆盖将攻击冻结压到四分之一，火炬树桩保持免疫",
		target.snow_frozen_left == 1.25 and not torch.snow_frozen_left)
	local ally = H.spawn(w, "SnowDrownZombie", 2)
	ally.charmed, ally.freeze_value = true, 80
	w:hit_snowball_zombie({ dmg = 20 }, ally)
	H.check("雪球对魅惑雪叉僵尸扣 20，等级 1 的 20 冻结值可触发四秒冻结",
		ally.hp == ally.max_hp - 20 and ally.freeze_timer == 4 and ally.freeze_value == 0 and ally.freeze_cap == 200)
end

do
	local w = world()
	local target = w:place_preplant { id = "PuffChomper", col = 5, row = 3 }
	local neighbour = w:place_preplant { id = "SunFlower", col = 5, row = 2 }
	w:hit_snowball_plant({ dmg = 20 }, target)
	H.check("直接打到小嘴菇只扣它的韧性，省去整次范围攻击冻结",
		target.hp == target.max_hp - 20 and not target.snow_frozen_left and not neighbour.snow_frozen_left)
end

do
	local w = H.world { scene = "Roof" }
	local board = w.board
	local uy = board.ch / board:unity_row_height()
	local ground = board:row_bottom(3) - 0.5 * uy
	local shot = { kind = "snowball", row = 3, dmg = 20,
		x = board:col_center(4), y = ground - 0.002 * uy, vx = 0, vy = 0 }
	w.projectiles[1] = shot
	local start = shot.y
	w:update_projectiles(0.01)
	H.eq("棋盘物理步尚未到达时白雪球留在原高度", shot.y, start)
	w:update_projectiles(0.01)
	H.check("白雪球在物理步末越过屋顶落地线", #w.projectiles == 1 and shot.y > ground)
	H.near("白雪球先把重力累加到速度，再推进一物理步", (shot.y - start) / uy, 0.003924)
	local end_y = shot.y
	w:update_projectiles(0.02)
	H.check("白雪球下一物理步按实际高度落地", #w.projectiles == 0 and shot.y == end_y)
end

for _, scrape in ipairs({ true, false }) do
	local w = H.world { scene = "Roof" }
	local board, spec = w.board, Rules.snow_gun
	local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
	local target = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local neighbor = w:place_preplant { id = "SunFlower", col = 3, row = 2 }
	local cx, cy, hw, hh = w:plant_collision_box(target)
	local left = cx - hw - spec.box[1] * ux / 2
	local top = cy - hh + (spec.box[3] - spec.box[2] / 2) * uy
	local x = scrape and left - 0.03 * ux or cx
	local y = scrape and top + 0.05 * uy or top - 0.02 * uy
	local vx, vy = scrape and 4 or -2, scrape and -4 or 2
	local shot = { kind = "snowball", row = 3, dmg = 20, x = x, y = y - board:physics_y(x, 0),
		vx = vx * ux, vy = (vy - spec.gravity * 0.02) * uy }
	w.projectiles[1] = shot
	w:update_projectiles(0.02)
	if scrape then
		H.check("白雪球在两个物理采样点之间擦过坚果边角时继续飞行",
			w.projectiles[1] == shot and target.hp == target.max_hp and not neighbor.snow_frozen_left)
	else
		H.check("白雪球与坚果实际重叠才扣韧性并冻结相邻格", #w.projectiles == 0
			and target.hp == target.max_hp - 20 and neighbor.hp == neighbor.max_hp and neighbor.snow_frozen_left == 5)
		H.near("白雪球直击使用物理步结束时的横向位置", shot.x, x - 0.04 * ux)
		H.near("白雪球直击使用物理步结束时的实际高度",
			board:physics_y(shot.x, shot.y), top + 0.02 * uy)
	end
end

for _, case in ipairs({
	{ scene = "Roof", kind = "DoorZombie", label = "屋顶被击飞的魅惑铁门" },
	{ scene = "Pool", kind = "SnorkleZombie", label = "水下的魅惑潜水僵尸" },
}) do
	local w = H.world { scene = case.scene }
	local board = w.board
	local target = H.spawn(w, case.kind, 3)
	target.x, target.charmed = board:col_center(5), true
	if case.scene == "Roof" then
		target.squash_launch_height, target.squash_launch_vy = 0.7, 2
	end
	local cx, cy = w:zombie_collision_box(target)
	local uy = board.ch / board:unity_row_height()
	local y = case.scene == "Pool" and board:row_bottom(3) - 0.52 * uy or cy
	local armor, body = target.armor2_hp, target.hp - target.armor_hp
	w.projectiles[1] = { kind = "snowball", row = 3, dmg = 20,
		x = cx, y = y - board:physics_y(cx, 0), vx = 0, vy = -Rules.snow_gun.gravity * uy * 0.02 }
	w:update_projectiles(0.02)
	H.check("白雪球用投掷碰撞框击中" .. case.label, #w.projectiles == 0
		and target.hp - target.armor_hp == body - 20 and target.armor2_hp == math.max(0, armor - 20)
		and target.freeze_value == 20 and target.slow_timer == 10)
end

do
	local w = world()
	local gun = H.spawn(w, "SnowGunZombie", 2)
	for frame = 1, 339 do
		gun.x = w.board:col_center(8)
		w:update_zombies(1 / 60)
		if frame == 30 then w:place_preplant { id = "WallNut", col = 5, row = 2 } end
	end
	H.eq("首轮找不到目标也会重设五秒倒计时", #w.projectiles, 0)
	gun.x = w.board:col_center(8)
	w:update_zombies(1 / 60)
	H.check("次轮起手仍等待十帧出弹", w.projectiles[1] and w.projectiles[1].kind == "snowball")
end

do
	local w = world()
	local old = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	local next_target = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local gun = H.spawn(w, "SnowGunZombie", 3)
	gun.x = w.board:col_center(8)
	for _ = 1, 35 do w:update_zombies(1 / 60) end
	w:remove_plant(old, "shovel")
	for _ = 1, 5 do w:update_zombies(1 / 60) end
	w:update_projectiles(1)
	H.check("起手期间移除瞄点后改射仍在场的较远植物", next_target.hp == next_target.max_hp - 20)
end

do
	local w = world()
	local front = w:place_preplant { id = "PeaShooter", col = 5, row = 3 }
	local gun = H.spawn(w, "SnowGunZombie", 3)
	gun.x = front.x
	w:update_zombies(1 / 60)
	H.check("雪枪走过已经在枪口后方的植物，不转为啃咬", gun.x < front.x and front.hp == front.max_hp)
	snow_hit(w, gun)
	H.check("雪枪僵尸抵抗普通冰豆的等级 0 寒冷", gun.slow_timer == 0)
end

H.section("小雪兽与小沙兽")
do
	local w = world()
	w.rng = function() return 1 end
	local snow = H.spawn(w, "MiniSnowMonster", 2)
	snow.x = w.board:col_center(7)
	local start_x = snow.x
	w:update_zombies(1)
	H.near("翻滚以预制体步幅和初始最低速度移动", (start_x - snow.x) / w.board.cw, 1.53407, 1e-5)
	snow_hit(w, snow)
	H.eq("受击抽到第一种结果时免伤", snow.hp, 300)
	w.rng = function() return 2 end
	snow_hit(w, snow, 250)
	H.check("其他结果扣除本体韧性，低于三分之一仍继续翻滚并抵抗等级 0 寒冷",
		snow.hp == 50 and not snow.headless and snow.slow_timer == 0)
	local plant = w:place_preplant { id = "WallNut", col = 3, row = 2 }
	snow.x = plant.x + 20
	w:update_zombies(0.02)
	H.check("翻滚撞上植物扣除当前剩余 50 韧性并立刻死亡",
		plant.hp == plant.max_hp - 50 and snow.state == "die")
end

do
	local w = H.world { scene = "Day", speed_mult = 1.25 }
	w.rng = function(max) return max end
	local sand = H.spawn(w, "MiniSandMonster", 2)
	local start_x = sand.x
	w:update_zombies(1)
	H.near("原始速度上界继续乘关卡速度倍率", (start_x - sand.x) / w.board.cw, 1.53407 * 1.4 * 1.25, 1e-5)
end

do
	local w = world()
	local plant = w:place_preplant { id = "WallNut", col = 4, row = 3 }
	local bamboo = w:place_preplant { id = "Bamboo", col = 6, row = 3 }
	local spike = w:place_preplant { id = "Caltrop", col = 5, row = 3 }
	w.rng = function() return 1 end
	local snow = H.spawn(w, "MiniSnowMonster", 3)
	snow.x = bamboo.x
	for _ = 1, 170 do w:update_zombies(1 / 60) end
	H.check("翻滚越过竹子类和地刺，再撞击同排坚果",
		bamboo.hp == bamboo.max_hp and spike.hp == spike.max_hp
		and plant.hp == plant.max_hp - 300 and snow.state == "die")
end

do
	local w = world()
	w.rng = function() return 2 end
	local snow = H.spawn(w, "MiniSnowMonster", 2)
	local sand = H.spawn(w, "MiniSandMonster", 3)
	for _, z in ipairs({ snow, sand }) do
		z.charmed, z.freeze_value = true, 80
		w:hit_snowball_zombie({ dmg = 20 }, z)
	end
	H.check("等级 1 白雪球可对小雪兽施加寒冷并扣血，但冻结免疫",
		snow.hp == 280 and snow.slow_timer > 0 and snow.freeze_timer == 0)
	H.check("小沙兽仍会承受同一枚白雪球的冻结",
		sand.hp == 280 and sand.slow_timer > 0 and sand.freeze_timer == 4)
	snow.x = w.board:col_center(5)
	local plant = w:place_preplant { id = "WallNut", col = 5, row = 2 }
	local enemy = H.spawn(w, "NormalZombie", 2)
	enemy.x = snow.x + 28
	local hit = enemy.hp
	w:update_zombies(0.02)
	H.check("魅惑后的小雪兽继续翻滚，跳过植物碰撞和近身啃咬",
		enemy.hp == hit and snow.state == "walk" and snow.x > plant.x)
end

do
	local w = world()
	local rolls = 0
	w.rng = function(max)
		if max == 3 then rolls = rolls + 1 end
		return max == 3 and 2 or 1
	end
	local plants = {}
	for col = 3, 6 do
		plants[col] = w:place_preplant { id = "WallNut", row = 3, col = col }
	end
	local sand = H.spawn(w, "MiniSandMonster", 3)
	sand.x = w.board:col_center(7)
	for _ = 1, 180 do w:update_zombies(1 / 60) end
	H.check("小沙兽每株只判一次穿过，前三株满韧性",
		plants[6].hp == plants[6].max_hp and plants[5].hp == plants[5].max_hp
		and plants[4].hp == plants[4].max_hp)
	H.check("第四次碰撞仍抽样，机会用尽后扣 300 并退场",
		rolls == 4 and plants[3].hp == plants[3].max_hp - 300 and sand.state == "die")
end

do
	local w = world()
	w.rng = function() return 1 end
	local plant = w:place_preplant { id = "WallNut", col = 4, row = 3 }
	local sand = H.spawn(w, "MiniSandMonster", 3)
	sand.x = plant.x + 20
	w:update_zombies(1 / 60)
	H.check("物理步尚未到时，碰撞暂不结算", sand.state == "walk" and plant.hp == plant.max_hp)
	w:update_zombies(1 / 60)
	H.check("首次穿过判定失败会立即撞击，剩余机会无效",
		sand.state == "die" and plant.hp == plant.max_hp - 300)
end

do
	local w = world()
	w.rng = function() return 1 end
	local sand = H.spawn(w, "MiniSandMonster", 2)
	sand.x = w.board:col_center(4)
	w:jalapeno_fire(2, sand.x, "Jalapeno", 1800)
	H.eq("足量火线触发直接灰烬死亡", sand.state, "die")
end

H.finish()
