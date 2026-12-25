-- 平台相关动作：退出游戏与外链。两端语义不一样。
--
-- 退出：
--   native  直接关窗口（soluna.app().quit()），进程结束；
--   wasm    浏览器不允许脚本关闭「不是自己打开的」标签页，能做的只有尝试
--           window.close()。所以这里停掉 BGM、打一个 [QUIT] 标记，由
--           platform/web/src/main.ts 先试关页面；关不掉就切到「已退出」结束页，
--           让玩家自己关标签页——而不是把游戏留在那里假装退了。
--
-- 场景不要直接 require("soluna.app").quit()：那把 Web 端做成「画面定格、只能刷新」。
local M = {}

local ok_soluna, soluna = pcall(require, "soluna")
M.platform = (ok_soluna and type(soluna) == "table") and soluna.platform or nil

function M.is_web()
	return M.platform == "wasm"
end

-- 布局与系统方向分离；Web 通过日志桥请求，Android 复用上游 URL 分发。
function M.display_mode(mode)
	if mode ~= "landscape" and mode ~= "portrait" then return false end
	if M.is_web() then
		print("[DISPLAY-MODE] " .. mode)
	elseif M.platform == "android" then
		return M.open_url("pvz-display://" .. mode)
	end
	return true
end

-- 发出退出动作。返回值只表示「动作已发出」，不保证浏览器真的关掉了页面。
function M.quit()
	if M.is_web() then
		-- 浏览器不允许关闭用户自己打开的标签页：关不掉时站点壳会切到「已退出」结束页，
		-- 但游戏帧循环还在跑，BGM 继续响就太怪了，先停音乐。
		-- 只做不阻塞的调用（voice.stop 是 C 侧），输入回调里不能让出。
		local ok_audio, audio = pcall(require, "src.audio.audio")
		if ok_audio and audio.stop_music then
			audio.stop_music()
		end
		print("[QUIT] 请求关闭页面")
		return true
	end
	require("soluna.app").quit()
	return true
end

-- 光标：悬停在可点的文字（设置页的外链）上切手型，传 nil 回默认箭头。
-- 必须走 soluna.set_mouse_cursor：它把动作投进 app 消息队列，由主线程调
-- sapp_set_mouse_cursor。soluna.app.set_mouse_cursor 是引擎的 C 入口，在 wasm 的
-- worker 线程上碰不到主线程的 DOM（CSS cursor 静默不生效），native 上也是跨线程
-- 写 sokol 状态。鼠标每动一次都会调到这里，所以记住上一次的值，只在变化时真投递。
local cursor
function M.set_cursor(name)
	if cursor == name then
		return
	end
	if not (ok_soluna and type(soluna) == "table" and type(soluna.set_mouse_cursor) == "function") then
		return
	end
	if pcall(soluna.set_mouse_cursor, name) then
		cursor = name
	end
end

-- 打开外部链接（设置页的源码 / 引擎仓库）：native fork 系统浏览器（macOS open /
-- Linux xdg-open），wasm 交给 window.open，两端都由引擎的 soluna.url 封装。
-- 场景里不要自己 os.execute("xdg-open ...")：那是同步等待子进程，会把 60Hz 帧循环
-- 和输入回调一起卡住；Web 上更是根本没有 shell。
-- 返回值只表示「已交给系统」，不保证浏览器真的弹出了窗口（弹窗拦截会静默失败，
-- 所以同时把地址打进日志，控制台里能拿到原文手动打开）。
function M.open_url(link)
	if type(link) ~= "string" or link == "" then
		return false
	end
	print("[LINK] " .. link)
	local ok, url = pcall(require, "soluna.url")
	if not (ok and type(url) == "table" and url.open) then
		return false
	end
	-- native 上 xdg-open 缺失 / 执行失败会让 luaL_error：一个链接不该让设置页报错退出
	local opened, err = pcall(url.open, link)
	if not opened then
		print("[LINK-ERR] " .. tostring(err))
		return false
	end
	return true
end

return M
