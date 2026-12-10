-- 帧同步（lockstep）输入环：纯逻辑，不碰 socket（网络适配在 src/net/match.lua）。
--
-- 规则（合作 2 人 / 未来 2v2）：
--   * 输入延迟 delay 帧：本地按下后在 delay 帧之后才生效，留出传输与抖动余量；
--   * 每帧必须给每个槽位产生一条“输入包”（可以是空包）——否则对端永远等不齐；
--   * 收齐 slots 个输入包才能推进该帧；缺包就是卡帧（stalls），不能“先跑后补”；
--   * 每 HASH_EVERY 帧比一次世界哈希，不一致立刻判 desync（不回滚，直接报错）。
local Lockstep = {}
Lockstep.__index = Lockstep

Lockstep.HASH_EVERY = 30

function Lockstep.new(opts)
	opts = opts or {}
	return setmetatable({
		slots = opts.slots or 1,
		local_slot = opts.slot or 1,
		delay = math.max(0, opts.delay or 2),
		send = opts.send,             -- function(tick, slot, cmds)
		on_desync = opts.on_desync,   -- function(tick, mine, theirs)
		tick = 0,
		seq = 0,
		pending = {},                 -- [slot] = { cmd, ... } 本帧待发
		inputs = {},                  -- [tick] = { [slot] = { cmd, ... } }
		hashes = {},                  -- [tick] = { [slot] = hash }
		stalls = 0,
		desync_tick = nil,
	}, Lockstep)
end

local function ensure(row, slot)
	local list = row[slot]
	if not list then
		list = {}
		row[slot] = list
	end
	return list
end

-- 本地提交一条命令；同帧多条按提交顺序保留
function Lockstep:submit(slot, cmd)
	self.seq = self.seq + 1
	cmd.seq = self.seq
	cmd.slot = slot
	local list = ensure(self.pending, slot)
	list[#list + 1] = cmd
	return cmd
end

-- 结束本帧采集：把本地待发命令封成目标帧的输入包并发送。
-- 注意只封自己那个槽位：别把对端的真实输入覆盖成空包。
function Lockstep:flush()
	local target = self.tick + self.delay
	local row = self.inputs[target] or {}
	self.inputs[target] = row
	local slot = self.local_slot
	local list = self.pending[slot] or {}
	self.pending[slot] = {}
	if row[slot] == nil then
		row[slot] = list
	end
	if self.send then
		self.send(target, slot, list)
	end
end

-- 收到对端输入包（联机）；重复包以先到者为准
function Lockstep:receive(tick, slot, cmds)
	if type(tick) ~= "number" or type(slot) ~= "number" then
		return false
	end
	if slot < 1 or slot > self.slots or tick < self.tick then
		return false
	end
	local row = self.inputs[tick] or {}
	self.inputs[tick] = row
	if row[slot] == nil then
		row[slot] = type(cmds) == "table" and cmds or {}
	end
	return true
end

function Lockstep:ready(tick)
	-- 启动预热：前 delay 帧任何命令都还没生效（提交的都排在 tick+delay），
	-- 两端跑这几帧的结果必然一致，所以直接放行，避免刚开局就卡死。
	if tick < self.delay then
		return true
	end
	local row = self.inputs[tick]
	if not row then
		return false
	end
	for slot = 1, self.slots do
		if row[slot] == nil then
			return false
		end
	end
	return true
end

-- 取走该帧全部命令（按 slot 再按 seq 稳定排序），释放内存
function Lockstep:take(tick)
	local row = self.inputs[tick]
	self.inputs[tick] = nil
	if not row then
		return {}
	end
	local out = {}
	for slot = 1, self.slots do
		for _, cmd in ipairs(row[slot] or {}) do
			out[#out + 1] = cmd
		end
	end
	table.sort(out, function(a, b)
		if (a.slot or 0) ~= (b.slot or 0) then
			return (a.slot or 0) < (b.slot or 0)
		end
		return (a.seq or 0) < (b.seq or 0)
	end)
	return out
end

-- 记录并比对哈希；返回 true=一致或还不需要比，false=desync
function Lockstep:check(tick, slot, hash)
	local row = self.hashes[tick] or {}
	self.hashes[tick] = row
	row[slot] = hash
	if self.desync_tick then
		return false
	end
	local base
	for s = 1, self.slots do
		local h = row[s]
		if h == nil then
			return true
		end
		if base == nil then
			base = h
		elseif h ~= base then
			self.desync_tick = tick
			if self.on_desync then
				self.on_desync(tick, base, h)
			end
			return false
		end
	end
	if base ~= nil then
		self.hashes[tick] = nil     -- 比对完就释放
	end
	return true
end

function Lockstep:stats()
	return ("tick=%d stall=%d desync=%s"):format(
		self.tick, self.stalls, self.desync_tick and tostring(self.desync_tick) or "no")
end

return Lockstep
