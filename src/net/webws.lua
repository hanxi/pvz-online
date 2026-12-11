-- Web 端 WebSocket：浏览器原生 WebSocket + soluna.netjs 桥（wasm side module 里的
-- EM_JS + C 侧队列，见 clibs/netjs/soluna_netjs.c）。
--
-- 与 src/net/websocket.lua 保持同一套公开方法，client.lua / debug_client.lua
-- 不需要改；区别是浏览器已经实现 RFC6455，这里不再解析帧、也不再发 ping。
-- 浏览器负责握手与 TLS（wss），断线由 client.lua 统一重连。
local M = {}

local ok, netjs = pcall(require, "soluna.netjs")
if not ok then
	netjs = nil
end

local Conn = {}
Conn.__index = Conn
M.Conn = Conn

function M.new(link, opts)
	if not netjs then
		return nil, "netjs bridge unavailable (web build)"
	end
	if type(link) ~= "string" then
		return nil, "url required"
	end
	local id, err = netjs.ws_new(link)
	if not id then
		return nil, err
	end
	return setmetatable({
		id = id,
		url = link,
		state = "connecting",
		err = nil,
		released = false,
		pending = {},
		opts = opts or {},
	}, Conn)
end

function Conn:_refresh()
	if self.released then
		return
	end
	local st = netjs.ws_state(self.id)
	if st ~= self.state then
		self.state = st
	end
	if self.state == "error" or self.state == "closed" then
		local err = netjs.ws_error(self.id)
		if err then
			self.err = err
		end
		-- 终态前把浏览器已经投递的消息取完：服务端可能“发最后一帧再 close”，
		-- 先释放句柄会把这段消息丢掉。
		while true do
			local msg = netjs.ws_poll(self.id)
			if not msg then
				break
			end
			self.pending[#self.pending + 1] = msg
		end
		-- 终态：立刻释放 JS 句柄。client.lua 断线后会把 conn 置 nil，
		-- 不会调 close；这里不释放会随重连次数泄漏 solunaWs.conns 表项。
		netjs.ws_close(self.id)
		self.released = true
	end
end

function Conn:update(_)
	self:_refresh()
end

function Conn:state_name()
	return self.state
end

function Conn:error_message()
	return self.err
end

function Conn:send(text)
	self:_refresh()
	if self.state ~= "open" then
		return nil, self.state
	end
	if netjs.ws_send(self.id, text) then
		return true
	end
	return nil, "send failed"
end

function Conn:poll()
	self:_refresh()
	local out = self.pending
	self.pending = {}
	if self.released then
		return out
	end
	while true do
		local msg = netjs.ws_poll(self.id)
		if not msg then
			break
		end
		out[#out + 1] = msg
	end
	return out
end

function Conn:close()
	if self.released then
		self.state = "closed"
		return
	end
	self.released = true
	netjs.ws_close(self.id)
	self.state = "closed"
end

return M
