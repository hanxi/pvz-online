-- 纯 Lua 测试：不依赖 soluna 引擎，make test 直接用系统 lua 跑。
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

-- 1. 配表：stages 必须存在且数量合理
local ok_stages, stages = pcall(require, "gen.data.stages")
check("gen.data.stages 可加载", ok_stages, "先运行 make data")
if ok_stages and stages then
	check("stages.count > 200", (stages.count or 0) > 200, tostring(stages.count))
	check("stages.list 非空", type(stages.list) == "table" and #stages.list > 0)
	local with_id = 0
	for _, s in ipairs(stages.list or {}) do
		if s.id then
			with_id = with_id + 1
		end
	end
	check("关卡有 id 的比例 > 95%", with_id > #stages.list * 0.95, ("%d/%d"):format(with_id, #stages.list))
end

local ok_plants, plants = pcall(require, "gen.data.plants")
check("gen.data.plants 可加载", ok_plants)
if ok_plants and plants then
	check("plants.count > 500", (plants.count or 0) > 500, tostring(plants.count))
end

local ok_zombies, zombies = pcall(require, "gen.data.zombies")
check("gen.data.zombies 可加载", ok_zombies)
if ok_zombies and zombies then
	check("zombies.count > 150", (zombies.count or 0) > 150, tostring(zombies.count))
end

-- 2. 纯逻辑：时钟与画布映射
local Clock = require "src.core.clock"
local clock = Clock.new(1 / 60)
for _ = 1, 60 do
	clock:tick()
end
check("clock 60 帧 = 1 秒", math.abs(clock.time - 1) < 1e-9, tostring(clock.time))

local Canvas = require "src.view.canvas"
local canvas = Canvas.new(1280, 720)
check("canvas 16:9 无黑边", math.abs(canvas.ox) < 1e-9 and math.abs(canvas.scale - 2 / 3) < 1e-9)
local dx, dy = canvas:to_design(640, 360)
check("canvas 中心映射", math.abs(dx - 960) < 1e-6 and math.abs(dy - 540) < 1e-6, ("%f,%f"):format(dx, dy))

-- 3. 战斗世界：种植 / 僵尸 / 命中 / 割草机 / 胜负
local World = require "src.battle.world"
local Day = require "src.modes.day"
local Grid = require "src.core.grid"

local function tick_for(world, seconds, dt)
        dt = dt or 0.05
        for _ = 1, math.floor(seconds / dt) do
                world:tick(dt)
        end
end

do
        local world = World.new(Day.level_1_1())
        check("初始阳光 500", world.sun == 500, tostring(world.sun))
        local ok, reason = world:plant(2, 3, "PeaShooter")
        check("种植豌豆成功", ok, tostring(reason))
        check("种植扣费", world.sun == 400, tostring(world.sun))
        check("种植进入冷却", world:cooldown_left "PeaShooter" > 6)
        check("同格拒绝重复种植", not world:plant(2, 3, "WallNut"))
        world.sun = 40
        check("阳光不足拒绝种植", not world:plant(5, 5, "PeaShooter"))
        world.sun = 500

        local plant = world:plant_at(2, 3)
        local zombie = world:spawn_zombie("NormalZombie", 3)
        zombie.x = plant.x + 320
        local hp0 = zombie.hp
        tick_for(world, 3)
        check("僵尸被豌豆命中掉血", zombie.hp < hp0, ("%d -> %d"):format(hp0, zombie.hp))
end

do
        local world = World.new(Day.level_1_1())
        world:plant(3, 2, "WallNut")
        local plant = world:plant_at(3, 2)
        local zombie = world:spawn_zombie("NormalZombie", 2)
        zombie.x = plant.x + 20
        local hp = plant.hp
        tick_for(world, 1)
        check("僵尸啃食植物", plant.hp < hp, ("%d -> %d"):format(hp, plant.hp))
end

do
        local world = World.new(Day.level_1_1())
        local zombie = world:spawn_zombie("NormalZombie", 4)
        zombie.x = Grid.left + 6
        tick_for(world, 0.3)
        check("割草机被触发", world.mowers[4].used, tostring(world.mowers[4].used))
end

do
        local world = World.new(Day.level_1_1())
        for row = 1, Grid.rows do
                world.mowers[row].used = true
        end
        local zombie = world:spawn_zombie("NormalZombie", 1)
        zombie.x = Grid.left + 4
        tick_for(world, 2)
        check("无割草机时到家判负", world.state == "lost", world.state)
end

do
        local level = Day.level_1_1()
        level.waves = {}
        local world = World.new(level)
        world:tick(0.05)
        check("波次清空即胜利", world.state == "won", world.state)
end

do
        local world = World.new(Day.level_1_1())
        world:plant(4, 3, "CherryBomb")
        local zombie = world:spawn_zombie("NormalZombie", 3)
        zombie.x = Grid.col_center(5)
        tick_for(world, 1.5)
        check("樱桃爆炸击杀僵尸", zombie.state == "die", zombie.state)
end

do
        local world = World.new(Day.level_1_1())
        world:spawn_sun(500, 500, 500, 25)
        check("点击阳光收集", world:click(500, 500) and world.sun == 525, tostring(world.sun))
end

-- 4. JSON：submodule 3rd/jsonlua 直连
do
        local json = require "3rd.jsonlua.json"
        local s = json.encode { b = 1, a = { 1, 2, { c = true } } }
        check("json 对象键排序稳定", s == '{"a":[1,2,{"c":true}],"b":1}', s)

        local v = json.decode '{"a":[1,2],"s":"中文","f":0.5,"t":true,"n":null}'
        check("json 解码基本类型", v.a[2] == 2 and v.s == "中文" and v.f == 0.5 and v.t == true)
        check("json null 解为哨兵而非 nil", v.n == json.null)
        check("json 哨兵可原样编码", json.encode { n = json.null } == '{"n":null}')

        check("json 空数组可区分", not json.isObject(json.decode "[]"))
        check("json 空对象可识别", json.isObject(json.decode "{}"))
        check("json 空对象可编码", json.encode(json.createEmptyObject()) == "{}")

        check("json 畸形输入抛错", not pcall(json.decode, "{oops"))
        check("json NaN 拒绝编码", not pcall(json.encode, { x = 0 / 0 }))
end

-- 5. 契约测试：P2~P5 会重写实现，这里把调用方依赖的接口形状钉住。
--    只追加，不改上面任何既有断言。
do
	local world = World.new(Day.level_1_1())
	local fields = {
		"time", "sun", "plants", "zombies", "projectiles", "suns", "mowers",
		"grid", "cooldowns", "state", "events", "level", "next_wave", "stats",
	}
	local missing = {}
	for _, k in ipairs(fields) do
		if world[k] == nil then
			missing[#missing + 1] = k
		end
	end
	check("World 字段契约", #missing == 0, table.concat(missing, ","))

	local methods = {
		"plant", "click", "can_plant", "cooldown_left", "wave_progress",
		"alive_zombies", "spawn_zombie", "spawn_sun", "collect", "tick",
		"plant_at", "remove_plant",
	}
	missing = {}
	for _, k in ipairs(methods) do
		if type(world[k]) ~= "function" then
			missing[#missing + 1] = k
		end
	end
	check("World 方法契约", #missing == 0, table.concat(missing, ","))

	check("level.deck 是数组", type(world.level.deck) == "table" and #world.level.deck > 0)
	check("level.waves 是数组", type(world.level.waves) == "table")
	check("割草机数量 = 行数", #world.mowers == Grid.rows, ("%d/%d"):format(#world.mowers, Grid.rows))
end

do
	-- HUD 直接读 Rules.plants[kind].name/cost/cd，缺字段会直接崩。
	local Rules = require "src.battle.rules"
	local level = Day.level_1_1()
	local bad = {}
	for _, kind in ipairs(level.deck) do
		local def = Rules.plants[kind]
		if not (def and def.name and def.cost and def.cd) then
			bad[#bad + 1] = kind
		end
	end
	check("卡组均有 name/cost/cd", #bad == 0, table.concat(bad, ","))
end

do
	-- 坐标换算必须互逆；P3 改成按场景几何后这条仍然要成立。
	local bad = nil
	for row = 1, Grid.rows do
		for col = 1, Grid.cols do
			local x, y = Grid.cell_rect(col, row)
			local c, r = Grid.cell_at(x + Grid.cw / 2, y + Grid.ch / 2)
			if c ~= col or r ~= row then
				bad = ("(%d,%d)->(%s,%s)"):format(col, row, tostring(c), tostring(r))
				break
			end
		end
		if bad then
			break
		end
	end
	check("Grid.cell_at/cell_rect 互逆", bad == nil, bad)
	check("Grid 行列为正", Grid.cols > 0 and Grid.rows > 0, ("%dx%d"):format(Grid.cols, Grid.rows))
end

do
	-- perf 是纯 Lua，必须能在无引擎环境跑。
	local perf = require "src.core.perf"
	perf.enable(true)
	perf.begin_frame()
	perf.begin "logic"
	perf.finish "logic"
	perf.end_frame()
	local line = perf.format()
	check("perf 可计时", perf.ms() >= 0 and perf.avg_ms() >= 0, line)
	check("perf 摘要含 cpu=", line:find("cpu=", 1, true) ~= nil, line)
	perf.enable(false)
	check("perf 关闭后不产出摘要", perf.format() == "")
end

print("")
if failures > 0 then
	print(("FAILED: %d"):format(failures))
	os.exit(1)
end
print "ALL OK"