-- 关卡冒烟门禁（make verify-levels）：297 关全部构建并各跑 1800 tick，零 GUI、零渲染。
--
-- 只看三件事：
--   1. 关卡能构建（卡池/波次/预置/场景几何都自洽）；
--   2. 空手跑到 1800 tick 不抛错（没有 nil 索引、没有除零）；
--   3. 状态永远是 playing / won / lost 之一，世界时间与哈希都是有限数。
-- 不要求通关：不给任何输入时普通关本来就该输，这里验证的是「机制不炸」。
package.path = "./?.lua;" .. package.path

local Build = require "src.modes.build"
local World = require "src.battle.world"
local Catalog = require "src.data.catalog"

local TICKS = tonumber(os.getenv("LEVELS_TICKS") or "") or 1800
local DT = 1 / 30

local failures = 0
local function check(name, ok, detail)
	if ok then
		print(("  ok    %s"):format(name))
	else
		failures = failures + 1
		print(("  FAIL  %s  %s"):format(name, detail or ""))
	end
end

local stages = Catalog.stages()
check("关卡总数 = 297", #stages == 297, tostring(#stages))

local started = os.clock()
local built, simulated, ticks_total = 0, 0, 0
local bad_build, bad_run, bad_state = {}, {}, {}

for _, stage in ipairs(stages) do
	local level, err = Build.plan(stage.id)
	if not level then
		bad_build[#bad_build + 1] = ("%s(%s)"):format(stage.id, tostring(err))
	else
		built = built + 1
		local ok, world, n = pcall(function()
			local world = World.new(level)
			local n = 0
			while n < TICKS and world.state == "playing" do
				world:tick(DT)
				n = n + 1
			end
			return world, n
		end)
		if not ok then
			bad_run[#bad_run + 1] = ("%s(%s)"):format(stage.id, tostring(world))
		else
			simulated = simulated + 1
			ticks_total = ticks_total + n
			local hash = world:hash()
			local finite = world.time == world.time and type(hash) == "number" and hash == hash
			local state_ok = world.state == "playing" or world.state == "won" or world.state == "lost"
			if not finite or not state_ok then
				bad_state[#bad_state + 1] = ("%s(t=%s state=%s hash=%s)")
					:format(stage.id, tostring(world.time), tostring(world.state), tostring(hash))
			end
		end
	end
end

check("297 关全部构建成功", #bad_build == 0, table.concat(bad_build, "; ", 1, math.min(#bad_build, 6)))
check("297 关空手跑不抛错", #bad_run == 0, table.concat(bad_run, "; ", 1, math.min(#bad_run, 6)))
check("世界时间/哈希/状态合法", #bad_state == 0, table.concat(bad_state, "; ", 1, math.min(#bad_state, 6)))

local secs = os.clock() - started
print(("  构建 %d 关，跑完 %d 关 / %d tick，用时 %.2fs")
	:format(built, simulated, ticks_total, secs))

if failures == 0 then
	print("\nLEVELS OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
