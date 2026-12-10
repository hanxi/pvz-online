-- WebSocket 客户端自测：控制帧、分片、初始帧、异常握手、大包、背压。
-- 需要先启动：python3 tools/ws_echo_server.py 19527
package.path = "./?.lua;" .. package.path
package.cpath = "./build/lib/test/?.dylib;" .. package.cpath

local ws = require "src.net.websocket"

math.randomseed(os.time())

local port = tonumber(os.getenv("WS_TEST_PORT") or "19527")
local base = ("ws://127.0.0.1:%d"):format(port)
local failures = 0

local function check(name, ok, detail)
	if ok then
		print(("  ok    %s"):format(name))
	else
		failures = failures + 1
		print(("  FAIL  %s  %s"):format(name, detail or ""))
	end
end

local function sleep()
	os.execute "sleep 0.02"
end

-- 建立连接并推进到 stop(msgs, state) 为真；on_open 在首次 open 时调用一次。
local function run(path, opts, on_open, stop, timeout)
	local c, err = ws.new(base .. path, opts)
	if not c then
		return nil, nil, err
	end
	local msgs = {}
	local deadline = os.time() + (timeout or 5)
	while os.time() < deadline do
		c:update(0.05)
		local st = c:state_name()
		if st == "error" then
			return c, msgs, c:error_message()
		end
		if st == "open" and on_open then
			on_open(c)
			on_open = nil
		end
		for _, m in ipairs(c:poll()) do
			msgs[#msgs + 1] = m
		end
		if stop(msgs, st) then
			return c, msgs, nil
		end
		sleep()
	end
	return c, msgs, "timeout"
end

-- 1. 普通回显
do
	local c, msgs, err = run("/echo", nil, function(sock)
		assert(sock:send "hello")
	end, function(m) return #m > 0 end)
	check("echo 收到消息", c and msgs and msgs[1] == "echo:hello", err or tostring(msgs and msgs[1]))
	check("echo 状态 open/closed", c and (c:state_name() == "open" or c:state_name() == "closed"))
	if c then c:close() end
end

-- 2. 握手响应与首帧同包/紧邻：服务端在 101 后立刻发消息
do
	local c, msgs, err = run("/initial", nil, nil, function(m) return #m > 0 end)
	check("initial 首帧", c and msgs and msgs[1] == "initial", err or tostring(msgs and msgs[1]))
	if c then c:close() end
end

-- 3. 分片消息：text(fin=false) + continuation(fin=true)
do
	local c, msgs, err = run("/fragment", nil, nil, function(m) return #m > 0 end)
	check("fragment 重组", c and msgs and msgs[1] == "fragment", err or tostring(msgs and msgs[1]))
	if c then c:close() end
end

-- 3b. 超过 max_message 立即失败，不无限等 payload
do
	local c, _, err = run("/initial", { max_message = 3 }, nil, function(_, st)
		return st == "error"
	end)
	check("max_message 拒绝", c and tostring(err):find("too large", 1, true) ~= nil, tostring(err))
	if c then c:close() end
end

-- 3c. inbox 上限：应用层不 poll 时缓存超 max_message 即断线（不无界增长）
do
	local c = assert(ws.new(base .. "/burst", { max_message = 150 }))
	local deadline = os.time() + 5
	while os.time() < deadline and c:state_name() ~= "error" do
		c:update(0.05)
		sleep()
	end
	check("inbox 超限断线", c:state_name() == "error"
		and tostring(c:error_message()):find("inbox overflow", 1, true) ~= nil,
		tostring(c:error_message()))
	c:close()
end

-- 3d. 保留 opcode（0x3-0x7）按协议错误处理
do
	local c, _, err = run("/reserved", nil, nil, function(_, st)
		return st == "error"
	end)
	check("保留 opcode 拒绝", c and tostring(err):find("reserved opcode", 1, true) ~= nil, tostring(err))
	if c then c:close() end
end

-- 3e. 握手头超限：超过 64KB 立即失败，不无界缓存

do
	local c, _, err = run("/big-head", nil, nil, function(_, st)
		return st == "error"
	end)
	check("握手头超限", c and tostring(err):find("head too large", 1, true) ~= nil, tostring(err))
	if c then c:close() end
end

-- 3f. 101 但缺 Upgrade 头：拒绝冒充 WS 的服务端

do
	local c, _, err = run("/bad-upgrade", nil, nil, function(_, st)
		return st == "error"
	end)
	check("握手缺 Upgrade 拒绝", c and tostring(err):find("missing upgrade", 1, true) ~= nil, tostring(err))
	if c then c:close() end
end

-- 3g. 心跳超时：服务端不回 pong，3 个 interval 后断线（黑洞网络）

do
	local c = assert(ws.new(base .. "/silent", { ping_interval = 0.2 }))
	local deadline = os.time() + 5
	while os.time() < deadline and c:state_name() ~= "error" do
		c:update(0.05)
		sleep()
	end
	check("ping 超时断线", c:state_name() == "error"
		and tostring(c:error_message()):find("ping timeout", 1, true) ~= nil,
		tostring(c:error_message()))
	c:close()
end

-- 4. 服务端 ping：客户端自动 pong，服务端随后发 text
do
	local c, msgs, err = run("/ping", nil, nil, function(m) return #m > 0 end)
	check("ping 自动 pong", c and msgs and msgs[1] == "pong-ok", err or tostring(msgs and msgs[1]))
	if c then c:close() end
end

-- 5. 服务端主动 close
do
	local c, msgs, err = run("/close", nil, nil, function(_, st)
		return st == "closed"
	end)
	check("服务端 close", c and c:state_name() == "closed", err or (c and c:state_name()))
	if c then c:close() end
end

-- 6. 非 101 握手
do
	local c, msgs, err = run("/bad-handshake", nil, nil, function(_, st)
		return st == "error"
	end)
	check("坏握手进入 error", c and c:state_name() == "error", err)
	check("坏握手错误信息", err ~= nil and tostring(err):find("handshake", 1, true) ~= nil, tostring(err))
	if c then c:close() end
end

-- 7. open 前 send：明确拒绝，避免把数据帧排到握手请求之前

do
	local c = assert(ws.new(base .. "/echo"))
	local ok, err = c:send "early"
	check("open 前 send 拒绝", ok == nil and err == "connecting", tostring(err))
	c:close()
end

-- 8. 64KB 大包
do
	local big = string.rep("x", 64 * 1024)
	local c, msgs, err = run("/echo", nil, function(sock)
		assert(sock:send(big))
	end, function(m) return #m > 0 end, 8)
	check("64KB echo", c and msgs and msgs[1] == "echo:" .. big, err or tostring(msgs and msgs[1] and #msgs[1]))
	if c then c:close() end
end

-- 9. outbox 上限：超限失败而不是无界增长
do
	local c = assert(ws.new(base .. "/echo"))
	local deadline = os.time() + 5
	while c:state_name() == "connecting" or c:state_name() == "handshaking" do
		if os.time() > deadline then break end
		c:update(0.05)
		sleep()
	end
	local ok, err = c:send(string.rep("x", 300 * 1024))
	check("outbox 超限拒绝", ok == nil and tostring(err):find("outbox", 1, true) ~= nil, tostring(err))
	if c then c:close(); c:close() end
	check("close 幂等", c:state_name() == "closed", c:state_name())
end

-- 10. 通用 Client：open 状态、文本分发、open 前 send 拒绝

do
	local client_mod = require "src.net.client"
	local bad_ws, bad_ws_err = ws.new(base .. "/echo", "bad")
	check("拒绝非法 WS opts", bad_ws == nil and bad_ws_err == "opts must be a table", tostring(bad_ws_err))
	local bad_client, bad_client_err = client_mod.new(base, "bad")
	check("拒绝非法 Client opts", bad_client == nil and bad_client_err == "opts must be a table", tostring(bad_client_err))
	local state, got
	local c = client_mod.new(base .. "/echo", {
		on_state = function(s) state = s end,
		on_message = function(m) got = m end,
	})
	local early_ok, early_err = c:send "early"
	check("Client open 前 send 拒绝", early_ok == nil and early_err == "connecting", tostring(early_err))
	local deadline = os.time() + 5
	while os.time() < deadline and c:state_name() ~= "open" do
		c:update(0.05)
		sleep()
	end
	check("Client 进入 open", c:state_name() == "open" and state == "open", c:state_name())
	local type_ok, type_err = c.conn:send(123)
	check("拒绝非字符串消息", type_ok == nil and type_err == "text must be a string", tostring(type_err))
	assert(c:send "ping")
	deadline = os.time() + 5
	while os.time() < deadline and not got do
		c:update(0.05)
		sleep()
	end
	check("Client 文本分发", got == "echo:ping", tostring(got))
	c:close()
end

-- 11. 通用 Client：服务端 JSON 自动 decode

do
	local client_mod = require "src.net.client"
	local got
	local c = client_mod.new(base .. "/json", {
		on_message = function(m) got = m end,
	})
	local deadline = os.time() + 5
	while os.time() < deadline and c:state_name() ~= "open" do
		c:update(0.05)
		sleep()
	end
	assert(c:send "go")
	deadline = os.time() + 5
	while os.time() < deadline and not got do
		c:update(0.05)
		sleep()
	end
	check("Client JSON 分发", type(got) == "table" and got.ok == true, tostring(got))
	c:close()

	local bad = assert(client_mod.new("not-a-url", { retry_interval = 1 }))
	check("Client 坏 URL 进入 error", bad:state_name() == "error", bad:state_name())
	bad:update(0.1)
	check("Client 重连退避", bad.retry_at > bad.now, tostring(bad.retry_at))
	bad:close()
end

-- 12. 传输层支持 to-be-closed：local sock <close> = socket.connect(...)

do
	local socket = require "src.net.socket"
	if socket.available() then
		local s
		do
			local scoped <close> = assert(socket.connect("127.0.0.1", port))
			s = scoped
		end
		check("to-be-closed 关闭连接", s:status() == "closed", s:status())
	end
end

print ""
if failures > 0 then
	print(("FAILED: %d"):format(failures))
	os.exit(1)
end
print "WS OK"
