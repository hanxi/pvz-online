-- 僵尸地形门禁：wiki environment 的水路僵尸只能在水行出生/投放；
-- 地面僵尸可以涉水（原版涉水/泳圈形态），空中僵尸不受地形限制。
-- 纯 Lua，不依赖 soluna。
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

do
	local pool = Board.of("Pool")
	local ready = Rules.zombies.SnorkleZombie and Rules.zombies.NormalZombie
		and pool.waterRows and #pool.waterRows == 2
	check("gen.data 与 Pool 场景可用", ready == true, "先运行 make data")
	if not ready then
		print("\nFAILED: 1")
		os.exit(1)
	end
end

local function world_for(opts)
	return World.new({
		id = "zombie-terrain-test",
		board = opts.board or Board.of("Pool"),
		sun = opts.sun or 100000,
		deck = {},
		waves = opts.waves or {},
		mode = opts.mode or "level",
		izZombies = opts.izZombies,
	})
end

-- 投影：只有 env=水路 的僵尸被标记；地面/空中/双地形都不限制
do
	local counts = { water = 0, all = 0 }
	for _, def in pairs(Rules.zombies) do
		counts.all = counts.all + 1
		if def.water then
			counts.water = counts.water + 1
		end
	end
	check("水路僵尸有投影", counts.water > 0, tostring(counts.water))
	check("水路僵尸是少数", counts.water < counts.all / 3, ("%d/%d"):format(counts.water, counts.all))
	check("潜水僵尸标水路", Rules.zombies.SnorkleZombie.water == true)
	check("海豚僵尸标水路", Rules.zombies.Dolphinrider and Rules.zombies.Dolphinrider.water == true)
	check("普通僵尸不标水路", Rules.zombies.NormalZombie.water ~= true)
	check("气球僵尸不受地形限制", Rules.zombies.BalloonZombie == nil or Rules.zombies.BalloonZombie.water ~= true)
end

-- 行判定：泳池整行水，陆地行无水
do
	local w = world_for({})
	check("泳池 3 行有水", w:row_has_water(3) == true)
	check("泳池 4 行有水", w:row_has_water(4) == true)
	check("泳池 1 行无水", w:row_has_water(1) == false)
end

-- 刷怪选行：水路僵尸只落水行，地面僵尸照常随机
do
	local w = world_for({})
	local bad = {}
	for _ = 1, 40 do
		local row = w:pick_zombie_row("SnorkleZombie")
		if not w:row_has_water(row) then
			bad[#bad + 1] = tostring(row)
		end
	end
	check("水路僵尸只挑水行", #bad == 0, table.concat(bad, ","))

	local saw_land = false
	local range_ok = true
	for _ = 1, 40 do
		local row = w:pick_zombie_row("NormalZombie")
		if row < 1 or row > w.board.rows then
			range_ok = false
		end
		if not w:row_has_water(row) then
			saw_land = true
		end
	end
	check("地面僵尸行号合法", range_ok)
	check("地面僵尸仍可上岸", saw_land)
end

-- 波次：水路僵尸刷在水行；显式 rows 也要让路
do
	local w = world_for({ waves = { { at = 0, list = { "SnorkleZombie", "SnorkleZombie", "SnorkleZombie" } } } })
	w:tick(1 / 60)
	local bad = {}
	for _, z in ipairs(w.zombies) do
		if not w:row_has_water(z.row) then
			bad[#bad + 1] = tostring(z.row)
		end
	end
	check("波次刷出 3 只水路僵尸", #w.zombies == 3, tostring(#w.zombies))
	check("波次水路僵尸都在水行", #bad == 0, table.concat(bad, ","))

	local w2 = world_for({ waves = { { at = 0, list = { "SnorkleZombie" }, rows = { 1 } } } })
	w2:tick(1 / 60)
	check("显式陆行被改到水行", #w2.zombies == 1 and w2:row_has_water(w2.zombies[1].row) == true,
		w2.zombies[1] and tostring(w2.zombies[1].row) or "nil")
end

-- 地面僵尸下水不拦：原版就是涉水
do
	local w = world_for({})
	local z = w:spawn_zombie("NormalZombie", 3)
	check("地面僵尸可以刷在水行", z ~= nil and z.row == 3)
end

-- IZ 投放：水路僵尸只能放水里，地面僵尸不限
do
	local w = world_for({ mode = "iz", izZombies = { "SnorkleZombie" } })
	local ok, reason = w:can_place_zombie("SnorkleZombie", 1)
	check("IZ 水路僵尸不能放陆地", ok == false and reason == "只能放在水里", tostring(reason))
	check("IZ 水路僵尸可以放水行", w:can_place_zombie("SnorkleZombie", 3) == true)
	check("IZ 地面僵尸不限行", w:can_place_zombie("NormalZombie", 1) == true)
end

-- 河道（逐格水）：按格子判，而不是按整行
do
	local river = Board.of("River")
	local w = world_for({ mode = "iz", board = river, izZombies = { "SnorkleZombie" } })
	local wet = false
	local dry = false
	for _, cell in ipairs(river.waterCells or {}) do
		wet = w:can_place_zombie("SnorkleZombie", cell.row, cell.col) == true
		break
	end
	check("河道水格可放水路僵尸", wet)
	for col = 1, river.cols do
		local _, why = w:can_place_zombie("SnorkleZombie", 1, col)
		if why == "只能放在水里" then
			dry = true
		end
	end
	check("河道干格拒绝水路僵尸", dry)
end

-- 泳圈形态：普/路障/铁桶下水换 *Duck（同血、更快、带泳圈骨架）
do
	check("普通僵尸有泳圈形态", Rules.zombies.NormalZombie.water_form == "ZombieDuck")
	check("路障僵尸有泳圈形态", Rules.zombies.ConeZombie.water_form == "ConeZombieDuck")
	check("铁桶僵尸有泳圈形态", Rules.zombies.BucketZombie.water_form == "BucketZombieDuck")
	check("泳圈形态自身不再换形", not Rules.zombies.ZombieDuck.water_form)
	check("泳圈形态血量不变", Rules.zombies.ZombieDuck.hp == Rules.zombies.NormalZombie.hp)
	check("泳圈形态更快", Rules.zombies.ZombieDuck.speedCells > Rules.zombies.NormalZombie.speedCells)

	local w = world_for({})
	local duck = w:spawn_zombie("NormalZombie", 3)
	check("下水换成泳圈形态", duck and duck.kind == "ZombieDuck", duck and duck.kind or "nil")
	local land = w:spawn_zombie("NormalZombie", 1)
	check("陆行保持原形态", land and land.kind == "NormalZombie", land and land.kind or "nil")
	check("两种形态不是同一张骨架", duck and land and duck.kind ~= land.kind)
	-- 渲染层靠这个标记选 swim / attack_water / drowning（半截入水），别删
	check("水行僵尸带 in_water 标记", duck and duck.in_water == true)
	check("陆行僵尸不带 in_water", land and land.in_water == false)

	-- 河道（River）是逐格水：只有中间三格有水，行里大部分是干地。
	-- 干格出身的僵尸不能按整行水换形（否则会按水形态的速度走），也不该标半截入水。
	local river = Board.of("River")
	local wr = world_for({ board = river })
	check("河道行有水格但不是整行水", wr:row_has_water(3) == true and wr:row_all_water(3) == false)
	local rz = wr:spawn_zombie("NormalZombie", 3)
	check("河道干格行不换泳圈形态", rz and rz.kind == "NormalZombie", rz and rz.kind or "nil")
	check("河道干格行不标 in_water", rz and rz.in_water == false)
	check("泳池水行是整行水", w:row_all_water(3) == true)

	local w2 = world_for({ waves = { { at = 0, list = { "NormalZombie", "NormalZombie" }, rows = { 1, 3 } } } })
	w2:tick(1 / 60)
	local got = {}
	for _, z in ipairs(w2.zombies) do
		got[#got + 1] = z.row .. ":" .. z.kind
	end
	check("波次按行换形", w2.zombies[1] and w2.zombies[1].kind == "NormalZombie"
		and w2.zombies[2] and w2.zombies[2].kind == "ZombieDuck", table.concat(got, ","))

	local w3 = world_for({ mode = "iz", izZombies = { "NormalZombie" } })
	local sun0 = w3.sun
	check("IZ 放水行成功", w3:place_zombie("NormalZombie", 3) == true)
	local z = w3.zombies[1]
	check("IZ 水行换泳圈形态", z and z.kind == "ZombieDuck", z and z.kind or "nil")
	check("IZ 按原卡扣费", w3.sun == sun0 - (Rules.zombies.NormalZombie.cost or 50))
end

if failures > 0 then
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
print("\nZOMBIES OK")
