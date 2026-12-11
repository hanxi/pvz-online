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
fake_batch.add = function() draws = draws + 1 end
fake_batch.layer = function() draws = draws + 1 end
fake_batch.finish_ = function() end

local QUIT = false
package.loaded["soluna"] = {
	set_window_title = function() end,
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
local AUDIO = { track = nil, battle = nil }
package.loaded["src.audio.audio"] = {
	init = function() end,
	play = function() end,
	music = function(name) AUDIO.track = name end,
	stop_music = function() end,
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
	check("主菜单有按钮", ok and #scene.buttons == 4, ok and tostring(#scene.buttons) or "")
	check("主菜单播 menu BGM", AUDIO.track == "menu", tostring(AUDIO.track))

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

		-- 种植破土：事件甩出土块，0.5s 内自己消失
		scene:spawn_dirt(scene.board:col_center(3), scene.board:row_bottom(2))
		local n = #scene.dirt
		check("破土会甩出土块", n > 0, tostring(n))
		scene.selected = nil
		for _ = 1, 45 do
			scene:frame(app, 0)
		end
		check("土块落地后清理干净", #scene.dirt == 0, tostring(#scene.dirt))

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
		check("设置页有语言按钮", #scene.lang_buttons == 2, tostring(#scene.lang_buttons))
		check("滑条取值生效", math.abs(scene.music_slider.value - 0.3) < 1e-6,
			tostring(scene.music_slider.value))
		local b = scene.back_btn
		scene:mouse_button(app, 0, 1, b.x + 10, b.y + 10)
		scene:mouse_button(app, 0, 0, b.x + 10, b.y + 10)
		check("设置返回主菜单", SWITCH and SWITCH.name == "main_menu",
			SWITCH and tostring(SWITCH.name) or "nil")
	end
end

if failures == 0 then
	print("\nSCENES OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
