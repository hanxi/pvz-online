-- 蘑菇睡眠与咖啡豆：白天睡、夜间醒、咖啡豆只唤醒同格睡眠蘑菇。
package.path = "./?.lua;" .. package.path

local H = require "tests.lib.harness"
local Rules = require "src.battle.rules"
local Config = require "src.config"
local Adventure = require "src.modes.adventure"

local function world(scene, deck)
	return H.world({ scene = scene, deck = deck or { "FumeShroom", "CoffeeBean" } })
end

local function zombie_at(w, row, col)
	local z = H.spawn(w, "NormalZombie", row)
	z.x = w.board:col_center(col)
	return z
end

H.section("天降阳光")
do
	local day = world("Day")
	local night = world("Night")
	H.tick(day, 8)
	H.tick(night, 8)
	H.eq("白天自然掉落一枚阳光", #day.suns, 1)
	H.eq("夜间跳过自然掉落", #night.suns, 0)
end

do
	local day = require("src.battle.world").new(assert(Adventure.plan(1, 0, { 1, 3 })))
	local expected = 9
	local draws = {}
	day.rng = function(n)
		draws[#draws + 1] = n
		return n
	end
	H.tick(day, 7.5)
	H.check("冒险天降计时到零时尚未生成", #day.suns == 0 and day.sun == 500)
	H.tick_once(day)
	local sun = assert(day.suns[1])
	H.check("天降生成先抽取列，再走阳光初速度抽样", #draws == 2 and draws[1] == 6 and draws[2] == 3001)
	local start_x = day.board:col_center(expected)
	H.near("冒险天降从选中列中心向阳光栏飞行", sun.x,
		start_x + (Config.sun_hud.icon_x - start_x) * 5 / 60)
	H.check("天降阳光飞行中未入账，也无法提前拾取",
		not day:sun_at(sun.x, sun.y) and not day:collect(sun) and day.sun == 500)
	local board = day.board
	local start_y = board.top - board.ch * (0.5 + 1 / 1.67)
	local dx = (start_x - Config.sun_hud.icon_x) * 1.35 / board.cw
	local dy = (start_y - Config.sun_hud.icon_y) * 1.67 / board.ch
	local approach = math.ceil(math.log(1 / math.sqrt(dx * dx + dy * dy)) / math.log(11 / 12))
	local shrink = math.ceil(math.log(0.3 / 1.5) / math.log(0.95))
	local flight = approach + shrink
	H.tick(day, (flight - 2) / 60)
	H.check("收缩到阈值前一帧仍未入账", #day.suns == 1 and day.sun == 500)
	H.tick_once(day)
	local arrivals = H.events(day, "sun_collect")
	H.check("等待教学时天降阳光到达阈值后自动入账一次",
		#day.suns == 0 and day.sun == 525 and day.next_wave == 1 and #arrivals == 1 and arrivals[1].arrived)
	H.tick(day, (451 - flight) / 60)
	H.check("下一枚天降阳光仍严格等到倒计时低于零", #day.suns == 0 and day.sun == 525)
	day.rng = function() return 1 end
	H.tick_once(day)
	start_x = day.board:col_center(4)
	H.near("冒险也可选中第 4 列作为天降起点", assert(day.suns[1]).x,
		start_x + (Config.sun_hud.icon_x - start_x) * 5 / 60)
end

H.section("冒险植物阳光")
do
	local w = require("src.battle.world").new(assert(Adventure.plan(1, 0, { 1, 3 })))
	local plant = H.plant(w, "SunFlower", 3, 3)
	local balance = w.sun
	w.auto_sun = true
	w:update_plants(plant.timer + 1 / 60)
	local sun = assert(w.suns[1])
	local board = w.board
	local unit_y = board.ch / 1.67
	local origin_y = board:row_bottom(3) - 0.5 * board.ch - unit_y
	H.near("向日葵阳光位于行中心上方一个 Unity 单位", sun.y, origin_y)
	H.near("从向日葵所在列中心起抛", sun.x, board:col_center(3))
	H.check("抛落期间点击和收集指令均不提前入账",
		not w:click(sun.x, sun.y) and not w:collect_id(sun.id) and w.sun == balance)
	H.tick_once(w)
	H.near("抛体首帧先扣减竖直初速", sun.y, origin_y - (4 - 12 / 60) * unit_y / 60)
	H.check("提前自动拾取开关不跳过飞行", #w.suns == 1 and w.sun == balance)
	H.tick(w, 44 / 60)
	H.near("抛物线第 45 帧仍在落地线以上", sun.y, origin_y + 0.45 * unit_y)
	local before_landing = sun.x
	H.tick_once(w)
	H.near("第 46 帧仍按抛体向下越过落地线", sun.y, origin_y + (161 / 300) * unit_y)
	H.check("落地帧未转向顶栏且未入账", math.abs(sun.x - before_landing) <= 1.5 * board.cw / 1.35 / 60
		and #w.suns == 1 and w.sun == balance)
	local landing_x, landing_y = sun.x, sun.y
	H.tick_once(w)
	H.near("落地后首帧飞向顶栏横坐标", sun.x, landing_x + (Config.sun_hud.icon_x - landing_x) * 5 / 60)
	H.near("落地后首帧飞向顶栏纵坐标", sun.y, landing_y + (Config.sun_hud.icon_y - landing_y) * 5 / 60)
	for _ = 1, 120 do
		if #w.suns == 0 then break end
		H.tick_once(w)
	end
	local arrivals = H.events(w, "sun_collect")
	H.check("有且只有一次 25 阳光的抵达入账", #w.suns == 0 and w.sun == balance + 25
		and #arrivals == 1 and arrivals[1].arrived and not w:collect_id(sun.id))
	H.tick_once(w)
	H.check("入账后下一帧没有重复结算", w.sun == balance + 25 and not H.has_event(w, "sun_collect"))
end

do
	local w = require("src.battle.world").new(assert(Adventure.plan(1, 0, { 1, 3 })))
	local hud = Config.sun_hud
	for _, spec in ipairs({ { 5, 10 }, { 15, 18 }, { 25, 32 }, { 50, 42 } }) do
		local value, shrink_frames = table.unpack(spec)
		local balance = w.sun
		w:spawn_adventure_sun(hud.icon_x, hud.icon_y, value)
		for _ = 1, shrink_frames - 1 do w:update_suns(1 / 60) end
		H.check(value .. " 阳光收缩到阈值前保持原余额", #w.suns == 1 and w.sun == balance)
		w:update_suns(1 / 60)
		H.check(value .. " 阳光按自身初始尺寸完成收缩后入账", #w.suns == 0 and w.sun == balance + value)
	end
end

H.section("投影")
do
	H.check("大喷菇是夜间植物", Rules.plants.FumeShroom.nocturnal == true)
	H.check("寒冰菇是夜间植物", Rules.plants.IceShroom.nocturnal == true)
	H.check("咖啡豆不是夜间植物", Rules.plants.CoffeeBean.nocturnal ~= true)
	H.check("豌豆射手不是夜间植物", Rules.plants.PeaShooter.nocturnal ~= true)
end

H.section("白天睡觉")
do
	local w = world("Day")
	local p = H.plant(w, "FumeShroom", 2, 1)
	H.check("白天蘑菇标记 asleep", p.asleep == true)
	local z = zombie_at(w, 1, 5)
	H.tick(w, 2.0)
	H.check("睡眠时不射击", z.hp == z.max_hp, tostring(z.hp))
end

H.section("夜间正常")
do
	local w = world("Night")
	local p = H.plant(w, "FumeShroom", 2, 1)
	H.check("夜间不睡", p.asleep ~= true)
	local z = zombie_at(w, 1, 5)
	H.tick(w, 2.0)
	H.check("夜间射击", z.hp < z.max_hp, tostring(z.hp))
end

H.section("咖啡豆唤醒")
do
	local w = world("Day")
	local p = H.plant(w, "FumeShroom", 2, 1)
	H.check("先处于睡眠", p.asleep == true)
	H.check("咖啡豆可种在同格", w:can_plant(2, 1, "CoffeeBean") == true)
	H.check("咖啡豆使用成功", w:plant(2, 1, "CoffeeBean") == true)
	H.check("蘑菇被唤醒", p.asleep == false)
	H.check("咖啡豆不占格", w:plant_at(2, 1) == p)
	H.check("同格不能再补咖啡豆", w:can_plant(2, 1, "CoffeeBean") == false)
	local z = zombie_at(w, 1, 5)
	H.tick(w, 2.0)
	H.check("唤醒后射击", z.hp < z.max_hp, tostring(z.hp))
end

H.section("咖啡豆限制")
do
	local w = world("Day")
	local p = H.plant(w, "PeaShooter", 2, 1)
	H.check("不能对非蘑菇使用", w:plant(2, 1, "CoffeeBean") == false)
	H.check("植物未被移除", w:plant_at(2, 1) == p)
end

H.section("预置睡眠")
do
	local w = H.world({
		scene = "Day",
		pre = { { id = "FumeShroom", col = 2, row = 1 } },
	})
	local p = w:plant_at(2, 1)
	H.check("白天预置蘑菇也睡", p and p.asleep == true)
end

H.finish()
