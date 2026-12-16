-- 种植规则门禁：地形（水路/陆生/空中）、承托层（睡莲/花盆）与同格叠层。
-- 纯 Lua，不依赖 soluna；真值见 src/battle/units.lua 的 planting 投影。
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

-- 这些用例依赖 gen/data 的完整投影与 Pool 场景（6 行、3/4 行是水）
do
	local board = Board.of("Pool")
	local ready = Rules.plants.Caltrop and Rules.plants.PotatoMine and Rules.plants.CoffeeBean
		and board.waterRows and #board.waterRows == 2 and board.rows == 6
	check("gen.data 与 Pool 场景可用", ready == true, "先运行 make data")
	if not ready then
		print("\nFAILED: 1")
		os.exit(1)
	end
end

local function level_for(deck, pre)
	return {
		id = "planting-test",
		board = Board.of("Pool"),
		sun = 100000,
		deck = deck,
		pre = pre,
		waves = {},
		mode = "level",
	}
end

local function world_for(deck, pre)
	return World.new(level_for(deck, pre))
end

-- 地形：水路植物只能下水，睡莲/花盆是承托层，空中层不看地形
do
	local w = world_for({ "Tanglekelp", "LilyPad" })
	check("水路植物不能种陆地", w:can_plant(1, 1, "Tanglekelp") == false)
	check("水路植物可以下水", w:can_plant(1, 3, "Tanglekelp") == true)
	check("睡莲不能种陆地", w:can_plant(2, 1, "LilyPad") == false)
	check("睡莲可以下水", w:can_plant(2, 3, "LilyPad") == true)
	check("睡莲落格", w:plant(2, 3, "LilyPad") == true)
	-- 本作的数据里水草/海菇可以垫在睡莲上（原版会拦，这里跟随数据与旧用例）
	check("水路植物可以种在睡莲上", w:can_plant(2, 3, "Tanglekelp") == true)
end

do
	local w = world_for({ "LilyPad", "SunFlower" })
	check("水中裸格不能种陆生植物", w:can_plant(3, 3, "SunFlower") == false)
	check("睡莲落格", w:plant(3, 3, "LilyPad") == true)
	check("睡莲上能种陆生植物", w:can_plant(3, 3, "SunFlower") == true)
	check("载荷落格", w:plant(3, 3, "SunFlower") == true)
	local top = w:plant_at(3, 3)
	check("格子暴露载荷、链下是睡莲", top and top.kind == "SunFlower" and top.on and top.on.layer == "Lily")
	check("同格已有载荷时不能再种水路植物", w:can_plant(3, 3, "Tanglekelp") == false)
	check("同格不能再补睡莲", w:can_plant(3, 3, "LilyPad") == false)
end

-- 坚实地面（地刺类）：不占水、不垫承托层
do
	local w = world_for({ "Caltrop", "SpikeRock", "LilyPad", "Pot" })
	check("地刺能种陆地", w:can_plant(1, 1, "Caltrop") == true)
	check("地刺王能种陆地", w:can_plant(2, 1, "SpikeRock") == true)
	check("地刺不能下水", w:can_plant(1, 3, "Caltrop") == false)

	check("睡莲落格", w:plant(2, 3, "LilyPad") == true)
	check("地刺不能垫睡莲", w:can_plant(2, 3, "Caltrop") == false)

	check("花盆落格", w:plant(3, 1, "Pot") == true)
	check("地刺不能垫花盆", w:can_plant(3, 1, "Caltrop") == false)
end

-- 厚实土壤（土豆雷类）：要裸土，不能垫睡莲
do
	local w = world_for({ "PotatoMine", "LilyPad" })
	check("土豆雷能种陆地", w:can_plant(1, 1, "PotatoMine") == true)
	check("土豆雷不能下水", w:can_plant(1, 3, "PotatoMine") == false)

	check("睡莲落格", w:plant(2, 3, "LilyPad") == true)
	check("土豆雷不能垫睡莲", w:can_plant(2, 3, "PotatoMine") == false)
end

-- 叠层：南瓜可以压在已有植物上，同层不能叠；普通植物不能种进南瓜
do
	local w = world_for({ "SunFlower", "Pumpkin" })
	check("向日葵落格", w:plant(1, 1, "SunFlower") == true)

	local def = Rules.plants.Pumpkin
	check("南瓜是可叠种层", def.stack == true and def.layer == "Pumpkin")
	check("南瓜能压在植物上", w:can_plant(1, 1, "Pumpkin") == true)
	check("南瓜落格", w:plant(1, 1, "Pumpkin") == true)

	local top = w:plant_at(1, 1)
	check("南瓜是顶层、链下是向日葵", top and top.kind == "Pumpkin" and top.on and top.on.kind == "SunFlower")
	check("南瓜不能套南瓜", w:can_plant(1, 1, "Pumpkin") == false)
	check("普通植物不能种进南瓜", w:can_plant(1, 1, "SunFlower") == false)

	check("拆掉南瓜", w:remove_plant(top) == nil)
	check("拆南瓜后保留原植物", w:plant_at(1, 1) and w:plant_at(1, 1).kind == "SunFlower")
end

-- 空中层（浮空植物）：可以悬在水面，也可以叠在已有植物上
-- 同一种卡有冷却，水面与叠层用两个世界，避免被“冷却中”掩护。
-- 不用咖啡豆：它现在只对睡眠蘑菇生效（原版行为），回归在 mechanics_sleep。
do
	local def = Rules.plants.PineFurnace
	check("小松炉是空中层", def.air == true and def.layer == "Fly")

	local water_world = world_for({ "PineFurnace" })
	check("空中层可悬在水面", water_world:can_plant(1, 3, "PineFurnace") == true)
	check("空中层落格", water_world:plant(1, 3, "PineFurnace") == true)

	local w = world_for({ "PineFurnace", "SunFlower" })
	check("向日葵落格", w:plant(2, 1, "SunFlower") == true)
	check("空中层可叠在植物上", w:can_plant(2, 1, "PineFurnace") == true)
	check("空中层叠落格", w:plant(2, 1, "PineFurnace") == true)
	check("空中层每格一株", w:can_plant(2, 1, "PineFurnace") == false)
	check("空中层下仍是原植物", w:plant_at(2, 1).on and w:plant_at(2, 1).on.kind == "SunFlower")
end

do
	local w = world_for({ "BloverUmbrella", "LilyPad", "SunFlower", "Pumpkin" })
	check("水面先放浮空保护伞", w:plant(2, 3, "BloverUmbrella") == true)
	local floating = w:plant_at(2, 3)
	local sun = w.sun
	check("浮空植物不替代睡莲，非法种植不消费阳光", not w:plant(2, 3, "SunFlower") and w.sun == sun)
	check("可在浮空伞下补睡莲与地面植物", w:plant(2, 3, "LilyPad") and w:plant(2, 3, "SunFlower"))
	local flower = floating.on
	local lily = flower and flower.on
	check("南瓜插在浮空伞和地面植物之间", w:plant(2, 3, "Pumpkin")
		and lily and lily.kind == "LilyPad" and floating == w:plant_at(2, 3)
		and floating.on.kind == "Pumpkin" and floating.on.on == flower
		and lily.occupant == flower and flower.occupant == floating.on)
	w.cooldowns.SunFlower = 0
	check("浮空下已有地面植物时同层仍拒绝补种", not w:can_plant(2, 3, "SunFlower"))
	if lily then w:remove_plant(lily, "zombie_damage") end
	check("承托层被毁后浮空植物保留且格子关系可复用",
		w:plant_at(2, 3) == floating and not floating.on and #w.plants == 1)
end

-- 预置叠层：数据可能把承托层写在载荷之后（如 1216 的睡莲）。
-- 逻辑链要把承托层垫到底，绘制顺序（self.plants）也要保持在载荷之前，
-- 否则后插入的睡莲会把作物盖住。
do
	local w = World.new({
		id = "preplant-order",
		board = Board.of("Pool"),
		sun = 0,
		deck = {},
		waves = {},
		mode = "level",
		pre = {
			{ id = "SunFlower", col = 1, row = 3 },
			{ id = "LilyPad", col = 1, row = 3 },
		},
	})
	local top = w:plant_at(1, 3)
	check("预置载荷仍是格顶", top and top.kind == "SunFlower", top and top.kind or "nil")
	check("预置睡莲垫在链底", top and top.on and top.on.kind == "LilyPad" and top.on.on == nil)
	local lily, sun
	for i, p in ipairs(w.plants) do
		if p.kind == "LilyPad" then
			lily = i
		elseif p.kind == "SunFlower" then
			sun = i
		end
	end
	check("预置承托层先于载荷进绘制序", lily ~= nil and sun ~= nil and lily < sun,
		("%s/%s"):format(tostring(lily), tostring(sun)))
end

-- 合理密植：小喷菇每格最多 3 株，只和同层密植株共存
do
	local w = world_for({ "SmallPuff", "SunFlower" })
	local function free()
		w.cooldowns.SmallPuff = 0
	end
	check("小喷菇是密植层", Rules.plants.SmallPuff.dense == true)
	check("密植第一株", w:plant(1, 1, "SmallPuff") == true)
	free()
	check("密植第二株", w:plant(1, 1, "SmallPuff") == true)
	free()
	check("密植第三株", w:plant(1, 1, "SmallPuff") == true)
	free()
	check("密植第四株被拒", w:can_plant(1, 1, "SmallPuff") == false)

	local top = w:plant_at(1, 1)
	check("密植链三株", top and top.on and top.on.on and top.on.on.on == nil)
	check("拆掉最上面一株", w:remove_plant(top) == nil)
	check("拆一株后剩两株", w:plant_at(1, 1).on and w:plant_at(1, 1).on.on == nil)
	free()
	check("空出位后能补种", w:can_plant(1, 1, "SmallPuff") == true)

	local w2 = world_for({ "SmallPuff", "SunFlower" })
	check("向日葵落格", w2:plant(2, 1, "SunFlower") == true)
	check("密植株不能压普通植物", w2:can_plant(2, 1, "SmallPuff") == false)

	local w3 = world_for({ "SmallPuff", "SunFlower" })
	check("密植落格", w3:plant(3, 1, "SmallPuff") == true)
	check("普通植物不能挤进密植格", w3:can_plant(3, 1, "SunFlower") == false)

	-- 南瓜可以罩密植株，但不能再往南瓜上串密植株
	local w5 = world_for({ "SmallPuff", "Pumpkin" })
	check("密植落格", w5:plant(4, 1, "SmallPuff") == true)
	check("南瓜可罩密植株", w5:can_plant(4, 1, "Pumpkin") == true)
	check("南瓜落格", w5:plant(4, 1, "Pumpkin") == true)
	w5.cooldowns.SmallPuff = 0
	check("南瓜上不能再补密植株", w5:can_plant(4, 1, "SmallPuff") == false)

	-- 关卡预置的密植株也要计入上限
	local w4 = world_for({ "SmallPuff" }, { { id = "SmallPuff", col = 1, row = 1 } })
	w4.cooldowns.SmallPuff = 0
	check("预置密植株在格", w4:plant_at(1, 1) and w4:plant_at(1, 1).kind == "SmallPuff")
	check("预置一株后还能补两株", w4:plant(1, 1, "SmallPuff") == true)
	w4.cooldowns.SmallPuff = 0
	check("补到三株", w4:plant(1, 1, "SmallPuff") == true)
	w4.cooldowns.SmallPuff = 0
	check("预置三株后到顶", w4:can_plant(1, 1, "SmallPuff") == false)
end

do
	local level = level_for({ "SmallPuff", "SunFlower" })
	level.board = Board.of("Night")
	level.adventure = true
	level.sun = 150
	level.card_slots = { { kind = "SmallPuff", cost = 0 }, { kind = "SunFlower", cost = 50 } }
	level.pre = {
		{ id = "Pot", col = 4, row = 1 },
		{ id = "SmallPuff", col = 4, row = 1 },
		{ id = "SunShroom", col = 4, row = 1 },
	}
	local w = World.new(level)
	local pot, existing = w.plants[1], w.plants[3]
	check("夜场的剩余密植位可以用小喷菇卡补种", w:plant(4, 1, "SmallPuff", 1))
	check("一张向日葵卡融合本格两株小喷菇", w:plant(4, 1, "SunFlower", 2))
	local top = w:plant_at(4, 1)
	local bottom = top and top.on and top.on.on
	check("融合保留已存在的阳光菇和花盆，费用与冷却只扣一次",
		w.sun == 100 and w:cooldown_left("SunFlower", 2) == 7.5 and #w.plants == 4
		and top.kind == "SunShroom" and top.on == existing and bottom and bottom.kind == "SunShroom"
		and bottom.on == pot and pot.occupant == bottom and bottom.occupant == existing and existing.occupant == top)
	local function step(frames)
		for _ = 1, frames do w:update_plants(1 / 60) end
	end
	step(269)
	check("阳光菇首次产出至少等待 4.5 秒", #w.suns == 0 and not top.sun_shroom_mature)
	step(181)
	check("7.5 秒内三株未长大的阳光菇各产 15 阳光", #w.suns == 3 and w.suns[1].value == 15
		and w.suns[2].value == 15 and w.suns[3].value == 15)
	step(6749)
	check("阳光菇到 120 秒才成熟", not top.sun_shroom_mature)
	step(1)
	check("阳光菇满 120 秒成熟", top.sun_shroom_mature)
	local before = #w.suns
	step(1576)
	local mature_output = #w.suns >= before + 3
	for i = before + 1, #w.suns do
		mature_output = mature_output and w.suns[i].value == 25
	end
	check("成熟后的下轮产出各为 25 阳光", mature_output)
	local chomper = w:place_preplant { id = "Chomper", col = 4, row = 2 }
	local zombie = w:spawn_zombie("NormalZombie", chomper.row)
	zombie.x = w.board:col_center(5)
	step(40)
	local young = w:place_preplant { id = "SunShroom", col = 3, row = 1 }
	local nearly_grown = w:place_preplant { id = "SunShroom", col = 3, row = 2 }
	nearly_grown.sun_shroom_growth_left = 0.25
	local mine = w:place_preplant { id = "PotatoMine", col = 4, row = 1 }
	w.fertilizer_stock = 4
	check("施肥后植物继续等待各自的属性倒计时", w:fertilize(3, 1) and w:fertilize(3, 2)
		and w:fertilize(4, 1) and w:fertilize(4, 2)
		and not young.sun_shroom_mature and not nearly_grown.sun_shroom_mature and not mine.armed
		and chomper.chew_cd == 0.5 and w.fertilizer_stock == 0)
	step(14)
	check("施肥后不到四分之一秒仍未长大", not nearly_grown.sun_shroom_mature)
	step(1)
	check("施肥保留更短的剩余倒计时", nearly_grown.sun_shroom_mature)
	step(14)
	check("半秒前阳光菇未长大、土豆雷未就绪且大嘴花仍在消化",
		not young.sun_shroom_mature and not mine.armed and chomper.chew_cd > 0)
	step(1)
	check("施肥半秒后阳光菇长大、土豆雷开始出土且大嘴花结束消化",
		young.sun_shroom_mature and not mine.armed and mine.mine_rise_left == 50 / 60 and chomper.chew_cd == 0)
	w.fertilizer_stock = 1
	check("满韧性的土豆雷出土期间再次施肥保留库存", not w:fertilize(4, 1) and w.fertilizer_stock == 1)
	step(50)
	check("施肥后的土豆雷出土 50 帧才就绪", mine.armed)
	check("已长大的满韧性阳光菇保留肥料", not w:fertilize(3, 1) and w.fertilizer_stock == 1)
end

-- 投影字段自洽：地面类/土壤类不会同时是水路，空中/叠种层各有着落
do
	local counts = { water = 0, ground = 0, soil = 0, air = 0, stack = 0, dense = 0 }
	local bad = {}
	for id, def in pairs(Rules.plants) do
		if def.water then
			counts.water = counts.water + 1
		end
		if def.ground then
			counts.ground = counts.ground + 1
		end
		if def.soil then
			counts.soil = counts.soil + 1
		end
		if def.air then
			counts.air = counts.air + 1
		end
		if def.stack then
			counts.stack = counts.stack + 1
		end
		if def.dense then
			counts.dense = counts.dense + 1
		end
		if (def.ground or def.soil) and def.water then
			bad[#bad + 1] = id
		end
	end
	check("水路植物有投影", counts.water > 0, tostring(counts.water))
	check("坚实地面植物有投影", counts.ground > 0, tostring(counts.ground))
	check("厚实土壤植物有投影", counts.soil > 0, tostring(counts.soil))
	check("空中层植物有投影", counts.air > 0, tostring(counts.air))
	check("可叠种植物有投影", counts.stack > 0, tostring(counts.stack))
	check("密植植物有投影", counts.dense > 0, tostring(counts.dense))
	check("地面/土壤类不会同时是水路", #bad == 0, table.concat(bad, ","))
	check("南瓜是叠种层的唯一来源", Rules.plants.Pumpkin.layer == "Pumpkin")
end

do
	local level = level_for({ "LilyPad", "SunFlower", "WallNut", "FumeShroom" })
	level.adventure, level.mushrooms_awake = true, true
	local w = World.new(level)
	assert(w:plant(2, 3, "LilyPad"))
	local lily = w:plant_at(2, 3)
	assert(w:plant(2, 3, "SunFlower"))
	local sun = w.sun
	for _ = 1, 5400 do
		w:update_plants(1 / 60)
	end
	check("阳光睡莲累积到 90 秒时上方仍是向日葵",
		lily.lily_crop == "SunFlower" and w:plant_at(2, 3).kind == "SunFlower")
	w:update_plants(1 / 60)
	local twin = w:plant_at(2, 3)
	check("超过 90 秒免费生成向日葵并融合为双子向日葵",
		twin.kind == "TwinFlower" and twin.on == lily and lily.occupant == twin and w.sun == sun)
	w:remove_plant(twin, "shovel")
	check("铲去载荷后睡莲保留染色", w:plant_at(2, 3) == lily and lily.lily_crop == "SunFlower")
	assert(w:plant(2, 3, "WallNut"))
	w:update_plants(1 / 60)
	check("支持的材料可以重新染色", lily.lily_crop == "WallNut")

	local fume_lily = w:place_preplant { id = "LilyPad", col = 4, row = 3 }
	local fume = w:place_preplant { id = "FumeShroom", col = 4, row = 3 }
	w:update_plants(1 / 60)
	fume_lily.lily_growth = 90
	w:update_plants(1 / 60)
	check("相同大喷菇无法融合时保留原株并清零睡莲计时",
		w:plant_at(4, 3) == fume and fume_lily.lily_growth == 0)
	w:remove_plant(fume, "shovel")
	local shell = w:place_preplant { id = "Pumpkin", col = 4, row = 3 }
	fume_lily.lily_growth = 90
	w:update_plants(1 / 60)
	check("空着的南瓜内免费产出大喷菇，保留睡莲和南瓜",
		w:plant_at(4, 3) == shell and shell.on.kind == "FumeShroom"
		and shell.on.on == fume_lily and fume_lily.occupant == shell.on and w.sun == sun - 50)
end

do
	local level = level_for({ "LilyPad", "DoomShroom", "PeaShooter", "CattailPlant" })
	level.adventure, level.mushrooms_awake, level.cattail_unlocked = true, true, true
	level.fertilizer_interval = 70
	local w = World.new(level)
	assert(w:plant(2, 3, "LilyPad"))
	assert(w:plant(2, 3, "DoomShroom"))
	w:trigger_instant(w:plant_at(2, 3), Rules.plants.DoomShroom)
	local pad = w:plant_at(2, 3)
	check("水中毁灭菇爆点留下毁灭睡莲",
		pad and pad.kind == "LilyPad" and pad.lily_crop == "DoomShroom" and not w:feature_at(2, 3))
	if pad and pad.lily_crop == "DoomShroom" then
		check("毁灭睡莲不能被铲除或移动",
			not w:shovel_target(2, 3) and not w:can_move_plant(2, 3, 3, 3))
		w:remove_plant(pad, "zombie_damage")
		check("毁灭睡莲免疫伤害移除", w:plant_at(2, 3) == pad)
		assert(w:plant(2, 3, "PeaShooter"))
		w:update_plants(1 / 60)
		check("毁灭睡莲杀死种在上方的普通植物", w:plant_at(2, 3) == pad)
		local swimmer = w:spawn_zombie("NormalZombie", 3)
		swimmer.x = pad.x + 5
		w:update_zombies(1 / 60)
		w:step_zombie_physics(0.02)
		check("毁灭睡莲无法挡住水路僵尸", swimmer.state == "walk" and swimmer.x < pad.x + 5)
		local giant = w:spawn_zombie("Gargantuar", 2)
		giant.row, giant.x, giant.y = 3, pad.x + 5, pad.y
		w:update_zombies(1 / 60)
		check("毁灭睡莲也不会触发巨人砸击", giant.state == "walk" and not giant.smash_elapsed)
		local calls, range = 0
		w.rng = function(n)
			calls, range = calls + 1, n
			return 1
		end
		pad.doom_pad_wait = 1
		for _ = 1, 59 do
			w:update_plants(1 / 60)
		end
		check("毁灭睡莲只在其抽取时刻掷骰", calls == 0)
		w:update_plants(1 / 60)
		local spawned = w:plant_at(2, 3)
		check("单株毁灭睡莲按 0.5% 阈值尝试免费生产",
			calls == 1 and range == 200 and spawned.kind == "DoomShroom" and spawned.on == pad)
		w:trigger_instant(spawned, Rules.plants.DoomShroom)
		check("再次爆炸沿用原有毁灭睡莲", w:plant_at(2, 3) == pad and pad.doom_pad_wait < 1.01)
		local second = w:place_preplant { id = "LilyPad", col = 4, row = 4 }
		w:dye_lily(second, "DoomShroom")
		for _ = 1, 60 do
			w:update_plants(1 / 60)
		end
		check("两株毁灭睡莲分摊抽取阈值，仍在等待的新株不抽取",
			calls == 2 and range == 400 and w:plant_at(4, 4) == second)
		w:trigger_instant(w:plant_at(2, 3), Rules.plants.DoomShroom)
		w.fertilizer_stock = 1
		check("肥料把毁灭睡莲转成猫尾草", w:fertilize(2, 3)
			and pad._removed and w:plant_at(2, 3).kind == "CattailPlant")
		check("猫尾草卡也可替换毁灭睡莲", w:plant(4, 4, "CattailPlant")
			and second._removed and not w:plant_at(4, 4).on)
	end
end

if failures > 0 then
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
print("\nALL OK")
