-- RFC6455 WebSocket 客户端（纯 Lua，非阻塞状态机）。
--
-- 设计成每帧 update() 推进，绝不在主线程等待 IO（soluna 是单线程渲染循环）：
--   local c = ws.new("ws://127.0.0.1:9527/echo")
--   c:update(dt)                 -- 每帧调用：connect → handshake → 读帧
--   c:send("hello")              -- 仅在 open 后发送；未连上返回 nil, state
--   for _, msg in ipairs(c:poll()) do ... end
--   c:close()
--
-- 所有写操作都进 tx 缓冲，靠 socket.try_send 在本帧尽量刷出，写不完留到下一帧；
-- 缓冲上限 256 KB，超限按背压断线，主循环永不阻塞。
--
-- Web 端复用同一套 Lua API：把 socket.lua 的后端换成 netjs 桥（wasm side module）即可。
local socket = require "src.net.socket"
local url = require "src.net.url"

local M = {}

local OUTBOX_LIMIT = 256 * 1024
local HEAD_LIMIT = 64 * 1024
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local function b64(data)
	local out = {}
	for i = 1, #data, 3 do
		local a, b, c = data:byte(i, i + 2)
		local n = (a << 16) | ((b or 0) << 8) | (c or 0)
		out[#out + 1] = B64:sub(((n >> 18) & 63) + 1, ((n >> 18) & 63) + 1)
		out[#out + 1] = B64:sub(((n >> 12) & 63) + 1, ((n >> 12) & 63) + 1)
		out[#out + 1] = b and B64:sub(((n >> 6) & 63) + 1, ((n >> 6) & 63) + 1) or "="
		out[#out + 1] = c and B64:sub((n & 63) + 1, (n & 63) + 1) or "="
	end
	return table.concat(out)
end

local function random_bytes(n)
	local t = {}
	for i = 1, n do
		t[i] = string.char(math.random(0, 255))
	end
	return table.concat(t)
end

-- 客户端 → 服务端帧必须掩码；FIN=1，不做分片发送（消息都很小）。
local function build_frame(opcode, payload, mask)
	local len = #payload
	local head
	local mask_bit = mask and 0x80 or 0
	if len < 126 then
		head = string.char(0x80 | opcode, mask_bit | len)
	elseif len < 65536 then
		head = string.char(0x80 | opcode, mask_bit | 126, len >> 8, len & 0xff)
	else
		head = string.char(0x80 | opcode, mask_bit | 127) .. string.pack(">I8", len)
	end
	if not mask then
		return head .. payload
	end
	local key = random_bytes(4)
	local k1, k2, k3, k4 = key:byte(1, 4)
	local out = {}
	for i = 1, len do
		local b = payload:byte(i)
		local k
		local r = (i - 1) % 4
		if r == 0 then k = k1
		elseif r == 1 then k = k2
		elseif r == 2 then k = k3
		else k = k4 end
		out[i] = string.char(b ~ k)
	end
	return head .. key .. table.concat(out)
end

local Conn = {}
Conn.__index = Conn
M.Conn = Conn

function M.new(link, opts)
	if opts ~= nil and type(opts) ~= "table" then
		return nil, "opts must be a table"
	end
	if opts and opts.max_message ~= nil
		and (type(opts.max_message) ~= "number" or opts.max_message <= 0) then
		return nil, "max_message must be positive"
	end
	local u, err = url.parse(link)
	if not u then
		return nil, err
	end
	if u.scheme ~= "ws" and u.scheme ~= "wss" then
		return nil, "unsupported scheme: " .. u.scheme
	end
	local sock
	sock, err = socket.connect(u.host, u.port, {
		tls = u.scheme == "wss",
		server_name = u.host,
		ca_file = opts and opts.ca_file,
		insecure = opts and opts.insecure,
	})
	if not sock then
		return nil, err
	end
	local path = u.path
	if u.query and u.query ~= "" then
		path = path .. "?" .. u.query
	end
	return setmetatable({
		url = link,
		u = u,
		path = path,
		sock = sock,
		state = "connecting", -- connecting / handshaking / open / closed / error
		buf = "",
		frag = "",
		msgs = {},
		inbox = 0,
		tx = "",
		timeout = (opts and opts.timeout) or 10,
		elapsed = 0,
		last_ping = 0,
		last_rx = 0,
		ping_interval = (opts and opts.ping_interval) or 0,
		max_message = (opts and opts.max_message) or (8 * 1024 * 1024),
	}, Conn)
end

function Conn:state_name()
	return self.state
end

function Conn:error_message()
	return self.err
end

function Conn:_fail(err)
	self.err = err
	self.state = "error"
	if self.sock then
		self.sock:close()
	end
end

function Conn:_queue(bytes)
	if #self.tx + #bytes > OUTBOX_LIMIT then
		self:_fail("outbox overflow")
		return nil
	end
	self.tx = self.tx .. bytes
	return true
end

function Conn:_flush()
	local budget = 4
	while #self.tx > 0 and self.state ~= "error" and self.state ~= "closed" do
		local n, err = self.sock:try_send(self.tx)
		if n then
			if n == 0 then
				return
			end
			self.tx = self.tx:sub(n + 1)
		elseif err == "again" then
			return
		else
			self:_fail(err)
			return
		end
		budget = budget - 1
		if budget <= 0 then
			return
		end
	end
end

function Conn:update(dt)
	dt = dt or 0
	self.elapsed = self.elapsed + dt

	if self.state == "connecting" then
		local st = self.sock:status()
		if st == "open" then
			local key = b64(random_bytes(16))
			self.key = key
			local req = table.concat({
				"GET " .. self.path .. " HTTP/1.1",
				"Host: " .. self.u.host_header,
				"Upgrade: websocket",
				"Connection: Upgrade",
				"Sec-WebSocket-Key: " .. key,
				"Sec-WebSocket-Version: 13",
				"",
				"",
			}, "\r\n")
			self.state = "handshaking"
			if self:_queue(req) then
				self:_flush()
			end
		elseif st == "closed" or st == "error" then
			local msg = "connect " .. st
			if self.sock.error and type(self.sock.error) == "function" then
				msg = self.sock:error() or msg
			end
			self:_fail(msg)
		elseif self.elapsed > self.timeout then
			self:_fail("connect timeout")
		end
		return
	elseif self.state == "handshaking" then
		self:_flush()
		if self.state == "error" then
			return
		end
		local data, err = self.sock:recv()
		if data then
			self.buf = self.buf .. data
			local hend = self.buf:find("\r\n\r\n", 1, true)
			if hend then
				local head = self.buf:sub(1, hend + 3)
				self.buf = self.buf:sub(hend + 4)
				local status = head:match("^HTTP/1%.%d (%d+)")
				if status ~= "101" then
					self:_fail("handshake " .. tostring(status))
					return
				elseif not head:lower():find("\r\nupgrade:%s*websocket") then
					self:_fail("handshake missing upgrade")
					return
				end
				self.state = "open"
				self.last_rx = self.elapsed
				self:parse_frames()
			elseif #self.buf > HEAD_LIMIT then
				-- 握手头不设上限会被恶意/故障服务端拖到 OOM
				self:_fail("handshake head too large")
			end
		elseif err == "closed" then
			self:_fail("closed during handshake")
		elseif err ~= "again" then
			self:_fail(err)
		elseif self.elapsed > self.timeout then
			self:_fail("handshake timeout")
		end
		return
	end

	if self.state == "open" then
		for _ = 1, 8 do
			local data, err = self.sock:recv()
			if data then
				self.last_rx = self.elapsed
				self.buf = self.buf .. data
			elseif err == "again" then
				break
			else
				self.state = "closed"
				self.err = err
				break
			end
		end
		if self.state == "open" then
			self:parse_frames()
			self:_flush()
			if self.state == "open" and self.ping_interval > 0 then
				-- 任何收到的字节（含 pong）都算存活；黑洞网络只能靠这里发现
				if self.elapsed - self.last_rx > self.ping_interval * 3 then
					self:_fail("ping timeout")
					return
				end
				if self.elapsed - self.last_ping > self.ping_interval then
					self.last_ping = self.elapsed
					if self:_queue(build_frame(0x9, "", true)) then
						self:_flush()
					end
				end
			end
		end
	end
end

function Conn:parse_frames()
	local buf = self.buf
	while true do
		if #buf < 2 then
			break
		end
		local b1, b2 = buf:byte(1, 2)
		local fin = (b1 & 0x80) ~= 0
		local opcode = b1 & 0x0f
		local masked = (b2 & 0x80) ~= 0
		local len = b2 & 0x7f
		local pos = 3
		if len == 126 then
			if #buf < 4 then break end
			len = (buf:byte(3) << 8) | buf:byte(4)
			pos = 5
		elseif len == 127 then
			if #buf < 10 then break end
			local hi, lo = 0, 0
			for i = 3, 6 do hi = hi * 256 + buf:byte(i) end
			for i = 7, 10 do lo = lo * 256 + buf:byte(i) end
			len = hi * 4294967296 + lo
			pos = 11
		end
		if opcode >= 0x8 and (not fin or len > 125) then
			self:_fail("bad control frame")
			return
		end
		if opcode >= 0x3 and opcode <= 0x7 then
			-- 0x3-0x7 是保留的非控制 opcode，按协议错误处理（不等 payload）
			self:_fail("reserved opcode")
			return
		end
		if len > self.max_message or #self.frag + len > self.max_message then
			self:_fail("message too large")
			return
		end
		local mask
		if masked then
			if #buf < pos + 4 then break end
			mask = { buf:byte(pos, pos + 3) }
			pos = pos + 4
		end
		if #buf < pos + len - 1 then
			break
		end
		local payload = buf:sub(pos, pos + len - 1)
		if masked and len > 0 then
			local out = {}
			for i = 1, len do
				out[i] = string.char(payload:byte(i) ~ mask[((i - 1) % 4) + 1])
			end
			payload = table.concat(out)
		end
		buf = buf:sub(pos + len)

		if opcode == 0x8 then
			self:_queue(build_frame(0x8, "", true))
			self:_flush()
			self.state = "closed"
			self.sock:close()
			break
		elseif opcode == 0x9 then
			if not self:_queue(build_frame(0xA, payload, true)) then
				return
			end
		elseif opcode == 0xA then
			-- pong：忽略
		else
			self.frag = self.frag .. payload
			if fin then
				self.msgs[#self.msgs + 1] = self.frag
				self.inbox = self.inbox + #self.frag
				self.frag = ""
				-- 应用层不 poll 时不能无界缓存：超过 max_message 直接断线
				if self.inbox > self.max_message then
					self:_fail("inbox overflow")
					return
				end
			end
		end
	end
	self.buf = buf
end

function Conn:send(text)
	if type(text) ~= "string" then
		return nil, "text must be a string"
	end
	if self.state ~= "open" then
		return nil, self.state
	end
	if not self:_queue(build_frame(0x1, text, true)) then
		return nil, self.err
	end
	self:_flush()
	return true
end

function Conn:poll()
	local msgs = self.msgs
	self.msgs = {}
	self.inbox = 0
	return msgs
end

function Conn:close()
	if self.state == "open" then
		if self:_queue(build_frame(0x8, "", true)) then
			self:_flush()
		end
	end
	self.sock:close()
	self.state = "closed"
end

return M
