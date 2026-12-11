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

-- 场景网格必须落在设计画布内：客户端有几套 6 行地图的格高没跟着行数改，
-- 旧代码里旅行屋顶第 6 行整个在 1080 下面（种下去看不见）。
-- 现在只允许「最后一行被画布切掉一点」（超过半步才压格）：6 行泳池
-- 172+6×156=1108 正好是把底行下半截切掉，与背景美术自身的裁切一致；这种溢出
-- 不能靠压格高来藏，否则第 2 行起每行都往上漂，植物落点与格线对不上。
do
	local config = require "src.config"
	local Board = require "src.core.board"
	local bad = {}
	for key in pairs(Catalog.scenes() or {}) do
		local b = Board.of(key)
		local over_h = b.y + b.rows * b.ch - config.design.h
		local over_w = b.x + b.cols * b.cw - config.design.w
		-- 底/右至少还要有一整行在画布里，且溢出不超过半步
		if over_h > b.ch * 0.5 + 0.01 or over_w > b.cw * 0.5 + 0.01
			or b.y + (b.rows - 1) * b.ch >= config.design.h then
			bad[#bad + 1] = ("%s bottom=%d right=%d"):format(
				tostring(key), math.floor(b.y + b.rows * b.ch), math.floor(b.x + b.cols * b.cw))
		end
	end
	check("场景网格只在画布边缘裁掉半步以内", #bad == 0, table.concat(bad, "; "))

	-- 6 行泳池（172 + 6×156 = 1108）：格高必须用实测值，不能被压成 151.3；
	-- 压格高正是「植物落点与背景格线对不上」的根因
	local pool = Board.of("NightPool")
	check("6 行泳池格高保持实测值 156", math.abs(pool.ch - 156) < 1e-6, tostring(pool.ch))
end

-- 客户端把「没填」写成 0：首波/间隔按默认 20s，不能开场立刻刷怪。
do
	local found
	for _, stage in ipairs(stages) do
		local detail = Catalog.stage_detail(stage.id) or {}
		if stage.kind == "level" and tonumber(detail.firstWaveCountdown) == 0 then
			found = stage
			break
		end
	end
	local level = found and Build.plan(found.id)
	check("首波倒计时 0 视为未填（20s）", level ~= nil and level.waves[1]
		and math.abs(level.waves[1].at - 20) < 0.01,
		level and level.waves[1] and tostring(level.waves[1].at) or "no level")
end

-- 客户端缺 theSun 时用地图默认阳光（夜晚 300），不是一律 50。
do
	local lv
	for _, stage in ipairs(stages) do
		if stage.kind == "level" and stage.theSun == nil then
			lv = Build.plan(stage.id)
			break
		end
	end
	check("缺初始阳光时用场景默认值", lv ~= nil and lv.sun and lv.sun >= 150, lv and tostring(lv.sun) or "no level")
end

-- 单关最多 11 种不同植物：卡槽上限必须能装下，不能截掉最后一张。
do
	local worst, lv = 0, nil
	for _, stage in ipairs(stages) do
		local detail = Catalog.stage_detail(stage.id) or {}
		local seen, n = {}, 0
		for _, id in ipairs(detail.usePlant or {}) do
			if type(id) == "string" and not seen[id] then
				seen[id] = true
				n = n + 1
			end
		end
		if n > worst then
			worst, lv = n, Build.plan(stage.id)
		end
	end
	check("卡槽容量覆盖 11 种植物", lv ~= nil and #lv.deck == worst, ("%d/%d"):format(lv and #lv.deck or 0, worst))
end

-- 枪口偏移来自骨架导出；手调的豌豆/寒冰覆盖不算，抽一个投手验证。
do
	local ok, rigs = pcall(require, "gen.rigs")
	local Rules = require "src.battle.rules"
	local meta = ok and rigs.Cornpult
	local def = Rules.plants.Cornpult
	check("射手枪口来自骨架 Shoot 部件", not (meta and meta.muzzle) or (def and def.muzzle
		and math.abs(def.muzzle.x - meta.muzzle[1]) < 0.2
		and math.abs(def.muzzle.y - meta.muzzle[2]) < 0.2),
		def and def.muzzle and ("%s,%s"):format(def.muzzle.x, def.muzzle.y) or "no muzzle")
end

if failures == 0 then
	print("\nLEVELS OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
