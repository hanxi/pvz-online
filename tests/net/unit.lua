-- HTTP 纯函数单测：url 解析 / 请求拼装 / 响应增量解析。不启 socket。
-- 用法：lua tests/net/unit.lua
package.path = "./?.lua;" .. package.path

local url = require "src.net.url"
local msg = require "src.net.http_msg"

local failures = 0
local function check(name, ok, detail)
	if ok then
		print(("  ok    %s"):format(name))
	else
		failures = failures + 1
		print(("  FAIL  %s  %s"):format(name, detail or ""))
	end
end

local function eq(name, got, want)
	check(name, got == want, ("got %s, want %s"):format(tostring(got), tostring(want)))
end

-- url.parse
do
	local u = assert(url.parse("http://example.com"))
	eq("url 默认端口", u.port, 80)
	eq("url 默认路径", u.path, "/")
	eq("url Host 头省略默认端口", u.host_header, "example.com")
	eq("url origin 带端口", u.origin, "http://example.com:80")

	u = assert(url.parse("https://h:8443/a/b?x=1#frag"))
	eq("url 显式端口", u.port, 8443)
	eq("url query", u.query, "x=1")
	eq("url Host 头带端口", u.host_header, "h:8443")

	u = assert(url.parse("ws://[::1]:9527/x"))
	eq("url IPv6 host", u.host, "::1")
	eq("url IPv6 Host 头", u.host_header, "[::1]:9527")

	u = assert(url.parse("wss://h/x"))
	eq("url wss 默认端口", u.port, 443)

	eq("url 无路径但有 query", assert(url.parse("http://h?x=1")).path, "/")
	check("url 拒绝未知 scheme", not url.parse("ftp://h"))
	check("url 拒绝缺 host", not url.parse("http://"))
	check("url 拒绝 userinfo", not url.parse("http://u:p@h/"))
	check("url 拒绝坏端口", not url.parse("http://h:99999/"))
	check("url 拒绝空白", not url.parse("http://h/a b"))
	check("url 拒绝 CRLF", not url.parse("http://h/a\r\nX: y"))
end

-- url.resolve
do
	local base = assert(url.parse("http://h/a/b/c?x=1"))
	eq("resolve 绝对路径", url.resolve(base, "/d"), "http://h/d")
	eq("resolve 相对路径", url.resolve(base, "d"), "http://h/a/b/d")
	eq("resolve 上级目录", url.resolve(base, "../d"), "http://h/a/d")
	eq("resolve 只换 query", url.resolve(base, "?y=2"), "http://h/a/b/c?y=2")
	eq("resolve 协议相对", url.resolve(base, "//o:8080/p"), "http://o:8080/p")
	eq("resolve 绝对 URL", url.resolve(base, "https://x/y"), "https://x/y")
	eq("resolve 目录尾斜杠", url.resolve("http://h/a/b/", "c"), "http://h/a/b/c")
end

-- 请求拼装
do
	local u = assert(url.parse("http://h:8080/x?y=1"))
	local s = assert(msg.build_request {
		method = "GET",
		url = u,
		headers = {},
		keep_alive = true,
	})
	check("request 行带 query", s:find("^GET /x%?y=1 HTTP/1%.1\r\n") ~= nil, s)
	check("request Host", s:find("\r\nHost: h:8080\r\n", 1, true) ~= nil)
	check("request 默认 keep-alive", s:find("\r\nConnection: keep-alive\r\n", 1, true) ~= nil)
	check("request 无 body 不带 CL", s:find("Content%-Length") == nil)
	check("request 头结束空行", s:sub(-4) == "\r\n\r\n")

	s = assert(msg.build_request {
		method = "POST",
		url = u,
		headers = { ["content-type"] = "application/json" },
		body = "abc",
		keep_alive = false,
	})
	check("request POST 带 CL", s:find("\r\nContent%-Length: 3\r\n") ~= nil)
	check("request 自定义头规范化", s:find("\r\nContent%-Type: application/json\r\n") ~= nil)
	check("request Connection: close", s:find("\r\nConnection: close\r\n", 1, true) ~= nil)
	check("request body 附着", s:sub(-3) == "abc")

	local _, err = msg.build_request {
		method = "GET",
		url = u,
		headers = { host = "evil" },
	}
	check("request 拒绝托管头", err ~= nil and err:find("managed header") ~= nil, err)

	_, err = msg.build_request {
		method = "GET",
		url = u,
		headers = { ["x-test"] = "a\r\nInjected: 1" },
	}
	check("request 拒绝头注入", err ~= nil and err:find("bad header value") ~= nil, err)

	_, err = msg.build_request {
		method = "GET",
		url = u,
		headers = { ["bad name"] = "x" },
	}
	check("request 拒绝非法头名", err ~= nil and err:find("bad header name") ~= nil, err)

	_, err = msg.build_request {
		method = "GET",
		url = u,
		headers = { ["x-test"] = "a\0b" },
	}
	check("request 拒绝头里的控制字符", err ~= nil and err:find("bad header value") ~= nil, err)

	eq("canonical 头名", msg.canonical("content-type"), "Content-Type")
end

-- 响应解析：Content-Length、重复头、set-cookie
do
	local p = msg.new_parser { method = "GET" }
	check("parser 头部不完整", p:feed("HTTP/1.1 200 OK\r\nContent-Le") == nil)
	local resp = assert(p:feed("ngth: 5\r\nX-A: 1\r\nX-A: 2\r\nSet-Cookie: a=1\r\nSet-Cookie: b=2\r\n\r\nhello"))
	eq("parser 状态码", resp.status, 200)
	eq("parser body", resp.body, "hello")
	eq("parser 重复头合并", resp.headers["x-a"], "1, 2")
	check("parser set-cookie 数组", type(resp.headers["set-cookie"]) == "table" and #resp.headers["set-cookie"] == 2)
	eq("parser keep-alive", resp.keep_alive, true)
end

-- 响应解析：chunked + extension + trailer，逐字节喂
do
	local raw = table.concat({
		"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n",
		"6;ext=1\r\nhello-\r\n",
		"7\r\nchunked\r\n",
		"0\r\nX-Trailer: yes\r\n\r\n",
	})
	local p = msg.new_parser { method = "GET" }
	local resp
	for i = 1, #raw do
		local r, err = p:feed(raw:sub(i, i))
		if err then
			check("parser chunked 逐字节", false, err)
			break
		end
		if r then
			resp = r
			break
		end
	end
	check("parser chunked 逐字节", resp ~= nil)
	if resp then
		eq("parser chunked body", resp.body, "hello-chunked")
	end
end

-- 无 body / 中间响应 / close-delimited / 错误输入
do
	local p = msg.new_parser { method = "GET" }
	local resp = assert(p:feed("HTTP/1.1 204 No Content\r\n\r\n"))
	eq("parser 204 无 body", resp.body, "")
	check("parser 204 keep-alive", resp.keep_alive)

	p = msg.new_parser { method = "HEAD" }
	resp = assert(p:feed("HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\n"))
	eq("parser HEAD 忽略 CL", resp.body, "")

	p = msg.new_parser { method = "GET" }
	resp = assert(p:feed("HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"))
	eq("parser 丢弃 1xx", resp.status, 200)
	eq("parser 1xx 后 body", resp.body, "ok")

	p = msg.new_parser { method = "GET" }
	check("parser close-delimited 未结束", p:feed("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\npartial") == nil)
	resp = assert(p:finish())
	eq("parser close-delimited body", resp.body, "partial")
	eq("parser close keep-alive=false", resp.keep_alive, false)

	p = msg.new_parser { method = "GET" }
	local _, err = p:feed("HTTP/1.1 200 OK\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\n")
	check("parser 冲突 CL 报错", err ~= nil, err)

	p = msg.new_parser { method = "GET" }
	_, err = p:feed("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\nextra")
	check("parser 报尾随数据", err ~= nil, err)

	p = msg.new_parser { method = "GET" }
	_, err = p:feed("NOT HTTP\r\n\r\n")
	check("parser 坏状态行", err ~= nil, err)

	p = msg.new_parser { method = "GET", max_body = 3 }
	local r1, e1 = p:feed("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nab")
	check("parser body 超限", r1 == nil and e1 ~= nil, e1)

	p = msg.new_parser { method = "GET", max_head = 16 }
	local r2, e2 = p:feed("HTTP/1.1 200 OK\r\nX-Long: 1234567890")
	check("parser 头超限", r2 == nil and e2 ~= nil, e2)
end

print("")
if failures > 0 then
	print(("FAILED: %d"):format(failures))
	os.exit(1)
end
print "HTTP UNIT OK"
