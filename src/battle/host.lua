-- 战斗主控：把「玩家输入」变成「按帧生效的命令」，单机与合作共用一条路径。
--
-- 为什么要有 Host：
--   * 单机时它就是 loopback（slots=1），行为与直接调 World 等价，但所有输入都
--     记了 tick，出问题能回放；
--   * 联机时同一份输入包会被两端各自应用，靠 World:hash() 比对是否跑偏；
--   * 合作规则（共享阳光 + 各自半场）只在这个入口拦一次，World 不必知道谁是玩家。
local Lockstep = require "src.net.lockstep"

local Host = {}
Host.__index = Host

local World = nil

-- 命令 → World 调用（回放与联机走同一份实现）
function Host.apply_cmd(world, cmd)
	if cmd.k == "plant" then
		return world:plant(cmd.col, cmd.row, cmd.p, cmd.card)
	elseif cmd.k == "place_zombie" then
		return world:place_zombie(cmd.p, cmd.row, cmd.col)
	elseif cmd.k == "collect" then
		return world:collect_id(cmd.id)
	elseif cmd.k == "fertilize" then
		return world:fertilize(cmd.col, cmd.row)
	elseif cmd.k == "hammer" then
		return world:hammer(cmd.x, cmd.y)
	elseif cmd.k == "fire_cannon" then
		return world:fire_cannon(cmd.from_col, cmd.from_row, cmd.col, cmd.row, cmd.x, cmd.y)
	elseif cmd.k == "fire_doom_fume" then
		return world:fire_doom_fume(cmd.col, cmd.row)
	elseif cmd.k == "gold_coffee" then
		return world:gold_coffee(cmd.col, cmd.row)
	elseif cmd.k == "pick_machine_fragment" then
		-- 铁器和机械碎片共用原有道具命令，保留回放中的命令名。
		return world:pick_equipment(cmd.id, cmd.slot)
	elseif cmd.k == "drop_machine_fragment" then
		return world:drop_equipment(cmd.slot)
	elseif cmd.k == "use_machine_fragment" then
		return world:use_equipment(cmd.col, cmd.row, cmd.slot)
	elseif cmd.k == "shovel" then
		local plant = world:shovel_target(cmd.col, cmd.row)
		if plant then
			world:remove_plant(plant, "shovel")
			return true
		end
		return false
	elseif cmd.k == "move" and cmd.from and cmd.to then
		return world:move_plant(cmd.from.col, cmd.from.row, cmd.to.col, cmd.to.row)
	elseif cmd.k == "god_choose" then
		return world.god and world.god:choose(cmd.index) or false
	elseif cmd.k == "god_refresh" then
		return world.god and world.god:refresh_menu() or false
	elseif cmd.k == "god_recruit" then
		return world.god and world.god:choose_recruit(cmd.plant or cmd.index) or false
	elseif cmd.k == "god_expert" then
		return world.god and world.god:choose_expert(cmd.index) or false
	elseif cmd.k == "god_cast" then
		return world.god and world.god:cast_fire(cmd.x, cmd.y) or false
	end
	return false
end

function Host.new(world, opts)
	opts = opts or {}
	World = World or require "src.battle.world"
	local self = setmetatable({
		world = world,
		dt = opts.dt or 1 / 60,
		slot = opts.slot or 1,
		coop = opts.coop,             -- { cols = 10 } 时按左右半场分工
		log = {},                     -- 录制：{ {tick=, cmd=}, ... }
		hash_log = {},                -- { {tick=, hash=}, ... }
		rejects = 0,
		last_hash = nil,
		on_hash = opts.on_hash,        -- function(tick, hash) 联机时广播对端
	}, Host)
	self.lockstep = Lockstep.new {
		slots = opts.slots or 1,
		slot = self.slot,
		delay = opts.delay or 0,
		send = opts.send,
		on_desync = opts.on_desync or function(tick, a, b)
			print(("[HOST] DESYNC tick=%d hashA=%s hashB=%s"):format(tick, tostring(a), tostring(b)))
		end,
	}
	return self
end

-- 合作分工：每人只能种自己那半边（阳光共享）。IZ 关按行分工。
function Host:can(slot, cmd)
	if (cmd.k == "plant" or cmd.k == "use_machine_fragment") and self.coop then
		local cols = self.world.board.cols
		local half = math.ceil(cols / 2)
		if slot == 1 and cmd.col > half then
			return false, "你的半场在左半边"
		elseif slot == 2 and cmd.col <= half then
			return false, "你的半场在右半边"
		end
	elseif cmd.k == "place_zombie" and self.coop then
		local rows = self.world.board.rows
		local half = math.ceil(rows / 2)
		if slot == 1 and cmd.row > half then
			return false, "你的半场在上半边"
		elseif slot == 2 and cmd.row <= half then
			return false, "你的半场在下半边"
		end
	elseif cmd.k == "move" and self.coop and cmd.from and cmd.to then
		local cols = self.world.board.cols
		local half = math.ceil(cols / 2)
		local function yours(col)
			return slot == 1 and col <= half or slot == 2 and col > half
		end
		if not yours(cmd.from.col) or not yours(cmd.to.col) then
			return false, slot == 1 and "你的半场在左半边" or "你的半场在右半边"
		end
	end
	return true
end

-- 玩家输入入口（UI / autoplay / 调试命令都走这里）
function Host:submit(cmd)
	local ok, reason = self:can(self.slot, cmd)
	if not ok then
		self.rejects = self.rejects + 1
		return false, reason
	end
	self.lockstep:submit(self.slot, cmd)
	return true
end

-- 推进一帧；返回 false 表示缺对端输入（卡帧，世界不动）
function Host:advance()
	local ls = self.lockstep
	ls:flush()
	if not ls:ready(ls.tick) then
		ls.stalls = ls.stalls + 1
		return false
	end
	local cmds = ls:take(ls.tick)
	local before = #self.world.events
	for _, cmd in ipairs(cmds) do
		self.log[#self.log + 1] = { tick = ls.tick, cmd = cmd }
		Host.apply_cmd(self.world, cmd)
	end
	-- 命令在 tick 之前落地，它 emit 的事件（种植/铲除）会被 World:tick 开头的
	-- events={} 抹掉，场景层就永远收不到 planting 音效与崩土。只把本轮命令新增的
	-- 那几条摘下来，tick 完再并回最前面（命令语义上就发生在这一 tick 的开头）；
	-- 不能整表搬，否则上一帧残留的事件会被每帧重放。
	local early
	if #self.world.events > before then
		early = {}
		for i = before + 1, #self.world.events do
			early[#early + 1] = self.world.events[i]
		end
	end
	self.world:tick(self.dt)
	if early then
		local all = early
		for _, ev in ipairs(self.world.events) do
			all[#all + 1] = ev
		end
		self.world.events = all
	end
	ls.tick = ls.tick + 1
	if ls.tick % Lockstep.HASH_EVERY == 0 then
		self.last_hash = self.world:hash()
		self.hash_log[#self.hash_log + 1] = { tick = ls.tick, hash = self.last_hash }
		ls:check(ls.tick, self.slot, self.last_hash)
		if self.on_hash then
			self.on_hash(ls.tick, self.last_hash)
		end
	end
	return true
end

function Host:stats()
	return ("%s sent=%d rejected=%d"):format(
		self.lockstep:stats(), #self.log, self.rejects)
end

-- 回放：同样的关卡 + 同一份命令日志 → 同样的最终世界
-- delay=0 且命令按记录 tick 应用，所以回放与实机逐帧等价；until_tick 指定跑到第几帧。
function Host.replay(level, log, dt, until_tick)
	World = World or require "src.battle.world"
	local world = World.new(level)
	local i, n = 1, #log
	local last = math.max(until_tick or 0, n > 0 and log[n].tick or 0)
	-- 命令 tick=t 在该第 t 帧 tick 之前应用，总共跑 last 帧（与 Host:advance 对齐）
	for tick = 0, last - 1 do
		while i <= n and log[i].tick == tick do
			Host.apply_cmd(world, log[i].cmd)
			i = i + 1
		end
		world:tick(dt or 1 / 60)
	end
	return world
end

return Host
