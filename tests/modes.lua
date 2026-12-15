-- 关卡构建门禁：297 关全部能从数据构建成可跑的 level，且几何/卡池/波次自洽。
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

local Catalog = require "src.data.catalog"
local Build = require "src.modes.build"
local Rules = require "src.battle.rules"
local World = require "src.battle.world"

local stages, err = Catalog.stages()
check("gen.data.stages 可加载", stages ~= nil, err)

if not stages then
	print("\nFAILED: 1")
	os.exit(1)
end

local built, failed = 0, 0
local bad_list = {}
local wave_total, zombie_total, pre_total = 0, 0, 0
local waves_zero, deck_empty = 0, 0
local row_mismatch, scene_missing = 0, 0
local by_kind = {}

for _, stage in ipairs(stages) do
	local level, berr = Build.plan(stage.id)
	if not level then
		failed = failed + 1
		bad_list[#bad_list + 1] = ("%s: %s"):format(tostring(stage.id), tostring(berr))
	else
		built = built + 1
		by_kind[level.mode] = (by_kind[level.mode] or 0) + 1

		local board = level.board
		if not board.shift then
			-- MidMap 是真实存在的 7 行大地图（1 关用它），所以上限放到 8
			if board.rows < 3 or board.rows > 8 or board.cols < 8 or board.cols > 12 then
				row_mismatch = row_mismatch + 1
				bad_list[#bad_list + 1] = ("%s: 场景几何异常 %s"):format(tostring(stage.id), board:describe())
			end
		end
		if board.key == nil then
			scene_missing = scene_missing + 1
		end

		if level.mode == "level" then
			if #level.waves == 0 then
				waves_zero = waves_zero + 1
				bad_list[#bad_list + 1] = ("%s: 无波次"):format(tostring(stage.id))
			end
			if #level.deck == 0 then
				deck_empty = deck_empty + 1
				bad_list[#bad_list + 1] = ("%s: 卡组为空"):format(tostring(stage.id))
			end
			-- 波次时间必须严格递增，且首波不能是负时间
			local last = -1
			for i, wave in ipairs(level.waves) do
				if wave.at <= last then
					bad_list[#bad_list + 1] = ("%s: 第 %d 波时间未递增"):format(tostring(stage.id), i)
					break
				end
				last = wave.at
				for _, zid in ipairs(wave.list) do
					if not Rules.zombies[zid] then
						bad_list[#bad_list + 1] = ("%s: 波次含未知僵尸 %s"):format(tostring(stage.id), zid)
						break
					end
				end
			end
			if level.waves[1] and level.waves[1].at < 0 then
				bad_list[#bad_list + 1] = ("%s: 首波时间 < 0"):format(tostring(stage.id))
			end
			if level.waves[#level.waves] and not level.waves[#level.waves].final then
				bad_list[#bad_list + 1] = ("%s: 末波未标记 final"):format(tostring(stage.id))
			end
			for _, pid in ipairs(level.deck) do
				if not Rules.plants[pid] then
					bad_list[#bad_list + 1] = ("%s: 卡组含未知植物 %s"):format(tostring(stage.id), pid)
					break
				end
			end
			wave_total = wave_total + #level.waves
			for _, wave in ipairs(level.waves) do
				zombie_total = zombie_total + #wave.list
			end
		else
			if #level.izZombies == 0 then
				bad_list[#bad_list + 1] = ("%s: IZ 关卡没有可放置僵尸"):format(tostring(stage.id))
			end
		end
		pre_total = pre_total + #level.pre
	end
end

check("297 关全部构建成功", failed == 0, ("%d 失败: %s"):format(failed, table.concat(bad_list, "; ")))
check("普通关都有波次", waves_zero == 0, tostring(waves_zero))
check("普通关都有卡组", deck_empty == 0, tostring(deck_empty))
check("场景几何在 3~8 行 / 8~12 列", row_mismatch == 0, tostring(row_mismatch))
check("场景 key 已解析", scene_missing == 0, tostring(scene_missing))
check("构建数量 = 297", built == 297, tostring(built))
check("普通关波次总量 > 3000", wave_total > 3000, tostring(wave_total))
check("预置植物被保留", pre_total > 0, tostring(pre_total))

print(("  统计  普通关 %d / IZ %d，波次 %d，出怪 %d 只，预置 %d 棵")
	:format(by_kind.level or 0, by_kind.iz or 0, wave_total, zombie_total, pre_total))

-- 4.1 取证样本：1034 的生效生命倍率为 1，1250 的配置为 0.9。
do
	local w1034 = World.new(assert(Build.plan(1034)))
	check("1034 读取首波 5 秒、波间 20 秒", w1034.level.waves[1].at == 5 and w1034.level.waves[2].at == 25)
	check("1034 传送带保留 9 张卡及重复项", #w1034.level.conveyor.list == 9
		and w1034.level.conveyor.list[2] == "PeaShooter" and w1034.level.conveyor.list[6] == "PeaShooter")
	local z1034 = w1034:spawn_zombie("NormalZombie", 1)
	check("1034 普僵 270 HP", z1034.hp == 270 and z1034.max_hp == 270)
	check("1034 零速度字段回退至倍率 1", w1034.level.speed_mult == 1)
	local w1250 = World.new(assert(Build.plan(1250)))
	local z1250 = w1250:spawn_zombie("NormalZombie", 1)
	check("1250 普僵 243 HP", z1250.hp == 243 and z1250.max_hp == 243)
	check("1173 速度字段 1 保持基础速度", assert(Build.plan(1173)).speed_mult == 1)
end

do
	local level = assert(Build.plan(1157))
	local found_jackbox = false
	for _, wave in ipairs(level.waves) do
		for _, kind in ipairs(wave.list) do
			found_jackbox = found_jackbox or kind == "JackboxZombie"
		end
	end
	check("1157 第 1 波只有 1 点，预算不足时改派普僵", #level.waves[1].list == 1
		and level.waves[1].list[1] == "NormalZombie")
	check("1157 预算充足后可以抽到关卡候选玩偶匣僵尸", found_jackbox)
end

local function advance_until_event(world, event_type, wave_number, seconds)
	for _ = 1, seconds * 60 do
		world:tick(1 / 60)
		for _, event in ipairs(world.events) do
			if event.type == event_type and event.wave == wave_number then
				return world.time, event
			end
		end
	end
end

do
	local level = assert(Build.plan(1034))
	local budget_ok = true
	for number, wave in ipairs(level.waves) do
		local spent = 0
		for index, kind in ipairs(wave.list) do
			if not (wave.big and index == #wave.list) then
				spent = spent + Rules.zombies[kind].summonLevel
			end
		end
		budget_ok = budget_ok and spent == math.max(1, 5 * number // 3)
	end
	check("1034 难度 2 用点数预算，旗帜波额外派旗手", budget_ok
		and level.waves[10].list[#level.waves[10].list] == "FlagZombie")

	local slow = World.new(level)
	local first = advance_until_event(slow, "wave", 1, 6)
	local second = advance_until_event(slow, "wave", 2, 21)
	check("1034 保持第一波存活时在 5 秒和 25 秒出怪", first and second
		and math.abs(first - 5) < 1e-6 and math.abs(second - 25) < 1e-6)

	local fast = World.new(level)
	first = advance_until_event(fast, "wave", 1, 6)
	check("1034 首波生成时保留开场以来累计的韧性采样时间", first and
		math.abs(fast.wave_clock.sample - 56 / 60) < 1e-6)
	local z = assert(fast.zombies[1])
	local mower = fast.mowers[z.row]
	mower.used, mower.active, mower.x = true, true, z.x
	second = advance_until_event(fast, "wave", 2, 5)
	check("1034 快速清空第一波在第 305 帧采样，第 413 帧出第二波", z.state == "die" and second
		and math.abs(second - 413 / 60) < 1e-6, tostring(second))
end

do
	local world = World.new({ board = assert(Build.plan(1034)).board, deck = {}, wave_interval = 20,
		waves = { { at = 0, list = { "DoorZombie" } }, { at = 20, list = { "NormalZombie" } } },
	})
	world:tick(1 / 60)
	local z = assert(world.zombies[1])
	check("铁门出生时按 270 + 1100 × 20% 计量", math.abs(world.wave_clock.health - 490) < 1e-6)
	world.projectiles[1] = { kind = "pea", row = z.row, x = z.x - 10, y = z.y, dmg = 20 }
	world:tick(1 / 60)
	check("正面命中使铁门剩余二类防具降为 1080", z.armor2_hp == 1080)
	world.projectiles[1] = { kind = "lob", row = z.row, x = z.x, y = z.y, dmg = 20, arc = true }
	for _ = 1, 60 do
		world:tick(1 / 60)
	end
	check("投掷绕过二类防具后更新当前波血量", z.armor2_hp == 1080
		and math.abs(world.wave_clock.health - 466) < 1e-6, tostring(world.wave_clock.health))
end

do
	local level = assert(Build.plan(1116))
	local world = World.new(level)
	world.next_wave = 9
	world.wave_clock.countdown = 0
	check("1116 第 9 波的提前出兵阈值为 0", advance_until_event(world, "wave", 9, 1)
		and world.wave_clock.threshold == 0)
	local z = assert(world.zombies[1])
	for i = 2, #world.zombies do
		world.zombies[i].charmed = true
	end
	local hold = advance_until_event(world, "wave_warning", 10, 6)
	check("第 9 波仍有存活敌人时不缩短到旗帜警报", not hold and world.next_wave == 10)
	z.charmed = true
	local warning = advance_until_event(world, "wave_warning", 10, 4)
	check("第 10 波警报发出时未刷怪", warning and world.next_wave == 10)
	local spawn, event = advance_until_event(world, "wave", 10, 6)
	check("第 10 波警报 5 秒后才派兵", warning and spawn and event.warned
		and event.big and math.abs(spawn - warning - 5) < 1e-6)

	world = World.new(level)
	world.next_wave = 39
	world.wave_clock.countdown = 0
	world:tick(1 / 60)
	check("1116 第 39 波标记末波并直接发怪", world.events[1] and world.events[1].type == "wave"
		and world.events[1].last and not world.events[1].big and world.events[2].type == "spawn"
		and #world.zombies > 0 and world.state == "playing")
end

do
	local level = assert(Build.plan(1116))
	local world = World.new(level)
	world.next_wave = 9
	world.wave_clock.countdown = 0
	advance_until_event(world, "wave", 9, 1)
	check("第 9 波未清场时可以累积提前出波计时",
		not advance_until_event(world, "wave_warning", 10, 6) and world.wave_clock.held > 6)
	world.wave_clock.countdown = 0
	local warning = advance_until_event(world, "wave_warning", 10, 1)
	for _, zombie in ipairs(world.zombies) do
		zombie.charmed = true
	end
	for _ = 1, 90 do
		world:tick(1 / 60)
	end
	local clock = world.wave_clock
	check("警报中仍会采样剩余韧性，清场后清零累计计时",
		warning and clock.warning and clock.health == 0 and clock.held < 1.5 and world.next_wave == 10)
	local spawn = advance_until_event(world, "wave", 10, 5)
	check("警报中的清场不缩短旗波等待", warning and spawn and math.abs(spawn - warning - 5) < 1e-6)
end

do
	local world = World.new({ board = assert(Build.plan(1034)).board, deck = {}, wave_interval = 20,
		waves = {
			{ at = 0, list = { "RandomPlusZombie" }, rows = { 1 } },
			{ at = 20, list = { "NormalZombie" }, rows = { 2 } },
			{ at = 40, list = { "NormalZombie" }, rows = { 3 } },
		},
	})
	advance_until_event(world, "wave", 1, 1)
	local box = assert(world.zombies[1])
	local first_health = world.wave_clock.health
	world.wave_clock.countdown = 0
	advance_until_event(world, "wave", 2, 1)
	check("新波韧性在下次周期采样前叠加到上次读数",
		world.wave_clock.health == first_health + Rules.zombies.NormalZombie.body)
	world.projectiles[1] = { kind = "pea", row = box.row, x = box.x - 10, y = box.y, dmg = box.hp }
	world:update_projectiles(1 / 60)
	local child = world.zombies[3]
	check("上一波的盲盒在本波开箱时登记为本波敌人", child and child.wave == 2 and box.state == "die")
	for _ = 1, 60 do
		world:tick(1 / 60)
	end
	check("刷新后只统计新波，包括本波开箱的僵尸", child and
		math.abs(world.wave_clock.health - (Rules.zombies.NormalZombie.body + child.hp - 0.8 * child.armor2_hp)) < 1e-6)
end

do
	local Adventure = require "src.modes.adventure"
	local terrain_checks = true
	local boundary_cards = { pool = false, roof = false, lawn = false }
	for round = 2, 9 do
		for stage = 1, 45 do
			if not Adventure.is_conveyor(stage) then
				local cleared = 45 * (round - 1) + stage - 1
				local previous = (cleared - 1) % 45 + 1
				local dry = previous < 19 or previous > 36
				local locked = 0
				for _, card in ipairs(Adventure.cards(cleared, stage)) do
					if card.locked then
						local def = Rules.plants[card.kind]
						locked = locked + 1
						terrain_checks = terrain_checks and not (dry and def.water)
							and not (previous >= 37 and def.caltrop)
						boundary_cards.pool = boundary_cards.pool or stage == 37 and def.water
						boundary_cards.roof = boundary_cards.roof or stage == 1 and def.caltrop
						boundary_cards.lawn = boundary_cards.lawn or stage == 19 and def.water
					end
				end
				terrain_checks = terrain_checks and locked == 7
			end
		end
	end
	check("戴夫只从上一关地形允许的池中抽七张",
		terrain_checks and boundary_cards.pool and not boundary_cards.roof and not boundary_cards.lawn)
end

do
	local Adventure = require "src.modes.adventure"
	local first = assert(Adventure.plan(25, 24, { 1 }, false, 5))
	local second = assert(Adventure.plan(25, 69, { 1 }, false, 5))
	local third = assert(Adventure.plan(25, 114, { 1 }, false, 5))
	local normal = assert(Adventure.plan(25, 24, { 1 }, false, 2))
	local skin = assert(Adventure.plan(25, 24, { 1 }, false, 6))
	local short = assert(Build.plan(1116, 1, { difficulty = 5, adventure_round = 2 }))
	local recipe = assert(Build.plan(1150, 1, { difficulty = 5, adventure_round = 2 }))
	local function suffix(level)
		local final = level.waves[#level.waves]
		return final.reinforcement_start and table.concat(final.list, ",", final.reinforcement_start) or ""
	end
	check("难度 5 的四十波首周目在末波追加武装巨人",
		#first.waves == 40 and suffix(first) == "SuperGargantuar"
		and first.waves[1].budget == 3 and first.waves[40].budget == 266)
	local later = "CherryPaperZ95,JacksonDriver,BlackFootball"
	check("第二、三周目均按机枪读报、舞王冰车、黑橄榄的顺序追加",
		#second.waves == 50 and #third.waves == 50 and suffix(second) == later and suffix(third) == later)
	check("难度不等于 5 或总波数不足 40 时不追加",
		suffix(normal) == "" and suffix(skin) == "" and #short.waves == 39 and suffix(short) == "")
	check("配方关使用当前冒险周目决定同一批末波增援",
		#recipe.waves == 40 and suffix(recipe) == later)
	local expected_hp = { SuperGargantuar = 32000, CherryPaperZ95 = 3000, JacksonDriver = 12000, BlackFootball = 15000 }
	for _, level in ipairs({ first, second, recipe }) do
		local function deploy()
			local w = World.new(level)
			w.next_wave = #level.waves
			w.wave_clock.countdown = 1 / 60
			w:tick(1 / 60)
			local waiting = w.next_wave == #level.waves and w.wave_clock.warning and #w.zombies == 0
			for _ = 1, 300 do w:tick(1 / 60) end
			return w, waiting
		end
		local w, warned = deploy()
		local twin = deploy()
		local observed, stats = {}, true
		for _, z in ipairs(w.zombies) do
			if expected_hp[z.kind] then
				observed[#observed + 1] = z.kind
				stats = stats and z.wave == #level.waves and z.max_hp == math.floor(expected_hp[z.kind] * (level.hp_mult or 1))
					and not w:row_all_water(z.row)
			end
		end
		check("末波警报后在可行陆路按顺序派出增援并计入本波",
			warned and w.next_wave == #level.waves + 1 and stats
			and table.concat(observed, ",") == suffix(level) and w:hash() == twin:hash())
		for _, z in ipairs(w.zombies) do
			if not expected_hp[z.kind] then z.state, z.hp, z.die_timer = "die", 0, 0 end
		end
		w:tick(1 / 60)
		check("常规僵尸清空后，存活的末波增援仍会阻止结算", w.state == "playing")
	end

	local w = World.new(assert(Adventure.plan(19, 18, { 1 }, false, 5)))
	local nut = w:place_preplant { id = "WallNut", col = 4, row = 2 }
	w.zombie_bite_rng = function(n) return n end
	local black = w:spawn_zombie("BlackFootball", 2)
	black.x = nut.x + 20
	for _ = 1, 19 do w:update_zombies(1 / 60) end
	local before = nut.hp
	w:update_zombies(1 / 60)
	local first_bite = nut.hp
	for _ = 1, 26 do w:update_zombies(1 / 60) end
	local before_second = nut.hp
	w:update_zombies(1 / 60)
	check("难度 5 把黑橄榄从 1.4 加速至 1.6，第 20 与第 47 步各咬 100",
		black.bite_speed == 1.4 and before == nut.max_hp and first_bite == before - 100
		and first_bite == before_second and nut.hp == before - 200 and #w.projectiles == 0)

	w = World.new(assert(Adventure.plan(25, 69, { 1 }, false, 5)))
	w.level.speed_mult = 1.4
	local driver = w:spawn_zombie("JacksonDriver", 2)
	local x = w.board:col_center(6)
	local ux = w.board.cw / 1.35
	driver.x = x
	w:update_zombies(1)
	local dry = (x - driver.x) / ux
	w:extend_ice_road(2, w.board:col_center(3))
	x = driver.x
	w:update_zombies(1)
	check("舞王冰车在干地和冰道每秒分别走 0.5 与 0.8 单位，不随关卡加速",
		math.abs(dry - 0.5) < 1e-9 and math.abs((x - driver.x) / ux - 0.8) < 1e-9)
	local spike = w:place_preplant { id = "Caltrop", col = 5, row = 2 }
	driver.x = spike.x
	w:resolve_spike_attack(spike, Rules.plants.Caltrop)
	check("舞王冰车首次扎胎扣一半最大韧性，再计 20 点刺击",
		driver.state ~= "die" and driver.hp == 5980)
	w.next_wave = 51
	driver.wave = 50
	spike = w:place_preplant { id = "Caltrop", col = 5, row = 2 }
	w:resolve_spike_attack(spike, Rules.plants.Caltrop)
	w.wave_clock.sample = 1
	w:update_waves(1 / 60)
	check("舞王冰车待爆时仍以保留的韧性参与当前波采样",
		driver.driver_puncture_at and w.wave_clock.health == 5980 and w:alive_zombies() == 0)
	w:jalapeno_fire(2, driver.x, "Jalapeno", 1800)
	local front, rear, dancer = w.zombies[2], w.zombies[3], w.zombies[4]
	w.wave_clock.sample = 1
	w:update_waves(1 / 60)
	check("舞王冰车的三只亡语敌人按序生成，参与清场，独立于波次韧性名单",
		driver.state == "die" and #w.zombies == 4 and w:alive_zombies() == 3 and w.wave_clock.health == 0
		and front.kind == "DriverZombie" and math.abs(front.x - (driver.x - ux)) < 1e-9 and front.wave == nil
		and rear.kind == "SuperDriver" and math.abs(rear.x - (driver.x + ux)) < 1e-9 and rear.wave == nil
		and dancer.kind == "JacksonZombie" and dancer.x == driver.x and dancer.wave == nil)
end

do
	local Adventure = require "src.modes.adventure"
	local first = assert(Adventure.plan(43, 42, { 1 }))
	local second = assert(Adventure.plan(43, 87, { 1 }, false))
	local third = assert(Adventure.plan(43, 132, { 1 }, false))
	local function check_adventure_waves(stage, round, first_count, level)
		local waves = level.waves
		local count = first_count + (round > 1 and 10 or 0)
		local valid = #waves == count and level.wave_interval == 30
		for number, wave in ipairs(waves) do
			local flag = number % 10 == 0
			valid = valid and wave.at == 15 + (number - 1) * 30
				and (wave.big == true) == flag and (wave.list[1] == "FlagZombie") == flag
				and (wave.final == true) == (number == count)
				and wave.budget == (5 * number // 3) * (flag and 2 or 1)
		end
		check(("冒险第 %d 关第 %d 周目有 %d 波，预算和旗波随波号推进"):format(stage, round, count), valid)
	end
	local opening_pool = {
		"NormalZombie",
		"NormalZombie,ConeZombie",
		"NormalZombie,ConeZombie,BucketZombie",
		"NormalZombie,ConeZombie,PolevaulterZombie",
		"NormalZombie,ConeZombie,BucketZombie,PeaShooterZombie",
		"NormalZombie,ConeZombie,BucketZombie,DollDiamond",
		"NormalZombie,ConeZombie,BucketZombie,DollDiamond,CherryPaperZombie",
		"BucketNutZombie,BucketZombie,IronPeaZombie,DoorZombie",
		"NormalZombie,ConeZombie,PolevaulterZombie,BucketNutZombie,DollDiamond,CherryPaperZombie,CherryNutZombie,BucketZombie",
		"NormalZombie,ConeZombie",
		"NormalZombie,ConeZombie,DoorZombie",
		"NormalZombie,ConeZombie,PaperZombie,FootballZombie",
		"NormalZombie,ConeZombie,PaperZombie,FootballZombie,PolevaulterZombie",
		"NormalZombie,ConeZombie,BucketZombie,PaperZombie,FootballZombie,PolevaulterZombie",
		"NormalZombie,ConeZombie,BucketZombie,PaperZombie,FootballZombie,DancerPolZombie",
		"NormalZombie,ConeZombie,BucketZombie,PaperZombie,FootballZombie,DancerPolZombie,JacksonZombie",
		"NormalZombie,ConeZombie,BucketZombie,PaperZombie,TallNutFootballZombie,DancerPolZombie,JacksonZombie",
		"NormalZombie,ConeZombie,BucketZombie,PaperZombie,TallNutFootballZombie,DollDiamond,TallIceNutZombie,DoorZombie,FootballZombie",
	}
	for stage, roster in ipairs(opening_pool) do
		for round = 1, 3 do
			local picks = stage == 1 and round == 1 and { 1, 3 } or { 1 }
			local level = assert(Adventure.plan(stage, stage - 1 + 45 * (round - 1), picks, false))
			local first_count = stage >= 16 and 30 or stage >= 13 and 20 or stage >= 10 and 10
				or ((stage - 1) // 3 + 1) * 10
			check_adventure_waves(stage, round, first_count, level)
			if stage == 4 then
				check(("冒险第 4 关第 %d 周目手套教学按周目开启"):format(round),
					(level.glove_lesson ~= nil) == (round == 1))
			end
			if stage == 7 or stage == 8 then
				check(("冒险第 %d 关第 %d 周目按周目开启练习"):format(stage, round),
					(level.practice ~= nil) == (round == 1))
			end
			if stage >= 10 then
				local cells, valid = {}, #level.features >= 11 and #level.features <= 12
				for _, grave in ipairs(level.features) do
					local key = grave.col * 100 + grave.row
					valid = valid and grave.kind == "grave" and grave.col >= 6 and grave.col <= 10
						and grave.row >= 1 and grave.row <= 5 and not cells[key]
					cells[key] = true
				end
				for i, wave in ipairs(level.waves) do
					valid = valid and (wave.grave_pool ~= nil) == (i == #level.waves)
				end
				check(("冒险第 %d 关第 %d 周目只在右五列放墓碑、只在末旗触发"):format(stage, round), valid)
				check(("冒险第 %d 关第 %d 周目的夜战教学条件"):format(stage, round),
					(level.puff_lesson ~= nil) == (stage == 10 and round == 1)
					and (level.night_lesson ~= nil) == ((stage == 13 or stage == 15) and round == 1))
			end
			if stage >= 16 then
				check(("冒险第 %d 关第 %d 周目开场空场并展示提示"):format(stage, round),
					#(level.pre or {}) == 0 and not level.adventure_hint and level.opening_hint ~= nil)
			elseif stage == 9 then
				check(("冒险第 9 关第 %d 周目显示高坚果提示"):format(round),
					level.opening_hint == "adventure.tall_nut_hint")
			end
			if round == 1 then
				local valid = table.concat(level.wave_pool or {}, ",") == roster
				local allowed = { NormalZombie = true, FlagZombie = true }
				for kind in roster:gmatch("[^,]+") do allowed[kind] = true end
				for number, wave in ipairs(level.waves) do
					for _, kind in ipairs(wave.list) do
						valid = valid and allowed[kind] and not (number < 10 and Rules.zombies[kind].elite)
					end
				end
				check(("冒险第 %d 关只抽取该关候选并补充旗手"):format(stage), valid)
			end
		end
	end
	local pool_rosters = {
		{ "NormalZombie", "ConeZombie" },
		{ "NormalZombie", "ConeZombie", "FootballZombie" },
		{ "NormalZombie", "ConeZombie", "BucketZombie", "SnorkleZombie" },
		{ "NormalZombie", "ConeZombie", "PolevaulterZombie", "PaperZombie", "SubmarineZombie" },
		{ "NormalZombie", "ConeZombie", "BucketZombie", "PaperZombie", "SubmarineZombie", "DriverZombie" },
		{ "NormalZombie", "ConeZombie", "BucketZombie", "DoorZombie", "SubmarineZombie", "SuperDriver" },
		{ "NormalZombie", "ConeZombie", "BucketZombie", "DoorZombie", "SubmarineZombie", "SuperDriver", "DrownZombie" },
		{ "NormalZombie", "ConeZombie", "BucketZombie", "DriverZombie", "SubmarineZombie", "SuperDriver", "DrownZombie" },
		{ "NormalZombie", "ConeZombie", "Dolphinrider", "DriverZombie", "SubmarineZombie", "ElitePaperZombie",
			"DrownZombie", "SuperDriver", "SnorkleZombie" },
	}
	local pool_wave_counts = { 10, 10, 20, 20, 30, 30, 40, 40, 40 }
	for index, roster in ipairs(pool_rosters) do
		local stage = index + 18
		local picks
		if stage ~= 27 then picks = { 1, 37 } end
		for round = 1, 3 do
			local level = assert(Adventure.plan(stage, stage - 1 + 45 * (round - 1), picks, false))
			check_adventure_waves(stage, round, pool_wave_counts[index], level)
			local allowed = { NormalZombie = true, FlagZombie = true }
			for _, kind in ipairs(roster) do allowed[kind] = true end
			local valid = table.concat(level.wave_pool or {}, ",") == table.concat(roster, ",")
			for number, wave in ipairs(level.waves) do
				for _, kind in ipairs(wave.list) do
					valid = valid and allowed[kind] and not (number < 10 and Rules.zombies[kind].elite)
				end
			end
			check(("第 %d 关第 %d 周目从空泳池开局并使用本关候选"):format(stage, round),
				valid and level.sceneKey == "Pool" and level.sun == (stage == 27 and 0 or 300) and #(level.pre or {}) == 0
				and not level.adventure_hint
				and (level.opening_hint ~= nil) == (stage == 19 or stage == 24 and round > 1 or stage == 26))
			if stage >= 22 then
				check(("第 %d 关第 %d 周目的专项教学入口"):format(stage, round),
					(level.kelp_lesson ~= nil) == (stage == 22 and round == 1)
					and (level.heat_lesson ~= nil) == (stage == 24 and round == 1))
			end
		end
	end
	local pool = World.new(assert(Adventure.plan(21, 20, { 1, 37 })))
	local counts = { 7, 7, 0, 0, 7, 7 }
	for _, kind in ipairs({ "FlagZombie", "FootballZombie", "SnorkleZombie", "NormalZombie", "ConeZombie", "BucketZombie" }) do
		local dry = kind == "FlagZombie" or kind == "FootballZombie"
		local row = pool:pick_wave_row(kind, counts)
		local z = pool:spawn_zombie(kind, row)
		local expected = not dry and Rules.zombies[kind].water_form or kind
		check("常规泳池波次选择合法路线并在入水时切换形态 " .. kind,
			pool:row_all_water(row) == (not dry) and z.kind == expected)
	end
	do
		local routed = World.new(assert(Adventure.plan(24, 23, { 1, 37 })))
		local draws = {}
		local function choose(...)
			local picks = { ... }
			draws = {}
			routed.rng = function(n)
				draws[#draws + 1] = n
				return picks[#draws] or 1
			end
		end
		choose(3, 2)
		local row = routed:pick_wave_row("FootballZombie", {})
		check("陆路僵尸先从六路抽中水路，再按四条陆路重抽", row == 2 and table.concat(draws, ",") == "6,4")
		choose(3)
		row = routed:pick_wave_row("NormalZombie", {})
		check("能切换泳圈的普僵保留初抽水路", row == 3 and table.concat(draws, ",") == "6")
		choose(1)
		local land
		row, land = routed:pick_wave_row("ZombieDuck", {})
		check("鸭子普僵抽中陆路时还原为陆地形态", row == 1 and land == "NormalZombie"
			and table.concat(draws, ",") == "6")

		routed.next_wave = 6
		routed.mowers[3].started_wave, routed.mowers[4].started_wave = 5, 5
		choose(1, 2)
		routed:spawn_wave { list = { "SnorkleZombie" } }
		local swimmer = routed.zombies[1]
		check("两条水路均受保护时回退到全场未保护路线，只派出一次", swimmer
			and swimmer.row == 2 and swimmer.kind == "SnorkleZombie" and table.concat(draws, ",") == "4,4")
		routed.mowers[3].started_wave, routed.mowers[4].started_wave = nil, nil
		routed.mowers[2].started_wave = routed.next_wave - 1
		choose(1, 1)
		row = routed:pick_wave_row("KirovZombie", {})
		check("飞艇抽中首行后从余下各行重抽", row == 2 and table.concat(draws, ",") == "5,5")
		routed.mowers[2].started_wave = nil
		choose(1, 3)
		row = routed:pick_wave_row("Gargantuar", { [1] = 1 }, 1)
		check("指定首行的巨人仍按本波计数重选陆路", row == 6 and table.concat(draws, ",") == "5,3")
		choose(3)
		local sled
		row, sled = routed:pick_wave_row("SuperDriver", {}, 2)
		check("无冰道时雪橇冰车在派兵时换成普通雪橇车", row == 2 and sled == "DriverZombie")
		routed:set_feature(3, 2, "ice", 10, true)
		choose(3)
		row, sled = routed:pick_wave_row("SuperDriver", {}, 2)
		check("有冰道时保留雪橇冰车", row == 2 and sled == "SuperDriver")
		choose(1, 1, 1)
		routed.zombies = {}
		routed:spawn_wave { list = { "SnorkleZombie", "NormalZombie" } }
		check("本波计数登记到调整后的实际派兵行", routed.zombies[1].row == 3 and routed.zombies[2].row == 1
			and table.concat(draws, ",") == "6,2,5")

		routed = World.new(assert(Build.plan(1323)))
		choose(1, 2)
		row = routed:pick_wave_row("DriverZombie", {}, 3)
		check("第 1323 关载具抽中河道中间三行时重抽两条岸路", row == 5
			and table.concat(draws, ",") == "5,2")
		choose(3)
		row = routed:pick_wave_row("DriverZombie", {}, 1)
		check("第 1323 关载具可留在首行岸路", row == 1 and table.concat(draws, ",") == "5")
	end
	local final = pool.level.waves[#pool.level.waves]
	pool.zombies, pool.next_wave = {}, #pool.level.waves
	pool:spawn_wave(final)
	check("泳池常规末旗只派出当前波编队", #pool.zombies == #final.list and not pool.grave_rise)
	do
		local fog_rosters = {
			"NormalZombie,ConeZombie",
			"NormalZombie,ConeZombie,JackboxZombie",
			"NormalZombie,ConeZombie,BalloonZombie,PaperZombie",
			"NormalZombie,ConeZombie,BalloonZombie,PaperZombie,DoorZombie",
			"NormalZombie,ConeZombie,KirovZombie,JackboxZombie,BucketZombie",
			"NormalZombie,ConeZombie,PolevaulterZombie,JackboxZombie,MinerZombie,BalloonZombie",
			"NormalZombie,ConeZombie,JackboxZombie,SnowDolphinrider,BalloonZombie,MinerZombie",
			"KirovZombie,NormalZombie,ConeZombie,DoorZombie,SuperJackboxZombie,BucketNutZombie,BucketZombie",
			"NormalZombie,ConeZombie,JackboxZombie,SnowDolphinrider,BalloonZombie,"
				.. "BucketZombie,MinerZombie,IronBalloonZombie,SuperJackboxZombie,KirovZombie",
		}
		for index, roster in ipairs(fog_rosters) do
			local stage = index + 27
			local first_count = stage <= 29 and 10 or stage <= 31 and 20 or stage <= 33 and 30 or 40
			local is_belt = Adventure.is_conveyor(stage) == true
			local picks = not is_belt and { 1 } or nil
			for round = 1, 3 do
				local level = assert(Adventure.plan(stage, stage - 1 + 45 * (round - 1), picks, false))
				check_adventure_waves(stage, round, first_count, level)
				local allowed = { NormalZombie = true, FlagZombie = true }
				for kind in roster:gmatch("[^,]+") do allowed[kind] = true end
				local valid = table.concat(level.wave_pool or {}, ",") == roster
				for number, wave in ipairs(level.waves) do
					for _, kind in ipairs(wave.list) do
						valid = valid and allowed[kind] and not (number < 10 and Rules.zombies[kind].elite)
					end
				end
				check(("第 %d 关第 %d 周目使用雾夜地形及本关候选"):format(stage, round),
					valid and level.sceneKey == "NightPool" and level.sun == (is_belt and 0 or 150)
					and #(level.pre or {}) == 0 and (level.conveyor ~= nil) == is_belt
					and (level.opening_hint ~= nil) == (stage == 28 or stage == 31)
					and (level.lumos_lesson ~= nil) == (stage == 30 and round == 1)
					and (level.magnet_lesson ~= nil) == (stage == 35 and round == 1))
			end
		end
		local fog = World.new(assert(Adventure.plan(30, 29, { 1 })))
		local revisit = World.new(assert(Adventure.plan(30, 30, { 1 })))
		local earlier = World.new(assert(Adventure.plan(28, 30, { 1 })))
		check("首通第 30 关后重玩可用锤子，光照教学继续有效",
			fog.hammer_ready_at == nil and revisit.hammer_ready_at == 0 and revisit.lumos_lesson == 1)
		check("首通第 30 关后重玩第 28 关可用锤子，仍显示开场提示",
			earlier.hammer_ready_at == 0 and earlier.level.opening_hint ~= nil)
		for _, kind in ipairs({ "FlagZombie", "JackboxZombie", "PaperZombie", "DoorZombie", "PolevaulterZombie",
			"MinerZombie", "KirovZombie", "BucketZombie", "BalloonZombie", "NormalZombie", "IronBalloonZombie",
			"SnowDolphinrider", "SuperJackboxZombie", "BucketNutZombie" }) do
			local wet = fog:row_all_water(fog:pick_wave_row(kind, { 7, 7, 0, 0, 7, 7 }))
			local def = Rules.zombies[kind]
			check("雾夜泳池按地形分配路线 " .. kind,
				wet == (def.flying == true or def.water_form ~= nil or kind == "SnowDolphinrider"))
		end
	end
	local roof_opening = {
		{ stage = 37, count = 10, pots = 25, pool = "NormalZombie,ConeZombie" },
		{ stage = 38, count = 10, pots = 15, pool = "NormalZombie,ConeZombie,PogoZombie" },
		{ stage = 39, count = 20, pots = 15, pool = "NormalZombie,ConeZombie,BucketZombie" },
		{ stage = 40, count = 20, pots = 15, pool = "NormalZombie,ConeZombie,BucketZombie,DoorZombie,LadderZombie,BucketNutZombie" },
		{ stage = 41, count = 30, pots = 15, pool = "NormalZombie,ConeZombie,BungiZombie,CatapultZombie,MachineNutZombie" },
		{ stage = 42, count = 30, pots = 15, pool = "NormalZombie,ConeZombie,BucketZombie,SuperPogoZombie,CatapultZombie" },
	}
	for _, spec in ipairs(roof_opening) do
		local stage = spec.stage
		for round = 1, 3 do
			local level = assert(Adventure.plan(stage, stage - 1 + 45 * (round - 1), { 1 }, false))
			check_adventure_waves(stage, round, spec.count, level)
			local pots = true
			for _, item in ipairs(level.pre) do pots = pots and item.id == "Pot" end
			check(("第 %d 关第 %d 周目使用屋顶花盆与本关候选"):format(stage, round),
				level.sceneKey == "Roof" and level.roof_rules and level.sun == 300 and not level.conveyor
				and #level.pre == spec.pots and pots
				and level.opening_hint == (stage == 42 and round == 1 and "adventure.gold_intro" or nil)
				and (level.gold_lesson ~= nil) == (stage == 42 and round == 1)
				and table.concat(level.wave_pool or {}, ",") == spec.pool)
		end
	end
	local later_pool = World.new(assert(Adventure.plan(24, 23, { 1, 37 })))
	for _, kind in ipairs({ "SubmarineZombie", "DriverZombie", "SuperDriver", "DoorZombie" }) do
		local row = later_pool:pick_wave_row(kind, counts)
		check("泳池后段按地形分配路线 " .. kind, later_pool:row_all_water(row) == (kind == "SubmarineZombie"))
	end
	local belt = World.new(assert(Adventure.plan(27, 26)))
	for kind, water in pairs({ Dolphinrider = true, SnorkleZombie = true, DrownZombie = false, ElitePaperZombie = false }) do
		local row = belt:pick_wave_row(kind, counts)
		check("泳池传送带按地形分配路线 " .. kind, belt:row_all_water(row) == water)
	end
	do
		belt.conveyor.items = { "ThreePeater", "Jalapeno", "TorchWood", "ThreePeater" }
		local target = belt:spawn_zombie("NormalZombie", 3)
		local outside = belt:spawn_zombie("NormalZombie", 4)
		check("传送带用火爆辣椒叠种三线射手时立即放出三行火线",
			belt:plant(2, 2, "ThreePeater") and belt:plant(2, 2, "Jalapeno")
			and belt:plant_at(2, 2).kind == "DarkThreePeater" and target.state == "die" and outside.state == "walk")
		belt.fertilizer_due = 1 / 60
		belt.conveyor.timer = 1
		belt:tick(1 / 60)
		local fertilizer = require "tests.lib.adventure_fertilizer"
		check("施肥把焦黑三线还原成三线射手",
			fertilizer.use(belt, 2, 2) and belt:plant_at(2, 2).kind == "ThreePeater" and #belt.equipment == 0)
		check("火炬树桩和三线射手可在传送带正常融合三线火炬",
			belt:plant(4, 2, "TorchWood") and belt:plant(4, 2, "ThreePeater")
			and belt:plant_at(4, 2).kind == "ThreeTorch" and #belt.conveyor.items == 0 and belt.sun == 0)
	end
	do
		local level = assert(Adventure.plan(14, 13, { 1, 3 }))
		local w = World.new {
			board = level.board, deck = {}, waves = { { at = 99999 } },
			fertilizer_on_field = level.fertilizer_on_field, fertilizer_first = level.fertilizer_first,
			fertilizer_interval = level.fertilizer_interval,
		}
		check("冒险自然肥料首袋约 70 秒出现，后续周期 72 秒",
			w.fertilizer_due == 70.5 and level.fertilizer_interval == 72 and not w.fertilizer_stock)
		local function ticks(n)
			for _ = 1, n do w:tick(1 / 60) end
		end
		ticks(70 * 60 + 29)
		check("背景第九次事件前地图上没有肥料", #w.equipment == 0)
		ticks(1)
		local first = w.equipment[1]
		check("到时在地图左上生成可拾取的肥料袋", first and first.kind == "fertilizer" and first.x < w.board.left
			and w:equipment_at(first.x, first.y) == first and not w.fertilizer_stock)
		ticks(30 * 60)
		check("自然肥料在场上等待 30 秒后过期", #w.equipment == 0)
		ticks(42 * 60)
		local second = w.equipment[1]
		local picked = second and w:pick_equipment(second.id, 1)
		ticks(31 * 60)
		check("第二袋按 72 秒周期发放，拾取后暂停过期计时",
			picked and w.held_equipment[1] == second and second.life >= 29.9)
		ticks(41 * 60)
		check("持有的肥料独立于下一袋自然生成的肥料", #w.equipment == 2 and w.held_equipment[1] == second)
	end
	check("通关经典冒险前重玩水草弹与红温关仍进行演示",
		Adventure.plan(22, 24, { 1 }).kelp_lesson and Adventure.plan(24, 24, { 1 }).heat_lesson)
	local loaded_plants = {}
	local lesson22 = assert(Adventure.plan(22, 21, { 1 }))
	for _, kind in ipairs(Adventure.assets(lesson22).usePlant) do loaded_plants[kind] = true end
	check("第 22 关只带豌豆射手也会预载三线水草射手", loaded_plants.Threekelp)
	for _, stage in ipairs({ 2, 3, 5, 6, 9, 11, 12, 14, 16, 17, 18, 19, 20, 21, 23, 25, 26, 27,
		28, 29, 31, 32, 33, 34, 36, 37, 38, 39, 40, 41 }) do
		local picks = not Adventure.is_conveyor(stage) and { 1 } or nil
		local world = World.new(assert(Adventure.plan(stage, stage - 1, picks)))
		local first_opening = advance_until_event(world, "wave", 1, 16)
		local second_opening = advance_until_event(world, "wave", 2, 31)
		check(("冒险第 %d 关空场在 15 秒发首波，首波存活时 30 秒后发下一波"):format(stage),
			first_opening and second_opening and math.abs(first_opening - 15) < 1e-6
			and math.abs(second_opening - first_opening - 30) < 1e-6)
	end
	for _, stage in ipairs({ 2, 11, 19, 28, 41 }) do
		local world = World.new(assert(Adventure.plan(stage, stage - 1, { 1 })))
		world:spawn_wave(world.level.waves[1])
		local board = world.board
		check(("冒险第 %d 关常规波次从草坪右缘外 77/54 格入场"):format(stage),
			math.abs(world.zombies[1].x - (board.right + board.cw * 77 / 54)) < 1e-6)
	end
	check_adventure_waves(43, 1, 40, first)
	check_adventure_waves(43, 2, 40, second)
	check_adventure_waves(43, 3, 40, third)
	for stage = 44, 45 do
		local picks
		if stage == 44 then picks = { 1 } end
		for round = 1, 3 do
			check_adventure_waves(stage, round, 40,
				assert(Adventure.plan(stage, stage - 1 + 45 * (round - 1), picks, false)))
		end
	end

	local budgets, flags, early_pool = true, true, true
	for i, wave in ipairs(first.waves) do
		local flag = i % 10 == 0
		local budget = math.max(1, 5 * i // 3) * (flag and 2 or 1)
		budgets = budgets and wave.budget == budget
		local flag_count = 0
		for _, kind in ipairs(wave.list) do
			if kind == "FlagZombie" then flag_count = flag_count + 1 end
			if i < 10 and kind == "BucketNutZombie" then early_pool = false end
		end
		flags = flags and (wave.big == true) == flag and flag_count == (flag and 1 or 0)
	end
	check("普通难度每波按波号算预算，第 10、20、30、40 波翻倍并派旗手", budgets and flags)
	check("铁桶坚果从第一次旗波开始参与抽取", early_pool)

	local normal, fast = World.new(first), World.new(first)
	local a = advance_until_event(normal, "wave", 1, 16)
	local b = advance_until_event(fast, "wave", 1, 16)
	check("首波倒计时 15 秒，同种子战斗状态相同",
		a and b and math.abs(a - 15) < 1e-6 and normal:hash() == fast:hash())
	if a and b then
		for _, z in ipairs(fast.zombies) do z.charmed = true end
		local early = advance_until_event(fast, "wave", 2, 7)
		local scheduled = advance_until_event(normal, "wave", 2, 31)
		check("清场提前派第二波，有敌时保持 30 秒波间倒计时",
			early and math.abs(early - 1023 / 60) < 1e-6 and scheduled and math.abs(scheduled - a - 30) < 1e-6)
	end

	local flag_test = World.new(first)
	if flag_test.wave_clock then
		flag_test.next_wave = 9
		flag_test.wave_clock.countdown = 0
		advance_until_event(flag_test, "wave", 9, 1)
		local z = assert(flag_test.zombies[1])
		for i = 2, #flag_test.zombies do flag_test.zombies[i].charmed = true end
		local premature = advance_until_event(flag_test, "wave_warning", 10, 7)
		check("第 9 波还有敌人时保留旗波倒计时",
			flag_test.wave_clock.threshold == 0 and not premature and flag_test.next_wave == 10)
		z.charmed = true
		local warning = advance_until_event(flag_test, "wave_warning", 10, 4)
		local spawn, event = advance_until_event(flag_test, "wave", 10, 6)
		check("第 10 波先警报，5 秒后实际出怪",
			warning and spawn and event.warned and event.big and math.abs(spawn - warning - 5) < 1e-6)
	end

	local mower_test = World.new(first)
	mower_test.next_wave = 7
	local enemy = mower_test:spawn_zombie("NormalZombie", 3)
	enemy.x = mower_test.board.left
	mower_test:tick(1 / 60)
	mower_test:tick(1 / 60)
	local function spawn_sample()
		local wave = { list = {} }
		for i = 1, 10 do wave.list[i] = "NormalZombie" end
		local counts = {}
		local number = mower_test.next_wave
		mower_test:spawn_wave(wave)
		for _, zombie in ipairs(mower_test.zombies) do
			if zombie.wave == number then
				counts[zombie.row] = (counts[zombie.row] or 0) + 1
			end
		end
		return counts
	end
	local protected = spawn_sample()
	check("割草机触发后避开该行，其他行在同波内均匀分担",
		mower_test.mowers[3].used and not protected[3]
		and (protected[1] or 0) >= 2 and (protected[2] or 0) >= 2
		and (protected[4] or 0) >= 2 and (protected[5] or 0) >= 2)
	mower_test.next_wave = 9
	local cleared = spawn_sample()
	check("相隔三波后恢复该行派兵", table.concat(cleared, ",") == "2,2,2,2,2")
end

do
	local Adventure = require "src.modes.adventure"
	local indices = {}
	for i, card in ipairs(Adventure.cards(42, 43)) do
		if not card.secondary and (card.kind == "SunFlower" or card.kind == "Melonpult" or card.kind == "IceShroom") then
			indices[#indices + 1] = i
		end
	end
	local world = World.new(assert(Adventure.plan(43, 42, indices)))
	world.sun = 800
	local pot = world:plant_at(3, 1)
	check("屋顶花盆可种向日葵", world:plant(3, 1, "SunFlower"))
	for _ = 1, 451 do world:tick(1 / 60) end
	local sun_before = world.sun
	check("叠种向日葵花费 50 阳光并保留花盆",
		world:plant(3, 1, "SunFlower") and world.sun == sun_before - 50
		and world:plant_at(3, 1).kind == "TwinFlower" and world:plant_at(3, 1).on == pot)
	local twin = world:plant_at(3, 1)
	check("融合后的双子向日葵重新抽取 4–7 秒首产计时",
		twin.production_timer >= 4 and twin.production_timer <= 7 and not twin.sun_release_left)
	world.sun_rng = function(n) return n == 1001 and 501 or 1 end
	local before = #world.suns
	world:update_plants(twin.production_timer + 1 / 60)
	check("双子向日葵产出前延时半秒，循环基数 20 秒",
		#world.suns == before and twin.sun_release_left == 0.5 and twin.production_timer == 20)
	world:update_plants(0.5)
	check("双子向日葵一次产出两枚 25 阳光",
		#world.suns == before + 2 and world.suns[before + 1].value == 25
		and world.suns[before + 2].value == 25)

	local melon_pot = world:plant_at(5, 3)
	check("西瓜投手与寒冰菇通过选卡融合成冰瓜",
		world:plant(5, 3, "Melonpult") and world:plant(5, 3, "IceShroom")
		and world:plant_at(5, 3).kind == "WinterMelon" and world:plant_at(5, 3).on == melon_pot)
	local door = assert(world:spawn_zombie("DoorZombie", 3))
	local giant = assert(world:spawn_zombie("Gargantuar", 4))
	door.x, giant.x = world.board:col_center(9), world.board:col_center(9)
	door.state = "attack"
	giant.freeze_timer = 5
	check("冰瓜使用预判投掷弹道",
		world:fire_projectile(world:plant_at(5, 3), Rules.plants.WinterMelon)
		and world.projectiles[1].arc_target and world.projectiles[1].winter_melon)
	for _ = 1, 90 do world:update_projectiles(1 / 60) end
	check("冰瓜直击分别打铁门与本体并施加 50 冻结值",
		door.armor2_hp == 1020 and door.hp == 1210 and door.freeze_value == 50 and door.cold)
	check("冰瓜满额溅射对冻结目标先乘四再取整为 105 点", giant.hp == giant.max_hp - 105)
end

-- 101 的原版红线实参为 0 基列 2，Lua 第 3 列正好有两株向日葵。
do
	local world = World.new(assert(Build.plan(101)))
	check("101 线左可以投普僵", world:place_zombie("NormalZombie", 2, 2))
	check("101 左侧投放落在 Lua 第 3 列", world.zombies[1]
		and world.zombies[1].x == world.board:col_center(3))
	for _ = 1, 60 do
		world:tick(1 / 60)
	end
	check("101 线右可以投普僵", world:place_zombie("NormalZombie", 4, 4))
	check("101 右侧投放保留点击列", world.zombies[2]
		and world.zombies[2].x == world.board:col_center(4))
	for _ = 1, 120 * 60 do
		world:tick(1 / 60)
	end
	check("101 两株产阳光植物共入账 500", world.sun == 700 and world.stats.sun == 500,
		tostring(world.sun))
	check("101 只吃空投兵的两路", world.brains == 2 and world.brain_rows[2] and world.brain_rows[4])
end

-- 抽一个真实关卡跑到结束：波次必须能推进，胜负必须收敛
do
	local level = Build.plan(1018)
	check("1018 可构建", level ~= nil)
	if level then
		local world = World.new(level)
		check("World 用场景棋盘", world.board.key == level.sceneKey, tostring(world.board.key))
		check("割草机数量 = 行数", #world.mowers == level.board.rows,
			("%d/%d"):format(#world.mowers, level.board.rows))

		-- 用 10 秒步进把首波推出来（首波默认 20~25s）
		for _ = 1, 60 * 60 do
			world:tick(1 / 60)
			if #world.zombies > 0 then
				break
			end
		end
		check("首波能刷出僵尸", #world.zombies > 0, tostring(#world.zombies))
		check("出怪位置在场景右侧", world.zombies[1] and world.zombies[1].x > level.board.right,
			world.zombies[1] and tostring(world.zombies[1].x))
	end
end

-- 预置植物真的落到棋盘上
do
	local level = Build.plan(1018)
	if level and #level.pre > 0 then
		local world = World.new(level)
		check("预置植物已落盘", #world.plants == #level.pre,
			("%d/%d"):format(#world.plants, #level.pre))
		check("预置植物不花阳光", world.sun == level.sun, tostring(world.sun))
	end
end

-- 客户端预置在泳池里的层叠：1216 同一格先写浮空植物、后写睡莲，
-- 承托层要垫到底座，格子对外暴露浮空植物。
do
	local level = Build.plan(1216)
	local world = World.new(level)
	local top = world:plant_at(1, 3)
	check("预置层叠顶层是载荷", top and top.kind == "PeaBlover", top and top.kind or "nil")
	world:remove_plant(top)
	local base = world:plant_at(1, 3)
	check("删掉载荷后睡莲仍托底", base and base.kind == "LilyPad", base and base.kind or "nil")
end

-- 传送带关（42 个）：卡从带来，不花阳光
do
	local conv
	for _, stage in ipairs(stages) do
		local level = Build.plan(stage.id)
		if level and level.conveyor then
			conv = level
			break
		end
	end
	check("存在传送带关卡", conv ~= nil)
	if conv then
		local world = World.new(conv)
		local initial_sun = world.sun
		world.conveyor.timer = 0
		world:tick(1 / 60)
		check("传送带会产出卡", #world.conveyor.items > 0, tostring(#world.conveyor.items))
		local kind = world.conveyor.items[1]
		local ok, reason = world:plant(1, 1, kind)
		check("传送带卡可直接种下", ok, tostring(reason))
		check("传送带种卡不扣阳光", world.sun == initial_sun, tostring(world.sun))
	end
end

-- 无头模拟整局：一个笨 AI（能种就种）把真实关卡跑到 win/lost。
-- 这是不依赖窗口的整局回归：波次、出怪、预置、割草机、胜负都走一遍。
local function simulate(level, budget_s)
	local world = World.new(level)
	local dt = 1 / 30
	local t, act = 0, 0
	local planted = 0
	local saw_zombie = false
	while t < budget_s and world.state == "playing" do
		world:tick(dt)
		t = t + dt
		act = act + dt
		for i = #world.suns, 1, -1 do
			world:collect(world.suns[i])
		end
		if #world.zombies > 0 then
			saw_zombie = true
		end
		if act >= 0.5 then
			act = 0
			local cards = world.conveyor and world.conveyor.items or level.deck
			for _, kind in ipairs(cards) do
				local def = Rules.plants[kind]
				if def then
					local first_col = def.archetype == "producer" and 1 or 2
					for col = first_col, math.min(4, level.board.cols) do
						for row = 1, level.board.rows do
							if world:can_plant(col, row, kind) then
								if world:plant(col, row, kind) then
									planted = planted + 1
								end
								break
							end
						end
					end
					break
				end
			end
		end
	end
	return world, planted, saw_zombie, t
end

do
	local level = Build.plan(1018)
	local world, planted, saw_zombie, secs = simulate(level, 1800)
	check("整局模拟：真实种下了植物", planted >= 5, tostring(planted))
	check("整局模拟：僵尸进场了", saw_zombie)
	check("整局模拟：结果收敛", world.state == "won" or world.state == "lost", world.state)
	print(("  整局模拟 1018: %.0fs 种下 %d 棵 -> %s（波次 %d/%d，击杀 %d）")
		:format(secs, planted, world.state, world.next_wave - 1, #level.waves, world.stats.killed))
end

-- 我是僵尸（92 关）：预置防守植物 + 花阳光放僵尸，打到胜负收敛
do
	local iz_list = {}
	for _, stage in ipairs(Catalog.stages("customIZ") or {}) do
		local level = Build.plan(stage.id)
		if level then
			iz_list[#iz_list + 1] = level
		end
	end
	check("IZ 关卡数量 = 92", #iz_list == 92, tostring(#iz_list))

	local bad_plants, bad_zombies, no_defense = 0, 0, 0
	for _, level in ipairs(iz_list) do
		for _, item in ipairs(level.izPlants or {}) do
			if not Rules.plants[item.id] then
				bad_plants = bad_plants + 1
			end
		end
		for _, zid in ipairs(level.izZombies or {}) do
			if not Rules.zombies[zid] then
				bad_zombies = bad_zombies + 1
			end
		end
		if #(level.izPlants or {}) == 0 then
			no_defense = no_defense + 1
		end
	end
	check("IZ 防守植物都有数值定义", bad_plants == 0, tostring(bad_plants))
	check("IZ 僵尸卡都有数值定义", bad_zombies == 0, tostring(bad_zombies))
	check("每关都有防守植物", no_defense == 0, tostring(no_defense))

	-- 第一关跑到结束：不断放最便宜的僵尸
	local level = iz_list[1]
	if level then
		local world = World.new(level)
		check("IZ 无割草机", #world.mowers == 0, tostring(#world.mowers))
		check("IZ 防守植物落盘", #world.plants > 0, tostring(#world.plants))

		local cheapest, cost = nil, 1e9
		for _, zid in ipairs(level.izZombies) do
			local d = Rules.zombies[zid]
			if d and (d.cost or 50) < cost then
				cheapest, cost = zid, d.cost or 50
			end
		end
		check("IZ 能找到便宜僵尸", cheapest ~= nil, tostring(cheapest))

		local dt, t, act, placed = 1 / 30, 0, 0, 0
		local lane = 1
		while t < 900 and world.state == "playing" do
			world:tick(dt)
			t = t + dt
			act = act + dt
			for i = #world.suns, 1, -1 do
				world:collect(world.suns[i])
			end
			if act >= 0.6 then
				act = 0
				-- 逐道轮流放：目标是把每道的脑子都吃掉
				for _ = 1, world.board.rows do
					local row = ((lane - 1) % world.board.rows) + 1
					lane = lane + 1
					if cheapest and not world.brain_rows[row] and world:can_place_zombie(cheapest, row) then
						if world:place_zombie(cheapest, row) then
							placed = placed + 1
						end
						break
					end
				end
			end
		end
		check("IZ 放出了僵尸", placed > 0, tostring(placed))
		check("IZ 结果收敛", world.state == "won" or world.state == "lost", world.state)
		print(("  IZ 模拟 %s: %.0fs 放 %d 只 -> %s（脑子 %d/%d，剩植物 %d）")
			:format(tostring(level.id), t, placed, world.state, world.brains or 0,
				world.brain_total or 0, #world.plants))
	end
end

-- 美术覆盖：297 关引用的实体里有多少条在骨架清单里有 rig（没骨架的会隐形但仍然可玩）。
-- 口径是「清单里有骨架」（tools/manifest/rig_entities*.json），不是「本次导出到 gen/rigs 的套数」：
-- make assets rigs 默认已按全量清单导出；ASSETS_MINIMAL=1 时只剩 M1 的五个小样，
-- 但这里仍按清单口径断言（运行时缺骨架会退到立绘静态兜底，见 src/view/actors.lua）。
do
	local refs = {}
	for _, st in ipairs(stages) do
		local d = Catalog.stage_detail(st.id) or {}
		for _, list in ipairs({ d.usePlant, d.zombiesToAppear, d.izZombies }) do
			for _, k in ipairs(list or {}) do
				refs[k] = true
			end
		end
		for _, list in ipairs({ d.prePlant, d.izPlants }) do
			for _, it in ipairs(list or {}) do
				if it.id then
					refs[it.id] = true
				end
			end
		end
	end
	local n, have, miss = 0, 0, {}
	for k in pairs(refs) do
		n = n + 1
		local u = Catalog.plant(k) or Catalog.zombie(k)
		if u and u.art and u.art.rig then
			have = have + 1
		else
			miss[#miss + 1] = k
		end
	end
	table.sort(miss)
	check("实体美术覆盖 >= 85%", n > 0 and have / n >= 0.85, ("%d/%d"):format(have, n))
	print(("  美术覆盖 %d/%d（无骨架 %d：%s）"):format(have, n, #miss,
		table.concat(miss, ",", 1, math.min(#miss, 8))))
end

-- IZ 可通关率（基准线）：用「最便宜僵尸逐道轮流放」这一笨打法扫 92 关。
-- 这不是难度标准，只是防回归的底线：IZ 数值（阳光、僵尸价格、啃咬/开火）一旦改坏，
-- 这个数会立刻掍下来。客户端关卡是按它自己的「推荐难度」调过的，本作不复制那套难度系数，
-- 所以这里要求的是「至少还能通一部分」，具体清单见 docs/iz-balance.md。
do
	local function spam(level, budget)
		local world = World.new(level)
		local dt, t, act = 1 / 30, 0, 0
		local cheapest, cost = nil, 1e9
		for _, zid in ipairs(level.izZombies or {}) do
			local d = Rules.zombies[zid]
			if d and (d.cost or 50) < cost then
				cheapest, cost = zid, d.cost or 50
			end
		end
		local lane = 1
		while t < budget and world.state == "playing" do
			world:tick(dt)
			t = t + dt
			act = act + dt
			if act >= 0.6 then
				act = 0
				for _ = 1, level.board.rows do
					local row = ((lane - 1) % level.board.rows) + 1
					lane = lane + 1
					if cheapest and not world.brain_rows[row] then
						-- 保留历史基线打法的固定点击列，便于与旧结果比较。
						local col = math.max(1, (level.redlineColumn or 0) + 1)
						if world:can_place_zombie(cheapest, row, col) then
							world:place_zombie(cheapest, row, col)
							break
						end
					end
				end
			end
		end
		return world
	end

	local winnable, total = 0, 0
	for _, stage in ipairs(Catalog.stages("customIZ") or {}) do
		local level = Build.plan(stage.id)
		if level then
			total = total + 1
			if spam(level, 600).state == "won" then
				winnable = winnable + 1
			end
		end
	end
	check("IZ 基准打法可通关 >= 20 关", winnable >= 20, ("%d/%d"):format(winnable, total))
	print(("  IZ 基准通关率: %d/%d"):format(winnable, total))
end

if failures == 0 then
	print("\nMODES OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
