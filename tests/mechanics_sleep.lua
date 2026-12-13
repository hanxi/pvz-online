-- 蘑菇睡眠与咖啡豆：白天睡、夜间醒、咖啡豆只唤醒同格睡眠蘑菇。
package.path = "./?.lua;" .. package.path

local H = require "tests.lib.harness"
local Rules = require "src.battle.rules"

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
