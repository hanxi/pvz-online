-- HTTP 客户端集成测试：连本地 tools/http_echo_server.py。
-- 用法：HTTP_TEST_PORT=19627 lua tests/net/http.lua
package.path = "./?.lua;" .. package.path

local http = require "src.net.http_client"
local json = require "3rd.jsonlua.json"

local port = tonumber(os.getenv("HTTP_TEST_PORT") or "19627")
local port2 = tonumber(os.getenv("HTTP_TEST_PORT2") or "19628")
local base = ("http://127.0.0.1:%d"):format(port)
local base2 = ("http://127.0.0.1:%d"):format(port2)

local failures = 0
local function check(name, ok, detail)
	if ok then
		print(("  ok    %s"):format(name))
	else
		failures = failures + 1
		print(("  FAIL  %s  %s"):format(name, detail or ""))
	end
end

local hc = http.new { concurrency = 4, idle_timeout = 5 }
local STEP = 0.02

local function pump(seconds, done)
	local steps = math.max(1, math.floor(seconds / STEP))
	for _ = 1, steps do
		hc:update()
		if done() then
			return true
		end
		os.execute("sleep " .. STEP)
	end
	hc:update()
	return done()
end

local function call(spec, wait_seconds)
	local done, resp, err
	local id = assert(hc:request {
		method = spec.method or "GET",
		url = spec.url or (base .. spec.path),
		headers = spec.headers,
		body = spec.body,
		timeout = spec.timeout,
		max_body = spec.max_body,
		tls = spec.tls,
		on_done = function(r)
			resp = r
			done = true
		end,
		on_error = function(e)
			err = e
			done = true
		end,
	}, "request rejected: " .. tostring(spec.path or spec.url))
	if not pump(wait_seconds or 6, function()
		return done
	end) then
		error("timeout waiting for " .. tostring(spec.path or spec.url) .. " (id " .. tostring(id) .. ")")
	end
	return resp, err
end

-- 1. GET / POST + keep-alive 复用
do
	local resp, err = call { path = "/echo" }
	check("GET 200", resp ~= nil and resp.status == 200, tostring(err))
	if resp then
		local body = json.decode(resp.body)
		check("GET method", body.method == "GET", body.method)
		check("GET path", body.path == "/echo", body.path)
		check("GET 携带 User-Agent", body.headers["User-Agent"] ~= nil)
	end

	resp, err = call { method = "POST", path = "/echo", body = "ping" }
	check("POST 200", resp ~= nil and resp.status == 200, tostring(err))
	if resp then
		local body = json.decode(resp.body)
		check("POST body", body.body == "ping", body.body)
		check("POST CL", body.headers["Content-Length"] == "4", body.headers["Content-Length"])
	end

	resp = call { path = "/conns" }
	local total = resp and json.decode(resp.body).total
	check("keep-alive 复用同一连接", total == 1, tostring(total))
end

-- 1b. 4xx 是正常响应，不走 on_error

do
	local resp, err = call { path = "/status/404" }
	check("404 走 on_done", resp ~= nil and resp.status == 404 and resp.ok == false, tostring(err))
end

-- 1c. 64KB POST body：分片 send + 定长 body

do
	local big = string.rep("p", 64 * 1024)
	local resp, err = call { method = "POST", path = "/echo", body = big }
	check("大 body 200", resp ~= nil and resp.status == 200, tostring(err))
	if resp then
		check("大 body 回显", json.decode(resp.body).body == big)
	end
end

-- 1d. 303 改 GET；307 保留方法与 body

do
	local resp, err = call { method = "POST", path = "/redirect303", body = "x" }
	local body = resp and json.decode(resp.body)
	check("303 转 GET", body and body.method == "GET" and body.body == "", tostring(err))

	resp, err = call { method = "POST", path = "/redirect307", body = "x" }
	body = resp and json.decode(resp.body)
	check("307 保留 POST", body and body.method == "POST" and body.body == "x", tostring(err))
end

-- 1e. 重定向上限：第 3 跳后把 302 交给业务，不无限循环

do
	local resp, err = call { path = "/redirect-loop" }
	check("重定向上限", resp ~= nil and resp.status == 302, tostring(err))
end

-- 1f. 跨 origin 重定向丢掉 Authorization

do
	local resp, err = call {
		url = base .. "/redirect-cross?to=" .. base2 .. "/echo",
		headers = { authorization = "Bearer secret" },
	}
	local body = resp and json.decode(resp.body)
	check("跨 origin 去掉 Authorization", body ~= nil and body.headers.Authorization == nil,
		err and tostring(err) or (body and body.headers.Authorization))
end

-- 1g. max_body 超限按 protocol 错误

do
	local resp, err = call { path = "/chunked", max_body = 1 }
	check("max_body 超限", resp == nil and err ~= nil and err.kind == "protocol",
		tostring(err and err.kind))
end

-- 1h. HEAD / 204 无 body，响应头大小写不敏感，连接仍可复用

do
	local resp, err = call { path = "/echo" }
	check("响应头大小写不敏感", resp ~= nil and resp.headers["x-mixed-case"] == "yes",
		resp and tostring(resp.headers["x-mixed-case"]) or tostring(err))

	local before = json.decode(assert(call { path = "/conns" }).body).total
	resp, err = call { method = "HEAD", path = "/echo" }
	check("HEAD 200 无 body", resp ~= nil and resp.status == 200 and resp.body == "", tostring(err))
	local total = json.decode(assert(call { path = "/conns" }).body).total
	check("HEAD 不被 Content-Length 卡住", resp ~= nil, tostring(err))
	check("HEAD 后连接可复用", total == before, tostring(total) .. " vs " .. tostring(before))

	resp, err = call { path = "/status/204" }
	check("204 无 body", resp ~= nil and resp.status == 204 and resp.body == "", tostring(err))
	resp, err = call { path = "/echo" }
	check("204 后连接可复用", resp ~= nil and resp.status == 200, tostring(err))
end

-- 1i. 连接拒绝：kind=connect，幂等请求自动重试后失败

do
	local resp, err = call { url = "http://127.0.0.1:1/echo", timeout = 2 }
	check("连接拒绝 kind=connect", resp == nil and err ~= nil and err.kind == "connect",
		tostring(err and err.kind))
end

-- 1j. stale keep-alive：服务端回完就断，客户端复用旧连接时自动重试

do
	local first, err1 = call { path = "/stale" }
	check("stale 首个响应", first ~= nil and first.status == 200 and first.body == "hi", tostring(err1))
	local retries_before = hc:stats().retries
	local second, err2 = call { path = "/echo" }
	check("stale 连接自动重试", second ~= nil and second.status == 200, tostring(err2))
	check("stale 计入 retries", hc:stats().retries > retries_before,
		(string.format("%d vs %d", hc:stats().retries, retries_before)))
end

-- 1k. 长首字节：由 per-request timeout 决定，不被固定的 5s 阈值砍掉

do
	local t0 = os.time()
	local resp, err = call({ path = "/slow?ms=5200", timeout = 10 }, 12)
	local dt = os.time() - t0
	check("长首字节不被 5s 砍掉", resp ~= nil and resp.status == 200, tostring(err))
	check("确实等过了 5s", dt >= 5, tostring(dt))
end

-- 2. chunked / close-delimited
do
	local before = json.decode(assert(call { path = "/conns" }).body).total
	local resp, err = call { path = "/chunked" }
	check("chunked 200", resp ~= nil and resp.status == 200, tostring(err))
	check("chunked body", resp and resp.body == "hello-chunked", resp and resp.body)

	resp, err = call { path = "/close" }
	check("close-delimited 200", resp ~= nil and resp.status == 200, tostring(err))
	check("close-delimited body", resp and resp.body == "bye", resp and resp.body)

	resp = call { path = "/conns" }
	local total = resp and json.decode(resp.body).total
	check("Connection: close 后新建连接", total == before + 1, tostring(total) .. " vs " .. tostring(before))
end

-- 3. 重定向 / Retry-After
do
	local resp, err = call { path = "/redirect" }
	check("重定向 200", resp ~= nil and resp.status == 200, tostring(err))
	check("重定向落到新 URL", resp and resp.url.query == "from=redirect", resp and tostring(resp.url.query))

	resp, err = call { path = "/retry" }
	check("Retry-After 后 200", resp ~= nil and resp.status == 200, tostring(err))
	check("Retry-After body", resp and resp.body == "ok", resp and resp.body)
	local stats = hc:stats()
	check("Retry-After 计入重试", stats.retries >= 1, tostring(stats.retries))
end

-- 4. 超时与取消
do
	local resp, err = call { path = "/slow?ms=3000", timeout = 1 }
	check("请求超时", resp == nil and err ~= nil and err.kind == "timeout",
		tostring(err and err.kind))

	local done, cancelled, cid
	cid = assert(hc:request {
		url = base .. "/slow?ms=2000",
		on_error = function(e)
			cancelled = e
			done = true
		end,
	})
	pump(0.2, function()
		return done
	end)
	check("取消前未完成", not done)
	check("cancel 返回 true", hc:cancel(cid) == true)
	pump(0.2, function()
		return done
	end)
	check("cancel 回调 aborted", cancelled ~= nil and cancelled.kind == "aborted",
		tostring(cancelled and cancelled.kind))
end

-- 5. 入队前校验
do
	local bad_client, bad_opts = http.new("bad")
	check("拒绝非法 client opts", bad_client == nil and bad_opts == "opts must be a table", tostring(bad_opts))
	local id, err = hc:request { url = "ftp://127.0.0.1/x" }
	check("拒绝未知 scheme", id == nil and err ~= nil, tostring(err))
	id, err = hc:request { url = "https://127.0.0.1/x" }
	check("接受 https", id ~= nil and err == nil, tostring(err))
	if id then hc:cancel(id) end
	id, err = hc:request {
		url = base .. "/echo",
		headers = { host = "evil" },
	}
	check("拒绝托管头", id == nil and err ~= nil, tostring(err))
	id, err = hc:request { method = "GE T", url = base .. "/echo" }
	check("拒绝非法方法", id == nil and err ~= nil, tostring(err))
	id, err = hc:request { url = base .. "/echo", tls = "bad" }
	check("拒绝非法 tls 参数", id == nil and err ~= nil, tostring(err))
	id, err = hc:request(nil)
	check("拒绝非表 spec", id == nil and err == "spec must be a table", tostring(err))
	id, err = hc:request { method = 1, url = base .. "/echo" }
	check("拒绝非字符串方法", id == nil and err == "method must be a string", tostring(err))
	id, err = hc:request { url = base .. "/echo", timeout = "x" }
	check("拒绝非法 timeout", id == nil and err == "timeout must be a positive number", tostring(err))
end

-- 5b. queue_limit / close 取消

do
	local qc = http.new { concurrency = 1, queue_limit = 1 }
	local qerr
	assert(qc:request { url = base .. "/slow?ms=500", on_error = function(e) qerr = e end })
	local id2, err2 = qc:request {
		url = base .. "/echo",
		on_error = function(e) qerr = e end,
	}
	check("queue_limit 拒绝", id2 == nil and err2 == "queue_full", tostring(err2))
	qc:update()
	check("queue_limit 回调 queue_full", qerr ~= nil and qerr.kind == "queue_full",
		tostring(qerr and qerr.kind))
	qc:close()

	local ac = http.new { concurrency = 1 }
	local aborted
	assert(ac:request { url = base .. "/slow?ms=2000", on_error = function(e) aborted = e end })
	ac:update()
	ac:close()
	check("close 回调 aborted", aborted ~= nil and aborted.kind == "aborted",
		tostring(aborted and aborted.kind))

	local qcancel = http.new { concurrency = 1 }
	local qaborted
	assert(qcancel:request { url = base .. "/slow?ms=500" })
	local qid = assert(qcancel:request {
		url = base .. "/echo",
		on_error = function(e) qaborted = e end,
	})
	qcancel:update()
	qcancel:cancel(qid)
	qcancel:update()
	check("取消排队请求", qaborted ~= nil and qaborted.kind == "aborted",
		tostring(qaborted and qaborted.kind))
	qcancel:close()
end

-- 5c. 回调内可安全发新请求

do
	local cc = http.new { concurrency = 1 }
	local inner_ok, done = false, false
	assert(cc:request {
		url = base .. "/echo",
		on_done = function()
			inner_ok = cc:request {
				url = base .. "/echo",
				on_done = function() done = true end,
			} ~= nil
		end,
	})
	local deadline = os.time() + 5
	while os.time() < deadline and not done do
		cc:update()
		os.execute "sleep 0.02"
	end
	check("回调内可发新请求", inner_ok and done)
	cc:close()
end

-- 6. stats
do
	local stats = hc:stats()
	check("stats 有完成数", stats.completed >= 5, tostring(stats.completed))
	check("stats inflight 归零", stats.inflight == 0, tostring(stats.inflight))
end

hc:close()

print("")
if failures > 0 then
	print(("FAILED: %d"):format(failures))
	os.exit(1)
end
print "HTTP OK"
