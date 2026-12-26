-- 弹道族回归：直线/三行/五向/分裂/喷菇/抛物线/地刺/追踪/玉米炮/防空。
package.path = "./?.lua;" .. package.path

local H = require "tests.lib.harness"
local Rules = require "src.battle.rules"

local function world(deck)
	return H.world({ scene = "Day", deck = deck or {} })
end

local function night(deck)
	return H.world({ scene = "Night", deck = deck or {} })
end

local function z(w, kind, row, col)
	local zombie = H.spawn(w, kind, row)
	zombie.x = w.board:col_center(col)
	return zombie
end

local function hp_lost(zombie)
	return zombie.max_hp - zombie.hp
end

H.section("火红莲吸弹与肥料")
do
	local level = H.level { scene = "Night", deck = { "EndoFlame", "WallNut" } }
	level.adventure = true
	local w = require("src.battle.world").new(level)
	H.check("火红莲可通过冒险卡槽种植", w:plant(4, 3, "EndoFlame"))
	local flame = assert(w:plant_at(4, 3))
	local unit = w.board.ch / w.board:unity_row_height()
	local center_y = flame.y - 0.4 * unit
	local function add(kind, offset, properties)
		local shot = { kind = kind, x = flame.x + offset * w.board.cw / 1.35,
			y = center_y, row = 3, dmg = 1 }
		for key, value in pairs(properties or {}) do shot[key] = value end
		w.projectiles[#w.projectiles + 1] = shot
	end
	add("pea", 0.9)
	add("zpea", -0.1, { zombie_bullet = true, dir = -1, row = 2 })
	add("gold_bomb", 0)
	add("pea", 1.1)
	w:update_plants(1 / 60)
	H.eq("两种阵营的弹都能被吸收，圆外与无碰撞体的弹保留", #w.projectiles, 2)
	H.check("两发各产 25 阳光并从火红莲旁弹出", #w.suns == 2 and w.suns[1].value == 25
		and w.suns[2].value == 25 and w.suns[1].auto_scale and w.suns[1].vy < 0)
	H.eq("吸收子弹不减少火红莲的韧性", flame.hp, 300)
	for _ = 1, 3 do add("pea", 0) end
	w:update_plants(1 / 60)
	H.check("吸收五发后仍能被攻击", w:plant_at(4, 3) == flame and #w.suns == 5)
	add("pea", 0)
	w:update_plants(1 / 60)
	H.check("第六发同样出光并掉落一袋可拾取的肥料",
		w:plant_at(4, 3) == nil and #w.suns == 6 and #w.equipment == 1
		and w.equipment[1].kind == "fertilizer")
	local part = w.equipment[1]
	local nut = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	nut.hp = 250
	H.check("未解锁顶栏肥料时也能捡取并施肥",
		part and not w.fertilizer_stock and w:pick_equipment(part.id, 1) and w:use_equipment(5, 3, 1))
	H.check("施肥复用坚果升级并消耗手持道具", w:plant_at(5, 3).kind == "TallNut"
		and #w.equipment == 0 and not w.held_equipment[1])

	flame = w:place_preplant { id = "EndoFlame", col = 4, row = 3 }
	local zombie = z(w, "NormalZombie", 3, 5)
	w:remove_plant(flame, "shovel")
	w:remove_plant(flame, "shovel")
	H.check("铲除只掉一袋肥料，相邻僵尸不受伤", #w.equipment == 1 and hp_lost(zombie) == 0)
	part = w.equipment[1]
	w:update_bowling(29.9)
	H.check("肥料在落地计时结束之前仍可拾取", part and w:pick_equipment(part.id, 1))
	w:update_bowling(1)
	H.check("手持肥料暂停消失计时", part and w.held_equipment[1] == part and part.life > 0)
	w:drop_equipment(1)
	w:update_bowling(0.2)
	H.eq("剩余落地时间耗尽后肥料消失", #w.equipment, 0)
end

H.section("套娃脱甲")
do
	local w = world()
	local target = z(w, "DollDiamond", 3, 6)
	local id, x = target.id, target.x
	target.wave = 2
	for _, expected in ipairs({ "DollGold", "DollSilver", "ConeZombie" }) do
		w.projectiles[1] = { kind = "pea", row = 3, x = x - 16, y = target.y - 40, dmg = target.armor_hp }
		w:update_projectiles(1 / 60)
		H.check("脱甲换成 " .. expected, target.kind == expected and target.hp == Rules.zombies[expected].hp)
		H.check("换形保持位置和所属波次", #w.zombies == 1 and target.id == id and target.x == x
			and target.wave == 2 and w.stats.killed == 0)
	end
	local lethal = z(w, "DollDiamond", 4, 6)
	w.projectiles[1] = { kind = "pea", row = 4, x = lethal.x - 16, y = lethal.y - 40, dmg = lethal.hp }
	w:update_projectiles(1 / 60)
	H.check("致死伤害不生成下一层套娃", lethal.state == "die" and lethal.kind == "DollDiamond"
		and #w.zombies == 2 and w.stats.killed == 1)
end

H.section("植物僵尸攻击类型")
do
	for _, kind in ipairs({ "BucketNutZombie", "CherryNutZombie", "IronPeaZombie" }) do
		local w = world({ "SunFlower" })
		H.plant(w, "SunFlower", 2, 3)
		local zombie = z(w, kind, 3, 9)
		H.tick(w, 2)
		local shot = w.projectiles[1]
		H.eq(kind .. " 的开火行为", shot ~= nil, kind == "IronPeaZombie")
		if kind == "IronPeaZombie" then
			H.check("铁桶豌豆发射 80 伤害并以 1.5 秒重新起手", shot and shot.owner == zombie
				and shot.dmg == 80 and Rules.zombies.IronPeaZombie.interval == 1.5)
		end
	end
end

for _, kind in ipairs({ "PeaShooterZombie", "IronPeaZombie", "IronPeaDoorZombie", "CherryPaperZombie" }) do
	local w = world({ "WallNut" })
	local wall = H.plant(w, "WallNut", 2, 3)
	-- 在第二轮离手时点之后才让前一发碰到靶子，避免命中帧掩盖出弹计数。
	local shooter = z(w, kind, 3, 7)
	if kind == "CherryPaperZombie" then shooter.paper_angry = true end
	local release_frames = ({ IronPeaDoorZombie = 30, CherryPaperZombie = 14 })[kind] or 20
	local body = (shooter.body_max_hp + 2) // 3
	w:damage_lob_target({ kind = "cabbage", dmg = shooter.hp - shooter.armor2_hp - body }, shooter)
	shooter.shoot_timer = 0
	H.tick(w, (release_frames + 1) / 60)
	local shot = w.projectiles[1]
	H.check(kind .. " 在本体不低于阈值时仍可发射", not shooter.headless and shot and shot.owner == shooter)
	shooter.shoot_timer = 0
	H.tick_once(w)
	w:damage_lob_target({ kind = "cabbage", dmg = 1 }, shooter)
	H.tick(w, release_frames / 60)
	H.check(kind .. " 进入濒死后的出弹时点不生成第二发", shooter.headless and shooter.state ~= "die"
		and #w.projectiles == 1 and w.projectiles[1] == shot and not H.has_event(w, "zombie_shoot"))
	for _ = 1, 180 do w:update_projectiles(1 / 60) end
	local plant_damage = kind == "CherryPaperZombie" and 1000 or shot and shot.dmg
	H.check(kind .. " 掉头前发出的子弹仍能击中植物", #w.projectiles == 0 and shot
		and wall.hp == wall.max_hp - plant_damage)
end

H.section("武装铁桶豌豆僵尸")
do
	local w = night { "WallNut", "Magnetshroom" }
	local nut = H.plant(w, "WallNut", 2, 3)
	local zombie = z(w, "IronPeaDoorZombie", 3, 8)
	zombie.bite_speed = 1
	local unit = w.board.cw / 1.35
	local start = zombie.x
	H.near("武装射手入场首次起手计时固定为半秒", zombie.shoot_timer, 0.5)
	for _ = 1, 30 do w:update_zombies(1 / 60) end
	H.check("首次计时结束后起手，当前帧仍无弹丸",
		zombie.shoot_windup == 0.5 and #w.projectiles == 0)
	H.near("持门步态每秒按走路片段移动", (start - zombie.x) / w.board.cw, 0.152657006 / 2)
	for _ = 1, 29 do w:update_zombies(1 / 60) end
	H.eq("起手后的第 29 步尚未发射", #w.projectiles, 0)
	local origin = zombie.x
	w:update_zombies(1 / 60)
	local shot = w.projectiles[1]
	H.check("第 30 步向左发射 80 伤害铁豆", shot and shot.owner == zombie and shot.dir == -1
		and shot.zombie_pea == zombie.kind and shot.dmg == 80 and shot.zombie_bullet)
	H.near("铁豆从独立挂点发射", shot and (shot.x - origin) / unit, -1.2618)
	H.near("铁豆平射速度为每秒 6 Unity 单位", shot and shot.flat_speed and shot.flat_speed / unit, 6)
	w:update_projectiles(2)
	H.eq("武装射手的铁豆打中坚果扣 80", nut.hp, nut.max_hp - 80)

	local magnet = H.plant(w, "Magnetshroom", 6, 3)
	w:update_plants(1 / 60)
	H.check("失去铁桶时保留二类铁门防具", zombie.armor_hp == 1100 and zombie.armor2_hp == 1100)
	magnet.magnet_timer = 0
	w:update_plants(1 / 60)
	H.check("再次磁吸后保留本体和已运行的射击倒计时",
		zombie.hp == 1350 and zombie.armor_hp == 0 and math.abs(zombie.shoot_timer - 1) < 1e-9)
	for _ = 1, 45 do w:update_zombies(1 / 60) end
	zombie.charmed = true
	for _ = 1, 45 do w:update_zombies(1 / 60) end
	local right = w.projectiles[1]
	H.check("双层防具拆除后下一发继续，并按离手时阵营向右发射",
		right and right.dir == 1 and not right.zombie_bullet and right.dmg == 80)
end

do
	local w = world()
	local zombie = z(w, "IronPeaDoorZombie", 3, 8)
	zombie.bite_speed = 0.2
	for _ = 1, 179 do w:update_zombies(1 / 60) end
	H.check("低速下后一轮计时登记触发，先保留正在播放的起手", zombie.shoot_trigger and #w.projectiles == 0)
	w:update_zombies(1 / 60)
	H.check("低速起手按原进度离手", #w.projectiles == 1 and zombie.shoot_blend_left == 0.25)
	for _ = 1, 14 do w:update_zombies(1 / 60) end
	H.check("退出混合未满 0.25 秒时保留下一轮触发", not zombie.shoot_windup and zombie.shoot_trigger)
	w:update_zombies(1 / 60)
	H.check("退出混合完成时消费下一轮触发", zombie.shoot_windup == 0.5 and not zombie.shoot_trigger)
end

do
	local w = world()
	local zombie = z(w, "IronPeaDoorZombie", 3, 8)
	zombie.bite_speed, zombie.garlic_wait = 1, 2
	for _ = 1, 60 do w:update_zombies(1 / 60) end
	H.check("大蒜换行期间到达离手时点时跳过该发", #w.projectiles == 0
		and not zombie.shoot_windup and zombie.shoot_blend_left == 0.25)
end

H.section("普通和寒冰机枪僵尸")
for _, kind in ipairs({ "GatlingPeaZombie", "SnowGatlingPeaZombie" }) do
	local w = world { "WallNut" }
	local nut = H.plant(w, "WallNut", 3, 3)
	local zombie = z(w, kind, 3, 8)
	w.rng = function(limit) return limit or 1 end
	H.check(kind .. " 首次起手等待 0.5 到 1.5 秒", zombie.shoot_timer >= 0.5 and zombie.shoot_timer <= 1.5)
	zombie.bite_speed, zombie.shoot_timer = 1, 0
	local start = zombie.x
	w:update_zombies(1 / 60)
	local previous = 0
	for _, sample in ipairs({ { 19, 0 }, { 20, 1 }, { 30, 2 }, { 40, 3 }, { 50, 4 }, { 109, 4 }, { 110, 5 } }) do
		local frame, count = sample[1], sample[2]
		for _ = previous + 1, frame do w:update_zombies(1 / 60) end
		H.eq(kind .. " 起手后第 " .. frame .. " 帧的发射数", #w.projectiles, count)
		previous = frame
	end
	H.near(kind .. " 的平均步速", (start - zombie.x) / w.board.cw / (111 / 60), 0.152657006)
	local shot = w.projectiles[1]
	H.check(kind .. " 无须索敌并发射 20 点伤害的左行子弹",
		shot and shot.dmg == 20 and shot.zombie_pea == kind and shot.dir == -1 and shot.owner == zombie)
	w:update_projectiles(2)
	H.eq(kind .. " 五发未触发冻结的子弹共扣 100 点", nut.hp, nut.max_hp - 100)

	-- 只推进僵尸，分开核对啃咬和已飞出弹丸的伤害。
	zombie.x = nut.x + 1
	previous = 0
	for _, sample in ipairs({ { 19, 0 }, { 20, 50 }, { 65, 50 }, { 66, 100 } }) do
		local frame, damage = sample[1], sample[2]
		for _ = previous + 1, frame do w:update_zombies(1 / 60) end
		H.eq(kind .. " 接触后第 " .. frame .. " 帧的累计啃咬伤害", nut.max_hp - 100 - nut.hp, damage)
		previous = frame
	end
end

for _, case in ipairs({
	{ speed = 0.4, burst = 4, last = 125, next = 230 },
	{ speed = 0.2, burst = 3, last = 200, next = 370 },
}) do
	local w = world()
	local zombie = z(w, "GatlingPeaZombie", 3, 8)
	zombie.bite_speed, zombie.shoot_timer = case.speed, 0
	w:update_zombies(1 / 60)
	for _ = 1, case.last do w:update_zombies(1 / 60) end
	H.eq("速率 " .. case.speed .. " 的当轮发射数", #w.projectiles, case.burst)
	for _ = case.last + 1, case.next - 1 do w:update_zombies(1 / 60) end
	H.eq("速率 " .. case.speed .. " 的重叠请求不会重播", #w.projectiles, case.burst)
	w:update_zombies(1 / 60)
	H.eq("速率 " .. case.speed .. " 到下一次离手", #w.projectiles, case.burst + 1)
end

do
	local w = world()
	local zombie = z(w, "GatlingPeaZombie", 3, 5)
	zombie.bite_speed, zombie.shoot_timer = 1, 0
	for _ = 1, 21 do w:update_zombies(1 / 60) end
	zombie.freeze_timer = 0.25
	for _ = 1, 15 do w:update_zombies(1 / 60) end
	H.check("冻结暂停连发和下一轮计时", #w.projectiles == 1 and math.abs(zombie.shoot_timer - 7 / 6) < 1e-9)
	zombie.charmed = true
	for _ = 1, 10 do w:update_zombies(1 / 60) end
	local shot = w.projectiles[2]
	H.check("解冻继续连发并按离手时的阵营右射", shot and shot.dir == 1 and not shot.zombie_bullet)
	w:damage_lob_target({ kind = "cabbage", dmg = 400 }, zombie)
	for _ = 1, 60 do w:update_zombies(1 / 60) end
	H.check("濒死取消余下离手，保留已经飞出的两发",
		zombie.headless and #w.projectiles == 2 and w.projectiles[2] == shot)
end

do
	local w = world()
	local zombie = z(w, "GatlingPeaZombie", 3, 8)
	zombie.bite_speed, zombie.shoot_timer = 1, 0
	for _ = 1, 21 do w:update_zombies(1 / 60) end
	zombie.garlic_wait = 0.25
	for _ = 1, 15 do w:update_zombies(1 / 60) end
	zombie.y = w.board:row_bottom(zombie.row)
	for _ = 1, 15 do w:update_zombies(1 / 60) end
	H.check("换行期间只跳过当时的离手事件，换行完成后继续连发",
		#w.projectiles == 3 and w.projectiles[1].row == 3 and w.projectiles[2].row == zombie.row and zombie.row ~= 3)
end

do
	local w = world { "WallNut" }
	local nut = H.plant(w, "WallNut", 3, 3)
	local neighbor = w:place_preplant { id = "WallNut", col = 4, row = 4 }
	local zombie = z(w, "SnowGatlingPeaZombie", 3, 8)
	local function hit()
		w:fire_zombie_flat(zombie, Rules.zombies.SnowGatlingPeaZombie, "zpea")
		w:update_projectiles(2)
	end
	local roll
	w.rng = function(limit)
		if limit == 10 then return roll end
		return limit or 1
	end
	roll = 1
	hit()
	H.check("触发冻结的冰豆先扣 20，仅暂停被命中的坚果 5 秒",
		nut.hp == nut.max_hp - 20 and nut.snow_frozen_left == 5 and not neighbor.snow_frozen_left)
	roll = 2
	hit()
	H.eq("冻结中的坚果承受四倍冰豆伤害", nut.hp, nut.max_hp - 100)
	w:update_plants(5)
	hit()
	H.check("解冻后冰豆恢复 20 点伤害，未通过随机判定时不冻结",
		not nut.snow_frozen_left and nut.hp == nut.max_hp - 120)
	w:place_preplant { id = "SuperFurnace", col = 3, row = 4 }
	roll = 1
	hit()
	H.near("炉火覆盖时冰豆仅冻结 1.25 秒", nut.snow_frozen_left, 1.25)
end

do
	local w = world()
	local shooter = z(w, "SnowGatlingPeaZombie", 3, 3)
	local target = z(w, "NormalZombie", 3, 6)
	shooter.charmed, target.freeze_value = true, 80
	local function hit()
		w:fire_zombie_flat(shooter, Rules.zombies.SnowGatlingPeaZombie, "zpea")
		w:update_projectiles(2)
	end
	hit()
	H.check("魅惑冰豆对僵尸积累 10 冻结值，只扣基础伤害",
		target.freeze_value == 90 and hp_lost(target) == 20 and target.freeze_timer == 0 and target.slow_timer == 10)
	hit()
	H.check("魅惑冰豆先触发冻结再结算四倍伤害",
		target.freeze_cap == 200 and target.freeze_timer == 4 and hp_lost(target) == 100)

	local shield = z(w, "DoorZombie", 3, 5)
	hit()
	H.check("铁门挡下寒冷，但僵尸仍积累 10 冻结值",
		hp_lost(shield) == 20 and shield.freeze_value == 10 and shield.slow_timer == 0)

	shooter.row = 2
	shooter.y = w.board:row_bottom(2)
	local ice = z(w, "SnowGatlingPeaZombie", 2, 6)
	ice.freeze_value = 90
	hit()
	H.check("寒冰机枪抵抗等级零的冰豆寒冷和冻结",
		hp_lost(ice) == 20 and ice.freeze_cap == 200 and ice.freeze_timer == 0 and ice.slow_timer == 0)
end

H.section("超时空豌豆射手僵尸")
do
	local w = night { "Magnetshroom" }
	local zombie = z(w, "ProtalZombie", 3, 8)
	local dt = 1 / 60
	zombie.bite_speed = 1
	H.check("超时空射手首次等待 0.5 到 1.5 秒", zombie.shoot_timer >= 0.5 and zombie.shoot_timer <= 1.5)
	H.eq("超时空射手本体与二类防具韧性", zombie.hp, 470)
	H.eq("超时空射手的传送门韧性", zombie.armor2_hp, 200)
	w.rng = function() return 1 end
	zombie.shoot_timer = 0
	local unit, before
	for frame = 0, 269 do w:update_zombies(dt) end
	H.check("前 3 轮能空放，尚未召唤僵尸", #w.projectiles == 3 and #w.zombies == 1)
	unit, before = w.board.cw / 1.35, zombie.x
	w:update_zombies(dt)
	local child = w.zombies[2]
	H.check("第四次起手先在同行召唤，第四发仍未离手",
		child and child.kind == "NormalZombie" and child.row == zombie.row and #w.projectiles == 3)
	H.near("召唤落点在原版 Shoot 挂点", child and (before - child.x) / unit, 0.8432)
	for _ = 1, 14 do w:update_zombies(dt) end
	H.eq("第四次起手后的第 14 步尚未离手", #w.projectiles, 3)
	w:update_zombies(dt)
	local shot = w.projectiles[4]
	H.check("超时空弹在起手后第 15 步离手，基础伤害 20",
		shot and shot.owner == zombie and shot.zombie_pea == zombie.kind and shot.dmg == 20)
	H.near("超时空平射弹速为每秒 6 Unity 单位", shot and shot.flat_speed and shot.flat_speed / unit, 6)

	H.plant(w, "Magnetshroom", 7, 3)
	w:update_plants(dt)
	H.check("磁力菇不能剥离传送门", zombie.hp == 470 and zombie.armor2_hp == 200)
	w:hit_iron_pea(zombie, { kind = "iron_pea", x = zombie.x, y = zombie.y, dmg = 80, dir = 1 })
	H.check("正面铁豆可摧毁传送门", zombie.hp == 190 and zombie.armor2_hp == 0)
	for _ = 1, 360 do w:update_zombies(dt) end
	H.check("失去传送门后仍能射击，四次起手无新增召唤", #w.zombies == 2 and #w.projectiles == 8)
end

do
	local w = world { "WallNut", "Caltrop" }
	local nut = H.plant(w, "WallNut", 3, 3)
	local spike = H.plant(w, "Caltrop", 5, 3)
	local shooter = z(w, "ProtalZombie", 3, 8)
	w:fire_zombie_flat(shooter, Rules.zombies.ProtalZombie, "zpea")
	w:update_projectiles(2)
	H.check("超时空弹越过低矮地刺，命中坚果只扣 20",
		spike.hp == spike.max_hp and nut.hp == nut.max_hp - 20 and not nut.snow_frozen_left)
end

do
	local w = world()
	local umbrella = w:place_preplant { id = "MelonUmbrella", col = 5, row = 3 }
	local shooter = z(w, "ProtalZombie", 3, 8)
	w:fire_zombie_flat(shooter, Rules.zombies.ProtalZombie, "zpea")
	w:update_projectiles(1)
	local shot = w.projectiles[1]
	H.check("西瓜保护伞反弹超时空弹并储存 20", shot and shot.dir == 1 and not shot.zombie_bullet
		and shot.zombie_pea == shooter.kind and umbrella.umbrella_energy == 20)
	w:update_projectiles(1)
	H.check("反弹弹立即施加 1.5 秒传送，落点不直接扣血", shooter.portal_left == 1.5 and shooter.hp == 470)
	local before, timer = shooter.x, shooter.shoot_timer
	for _ = 1, 90 do w:update_zombies(1 / 60) end
	H.check("传送暂停行动和射击，结束时绕过传送门扣 45",
		not shooter.portal_left and shooter.x == before and shooter.shoot_timer == timer
		and shooter.hp == 425 and shooter.armor2_hp == 200)
end

do
	local w = world()
	local shooter = z(w, "ProtalZombie", 3, 3)
	local target = z(w, "RandomPlusZombie", 3, 6)
	shooter.charmed, target.hp = true, 50
	local function hit()
		w:fire_zombie_flat(shooter, Rules.zombies.ProtalZombie, "zpea")
		w:update_projectiles(2)
	end
	hit()
	w:update_zombies(1)
	H.check("魅惑超时空弹传送值刚达到截断阈值时仍存活",
		target.state ~= "die" and target.portal_elapsed == 1 and target.hp == 50)
	hit()
	H.check("再次命中续至 1.5 秒并保留已累计的时间", target.portal_left == 1.5 and target.portal_elapsed == 1)
	w:update_zombies(1 / 60)
	H.check("传送累计值跨过剩余韧性阈值时放逐盲盒僵尸，不生成亡语僵尸",
		H.has_event(w, "zombie_die") and target.state == "die" and #w.zombies == 2)

	shooter.chrono_requests, shooter.shoot_timer = 3, 0
	w:update_zombies(1 / 60)
	local child = w.zombies[#w.zombies]
	H.check("魅惑射手召唤同阵营僵尸，挂点随朝向镜像",
		child ~= shooter and child.charmed and child.row == shooter.row and child.x > shooter.x)
end

do
	local w = world()
	local shooter = z(w, "ProtalZombie", 3, 3)
	shooter.charmed = true
	local boss = z(w, "ZombieBoss2", 3, 6)
	w:fire_zombie_flat(shooter, Rules.zombies.ProtalZombie, "zpea")
	w:update_projectiles(2)
	H.check("领袖免疫传送控制，改为承受 100 点伤害", not boss.portal_left and hp_lost(boss) == 100)
end

H.section("超时空豌豆植物与时空碎片")
do
	local w = world()
	local shooter = w:place_preplant { id = "PortalPea", col = 3, row = 3 }
	local target = z(w, "DoorZombie", 3, 6)
	local dt = 1 / 60
	shooter.timer = 0
	w:update_plants(dt)
	for _ = 1, 19 do w:update_plants(dt) end
	H.eq("超时空植物在动画事件前不出弹", #w.projectiles, 0)
	w:update_plants(dt)
	local shot = w.projectiles[1]
	H.check("第 20 逻辑帧发出 6 单位每秒的传送弹", shot and shot.kind == "portal_pea"
		and math.abs(shot.flat_speed - 6 * w.board.cw / 1.35) < 1e-6 and shot.dmg == 0)
	w:update_projectiles(2)
	H.check("首次命中建立传送且不直接扣血", target.portal_left == 1.5 and hp_lost(target) == 0)
	w:update_zombies(1)
	w:fire_projectile(shooter, Rules.plants.PortalPea)
	w:update_projectiles(2)
	H.check("连续命中保留已经累计的传送时间", target.portal_left == 1.5 and target.portal_elapsed == 1)
	w:update_zombies(1.5)
	H.check("传送结束按累计 2.5 秒扣 75 并绕过门盾", not target.portal_left and hp_lost(target) == 75
		and target.armor2_hp == Rules.zombies.DoorZombie.armor2 and not target.cold)
	target.x = w.board.left
	local boss = z(w, "ZombieBoss2", 3, 6)
	w:fire_projectile(shooter, Rules.plants.PortalPea)
	w:update_projectiles(2)
	H.check("植物传送弹对领袖只结算 100 伤害", not boss.portal_left and hp_lost(boss) == 100)
end

do
	local w = world { "PortalPlant", "PeaShooter" }
	local function hurt(target, amount)
		w.projectiles[1] = { kind = "pea", row = target.row, x = target.x - 16, y = target.y - 40, dmg = amount }
		w:update_projectiles(1 / 60)
	end
	local shooter = z(w, "ProtalZombie", 2, 7)
	hurt(shooter, shooter.hp - shooter.body_max_hp // 3)
	H.check("本体恰为三分之一时不掉碎片", #w.equipment == 0 and not shooter.headless)
	hurt(shooter, 1)
	local shard = w.equipment[1]
	H.check("跨过濒死阈值时掉落一块可拾取的碎片", shooter.headless and shard and shard.kind == "portal_heart"
		and w:equipment_at(shard.x, shard.y) == shard)
	if shard then
		local origin_x, origin_y = shard.x, shard.y
		w:update_bowling(0.2)
		H.check("抛起中拾取并松开返回出生点",
			w:pick_equipment(shard.id, 1) and w:drop_equipment(1) and shard.x == origin_x and shard.y == origin_y)
		w:update_bowling(7.7)
		H.check("碎片临近八秒仍可拾取", w:pick_equipment(shard.id, 1))
		w:update_bowling(0.3)
		H.check("持有超过八秒仍可用，空地不会消耗碎片",
			shard.life == 0 and not w:use_equipment(3, 1) and w.held_equipment[1] == shard)
		local pea = w:place_preplant { id = "PeaShooter", col = 3, row = 1 }
		local sun = w.sun
		H.check("碎片融合消耗道具并保留阳光", w:use_equipment(3, 1) and pea._removed
			and w:plant_at(3, 1).kind == "PortalPea" and #w.equipment == 0 and w.sun == sun)
	end
	hurt(shooter, shooter.hp)
	H.eq("已掉过碎片的射手死亡时不重复掉落", #w.equipment, 0)

	local vaulter = z(w, "PortalPolevaulter", 4, 7)
	hurt(vaulter, vaulter.hp)
	H.check("普通致死伤害先触发超时空撑杆的掉落", vaulter.state == "die"
		and #w.equipment == 1 and w.equipment[1].kind == "portal_heart")
	w:update_bowling(8.1)
	H.eq("未拾取的碎片在八秒后移除", #w.equipment, 0)
	local charmed = z(w, "ProtalZombie", 5, 7)
	charmed.charmed = true
	-- 魅惑僵尸不会被植物弹索敌，用敌方阵营的僵尸弹检验扣血。
	w:fire_zombie_flat(z(w, "IronPeaZombie", 5, 8), Rules.zombies.IronPeaZombie, "zpea")
	w.projectiles[1].dmg = charmed.hp
	w:update_projectiles(1)
	H.check("魅惑超时空射手濒死时不掉碎片", charmed.state == "die" and #w.equipment == 0)

	local nut = w:place_preplant { id = "WallNut", col = 4, row = 1 }
	local sun = w.sun
	H.check("碎片植物卡作为材料融合并消耗卡牌阳光", w:plant(4, 1, "PortalPlant") and nut._removed
		and w:plant_at(4, 1).kind == "PortalNut" and w.sun == sun - Rules.plants.PortalPlant.cost)
	w:place_preplant { id = "PortalPlant", col = 5, row = 1 }
	H.check("碎片植物在格内时反向种豌豆不触发有序配方", not w:can_plant(5, 1, "PeaShooter"))
end

H.section("超时空西瓜投手")
for _, spec in ipairs({
	{ seeded = false, pot = false, transfers = 0 },
	{ seeded = true, pot = false, transfers = 4 },
	{ seeded = true, pot = true, transfers = 7 },
}) do
	local w = world()
	if spec.pot then w:place_preplant { id = "MelonPot", col = 2, row = 3 } end
	local melon = w:place_preplant { id = "PortalMelon", col = 2, row = 3 }
	local targets = {}
	for i = 1, 8 do targets[i] = z(w, "NormalZombie", 3, 6) end
	local beside = z(w, "NormalZombie", 2, 6)
	local distant = z(w, "NormalZombie", 3, 9)
	if spec.seeded then
		targets[1].portal_left, targets[1].portal_elapsed = 0.2, 0.6
	end
	local dt = 1 / 60
	melon.timer = 0
	w:update_plants(dt)
	H.check("超时空西瓜由投掷起手进入出弹倒计时", melon.lob_shot_at == w.time + 20 / 60
		and #w.projectiles == 0 and (not spec.pot or melon.on.kind == "MelonPot"))
	w.time = w.time + 20 / 60
	w:update_plants(dt)
	local shot = w.projectiles[1]
	H.check("第 20 帧发出 80 点投掷弹",
		shot and shot.lob_flight and shot.portal_melon and shot.dmg == 80 and not not shot.melon_pot == spec.pot)
	for _ = 1, 120 do w:update_projectiles(dt) end
	local full_damage, portaled = 0, 0
	for _, target in ipairs(targets) do
		if hp_lost(target) == 80 then full_damage = full_damage + 1 end
		if target.portal_left == 1.5 then portaled = portaled + 1 end
	end
	H.check("直击和溅射都扣 80，远处目标不失血", full_damage == 8 and hp_lost(distant) == 0
		and hp_lost(beside) == 80)
	H.eq("传送按有无种子状态和西瓜花盆设上限", portaled, spec.transfers)
	if spec.seeded then H.eq("传播保留原传送目标的累计时间", targets[1].portal_elapsed, 0.6) end
end

H.section("超时空玉米投手")
for _, spec in ipairs({
	{ odds = 4, roll = 4 },
	{ odds = 4, roll = 1 },
	{ odds = 2, roll = 1, pot = "CornPot" },
}) do
	local w = world()
	if spec.pot then w:place_preplant { id = spec.pot, col = 2, row = 3 } end
	local corn = w:place_preplant { id = "PortalCorn", col = 2, row = 3 }
	local target = z(w, "NormalZombie", 3, 6)
	local original_rng, odds = w.rng
	w.rng = function(n)
		if n == 2 or n == 4 then
			odds = n
			return spec.roll
		end
		return original_rng(n)
	end
	corn.timer = 0
	local dt = 1 / 60
	w:update_plants(dt)
	H.check("起手抽取玉米弹种，花盆改变概率，出弹等待 24 帧",
		odds == spec.odds and corn.lob_shot_at == 24 / 60 and #w.projectiles == 0)
	w.time = 24 / 60
	w:update_plants(dt)
	local butter = spec.roll == 1
	local shot = w.projectiles[1]
	H.check("出弹时使用相应弹种和基础伤害",
		shot and shot.portal_corn and shot.kind == (butter and "butter" or "kernel")
		and shot.dmg == (butter and 100 or 80) and shot.travel == 1)
	for _ = 1, 120 do w:update_projectiles(dt) end
	H.check("直击只扣一发伤害，特种弹留下黑洞且无黄油定身",
		hp_lost(target) == (butter and 100 or 80) and #w.portal_holes == (butter and 1 or 0)
		and not target.butter_timer)
end

do
	local w = world()
	local target = z(w, "BucketZombie", 3, 6)
	local adjacent = z(w, "BucketZombie", 2, 6)
	local air = z(w, "KirovZombie", 3, 6)
	local distant = z(w, "NormalZombie", 3, 9)
	adjacent.portal_left, adjacent.portal_elapsed = 1.2, 1.5
	w:spawn_portal_hole({ row = 3, x = target.x, y = target.y, dmg = 100 })
	w:spawn_portal_hole({ row = 3, x = target.x + w.board.cw * 0.5, y = target.y, dmg = 100 })
	local before, speed = target.x, target.bite_speed
	target.slow_timer = 5
	w:update_zombies(0.02)
	w:step_zombie_physics(0.02)
	H.check("同行黑洞取更低的速度，与寒冷相乘且排除相邻行与高空减速",
		target.portal_hole_speed == 0.33 and not adjacent.portal_hole_speed
		and not air.portal_hole_speed and target.x < before)
	local charmed = z(w, "NormalZombie", 3, 6)
	charmed.charmed = true
	w:update_portal_hole_speed(charmed)
	H.check("魅惑目标免疫黑洞减速", not charmed.portal_hole_speed)
	local clear = world()
	local control = z(clear, "BucketZombie", 3, 6)
	control.bite_speed = speed
	clear:update_zombies(0.02 * 0.165)
	clear:step_zombie_physics(0.02)
	H.near("黑洞和寒冷叠加后，行走片段以未受控时的 16.5% 推进",
		target.x, control.x)
	local after = target.x
	target.x = before + w.board.cw * 0.8
	w:update_portal_hole_speed(target)
	H.eq("仍与黑洞接触时，远离中心保持最低速度", target.portal_hole_speed, 0.33)
	target.x = before + w.board.cw * 3
	w:update_portal_hole_speed(target)
	H.check("离开两个触发框后重置黑洞乘数", not target.portal_hole_speed)
	target.x = after
	w:update_portal_hole_speed(target)
	local portal_before = adjacent.portal_elapsed
	w.time = 2.499
	w:update_portal_holes()
	H.check("坍缩动画回调前保持爆炸伤害未结算", #w.portal_holes == 2 and hp_lost(target) == 0)
	w.time = 2.5
	w:update_portal_holes()
	H.check("两枚黑洞各扣 100，爆炸可波及相邻行及空中",
		#w.portal_holes == 0 and hp_lost(target) == 200 and hp_lost(adjacent) == 200
		and hp_lost(air) == 200
		and hp_lost(charmed) == 0 and hp_lost(distant) == 0)
	H.near("两次爆炸把已有传送累计增加 60 秒", adjacent.portal_elapsed, portal_before + 60)
	w:update_zombies(0.02)
	H.check("黑洞消失后移除其减速，寒冷继续计时", not target.portal_hole_speed and target.slow_timer > 0)
end

do
	local w = world()
	local p = { kind = "butter", portal_corn = true, row = 3, x = w.board:col_center(5),
		y = w.board:row_bottom(3), lob_vx = 0, lob_vy = 1, dmg = 100 }
	H.check("特种弹落空时也在触地点生成黑洞", w:update_lob_flight(p, 1)
		and #w.portal_holes == 1 and w.portal_holes[1].x == p.x and w.portal_holes[1].y == p.y)
end

H.section("超时空坚果")
do
	local w = world()
	local nut = w:place_preplant { id = "PortalNut", col = 3, row = 3 }
	local shooter = z(w, "PeaShooterZombie", 3, 6)
	local function sample(at)
		w.time = at
		w:update_plants(1 / 60)
	end
	local function hit(damage)
		w:fire_zombie_flat(shooter, Rules.zombies.PeaShooterZombie, "zpea")
		w.projectiles[1].dmg = damage
		w:update_projectiles(2)
	end
	sample(0.1)
	hit(500)
	sample(0.2)
	hit(300)
	sample(0.3)
	sample(3.15)
	H.eq("致命伤前正常受伤", nut.hp, 3200)
	hit(4000)
	H.check("首次致命伤回到三秒窗口中最早的韧性快照", w:plant_at(3, 3) == nut and nut.hp == 3500)
	sample(6.14)
	hit(500)
	H.eq("回溯后三秒内免伤", nut.hp, 3500)
	sample(6.15)
	hit(3500)
	H.check("免伤结束后第二次致命伤移除坚果", w:plant_at(3, 3) == nil)
end

H.section("直线射手索敌")
do
	local w = night({ "SmallPuff" })
	local puff = H.plant(w, "SmallPuff", 2, 3)
	local distant = z(w, "NormalZombie", 3, 6)
	local def = Rules.plants.SmallPuff
	H.check("小喷菇不向四格外开火", not w:fire_projectile(puff, def))
	distant.x = w.board:col_center(5)
	H.check("小喷菇向三格内开火", w:fire_projectile(puff, def))
	distant.x = w.board:col_center(6)
	w:update_projectiles(20)
	H.check("孢子离开攻击距离后消失", #w.projectiles == 0 and hp_lost(distant) == 0)
end

for _, lethal in ipairs({ false, true }) do
	local w = world()
	local target = z(w, "NormalZombie", 3, 6)
	local impact_y = target.y - 65
	if lethal then
		target.hp = 20
	end
	w.projectiles[1] = { kind = "pea", row = 3, x = target.x - 16, y = impact_y, dmg = 20 }
	w:update_projectiles(1 / 60)
	local hits = H.events(w, "hit")
	local case = lethal and "致死豌豆" or "非致死豌豆"
	H.eq(case .. "只发一次命中特效", #hits, 1)
	H.check(case .. "的命中特效在子弹高度", hits[1] and hits[1].kind == "pea" and hits[1].y == impact_y)
	H.eq(case .. "的死亡事件", H.has_event(w, "zombie_die"), lethal)
end

do
	local w = world({ "PeaShooter" })
	H.plant(w, "PeaShooter", 3, 3)
	H.tick(w, 2.0)
	H.check("无僵尸不开火", #w.projectiles == 0, tostring(#w.projectiles))

	local front = z(w, "NormalZombie", 3, 8)
	H.tick(w, 3.0)
	H.check("前方有僵尸才开火", hp_lost(front) > 0, tostring(hp_lost(front)))
end

do
	-- 背后的僵尸不触发前向射击（防止直线射手向后空放）。
	local w = world({ "PeaShooter" })
	H.plant(w, "PeaShooter", 3, 5)
	local back = z(w, "NormalZombie", 3, 2)
	H.tick(w, 3.0)
	H.check("背后僵尸不触发", hp_lost(back) == 0, tostring(hp_lost(back)))
end

H.section("基础豌豆射手起手与出弹")
for _, sample in ipairs({
	{ plant = "PeaShooter", shot = "pea" },
	{ plant = "SnowPeaShooter", shot = "snow" },
	{ plant = "SnowPea", shot = "snow" },
}) do
	local w = world({ sample.plant })
	local plant = H.plant(w, sample.plant, 2, 3)
	local preplant = assert(w:place_preplant { id = sample.plant, col = 2, row = 4 })
	local target = z(w, "NormalZombie", 3, 9)
	target.freeze_timer = 6
	local first = plant.timer
	H.check(sample.plant .. " 选卡种植与预置植物独立抽取 0.3–1.2 秒索敌时间",
		first >= 0.3 - 1e-9 and first <= 1.2 + 1e-9
		and preplant.timer >= 0.3 - 1e-9 and preplant.timer <= 1.2 + 1e-9 and first ~= preplant.timer)
	local start = math.ceil(first * 60 - 1e-9)
	for _ = 1, start + 19 do H.tick_once(w) end
	H.check(sample.plant .. " 起手后第 19 帧尚未出弹", plant.pea_shot_index and #w.projectiles == 0)
	target.charmed = true
	H.tick_once(w)
	H.check(sample.plant .. " 起手后的第 20 帧生成 20 伤害弹丸，目标退场也照常出弹",
		not plant.pea_shot_index and #w.projectiles == 1 and w.projectiles[1].kind == sample.shot
		and w.projectiles[1].dmg == 20)
end

do
	local w = world()
	local plant = assert(w:place_preplant { id = "PeaShooter", col = 2, row = 3 })
	local first = math.ceil(plant.timer * 60 - 1e-9)
	for _ = 1, first do H.tick_once(w) end
	local second = plant.timer
	H.check("空行用 1.425–1.575 秒等待下一轮索敌", second >= 1.425 - 1e-9 and second <= 1.575 + 1e-9
		and not plant.pea_shot_index)
	z(w, "NormalZombie", 3, 9)
	local start = math.ceil(second * 60 - 1e-9)
	for _ = 1, start - 1 do H.tick_once(w) end
	H.check("上一轮空窗期间进入的目标要等本轮索敌", not plant.pea_shot_index and #w.projectiles == 0)
	H.tick_once(w)
	H.check("下一轮起手同时重抽攻击间隔", plant.pea_shot_index
		and plant.timer >= 1.425 - 1e-9 and plant.timer <= 1.575 + 1e-9)
	w:remove_plant(plant, "shovel")
	H.tick(w, 20 / 60)
	H.check("起手中的植株被铲除后不会再出弹", #w.projectiles == 0)
end

do
	local w = world { "PeaShooter" }
	local plant = H.plant(w, "PeaShooter", 2, 3)
	local target = z(w, "NormalZombie", 3, 2)
	w:update_plants(plant.timer)
	H.check("普通豌豆拒绝轴点重合的僵尸", not plant.pea_shot_index)
	local limit = w.board:col_center(w.board.cols + 2.35 / 1.35)
	target.x = limit
	w:update_plants(plant.timer)
	H.check("普通豌豆拒绝正好位于末列中心右侧 2.35 单位的僵尸", not plant.pea_shot_index)
	target.x = limit - 0.001
	w:update_plants(plant.timer)
	H.check("僵尸刚进入严格索敌上限内便能触发起手", plant.pea_shot_index == 1)
end

H.section("铁桶豌豆射手")
do
	local w = world { "PeaShooter" }
	H.plant(w, "PeaShooter", 2, 3)
	local donor = z(w, "BucketNutZombie", 2, 7)
	w.projectiles = { { kind = "pea", row = 2, x = donor.x - 14, y = donor.y - 45, dmg = donor.hp - 80 } }
	w:update_projectiles(1 / 60)
	assert(w:pick_equipment(w.equipment[1].id, 1) and w:use_equipment(2, 3, 1))
	local plant = w:plant_at(2, 3)
	local door = z(w, "DoorZombie", 3, 8)
	local neighbor = z(w, "NormalZombie", 4, 6)
	local x, armor = door.x, door.armor2_hp
	local unit = w.board.cw / 1.35

	w:update_plants(plant.timer)
	for _ = 1, 19 do w:update_plants(1 / 60) end
	H.check("拾取铁桶融合后，起手第 19 步仍无出弹", plant.kind == "IronPea" and #w.projectiles == 0)
	w:update_plants(1 / 60)
	local shot = w.projectiles[1]
	H.check("融合射手第 20 步从枪口发射基础伤害 80 的铁豆", shot and shot.iron_pea and shot.dmg == 80)
	if shot then
		H.near("铁豆横向挂点在豌豆枪口外 0.1 Unity 单位", (shot.x - plant.x) / unit, 1.8 * 0.23 + 0.1)
		H.near("铁豆的直行速度为每秒 6 Unity 单位", shot.flat_speed and shot.flat_speed / unit, 6)
	end
	w:update_projectiles(2)
	H.check("玩家铁豆打掉整面二类铁门并额外扣本体 80，同排以外目标保持满血",
		door.armor2_hp == 0 and door.hp == door.max_hp - armor - 80 and neighbor.hp == neighbor.max_hp)
	H.near("玩家铁豆命中后向右击退 0.2 Unity 单位", (door.x - x) / unit, 0.2)
end

for _, spec in ipairs({
	{ kind = "NormalZombie", x = 1.7, expected = 1.8 },
	{ kind = "NormalZombie", x = 1.9, expected = 1.9 },
	{ kind = "SuperGargantuar", x = 1, expected = 1 },
	{ kind = "MachineNutZombie", x = 1, expected = 1.2 },
}) do
	local w = world()
	local plant = assert(w:place_preplant { id = "IronPea", col = 7, row = 3 })
	local target = z(w, spec.kind, 3, 9)
	local unit = w.board.cw / 1.35
	local end_column = w.board:col_center(w.board.cols)
	target.x = end_column + spec.x * unit
	w:fire_projectile(plant, Rules.plants[plant.kind], "pea_release")
	w:update_projectiles(1)
	H.near(spec.kind .. " 在末列右侧 " .. spec.x .. " 单位受到铁豆击退", (target.x - end_column) / unit, spec.expected)
	H.check(spec.kind .. " 在边界附近仍受铁豆伤害且没有被铁豆拦停", target.hp < target.max_hp and not target.roll_stopped)
end

H.section("无目标不开火")
do
	local w = world({ "ThreePeater" })
	H.plant(w, "ThreePeater", 3, 3)
	H.tick(w, 1.0)
	H.check("三线射手不空放", #w.projectiles == 0, tostring(#w.projectiles))
end

do
	local w = world({ "StarFruit" })
	H.plant(w, "StarFruit", 3, 3)
	H.tick(w, 1.0)
	H.check("五向射手不空放", #w.projectiles == 0, tostring(#w.projectiles))
end

do
	local w = world({ "SplitPea" })
	H.plant(w, "SplitPea", 3, 3)
	H.tick(w, 1.0)
	H.check("分裂射手不空放", #w.projectiles == 0, tostring(#w.projectiles))
end

H.section("三行")
do
	local w = world({ "ThreePeater" })
	H.plant(w, "ThreePeater", 2, 3)
	local a, b, c = z(w, "NormalZombie", 2, 8), z(w, "NormalZombie", 3, 8), z(w, "NormalZombie", 4, 8)
	H.tick(w, 5.0)
	H.check("上行受伤", hp_lost(a) > 0)
	H.check("本行受伤", hp_lost(b) > 0)
	H.check("下行受伤", hp_lost(c) > 0)
end

do
	-- 三发先共用枪口高度，再在物理步中分别向目标行偏转。
	local w = world({ "ThreePeater" })
	H.plant(w, "ThreePeater", 2, 3)
	z(w, "NormalZombie", 2, 8)
	z(w, "NormalZombie", 3, 8)
	z(w, "NormalZombie", 4, 8)
	for _ = 1, 120 do
		H.tick(w, 1 / 60)
		if #w.projectiles > 0 then
			break
		end
	end
	local y_of = {}
	for _, p in ipairs(w.projectiles) do
		y_of[p.row] = p
	end
	H.check("三发覆盖 2/3/4 行", y_of[2] and y_of[3] and y_of[4],
		tostring(#w.projectiles))
	w:update_projectiles(0.02)
	H.check("跨行弹道高度按行错开",
		y_of[2] and y_of[3] and y_of[4] and y_of[2].y < y_of[3].y and y_of[3].y < y_of[4].y)
end

do
	for _, row in ipairs({ 1, 6 }) do
		local w = H.world({ scene = "Pool", deck = { "ThreePeater" } })
		local plant = H.plant(w, "ThreePeater", 2, row)
		local side = row == 1 and 2 or 5
		local target = z(w, "NormalZombie", side, 8)
		H.check("三线首轮索敌倒计时在 0.3 至 1.2 秒内 " .. row, plant.timer >= 0.3 and plant.timer <= 1.2)
		plant.timer = 0
		H.tick(w, 1 / 60)
		H.check("相邻行触发三线射击准备 " .. row, plant.anim == "shoot" and #w.projectiles == 0)
		H.tick(w, 27 / 60)
		H.eq("射击动画事件前没有子弹 " .. row, #w.projectiles, 0)
		H.tick(w, 1 / 60)
		H.check("边行先发本行和相邻行各一颗 " .. row, #w.projectiles == 2
			and w.projectiles[1].row == row and w.projectiles[2].row == side
			and w.projectiles[1].dmg == 20 and w.projectiles[2].dmg == 20)
		local pea = w.projectiles[2]
		local distance = pea and math.abs(pea.y - w.projectiles[1].y) or math.huge
		if pea then
			local unit = w.board.ch / 1.45
			local muzzle_y = plant.y - 0.62123 * unit
			local lane_y = w.board:row_bottom(side) - unit
			H.near("侧线豌豆从本行枪口起飞并向相邻行偏转 " .. row, pea.y,
				muzzle_y + (lane_y - muzzle_y) * (6 * 0.02))
			H.near("主线枪口相对侧线向右 0.1 单位 " .. row,
				(w.projectiles[1].x - pea.x) * 1.35 / w.board.cw, 0.1)
		end
		H.tick(w, 11 / 60)
		H.check("补发前一帧只有两颗，侧线豌豆已偏向相邻行 " .. row,
			pea and #w.projectiles == 2 and math.abs(pea.y - w.projectiles[1].y) > distance)
		H.tick(w, 1 / 60)
		H.check("边行补偿在 0.2 秒后射向本行 " .. row, #w.projectiles == 3
			and w.projectiles[3].row == row and w.projectiles[3].dmg == 20)
		H.tick(w, 3.25)
		H.check("相邻行实际承受射击伤害 " .. row, hp_lost(target) > 0)
	end
end

do
	local w = H.world({ scene = "Pool", deck = { "ThreePeater" } })
	local plant = H.plant(w, "ThreePeater", 3, 1)
	local behind = z(w, "NormalZombie", 1, 3)
	behind.x = plant.x - 1
	H.check("三线不被贴在身后的僵尸触发", not w:fire_projectile(plant, Rules.plants.ThreePeater))
end

do
	local w = H.world({ scene = "Pool", deck = { "ThreePeater" } })
	local plant = H.plant(w, "ThreePeater", 3, 1)
	local zombie = z(w, "NormalZombie", 2, 10)
	local ux, uy = w.board.cw / 1.35, w.board.ch / 1.45
	zombie.x = w:thrower_vision_x() + 0.01 * ux
	H.check("三线侧行的索敌使用原版右边界", not w:fire_projectile(plant, Rules.plants.ThreePeater))
	zombie.x = zombie.x - 0.02 * ux
	H.check("刚进入三线索敌上限就能起手", w:fire_projectile(plant, Rules.plants.ThreePeater))
	w:fire_projectile(plant, Rules.plants.ThreePeater, "volley")
	local shot = w.projectiles[2]
	w.projectiles = { shot }
	zombie.x = shot.x + 0.82 * ux
	local same_row = z(w, "NormalZombie", 1, 3)
	same_row.x = zombie.x
	local x = shot.x
	H.near("侧弹从原版枪口横坐标离手", (x - plant.x) / ux, 0.27692)
	H.near("侧弹离手时与主弹同高", (plant.y - shot.y) / uy, 0.62123)
	w:update_projectiles(1 / 60)
	H.check("未到全局物理步时侧弹仍在枪口", shot.x == x and hp_lost(zombie) == 0)
	w:update_projectiles(1 / 60)
	H.check("侧弹在近身框接触时命中指定行，早于半行阈值",
		hp_lost(zombie) == 20 and hp_lost(same_row) == 0 and #w.projectiles == 0
		and math.abs(shot.y - (w.board:row_bottom(2) - uy)) > w.board.ch / 2)
end

do
	local w = H.world({ scene = "Roof", deck = { "ThreePeater" } })
	local plant = w:place_preplant { id = "ThreePeater", col = 1, row = 3 }
	w:fire_projectile(plant, Rules.plants.ThreePeater, "volley")
	local side = w.projectiles[2]
	local start_x = side.x
	w:update_projectiles(11 * 0.02)
	H.check("坡面第 11 个物理步后主弹和侧弹均未落地", #w.projectiles == 3)
	H.near("屋顶侧弹 11 个物理步前进 1.32 Unity 单位", (side.x - start_x) * 1.35 / w.board.cw, 1.32)
	w:update_projectiles(0.02)
	H.check("三线主弹和侧弹在坡面的第 12 个物理步落地", #w.projectiles == 0)
end

H.section("水草弹")
do
	local w = H.world({ scene = "Pool", deck = { "Threekelp" } })
	local plant = H.plant(w, "Threekelp", 2, 3)
	local demo = z(w, "SubmarineZombie", 3, 8)
	local other_lane = z(w, "SubmarineZombie", 4, 8)
	local dry = z(w, "NormalZombie", 1, 8)
	demo.hp, demo.max_hp = 1000000, 1000000
	H.check("三线水草向本行和两条相邻行射水草弹", w:fire_projectile(plant, Rules.plants.Threekelp)
		and #w.projectiles == 3 and w.projectiles[1].kind == "kelp" and w.projectiles[1].row == 2
		and w.projectiles[2].kind == "kelp" and w.projectiles[2].row == 3
		and w.projectiles[3].kind == "kelp" and w.projectiles[3].row == 4)
	if H.check("水草弹有独立的命中结算", w.hit_kelp) then
		local pellet = { kind = "kelp", dmg = 30, x = demo.x, y = demo.y }
		w.projectiles = {}
		for _ = 1, 6 do
			w:hit_kelp(pellet, demo)
		end
		H.check("头六发只扣直接伤害并叠加减速时间", demo.kelp_hits == 6 and demo.hp == 999820
			and demo.kelp_until == 12 and not demo.cold)
		local x = demo.x
		w:update_zombies(1 / 60)
		H.near("水草把移速降为一半", x - demo.x, (x - other_lane.x) / 2)
		w:hit_kelp(pellet, demo)
		H.eq("第七发追加 1% 的上限伤害", demo.hp, 989790)
		for _ = 8, 30 do
			w:hit_kelp(pellet, demo)
		end
		H.check("三十次命中时目标仍有韧性", demo.kelp_hits == 30 and demo.hp == 759100)
		w:hit_kelp(pellet, demo)
		H.check("第三十一次命中追加一倍上限伤害", demo.state == "die" and demo.kelp_hits == 31)
		w:hit_kelp(pellet, dry)
		H.check("岸上只结算弹丸的直接伤害", hp_lost(dry) == 30 and not dry.kelp_hits and not dry.kelp_until)
	end
end

H.section("机械海豚碾压")
do
	local w = H.world({ scene = "Pool", deck = { "LilyPad", "WallNut", "UltimateSeaShroom-3" } })
	H.plant(w, "LilyPad", 4, 3)
	local nut = H.plant(w, "WallNut", 4, 3)
	local armored = H.plant(w, "UltimateSeaShroom-3", 4, 4)
	local first = z(w, "SubmarineZombie", 3, 4)
	local second = z(w, "SubmarineZombie", 4, 4)
	first.x = nut.x + 20
	second.x = armored.x + 20
	local before = second.x
	w:update_zombies(1 / 60)
	H.check("机械海豚碾碎普通植物和睡莲后继续移动",
		not w:plant_at(4, 3) and first.state == "walk" and first.x < nut.x + 20)
	H.check("抗碾压植物损失 500 韧性并使机械海豚后退",
		armored.hp == armored.max_hp - 500 and w:plant_at(4, 4) == armored and second.x > before)
	H.near("后退距离为 1 Unity 单位", second.x - first.x, w.board.cw / 1.35)
end

H.section("红温")
do
	local w = world({ "Caltrop", "Jalapeno" })
	w.level.adventure = true
	H.plant(w, "Caltrop", 4, 2)
	H.check("火爆辣椒叠种在地刺上融合为火焰地刺",
		w:plant(4, 2, "Jalapeno") and w:plant_at(4, 2).kind == "JalaSpike")
	local source = z(w, "NormalZombie", 2, 4)
	source.freeze_value, source.slow_timer, source.cold = 50, 10, true
	for _ = 1, 60 + 19 do w:update_plants(1 / 60) end
	H.check("火焰地刺先索敌，攻击第 20 帧前未扣血或附加红温",
		hp_lost(source) == 0 and not source.red_heat)
	w:update_plants(1 / 60)
	H.check("火焰地刺先扣 40，再附加红温", hp_lost(source) == 40 and source.red_heat)
	H.check("火焰地刺解除寒冷并保留未触发的冻结值",
		source.slow_timer == 0 and not source.cold and source.freeze_value == 50)

	local function hit(target, amount, kind, slow)
		w.projectiles = { { kind = kind or "pea", row = target.row, x = target.x - 16,
			y = target.y - 40, dmg = amount, slow = slow } }
		w:update_projectiles(1 / 60)
	end
	hit(source, 21)
	H.eq("红温放大 21 点离散直伤并向下取整", hp_lost(source), 71)
	local adjacent = z(w, "NormalZombie", 2, 5)
	adjacent.x = source.x + 0.55 * w.board.cw
	adjacent.freeze_value = 60
	local remote = z(w, "NormalZombie", 2, 5)
	remote.x = source.x + 1.1 * w.board.cw
	local next_row = z(w, "NormalZombie", 3, 4)
	next_row.freeze_value, next_row.freeze_timer, next_row.slow_timer, next_row.cold = 10, 4, 14, true
	hit(source, 200)
	H.check("红温亡语先造成 100 点伤害，再标记幸存者",
		source.state == "die" and hp_lost(adjacent) == 100 and adjacent.red_heat)
	H.check("爆发以附近碰撞为限", hp_lost(remote) == 0 and not remote.red_heat)
	H.check("邻行僵尸的碰撞体接触爆发时也会受伤并红温",
		hp_lost(next_row) == 100 and next_row.red_heat)
	H.eq("红温传播保留未触发的冻结值", adjacent.freeze_value, 60)
	H.check("红温传播解冻时清除冻结值",
		next_row.freeze_timer == 0 and next_row.freeze_value == 0 and not next_row.cold)
	hit(adjacent, 200)
	H.check("传播来的红温也能触发亡语", adjacent.state == "die" and hp_lost(remote) == 100 and remote.red_heat)
	hit(remote, 20, "snow", 3)
	H.check("冰豆先结算增伤，再用寒冷覆盖红温",
		hp_lost(remote) == 130 and not remote.red_heat and remote.cold)
end

H.section("樱桃裂荚射手")
do
	local w = world({ "CherrySplit" })
	local plant = H.plant(w, "CherrySplit", 4, 3)
	local rear = z(w, "NormalZombie", 3, 2)
	local first = math.ceil(plant.timer * 60 - 1e-9)
	for _ = 1, first + 19 do w:update_plants(1 / 60) end
	H.check("樱桃裂荚由后方敌人触发起手，前 19 帧尚未出弹", plant.pea_shot_index == 1 and #w.projectiles == 0)
	rear.charmed = true
	w:update_plants(1 / 60)
	H.check("樱桃裂荚第 20 帧前后各发一颗 40 伤害的樱桃", #w.projectiles == 2
		and w.projectiles[1].kind == "cherry" and w.projectiles[1].dir == 1 and w.projectiles[1].dmg == 40
		and w.projectiles[2].kind == "cherry" and w.projectiles[2].dir == -1 and w.projectiles[2].rebound
		and w.projectiles[2].dmg == 40)
	for _ = 1, 9 do w:update_plants(1 / 60) end
	H.eq("樱桃裂荚第 29 帧仍只有两颗樱桃", #w.projectiles, 2)
	w:update_plants(1 / 60)
	H.check("樱桃裂荚第 30 帧补发第二颗反向弹", #w.projectiles == 3
		and w.projectiles[3].kind == "cherry" and w.projectiles[3].dir == -1 and w.projectiles[3].rebound
		and w.projectiles[3].dmg == 40)
	local target = z(w, "NormalZombie", 3, 8)
	for _ = 1, 540 do w:update_projectiles(1 / 60) end
	H.eq("樱桃裂荚一轮正向和折返弹共扣 120 韧性", hp_lost(target), 120)
end

H.section("潜水")
do
	local w = H.world({ scene = "Pool", deck = { "LilyPad", "PeaShooter", "Cabbagepult" },
		pre = { { id = "LilyPad", col = 1, row = 3 } } })
	H.plant(w, "LilyPad", 2, 3)
	local pea = H.plant(w, "PeaShooter", 2, 3)
	local snorkel = z(w, "SnorkleZombie", 3, 6)
	local _, swim_y, _, swim_height = w:lob_body_box(snorkel)
	local unity_y = w.board:unity_row_height() / w.board.ch
	H.near("游泳时的碰撞框中心采用游泳片段的偏移", (snorkel.y - swim_y) * unity_y, 0.204244)
	H.near("游泳时的投掷承伤框采用游泳片段的高度", swim_height * unity_y, 0.645956)
	H.check("平射植物不锁定潜在水下的僵尸", not w:fire_projectile(pea, Rules.plants.PeaShooter))
	w.projectiles = { { id = 1000, kind = "pea", x = snorkel.x - 10, y = snorkel.y - 40,
		row = 3, dmg = 20, dir = 1 } }
	w:update_projectiles(1 / 60)
	H.check("已经飞出的豌豆穿过潜水僵尸", snorkel.hp == snorkel.max_hp and #w.projectiles == 1)
	local lob = H.plant(w, "Cabbagepult", 1, 3)
	-- 这一段只推进子弹，瞄准时也将目标视作静止。
	snorkel.freeze_timer = 2
	H.check("投手可以索敌潜水僵尸", w:fire_projectile(lob, Rules.plants.Cabbagepult))
	for _ = 1, 180 do
		w:update_projectiles(1 / 60)
	end
	H.check("投掷可以命中潜水目标", snorkel.hp < snorkel.max_hp)
	snorkel.freeze_timer = 0

	snorkel.x = pea.x + 20
	w:update_zombies(1 / 60)
	H.check("潜水僵尸接触植物后先上浮，平射仍无法锁定",
		snorkel.snorkel_phase == "uptoeat" and not w:fire_projectile(pea, Rules.plants.PeaShooter))
	local plant_hp = pea.hp
	for _ = 1, 66 do w:update_zombies(1 / 60) end
	H.check("上浮结束前尚未造成伤害", pea.hp == plant_hp and not w:fire_projectile(pea, Rules.plants.PeaShooter))
	w:update_zombies(1 / 60)
	H.check("进入啃咬片段时浮起并可被平射锁定", snorkel.snorkel_phase == "eat"
		and w:fire_projectile(pea, Rules.plants.PeaShooter))
	local _, eat_y, _, eat_height = w:lob_body_box(snorkel)
	H.near("啃咬时的碰撞框中心随片段抬高", (snorkel.y - eat_y) * unity_y, 0.468565)
	H.near("啃咬时的碰撞框高度为 1.174598", eat_height * unity_y, 1.174598)
	for _ = 1, 26 do w:update_zombies(1 / 60) end
	H.eq("动画第一次啃咬前植物仍满血", pea.hp, plant_hp)
	w:update_zombies(1 / 60)
	H.eq("第一次啃咬扣 50 韧性", pea.hp, plant_hp - 50)
	for _ = 1, 33 do w:update_zombies(1 / 60) end
	H.eq("同一段动画的第二次啃咬再扣 50 韧性", pea.hp, plant_hp - 100)

	w:remove_plant(pea, "shovel")
	w:remove_plant(w:plant_at(2, 3), "shovel")
	w:update_zombies(1 / 60)
	H.check("移除目标开始入水，下潜过程仍可命中", snorkel.snorkel_phase == "backtoswim"
		and w:fire_projectile(pea, Rules.plants.PeaShooter))
	local _, _, _, dive_start_height = w:lob_body_box(snorkel)
	H.near("刚进入下潜过渡时保留露头碰撞框", dive_start_height * unity_y, 1.174598)
	for _ = 1, 30 do w:update_zombies(1 / 60) end
	local _, _, _, dive_end_height = w:lob_body_box(snorkel)
	H.near("下潜混合结束后恢复预制体默认碰撞框", dive_end_height * unity_y, 0.631271)
	for _ = 31, 64 do w:update_zombies(1 / 60) end
	H.check("返回游泳前一帧仍暴露", snorkel.snorkel_exposed)
	w:update_zombies(1 / 60)
	H.check("切回游泳时重新免疫平射", snorkel.state == "walk" and not snorkel.snorkel_phase
		and not w:fire_projectile(pea, Rules.plants.PeaShooter))
end

H.section("五向")
for _, kind in ipairs({ "StarFruit", "MagnetStar", "IronStar", "JackboxStar", "PickaxeStar" }) do
	local w = world({ kind })
	local star = H.plant(w, kind, 5, 3)
	local preplant = assert(w:place_preplant { id = kind, col = 5, row = 1 })
	H.check(kind .. " 选卡种植与预置独立抽取 0.3–1.2 秒首轮索敌",
		star.timer >= 0.3 - 1e-9 and star.timer <= 1.2 + 1e-9
		and preplant.timer >= 0.3 - 1e-9 and preplant.timer <= 1.2 + 1e-9
		and star.timer ~= preplant.timer)
	w:remove_plant(preplant, "shovel")
	local target = z(w, "NormalZombie", 3, 3)
	target.freeze_timer = 6
	local start = math.ceil(star.timer * 60 - 1e-9)
	for _ = 1, start do H.tick_once(w) end
	H.check(kind .. " 起手时只重抽 1.425–1.575 秒的下轮间隔",
		#w.projectiles == 0 and star.timer >= 1.425 - 1e-9 and star.timer <= 1.575 + 1e-9)
	target.charmed = true
	for _ = 1, 22 do H.tick_once(w) end
	H.eq(kind .. " 起手后第 22 步还在等待出弹事件", #w.projectiles, 0)
	H.tick_once(w)
	H.eq(kind .. " 起手后第 23 步按枪口释放五颗星，目标退场也照常发射", #w.projectiles, 5)
	local left = w.projectiles[3]
	H.near(kind .. " 出弹帧不补跑已结算的物理步", left and left.x, star.x - 0.5664 * w.board.cw / 1.35)
end

do
	local w = world({ "StarFruit" })
	local star = H.plant(w, "StarFruit", 5, 3)
	local first = math.ceil(star.timer * 60 - 1e-9)
	for _ = 1, first do H.tick_once(w) end
	local next_wait = star.timer
	H.check("空场的杨桃等待完整的下一轮索敌",
		next_wait >= 1.425 - 1e-9 and next_wait <= 1.575 + 1e-9 and #w.projectiles == 0)
	local target = z(w, "NormalZombie", 3, 3)
	target.freeze_timer = 6
	for _ = 1, math.ceil(next_wait * 60 - 1e-9) - 1 do H.tick_once(w) end
	H.eq("进入射线的目标仍需等索敌计时走完", #w.projectiles, 0)
	H.tick_once(w)
	w:remove_plant(star, "shovel")
	H.tick(w, 23 / 60)
	H.eq("起手后铲掉杨桃会取消待发的一轮", #w.projectiles, 0)
end

do
	local w = world({ "StarFruit" })
	local star = H.plant(w, "StarFruit", 5, 3)
	local target = z(w, "NormalZombie", 3, 3)
	target.freeze_timer = 6
	for _ = 1, math.ceil(star.timer * 60 - 1e-9) do H.tick_once(w) end
	local remaining = star.star_shot_left
	local before = w:hash()
	star.star_shot_left = nil
	H.check("锁步哈希包含杨桃待出弹状态", w:hash() ~= before)
	star.star_shot_left = remaining
	H.tick_once(w)
	star.snow_frozen_left = 3 / 60
	H.tick(w, 24 / 60)
	H.eq("冻结期间暂停已经起手的杨桃", #w.projectiles, 0)
	H.tick_once(w)
	H.eq("解冻后按剩余时长完成五向发射", #w.projectiles, 5)
end

do
	local w = world({ "StarFruit" })
	local star = H.plant(w, "StarFruit", 2, 3)
	local a = z(w, "NormalZombie", 1, 8)
	local b = z(w, "NormalZombie", 5, 8)
	local front = z(w, "NormalZombie", 3, 8)
	a.x, b.x = star.x + w.board.ch * 2 * math.sqrt(3), star.x + w.board.ch * 2 * math.sqrt(3)
	H.check("杨桃沿斜线索敌并同时发射五发", w:fire_projectile(star, Rules.plants.StarFruit)
		and #w.projectiles == 5)
	for _ = 1, 180 do
		w:update_projectiles(1 / 60)
	end
	H.check("右上和右下斜线命中", hp_lost(a) > 0 and hp_lost(b) > 0)
	H.check("同一行正前方的目标避开五条射线", hp_lost(front) == 0)
end
do
	local w = world({ "IronStar" })
	local star = H.plant(w, "IronStar", 5, 3)
	local door = z(w, "DoorZombie", 3, 3)
	local bucket = z(w, "BucketZombie", 2, 7)
	bucket.x = star.x + w.board.ch * math.sqrt(3)
	local shield, helmet = door.armor2_hp, bucket.armor_hp
	H.check("铁桶杨桃仍沿五个方向发射实体铁星", w:fire_projectile(star, Rules.plants.IronStar)
		and #w.projectiles == 5 and w.projectiles[1].kind == "star" and w.projectiles[1].iron_star)
	for _ = 1, 180 do w:update_projectiles(1 / 60) end
	H.check("向后的铁星一起扣除铁门和 80 点本体韧性",
		door.armor2_hp == 0 and hp_lost(door) == shield + 80)
	H.check("铁星对只有一类防具的铁桶僵尸仍造成 80 点伤害",
		bucket.armor_hp == helmet - 80 and hp_lost(bucket) == 80)
end
do
	local function fire(w, star)
		local fired = w:fire_projectile(star, Rules.plants.MagnetStar)
		for _ = 1, 36 do w:update_projectiles(0.02) end
		return fired
	end

	for _, sample in ipairs({
		{ "BucketZombie", 80, 0 }, { "BucketZombieDuck", 80, 0 },
		{ "FootballZombie", 80, 0 }, { "TallNutFootballZombie", 80, 0 },
		{ "BucketNutZombie", 80, 0 }, { "DoorZombie", 80, 80 },
		{ "LadderZombie", 80, 80 }, { "SuperLadderZombie", 80, 80 },
		{ "IronPeaDoorZombie", 80, 80 }, { "BucketPaper", 80, 80 },
		{ "ConeZombie", 40, 0 }, { "IronConeZombie", 40, 0 },
		{ "BlackFootball", 40, 0 }, { "ProtalZombie", 40, 40 },
		{ "PaperZombie", 40, 40 }, { "SnowShieldZombie", 40, 40 },
	}) do
		local w = world({ "MagnetStar" })
		local star = H.plant(w, "MagnetStar", 5, 3)
		local zombie = z(w, sample[1], 3, 3)
		local armor2 = zombie.armor2_hp
		H.check("磁性星向左命中 " .. sample[1], fire(w, star) and hp_lost(zombie) > 0)
		H.eq("磁性星对 " .. sample[1] .. " 的单发伤害", hp_lost(zombie), sample[2])
		H.eq("磁性星先扣 " .. sample[1] .. " 的二类防具", armor2 - zombie.armor2_hp, sample[3])
	end

	local w = night({ "Magnetshroom", "MagnetStar" })
	local magnet = H.plant(w, "Magnetshroom", 4, 3)
	local paper = z(w, "BucketPaper", 3, 3)
	magnet.magnet_timer = 0
	w:update_plants(0.02)
	H.eq("磁力菇只从铁桶读报吸走一类防具", paper.armor_hp, 1100)
	H.eq("铁桶读报的二类防具保留", paper.armor2_hp, 1100)
	local star = H.plant(w, "MagnetStar", 5, 3)
	H.check("磁性星在铁桶被吸走后仍可命中", fire(w, star))
	H.eq("铁桶被吸走后磁性星只扣 40 点二类防具", paper.armor2_hp, 1060)
end

H.section("星弹与冰封接触")
do
	local function one_star(w, plant, direction)
		local trigger = z(w, "NormalZombie", plant.row, plant.col - 2)
		assert(w:fire_projectile(plant, Rules.plants[plant.kind]))
		trigger.charmed = true
		for _, shot in ipairs(w.projectiles) do
			if direction == "upper_right" and shot.vx > 0 and shot.vy < 0
				or direction == "left" and shot.vx < 0
				or direction == "down" and shot.vx == 0 and shot.vy > 0 then
				w.projectiles = { shot }
				return
			end
		end
		error("missing star " .. direction)
	end

	local function frozen_nut(w, col, row)
		local plant = assert(w:place_preplant { id = "WallNut", col = col, row = row })
		assert(w:freeze_plant(plant))
		return w.plant_ice[col * 100 + row]
	end

	local w = world({ "StarFruit" })
	local star = H.plant(w, "StarFruit", 3, 3)
	local ice = frozen_nut(w, 5, 3)
	one_star(w, star, "upper_right")
	local target = z(w, "NormalZombie", 2, 5)
	w:update_projectiles(12 * 0.02)
	H.check("右上星在第 12 步擦过冰块外接框的角时继续飞行",
		ice.hp == 2000 and #w.projectiles == 1 and hp_lost(target) == 0)
	w:update_projectiles(8 * 0.02)
	H.check("擦过冰角的星弹仍能命中后方邻行的僵尸",
		ice.hp == 2000 and hp_lost(target) == 20 and #w.projectiles == 0)

	w = world({ "JackboxStar" })
	star = H.plant(w, "JackboxStar", 3, 3)
	ice = frozen_nut(w, 5, 2)
	one_star(w, star, "upper_right")
	w:update_projectiles(13 * 0.02)
	H.check("右上星在真正擦入邻行冰块前保留韧性与弹体", ice.hp == 2000 and #w.projectiles == 1)
	local same_row = z(w, "DoorZombie", 3, 5)
	local other_row = z(w, "NormalZombie", 2, 5)
	local door_hp = same_row.armor2_hp
	local witness_x = ice.x + 0.7 * w.board.cw / 1.35
	same_row.x, other_row.x = witness_x, witness_x
	w:update_projectiles(0.02)
	H.check("玩偶星第 14 步接触邻行冰块，冰块承受一发 40 伤害",
		ice.hp == 1960 and #w.projectiles == 0)
	H.check("冰块触发的玩偶星爆炸只对发射行结算",
		#H.events(w, "explode") == 1 and hp_lost(other_row) == 0)
	H.check("冰块触发的单次爆炸对铁门和本体各造成 40 伤害",
		hp_lost(same_row) == 80 and same_row.armor2_hp == door_hp - 40)

	w = H.world { scene = "Roof" }
	star = assert(w:place_preplant { id = "StarFruit", col = 8, row = 2 })
	ice = frozen_nut(w, 1, 1)
	one_star(w, star, "left")
	w:update_projectiles(2)
	H.eq("屋顶左向星穿过邻行冰块的物理重叠区时保留冰块韧性", ice.hp, 2000)

	w = H.world { scene = "Roof" }
	star = assert(w:place_preplant { id = "StarFruit", col = 8, row = 2 })
	one_star(w, star, "left")
	target = z(w, "NormalZombie", 1, 1)
	w:update_projectiles(2)
	H.eq("屋顶左向星穿过邻行普通僵尸的物理重叠区时保留其韧性", hp_lost(target), 0)

	w = H.world { scene = "Roof" }
	star = assert(w:place_preplant { id = "StarFruit", col = 8, row = 2 })
	one_star(w, star, "left")
	target = z(w, "ZombieBoss2", 1, 1)
	w:update_projectiles(2)
	H.eq("僵王的邻行身体接触仍会承受左向星伤害", hp_lost(target), 20)

	w = H.world { scene = "Roof" }
	star = assert(w:place_preplant { id = "StarFruit", col = 8, row = 2 })
	ice = frozen_nut(w, 4, 2)
	one_star(w, star, "left")
	w:update_projectiles(1)
	H.check("左向星可在屋顶命中同行冰块", ice.hp == 1980 and #w.projectiles == 0)

	H.section("星弹与浮出的潜水僵尸")
	w = H.world { scene = "Pool", pre = {
		{ id = "StarFruit", col = 4, row = 2 },
		{ id = "LilyPad", col = 4, row = 3 },
		{ id = "WallNut", col = 4, row = 3 },
	} }
	star = w:plant_at(4, 2)
	target = z(w, "SnorkleZombie", 3, 4)
	target.x = w.board:col_center(4) + 20
	for _ = 1, 68 do w:update_zombies(1 / 60) end
	H.eq("水上坚果让潜水僵尸进入露头啃咬", target.snorkel_phase, "eat")
	one_star(w, star, "down")
	local ux = w.board.cw / 1.35
	target.x = w.projectiles[1].x + 0.655 * ux
	w:update_projectiles(0.16)
	H.check("下向星擦过露头潜水僵尸的左缘时继续飞行",
		hp_lost(target) == 0 and #w.projectiles == 1)
	w.projectiles = {}
	one_star(w, star, "down")
	target.x = w.projectiles[1].x + 0.59 * ux
	w:update_projectiles(0.16)
	H.check("下向星进入露头潜水僵尸的左缘时扣 20 韧性",
		hp_lost(target) == 20 and #w.projectiles == 0)

	H.section("星弹与离地僵尸")
	w = world({ "StarFruit" })
	star = H.plant(w, "StarFruit", 6, 3)
	local pogo = z(w, "SuperPogoZombie", 3, 4)
	pogo.big_jump_vy, pogo.big_jump_height = 3, 0.5
	H.check("瓜跳大跳期间不会触发杨桃索敌", not w:fire_projectile(star, Rules.plants.StarFruit))
	local behind = z(w, "NormalZombie", 3, 2)
	one_star(w, star, "left")
	w:update_projectiles(1.2)
	H.check("左向星穿过大跳中的瓜跳后命中后方普通僵尸",
		hp_lost(pogo) == 0 and hp_lost(behind) == 20 and #w.projectiles == 0)

	pogo.charmed, behind.charmed = true, true
	local lifted = z(w, "NormalZombie", 3, 4)
	lifted.squash_launch_vy, lifted.squash_launch_height = 0.1, 0.35
	H.check("被窝瓜坚果弹起的目标仍可触发杨桃索敌", w:fire_projectile(star, Rules.plants.StarFruit))
	w.projectiles = {}
	one_star(w, star, "left")
	lifted.squash_launch_height = 0.5
	H.check("被弹高到射线以上后停止触发左向索敌", not w:star_search_target(star))
	w:update_projectiles(0.55)
	H.check("左向星与击飞后抬高的身体框相交时扣 20 韧性",
		hp_lost(lifted) == 20 and #w.projectiles == 0)
	w:remove_plant(star, "shovel")
	star = assert(w:place_preplant { id = "JackboxStar", col = 6, row = 3 })
	one_star(w, star, "left")
	w:update_projectiles(0.55)
	H.check("玩偶星接触被弹起的僵尸后结算 40 点爆炸伤害",
		hp_lost(lifted) == 60 and #w.projectiles == 0 and #H.events(w, "explode") == 1)

	H.section("星弹与重叠的僵尸")
	for _, first in ipairs({ "NormalZombie", "DoorZombie" }) do
		w = world({ "MagnetStar" })
		star = H.plant(w, "MagnetStar", 9, 3)
		local second = first == "NormalZombie" and "DoorZombie" or "NormalZombie"
		local earlier, later = z(w, first, 3, 6), z(w, second, 3, 6)
		local later_damage = second == "DoorZombie" and 80 or 40
		one_star(w, star, "left")
		w:update_projectiles(1)
		H.check(first .. " 先入场时，重叠处只有后入场的僵尸承受磁性星伤害",
			hp_lost(earlier) == 0 and hp_lost(later) == later_damage and #w.projectiles == 0)
	end

	H.section("星弹与行走中的僵尸")
	w = world({ "StarFruit" })
	star = H.plant(w, "StarFruit", 5, 3)
	star.timer = 10
	w.zombie_bite_rng = function() return 1 end
	one_star(w, star, "left")
	target = z(w, "NormalZombie", 3, 4)
	ux = w.board.cw / 1.35
	local normal = Rules.throw_lob.shadow_boxes.NormalZombie
	local left_edge = w.projectiles[1].x - (0.12 + Rules.star_flight.half_width) * ux
	target.x = left_edge + (0.0022 - normal[1] - normal[3] / 2) * ux
	H.tick_once(w)
	H.tick_once(w)
	H.check("星弹使用物理步提交的首帧慢走位移，擦入身体框边缘后扣 20",
		hp_lost(target) == 20 and #w.projectiles == 0)
end

H.section("猫尾草和磁力尖刺")
do
	local w = H.world({ scene = "Pool", deck = { "LilyPad", "CattailPlant" } })
	H.check("猫尾草不能直接种在水面", not w:can_plant(3, 4, "CattailPlant"))
	local lily = H.plant(w, "LilyPad", 3, 4)
	local cattail = H.plant(w, "CattailPlant", 3, 4)
	local near = z(w, "NormalZombie", 4, 4)
	local air = z(w, "BalloonZombie", 1, 5)
	H.check("猫尾草保留睡莲底座，连射两发优先飞向跨行气球",
		cattail.on == lily and w:fire_projectile(cattail, Rules.plants.CattailPlant)
		and #w.projectiles == 2 and w.projectiles[1].cattail_target == air and w.projectiles[2].cattail_target == air)
	for _ = 1, 180 do
		w:update_projectiles(1 / 60)
	end
	H.check("两发尖刺先打破气球再伤害本体", not air.flying and air.hp == 250 and hp_lost(near) == 0)
end
do
	local w = world({ "MagnetCactus" })
	local cactus = H.plant(w, "MagnetCactus", 3, 2)
	local air = z(w, "KirovZombie", 2, 5)
	local ground = z(w, "NormalZombie", 2, 4)
	local outside = z(w, "NormalZombie", 5, 4)
	for shot = 1, 10 do
		assert(w:fire_projectile(cactus, Rules.plants.MagnetCactus))
		for _ = 1, 120 do
			w:update_projectiles(1 / 60)
		end
		if shot == 9 then
			H.check("前九发干扰尖刺未击坠飞艇", air.interference == 9 and air.state ~= "die" and hp_lost(ground) == 0)
		end
	end
	H.check("第十发实际磁力尖刺启动飞艇坠落", air.kirov_crash_at and hp_lost(ground) == 0)
	H.tick(w, 1)
	H.check("飞艇坠落一秒后击中落点附近地面僵尸",
		air.state == "die" and ground.state == "die" and hp_lost(outside) == 0)
end

H.section("分裂")
do
	local w = world({ "SplitPea" })
	H.plant(w, "SplitPea", 5, 3)
	local back = z(w, "NormalZombie", 3, 2)
	local front = z(w, "NormalZombie", 3, 8)
	H.tick(w, 3.0)
	H.check("前向命中", hp_lost(front) > 0)
	H.check("后向命中", hp_lost(back) > 0)
end

H.section("入门豌豆融合的弹道")
do
	for _, sample in ipairs({
		{ kind = "DoubleShooter", frames = { 16, 32 } },
		{ kind = "GatlingPea", frames = { 20, 30, 40, 50 } },
	}) do
		local w = world { sample.kind }
		local plant = H.plant(w, sample.kind, 3, 3)
		local zombie = z(w, "NormalZombie", 3, 7)
		local first = math.ceil(plant.timer * 60 - 1e-9)
		for _ = 1, first do w:update_plants(1 / 60) end
		local expected, exact = 0, #w.projectiles == 0
		for frame = 1, sample.frames[#sample.frames] do
			w:update_plants(1 / 60)
			if frame == sample.frames[expected + 1] then expected = expected + 1 end
			exact = exact and #w.projectiles == expected
		end
		H.check(sample.kind .. " 按回调帧逐发出弹", exact)
		for _ = 1, 180 do w:update_projectiles(1 / 60) end
		H.eq(sample.kind .. " 连发分别命中", hp_lost(zombie), 20 * #sample.frames)
	end
	local w = world { "SplitPea" }
	local plant = H.plant(w, "SplitPea", 3, 3)
	local rear = z(w, "NormalZombie", 3, 2)
	local first = math.ceil(plant.timer * 60 - 1e-9)
	for _ = 1, first + 19 do w:update_plants(1 / 60) end
	H.check("裂荚射手可由身后敌人触发起手", plant.pea_shot_index == 1 and #w.projectiles == 0)
	rear.charmed = true
	w:update_plants(1 / 60)
	for _ = 1, 9 do w:update_plants(1 / 60) end
	H.check("裂荚第 20 帧向前和向后各发一枚，第 29 帧仍是两枚",
		#w.projectiles == 2 and w.projectiles[1].dir == 1 and w.projectiles[2].dir == -1 and w.projectiles[2].rebound)
	w:update_plants(1 / 60)
	H.check("裂荚第 30 帧再向后发射可回弹豌豆", #w.projectiles == 3
		and w.projectiles[3].dir == -1 and w.projectiles[3].rebound)
	local zombie = z(w, "NormalZombie", 3, 7)
	for _ = 1, 540 do w:update_projectiles(1 / 60) end
	H.eq("两发反向豌豆折回击中正面的目标", hp_lost(zombie), 60)

	w = world { "PeaSunflower" }
	plant = H.plant(w, "PeaSunflower", 3, 3)
	zombie = z(w, "NormalZombie", 3, 7)
	w:update_plants(7.01)
	H.check("豌豆向日葵产 25 阳光，射击单独等待出弹帧",
		w.suns[1] and w.suns[1].value == 25 and #w.projectiles == 0)
	H.check("生产的下一轮按 25 秒上下浮动 2 秒", plant.production_timer >= 22.9 and plant.production_timer <= 27)
	w:update_plants(19 / 60)
	H.eq("豌豆向日葵起手后第 19 帧尚未出弹", #w.projectiles, 0)
	w:update_plants(1 / 60)
	H.check("豌豆向日葵第 20 帧发射 30 伤害的阳光豌豆", #w.projectiles == 1 and w.projectiles[1].dmg == 30)
	for _ = 1, 2 do
		w:update_plants(plant.timer)
		w:update_plants(20 / 60)
	end
	H.check("只给第三发阳光豌豆标记阳光收益", #w.projectiles == 3 and not w.projectiles[1].sun_on_hit
		and not w.projectiles[2].sun_on_hit and w.projectiles[3].sun_on_hit)
	for _ = 1, 180 do w:update_projectiles(1 / 60) end
	H.check("三发造成 90 伤害且只额外掉落一次 5 阳光",
		hp_lost(zombie) == 90 and #w.suns == 2 and w.suns[2].value == 5)
end

do
	local w = world { "SplitPea" }
	local plant = H.plant(w, "SplitPea", 1, 3)
	w:fire_projectile(plant, Rules.plants.SplitPea, "pea_release", 2)
	local shot = w.projectiles[1]
	local left = w.board:col_center(1) - (5.2 / 1.35) * w.board.cw
	shot.x = 0
	w:update_projectiles(1 / 60)
	H.check("裂荚反向弹越过画面左缘后仍向左飞", shot.x < 0 and shot.dir == -1)
	shot.x = left
	w:update_projectiles(0)
	H.eq("裂荚反向弹到达子弹左界时尚未掉头", shot.dir, -1)
	w:update_projectiles(1 / 60)
	local turn_x = shot.x
	H.check("裂荚反向弹越界后留在实际越界位置并掉头", turn_x < left and shot.dir == 1)
	w:update_projectiles(1 / 60)
	H.check("裂荚折返弹在画面外继续向右飞", #w.projectiles == 1 and shot.x > turn_x and shot.x < 0)
end

do
	for _, sample in ipairs({
		{ scene = "Day", kind = "PeaShooter", dir = 1, muzzle_x = 0.414, half_width = 0.2 },
		{ scene = "Pool", kind = "SnowPea", dir = 1, muzzle_x = 0.414, half_width = 0.241 },
		{ scene = "Day", kind = "SplitPea", dir = -1, muzzle_x = -0.9703125, half_width = 0.2 },
	}) do
		local w = H.world({ scene = sample.scene, deck = { sample.kind } })
		local plant = H.plant(w, sample.kind, 4, 2)
		assert(w:fire_projectile(plant, Rules.plants[sample.kind], "pea_release", 2))
		local shot = w.projectiles[1]
		local start_x = shot.x
		local unit = w.board.cw / 1.35
		local step = unit * 6 / 60
		local hit_edge = (-0.099717 - sample.dir * (0.807934 / 2 + sample.half_width)) * unit
		H.near(sample.kind .. " 从 APK 出弹事件的横坐标起飞", start_x - plant.x, sample.muzzle_x * unit)
		local target = z(w, "NormalZombie", plant.row, 4)
		target.x = start_x + sample.dir * step * 26.5 - hit_edge
		for _ = 1, 26 do w:update_projectiles(1 / 60) end
		H.near(sample.kind .. " 以每秒 6 Unity 单位平射", shot.x, start_x + sample.dir * step * 26)
		H.eq(sample.kind .. " 到达碰撞区间前没有扣血", hp_lost(target), 0)
		w:update_projectiles(1 / 60)
		H.eq(sample.kind .. " 在首次进入碰撞区间时扣血", hp_lost(target), 20)
	end
end

do
	local w = world { "PeaShooter" }
	local plant = H.plant(w, "PeaShooter", 2, 3)
	local target = z(w, "NormalZombie", plant.row, 4)
	local uy = w.board.ch / w.board:unity_row_height()
	local edge_y = plant.y - (0.6003 + 0.2 + 1.973542 / 2 - 0.865342) * uy
	target.y = edge_y - 0.02 * uy
	assert(w:fire_projectile(plant, Rules.plants.PeaShooter, "pea_release"))
	w:update_projectiles(27 / 60)
	H.check("同行僵尸的身体在豌豆上方时飞过其脚下", hp_lost(target) == 0 and #w.projectiles == 1)
	target.y = edge_y + 0.02 * uy
	w:update_projectiles(1 / 60)
	H.eq("僵尸的下沿与弹体擦边即结算命中", hp_lost(target), 20)
end

do
	local w = world { "PeaShooter" }
	local plant = H.plant(w, "PeaShooter", 1, 3)
	local near = z(w, "NormalZombie", 3, 2)
	local far = z(w, "NormalZombie", 3, 3)
	assert(w:fire_projectile(plant, Rules.plants.PeaShooter, "pea_release"))
	w:update_projectiles(1)
	H.check("平射一步跨过两处碰撞区域时命中沿途第一个目标",
		hp_lost(near) == 20 and hp_lost(far) == 0 and #w.projectiles == 0)
end

do
	local w = world { "PeaShooter" }
	local plant = H.plant(w, "PeaShooter", 1, 3)
	local pole = z(w, "PolevaulterZombie", 3, 3)
	local normal = z(w, "NormalZombie", 3, 3)
	normal.x = pole.x + 2
	assert(w:fire_projectile(plant, Rules.plants.PeaShooter, "pea_release"))
	w:update_projectiles(1)
	H.check("普通僵尸的碰撞边缘更靠前时优先于站位更近的撑杆僵尸",
		hp_lost(normal) == 20 and hp_lost(pole) == 0)
end

do
	local World = require "src.battle.world"
	for _, impact in ipairs({ "命中僵尸", "飞出草坪" }) do
		local level = H.level { scene = "Day", sun = 150 }
		level.adventure = true
		local w = World.new(level)
		local target = impact == "命中僵尸" and z(w, "NormalZombie", 3, 6)
		local shot = { kind = "sun_pea", row = 3, x = target and target.x - 16 or w.board.right + 79,
			y = w.board:row_bottom(3) - 40, dmg = 30, sun_on_hit = true }
		w.projectiles[1] = shot
		w:update_projectiles(1 / 60)
		local sun = assert(w.suns[1])
		H.check(impact .. "时只在阳光豌豆的位置抛出一枚 5 阳光", #w.projectiles == 0
			and #w.suns == 1 and sun.value == 5 and sun.x == shot.x and sun.y == shot.y
			and not w:collect_id(sun.id) and w.sun == 150)
		w:update_suns(1 / 60)
		H.check(impact .. "后的首帧仍向上抛", sun.y < shot.y and w.sun == 150)
		for _ = 1, 120 do w:update_suns(1 / 60) end
		local arrivals = H.events(w, "sun_collect")
		H.check(impact .. "后阳光自动飞回并入账一次", #w.suns == 0 and w.sun == 155
			and #arrivals == 1 and arrivals[1].arrived)
	end
end

H.section("喷菇")
do
	local w = night({ "FumeShroom" })
	H.plant(w, "FumeShroom", 2, 2)
	local near = z(w, "NormalZombie", 2, 4)
	local far = z(w, "NormalZombie", 2, 9)
	H.tick(w, 1.0)
	H.check("4 格内命中", hp_lost(near) > 0)
	H.check("4 格外不命中", hp_lost(far) == 0)
end

do
	local w = night({ "FumeShroom" })
	local fume = H.plant(w, "FumeShroom", 2, 2)
	local door = z(w, "DoorZombie", 2, 4)
	local shield = door.armor2_hp
	local body = door.hp - shield
	local def = Rules.plants.FumeShroom
	w:fire_projectile(fume, def)
	H.eq("同一喷同时伤害铁门", door.armor2_hp, shield - def.dmg)
	H.eq("同一喷同时伤害铁门后的本体", door.hp - door.armor2_hp, body - def.dmg)
	for _ = 2, math.ceil(body / def.dmg) do
		w:fire_projectile(fume, def)
	end
	H.check("本体先归零时铁门僵尸死亡", door.state == "die")
end

do
	local w = night({ "FumeShroom" })
	local fume = H.plant(w, "FumeShroom", 2, 2)
	local reader = z(w, "BucketPaper", 2, 4)
	H.tick_once(w)
	local def = Rules.plants.FumeShroom
	local front = reader.armor2_hp
	local behind = reader.hp - front
	w:fire_projectile(fume, def)
	local damage = def.dmg * 2 // 3
	H.eq("大喷菇命中强化报纸时只扣减伤后的韧性", reader.armor2_hp, front - damage)
	H.eq("同一喷的绕盾伤害也按护甲减免", reader.hp - reader.armor2_hp, behind - damage)
end

H.section("胆小菇")
do
	local w = night({ "ScaredyShroom" })
	local plant = H.plant(w, "ScaredyShroom", 2, 2)
	local target = z(w, "NormalZombie", 2, 8)
	local nearby = z(w, "NormalZombie", 3, 3)
	H.tick(w, 2)
	H.eq("隔壁行的敌人靠近时停止开火", #w.projectiles, 0)
	H.eq("靠近时进入缩头状态", plant.anim, "scaredidle")
	H.eq("躲避期间远处目标未受伤", hp_lost(target), 0)
	nearby.charmed = true
	H.tick(w, 5)
	H.check("附近只有魅惑僵尸时恢复远射", hp_lost(target) > 0 and plant.anim ~= "scaredidle")
end

H.section("忧郁菇环形喷击")
do
	local w = night({ "GloomShroom" })
	local gloom = H.plant(w, "GloomShroom", 4, 3)
	local up = z(w, "NormalZombie", 2, 4)
	local front = z(w, "DoorZombie", 3, 5)
	local back = z(w, "NormalZombie", 3, 3)
	local far = z(w, "NormalZombie", 3, 7)
	local def = Rules.plants.GloomShroom
	gloom.timer = 0
	w:update_plants(1 / 60)
	local last = 0
	for pulse, frame in ipairs({ 36, 52, 68, 84 }) do
		for _ = last + 1, frame - 1 do
			w:update_plants(1 / 60)
		end
		H.eq(("第 %d 次喷击前一帧尚未结算"):format(pulse), hp_lost(up), (pulse - 1) * 20)
		w:update_plants(1 / 60)
		H.eq(("第 %d 帧发出烟圈"):format(frame), #H.events(w, "gloom_pulse"), pulse)
		H.eq(("第 %d 帧命中邻行"):format(frame), hp_lost(up), pulse * 20)
		last = frame
	end
	H.eq("身后邻格同样吃满四次喷击", hp_lost(back), 80)
	H.eq("同行远处超出射程", hp_lost(far), 0)
	H.check("每次喷击同时伤害铁门和后方本体",
		hp_lost(front) == 160 and front.armor2_hp == Rules.zombies.DoorZombie.armor2 - 80)
	for _ = 85, 113 do
		w:update_plants(1 / 60)
	end
	H.eq("到下一轮前只结算这四次喷击", hp_lost(up), 80)
end

H.section("抛物线溅射")
do
	local w = world({ "Cabbagepult" })
	local cabbage = H.plant(w, "Cabbagepult", 2, 3)
	local target = z(w, "DoorZombie", 3, 5)
	local neighbor = z(w, "NormalZombie", 4, 5)
	local behind = z(w, "NormalZombie", 3, 6)
	local shield = target.armor2_hp
	target.freeze_timer = 2
	H.check("卷心菜投手锁定本行最前方的地面目标", w:fire_projectile(cabbage, Rules.plants.Cabbagepult)
		and #w.projectiles == 1 and w.projectiles[1].arc_target.id == target.id)
	for _ = 1, 90 do
		w:update_projectiles(1 / 60)
	end
	H.check("卷心菜单体造成 40 伤害并绕过铁门", hp_lost(target) == 40 and target.armor2_hp == shield
		and hp_lost(neighbor) == 0 and hp_lost(behind) == 0)
end
do
	local w = H.world({ scene = "Roof", deck = { "Cabbagepult", "Umbrellaleaf" } })
	local cabbage = H.plant(w, "Cabbagepult", 2, 3)
	local umbrella = H.plant(w, "Umbrellaleaf", 6, 3)
	local roller = z(w, "MachineNutZombie", 3, 6)
	roller.x = umbrella.x + 10
	w:update_zombies(1 / 60)
	local stopped_x = roller.x
	H.check("遇保护伞停住的保龄球仍能被屋顶卷心菜锁定",
		roller.roll_stopped and w:fire_projectile(cabbage, Rules.plants.Cabbagepult))
	for _ = 1, 100 do w:update_projectiles(1 / 60) end
	H.check("投掷物落在已停住的机械保龄球原位并造成 40 伤害", roller.x == stopped_x and hp_lost(roller) == 40)
end

H.section("卷心菜保护伞投掷接力")
local function umbrella_roof()
	local Adventure = require "src.modes.adventure"
	local picks = {}
	for index, card in ipairs(Adventure.cards(40)) do
		if not card.secondary and (card.kind == "Cabbagepult" or card.kind == "Umbrellaleaf") then
			picks[#picks + 1] = index
		end
	end
	return assert(Adventure.plan(41, 40, picks))
end

do
	local Adventure = require "src.modes.adventure"
	local World = require "src.battle.world"
	local level = umbrella_roof()
	local assets = table.concat(Adventure.assets(level).usePlant, ",")
	H.check("第 41 关选齐素材时预载卷心菜保护伞",
		assets:find("CabbageUmbrella", 1, true) ~= nil)
	H.check("预置花盆和选入的保护伞足以预载保护伞花盆", assets:find("UmbrellaPot", 1, true) ~= nil)

	local function fuse(first, second)
		local w = World.new(level)
		local pot = w:plant_at(4, 3)
		assert(w:plant(4, 3, first) and w:plant(4, 3, second))
		local umbrella = w:plant_at(4, 3)
		H.check("从选中的两张卡双向融合卷心菜伞并保留花盆",
			umbrella.kind == "CabbageUmbrella" and umbrella.on == pot and umbrella.hp == 1000 and w.sun == 100)
		return w, umbrella
	end

	fuse("Umbrellaleaf", "Cabbagepult")
	local w, umbrella = fuse("Cabbagepult", "Umbrellaleaf")
	for _ = 1, 451 do w:tick(1 / 60) end
	assert(w:plant(2, 3, "Cabbagepult"))
	local later_umbrella = w:place_preplant { id = "CabbageUmbrella", row = 3, col = 6 }
	local cabbage = w:plant_at(2, 3)
	local vision = w.board:col_center(w.board.cols + 2.35 / 1.35)
	local far = z(w, "NormalZombie", 3, 9)
	far.x = vision
	H.check("投手在索敌上限处不启动攻击", not w:fire_projectile(cabbage, Rules.plants.Cabbagepult))
	far.x = vision - 0.01
	assert(w:fire_projectile(cabbage, Rules.plants.Cabbagepult))
	local shot = assert(w.projectiles[1])
	H.check("投手先瞄准前方最近的卷心菜保护伞", shot.lob_umbrella == umbrella)
	local near = z(w, "NormalZombie", 3, 7)
	near.freeze_timer = 1
	for _ = 1, 60 do w:update_projectiles(1 / 60) end
	H.check("到达菜伞前不加伤害也不命中", shot.dmg == 40 and near.hp == near.max_hp)
	local contact_frame = 60
	while shot.lob_umbrella and contact_frame < 90 do
		w:update_projectiles(1 / 60)
		contact_frame = contact_frame + 1
	end
	H.check("下降时先接触伞面，再以 70 伤害重投同行近敌",
		contact_frame < 90 and shot.x < umbrella.x and w.projectiles[1] == shot
		and shot.travel == 0.5 and shot.arc_target.id == near.id
		and shot.dmg == 70 and not shot.lob_umbrella and umbrella.anim == "block2")
	for _ = 1, 30 do w:update_projectiles(1 / 60) end
	H.check("接力弹只命中新目标一次，经过下一个菜伞不叠乘",
		hp_lost(near) == 70 and hp_lost(far) == 0 and later_umbrella.anim ~= "block" and #w.projectiles == 0)
end

do
	local w = require("src.battle.world").new(umbrella_roof())
	local plain_pot = w:plant_at(4, 3)
	H.check("空花盆上的第一张叶子保护伞按种植处理", not w:can_fuse(4, 3, "Umbrellaleaf"))
	assert(w:plant(4, 3, "Umbrellaleaf"))
	local leaf = w:plant_at(4, 3)
	H.check("叶子先种在普通花盆上", leaf.kind == "Umbrellaleaf" and leaf.on == plain_pot and w.sun == 200)
	for _ = 1, 451 do w:tick(1 / 60) end
	H.check("上层没有配方时可提示和执行花盆融合", w:can_fuse(4, 3, "Umbrellaleaf"))
	local sun_count = #w.suns
	assert(w:plant(4, 3, "Umbrellaleaf"))
	local pot = leaf.on
	H.check("第二张叶子原位融合下层花盆并保留上株", plain_pot._removed and pot.kind == "UmbrellaPot"
		and pot.occupant == leaf and w:plant_at(4, 3) == leaf)
	local refund = w.suns[#w.suns]
	H.check("融合按卡片扣费，返还的 25 阳光从伞盆弹出", w.sun == 100 and #w.suns == sun_count + 1
		and refund.value == 25 and refund.x == pot.x and not w:collect(refund))
	for _ = 1, 150 do w:update_suns(1 / 60) end
	H.eq("屋顶天降与伞盆退款自动分别入账", w.sun, 150)
	assert(w:plant(4, 3, "Cabbagepult"))
	local umbrella = w:plant_at(4, 3)
	local cabbage = w:place_preplant { id = "Cabbagepult", row = 3, col = 2 }
	H.check("随后叠种卷心菜得到有伞盆承托的菜伞", umbrella.kind == "CabbageUmbrella" and umbrella.on == pot
		and pot.occupant == umbrella and w.sun == 50)
	local original = z(w, "NormalZombie", 3, 8)
	local near = z(w, "NormalZombie", 2, 5)
	local outside = z(w, "NormalZombie", 1, 4)
	near.freeze_timer = 1
	assert(w:fire_projectile(cabbage, Rules.plants.Cabbagepult))
	for _ = 1, 120 do w:update_projectiles(1 / 60) end
	H.check("伞盆可接力到相邻行，更近的隔行敌人不参与",
		hp_lost(near) == 70 and hp_lost(original) == 0 and hp_lost(outside) == 0)

	assert(w:fire_projectile(cabbage, Rules.plants.Cabbagepult))
	original.state, near.state = "die", "die"
	local beyond = z(w, "NormalZombie", 3, 10)
	beyond.x = w.board:col_center(w.board.cols + 2.35 / 1.35)
	for _ = 1, 90 do w:update_projectiles(1 / 60) end
	local shot = assert(w.projectiles[1])
	H.check("索敌上限处的僵尸不触发增伤，菜伞以原伤害向本行末列抛出",
		shot.dmg == 40 and shot.travel == 0.5 and shot.arc_target.x == w.board:col_center(w.board.cols))
	for _ = 1, 30 do w:update_projectiles(1 / 60) end
	H.check("空抛结束后清理原来的子弹", #w.projectiles == 0)

	local zombie = z(w, "NormalZombie", 3, 4)
	w:update_plants(1 / 60)
	H.near("伞盆将菜伞击退距离增至 3 Unity 单位", zombie.x, umbrella.x + 3 / 1.35 * w.board.cw)
	H.check("菜伞击退扣自身 100 韧性，僵尸不受伤也不被黄油定身",
		umbrella.hp == 900 and hp_lost(zombie) == 0 and not zombie.butter_timer)
end

do
	local w = require("src.battle.world").new(umbrella_roof())
	local pot = w:plant_at(4, 3)
	w:place_preplant { id = "Cabbagepult", row = 3, col = 4 }
	local shell = w:place_preplant { id = "Pumpkin", row = 3, col = 4 }
	assert(w:plant(4, 3, "Umbrellaleaf"))
	H.check("南瓜内的卷心菜优先融合，同时保留南瓜和普通花盆", w:plant_at(4, 3) == shell
		and shell.on.kind == "CabbageUmbrella" and shell.on.on == pot)
end

do
	local w = H.world({ scene = "Roof" })
	local cabbage = w:place_preplant { id = "GoldCabbage", row = 3, col = 2 }
	local umbrella = w:place_preplant { id = "CabbageUmbrella", row = 3, col = 4 }
	local zombie = z(w, "NormalZombie", 3, 7)
	assert(w:fire_projectile(cabbage, Rules.plants.GoldCabbage))
	H.check("金卷心菜也能瞄准接力植物", w.projectiles[1].lob_umbrella == umbrella)
	w:remove_plant(umbrella, "shovel")
	local replacement = w:place_preplant { id = "CabbageUmbrella", row = 3, col = 4 }
	for _ = 1, 90 do w:update_projectiles(1 / 60) end
	H.check("补种的菜伞接不到原定目标的子弹，子弹越过瞄准点继续下落",
		#w.projectiles == 1 and replacement.anim ~= "block2" and hp_lost(zombie) == 0)
	for _ = 1, 20 do w:update_projectiles(1 / 60) end
	H.check("错过保护伞的金卷心菜弹落地后消失", #w.projectiles == 0 and hp_lost(zombie) == 0)
end

do
	local function cast()
		local w = H.world { scene = "Roof" }
		local cabbage = w:place_preplant { id = "GoldCabbage", row = 2, col = 2 }
		local target = z(w, "BucketZombie", 3, 9)
		target.freeze_timer = 6
		w:release_gold_power(cabbage, Rules.plants.GoldCabbage)
		return w, target
	end

	for _, body in ipairs({ 300, 301 }) do
		local w, target = cast()
		local blocker = z(w, "DoorZombie", 3, 8)
		blocker.x = target.x - 0.6 * w.board.cw
		blocker.hp = blocker.armor2_hp + body
		blocker.max_hp = blocker.hp
		for _ = 1, 110 do w:update_projectiles(1 / 60) end
		H.check("大招先打到同路拦截者，原目标不扣血 " .. body,
			hp_lost(target) == 0 and #w.projectiles == 0)
		if body == 300 then
			H.eq("本体恰好 300 时斩杀持门僵尸", blocker.state, "die")
		else
			H.check("本体超过 300 时扣 160，铁门保持完好",
				blocker.armor2_hp == 1100 and blocker.hp == blocker.armor2_hp + 141)
		end
	end

	local w, target = cast()
	target.x = w.board:col_center(2)
	for _ = 1, 110 do w:update_projectiles(1 / 60) end
	local hits = 0
	for _, event in ipairs(w.events) do
		if event.type == "hit" and event.kind == "gold_cabbage" then hits = hits + 1 end
	end
	H.check("金卷心菜大招落空只产生一次落地特效", hits == 1 and #w.projectiles == 0 and hp_lost(target) == 0)
end

do
	local w = H.world({ scene = "Roof" })
	local melon = w:place_preplant { id = "Melonpult", row = 3, col = 2 }
	local umbrella = w:place_preplant { id = "CabbageUmbrella", row = 3, col = 4 }
	local target = z(w, "NormalZombie", 3, 5)
	local adjacent = z(w, "NormalZombie", 4, 4)
	assert(w:fire_projectile(melon, Rules.plants.Melonpult))
	w:remove_plant(umbrella, "shovel")
	for _ = 1, 110 do w:update_projectiles(1 / 60) end
	local hits = H.events(w, "hit")
	H.check("未接到的西瓜落地只碎裂一次，附近敌人只受溅射伤害", #w.projectiles == 0
		and #hits == 1 and hits[1].kind == "melon" and hp_lost(target) == 26 and hp_lost(adjacent) == 26)
end

do
	local w = H.world({ scene = "Roof" })
	local cabbage = w:place_preplant { id = "Cabbagepult", row = 3, col = 2 }
	w:place_preplant { id = "CabbageUmbrella", row = 3, col = 4 }
	local zombie = z(w, "NormalZombie", 3, 4.7)
	zombie.freeze_timer = 1
	assert(w:fire_projectile(cabbage, Rules.plants.Cabbagepult))
	local shot = w.projectiles[1]
	for _ = 1, 90 do
		w:update_projectiles(1 / 60)
		if not shot.lob_umbrella then break end
	end
	H.check("菜伞向近身僵尸重投时采用 0.1 秒飞行时间", shot.travel == 0.1 and shot.arc_target.id == zombie.id)
	for _ = 1, 6 do w:update_projectiles(1 / 60) end
	H.check("近身重投只命中一次", hp_lost(zombie) == 70 and #w.projectiles == 0)
end

do
	local w = world({ "Melonpult" })
	H.plant(w, "Melonpult", 2, 3)
	local same = z(w, "NormalZombie", 3, 5)
	local adj = z(w, "NormalZombie", 2, 5)
	H.tick(w, 4.0)
	H.check("落点本行受伤", hp_lost(same) > 0)
	H.check("落点邻行溅射", hp_lost(adj) > 0)
end

H.section("斜坡弹道")
do
	local w = H.world({ scene = "Roof" })
	local board = w.board
	local crest = board:col_center(1) + 6.3 / 1.35 * board.cw
	H.near("原版屋顶坡顶在左数第 5 又 2/3 列的中心坐标", board:roof_land_height(crest), 0)
	H.near("坡顶左侧一格的地面低 0.297 Unity 单位",
		board:roof_land_height(crest - board.cw), -0.297)
	H.near("坡顶右侧一格保持平地", board:roof_land_height(crest + board.cw), 0)
	local roller = z(w, "MachineNutZombie", 3, 7)
	local x, y, _, h = w:lob_body_box(roller)
	H.near("机械保龄球碰撞框居中并使用 Shadow 的纵向偏移", x, roller.x)
	H.near("机械保龄球碰撞中心高于屋顶 Shadow 0.625 单位，站位另抬高 0.3",
		(roller.y - y) * 1.45 / board.ch, 0.925)
	H.near("机械保龄球碰撞框顶边按屋顶 1.45 单位格高换算",
		(roller.y - y + h / 2) * 1.45 / board.ch, 1.658691)
	local giant = z(w, "IronGargantuar", 3, 7)
	local right = w:lob_body_box(giant)
	giant.flip = true
	local left = w:lob_body_box(giant)
	H.near("机械巨人掉头时绕 Shadow 镜像碰撞框横向偏移",
		(right - left) * 1.35 / board.cw, 2 * 0.065880)
end

do
	local w = H.world({ scene = "Roof", deck = { "Cabbagepult" } })
	local board = w.board
	local thrower = H.plant(w, "Cabbagepult", 2, 3)
	local zombie = z(w, "NormalZombie", 3, 7)
	zombie.freeze_timer = 4
	local start_y = zombie.y - 0.3 * board.ch / 1.45
	local height_change = 0.297 * board.ch / 1.45
	w:update_zombies(1 / 60)
	H.near("屋顶僵尸生成时已按地面加 0.30 定位", zombie.roof_shadow_y, start_y)
	zombie.x = board:col_center(1) + (6.3 / 1.35 - 1) * board.cw
	w:update_zombies(1 / 60)
	local shadow = start_y + height_change / 60
	local _, center_y, _, height = w:lob_body_box(zombie)
	local top = board:physics_y(zombie.x, center_y - height / 2)
	H.near("坡面第一帧的投掷碰撞框只下降高度差的 1/60",
		top, shadow - (0.865342 + 1.973542 / 2) * board.ch / 1.45)
	assert(w:fire_projectile(thrower, Rules.plants.Cabbagepult))
	local shot = w.projectiles[1]
	H.near("普通僵尸冻结后屋顶落点瞄准当前顶边，坡面贴地量不参与预判",
		board:physics_y(shot.arc_target.x, shot.arc_target.y), top)
	for _ = 1, 59 do w:update_zombies(1 / 60) end
	H.near("屋顶站位逐帧逼近地面", zombie.roof_shadow_y, start_y + height_change * (1 - (59 / 60) ^ 60))
end

do
	local level = H.level({ scene = "Roof", deck = { "Pot", "PeaShooter", "Cabbagepult" } })
	level.roof_rules = true
	local w = require("src.battle.world").new(level)
	for _, pos in ipairs({ { 2, 3 }, { 2, 4 }, { 7, 5 } }) do
		w:place_preplant { id = "Pot", col = pos[1], row = pos[2] }
	end
	local flat = H.plant(w, "PeaShooter", 2, 3)
	local lob = H.plant(w, "Cabbagepult", 2, 4)
	local plateau = w:place_preplant { id = "PeaShooter", col = 7, row = 5 }
	local too_far = z(w, "NormalZombie", 3, 5)
	local across = z(w, "NormalZombie", 4, 6)
	across.freeze_timer = 2
	local far_in_flat = z(w, "NormalZombie", 5, 10)
	H.check("斜坡豌豆仍用通用视野向远处僵尸起手", w:pea_has_target(flat, Rules.plants.PeaShooter))
	assert(w:fire_projectile(flat, Rules.plants.PeaShooter, "pea_release"))
	local pea = w.projectiles[1]
	local start_x, screen_y = pea.x, w.board:screen_y(pea.x, pea.y)
	local ux = w.board.cw / 1.35
	for _ = 1, 14 do w:update_projectiles(1 / 60) end
	H.check("斜坡豌豆第 11 次物理更新后仍在飞行", #w.projectiles == 1 and hp_lost(too_far) == 0)
	H.near("仍在斜坡的弹体剩余高度为 0.0096 单位", pea.roof_height, 0.0096)
	H.near("飞行 11 个物理步共前进 1.32 单位", pea.x, start_x + 1.32 * ux)
	H.near("斜坡豌豆出膛后保持水平", w.board:screen_y(pea.x, pea.y), screen_y)
	w:update_projectiles(1 / 60)
	H.check("斜坡豌豆在第 12 个物理步开始时原地落地",
		#w.projectiles == 0 and math.abs(pea.x - start_x - 1.32 * ux) < 1e-6 and hp_lost(too_far) == 0)

	local close = z(w, "NormalZombie", 3, 3)
	assert(w:fire_projectile(flat, Rules.plants.PeaShooter))
	assert(w:fire_projectile(lob, Rules.plants.Cabbagepult))
	assert(w:fire_projectile(plateau, Rules.plants.PeaShooter))
	for _ = 1, 180 do
		w:update_projectiles(1 / 60)
	end
	H.check("斜坡近处、平顶和投掷照常命中", hp_lost(close) == 20 and hp_lost(too_far) == 0
		and hp_lost(across) == 40 and hp_lost(far_in_flat) == 20)
end

do
	local w = H.world({ scene = "Roof" })
	local plant = w:place_preplant { id = "PeaShooter", col = 5, row = 3 }
	local target = z(w, "NormalZombie", 3, 8)
	assert(w:fire_projectile(plant, Rules.plants.PeaShooter))
	local shot = w.projectiles[1]
	for _ = 1, 20 do w:update_projectiles(1 / 60) end
	H.check("靠近坡顶出膛的豌豆可以飞过旧的限距", #w.projectiles == 1
		and shot.x > plant.x + 1.2 * w.board.cw and w.board:roof_land_height(shot.x) == 0)
	H.near("进入平顶后的高度在最后一次坡上物理步之后保持不变", shot.roof_height, 0.168)
	for _ = 1, 40 do w:update_projectiles(1 / 60) end
	H.eq("飞过坡顶的豌豆能打中远处目标", hp_lost(target), 20)

	assert(w:fire_projectile(plant, Rules.plants.PeaShooter))
	shot = w.projectiles[1]
	local before_crest = w.board:col_center(1) + w.board.cw * (6.3 / 1.35) - 5
	shot.x, shot.roof_height = before_crest, 0.02
	w:update_projectiles(0.02)
	H.check("距坡顶不足一物理步也先扣完整的高度，再决定能否前进",
		#w.projectiles == 0 and shot.x == before_crest)
end

do
	local w = H.world({ scene = "Roof" })
	local plant = w:place_preplant { id = "SplitPea", col = 3, row = 3 }
	assert(w:fire_projectile(plant, Rules.plants.SplitPea, "pea_release", 2))
	local shot = w.projectiles[1]
	local start_x = w.board:col_center(1) - w.board.cw * (5.2 / 1.35) + 1
	shot.x = start_x
	w:update_projectiles(0.02)
	H.check("反向坡弹下坡并越过左界后折返", shot.dir == 1 and shot.x < start_x)
	H.near("下坡的物理步增加 0.0264 单位剩余高度", shot.roof_height, 0.3264)
	w:update_projectiles(0.02)
	H.near("折返上坡抵消下坡增加的高度", shot.roof_height, 0.3)
end

do
	local w = H.world { scene = "Roof" }
	local shooter = w:place_preplant { id = "PeaShooter", col = 5, row = 3 }
	local ux = w.board.cw / 1.35
	w:update_projectiles(0.015)
	assert(w:fire_projectile(shooter, Rules.plants.PeaShooter, "pea_release"))
	local first = w.projectiles[1]
	local start_x = first.x
	w:update_projectiles(0.003)
	assert(w:fire_projectile(shooter, Rules.plants.PeaShooter, "pea_release"))
	local second = w.projectiles[2]
	H.check("不同时间离手的屋顶豌豆在首个全局物理步前都留在枪口",
		first.x == start_x and second.x == start_x)
	w:update_projectiles(0.002)
	H.near("屋顶豌豆沿用空场累计的全局物理相位", first.x, start_x + 0.12 * ux)
	H.near("稍晚离手的屋顶豌豆在同一物理步推进", second.x, first.x)
	H.near("同一步离开枪口的两枚屋顶豌豆高度一致", second.roof_height, first.roof_height)
end

do
	local w = H.world { scene = "Roof" }
	local shooter = w:place_preplant { id = "PeaShooter", col = 5, row = 3 }
	local ux = w.board.cw / 1.35
	shooter.pea_shot_index = 1
	shooter.pea_shot_age = Rules.pea_shot_frames.PeaShooter[1] - 1
	w:tick(0.02)
	local shot = assert(w.projectiles[1])
	local start_x = shooter.x + Rules.flat_pea_muzzles.PeaShooter[1] * ux
	H.near("动画发射帧中新弹不补跑已经结算的物理步", shot.x, start_x)
	H.near("屋顶新弹在发射帧保留完整初始高度", shot.roof_height, 0.3)
	w:tick(0.02)
	H.near("屋顶新弹在发射后的下一个物理步推进", shot.x, start_x + 0.12 * ux)
end

do
	local w = H.world { scene = "Roof" }
	local shooter = w:place_preplant { id = "SplitPea", col = 3, row = 3 }
	assert(w:fire_projectile(shooter, Rules.plants.SplitPea, "pea_release", 2))
	local shot = w.projectiles[1]
	local ux = w.board.cw / 1.35
	local start_x = w.board:col_center(1) - 5.2 * ux + 1
	shot.x = start_x
	w:update_projectiles(0.04)
	H.check("一次更新含两个物理步时第一步折返，第二步向右飞", shot.dir == 1)
	H.near("跨越折返点的两个物理步抵消水平位移", shot.x, start_x)
	H.near("批量推进时也在折返后的第一步扣除上坡高度", shot.roof_height, 0.3)
end

do
	local w = H.world { scene = "Roof" }
	local umbrella = w:place_preplant { id = "MelonUmbrella", col = 3, row = 3 }
	local shooter = z(w, "PeaShooterZombie", 3, 8)
	local ux = w.board.cw / 1.35
	w:fire_zombie_flat(shooter, Rules.zombies.PeaShooterZombie, "zpea")
	local shot = w.projectiles[1]
	H.eq("敌方豌豆在屋顶向左离手也有初始高度", shot.roof_height, 0.3)
	local cx, cy, half_width = w:plant_collision_box(umbrella)
	local start_x = cx + half_width + 0.25 * ux
	shot.x, shot.contact_y, shot.roof_height = start_x, cy, 0.6
	shot.y = cy - w.board:physics_y(start_x, 0)
	w:update_projectiles(0.02)
	H.check("西瓜伞反弹成功，继承来弹的基础伤害和步末位置",
		#w.projectiles == 1 and shot.dir == 1 and not shot.zombie_bullet and umbrella.umbrella_energy == 20)
	H.near("反弹起点是来弹物理步结束时的坐标", shot.x, start_x - 0.12 * ux)
	H.near("向左下坡获得的相对高度在反弹时保留", shot.roof_height, 0.6264)
	w:update_projectiles(0.02)
	H.near("反弹下一物理步沿上坡原路返回", shot.x, start_x)
	H.near("反弹下一物理步扣除完整坡面高度", shot.roof_height, 0.6)
end

do
	local w = H.world { scene = "Roof" }
	local umbrella = w:place_preplant { id = "MelonUmbrella", col = 4, row = 3 }
	local shooter = z(w, "PeaShooterZombie", 3, 8)
	w:fire_zombie_flat(shooter, Rules.zombies.PeaShooterZombie, "zpea")
	local shot = w.projectiles[1]
	local _, canopy_y = w:plant_collision_box(umbrella)
	shot.contact_y = canopy_y
	shot.y = canopy_y - w.board:physics_y(shot.x, 0)
	for _ = 1, 100 do
		w:update_projectiles(1 / 60)
		if shot.dir == 1 and w.board:roof_land_height(shot.x) == 0 then break end
	end
	H.check("来弹与坡面伞身重叠时沿用剩余高度越过坡顶",
		shot.dir == 1 and umbrella.umbrella_energy == 20 and w.projectiles[1] == shot
		and w.board:roof_land_height(shot.x) == 0)
end

do
	local w = H.world { scene = "Roof" }
	local pot = w:place_preplant { id = "Pot", col = 4, row = 3 }
	local umbrella = w:place_preplant({ id = "MelonUmbrella", col = 4, row = 3 }, pot)
	local shooter = z(w, "PeaShooterZombie", 3, 8)
	local board = w.board
	local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
	local shadow_y = board:physics_y(shooter.x, board:zombie_shadow_y(shooter))
	w:fire_zombie_flat(shooter, Rules.zombies.PeaShooterZombie, "zpea")
	local shot = w.projectiles[1]
	H.near("普通僵尸豌豆从平顶枪口向左离手", (shooter.x - shot.x) / ux, 0.7268)
	H.near("屋顶僵尸豌豆沿用标定的离手高度", (shadow_y - shot.contact_y) / uy, 1.15)
	for _ = 1, 100 do w:update_projectiles(1 / 60) end
	H.check("从平顶射出的豌豆经过坡上第 4 列时掠过西瓜伞",
		shot.x < umbrella.x and shot.dir == -1 and not umbrella.umbrella_energy
		and umbrella.hp == 2000 and shooter.hp == 270)
	shooter.charmed = true
	w:fire_zombie_flat(shooter, Rules.zombies.PeaShooterZombie, "zpea")
	local turned = w.projectiles[#w.projectiles]
	H.near("魅惑右射镜像枪口并前移 0.4 Unity 单位", (turned.x - shooter.x) / ux, 1.1268)
	H.near("魅惑改朝向时保持同一离手高度", turned.contact_y, shot.contact_y)
end

do
	local level = H.level({ scene = "Roof" })
	level.adventure = true
	local w = require("src.battle.world").new(level)
	local plant = w:place_preplant { id = "PeaSunflower", col = 2, row = 3 }
	plant.sun_shots = 2
	assert(w:fire_projectile(plant, Rules.plants.PeaSunflower, "pea_release"))
	for _ = 1, 45 do w:update_projectiles(1 / 60) end
	H.check("第三发阳光豌豆在屋顶落地时只抛一枚 5 阳光",
		#w.projectiles == 0 and #w.suns == 1 and w.suns[1].value == 5)
end

H.section("玉米粒和黄油")
for _, choice in ipairs({ "kernel", "butter" }) do
	local w = H.world({ scene = "Roof", deck = { "Cornpult" } })
	local plant = H.plant(w, "Cornpult", 3, 2)
	local butter = choice == "butter"
	local draws = {}
	w.rng = function(n)
		draws[#draws + 1] = n
		if n == 1001 then return butter and n or 1 end
		return butter and 1 or n
	end
	plant.timer = 0
	H.tick_once(w)
	H.check("玉米空行时仍重抽时间，等待中的目标不会触发额外抽签",
		table.concat(draws, ",") == "1001" and plant.anim == "idle" and #w.projectiles == 0)
	H.near("玉米检测周期在 2.85 到 3.15 秒之间", plant.timer, butter and 3.15 or 2.85)
	local target = z(w, "BucketZombie", 2, 8)
	target.freeze_timer = 3
	H.tick(w, 1 / 60)
	H.check("空行抽签后刚入场的目标等待下一次检测", #draws == 1 and #w.projectiles == 0)
	plant.timer = 0
	H.tick_once(w)
	H.check("玉米在起手时抽选对应的动画和弹种",
		table.concat(draws, ",") == "1001,1001,4" and plant.anim == (butter and "shoot2" or "shoot")
		and #w.projectiles == 0)
	H.tick(w, 19 / 60)
	H.check("第 20 帧前玉米仍未出手", #draws == 3 and #w.projectiles == 0)
	target.x = w.board:col_center(9)
	H.tick_once(w)
	local shot = w.projectiles[1]
	local center = w:lob_body_box(target)
	H.check("玉米第 20 帧按出手时的目标碰撞框发射，弹种保持不变",
		shot and shot.kind == choice and shot.travel == 1.5 and shot.arc_target.x == center and #draws == 3)
	H.tick(w, 45 / 60)
	H.check("玉米掠过弹道顶点时未扣除铁桶韧性", target.armor_hp == 1100 and #w.projectiles == 1)
	while target.armor_hp == 1100 and shot.progress < 1 do H.tick_once(w) end
	H.check("玉米下降接触铁桶即结算伤害和黄油定身", shot.progress < 1 and target.hp - target.armor_hp == 270
		and target.armor_hp == (butter and 1060 or 1080) and ((target.butter_timer or 0) > 0) == butter)
end

for _, kind in ipairs({ "kernel", "butter" }) do
	local w = H.world({ scene = "Roof" })
	local plant = w:place_preplant { id = "Cornpult", row = 3, col = 2 }
	local first = z(w, "BucketZombie", 3, 6)
	local following = { z(w, "BucketZombie", 3, 6.7), z(w, "BucketZombie", 3, 7.1),
		z(w, "BucketZombie", 3, 7.1) }
	first.freeze_timer = 3
	plant.lob_kind = kind
	assert(w:fire_projectile(plant, Rules.plants.Cornpult, "lob_release"))
	local shot = w.projectiles[1]
	while shot.lob_hit_count == nil and shot.progress < 1 do w:update_projectiles(1 / 60) end
	H.check(kind .. " 第一次下降命中后向上弹起，横速减半",
		w.projectiles[1] == shot and shot.lob_vy < 0 and shot.lob_hit_count == 1
		and math.abs(shot.lob_vx - (shot.arc_target.x - shot.start_x) / (2 * shot.travel)) < 1e-9)
	for _ = 1, 90 do w:update_projectiles(1 / 60) end
	local damage = kind == "kernel" and 20 or 40
	H.check(kind .. " 一发最多撞三只且不会重复命中同一只",
		#w.projectiles == 0 and hp_lost(first) == damage and hp_lost(following[1]) == damage
		and hp_lost(following[2]) == damage and hp_lost(following[3]) == 0)
end

do
	local w = H.world({ scene = "Roof", deck = { "Cornpult" } })
	w:place_preplant { id = "CornPot", row = 2, col = 3 }
	local plant = H.plant(w, "Cornpult", 3, 2)
	local target = z(w, "NormalZombie", 2, 4)
	target.x = plant.x + 0.4 * w.board.cw
	w.rng = function(n) assert(n == 2); return 1 end
	assert(w:fire_projectile(plant, Rules.plants.Cornpult))
	local shot = w.projectiles[1]
	H.check("玉米盆把黄油概率提高到一半，贴身时飞行 0.1 秒",
		shot.kind == "butter" and shot.travel == 0.1)
	target.x = w.board:col_center(6)
	w:update_projectiles(0.1)
	H.check("目标离开出手时预计落点后不再受到黄油伤害", hp_lost(target) == 0 and not target.butter_timer)
end

do
	local w = H.world({ scene = "Roof", deck = { "Cornpult" } })
	local plant = H.plant(w, "Cornpult", 3, 2)
	local target = z(w, "NormalZombie", 2, 6)
	plant.timer = 0
	w.rng = function(n) return n == 4 and 1 or 501 end
	H.tick_once(w)
	target.row = 3
	H.tick(w, 20 / 60)
	local shot = w.projectiles[1]
	H.check("目标换行后依旧在出手帧向本路末端投出已选中的黄油",
		shot and shot.kind == "butter" and shot.arc_target.row == 2
		and shot.arc_target.x == w.board:col_center(w.board.cols))
end

do
	local w = world({ "Cornpult" })
	local plant = H.plant(w, "Cornpult", 3, 2)
	local target = z(w, "DoorZombie", 2, 6)
	local other = z(w, "NormalZombie", 3, 6)
	target.state = "attack"
	local shield = target.armor2_hp
	w.rng = function(n) assert(n == 4); return 4 end
	assert(w:fire_projectile(plant, Rules.plants.Cornpult))
	w:update_projectiles(3)
	H.check("玉米粒单体造成 20 伤害并越过铁门", hp_lost(target) == 20 and target.armor2_hp == shield
		and hp_lost(other) == 0 and not target.butter_timer)
	w.rng = function(n) assert(n == 4); return 1 end
	assert(w:fire_projectile(plant, Rules.plants.Cornpult))
	w:update_projectiles(3)
	H.check("黄油额外造成 40 伤害，定身 4 秒但不冻结", hp_lost(target) == 60 and target.butter_timer == 4
		and target.freeze_timer == 0 and not target.cold)
	local x = target.x
	for _ = 1, 240 do
		w:update_zombies(1 / 60)
	end
	H.eq("四秒内僵尸不会移动", target.x, x)
	w:update_zombies(1 / 60)
	w:step_zombie_physics(0.02)
	H.check("黄油结束后在物理步恢复移动", target.x < x)

	w.rng = function(n)
		if n == 301 then return 151 end
		assert(n == 4)
		return 1
	end
	local pogo = z(w, "PogoZombie", 2, 5)
	pogo.state = "attack"
	assert(w:fire_projectile(plant, Rules.plants.Cornpult))
	w:update_projectiles(3)
	H.check("持杆跳跳承受黄油伤害但免疫定身", hp_lost(pogo) == 40 and not pogo.butter_timer)
end

H.section("银、金玉米钱币黄油")
do
	local dt = 1 / 60
	local function setup(kind, pot_kind, roll)
		local level = H.level { scene = "Roof" }
		level.adventure, level.money = true, 3000
		local w = require("src.battle.world").new(level)
		w:place_preplant { id = pot_kind or "Pot", row = 3, col = 2 }
		local corn = w:place_preplant { id = kind, row = 3, col = 2 }
		local target = z(w, "NormalZombie", 3, 7)
		target.freeze_timer = 3
		local draws = {}
		w.rng = function(limit)
			draws[#draws + 1] = limit
			return limit == 1001 and limit or roll or 1
		end
		corn.timer = 0
		return w, corn, target, draws
	end

	for _, variant in ipairs({ { "SilverCorn", 25, 60 }, { "GoldCorn", 100, 80 } }) do
		local kind, value, damage = table.unpack(variant)
		for _, miss in ipairs({ false, true }) do
			local w, corn, target, draws = setup(kind)
			H.tick_once(w)
			H.check(kind .. " 出手前先抽下一轮间隔和黄油，进入起手动作",
				table.concat(draws, ",") == "1001,4" and corn.anim == "shoot2" and #w.projectiles == 0)
			H.near(kind .. " 下一次射击检查折算为 3.15 秒", corn.timer, 3.15)
			H.tick(w, 19 * dt)
			H.eq(kind .. " 第 20 帧前没有投出黄油", #w.projectiles, 0)
			if miss then target.row = 4 end
			H.tick_once(w)
			local butter = assert(w.projectiles[1])
			H.check(kind .. " 第 20 帧投出已选中的黄油，飞行中没有钱币",
				butter.kind == "butter" and butter.coin_value == value and #w.suns == 0 and #draws == 2)
			w:update_projectiles(2)
			local coin = w.suns[1]
			H.check(kind .. (miss and " 黄油落到空地时" or " 黄油命中时") .. "在弹体位置只抛出一枚小钱币",
				#w.projectiles == 0 and #w.suns == 1 and coin and coin.coin and coin.value == value
				and coin.auto_scale == Rules.adventure_coin.small_scale and coin.x == butter.x and coin.y == butter.y
				and coin.vy < 0 and w.money == 3000 and not w:click(coin.x, coin.y))
			H.check(kind .. " 黄油只对接触到的目标造成伤害和定身",
				hp_lost(target) == (miss and 0 or damage) and (target.butter_timer == 4) == not miss)
			H.tick(w, 1.5)
			H.check(kind .. " 的钱币无需点击，飞抵钱币栏才可用", #w.suns == 0 and w.money == 3000 + value)
		end
	end

	local w, corn, target, draws = setup("SilverCorn", "CornPot", 2)
	H.tick(w, 21 * dt)
	local shot = assert(w.projectiles[1])
	H.check("银玉米使用玉米盆的黄油分母，抽中玉米粒时不附带钱币",
		table.concat(draws, ",") == "1001,2" and shot.kind == "kernel" and not shot.coin_value)
	w:update_projectiles(2)
	H.check("银玉米粒命中后只结算普通伤害", hp_lost(target) == Rules.plants[corn.kind].dmg and #w.suns == 0)

	local relay_world, _, relay_target = setup("GoldCorn")
	relay_world:place_preplant { id = "Pot", row = 3, col = 4 }
	local umbrella = relay_world:place_preplant { id = "CabbageUmbrella", row = 3, col = 4 }
	H.tick(relay_world, 21 * dt)
	local relayed = assert(relay_world.projectiles[1])
	H.eq("金黄油先瞄准同行接力的菜伞", relayed.lob_umbrella, umbrella)
	for _ = 1, 100 do
		relay_world:update_projectiles(dt)
		if not relayed.lob_umbrella then break end
	end
	H.check("接力时只转投同一发黄油，钱币留到最终命中",
		relayed.lob_relayed and relayed.coin_value == 100 and #relay_world.suns == 0)
	relay_world:update_projectiles(2)
	H.check("接力后的金黄油结束时掉落一枚钱币",
		#relay_world.suns == 1 and relay_world.suns[1].value == 100 and hp_lost(relay_target) == 140)

	local cast_world, gold = setup("GoldCorn")
	H.tick_once(cast_world)
	cast_world.gold_tool = true
	H.check("金咖啡豆可在黄油抬手期间发动大招", gold.lob_kind == "butter" and cast_world:gold_coffee(2, 3)
		and not gold.lob_kind and not gold.lob_shot_at)
	H.tick(cast_world, 38 * dt)
	H.eq("金咖啡豆切换动作后不再补发原黄油", #cast_world.projectiles, 0)
	H.tick_once(cast_world)
	H.check("大招仍在第 39 帧生成本身的炮弹", #cast_world.projectiles == 1
		and cast_world.projectiles[1].kind == "gold_bomb" and not cast_world.projectiles[1].coin_value)
end

H.section("追踪")
do
	local w = H.world({ scene = "Pool", deck = { "CattailPlant", "LilyPad" } })
	H.plant(w, "LilyPad", 2, 3)
	H.plant(w, "CattailPlant", 2, 3)
	local far = z(w, "NormalZombie", 5, 8)
	H.tick(w, 4.5)
	H.check("跨行命中", hp_lost(far) > 0)
end

H.section("玉米炮")
do
	for _, sample in ipairs({ { difficulty = 2, limit = 1800 }, { difficulty = 4, limit = 1260 }, { difficulty = 5, limit = 720 } }) do
		local w = H.world { scene = "Roof" }
		w.level.difficulty = sample.difficulty
		local at_limit = z(w, "DoorZombie", 3, 6)
		local over_limit = z(w, "DoorZombie", 3, 6)
		local bucket = z(w, "BucketZombie", 3, 6)
		at_limit.hp = sample.limit + at_limit.armor_hp
		over_limit.hp = sample.limit + 1 + over_limit.armor_hp
		bucket.hp = sample.limit + 1
		bucket.armor_hp = sample.limit // 2
		for _, zombie in ipairs({ at_limit, over_limit, bucket }) do
			zombie.max_hp = zombie.hp
			zombie.body_max_hp = zombie.hp - zombie.armor_hp
			zombie.bucket_paper_armor = 200
		end
		local target = { x = at_limit.x, y = at_limit.y, row = 3 }
		w.projectiles[1] = { kind = "cannon", dmg = 1800, arc_target = target, cannon_ascent_steps = 0,
			x = target.x, y = target.y - w.board.ch / 2 }
		w:update_projectiles(Rules.zombie_physics_step)
		H.eq(("难度 %d 的玉米炮在灰化阈值上清空韧性"):format(sample.difficulty), at_limit.state, "die")
		H.check("超过门槛后按常规伤害分别扣铁门和后方韧性",
			over_limit.armor2_hp == 500 and over_limit.hp - over_limit.armor_hp == sample.limit + 1 - 600)
		if sample.difficulty >= 4 then
			H.eq("高难度灰化阈值计入普通铁桶韧性", hp_lost(bucket), 600)
		end
	end
end

do
	local w = world({ "CobCannon" })
	local cannon = H.plant(w, "CobCannon", 2, 1)
	local a = z(w, "NormalZombie", 5, 8)
	local b = z(w, "NormalZombie", 4, 8)
	H.check("非冒险玉米炮刚种下时需要装填", not w:cannon_is_ready(2, 1))
	w.time = cannon.cannon_ready_at + 1
	w:update_plants(4.5)
	H.eq("非冒险玉米炮装填完成后等待手动发射", #w.projectiles, 0)
	H.check("非冒险玉米炮接受手动瞄准", w:fire_cannon(2, 1, 8, 5))
	w.time = w.time + 104 / 60
	w:update_plants(1 / 60)
	w:update_projectiles(3)
	H.eq("非冒险主目标被灰化", a.state, "die")
	H.eq("非冒险相邻行目标被灰化", b.state, "die")
end

do
	local w = world({ "CabbageCannon" })
	H.plant(w, "CabbageCannon", 2, 1)
	local target = z(w, "NormalZombie", 5, 8)
	H.tick(w, 4.5)
	H.check("卷心菜加农炮继续自动攻击其他行", hp_lost(target) > 0)
end

H.section("地刺")
do
	local w = world({ "SpikeRock" })
	H.plant(w, "SpikeRock", 3, 2)
	local walker = z(w, "NormalZombie", 2, 3)
	H.tick(w, 2.0)
	H.check("踩上持续受伤", hp_lost(walker) > 0)
	H.check("地刺不生成子弹", #w.projectiles == 0, tostring(#w.projectiles))
end

H.section("防空")
do
	local w = world({ "PeaShooter" })
	H.plant(w, "PeaShooter", 2, 1)
	local balloon = z(w, "BalloonZombie", 1, 8)
	H.tick(w, 3.0)
	H.check("普通豌豆打不到飞行", hp_lost(balloon) == 0, tostring(hp_lost(balloon)))

	local w2 = world({ "Cactus" })
	H.plant(w2, "Cactus", 2, 1)
	local balloon2 = z(w2, "BalloonZombie", 1, 8)
	H.tick(w2, 3.0)
	H.check("防空植物能命中飞行", hp_lost(balloon2) > 0, tostring(hp_lost(balloon2)))
end

H.section("子弹清理")
do
	local w = world({ "StarFruit" })
	H.plant(w, "StarFruit", 2, 3)
	z(w, "NormalZombie", 1, 9)
	H.tick(w, 8.0)
	w:remove_plant(w:plant_at(2, 3))
	H.tick(w, 6.0)
	H.check("离场子弹被清理", #w.projectiles == 0, tostring(#w.projectiles))
end

H.section("火炬树桩")
local function torch_lane(kind, enemy)
	local w = world({ kind, "TorchWood" })
	local shooter = H.plant(w, kind, 2, 3)
	H.plant(w, "TorchWood", 4, 3)
	local target = H.spawn(w, enemy, 3)
	target.x = w.board:col_center(6)
	return w, shooter, target
end
local function shoot_through_torch(w, shooter)
	w:fire_projectile(shooter, Rules.plants[shooter.kind])
	for _ = 1, 120 do
		w:update_projectiles(1 / 60)
	end
end
do
	local w, shooter, target = torch_lane("PeaShooter", "NormalZombie")
	w:place_preplant({ id = "TorchWood", col = 5, row = 3 })
	local nearby = H.spawn(w, "NormalZombie", 3)
	local excluded = H.spawn(w, "DriverZombie", 3)
	nearby.x, excluded.x = target.x + 30, target.x + 40
	target.slow_timer, target.freeze_timer, target.freeze_value, target.cold = 5, 4, 10, true
	nearby.slow_timer, nearby.freeze_value, nearby.cold = 5, 70, true
	shoot_through_torch(w, shooter)
	H.eq("经过两株树桩的普通豌豆只点燃一次", hp_lost(target), 40)
	H.check("火焰直击解除冻结和寒冷", target.freeze_timer == 0 and target.slow_timer == 0 and not target.cold)
	H.eq("火焰直击解冻时清除冻结值", target.freeze_value, 0)
	H.eq("40 伤害的火焰豌豆对近邻溅射 13 点", hp_lost(nearby), 13)
	H.check("溅射解除寒冷且跳过雪橇车", not nearby.cold and hp_lost(excluded) == 0)
	H.eq("火焰溅射保留未触发的冻结值", nearby.freeze_value, 70)
end
do
	local w, shooter, target = torch_lane("PeaShooter", "NormalZombie")
	local snow_pea = w:place_preplant({ id = "SnowPea", col = 5, row = 3 })
	target.slow_timer, target.freeze_value, target.cold = 10, 90, true
	shoot_through_torch(w, shooter)
	H.check("火焰直击解除寒冷并保留未触发的冻结值",
		not target.cold and target.slow_timer == 0 and target.freeze_value == 90)
	shoot_through_torch(w, snow_pea)
	H.check("随后一发冰豆累计到阈值，冻结并造成 80 点伤害",
		target.freeze_timer == 4 and target.freeze_cap == 200 and hp_lost(target) == 120)
end
do
	local w, shooter, target = torch_lane("SnowPea", "NormalZombie")
	shoot_through_torch(w, shooter)
	H.check("冰豆通过单株树桩变成 20 伤害普通豌豆", hp_lost(target) == 20
		and not target.cold and target.freeze_value == 0)
end
do
	local w = world()
	local torch = w:place_preplant { id = "ThreeTorch", col = 4, row = 1 }
	local function crossing(kind)
		w.projectiles = { { kind = kind, row = 1, can_ignite = true, dmg = 25,
			x = torch.x - 1, y = torch.y - 45 } }
		w:update_projectiles(1 / 60)
		return w.projectiles
	end
	local shots = crossing("snow")
	H.check("三线火炬让冰豆直接通过", #shots == 1 and shots[1].kind == "snow" and not torch.torch_phase)
	shots = crossing("pea")
	H.check("三线火炬第一发在本行点燃并加二十伤害",
		#shots == 1 and shots[1].row == 1 and shots[1].kind == "firepea" and shots[1].dmg == 45)
	shots = crossing("pea")
	H.check("三线火炬第二发只分到两侧，越界侧从本行前方发射",
		#shots == 2 and shots[1].row == 1 and shots[1].x > torch.x and shots[2].row == 2
		and shots[2].threepeater_y and shots[2].dmg == 45)
	shots = crossing("pea")
	H.check("三线火炬第三发覆盖三行后重置计数",
		#shots == 3 and shots[1].row == 1 and shots[1].x == torch.x and torch.torch_phase == 0)
end
do
	local w, shooter, shield = torch_lane("PeaShooter", "DoorZombie")
	local behind = H.spawn(w, "NormalZombie", 3)
	behind.x = shield.x + 30
	shoot_through_torch(w, shooter)
	H.check("火焰豌豆命中铁门时没有溅射", hp_lost(shield) == 40 and hp_lost(behind) == 0)
end
do
	local w, shooter, shield = torch_lane("PeaShooter", "DoorZombie")
	local body = shield.hp - shield.armor2_hp
	shield.armor2_hp, shield.armor_hp, shield.hp = 20, 20, body + 20
	local nearby = {}
	for i = 1, 4 do
		nearby[i] = H.spawn(w, "NormalZombie", 3)
		nearby[i].x = shield.x + i * 16
	end
	shoot_through_torch(w, shooter)
	H.check("同一发火焰豌豆打碎铁门后产生溅射", shield.hp == body - 20 and shield.armor2_hp == 0
		and hp_lost(nearby[1]) == 10 and hp_lost(nearby[4]) == 10)
end
do
	local w, _, shield = torch_lane("PeaShooter", "DoorZombie")
	local behind = H.spawn(w, "NormalZombie", 3)
	behind.x = shield.x + 60
	local armor = shield.armor2_hp
	w.projectiles = { { kind = "firepea", row = 3, x = shield.x + 37, y = shield.y - 45, dir = -1, dmg = 40 } }
	w:update_projectiles(1 / 60)
	H.check("背后火豆绕过铁门，但尚存的铁门仍阻止溅射",
		hp_lost(shield) == 40 and shield.armor2_hp == armor and hp_lost(behind) == 0)
end

do
	for _, kind in ipairs({ "CatapultZombie", "CherryCatapultZombie", "SubmarineZombie" }) do
		local w, shooter, truck = torch_lane("PeaShooter", kind)
		local nearby = z(w, "NormalZombie", 3, 6)
		nearby.x = truck.x + 50
		shoot_through_torch(w, shooter)
		H.check(kind .. " 被火豆直击时阻止溅射", hp_lost(truck) == 40 and hp_lost(nearby) == 0)

		local other_world, other_shooter, target = torch_lane("PeaShooter", "NormalZombie")
		local beside = z(other_world, kind, 3, 6)
		beside.x = target.x + 50
		shoot_through_torch(other_world, other_shooter)
		H.check(kind .. " 在邻近时免疫火豆溅射", hp_lost(target) == 40 and hp_lost(beside) == 0)
	end
end

do
	local w = world()
	local giant = z(w, "IronGargantuar", 3, 5)
	local nearby = z(w, "NormalZombie", 3, 5)
	nearby.x = giant.x + 24
	for _, head in ipairs({ true, false }) do
		giant.metal = head
		local before = giant.hp
		w.projectiles[1] = { kind = "firepea", row = 3, x = giant.x - 16, y = giant.y - 45, dmg = 40 }
		w:update_projectiles(1 / 60)
		H.check(head and "火豆直击机械巨人造成伤害并阻止溅射" or "机械巨人失去头颅后仍阻止火豆溅射",
			giant.hp == before - 40 and nearby.hp == nearby.max_hp)
	end
end

H.section("雾夜防空")
do
	local w = world({ "Cactus", "WallNut" })
	local cactus = H.plant(w, "Cactus", 2, 2)
	local blocker = H.plant(w, "WallNut", 5, 2)
	local ground = H.spawn(w, "NormalZombie", 2)
	w.zombie_bite_rng = function() return 251 end
	local balloon = H.spawn(w, "BalloonZombie", 2)
	ground.x = w.board:col_center(4)
	balloon.x = blocker.x + 8
	w:update_zombies(1 / 60)
	H.check("飞行气球僵尸经过坚果时继续行走", blocker.hp == blocker.max_hp and balloon.state == "walk")
	H.check("同路前方有气球时发射只对空的尖刺",
		w:fire_projectile(cactus, Rules.plants.Cactus) and w.projectiles[1].air_only)
	for _ = 1, 120 do
		w:update_projectiles(1 / 60)
	end
	H.check("尖刺穿过地面目标后打爆气球，本体保留 270 韧性",
		ground.hp == ground.max_hp and balloon.hp == 270 and not balloon.flying)
	balloon.x = blocker.x - w.board.cw
	local x = balloon.x
	for _ = 1, 59 do w:update_zombies(1 / 60) end
	H.check("陆路气球坠落时本体保留碰撞并原地等待", balloon.x == x and balloon.balloon_fall_left
		and not balloon.flying)
	w:update_zombies(1 / 60)
	H.check("个体速率 1.25 的陆路气球在第 60 帧结束坠落", balloon.x == x and not balloon.balloon_fall_left)
	w:update_zombies(1 / 60)
	H.near("气球落地后使用地面步幅和同一个体速率", x - balloon.x, w.board.cw * 0.099173568 * 1.25 / 60)
end
do
	local w = H.world({ scene = "NightPool", deck = { "LilyPad", "Cactus", "SeaShroom" } })
	H.plant(w, "LilyPad", 2, 3)
	local cactus = H.plant(w, "Cactus", 2, 3)
	local balloon = H.spawn(w, "BalloonZombie", 3)
	balloon.x = w.board:col_center(5)
	w:fire_projectile(cactus, Rules.plants.Cactus)
	for _ = 1, 120 do
		w:update_projectiles(1 / 60)
	end
	H.check("水路气球被击落后立即溺亡", balloon.state == "die" and not balloon.flying and not balloon.balloon_fall_left)
	local shroom = H.plant(w, "SeaShroom", 2, 4)
	local duck = H.spawn(w, "NormalZombie", 4)
	duck.x = shroom.x + w.board.cw * 3
	H.check("海蘑菇在约 3.33 格内索敌", w:fire_projectile(shroom, Rules.plants.SeaShroom))
	for _ = 1, 120 do
		w:update_projectiles(1 / 60)
	end
	H.check("海蘑菇的孢子飞过约 2.5 格便消失", #w.projectiles == 0 and duck.hp == duck.max_hp)
end
do
	local w = world({ "Plantern", "LanternCactus" })
	local cactus = H.plant(w, "LanternCactus", 3, 3)
	local target, shield = z(w, "NormalZombie", 3, 7), z(w, "DoorZombie", 3, 8)
	local behind, nearby = z(w, "NormalZombie", 3, 2), z(w, "NormalZombie", 2, 7)
	local friendly = z(w, "NormalZombie", 3, 6)
	friendly.charmed = true
	local armor = shield.armor2_hp
	local def = Rules.plants.LanternCactus
	w:fire_projectile(cactus, def)
	local shot = table.remove(w.projectiles)
	H.check("零光照发射普通尖刺", shot and not shot.pierce and shot.dmg == 30)
	w:place_preplant { id = "Plantern", col = 2, row = 2 }
	w:fire_projectile(cactus, def)
	shot = table.remove(w.projectiles)
	H.check("一级光照尖刺最多命中三只僵尸", shot and shot.pierce and shot.pierce_left == 2
		and shot.dmg == 30 and hp_lost(target) == 0)
	w:place_preplant { id = "Plantern", col = 3, row = 2 }
	w:fire_projectile(cactus, def)
	H.check("二级光照即刻结算同行前方激光，防具与本体分别承伤", #w.projectiles == 0
		and hp_lost(target) == 30 and shield.armor2_hp == armor - 30 and shield.hp == shield.max_hp - 60
		and hp_lost(behind) == 0 and hp_lost(nearby) == 0 and hp_lost(friendly) == 0)
	w:place_preplant { id = "Plantern", col = 4, row = 2 }
	w:fire_projectile(cactus, def)
	H.check("三级光照对地伤害翻倍且每次发射一个光束特效", hp_lost(target) == 90
		and #H.events(w, "lantern_laser") == 2 and #w.projectiles == 0)
end
do
	local w = world({ "Plantern", "LanternCactus" })
	local cactus = H.plant(w, "LanternCactus", 3, 3)
	for col = 2, 3 do w:place_preplant { id = "Plantern", col = col, row = 2 } end
	local air, ground = z(w, "KirovZombie", 3, 7), z(w, "NormalZombie", 3, 8)
	local def = Rules.plants.LanternCactus
	w:fire_projectile(cactus, def, "windup")
	cactus.timer = def.interval
	local function advance(first, last)
		for frame = first, last do
			w.time = frame / 60
			w:update_plants(1 / 60)
		end
	end
	advance(1, 17)
	H.eq("流光仙人掌对空第十八逻辑帧前未命中", hp_lost(air), 0)
	advance(18, 18)
	H.eq("二级光照首束对空伤害为 90", hp_lost(air), 90)
	w:place_preplant { id = "Plantern", col = 4, row = 2 }
	advance(19, 33)
	H.eq("第二束对空激光等待第三十四逻辑帧", hp_lost(air), 90)
	advance(34, 34)
	H.check("第二束按发射时的光照造成 180 对空伤害", hp_lost(air) == 270
		and hp_lost(ground) == 0 and #w.projectiles == 0 and #H.events(w, "lantern_laser") == 2)
end

H.section("分类投影")
do
	H.eq("三线射手 multi", Rules.plants.ThreePeater.projectile, "multi")
	H.eq("杨桃 star", Rules.plants.StarFruit.projectile, "star")
	H.eq("裂荚 split", Rules.plants.SplitPea.projectile, "split")
	H.eq("大喷菇 fume", Rules.plants.FumeShroom.projectile, "fume")
	H.eq("忧郁菇 aoe", Rules.plants.GloomShroom.aoe, true)
	H.eq("西瓜 lob", Rules.plants.Melonpult.projectile, "lob")
	H.eq("猫尾草 homing", Rules.plants.CattailPlant.projectile, "homing")
	H.eq("玉米炮 cannon", Rules.plants.CobCannon.projectile, "cannon")
	H.eq("地刺 spike", Rules.plants.SpikeRock.projectile, "spike")
	H.eq("仙人掌防空", Rules.plants.Cactus.air_target, true)
end

H.section("西瓜投掷与溅射")
do
	local function land_melon(w, x, row, portal)
		local board = w.board
		local unit_y = board.ch / board:unity_row_height()
		local shot = { kind = "melon", dmg = 80, row = row, portal_melon = portal,
			x = x, y = board:row_bottom(row) - 0.4 * unit_y, lob_vx = 0, lob_vy = unit_y }
		assert(w:update_lob_flight(shot, 1))
	end

	local w = H.world { scene = "Roof" }
	local imp = z(w, "ImpZombie", 3, 7)
	imp.state, imp.imp_height, imp.imp_vx, imp.imp_vy = "thrown", 1.5, -3, 1
	land_melon(w, imp.x, imp.row)
	H.eq("小鬼腾空初段的碰撞框在地面西瓜溅射圈外", hp_lost(imp), 0)
	H.tick(w, 0.8)
	H.check("小鬼下降进入溅射圈时仍处于投掷状态", imp.state == "thrown" and imp.imp_height > 0)
	land_melon(w, imp.x, imp.row)
	H.eq("普通西瓜命中下降中的小鬼只结算 26 点溅射", hp_lost(imp), 26)
	local walker = z(w, "NormalZombie", imp.row, 6)
	walker.x = imp.x
	land_melon(w, imp.x, imp.row, true)
	H.check("超时空西瓜排除空中小鬼，同行地面仍受 80 点伤害", hp_lost(imp) == 26 and hp_lost(walker) == 80)

	w = H.world { scene = "Roof" }
	local pogo = z(w, "SuperPogoZombie", 3, 7)
	local first = z(w, "NormalZombie", 3, 7)
	for _ = 2, 24 do z(w, "NormalZombie", 3, 7) end
	pogo.big_jump_height, pogo.big_jump_vy = 1.8, 0
	land_melon(w, first.x, first.row)
	H.check("瓜跳在爆圈上方，24 个重叠碰撞框各受 26 点溅射", hp_lost(first) == 26 and hp_lost(pogo) == 0)
	pogo.big_jump_height = 0.1
	land_melon(w, first.x, first.row)
	H.check("下降的瓜跳进入查询，其他目标各受 25 点，瓜跳仍由状态排除",
		hp_lost(first) == 51 and hp_lost(pogo) == 0)
end

do
	local w = world()
	local zombie = z(w, "NormalZombie", 3, 6)
	local board = w.board
	local ux, uy = board.cw / 1.35, board.ch / 1.67
	local cx, cy, width, height = w:lob_body_box(zombie)
	local box, step = Rules.throw_lob.cabbage, 0.02
	local x = cx - (width + box[3] * ux) / 2 - box[1] * ux
	local y = cy - (height + box[4] * uy) / 2 + box[2] * uy
	local gravity = 9.81 * 1.5 * uy
	local shot = { kind = "cabbage", row = 3, dmg = 40, lob_flight = true,
		x = x - 0.01 * ux, y = y + 0.03 * uy,
		lob_vx = 0.04 * ux / step, lob_vy = -0.04 * uy / step - gravity * step }
	w.projectiles[1] = shot
	w:update_projectiles(1 / 60)
	H.check("卷心菜在棋盘累计不足一个物理步时留在出手位置",
		shot.x == x - 0.01 * ux and shot.y == y + 0.03 * uy and hp_lost(zombie) == 0)
	w:update_projectiles(step - 1 / 60)
	H.check("两个采样点均在碰撞框外时，擦过角部的卷心菜继续飞行",
		w.projectiles[1] == shot and hp_lost(zombie) == 0)
	H.near("擦过角部后的横坐标保留整步位移", shot.x, x + 0.03 * ux)
	shot.lob_vx, shot.lob_vy = 0, 0.03 * uy / step - gravity * step
	w:update_projectiles(step)
	local hit = H.events(w, "hit")[1]
	H.check("卷心菜与僵尸在步进后的落点重叠才扣血",
		#w.projectiles == 0 and hp_lost(zombie) == 40 and hit and hit.y == shot.y)
end

do
	local w = H.world({ scene = "Day", deck = { "Melonpult" } })
	local melon = H.plant(w, "Melonpult", 3, 2)
	local primary = z(w, "DoorZombie", 2, 6)
	local nearby = z(w, "DoorZombie", 1, 6)
	local below = z(w, "NormalZombie", 3, 6)
	local distant = z(w, "NormalZombie", 4, 6)
	local armor = primary.armor2_hp
	primary.freeze_timer = 4
	local cx, cy, _, height = w:lob_body_box(primary)
	H.check("西瓜瞄准本行碰撞框顶部，标准飞行时间 1.5 秒", w:fire_projectile(melon, Rules.plants.Melonpult)
		and w.projectiles[1].arc_target.x == cx and w.projectiles[1].arc_target.y == cy - height / 2
		and w.projectiles[1].travel == 1.5)
	local shot = w.projectiles[1]
	for _ = 1, 45 do w:update_projectiles(1 / 60) end
	local t = 37 * 0.02
	local straight_y = shot.start_y + (shot.arc_target.y - shot.start_y) * t / 1.5
	H.near("五行草坪的西瓜高度按已完成的 37 个物理步换算",
		(straight_y - shot.y) / w.board.ch, 9.81 * 1.5 * t * (1.5 - t - 0.02) / (2 * 1.67))
	H.eq("弹道过顶点时主目标未受伤", primary.hp, primary.max_hp)
	for _ = 46, 90 do w:update_projectiles(1 / 60) end
	H.check("西瓜在飞行时间结束前碰撞，铁门和本体各承受 80 点伤害",
		shot.progress < 1 and hp_lost(primary) == 160 and primary.armor2_hp == armor - 80)
	H.check("碰撞框进入爆圈的上方铁门和本体各承受 26 点溅射",
		hp_lost(nearby) == 52 and nearby.armor2_hp == armor - 26)
	H.eq("下方普僵的碰撞框与步进后的西瓜爆圈相交", hp_lost(below), 26)
	H.eq("两行以外不受溅射", distant.hp, distant.max_hp)
	local hits = H.events(w, "hit")
	H.check("直击和溅射只产生一次西瓜破碎特效",
		#hits == 1 and hits[1].kind == "melon" and hits[1].x == shot.x)
end

for _, reinforced in ipairs({ false, true }) do
	local w = world()
	if reinforced then
		w:place_preplant { id = "MelonPot", col = 3, row = 2 }
	end
	local melon = w:place_preplant { id = "Melonpult", col = 3, row = 2 }
	local primary = z(w, "NormalZombie", 2, 6)
	local friendly = z(w, "NormalZombie", 1, 6)
	friendly.charmed = true
	local victims = {}
	for i = 1, 25 do
		victims[i] = z(w, "NormalZombie", 1, 6)
	end
	primary.freeze_timer = 4
	w:fire_projectile(melon, Rules.plants.Melonpult)
	w:update_projectiles(1.5)
	local expected = reinforced and 53 or 23
	local matched = 0
	for _, victim in ipairs(victims) do
		if hp_lost(victim) == expected then
			matched = matched + 1
		end
	end
	H.eq(reinforced and "西瓜花盆强化后不随数量衰减" or "溅射衰减纳入主目标与魅惑目标的碰撞体",
		matched, #victims)
	H.eq("溅射跳过魅惑僵尸", hp_lost(friendly), 0)
end

do
	local w = world()
	local melon = w:place_preplant { id = "Melonpult", col = 3, row = 2 }
	local primary = z(w, "NormalZombie", 2, 6)
	local nearby = z(w, "NormalZombie", 3, 6)
	w:update_zombies(1 / 60)
	local x = w:lob_body_box(primary)
	w:fire_projectile(melon, Rules.plants.Melonpult)
	local shot = w.projectiles[1]
	H.check("西瓜在发射时预判行进中的目标", shot.arc_target.x < x)
	local landing_x = shot.arc_target.x
	primary.x = w.board:col_center(8)
	w:update_projectiles(1.8)
	H.eq("西瓜不追踪发射后移开的目标", hp_lost(primary), 0)
	H.eq("落地时仍伤到相邻行的僵尸", hp_lost(nearby), 26)
	local hits = H.events(w, "hit")
	H.check("西瓜越过预判点后在实际落地处碎裂一次",
		#hits == 1 and hits[1].kind == "melon" and hits[1].x > landing_x and #w.projectiles == 0
		and hits[1].y > w.board:row_bottom(2) - 0.5 * w.board.ch / 1.67)
end

do
	local w = world()
	local melon = w:place_preplant { id = "Melonpult", col = 3, row = 2 }
	local target = z(w, "NormalZombie", 2, 7)
	local dt, units = 1 / 60, w.board.cw / 1.35
	local function lead()
		assert(w:fire_projectile(melon, Rules.plants.Melonpult))
		local shot = w.projectiles[#w.projectiles]
		return (shot.arc_target.x - w:lob_body_box(target)) / units
	end
	-- 第 40–49 帧间回移 0.016 单位，边界斜率均为零。
	target.bite_speed, target.fast_walk, target.stride_frame = 1.4, true, 44
	w:update_zombies(dt)
	local t, next_t = 4 / 9, 4.7 / 9
	local lead_at_reversal = 0.016 * (next_t ^ 2 * (3 - 2 * next_t) - t ^ 2 * (3 - 2 * t)) * 1.5 / dt
	H.near("普僵快步态回移时的西瓜瞄点在目标后方", lead(), lead_at_reversal, 1e-5)
	w:step_zombie_physics(0.02)
	H.near("物理步提交位移后仍读同一动画更新的速度", lead(), lead_at_reversal, 1e-5)
	target.freeze_timer = 2
	w:update_zombies(dt)
	H.near("冻结后运行过动画更新则停止使用上一帧预判", lead(), 0)
	target.freeze_timer, target.bite_speed, target.fast_walk, target.stride_frame = 0, 1.2, nil, 53
	w:update_zombies(dt)
	H.near("慢步态第 50 至 60 帧原地停留时瞄准当前碰撞框", lead(), 0)
end

do
	local w = world()
	local melon = w:place_preplant { id = "Melonpult", col = 3, row = 2 }
	local primary = z(w, "NormalZombie", 2, 3.8)
	primary.freeze_timer = 4
	w:fire_projectile(melon, Rules.plants.Melonpult)
	H.eq("近距离西瓜飞行时间缩短至 0.1 秒", w.projectiles[1].travel, 0.1)
	local substitute = z(w, "NormalZombie", 2, 3.8)
	primary.x = w.board:col_center(6)
	w:update_projectiles(0.1)
	H.eq("替换进落点的僵尸承担直击伤害", hp_lost(substitute), 80)
end

H.section("冰瓜命中结算")
do
	local w = world()
	local melon = w:place_preplant { id = "WinterMelon", col = 3, row = 2 }
	local primary = z(w, "DoorZombie", 2, 6)
	local nearby = z(w, "NormalZombie", 1, 6)
	primary.freeze_value, nearby.freeze_value = 50, 95
	nearby.red_heat = true
	w:fire_projectile(melon, Rules.plants.WinterMelon)
	w:update_projectiles(1.5)
	H.check("冰瓜直击先对铁门和本体各结算 80 点，再累积并触发冻结",
		hp_lost(primary) == 160 and primary.armor2_hp == 1020 and primary.freeze_timer == 4)
	H.check("冰瓜溅射先触发冻结，再以四倍伤害结算并取整",
		nearby.freeze_timer == 4 and nearby.freeze_cap == 200 and hp_lost(nearby) == 105)
	local hits = H.events(w, "hit")
	H.check("冰瓜直击与溅射共用一次破碎特效", #hits == 1 and hits[1].kind == "melon")
end

for _, reinforced in ipairs({ false, true }) do
	local w = world()
	if reinforced then
		w:place_preplant { id = "MelonPot", col = 3, row = 2 }
	end
	local melon = w:place_preplant { id = "WinterMelon", col = 3, row = 2 }
	local primary = z(w, "ConeZombie", 2, 6)
	primary.freeze_timer = 4
	local victims = {}
	for i = 1, 26 do
		victims[i] = z(w, "NormalZombie", 1, 6)
		victims[i].freeze_timer = 4
	end
	w:fire_projectile(melon, Rules.plants.WinterMelon)
	w:update_projectiles(1.5)
	H.check("已冻结的直击目标承受 320 点伤害并累计 50 点冻结值",
		hp_lost(primary) == 320 and primary.freeze_value == 50)
	local expected = reinforced and 214 or 92
	local matched = 0
	for _, victim in ipairs(victims) do
		if hp_lost(victim) == expected and victim.freeze_value == 5 then
			matched = matched + 1
		end
	end
	H.eq(reinforced and "冰瓜花盆强化溅射先乘四再截断为 214 点"
		or "冰瓜溅射按 27 个碰撞体截断后再乘四为 92 点", matched, #victims)
end

do
	local w = world()
	local melon = w:place_preplant { id = "WinterMelon", col = 3, row = 2 }
	local primary = z(w, "NormalZombie", 2, 6)
	local nearby = z(w, "NormalZombie", 1, 6)
	primary.hp, primary.red_heat = 110, true
	w:fire_projectile(melon, Rules.plants.WinterMelon)
	w:update_projectiles(1.5)
	H.check("冰瓜直击先计算红温增伤，随后在伤亡之前解除红温",
		primary.state == "die" and not primary.red_heat)
	H.check("冰瓜击杀红温目标时近邻只受冰瓜溅射",
		hp_lost(nearby) == 26 and nearby.cold and nearby.freeze_value == 5)
end

H.section("投掷物与潜水僵尸")
for _, kind in ipairs({ "Melonpult", "WinterMelon" }) do
	local w = H.world { scene = "Pool", deck = { kind } }
	w:place_preplant { id = "LilyPad", col = 3, row = 3 }
	local plant = H.plant(w, kind, 3, 3)
	local snorkel = z(w, "SnorkleZombie", 3, 6)
	local farther = z(w, "NormalZombie", 3, 9)
	local started = w:fire_projectile(plant, Rules.plants[kind])
	local shot = w.projectiles[1]
	H.check(kind .. " 优先选中较近的潜水目标",
		started and shot and shot.arc_target.id == snorkel.id and not snorkel.snorkel_exposed)
	w:update_projectiles(1.7)
	local impacts = H.events(w, "hit")
	H.check(kind .. " 命中事件区分冰晶和果肉", #impacts == 1
		and (not not impacts[1].winter_melon) == (kind == "WinterMelon"))
	H.check(kind .. " 直接命中水下碰撞框", hp_lost(snorkel) == 80 and hp_lost(farther) == 0)
	if kind == "WinterMelon" then
		H.check("冰瓜直击潜水僵尸施加寒冷与 50 点冻结值",
			snorkel.cold and snorkel.freeze_value == 50 and not snorkel.snorkel_exposed)
	end
end

do
	local w = H.world { scene = "Pool", deck = { "Melonpult" } }
	w:place_preplant { id = "LilyPad", col = 2, row = 3 }
	local melon = H.plant(w, "Melonpult", 2, 3)
	w:place_preplant { id = "LilyPad", col = 4, row = 3 }
	local umbrella = w:place_preplant { id = "CabbageUmbrella", col = 4, row = 3 }
	local original = z(w, "NormalZombie", 3, 8)
	local started = w:fire_projectile(melon, Rules.plants.Melonpult)
	local shot = w.projectiles[1]
	H.check("西瓜起抛后先到卷心菜保护伞", started and shot and shot.lob_umbrella == umbrella)
	local snorkel = z(w, "SnorkleZombie", 3, 6)
	for _ = 1, 90 do
		if not shot.lob_umbrella then break end
		w:update_projectiles(1 / 60)
	end
	H.check("保护伞接力时选择新入场的潜水目标",
		shot.lob_relayed and shot.arc_target.id == snorkel.id)
	w:update_projectiles(0.8)
	H.check("接力西瓜在水下结算直击", hp_lost(snorkel) == 140 and hp_lost(original) == 0)
end

do
	local w = H.world { scene = "Pool" }
	local snorkel = z(w, "SnorkleZombie", 3, 6)
	local landing = { x = snorkel.x, y = snorkel.y, row = snorkel.row }
	local shot = { kind = "melon", dmg = 80, x = landing.x, y = landing.y, row = landing.row }
	H.check("西瓜落点命中水下的合格目标",
		w:hit_lob_landing(shot, landing) == snorkel and hp_lost(snorkel) == 80)

	local surfaced = z(w, "SnorkleZombie", 3, 6)
	surfaced.snorkel_exposed = true
	w:explode_gold_bomb({ x = landing.x, y = landing.y, row = landing.row, dmg = 450 })
	H.check("小金炮弹落地只伤露出水面的目标",
		surfaced.state == "die" and hp_lost(snorkel) == 80)
end

H.section("击飞目标的投掷预判与命中")
do
	local w = H.world { scene = "Roof", deck = { "Cabbagepult" } }
	local plant = H.plant(w, "Cabbagepult", 2, 3)
	local launched = z(w, "NormalZombie", 3, 5)
	local board = w.board
	local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
	local box = Rules.throw_lob.shadow_boxes.NormalZombie
	local target_x = launched.x + box[1] * ux
	local ground_top = board:physics_y(launched.x, launched.y) - (0.3 + box[2] + box[4] / 2) * uy
	launched.roof_shadow_y = board:physics_y(launched.x, launched.y) - 0.35 * uy
	launched.squash_launch_height = 0.5
	for _, case in ipairs({ { name = "上升", vy = 0.6 }, { name = "下降", vy = -0.6 } }) do
		launched.squash_launch_vy = case.vy
		H.check(case.name .. "中的击飞目标仍可被投手锁定", w:fire_projectile(plant, Rules.plants.Cabbagepult))
		local shot = w.projectiles[#w.projectiles]
		H.near(case.name .. "时横向瞄点保持在碰撞框中心", shot.arc_target.x, target_x)
		local expected = ground_top - (0.55 + case.vy * shot.travel) * uy
		H.near(case.name .. "时按屋顶实时高度和竖直速度外推",
			board:physics_y(shot.arc_target.x, shot.arc_target.y), expected)
	end
end

do
	local w = world()
	local board = w.board
	local unit = board.ch / board:unity_row_height()
	local directly_above = z(w, "NormalZombie", 3, 6)
	directly_above.squash_launch_height, directly_above.squash_launch_vy = 0.6, 0.1
	local nearby = z(w, "NormalZombie", 4, 6)
	nearby.squash_launch_height, nearby.squash_launch_vy = 0.5, 0.1
	local below = z(w, "NormalZombie", 4, 6)
	local y = board:row_bottom(3) - 2.35 * unit
	w.projectiles[1] = { kind = "melon", row = 3, x = directly_above.x, y = y,
		lob_flight = true, lob_vx = 0, lob_vy = -Rules.throw_lob.gravity * unit * 0.02, dmg = 80 }
	w:update_projectiles(0.02)
	H.check("空中实际碰撞触发西瓜直击", hp_lost(directly_above) == 80 and #w.projectiles == 0)
	H.check("相邻行只向抬进爆圈的碰撞框结算溅射", hp_lost(nearby) == 26 and hp_lost(below) == 0)
end

H.section("小金炮弹的选敌与爆炸")
do
	local w = world()
	local corn = w:place_preplant { id = "GoldCorn", col = 3, row = 3 }
	local pole = z(w, "PolevaulterZombie", 3, 5)
	pole.state, pole.pole_jump_time = "vault", 0.1
	local whale = z(w, "SnowDolphinrider", 3, 5)
	whale.whale_jump = 0.2
	local miner = z(w, "MinerZombie", 3, 5)
	w:start_miner_phase(miner, "rise")
	local digging = z(w, "MinerZombie", 3, 5)
	local boss = z(w, "ZombieBoss2", 3, 5)
	local bungi = z(w, "GoldBungiZombie", 3, 5)
	local normal = z(w, "DoorZombie", 4, 5)
	w:release_gold_power(corn, Rules.plants.GoldCorn)
	H.check("金玉米瞄准时跳过正在起跳、出土和特殊待机的同行目标",
		#w.projectiles == 1 and w.projectiles[1].arc_target.id == normal.id)
	local y = w.board:row_bottom(3) - 0.5 * w.board.ch / w.board:unity_row_height()
	w:explode_gold_bomb({ x = pole.x, y = y, row = 3, dmg = 450 })
	H.check("小金炮弹能炸到框内起跳的撑杆、白鲸和出土的矿工",
		hp_lost(pole) == 450 and hp_lost(whale) == 450 and hp_lost(miner) == 450)
	H.check("小金炮弹跳过仍在挖掘的矿工、僵王和蹦极",
		hp_lost(digging) == 0 and hp_lost(boss) == 0 and hp_lost(bungi) == 0)
	H.check("小金炮弹分开伤害相邻行的铁门防具和本体",
		normal.state == "die" and normal.armor2_hp == 650)
end

do
	local w = world()
	local ground = z(w, "NormalZombie", 2, 5)
	local lifted = z(w, "NormalZombie", 2, 5)
	lifted.squash_launch_height, lifted.squash_launch_vy = 0.5, 1.5
	local cx, _, hw = w:zombie_collision_box(ground)
	local y = w.board:row_bottom(3) - 0.5 * w.board.ch / w.board:unity_row_height()
	w:explode_gold_bomb({ x = cx - hw - 1.5 * w.board.cw / 1.35, y = y, row = 3, dmg = 450 })
	H.check("进入爆圈的地面目标承伤，同位置被弹起的目标随碰撞框升高而避开伤害",
		ground.state == "die" and hp_lost(lifted) == 0)
end

H.section("濒死与投掷")
do
	local w = world({ "Melonpult" })
	local melon = H.plant(w, "Melonpult", 3, 3)
	local front = z(w, "NormalZombie", 3, 6)
	local back = z(w, "NormalZombie", 3, 9)
	w:damage_lob_target({ kind = "butter", dmg = 180 }, front)
	H.check("本体恰好剩三分之一时仍能被定身和锁定",
		front.hp == 90 and front.butter_timer == 4 and w:fire_projectile(melon, Rules.plants.Melonpult)
		and w.projectiles[1].arc_target.id == front.id)
	w:damage_lob_target({ kind = "butter", dmg = 1 }, front)
	H.check("黄油使本体跌破阈值时同时清除旧定身并拒绝新定身",
		front.hp == 89 and front.state ~= "die" and (front.butter_timer or 0) == 0)
	w:update_projectiles(1.7)
	H.check("西瓜出手后前方僵尸进入濒死仍能直击", front.hp == 9 and back.hp == back.max_hp)
	H.check("后续投掷越过濒死僵尸锁定后方目标", w:fire_projectile(melon, Rules.plants.Melonpult)
		and w.projectiles[1].arc_target.id == back.id)
	front.hp = front.max_hp
	back.row = 4
	H.check("恢复本体韧性后仍跳过已进入濒死的僵尸", not w:fire_projectile(melon, Rules.plants.Melonpult))
	local cabbage = w:place_preplant { id = "GoldCabbage", col = 2, row = 3 }
	w:release_gold_power(cabbage, Rules.plants.GoldCabbage)
	H.check("金卷心菜大招只向未进入濒死的目标发射", #w.projectiles == 2
		and w.projectiles[2].arc_target.id == back.id)
	local corn = w:place_preplant { id = "GoldCorn", col = 1, row = 3 }
	w:release_gold_power(corn, Rules.plants.GoldCorn)
	H.check("金玉米大招跳过同行的濒死僵尸，改选其他行", #w.projectiles == 3
		and w.projectiles[3].arc_target.id == back.id)
end

do
	local w = world({ "Melonpult" })
	local melon = H.plant(w, "Melonpult", 2, 3)
	w:place_preplant { id = "CabbageUmbrella", col = 4, row = 3 }
	local front = z(w, "NormalZombie", 3, 6)
	local back = z(w, "NormalZombie", 3, 8)
	assert(w:fire_projectile(melon, Rules.plants.Melonpult))
	local shot = w.projectiles[1]
	w:damage_lob_target({ kind = "cabbage", dmg = 181 }, front)
	for _ = 1, 90 do
		if not shot.lob_umbrella then break end
		w:update_projectiles(1 / 60)
	end
	H.check("保护伞在接力时重新索敌并跳过濒死的近端目标",
		shot.lob_relayed and shot.arc_target.id == back.id)
end

do
	local w = H.world { scene = "Day", hp_mult = 2.5 }
	local door = z(w, "DoorZombie", 3, 6)
	local shield = door.armor2_hp
	w:damage_lob_target({ kind = "butter", dmg = 451 }, door)
	door.freeze_timer = 5
	H.check("韧性倍率作用于濒死阈值，黄油穿门扣本体", shield > 0
		and door.hp - door.armor_hp == 224 and door.armor2_hp == shield and (door.butter_timer or 0) == 0)
	H.tick_once(w)
	H.eq("首个物理步到来前不扣濒死韧性", door.hp - door.armor_hp, 224)
	H.tick_once(w)
	H.eq("超过 270 上限时每个物理步扣上限除以 270 向下取整", door.hp - door.armor_hp, 222)
	H.tick(w, 58 / 60)
	H.check("冻结期间一秒仍扣 50 次本体且保留门板", door.hp - door.armor_hp == 124
		and door.armor2_hp == shield and door.freeze_timer > 0)
	H.tick(w, 74 / 60)
	H.check("还剩一个濒死物理步时仍在场", door.hp - door.armor_hp == 2 and door.state ~= "die")
	H.tick(w, 2 / 60)
	H.check("濒死耗尽本体后触发一次死亡", door.state == "die" and w.stats.killed == 1)
end

do
	local w = world({ "Cabbagepult" })
	local cabbage = H.plant(w, "Cabbagepult", 3, 3)
	local cart = z(w, "CatapultZombie", 3, 6)
	local front = z(w, "BucketZombie", 3, 5)
	w:damage_lob_target({ kind = "cabbage", dmg = front.armor_hp }, front)
	H.check("击破一类防具但保留满本体时投手继续锁定", front.hp == 270
		and w:fire_projectile(cabbage, Rules.plants.Cabbagepult) and w.projectiles[1].arc_target.id == front.id)
	front.row = 4
	w:damage_lob_target({ kind = "cabbage", dmg = cart.max_hp - 20 }, cart)
	H.check("投篮车有独立受伤流程，低韧性时投手仍可锁定", cart.hp == 20
		and w:fire_projectile(cabbage, Rules.plants.Cabbagepult) and w.projectiles[2].arc_target.id == cart.id)
	w:update_zombies(0.5)
	H.eq("低韧性的投篮车没有基类濒死扣血", cart.hp, 20)
end

do
	local w = H.world { scene = "Pool" }
	local diving = z(w, "SnorkleZombie", 3, 6)
	local exposed = z(w, "SnorkleZombie", 4, 6)
	exposed.snorkel_exposed = true
	for _, snorkel in ipairs({ diving, exposed }) do
		w:damage_lob_target({ kind = "melon", dmg = 181 }, snorkel)
	end
	H.check("跌破掉头阈值的潜水僵尸立即死亡，已露头的继续濒死",
		diving.state == "die" and exposed.hp == 89 and exposed.state ~= "die" and w.stats.killed == 1)
	local pogo = z(w, "SuperPogoZombie", 3, 8)
	pogo.big_jump_vy, pogo.big_jump_height = 1, 2
	w:damage_lob_target({ kind = "butter", dmg = pogo.hp - 1 }, pogo)
	H.check("瓜跳在本体掉头时断杆并中止大跳",
		pogo.hp == 1 and pogo.armor_hp == 0 and not pogo.metal and not pogo.big_jump_vy)
end

H.section("三叉戟投掷")
do
	local w = H.world { scene = "Night_6", pre = { { id = "WallNut", col = 5, row = 2 } } }
	local nut = w:plant_at(5, 2)
	w.zombie_bite_rng = function() return 1 end
	local zombie = z(w, "SnowDrownZombie", 2, 9)
	H.check("雪叉僵尸生成时具有首投倒计时", zombie.trident_delay and zombie.trident_delay >= 5 and zombie.trident_delay <= 9)
	if zombie.trident_delay then zombie.trident_delay = 0 end
	for _ = 1, 41 do w:update_zombies(1 / 60) end
	H.eq("雪叉到离手帧之前保持蓄力", #w.projectiles, 0)
	w:update_zombies(1 / 60)
	local shot = w.projectiles[1]
	H.check("雪叉按原定时点发射并锁定坚果", shot and shot.trident_cold and shot.trident_target == nut)
	if shot then w:update_projectiles(1.5) end
	local ice = w.plant_ice and w.plant_ice[502]
	H.check("雪叉先按当前韧性扣血再生成冰封格位", nut.hp == 3200 and nut._removed and ice and ice.hp == 2000)
	H.check("冰封期间原植物离场、格位仍占用", not w:plant_at(5, 2) and not w:can_plant(5, 2, "WallNut", true))
	if ice then
		w.time = w.time + 10
		w:update_plants(10)
		H.eq("冰封本身没有按秒自动解除的计时", w.plant_ice[502], ice)
		local function fire(damage)
			w.projectiles[1] = { kind = "pea", row = 2, x = nut.x - 25, y = nut.y - 35, dmg = damage }
			w:update_projectiles(1 / 60)
		end
		fire(20)
		H.check("同排豌豆消耗在冰封格位，冰的韧性单独结算", #w.projectiles == 0 and ice.hp == 1980)
		fire(1980)
		local restored = w:plant_at(5, 2)
		H.check("破冰创建原类植物并恢复冻结时的韧性",
			restored and restored ~= nut and restored.kind == "WallNut" and restored.hp == 3200 and restored.max_hp == 4000
			and not w.plant_ice[502] and not restored.wet_until)
	end
end

do
	local w = H.world { scene = "Night_6", pre = { { id = "LotusSpruce", col = 5, row = 2 } } }
	local plant = w:plant_at(5, 2)
	local zombie = z(w, "SnowDrownZombie", 2, 9)
	if zombie.trident_delay then zombie.trident_delay = 0 end
	for _ = 1, 42 do w:update_zombies(1 / 60) end
	if w.projectiles[1] then w:update_projectiles(1.5) end
	H.check("雪叉命中雪原融合植物时按普通伤害结算并施加潮湿",
		w:plant_at(5, 2) == plant and hp_lost(plant) == math.max(60, plant.max_hp // 5) and plant.wet_until == w.time + 5)
	local ice_shroom = w:place_preplant { id = "IceShroom", col = 6, row = 2 }
	H.check("普通寒冰菇可冰封", w.freeze_plant and w:freeze_plant(ice_shroom))
end

do
	local w = H.world { scene = "Day", pre = {
		{ id = "Pot", col = 5, row = 2 }, { id = "PeaShooter", col = 5, row = 2 },
		{ id = "Pumpkin", col = 5, row = 2 }, { id = "Cabbagepult", col = 5, row = 4 },
	} }
	local cover = w:plant_at(5, 2)
	local plant, pot = cover.on, cover.on.on
	plant.hp = 240
	H.check("冰封内株保留同格花盆和南瓜", w:freeze_plant(plant) and cover.on == pot and pot.occupant == cover)
	local ice = w.plant_ice[502]
	local before = w:hash()
	w:damage_plant_ice(ice, 1)
	H.check("冰块韧性写入帧同步哈希", w:hash() ~= before)
	w:damage_plant_ice(ice, 1999)
	H.check("内株还原到原承托层与罩壳之间",
		cover.on and cover.on.kind == "PeaShooter" and cover.on.hp == 240 and cover.on.on == pot
		and pot.occupant == cover.on and w:plant_at(5, 2) == cover)
	w:freeze_plant(cover.on)
	H.check("同格南瓜移走后破冰仍在原格还原", w:move_plant(5, 2, 7, 2))
	w:damage_plant_ice(w.plant_ice[502], 2000)
	H.check("破冰不会挂到移走的南瓜上", w:plant_at(5, 2).on == pot and w:plant_at(7, 2) == cover and not cover.on)
	local cabbage = w:plant_at(5, 4)
	cabbage.hp = 60
	local zombie = z(w, "SnowDrownZombie", 4, 9)
	if zombie.trident_delay then zombie.trident_delay = 0 end
	for _ = 1, 42 do w:update_zombies(1 / 60) end
	w:update_projectiles(1.5)
	H.check("雪叉打掉最后 60 韧性时没有可还原植物", cabbage._removed and not w.plant_ice[504])
end

do
	local w = H.world { scene = "Day", pre = { { id = "PeaShooter", col = 5, row = 3 } } }
	local plant = w:plant_at(5, 3)
	local encased = w.freeze_plant and w:freeze_plant(plant)
	local ice = encased and w.plant_ice[503]
	w.projectiles[1] = { kind = "star", row = 2, x = plant.x, y = plant.y - w.board.ch, vx = 0, vy = 1, dmg = 20 }
	w:update_projectiles(0.5)
	H.check("跨行自由弹道在进入冰块碰撞框时结算伤害", ice and ice.hp == 1980 and #w.projectiles == 0)
end

do
	local w = H.world { scene = "Day", pre = { { id = "WallNut", col = 5, row = 2 } } }
	local plant = w:plant_at(5, 2)
	w:freeze_plant(plant)
	local ice = w.plant_ice[502]
	local biter = z(w, "PaperZombie", 2, 5)
	biter.x = biter.x + 10
	biter.bite_speed = 1
	ice.hp = 100
	w:update_zombies(32 / 60)
	H.check("普咬动作进行中，首口前冰块尚无损伤", biter.state == "attack" and ice.hp == 100)
	w:update_zombies(1 / 60)
	H.eq("敌方啃咬按单次伤害扣冰块韧性", ice.hp, 50)
	w.rng = function(n)
		assert(n == 4)
		return 2
	end
	w:update_zombies(59 / 60)
	H.eq("下一次回调前冰块仍保留 50 韧性", ice.hp, 50)
	w:update_zombies(1 / 60)
	local spawned = w.zombies[2]
	H.check("僵尸啃碎冰块后在原格生成冰块僵尸",
		not w.plant_ice[502] and not w:plant_at(5, 2) and spawned
		and spawned.kind == "IceZombie" and spawned.row == 2 and spawned.x == ice.x
		and spawned.body_max_hp == 270 and spawned.armor_hp == 370)
	H.check("冰块僵尸使用客户端派兵等级与权重",
		Rules.zombies.IceZombie.summonLevel == 2 and Rules.zombies.IceZombie.summonWeight == 3000)
end

do
	local w = H.world { scene = "Day", pre = {
		{ id = "WallNut", col = 5, row = 2 }, { id = "WallNut", col = 4, row = 2 },
	} }
	w:freeze_plant(w:plant_at(5, 2))
	local ice, behind = w.plant_ice[502], w:plant_at(4, 2)
	local shooter = z(w, "PeaShooterZombie", 2, 7)
	local function shoot()
		w:fire_zombie_flat(shooter, Rules.zombies[shooter.kind], "zpea")
		w:update_projectiles(1)
	end
	ice.hp = 20
	w.rng = function(n)
		assert(n == 4)
		return 1
	end
	shoot()
	local spawned = w.zombies[2]
	H.check("先接触冰块的敌方豌豆被消耗，后方植物不受击",
		#w.projectiles == 0 and behind.hp == behind.max_hp)
	H.check("敌方豌豆击破时，可在原格生成带 1100 护甲的蓝冰僵尸",
		not w.plant_ice[502] and not w:plant_at(5, 2) and spawned
		and spawned.kind == "SnowBucketZombie" and spawned.row == 2 and spawned.x == ice.x
		and spawned.body_max_hp == 270 and spawned.armor_hp == 1100)

	w:freeze_plant(w:place_preplant { id = "PeaShooter", col = 6, row = 3 })
	local second = w.plant_ice[603]
	second.hp = 20
	shooter.charmed = true
	shooter.row, shooter.y, shooter.x = 3, w.board:row_bottom(3), w.board:col_center(4)
	shoot()
	H.check("魅惑豌豆僵尸的弹道破冰后恢复植物",
		not w.plant_ice[603] and #w.zombies == 2 and w:plant_at(6, 3)
		and w:plant_at(6, 3).kind == "PeaShooter")
end

do
	local w = H.world { scene = "Pool" }
	local first = z(w, "DrownZombie", 2, 9)
	local second = z(w, "DrownZombie", 5, 9)
	w:launch_trident(first)
	w:update_projectiles(1 / 60)
	w:launch_trident(second)
	local a, b = w.projectiles[1], w.projectiles[2]
	local x = a.x
	w:update_projectiles(1 / 60)
	H.check("不同帧出手的叉在同一个物理步推进", a.x < x and a.x == b.x and a.vy == b.vy)
end

do
	local w = H.world { scene = "Pool" }
	w:update_projectiles(1 / 60)
	local zombie = z(w, "DrownZombie", 2, 9)
	w:launch_trident(zombie)
	local shot = w.projectiles[1]
	local x = shot.x
	w:update_projectiles(1 / 60)
	H.check("空中无叉时物理步仍推进，新叉等待下一次物理步", shot.x < x)
end

for _, kind in ipairs { "Pumpkin", "Pot" } do
	local w = H.world { scene = "Day", pre = { { id = kind, col = 5, row = 3 } } }
	local plant = w:plant_at(5, 3)
	local zombie = z(w, "DrownZombie", 3, 9)
	zombie.trident_delay = 0
	for _ = 1, 42 do w:update_zombies(1 / 60) end
	local shot = assert(w.projectiles[1])
	H.check("普通叉索敌跳过 " .. kind, not shot.trident_target)
	local ux, uy = w.board.cw / 1.35, w.board.ch / w.board:unity_row_height()
	local x, y = w:plant_collision_box(plant)
	shot.x, shot.y, shot.vx, shot.vy = x - 0.6 * ux, y + 0.1 * uy, -12, 0
	w:update_projectiles(0.02)
	H.eq("未锁定的叉可以撞中 " .. kind, hp_lost(plant), math.max(60, plant.max_hp // 5))
	H.eq("撞中后消耗弹体 " .. kind, #w.projectiles, 0)
end

do
	local w = H.world { scene = "Pool" }
	local giant = z(w, "DrownGargantuar", 3, 5)
	local half = giant.body_max_hp // 2
	w:damage_lob_target({ kind = "cabbage", dmg = half }, giant)
	H.eq("三叉戟巨人恰好半血时仍持戟", giant.state, "walk")
	w:damage_lob_target({ kind = "cabbage", dmg = 1 }, giant)
	H.eq("三叉戟巨人在棋盘中部跌破半血也起手", giant.state, "throw")
	for _ = 1, 104 do w:update_zombies(1 / 60) end
	H.eq("三叉戟巨人出手前没有弹体", #w.projectiles, 0)
	w:update_zombies(1 / 60)
	H.eq("三叉戟巨人按 1.2 倍速在第 105 步投出四枚", #w.projectiles, 4)
	H.eq("三叉戟巨人投掷时没有小鬼", #w.zombies, 1)
	local ux, uy = w.board.cw / 1.35, w.board.ch / w.board:unity_row_height()
	for _, shot in ipairs(w.projectiles) do
		local dx, dy = (shot.x - giant.x) / ux, (giant.y - shot.y) / uy
		H.check("横投出手偏移及速度在 APK 区间内", shot.kind == "trident" and shot.row == 3
			and not shot.trident_target and math.abs(dx - 0.35720) <= 0.5 and math.abs(dy - 0.71326) <= 0.3
			and shot.vx >= -14 and shot.vx <= -12 and shot.vy == -1 and shot.gravity == 10)
	end
	for _ = 1, 27 do w:update_zombies(1 / 60) end
	H.eq("三叉戟巨人到退出点才恢复行走", giant.state, "walk")
	w:damage_lob_target({ kind = "cabbage", dmg = 1 }, giant)
	H.eq("三叉戟巨人低血再受伤也没有第二轮投掷", giant.state, "walk")
end

do
	local w = H.world { scene = "Pool", pre = {
		{ id = "TallNut", col = 5, row = 2 }, { id = "TallNut", col = 5, row = 3 },
	} }
	local other_row, target = w:plant_at(5, 2), w:plant_at(5, 3)
	local giant = z(w, "DrownGargantuar", 3, 7)
	w:damage_lob_target({ kind = "cabbage", dmg = giant.hp // 2 + 1 }, giant)
	for _ = 1, 105 do w:update_zombies(1 / 60) end
	for _ = 1, 40 do w:update_projectiles(1 / 60) end
	local hp = target.max_hp
	for _ = 1, 4 do hp = hp - math.max(60, hp // 5) end
	H.eq("四枚叉逐次读取同行高坚果的当前韧性", target.hp, hp)
	H.eq("横投命中后使植物潮湿五秒", target.wet_until, w.time + 5)
	H.eq("横投忽略其他行的植物", hp_lost(other_row), 0)
	H.eq("四枚叉命中后各自消耗", #w.projectiles, 0)
end

do
	local w = H.world { scene = "Pool", pre = { { id = "WallNut", col = 6, row = 3 } } }
	local nut = w:plant_at(6, 3)
	local giant = z(w, "DrownGargantuar", 3, 7)
	w:update_zombies(1 / 60)
	w:damage_lob_target({ kind = "cabbage", dmg = giant.hp // 2 + 1 }, giant)
	H.eq("巨人砸击时跌破半血先完成本轮动作", giant.state, "attack")
	for _ = 1, 122 do w:update_zombies(1 / 60) end
	H.check("砸击动作第 123 步扣血", not nut._removed)
	w:update_zombies(1 / 60)
	H.check("已有四叉待投时也完成这次砸击", nut._removed and #w.projectiles == 0)
	for _ = 1, 51 do w:update_zombies(1 / 60) end
	H.eq("砸击尚未到退出点时保持砸击", giant.state, "attack")
	w:update_zombies(1 / 60)
	H.eq("砸击第 175 步进入待投掷动作", giant.state, "throw")
end

do
	local w = H.world { scene = "Pool", pre = { { id = "KelpNut", col = 6, row = 3 } } }
	local nut = w:plant_at(6, 3)
	local giant = z(w, "DrownGargantuar", 3, 7)
	for _ = 1, 124 do w:update_zombies(1 / 60) end
	H.check("三叉戟巨人砸击水草坚果只扣 50 韧性", not nut._removed and hp_lost(nut) == 50)
	H.check("水草坚果受到砸击时给巨人叠一层水草", giant.kelp_hits == 1 and giant.kelp_until == w.time + 1)
end

do
	local w = H.world { scene = "Pool" }
	local giant = z(w, "DrownGargantuar", 3, 7)
	w:damage_lob_target({ kind = "cabbage", dmg = giant.hp // 2 + 1 }, giant)
	giant.freeze_timer = 0.5
	for _ = 1, 30 do w:update_zombies(1 / 60) end
	for _ = 1, 104 do w:update_zombies(1 / 60) end
	H.eq("冻结暂停三叉戟巨人的投掷动作", #w.projectiles, 0)
	w:damage_lob_target({ kind = "cabbage", dmg = giant.hp }, giant)
	for _ = 1, 30 do w:update_zombies(1 / 60) end
	H.eq("出手前死亡取消剩余投掷", #w.projectiles, 0)
end

do
	local w = H.world { scene = "Pool" }
	local waiting = z(w, "DrownZombie", 2, 9)
	local throwing = z(w, "DrownZombie", 5, 9)
	throwing.trident_delay = 1 / 60
	w:update_zombies(1 / 60)
	assert(throwing.state == "throw")
	w:place_preplant { id = "WallNut", col = 9, row = 2 }
	for _, drowned in ipairs({ waiting, throwing }) do
		w:damage_lob_target({ kind = "cabbage", dmg = drowned.hp - 85 }, drowned)
	end
	local delay = waiting.trident_delay
	for _ = 1, 60 do w:update_zombies(1 / 60) end
	H.check("濒死的持戟僵尸暂停倒计时，碰到植物也不开启投掷",
		waiting.trident_delay == delay and waiting.state ~= "throw")
	H.check("抬手后掉头的僵尸到离手帧也投不出三叉戟",
		#w.projectiles == 0 and not throwing.trident_spent and throwing.state ~= "throw")
end

do
	local w = H.world({ scene = "Pool", pre = {
		{ id = "WallNut", col = 5, row = 2 }, { id = "Pumpkin", col = 5, row = 2 },
		{ id = "PeaShooter", col = 6, row = 2 }, { id = "Umbrellaleaf", col = 4, row = 2 },
	} })
	local shell = w:plant_at(5, 2)
	local protected = shell.on
	local umbrella = w:plant_at(4, 2)
	w.zombie_bite_rng = function() return 1 end
	local zombie = z(w, "DrownZombie", 2, 9)
	local frozen_x = zombie.x
	H.check("三叉戟持武器时从五到九秒抽取首投",
		zombie.trident_delay and zombie.trident_delay >= 5 and zombie.trident_delay <= 9
		and math.tointeger(zombie.trident_delay))
	zombie.trident_delay = 1 / 60
	w:update_zombies(1 / 60)
	H.check("到点开始投掷且没有提前发射", zombie.state == "throw" and #w.projectiles == 0)
	for _ = 1, 40 do w:update_zombies(1 / 60) end
	H.check("投掷动作的第 41 帧前停在原位", zombie.x == frozen_x and #w.projectiles == 0)
	w:update_zombies(1 / 60)
	local shot = w.projectiles[1]
	H.check("三叉戟从四列外开始索敌并瞄准南瓜内的坚果",
		shot and shot.kind == "trident" and shot.trident_target == protected and shot.travel == 1.5)
	if shot then
		local ux, uy = 1.35 / w.board.cw, w.board:unity_row_height() / w.board.ch
		H.near("三叉戟离手点位于僵尸轴点左侧 1.41559 Unity 单位", (shot.x - zombie.x) * ux, -1.41559, 1e-5)
		H.near("三叉戟离手点位于僵尸轴点上方 2.84309 Unity 单位", (zombie.y - shot.y) * uy, 2.84309, 1e-5)
		H.near("三叉戟以轴点上方 0.5 和 1.5 秒解算瞄准初速", shot.vy, (0.5 - 2.84309) / 1.5 + 14.715 * 0.75, 1e-5)
		protected.hp = 1255
		for _ = 1, 60 do w:update_projectiles(1 / 60) end
		H.eq("三叉戟在飞行中不提前扣血", protected.hp, 1255)
		for _ = 1, 30 do w:update_projectiles(1 / 60) end
		H.check("命中按当前韧性取 20%，南瓜和普通保护伞不承伤",
			protected.hp == 1004 and hp_lost(shell) == 0 and hp_lost(umbrella) == 0)
		H.eq("命中附加五秒潮湿", protected.wet_until, w.time + 5)
	end
	for _ = 1, 18 do w:update_zombies(1 / 60) end
	H.check("第 59 帧仍在收势且原位不动", zombie.state == "throw" and zombie.x == frozen_x)
	w:update_zombies(1 / 60)
	H.check("第 60 帧收势结束", zombie.state == "walk" and zombie.x == frozen_x)
	w:update_zombies(1 / 60)
	H.near("收势后按约 0.0793 格每秒慢走", frozen_x - zombie.x, w.board.cw * 0.079305571 / 60)
	for _ = 1, 600 do w:update_zombies(1 / 60) end
	H.check("三叉戟僵尸在失去武器后不再次投掷", not w.projectiles[1] and zombie.trident_spent)
end

do
	local w = H.world { scene = "Day" }
	w.zombie_bite_rng = function() return 251 end
	local zombie = z(w, "SnowDrownZombie", 2, 9)
	zombie.trident_delay = 0
	w:update_zombies(1 / 60)
	for _ = 1, 32 do w:update_zombies(1 / 60) end
	H.eq("个体速率 1.25 的雪叉在第 32 帧仍未离手", #w.projectiles, 0)
	w:update_zombies(1 / 60)
	H.check("个体速率 1.25 的雪叉在第 33 帧离手", #w.projectiles == 1 and zombie.trident_spent)
	for _ = 1, 14 do w:update_zombies(1 / 60) end
	H.eq("加速后的第 47 帧仍在收势", zombie.state, "throw")
	w:update_zombies(1 / 60)
	H.eq("加速后的第 48 帧收势结束", zombie.state, "walk")
end

do
	local w = H.world { scene = "Roof", pre = { { id = "WallNut", col = 5, row = 3 } } }
	local zombie = z(w, "DrownZombie", 3, 9)
	zombie.trident_delay = 0
	for _ = 1, 42 do w:update_zombies(1 / 60) end
	local shot = w.projectiles[1]
	H.near("三叉戟瞄准屋顶目标时以物理坡度计算初速", shot and shot.vy, 9.14219, 1e-5)
end

do
	local w = H.world({ scene = "Pool", pre = {
		{ id = "PeaShooter", col = 5, row = 2 }, { id = "EmeraldUmbrella", col = 2, row = 2 },
	} })
	local umbrella = w:plant_at(2, 2)
	local zombie = z(w, "DrownZombie", 2, 9)
	zombie.trident_delay = 0
	for _ = 1, 42 do w:update_zombies(1 / 60) end
	local shot = w.projectiles[1]
	H.check("索敌范围内优先选绿宝石伞", shot and shot.trident_target == umbrella)
	for _ = 1, 90 do w:update_projectiles(1 / 60) end
	H.check("绿宝石伞承受四分之一的三叉戟伤害",
		hp_lost(umbrella) == umbrella.max_hp // 20 and umbrella.wet_until == 5)
end

do
	local previous = Rules.plants.RedEmeraldUmbrella
	Rules.plants.RedEmeraldUmbrella = previous or { hp = 4000, dmg = 80, umbrella = true }
	local w = H.world { scene = "Pool", pre = { { id = "RedEmeraldUmbrella", col = 5, row = 2 } } }
	local umbrella = w:plant_at(5, 2)
	local zombie = z(w, "DrownZombie", 2, 9)
	zombie.trident_delay = 0
	for _ = 1, 42 do w:update_zombies(1 / 60) end
	w:update_projectiles(1.5)
	H.check("红宝石伞先受四分之一叉伤，再应用自身减伤", hp_lost(umbrella) == 20 and umbrella.wet_until == 5)
	Rules.plants.RedEmeraldUmbrella = previous
end

for _, row in ipairs({ 2, 3 }) do
	local w = H.world { scene = "Pool" }
	local zombie = z(w, "DrownZombie", row, 9)
	w:launch_trident(zombie)
	local shot = assert(w.projectiles[1])
	local ux, uy = 1.35 / w.board.cw, w.board:unity_row_height() / w.board.ch
	local x, y = shot.x, shot.y
	w:update_projectiles(1 / 60)
	H.check("第一帧还不足一个 0.02 秒物理步", shot.x == x and shot.y == y)
	w:update_projectiles(1 / 60)
	H.near("无目标投掷每秒向左 10 单位", (shot.x - x) * ux, -0.2)
	H.near("无目标投掷从 5 向上初速扣除一物理步重力", (y - shot.y) * uy, (5 - 10 * 0.02) * 0.02)
	w:update_projectiles(2 - 2 / 60)
	if row == 2 then
		H.check("落在干地的普通叉停住并保留到寿命结束", w.projectiles[1] == shot and shot.trident_landed)
		w:update_projectiles(1)
		H.eq("恰满 3 秒时普通叉仍在场", w.projectiles[1], shot)
		w:update_projectiles(1 / 60)
		H.eq("超过 3 秒后移除普通叉", #w.projectiles, 0)
	else
		H.eq("触及水路地面立即回收普通叉", #w.projectiles, 0)
	end
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "WallNut", col = 5, row = 2 } } })
	local target = w:plant_at(5, 2)
	local zombie = z(w, "DrownZombie", 2, 9)
	zombie.trident_delay = 0
	for _ = 1, 42 do w:update_zombies(1 / 60) end
	w:remove_plant(target)
	w:place_preplant { id = "PeaShooter", col = 5, row = 2 }
	local replacement = w:plant_at(5, 2)
	for _ = 1, 90 do w:update_projectiles(1 / 60) end
	H.eq("原目标离场后，三叉戟可命中轨迹上的新植株", hp_lost(replacement), 60)
end

do
	local w = H.world { scene = "Pool", pre = { { id = "WallNut", col = 5, row = 2 } } }
	local target = w:plant_at(5, 2)
	local zombie = z(w, "DrownZombie", 2, 9)
	zombie.trident_delay = 0
	for _ = 1, 42 do w:update_zombies(1 / 60) end
	assert(w:move_plant(5, 2, 6, 2))
	local replacement = w:place_preplant { id = "PeaShooter", col = 5, row = 2 }
	w:update_projectiles(1.5)
	H.check("在场的目标挪走后继续飞原轨迹，越过瞄准时点也不伤顶替植株",
		#w.projectiles == 1 and not w.projectiles[1].trident_landed
		and hp_lost(target) == 0 and hp_lost(replacement) == 0)
	w:update_projectiles(0.2)
	H.check("挪走目标后的弹体在原轨迹末端落地", w.projectiles[1] and w.projectiles[1].trident_landed)
end

do
	local w = H.world { scene = "Pool", pre = { { id = "WallNut", col = 3, row = 2 } } }
	local zombie = z(w, "DrownZombie", 2, 9)
	zombie.trident_delay = 0
	for _ = 1, 42 do w:update_zombies(1 / 60) end
	local shot = assert(w.projectiles[1])
	w:remove_plant(w:plant_at(3, 2))
	local tall = w:place_preplant { id = "TallNut", col = 4, row = 2 }
	for _ = 1, 86 do w:update_projectiles(1 / 60) end
	H.eq("旋转的叉身进入高坚果碰撞框前不会扣血", hp_lost(tall), 0)
	w:update_projectiles(1 / 60)
	H.check("叉身接触高坚果时，弹体轴点仍在一 Unity 单位之外",
		#w.projectiles == 0 and hp_lost(tall) == tall.max_hp // 5 and (tall.x - shot.x) * 1.35 / w.board.cw > 1)
end

do
	local w = H.world({ scene = "Pool", pre = {
		{ id = "PeaShooter", col = 5, row = 2 }, { id = "Caltrop", col = 7, row = 2 },
	} })
	local zombie = z(w, "DrownZombie", 2, 7)
	zombie.trident_delay = 9
	w:update_zombies(1 / 60)
	H.check("踩到地刺不触发提前投掷", zombie.state == "walk" and #w.projectiles == 0)
	local unit = w.board.cw / 1.35
	zombie.x = w.board:col_center(5) + 1.05 * unit
	w:update_zombies(1 / 60)
	H.eq("植物碰撞框之外不提前投掷", zombie.state, "walk")
	zombie.x = w.board:col_center(5) + 0.85 * unit
	w:update_zombies(1 / 60)
	H.check("碰到普通植物提前投掷", zombie.state == "throw")
	for _ = 1, 41 do w:update_zombies(1 / 60) end
	H.check("没有四列外的目标时仍抛出武器",
		w.projectiles[1] and w.projectiles[1].kind == "trident" and not w.projectiles[1].trident_target)
end

do
	local w = H.world({ scene = "Pool", pre = {
		{ id = "SunFlower", col = 3, row = 2 }, { id = "SunFlower", col = 3, row = 4 },
	} })
	local wet, dry = w:plant_at(3, 2), w:plant_at(3, 4)
	wet.wet_until = 5
	H.tick(w, 4)
	H.near("潮湿时植物以四分之三速度推进周期", wet.timer - dry.timer, 1)
	H.tick(w, 2)
	H.check("五秒后解除潮湿", not wet.wet_until)
	H.near("潮湿结束后两株植物以相同速度更新", wet.timer - dry.timer, 1.25)
end

H.section("学者僵尸")
do
	local w = world({ "Cornpult", "Jalapeno", "IceShroom" })
	local scholar = z(w, "ElitePaperZombie", 2, 7)
	local corn = H.plant(w, "Cornpult", 2, 2)
	local function shoot_corn(draw)
		-- 只推进投掷物，给落点计算一个原地停留的目标。
		if scholar.state == "walk" then scholar.state = "attack" end
		w.rng = function(n) assert(n == 4); return draw end
		assert(w:fire_projectile(corn, Rules.plants.Cornpult))
		w:update_projectiles(3)
	end
	shoot_corn(4)
	H.check("越过护甲的玉米粒也先打书本", scholar.hp == 1800 and scholar.armor2_hp == 1080)
	local chili = H.plant(w, "Jalapeno", 1, 2)
	w:trigger_instant(chili, Rules.plants.Jalapeno)
	H.check("火爆辣椒打掉书本并保留全部本体韧性",
		scholar.hp == 720 and scholar.armor2_hp == 0 and scholar.state == "losePaper")
	shoot_corn(1)
	local ice = H.plant(w, "IceShroom", 1, 5)
	w:trigger_instant(ice, Rules.plants.IceShroom)
	H.check("掉书时免疫伤害和新施加的冻结、黄油定身",
		scholar.hp == 720 and scholar.freeze_timer == 0 and not scholar.butter_timer)
	local x = scholar.x
	for _ = 1, 114 do w:update_zombies(1 / 60) end
	H.check("掉书后的前 114 帧原地停留", scholar.x == x and scholar.state == "losePaper")
	w:update_zombies(1 / 60)
	H.check("第 115 帧怒吼，解除本体免疫", scholar.scholar_angry and scholar.state == "walk")
	w:update_zombies(1 / 60)
	H.near("怒吼后以十倍速度行走", x - scholar.x, w.board.cw * 1.3 / 60)
	shoot_corn(1)
	H.check("怒吼后黄油可伤本体并定身", scholar.hp == 680 and scholar.butter_timer == 4)
end

do
	local w = world({ "WallNut" })
	local nut = H.plant(w, "WallNut", 5, 2)
	local scholar = z(w, "ElitePaperZombie", 2, 5)
	scholar.x = nut.x + 10
	for _ = 1, 32 do w:update_zombies(1 / 60) end
	H.eq("读书时首口动画事件前不扣韧性", nut.hp, nut.max_hp)
	w:update_zombies(1 / 60)
	H.eq("读书时第 33 帧啃咬 400", nut.hp, nut.max_hp - 400)
	w.projectiles[1] = { kind = "pea", row = 2, x = scholar.x - 16, y = scholar.y - 40, dmg = 1100 }
	w:update_projectiles(1 / 60)
	for _ = 1, 115 + 10 do w:update_zombies(1 / 60) end
	H.eq("怒吼后的首口在第 11 帧落下", nut.hp, nut.max_hp - 400)
	w:update_zombies(1 / 60)
	H.eq("怒吼后啃咬提速但单口伤害仍为 400", nut.hp, nut.max_hp - 800)
	for _ = 1, 20 do w:update_zombies(1 / 60) end
	H.eq("怒吼后每 20 帧啃咬一次", nut.hp, nut.max_hp - 1200)
end

do
	local w = world()
	local scholar = z(w, "ElitePaperZombie", 2, 7)
	local function hit_with_ice()
		w.projectiles[1] = { kind = "snow", row = 2, x = scholar.x - 16, y = scholar.y - 40,
			dmg = 20, slow = 10, freeze_value = 10 }
		w:update_projectiles(1 / 60)
	end
	hit_with_ice()
	H.check("读书时冰豆累积冻结值，单发不附加寒冷",
		scholar.armor2_hp == 1080 and scholar.freeze_value == 10 and not scholar.cold)
	for _ = 1, 9 do hit_with_ice() end
	H.check("累计满冻结值后，同一发冰豆对冻结书本打四倍伤害",
		scholar.freeze_timer == 4 and scholar.armor2_hp == 840)
	w.projectiles[1] = { kind = "pea", row = 2, x = scholar.x - 16, y = scholar.y - 40, dmg = 840 }
	w:update_projectiles(1 / 60)
	w:update_zombies(1 / 60)
	H.near("书本掉落前已有的冻结可延后怒吼", scholar.scholar_roar_left, Rules.scholar.roar)
end

H.section("樱桃机枪读报僵尸")
do
	local w = world({ "WallNut" })
	w.rng = function() return 1 end
	local reader = z(w, "CherryPaperZ95", 2, 7)
	local nut = H.plant(w, "WallNut", 3, 2)
	for _ = 1, 90 do w:update_zombies(1 / 60) end
	H.check("读报期间前方有植物也不开火", #w.projectiles == 0 and nut.hp == nut.max_hp)
	w:damage_lob_target({ kind = "butter", dmg = 100, x = reader.x, y = reader.y }, reader)
	H.check("绕过二类防具的投掷物仍由报纸承伤，持报时可被黄油定身",
		reader.hp == 2900 and reader.armor2_hp == 1400 and reader.butter_timer == 4)
	w:jalapeno_fire(2, reader.x, "Jalapeno", 1800)
	H.check("灰烬击碎报纸，溢出伤害不进入本体",
		reader.hp == 1500 and reader.armor2_hp == 0 and reader.state == "losePaper")
	local x = reader.x
	w:damage_lob_target({ kind = "butter", dmg = 2000, x = x, y = reader.y }, reader)
	w:update_zombies(1)
	H.check("破报免伤且拒绝新的黄油，已有定身延后怒吼",
		reader.hp == 1500 and reader.state == "losePaper" and reader.butter_timer == 3 and reader.x == x)
	for _ = 1, 180 + 114 do w:update_zombies(1 / 60) end
	H.check("控制解除后的前 114 帧仍不移动或开火",
		reader.x == x and reader.state == "losePaper" and #w.projectiles == 0)
	w:update_zombies(1 / 60)
	H.check("破报动作第 115 帧结束并解除本体免伤", reader.paper_angry and reader.state == "walk")
	w:update_zombies(1 / 60)
	H.near("怒吼后行走速度提升为读报时的十倍", x - reader.x, w.board.cw * 1.25028252 / 60)
	w:damage_lob_target({ kind = "lob", dmg = 100, x = reader.x, y = reader.y }, reader)
	H.eq("怒吼后普通投掷伤害直接扣本体", reader.hp, 1400)
end

do
	local w = world()
	w.rng = function() return 1 end
	local reader = z(w, "CherryPaperZ95", 2, 8)
	w:jalapeno_fire(2, reader.x, "Jalapeno", 1800)
	for _ = 1, 115 do w:update_zombies(1 / 60) end
	local frames, valid = {}, true
	for frame = 1, 65 do
		local last = #w.projectiles
		local x = reader.x
		w:update_zombies(1 / 60)
		for i = last + 1, #w.projectiles do
			local p = w.projectiles[i]
			frames[#frames + 1] = frame
			valid = valid and p.dmg == 300 and p.kind == "cherry" and p.super_cherry
				and p.zombie_bullet and p.dir == -1 and p.owner == reader
				and p.flat_speed == w.board.cw * Rules.flat_pea_speed_cells
				and math.abs(p.x - (x - 0.653405 * w.board.cw / 1.35)) < 1e-6
		end
	end
	H.eq("怒吼后的两轮四连发保留所有出弹帧", table.concat(frames, ","), "15,21,28,35,45,51,58,65")
	H.check("每发都是按阵营计算的爆炸樱桃，僵尸基础伤害为 300", valid and #frames == 8)
	local target = w:place_preplant { id = "WallNut", col = 5, row = 2 }
	local adjacent = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	w.level.difficulty = 5
	local shot = w.projectiles[1]
	w.projectiles = { shot }
	w:update_projectiles(1)
	H.check("难度 5 的直击和邻格樱桃溅射各扣植物 1000",
		target.hp == target.max_hp - 1000 and adjacent.hp == adjacent.max_hp - 1000 and #w.projectiles == 0)
end

do
	local w = world()
	w.rng = function() return 1 end
	local reader = z(w, "CherryPaperZ95", 2, 7)
	reader.charmed = true
	w:damage_lob_target({ kind = "lob", dmg = 1500, x = reader.x, y = reader.y }, reader)
	for _ = 1, 115 do w:update_zombies(1 / 60) end
	reader.slow_timer = 10
	local frames = {}
	for frame = 1, 68 do
		local count = #w.projectiles
		w:update_zombies(1 / 60)
		if #w.projectiles > count then frames[#frames + 1] = frame end
	end
	H.eq("寒冷延长四次出弹的间隔，后续起手保留正在发射的一轮",
		table.concat(frames, ","), "28,41,55,68")
	local shot = w.projectiles[1]
	H.check("魅惑后樱桃朝右并使用玩家阵营", shot and shot.dir == 1 and not shot.zombie_bullet)
	w:damage_lob_target({ kind = "lob", dmg = 1100, x = reader.x, y = reader.y }, reader)
	for _ = 1, 60 do w:update_zombies(1 / 60) end
	H.check("濒死后停止出弹，已离膛的四发仍在场",
		reader.headless and #w.projectiles == 4 and w.projectiles[1] == shot)
	local nut = w:place_preplant { id = "WallNut", col = 8, row = 2 }
	w:damage_lob_target({ kind = "lob", dmg = 2000, x = reader.x, y = reader.y }, reader)
	H.check("死亡不触发额外的樱桃坚果爆炸", reader.state == "die" and nut.hp == nut.max_hp)
end

do
	local w = world({ "WallNut" })
	w.rng = function() return 1 end
	local nut = H.plant(w, "WallNut", 4, 2)
	local reader = z(w, "CherryPaperZ95", 2, 4)
	reader.x = nut.x + 10
	for _ = 1, 32 do w:update_zombies(1 / 60) end
	H.eq("读报时首口事件前保留植物韧性", nut.hp, nut.max_hp)
	w:update_zombies(1 / 60)
	H.eq("普通啃咬在第 33 帧扣 400", nut.hp, nut.max_hp - 400)
	w:damage_lob_target({ kind = "lob", dmg = 1500, x = reader.x, y = reader.y }, reader)
	for _ = 1, 115 + 10 do w:update_zombies(1 / 60) end
	H.eq("发怒后的前十帧还未落下首口", nut.hp, nut.max_hp - 400)
	w:update_zombies(1 / 60)
	H.eq("发怒后的首口提前到第 11 帧，单口仍扣 400", nut.hp, nut.max_hp - 800)
end

H.section("西瓜保护伞与红宝石伞反弹")
do
	local Adventure, World = require "src.modes.adventure", require "src.battle.world"
	local picks = {}
	for index, card in ipairs(Adventure.cards(42)) do
		if not card.secondary and (card.kind == "Melonpult" or card.kind == "Umbrellaleaf") then
			picks[#picks + 1] = index
		end
	end
	local level = assert(Adventure.plan(43, 42, picks))
	level.sun = 1000
	local assets = table.concat(Adventure.assets(level).usePlant, ",")
	H.check("冒险西瓜伞可达时预载融合产物", assets:find("MelonUmbrella", 1, true) ~= nil)
	for _, first in ipairs({ "Umbrellaleaf", "Melonpult" }) do
		local w = World.new(level)
		local pot = w:plant_at(3, 3)
		local second = first == "Umbrellaleaf" and "Melonpult" or "Umbrellaleaf"
		local planted = w:plant(3, 3, first) and w:plant(3, 3, second)
		local umbrella = w:plant_at(3, 3)
		H.check("两种落卡顺序都可融合西瓜伞", planted and umbrella.kind == "MelonUmbrella"
			and umbrella.on == pot and umbrella.hp == 2000 and w.sun == 600)
	end
end

for _, on_pot in ipairs({ false, true }) do
	local w = H.world { scene = "Day", hp_mult = 12 }
	if on_pot then w:place_preplant { id = "UmbrellaPot", col = 3, row = 3 } end
	local umbrella = w:place_preplant { id = "MelonUmbrella", col = 3, row = 3 }
	local reader = z(w, "CherryPaperZombie", 3, 8)
	local foe = z(w, "NormalZombie", 3, 6)
	local beside = w:place_preplant { id = "WallNut", col = 3, row = 4 }
	w:fire_zombie_flat(reader, Rules.zombies.CherryPaperZombie, "cherry")
	local shot = w.projectiles[1]
	w:update_projectiles(1.3)
	local damage = on_pot and 2000 or 1000
	H.check("平射樱桃转向，伞扣 200 并在翻倍前储存 1000", w.projectiles[1] == shot
		and shot.dir == 1 and not shot.zombie_bullet and shot.dmg == damage
		and umbrella.hp == umbrella.max_hp - 200 and umbrella.umbrella_energy == 1000)
	local ally = z(w, "NormalZombie", 3, 7)
	ally.charmed = true
	w:update_projectiles(1.2)
	H.check("反弹樱桃只伤对立僵尸，不伤邻格植物", #w.projectiles == 0
		and hp_lost(foe) == damage and hp_lost(ally) == 0 and beside.hp == beside.max_hp)
	local door = z(w, "DoorZombie", 3, 3)
	local start, armor = door.x, door.armor2_hp
	w:update_plants(1 / 60)
	H.check("西瓜伞用储能追加击退伤害并跳过二类防具", hp_lost(door) == 1080
		and door.armor2_hp == armor and not umbrella.umbrella_energy and umbrella.hp == umbrella.max_hp - 300)
	H.near("西瓜伞按花盆状态击退 2 或 3 Unity 单位", (door.x - start) * 1.35 / w.board.cw, on_pot and 3 or 2)
	local second = z(w, "NormalZombie", 3, 3)
	w:update_plants(1 / 60)
	H.eq("击退后未满一秒不可再次触发", hp_lost(second), 0)
	w.time = w.time + 1
	w:update_plants(1 / 60)
	H.eq("击退冷却满后只剩 80 基础伤害", hp_lost(second), 80)
end

do
	local w = H.world { scene = "Day", hp_mult = 4 }
	local umbrella = w:place_preplant { id = "MelonUmbrella", col = 3, row = 3 }
	local pumpkin = w:place_preplant { id = "Pumpkin", col = 3, row = 3 }
	local shooter = z(w, "PeaShooterZombie", 3, 8)
	w:fire_zombie_flat(shooter, Rules.zombies.PeaShooterZombie, "zpea")
	w:update_projectiles(1.3)
	H.check("外层南瓜先承伤，内层西瓜伞不反弹", #w.projectiles == 0
		and pumpkin.hp == pumpkin.max_hp - 20 and not umbrella.umbrella_energy)
	w:remove_plant(pumpkin, "shovel")
	w:fire_zombie_flat(shooter, Rules.zombies.PeaShooterZombie, "zpea")
	w:update_projectiles(1.3)
	local shot = w.projectiles[1]
	H.check("普通豌豆反弹保留原伤害且西瓜伞不扣血", shot and shot.dir == 1 and shot.dmg == 20
		and umbrella.umbrella_energy == 20 and umbrella.hp == umbrella.max_hp)
end

do
	-- 旅行模式亚种未进入现有选卡池，用 APK 韧性和公共预置入口验证减伤分支。
	local original = Rules.plants.RedEmeraldUmbrella
	Rules.plants.RedEmeraldUmbrella = original or { hp = 4000, dmg = 80, umbrella = true }
	local w = H.world { scene = "Day" }
	local umbrella = w:place_preplant { id = "RedEmeraldUmbrella", col = 3, row = 3 }
	local reader = z(w, "CherryPaperZombie", 3, 8)
	w:fire_zombie_flat(reader, Rules.zombies.CherryPaperZombie, "cherry")
	w:update_projectiles(1.3)
	local shot = w.projectiles[1]
	H.check("红宝石伞反弹樱桃实际扣 20，不储能", shot and shot.dmg == 1000 and not shot.zombie_bullet
		and umbrella.hp == 3980 and not umbrella.umbrella_energy)
	Rules.plants.RedEmeraldUmbrella = original
end

for count = 5, 6 do
	local w = H.world { scene = "Day" }
	local umbrella = w:place_preplant { id = "MelonUmbrella", col = 3, row = 3 }
	for _ = 1, count do z(w, "NormalZombie", 3, 3) end
	w:update_plants(1 / 60)
	H.eq("西瓜伞击退 " .. count .. " 只的自伤档位", umbrella.max_hp - umbrella.hp, count == 5 and 150 or 250)
end

do
	local w = H.world { scene = "Day" }
	local umbrella = w:place_preplant { id = "MelonUmbrella", col = 3, row = 3 }
	local dying = z(w, "NormalZombie", 3, 3)
	dying.headless = true
	w:update_plants(1 / 60)
	H.check("濒死僵尸单独碰伞不启动击退", not umbrella.umbrella_ready_at and umbrella.hp == umbrella.max_hp)
	local roller = z(w, "MachineNutZombie", 3, 3)
	w:update_plants(1 / 60)
	H.check("西瓜伞的击退使机械保龄球停滚", roller.roll_stopped and hp_lost(roller) == 80)
end

H.section("投篮车落点")
local function step_catapult(w, frames)
	for _ = 1, frames do w:update_zombies(1 / 60) end
end

do
	local w = H.world { scene = "Roof" }
	local target = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	z(w, "CatapultZombie", 3, 9)
	w:update_projectiles(0.01)
	step_catapult(w, 64)
	local shot = assert(w.projectiles[1])
	local x = shot.x
	w:remove_plant(target)
	w:update_projectiles(0.005)
	H.eq("新篮球沿用场上物理步相位，不立即移动", shot.x, x)
	w:update_projectiles(0.005)
	H.near("篮球等到全局 0.02 秒物理步再按完整步长前进", shot.x, x + shot.vx * 0.02)
	w:update_projectiles(1.98)
	local uy = w.board:unity_row_height() / w.board.ch
	H.near("两秒抛物线先加重力再前进，空瞄点上方余 1.4557 单位", (target.y - shot.y) * uy, 1.4557)
end

do
	local w = H.world { scene = "Roof" }
	local board = w.board
	local uy = board:unity_row_height() / board.ch
	local ground = board:row_bottom(3) - 0.5 / uy
	local shot = { kind = "basketball", row = 3, dmg = 60,
		x = board:col_center(7), y = ground - 0.02 / uy, vx = 0, vy = 2 / uy }
	w.projectiles[1] = shot
	w:update_projectiles(0.02)
	H.check("篮球首次越过地面判定线时保留该物理步的实际位置", w.projectiles[1] == shot and shot.y > ground)
	w:update_projectiles(0.02)
	H.eq("下一物理步开始时结算已下落过线的篮球", #w.projectiles, 0)
end

for _, kind in ipairs({ "basketball", "cherry_basketball" }) do
	for _, scrape in ipairs({ true, false }) do
		local w = H.world { scene = "Roof" }
		local board = w.board
		local ux, uy = board.cw / 1.35, board.ch / board:unity_row_height()
		local target = w:place_preplant { id = "WallNut", col = 3, row = 3 }
		local umbrella = w:place_preplant { id = "MelonUmbrella", col = 3, row = 2 }
		local box = Rules.basketball.boxes[kind]
		local cx, cy, hw, hh = w:plant_collision_box(target)
		local left = cx - hw - (box.width / 2 + (box.offset_x or 0)) * ux
		local top = cy - hh - (box.height / 2 - box.offset_y) * uy
		local x = scrape and left - 0.03 * ux or cx
		local y = scrape and top + 0.05 * uy or top - 0.02 * uy
		local vx, vy = scrape and 4 or -2, scrape and -4 or 2
		local shot = { kind = kind, row = 3, dmg = 60, super_cherry = kind == "cherry_basketball",
			x = x, y = y - board:physics_y(x, 0),
			vx = vx * ux, vy = (vy - Rules.basketball.gravity * 0.02) * uy }
		w.projectiles[1] = shot
		w:update_projectiles(0.02)
		if scrape then
			H.check(kind .. " 仅在两个物理采样点之间擦过屋顶坚果边角时不会触发拦截",
				w.projectiles[1] == shot and shot.kind == kind and not umbrella.umbrella_energy
				and target.hp == target.max_hp and umbrella.hp == umbrella.max_hp)
		else
			H.check(kind .. " 物理步末的重叠触发西瓜伞反投与储能",
				w.projectiles[1] == shot and shot.kind == "melon" and umbrella.umbrella_energy == 60
				and target.hp == target.max_hp
				and umbrella.hp == umbrella.max_hp - (kind == "cherry_basketball" and 100 or 0))
			H.near(kind .. " 反投从该物理步结束时的横向位置出发", shot.x, x - 0.04 * ux)
			H.near(kind .. " 反投从该物理步结束时的屋顶物理高度出发", board:physics_y(shot.x, shot.y), top + 0.02 * uy)
			w:update_projectiles(0.02)
			H.near(kind .. " 反投西瓜等到下一物理步再推进", shot.x, x)
		end
	end
end

do
	local w = H.world { scene = "Roof" }
	local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	z(w, "CatapultZombie", 3, 9)
	step_catapult(w, 64)
	local ally = z(w, "DoorZombie", 3, 3)
	ally.x, ally.charmed = ally.x + w.board.cw * 0.12, true
	local armor2 = ally.armor2_hp
	w:update_projectiles(2.3)
	H.check("普通篮球先打到同排魅惑铁门僵尸，按 60 点普通伤害结算",
		hp_lost(ally) == 60 and ally.armor2_hp == armor2 - 60 and #w.projectiles == 0 and nut.hp == nut.max_hp)
end

do
	local w = H.world { scene = "Roof" }
	local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local left = w:place_preplant { id = "MelonUmbrella", col = 2, row = 4 }
	local upper = w:place_preplant { id = "Umbrellaleaf", col = 4, row = 2 }
	z(w, "CatapultZombie", 3, 9)
	step_catapult(w, 64)
	local ball = assert(w.projectiles[1])
	w:update_projectiles(2.15)
	H.check("两把伞都能拦截时，左列的西瓜保护伞先接弹并储能",
		ball.kind == "melon" and ball.dmg == 80 and left.umbrella_energy == 60
		and upper.anim == "idle" and nut.hp == nut.max_hp)
	left.anim, upper.anim = "idle", "idle"
	local bungi = z(w, "BungiZombie", 3, 3)
	bungi.bungi_col, bungi.bungi_timer = 3, 0.8
	w:update_zombies(1 / 60)
	H.check("两把伞覆盖蹦极落点时同样先用左列的伞",
		left.anim == "block" and upper.anim == "idle" and not nut._removed)
end

H.section("浮空保护伞与冻结拦截")
do
	local w = world()
	local sunflower = w:place_preplant { id = "SunFlower", col = 3, row = 3 }
	local floating = w:place_preplant { id = "BloverUmbrella", col = 3, row = 3 }
	local shooter = z(w, "PeaShooterZombie", 3, 8)
	w:fire_zombie_flat(shooter, Rules.zombies.PeaShooterZombie, "zpea")
	w:update_projectiles(1.3)
	H.check("同格有浮空保护伞时向日葵仍承受普通豌豆伤害",
		floating.hp == floating.max_hp and sunflower.hp == sunflower.max_hp - 20 and #w.projectiles == 0)
end

do
	local w = world()
	local sunflower = w:place_preplant { id = "SunFlower", col = 4, row = 3 }
	local floating = w:place_preplant { id = "BloverUmbrella", col = 7, row = 3 }
	local shooter = z(w, "PeaShooterZombie", 3, 9)
	w:fire_zombie_flat(shooter, Rules.zombies.PeaShooterZombie, "zpea")
	w:update_projectiles(1.3)
	H.check("普通豌豆穿过单独的浮空保护伞并命中后方植物",
		floating.hp == 300 and sunflower.hp == 280 and #w.projectiles == 0)
	local reader = z(w, "CherryPaperZombie", 3, 9)
	w:fire_zombie_flat(reader, Rules.zombies.CherryPaperZombie, "cherry")
	w:update_projectiles(1.3)
	H.check("平射爆炸樱桃也穿过浮空保护伞并在后方爆炸",
		floating.hp == 300 and sunflower._removed and #w.projectiles == 0)
end

do
	local w = H.world { scene = "Roof" }
	local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local floating = w:place_preplant { id = "BloverUmbrella", col = 3, row = 3 }
	z(w, "CatapultZombie", 3, 9)
	step_catapult(w, 64)
	local shot = assert(w.projectiles[1])
	local vx = shot.vx
	for _ = 1, 145 do
		w:update_projectiles(1 / 60)
		if shot.reflect_wait or #w.projectiles == 0 then break end
	end
	H.check("浮空伞拦下同格篮球，接触即反向上抛且不扣韧性",
		w.projectiles[1] == shot and shot.reflect_wait == 0 and shot.vx == 2 * vx and shot.vy < 0
		and floating.hp == 300 and nut.hp == nut.max_hp)

	local bungi = z(w, "BungiZombie", 3, 3)
	bungi.bungi_col, bungi.bungi_timer = 3, 0.8
	w:update_zombies(0.8)
	H.check("浮空伞弹走同格蹦极并保留植物", not nut._removed and floating.hp == 300)
end

do
	local w = H.world { scene = "Roof" }
	local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local across = w:place_preplant { id = "BloverUmbrella", col = 3, row = 2 }
	local along = w:place_preplant { id = "BloverUmbrella", col = 4, row = 3 }
	z(w, "CatapultZombie", 3, 9)
	step_catapult(w, 64)
	w:update_projectiles(2.3)
	H.check("相邻行列的浮空伞均不替坚果挡球", nut.hp == nut.max_hp - 60
		and across.anim == "idle" and along.anim == "idle" and #w.projectiles == 0)
	local bungi = z(w, "BungiZombie", 3, 3)
	bungi.bungi_col, bungi.bungi_timer = 3, 0.8
	w:update_zombies(0.8)
	H.check("蹦极仍能带走相邻浮空伞覆盖不到的坚果", nut._removed)
end

do
	local w = H.world { scene = "Roof" }
	local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local floating = w:place_preplant { id = "BloverUmbrella", col = 3, row = 3 }
	local neighbor = w:place_preplant { id = "WallNut", col = 4, row = 3 }
	local truck = z(w, "CherryCatapultZombie", 3, 9)
	truck.basketballs = 20
	for fire = 1, 3 do
		step_catapult(w, fire == 1 and 64 or 121)
		w:update_projectiles(3.4)
		H.check("浮空伞挡第 " .. fire .. " 枚樱桃时自损 100，同格和邻格无伤",
			floating.hp == 300 - 100 * fire and (floating._removed == true) == (fire == 3)
			and nut.hp == nut.max_hp and neighbor.hp == neighbor.max_hp)
	end
	step_catapult(w, 121)
	w:update_projectiles(3.4)
	H.eq("浮空伞用尽韧性后，下一枚樱桃直击原本受保护的坚果", nut.hp, nut.max_hp - 1000)
end

do
	local w = H.world { scene = "Roof" }
	local target = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local umbrella = w:place_preplant { id = "MelonUmbrella", col = 3, row = 2 }
	z(w, "CatapultZombie", 3, 9)
	w:hit_snowball_plant({ dmg = 20 }, umbrella)
	step_catapult(w, 64)
	w:update_projectiles(2.3)
	H.check("白雪球冻结期间普通伞不拦投掷物", umbrella.snow_frozen_left and not umbrella.umbrella_energy
		and target.hp == target.max_hp - 60 and #w.projectiles == 0)
	local bungi = z(w, "BungiZombie", 3, 3)
	bungi.bungi_col, bungi.bungi_timer = 3, 0.8
	w:update_zombies(0.8)
	H.check("冻结期间普通伞不拦蹦极", target._removed and umbrella.anim == "idle")
	target = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	w:update_plants(5)
	step_catapult(w, 211)
	w:update_projectiles(2.3)
	H.check("自然解冻后普通伞继续接弹和储能", not umbrella.snow_frozen_left
		and umbrella.umbrella_energy == 60 and target.hp == target.max_hp)
end

do
	local w = world()
	local umbrella = w:place_preplant { id = "MelonUmbrella", col = 3, row = 3 }
	local shooter = z(w, "PeaShooterZombie", 3, 8)
	w:hit_snowball_plant({ dmg = 20 }, umbrella)
	w:fire_zombie_flat(shooter, Rules.zombies.PeaShooterZombie, "zpea")
	w:update_projectiles(1.3)
	H.check("冻结的西瓜伞直接承受平射 20 点且无储能", umbrella.hp == umbrella.max_hp - 40
		and not umbrella.umbrella_energy and #w.projectiles == 0)
	w:update_plants(5)
	w:fire_zombie_flat(shooter, Rules.zombies.PeaShooterZombie, "zpea")
	w:update_projectiles(1.3)
	H.check("解冻恢复平射反弹与储能", umbrella.hp == umbrella.max_hp - 40
		and umbrella.umbrella_energy == 20 and w.projectiles[1] and w.projectiles[1].dir == 1)
end

for _, case in ipairs({
	{ id = 1204, wave = 4, kind = "CatapultZombie", col = 1, from = 4 },
	{ id = 1358, wave = 10, kind = "CatapultZombie", col = 1 },
	{ id = 1438, wave = 7, kind = "CherryCatapultZombie", col = 1, plant_under = true },
}) do
	local Build, World = require "src.modes.build", require "src.battle.world"
	local level = assert(Build.plan(case.id, 42))
	local w = World.new(level)
	w:spawn_wave(assert(level.waves[case.wave]))
	local vehicle
	for _, zombie in ipairs(w.zombies) do
		if zombie.kind == case.kind then
			vehicle = zombie
			break
		end
	end
	local row = assert(vehicle, "配置波次缺少对应投篮车").row
	if case.from then
		H.check("挑战 " .. case.id .. " 正常落卡并用手套把浮空伞移到投篮车同行后排",
			w:plant(case.col, row, "SunFlower") and w:move_plant(case.from, row, case.col, row))
		H.near("挑战 " .. case.id .. " 移动浮空伞后的实际手套冷却", w.glove_timer, 5 / 3, 1e-9)
	elseif case.plant_under then
		local floating = assert(w:plant_at(case.col, row))
		H.check("挑战 " .. case.id .. " 直接在预置浮空伞下落向日葵卡",
			w:plant(case.col, row, "SunFlower") and w:plant_at(case.col, row) == floating)
	end
	local cherry = case.kind == "CherryCatapultZombie"
	local shot_kind = cherry and "cherry_basketball" or "basketball"
	local top = assert(w:plant_at(case.col, row))
	local sun, floating = assert(top.on), top
	local reflection, before_hp, before_umbrella_hp
	for _ = 1, cherry and 1500 or 480 do
		before_hp, before_umbrella_hp = sun.hp, floating.hp
		w:tick(1 / 60)
		for _, shot in ipairs(w.projectiles) do
			if shot.kind == shot_kind and shot.row == row and shot.reflect_wait == 0 then
				reflection = shot
				break
			end
		end
		if reflection then break end
	end
	H.check("挑战 " .. case.id .. " 浮空伞从原波次接弹并保护同格阳光植物",
		reflection and sun.hp == before_hp and floating.kind == "BloverUmbrella"
		and floating.hp == before_umbrella_hp - (cherry and 100 or 0))
end

for _, cherry in ipairs({ false, true }) do
	local w = H.world { scene = "Roof", hp_mult = 4 }
	if cherry then w:place_preplant { id = "UmbrellaPot", col = 4, row = 2 } end
	local umbrella = w:place_preplant { id = "MelonUmbrella", col = 4, row = 2 }
	local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local truck = z(w, cherry and "CherryCatapultZombie" or "CatapultZombie", 3, 9)
	if cherry then truck.basketballs = 20 end
	step_catapult(w, 64)
	local shot = assert(w.projectiles[1])
	local incoming_vx = shot.vx
	for _ = 1, 150 do
		if shot.kind == "melon" or #w.projectiles == 0 then break end
		w:update_projectiles(1 / 60)
	end
	local damage = cherry and 160 or 80
	H.check("投篮车弹被拦截后原地反投西瓜并储存 60", w.projectiles[1] == shot
		and shot.kind == "melon" and shot.lob_vx == -incoming_vx and shot.lob_vy < 0
		and shot.dmg == damage and umbrella.umbrella_energy == 60
		and umbrella.hp == umbrella.max_hp - (cherry and 100 or 0) and nut.hp == nut.max_hp)
	H.check("在飞行反投西瓜的哈希可计算", pcall(w.hash, w))
	w:update_projectiles(3)
	H.check("反投西瓜按投掷弹道命中原投篮车", #w.projectiles == 0 and hp_lost(truck) == damage)
end

do
	local w = H.world({ scene = "Roof" })
	local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local umbrella = w:place_preplant { id = "Umbrellaleaf", col = 4, row = 2 }
	local truck = w:spawn_zombie("CatapultZombie", 3)
	local last = w.board:col_center(w.board.cols)
	truck.x = last + w.board.cw * 0.36 / 1.35
	step_catapult(w, 1)
	H.check("投篮车尚未进入出手区间时继续移动", not truck.catapult_clip and #w.projectiles == 0)
	truck.x = last + w.board.cw * 0.34 / 1.35
	step_catapult(w, 63)
	H.check("进入出手区间后，动作第 63 帧仍无篮球", truck.catapult_clip == "shoot" and #w.projectiles == 0)
	step_catapult(w, 1)
	local dt = 1 / 60
	local ball = assert(w.projectiles[1])
	local board = w.board
	local uy = board:unity_row_height() / board.ch
	H.near("篮球从车后的炮口离手", (ball.x - truck.x) * 1.35 / board.cw, 1.0857)
	H.near("篮球出生在炮口上方一单位", (board:physics_y(truck.x, board:zombie_shadow_y(truck))
		- board:physics_y(ball.x, ball.y)) * uy, 2.8612)
	w:update_projectiles(2)
	H.near("飞行两秒经过瞄准格时仍在植物锚点上方 1.4557 单位", (nut.y - ball.y) * uy, 1.4557)
	H.check("篮球仍在碰撞框上方，保护伞尚未撑开", w.projectiles[1] == ball and not ball.reflect_wait
		and umbrella.anim == "idle")
	w:update_projectiles(3 * dt)
	H.check("保护伞在落点保留被拦截的篮球并开启撑伞动作",
		w.projectiles[1] == ball and ball.reflect_wait and ball.reflect_wait > 0 and not ball.arc_target
		and umbrella.anim == "block" and nut.hp == nut.max_hp and umbrella.hp == umbrella.max_hp)
	local hit_x, vx, delay = ball.x, ball.vx, assert(ball.reflect_wait)
	w:update_projectiles(delay / 2)
	local drop_y = ball.y
	H.check("反弹延时期间篮球继续下落", ball.vy and ball.vy > 0 and ball.vx == vx
		and ball.x < hit_x and ball.reflect_wait > 0)
	w:update_projectiles(delay / 2)
	local bottom_y = ball.y
	H.check("拦截后满 0.05 秒反转竖直速度并加倍水平速度",
		ball.reflect_wait == 0 and ball.vx == 2 * vx and ball.vy < 0 and bottom_y > drop_y)
	w:update_projectiles(dt)
	H.check("反弹篮球可见地向上飞", w.projectiles[1] == ball and ball.y < bottom_y)

	w:update_plants(0.25)
	local block_left = umbrella.anim_timer
	step_catapult(w, 42)
	H.eq("出手动作第 106 帧切换到装填", truck.catapult_clip, "rest")
	step_catapult(w, 168)
	H.eq("装填后第二次出手的前一帧仍只有第一颗球", #w.projectiles, 1)
	step_catapult(w, 1)
	local next_ball = w.projectiles[#w.projectiles]
	w:update_projectiles(2.2)
	H.check("仍在撑伞期间可连续拦截，动作计时保持当前相位",
		block_left == 0.5 and umbrella.anim_timer == block_left
		and next_ball.reflect_wait == 0 and nut.hp == nut.max_hp)
	w:update_projectiles(3)
	H.check("反弹后的篮球退场且全程不扣植物韧性", #w.projectiles == 0 and nut.hp == nut.max_hp)
	w:update_plants(0.5)
	step_catapult(w, 211)
	w:update_projectiles(2.2)
	H.check("收伞后下一次拦截重新撑伞", umbrella.anim == "block" and umbrella.anim_timer == 0.75)
end

do
	local w = world()
	local first = w:place_preplant { id = "WallNut", col = 4, row = 3 }
	local truck = w:spawn_zombie("CatapultZombie", 3)
	truck.x = w.board:col_center(w.board.cols) - w.board.cw * 0.1
	step_catapult(w, 60)
	local later = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	step_catapult(w, 4)
	local shot = w.projectiles[1]
	H.check("瞄准后种到更靠左的植物在下一发才成为目标", shot and shot.arc_target.col == 4)
	H.check("手套能移走原落点的坚果", w:move_plant(4, 3, 5, 3))
	local replacement = w:place_preplant { id = "WallNut", col = 4, row = 3 }
	w:update_projectiles(2)
	H.check("经过原瞄准点时，移开的植物和补种植物都未受伤",
		#w.projectiles == 1 and first.hp == first.max_hp and replacement.hp == replacement.max_hp)
	w:update_projectiles(3 / 60)
	H.check("篮球继续下落，碰到瞄准格内的补种植物", first.hp == first.max_hp and replacement.hp == replacement.max_hp - 60)
	step_catapult(w, 211)
	H.check("下一发重新寻找最左的目标", w.projectiles[1] and w.projectiles[1].arc_target.col == later.col)
end

do
	local w = world()
	local original = w:place_preplant { id = "WallNut", col = 4, row = 3 }
	local reserve = w:place_preplant { id = "WallNut", col = 7, row = 3 }
	local truck = w:spawn_zombie("CatapultZombie", 3)
	truck.x = w.board:col_center(w.board.cols)
	step_catapult(w, 63)
	H.check("出手前可把已锁定的坚果移到邻行", w:move_plant(4, 3, 4, 4))
	step_catapult(w, 1)
	local ball = assert(w.projectiles[1])
	H.check("篮球记录坚果的最新瞄点，并保留出手行", ball.arc_target.row == 4 and ball.row == 3)
	w:update_projectiles(2.2)
	H.check("篮球触到本行地面后消失，邻行坚果和预备目标都无伤",
		#w.projectiles == 0 and original.hp == original.max_hp and reserve.hp == reserve.max_hp)
end

do
	local w = world()
	local flying = w:place_preplant { id = "PeaBlover", col = 2, row = 3 }
	local pickaxe = w:place_preplant { id = "PickaxeStar", col = 3, row = 3 }
	local spikes = w:place_preplant { id = "FireSpikeRock", col = 4, row = 3 }
	local nut = w:place_preplant { id = "WallNut", col = 6, row = 3 }
	local truck = w:spawn_zombie("CatapultZombie", 3)
	truck.x = w.board:col_center(w.board.cols) - w.board.cw * 0.1
	step_catapult(w, 64)
	H.check("投篮车索敌跳过浮空植物、矿工杨桃和地刺王类",
		flying and pickaxe and spikes and w.projectiles[1] and w.projectiles[1].arc_target.col == nut.col)
end

do
	local w = H.world({ scene = "Day", deck = { "WallNut", "Umbrellaleaf" } })
	local nut = H.plant(w, "WallNut", 3, 3)
	w.cooldowns.WallNut = 0
	local nearby = H.plant(w, "WallNut", 4, 3)
	local umbrella = H.plant(w, "Umbrellaleaf", 2, 2)
	local truck = w:spawn_zombie("CherryCatapultZombie", 3)
	truck.x = w.board:col_center(w.board.cols) - w.board.cw * 0.21
	for i = 1, 5 do
		step_catapult(w, i == 1 and 64 or 211)
		H.check("前五发为普通篮球 " .. i, w.projectiles[1] and w.projectiles[1].kind == "basketball")
		w:update_projectiles(3.4)
	end
	local stop_x = truck.x
	step_catapult(w, 42)
	H.check("第五发出手后先完成普通投篮动作，再进入装填", truck.catapult_clip == "rest" and truck.x == stop_x)
	step_catapult(w, 15)
	H.check("装填过渡结束后进入红车步态", truck.catapult_clip == "walk1" and truck.x == stop_x)
	truck.freeze_timer = 1 / 60
	step_catapult(w, 1)
	H.check("冻结会一起暂停红车步态和前移", truck.catapult_clip == "walk1"
		and truck.catapult_time < 1e-9 and truck.x == stop_x)
	step_catapult(w, 15)
	H.check("红车步态过渡到爆破动作时已向前移动，尚未出弹",
		truck.catapult_clip == "shoot2" and truck.x < stop_x and #w.projectiles == 0)
	step_catapult(w, 15)
	H.near("转红前移的总距离约为四分之一格", stop_x - truck.x, w.board.cw / 4, 1e-6)
	local new_stop_x = truck.x
	step_catapult(w, 48)
	H.check("第五发之后进入爆破动作，出手前一帧无樱桃", truck.catapult_clip == "shoot2"
		and truck.basketballs == 20 and #w.projectiles == 0 and truck.x == new_stop_x)
	step_catapult(w, 1)
	H.check("第五发之后改为爆炸樱桃", truck.basketballs == 19
		and w.projectiles[1] and w.projectiles[1].kind == "cherry_basketball" and w.projectiles[1].dmg == 60)
	w:update_projectiles(3.4)
	H.check("保护伞扣 100，十字范围植物未受伤",
		umbrella.hp == umbrella.max_hp - 100 and nut.hp == nut.max_hp and nearby.hp == nearby.max_hp)
	w:remove_plant(umbrella)
	step_catapult(w, 120)
	H.check("持续锁定时，爆破片段第 121 帧才进入下一次循环出手，车身保持停驻",
		#w.projectiles == 0 and truck.x == new_stop_x)
	step_catapult(w, 1)
	w:update_projectiles(3.4)
	H.check("直击坚果只扣主目标 1000，旁边植物不受伤",
		nut.hp == nut.max_hp - 1000 and nearby.hp == nearby.max_hp)
	step_catapult(w, 121)
	w:remove_plant(nut)
	local diagonal = w:place_preplant { id = "WallNut", col = 2, row = 2 }
	local far = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	local cherry = assert(w.projectiles[1])
	w:update_projectiles(2)
	H.check("爆炸樱桃飞过空的瞄准格时继续下落", w.projectiles[1] == cherry and nearby.hp == nearby.max_hp)
	w:update_projectiles(0.08)
	H.check("第四个物理步越过空地判定线，爆炸留到下一个物理步", w.projectiles[1] == cherry
		and cherry.y > w.board:row_bottom(3) - 0.5 * w.board.ch / w.board:unity_row_height())
	w:update_projectiles(0.02)
	H.near("空地爆点保留第四步越线位置", cherry.x, w.board:col_center(3) + cherry.vx * 0.08)
	H.check("空地爆炸按落点半径结算，侧邻和靠近爆心的左斜角受伤",
		nearby.hp == nearby.max_hp - 1000 and diagonal.hp == diagonal.max_hp - 1000 and far.hp == far.max_hp)
end

do
	local w = H.world({ scene = "Roof" })
	local pot = w:place_preplant { id = "Pot", col = 1, row = 3 }
	local truck = assert(w:spawn_zombie("CherryCatapultZombie", 3))
	truck.basketballs, truck.x = 20, w.board:col_center(w.board.cols)
	step_catapult(w, 64)
	for _ = 1, 121 do
		w:update_projectiles(1 / 60)
		step_catapult(w, 1)
	end
	local trailing = assert(w.projectiles[2])
	H.check("上一枚樱桃尚未碰到花盆时，下一枚已经出手", pot.hp == pot.max_hp and trailing.arc_target.col == 1)
	w:update_projectiles(0.2)
	H.check("第一枚樱桃炸毁花盆后，后一枚继续飞行", pot._removed and w.projectiles[1] == trailing)
	w:update_projectiles(2)
	H.check("后一枚没有可碰撞的植物时，飞到原瞄点左侧的空瓦引爆",
		#w.projectiles == 0 and trailing.x < pot.x - 0.25 * w.board.cw)
end

do
	local w = H.world({ scene = "Roof" })
	w.level.speed_mult = 1.1
	w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local truck = assert(w:spawn_zombie("CherryCatapultZombie", 3))
	truck.x = w.board:col_center(w.board.cols)
	truck.basketballs, truck.catapult_clip, truck.catapult_time = 20, "rest", 0
	local stop_x = truck.x
	step_catapult(w, 85)
	H.check("变速后的爆破动作未到出手帧时不消耗弹药", #w.projectiles == 0 and truck.basketballs == 20)
	step_catapult(w, 1)
	H.check("变速后的爆破动作越过出手帧时发射", #w.projectiles == 1 and truck.basketballs == 19)
	H.near("步长跨过动作过渡帧时仍保留完整前移距离", stop_x - truck.x, w.board.cw / 4, 1e-6)
end

do
	local w = H.world({ scene = "Roof" })
	local near_pot = w:place_preplant { id = "Pot", col = 4, row = 3 }
	local near_nut = w:place_preplant { id = "WallNut", col = 4, row = 3 }
	local plant = w:place_preplant { id = "Melonpult", col = 3, row = 3 }
	local diagonal = w:place_preplant { id = "WallNut", col = 4, row = 4 }
	local truck = assert(w:spawn_zombie("CherryCatapultZombie", 3))
	truck.basketballs, truck.x = 20, w.board:col_center(w.board.cols)
	step_catapult(w, 64)
	w:update_projectiles(2.2)
	H.check("屋顶直击普通植物时十字溅射覆盖相邻花盆和植株",
		plant._removed and near_pot._removed and near_nut.hp == near_nut.max_hp - 1000)
	H.eq("普通植物的直击溅射排除斜对角", diagonal.hp, diagonal.max_hp)
end

do
	local w = H.world({ scene = "Roof" })
	local lower_left = w:place_preplant { id = "Jalapeno", col = 2, row = 4 }
	local lower_right = w:place_preplant { id = "Jalapeno", col = 4, row = 4 }
	w:explode_super_cherry({ kind = "cherry_basketball", dmg = 1000, row = 3,
		x = w.board:col_center(3), y = w.board:row_bottom(3) - 0.5 * w.board.ch / 1.45 })
	H.check("屋顶坡度使两个斜邻格的空地爆炸判定不同",
		lower_left.hp == lower_left.max_hp and lower_right._removed)
end

do
	local w = H.world({ scene = "Day", hp_mult = 2 })
	local plant = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local truck = assert(w:spawn_zombie("CherryCatapultZombie", 3))
	truck.x, truck.basketballs = w.board:col_center(w.board.cols), 20
	step_catapult(w, 64)
	local shot = assert(w.projectiles[1])
	w:remove_plant(plant, "shovel")
	local ally = z(w, "NormalZombie", 3, 3)
	ally.x, ally.charmed = ally.x + w.board.cw * 0.12, true
	w:update_projectiles(3)
	H.check("爆破篮球在落地前打中魅惑僵尸，对其造成 60 伤害",
		#w.projectiles == 0 and shot.y < ally.y - w.board.ch / 2 and ally.hp == ally.max_hp - 60)
end

do
	local w = H.world({ scene = "Day" })
	local nut = w:place_preplant { id = "CherryNut", col = 3, row = 3 }
	local nearby = w:place_preplant { id = "WallNut", col = 4, row = 3 }
	local truck = assert(w:spawn_zombie("CherryCatapultZombie", 3))
	truck.basketballs, truck.x = 20, w.board:col_center(w.board.cols)
	nut.hp = nut.max_hp - 700
	step_catapult(w, 64)
	w:update_projectiles(2.2)
	H.check("爆炸樱桃为樱桃坚果恢复 200 韧性，坚果吸收溅射", nut.hp == nut.max_hp - 500 and nearby.hp == nearby.max_hp)
	w:remove_plant(nut, "shovel")
	local shell = w:place_preplant { id = "Pumpkin", col = 3, row = 3 }
	step_catapult(w, 121)
	w:update_projectiles(2.2)
	H.check("直击南瓜只扣南瓜外壳 1000 韧性", shell.hp == shell.max_hp - 1000
		and nearby.hp == nearby.max_hp)
	local umbrella = w:place_preplant { id = "CherryUmbrella", col = 4, row = 2 }
	step_catapult(w, 121)
	w:update_projectiles(2.2)
	H.check("樱桃保护伞弹开樱桃时免伤，爆炸没有波及被保护的南瓜",
		umbrella.anim == "block" and umbrella.hp == umbrella.max_hp and shell.hp == shell.max_hp - 1000)
end

H.section("三线地刺射手的棘轮")
do
	local w = world()
	local spike = w:place_preplant { id = "ThreeSpike", col = 2, row = 3 }
	local shield = z(w, "DoorZombie", 3, 4)
	local foot = z(w, "NormalZombie", 3, 5)
	local truck = z(w, "DriverZombie", 3, 7)
	local behind = z(w, "NormalZombie", 3, 9)
	truck.hp = truck.max_hp - 200
	local armor2 = shield.armor2_hp
	w:update_plants(1 / 60)
	for _ = 1, 29 do w:update_plants(1 / 60) end
	H.eq("棘轮须等旋转片段的 0.5 秒事件", #w.projectiles, 0)
	w:update_plants(1 / 60)
	H.check("起手后的第 30 帧同时向三路出弹", #w.projectiles == 3
		and w.projectiles[1].row == spike.row and w.projectiles[2].row == 2 and w.projectiles[3].row == 4)
	for _ = 1, 120 do w:update_projectiles(1 / 60) end
	H.check("同行棘轮穿过铁门和普僵，各命中一次并绕开二类防具",
		shield.armor2_hp == armor2 and hp_lost(shield) == 5 and hp_lost(foot) == 5)
	H.eq("棘轮命中车辆先扣 5，再按本体上限扣 30%", hp_lost(truck), 200 + 5 + 405)
	H.eq("棘轮遇指定车辆销毁，车后的僵尸无伤", hp_lost(behind), 0)
end

do
	local w = world()
	w:place_preplant { id = "ThreeSpike", col = 2, row = 1 }
	z(w, "NormalZombie", 2, 5)
	local dt = 1 / 60
	H.tick(w, 31 * dt)
	H.eq("边缘发射时保留同行和唯一相邻行两发", #w.projectiles, 2)
	H.tick(w, 11 * dt)
	H.eq("边缘补弹等待 0.2 秒", #w.projectiles, 2)
	H.tick(w, dt)
	H.eq("边缘在本行补发第三枚棘轮", #w.projectiles, 3)
end

do
	local w = H.world { scene = "Pool" }
	w:place_preplant { id = "ThreeSpike", col = 2, row = 2 }
	z(w, "NormalZombie", 2, 5)
	H.tick(w, 43 / 60)
	H.check("邻格是水面时跳过该侧，不触发边缘补弹", #w.projectiles == 2
		and w.projectiles[1].row == 2 and w.projectiles[2].row == 1)
end

do
	local w = world()
	local spike = w:place_preplant { id = "ThreeSpike", col = 2, row = 3 }
	local vehicle = z(w, "CatapultZombie", 3, 2)
	w:start_spike_attack(spike)
	for _ = 1, 29 do w:update_plants(1 / 60) end
	H.check("近身扎胎在刺击片段的第 30 帧前不生效", not vehicle.catapult_puncture_at)
	w:update_plants(1 / 60)
	H.check("三线地刺继承近身扎胎，投篮车退战并延时 2 秒爆炸",
		vehicle.catapult_puncture_at == w.time + 2 and spike._removed)
end

do
	local w = world()
	local spike = w:place_preplant { id = "ThreeSpike", col = 2, row = 3 }
	local near = z(w, "NormalZombie", 3, 4)
	local truck = z(w, "CherryCatapultZombie", 3, 6)
	local far = z(w, "NormalZombie", 3, 8)
	w:fire_three_spike(spike, Rules.plants.ThreeSpike, 3, 0.1)
	w:update_projectiles(2)
	H.check("跨多个目标的一次推进依次穿过前排、命中投篮车并停弹",
		hp_lost(near) == 5 and hp_lost(truck) == 410 and hp_lost(far) == 0 and #w.projectiles == 0)
end

do
	local level = assert(require("src.modes.build").plan(1337, 42))
	local w = require("src.battle.world").new(level)
	local replay = require("src.battle.world").new(level)
	local fired, got_hit = false, false
	for _ = 1, 1800 do
		w:tick(1 / 60)
		replay:tick(1 / 60)
		for _, shot in ipairs(w.projectiles) do
			if shot.kind == "three_spike" then
				fired = true
				got_hit = got_hit or next(shot.hits) ~= nil
			end
		end
	end
	H.check("挑战 1337 的预置地刺沿原波次发射并命中", fired and got_hit)
	H.eq("棘轮的攻击和命中状态可同种子复现", w:hash(), replay:hash())
end

H.finish()
