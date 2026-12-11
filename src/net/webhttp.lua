-- Web 端 HTTP：浏览器 fetch + soluna.netjs 桥（wasm side module 里的 EM_JS + C 侧
-- 队列，见 clibs/netjs/soluna_netjs.c）。
--
-- 与 src/net/http_client.lua 同一套公开 API（request / update / cancel / close /
-- stats），回调同样在 update 末尾派发。浏览器负责 TLS、重定向、连接复用与
-- 解压；这里只做并发上限、排队、超时、取消和统计，不做重试（避免重复副作用）。
local url = require "src.net.url"
local http_msg = require "src.net.http_msg"
local json = require "3rd.jsonlua.json"

local ok, netjs = pcall(require, "soluna.netjs")
if not ok then
	netjs = nil
end

local M = {}

local DEFAULTS = {
	concurrency = 4,
	queue_limit = 32,
	timeout = 30,
}

local Client = {}
Client.__index = Client

local function default_now()
	return os.time()
end

function M.new(opts)
	if not netjs then
		return nil, "netjs bridge unavailable (web build)"
	end
	if opts ~= nil and type(opts) ~= "table" then
		return nil, "opts must be a table"
	end
	opts = opts or {}
	return setmetatable({
		opts = opts,
		clock = opts.now or default_now,
		queue = {},
		active = {},
		by_id = {},
		events = {},
		next_id = 0,
		closed = false,
		counters = { requests = 0, completed = 0, failed = 0, aborted = 0, bytes = 0 },
	}, Client)
end

function Client:_emit(ev)
	self.events[#self.events + 1] = ev
end

function Client:_flush()
	local events = self.events
	self.events = {}
	for i = 1, #events do
		local ev = events[i]
		local fn = ev.on_done or ev.on_error
		if fn then
			local ok2, err = pcall(fn, ev.resp or ev.err)
			if not ok2 then
				print("[NET] http callback error: " .. tostring(err))
			end
		end
	end
end

function Client:_inflight()
	local n = 0
	for _ in pairs(self.active) do
		n = n + 1
	end
	return n
end

function Client:request(spec)
	if self.closed then
		return nil, "closed"
	end
	if type(spec) ~= "table" then
		return nil, "spec must be a table"
	end
	local method = (spec.method or "GET"):upper()
	if not method:match("^[A-Z]+$") then
		return nil, "bad method: " .. method
	end
	local u, err = url.parse(spec.url)
	if not u then
		return nil, err
	end
	if u.scheme ~= "http" and u.scheme ~= "https" then
		return nil, "unsupported scheme: " .. u.scheme
	end
	if spec.headers ~= nil and type(spec.headers) ~= "table" then
		return nil, "headers must be a table"
	end
	if spec.body ~= nil and type(spec.body) ~= "string" then
		return nil, "body must be a string"
	end
	if spec.timeout ~= nil and (type(spec.timeout) ~= "number" or spec.timeout <= 0) then
		return nil, "timeout must be a positive number"
	end
	if #self.queue >= (self.opts.queue_limit or DEFAULTS.queue_limit) then
		self:_emit { on_error = spec.on_error, err = { kind = "queue_full", message = "request queue is full" } }
		return nil, "queue_full"
	end

	self.next_id = self.next_id + 1
	local headers = {}
	for k, v in pairs(spec.headers or {}) do
		headers[k] = v
	end
	if spec.idempotency_key then
		headers["Idempotency-Key"] = spec.idempotency_key
	end
	local req = {
		id = self.next_id,
		method = method,
		url = u,
		url_str = spec.url,
		headers = headers,
		body = spec.body,
		timeout = spec.timeout or DEFAULTS.timeout,
		on_done = spec.on_done,
		on_error = spec.on_error,
	}
	local ok2, verr = http_msg.validate(req)
	if not ok2 then
		return nil, verr
	end

	self.queue[#self.queue + 1] = req
	self.by_id[req.id] = req
	self.counters.requests = self.counters.requests + 1
	return req.id
end

function Client:_start(req, now)
	-- 空表在 json.lua 里会编码成 []，显式发 {} 让 JS 桥拿到的始终是对象
	local headers_json = "{}"
	if next(req.headers) ~= nil then
		local ok2, encoded = pcall(json.encode, req.headers)
		if ok2 then
			headers_json = encoded
		end
	end
	local h, err = netjs.http_new(req.method, req.url_str, headers_json, req.body)
	if not h then
		self.by_id[req.id] = nil
		self.counters.failed = self.counters.failed + 1
		self:_emit {
			on_error = req.on_error,
			err = { kind = "invalid_request", message = tostring(err or "fetch bridge unavailable") },
		}
		return
	end
	self.active[req.id] = { h = h, req = req, started_at = now }
end

function Client:_pump(now)
	local limit = self.opts.concurrency or DEFAULTS.concurrency
	while #self.queue > 0 and self:_inflight() < limit do
		local req = table.remove(self.queue, 1)
		self:_start(req, now)
	end
end

function Client:_finish(id, entry, ev)
	self.active[id] = nil
	self.by_id[id] = nil
	self:_emit(ev)
end

function Client:update(_)
	if self.closed then
		return
	end
	local now = self.clock()
	self.now = now

	for id, entry in pairs(self.active) do
		local st = netjs.http_state(entry.h)
		if st == "pending" then
			if now - entry.started_at > entry.req.timeout then
				netjs.http_cancel(entry.h)
				netjs.http_free(entry.h)
				self.counters.failed = self.counters.failed + 1
				self:_finish(id, entry, {
					on_error = entry.req.on_error,
					err = { kind = "timeout", message = "request timed out" },
				})
			end
		elseif st == "ok" then
			local status = netjs.http_status(entry.h)
			local headers_json = netjs.http_headers(entry.h)
			local body = netjs.http_body(entry.h) or ""
			netjs.http_free(entry.h)
			local headers = {}
			if headers_json then
				local ok3, decoded = pcall(json.decode, headers_json)
				if ok3 and type(decoded) == "table" then
					headers = decoded
				end
			end
			self.counters.completed = self.counters.completed + 1
			self.counters.bytes = self.counters.bytes + #body
			self:_finish(id, entry, {
				on_done = entry.req.on_done,
				resp = {
					status = status,
					ok = status >= 200 and status < 300,
					headers = headers,
					body = body,
					url = entry.req.url_str,
				},
			})
		else
			local message = netjs.http_error(entry.h) or "network error"
			netjs.http_free(entry.h)
			self.counters.failed = self.counters.failed + 1
			self:_finish(id, entry, {
				on_error = entry.req.on_error,
				err = { kind = "network", message = message },
			})
		end
	end

	self:_pump(now)
	self:_flush()
end

function Client:cancel(id)
	local req = self.by_id[id]
	if not req then
		return false
	end
	for i = #self.queue, 1, -1 do
		if self.queue[i] == req then
			table.remove(self.queue, i)
			break
		end
	end
	local entry = self.active[id]
	if entry then
		netjs.http_cancel(entry.h)
		netjs.http_free(entry.h)
		self.active[id] = nil
	end
	self.by_id[id] = nil
	self.counters.aborted = self.counters.aborted + 1
	self:_emit { on_error = req.on_error, err = { kind = "aborted", message = "request cancelled" } }
	return true
end

function Client:close()
	if self.closed then
		return
	end
	self.closed = true
	for id, entry in pairs(self.active) do
		netjs.http_cancel(entry.h)
		netjs.http_free(entry.h)
		self.active[id] = nil
		self:_emit {
			on_error = entry.req.on_error,
			err = { kind = "aborted", message = "client closed" },
		}
	end
	self.active = {}
	for _, req in ipairs(self.queue) do
		self:_emit { on_error = req.on_error, err = { kind = "aborted", message = "client closed" } }
	end
	self.queue = {}
	self.by_id = {}
	self:_flush()
end

function Client:stats()
	local out = {}
	for k, v in pairs(self.counters) do
		out[k] = v
	end
	out.queued = #self.queue
	out.inflight = self:_inflight()
	out.idle_conns = 0 -- 连接池由浏览器管理
	return out
end

return M
