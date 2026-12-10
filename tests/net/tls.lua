-- TLS 集成测试（宿主 Lua + build/lib/test/tls.dylib）。
-- 参数：good_https bad_https wss plain_http ca_file bad_ca_file [insecure]
package.path = "./?.lua;" .. package.path
package.cpath = "./build/lib/test/?.dylib;" .. package.cpath

local socket = require "src.net.socket"
local http = require "src.net.http_client"
local ws = require "src.net.websocket"
local json = require "3rd.jsonlua.json"

local good, bad_tls, wss, plain, ca, bad_ca = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
assert(good and bad_tls and wss and plain and ca and bad_ca, "missing test arguments")

local function sleep()
	os.execute "sleep 0.02"
end

local function fetch_on(c, url, req_opts, timeout)
	local result, err
	local spec = {
		url = url,
		timeout = timeout or 5,
		on_done = function(r) result = r end,
		on_error = function(e) err = e end,
	}
	for k, v in pairs(req_opts or {}) do
		spec[k] = v
	end
	assert(c:request(spec))
	local deadline = os.time() + (timeout or 5) + 2
	while not result and not err and os.time() < deadline do
		c:update()
		sleep()
	end
	return result, err
end

local function fetch(url, opts, timeout)
	local c = assert(http.new(opts))
	local r, e = fetch_on(c, url, nil, timeout)
	c:close()
	return r, e
end

local function fetch_once(url, client_opts, req_opts, timeout)
	local c = assert(http.new(client_opts))
	local r, e = fetch_on(c, url, req_opts, timeout)
	c:close()
	return r, e
end

assert(socket.tls_available(), "tls module not found")
print "TLS MODULE OK"

-- 可选：PVZ_TLS_INSECURE=1 时，只有显式 insecure 才允许跳过校验
if arg[7] == "insecure" then
	local r, e = fetch(bad_tls .. "/echo", { tls_insecure = true })
	assert(r, e and (e.kind .. ": " .. tostring(e.message)) or "timeout")
	assert(r.status == 200)
	print "INSECURE ENV OK"
	os.exit(0)
end

-- 1. 正常 https（证书含 IP SAN）
local r, e = fetch(good .. "/echo", { tls_ca_file = ca })
assert(r, e and (e.kind .. ": " .. tostring(e.message)) or "timeout")
assert(r.status == 200, "https status " .. tostring(r.status))
assert(r.body:find('"method": "GET"', 1, true), r.body)
print "HTTPS OK"

-- 1a. 错误的信任锚：链本身有效，但 CA 不匹配
r, e = fetch(good .. "/echo", { tls_ca_file = bad_ca })
assert(not r and e and e.kind == "tls_verify", "untrusted CA accepted")
print "TLS UNTRUSTED CA OK"

-- 1b. 不显式传 ca_file，走 PVZ_TLS_CA 环境变量
r, e = fetch(good .. "/echo", {})
assert(r, e and (e.kind .. ": " .. tostring(e.message)) or "timeout")
assert(r.status == 200)
print "TLS ENV CA OK"

-- 1c. POST 64KB：覆盖 TLS 多 record 写 + HTTP 定长 body
local big = string.rep("x", 64 * 1024)
r, e = fetch_once(good .. "/echo", { tls_ca_file = ca }, { method = "POST", body = big })
assert(r, e and (e.kind .. ": " .. tostring(e.message)) or "timeout")
assert(r.status == 200)
assert(#r.body > #big, "large body not echoed")
print "HTTPS LARGE BODY OK"

-- 1d. keep-alive：两个请求应复用同一条 TLS 连接
local keep = assert(http.new { tls_ca_file = ca })
local r1, e1 = fetch_on(keep, good .. "/conn-id")
local r2, e2 = fetch_on(keep, good .. "/conn-id")
assert(r1 and r2, (e1 and e1.message or "") .. (e2 and e2.message or ""))
local id1, id2 = json.decode(r1.body).conn, json.decode(r2.body).conn
assert(id1 == id2, "keep-alive created a new TLS connection")
assert(keep:stats().idle_conns >= 1)
keep:close()
print "HTTPS KEEP-ALIVE OK"

-- 1f. 并发：多条 TLS 连接同时在途
local conc = assert(http.new { concurrency = 4, tls_ca_file = ca })
local done, failed = 0, 0
for i = 1, 6 do
	assert(conc:request {
		url = good .. "/echo",
		timeout = 5,
		on_done = function() done = done + 1 end,
		on_error = function() failed = failed + 1 end,
	})
end
local deadline = os.time() + 8
while done + failed < 6 and os.time() < deadline do
	conc:update()
	sleep()
end
conc:close()
assert(done == 6 and failed == 0, "concurrency done=" .. done .. " failed=" .. failed)
print "HTTPS CONCURRENCY OK"

-- 1e. chunked / close-delimited body 经 TLS 仍正确
r, e = fetch(good .. "/chunked", { tls_ca_file = ca })
assert(r and r.body == "hello-chunked", e and e.message or (r and r.body))
r, e = fetch(good .. "/close", { tls_ca_file = ca })
assert(r and r.body == "bye", e and e.message or (r and r.body))
print "HTTPS BODY FRAMING OK"

-- 2. https 内部重定向（保持 https）
r, e = fetch(good .. "/redirect", { tls_ca_file = ca })
assert(r, e and (e.kind .. ": " .. tostring(e.message)) or "timeout")
assert(r.status == 200, "redirect status " .. tostring(r.status))
assert(r.body:find("from=redirect", 1, true), r.body)
print "HTTPS REDIRECT OK"

-- 3. 拒绝 https -> http 降级：把 302 原样交给业务，不跟随
r, e = fetch(good .. "/redirect-downgrade", { tls_ca_file = ca })
assert(r, e and (e.kind .. ": " .. tostring(e.message)) or "timeout")
assert(r.status == 302, "downgrade status " .. tostring(r.status))
print "HTTPS DOWNGRADE BLOCK OK"

-- 4. 证书主机名不匹配：tls_verify 且不可重试
r, e = fetch(bad_tls .. "/echo", { tls_ca_file = ca })
assert(not r and e, "bad cert unexpectedly accepted")
assert(e.kind == "tls_verify", "bad cert kind " .. tostring(e.kind))
assert(e.retryable == false, "tls_verify must not be retryable")

-- 4b. 没有 PVZ_TLS_INSECURE=1 时，insecure 选项也不能绕过校验
r, e = fetch(bad_tls .. "/echo", { tls_insecure = true })
assert(not r and e and e.kind == "tls_verify", "insecure gate failed")
print "INSECURE GATE OK"
print "TLS VERIFY FAIL OK"

-- 4c. 反复失败不应泄漏句柄或让状态机卡住
for i = 1, 10 do
	local rr, ee = fetch(bad_tls .. "/echo", { tls_ca_file = ca, timeout = 2 })
	assert(not rr and ee and ee.kind == "tls_verify", "repeat verify " .. tostring(i))
end
collectgarbage("collect")
print "TLS REPEAT ERROR OK"

-- 5. 普通 http 不回归
r, e = fetch(plain .. "/echo")
assert(r, e and (e.kind .. ": " .. tostring(e.message)) or "timeout")
assert(r.status == 200)
print "HTTP REGRESSION OK"

-- 6. CA 路径错误
local good_port = tonumber(good:match(":(%d+)$"))
assert(good_port, "bad test url")
local s, serr = socket.connect("127.0.0.1", good_port, { tls = true, ca_file = "/no/such/ca.pem" })
assert(not s and serr and tostring(serr):find("CA"), tostring(serr))
local es, eserr = socket.connect("127.0.0.1", good_port, { tls = true, ca_file = ca, server_name = "" })
assert(not es and eserr and tostring(eserr):find("server_name"), tostring(eserr))
print "CA ERROR OK"

-- 6a. HTTP 层的 CA 配置错误：tls_config 且不重试
local hr, he = fetch(good .. "/echo", { tls_ca_file = "/no/such/ca.pem" })
assert(not hr and he and he.kind == "tls_config" and he.retryable == false,
	tostring(he and he.kind))
print "TLS CONFIG ERROR OK"

-- 6b. TLS 连到明文端口：按协议错误归类，而不是证书错误
local plain_port = tonumber(plain:match(":(%d+)$"))
assert(plain_port, "bad plain url")
r, e = fetch(("https://127.0.0.1:%d/echo"):format(plain_port), { tls_ca_file = ca }, 3)
assert(not r and e and e.kind == "tls_protocol", "wrong protocol kind " .. tostring(e and e.kind))
print "TLS PROTOCOL ERROR OK"

-- 7. wss 回显（32KB，覆盖 TLS 分片读写与 WS 扩展长度）
local c = assert(ws.new(wss .. "/echo", { ca_file = ca }))
local sent, got, werr
local payload = string.rep("w", 32 * 1024)
local expected = "echo:" .. payload
for _ = 1, 400 do
	c:update(0.05)
	local st = c:state_name()
	if st == "error" then
		werr = c:error_message()
		break
	end
	if st == "open" and not sent then
		assert(c:send(payload))
		sent = true
	end
	for _, m in ipairs(c:poll()) do
		got = m
	end
	if got then break end
	sleep()
end
c:close()
assert(not werr, "wss error: " .. tostring(werr))
assert(got == expected, "wss got " .. tostring(got and #got))
print "WSS OK"

-- 8. to-be-closed：TLS 句柄确定性释放

do
	local raw = assert(socket.connect("127.0.0.1", good_port, { tls = true, ca_file = ca }))
	local deadline = os.time() + 5
	while os.time() < deadline and raw:status() == "connecting" do
		sleep()
	end
	assert(raw:status() == "open", "tls handshake: " .. tostring(raw:status()))
	do
		local scoped <close> = raw
		assert(scoped == raw)
	end
	assert(raw:status() == "closed", "to-be-closed did not close")
end
print "TO-BE-CLOSED OK"

print "TLS ALL OK"
