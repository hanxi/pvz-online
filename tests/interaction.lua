-- 战斗交互与格子：铲子、手套移动、墓碑/弹坑/冰道、升级与两格植物。
package.path = "./?.lua;" .. package.path

local H = require "tests.lib.harness"
local Rules = require "src.battle.rules"
local Host = require "src.battle.host"
local Build = require "src.modes.build"
local Catalog = require "src.data.catalog"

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
	H.tick(w, 0.6)
	local ice
	for _, f in pairs(w.features) do
		if f.kind == "ice" then
			ice = f
		end
	end
	H.check("雪橇车铺冰道", ice ~= nil, ice and (ice.col .. "," .. ice.row) or "nil")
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
	car.x = spikes.x + 5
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
	H.plant(w, "Jalapeno", 3, 1)
	H.tick(w, 1.3)
	H.check("辣椒清掉整行冰道", w:feature_at(2, 1) == nil and w:feature_at(4, 1) == nil)
	H.check("辣椒不清其他行", w:feature_at(3, 2) ~= nil)
	H.check("辣椒不留下弹坑", w:feature_at(3, 1) == nil)
	H.check("高韧性雪橇车也会被火爆辣椒直接炸毁", car.max_hp > 1800 and car.state == "die")
end

do
	local w = H.world({ scene = "Day", speed_mult = 2, features = {
		{ kind = "ice", col = 8, row = 2 },
	} })
	local z = H.spawn(w, "DriverZombie", 2)
	z.x = w.board:col_center(8)
	local x = z.x
	H.tick(w, 0.5)
	H.check("雪橇车入场以 0.52 格每秒行进，冰道和关卡倍率不提速",
		math.abs((x - z.x) / w.board.cw - 0.52 * 0.5) < 1e-6)
	H.tick(w, 3)
	x = z.x
	H.tick(w, 1)
	H.check("雪橇车入场三秒后以 0.15 格每秒行进",
		math.abs((x - z.x) / w.board.cw - 0.15) < 1e-6)
end

H.section("迷雾")
do
	local w = H.world({ scene = "NightPool", deck = { "Plantern", "TorchWood", "Blover" } })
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
	H.check("火炬树桩只驱散最近一团迷雾", count_fog() == 29)
	local lamp = H.plant(w, "Plantern", 7, 2)
	H.tick_once(w)
	H.check("路灯花照亮大片迷雾并保留远处遮蔽", count_fog() == 10 and w.fog[#w.fog].covered)
	w:remove_plant(lamp, "shovel")
	w:remove_plant(torch, "shovel")
	H.tick_once(w)
	H.check("移除光源后遮蔽恢复", count_fog() == 30)
	H.plant(w, "Blover", 2, 5)
	local balloon = H.spawn(w, "BalloonZombie", 2)
	local ground = H.spawn(w, "NormalZombie", 3)
	H.tick(w, 0.9)
	H.check("三叶草吹风前迷雾仍在", count_fog() == 30 and balloon.flying and balloon.hp > 0)
	H.tick(w, 0.2)
	H.check("三叶草吹开迷雾和普通气球，地面僵尸不受影响",
		count_fog() == 0 and balloon.state == "die" and ground.hp == ground.max_hp)
	H.tick(w, 29)
	H.check("驱散不足 30 秒，迷雾仍未回来", count_fog() == 0)
	H.tick(w, 1.1)
	H.check("迷雾先从右边逐列回流", count_fog() == 6 and w.fog[5].covered and not w.fog[1].covered)
	H.tick(w, 2)
	H.check("回流结束后迷雾重新覆盖五列", count_fog() == 30)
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
	H.tick_once(w)
	H.check("冻结期间不消耗玩偶匣计时", jack.jackbox_timer == 1 / 60 and w:plant_at(5, 2) == nut)
	H.tick_once(w)
	H.check("玩偶匣炸毁范围内植物，保留范围外植物", jack.state == "die"
		and nut._removed and diagonal._removed and not outside._removed)
	local magnet = H.plant(w, "Magnetshroom", 3, 3)
	local disarmed = H.spawn(w, "JackboxZombie", 3)
	disarmed.x, disarmed.jackbox_timer = magnet.x + 20, 1 / 60
	magnet.magnet_timer = 1 / 60
	H.tick_once(w)
	H.check("磁力菇吸走无防具血池的玩偶匣并阻止自爆", not disarmed.metal and disarmed.state ~= "die")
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
	ally.charmed = true
	local x, y = math.floor(center), math.floor(front.y - w.board.ch * 0.45)
	H.check("棋盘外的落锤被拒绝且不会进入冷却", not host.apply_cmd(w, { k = "hammer", x = -1, y = y })
		and w.hammer_ready_at == 0)
	H.check("锤子范围击中多个敌人，保留范围外及魅惑单位",
		host.apply_cmd(w, { k = "hammer", x = x, y = y }) and front.state == "die" and back.state == "die"
		and distant.state ~= "die" and ally.state ~= "die")
	H.check("锤子打破气球但保留陆路本体", not balloon.flying and balloon.hp == 270)
	H.check("冷却未到不能落锤", not host.apply_cmd(w, { k = "hammer", x = x, y = y }) and w.hammer_ready_at == 60)
	w.time = 60
	H.check("满 60 秒重新可用", host.apply_cmd(w, { k = "hammer", x = x, y = y }) and w.hammer_ready_at == 120)
end

H.section("矿工与飞艇")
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
	H.check("矿工从左端出土后朝右，且未触发割草机", not miner.underground and miner.miner_reverse
		and not w.mowers[2].used)
	miner.x = pea.x - 10
	H.tick_once(w)
	H.check("出土矿工从植物后方啃咬", miner.state == "attack" and pea.hp < pea.max_hp)
	local magnet = H.plant(w, "Magnetshroom", 4, 4)
	local stripped = H.spawn(w, "MinerZombie", 4)
	stripped.x, magnet.magnet_timer = magnet.x + 10, 1 / 60
	H.tick_once(w)
	H.check("磁力菇使矿工提前出土并保持朝左", not stripped.underground and not stripped.miner_reverse
		and not stripped.metal and stripped.hp == stripped.max_hp)
end
do
	local w = H.world({ scene = "Night", deck = { "WallNut", "Blover" } })
	local nut = H.plant(w, "WallNut", 6, 2)
	w:place_preplant({ id = "WallNut", col = 6, row = 1 })
	local outside = w:plant_at(6, 1)
	local kirov = H.spawn(w, "KirovZombie", 2)
	kirov.x = nut.x + 8
	H.tick(w, 2.99)
	H.check("飞艇在首个投弹周期前仍在飞行", kirov.flying and nut.hp == nut.max_hp)
	H.tick(w, 0.3)
	H.check("飞艇只炸同路落点周围的植物", kirov.state == "walk" and nut.hp == nut.max_hp - 500
		and outside.hp == outside.max_hp)
	H.plant(w, "Blover", 2, 4)
	local x = kirov.x
	H.tick(w, 1.05)
	H.check("三叶草击退飞艇", kirov.state ~= "die" and kirov.x > x)
end

H.section("升级")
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
	H.tick(w, 1.1)
	H.check("普通僵尸走过地刺王，受到地刺伤害", walker.state == "walk"
		and walker.max_hp - walker.hp == 40 and spikes.hp == 450)
	local car = H.spawn(w, "DriverZombie", 2)
	car.x = spikes.x + 5
	H.tick_once(w)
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

H.finish()
