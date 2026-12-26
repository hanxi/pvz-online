-- 显示模式、纵向投影与保留战斗的设置栈回归。全部使用内存存档，不碰玩家文件。
package.path = "./?.lua;" .. package.path
local failures = 0
local function check(name, value)
	if value then print("  ok    " .. name) else failures = failures + 1; print("  FAIL  " .. name) end
end
local function near(a, b) return math.abs(a - b) < 1e-6 end
local Save = require "src.save"
Save.data = { settings = {}, adventure_cleared = 0, cleared = {}, stats = {}, coins = 0 }
local writes = 0
Save.save = function() writes = writes + 1; return true end
package.loaded["soluna"] = { platform = "wasm" }
package.loaded["soluna.material.quad"] = { quad = function(w, h, c) return { w = w, h = h, c = c } end }
package.loaded["soluna.material.clip"] = { rect = function(w, h) return { clip = true, w = w, h = h } end }
local labels, text_rects = {}, {}
package.loaded["src.ui.text"] = { draw = function(_, _, label, x, y, w, h)
	assert(type(label) == "string" or type(label) == "number", "真实 text.draw 不能渲染空文案")
	labels[#labels + 1] = label
	text_rects[#text_rects + 1] = { label = tostring(label), x = x or 0, y = y or 0, w = w or 0, h = h or 0 }
	assert(label ~= "app.meta", "设置页不能把内部文案键画给玩家")
end, clear = function() end,
	init = function() end, measure = function() return nil end }
package.loaded["src.view.sprites"] = { get = function() return nil end,
	size = function() return 100, 100 end, known = function() return false end,
	bundle = function() return nil end, load = function() return true end }
package.loaded["src.audio.audio"] = { play = function() end, music = function() end,
	battle_music = function() end, get_volume = function() return 0.6 end,
	set_volume = function() end, is_muted = function() return false end, set_muted = function() end }
package.loaded["src.boot.assets"] = { tick = function() end, gate = function() end,
	level_need = function() end, hub_need = function() end }
local batch = { layer = function() end, add = function(_, primitive)
	assert(not (type(primitive) == "table" and primitive.draw), "不能把自绘形状交给 batch:add")
end }
local App = require "src.app"
local Board = require "src.core.board"
local Projection = require "src.view.battle_projection"
local config = require "src.config"
local theme = require "src.ui.theme"
check("软陶主题使用苔绿背景", theme.colors.grass == 0xff365733 and theme.colors.grass_dark == 0xff35502a)
check("内容面板使用奶油色和暖色高光", theme.colors.cream_hi == 0xffffedbf
	and theme.colors.cream == 0xffffdf9e and theme.colors.mint_hi == 0xffffedbf)

check("旧档默认横版", Save.display_mode() == "landscape")
Save.set("display_mode", "portrait")
check("显示模式写入设置", writes == 1 and Save.display_mode() == "portrait")
Save.set("display_mode", "portrait")
check("相同设置不重复落盘", writes == 1)

-- 所有格子中心必须命中同一格，原右端向上、原左端向下；不改共享棋盘。
for _, key in ipairs { false, "Pool", "MidMap" } do
	local board = key and Board.of(key) or Board.legacy()
	check("按真实场景覆盖五六七路 " .. tostring(key), board.rows == (key == "Pool" and 6 or key == "MidMap" and 7 or 5))
	local p = Projection.new(board, { x = 36, y = 284, w = 828, h = 1180 })
	local ok = true
	for row = 1, board.rows do
		for col = 1, board.cols do
			local x, y, w, h = p:cell_rect(col, row)
			local c, r = p:cell_at(x + w / 2, y + h / 2)
			ok = ok and c == col and r == row
			local wx, wy = p:input_point(x + w / 2, y + h / 2)
			local input_col, input_row = board:screen_cell_at(wx, wy)
			ok = ok and input_col == col and input_row == row
			local sx, sy = p:point(board:col_center(col), board:row_bottom(row))
			local wx, wy = p:unproject(sx, sy)
			ok = ok and near(wx, board:col_center(col)) and near(wy, board:row_bottom(row))
		end
	end
	check("投影往返与格子中心一致 " .. tostring(key or "legacy"), ok)
	local x, y = p:point(board.right, board:row_bottom(1))
	local _, below = p:point(board.left, board:row_bottom(1))
	local elevated_x, elevated_y = p:elevated(board.right, board:row_bottom(1), 40)
	check("入口在上、抛物高度不横跨路线 " .. tostring(key or "legacy"), near(y, p.y) and below > y
		and near(x, elevated_x) and elevated_y < y)
	check("边界外不落格 " .. tostring(key or "legacy"), p:cell_at(p.x - 1, p.y) == nil
		and p:cell_at(p.x + p.w, p.y) == nil and p:cell_at(p.x, p.y + p.h) == nil)
end

local function click(app, x, y)
	local canvas = app.canvas
	local wx, wy = x * canvas.scale + canvas.ox, y * canvas.scale + canvas.oy
	app.cb.touch_begin(wx, wy)
	app.cb.touch_end(wx, wy)
end
for _, size in ipairs { { 360, 800 }, { 390, 844 }, { 430, 932 } } do
	local app = App.new { batch = batch, width = size[1], height = size[2] }
	local menu = app:switch("main_menu")
	check("竖版首页采用独立视口 " .. size[1], app.canvas.dw == 900 and menu.portrait)
	app:frame()
	local settings = app:switch("settings")
	check("竖版按钮达到 44 逻辑像素 " .. size[1], settings.mode_buttons[1].h * app.canvas.scale >= 44
		and settings.back_btn.h * app.canvas.scale >= 44)
	click(app, settings.mode_buttons[1].x + 40, settings.mode_buttons[1].y + 40)
	check("设置切换留给帧重排 " .. size[1], app.layout_pending and app.display_mode == "landscape")
	labels = {}
	app:frame()
	check("横版设置不显示内部文案键 " .. size[1], #labels > 0)
	check("切换后仍是同一个设置实例 " .. size[1], app:top() == settings and app.canvas.dw == 1920)
	click(app, settings.mode_buttons[2].x + 40, settings.mode_buttons[2].y + 20)
	app:frame()
	check("切回竖版不丢设置实例 " .. size[1], app:top() == settings and app.canvas.dw == 900)
	app.cb.window_resize(size[2], size[1])
	app:frame()
	check("设备旋转不覆盖已选模式 " .. size[1], Save.display_mode() == "portrait" and app.display_mode == "portrait")
end

local app = App.new { batch = batch, width = 390, height = 844 }
local battle = app:switch("battle", { portrait_demo = true })
battle.intro_active = false
local world, board = battle.world, battle.board
check("试玩只使用两株植物和普通僵尸", #battle.level.deck == 2 and battle.portrait_view ~= nil)
local view = battle.portrait_view
app:frame()
local card = view.cards[1]
click(app, card.x + 30, card.y + 50)
local x, y, w, h = view.projection:cell_rect(2, 3)
app.cb.mouse_move((x + w / 2) * app.canvas.scale + app.canvas.ox, (y + h / 2) * app.canvas.scale + app.canvas.oy)
local hover_ok, hover_err = pcall(app.frame, app)
check("可种植落点悬停预览不触发跨行函数调用", hover_ok)
if not hover_ok then print(tostring(hover_err)) end
click(app, x + w / 2, y + h / 2)
app:frame()
check("竖版触摸种植使用原始行列命令", world:plant_at(2, 3) ~= nil and world.sun == 400)
click(app, card.x + 30, card.y + 50)
app.cb.mouse_move((x + w / 2) * app.canvas.scale + app.canvas.ox, (y + h / 2) * app.canvas.scale + app.canvas.oy)
local invalid_ok, invalid_err = pcall(app.frame, app)
check("不可种植落点悬停预览也不崩溃", invalid_ok)
if not invalid_ok then print(tostring(invalid_err)) end
battle.selected, battle.selected_slot = nil, nil
local sx, sy, sw, sh = view.projection:cell_rect(1, 1)
card = view.cards[2]
local function touch_at(name, x, y)
	app.cb[name](x * app.canvas.scale + app.canvas.ox, y * app.canvas.scale + app.canvas.oy)
end
touch_at("touch_begin", card.x + 30, card.y + 50)
touch_at("touch_moved", sx + sw / 2, sy + sh / 2)
app.cb.touch_cancelled()
app:frame()
check("取消拖放不种植", world:plant_at(1, 1) == nil and battle.selected == nil)
local sun = world:spawn_sun(board:col_center(4), board:row_bottom(2) - 60, board:row_bottom(2) - 60, 25)
local sunx, suny = view:sun_position(sun)
click(app, sunx, suny)
app:frame()
check("竖版阳光命中与绘制坐标一致", world.sun == 425)
battle:key(app, 50, 1)
battle:key(app, 262, 1)
battle:key(app, 257, 1)
app:frame()
check("真实键盘选格同样经过竖版逆投影", world:plant_at(1, 4) ~= nil and world.sun == 375)
battle:toggle_pause()
local time, count = world.time, #world.plants
click(app, battle.settings_button.x + 40, battle.settings_button.y + 40)
local settings = app:top()
check("战斗设置压栈而不销毁世界", settings.name == "settings" and #app.stack == 2 and app.stack[1] == battle)
click(app, settings.mode_buttons[1].x + 40, settings.mode_buttons[1].y + 40)
app:frame()
settings:back(app)
app:frame()
check("返回同一战斗并保持暂停", app:top() == battle and battle.world == world and battle.paused
	and world.time == time and #world.plants == count and battle.portrait_view == nil)
check("切换不更改共享棋盘", battle.board == board and config.design.w == 1920 and config.design.h == 1080)
local writes_before = writes
check("非法显示模式被拒绝", app:set_display_mode("bad") == false and writes == writes_before)
Save.set("display_mode", "portrait")
local restarted = App.new { batch = batch, width = 390, height = 844 }
check("新应用恢复保存的显示模式", restarted.display_mode == "portrait")
for _, name in ipairs { "level_select", "seed_select" } do
	local scene = restarted:switch(name)
	restarted:frame()
	check("竖版页面冒烟 " .. name, scene.portrait == true and restarted.canvas.dw == 900)
end

-- 竖版点格交互：点卡选中、点格种植；长按/拖动预览、松手确认、移到取消区取消。
-- 旧实现要求松手格等于按下格，拖到另一格会静默什么都不做，与 Spec 的「松手确认」不符。
do
	local app = App.new { batch = batch, width = 390, height = 844 }
	local battle = app:switch("battle", { portrait_demo = true })
	battle.intro_active = false
	local view, world = battle.portrait_view, battle.world
	app:frame()
	-- 交互用例只验手势：清掉会抢走按下的阳光/掉落物，避免结果随帧数漂移。
	world.suns, world.equipment = {}, {}
	local function at(name, x, y)
		app.cb[name](x * app.canvas.scale + app.canvas.ox, y * app.canvas.scale + app.canvas.oy)
	end
	local function cell(col, row)
		local x, y, w, h = view.projection:cell_rect(col, row)
		return x + w / 2, y + h / 2
	end
	local function drag(from_col, from_row, to_x, to_y)
		local fx, fy = cell(from_col, from_row)
		at("touch_begin", fx, fy)
		at("touch_moved", to_x, to_y)
		at("touch_end", to_x, to_y)
	end
	local card = view.cards[1]
	-- 走真实点卡路径；已选中时不重复点（再点一次会取消选中）。
	local function pick()
		world.sun, world.cooldowns = 99999, {}
		if battle.selected ~= card.kind then click(app, card.x + 30, card.y + 50) end
	end
	pick()
	local fx, fy = cell(4, 2)
	at("touch_begin", fx, fy)
	check("按下即出现落点预览", view.hover_col == 4 and view.hover_row == 2 and battle.selected == card.kind)
	local tx, ty = cell(5, 2)
	at("touch_moved", tx, ty)
	check("拖动时预览跟到松手那一格", view.hover_col == 5 and view.hover_row == 2)
	at("touch_end", tx, ty)
	app:frame()
	check("拖动后按松手那一格种植", world:plant_at(5, 2) ~= nil and world:plant_at(4, 2) == nil)
	pick()
	drag(6, 2, 450, view.hud.top + 200)
	app:frame()
	check("松手落在取消区不种植并清选中", world:plant_at(6, 2) == nil and battle.selected == nil)
	pick()
	local p = view.projection
	drag(6, 3, p.x + p.w / 2, p.y + p.h + 40)
	app:frame()
	check("松手落在战场外留白只取消本次落子", world:plant_at(6, 3) == nil and battle.selected == card.kind)
	pick()
	local sx, sy = cell(7, 3)
	at("touch_begin", sx, sy)
	at("touch_end", sx, sy)
	app:frame()
	check("轻点同一格仍按该格种植", world:plant_at(7, 3) ~= nil)
end

Save.clear_progress()
for _, size in ipairs { { 360, 800 }, { 390, 844 }, { 430, 932 } } do
	local meta_app = App.new { batch = batch, width = size[1], height = size[2] }
	for _, name in ipairs { "shop", "garden", "achievements", "travel", "god_select", "god_almanac", "almanac", "match" } do
		local scene = meta_app:switch(name)
		meta_app:frame()
		local bounds_ok = true
		for _, b in ipairs(scene.buttons) do
			bounds_ok = bounds_ok and b.x >= 0 and b.x + b.w <= 900
				and b.h * meta_app.canvas.scale >= 44
		end
		check("元游戏竖版不缩小整页 " .. name .. " " .. size[1], scene.portrait and meta_app.canvas.dw == 900 and bounds_ok)
	end
	local achievements = meta_app:switch("achievements")
	meta_app:frame()
	achievements:mouse_scroll(meta_app, -100)
	check("成就列表滚动有上限 " .. size[1], achievements.meta_list.scroll == achievements.meta_list.max
		and achievements.meta_list.max > 0)
	achievements:mouse_scroll(meta_app, 100)
	check("成就列表可滚回顶部 " .. size[1], achievements.meta_list.scroll == 0)
	local shop = meta_app:switch("shop")
	meta_app:frame()
	Save.add_coins(2000)
	local before = Save.coins()
	local buy = shop.rows[1].buy
	local x, y = buy.x + 40, buy.y + 40
	local c = meta_app.canvas
	meta_app.cb.touch_begin(x * c.scale + c.ox, y * c.scale + c.oy)
	meta_app.cb.touch_moved(x * c.scale + c.ox, (y - 100) * c.scale + c.oy)
	meta_app.cb.touch_end(x * c.scale + c.ox, y * c.scale + c.oy)
	check("商店滑动不误购 " .. size[1], Save.coins() == before)
	click(meta_app, x, y)
	check("商店竖版购买仍按原价结算 " .. size[1], Save.coins() == before - shop.rows[1].item.cost)
	local almanac = meta_app:switch("almanac")
	meta_app:frame()
	local first = almanac:page_rows()[1]
	click(meta_app, 180, 472)
	meta_app:frame()
	check("竖版图鉴点卡打开同一条目 " .. size[1], almanac.selected == first.id and #almanac.facts > 0)
	click(meta_app, almanac.obtain_btn.x + 30, almanac.obtain_btn.y + 30)
	meta_app:frame()
	check("竖版图鉴可查看获取配方 " .. size[1], almanac.detail_section == "obtain")
	click(meta_app, almanac.detail_back.x + 30, almanac.detail_back.y + 30)
	meta_app:frame()
	check("竖版图鉴返回列表保留筛选 " .. size[1], almanac.selected == nil and almanac.tab == "plant")
	local c = meta_app.canvas
	meta_app.cb.touch_begin(180 * c.scale + c.ox, 472 * c.scale + c.oy)
	meta_app.cb.touch_moved(180 * c.scale + c.ox, 332 * c.scale + c.oy)
	meta_app.cb.touch_end(180 * c.scale + c.ox, 472 * c.scale + c.oy)
	check("竖版图鉴滑动不误开详情 " .. size[1], almanac.selected == nil and almanac.meta_list.scroll > 0)
	local match = meta_app:switch("match")
	meta_app:frame()
	match.room = ""
	for i = 1, 5 do local b = match.room_keys[i]; click(meta_app, b.x + 30, b.y + 30) end
	check("联机页触摸键盘输入四位房间码 " .. size[1], match.room == "ABCD")
	click(meta_app, match.room_delete.x + 30, match.room_delete.y + 30)
	check("联机页触摸删除房间码 " .. size[1], match.room == "ABC")
	local god_almanac = meta_app:switch("god_almanac")
	meta_app:frame()
	local locked, index
	for i, item in ipairs(god_almanac:items()) do
		if not item.owned then locked, index = item, i; break end
	end
	if locked then
		local x, y, w, h = god_almanac:row_rect(index)
		local distance = math.max(0, y + h / 2 - god_almanac.meta_list.bottom + 20)
		god_almanac:mouse_scroll(meta_app, -distance / 120)
		click(meta_app, x + w / 2, y + h / 2 - god_almanac.meta_list.scroll)
		meta_app:frame()
		check("诸神图鉴竖版打开真实购买确认 " .. size[1], god_almanac.confirm and god_almanac.confirm.item.key == locked.key)
		local confirm = god_almanac.confirm
		meta_app.cb.window_resize(size[2], size[1])
		meta_app:frame()
		check("方向变化保留购买确认状态 " .. size[1], god_almanac.confirm == confirm
			and god_almanac.confirm_buttons[1].x + god_almanac.confirm_buttons[1].w <= 900)
		Save.god_add_coins(1000)
		local balance = Save.god_coins()
		local b = god_almanac.confirm_buttons[1]
		click(meta_app, b.x + 40, b.y + 40)
		meta_app:frame()
		check("诸神图鉴竖版确认按原价扣款 " .. size[1], god_almanac.confirm == nil and Save.god_coins() == balance - locked.cost)
	end
end

do
	local H = require "tests.lib.harness"
	local World = require "src.battle.world"
	local Battle = require "src.scenes.battle"
	local Hud = require "src.ui.hud"
	local PortraitHud = require "src.ui.portrait_hud"
	for _, mode in ipairs { "normal", "conveyor", "iz" } do
		local deck = {}
		for i = 1, 13 do deck[i] = i % 2 == 0 and "SunFlower" or "PeaShooter" end
		local level = H.level { scene = "Day", deck = deck,
			mode = mode == "iz" and "iz" or "level", izZombies = { "NormalZombie", "ConeZombie" },
			izPlants = { { id = "SunFlower", col = 2, row = 1 } },
			conveyor = mode == "conveyor" and { capacity = 13, interval = 3, pool = deck } or nil }
		level.glove_enabled, level.fertilizer_interval, level.hammer_enabled = true, 30, true
		local world = World.new(level)
		if world.conveyor then world.conveyor.items = deck end
		local scene = setmetatable({ world = world, level = level, board = level.board,
			hud = Hud.new(level), paused = false, intro_active = false, sun_shown = world.sun }, { __index = Battle })
		local control = PortraitHud.new(scene, { canvas = { dh = 1947 } })
		local before = world:hash()
		control:draw(batch, 0)
		check("竖版 HUD 绘制不改世界 " .. mode, world:hash() == before)
		check("竖版 HUD 使用真实卡列表 " .. mode, control.count == (mode == "iz" and 2 or 13))
		if mode ~= "iz" then
			local first = control.cards[1]
			control:mouse_button(0, 1, first.x + 40, first.y + 40)
			control:mouse_move(first.x - 700, first.y + 40)
			control:mouse_button(0, 0, first.x - 700, first.y + 40)
			check("两排卡栏滚动不会选卡 " .. mode, control.scroll == control.scroll_max and scene.selected == nil)
		end
		local card = control.cards[control.count]
		control:mouse_button(0, 1, card.x + 40, card.y + 40)
		control:mouse_button(0, 0, card.x + 40, card.y + 40)
		check("卡栏可选末端卡且保留原槽位规则 " .. mode, scene.selected == card.kind and scene.selected_slot == nil)
		if mode ~= "iz" then
			local glove
			for _, b in ipairs(control.tools) do if b.entry and b.entry.key == "glove" then glove = b end end
			control:mouse_button(0, 1, glove.x + 40, glove.y + 40)
			control:mouse_button(0, 0, glove.x + 40, glove.y + 40)
			check("竖版手套复用原输入路径 " .. mode, scene.tool == "glove" and scene.selected == nil)
		end
	end
end

-- 资源加载进度界面必须跟随当前画布：旧实现写死 config.design（1920×1080），
-- 竖版（设计画布 900×1600~2160）下整块面板会画到画布外，玩家只看到草坪。
do
	local Progress = require "src.ui.progress"
	for _, size in ipairs { { 360, 800 }, { 430, 932 }, { 600, 800 }, { 1280, 720 } } do
		local app = App.new { batch = batch, width = size[1], height = size[2] }
		app:configure_canvas { portrait_layout = size[1] < size[2] }
		text_rects = {}
		Progress.draw(batch, "正在准备资源", 12, 48)
		local dw, dh = app.canvas.dw, app.canvas.dh
		local inside = #text_rects >= 4
		for _, r in ipairs(text_rects) do
			inside = inside and r.x >= 0 and r.y >= 0 and r.x + r.w <= dw and r.y + r.h <= dh
		end
		check(("加载进度文字全部落在画布内 %dx%d"):format(size[1], size[2]), inside)
		local count, pct
		for _, r in ipairs(text_rects) do
			if r.label:find("48", 1, true) then count = r end
			if r.label:find("%%") then pct = r end
		end
		local crossed = count and pct
			and math.min(count.x + count.w, pct.x + pct.w) - math.max(count.x, pct.x) > 0
		check(("加载进度计数与百分比不重叠 %dx%d"):format(size[1], size[2]), not crossed)
	end
end

-- 竖版空态必须跟着版式走：旧实现无条件用横版坐标（GRID_X / 1650 宽），
-- 竖版会把「暂无内容」画到 900 宽画布外（列表非空时这条路径不触发，所以要专门造空列表）。
do
	local Challenges = require "src.data.challenges"
	local raw_stages = Challenges.stages
	Challenges.stages = function() return {} end
	local app = App.new { batch = batch, width = 390, height = 844 }
	local scene = app:switch("level_select")
	app:frame()
	text_rects = {}
	scene:frame(app, 1 / 60)
	Challenges.stages = raw_stages
	local inside, empty = true, nil
	for _, r in ipairs(text_rects) do
		if r.x < 0 or r.y < 0 or r.x + r.w > app.canvas.dw or r.y + r.h > app.canvas.dh then inside = false end
		if r.label:find("暂无") then empty = r end
	end
	check("竖版选关空态文字落在画布内", inside and empty ~= nil)
end

if failures > 0 then error("显示模式回归失败：" .. failures) end
print("all display tests passed")
