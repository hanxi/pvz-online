-- 调试客户端：基于通用 WS 客户端上报状态快照、接收调试命令。
-- 协议见 docs/network.md：
--   hello / state / cmd / ack
local Client = require "src.net.client"

local M = {}
local Debug = {}
Debug.__index = Debug

function M.new(url, opts)
	opts = opts or {}
	local self = setmetatable({
		opts = opts,
		timer = 0,
		interval = opts.interval or 0.25,
	}, Debug)
	self.client = Client.new(url, {
		ca_file = opts.ca_file,
		insecure = opts.insecure,
		on_open = function()
			self.client:send { t = "hello", game = "pvz", v = 1, scene = opts.scene or "battle" }
			self.timer = 0
		end,
		on_message = function(msg)
			self:on_message(msg)
		end,
		on_state = opts.on_state,
		on_error = opts.on_error,
	})
	return self
end

function Debug:on_message(msg)
	if type(msg) ~= "table" or msg.t ~= "cmd" then
		return
	end
	local ok = true
	if self.opts.command then
		ok = self.opts.command(msg)
	end
	self.client:send { t = "ack", id = msg.id, ok = ok ~= false }
end

function Debug:update(dt)
	self.client:update(dt)
	if self.client:state_name() ~= "open" then
		return
	end
	self.timer = self.timer - dt
	if self.timer <= 0 then
		self.timer = self.interval
		-- 浅拷贝：不污染调用方可能复用的快照表，也容忍 snapshot 返回 nil
		local snap = {}
		local base = self.opts.snapshot and self.opts.snapshot()
		if type(base) == "table" then
			for k, v in pairs(base) do
				snap[k] = v
			end
		end
		snap.t = "state"
		local ok, err = self.client:send(snap)
		if ok then
			self.last_error = nil
		elseif err ~= self.last_error then
			-- 快照里出现 NaN/Inf 等非法值时才可能走到这里，同一个错误只报一次
			self.last_error = err
			print("[NET] state 未发送: " .. tostring(err))
		end
	end
end

function Debug:state()
	return self.client:state_name()
end

function Debug:close()
	self.client:close()
end

return M