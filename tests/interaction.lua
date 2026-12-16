-- 战斗交互与格子：铲子、手套移动、墓碑/弹坑/冰道、升级与两格植物。
package.path = "./?.lua;" .. package.path

local H = require "tests.lib.harness"
local Rules = require "src.battle.rules"
local Host = require "src.battle.host"
local Build = require "src.modes.build"
local Catalog = require "src.data.catalog"
local World = require "src.battle.world"

H.section("手套入口缺省")
do
	-- 客户端关卡未填或填 0 时，Build 都补 10s。
	local none_id, zero_id
	for _, st in ipairs(Catalog.stages("level") or {}) do
		local d = Catalog.stage_detail(st.id) or {}
		if d.gloveCD == nil and not none_id then
			none_id = st.id
		elseif d.gloveCD == 0 and not zero_id then
			zero_id = st.id
		end
		if none_id and zero_id then
			break
		end
	end
	if none_id then
		H.eq("未填 gloveCD 默认 10s", Build.plan(none_id).glove_cd, 10)
	end
	if zero_id then
		H.eq("填 0 也按缺省 10s", Build.plan(zero_id).glove_cd, 10)
	end
end

H.section("铲子")
do
	local w = H.world({ scene = "Day", deck = { "SunFlower" } })
	H.plant(w, "SunFlower", 2, 1)
	H.check("Host 铲除成功", Host.apply_cmd(w, { k = "shovel", col = 2, row = 1 }) == true)
	H.check("铲后格子为空", w:plant_at(2, 1) == nil)
	H.eq("植物列表同步移除", #w.plants, 0)
	H.check("空铲返回 false", Host.apply_cmd(w, { k = "shovel", col = 2, row = 1 }) == false)
end

H.section("手套移动")
do
	local w = H.world({ scene = "Day", deck = { "PeaShooter" }, glove_cd = 5 })
	local plant = H.plant(w, "PeaShooter", 2, 1)
	plant.hp = 123
	H.check("目标格可移动", w:can_move_plant(2, 1, 4, 2) == true)
	H.check("移动成功", w:move_plant(2, 1, 4, 2) == true)
	local moved = w:plant_at(4, 2)
	H.check("源格清空", w:plant_at(2, 1) == nil)
	H.check("目标格是同一株", moved == plant)
	H.eq("保留血量", moved.hp, 123)
	H.eq("更新列", moved.col, 4)
	H.eq("更新行", moved.row, 2)
	H.near("更新 x", moved.x, w.board:col_center(4), 1e-6)
	H.near("更新 y", moved.y, w.board:row_bottom(2), 1e-6)
	H.eq("进入手套冷却", w.glove_timer, 5)
	H.check("冷却中不能再移", w:can_move_plant(4, 2, 5, 1) == false)
	H.tick(w, 5.1)
	H.check("冷却结束可再移", w:can_move_plant(4, 2, 5, 1) == true)
end

H.section("浮空层种植和手套冷却")
do
	local w = H.world({ scene = "Day", deck = { "SunFlower" }, glove_cd = 9 })
	local flower = H.plant(w, "SunFlower", 2, 1)
	local floating = w:place_preplant { id = "BloverUmbrella", col = 4, row = 1 }
	local sun, cd = w.sun, w:cooldown_left("SunFlower")
	flower.hp = 123
	H.check("手套能将普通植物移到浮空伞下，保留韧性和卡牌状态",
		w:move_plant(2, 1, 4, 1) and w:plant_at(2, 1) == nil and w:plant_at(4, 1) == floating
		and floating.on == flower and flower.occupant == floating and flower.hp == 123
		and w.sun == sun and w:cooldown_left("SunFlower") == cd and w.glove_timer == 9)
end

for _, case in ipairs({
	{ "BloverUmbrella", "Day", 1 },
	{ "Pot", "Roof", 1 },
	{ "LilyPad", "Pool", 3 },
	{ "SmallPuff", "Night", 1 },
}) do
	local w = H.world({ scene = case[2], deck = { case[1] }, glove_cd = 9 })
	local source = H.plant(w, case[1], 2, case[3])
	H.check("手套可移动 " .. case[1], w:move_plant(2, case[3], 4, case[3])
		and w:plant_at(4, case[3]) == source)
	H.eq(case[1] .. " 移动后的实际手套冷却", w.glove_timer, case[1] == "SmallPuff" and 9 or 3)
	if case[1] == "BloverUmbrella" then
		for _ = 1, 179 do H.tick_once(w) end
		H.check("第 179 帧仍不能再次移动", not w:can_move_plant(4, case[3], 2, case[3]))
		H.tick_once(w)
		H.check("第 180 帧手套恢复可用", w:can_move_plant(4, case[3], 2, case[3]))
	end
end

do
	local level = H.level({ scene = "Roof", deck = { "Pot", "SunFlower", "WallNut" } })
	level.roof_rules, level.adventure = true, true
	local w = require("src.battle.world").new(level)
	local floating = w:place_preplant { id = "BloverUmbrella", col = 4, row = 1 }
	H.check("屋顶浮空伞下仍须垫花盆", not w:can_plant(4, 1, "SunFlower"))
	H.check("屋顶浮空伞下可以补花盆并种向日葵",
		w:plant(4, 1, "Pot") and w:plant(4, 1, "SunFlower"))
	H.check("浮空层下的向日葵可融合，保留花盆及原浮空伞",
		w:can_fuse(4, 1, "WallNut") and w:plant(4, 1, "WallNut")
		and w:plant_at(4, 1) == floating and floating.on.kind == "SunNut" and floating.on.on.kind == "Pot")
end

H.section("冒险开场卡牌冷却")
do
	local Adventure = require "src.modes.adventure"
	local World = require "src.battle.world"
	local durations = { EndoFlame = 50, TallNut = 50, GloomShroom = 30, SpikeRock = 50,
		CattailPlant = 50, CobCannon = 50, CherryBomb = 0 }
	local picks = {}
	for index, card in ipairs(Adventure.cards(43, 44)) do
		if durations[card.kind] and (not card.secondary or card.kind == "EndoFlame") then
			picks[#picks + 1] = index
		end
	end
	local level = assert(Adventure.plan(44, 43, picks))
	local w = World.new(level)
	w.wave_clock.countdown = 3600
	local flame_slot, secondary_slot, nut_slot, gloom_slot
	for slot, card in ipairs(level.card_slots) do
		H.eq("进场冷却 " .. card.kind .. (card.secondary and "副卡" or "主卡"),
			w:cooldown_left(card.kind, slot), durations[card.kind])
		if card.kind == "EndoFlame" then
			if card.secondary then secondary_slot = slot else flame_slot = slot end
		elseif card.kind == "TallNut" then nut_slot = slot
		elseif card.kind == "GloomShroom" then gloom_slot = slot end
	end
	for _ = 1, 30 * 60 - 1 do H.tick_once(w) end
	H.check("忧郁菇倒数最后一帧仍处于冷却", w:cooldown_left("GloomShroom", gloom_slot) > 0)
	H.tick_once(w)
	H.check("第 30 秒忧郁菇可用，两张火红莲继续冷却",
		w:cooldown_left("GloomShroom", gloom_slot) == 0 and w:cooldown_left("EndoFlame", flame_slot) > 19)
	for _ = 1, 20 * 60 - 1 do H.tick_once(w) end
	H.check("第 50 秒前一帧两张火红莲仍不可用", w:cooldown_left("EndoFlame", flame_slot) > 0
		and w:cooldown_left("EndoFlame", secondary_slot) > 0)
	H.tick_once(w)
	local pot = assert(w:plant_at(4, 3))
	H.check("第 50 秒可用主卡，使用后副卡独立保留就绪状态",
		w:plant(pot.col, pot.row, "EndoFlame", flame_slot) and w:cooldown_left("EndoFlame", flame_slot) == 50
		and w:cooldown_left("EndoFlame", secondary_slot) == 0)
	w:place_preplant { id = "WallNut", col = 5, row = 3 }
	H.check("高坚果可以叠种于坚果，使用后按 50 秒冷却",
		w:plant(5, 3, "TallNut", nut_slot) and w:cooldown_left("TallNut", nut_slot) == 50)
	local restarted = World.new(level)
	H.eq("重开后恢复火红莲的开场冷却", restarted:cooldown_left("EndoFlame", flame_slot), 50)
end

H.section("冒险海蘑菇和三叶草的种植冷却")
do
	local Adventure = require "src.modes.adventure"
	local World = require "src.battle.world"
	for _, sample in ipairs({
		{ stage = 28, kind = "SeaShroom", row = 3, recharge = 7.5 },
		{ stage = 32, kind = "Blover", row = 1, recharge = 15 },
	}) do
		local picks = {}
		for index, card in ipairs(Adventure.cards(sample.stage - 1, sample.stage)) do
			if card.kind == sample.kind then picks[#picks + 1] = index end
		end
		local w = World.new(assert(Adventure.plan(sample.stage, sample.stage - 1, picks)))
		w.wave_clock.countdown = 3600
		w.sun = 500
		H.check(sample.kind .. " 主副卡均充满入场",
			w:cooldown_left(sample.kind, 1) == 0 and w:cooldown_left(sample.kind, 2) == 0)
		H.check(sample.kind .. " 主卡种植后按 4.1 数值冷却，副卡仍可用",
			w:plant(1, sample.row, sample.kind, 1) and w:cooldown_left(sample.kind, 1) == sample.recharge
			and w:cooldown_left(sample.kind, 2) == 0)
		H.check(sample.kind .. " 副卡种植后采用相同基础冷却",
			w:plant(2, sample.row, sample.kind, 2) and w:cooldown_left(sample.kind, 2) == sample.recharge)
		for _ = 1, sample.recharge * 60 - 1 do H.tick_once(w) end
		H.check(sample.kind .. " 最后一帧前仍不能再次种植",
			w:cooldown_left(sample.kind, 1) > 0 and w:cooldown_left(sample.kind, 2) > 0)
		H.tick_once(w)
		H.check(sample.kind .. " 冷却结束可再次种植", w:plant(3, sample.row, sample.kind, 1)
			and w:cooldown_left(sample.kind, 2) == 0)
	end
end

H.section("冒险手套融合")
do
	local Adventure = require "src.modes.adventure"
	local World = require "src.battle.world"
	local level = assert(Adventure.plan(4, 3, { 1, 3, 7 }))
	local w = World.new(level)
	local flower = H.plant(w, "SunFlower", 2, 1)
	local base = H.plant(w, "WallNut", 4, 1)
	base.hp = 50
	local sun, source_cd, target_cd = w.sun, w:cooldown_left("SunFlower", 2), w:cooldown_left("WallNut", 3)
	local cmd = { k = "move", from = { col = 2, row = 1 }, to = { col = 4, row = 1 } }
	H.check("手套允许落到符合叠种配方的目标格", w:can_move_plant(2, 1, 4, 1))
	H.check("手套可用既有移动命令完成融合", Host.apply_cmd(w, cmd))
	local fused = w:plant_at(4, 1)
	H.check("手套融合消耗两株材料并在目标格生成满韧性的阳光坚果",
		flower._removed and base._removed and not w:plant_at(2, 1) and fused.kind == "SunNut" and fused.hp == 4000)
	H.check("手套融合只扣手套冷却，保留阳光及两张卡的冷却",
		w.glove_timer == 10 and w.sun == sun and w:cooldown_left("SunFlower", 2) == source_cd
		and w:cooldown_left("WallNut", 3) == target_cd)
end

do
	local Adventure = require "src.modes.adventure"
	local World = require "src.battle.world"
	local w = World.new(assert(Adventure.plan(44, 43, { 3, 7 })))
	local from_pot, to_pot = w:plant_at(2, 1), w:plant_at(4, 1)
	H.plant(w, "SunFlower", 2, 1)
	H.plant(w, "WallNut", 4, 1)
	H.check("屋顶手套融合保留源格花盆和目标格承托层", w:move_plant(2, 1, 4, 1)
		and w:plant_at(2, 1) == from_pot and not from_pot.occupant
		and w:plant_at(4, 1).kind == "SunNut" and w:plant_at(4, 1).on == to_pot
		and to_pot.occupant == w:plant_at(4, 1))
end

do
	-- 关卡未填 gloveCD：移动功能仍可用，且不产生冷却（build 层缺省时才补 10s）。
	local w = H.world({ scene = "Day", deck = { "PeaShooter" } })
	H.plant(w, "PeaShooter", 2, 1)
	H.check("无 gloveCD 也能移动", w:move_plant(2, 1, 3, 1) == true)
	H.eq("无冷却不写 timer", w.glove_timer or 0, 0)
	H.check("移动后位置更新", w:plant_at(3, 1) ~= nil and w:plant_at(2, 1) == nil)
end

do
	local w = H.world({ scene = "Day", deck = { "PeaShooter", "WallNut" } })
	H.plant(w, "PeaShooter", 2, 1)
	H.plant(w, "WallNut", 3, 1)
	H.check("目标格有植物时拒绝", w:can_move_plant(2, 1, 3, 1) == false)
	H.check("移出草坪拒绝", w:can_move_plant(2, 1, 99, 1) == false)
	H.check("空格不能移动", w:can_move_plant(5, 5, 6, 5) == false)
end

do
	local w = H.world({ scene = "Day", deck = { "PineFurnace", "SunFlower" } })
	H.plant(w, "SunFlower", 2, 1)
	H.plant(w, "PineFurnace", 3, 1)
	H.check("空中层可移到植物上", w:move_plant(3, 1, 2, 1) == true)
	local top = w:plant_at(2, 1)
	H.eq("目标格顶是空中层", top.kind, "PineFurnace")
	H.eq("下层仍是原植物", top.on and top.on.kind, "SunFlower")
	H.check("源格清空", w:plant_at(3, 1) == nil)
end

do
	local level = H.level({ scene = "Day", deck = { "PeaShooter" } })
	local cmds = {
		{ tick = 0, cmd = { k = "plant", col = 2, row = 1, p = "PeaShooter" } },
		{ tick = 2, cmd = { k = "move", from = { col = 2, row = 1 }, to = { col = 5, row = 3 } } },
	}
	local a = H.replay(level, cmds, 30)
	local b = H.replay(level, cmds, 30)
	H.eq("移动回放哈希一致", a:hash(), b:hash())
	H.eq("回放后植物在目标格", a:plant_at(5, 3) and a:plant_at(5, 3).kind, "PeaShooter")
	H.check("回放后源格为空", a:plant_at(2, 1) == nil)
end

H.section("墓碑")
do
	local w = H.world({
		scene = "Night",
		deck = { "Gravebuster", "SunFlower" },
		features = { { kind = "grave", col = 5, row = 2 } },
	})
	H.check("墓碑格不能种普通植物", w:can_plant(5, 2, "SunFlower") == false)
	H.tick(w, 45)
	H.check("墓碑等待 45 秒仍阻挡种植", w:feature_at(5, 2) ~= nil
		and w:can_plant(5, 2, "SunFlower") == false)
	H.check("墓碑格可以种吞噬者", w:can_plant(5, 2, "Gravebuster") == true)
	H.check("吞噬者落格", w:plant(5, 2, "Gravebuster") == true)
	H.check("吞噬者不占普通格", w:plant_at(5, 2) ~= nil)
	H.tick(w, 4.9)
	H.check("吞噬未满 5 秒时仍有墓碑", w:feature_at(5, 2) ~= nil)
	H.tick(w, 0.2)
	H.check("5 秒后墓碑清除", w:feature_at(5, 2) == nil)
	H.check("吞噬者自身消失", w:plant_at(5, 2) == nil)
end

do
	local w = H.world({ scene = "Night", deck = { "Gravebuster" } })
	H.check("非墓碑格不能种吞噬者", w:can_plant(3, 1, "Gravebuster") == false)
end

do
	local a = Build.plan(1171)
	local b = Build.plan(1171)
	local n = a.features and #a.features or 0
	H.check("墓碑关生成 2~4 个墓碑", n >= 2 and n <= 4, tostring(n))
	local same = n == (b.features and #b.features or -1)
	if same then
		for i = 1, n do
			if a.features[i].col ~= b.features[i].col or a.features[i].row ~= b.features[i].row then
				same = false
			end
		end
	end
	H.check("同 seed 墓碑位置一致", same)
	local blocked = {}
	for _, item in ipairs(a.pre or {}) do
		blocked[item.col * 100 + item.row] = true
	end
	local bad = 0
	for _, f in ipairs(a.features or {}) do
		if blocked[f.col * 100 + f.row] or a.board:is_water(f.row, f.col) then
			bad = bad + 1
		end
	end
	H.eq("墓碑避开预置与水面", bad, 0)
end

H.section("弹坑与冰道")
do
	local w = H.world({ scene = "Day", deck = { "SunFlower" } })
	w:set_feature(3, 1, "crater", 1)
	H.check("弹坑格不能种植", w:can_plant(3, 1, "SunFlower") == false)
	H.tick(w, 1.1)
	H.check("弹坑到期清除", w:feature_at(3, 1) == nil)
	H.check("清除后可以种植", w:can_plant(3, 1, "SunFlower") == true)
end

do
	local w = H.world({ scene = "Night", deck = { "DoomShroom" } })
	H.plant(w, "DoomShroom", 4, 2)
	H.tick(w, 1.3)
	H.check("毁灭菇留下弹坑", w:feature_at(4, 2) and w:feature_at(4, 2).kind == "crater")
	H.check("毁灭菇本体消失", w:plant_at(4, 2) == nil)
end

do
	local w = H.world({ scene = "Day", deck = { "SunFlower" } })
	w:set_feature(5, 1, "ice", 5)
	H.check("冰道格不能种植", w:can_plant(5, 1, "SunFlower") == false)
	H.tick(w, 5.1)
	H.check("冰道到期清除", w:feature_at(5, 1) == nil)
end

do
	local w = H.world({ scene = "Day" })
	local z = H.spawn(w, "DriverZombie", 2)
	z.x = w.board:col_center(8)
	w:update_zombies(1 / 60)
	H.near("普通雪橇车从车尾挂点开始铺冰", w.ice_roads[2] and w.ice_roads[2].edge or -1,
		w.board:col_center(8) + 1.14475 * w.board.cw / 1.35)
	H.tick(w, 0.6)
	H.check("车尾越过格心后才封锁该格种植", not w:feature_at(8, 2)
		and w:feature_at(9, 2) and w:feature_at(10, 2))
	z.x = w.board:col_center(6)
	H.tick(w, 0.1)
	H.check("雪橇车延长冰道时同步刷新同行的消退时间", w:feature_at(7, 2)
		and w:feature_at(7, 2).timer == 30 and w:feature_at(10, 2).timer == 30)
	w:update_features(29.99)
	H.check("整行冰道在最后续时后接近三十秒仍然存在", w:feature_at(7, 2) and w:feature_at(10, 2))
	w:update_features(0.01)
	H.check("同行冰道到三十秒同步消退", not w:feature_at(7, 2) and not w:feature_at(10, 2)
		and not w:has_ice_road(2))
end

do
	local w = H.world({ scene = "Day", deck = { "SunFlower" } })
	w:set_feature(6, 2, "crater", 1)
	w:extend_ice_road(2, w.board:col_center(6) - 20)
	w:update_features(1)
	local feature = w:feature_at(6, 2)
	H.check("同格弹坑先消失时，冰道仍阻止在格心种植", feature and feature.kind == "ice"
		and feature.timer == 29 and not w:can_plant(6, 2, "SunFlower"))
end

do
	local w = H.world({ scene = "Roof" })
	w:extend_ice_road(2, w.board:col_center(3))
	H.check("屋顶冰道左缘止于斜坡顶部", not w:feature_at(5, 2) and w:feature_at(6, 2))
end

do
	local w = H.world({ scene = "Day", deck = { "Bamboo", "Jalapeno", "CornCaltrop" }, hp_mult = 3 })
	local bamboo = H.plant(w, "Bamboo", 4, 1)
	local pepper = H.plant(w, "Jalapeno", 4, 2)
	local butterweed = H.plant(w, "CornCaltrop", 4, 3)
	local first = H.spawn(w, "DriverZombie", 1)
	local second = H.spawn(w, "DriverZombie", 2)
	local third = H.spawn(w, "DriverZombie", 3)
	first.x, second.x = bamboo.x + 5, pepper.x + 5
	third.x = butterweed.x + 5
	local before = first.x
	w:tick(1 / 60)
	H.check("抗碾压植物扣除五百韧性并将车推回", w:plant_at(4, 1) == bamboo
		and bamboo.hp == bamboo.max_hp - 500 and first.x > before)
	H.check("碾压火爆辣椒时跳过引信并在同一帧炸车", pepper._removed and second.state == "die"
		and not w:feature_at(8, 2))
	H.check("黄油地刺与雪橇车接触时保留双方", third.state == "walk" and w:plant_at(4, 3) == butterweed)
end

do
	local w = H.world({ scene = "Day", deck = { "WallNut", "Caltrop", "DoomNut" } })
	local wall = H.plant(w, "WallNut", 6, 2)
	local spikes = H.plant(w, "Caltrop", 4, 2)
	local car = H.spawn(w, "DriverZombie", 2)
	car.x = wall.x + 5
	w:tick(1 / 60)
	H.check("雪橇车碾掉坚果后继续走", not w:plant_at(6, 2) and car.state == "walk"
		and not car.vaulted and car.x > wall.x)
	car.x = spikes.x + w.board.cw * 0.8
	w:tick(1 / 60)
	H.check("雪橇车车身进入地刺碰撞区时启动攻击", spikes.anim == "attack" and car.state == "walk")
	H.tick(w, 19 / 60)
	H.check("扎胎事件前车辆和地刺仍在场", car.state == "walk" and w:plant_at(4, 2) == spikes)
	w:tick(1 / 60)
	H.check("地刺扎破雪橇车轮胎后消耗", car.state == "die" and not w:plant_at(4, 2))

	local explosive = H.plant(w, "DoomNut", 6, 4)
	local next_car = H.spawn(w, "DriverZombie", 4)
	next_car.x = explosive.x + 5
	w:tick(1 / 60)
	H.check("碾压触发亡语并炸毁雪橇车", next_car.state == "die" and not w:plant_at(6, 4))
end

do
	local w = H.world({ scene = "Day", deck = { "Jalapeno" }, hp_mult = 3 })
	w:set_feature(2, 1, "ice", 30)
	w:set_feature(4, 1, "ice", 30)
	w:set_feature(3, 2, "ice", 30)
	local car = H.spawn(w, "DriverZombie", 1)
	car.x = w.board:col_center(8)
	local bucket = H.spawn(w, "BucketZombie", 1)
	local frozen = H.spawn(w, "NormalZombie", 1)
	frozen.hp, frozen.max_hp = 5000, 5000
	frozen.cold, frozen.slow_timer, frozen.freeze_timer, frozen.freeze_value = true, 10, 4, 99
	H.plant(w, "Jalapeno", 3, 1)
	H.tick(w, 1.3)
	H.check("辣椒清掉整行冰道", w:feature_at(2, 1) == nil and w:feature_at(4, 1) == nil)
	H.check("辣椒不清其他行", w:feature_at(3, 2) ~= nil)
	H.check("辣椒不留下弹坑", w:feature_at(3, 1) == nil)
	H.check("高韧性雪橇车也会被火爆辣椒直接炸毁", car.max_hp > 1800 and car.state == "die")
	H.check("火线按本体判定灰烬斩杀", bucket.max_hp > 1800 and bucket.state == "die")
	H.check("火线解除幸存目标的寒冷和冻结", frozen.hp == 3200 and not frozen.cold
		and frozen.freeze_timer == 0 and frozen.freeze_value == 0)
end

do
	local w = H.world({ scene = "Day", speed_mult = 2, features = {
		{ kind = "ice", col = 8, row = 2 },
	} })
	local z = H.spawn(w, "DriverZombie", 2)
	z.x = w.board:col_center(8) + 5 * w.board.cw
	local x = z.x
	H.tick(w, 1)
	H.near("雪橇车以每秒 0.8 Unity 单位起步并逐帧减速，忽略关卡速度倍率",
		(x - z.x) / w.board.cw, (0.8 - 0.05 * 61 / 120) / 1.35)
	H.tick(w, 11)
	x = z.x
	H.tick(w, 1)
	H.near("雪橇车约十二秒到达每秒 0.2 Unity 单位的速度下限",
		(x - z.x) / w.board.cw, 0.2 / 1.35)
end

H.section("雪橇冰车")
do
	local w = H.world({ scene = "Pool" })
	local board = w.board
	local edge = board:col_center(8) - 0.3 * board.cw
	w:extend_ice_road(2, edge)
	local car = H.spawn(w, "SuperDriver", 2)
	car.x = edge + 0.55 * board.cw / 1.35
	local x = car.x
	w:update_zombies(1 / 60)
	H.near("冰车车身仍在冰格内，前轮越过连续左缘后已经减速", x - car.x, board.cw * 0.2 / 1.35 / 60)
	car.x = edge + 0.57 * board.cw / 1.35
	x = car.x
	w:update_zombies(1 / 60)
	H.near("同一格内前轮仍在冰上时按冰面速度行驶", x - car.x, board.cw * 0.8 / 1.35 / 60)
	local before = w:hash()
	w:extend_ice_road(2, edge - 1)
	H.check("冰道边缘移动但格心覆盖不变时同步哈希仍变化", w:hash() ~= before)
end

do
	local w = H.world({ scene = "Pool" })
	w.level.adventure = true
	w:extend_ice_road(2, w.board.right + 20)
	H.check("场外已铺冰时仍无受影响的可种植格", not w:feature_at(w.board.cols, 2))
	local wave = { list = { "SuperDriver" }, rows = { 2 } }
	w:spawn_wave(wave)
	H.eq("场外冰道也允许当前行派出雪橇冰车", w.zombies[1].kind, "SuperDriver")
	w:jalapeno_fire(2, w.board:col_center(3), "Jalapeno", 1800)
	w:spawn_wave(wave)
	H.eq("辣椒清除场外冰道后恢复派普通雪橇车", w.zombies[2].kind, "DriverZombie")
end

do
	local w = H.world({ scene = "Pool", speed_mult = 2, pre = {
		{ id = "Caltrop", col = 6, row = 2 }, { id = "Caltrop", col = 4, row = 2 },
	} })
	local first, second = w:plant_at(6, 2), w:plant_at(4, 2)
	local car = H.spawn(w, "SuperDriver", 2)
	car.x = w.board:col_center(8)
	w:set_feature(8, 2, "ice", 30)
	local x = car.x
	w:update_zombies(1 / 60)
	H.near("雪橇冰车在冰面上每秒行进 0.8 Unity 单位", x - car.x, w.board.cw * 0.8 / 1.35 / 60)
	car.x = w.board:col_center(7)
	x = car.x
	w:update_zombies(1 / 60)
	H.near("驶离冰面后每秒行进 0.2 Unity 单位", x - car.x, w.board.cw * 0.2 / 1.35 / 60)
	H.check("雪橇冰车经过的陆地保持可种植", not w:feature_at(7, 2))
	car.x = first.x + 10
	w:update_zombies(1 / 60)
	H.check("碰到地刺时雪橇冰车保持满韧性", car.hp == car.max_hp and car.state == "walk")
	for _ = 1, 20 do w:update_plants(1 / 60) end
	H.check("第一次扎胎后另算地刺的 20 点普通刺击",
		car.hp == car.max_hp / 2 - 20 and car.state == "walk" and not w:plant_at(6, 2))
	car.x = second.x + 10
	w:update_zombies(1 / 60)
	for _ = 1, 20 do w:update_plants(1 / 60) end
	H.check("到一半韧性后再扎胎会炸毁雪橇冰车", car.state == "die" and not w:plant_at(4, 2))
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "SpikeRock", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local sled = H.spawn(w, "SuperDriver", 2)
	sled.x = spike.x + 5
	H.tick_once(w)
	H.tick(w, 16 / 60)
	H.check("地刺王第 17 帧前尚未扎胎", sled.hp == sled.max_hp and spike.hp == spike.max_hp)
	H.tick_once(w)
	H.check("地刺王第 17 帧扎胎并扣 50 韧性",
		sled.state == "walk" and sled.hp == sled.max_hp / 2 - 20 and spike.hp == spike.max_hp - 50)
	H.tick(w, 17 / 60)
	H.check("第二次扎胎前雪橇冰车仍能行驶", sled.state == "walk" and spike.hp == spike.max_hp - 50)
	H.tick_once(w)
	H.check("连续接触时地刺王第 35 帧再次扎胎",
		sled.state == "die" and spike.hp == spike.max_hp - 100)
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "SpikeRock", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local first = H.spawn(w, "DriverZombie", 2)
	local second = H.spawn(w, "DriverZombie", 2)
	local adjacent = H.spawn(w, "DriverZombie", 1)
	local charmed = H.spawn(w, "DriverZombie", 2)
	first.x, second.x, adjacent.x, charmed.x = spike.x, spike.x, spike.x, spike.x
	charmed.charmed = true
	H.tick_once(w)
	H.tick(w, 17 / 60)
	H.check("同一扎胎事件按每辆同行敌车扣除地刺王韧性",
		first.state == "die" and second.state == "die" and spike.hp == spike.max_hp - 100)
	H.check("扎胎排除邻行车辆和魅惑车辆", adjacent.state == "walk" and charmed.state ~= "die")
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "Caltrop", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local car = H.spawn(w, "DriverZombie", 2)
	car.x = spike.x + 5
	H.tick_once(w)
	car.x = spike.x + w.board.cw * 2
	H.tick(w, 20 / 60)
	H.check("扎胎事件重新查询车身，已离开范围的雪橇车和地刺都留在场上",
		car.state == "walk" and car.hp == car.max_hp and w:plant_at(5, 2) == spike)
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "Caltrop", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local car = H.spawn(w, "DriverZombie", 2)
	car.x = spike.x + 1.26 * w.board.cw / 1.35
	w:update_zombies(1 / 60)
	H.check("仅进入较宽的刺击查询框时不触发接触攻击", spike.anim == "idle")
	spike.timer = 0
	w:update_plants(1 / 60)
	H.check("主动查询仍能对宽框内的雪橇车开始攻击", spike.anim == "attack" and car.state == "walk")
	for _ = 1, 20 do w:update_plants(1 / 60) end
	H.check("宽框内的雪橇车在动画事件时被扎胎", car.state == "die" and spike._removed)
end

do
	for _, sample in ipairs({
		{ kind = "JalaSpike", frames = 20, searing = true },
		{ kind = "IceCaltrop", frames = 20, searing = false },
		{ kind = "FireSpikeRock", frames = 17, searing = true },
	}) do
		local w = H.world({ scene = "Pool", pre = { { id = sample.kind, col = 5, row = 2 } } })
		local spike = w:plant_at(5, 2)
		local car = H.spawn(w, "SuperDriver", 2)
		car.x = spike.x
		H.tick_once(w)
		H.tick(w, sample.frames / 60)
		H.check(sample.kind .. " 命中幸存冰车后按属性结算刺击",
			car.hp == car.max_hp / 2 - 40 and (car.red_heat == true) == sample.searing
			and (car.freeze_timer or 0) == 0 and (car.slow_timer or 0) == 0)
	end
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "IceCaltrop", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local distant = H.spawn(w, "NormalZombie", 1)
	H.tick(w, 2)
	H.check("寒冰地刺是持续放置的地刺，安静时不消耗也不冻结全场",
		w:plant_at(5, 2) == spike and (distant.freeze_timer or 0) == 0)
end

H.section("地刺攻击帧与冻结值")
do
	local w = H.world({ scene = "Roof", pre = {
		{ id = "WallNut", col = 2, row = 2 }, { id = "SpikeRock", col = 4, row = 2 },
		{ id = "WallNut", col = 2, row = 4 }, { id = "Caltrop", col = 4, row = 4 },
	} })
	local rock, spike = w:plant_at(4, 2), w:plant_at(4, 4)
	local first, second = H.spawn(w, "CatapultZombie", 2), H.spawn(w, "CherryCatapultZombie", 4)
	first.x, second.x = rock.x - 0.35 * w.board.cw, spike.x - 0.35 * w.board.cw
	second.basketballs = 20
	second.catapult_clip, second.catapult_time = "shoot2", Rules.catapult.release - 1 / 60
	w:update_zombies(1 / 60)
	H.check("两种投篮车在投掷状态下都能启动扎胎攻击",
		first.catapult_clip == "shoot" and second.catapult_clip == "shoot2"
		and rock.spike_attack_age == 0 and spike.spike_attack_age == 0)
	for _ = 1, 16 do w:update_plants(1 / 60) end
	H.check("地刺王第 17 帧前两辆投篮车均未受伤",
		first.hp == first.max_hp and second.hp == second.max_hp)
	w:update_plants(1 / 60)
	H.check("地刺王第 17 帧炸毁普通投篮车，扣除 50 韧性",
		first.state == "die" and first.die_timer == 2 and rock.hp == rock.max_hp - 50)
	for _ = 1, 3 do w:update_plants(1 / 60) end
	H.check("地刺第 20 帧炸毁爆破投篮车并消耗，已经投出的樱桃仍在飞行",
		second.state == "die" and second.die_timer == 2 and spike._removed
		and w.projectiles[1] and w.projectiles[1].kind == "cherry_basketball")
end

do
	local w = H.world({ scene = "Day", pre = { { id = "Caltrop", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local car = H.spawn(w, "CatapultZombie", 2)
	local witness = H.spawn(w, "NormalZombie", 2)
	car.x, witness.x, car.red_heat = spike.x, spike.x + w.board.cw * 2, true
	w:update_zombies(1 / 60)
	for _ = 1, 20 do w:update_plants(1 / 60) end
	witness.x = spike.x
	H.check("投篮车扎胎后先停止参战，红温亡语仍在等待",
		car.catapult_puncture_at == w.time + 2 and w:alive_zombies() == 1 and witness.hp == witness.max_hp)
	H.tick(w, 119 / 60)
	H.check("车辆震动期间保留对象且未触发亡语",
		w.zombies[1] == car and witness.hp == witness.max_hp and w.stats.killed == 0)
	H.tick_once(w)
	H.check("扎胎两秒后才结算红温亡语和击杀，随后移除车辆",
		#w.zombies == 1 and w.zombies[1] == witness and w.stats.killed == 1
		and witness.hp == witness.max_hp - 100 and witness.red_heat)
end

do
	local w = H.world({ scene = "Day", pre = { { id = "Caltrop", col = 5, row = 2 } } })
	local car = H.spawn(w, "CatapultZombie", 2)
	car.x = w:plant_at(5, 2).x
	w.next_wave = #w.level.waves + 1
	H.tick_once(w)
	H.tick(w, 20 / 60)
	H.check("末波最后一辆投篮车扎胎后仍等待死亡事件", car.catapult_puncture_at and w.state == "playing")
	H.tick(w, 119 / 60)
	H.check("两秒倒计时结束前保持战斗并保留车辆", w.state == "playing" and w.zombies[1] == car)
	H.tick_once(w)
	H.check("最后一辆扎胎投篮车完成击杀后结算胜利", #w.zombies == 0 and w.stats.killed == 1 and w.state == "won")
end

H.section("雪橇车的扎胎死亡结算")
do
	for _, kind in ipairs({ "DriverZombie", "SuperDriver", "JacksonDriver" }) do
		local w = H.world { scene = "Day", pre = { { id = "SpikeRock", col = 5, row = 2 } } }
		local spike = w:plant_at(5, 2)
		local car = H.spawn(w, kind, 2)
		car.x, car.hp = spike.x + 5, car.max_hp / 2
		w.next_wave = #w.level.waves + 1
		H.tick_once(w)
		H.tick(w, 17 / 60)
		local x = car.x
		H.check(kind .. " 致命扎胎时地刺王立即扣 50，车辆保留韧性并停止参战",
			car.state == "die" and car.driver_puncture_at and car.hp == car.max_hp / 2
			and spike.hp == spike.max_hp - 50 and w.stats.killed == 0 and w:alive_zombies() == 0)
		H.tick(w, 119 / 60)
		H.check(kind .. " 扎胎满两秒前车辆停在原地，末波仍在进行",
			w.state == "playing" and w.zombies[1] == car and car.x == x and #w.zombies == 1)
		H.tick_once(w)
		if kind == "JacksonDriver" then
			H.check("舞王冰车满两秒只结算一次死亡并召来三只敌人",
				w.state == "playing" and #w.zombies == 3 and w.stats.killed == 1
				and w.zombies[1].kind == "DriverZombie" and w.zombies[2].kind == "SuperDriver"
				and w.zombies[3].kind == "JacksonZombie")
		else
			H.check(kind .. " 满两秒后清场并记录击杀",
				w.state == "won" and #w.zombies == 0 and w.stats.killed == 1)
		end
	end
end

do
	local w = H.world { scene = "Day" }
	local spike = H.plant(w, "Caltrop", 5, 2)
	local car = H.spawn(w, "JacksonDriver", 2)
	car.x, car.hp = spike.x, car.max_hp / 2
	w:resolve_spike_attack(spike, Rules.plants.Caltrop)
	H.check("火线可以引爆一辆仍在扎胎倒计时中的舞王冰车",
		car.driver_puncture_at and w.stats.killed == 0 and #w.zombies == 1)
	w:jalapeno_fire(2, car.x, "Jalapeno", 1800)
	H.check("火线当帧提前执行亡语，三个新敌人避开这一轮火线",
		not car.driver_puncture_at and w.stats.killed == 1 and #w.zombies == 4
		and w.zombies[2].hp == w.zombies[2].max_hp and w.zombies[3].hp == w.zombies[3].max_hp
		and w.zombies[4].hp == w.zombies[4].max_hp)
	H.tick(w, 2)
	H.check("提前引爆解除待执行的扎胎死亡，亡语只出现一次",
		#w.zombies == 3 and w.stats.killed == 1)
end

do
	local w = H.world { scene = "Day" }
	local car = H.spawn(w, "JacksonDriver", 2)
	w:apply_instant_extra({}, { extra = { "charm" } }, { car })
	H.check("魅惑使舞王冰车换到友方阵营", car.charmed)
	w:damage_lob_target({ kind = "cabbage", dmg = car.hp }, car)
	H.check("魅惑舞王冰车死亡时没有敌方增援",
		car.state == "die" and #w.zombies == 1 and w.stats.killed == 0)
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "Caltrop", col = 5, row = 3 } } })
	local spike = w:plant_at(5, 3)
	local swimmer = H.spawn(w, "SubmarineZombie", 3)
	swimmer.x = spike.x
	w:update_zombies(1 / 60)
	for _ = 1, 20 do w:update_plants(1 / 60) end
	H.check("机械海豚触发扎胎消耗，但只受到随后 20 点普通刺击",
		spike._removed and swimmer.state == "walk" and swimmer.hp == swimmer.max_hp - 20)
end

do
	local opts = { scene = "Pool", pre = { { id = "Caltrop", col = 5, row = 2 } } }
	local w, same_seed, control = H.world(opts), H.world(opts), H.world(opts)
	for _, world in ipairs({ w, same_seed }) do
		world:plant_at(5, 2).timer = 0
		world:update_plants(1 / 60)
	end
	H.check("空场地刺检查不会消耗出怪所用的随机序列",
		w.rng(10000) == control.rng(10000) and w.rng(10000) == control.rng(10000))
	same_seed.rng(10000)
	same_seed.rng(10000)
	H.check("同一种子下地刺查找间隔和逻辑哈希一致",
		w:plant_at(5, 2).timer == same_seed:plant_at(5, 2).timer and w:hash() == same_seed:hash())
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "SpikeRock", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local door = H.spawn(w, "DoorZombie", 2)
	local airborne = H.spawn(w, "PolevaulterZombie", 2)
	local adjacent = H.spawn(w, "NormalZombie", 1)
	local shield = door.armor2_hp
	door.x = spike.x + 0.65 * w.board.cw
	airborne.x, adjacent.x = spike.x, spike.x
	airborne.pole_jump_time = 0.1
	H.eq("地刺王首次主动查找也等满配表间隔", spike.timer, 1)
	spike.timer = 0
	w.spike_rng = function() return 1 end
	w:update_plants(1 / 60)
	H.check("地刺王用碰撞框索敌，起手时铁门僵尸仍满韧性",
		spike.anim == "attack" and door.hp == door.max_hp)
	H.near("主动查找的冷却下限为配表间隔减 0.1 秒", spike.timer, 0.9)
	for _ = 1, 16 do w:update_plants(1 / 60) end
	H.eq("生效帧之前铁门僵尸未受伤", door.hp, door.max_hp)
	w:update_plants(1 / 60)
	H.check("地刺王第 17 帧穿过二类防具扣 20 点",
		door.hp == door.max_hp - 20 and door.armor2_hp == shield)
	for _ = 1, 18 do w:update_plants(1 / 60) end
	H.check("地刺王第 35 帧另扣 20 点且排除跳跃和邻行敌人",
		door.hp == door.max_hp - 40 and door.armor2_hp == shield
		and airborne.hp == airborne.max_hp and adjacent.hp == adjacent.max_hp)
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "Caltrop", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local departing = H.spawn(w, "NormalZombie", 2)
	local arriving = H.spawn(w, "NormalZombie", 2)
	departing.x = spike.x
	arriving.x = spike.x + w.board.cw
	spike.timer = 0
	w:update_plants(1 / 60)
	departing.x, arriving.x = arriving.x, departing.x
	for _ = 1, 20 do w:update_plants(1 / 60) end
	H.check("地刺命中时重新查找范围内的普通僵尸",
		departing.hp == departing.max_hp and arriving.hp == arriving.max_hp - 20)
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "Caltrop", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local walker = H.spawn(w, "NormalZombie", 2)
	walker.x, spike.timer = spike.x, 0
	w:update_plants(1 / 60)
	for _ = 1, 10 do w:update_plants(1 / 60) end
	spike.timer = 0
	w:update_plants(1 / 60)
	H.check("攻击中的主动索敌保留下一次触发而不重置当前动作",
		spike.spike_attack_queued and spike.spike_attack_age > 10 / 60)
	for _ = 1, 36 do w:update_plants(1 / 60) end
	H.check("前一段攻击结束后才开始下一段",
		walker.hp == walker.max_hp - 20 and spike.spike_attack_age == 0)
	for _ = 1, 20 do w:update_plants(1 / 60) end
	H.eq("排队的攻击在自己的第 20 帧生效", walker.hp, walker.max_hp - 40)
end

do
	local w = H.world({ scene = "Day", pre = { { id = "Caltrop", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local box = H.spawn(w, Rules.zombie_gift.land, 2)
	box.x, box.hp, spike.timer = spike.x, 10, 0
	w.rng = function() return 1 end
	w:update_plants(1 / 60)
	for _ = 1, 20 do w:update_plants(1 / 60) end
	local spawned = w.zombies[2]
	H.check("地刺打破盲盒当帧，开出的僵尸留到下一击",
		box.state == "die" and spawned and spawned.kind == "NormalZombie" and spawned.hp == spawned.max_hp)
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "IceCaltrop", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local walker = H.spawn(w, "NormalZombie", 2)
	walker.x, walker.freeze_value = spike.x, 80
	spike.timer = 0
	w:update_plants(1 / 60)
	for _ = 1, 20 do w:update_plants(1 / 60) end
	H.check("寒冰地刺首击结算 40 伤害、10 秒寒冷并增加 10 冻结值",
		walker.hp == walker.max_hp - 40 and walker.cold and walker.slow_timer == 10
		and walker.freeze_value == 90 and walker.freeze_timer == 0)
	for _ = 1, 70 do w:update_plants(1 / 60) end
	H.check("寒冰地刺再次命中达到阈值，冻结 4 秒并提高下次阈值",
		walker.hp == walker.max_hp - 80 and walker.freeze_value == 0
		and walker.freeze_timer == 4 and walker.freeze_cap == 200)
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "IceCaltrop", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local walker = H.spawn(w, "NormalZombie", 2)
	walker.x, walker.hp, walker.red_heat = spike.x + 5, 55, true
	spike.timer = 0
	H.tick_once(w)
	w:step_zombie_physics(0.02)
	H.check("普通僵尸走过寒冰地刺时不会停下啃咬", walker.state == "walk" and walker.x < spike.x + 5)
	local neighbor = H.spawn(w, "NormalZombie", 1)
	neighbor.x = spike.x
	H.tick(w, 20 / 60)
	H.check("寒冰刺击保留红温伤害倍率，致死前解除红温",
		walker.state == "die" and not walker.red_heat and neighbor.hp == neighbor.max_hp)
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "FireSpikeRock", col = 5, row = 2 } } })
	local spike = w:plant_at(5, 2)
	local walker = H.spawn(w, "NormalZombie", 2)
	walker.x, spike.timer = spike.x, 0
	w:update_plants(1 / 60)
	for _ = 1, 17 do w:update_plants(1 / 60) end
	H.check("火焰地刺王首击后附加红温", walker.hp == walker.max_hp - 40 and walker.red_heat)
	for _ = 1, 18 do w:update_plants(1 / 60) end
	H.eq("同一段动作第二击对红温目标造成 60 伤害", walker.hp, walker.max_hp - 100)
end

do
	local w = H.world({ scene = "Pool", pre = { { id = "IceSpikeRock", col = 5, row = 2 } } })
	local spike = assert(w:plant_at(5, 2))
	local door = H.spawn(w, "DoorZombie", 2)
	local neighbor = H.spawn(w, "NormalZombie", 1)
	door.x, door.freeze_value, neighbor.x = spike.x, 90, spike.x
	w:start_spike_attack(spike)
	for _ = 1, 16 do w:update_plants(1 / 60) end
	H.eq("寒冰地刺王在第 17 帧前没有伤害", door.hp, door.max_hp)
	w:update_plants(1 / 60)
	H.check("寒冰地刺王首击穿透铁门，附加 15 秒寒冷和 5 冻结值",
		door.hp == door.max_hp - 40 and door.slow_timer == 15 and door.freeze_value == 95)
	for _ = 1, 18 do w:update_plants(1 / 60) end
	H.check("寒冰地刺王第 35 帧再次穿透铁门，冻结本行目标",
		door.hp == door.max_hp - 80 and door.freeze_timer == 4 and door.freeze_cap == 200
		and neighbor.hp == neighbor.max_hp and neighbor.freeze_value == 0)
end

H.section("地刺外壳")
do
	local w = H.world { scene = "Day" }
	local spike = assert(w:place_preplant { id = "Caltrop", col = 5, row = 2 })
	local shell = assert(w:place_preplant { id = "CaltropPumpkin", col = 5, row = 2 })
	local cars = { H.spawn(w, "DriverZombie", 2), H.spawn(w, "DriverZombie", 2) }
	for _, car in ipairs(cars) do car.x = spike.x + 5 end
	H.tick_once(w)
	H.check("车身接触外壳时先等内层地刺的攻击事件", shell.hp == 4000 and spike.anim == "attack")
	H.tick(w, 19 / 60)
	H.eq("地刺第 20 帧前外壳不扣血", shell.hp, 4000)
	H.tick_once(w)
	H.check("两辆车同帧扎胎时外壳只承受一次 500 伤害",
		cars[1].state == "die" and cars[2].state == "die" and shell.hp == 3500 and shell.on == spike)
	local walker = H.spawn(w, "NormalZombie", 2)
	walker.x = spike.x + 5
	H.tick_once(w)
	w:step_zombie_physics(0.02)
	H.check("低矮外壳不会挡住普通僵尸", walker.state == "walk" and walker.x < spike.x + 5)
end

do
	local w = H.world { scene = "Day" }
	local spike = assert(w:place_preplant { id = "IceSpikeRock", col = 5, row = 2 })
	local shell = assert(w:place_preplant { id = "CaltropPumpkin", col = 5, row = 2, hp = 1000 })
	local cars = { H.spawn(w, "DriverZombie", 2), H.spawn(w, "DriverZombie", 2) }
	for _, car in ipairs(cars) do car.x = spike.x + 5 end
	H.tick_once(w)
	H.tick(w, 17 / 60)
	H.check("地刺王同帧扎两辆车，每辆给外壳扣 500，壳破后内层保持满血",
		cars[1].state == "die" and cars[2].state == "die" and shell._removed
		and w:plant_at(5, 2) == spike and spike.hp == 450)
	local sled = H.spawn(w, "SuperDriver", 2)
	sled.x = spike.x + 5
	H.tick(w, 18 / 60)
	H.check("下一击由裸露的寒冰地刺王承担 50 韧性", spike.hp == 400 and sled.hp < sled.max_hp)
end

do
	local w = H.world { scene = "Day" }
	local spike = assert(w:place_preplant { id = "SpikeRock", col = 5, row = 2 })
	local shell = assert(w:place_preplant { id = "CaltropPumpkin", col = 5, row = 2 })
	local giant = H.spawn(w, "Gargantuar", 2)
	giant.x = spike.x + w.board.cw * 0.5
	H.tick_once(w)
	H.tick(w, 110 / 60)
	H.check("巨人一锤同时波及外壳与内层时只扣外壳一次", shell.hp == 3500 and spike.hp == 450)
	H.tick(w, 170 / 60)
	H.check("巨人的下一锤可以再次扣除外壳韧性", shell.hp == 3000 and spike.hp == 450)
end

do
	local w = H.world { scene = "Day" }
	local spike = assert(w:place_preplant { id = "Caltrop", col = 5, row = 2 })
	local shell = assert(w:place_preplant { id = "CaltropPumpkin", col = 5, row = 2 })
	local giant = H.spawn(w, "IronGargantuar", 2)
	giant.x = spike.x + 5
	H.tick_once(w)
	H.check("机械巨人进入碰撞时由外壳承担一次碾压", shell.hp == 3500 and shell.on == spike)
	H.tick(w, 0.2)
	H.check("机械巨人持续接触时只保留本次扣血", shell.hp == 3500 and shell.on == spike)
	giant.x = spike.x + 2 * w.board.cw
	H.tick_once(w)
	giant.x = spike.x + 5
	H.tick_once(w)
	H.check("机械巨人离开后重新接触才再次扣外壳韧性", shell.hp == 3000 and shell.on == spike)
end

H.section("迷雾")
do
	local fog = require "src.battle.fog"
	local w = H.world({
		scene = "NightPool",
		deck = { "Plantern", "TorchWood", "LanternCactus", "LanternNut", "Blover" },
	})
	local function cloud_at(col, row)
		return w.fog[(row - 1) * 5 + col - 5]
	end
	local function count_fog()
		local count = 0
		for _, cloud in ipairs(w.fog) do
			if cloud.covered then
				count = count + 1
			end
		end
		return count
	end
	H.check("夜晚泳池后五列共三十团迷雾", #w.fog == 30 and count_fog() == 30)
	local torch = H.plant(w, "TorchWood", 9, 6)
	H.tick_once(w)
	H.check("边行火炬照亮本格和三个相邻格", count_fog() == 26
		and not cloud_at(8, 6).covered and not cloud_at(9, 5).covered and cloud_at(8, 5).covered)
	H.near("被照亮的迷雾在一帧内逐步变淡", cloud_at(9, 6).alpha, 59 / 60)
	H.tick(w, 59 / 60)
	H.near("迷雾在一秒内完全变淡", cloud_at(9, 6).alpha, 0)
	local lamp = H.plant(w, "Plantern", 7, 2)
	H.tick_once(w)
	H.check("路灯花的远行保留矩形外角遮蔽", count_fog() == 7
		and not cloud_at(9, 4).covered and cloud_at(10, 4).covered)
	w:remove_plant(lamp, "shovel")
	w:remove_plant(torch, "shovel")
	H.tick_once(w)
	H.check("移除光源后遮蔽恢复", count_fog() == 30)
	H.near("移除光源后原雾团从当前透明度恢复", cloud_at(9, 6).alpha, 1 / 60)
	local cactus = H.plant(w, "LanternCactus", 6, 1)
	H.tick_once(w)
	H.check("流光仙人掌按小路灯分类照亮十字", count_fog() == 27
		and not cloud_at(7, 1).covered and cloud_at(7, 2).covered)
	w:remove_plant(cactus, "shovel")
	local nut = H.plant(w, "LanternNut", 7, 2)
	H.tick_once(w)
	H.check("流光坚果按路灯分类照亮大片迷雾", count_fog() == 11 and not cloud_at(9, 4).covered)
	w:remove_plant(nut, "shovel")
	H.plant(w, "Blover", 2, 5)
	local balloon = H.spawn(w, "BalloonZombie", 2)
	local ground = H.spawn(w, "NormalZombie", 3)
	H.tick(w, 0.9)
	H.check("三叶草吹风前迷雾仍在",
		w.fog.offset == 0 and count_fog() == 30 and balloon.flying and balloon.hp > 0)
	H.tick(w, 0.2)
	H.check("三叶草推动雾团并吹走普通气球，地面僵尸不受影响",
		w.fog.offset > 0 and w.fog.offset < 10 and balloon.state == "die" and ground.hp == ground.max_hp)
	H.tick(w, 0.5)
	H.near("吹散动画完成时整片迷雾移动十个 Unity 单位", w.fog.offset, 10)
	H.tick(w, 29)
	H.near("驱散不足三十秒，迷雾仍停在右侧", w.fog.offset, 10)
	H.tick(w, 5.4)
	H.near("三十秒后整片迷雾开始回流，五秒时滑回一半", w.fog.offset, 5, 0.06)
	H.tick(w, 5.1)
	H.check("十秒回流完成", w.fog.offset == 0 and count_fog() == 30)

	local clouds = fog.new(w.board)
	fog.blow(clouds, 0)
	fog.update(clouds, {}, 35, 0)
	fog.blow(clouds, 35)
	fog.update(clouds, {}, 35, 0)
	H.near("回流时再次吹风从当前位置起步", clouds.offset, 5)
	fog.update(clouds, {}, 35.125, 0)
	H.near("再次吹风按剩余位移计算推开时间", clouds.offset, 7.5)
	fog.update(clouds, {}, 64.9, 0)
	H.near("再次吹风刷新三十秒等待期", clouds.offset, 10)
end

H.section("玩偶匣")
do
	local w = H.world({ scene = "Day" })
	local fast, slow = 0, 0
	for _ = 1, 100 do
		local jack = H.spawn(w, "JackboxZombie", 2)
		if jack.jackbox_timer >= 4.4 and jack.jackbox_timer <= 7.54 then
			fast = fast + 1
		elseif jack.jackbox_timer >= 13.22 and jack.jackbox_timer <= 22.68 then
			slow = slow + 1
		end
	end
	H.check("玩偶匣计时分为快慢两个有效区间", fast > 0 and slow > 0 and fast + slow == 100)
end
do
	local w = H.world({ scene = "Night", deck = { "WallNut", "Magnetshroom" } })
	local nut = H.plant(w, "WallNut", 5, 2)
	w:place_preplant({ id = "WallNut", col = 6, row = 3 })
	w:place_preplant({ id = "WallNut", col = 7, row = 2 })
	local diagonal, outside = w:plant_at(6, 3), w:plant_at(7, 2)
	local jack = H.spawn(w, "JackboxZombie", 2)
	jack.x, jack.jackbox_timer, jack.freeze_timer = nut.x, 1 / 60, 1 / 60
	jack.bite_speed = 1
	H.tick_once(w)
	H.check("冻结期间不消耗玩偶匣计时", jack.jackbox_timer == 1 / 60 and w:plant_at(5, 2) == nut)
	H.tick_once(w)
	local hp = jack.hp
	w.projectiles[1] = { kind = "pea", row = 2, x = jack.x - 14, y = jack.y - 45, dmg = hp }
	w:update_projectiles(1 / 60)
	H.check("开箱时子弹命中不扣血", #w.projectiles == 0 and jack.hp == hp)
	jack.freeze_timer = 1 / 60
	H.tick(w, 65 / 60)
	H.check("开箱暂停一帧，恢复后在原处起爆", jack.state == "pop" and jack.x == nut.x and not nut._removed)
	H.tick_once(w)
	H.check("玩偶匣炸毁范围内植物，保留范围外植物", jack.state == "die"
		and nut._removed and diagonal._removed and not outside._removed)
	local magnet = H.plant(w, "Magnetshroom", 3, 3)
	local disarmed = H.spawn(w, "JackboxZombie", 3)
	disarmed.x, disarmed.jackbox_timer = magnet.x + 20, 1 / 60
	magnet.magnet_timer = 1 / 60
	H.tick_once(w)
	H.check("磁力菇吸走无防具血池的玩偶匣并阻止自爆", not disarmed.metal and disarmed.state ~= "die")
	local dying = H.spawn(w, "JackboxZombie", 1)
	w:damage_lob_target({ kind = "cabbage", dmg = dying.max_hp - dying.max_hp // 4 }, dying)
	dying.jackbox_timer = 1 / 60
	H.tick_once(w)
	H.check("本体低于三分之一韧性的玩偶匣停止倒计时",
		dying.jackbox_timer == 1 / 60 and dying.state == "walk")
end

do
	local w = H.world({ scene = "Day" })
	local above = H.plant(w, "WallNut", 4, 2)
	local below = w:place_preplant { id = "WallNut", col = 4, row = 4 }
	local spikes = H.plant(w, "Caltrop", 7, 3)
	local plant = H.plant(w, "SunFlower", 6, 3)
	local jack = H.spawn(w, "JackboxZombie", 3)
	jack.x, jack.jackbox_timer, jack.bite_speed = above.x + 1.70 * w.board.cw, 1 / 60, 1
	H.tick_once(w)
	H.tick(w, 65 / 60)
	H.check("玩偶匣的偏高爆心擦到上排坚果，保留下排等距坚果", above._removed and not below._removed)
	H.check("普通地刺也免疫玩偶匣爆炸，旁边向日葵受伤", not spikes._removed and plant._removed)
end

do
	local w = H.world({ scene = "Day", hp_mult = 10 })
	local plant = H.plant(w, "WallNut", 5, 3)
	local jack = H.spawn(w, "SuperJackboxZombie", 3)
	local enemy = H.spawn(w, "NormalZombie", 3)
	local ally = H.spawn(w, "NormalZombie", 3)
	local distant_row = H.spawn(w, "NormalZombie", 1)
	jack.x, jack.charmed = plant.x, true
	enemy.x, ally.x = jack.x + w.board.cw * 1.66, jack.x
	ally.charmed = true
	distant_row.x, distant_row.y = jack.x, jack.y
	w:zombie_explode(jack, "jackbox")
	H.eq("小丑王可命中中心点在爆圈外的敌对碰撞框", enemy.hp, enemy.max_hp - 1800)
	H.check("魅惑小丑王对己方僵尸和植物无伤，爆圈也排除相隔两行的对象",
		ally.hp == ally.max_hp and plant.hp == plant.max_hp and distant_row.hp == distant_row.max_hp)
end

H.section("锤子")
do
	local host = require "src.battle.host"
	local level = H.level({ scene = "Day" })
	local World = require "src.battle.world"
	local locked = World.new(level)
	H.check("锤子在未解锁的战斗中拒绝命令", not host.apply_cmd(locked, { k = "hammer", x = 900, y = 460 }))
	level.hammer_enabled = true
	local w = World.new(level)
	local front = H.spawn(w, "NormalZombie", 2)
	local back = H.spawn(w, "BucketZombie", 2)
	local balloon = H.spawn(w, "BalloonZombie", 2)
	local distant = H.spawn(w, "NormalZombie", 5)
	local ally = H.spawn(w, "NormalZombie", 2)
	local center = w.board:col_center(6)
	front.x, back.x, balloon.x, distant.x, ally.x = center, center + 50, center + 70, center, center
	ally.charmed, ally.freeze_timer = true, 1
	local x, y = math.floor(center), math.floor(front.y - w.board.ch * 0.45)
	H.check("棋盘外的落锤被拒绝且不会进入冷却", not host.apply_cmd(w, { k = "hammer", x = -1, y = y })
		and w.hammer_ready_at == 0)
	local strike = { k = "hammer", x = x, y = y }
	H.check("有效落点排入锤击，挥锤期间拒绝重复输入",
		host.apply_cmd(w, strike) and not host.apply_cmd(w, strike) and w.hammer_ready_at == 0)
	H.tick(w, 6 / 60)
	H.check("木锤前六帧仍未命中", front.hp == front.max_hp and back.hp == back.max_hp and balloon.flying)
	H.tick_once(w)
	H.check("锤子范围击中多个敌人，保留范围外及魅惑单位",
		front.state == "die" and back.state == "die" and distant.state ~= "die" and ally.state ~= "die")
	H.check("锤子打破气球但保留陆路本体", not balloon.flying and balloon.hp == 270)
	H.near("冷却从命中帧开始计 60 秒", w.hammer_ready_at - w.time, 60)
	w.time = w.hammer_ready_at - 1 / 60
	H.check("冷却最后一帧仍不能落锤", not host.apply_cmd(w, strike))
	w.time = w.hammer_ready_at
	H.check("满 60 秒重新可用", host.apply_cmd(w, strike))

	local moving = World.new(level)
	local leaving = H.spawn(moving, "NormalZombie", 2)
	leaving.x = center
	H.check("可以对当前有目标的位置挥锤", host.apply_cmd(moving, strike))
	leaving.x = center + 2 * moving.board.cw
	H.tick(moving, 7 / 60)
	H.check("目标在落锤前离开，砸空不扣血也不消耗冷却",
		leaving.hp == leaving.max_hp and moving.hammer_ready_at == 0 and host.apply_cmd(moving, strike))
	leaving.x = center
	H.tick(moving, 7 / 60)
	H.check("挥锤后进入落点的僵尸仍会被击中", leaving.state == "die" and not moving:can_hammer())

	local edge = World.new(level)
	local target = H.spawn(edge, "NormalZombie", 2)
	target.x, target.freeze_timer = center, 1
	local left = math.floor(center - edge.board.cw * 0.6)
	local right = math.floor(center + edge.board.cw * 0.85)
	assert(edge:hammer(left, y))
	H.tick(edge, 7 / 60)
	H.check("仅靠近僵尸根原点时空砸，冷却保持可用", target.hp == target.max_hp and edge:can_hammer())
	assert(edge:hammer(right, y))
	H.tick(edge, 7 / 60)
	H.check("落点能命中远离根原点的身体边缘", target.state == "die" and not edge:can_hammer())

	local recording = host.new(World.new(level))
	recording:submit(strike)
	recording:advance()
	local replay = host.replay(level, recording.log, recording.dt, 1)
	H.check("尚未落地的锤击可通过输入日志恢复",
		replay.hammer_strike and replay:hash() == recording.world:hash())
	local other = World.new(level)
	other.time = replay.time
	H.check("待结算的落点会影响状态哈希", replay:hash() ~= other:hash())
end

H.section("矿工潜行与出土")
do
	local w = H.world({ scene = "Night", deck = { "PeaShooter", "WallNut", "Magnetshroom" } })
	local pea = H.plant(w, "PeaShooter", 2, 2)
	local front = H.plant(w, "WallNut", 6, 2)
	local miner = H.spawn(w, "MinerZombie", 2)
	miner.x = front.x + 10
	H.tick(w, 1)
	H.check("地下矿工越过植物且避开普通射手", miner.underground and front.hp == front.max_hp
		and miner.x < front.x and miner.hp == miner.max_hp and #w.projectiles == 0)
	miner.x = w.board.left + 9
	H.tick_once(w)
	local edge = miner.x
	H.check("矿工抵达左端进入出土，掉头且未触发割草机", miner.miner_phase == "rise"
		and miner.moving_right and miner.flip and not miner.metal and not w.mowers[2].used)
	H.tick(w, 90 / 60)
	H.check("自然出土第 90 帧仍在出土且没有移动", miner.miner_phase == "rise" and miner.x == edge)
	H.tick_once(w)
	H.check("自然出土第 91 帧进入晕眩", miner.miner_phase == "dizzy" and not miner.underground)
	miner.x = pea.x - 10
	H.tick(w, 203 / 60)
	H.check("晕眩时矿工不会啃咬脚边植物", miner.miner_phase == "dizzy" and pea.hp == pea.max_hp)
	H.tick_once(w)
	H.check("常速晕眩第 204 帧结束", not miner.miner_phase and pea.hp == pea.max_hp)
	H.tick(w, 30 / 60)
	H.check("矿工从植物后方开始啃咬，第一口前不扣韧性", miner.state == "attack" and pea.hp == pea.max_hp)
	H.tick_once(w)
	H.check("矿工啃咬动画第 31 帧结算 50 伤害", pea.hp == pea.max_hp - 50)
	H.tick(w, 41 / 60)
	H.check("啃咬第 72 帧还未结算第二口", pea.hp == pea.max_hp - 50)
	H.tick_once(w)
	H.check("同一轮啃咬第 73 帧再造成 50 伤害", pea.hp == pea.max_hp - 100)
end
do
	local w = H.world({ scene = "Night", deck = { "Magnetshroom", "WallNut" } })
	local magnet = H.plant(w, "Magnetshroom", 4, 4)
	local anchor = H.plant(w, "WallNut", 3, 4)
	local stripped = H.spawn(w, "MinerZombie", 4)
	stripped.x, magnet.magnet_timer = anchor.x + 10, 1 / 60
	local x = stripped.x
	H.tick_once(w)
	H.check("磁力菇使矿工在原位提前出土，保持朝左且失去镐", stripped.miner_phase == "surprise"
		and stripped.x == x and not stripped.moving_right and not stripped.metal and stripped.hp == stripped.max_hp)
	H.tick(w, 103 / 60)
	H.check("失镐出土第 103 帧仍未移动或啃咬", stripped.miner_phase == "surprise"
		and stripped.x == x and anchor.hp == anchor.max_hp)
	H.tick_once(w)
	H.check("失镐出土第 104 帧直接恢复地面状态", not stripped.miner_phase and not stripped.underground)
	H.tick(w, 31 / 60)
	H.check("失镐出土后仍攻击左侧植物", stripped.state == "attack" and anchor.hp == anchor.max_hp - 50)
end
do
	local w = H.world({ scene = "Night" })
	local barrier = assert(w:place_preplant({ id = "PickaxePumpkin", col = 6, row = 2 }))
	local miner = H.spawn(w, "MinerZombie", 2)
	miner.x = barrier.x + 12
	H.tick_once(w)
	H.check("潜行碰到矿工南瓜时带镐出土并保持朝左", miner.miner_phase == "surprise"
		and miner.metal and not miner.moving_right and barrier.hp == barrier.max_hp)
	local magnet = assert(w:place_preplant({ id = "Magnetshroom", col = 8, row = 2 }))
	H.tick(w, 104 / 60)
	H.check("由南瓜阻挡的矿工出土后仍持镐，磁力菇不重复触发出土",
		miner.metal and not miner.miner_phase and not miner.underground and magnet.magnet_timer == 0)
end
do
	local w = H.world({ scene = "Night" })
	local mine = assert(w:place_preplant({ id = "PotatoMine", col = 6, row = 2 }))
	local miner = H.spawn(w, "MinerZombie", 2)
	mine.armed, miner.x = true, mine.x
	H.tick_once(w)
	H.check("已出土的土豆雷可炸到潜行矿工", mine._removed and miner.state == "die")
end
H.section("飞艇投弹与坠落")
local function hit_kirov(w, kirov, magnetic)
	w.projectiles[#w.projectiles + 1] = {
		kind = "cactus", row = kirov.row, x = kirov.x - 14, y = kirov.y - 45, dmg = 40,
		magnetic = magnetic, air_target = true, air_only = true,
	}
	w:update_projectiles(1 / 60)
end

do
	local w = H.world({ scene = "Night", deck = { "WallNut", "Blover" } })
	local nut = H.plant(w, "WallNut", 6, 2)
	local outside = w:place_preplant({ id = "WallNut", col = 6, row = 1 })
	local kirov = H.spawn(w, "KirovZombie", 2)
	kirov.x = nut.x + 8
	kirov.bite_speed = 1
	H.tick(w, 59 / 60)
	H.check("新入场的飞艇先到达投弹状态的首个退出点", #w.kirov_bombs == 0)
	H.tick_once(w)
	H.check("飞艇首次发现同行目标时投下独立炸弹", kirov.flying and #w.kirov_bombs == 1
		and w.kirov_bombs[1].time == 0 and nut.hp == nut.max_hp)
	local origin = w.kirov_bombs[1].x
	H.tick(w, 1)
	H.check("投弹满一秒时炸弹仍保留出手位置", #w.kirov_bombs == 1
		and w.kirov_bombs[1].x == origin and nut.hp == nut.max_hp)
	H.tick_once(w)
	H.check("第 61 帧仅伤害落点同行的目标", #w.kirov_bombs == 0
		and nut.hp == nut.max_hp - 500 and outside.hp == outside.max_hp)
	H.tick(w, 48 / 60)
	H.check("投弹后第 109 帧仍未补弹", #w.kirov_bombs == 0)
	H.tick_once(w)
	H.check("第 110 帧补弹，仍要等待投弹状态的退出点", #w.kirov_bombs == 0 and not kirov.kirov_reload_left)
	H.tick(w, 59 / 60)
	H.check("投弹后第 169 帧仍未再次离手", #w.kirov_bombs == 0)
	H.tick_once(w)
	H.check("个体速率 1 时第 170 帧再次投弹", #w.kirov_bombs == 1)
	H.plant(w, "Blover", 2, 4)
	local x = kirov.x
	H.tick(w, 1.05)
	H.check("三叶草击退飞艇", kirov.state ~= "die" and kirov.x > x)
end
do
	local w = H.world({ scene = "Night" })
	local nut = w:place_preplant { id = "WallNut", col = 6, row = 2 }
	local kirov = H.spawn(w, "KirovZombie", 2)
	local ux, uy = w.board.cw / 1.35, w.board.ch / w.board:unity_row_height()
	kirov.x, kirov.bite_speed = nut.x + 0.82 * ux, 1.25
	kirov.kirov_idle_until = w.time
	local x, y = kirov.x, w.board:physics_y(kirov.x, w.board:zombie_shadow_y(kirov))
	H.tick_once(w)
	local bomb = w.kirov_bombs[1]
	H.check("坚果中心在触发框外但实体边缘相交，飞艇仍投弹", bomb ~= nil)
	if bomb then
		H.near("炸弹从飞艇的挂点离手", bomb.x, x + 0.01375 * ux)
		H.near("离手时炸弹位于轴点上方 0.9548 单位", bomb.y, y - 0.9548 * uy)
		local start_y = bomb.y
		H.tick(w, 1)
		H.near("炸弹下落速度随存活时间增加", (bomb.y - start_y) / uy, 61 / 120)
		H.tick_once(w)
		H.check("落弹擦到坚果碰撞框，结算 500 伤害", nut.hp == nut.max_hp - 500)
		H.tick(w, 26 / 60)
		H.check("速率 1.25 的飞艇第 87 帧尚未补弹", #w.kirov_bombs == 0)
		H.tick_once(w)
		H.check("速率 1.25 的飞艇第 88 帧补弹", #w.kirov_bombs == 0 and not kirov.kirov_reload_left)
		H.tick(w, 60 / 60)
		H.check("速率 1.25 的飞艇第 148 帧再次投弹", #w.kirov_bombs == 1)
	end
	H.near("飞艇移动每秒 0.1 Unity 单位乘个体速度", (x - kirov.x) / ux,
		0.1 * 1.25 * w.time, 1e-6)
end
do
	local w = H.world({ scene = "Night" })
	local nut = w:place_preplant { id = "WallNut", col = 6, row = 2 }
	local uy = w.board.ch / w.board:unity_row_height()
	w.kirov_bombs[1] = { x = nut.x, y = nut.y - 2.5 * uy, row = 2, time = Rules.kirov.fall }
	w:update_kirov_bombs(1 / 60)
	H.check("落弹和坚果横坐标相等但高度超出爆炸框，坚果不受伤", nut.hp == nut.max_hp)
end
do
	local w = H.world({ scene = "Night" })
	local nut = w:place_preplant({ id = "WallNut", col = 6, row = 2 })
	local shell = w:place_preplant({ id = "Pumpkin", col = 6, row = 2 })
	local kirov = H.spawn(w, "KirovZombie", 2)
	kirov.x = nut.x
	kirov.kirov_idle_until = w.time
	shell.hp = 500
	H.tick_once(w)
	local hash = w:hash()
	w.kirov_bombs[1].x = kirov.x + 100
	H.check("同步哈希纳入炸弹的独立落点", w:hash() ~= hash)
	w.kirov_bombs[1].x = nut.x
	hash = w:hash()
	local bomb_y = w.kirov_bombs[1].y
	w.kirov_bombs[1].y = bomb_y - 25
	H.check("同步哈希纳入炸弹的下落高度", w:hash() ~= hash)
	w.kirov_bombs[1].y = bomb_y
	kirov.x = kirov.x - w.board.cw
	kirov.hp = 40
	hit_kirov(w, kirov, false)
	w.next_wave = #w.level.waves + 1
	H.tick(w, 1)
	H.check("飞艇死亡后炸弹仍在下落，清场等待炸弹结算", kirov.state == "die"
		and #w.kirov_bombs == 1 and w.state == "playing")
	H.tick_once(w)
	H.check("原落点南瓜承担整枚炸弹伤害，结算后胜利", shell._removed
		and nut.hp == nut.max_hp and #w.kirov_bombs == 0 and w.state == "won")
end
do
	local w = H.world({ scene = "Night", hp_mult = 4 })
	local pickaxe = w:place_preplant({ id = "PickaxeStar", col = 6, row = 2 })
	local kirov = H.spawn(w, "KirovZombie", 2)
	kirov.x = pickaxe.x
	kirov.kirov_idle_until = w.time
	H.tick_once(w)
	H.check("孤立的镐系植物不会触发飞艇投弹", #w.kirov_bombs == 0 and pickaxe.hp == pickaxe.max_hp)
	w:remove_plant(pickaxe)
	local nut = w:place_preplant({ id = "WallNut", col = 6, row = 2 })
	local enemy = H.spawn(w, "DoorZombie", 2)
	enemy.x, enemy.freeze_timer = nut.x, 3
	kirov.charmed = true
	H.tick_once(w)
	H.check("魅惑飞艇经过地面僵尸时投弹且保持飞行", #w.kirov_bombs == 1
		and w.kirov_bombs[1].charmed and kirov.state == "walk")
	kirov.charmed = false
	H.tick(w, 61 / 60)
	H.check("投弹阵营在出手时锁定，铁门和其后血池各承受 500", enemy.hp == enemy.max_hp - 1000
		and enemy.armor2_hp == Rules.zombies.DoorZombie.armor2 * 4 - 500 and nut.hp == nut.max_hp)
end
do
	local w = H.world({ scene = "Night" })
	local kirov = H.spawn(w, "KirovZombie", 3)
	local under = H.spawn(w, "BucketZombie", 3)
	local edge = H.spawn(w, "BucketZombie", 3)
	local adjacent = H.spawn(w, "BucketZombie", 2)
	local distant = H.spawn(w, "BucketZombie", 1)
	local underground = H.spawn(w, "MinerZombie", 3)
	for _, z in ipairs(w.zombies) do
		z.x, z.freeze_timer = w.board:col_center(6), 2
	end
	edge.x = edge.x + 2.2 * w.board.cw / 1.35
	for _ = 1, 9 do hit_kirov(w, kirov, true) end
	H.check("第九次磁力尖刺命中后仍飞行", kirov.interference == 9 and not kirov.kirov_crash_at)
	hit_kirov(w, kirov, true)
	local crash_x = kirov.x
	H.check("第十次磁力尖刺命中开始坠落", kirov.interference == 10 and kirov.kirov_crash_at
		and kirov.state ~= "die" and under.hp == under.max_hp)
	hit_kirov(w, kirov, true)
	H.check("坠落期间磁力尖刺不再命中飞艇", kirov.interference == 10)
	H.tick(w, 59 / 60)
	H.check("坠落第 59 帧尚未造成伤害", kirov.kirov_crash_at and under.hp == under.max_hp)
	H.tick_once(w)
	H.check("第 60 帧在飞艇坐标结算 1000 坠落伤害", kirov.state == "die" and kirov.x == crash_x
		and under.hp == under.max_hp - 1000 and adjacent.hp == adjacent.max_hp - 1000
		and distant.hp == distant.max_hp and underground.hp == underground.max_hp)
	H.eq("坠落爆圈擦到僵尸碰撞框时也结算伤害", edge.hp, edge.max_hp - 1000)
end

H.section("白鲸骑士")
do
	local w = H.world({ scene = "NightPool", deck = { "LilyPad", "TallNut" } })
	local tall = w:place_preplant { id = "TallNut", col = 7, row = 3 }
	local rider = H.spawn(w, "SnowDolphinrider", 3)
	rider.x = tall.x + 5
	local x = rider.x
	H.tick_once(w)
	H.check("白鲸发现水路高坚果时原地开始起跳", rider.whale_jump == 0
		and not rider.moving_right and not rider.vaulted and rider.x == x and tall.hp == tall.max_hp)
	H.tick(w, 44 / 60)
	H.check("第 44 帧高坚果未阻断跳跃，白鲸仍朝左", rider.whale_jump and not rider.flip
		and rider.x < x - w.board.cw and rider.x > x - w.board.cw * 2)
	local phase = rider.whale_jump
	local hash = w:hash()
	rider.whale_jump = phase + 1 / 60
	H.check("白鲸的跳跃进度纳入同步哈希", w:hash() ~= hash)
	rider.whale_jump = phase
	w.projectiles[1] = { kind = "pea", row = 3, x = rider.x - 14, y = rider.y - 45, dmg = 20 }
	w:update_projectiles(1 / 60)
	H.check("跳跃中的白鲸避开普通地面豌豆", rider.hp == rider.max_hp)
	H.tick(w, 30 / 60)
	H.check("第 74 帧尚未溅水", not w.events[1] and not rider.moving_right)
	H.tick_once(w)
	local splash = w.events[1]
	H.check("第 75 帧在落水位置发出水花", splash and splash.type == "splash"
		and splash.x == rider.x and splash.row == rider.row and not rider.moving_right)
	H.tick(w, 39 / 60)
	H.check("第 114 帧仍未折返", rider.whale_jump and not rider.moving_right)
	H.tick_once(w)
	H.check("第 115 帧跳跃结束并向右折返", not rider.whale_jump and rider.vaulted and rider.moving_right
		and rider.flip and tall.hp == tall.max_hp and #w.events == 0)
	H.near("白鲸整段跳跃横移约 3.08 格", (x - rider.x) / w.board.cw, 3.08, 1e-6)
	x = rider.x
	H.tick_once(w)
	H.near("白鲸折返游速为每秒 0.19 格", (rider.x - x) / w.board.cw * 60, 0.19, 1e-6)
	rider.x = tall.x - 12
	H.tick(w, 49 / 60)
	H.check("折返后咬向身前的坚果，第一口前无伤害", rider.state == "attack" and tall.hp == tall.max_hp)
	H.tick_once(w)
	H.check("白鲸啃咬第 50 帧造成 50 伤害", tall.hp == tall.max_hp - 50)
	H.tick(w, 67 / 60)
	H.check("白鲸啃咬第 117 帧结算第二口", tall.hp == tall.max_hp - 100)
end
do
	local w = H.world({ scene = "NightPool" })
	local kelp = assert(w:place_preplant { id = "Tanglekelp", col = 8, row = 3 })
	assert(w:place_preplant { id = "LilyPad", col = 8, row = 4 })
	local rider = H.spawn(w, "SnowDolphinrider", 3)
	rider.x = kelp.x + 25
	w:update_zombies(1 / 60)
	H.check("白鲸跳跃检测跳过同行缠绕水草和邻行植物",
		not rider.whale_jump and not rider.vaulted and rider.x < kelp.x + 25)
end

H.section("磁力连接与吸取")
do
	local level = H.level({ scene = "NightPool", deck = { "Pumpkin", "Magnetshroom" } })
	level.adventure = true
	local w = require("src.battle.world").new(level)
	local core = w:place_preplant { id = "PeaShooter", col = 5, row = 2 }
	local shell = H.plant(w, "Pumpkin", 5, 2)
	local ok = w:plant(5, 2, "Magnetshroom")
	local fused = w:plant_at(5, 2)
	H.check("冒险磁力菇可以升级南瓜壳并保留内株", ok and shell._removed
		and fused.kind == "MagnetPumpkin" and fused.on == core and core.occupant == fused)
	local magnet = w:place_preplant { id = "Magnetshroom", col = 9, row = 1 }
	w.cooldowns.Pumpkin = 0
	H.check("反向放置南瓜只给磁力菇加壳", w:plant(9, 1, "Pumpkin")
		and w:plant_at(9, 1).kind == "Pumpkin" and w:plant_at(9, 1).on == magnet)
	local bridge = w:place_preplant { id = "MagnetCactus", col = 6, row = 3 }
	w:place_preplant { id = "SeaMagnet", col = 7, row = 4 }
	local door = H.spawn(w, "DoorZombie", 2)
	local swimmer = H.spawn(w, "BucketZombie", 3)
	local ordinary = H.spawn(w, "NormalZombie", 2)
	local outside = H.spawn(w, "BucketZombie", 2)
	local air = H.spawn(w, "IronBalloonZombie", 2)
	local distant_row = H.spawn(w, "BucketZombie", 4)
	for _, z in ipairs(w.zombies) do z.x = fused.x + w.board.cw * 0.8 end
	outside.x = fused.x + 2 * w.board.cw / 1.35
	door.x, door.state = outside.x, "attack"
	distant_row.y = swimmer.y
	w:update_plant_tags(fused, Rules.plants[fused.kind], 359 / 60)
	H.check("磁性南瓜的首轮辐射须等待 6 秒", door.hp == door.max_hp and swimmer.hp == swimmer.max_hp)
	w:update_plant_tags(fused, Rules.plants[fused.kind], 1 / 60)
	H.check("三株连通磁力植物提供 60 点辐射，水路目标伤害翻倍",
		door.hp == door.max_hp - 60 and door.armor2_hp == Rules.zombies.DoorZombie.armor2
		and swimmer.hp == swimmer.max_hp - 120 and swimmer.armor_hp > 0)
	H.check("磁力辐射排除非铁器目标、飞行目标、框外目标和隔行目标",
		ordinary.hp == ordinary.max_hp and outside.hp == outside.max_hp
		and air.hp == air.max_hp and distant_row.hp == distant_row.max_hp)
	w:remove_plant(bridge, "shovel")
	door.slow_timer = 1
	w:update_plant_tags(fused, Rules.plants[fused.kind], 6)
	H.check("移除连接株后辐射立即按新组人数计数，寒冷降低目标受击量",
		door.hp == door.max_hp - 70 and swimmer.hp == swimmer.max_hp - 160)
end

do
	local Adventure = require "src.modes.adventure"
	local picks = {}
	for index, card in ipairs(Adventure.cards(34, 35)) do
		if not card.secondary and (card.kind == "Pumpkin" or card.kind == "Magnetshroom") then
			picks[#picks + 1] = index
		end
	end
	local plan = assert(Adventure.plan(35, 34, picks))
	local assets = table.concat(Adventure.assets(plan).usePlant, ",")
	H.check("第 35 关选入南瓜和磁力菇时准备磁性南瓜和铁桶南瓜的外观",
		assets:find("MagnetPumpkin", 1, true) and assets:find("IronPumpkin", 1, true))
	local w = require("src.battle.world").new(plan)
	w.sun = 225
	local planted = w:plant(5, 2, "Pumpkin", 1) and w:plant(5, 2, "Magnetshroom", 2)
	local fused = w:plant_at(5, 2)
	H.check("第 35 关从已选的两张主卡付足 225 阳光并生成磁性南瓜",
		planted and fused.kind == "MagnetPumpkin" and w.sun == 0
		and w:cooldown_left("Pumpkin", 1) > 0 and w:cooldown_left("Magnetshroom", 2) > 0)
	local collector = w:place_preplant { id = "Magnetshroom", col = 5, row = 1 }
	local carrier = H.spawn(w, "BucketZombie", 2)
	carrier.x = w.board:col_center(5) + 20
	w:update_plant_tags(collector, Rules.plants.Magnetshroom, 1 / 60)
	local bucket = collector.magnet_item
	H.check("第 35 关回收的铁桶可以免费把磁性南瓜升级为铁桶南瓜",
		bucket and w:pick_equipment(bucket.id, 1) and w:use_equipment(5, 2, 1)
		and w:plant_at(5, 2).kind == "IronPumpkin" and w.sun == 0)
end

for _, kind in ipairs({ "IronPumpkin", "JackboxPumpkin", "PickaxePumpkin" }) do
	local level = H.level({ scene = "NightPool" })
	level.adventure = true
	local w = require("src.battle.world").new(level)
	local shell = w:place_preplant { id = kind, col = 5, row = 2 }
	local vehicle = H.spawn(w, "DriverZombie", 2)
	local frozen = H.spawn(w, "BucketZombie", 2)
	vehicle.x, frozen.x, frozen.freeze_timer = shell.x + 20, shell.x + 30, 1
	w.fertilizer_stock = 1
	local fed = w:fertilize(5, 2)
	w:update_plant_tags(shell, Rules.plants[kind], 29 / 60)
	local waiting = vehicle.hp == vehicle.max_hp
	w:update_plant_tags(shell, Rules.plants[kind], 1 / 60)
	H.check(kind .. " 施肥后半秒命中无护甲载具，冻结的敌人不受辐射伤害",
		fed and waiting and vehicle.hp == vehicle.max_hp - 20 and frozen.hp == frozen.max_hp and not shell.magnet_item)
end

do
	local w = H.world({ scene = "NightPool", deck = { "Magnetshroom" } })
	local magnet = H.plant(w, "Magnetshroom", 5, 2)
	local unit = w.board.cw / 1.35
	local outside = H.spawn(w, "BucketZombie", 2)
	local edge = H.spawn(w, "BucketZombie", 2)
	local near = H.spawn(w, "BucketZombie", 2)
	outside.x = magnet.x + 4.50 * unit
	edge.x = magnet.x + 4.48 * unit
	near.x = magnet.x + unit
	w:update_plant_tags(magnet, Rules.plants.Magnetshroom, 1 / 60)
	H.check("磁力查询读取第一只合格敌人，铁桶碰撞框相交即可吸取",
		outside.armor_hp > 0 and edge.armor_hp == 0 and near.armor_hp > 0)
end

do
	local level = H.level({ scene = "Roof", deck = { "Magnetshroom" } })
	level.mushrooms_awake = true
	local w = require("src.battle.world").new(level)
	local magnet = w:place_preplant { id = "Magnetshroom", col = 4, row = 2 }
	local wall = w:place_preplant { id = "WallNut", col = 7, row = 2 }
	w.ladders[702] = wall
	w:update_plant_tags(magnet, Rules.plants.Magnetshroom, 1 / 60)
	H.check("屋顶格上扶梯的碰撞框进入圆内即可吸取",
		w.ladders[702] == nil and magnet.magnet_item and magnet.magnet_item.kind == "ladder")
	local lantern = w:place_preplant { id = "LaternMagnet", col = 6, row = 4 }
	local left = w:place_preplant { id = "WallNut", col = 4, row = 4 }
	local right = w:place_preplant { id = "WallNut", col = 8, row = 4 }
	w.ladders[404], w.ladders[804] = left, right
	w:update_plant_tags(lantern, Rules.plants.LaternMagnet, 1 / 60)
	w:update_plant_tags(lantern, Rules.plants.LaternMagnet, 15)
	H.check("零光照流光磁力菇能吸左侧扶梯，右侧同格距的扶梯仍在圈外",
		w.ladders[404] == nil and w.ladders[804] == right)
end

do
	local level = H.level({ scene = "NightPool", deck = { "SeaShroom", "Magnetshroom" } })
	level.adventure, level.fertilizer_interval, level.fertilizer_start = true, 70, 1
	local w = require("src.battle.world").new(level)
	w:place_preplant { id = "Magnetshroom", col = 4, row = 2 }
	H.plant(w, "SeaShroom", 5, 3)
	H.check("磁力菇卡叠在海蘑菇上，保留直种水路的性质", w:plant(5, 3, "Magnetshroom")
		and w:plant_at(5, 3).kind == "SeaMagnet" and not w:plant_at(5, 3).on)
	local far = w:place_preplant { id = "MagnetStar", col = 7, row = 5 }
	local bridge = w:place_preplant { id = "SeaMagnet", col = 6, row = 4 }
	w:place_preplant { id = "Pumpkin", col = 6, row = 4 }
	local function links()
		local count = 0
		w:magnet_links(function() count = count + 1 end)
		return count
	end
	H.eq("磁力线跨斜格并穿过南瓜壳，走成一条连通链", links(), 3)
	w:remove_plant(bridge, "shovel")
	H.eq("移除中间磁力株会让两端断开", links(), 1)
	H.check("断开的磁力杨桃仍在场", w:plant_at(7, 5) == far)

	local magnet = w:plant_at(4, 2)
	local outside = H.spawn(w, "BucketZombie", 5)
	local near = H.spawn(w, "DoorZombie", 2)
	outside.x, near.x = magnet.x, magnet.x + w.board.cw * 2
	outside.y = w.board:row_bottom(4)
	w:update_plant_tags(magnet, Rules.plants.Magnetshroom, 1 / 60)
	H.check("磁力菇只吸两行以内的目标，换行途中的位置不改变行差限制",
		near.armor_hp == 0 and outside.armor_hp > 0
		and magnet.magnet_timer == 15)
	outside.x = w.board.right
	local next_target = H.spawn(w, "BucketZombie", 2)
	next_target.x = magnet.x + w.board.cw * 2
	w:update_plant_tags(magnet, Rules.plants.Magnetshroom, 10)
	H.check("消化结束前不再吸第二件", next_target.armor_hp > 0)
	H.check("肥料将磁力菇的剩余消化时间缩短到半秒", w:fertilize(4, 2) and magnet.magnet_timer == 0.5)
	w:update_plant_tags(magnet, Rules.plants.Magnetshroom, 1 / 60)
	H.check("施肥后的半秒内仍在消化", next_target.armor_hp > 0)
	w:update_plant_tags(magnet, Rules.plants.Magnetshroom, 29 / 60)
	H.check("施肥后满半秒可以重新吸取", next_target.armor_hp == 0 and magnet.magnet_timer == 15)
	local sea = w:plant_at(5, 3)
	local sea_def = Rules.plants.SeaMagnet
	for absorbed = 1, 3 do
		local target = H.spawn(w, "BucketZombie", 3)
		target.x = sea.x + w.board.cw
		w:update_plant_tags(sea, sea_def, 1 / 60)
		H.check(("海磁力菇吸取第 %d 件后仍需消化十五秒"):format(absorbed),
			target.armor_hp == 0 and (sea.magnet_digested or 0) == absorbed - 1 and sea.magnet_timer == 15)
		w:update_plant_tags(sea, sea_def, 15)
	end
	H.eq("第三件消化结束才长大", sea.magnet_digested, 3)
	local fourth = H.spawn(w, "BucketZombie", 3)
	fourth.x = sea.x + w.board.cw
	w:update_plant_tags(sea, sea_def, 1 / 60)
	H.check("成年海磁力菇从第四件开始消化十秒", fourth.armor_hp == 0 and sea.magnet_timer == 10)
end

do
	local w = H.world({ scene = "Night", deck = { "Magnetshroom" }, hp_mult = 1.25 })
	local magnet = H.plant(w, "Magnetshroom", 4, 2)
	local def = Rules.plants.Magnetshroom
	local giant = H.spawn(w, "IronGargantuar", 2)
	giant.x = magnet.x + w.board.cw
	w:update_plant_tags(magnet, def, 1 / 60)
	H.check("机械巨人失去头颅时本体降至最大韧性的三分之一", giant.armor_hp == 0
		and not giant.metal and giant.hp == giant.max_hp // 3 and magnet.magnet_timer == 15)

	local injured = H.spawn(w, "IronGargantuar", 2)
	injured.x, injured.hp = giant.x, 300
	w:update_plant_tags(magnet, def, 15)
	H.check("吸走重伤巨人的头颅不会增加本体韧性", not injured.metal and injured.hp == 300)

	local paper = H.spawn(w, "BucketPaper", 2)
	paper.x = giant.x
	local paper_hp = paper.armor2_hp
	local paper_body = paper.hp - paper.armor_hp
	w:update_plant_tags(magnet, def, 15)
	H.check("吸掉铁桶读报的铁桶后保留报纸与本体韧性",
		paper.armor_hp == paper_hp and paper.armor2_hp == paper_hp and paper.hp == paper_hp + paper_body)

	local armed = H.spawn(w, "IronPeaDoorZombie", 2)
	armed.x = giant.x
	local armed_body = armed.hp - armed.armor_hp
	w:update_plant_tags(magnet, def, 15)
	H.check("武装铁桶豌豆先失去铁桶并保留铁门", armed.armor_hp == armed.armor2_hp and armed.armor_hp > 0)
	w:update_plant_tags(magnet, def, 15)
	H.check("第二次吸走铁门且本体韧性不变", armed.armor_hp == 0 and armed.hp == armed_body)

	local pogo = H.spawn(w, "SuperPogoZombie", 2)
	pogo.x = giant.x
	local melon_hp = pogo.armor_hp
	w:update_plant_tags(magnet, def, 15)
	H.check("瓜跳失去弹跳杆并保留西瓜防具",
		melon_hp > 0 and not pogo.metal and pogo.vault_blocked and pogo.armor_hp == melon_hp)
	local clown = H.spawn(w, "SuperJackboxZombie", 2)
	clown.x = giant.x
	local mask_hp = clown.armor_hp
	w:update_plant_tags(magnet, def, 15)
	H.check("小丑王保留面具，已经移除的玩偶匣不会自爆",
		mask_hp > 0 and not clown.metal and clown.armor_hp == mask_hp and not clown.jackbox_rage)
	for _, kind in ipairs({ "BucketNutZombie", "TallNutFootballZombie" }) do
		local nut = H.spawn(w, kind, 2)
		nut.x = giant.x
		w:update_plant_tags(magnet, def, 15)
		H.check(kind .. " 的头部防具被吸走时本体死亡", nut.state == "die" and nut.hp == 0)
	end
end

H.section("流光磁力菇")
do
	for _, recipe in ipairs({ { "Magnetshroom", "Plantern" }, { "Plantern", "Magnetshroom" } }) do
		local level = H.level({ scene = "NightPool", deck = recipe, sun = 150 })
		level.adventure = true
		local w = require("src.battle.world").new(level)
		local base = H.plant(w, recipe[1], 8, 2)
		local ok = w:plant(8, 2, recipe[2])
		local fused = w:plant_at(8, 2)
		H.check("路灯花与磁力菇可双向叠种，按材料卡价扣阳光",
			ok and base._removed and fused.kind == "LaternMagnet" and w.sun == 25)
		H.tick_once(w)
		local cleared = 0
		for _, cloud in ipairs(w.fog) do
			if not cloud.covered then
				cleared = cleared + 1
			end
		end
		H.check("流光磁力菇照亮本格和相邻四格", cleared == 5)
	end
end

do
	local light_cells = { { 4, 1 }, { 5, 1 }, { 6, 1 }, { 4, 2 } }
	local ranges = { 200, 500, 600, 700, 700 }
	local digestion = { 15, 11, 7.5, 5, 5 }
	for light = 0, 4 do
		local w = H.world({ scene = "NightPool", deck = { "LaternMagnet", "Plantern" } })
		local magnet = H.plant(w, "LaternMagnet", 5, 2)
		for i = 1, light do
			w:place_preplant { id = "Plantern", col = light_cells[i][1], row = light_cells[i][2] }
		end
		local radius = ranges[light + 1] / 135
		local outside = H.spawn(w, "BucketZombie", 2)
		local target = H.spawn(w, "BucketZombie", 2)
		local door = H.spawn(w, "DoorZombie", 2)
		local flyer = H.spawn(w, "BalloonZombie", 2)
		local other_row = H.spawn(w, "NormalZombie", 3)
		target.x = magnet.x + w.board.cw * (radius - 0.05)
		outside.x = magnet.x - w.board.cw * (radius + 0.35)
		door.x = target.x + w.board.cw * 0.4
		flyer.x, other_row.x, other_row.y = target.x, target.x, target.y
		w:update_plant_tags(magnet, Rules.plants.LaternMagnet, 1 / 60)
		H.check(("%d 级光照采用对应吸取半径和消化时间"):format(light),
			target.armor_hp == 0 and outside.armor_hp > 0 and magnet.magnet_timer == digestion[light + 1])
		H.check(("%d 级光照仅在二级起对同一行地面目标产生光爆"):format(light),
			door.armor2_hp == Rules.zombies.DoorZombie.armor2
			and door.hp == door.max_hp - (light >= 2 and 200 or 0)
			and flyer.hp == flyer.max_hp and other_row.hp == other_row.max_hp)
	end
end

H.section("铁桶道具")
do
	local Host = require "src.battle.host"
	local w = H.world({ scene = "Roof", deck = { "Pot", "WallNut", "Pumpkin" }, sun = 600 })
	local pot = H.plant(w, "Pot", 4, 2)
	local nut = H.plant(w, "WallNut", 4, 2)
	local shell = H.plant(w, "Pumpkin", 4, 2)
	local zombie = H.spawn(w, "BucketNutZombie", 2)
	zombie.x = w.board:col_center(7)
	local function shoot(amount)
		w.projectiles = { { kind = "pea", row = 2, x = zombie.x - 14, y = zombie.y - 45, dmg = amount } }
		w:update_projectiles(1 / 60)
	end
	shoot(zombie.hp - 90)
	H.check("铁桶坚果剩三分之一韧性时尚未掉桶", zombie.hp == 90 and #w.equipment == 0)
	shoot(10)
	local bucket = w.equipment[1]
	H.check("低于三分之一韧性掉出铁桶", bucket and bucket.kind == "bucket" and zombie.hp == 80)
	shoot(80)
	H.check("该僵尸之后死亡也只掉一次铁桶", #w.equipment == 1 and zombie.state == "die")
	if bucket then
		H.check("铁桶可由一位玩家拾取", Host.apply_cmd(w, { k = "pick_machine_fragment", id = bucket.id, slot = 2 })
			and not Host.apply_cmd(w, { k = "pick_machine_fragment", id = bucket.id, slot = 1 }))
		H.check("点空格不会消耗手上的铁桶",
			not Host.apply_cmd(w, { k = "use_machine_fragment", col = 5, row = 2, slot = 2 })
			and w.held_equipment[2] == bucket)
		local sun = w.sun
		H.check("铁桶可免费融合南瓜内的坚果并保留花盆",
			Host.apply_cmd(w, { k = "use_machine_fragment", col = 4, row = 2, slot = 2 })
			and w:plant_at(4, 2) == shell and shell.on.kind == "IronNut" and shell.on.on == pot
			and nut._removed and #w.equipment == 0 and w.sun == sun)
		local iron_nut = shell.on
		iron_nut.hp = 100
		zombie = H.spawn(w, "BucketNutZombie", 2)
		zombie.x = w.board:col_center(7)
		shoot(zombie.hp)
		local repair_bucket = w.equipment[1]
		H.check("另一只铁桶坚果也独立掉桶", repair_bucket and repair_bucket.kind == "bucket")
		if repair_bucket then
			assert(w:pick_equipment(repair_bucket.id, 2))
			w:update_bowling(8)
			H.check("持桶八秒后仍可修补铁桶坚果一半最大韧性", w:use_equipment(4, 2, 2)
				and iron_nut.hp == 100 + iron_nut.max_hp // 2 and #w.equipment == 0)
		end
	end
end

do
	local w = H.world({ deck = { "CherryBomb" } })
	local cherry = H.plant(w, "CherryBomb", 5, 2)
	local target = H.spawn(w, "BucketNutZombie", 2)
	target.x = cherry.x
	w.projectiles = { { kind = "pea", row = 2, x = target.x - 14, y = target.y - 45, dmg = 800 } }
	w:update_projectiles(1 / 60)
	w:explode(cherry, { explode = 1800 })
	H.check("灰烬击杀铁桶坚果不掉桶", target.state == "die" and #w.equipment == 0)
end

do
	local w = H.world({ scene = "NightPool", deck = { "Magnetshroom", "MagnetBlover", "PeaShooter" } })
	local magnet = H.plant(w, "Magnetshroom", 4, 2)
	local zombie = H.spawn(w, "BucketZombie", 2)
	zombie.x = w.board:col_center(6)
	H.tick_once(w)
	local bucket = w.equipment[1]
	H.check("磁力菇把吸走的铁桶留在植株上供拾取", bucket and bucket.magnet == magnet
		and zombie.armor_hp == 0 and magnet.magnet_timer == 15)
	if bucket then
		local pea = H.plant(w, "PeaShooter", 6, 1)
		H.check("拿下铁桶后，磁力菇的消化计时继续", w:pick_equipment(bucket.id, 1)
			and not magnet.magnet_item and magnet.magnet_timer == 15)
		H.check("磁力菇吸到的铁桶可用于豌豆射手",
			w:use_equipment(6, 1, 1) and pea._removed and w:plant_at(6, 1).kind == "IronPea")
	end
	local wind = H.plant(w, "MagnetBlover", 2, 1)
	local far = H.spawn(w, "BucketZombie", 6)
	far.x = w.board:col_center(9)
	H.tick(w, 0.5)
	local carried = wind.magnet_item
	H.check("磁力三叶草先吸附铁桶", carried and carried.kind == "bucket" and far.armor_hp == 0)
	H.tick(w, 1)
	H.check("磁力三叶草消化完后铁桶落地并开始过期计时",
		carried and not carried.magnet and not wind.magnet_item and carried.life > 7.9)
	H.tick(w, 8)
	H.eq("无人拾取的铁桶在八秒后消失", #w.equipment, 0)
end

H.section("橄榄帽道具")
do
	local level = H.level({ scene = "Roof", deck = { "Pot", "TallNut", "WallNut", "Magnetshroom" }, sun = 650 })
	level.adventure = true
	local w = require("src.battle.world").new(level)
	local pot = H.plant(w, "Pot", 4, 1)
	local tall = H.plant(w, "TallNut", 4, 1)
	w:place_preplant { id = "Pot", col = 5, row = 1 }
	H.plant(w, "WallNut", 5, 1)
	local function hit(zombie, amount)
		zombie.x = w.board:col_center(7)
		w.projectiles = { { kind = "pea", row = zombie.row, x = zombie.x - 14, y = zombie.y - 45, dmg = amount } }
		w:update_projectiles(1 / 60)
	end

	local carrier = H.spawn(w, "TallNutFootballZombie", 2)
	hit(carrier, carrier.armor_hp)
	H.check("击碎橄榄高坚果僵尸的一类防具时尚未掉帽", carrier.armor_hp == 0 and #w.equipment == 0)
	hit(carrier, carrier.hp - 90)
	H.check("橄榄高坚果僵尸剩三分之一韧性时尚未掉帽", carrier.hp == 90 and #w.equipment == 0)
	hit(carrier, 1)
	local helmet = w.equipment[1]
	H.check("橄榄高坚果僵尸低于三分之一韧性时只掉一次帽", helmet and helmet.kind == "helmet" and carrier.hp == 89)
	hit(carrier, 89)
	H.check("橄榄帽掉落后击杀不会再掉一顶", #w.equipment == 1 and carrier.state == "die")
	if helmet then
		assert(w:pick_equipment(helmet.id, 1))
		H.check("普通坚果不能使用橄榄帽，帽子仍在手上",
			not w:use_equipment(5, 1) and w.held_equipment[1] == helmet)
		local sun = w.sun
		H.check("高坚果免费融合橄榄帽并保留花盆",
			w:use_equipment(4, 1) and tall._removed and w:plant_at(4, 1).kind == "TallNutFootball"
			and w:plant_at(4, 1).on == pot and w.sun == sun and #w.equipment == 0)
	end

	local football = H.spawn(w, "FootballZombie", 3)
	hit(football, football.armor_hp)
	H.check("普通橄榄球僵尸破甲后本体存活，场上没有可拾取的帽子",
		football.armor_hp == 0 and football.hp == Rules.zombies.FootballZombie.body and #w.equipment == 0)
	local other_carrier = H.spawn(w, "TallNutFootballZombie", 4)
	hit(other_carrier, other_carrier.hp - 89)
	local repair = w.equipment[1]
	H.check("另一只橄榄高坚果僵尸也会独立掉帽", repair and repair.kind == "helmet")
	if repair and tall._removed then
		local upgraded = w:plant_at(4, 1)
		upgraded.hp = 1
		assert(w:pick_equipment(repair.id, 1))
		H.check("橄榄帽为橄榄高坚果补满韧性",
			w:use_equipment(4, 1) and upgraded.hp == 16000 and #w.equipment == 0)
	end
	for col, recipe in ipairs({ { "GatlingPea", "HelmetGatling" }, { "IronFume", "HelmetFume" } }) do
		w:place_preplant { id = recipe[1], col = col, row = 1 }
		local target = H.spawn(w, "TallNutFootballZombie", col)
		hit(target, target.hp - 89)
		local hat = w.equipment[#w.equipment]
		H.check("橄榄帽可融合 " .. recipe[1], hat and w:pick_equipment(hat.id, 1)
			and w:use_equipment(col, 1) and w:plant_at(col, 1).kind == recipe[2])
	end
end

do
	for _, kind in ipairs({ "FootballZombie", "TallNutFootballZombie" }) do
		local level = H.level({ scene = "Night", deck = { "Magnetshroom" } })
		level.adventure = true
		local w = require("src.battle.world").new(level)
		local magnet = H.plant(w, "Magnetshroom", 4, 2)
		local zombie = H.spawn(w, kind, 2)
		zombie.x = w.board:col_center(6)
		H.tick_once(w)
		local helmet = w.equipment[1]
		H.check("磁力菇可吸取橄榄帽 " .. kind,
			helmet and helmet.kind == "helmet" and helmet.magnet == magnet
			and zombie.armor_hp == 0 and (zombie.state == "die") == (kind == "TallNutFootballZombie"))
	end
end

do
	local level = H.level({ scene = "Night", deck = { "DoomShroom" } })
	level.adventure = true
	local w = require("src.battle.world").new(level)
	local doom = H.plant(w, "DoomShroom", 4, 2)
	local zombie = H.spawn(w, "TallNutFootballZombie", 2)
	zombie.x = doom.x
	w:trigger_instant(doom, Rules.plants.DoomShroom)
	H.check("灰烬击杀橄榄高坚果僵尸不掉帽", zombie.state == "die" and #w.equipment == 0)
end

H.section("磁力三叶草")
do
	for _, recipe in ipairs({ { "Blover", "Magnetshroom" }, { "Magnetshroom", "Blover" } }) do
		local level = H.level({ scene = "NightPool", deck = recipe, sun = 250 })
		level.adventure = true
		local w = require("src.battle.world").new(level)
		local base = H.plant(w, recipe[1], 2, 1)
		local ok = w:plant(2, 1, recipe[2])
		H.check("三叶草和磁力菇支持双向叠种",
			ok and base._removed and w:plant_at(2, 1).kind == "MagnetBlover" and w.sun == 50)
	end
end

do
	local w = H.world({ scene = "NightPool", deck = { "MagnetBlover" } })
	local ally = H.spawn(w, "BucketZombie", 1)
	ally.charmed = true
	local far = H.spawn(w, "BucketZombie", 6)
	local near = H.spawn(w, "BucketZombie", 1)
	far.x, near.x = w.board:col_center(9), w.board:col_center(4)
	local buckets = { far, near }
	for _ = 1, 9 do
		buckets[#buckets + 1] = H.spawn(w, "BucketZombie", 6)
	end
	local balloon = H.spawn(w, "BalloonZombie", 2)
	local iron_balloon = H.spawn(w, "IronBalloonZombie", 5)
	local ground = H.spawn(w, "NormalZombie", 5)
	local plant = H.plant(w, "MagnetBlover", 2, 1)
	H.tick(w, 22 / 60)
	H.check("吹风事件前保持迷雾与敌人的装备", not w.fog.blown_at and far.armor_hp > 0 and balloon.flying)
	H.tick_once(w)
	H.check("第 23 帧吹走普通气球和迷雾，地面僵尸与铁气球保留韧性",
		w.fog.blown_at and balloon.state == "die" and ground.hp == ground.max_hp
		and iron_balloon.flying and iron_balloon.armor_hp == 500)
	H.tick(w, 6 / 60)
	H.check("首件铁器在半秒前仍留在僵尸身上", far.armor_hp > 0)
	H.tick_once(w)
	H.check("半秒时先吸走出场较早的远处敌人铁桶", far.armor_hp == 0 and near.armor_hp > 0
		and ally.armor_hp > 0)
	H.tick(w, 59 / 60)
	H.check("一次消化期间仍可见下一件铁器", near.armor_hp > 0)
	H.tick_once(w)
	H.check("一秒消化结束后再吸下一件", near.armor_hp == 0 and buckets[3].armor_hp > 0)
	H.tick(w, 8)
	H.check("正常寿命内按秒吸取十件，后续铁器留在场上",
		buckets[10].armor_hp == 0 and buckets[11].armor_hp > 0 and not plant._removed)
	H.tick(w, 52 / 60)
	H.check("吹风后未满十秒仍保留植物", w:plant_at(2, 1) == plant)
	H.tick_once(w)
	H.check("吹风后满十秒腾出格子，迷雾仍处于驱散期间",
		not w:plant_at(2, 1) and plant._removed and w.fog.offset == 10 and buckets[11].armor_hp > 0)
end

H.section("小丑王和铁桶坚果气球")
do
	local w = H.world({ scene = "Night", speed_mult = 0 })
	local clown = H.spawn(w, "JackboxZombie", 2)
	clown.jackbox_timer = 2 / 60
	H.tick_once(w)
	H.near("动画速度为零时不推进开箱倒计时", clown.jackbox_timer, 2 / 60)
	w.level.speed_mult = 1
	clown.slow_timer, clown.bite_speed = 5, 1.3
	H.tick_once(w)
	H.check("寒冷减速时倒计时仍按实际时间推进", clown.state == "walk" and clown.jackbox_timer > 0)
	H.tick_once(w)
	H.check("寒冷减速时仍在第 2 帧开箱", clown.state == "pop")
	H.tick(w, 99 / 60)
	H.check("寒冷使开箱动作减半，第 99 帧仍在开箱", clown.state == "pop")
	H.tick_once(w)
	H.check("寒冷下个体速率 1.3 的普通玩偶匣在开箱第 100 帧爆炸", clown.state == "die")
end
do
	local w = H.world({ scene = "Night", deck = { "WallNut" } })
	local nut = H.plant(w, "WallNut", 5, 2)
	local clown = H.spawn(w, "SuperJackboxZombie", 2)
	clown.x, clown.jackbox_timer = nut.x + w.board.cw, 1 / 60
	clown.bite_speed = 1.3
	H.tick_once(w)
	H.tick(w, 49 / 60)
	H.check("速率 1.3 的小丑王开箱第 49 帧仍未自爆", clown.state == "pop" and not nut._removed)
	H.tick_once(w)
	H.check("小丑王的自然爆炸摧毁植物，自身存活并进入狂暴",
		not w:plant_at(5, 2) and not clown.metal and clown.jackbox_rage and clown.state ~= "die")
	local x = clown.x
	H.tick_once(w)
	H.near("自然爆炸后初始个体速率翻倍", (x - clown.x) / w.board.cw * 60, 0.296296274 * 1.3 * 2, 1e-6)
	local next_nut = w:place_preplant { id = "WallNut", col = 5, row = 2 }
	clown.x = next_nut.x + 16
	H.tick(w, 10 / 60)
	H.check("狂暴小丑王啃咬时前 10 帧不扣韧性", next_nut.hp == next_nut.max_hp)
	H.tick_once(w)
	H.check("狂暴小丑王第 11 帧啃咬，单口仍为 50", next_nut.hp == next_nut.max_hp - 50)
	local late = H.spawn(w, "SuperJackboxZombie", 1)
	late.jackbox_timer = 1
	w.rng = function(n) return n end
	w.projectiles[1] = { kind = "pea", row = 1, x = late.x - 14, y = late.y - 45, dmg = late.hp }
	w:update_projectiles(1 / 60)
	local child = w.zombies[#w.zombies]
	H.check("持匣小丑王亡语生成同位置同阵营的普通玩偶匣", late.state == "die"
		and child.kind == "JackboxZombie" and child.row == late.row and child.x == late.x
		and child.charmed == late.charmed)
	H.near("亡语生成的普通玩偶匣重新抽取 4.40 至 7.54 秒的计时", child.jackbox_timer, 7.54, 1e-6)
end
do
	local w = H.world({ scene = "Night" })
	local early = H.spawn(w, "SuperJackboxZombie", 1)
	w.rng = function(n) return n end
	w.projectiles[1] = { kind = "pea", row = 1, x = early.x - 14, y = early.y - 45, dmg = early.hp }
	w:update_projectiles(1 / 60)
	H.check("亡语要求抽值严格大于剩余时间，开局同值不触发", early.state == "die" and #w.zombies == 1)

	local swept = H.spawn(w, "SuperJackboxZombie", 2)
	swept.jackbox_timer = 1
	local mower = w.mowers[2]
	mower.x, mower.active = swept.x, true
	w:update_mowers(1 / 60)
	H.check("小丑王被割草机清除时没有亡语", swept.state == "die" and #w.zombies == 2)

	local disarmed = H.spawn(w, "SuperJackboxZombie", 3)
	disarmed.jackbox_timer, disarmed.metal = 1, false
	w.projectiles[1] = { kind = "pea", row = 3, x = disarmed.x - 14, y = disarmed.y - 45, dmg = disarmed.hp }
	w:update_projectiles(1 / 60)
	H.check("丢失盒子的小丑王正常受击死亡也没有亡语", disarmed.state == "die" and #w.zombies == 3)
end
do
	local w = H.world({ scene = "Night", deck = { "Blover", "Magnetshroom" } })
	local iron = H.spawn(w, "IronBalloonZombie", 2)
	iron.x = w.board:col_center(7)
	H.plant(w, "Blover", 2, 2)
	H.tick(w, 1.05)
	H.check("铁气球免疫三叶草并保持空中防具", iron.flying and iron.armor_hp == 500 and iron.hp == 770)
	local magnet = H.plant(w, "Magnetshroom", 5, 2)
	w:update_plant_tags(magnet, Rules.plants.Magnetshroom, 1 / 60)
	H.check("磁力菇无法吸走还在飞行的铁气球", iron.armor_hp == 500 and magnet.magnet_timer == 0)
	w.projectiles[1] = { kind = "cactus", row = 2, x = iron.x - 14, y = iron.y - 45, dmg = 40,
		magnetic = true, air_target = true }
	w:update_projectiles(1 / 60)
	H.check("磁力尖刺击落铁气球，陆路换成 2200 韧性防具", not iron.flying and iron.armor_hp == 2200
		and iron.hp == 2470)
	w:update_plant_tags(magnet, Rules.plants.Magnetshroom, 1 / 60)
	H.check("磁力菇吸走落地防具时铁桶坚果气球死亡", iron.state == "die")
end
do
	local w = H.world({ scene = "NightPool" })
	local iron = H.spawn(w, "IronBalloonZombie", 4)
	w.projectiles[1] = { kind = "cactus", row = 4, x = iron.x - 14, y = iron.y - 45, dmg = 500,
		air_target = true }
	w:update_projectiles(1 / 60)
	H.check("铁桶坚果气球坠入水路时溺亡", not iron.flying and iron.state == "die" and iron.armor_hp == 0)
end

do
	local w = H.world({ scene = "River", hp_mult = 2 })
	local water = H.spawn(w, "IronBalloonZombie", 1)
	water.x = w.board:col_center(5)
	w.projectiles[1] = { kind = "cactus", row = 1, x = water.x - 14, y = water.y - 45,
		dmg = 2000, air_target = true }
	w:update_projectiles(1 / 60)
	H.check("铁桶坚果气球在混合地形按当前落点水格溺亡",
		water.state == "die" and not water.flying and not water.balloon_fall_left)

	local land = H.spawn(w, "IronBalloonZombie", 1)
	land.x = w.board:col_center(7)
	land.bite_speed = 1
	w.projectiles[1] = { kind = "cactus", row = 1, x = land.x - 14, y = land.y - 45,
		dmg = 2000, air_target = true }
	w:update_projectiles(1 / 60)
	H.check("落地防具固定换成 2200，空中溢出伤害保留本体韧性",
		land.state == "walk" and not land.flying
		and land.armor_hp == 2200 and land.hp == 2740 and land.max_hp == 2740)
	local x = land.x
	H.tick(w, 75 / 60)
	H.check("铁桶坚果气球在第 75 帧仍处于换甲后的坠落阶段", land.x == x and land.balloon_fall_left)
	H.tick_once(w)
	H.check("铁桶坚果气球在第 76 帧结束坠落", land.x == x and not land.balloon_fall_left)
	H.tick_once(w)
	H.near("铁桶坚果气球在坠落结束后开始地面移动", x - land.x, w.board.cw * 0.099173568 / 60)
end

do
	local w = H.world({ scene = "NightPool", deck = { "MagnetCactus" } })
	H.plant(w, "MagnetCactus", 3, 2)
	local ground = H.spawn(w, "NormalZombie", 2)
	local flying = H.spawn(w, "IronBalloonZombie", 2)
	ground.x, flying.x = w.board:col_center(6), w.board:col_center(8)
	for _ = 1, 240 do
		H.tick_once(w)
		if not flying.flying then break end
	end
	H.check("种下的磁力仙人掌越过地面僵尸优先击落铁桶坚果气球",
		ground.hp == ground.max_hp and not flying.flying and flying.hp == 2470 and flying.armor_hp == 2200)
end

H.section("屋顶花盆")
do
	local level = H.level({ scene = "Roof", deck = { "Pot", "PeaShooter", "Pumpkin", "Caltrop" } })
	level.roof_rules = true
	local w = require("src.battle.world").new(level)
	local board = w.board
	for row = 1, board.rows do
		for col = 1, board.cols do
			local x = board:col_center(col)
			local y = board:screen_y(x, board:row_bottom(row) - board.ch / 2)
			local picked_col, picked_row = board:screen_cell_at(x, y)
			assert(col == picked_col and row == picked_row)
		end
	end
	H.check("屋顶斜坡五列连续上升并在第六列进入平面",
		board:slope_offset(board:col_center(1)) > board:slope_offset(board:col_center(5))
		and board:slope_offset(board:col_center(5)) > 0 and board:slope_offset(board:col_center(6)) == 0)
	H.check("裸屋瓦拒绝地面植物和地刺，但允许花盆",
		not w:can_plant(2, 3, "PeaShooter") and not w:can_plant(2, 3, "Caltrop") and w:can_plant(2, 3, "Pot"))
	local pot = H.plant(w, "Pot", 2, 3)
	H.check("花盆仍不能承托地刺", not w:can_plant(2, 3, "Caltrop"))
	local pea = H.plant(w, "PeaShooter", 2, 3)
	H.check("手套不能绕过屋顶承托规则", not w:can_move_plant(2, 3, 3, 3))
	local shell = H.plant(w, "Pumpkin", 2, 3)
	H.check("南瓜、射手和花盆在同一格正确叠层", shell.on == pea and pea.on == pot)
	w:remove_plant(pot, "zombie_damage")
	H.check("底部花盆被毁后，上层射手和南瓜一起移除", not w:plant_at(2, 3) and #w.plants == 0)
end

do
	local w = H.world({ scene = "Roof", deck = { "Cabbagepult" } })
	local plant = H.plant(w, "Cabbagepult", 2, 3)
	local walker = H.spawn(w, "NormalZombie", 3)
	walker.x = w.board:col_center(8)
	w:update_zombies(1 / 60)
	w:fire_projectile(plant, Rules.plants.Cabbagepult)
	local shot = w.projectiles[1]
	local predicted_x = shot.arc_target.x
	local aim_x = w:lob_body_box(walker)
	H.check("远距离卷心菜以 1.5 秒预判移动目标的落点",
		shot.travel == 1.5 and predicted_x < aim_x)
	walker.x = w.board:col_center(9)
	local door = H.spawn(w, "DoorZombie", 3)
	door.x = predicted_x - w.board.cw * 0.4
	local adjacent = H.spawn(w, "NormalZombie", 4)
	adjacent.x = predicted_x
	local armor = door.armor2_hp
	for _ = 1, 45 do w:update_projectiles(1 / 60) end
	H.check("远距投掷在弹道中段尚未碰到铁门",
		#w.projectiles == 1 and door.hp == door.max_hp and door.armor2_hp == armor)
	for _ = 46, 90 do w:update_projectiles(1 / 60) end
	H.check("卷心菜接触途中进入本行的铁门后结算本体伤害",
		shot.progress < 1 and #w.projectiles == 0 and door.hp == door.max_hp - 40 and door.armor2_hp == armor
		and walker.hp == walker.max_hp and adjacent.hp == adjacent.max_hp)
end

do
	local w = H.world({ scene = "Roof", deck = { "Cabbagepult" } })
	local plant = H.plant(w, "Cabbagepult", 5, 3)
	local target = H.spawn(w, "NormalZombie", 3)
	target.x, target.freeze_timer = plant.x + w.board.cw * 0.7, 1
	w:fire_projectile(plant, Rules.plants.Cabbagepult)
	local shot = w.projectiles[1]
	w:update_projectiles(1 / 60)
	H.check("近身卷心菜按 0.1 秒计算飞行速度，尚未接触时不扣韧性",
		shot.travel == 0.1 and #w.projectiles == 1 and target.hp == target.max_hp)
	for _ = 2, 6 do w:update_projectiles(1 / 60) end
	H.check("近身弹接触后提前结算", shot.progress < 1 and #w.projectiles == 0 and target.hp == target.max_hp - 40)
end

do
	local w = H.world({ scene = "Roof", deck = { "Cabbagepult" } })
	local cabbage = H.plant(w, "Cabbagepult", 2, 3)
	local target = H.spawn(w, "NormalZombie", 3)
	target.x, target.freeze_timer = w.board:col_center(8), 3
	cabbage.timer = 0
	H.tick_once(w)
	H.check("卷心菜进入投掷动画时还没有离膛", cabbage.anim == "shoot" and #w.projectiles == 0)
	H.tick(w, 18 / 60)
	H.check("投掷动画第十九帧之前保持持球", #w.projectiles == 0)
	target.x = w.board:col_center(9)
	H.tick_once(w)
	local shot = w.projectiles[1]
	H.check("第十九帧按出手时的目标位置发射", shot and shot.kind == "cabbage"
		and shot.arc_target.x == w:lob_body_box(target) and cabbage.anim == "shoot")
end

do
	local w = H.world { scene = "Day", deck = { "Cabbagepult" } }
	w.plant_shoot_rng = function() return 601 end
	w.rng = function() return 1001 end
	local cabbage = H.plant(w, "Cabbagepult", 3, 3)
	local interval = Rules.plants.Cabbagepult.interval
	H.near("投手初次扫描最多等一个攻击间隔的 80%", cabbage.timer, interval * 0.8)
	cabbage.timer = 1 / 60
	H.tick_once(w)
	H.eq("计时正好到零时仍未扫描", cabbage.timer, 0)
	H.tick_once(w)
	H.near("空场扫描也按 105% 攻击间隔重置计时", cabbage.timer, interval * 1.05)
	H.check("空场扫描结束后保持待机", cabbage.anim == "idle" and not cabbage.lob_shot_at)
end

do
	local samples = {
		{ plant = "Cabbagepult", shot = "cabbage", release = 19, x = -0.1617, y = 1.2408 },
		{ plant = "Melonpult", shot = "melon", release = 20, x = 0.2013, y = 1.6071 },
		{ plant = "Cornpult", shot = "kernel", release = 20, x = 0.2211, y = 1.6401, roll = 2 },
		{ plant = "Cornpult", shot = "butter", release = 20, x = 0.2211, y = 1.6401, roll = 1 },
	}
	for _, sample in ipairs(samples) do
		local w = H.world { scene = "Roof", deck = { sample.plant } }
		local board = w.board
		local plant = H.plant(w, sample.plant, 3, 3)
		local target = H.spawn(w, "NormalZombie", 3)
		target.x, target.freeze_timer = board:col_center(8), 3
		if sample.roll then w.rng = function(n) return n == 1001 and 501 or sample.roll end end
		plant.timer = 0
		H.tick_once(w)
		H.tick(w, (sample.release - 1) / 60)
		H.eq(sample.shot .. " 在动画事件前保持持弹", #w.projectiles, 0)
		H.tick_once(w)
		local shot = assert(w.projectiles[1])
		H.eq(sample.shot .. " 随动画事件离手", shot.kind, sample.shot)
		H.near(sample.shot .. " 从预制体挂点的横坐标离手", (shot.x - plant.x) * 1.35 / board.cw, sample.x)
		local height = board:physics_y(plant.x, plant.y) - board:physics_y(shot.x, shot.y)
		H.near(sample.shot .. " 的挂点高度以植株所在坡面为基准", height * board:unity_row_height() / board.ch, sample.y)
	end

	local w = H.world { scene = "Day", deck = { "Cabbagepult" } }
	local cabbage = H.plant(w, "Cabbagepult", 3, 3)
	local target = H.spawn(w, "NormalZombie", 3)
	target.x, target.freeze_timer = cabbage.x + w.board.cw, 1
	assert(w:fire_projectile(cabbage, Rules.plants.Cabbagepult))
	H.eq("目标相隔一格时，从卷心菜挂点量距仍用标准飞行时间", w.projectiles[1].travel, 1.5)
end

H.section("跳跳和大蒜")
do
	local w = H.world({ scene = "Night", deck = { "WallNut", "TallNut", "Magnetshroom", "IceShroom" } })
	local first = H.plant(w, "WallNut", 8, 2)
	local second = w:place_preplant { id = "WallNut", col = 6, row = 2 }
	local tall = H.plant(w, "TallNut", 4, 2)
	w.zombie_bite_rng = function() return 201 end
	local pogo = H.spawn(w, "PogoZombie", 2)
	local dt = 1 / 60
	pogo.x, pogo.pogo_speed = first.x + w.board.cw / 1.35, 1.25
	local start_x = pogo.x
	for _ = 1, 47 do w:update_zombies(dt) end
	H.check("持杆跳跳遇普通坚果先停在前方，等待落地", pogo.x == start_x and pogo.pogo_paused
		and pogo.pogo_wait == 2 and first.hp == first.max_hp)
	w:update_zombies(dt)
	H.check("小跳速率 1.25 时第 48 步落地，仅准备起跳",
		pogo.x == start_x and pogo.pogo_paused and pogo.pogo_wait == 1)
	for _ = 49, 95 do w:update_zombies(dt) end
	H.eq("第二次落地前仍停在原地", pogo.x, start_x)
	w:update_zombies(dt)
	local step = 1.7 * 1.2 * w.board.cw / 1.35 * dt
	H.check("再次落地后以越障速度恢复横移", not pogo.pogo_paused
		and math.abs(pogo.x - (start_x - step)) < 1e-6)
	for _ = 1, 540 do
		w:update_zombies(1 / 60)
		if not pogo.metal then break end
	end
	local blocked_x = tall.x + w.board.cw * (0.5 / 1.35)
	H.check("两道普通坚果均被跳过，高坚果断杆时从右侧落地且无啃咬伤害",
		math.abs(pogo.x - blocked_x) < 1e-6 and not pogo.metal and pogo.vault_blocked
		and first.hp == first.max_hp and second.hp == second.max_hp and tall.hp == tall.max_hp)
	for _ = 1, 180 do w:update_zombies(dt) end
	H.check("断杆后贴近高坚果并恢复啃咬", tall.hp < tall.max_hp and pogo.state == "attack")
	local magnet = H.plant(w, "Magnetshroom", 6, 4)
	local armed = H.spawn(w, "PogoZombie", 4)
	armed.x = magnet.x + 10
	w:update_zombies(dt)
	H.check("跳跳僵尸遇到磁力菇也先停顿", armed.pogo_paused)
	w:update_plant_tags(magnet, Rules.plants.Magnetshroom, dt)
	H.check("磁力菇能在停顿期间吸走跳杆并保留本体韧性",
		not armed.metal and armed.vault_blocked and armed.hp == 720 and not armed.pogo_paused)
	local untouched = H.spawn(w, "PogoZombie", 1)
	local wounded = H.spawn(w, "PogoZombie", 5)
	local function hit_wounded(damage)
		w:hit_lob_landing({ kind = "cabbage", dmg = damage, x = wounded.x, y = wounded.y }, wounded)
	end
	hit_wounded(480)
	H.check("剩三分之一韧性时仍保留跳杆", wounded.hp == 240 and wounded.metal)
	hit_wounded(1)
	H.check("本体低于三分之一韧性后断杆", wounded.hp == 239 and not wounded.metal and wounded.pogo_headless)
	local ice = H.plant(w, "IceShroom", 4, 3)
	w:trigger_instant(ice, Rules.plants.IceShroom)
	H.check("寒冰菇冻结有头无杆者，持杆和掉头者仅受 15 秒寒冷", armed.freeze_timer == 4
		and untouched.metal and untouched.freeze_timer == 0 and untouched.slow_timer == 15
		and wounded.freeze_timer == 0 and wounded.slow_timer == 15)
end
do
	local w = H.world({ scene = "Roof", deck = { "Garlic" } })
	local garlic = H.plant(w, "Garlic", 5, 1)
	local z = H.spawn(w, "NormalZombie", 1)
	z.x = garlic.x + 10
	z.bite_speed = 1
	local x, y = z.x, z.y
	for _ = 1, 19 do w:update_zombies(1 / 60) end
	H.check("第一次啃咬前大蒜满韧性且未触发换行", garlic.hp == garlic.max_hp and not z.garlic_wait)
	w:update_zombies(1 / 60)
	H.check("第一次啃大蒜扣 15 韧性并停步", garlic.hp == garlic.max_hp - 15 and z.garlic_wait == 1)
	for _ = 1, 59 do w:update_zombies(1 / 60) end
	H.check("啃大蒜后一秒内保持原行原位",
		z.row == 1 and z.x == x and z.y == y and garlic.hp == garlic.max_hp - 15)
	w:update_zombies(1 / 60)
	H.check("满一秒后边行只向唯一相邻行改道",
		z.row == 2 and z.y == y and not z.garlic_wait and z.garlic_shift)
	w:update_zombies(1 / 60)
	w:step_zombie_physics(0.02)
	H.check("改道后向前移动，同时逐帧贴近新行",
		z.x < x and z.y > y and z.y < w.board:row_bottom(2))
	for _ = 1, 600 do w:update_zombies(1 / 60) end
	H.check("走稳后回到新行底高度，蒜只受到一次啃咬",
		z.y == w.board:row_bottom(2) and garlic.hp == garlic.max_hp - 15)
end
do
	local w = H.world({ scene = "Roof", pre = {
		{ id = "GarlicPot", col = 5, row = 2 }, { id = "Garlic", col = 5, row = 2 },
	} })
	local garlic = assert(w:plant_at(5, 2))
	local z = H.spawn(w, "ConeZombie", 2)
	z.x = garlic.x + 10
	z.bite_speed = 1
	w.rng = function() error("同时有两条陆路时，大蒜盆直接引向中央") end
	for _ = 1, 80 do w:update_zombies(1 / 60) end
	H.check("大蒜盆上只扣 10 韧性并优先改道向中央",
		garlic.hp == garlic.max_hp - 10 and z.row == 3 and z.garlic_shift)
end
do
	local w = H.world({ scene = "Roof", deck = { "Garlic" } })
	local garlic = H.plant(w, "Garlic", 5, 1)
	local dying = H.spawn(w, "NormalZombie", 1)
	dying.x = garlic.x + 10
	w:damage_lob_target({ kind = "cabbage", dmg = 181 }, dying)
	H.tick(w, 1.1)
	H.check("濒死僵尸接触大蒜时不扣大蒜韧性也不改道",
		dying.headless and dying.state == "attack" and dying.row == 1
		and not dying.garlic_wait and garlic.hp == garlic.max_hp)
end

H.section("升级")
do
	local Adventure = require "src.modes.adventure"
	local World = require "src.battle.world"
	local plan = assert(Adventure.plan(26, 25, { 29, 45, 47, 51 }))
	local assets = table.concat(Adventure.assets(plan).usePlant, ",")
	H.check("冒险资源清单覆盖卡牌、叠种和施肥能得到的地刺外观",
		assets:find("IceCaltrop", 1, true) and assets:find("JalaSpike", 1, true)
		and assets:find("FireSpikeRock", 1, true))
	local fertilizer_plan = assert(Adventure.plan(25, 24, { 45, 47 }))
	H.check("未解锁地刺王卡时也提前装载可施肥融合的火焰地刺王",
		table.concat(Adventure.assets(fertilizer_plan).usePlant, ","):find("FireSpikeRock", 1, true))
	local ice_plan = assert(Adventure.plan(25, 24, { 29, 47 }))
	H.check("第 25 关可通过肥料得到寒冰地刺王", table.concat(Adventure.assets(ice_plan).usePlant, ",")
		:find("IceSpikeRock", 1, true))

	for _, bottom in ipairs({ "Caltrop", "IceShroom" }) do
		local w = World.new(plan)
		local base = w:place_preplant { id = bottom, col = 5, row = 2 }
		local material = bottom == "Caltrop" and "IceShroom" or "Caltrop"
		local price = material == "IceShroom" and 150 or 100
		H.check(bottom .. " 可作为寒冰地刺的底座", w:plant(5, 2, material))
		H.check("融合消耗底座和所用卡的阳光，寒冰地刺保留原格",
			base._removed and w:plant_at(5, 2).kind == "IceCaltrop" and w.sun == plan.sun - price)
	end
	for _, sample in ipairs({
		{ base = "SpikeRock", card = "Jalapeno", result = "FireSpikeRock" },
		{ base = "JalaSpike", card = "SpikeRock", result = "FireSpikeRock" },
		{ base = "JalaSpike", fertilizer = true, result = "FireSpikeRock" },
		{ base = "SpikeRock", card = "IceShroom", result = "IceSpikeRock", price = 150 },
		{ base = "IceCaltrop", card = "SpikeRock", result = "IceSpikeRock" },
		{ base = "IceCaltrop", fertilizer = true, result = "IceSpikeRock" },
	}) do
		local w = World.new(plan)
		w.wave_clock.countdown = 3600
		H.tick(w, sample.card and w:cooldown_left(sample.card) or 0)
		local sun = w.sun
		local base = w:place_preplant { id = sample.base, col = 5, row = 2 }
		w.fertilizer_stock = 1
		local price = sample.price or sample.card and Rules.plants[sample.card].cost or 0
		local ok
		if sample.fertilizer then
			ok = w:fertilize(5, 2)
		else
			ok = w:plant(5, 2, sample.card)
		end
		H.check(sample.result .. " 可经 " .. sample.base .. " 和 " .. (sample.card or "肥料") .. " 生成",
			ok and base._removed and w:plant_at(5, 2).kind == sample.result
			and w.sun == sun - price and w.fertilizer_stock == (sample.fertilizer and 0 or 1))
	end
end

do
	local Adventure = require "src.modes.adventure"
	local World = require "src.battle.world"
	local picks = {}
	for i, card in ipairs(Adventure.cards(33, 34)) do
		if card.kind == "Caltrop" or card.kind == "Pumpkin" and not card.secondary then
			picks[#picks + 1] = i
		end
	end
	local plan = assert(Adventure.plan(34, 33, picks))
	local assets = table.concat(Adventure.assets(plan).usePlant, ",")
	H.check("从第 34 关起可选齐地刺南瓜的两张材料卡", assets:find("CaltropPumpkin", 1, true))
	local w = World.new(plan)
	w.sun = 1000
	H.check("可在地刺上种南瓜外壳", w:plant(5, 2, "Caltrop") and w:plant(5, 2, "Pumpkin"))
	local ordinary_shell = assert(w:plant_at(5, 2))
	local core = ordinary_shell.on
	H.check("副卡将普通南瓜变成地刺南瓜并保留内层地刺", w:plant(5, 2, "Caltrop", 2)
		and ordinary_shell._removed and w:plant_at(5, 2).kind == "CaltropPumpkin" and w:plant_at(5, 2).on == core
		and w.sun == 575)
	local shell = w:plant_at(5, 2)
	w.fertilizer_stock = 1
	H.check("隔着地刺南瓜也能用肥料升级内层地刺", w:fertilize(5, 2)
		and w:plant_at(5, 2) == shell and shell.on.kind == "SpikeRock" and shell.on.occupant == shell
		and w.fertilizer_stock == 0)
	w.cooldowns[3] = 0
	shell.hp = 2667
	H.check("外壳受损不足三分之一时拒绝南瓜修补", not w:can_plant(5, 2, "Pumpkin"))
	shell.hp = 2666
	H.check("外壳受损超过三分之一时可用南瓜原位修满", w:plant(5, 2, "Pumpkin")
		and w:plant_at(5, 2) == shell and shell.hp == 4000 and w.sun == 450)
	local reserved = assert(w:place_preplant { id = "CaltropPumpkin", col = 6, row = 2 })
	w:place_preplant { id = "Caltrop", col = 7, row = 2 }
	H.check("手套可把地刺移进闲置外壳并保留两层和韧性", w:move_plant(7, 2, 6, 2)
		and not w:plant_at(7, 2) and w:plant_at(6, 2) == reserved and reserved.on.kind == "Caltrop"
		and reserved.on.occupant == reserved and reserved.hp == reserved.max_hp)
end

for _, sample in ipairs({ { "NightPool", 3, "LilyPad" }, { "Roof", 2, "Pot" } }) do
	local scene, row, carrier = table.unpack(sample)
	local level = H.level { scene = scene, deck = { carrier, "SunFlower", "Pumpkin", "Caltrop" } }
	level.adventure, level.roof_rules = true, scene == "Roof"
	local w = require("src.battle.world").new(level)
	local base = H.plant(w, carrier, 4, row)
	local flower = H.plant(w, "SunFlower", 4, row)
	H.check(scene .. " 的承托格禁止直接种地刺", not w:can_plant(4, row, "Caltrop"))
	H.plant(w, "Pumpkin", 4, row)
	H.check(scene .. " 的南瓜能融合地刺南瓜，内层和底座都留在原格", w:plant(4, row, "Caltrop")
		and w:plant_at(4, row).kind == "CaltropPumpkin" and w:plant_at(4, row).on == flower
		and flower.on == base and base.occupant == flower)
end

do
	local level = H.level({ scene = "Day", deck = { "Caltrop", "SpikeRock" } })
	level.card_slots = { { kind = "Caltrop", cost = 100 }, { kind = "SpikeRock", cost = 125 } }
	level.fertilizer_interval, level.fertilizer_start = 70, 1
	local w = require("src.battle.world").new(level)
	H.check("冒险地刺王不能种在裸地", not w:can_plant(5, 2, "SpikeRock", false, 2))
	H.check("卡片可以升级地刺", w:plant(5, 2, "Caltrop", 1) and w:plant(5, 2, "SpikeRock", 2))
	local spikes = assert(w:plant_at(5, 2))
	local walker = H.spawn(w, "NormalZombie", 2)
	walker.x = spikes.x + 5
	H.tick(w, 1.6)
	H.check("普通僵尸走过地刺王，受到地刺伤害", walker.state == "walk"
		and walker.max_hp - walker.hp == 40 and spikes.hp == 450)
	walker.x = w.board:col_center(2)
	H.tick(w, 0.2)
	local car = H.spawn(w, "DriverZombie", 2)
	car.x = spikes.x + 5
	H.tick_once(w)
	H.tick(w, 17 / 60)
	H.check("地刺王炸毁雪橇车后韧性减少 50", car.state == "die" and spikes.hp == 400)
	w:place_preplant({ id = "Caltrop", col = 5, row = 4 })
	H.check("肥料把地刺原位升为地刺王", w:fertilize(5, 4)
		and w:plant_at(5, 4).kind == "SpikeRock" and w.fertilizer_stock == 0)
end

do
	local w = H.world({
		scene = "Day",
		deck = { "SunFlower", "TwinFlower", "WallNut", "TallNut" },
	})
	local base = H.plant(w, "SunFlower", 2, 1)
	base.hp = 10
	H.check("向日葵可升级双子", w:can_plant(2, 1, "TwinFlower") == true)
	H.check("升级落格", w:plant(2, 1, "TwinFlower") == true)
	local up = w:plant_at(2, 1)
	H.eq("格上换成新植物", up.kind, "TwinFlower")
	H.eq("等级重置血量", up.hp, Rules.plants.TwinFlower.hp)
	H.eq("旧植物已移除", #w.plants, 1)
	H.check("发出 upgrade 事件", (function()
		for _, ev in ipairs(w.events) do
			if ev.type == "upgrade" and ev.from == "SunFlower" and ev.to == "TwinFlower" then
				return true
			end
		end
		return false
	end)())
	H.check("升级不适用错误组合", w:can_plant(2, 1, "GatlingPea") == false)

	local nut = H.plant(w, "WallNut", 3, 1)
	nut.hp = 5
	H.check("坚果升级高坚果", w:plant(3, 1, "TallNut") == true)
	H.eq("高坚果满血", w:plant_at(3, 1).hp, Rules.plants.TallNut.hp)
end

H.section("两格植物")
do
	local w = H.world({ scene = "Day", deck = { "CobCannon", "SunFlower", "PeaShooter" } })
	H.check("加农炮需要两格", w:can_plant(5, 2, "CobCannon") == true)
	H.check("加农炮落格", w:plant(5, 2, "CobCannon") == true)
	local cannon = w:plant_at(5, 2)
	H.check("锚点格有植物", cannon ~= nil)
	H.check("相邻格也被占用", w:plant_at(6, 2) == cannon)
	H.eq("场上只算一株", #w.plants, 1)
	H.check("另一格不能再种", w:can_plant(6, 2, "SunFlower") == false)
	H.check("两格植物不能移动", w:can_move_plant(5, 2, 8, 2) == false)
	H.check("从相邻格也能铲", Host.apply_cmd(w, { k = "shovel", col = 6, row = 2 }) == true)
	H.check("铲后两格都空", w:plant_at(5, 2) == nil and w:plant_at(6, 2) == nil)
end

do
	local w = H.world({ scene = "Day", deck = { "CobCannon", "PeaShooter" } })
	H.plant(w, "PeaShooter", 6, 2)
	H.check("右侧被占时占左边", w:can_plant(5, 2, "CobCannon") == true)
	H.check("左侧落格", w:plant(5, 2, "CobCannon") == true)
	H.check("两格连在一起", w:plant_at(4, 2) == w:plant_at(5, 2))
end

do
	local w = H.world({ scene = "Day", deck = { "CobCannon", "PeaShooter", "WallNut" } })
	H.plant(w, "PeaShooter", 4, 2)
	H.plant(w, "WallNut", 6, 2)
	H.check("两侧都占时拒绝", w:can_plant(5, 2, "CobCannon") == false)
end

H.section("铁门道具")
do
	local w = H.world({ scene = "NightPool", deck = { "MagnetBlover", "WallNut" } })
	local wind = H.plant(w, "MagnetBlover", 2, 1)
	local armed = H.spawn(w, "IronPeaDoorZombie", 6)
	armed.x = w.board:col_center(8)
	local body = armed.hp - armed.armor_hp
	H.tick(w, 0.5)
	H.check("磁力三叶草先吸走武装铁桶豌豆的铁桶", wind.magnet_item and wind.magnet_item.kind == "bucket"
		and armed.armor_hp == armed.armor2_hp and armed.armor2_hp > 0)
	H.tick(w, 1)
	local door = wind.magnet_item
	H.check("接着单独吸走铁门并保留同一只僵尸的本体",
		door and door.kind == "door" and armed.armor2_hp == 0 and armed.hp == body)
	H.tick(w, 1)
	H.check("磁力三叶草释放铁门后可拾取", door and not door.magnet and w:pick_equipment(door.id, 1))
	H.plant(w, "WallNut", 5, 2)
	H.check("铁门无法把普通坚果融合为铁桶坚果", door and not w:use_equipment(5, 2, 1)
		and w.held_equipment[1] == door and w:plant_at(5, 2).kind == "WallNut")
	local nut = w:place_preplant { id = "IronNut", col = 5, row = 1 }
	nut.hp = 300
	H.check("铁门作为修补道具回复 500 韧性", w:use_equipment(5, 1, 1) and not w.held_equipment[1]
		and nut.hp == 800)
end

do
	local w = H.world({ scene = "Roof" })
	local zombie = H.spawn(w, "DoorZombie", 2)
	zombie.x = w.board:col_center(5)
	w.projectiles = { { kind = "pea", row = 2, x = zombie.x - 14, y = zombie.y - 45, dmg = zombie.armor2_hp } }
	w:update_projectiles(1 / 60)
	H.check("直接打碎铁门只解除护甲，不生成拾取道具",
		zombie.armor2_hp == 0 and zombie.hp == 270 and #w.equipment == 0)
end

H.section("屋顶僵尸与防御")
do
	local Rules = require "src.battle.rules"
	local w = H.world({ scene = "Roof" })
	local function ladder_at(col, row)
		local plant = w:place_preplant { id = "WallNut", col = col, row = row }
		w.ladders[col * 100 + row] = plant
		return plant
	end
	local nut = ladder_at(5, 2)
	local second_nut = ladder_at(7, 2)
	w.zombie_bite_rng = function() return 1 end
	local walker = H.spawn(w, "NormalZombie", 2)
	walker.x = nut.x + 10
	H.tick_once(w)
	local x, y, hp = walker.x, walker.y, walker.hp
	H.check("走上扶梯触发一秒位移，僵尸留在地面", walker.ladder_climb_left == 1
		and walker.state == "walk" and not walker.flying)
	w.projectiles = { { kind = "pea", row = 2, x = x - 14, y = y - 45, dmg = 20 } }
	w:update_projectiles(1 / 60)
	H.eq("扶梯上的僵尸仍受地面子弹伤害", walker.hp, hp - 20)
	H.tick(w, 1)
	local control = H.world({ scene = "Roof" })
	control.zombie_bite_rng = function() return 1 end
	local walk_only = H.spawn(control, "NormalZombie", 2)
	walk_only.x = x
	H.tick(control, 61 / 60)
	local ladder_speed = w.board.cw * 100 / 135
	H.near("同一秒的正常步态之外，扶梯额外推进一个 Unity 单位", walk_only.x - walker.x, ladder_speed, 1e-6)
	H.check("攀爬结束时高度不变且坚果未被啃咬", walker.y == y and not walker.ladder_climb_left and nut.hp == nut.max_hp)
	walker.x = nut.x + 10
	H.tick_once(w)
	H.check("同一位置的梯子不会反复启动加速", not walker.ladder_climb_left)
	walker.x = second_nut.x + 10
	H.tick_once(w)
	H.check("另一架梯子可以重新启动加速", walker.ladder_climb_left == 1)
	H.tick(w, 0.5)
	w:remove_plant(second_nut, "shovel")
	w:step_zombie_physics(0.02)
	x = walker.x
	walker.freeze_timer = 0.25
	H.tick(w, 0.25)
	H.near("冻结停止步行，已经开始的扶梯位移继续", x - walker.x, ladder_speed * 0.25, 1e-6)
	x = walker.x
	walker.butter_timer = 0.25
	H.tick(w, 0.25)
	H.near("黄油期间完成已拆扶梯的剩余位移", x - walker.x, ladder_speed * 0.25, 1e-6)
	H.check("该格梯子已清除且位移计时已结束", not w.ladders[702] and not walker.ladder_climb_left)

	local imp_nut, giant_nut, elephant_nut = ladder_at(5, 3), ladder_at(5, 4), ladder_at(5, 5)
	local imp, giant, elephant = H.spawn(w, "ImpZombie", 3), H.spawn(w, "Gargantuar", 4), H.spawn(w, "ElephantZombie", 5)
	imp.x, giant.x, elephant.x = imp_nut.x + 10, giant_nut.x + 10, elephant_nut.x + 10
	H.tick_once(w)
	H.check("小鬼可以用扶梯，巨人与巨型僵尸继续攻击", imp.ladder_climb_left == 1
		and giant.state == "attack" and not giant.ladder_climb_left
		and elephant.state == "attack" and not elephant.ladder_climb_left)
	local edge_nut = ladder_at(1, 1)
	local edge_walker = H.spawn(w, "NormalZombie", 1)
	edge_walker.x = edge_nut.x + 10
	H.tick_once(w)
	edge_walker.freeze_timer = 1
	H.tick(w, 0.85)
	H.check("冻结中的扶梯位移到达家门口会触发割草机", w.mowers[1].used and edge_walker.state == "die")
end

do
	local w = H.world({ scene = "Day", deck = { "WallNut", "Magnetshroom" } })
	local nut = H.plant(w, "WallNut", 5, 2)
	local ladder = w:spawn_zombie("LadderZombie", 2)
	ladder.x = nut.x + 10
	w:update_zombies(1 / 60)
	H.check("开始架梯时原地保留扶梯和二类护甲",
		ladder.ladder_target == nut and ladder.x == nut.x + 10 and ladder.armor2_hp == 720 and not w.ladders[502])
	H.tick(w, 29 / 60)
	H.check("未到放梯帧时坚果仍能阻挡僵尸", ladder.ladder_target == nut and not w.ladders[502])
	H.tick_once(w)
	H.check("扶梯僵尸遇到坚果时留下第二层护甲作为梯子",
		w.ladders[502] == nut and ladder.armor2_hp == 0 and not ladder.metal and not ladder.ladder_target)
	H.check("有梯子的坚果禁止用手套移动", not w:can_move_plant(5, 2, 4, 2))
	local walker = w:spawn_zombie("NormalZombie", 2)
	walker.x = nut.x + 10
	w:update_zombies(1 / 60)
	w:step_zombie_physics(0.02)
	H.check("普通僵尸经过有梯子的坚果而不啃咬", walker.x < nut.x + 10 and nut.hp == nut.max_hp)
	local magnet = H.plant(w, "Magnetshroom", 4, 2)
	magnet.asleep = false
	w:update_plants(1 / 60)
	H.check("磁力菇可吸走已架设的梯子", w.ladders[502] == nil and w:can_move_plant(5, 2, 3, 2))
	local recovered = magnet.magnet_item
	H.check("已架设的扶梯转为磁力菇上的拾取道具",
		recovered and recovered.kind == "ladder" and w:pick_equipment(recovered.id, 1))
	H.check("扶梯放到普通坚果上会保留在手上", recovered and not w:use_equipment(5, 2, 1)
		and w.held_equipment[1] == recovered)
	local iron_nut = w:place_preplant { id = "IronNut", col = 6, row = 2 }
	iron_nut.hp = 100
	H.check("扶梯可给铁桶坚果回复 500 韧性",
		w:use_equipment(6, 2, 1) and iron_nut.hp == 600 and not w.held_equipment[1])
end

do
	local w = H.world({ scene = "Day", deck = { "NutTorch", "WallNut", "Pumpkin", "Magnetshroom" } })
	local torch = H.plant(w, "NutTorch", 5, 2)
	local blocked = H.spawn(w, "LadderZombie", 2)
	blocked.x = torch.x + 10
	w:update_zombies(1 / 60)
	H.check("坚果火炬树桩按客户端分类挡住持梯僵尸", blocked.state == "attack" and not blocked.ladder_target
		and blocked.armor2_hp > 0)
	blocked.x = w.board.right + w.board.cw
	local nut = H.plant(w, "WallNut", 7, 3)
	local interrupted = H.spawn(w, "LadderZombie", 3)
	interrupted.x = nut.x + 10
	w:update_zombies(1 / 60)
	local magnet = H.plant(w, "Magnetshroom", 8, 3)
	magnet.asleep = false
	H.tick_once(w)
	H.check("磁力菇在架好前吸走手持梯子并中断架梯",
		magnet.magnet_item and magnet.magnet_item.kind == "ladder" and interrupted.armor2_hp == 0
		and not interrupted.ladder_target and not w.ladders[703])
	local target = w:place_preplant { id = "WallNut", col = 5, row = 5 }
	local ladder = H.spawn(w, "LadderZombie", 5)
	ladder.x = target.x + 10
	H.tick(w, 31 / 60)
	local shell = H.plant(w, "Pumpkin", 5, 5)
	H.check("在已架梯的坚果外种南瓜时仍有梯子", w.ladders[505] == target and shell.on == target)
	w:remove_plant(shell, "zombie_damage")
	H.check("同格南瓜死亡清除梯子并保留坚果", w:plant_at(5, 5) == target and not w.ladders[505])
end

do
	local w = H.world({ scene = "NightPool", deck = { "MagnetBlover" } })
	local wind = H.plant(w, "MagnetBlover", 2, 1)
	local ladder = H.spawn(w, "LadderZombie", 5)
	ladder.x = w.board:col_center(9)
	H.tick(w, 0.5)
	local recovered = wind.magnet_item
	H.check("磁力三叶草从远处吸走持梯僵尸的扶梯", recovered and recovered.kind == "ladder" and ladder.armor2_hp == 0)
	H.tick(w, 1)
	H.check("磁力三叶草消化完把扶梯放回场上", recovered and not recovered.magnet
		and not wind.magnet_item and w:equipment_at(recovered.x, recovered.y) == recovered)
end

H.section("磁吸玩偶匣和矿工镐")
do
	for _, case in ipairs({
		{ "JackboxZombie", "jackbox", "MagnetPumpkin", "JackboxPumpkin" },
		{ "SuperJackboxZombie", "jackbox", "MagnetStar", "JackboxStar" },
		{ "MinerZombie", "pickaxe", "MagnetPumpkin", "PickaxePumpkin" },
		{ "MinerZombie", "pickaxe", "MagnetStar", "PickaxeStar" },
	}) do
		local zombie_kind, item_kind, base, result = table.unpack(case)
		local w = H.world({ scene = "NightPool", sun = 0, pre = {
			{ id = "Magnetshroom", col = 2, row = 1 },
			{ id = "WallNut", col = 3, row = 1 },
			{ id = base, col = 4, row = 1 },
		} })
		local magnet = w:plant_at(2, 1)
		local z = H.spawn(w, zombie_kind, 1)
		z.x = w.board:col_center(3)
		if item_kind == "jackbox" then
			z.jackbox_open_left, z.state = 0.3, "pop"
		end
		H.tick_once(w)
		local part = magnet.magnet_item
		H.check(zombie_kind .. " 被吸走的装备可以拾取",
			part and part.kind == item_kind and not z.metal and w:equipment_at(part.x, part.y) == part)
		H.check(zombie_kind .. " 被吸走装备后中断原动作",
			item_kind == "jackbox" and not z.jackbox_open_left and z.state ~= "pop"
			or item_kind == "pickaxe" and z.miner_phase == "surprise")
		H.check(result .. " 可用拾取命令拿到装备",
			part and Host.apply_cmd(w, { k = "pick_machine_fragment", id = part.id, slot = 1 }))
		H.check("普通坚果不消耗 " .. item_kind,
			part and not Host.apply_cmd(w, { k = "use_machine_fragment", col = 3, row = 1, slot = 1 })
			and w.held_equipment[1] == part)
		H.check(result .. " 可用装备命令完成融合",
			Host.apply_cmd(w, { k = "use_machine_fragment", col = 4, row = 1, slot = 1 })
			and w:plant_at(4, 1).kind == result and not w.held_equipment[1] and #w.equipment == 0)
	end
	local w = H.world({ scene = "NightPool", pre = { { id = "MagnetBlover", col = 2, row = 1 } } })
	local wind = w:plant_at(2, 1)
	local miner = H.spawn(w, "MinerZombie", 5)
	miner.x = w.board:col_center(9)
	H.tick(w, 0.5)
	local recovered = wind.magnet_item
	H.check("磁力三叶草从远处吸走矿工镐", recovered and recovered.kind == "pickaxe" and not miner.metal)
	H.tick(w, 1)
	H.check("磁力三叶草消化完把矿工镐放回场上", recovered and not recovered.magnet
		and not wind.magnet_item and w:equipment_at(recovered.x, recovered.y) == recovered)
end

do
	local w = H.world({ scene = "Night", pre = {
		{ id = "WallNut", col = 4, row = 2 },
		{ id = "JackboxPumpkin", col = 4, row = 2 },
		{ id = "SunFlower", col = 5, row = 2 },
		{ id = "PickaxeStar", col = 4, row = 3 },
	} })
	local shell = w:plant_at(4, 2)
	local pickaxe = w:plant_at(4, 3)
	local z = H.spawn(w, "JackboxZombie", 2)
	z.x = shell.x
	w:zombie_explode(z, "jackbox")
	H.check("玩偶爆炸只保护玩偶南瓜所在格", shell.hp == shell.max_hp
		and shell.on.hp == shell.on.max_hp and not w:plant_at(5, 2))
	H.check("矿工杨桃免疫爆炸造成的一般受伤", pickaxe.hp == pickaxe.max_hp)
	w.kirov_bombs[1] = { row = 2, x = shell.x, y = shell.y, time = Rules.kirov.fall }
	w:update_kirov_bombs(1 / 60)
	H.check("玩偶南瓜也能保护同格植物免受飞艇炸弹", #w.kirov_bombs == 0
		and shell.hp == shell.max_hp and shell.on.hp == shell.on.max_hp)
end

do
	for _, kind in ipairs({ "JackboxStar", "PickaxeStar" }) do
		local w = H.world({ scene = "Night", pre = { { id = kind, col = 5, row = 2 } } })
		local plant = w:plant_at(5, 2)
		local direct = H.spawn(w, "DoorZombie", 2)
		local nearby = H.spawn(w, "NormalZombie", 2)
		local other_row = H.spawn(w, "NormalZombie", 3)
		local outside = H.spawn(w, "NormalZombie", 2)
		local ux = w.board.cw / 1.35
		-- 让直击目标避开上下枪口，只接到向左的星弹。
		direct.x, nearby.x = plant.x - 1.15 * ux, plant.x - 1.95 * ux
		other_row.x = direct.x
		outside.x = direct.x - w.board.cw * 2
		local hit_hp, armor_hp, near_hp, other_hp = direct.hp, direct.armor2_hp, nearby.hp, other_row.hp
		H.check(kind .. " 从正常攻击入口发射", w:fire_projectile(plant, Rules.plants[kind]))
		H.eq(kind .. " 保持五向各发一颗", #w.projectiles, 5)
		for _ = 1, 15 do
			w:update_projectiles(1 / 60)
		end
		H.eq(kind .. " 命中铁门后的总韧性", direct.hp, hit_hp - (kind == "JackboxStar" and 80 or 40))
		H.eq(kind .. " 向后飞行仍对铁门造成 40 伤害", direct.armor2_hp, armor_hp - 40)
		H.eq(kind .. " 同行范围伤害", nearby.hp, near_hp - (kind == "JackboxStar" and 40 or 0))
		H.eq(kind .. " 不伤及邻行", other_row.hp, other_hp)
		H.eq(kind .. " 不伤及同行半径以外的僵尸", outside.hp, outside.max_hp)
		H.eq(kind .. " 直击只触发一次爆炸", #H.events(w, "explode"), kind == "JackboxStar" and 1 or 0)
	end
end

do
	for _, kind in ipairs({ "StarFruit", "JackboxStar", "PickaxeStar" }) do
		local w = H.world({ scene = "Roof", pre = { { id = kind, col = 3, row = 2 } } })
		local plant = w:plant_at(3, 2)
		local trigger = H.spawn(w, "NormalZombie", 2)
		local ux = w.board.cw / 1.35
		local uy = w.board.ch / w.board:unity_row_height()
		trigger.x = plant.x - 2 * ux
		local blasts = kind == "JackboxStar" and 2 or 0
		H.check(kind .. " 在斜坡上正常发射", w:fire_projectile(plant, Rules.plants[kind]))
		local right = {}
		for _, shot in ipairs(w.projectiles) do
			if shot.vx > 0 then right[#right + 1] = shot end
		end
		H.eq(kind .. " 在坡上发出两颗右向星", #right, 2)
		if #right ~= 2 then goto next_star end
		trigger.hp, trigger.state = 0, "die"
		local upper, lower = right[1], right[2]
		local start_x, shadow_y = upper.x, w.board:physics_y(plant.x, plant.y)
		H.near(kind .. " 右向星从实测枪口横坐标出膛", (start_x - plant.x) / ux, 0.5536)
		H.near(kind .. " 右上星保留独立出膛高度", (shadow_y - w.board:physics_y(upper.x, upper.y)) / uy, 0.6112)
		H.near(kind .. " 右下星保留独立出膛高度", (shadow_y - w.board:physics_y(lower.x, lower.y)) / uy, 0.0032)
		H.near(kind .. " 继承星弹初始相对地面高度", upper.roof_height, 0.3)
		w:update_projectiles(0.019)
		H.eq(kind .. " 物理步到来之前留在枪口", upper.x, start_x)
		w:update_projectiles(0.001)
		H.near(kind .. " 首步斜向横移", (upper.x - start_x) / ux, 0.103923048)
		H.near(kind .. " 首步斜向升高", (shadow_y - w.board:physics_y(upper.x, upper.y)) / uy, 0.6712)
		for _ = 1, 12 do
			w:update_projectiles(0.02)
		end
		H.near(kind .. " 第十三步仍在空中", (upper.x - start_x) / ux, 1.35099963)
		H.near(kind .. " 落地前剩余高度仍为正", upper.roof_height, 0.00278008)
		H.eq(kind .. " 落地前无爆炸", #H.events(w, "explode"), 0)
		local nearby = H.spawn(w, "NormalZombie", 2)
		local other_row = H.spawn(w, "NormalZombie", 3)
		nearby.x, other_row.x = upper.x + 0.3 * ux, upper.x + 0.3 * ux
		local land_x = upper.x
		w:update_projectiles(0.02)
		local right_left = 0
		for _, shot in ipairs(w.projectiles) do
			if shot.vx > 0 then right_left = right_left + 1 end
		end
		H.eq(kind .. " 的两颗右向星落地后的爆炸次数", #H.events(w, "explode"), blasts)
		H.eq(kind .. " 两颗右向星在第十四步离场", right_left, 0)
		H.check(kind .. " 两颗右向星在第十四步起点落地", upper.x == land_x and lower.x == land_x)
		H.eq(kind .. " 的落地伤害使用子弹所在行", nearby.hp, nearby.max_hp - 40 * blasts)
		H.eq(kind .. " 落地不伤及邻行", other_row.hp, other_row.max_hp)
		::next_star::
	end
end

do
	local w = H.world({ scene = "Roof", pre = { { id = "JackboxStar", col = 5, row = 2 } } })
	local plant = w:plant_at(5, 2)
	local trigger = H.spawn(w, "NormalZombie", 2)
	trigger.x = plant.x - w.board.cw
	H.check("靠近坡顶的玩偶杨桃发射", w:fire_projectile(plant, Rules.plants.JackboxStar))
	trigger.hp, trigger.state = 0, "die"
	local right
	for _, shot in ipairs(w.projectiles) do
		if shot.vx > 0 and shot.vy > 0 then right = shot end
	end
	H.check("右下星从坡面出膛", right and w.board:roof_land_height(right.x) < 0)
	if right then
		for _ = 1, 4 do
			w:update_projectiles(0.02)
		end
		H.eq("右下星第 4 步越过坡顶", w.board:roof_land_height(right.x), 0)
		local after_crest_x = right.x
		for _ = 1, 10 do
			w:update_projectiles(0.02)
		end
		H.near("坡顶后的物理步不再消耗高度", right.roof_height, 0.208547718)
		H.near("越过坡顶后继续以同速飞行", (right.x - after_crest_x) * 1.35 / w.board.cw, 1.03923048)
		H.eq("越过坡顶的两颗右向星均不会落地引爆", #H.events(w, "explode"), 0)
	end
end

do
	local w = H.world({ scene = "Day", deck = { "WallNut", "Pumpkin", "Umbrellaleaf" } })
	local target = H.plant(w, "WallNut", 3, 3)
	local shell = H.plant(w, "Pumpkin", 3, 3)
	local umbrella = H.plant(w, "Umbrellaleaf", 4, 2)
	local truck = w:spawn_zombie("CatapultZombie", 3)
	truck.x = w.board:col_center(w.board.cols) - w.board.cw * 0.1
	H.tick(w, 63 / 60)
	H.eq("投篮车出手前一帧仍有 25 发", truck.basketballs, 25)
	H.tick_once(w)
	H.eq("投篮车在出手动作第 64 帧发出第一颗球", truck.basketballs, 24)
	H.tick(w, 125 / 60)
	H.check("相邻行列的保护伞在篮球碰到坚果时拦截", umbrella.anim == "block" and target.hp == target.max_hp)
	w:remove_plant(umbrella)
	H.tick(w, 211 / 60)
	H.eq("没有保护伞时篮球打中内层而非南瓜", target.hp, target.max_hp - 60)
	H.eq("南瓜不承受普通篮球伤害", shell.hp, shell.max_hp)
end

H.section("投篮车车身接触")
for _, kind in ipairs({ "CatapultZombie", "CherryCatapultZombie" }) do
	local w = H.world { scene = "Roof" }
	local aimed = assert(w:place_preplant { id = "WallNut", col = 1, row = 3 })
	local pot = assert(w:place_preplant { id = "Pot", col = 5, row = 3 })
	local nut = assert(w:place_preplant { id = "WallNut", col = 5, row = 3 })
	local shell = assert(w:place_preplant { id = "Pumpkin", col = 5, row = 3 })
	local floating = assert(w:place_preplant { id = "CactusBlover", col = 5, row = 3 })
	local neighbor = assert(w:place_preplant { id = "WallNut", col = 5, row = 4 })
	local truck = H.spawn(w, kind, 3)
	truck.x = nut.x + w.board.cw * 0.65
	truck.roof_shadow_y = w.board:physics_y(truck.x, truck.y) - w.board:roof_zombie_lift()
	H.tick_once(w)
	H.check(kind .. " 投篮首个逻辑帧仍在等待物理接触采样",
		truck.state == "shoot" and truck.catapult_target == aimed and not nut._removed)
	H.tick_once(w)
	H.check(kind .. " 停驻时车身边缘也会碾压同排的三层植物",
		pot._removed and nut._removed and shell._removed and w:plant_at(5, 3) == floating
		and floating.on == nil and not neighbor._removed and not aimed._removed and truck.state == "shoot")
	local effects = H.events(w, "plant_crushed")
	local crushed = {}
	for _, ev in ipairs(effects) do crushed[ev.kind] = ev end
	H.check(kind .. " 碾压同格三层分别发出一次残影事件",
		#effects == 3 and crushed.Pot and crushed.WallNut and crushed.Pumpkin
		and crushed.Pot.x == pot.x and crushed.Pot.y == pot.y and crushed.Pot.at == w.time)
end

do
	local w = H.world { scene = "Roof", deck = { "Pot" } }
	local nut = assert(w:place_preplant { id = "WallNut", col = 4, row = 3 })
	local truck = H.spawn(w, "CatapultZombie", 3)
	local x = nut.x + 16
	truck.x, truck.butter_timer = x, 1
	local height_unit = w.board.ch / w.board:unity_row_height()
	truck.roof_shadow_y = w.board:physics_y(x, truck.y) - 2.2 * height_unit
	H.tick(w, 2 / 60)
	H.check("车身和植物高度分离时，横向重叠也保留植物", not nut._removed and truck.x == x)
	truck.roof_shadow_y = w.board:physics_y(x, truck.y) - w.board:roof_zombie_lift()
	H.tick_once(w)
	H.check("黄油使载具停在原位，恢复重叠后仍可碾压", nut._removed and truck.x == x and #w.projectiles == 0)
	H.check("碾压当帧即可在原格补种", H.has_event(w, "plant_crushed") and H.plant(w, "Pot", 4, 3).kind == "Pot")
end

do
	local w = H.world { scene = "Day" }
	local bamboo = assert(w:place_preplant { id = "Bamboo", col = 5, row = 2 })
	local truck = H.spawn(w, "CatapultZombie", 2)
	local x = bamboo.x + 12
	truck.x, truck.basketballs, truck.freeze_timer = x, 0, 1
	H.tick(w, 2 / 60)
	H.check("冻结的投篮车仍使抗压目标扣 500，随后后退 1 Unity 单位",
		bamboo.hp == bamboo.max_hp - 500 and truck.state ~= "die")
	H.check("抗压植物扣韧性时没有压扁残影", not H.has_event(w, "plant_crushed"))
	H.near("抗压击退与格宽换算一致", truck.x - x, w.board.cw / 1.35)
	H.tick(w, 4 / 60)
	H.eq("后退脱离碰撞后，抗压植物保留韧性", bamboo.hp, bamboo.max_hp - 500)
end

for _, material in ipairs({ "CaltropNut", "ObsidianWallNut" }) do
	local w = H.world { scene = "Day" }
	local nut = assert(w:place_preplant { id = material, col = 5, row = 3 })
	local shell = material == "CaltropNut" and w:place_preplant { id = "CaltropPumpkin", col = 5, row = 3 }
	local truck = H.spawn(w, "CherryCatapultZombie", 3)
	truck.x = nut.x + 10
	H.tick(w, 2 / 60)
	H.check(material .. " 接触时立即扎胎并按碾压扣除 500 韧性",
		truck.catapult_puncture_at and truck.state == "die"
		and (shell and shell.hp == shell.max_hp - 500 and nut.hp == nut.max_hp
			or not shell and nut.hp == nut.max_hp - 500))
	local replacement = assert(w:place_preplant { id = "SunFlower", col = 5, row = 3 })
	truck.x = replacement.x
	H.tick(w, 0.2)
	H.check("扎胎后的投篮车停止接触碾压", not replacement._removed and truck.catapult_puncture_at)
end

for _, charmed in ipairs({ false, true }) do
	local w = H.world { scene = "Day" }
	local truck = H.spawn(w, "CatapultZombie", 3)
	local other = H.spawn(w, "DoorZombie", 3)
	local far = H.spawn(w, "NormalZombie", 3)
	local plant = assert(w:place_preplant { id = "WallNut", col = 5, row = 3 })
	truck.x, truck.charmed, truck.butter_timer = plant.x, charmed, 1
	other.x, other.charmed, other.butter_timer = truck.x, not charmed, 1
	far.x, far.charmed, far.butter_timer = truck.x + 1.8 * w.board.cw / 1.35, not charmed, 1
	local armor = other.armor2_hp
	H.tick(w, 6 / 60)
	H.check("投篮车每 0.02 秒对接触的对立僵尸结算 20 点伤害",
		other.hp == other.max_hp - 100 and other.armor2_hp == armor and far.hp == far.max_hp)
	H.check("投篮车的植物碾压随阵营切换",
		charmed and not plant._removed or not charmed and plant._removed)
end

H.section("蹦极标靶与抓取")
do
	local w = H.world({ scene = "Day" })
	local sun = w:place_preplant { id = "SunFlower", col = 1, row = 3 }
	local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local shell = w:place_preplant { id = "Pumpkin", col = 8, row = 3 }
	local bungi = H.spawn(w, "BungiZombie", 1)
	w.rng = function() return 1 end
	w:update_zombies(1 / 60)
	H.check("唯一的向日葵跳过，远处的南瓜也不会抢走标靶", bungi.row == 3 and bungi.bungi_col == 3)
	H.check("标靶落下后可以用手套移走该格坚果", w:move_plant(3, 3, 4, 3))
	local replacement = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	bungi.bungi_timer = 1 / 60
	w:update_zombies(1 / 60)
	H.check("抓取时查标靶格，带走补种植物并保留移开的坚果",
		replacement._removed and not nut._removed and not shell._removed and not sun._removed and #w.zombies == 0)
end

do
	local w = H.world({ scene = "Day" })
	local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local bungi = H.spawn(w, "BungiZombie", 3)
	w:update_zombies(1 / 60)
	bungi.bungi_timer = 0.8
	local umbrella = w:place_preplant { id = "Umbrellaleaf", col = 4, row = 2 }
	w:remove_plant(nut)
	w:update_zombies(1 / 60)
	H.check("蹦极下降时保护伞能拦截，标靶格已空也生效", #w.zombies == 0 and umbrella.anim == "block")

	w:remove_plant(umbrella)
	nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	bungi = H.spawn(w, "BungiZombie", 3)
	w:update_zombies(1 / 60)
	bungi.bungi_timer = 41 / 60
	umbrella = w:place_preplant { id = "Umbrellaleaf", col = 4, row = 2 }
	for _ = 1, 40 do w:update_zombies(1 / 60) end
	H.check("抓取动作的前 40 帧保留坚果", not nut._removed and #w.zombies == 1)
	w:update_zombies(1 / 60)
	H.check("抓取第 41 帧带走坚果，落地后补种的保护伞来不及拦截",
		nut._removed and #w.zombies == 0 and umbrella.anim ~= "block")
end

do
	local w = H.world({ scene = "Day", mode = "iz", izZombies = { "BungiZombie" }, redlineColumn = 6 })
	local pot = w:place_preplant { id = "Pot", col = 3, row = 3 }
	local inner = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local shell = w:place_preplant { id = "Pumpkin", col = 3, row = 3 }
	w.rng = function() return 1 end
	H.check("IZ 蹦极可放在红线左侧", w:place_zombie("BungiZombie", 3, 3))
	local bungi = w.zombies[1]
	bungi.bungi_timer = 1 / 60
	w:update_zombies(1 / 60)
	H.check("抓走内层时只移除一株并重新连接南瓜和花盆",
		inner._removed and not pot._removed and not shell._removed
		and shell.on == pot and pot.occupant == shell and w:plant_at(3, 3) == shell)
end

do
	local w = H.world({ scene = "Day" })
	w:place_preplant { id = "SunFlower", col = 1, row = 3 }
	H.spawn(w, "BungiZombie", 3)
	w:update_zombies(1 / 60)
	H.check("只有一株向日葵时不投标靶也不等待补种", #w.zombies == 0)
	local nut = w:place_preplant { id = "WallNut", col = 4, row = 3 }
	local bungi = H.spawn(w, "BungiZombie", 3)
	w:update_zombies(1 / 60)
	bungi.charmed, bungi.bungi_timer = true, 1 / 60
	w:update_zombies(1 / 60)
	H.check("魅惑蹦极到达抓取时点不会偷走植物", not nut._removed and #w.zombies == 0)
end

do
	local w = H.world({ scene = "Day", deck = { "WallNut", "Umbrellaleaf" } })
	local nut = H.plant(w, "WallNut", 6, 3)
	local roller = w:spawn_zombie("MachineNutZombie", 3)
	roller.x = nut.x + 10
	w:update_zombies(1 / 60)
	H.check("机械保龄球碾压扣 1000 并转向", nut.hp == nut.max_hp - 1000 and roller.reroute_row ~= nil)
	local umbrella = H.plant(w, "Umbrellaleaf", 6, 4)
	roller = w:spawn_zombie("MachineNutZombie", 4)
	roller.x = umbrella.x + 10
	w:update_zombies(1 / 60)
	H.check("机械保龄球撞伞后停止滚动", roller.roll_stopped and umbrella.hp == umbrella.max_hp)
	local shooter = w:place_preplant { id = "PeaShooter", col = 6, row = 2 }
	roller = w:spawn_zombie("MachineNutZombie", 2)
	roller.x = shooter.x + 10
	w:update_zombies(1 / 60)
	local effects = H.events(w, "plant_crushed")
	H.check("机械保龄球仅对直接压碎的植物生成残影",
		shooter._removed and #effects == 1 and effects[1].kind == "PeaShooter")
end

H.section("冒险阳光坚果")
do
	local Adventure = require "src.modes.adventure"
	local World = require "src.battle.world"
	local level = assert(Adventure.plan(3, 2, { 3, 4, 7, 8 }))
	local w = World.new(level)
	w.sun_rng = function(n) return n == 1001 and 501 or 1 end
	local wall = H.plant(w, "WallNut", 4, 2)
	wall.hp = 500
	H.check("受伤坚果是向日葵的有效融合目标",
		w:can_fuse(4, 2, "SunFlower", 1) and not w:can_fuse(5, 2, "SunFlower", 1))
	local sunflower = H.plant(w, "SunFlower", 5, 2)
	local sun_before = w.sun
	local right = w:plant(5, 2, "WallNut", 4)
	local left = w:plant(4, 2, "SunFlower", 2)
	local nut = w:plant_at(4, 2)
	H.check("向日葵和坚果可双向融合，消耗所选副卡并换入满韧性植株",
		left and right and wall._removed and sunflower._removed and w.sun == sun_before - 200
		and nut.kind == "SunNut" and nut.hp == 4000 and w:plant_at(5, 2).kind == "SunNut")
	H.check("冒险资产计划包含阳光坚果", table.concat(Adventure.assets(level).usePlant, ","):find("SunNut", 1, true) ~= nil)
	w:remove_plant(w:plant_at(5, 2), "shovel")
	w:update_plants(4 + 1 / 60)
	H.check("首产倒计时越过零后预约出光，下一轮按十五秒基数计时",
		#w.suns == 0 and nut.sun_release_left == 0.5 and nut.production_timer == 15)
	w:update_plants(0.5)
	H.check("半秒后只有留在场上的阳光坚果产出一枚 25 阳光",
		#w.suns == 1 and w.suns[1].value == 25)
	local zombie = H.spawn(w, "NormalZombie", 2)
	zombie.x = nut.x + 10
	zombie.bite_speed = 1
	nut.hp = 2667
	for _ = 1, 20 do w:update_zombies(1 / 60) end
	H.check("首次在三分之一破损处额外产 25 阳光", #w.suns == 2 and w.suns[2].value == 25)
	nut.hp = 2667
	for _ = 1, 46 do w:update_zombies(1 / 60) end
	H.eq("治疗后重复跨过同一破损点不会再产出", #w.suns, 2)
	nut.hp = 1334
	for _ = 1, 35 do w:update_zombies(1 / 60) end
	H.check("再次破损额外产 25 阳光", #w.suns == 3 and w.suns[3].value == 25)
	nut.hp = 1
	for _ = 1, 46 do w:update_zombies(1 / 60) end
	H.check("阳光坚果被吃掉时掉落两枚 25 阳光",
		nut._removed and #w.suns == 5 and w.suns[4].value == 25 and w.suns[5].value == 25)
end

H.section("瓜跳蓄力、运动与断杆")
do
	local w = H.world({ scene = "Roof" })
	local unit = w.board.cw / 1.35
	local left = H.spawn(w, "SuperPogoZombie", 2)
	local near_left = H.spawn(w, "SuperPogoZombie", 3)
	local near_right = H.spawn(w, "SuperPogoZombie", 4)
	local right = H.spawn(w, "SuperPogoZombie", 5)
	local left_edge = w.board:col_center(1) + 6.3 * unit
	local right_edge = w.board:col_center(w.board.cols) - 0.15 * unit
	left.x, near_left.x = left_edge - 0.01 * unit, left_edge + 0.01 * unit
	near_right.x, right.x = right_edge - 0.01 * unit, right_edge + 0.01 * unit
	w:update_zombies(1 / 60)
	H.check("瓜跳只在坡顶右侧至末列中心左侧 0.15 Unity 单位之间蓄力",
		left.state == "walk" and near_left.state == "pogo_charge"
		and near_right.state == "pogo_charge" and right.state == "walk")
end

do
	local w = H.world({ scene = "Roof" })
	local nut = w:place_preplant { id = "WallNut", col = 4, row = 3 }
	local tall = w:place_preplant { id = "TallNut", col = 2, row = 3 }
	local jumper = H.spawn(w, "SuperPogoZombie", 3)
	jumper.x = nut.x + 10
	local x = jumper.x
	w:update_zombies(1 / 60)
	H.check("瓜跳在大跳区间外遇到普通植物时等待小跳动画", jumper.x == x and jumper.pogo_paused)
	H.tick(w, 7)
	H.check("瓜跳通过小跳越过普通植物，遇高坚果断杆并保留西瓜防具",
		jumper.x < nut.x and jumper.x > tall.x and nut.hp == nut.max_hp
		and not jumper.metal and not jumper.big_jump_done and jumper.armor_hp == 1100)
end

do
	local Adventure = require "src.modes.adventure"
	local World = require "src.battle.world"
	local level = assert(Adventure.plan(45, 44))
	local w = World.new(level)
	w.conveyor.items = { "Cornpult", "Umbrellaleaf", "Umbrellaleaf", "Cornpult" }
	local pot1, pot2 = w:plant_at(4, 2), w:plant_at(4, 4)
	H.check("第 45 关的资产计划包含黄油保护伞",
		table.concat(Adventure.assets(level).usePlant, ","):find("CornUmbrella", 1, true) ~= nil)
	H.check("玉米投手和叶子保护伞可从传送带双向叠种",
		w:plant(4, 2, "Cornpult") and w:plant(4, 2, "Umbrellaleaf")
		and w:plant(4, 4, "Umbrellaleaf") and w:plant(4, 4, "Cornpult"))
	local left, right = w:plant_at(4, 2), w:plant_at(4, 4)
	H.check("融合产物继承花盆并只消耗叠种所用的卡",
		left.kind == "CornUmbrella" and left.on == pot1 and right.kind == "CornUmbrella"
		and right.on == pot2 and #w.conveyor.items == 0 and w.sun == 0)
end

do
	local Adventure = require "src.modes.adventure"
	local World = require "src.battle.world"
	local picks = {}
	for index, card in ipairs(Adventure.cards(40)) do
		if not card.secondary and (card.kind == "WallNut" or card.kind == "Umbrellaleaf") then
			picks[#picks + 1] = index
		end
	end
	local level = assert(Adventure.plan(41, 40, picks))
	local assets = Adventure.assets(level)
	H.check("第 41 关预载坚果保护伞", table.concat(assets.usePlant, ","):find("NutUmbrella", 1, true) ~= nil)

	local function fuse(first, second)
		local w = World.new(level)
		local pot = w:plant_at(4, 3)
		assert(w:plant(4, 3, first) and w:plant(4, 3, second))
		local nut = w:plant_at(4, 3)
		H.check("坚果保护伞从选中卡双向融合并保留花盆与 4000 韧性",
			nut.kind == "NutUmbrella" and nut.on == pot and nut.hp == 4000 and w.sun == 150)
		return w, nut
	end

	fuse("Umbrellaleaf", "WallNut")
	local w, nut = fuse("WallNut", "Umbrellaleaf")
	local zombie = H.spawn(w, "NormalZombie", 3)
	local neighbor = H.spawn(w, "NormalZombie", 4)
	zombie.x, neighbor.x = nut.x, nut.x
	w:update_plants(1 / 60)
	H.near("坚果保护伞向右击退同行僵尸 2 Unity 单位", zombie.x, nut.x + 2 / 1.35 * w.board.cw)
	H.check("坚果伞造成 40 点伤害并扣除自身 100 韧性",
		zombie.hp == zombie.max_hp - 40 and not zombie.butter_timer and neighbor.x == nut.x and nut.hp == 3900)
	zombie.x = nut.x
	w:update_plants(1 / 60)
	H.check("坚果伞在一秒冷却期不会重复击退", zombie.x == nut.x and nut.hp == 3900)
	w.time = w.time + 1
	zombie.x = w.board:col_center(8)
	local roller = H.spawn(w, "MachineNutZombie", 3)
	roller.x = nut.x + 10
	w:update_zombies(1 / 60)
	H.check("坚果伞和普通保护伞一样拦停机械保龄球", roller.roll_stopped and nut.hp == 3900)
	w.rolling_balls[1] = { row = 3, x = nut.x, life = 30, speed = 0, hit = {} }
	w:update_bowling(1 / 60)
	H.check("坚果伞挡住亡语冰火球并承受 500 伤害", #w.rolling_balls == 0 and nut.hp == 3400)

	local outer_roller = H.spawn(w, "MachineNutZombie", 3)
	local roller_x = nut.x + w.board.cw
	outer_roller.x, zombie.x = roller_x, nut.x
	w:update_plants(1 / 60)
	H.check("机械保龄球还未接触坚果伞时也能被击退停滚",
		outer_roller.roll_stopped and outer_roller.x > roller_x and outer_roller.hp == outer_roller.max_hp - 40)
	local stopped_x = outer_roller.x
	w:update_zombies(1 / 60)
	H.eq("屋顶斜坡上的机械保龄球被击退后保持停滚", outer_roller.x, stopped_x)
end

do
	local w = H.world({ scene = "Day" })
	local high = w:place_preplant { id = "TallNut", col = 6, row = 1 }
	local leaf = w:place_preplant { id = "Umbrellaleaf", col = 4, row = 2 }
	local jumper = w:spawn_zombie("SuperPogoZombie", 1)
	local x = w.board:col_center(8)
	local cw = w.board.cw
	jumper.x = x
	H.tick(w, 299 / 60)
	H.check("瓜跳蓄力不足五秒时停在原地", jumper.x == x and jumper.state == "pogo_charge")
	H.tick(w, 1 / 60)
	H.check("瓜跳蓄满五秒触发起跳动画，等待下一帧位移", jumper.x == x and jumper.big_jump_vy == 6)
	H.tick(w, 36 / 60)
	H.near("大跳到顶点时升高 1.8 Unity 单位", jumper.big_jump_height or 0, 1.8)
	H.near("大跳前半段以每秒 4.25 Unity 单位向左移动", jumper.x, x - 2.55 / 1.35 * cw)
	H.tick(w, 36 / 60)
	H.near("平地大跳约 1.2 秒落地，横移 5.1 Unity 单位", jumper.x, x - 5.1 / 1.35 * cw)
	H.check("大跳无视高坚果，邻行的基础叶子保护伞不夺杆",
		jumper.big_jump_done and not jumper.big_jump_vy and jumper.metal and high.hp == high.max_hp
		and leaf.hp == leaf.max_hp and leaf.anim ~= "block")
end

do
	local w = H.world({ scene = "Day" })
	local umbrella = w:place_preplant { id = "CornUmbrella", col = 7, row = 3 }
	local jumper = H.spawn(w, "SuperPogoZombie", 3)
	local neighbor = H.spawn(w, "NormalZombie", 3)
	local other_row = H.spawn(w, "NormalZombie", 4)
	local driver = H.spawn(w, "DriverZombie", 3)
	local cw = w.board.cw
	jumper.x, neighbor.x, other_row.x, driver.x = umbrella.x, umbrella.x - cw, umbrella.x, umbrella.x + cw
	w:update_zombies(1 / 60)
	H.check("同格瓜跳在受到伞击前已开始蓄力", jumper.big_jump_left and jumper.metal)
	local jumper_x, neighbor_x, other_x, driver_x = jumper.x, neighbor.x, other_row.x, driver.x
	w:update_plants(1 / 60)
	H.check("黄油保护伞夺杆并取消蓄力，留下西瓜防具",
		not jumper.metal and not jumper.big_jump_left and jumper.armor_hp == 1060 and not jumper.butter_timer)
	H.near("黄油保护伞把瓜跳向右推 2 Unity 单位", jumper.x, jumper_x + 2 / 1.35 * cw)
	H.check("击退波只打同行范围内的地面目标并按数量扣 150 韧性",
		neighbor.x > neighbor_x and neighbor.hp == neighbor.max_hp - 40 and neighbor.butter_timer == 2
		and other_row.x == other_x and driver.x == driver_x and umbrella.hp == umbrella.max_hp - 150)
	local hp = umbrella.hp
	w:update_plants(1 / 60)
	H.eq("一秒冷却内不重复结算击退", umbrella.hp, hp)
end

do
	local w = H.world({ scene = "Day" })
	local jumper = H.spawn(w, "SuperPogoZombie", 3)
	jumper.x = w.board:col_center(7)
	w:update_zombies(5)
	w:update_zombies(1 / 60)
	local umbrella = w:place_preplant { id = "CornUmbrella", col = 7, row = 3 }
	w:update_plants(1 / 60)
	H.check("大跳状态跳过黄油保护伞的自动击退", jumper.metal and jumper.big_jump_vy and umbrella.hp == umbrella.max_hp)
	w:remove_plant(umbrella)
	local magnet = w:place_preplant { id = "Magnetshroom", col = 8, row = 3 }
	magnet.asleep = false
	w:update_plants(1 / 60)
	H.check("空中被磁力菇吸杆时就地落下并保留护甲",
		not jumper.metal and not jumper.big_jump_vy and not jumper.big_jump_height and jumper.armor_hp == 1100)
end

H.section("保护伞的接触与击退范围")
for _, kind in ipairs({ "NutUmbrella", "CornUmbrella", "CabbageUmbrella" }) do
	for _, potted in ipairs({ false, true }) do
		local w = H.world { scene = "Day" }
		local unit = w.board.cw / 1.35
		if potted then w:place_preplant { id = "UmbrellaPot", col = 3, row = 3 } end
		local umbrella = w:place_preplant { id = kind, col = 3, row = 3 }
		local door = H.spawn(w, "DoorZombie", 3)
		local edge = H.spawn(w, "NormalZombie", 3)
		local outside = H.spawn(w, "NormalZombie", 3)
		local dying = H.spawn(w, "NormalZombie", 3)
		local friend = H.spawn(w, "NormalZombie", 3)
		local driver = H.spawn(w, "DriverZombie", 3)
		local adjacent = H.spawn(w, "NormalZombie", 4)
		door.x, edge.x, outside.x = umbrella.x + 1.3 * unit,
			umbrella.x + 2.35 * unit, umbrella.x + 2.65 * unit
		dying.x, dying.headless = umbrella.x, true
		friend.x, friend.charmed = umbrella.x, true
		driver.x, adjacent.x = umbrella.x, umbrella.x
		local armor = door.armor2_hp
		w:update_plants(1 / 60)
		H.check(kind .. " 只有濒死、同阵营、载具和框外僵尸在附近时不会触发击退",
			not umbrella.umbrella_ready_at and umbrella.hp == umbrella.max_hp)

		door.x = umbrella.x + 0.95 * unit
		local door_x, edge_x, outside_x = door.x, edge.x, outside.x
		local damage = kind == "CabbageUmbrella" and 0 or 40
		w:update_plants(1 / 60)
		H.check(kind .. " 门板未减韧性，后方血池按伞种结算",
			door.armor2_hp == armor and door.hp == door.max_hp - damage and umbrella.umbrella_ready_at == 1)
		H.near(kind .. " 碰撞框重叠后击退 2 或 3 Unity 单位",
			door.x, door_x + (potted and 3 or 2) * unit)
		H.check(kind .. " 受击圆边缘按碰撞框算，濒死僵尸可被已触发的击退波命中",
			edge.x > edge_x and edge.hp == edge.max_hp - damage and dying.x > umbrella.x
			and outside.x == outside_x and friend.x == umbrella.x and driver.x == umbrella.x
			and adjacent.x == umbrella.x and umbrella.hp == umbrella.max_hp - 150)
		H.eq(kind .. " 只有黄油伞施加定身", door.butter_timer, kind == "CornUmbrella" and (potted and 4 or 2) or nil)
	end
end

for _, count in ipairs({ 1, 4, 5 }) do
	local w = H.world { scene = "Day" }
	local umbrella = w:place_preplant { id = "NutUmbrella", col = 3, row = 3 }
	for _ = 1, count do H.spawn(w, "NormalZombie", 3).x = umbrella.x end
	w:update_plants(1 / 60)
	H.eq("坚果伞击退 " .. count .. " 只的自伤档位",
		umbrella.max_hp - umbrella.hp, count == 1 and 100 or count == 4 and 150 or 250)
end

do
	local w = H.world { scene = "Day" }
	local umbrella = w:place_preplant { id = "NutUmbrella", col = w.board.cols, row = 3 }
	local zombie = H.spawn(w, "NormalZombie", 3)
	local unit = w.board.cw / 1.35
	zombie.x = umbrella.x + 0.8 * unit
	w:update_plants(1 / 60)
	H.near("击退在末列中心右侧 1.8 Unity 单位处截断", zombie.x, umbrella.x + 1.8 * unit)
end

H.section("机械保龄球亡语与碎片")
do
	local function roller(w, color, col, row)
		local zombie = w:spawn_zombie("MachineNutZombie", row)
		zombie.machine_type, zombie.x = color, w.board:col_center(col)
		return zombie
	end

	local function crush(w, zombie)
		w.hammer_ready_at = w.time
		Host.apply_cmd(w, { k = "hammer", x = math.floor(zombie.x), y = math.floor(zombie.y - w.board.ch * 0.45) })
		H.tick(w, 7 / 60)
		assert(zombie.state == "die")
	end

	local function peas(w, ball, count, row)
		for _ = 1, count do
			w.projectiles[#w.projectiles + 1] = {
				kind = "pea", dmg = 20, row = row, x = ball.x - w.board.cw * 0.3,
				y = w.board:row_bottom(row) - w.board.ch * 0.45,
			}
		end
		w:update_projectiles(1 / 60)
	end

	local w = H.world { scene = "Day" }
	local red = roller(w, "red", 6, 2)
	red.wave = 7
	crush(w, red)
	local ball = assert(w.rolling_balls[1])
	H.check("红眼在死亡格生成火球和五个小鬼",
		ball.kind == "fire" and ball.x == w.board:col_center(6) and ball.row == 2 and w:alive_zombies() == 5)
	local registered_imps = 0
	for _, z in ipairs(w.zombies) do
		if z.kind == "ImpZombie" then
			registered_imps = registered_imps + (z.wave and 1 or 0)
			z.x = w.board:col_center(9)
		end
	end
	H.eq("红眼保龄球召出的小鬼不登记到出怪波次", registered_imps, 0)
	peas(w, ball, 1, 1)
	H.eq("相邻行射击不会消耗火球拦弹次数", ball.blocks, 31)
	peas(w, ball, 30, 2)
	H.check("4.1 的火球挡下 30 发仍保留", w.rolling_balls[1] == ball and ball.blocks == 1)
	peas(w, ball, 1, 2)
	H.eq("火球第 31 次拦弹后消失", #w.rolling_balls, 0)

	for _, color in ipairs({ "blue", "red", "yellow" }) do
		w = H.world { scene = "Day" }
		local z = roller(w, color, 5, 2)
		z.reroute_row, z.reroute_left = 3, 0.25
		crush(w, z)
		H.check(color .. " 换行途中只允许黄眼掉碎片", #w.rolling_balls == 0 and w:alive_zombies() == 0
			and #w.equipment == (color == "yellow" and 1 or 0))
	end

	w = H.world { scene = "Day" }
	local enchanted = roller(w, "blue", 5, 2)
	enchanted.charmed, enchanted.hp = true, 1
	enchanted.butter_timer = 1
	local enemy = w:spawn_zombie("NormalZombie", 2)
	enemy.x = enchanted.x
	enemy.bite_speed = 1
	for _ = 1, 20 do w:update_zombies(1 / 60) end
	local friendly_imps = 0
	for _, z in ipairs(w.zombies) do
		if z.kind == "ImpZombie" and z.charmed then
			friendly_imps = friendly_imps + 1
		end
	end
	H.check("魅惑蓝眼死亡只生成五个友方小鬼", friendly_imps == 5 and #w.rolling_balls == 0)

	w = H.world { scene = "Day" }
	crush(w, roller(w, "blue", 5, 3))
	ball = assert(w.rolling_balls[1])
	H.eq("蓝眼生成冰球", ball.kind, "ice")
	local plant = w:place_preplant { id = "SunFlower", col = 5, row = 3 }
	w:update_bowling(1 / 60)
	H.check("冰球碾压普通植物并继续滚动", plant._removed and w.rolling_balls[1] == ball)
	local nut = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	w:update_bowling(1 / 60)
	H.check("坚果挡住冰球并承受 500 伤害", #w.rolling_balls == 0 and nut.hp == nut.max_hp - 500)

	crush(w, roller(w, "blue", 7, 4))
	crush(w, roller(w, "red", 7, 2))
	w:trigger_instant({ kind = "Jalapeno", col = 1, row = 2, x = w.board:col_center(1), y = w.board:row_bottom(2) },
		Rules.plants.Jalapeno)
	w:update_bowling(1 / 60)
	H.check("辣椒只清除本行的滚动球", #w.rolling_balls == 1 and w.rolling_balls[1].kind == "ice")
	w:trigger_instant({ kind = "IceShroom", col = 1, row = 1, x = w.board:col_center(1), y = w.board:row_bottom(1) },
		Rules.plants.IceShroom)
	w:update_bowling(1 / 60)
	H.eq("寒冰菇清除保龄球", #w.rolling_balls, 0)
	crush(w, roller(w, "red", 9, 5))
	ball = assert(w.rolling_balls[1])
	for _ = 1, 1799 do w:update_bowling(1 / 60) end
	H.near("平地火球减速至静止", ball.speed, 0)
	H.eq("到达 30 秒前冰火球仍在场", #w.rolling_balls, 1)
	w:update_bowling(1 / 60)
	H.eq("冰火球满 30 秒消失", #w.rolling_balls, 0)

	w = H.world { scene = "Roof" }
	local pot = w:place_preplant { id = "Pot", col = 4, row = 2 }
	nut = w:place_preplant { id = "WallNut", col = 4, row = 2 }
	local shell = w:place_preplant { id = "Pumpkin", col = 4, row = 2 }
	crush(w, roller(w, "yellow", 7, 2))
	local part = assert(w.equipment[1])
	H.eq("黄眼死亡只产生机械碎片", w:alive_zombies(), 0)
	H.check("碎片只能由一位玩家拾取",
		Host.apply_cmd(w, { k = "pick_machine_fragment", id = part.id, slot = 2 })
		and not Host.apply_cmd(w, { k = "pick_machine_fragment", id = part.id, slot = 1 }))
	H.check("合作使用碎片受半场限制", not Host.new(w, { coop = true }):can(2,
		{ k = "use_machine_fragment", col = 4, row = 2 }))
	H.eq("其他玩家不能消耗手上碎片",
		Host.apply_cmd(w, { k = "use_machine_fragment", col = 4, row = 2, slot = 1 }), false)
	for _ = 1, 500 do w:update_bowling(1 / 60) end
	H.check("超过 8 秒后手持碎片仍可融合",
		Host.apply_cmd(w, { k = "use_machine_fragment", col = 4, row = 2, slot = 2 }))
	local machine = shell.on
	H.check("融合保留南瓜和花盆及其绘制顺序",
		w:plant_at(4, 2) == shell and machine.kind == "MachineNut-3" and machine.on == pot
		and nut._removed and w.plants[2] == machine and #w.equipment == 0)
	local sunflower = w:place_preplant { id = "SunFlower", col = 5, row = 1 }
	w.projectiles = { { kind = "zpea", row = 1, x = sunflower.x + 10, dmg = 300, dir = -1, zombie_bullet = true } }
	w:update_projectiles(1 / 60)
	H.check("机械坚果替相邻斜格植物承担两倍弹伤", sunflower.hp == sunflower.max_hp and machine.hp == 3400)
	crush(w, roller(w, "yellow", 8, 4))
	for _ = 1, 481 do w:update_bowling(1 / 60) end
	H.check("碎片自然消失为场上的机械坚果回血", #w.equipment == 0 and machine.hp == 4400)
	w:trigger_instant({ kind = "Jalapeno", col = 1, row = 2, x = w.board:col_center(1), y = machine.y },
		Rules.plants.Jalapeno)
	H.check("火爆辣椒为机械坚果附加火形态并回复 3000", machine.machine_element == "fire" and machine.hp == 7400)
	local fire_target = w:spawn_zombie("NormalZombie", 2)
	local other = w:spawn_zombie("NormalZombie", 3)
	w:remove_plant(machine, "zombie_damage")
	H.check("火机械坚果死亡时清理本行僵尸", fire_target.state == "die" and other.hp == other.max_hp)
end

H.section("金咖啡豆")
do
	local w = H.world { scene = "Roof" }
	local board = w.board
	local corn = w:place_preplant { id = "GoldCorn", col = 4, row = 3 }
	local cabbage = w:place_preplant { id = "GoldCabbage", col = 4, row = 1 }
	local limit = board:col_center(board.cols) + 2.35 * board.cw / 1.35
	local same = H.spawn(w, "BucketZombie", 3)
	local other = H.spawn(w, "BucketZombie", 4)
	same.x, other.x = limit, limit + 1
	w:release_gold_power(corn, Rules.plants.GoldCorn)
	H.eq("金玉米大招要求目标严格进入右侧索敌界限", #w.projectiles, 0)
	same.x = limit - 0.1
	w:release_gold_power(corn, Rules.plants.GoldCorn)
	local shot = w.projectiles[#w.projectiles]
	H.check("敌人刚进入视野时下一发即可锁定", shot and shot.arc_target.id == same.id)
	same.x = limit
	w:release_gold_power(cabbage, Rules.plants.GoldCabbage)
	local shots = 0
	for _, projectile in ipairs(w.projectiles) do
		if projectile.kind == "gold_cabbage" then shots = shots + 1 end
	end
	H.eq("金卷心菜大招仍向右侧界限外的两个有效目标发弹", shots, 2)
end

do
	local w = H.world { scene = "Roof" }
	local board = w.board
	local corn = w:place_preplant { id = "GoldCorn", col = 4, row = 3 }
	local upper = H.spawn(w, "BucketZombie", 2)
	local lower = H.spawn(w, "BucketZombie", 4)
	upper.x, lower.x = board:col_center(4), board:col_center(5)
	w:release_gold_power(corn, Rules.plants.GoldCorn)
	H.eq("跨行索敌取屋顶物理位置较近的目标", w.projectiles[1].arc_target.id, lower.id)

	local aerial = H.spawn(w, "BalloonZombie", 3)
	local first = H.spawn(w, "BucketZombie", 3)
	local second = H.spawn(w, "BucketZombie", 3)
	aerial.x = corn.x
	first.x, second.x = board:col_center(7), board:col_center(7)
	w:release_gold_power(corn, Rules.plants.GoldCorn)
	H.eq("金玉米跳过空中目标并优先同行，同距离保留先遇到的目标", w.projectiles[2].arc_target.id, first.id)

	first.charmed = true
	w:release_gold_power(corn, Rules.plants.GoldCorn)
	H.eq("下一发重新索敌并跳过已经魅惑的目标", w.projectiles[3].arc_target.id, second.id)

	second.x = board:col_center(2)
	w:release_gold_power(corn, Rules.plants.GoldCorn)
	H.eq("金玉米大招可锁定同行后方的僵尸", w.projectiles[4].arc_target.id, second.id)
end

do
	local Adventure = require "src.modes.adventure"
	local picks = {}
	for i, card in ipairs(Adventure.cards(86, 42, false)) do
		if not card.secondary and (card.kind == "Cabbagepult" or card.kind == "Marigold") then
			picks[#picks + 1] = i
		end
	end
	local level = assert(Adventure.plan(42, 86, picks, false))
	local World = require "src.battle.world"
	local a, b = World.new(level), World.new(level)
	local coffee = { k = "gold_coffee", col = 2, row = 3 }
	for _, w in ipairs({ a, b }) do
		H.check("重玩时从基础卡融合银卷心菜", w:plant(2, 3, "Cabbagepult") and w:plant(2, 3, "Marigold"))
		H.eq("冒险金盏花按 7.5 秒冷却", w.cooldowns[2], 7.5)
		H.check("银卷心菜融合直接开放金咖啡豆", w.gold_tool and w:can_gold_coffee(2, 3))
		H.check("金咖啡豆经帧命令升级", Host.apply_cmd(w, coffee) and w:plant_at(2, 3).kind == "GoldCabbage")
		H.eq("升级扣除 1000 钱币", w.money, 2000)
		H.check("同株冷却时拒绝重复扣款", not Host.apply_cmd(w, coffee) and w.money == 2000)
	end
	H.eq("同关同指令保留相同状态哈希", a:hash(), b:hash())
end

do
	local level = H.level { scene = "Roof", pre = {
		{ id = "GoldPot", col = 3, row = 2 }, { id = "GoldCabbage", col = 3, row = 2 },
		{ id = "GoldPot", col = 3, row = 3 }, { id = "GoldCorn", col = 3, row = 3 },
	} }
	level.money = 6000
	local w = require("src.battle.world").new(level)
	w.gold_tool = true
	local cabbage, corn = w:plant_at(3, 2), w:plant_at(3, 3)
	local dt = 1 / 60
	local walker = H.spawn(w, "NormalZombie", 3)
	local shield = H.spawn(w, "DoorZombie", 2)
	local bucket = H.spawn(w, "BucketZombie", 4)
	for _, z in ipairs(w.zombies) do
		z.x, z.freeze_timer = w.board:col_center(8), 6
	end
	H.check("点金玉米联动金花盆上的金卷心菜，等待各自的出手帧",
		w:gold_coffee(3, 3) and #w.projectiles == 0 and corn.anim == "shoot3"
		and cabbage.anim == "supershoot" and w.money == 3000)
	H.tick(w, 18 * dt)
	H.eq("金卷心菜在第 19 帧前仍未发射", #w.projectiles, 0)
	H.tick_once(w)
	H.check("金卷心菜在第 19 帧向三路各发一颗", #w.projectiles == 3
		and w.projectiles[1].kind == "gold_cabbage")
	H.tick(w, 19 * dt)
	H.eq("金玉米在第 39 帧前没有释放小金炮弹", #w.projectiles, 3)
	H.tick_once(w)
	for release = 1, 4 do
		if release > 1 then H.tick(w, 9 * dt) end
		local shots, latest = 0
		for _, shot in ipairs(w.projectiles) do
			if shot.kind == "gold_bomb" then shots, latest = shots + 1, shot end
		end
		H.eq("金玉米按次序发射小金炮弹 " .. release, shots, release)
		H.check("炮弹离手的动画帧保留炮口位置 " .. release,
			latest and latest.x == latest.start_x and latest.y == latest.start_y)
	end
	H.tick(w, 49 * dt)
	H.check("金卷心菜斩杀普僵和持门者，铁桶先扣本次投掷伤害",
		walker.state == "die" and shield.state == "die" and bucket.armor_hp == 940)
end

do
	local w = H.world { scene = "Roof" }
	w.money, w.gold_tool = 3000, true
	w:place_preplant { id = "GoldCorn", col = 4, row = 3 }
	local center = H.spawn(w, "DoorZombie", 3)
	local adjacent = H.spawn(w, "BucketZombie", 4)
	local outside = H.spawn(w, "BucketZombie", 2)
	for _, zombie in ipairs(w.zombies) do
		zombie.x, zombie.freeze_timer = w.board:col_center(9), 6
	end
	outside.x = outside.x - w.board.cw * 2.1
	center.hp, center.max_hp = center.hp + 1000, center.max_hp + 1000
	H.check("金玉米可单独使用大招", w:gold_coffee(4, 3))
	H.tick(w, 145 / 60)
	H.check("小金炮弹分别结算铁门和本体，爆炸伤及正相邻行",
		center.armor2_hp == 650 and center.hp == center.max_hp - 900 and adjacent.armor_hp == 650)
	H.eq("爆心两 Unity 单位外的斜向目标无伤", outside.hp, outside.max_hp)
end

do
	local w = H.world { scene = "Roof" }
	local board = w.board
	local corn = w:place_preplant { id = "GoldCorn", col = 1, row = 3 }
	local aim = H.spawn(w, "BucketZombie", 3)
	aim.x, aim.freeze_timer = board:col_center(3), 6
	w:release_gold_power(corn, Rules.plants.GoldCorn)
	local shot = assert(w.projectiles[1])
	local unit_x, unit_y = board.cw / 1.35, board.ch / 1.45
	local muzzle_x = corn.x + 0.0264 * unit_x
	local muzzle_y = board:physics_y(corn.x, corn.y) - 0.9702 * unit_y
	local aim_x, aim_y, _, box_height = w:lob_body_box(aim)
	aim_y = board:physics_y(aim.x, aim_y - box_height / 2)
	local gravity = 9.81 * 1.5 * unit_y
	local vx = (aim_x - muzzle_x) / 1.5
	local vy = (aim_y - muzzle_y) / 1.5 - gravity * 1.5 / 2
	-- 斜面上的相对位移是各物理步速度之和，由首次低于阈值的整步给出爆心。
	local step = 0.02
	local ground = board:row_bottom(3) - 0.5 * unit_y
	local gap = muzzle_y - board:physics_y(muzzle_x, ground)
	local relative_vy = vy + vx * 0.22 * unit_y / unit_x + gravity * step / 2
	local crossing = (-relative_vy + math.sqrt(relative_vy ^ 2 - 2 * gravity * gap)) / gravity
	local elapsed = (crossing // step + 1) * step
	local x = muzzle_x + elapsed * vx
	local y = muzzle_y + elapsed * (vy + gravity * (elapsed + step) / 2) - board:physics_y(x, 0)
	H.near("小金炮弹从炮口发射", shot.x, muzzle_x)
	H.near("小金炮弹初始高度包含屋顶坡度", board:physics_y(shot.x, shot.y), muzzle_y)
	w:update_projectiles(1.5)
	H.check("小金炮弹穿过僵尸时继续下落",
		w.projectiles[1] == shot and aim.hp == aim.max_hp)
	H.near("小金炮弹经过瞄准时点的碰撞框顶边中心", shot.x, aim_x)
	H.near("先加速再位移造成离散高度差", board:physics_y(shot.x, shot.y), aim_y + gravity * 1.5 * step / 2)
	aim.x = x + 3 * unit_x
	local edge = H.spawn(w, "BucketZombie", 3)
	local miss = H.spawn(w, "BucketZombie", 3)
	local adjacent = H.spawn(w, "BucketZombie", 4)
	local distant = H.spawn(w, "BucketZombie", 5)
	edge.x, miss.x = x - 2.25 * unit_x, x - 2.32 * unit_x
	adjacent.x, distant.x = x, x
	-- 原版写入弹体的攻击伤害可变化，HitLand 对爆圈传入固定 450。
	shot.dmg = 675
	w:update_projectiles(elapsed - 1.5)
	H.check("跨过高度阈值的当步仍保留炮弹", #w.projectiles == 1 and shot.y > ground and edge.hp == edge.max_hp)
	w:update_projectiles(step - 0.001)
	H.check("两次物理采样之间炮弹停在上步的位置", #w.projectiles == 1 and shot.y > ground)
	w:update_projectiles(0.001)
	H.check("屋顶斜坡爆炸命中脚点在圈外但碰撞框擦过圆边的目标",
		edge.hp == edge.max_hp - 450 and miss.hp == miss.max_hp)
	H.check("小金炮弹只按原落点结算并限制为本行和相邻行",
		adjacent.hp == adjacent.max_hp - 450 and distant.hp == distant.max_hp and aim.hp == aim.max_hp)
	local blasts = 0
	for _, event in ipairs(w.events) do
		if event.type == "explode" then
			blasts = blasts + 1
			H.near("小金炮弹以物理步记录的横坐标为爆心", event.x, x)
			H.near("爆心保留越过斜坡阈值后的实际高度", event.y, y)
		end
	end
	H.eq("落地的小金炮弹只生成一次爆炸", blasts, 1)
end

do
	local w = H.world { scene = "Roof" }
	local board = w.board
	local corn = w:place_preplant { id = "GoldCorn", col = 7, row = 3 }
	w.zombie_bite_rng = function() return 301 end
	local target = H.spawn(w, "BucketZombie", 3)
	target.x = board:col_center(7.5)
	w:update_zombies(1 / 60)
	local aim_x = w:lob_body_box(target)
	w:update_projectiles(0.015)
	w:release_gold_power(corn, Rules.plants.GoldCorn)
	local shot = assert(w.projectiles[1])
	-- 使用快走首段的两端斜率，采样铁桶在首个逻辑步推进的 0.65 片段帧。
	local t = 0.65 / 23
	local u = 1 - t
	local stride = (3 - 2 * t) * t * t * 0.28734178 + t * u * u * 23 * 0.01249312
		- u * t * t * 23 * 0.01113924
	local predicted_x = aim_x - (0.79 * 0.30 / 0.31) * stride * 60 * 1.5 * board.cw / 1.35
	H.eq("近处目标仍按一秒半预判小金炮弹", shot.travel, 1.5)
	target.x, target.freeze_timer = board:col_center(10), 5
	w:update_projectiles(0.004)
	H.eq("离手后的首个物理步沿用棋盘时钟", shot.x, shot.start_x)
	w:update_projectiles(0.001)
	H.near("棋盘进入下一物理步时炮弹首次移动", shot.x, shot.start_x + (predicted_x - shot.start_x) * 0.02 / 1.5)
	w:update_projectiles(1.48)
	H.near("目标移动或冻结后，小金炮弹仍经过发射时预判的位置", shot.x, predicted_x, 1e-5)
end

do
	local w = H.world { scene = "Roof" }
	w.money = 3000
	local marigold = w:place_preplant { id = "Marigold", col = 3, row = 2 }
	local pot = w:place_preplant { id = "SilverPot", col = 3, row = 3 }
	local dt = 1 / 60
	local roll = 20
	w.rng = function(limit)
		return limit == 100 and roll or limit
	end
	for _ = 1, 1499 do w:update_plants(dt) end
	H.check("金盏花与银盆首轮从 25 秒倒计时开始", #w.suns == 0
		and not marigold.coin_release_left and not pot.coin_release_left)
	w:update_plants(dt)
	H.check("金盏花与银盆分别重抽下一周期", marigold.coin_timer == 27 and pot.coin_timer == 27.5)
	for _ = 1, 29 do w:update_plants(dt) end
	H.eq("出币动画前 29 帧未掉钱币", #w.suns, 0)
	w:update_plants(dt)
	H.check("半秒出金币 300 与小银币 25", #w.suns == 2 and w.suns[1].coin and w.suns[1].value == 25
		and w.suns[2].coin and w.suns[2].value == 300)
	for _, sample in ipairs({ { 1, 300 }, { 21, 100 }, { 95, 100 }, { 96, 1000 }, { 100, 1000 } }) do
		roll = sample[1]
		marigold.coin_timer = dt
		for _ = 1, 31 do w:update_plants(dt) end
		H.eq("金盏花按抽样档位出币 " .. roll, w.suns[#w.suns].value, sample[2])
	end
end

do
	local level = H.level { scene = "Roof", deck = { "Marigold" }, auto_sun = true }
	level.adventure, level.money = true, 99990
	local w = require("src.battle.world").new(level)
	w:place_preplant { id = "Pot", col = 3, row = 2 }
	w:place_preplant { id = "Marigold", col = 3, row = 2 }
	local twin = H.plant(w, "Marigold", 3, 2)
	H.check("第 42 关可在花盆上叠种双子金盏花", twin.kind == "TwinMarigold" and twin.on.kind == "Pot")
	local dt, rolls = 1 / 60, { 21, 96 }
	w.rng = function(limit)
		if limit == 100 then return table.remove(rolls, 1) end
		return 1
	end
	for _ = 1, 1199 do w:update_plants(dt) end
	H.check("双子金盏花首轮等待二十秒", not twin.coin_release_left and #w.suns == 0)
	w:update_plants(dt)
	H.check("双子金盏花倒计时结束时开始发亮，下一轮最短十八秒",
		twin.coin_timer == 18 and twin.production_bright_at == w.time and twin.coin_release_left == 0.5)
	for _ = 1, 29 do w:update_plants(dt) end
	H.eq("双子金盏花在发亮半秒前还没有出币", #w.suns, 0)
	w:update_plants(dt)
	local silver, diamond = w.suns[1], w.suns[2]
	H.check("半秒后同帧掉落两枚各自抽样的钱币", #w.suns == 2 and silver.coin and diamond.coin
		and silver.value == 100 and diamond.value == 1000 and #rolls == 0)
	H.check("钱币尚在抛落时无法手动拾取", not w:click(silver.x, silver.y) and w.money == 99990)
	local start_y = w.board:screen_y(silver.x, silver.y)
	for _ = 1, 35 do w:update_suns(dt) end
	H.check("第 35 帧钱币仍未越过落地线", silver.vy and diamond.vy and w.money == 99990)
	w:update_suns(dt)
	H.check("第 36 帧钱币越过落地线，仍未入账", not silver.vy and not diamond.vy and w.money == 99990)
	H.near("屋顶位置换算保留钱币抛体的实际落点", w.board:screen_y(silver.x, silver.y),
		start_y + 0.56 * w:adventure_sun_unit_y())
	local x, scale = silver.x, silver.auto_scale
	w:update_suns(dt)
	H.check("落地后向钱币栏移动，远处保留原大小", silver.x > x and silver.auto_scale == scale)
	H.tick(w, 1)
	H.check("抵达后两枚钱币自动到账并按 99999 封顶", #w.suns == 0 and w.money == 99999)
end

H.section("巨人投掷小鬼")
do
	local function pea(w, zombie, damage)
		w.projectiles[1] = { kind = "pea", row = zombie.row, x = zombie.x - 16, y = zombie.y - 65, dmg = damage }
		w:update_projectiles(1 / 60)
		w.projectiles[1] = nil
	end
	local w = H.world { scene = "Day" }
	local giant = H.spawn(w, "Gargantuar", 3)
	giant.x = w.board:col_center(9)
	giant.wave = 3
	pea(w, giant, giant.max_hp / 2)
	H.check("恰好半血时巨人仍然携带小鬼", not giant.imp_thrown and #w.zombies == 1)
	pea(w, giant, 1)
	local x = giant.x
	H.check("右侧巨人跌破半血进入投掷动作", giant.state == "throw" and #w.zombies == 1)
	for _ = 1, 134 do w:update_zombies(1 / 60) end
	H.check("巨人停步蓄势，出手前没有生成小鬼", giant.x == x and #w.zombies == 1)
	w:update_zombies(1 / 60)
	local imp = w.zombies[2]
	H.check("第 135 帧同一行的小鬼离手，未登记为波次生成的僵尸",
		giant.imp_thrown and imp and imp.kind == "ImpZombie" and imp.state == "thrown" and imp.row == 3 and imp.wave == nil)
	if imp then
		local start_x = imp.x
		H.near("离手位置采用巨人的 Shoot 挂点", start_x, x - 3.097 / 1.35 * w.board.cw)
		pea(w, imp, 20)
		H.eq("普通子弹穿过腾空的小鬼", imp.hp, imp.max_hp)
		for _ = 1, 30 do w:update_zombies(1 / 60) end
		H.near("右侧起抛的小鬼半秒前移 1.5 Unity 单位", imp.x, start_x - 1.5 / 1.35 * w.board.cw)
		H.near("小鬼腾空高度按发射初速和重力推进", imp.imp_height, 1.4375)
		for _ = 1, 34 do w:update_zombies(1 / 60) end
		H.eq("仍在空中时小鬼不开始落地动作", imp.state, "thrown")
		w:update_zombies(1 / 60)
		H.check("小鬼下降触地后切换落地动作", imp.state == "land" and not imp.imp_height)
		local land_x = imp.x
		pea(w, imp, 20)
		H.eq("落地动作期间普通子弹可以击中小鬼", imp.hp, imp.max_hp - 20)
		for _ = 1, 20 do w:update_zombies(1 / 60) end
		H.check("落地趔趄 20 帧后恢复行走", imp.state == "walk"
			and math.abs(imp.x - (land_x - 0.5 / 1.35 * w.board.cw)) < 1e-6)
	end
	pea(w, giant, 20)
	for _ = 1, 180 do w:update_zombies(1 / 60) end
	H.eq("巨人继续受伤时只投掷一次", #w.zombies, 2)

	local left = H.spawn(w, "Gargantuar", 2)
	left.x = w.board.left + 6.25 * w.board.cw
	pea(w, left, left.max_hp / 2 + 1)
	H.check("第七列未越过原版起抛边界的巨人仍携带小鬼", not left.imp_thrown and left.state == "walk")
	local dead = H.spawn(w, "Gargantuar", 4)
	dead.x = w.board:col_center(9)
	pea(w, dead, dead.max_hp / 2 + 1)
	pea(w, dead, dead.hp)
	for _ = 1, 180 do w:update_zombies(1 / 60) end
	H.eq("蓄势中死亡的巨人不会生成小鬼", #w.zombies, 3)

	local roof = H.world { scene = "Roof" }
	local red = H.spawn(roof, "RedGargantuar", 3)
	red.x = roof.board:col_center(9)
	pea(roof, red, 3001)
	H.check("红眼巨人有 6000 韧性且低于半血时进入投掷动作",
		red.max_hp == 6000 and red.hp == 2999 and red.state == "throw")
	for _ = 1, 135 do roof:update_zombies(1 / 60) end
	H.check("红眼巨人第 135 帧抛出同一行的小鬼",
		red.imp_thrown and roof.zombies[2] and roof.zombies[2].kind == "ImpZombie" and roof.zombies[2].row == 3)
end

H.section("武装巨人的落锤与保龄球")
do
	local dt = 1 / 60
	local w = H.world { scene = "Day" }
	local giant = H.spawn(w, "SuperGargantuar", 3)
	giant.x, giant.armored_speed = w.board:col_center(9), 1
	local nut = H.plant(w, "WallNut", 7, 3)
	local spike = H.plant(w, "SpikeRock", 8, 3)
	local other_row = H.plant(w, "TallNut", 8, 2)
	local enemy = H.spawn(w, "RedGargantuar", 3)
	enemy.x, enemy.charmed = spike.x, true
	local start_x, spike_hp = giant.x, spike.hp
	w:update_zombies(dt)
	for _ = 1, 122 do w:update_zombies(dt) end
	H.check("武装巨人搜寻前方两格的碰撞体，落锤前保持原位",
		giant.state == "attack" and giant.x == start_x and not nut._removed and #w.zombies == 2)
	w:update_zombies(dt)
	H.check("第 123 步落锤，碾掉前排坚果，对地刺王扣 50 且不波及隔行",
		nut._removed and spike.hp == spike_hp - 50 and other_row.hp == other_row.max_hp)
	H.eq("落锤对同行的对立僵尸造成 3600 伤害", enemy.hp, enemy.max_hp - 3600)
	local valid = #w.zombies >= 3 and #w.zombies <= 5
	for i = 3, #w.zombies do
		local imp = w.zombies[i]
		local offset = (start_x - imp.x) / w.board.cw * 1.35
		valid = valid and imp.kind == "ImpZombie" and imp.row == 3 and imp.state == "walk"
			and imp.wave == nil and offset >= 2 - 1e-9 and offset <= 4 + 1e-9
	end
	H.check("每次砸击召出 1–3 只同行地面小鬼，出生点在身前 2–4 Unity 单位", valid)

	local ball_world = H.world { scene = "Day" }
	local ball_giant = H.spawn(ball_world, "SuperGargantuar", 3)
	ball_giant.x, ball_giant.armored_speed = ball_world.board:col_center(9), 1
	ball_world:damage_lob_target({ kind = "cabbage", dmg = 28000 }, ball_giant)
	H.check("普通高伤害可超过 5000，本体恰好半血时继续行走",
		ball_giant.armor_hp == 0 and ball_giant.hp == 4000 and ball_giant.state == "walk")
	ball_world:damage_lob_target({ kind = "cabbage", dmg = 1 }, ball_giant)
	H.check("右侧本体跌破半血后停止前进并投掷", ball_giant.state == "throw" and ball_giant.hp == 3999)
	for _ = 1, 112 do ball_world:update_zombies(dt) end
	H.eq("投掷第 112 步仍未出手", #ball_world.projectiles, 0)
	ball_world:update_zombies(dt)
	H.eq("投掷第 113 步放出保龄球", #ball_world.projectiles, 1)
	for _ = 1, 60 do ball_world:update_projectiles(dt) end
	H.eq("保龄球飞过 1 秒仍未落地", #ball_world.zombies, 1)
	for _ = 1, 20 do ball_world:update_projectiles(dt) end
	local roller = ball_world.zombies[2]
	H.check("保龄球落地后生成同路机械保龄球僵尸",
		roller and roller.kind == "MachineNutZombie" and roller.row == 3
		and roller.x < ball_world.board:col_center(5) and #ball_world.projectiles == 0)
	ball_world:damage_lob_target({ kind = "cabbage", dmg = 1 }, ball_giant)
	for _ = 1, 140 do ball_world:update_zombies(dt) end
	H.eq("武装巨人只能投出一颗保龄球", #ball_world.projectiles, 0)

	local left = H.spawn(ball_world, "SuperGargantuar", 4)
	left.x = ball_world.board.left + 6.25 * ball_world.board.cw
	ball_world:damage_lob_target({ kind = "cabbage", dmg = 28001 }, left)
	H.eq("起抛边界左侧跌破一半本体后仍行走", left.state, "walk")
	local armor = H.spawn(ball_world, "SuperGargantuar", 2)
	ball_world.hammer_strike = { x = armor.x, y = armor.y - 65 }
	ball_world:resolve_hammer()
	H.eq("一锤秒杀类伤害最多扣 5000 点韧性", armor.hp, armor.max_hp - 5000)
	ball_world:damage_lob_target({ kind = "butter", dmg = 0 }, armor)
	H.near("黄油定身从 4 秒减为 2 秒", armor.butter_timer, 2)
	ball_world:hit_ice_shroom(armor)
	H.near("寒冰菇冻结从 4 秒减为 2 秒", armor.freeze_timer, 2)
	H.near("冻结附带寒冷先按冻结结果加 10 秒，然后减半", armor.slow_timer, 6)
	ball_world:jalapeno_fire(2, armor.x, "Jalapeno", 1000)
	H.eq("火线灰化按正常血池扣韧性", armor.hp, armor.max_hp - 6020)
	armor.hp = armor.armor_hp + 500
	local remaining = armor.hp
	ball_world:jalapeno_fire(2, armor.x, "Jalapeno", 1000)
	H.check("本体低于火线伤害时仍结算防具，投球只由本体受伤触发",
		armor.hp == remaining - 1000 and armor.state == "walk")

	local umbrella = H.plant(ball_world, "CornUmbrella", 6, 2)
	armor.x, armor.butter_timer = umbrella.x, nil
	ball_world:update_plants(dt)
	H.check("武装巨人受黄油伞伤害和减半的定身，横坐标保持不变",
		armor.x == umbrella.x and armor.hp == remaining - 1040 and armor.butter_timer == 1)
	ball_world:apply_instant_extra(umbrella, { extra = { "charm" } }, { armor })
	H.check("武装巨人免疫魅惑", not armor.charmed)

	armor.hp, armor.armor_hp = 10, 0
	ball_world.projectiles[1] = { kind = "pea", row = 2, x = armor.x - 16, y = armor.y - 65, dmg = 20, charm = true }
	ball_world:update_projectiles(dt)
	H.eq("带魅惑的致死弹仍按正常伤害击杀武装巨人", armor.state, "die")
end

H.section("机械巨人")
do
	local w = H.world { scene = "Night" }
	local giant = H.spawn(w, "IronGargantuar", 3)
	giant.x = w.board:col_center(6)
	giant.hp = giant.max_hp / 3 + 20
	local function pea(damage)
		w.projectiles[1] = { kind = "pea", row = giant.row, x = giant.x - 16, y = giant.y - 65, dmg = damage }
		w:update_projectiles(1 / 60)
	end
	pea(20)
	H.check("机械巨人恰好剩三分之一韧性时保留头颅", giant.metal and giant.hp == giant.max_hp / 3)
	pea(1)
	H.check("普通受击降到三分之一以下时机械头颅脱落",
		not giant.metal and giant.hp == giant.max_hp / 3 - 1 and giant.state == "walk")
	local magnet = w:place_preplant { id = "Magnetshroom", col = 5, row = 3 }
	w:update_plant_tags(magnet, Rules.plants.Magnetshroom, 1 / 60)
	H.check("磁力菇遇到已掉头的机械巨人时保持就绪", magnet.magnet_timer == 0 and not H.has_event(w, "magnet"))
end

do
	local w = H.world { scene = "Day" }
	local giant = H.spawn(w, "IronGargantuar", 3)
	local spike = w:place_preplant { id = "FireSpikeRock", col = 5, row = 3 }
	local nearby = w:place_preplant { id = "SpikeRock", col = 5, row = 4 }
	giant.x = spike.x + 20
	for _ = 1, 20 do w:update_zombies(1 / 60) end
	H.check("机械巨人通过火焰地刺王，一次连续接触只扣 150 韧性",
		not spike._removed and spike.hp == spike.max_hp - 150 and giant.x < spike.x + 20)
	giant.x = spike.x - 1.5 * w.board.cw
	w:update_zombies(1 / 60)
	giant.x = spike.x + 20
	w:update_zombies(1 / 60)
	H.eq("离开后重新接触同一株地刺王再扣 150 韧性", spike.hp, spike.max_hp - 300)
	H.eq("机械巨人的碾压范围只覆盖同行", nearby.hp, nearby.max_hp)
end

do
	local w = H.world { scene = "Roof" }
	local pot = w:place_preplant { id = "Pot", col = 5, row = 3 }
	local nut = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	local shell = w:place_preplant { id = "CactusPumpkin", col = 5, row = 3 }
	local giant = H.spawn(w, "IronGargantuar", 3)
	giant.x = nut.x + 0.9 * w.board.cw / 1.35
	w:update_zombies(1 / 60)
	H.check("屋顶层叠植物的边缘接触机械巨人时逐层碾压",
		pot._removed and nut._removed and shell._removed and not w:plant_at(5, 3))
	local bamboo = w:place_preplant { id = "Bamboo", col = 4, row = 3 }
	giant.x = bamboo.x + 20
	w:update_zombies(1 / 60)
	H.check("抗压植物扣 500 韧性并让机械巨人后退",
		bamboo.hp == bamboo.max_hp - 500 and giant.x > bamboo.x + w.board.cw / 2)
end

do
	local w = H.world { scene = "Roof" }
	local nut = w:place_preplant { id = "WallNut", col = 4, row = 3 }
	local giant = H.spawn(w, "IronGargantuar", 3)
	giant.x = nut.x + 20
	local height_unit = w.board.ch / w.board:unity_row_height()
	giant.roof_shadow_y = w.board:physics_y(giant.x, giant.y) - 2.2 * height_unit
	w:update_zombies(1 / 60)
	H.check("机械巨人与屋顶植物的横向距离很近，高度分离时仍可保留植物", not nut._removed)
	giant.roof_shadow_y = w.board:physics_y(giant.x, giant.y) - w.board:roof_zombie_lift()
	w:update_zombies(1 / 60)
	H.check("机械巨人恢复地面高度后才压碎植物", nut._removed)
end

do
	local w = H.world { scene = "Day" }
	local giant = H.spawn(w, "IronGargantuar", 3)
	local ally = H.spawn(w, "DoorZombie", 3)
	local far = H.spawn(w, "NormalZombie", 3)
	giant.x = w.board:col_center(5)
	ally.x, ally.charmed, ally.butter_timer = giant.x - 0.85 * w.board.cw / 1.35, true, 1
	far.x, far.charmed, far.butter_timer = giant.x + 1.6 * w.board.cw / 1.35, true, 1
	local x = giant.x
	local armor = ally.armor2_hp
	for _ = 1, 6 do w:update_zombies(1 / 60) end
	H.check("机械巨人的碰撞框接触魅惑僵尸时不停步，0.1 秒内结算五次接触伤害",
		giant.x < x and giant.state == "walk" and ally.hp == ally.max_hp - 100 and ally.armor2_hp == armor)
	H.eq("未与机械巨人碰撞的同排对手不受碾压", far.hp, far.max_hp)
end

H.section("普通巨人砸击")
do
	local w = H.world { scene = "Day" }
	local nut = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	local giant = H.spawn(w, "Gargantuar", 3)
	giant.x = nut.x + 2.08 * w.board.cw / 1.35
	w:update_zombies(1 / 60)
	H.check("坚果格心在砸击区外，边缘相交时仍触发抬锤", giant.state == "attack")
	for _ = 1, 110 do w:update_zombies(1 / 60) end
	H.check("落锤压碎边缘进入砸击区的坚果", nut._removed)
end

do
	local w = H.world { scene = "Day" }
	local nut = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	local giant = H.spawn(w, "Gargantuar", 3)
	giant.x = nut.x + 1.98 * w.board.cw / 1.35
	w:update_zombies(1 / 60)
	H.check("宽碰撞框进入砸击区后开始抬锤", giant.state == "attack")
	w:remove_plant(nut, "shovel")
	local jalapeno = w:place_preplant { id = "Jalapeno", col = 5, row = 3 }
	for _ = 1, 110 do w:update_zombies(1 / 60) end
	H.check("落锤时窄碰撞框与砸击区脱离则留在场上", not jalapeno._removed)
end

do
	local w = H.world { scene = "Roof" }
	local pot = w:place_preplant { id = "Pot", col = 3, row = 3 }
	local nut = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local giant = H.spawn(w, "Gargantuar", 3)
	giant.x = nut.x + w.board.cw
	w:update_zombies(1 / 60)
	H.check("同一屋顶坡面上的碰撞框进入砸击区", giant.state == "attack")
	for _ = 1, 109 do w:update_zombies(1 / 60) end
	giant.roof_shadow_y = giant.roof_shadow_y - 1.3 * w.board.ch / w.board:unity_row_height()
	w:update_zombies(1 / 60)
	H.check("屋顶实时高度使碰撞框在落锤时分离", not pot._removed and not nut._removed)
end

do
	local w = H.world { scene = "Day" }
	local nut = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	local shell = w:place_preplant { id = "CactusPumpkin", col = 5, row = 3 }
	local spike = w:place_preplant { id = "SpikeRock", col = 4, row = 3 }
	local far = w:place_preplant { id = "WallNut", col = 3, row = 3 }
	local behind = w:place_preplant { id = "WallNut", col = 6, row = 3 }
	local adjacent = w:place_preplant { id = "WallNut", col = 5, row = 4 }
	local giant = H.spawn(w, "Gargantuar", 3)
	giant.x = nut.x + w.board.cw * 0.3
	local x = giant.x
	w:update_zombies(1 / 60)
	H.check("巨人从接触距离外停步抬锤", giant.state == "attack" and giant.x == x and shell.hp == shell.max_hp)
	for _ = 1, 109 do w:update_zombies(1 / 60) end
	H.check("砸击前未扣目标和相邻地刺王的韧性",
		not shell._removed and not nut._removed and spike.hp == spike.max_hp)
	w:update_zombies(1 / 60)
	H.check("落锤直接压碎命中格的南瓜与内层坚果", shell._removed and nut._removed)
	H.eq("同次落锤只为被压碎的两层植物发出残影事件", #H.events(w, "plant_crushed"), 2)
	H.eq("同一锤对另一格的地刺王造成 50 点伤害", spike.hp, spike.max_hp - 50)
	H.check("锤击仅覆盖前方范围内的同行植物", not far._removed and not behind._removed and not adjacent._removed)
	for _ = 1, 59 do w:update_zombies(1 / 60) end
	H.check("落锤后收锤期间不会重复伤害", giant.state == "attack" and spike.hp == spike.max_hp - 50)
	w:update_zombies(1 / 60)
	H.check("仍有目标时巨人每 170 帧衔接下一次砸击", giant.state == "attack" and giant.smash_elapsed == 0)
	for _ = 1, 109 do w:update_zombies(1 / 60) end
	H.eq("第二次砸击仍在落锤前保持原韧性", spike.hp, spike.max_hp - 50)
	w:update_zombies(1 / 60)
	H.eq("第二次落锤再次扣 50 韧性", spike.hp, spike.max_hp - 100)
end

do
	local w = H.world { scene = "Roof" }
	local pot = w:place_preplant { id = "Pot", col = 5, row = 3 }
	local nut = w:place_preplant { id = "ObsidianWallNut", col = 5, row = 3 }
	local giant = H.spawn(w, "Gargantuar", 3)
	giant.x = nut.x + w.board.cw * 0.3
	w:update_zombies(1 / 60)
	for _ = 1, 110 do w:update_zombies(1 / 60) end
	H.check("抗压植物只扣 500 韧性，压碎下层花盆时不会连带移除",
		nut.hp == nut.max_hp - 500 and w:plant_at(5, 3) == nut and pot._removed and not nut.on)
end

do
	local w = H.world { scene = "Day" }
	local nut = w:place_preplant { id = "WallNut", col = 5, row = 3 }
	local giant = H.spawn(w, "Gargantuar", 3)
	giant.x = nut.x + 16
	w:update_zombies(1 / 60)
	w:remove_plant(nut, "shovel")
	local replacement = w:place_preplant { id = "TallNut", col = 5, row = 3 }
	giant.freeze_timer = 0.25
	for _ = 1, 15 do w:update_zombies(1 / 60) end
	H.check("巨人被冻结时保留待落锤动作", giant.smash_elapsed == 0 and not replacement._removed)
	for _ = 1, 110 do w:update_zombies(1 / 60) end
	H.check("落锤时按当前场地命中替换植物", replacement._removed)
	for _ = 1, 44 do w:update_zombies(1 / 60) end
	H.eq("目标消失后巨人仍收锤到退出点", giant.state, "attack")
	w:update_zombies(1 / 60)
	H.eq("动作第 155 帧可恢复行进", giant.state, "walk")
end

do
	local w = H.world { scene = "Day" }
	local nut = w:place_preplant { id = "WallNut", col = 8, row = 3 }
	local giant = H.spawn(w, "Gargantuar", 3)
	giant.x = w.board:col_center(9)
	w:update_zombies(1 / 60)
	w.projectiles[1] = { kind = "pea", row = 3, x = giant.x - 16, y = giant.y - 65, dmg = 1600 }
	w:update_projectiles(1 / 60)
	H.check("砸击中跌破半血先排队投掷", giant.state == "attack" and giant.imp_throw_elapsed == 0)
	for _ = 1, 110 do w:update_zombies(1 / 60) end
	H.check("排队投掷期间完成本次落锤", nut._removed and #w.zombies == 1)
	for _ = 1, 45 do w:update_zombies(1 / 60) end
	H.check("到退出点才开始投掷动作", giant.state == "throw"
		and giant.imp_throw_elapsed == 0 and not giant.smash_elapsed)
end

do
	local w = H.world { scene = "Day" }
	local giant = H.spawn(w, "Gargantuar", 3)
	local opponent = H.spawn(w, "DoorZombie", 3)
	local distant = H.spawn(w, "NormalZombie", 3)
	giant.charmed = true
	giant.x = w.board:col_center(5)
	opponent.x = giant.x + 2.08 * w.board.cw / 1.35
	distant.x = giant.x + 2.4 * w.board.cw / 1.35
	opponent.freeze_timer = 5
	distant.freeze_timer = 5
	opponent.hp, opponent.max_hp = 3500, 3500
	local shield = opponent.armor2_hp
	w:update_zombies(1 / 60)
	H.check("魅惑巨人向右查询对立僵尸的碰撞框边缘", giant.state == "attack")
	for _ = 1, 109 do w:update_zombies(1 / 60) end
	H.eq("魅惑巨人砸击右侧僵尸前没有持续啃咬伤害", opponent.hp, 3500)
	w:update_zombies(1 / 60)
	H.check("魅惑巨人落锤绕过另一阵营的铁门并造成 1800 点伤害",
		opponent.hp == 1700 and opponent.armor2_hp == shield)
	H.eq("魅惑巨人落锤不波及碰撞框在砸击区外的同排对手", distant.hp, distant.max_hp)
end

H.section("毁灭大喷菇")
do
	local w = H.world({ scene = "Night", deck = { "FumeShroom", "DoomShroom" } })
	w.level.adventure = true
	assert(w:plant(2, 3, "FumeShroom"))
	H.check("在大喷菇上叠种毁灭菇可融合", w:plant(2, 3, "DoomShroom"))
	local fume = w:plant_at(2, 3)
	H.eq("融合得到毁灭大喷菇", fume.kind, "DoomFume")
	w.cooldowns.FumeShroom, w.cooldowns.DoomShroom = 0, 0
	assert(w:plant(3, 4, "DoomShroom"))
	H.check("在毁灭菇上叠种大喷菇也可融合",
		w:plant(3, 4, "FumeShroom") and w:plant_at(3, 4).kind == "DoomFume")
	local front = H.spawn(w, "DoorZombie", 3)
	front.x = w.board:col_center(9)
	front.hp, front.armor_hp, front.armor2_hp = 4700, 2200, 2200
	local behind = H.spawn(w, "NormalZombie", 3)
	behind.x = w.board:col_center(1)
	local flank = H.spawn(w, "NormalZombie", 2)
	flank.x = front.x
	local balloon = H.spawn(w, "BalloonZombie", 3)
	balloon.x = front.x
	local friendly = H.spawn(w, "NormalZombie", 3)
	friendly.x, friendly.charmed = front.x, true
	local function advance_plants(frames)
		for _ = 1, frames do
			w.time = w.time + 1 / 60
			w:update_plants(1 / 60)
		end
	end
	advance_plants(120)
	H.eq("等待时不会自动喷击同行", front.hp, 4700)
	local fire = { k = "fire_doom_fume", col = 2, row = 3 }
	H.check("融合后可通过战斗命令手动喷击", Host.apply_cmd(w, fire))
	H.check("重复点击不会排入第二次喷击", not Host.apply_cmd(w, fire))
	advance_plants(20)
	H.eq("喷击事件前一帧尚未造成伤害", front.hp, 4700)
	advance_plants(1)
	H.check("第 21 帧同时对铁门和本体各造成 1800 点伤害",
		front.hp == 1100 and front.armor2_hp == 400)
	H.check("喷击跳过后方、邻行、空中和魅惑目标", behind.hp == behind.max_hp
		and flank.hp == flank.max_hp and balloon.hp == balloon.max_hp and friendly.hp == friendly.max_hp)
	H.check("喷击后植株留场且不留下弹坑", w:plant_at(2, 3) == fume and not w:feature_at(2, 3))
	advance_plants(1778)
	H.check("第 30 秒前一帧仍未装填", not Host.apply_cmd(w, fire))
	advance_plants(1)
	H.check("满 30 秒可再次手动喷击", Host.apply_cmd(w, fire))
	advance_plants(100)
	w.fertilizer_stock = 1
	H.check("可以给满血且正在冷却的毁灭大喷菇施肥", w:fertilize(2, 3))
	advance_plants(29)
	H.check("施肥后仍等待半秒", not Host.apply_cmd(w, fire))
	advance_plants(1)
	H.check("施肥后可在半秒时再次点击喷击", Host.apply_cmd(w, fire))
end

H.section("屋顶玉米炮")
do
	local Adventure = require "src.modes.adventure"
	local picks = {}
	for i, card in ipairs(Adventure.cards(43, 44)) do
		if not card.secondary and (card.kind == "Cornpult" or card.kind == "CobCannon") then
			picks[#picks + 1] = i
		end
	end
	local level = assert(Adventure.plan(44, 43, picks))
	local World = require "src.battle.world"
	level.sun = 1000
	local w = World.new(level)
	local first, second = w:plant_at(4, 3), w:plant_at(5, 3)
	w.wave_clock.countdown = 3600
	assert(w:plant(4, 3, "Cornpult"))
	H.tick(w, 50)
	H.check("冒险玉米炮需要两株相邻玉米投手", not w:can_plant(4, 3, "CobCannon"))
	assert(w:plant(5, 3, "Cornpult"))
	H.check("玉米炮替换两株玉米并保留两盆", w:plant(4, 3, "CobCannon")
		and w:plant_at(4, 3) == w:plant_at(5, 3) and first.occupant == second.occupant)
	local cannon = w:plant_at(4, 3)
	local function advance_plants(frames)
		for _ = 1, frames do
			w.time = w.time + 1 / 60
			w:update_plants(1 / 60)
		end
	end
	H.check("冒险玉米炮刚融合时不能瞄准", not w:cannon_is_ready(4, 3))
	advance_plants(35 * 60)
	H.check("首轮倒计时结束后开始推弹入膛", cannon.anim == "charge" and not w:cannon_is_ready(4, 3))
	advance_plants(64)
	H.check("入膛事件前一帧仍不可瞄准", not w:cannon_is_ready(4, 3))
	advance_plants(1)
	local z = w:spawn_zombie("Gargantuar", 3)
	z.x = w.board:col_center(8)
	local armored = assert(w:spawn_zombie("DoorZombie", 2))
	armored.x = z.x
	armored.hp = 1800 + armored.armor_hp
	local outside = w:spawn_zombie("NormalZombie", 4)
	outside.x = z.x + 2.02 * w.board.cw
	local edge = w:spawn_zombie("NormalZombie", 4)
	edge.x = z.x + 2.25 / 1.35 * w.board.cw
	local friendly = w:spawn_zombie("NormalZombie", 3)
	friendly.x, friendly.charmed = z.x, true
	w:freeze_plant(w:place_preplant { id = "PeaShooter", col = 8, row = 2 })
	w:freeze_plant(w:place_preplant { id = "PeaShooter", col = 5, row = 2 })
	local aimed_at = w.time
	H.check("命令落点与格号不一致时保留已装填的炮弹",
		not Host.apply_cmd(w, { k = "fire_cannon", from_col = 5, from_row = 3, col = 8, row = 3,
			x = math.floor(w.board:col_center(7)), y = math.floor(w.board:row_bottom(3) - w.board.ch / 2) })
		and w:cannon_is_ready(5, 3))
	H.check("可点击玉米炮任意一格，再经 Host 指定落点",
		Host.apply_cmd(w, { k = "fire_cannon", from_col = 5, from_row = 3, col = 8, row = 3 }))
	H.check("瞄准确认后立刻锁定炮位并开始下一轮装填",
		math.abs(cannon.cannon_ready_at - aimed_at - 35 - 65 / 60) < 1e-9 and not w:cannon_is_ready(4, 3))
	H.eq("确认落点时炮弹尚未离膛", #w.projectiles, 0)
	advance_plants(113)
	H.eq("等待入膛状态退出且到离膛事件前一帧", #w.projectiles, 0)
	advance_plants(1)
	H.eq("发射动作第 104 帧生成一枚炮弹", #w.projectiles, 1)
	local shot = w.projectiles[1]
	local board = w.board
	local unit = board.ch / board:unity_row_height()
	local step = Rules.zombie_physics_step
	local start_x, start_y = shot.x, board:physics_y(shot.x, shot.y)
	local hp_before = z.hp
	H.near("炮弹从第 104 帧炮口挂点离膛", (board:physics_y(cannon.x, cannon.y) - start_y) / unit, 3.693)
	H.near("炮口横向偏移取第 104 帧的挂点", (start_x - cannon.x) * 1.35 / board.cw, -0.048)
	w:update_projectiles(step, shot.id)
	H.near("离膛当帧不积分炮弹位移", board:physics_y(shot.x, shot.y), start_y)
	w:update_projectiles(50 * step)
	H.eq("50 次上升物理步横坐标保持在炮口", shot.x, start_x)
	local apex_y = board:physics_y(shot.x, shot.y)
	H.near("五行屋顶一秒内升高 10 Unity 单位", (start_y - apex_y) / unit, 10)
	w:update_projectiles(step)
	H.eq("完成上升后下一物理步转到落点正上方", shot.x, z.x)
	H.near("转列保持物理高度且第一步下降 0.3 Unity 单位",
		(board:physics_y(shot.x, shot.y) - apex_y) / unit, 0.3)
	local target_y = board:physics_y(shot.x, board:row_bottom(3) - board.ch / 2)
	local descent_steps = 1
	while board:physics_y(shot.x, shot.y) + 1.0922364 * unit <= target_y and descent_steps < 100 do
		w:update_projectiles(step)
		descent_steps = descent_steps + 1
	end
	H.check("炮尖首次越过落点后尚未重新检查撞地",
		#w.projectiles == 1 and z.hp == hp_before and w.plant_ice[802].hp == 2000)
	w:update_projectiles(step)
	local explosion = w.events[#w.events]
	H.check("爆炸效果出现在所瞄准的位置",
		explosion and explosion.type == "explode" and explosion.x == z.x
		and explosion.y == w.board:row_bottom(3) - w.board.ch / 2)
	H.eq("玉米炮在指定位置造成 1800 伤害", z.hp, z.max_hp - 1800)
	H.eq("玉米炮灰烬伤害可击杀本体恰好剩 1800 韧性的铁门僵尸", armored.state, "die")
	H.eq("玉米炮可以命中轴点在圆外、身体框伸入圆内的相邻行僵尸", edge.state, "die")
	H.eq("身体框完全在玉米炮爆圈外时保留韧性", outside.hp, outside.max_hp)
	H.eq("玉米炮不会伤害圆内的魅惑僵尸", friendly.hp, friendly.max_hp)
	H.eq("玉米炮落点旁的冰块承受 1800 灰烬伤害", w.plant_ice[802].hp, 200)
	H.eq("玉米炮不伤害屋顶坡面外的远处冰块", w.plant_ice[502].hp, 2000)
	advance_plants(40)
	w.fertilizer_stock = 1
	H.check("给满血装填中的玉米炮施肥可缩短倒计时", w:fertilize(4, 3)
		and math.abs(cannon.cannon_ready_at - w.time - 0.5 - 65 / 60) < 1e-9)
	advance_plants(95)
	H.check("可瞄准同一高度的近处", w:fire_cannon(5, 3, 6, 3))
	advance_plants(114)
	w:update_projectiles((50 + descent_steps) * step)
	H.eq("同一高度的近处炮弹在相同物理步穿过落点", #w.projectiles, 1)
	w:update_projectiles(step)
	H.eq("同一高度的近处炮弹在相同物理步爆炸", #w.projectiles, 0)
	advance_plants(40)
	w.fertilizer_stock = 1
	assert(w:fertilize(4, 3))
	advance_plants(95)
	H.check("施肥后仍须经过入膛才可再次确认落点", w:fire_cannon(5, 3, 9, 3))
	H.check("从副格铲除后两盆仍可种植", Host.apply_cmd(w, { k = "shovel", col = 5, row = 3 })
		and w:plant_at(4, 3) == first and w:plant_at(5, 3) == second
		and not first.occupant and not second.occupant)
	advance_plants(130)
	H.eq("离膛前铲掉玉米炮取消发射", #w.projectiles, 0)
end

H.section("预置玉米炮")
do
	for _, sample in ipairs({
		{ id = 1288, col = 2, row = 3, first_load = 35 },
		{ id = 513, col = 2, row = 6, first_load = 5 },
		{ id = 601, col = 8, row = 5, first_load = 5 },
	}) do
		local w = World.new(assert(Build.plan(sample.id)))
		local ready, cannon = w:cannon_is_ready(sample.col, sample.row)
		H.check("关卡预置保留普通玉米炮", cannon and cannon.kind == "CobCannon")
		H.check("预置玉米炮进入关卡时需要装填", not ready)
		w.time = sample.first_load + 64 / 60
		H.check("预置玉米炮在首次入膛事件前一帧仍不可瞄准", not w:cannon_is_ready(sample.col, sample.row))
		w.time = sample.first_load + 65 / 60
		H.check("预置玉米炮装填后接受玩家指令", Host.apply_cmd(w, {
			k = "fire_cannon", from_col = sample.col, from_row = sample.row,
			col = w.board.cols, row = sample.row,
		}))
		H.near("预置玉米炮发射后恢复 35 秒装填", cannon and cannon.cannon_ready_at - w.time, 35 + 65 / 60)
		H.check("预置玉米炮瞄准后参与帧同步哈希", w:hash())
	end
end

H.section("清理车与失守碰撞")
do
	local w = H.world { scene = "Day" }
	local board = w.board
	local ux = board.cw / 1.35
	local function x(unity_x) return board:col_center(1) + (unity_x + 4.8) * ux end
	local mower = w.mowers[2]
	H.near("开战后清理车根停在 x=-6", mower.x, x(-6))
	local target = H.spawn(w, "NormalZombie", 2)
	target.x = x(-5.24)
	w:update_mowers()
	H.check("普僵碰撞框还没接触草地清理车", not mower.used and target.state ~= "die")

	local charmed = H.spawn(w, "NormalZombie", 2)
	charmed.x, charmed.charmed = x(-6), true
	local bungee = H.spawn(w, "BungiZombie", 2)
	bungee.x, bungee.y = x(-6), board:row_bottom(2)
	local headless = H.spawn(w, "NormalZombie", 2)
	headless.x, headless.headless = x(-6), true
	w:update_mowers()
	H.check("魅惑、蹦极、濒死均不启动停放的清理车", not mower.used)

	target.x = x(-5.29)
	w:tick(1 / 60)
	H.check("未到物理步时即使相交也不启动", not mower.used)
	w:tick(1 / 60)
	H.check("碰撞当步启动并击杀来敌", mower.used and mower.active and target.state == "die")
	bungee = H.spawn(w, "BungiZombie", 2)
	bungee.x, bungee.y = x(-6), board:row_bottom(2)
	w:update_mowers()
	H.near("已启动的清理车每个物理步向右行驶 0.1 单位", mower.x, x(-5.9))
	H.check("行驶后可击杀接触的蹦极和濒死僵尸，魅惑仍被跳过",
		bungee.state == "die" and headless.state == "die" and charmed.state ~= "die")
	local boss = H.spawn(w, "ZombieBoss2", 2)
	boss.x = mower.x
	w:update_mowers()
	H.check("免疫清理车的头目仍存活", boss.state ~= "die" and boss.hp == boss.max_hp)
	mower.x = board:col_center(board.cols) + (4.35 - 0.162 - 0.11) * ux
	w:update_mowers()
	H.check("车轴未超过末列外 4.35 单位时仍在行驶", mower.active)
	w:update_mowers()
	H.check("越过回收边界后保持已使用", mower.used and not mower.active)
end

do
	local w = H.world { scene = "NightPool" }
	local board = w.board
	local water = H.spawn(w, "ZombieDuck", 3)
	local dry = H.spawn(w, "NormalZombie", 2)
	water.x = board:col_center(1) - 0.44 * board.cw / 1.35
	dry.x = water.x
	w:update_mowers()
	H.check("水路清理车使用自己的触发框", w.mowers[3].used and not w.mowers[2].used)
end

do
	local w = H.world { scene = "Roof" }
	local board = w.board
	w.mowers[2].used = true
	local target = H.spawn(w, "NormalZombie", 2)
	target.x = board:col_center(1) - 2.1 * board.cw / 1.35
	w:update_mowers()
	H.eq("车位后方、碰撞体还未进入失守线时继续作战", w.state, "playing")
	target.x = board:col_center(1) - 2.2 * board.cw / 1.35
	w:update_mowers()
	H.eq("碰撞体进入失守区才判负", w.state, "lost")
end

H.section("熔岩海滩")
do
	local level = assert(Build.plan(1311, 42))
	local replay = assert(Build.plan(1311, 42))
	local cells = level.lava_cells or {}
	local seen, valid = {}, true
	for i, cell in ipairs(cells) do
		local key = 100 * cell.col + cell.row
		local other = replay.lava_cells and replay.lava_cells[i]
		valid = valid and not seen[key] and cell.col >= 1 and cell.col <= level.board.cols
			and cell.row >= 1 and cell.row <= level.board.rows and other and cell.col == other.col and cell.row == other.row
		seen[key] = true
	end
	H.check("第 1311 关从全场抽十个不同格子且同种子重放一致", valid and #cells == 10)
	local world = World.new(level)
	H.eq("实际关卡在首秒结算熔岩", world.lava_due, 1)
	H.eq("相同关卡种子的熔岩布局哈希一致", world:hash(), World.new(replay):hash())
	if cells[1] then
		-- 只交换处理顺序，保留种子、初始阵容以及其他关卡数据。
		replay.lava_cells[1], replay.lava_cells[2] = replay.lava_cells[2], replay.lava_cells[1]
		H.check("熔岩格处理顺序参与锁步哈希", world:hash() ~= World.new(replay):hash())
	end
end

do
	local level = H.level { scene = "LavaBeach", speed_mult = 0 }
	level.lava_cells = {
		{ col = 3, row = 1 }, { col = 5, row = 1 }, { col = 7, row = 1 }, { col = 9, row = 1 },
		{ col = 3, row = 2 }, { col = 5, row = 3 },
	}
	local w = World.new(level)
	local pot = w:place_preplant { id = "Pot", col = 3, row = 1 }
	local protected = w:place_preplant { id = "SunFlower", col = 3, row = 1 }
	local nut_pot = w:place_preplant { id = "NutPot", col = 5, row = 1 }
	local on_nut_pot = w:place_preplant { id = "SunFlower", col = 5, row = 1 }
	local bare = w:place_preplant { id = "SunFlower", col = 7, row = 1 }
	local pumpkin = w:place_preplant { id = "Pumpkin", col = 7, row = 1 }
	local fire_nut = w:place_preplant { id = "FireNut", col = 9, row = 1 }
	local air = w:place_preplant { id = "BloverUmbrella", col = 3, row = 2 }
	local underneath = w:place_preplant { id = "SunFlower", col = 3, row = 2 }
	local outside = w:place_preplant { id = "SunFlower", col = 3, row = 4 }
	local x, ux = w.board:col_center(5), w.board.cw / 1.35
	local armored = H.set_zombie_x(H.spawn(w, "DoorZombie", 3), x)
	local crossing = H.set_zombie_x(H.spawn(w, "NormalZombie", 3), x + 1.35 * ux)
	local far = H.set_zombie_x(H.spawn(w, "NormalZombie", 3), x + 1.9 * ux)
	local adjacent = H.set_zombie_x(H.spawn(w, "NormalZombie", 4), x)
	local airborne = H.set_zombie_x(H.spawn(w, "BalloonZombie", 3), x)
	local ally = H.set_zombie_x(H.spawn(w, "NormalZombie", 3), x)
	ally.charmed = true
	H.tick(w, 59 / 60)
	H.check("熔岩首秒前不扣韧性", pot.hp == pot.max_hp and bare.hp == bare.max_hp and armored.hp == armored.max_hp)
	H.tick_once(w)
	H.check("花盆先承受十点并保护上层", pot.hp == pot.max_hp - 10 and protected.hp == protected.max_hp)
	H.check("坚果花盆免伤并保护上层", nut_pot.hp == nut_pot.max_hp and on_nut_pot.hp == on_nut_pot.max_hp)
	H.check("没有花盆时同格地面植物各扣五十点", bare.hp == bare.max_hp - 50 and pumpkin.hp == pumpkin.max_hp - 50)
	H.check("火系和浮空植物免伤，浮空层下的普通植物仍扣血", fire_nut.hp == fire_nut.max_hp
		and air.hp == air.max_hp and underneath.hp == underneath.max_hp - 50 and outside.hp == outside.max_hp)
	H.check("五十点熔岩伤害绕过铁门的二类防具", armored.hp == armored.max_hp - 50
		and armored.armor2_hp == Rules.zombies.DoorZombie.armor2)
	H.check("撞圈命中相邻格边缘和魅惑僵尸，排除远端、邻行和气球", crossing.hp == crossing.max_hp - 50
		and ally.hp == ally.max_hp - 50 and far.hp == far.max_hp and adjacent.hp == adjacent.max_hp
		and airborne.hp == airborne.max_hp)
	H.tick(w, 1)
	H.eq("第二秒再次扣除花盆十点", pot.hp, pot.max_hp - 20)
	pot.hp = 10
	H.tick(w, 1)
	H.check("花盆烧毁后向日葵保留且本次不扣血", pot._removed and w:plant_at(3, 1) == protected
		and not protected.on and protected.hp == protected.max_hp)
	H.tick(w, 1)
	H.eq("后续结算开始灼伤落地的向日葵", protected.hp, protected.max_hp - 50)
end

do
	local w = H.world { scene = "Day" }
	local nut_pot = w:place_preplant { id = "NutPot", col = 5, row = 2 }
	local occupant = w:place_preplant { id = "SunFlower", col = 5, row = 2 }
	local outsider = w:place_preplant { id = "SunFlower", col = 7, row = 2 }
	for _, plant in ipairs({ nut_pot, occupant, outsider }) do
		w:hit_snowball_plant({ dmg = 51 }, plant)
	end
	H.check("坚果花盆和同格植物承伤乘 0.8 后向下取整", nut_pot.hp == nut_pot.max_hp - 40
		and occupant.hp == occupant.max_hp - 40 and outsider.hp == outsider.max_hp - 51)
end

H.finish()
