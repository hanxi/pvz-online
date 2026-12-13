-- 引擎回调的运行期兜底。
--
-- 为什么启动兜底（src/main.lua 的 xpcall）不够：soluna 的 src/service/start.lua 在
-- render_frame 里 xpcall 帧回调，失败时 app.frame = skip 再把错误 error(err) 抛出去；
-- S.external 分发鼠标/键盘事件则完全没有 pcall。任何一次运行期 Lua 报错都会让 ltask
-- 的 start 服务退出，wasm 主线程随后卡在每帧握手上 —— 整页无响应、F5 卸载不掉旧文档，
-- 只能开新标签页重来。
--
-- 这里把 app 交出去的每个回调包一层 xpcall：错误就地转成一条日志（带堆栈），这一帧
-- 或这次输入直接跳过，帧循环继续跑。页面保持可响应，改完按 F5 就能重来。
--
-- 日志限流：场景在错误状态下会每帧重抛（60 次/秒），不夹一层会把浏览器控制台拖死。
-- 同一个错误先打 3 次（够看堆栈），之后每 EVERY 次再报一次（约 5 秒一条）；堆栈只在
-- 真要打印时才拼，错误循环里每帧拼一次 traceback 在 wasm 上很贵。
local M = {}

local LIMIT = 3
local EVERY = 300
-- 错误消息里可能带表地址之类的变量，计数表要有上限，否则长跑会无界增长
local MAX_KEYS = 200

M.counts = {}
M.keys = 0

-- 清空限流计数（测试用：同一个错误在用例之间要能重新计次）
function M.reset()
	M.counts = {}
	M.keys = 0
end

local function count_of(msg)
	local n = M.counts[msg]
	if n then
		n = n + 1
	else
		if M.keys >= MAX_KEYS then
			-- 重置只让限流从第 1 次重新算，不影响正确性
			M.counts = {}
			M.keys = 0
		end
		M.keys = M.keys + 1
		n = 1
	end
	M.counts[msg] = n
	return n
end

-- 前缀给站点壳用：platform/web/src/main.ts 把 [FRAME-ERR]/[INPUT-ERR] 显示到底部错误条，
-- 不开 DevTools 也能看到「游戏出错了、按 F5 重来」。
-- 用独立的 -ERR 命名空间，别占 [FRAME]：src/app.lua 的 PVZ_FRAME_TRACE 逐帧打点
-- 也是这个前缀，站点壳会把它当成运行期错误刷屏。
-- 另外 Lua 的 print 会被 ltask 日志服务加 [时间][级别] 前缀，站点壳必须按行内标记定位。
-- 直接当 xpcall 的 msg handler 用：返回原始错误，打印在这里发生。
local function report(kind, err)
	local msg = tostring(err)
	local n = count_of(msg)
	if n <= LIMIT or n % EVERY == 0 then
		local line = ("[%s] %s"):format(kind, msg)
		if n > LIMIT then
			line = line .. ("\n[%s] 同一错误已重复 %d 次"):format(kind, n)
		end
		local tb = debug and debug.traceback("", 2)
		-- traceback 本身以换行开头，直接拼就不用再造一个分隔符
		print(tb and (line .. tb) or line)
	end
	return err
end

function M.wrap(kind, fn)
	local handler = function(err)
		return report(kind, err)
	end
	return function(...)
		local result = table.pack(xpcall(fn, handler, ...))
		if not result[1] then
			-- 错误已经由 handler 打过日志，这里只吞掉，让引擎的帧循环继续
			return
		end
		return table.unpack(result, 2, result.n)
	end
end

local function kind_of(key)
	if key == "frame" then
		return "FRAME-ERR"
	elseif key == "cleanup" then
		return "QUIT-ERR"
	end
	return "INPUT-ERR"
end

-- 只包函数值，键名原样保留：引擎按 frame / cleanup / event 这些名字取回调，
-- 以及 src/service/start.lua 按白名单匹配 mouse_/touch_/key 等事件名。
function M.callbacks(cb)
	local out = {}
	for key, value in pairs(cb) do
		out[key] = type(value) == "function" and M.wrap(kind_of(key), value) or value
	end
	return out
end

return M
