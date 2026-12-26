-- 战斗场景：World（纯逻辑）+ Actors（骨骼）+ HUD 的编排层。
-- 输入：点卡片选植物，点草坪种植，点阳光收集，ESC/按钮暂停，R 重开。
local quad = require "soluna.material.quad"
local config = require "src.config"
local text = require "src.ui.text"
local sprites = require "src.view.sprites"
local FogArt = require "src.view.fog"
local rig = require "src.view.rig"
local rigs = require "gen.rigs"
local pq_stream = require "src.view.pq_stream"
local audio = require "src.audio.audio"
local Scenes = require "src.core.scenes"
local World = require "src.battle.world"
local Rules = require "src.battle.rules"
local Build = require "src.modes.build"
local Host = require "src.battle.host"
local Challenges = require "src.data.challenges"
local Save = require "src.save"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local Day = require "src.modes.day"
local Adventure = require "src.modes.adventure"
local God = require "src.modes.god"
local Actors = require "src.view.actors"
local ClayFX = require "src.view.clay_fx"
local Coin = require "src.view.coin"
local ClayActions = require "src.view.clay_actions"
local Hud = require "src.ui.hud"
local assets = require "src.boot.assets"
local sun_art = require "src.view.sun"
local perf = require "src.core.perf"
local screen = require "src.core.screen"
local i18n = require "src.ui.i18n"
local Tips = require "src.ui.tips"
local Achievements = require "src.data.achievements"
-- 世界层裁剪：背景对齐网格后可能伸出画布。
local has_clip, matclip = pcall(require, "soluna.material.clip")

local M = { portrait_layout = true }

-- 竖版呈现覆盖全部模式：普通 / 传送带 / 我是僵尸 / 诸神 / 冒险 / 联机共用同一套
-- 投影、卡栏与弹窗，差异只在卡牌来源、工具与弹窗内容。设置页的「试玩草坪」
-- 仍是独立的小关入口（portrait_demo），用来单独验收纵向呈现。
function M:portrait_supported()
	return true
end

local HOVER_OK = 0x33ffe066
local HOVER_BAD = 0x55ff4444
-- 原版 IZ 关左下角的时停按钮：点/按 3 降低战场倍速，方便连续放僵尸。
local TIME_STOP_SCALE = 0.25
local TIME_STOP_BUTTON = { x = 24, y = config.design.h - 132, w = 176, h = 76 }

-- 割草机和小游艇随战斗特效包加载。
local MOWER_ART = "fx_mower"
local POOL_CLEANER_ART = "fx_mower_pool_cleaner"
-- 割草机（陆路）与泳池清洁车（水路，界面里叫「小游艇」）的骨架来自 APK 的
-- LawnMowerPrefab / PoolCleanerPrefab，部件随第一包（与 fx 同包）走，见
-- tools/atlas_plan.py 的 split_battle。骨架是首选，单图与彩色 quad 依次兜底。
local MOWER_RIG = { land = "LawnMower", water = "PoolCleaner" }
-- 状态口径来自 APK 的 AnimatorController：
--   陆路 move / shoot（shoot 是拉绳启动，0.45s，只播一次）
--   水路 idle_water / water（water 就是 move_water 行驶），另有 idle_land / move_land 备用
local MOWER_STATES = {
	land = { idle = nil, start = "shoot", move = "move" },
	water = { idle = "idle_water", start = nil, move = "water" },
}
-- 阳光是三层叠图（Sun3+Sun2+Sun1），缩放按外层星芒直径算，见 src/view/sun.lua。
local SUN_SIZE = 96
-- 收阳光：从原位置沿弧线飞向 HUD 太阳图标，落地后才把数字补上。
local SUN_FLY_TIME = 0.55
local SUN_FLY_ARC = -90
-- 种植崩土：客户端没有植物入土动画，靠 ParticleType.Dirt 粒子（CreatePlant.CreatePlantParticle）
-- 在格子底部崩一把土，贴图只有 dirtsmall / dirtbig 两族。尺寸按 APK 截图反推：豌豆射手
-- 按 1.9x 量时土块 14~20px → 设计 8~11px，正是 dirtsmall（8×7~19×17）；dirtbig 是 28~38px，
-- 只用来点缀，全用大块会比原版粗 2~3 倍。
local DIRT_SMALL = {
	"fx_particles_dirtsmall_0", "fx_particles_dirtsmall_3", "fx_particles_dirtsmall_6",
	"fx_particles_dirtsmall_9", "fx_particles_dirtsmall_12", "fx_particles_dirtsmall_15",
}
local DIRT_BIG = { "fx_particles_dirtbig_0", "fx_particles_dirtbig_3", "fx_particles_dirtbig_5" }
local DIRT_COUNT = 9          -- 原版一格崩土 8~10 颗，再多会和僵尸/子弹抢视线
local DIRT_GRAVITY = 900      -- 设计 px/s²（120 格高基准），随株高同比缩放
-- 子弹贴图按弹族分：僵尸子弹也是 pea，但外形不同，不能一律画成豌豆。
local PROJ_ART = {
	pea = "fx_projectiles_ProjectilePea",
	sun_pea = "fx_sun_Sun1_19523",
	snow = "fx_projectiles_ProjectileSnowPea",
	spore = "fx_projectiles_PuffShroom_puff1_15072",
	star = "fx_projectiles_Projectile_star",
	cactus = "fx_projectiles_ProjectileCactus",
	cabbage = "p20800", -- 卷心菜投手手里的菜球
	kernel = "p9930",  -- 玉米投手的玉米粒
	butter = "p9304",
	basketball = "p17615",
	cherry_basketball = "p17615",
	melon = "fx_projectiles_melon",
	cannon = "p9930",
	gold_cabbage = "p20800",
	gold_bomb = "p9304",
	firepea = "fx_particles_splat_0",
	zpea = "fx_projectiles_ProjectileZombie",
}
local PEA_LESSON_TEXT = { "adventure.pea_plant_sun", "adventure.pea_fuse_sun", "adventure.pea_practice" }
local PRACTICE_TEXT = {
	gift = {
		intro = "adventure.gift_intro", fuse_gift = "adventure.gift_fuse", gift_ready = "adventure.gift_ready",
		defeat = "adventure.gift_defeat", done = "adventure.practice_done",
	},
	bucket = {
		intro = "adventure.bucket_intro", defeat = "adventure.bucket_defeat", equip = "adventure.bucket_equip",
		done = "adventure.practice_done",
	},
}
local HEAT_LESSON_TEXT = { "adventure.heat_intro", "adventure.heat_damage", "adventure.heat_spread" }
local KELP_LESSON_TEXT = { "adventure.kelp_intro", "adventure.kelp_intro", "adventure.kelp_lesson",
	"adventure.kelp_lesson_end" }
local LESSON_W = 1170
local LESSON_X = (config.design.w - LESSON_W) / 2
local LESSON_Y = config.design.h - 94
local ROLLING_ART = {
	fire = "fx_projectiles_Bullet_ultimateStar_solar_fire",
	ice = "fx_projectiles_Bullet_ultimateStar_lunar_fire",
}
local LADDER_ART = "p24022"
local EQUIPMENT_ART = {
	machine = "p11441", bucket = "p16386", helmet = "p7352", ladder = LADDER_ART, door = "p15974",
	jackbox = "p20247", pickaxe = "p23568", portal_heart = "p21264",
}
-- 命中/枪口/爆炸特效帧（atlas 名与 build/clay/fx/particles 一致）
-- 弹道命中大多不是整帧图，而是粒子系统，见下方 HIT_BURST；这里只留真正的翻页/单图。
local FX_FRAMES = {
	muzzle = { "fx_particles_muzzle" },
	explode = { "fx_particles_ExplosionPowie", "fx_particles_ExplosionSpudow",
		"fx_particles_ExplosionCloud" },
	-- 阶段 5 表现层：冻/榨/魅惑/溅水/升级都用现成粒子，不新增美术。
	-- 产阳光的亮度由植物材质处理，落到场上的阳光单独绘制。
	freeze = { "fx_particles_freeze" },
	chomp = { "fx_particles_splat_1" },
	charm = { "fx_particles_RedSplat_5", "fx_particles_RedSplat_6" },
	splash = { "fx_particles_splash_2" },
	flash = { "fx_particles_SunExplosionPowie" },
	spike = { "fx_particles_hit" },
}
-- 撑杆落地丢杆：断成两截平躺在草坪上，偏移和缩放取自失杆慢走片段的杆件落点
-- （pole 在身前 -0.2965、pole2 在身后 0.8854，root 缩放 1.25），0.1 秒后消失。
local POLE_DROP_LIFE = 0.1
local POLE_DROP_PIECES = {
	{ art = "p8257", dx = -0.2965 },
	{ art = "p13612", dx = 0.8854 },
}
-- 命中粒子表：照 APK 各 *Splat 粒子系统（UVModule 的 Sprite 列表 + InitialModule）。
-- 原版参数：出生球半径 0.3u、实例缩放 0.5、重力 10u/s²、尺寸 1→0；1u≈100px，
-- 故尺寸 = startSize*50px、初速 = startSpeed*50px/s、重力 = 500px/s²。
-- Sprite 模式下粒子大小由 startSize 决定，与精灵分辨率无关（星星原图只有 5~9px）。
local HIT_BURST = {
	pea = { art = { "fx_particles_peaSplat_6", "fx_particles_peaSplat_5",
		"fx_particles_peaSplat_4" }, count = 6, life = 0.5, speed = 250, size = 25 },
	snow = { art = { "fx_particles_SnowPea_splats_3", "fx_particles_SnowPea_splats_2",
		"fx_particles_SnowPea_splats_1", "fx_particles_SnowPea_splats_0" },
		count = 6, life = 0.4, speed = 250, size = 12.5 },
	spore = { art = { "fx_particles_PuffShroom_puff2" }, count = 6, life = 0.5,
		speed = 250, size = 25 },
	star = { art = { "fx_particles_Star_particles_2", "fx_particles_Star_particles_1",
		"fx_particles_Star_particles_0" }, count = 6, life = 0.5, speed = 250, size = 25 },
	melon = { art = { "fx_particles_Melonpult_particles_0" }, count = 8, life = 0.5,
		speed = 150, size = 50 },
	kernel = { art = { "fx_particles_Cornpult_kernal" }, count = 6, life = 0.5,
		speed = 250, size = 25 },
}
HIT_BURST.butter = HIT_BURST.star       -- IL2CPP Bullet_butter.HitZombie → SetParticle(44 = StarSplat)
-- 4.1 新植物弹种（APK Sprite / ParticleSystem）：樱桃弹命中 GreenCherrySplat；火爆/铁/毁灭弹各用同名精灵。
HIT_BURST.cherry_splat = { art = { "fx_particles_CherrySplat" }, count = 6, life = 0.5,
	speed = 250, size = 50 }
HIT_BURST.fire_splat = { art = { "fx_particles_RedSplat_5", "fx_particles_RedSplat_6" },
	count = 6, life = 0.5, speed = 250, size = 25 }
HIT_BURST.iron_splat = { art = { "fx_projectiles_IronBullet" }, count = 6, life = 0.5,
	speed = 250, size = 25 }
HIT_BURST.doom_splat = { art = { "fx_particles_DoomShroom_Explosion_Top" }, count = 4, life = 0.4,
	speed = 150, size = 50 }
HIT_BURST.cabbage = HIT_BURST.pea       -- IL2CPP Bullet_cabbage.HitZombie → SetParticle(0 = PeaSplat)
HIT_BURST.gold_cabbage = HIT_BURST.pea
-- 以下几种客户端走 Bullet.HitZombie / ParticleManager 包装，静态反查拿不到枚举，
-- 先按同类弹道兜底；要改准先用 tools/inspect_il2cpp_calls.py 跟一层包装方法。
HIT_BURST.cactus = HIT_BURST.pea        -- Bullet_cactus 没直接调 SetParticle
HIT_BURST.basketball = HIT_BURST.pea    -- Bullet_basketball 只转发 Bullet.HitPlant/HitZombie
HIT_BURST.firepea = HIT_BURST.pea       -- Bullet_firePea 同样只转发；旧的橙色爆炸帧已删
HIT_BURST.zpea = HIT_BURST.pea          -- 僵尸射出的也是豌豆
HIT_BURST.sun_pea = HIT_BURST.pea
-- 玉米炮/金瓜命中走 explode 事件（ExplosionPowie 那组帧），不配 burst；客户端
-- Bullet_cannon 的 CannonSplat 与这里的 explode 是两套表现，未接入。
local HIT_BURST_GRAVITY = 500
local HIT_BURST_RADIUS = 15
-- 入场：先左右扫一遍草坪，再播「准备 / 安放 / 开战」大字。
-- PVZ_SKIP_INTRO=1 或自动打法（autotest/bench）下直接进入可操作状态。
local INTRO_LEN = 3.6
local INTRO_TEXT = {
	{ at = 2.02, key = "battle.ready" },
	{ at = 2.52, key = "battle.set" },
	{ at = 3.02, key = "battle.go" },
}

-- 未单独标定格距的背景沿用 1.8 倍与对应几何的贴图锚点。
local ART_SCALE = 1.8
local ART_ANCHOR = {
	day = { x = 223, y = 86.3 },
	night = { x = 223, y = 86.3 },
	fog = { x = 223, y = 86.3 },
	pool = { x = 223, y = 121.9 },
	roof = { x = 267, y = 62.7 },
}

-- 验收用自动打法（PVZ_AUTOPLAY=1）：不写死卡组与坐标，按「当前卡池 + 空地」贪心挑。
-- 优先级：产阳光 > 射手 > 肉盾 > 其余；产阳光的够了就先把输出补上。
-- 传送带关从带上取，我是僵尸关反过来放僵尸。这样 `make autotest --stage N` 对任意关卡都有意义。
local AP_ROLE_RANK = { producer = 1, shooter = 2, wall = 3, platform = 4, instant = 5, support = 6 }
local AP_PRODUCER_CAP = 4

-- 当前可用的卡：传送带看带上，普通关看卡池
local function ap_cards(world)
	local cards = {}
	if world.conveyor then
		for _, kind in ipairs(world.conveyor.items or {}) do
			cards[kind] = true
		end
	else
		for _, kind in ipairs(world.level.deck or {}) do
			cards[kind] = true
		end
	end
	local listed = {}
	for kind in pairs(cards) do
		local def = Rules.plants[kind]
		if def then
			listed[#listed + 1] = { kind = kind, rank = AP_ROLE_RANK[def.archetype] or 9 }
		end
	end
	return listed
end

local function ap_producers(world)
	local n = 0
	for _, p in ipairs(world.plants) do
		local def = Rules.plants[p.kind]
		if def and def.archetype == "producer" then
			n = n + 1
		end
	end
	return n
end

-- 两种呈现共用正式美术映射，弹种/效果升级时不用维护两份名单。
local default_art = {
	projectiles = PROJ_ART, effects = FX_FRAMES, bursts = HIT_BURST, equipment = EQUIPMENT_ART,
	rolling = ROLLING_ART, poles = POLE_DROP_PIECES, anchors = ART_ANCHOR,
	art_scale = ART_SCALE, mower = MOWER_ART, cleaner = POOL_CLEANER_ART, intro = INTRO_TEXT,
}
local clay_art = ClayFX.new(default_art)

function M:visual_assets()
	return self.combat_art or default_art
end

-- 资源门控（Web 边玩边下）：先把本关要用的图集包 + 骨架 lua 等到本地再建 World。
-- App:activate 在 enter 之前调用；native / PVZ_STREAM=0 下返回 nil，行为不变。
function M:preload(params)
	if params and params.clay then return assets.level_need(nil, require("src.modes.clay").level()) end
	if params and params.portrait_demo then return assets.level_need(nil, Day.portrait_demo()) end
	local difficulty = tonumber(os.getenv("PVZ_DIFFICULTY"))
	if params and params.god then
		local level = God.plan(params.god)
		return level and assets.level_need(nil, God.assets(level)) or nil
	end
	if params and params.adventure_stage then
		local level = Adventure.plan(params.adventure_stage, Save.adventure_cleared(), params.picks,
			Save.get("adventure_dave", true), difficulty)
		return level and assets.level_need(nil, Adventure.assets(level)) or nil
	end
	local id = (params and params.stage_id) or tonumber(os.getenv("PVZ_STAGE") or "") or nil
	local extra
	if id and difficulty == 5 and not (params and params.match_client) then
		local level = Build.plan(id, params and params.seed, {
			difficulty = difficulty, adventure_round = Adventure.round(Save.adventure_cleared()),
		})
		local wave = level and level.waves[#level.waves]
		if wave and wave.reinforcement_start then
			extra = table.move(wave.list, wave.reinforcement_start, #wave.list, 1, {})
		end
	end
	return assets.level_need(id, nil, extra)
end

function M:restart(app)
	if self.clay then return app:switch("battle", { clay = true }) end
	if self.portrait_demo then return app:switch("battle", { portrait_demo = true }) end
	app:switch("battle", self.god_params and { god = self.god_params }
		or self.adventure_params or { stage_id = self.stage_id, almanac_return = self.almanac_return })
end

function M:back_to_stages(app)
	if self.god_params then
		app:switch "god_select"
	elseif self.almanac_return then
		app:switch("almanac", self.almanac_return)
	elseif self.stage_id then
		app:switch("level_select", { tab = self.level.kind == "customIZ" and 2 or 1 })
	else
		app:switch "main_menu"
	end
end

-- 暂停 / 结算共用同一张卡片：位置和尺寸只在这里算，别在几处各写一份。
local PANEL_W, PANEL_H = 780, 400
-- tips 面板比暂停卡片宽一些，正文用 22px 左对齐。
local TIP_W, TIP_H = 980, 470
local TIP_X, TIP_Y = (config.design.w - TIP_W) / 2, (config.design.h - TIP_H) / 2
local function panel_pos()
	return (config.design.w - PANEL_W) / 2, (config.design.h - PANEL_H) / 2
end

-- 暂停面板底部一行三个按钮。重开 / 退出都走 app:switch（与结算面板一致）；
local function make_pause_buttons(self, app)
	local px, py = panel_pos()
	local c = theme.colors
	local w, h, gap = 220, 76, 20
	local x0 = px + (PANEL_W - (3 * w + 2 * gap)) / 2
	local y = py + 278
	return {
		Button.new {
			x = x0,
			y = y,
			w = w,
			h = h,
			label = i18n.t "battle.resume",
			on_click = function()
				audio.play "click"
				self.paused = false
			end,
		},
		Button.new {
			x = x0 + w + gap,
			y = y,
			w = w,
			h = h,
			label = i18n.t "battle.restart",
			color = c.mint,
			hover = c.mint_hi,
			press = c.mint_lo,
			on_click = function()
				audio.play "click"
				self:restart(app)
			end,
		},
		Button.new {
			x = x0 + 2 * (w + gap),
			y = y,
			w = w,
			h = h,
			label = i18n.t "battle.quit",
			color = c.peach,
			hover = c.peach_hi,
			press = c.peach_lo,
			on_click = function()
				audio.play "click"
				self:back_to_stages(app)
			end,
		},
	}
end

function M:enter(app, params)
	self.clay = params and params.clay
	if self.clay then self.level = require("src.modes.clay").level() end
	self.portrait_demo = params and params.portrait_demo == true
	if self.portrait_demo then self.level = Day.portrait_demo() end
	-- 选关和图鉴传入 stage_id，调试和验收也可以用环境变量指定。
	self.stage_id = not self.clay and ((params and params.stage_id) or tonumber(os.getenv("PVZ_STAGE") or "")) or nil
	self.almanac_return = params and params.almanac_return
	self.adventure_stage = params and params.adventure_stage
	self.god_params = params and params.god
	if self.god_params then
		self.stage_id = nil
		self.adventure_stage = nil
		self.level = God.plan(self.god_params)
		self.level.name = i18n.t "god.title"
	end
	self.adventure_next, self.adventure_rewards, self.adventure_claim, self.adventure_save_failed = nil, nil, nil, nil
	if self.adventure_stage then
		self.stage_id = nil
		self.adventure_progress = Save.adventure_cleared()
		self.level = Adventure.plan(self.adventure_stage, self.adventure_progress, params.picks,
			Save.get("adventure_dave", true), tonumber(os.getenv("PVZ_DIFFICULTY")))
		if not self.level then
			return app:switch "seed_select"
		end
		self.adventure_params = { adventure_stage = self.adventure_stage, picks = params.picks }
		self.level.name = i18n.t("adventure.stage", self.adventure_stage)
	end
	-- 联机：Match 实例随参数带进来，seed/stage 来自房间服的 start 消息。
	self.match = params and params.match_client or nil
	self.match_waiting = false
	self.match_exit = nil
	if self.stage_id then
		-- 联机的难度由两端共用的关卡配置决定。
		local options = not self.match and {
			difficulty = tonumber(os.getenv("PVZ_DIFFICULTY")),
			adventure_round = Adventure.round(Save.adventure_cleared()),
		}
		local level, err = Build.plan(self.stage_id, params and params.seed, options)
		if not level then
			print("[BATTLE] 关卡构建失败: " .. tostring(err))
			self.stage_id = nil
		end
		self.level = level
	end
	self.level = self.level or Day.level_1_1()
	-- 自动拾取阳光是玩家设置；写进 level 后由 World.tick 结算。
	-- 联机两端必须同值，否则 World:hash 会因阳光/事件分叉；联机时统一关掉。
	self.level.auto_sun = (not self.match) and (Save.get("auto_sun", false) and true or false) or false
	self.board = self.level.board or require("src.core.board").legacy()
	self.scene = Scenes.get(self.level.sceneKey)
	-- 黏土包没有旧投手骨架的弹丸部件，两个视角都按当前图集选取整套资源。
	self.combat_art = sprites.known("fx_clay_shots_cabbage") and clay_art or default_art
	self.world = World.new(self.level)
	if self.clay then require("src.modes.clay").populate(self.world) end
	self.grave_rise_clips = nil
	if has_clip and self.level.grave_rise then
		self.grave_rise_clips = {}
		for row = 1, self.board.rows do
			self.grave_rise_clips[row] = matclip.rect(config.design.w, self.board:row_bottom(row))
		end
	end
	self.lesson_panel = (self.level.pea_lesson or self.level.kelp_lesson or self.level.heat_lesson
		or self.level.lumos_lesson or self.level.magnet_lesson or self.level.glove_lesson or self.level.puff_lesson
		or self.level.night_lesson or self.level.practice)
		and theme.frame(LESSON_X, LESSON_Y, LESSON_W, 48, theme.colors.cream, 18) or nil
	self.hammer_marker = self.level.hammer_enabled and theme.pill(28, 28, 0xcff8cb47) or nil
	self.coin_marker = self.level.money and theme.pill(62, 34, theme.colors.yellow) or nil
	local board = self.board
	self.magnet_line = {
		theme.pill(board.cw, 3, 0xdbffffff),
		theme.pill(board.ch, 3, 0xdbffffff),
		theme.pill(math.sqrt(board.cw ^ 2 + board.ch ^ 2), 3, 0xdbffffff),
	}
	self.lantern_beam = theme.pill(board.cw * 5, 5, 0xd5f6e589)
	self.fog_art = self.world.fog and FogArt.new(board) or nil
	if self.fog_art and has_clip then
		self.fog_x = board:cell_rect(math.max(1, board.cols - 4), 1)
		self.fog_clip = matclip.rect(config.design.w - self.fog_x, config.design.h - board.top)
	end

	-- 输入统一走 Host：单机是 loopback（slots=1 delay=0），与直调 World 等 价；
	-- PVZ_LEGACY_BATTLE=1 时退回旧路径（排查回归用）。
	self.legacy = os.getenv("PVZ_LEGACY_BATTLE") ~= nil
	if not self.legacy then
		local host_opts = { slots = 1, delay = 0, dt = 1 / 60 }
		if self.match then
			-- 联机用房间服下发的槽位/延迟；coop 让 Host 拦住跨半场的种植。
			host_opts = {
				slots = self.match.slots or 2,
				slot = self.match.slot or 1,
				delay = self.match.delay or 3,
				coop = true,
				dt = 1 / 60,
			}
		end
		self.host = Host.new(self.world, host_opts)
		if self.match then
			self.match:bind(self.host)
			self.match:ready()
			-- 断线/对端离开不在网络回调里直接切场景：打标记，帧末统一退出。
			self.match.opts.on_peer_left = function()
				self.match_waiting = false
				self.match_exit = i18n.t "match.peer_left"
			end
			self.match.opts.on_error = function(reason)
				self.match_exit = i18n.t("match.error") .. ": " .. tostring(reason)
			end
		end
	end

	-- 压测入口（PVZ_BENCH_SPAWN=N）：右侧铺 N 个普僵，供 tools/bench.py 取样
	local bench_n = tonumber(os.getenv("PVZ_BENCH_SPAWN") or "")
	if bench_n and bench_n > 0 then
		for i = 1, bench_n do
			local row = (i - 1) % board.rows + 1
			local z = self.world:spawn_zombie("NormalZombie", row)
			if z then
				z.x = board.right + 40 + math.floor((i - 1) / board.rows) * 24
			end
		end
	end
	self.actors = Actors.new({ cell_h = board.ch })
	self.hud = Hud.new(self.level)
	self.selected = nil
	self.tool = nil
	self.glove_from = nil    -- 手套第一次点击选中的格
	self.cannon_from = nil
	self.paused = false
	self.mx, self.my = config.design.w / 2, config.design.h / 2
	self.toast = nil
	self.toast_t = 0
	self.opening_hint = self.level.opening_hint
	self.dt = 1 / 60
	self.autoplay = os.getenv("PVZ_AUTOPLAY") ~= nil
	self.ap_timer = 1
	self.dbg = os.getenv("PVZ_DEBUG") ~= nil
	self.time_scale = math.max(1, math.min(8, tonumber(os.getenv("PVZ_TIME_SCALE") or "1") or 1))
	self.dbg_timer = 0
	self.result_buttons = nil
	self.rewarded = false
	self.hammer_impact = nil
	self.fx = {}          -- 枪口/命中/爆炸的短命特效
	self.pole_drops = {}  -- 撑杆落地丢杆：躺在草坪上的断杆，0.1 秒后消失
	self.fx_art = {}
	self.fx_seq = 0       -- 命中特效序号：PeaSplat 粒子的确定性随机种子
	self.sun_fly = {}     -- 收阳光的飞行表现（纯表现层，不参与帧同步）
	self.sun_shown = self.world.sun   -- HUD 数字：飞行落地后再追上真实值
	self.dirt = {}        -- 种植破土甩出的土块（抛物落地）
	self.intro_t = 0
	self.intro_active = not (self.clay or self.autoplay or os.getenv("PVZ_SKIP_INTRO")
		or os.getenv("PVZ_NO_INTRO"))

	self.bg = quad.quad(config.design.w, config.design.h, config.colors.bg)
	self.bg_name = "bg_" .. Scenes.art_key(self.level.sceneKey or "Day")
	-- 场景美术缺失时的草地色兜底（只是底色，不是程序化棋盘格）
	-- 场景网格宽高是浮点（如 NormalBeach cw=145.8），quad 尺寸必须是整数。
	self.lawn_fill = quad.quad(math.floor(board.cols * board.cw + 0.5),
		math.floor(board.rows * board.ch + 0.5), 0xff4f8a3d)
	self.hover = quad.quad(math.floor(board.cw - 6), math.floor(board.ch - 6), HOVER_OK)
	self.hover_bad = quad.quad(math.floor(board.cw - 6), math.floor(board.ch - 6), HOVER_BAD)
	self.overlay = quad.quad(config.design.w, config.design.h, 0x99243024)
	local px, py = panel_pos()
	self.panel = theme.card(px, py, PANEL_W, PANEL_H)
	if self.world.god then
		-- 放在卡槽与工具之间，避开第一行经过的僵尸。
		self.god_panel = theme.card(963, 4, 420, 136, theme.colors.cream)
	end

	-- 铲子/手套光标：正式切片由 battle_00 预载保证；缺图就是资源事故，不再画自绘替代品。

	-- 关卡 tips：只在首次进入时弹；清完富文本后分页。
	self.tips = nil
	self.tips_t = 0
	local tip_text
	if self.level.adventure_hint then
		tip_text = i18n.t(self.level.adventure_hint)
	elseif self.stage_id and not Save.tip_seen(self.stage_id) then
		tip_text = self.level.tips
	end
	if tip_text and not (params and params.skip_tips) then
		local pages = Tips.pages(tip_text, 300)
		if #pages > 0 then
			self.tips = { pages = pages, page = 1 }
			self.tips_panel = theme.card(TIP_X, TIP_Y, TIP_W, TIP_H)
		end
	end
	-- 暂停按钮随场景重建一起造，标签按当前语言定（切语言会重建场景）
	self.pause_buttons = make_pause_buttons(self, app)
	self.settings_button = Button.new {
		x = px + PANEL_W - 204, y = py + 16, w = 180, h = 48,
		label = i18n.t "menu.settings", style = 2, color = theme.colors.mint,
		on_click = function()
			self.paused = true
			app:push("settings", { resume_scene = true, return_to = "battle" })
		end,
	}
	self:relayout(app)
	-- 时停只在「我是僵尸」关出现：那几关的 tips 明确让玩家用左下按钮/3 键连续放僵尸。
	self.time_stop = false
	self.time_stop_button = nil
	if self.world.iz then
		local c = theme.colors
		self.time_stop_button = Button.new {
			x = TIME_STOP_BUTTON.x, y = TIME_STOP_BUTTON.y,
			w = TIME_STOP_BUTTON.w, h = TIME_STOP_BUTTON.h,
			label = i18n.t "battle.time_stop",
			color = c.mint, hover = c.mint_hi, press = c.mint_lo,
			active_color = c.primary, active_text = c.text_light,
			on_click = function() self:toggle_time_stop() end,
		}
	end
	-- 真缺美术的实体（aliases.json 的 known gap）用一块草绿占位 + 名字，
	-- 至少让玩家看见自己种下的位置和种类。
	self.placeholder = theme.chunk(board.cw * 0.55, 58, 0xaa2f7a2a, 18)
	self.grave_stone = theme.chunk(board.cw * 0.42, board.ch * 0.43, 0xff747b83, board.cw * 0.14,
		{ rim = 3, rim_color = 0xff393e48 })
	self.grave_base = theme.chunk(board.cw * 0.55, board.ch * 0.11, 0xff565d67, 6,
		{ rim = 3, rim_color = 0xff393e48 })
	self.ice_trails = {}
	for cols = 1, board.cols do
		self.ice_trails[cols] = theme.chunk(board.cw * cols - 6, board.ch * 0.34, 0xa9b9e3f4, 12,
			{ rim = 2, rim_color = 0xcfdfedf5 })
	end
	self.mower_body = quad.quad(54, 34, 0xff556055)
	self.mower_top = quad.quad(54, 10, 0xffaa3333)
	-- 每行割草机/清洁车的骨架实例（懒建，见 mower_slot）
	self.mower_rigs = {}
	self.bullet_pea = quad.quad(20, 20, 0xff5fbf3a)
	self.bullet_snow = quad.quad(20, 20, 0xff86d8ff)
	self.bullet_glow_pea = quad.quad(10, 10, 0xffa8e878)
	self.bullet_glow_snow = quad.quad(10, 10, 0xffd8f4ff)
	self.bullet_cherry = theme.chunk(22, 22, 0xffc82d4d, 11, { rim = 2, rim_color = 0xffffa8a3 })
	self.kirov_bomb = theme.chunk(32, 26, 0xff354650, 13, { rim = 3, rim_color = 0xffa9b6ba })
	self.trident_shaft = theme.pill(47, 5, 0xff637786)
	self.trident_prong = theme.pill(20, 4, 0xffb9e3ee)
	self.wet_marker = theme.pill(board.cw * 0.36, 7, 0xb943a8d8)
	self.sun_bg = quad.quad(52, 52, 0x33ffe066)
	-- 寒冷/冻结的状态罩：客户端是骨架蓝染与冰块，这里用低透明度圆角罩标记，
	-- 只读 World 状态，不参与锁步。尺寸跟着格高走（泳池/大地图一起缩）。
	local zh = config.entity.zombie_h * board.ch / config.entity.base_cell_h
	self.cold_w = math.floor(zh * 0.52)
	self.cold_h = math.floor(zh * 0.96)
	self.ice_w = math.floor(zh * 0.58)
	self.ice_h = math.floor(zh * 1.02)
	self.cold_aura = theme.chunk(self.cold_w, self.cold_h, 0x147fd4ff, math.floor(zh * 0.1),
		{ rim = 2, rim_color = 0x99bfefff })
	self.heat_aura = theme.chunk(self.cold_w, self.cold_h, 0x30e84528, math.floor(zh * 0.1),
		{ rim = 2, rim_color = 0xd0ff7951 })
	self.ice_block = theme.chunk(self.ice_w, self.ice_h, 0x55bfeaff, math.floor(zh * 0.1),
		{ rim = 3, rim_color = 0xddffffff })

	audio.battle_music(self.level.sceneKey)

	-- 网络调试通道：PVZ_DEBUG_WS=ws://127.0.0.1:9527 时才启用
	self.debug_client = nil
	local ws_url = os.getenv("PVZ_DEBUG_WS")
	if ws_url then
		local DebugClient = require "src.net.debug_client"
		self.debug_client = DebugClient.new(ws_url, {
			scene = "battle",
			interval = 0.25,
			snapshot = function()
				return snapshot_world(self.world)
			end,
			command = function(cmd)
				return self:debug_command(cmd)
			end,
			on_state = function(st)
				print("[NET] " .. tostring(st))
			end,
			on_error = function(err)
				print("[NET] error: " .. tostring(err))
			end,
		})
	end
end

-- 状态快照（网络 / 调试用）
function snapshot_world(world)
	local plants, zombies = {}, {}
	for _, p in ipairs(world.plants) do
		plants[#plants + 1] = { id = p.id, k = p.kind, c = p.col, r = p.row, hp = p.hp }
	end
	for _, z in ipairs(world.zombies) do
		zombies[#zombies + 1] = { id = z.id, k = z.kind, r = z.row, x = z.x, hp = z.hp, st = z.state }
	end
	return {
		time = world.time,
		sun = world.sun,
		wave = world.next_wave - 1,
		waves = #world.level.waves,
		killed = world.stats.killed,
		planted = world.stats.planted,
		state = world.state,
		plants = plants,
		zombies = zombies,
	}
end

-- 调试命令（服务器/hub 下发）
function M:debug_command(cmd)
	local k = cmd.k
	if k == "plant" then
		return self:do_cmd { k = "plant", col = cmd.col, row = cmd.row, p = cmd.kind }
	elseif k == "spawn" then
		self.world:spawn_zombie(cmd.kind or "NormalZombie", cmd.row or 1)
		return true
	elseif k == "speed" then
		self.time_scale = math.max(1, math.min(8, tonumber(cmd.value) or 1))
		return true
	elseif k == "pause" then
		self.paused = cmd.value and true or false
		return true
	elseif k == "shot" then
		-- 窗口截图（不截全屏、不抢焦点）；窗口 id 由外部写入 /tmp/pvz-winid
		local winid = os.getenv "PVZ_SHOT_WINID"
		if not winid or winid == "" then
			local f = io.open("/tmp/pvz-winid", "r")
			if f then
				winid = (f:read("a") or ""):gsub("%s+", "")
				f:close()
			end
		end
		if not winid or winid == "" then
			return false
		end
		local path = cmd.path or "/tmp/pvz-shot.png"
		local ok = os.execute(string.format("screencapture -x -o -l %s %q", winid, path))
		return ok == true or ok == 0
	end
	return false
end

function M:leave(app)
	audio.play "click"
	if self.match then
		self.match:close()
		self.match = nil
	end
	if self.debug_client then
		self.debug_client:close()
		self.debug_client = nil
	end
end

local function toast(self, msg, duration)
	self.toast = i18n.auto(msg)
	self.toast_t = duration or 1.8
end

-- 所有会改变世界的点击都从这里进：单机走 Host 排到下一帧，legacy 模式直调
function M:do_cmd(cmd)
	if self.host then
		local ok, reason = self.host:submit(cmd)
		if not ok then
			toast(self, reason)
		end
		return ok, reason
	end
	return Host.apply_cmd(self.world, cmd)
end

-- IZ 自动打法：行里有植物就抵在右侧放「植物僵尸」开火洗地，
-- 行里没植物了就放能突进的僵尸去吃脑子。
function M:autoplay_iz()
	local world = self.world
	local board = world.board
	local min_col = math.max(1, world.level.redlineColumn or 1)
	local right = board.cols

	local shooters, dashers, others = {}, {}, {}
	for _, kind in ipairs(world.level.izZombies or {}) do
		local def = Rules.zombies[kind]
		if def then
			local entry = { kind = kind, cost = def.cost or 50, shooter = def.shooter, vault = def.vault }
			if def.shooter then
				shooters[#shooters + 1] = entry
			elseif def.vault then
				dashers[#dashers + 1] = entry
			else
				others[#others + 1] = entry
			end
		end
	end

	local function cheapest(list)
		local best
		for _, e in ipairs(list) do
			if not best or e.cost < best.cost then
				best = e
			end
		end
		return best
	end

	local rows = board.rows
	self.ap_row = ((self.ap_row or 1) - 1) % rows + 1
	for k = 0, rows - 1 do
		local row = ((self.ap_row - 1 + k) % rows) + 1
		if not world.brain_rows[row] then
			-- 默认拿最便宜的卡（钱少时先堆数量）；有植物僵尸时行内优先拿它洗地
			local pick = cheapest(shooters) or cheapest(others) or cheapest(dashers)
			local col = (pick and pick.shooter) and right or min_col
			if pick and world:can_place_zombie(pick.kind, row, col) then
				-- 逐道轮流放：否则会在同一行把阳光一次烧光，其它行的脑子永远没机会
				self.ap_row = (row % rows) + 1
				self:do_cmd { k = "place_zombie", p = pick.kind, row = row, col = col }
				return
			end
		end
	end
end

-- 自动打一步：IZ 关放僵尸，其他关卡种植物
function M:autoplay_step()
	local world = self.world
	if world.iz then
		self:autoplay_iz()
		return
	end
	if world.pea_lesson == 2 then
		for _, plant in ipairs(world.plants) do
			if plant.kind == "SunFlower" and world:can_plant(plant.col, plant.row, "PeaShooter") then
				self:do_cmd { k = "plant", col = plant.col, row = plant.row, p = "PeaShooter" }
				return
			end
		end
	elseif world.pea_lesson == 3 then
		local slot
		for i, card in ipairs(world.level.card_slots) do
			if card.lesson and world:card_active(i) then
				slot = i
				break
			end
		end
		for _, plant in ipairs(world.plants) do
			if (plant.kind == "PeaShooter" or plant.kind == "DoubleShooter" or plant.kind == "SplitPea")
				and world:can_plant(plant.col, plant.row, "PeaShooter", false, slot) then
				self:do_cmd { k = "plant", col = plant.col, row = plant.row, p = "PeaShooter", card = slot }
				return
			end
		end
	end

	local cards = ap_cards(world)
	if #cards == 0 then
		return
	end
	local producers = ap_producers(world)
	for _, card in ipairs(cards) do
		if card.rank == 1 and producers >= AP_PRODUCER_CAP then
			card.rank = 90     -- 产阳光的已够，先补输出
		end
	end
	table.sort(cards, function(x, y)
		if x.rank ~= y.rank then
			return x.rank < y.rank
		end
		return x.kind < y.kind
	end)
	for _, card in ipairs(cards) do
		for col = 1, math.min(world.board.cols, 5) do
			for row = 1, world.board.rows do
				if world:can_plant(col, row, card.kind) then
					self:do_cmd { k = "plant", col = col, row = row, p = card.kind }
					return
				end
			end
		end
	end
end

function M:handle_events()
	for _, ev in ipairs(self.world.events) do
		self:fx_from_event(ev)
	end
	if self.dbg then
		return
	end
	for _, ev in ipairs(self.world.events) do
		local kind = ev.type
		if kind == "plant" then
			audio.play "plant"
			-- 破土：植株头顶出土那一下再甩一把土块（落点用格子锚定）
			if ev.col and ev.row then
				local x = self.board:col_center(ev.col)
				self:spawn_dirt(x, self.board:screen_y(x, self.board:row_bottom(ev.row)))
			end
		elseif kind == "upgrade" then
			audio.play "plant"
		elseif kind == "grave_clear" then
			audio.play "select"
		elseif kind == "shoot" then
			audio.play "shoot"
		elseif kind == "explode" then
			audio.play "explode"
		elseif kind == "sun_collect" then
			audio.play "sun"
		elseif kind == "coin_collect" or kind == "gold_power" or kind == "umbrella" then
			audio.play "select"
		elseif kind == "gold_lesson" then
			if ev.step == "upgrade" then
				toast(self, i18n.t("adventure.gold_lesson"), 60)
			elseif ev.step == "link_hint" then
				toast(self, i18n.t("adventure.gold_upgrade"), 4)
			elseif ev.step == "defend" then
				toast(self, i18n.t("adventure.gold_link"), 60)
			elseif ev.step == "done" then
				toast(self, i18n.t("adventure.gold_done"), 5)
			end
		elseif kind == "mower" then
			audio.play "mower"
		elseif kind == "hammer" then
			audio.play "hammer"
		elseif kind == "win" then
			audio.stop_music(0.6)
			audio.play "win"
		elseif kind == "lose" then
			audio.stop_music(0.6)
			audio.play "lose"
		elseif kind == "plant_eaten" or kind == "plant_crushed" then
			audio.play "chomp"
		elseif kind == "wave_warning" then
			audio.play "siren"
		elseif kind == "wave" then
			-- 有倒计时的旗波已播放预警音，定时编排在出怪时补播。
			if ev.last then
				audio.music "boss"
			elseif ev.big and not ev.warned then
				audio.play "siren"
			elseif not ev.big then
				audio.play "wave"
			end
		end
	end
end

-- 留边使用压暗的场景美术，放在世界裁剪和入场相机之前。
local function draw_surround(self, batch)
	local mx, my = screen.margin_x, screen.margin_y
	if mx <= 0 and my <= 0 then
		return
	end
	local dw, dh = config.design.w, config.design.h
	local w, h = dw + 2 * mx, dh + 2 * my
	local art = sprites.get(self.bg_name)
	local aw, ah = sprites.size(self.bg_name)
	if art and aw > 0 and ah > 0 then
		local scale = math.max(w / aw, h / ah)
		batch:layer(scale, (dw - aw * scale) / 2, (dh - ah * scale) / 2)
		batch:add(art, 0, 0)
		batch:layer()
	else
		art = nil
	end

	local scale = math.max(w / dw, h / dh)
	batch:layer(scale, (dw - dw * scale) / 2, (dh - dh * scale) / 2)
	batch:add(art and self.overlay or self.bg, 0, 0)
	batch:layer()
end

local function draw_background(self, batch)
	batch:add(self.bg, 0, 0)
	local name = self.bg_name
	local bg = sprites.get(name)
	local b = self.board
	if not bg then
		batch:add(self.lawn_fill, b.left, b.top)
		return
	end
	local geom = (self.scene and self.scene.geometry) or "day"
	-- 贴图的草纹格距按场景标定，点击、悬停和实体仍共用 Board 的逻辑格。
	local art_key = name:sub(4)
	local art_scene = Scenes.get(art_key)
	local anchor = art_key ~= b.key and art_scene and art_scene.art
		or b.art or art_scene and art_scene.art or ART_ANCHOR[geom] or ART_ANCHOR.day
	local sx = anchor.cw and b.cw / anchor.cw or ART_SCALE
	local sy = anchor.ch and b.ch / anchor.ch or sx
	if geom == "pool" and not anchor.ch then
		-- 泳池按锚点至贴图底边覆盖全部水陆行，保证水带与第 3、4 行对齐。
		local _, ih = sprites.size(name)
		if ih and ih > anchor.y then
			sy = b.rows * b.ch / (ih - anchor.y)
		end
	end
	-- 平移使用材质实际量化后的倍率，避免缩放后把网格锚点带偏。
	local fy = math.floor((sy / sx) * 100 + 0.5) / 100
	local stream = fy ~= 1 and pq_stream.sprite(bg, {
		sin_angle = 0, cos_angle = 1, scale_x = 1, scale_y = fy,
	})
	batch:layer(sx, b.x - anchor.x * sx, b.y - anchor.y * sx * (stream and fy or 1))
	batch:add(stream or bg, 0, 0)
	batch:layer()
end

local function draw_ground_features(self, batch, world)
	local board = self.board
	for _, feature in pairs(world.features) do
		local col, row = feature.col, feature.row
		if feature.kind == "grave" or feature.kind == "crater" then
			local x = board:col_center(col)
			local bottom = board:screen_y(x, board:row_bottom(row))
			if not self.actors:draw_clay_feature(batch, world, feature, x, bottom, board.cw, board.ch)
				and feature.kind == "grave" then
				bottom = bottom - board.ch * 0.12
				local stone, base = self.grave_stone, self.grave_base
				stone:draw(batch, x - stone.w * 0.5, bottom - stone.h)
				base:draw(batch, x - base.w * 0.5, bottom - base.h)
			end
		elseif feature.kind == "ice" then
			local previous = world:feature_at(col - 1, row)
			if not previous or previous.kind ~= "ice" then
				local last = col
				for c = col + 1, board.cols do
					local next_cell = world:feature_at(c, row)
					if not next_cell or next_cell.kind ~= "ice" then
						break
					end
					last = c
				end
				local x = board:col_center(col) - board.cw / 2 + 3
				local y = board:screen_y(x, board:row_bottom(row) - board.ch * 0.48)
				self.ice_trails[last - col + 1]:draw(batch, x, y)
			end
		end
	end
end

local function draw_grave_rise(self, batch)
	local rise = self.world.grave_rise
	if not rise or not self.grave_rise_clips then return end
	local board = self.board
	local remaining = 1 - (self.world.time - rise.at) / Rules.grave_rise.duration
	local depth = board.ch * Rules.grave_rise.depth_in_rows * remaining
	local clipped_row
	for _, item in ipairs(rise.items) do
		if item.row ~= clipped_row then
			if clipped_row then batch:add(matclip.rect()) end
			clipped_row = item.row
			batch:add(self.grave_rise_clips[clipped_row], 0, 0)
		end
		self.actors:draw_ghost(batch, item.kind, item.x, board:row_bottom(item.row) + depth, true)
	end
	if clipped_row then batch:add(matclip.rect()) end
end

-- 每行的割草机/清洁车骨架实例（懒建：骨架数据与部件包都要到齐才能建）。
-- 水路和陆路是两套骨架，所以按行缓存，行属性在整场战斗里不变。
-- 建不出来时不要缓存失败：包是流式到的，缓存 false 会让骨架永远上不了场。
-- 目标高度按格高走（陆路 0.66 格、水路 0.72 格，与替换前的贴图大小一致）。
local function mower_slot(self, row, water)
	local slot = self.mower_rigs[row]
	if slot then
		return slot
	end
	local key = water and MOWER_RIG.water or MOWER_RIG.land
	local meta = rigs[key]
	local unit = (meta and meta.height and meta.height > 0)
		and ((water and 0.72 or 0.66) * self.board.ch / meta.height) or nil
	local instance = unit and rig.new(key, { unit = unit }) or nil
	if not instance then
		return nil
	end
	slot = {
		rig = instance,
		height = meta.height * unit,
		state = water and MOWER_STATES.water or MOWER_STATES.land,
	}
	self.mower_rigs[row] = slot
	return slot
end

-- 停靠 / 拉绳启动 / 行驶。启动只在陆路有（shoot），播完（once 停在末帧）转行驶。
local function mower_advance(slot, mower, dt)
	local r = slot.rig
	local states = slot.state
	local want
	if mower.used and mower.active then
		local starting = states.start and r.state ~= states.move and (r.state ~= states.start
			or r.time < r:clip_length() - 0.001)
		want = starting and states.start or states.move
	else
		want = states.idle
	end
	if want ~= r.state then
		r:play(want, want ~= nil and want == states.start)
	end
	r:update(dt)
end

local function update_mowers(self, world, dt)
	for _, mower in ipairs(world.mowers) do
		local water = self.board:row_is_water(mower.row)
		local slot = mower_slot(self, mower.row, water)
		if slot then
			mower_advance(slot, mower, dt)
		end
	end
end

local function draw_mowers(self, batch, world)
	local board = self.board
	local mw = board.cw * 0.96
	local mh = board.ch * 0.66
	-- 逻辑起点在左沿外 46px，贴图右缘按同样的位移推进。
	local home = board.left - 46
	local right = board.left + board.cw * 0.14
	for _, mower in ipairs(world.mowers) do
		if not mower.used or mower.active then
			local row = mower.row
			local water = board:row_is_water(row)
			local art = water and POOL_CLEANER_ART or MOWER_ART
			local icon = sprites.get(art)
			local iw, ih = sprites.size(art)
			local bottom = board:screen_y(mower.x, board:row_bottom(row))
			local slot = mower_slot(self, row, water)
			if slot then
				-- 骨骼按脚底中心对齐：陆路压 6px 贴地，水路在格内垂直居中。
				-- 水平方向沿用 mower.x（碰撞点）当锚点，包围盒中心离原点不到 0.2u。
				local y = water and (bottom - (board.ch - slot.height) / 2) or (bottom - 6)
				slot.rig:draw(batch, mower.x, y)
			elseif icon and iw > 0 and ih > 0 then
				local s = math.min(mw / iw, mh / ih)
				local x = right + (mower.x - home) - iw * s
				local y = water and bottom - (board.ch + ih * s) / 2 or bottom - 6 - ih * s
				batch:layer(s, x, y)
				batch:add(icon, 0, 0)
				batch:layer()
			elseif not water then
				local x = mower.x - 2
				batch:add(self.mower_body, x, bottom - 40)
				batch:add(self.mower_top, x, bottom - 36)
			end
		end
	end
end

function M:draw_projected_mowers(batch, projection)
	for _, mower in ipairs(self.world.mowers) do
		if not mower.used or mower.active then
			local water = self.board:row_is_water(mower.row)
			local slot = mower_slot(self, mower.row, water)
			local x, y = projection:foot(mower.x, self.board:row_bottom(mower.row))
			local fit = math.min(projection.cw, projection.ch) * (water and 0.72 or 0.66)
			if slot then
				batch:layer(1, -math.pi / 2, x, y)
				slot.rig:draw(batch, 0, 0, fit / slot.height)
				batch:layer()
			else
				local name = water and POOL_CLEANER_ART or MOWER_ART
				local art = sprites.get(name)
				local w, h = sprites.size(name)
				if art and w > 0 and h > 0 then
					batch:layer(fit / math.max(w, h), -math.pi / 2, x, y)
					batch:add(art, -w / 2, -h / 2)
					batch:layer()
				end
			end
		end
	end
end

local function draw_rolling_sprite(batch, name, x, y, size, angle)
	local id = sprites.get(name)
	local w, h = sprites.size(name)
	if id and w > 0 and h > 0 then
		local scale = size / math.max(w, h)
		batch:layer(scale, angle or 0, x, y)
		batch:add(id, -w / 2, -h / 2)
		batch:layer()
		return true
	end
end

local function draw_projectiles(self, batch, world)
	local art = self:visual_assets()
	local board = world.board
	for _, bomb in ipairs(world.kirov_bombs) do
		local y = board:screen_y(bomb.x, bomb.y - board:physics_y(bomb.x, 0))
		if not art.clay or not draw_rolling_sprite(batch, art.equipment.bomb, bomb.x, y, 38) then
			self.kirov_bomb:draw(batch, bomb.x - 16, y - 13)
		end
	end
	for _, p in ipairs(world.projectiles) do
		local x, y = self.actors:shot_position(world, p, p.x, world.board:screen_y(p.x, p.y))
		if p.kind == "cherry" and not art.clay then
			self.bullet_cherry:draw(batch, x - 11, y - 11)
			goto next_projectile
		elseif p.kind == "sun_pea" then
			-- 豌豆向日葵的阳光弹是真正的太阳：三层同心贴图，不能只画 Sun1 亮球（否则是个圆球）。
			if not sun_art.draw(batch, x, y, 26) then
				self.bullet_pea:draw(batch, x - 10, y - 10)
				self.bullet_glow_pea:draw(batch, x - 5, y - 5)
			end
			goto next_projectile
		elseif p.kind == "trident" then
			if art.clay and draw_rolling_sprite(batch, art.equipment.trident, x, y, 64, p.angle or math.pi) then
				goto next_projectile
			end
			batch:layer(1, p.angle or math.pi, x, y)
			self.trident_shaft:draw(batch, -28, -2.5)
			for prong = -1, 1 do
				self.trident_prong:draw(batch, 11, prong * 6 - 2)
			end
			batch:layer()
			goto next_projectile
		end
		local name, base, angle = ClayFX.projectile(art, p, false)
		local size = base * (1 + 0.06 * math.sin(x * 0.11 + (p.row or 0)))
		if draw_rolling_sprite(batch, name, x, y, size, angle) then
			goto next_projectile
		elseif p.kind == "snow" then
			batch:add(self.bullet_snow, x - 10, y - 10)
			batch:add(self.bullet_glow_snow, x - 5, y - 5)
		else
			batch:add(self.bullet_pea, x - 10, y - 10)
			batch:add(self.bullet_glow_pea, x - 5, y - 5)
		end
		::next_projectile::
	end
end

local function draw_rolling_balls(self, batch, world)
	local board = world.board
	for _, ball in ipairs(world.rolling_balls) do
		if ball.life > 0 then
			local radius = board.cw * 0.32
			local y = board:screen_y(ball.x, ball.y - board.ch * 0.45)
			draw_rolling_sprite(batch, self:visual_assets().rolling[ball.kind], ball.x, y, radius * 2, ball.x / radius)
		end
	end
end

local fertilizer_marker
local function draw_equipment_item(self, batch, kind, x, y)
	local gear = self:visual_assets().equipment
	if kind == "fertilizer" and not gear.fertilizer then
		local c = theme.colors
		fertilizer_marker = fertilizer_marker or theme.pill(94, 30, c.cream)
		fertilizer_marker:draw(batch, x - 47, y - 15)
		text.draw(batch, 2, i18n.t "battle.fertilizer", x - 47, y - 15, 94, 30, c.text_ink)
	else
		draw_rolling_sprite(batch, gear[kind], x, y, 58)
	end
end

local function draw_equipment(self, batch, world)
	for _, part in ipairs(world.equipment) do
		if not part.held_by and (part.kind == "fertilizer" or part.life >= 4 or math.floor(part.life * 6) % 2 == 0) then
			draw_equipment_item(self, batch, part.kind, part.x, world.board:screen_y(part.x, part.y))
		end
	end
end

local function player_slot(self)
	return self.host and self.host.slot or 1
end

local function held_equipment(self)
	return self.world.held_equipment[player_slot(self)]
end

local function draw_suns(self, batch, world)
	for _, sun in ipairs(world.suns) do
		local y = world.board:screen_y(sun.x, sun.y)
		if sun.coin and self.coin_marker then
			if not (self:visual_assets().clay and Coin.draw(batch, sun, world.time, sun.x, y)) then
				local scale = sun.auto_scale and sun.auto_scale / Rules.adventure_coin.base_scale or 1
				batch:layer(scale, sun.x - 31 * scale, y - 17 * scale)
				self.coin_marker:draw(batch, 0, 0)
				text.draw(batch, 2, tostring(sun.value), 0, 0, 62, 34, theme.colors.text_ink)
				batch:layer()
			end
		else
			local scale = sun.auto_scale and sun.auto_scale / Rules.adventure_sun.scales[Rules.sky_sun_value] or 1
			-- 三层星芒太阳；图集本帧还没到时退回一个黄圆。
			if not sun_art.draw(batch, sun.x, y, SUN_SIZE * scale) then
				batch:layer(scale, sun.x - 26 * scale, y - 26 * scale)
				batch:add(self.sun_bg, 0, 0)
				batch:layer()
			end
		end
	end
end

-- 收阳光的表现：逻辑层立即入账，这里只负责从原地飞回 HUD。
local function spawn_sun_fly(self, x, y, value)
	local tx, ty = Hud.sun_target()
	self.sun_fly[#self.sun_fly + 1] = {
		x = x, y = self.board:screen_y(x, y), tx = tx, ty = ty, t = 0, value = value or 25,
	}
end

local function update_sun_fly(self, dt)
	for i = #self.sun_fly, 1, -1 do
		local f = self.sun_fly[i]
		f.t = f.t + dt
		if f.t >= SUN_FLY_TIME then
			-- 每一颗落地就补自己那份；飞行期间花钱时用 min 夹住，不能显示超过实有值。
			self.sun_shown = math.min(self.world.sun, self.sun_shown + f.value)
			table.remove(self.sun_fly, i)
		end
	end
	-- 全部落地后才让 HUD 数字追上真实值；飞行中种植物花钱也不会把旧数字回退。
	if #self.sun_fly == 0 then
		self.sun_shown = self.world.sun
	end
end

local function draw_sun_fly(self, batch)
	for _, f in ipairs(self.sun_fly) do
		local u = math.min(1, f.t / SUN_FLY_TIME)
		local e = u * u * (3 - 2 * u)
		local x = f.x + (f.tx - f.x) * e
		local y = f.y + (f.ty - f.y) * e + SUN_FLY_ARC * math.sin(u * math.pi)
		local size = SUN_SIZE * (1 - 0.5 * e)
		if not sun_art.draw(batch, x, y, size) then
			batch:add(self.sun_bg, x - 26, y - 26)
		end
	end
end

local function draw_tool_cursor(self, batch, sprite, offset_y)
	local id = sprites.get(sprite)
	if not id then
		return
	end
	local w, h = sprites.size(sprite)
	local s = 70 / h
	batch:layer(s, self.mx - w * s / 2, self.my - h * s + (offset_y or 0))
	batch:add(id, 0, 0)
	batch:layer()
end

-- 以握把为轴，锤面在命中帧贴住输入点。两种布局共用逻辑时钟和回弹。
function M:draw_hammer(batch, projection, mx, my)
	local w = self.world
	if not self.hud.hammer_icon or w.state ~= "playing" then return end
	local strike, hit = w.hammer_strike, self.hammer_impact
	local x, y, angle
	if strike or hit and w.time - hit.time < 0.16 then
		local target = strike or hit
		if projection then
			x, y = projection:surface_point(target.x, target.y)
		else
			x, y = target.x, self.board:screen_y(target.x, target.y)
		end
		if strike then
			local u = math.max(0, math.min(1, 1 - (strike.at - w.time) / Rules.hammer.windup))
			angle = 0.18 - (math.pi / 2 + 0.18) * u * u
		else
			local u = math.max(0, (w.time - hit.time) / 0.16)
			angle = -math.pi / 2 + 0.48 * math.sin(math.pi * u / 2)
		end
	elseif self.tool == "hammer" and mx and my then
		if projection then
			if not projection:cell_at(mx, my) then return end
		elseif not self.board:screen_cell_at(mx, my) then return end
		x, y, angle = mx, my, -0.48
	else
		return
	end
	local id = sprites.get(self.hud.hammer_icon)
	if not id then return end
	local width, height = sprites.size(self.hud.hammer_icon)
	local s = (projection and 88 or 108) / height
	batch:layer(s, angle, x + height * 0.65 * s, y - width * 0.5 * s)
	batch:add(id, -width / 2, -height * 0.88)
	batch:layer()
end

local function draw_tool_cursor_screen(self, batch)
	self:draw_hammer(batch, nil, self.mx, self.my)
	local strike = self.world.hammer_strike
	if strike and self.world.state == "playing" then
		self.hammer_marker:draw(batch, strike.x - 14, self.board:screen_y(strike.x, strike.y) - 14)
	end
	local part = held_equipment(self)
	if part then
		draw_equipment_item(self, batch, part.kind, self.mx, self.my)
	elseif self.tool == "shovel" then
		draw_tool_cursor(self, batch, "fx_shovel", 16)
	elseif self.tool == "glove" then
		draw_tool_cursor(self, batch, "fx_glove", 0)
	elseif self.tool == "gold_coffee" and self.hud.coffee_icon then
		draw_tool_cursor(self, batch, self.hud.coffee_icon, 0)
	elseif self.tool == "hammer" and self.board:screen_cell_at(self.mx, self.my) then
		self.hammer_marker:draw(batch, self.mx - 14, self.my - 14)
	end
end

local function draw_zombie_status(self, batch, world)
	local art = self:visual_assets()
	local butter = sprites.get(art.projectiles.butter)
	local target = sprites.get(art.equipment.target or "p16676")
	for _, z in ipairs(world.zombies) do
		if z.state ~= "die" then
			local y = self.board:screen_y(z.x, z.y) - (z.flying and 26 * self.actors.cell_scale or 0)
			if z == world.kelp_demo or world.heat_lesson == 2 then
				text.draw(batch, 4, tostring(math.ceil(z.hp)), z.x - 96, y - self.actors.zombie_h - 45,
					192, 34, theme.colors.text_ink)
			end
			if (z.freeze_timer or 0) > 0 then
				self.ice_block:draw(batch, z.x - self.ice_w / 2, y - self.ice_h)
			elseif z.cold and (z.slow_timer or 0) > 0 then
				self.cold_aura:draw(batch, z.x - self.cold_w / 2, y - self.cold_h)
			elseif z.red_heat then
				self.heat_aura:draw(batch, z.x - self.cold_w / 2, y - self.cold_h)
			end
			if butter and (z.butter_timer or 0) > 1e-9 then
				local w, h = sprites.size(art.projectiles.butter)
				local scale = w > 0 and 34 / w or 1
				batch:layer(scale, z.x - w * scale / 2, y - self.actors.zombie_h * 0.76 - h * scale / 2)
				batch:add(butter, 0, 0)
				batch:layer()
			end
		end
		if target and z.bungi_col and z.state ~= "die" then
			local y = self.board:screen_y(z.x, z.y) - self.board.ch * 0.45
			if art.clay then
				draw_rolling_sprite(batch, art.equipment.target, z.x, y, 64)
			else
				batch:layer(1.6, z.x - 20, y - 21)
				batch:add(target, 0, 0)
				batch:layer()
			end
		end
	end
end

local function draw_ladders(self, batch, world)
	local ladder = self:visual_assets().equipment.ladder
	local art = sprites.get(ladder)
	if not art then
		return
	end
	local w, h = sprites.size(ladder)
	if h == 0 then
		return
	end
	local s = world.board.ch * 0.7 / h
	for row = 1, world.board.rows do
		for col = 1, world.board.cols do
			local plant = world.ladders[col * 100 + row]
			if plant then
				local foot = self.board:screen_y(plant.x, plant.y)
				batch:layer(s, plant.x - w * s / 2, foot - h * s)
				batch:add(art, 0, 0)
				batch:layer()
			end
		end
	end
end

local function draw_hover(self, batch)
	local equipment = held_equipment(self)
	if equipment or self.tool == "shovel" or self.tool == "fertilizer"
		or self.tool == "gold_coffee" or self.tool == "cannon" then
		local col, row = self.board:screen_cell_at(self.mx, self.my)
		if col then
			local x, y = self.board:screen_cell_rect(col, row)
			local ok
			if equipment then
				ok = self.world:equipment_target(col, row, player_slot(self))
			elseif self.tool == "fertilizer" then
				ok = self.world:can_fertilize(col, row)
			elseif self.tool == "gold_coffee" then
				ok = self.world:can_gold_coffee(col, row)
			elseif self.tool == "cannon" then
				ok = self.cannon_from and self.world:cannon_is_ready(self.cannon_from.col, self.cannon_from.row)
			else
				ok = self.world:plant_at(col, row) ~= nil
			end
			batch:add(ok and self.hover or self.hover_bad, x + 3, y + 3)
		end
		return
	end
	if self.tool == "glove" then
		local col, row = self.board:screen_cell_at(self.mx, self.my)
		if col then
			local x, y = self.board:screen_cell_rect(col, row)
			local ok
			if self.glove_from then
				ok = self.world:can_move_plant(self.glove_from.col, self.glove_from.row, col, row)
			else
				ok = self.world:plant_at(col, row) ~= nil
			end
			batch:add(ok and self.hover or self.hover_bad, x + 3, y + 3)
		end
		if self.glove_from then
			local planted = self.world:plant_at(self.glove_from.col, self.glove_from.row)
			if planted then
				local def = Rules.plants[planted.kind]
				local lift = self.actors:height_for(planted.kind, def and def.layer)
				self.actors:draw_ghost(batch, planted.kind, self.mx, self.my + lift * 0.35, false, lift)
			end
		end
		return
	end
	if not self.selected then
		return
	end
	local col, row = self.board:screen_cell_at(self.mx, self.my)
	if self.level.adventure then
		for _, plant in ipairs(self.world.plants) do
			if (plant.col ~= col or plant.row ~= row) and self.world:plant_at(plant.col, plant.row) == plant
				and self.world:can_fuse(plant.col, plant.row, self.selected, self.selected_slot) then
				local x, y = self.board:screen_cell_rect(plant.col, plant.row)
				batch:add(self.hover, x + 3, y + 3)
			end
		end
	end
	if col then
		local ok
		if self.world.iz then
			local can_place, _, spawn_col = self.world:can_place_zombie(self.selected, row, col)
			ok = can_place
			col = spawn_col or col
		else
			ok = self.world:can_plant(col, row, self.selected, false, self.selected_slot)
		end
		local x, y = self.board:screen_cell_rect(col, row)
		batch:add(ok and self.hover or self.hover_bad, x + 3, y + 3)
	end
	-- 手上那张卡对应实体跟着鼠标走（和客户端一致），格线高亮的是松手后的落点。
	-- 预览用骨架 idle/walk 首帧，尺寸与场上实体同一口径（睡莲/花盆走骨架比例）。
	local def = Rules.plants[self.selected]
	local lift = self.world.iz and self.actors.zombie_h
		or self.actors:height_for(self.selected, def and def.layer)
	self.actors:draw_ghost(batch, self.selected, self.mx, self.my + lift * 0.35,
		self.world.iz, lift)
end

local function smoothstep(u)
	if u <= 0 then
		return 0
	elseif u >= 1 then
		return 1
	end
	return u * u * (3 - 2 * u)
end

-- 入场相机：0~2.15s 先停在右侧，再向左扫，最后回中；最后 0.55s 回 1 倍。
-- 1.35 倍 + 最多 +320 平移，保证 ReversalPool/BigPool 这类背景锚点偏右的
-- 场景也不会在左边露出贴图外的黑边。
local function intro_camera(t)
	local zoom, x = 1.35, 320
	if t >= 0.55 and t < 1.45 then
		x = 320 + (-420 - 320) * smoothstep((t - 0.55) / 0.9)
	elseif t >= 1.45 and t < 2.15 then
		x = -420 + 420 * smoothstep((t - 1.45) / 0.7)
	elseif t >= 2.15 then
		x = 0
		zoom = 1.35 - 0.35 * smoothstep((t - 2.15) / 0.55)
	end
	return zoom, x
end

local function fx_ground(self, y, row)
	row = row or math.ceil((y - self.board.top) / self.board.ch)
	return self.board:row_bottom(math.max(1, math.min(self.board.rows, row)))
end

-- 短命特效：一帧一帧推，播完就删。
function M:spawn_fx(kind, x, y, scale, life, row, delay)
	if not self:visual_assets().effects[kind] then
		return
	end
	self.fx[#self.fx + 1] = {
		kind = kind, x = x, y = self.board:screen_y(x, y), ground_y = fx_ground(self, y, row), t = -(delay or 0),
		life = life or (kind == "muzzle" and 0.12 or 0.28),
		scale = scale or 1,
	}
end

-- 命中飞溅用固定种子的确定性随机：联机对打两边必须飞出同一把豌豆。
-- self.fx_seq 每次命中自增，同一事件序号下重放结果一致。
local function hit_rand(seq, salt)
	return ((seq * 1103515245 + salt * 12345 + 7) % 997) / 997
end

-- 按 HIT_BURST 的粒子参数模拟一次命中：N 颗各自从半径 15px 球面飞散、受重力、末尾缩没。
function M:spawn_hit_burst(kind, x, y, row)
	local cfg = self:visual_assets().bursts[kind] or HIT_BURST.pea
	local sy = self.board:screen_y(x, y)
	self.fx_seq = (self.fx_seq or 0) + 1
	local seq = self.fx_seq
	for i = 1, cfg.count do
		local a = hit_rand(seq, i * 2 - 1) * math.pi * 2
		-- 出生点在半径 15px 的球面：位置沿法线飞出去，和原版 Sphere 发射一致。
		local r = math.sqrt(hit_rand(seq, i * 2)) * HIT_BURST_RADIUS
		self.fx[#self.fx + 1] = {
			kind = "hit_burst",
			cfg = cfg,
			art = cfg.art[1 + (i - 1) % #cfg.art],
			x = x + math.cos(a) * r,
			y = sy + math.sin(a) * r,
			ground_y = fx_ground(self, y, row),
			vx = math.cos(a) * cfg.speed,
			vy = math.sin(a) * cfg.speed,
			t = 0, life = cfg.life,
			-- frameOverTime 的 speedRange 0~1：每颗换图速度随机，慢的停在第一帧。
			morph = hit_rand(seq, 100 + i),
		}
	end
end

local function fx_art(self, name)
	local id = self.fx_art[name]
	if id == nil then
		id = sprites.get(name)
		if id == nil and sprites.known(name) then
			return nil      -- 图集里有但本帧还没载入：不要缓存成“永远没有”
		end
		id = id or false
		self.fx_art[name] = id
	end
	return id or nil
end

local function update_fx(self, dt)
	for i = #self.pole_drops, 1, -1 do
		local d = self.pole_drops[i]
		d.t = d.t + dt
		if d.t >= POLE_DROP_LIFE then
			table.remove(self.pole_drops, i)
		end
	end
	for i = #self.fx, 1, -1 do
		local e = self.fx[i]
		e.t = e.t + dt
		if e.radial then
			ClayFX.expand(e, self.board)
		elseif e.kind == "hit_burst" then
			e.x = e.x + e.vx * dt
			e.vy = e.vy + HIT_BURST_GRAVITY * dt
			e.y = e.y + e.vy * dt
		end
		if e.t >= e.life then
			table.remove(self.fx, i)
		end
	end
end

-- 掉杆平躺在草坪上，画在植物和僵尸之下（贴地）。
local function draw_pole_drops(self, batch)
	local unit = self.board.cw * 1.25 / 1.35
	for _, d in ipairs(self.pole_drops) do
		for _, piece in ipairs(self:visual_assets().poles) do
			local id = fx_art(self, piece.art)
			if id then
				local w, h = sprites.size(piece.art)
				batch:layer(unit / 100, 0, d.x + piece.dx * unit, d.y - h * unit / 200)
				batch:add(id, -w / 2, -h / 2)
				batch:layer()
			end
		end
	end
end

local function draw_fx(self, batch)
	for _, e in ipairs(self.fx) do
		local frames = self:visual_assets().effects[e.kind]
		if e.kind == "lantern_laser" then
			local scale = (e.end_x - e.x) / self.lantern_beam.w
			if scale > 0 then
				batch:layer(scale, e.x, e.y)
				self.lantern_beam:draw(batch, 0, -self.lantern_beam.h / 2)
				batch:layer()
			end
		elseif frames and e.t >= 0 then
			local u = e.t / e.life
			local idx = math.min(#frames, math.floor(u * #frames) + 1)
			local name = frames[idx]
			local icon = fx_art(self, name)
			if icon then
				local iw, ih = sprites.size(name)
				local s = e.scale
				if e.kind == "muzzle" then
					s = s * (1 - 0.45 * u)
				elseif e.kind == "explode" then
					s = s * (1 + 0.8 * u)
				end
				batch:layer(s, e.x - iw * s / 2, e.y - ih * s / 2)
				batch:add(icon, 0, 0)
				batch:layer()
			end
		elseif e.kind == "hit_burst" then
			local u = e.t / e.life
			local art = e.cfg.art
			local idx = 1
			if #art > 1 then
				idx = math.min(#art, math.floor(u * e.morph * #art) + 1)
			end
			local name = art[idx]
			local icon = fx_art(self, name)
			if icon then
				local iw, ih = sprites.size(name)
				-- 原版 size over lifetime 从 1 收到 0；粒子大小由 startSize 定，与精灵分辨率无关。
				local hgt = e.cfg.size * (1 - u)
				local s = ih > 0 and hgt / ih or 0
				batch:layer(s, e.x - iw * s / 2, e.y - ih * s / 2)
				batch:add(icon, 0, 0)
				batch:layer()
			end
		end
	end
end

-- 固定种子的确定性随机：同一帧重放/截图逐像素可复现，回归也能断言取值范围。
-- 不用 math.random，避免回放与帧同步的抖动。
local function dirt_rand(i, salt)
	return ((i * 1103515245 + salt * 12345 + 7) % 997) / 997
end

-- 种植崩土：种子落土时从格子底部崩一把土块（客户端 ParticleType.Dirt 粒子），
-- 中间抛得高、两边斜着飞，再落回植株脚下。纯表现层，不进 World / 帧同步。
-- 高度按株高缩放（泳池 6 行格子更高，土要跟着抛得更远），横向按格宽缩放。
function M:spawn_dirt(x, y)
	local ph = self.actors and self.actors.plant_h or 118
	local kv = ph / 118                                  -- 120 格高基准的株高即 118
	local kh = (self.board and self.board.cw or 160) / 160
	for i = 1, DIRT_COUNT do
		local u = (i - 1) / (DIRT_COUNT - 1)
		local dir = u * 2 - 1                             -- -1..1：0 直上，±1 斜抛
		local big = (i % 4) == 0                          -- 9 颗里混 2 颗大土做层次
		self.dirt[#self.dirt + 1] = {
			art = big and DIRT_BIG[1 + (i // 4) % #DIRT_BIG]
				or DIRT_SMALL[1 + (i * 2) % #DIRT_SMALL],
			x = x + dir * 14 * kh,
			y = y - 5 * kv,
			ground_y = y,
			world_ground_y = y - self.board:slope_offset(x),
			vx = dir * (80 + 40 * dirt_rand(i, 1)) * kh,
			-- 中间 215+145 ≈ 360px/s（顶点约 0.6 株高），两侧只 215（贴地滚）
			vy = -(215 + 145 * (1 - dir * dir)) * (0.9 + 0.2 * dirt_rand(i, 2)) * kv,
			g = DIRT_GRAVITY * kv,
			rot = (dirt_rand(i, 3) - 0.5) * 1.2,      -- 初始倾角，免得一排土块齐刷刷正立
			spin = (dirt_rand(i, 4) - 0.5) * 5.0,
			t = 0,
			life = 0.46 + 0.16 * dirt_rand(i, 5),
			scale = big and (0.34 + 0.10 * dirt_rand(i, 6))
				or (0.72 + 0.28 * dirt_rand(i, 7)),
		}
	end
end

local function update_dirt(self, dt)
	for i = #self.dirt, 1, -1 do
		local d = self.dirt[i]
		d.t = d.t + dt
		if d.t >= d.life then
			table.remove(self.dirt, i)
		else
			d.vy = d.vy + d.g * dt
			d.x = d.x + d.vx * dt
			d.y = d.y + d.vy * dt
			d.rot = d.rot + d.spin * dt
		end
	end
end

local function draw_dirt(self, batch)
	for _, d in ipairs(self.dirt) do
		local id = fx_art(self, d.art)
		if id then
			local w, h = sprites.size(d.art)
			local u = d.t / d.life
			-- batch 只带变换、没有 alpha 通道，末段按缩放收掉，免得整块土突然消失
			local s = d.scale
			if u > 0.72 then
				s = s * (1 - 0.55 * (u - 0.72) / 0.28)
			end
			-- layer(s, r, x, y) 先旋转缩放再加平移：把左上角挪到 (-w/2,-h/2) 即绕图心自转
			batch:layer(s, d.rot, d.x, d.y)
			batch:add(id, -w / 2, -h / 2)
			batch:layer()
		end
	end
end

-- 子弹命中/枪口火光/爆炸都由 World 的事件驱动，不靠逐帧轮询。
function M:fx_from_event(ev)
	if ev.type == "bungi_exit" and self.actors and self.actors.clay then
		self.actors:clay_burst(ev, self.world.time)
		return
	end
	if self.actors and self.actors.clay and ev.type == "summon" and ev.kind == "PresentZombie" then
		self.actors:clay_burst({ kind = ev.kind, x = ev.x, y = self.board:row_bottom(ev.row) }, self.world.time)
	end
	if self.actors and self.actors.clay and ((ev.type == "instant" and ev.kind == "CherryBomb")
		or (ev.type == "pull" and ev.kind == "Tanglekelp")
		or (ev.type == "squash" and ClayActions.lunges[ev.kind])
		or ev.type == "gift_open" or (ev.type == "mine" and (ev.kind == "PotatoMine"
			or ev.kind == "PeaMine" or ev.kind == "PotatoNut"))) then
		self.actors:clay_burst(ev, self.world.time)
		return
	end
	if ev.type == "plant_crushed" then
		self.actors:add_crushed(ev)
	elseif ev.type == "god_plane" then
		self.board = self.world.board
		self.scene = Scenes.get(ev.scene)
		self.bg_name = "bg_" .. tostring(Scenes.art_key(ev.scene or "Day"))
		self.fx, self.dirt, self.sun_fly, self.mower_rigs = {}, {}, {}, {}
		self.sun_shown = self.world.sun
		self.presentation_dirty = true
		toast(self, ("进入第 %d 位面"):format(ev.plane))
	elseif ev.type == "god_boss" then
		toast(self, "领袖来袭：" .. tostring(ev.kind))
	elseif ev.type == "god_fire" then
		self:spawn_fx("explode", ev.x, ev.y, 1.8, 0.45)
	elseif ev.type == "god_treasure" then
		toast(self, ("宝藏僵尸来袭！%d 倍血量与速度"):format(ev.mult or 2))
	elseif ev.type == "god_sun_reactor" then
		self:spawn_fx("flash", ev.x, ev.y, 1.8, 0.4)
		if (ev.meteor or 0) > 0 then
			self:spawn_fx("explode", self.board.left + self.board.cw * 5, self.board.top - self.board.ch * 2.5, 2.6, 0.5)
		end
	elseif ev.type == "god_cannon_meteor" then
		self:spawn_fx("flash", self.board.left + self.board.cw * 5,
			self.board.top - self.board.ch * 2.5, 2.4, 0.45)
		toast(self, "爆破陨石！")
	elseif ev.type == "god_moon_reactor" or ev.type == "god_thunder" or ev.type == "god_prism"
		or ev.type == "god_mecha" or ev.type == "god_big_hammer" then
		self:spawn_fx("flash", ev.x or self.board.left + self.board.cw * 2,
			ev.y or self.board.top - self.board.ch * 2, 1.4, 0.35)
	elseif ev.type == "god_finish" then
		if ev.outcome == "win" then toast(self, ("胜利！获得 %d 诸神币"):format(ev.coins or 0)) end
	elseif ev.type == "gloom_pulse" and self:visual_assets().clay then
		ClayFX.gloom(self, ev)
	elseif ev.type == "shoot" then
		local def = Rules.plants[ev.kind]
		if self:visual_assets().clay and ev.fume_end then
			ClayFX.fume(self, ev, def and def.aoe)
		elseif self:visual_assets().clay and (ClayFX.spore_source(ev.kind) or def and def.projectile == "fume") then
			self:spawn_fx("spore", ev.x, ev.y, 0.85, 0.26, ev.row)
		else
			self:spawn_fx("muzzle", ev.x, ev.y, 1.0, nil, ev.row)
		end
	elseif ev.type == "lantern_laser" then
		self.fx[#self.fx + 1] = {
			kind = "lantern_laser", x = ev.x, y = self.board:screen_y(ev.x, ev.y), end_x = ev.end_x,
			ground_y = fx_ground(self, ev.y, ev.row),
			t = 0, life = 0.3,
		}
	elseif ev.type == "hit" then
		if self:visual_assets().effects[ev.kind] then
			self:spawn_fx(ev.kind, ev.x, ev.y, 1.0, 0.3, ev.row)
		else
			-- 弹道命中走 APK 的 *Splat 粒子（见表头）；缺专用粒子时回退豌豆飞溅。
			self:spawn_hit_burst(ev.winter_melon and self:visual_assets().clay and "winter_melon" or ev.kind, ev.x, ev.y, ev.row)
		end
	elseif ev.type == "explode" then
		self:spawn_fx("explode", ev.x, ev.y, 2.2, 0.5)
	elseif ev.type == "hammer" and self.hud.hammer_icon then
		self.hammer_impact = { x = ev.x, y = ev.y, time = self.world.time }
		self:spawn_fx("flash", ev.x, ev.y, 1.4, 0.35)
		self.fx[#self.fx].surface = true
	elseif ev.type == "gold_power" and self:visual_assets().clay then
		self:spawn_fx("coffee", ev.x, ev.y - self.board.ch * 0.55, 1.12, 0.4)
	elseif ev.type == "hammer" or ev.type == "gold_power" or ev.type == "umbrella" or ev.type == "magnet_flash" then
		self:spawn_fx("flash", ev.x, ev.y, 1.4, 0.35)
	elseif ev.type == "freeze" then
		self:spawn_fx("freeze", ev.x, ev.y, 2.0, 0.4)
	elseif ev.type == "chew" then
		self:spawn_fx("chomp", ev.x, ev.y, 1.3, 0.3)
	elseif ev.type == "squash" then
		self:spawn_fx(self:visual_assets().clay and "dust" or "explode", ev.x, ev.y, 1.6, 0.4, ev.row)
	elseif ev.type == "mine" then
		self:spawn_fx("explode", ev.x, ev.y, 1.4, 0.4)
	elseif ev.type == "pull" or ev.type == "splash" then
		self:spawn_fx("splash", ev.x, ev.y, 0.9, 0.4)
	elseif ev.type == "charm" then
		self:spawn_fx("charm", ev.x, ev.y, 1.6, 0.45)
	elseif ev.type == "sun_collect" then
		local credited = ev.credited or ev.value
		if ev.arrived then
			self.sun_shown = math.min(self.world.sun, self.sun_shown + credited)
		else
			spawn_sun_fly(self, ev.x, ev.y, credited)
		end
	elseif ev.type == "upgrade" then
		self:spawn_fx("flash", ev.col and self.board:col_center(ev.col) or ev.x,
			ev.row and self.board:row_bottom(ev.row) or ev.y, 1.0, 0.45)
	elseif ev.type == "pole_drop" then
		-- 撑杆落地丢杆：断杆平躺在落点草坪上，约 0.1 秒后消失（MuMu 实测）。
		self.pole_drops[#self.pole_drops + 1] = {
			x = ev.x, y = self.board:screen_y(ev.x, self.board:row_bottom(ev.row)), t = 0,
		}
	end
end

-- 真缺美术的实体：草绿占位块 + 名字，至少看得见种在哪一格。
local function draw_placeholder(self, batch, plant, foot)
	local p = self.placeholder
	local x = plant.x - p.w / 2
	local y = foot - p.h
	p:draw(batch, x, y)
	local def = Rules.plants[plant.kind]
	local name = i18n.unit_name(plant.kind, def and def.name or plant.kind)
	text.draw(batch, 2, name, plant.x - self.board.cw / 2, y - 26, self.board.cw, 24, "F6EFD2")
end

local function draw_intro(self, batch)
	if not self.intro_active then
		return
	end
	local t = self.intro_t
	for _, phase in ipairs(INTRO_TEXT) do
		local u = (t - phase.at) / 0.46
		if u >= 0 and u < 1 then
			-- 0.6 倍弹出到 1.05，再轻轻收回 1.0
			local scale = (u < 0.35) and (0.6 + 0.45 * smoothstep(u / 0.35)) or (1.05 - 0.05 * smoothstep((u - 0.35) / 0.65))
			local cx, cy = config.design.w / 2, config.design.h / 2 - 40
			batch:layer(scale, 0, cx * (1 - scale), cy * (1 - scale))
			text.draw(batch, 3, i18n.t(phase.key), 0, cy - 110, config.design.w, 220,
				theme.colors.text_lime)
			batch:layer()
			break
		end
	end
end

local function draw_tips(self, batch)
	if not self.tips or self.intro_active or self.paused or not self.tips_panel then
		return
	end
	batch:add(self.overlay, 0, 0)
	self.tips_panel.draw(batch)
	local c = theme.colors
	local page = self.tips.pages[self.tips.page] or ""
	text.draw(batch, 5, i18n.t "battle.tips_title", TIP_X, TIP_Y + 24, TIP_W, 60, c.text_ink)
	text.draw(batch, 4, page, TIP_X + 44, TIP_Y + 100, TIP_W - 88, TIP_H - 210, c.text_ink, "l")
	local footer
	if self.tips.page < #self.tips.pages then
		footer = i18n.t("battle.tips_page", self.tips.page, #self.tips.pages)
	else
		footer = i18n.t "battle.tips_close"
	end
	text.draw(batch, 4, footer, TIP_X, TIP_Y + TIP_H - 88, TIP_W, 48, c.text_dim)
end

local function god_plant_label(name)
	local st = God.plant_stat(name)
	return (st and st.name) or name
end

local function god_menu_layout(self)
	local menu = self.world.god.menu
	local opts = menu and menu.options or {}
	local count = math.max(1, #opts)
	local box_w = 1240
	local row_h = 104
	local box_h = math.min(920, 190 + count * row_h + 86)
	local box_x = (config.design.w - box_w) / 2
	local box_y = math.max(60, (config.design.h - box_h) / 2)
	local top = box_y + 118
	local rows = {}
	for i = 1, #opts do
		rows[i] = { x = box_x + 30, y = top + (i - 1) * row_h, w = box_w - 60, h = row_h - 14 }
	end
	local refresh = { x = box_x + box_w - 330, y = box_y + box_h - 70, w = 280, h = 52 }
	return { box_x = box_x, box_y = box_y, box_w = box_w, box_h = box_h,
		rows = rows, refresh = refresh }
end

local function god_cmd(self, cmd)
	local ok, reason = Host.apply_cmd(self.world, cmd)
	if not ok and type(reason) == "string" then
		toast(self, reason)
	end
	return ok, reason
end

function M:god_command(cmd)
	local ok, reason = god_cmd(self, cmd)
	audio.play(ok and "select" or "error")
	return ok, reason
end

-- 诸神状态里的业火与战术行：横竖版共用，避免两种呈现写出不同口径。
function M:god_fire_text()
	local god = self.world.god
	if not god then return nil end
	local fire
	if god.fire_level > 0 then
		fire = ("业火 Lv%d %s"):format(god.fire_level,
			god.fire_cd <= 0 and "就绪" or ("%.1fs"):format(god.fire_cd))
	else
		fire = "业火未获得"
	end
	local tactic_parts = {}
	local function add_tactic(label, level)
		if (level or 0) > 0 then tactic_parts[#tactic_parts + 1] = ("%s%d"):format(label, level) end
	end
	add_tactic("木桩", god.stump_tier)
	add_tactic("烈阳", god.sun_reactor)
	add_tactic("战锤", god.war_hammer)
	add_tactic("裂空", god.split_air)
	add_tactic("明月", god.moon_reactor)
	add_tactic("硬化", god.hardening)
	add_tactic("交易", god.tactics["交易"])
	add_tactic("宝藏", god.treasure)
	add_tactic("光棱", god.prism)
	add_tactic("天罚", god.thunder)
	add_tactic("全能", god.omni)
	add_tactic("铁卫", god.iron_guard)
	if #tactic_parts > 0 then
		fire = fire .. "  " .. table.concat(tactic_parts, " ")
	end
	return fire
end

-- 诸神结算文案：返回正文与提示，横竖版共用。
function M:god_result_text()
	local god = self.world.god
	if not god then return nil, nil end
	if god.finish_reason == "abandon" then
		return "已主动放弃 · 本局获得 0 诸神币", nil
	end
	local message = ("本局获得 %d 诸神币 · 第 %d 位面 第 %d 波"):format(
		god.finish_coins or 0, god.plane, god.wave)
	local hint
	if self.world.state == "won" then
		hint = god.endless and "无尽每轮 25 币已即时结算" or i18n.t "god.trophy_hint"
	else
		hint = "第 15 波起战败按累计波数结算部分奖励"
	end
	return message, hint
end

local function god_menu_click(self, x, y)
	local god = self.world.god
	local menu = god and god.menu
	if not menu then return false end
	local L = god_menu_layout(self)
	for i, row in ipairs(L.rows) do
		if x >= row.x and x <= row.x + row.w and y >= row.y and y <= row.y + row.h then
			if menu.kind == "recruit" then
				god_cmd(self, { k = "god_recruit", index = i })
			else
				god_cmd(self, { k = "god_choose", index = i })
			end
			audio.play "select"
			return true
		end
	end
	local r = L.refresh
	if menu.can_refresh ~= false and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h then
		local ok = god_cmd(self, { k = "god_refresh" })
		audio.play(ok and "select" or "error")
		return true
	end
	return true
end

local function draw_god_hud(self, batch)
	local god = self.world.god
	if not god or not self.god_panel then return end
	self.god_panel.draw(batch)
	local px, py = 973, 10
	text.draw(batch, 4, ("第 %d 位面 · 第 %d / 100 波"):format(god.plane, god.wave),
		px, py, 400, 32, 0xff572b16, "l")
	text.draw(batch, 2, ("幸运 %d   敌人 %d   植物 %d/5"):format(
		math.floor(god.luck), self.world:alive_zombies(), god:owned_count()),
		px, py + 36, 400, 28, 0xff493823, "l")
	text.draw(batch, 2, ("累计护盾 %d   标准复活 %.1fs"):format(
		god.shield_total, god.standard_ms / 1000), px, py + 64, 400, 28, 0xff493823, "l")
	local fire = self:god_fire_text()
	text.draw(batch, 2, fire, px, py + 92, 400, 28, 0xff493823, "l")
	for _, p in ipairs(self.world.plants) do
		if p.god_slot and not p._removed then
			local x = p.x
			local y = self.board:screen_y(p.x, p.y)
			local label = ("%d/%d"):format(math.ceil(p.hp), math.floor(p.max_hp))
			if (p.shield or 0) > 0 then
				label = label .. ("+%d"):format(math.floor(p.shield))
			end
			text.draw(batch, 1, label, x - 90, y - self.board.ch * 1.18, 180, 22, 0xffffffff)
		end
	end
end

local function draw_god_menu(self, batch, t)
	local god = self.world.god
	local menu = god and god.menu
	if not menu then return end
	local L = god_menu_layout(self)
	local c = theme.colors
	batch:add(self.overlay, 0, 0)
	theme.card(L.box_x - 10, L.box_y, L.box_w + 20, L.box_h, 0xfff4e8c8, 22).draw(batch)
	local title = "诸神的奖励"
	local hint = ("幸运 %d · 还可刷新 %d 次"):format(math.floor(god.luck), menu.refresh or 0)
	if menu.reason == "lucky" then
		title = "幸运奖励"
		hint = "独立炼狱额外窗口 · 刷新 0"
	elseif menu.kind == "recruit" then
		title = "获得新植物"
		hint = "从已解锁的可选植物中选一个 · 刷新 0"
	elseif menu.kind == "expert" then
		title = "专家邀请"
		hint = ("幸运 %d · 还可刷新 %d 次"):format(math.floor(god.luck), menu.refresh or 0)
	end
	text.draw(batch, 5, title, L.box_x + 30, L.box_y + 22, L.box_w - 60, 50, c.text_ink, "l")
	text.draw(batch, 2, hint, L.box_x + 30, L.box_y + 74, L.box_w - 60, 30, c.text_dim, "l")
	for i, row in ipairs(L.rows) do
		local item = menu.options[i]
		local o = type(item) == "table" and item or { title = god_plant_label(item), desc = "" }
		theme.chunk(row.w, row.h, 0xfff8efd8, 14):draw(batch, row.x, row.y)
		text.draw(batch, 4, o.title or "", row.x + 24, row.y + 8, row.w - 48, 36, c.text_ink, "l")
		text.draw(batch, 2, o.desc or "", row.x + 24, row.y + 46, row.w - 48, 38, c.text_dim, "l")
	end
	local r = L.refresh
	local enabled = menu.can_refresh ~= false and (menu.refresh or 0) > 0
	theme.chunk(r.w, r.h, enabled and 0xffb7e38a or 0xffc9c2b2, 14):draw(batch, r.x, r.y)
	text.draw(batch, 4, ("刷新（%d）"):format(menu.refresh or 0), r.x, r.y, r.w, r.h, c.text_ink)
end

local function draw_god_result(self, batch)
	local c = theme.colors
	local god = self.world.god
	local won = self.world.state == "won"
	batch:add(self.overlay, 0, 0)
	self.panel.draw(batch)
	local px, py = panel_pos()
	text.draw(batch, 7, won and i18n.t "battle.win" or i18n.t "battle.lose",
		px, py + 36, PANEL_W, 120, c.text_ink)
	if god.finish_reason == "abandon" then
		text.draw(batch, 4, "已主动放弃 · 本局获得 0 诸神币", px, py + 170, PANEL_W, 40, c.text_dim)
	else
		local message, hint = self:god_result_text()
		text.draw(batch, 4, message, px, py + 170, PANEL_W, 40, c.text_ink)
		if hint then
			text.draw(batch, 2, hint, px, py + 222, PANEL_W, 36, c.text_dim)
		end
	end
end

local function draw_overlay(self, batch, t)
	if self.world.state == "playing" and not self.paused then
		return
	end
	if self.world.god and not self.paused then
		draw_god_result(self, batch)
		return
	end
	batch:add(self.overlay, 0, 0)
	self.panel.draw(batch)
	local px, py = panel_pos()
	local c = theme.colors
	-- 暂停版面（卡片 400 高）：标题 52..192、提示 208..252、按钮行 278..354，
	-- 上下留白 52 / 46 大致对称。结算沿用原来的标题位置。
	-- 标题框给到 140/150 高：英文长句（如 The zombies ate your brain）会换两行，
	-- 单行中文 72px 居中也在框内，不会压到下面的副标题。
	if self.paused then
		self.settings_button:draw(batch, t)
		text.draw(batch, 7, i18n.t "battle.paused", px, py + 52, PANEL_W, 140, c.text_ink)
		text.draw(batch, 5, i18n.t "battle.pause_hint", px, py + 208, PANEL_W, 44, c.text_dim)
	elseif self.world.state == "won" then
		text.draw(batch, 7, i18n.t "battle.win", px, py + 36, PANEL_W, 150, c.text_ink)
		local message = i18n.t "battle.win_sub"
		local rewards = self.adventure_rewards
		if self.adventure_save_failed then
			message = i18n.t "adventure.save_failed"
		elseif rewards and rewards[1] == "glove" then
			message = i18n.t "adventure.glove_reward"
		elseif rewards and rewards[1] == "fertilizer" then
			message = i18n.t "adventure.fertilizer_reward"
		elseif rewards and rewards[1] == "hammer" then
			message = i18n.t "adventure.hammer_reward"
		elseif rewards and #rewards > 3 then
			local names = {}
			for i, reward in ipairs(rewards) do
				names[i] = i18n.unit_name(reward, Rules.plants[reward].name)
			end
			local separator = i18n.t "adventure.reward_separator"
			text.draw(batch, 2, i18n.t("adventure.reward", table.concat(names, separator, 1, 3)),
				px, py + 181, PANEL_W, 32, c.text_dim)
			message = table.concat(names, separator, 4)
			text.draw(batch, 2, message, px, py + 214, PANEL_W, 32, c.text_dim)
			message = nil
		elseif rewards and #rewards > 0 then
			local names = {}
			for i, reward in ipairs(rewards) do
				names[i] = i18n.unit_name(reward, Rules.plants[reward].name)
			end
			message = i18n.t("adventure.reward", table.concat(names, i18n.t "adventure.reward_separator"))
		end
		if message then
			text.draw(batch, 5, message, px, py + 196, PANEL_W, 44, c.text_dim)
		end
	else
		text.draw(batch, 7, i18n.t "battle.lose", px, py + 36, PANEL_W, 150, c.text_ink)
		text.draw(batch, 5, i18n.t "battle.lose_sub", px, py + 196, PANEL_W, 44, c.text_dim)
	end
	if self.world.state ~= "playing" then
		text.draw(batch, 2, i18n.t "battle.result_hint", px, py + 246, PANEL_W, 36, c.text_dim)
	end
	-- 暂停按钮压在提示之上，仍在卡片内部
	if self.paused and self.pause_buttons then
		for _, b in ipairs(self.pause_buttons) do
			b:draw(batch, t)
		end
	end
end

local function prepare_adventure_result(self)
	local cleared = Save.adventure_cleared()
	if cleared ~= self.adventure_progress or self.adventure_stage ~= Adventure.resume(cleared) then
		return
	end
	self.adventure_claim = cleared + 1
	self.adventure_next = Adventure.resume(self.adventure_claim)
	if Adventure.round(cleared) == 1 then
		self.adventure_rewards = Adventure.rewards(self.adventure_stage)
	end
end

function M:ensure_result(app)
	if self.result_buttons then
		return self.result_buttons
	end
	local px, py = panel_pos()
	local won = self.world.state == "won"
	if self.world.god then
		local god = self.world.god
		self.result_buttons = {
			Button.new {
				x = px + 40, y = py + 300, w = 320, h = 76,
				label = won and i18n.t "god.claim" or i18n.t "battle.retry",
				on_click = function()
					audio.play "click"
					if won then
						if god.pending_clear then
							if not god:claim_trophy() then
								toast(self, i18n.t "adventure.save_failed")
								return
							end
						end
						app:switch "god_select"
					else
						self:restart(app)
					end
				end,
			},
			Button.new {
				x = px + 420, y = py + 300, w = 320, h = 76,
				label = i18n.t "god.back_select",
				color = theme.colors.mint,
				hover = theme.colors.mint_hi,
				press = theme.colors.mint_lo,
				on_click = function()
					audio.play "click"
					app:switch "god_select"
				end,
			},
		}
		return self.result_buttons
	end
	-- 联机局不提供「下一关」：两端同一局打完就回联机页，避免单端重开跑偏。
	local nxt = won and not self.match and not self.almanac_return and self.stage_id
		and Challenges.next_stage(self.stage_id, self.level.kind) or nil
	local next_adventure = won and self.adventure_stage and
		(self.adventure_next or Adventure.next_stage(self.adventure_stage))
	local first_label
	local back_label = i18n.t "battle.back_select"
	if self.match then
		first_label = i18n.t "battle.match_back"
	elseif self.almanac_return then
		first_label = i18n.t "battle.retry"
		back_label = i18n.t "battle.back_almanac"
	elseif self.adventure_stage then
		first_label = won and (next_adventure and i18n.t "battle.next" or i18n.t "adventure.back")
			or i18n.t "battle.retry"
		if self.adventure_save_failed then
			first_label = i18n.t "adventure.save_retry"
		elseif self.adventure_claim then
			first_label = i18n.t "adventure.claim"
		elseif next_adventure == 1 then
			first_label = i18n.t "adventure.next_round"
		end
		back_label = (next_adventure or self.world.conveyor)
			and i18n.t "adventure.back" or i18n.t "adventure.reselect"
	else
		first_label = nxt and i18n.t "battle.next" or i18n.t "battle.retry"
	end
	self.result_buttons = {
		Button.new {
			x = px + 40,
			y = py + 300,
			w = 320,
			h = 76,
			label = first_label,
			on_click = function()
				audio.play "click"
				if self.match then
					app:switch "match"
					return
				end
				if self.adventure_stage then
					if self.adventure_claim then
						if not Save.complete_adventure(self.adventure_claim) then
							self.adventure_save_failed = true
							self.result_buttons = nil
							self:ensure_result(app)
							return
						end
						self.adventure_claim, self.adventure_save_failed = nil, nil
					end
					if next_adventure then
						local scene = Adventure.is_conveyor(next_adventure) and "battle" or "seed_select"
						app:switch(scene, { adventure_stage = next_adventure })
					elseif won then
						app:switch "main_menu"
					else
						self:restart(app)
					end
					return
				end
				if won and nxt then
					local level = Build.plan(nxt)
					if level then
						Save.mark_play(nxt)
						app:switch("battle", { stage_id = nxt })
						return
					end
				end
				self:restart(app)
			end,
		},
		Button.new {
			x = px + 420,
			y = py + 300,
			w = 320,
			h = 76,
			label = back_label,
			color = theme.colors.mint,
			hover = theme.colors.mint_hi,
			press = theme.colors.mint_lo,
			on_click = function()
				audio.play "click"
				if self.adventure_stage then
					if next_adventure or self.world.conveyor then
						app:switch "main_menu"
					else
						app:switch("seed_select", { adventure_stage = self.adventure_stage })
					end
				else
					self:back_to_stages(app)
				end
			end,
		},
	}
	return self.result_buttons
end

function M:relayout(app)
	self.actors:resize(self.board.ch)
	if self.portrait_view then self.portrait_view:cancel_input() end
	self.selected, self.selected_slot, self.tool, self.glove_from = nil, nil, nil, nil
	self.mx, self.my = -1, -1
	self.pause_buttons = make_pause_buttons(self, app)
	local px, py = panel_pos()
	self.settings_button:set_bounds(px + PANEL_W - 204, py + 16, 180, 48)
	self.settings_button.label = i18n.t "menu.settings"
	self.portrait_view = nil
	if app.portrait and self:portrait_supported() then
		self.portrait_view = require("src.view.portrait_battle").new(self, app)
	elseif self.result_buttons then
		for _, b in ipairs(self.result_buttons) do
			if b.landscape then b:set_bounds(table.unpack(b.landscape)) end
		end
	end
	if app.display_mode == "portrait" and not self:portrait_supported() then
		self.toast, self.toast_t = i18n.t "battle.portrait_fallback", 6
	end
end

function M:resume()
	self.level.auto_sun = not self.match and Save.get("auto_sun", false) == true
	audio.battle_music(self.level.sceneKey or "Day")
end

function M:simulation_dt()
	-- 时停不是暂停：世界、子弹和冷却都继续走，只是按原版提示降低倍速。
	return (self.dt or 1 / 60) * (self.time_stop and TIME_STOP_SCALE or 1)
end

-- 教程关当前提示：横竖版共用同一份判定，避免两种呈现各写一遍而走样。
function M:lesson_text()
	local world, level = self.world, self.level
	local text = PEA_LESSON_TEXT[world.pea_lesson]
	if world.glove_lesson and world.next_wave == 1 then
		text = level.glove_lesson[world.glove_lesson].hint
	elseif world.puff_lesson then
		text = level.puff_lesson[world.puff_lesson].hint
	elseif world.night_lesson then
		text = level.night_lesson.hints[world.night_lesson]
	elseif world.practice_step and world.next_wave == 1 then
		text = PRACTICE_TEXT[level.practice.kind][world.practice_step]
	elseif world.kelp_lesson then
		if world.time < (world.kelp_lesson_until or 0) then
			text = KELP_LESSON_TEXT[world.kelp_lesson]
		end
	elseif world.heat_lesson then
		if world.time < world.heat_lesson_hint_until then
			text = HEAT_LESSON_TEXT[world.heat_lesson]
		end
	elseif (level.kelp_lesson or level.heat_lesson) and world.next_wave == 1 then
		text = "adventure.night_lesson_done"
	elseif world.lumos_lesson then
		text = level.lumos_lesson[world.lumos_lesson].hint
	elseif world.magnet_lesson then
		text = level.magnet_lesson[world.magnet_lesson].hint
	end
	return text
end

function M:frame(app, t)
	local dt = self:simulation_dt()
	local steps = self.time_scale
	perf.begin "logic"
	-- 联机断线/对端离开：网络回调只打标记，这里统一收尾再切回联机页。
	if self.match_exit then
		local reason = self.match_exit
		self.match_exit = nil
		self.match_waiting = false
		if self.match then
			self.match:close()
			self.match = nil
		end
		toast(self, reason)
		app:switch "match"
		return
	end
	if self.match then
		self.match:update(dt)
	end
	local god = self.world.god
	if god then
		god.paused = self.paused
	end
	-- 传送带等计时关在入场时照常开局。分段演示等 HUD 可见后播放首条提示。
	if self.intro_active then
		self.intro_t = self.intro_t + dt
		if self.intro_t >= INTRO_LEN or self.world.state ~= "playing" then
			self.intro_active = false
		end
	end
	if god and not god.started and not self.intro_active and self.world.state == "playing" then
		god:begin()
	end
	if self.opening_hint and not self.intro_active and self.world.state == "playing" then
		toast(self, i18n.t(self.opening_hint), self.level.opening_hint_duration or 10)
		self.opening_hint = nil
	end
	-- tips 等入场大字播完再计时；教程关停 12s，普通关 8s。
	if self.tips and not self.intro_active then
		if self.world.state ~= "playing" then
			self:close_tips()
		else
			self.tips_t = self.tips_t + dt
			if self.tips_t >= (self.level.tutorial and 12 or 8) then
				self:close_tips()
			end
		end
	end
	if not self.paused and not (god and god.menu)
		and not (self.tips and self.level.pause_for_hint)
		and not (self.intro_active and (self.world.lumos_lesson or self.world.magnet_lesson
			or self.world.gold_lesson or self.world.kelp_lesson or self.world.heat_lesson))
		and self.world.state == "playing" then
		for _ = 1, steps do
			if self.host then
				local progressed = self.host:advance()
				-- 联机缺对端输入时不推进世界，给玩家一个明确提示。
				self.match_waiting = self.match ~= nil and progressed == false
				if not progressed then break end
			else
				self.world:tick(dt)
			end
			self:handle_events()
			if self.world.state ~= "playing" then break end
		end
	else
		self.world.events = {}
	end
	local frozen = self.paused or (god and god.menu) or self.world.state ~= "playing"
	self.actors:update(self.world, frozen and 0 or dt * steps)
	update_mowers(self, self.world, frozen and 0 or dt * steps)
	if not self.paused then
		update_fx(self, dt * steps)
		update_dirt(self, dt * steps)
		update_sun_fly(self, dt * steps)
	end

	-- 冒险先显示奖励，点击领取时再写进度。挑战关按用掉的小推车计算星数。
	if not self.rewarded and self.world.state ~= "playing" and (self.stage_id or self.adventure_stage) then
		self.rewarded = true
		if self.world.state == "won" and self.adventure_stage then
			prepare_adventure_result(self)
		elseif self.world.state == "won" then
			local used = 0
			for _, mower in ipairs(self.world.mowers) do
				if mower.used then
					used = used + 1
				end
			end
			Save.mark_cleared(self.stage_id, self.world.time, math.max(1, 3 - used), {
				iz = self.world.iz and true or false,
				mowers_used = used,
				planted = self.world.stats.planted or 0,
			})
			local fresh = Achievements.refresh()
			if #fresh > 0 then
				local a = fresh[1]
				local name = (i18n.lang() == "en" and a.name_en) or a.name
				toast(self, i18n.t("achievements.unlocked", name))
			end
		end
	end
	if self.world.state ~= "playing" then
		self:ensure_result(app)
	end
	if self.debug_client then
		self.debug_client:update(dt)
	end

	if self.toast_t > 0 then
		self.toast_t = self.toast_t - dt
	end

	if self.autoplay and self.world.state == "playing" and not self.paused then
		-- 自动收集阳光（模拟玩家点击，否则经济会断）
		for i = #self.world.suns, 1, -1 do
			self:do_cmd { k = "collect", id = self.world.suns[i].id }
		end
		self.ap_timer = self.ap_timer - dt * steps
		if self.ap_timer <= 0 then
			self.ap_timer = 0.5
			self:autoplay_step()
		end
	end

	if self.dbg then
		self.dbg_timer = self.dbg_timer - dt
		if self.dbg_timer <= 0 then
			self.dbg_timer = 0.25
			local w = self.world
			local perf_line = perf.format()
			print(("[STATE] t=%.1f sun=%d plants=%d zombies=%d alive=%d bullets=%d suns=%d wave=%d/%d killed=%d planted=%d mode=%s state=%s%s"):format(
				w.time, w.sun, #w.plants, #w.zombies, w:alive_zombies(),
				#w.projectiles, #w.suns, w.next_wave - 1, #w.level.waves,
				w.stats.killed, w.stats.planted, w.level.mode or "level", w.state,
				perf_line ~= "" and (" " .. perf_line) or ""))
		end
	end

	perf.finish "logic"

	local batch = app.batch
	perf.begin "draw"
	if self.presentation_dirty then
		self.presentation_dirty = nil
		self:relayout(app)
	end
	if self.portrait_view then
		self.portrait_view:draw(self, app, t)
		perf.finish "draw"
		return
	end
	draw_surround(self, batch)
	-- 背景贴片按网格锚点放大后会向上溢出设计画布（顶部露在顶栏上方），
	-- 世界层统一裁到 1920×1080；HUD 在裁剪之外照常画满。
	if has_clip then
		batch:add(matclip.rect(config.design.w, config.design.h), 0, 0)
	end
	-- 入场相机只作用于世界层，HUD 与大字不跟着扫。
	local zoom, cam_x = 1, 0
	if self.intro_active then
		zoom, cam_x = intro_camera(self.intro_t)
	end
	batch:layer(zoom, 0, (1 - zoom) * config.design.w / 2 + cam_x,
		(1 - zoom) * config.design.h / 2)
	draw_background(self, batch)
	batch:layer()
	-- 顶栏底板/卡片/阳光/暂停画在背景之上、实体之下：原版僵尸在 HUD 上层，
	-- 第 1 行僵尸的头会压过种子槽（底板只覆盖阳光+卡槽，右侧战场完整可见）。
	if not self.intro_active then
		self.hud:draw_band(batch)
		self.hud:draw_top(batch, self.world, self)
		if self.world.god then draw_god_hud(self, batch) end
	end
	-- 实体继续用同一台入场相机
	batch:layer(zoom, 0, (1 - zoom) * config.design.w / 2 + cam_x,
		(1 - zoom) * config.design.h / 2)
	draw_ground_features(self, batch, self.world)
	draw_mowers(self, batch, self.world)
	draw_pole_drops(self, batch)
	self.world:magnet_links(function(a, b)
		local sy = self.board:screen_y(a.x, a.y)
		local dx, dy = b.x - a.x, self.board:screen_y(b.x, b.y) - sy
		local line = self.magnet_line[a.row == b.row and 1 or dx == 0 and 2 or 3]
		local scale = math.sqrt(dx * dx + dy * dy) / line.w
		batch:layer(scale, math.atan(dy, dx), a.x, sy - self.board.ch * 0.44)
		line:draw(batch, 0, -1.5)
		batch:layer()
	end)
	self.actors:draw_plants(batch, self.world, function(b, plant, foot)
		draw_placeholder(self, b, plant, foot)
	end, self.board.cw)
	for _, plant in ipairs(self.world.plants) do
		if plant.wet_until then
			local y = self.board:screen_y(plant.x, plant.y)
			self.wet_marker:draw(batch, plant.x - self.wet_marker.w / 2, y - 7)
		end
	end
	if next(self.world.ladders) then
		draw_ladders(self, batch, self.world)
	end
	self.actors:draw_zombies(batch, self.world)
	if self.actors.clay then self.actors:draw_bursts(batch, self.world) end
	draw_grave_rise(self, batch)
	draw_zombie_status(self, batch, self.world)
	draw_dirt(self, batch)
	draw_rolling_balls(self, batch, self.world)
	draw_projectiles(self, batch, self.world)
	draw_fx(self, batch)
	if self.fog_art then
		if self.fog_clip then
			batch:add(self.fog_clip, self.fog_x, self.board.top)
		end
		FogArt.draw(batch, self.fog_art, self.world.fog, self.world.time)
		if self.fog_clip then
			batch:add(matclip.rect())
		end
	end
	draw_suns(self, batch, self.world)
	draw_equipment(self, batch, self.world)
	if not self.intro_active then
		draw_hover(self, batch)
	end
	batch:layer()
	if not self.intro_active then
		-- 飞行阳光与工具光标都在屏幕空间：不能跟着世界层的入场相机缩放/平移。
		draw_sun_fly(self, batch)
		draw_tool_cursor_screen(self, batch)
		if self.time_stop_button and self.world.state == "playing" then
			self.time_stop_button:draw(batch, t)
		end
	end
	if has_clip then
		batch:add(matclip.rect())
	end
	-- 波次进度留在实体之上：它贴在最后一行地面，被僵尸脚踩住就读不出来了。
	local lesson_text = self:lesson_text()
	if not self.intro_active and not lesson_text and not self.world.kelp_lesson and not self.world.heat_lesson then
		self.hud:draw_wave(batch, self.world)
	end
	draw_intro(self, batch)
	draw_tips(self, batch)
	draw_overlay(self, batch, t)
	if self.world.god and self.world.god.menu then
		draw_god_menu(self, batch, t)
	end
	if self.result_buttons then
		for _, b in ipairs(self.result_buttons) do
			b:draw(batch, t)
		end
	end

	if self.toast and self.toast_t > 0 then
		text.draw(batch, 5, self.toast, 0, config.design.h - 150, config.design.w, 50)
	end
	if lesson_text and not self.intro_active and not self.paused and self.world.state == "playing" then
		self.lesson_panel:draw(batch)
		text.draw(batch, 4, i18n.t(lesson_text), LESSON_X, LESSON_Y,
			LESSON_W, 48, theme.colors.text_ink)
	end
	if self.match_waiting then
		text.draw(batch, 4, i18n.t "match.waiting", 0, 152, config.design.w, 44,
			theme.colors.text_yellow)
	end
	perf.finish "draw"
end

function M:toggle_pause()
	if self.portrait_view then self.portrait_view:cancel_input() end
	self.paused = not self.paused
	audio.play "pause"
end

function M:close_tips()
	if self.tips and self.stage_id then
		Save.mark_tip_seen(self.stage_id)
	end
	self.tips = nil
end

function M:advance_tips()
	if not self.tips then
		return
	end
	if self.tips.page < #self.tips.pages then
		self.tips.page = self.tips.page + 1
	else
		self:close_tips()
	end
end

function M:mouse_move(app, x, y)
	if self.portrait_view then
		self.portrait_view:mouse_move(self, x, y)
		for _, b in ipairs(self.pause_buttons or {}) do b:mouse_move(x, y) end
		for _, b in ipairs(self.result_buttons or {}) do b:mouse_move(x, y) end
		self.settings_button:mouse_move(x, y)
		return
	end
	if self.settings_button then self.settings_button:mouse_move(x, y) end
	self.mx, self.my = x, y
	if self.result_buttons then
		for _, b in ipairs(self.result_buttons) do
			b:mouse_move(x, y)
		end
	end
	-- 暂停按钮只在自己这一层吃悬停；隐藏时也照常更新，重新暂停不会留住旧悬停
	if self.pause_buttons then
		for _, b in ipairs(self.pause_buttons) do
			b:mouse_move(x, y)
		end
	end
	if self.time_stop_button then
		self.time_stop_button:mouse_move(x, y)
	end
end

function M:toggle_time_stop()
	if not self.time_stop_button or self.paused or self.tips or self.intro_active
		or self.world.state ~= "playing" then
		return
	end
	self.time_stop = not self.time_stop
	self.time_stop_button.active = self.time_stop
	self.time_stop_button.label = i18n.t(self.time_stop and "battle.time_stop_on" or "battle.time_stop")
	audio.play "select"
end

function M:toggle_hammer()
	local ready_at = self.world.hammer_ready_at
	if not ready_at or self.paused or self.tips or self.intro_active or self.world.hammer_strike
		or self.world.state ~= "playing" then
		return
	end
	if not self.world:can_hammer() then
		toast(self, i18n.t "battle.hammer_wait")
		audio.play "error"
		return
	end
	self.tool = self.tool ~= "hammer" and "hammer" or nil
	self.selected, self.selected_slot, self.glove_from = nil, nil, nil
	audio.play "select"
end

function M:toggle_gold_coffee()
	if not self.world.gold_tool or self.paused or self.tips or self.intro_active or self.world.state ~= "playing" then
		return
	end
	self.tool = self.tool ~= "gold_coffee" and "gold_coffee" or nil
	self.selected, self.selected_slot, self.glove_from = nil, nil, nil
	audio.play "select"
end

function M:mouse_button(app, button, state, x, y)
	if self.portrait_view then return self.portrait_view:mouse_button(self, app, button, state, x, y) end
	return self:play_input(app, button, state, x, y)
end

-- 竖版逆投影后调用同一输入路径；世界落点不能误触横版 HUD 的旧坐标。
function M:play_input(app, button, state, x, y, world_input)
	if self.paused and self.settings_button and self.settings_button:mouse_button(button, state, x, y) then return end
	-- 入场中点击/ESC 直接跳过相机与大字，不把点击当成种植物。
	if self.intro_active then
		if button == 0 and state == 1 then
			self.intro_active = false
		end
		return
	end
	if self.world.god and self.world.god.menu then
		if button == 0 and state == 1 then
			god_menu_click(self, x, y)
		end
		return
	end
	-- 暂停面板按钮：同样按下置 pressed、松开才触发。必须排在 HUD 暂停胶囊之前，
	-- 否则卡片上的点击会先被右上角胶囊当成「继续」。
	if self.paused and self.pause_buttons and button == 0 then
		for _, b in ipairs(self.pause_buttons) do
			if b:mouse_button(button, state, x, y) then
				return
			end
		end
	end
	-- 结算按钮要同时吃按下和松开（Button 在按下时置 pressed，松开才触发）
	if self.result_buttons and button == 0 then
		for _, b in ipairs(self.result_buttons) do
			if b:mouse_button(button, state, x, y) then
				return
			end
		end
	end
	-- 时停按钮同样要吃抬起事件；放在「只处理按下」的早退之前。
	if self.time_stop_button and not self.tips and not self.paused and button == 0 then
		if self.time_stop_button:mouse_button(button, state, x, y) then
			return
		end
	end
	if button ~= 0 or state ~= 1 then
		return
	end
	self.mx, self.my = x, y

	-- tips 盖在最上层：点一下翻页/关闭，不误种植物。
	if self.tips and not self.paused then
		self:advance_tips()
		audio.play "select"
		return
	end
	local held = held_equipment(self)
	if held and not self.paused and self.world.state == "playing"
		and (world_input or not self.hud:pause_at(x, y)) then
		local col, row = self.board:screen_cell_at(x, y)
		if not col then
			self:do_cmd { k = "drop_machine_fragment" }
		elseif self.world:equipment_target(col, row, player_slot(self)) then
			if self:do_cmd { k = "use_machine_fragment", col = col, row = row } then
				audio.play "select"
			end
		else
			toast(self, i18n.t("battle." .. held.kind .. "_target"))
			audio.play "error"
		end
		return
	end

	-- 铲子/手套按钮必须在暂停胶囊之前判，避免被当成“继续”。
	if not world_input and self.hud:shovel_at(x, y) then
		if self.tool == "shovel" then
			self.tool = nil
		else
			self.tool = "shovel"
		end
		self.glove_from = nil
		self.selected = nil
		audio.play "select"
		return
	end
	if not world_input and self.hud:glove_at(x, y) then
		if (self.world.glove_timer or 0) > 0 then
			toast(self, "手套冷却中")
			audio.play "error"
			return
		end
		if self.tool == "glove" then
			self.tool = nil
		else
			self.tool = "glove"
			toast(self, i18n.t "battle.glove_hint")
		end
		self.glove_from = nil
		self.selected = nil
		audio.play "select"
		return
	end

	if not world_input and self.hud:pause_at(x, y) and self.world.state == "playing" then
		self:toggle_pause()
		return
	end
	if self.paused or self.world.state ~= "playing" then
		return
	end
	local god = self.world.god
	if god and god.fire_level > 0 and self.tool == nil and y >= 140 then
		local board_y = y - self.board:slope_offset(x)
		god_cmd(self, { k = "god_cast", x = x, y = board_y })
		return
	end
	if not world_input and self.hud:hammer_at(x, y) then
		self:toggle_hammer()
		return
	end
	if not world_input and self.world.gold_tool and self.hud:gold_at(x, y) then
		self:toggle_gold_coffee()
		return
	end
	if self.tool == "hammer" and self.board:screen_cell_at(x, y) then
		local board_y = y - self.board:slope_offset(x)
		if self:do_cmd { k = "hammer", x = math.floor(x), y = math.floor(board_y) } then
			self.tool = nil
		end
		return
	end
	if not world_input and self.hud:fertilizer_at(x, y) then
		if self.world.fertilizer_stock <= 0 then
			toast(self, i18n.t "battle.fertilizer_wait")
			audio.play "error"
			return
		end
		if self.tool == "fertilizer" then
			self.tool = nil
		else
			self.tool = "fertilizer"
			toast(self, i18n.t "battle.fertilizer_hint")
		end
		self.glove_from = nil
		self.selected, self.selected_slot = nil, nil
		audio.play "select"
		return
	end

	local board_y = y - self.board:slope_offset(x)
	local part = self.world:equipment_at(x, board_y)
	if part and not self.tool then
		if self:do_cmd { k = "pick_machine_fragment", id = part.id } then
			self.selected, self.selected_slot = nil, nil
			toast(self, i18n.t("battle." .. part.kind .. "_hint"))
			audio.play "select"
		end
		return
	end
	local sun = self.world:sun_at(x, board_y)
	if sun then
		self:do_cmd { k = "collect", id = sun.id }
		audio.play "select"
		return
	end

	local slot, kind
	if not world_input then slot, kind = self.hud:card_at(x, y, self.world) end
	if kind then
		self:select_card(slot, kind)
		return
	end

	if self.tool == "cannon" then
		local aim_x, aim_y = math.floor(x), math.floor(board_y + 1e-9)
		local col, row = self.board:cell_at(aim_x, aim_y)
		if col then
			local from = self.cannon_from
			if from and self.world:cannon_is_ready(from.col, from.row) then
				self:do_cmd {
					k = "fire_cannon", from_col = from.col, from_row = from.row, col = col, row = row,
					x = aim_x, y = aim_y,
				}
			end
			self.tool, self.cannon_from = nil, nil
		end
		return
	end

	if self.tool == "gold_coffee" then
		local col, row = self.board:screen_cell_at(x, y)
		if col and self.world:can_gold_coffee(col, row) then
			if self:do_cmd { k = "gold_coffee", col = col, row = row } then
				self.tool = nil
			end
		elseif col then
			toast(self, i18n.t "battle.gold_target")
		end
		return
	end
	if self.tool == "fertilizer" then
		local col, row = self.board:screen_cell_at(x, y)
		if col then
			if self.world:can_fertilize(col, row) then
				self:do_cmd { k = "fertilize", col = col, row = row }
				self.tool = nil
				audio.play "select"
			else
				toast(self, i18n.t "battle.fertilizer_target")
				audio.play "error"
			end
		end
		return
	end

	-- 铲子：点有植物的格就铲；没有就提示，不退出铲除态。
	if self.tool == "shovel" then
		local col, row = self.board:screen_cell_at(x, y)
		if not col then
			return
		end
		local target, reason = self.world:shovel_target(col, row)
		if not target then
			toast(self, reason)
			audio.play "error"
			return
		end
		self:do_cmd { k = "shovel", col = col, row = row }
		audio.play "select"
		return
	end

	-- 手套：第一次点选源格，第二次点目标格。
	if self.tool == "glove" then
		local col, row = self.board:screen_cell_at(x, y)
		if not col then
			return
		end
		if not self.glove_from then
			if not self.world:plant_at(col, row) then
				toast(self, "这里没有植物")
				audio.play "error"
				return
			end
			self.glove_from = { col = col, row = row }
			audio.play "select"
			return
		end
		if col == self.glove_from.col and row == self.glove_from.row then
			self.glove_from = nil
			return
		end
		local ok, reason = self.world:can_move_plant(
			self.glove_from.col, self.glove_from.row, col, row)
		if not ok then
			toast(self, reason)
			audio.play "error"
			return
		end
		if self:do_cmd {
			k = "move",
			from = { col = self.glove_from.col, row = self.glove_from.row },
			to = { col = col, row = row },
		} then
			self.tool = nil
			self.glove_from = nil
			audio.play "select"
		end
		return
	end

	if not self.selected then
		local col, row = self.board:screen_cell_at(x, y)
		if col and self.world:cannon_is_ready(col, row) then
			self.tool = "cannon"
			self.cannon_from = { col = col, row = row }
			audio.play "select"
			return
		end
		if col and self.world:ready_doom_fume(col, row) then
			self:do_cmd { k = "fire_doom_fume", col = col, row = row }
			return
		end
	end

	if self.selected then
		local col, row = self.board:screen_cell_at(x, y)
		if col then
			if self.world.iz then
				local ok, reason = self.world:can_place_zombie(self.selected, row, col)
				if not ok then
					toast(self, reason)
					audio.play "error"
				else
					self:do_cmd { k = "place_zombie", row = row, col = col, p = self.selected }
					self.selected = nil
				end
				return
			end
			local ok, reason = self.world:can_plant(col, row, self.selected, false, self.selected_slot)
			if not ok then
				toast(self, reason)
				audio.play "error"
			else
				self:do_cmd { k = "plant", col = col, row = row, p = self.selected, card = self.selected_slot }
				self.selected = nil
				self.selected_slot = nil
			end
		end
	end
end

function M:select_card(slot, kind)
	slot = (self.level.card_slots or self.level.adventure and self.world.conveyor) and slot or nil
	self.tool, self.glove_from = nil, nil
	if self.selected == kind and self.selected_slot == slot then
		self.selected, self.selected_slot = nil, nil
	else
		self.selected, self.selected_slot = kind, slot
	end
	audio.play "select"
end

function M:mouse_scroll(app, y, x)
	if self.portrait_view then self.portrait_view:mouse_scroll(app, y, x) end
end

function M:key(app, keycode, state)
	if self.portrait_view and self.portrait_view.overlay_ui:key(keycode, state) then return end
	if state ~= 1 then
		return
	end
	if keycode == 256 then -- ESC
		if self.intro_active then
			self.intro_active = false
			return
		end
		if self.tips then
			self:advance_tips()
			return
		end
		if held_equipment(self) and not self.paused then
			self:do_cmd { k = "drop_machine_fragment" }
			return
		end
		if self.tool then
			self.tool = nil
			self.glove_from = nil
			return
		end
		if self.selected then
			self.selected = nil
		elseif self.world.state == "playing" then
			self:toggle_pause()
		else
			self:back_to_stages(app)
		end
	elseif keycode == 82 then -- R
		self:restart(app)
	elseif keycode == 32 then -- space
		if self.world.state == "playing" then
			self:toggle_pause()
		end
	elseif keycode == 257 then
		if self.intro_active then self.intro_active = false; return end
		if self.paused then self.pause_buttons[1].on_click(); return end
		if self.tips then self:advance_tips(); return end
		if self.world.state == "playing" then
			local col = self.cursor_col or 1
			local row = self.cursor_row or math.ceil(self.board.rows / 2)
			local x, y, w, h
			if self.portrait_view then
				x, y, w, h = self.portrait_view.projection:cell_rect(col, row)
				self.portrait_view:world_click(self, app, x + w / 2, y + h / 2)
			else
				x, y, w, h = self.board:screen_cell_rect(col, row)
				self:play_input(app, 0, 1, x + w / 2, y + h / 2, true)
			end
		end
	elseif keycode >= 262 and keycode <= 265 and not self.paused and self.world.state == "playing" then
		local col, row = self.cursor_col or 1, self.cursor_row or math.ceil(self.board.rows / 2)
		if self.portrait_view then
			if keycode == 262 then row = row + 1 elseif keycode == 263 then row = row - 1
			elseif keycode == 265 then col = col + 1 else col = col - 1 end
		else
			if keycode == 262 then col = col + 1 elseif keycode == 263 then col = col - 1
			elseif keycode == 265 then row = row - 1 else row = row + 1 end
		end
		self.cursor_col, self.cursor_row = math.max(1, math.min(self.board.cols, col)), math.max(1, math.min(self.board.rows, row))
		local x, y, w, h
		if self.portrait_view then x, y, w, h = self.portrait_view.projection:cell_rect(self.cursor_col, self.cursor_row)
		else x, y, w, h = self.board:screen_cell_rect(self.cursor_col, self.cursor_row) end
		self:mouse_move(app, x + w / 2, y + h / 2)
	elseif held_equipment(self) then
		return
	elseif keycode == 51 and self.time_stop_button then -- 3：IZ 关时停，原版电脑端口径
		self:toggle_time_stop()
	elseif keycode == 52 and self.level.hammer_enabled then
		self:toggle_hammer()
	elseif keycode == 69 and self.world.gold_tool then
		self:toggle_gold_coffee()
	elseif keycode >= 49 and keycode <= 57 then
		local idx = keycode - 48
		local list = self.hud:card_list(self.world)
		local card = list[idx]
		if card then
			self.selected = card.kind
			self.selected_slot = card.slot
		end
	end
end

return M
