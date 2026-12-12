-- 场景冒烟：用假的 soluna 模块把 main_menu / level_select / battle 真跑一遍。
-- 目的：没有窗口的环境里也能发现「场景 enter/frame 崩了」这类低级错误
-- （引擎在无 GUI 会话下不出日志，只能靠这种进程内冒烟）。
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

local draws = 0
local fake_batch = {}
-- batch:add 只收引擎的 quad / batch stream（userdata）。主题里 round_rect 返回的是带 draw
-- 的自绘形状，误当 quad 直接 add 会变成「Invalid type table」，而这里只计数就会漏掉，
-- 所以显式拦下来。
fake_batch.add = function(_, prim)
	if type(prim) == "table" and prim.draw then
		error("batch:add 收到自绘形状（应调 :draw）：" .. tostring(prim.w) .. "x" .. tostring(prim.h))
	end
	draws = draws + 1
end
fake_batch.layer = function() draws = draws + 1 end
fake_batch.finish_ = function() end

local QUIT = false
-- 光标调用记录：platform.set_cursor 必须走 soluna.set_mouse_cursor（投递到主线程），
-- 直调 soluna.app.set_mouse_cursor 在 wasm 的 worker 线程上不生效。
local CURSOR = { n = 0, last = "unset" }
package.loaded["soluna"] = {
	set_window_title = function() end,
	set_mouse_cursor = function(name)
		CURSOR.n = CURSOR.n + 1
		CURSOR.last = name or false
	end,
	load_sprites = function()
		return {}
	end,
}
package.loaded["soluna.material.quad"] = {
	quad = function(w, h, c)
		return { w = w, h = h, c = c }
	end,
}
package.loaded["soluna.material.text"] = {
	styles = function()
		return {}
	end,
	block = function()
		return function()
			return { label = true }
		end
	end,
}
package.loaded["soluna.app"] = {
	quit = function()
		QUIT = true
	end,
}
local AUDIO = { track = nil, battle = nil, stopped = 0 }
package.loaded["src.audio.audio"] = {
	init = function() end,
	play = function() end,
	music = function(name) AUDIO.track = name end,
	stop_music = function() AUDIO.stopped = AUDIO.stopped + 1 end,
	battle_music = function(key) AUDIO.battle = key end,
	set_volume = function() end,
	get_volume = function() return 0.6 end,
	set_muted = function() end,
	is_muted = function() return false end,
}
package.loaded["src.view.sprites"] = {
	get = function()
		return nil
	end,
	size = function()
		return 100, 100
	end,
	known = function()
		return false
	end,
	bundle = function()
		return nil
	end,
	load = function()
		return true
	end,
}
package.loaded["src.ui.text"] = {
	draw = function() end,
	clear = function() end,
	init = function() end,
	-- 宿主机没有真字体：量不到宽度，文字链接走 fallback_w（见 src/ui/link.lua）
	measure = function() return nil end,
}

local SWITCH = nil
local app = {
	batch = fake_batch,
	switch = function(_, name, params)
		SWITCH = { name = name, params = params or {} }
		return {}
	end,
	top = function()
		return nil
	end,
}

-- 1) 主菜单
do
	SWITCH = nil
	local menu = require "src.scenes.main_menu"
	local scene = setmetatable({ name = "main_menu" }, { __index = menu })
	local ok, err = pcall(function()
		scene:enter(app)
		for _ = 1, 3 do
			scene:frame(app, 0)
		end
	end)
	check("主菜单 enter+frame 不崩", ok, tostring(err))
	check("主菜单只有三个按钮（退出挪到设置页）", ok and #scene.buttons == 3,
		ok and tostring(#scene.buttons) or "")
	check("主菜单播 menu BGM", AUDIO.track == "menu", tostring(AUDIO.track))

	-- ESC 不能再退出游戏（Web 上一个卡死的源头）
	if ok then
		QUIT = false
		SWITCH = nil
		scene:key(app, 256, 1)
		check("主菜单 ESC 不退出也不切场景", QUIT == false and SWITCH == nil,
			("quit=%s switch=%s"):format(tostring(QUIT), tostring(SWITCH and SWITCH.name)))
	end

	-- 点「开始游戏」→ 选关
	if ok then
		local b = scene.buttons[1]
		scene:mouse_move(app, b.x + 10, b.y + 10)
		scene:mouse_button(app, 0, 1, b.x + 10, b.y + 10)
		scene:mouse_button(app, 0, 0, b.x + 10, b.y + 10)
		check("开始游戏 -> level_select", SWITCH and SWITCH.name == "level_select",
			SWITCH and SWITCH.name or "nil")
	end
end

-- 2) 选关页
do
	SWITCH = nil
	local sel = require "src.scenes.level_select"
	local scene = setmetatable({ name = "level_select" }, { __index = sel })
	local ok, err = pcall(function()
		scene:enter(app)
		scene:frame(app)
	end)
	check("选关 enter+frame 不崩", ok, tostring(err))
	if ok then
		local list = scene.lists[scene.tab]
		check("冒险关卡列表非空", #list > 0, tostring(#list))
		check("分页数 > 1", scene:pages() > 1, tostring(scene:pages()))
		scene:flip(1)
		check("翻页生效", scene.page == 2, tostring(scene.page))
		ok, err = pcall(function()
			scene:frame(app)
		end)
		check("第二页 frame 不崩", ok, tostring(err))

		scene.page = 1
		local card = scene:visible()[1]
		check("第一张卡有坐标", card ~= nil)
		check("第一张卡是小关 level1", card and card.stage.file == "level1.txt",
		        card and tostring(card.stage.file) or "nil")
		scene:mouse_move(app, card.x + 20, card.y + 20)
		scene:mouse_button(app, 0, 1, card.x + 20, card.y + 20)
		check("点卡 -> battle", SWITCH and SWITCH.name == "battle",
			SWITCH and tostring(SWITCH.name) or "nil")
		check("带上了 stage_id", SWITCH and SWITCH.params.stage_id == card.stage.id,
			SWITCH and tostring(SWITCH.params.stage_id) or "nil")

		-- 切到 IZ 页签
		scene.tab = 2
		scene.page = 1
		ok, err = pcall(function()
			scene:frame(app)
		end)
		check("IZ 页签 frame 不崩", ok, tostring(err))
		check("IZ 列表非空", #(scene.lists[2] or {}) > 0, tostring(#(scene.lists[2] or {})))
	end
end

-- 3) 战斗场景（真实关卡 1018：6 行泳池 + 预置植物）
do
	local battle = require "src.scenes.battle"
	local scene = setmetatable({ name = "battle" }, { __index = battle })
	local ok, err = pcall(function()
		scene:enter(app, { stage_id = 1018 })
		for _ = 1, 5 do
			scene:frame(app, 0)
		end
	end)
	check("战斗 enter+frame 不崩", ok, tostring(err))
	if ok then
		check("用了真关卡", scene.stage_id == 1018, tostring(scene.stage_id))
		check("战斗按场景点 BGM", AUDIO.battle == "NightPool", tostring(AUDIO.battle))
		check("棋盘来自场景", scene.board and scene.board.key == "NightPool",
			scene.board and tostring(scene.board.key) or "nil")
		check("预置植物落地", #scene.world.plants > 0, tostring(#scene.world.plants))
		check("有绘制调用", draws > 0, tostring(draws))

		-- 选卡后鼠标移动：手上实体要跟着光标画预览（骨架/立绘缺图时不能崩）
		local deck = scene.world.level.deck or {}
		scene.selected = deck[1]
		scene.mx, scene.my = scene.board:col_center(2), scene.board:row_bottom(2)
		ok, err = pcall(function()
			scene:frame(app, 0)
		end)
		check("选卡跟随鼠标预览不崩", ok and scene.selected == deck[1], tostring(err))

		-- 种植崩土：事件崩出一把土块，向上抛再落回脚下，0.7s 内自己消失
		scene:spawn_dirt(scene.board:col_center(3), scene.board:row_bottom(2))
		local n = #scene.dirt
		check("破土会崩出土块", n == 9, tostring(n))
		local up, small, spin = 0, 0, 0
		for _, d in ipairs(scene.dirt) do
			if d.vy < 0 then
				up = up + 1
			end
			if tostring(d.art):find("dirtsmall") then
				small = small + 1
			end
			if d.spin ~= 0 and d.g and d.g > 0 then
				spin = spin + 1
			end
		end
		-- 原版是从土坑向上崩：全部初始向上，主体是小土块，且带重力与自转
		check("土块全部向上崩", up == n, up .. "/" .. n)
		check("土块以 dirtsmall 为主", small >= 6, tostring(small))
		check("土块有重力与自转", spin == n, tostring(spin))
		scene.selected = nil
		for _ = 1, 60 do
			scene:frame(app, 0)
		end
		check("土块落地后清理干净", #scene.dirt == 0, tostring(#scene.dirt))

		-- 真路径：命令队列种植（Host 单机 loopback）。apply_cmd 在 tick 之前落地，
		-- 它 emit 的 plant 事件曾被 World:tick 开头的 events={} 抹掉，
		-- 表现就是种植音效与崩土永远不出现。这里必须走到事件链路，不能只直调 spawn_dirt。
		local kinds = scene.world.level.deck or {}
		local planted = false
		if #kinds > 0 then
			scene.world.sun = math.max(scene.world.sun, 5000)
			for col = 1, scene.board.cols do
				for row = 1, scene.board.rows do
					if not planted and scene.world:can_plant(col, row, kinds[1]) then
						planted = scene:do_cmd { k = "plant", col = col, row = row, p = kinds[1] }
					end
				end
			end
		end
		check("能下种植命令", planted == true, tostring(planted))
		scene:frame(app, 0)
		local first = #scene.dirt
		scene:frame(app, 0)
		local second = #scene.dirt
		check("命令路径种植也能崩土", first == 9, tostring(first))
		-- 事件只能被消费一次：整表搬会让上一帧的 plant 事件每帧重放，土块越积越多
		check("种植事件不重复触发", second <= first, first .. " -> " .. second)

		-- 暂停面板：继续 / 重开本关 / 退出战斗三个按钮。以前暂停只有标题，
		-- 想回选关只能打到胜负结算，这里锁住三个按钮的行为。
		-- 入场还没结束时会滤掉点击，先手动结束入场（真实操作要等大字播完）。
		scene.intro_active = false
		scene:toggle_pause()
		ok, err = pcall(function()
			scene:frame(app, 0)
		end)
		check("暂停 frame 不崩", ok, tostring(err))
		check("暂停面板有三个按钮", scene.pause_buttons and #scene.pause_buttons == 3,
			scene.pause_buttons and tostring(#scene.pause_buttons) or "nil")
		if scene.pause_buttons then
			local resume = scene.pause_buttons[1]
			scene:mouse_move(app, resume.x + 10, resume.y + 10)
			scene:mouse_button(app, 0, 1, resume.x + 10, resume.y + 10)
			scene:mouse_button(app, 0, 0, resume.x + 10, resume.y + 10)
			check("暂停点继续回到游戏", scene.paused == false, tostring(scene.paused))

			-- 卡片上的点击不能被右上角胶囊吃掉，也不能顺手把暂停解掉
			scene:toggle_pause()
			SWITCH = nil
			local quit = scene.pause_buttons[3]
			scene:mouse_button(app, 0, 1, quit.x + 10, quit.y + 10)
			scene:mouse_button(app, 0, 0, quit.x + 10, quit.y + 10)
			check("暂停点退出战斗回选关", SWITCH and SWITCH.name == "level_select",
				SWITCH and tostring(SWITCH.name) or "nil")
			check("退出战斗不会误触继续", scene.paused == true, tostring(scene.paused))

			SWITCH = nil
			local restart = scene.pause_buttons[2]
			scene:mouse_button(app, 0, 1, restart.x + 10, restart.y + 10)
			scene:mouse_button(app, 0, 0, restart.x + 10, restart.y + 10)
			check("暂停点重开本关", SWITCH and SWITCH.name == "battle"
				and SWITCH.params.stage_id == 1018, SWITCH and tostring(SWITCH.name) or "nil")
			scene.paused = false
		end

		-- 结算面板：强制判负后应出现两个按钮，且「返回选关」可用
		scene.world.state = "lost"
		ok, err = pcall(function()
			scene:frame(app, 0)
		end)
		check("结算 frame 不崩", ok, tostring(err))
		check("结算有按钮", scene.result_buttons and #scene.result_buttons == 2)
		SWITCH = nil
		if scene.result_buttons then
			local b = scene.result_buttons[2]
			scene:mouse_button(app, 0, 1, b.x + 10, b.y + 10)
			scene:mouse_button(app, 0, 0, b.x + 10, b.y + 10)
			check("返回选关", SWITCH and SWITCH.name == "level_select",
				SWITCH and tostring(SWITCH.name) or "nil")
		end
	end
end

-- 4) 战斗场景：传送带关（从带子取卡）
do
	local Build = require "src.modes.build"
	local battle = require "src.scenes.battle"
	local conveyor_level
	local stages = require("src.data.catalog").stages("level") or {}
	for _, stage in ipairs(stages) do
		local lv = Build.plan(stage.id)
		if lv and lv.conveyor then
			conveyor_level = lv
			break
		end
	end
	check("找到传送带关卡", conveyor_level ~= nil)
	if conveyor_level then
		local scene = setmetatable({ name = "battle" }, { __index = battle })
		local ok, err = pcall(function()
			scene:enter(app, { stage_id = conveyor_level.id })
			scene.world.conveyor.timer = 0
			for _ = 1, 3 do
				scene:frame(app, 0)
			end
		end)
		check("传送带关 enter+frame 不崩", ok, tostring(err))
		check("带子上有卡", ok and #scene.world.conveyor.items > 0,
			ok and tostring(#scene.world.conveyor.items) or "")
	end
end

-- 5) 设置页：语言切换入口、滑条、返回
do
	SWITCH = nil
	local settings = require "src.scenes.settings"
	local scene = setmetatable({ name = "settings" }, { __index = settings })
	local ok, err = pcall(function()
		scene:enter(app, { return_to = "main_menu" })
		scene:frame(app)
		scene.music_slider:set_value(0.3, true)
		scene.sfx_slider:set_value(0.4, true)
		scene:mouse_move(app, 10, 10)
		scene:frame(app)
	end)
	check("设置 enter+frame 不崩", ok, tostring(err))
	if ok then
		-- 滑条填充也要真的画出来（idx > 0 才会走到 fills 那一支）
		local before = draws
		local ok2, err2 = pcall(function()
			scene.music_slider:draw(fake_batch)
			scene.sfx_slider:draw(fake_batch)
		end)
		check("滑条 draw 不崩", ok2, tostring(err2))
		check("滑条画出了填充", ok2 and draws - before >= 6, tostring(draws - before))
		check("设置页有语言按钮", #scene.lang_buttons == 2, tostring(#scene.lang_buttons))
		check("设置页有退出游戏按钮", scene.quit_btn ~= nil and scene.quit_btn.w == 400,
			tostring(scene.quit_btn and scene.quit_btn.w))
		check("滑条取值生效", math.abs(scene.music_slider.value - 0.3) < 1e-6,
			tostring(scene.music_slider.value))

		-- 外链：项目仓库与引擎各一条文字链接（不是按钮），文案里带可辨认的 owner/repo
		check("设置页有项目/引擎外链", #scene.links == 2, tostring(#scene.links))
		local link = scene.links[1]
		check("外链印着 owner/repo", link ~= nil
			and tostring(link.text_display):find("hanxi/pvz%-online") ~= nil,
			tostring(link and link.text_display))
		-- 量不到字宽时（宿主机没字体）用兜底宽度，命中区仍要包住整行文字
		scene:mouse_move(app, link.x + 10, link.y + 10)
		check("悬停到外链", link.hover == true, tostring(link.hover))
		check("外链命中宽度有兜底", link:width_px() >= 120, tostring(link:width_px()))
		scene:mouse_move(app, 10, 10)
		-- 点一下：宿主机没有 soluna.url，只能静默失败（打 [LINK] 日志），不能抛错
		local quiet = print
		_G.print = function() end
		local ok3, err3 = pcall(function()
			scene:mouse_button(app, 0, 1, link.x + 10, link.y + 10)
			scene:mouse_button(app, 0, 0, link.x + 10, link.y + 10)
		end)
		_G.print = quiet
		check("外链点击不崩", ok3, tostring(err3))

		-- 退出游戏：native 关窗口（替身只管记住 quit 被调过）
		QUIT = false
		local q = scene.quit_btn
		scene:mouse_button(app, 0, 1, q.x + 10, q.y + 10)
		scene:mouse_button(app, 0, 0, q.x + 10, q.y + 10)
		check("设置页退出游戏走平台退出", QUIT == true, tostring(QUIT))

		local b = scene.back_btn
		scene:mouse_button(app, 0, 1, b.x + 10, b.y + 10)
		scene:mouse_button(app, 0, 0, b.x + 10, b.y + 10)
		check("设置返回主菜单", SWITCH and SWITCH.name == "main_menu",
			SWITCH and tostring(SWITCH.name) or "nil")
	end
end

-- 6) 平台退出：Web 不能直接 quit（那样画面定格、只能刷新），只发 [QUIT] 标记
do
	local real = package.loaded["soluna"]
	package.loaded["src.platform"] = nil
	package.loaded["soluna"] = { platform = "wasm" }
	local platform = require "src.platform"
	local LOG = {}
	local real_print = print
	_G.print = function(...)
		local parts = {}
		for i = 1, select("#", ...) do
			parts[i] = tostring(select(i, ...))
		end
		LOG[#LOG + 1] = table.concat(parts, "\t")
	end
	QUIT = false
	AUDIO.stopped = 0
	platform.quit()
	_G.print = real_print
	package.loaded["soluna"] = real
	package.loaded["src.platform"] = nil
	check("Web 端退出只发 [QUIT] 标记", QUIT == false
		and table.concat(LOG, "\n"):find("%[QUIT%]") ~= nil, table.concat(LOG, "\n"))
	check("Web 端退出先停 BGM（画面还在，不能继续响）", AUDIO.stopped == 1, tostring(AUDIO.stopped))
end

-- 6b) 外链：两端都由 soluna.url 封装（native 系统浏览器 / wasm window.open）。
-- 引擎侧失败（native 没装 xdg-open 时 luaL_error）只回 false，不能把设置页带崩。
do
	package.loaded["src.platform"] = nil
	local platform = require "src.platform"
	local LOG = {}
	local real_print = print
	_G.print = function(...)
		local parts = {}
		for i = 1, select("#", ...) do
			parts[i] = tostring(select(i, ...))
		end
		LOG[#LOG + 1] = table.concat(parts, "\t")
	end
	local OPENED
	package.loaded["soluna.url"] = { open = function(link) OPENED = link end }
	local ok = platform.open_url("https://github.com/cloudwu/soluna")
	package.loaded["soluna.url"] = { open = function() error("no browser") end }
	local ok2 = platform.open_url("https://github.com/hanxi/pvz-online")
	package.loaded["soluna.url"] = nil
	_G.print = real_print
	package.loaded["src.platform"] = nil
	local log = table.concat(LOG, "\n")
	check("外链交给 soluna.url.open", ok == true and OPENED == "https://github.com/cloudwu/soluna",
		tostring(OPENED))
	check("外链地址进日志（弹窗被拦时可手动打开）",
		log:find("github%.com/cloudwu/soluna") ~= nil, log)
	check("外链打开失败只回 false", ok2 == false and log:find("%[LINK%-ERR%]") ~= nil, log)
end

-- 光标：设置页悬停在文字链接上切手型，离开回默认箭头。走 soluna 的 app 消息
-- 队列（主线程调 sapp_set_mouse_cursor）；同一值重复传入不重复投递。
do
	local base = CURSOR.n
	package.loaded["src.platform"] = nil
	local platform = require "src.platform"
	platform.set_cursor("pointing_hand")
	platform.set_cursor("pointing_hand")
	platform.set_cursor(nil)
	package.loaded["src.platform"] = nil
	check("光标走 soluna 主线程入口", CURSOR.n == base + 2 and CURSOR.last == false,
		("%d/%s"):format(CURSOR.n - base, tostring(CURSOR.last)))
end

-- 水行僵尸的状态选择：泳圈形态要用 swim / attack_water / drowning（clip 里腿是
-- active=0，画出来才是半截入水）；没有这些状态的僵尸仍走 walk / attack。
do
	local Actors = require "src.view.actors"
	local function rig_with(set)
		return { has_state = function(_, name) return set[name] == true end }
	end
	local duck = rig_with { walk = true, attack = true, die = true,
		swim = true, attack_water = true, drowning = true }
	local plain = rig_with { walk = true, attack = true, die = true }
	check("水里走路用 swim", Actors.state_for({ state = "walk", in_water = true }, duck) == "swim")
	check("水里啃咬用 attack_water",
		Actors.state_for({ state = "attack", in_water = true }, duck) == "attack_water")
	check("水里死亡用 drowning",
		select(1, Actors.state_for({ state = "die", in_water = true }, duck)) == "drowning")
	check("陆上仍用 walk", Actors.state_for({ state = "walk", in_water = false }, duck) == "walk")
	check("无水中状态的僵尸涉水走 walk",
		Actors.state_for({ state = "walk", in_water = true }, plain) == "walk")
end

if failures == 0 then
	print("\nSCENES OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
