-- 纯 Lua 测试：不依赖 soluna 引擎；make test 用 build/bin/lua（soluna 自带 5.5）跑。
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

-- 原版地形规则：水生植物只下水，陆生植物下水要睡莲；睡莲可再承托一株。
do
        local Board = require "src.core.board"
        local board = Board.of("Pool")
        local world = World.new({ scene = "pool", board = board, seed = 11, sun = 1000,
                deck = { "PeaShooter", "LilyPad", "SunFlower", "SeaShroom" }, waves = {} })
        check("池水池行判定", board:is_water(3, 1))
        local ok, why = world:plant(1, 3, "PeaShooter")
        check("陆生植物不能直接种水里", not ok and why == "水里需要睡莲", tostring(why))
        ok, why = world:plant(1, 1, "LilyPad")
        check("睡莲不能种在陆地", not ok and why == "只能种在水里", tostring(why))
        ok, why = world:plant(1, 1, "SeaShroom")
        check("水生植物不能种在陆地", not ok and why == "只能种在水里", tostring(why))
        ok, why = world:plant(1, 3, "LilyPad")
        check("睡莲种进水里", ok, tostring(why))
        local pad = world:plant_at(1, 3)
        ok, why = world:plant(1, 3, "SeaShroom")
        check("睡莲上可以再种一株", ok, tostring(why))
        local top = world:plant_at(1, 3)
        check("格子对外暴露最上面那株", top and top.kind == "SeaShroom", top and top.kind or "nil")
        check("睡莲仍托着载荷", pad and pad.occupant == top and pad.hp > 0)
        -- 僵尸先啃上面那株，睡莲在载荷死掉前不挨打
        local zombie = world:spawn_zombie("NormalZombie", 3)
        zombie.x = top.x + 6
        zombie.bite_speed = 1
        local pad_hp, top_hp = pad.hp, top.hp
        tick_for(world, 19 / 60, 1 / 60)
        check("首口前载荷和睡莲保持满韧性", top.hp == top_hp and pad.hp == pad_hp)
        world:tick(1 / 60)
        check("僵尸先啃载荷", top.hp == top_hp - 50 and pad.hp == pad_hp,
                ("%d/%d"):format(top.hp, pad.hp))
        world:remove_plant(top)
        check("铲掉载荷后睡莲还在", world:plant_at(1, 3) == pad and pad.occupant == nil)
end

-- 枪口出生点要跟实体绘制高度同口径：格高 > 120 的场景里，子弹不能还落在
-- 118px 基准坐标上（否则从植物脖子/身体中间冒出来）。
do
        local Board = require "src.core.board"
        local config = require "src.config"
        local Rules = require "src.battle.rules"
        local board = Board.of("Pool")
        local world = World.new({ scene = "pool", board = board, seed = 7, sun = 500,
                deck = { "PeaShooter" }, waves = {} })
        world:plant(2, 1, "PeaShooter")
        local plant = world:plant_at(2, 1)
        local zombie = world:spawn_zombie("NormalZombie", 1)
        zombie.x = plant.x + 300
        local shoot
        for _ = 1, 30 do
                world:tick(0.05)
                for _, ev in ipairs(world.events) do
                        if ev.type == "shoot" then
                                shoot = ev
                        end
                end
                if shoot then
                        break
                end
        end
        local def = Rules.plants.PeaShooter
        local scale = board.ch / config.entity.base_cell_h
        check("枪口出生点随格高等比缩放", shoot and def and def.muzzle
                and math.abs((shoot.x - plant.x) - def.muzzle.x * scale) < 0.2
                and math.abs((shoot.y - plant.y) - def.muzzle.y * scale) < 0.2,
                shoot and ("%s,%s"):format(shoot.x - plant.x, shoot.y - plant.y) or "no shoot event")
        check("枪口不再是 118px 基准原值", shoot and math.abs((shoot.y - plant.y) - def.muzzle.y) > 1,
                shoot and tostring(shoot.y - plant.y) or "no shoot event")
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
        tick_for(world, 8)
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

do
	-- i18n：UI chrome 中英切换（不落盘），单位名取 gen/data/units.lua 的 en 字段。
	local i18n = require "src.ui.i18n"
	i18n.reset()
	i18n.set_lang("zh", false)
	check("中文文案", i18n.t "levels.title" == "精选挑战", i18n.t "levels.title")
	i18n.set_lang("en", false)
	check("英文文案", i18n.t "levels.title" == "Featured Challenges", i18n.t "levels.title")
	check("英文单位名", i18n.unit_name("PeaShooter", "豌豆射手") == "Peashooter",
		i18n.unit_name("PeaShooter", "豌豆射手"))
	check("英文场景名", i18n.scene_label("NightPool", "夜晚泳池") == "Pool (Night)",
		i18n.scene_label("NightPool", "夜晚泳池"))
	check("失败原因翻译", i18n.auto("阳光不足") == "Not enough sun", i18n.auto("阳光不足"))
	check("未知字符串不硬翻", i18n.auto("某种植物") == "某种植物", i18n.auto("某种植物"))
	check("带参数文案", i18n.t("battle.wave", 1, 20) == "Wave 1 / 20",
		i18n.t("battle.wave", 1, 20))
	check("英文关卡名（植物）", i18n.level_name({ kind = "level", name = "寒冰射手" }) == "Snow Pea",
		i18n.level_name({ kind = "level", name = "寒冰射手" }))
	check("英文关卡名（IZ）",
		i18n.level_name({ kind = "customIZ", file = "102CustomIZ1-1.txt" }) == "Chapter 1 · 1-1",
		i18n.level_name({ kind = "customIZ", file = "102CustomIZ1-1.txt" }))
	check("英文关卡名（教程）",
		i18n.level_name({ kind = "customIZ", file = "104CustomIZ1-3教程.txt" }) == "Chapter 1 · 1-3 Tutorial",
		i18n.level_name({ kind = "customIZ", file = "104CustomIZ1-3教程.txt" }))
	i18n.set_lang("zh", false)
	check("中文关卡名沿用原名", i18n.level_name({ kind = "level", name = "寒冰射手" }) == "寒冰射手",
		i18n.level_name({ kind = "level", name = "寒冰射手" }))

	-- 中英共用一份带拉丁字形的 CJK 字体：英文界面里的“简体中文”不能落到纯拉丁字体上。
	local config = require "src.config"
	check("中英系统字体候选一致", config.font.families.en[1] == config.font.families.zh[1],
		tostring(config.font.families.en[1]))
	check("中英兜底是同一份 Noto", config.font.fallback.en == config.font.fallback.zh
		and config.font.fallback.en == "build/fonts/NotoSansSC-Regular.ttf", tostring(config.font.fallback.en))
	i18n.reset()
end

do
	-- 波次事件：表现层靠它播警报/切 boss 曲，不进 hash。
	local World = require "src.battle.world"
	local Day = require "src.modes.day"
	local level = Day.level_1_1()
	level.waves = { { at = 0, list = { "NormalZombie" }, big = true } }
	local world = World.new(level)
	world:tick(1 / 30)
	local wave_event, big_event = nil, nil
	for _, ev in ipairs(world.events) do
		if ev.type == "wave" then
			wave_event = wave_event or ev
			if ev.big then
				big_event = ev
			end
		end
	end
	check("波次事件已发出", wave_event ~= nil and wave_event.wave == 1 and wave_event.last,
		wave_event and tostring(wave_event.wave) or "nil")
	check("大波事件带 big 标记", big_event ~= nil, big_event and tostring(big_event.wave) or "nil")
end

print("")
if failures > 0 then
	print(("FAILED: %d"):format(failures))
	os.exit(1)
end
print "ALL OK"
