-- 骨骼外部材质（perspective_quad）stream 缓存的口径。
--
-- 背景：pqmat.sprite() 在创建时就把 sprite 的 uv 烘进 command stream，rig 按
-- (sprite id, 量化缩放) 缓存它以免逐帧重编。但引擎每次 load_sprites 都会把图集
-- 最后一页重排，已注册 sprite 的 rect/uv 随之改变；缓存不失效就会继续用旧坐标，
-- 采样到图集别处（实机表现为换过关卡后植物周围多出一块淡色矩形）。
-- 口径：缓存必须按 src/view/sprites.lua 的 epoch 整体失效。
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

-- 假材质：rig 只用到 .sprite(id, opts)，返回值当 command stream 用
local calls = 0
package.loaded["ext.material.perspective_quad"] = {
	supports_brightness = true,
	sprite = function(id, opts)
		calls = calls + 1
		return { id = id, opts = opts }
	end,
}

-- 假图集：epoch 手动推进；bundle 永远就绪，隔离掉流式门控
local fake = {
	-- 该用例提供普通骨架图集，不包含主题专用动作帧。
	known = function(name) return not name:match("^fx_clay_") end,
	epoch = 0,
	get = function()
		return 1
	end,
	bundle = function()
		return {}
	end,
}
package.loaded["src.view.sprites"] = fake
package.loaded["src.view.rig"] = nil

local rig = require "src.view.rig"
local rigs = require "gen.rigs"
local pq_stream = require "src.view.pq_stream"

if not rigs.SunShroom then
	print("  skip  gen.rigs 缺 SunShroom（先运行 make rigs）")
	os.exit(0)
end

local batch = {
	layer = function() end,
	add = function() end,
}

local r = rig.new("SunShroom", { unit = 100 })
check("骨架可创建", r ~= nil)
if r then
	r:play "idle"
	r:update(0)
	r.blend_from = nil
	-- 蘑菇头部在 idle 里有轻微的挤压缩放；直接摆一个确定非均匀的姿势，
	-- 让绘制走外部材质，不依赖动画数据的具体数值。
	r.scale_c[2] = { 1.0, 0.8 }
	r.world_cache = {}
	r:draw(batch, 0, 0)
	local first = calls
	check("非均匀部件走外部材质", first > 0, tostring(first))

	r:draw(batch, 0, 0)
	check("同代图集复用 stream", calls == first, ("%d -> %d"):format(first, calls))

	-- 新包装入 → 末页重排 → uv 变化：缓存必须重建
	fake.epoch = fake.epoch + 1
	r:draw(batch, 0, 0)
	check("图集代数变化后重建 stream", calls > first, ("%d -> %d"):format(first, calls))

	-- 缓存层本身的口径：代一变旧条目全丢，不会留着旧 uv 的 stream
	check("stream 缓存有条目", pq_stream.count() > 0, tostring(pq_stream.count()))
	fake.epoch = fake.epoch + 1
	local stream = pq_stream.sprite(1, { sin_angle = 0, cos_angle = 1, scale_x = 1, scale_y = 1 })
	check("图集代数变化后缓存重置",
		stream ~= nil and pq_stream.count() == 1, tostring(pq_stream.count()))
end

do
	local normal = pq_stream.sprite(2, { scale_x = 1, scale_y = 1 })
	local bright = pq_stream.sprite(2, { scale_x = 1, scale_y = 1, brightness = 2.5 })
	check("同一贴图的普通与发亮命令分别缓存", normal ~= bright
		and bright.opts.brightness == 2.5
		and bright == pq_stream.sprite(2, { scale_x = 1, scale_y = 1, brightness = 2.5 }))
end

if rigs.MagnetBlover then
	local actors = require("src.view.actors").new()
	local plant = { id = 1, kind = "MagnetBlover" }
	local world = { plants = { plant }, zombies = {} }
	actors:update(world, 1 / 60)
	local wind = actors.plants[plant.id].rig
	check("磁力三叶草入场播放吹风动作", wind.state == "blow" and wind.once)
	actors:update(world, wind:clip_length())
	actors:update(world, 0)
	check("吹风动作播完后循环播放", wind.state == "blowloop" and not wind.once)
end

local actors = require("src.view.actors").new()
if rigs.PotatoMine then
	local H = require "tests.lib.harness"
	local world = H.world { scene = "Day" }
	local mine = world:place_preplant { id = "PotatoMine", col = 3, row = 2 }
	mine.arm_timer = 1 / 60
	local mine_actors = require("src.view.actors").new()
	mine_actors:update(world, 0)
	local mine_rig = mine_actors.plants[mine.id].rig
	check("准备期间土豆雷显示地下姿态", mine_rig.state == "idle")
	H.tick_once(world)
	mine_actors:update(world, 1 / 30)
	check("开始出土时画面从出土首帧开始", mine_rig.state == "rise" and mine_rig.time == 0)
	H.tick(world, 49 / 60)
	mine_actors:update(world, 0)
	check("出土姿态跟随逻辑帧而非渲染帧", mine_rig.state == "rise"
		and math.abs(mine_rig.time - 49 / 60) <= 1e-9)
	H.tick_once(world)
	mine_actors:update(world, 0)
	check("土豆雷就绪后切换到出土后的姿态", mine.armed and mine_rig.state == "armed")
end

if rigs.SunFlower then
	local H = require "tests.lib.harness"
	local level = H.level { scene = "Night", deck = { "SunFlower" } }
	level.adventure = true
	local world = require("src.battle.world").new(level)
	world.sun_rng = function() return 1 end
	local plant = H.plant(world, "SunFlower", 3, 2)
	H.tick(world, 241 / 60)
	local bright_actors = require("src.view.actors").new()
	local observed_brightness
	local capture = { layer = function() end, add = function(_, art)
		if type(art) == "table" and art.opts.brightness then
			observed_brightness = art.opts.brightness
		end
	end }
	local function draw_after(frames)
		H.tick(world, frames / 60)
		observed_brightness = nil
		bright_actors:update(world, 1 / 60)
		bright_actors:draw_plants(capture, world)
		return observed_brightness
	end
	check("产光倒计时到期时开始亮度脉冲，仍未生成阳光",
		plant.production_bright_at == world.time and #world.suns == 0)
	check("十五帧后把 2.5 倍亮度提交给骨骼贴图",
		draw_after(15) == 2.5 and #world.suns == 0)
	check("第三十帧亮度达到 4，阳光在同一帧生成",
		draw_after(15) == 4 and #world.suns == 1)
	check("第四十五帧亮度回落至 2.5", draw_after(15) == 2.5)
	check("第六十帧恢复普通贴图绘制", draw_after(15) == nil)
end

if rigs.Marigold and rigs.GoldPot then
	local H = require "tests.lib.harness"
	local level = H.level { scene = "Roof" }
	level.adventure, level.money = true, 3000
	local world = require("src.battle.world").new(level)
	local flower = world:place_preplant { id = "Marigold", col = 3, row = 2 }
	local pot = world:place_preplant { id = "GoldPot", col = 3, row = 2 }
	flower.coin_timer, pot.coin_timer = 1 / 60, 1 / 60
	local bright_actors = require("src.view.actors").new()
	local batch = { layer = function() end, add = function() end }
	local function draw_after(frames)
		H.tick(world, frames / 60)
		bright_actors:update(world, 1 / 60)
		bright_actors:draw_plants(batch, world)
		return bright_actors.plants[flower.id].rig.brightness, bright_actors.plants[pot.id].rig.brightness
	end
	local flower_bright, pot_bright = draw_after(16)
	check("金盏花与金花盆出币前使用同一亮度曲线", flower_bright == 2.5 and pot_bright == 2.5 and #world.suns == 0)
	flower_bright, pot_bright = draw_after(15)
	check("金盏花与金花盆在亮度峰值时各产一枚钱币", flower_bright == 4 and pot_bright == 4
		and #world.suns == 2 and world.suns[1].coin and world.suns[2].coin)
	flower_bright, pot_bright = draw_after(30)
	check("出币后的金盏花与金花盆恢复普通亮度", flower_bright == nil and pot_bright == nil)
end

do
	local crushed_actors = require("src.view.actors").new()
	local get = fake.get
	fake.get = function(key)
		if key == "Pot" then return 21 end
		if key == "LilyPad" then return nil end
		return get(key)
	end
	fake.size = function() return 80, 60 end
	local draws, layer = {}, nil
	local capture = {
		layer = function(_, ...) layer = { ... } end,
		add = function(_, art) draws[#draws + 1] = { art = art, layer = layer } end,
	}
	local world = { plants = { { id = 2, kind = "Pot", x = 600, y = 400 } }, zombies = {}, time = 1,
		board = { screen_y = function(_, x, y) return y + x / 10 end } }
	crushed_actors:add_crushed { kind = "Pot", layer = "Pot", x = 600, y = 400, at = world.time }
	crushed_actors:draw_plants(capture, world)
	local flat = draws[1]
	check("残影在补种植株下方，以原站位的屋顶高度为底",
		#draws == 2 and flat.art.id == 21 and draws[2].art == 21
		and math.abs(flat.layer[2] + 40 * flat.layer[1] - 600) < 1e-6
		and math.abs(flat.layer[3] + 60 * flat.layer[1] * 0.2 - 460) < 1e-6)
	check("残影宽度不缩放，高度乘 0.2", flat.art.opts.scale_x == 1 and flat.art.opts.scale_y == 0.2)
	world.plants = {}
	world.time = 4 - 1 / 60
	crushed_actors:update(world, 1 / 60)
	draws = {}
	crushed_actors:draw_plants(capture, world)
	check("三秒结束前残影仍可见", #draws == 1)
	world.time = 4
	crushed_actors:update(world, 1 / 60)
	draws = {}
	crushed_actors:draw_plants(capture, world)
	check("三秒到期清除残影", #draws == 0)
	if rigs.LilyPad then
		crushed_actors:add_crushed { kind = "LilyPad", layer = "Lily", x = 600, y = 400, at = world.time }
		crushed_actors:draw_plants(capture, world)
		check("无独立立绘的睡莲可用骨架部件绘制残影", #draws == 1 and draws[1].art.id == 1)
	end
	fake.get, fake.size = get, nil
end

if rigs.SpikeRock then
	local plant = { id = 1, kind = "SpikeRock", anim = "attack", spike_attack_age = 0 }
	local world = { plants = { plant }, zombies = {} }
	actors:update(world, 1 / 60)
	local rock = actors.plants[plant.id].rig
	check("地刺王扎胎从攻击片段首帧开始播放", rock.state == "attack" and rock.once and rock.time == 0)
	plant.spike_attack_age = 17 / 60 * 1.2
	actors:update(world, 1 / 30)
	check("地刺王扎胎骨架随战斗时钟推进", rock.time == plant.spike_attack_age and not rock.blend_from)
	plant.spike_attack_age, plant.anim = nil, "idle"
	actors:update(world, 1 / 60)
	check("地刺王扎胎结束后恢复待机动作", rock.state == "idle")
end

if rigs.SpikeRock and rigs.Pumpkin then
	local layer_actors = require("src.view.actors").new()
	local spike = { id = 1, kind = "IceSpikeRock", anim = "attack", spike_attack_age = 20 / 60 }
	local shell = { id = 2, kind = "CaltropPumpkin", anim = "idle", layer = "Pumpkin" }
	layer_actors:update({ plants = { spike, shell }, zombies = {} }, 1 / 60)
	local core_actor = layer_actors.plants[spike.id]
	local shell_actor = layer_actors.plants[shell.id]
	check("缺融合外观时仍可绘制寒冰地刺王攻击和地刺南瓜待机",
		core_actor and core_actor.rig.state == "attack" and core_actor.rig.time == spike.spike_attack_age
		and shell_actor and shell_actor.rig.state == "idle")
end

if rigs.PolevaulterZombie then
	local pole_actors = require("src.view.actors").new()
	local pole = { id = 1, kind = "PolevaulterZombie", state = "vault", pole_jump_time = 1.4,
		x = 800, y = 560, hp = 720, max_hp = 720 }
	local world = { plants = {}, zombies = { pole } }
	pole_actors:update(world, 1 / 60)
	local actor = pole_actors.zombies[pole.id]
	check("撑杆骨架按战斗进度播放跳跃，并隐藏影子",
		actor.rig.state == "jump" and math.abs(actor.rig.time - 1.4) < 1e-6
		and actor.anchor and not actor.rig.active[actor.anchor])
	pole.state, pole.pole_jump_time, pole.vaulted = "walk", nil, true
	pole_actors:update(world, 1 / 60)
	check("撑杆落地后恢复影子并切换到慢步", actor.rig.state == "walk2" and actor.rig.active[actor.anchor])
end

if rigs.CherryCatapultZombie then
	local truck_actors = require("src.view.actors").new()
	local truck = { id = 1, kind = "CherryCatapultZombie", state = "shoot", basketballs = 20,
		catapult_clip = "walk1", catapult_time = 8 / 60, x = 800, y = 560, hp = 900, max_hp = 900 }
	local world = { plants = {}, zombies = { truck } }
	truck_actors:update(world, 1 / 60)
	local rig = truck_actors.zombies[truck.id].rig
	check("投篮车转红前移时按逻辑进度播放红车步态", rig.state == "walk1" and math.abs(rig.time - 8 / 60) < 1e-6)
	truck.catapult_clip, truck.catapult_time = "shoot2", 64 / 60
	truck_actors:update(world, 1 / 60)
	check("爆破投篮车骨架对齐出手帧", rig.state == "shoot2" and math.abs(rig.time - 64 / 60) < 1e-6)
	truck.catapult_time = 0
	truck_actors:update(world, 1 / 60)
	check("爆破投篮循环回到片段首帧", rig.state == "shoot2" and rig.time == 0)
	truck.state, truck.basketballs, truck.catapult_clip, truck.catapult_time = "walk", 0, nil, nil
	truck_actors:update(world, 1 / 60)
	check("投篮弹药用尽后切换到继续行驶的动作", rig.state == "walk2")
	truck.state, truck.catapult_puncture_at, truck.die_timer = "die", 2, 1.75
	truck_actors:update(world, 1 / 30)
	check("投篮车扎胎后播放摇晃，动画进度跟随退场倒计时",
		rig.state == "shake" and math.abs(rig.time - (0.25 % rig:clip_length())) < 1e-6)
end

if rigs.CatapultZombie then
	local truck = { id = 1, kind = "CatapultZombie", state = "die",
		catapult_puncture_at = 2, die_timer = 1.75 }
	actors:update({ plants = {}, zombies = { truck } }, 1 / 30)
	local rig = actors.zombies[1].rig
	check("普通投篮车按控制器的 1.5 倍速播放扎胎动作",
		rig.state == "shake" and math.abs(rig.time - (0.375 % rig:clip_length())) < 1e-6)
end

if rigs.IronGargantuar then
	local board = require("src.core.board").of("Roof")
	local zombie = { id = 1, kind = "IronGargantuar", state = "walk", hp = 3000, max_hp = 3000,
		x = board:col_center(5), y = board:row_bottom(3) }
	zombie.roof_shadow_y = board:physics_y(zombie.x, zombie.y) - board:roof_zombie_lift() - 7
	local world = { plants = {}, zombies = { zombie }, board = board }
	actors:update(world, 0)
	local actor = actors.zombies[zombie.id]
	actor.rig.draw_order = { actor.anchor }
	local x, y
	local render = {
		layer = function(_, _, _, px, py)
			if px then x, y = px, py end
		end,
		add = function() end,
	}
	for _, flip in ipairs({ false, true }) do
		zombie.flip = flip
		x, y = nil, nil
		actors:draw_zombies(render, world)
		check("机械巨人骨架的 Shadow 与实时站位对齐（镜像 " .. tostring(flip) .. "）",
			x and math.abs(x - zombie.x) < 1e-6
			and math.abs(y - board:screen_y(zombie.x, zombie.y) + board:roof_zombie_lift() + 7) < 1e-6)
	end
end

do
	local pads = require("src.view.actors").new()
	pads.appear.LilyPad = { sprite = 1, w = 100, h = 74 }
	pads.appear.SunFlower = { sprite = 2, w = 70, h = 100 }
	local pad = { id = 1, kind = "LilyPad", x = 100, y = 100, lily_crop = "SunFlower" }
	local world = { plants = { pad }, board = { screen_y = function(_, _, y) return y end } }
	local drawn = {}
	local render = { layer = function() end, add = function(_, id) drawn[#drawn + 1] = id end }
	pads:draw_plants(render, world, nil, 120)
	check("染色睡莲渲染载荷图标", #drawn == 2 and drawn[1] == 1 and drawn[2] == 2)
	pads.appear.SunFlower = false
	drawn = {}
	pads:draw_plants(render, world, nil, 120)
	check("载荷图标未装载时睡莲仍可绘制", #drawn == 1 and drawn[1] == 1)
end

if rigs.GloomShroom then
	local interval = require("src.battle.rules").plants.GloomShroom.interval
	local plant = { id = 1, kind = "GloomShroom", anim = "attack", anim_timer = interval - 0.6 }
	local world = { plants = { plant }, zombies = {} }
	actors:update(world, 1 / 60)
	local gloom = actors.plants[1].rig
	check("忧郁菇播放攻击骨架，动作时间与喷击对齐", gloom.state == "attack" and math.abs(gloom.time - 0.6) < 1e-9)
	plant.anim_timer = interval
	actors:update(world, 1 / 60)
	check("忧郁菇下一轮喷击重新从攻击动作首帧播放", gloom.state == "attack" and gloom.time == 0)
end

if rigs.Umbrellaleaf then
	local plant = { id = 1, kind = "Umbrellaleaf", anim = "block", anim_timer = 0.5 }
	local world = { plants = { plant }, zombies = {} }
	actors:update(world, 1 / 60)
	local umbrella = actors.plants[1].rig
	check("保护伞撑伞骨架跟随逻辑动作时间", umbrella.state == "block" and umbrella.time == 0.25)
	plant.anim_timer = 0.75
	actors:update(world, 1 / 60)
	check("新一轮撑伞从首帧播放", umbrella.state == "block" and umbrella.time == 0)
end

if rigs.CobCannon then
	local plant = { id = 1, kind = "CobCannon", cannon_ready_at = 36, anim = "charge" }
	local world = { plants = { plant }, zombies = {} }
	actors:update(world, 1 / 60)
	local cannon = actors.plants[plant.id].rig
	check("玉米炮以 1.2 倍速播放入膛动作",
		cannon.state == "charge" and cannon.once and math.abs(cannon.time - 0.02) < 1e-9)
	plant.anim = "idle2"
	actors:update(world, 0)
	check("玉米炮装好后使用带炮弹的待命动作", cannon.state == "idle2" and not cannon.once)
	plant.anim = "shooting"
	actors:update(world, 0)
	check("玉米炮发射使用 shooting 骨架动作", cannon.state == "shooting" and cannon.once)
end

for index, kind in ipairs({ "DoorZombie", "IronPeaDoorZombie" }) do
	if rigs[kind] then
		local zombie = { id = index, kind = kind, state = "walk", armor2_hp = 1100 }
		local world = { plants = {}, zombies = { zombie } }
		actors:update(world, 0)
		check(kind .. " 持门时使用原步态并保留铁门", actors.zombies[index].rig.state == "walk"
			and not actors.zombies[index].rig.sprite_overrides)
		zombie.armor2_hp = 0
		actors:update(world, 0)
		local actor = actors.zombies[index].rig
		check(kind .. " 失去铁门后切到无门步态",
			actor.state == (kind == "DoorZombie" and "losewalk" or "walk2"))
		zombie.state = "attack"
		actors:update(world, 0)
		check(kind .. " 失去铁门后啃咬也不会绘制铁门和持盾手臂",
			actor.state == "attack" and actor.sprite_overrides and actor.sprite_overrides[15974] == 0
			and actor.sprite_overrides[15804] == 0)
	end
end

local function hides_part(actor, name)
	if not actor.hidden_parts then
		return false
	end
	name = name:lower()
	for i, part in ipairs(actor.data.parts) do
		if part.name and part.name:lower() == name and actor.hidden_parts[i] then
			return true
		end
	end
	return false
end

if rigs.NormalZombie then
	local zombie = { id = 81, kind = "NormalZombie", state = "walk" }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[81].rig
	check("普通僵尸未掉臂时保留外臂和手掌",
		not actor.hidden_parts and not actor.sprite_overrides)
	zombie.lose_hand = true
	actors:update(world, 0)
	check("普通僵尸掉臂后隐藏外臂下段与手掌",
		hides_part(actor, "Zombie_outerarm_lower") and hides_part(actor, "Zombie_outerarm_hand"))
	check("普通僵尸掉臂后外臂上段换成骨茬图并带贴图元数据",
		actor.sprite_overrides and actor.sprite_overrides[23428] == 11706 and actor.ids[11706] ~= nil)
	zombie.state = "attack"
	actors:update(world, 1.4)
	check("掉臂后啃咬仍隐藏手掌", actor.state == "attack" and hides_part(actor, "Zombie_outerarm_hand"))
	zombie.lose_hand = nil
	actors:update(world, 0)
	check("掉臂标记清除后恢复外臂和手掌",
		not actor.hidden_parts and not actor.sprite_overrides)
end

if rigs.SnowNormalZombie then
	local zombie = { id = 82, kind = "SnowNormalZombie", state = "walk", lose_hand = true }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[82].rig
	check("雪地普通僵尸掉臂换成雪地骨茬上臂",
		actor.sprite_overrides and actor.sprite_overrides[24269] == 18686
		and hides_part(actor, "Zombie_outerarm_lower") and hides_part(actor, "Zombie_outerarm_hand"))
end

if rigs.DoorZombie then
	local zombie = { id = 83, kind = "DoorZombie", state = "walk", armor2_hp = 0, lose_hand = true }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[83].rig
	check("失去铁门后掉臂同时隐藏铁门与手掌并换骨茬上臂",
		actor.sprite_overrides and actor.sprite_overrides[15974] == 0
		and actor.sprite_overrides[15804] == 0 and actor.sprite_overrides[23428] == 11706
		and hides_part(actor, "Zombie_outerarm_lower") and hides_part(actor, "Zombie_outerarm_hand"))
end

if rigs.JacksonZombie then
	local zombie = { id = 84, kind = "JacksonZombie", state = "walk", lose_hand = true }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[84].rig
	check("杰克逊僵尸掉臂隐藏外臂下段与手掌并换骨茬上臂",
		actor.sprite_overrides and actor.sprite_overrides[21114] == 14799
		and actor.ids[14799] ~= nil
		and hides_part(actor, "Zombie_Jackson_outerarm_lower")
		and hides_part(actor, "Zombie_Jackson_outerarm_hand"))
end

if rigs.PaperZombie then
	local zombie = { id = 85, kind = "PaperZombie", state = "walk", lose_hand = true }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[85].rig
	check("读报僵尸掉臂隐藏左臂下段与 eating 手并换上 upper2",
		actor.sprite_overrides and actor.sprite_overrides[8194] == 7883
		and actor.ids[7883] ~= nil
		and hides_part(actor, "Zombie_paper_leftarm_lower")
		and hides_part(actor, "Zombie_paper_hands3"))
end

if rigs.JackboxZombie then
	local zombie = { id = 86, kind = "JackboxZombie", state = "walk", lose_hand = true }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[86].rig
	check("小丑僵尸掉臂把外包外臂下段换成 lower2 骨茬图",
		actor.sprite_overrides and actor.sprite_overrides[12799] == 16175
		and actor.ids[16175] ~= nil and not actor.hidden_parts)
end

if rigs.FootballZombie then
	local zombie = { id = 87, kind = "FootballZombie", state = "walk", lose_hand = true }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[87].rig
	check("橄榄球僵尸掉臂隐藏整条左臂且不换上臂骨茬",
		not actor.sprite_overrides
		and hides_part(actor, "Zombie_football_leftarm_hand")
		and hides_part(actor, "Zombie_football_leftarm_upper")
		and hides_part(actor, "Zombie_football_leftarm_eatinglower")
		and hides_part(actor, "Zombie_football_leftarm_eatinghand"))
end

if rigs.SuperPogoZombie then
	local zombie = { id = 88, kind = "SuperPogoZombie", state = "walk", lose_hand = true }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[88].rig
	check("超级跳跳僵尸掉臂换成 inactive 的 upper2_1 备件",
		actor.sprite_overrides and actor.sprite_overrides[7773] == 7316
		and actor.ids[7316] ~= nil
		and hides_part(actor, "Zombie_pogo_outerarm_lower")
		and hides_part(actor, "Zombie_outerarm_hand"))
end

if rigs.FootballZombie then
	local zombie = { id = 1, kind = "FootballZombie", state = "walk", armor_hp = 1400 }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[1].rig
	check("橄榄球僵尸掉帽前佩戴头盔", not actor.sprite_overrides)
	zombie.armor_hp = 0
	actors:update(world, 0)
	check("橄榄球僵尸掉帽后不再绘制头盔", actor.sprite_overrides and actor.sprite_overrides[7352] == 0)
end

for _, kind in ipairs({ "JackboxZombie", "SuperJackboxZombie" }) do
	if rigs[kind] then
		local zombie = { id = 1, kind = kind, state = "pop", metal = true }
		local world = { plants = {}, zombies = { zombie } }
		actors:update(world, 0)
		local actor = actors.zombies[1].rig
		check(kind .. " 持匣开箱时保留道具部件", not actor.sprite_overrides)
		zombie.metal, zombie.state = false, "walk"
		actors:update(world, 0)
		local hidden = actor.sprite_overrides
		check(kind .. " 缴械后隐藏盒身、摇柄和弹出的玩偶",
			hidden and hidden[20247] == 0 and hidden[13405] == 0 and hidden[15114] == 0
			and hidden[16326] == 0 and hidden[16158] == 0 and hidden[18017] == nil)
	end
end

if rigs.BungiZombie then
	local grab_time = require("src.battle.rules").bungi_grab_time
	local zombie = { id = 1, kind = "BungiZombie", state = "walk", bungi_timer = grab_time + 1 / 60 }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[1].rig
	check("蹦极下降时保留待机姿势", actor.state == "idle" and not actor.once)
	zombie.bungi_timer = grab_time
	actors:update(world, 0)
	check("蹦极落地时开始播放抓取动画", actor.state == "attack" and actor.once and actor.time == 0)
end

if rigs.IronGargantuar then
	local zombie = { id = 1, kind = "IronGargantuar", state = "walk", hp = 3000, max_hp = 3000, metal = true }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[1].rig
	check("机械巨人高韧性时只显示完好部件", actor.sprite_overrides[20868] == 0
		and actor.sprite_overrides[18344] == nil)
	zombie.hp = 2000
	actors:update(world, 0)
	check("机械巨人剩三分之二韧性时切换受损部件", actor.sprite_overrides[18344] == 0
		and actor.sprite_overrides[20868] == nil and actor.sprite_overrides[9470] == 0)
	zombie.hp, zombie.metal = 1000, false
	actors:update(world, 0)
	check("磁吸掉头后保留受损部件和机械巨人行走动画", actor.state == "walk"
		and actor.sprite_overrides[12460] == 0 and actor.sprite_overrides[20510] == nil)
end

if rigs.Gargantuar then
	local zombie = { id = 1, kind = "Gargantuar", state = "attack", smash_elapsed = 110 / 60 }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 1 / 60)
	local actor = actors.zombies[1].rig
	check("巨人砸击骨架与落锤时钟同步", actor.state == "attack" and actor.once and actor.time == zombie.smash_elapsed)
	zombie.smash_elapsed = 0
	actors:update(world, 1 / 60)
	check("略过步行帧时下一次砸击仍从首帧开始", actor.time == 0)
end

if rigs.KirovZombie then
	local Rules = require "src.battle.rules"
	local zombie = { id = 1, kind = "KirovZombie", state = "walk", kirov_reload_left = Rules.kirov.reload }
	local world = { plants = {}, zombies = { zombie }, time = 1 }
	actors:update(world, 1 / 60)
	local actor = actors.zombies[1].rig
	check("飞艇投弹时隐藏仍挂在机身的炸弹", actor.state == "throw" and actor.once and actor.sprite_overrides)
	zombie.kirov_reload_left = Rules.kirov.reload - 1
	actors:update(world, 1 / 60)
	check("飞艇投弹动作与补弹时钟同步", actor.time == Rules.kirov.anim_rate)
	zombie.kirov_reload_left, zombie.kirov_crash_at = nil, world.time + 0.25
	actors:update(world, 1 / 60)
	check("飞艇在死亡结算之前播放坠落并与逻辑时钟同步", actor.state == "crash"
		and actor.once and actor.time == 0.75 and zombie.state ~= "die")
end

if rigs.BalloonZombie then
	local zombie = { id = 1, kind = "BalloonZombie", state = "walk", flying = false, balloon_fall_left = 0.75 }
	local world = { plants = {}, zombies = { zombie }, time = 2 }
	actors:update(world, 1 / 60)
	local actor = actors.zombies[1].rig
	check("普通气球按坠落逻辑时钟以 0.8 倍速采样", actor.state == "fall" and actor.once and actor.time == 0.4)
	zombie.balloon_fall_left = nil
	actors:update(world, 1 / 60)
	check("普通气球结束坠落后切换地面步态", actor.state == "walk2" and not actor.once)
end

if rigs.IronBalloonZombie then
	local duration = require("src.battle.rules").balloon_fall.iron_duration
	local zombie = { id = 1, kind = "IronBalloonZombie", state = "walk", flying = true }
	local world = { plants = {}, zombies = { zombie }, time = 2 }
	actors:update(world, 1 / 60)
	local actor = actors.zombies[1].rig
	check("铁桶坚果气球还在飞行时使用飞行动作", actor.state == "walk" and not actor.once)
	zombie.flying, zombie.balloon_fall_left = false, duration
	actors:update(world, 1 / 60)
	check("地面换甲时播放坠落片段首帧", actor.state == "fall" and actor.once and actor.time == 0)
	zombie.balloon_fall_left = duration - 0.5
	actors:update(world, 1 / 60)
	check("铁桶坚果气球以 0.8 倍速采样坠落片段", actor.state == "fall" and actor.time == 0.4)
	zombie.balloon_fall_left = duration - 75 / 60
	actors:update(world, 1 / 60)
	check("铁桶坚果气球第 75 帧仍处于坠落片段", actor.state == "fall" and actor.time == 1)
	zombie.balloon_fall_left = nil
	actors:update(world, 1 / 60)
	check("坠落片段结束后切换地面步态", actor.state == "walk2" and not actor.once)
	zombie.state, zombie.balloon_fall_left = "die", duration - 0.5
	actors:update(world, 1 / 60)
	check("坠落期间死亡立即显示死亡动作", actor.state == "die" and actor.once)
end

if rigs.MinerZombie then
	local zombie = { id = 1, kind = "MinerZombie", state = "walk", underground = true, metal = true }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[1].rig
	check("矿工潜行播放挖掘动画", actor.state == "dig" and not actor.sprite_overrides)
	zombie.miner_phase, zombie.miner_clip_time, zombie.metal = "rise", 0.55, false
	actors:update(world, 0)
	check("自然出土按逻辑时钟播放起身并隐藏矿镐", actor.state == "landing" and actor.once
		and actor.time == 0.55 and actor.sprite_overrides[23568] == 0)
	zombie.miner_phase, zombie.miner_clip_time, zombie.underground = "dizzy", 0.25, false
	actors:update(world, 0)
	check("自然出土后播放晕眩", actor.state == "dizzy" and actor.time == 0.25)
	zombie.miner_phase, zombie.miner_clip_time = "surprise", 0.5
	actors:update(world, 0)
	check("失镐使用另一段出土动画", actor.state == "landing 1" and actor.time == 0.5)
end

if rigs.SnowDolphinrider then
	local zombie = { id = 1, kind = "SnowDolphinrider", state = "walk", in_water = true }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0.1)
	local actor = actors.zombies[1].rig
	check("白鲸在水路冲刺时播放骑行姿态", actor.state == "ride" and math.abs(actor.time - 0.08) < 1e-6)
	zombie.whale_jump = 0.85
	actors:update(world, 0.1)
	check("白鲸跳跃姿态跟随逻辑帧", actor.state == "dolphinjump" and actor.once and actor.time == 0.85)
	zombie.whale_jump, zombie.vaulted, zombie.moving_right = nil, true, true
	actors:update(world, 0)
	check("白鲸折返后改为游泳姿态", actor.state == "swim")
	zombie.state, zombie.bite_clip_time = "attack", 0.6
	actors:update(world, 0.1)
	check("白鲸啃咬姿态跟随伤害计时", actor.state == "eat" and actor.time == 0.6)
end

if rigs.PogoZombie then
	local zombie = { id = 1, kind = "PogoZombie", state = "walk", metal = true, pogo_clip_time = 0.78 }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0.1)
	local actor = actors.zombies[1].rig
	check("普通跳跳的持杆骨架使用逻辑相位", actor.state == "walk" and actor.time == 0.78)
	zombie.pogo_clip_time = 0.06
	actors:update(world, 0.1)
	check("普通跳跳落地后骨架同步回到下一轮", actor.time == 0.06)
	zombie.pogo_clip_time, zombie.metal = nil, false
	actors:update(world, 0.1)
	check("普通跳跳断杆后改用步行状态", actor.state == "walk2")
end

if rigs.SuperPogoZombie then
	local zombie = { id = 1, kind = "SuperPogoZombie", state = "pogo_charge", metal = true }
	local world = { plants = {}, zombies = { zombie } }
	actors:update(world, 0)
	local actor = actors.zombies[1].rig
	check("瓜跳蓄力时播放待机动作", actor.state == "idle")
	zombie.state, zombie.big_jump_vy = "walk", 6
	actors:update(world, 0)
	check("瓜跳腾空时播放大跳动作", actor.state == "jump2" and actor.once)
	zombie.big_jump_vy, zombie.metal = nil, false
	actors:update(world, 0)
	check("瓜跳断杆后改用步行状态", actor.state == "walk2")
end

do
	local H = require "tests.lib.harness"
	local Projection = require "src.view.battle_projection"
	local world = H.world { scene = "Roof" }
	local pea = world:place_preplant { id = "PeaShooter", col = 2, row = 2 }
	local flower = world:place_preplant { id = "SunFlower", col = 6, row = 1 }
	local zombie = world:spawn_zombie("NormalZombie", 2)
	zombie.x = world.board:col_center(3)
	zombie.big_jump_height = 0.2
	local projected = require("src.view.actors").new({ cell_h = world.board.ch })
	projected:update(world, 0)
	local p = Projection.new(world.board, { x = 36, y = 284, w = 828, h = 1180 })
	local poses = {}
	local function capture_pose(entity, actor)
		actor.rig.draw = function(_, _, x, y, scale)
			poses[#poses + 1] = { id = entity.id, x = x, y = y, scale = scale }
		end
	end
	capture_pose(pea, projected.plants[pea.id])
	capture_pose(flower, projected.plants[flower.id])
	capture_pose(zombie, projected.zombies[zombie.id])
	local hash = world:hash()
	projected:draw_projected(batch, world, p)
	check("竖版按地面深度混排植物与僵尸", #poses == 3 and poses[1].id == flower.id
		and poses[2].id == zombie.id and poses[3].id == pea.id)
	local x, y = p:foot(pea.x, pea.y)
	check("竖版植物使用脚底投影且保持直立缩放", math.abs(poses[3].x - x) < 1e-6
		and math.abs(poses[3].y - y) < 1e-6 and poses[3].scale > 0)
	local zx, zy = p:foot(zombie.x, world.board:zombie_shadow_y(zombie),
		zombie.big_jump_height * world.board.ch / world.board:unity_row_height())
	check("竖版僵尸腾空高度沿屏幕向上", math.abs(poses[2].x - zx) < 1e-6 and math.abs(poses[2].y - zy) < 1e-6)
	check("投影绘制不改 World 状态或共享几何", world:hash() == hash and world.board == p.board)
	local first = projected:ghost("PeaShooter", false, 90)
	local resized = projected:ghost("PeaShooter", false, 180)
	check("切换布局后预览按新尺寸重建", first ~= resized and resized.height == 180)
	local live = projected.plants[pea.id].rig
	live.time, live.hidden_parts = 0.25, { [2] = true }
	local old_unit = live.unit
	projected:resize(world.board.ch * 1.25)
	check("换场景格距保留动画和部件显隐", projected.plants[pea.id].rig == live and live.time == 0.25
		and live.hidden_parts[2] and math.abs(live.unit / old_unit - 1.25) < 1e-6)
	check("调整呈现单位仍不改世界哈希", world:hash() == hash)
end

-- 方向匹配美术接入点：注册后竖版画正式方向图，不再走侧视骨架占位。
do
	local H = require "tests.lib.harness"
	local Facing = require "src.view.facing"
	local Projection = require "src.view.battle_projection"
	local stub = package.loaded["src.view.sprites"]
	stub.size = stub.size or function() return 100, 100 end
	local world = H.world { scene = "Day" }
	local pea = world:place_preplant { id = "PeaShooter", col = 2, row = 2 }
	local zombie = world:spawn_zombie("NormalZombie", 2)
	local actors = require("src.view.actors").new({ cell_h = world.board.ch })
	actors:update(world, 0)
	local p = Projection.new(world.board, { x = 36, y = 284, w = 828, h = 1180 })
	local hash = world:hash()
	actors:draw_projected(batch, world, p)
	check("未注册方向美术时标记为占位", actors.facing_placeholder == true)

	local rig_draws = 0
	for _, actor in pairs(actors.plants) do
		if actor.rig then actor.rig.draw = function() rig_draws = rig_draws + 1 end end
	end
	for _, actor in pairs(actors.zombies) do
		if actor.rig then actor.rig.draw = function() rig_draws = rig_draws + 1 end end
	end
	check("方向美术拒绝非法朝向", Facing.register("PeaShooter", "left", "art_x") == false)
	check("方向美术注册成功", Facing.register("PeaShooter", "up", "art_pea_up")
		and Facing.register("NormalZombie", "down", "art_zombie_down"))
	check("方向美术按朝向取图", Facing.art("PeaShooter", "up") == "art_pea_up"
		and Facing.art("PeaShooter", "down") == nil and Facing.art("NormalZombie", "down") == "art_zombie_down")
	actors:draw_projected(batch, world, p)
	check("注册后不再标记占位", actors.facing_placeholder == false)
	check("注册后不再画侧视骨架", rig_draws == 0, rig_draws)
	check("方向美术绘制不改世界", world:hash() == hash and pea ~= nil and zombie ~= nil)
	Facing.clear()
	actors:draw_projected(batch, world, p)
	check("清空注册后回到占位", actors.facing_placeholder == true)
end

-- 方向美术必须真的随图集打出来：映射里的精灵名在 gen/data/atlas.lua 里都要有战斗包归属，
-- 否则竖版会静默退回侧视占位（facing_placeholder 永远为 true）。
do
	local Facing = require "src.view.facing"
	local ok_art, art = pcall(require, "src.data.facing")
	local ok_atlas, atlas = pcall(require, "gen.data.atlas")
	check("方向美术映射与图集可加载", ok_art and type(art) == "table" and ok_atlas and type(atlas) == "table")
	local total, missing = 0, {}
	for kind, dirs in pairs(art or {}) do
		for facing, sprite in pairs(dirs) do
			total = total + 1
			local entry = atlas and atlas[sprite]
			if type(entry) ~= "table" or type(entry.bundle) ~= "string" or not entry.bundle:match("^battle")
					or (entry.w or 0) <= 0 or (entry.h or 0) <= 0 then
				missing[#missing + 1] = ("%s/%s=%s"):format(kind, facing, tostring(sprite))
			end
		end
	end
	check("方向美术精灵都进了战斗图集包", total > 0 and #missing == 0, table.concat(missing, ", "))
	Facing.clear()
	check("方向美术装载条数与映射一致", Facing.load() == total, total)
	Facing.clear()
end

-- 方向图与骨架的分工：只有方向图表达不了的形态（死亡等）才退回骨架；掉防具、掉臂
-- 仍然走方向图——竖版僵尸几乎一进场就在挨打，一旦掉臂/掉护具就退回侧视骨架，
-- 后半辈子都是侧视图、也丢掉分层动作（见 src/view/actors.lua 的 facing_intact）。
do
	local H = require "tests.lib.harness"
	local Facing = require "src.view.facing"
	local Projection = require "src.view.battle_projection"
	local stub = package.loaded["src.view.sprites"]
	stub.size = stub.size or function() return 100, 100 end
	local world = H.world { scene = "Day" }
	local cone = world:spawn_zombie("ConeZombie", 2)
	local actors = require("src.view.actors").new({ cell_h = world.board.ch })
	actors:update(world, 0)
	local p = Projection.new(world.board, { x = 36, y = 284, w = 828, h = 1180 })
	local rig_draws = 0
	local function count_rigs()
		rig_draws = 0
		for _, actor in pairs(actors.zombies) do
			if actor.rig then actor.rig.draw = function() rig_draws = rig_draws + 1 end end
		end
	end
	Facing.register("ConeZombie", "down", "art_cone_down")
	count_rigs()
	actors:draw_projected(batch, world, p)
	check("护具完好时僵尸走方向图", rig_draws == 0 and cone.armor_hp > 0, rig_draws)
	cone.armor_hp = 0
	count_rigs()
	actors:draw_projected(batch, world, p)
	check("护具被打掉后仍走方向图", rig_draws == 0, rig_draws)
	cone.lose_hand = true
	count_rigs()
	actors:draw_projected(batch, world, p)
	check("掉臂后仍走方向图", rig_draws == 0, rig_draws)
	cone.armor_hp = 370
	cone.state = "die"
	count_rigs()
	actors:draw_projected(batch, world, p)
	check("死亡时退回骨架", rig_draws > 0, rig_draws)
	Facing.clear()
end

print("")
if failures > 0 then
	print(("FAILED: %d"):format(failures))
	os.exit(1)
end
print "ALL OK"
