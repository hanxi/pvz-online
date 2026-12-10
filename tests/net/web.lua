-- Web 桥 Lua 适配层单测：用假 netjs 模块验证 webws / webhttp 的状态机。
-- 用法：lua tests/net/web.lua
package.path = "./?.lua;" .. package.path

local failures = 0
local function check(name, ok, detail)
	if ok then
		print(("  ok    %s"):format(name))
	else
		failures = failures + 1
		print(("  FAIL  %s  %s"):format(name, detail or ""))
	end
end

-- ---- 假 netjs ----
local stub = { ws = {}, http = {}, next = 0, http_new_calls = {}, cancelled = {} }
local function alloc(t)
	stub.next = stub.next + 1
	t.id = stub.next
	return stub.next
end

function stub.ws_new(url)
	local id = alloc {}
	stub.ws[id] = { url = url, state = "connecting", err = nil, inbox = {}, sent = {} }
	return id
end
local function ws(id) return stub.ws[id] end
function stub.ws_state(id) return ws(id).state end
function stub.ws_error(id) return ws(id).err end
function stub.ws_send(id, text)
	local e = ws(id)
	if e.state ~= "open" then return false end
	e.sent[#e.sent + 1] = text
	return true
end
function stub.ws_poll(id) return table.remove(ws(id).inbox, 1) end
function stub.ws_close(id)
	local e = ws(id)
	e.state = "closed"
	e.closed = true
end

function stub.http_new(method, url, headers_json, body)
	local id = alloc {}
	stub.http[id] = {
		id = id,
		method = method, url = url, headers_json = headers_json, body = body,
		state = "pending", status = 0, headers = "{}", text = "", err = nil,
	}
	stub.http_new_calls[#stub.http_new_calls + 1] = id
	return id
end
local function http(id) return stub.http[id] end
function stub.http_state(id) return http(id).state end
function stub.http_status(id) return http(id).status end
function stub.http_headers(id) return http(id).headers end
function stub.http_body(id) return http(id).text end
function stub.http_error(id) return http(id).err end
function stub.http_cancel(id) stub.cancelled[id] = true end
function stub.http_free(id) stub.http[id] = nil end

package.loaded["soluna.netjs"] = stub

local webws = require "src.net.webws"
local webhttp = require "src.net.webhttp"
local json = require "3rd.jsonlua.json"

-- ---- webws ----
do
	local c = assert(webws.new("ws://hub:9527"))
	check("ws 初始 connecting", c:state_name() == "connecting")
	local e = ws(c.id)
	e.state = "open"
	e.inbox[#e.inbox + 1] = '{"t":"cmd"}'
	c:update(0.016)
	check("ws 状态刷新", c:state_name() == "open")
	local msgs = c:poll()
	check("ws 取消息", #msgs == 1 and msgs[1] == '{"t":"cmd"}')
	check("ws 发送", c:send("hello") == true and e.sent[1] == "hello")
	e.state = "error"
	e.err = "boom"
	c:update(0.016)
	check("ws 错误透传", c:state_name() == "error" and c:error_message() == "boom")
	check("ws 终态释放句柄", e.closed == true)
	c:close()
	check("ws 关闭", c:state_name() == "closed")
end

do
	local c = assert(webws.new("ws://hub/last"))
	local e = ws(c.id)
	e.state = "open"
	c:update(0.016)
	e.inbox[#e.inbox + 1] = '{"t":"bye"}'
	e.state = "closed"
	e.err = "closed 1001"
	c:update(0.016) -- 终态：先取完浏览器已投递的消息，再释放句柄
	local msgs = c:poll()
	check("ws 终态保留最后一帧", #msgs == 1 and msgs[1] == '{"t":"bye"}')
	check("ws 终态错误保留", c:error_message() == "closed 1001")
	check("ws 终态后 poll 为空", #c:poll() == 0)
	check("ws 终态发送拒绝", select(2, c:send("x")) == "closed")
end

do
	local c = assert(webws.new("ws://hub/early"))
	check("ws 未 open 发送拒绝", select(2, c:send("x")) == "connecting")
	c:close()
end

-- ---- webhttp ----
local clock = 100
local function now() return clock end

local function new_client(opts)
	opts = opts or {}
	opts.now = now
	stub.http_new_calls = {}
	return assert(webhttp.new(opts))
end

do
	local c = new_client()
	local got
	local id = assert(c:request {
		method = "POST", url = "https://h/v1", headers = { ["X-Test"] = "1" }, body = "body",
		on_done = function(resp) got = resp end,
	})
	check("http 入队", id == 1 and #c.queue == 1)
	c:update()
	check("http 启动", #stub.http_new_calls == 1 and #c.queue == 0)
	local h = http(stub.http_new_calls[1])
	check("http 请求体透传", h.method == "POST" and h.url == "https://h/v1" and h.body == "body")
	check("http 请求头 JSON", json.decode(h.headers_json)["X-Test"] == "1")
	h.state, h.status, h.text = "ok", 201, '{"ok":true}'
	h.headers = '{"content-type":"application/json"}'
	c:update()
	check("http 完成回调", got and got.status == 201 and got.ok == true and got.body == '{"ok":true}')
	check("http 响应头解码", got.headers["content-type"] == "application/json")
	check("http 统计", c:stats().completed == 1 and c:stats().bytes == 11)
end

do
	local c = new_client { concurrency = 1 }
	local order = {}
	assert(c:request { url = "https://h/1", on_done = function() order[#order + 1] = 1 end })
	assert(c:request { url = "https://h/2", on_done = function() order[#order + 1] = 2 end })
	c:update()
	check("并发上限", #stub.http_new_calls == 1 and c:stats().queued == 1)
	local first = http(stub.http_new_calls[1])
	first.state, first.status, first.text = "ok", 200, ""
	c:update()
	check("队列递补", #stub.http_new_calls == 2 and c:stats().queued == 0)
	local second = http(stub.http_new_calls[2])
	second.state, second.status, second.text = "ok", 200, ""
	c:update()
	check("回调顺序", order[1] == 1 and order[2] == 2)
end

do
	local c = new_client { timeout = 5 }
	local err
	assert(c:request { url = "https://h/slow", timeout = 5, on_error = function(e) err = e end })
	c:update()
	local h = http(stub.http_new_calls[1])
	clock = clock + 6
	c:update()
	check("超时取消", err and err.kind == "timeout" and stub.cancelled[h.id] == true)
end

do
	local c = new_client()
	local err
	local id = assert(c:request { url = "https://h/x", on_error = function(e) err = e end })
	c:cancel(id)
	c:update()
	check("取消排队请求", err and err.kind == "aborted" and c:stats().aborted == 1)
end

do
	local c = new_client()
	assert(c:request { url = "https://h/noheaders" })
	c:update()
	local h = http(stub.http_new_calls[1])
	check("空请求头编码为 {}", h.headers_json == "{}", tostring(h.headers_json))
end

do
	local c = new_client()
	local err
	assert(c:request { url = "https://h/x", on_error = function(e) err = e end })
	c:update()
	local h = http(stub.http_new_calls[1])
	h.state, h.err = "error", "network down"
	c:update()
	check("网络错误", err and err.kind == "network" and err.message == "network down")
end

do
	local c = new_client()
	check("web 允许 https", c:request { url = "https://h/x" } == 1)
	check("拒绝 ftp", select(2, c:request { url = "ftp://h/x" }) == "unsupported scheme: ftp")
	check("拒绝托管头", select(2, c:request { url = "https://h/x", headers = { host = "x" } }) == "managed header: host")
	check("拒绝坏方法", select(2, c:request { method = "get x", url = "https://h/x" }) == "bad method: GET X")
	check("拒绝非表 spec", select(2, c:request("https://h/x")) == "spec must be a table")
	check("拒绝非法 timeout",
		select(2, c:request { url = "https://h/x", timeout = "x" }) == "timeout must be a positive number")
	c:close()
	check("close 后拒绝", select(2, c:request { url = "https://h/x" }) == "closed")
end

check("拒绝非表 opts", select(2, webhttp.new("boom")) == "opts must be a table")

print("")
if failures > 0 then
	print(("FAILED: %d"):format(failures))
	os.exit(1)
end
print "WEB OK"
