-- 「诸神：进化」场景冒烟：主菜单旅行入口、选择页、图鉴购买、战斗场景奖励/结算渲染。
package.path = "./?.lua;" .. package.path

local Save = require "src.save"
local God = require "src.modes.god"
local i18n = require "src.ui.i18n"
local TMP_SAVE = "tmp/agent-god-scene-save.json"
os.remove(TMP_SAVE)
Save.PATH = TMP_SAVE
Save.reset()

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
fake_batch.add = function(_, prim)
	if type(prim) == "table" and prim.draw then
		error("batch:add 收到自绘形状：" .. tostring(prim.w) .. "x" .. tostring(prim.h))
	end
	draws = draws + 1
end
fake_batch.layer = function() draws = draws + 1 end
fake_batch.finish_ = function() end

local QUIT = false
package.loaded["soluna"] = {
	set_window_title = function() end,
	set_mouse_cursor = function() end,
	load_sprites = function() return {} end,
}
package.loaded["soluna.material.quad"] = {
	-- 与引擎 luaL_checkinteger 一致：浮点尺寸（如 NormalBeach cw-6）会直接抛错。
	quad = function(w, h, c)
		if w ~= math.floor(w) or h ~= math.floor(h) then
			error("quad 尺寸必须是整数: " .. tostring(w) .. "x" .. tostring(h))
		end
		return { w = w, h = h, c = c }
	end,
}
package.loaded["soluna.material.clip"] = {
	rect = function(w, h) return { clip = true, w = w, h = h } end,
}
package.loaded["soluna.material.text"] = {
	styles = function() return {} end,
	block = function() return function() return { label = true } end end,
}
package.loaded["soluna.app"] = { quit = function() QUIT = true end }
package.loaded["src.audio.audio"] = {
	init = function() end, play = function() end, music = function() end,
	stop_music = function() end, battle_music = function() end,
	set_volume = function() end, get_volume = function() return 0.6 end,
	set_muted = function() end, is_muted = function() return false end,
}
package.loaded["src.view.sprites"] = {
	get = function(name)
		if name == "fx_shovel" or name == "fx_glove" then return 1 end
		return nil
	end,
	size = function() return 100, 100 end,
	known = function() return false end,
	bundle = function() return nil end,
	load = function() return true end,
}
local TEXT_DRAWS = {}
package.loaded["src.ui.text"] = {
	draw = function(_, style, str, x, y, w, h)
		TEXT_DRAWS[#TEXT_DRAWS + 1] = { style = style, str = str, x = x, y = y, w = w, h = h }
	end,
	clear = function() end, init = function() end,
	measure = function() return nil end,
}
-- 样式 3 是 128px 带描边的大标题，只用于入场大字；小高度文本误用它会把整页挤爆。
local function check_small_text_styles(label)
	local bad
	for _, d in ipairs(TEXT_DRAWS) do
		if d.style == 3 and (d.h or 0) < 100 then
			bad = ("style3 h=%s str=%s"):format(tostring(d.h), tostring(d.str))
			break
		end
	end
	check(label, bad == nil, bad or "")
	TEXT_DRAWS = {}
end

local SWITCH
local app = {
	batch = fake_batch,
	switch = function(_, name, params)
		SWITCH = { name = name, params = params or {} }
		return {}
	end,
	top = function() return nil end,
}

local function click(b, x, y)
	scene_mouse_move = nil
	x = x or (b.x + b.w / 2)
	y = y or (b.y + b.h / 2)
	return x, y
end

local function click_button(scene, b)
	scene:mouse_move(app, b.x + 10, b.y + 10)
	scene:mouse_button(app, 0, 1, b.x + 10, b.y + 10)
	scene:mouse_button(app, 0, 0, b.x + 10, b.y + 10)
end

-- 主菜单第九个入口「旅行」
do
	SWITCH = nil
	local menu = require "src.scenes.main_menu"
	local scene = setmetatable({ name = "main_menu" }, { __index = menu })
	local ok, err = pcall(function()
		scene:enter(app)
		scene:frame(app, 0)
	end)
	check("主菜单 enter+frame 不崩", ok, tostring(err))
	check("主菜单有九个入口", ok and #scene.buttons == 9, ok and tostring(#scene.buttons) or "")
	-- 回归：旅行入口曾只是右上角 182x50 的小胶囊，改为右栏整行主按钮。
	local tb = scene.travel_btn
	check("旅行入口是右栏整行主按钮", ok and tb and tb.w >= 400 and tb.h >= 80
		and tb.x >= 1320 and tb.y > 400,
		ok and tb and string.format("x=%s y=%s w=%s h=%s", tb.x, tb.y, tb.w, tb.h) or "nil")
	if ok then
		click_button(scene, scene.travel_btn)
		check("旅行入口 -> travel", SWITCH and SWITCH.name == "travel",
			SWITCH and SWITCH.name or "nil")
	end
end

-- 旅行页
do
	SWITCH = nil
	local travel = require "src.scenes.travel"
	local scene = setmetatable({ name = "travel" }, { __index = travel })
	local ok, err = pcall(function()
		scene:enter(app)
		scene:frame(app, 0)
	end)
	check("旅行页 enter+frame 不崩", ok, tostring(err))
	if ok then
		click_button(scene, scene.buttons[2])
		check("旅行挑战 -> god_select", SWITCH and SWITCH.name == "god_select")
		click_button(scene, scene.buttons[4])
		check("诸神图鉴 -> god_almanac", SWITCH and SWITCH.name == "god_almanac")
		click_button(scene, scene.buttons[3])
		check("独立炼狱入口带 hell", SWITCH and SWITCH.name == "god_select"
			and SWITCH.params and SWITCH.params.hell == true)
	end
end

-- 开局选择页
do
	SWITCH = nil
	local select = require "src.scenes.god_select"
	local scene = setmetatable({ name = "god_select" }, { __index = select })
	local ok, err = pcall(function()
		scene:enter(app)
		scene:frame(app, 0)
	end)
	check("诸神选择页 enter+frame 不崩", ok, tostring(err))
	-- 回归：左下角「已解锁 x/y」曾经和返回按钮重叠，文字必须落在按钮右侧。
	-- 注意 check_small_text_styles 会清空 TEXT_DRAWS，先在这里量完。
	local unlocked_label = i18n.t("god.unlocked", #scene.root_buttons, #God.roots)
	local unlocked, back
	for _, d in ipairs(TEXT_DRAWS) do
		if d.str == unlocked_label then unlocked = d end
	end
	for _, b in ipairs(scene.buttons) do
		if b.label == i18n.t "meta.back" then back = b end
	end
	local overlap = unlocked and back and unlocked.x < back.x + back.w
		and unlocked.x + unlocked.w > back.x
		and unlocked.y < back.y + back.h
		and unlocked.y + unlocked.h > back.y
	check("已解锁提示不与返回按钮重叠", unlocked and back and not overlap,
		string.format("text=%s back=%s", unlocked and unlocked.x or "nil", back and back.x or "nil"))
	check_small_text_styles("诸神选择页小字不使用 128px 标题样式")
	check("初始只列出 5 个已解锁植物", ok and #scene.root_buttons == 5,
		ok and tostring(#scene.root_buttons) or "")
	if ok then
		-- 点未解锁的普通难度不会改变选择
		click_button(scene, scene.diff_buttons.normal)
		check("普通难度未通关不可选", scene.difficulty == "easy")
		click_button(scene, scene.buttons[#scene.buttons])
		check("开始挑战带 god 参数进入战斗", SWITCH and SWITCH.name == "battle"
			and SWITCH.params and SWITCH.params.god
			and SWITCH.params.god.difficulty == "easy"
			and SWITCH.params.god.starter == "Peashooter")
	end
end

-- 图鉴购买页
do
	SWITCH = nil
	Save.reset()
	os.remove(TMP_SAVE)
	Save.PATH = TMP_SAVE
	local alm = require "src.scenes.god_almanac"
	local scene = setmetatable({ name = "god_almanac" }, { __index = alm })
	local ok, err = pcall(function()
		scene:enter(app)
		scene:frame(app, 0)
	end)
	check("诸神图鉴 enter+frame 不崩", ok, tostring(err))
	check_small_text_styles("诸神图鉴小字不使用 128px 标题样式")
	if ok then
		-- 点击列表里的土豆雷（第 3 项）打开确认窗；余额 0 显示差额
		local rx, ry, rw, rh = scene:row_rect(3)
		scene:mouse_button(app, 0, 1, rx + 20, ry + 20)
		scene:mouse_button(app, 0, 0, rx + 20, ry + 20)
		check("点击锁定植物弹出确认窗并显示差额", scene.confirm ~= nil
			and scene.confirm.diff == 100)
		scene:frame(app, 0)
		Save.shooting().godCoins = 1000
		scene.confirm_buttons[1].on_click()
		local item = scene:items()[3]
		check("图鉴确认购买扣 100 币并解锁", item and item.owned
			and Save.god_coins() == 900, ("coins=%s"):format(tostring(Save.god_coins())))
		-- 切路线页与战术页
		scene:mouse_button(app, 0, 1, 0, 0)
		scene.tab = "routes"
		scene.page = 1
		check("路线页列出已解锁路线条目", #scene:items() > 0)
		scene:frame(app, 0)
		scene.tab = "tactics"
		check("战术页列出满阶战术", #scene:items() > 0)
		scene:frame(app, 0)
	end
end

-- 战斗场景：开局首株、奖励弹窗、结算面板与领取奖杯
do
	SWITCH = nil
	Save.reset()
	os.remove(TMP_SAVE)
	Save.PATH = TMP_SAVE
	local battle = require "src.scenes.battle"
	local scene = setmetatable({ name = "battle" }, { __index = battle })
	local ok, err = pcall(function()
		scene:enter(app, { god = {
			difficulty = "easy", process = "god", starter = "Peashooter", seed = 20261218,
		} })
		scene.intro_active = false
		scene.world.rng = function() return 1 end
		scene:frame(app, 0)
		scene.world.god.wave = 3
		scene.world.god:start_wave(4)
		scene:frame(app, 0.016)
		scene:frame(app, 0.032)
	end)
	check("诸神战斗 enter/frame（含奖励窗）不崩", ok, tostring(err))
	check("战斗 enter 完成并创建诸神面板", ok and scene.god_panel ~= nil
		and scene.overlay ~= nil and scene.hover ~= nil)
	check("开场后左上格创建首株", ok and scene.world.plants[1]
		and scene.world.plants[1].kind == "PeaShooter" and scene.world.god.started)
	check("奖励窗打开", ok and scene.world.god.menu ~= nil)
	if ok then
		-- 点击菜单第一项（升级）会走 Host 命令并关闭窗口
		local menu = scene.world.god.menu
		local count = #menu.options
		local box_h = math.min(920, 190 + math.max(1, count) * 104 + 86)
		local box_y = math.max(60, (1080 - box_h) / 2)
		local rx, ry = 960, box_y + 118 + 45
		scene:mouse_button(app, 0, 1, rx, ry)
		scene:mouse_button(app, 0, 0, rx, ry)
		check("点击奖励项后关闭窗口", scene.world.god.menu == nil)
		scene:frame(app, 0.04)
		check_small_text_styles("诸神奖励窗与 HUD 小字不使用 128px 标题样式")
		scene:frame(app, 0.05)
		-- 结算：失败面板
		scene.world.god.wave = 19
		scene.world.god:finish("lose")
		scene:frame(app, 0.066)
		check("结算面板生成按钮", scene.result_buttons ~= nil and #scene.result_buttons == 2)
		if scene.result_buttons then
			click_button(scene, scene.result_buttons[1])
			check("失败后重开走同一诸神参数", SWITCH and SWITCH.name == "battle"
				and SWITCH.params and SWITCH.params.god
				and SWITCH.params.god.starter == "Peashooter")
		end
	end
	os.remove(TMP_SAVE)
end

if failures > 0 then
	print(("FAILED: %d"):format(failures))
	os.exit(1)
end
print("GOD SCENE OK")
