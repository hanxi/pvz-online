-- 帧同步地基门禁：World 哈希确定性 / Host 单机 loopback / 双实例 lockstep / 卡帧 / 回放 / 合作分工。
-- 纯 Lua，不依赖 soluna，也不需要真网络（两端用 send/receive 直连）。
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

local World = require "src.battle.world"
local Host = require "src.battle.host"
local Build = require "src.modes.build"
local Lockstep = require "src.net.lockstep"

local level = Build.plan(1018)
check("测试关卡可构建", level ~= nil)

-- 1) 世界哈希：同关卡 + 同 tick 数 → 同哈希；不同操作 → 不同哈希
do
	local a = World.new(level)
	local b = World.new(level)
	local same = true
	for _ = 1, 300 do
		a:tick(1 / 60)
		b:tick(1 / 60)
		if a:hash() ~= b:hash() then
			same = false
			break
		end
	end
	check("同状态双世界哈希一致", same)
	check("哈希是整数", math.type(a:hash()) == "integer" or a:hash() % 1 == 0, tostring(a:hash()))

	local c = World.new(level)
	for _ = 1, 300 do
		c:tick(1 / 60)
	end
	c.sun = c.sun + 25
	check("状态变化后哈希不同", c:hash() ~= a:hash(),
		("%s vs %s"):format(tostring(c:hash()), tostring(a:hash())))
end

-- 2) 单机 Host：命令下一帧生效、可录制、可回放
do
	local world = World.new(level)
	local host = Host.new(world, { slots = 1, delay = 0 })
	local ok = host:submit { k = "plant", col = 1, row = 2, p = "SunFlower" }
	check("单机提交成功", ok)
	check("提交当帧还不会落地", world:plant_at(1, 2) == nil)
	check("advance 返回 true", host:advance() == true)
	check("下一帧已落地", world:plant_at(1, 2) ~= nil, tostring(world:plant_at(1, 2)))

	-- 关卡的预置植物在 World.new 里就落地了，这里单独记一下基数，后面按增量断言
	local base_plants = #world.plants

	local tick0 = host.lockstep.tick
	for _ = 1, 120 do
		host:advance()
	end
	check("单机不卡帧", host.lockstep.stalls == 0, tostring(host.lockstep.stalls))
	check("tick 连续推进", host.lockstep.tick == tick0 + 120, tostring(host.lockstep.tick))
	check("记录了输入日志", #host.log == 1, tostring(#host.log))
	check("记录了哈希", #host.hash_log >= 4, tostring(#host.hash_log))

	local replayed = Host.replay(level, host.log, 1 / 60, host.lockstep.tick)
	check("回放世界生成", replayed ~= nil)
	check("回放最终哈希一致", replayed:hash() == world:hash(),
		("%s vs %s"):format(tostring(replayed:hash()), tostring(world:hash())))
	check("回放植物数一致", #replayed.plants == #world.plants and #world.plants > base_plants - 1,
		("%d vs %d（基数 %d）"):format(#replayed.plants, #world.plants, base_plants))
end

-- 2b) 铲子/手套命令：回放与实机哈希一致
-- 这两个命令只动 World，不经过 UI；场景层只负责把点击翻译成 cmd。
do
	local world = World.new(level)
	local host = Host.new(world, { slots = 1, delay = 0 })
	local from_col, from_row, to_col, to_row
	for col = 1, world.board.cols do
		for row = 1, world.board.rows do
			local plant = world:plant_at(col, row)
			if not from_col and plant and not plant.span_cells then
				from_col, from_row = col, row
			end
		end
	end
	if from_col then
		for col = 1, world.board.cols do
			for row = 1, world.board.rows do
				if not to_col and world:can_move_plant(from_col, from_row, col, row) then
					to_col, to_row = col, row
				end
			end
		end
	end
	check("找到可移动的预置植物", from_col ~= nil and to_col ~= nil)
	if from_col and to_col then
		check("提交 move", host:submit {
			k = "move",
			from = { col = from_col, row = from_row },
			to = { col = to_col, row = to_row },
		})
		host:advance()
		check("move 下一帧落地", world:plant_at(to_col, to_row) ~= nil
			and world:plant_at(from_col, from_row) == nil)
		check("提交 shovel", host:submit { k = "shovel", col = to_col, row = to_row })
		host:advance()
		check("shovel 下一帧落地", world:plant_at(to_col, to_row) == nil)

		local replayed = Host.replay(level, host.log, 1 / 60, host.lockstep.tick)
		check("铲子/手套回放哈希一致", replayed:hash() == world:hash(),
			("%s vs %s"):format(tostring(replayed:hash()), tostring(world:hash())))
	end
end

-- 3) 双实例 lockstep：各自只提交自己那半边，两端哈希必须逐点相同
do
	local la, lb = Build.plan(1018), Build.plan(1018)
	local wa, wb = World.new(la), World.new(lb)
	local host
	local peer
	host = Host.new(wa, {
		slots = 2, slot = 1, delay = 3,
		send = function(tick, slot, cmds)
			peer.lockstep:receive(tick, slot, cmds)
		end,
	})
	peer = Host.new(wb, {
		slots = 2, slot = 2, delay = 3,
		send = function(tick, slot, cmds)
			host.lockstep:receive(tick, slot, cmds)
		end,
	})

	-- 预热帧直接放行（前 delay 帧没有任何命令可能生效）
	local wa0, wb0 = #wa.plants, #wb.plants
	local startup_stalls = 0
	for _ = 1, 3 do
		if not host:advance() then
			startup_stalls = startup_stalls + 1
		end
		if not peer:advance() then
			startup_stalls = startup_stalls + 1
		end
	end
	check("预热帧不卡帧", startup_stalls == 0, tostring(startup_stalls))
	check("预热帧不推世界时间以外的东西", #wa.plants == wa0 and #wb.plants == wb0)

	for tick = 1, 300 do
		if tick == 1 then
			check("slot1 种左半场", host:submit { k = "plant", col = 1, row = 2, p = "SunFlower" })
		elseif tick == 40 then
			-- 1018 是泳池：第 3/4 行是水面，陆生植物要种在陆地行（第 5 行）
			check("slot2 种右半场", peer:submit { k = "plant", col = 3, row = 5, p = "PeaShooter" })
		end
		local a_ok = host:advance()
		local b_ok = peer:advance()
		if not a_ok or not b_ok then
			check("双实例卡帧（异常）", false, ("tick=%d a=%s b=%s"):format(tick, tostring(a_ok), tostring(b_ok)))
			break
		end
	end
	check("两端都没有 desync", host.lockstep.desync_tick == nil and peer.lockstep.desync_tick == nil,
		tostring(host.lockstep.desync_tick or peer.lockstep.desync_tick))
	check("两端世界哈希相同", wa:hash() == wb:hash(),
		("%s vs %s"):format(tostring(wa:hash()), tostring(wb:hash())))
	check("两端都种下了 2 棵", #wa.plants == wa0 + 2 and #wb.plants == wb0 + 2,
		("%d/%d vs %d/%d"):format(#wa.plants, wa0, #wb.plants, wb0))
	print(("  双实例：%s / %s"):format(host:stats(), peer:stats()))
end

-- 4) 卡帧：对端不再发包时，世界不能偷偷往前跑
do
	local world = World.new(Build.plan(1018))
	local host = Host.new(world, { slots = 2, slot = 1, delay = 0 })
	host:advance()
	local t0 = world.time
	local stalled = 0
	for _ = 1, 30 do
		if host:advance() then
			stalled = -1
			break
		end
		stalled = stalled + 1
	end
	check("缺对端输入时卡帧", stalled == 30, tostring(stalled))
	check("卡帧期间世界时间不变", world.time == t0, tostring(world.time))
	check("stalls 计数", host.lockstep.stalls >= 30, tostring(host.lockstep.stalls))
end

-- 5) desync 检测：手工喂不同哈希
do
	local ls = Lockstep.new { slots = 2, slot = 1 }
	ls:check(30, 1, 111)
	local ok = ls:check(30, 2, 222)
	check("哈希不同判 desync", ok == false and ls.desync_tick == 30, tostring(ls.desync_tick))
	local ok2 = ls:check(60, 1, 111)
	check("desync 后不再放行", ok2 == false)
end

-- 6) 合作分工：各占半场，共享阳光
do
	local world = World.new(Build.plan(1018))
	local host = Host.new(world, { slots = 2, slot = 1, delay = 0, coop = true })
	local cols = world.board.cols
	local ok, reason = host:submit { k = "plant", col = cols, row = 1, p = "SunFlower" }
	check("slot1 不能种右半场", not ok, tostring(reason))
	ok = host:submit { k = "plant", col = 1, row = 1, p = "SunFlower" }
	check("slot1 可以种左半场", ok)

	local world2 = World.new(Build.plan(1018))
	local host2 = Host.new(world2, { slots = 2, slot = 2, delay = 0, coop = true })
	ok = host2:submit { k = "plant", col = 1, row = 1, p = "SunFlower" }
	check("slot2 不能种左半场", not ok)
	ok = host2:submit { k = "plant", col = cols, row = 1, p = "SunFlower" }
	check("slot2 可以种右半场", ok)
end

-- 7) 阳光按 id 收集（联机/回放只能用 id 对齐）
do
	local world = World.new(Build.plan(1018))
	local sun = world:spawn_sun(500, 500, 500, 25)
	local before = world.sun
	local host = Host.new(world, { slots = 1, delay = 0 })
	host:submit { k = "collect", id = sun.id }
	host:advance()
	check("按 id 收集阳光", world.sun == before + 25, ("%d -> %d"):format(before, world.sun))
	check("重复 id 收集无效", world:collect_id(sun.id) == false)
end

if failures == 0 then
	print("\nHOST OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
