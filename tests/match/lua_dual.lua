-- 联机端到端：单进程里开两个 Match 走真 WebSocket 连同一个房间服，
-- 各自按 start 里的 seed/关卡建 World+Host，跑 300 帧后比对世界哈希。
--
-- 这是 P7 的验收证据：房间服 ⇄ Lua 客户端 ⇄ lockstep ⇄ World 全链路都真跑过，
-- 而不只是「协议字段对得上」。
--
-- 用法：先起 python3 tools/match_server.py 9612，再 lua tests/match/lua_dual.lua
package.path = "./?.lua;" .. package.path

local Match = require "src.net.match"
local Host = require "src.battle.host"
local World = require "src.battle.world"
local Build = require "src.modes.build"

local PORT = tonumber(os.getenv("MATCH_TEST_PORT") or "9612")
local URL = ("ws://127.0.0.1:%d"):format(PORT)
local FRAMES = 300
local STEP = 1 / 60

local failures = 0
local function check(name, ok, detail)
	if ok then
		print(("  ok    %s"):format(name))
	else
		failures = failures + 1
		print(("  FAIL  %s  %s"):format(name, detail or ""))
	end
end

local function sleep(sec)
	os.execute(("sleep %.2f"):format(sec or 0.01))
end

-- 两端共用：收到 start 就按服务端种子建关（这是联机唯一合法的建关方式）
local function make_side(name)
	local side = { name = name, starts = 0, states = {} }
	local m
	m = Match.new {
		url = URL,
		room = "DUAL",
		stage = 1018,
		delay = 2,
		on_state = function(st)
			side.states[#side.states + 1] = st
		end,
		on_error = function(err)
			side.error = tostring(err)
		end,
		on_peer_left = function(slot)
			side.peer_left = slot
		end,
		on_start = function(msg)
			side.starts = side.starts + 1
			side.msg = msg
			local level = Build.plan(msg.stage or 1018, msg.seed)
			local world = World.new(level)
			local host = Host.new(world, {
				slots = msg.slots or 2,
				slot = m.slot,
				delay = msg.delay or 2,
				coop = true,
				dt = STEP,
			})
			m:bind(host)
			side.world, side.host, side.level = world, host, level
			side.hashes = 0
			-- 记录实际发出去的哈希包数（Host → on_hash → 服务端）
			local send_hash = host.on_hash
			host.on_hash = function(tick, hash)
				side.hashes = side.hashes + 1
				send_hash(tick, hash)
			end
		end,
	}
	side.match = m
	return side
end

local a, b

-- 推进两端网络；cond 为真即返回
local function pump(cond, timeout, step_extra)
	local deadline = os.time() + (timeout or 8)
	while os.time() < deadline do
		a.match:update(STEP)
		b.match:update(STEP)
		if step_extra then
			step_extra()
		end
		if cond() then
			return true
		end
		sleep(0.01)
	end
	return cond()
end

a = make_side "A"
b = make_side "B"

check("A 连上房间服", pump(function()
	return a.match.slot ~= nil
end, 6), tostring(a.error))
check("B 连上房间服", pump(function()
	return b.match.slot ~= nil
end, 6), tostring(b.error))
check("A 分到 slot1", a.match.slot == 1, tostring(a.match.slot))
check("B 分到 slot2", b.match.slot == 2, tostring(b.match.slot))
check("两端都收到 start", pump(function()
	return a.starts > 0 and b.starts > 0
end, 8), ("%d/%d %s/%s"):format(a.starts, b.starts, tostring(a.error), tostring(b.error)))
check("start 里 seed 一致", a.msg and b.msg and a.msg.seed == b.msg.seed,
	("%s vs %s"):format(a.msg and a.msg.seed, b.msg and b.msg.seed))
check("两端关卡一致", a.level and b.level and a.level.id == b.level.id and #a.level.waves == #b.level.waves,
	("%s/%s"):format(a.level and a.level.id, b.level and b.level.id))
check("建关用了服务端 seed", a.level and a.level.seed == a.msg.seed % 2147483647,
	("%s vs %s"):format(a.level and a.level.seed, a.msg and a.msg.seed))

if not (a.host and b.host) then
	print("\nFAILED: 没有建起 Host，无法继续")
	os.exit(1)
end

local cols = a.world.board.cols
local base_a, base_b = #a.world.plants, #b.world.plants
local submitted = 0

-- 主循环：网络与 lockstep 交替推进，两端都恰好停在 FRAMES 帧
-- （谁先到就只推另一个，否则一端多跑一帧，最终哈希就没法比了）
local guard = 0
while (a.host.lockstep.tick < FRAMES or b.host.lockstep.tick < FRAMES) and guard < 40000 do
	guard = guard + 1
	a.match:update(STEP)
	b.match:update(STEP)

	local ta, tb = a.host.lockstep.tick, b.host.lockstep.tick
	-- slot1 在左半场种一棵，slot2 在右半场种一棵（合作分工）
	if ta == 5 and not a.planted then
		a.planted = a.host:submit { k = "plant", col = 1, row = 2, p = "SunFlower" }
		submitted = submitted + 1
	end
	if tb == 40 and not b.planted then
		-- 换一种植物：卡牌冷却按 kind 共享，同帧种两张 SunFlower 会被「冷却中」挡掉。
		-- 1018 是泳池：第 3/4 行是水面，陆生植物要种在陆地行（第 5 行）。
		b.planted = b.host:submit { k = "plant", col = cols, row = 5, p = "PeaShooter" }
		submitted = submitted + 1
	end
	-- 手势/铲子也要进帧同步：slot1 把左侧向日葵往右挪一格，
	-- slot2 把自己那棵铲掉；两端各自应用同一份命令包。
	if ta == 80 and not a.moved then
		a.moved = a.host:submit { k = "move", from = { col = 1, row = 2 }, to = { col = 2, row = 2 } }
		submitted = submitted + 1
	end
	if tb == 130 and not b.shoveled then
		b.shoveled = b.host:submit { k = "shovel", col = cols, row = 5 }
		submitted = submitted + 1
	end

	local ok_a = ta < FRAMES and a.host:advance()
	local ok_b = tb < FRAMES and b.host:advance()
	if not ok_a and not ok_b then
		sleep(0.005)
	end
	if a.host.lockstep.desync_tick or b.host.lockstep.desync_tick then
		break
	end
end

check("提交了 4 条命令", submitted == 4, tostring(submitted))
check("两端都种下了自己的植物", a.planted and b.planted,
	("%s/%s"):format(tostring(a.planted), tostring(b.planted)))
check("铲子/手套命令被接受", a.moved and b.shoveled,
	("%s/%s"):format(tostring(a.moved), tostring(b.shoveled)))
check("两端都恰好 300 帧", a.host.lockstep.tick == FRAMES and b.host.lockstep.tick == FRAMES,
	("%d/%d"):format(a.host.lockstep.tick, b.host.lockstep.tick))
check("没有 desync", a.host.lockstep.desync_tick == nil and b.host.lockstep.desync_tick == nil,
	("%s/%s"):format(tostring(a.host.lockstep.desync_tick), tostring(b.host.lockstep.desync_tick)))

-- 对端命令在两端都生效（帧同步的意义就在这里）
local pa, pb = a.world:plant_at(2, 2), b.world:plant_at(2, 2)
check("手套移动在两端都生效", pa ~= nil and pb ~= nil, ("%s/%s"):format(tostring(pa), tostring(pb)))
check("移动后原格清空", a.world:plant_at(1, 2) == nil and b.world:plant_at(1, 2) == nil)
local qa, qb = a.world:plant_at(cols, 5), b.world:plant_at(cols, 5)
check("铲子在两端都生效", qa == nil and qb == nil, ("%s/%s"):format(tostring(qa), tostring(qb)))
check("两端植物总数一致", #a.world.plants == #b.world.plants,
	("%d vs %d（基数 %d/%d）"):format(#a.world.plants, #b.world.plants, base_a, base_b))
check("两端世界哈希相同", a.world:hash() == b.world:hash(),
	("%s vs %s"):format(tostring(a.world:hash()), tostring(b.world:hash())))

-- 哈希广播：Host 每 30 帧一次，两端都该发出去（服务端没报 desync 就是一致）
pump(function()
	return a.hashes >= 5 and b.hashes >= 5
end, 4)
check("两端都上报过 hash", a.hashes >= 5 and b.hashes >= 5,
	("%d/%d"):format(a.hashes, b.hashes))
check("服务端没有判 desync", a.match.desync == nil and b.match.desync == nil,
	tostring((a.match.desync or b.match.desync or {}).tick))
print(("  A: %s / %s"):format(a.host:stats(), a.match:status()))
print(("  B: %s / %s"):format(b.host:stats(), b.match:status()))

-- 退出：一端 bye 之后对端应收到 peer_left
a.match:close()
check("对端退出会通知", pump(function()
	return b.match.peer_gone == true
end, 5), tostring(b.peer_gone))
b.match:close()

if failures == 0 then
	print("\nDUAL OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
