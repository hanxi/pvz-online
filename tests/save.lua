-- 存档门禁：写读往返、通关记录、坏档容错。纯 Lua。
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
local json = require "3rd.jsonlua.json"
local TMP = "/tmp/pvz-save-test.json"
os.remove(TMP)
Save.PATH = TMP
Save.reset()

do
	local d = Save.load()
	check("空存档有结构", type(d.cleared) == "table" and type(d.stats) == "table")
	check("空存档未通关", Save.cleared(1018) == false, tostring(Save.cleared(1018)))
	check("空存档已通关数 0", Save.cleared_count() == 0)
end

do
	Save.mark_play(1018)
	Save.mark_cleared(1018, 123.5, 2)
	check("通关后 cleared", Save.cleared(1018))
	check("星星记录", Save.stars(1018) == 2, tostring(Save.stars(1018)))
	check("last_stage 记录", Save.last_stage() == 1018, tostring(Save.last_stage()))

	-- 回读：清掉内存态，从文件重新解析
	Save.reset()
	local d = Save.load()
	check("回读 cleared", d.cleared[1018] ~= nil)
	check("回读星星", Save.stars(1018) == 2, tostring(Save.stars(1018)))
	check("回读用时", math.abs((d.cleared[1018].time or 0) - 123.5) < 1e-6,
		tostring(d.cleared[1018].time))

	-- 更差的成绩不覆盖更好的
	Save.mark_cleared(1018, 200, 1)
	check("星数取最好", Save.stars(1018) == 2, tostring(Save.stars(1018)))
	check("用时取最短", math.abs(Save.load().cleared[1018].time - 123.5) < 1e-6,
		tostring(Save.load().cleared[1018].time))
end

do
	-- 坏档：写入垃圾后 load 不能崩，要退回空存档
	local f = io.open(TMP, "wb")
	f:write("{oops")
	f:close()
	Save.reset()
	local ok, d = pcall(Save.load)
	check("坏档不抛错", ok, tostring(d))
	check("坏档退空", ok and Save.cleared_count() == 0)
end

do
	-- v2：旧档缺字段补齐；坏字段描0；往返一致。
	local f = io.open(TMP, "wb")
	f:write([[{"cleared":{"1018":{}},"last_stage":"1018",
		"coins":"oops","inventory":{"fertilizer":"x"},"stats":{"wins":"bad"}}]])
	f:close()
	Save.reset()
	local d = Save.load()
	check("旧档升级到 v2", d.version == 2, tostring(d.version))
	check("坏金币退 0", Save.coins() == 0, tostring(Save.coins()))
	check("坏库存退 0", Save.inventory("fertilizer") == 0, tostring(Save.inventory("fertilizer")))
	check("坏统计退 0", d.stats.wins == 0 and d.stats.planted == 0,
		("%s/%s"):format(tostring(d.stats.wins), tostring(d.stats.planted)))

	Save.add_coins(12)
	Save.add_item("herbicide", 3)
	Save.mark_tip_seen(1018)
	Save.reset()
	check("v2 金币往返", Save.coins() == 12, tostring(Save.coins()))
	check("v2 库存往返", Save.inventory("herbicide") == 3, tostring(Save.inventory("herbicide")))
	check("v2 tips 往返", Save.tip_seen(1018) == true)
end

do
	-- 回归：cleared 的数字 id 不能落成稀疏数组。旧版本按数字键写成
	-- [null … null, 记录]，回读时 null 变 json.null，被当成一条通关记录，
	-- 结果赢一关（level1 的 id 是 100093）就让所有更小的 id 都显示已通关。
	os.remove(TMP)
	Save.reset()
	Save.mark_cleared(100093, 60, 3)
	local f = io.open(TMP, "rb")
	local raw = f:read("a")
	f:close()
	local at = raw:find('"cleared"', 1, true) or 1
	check("cleared 落盘是对象", raw:find('"cleared":{', 1, true) ~= nil, raw:sub(at, at + 40))
	check("落盘没有 null 占位", #raw < 1024, tostring(#raw))
	Save.reset()
	check("回读只记一关", Save.cleared_count() == 1, tostring(Save.cleared_count()))
	check("回读未通关的 1018", Save.cleared(1018) == false, tostring(Save.cleared(1018)))
	check("回读那关本身", Save.cleared(100093) == true and Save.stars(100093) == 3)
end

do
	-- 旧档兼容：数组形式带 null 占位（数字 id 当键被写成稀疏数组）
	local f = io.open(TMP, "wb")
	f:write(json.encode({ cleared = { [1018] = { stars = 2, time = 30 } } }))
	f:close()
	Save.reset()
	check("旧数组档只认记录", Save.cleared_count() == 1 and Save.cleared(1018) == true,
		tostring(Save.cleared_count()))
	check("旧数组档 null 不算通关", Save.cleared(1017) == false)
end

do
	-- 回归：旧 bug 还会把 null 占位回收成密集的 {stars=1,time=0}，只滤 null 不够。
	-- 0 秒记录和不存在的关卡 id 都要丢掉；真记录（level1 的 id 是 100093）保留。
	local f = io.open(TMP, "wb")
	f:write([[{"cleared":{"1":{"stars":1,"time":0},"1018":{"stars":1,"time":0},]]
		.. [["999999":{"stars":2,"time":12},"100093":{"stars":3,"time":60.5}}}]])
	f:close()
	Save.reset()
	check("假通关只留真记录", Save.cleared_count() == 1, tostring(Save.cleared_count()))
	check("0 秒假通关不算", Save.cleared(1018) == false, tostring(Save.cleared(1018)))
	check("非法关卡 id 不算", Save.cleared(999999) == false)
	check("真记录保留", Save.cleared(100093) == true and Save.stars(100093) == 3)
	-- 读档时就地清洗并写回，否则 Web 关页时壳会把旧档又镜像回 localStorage
	local rf = io.open(TMP, "rb")
	local raw = rf:read("a")
	rf:close()
	check("坏档加载后自愈", raw:find('"cleared":{"100093"', 1, true) ~= nil, raw:sub(1, 120))
end

do
	-- 清进度保留设置：通关/金币/成就/tips 归零，语言与音量这类 settings 不动
	Save.mark_cleared(1018, 100, 3)
	Save.add_coins(40)
	Save.unlock_achievement("first_win")
	Save.mark_tip_seen(1018)
	Save.set("auto_sun", true)
	Save.clear_progress()
	check("清进度后无通关", Save.cleared_count() == 0)
	check("清进度后星星 0", Save.stars(1018) == 0, tostring(Save.stars(1018)))
	check("清进度后金币 0", Save.coins() == 0, tostring(Save.coins()))
	check("清进度后无成就", Save.achievement("first_win") == nil)
	check("清进度后 tips 重弹", Save.tip_seen(1018) == false)
	check("清进度后无上一关", Save.last_stage() == nil, tostring(Save.last_stage()))
	check("清进度保留设置", Save.get("auto_sun") == true, tostring(Save.get("auto_sun")))

	-- 回读：清进度也要落到文件，不是只改内存
	Save.reset()
	check("清进度落盘", Save.cleared_count() == 0 and Save.get("auto_sun") == true,
		tostring(Save.get("auto_sun")))
end

do
	Save.set("display_mode", "portrait")
	Save.reset()
	check("竖版偏好读写往返", Save.display_mode() == "portrait")
	Save.clear_progress()
	Save.reset()
	check("清除进度保留显示模式", Save.display_mode() == "portrait")
	local f = assert(io.open(TMP, "wb"))
	f:write([[{"settings":{"display_mode":"bad","lang":"en"}}]])
	f:close()
	Save.reset()
	check("非法显示模式退回横版", Save.display_mode() == "landscape")
	check("清洗显示模式不丢其他设置", Save.get("lang") == "en")
	Save.reset()
	check("清洗后的横版偏好已落盘", Save.display_mode() == "landscape")
end

os.remove(TMP)
Save.reset()

if failures == 0 then
	print("\nSAVE OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
