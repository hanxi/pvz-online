-- HTTP/1.1 客户端：并发调度、连接池（keep-alive）、队列、重试、重定向、取消。
--
--   local hc = http.new { concurrency = 4 }
--   hc:request { method = "GET", url = "...", on_done = fn, on_error = fn }
--   hc:update()        -- 每帧调用（dt 只是接口对齐，时钟由 opts.now 提供）
--
-- 时钟默认 os.time（秒级，最坏 1s 偏差）；测试可注入 now 返回任意数字。
-- 所有回调在 update 末尾统一派发，handler 里可以安全地发新请求或 cancel。
local url = require "src.net.url"
local http_msg = require "src.net.http_msg"
local Conn = require "src.net.http_conn"
local socket = require "src.net.socket"

local M = {}

local SAFE_METHODS = { GET = true, HEAD = true, OPTIONS = true }
local RETRY_DELAY = { 1, 2 }
local DEFAULTS = {
	concurrency = 4,
	queue_limit = 32,
	idle_timeout = 30,
	max_redirects = 3,
	timeout = 30,
}

local Client = {}
Client.__index = Client

local function default_now()
	return os.time()
end

local function copy_headers(headers)
	local out = {}
	for k, v in pairs(headers or {}) do
		out[k] = v
	end
	return out
end

local function strip_headers(headers, names)
	for k in pairs(headers) do
		if names[k:lower()] then
			headers[k] = nil
		end
	end
end

function M.new(opts)
	if opts ~= nil and type(opts) ~= "table" then
		return nil, "opts must be a table"
	end
	opts = opts or {}
	-- Web 端没有原生 socket：fetch 桥自己处理 TLS/重定向/连接复用。
	if not socket.available() then
		local ok, web = pcall(require, "src.net.webhttp")
		if ok and web then
			local client = web.new(opts)
			if client then
				return client
			end
		end
	end
	return setmetatable({
		opts = opts,
		clock = opts.now or default_now,
		queue = {},
		conns = {},
		by_id = {},
		events = {},
		next_id = 0,
		closed = false,
		counters = { requests = 0, completed = 0, failed = 0, retries = 0, bytes = 0 },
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
			local ok, err = pcall(fn, ev.resp or ev.err)
			if not ok then
				print("[NET] http callback error: " .. tostring(err))
			end
		end
	end
end

function Client:_remove(conn)
	for i = #self.conns, 1, -1 do
		if self.conns[i] == conn then
			table.remove(self.conns, i)
			return
		end
	end
end

function Client:request(spec)
	if self.closed then
		return nil, "closed"
	end
	if type(spec) ~= "table" then
		return nil, "spec must be a table"
	end
	local method = spec.method or "GET"
	if type(method) ~= "string" then
		return nil, "method must be a string"
	end
	method = method:upper()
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
	if spec.tls ~= nil and type(spec.tls) ~= "table" then
		return nil, "tls must be a table"
	end
	local body = spec.body
	if body ~= nil and type(body) ~= "string" then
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
	local headers = copy_headers(spec.headers)
	if spec.idempotency_key then
		headers["Idempotency-Key"] = spec.idempotency_key
	end
	local tls_opts = spec.tls
	if tls_opts == nil and (self.opts.tls_ca_file or self.opts.tls_insecure) then
		tls_opts = { ca_file = self.opts.tls_ca_file, insecure = self.opts.tls_insecure }
	end
	local req = {
		id = self.next_id,
		method = method,
		url = u,
		headers = headers,
		body = body,
		tls = tls_opts,
		timeout = spec.timeout or DEFAULTS.timeout,
		max_body = spec.max_body,
		keep_alive = self.opts.keep_alive ~= false,
		idempotent = spec.idempotent == true or spec.idempotency_key ~= nil or SAFE_METHODS[method] == true,
		attempts = 0,
		redirects = 0,
		ready_at = 0,
		on_done = spec.on_done,
		on_error = spec.on_error,
	}

	-- 提前校验托管头，把非法请求挡在入队之前（不做完整拼装，避免 body 复制）
	local ok, verr = http_msg.validate(req)
	if not ok then
		return nil, verr
	end

	self.queue[#self.queue + 1] = req
	self.by_id[req.id] = req
	self.counters.requests = self.counters.requests + 1
	return req.id
end

function Client:_acquire(u, now)
	local idle_timeout = self.opts.idle_timeout or DEFAULTS.idle_timeout
	for i = 1, #self.conns do
		local c = self.conns[i]
		if c.state == "idle" and c.origin.origin == u.origin
			and now - (c.idle_since or now) <= idle_timeout then
			return c
		end
	end
	local c = Conn.new(u)
	self.conns[#self.conns + 1] = c
	return c
end

function Client:_request_failed(req, err, now)
	local retry = err.retryable and req.idempotent and (req.attempts or 0) < 2
	if retry then
		req.attempts = req.attempts + 1
		req.ready_at = now + (RETRY_DELAY[req.attempts] or 2)
		self.counters.retries = self.counters.retries + 1
		table.insert(self.queue, 1, req)
		return
	end
	self.counters.failed = self.counters.failed + 1
	self.by_id[req.id] = nil
	self:_emit { on_error = req.on_error, err = err }
end

function Client:_redirect(req, nu, status, now)
	local cross = nu.origin ~= req.url.origin
	local method, body = req.method, req.body
	local headers = copy_headers(req.headers)

	if status == 303
		or ((status == 301 or status == 302) and method ~= "GET" and method ~= "HEAD") then
		method, body = "GET", nil
		strip_headers(headers, { ["content-type"] = true, ["content-length"] = true })
	end
	if cross then
		strip_headers(headers, { authorization = true })
	end

	local changed = method ~= req.method
	req.url = nu
	req.method = method
	req.body = body
	req.headers = headers
	req.redirects = req.redirects + 1
	if changed then
		req.idempotent = SAFE_METHODS[method] == true
	end
	req.ready_at = now
	table.insert(self.queue, 1, req)
end

function Client:_request_done(req, resp, now)
	self.counters.bytes = self.counters.bytes + #(resp.body or "")
	local location = resp.headers.location
	local status = resp.status
	local max_redirects = self.opts.max_redirects or DEFAULTS.max_redirects
	if location and (req.redirects or 0) < max_redirects
		and (status == 301 or status == 302 or status == 303 or status == 307 or status == 308) then
		local target = url.resolve(req.url, location)
		local nu = target and url.parse(target)
		if nu and req.url.scheme == "https" and nu.scheme == "http" then
			nu = nil -- 拒绝 https -> http 降级
		end
		if nu then
			self:_redirect(req, nu, status, now)
			return
		end
		-- Location 不合法：按普通响应交给业务
	end

	-- 429/503 带 Retry-After：仅幂等请求自动延后重试
	if (status == 429 or status == 503) and req.idempotent and (req.attempts or 0) < 2 then
		local retry_after = tonumber(resp.headers["retry-after"])
		if retry_after and retry_after >= 0 and retry_after <= 60 then
			req.attempts = req.attempts + 1
			req.ready_at = now + math.max(1, math.floor(retry_after))
			self.counters.retries = self.counters.retries + 1
			table.insert(self.queue, 1, req)
			return
		end
	end

	self.counters.completed = self.counters.completed + 1
	self.by_id[req.id] = nil
	self:_emit { on_done = req.on_done, resp = resp }
end

function Client:_cap_idle(conn)
	if conn.state ~= "idle" then
		return
	end
	local idle = 0
	for i = 1, #self.conns do
		local c = self.conns[i]
		if c ~= conn and c.state == "idle" and c.origin.origin == conn.origin.origin then
			idle = idle + 1
		end
	end
	if idle >= 2 then
		conn:close()
	end
end

function Client:_on_event(conn, ev, now)
	if ev.resp then
		self:_request_done(ev.req, ev.resp, now)
		self:_cap_idle(conn)
	else
		self:_request_failed(ev.req, ev.err, now)
	end
end

function Client:_pump(now)
	local limit = self.opts.concurrency or DEFAULTS.concurrency
	while true do
		local inflight = 0
		for i = 1, #self.conns do
			local c = self.conns[i]
			if c.state ~= "idle" and c.state ~= "closed" then
				inflight = inflight + 1
			end
		end
		if inflight >= limit then
			return
		end

		local idx
		for i = 1, #self.queue do
			if (self.queue[i].ready_at or 0) <= now then
				idx = i
				break
			end
		end
		if not idx then
			return
		end

		local req = table.remove(self.queue, idx)
		local conn = self:_acquire(req.url, now)
		local ok, err, kind = conn:start(req, now)
		if not ok then
			-- start 失败时 conn 可能还挂着 req/tx（复用 idle 连接时尤其如此），
			-- 必须关闭并从池中移除，否则同一请求会被 update 再派发一次事件。
			conn:close()
			self:_remove(conn)
			self:_request_failed(req, {
				kind = kind == "invalid" and "invalid_request"
					or (kind == "tls" and "tls_config" or "connect"),
				message = tostring(err),
				stage = "connect",
				retryable = kind ~= "invalid" and kind ~= "tls",
				written = false,
			}, now)
		end
	end
end

function Client:update(_)
	if self.closed then
		return
	end
	local now = self.clock()
	self.now = now

	for i = #self.conns, 1, -1 do
		local conn = self.conns[i]
		if conn.state ~= "idle" then
			local ev = conn:update(now)
			if ev then
				self:_on_event(conn, ev, now)
			end
		end
		if conn.state == "closed" then
			table.remove(self.conns, i)
		end
	end

	local idle_timeout = self.opts.idle_timeout or DEFAULTS.idle_timeout
	for i = #self.conns, 1, -1 do
		local conn = self.conns[i]
		if conn.state == "idle" and now - (conn.idle_since or now) > idle_timeout then
			conn:close()
			table.remove(self.conns, i)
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
	for i = #self.conns, 1, -1 do
		local conn = self.conns[i]
		if conn.req == req and conn.state ~= "idle" then
			conn:close()
			table.remove(self.conns, i)
		end
	end
	self.by_id[id] = nil
	self:_emit { on_error = req.on_error, err = { kind = "aborted", message = "request cancelled" } }
	return true
end

function Client:close()
	if self.closed then
		return
	end
	self.closed = true
	for i = 1, #self.conns do
		self.conns[i]:close()
	end
	self.conns = {}
	for _, req in pairs(self.by_id) do
		self:_emit { on_error = req.on_error, err = { kind = "aborted", message = "client closed" } }
	end
	self.queue = {}
	self.by_id = {}
	self:_flush()
end

function Client:stats()
	local inflight, idle = 0, 0
	for i = 1, #self.conns do
		if self.conns[i].state == "idle" then
			idle = idle + 1
		elseif self.conns[i].state ~= "closed" then
			inflight = inflight + 1
		end
	end
	local out = {}
	for k, v in pairs(self.counters) do
		out[k] = v
	end
	out.queued = #self.queue
	out.inflight = inflight
	out.idle_conns = idle
	return out
end

return M
