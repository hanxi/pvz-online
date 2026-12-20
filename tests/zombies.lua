-- 僵尸地形门禁：wiki environment 的水路僵尸只能在水行出生/投放；
-- 地面僵尸可以涉水（原版涉水/泳圈形态），空中僵尸不受地形限制。
-- 纯 Lua，不依赖 soluna。
package.path = "./?.lua;" .. package.path

local failures = 0

local function check(name, ok, detail)
	if ok then
		print(("  ok    %s"):format(name))
	else
		failures = failures + 1
		print(("  FAIL  %s  %s"):format(name, detail or ""))
	end
end

local Board = require "src.core.board"
local Rules = require "src.battle.rules"
local World = require "src.battle.world"

do
	local pool = Board.of("Pool")
	local ready = Rules.zombies.SnorkleZombie and Rules.zombies.NormalZombie
		and pool.waterRows and #pool.waterRows == 2
	check("gen.data 与 Pool 场景可用", ready == true, "先运行 make data")
	if not ready then
		print("\nFAILED: 1")
		os.exit(1)
	end
end

local function world_for(opts)
	return World.new({
		id = "zombie-terrain-test",
		board = opts.board or Board.of("Pool"),
		sun = opts.sun or 100000,
		deck = {},
		waves = opts.waves or {},
		mode = opts.mode or "level",
		izZombies = opts.izZombies,
		izPlants = opts.izPlants,
		dropSunPerPlant = opts.dropSunPerPlant,
		redlineColumn = opts.redlineColumn,
		hp_mult = opts.hp_mult,
		speed_mult = opts.speed_mult,
		difficulty = opts.difficulty,
		seed = opts.seed,
	})
end

for _, case in ipairs({
	{ "NormalZombie", 1, 20, 66 }, { "ConeZombie", 1, 20, 66 }, { "BucketZombie", 1, 20, 66 },
	{ "FlagZombie", 1, 20, 66 }, { "NormalZombie", 3, 20, 58 }, { "ConeZombie", 3, 20, 58 },
	{ "BucketZombie", 3, 20, 58 }, { "IceZombie", 1, 20, 66 }, { "SnowBucketZombie", 1, 20, 66 },
	{ "DrownZombie", 3, 59, 120 }, { "SnowDrownZombie", 3, 59, 120 },
	{ "PeaShooterZombie", 1, 20, 66 }, { "IronPeaZombie", 1, 20, 66 },
	{ "PolevaulterZombie", 1, 59, 120 }, { "DancerPolZombie", 1, 59, 120 }, { "DancePolZombie2", 1, 59, 120 },
	{ "DoorZombie", 1, 20, 66 }, { "BucketNutZombie", 1, 20, 66 }, { "CherryNutZombie", 1, 20, 66 },
	{ "DollGold", 1, 20, 66 }, { "DollSilver", 1, 20, 66 }, { "DollDiamond", 1, 20, 66 },
	{ "PaperZombie", 1, 33, 93 }, { "CherryPaperZombie", 1, 33, 93 }, { "BucketPaper", 1, 33, 93 },
	{ "FootballZombie", 1, 31, 75 }, { "TallNutFootballZombie", 1, 31, 75 },
	{ "FlagFootball", 1, 31, 75 }, { "BlackFootball", 1, 31, 75, 100 },
	{ "JackboxZombie", 1, 28, 72 }, { "SuperJackboxZombie", 1, 28, 72 },
	{ "PogoZombie", 1, 25, 66 }, { "SuperPogoZombie", 1, 25, 66 },
	{ "LadderZombie", 1, 33, 83 }, { "SuperLadderZombie", 1, 33, 83 },
	{ "BalloonZombie", 1, 29, 69 }, { "IronBalloonZombie", 1, 29, 69 },
}) do
	local kind, row, first, second, damage = table.unpack(case)
	damage = damage or 50
	local w = world_for({})
	w.zombie_bite_rng = function() return 1 end
	if row == 3 then w:place_preplant { id = "LilyPad", col = 4, row = row } end
	local nut = w:place_preplant { id = "TallNut", col = 4, row = row }
	local z = w:spawn_zombie(kind, row)
	z.x, z.trident_delay, z.shoot_timer = nut.x + 16, nil, 900
	z.vaulted = true
	if kind == "PogoZombie" or kind == "SuperPogoZombie" then z.metal = false end
	if kind == "LadderZombie" or kind == "SuperLadderZombie" then z.armor2_hp = 0 end
	if z.jackbox_timer then z.jackbox_timer = 900 end
	z.flying = false
	for _ = 1, first - 1 do w:update_zombies(1 / 60) end
	check(z.kind .. " 首口前保持满韧性", z.state == "attack" and nut.hp == nut.max_hp)
	w:update_zombies(1 / 60)
	check(("%s 第 %d 帧扣 %d 韧性"):format(kind, first, damage), nut.hp == nut.max_hp - damage)
	for _ = first + 1, second - 1 do w:update_zombies(1 / 60) end
	check(z.kind .. " 第二口前维持第一口后的韧性", nut.hp == nut.max_hp - damage)
	w:update_zombies(1 / 60)
	check(("%s 第 %d 帧再扣 %d 韧性"):format(kind, second, damage), nut.hp == nut.max_hp - 2 * damage)
end

for _, case in ipairs({
	{ "PolevaulterZombie", 0.079305571 }, { "DancePolZombie2", 0.079305571 },
	{ "DancerPolZombie", 0.088416669 }, { "DrownZombie", 0.079305571 }, { "SnowDrownZombie", 0.079305571 },
}) do
	local kind, unarmed_speed = table.unpack(case)
	local w = world_for({ difficulty = 4, speed_mult = 0.8 })
	w.zombie_bite_rng = function() return 251 end
	local z = w:spawn_zombie(kind, 1)
	local x = z.x
	w:update_zombies(1)
	check(kind .. " 持武器时使用关卡倍率和难度加值推进奔跑片段",
		math.abs((x - z.x) / w.board.cw - 0.303703602 * 1.1) < 1e-8)
	x = z.x
	if kind == "DrownZombie" or kind == "SnowDrownZombie" then
		z.trident_spent, z.trident_delay = true, nil
	else
		z.vaulted = true
	end
	w:update_zombies(1)
	check(kind .. " 失去武器后切换至自己的慢走片段",
		math.abs((x - z.x) / w.board.cw - unarmed_speed * 1.1) < 1e-8)
end

for _, kind in ipairs({ "PogoZombie", "SuperPogoZombie" }) do
	local w = world_for({ difficulty = 5, speed_mult = 0.8 })
	w.zombie_bite_rng = function() return 301 end
	local z = w:spawn_zombie(kind, 1)
	z.pogo_speed, z.slow_timer, z.kelp_until = 1.25, 2, 1
	local x = z.x
	w:update_zombies(1 / 60)
	local speed = (1.3 * 0.8 + 0.2) * 0.5 * 0.5
	check(kind .. " 持杆横移受初始速度、难度加值、寒冷和水草影响",
		math.abs((x - z.x) / w.board.cw - 0.8 / 1.35 * speed / 60) < 1e-8)
	check(kind .. " 小跳片段仍按独立的 1.25 倍速推进",
		math.abs(z.pogo_clip_time - 1.25 / 60) < 1e-8)
	z.metal = false
	x = z.x
	w:update_zombies(1 / 60)
	check(kind .. " 断杆后用行走片段的平均格速继续乘当前速度",
		math.abs((x - z.x) / w.board.cw - 0.209222222 * speed / 60) < 1e-8)
end

do
	local w = world_for({ speed_mult = 0.5, seed = 42 })
	w.zombie_bite_rng = function(n) return n end
	local nut = w:place_preplant { id = "WallNut", col = 4, row = 1 }
	local z = w:spawn_zombie("NormalZombie", 1)
	z.x = nut.x + 16
	for _ = 1, 28 do w:update_zombies(1 / 60) end
	check("个体最高速率 1.4 乘关卡倍率 0.5，前 28 帧无伤", nut.hp == nut.max_hp)
	w:update_zombies(1 / 60)
	check("个体速率与关卡倍率乘积 0.7 时第 29 帧啃咬", nut.hp == nut.max_hp - 50)
end

for _, test in ipairs({
	{ name = "普僵初始速率 1.2", kind = "NormalZombie", sample = 201, expected = 0.125557485 * 1.2,
		cycle = 115 / (60 * 0.4 * 1.2) },
	{ name = "普僵初始速率 1.201", kind = "NormalZombie", sample = 202, fast = true, expected = 0.152657006 * 1.201,
		cycle = 115 / (60 * 0.5 * 1.201) },
	{ name = "关卡倍率参与铁门步态选择", kind = "DoorZombie", sample = 101, multiplier = 1.1,
		fast = true, expected = 0.152657006 * 1.21, cycle = 115 / (60 * 0.5 * 1.21) },
	{ name = "难度 4 加速发生在路障选定步态之后", kind = "ConeZombie", sample = 151, difficulty = 4,
		expected = 0.125557485 * 1.25, cycle = 115 / (60 * 0.4 * 1.25) },
	{ name = "难度 5 按已乘关卡倍率的速度再加 0.2", kind = "BucketZombie", sample = 301,
		multiplier = 0.8, difficulty = 5, expected = 0.121507247 * 1.24, cycle = 115 / (60 * 0.4 * 1.24) },
	{ name = "IZ 难度 5 仍按固定初始速率 1.3 进入快步态", kind = "NormalZombie", sample = 1,
		mode = "iz", difficulty = 5, fast = true, expected = 0.152657006 * 1.3, cycle = 115 / (60 * 0.5 * 1.3) },
	{ name = "泳圈走游泳步态", kind = "NormalZombie", sample = 301, row = 3, expected = 0.167119336 * 1.3,
		cycle = 216 / (60 * 1.3) },
	{ name = "旗帜使用独立快步", kind = "FlagZombie", sample = 1, expected = 0.305314013 },
	{ name = "气球飞行采用独立位移并乘个体速率", kind = "BalloonZombie", sample = 301,
		expected = 0.315555586 * 1.3 },
	{ name = "铁桶坚果气球在 IZ 使用固定个体速率", kind = "IronBalloonZombie", sample = 1,
		mode = "iz", difficulty = 5, expected = 0.315555586 * 1.3 },
	{ name = "玩偶匣行走采用独立位移和难度加值", kind = "JackboxZombie", sample = 301,
		multiplier = 0.8, difficulty = 5, expected = 0.296296274 * 1.24 },
}) do
	local w = world_for({ mode = test.mode, difficulty = test.difficulty, speed_mult = test.multiplier })
	w.zombie_bite_rng = function() return test.sample end
	local z = w:spawn_zombie(test.kind, test.row or 1)
	local before = z.x
	local seconds = test.cycle or 1
	w:update_zombies(seconds)
	if test.cycle then w:step_zombie_physics(0.02) end
	local speed = (before - z.x) / w.board.cw / seconds
	check(test.name, z.fast_walk == test.fast and math.abs(speed - test.expected) < 1e-8,
		("实际均速 %.6f 格/秒，预期 %.6f 格/秒"):format(speed, test.expected))
end

do
	local w = world_for({ board = Board.of("Day") })
	w.zombie_bite_rng = function() return 1 end
	local walker = w:spawn_zombie("NormalZombie", 2)
	local x = walker.x
	w:tick(1 / 60)
	check("首个走路帧先累计位移，不提前移动僵尸身体框", walker.x == x and walker.stride_dx < 0)
	local pending, hash = walker.stride_dx, w:hash()
	walker.stride_dx = pending * 2
	check("待执行的根位移纳入帧同步哈希", w:hash() ~= hash)
	walker.stride_dx = pending
	w:tick(1 / 60)
	check("下一个物理步用累计的位移更新身体框", math.abs(walker.x - x - pending) < 1e-8)

	w = world_for({ board = Board.of("Day") })
	w.zombie_bite_rng = function() return 1 end
	walker = w:spawn_zombie("NormalZombie", 2)
	x = walker.x
	w:update_zombies(50 / (60 * 0.4))
	w:step_zombie_physics(0.02)
	check("慢走片段第 50 帧前进约 0.349267 Unity 单位",
		math.abs((x - walker.x) * 1.35 / w.board.cw - 0.349266651) < 1e-6)
	x = walker.x
	w:update_zombies(10 / (60 * 0.4))
	w:step_zombie_physics(0.02)
	check("慢走片段第 50 至 60 帧横坐标停住", math.abs(walker.x - x) < 1e-8)

	w = world_for({ board = Board.of("Day") })
	w.zombie_bite_rng = function() return 301 end
	walker = w:spawn_zombie("NormalZombie", 2)
	w:update_zombies(40 / (60 * 0.5 * 1.3))
	w:step_zombie_physics(0.02)
	x = walker.x
	w:update_zombies(9 / (60 * 0.5 * 1.3))
	w:step_zombie_physics(0.02)
	check("快步态第 40 至 49 帧向后回移 0.016 Unity 单位",
		math.abs((walker.x - x) * 1.35 / w.board.cw - 0.016000) < 1e-6)
end

do
	local w = world_for({ board = Board.of("Day") })
	w.zombie_bite_rng = function() return 1 end
	local door = w:spawn_zombie("DoorZombie", 2)
	w:update_zombies(0.5)
	w:step_zombie_physics(0.02)
	w.projectiles[1] = { kind = "pea", row = 2, x = door.x - 14, y = door.y - 45, dmg = door.armor2_hp }
	w:update_projectiles(1 / 60)
	check("打碎铁门进入卸门步态", door.armor2_hp == 0 and door.hp == door.body_max_hp)
	w:update_zombies(1 / 60)
	check("慢走途中丢门后，从第 6 帧继续取位移", math.abs(door.stride_frame - 6.4) < 1e-8)

	local nut = assert(w:place_preplant { id = "WallNut", col = 4, row = 2 })
	door.x = nut.x + 16
	w:step_zombie_physics(0.02)
	for _ = 1, 15 do w:update_zombies(1 / 60) end
	check("啃咬切换后，行走位移权重在 0.25 秒内降到零",
		door.state == "attack" and math.abs(door.stride_weight) < 1e-8)
	w:remove_plant(nut, "shovel")
	w:update_zombies(1 / 60)
	check("失去目标后从慢走首帧重新推进，并由静止逐步恢复速度",
		door.state == "walk" and math.abs(door.stride_frame - 0.4) < 1e-8
		and math.abs(door.stride_weight - 1 / 15) < 1e-8)
end

for _, case in ipairs({
	{ name = "慢走", sample = 201, phase = 6, advance = 0.48 },
	{ name = "快走", sample = 301, phase = 7.5, advance = 0.65 },
}) do
	local w = world_for({ board = Board.of("Day") })
	w.zombie_bite_rng = function() return case.sample end
	local nut = assert(w:place_preplant { id = "WallNut", col = 4, row = 2 })
	local z = w:spawn_zombie("DoorZombie", 2)
	z.x = nut.x + 16
	for _ = 1, 15 do w:update_zombies(1 / 60) end
	check(case.name .. "啃咬中先停住行走位移",
		z.state == "attack" and math.abs(z.stride_weight) < 1e-8)
	w.projectiles[1] = { kind = "pea", row = 2, x = z.x - 14, y = z.y - 45, dmg = z.armor2_hp }
	w:update_projectiles(1 / 60)
	w:update_zombies(1 / 60)
	check(case.name .. "啃咬途中铁门被打掉", z.armor2_hp == 0 and z.state == "attack")
	w:remove_plant(nut, "shovel")
	w:update_zombies(1 / 60)
	check(case.name .. "丢门后退出啃咬，从卸门步态相位恢复移动",
		z.state == "walk" and math.abs(z.stride_frame - case.phase - case.advance) < 1e-8,
		("实际相位 %.6f，预期 %.6f"):format(z.stride_frame, case.phase + case.advance))
end

do
	local w = world_for({ difficulty = 5, speed_mult = 0.8 })
	w.zombie_bite_rng = function() return 301 end
	local nut = w:place_preplant { id = "WallNut", col = 4, row = 1 }
	local z = w:spawn_zombie("NormalZombie", 1)
	z.x = nut.x + 16
	for _ = 1, 16 do w:update_zombies(1 / 60) end
	check("难度加值后的 1.24 倍速在第 16 步仍未触发首口", nut.hp == nut.max_hp and not z.fast_walk)
	w:update_zombies(1 / 60)
	check("同一个初始动画速率也在第 17 步触发啃咬", nut.hp == nut.max_hp - 50)
end

do
	local w = world_for({})
	w.zombie_bite_rng = function() return 1 end
	local nut = w:place_preplant { id = "WallNut", col = 4, row = 1 }
	local shell = w:place_preplant { id = "Pumpkin", col = 4, row = 1, hp = 50 }
	local z = w:spawn_zombie("NormalZombie", 1)
	z.x, z.slow_timer = nut.x + 16, 5
	for _ = 1, 20 do w:update_zombies(1 / 60) end
	z.freeze_timer = 12 / 60
	for _ = 1, 12 do w:update_zombies(1 / 60) end
	for _ = 1, 19 do w:update_zombies(1 / 60) end
	check("寒冷使啃咬减半，冻结暂停片段进度", shell.hp == 50 and nut.hp == nut.max_hp)
	w:update_zombies(1 / 60)
	check("解冻后咬碎南瓜，内株仍为满韧性", shell._removed and nut.hp == nut.max_hp)
	z.slow_timer = 0
	for _ = 1, 45 do w:update_zombies(1 / 60) end
	check("南瓜退场后同格坚果接替，下一口前韧性保持", nut.hp == nut.max_hp)
	w:update_zombies(1 / 60)
	check("同格换靶保留攻击周期，第 66 片段帧命中内株", nut.hp == nut.max_hp - 50)
end

do
	local w = world_for({ board = Board.of("Day") })
	local shooter = w:spawn_zombie("PeaShooterZombie", 3)
	shooter.x, shooter.bite_speed = w.board:col_center(9), 1
	local initial = shooter.shoot_timer
	check("普通豌豆僵尸从 0.5 到 1.5 秒抽取首次射击倒计时", initial >= 0.5 and initial <= 1.5)
	for _ = 1, math.ceil(initial * 60 - 1e-9) + 19 do w:tick(1 / 60) end
	check("同行没有植物时同样起手，未到第 20 帧不出弹", shooter.shoot_windup and #w.projectiles == 0)
	w:tick(1 / 60)
	check("豌豆射手僵尸子弹为 20 伤害，啃咬数值仍为 50",
		w.projectiles[1] and w.projectiles[1].dmg == 20 and Rules.zombies.PeaShooterZombie.dmg == 50)
	local first = w.projectiles[1]
	local start_x = first.x
	for _ = 1, 27 do w:tick(1 / 60) end
	check("首枚僵尸豌豆在 0.45 秒内向左飞行两格", math.abs(first.x - start_x + 2 * w.board.cw) < 1e-6)
	for _ = 28, 89 do w:tick(1 / 60) end
	check("豌豆射手僵尸未满 1.5 秒只发一颗豌豆", #w.projectiles == 1 and w.projectiles[1] == first)
	w:tick(1 / 60)
	check("豌豆射手僵尸满 1.5 秒发出第二颗豌豆", #w.projectiles == 2)
	local target = w:place_preplant { id = "WallNut", col = 1, row = 3 }
	for _ = 1, 180 do
		w:tick(1 / 60)
		if target.hp < target.max_hp then break end
	end
	check("第一颗豌豆命中坚果扣 20 韧性", target.hp == target.max_hp - 20)
end

for _, kind in ipairs({ "PeaShooterZombie", "IronPeaZombie" }) do
	local w = world_for({ board = Board.of("Day"), speed_mult = 1.25 })
	local z = w:spawn_zombie(kind, 3)
	z.bite_speed, z.slow_timer, z.shoot_timer = 1, 4, 6 / 60
	z.freeze_timer = 12 / 60
	for _ = 1, 12 do w:update_zombies(1 / 60) end
	check(kind .. "冻结时暂停首次起手", not z.shoot_windup and z.shoot_timer == 6 / 60)
	for _ = 1, 6 do w:update_zombies(1 / 60) end
	check(kind .. "寒冷时仍在第 6 步起手", z.shoot_windup == 20 / 60)
	z.butter_timer = 10 / 60
	for _ = 1, 10 do w:update_zombies(1 / 60) end
	check(kind .. "黄油期间起手和离手计时均暂停", z.shoot_timer == 1.5 and z.shoot_windup == 20 / 60)
	for _ = 1, 31 do w:update_zombies(1 / 60) end
	check(kind .. "1.25 倍个体场速叠加寒冷后，第 31 步仍在起手", #w.projectiles == 0)
	w:update_zombies(1 / 60)
	check(kind .. "以 0.625 倍速推进，第 32 步离手",
		#w.projectiles == 1 and math.abs(z.shoot_timer - (1.5 - 32 / 60)) < 1e-9)
end

do
	for _, kind in ipairs({ "TallIceNutZombie", "TallNutFootballZombie" }) do
		local w = world_for({ board = Board.of("Night") })
		local nut = w:place_preplant { id = "WallNut", col = 4, row = 3 }
		local zombie = w:spawn_zombie(kind, 3)
		zombie.x = nut.x + w.board.cw
		for _ = 1, 60 do w:tick(1 / 60) end
		check(kind .. "接触前没有远程伤害或弹丸", nut.hp == nut.max_hp and #w.projectiles == 0)
		zombie.x = nut.x + 25
		for _ = 1, 120 do w:tick(1 / 60) end
		check(kind .. "接触坚果时仍然啃咬", nut.hp < nut.max_hp and #w.projectiles == 0)
	end
end

do
	local function fire_pea(w, kind)
		local shooter = w:spawn_zombie(kind, 3)
		shooter.x = w.board:col_center(8)
		shooter.shoot_timer, shooter.shoot_windup = 1, 1 / 60
		w:update_zombies(1 / 60)
		local shot = w.projectiles[1]
		for _ = 1, 90 do w:update_projectiles(1 / 60) end
		return shot and #w.projectiles == 0 and shot.dmg
	end

	for _, kind in ipairs({ "PeaShooterZombie", "IronPeaZombie" }) do
		local w = world_for({ board = Board.of("Day") })
		local low_nut = w:place_preplant { id = "PotatoNut", col = 6, row = 3 }
		local spike = w:place_preplant { id = "Caltrop", col = 5, row = 3 }
		local mine = w:place_preplant { id = "PotatoMine", col = 4, row = 3 }
		local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
		local damage = kind == "IronPeaZombie" and 80 or 20
		check(kind .. "的豌豆越过土豆坚果、地刺和土豆雷，命中后方坚果",
			fire_pea(w, kind) == damage and low_nut.hp == low_nut.max_hp and spike.hp == spike.max_hp
			and mine.hp == mine.max_hp and nut.hp == nut.max_hp - damage)
	end

	for _, shell_kind in ipairs({ "Pumpkin", "CaltropPumpkin" }) do
		local w = world_for({ board = Board.of("Day") })
		local pot = w:place_preplant { id = "Pot", col = 3, row = 3 }
		local shell = w:place_preplant { id = shell_kind, col = 3, row = 3 }
		local nut = w:place_preplant({ id = "WallNut", col = 3, row = 3 }, pot)
		local damaged, protected = shell, nut
		if shell_kind == "CaltropPumpkin" then damaged, protected = nut, shell end
		check(shell_kind .. "按外壳高度决定承伤，和同格植物生成顺序无关",
			fire_pea(w, "PeaShooterZombie") and shell.on == nut and nut.id > shell.id
			and damaged.hp == damaged.max_hp - 20 and protected.hp == protected.max_hp)
	end

	local function charmed(w, kind, col)
		local mushroom = w:place_preplant { id = "HypnoShroom", col = col, row = 3 }
		local zombie = w:spawn_zombie(kind, mushroom.row)
		zombie.x = mushroom.x + 25
		for _ = 1, 60 do
			w:update_zombies(1 / 60)
			if zombie.charmed then break end
		end
		assert(zombie.charmed and mushroom._removed)
		return zombie
	end

	do
		local w = world_for({ board = Board.of("Night") })
		local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
		local ally = charmed(w, "NormalZombie", 5)
		local enemy = w:spawn_zombie("NormalZombie", 3)
		enemy.x = w.board:col_center(6)
		ally.freeze_timer = 1
		local start = ally.x
		check("普通僵尸豌豆越过同阵营目标，对挡在坚果前的魅惑普僵造成 20 伤害",
			fire_pea(w, "PeaShooterZombie") == 20 and ally.hp == ally.max_hp - 20
			and ally.x == start and enemy.hp == enemy.max_hp and nut.hp == nut.max_hp)
	end

	do
		local w = world_for({ board = Board.of("Night") })
		local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
		local ally = charmed(w, "DoorZombie", 5)
		ally.freeze_timer = 1
		local start = ally.x
		local armor = ally.armor2_hp
		local damage = fire_pea(w, "IronPeaZombie")
		check("铁豌豆打掉魅惑铁门僵尸的二类防具并扣本体 80 韧性",
			damage == 80 and armor == 1100 and ally.armor2_hp == 0
			and ally.hp == ally.max_hp - armor - 80 and nut.hp == nut.max_hp)
		check("铁豌豆命中后向左击退 0.2 Unity 单位",
			math.abs(ally.x - start + 0.2 / 1.35 * w.board.cw) < 1e-6,
			tostring(ally.x - start))
	end

	do
		local w = world_for({ board = Board.of("Night") })
		local ally = charmed(w, "NormalZombie", 4)
		local nut = w:place_preplant { id = "WallNut", col = 6, row = 3 }
		check("坚果在魅惑僵尸前面时先承受铁豌豆的 80 伤害",
			fire_pea(w, "IronPeaZombie") == 80 and nut.hp == nut.max_hp - 80 and ally.hp == ally.max_hp)
		ally.y = ally.y - w.board.ch * 2
		w:remove_plant(nut, "shovel")
		nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
		check("敌方豌豆和魅惑僵尸的碰撞框在高处错开时仍可命中坚果",
			fire_pea(w, "PeaShooterZombie") == 20 and nut.hp == nut.max_hp - 20 and ally.hp == ally.max_hp)
	end

	for _, kind in ipairs({ "PeaShooterZombie", "IronPeaZombie" }) do
		local w = world_for({ board = Board.of("Night") })
		local ally = charmed(w, "NormalZombie", 5)
		local board = w.board
		local _, center_y, _, half_height = w:zombie_collision_box(ally)
		local muzzle_y = Rules.zombie_shoot_timing[kind].muzzle_y
		local bullet_y = board:row_bottom(3) - muzzle_y * board.ch / board:unity_row_height()
		ally.y = ally.y + bullet_y - center_y - half_height - 0.17 * board.ch / board:unity_row_height()
		ally.freeze_timer = 1
		local damage = kind == "IronPeaZombie" and 80 or 20
		check(kind .. "的弹体边缘擦中高于弹道中心 0.17 Unity 单位的魅惑僵尸",
			fire_pea(w, kind) == damage and ally.hp == ally.max_hp - damage)
	end

	for _, kind in ipairs({ "PeaShooterZombie", "IronPeaZombie" }) do
		local w = world_for({ board = Board.of("Night") })
		local shooter = charmed(w, kind, 2)
		local ally = charmed(w, "NormalZombie", 5)
		local enemy = w:spawn_zombie("NormalZombie", 3)
		enemy.x, enemy.freeze_timer = w.board:col_center(7), 5
		ally.freeze_timer = 5
		local nut = w:place_preplant { id = "WallNut", col = 4, row = 3 }
		shooter.bite_speed = 1
		shooter.shoot_timer, shooter.shoot_windup = 0, nil
		for _ = 1, 20 do w:update_zombies(1 / 60) end
		check(kind .. "魅惑后起手 19 帧内仍在蓄势", #w.projectiles == 0 and shooter.shoot_windup ~= nil)
		w:update_zombies(1 / 60)
		local shot = w.projectiles[1]
		check(kind .. "魅惑后向右发射己方弹丸", shot and shot.owner == shooter
			and shot.dir == 1 and not shot.zombie_bullet and shot.x > shooter.x)
		local start = enemy.x
		for _ = 1, 100 do w:update_projectiles(1 / 60) end
		local damage = kind == "IronPeaZombie" and 80 or 20
		local push = kind == "IronPeaZombie" and 0.2 * w.board.cw / 1.35 or 0
		check(kind .. "魅惑后的豌豆越过植物和友方僵尸，命中地面敌人",
			#w.projectiles == 0 and enemy.hp == enemy.max_hp - damage and nut.hp == nut.max_hp
			and ally.hp == ally.max_hp and math.abs(enemy.x - start - push) < 1e-6)
	end

	do
		local w = world_for({ board = Board.of("Night") })
		local mushroom = w:place_preplant { id = "HypnoShroom", col = 8, row = 3 }
		local shooter = w:spawn_zombie("PeaShooterZombie", 3)
		shooter.x, shooter.bite_speed = mushroom.x + 25, 1
		shooter.shoot_timer = 7 / 60
		for _ = 1, 20 do w:update_zombies(1 / 60) end
		check("起手第 13 步啃到魅惑菇，仍保留剩余 7 步的离手计时",
			shooter.charmed and shooter.shoot_windup and math.abs(shooter.shoot_windup - 7 / 60) < 1e-9
			and mushroom._removed and #w.projectiles == 0)
		for _ = 1, 7 do w:update_zombies(1 / 60) end
		local shot = w.projectiles[1]
		check("已起手的普通豌豆在原定时间向右发射己方弹",
			#w.projectiles == 1 and shot.dir == 1 and not shot.zombie_bullet)
	end

	do
		local w = world_for({ board = Board.of("Night") })
		local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
		local shooter = w:spawn_zombie("PeaShooterZombie", 3)
		shooter.x = w.board:col_center(8) + 25
		shooter.shoot_timer, shooter.shoot_windup = 1, 1 / 60
		w:update_zombies(1 / 60)
		local shot = w.projectiles[1]
		for _ = 1, 20 do w:update_projectiles(1 / 60) end
		local mushroom = w:place_preplant { id = "HypnoShroom", col = 8, row = 3 }
		for _ = 1, 60 do
			w:update_zombies(1 / 60)
			if shooter.charmed then break end
		end
		for _ = 1, 100 do w:update_projectiles(1 / 60) end
		check("豌豆飞出后射手才被魅惑，旧弹仍向左命中植物",
			shooter.charmed and mushroom._removed and shot and shot.dir == -1
			and shot.zombie_bullet and nut.hp == nut.max_hp - 20)
	end
end

do
	local w = world_for({ board = Board.of("Day") })
	local reader = w:spawn_zombie("CherryPaperZombie", 3)
	reader.bite_speed, reader.paper_angry, reader.shoot_timer = 1.5, true, 2 / 60
	reader.freeze_timer = 48 / 60
	for _ = 1, 48 do w:update_zombies(1 / 60) end
	check("愤怒读报冻结时倒计时走两轮，离手计时尚未推进",
		math.abs(reader.shoot_timer - 44 / 60) < 1e-9 and reader.shoot_windup == 40 / 180
		and #w.projectiles == 0)
	for _ = 1, 8 do w:update_zombies(1 / 60) end
	check("愤怒读报以 1.5 倍速度恢复，前 8 步仍未离手", #w.projectiles == 0)
	w:update_zombies(1 / 60)
	check("愤怒读报解冻后第 9 步发出一颗樱桃", #w.projectiles == 1 and w.projectiles[1].kind == "cherry")
end

do
	local w = world_for({ board = Board.of("Day") })
	local nut = w:place_preplant { id = "CherryNut", col = 3, row = 3 }
	local neighbor = w:place_preplant { id = "SunFlower", col = 3, row = 2 }
	local reader = w:spawn_zombie("CherryPaperZombie", 3)
	reader.bite_speed = 1
	reader.x = w.board:col_center(8)
	for _ = 1, 60 do w:tick(1 / 60) end
	check("樱桃读报报纸完整时不开火", #w.projectiles == 0)
	w.projectiles = { { kind = "pea", row = 3, x = reader.x - 12, y = reader.y - 45, dmg = 200 } }
	w:update_projectiles(1 / 60)
	check("报纸打破时开始原地怒吼", reader.state == "losePaper" and reader.armor2_hp == 0)
	local still = reader.x
	for _ = 1, 114 do w:tick(1 / 60) end
	check("怒吼期间不移动也不开火", reader.x == still and #w.projectiles == 0 and not reader.paper_angry)
	w:tick(1 / 60)
	check("樱桃读报第 115 帧结束怒吼", reader.paper_angry and reader.x == still)
	for _ = 1, 14 do w:tick(1 / 60) end
	check("樱桃读报怒吼后起手，13 个推进帧内还未出弹", reader.paper_angry and #w.projectiles == 0)
	w:tick(1 / 60)
	check("樱桃读报怒吼后发射僵尸侧伤害为 300 的爆炸樱桃", reader.paper_angry and w.projectiles[1]
		and w.projectiles[1].kind == "cherry" and w.projectiles[1].dmg == 300)
	local first = reader.shoot_timer
	for _ = 1, 44 do w:tick(1 / 60) end
	check("樱桃打满 0.75 秒才连发", first > 0 and #w.projectiles == 1)
	w:tick(1 / 60)
	check("樱桃读报以 0.75 秒为射击间隔", #w.projectiles == 2)
	nut.hp = 2500
	w.projectiles = {}
	reader.x = nut.x + 22
	w:fire_zombie_flat(reader, Rules.zombies.CherryPaperZombie, "cherry")
	w:update_projectiles(1 / 60)
	check("命中樱桃坚果回复 200 韧性并隔绝十字溅射", nut.hp == 2700 and neighbor.hp == neighbor.max_hp)
	w:remove_plant(nut, "shovel")
	local target = w:place_preplant { id = "PeaShooter", col = 3, row = 3, hp = 1300 }
	w:fire_zombie_flat(reader, Rules.zombies.CherryPaperZombie, "cherry")
	w:update_projectiles(1 / 60)
	check("普通植物直击扣 1000，十字邻格一起承伤", target.hp == 300 and neighbor._removed)
	local adjacent = w:place_preplant { id = "WallNut", col = 7, row = 3 }
	reader.x = adjacent.x + 25
	w.projectiles = { { kind = "pea", row = 3, x = reader.x - 12, y = reader.y - 45, dmg = reader.hp } }
	w:update_projectiles(1 / 60)
	check("樱桃读报阵亡时附近植物不受爆炸伤害", reader.state == "die" and adjacent.hp == adjacent.max_hp)
end

do
	local w = world_for({ board = Board.of("Day"), hp_mult = 2 })
	local reader = w:spawn_zombie("CherryPaperZombie", 3)
	reader.x = w.board:col_center(8)
	local door = w:spawn_zombie("DoorZombie", 3)
	door.x, door.charmed = w.board:col_center(5), true
	local nearby = w:spawn_zombie("NormalZombie", 3)
	nearby.x, nearby.charmed = door.x - 40, true
	local resistant = w:spawn_zombie("CherryNutZombie", 3)
	resistant.x, resistant.charmed = door.x - 55, true
	local same_team = w:spawn_zombie("NormalZombie", 3)
	same_team.x = door.x + 55
	local plant = w:place_preplant { id = "WallNut", col = 5, row = 4 }
	local distant_plant = w:place_preplant { id = "WallNut", col = 2, row = 3 }
	local armor, body = door.armor2_hp, door.hp - door.armor2_hp
	w:fire_zombie_flat(reader, Rules.zombies.CherryPaperZombie, "cherry")
	w:update_projectiles(1.8)
	check("命中魅惑铁门引爆，门板和本体各扣 300 韧性",
		#w.projectiles == 0 and door.armor2_hp == armor - 300 and door.hp - door.armor2_hp == body - 300)
	check("敌方圆形爆炸只伤对立僵尸和爆圈内的植物",
		nearby.hp == nearby.max_hp - 300 and same_team.hp == same_team.max_hp
		and plant.hp == plant.max_hp - 1000 and distant_plant.hp == distant_plant.max_hp)
	check("樱桃坚果僵尸承受一半的爆炸樱桃伤害", resistant.hp == resistant.max_hp - 150)
end

do
	local w = world_for({ board = Board.of("Night"), hp_mult = 2 })
	local reader = w:spawn_zombie("CherryPaperZombie", 3)
	reader.x, reader.charmed, reader.paper_angry = w.board:col_center(2), true, true
	reader.bite_speed, reader.shoot_timer = 1, 0
	local friend = w:spawn_zombie("NormalZombie", 3)
	friend.x, friend.charmed, friend.freeze_timer = w.board:col_center(4), true, 5
	local enemy = w:spawn_zombie("NormalZombie", 3)
	enemy.x, enemy.freeze_timer = w.board:col_center(6), 5
	local neighbor = w:spawn_zombie("NormalZombie", 4)
	neighbor.x, neighbor.freeze_timer = enemy.x - 28, 5
	local resistant = w:spawn_zombie("CherryNutZombie", 4)
	resistant.x, resistant.freeze_timer = neighbor.x, 5
	local nut = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	local cherry_nut = w:place_preplant { id = "CherryNut", col = 6, row = 3 }
	cherry_nut.hp = cherry_nut.max_hp - 400
	for _ = 1, 14 do w:update_zombies(1 / 60) end
	check("魅惑樱桃读报仍走同一出弹延迟", #w.projectiles == 0)
	w:update_zombies(1 / 60)
	local shot = w.projectiles[1]
	check("魅惑樱桃读报朝右发射己方樱桃", shot and shot.dmg == 300 and shot.dir == 1 and not shot.zombie_bullet)
	w:update_projectiles(2)
	check("己方樱桃伤害直击敌人和圈内邻行敌人，各扣 300",
		#w.projectiles == 0 and enemy.hp == enemy.max_hp - 300 and neighbor.hp == neighbor.max_hp - 300)
	check("未被魅惑的樱桃坚果僵尸也只扣 150", resistant.hp == resistant.max_hp - 150)
	check("己方樱桃越过同阵营僵尸和防线，并给爆圈内的樱桃坚果回复 200",
		friend.hp == friend.max_hp and nut.hp == nut.max_hp and cherry_nut.hp == cherry_nut.max_hp - 200)
end

do
	local w = world_for({ board = Board.of("Night") })
	local reader = w:spawn_zombie("PaperZombie", 3)
	reader.bite_speed = 1
	reader.x = w.board:col_center(8)
	local start = reader.x
	w:tick(1 / 60)
	local calm_step = start - reader.x
	local function hit(damage)
		w.projectiles = { { kind = "pea", row = 3, x = reader.x - 12, y = reader.y - 45, dmg = damage } }
		w:update_projectiles(1 / 60)
	end
	hit(199)
	check("普通读报剩一韧性报纸时仍正常行走", reader.armor2_hp == 1 and not reader.paper_roar_left)
	hit(1)
	local still = reader.x
	for _ = 1, 114 do w:tick(1 / 60) end
	check("普通读报掉报纸后本体剩 270 韧性，第 114 帧仍在原地怒吼",
		reader.hp == 270 and reader.state == "losePaper" and reader.x == still and not reader.paper_angry)
	w:tick(1 / 60)
	check("第 115 帧怒吼事件结束，下一帧恢复移动", reader.paper_angry and reader.x == still)
	w:tick(1 / 60)
	check("普通读报破报后按 121 帧行走片段推进", reader.paper_angry
		and math.abs(still - reader.x - calm_step * 300 / 121) < 1e-6)
	local nut = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	reader.x = nut.x + 25
	for _ = 1, 21 do w:tick(1 / 60) end
	check("暴怒读报进入攻击后前 21 帧不扣韧性", nut.hp == nut.max_hp)
	w:tick(1 / 60)
	check("暴怒读报进入攻击后第 22 帧扣 50 韧性", nut.hp == nut.max_hp - 50)
	for _ = 1, 39 do w:tick(1 / 60) end
	check("暴怒读报首口后第 39 帧仍未触发第二口", nut.hp == nut.max_hp - 50)
	w:tick(1 / 60)
	check("暴怒读报首口后第 40 帧再扣 50 韧性", nut.hp == nut.max_hp - 100)
end

do
	local w = world_for({ board = Board.of("Day") })
	local plant = w:place_preplant { id = "Chomper", col = 4, row = 2 }
	local doll = w:spawn_zombie("DollDiamond", plant.row)
	doll.x = plant.x + w.board.cw * 0.5
	for _ = 1, 39 do w:update_plants(1 / 60) end
	check("大嘴花起手后前 38 帧保留钻石套娃和完整防具", doll.hp == doll.max_hp and doll.state ~= "die")
	w:update_plants(1 / 60)
	check("大嘴花整只吞下标准体型钻石套娃，不触发换甲", doll.state == "die" and #w.zombies == 1
		and doll.kind == "DollDiamond" and plant.chew_cd == 30)
	local other = w:place_preplant { id = "Chomper", col = 4, row = 4 }
	local giant = w:spawn_zombie("Gargantuar", other.row)
	giant.x = other.x + w.board.cw * 0.5
	local hp = giant.hp
	for _ = 1, 40 do w:update_plants(1 / 60) end
	check("大嘴花在咬合事件只扣巨人 40 韧性，等待咬合片段结束",
		giant.hp == hp - 40 and not other.chew_cd and math.abs(other.chomp_left - 21 / 60) < 1e-9)
end

do
	local w = world_for({ board = Board.of("Day") })
	local plant = assert(w:place_preplant { id = "Chomper", col = 4, row = 2 })
	local elephant = assert(w:spawn_zombie("ElephantZombie", plant.row))
	local boss = assert(w:spawn_zombie("ZombieBoss2", plant.row))
	elephant.x = plant.x + w.board.cw * 0.5
	boss.x = plant.x + w.board.cw * 0.25
	check("大嘴花跳过处于首领状态的僵王，选中后方的大象僵尸", w:chomper_target(plant) == elephant)
	boss.x = w.board.right
	for _ = 1, 40 do w:update_plants(1 / 60) end
	check("大象僵尸每次承受 40 点咬伤，大嘴花保持可重试的状态",
		elephant.hp == elephant.max_hp - 40 and boss.hp == boss.max_hp and not plant.chew_cd)
end

do
	local w = world_for({ board = Board.of("Day") })
	local plant = assert(w:place_preplant { id = "Chomper", col = 4, row = 2 })
	local miner = assert(w:spawn_zombie("MinerZombie", plant.row))
	miner.x = plant.x + w.board.cw * 0.5
	w:update_plants(1 / 60)
	check("矿工掘地时不可被大嘴花选中", not plant.chomp_target)
	w:start_miner_phase(miner, "rise")
	w:update_plants(1 / 60)
	check("矿工进入出土状态时进入索敌范围", plant.chomp_target == miner)
	for _ = 1, 39 do w:update_plants(1 / 60) end
	check("矿工出土过程中被吞掉", miner.state == "die" and plant.chew_cd == 30)
end

do
	local w = world_for({ board = Board.of("Day") })
	local plant = assert(w:place_preplant { id = "Chomper", col = 4, row = 2 })
	local pole = assert(w:spawn_zombie("PolevaulterZombie", plant.row))
	pole.x = plant.x + w.board.cw * 0.5
	w:update_plants(1 / 60)
	check("冲刺中的撑杆僵尸进入大嘴花索敌范围", plant.chomp_target == pole)
	w:update_zombies(Rules.zombie_physics_step)
	check("撑杆起跳期间仍可由碰撞框选中", pole.pole_jump_time and w:chomper_target(plant) == pole)
	for _ = 1, 39 do w:update_plants(1 / 60) end
	check("已经锁定的撑杆僵尸在咬合帧仍在起跳时免于吞食", pole.hp == pole.max_hp and not plant.chew_cd)
end

do
	local w = world_for({ board = Board.of("Day") })
	local plant = assert(w:place_preplant { id = "Chomper", col = 4, row = 2 })
	local zombie = assert(w:spawn_zombie("NormalZombie", plant.row))
	local ux = w.board.cw / 1.35
	zombie.x = plant.x + 2.6 * ux
	w:update_plants(1 / 60)
	check("僵尸碰撞框完全在大嘴花 2 单位查询框外时不触发", not plant.chomp_target)
	zombie.x = plant.x + 2.25 * ux
	w:update_plants(1 / 60)
	check("轴点越出查询框的僵尸在碰撞框入内时也能触发", plant.chomp_target == zombie)
end

do
	local w = world_for({ board = Board.of("Day") })
	local plant = assert(w:place_preplant { id = "Chomper", col = 4, row = 2 })
	local attacker = assert(w:spawn_zombie("NormalZombie", plant.row))
	attacker.x = plant.x + 24
	w:update_zombies(1 / 60)
	local closer = assert(w:spawn_zombie("NormalZombie", plant.row))
	closer.x = plant.x + 8
	w:update_plants(1 / 60)
	check("大嘴花优先锁定正在啃食本株的僵尸", plant.chomp_target == attacker and attacker.state == "attack")
end

do
	local w = world_for({ board = Board.of("Day") })
	local pea = w:place_preplant { id = "PeaMine", col = 2, row = 1 }
	local foe = w:spawn_zombie("ConeZombie", 1)
	foe.x = pea.x + w.board.cw * 2 / 1.35
	pea.timer = 0
	w:update_plants(1 / 60)
	check("未出土的豌豆土豆雷照样开火，距敌两个世界单位时为 0.7 秒",
		not pea.armed and #w.projectiles == 1 and w.projectiles[1].dmg == 30 and math.abs(pea.timer - 0.7) < 1e-9)
	local hp = foe.hp
	w:remove_plant(pea, "shovel")
	check("铲去未出土的豌豆土豆雷仍散射 36 颗土豆豌豆", #w.projectiles == 37 and foe.hp == hp)
	local nut = w:place_preplant { id = "PotatoNut", col = 3, row = 3 }
	local bucket = w:spawn_zombie("BucketNutZombie", 3)
	bucket.x = nut.x + w.board.cw * 0.5
	local max_hp = bucket.hp
	local function hit_nut(damage)
		w:explode_super_cherry { kind = "cherry_basketball", row = nut.row, x = nut.x, y = nut.y, dmg = damage }
	end
	for _ = 1, 16 * 60 do w:update_plants(1 / 60) end
	check("土豆坚果接触敌人时保留本体，不当作普通地雷引爆", not nut._removed and bucket.hp == max_hp)
	hit_nut(1335)
	check("土豆坚果首次跨过二分之三韧性线造成 500 伤害", bucket.hp == max_hp - 500)
	hit_nut(1)
	check("同一损伤线只触发一次", bucket.hp == max_hp - 500)
	hit_nut(1332)
	check("土豆坚果首次跨过三分之一韧性线再次造成 500 伤害", bucket.hp == max_hp - 1000)
	hit_nut(1332)
	check("土豆坚果死亡时的爆炸足以击败受伤的铁桶坚果僵尸", nut._removed and bucket.state == "die")
end

do
	local w = world_for({ board = Board.of("Day") })
	local nut = w:place_preplant { id = "PotatoNut", col = 1, row = 2 }
	local eater = w:spawn_zombie("NormalZombie", nut.row)
	nut.hp, eater.x = 1, nut.x + 28
	eater.bite_speed = 1
	for _ = 1, 19 do w:tick(1 / 60) end
	check("首口前土豆坚果尚未引爆", not nut._removed and eater.state == "attack")
	w:tick(1 / 60)
	check("咬死土豆坚果的僵尸被亡语击败后保留死亡状态", nut._removed and eater.state == "die"
		and w:alive_zombies() == 0 and w.state == "won")
end

-- 投影：只有 env=水路 的僵尸被标记；地面/空中/双地形都不限制
do
	local counts = { water = 0, all = 0 }
	for _, def in pairs(Rules.zombies) do
		counts.all = counts.all + 1
		if def.water then
			counts.water = counts.water + 1
		end
	end
	check("水路僵尸有投影", counts.water > 0, tostring(counts.water))
	check("水路僵尸是少数", counts.water < counts.all / 3, ("%d/%d"):format(counts.water, counts.all))
	check("潜水僵尸标水路", Rules.zombies.SnorkleZombie.water == true)
	check("海豚僵尸标水路", Rules.zombies.Dolphinrider and Rules.zombies.Dolphinrider.water == true)
	check("普通僵尸不标水路", Rules.zombies.NormalZombie.water ~= true)
	check("气球僵尸不受地形限制", Rules.zombies.BalloonZombie == nil or Rules.zombies.BalloonZombie.water ~= true)
end

-- 行判定：泳池整行水，陆地行无水
do
	local w = world_for({})
	check("泳池 3 行有水", w:row_has_water(3) == true)
	check("泳池 4 行有水", w:row_has_water(4) == true)
	check("泳池 1 行无水", w:row_has_water(1) == false)
end

-- 刷怪选行：水路僵尸只落水行，地面僵尸照常随机
do
	local w = world_for({})
	local bad = {}
	for _ = 1, 40 do
		local row = w:pick_zombie_row("SnorkleZombie")
		if not w:row_has_water(row) then
			bad[#bad + 1] = tostring(row)
		end
	end
	check("水路僵尸只挑水行", #bad == 0, table.concat(bad, ","))

	local saw_land = false
	local range_ok = true
	for _ = 1, 40 do
		local row = w:pick_zombie_row("NormalZombie")
		if row < 1 or row > w.board.rows then
			range_ok = false
		end
		if not w:row_has_water(row) then
			saw_land = true
		end
	end
	check("地面僵尸行号合法", range_ok)
	check("地面僵尸仍可上岸", saw_land)
end

-- 波次：水路僵尸刷在水行；显式 rows 也要让路
do
	local w = world_for({ waves = { { at = 0, list = { "SnorkleZombie", "SnorkleZombie", "SnorkleZombie" } } } })
	w:tick(1 / 60)
	local bad = {}
	for _, z in ipairs(w.zombies) do
		if not w:row_has_water(z.row) then
			bad[#bad + 1] = tostring(z.row)
		end
	end
	check("波次刷出 3 只水路僵尸", #w.zombies == 3, tostring(#w.zombies))
	check("波次水路僵尸都在水行", #bad == 0, table.concat(bad, ","))

	local w2 = world_for({ waves = { { at = 0, list = { "SnorkleZombie" }, rows = { 1 } } } })
	w2:tick(1 / 60)
	check("显式陆行被改到水行", #w2.zombies == 1 and w2:row_has_water(w2.zombies[1].row) == true,
		w2.zombies[1] and tostring(w2.zombies[1].row) or "nil")
end

-- 地面僵尸下水不拦：原版就是涉水
do
	local w = world_for({})
	local z = w:spawn_zombie("NormalZombie", 3)
	check("地面僵尸可以刷在水行", z ~= nil and z.row == 3)
end

-- IZ 投放：水路僵尸只能放水里，地面僵尸不限
do
	local w = world_for({ mode = "iz", izZombies = { "SnorkleZombie" } })
	local ok, reason = w:can_place_zombie("SnorkleZombie", 1)
	check("IZ 水路僵尸不能放陆地", ok == false and reason == "只能放在水里", tostring(reason))
	check("IZ 水路僵尸可以放水行", w:can_place_zombie("SnorkleZombie", 3) == true)
	check("IZ 地面僵尸不限行", w:can_place_zombie("NormalZombie", 1) == true)
end

-- 河道（逐格水）：按格子判，而不是按整行
do
	local river = Board.of("River")
	local w = world_for({ mode = "iz", board = river, izZombies = { "SnorkleZombie" } })
	local wet = false
	local dry = false
	for _, cell in ipairs(river.waterCells or {}) do
		wet = w:can_place_zombie("SnorkleZombie", cell.row, cell.col) == true
		break
	end
	check("河道水格可放水路僵尸", wet)
	for col = 1, river.cols do
		local _, why = w:can_place_zombie("SnorkleZombie", 1, col)
		if why == "只能放在水里" then
			dry = true
		end
	end
	check("河道干格拒绝水路僵尸", dry)
	local clamped = world_for({ mode = "iz", board = river, redlineColumn = 4 })
	local ok, _, col = clamped:can_place_zombie("SnorkleZombie", 3, 3)
	check("河道在实际落点检查水格", ok and col == 4
		and not clamped:can_place_zombie("SnorkleZombie", 3, 8))
	local lawn = world_for({ board = river })
	check("河道边缘和中央水格需要睡莲",
		lawn:can_plant(3, 3, "PeaShooter") and not lawn:can_plant(4, 3, "PeaShooter")
		and lawn:can_plant(4, 1, "PeaShooter") and not lawn:can_plant(5, 1, "PeaShooter")
		and not lawn:can_plant(6, 5, "PeaShooter") and lawn:can_plant(7, 5, "PeaShooter"))
	for _, kind in ipairs({ "BungiZombie", "GoldBungiZombie" }) do
		local eligible, _, special_col = clamped:can_place_zombie(kind, 1, 1)
		check(kind .. " 保留红线左侧落点", eligible and special_col == 1)
	end
end

-- 泳圈形态：普/路障/铁桶下水换 *Duck（同血、更快、带泳圈骨架）
do
	check("普通僵尸有泳圈形态", Rules.zombies.NormalZombie.water_form == "ZombieDuck")
	check("路障僵尸有泳圈形态", Rules.zombies.ConeZombie.water_form == "ConeZombieDuck")
	check("铁桶僵尸有泳圈形态", Rules.zombies.BucketZombie.water_form == "BucketZombieDuck")
	check("泳圈形态自身不再换形", not Rules.zombies.ZombieDuck.water_form)
	check("泳圈形态血量不变", Rules.zombies.ZombieDuck.hp == Rules.zombies.NormalZombie.hp)
	check("泳圈形态更快", Rules.zombies.ZombieDuck.speedCells > Rules.zombies.NormalZombie.speedCells)

	local w = world_for({})
	local duck = w:spawn_zombie("NormalZombie", 3)
	check("下水换成泳圈形态", duck and duck.kind == "ZombieDuck", duck and duck.kind or "nil")
	local land = w:spawn_zombie("NormalZombie", 1)
	check("陆行保持原形态", land and land.kind == "NormalZombie", land and land.kind or "nil")
	check("两种形态不是同一张骨架", duck and land and duck.kind ~= land.kind)
	-- 渲染层靠这个标记选 swim / attack_water / drowning（半截入水），别删
	check("水行僵尸带 in_water 标记", duck and duck.in_water == true)
	check("陆行僵尸不带 in_water", land and land.in_water == false)

	-- 河道（River）是逐格水，行末刷怪点在干地。
	-- 干格出身的僵尸不能按整行水换形（否则会按水形态的速度走），也不该标半截入水。
	local river = Board.of("River")
	local wr = world_for({ board = river })
	check("河道行有水格但不是整行水", wr:row_has_water(3) == true and wr:row_all_water(3) == false)
	local rz = wr:spawn_zombie("NormalZombie", 3)
	check("河道干格行不换泳圈形态", rz and rz.kind == "NormalZombie", rz and rz.kind or "nil")
	check("河道干格行不标 in_water", rz and rz.in_water == false)
	check("泳池水行是整行水", w:row_all_water(3) == true)

	local w2 = world_for({ waves = { { at = 0, list = { "NormalZombie", "NormalZombie" }, rows = { 1, 3 } } } })
	w2:tick(1 / 60)
	local got = {}
	for _, z in ipairs(w2.zombies) do
		got[#got + 1] = z.row .. ":" .. z.kind
	end
	check("波次按行换形", w2.zombies[1] and w2.zombies[1].kind == "NormalZombie"
		and w2.zombies[2] and w2.zombies[2].kind == "ZombieDuck", table.concat(got, ","))

	local w3 = world_for({ mode = "iz", izZombies = { "NormalZombie" } })
	local sun0 = w3.sun
	check("IZ 放水行成功", w3:place_zombie("NormalZombie", 3) == true)
	local z = w3.zombies[1]
	check("IZ 水行换泳圈形态", z and z.kind == "ZombieDuck", z and z.kind or "nil")
	check("IZ 按原卡扣费", w3.sun == sun0 - (Rules.zombies.NormalZombie.cost or 50))
end

do
	local world = world_for({ hp_mult = 1 / 3, speed_mult = 0.75 })
	world.zombie_bite_rng = function() return 201 end
	local z = world:spawn_zombie("BucketPaper", 1)
	check("本体与两层护甲分别截断", z.hp == 822 and z.armor_hp == 732)
	local before = z.x
	world:update_zombies(1 / 60)
	local expected = 0.125028250 * 1.2 * 0.75 * world.board.cw / 60
	check("铁桶读报的移动同时乘个体速率和关卡倍率", math.abs(before - z.x - expected) < 1e-6)
end

do
	local w = world_for({ board = Board.of("Night") })
	w.zombie_bite_rng = function() return 1 end
	local reader = w:spawn_zombie("PaperZombie", 1)
	local charmed = w:spawn_zombie("PaperZombie", 1)
	charmed.charmed = true
	local neighbor = w:spawn_zombie("PaperZombie", 2)
	local normal = w:spawn_zombie("NormalZombie", 1)
	local teacher = w:spawn_zombie("BucketPaper", 1)
	local cherry = w:spawn_zombie("CherryPaperZombie", 1)
	teacher.x = w.board:col_center(4)
	reader.x = w.board:col_center(5)
	w:tick(1 / 60)
	local late = w:spawn_zombie("PaperZombie", 1)
	check("铁桶读报入场为自身及当前同行读报写入 50 护甲，包含同帧后登记的读报",
		teacher.bucket_paper_armor == 50 and reader.bucket_paper_armor == 50 and cherry.bucket_paper_armor == 50)
	check("入场强化跳过魅惑、别行、非读报和后入场的读报",
		not charmed.bucket_paper_armor and not neighbor.bucket_paper_armor
		and not normal.bucket_paper_armor and not late.bucket_paper_armor)
	local function hit(z, damage)
		w.projectiles = { { kind = "pea", row = z.row, x = z.x - 12, y = z.y - 45, dmg = damage } }
		w:update_projectiles(1 / 60)
	end
	hit(reader, 20)
	check("50 护甲使 20 点直击在分配血池前截为 13", reader.armor2_hp == 187 and reader.hp == reader.max_hp - 13)
	hit(teacher, 1649)
	check("剩 1 点报纸时铁桶读报仍持报，自身铁桶和本体未受伤",
		teacher.armor2_hp == 1 and teacher.armor_hp == 1101 and teacher.hp == 1371 and not teacher.paper_roar_left)
	hit(teacher, 2)
	check("最后 1 点报纸损毁立即停步，护甲仍是 50", teacher.state == "losePaper"
		and teacher.armor2_hp == 0 and teacher.armor_hp == 1100 and teacher.bucket_paper_armor == 50)
	local still = teacher.x
	for _ = 1, 114 do w:update_zombies(1 / 60) end
	check("铁桶读报第 114 帧保持停步，后入场读报尚无强化",
		teacher.x == still and teacher.paper_roar_left and not late.bucket_paper_armor)
	w:update_zombies(1 / 60)
	check("铁桶读报第 115 帧暴怒并强化当前同行读报，魅惑目标不受影响",
		teacher.paper_angry and teacher.x == still and teacher.bucket_paper_armor == 100
		and reader.bucket_paper_armor == 100 and late.bucket_paper_armor == 100 and not charmed.bucket_paper_armor)
	hit(reader, 20)
	check("100 护甲使 20 点直击扣 10 点报纸韧性", reader.armor2_hp == 177)
	w:spawn_zombie("BucketPaper", 1)
	w:tick(1 / 60)
	check("另一只铁桶读报入场后，同一护甲来源覆盖为 50",
		teacher.bucket_paper_armor == 50 and reader.bucket_paper_armor == 50 and late.bucket_paper_armor == 50)
	local hypno = w:place_preplant { id = "HypnoShroom", col = 6, row = 1 }
	reader.x = hypno.x + 16
	for _ = 1, 33 do w:update_zombies(1 / 60) end
	check("读报吃下魅惑菇时清除已有减伤护甲，同行读报仍保留护甲",
		reader.charmed and not reader.bucket_paper_armor and teacher.bucket_paper_armor == 50)
end

do
	local world = world_for({ mode = "iz", izZombies = { "NormalZombie" } })
	local z = world:spawn_zombie("NormalZombie", 1)
	z.x = world.board.left - 12
	local frame = 0
	for bite, event in ipairs({ 16, 51, 78, 114, 140, 176 }) do
		for _ = frame + 1, event - 1 do
			world:tick(1 / 60)
		end
		check("IZ 固定速率 1.3 时第 " .. bite .. " 口前脑子韧性不变", world.brain_hp[1] == 350 - 50 * bite)
		world:tick(1 / 60)
		check("第 " .. event .. " 帧啃咬脑子扣 50 韧性", world.brain_hp[1] == 300 - 50 * bite)
		frame = event
	end
	check("脑子只在最后一口计数", world.brains == 1 and world.brain_rows[1]
		and not world.brain_rows[2] and #world.zombies == 0)
end

for _, count in ipairs({ 0, 3, 4 }) do
	local world = world_for({ mode = "iz", dropSunPerPlant = count, izZombies = { "NormalZombie" },
		sun = 50, izPlants = { { id = "PeaShooter", col = 3, row = 1, hp = 1 } },
	})
	check("普通 IZ 植物掉落样本可投兵", world:place_zombie("NormalZombie", 1, 3))
	for _ = 1, 15 do world:tick(1 / 60) end
	check("普通 IZ 植物第一口前还在场", #world.plants == 1 and #world.suns == 0)
	world:tick(1 / 60)
	check("普通植物按配置掉落 " .. count .. " 枚", #world.suns == count and world.sun == 0
		and #world.plants == 0)
	-- 场上暂时无僵尸且无阳光余额时，仍允许空中的掉落结算。
	table.remove(world.zombies)
	for _ = 1, 60 do
		world:tick(1 / 60)
	end
	check("自动拾取 " .. count .. " 枚普通阳光", world.sun == 25 * count
		and world.stats.sun == 25 * count and #world.suns == 0
		and world.state == (count > 0 and "playing" or "lost"))
end

do
	local world = world_for({ mode = "iz" })
	world:place_preplant({ id = "PeaShooter", col = 2, row = 1 })
	world:place_preplant({ id = "SunFlower", col = 4, row = 1 })
	local mine = world:place_preplant({ id = "PotatoMine", col = 3, row = 1 })
	mine.armed = true
	local z = world:spawn_zombie("SuperCherryZombie", 1)
	z.x = mine.x
	world:tick(1 / 60)
	check("爆炸连锁同一帧移除多株后能继续运行", z.state == "die" and #world.plants == 0)
end

do
	-- 掉臂：本体严格低于三分之二、且二类护甲为空时触发一次。
	local w = world_for({ board = Board.of("Day") })
	local z = w:spawn_zombie("NormalZombie", 1)
	w:damage_lob_target({ kind = "cabbage", dmg = 90 }, z)
	check("本体恰为三分之二时不触发掉臂", z.hp == 180 and not z.lose_hand)
	w:damage_lob_target({ kind = "cabbage", dmg = 1 }, z)
	check("本体低于三分之二时触发掉臂", z.hp == 179 and z.lose_hand == true)
	z.hp = 270
	w:damage_lob_target({ kind = "cabbage", dmg = 1 }, z)
	check("掉臂只触发一次并保持标记", z.hp == 269 and z.lose_hand == true)

	local g = w:spawn_zombie("Gargantuar", 2)
	w:damage_lob_target({ kind = "cabbage", dmg = 1001 }, g)
	check("独立扣本体的巨人不触发掉臂", g.hp == 1999 and not g.lose_hand)

	local d = w:spawn_zombie("DoorZombie", 3)
	w:damage_lob_target({ kind = "cabbage", dmg = 100 }, d)
	check("二类护甲还在时本体低于三分之二也不掉臂",
		d.hp - d.armor_hp == 170 and d.armor2_hp > 0 and not d.lose_hand)
	d.armor2_hp, d.armor_hp, d.hp = 0, 0, 170
	w:damage_lob_target({ kind = "cabbage", dmg = 1 }, d)
	check("失去二类护甲后本体低于三分之二触发掉臂", d.hp == 169 and d.lose_hand == true)
end

if failures > 0 then
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
print("\nZOMBIES OK")
