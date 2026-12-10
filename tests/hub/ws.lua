-- 调试 hub 的假游戏端：连 hub，发 hello/state，收 cmd 并 ack。
-- 支持 slow（1s 后 ack）/ fail（ack ok=false）/ quit（ack 后退出并打印命令数）。
-- 由 tests/hub/test_http.py 启动；也可手动：lua tests/hub/ws.lua 9527
package.path = "./?.lua;" .. package.path
package.cpath = "./build/lib/test/?.dylib;" .. package.cpath

local Client = require "src.net.client"

math.randomseed(os.time())

local port = tonumber(arg[1] or os.getenv("HUB_PORT") or "9527")
local sent, count = false, 0

local c
local function ack(msg, ok)
	assert(c:send { t = "ack", id = msg.id, ok = ok })
end

c = assert(Client.new(("ws://127.0.0.1:%d"):format(port), {
	ping_interval = 10,
	on_open = function()
		assert(c:send { t = "hello", game = "pvz", v = 1, scene = "hub-test" })
		assert(c:send { t = "state", marker = "lua", time = 0, sun = 0 })
		sent = true
	end,
	on_message = function(msg)
		if type(msg) ~= "table" or msg.t ~= "cmd" then
			return
		end
		count = count + 1
		if msg.k == "slow" then
			os.execute "sleep 1"
			ack(msg, true)
		elseif msg.k == "fail" then
			ack(msg, false)
		elseif msg.k == "quit" then
			ack(msg, true)
			c:close()
			print(("WS CMDS %d"):format(count))
			os.exit(0)
		else
			ack(msg, true)
		end
	end,
}))

local idle = 0
for _ = 1, 600 do
	c:update(0.05)
	if c:state_name() == "error" then
		c:close()
		print "WS CONNECT FAIL"
		os.exit(1)
	end
	if sent then
		idle = idle + 0.05
		if idle > 25 then
			break
		end
	end
	os.execute "sleep 0.05"
end

c:close()
print(("WS TIMEOUT cmds=%d"):format(count))
os.exit(2)
