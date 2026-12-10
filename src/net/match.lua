-- 联机对局适配层：把房间服（tools/match_server.py）的消息接到 Host/Lockstep。
--
-- 只做三件事：
--   1. 进房 / 收 welcome（服务端分配 slot）/ 收 start（seed + 关卡 + 延迟）；
--   2. 把 Lockstep 的输入包发出去，把对端输入包喂进 Lockstep；
--   3. 每 30 帧广播世界哈希，由服务端与对端比对。
-- 不在这里算游戏状态：状态永远由两端各自的 World 推演。
local Client = require "src.net.client"

local M = {}
local Match = {}
Match.__index = Match

-- opts: { url, room, stage, delay, on_start(msg), on_welcome(msg), on_error(s), on_state(s), on_peer_left(slot) }
function M.new(opts)
	opts = opts or {}
	local self = setmetatable({
		opts = opts,
		room = opts.room or "LOBBY",
		stage = opts.stage,
		delay = opts.delay or 3,
		slot = nil,
		slots = 1,
		started = false,
		peer_gone = false,
		desync = nil,
		log = {},
	}, Match)
	self.client, self.connect_error = Client.new(opts.url, {
		ping_interval = opts.ping_interval or 10,
		on_state = function(st)
			self.state = st
			if opts.on_state then
				opts.on_state(st)
			end
		end,
		on_error = function(err)
			if opts.on_error then
				opts.on_error(err)
			end
		end,
		on_open = function()
			-- 第一条消息永远是 join：服务端据 room 分配 slot
			self:send { op = "join", room = self.room, stage = self.stage, delay = self.delay }
		end,
		on_message = function(msg)
			self:on_message(msg)
		end,
	})
	if not self.client then
		return nil, self.connect_error
	end
	return self
end

function Match:send(msg)
	if not self.client then
		return nil, "not connected"
	end
	return self.client:send(msg)
end

function Match:on_message(msg)
	if type(msg) ~= "table" then
		return
	end
	local op = msg.op
	if op == "welcome" then
		self.slot = msg.slot
		self.slots = msg.slots or 2
		if self.opts.on_welcome then
			self.opts.on_welcome(msg)
		end
	elseif op == "start" then
		self.started = true
		self.stage = msg.stage or self.stage
		self.delay = msg.delay or self.delay
		if self.opts.on_start then
			self.opts.on_start(msg)
		end
	elseif op == "input" then
		if self.lockstep then
			self.lockstep:receive(msg.tick, msg.slot, msg.cmds)
		end
	elseif op == "hash" then
		if self.lockstep then
			self.lockstep:check(msg.tick, msg.slot, msg.hash)
		end
	elseif op == "desync" then
		self.desync = msg
		if self.opts.on_error then
			self.opts.on_error(("desync @%s"):format(tostring(msg.tick)))
		end
	elseif op == "peer_left" then
		self.peer_gone = true
		if self.opts.on_peer_left then
			self.opts.on_peer_left(msg.slot)
		end
	elseif op == "error" then
		if self.opts.on_error then
			self.opts.on_error(msg.message or "server error")
		end
	end
end

-- 把 Host 接到房间：之后 Host 的每一帧输入包都会发出去，哈希也广播
function Match:bind(host)
	self.host = host
	self.lockstep = host.lockstep
	host.lockstep.send = function(tick, slot, cmds)
		self:send { op = "input", tick = tick, slot = slot, cmds = cmds }
	end
	host.on_hash = function(tick, hash)
		self:send { op = "hash", tick = tick, slot = host.slot, hash = hash }
	end
	return self
end

function Match:update(dt)
	if self.client then
		self.client:update(dt)
	end
end

function Match:ready()
	self:send { op = "ready" }
end

function Match:close()
	if self.client then
		self:send { op = "bye" }
		self.client:close()
		self.client = nil
	end
end

function Match:status()
	return ("room=%s slot=%s/%s state=%s started=%s peer_gone=%s desync=%s")
		:format(tostring(self.room), tostring(self.slot), tostring(self.slots),
			tostring(self.state), tostring(self.started), tostring(self.peer_gone),
			tostring(self.desync and self.desync.tick or nil))
end

return M
