-- 入口的启动兜底（纯 Lua）。
-- 回归点：src/main.lua 是 ltask 的 start 服务，抛错会让它整个退出；wasm 侧
-- 主线程随后卡在每帧握手上 → 浏览器整页无响应，连 F5 都卸载不掉旧文档，只能开新
-- 标签页。这里锁三件事：启动期出错不抛且仍返回 frame/cleanup/event；运行期每帧/
-- 每次输入的报错被 src/boot/guard.lua 就地兜住（帧循环不中断）。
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

-- 引擎与项目模块都换成替身：这里只验 main.lua 自己的流程与兜底
package.loaded["soluna"] = {
	set_window_title = function() end,
}
package.loaded["src.ui.text"] = {
	init = function() end,
}
package.loaded["src.view.sprites"] = {
	load = function() end,
	load_boot = function() end,
}
package.loaded["src.audio.audio"] = {
	init = function() end,
}
package.loaded["src.boot.assets"] = {
	enabled = false,
	stream = function() return false end,
}

local SWITCHED
local FRAME_ERROR, INPUT_ERROR
package.loaded["src.app"] = {
	new = function()
		return {
			switch = function(_, name) SWITCHED = name end,
			callbacks = function()
				return {
					frame = function()
						if FRAME_ERROR then
							error(FRAME_ERROR, 0)
						end
					end,
					cleanup = function() end,
					event = function() end,
					key = function()
						if INPUT_ERROR then
							error(INPUT_ERROR, 0)
						end
					end,
				}
			end,
		}
	end,
}

-- fonts.load 决定这一轮是正常启动还是「启动期报错」
local FONTS_ERROR
package.loaded["src.boot.fonts"] = {
	load = function()
		if FONTS_ERROR then
			error(FONTS_ERROR, 0)
		end
		return { cobj = {}, ids = {} }
	end,
}

local function capture(fn)
	-- 报错日志用 print 输出，抓出来既避免刷屏也能断言
	local LOG = {}
	local real_print = print
	_G.print = function(...)
		local parts = {}
		for i = 1, select("#", ...) do
			parts[i] = tostring(select(i, ...))
		end
		LOG[#LOG + 1] = table.concat(parts, "\t")
	end
	local results = table.pack(pcall(fn))
	_G.print = real_print
	return results, LOG
end

local function run_boot(args)
	local results, LOG = capture(function()
		return assert(loadfile("src/main.lua"))(args or {})
	end)
	return results[1], results[2], LOG
end

-- 1) 正常启动：返回 app 的 callbacks
do
	FONTS_ERROR = nil
	SWITCHED = nil
	local ok, cb, LOG = run_boot({ width = 1920, height = 1080 })
	check("正常启动返回 callbacks", ok and type(cb) == "table" and type(cb.frame) == "function",
		tostring(cb))
	check("进入默认场景", SWITCHED == "main_menu", tostring(SWITCHED))
	check("正常启动不打 [BOOT]", not table.concat(LOG, "\n"):find("%[BOOT%]"),
		table.concat(LOG, "\n"))
end

-- 2) 启动期报错：不抛、仍返回引擎要求的三个回调，且日志带 [BOOT]
do
	FONTS_ERROR = "fonts.load 挂了"
	local ok, cb, LOG = run_boot({ width = 1920, height = 1080 })
	check("启动报错不向上抛", ok, tostring(cb))
	check("报错仍返回 frame/cleanup/event", type(cb) == "table"
		and type(cb.frame) == "function"
		and type(cb.cleanup) == "function"
		and type(cb.event) == "function",
		tostring(cb and cb.frame))
	local text = table.concat(LOG, "\n")
	check("[BOOT] 日志带原始错误", text:find("%[BOOT%]") ~= nil and text:find("fonts.load 挂了", 1, true) ~= nil,
		text)
	-- 帧回调要能安全空转：引擎每帧都调它，抛错等于又走回「服务退出」
	local frame_ok = pcall(cb.frame)
	check("空转帧回调不抛错", frame_ok)
	FONTS_ERROR = nil
end

-- 3) 运行期报错：帧/输入回调的错就地兜住，帧循环活着（否则 soluna 的 render_frame
-- 会 app.frame = skip + error(err)，start 服务退出 → 整页卡死、F5 失效）
do
	FONTS_ERROR = nil
	FRAME_ERROR = "draw 挂了"
	local ok, cb = run_boot({ width = 1920, height = 1080 })
	check("运行期报错不影响启动", ok, tostring(cb))
	check("回调仍是函数表", type(cb) == "table"
		and type(cb.frame) == "function"
		and type(cb.key) == "function", tostring(cb and cb.frame))

	local results, FLOG = capture(cb.frame)
	check("帧回调报错不向上抛", results[1] == true, tostring(results[2]))
	local text = table.concat(FLOG, "\n")
	check("[FRAME-ERR] 日志带原始错误", text:find("%[FRAME%-ERR%]") ~= nil and text:find("draw 挂了", 1, true) ~= nil,
		text)
	check("日志带堆栈", text:find("stack traceback", 1, true) ~= nil, text)

	-- 错误状态下会每帧重抛：连打 10 次只报前 3 次（限流），但每次都不抛
	require("src.boot.guard").reset()
	local thr_results, thr_log = capture(function()
		for _ = 1, 10 do
			cb.frame()
		end
	end)
	check("连续报错不抛且限流到 3 条", thr_results[1] == true and #thr_log == 3,
		("抛=%s 日志 %d 条"):format(tostring(thr_results[1]), #thr_log))

	-- 输入回调同样兜：点击里抛错不能把服务打死
	INPUT_ERROR = "click 挂了"
	local in_results, ILOG = capture(function() return cb.key(65, true) end)
	check("输入回调报错不向上抛", in_results[1] == true, tostring(in_results[2]))
	local itext = table.concat(ILOG, "\n")
	check("[INPUT-ERR] 日志带原始错误", itext:find("%[INPUT%-ERR%]") ~= nil and itext:find("click 挂了", 1, true) ~= nil,
		itext)

	FRAME_ERROR = nil
	INPUT_ERROR = nil
end

if failures > 0 then
	print(("%d 项失败"):format(failures))
	os.exit(1)
end
print("BOOT OK")
