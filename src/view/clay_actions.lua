-- 只读战斗时钟和实体状态。返回空值时继续播放原有待机骨架。
local M = {}
local Rules = require "src.battle.rules"

-- 仅缓存表现层血量，护具挡下伤害时也有短促反馈。暂停时使用同一逻辑时刻。
function M.damage_light(actor, entity, time)
	local hp = (entity.hp or 0) + (entity.armor_hp or 0) + (entity.armor2_hp or 0)
	if actor.last_health and hp < actor.last_health then actor.hit_at = time end
	actor.last_health = hp
	if entity.state == "die" or not actor.hit_at then return end
	local age = time - actor.hit_at
	if age >= 0 and age < 0.12 then return 1 + 0.65 * (1 - age / 0.12)^2 end
end

function M.frame(kind, index, front)
	if kind == "SnowPeaShooter" then kind = "SnowPea" end
	return (front and "fx_clay_facing_" or "fx_clay_side_") .. kind .. "_" .. index
end

-- 多连发的最后一发会清空 pea_shot_age，且只有第一发更新 anim_timer。
-- 记录逻辑实际越过的出弹序号，保留最后一发的后坐，不写回战斗实体。
function M.track(actor, plant, time)
	local shot = plant.pea_shot_index
	if actor.next_shot and actor.next_shot ~= shot then
		actor.previous_release, actor.released = actor.released, time
	end
	actor.next_shot = shot
	if plant.magnet_item and not actor.magnet_item then actor.pulled = time end
	actor.magnet_item = plant.magnet_item
	if actor.last_hp and plant.hp < actor.last_hp then actor.hurt_until = time + 0.14 end
	actor.last_hp = plant.hp
	if plant.endoflame_charges ~= actor.charges then
		actor.charges, actor.absorbed = plant.endoflame_charges, time
	end
end

-- 啃咬按剩余清除时间推进，暂停时墓碑和吞噬者同步停下。
function M.grave(plant)
	local remaining = plant and plant.clear_timer or 5
	return "fx_clay_grave_" .. (remaining <= 0.6 and 4 or remaining <= 2 and 3 or remaining <= 3.5 and 2 or 1)
end

local mushrooms = { ScaredyShroom = true, IceScaredyShroom = true, IceShroom = true,
	DoomShroom = true, GloomShroom = true, IceFumeShroom = true, DoomFume = true, SunShroom = true }

local function mushroom(p, time)
	if p.asleep then return 4 end
	local k = p.kind
	if k == "SunShroom" then
		if p.sun_shroom_release_left or time - (p.production_bright_at or -2) < 0.8 then return 3 end
		return p.sun_shroom_mature and 2 or 1
	elseif k == "ScaredyShroom" or k == "IceScaredyShroom" then
		if p.anim == "scaredidle" then return 3 end
		if p.anim == "shoot" then return 2 end
	elseif k == "DoomFume" then
		if p.doom_fume_hit_at then return 2 end
		if (p.doom_fume_shoot_until or 0) > time then return 3 end
	elseif k == "GloomShroom" then
		if p.gloom_left then return p.gloom_wait < 0.09 and 3 or 2 end
	elseif k == "IceShroom" or k == "DoomShroom" then
		if p.fuse and p.fuse < 0.9 then return p.fuse < 0.28 and 3 or 2 end
	elseif p.anim == "shoot" or p.anim == "attack" then
		return (p.anim_timer or 0) > 0.38 and 2 or 3
	end
end

local pool_shooters = { IronStar = true, JackboxStar = true, PickaxeStar = true,
	ThreePeater = true, Threekelp = true, Cactus = true, LanternCactus = true,
	MagnetCactus = true, SeaShroom = true, StarFruit = true, MagnetStar = true, CattailPlant = true }
local hybrids = { IronPea = true, CherrySplit = true, PeaSunflower = true, SplitPea = true, GatlingPea = true }

-- 后坐从出弹瞬间的零位起步，峰值过后缓慢回正。连发保留上一发的尾段。
function M.recoil(age)
	if age < 0 or age >= 0.24 then return 0 end
	local u = age < 0.067 and age / 0.067 or (0.24 - age) / 0.173
	return u * u * (3 - 2 * u)
end

function M.plant_motion(p, actor, time, front)
	local k = p.kind
	if not (hybrids[k] or k == "PeaShooter" or k == "SnowPeaShooter" or k == "SnowPea"
		or k == "DoubleShooter" or k == "SunFlower" or k == "TwinFlower") then return end
	local a = time * 3.8 + p.id * 2.4
	local kick = M.recoil(time - (actor.released or -1)) + M.recoil(time - (actor.previous_release or -1))
	return 0.024 * math.sin(a) - (front and 0 or 0.063 * kick),
		1 + 0.009 * math.cos(a) - (front and 0.052 or 0.016) * kick
end

M.lunges = { IronSquash = true, SunSquash = true, ThreeSquash = true, JalaSquash = true, SquashTorch = true }

-- 窝瓜坚果原地弹起，融合窝瓜则锁定敌人后跳向目标。
function M.jump(plant, time, x, cw)
	if plant.lunge and M.lunges[plant.kind] then
		local t = math.max(0, math.min(1, 1 - plant.lunge / 0.3))
		return x + ((plant.target_x or x) - x) * t, cw * 3.2 * t * (1 - t)
	elseif plant.kind == "SquashNut" and plant.squash_airborne and plant.squash_started then
		local spec = Rules.squash
		local t = (time - plant.squash_started - spec.nut_takeoff) / (spec.nut_hit - spec.nut_takeoff)
		return x, cw * 3.2 * math.max(0, t * (1 - t))
	end
	return x, 0
end

local throwers = { WinterMelon = true, Cabbagepult = true, Cornpult = true, Melonpult = true, SilverCabbage = true,
	GoldCabbage = true, SilverCorn = true, GoldCorn = true }
local umbrellas = { NutUmbrella = true, CornUmbrella = true, CabbageUmbrella = true, MelonUmbrella = true,
	Umbrellaleaf = true, SilverUmbrella = true, GoldUmbrella = true }

local function gold_frame(p, time)
	-- 金玉米每次离勺后短暂回弹，下一次投掷前重新蓄力。
	local releases = Rules.gold_casts[p.kind].release
	local last = releases[p.gold_release - 1]
	if not last then return 2 end
	if time - p.gold_cast_at - last < 0.08 then return 3 end
	return releases[p.gold_release] and 2 or 4
end

function M.plant(p, time, front, actor)
	local hurt = actor and time < (actor.hurt_until or 0)
	local k = p.kind == "SnowPeaShooter" and "SnowPea" or p.kind
	local n
	if k == "MachineNut-3" then
		local shift = p.machine_element == "fire" and 8 or p.machine_element == "ice" and 4 or 0
		local hp = p.hp / p.max_hp
		n = shift + (hp > 1 and 4 or hp <= 1/3 and 3 or hp <= 2/3 and 2 or 1)
	elseif p.gold_cast_at and Rules.gold_casts[k] then
		n = gold_frame(p, time)
	elseif throwers[k] then
		-- 减速会推迟离勺时间，直接跟随逻辑清空发射标记。
		if p.lob_shot_at then
			n = 2
		elseif p.anim == "shoot" or p.anim == "shoot2" then
			n = p.anim_timer > 0.16 and 3 or 4
		end
	elseif k == "CobCannon" then
		local shot = p.cannon_shot
		if shot then
			n = shot.target and 2 or 3
		else
			n = p.anim == "charge" and 2 or p.anim == "idle2" and 1 or 4
		end
	elseif k == "PineFurnace" then
		local left = p.furnace_melt_left or Rules.furnace.melt_interval
		n = (hurt or p.hp < p.max_hp / 3) and 4 or left < 0.25 and 3 or left < 1 and 2 or 1
	elseif k == "IcePeach" and p.fuse then
		n = p.fuse < 0.15 and 4 or p.fuse < 0.45 and 3 or p.fuse < 0.9 and 2 or 1
	elseif k == "ElectricOnion" or k == "FrozenPear" or k == "PassionFruit" then
		if p.anim == "shoot" then
			-- 空行每 0.2 秒重试索敌，不能按 timer 播放蓄力。出弹后先后坐再复位。
			n = p.anim_timer > 0.4 and 3 or p.anim_timer > 0.28 and 2 or p.anim_timer > 0.1 and 4 or 1
		end
	elseif k == "Chrysantheautumn" then
		n = ({ 1, 2, 3, 4, 3, 2 })[1 + math.floor(time * 3) % 6]
	elseif k == "Bamboo" or k == "Pot" or k == "SilverPot" or k == "GoldPot" or k == "Garlic" then
		local hp = p.hp / p.max_hp
		n = hp < 0.2 and 4 or hp < 0.45 and 3 or hp < 0.75 and 2 or 1
	elseif umbrellas[k] or k == "UmbrellaPot" then
		-- 伞盆自身没有格挡计时，和盆上植物同步开合。
		local canopy = k == "UmbrellaPot" and p.occupant or p
		if canopy.anim == "block" or canopy.anim == "block2" then
			local duration = canopy.anim == "block" and Rules.umbrella_block_time or Rules.umbrella_relay_time
			n = canopy.anim_timer > duration - 0.12 and 2 or canopy.anim_timer < 0.14 and 4 or 3
		end
	elseif k == "Marigold" or k == "TwinMarigold" then
		if p.coin_release_left then
			n = p.coin_release_left > 0.24 and 2 or 3
		elseif time - (p.production_bright_at or -2) < 0.8 then
			n = 4
		end
	elseif k == "LilyPad" then
		-- 睡莲托住上层植物时保持平展，避免两层根部脱开。
		n = hurt and 4 or p.occupant and 1 or ({ 1, 2, 3, 2 })[1 + math.floor(time * 3) % 4]
	elseif k == "Squash" and p.squash_started then
		local flight = p.squash_flight
		n = flight and (flight.hit and 4 or 3) or 2
	elseif k == "Tanglekelp" then
		n = time % 1.5 < 0.45 and 2 or 1
	elseif (k == "Jalapeno" or k == "SunJalapeno") and p.fuse then
		n = p.fuse < 0.22 and 4 or p.fuse < 0.5 and 3 or p.fuse < 0.9 and 2 or 1
	elseif k == "Caltrop" or k == "SpikeRock" or k == "JalaSpike"
		or k == "IceCaltrop" or k == "IceSpikeRock" or k == "FireSpikeRock" then
		local age = p.spike_attack_age
		n = hurt and 4 or 1
		if age then
			n = 2
			for _, hit in ipairs(Rules.spike_attacks[k].hits) do
				if math.abs(age - hit) < 0.1 then n = 3 end
			end
		end
	elseif k == "ThreeTorch" or k == "JalaTorch" then
		n = ({ 1, 2, 3, 4, 3, 2 })[1 + math.floor(time * 8) % 6]
	elseif k == "TorchWood" or k == "Plantern" then
		n = hurt and 4 or time % 1 < 0.36 and 3 or 2
	elseif k == "Blover" then
		n = 1 + math.floor(time * 12) % 4
	elseif k == "MagnetBlover" then
		n = 1 + math.floor((p.magnet_blover_age or 0) * 14) % 4
	elseif k == "LaternMagnet" then
		local age = time - (actor and actor.pulled or -2)
		n = age < 0.25 and 3 or p.magnet_item and 4 or 2
	elseif k == "MagnetPumpkin" or k == "PickaxePumpkin" then
		local left = p.magnet_timer or Rules.magnet_pumpkin.interval
		n = p.hp < p.max_hp * 0.3 and 4 or left < 0.18 and 3 or left < 0.55 and 2 or 1
	elseif k == "Pumpkin" or k == "CaltropPumpkin" or k == "IronPumpkin" or k == "JackboxPumpkin" then
		local hp = p.hp / p.max_hp
		n = hp <= 0.25 and 4 or hp <= 0.5 and 3 or hp <= 0.75 and 2 or 1
	elseif k == "SunSeaShroom" then
		n = p.asleep and 4 or p.sun_release_left and 3 or (p.sun_sea_stage or 1) > 1 and 2 or 1
	elseif k == "Magnetshroom" or k == "SeaMagnet" then
		local elapsed = time - (actor and actor.pulled or -2)
		n = p.asleep and 4 or elapsed < 0.15 and 2 or elapsed < 0.6 and 3
			or p.magnet_item and (k == "SeaMagnet" and 2 or 4) or 1
	elseif pool_shooters[k] then
		if p.asleep then
			n = 4
		elseif p.star_shot_left then
			n = 2
		elseif p.anim == "shoot" or p.anim == "shoot1" or p.anim == "shoot2" then
			local left = p.anim_timer or 0
			n = left > 0.38 and 2 or left > 0.15 and 3 or k == "SeaShroom" and 1 or 4
		elseif k == "LanternCactus" then
			n = 2
		end
	elseif mushrooms[k] then
		n = mushroom(p, time)
	elseif k == "Gravebuster" and p.clear_timer then
		n = p.clear_timer < 0.5 and 4 or 1 + math.floor((5 - p.clear_timer) * 7) % 3
	elseif k == "NutChomper" then
		if p.anim == "shoot" then
			n = p.anim_timer > 0.3 and 2 or 3
		elseif p.hp < p.max_hp / 3 then
			n = 4
		elseif (p.chew_cd or 0) > 0 and time % 0.7 < 0.35 then
			n = 3
		end
	elseif k == "PeaMine" then
		n = p.anim == "shoot" and 4 or p.armed and 3 or p.mine_rise_left and 2 or 1
	elseif k == "PotatoNut" then
		local cracks = p.potato_nut_cracks or 0
		n = hurt and 2 or cracks >= 2 and 4 or cracks == 1 and 3 or nil
	elseif k == "EndoFlame" then
		n = hurt and 4 or actor and actor.absorbed and time - actor.absorbed < 0.32 and 3
			or time % 0.8 < 0.4 and 2 or nil
	elseif k == "SmallPuff" or k == "FumeShroom" or k == "HypnoShroom" then
		if p.asleep then
			n = 4
		elseif k == "HypnoShroom" then
			n = hurt and 3 or time % 1.6 < 0.5 and 2 or nil
		elseif p.anim == "shoot" or p.anim == "attack" then
			n = (p.anim_timer or 0) > 0.38 and 2 or 3
		end
	elseif k == "SquashNut" and p.squash_started then
		n = p.squash_airborne and 3 or time - p.squash_started >= Rules.squash.nut_hit and 4 or 2
	elseif M.lunges[k] then
		if p.lunge then n = p.lunge > 0.3 and 2 or 3 end
	elseif k == "BigSunShroom" or k == "TorchSunflower" then
		local age = time - (p.production_bright_at or -2)
		if p.asleep then
			n = 4
		elseif age < 0.8 then
			n = age < 0.25 and 2 or 3
		elseif p.anim == "shoot" then
			n = p.anim_timer > 0.3 and 2 or 3
		end
	elseif k == "NutFume" or k == "HelmetGatling" or k == "ThreeNut1" or k == "ThreeFume"
		or k == "FireFume" or k == "TorchFume" or k == "DarkThreePeater" then
		if p.anim == "shoot" or p.anim == "attack" then
			n = p.anim_timer > 0.39 and 2 or p.anim_timer > 0.15 and 3 or 4
		end
	elseif k == "WallNut" or k == "TallNut" or k == "IronNut" or k == "TallNutFootball"
		or k == "FireNut" or k == "NutTorch" then
		local hp = p.hp / p.max_hp
		n = hp < 0.25 and 4 or hp < 0.5 and 3 or hp < 0.75 and 2 or nil
	elseif k == "PotatoMine" then
		n = p.armed and 3 or p.mine_rise_left and 2 or 1
	elseif k == "CherryBomb" and p.fuse then
		n = p.fuse < 0.25 and 3 or p.fuse < 0.65 and 2 or 1
	elseif k == "Chomper" then
		n = p.chomp_target and 2 or p.chomp_chew_age and 3 or hurt and 4
			or (p.chew_cd or 0) > 0 and (time % 0.6 < 0.4 and 3 or 1) or 1
	elseif k == "SunFlower" then
		local age = time - (p.production_bright_at or -2)
		n = hurt and 4 or age < 0.24 and 1 or age < 0.72 and 2 or age < 1 and 3 or nil
	elseif k == "TwinFlower" then
		local age = time - (p.production_bright_at or -2)
		n = age < 0.24 and 2 or age < 0.72 and 3 or age < 1 and 4 or nil
	elseif k == "PeaNut" or k == "SunNut" or k == "CherryNut" then
		local hp = p.hp / p.max_hp
		local active = k == "SunNut" and time - (p.production_bright_at or -2) < 0.8
			or k == "PeaNut" and p.anim == "shoot" or k == "CherryNut" and hurt
		n = active and 2 or hp < 0.33 and 4 or hp < 0.67 and 3 or nil
	elseif hybrids[k] or k == "PeaShooter" or k == "DoubleShooter" or k == "SnowPea" then
		local age = actor and actor.released and (time - actor.released) * 60 or math.huge
		local shift = hybrids[k] and 1 or 0
		if age < 5 then
			n = 2 + shift
		elseif age < 10 then
			n = 3 + shift
		elseif p.pea_shot_age then
			n = 1 + shift
		elseif hurt and not hybrids[k] then
			n = 4
		end
	end
	if n then return M.frame(k, n, front) end
end

local suits = { NormalZombie = true, BucketZombie = true, ConeZombie = true,
	DoorZombie = true, FlagZombie = true }

-- 骨架片段会循环归零，独立累计步相，避免在循环接缝突然换脚。
function M.step(actor, z, dt)
	if not suits[z.kind] and z.kind ~= "FootballZombie" and z.kind ~= "PaperZombie" then return end
	local rate = (z.slow_timer or 0) > 0 and 0.5 or 1
	if (z.freeze_timer or 0) > 0 then rate = 0 end
	local goal = z.state == "walk" and 1 or 0
	local w = actor.walk_weight or goal
	actor.walk_weight = goal + (w-goal)*math.exp(-dt*rate*20)
	local period = z.kind == "FootballZombie" and .54 or .94
	actor.stride = ((actor.stride or z.id * .382) + dt*rate*actor.walk_weight/period) % 1
end

function M.gait(z, actor, front, phase)
	if not suits[z.kind] then return end
	if z.state == "walk" then
		local a = (actor.stride or 0) * math.pi * 2
		return 0.027 * math.sin(a), 1 - 0.018 * math.sin(a + 0.4)^2
	elseif z.state == "attack" then
		local bite = (1 + math.sin(phase * math.pi * 2)) / 2
		return front and 0 or -0.049 * bite, 1 - (front and 0.053 or 0.026) * bite
	end
end

local poles = { DancerPolZombie = true, DancePolZombie2 = true }
local ducks = { BucketZombieDuck = true, ConeZombieDuck = true }
local lawn = { TallIceNutZombie = true, TallNutFootballZombie = true, ZombieDuck = true,
	BucketZombieDuck = true, ConeZombieDuck = true, JacksonZombie = true, PeaShooterZombie = true, DollDiamond = true, DollGold = true, DollSilver = true,
	CherryPaperZombie = true, BucketNutZombie = true, IronPeaZombie = true, CherryNutZombie = true }

local function water_frame(z, phase, jumping)
	local k = z.kind
	if k == "SnorkleZombie" then
		if not z.in_water and not z.snorkel_phase then return 1 end
		if z.snorkel_phase == "eat" then return 4 end
		if z.snorkel_phase == "uptoeat" then return (z.snorkel_time or 0) < 0.4 and 2 or 4 end
		return z.snorkel_phase == "backtoswim" and 2 or 3
	elseif k == "Dolphinrider" or k == "SnowDolphinrider" then
		return (jumping or z.whale_jump) and 3 or (z.vaulted or z.vault_blocked) and 4 or z.in_water and 2 or 1
	elseif k == "DrownZombie" then
		return z.trident_spent and 4 or z.trident_throw_time and 3 or (z.trident_delay or 9) < 0.5 and 2 or 1
	elseif k == "SubmarineZombie" or k == "LandSubmarine" or k == "DriverZombie" or k == "SuperDriver" or k == "JacksonDriver" then
		return z.state == "die" and 4 or z.hp < z.max_hp * 0.5 and 3 or phase < 0.5 and 2 or 1
	elseif k == "ElitePaperZombie" then
		return z.state == "die" and 4 or z.scholar_angry and 3 or z.state == "attack" and 2 or 1
	elseif k == "JackboxZombie" or k == "SuperJackboxZombie" then
		return z.jackbox_open_left and 3 or not z.metal and 4 or phase < 0.5 and 2 or 1
	elseif k == "BalloonZombie" or k == "IronBalloonZombie" then
		return z.balloon_fall_left and 3 or not z.flying and 4 or phase < 0.5 and 2 or 1
	elseif k == "KirovZombie" then
		return (z.kirov_crash_at or z.state == "die") and 4 or z.kirov_reload_left and 3 or phase < 0.5 and 2 or 1
	elseif k == "MinerZombie" then
		return z.miner_phase and 3 or z.underground and 2 or z.state == "attack" and 4 or 1
	end
end

function M.bungi_frame(left)
	return left < Rules.bungi_grab_time * 0.5 and 3 or left <= Rules.bungi_grab_time and 2 or 1
end

function M.bungi_height(board, left)
	local units = 0.5 + Rules.bungi_drop_speed * (left - Rules.bungi_grab_time)
	return math.max(0, units) * board.ch / board:unity_row_height()
end

local function roof_frame(z, phase, jumping)
	local k = z.kind
	if k == "SuperGargantuar" then
		return z.smash_elapsed and (z.smash_elapsed >= Rules.armored_giant.smash_hit and 3 or 2) or 1
	elseif k == "BlackFootball" then
		return z.armor_hp == 0 and 3 or z.state == "attack" and 2 or 1
	elseif k == "CherryPaperZ95" then
		return z.paper_angry and 3 or z.gatling_bursts and z.gatling_bursts[1] and 2 or 1
	elseif k == "RandomPlusZombie" then
		return z.hp < z.max_hp * 0.6 and 3 or phase < 0.5 and 2 or 1
	elseif k == "PogoZombie" or k == "SuperPogoZombie" then
		return not z.metal and 3 or (jumping or z.big_jump_vy or phase < 0.5) and 2 or 1
	elseif k == "LadderZombie" then
		return z.armor2_hp == 0 and 3 or z.ladder_target and 2 or 1
	elseif k == "BungiZombie" then
		return M.bungi_frame(z.bungi_timer or 0)
	elseif k == "CatapultZombie" or k == "CherryCatapultZombie" then
		local firing = z.catapult_clip == "shoot" or z.catapult_clip == "shoot2"
		return firing and (z.catapult_target and 2 or 3) or 1
	elseif k == "MachineNutZombie" then
		return z.hp < z.max_hp * 0.5 and 3 or phase < 0.5 and 2 or 1
	elseif k == "IronGargantuar" then
		return z.armored_ball_elapsed and 3 or z.state == "attack" and 2 or 1
	elseif k == "Gargantuar" or k == "RedGargantuar" then
		return z.imp_throw_elapsed and 3 or z.smash_elapsed and 2 or 1
	elseif k == "ImpZombie" then
		return z.state == "thrown" and 3 or z.state == "attack" and 2 or 1
	end
end

-- 这几种角色的第 4 帧属于技能或落地，不能拿来表示死亡。
local fallen = {
	SnorkleZombie = true, Dolphinrider = true, SnowDolphinrider = true, DrownZombie = true,
	JackboxZombie = true, SuperJackboxZombie = true, BalloonZombie = true,
	IronBalloonZombie = true, MinerZombie = true,
}

-- 牙齿合拢在相位 1/4。两次伤害间隔可能不同，最后一口需跨片段接到第一口。
function M.bite_phase(z, fallback)
	local timing = z.state == "attack" and z.bite_clip_time and Rules.zombie_bite_clips[z.kind]
	if not timing then return fallback end
	local t, events = z.bite_clip_time, timing.events
	local prev = events[#events] - timing.length
	for _, next_at in ipairs(events) do
		if t < next_at then return ((t - prev) / (next_at - prev) + 0.25) % 1 end
		prev = next_at
	end
	return ((t - prev) / (events[1] + timing.length - prev) + 0.25) % 1
end

function M.zombie(z, phase, front, jumping)
	local k = z.kind
	if z.state == "die" and fallen[k] then
		return (front and "fx_clay_facing_fallen_" or "fx_clay_side_fallen_") .. k, true
	end
	local roof = roof_frame(z, phase, jumping)
	if roof then return M.frame(k, z.state == "die" and 4 or roof, front) end
	local water = water_frame(z, phase, jumping)
	if water then return M.frame(k, water, front) end
	if poles[k] then
		local frame = z.state == "die" and 4 or z.pole_jump_time and 2
			or (z.vaulted or z.vault_blocked) and 3 or 1
		return M.frame(k, frame, front)
	end
	if ducks[k] and z.armor_hp == 0 then k = "ZombieDuck" end
	if k == "TallNutFootballZombie" and z.armor_hp == 0 then k = "FootballZombie" end
	if lawn[k] then
		if z.state == "die" then return M.frame(k, 4, front) end
		if k == "CherryPaperZombie" and z.armor2_hp == 0 then return M.frame(k, 3, front) end
		if (k == "BucketNutZombie" or k == "CherryNutZombie" or k == "TallIceNutZombie") and z.armor_hp == 0 then
			k = "NormalZombie"
		else
			local strike = z.shoot_windup or z.shoot_blend_left or z.state == "attack" and phase < 0.5
			local stride = phase < 0.5 or k == "CherryPaperZombie"
			return M.frame(k, strike and 2 or stride and 1 or 3, front)
		end
	end
	if not suits[k] and k ~= "PolevaulterZombie" and k ~= "FootballZombie" and k ~= "PaperZombie" then return end
	local model = suits[k] and "NormalZombie" or k
	local prefix = front and "fx_clay_facing_" or "fx_clay_side_"
	if z.state == "die" then
		return M.frame(k, 4, front)
	end
	if z.pole_jump_time then return M.frame(k, 2, front) end
	local bare = k == "NormalZombie" or k == "FlagZombie" and z.lose_hand or z.vaulted or z.vault_blocked
		or k == "DoorZombie" and z.armor2_hp == 0
		or k == "PaperZombie" and (z.paper_angry or z.paper_roar_left or z.armor2_hp == 0)
		or (k == "BucketZombie" or k == "ConeZombie" or k == "FootballZombie") and z.armor_hp == 0
	local biting = z.state == "attack" and phase < 0.52
	if bare then
		-- 断臂后保持受损轮廓，不能在下一口临时长出手臂。
		if z.lose_hand then return prefix .. "hurt_" .. model end
		if biting then return prefix .. "bite_" .. model end
		if front and phase < 0.5 then return prefix .. "bare_" .. model end
		if k ~= "NormalZombie" then return M.frame(k, 3, front) end
	elseif biting then
		return M.frame(k, 2, front)
	end
	if phase < 0.5 then return M.frame(k, 1, front) end
end

return M
