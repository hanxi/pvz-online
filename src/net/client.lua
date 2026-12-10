-- 通用 WebSocket 客户端：自动重连 + JSON 消息分发。
-- 每帧调用 update(dt)，不阻塞主循环。
-- native 走 RFC6455 实现；Web 端浏览器已实现协议，走消息式 JS 桥。
local socket = require "src.net.socket"
local ws = socket.available() and require("src.net.websocket") or require("src.net.webws")
local json = require "3rd.jsonlua.json"

local M = {}
local Client = {}
Client.__index = Client

function M.new(url, opts)
	if opts ~= nil and type(opts) ~= "table" then
		return nil, "opts must be a table"
	end
	local self = setmetatable({
		url = url,
		opts = opts or {},
		conn = nil,
		state = "idle",
		retry_at = 0,
		closed = false,
		now = 0,
	}, Client)
	self:_connect()
	return self
end

function Client:_connect()
	self.conn, self.connect_error = ws.new(self.url, {
		ping_interval = self.opts.ping_interval or 10,
		ca_file = self.opts.ca_file,
		insecure = self.opts.insecure,
		max_message = self.opts.max_message,
	})
	self.state = self.conn and self.conn:state_name() or "error"
	return self.conn
end

function Client:_set_state(st)
	if st == self.state then
		return
	end
	self.state = st
	if self.opts.on_state then
		self.opts.on_state(st)
	end
end

function Client:update(dt)
	if self.closed then
		return
	end
	self.now = self.now + dt
	if not self.conn then
		if self.now >= self.retry_at then
			self:_connect()
			if not self.conn then
				self.retry_at = self.now + (self.opts.retry_interval or 2)
				if self.opts.on_error then
					self.opts.on_error(self.connect_error)
				end
			end
		end
		if not self.conn then
			return
		end
	end

	self.conn:update(dt)
	local st = self.conn:state_name()
	if st ~= self.state then
		if st == "open" and self.opts.on_open then
			self.opts.on_open()
		end
		self:_set_state(st)
	end

	for _, raw in ipairs(self.conn:poll()) do
		if self.opts.on_message then
			local ok, msg = pcall(json.decode, raw)
			if ok then
				self.opts.on_message(msg)
			else
				-- 非 JSON：按文本透传（如 [STATE] 调试行）
				self.opts.on_message(raw)
			end
		end
	end

	if st == "error" or st == "closed" then
		local err = self.conn:error_message()
		if self.opts.on_error then
			self.opts.on_error(err)
		end
		self.conn = nil
		self.retry_at = self.now + (self.opts.retry_interval or 2)
	end
end

function Client:send(msg)
	if not self.conn then
		return nil, "not connected"
	end
	local text = msg
	if type(msg) ~= "string" then
		local ok, res = pcall(json.encode, msg)
		if not ok then
			return nil, tostring(res)
		end
		text = res
	end
	return self.conn:send(text)
end

function Client:state_name()
	return self.state
end

function Client:close()
	self.closed = true
	if self.conn then
		self.conn:close()
		self.conn = nil
	end
end

return M