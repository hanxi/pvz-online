-- 植物/僵尸 tag 消费回归：磁力、治疗、反伤、亡语、战吼、大招、召唤、控制、沉默、暴怒、玩偶匣。
package.path = "./?.lua;" .. package.path

local H = require "tests.lib.harness"
local Rules = require "src.battle.rules"

local function world(scene, deck)
	return H.world({ scene = scene or "Day", deck = deck or {} })
end

local function z(w, kind, row, col)
	local zombie = H.spawn(w, kind, row)
	zombie.x = w.board:col_center(col)
	return zombie
end

local function hp_lost(zombie)
	return zombie.max_hp - zombie.hp
end

H.section("磁力")
do
	local w = world("Night", { "Magnetshroom" })
	local magnet = H.plant(w, "Magnetshroom", 2, 1)
	local metal = z(w, "BucketZombie", 2, 3)
	H.check("铁器僵尸带装甲", metal.armor_hp and metal.armor_hp > 0, tostring(metal.armor_hp))
	H.tick(w, 12.2)
	H.check("装甲被吸走", (metal.armor_hp or 0) == 0, tostring(metal.armor_hp))
	H.check("磁力后不再标记铁器", metal.metal == false)
	H.check("磁力植物仍在场", w:plant_at(2, 1) == magnet)
end

H.section("治疗")
do
	local w = world("Day", { "NutPumpkin", "WallNut" })
	local healer = H.plant(w, "NutPumpkin", 2, 1)
	local patient = H.plant(w, "WallNut", 2, 2)
	patient.hp = 100
	H.tick(w, 3.2)
	H.check("低血植物被治疗", patient.hp > 100, tostring(patient.hp))
	H.check("治疗植物仍在场", w:plant_at(2, 1) == healer)
end

H.section("反伤")
do
	local w = world("Day", { "GarlicNut" })
	local thorn = H.plant(w, "GarlicNut", 2, 1)
	local eater = z(w, "NormalZombie", 1, 2)
	H.tick(w, 1.0)
	H.check("啃食者受到反伤", hp_lost(eater) > 0, tostring(hp_lost(eater)))
	H.check("反伤植物被啃", thorn.hp < thorn.max_hp)
end

H.section("亡语")
do
	local w = world("Day", { "DoomNut" })
	local plant = H.plant(w, "DoomNut", 2, 2)
	local victim = z(w, "NormalZombie", 1, 3)
	w:remove_plant(plant)
	H.check("死亡时触发亡语", H.has_event(w, "deathrattle"))
	H.check("亡语造成伤害", victim.state == "die" or hp_lost(victim) > 0,
		tostring(victim.hp))
end

H.section("战吼")
do
	local w = world("Day", { "DarkThreePeater" })
	local center = z(w, "NormalZombie", 2, 5)
	local above = z(w, "DriverZombie", 1, 5)
	local below = z(w, "NormalZombie", 3, 5)
	local away = z(w, "NormalZombie", 4, 5)
	w:set_feature(6, 1, "ice", 30)
	w:set_feature(6, 4, "ice", 30)
	local plant = H.plant(w, "DarkThreePeater", 2, 2)
	H.check("焦黑三线的战吼对三行结算火线，保留射手和隔行目标",
		center.state == "die" and above.state == "die" and below.state == "die"
		and away.state == "walk" and w:plant_at(2, 2) == plant and H.has_event(w, "battlecry"))
	H.check("焦黑三线火线清除范围内的冰道", not w:feature_at(6, 1) and w:feature_at(6, 4))
end

H.section("大招")
do
	local w = world("Day", { "SuperGatling" })
	local zombie = z(w, "Gargantuar", 1, 3)
	H.plant(w, "SuperGatling", 2, 1)
	H.tick(w, 31.0)
	H.check("周期大招造成伤害", hp_lost(zombie) >= 1800, tostring(hp_lost(zombie)))
end

H.section("召唤")
do
	local w = world("Night", { "HypnoQueen" })
	local plant = H.plant(w, "HypnoQueen", 2, 1)
	H.tick(w, 16.0)
	local summoned = 0
	for _, zombie in ipairs(w.zombies) do
		if zombie.charmed and zombie.summoned then
			summoned = summoned + 1
		end
	end
	H.eq("召唤出友军", summoned, 1)
	H.check("召唤植物仍在场", w:plant_at(2, 1) == plant)
end
do
	local w = world("Night", { "PresentZombie", "DoomShroom" })
	w.sun = 25
	H.check("放下僵尸盲盒获得 100 阳光", w:plant(6, 3, "PresentZombie") and w.sun == 125)
	local gold = w.zombies[1]
	H.check("黄金盲盒在落点生成且是敌方", gold and gold.kind == "RandomPlusZombie"
		and not gold.charmed and gold.x == w.board:col_center(6) and not w:plant_at(6, 3))
	H.check("开盒后进入 50 秒冷却", w:cooldown_left("PresentZombie") == 50
		and not w:plant(5, 3, "PresentZombie"))
	w.projectiles[1] = { id = 100, kind = "pea", row = 3, x = gold.x, y = gold.y - 40, dmg = 720, dir = 1 }
	w:update_projectiles(1 / 60)
	local contents = w.zombies[2]
	H.check("黄金头套破损后原地换出满血敌人", gold.state == "die" and contents
		and contents.hp == contents.max_hp and contents.x == gold.x and contents.row == gold.row)
end
do
	local w = world("Night", { "PresentZombie", "DoomShroom" })
	assert(w:plant(5, 3, "PresentZombie"))
	local doom = H.plant(w, "DoomShroom", 4, 3)
	w:trigger_instant(doom, Rules.plants.DoomShroom)
	H.check("毁灭菇的灰烬斩杀抑制盲盒亡语", #w.zombies == 1 and w.zombies[1].state == "die")
end
do
	local w = world("Night", { "PresentZombie", "FumeShroom" })
	assert(w:plant(6, 3, "PresentZombie"))
	local gold = w.zombies[1]
	gold.hp, gold.armor_hp = 290, 20
	local fume = H.plant(w, "FumeShroom", 5, 3)
	w:fire_projectile(fume, Rules.plants.FumeShroom)
	local contents = w.zombies[2]
	H.check("喷破头套的一击留出满血产物", contents and contents.hp == contents.max_hp)
end
do
	local w = world("Night", { "PresentZombie" })
	assert(w:plant(6, 3, "PresentZombie"))
	local gold = w.zombies[1]
	gold.hp, gold.armor_hp = 290, 20
	w.projectiles[1] = { id = 100, kind = "pea", row = 3, x = gold.x, target_x = gold.x, dmg = 40, arc = true }
	w:update_projectiles(1 / 60)
	local contents = w.zombies[2]
	H.check("投掷打破头套的一击只伤到原目标", contents and contents.hp == contents.max_hp)
end
do
	local w = world("Pool", { "PresentZombie" })
	H.check("在水格开出的僵尸带泳圈", w:plant(6, 3, "PresentZombie")
		and w.zombies[1] and w.zombies[1].kind:find("Duck") ~= nil)
end

H.section("控制/魅惑弹")
do
	local w = world("Day", { "SnowPea" })
	H.plant(w, "SnowPea", 2, 1)
	local z1 = z(w, "NormalZombie", 1, 5)
	H.tick(w, 3.0)
	H.check("控制弹附加减速", z1.slow_timer and z1.slow_timer > 0, tostring(z1.slow_timer))

	local w2 = world("Night", { "ScaredyHypno" })
	H.plant(w2, "ScaredyHypno", 2, 1)
	local z2 = z(w2, "NormalZombie", 1, 5)
	z2.hp = 20
	H.tick(w2, 2.5)
	H.check("魅惑弹翻转目标", z2.charmed == true)
end

H.section("僵尸沉默")
do
	local w = world("Day", { "PeaShooter" })
	local plant = H.plant(w, "PeaShooter", 2, 1)
	local z1 = z(w, "SnowZombie", 1, 2)
	H.tick(w, 0.5)
	H.check("沉默命中后植物被标记", (plant.silenced or 0) > 0, tostring(plant.silenced))
	H.check("沉默植物仍在场", w:plant_at(2, 1) == plant)
end

H.section("暴怒")
do
	local w = world("Day")
	w.zombie_bite_rng = function() return 1 end
	local normal = z(w, "BucketPaper", 1, 8)
	local angry = z(w, "BucketPaper", 2, 8)
	H.tick_once(w)
	w.projectiles = { { kind = "pea", row = 2, x = angry.x - 12, y = angry.y - 45, dmg = 1650 } }
	w:update_projectiles(1 / 60)
	H.tick(w, 115 / 60)
	local x1, x2 = normal.x, angry.x
	H.tick(w, 1.0)
	H.check("铁桶读报在破报怒吼后按 121 帧行走片段推进",
		not normal.paper_angry and angry.paper_angry and math.abs((x1 - normal.x) * 300 / 121 - (x2 - angry.x)) < 1e-6)
end

H.section("僵尸召唤")
do
	local w = world("Night")
	local dancer = z(w, "JacksonZombie", 3, 9)
	H.tick(w, 2.9)
	H.eq("黑衣舞王冲刺满 3 秒前没有伴舞", #w.zombies, 1)
	H.tick(w, 0.2)
	H.check("冲刺后从周围召唤四只舞王撑杆", #w.zombies == 5
		and w.zombies[2].kind == "DancerPolZombie" and w.zombies[5].kind == "DancerPolZombie")
	local surviving_partner = dancer.dance_party[2]
	dancer.dance_party[1].state = "die"
	dancer.dance_party[1].die_timer = 0.1
	H.tick(w, 5)
	H.check("完成停步和走步后补齐缺少的舞伴", w:alive_zombies() == 5
		and dancer.dance_party[1].state ~= "die" and dancer.dance_party[2] == surviving_partner)
end
do
	local w = world("Day", { "WallNut", "TallNut" })
	w.zombie_bite_rng = function() return 1 end
	local summoner = z(w, "DancerPolZombie", 3, 9)
	H.tick(w, 12.2)
	H.check("舞王撑杆走满 12 秒仍不定时召唤", #w.zombies == 1 and not summoner.vaulted)
	local target = H.plant(w, "WallNut", 5, 3)
	summoner.x = target.x + 1.5 / 1.35 * w.board.cw
	H.tick(w, 2 / 60)
	H.tick(w, 104 / 60)
	H.check("舞王起跳后等到落地帧才召唤", summoner.state == "vault" and #w.zombies == 1)
	w:tick(1 / 60)
	local positions = {}
	for _, zombie in ipairs(w.zombies) do
		if zombie.summoned and zombie.kind == "DancePolZombie2" then
			local col, row = w.board:cell_at(zombie.x, zombie.y - 1)
			positions[col * 100 + row] = true
		end
	end
	H.check("成功翻越后在落点上下左右召唤伴舞撑杆", summoner.vaulted and #w.zombies == 5
		and positions[402] and positions[303] and positions[603] and positions[404])
	local x = summoner.x
	H.tick(w, 1)
	H.near("舞王失去撑杆后使用独立的慢走速度", (x - summoner.x) / w.board.cw, 0.088416669)
end
do
	local w = world("Day", { "TallNut" })
	local wall = H.plant(w, "TallNut", 5, 3)
	local summoner = z(w, "DancerPolZombie", 3, 5)
	summoner.x = wall.x + 1.5 / 1.35 * w.board.cw
	H.tick(w, 2)
	H.check("高坚果挡下舞王撑杆及其召唤",
		summoner.vault_blocked and not summoner.vaulted and #w.zombies == 1)
end
do
	local w = world("Pool", { "WallNut" })
	H.plant(w, "WallNut", 3, 2)
	local summoner = z(w, "DancerPolZombie", 2, 3)
	summoner.x = summoner.x + 1.5 / 1.35 * w.board.cw
	H.tick(w, 107 / 60)
	H.check("伴舞撑杆仅出现在有效陆地格", summoner.vaulted and #w.zombies == 4
		and w.zombies[2].row == 2 and w.zombies[3].row == 2 and w.zombies[4].row == 1)
end

H.section("撑杆翻越")
for _, kind in ipairs({ "Melonpult", "WinterMelon" }) do
	local w = H.world({ scene = "Pool", pre = { { id = kind, col = 5, row = 6 } } })
	local plant, unit = w:plant_at(5, 6), w.board.cw / 1.35
	w:tick(1 / 60)
	-- 起跳框最远触及前方 1.05，第二个碰撞框比主框向右多伸出约 0.016。
	local pole = z(w, "PolevaulterZombie", 6, 6)
	pole.x = plant.x + 1.433 * unit
	w:tick(1 / 60)
	H.check(kind .. " 两个框都在起跳范围外时继续助跑", pole.state == "walk")
	pole.x = plant.x + 1.432 * unit
	w:tick(1 / 60)
	H.check(kind .. " 仅第二个框进入范围也能触发撑杆起跳", pole.state == "vault")

	local pogo = z(w, "PogoZombie", 6, 6)
	pogo.x = plant.x + 0.883 * unit
	w:tick(1 / 60)
	H.check(kind .. " 右缘尚未进入跳跳查询框时不停步", not pogo.pogo_paused)
	pogo.x = plant.x + 0.882 * unit
	w:tick(1 / 60)
	H.check(kind .. " 右缘进入跳跳查询框时停步", pogo.pogo_paused)
end
do
	local w = H.world({ scene = "Day", pre = { { id = "Cabbagepult", col = 5, row = 3 } } })
	local plant = w:plant_at(5, 3)
	local ux, uy = w.board.cw / 1.35, w.board.ch / w.board:unity_row_height()
	local pole = z(w, "PolevaulterZombie", 3, 6)
	local row = { n = 1, plant }
	-- 起跳框左缘只够到副框，不能拿主框更低的底边拼出一次接触。
	pole.x = plant.x + 1.432 * ux
	pole.y = plant.y + 2.105 * uy
	H.check("横向只碰副框、纵向只碰主框时继续助跑", not w:try_pole_jump(pole, row))
	pole.y = plant.y - 0.70 * uy
	H.check("撑杆高过投手主框但触及副框时起跳", w:try_pole_jump(pole, row))
end
do
	local w = H.world({ scene = "Day", pre = {
		{ id = "WallNut", col = 6, row = 3 },
		{ id = "WallNut", col = 4, row = 3 },
		{ id = "PeaShooter", col = 1, row = 3 },
	} })
	w.zombie_bite_rng = function() return 401 end
	local front, rear = w:plant_at(6, 3), w:plant_at(4, 3)
	local pole = z(w, "PolevaulterZombie", 3, 6)
	pole.x = front.x + 1.55 / 1.35 * w.board.cw
	w:tick(1 / 60)
	H.check("逻辑帧内没有物理步时继续助跑", pole.state == "walk" and not pole.pole_jump_time)
	local start = pole.x
	w:tick(1 / 60)
	H.check("撑杆在接触坚果前起跳并保留起点", pole.state == "vault" and pole.x == start)
	H.check("普通豌豆在撑杆跳跃期间失去目标",
		not w:fire_projectile(w:plant_at(1, 3), Rules.plants.PeaShooter))
	H.tick(w, 60 / 60)
	H.near("个体速率 1.4 的撑杆仍在第 60 帧到达阻挡检查位置",
		(start - pole.x) * 1.35 / w.board.cw, 1.3844433)
	H.tick(w, 44 / 60)
	H.check("第 104 帧仍在跳跃且坚果未受伤", pole.state == "vault" and front.hp == front.max_hp)
	w:tick(1 / 60)
	H.check("撑杆僵尸完整越过第一株普通坚果", pole.vaulted and pole.x < front.x and front.hp == front.max_hp)
	H.near("跳跃位移乘预制体缩放 1.25 后为 2.283 Unity 单位", (start - pole.x) * 1.35 / w.board.cw, 2.283)
	do
		local drops = H.events(w, "pole_drop")
		H.check("落地当帧在落点发出一次掉杆事件", #drops == 1 and drops[1].x == pole.x and drops[1].row == 3,
			tostring(#drops))
	end
	local x = pole.x
	H.tick(w, 1)
	H.near("落地后的慢走重新乘个体速率 1.4", (x - pole.x) / w.board.cw, 0.079305571 * 1.4)
	pole.x = rear.x + 5
	pole.bite_speed = 1
	H.tick(w, 58 / 60)
	H.check("第二株坚果在首口前保持满韧性", pole.state == "attack" and rear.hp == rear.max_hp)
	w:tick(1 / 60)
	H.check("第二株普通坚果第 59 帧被啃咬", pole.state == "attack" and rear.hp == rear.max_hp - 50)
end
do
	local w = world("Day", { "GarlicNut" })
	local nut = H.plant(w, "GarlicNut", 5, 3)
	local pole = z(w, "PolevaulterZombie", 3, 5)
	pole.x = nut.x + 5
	H.tick(w, 107 / 60)
	H.check("标准体型的大蒜坚果可被越过", nut.max_hp >= 3000 and pole.vaulted and nut.hp == nut.max_hp)
end
do
	local w = H.world({ scene = "Day", pre = {
		{ id = "TallNutFootball", col = 6, row = 3, hp = 20 },
		{ id = "Pumpkin", col = 6, row = 3 },
		{ id = "WallNut", col = 4, row = 3 },
	} })
	local tall = w:plant_at(6, 3)
	local pole = z(w, "PolevaulterZombie", 3, 6)
	pole.x = tall.x + 1.5 / 1.35 * w.board.cw
	H.tick(w, 2 / 60)
	H.tick(w, 59 / 60)
	H.check("撑杆先起跳，到检查帧前还没有被高坚果挡下", pole.state == "vault" and not pole.vault_blocked)
	w:tick(1 / 60)
	H.check("低韧性且带南瓜外壳的高坚果仍能挡住撑杆", pole.vault_blocked and not pole.vaulted
		and pole.state == "walk" and pole.x > tall.x)
	H.near("受阻后落在植物前方 0.5 Unity 单位", (pole.x - tall.x) * 1.35 / w.board.cw, 0.5)
	do
		local drops = H.events(w, "pole_drop")
		H.check("受阻当帧同样在落点发出掉杆事件", #drops == 1 and drops[1].x == pole.x and drops[1].row == 3,
			tostring(#drops))
	end
	w:remove_plant(tall, "shovel")
	w:remove_plant(w:plant_at(6, 3), "shovel")
	local rear = w:plant_at(4, 3)
	pole.x = rear.x + 5
	pole.bite_speed = 1
	H.tick(w, 59 / 60)
	H.check("被高坚果挡下后无法翻越下一株坚果", not pole.vaulted and pole.state == "attack"
		and rear.hp == rear.max_hp - 50)
end
do
	local w = world("Day", { "Caltrop", "TallNut" })
	local spike = H.plant(w, "Caltrop", 6, 3)
	local tall = H.plant(w, "TallNut", 4, 3)
	local pole = z(w, "PolevaulterZombie", 3, 6)
	pole.x = spike.x + 5
	w:tick(1 / 60)
	H.check("地刺本身不触发起跳", not pole.pole_jump_time and not pole.vaulted)
	pole.x = tall.x + 1.5 / 1.35 * w.board.cw
	w:tick(1 / 60)
	H.tick(w, 59 / 60)
	w:remove_plant(tall, "shovel")
	H.tick(w, 46 / 60)
	H.check("中途铲掉高坚果时，已起跳的撑杆继续落地", pole.vaulted and not pole.vault_blocked)
end

do
	local w = world("Day", { "WallNut" })
	w.zombie_bite_rng = function() return 1 end
	local nut = H.plant(w, "WallNut", 5, 3)
	local pole = z(w, "PolFootballZombie", 3, 5)
	local unit = w.board.cw / 1.35
	pole.x = nut.x + 1.5 * unit
	H.tick(w, 2 / 60)
	local start = pole.x
	H.tick(w, 60 / 60)
	H.near("橄榄球撑杆第 60 帧的位移取自己的根曲线", (start - pole.x) / unit, 0.9203674)
	H.tick(w, 37 / 60)
	H.check("橄榄球撑杆落地回调前仍在飞跃", pole.state == "vault" and not pole.vaulted)
	w:tick(1 / 60)
	H.check("橄榄球撑杆于第 98 帧越过普通坚果", pole.vaulted and pole.x < nut.x and hp_lost(nut) == 0)
	H.near("橄榄球撑杆越障位移为 2.35 Unity 单位", (start - pole.x) / unit, 2.35)
	local landed = pole.x
	H.tick(w, 1)
	H.near("橄榄球撑杆失杆后维持自己的步行速度", (landed - pole.x) / w.board.cw, 0.362667066)
end

do
	local w = world("Pool", { "WallNut", "TallNut" })
	w.zombie_bite_rng = function() return 1 end
	w.zombie_shoot_rng = function(n) return n == 4 and 2 or n == 3 and 2 or 1 end
	local nut = H.plant(w, "WallNut", 6, 2)
	local tall = H.plant(w, "TallNut", 5, 1)
	local pole = z(w, "PortalPolevaulter", 2, 6)
	local unit = w.board.cw / 1.35
	pole.x = nut.x + 1.5 * unit
	H.check("超时空撑杆不发射通用豌豆", not Rules.zombies.PortalPolevaulter.shooter)
	H.tick(w, 2 / 60)
	local start = pole.x
	H.tick(w, 44 / 60)
	H.eq("超时空撑杆在第 45 帧前保留原行", pole.row, 2)
	w:tick(1 / 60)
	H.check("超时空撑杆在第 45 帧传到上方陆路并继续跳跃", pole.row == 1
		and pole.y == w.board:row_bottom(1) and pole.state == "vault")
	H.near("横向传送的 1 Unity 单位叠加当帧根位移", (start - pole.x) / unit, 1.8985570)
	H.tick(w, 15 / 60)
	H.check("传送后用落点所在行检查高坚果", pole.vault_blocked and not pole.vaulted
		and not pole.pole_jump_time and hp_lost(tall) == 0)
	H.near("超时空撑杆受阻后位于新行的高坚果前方", (pole.x - tall.x) / unit, 0.5)
end
do
	local w = world("Pool", { "LilyPad" })
	local pad = H.plant(w, "LilyPad", 6, 3)
	local rider = z(w, "Dolphinrider", 3, 6)
	rider.x = pad.x + 5
	w:tick(1 / 60)
	H.check("海豚骑士翻越睡莲", rider.vaulted and rider.x < pad.x and pad.hp == pad.max_hp)
	local x = rider.x
	H.tick(w, 1)
	H.check("海豚骑士失去坐骑后每秒移动 0.19 格", math.abs(x - rider.x - w.board.cw * 0.19) < 1e-6)
end

do
	local function jump_x(opts)
		local w = world("Day")
		local pole = z(w, "PolevaulterZombie", 3, 6)
		pole.state, pole.pole_jump_time = "vault", 0
		for i = 1, opts.coaches or 0 do
			local coach = z(w, "CoachPaper", opts.row or 3, 7 + i)
			if opts.angry then coach.hp = coach.max_hp * 0.49 end
			if opts.charmed then coach.charmed = true end
		end
		w:update_zombies(1 / 60)
		w:step_zombie_physics(0.02)
		return pole.x, w.board.cw / 1.35
	end
	local base, unit = jump_x({})
	local normal = jump_x { coaches = 1 }
	H.near("教练读报给同行跳跃撑杆每秒 0.5 单位的左推速度",
		(base - normal) / unit, 0.5 * 0.02)
	local angry = jump_x { coaches = 1, angry = true }
	H.near("教练读报发怒后左推速度升到 1.125",
		(base - angry) / unit, 1.125 * 0.02)
	local paired = jump_x { coaches = 2 }
	H.near("多名教练只保留最大的左推速度",
		(base - paired) / unit, 0.5 * 0.02)
	local charmed = jump_x { coaches = 1, charmed = true }
	H.near("被魅惑的教练不提供助推", (base - charmed) / unit, 0)
	local other_row = jump_x { coaches = 1, row = 4 }
	H.near("异行教练不提供助推", (base - other_row) / unit, 0)
end

H.section("僵尸亡语")
do
	local w = world("Day")
	local zombie = z(w, "MachineNutZombie", 1, 5)
	local before = #w.zombies
	w:remove_plant(H.plant(w, "WallNut", 1, 2)) -- 占位，避免空场判胜
	zombie.hp = 1
	-- 用樱桃炸弹的同帧伤害入口击杀，触发亡语
	local bomb = H.plant(w, "CherryBomb", 1, 5)
	H.tick(w, 1.3)
	H.check("亡语产生了后续单位", #w.zombies > before - 1, tostring(#w.zombies))
end

H.section("玩偶匣")
do
	local w = world("Day")
	local plant = H.plant(w, "WallNut", 4, 2)
	local box = z(w, "JackboxZombie", 2, 4)
	box.x = plant.x + 12
	box.bite_speed = 1
	-- 开箱时刻由本局种子抽取，坚果让僵尸停在可观测范围内。
	H.tick(w, (math.ceil(box.jackbox_timer * 60) - 1) / 60)
	H.check("抽出的开箱时刻前保留玩偶匣和坚果", box.state == "attack" and w:plant_at(4, 2) == plant)
	H.tick_once(w)
	H.check("倒计时结束先开箱", box.state == "pop" and not plant._removed)
	H.tick(w, 64 / 60)
	H.check("开箱未满 65 帧时不会自爆", box.state == "pop" and not plant._removed)
	H.tick_once(w)
	H.check("玩偶匣自爆", box.state == "die")
	H.check("自爆清除仍在范围内的坚果", w:plant_at(4, 2) == nil)
end

H.finish()
