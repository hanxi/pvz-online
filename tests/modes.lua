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
		world.conveyor.timer = 0
		world:tick(1 / 60)
		check("传送带会产出卡", #world.conveyor.items > 0, tostring(#world.conveyor.items))
		local kind = world.conveyor.items[1]
		local ok, reason = world:plant(1, 1, kind)
		check("传送带卡可直接种下", ok, tostring(reason))
		check("传送带种卡不扣阳光", world.sun == 0, tostring(world.sun))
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
						-- 投放列不越过红线（线以右才是可投放区）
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
