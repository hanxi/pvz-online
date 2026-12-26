-- 战斗数值表（纯数据，禁止 require soluna，便于无头测试）。
--
-- 数值来源：
--   * 植物的 cost/cd/hp/dmg/interval/produce/tags、僵尸的 hp/armor/speedCells/
--     summonLevel/summonWeight 全部由 src/battle/units.lua 从 gen/data/units.lua 投影；
--   * 5 个 M1 时手调过的植物在这里覆盖视觉标定值（嘴管偏移、首发节奏、子弹族）。
-- gen/data/units.lua 缺失时（没跑 make data）退回到 M1 手写表，老关卡仍能跑。
local Units = require "src.battle.units"

-- 嘴管开口相对脚底中心的偏移（设计像素）。按 src/view/rig.lua 的绘制公式逐帧
-- 渲染 shoot clip、量出口中心后取均值；改 actors.lua 的 PLANT_HEIGHT 后需重量。
local TUNED_PLANTS = {
	PeaShooter = {
		cost = 100, cd = 7.5, hp = 300, dmg = 20, interval = 1.5,
		bullet = "pea", muzzle = { x = 40, y = -94 },
	},
	SunFlower = { cost = 50, cd = 7.5, hp = 300, sun = 25, interval = 24, first = 7 },
	SunShroom = { cost = 25, sun = 15, interval = 25, first = 4 },
	TwinFlower = { sun = 25, interval = 20, first = 7 },
	SunNut = { sun = 25, interval = 15, first = 15 },
	WallNut = { cost = 50, cd = 30, hp = 4000 },
	CherryBomb = { cost = 150, cd = 50, hp = 300, explode = 1800, fuse = 1.2 },
	PortalDoom = { fuse = 0.25 / 0.7, nocturnal = false },
	SnowPea = {
		cost = 175, cd = 7.5, hp = 300, dmg = 20, interval = 1.5,
		bullet = "snow", slow = 10, muzzle = { x = 36, y = -87 },
	},
}

local FALLBACK_ZOMBIES = {
	NormalZombie = { hp = 270, speed = 28, dps = 100 },
	ConeZombie = { hp = 640, speed = 28, dps = 100 },
	FlagZombie = { hp = 270, speed = 32, dps = 100 },
}

local Rules = {}
Rules.grave_rise = { duration = 3 / 3.5, depth_in_rows = 3 / 1.56 }
Rules.bungi_grab_time = 41 / 60
Rules.bungi_drop_speed = 12 * 0.9
Rules.umbrella_block_time = 45 / 60
Rules.umbrella_relay_time = 52 / 60
Rules.zombie_knockback_right_margin = 1.8
Rules.umbrella_rebound = {
	kinds = { MelonUmbrella = true, RedEmeraldUmbrella = true },
	cherry_damage = 1000, cherry_cost = 200, lob_cherry_cost = 100,
}
Rules.umbrella_push = {
	cooldown = 1, radius = 2, height = 0.5,
	push = 2, pot_push = 3,
	self_cost = { one = 100, group = 150, crowd = 250 },
	kinds = {
		NutUmbrella = { damage = 40 },
		CornUmbrella = { damage = 40, butter = 2, pot_butter = 4 },
		CabbageUmbrella = { damage = 0 },
		MelonUmbrella = { group_limit = 5 },
	},
}
-- 三种投手共用横向外缘。撑杆还要按主框和副框各自的高度检查接触。
local pult_bounds = { -0.465300, 0.382392, second = { 0.1373365, 0.4172251, 0.4901108, 1.0131398 } }
Rules.pole_vault = {
	kinds = { PolevaulterZombie = true, DancerPolZombie = true, DancePolZombie2 = true,
		PolFootballZombie = true, PortalPolevaulter = true },
	rate = 2, check_at = 2, end_at = 3.5, root_scale = 1.25,
	-- 动作 5984、5976 的根节点横移曲线，时间按片段秒数。
	root_cubic = 0.085196525, root_quadratic = -0.447281718,
	-- 两次查询框均高 2。起跳相对 Shadow 向前偏 0.7、向上偏 1。
	start_offset = 0.7, start_height = 1, half_height = 1,
	start_half_width = 0.35, block_half_width = 0.5,
	block_offset = 0.5, partner_offset = 1.5,
	-- CoachPaper.ZombieUpdate / AddCoachPush：同行教练给跳跃中的撑杆保留最大左推速度。
	coach_push = { normal = 0.5, angry = 1.125 },
	portal = { at = 1.5, x_offsets = { 0, -1, -2, 1 } },
	football = {
		end_at = 3.25, root_scale = 1.2,
		-- 片段 5901 的局部横移和切线。最后的根位移关键帧早于落地事件。
		root = {
			{ 0, 0, 0 }, { 45 / 60, -0.006666660, -0.03018865 },
			{ 53 / 60, -0.074166775, -0.45999908 }, { 1, -0.121666431, -0.10178498 },
			{ 165 / 60, -1.505833625, -0.86879910 }, { 185 / 60, -1.958333254, 0 },
		},
	},
	-- 同行植物预制体碰撞框相对 Shadow 的水平边界。
	plant_bounds = {
		WallNut = { -0.532188, 0.521442 }, GarlicNut = { -0.541188, 0.512442 },
		TallNut = { -0.722055, 0.520124 }, TallNutFootball = { -0.653055, 0.589124 },
		Pumpkin = { -0.686255, 0.697383 }, SunFlower = { -0.601247, 0.495332 },
		PeaShooter = { -0.539556, 0.505269 }, SmallPuff = { -0.441508, 0.480046 },
		PotatoMine = { -0.588315, 0.536490 }, Squash = { -0.609116, 0.560751 },
		TorchWood = { -0.540836, 0.541948 },
		Pot = { -0.557266, 0.546792 }, LilyPad = { -0.611013, 0.634751 },
		Cabbagepult = pult_bounds, Melonpult = pult_bounds, WinterMelon = pult_bounds,
	},
}
Rules.pogo = {
	cycle = 1, block_at = 0.25, half_width = 0.5, block_offset = 0.5,
	-- 原版允许在绝对横坐标 1.5 到末列中心左侧 0.15 之间开始蓄力。
	charge_min_x = 1.5, charge_end_margin = 0.15,
}
Rules.throw_lob = {
	plant_aim_height = 0.75,
	ground_height = 0.5,
	gravity = 9.81 * 1.5,
	corn_hits = 3,
	corn_bounce_speed = 0.5,
	-- 4.1 BoxCollider2D 的中心与尺寸乘以各预制体根节点缩放，单位为 Unity。
	canopy = { 0.521714 * 0.27, 1.814109 * 0.27, 2.194058 * 0.27, 4.628218 * 0.27 },
	cabbage = { -0.012087 * 0.4, -0.071178 * 0.4, 2.017507 * 0.4, 1.313487 * 0.4 },
	melon = { -0.003484 * 0.4, -0.075479 * 0.4, 2.223972 * 0.4, 1.700608 * 0.4 },
	corn = { -0.012087 * 0.4, -0.022979 * 0.4, 1.690100 * 0.4, 1.121360 * 0.4 },
	kernel = { -0.012087 * 0.4, -0.022979 * 0.4, 1.258660 * 0.4, 0.512324 * 0.4 },
	portal_corn = { -0.0120871 * 0.4, -0.0229789 * 0.4, 1.078799 * 0.4, 1.121360 * 0.4 },
}

do
	-- 预制体的碰撞框中心相对 Shadow 的 X、Y 以及宽、高，按根节点缩放换算为 Unity 单位。
	local jackbox = { -0.168449, 0.876834, 1.068899, 1.986607 }
	local cone = { -0.101565, 0.865342, 0.840627, 1.973542 }
	local catapult = { 0.284052, 0.860039, 1.391212, 1.913114 }
	local normal = { -0.099717, 0.865342, 0.807934, 1.973542 }
	local pogo = { -0.132390, 0.880320, 1.114093, 1.938803 }
	local paper = { -0.216831, 0.808253, 0.907089, 1.827068 }
	local polevaulter = { -0.123321, 0.907415, 0.646434, 1.932230 }
	local driver = { 0.463032, 0.716994, 2.552187, 1.908928 }
	local mini = { -0.003314, 0.444828, 0.858219, 1.182546 }
	local football = { -0.008033, 0.976009, 1.088926, 2.088597 }
	local gargantuar = { 0.170608, 0.909907, 1.418722, 2.069985 }
	Rules.throw_lob.shadow_boxes = {
		BalloonZombie = { -0.159149, 1.321464, 0.916126, 2.467024 },
		BlackFootball = football,
		BucketNutZombie = normal,
		BucketZombie = { -0.102064, 0.837428, 0.779241, 1.909879 },
		BucketZombieDuck = { -0.335159, 0.841844, 0.631725, 1.816154 },
		BungiZombie = { 0.000000, 0.949426, 1.868099, 1.787821 },
		CatapultZombie = catapult,
		CherryCatapultZombie = catapult,
		CherryNutZombie = normal,
		CherryPaperZombie = paper,
		CherryPaperZ95 = paper,
		ConeZombie = cone,
		ConeZombieDuck = { -0.346697, 0.841844, 0.654802, 1.816154 },
		DollDiamond = cone,
		DollGold = cone,
		DollSilver = cone,
		Dolphinrider = { -0.143818, 0.776853, 0.462034, 1.896934 },
		DoorZombie = normal,
		DriverZombie = driver,
		DrownZombie = polevaulter,
		SnowDrownZombie = polevaulter,
		ElitePaperZombie = paper,
		FlagZombie = normal,
		FootballZombie = football,
		Gargantuar = gargantuar,
		ImpZombie = { -0.013412, 0.546561, 0.749585, 1.264667 },
		IronBalloonZombie = { -0.159149, 1.304237, 0.916126, 2.432569 },
		IronGargantuar = { 0.065880, 0.979156, 1.768020, 2.328669 },
		IronPeaZombie = normal,
		JackboxZombie = jackbox,
		JacksonDriver = driver,
		JacksonZombie = { -0.020921, 0.864827, 0.644207, 1.882553 },
		LadderZombie = { -0.299927, 0.906748, 1.019234, 1.894902 },
		MachineNutZombie = { 0.000000, 0.625000, 1.069570, 1.467382 },
		MiniSandMonster = mini,
		MiniSnowMonster = mini,
		MinerZombie = { -0.008745, 0.878090, 0.599950, 2.000776 },
		NormalZombie = normal,
		PaperZombie = paper,
		PeaShooterZombie = normal,
		PogoZombie = pogo,
		PolFootballZombie = { -0.008033, 0.976009, 1.088926, 2.088597 },
		PolevaulterZombie = polevaulter,
		PortalPolevaulter = polevaulter,
		RedGargantuar = gargantuar,
		SnowDolphinrider = { -0.143818, 0.854123, 0.462034, 1.900272 },
		SuperDriver = driver,
		SuperJackboxZombie = jackbox,
		SuperPogoZombie = pogo,
		TallIceNutZombie = normal,
		TallNutFootballZombie = football,
		ZombieDuck = { -0.360671, 0.837354, 0.682750, 1.825132 },
	}
end
local super_cherry_box = {
	width = 2.13 * 0.25, height = 3.013503 * 0.25, offset_y = -0.566752 * 0.25,
}
Rules.basketball = {
	flight = 2, reflect_wait = 0.05, gravity = 9.81 * 1.5,
	-- 两种投篮车使用同一个 shoot 挂点。弹体比解算初速用的挂点高 1 单位。
	muzzle_x = (3.22 + 0.07) * 0.33, muzzle_y = (5.98 - 0.34) * 0.33,
	spawn_lift = 1, aim_height = 0.75, ground_height = 0.5,
	-- 碰撞框尺寸和中心偏移按预制体根节点缩放。
	boxes = {
		basketball = {
			width = 2.017507 * 0.4, height = 1.313487 * 0.4,
			offset_x = -0.0120871 * 0.4, offset_y = -0.0711782 * 0.4,
		},
		cherry_basketball = super_cherry_box,
	},
}
Rules.cherry_impact = {
	radius = 1.5, heal = 200, plant_damage = 1000, zombie_damage = 300,
	plant_hit_dx = -0.5, plant_hit_dy = -0.2, box = super_cherry_box,
}
-- 预制体植物碰撞框的中心相对 Shadow，偏移和大小均为 Unity 单位。
Rules.plant_shadow_boxes = {
	Pot = { -0.00524, 0.27455, 1.10406, 1.00365 },
	WallNut = { -0.00537, 0.52661, 1.05363, 1.22217 },
	TallNut = { -0.11472, 0.46767, 1.21467, 1.23530 },
	Bamboo = { 0.05252, 0.43908, 0.93009, 1.09816 },
	CaltropNut = { -0.03537, 0.53561, 1.05363, 1.22217 },
	ObsidianWallNut = { -0.07737, 0.49057, 1.05363, 1.23345 },
	Pumpkin = { 0, 0.09069, 1.37251, 0.67222 },
	CaltropPumpkin = { 0, -0.13071, 1.37251, 0.67222 },
	SpikeRock = { -0.00270, 0.25745, 1.28980, 1.23221 },
	IceSpikeRock = { -0.00270, 0.25745, 1.28980, 1.23221 },
	PeaShooter = { -0.02534, 0.37683, 1.02843, 1.00446 },
	SunFlower = { -0.08704, 0.42318, 1.02842, 1.07421 },
	TwinFlower = { -0.03096, 0.47212, 1.12794, 1.21344 },
	Umbrellaleaf = { 0.02365, 0.46954, 1.16855, 1.20908 },
	NutUmbrella = { 0.00527, 0.49171, 1.29839, 1.34343 },
	RedEmeraldUmbrella = { 0.02365, 0.675, 1.16855, 1.62 },
	BloverUmbrella = { -0.067177, 1.202434, 0.930542, 0.602571 },
	Cabbagepult = { -0.04946, 0.25978, 0.83168, 0.76230 },
	Cornpult = { -0.03781, 0.41872, 0.95005, 1.09276 },
	IceShroom = { -0.01318, 0.44233, 1.27276, 1.13793 },
	Jalapeno = { -0.02667, 0.47099, 0.66666, 1.20664 },
	Garlic = { -0.01693, 0.32375, 0.82466, 0.87854 },
	CherryNut = { 0.00330, 0.55348, 1.06005, 1.24900 },
	CherryUmbrella = { 0.05982, 0.46418, 1.27957, 1.15141 },
}
do
	local boxes = Rules.plant_shadow_boxes
	boxes.CherryPot, boxes.GoldPot = boxes.Pot, boxes.Pot
	boxes.CherryPumpkin, boxes["MachineNut-3"] = boxes.Pumpkin, boxes.WallNut
	boxes.Melonpult, boxes.WinterMelon = boxes.Cabbagepult, boxes.Cabbagepult
	boxes.CabbageUmbrella = boxes.Umbrellaleaf
	boxes.CornUmbrella = boxes.Umbrellaleaf
	boxes.MelonUmbrella = boxes.Umbrellaleaf
end
Rules.zombie_physics_step = 0.02
Rules.headless_damage_divisor = 270
-- 这些预制体的 BodyTakeDamage 独立扣本体，不进入 Zombie 的掉头与濒死扣血分支。
Rules.zombie_independent_body_damage = {
	BlueGargantuar = true, BoatImp = true, BungiZombie = true, CatapultZombie = true,
	CherryCatapultZombie = true, ChickenImp = true, DriverZombie = true, DrownGargantuar = true,
	ElephantZombie = true, Gargantuar = true, GoldBungiZombie = true, GreenGargantuar = true,
	IronGargantuar = true, IronRedGargantuar = true, JacksonDriver = true, KirovZombie = true, LandSubmarine = true,
	LevatationZombie = true, MachineNutZombie = true, MiniSandMonster = true, MiniSnowMonster = true,
	PenguinZombie = true, RandomGargantuar = true, RedGargantuar = true, RedZombieLoonNut = true,
	SnowMonsterZombie = true, SubmarineZombie = true, SuperDriver = true, SuperGargantuar = true,
	SuperHorse = true, SuperPenguinZombie = true, SuperSnowMonsterZombie = true,
	UltiWaterGargantuar = true, YellowGargantuar = true, ZombieBoss2 = true, ZombieLoonNut = true,
}
-- 这些射手在准备射击或出弹时检查 beforeDying。植物僵尸标签还包括其他攻击类型。
Rules.zombie_shooting_needs_head = {
	CherryPaperZombie = true, CherryShooterZombie = true, DolphinPeaZombie = true,
	GatlingFootballZombie = true, GatlingPeaZombie = true, IronBalloonZombie2 = true,
	IronPeaDoorZombie = true, IronPeaZombie = true, PeaShooterZombie = true,
	ProtalZombie = true, SnowGatlingPeaZombie = true,
}
do
	-- 片段第 40 帧出弹。普通豌豆的播放速率为 2，樱桃读报为 3。
	local pea = {
		release = 20 / 60, first_min = 0.5, first_max = 1.5,
		-- 两种射手共用普通和镜像发射位置。纵向用实战弹道换算到棋盘碰撞坐标。
		muzzle_x = 0.7268, muzzle_y = 1.15, right_extra = 0.4,
	}
	-- 两种机枪共用片段 5625。第四发可能在退出混合时离手。
	local gatling = {
		events = { 20 / 60, 30 / 60, 40 / 60, 50 / 60 },
		first_min = 0.5, first_max = 1.5, exit_at = 0.75, blend = 0.25,
		muzzle_x = 0.81518, muzzle_y = 1.28697, right_extra = 0.4,
	}
	Rules.zombie_shoot_timing = {
		PeaShooterZombie = pea, IronPeaZombie = pea,
		GatlingPeaZombie = gatling, SnowGatlingPeaZombie = gatling,
		IronPeaDoorZombie = {
			first_min = 0.5, release = 0.5, trigger_blend = 0.25,
			muzzle_x = (1.21 + 1.57) * 0.31 + 0.4, muzzle_y = (8.67 - 4.38) * 0.31,
		},
		ProtalZombie = {
			first_min = 0.5, first_max = 1.5, release = 0.25,
			muzzle_x = (1.15 + 1.57) * 0.31, muzzle_y = (6.65 - 4.38) * 0.31,
		},
		CherryPaperZombie = { release = 40 / (60 * 3) },
	}
end
Rules.chrono_zombie = {
	summon_every = 4, summons = { "NormalZombie", "ConeZombie", "BucketZombie", "DoorZombie" },
}
Rules.portal_pea = {
	portal_duration = 1.5, damage_per_second = 30, leader_damage = 100,
	width = 0.7744342 * 0.5, height = 0.7980661 * 0.5,
}
Rules.portal_doom = {
	radius = 5, height = 0.5, duration = 4, elapsed = 108,
}
Rules.charred_hp_scale = { [4] = 0.7, [5] = 0.4 }
Rules.portal_melon = { release = 20 / 60, shoot_exit = 62 / 60, transfers = 4, pot_transfers = 7 }
Rules.portal_corn = {
	release = 24 / 60, shoot_exit = 62 / 60, flight = 1, butter_bonus = 20,
	muzzle_x = 1.408033, muzzle_y = 1.340222,
	blast_at = 2.5, blast_radius = 2, hit_height = 0.3, portal_elapsed = 30,
	slow_half_width = 1.5, slow_half_height = 1, min_speed = 0.33,
}
Rules.portal_nut = { sample = 0.1, history = 3, invincible = 3 }
Rules.chomper = {
	width = 2, height = 2, center_height = 1,
	bite_at = 39 / 60, bite_end = 1, chew_at = 51 / 60, damage = 40, digest = 30,
	chew_loop = 70 / 60, chew_exit = 0.75 * 70 / 60, swallow = 125 / (60 * 0.8),
}
Rules.catapult = {
	puncture_delay = 2,
	puncture_rate = { CatapultZombie = 1.5, CherryCatapultZombie = 1 },
	-- 控制器 6928/6929 的发射事件、动作出口和爆破片段长度。
	release = 64 / 60, shoot_exit = 106 / 60, rest_exit = 105 / 60, cherry_loop = 121 / 60,
	-- 转红后两段 0.25 秒过渡期间，车身在实机中共移动约四分之一格。
	cherry_blend = 15 / 60, cherry_step_speed = 0.5,
	-- CataUpdate 在僵尸右边界外推量 2.35 单位的基础上回退 2 单位。
	start_offset = 0.35 / 1.35,
}
Rules.threepeater = {
	release = 0.5 / 1.1, extra = 0.2, shoot_exit = 0.75 / 1.1,
	-- 4920 的出弹事件采样 Shoot，相对 Shadow 换算到 Unity 单位。
	muzzle_x = 0.27692, muzzle_y = 0.62123, straight_offset = 0.1,
	extra_x = 0.35278, extra_y = 0.62503, side_height = 1,
}
do
	-- 等到动画回调时才出弹。片段事件已按常速播放倍率换算为逻辑帧。
	local single = { 20 }
	local split = { 20, 30 }
	Rules.pea_shot_frames = {
		PeaShooter = single, SnowPea = single, SnowPeaShooter = single, PeaSunflower = single, IronPea = single,
		PortalPea = single,
		DoubleShooter = { 16, 32 }, SplitPea = split, CherrySplit = split, GatlingPea = { 20, 30, 40, 50 },
	}
end

do
	local air_speed = 0.9
	Rules.lantern_cactus = {
		ground_release = 19 / 60, ground_clip = 30 / 60,
		air_release = 16 / (60 * air_speed), air_second = 30 / (60 * air_speed),
		air_clip = 43 / (60 * air_speed), air_speed = air_speed,
	}
end
-- Shoot 相对 Shadow 的位置随预制体缩放，单位为 Unity。
Rules.cabbage = { release = 19 / 60, shoot_exit = 62 / 60, muzzle_x = -0.1617, muzzle_y = 1.2408 }
Rules.melon = { release = 20 / 60, shoot_exit = 62 / 60, muzzle_x = 0.2013, muzzle_y = 1.6071 }
Rules.thrower_vision_cells = 2.35 / 1.35
Rules.corn = { release = 20 / 60, shoot_exit = 62 / 60, muzzle_x = 0.2211, muzzle_y = 1.6401 }
Rules.throwers = {
	Cabbagepult = Rules.cabbage, SilverCabbage = Rules.cabbage, GoldCabbage = Rules.cabbage,
	Cornpult = Rules.corn, SilverCorn = Rules.corn, GoldCorn = Rules.corn, PortalCorn = Rules.portal_corn,
	Melonpult = Rules.melon, WinterMelon = Rules.melon, PortalMelon = Rules.portal_melon,
}
Rules.gold_casts = {
	GoldCabbage = { anim = "supershoot", release = { 19 / 60 }, duration = 1 },
	GoldCorn = { anim = "shoot3", release = { 39 / 60, 48 / 60, 57 / 60, 66 / 60 }, duration = 81 / 60 },
}
Rules.gold_cabbage = { flight = 1.5, muzzle_x = -0.1617, muzzle_y = 1.2408, execution = 300 }
Rules.gold_bomb = { damage = 450, flight = 1.5, muzzle_x = 0.0264, muzzle_y = 0.9702 }
Rules.throwing_gargantuars = { Gargantuar = true, RedGargantuar = true }
Rules.armored_giant = {
	-- 控制器 6947 的移速、砸击和投掷分别按 0.2、0.9、1.2 倍速播放。
	walk_cells = 4.6055555 * 0.5 * 0.2 / (223 / 60) / 1.35,
	smash_hit = 110 / (60 * 0.9), smash_exit = 155 / (60 * 0.9), smash_length = 170 / (60 * 0.9),
	throw_release = 135 / (60 * 1.2), throw_exit = 155 / (60 * 1.2),
	ball_x = -3.33, ball_height = 4.39, ball_vx = -3, ball_vy = 2, ball_gravity = 10,
	ball_ground_height = 0.5, max_execution_damage = 5000,
}
Rules.mine = {
	prepare_min = 14, prepare_max = 16, rise_time = 50 / 60,
	arm_rate = { PotatoMine = 1, PeaMine = 2 },
	blast_radius = 1,
	-- 两个触雷框均相对 Shadow，乘过预制体根节点的 0.25 缩放。
	trigger_boxes = {
		PotatoMine = { -0.025912, 0.315831, 1.124806, 0.793057 },
		PeaMine = { 0.003064, 0.443146, 1.087526, 1.036195 },
	},
}
Rules.ice_road = {
	fade = 30, start_x = 10, roof_min_x = 1.5,
	-- 行驶时的车尾挂点和前轮相对 Shadow 的偏移，已乘预制体根缩放 0.25。
	driver_offset = (3.729 + 0.85) * 0.25,
	sled_offset = (-3.092 + 0.85) * 0.25,
}
Rules.half_health_puncture = { SuperDriver = true, JacksonDriver = true }
Rules.driver_puncture_delay = 2
Rules.jackson_driver_summons = {
	{ kind = "DriverZombie", offset = -1 },
	{ kind = "SuperDriver", offset = 1 },
	{ kind = "JacksonZombie", offset = 0 },
}
Rules.spike_attack_query = { 0, 0.5, 1, 2 }
Rules.elemental_caltrop_damage_query = { 0, 0, 1, 1 }
do
	-- 攻击事件用片段时间，地刺王的攻击状态以 1.2 倍速播放。
	local caltrop = {
		trigger = { -0.044824, -0.049431, 0.899850, 0.492080 },
		rate = 1, duration = 0.75 * 42 / 60 + 0.25, hits = { 20 / 60 },
	}
	local rock = {
		trigger = { 0.023699, -0.124066, 0.718719, 0.526759 },
		rate = 1.2, duration = 56 / 60, hits = { 20 / 60, 42 / 60 },
	}
	Rules.spike_attacks = {
		Caltrop = caltrop, IceCaltrop = caltrop, JalaSpike = caltrop,
		SpikeRock = rock, FireSpikeRock = rock, IceSpikeRock = rock,
		ThreeSpike = {
			trigger = { (-0.657309 + 0.25) * 0.4, (0.671003 - 0.66) * 0.4, 2.314618 * 0.4, 1.301267 * 0.4 },
			rate = 1, duration = 1, hits = { 0.5 },
		},
	}
end
Rules.three_spike = {
	interval_variance = 0.1, release = 0.5, duration = 1, edge_delay = 0.2,
	-- Shoot 相对 Shadow 的坐标，另计常规出弹时向前加 0.1。
	muzzle = { (1.436 + 0.25) * 0.4, (0.814 - 0.66) * 0.4 },
	box = { 0.712857 * 0.3, 1.64952 * 0.3, 2.094153 * 0.3, 1.182359 * 0.3 },
	vehicle_percent = 30,
	vehicles = {
		DriverZombie = true, SuperDriver = true, JacksonDriver = true,
		CatapultZombie = true, CherryCatapultZombie = true,
	},
}
Rules.spike_shell_damage = 500
-- 冒险数值来自配表，美术缺失时沿用当前项目中已装载的同类骨架。
Rules.plant_art_fallback = { CaltropPumpkin = "Pumpkin", IceSpikeRock = "SpikeRock" }
Rules.snorkel_bites = { 40 / 60, 90 / 60 }
Rules.snorkel_body = {
	-- 预制体 67382 和游泳、啃咬片段只改变框的纵向尺寸与偏移。
	x = 0.028116, width = 0.714781,
	rest = { 0.196902, 0.631271 },
	swim = { 0.204244, 0.645956 },
	eat = { 0.468565, 1.174598 },
	rise_blend = 0.25, dive_blend = 0.48648548,
}
Rules.trident = {
	release = 41 / 60, throw_duration = 1, aim_time = 1.5, aim_height = 0.5, lifetime = 3,
	aimed_gravity = 9.81 * 1.5, free_gravity = 10, free_vx = -10, free_vy = 5,
	-- 第 41 帧 Shoot 相对 Shadow 的坐标，以及乘根节点缩放后的弹体碰撞框。
	muzzle_x = -1.41559, muzzle_y = 2.84309,
	box_x = 0.84519, box_y = 0.10191, half_width = 1.61825 / 2, half_height = 1.02215 / 2,
}
Rules.trident_zombies = { DrownZombie = true, SnowDrownZombie = true }
Rules.snow_trident = {
	-- 第 41 帧的雪叉挂点在另一根骨骼上，弹体也有自己的碰撞框。
	muzzle_x = -1.54905, muzzle_y = 2.90008,
	box_x = 0.32173, box_y = 0.02555, half_width = 0.58334 / 2, half_height = 0.40965 / 2,
}
Rules.cannon_flight = {
	-- 射击第 104 帧的炮口挂点相对 Shadow，以及 AnimShoot 加的高度。
	muzzle_x = (-1.87 + 1.71) * 0.3, muzzle_y = (12.29 - 0.78) * 0.3 + 0.24,
	ascent_steps = 50, ascent_per_row = 2, descent_per_row = 3,
	tip_offset = 3.24 * 0.8427750468 * 0.4,
}
Rules.iz_cannon_first_load = 5
Rules.cannon_blast = { radius = 2, row_gap = 1 }
Rules.plant_ice = {
	hp = 2000, box = { 0.00063, 0.51460, 1.05363, 1.23205 },
	hostile_break = { "SnowBucketZombie", "IceZombie", "IceZombie", "IceZombie" },
	blasts = {
		CherryBomb = { radius = 2, height = 0.5, row_gap = 1 },
		DoomShroom = { radius = 5, height = 0.5, offset_x = -0.3 },
		PortalDoom = Rules.portal_doom,
		IceDoom = {},
		Jalapeno = { row_gap = 0 },
		cannon = { radius = Rules.cannon_blast.radius },
	},
	-- SnowSources 融合树在当前配表中的后代单独标记，普通冰系并不进入该集合。
	snow_fusions = {
		LotusSpruce = true, SuperFurnace = true, SuperSpruce = true, WaterBallista = true, WaterSpruce = true,
	},
}
Rules.furnace = {
	melt_interval = 3, melt_fraction = 0.25, sun_per_melt = 25, disable_time_scale = 0.25,
	melt_range = { PineFurnace = 0, SuperFurnace = 1 },
	heal_interval = 15, heal_release = 17 / 60, heal_landing = 0.94, heal_amount = 50,
}
Rules.lotus_spruce = {
	charge_interval = 10, wake_charge = 5, heal_interval = 1, heal_amount = 50,
	-- 控制器 6707 的 recover 片段第 90 帧触发，枪口相对 Shadow。
	release = 1.5, muzzle_x = 0.6516825, muzzle_y = 0.6856782, speed = 12,
	splash_radius = 2, cold_level = 1, cold_time = 15, freeze_time = 4,
}
Rules.snow_gun = {
	first = 0.5, interval = 5, release = 10 / 60, entry_margin = 1.75,
	-- 预制体 60929 的 Shoot 相对 Shadow，出弹时使用 shoot 第十帧的武器位置。
	search_x = -1.84625, muzzle_x = -1.4153054, muzzle_y = 1.973663,
	aim_height = 0.5, ground_height = 0.5, gravity = 9.81, damage_fraction = 0.4,
	box = { 0.59006286 * 1.1341388, 0.5450561 * 1.1341388, -0.02182585 * 1.1341388 },
	plant_freeze = 5, cold_level = 1, cold_time = 10, freeze_value = 20,
	-- 这些命中沿用普通的直击伤害，随后结束雪球的结算。
	direct_only = { CherryJalapeno = true, PuffChomper = true },
}
Rules.deep_cold_zombies = {
	TallIceNutZombie = true, SnowDrownZombie = true, SnowGunZombie = true,
	MiniSnowMonster = true, SnowGatlingPeaZombie = true,
}

Rules.mini_roll = {
	kinds = { MiniSnowMonster = true, MiniSandMonster = true },
	-- 共用走路片段：一秒的根位移约 2.071 Unity 单位，初始动画速度按 BoardConfig 抽样。
	speed = 7.07091 * 0.29289 / 1.35,
	speed_min = 1,
	speed_max = 1.4,
	pass_limit = 3,
	bamboo = { Bamboo = true, LotusBamboo = true, ShulkBamboo = true, ThornsBamboo = true,
		UltimateBamboo = true, WaterBamboo = true },
}
Rules.trident_giant = {
	-- 控制器 6942 的投掷以 1.2 倍速播放，砸击以 0.9 倍速播放。
	release = 125 / 60 / 1.2, exit = 172 / 60 * 0.91176468 / 1.2,
	smash_hit = 110 / 60 / 0.9, smash_exit = 172 / 60 * 0.91176468 / 0.9,
	smash_length = 172 / 60 / 0.9,
	-- 第 125 帧 Shoot 相对 Shadow 的位置，已乘根缩放 0.38。
	muzzle_x = 0.35720, muzzle_y = 0.71326, spread_x = 0.5, spread_y = 0.3,
	count = 4, min_speed = 12, max_speed = 14, vy = -1,
}
Rules.scholar = { roar = 115 / 60, bite_event = 65 / 60, bite_clip = 2, reading_rate = 2, angry_rate = 6 }
Rules.jackbox = {
	open = 65 / 60, anim_rate = 2,
	blast_height = 0.7, blast_radius = 2, blast_row_gap = 1,
	plant_damage = 1000000, zombie_damage = 1800,
}
Rules.balloon_fall = {
	rate = 0.8,
	duration = 75 / 60,
	iron_duration = 61 / 60 * 0.995901346206665 / 0.8,
}
Rules.miner = {
	-- 按 Animator 的归一化进入位置、退出位置和播放速率换算片段时间。
	rise = { clip = "landing", from = 0.02109479 * (163 / 60), to = 0.85796124 * (163 / 60), rate = 1.5 },
	surprise = { clip = "landing 1", from = 0.04421739 * (152 / 60), to = 0.72821850 * (152 / 60), rate = 1 },
	dizzy = { clip = "dizzy", from = 0, to = 0.84375 * (193 / 60), rate = 0.8 },
	barriers = { UltimatePotatoNut = true, IFVPumpkin = true, PickaxePumpkin = true },
}
Rules.whale = {
	splash = 75 / 60,
	turn = 115 / 60,
	travel_cells = 3.08,
	trigger_offset = 0.4,
	trigger_half_width = 0.35,
	plant_half_width = 0.25,
	-- 棋盘位移按起跳、落水和离开水花三段推进，骨架根节点仍由棋盘位置负责。
	travel = { { 0, 0 }, { 44 / 60, 0.5 }, { 75 / 60, 0.9 }, { 95 / 60, 1 } },
}
do
	-- 同组控制器的 PlayEatSound 回调共用片段节奏，并按出生时的 Speed 缩放。
	local land = { events = { 20 / 60, 66 / 60 }, length = 81 / 60, rate = 1, origin_speed = true }
	local water = { events = { 20 / 60, 58 / 60 }, length = 81 / 60, rate = 1, origin_speed = true }
	local pole = { events = { 59 / 60, 120 / 60 }, length = 135 / 60, rate = 1, origin_speed = true }
	local paper = { events = { 65 / 60 }, length = 2, rate = 2, angry_rate = 3, origin_speed = true }
	local football = { events = { 61 / 60, 149 / 60 }, length = 175 / 60, rate = 2, origin_speed = true }
	local jackbox = { events = { 44 / 60 }, length = 70 / 60, rate = 1.6, origin_speed = true }
	local pogo = { events = { 35 / 60, 92 / 60 }, length = 121 / 60, rate = 1.4, origin_speed = true }
	local ladder = { events = { 39 / 60 }, length = 1, rate = 1.2, origin_speed = true }
	local balloon = { events = { 29 / 60, 69 / 60 }, length = 81 / 60, rate = 1, origin_speed = true }
	Rules.zombie_bite_clips = {
		NormalZombie = land, FlagZombie = land, ConeZombie = land, BucketZombie = land,
		IceZombie = land, SnowBucketZombie = land, PeaShooterZombie = land, IronPeaZombie = land, IronPeaDoorZombie = land,
		GatlingPeaZombie = land, SnowGatlingPeaZombie = land, ProtalZombie = land,
		ZombieDuck = water, ConeZombieDuck = water, BucketZombieDuck = water,
		PolevaulterZombie = pole, DancerPolZombie = pole, DancePolZombie2 = pole, PortalPolevaulter = pole,
		PolFootballZombie = { events = football.events, length = 176 / 60, rate = 2, origin_speed = true },
		DrownZombie = pole, SnowDrownZombie = pole,
		DoorZombie = land, BucketNutZombie = land, CherryNutZombie = land,
		DollGold = land, DollSilver = land, DollDiamond = land,
		FootballZombie = football, TallNutFootballZombie = football, FlagFootball = football, BlackFootball = football,
		JackboxZombie = jackbox, SuperJackboxZombie = jackbox,
		PogoZombie = pogo, SuperPogoZombie = pogo,
		LadderZombie = ladder, SuperLadderZombie = ladder,
		BalloonZombie = balloon, IronBalloonZombie = balloon,
		MinerZombie = { events = { 55 / 60, 130 / 60 }, length = 162 / 60, rate = 1.8 },
		SnowDolphinrider = { events = { 75 / 60, 175 / 60 }, length = 205 / 60, rate = 1.5 },
		PaperZombie = paper, CherryPaperZombie = paper, BucketPaper = paper,
		CherryPaperZ95 = { events = { 65 / 60 }, length = 2, rate = 2, angry_rate = 6 },
	}
end
do
	-- 数值为满循环位移的比例。每个点依次记录片段帧、累计位移、出斜率和不同的入斜率。
	local slow = { frames = 115, rate = 0.4,
		{ 0, 0, 0.00508906 }, { 10, 0.05089056, 0.01017811 },
		{ 20, 0.21882953, 0.01488550 }, { 30, 0.34860050, 0.00998728 },
		{ 40, 0.41857508, 0.00229007 }, { 50, 0.43002545, 0 }, { 60, 0.43002545, 0 },
		{ 70, 0.61450379, 0.01876590 }, { 80, 0.80534359, 0.01374046 },
		{ 90, 0.88931298, 0.00973282 }, { 100, 1, 0 },
	}
	local fast = { frames = 115, rate = 0.5,
		{ 0, 0, 0.01249312 }, { 23, 0.28734178, 0.01113924 },
		{ 40, 0.44556958, 0 }, { 49, 0.42531643, 0 }, { 58, 0.44936709, 0.00565898 },
		{ 66, 0.55443038, 0.01645569 }, { 80, 0.81139239, 0.01437321 }, { 97, 1, 0, 0.01109457 },
	}
	local swim = { frames = 216, rate = 1,
		{ 0, 0, 0.00231321 }, { 22, 0.05089056, 0.00515515 },
		{ 43, 0.21882953, 0.00708833 }, { 64, 0.34860050, 0.00468012 },
		{ 86, 0.41857508, 0.00185057 }, { 108, 0.43002545, 0.00194780 },
		{ 129, 0.50090298, 0.00520534 }, { 150, 0.64864980, 0.00707901 },
		{ 172, 0.80534359, 0.00546962 }, { 194, 0.88931298, 0.00454380 }, { 215, 1, 0, 0.00527081 },
	}
	-- 平均格速保留用于整循环和投掷预判，陆地与游泳使用各自的位移曲线。
	local land_stride = { normal = slow, fast = fast }
	local common = { normal = 0.125557485, fast = 0.152657006, stride = land_stride }
	local duck = { normal = common.normal, swim = 0.167119336, stride = { swim = swim } }
	local newspaper = { normal = 0.125028250, angry = 0.309987394 }
	local football = { normal = 0.362667066 }
	local ladder = { normal = 0.282540658, disarmed = 0.094180226 }
	local pea = { normal = 0.152657006 }
	local pole = { normal = 0.303703602, unarmed = 0.079305571 }
	local pogo = { normal = 0.209222222, bounce = 0.8 / 1.35, crossing = 1.7 / 1.35 }
	local balloon = { normal = 0.099173568, airborne = 0.315555586 }
	local jackbox = { normal = 0.296296274 }
	Rules.zombie_fast_walk_threshold = 0x1.333334p0 -- 原版的单精度 1.2。
	Rules.zombie_difficulty_speed = { [4] = 0.1, [5] = 0.2 }
	Rules.zombie_walk = {
		NormalZombie = common, ConeZombie = common, DoorZombie = common,
		BucketZombie = { normal = 0.121507247, fast = 0.147732592, stride = land_stride },
		FlagZombie = { normal = 0.305314013 },
		ZombieDuck = duck, ConeZombieDuck = duck, BucketZombieDuck = duck,
		PeaShooterZombie = pea, IronPeaZombie = pea, IronPeaDoorZombie = pea,
		GatlingPeaZombie = pea, SnowGatlingPeaZombie = pea, ProtalZombie = pea,
		SnowBucketZombie = { normal = common.normal },
		PaperZombie = newspaper, BucketPaper = newspaper,
		CherryPaperZombie = { normal = 0.125028250, angry = 0.312570620 },
		FootballZombie = football, TallNutFootballZombie = football, FlagFootball = football,
		BlackFootball = { normal = 0.533333906 },
		LadderZombie = ladder, SuperLadderZombie = ladder,
		PolevaulterZombie = pole, DancePolZombie2 = pole, PortalPolevaulter = pole,
		PolFootballZombie = { normal = 0.362667066 },
		DancerPolZombie = { normal = pole.normal, unarmed = 0.088416669 },
		DrownZombie = pole, SnowDrownZombie = pole,
		PogoZombie = pogo, SuperPogoZombie = pogo,
		BalloonZombie = balloon, IronBalloonZombie = balloon,
		JackboxZombie = jackbox, SuperJackboxZombie = jackbox,
		KirovZombie = { normal = 0.1 / 1.35 },
	}
end
Rules.newspaper = { roar = 115 / 60, angry_speed = 2.5 }
Rules.newspaper_zombies = { PaperZombie = true, CherryPaperZombie = true, CherryPaperZ95 = true, BucketPaper = true }
Rules.bucket_paper = {
	initial_armor = 50, angry_armor = 100,
	-- PaperZombie 的子类，以及用独立脚本的樱桃读报与究极 Z 教授。
	recipients = {
		BucketPaper = true, PaperZombie = true, CoachPaper = true, DolphinPaper = true,
		ElitePaperZombie = true, DoomPaper = true, CherryPaperZ95 = true,
		CherryPaperZombie = true, UltimatePaperZombie = true,
	},
}
Rules.gatling_paper = {
	roar = 115 / 60, angry_speed = 10,
	-- 走路片段的横向根位移乘预制体缩放与播放速率，再按 2 秒片段和格宽换算。
	walk_cells = (1.12 + 2.12592578) * 0.26 * 0.4 / (2 * 1.35),
	-- 预制体的起手周期独立计时。射击层按片段时间触发四次，其中第四次落在淡出段。
	reload = 0.5, shoot_rate = 3, shoot_exit = 110 / 60 * 0.75,
	shots = { 40 / 60, 60 / 60, 80 / 60, 100 / 60 },
	muzzle_x = 0.653405, muzzle_y = 1.163947,
}
Rules.kirov = {
	reload = 110 / 60,
	anim_rate = 0.5,
	idle = 1,
	fall = 1,
	fall_acceleration = 1,
	bomb_offset_x = 0.01375,
	bomb_height = 0.9548,
	bomb_damage = 500,
	bomb_half_width = 0.75,
	trigger_half_width = 0.5,
	crash = 1,
	crash_damage = 1000,
	crash_radius = 2,
	interference = 10,
	cell_width = 1.35,
}
Rules.hammer = {
	windup = 7 / 60,
	cooldown = 60,
	radius = 0.5,
}
Rules.lava_beach = {
	count = 10, interval = 1, radius = 1, center_height = 0.5,
	pot_damage = 10, plant_damage = 50, zombie_damage = 50,
}
Rules.nut_pot_damage_scale = 0.8
-- 4.1 预制体 BoxCollider2D 乘根节点缩放。依次为中心 X、中心 Y、宽、高、骨架脚底 Y 和高度。
Rules.zombie_body_boxes = {
	NormalZombie = { 0.38698, 2.22314, 0.80793, 1.97354, 1.1401, 2.0021 },
	ConeZombie = { 0.38514, 2.22314, 0.84063, 1.97354, 1.1401, 2.3714 },
	DoorZombie = { 0.38698, 2.22314, 0.80793, 1.97354, 1.1401, 2.0021 },
	PaperZombie = { 0.04837, 0.99025, 0.90709, 1.82707, -0.0209, 2.0111 },
	BalloonZombie = { -0.04445, 1.14786, 0.91613, 2.46702, -0.3759, 2.5075 },
	BucketZombie = { 0.36894, 2.15143, 0.77924, 1.90988, 1.1033, 2.1572 },
	ZombieDuck = { 0.12603, 2.19515, 0.68275, 1.82513, 1.1401, 2.0021 },
	ConeZombieDuck = { 0.14000, 2.19964, 0.65480, 1.81615, 1.1401, 2.3689 },
}
Rules.red_heat = { radius = 1, center_above_foot = 0.7 }
-- 融合冒险的选卡会让这几种植物从零充能开始。
Rules.adventure_initial_cooldown = {
	EndoFlame = 50, TallNut = 50, GloomShroom = 30, SpikeRock = 50, CattailPlant = 50, CobCannon = 50,
}
-- 常规冒险选卡从 4.1 植物数值资产读取基础冷却。
Rules.adventure_card_cooldown = { TallNut = 50, Marigold = 7.5, SeaShroom = 7.5, Blover = 15 }
Rules.sun_sea_shroom = { growth = { 20, 40 }, suns = { 15, 25, 50 }, growth_clip = 62 / 60, release = 0.5 }
Rules.sun_shroom = { growth = 120, mature_sun = 25, release = 0.5 }
-- 4.1 动画控制器的退出时间及片段事件，均从当前片段开始计。
Rules.squash = {
	look = 1.5 * 5 / 6,
	takeoff = 0.55,
	pop = (70 / 60) * 0.875,
	hit = 20 / 60,
	finish = 1.5,
	search_offset = 0.5,
	search_half_extent = 1.5,
	hit_half_width = 0.5,
	hit_half_height = 1.5,
	jump_height = 1.75,
	nut_radius = 1,
	nut_takeoff = 0.5,
	nut_hit = 70 / 60,
	nut_finish = 100 / 60,
}
Rules.lawn_fusions = {
	PeaShooter = { PeaShooter = "DoubleShooter", SunFlower = "PeaSunflower",
		DoubleShooter = "SplitPea", SplitPea = "GatlingPea", PotatoMine = "PeaMine", WallNut = "PeaNut" },
	SunFlower = { PeaShooter = "PeaSunflower" },
	Marigold = { Marigold = "TwinMarigold" },
	SmallPuff = { SunFlower = "SunShroom" },
	DoubleShooter = { PeaShooter = "SplitPea", DoubleShooter = "GatlingPea" },
	SplitPea = { PeaShooter = "GatlingPea" },
	WallNut = { CherryBomb = "CherryNut", PotatoMine = "PotatoNut", PeaShooter = "PeaNut",
		Umbrellaleaf = "NutUmbrella" },
	Cabbagepult = { Umbrellaleaf = "CabbageUmbrella" },
	Melonpult = { Umbrellaleaf = "MelonUmbrella" },
	Umbrellaleaf = { WallNut = "NutUmbrella", Cabbagepult = "CabbageUmbrella", Melonpult = "MelonUmbrella" },
	CherryBomb = { WallNut = "CherryNut" },
	PotatoMine = { PeaShooter = "PeaMine", WallNut = "PotatoNut" },
	Caltrop = { IceShroom = "IceCaltrop", Jalapeno = "JalaSpike" },
	IceShroom = { Caltrop = "IceCaltrop" },
	Pumpkin = { Caltrop = "CaltropPumpkin" },
	SpikeRock = { IceShroom = "IceSpikeRock", Jalapeno = "FireSpikeRock" },
	IceCaltrop = { SpikeRock = "IceSpikeRock" },
	JalaSpike = { SpikeRock = "FireSpikeRock" },
	ThreePeater = { Jalapeno = "DarkThreePeater", TorchWood = "ThreeTorch" },
	Jalapeno = { ThreePeater = "DarkThreePeater" },
	TorchWood = { ThreePeater = "ThreeTorch" },
}
Rules.fertilizer_upgrades = {
	WallNut = "TallNut", FumeShroom = "GloomShroom", Caltrop = "SpikeRock",
	IceCaltrop = "IceSpikeRock", JalaSpike = "FireSpikeRock", DarkThreePeater = "ThreePeater",
}

if Units.rebuild() then
	-- 客户端 attackDamage 是啃咬伤害，豌豆另用图鉴记录的射击数值。
	Units.override(TUNED_PLANTS, {
		PeaShooterZombie = { shot_damage = 20, interval = 1.5 },
		IronPeaZombie = { shot_damage = 80, interval = 1.5 },
		IronPeaDoorZombie = { shot_damage = 80, interval = 1.5 },
		GatlingPeaZombie = { shot_damage = 20, interval = 1.5 },
		SnowGatlingPeaZombie = { shot_damage = 20, interval = 1.5 },
		ProtalZombie = { shot_damage = 20, interval = 1.5 },
		-- 读报的樱桃爆炸来自子弹，死亡时不执行樱桃坚果僵尸的爆炸。
		CherryPaperZombie = { shot_damage = 300, interval = 0.75, elite = true, cherry_bomb = false },
		CherryPaperZ95 = { shot_damage = 300, speedCells = Rules.gatling_paper.walk_cells, shooter = false, cherry_bomb = false },
	})
	Rules.plants = Units.plants
	Rules.zombies = Units.zombies
	for kind in pairs(Rules.spike_attacks) do
		local plant = Rules.plants[kind]
		if plant then plant.first = plant.interval end
	end
	Rules.unit = Units
	if Rules.plants.SmallPuff then
		Rules.plants.SmallPuff.range_cells = 10 / 3
	end
	for _, kind in ipairs({ "IceFumeShroom", "IceScaredyShroom" }) do
		local plant = Rules.plants[kind]
		if plant then
			-- 控制标签表示攻击附带寒冷，植株不会像寒冰菇一样引爆消耗。
			plant.effect, plant.fuse = nil, nil
		end
	end

	-- 挑战关的基础卡沿用经典版的 7.5、30、50 秒三档。
	-- 冒险里这些卡的融合版数值由 adventure_card_cooldown 提供。
	local CLASSIC_RECHARGE = {
		-- very slow 50s
		GatlingPea = 50,    -- 升级植物在原版是 very slow
		TwinFlower = 50,    -- 双子向日葵，升级植物
		GoldMagnet = 50,    -- 吸金磁，升级植物
		-- 原版模仿者的冷却与所模仿植物相同；本作没有实现模仿，
		-- 按 very slow 兜底，避免 300s 的客户端占位值。
		Imitater = 50,
		-- slow 30s
		TallNut = 30,       -- 与坚果同档（slow），原版明确写 identical recharge time
		SeaShroom = 30,     -- 免费但 slow
		Marigold = 30,      -- 挑战关采用经典档位
		-- fast 7.5s
		Blover = 7.5,       -- fast
		CoffeeBean = 7.5,   -- fast
	}
	for id, cd in pairs(CLASSIC_RECHARGE) do
		if Rules.plants[id] then
			Rules.plants[id].cd = cd
		end
	end
else
	Rules.plants = {}
	for id, def in pairs(TUNED_PLANTS) do
		local copy = {}
		for k, v in pairs(def) do
			copy[k] = v
		end
		copy.name = id
		copy.projectile = copy.bullet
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

-- 银卷心菜只出现在冒险教学和融合中，客户端配方关闭包不包含它。
if Rules.plants.Cabbagepult and not Rules.plants.SilverCabbage then
	local def = {}
	for key, value in pairs(Rules.plants.Cabbagepult) do
		def[key] = value
	end
	def.id, def.name, def.cost, def.dmg = "SilverCabbage", "银卷心菜投手", 125, 60
	Rules.plants.SilverCabbage = def
end

Rules.sky_sun_interval = 7.5
Rules.sky_sun_value = 25
Rules.sun_life = 12
-- 4.1 已核对的生产者。未生成数值表时也保留对应的产出基数。
Rules.adventure_sun_producers = {
	SunFlower = 25, TwinFlower = 20, SunNut = 15, PeaSunflower = 25,
	SunShroom = 25, SunSeaShroom = 15,
}
Rules.adventure_sun = {
	max_balance = 50000,
	first_col = 4,
	last_col = 9,
	spawn_height = 1,
	grid_width = 1.35,
	land_grid_height = 1.67,
	pool_roof_grid_height = 1.45,
	fly_rate = 5,
	shrink_distance = 1,
	shrink_rate = 3,
	scales = { [5] = 0.5, [15] = 0.75, [25] = 1.5, [50] = 2.5 },
	arrival_scale = 0.3,
}
Rules.adventure_coin = {
	max_balance = 99999,
	butter_values = { SilverCorn = 25, GoldCorn = 100 },
	base_scale = 1.7,
	small_scale = 1.7 * 0.75,
	gravity = 16,
	fly_speed = 300,
	slow_distance = 2,
	deceleration = 20,
	shrink_rate = 5,
	arrival_scale = 0.3,
}
Rules.endoflame = {
	charges = 6, radius = 0.75, height = 0.4, sun_value = 25,
	-- 产阳光使用预制体根坐标，索敌和掉落使用 Shadow。
	sun_x = 0.024, sun_y = 0.0696,
	fertilizer_life = 30,
}
-- CoinSun.Start / PositionUpdate 的抛体参数。冒险按 Unity 单位换算，旧关卡按格换算。
Rules.sun_pop_up = 4
Rules.sun_pop_gravity = 12
Rules.sun_pop_sway = 1.5
Rules.sun_pop_drop = 0.5
Rules.pea_speed = 320
-- Bullet.InitData 的 normalSpeed 为每秒 6 个 Unity 单位。
Rules.flat_pea_speed_cells = 6 / 1.35
-- Bullet.HitLandUpdate 在原版物理步内按坡面斜率增减剩余高度。
Rules.roof_pea = { height = 0.3, rise_per_unit = 0.22, physics_step = 0.02 }
Rules.star_flight = {
	kinds = { StarFruit = true, MagnetStar = true, IronStar = true, JackboxStar = true, PickaxeStar = true },
	-- 控制器 6728 以 1.1 倍速播放片段 4854，片段第 25 帧触发 AnimShoot。
	release = 25 / (60 * 1.1),
	speed = 6,
	-- 五种普通杨桃弹共用这个碰撞框，尺寸乘弹体根节点缩放。
	half_width = 0.32703882 * 1.7 / 2, half_height = 0.31575292 * 1.7 / 2,
	-- 相对 Shadow 的出膛坐标、飞行方向，竖直速度以屏幕向下为正。
	muzzles = {
		{ -0.144, 0.8032, 0, -1 }, { -0.144, -0.2752, 0, 1 },
		{ -0.5664, 0.3776, -1, 0 },
		{ 0.5536, 0.6112, math.sqrt(3) / 2, -0.5 },
		{ 0.5536, 0.0032, math.sqrt(3) / 2, 0.5 },
	},
	-- 索敌从 Shadow 上方发出射线，斜向射线用 (2, ±1)。
	search_height = 0.3,
	search = { { 2, -1 }, { 2, 1 }, { 0, -1 }, { 0, 1 }, { -1, 0 } },
}
-- 按预制体的防具枚举判定翻倍。铁桶坚果气球落地换甲后才属于这一类。
Rules.magnet_star_armor = {
	first = {
		BucketZombie = true, BucketZombieDuck = true, BucketPaper = true, IronPeaDoorZombie = true,
		FootballZombie = true, FlagFootball = true, WhiteFootball = true, YellowFootbal = true,
		PolFootballZombie = true, TallNutFootballZombie = true, BucketNutZombie = true, IronBalloonZombie = true,
	},
	second = { DoorZombie = true, IronPeaDoorZombie = true, LadderZombie = true, SuperLadderZombie = true },
}
-- 取预制体 34823、34821 的碰撞体尺寸和偏移，再乘根节点缩放。
Rules.iron_pea = {
	width = 1.140995 * 0.4, height = 2.852381 * 0.4,
	offset_x = -0.0120871 * 0.4, offset_y = -0.840625 * 0.4,
	knockback = 0.2,
}
Rules.zombie_snow_pea = {
	width = 0.32 * 1.5062028, height = 0.430962 * 1.5062028, offset_y = -0.080481 * 1.5062028,
	plant_freeze = 5, plant_freeze_roll = 10, freeze_value = 10, frozen_damage = 4,
}
local normal_zombie_pea = { width = 0.4, height = 0.4 }
Rules.zombie_peas = {
	PeaShooterZombie = normal_zombie_pea,
	GatlingPeaZombie = normal_zombie_pea,
	SnowGatlingPeaZombie = Rules.zombie_snow_pea,
	ProtalZombie = Rules.portal_pea,
	IronPeaZombie = Rules.iron_pea,
	IronPeaDoorZombie = Rules.iron_pea,
}
do
	-- 读取出弹事件时的 Shoot 和 Shoot2，坐标按预制体缩放并相对 Shadow。
	local front = { 1.8 * 0.23, (3.41 - 0.8) * 0.23 }
	Rules.flat_pea_muzzles = {
		PeaShooter = front, SnowPea = front, SnowPeaShooter = front, DoubleShooter = front,
		SplitPea = front, CherrySplit = front,
		GatlingPea = { (-0.221875 + 1.89 * 1.1875 + 0.01) * 0.23 + 0.1, (6.18 + 0.35 * 0.85 - 3.69) * 0.23 },
		PeaSunflower = { (2.454 - 0.01) * 0.23 + 0.1, (4.942 - 0.84) * 0.23 },
		IronPea = { front[1] + 0.1, front[2] },
		PortalPea = { (1.8 + 0.39 * 1.125) * 0.27, (3.41 + 0.09 * 0.8325 - 0.8) * 0.27 },
	}
	Rules.flat_pea_rear_muzzle = { (-0.14625 - 3.62 * 1.125) * 0.23, (3.102 + 0.37 * 0.8325 - 0.8) * 0.23 }
	-- BoxCollider2D 的宽、高和轴点偏移乘根缩放。
	local pea = { 0.4, 0.4, 0 }
	local iron = Rules.iron_pea
	local snow = Rules.zombie_snow_pea
	Rules.flat_pea_boxes = {
		pea = pea, firepea = pea, sun_pea = pea,
		portal_pea = { Rules.portal_pea.width, Rules.portal_pea.height, 0 },
		iron_pea = { iron.width, iron.height, iron.offset_y, iron.offset_x },
		snow = { snow.width, snow.height, snow.offset_y },
		cherry = { 2.13 * 0.2, 1.931210 * 0.2, -0.025605 * 0.2 },
		lotus_spruce = { 0.4316392, 0.405975, 0 },
	}
end
-- Board.SetBoundaries：左界 -10、首列中心 -4.8、列距 1.35 Unity 单位。
Rules.pea_rebound_left_cells = (10 - 4.8) / 1.35
Rules.mower = {
	parked_x = -6,
	speed = 5,
	exit_after_last_col = 2.35 + 2,
	breach_x = -10 + (0.5 + 1) * 1.7,
	midmap_breach_x = -4.6 - 3.56 + (0.5 + 1) * 1.7,
	-- 触发框 X 相对车根，Y 相对车轴，末项为车轴相对车根的 X。
	lawn = { -0.294070, 1.226699, 1.031855, 2.840652, 0.162 },
	pool = { 0.010753, 1.354864, 0.623615, 3.187029, 0.0215 },
	immune = {
		ZombieBoss = true, ZombieBoss2 = true, UltimateSnowZombie = true,
		HorseBoss = true, SummonedHorse = true, FootballBoss = true,
		JacksonDriverBoss = true, UltimateFootballDrownBoss = true,
	},
	never_starts = { BungiZombie = true, GoldBungiZombie = true },
	breach_immune = {
		HorseBoss = true, SummonedHorse = true, VoodooDollZombie = true,
		FootballBoss = true, UltimateFootballDrownBoss = true,
	},
}
Rules.wave_routes = {
	land_forms = {},
	first_row_aircraft = {
		KirovZombie = true, LevatationZombie = true, SuperKirov = true,
		SuperLevatation = true, MachineLevatation = true,
		Kirov_a = true, Kirov_b = true, Kirov_c = true,
	},
	first_row_heavy = {
		Gargantuar = true, RedGargantuar = true, IronGargantuar = true, IronRedGargantuar = true,
		SuperGargantuar = true, UltimateGargantuar = true, UltimateKirovZombie = true,
		ArmedGargantuar = true, UltimateGoldGargantuar = true,
	},
}
for kind, def in pairs(Rules.zombies) do
	if def.water_form then Rules.wave_routes.land_forms[def.water_form] = kind end
end
Rules.zombie_attack_range = 26
Rules.doll_next = { DollDiamond = "DollGold", DollGold = "DollSilver", DollSilver = "ConeZombie" }
Rules.magnet_fusions = {
	StarFruit = "MagnetStar",
	SeaShroom = "SeaMagnet",
	Cactus = "MagnetCactus",
	Plantern = "LaternMagnet",
	Blover = "MagnetBlover",
	Pumpkin = "MagnetPumpkin",
}
Rules.magnet_pumpkin = {
	kinds = { MagnetPumpkin = true, IronPumpkin = true, JackboxPumpkin = true, PickaxePumpkin = true },
	interval = 6, damage_per_plant = 20, height = 0.2, half_extent = 1.5,
	-- 这些敌人的类型本身就符合辐射条件，拆下装备后仍可命中。
	chassis = {
		SubmarineZombie = true, DriverZombie = true, SuperDriver = true,
		IronGargantuar = true, IronRedGargantuar = true, MachineNutZombie = true, IronPeaZombie = true,
	},
}
Rules.bucket_fusions = {
	PeaShooter = "IronPea",
	PeaPuff = "IronPuff",
	Squash = "IronSquash",
	WallNut = "IronNut",
	MagnetPumpkin = "IronPumpkin",
	MagnetStar = "IronStar",
	MagnetCorn = "IronCorn",
	MagnetCabbage = "IronCabbage",
	MagnetFume = "IronFume",
	MagnetDoom = "BucketDoom",
	MagnetMelon = "IronMelon",
}
Rules.bucket_drop_zombies = {
	BucketNutZombie = true, IronPeaZombie = true, IronPeaDoorZombie = true, IronBalloonZombie = true,
}
Rules.bucket_carriers = {
	BucketZombie = true, BucketZombieDuck = true, BucketPaper = true,
	BucketNutZombie = true, IronPeaZombie = true, IronPeaDoorZombie = true, IronBalloonZombie = true,
}
Rules.helmet_fusions = {
	GatlingPea = "HelmetGatling",
	TallNut = "TallNutFootball",
	IronFume = "HelmetFume",
	UltimatePortalSniper = "UltimateHelmetGatling",
}
Rules.portal_heart_carriers = { ProtalZombie = true, PortalPolevaulter = true }
Rules.portal_heart_fusions = {
	PeaShooter = "PortalPea", WallNut = "PortalNut",
	MagnetCorn = "PortalCorn", MagnetDoom = "PortalDoom", MagnetMelon = "PortalMelon",
	MagnetCabbage = "PortalCabbage", UltimateHelmetGatling = "UltimatePortalSniper",
}
Rules.equipment_fusions = {
	bucket = Rules.bucket_fusions,
	helmet = Rules.helmet_fusions,
	portal_heart = Rules.portal_heart_fusions,
	jackbox = { MagnetPumpkin = "JackboxPumpkin", MagnetStar = "JackboxStar" },
	pickaxe = { MagnetPumpkin = "PickaxePumpkin", MagnetStar = "PickaxeStar" },
}
Rules.helmet_carriers = { FootballZombie = true, TallNutFootballZombie = true }
Rules.lily_crops = {
	SunFlower = true, WallNut = true, FumeShroom = true, DoomShroom = true,
	Squash = true, ThreePeater = true, Jalapeno = true, TorchWood = true,
}
Rules.doom_pad_allowed = { DoomShroom = true, Curse_Peashooter = true, Curse_Sunflower = true, Curse_Pumpkin = true }
-- 睡莲自动种植时可使用的 4.1 载荷配方。其他已接入的融合走战斗的配方判定。
Rules.lily_fusions = {
	{ "SunFlower", "SunFlower", "TwinFlower" },
	{ "WallNut", "WallNut", "BigWallNut" },
	{ "SunFlower", "WallNut", "SunNut" },
	{ "SunFlower", "FumeShroom", "BigSunShroom" },
	{ "WallNut", "FumeShroom", "NutFume" },
	{ "SunFlower", "Squash", "SunSquash" },
	{ "WallNut", "Squash", "SquashNut" },
	{ "FumeShroom", "Squash", "FumeSquash" },
	{ "WallNut", "ThreePeater", "ThreeNut1" },
	{ "FumeShroom", "ThreePeater", "ThreeFume" },
	{ "Squash", "ThreePeater", "ThreeSquash" },
	{ "SunFlower", "Jalapeno", "SunJalapeno" },
	{ "WallNut", "Jalapeno", "FireNut" },
	{ "FumeShroom", "Jalapeno", "FireFume" },
	{ "Squash", "Jalapeno", "JalaSquash" },
	{ "ThreePeater", "Jalapeno", "DarkThreePeater" },
	{ "SunFlower", "TorchWood", "TorchSunflower" },
	{ "WallNut", "TorchWood", "NutTorch" },
	{ "FumeShroom", "TorchWood", "TorchFume" },
	{ "Squash", "TorchWood", "SquashTorch" },
	{ "ThreePeater", "TorchWood", "ThreeTorch" },
	{ "Jalapeno", "TorchWood", "JalaTorch" },
}
Rules.magnet_second_items = { DoorZombie = "door", IronPeaDoorZombie = "door", LadderZombie = "ladder" }
Rules.magnet_tool_items = { JackboxZombie = "jackbox", SuperJackboxZombie = "jackbox", MinerZombie = "pickaxe" }
Rules.zombie_gift = {
	land = "RandomPlusZombie",
	water = { "ZombieDuck", "ConeZombieDuck", "BucketZombieDuck" },
	contents = { "NormalZombie", "ConeZombie", "BucketZombie", "DoorZombie", "PaperZombie", "FootballZombie" },
}

-- 4.1 新植物/诸神弹道：按植物指定专属子弹贴图与命中粒子；贴图在 build/clay/fx。
Rules.shot_art = {
	CherryGatling = "fx_projectiles_CherryBullet",
	UltimateGatling = "fx_projectiles_CherryBullet",
	UltimateMinigun = "fx_projectiles_CherryBullet",
	JalaGatling = "fx_projectiles_FireBullet",
	UltimateJalaGatling = "fx_projectiles_DragonBullet",
	BambooDragon = "fx_projectiles_DragonBullet",
	UltimateBamboo = "fx_projectiles_DragonBullet",
	IronPuff = "fx_projectiles_IronBullet",
	IFVIronPuff = "fx_projectiles_IronBullet",
	DoomCactus = "fx_projectiles_DoomBullet",
	DoomSniper = "fx_projectiles_DoomBullet",
	ScaredyDoom = "fx_projectiles_DoomBullet",
	UltimateDoomScaredy = "fx_projectiles_DoomBullet",
	SuperStar = "fx_projectiles_SuperStarBullet",
	UltimateStar = "fx_projectiles_UltimateStarBullet",
	LanternSplit = "fx_projectiles_Projectile_lanternStar",
	UltimateLanternSplit = "fx_projectiles_Projectile_lanternStar",
	IFVStar = "fx_projectiles_Bullet_star_ifv",
	SwordStar = "fx_projectiles_Bullet_star_holy",
	AbyssSwordStar = "fx_projectiles_Bullet_star_holy",
}
Rules.shot_hit = {
	CherryGatling = "cherry_splat", UltimateGatling = "cherry_splat", UltimateMinigun = "cherry_splat",
	JalaGatling = "fire_splat", UltimateJalaGatling = "fire_splat", BambooDragon = "fire_splat",
	IronPuff = "iron_splat", IFVIronPuff = "iron_splat",
	DoomCactus = "doom_splat", DoomSniper = "doom_splat", ScaredyDoom = "doom_splat",
	UltimateDoomScaredy = "doom_splat",
	SuperStar = "star", UltimateStar = "star", LanternSplit = "star",
	UltimateLanternSplit = "star", IFVStar = "star", SwordStar = "star", AbyssSwordStar = "star",
}

-- 僵尸移动速度（px/s）= speedCells（格/秒）× 格宽，所以 6 行泳池与 IZ 窄格都能 自动适配
function Rules.zombie_speed(def, cell_width)
	if def.speed then
		return def.speed            -- 手写表（无 units 数据时）直接给 px/s
	end
	return (def.speedCells or 0.13) * (cell_width or 140)
end

return Rules
