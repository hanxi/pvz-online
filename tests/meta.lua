-- 元游戏门禁：存档 v2 兼容、金币/库存、成就谓词、花园操作与 tips 去重。
-- 纯 Lua，不依赖窗口；场景层冒烟在 tests/scenes.lua / tests/match_scene.lua。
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

local Save = require "src.save"
local TMP = "tmp/agent-meta-save.json"
os.remove(TMP)
Save.PATH = TMP
Save.reset()

-- 1) 空档与旧档升级 -------------------------------------------------------
do
	local d = Save.load()
	check("空档是 v2", d.version == 2, tostring(d.version))
	check("空档有金币/库存/花园/成就/统计",
		type(d.coins) == "number" and type(d.inventory) == "table"
		and type(d.garden) == "table" and type(d.achievements) == "table"
		and type(d.stats) == "table")
	check("统计字段齐全", d.stats.iz_cleared == 0 and d.stats.no_mower_wins == 0
		and d.stats.planted == 0 and d.stats.harvests == 0)
end

do
	-- 模拟 v1：没有 coins/inventory/stats，只有旧 tips 设置键
	local f = io.open(TMP, "wb")
	f:write([[{"cleared":{"1018":{"stars":2,"time":88}},"last_stage":1018,
		"settings":{"lang":"en","tip_seen_1018":true}}]])
	f:close()
	Save.reset()
	local d = Save.load()
	check("旧档升级到 v2", d.version == 2)
	check("旧档通关保留", Save.stars(1018) == 2, tostring(Save.stars(1018)))
	check("旧档金币归零", Save.coins() == 0, tostring(Save.coins()))
	check("旧档设置保留", Save.get("lang") == "en", tostring(Save.get("lang")))
	check("旧 tips_seen 仍生效", Save.tip_seen(1018) == true)
end

-- 2) 金币与库存 -----------------------------------------------------------
do
	Save.reset()
	Save.add_coins(80)
	check("加金币", Save.coins() == 80, tostring(Save.coins()))
	local ok, left = Save.spend_coins(30)
	check("扣金币", ok == true and left == 50, tostring(left))
	local ok2 = Save.spend_coins(999)
	check("金币不足返回 false", ok2 == false and Save.coins() == 50, tostring(Save.coins()))

	Save.add_item("fertilizer", 3)
	check("库存累加", Save.inventory("fertilizer") == 3, tostring(Save.inventory("fertilizer")))
	check("用库存", Save.use_item("fertilizer", 1) == true and Save.inventory("fertilizer") == 2)
	check("库存不足拒绝", Save.use_item("herbicide", 1) == false)
end

-- 3) 商品表（gen/data/goods.lua） ----------------------------------------
do
	local ok, goods = pcall(require, "gen.data.goods")
	check("商品表可加载", ok and type(goods) == "table", tostring(goods))
	local items = ok and goods.items or {}
	check("商品 4 条", #items == 4, tostring(#items))
	local types = {}
	for _, item in ipairs(items) do
		types[item.itemType] = true
	end
	check("商品覆盖 0/1/2/3", types[0] and types[1] and types[2] and types[3])
end

-- 4) 成就 ---------------------------------------------------------------
do
	local Achievements = require "src.data.achievements"
	check("成就 8 条", #Achievements.list == 8, tostring(#Achievements.list))

	Save.reset()
	Save.add_stat("planted", 40)
	local plant100 = Achievements.get "plant100"
	local have, need = Achievements.progress(plant100)
	check("成就进度取小值", have == 40 and need == 100, ("%d/%d"):format(have, need))

	Save.add_stat("planted", 60)
	local fresh = Achievements.refresh()
	local got = false
	for _, item in ipairs(fresh) do
		if item.id == "plant100" then
			got = true
		end
	end
	check("达到阈值解锁", got and Save.achievement("plant100").unlocked == true)
	check("解锁不重复计入", #Achievements.refresh() == 0)

	check("首次领取成功", Save.claim_achievement("plant100") == true)
	check("奖励只领一次", Save.claim_achievement("plant100") == false)
	check("未解锁不能领取", Save.claim_achievement("first_win") == false)

	-- 通关统计：IZ 首次通关 +30 金币，且 mowers_used 必须显式传 0 才计无割草机。
	os.remove(TMP)
	Save.reset()
	Save.mark_cleared(1018, 60, 3, { iz = true, mowers_used = 0, planted = 7 })
	local d = Save.load()
	check("IZ 统计累计", d.stats.iz_cleared == 1, tostring(d.stats.iz_cleared))
	check("无割草机统计", d.stats.no_mower_wins == 1, tostring(d.stats.no_mower_wins))
	check("种植统计累计", d.stats.planted == 7, tostring(d.stats.planted))
	check("IZ 首次通关金币 30", d.coins == 30, tostring(d.coins))
	Save.mark_cleared(1018, 50, 3, {})
	check("重复通关金币 +5", Save.coins() == 35, tostring(Save.coins()))
	check("未传 mowers_used 不计无割草机",
		Save.load().stats.no_mower_wins == 1, tostring(Save.load().stats.no_mower_wins))
end

-- 5) 禅境花园 ------------------------------------------------------------
do
	local Garden = require "src.meta.garden"
	Save.reset()
	local pots = Garden.load()
	check("花园 6 盆", #pots == 6, tostring(#pots))
	check("首盆有基础植物", pots[1].kind ~= nil)

	pots[1].growth = 0
	pots[1].watered = 0
	check("浇水成功", Garden.water(pots, 1) == true)
	check("浇水立即 +1", pots[1].growth == 1, tostring(pots[1].growth))
	Garden.tick(pots, 10)
	check("浇水后 10s 再 +1", pots[1].growth == 2, tostring(pots[1].growth))

	check("无肥料施肥失败", Garden.fertilize(pots, 1) == false)
	Save.add_item("fertilizer", 2)
	check("施肥成功", Garden.fertilize(pots, 1) == true)
	check("施肥 +20", pots[1].growth == 22, tostring(pots[1].growth))
	check("肥料被消耗", Save.inventory("fertilizer") == 1, tostring(Save.inventory("fertilizer")))

	pots[1].weed = true
	check("无除草剂除草失败", Garden.weed(pots, 1) == false)
	Save.add_item("herbicide", 1)
	check("除草成功", Garden.weed(pots, 1) == true and pots[1].weed == false)

	pots[1].growth = 99
	check("未成熟不能收获", Garden.harvest(pots, 1) == false)
	pots[1].growth = Garden.FULL
	local before = Save.coins()
	check("成熟可收获", Garden.harvest(pots, 1) == true)
	check("收获 +50 金币", Save.coins() == before + 50, tostring(Save.coins()))
	check("收获统计 +1", Save.load().stats.harvests == 1)
	check("收获后花盆清空", pots[1].kind == nil)

	-- 持久化：重进恢复成长与杂草状态
	pots[2].kind = "WallNut"
	pots[2].growth = 55
	pots[2].weed = true
	Garden.save(pots)
	Save.reset()
	local back = Garden.load()
	check("花园状态落盘", back[2].kind == "WallNut" and back[2].growth == 55 and back[2].weed == true,
		("%s/%s/%s"):format(tostring(back[2].kind), tostring(back[2].growth), tostring(back[2].weed)))
end

-- 6) 关卡 tips 去重 ------------------------------------------------------
do
	Save.reset()
	check("未看过 tips", Save.tip_seen(1018) == false)
	Save.mark_tip_seen(1018)
	check("标记后已看过", Save.tip_seen(1018) == true)
	Save.reset()
	check("落盘后仍记住", Save.tip_seen(1018) == true)
end

os.remove(TMP)
Save.reset()

if failures == 0 then
	print("\nMETA OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
