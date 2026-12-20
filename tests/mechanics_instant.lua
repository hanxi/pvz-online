-- 一次性植物效果族回归：bomb/row/global/freeze/chew/squash/mine/pull/charm/sun。
-- 先做分类覆盖率，再逐族验证行为；最后验证自动拾取与原版冷却校准。
package.path = "./?.lua;" .. package.path

local H = require "tests.lib.harness"
local Rules = require "src.battle.rules"

local function world(opts)
	opts = opts or {}
	opts.scene = opts.scene or "Day"
	opts.deck = opts.deck or {
		"CherryBomb", "Jalapeno", "IceShroom", "IceDoom", "Chomper", "Squash",
		"PotatoMine", "Tanglekelp", "HypnoShroom", "SunBomb",
	}
	return H.world(opts)
end

local function night(opts)
	opts = opts or {}
	opts.scene = "Night"
	return world(opts)
end

local function put(world, kind, col, row)
	return H.plant(world, kind, col, row)
end

local function zombie_at(world, kind, row, col)
	local z = H.spawn(world, kind, row)
	z.x = world.board:col_center(col)
	return z
end

-- 1) 分类覆盖率：全部 instant 有显式效果族（原 77 株 + 诸神图鉴 3 株）
H.section("即时植物分类覆盖率")
do
	local allowed = {
		bomb = true, row = true, global = true, freeze = true, chew = true,
		squash = true, mine = true, pull = true, charm = true, sun = true,
	}
	local n, bad, missing = 0, {}, {}
	for id, def in pairs(Rules.plants) do
		if def.archetype == "instant" then
			n = n + 1
			if not def.effect then
				missing[#missing + 1] = id
			elseif not allowed[def.effect] then
				bad[#bad + 1] = id .. ":" .. tostring(def.effect)
			end
		end
	end
	H.eq("instant 数量为 80", n, 80)
	H.eq("全部 instant 有 effect", #missing, 0, table.concat(missing, ","))
	H.eq("effect 都在已知族内", #bad, 0, table.concat(bad, ","))
	H.check("寒冰菇归入 freeze", Rules.plants.IceShroom.effect == "freeze")
	H.check("魅惑菇归入 charm", Rules.plants.HypnoShroom.effect == "charm")
	H.check("Icedoom 主效果 global + freeze 追加",
		Rules.plants.IceDoom.effect == "global"
		and table.concat(Rules.plants.IceDoom.extra or {}, ",") == "freeze")
end

H.section("超时空毁灭菇")
do
	local w = world { deck = { "PortalDoom" } }
	local near = zombie_at(w, "NormalZombie", 3, 3)
	local fresh = zombie_at(w, "SuperGargantuar", 3, 4)
	local portaled = zombie_at(w, "SuperGargantuar", 4, 4)
	local far = zombie_at(w, "NormalZombie", 3, 9)
	portaled.portal_left, portaled.portal_elapsed = 1.25, 0.5
	local plant = put(w, "PortalDoom", 2, 3)
	for _ = 1, 21 do w:update_plants(1 / 60) end
	H.check("白天保持清醒，第 22 步之前不引爆",
		not plant.asleep and w:plant_at(2, 3) == plant and near.hp == near.max_hp)
	w:update_plants(1 / 60)
	local crater = w:feature_at(2, 3)
	H.check("五单位爆圈命中范围内目标并留下弹坑",
		near.state == "die" and far.hp == far.max_hp and crater and crater.kind == "crater")
	H.check("幸存目标开始四秒传送，已有传送的目标累计增加 108 秒",
		fresh.portal_left == 4 and portaled.portal_left == 1.25 and portaled.portal_elapsed == 108.5)
end

-- 2) bomb：只伤 1.5 格矩形
H.section("bomb")
do
	local w = world()
	local inside = zombie_at(w, "NormalZombie", 2, 3)
	local outside = zombie_at(w, "NormalZombie", 4, 3)
	put(w, "CherryBomb", 3, 2)
	H.tick(w, 1.3)
	H.check("矩形内僵尸死亡", inside.state == "die")
	H.check("矩形外僵尸存活", outside.state ~= "die")
	H.check("爆炸后植物移除", w:plant_at(3, 2) == nil)
end

-- 3) row：只伤本行
H.section("row")
do
	local w = world()
	local same = zombie_at(w, "NormalZombie", 2, 4)
	local other = zombie_at(w, "NormalZombie", 3, 4)
	put(w, "Jalapeno", 4, 2)
	H.tick(w, 1.3)
	H.check("本行僵尸死亡", same.state == "die")
	H.check("邻行僵尸存活", other.state ~= "die")
end
do
	local w = world()
	local cold = zombie_at(w, "Gargantuar", 2, 6)
	local frozen = zombie_at(w, "Gargantuar", 2, 8)
	cold.slow_timer, cold.freeze_value, cold.cold = 10, 90, true
	frozen.slow_timer, frozen.freeze_timer, frozen.freeze_value, frozen.cold = 14, 4, 10, true
	put(w, "Jalapeno", 4, 2)
	H.tick(w, 1.3)
	H.check("火爆辣椒解除幸存者的寒冷并保留未触发的冻结值",
		cold.hp == cold.max_hp - 1800 and cold.slow_timer == 0 and not cold.cold and cold.freeze_value == 90)
	H.check("火爆辣椒解冻时清除冻结值",
		frozen.hp == frozen.max_hp - 1800 and frozen.freeze_timer == 0 and frozen.freeze_value == 0)
end

-- 4) 毁灭菇的范围以种下的格子为中心。
H.section("DoomShroom")
do
	local w = night({ deck = { "DoomShroom", "PeaShooter" } })
	local near = zombie_at(w, "FootballZombie", 1, 6)
	local far = zombie_at(w, "NormalZombie", 5, 9)
	local doom = put(w, "DoomShroom", 4, 3)
	w:trigger_instant(doom, Rules.plants.DoomShroom)
	H.check("灰烬在范围内按本体斩杀有盔甲的目标", near.state == "die")
	H.check("圆外僵尸未受伤", far.hp == far.max_hp)
	local crater = w:feature_at(4, 3)
	H.check("毁灭菇留下 180 秒弹坑", crater and crater.kind == "crater" and crater.timer == 180)
	H.check("弹坑占格", not w:can_plant(4, 3, "PeaShooter"))
end
do
	local w = H.world({ scene = "Pool", deck = { "LilyPad", "DoomShroom" } })
	put(w, "LilyPad", 4, 3)
	local doom = put(w, "DoomShroom", 4, 3)
	w:trigger_instant(doom, Rules.plants.DoomShroom)
	H.check("水格清除同格睡莲且无弹坑", not w:plant_at(4, 3) and not w:feature_at(4, 3))
end

H.section("樱桃炸弹融合立即爆炸")
do
	local function fuse_world(base)
		local w = H.world { scene = "Day", deck = { "CherryBomb" } }
		-- 融合配方只在冒险关开放；即时植物的爆炸不依赖波次。
		w.level.adventure = true
		w:place_preplant { id = base, col = 3, row = 3 }
		return w
	end
	local function near_zombie(w, offset)
		local z = w:spawn_zombie("NormalZombie", 3)
		z.x = w.board:col_center(3) + (offset or 0) * w.board.cw
		return z
	end

	local w = fuse_world("WallNut")
	local near = near_zombie(w, 0)
	local far = near_zombie(w, 3)
	H.check("樱桃炸弹种在坚果上仍融合成樱桃坚果",
		w:plant(3, 3, "CherryBomb") and w:plant_at(3, 3).kind == "CherryNut")
	H.check("融合当帧立刻爆炸，命中同格僵尸", near.state == "die" and near.hp <= 0)
	H.eq("爆圈外的僵尸不受伤", far.hp, far.max_hp)
	H.check("爆炸只结算一次且保留融合后的植物",
		#H.events(w, "explode") == 1 and w:plant_at(3, 3).kind == "CherryNut")
	H.check("融合爆炸发出 instant 事件", #H.events(w, "instant") == 1)

	-- 原版体系机制①：向日葵与毁灭菇融合时跳过这次爆炸。
	local sunflower = fuse_world("SunFlower")
	local sun_z = near_zombie(sunflower, 0)
	sunflower:plant(3, 3, "CherryBomb")
	H.check("种在向日葵上跳过融合爆炸（对应阳光炸弹）", sun_z.hp == sun_z.max_hp)

	local doom = fuse_world("DoomShroom")
	local doom_z = near_zombie(doom, 0)
	doom:plant(3, 3, "CherryBomb")
	H.check("种在毁灭菇上跳过融合爆炸（对应毁灭樱桃）", doom_z.hp == doom_z.max_hp)
end

H.section("灰烬伤害与冰封")
do
	local w = night()
	local near = w:place_preplant { id = "PeaShooter", col = 5, row = 4, hp = 123 }
	local far = w:place_preplant { id = "PeaShooter", col = 6, row = 3 }
	w:freeze_plant(near)
	w:freeze_plant(far)
	w.fertilizer_stock = 1
	H.check("普通冰封不接受肥料",
		not w:can_fertilize(5, 4) and not w:fertilize(5, 4) and w.fertilizer_stock == 1)
	local function explode_ice()
		local cherry = w:place_preplant { id = "CherryBomb", col = 4, row = 3 }
		w:trigger_instant(cherry, Rules.plants.CherryBomb)
	end
	explode_ice()
	H.eq("斜对角冰块的碰撞框与樱桃爆圈相交时扣 1800 韧性", w.plant_ice[504].hp, 200)
	H.eq("樱桃爆圈外的同排冰块保持完整", w.plant_ice[603].hp, 2000)
	explode_ice()
	local pea = w:plant_at(5, 4)
	H.check("第二次樱桃爆炸还原冰封记录中的韧性",
		not w.plant_ice[504] and pea and pea.kind == "PeaShooter" and pea.hp == 123 and #w.zombies == 0)
end

do
	local w = night()
	w:freeze_plant(w:place_preplant { id = "PeaShooter", col = 1, row = 3 })
	w:freeze_plant(w:place_preplant { id = "PeaShooter", col = 9, row = 3 })
	local doom = w:place_preplant { id = "DoomShroom", col = 5, row = 3 }
	w:trigger_instant(doom, Rules.plants.DoomShroom)
	H.eq("毁灭菇的偏左爆圈覆盖西侧冰块", w.plant_ice[103].hp, 200)
	H.eq("距植株同样远的右侧冰块在爆圈外", w.plant_ice[903].hp, 2000)
	local ice_doom = w:place_preplant { id = "IceDoom", col = 1, row = 1 }
	w:trigger_instant(ice_doom, Rules.plants.IceDoom)
	H.check("寒冰毁灭菇在全场扣除冰块韧性",
		not w.plant_ice[103] and w:plant_at(1, 3) and w.plant_ice[903].hp == 200)
end

do
	local w = night()
	w:freeze_plant(w:place_preplant { id = "PeaShooter", col = 9, row = 2 })
	w:freeze_plant(w:place_preplant { id = "PeaShooter", col = 3, row = 3 })
	local jalapeno = w:place_preplant { id = "Jalapeno", col = 2, row = 2 }
	w:trigger_instant(jalapeno, Rules.plants.Jalapeno)
	H.eq("火爆辣椒扣除整行冰封中的 1800 韧性", w.plant_ice[902].hp, 200)
	H.eq("火线不影响邻行冰封", w.plant_ice[303].hp, 2000)
end

-- 5) freeze：地面伤害和冻结、寒冷分别结算。
H.section("freeze")
do
	local w = night()
	local z = zombie_at(w, "NormalZombie", 3, 4)
	local flying = zombie_at(w, "BalloonZombie", 2, 8)
	z.red_heat = true
	put(w, "IceShroom", 4, 3)
	H.tick(w, 1.6)
	H.eq("寒冰菇先解除红温再对地面造成 20 点伤害", z.max_hp - z.hp, 20)
	H.check("寒冰菇解除红温", not z.red_heat and z.cold)
	-- 气球僵尸的冻结免疫只在空中生效，地面目标仍正常冻结。
	H.check("飞行气球免疫寒冰菇的冻结和伤害", flying.freeze_timer == 0 and flying.hp == flying.max_hp)
	H.near("飞行气球受到 15 秒寒冷", flying.slow_timer, 14.9)
	H.check("冻结计时约 4s", z.freeze_timer > 3.5 and z.freeze_timer <= 4.0,
		tostring(z.freeze_timer))
	H.near("寒冰菇引爆 0.1 秒后还剩 13.9 秒寒冷", z.slow_timer, 13.9)
end
do
	local w = night()
	local door = zombie_at(w, "DoorZombie", 1, 6)
	local fire = zombie_at(w, "TallFireNutZombie", 2, 6)
	local obsidian = zombie_at(w, "ObsidianTallNutZombie", 3, 6)
	local scholar = zombie_at(w, "ElitePaperZombie", 4, 6)
	local mushroom = put(w, "IceShroom", 4, 3)
	w:trigger_instant(mushroom, Rules.plants.IceShroom)
	H.check("铁门和门后本体分别承受 20 点伤害",
		door.max_hp - door.hp == 40 and door.armor2_hp == 1080 and door.freeze_timer == 4)
	H.check("火焰高坚果的一类防具承受 823 点伤害",
		fire.max_hp - fire.hp == 823 and fire.armor_hp == 1377 and fire.freeze_timer == 0 and not fire.cold)
	H.check("黑曜石高坚果的一类防具承受 2000 点伤害",
		obsidian.max_hp - obsidian.hp == 2000 and obsidian.armor_hp == 2500
		and obsidian.freeze_timer == 0 and not obsidian.cold)
	H.check("读书中的学者只由书本承受 20 点伤害",
		scholar.max_hp - scholar.hp == 20 and scholar.armor2_hp == 1080)
end
do
	local w = night()
	local bungi = zombie_at(w, "BungiZombie", 1, 6)
	local pogo = zombie_at(w, "SuperPogoZombie", 2, 6)
	pogo.big_jump_vy = 6
	local grounded_pogo = zombie_at(w, "SuperPogoZombie", 2, 7)
	local buried = zombie_at(w, "MinerZombie", 3, 6)
	local rising = zombie_at(w, "MinerZombie", 3, 7)
	w:start_miner_phase(rising, "rise")
	local thrown = zombie_at(w, "ImpZombie", 4, 6)
	local landed = zombie_at(w, "ImpZombie", 5, 6)
	thrown.state, landed.state = "thrown", "land"
	local mushroom = put(w, "IceShroom", 4, 3)
	w:trigger_instant(mushroom, Rules.plants.IceShroom)
	H.check("蹦极僵尸受到 15 秒寒冷", bungi.slow_timer == 15 and bungi.freeze_timer == 0 and bungi.hp == bungi.max_hp)
	H.check("大跳中的跳跳僵尸受到 15 秒寒冷",
		pogo.slow_timer == 15 and pogo.freeze_timer == 0 and pogo.hp == pogo.max_hp)
	H.check("持杆瓜跳在地面也受到 15 秒寒冷并承受寒冰菇的 20 点伤害",
		grounded_pogo.slow_timer == 15 and grounded_pogo.freeze_timer == 0
		and grounded_pogo.metal and grounded_pogo.hp == grounded_pogo.max_hp - 20)
	H.check("掘地矿工保持原状态", buried.hp == buried.max_hp and buried.freeze_timer == 0 and not buried.cold)
	H.check("出土矿工承受 20 点伤害", rising.max_hp - rising.hp == 20 and rising.freeze_timer == 0 and not rising.cold)
	H.check("抛出的小鬼受到伤害和 10 秒寒冷",
		thrown.max_hp - thrown.hp == 20 and thrown.freeze_timer == 0 and thrown.slow_timer == 10)
	H.check("落地小鬼承受 20 点伤害并冻结",
		landed.max_hp - landed.hp == 20 and landed.freeze_timer == 4 and landed.slow_timer == 14)
end

-- 6) IceDoom：global + freeze
H.section("IceDoom")
do
	local w = night()
	local z = zombie_at(w, "NormalZombie", 2, 3)
	put(w, "IceDoom", 3, 2)
	H.tick(w, 1.3)
	H.check("IceDoom 造成伤害", z.state == "die")

	local w2 = night()
	local z2 = zombie_at(w2, "Gargantuar", 4, 8)
	put(w2, "IceDoom", 1, 4)
	H.tick(w2, 1.3)
	H.check("IceDoom 冻结存活目标", z2.freeze_timer > 3, tostring(z2.freeze_timer))
end

-- 7) chew：单体吞噬 + 冷却
H.section("chew")
do
	local w = world()
	local z1 = zombie_at(w, "NormalZombie", 1, 3)
	local plant = put(w, "Chomper", 2, 1)
	H.tick(w, 40 / 60)
	H.check("吞噬第一只后按预制体消化 30 秒", z1.state == "die" and plant.chew_cd == 30)
	local z2 = zombie_at(w, "NormalZombie", 1, 3)
	for _ = 1, 1799 do w:update_plants(1 / 60) end
	H.check("消化结束前没有再次起手", plant.chew_cd > 0 and not plant.chomp_target)
	w:update_plants(1 / 60)
	H.check("消化归零后还在咀嚼循环", plant.chew_cd == 0 and plant.chomp_chew_age and not plant.chomp_target)
	for _ = 1, 14 do w:update_plants(1 / 60) end
	H.check("咀嚼未到循环出口前继续等待", plant.chomp_chew_age and not plant.chomp_left)
	w:update_plants(1 / 60)
	H.check("下一次咀嚼出口进入吞咽", not plant.chomp_chew_age and plant.chomp_left and not plant.chomp_target)
	for _ = 1, 156 do w:update_plants(1 / 60) end
	H.check("吞咽最后一帧前无法再次起手", plant.chomp_left and not plant.chomp_target)
	w:update_plants(1 / 60)
	for _ = 1, 40 do w:update_plants(1 / 60) end
	H.check("吞咽结束后可再次吞食", z2.state == "die" and plant.chew_cd == 30)

	local w2 = world()
	local big = zombie_at(w2, "Gargantuar", 1, 3)
	put(w2, "Chomper", 2, 1)
	H.tick(w2, 40 / 60)
	H.check("大体型只掉血不被吞", big.state ~= "die" and big.hp < big.max_hp)
end
do
	local w = world()
	local plant = put(w, "Chomper", 2, 1)
	local dying = zombie_at(w, "NormalZombie", 1, 2)
	dying.x = plant.x + w.board.cw * 0.5
	w:damage_lob_target({ kind = "cabbage", dmg = 181 }, dying)
	H.tick_once(w)
	H.check("只有濒死目标时大嘴花不消耗吞食冷却", dying.headless and dying.state ~= "die"
		and not H.has_event(w, "chew") and (plant.chew_cd or 0) == 0)
	local living = zombie_at(w, "NormalZombie", 1, 3)
	H.tick(w, 40 / 60)
	H.check("大嘴花跨过较近的濒死僵尸吞食有效目标", dying.state ~= "die" and living.state == "die"
		and plant.chew_cd == 30)
end
do
	local w = world()
	local plant = put(w, "Chomper", 2, 1)
	local target = zombie_at(w, "NormalZombie", 1, 3)
	H.tick_once(w)
	w:damage_lob_target({ kind = "cabbage", dmg = 181 }, target)
	local behind = zombie_at(w, "NormalZombie", 1, 3)
	H.tick(w, 39 / 60)
	H.check("已锁定的目标在咬合前变为濒死时取消吞食",
		target.state ~= "die" and behind.state ~= "die" and not H.has_event(w, "chew") and not plant.chew_cd)
	H.tick(w, 61 / 60)
	H.check("咬空后待片段结束再重新起手", behind.state == "die" and plant.chew_cd == 30)
end

do
	local w = world()
	local plant = put(w, "Chomper", 2, 1)
	local target = zombie_at(w, "NormalZombie", 1, 3)
	for _ = 1, 64 do w:update_plants(1 / 60) end
	w.fertilizer_stock = 1
	H.check("施肥将已经开始的 30 秒消化缩短到 0.5 秒",
		target.state == "die" and w:fertilize(plant.col, plant.row) and plant.chew_cd == 0.5)
	for _ = 1, 30 do w:update_plants(1 / 60) end
	H.check("施肥后的消化归零仍等待吞咽", plant.chew_cd == 0 and plant.chomp_chew_age and not plant.chomp_target)
	for _ = 1, 11 do w:update_plants(1 / 60) end
	H.check("施肥后的第一次咀嚼出口开始吞咽", not plant.chomp_chew_age and plant.chomp_left)
end

-- 8) squash：有目标才跳，无目标待机
H.section("squash")
do
	local w = world()
	local squash = put(w, "Squash", 2, 1)
	H.tick(w, 1.0)
	H.check("无目标不消耗", w:plant_at(2, 1) == squash)
	local z = zombie_at(w, "NormalZombie", 1, 3)
	local other_row = zombie_at(w, "NormalZombie", 2, 3)
	H.tick(w, 1 / 60)
	H.check("刚入场的目标在不足一个物理步时不触发窝瓜", not squash.squash_started)
	H.tick(w, 1 / 60)
	H.tick(w, 107 / 60)
	H.check("观察到起跳前原格仍被占用", w:plant_at(2, 1) == squash and z.state ~= "die")
	H.tick(w, 1 / 60)
	H.check("起跳释放原格且伤害尚未结算", w:plant_at(2, 1) == nil and not squash._removed and z.state ~= "die")
	local replacement = w:place_preplant { id = "WallNut", col = 2, row = 1 }
	H.tick(w, 48 / 60)
	H.check("落地攻击事件前一帧不打伤害", z.state ~= "die")
	H.tick(w, 1 / 60)
	H.check("落地攻击事件只打同行且只触发一次", z.state == "die" and other_row.state ~= "die"
		and #H.events(w, "squash") == 1 and #H.events(w, "explode") == 0)
	H.check("伤害结算后继续显示落地动作", not squash._removed)
	H.tick(w, 70 / 60)
	H.check("落地片段结束才移除窝瓜，原格补种保留", squash._removed and w:plant_at(2, 1) == replacement)
end

do
	local w = world()
	put(w, "Squash", 2, 1)
	local reader = zombie_at(w, "BucketPaper", 1, 3)
	H.tick(w, 159 / 60)
	H.check("窝瓜对有 50 点护甲的铁桶读报按 1200 点判断压扁",
		reader.state == "losePaper" and reader.hp == 170 and reader.armor2_hp == 0)
end

do
	local w = world { scene = "Pool", deck = { "LilyPad", "Squash" } }
	local lily = put(w, "LilyPad", 3, 3)
	local squash = put(w, "Squash", 3, 3)
	local snorkel = zombie_at(w, "SnorkleZombie", 3, 4)
	H.tick(w, 2)
	H.check("泳池窝瓜起跳后保留睡莲承托", w:plant_at(3, 3) == lily and not lily.occupant and not squash._removed)
	H.tick(w, 0.7)
	H.check("窝瓜可以砸中水下潜水僵尸", snorkel.state == "die")
end

do
	local w = world { deck = { "SquashNut" }, speed_mult = 0 }
	local nut = put(w, "SquashNut", 3, 1)
	local door = zombie_at(w, "DoorZombie", 1, 3)
	local other_row = zombie_at(w, "NormalZombie", 2, 3)
	local hp, shield = door.hp, door.armor2_hp
	H.tick(w, 31 / 60)
	H.check("窝瓜坚果预备时仍阻挡僵尸", not nut.squash_airborne and door.state == "attack")
	H.tick(w, 1 / 60)
	H.check("窝瓜坚果离地仍占格但停止阻挡", nut.squash_airborne
		and w:plant_at(3, 1) == nut and door.state == "walk")
	H.tick(w, 39 / 60)
	H.check("窝瓜坚果在第 70 帧事件前不扣血", door.hp == hp)
	H.tick(w, 1 / 60)
	H.check("窝瓜坚果砸击恢复碰撞，分别伤害盾牌和本体并抛起幸存者", not nut.squash_airborne
		and door.hp == hp - 320 and door.armor2_hp == shield - 160
		and door.squash_launch_vy == 3.5 and door.squash_launch_height == 0
		and other_row.hp == other_row.max_hp and #H.events(w, "squash") == 1)
	local x = door.x
	H.tick(w, 0.25)
	H.eq("抛起期间僵尸不行走", door.x, x)
	H.near("击飞高度取第十二个完整物理步", door.squash_launch_height, 3.5 * 0.24 - 9.81 * 0.02 ^ 2 * 78)
	H.near("击飞的竖直速度随物理步更新", door.squash_launch_vy, 3.5 - 9.81 * 0.24)
	door.freeze_timer = 2
	H.tick(w, 26 / 60)
	H.check("冻结的僵尸在第三十四个物理步仍离地",
		door.squash_launch_height and door.squash_launch_height > 0.01 and door.x == x)
	H.tick(w, 1 / 60)
	H.check("击飞期间被冻结也能在第三十五个物理步落地", not door.squash_launch_height and door.freeze_timer > 0)
	H.tick(w, 1.5)
	H.check("僵尸回到地面后被同一株窝瓜坚果再次砸击，压扁阈值不计铁门",
		door.state == "die" and door.armor2_hp == shield - 160 and w:plant_at(3, 1) == nut)
end

do
	local w = world { scene = "Day", deck = { "Squash" }, speed_mult = 0 }
	local squash = put(w, "Squash", 3, 2)
	local unit = w.board.cw / 1.35
	local target = zombie_at(w, "NormalZombie", 2, 5)
	-- 普僵碰撞框左沿比轴点向左伸 0.503684，起手框右边界在 +2。
	target.x = squash.x + 2.52 * unit
	H.tick(w, 2 / 60)
	H.check("普僵碰撞框在观察框外时窝瓜继续等待", not squash.squash_started)
	target.x = squash.x + 2.49 * unit
	H.tick_once(w)
	H.check("碰撞框伸入观察范围的普僵可以被锁定", squash.squash_target == target)
end

do
	local w = world { scene = "Day", deck = { "Squash" }, speed_mult = 0 }
	local squash = put(w, "Squash", 3, 2)
	local unit = w.board.cw / 1.35
	local target = zombie_at(w, "NormalZombie", 2, 4)
	H.tick(w, 110 / 60)
	local flight = assert(squash.squash_flight)
	local inside = zombie_at(w, "NormalZombie", 2, 5)
	local outside = zombie_at(w, "NormalZombie", 2, 5)
	inside.x, outside.x = flight.x + 0.95 * unit, flight.x + 1.04 * unit
	target.x = flight.x - 1.5 * unit
	H.tick(w, 49 / 60)
	H.check("窝瓜落地以新接触的碰撞框结算砸击",
		inside.state == "die" and target.hp == 270 and outside.hp == 270)
end

do
	local w = world { scene = "Roof", deck = { "SquashNut" }, speed_mult = 0 }
	local nut = put(w, "SquashNut", 3, 2)
	local unit = w.board.cw / 1.35
	local zombie = zombie_at(w, "NormalZombie", 2, 4)
	zombie.x = nut.x + 1.46 * unit
	H.tick(w, 2 / 60)
	H.check("斜坡上的僵尸虽横向伸入，碰撞框离圆心过远时不会触发窝瓜坚果",
		not nut.squash_started)
	zombie.x, zombie.roof_shadow_y = nut.x + 1.32 * unit, nil
	H.tick_once(w)
	H.check("窝瓜坚果可由轴点在圆外、碰撞框在圆内的僵尸触发", nut.squash_started)
	H.tick(w, 68 / 60)
	local raised = zombie_at(w, "NormalZombie", 2, 3)
	raised.x = nut.x + 0.1 * unit
	raised.squash_launch_height, raised.squash_launch_vy = 0.4, 0.6
	zombie.x, zombie.roof_shadow_y = nut.x + 1.46 * unit, nil
	H.tick(w, 2 / 60)
	H.check("砸击使用当时的屋顶碰撞框，能击中圆内击飞目标并保留本次击飞速度",
		zombie.hp == 270 and raised.hp == 110 and raised.squash_launch_vy == 0.6 - 9.81 * 0.02)
end

-- 9) mine：武装前后
H.section("mine")
do
	local w = world()
	local z = zombie_at(w, "NormalZombie", 2, 2)
	local mine = put(w, "PotatoMine", 2, 2)
	H.tick(w, 0.3)
	H.check("未武装不触发", z.state ~= "die")
	mine.arm_timer = 3 / 60
	local z2 = zombie_at(w, "NormalZombie", 2, 2)
	H.tick(w, 2 / 60)
	H.check("准备时间结束前仍在地下", not mine.armed and not mine.mine_rise_left)
	H.tick_once(w)
	H.check("准备时间结束时才开始出土", not mine.armed and mine.mine_rise_left == 50 / 60)
	H.tick(w, 49 / 60)
	H.check("出土第 49 帧仍不可引爆", not mine.armed and not mine._removed and z2.state ~= "die")
	H.tick_once(w)
	H.check("出土第 50 帧进入就绪状态", mine.armed and not mine.mine_rise_left)
	H.tick_once(w)
	H.check("就绪后接触僵尸触发", z2.state == "die")
	H.check("触发后移除", w:plant_at(2, 2) == nil)
end
do
	local level = H.level { deck = { "PotatoMine", "PeaShooter", "PeaMine" }, seed = 13 }
	level.adventure = true
	local w = require("src.battle.world").new(level)
	local replay = require("src.battle.world").new(level)
	local random_before = w.rng()
	local mine = put(w, "PotatoMine", 2, 2)
	local second = w:place_preplant { id = "PotatoMine", col = 3, row = 2 }
	local copy = put(replay, "PotatoMine", 2, 2)
	H.check("土豆雷逐株抽取 14 至 16 秒且同种子可复现",
		mine.arm_timer and second.arm_timer and mine.arm_timer >= 14 and mine.arm_timer <= 16
		and second.arm_timer >= 14 and second.arm_timer <= 16
		and mine.arm_timer ~= second.arm_timer and mine.arm_timer == copy.arm_timer and w.rng() == random_before)
	mine.arm_timer = 8
	H.check("豌豆卡能融合到土豆雷上", w:plant(2, 2, "PeaShooter"))
	local pea = w:plant_at(2, 2)
	H.check("豌豆土豆雷继承底座剩余准备时间", pea.kind == "PeaMine" and pea.arm_timer == 8)
	pea.arm_timer = 4 / 60
	H.tick_once(w)
	H.check("豌豆土豆雷每帧推进两次准备计时",
		not pea.mine_rise_left and math.abs(pea.arm_timer - 2 / 60) < 1e-9)
	H.tick_once(w)
	H.check("豌豆土豆雷共用 50 帧出土时序", pea.mine_rise_left == 50 / 60 and not pea.armed)
	w:place_preplant { id = "PeaShooter", col = 4, row = 2 }
	w.cooldowns.PotatoMine = 0
	H.check("土豆雷卡可反向融合，豌豆底座从 15 秒准备计时开始",
		w:plant(4, 2, "PotatoMine") and w:plant_at(4, 2).arm_timer == 15)
	second.armed, second.arm_timer = true, 0
	w.cooldowns.PeaShooter = 0
	H.check("已经出土的土豆雷融合时从半秒准备计时重新开始",
		w:plant(3, 2, "PeaShooter") and w:plant_at(3, 2).arm_timer == 0.5)
end
do
	local w = world()
	local mine = put(w, "PotatoMine", 4, 2)
	mine.armed = true
	local function target(kind, row, offset)
		local z = zombie_at(w, kind, row, 4)
		z.x = z.x + offset * w.board.cw
		return z
	end
	local balloon = target("BalloonZombie", 2, 0)
	local pole = target("PolevaulterZombie", 2, 0)
	local jumping = target("ImpZombie", 2, 0)
	jumping.state = "thrown"
	local ally = target("NormalZombie", 2, 0)
	ally.charmed = true
	local other = target("NormalZombie", 3, 0)
	other.y = mine.y
	w:update_plants(1 / 60)
	H.check("飞行、撑杆助跑、空中小鬼、魅惑和邻行僵尸均不引爆地雷", not mine._removed)
	local edge = target("NormalZombie", 2, 0.69)
	local splash = target("Gargantuar", 2, 0.95)
	local outside = target("NormalZombie", 2, 1.2)
	local hp = splash.hp
	w:update_plants(1 / 60)
	H.check("僵尸碰撞框进入触雷范围便引爆", mine._removed and edge.state == "die")
	H.check("触雷与伤害分开判定，外侧巨人受到 1800 点爆炸伤害", splash.hp == hp - 1800
		and outside.hp == outside.max_hp)
	H.check("爆炸只伤同一行且排除飞行和被魅惑的目标", other.hp == other.max_hp
		and balloon.hp == balloon.max_hp and jumping.hp == jumping.max_hp and ally.hp == ally.max_hp
		and pole.state == "die")
	H.check("一次引爆只提交一次爆炸效果", #H.events(w, "mine") == 1 and #H.events(w, "explode") == 0)
end
for _, kind in ipairs({ "PotatoMine", "PeaMine" }) do
	local w = world()
	local mine = w:place_preplant { id = kind, col = 4, row = 2 }
	mine.armed, mine.timer = true, 100
	local dying = zombie_at(w, "NormalZombie", 2, 4)
	w:damage_lob_target({ kind = "cabbage", dmg = 181 }, dying)
	H.tick_once(w)
	H.check(kind .. " 就绪后仅有濒死僵尸接触时不引爆", dying.headless and dying.state ~= "die"
		and not mine._removed and not H.has_event(w, "mine"))
	local living = zombie_at(w, "NormalZombie", 2, 4)
	H.tick_once(w)
	H.check(kind .. " 由正常僵尸引爆后仍伤害范围内的濒死僵尸", living.state == "die" and dying.state == "die"
		and mine._removed and #H.events(w, "mine") == 1)
end
do
	local w = world()
	local mine = put(w, "PotatoMine", 4, 2)
	local jumper = zombie_at(w, "SuperPogoZombie", 2, 4)
	mine.armed, jumper.metal = true, true
	w:update_plants(1 / 60)
	H.check("跳跳杆常规弹跳不会触雷", not mine._removed)
	jumper.big_jump_height, jumper.big_jump_vy = 2, -1
	w:update_plants(1 / 60)
	H.check("大跳碰撞框仍在触雷框上方时不引爆", not mine._removed)
	jumper.big_jump_height = 0.1
	w:update_plants(1 / 60)
	H.check("大跳落到触雷框内会引爆", mine._removed and #H.events(w, "mine") == 1)
end
do
	local w = world { hp_mult = 10 }
	local mine = put(w, "PotatoMine", 4, 2)
	local door = zombie_at(w, "DoorZombie", 2, 4)
	local body = door.hp - door.armor_hp
	local shield = door.armor2_hp
	mine.armed = true
	w:update_plants(1 / 60)
	H.check("爆炸给二类防具和本体各结算一份完整伤害", mine._removed and door.armor2_hp == shield - 1800
		and door.hp - door.armor_hp == body - 1800)
end
do
	local w = world()
	local pea = w:place_preplant { id = "PeaMine", col = 4, row = 2 }
	local z = zombie_at(w, "Gargantuar", 2, 4)
	pea.armed, pea.timer, z.x = true, 100, pea.x
	local hp = z.hp
	w:update_plants(1 / 60)
	H.check("豌豆土豆雷被碰触时引爆并散射 36 发", pea._removed and z.hp == hp - 1800
		and #w.projectiles == 36 and #H.events(w, "mine") == 1)
	local another = w:place_preplant { id = "PeaMine", col = 4, row = 3 }
	local eater = zombie_at(w, "NormalZombie", 3, 4)
	another.armed = true
	w:remove_plant(another, "zombie_damage")
	H.check("豌豆土豆雷因普通伤害退场时散射", #w.projectiles == 72)
	H.check("豌豆土豆雷因普通伤害退场不产生第二次爆炸", eater.hp == eater.max_hp
		and #H.events(w, "mine") == 1)
end
do
	local w = world()
	local ready = put(w, "PotatoMine", 4, 2)
	ready.armed = true
	local buried = w:place_preplant { id = "PotatoMine", col = 4, row = 3 }
	local first = zombie_at(w, "DriverZombie", 2, 4)
	local second = zombie_at(w, "DriverZombie", 3, 4)
	w:crush_plants_in_contact(first, { ready, n = 1 })
	w:crush_plants_in_contact(second, { buried, n = 1 })
	H.check("被碾压的已就绪雷引爆，未就绪雷直接消失", ready._removed and buried._removed
		and first.state == "die" and second.hp == second.max_hp and #H.events(w, "mine") == 1)
end

-- 10) pull：只对水路目标生效
H.section("pull")
do
	local w = world({ scene = "Pool" })
	local z = zombie_at(w, "NormalZombie", 3, 4)
	put(w, "Tanglekelp", 3, 3)
	H.tick(w, 0.2)
	H.check("水路目标被拉下水", z.state == "die")

	local w2 = world({ scene = "Day" })
	w2:place_preplant({ id = "Tanglekelp", col = 1, row = 1 })
	local land = zombie_at(w2, "NormalZombie", 1, 2)
	H.tick(w2, 0.5)
	H.check("陆行目标不触发", land.state ~= "die")
end

-- 11) charm：魅惑菇被吃后翻转啃食者
H.section("charm")
do
	local w = night()
	local z = zombie_at(w, "NormalZombie", 1, 2)
	put(w, "HypnoShroom", 2, 1)
	z.bite_speed = 1
	H.tick(w, 19 / 60)
	H.check("首口前魅惑菇在场，接触者保持敌对", w:plant_at(2, 1) and not z.charmed)
	w:tick(1 / 60)
	H.check("魅惑菇被一口吃掉", w:plant_at(2, 1) == nil)
	H.check("啃食者被魅惑", z.charmed == true)
	H.check("魅惑僵尸不再算敌人", w:alive_zombies() == 0)
end
do
	local w = world()
	local z = zombie_at(w, "NormalZombie", 1, 2)
	put(w, "HypnoShroom", 2, 1)
	H.tick(w, 4.0)
	H.check("吃掉睡着的魅惑菇时保持敌对", w:plant_at(2, 1) == nil and not z.charmed)
end
do
	local w = night()
	local shooter = zombie_at(w, "PeaShooterZombie", 1, 9)
	local mushroom = put(w, "HypnoShroom", 2, 1)
	mushroom.hp = 1
	-- 首发倒计时与出弹前摇都计入子弹抵达所需的时间。
	H.tick(w, 6.0)
	H.check("射死清醒的魅惑菇时保持敌对", w:plant_at(2, 1) == nil and not shooter.charmed)
end
do
	local w = night()
	local ally = zombie_at(w, "NormalZombie", 2, 4)
	put(w, "HypnoShroom", 4, 2)
	local opponent = zombie_at(w, "ConeZombie", 2, 4)
	opponent.x = ally.x + 42
	local ally_start, opponent_start = ally.hp, opponent.hp
	H.tick(w, 0.7)
	H.check("魅惑后双方接战并各自掉血", ally.charmed and ally.hp < ally_start
		and opponent.hp < opponent_start and ally.state == "attack" and opponent.state == "attack")
	opponent.x = ally.x + w.board.cw * 2
	H.tick(w, 0.25)
	H.check("距离拉开后恢复相向行走", ally.state == "walk" and opponent.state == "walk")
	ally.hp = 1
	opponent.x = ally.x + 12
	opponent.bite_speed = 1
	H.tick(w, 19 / 60)
	H.check("重新接触后首口前魅惑友军仍在场", ally.state ~= "die")
	w:tick(1 / 60)
	H.check("魅惑友军阵亡不计入击杀数", ally.state == "die" and w.stats.killed == 0)
end

-- 12) sun：爆炸产阳光
H.section("sun")
do
	local w = world()
	-- 留一只远处僵尸，避免空场第一帧就判胜导致世界不再推进
	local z = zombie_at(w, "NormalZombie", 5, 9)
	z.x = w.board.right + 20
	put(w, "SunBomb", 2, 2)
	H.tick(w, 1.3)
	H.check("爆炸产生阳光", #w.suns == 1, tostring(#w.suns))
end

-- 12b) 产出型阳光的弹道：客户端 CoinSun.Start 给 (Random.Range(-1.5,1.5), 4.0) 的初速，
-- PositionUpdate 里 velocity.y -= 12*dt，落到出生点下方 0.5 格才定住。
-- 旧实现把 y 和 ty 都填同一个值，阳光一生成就静止，看不到“弹出→落回”。
H.section("产出阳光弹道")
do
	local w = world()
	local z = zombie_at(w, "NormalZombie", 5, 9)
	z.x = w.board.right + 400
	local ch, cw = w.board.ch, w.board.cw
	put(w, "SunFlower", 3, 2)
	local n = 0
	while #w.suns == 0 and n < 60 * 10 do
		w:tick(1 / 60)
		n = n + 1
	end
	H.eq("向日葵产出阳光", #w.suns, 1, tostring(#w.suns))
	local s = w.suns[1]
	H.check("阳光带向上初速（不是原地静止）", (s.vy or 0) < 0, tostring(s.vy))
	H.near("落点落在格子地面线", s.ty, w.board:row_bottom(2), 1e-6)
	-- 生成那一帧末已经按初速动了一步，所以只要求还在格心附近
	H.check("出生点在格心", math.abs(s.y - (w.board:row_bottom(2) - ch * 0.5)) <= ch * 0.1,
		tostring(s.y))
	local y0, x0 = s.y, s.x
	local min_y = y0
	for _ = 1, 90 do
		w:tick(1 / 60)
		min_y = math.min(min_y, s.y)
	end
	H.check("先向上弹起过半格", min_y < y0 - ch * 0.5, ("%s/%s"):format(min_y, y0))
	H.eq("落定后清掉速度", s.vy, nil)
	H.near("最终停在落点", s.y, s.ty, 1e-6)
	-- 飞行 0.774s（0.5 格下落），横向初速上限 1.5 格/秒 → 漂移上限约 1.16 格宽
	H.check("横向漂移不超过 1.2 格宽", math.abs(s.x - x0) <= cw * 1.2,
		("%s/%s"):format(s.x - x0, cw * 1.2))
end

H.section("阳光海蘑菇")
do
	local level = H.level {
		scene = "NightPool", sun = 150, deck = { "SeaShroom", "SunFlower" },
		pre = { { id = "LilyPad", col = 3, row = 4 }, { id = "SunFlower", col = 3, row = 4 } },
	}
	level.adventure = true
	local w = require("src.battle.world").new(level)
	-- 留下反向叠种的底座，移出会干扰阳光计时的向日葵。
	local reversed = w:plant_at(3, 4)
	H.check("海蘑菇无法反向叠种到向日葵上", not w:can_plant(3, 4, "SeaShroom", true))
	w:remove_plant(reversed)
	w.sun_rng = function(n)
		if n == 3001 then return 1 end
		assert(n == 1001)
		return 501
	end
	local base = put(w, "SeaShroom", 2, 3)
	local grown = put(w, "SunFlower", 2, 3)
	H.check("海蘑菇原地融合为阳光海蘑菇，按向日葵卡收费",
		grown.kind == "SunSeaShroom" and not grown.on and base._removed and w.sun == 100
		and w.cooldowns.SunFlower == 7.5)
	H.check("融合抛出两枚 25 阳光，飞回前不能拾取或计入余额",
		#w.suns == 2 and w.suns[1].value == 25 and w.suns[2].value == 25 and w.sun == 100
		and not w:collect_id(w.suns[1].id))
	for _ = 1, 150 do w:update_suns(1 / 60) end
	H.check("两枚返还阳光自动飞回后共入账 50", #w.suns == 0 and w.sun == 150)
	H.tick(w, 4 + 1 / 60)
	H.check("首轮倒计时结束后仍有半秒出光延时", #w.suns == 0
		and grown.sun_release_left == 0.5 and grown.sun_sea_stage == 1)
	H.tick(w, 0.5)
	H.eq("初生阳光海蘑菇产出 15 阳光", w.suns[#w.suns] and w.suns[#w.suns].value, 15)
	H.tick(w, 929 / 60)
	H.check("种下满 20 秒第一次长大", grown.sun_sea_stage == 2 and grown.anim == "grow1")
	H.tick(w, 873 / 60)
	H.eq("中期产出 25 阳光", w.suns[#w.suns] and w.suns[#w.suns].value, 25)
	H.tick(w, 1527 / 60)
	H.check("种下满 60 秒第二次长大", grown.sun_sea_stage == 3 and grown.anim == "grow2")
	H.tick(w, 275 / 60)
	H.eq("成熟后产出 50 阳光", w.suns[#w.suns] and w.suns[#w.suns].value, 50)
end

do
	local level = H.level { scene = "NightPool", pre = { { id = "SunSeaShroom", col = 2, row = 3 } } }
	level.fertilizer_interval, level.fertilizer_start = 70, 3
	local w = require("src.battle.world").new(level)
	local grown = w:plant_at(2, 3)
	H.check("首次更新前也可用肥料加快成长", w:fertilize(2, 3))
	H.tick(w, 0.5)
	H.check("肥料只完成一个成长阶段，生产仍按原时钟",
		grown.sun_sea_stage == 2 and #w.suns == 0 and w.fertilizer_stock == 2)
	H.check("第二袋肥料可继续加快成熟", w:fertilize(2, 3))
	H.tick(w, 0.5)
	H.check("满韧性的成熟株拒绝重复催长",
		grown.sun_sea_stage == 3 and not w:fertilize(2, 3) and w.fertilizer_stock == 1)
end

H.section("冒险阳光坚果破损与死亡")
do
	local level = H.level { scene = "Night", pre = {
		{ id = "SunNut", col = 2, row = 2 },
		{ id = "SunNut", col = 2, row = 3 },
		{ id = "SunNut", col = 2, row = 4 },
	} }
	level.adventure = true
	local w = require("src.battle.world").new(level)
	local function shoot(row, damage)
		local p = assert(w:plant_at(2, row))
		w.projectiles[1] = { kind = "pea", zombie_bullet = true, row = row, x = p.x + 8, y = p.y - 40,
			dir = -1, dmg = damage }
		w:update_projectiles(1 / 60)
		return p
	end
	shoot(2, 1334)
	H.eq("三分之二取整边界不触发中度破损", #w.suns, 0)
	shoot(2, 1)
	H.check("阳光坚果刚进中档时只释放一枚阳光", #w.suns == 1 and w.suns[1].value == 25)
	shoot(2, 1332)
	H.eq("三分之一取整边界不触发重度破损", #w.suns, 1)
	shoot(2, 1)
	H.eq("低于三分之一后释放第二枚", #w.suns, 2)
	shoot(2, 2000)
	H.check("两档已触发的阳光坚果死亡时独立抛出两枚 25",
		not w:plant_at(2, 2) and #w.suns == 4 and w.suns[3].value == 25 and w.suns[4].value == 25)
	local skipped = shoot(3, 3000)
	H.check("一次重击跨过中档时仅触发重度破损", skipped.hp == 1000 and #w.suns == 5)
	w:remove_plant(skipped, "shovel")
	H.eq("铲除不执行通常死亡掉落", #w.suns, 5)
	shoot(4, 4000)
	H.check("致死打击先触发尚未出现的重度破损，再掉落死亡两枚阳光",
		not w:plant_at(2, 4) and #w.suns == 8)
end

-- 13) 自动拾取：World.tick 内结算
H.section("auto sun")
do
	local w = H.world({ scene = "Day", auto_sun = true })
	local before = w.sun
	w:spawn_sun(300, 500, 500, 25)
	H.tick(w, 0.1)
	H.check("阳光被自动收走", #w.suns == 0, tostring(#w.suns))
	H.check("阳光进入余额", w.sun == before + 25, tostring(w.sun))
end

-- 14) 原版卡片冷却校准（fast 7.5s / slow 30s / very slow 50s）
-- 基础植物逐株对表，避免融合体数据把档位写错后没人发现。
H.section("classic recharge")
do
	local fast = {
		"PeaShooter", "SunFlower", "SnowPea", "Chomper", "DoubleShooter",
		"SmallPuff", "FumeShroom", "Gravebuster", "ScaredyShroom", "LilyPad",
		"ThreePeater", "Caltrop", "Cactus", "Blover", "SplitPea", "StarFruit",
		"Magnetshroom", "Cabbagepult", "Pot", "Cornpult", "CoffeeBean",
		"Garlic", "Umbrellaleaf", "Melonpult",
	}
	local slow = {
		"WallNut", "PotatoMine", "HypnoShroom", "Squash", "Tanglekelp",
		"TallNut", "SeaShroom", "Pumpkin", "Marigold",
	}
	local very_slow = {
		"CherryBomb", "IceShroom", "DoomShroom", "Jalapeno", "GatlingPea",
		"TwinFlower", "CattailPlant", "WinterMelon",
		"GoldMagnet", "SpikeRock", "CobCannon", "Imitater",
	}
	local function assert_group(cd, ids)
		for _, id in ipairs(ids) do
			H.eq(id .. " = " .. cd .. "s", Rules.plants[id] and Rules.plants[id].cd, cd)
		end
	end
	assert_group(7.5, fast)
	assert_group(30, slow)
	assert_group(50, very_slow)
	H.eq("忧郁菇采用融合版 4.1 配表的 30 秒冷却", Rules.plants.GloomShroom.cd, 30)
	H.eq("路灯花采用融合版 4.1 配表的 15 秒冷却", Rules.plants.Plantern.cd, 15)
end

-- 15) 帧同步：新机制下回放哈希一致
H.section("determinism")
do
	local level = H.level({
		scene = "Day",
		deck = { "CherryBomb", "Chomper", "Squash" },
		waves = { { at = 0, list = { "NormalZombie", "NormalZombie" }, rows = { 1, 2 } } },
	})
	local a = H.world({ scene = "Day", deck = level.deck, waves = level.waves })
	local b = H.world({ scene = "Day", deck = level.deck, waves = level.waves })
	for _ = 1, 300 do
		a:tick(1 / 60)
		b:tick(1 / 60)
	end
	H.eq("双世界哈希一致", a:hash(), b:hash())
	local replayed = H.replay(level, {}, 300)
	H.check("回放世界可生成", replayed ~= nil)
end

H.finish()
