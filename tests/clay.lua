local clay = require "src.modes.clay"
local world = require("src.battle.world").new(clay.level())
clay.populate(world)
assert(#world.plants == 12 and #world.zombies == 5)
local counts = {}
for _, plant in ipairs(world.plants) do counts[plant.kind] = (counts[plant.kind] or 0) + 1 end
assert(counts.PeaShooter == 1 and counts.SnowPea == 2 and counts.DoubleShooter == 2 and counts.WallNut == 2 and counts.SunFlower == 3)
assert(counts.Chomper == 1 and counts.PotatoMine == 1)
assert(#world.level.deck == 8 and #world.level.zombiesToAppear == 8)
local target = world.zombies[4]
assert(target.kind == "NormalZombie" and world:plant(6, 4, "CherryBomb"))
local facing = require "src.view.facing"
facing.load()
for _, p in ipairs(world.plants) do
	assert(world.level.card_names[p.kind] and facing.art(p.kind, "up"))
end
for _, z in ipairs(world.zombies) do
	assert(facing.art(z.kind, "down"))
end
local fired = false
for _ = 1, 240 do
	world:tick(1 / 60)
	if #world.projectiles > 0 then fired = true end
end
assert(fired)
assert(not world:plant_at(6, 4) and target.hp <= 0)
for _, name in ipairs(world.level.zombiesToAppear) do
	assert(facing.art(name, "down"))
end
print("clay battle OK")

local actions = require "src.view.clay_actions"
-- 跨过多个步态周期，尤其检查循环接缝和暂停后的首帧。
for _, front in ipairs { false, true } do
	local z = { kind = "NormalZombie", state = "walk", id = 3 }
	local actor = { stride = 0.99 }
	local a, h = actions.gait(z, actor, front, 0)
	for tick = 1, 180 do
		actions.step(actor, z, 1 / 60)
		local angle, height = actions.gait(z, actor, front, 0)
		assert(math.abs(angle - a) < 0.004 and math.abs(height - h) < 0.003)
		a, h = angle, height
	end
	local before = actor.stride
	z.freeze_timer = 1
	actions.step(actor, z, 0.2)
	assert(actor.stride == before)
	z.freeze_timer, z.slow_timer = 0, 1
	actions.step(actor, z, 0.094)
	assert(math.abs((actor.stride - before) % 1 - 0.05) < 1e-8)
	local p = { kind = "PeaShooter", id = 1 }
	local rest, size = actions.plant_motion(p, {}, 1, front)
	actor.released = 1
	local start, base = actions.plant_motion(p, actor, 1, front)
	assert(start == rest and base == size)
	local kick, compressed = actions.plant_motion(p, actor, 1.067, front)
	assert(front and compressed < base - 0.04 or not front and kick < start - 0.05)
	local finish, settled = actions.plant_motion(p, actor, 1.25, front)
	local idle, normal = actions.plant_motion(p, {}, 1.25, front)
	assert(finish == idle and settled == normal)
end
local atlas = require "gen.data.atlas"
for _, key in ipairs { "fx_glove", "fx_shovel" } do
	local icon = assert(atlas[key], key)
	assert(icon.w == 96 and icon.h == 96 and icon.bundle == "battle_00", key)
end
for _, front in ipairs { false, true } do
	local z = { kind = "NormalZombie", state = "attack" }
	for _, tick in ipairs { 20, 66 } do
		z.bite_clip_time = tick / 60
		local phase = actions.bite_phase(z, 0.9)
		assert(actions.zombie(z, phase, front):find("_bite_"))
	end
	for _, tick in ipairs { 43, 2.5 } do
		z.bite_clip_time = tick / 60
		assert(actions.bite_phase(z, 0.1) > 0.52)
	end
end
do
	local actor, z = {}, { hp = 100, armor_hp = 30 }
	assert(not actions.damage_light(actor, z, 0))
	z.armor_hp = 10
	local peak = actions.damage_light(actor, z, 1)
	assert(peak > 1 and actions.damage_light(actor, z, 1) == peak)
	assert(actions.damage_light(actor, z, 1.06) < peak and not actions.damage_light(actor, z, 1.13))
	z.hp = 90
	assert(actions.damage_light(actor, z, 2) == peak)
	z.state = "die"
	assert(not actions.damage_light(actor, z, 2))
end
for _, name in ipairs { "silver_coin", "gold_coin", "coffee" } do
	for i = 1, 4 do
		local frame = assert(atlas["fx_clay_" .. name .. "_" .. i])
		assert(frame.bundle == "battle_00" and frame.w > 0 and frame.h > 0)
	end
end
local rigs = require "gen.rigs"
for _, front in ipairs { false, true } do
	for _, list in ipairs { world.level.deck, world.level.zombiesToAppear } do
		for _, kind in ipairs(list) do
			for i = 1, 4 do
				local name = actions.frame(kind, i, front)
				assert(atlas[name] and atlas[name].bundle == rigs[kind].bundle, name)
				assert(atlas[name] and atlas[name].w == 160 and atlas[name].h == 160, name)
			end
		end
	end
	for _, kind in ipairs(world.level.zombiesToAppear) do
		local z = { kind = kind, armor_hp = 100, armor2_hp = 100, state = "attack" }
		assert(atlas[actions.zombie(z, 0.1, front)])
		z.armor_hp, z.armor2_hp = 0, 0
		z.vaulted = kind == "PolevaulterZombie"
		local bite = actions.zombie(z, 0.1, front)
		assert(atlas[bite] and (kind == "FlagZombie" or bite:find("_bite_")), kind)
		z.state, z.lose_hand = "walk", true
		local hurt = actions.zombie(z, 0.8, front)
		assert(atlas[hurt] and hurt:find("_hurt_"))
		z.state = "attack"
		assert(actions.zombie(z, 0.1, front) == hurt)
		z.state = "die"
		assert(actions.zombie(z, 0.8, front) == actions.frame(kind, 4, front))
	end
	local mine = { kind = "PotatoMine" }
	assert(actions.plant(mine, 0, front) == actions.frame(mine.kind, 1, front))
	mine.mine_rise_left = 0.1
	assert(actions.plant(mine, 0, front) == actions.frame(mine.kind, 2, front))
	mine.armed = true
	assert(actions.plant(mine, 0, front) == actions.frame(mine.kind, 3, front))
end
print("clay action atlas OK")

-- 以首次通关时带齐主卡的资源清单为准，包括融合和套娃亡语。
local adventure = require "src.modes.adventure"
local rules = require "src.battle.rules"
local checked = {}
local function check_actor(kind, direction)
	if checked[kind] then return end
	checked[kind] = true
	local bundle = assert(rigs[kind], kind).bundle
	local art = assert(facing.art(kind, direction), kind)
	assert(atlas[art] and atlas[art].bundle == bundle and atlas[kind], kind)
	for _, front in ipairs { true, false } do
		for i = 1, 4 do
			local frame = actions.frame(kind, i, front)
			assert(atlas[frame] and atlas[frame].bundle == bundle, frame)
		end
	end
	if rules.doll_next[kind] then check_actor(rules.doll_next[kind], direction) end
end
for stage = 1, 9 do
	local picks = {}
	for i = 1, #adventure.cards(stage - 1, stage, false), 2 do picks[#picks + 1] = i end
	local level = assert(adventure.plan(stage, stage - 1, picks, false))
	local need = adventure.assets(level)
	for _, kind in ipairs(need.zombiesToAppear) do check_actor(kind, "down") end
	-- 第七关开始礼盒可随机开出其他章节的植物，单独验收主卡。
	for _, kind in ipairs(stage <= 6 and need.usePlant or level.deck) do check_actor(kind, "up") end
end
assert(checked.DollSilver and checked.PeaMine and checked.GatlingPea and checked.CherryNutZombie)
local gift = require("src.battle.world").new(assert(adventure.plan(7, 6, {1,3,5,7,9,11,13}, false)))
assert(gift:plant(3, 3, "Present", 7))
assert(gift.events[1].type == "gift_open" and gift:plant_at(3, 3).kind ~= "Present")
print("clay adventure assets OK")

-- 夜间主卡已超过十张，逐个核对可选卡，同时按教学要求建关。
for stage = 10, 18 do
	local picks = { 1 }
	for index, card in ipairs(adventure.cards(stage - 1, stage, false)) do
		if not card.secondary then
			check_actor(card.kind, "up")
			if card.kind == adventure.required_plant(stage) then picks[1] = index end
		end
	end
	local level = assert(adventure.plan(stage, stage - 1, picks, false))
	assert(level.sceneKey == "Night" and atlas.bg_Night)
	for _, kind in ipairs(adventure.assets(level).zombiesToAppear) do
		check_actor(kind, "down")
		local def = rules.zombies[kind]
		if def.vault_minion then check_actor(def.vault_minion, "down") end
		if def.dance_minion then check_actor(def.dance_minion, "down") end
	end
end
for _, kind in ipairs { "SunShroom", "NutChomper", "IceFumeShroom", "IceScaredyShroom", "DoomFume" } do
	check_actor(kind, "up")
end
for i, left in ipairs { 5, 3, 1, 0.3 } do
	local plant = { kind = "Gravebuster", clear_timer = left }
	local key = actions.grave(plant)
	assert(key == "fx_clay_grave_" .. i and atlas[key])
	assert(atlas[actions.plant(plant, 0, true)])
end
for _, front in ipairs { false, true } do
	for _, kind in ipairs { "ScaredyShroom", "IceScaredyShroom" } do
		local p = { kind = kind, anim = "scaredidle" }
		assert(actions.plant(p, 0, front) == actions.frame(kind, 3, front))
		p.asleep = true
		assert(actions.plant(p, 0, front) == actions.frame(kind, 4, front))
	end
	local p = { kind = "DoomFume", doom_fume_hit_at = 1, doom_fume_shoot_until = 2 }
	assert(actions.plant(p, 0, front) == actions.frame(p.kind, 2, front))
	p.doom_fume_hit_at = nil
	assert(actions.plant(p, 1, front) == actions.frame(p.kind, 3, front))
	assert(not actions.plant(p, 2, front))
end
print("clay night OK")

-- 泳池普通关按必选卡建关，传送带关只能用关卡自带卡组。
for stage = 19, 36 do
	local picks = { 1 }
	for i, card in ipairs(adventure.cards(stage - 1, stage, false)) do
		if not card.secondary then
			check_actor(card.kind, "up")
			if card.kind == adventure.required_plant(stage) then picks[1] = i end
		end
	end
	if adventure.is_conveyor(stage) then picks = nil end
	local level = assert(adventure.plan(stage, stage - 1, picks, false))
	local key = stage <= 27 and "Pool" or "NightPool"
	local bg = assert(atlas["bg_" .. key])
	assert(level.sceneKey == key and bg.w == 1280 and bg.h == 660)
	for row = 1, 6 do assert(not not level.board:is_water(row, 4) == (row == 3 or row == 4)) end
	for _, kind in ipairs(level.deck) do check_actor(kind, "up") end
	for _, kind in ipairs(adventure.assets(level).zombiesToAppear) do
		check_actor(kind, "down")
		local water = rules.zombies[kind].water_form
		if water then check_actor(water, "down") end
	end
end
for _, kind in ipairs { "Threekelp", "JalaSpike", "CherrySplit", "LanternCactus", "SeaMagnet",
	"MagnetStar", "MagnetCactus", "SunSeaShroom" } do check_actor(kind, "up") end
for _, front in ipairs { false, true } do
	local z = { kind = "SnorkleZombie", in_water = true }
	assert(actions.zombie(z, 0, front) == actions.frame(z.kind, 3, front))
	z.snorkel_phase = "uptoeat"
	assert(actions.zombie(z, 0, front) == actions.frame(z.kind, 2, front))
	z.snorkel_phase = "eat"
	assert(actions.zombie(z, 0, front) == actions.frame(z.kind, 4, front))
	local squash = { kind = "Squash", squash_started = 0, squash_flight = {} }
	assert(actions.plant(squash, 2, front) == actions.frame("Squash", 3, front))
	squash.squash_flight.hit = true
	assert(actions.plant(squash, 3, front) == actions.frame("Squash", 4, front))
	for _, hit in ipairs(rules.spike_attacks.SpikeRock.hits) do
		local p = { kind = "SpikeRock", spike_attack_age = hit }
		assert(actions.plant(p, 0, front) == actions.frame("SpikeRock", 3, front))
	end
end
for kind in ("SnorkleZombie Dolphinrider SnowDolphinrider DrownZombie JackboxZombie SuperJackboxZombie BalloonZombie IronBalloonZombie MinerZombie"):gmatch("%S+") do
	for _, front in ipairs { false, true } do
		local z = { kind = kind, state = "die", flying = true, metal = true, in_water = true }
		local key, fallen = actions.zombie(z, 0.3, front, true)
		assert(fallen and key == (front and "fx_clay_facing_fallen_" or "fx_clay_side_fallen_") .. kind)
		assert(atlas[key].bundle == atlas[actions.frame(kind, 1, front)].bundle, key)
	end
end
print("clay pool OK")

-- 屋顶两种视角必须随角色分包到达。
for stage = 37, 45 do
	local picks = { 1 }
	for index, card in ipairs(adventure.cards(stage - 1, stage, false)) do
		if not card.secondary then
			check_actor(card.kind, "up")
			if card.kind == adventure.required_plant(stage) then picks[1] = index end
		end
	end
	if adventure.is_conveyor(stage) then picks = nil end
	local level = assert(adventure.plan(stage, stage - 1, picks, false))
	assert(level.sceneKey == "Roof")
	for _, p in ipairs(level.pre or {}) do check_actor(p.id, "up") end
	for _, kind in ipairs(level.deck) do check_actor(kind, "up") end
	for _, kind in ipairs(adventure.assets(level).zombiesToAppear) do
		check_actor(kind, "down")
	end
end
for _, kind in ipairs { "PogoZombie", "LadderZombie", "BungiZombie", "CatapultZombie", "MachineNutZombie", "SuperPogoZombie", "Gargantuar", "ImpZombie",
	"IronGargantuar", "RedGargantuar", "CherryCatapultZombie" } do
	check_actor(kind, "down")
	for _, front in ipairs { false, true } do
		local z = { kind = kind, state = "die", hp = 0, max_hp = 100 }
		assert(actions.zombie(z, 0, front) == actions.frame(kind, 4, front))
	end
end
local H = require "tests.lib.harness"
do
	local rules = require "src.battle.rules"
	for kind, muzzle in pairs { SmallPuff = { 32.9, -47.4 }, FumeShroom = { 44.5, -84.2 },
		ScaredyShroom = { 27.3, -56.9 }, DoomFume = { 42.5, -82.2 } } do
		local m = assert(rules.plants[kind].muzzle, kind)
		assert(m.x == muzzle[1] and m.y == muzzle[2], kind)
	end
	for kind, cells in pairs { FumeShroom = 4, IceFumeShroom = 700 / 135 } do
		local w = H.world { scene = "Night", deck = { kind } }
		local p = w:place_preplant { id = kind, row = 2, col = 2 }
		local z = H.spawn(w, "NormalZombie", 2)
		z.x = w.board:col_center(5)
		assert(w:fire_projectile(p, rules.plants[kind]))
		local ev = assert(H.events(w, "shoot")[1])
		assert(ev.fume_end == p.x + w.board.cw * cells and z.hp < z.max_hp)
	end
end
for _, kind in ipairs { "Cabbagepult", "Cornpult", "Melonpult" } do
	local w = H.world({ scene = "Roof", deck = { kind } })
	local plant = H.plant(w, kind, 2, 3)
	local enemy = H.spawn(w, "NormalZombie", 3)
	enemy.x = w.board:col_center(7)
	plant.timer = 0
	local stages = {}
	for tick = 1, 75 do
		w.time = tick / 60
		w:update_plants(1 / 60)
		local n = plant.lob_shot_at and 2 or #w.projectiles == 1 and (plant.anim_timer > 0.16 and 3 or 4)
		if n and (plant.anim == "shoot" or plant.anim == "shoot2") then
			stages[n] = true
			for _, front in ipairs { false, true } do
				assert(actions.plant(plant, w.time, front) == actions.frame(kind, n, front))
			end
		end
	end
	assert(stages[2] and stages[3] and stages[4], kind)
end

for _, front in ipairs { false, true } do
	local cannon = { kind = "CobCannon", anim = "idle" }
	assert(actions.plant(cannon, 0, front) == actions.frame(cannon.kind, 4, front))
	cannon.cannon_shot = { target = {} }
	assert(actions.plant(cannon, 0, front) == actions.frame(cannon.kind, 2, front))
	cannon.cannon_shot.target = nil
	assert(actions.plant(cannon, 0, front) == actions.frame(cannon.kind, 3, front))
	local truck = { kind = "CherryCatapultZombie", catapult_clip = "shoot2", catapult_target = {} }
	assert(actions.zombie(truck, 0, front) == actions.frame(truck.kind, 2, front))
	truck.catapult_target = nil
	assert(actions.zombie(truck, 0, front) == actions.frame(truck.kind, 3, front))
	local giant = { kind = "RedGargantuar", smash_elapsed = 0 }
	assert(actions.zombie(giant, 0, front) == actions.frame(giant.kind, 2, front))
	giant.smash_elapsed, giant.imp_throw_elapsed = nil, 0
	assert(actions.zombie(giant, 0, front) == actions.frame(giant.kind, 3, front))
end
print("clay roof OK")

local roof = assert(atlas.bg_Roof)
assert(roof.w == 1280 and roof.h == 660)
for _, kind in ipairs { "SilverPot", "GoldPot", "SilverCabbage", "GoldCabbage",
	"SilverCorn", "GoldCorn", "SilverUmbrella", "GoldUmbrella" } do
	check_actor(kind, "up")
end
local picks = {}
for i, card in ipairs(adventure.cards(42, 43, false)) do
	if not card.secondary and (card.kind == "Marigold" or card.kind == "Cabbagepult") then
		picks[#picks + 1] = i
	end
end
local preload = {}
for _, kind in ipairs(adventure.assets(assert(adventure.plan(43, 42, picks, false))).usePlant) do
	preload[kind] = true
end
assert(preload.SilverCabbage and preload.GoldCabbage)
-- 直接走第 42 关的教学，检查实际出弹前后两种朝向的动作。
local lesson = assert(adventure.plan(42, 41, { 1 }, false))
local money = require("src.battle.world").new(lesson)
local function wait_for(step, ticks)
	for _ = 1, ticks do
		money:tick(1 / 60)
		if money.gold_lesson == step then return end
	end
	error(step)
end
local function check_cast(kind, count)
	local previous, fired = 1, 0
	for _ = 1, 90 do
		local total, next_release = 0, nil
		for _, plant in ipairs(money.plants) do
			if plant.kind == kind and plant.gold_cast_at then
				total = total + 1
				next_release = next_release or plant.gold_release
				assert(plant.gold_release == next_release)
				if next_release ~= previous or next_release == 1 then
					local expected = next_release == 1 and 2 or 3
					for _, front in ipairs { false, true } do
						assert(actions.plant(plant, money.time, front) == actions.frame(kind, expected, front))
					end
				end
			end
		end
		assert(total == count, kind)
		if next_release ~= previous then
			assert(next_release == previous + 1)
			fired, previous = fired + 1, next_release
			if fired == #rules.gold_casts[kind].release then return end
		end
		money:tick(1 / 60)
	end
	error(kind)
end
wait_for("upgrade", 310)
assert(money:gold_coffee(3, 2))
check_cast("GoldCabbage", 1)
wait_for("defend", 250)
assert(money:gold_coffee(5, 3))
check_cast("GoldCorn", 5)
print("clay gold OK")

-- 礼盒可能跨章节开出基础植物，通关奖励会进入下一轮卡池。
local gift_level = assert(adventure.plan(7, 6, { 1, 3, 13 }, false))
assert(#gift_level.present_plants > 0)
for _, kind in ipairs(gift_level.present_plants) do check_actor(kind, "up") end
for _, card in ipairs(adventure.cards(45, 1, false)) do
	if not card.secondary then check_actor(card.kind, "up") end
end
check_actor("TwinMarigold", "up")
for _, front in ipairs { true, false } do
	local furnace = { kind = "PineFurnace", hp = 300, max_hp = 300, furnace_melt_left = 0.1 }
	assert(actions.plant(furnace, 1, front) == actions.frame(furnace.kind, 3, front))
	local peach = { kind = "IcePeach", fuse = 0.1 }
	assert(actions.plant(peach, 1, front) == actions.frame(peach.kind, 4, front))
	for _, kind in ipairs { "ElectricOnion", "FrozenPear", "PassionFruit" } do
		local shooter = { kind = kind, anim = "shoot", anim_timer = 0.49 }
		assert(actions.plant(shooter, 1, front) == actions.frame(kind, 3, front))
		shooter.anim_timer = 0.2
		assert(actions.plant(shooter, 1, front) == actions.frame(kind, 4, front))
	end
end
print("clay gifts OK")

for _, kind in ipairs { "IronNut", "IronPea", "IronSquash", "HelmetGatling", "TallNutFootball",
	"BigSunShroom", "NutFume", "SunSquash" } do
	check_actor(kind, "up")
end
for _, front in ipairs { true, false } do
	for _, kind in ipairs { "IronSquash", "SunSquash" } do
		local plant = { kind = kind, lunge = 0.4 }
		assert(actions.plant(plant, 0, front) == actions.frame(kind, 2, front))
		plant.lunge = 0.15
		assert(actions.plant(plant, 0.25, front) == actions.frame(kind, 3, front))
	end
	local pea = { kind = "IronPea", pea_shot_age = 0 }
	assert(actions.plant(pea, 0, front) == actions.frame(pea.kind, 2, front))
	assert(actions.plant(pea, 0, front, { released = 0 }) == actions.frame(pea.kind, 3, front))
	for _, kind in ipairs { "IronNut", "TallNutFootball" } do
		local plant = { kind = kind, hp = 20, max_hp = 100 }
		assert(actions.plant(plant, 0, front) == actions.frame(kind, 4, front))
	end
end
for kind, moving in pairs { LawnMower = "move", PoolCleaner = "water" } do
	local rig = require("gen.rigs." .. kind)
	local parts = {}
	for i, part in ipairs(rig.parts) do
		if part.sprite > 0 then
			parts[part.name] = i
			assert(atlas["p" .. part.sprite].bundle == "battle_00", part.name)
		end
	end
	local clip = rig.clips[moving]
	for _, part in ipairs(kind == "LawnMower" and { "rear", "front", "blade" } or { "propeller" }) do
		local rotation = clip.rot[parts[part]]
		assert(rotation and math.abs(rotation[#rotation][2] - rotation[1][2]) >= 360, part)
	end
	if kind == "LawnMower" then
		local pull = rig.clips.shoot.pos[parts.starter]
		assert(pull[2][3] > pull[1][3] and pull[#pull][3] == pull[1][3])
	end
end
print("clay gear and mowers OK")

-- 只检查战斗逻辑能实际种出的载荷，与 World 的配方过滤一致。
for _, recipe in ipairs(rules.lily_fusions) do
	if rules.plants[recipe[3]] then check_actor(recipe[3], "up") end
end
check_actor("WinterMelon", "up")
for kind in pairs(actions.lunges) do
	local p = { kind = kind, lunge = 0.4, target_x = 220 }
	local x, lift = actions.jump(p, 0, 100, 100)
	assert(x == 100 and lift == 0)
	p.lunge = 0.15
	x, lift = actions.jump(p, 0.25, 100, 100)
	assert(x == 160 and lift == 80)
	p.lunge = 0
	x, lift = actions.jump(p, 0.4, 100, 100)
	assert(x == p.target_x and lift == 0)
end
local bouncing = { kind = "SquashNut", squash_started = 0, squash_airborne = true }
local midpoint = (rules.squash.nut_takeoff + rules.squash.nut_hit) / 2
local x, lift = actions.jump(bouncing, midpoint, 100, 100)
assert(x == 100 and math.abs(lift - 80) < 1e-6)
for _, front in ipairs { false, true } do
	bouncing.squash_airborne = true
	assert(actions.plant(bouncing, midpoint, front) == actions.frame("SquashNut", 3, front))
	bouncing.squash_airborne = nil
	assert(actions.plant(bouncing, rules.squash.nut_hit, front) == actions.frame("SquashNut", 4, front))
	local melon = { kind = "WinterMelon", lob_shot_at = 1 }
	assert(actions.plant(melon, 0, front) == actions.frame(melon.kind, 2, front))
	melon.lob_shot_at, melon.anim, melon.anim_timer = nil, "shoot", 0.5
	assert(actions.plant(melon, 1, front) == actions.frame(melon.kind, 3, front))
end
print("clay lily fusions OK")

-- 通过运行时骨架采样角度，避免只有导出的曲线在变、车轮实际静止。
local original_sprites = package.loaded["src.view.sprites"]
local original_rig = package.loaded["src.view.rig"]
package.loaded["src.view.rig"] = nil
package.loaded["src.view.sprites"] = {
	epoch = 0,
	get = function(name) return tonumber(name:match("^p(%d+)$")) end,
	bundle = function() return {} end,
}
local Rig = require "src.view.rig"
for kind, state in pairs { LawnMower = "move", PoolCleaner = "water" } do
	local r = assert(Rig.new(kind, { unit = 100 }))
	r:play(state)
	r:update(0.1)
	local names = {}
	for i, p in ipairs(r.data.parts) do names[p.name] = i end
	local wheel = names.rear or names.propeller
	local a = r:world(wheel)[3]
	r:update(0.05)
	local b = r:world(wheel)[3]
	assert(math.abs(a - b) > 0.3)
end
package.loaded["src.view.sprites"] = original_sprites
package.loaded["src.view.rig"] = original_rig
print("clay vehicle motion OK")

-- 将该进度下全部主卡并入临时资源清单，覆盖单次十张选卡放不下的融合组合。
-- 实际建关仍用合法的必选卡，传送带仍按关卡自带卡组。
for _, offset in ipairs { 0, 45 } do
	for stage = 1, 45 do
		local cleared = offset + stage - 1
		local picks, mains = { 1 }, {}
		for i, card in ipairs(adventure.cards(cleared, stage, false)) do
			if not card.secondary then
				mains[#mains + 1] = card.kind
				if card.kind == adventure.required_plant(stage) then picks[1] = i end
			end
		end
		if adventure.is_conveyor(stage) then picks = nil end
		for difficulty = 0, 6 do
			local level = assert(adventure.plan(stage, cleared, picks, false, difficulty))
			if picks then level.deck = mains end
			local needed = adventure.assets(level)
			for _, kind in ipairs(needed.usePlant) do check_actor(kind, "up") end
			for _, kind in ipairs(needed.zombiesToAppear) do check_actor(kind, "down") end
		end
	end
end
for _, front in ipairs { true, false } do
	local pot = { kind = "UmbrellaPot", occupant = { kind = "CornUmbrella", anim = "block", anim_timer = 0.4 } }
	for _, plant in ipairs { pot, pot.occupant } do
		assert(actions.plant(plant, 0, front) == actions.frame(plant.kind, 3, front))
	end
	for _, kind in ipairs { "IceCaltrop", "FireSpikeRock", "IceSpikeRock" } do
		local p = { kind = kind, spike_attack_age = rules.spike_attacks[kind].hits[1] }
		assert(actions.plant(p, 0, front) == actions.frame(kind, 3, front))
	end
end
print("clay adventure preload OK")
check_actor("MachineNut-3", "up")
check_actor(rules.zombie_gift.land, "down")
for _, kind in ipairs(rules.zombie_gift.contents) do check_actor(kind, "down") end
for _, kind in ipairs(rules.zombie_gift.water) do check_actor(kind, "down") end
for _, child in ipairs(rules.jackson_driver_summons) do check_actor(child.kind, "down") end
for _, front in ipairs { false, true } do
	for offset, element in pairs { [0] = false, [4] = "ice", [8] = "fire" } do
		for frame, hp in ipairs { 100, 60, 30, 200 } do
			local p = { kind = "MachineNut-3", machine_element = element, hp = hp, max_hp = 100 }
			local key = actions.plant(p, 0, front)
			assert(key == actions.frame(p.kind, offset + frame, front))
			assert(atlas[key].bundle == rigs[p.kind].bundle, key)
		end
	end
	local z = { kind = "SuperGargantuar", smash_elapsed = 0 }
	assert(actions.zombie(z, 0, front) == actions.frame(z.kind, 2, front))
	z.smash_elapsed = rules.armored_giant.smash_hit
	assert(actions.zombie(z, 0, front) == actions.frame(z.kind, 3, front))
end
print("clay reinforcements OK")
