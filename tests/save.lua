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

os.remove(TMP)
Save.reset()

if failures == 0 then
	print("\nSAVE OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
