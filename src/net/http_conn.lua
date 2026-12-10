-- 一条 HTTP 连接的生存期：connect → 发送 → 读取 → keep-alive 复用。
--
-- 由 http_client 调度，每帧 update(now) 推进；所有 socket 操作都是非阻塞的。
-- 事件通过返回值上报：
--   nil                 继续
--   { req = ..., resp = ... }   响应完整
--   { req = ..., err = { ... } } 失败（kind / message / stage / written / retryable）
local socket = require "src.net.socket"
local http_msg = require "src.net.http_msg"

local M = {}

local CONNECT_TIMEOUT = 5

local Conn = {}
Conn.__index = Conn

function M.new(origin)
	return setmetatable({
		origin = origin, -- url.parse 的结果
		state = "closed", -- closed / connecting / sending / reading / idle
		req = nil,
		sock = nil,
	}, Conn)
end

function Conn:is_idle()
	return self.state == "idle"
end

function Conn:close()
	if self.sock then
		self.sock:close()
		self.sock = nil
	end
	self.state = "closed"
	self.req = nil
	self.tx = nil
	self.parser = nil
end

function Conn:_fail(kind, message, stage, retryable, written)
	local req = self.req
	self:close()
	return {
		req = req,
		err = {
			kind = kind,
			message = message,
			stage = stage,
			retryable = retryable == true,
			written = written == true,
		},
	}
end

function Conn:_on_response(resp, now)
	local req = self.req
	resp.url = req.url
	local reuse = resp.keep_alive and req.keep_alive
	if reuse then
		self.state = "idle"
		self.idle_since = now
		self.req = nil
		self.tx = nil
		self.parser = nil
	else
		self:close()
	end
	return { req = req, resp = resp }
end

-- 复用 idle 连接或新建连接并开始一个请求。
function Conn:start(req, now)
	local data, err = http_msg.build_request(req)
	if not data then
		return nil, err, "invalid"
	end

	self.tx = data
	self.sent = 0
	self.parser = http_msg.new_parser { method = req.method, max_body = req.max_body }
	self.req = req
	self.started_at = now
	self.stage_at = now
	self.got_byte = false

	if self.state == "idle" and self.sock then
		self.state = "sending"
		return true
	end

	self.sock, err = socket.connect(self.origin.host, self.origin.port, {
		tls = self.origin.scheme == "https",
		server_name = (req.tls and req.tls.server_name) or self.origin.host,
		ca_file = req.tls and req.tls.ca_file,
		insecure = req.tls and req.tls.insecure,
	})
	if not self.sock then
		return nil, err, self.origin.scheme == "https" and "tls" or "connect"
	end
	self.state = "connecting"
	return true
end

function Conn:update(now)
	local req = self.req
	if not req then
		return nil
	end

	local total = req.timeout or 30
	if now - self.started_at > total then
		return self:_fail("timeout", "request timeout", "total", false, false)
	end

	if self.state == "connecting" then
		local st = self.sock:status()
		if st == "open" then
			self.state = "sending"
			self.stage_at = now
		elseif st == "closed" or st == "error" then
			local msg = "connect " .. st
			local kind = "connect"
			if self.sock.error and type(self.sock.error) == "function" then
				local e = self.sock:error()
				if e then
					msg = e
				end
			end
			if self.sock.error_kind and type(self.sock.error_kind) == "function" then
				kind = self.sock:error_kind() or kind
			end
			local retryable = kind ~= "tls_verify" and kind ~= "tls_protocol"
			return self:_fail(kind, msg, "connect", retryable, false)
		elseif now - self.stage_at > CONNECT_TIMEOUT then
			return self:_fail("timeout", "connect timeout", "connect", true, false)
		else
			return nil
		end
	end

	if self.state == "sending" then
		local n, err = self.sock:try_send(self.tx)
		if n then
			if n > 0 then
				self.tx = self.tx:sub(n + 1)
				self.sent = self.sent + n
				self.stage_at = now
			end
			if #self.tx == 0 then
				self.state = "reading"
				self.stage_at = now
			end
		elseif err == "again" then
			return nil
		else
			return self:_fail("closed", "send: " .. tostring(err), "send", self.sent == 0, true)
		end
	end

	if self.state ~= "reading" then
		return nil
	end

	for _ = 1, 8 do
		local data, err = self.sock:recv()
		if data then
			self.got_byte = true
			local resp, perr = self.parser:feed(data)
			if perr then
				return self:_fail("protocol", perr, "read", false, true)
			end
			if resp then
				return self:_on_response(resp, now)
			end
		elseif err == "again" then
			break
		else
			local resp, perr = self.parser:finish()
			if resp then
				return self:_on_response(resp, now)
			end
			return self:_fail("closed", perr or "closed before response", "read", not self.got_byte, true)
		end
	end

	return nil
end

return M
