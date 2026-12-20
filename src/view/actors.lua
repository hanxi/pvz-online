-- 实体外观：把 World 的植物/僵尸同步为骨骼播放器实例。
-- 没有骨架的实体（纯数据融合体 / 美术缺口）退到图集里的卡面立绘做静态兜底：
-- 宁可是张不动的图，也不要在草坪上隐形（见 AGENTS.md「实体在关卡里隐形」）。
local rig = require "src.view.rig"
local sprites = require "src.view.sprites"
local pq_stream = require "src.view.pq_stream"
local rigs = require "gen.rigs"
local config = require "src.config"
local Rules = require "src.battle.rules"

local M = {}
local Actors = {}
Actors.__index = Actors

-- 实体高度按格高比例缩放：基准是 5 行草坪（格高 120 → 植物 118 / 僵尸 190），
-- 6 行泳池、7 行大地图、屋顶等场景的实体随格高一起缩，与背景保持同一比例。
-- 常量放 src/config.lua：world 里的枪口出生点也要按同一个比例换算。
local BASE_CELL_H = config.entity.base_cell_h
local PLANT_HEIGHT = config.entity.plant_h
local ZOMBIE_HEIGHT = config.entity.zombie_h
-- 承托层（睡莲/花盆）不按 118px 归一：这两类骨架本来就矮/扁，拉齐到普通植物的
-- 高度会把睡莲放大到 1.35 格宽，相邻两格的荷叶会叠在一起。按参考植物（豌豆射手）
-- 算出的全局单位画，保持骨架原始比例（花盆约 1.2u、荷叶约 0.96u）。
local PLATFORM_LAYER = { Lily = true, Pot = true }
local CRUSH_HEIGHT = 0.2
local CRUSH_LIFE = 3
local REF_HEIGHT = (rigs.PeaShooter and rigs.PeaShooter.height) or 1.1958
-- 调试：PVZ_FLIP_TEST=1 强制全部僵尸水平镜像；=2 隔一个镜像（同屏正常/镜像对照）
-- 正常游戏里朝向由 zombie.flip 控制
local FLIP_TEST = tonumber(os.getenv("PVZ_FLIP_TEST") or "")

-- 铁门被拆掉后，原版也移除握门用的三块手臂部件。
local HIDE_DOOR = { [15974] = 0, [15804] = 0, [16433] = 0, [16595] = 0 }
local HIDE_FOOTBALL_HELMET = { [7352] = 0 }
local HIDE_KIROV_BOMB = { [24078] = 0 }
local HIDE_MINER_PICKAXE = { [23568] = 0 }
-- 撑杆失杆后原版在控制器里关掉手中杆件（跳跃片段 3 秒处杆消失，落地转失杆慢走）；
-- 掉在草坪上的那根由 battle 的 pole_drop 事件单独画，各骨架的杆件 sid 不同。
local HIDE_POLE = {
	[8257] = 0, [13612] = 0,    -- PolevaulterZombie / DancePolZombie2
	[19672] = 0, [14084] = 0,   -- DancerPolZombie
	[22708] = 0, [13613] = 0,   -- PolFootballZombie
	[12768] = 0, [23190] = 0,   -- PortalPolevaulter
}
local HIDE_JACKBOX = { [20247] = 0, [13405] = 0, [15114] = 0, [16326] = 0, [16158] = 0 }
-- 离手后移除巨人骨架上原先挂着的小鬼和白绳，罐子继续留在身上。
local HIDE_CARRIED_IMP = {
	[7966] = 0, [22033] = 0, [7959] = 0, [9290] = 0, [13247] = 0,
	[18613] = 0, [9595] = 0, [9617] = 0, [11562] = 0, [7879] = 0,
	[13512] = 0, [10624] = 0, [8085] = 0, [7413] = 0, [18535] = 0,
}
local IRON_GARGANTUAR_INTACT = { [20868] = 0, [9351] = 0, [20510] = 0, [8341] = 0 }
local IRON_GARGANTUAR_DAMAGED = { [18344] = 0, [9470] = 0, [12460] = 0, [18681] = 0 }

local MACHINE_SPRITES = {
	yellow = { 11441, 22001, 7431 },
	red = { 12550, 19588, 13584 },
	blue = { 17354, 11436, 18208 },
}
local MACHINE_PALETTES = {}
for color, palette in pairs(MACHINE_SPRITES) do
	MACHINE_PALETTES[color] = {}
	for tier = 1, #palette do
		MACHINE_PALETTES[color][tier] = {
			[11441] = palette[tier], [22001] = palette[tier], [7431] = palette[tier],
		}
	end
end

local function machine_palette(color, hp, max_hp)
	local tier = hp <= max_hp / 3 and 3 or hp <= max_hp * 2 / 3 and 2 or 1
	return MACHINE_PALETTES[color][tier]
end

function M.new(opts)
	local cell_h = (opts and opts.cell_h) or BASE_CELL_H
	return setmetatable({
		plants = {},   -- [id] = { rig, entity }
		crushed = {},
		zombies = {},  -- [id] = { rig, entity }
		appear = {},   -- kind -> { rig = true } / { sprite = id, w, h } / false（确认无外观）
		ghosts = {},   -- kind -> 选中卡片时跟随鼠标的预览（不带透明度，与客户端一致）
		plant_h = PLANT_HEIGHT * cell_h / BASE_CELL_H,
		zombie_h = ZOMBIE_HEIGHT * cell_h / BASE_CELL_H,
		cell_scale = cell_h / BASE_CELL_H,
		unit_plant = PLANT_HEIGHT / REF_HEIGHT,
	}, Actors)
end

-- 外观判定（带缓存）：骨骼优先；没有骨骼但图集里有立绘就用立绘。
-- 注意：rigs 里有条目不等于骨架数据已载入（流式包还没到时 rig.new 会失败），
-- 所以即使走骨骼也把立绘一起记下来当兜底，避免“有骨架但本帧画不出来”。
function Actors:appearance(kind)
	local got = self.appear[kind]
	if got ~= nil then
		return got or nil
	end
	local art_kind = kind
	local fallback = Rules.plant_art_fallback[kind]
	if fallback and not rigs[kind] and not sprites.known(kind) then
		art_kind = fallback
	end
	local art = sprites.get(art_kind)
	local w, h = 0, 0
	if art then
		w, h = sprites.size(art_kind)
	end
	if rigs[art_kind] then
		got = { rig = true, sprite = art, w = w, h = h }
	elseif art then
		got = { sprite = art, w = w, h = h }
	elseif sprites.known(art_kind) then
		return nil      -- 图集里有，但所在包本帧还没上：不要缓存成“无外观”
	else
		got = false
	end
	self.appear[kind] = got
	return got or nil
end

-- 立绘兜底：脚底中心对齐 (x, y)，高度按实体目标高度（与骨骼同一口径）
local function draw_portrait(batch, look, x, y, height, brightness)
	if not look or not look.sprite or look.h <= 0 then
		return
	end
	local s = height / look.h
	local sprite = brightness and pq_stream.sprite(look.sprite, { brightness = brightness }) or look.sprite
	batch:layer(s, x - look.w * s / 2, y - look.h * s)
	batch:add(sprite, 0, 0)
	batch:layer()
end

local function make_rig(kind, height)
	local info = rigs[kind]
	if not info then
		return nil
	end
	return rig.new(kind, { unit = height / info.height })
end

-- 种植：客户端植物骨架只有 idle/shoot，没有任何入土/破土 clip，种下去就是满尺寸的 idle，
-- “土被顶开”的感觉全在 battle 的崩土颗粒里。这里不要再加位移/缩放/裁剪，
-- 否则观感会变成“从土里蹦出来”，与原版不符。

-- 实体画出来的高度（设计 px）：普通植物按 118px 归一，睡莲/花盆按骨架
-- 原始比例（相对豌豆射手）——它们本来就比普通植物矮，归一化会横向撑爆。
function Actors:height_for(kind, layer)
	local meta = rigs[kind]
	if PLATFORM_LAYER[layer] and meta and meta.height then
		return meta.height * self.unit_plant * self.cell_scale
	end
	return self.plant_h
end

function Actors:add_crushed(ev)
	local look = self:appearance(ev.kind) or {}
	local height = self:height_for(ev.kind, ev.layer)
	local art, w, h = look.sprite, look.w, look.h
	if not art then
		-- 睡莲等植物只有骨架，取静态姿势中面积最大的可见部件作为残影。
		local r = make_rig(Rules.plant_art_fallback[ev.kind] or ev.kind, height)
		if r then
			local largest = 0
			for i, part in ipairs(r.data.parts) do
				local id = r.ids[part.sprite]
				local area = part.w * part.h
				if id and r.active[i] and area > largest then
					art, w, h, largest = id, part.w, part.h, area
				end
			end
		end
	end
	if art and h > 0 then
		self.crushed[#self.crushed + 1] = {
			art = art, x = ev.x, y = ev.y, w = w, h = h, scale = height / h, expires_at = ev.at + CRUSH_LIFE,
		}
	end
end

function Actors:plant_actor(plant)
	local actor = self.plants[plant.id]
	if not actor or actor.kind ~= plant.kind then
		local h = self:height_for(plant.kind, plant.layer)
		local art = plant.kind
		if not rigs[art] then
			art = Rules.plant_art_fallback[art] or (art == "SilverCabbage" and "Cabbagepult") or art
		end
		local r = make_rig(art, h)
		if not r then
			return nil
		end
		r:play("idle")
		-- 种下去立刻满尺寸的 idle（原版没有入土动画，见文件头注释），不带 age。
		actor = { rig = r, entity = plant, height = h, kind = plant.kind }
		self.plants[plant.id] = actor
	end
	return actor
end

-- 僵尸在水行时的状态：客户端给泳圈形态单独准备了 swim / attack_water / drowning，
-- 这几个 clip 里腿是 active=0、鸭子圈挂到腰线，画出来才是半截入水；一直播 walk
-- 会让它踩在水底、腿和鞋全露在外面。没有这些状态的僵尸（普通/路障…）涉水照常走。
function Actors.state_for(zombie, rig)
	local water = zombie.in_water
	if zombie.bungi_timer and zombie.state ~= "die" then
		if zombie.bungi_timer <= Rules.bungi_grab_time + 1e-9 then
			return "attack", true
		end
		return "idle"
	end
	if zombie.kind == "KirovZombie" then
		if (zombie.kirov_crash_at or zombie.state == "die") and rig:has_state("crash") then
			return "crash", true
		elseif zombie.kirov_reload_left and rig:has_state("throw") then
			return "throw", true
		end
	end
	if zombie.state == "die" then
		if zombie.catapult_puncture_at and rig:has_state("shake") then
			return "shake", false
		end
		if (zombie.kind == "MinerZombie" or zombie.jackbox_body_hp) and rig:has_state("death") then
			return "death", true
		end
		if water and rig:has_state("drowning") then
			return "drowning", true
		end
		return "die", true
	elseif zombie.jackbox_open_left and rig:has_state("pop") then
		return "pop", true
	elseif zombie.miner_phase then
		return Rules.miner[zombie.miner_phase].clip, true
	elseif zombie.pole_jump_time and rig:has_state("jump") then
		return "jump", true
	elseif zombie.catapult_clip and not zombie.charmed and rig:has_state(zombie.catapult_clip) then
		return zombie.catapult_clip, true
	elseif zombie.basketballs == 0 and rig:has_state("walk2") then
		return "walk2"
	elseif zombie.kind == "CherryCatapultZombie" and zombie.basketballs and zombie.basketballs <= 20
		and rig:has_state("walk1") then
		return "walk1"
	elseif zombie.whale_jump and rig:has_state("dolphinjump") then
		return "dolphinjump", true
	elseif (zombie.scholar_roar_left or zombie.paper_roar_left) and rig:has_state("losePaper") then
		return "losePaper", true
	elseif (zombie.scholar_angry or zombie.paper_angry) and zombie.state == "attack" and rig:has_state("attack2") then
		return "attack2"
	elseif zombie.state == "throw" or zombie.state == "thrown" or zombie.state == "land" then
		if rig:has_state(zombie.state) then
			return zombie.state, true
		end
		return "idle"
	elseif zombie.ladder_target and rig:has_state("set") then
		return "set", true
	elseif zombie.kind == "SnorkleZombie" and (water or zombie.snorkel_phase) then
		local phase = zombie.snorkel_phase
		return phase or "swim", phase == "uptoeat" or phase == "backtoswim"
	elseif zombie.state == "attack" then
		if zombie.smash_elapsed then
			return "attack", true
		end
		if (zombie.kind == "MinerZombie" or zombie.jackbox_body_hp) and rig:has_state("eat") then
			return "eat"
		end
		if water and rig:has_state("attack_water") then
			return "attack_water"
		elseif water and rig:has_state("eat") then
			return "eat"
		end
		return "attack"
	end
	if zombie.underground and rig:has_state("dig") then
		return "dig"
	end
	if zombie.armor2_hp == 0 and Rules.magnet_second_items[zombie.kind] == "door" then
		if rig:has_state("losewalk") then
			return "losewalk"
		elseif rig:has_state("walk2") then
			return "walk2"
		end
	end
	if zombie.big_jump_vy and rig:has_state("jump2") then
		return "jump2", true
	elseif zombie.state == "pogo_charge" then
		return "idle"
	end
	if (zombie.kind == "PogoZombie" or zombie.kind == "SuperPogoZombie") and zombie.metal then
		return "walk"
	end
	if (zombie.kind == "PogoZombie" or zombie.kind == "SuperPogoZombie"
		or zombie.kind == "LadderZombie" and zombie.armor2_hp == 0) and rig:has_state("walk2") then
		return "walk2"
	end
	if (zombie.kind == "BalloonZombie" or zombie.kind == "IronBalloonZombie")
		and not zombie.flying and rig:has_state("walk2") then
		return "walk2"
	end
	if water then
		if (zombie.kind == "Dolphinrider" or zombie.kind == "SnowDolphinrider")
			and not (zombie.vaulted or zombie.vault_blocked) and rig:has_state("ride") then
			return "ride"
		end
		if rig:has_state("swim") then
			return "swim"
		elseif rig:has_state("water") then
			return "water"
		end
	end
	if (zombie.vaulted or zombie.vault_blocked or zombie.trident_spent or zombie.scholar_angry or zombie.paper_angry)
		and rig:has_state("walk2") then
		return "walk2"
	end
	return "walk"
end
M.state_for = Actors.state_for   -- 给单测用（模块返回的是 M，不是实例元表）

function Actors:zombie_actor(zombie)
	local actor = self.zombies[zombie.id]
	if not actor or actor.kind ~= zombie.kind then
		local r = make_rig(zombie.kind, self.zombie_h)
		if not r then
			self.zombies[zombie.id] = nil
			return nil
		end
		local state, once = Actors.state_for(zombie, r)
		r:play(state, once)
		actor = { rig = r, entity = zombie, kind = zombie.kind }
		for index, part in ipairs(r.data.parts) do
			if part.parent == 1 and part.name == "Shadow" then
				actor.anchor = index
				break
			end
		end
		self.zombies[zombie.id] = actor
	end
	return actor
end

local function is_shoot_state(anim)
	return anim == "shoot" or anim == "shoot1" or anim == "shoot2" or anim == "shoot3"
		or anim == "supershoot" or anim == "block"
end

function Actors:update(world, dt)
	for i = #self.crushed, 1, -1 do
		if world.time + 1e-9 >= self.crushed[i].expires_at then
			table.remove(self.crushed, i)
		end
	end
	local seen = {}
	for _, plant in ipairs(world.plants) do
		seen[plant.id] = true
		local actor = self:plant_actor(plant)
		if actor then
			actor.entity = plant
			local rig = actor.rig
			local anim_dt = dt
			if plant.kind == "MachineNut-3" then
				local color = plant.machine_element == "fire" and "red" or plant.machine_element == "ice" and "blue"
				rig.sprite_overrides = machine_palette(color or "yellow", plant.hp, plant.max_hp)
			end
			if plant.cannon_ready_at then
				local pushing = plant.anim == "charge"
				rig:play(plant.anim, pushing or plant.anim == "shooting")
				if pushing then
					anim_dt = dt * 1.2
				end
			elseif plant.doom_fume_ready_at then
				rig:play(plant.anim, plant.anim == "shoot")
			elseif plant.kind == "Squash" then
				local age = plant.squash_started and world.time - plant.squash_started or 0
				local jump_age = age - Rules.squash.look
				if jump_age >= Rules.squash.pop then
					rig:play("jumppop", true)
					rig.time = math.min(1, (jump_age - Rules.squash.pop) / Rules.squash.hit) * rig:clip_length()
				else
					rig:play("jump", true)
					rig.time = math.max(0, jump_age) / Rules.squash.pop * rig:clip_length()
				end
				rig.blend_from = nil
				anim_dt = 0
			elseif plant.kind == "SquashNut" and plant.squash_started then
				rig:play("jump", true)
				rig.time = math.min(rig:clip_length(), world.time - plant.squash_started)
				rig.blend_from = nil
				anim_dt = 0
			elseif plant.gold_cast_at and rig:has_state(plant.anim) then
				rig:play(plant.anim, true)
				rig.time = math.max(0, world.time - plant.gold_cast_at)
				rig.blend_from = nil
				anim_dt = 0
			elseif plant.kind == "GloomShroom" and plant.anim == "attack" then
				rig:play("attack", true)
				rig.time = math.max(0, Rules.plants.GloomShroom.interval - plant.anim_timer)
				anim_dt = 0
			elseif plant.anim == "block" and rig:has_state("block") then
				rig:play("block", true)
				rig.time = math.max(0, Rules.umbrella_block_time - plant.anim_timer)
				rig.blend_from = nil
				anim_dt = 0
			elseif plant.mine_rise_left and rig:has_state("rise") then
				rig:play("rise", true)
				rig.time = Rules.mine.rise_time - plant.mine_rise_left
				rig.blend_from = nil
				anim_dt = 0
			elseif plant.kind == "SunSeaShroom" and plant.sun_sea_stage then
				local stage = plant.sun_sea_stage
				local growing = plant.anim == "grow1" or plant.anim == "grow2"
				local idle = stage == 1 and "idle" or "idle" .. (stage - 1)
				rig:play(growing and plant.anim or idle, growing)
			elseif plant.kind == "SunShroom" and plant.sun_shroom_mature and rig:has_state("idle2") then
				if rig.state == "idle" and rig:has_state("grow") then
					rig:play("grow", true)
				elseif rig.state ~= "grow" or rig.time >= rig:clip_length() then
					rig:play("idle2")
				end
			elseif plant.anim == "scaredidle" and rig:has_state("scaredidle") then
				rig:play("scaredidle")
			elseif plant.spike_attack_age and rig:has_state("attack") then
				rig:play("attack", true)
				rig.time = plant.spike_attack_age
				rig.blend_t = plant.spike_attack_age / Rules.spike_attacks[plant.kind].rate
				anim_dt = 0
			elseif is_shoot_state(plant.anim) and rig:has_state(plant.anim) then
				rig:play(plant.anim, true)
				if plant.kind == "LanternCactus" and plant.anim == "shoot2" then
					anim_dt = dt * Rules.lantern_cactus.air_speed
				end
			elseif is_shoot_state(rig.state) and rig.time < rig:clip_length() then
				-- 逻辑层的发射计时（0.5s）比 shoot clip（约 1.03s）短，
				-- 直接切回 idle 会把发射动作腰斩（头部回弹），看起来像“顿一下”。
				-- 这里让 shoot 自己播完（once 会在末尾 clamp），下一帧再回 idle。
			elseif plant.armed and Rules.mine.arm_rate[plant.kind] and rig:has_state("armed") then
				rig:play("armed")
			elseif plant.kind == "MagnetBlover" and rig:has_state("blow") and rig:has_state("blowloop") then
				if rig.state == "idle" then
					rig:play("blow", true)
				elseif rig.state == "blow" and rig.time >= rig:clip_length() then
					rig:play("blowloop")
				end
			elseif plant.kind == "SeaMagnet" and plant.magnet_digested == 3 and rig:has_state("idle2") then
				rig:play("idle2")
			else
				rig:play("idle")
			end
			rig:update(plant.wet_until and anim_dt * 0.75 or anim_dt)
		end
	end
	for id in pairs(self.plants) do
		if not seen[id] then
			self.plants[id] = nil
		end
	end

	seen = {}
	for _, zombie in ipairs(world.zombies) do
		seen[zombie.id] = true
		local actor = self:zombie_actor(zombie)
		if actor then
			actor.entity = zombie
			local base_overrides
			if zombie.machine_type then
				base_overrides = machine_palette(zombie.machine_type, zombie.hp, zombie.max_hp)
			elseif Rules.throwing_gargantuars[zombie.kind] then
				base_overrides = zombie.imp_thrown and HIDE_CARRIED_IMP or nil
			elseif zombie.kind == "KirovZombie" then
				base_overrides = zombie.kirov_reload_left and HIDE_KIROV_BOMB or nil
			elseif zombie.kind == "MinerZombie" then
				base_overrides = not zombie.metal and HIDE_MINER_PICKAXE or nil
			elseif Rules.magnet_tool_items[zombie.kind] == "jackbox" then
				base_overrides = not zombie.metal and HIDE_JACKBOX or nil
			elseif zombie.kind == "IronGargantuar" then
				local damaged = not zombie.metal or zombie.hp * 3 <= zombie.max_hp * 2
				base_overrides = damaged and IRON_GARGANTUAR_DAMAGED or IRON_GARGANTUAR_INTACT
			elseif Rules.magnet_second_items[zombie.kind] == "door" then
				base_overrides = zombie.armor2_hp == 0 and HIDE_DOOR or nil
			elseif zombie.kind == "FootballZombie" then
				base_overrides = zombie.armor_hp == 0 and HIDE_FOOTBALL_HELMET or nil
			elseif (zombie.vaulted or zombie.vault_blocked) and Rules.pole_vault.kinds[zombie.kind] then
				base_overrides = HIDE_POLE
			end
			-- 掉臂是状态标记：隐藏外臂下段与手掌，外臂上段换成骨茬贴图。
			-- 它可能与上面的道具隐藏/配色同时生效（如失去铁门后再掉臂），需要合并覆盖表。
			local arm_loss = zombie.lose_hand and actor.rig.data.arm_loss or nil
			local arm_replace = arm_loss and next(arm_loss.replace) and arm_loss.replace or nil
			if arm_replace then
				if base_overrides then
					local merged = {}
					for sid, value in pairs(base_overrides) do
						merged[sid] = value
					end
					for sid, value in pairs(arm_replace) do
						merged[sid] = value
					end
					actor.rig.sprite_overrides = merged
				else
					actor.rig.sprite_overrides = arm_replace
				end
			else
				actor.rig.sprite_overrides = base_overrides
			end
			local hide = arm_loss and arm_loss.hide
			actor.rig.hidden_parts = hide and next(hide) and hide or nil
			local state, once = Actors.state_for(zombie, actor.rig)
			if zombie.state ~= "die" then
				if zombie.balloon_fall_left and actor.rig:has_state("fall") then
					state, once = "fall", true
				elseif zombie.ladder_until and zombie.ladder_until > world.time then
					state, once = "set", true
				end
			end
			actor.rig:play(state, once)
			local stopped = zombie.garlic_wait or (zombie.butter_timer or 0) > 1e-9
			local anim_dt = zombie.state ~= "die" and stopped and 0 or dt
			if zombie.state ~= "die" and zombie.snorkel_time and state == zombie.snorkel_phase then
				actor.rig.time = zombie.snorkel_time
				actor.rig.blend_from = nil
				anim_dt = 0
			elseif zombie.state == "attack" and zombie.smash_elapsed then
				-- 两次连续砸击之间可能没有绘制步行帧，按逻辑进度重新定位骨架。
				if actor.rig.time > zombie.smash_elapsed then
					actor.rig.time = 0
				end
				anim_dt = zombie.smash_elapsed - actor.rig.time
			elseif state == "losePaper" and zombie.scholar_roar_left then
				anim_dt = Rules.scholar.roar - zombie.scholar_roar_left - actor.rig.time
			elseif state == "losePaper" and zombie.paper_roar_left then
				anim_dt = Rules.newspaper.roar - zombie.paper_roar_left - actor.rig.time
			elseif state == "pop" and zombie.jackbox_open_left then
				anim_dt = (Rules.jackbox.open - zombie.jackbox_open_left) * Rules.jackbox.anim_rate - actor.rig.time
			elseif state == "throw" and zombie.kirov_reload_left then
				local time = (Rules.kirov.reload - zombie.kirov_reload_left) * Rules.kirov.anim_rate
				if time < actor.rig.time then
					actor.rig.time = 0
				end
				anim_dt = time - actor.rig.time
			elseif state == "crash" and zombie.kirov_crash_at then
				anim_dt = Rules.kirov.crash - (zombie.kirov_crash_at - world.time) - actor.rig.time
			elseif state == "fall" and zombie.balloon_fall_left then
				local timing = Rules.balloon_fall
				local duration = zombie.kind == "IronBalloonZombie" and timing.iron_duration or timing.duration
				actor.rig.time = (duration - zombie.balloon_fall_left) * timing.rate
				actor.rig.blend_from = nil
				anim_dt = 0
			elseif zombie.miner_phase and state == Rules.miner[zombie.miner_phase].clip then
				anim_dt = zombie.miner_clip_time - actor.rig.time
			elseif zombie.kind == "PogoZombie" and state == "walk" and zombie.pogo_clip_time then
				actor.rig.time = zombie.pogo_clip_time
				actor.rig.blend_from = nil
				anim_dt = 0
			elseif state == "jump" and zombie.pole_jump_time then
				anim_dt = zombie.pole_jump_time - actor.rig.time
			elseif state == zombie.catapult_clip then
				if state == "shoot2" and zombie.catapult_time < actor.rig.time then
					actor.rig.time = 0
				end
				anim_dt = zombie.catapult_time - actor.rig.time
			elseif state == "dolphinjump" and zombie.whale_jump then
				anim_dt = zombie.whale_jump - actor.rig.time
			elseif state == "shake" and zombie.catapult_puncture_at then
				-- 车身震动进度以战斗倒计时为准，投掷动画已结束。
				local duration = actor.rig:clip_length()
				local elapsed = (Rules.catapult.puncture_delay - zombie.die_timer)
					* Rules.catapult.puncture_rate[zombie.kind]
				actor.rig.time = duration > 0 and elapsed % duration or elapsed
				actor.rig.blend_from = nil
				anim_dt = 0
			elseif state == "eat" and zombie.bite_clip_time then
				if zombie.bite_clip_time < actor.rig.time then
					actor.rig.time = 0
				end
				anim_dt = zombie.bite_clip_time - actor.rig.time
			elseif zombie.kind == "SnowDolphinrider" and (state == "ride" or state == "swim") then
				local speed = (zombie.slow_timer or 0) > 0 and 0.5 or 1
				if (zombie.freeze_timer or 0) > 0 then
					speed = 0
				end
				anim_dt = anim_dt * speed * (state == "ride" and 0.8 or 1)
			elseif zombie.kind == "ElitePaperZombie" and state ~= "die" then
				local rate = Rules.scholar.reading_rate
				if state == "attack2" then
					rate = Rules.scholar.angry_rate
				elseif state == "walk" then
					rate = 0.4
				elseif state == "walk2" then
					rate = 4
				end
				if (zombie.freeze_timer or 0) > 0 then
					anim_dt = 0
				else
					anim_dt = anim_dt * rate * ((zombie.slow_timer or 0) > 0 and 0.5 or 1)
				end
			elseif zombie.state == "throw" then
				if (zombie.freeze_timer or 0) > 0 then
					anim_dt = 0
				elseif (zombie.slow_timer or 0) > 0 then
					anim_dt = anim_dt * 0.5
				end
			end
			actor.rig:update(anim_dt)
			if state == "jump" and zombie.pole_jump_time and actor.anchor then
				actor.rig.active[actor.anchor] = false
				if actor.rig.blend_from then actor.rig.blend_from.active[actor.anchor] = false end
			end
		end
	end
	for id in pairs(self.zombies) do
		if not seen[id] then
			self.zombies[id] = nil
		end
	end
end

local function dense_position(plant, cw)
	local index, count = 1, 1
	local below, above = plant.on, plant.occupant
	while below and below.dense and below.layer == plant.layer do
		index, count = index + 1, count + 1
		below = below.on
	end
	while above and above.dense and above.layer == plant.layer do
		count = count + 1
		above = above.occupant
	end
	if count == 3 and index == 1 then
		return plant.x, plant.y - cw * 0.22
	elseif count > 1 then
		return plant.x + (index == count and 1 or -1) * cw * 0.21, plant.y
	end
	return plant.x, plant.y
end

local function production_brightness(plant, time)
	if not plant.production_bright_at then return end
	local step = math.floor((time - plant.production_bright_at) * 60 + 1e-6)
	if step > 0 and step < 60 then
		return 4 - math.abs(step - 30) / 10
	end
end

-- 种植：原版种下去就是满尺寸的植株，没有上浮/破土；泥土由 battle 的崩土颗粒负责。
function Actors:draw_plants(batch, world, placeholder, cw)
	for _, remnant in ipairs(self.crushed) do
		local stream = pq_stream.sprite(remnant.art, { cos_angle = 1, scale_x = 1, scale_y = CRUSH_HEIGHT })
		if stream then
			local y = world.board:screen_y(remnant.x, remnant.y)
			local s = remnant.scale
			batch:layer(s, remnant.x - remnant.w * s / 2, y - remnant.h * s * CRUSH_HEIGHT)
			batch:add(stream, 0, 0)
			batch:layer()
		end
	end
	for _, plant in ipairs(world.plants) do
		local actor = self.plants[plant.id]
		local x, y = plant.x, plant.y
		if plant.dense then
			x, y = dense_position(plant, cw)
		end
		local flight = plant.squash_flight
		if flight then
			local air_age = world.time - plant.squash_started - Rules.squash.look - Rules.squash.takeoff
			local t = math.max(0, math.min(1, air_age / flight.duration))
			local eased = t < 0.5 and 2 * t * t or 1 - 2 * (1 - t) ^ 2
			local pop_age = world.time - plant.squash_started - Rules.squash.look - Rules.squash.pop
			local lift = 1.75 * cw / 1.35 * eased * (1 - math.max(0, math.min(1, pop_age / Rules.squash.hit)))
			x = x + (flight.x - x) * eased
			y = y + (flight.y - y) * eased - lift
		end
		y = world.board:screen_y(x, y)
		local brightness = production_brightness(plant, world.time)
		if actor then
			actor.rig.brightness = brightness
			actor.rig:draw(batch, x, y)
		else
			local look = self:appearance(plant.kind)
			if look and look.sprite then
				draw_portrait(batch, look, x, y, self.plant_h, brightness)
			elseif placeholder then
				-- 真缺美术的实体（aliases.json 里记的 known gap）至少画个占位，
				-- 否则玩家花了阳光却看不到自己种了什么。
				placeholder(batch, plant, y)
			end
		end
		if plant.lily_crop then
			draw_portrait(batch, self:appearance(plant.lily_crop), plant.x + 0.22 * cw, y - 1, 0.19 * self.plant_h)
		end
	end
end

-- 僵尸按行、再按 x 排序：上排/靠左先画，保证遮挡关系正确。
local function zombie_sort(a, b)
	if a.row == b.row then
		return a.x < b.x
	end
	return a.row < b.row
end

function Actors:draw_zombies(batch, world)
	local list = {}
	for _, zombie in ipairs(world.zombies) do
		list[#list + 1] = zombie
	end
	table.sort(list, zombie_sort)
	for _, zombie in ipairs(list) do
		if zombie.bungi_timer and zombie.bungi_timer > 1.5 then
			goto continue
		end
		local actor = self.zombies[zombie.id]
		local board = world.board
		local foot = board:screen_y(zombie.x, board:zombie_shadow_y(zombie))
		if zombie.state ~= "die" and zombie.big_jump_height then
			foot = foot - zombie.big_jump_height * board.ch / board:unity_row_height()
		elseif zombie.state == "thrown" then
			foot = foot - zombie.imp_height * board.ch / board:unity_row_height()
		elseif zombie.state ~= "die" and zombie.squash_launch_height then
			foot = foot - zombie.squash_launch_height * board.cw / 1.35
		end
		if actor then
			-- 魅惑后的僵尸向右走，骨架默认朝左，这里强制镜像。
			local flip = zombie.charmed and true or zombie.flip
			-- 飞行僵尸抬高一点，和地面单位拉开层次。
			local zy = foot - (zombie.flying and 26 * self.cell_scale or 0)
			if FLIP_TEST == 1 then
				flip = true
			elseif FLIP_TEST == 2 then
				flip = (zombie.id % 2 == 0)
			elseif FLIP_TEST == 3 then
				-- 同一姿态并排画两遍：左正常、右镜像，用于直接比像素（texquad vs perspective_quad）
				actor.rig:draw(batch, zombie.x - 90, zy, nil, false, actor.anchor)
				actor.rig:draw(batch, zombie.x + 90, zy, nil, true, actor.anchor)
			else
				actor.rig:draw(batch, zombie.x, zy, nil, flip, actor.anchor)
			end
		else
			-- 立绘兜底不处理镜像：客户端僵尸立绘本身朝左，与 walk 默认朝向一致
			draw_portrait(batch, self:appearance(zombie.kind), zombie.x, foot, self.zombie_h)
		end
		::continue::
	end
end

-- 选卡预览：返回这个实体的静态外观（骨架取 idle/walk 首帧），供场景跟随鼠标画落点。
-- 与场上实体同一套高度/脚底口径，预览里的尺寸就是真正种下去/放下去的尺寸。
function Actors:ghost(kind, zombie, height)
	local got = self.ghosts[kind]
	if got == nil then
		local h = height or (zombie and self.zombie_h or self.plant_h)
		local r = make_rig(kind, h)
		if r then
			r:play(zombie and "walk" or "idle")
			r.blend_from = nil
			r:update(0)
			got = { rig = r, height = h }
		else
			local look = self:appearance(kind)
			if look and look.sprite then
				got = { sprite = look.sprite, w = look.w, hh = look.h, height = h }
			elseif sprites.known(kind) then
				return nil      -- 图集里有但所在包还没上：不要缓存成“没外观”
			else
				got = false
			end
		end
		self.ghosts[kind] = got
	end
	return got or nil
end

function Actors:draw_ghost(batch, kind, x, y, zombie, height)
	local g = self:ghost(kind, zombie, height)
	if not g then
		return false
	end
	if g.rig then
		g.rig:draw(batch, x, y)
	else
		draw_portrait(batch, { sprite = g.sprite, w = g.w, h = g.hh }, x, y, g.height)
	end
	return true
end

return M
