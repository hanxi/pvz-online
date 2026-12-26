-- 场景冒烟：用假的 soluna 模块把 main_menu / level_select / battle 真跑一遍。
-- 目的：没有窗口的环境里也能发现「场景 enter/frame 崩了」这类低级错误
-- （引擎在无 GUI 会话下不出日志，只能靠这种进程内冒烟）。
package.path = "./?.lua;" .. package.path

-- 场景冒烟会触发成就/商店/花园的存档读写；统一落到临时文件，不碰仓库里的 save.json。
local Save = require "src.save"
local i18n = require "src.ui.i18n"
local World = require "src.battle.world"
local Fertilizer = require "tests.lib.adventure_fertilizer"
local SAVE_DIR = os.getenv("TMPDIR") or "tmp"
local TMP_SAVE = SAVE_DIR .. "/agent-scenes-save.json"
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
package.loaded["soluna.material.clip"] = {
	rect = function(w, h)
		return { clip = true, w = w, h = h }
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
	get = function(name)
		-- 工具图标走真实绘制分支（图集加载后不再退回文字）。
		if name == "fx_shovel" or name == "fx_glove" then
			return 1
		end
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
	check("主菜单共有九个入口", ok and #scene.buttons == 9,
		ok and tostring(#scene.buttons) or "")
	check("主菜单播 menu BGM", AUDIO.track == "menu", tostring(AUDIO.track))

	-- ESC 不能再退出游戏（Web 上一个卡死的源头）
	if ok then
		check("新档显示开始冒险和白天预览", scene.adventure_btn.label == i18n.t "menu.adventure_start"
			and scene.preview_name == "preview_Day")
		local challenges = setmetatable({}, { __index = require "src.scenes.level_select" })
		challenges:enter(app)
		check("新档的精选挑战没有重玩入口", #challenges.buttons == 4)
		QUIT = false
		SWITCH = nil
		scene:key(app, 256, 1)
		check("主菜单 ESC 不退出也不切场景", QUIT == false and SWITCH == nil,
			("quit=%s switch=%s"):format(tostring(QUIT), tostring(SWITCH and SWITCH.name)))
	end

	-- 「精选挑战」打开短列表，主菜单的快捷开始走冒险。
	if ok then
		local b = scene.buttons[1]
		scene:mouse_move(app, b.x + 10, b.y + 10)
		scene:mouse_button(app, 0, 1, b.x + 10, b.y + 10)
		scene:mouse_button(app, 0, 0, b.x + 10, b.y + 10)
		check("精选挑战 -> level_select", SWITCH and SWITCH.name == "level_select",
			SWITCH and SWITCH.name or "nil")
		scene:key(app, 257, 1)
		check("主菜单回车开始冒险", SWITCH and SWITCH.name == "seed_select")
	end

	-- 其余入口：图鉴/联机/旅行/花园/商店/成就
	if ok then
		local expect = { "almanac", "match", "travel", "garden", "shop", "achievements" }
		for i, name in ipairs(expect) do
			local b = scene.buttons[i + 1]
			SWITCH = nil
			scene:mouse_move(app, b.x + 10, b.y + 10)
			scene:mouse_button(app, 0, 1, b.x + 10, b.y + 10)
			scene:mouse_button(app, 0, 0, b.x + 10, b.y + 10)
			check(("入口 -> %s"):format(name), SWITCH and SWITCH.name == name,
				SWITCH and SWITCH.name or "nil")
		end
		scene:key(app, 258, 1)
		check("主菜单 Tab 打开设置", SWITCH and SWITCH.name == "settings"
			and SWITCH.params.return_to == "main_menu")
		local adventure = scene.adventure_btn
		scene:mouse_button(app, 0, 1, adventure.x + 10, adventure.y + 10)
		scene:mouse_button(app, 0, 0, adventure.x + 10, adventure.y + 10)
		check("冒险入口先进入战前选卡", SWITCH and SWITCH.name == "seed_select")
	end
end

-- 2) 元游戏场景：图鉴/商店/花园/成就/联机页冒烟
local function click_button(scene, b)
	scene:mouse_move(app, b.x + 8, b.y + 8)
	scene:mouse_button(app, 0, 1, b.x + 8, b.y + 8)
	scene:mouse_button(app, 0, 0, b.x + 8, b.y + 8)
end

do
	SWITCH = nil
	local almanac = require "src.scenes.almanac"
	local scene = setmetatable({ name = "almanac" }, { __index = almanac })
	local ok, err = pcall(function()
		scene:enter(app)
		scene:frame(app, 0)
	end)
	check("图鉴 enter+frame 不崩", ok, tostring(err))
	check("图鉴 preload 可调用", select(1, pcall(scene.preload, scene)) == true)
	check("图鉴首屏 24 张卡", ok and #scene:page_rows() == 24, ok and tostring(#scene:page_rows()) or "")
	if ok then
		local cards = scene:page_rows()
		check("图鉴首页优先展示冒险初始牌", cards[1].order == 0 and cards[2].order == 0 and cards[3].order == 1)
		scene.filter = 2 -- 输出 tag
		scene.page = 1
		scene:frame(app, 0)
		check("图鉴 tag 筛选生效", #scene:rows() > 0 and #scene:rows() < 482, tostring(#scene:rows()))
		scene.filter = 1
		scene:mouse_button(app, 0, 1, 257, 392)
		scene:mouse_button(app, 0, 0, 257, 392)
		check("图鉴点卡打开详情", scene.detail and scene.selected == scene.detail.id, tostring(scene.selected))
		click_button(scene, scene.detail_back)
		scene.next_btn.on_click()
		check("图鉴可翻页", scene.page == 2, tostring(scene.page))
		click_button(scene, scene.filter_btn)
		check("图鉴可以打开筛选面板", scene.filter_open)
		click_button(scene, scene.filter_buttons.plant[6])
		check("图鉴可直接选择分类并回到第一页", scene.filter == 2 and scene.page == 1 and not scene.filter_open)
		scene.filter = 1
		local function open_unit(id)
			for _, row in ipairs(scene:rows()) do
				if row.id == id then
					scene:open_detail(row)
					return
				end
			end
			error("图鉴缺条目 " .. id)
		end
		open_unit("GloomShroom")
		local i18n = require "src.ui.i18n"
		local facts = table.concat(scene.facts, "\n")
		check("图鉴展示忧郁菇 4.1 配表的 30 秒冷却与冒险解锁", facts:find(i18n.t("almanac.cooldown", "30"), 1, true)
			and facts:find(i18n.t("almanac.adventure_reward", 17), 1, true))
		check("图鉴展示忧郁菇的叠种与 Wiki 配方", #scene.obtain >= 2
			and scene.obtain[1].note == i18n.t "almanac.upgrade"
			and scene.obtain[2].note == i18n.t "almanac.ordered")
		click_button(scene, scene.obtain_btn)
		scene:frame(app, 0)
		check("图鉴可查看获取配方", scene.detail_section == "obtain")
		click_button(scene, scene.detail_back)
		open_unit("PeaShooter")
		local found_snow = false
		for _, recipe in ipairs(scene.combine) do
			found_snow = found_snow or recipe.title:find("寒冰射手", 1, true) ~= nil
		end
		check("图鉴可从材料反查寒冰射手", found_snow)
		click_button(scene, scene.detail_back)
		click_button(scene, scene.tab_zombies)
		open_unit("BucketNutZombie")
		check("图鉴跳过原始卡池有该僵尸但游戏未发卡的关卡", scene.example_role == "izZombies"
			and scene.example and scene.example.id == 108)
		open_unit("BucketZombie")
		check("僵尸图鉴区分本体与防具", scene.facts[1] == i18n.t("almanac.hp", "270")
			and scene.facts[2] == i18n.t("almanac.armor", "1100", "0"))
		check("僵尸图鉴优先推荐可操纵该僵尸的关卡", scene.example_role == "izZombies"
			and scene.example and scene.example.id == 104)
		click_button(scene, scene.play_btn)
		check("图鉴从真实关卡入口进入战斗", SWITCH and SWITCH.name == "battle"
			and SWITCH.params.stage_id == 104 and Save.last_stage() == 104)
		local trial = setmetatable({}, { __index = require "src.scenes.battle" })
		trial:enter(app, SWITCH.params)
		trial:restart(app)
		check("图鉴试用重试保留原条目", SWITCH.params.almanac_return.unit == "BucketZombie")
		trial.world.state = "won"
		local buttons = trial:ensure_result(app)
		check("图鉴试用胜利后可返回图鉴", buttons[2].label == i18n.t "battle.back_almanac")
		buttons[2].on_click()
		check("图鉴试用结算返回入口", SWITCH.name == "almanac")
		local restored = setmetatable({}, { __index = almanac })
		restored:enter(app, SWITCH.params)
		check("返回图鉴重新打开原条目", restored.tab == "zombie" and restored.selected == "BucketZombie")
	end
end

do
	local shop = require "src.scenes.shop"
	local scene = setmetatable({ name = "shop" }, { __index = shop })
	local ok, err = pcall(function()
		scene:enter(app)
		scene:frame(app, 0)
	end)
	check("商店 enter+frame 不崩", ok, tostring(err))
	if ok then
		check("商店 4 个商品 + 返回", #scene.buttons == 5, tostring(#scene.buttons))
		Save.add_coins(100)
		local before_coins = Save.coins()
		local before_item = Save.inventory("fertilizer")
		click_button(scene, scene.rows[1].buy)
		check("商店购买扣金币", Save.coins() == before_coins - (scene.rows[1].item.cost or 0),
			tostring(Save.coins()))
		check("商店购买加库存", Save.inventory("fertilizer") > before_item,
			tostring(Save.inventory("fertilizer")))
		scene:frame(app, 0)
	end
end

do
	local garden = require "src.scenes.garden"
	local scene = setmetatable({ name = "garden" }, { __index = garden })
	local ok, err = pcall(function()
		scene:enter(app)
		scene:frame(app, 0)
	end)
	check("花园 enter+frame 不崩", ok, tostring(err))
	if ok then
		check("花园 6 盆", #scene.pots == 6, tostring(#scene.pots))
		scene:mouse_button(app, 0, 1, 300, 350)
		scene:mouse_button(app, 0, 0, 300, 350)
		check("花园选盆", scene.selected == 1, tostring(scene.selected))
		scene.pots[1].growth = 0
		click_button(scene, scene.buttons[1])
		check("花园浇水生效", scene.pots[1].growth >= 1, tostring(scene.pots[1].growth))
		scene:frame(app, 0)
		scene:leave(app)
	end
end

do
	Save.add_stat("wins", 1)
	local achievements = require "src.scenes.achievements"
	local scene = setmetatable({ name = "achievements" }, { __index = achievements })
	local ok, err = pcall(function()
		scene:enter(app)
		scene:frame(app, 0)
	end)
	check("成就 enter+frame 不崩", ok, tostring(err))
	if ok then
		check("成就 8 行", #scene.rows == 8, tostring(#scene.rows))
		check("成就页有返回按钮", #scene.buttons == 9, tostring(#scene.buttons))
		check("首胜自动解锁", Save.achievement("first_win") ~= nil)
		local before = Save.coins()
		click_button(scene, scene.rows[1].btn)
		check("领取成就发金币", Save.coins() == before + scene.rows[1].item.reward,
			tostring(Save.coins()))
		click_button(scene, scene.rows[1].btn)
		check("成就奖励不重复", Save.coins() == before + scene.rows[1].item.reward,
			tostring(Save.coins()))
		scene:frame(app, 0)
		SWITCH = nil
		click_button(scene, scene.buttons[#scene.buttons])
		check("成就返回主菜单", SWITCH and SWITCH.name == "main_menu",
			SWITCH and SWITCH.name or "nil")
	end
end

do
	SWITCH = nil
	local match = require "src.scenes.match"
	local scene = setmetatable({ name = "match" }, { __index = match })
	local ok, err = pcall(function()
		scene:enter(app)
		scene:frame(app, 0)
	end)
	check("联机页 enter+frame 不崩", ok, tostring(err))
	if ok then
		scene.room = ""
		scene:key(app, 65, 1)
		scene:key(app, 66, 1)
		scene:key(app, 49, 1)
		scene:key(app, 50, 1)
		check("联机页键盘录房间码", scene.room == "AB12", scene.room)
		scene:key(app, 256, 1)
		check("联机页 ESC 返回", SWITCH and SWITCH.name == "main_menu",
			SWITCH and SWITCH.name or "nil")
		scene:leave(app)
	end
end

-- 3) 选关页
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
		local replay = scene.buttons[5]
		check("精选挑战提供上次图鉴练习的重玩入口", replay and replay.label == i18n.t "levels.replay")
		if replay then
			click_button(scene, replay)
			check("重玩入口直达未展示在挑战列表里的图鉴练习", SWITCH and SWITCH.name == "battle"
				and SWITCH.params.stage_id == 104)
		end
		local list = scene.lists[scene.tab]
		check("精选植物挑战一屏展示 8 关", #list == 8 and #scene:visible() == 8, tostring(#list))
		local card = scene:visible()[1]
		check("第一张卡有坐标", card ~= nil)
		check("植物挑战从寒冰射手传送带开始", card and card.stage.id == 1034)
		scene:mouse_move(app, card.x + 20, card.y + 20)
		scene:mouse_button(app, 0, 1, card.x + 20, card.y + 20)
		check("点卡 -> battle", SWITCH and SWITCH.name == "battle",
			SWITCH and tostring(SWITCH.name) or "nil")
		check("带上了 stage_id", SWITCH and SWITCH.params.stage_id == card.stage.id,
			SWITCH and tostring(SWITCH.params.stage_id) or "nil")
		local fight = setmetatable({}, { __index = require "src.scenes.battle" })
		fight:enter(app, SWITCH.params)
		fight.world.state = "won"
		fight:ensure_result(app)[1].on_click()
		check("下一关沿用精选挑战顺序", SWITCH and SWITCH.name == "battle" and SWITCH.params.stage_id == 1021)
		local last = setmetatable({}, { __index = require "src.scenes.battle" })
		last:enter(app, { stage_id = list[#list].id, skip_tips = true })
		last.world.state = "won"
		last:ensure_result(app)[1].on_click()
		check("精选组最后一关可重玩且不跳到目录外", SWITCH.name == "battle" and SWITCH.params.stage_id == list[#list].id)

		-- 切到 IZ 页签
		scene.tab = 2
		check("精选我是僵尸保留四种解谜", #scene:visible() == 4 and scene:visible()[1].stage.id == 101)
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
		scene:enter(app, { stage_id = 1018, skip_tips = true })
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

		do
			local Canvas = require "src.view.canvas"
			local canvas = Canvas.new(3440, 1440)
			local add = fake_batch.add
			local submitted = {}
			fake_batch.add = function(batch, prim, ...)
				submitted[#submitted + 1] = prim
				add(batch, prim, ...)
			end
			scene:frame(app, 0)
			fake_batch.add = add
			canvas:resize(1920, 1080)
			local clipped = submitted[2]
			check("超宽屏先画留边，战斗仍裁剪到设计画布",
				submitted[1] == scene.bg and clipped and clipped.clip and clipped.w == 1920 and clipped.h == 1080)
		end

		-- 从真实战斗帧记录每一行提交的贴图与位置。
		do
			local sprites = require "src.view.sprites"
			local get = sprites.get
			local add, layer = fake_batch.add, fake_batch.layer
			local cart, boat = 90002, 90003
			local ids = { fx_mower = cart, fx_mower_pool_cleaner = boat }
			sprites.get = function(name)
				return ids[name] or get(name)
			end
			local records, draw_x, draw_y
			fake_batch.layer = function(_, s, x, y)
				draw_x, draw_y = x, y
				layer(fake_batch, s, x, y)
			end
			fake_batch.add = function(_, prim, ...)
				if prim == cart or prim == boat then
					records[#records + 1] = { id = prim, x = draw_x, y = draw_y }
				end
				add(fake_batch, prim, ...)
			end
			scene.intro_active = false
			local mower = scene.world.mowers[3]
			local start_x = mower.x
			local ok, err = pcall(function()
				records = {}
				scene:frame(app, 0)
				local drawn = {}
				for row, record in ipairs(records) do
					drawn[row] = record.id
				end
				check("泳池只有第 3、4 行画小游艇", table.concat(drawn, ",")
					== table.concat({ cart, cart, boat, boat, cart, cart }, ","))

				local idle = records[3]
				records = {}
				mower.used, mower.active = true, true
				scene:frame(app, 0)
				local active = records[3]
				check("启动后小游艇随逻辑位置前进", idle and active and active.id == boat
					and active.x > idle.x and active.y == idle.y)
				records = {}
				mower.active = false
				scene:frame(app, 0)
				check("清扫结束后隐藏小游艇", #records == 5)
			end)
			sprites.get = get
			fake_batch.add, fake_batch.layer = add, layer
			mower.used, mower.active, mower.x = false, false, start_x
			check("割草机和小游艇绘制不崩", ok, tostring(err))
		end

		-- 骨架优先：部件包就绪时走 LawnMower/PoolCleaner 的骨骼，单图只是兜底。
		-- 这里把 sprites.bundle 伪装成已载入，验证 battle.lua 真的按行建了骨架、
		-- 触发的割草机先播拉绳启动（shoot）再转行驶（move）。
		do
			local sprites = require "src.view.sprites"
			local bundle, get = sprites.bundle, sprites.get
			local add, layer = fake_batch.add, fake_batch.layer
			local parts, drawn_x, drawn_y = {}, nil, nil
			local PART_BASE = 880000
			sprites.bundle = function(name)
				return name == "battle_00" and {} or nil
			end
			sprites.get = function(name)
				local sid = name:match("^p(%d+)$")
				return sid and (PART_BASE + tonumber(sid)) or get(name)
			end
			fake_batch.layer = function(_, s, ...)
				-- 骨架走 layer(缩放, 旋转, x, y)，单图走 layer(缩放, x, y)，两种都认
				local a, b, c = ...
				if c ~= nil then
					drawn_x, drawn_y = b, c
				else
					drawn_x, drawn_y = a, b
				end
				layer(fake_batch, s, ...)
			end
			fake_batch.add = function(_, prim, ...)
				if type(prim) == "number" and prim >= PART_BASE then
					parts[#parts + 1] = { id = prim, x = drawn_x, y = drawn_y }
				end
				add(fake_batch, prim, ...)
			end
			local mower1 = scene.world.mowers[1]
			local ok2, err2 = pcall(function()
				scene.mower_rigs = {}
				scene.intro_active = false
				scene:frame(app, 0)
				check("割草机/清洁车按骨架绘制", #parts >= 60, tostring(#parts))
				local missing = nil
				for row = 1, scene.board.rows do
					if not scene.mower_rigs[row] then
						missing = missing or row
					end
				end
				check("每行都建了骨架实例", missing == nil, tostring(missing))
				check("水路用清洁车骨架", scene.mower_rigs[3] ~= nil
					and scene.mower_rigs[3].state.move == "water")
				check("陆路用割草机骨架", scene.mower_rigs[1] ~= nil
					and scene.mower_rigs[1].state.move == "move")

				-- 触发第 1 行：先拉绳启动，播到末帧后转行驶
				mower1.used, mower1.active = true, true
				parts = {}
				scene:frame(app, 0)
				local slot = scene.mower_rigs[1]
				check("触发后先播启动", slot.rig.state == "shoot", tostring(slot.rig.state))
				local near = false
				for _, p in ipairs(parts) do
					if math.abs(p.x - mower1.x) < 200 then
						near = true
						break
					end
				end
				check("启动帧按逻辑位置画出割草机", #parts >= 10 and near, tostring(#parts))
				-- 直接把拉绳时间推到末帧（不跑满 40 帧：本关会在中途结算，场景就换掉了）
				slot.rig.time = slot.rig:clip_length()
				scene:frame(app, 0)
				check("启动播完转行驶", slot.rig.state == "move", tostring(slot.rig.state))
				scene:frame(app, 0)
				check("持续行驶不重复拉绳", slot.rig.state == "move", tostring(slot.rig.state))
			end)
			sprites.bundle, sprites.get = bundle, get
			fake_batch.add, fake_batch.layer = add, layer
			mower1.used, mower1.active = false, false
			scene.mower_rigs = {}
			check("骨架路径不崩", ok2, tostring(err2))
		end

		-- 收阳光：逻辑立即入账，表现层先飞回 HUD，落地后才把数字补上。
		scene.intro_active = false
		local sun = scene.world:spawn_sun(520, 420, 0, 25)
		local base = scene.world.sun
		scene.sun_shown = base
		check("能下收集命令", scene:do_cmd { k = "collect", id = sun.id } == true)
		ok, err = pcall(function()
			scene:frame(app, 0)
		end)
		check("飞行阳光绘制不崩", ok, tostring(err))
		check("生成飞回动画", #scene.sun_fly == 1, tostring(#scene.sun_fly))
		check("飞行中数字不跳", scene.sun_shown == base, tostring(scene.sun_shown))
		for _ = 1, 40 do
			scene:frame(app, 0)
		end
		check("阳光落地清空", #scene.sun_fly == 0, tostring(#scene.sun_fly))
		check("落地后数字同步", scene.sun_shown == scene.world.sun,
			tostring(scene.sun_shown) .. "/" .. tostring(scene.world.sun))

		-- 命中特效：原版各 *Splat 都是 6 颗粒子，不是整帧翻页；寒冰尺寸 0.25u。
		scene.fx = {}
		scene:fx_from_event({ type = "hit", kind = "snow", x = 500, y = 400 })
		check("寒冰命中生成 6 颗粒子", #scene.fx == 6 and scene.fx[1].kind == "hit_burst",
			tostring(#scene.fx))
		check("寒冰粒子用 SnowPea_splats", scene.fx[1].art == "fx_particles_SnowPea_splats_3",
			tostring(scene.fx[1].art))
		check("寒冰粒子尺寸沿用原版 0.25u", scene.fx[1].cfg.size == 12.5,
			tostring(scene.fx[1].cfg.size))
		scene.fx = {}

		-- 豌豆命中：PeaSplat 是 6 颗圆豌豆粒子飞溅，不是整帧爆炸图。
		scene.fx = {}
		scene:fx_from_event({ type = "hit", kind = "pea", x = 500, y = 400 })
		check("豌豆命中生成 6 颗飞溅", #scene.fx == 6, tostring(#scene.fx))
		local fast, arts = 0, {}
		for _, e in ipairs(scene.fx) do
			if e.kind == "hit_burst" and math.sqrt(e.vx * e.vx + e.vy * e.vy) > 100 then
				fast = fast + 1
			end
			if e.art then
				arts[e.art] = true
			end
		end
		check("豌豆飞溅带初速", fast == 6, tostring(fast))
		check("豌豆飞溅只用圆豌豆三帧", arts["fx_particles_peaSplat_6"]
			and arts["fx_particles_peaSplat_5"] and arts["fx_particles_peaSplat_4"])
		for _ = 1, 40 do
			scene:frame(app, 0)
		end
		local left = 0
		for _, e in ipairs(scene.fx) do
			if e.kind == "hit_burst" then
				left = left + 1
			end
		end
		check("豌豆飞溅播完自己消失", left == 0, tostring(left))
		scene.fx = {}

		-- 星星与黄油都走 StarSplat（IL2CPP 里 Bullet_star/Bullet_butter 都传 44）。
		scene.fx = {}
		scene:fx_from_event({ type = "hit", kind = "star", x = 500, y = 400 })
		check("星星命中用 StarSplat", #scene.fx == 6
			and scene.fx[1].art == "fx_particles_Star_particles_2", tostring(scene.fx[1] and scene.fx[1].art))
		scene.fx = {}
		scene:fx_from_event({ type = "hit", kind = "butter", x = 500, y = 400 })
		check("黄油命中用 StarSplat", #scene.fx == 6
			and scene.fx[1].art == "fx_particles_Star_particles_2", tostring(scene.fx[1] and scene.fx[1].art))

		-- 甜瓜/玉米：MelonSplat 8 颗（size 1.0），Splat_white 6 颗玉米粒。
		scene.fx = {}
		scene:fx_from_event({ type = "hit", kind = "melon", x = 500, y = 400 })
		check("甜瓜命中生成 8 颗果肉", #scene.fx == 8 and scene.fx[1].cfg.size == 50,
			tostring(#scene.fx))
		scene.fx = {}
		scene:fx_from_event({ type = "hit", kind = "kernel", x = 500, y = 400 })
		check("玉米粒命中用 Cornpult_kernal", #scene.fx == 6
			and scene.fx[1].art == "fx_particles_Cornpult_kernal", tostring(scene.fx[1] and scene.fx[1].art))
		scene.fx = {}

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

		-- 铲子按钮：点按钮进铲除态，点植物格提交命令；再点按钮退出。
		scene.intro_active = false
		scene:mouse_button(app, 0, 1, 1730, 54)
		check("点铲子进入铲除态", scene.tool == "shovel", tostring(scene.tool))
		local sh_col, sh_row
		for col = 1, scene.board.cols do
			for row = 1, scene.board.rows do
				if not sh_col and scene.world:plant_at(col, row) then
					sh_col, sh_row = col, row
				end
			end
		end
		if sh_col then
			scene:mouse_button(app, 0, 1, scene.board:col_center(sh_col), scene.board:row_bottom(sh_row) - 10)
			scene:frame(app, 0)
			check("铲子命令生效", scene.world:plant_at(sh_col, sh_row) == nil,
				sh_col .. "," .. sh_row)
		end
		scene:mouse_button(app, 0, 1, 1730, 54)
		check("再点铲子退出铲除态", scene.tool == nil, tostring(scene.tool))

		-- 手套按钮：1018 有 10s 手套冷却。点源格再点目标格，命令下一帧落地。
		scene:mouse_button(app, 0, 1, 1614, 54)
		check("点手套进入移动态", scene.tool == "glove", tostring(scene.tool))
		local src_c, src_r, dst_c, dst_r
		for col = 1, scene.board.cols do
			for row = 1, scene.board.rows do
				local p = scene.world:plant_at(col, row)
				if not src_c and p and not p.span_cells then
					src_c, src_r = col, row
				end
			end
		end
		if src_c then
			for col = 1, scene.board.cols do
				for row = 1, scene.board.rows do
					if not dst_c and scene.world:can_move_plant(src_c, src_r, col, row) then
						dst_c, dst_r = col, row
					end
				end
			end
		end
		if src_c and dst_c then
			scene:mouse_button(app, 0, 1, scene.board:col_center(src_c), scene.board:row_bottom(src_r) - 10)
			scene:mouse_button(app, 0, 1, scene.board:col_center(dst_c), scene.board:row_bottom(dst_r) - 10)
			scene:frame(app, 0)
			check("手套移动生效", scene.world:plant_at(dst_c, dst_r) ~= nil and scene.world:plant_at(src_c, src_r) == nil,
				("%d,%d -> %d,%d"):format(src_c, src_r, dst_c, dst_r))
			check("手套进入冷却", scene.world.glove_timer > 0, tostring(scene.world.glove_timer))
		end
		scene.tool = nil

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
			scene:enter(app, { stage_id = conveyor_level.id, skip_tips = true })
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

-- 4b) 关卡 tips 浮层：首次弹出、翻页、关闭后不再弹
-- 用独立存档，避免测试写脏工作区的 save.json。
do
	local Save = require "src.save"
	local old_path = Save.PATH
	local tmp = SAVE_DIR .. "/pvz-scenes-tips.json"
	os.remove(tmp)
	Save.PATH = tmp
	Save.reset()

	local battle = require "src.scenes.battle"
	local scene = setmetatable({ name = "battle" }, { __index = battle })
	scene:enter(app, { stage_id = 1018 })
	check("首次进入弹出 tips", scene.tips ~= nil)
	check("tips 已分页", scene.tips and #scene.tips.pages >= 1,
		scene.tips and tostring(#scene.tips.pages) or "nil")

	scene.intro_active = false
	local page = scene.tips and scene.tips.page
	scene:mouse_button(app, 0, 1, 10, 10)
	if page and page < #scene.tips.pages then
		check("点击 tips 翻页", scene.tips.page == page + 1, tostring(scene.tips.page))
	else
		check("点击最后一页关闭", scene.tips == nil)
	end
	while scene.tips do
		scene:advance_tips()
	end
	check("关闭后记录已看", Save.tip_seen(1018) == true)

	local again = setmetatable({ name = "battle" }, { __index = battle })
	again:enter(app, { stage_id = 1018 })
	check("再次进入不再弹 tips", again.tips == nil)

	Save.PATH = old_path
	Save.reset()
	os.remove(tmp)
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
		local index = i18n.lang() == "zh" and 1 or 2
		check("横屏设置只高亮当前语言", scene.lang_buttons[index].active and not scene.lang_buttons[3-index].active)
		check("设置页有退出游戏按钮", scene.quit_btn ~= nil and scene.quit_btn.w == 400,
			tostring(scene.quit_btn and scene.quit_btn.w))
		check("滑条取值生效", math.abs(scene.music_slider.value - 0.3) < 1e-6,
			tostring(scene.music_slider.value))

		check("设置页有项目、引擎和 Wiki 外链", #scene.links == 3, tostring(#scene.links))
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

		local i18n = require "src.ui.i18n"
		local original_language = i18n.lang()
		local wiki = assert(scene.links[3])
		local wiki_url = "https://wiki.biligame.com/pvzrh"
		local previous_url = package.loaded["soluna.url"]
		local opened
		package.loaded["soluna.url"] = { open = function(url) opened = url end }
		for _, lang in ipairs({ "zh", "en" }) do
			scene:set_language(lang)
			scene:frame(app)
			local prefix = lang == "zh" and "致谢 " or "Thanks "
			check("设置 Wiki 致谢显示完整地址 " .. lang, wiki.text_display == prefix .. wiki_url)
			check("设置 Wiki 外链位于卡片内且与引擎链接分开 " .. lang,
				wiki.x + wiki:width_px() + 9 < 1620 and scene.links[2].x + scene.links[2]:width_px() + 18 <= wiki.x)
		end
		click_button(scene, wiki)
		check("设置 Wiki 外链打开指定地址", opened == wiki_url, opened)
		package.loaded["soluna.url"] = previous_url
		scene:set_language(original_language)

		-- 存档：清除进度要二次确认（第一次只进确认态），且只清进度、保留设置
		check("设置页有清除进度按钮", scene.clear_btn ~= nil, "nil")
		Save.set("auto_sun", true)
		Save.mark_cleared(1018, 60, 3)
		Save.add_coins(25)
		click_button(scene, scene.clear_btn)
		check("清除进度第一次只进确认态", Save.cleared(1018) == true
			and scene.clear_armed_until ~= nil, tostring(scene.clear_armed_until))
		click_button(scene, scene.clear_btn)
		check("清除进度第二次生效", Save.cleared(1018) == false)
		check("清除进度清掉金币", Save.coins() == 0, tostring(Save.coins()))
		check("清除进度保留设置", Save.get("auto_sun") == true,
			tostring(Save.get("auto_sun")))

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
	local pole = rig_with { walk = true, walk2 = true, attack = true, jump = true }
	local jump, single = Actors.state_for({ state = "vault", pole_jump_time = 0 }, pole)
	check("撑杆起跳后播放一次跳跃片段", jump == "jump" and single)
	check("翻越后切到无撑杆步态", Actors.state_for({ state = "walk", vaulted = true }, pole) == "walk2")
	check("被挡下后也切到无撑杆步态", Actors.state_for({ state = "walk", vault_blocked = true }, pole) == "walk2")
	local ladder = rig_with { walk = true, set = true, walk2 = true }
	check("架梯期间播放放梯动画，放完后使用无梯步态",
		Actors.state_for({ kind = "LadderZombie", state = "walk", ladder_target = {}, armor2_hp = 720 }, ladder) == "set"
		and Actors.state_for({ kind = "LadderZombie", state = "walk", armor2_hp = 0 }, ladder) == "walk2")
	local dolphin = rig_with { ride = true, swim = true, eat = true }
	check("海豚骑士翻越前骑乘，翻越后游泳",
		Actors.state_for({ kind = "Dolphinrider", state = "walk", in_water = true }, dolphin) == "ride"
		and Actors.state_for({ kind = "Dolphinrider", state = "walk", in_water = true, vaulted = true }, dolphin) == "swim")
	local snorkel = { kind = "SnorkleZombie", state = "attack", in_water = true, snorkel_phase = "uptoeat" }
	local snorkel_rig = rig_with { swim = true, uptoeat = true, eat = true, backtoswim = true }
	check("潜水僵尸找到目标后先播放上浮动画", Actors.state_for(snorkel, snorkel_rig) == "uptoeat")
	snorkel.snorkel_phase = "eat"
	check("潜水僵尸冒头后播放水面啃咬动画", Actors.state_for(snorkel, snorkel_rig) == "eat")
	snorkel.state, snorkel.snorkel_phase = "walk", "backtoswim"
	check("潜水僵尸失去目标后先播放入水动画", Actors.state_for(snorkel, snorkel_rig) == "backtoswim")
	snorkel.snorkel_phase = nil
	check("潜水僵尸下潜后恢复游泳动画", Actors.state_for(snorkel, snorkel_rig) == "swim")
	local giant = rig_with { throw = true }
	local imp = rig_with { thrown = true, land = true }
	check("巨人投掷与小鬼腾空、落地使用各自的动画",
		Actors.state_for({ state = "throw" }, giant) == "throw"
		and Actors.state_for({ state = "thrown" }, imp) == "thrown"
		and Actors.state_for({ state = "land" }, imp) == "land")
	local scholar_rig = rig_with { losePaper = true, walk2 = true, attack2 = true }
	check("学者掉书、冲刺、加速啃咬对应三个状态",
		Actors.state_for({ state = "losePaper", scholar_roar_left = 1 }, scholar_rig) == "losePaper"
		and Actors.state_for({ state = "walk", scholar_angry = true }, scholar_rig) == "walk2"
		and Actors.state_for({ state = "attack", scholar_angry = true }, scholar_rig) == "attack2")
	local actors = Actors.new()
	local carried = { kind = "Gargantuar", id = 1, state = "throw" }
	giant.play, giant.update = function() end, function() end
	local actor = { rig = giant }
	actors.zombie_actor = function() return actor end
	local world = { plants = {}, zombies = { carried } }
	actors:update(world, 1 / 60)
	check("小鬼离手前保留巨人背上的部件", not giant.sprite_overrides)
	carried.imp_thrown = true
	actors:update(world, 1 / 60)
	check("小鬼离手后隐藏巨人背上的小鬼和白绳", giant.sprite_overrides[18613] == 0
		and giant.sprite_overrides[9290] == 0 and giant.sprite_overrides[7608] == nil)
end

-- 工具入口：移动植物不只限有 gloveCD 的关卡；IZ 不显示。
do
	local Hud = require "src.ui.hud"
	local normal = Hud.new({ mode = "level", deck = { "PeaShooter" } })
	check("无 gloveCD 也显示移动工具", normal.show_glove == true)
	local iz = Hud.new({ mode = "iz", izZombies = {} })
	check("IZ 不显示移动工具", iz.show_glove == false)
	-- 阳光数字：战利品动画里 sun_shown 是浮点，显示必须取整，否则 "5090.0"
	-- 会折行到第二行、溢出胶囊。
	local sun_style, sun_str = Hud.sun_label(5090.4)
	check("阳光数字取整", sun_str == "5090", sun_str)
	check("四位数仍用大字号", sun_style == 6, tostring(sun_style))
	local _, short_str = Hud.sun_label(25)
	check("短数字原样", short_str == "25", short_str)
	-- 正式切片必须由构建期打进图集；不再保留自绘/文字回退。
	local atlas = require "gen.data.atlas"
	check("图集含官方铲子", atlas.fx_shovel ~= nil)
	check("图集含官方手套", atlas.fx_glove ~= nil)
end

-- 时停：IZ 关左下按钮/3 键降低倍速，普通关不出现。
do
	local Battle = require "src.scenes.battle"
	local normal = setmetatable({}, { __index = Battle })
	normal:enter(app, { stage_id = 1018, skip_tips = true })
	check("普通关没有时停按钮", normal.time_stop_button == nil and normal:simulation_dt() == normal.dt)

	local iz = setmetatable({}, { __index = Battle })
	iz:enter(app, { stage_id = 104, skip_tips = true })
	iz.intro_active = false
	check("IZ 关左下角有时停按钮", iz.world.iz == true and iz.time_stop_button ~= nil,
		tostring(iz.time_stop_button))
	check("IZ 关初始仍是原速", iz:simulation_dt() == iz.dt, tostring(iz:simulation_dt()))
	iz:key(app, 51, 1)
	check("电脑端 3 键开启时停", iz.time_stop == true and iz.time_stop_button.active == true)
	check("开启时停后逻辑步长变慢", iz:simulation_dt() == iz.dt / 4)
	iz:key(app, 51, 1)
	check("再按 3 键恢复原速", iz.time_stop == false and iz.time_stop_button.active == false
		and iz:simulation_dt() == iz.dt)

	local b = iz.time_stop_button
	iz:mouse_move(app, b.x + 10, b.y + 10)
	iz:mouse_button(app, 0, 1, b.x + 10, b.y + 10)
	iz:mouse_button(app, 0, 0, b.x + 10, b.y + 10)
	check("点击左下按钮开启时停", iz.time_stop == true and b.active == true)
end

-- 冒险从新档选卡，按真实发怪与清场结算，并重新加载磁盘存档。
do
	os.remove(TMP_SAVE)
	Save.reset()
	local SeedSelect = require "src.scenes.seed_select"
	local Battle = require "src.scenes.battle"
	local Adventure = require "src.modes.adventure"
	local DayAdventure = require "tests.lib.adventure_day"
	local function first_reward(battle)
		return battle.adventure_rewards and battle.adventure_rewards[1]
	end

	local function wait_for_card(world, kind)
		-- 先在无敌人干扰的场景核对卡牌，再重新开局通关。
		world.wave_clock.countdown = 3600
		local frames = math.ceil(world:cooldown_left(kind) * 60 - 1e-9)
		for _ = 1, frames do world:tick(1 / 60) end
	end

	local function active_defense(w)
		for _, zombie in ipairs(w.zombies) do
			if zombie.state ~= "die" and zombie.hp <= 1800
				and (zombie.kind == "CherryPaperZombie" or zombie.kind == "IronPeaZombie") then
				local col, row = w.board:cell_at(zombie.x, zombie.y - 1)
				if col and (w:plant(col, row, "CherryBomb") or w:plant(col - 1, row, "CherryBomb")) then
					return true
				end
			end
		end
		for _, zombie in ipairs(w.zombies) do
			if zombie.state ~= "die" and zombie.x > w.board:col_center(4) + 30
				and zombie.x < w.board:col_center(9) + 30 then
				if w:plant(5, zombie.row, "WallNut") or w:plant(6, zombie.row, "PotatoMine") then
					return true
				end
			end
		end
		return false
	end

	local function night_defense(w)
		for _, row in ipairs({ 3, 2, 4, 1, 5 }) do
			if w:plant(1, row, "SunFlower") then
				return true
			end
		end
		for _, zombie in ipairs(w.zombies) do
			if zombie.state ~= "die" then
				for col = 6, 2, -1 do
					if zombie.x > w.board:col_center(col) + 30 and w:plant(col, zombie.row, "SmallPuff") then
						return true
					end
				end
			end
		end
		return false
	end

	local function defend_opening(w)
		local rows = { 3, 2, 4, 1, 5 }
		local nearest, pressure = {}, {}
		for _, zombie in ipairs(w.zombies) do
			if zombie.state ~= "die" then
				local row = zombie.row
				pressure[row] = (pressure[row] or 0) + zombie.hp
				if not nearest[row] or zombie.x < nearest[row].x then nearest[row] = zombie end
			end
		end
		for _, row in ipairs(rows) do
			local zombie = nearest[row]
			if zombie and zombie.x < w.board:col_center(5) then
				if pressure[row] > 700 then
					local col = math.floor((zombie.x - w.board.left) / w.board.cw) + 1
					for _, target in ipairs({ col, col - 1, col + 1 }) do
						if w:plant(target, row, "CherryBomb") then return end
					end
				end
				if w:plant(4, row, "WallNut") then return end
				if zombie.x < w.board:col_center(2.5)
					and w:hammer(math.floor(zombie.x), math.floor(zombie.y - w.board.ch * 0.45)) then return end
			end
		end
		for _, row in ipairs(rows) do
			local zombie = nearest[row]
			if zombie and zombie.x < w.board:col_center(7.5) and zombie.x > w.board:col_center(2.5)
				and (w:plant(2, row, "PeaShooter") or w:plant(3, row, "PeaShooter")) then return end
		end
		for _, col in ipairs({ 1, 4 }) do
			for _, row in ipairs(rows) do
				if (not nearest[row] or nearest[row].x > w.board:col_center(col + 1))
					and w:plant(col, row, "SunFlower") then return end
			end
		end
		for _, row in ipairs(rows) do
			if not w:plant_at(2, row) and w:plant(2, row, "PeaShooter") then return end
		end
		for _, col in ipairs({ 2, 3, 1 }) do
			for _, row in ipairs(rows) do
				if w:plant(col, row, "PeaShooter") then return end
			end
		end
	end

	local function finish_adventure(battle, extra_defense, defend, leave_reward)
		battle.intro_active = false
		local w = battle.world
		w.auto_sun = true
		local limit = battle.adventure_stage >= 43 and 380 or 310
		local reserve_fertilizer = not w.board.nightTint or w.board.fog or w.level.hammer_enabled
		-- 末旗警报后，也留足常规僵尸从场外走到后排及墓碑僵尸出土的时间。
		limit = math.max(limit, w.level.waves[#w.level.waves].at + 120)
		for tick = 1, 60 * limit do
			if tick % 15 == 0 and reserve_fertilizer then Fertilizer.reserve(w) end
			if tick % 15 == 0 and defend then
				defend(w)
			elseif tick % 15 == 0 and not (extra_defense and extra_defense(w))
				and not (w.board.nightTint and night_defense(w))
				and not (battle.adventure_stage >= 7 and active_defense(w)) then
				for row = 1, w.board.rows do
					if not w:plant_at(2, row) and w:plant(2, row, "PeaShooter") then
						break
					end
					if not w:plant_at(1, row) and w:plant(1, row, "SunFlower") then
						break
					end
					if not w:plant_at(3, row) and w:plant(3, row, "PeaShooter") then
						break
					end
				end
			end
			w:tick(1 / 60)
			if w.state ~= "playing" then
				break
			end
		end
		battle:frame(app, 0)
		if w.state == "won" and not leave_reward then
			click_button(battle, battle.result_buttons[1])
		end
	end
	local day_picks = { 1, 3, 5, 6, 7, 9, 11, 12, 13 }
	local picker = setmetatable({}, { __index = SeedSelect })
	picker:enter(app, { adventure_stage = 2 })
	picker:frame(app, 0)
	check("新档仅开放冒险第 1 关与两种植物", picker.stage == 1 and #picker.cards == 4
		and picker.cards[1].kind == "PeaShooter" and picker.cards[3].kind == "SunFlower")
	check("缺主卡、重复卡和越级卡组无法开战", Adventure.plan(1, 0, { 2 }) == nil
		and Adventure.plan(1, 0, { 1, 1 }) == nil and Adventure.plan(2, 0, { 1, 3 }) == nil)
	local abandoned = setmetatable({}, { __index = Battle })
	abandoned:enter(app, { adventure_stage = 1, picks = { 1, 3 } })
	abandoned.world.state, abandoned.intro_active = "won", false
	abandoned:frame(app, 0)
	click_button(abandoned, abandoned.result_buttons[2])
	Save.reset()
	check("胜利后未领取奖励便返回主菜单，重读存档仍停在第 1 关", SWITCH and SWITCH.name == "main_menu"
		and Save.adventure_cleared() == 0 and #Adventure.cards(0) == 4)
	SWITCH = nil
	click_button(picker, picker.buttons[#picker.buttons])
	check("空卡组留在选卡页", not SWITCH and picker.toast ~= nil)
	click_button(picker, picker.options[2])
	check("未选主卡时点击副卡不会选入", not picker.options[2].active)
	click_button(picker, picker.options[1])
	click_button(picker, picker.options[2])
	click_button(picker, picker.options[1])
	check("撤掉主卡会同时撤掉副卡", not picker.options[1].active and not picker.options[2].active)
	click_button(picker, picker.options[1])
	click_button(picker, picker.buttons[#picker.buttons])
	check("冒险第 1 关必须携带向日葵", not SWITCH and Adventure.plan(1, 0, { 1 }) == nil)
	click_button(picker, picker.options[1])
	for i = 1, 3 do
		click_button(picker, picker.options[i])
	end
	click_button(picker, picker.buttons[#picker.buttons])
	check("三张所选卡进入冒险战斗", SWITCH and SWITCH.name == "battle" and #SWITCH.params.picks == 3)

	local scene = setmetatable({}, { __index = Battle })
	scene:enter(app, SWITCH.params)
	scene.intro_active = false
	local world = scene.world
	world.auto_sun = true
	local second = scene.hud.cards[2]
	local click_x, click_y
	do
		local sprites = require "src.view.sprites"
		local get = sprites.get
		local add, layer = fake_batch.add, fake_batch.layer
		local material = package.loaded["ext.material.perspective_quad"]
		local bg_id, bg_stream = 90001, {}
		local sx, ox, oy, fy
		sprites.get = function(name)
			return name == "bg_Day" and bg_id or get(name)
		end
		package.loaded["ext.material.perspective_quad"] = {
			sprite = function(id, opts)
				if id ~= bg_id then
					return nil
				end
				fy = opts.scale_y
				return bg_stream
			end,
		}
		local latest_layer
		fake_batch.layer = function(_, s, x, y)
			latest_layer = { s, x, y }
		end
		fake_batch.add = function(_, prim, ...)
			if prim == bg_stream or prim == bg_id then
				sx, ox, oy = table.unpack(latest_layer)
			end
			add(fake_batch, prim, ...)
		end
		local ok, err = pcall(scene.frame, scene, app, 0)
		fake_batch.add, fake_batch.layer = add, layer
		sprites.get = get
		package.loaded["ext.material.perspective_quad"] = material
		if ok and sx then
			local sy = sx * (fy or 1)
			-- 用底图的草纹坐标验证真实提交给渲染器的变换。
			local bx, by = world.board:cell_rect(8, 5)
			local tile_x, tile_y = 820, 447
			check("白天草纹和后排格线对齐", math.abs(ox + tile_x * sx - bx) < 10
				and math.abs(oy + tile_y * sy - by) < 10)
			click_x, click_y = ox + 373 * sx, oy + 314 * sy
		else
			check("战斗绘制白天背景", false, tostring(err))
		end
	end
	do
		local Text = require "src.ui.text"
		local draw = Text.draw
		local price, badge
		Text.draw = function(batch, style, label, x, y, w, h, ...)
			if x >= second.x and x < second.x + second.w then
				if y == second.y + 82 then
					price = label
				elseif y == second.y + 28 then
					badge = label
				end
			end
			return draw(batch, style, label, x, y, w, h, ...)
		end
		local ok, err = pcall(scene.hud.draw_top, scene.hud, app.batch, world, scene)
		Text.draw = draw
		check("副卡数字与副卡标记分开绘制", ok and price == "200" and badge == "副", tostring(err))
	end
	do
		local waiting = require("src.battle.world").new(assert(Adventure.plan(1, 0, { 1, 3 })))
		for _ = 1, 60 * 12 do
			waiting:tick(1 / 60)
		end
		check("教学等待期间天降阳光自动入账且不出怪", waiting.sun == 525 and waiting.next_wave == 1)
		waiting:plant(2, 3, "PeaShooter")
		waiting:plant(1, 3, "SunFlower")
		waiting:tick(1 / 60)
		for _ = 1, 660 do
			waiting:tick(1 / 60)
		end
		check("种下向日葵后等待融合，练习卡还不能使用",
			waiting.next_wave == 1 and waiting.pea_lesson == 2 and not waiting:card_active(3))
		waiting:plant(1, 3, "PeaShooter")
		waiting:tick(1 / 60)
		check("融合成功后出现三张练习卡，首波仍暂停",
			waiting:plant_at(1, 3).kind == "PeaSunflower" and waiting.next_wave == 1
			and waiting:card_active(3) and waiting:card_active(4) and waiting:card_active(5))
		check("错误落点不会消耗练习卡", not waiting:plant(0, 3, "PeaShooter", 3) and waiting:card_active(3))
		for card = 3, 5 do
			assert(waiting:plant(2, 3, "PeaShooter", card))
			assert(not waiting:plant(3, 3, "PeaShooter", card))
		end
		waiting:tick(1 / 60)
		check("机枪融合完成后才开启首波计时", waiting.pea_lesson == 4 and waiting.next_wave == 1
			and waiting:plant_at(2, 3).kind == "GatlingPea")
		waiting:remove_plant(waiting:plant_at(2, 3), "shovel")
		for _ = 1, 299 do waiting:tick(1 / 60) end
		check("教学放行后不足 5 秒不会出怪", waiting.next_wave == 1)
		waiting:tick(1 / 60)
		check("教学放行后满 5 秒出怪，移除机枪也继续倒计时", waiting.next_wave == 2)
	end
	do
		local probe = setmetatable({}, { __index = Battle })
		probe:enter(app, { adventure_stage = 1, picks = { 1, 3 } })
		probe.intro_active = false
		for _ = 1, 12 * 60 do probe.host:advance() end
		probe.world.sun_rng = function(n) return n or 1 end
		assert(probe:do_cmd { k = "plant", p = "SunFlower", col = 3, row = 3, card = 2 })
		for _ = 1, 7.75 * 60 do probe.host:advance() end
		probe:frame(app, 0)
		local w = probe.world
		local balance = w.sun
		check("战斗画面抛落向日葵阳光时阳光栏仍显示现有余额",
			#w.suns == 1 and w.suns[1].vy and probe.sun_shown == balance and #probe.sun_fly == 0)
		for _ = 1, 2 * 60 do probe.host:advance() end
		probe:frame(app, 0)
		check("向日葵阳光抵达后顶栏同步入账，无重复飞回动画",
			#w.suns == 0 and w.sun == balance + 25 and probe.sun_shown == w.sun and #probe.sun_fly == 0)
		w.sun, probe.sun_shown = 49990, 49990
		local config = require "src.config"
		local sun_before = w.stats.sun
		for _ = 1, 2 do w:spawn_adventure_sun(config.sun_hud.icon_x, config.sun_hud.icon_y, 25) end
		for _ = 1, 32 do probe.host:advance() end
		probe:frame(app, 0)
		check("两枚阳光同帧到达时 HUD 以实际入账额封顶",
			#w.suns == 0 and w.sun == 50000 and probe.sun_shown == 50000
			and w.stats.sun == sun_before + 50 and #probe.sun_fly == 0)
	end
	scene:mouse_button(app, 0, 1, second.x + 8, second.y + 8)
	check("同种副卡点中自己的卡槽", scene.selected == "PeaShooter" and scene.selected_slot == 2)
	scene:mouse_button(app, 0, 1, click_x or -1, click_y or -1)
	scene.host:advance()
	check("豌豆副卡按 200 扣费并种出豌豆", world.sun == 300
		and world:plant_at(2, 3) and world:plant_at(2, 3).kind == "PeaShooter")
	check("未携带的植物及错误槽位被拒绝", not world:can_plant(2, 1, "CherryBomb")
		and not world:can_plant(2, 1, "SunFlower", false, 2))
	check("豌豆副卡使用后只冷却自己的卡槽", world:can_plant(2, 1, "PeaShooter", false, 1)
		and world:cooldown_left("PeaShooter", 1) == 0 and world:cooldown_left("PeaShooter", 2) > 0)

	local function plant_from_hud(slot, col, row)
		local card = scene.hud.cards[slot]
		scene:mouse_button(app, 0, 1, card.x + 8, card.y + 8)
		scene:mouse_button(app, 0, 1, world.board:col_center(col), world.board:row_bottom(row) - world.board.ch / 2)
		scene.host:advance()
	end
	plant_from_hud(3, 1, 3)
	do
		-- 选中豌豆时即提示两种融合底座，鼠标还没有移到另一格。
		local main = scene.hud.cards[1]
		scene:mouse_button(app, 0, 1, main.x + 8, main.y + 8)
		local submitted = {}
		local add = fake_batch.add
		fake_batch.add = function(batch, prim, x, y, ...)
			if prim == scene.hover and y then submitted[x] = true end
			return add(batch, prim, x, y, ...)
		end
		scene:frame(app, 0)
		fake_batch.add = add
		local sunflower_x = world.board:screen_cell_rect(1, 3)
		local peashooter_x = world.board:screen_cell_rect(2, 3)
		check("拿起豌豆卡时两种可融合的格子都高亮", submitted[sunflower_x + 3] and submitted[peashooter_x + 3])
	end
	-- 这张卡已经在手里，直接执行落点输入。
	scene:mouse_button(app, 0, 1, world.board:col_center(1), world.board:row_bottom(3) - world.board.ch / 2)
	scene.host:advance()
	check("实战输入完成豌豆向日葵融合并展示三张售价 1 的练习卡",
		world.sun == 150 and world:plant_at(1, 3).kind == "PeaSunflower"
		and #scene.hud:card_list(world) == 6 and world:plant_price("PeaShooter", 4) == 1)
	plant_from_hud(4, 2, 3)
	plant_from_hud(5, 2, 3)
	plant_from_hud(6, 2, 3)
	check("练习卡各扣 1 阳光并移出战斗卡槽，彼此无需等冷却",
		world.sun == 147 and #scene.hud:card_list(world) == 3 and world:plant_at(2, 3).kind == "GatlingPea")

	finish_adventure(scene, nil, defend_opening, true)
	check("打完第 1 关显示樱桃炸弹，领奖前尚未保存进度",
		world.state == "won" and first_reward(scene) == "CherryBomb" and Save.adventure_cleared() == 0)
	if scene.result_buttons then
		click_button(scene, scene.result_buttons[1])
	end
	check("下一关回到冒险第 2 关选卡", SWITCH and SWITCH.name == "seed_select"
		and SWITCH.params.adventure_stage == 2)
	Save.reset()
	local reopened = setmetatable({}, { __index = SeedSelect })
	reopened:enter(app)
	check("重启后接续第 2 关并可选樱桃炸弹", Save.adventure_cleared() == 1 and reopened.stage == 2
		and reopened.cards[5] and reopened.cards[5].kind == "CherryBomb" and reopened.cards[5].cost == 150)
	for _, index in ipairs({ 1, 3, 5 }) do
		click_button(reopened, reopened.options[index])
	end
	click_button(reopened, reopened.buttons[#reopened.buttons])
	local second_battle = setmetatable({}, { __index = Battle })
	second_battle:enter(app, SWITCH.params)
	check("第 2 关提示融合且首波使用常规倒计时", second_battle.level.opening_hint == "adventure.fusion_targets"
		and second_battle.world.wave_start_time == 0 and second_battle.world.wave_clock.countdown == 15)
	second_battle:do_cmd { k = "plant", p = "CherryBomb", col = 2, row = 3, card = 3 }
	second_battle.host:advance()
	local cherry = second_battle.world:plant_at(2, 3)
	check("第 2 关用新解锁的樱桃炸弹正常种植扣费", second_battle.adventure_stage == 2
		and cherry and cherry.kind == "CherryBomb" and second_battle.world.sun == 350)
	check("解锁前不显示手套且移动指令被拒绝", not second_battle.hud.show_glove
		and not second_battle.world:move_plant(2, 3, 1, 3))
	check("重复结算第 1 关不重复推进", not Save.complete_adventure(1) and Save.adventure_cleared() == 1)
	finish_adventure(second_battle, nil, defend_opening)
	check("打完第 2 关解锁坚果", first_reward(second_battle) == "WallNut")

	local third_battle = setmetatable({}, { __index = Battle })
	third_battle:enter(app, { adventure_stage = 3, picks = { 1, 3, 7 } })
	check("第 3 关可以带坚果且手套尚未开启", third_battle.hud.cards[3].kind == "WallNut"
		and not third_battle.hud.show_glove and not Adventure.plan(4, 2, { 1, 3 }))
	check("第 3 关提示坚果融合且无需种植就开始首波倒计时",
		third_battle.level.opening_hint == "adventure.nut_fusion" and third_battle.world.wave_start_time == 0)
	finish_adventure(third_battle, nil, defend_opening)
	check("打完第 3 关解锁手套而不增加植物卡", first_reward(third_battle) == "glove"
		and Save.adventure_cleared() == 3 and #Adventure.cards(3) == #Adventure.cards(2))
	click_button(third_battle, third_battle.result_buttons[1])
	check("第 3 关结算进入第 4 关选卡", SWITCH and SWITCH.name == "seed_select"
		and SWITCH.params.adventure_stage == 4)
	Save.reset()
	local fourth_battle = setmetatable({}, { __index = Battle })
	fourth_battle:enter(app, { adventure_stage = 4, picks = { 1, 3, 5, 7 } })
	fourth_battle.intro_active = false
	do
		local practice = fourth_battle.world
		local function advance(frames)
			for _ = 1, frames do practice:tick(1 / 60) end
		end
		check("第 4 关读档可用手套并显示教学提示", fourth_battle.hud.show_glove
			and fourth_battle.lesson_panel and practice.glove_lesson == 1 and #practice.plants == 0)
		assert(practice:plant(1, 3, "SunFlower"))
		advance(239)
		check("手套第一条提示显示到第 4 秒", practice.glove_lesson == 1)
		advance(1)
		check("手套第二条提示开始后仍无示范植物", practice.glove_lesson == 2 and #practice.plants == 1)
		advance(299)
		assert(practice:plant(1, 3, "SunFlower"))
		check("手套示范植物在第 9 秒之前不会出现", practice.glove_demo == nil)
		advance(1)
		local demo = assert(practice.glove_demo)
		local col, row = demo.col, demo.row
		check("第 9 秒布置教学双子与樱桃坚果，天降阳光照常", demo.kind == "TwinFlower"
			and practice:plant_at(col - 1, row).kind == "CherryNut" and practice.stats.sun >= 25)
		fourth_battle:do_cmd { k = "shovel", col = col, row = row }
		fourth_battle.host:advance()
		check("误铲教学双子后会补种并继续等待移动", demo._removed and practice.glove_demo ~= demo
			and practice.glove_demo == practice:plant_at(col, row) and practice.next_wave == 1)
		demo = assert(practice.glove_demo)
		check("无效移动不结束教学", not practice:move_plant(col, row, col, row))
		assert(practice:move_plant(1, 3, 2, 3))
		advance(601)
		check("把另一株双子移进左半场仍等待", practice.wave_start_time == nil and practice.next_wave == 1)
		assert(practice:move_plant(col, row, col + 1, row))
		advance(601)
		check("教学双子在右半场也能移动，移动后继续等待", practice.wave_start_time == nil and practice.next_wave == 1)
		fourth_battle:mouse_button(app, 0, 1, 1614, 54)
		fourth_battle:mouse_button(app, 0, 1, practice.board:col_center(col + 1), practice.board:row_bottom(row) - 30)
		fourth_battle:mouse_button(app, 0, 1, practice.board:col_center(5), practice.board:row_bottom(1) - 30)
		fourth_battle.host:advance()
		check("手套经战斗输入把同一株教学双子移到左半场", practice:plant_at(5, 1) == demo
			and not practice:plant_at(col + 1, row) and practice.glove_lesson == 4
			and practice.wave_clock.countdown == 5 and practice.glove_timer > 0)
		advance(299)
		check("手套教学首波倒计时未满时不出怪", practice.next_wave == 1)
		advance(1)
		check("移动后满 5 秒出现首波", practice.next_wave == 2)
	end
	finish_adventure(fourth_battle, nil, defend_opening)
	check("打完第 4 关解锁土豆雷", first_reward(fourth_battle) == "PotatoMine"
		and Adventure.cards(4)[9].kind == "PotatoMine")

	local fifth_battle = setmetatable({}, { __index = Battle })
	fifth_battle:enter(app, { adventure_stage = 5, picks = { 1, 3, 9, 5, 7 } })
	fifth_battle:do_cmd { k = "plant", p = "PotatoMine", col = 6, row = 4, card = 3 }
	fifth_battle.host:advance()
	local mine = fifth_battle.world:plant_at(6, 4)
	check("第 5 关可正常种土豆雷", mine and mine.kind == "PotatoMine")
	finish_adventure(fifth_battle, nil, defend_opening)
	check("打完第 5 关解锁大嘴花", first_reward(fifth_battle) == "Chomper")
	Save.reset()
	local replay = setmetatable({}, { __index = SeedSelect })
	replay:enter(app)
	replay:frame(app, 0)
	check("旧档打完第 5 关后接续第 6 关", replay.stage == 6 and #replay.panels == 6
		and replay.cards[11].kind == "Chomper"
		and replay.options[1].x >= 132 and replay.options[12].x + replay.options[12].w <= 1788)
	for index = 1, 12 do
		click_button(replay, replay.options[index])
	end
	check("选卡 UI 与建关都限制十张", replay:chosen_count() == 10 and replay.toast ~= nil
		and not Adventure.plan(5, 5, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 }))
	click_button(replay, replay.options[1])
	click_button(replay, replay.options[11])
	check("取消主副卡后能换入新解锁植物", replay:chosen_count() == 9 and replay.options[11].active)

	local sixth_battle = setmetatable({}, { __index = Battle })
	sixth_battle:enter(app, { adventure_stage = 6, picks = { 1, 3, 5, 7, 9, 11 } })
	finish_adventure(sixth_battle, nil, DayAdventure.defend)
	check("第 6 关打完套娃波次并解锁礼盒", first_reward(sixth_battle) == "Present"
		and Save.adventure_cleared() == 6)
	click_button(sixth_battle, sixth_battle.result_buttons[1])
	check("第 6 关结算进入没有植物奖励的第 7 关", SWITCH and SWITCH.name == "seed_select"
		and SWITCH.params.adventure_stage == 7)
	do
		local gift_picker = setmetatable({}, { __index = SeedSelect })
		gift_picker:enter(app, SWITCH.params)
		local without_gift = assert(Adventure.plan(7, 6, { 1, 3 }))
		check("第 7 关可选礼盒，未携带礼盒也能用练习卡", gift_picker.stage == 7 and not gift_picker.required_index
			and gift_picker.cards[13].kind == "Present" and without_gift.card_slots[3].kind == "Present"
			and without_gift.card_slots[3].lesson == "fuse_gift")
		for _, index in ipairs(day_picks) do
			click_button(gift_picker, gift_picker.options[index])
		end
		click_button(gift_picker, gift_picker.buttons[#gift_picker.buttons])
		local seventh_battle = setmetatable({}, { __index = Battle })
		seventh_battle:enter(app, SWITCH.params)
		local lesson = seventh_battle.world
		seventh_battle.intro_active = false
		local function advance(w, frames)
			for _ = 1, frames do w:tick(1 / 60) end
		end
		advance(lesson, 359)
		check("第 7 关前 6 秒只提示，练习卡和演示植物尚未出现", lesson.practice_step == "intro"
			and not lesson.practice_plant and #seventh_battle.hud:card_list(lesson) == 9)
		advance(lesson, 1)
		local sample = assert(lesson.practice_plant)
		check("第 7 关 6 秒后放置双发射手", sample.kind == "DoubleShooter" and lesson.next_wave == 1)
		local invalid = World.new(assert(Adventure.plan(7, 6, day_picks)))
		assert(invalid:place_preplant { id = "CherryNut", col = 8, row = 1 })
		check("无可用配方时保留礼盒阳光和冷却", not invalid:plant(8, 1, "Present", 9)
			and invalid.sun == 500 and invalid:cooldown_left("Present", 9) == 0)
		lesson.auto_sun = true
		advance(lesson, 1)
		-- 练习时预先栽好生产列，进入后半程旗波仍有阳光可用。
		for frame = 1, 60 * 150 do
			if frame % 15 == 0 then
				for row = 1, 5 do
					for col = 1, 2 do
						local plant = lesson:plant_at(col, row)
						if not plant or plant.kind == "SunFlower" then lesson:plant(col, row, "SunFlower") end
					end
				end
			end
			lesson:tick(1 / 60)
		end
		local sun = lesson.sun
		assert(lesson:plant(7, 3, "Present", 9))
		check("空地开盒扣费冷却，教学仍等双发射手", lesson:plant_at(7, 3).kind ~= "Present"
			and lesson.sun == sun - 100 and lesson:cooldown_left("Present", 9) == 15)
		advance(lesson, 901)
		check("等待期间天降阳光照常，空地开盒跳不过教学", lesson.next_wave == 1 and not lesson.wave_start_time
			and lesson.sun > sun - 100 and lesson.practice_step == "fuse_gift")
		seventh_battle:do_cmd { k = "plant", p = "Present", col = sample.col, row = sample.row, card = 9 }
		seventh_battle.host:advance()
		check("礼盒能与演示双发射手融合且只冷却礼盒卡槽", sample._removed
			and lesson:plant_at(sample.col, sample.row).kind == "SplitPea" and lesson.practice_step == "gift_ready"
			and lesson:cooldown_left("PeaShooter", 1) == 0)
		advance(lesson, 179)
		check("礼盒融合后等满 3 秒才出现演示僵尸", not lesson.practice_zombie and not lesson.wave_start_time)
		advance(lesson, 1)
		local foe = assert(lesson.practice_zombie)
		check("第 7 关发演示读报与一次性樱桃坚果卡", foe.kind == "CherryPaperZombie"
			and lesson:card_active(10) and #seventh_battle.hud:card_list(lesson) == 10)
		seventh_battle:do_cmd { k = "plant", p = "CherryNut", col = 5, row = foe.row, card = 10 }
		seventh_battle.host:advance()
		check("放下练习卡后仍等待演示僵尸退场", not lesson:card_active(10) and lesson.practice_step == "defeat"
			and lesson:plant_at(5, foe.row).kind == "CherryNut")
		for _ = 1, 1200 do
			if foe.x < lesson.board:col_center(8.5) then break end
			lesson:tick(1 / 60)
		end
		-- 从读报僵尸后方引爆，避开它已经发向前方的樱桃。
		assert(lesson:plant(9, foe.row, "CherryBomb"))
		local spent = 0
		for frame = 1, 180 do
			lesson:tick(1 / 60)
			spent = frame
			if lesson.practice_step == "done" then break end
		end
		check("击败演示僵尸才开启 5 秒首波倒计时", lesson.practice_step == "done" and lesson.wave_clock.countdown == 5)
		advance(lesson, 299)
		check("第 7 关首波倒计时未满时仍等待", lesson.next_wave == 1)
		advance(lesson, 1)
		check("第 7 关满 5 秒后发常规首波", lesson.next_wave == 2)
		advance(lesson, 600 - spent - 300)
		finish_adventure(seventh_battle, nil, DayAdventure.defend)
		check("第 7 关结算保存且植物卡池数量不变", lesson.state == "won" and not seventh_battle.adventure_rewards
			and Save.adventure_cleared() == 7 and #Adventure.cards(7) == #Adventure.cards(6), lesson.state)
		Save.reset()
		local eighth_battle = setmetatable({}, { __index = Battle })
		local eighth_params = { adventure_stage = 8, picks = day_picks }
		eighth_battle:enter(app, eighth_params)
		eighth_battle.intro_active = false
		eighth_battle:close_tips()
		local eighth = eighth_battle.world
		eighth.auto_sun = true
		local base = eighth.level.practice.plant
		assert(eighth:plant(base.col, base.row, "SunFlower"))
		advance(eighth, 239)
		check("第 8 关介绍期间没有演示敌人或练习卡", not eighth.practice_zombie
			and #eighth_battle.hud:card_list(eighth) == 9)
		advance(eighth, 1)
		local target = assert(eighth.practice_zombie)
		check("第 8 关 4 秒后发演示铁桶坚果与三张练习卡", target.kind == "BucketNutZombie"
			and eighth.next_wave == 1 and #eighth_battle.hud:card_list(eighth) == 12)
		eighth_battle:do_cmd { k = "plant", p = "PeaMine", col = 6, row = target.row, card = 10 }
		eighth_battle.host:advance()
		check("两张豌豆土豆雷练习卡分别消耗", not eighth:card_active(10) and eighth:card_active(11))
		assert(eighth:plant(4, target.row, "PeaMine", 11))
		assert(eighth:plant(5, target.row, "PotatoNut", 12))
		for _ = 1, 60 * 70 do
			eighth:tick(1 / 60)
			if eighth.practice_step == "equip" then break end
		end
		local bucket = eighth.equipment[1]
		check("第 8 关击败演示铁桶坚果后掉出铁桶并等待装备", bucket and bucket.kind == "bucket"
			and eighth.practice_step == "equip" and eighth.next_wave == 1 and not eighth:card_active(11))
		if bucket then
			advance(eighth, 490)
			check("第 8 关误过拾取时限可捡补发铁桶，首波仍等装备", eighth.equipment[1] ~= bucket
				and eighth.equipment[1].kind == "bucket" and eighth.next_wave == 1)
			check("缺少可装备的植物时在相邻空格补上豌豆射手", eighth:plant_at(base.col, base.row).kind == "SunFlower"
				and eighth:plant_at(base.col + 1, base.row).kind == "PeaShooter")
			bucket = eighth.equipment[1]
			eighth_battle:mouse_button(app, 0, 1, bucket.x, eighth.board:screen_y(bucket.x, bucket.y))
			eighth_battle.host:advance()
			check("第 8 关点击战场铁桶后拿到手上", eighth.held_equipment[1] == bucket)
			local x = eighth.board:col_center(base.col + 1)
			eighth_battle:mouse_button(app, 0, 1, x, eighth.board:row_bottom(base.row) - eighth.board.ch / 2)
			eighth_battle.host:advance()
			check("第 8 关用手持铁桶融合，随后才开始首波计时", eighth:plant_at(base.col + 1, base.row).kind == "IronPea"
				and #eighth.equipment == 0 and eighth.wave_clock.countdown == 5,
				("%s / %s / %s"):format(eighth:plant_at(base.col + 1, base.row).kind, eighth.practice_step,
					eighth.wave_clock.countdown))
			eighth_battle:frame(app, 0)
		end
		finish_adventure(eighth_battle, nil, DayAdventure.defend)
		check("第 8 关通关解锁高坚果", first_reward(eighth_battle) == "TallNut" and Save.adventure_cleared() == 8, eighth.state)
	end
	local veteran = setmetatable({}, { __index = SeedSelect })
	veteran:enter(app)
	veteran:frame(app, 0)
	check("八种植物的卡牌都在选择区域内", #veteran.panels == 8 and veteran.cards[15].kind == "TallNut"
		and veteran.options[16].x + veteran.options[16].w <= 1788)
	local upgraded = require("src.battle.world").new(assert(Adventure.plan(8, 8, { 7, 15 })))
	wait_for_card(upgraded, "TallNut")
	check("冒险高坚果需要坚果底座", not upgraded:can_plant(2, 1, "TallNut")
		and upgraded:plant(2, 1, "WallNut") and upgraded:plant(2, 1, "TallNut")
		and upgraded:plant_at(2, 1).kind == "TallNut")

	check("通关第 8 关的存档接续第 9 关", veteran.stage == 9)
	local ninth_battle = setmetatable({}, { __index = Battle })
	local ninth_params = { adventure_stage = 9, picks = { 1, 3, 5, 6, 7, 9, 10, 11, 12, 15 } }
	ninth_battle:enter(app, ninth_params)
	local ninth = ninth_battle.world
	check("第 9 关开场提示高坚果配方，首波照常计时且草坪为空", ninth.level.opening_hint == "adventure.tall_nut_hint"
		and ninth.wave_start_time == 0 and #ninth.plants == 0 and not ninth:can_plant(5, 3, "TallNut", false, 10))
	assert(ninth:plant(5, 3, "WallNut"))
	check("第 9 关开场不能使用仍在冷却的高坚果", not ninth:can_plant(5, 3, "TallNut", false, 10))
	wait_for_card(ninth, "TallNut")
	local before_upgrade = ninth.sun
	ninth_battle:do_cmd { k = "plant", p = "TallNut", col = 5, row = 3, card = 10 }
	ninth_battle.host:advance()
	local tall = ninth:plant_at(5, 3)
	check("第 9 关高坚果卡只能叠到已种植坚果上",
		tall and tall.kind == "TallNut" and ninth.sun == before_upgrade - 125)
	-- 从空场用前期经济打法打完整局，升级卡由实际战况使用。
	ninth_battle:enter(app, ninth_params)
	ninth = ninth_battle.world
	finish_adventure(ninth_battle, nil, DayAdventure.defend)
	check("第 9 关同时解锁火红莲和小喷菇", ninth.state == "won"
		and table.concat(ninth_battle.adventure_rewards or {}, ",") == "EndoFlame,SmallPuff", ninth.state)
	click_button(ninth_battle, ninth_battle.result_buttons[1])
	check("第 9 关胜利按钮打开第 10 关选卡", SWITCH and SWITCH.name == "seed_select"
		and SWITCH.params.adventure_stage == 10)
	Save.reset()
	local night_picker = setmetatable({}, { __index = SeedSelect })
	night_picker:enter(app, SWITCH.params)
	night_picker:frame(app, 0)
	check("读档继续第 10 关，两项奖励出现在第二排", night_picker.stage == 10
		and #night_picker.panels == 10 and night_picker.cards[17].kind == "EndoFlame"
		and night_picker.cards[19].kind == "SmallPuff" and night_picker.panels[10].y > night_picker.panels[1].y
		and night_picker.options[20].y + night_picker.options[20].h < 848)
	do
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, { adventure_stage = 10, picks = { 7, 17 } })
		battle.intro_active = false
		local w, hud = battle.world, battle.hud
		local flame = assert(w:place_preplant { id = "EndoFlame", col = 2, row = 3 })
		w:place_preplant { id = "WallNut", col = 3, row = 3 }
		w:remove_plant(flame, "shovel")
		local part = assert(w.equipment[1])
		local x, y = part.x, w.board:screen_y(part.x, part.y)
		check("顶栏肥料解锁前，铲掉火红莲也会掉落肥料", part.kind == "fertilizer" and not hud.fertilizer_btn)
		local text = require "src.ui.text"
		local draw_text, visible = text.draw, false
		local label = require("src.ui.i18n").t "battle.fertilizer"
		text.draw = function(batch, style, value, tx, ty, ...)
			if value == label and tx == part.x - 47 then visible = true end
			return draw_text(batch, style, value, tx, ty, ...)
		end
		battle:frame(app, 0)
		text.draw = draw_text
		check("掉落点显示肥料标签", visible)
		battle:mouse_button(app, 0, 1, x, y)
		battle.host:advance()
		check("鼠标点到掉落的肥料可以拾取", w.held_equipment[1] == part)
		x, y = w.board:col_center(3), w.board:row_bottom(3) - w.board.ch / 2
		battle:mouse_button(app, 0, 1, x, y)
		battle.host:advance()
		check("手持肥料可在战场上把坚果升为高坚果", w:plant_at(3, 3).kind == "TallNut" and #w.equipment == 0)
	end
	for _, index in ipairs({ 1, 3, 5, 7, 9, 19 }) do
		click_button(night_picker, night_picker.options[index])
	end
	click_button(night_picker, night_picker.buttons[#night_picker.buttons])
	local night_battle = setmetatable({}, { __index = Battle })
	night_battle:enter(app, SWITCH.params)
	night_battle.intro_active = false
	local night = night_battle.world
	check("第 10 关是 150 阳光的五行夜场", night.board.key == "Night" and night.sun == 150
		and night.board.rows == 5 and AUDIO.battle == "Night")
	local drawn = 0
	local grave_draw = night_battle.grave_stone.draw
	night_battle.grave_stone.draw = function() drawn = drawn + 1 end
	night_battle:frame(app, 0)
	night_battle.grave_stone.draw = grave_draw
	local blocked = true
	for _, stone in ipairs(night.level.features) do
		blocked = blocked and not night:can_plant(stone.col, stone.row, "SmallPuff")
	end
	check("第 10 关所有墓碑均提交绘制并阻挡种植", drawn == #night.level.features and blocked)
	do
		local lesson = setmetatable({}, { __index = Battle })
		lesson:enter(app, { adventure_stage = 10, picks = { 1 } })
		lesson.intro_active = false
		lesson:frame(app, 0)
		local w = lesson.world
		local item = w.level.puff_lesson[2].plants[1]
		local function advance_to(tick)
			while w.time + 1e-9 < tick / 60 do lesson.host:advance() end
		end
		advance_to(239)
		check("第 10 关可只选豌豆，开场第 4 秒前仅显示说明",
			lesson.lesson_panel and #w.level.deck == 1 and #w.plants == 0 and w.puff_lesson == 1)
		advance_to(240)
		local top = w:plant_at(item.col, item.row)
		check("第 4 秒预置三株清醒小喷菇", w.puff_lesson == 2 and #w.plants == 3
			and top and top.kind == "SmallPuff" and not top.asleep and top.on.on
			and not top.on.on.on and w.next_wave == 1)
		advance_to(479)
		check("第 8 秒前小喷菇继续保留", w:plant_at(item.col, item.row) == top)
		advance_to(480)
		local fused = #w.plants == 3
		for _, plant in ipairs(w.plants) do
			fused = fused and plant.kind == "SunShroom" and not plant.asleep
		end
		check("第 8 秒自动融合三株阳光菇，阳光和卡片不减少", fused and w.sun == 150
			and w:cooldown_left("PeaShooter", 1) == 0 and w.puff_lesson == 3)
		advance_to(720)
		check("第 12 秒开始首波倒计时", w.puff_lesson == 4 and w.wave_clock.countdown == 5)
		advance_to(1019)
		local total, only_plant_sun = w.sun - 150, true
		for _, sun in ipairs(w.suns) do
			total = total + sun.value
			only_plant_sun = only_plant_sun and sun.value == 15
		end
		check("第 17 秒前阳光菇共生产 45 阳光，僵尸尚未入场",
			w.next_wave == 1 and only_plant_sun and total == 45)
		advance_to(1020)
		check("第 17 秒首波出怪并结束提示", w.next_wave == 2 and not w.puff_lesson)
	end
	for stage = 10, 18 do
		local grave_battle
		local grave_wave
		if stage == 10 then
			grave_battle = setmetatable({}, { __index = Battle })
			grave_battle:enter(app, { adventure_stage = stage, picks = { 1 } })
			grave_battle.intro_active = false
			grave_wave = grave_battle.world
		else
			grave_wave = World.new(assert(Adventure.plan(stage, stage - 1, { 1 })))
		end
		local removed = grave_wave.level.features[1]
		grave_wave:clear_feature(removed.col, removed.row)
		grave_wave:spawn_wave(grave_wave.level.waves[1])
		check(("第 %d 关首波没有墓碑僵尸"):format(stage),
			not grave_wave.grave_rise and #grave_wave.zombies == #grave_wave.level.waves[1].list)
		grave_wave.next_wave = #grave_wave.level.waves
		local final = grave_wave.level.waves[grave_wave.next_wave]
		local before = #grave_wave.zombies
		grave_wave:spawn_wave(final)
		local rise = grave_wave.grave_rise
		check(("第 %d 关末旗先让每座尚存墓碑各冒出一只"):format(stage),
			rise and #rise.items == #grave_wave.level.features - 1 and #grave_wave.zombies == before + #final.list)
		grave_wave.zombies = {}
		if grave_battle then
			local add = fake_batch.add
			local clips, count, valid = {}, 0, true
			fake_batch.add = function(batch, prim, ...)
				if type(prim) == "table" and prim.clip then
					if prim.h then
						clips[#clips + 1] = prim.h
					else
						valid = valid and #clips > 0
						clips[#clips] = nil
					end
				end
				return add(batch, prim, ...)
			end
			grave_battle.actors.draw_ghost = function(_, _, kind, x, y, zombie)
				count = count + 1
				local expected = rise.items[count]
				local ground = expected and grave_wave.board:row_bottom(expected.row)
				valid = valid and expected and zombie and kind == expected.kind and x == expected.x
					and ground < y and #clips == 2 and clips[2] == ground
			end
			grave_battle.paused = true
			grave_battle:frame(app, 0)
			fake_batch.add = add
			check("墓碑出土模型按行裁剪，绘制完恢复裁剪栈", valid and count == #rise.items and #clips == 0)
		end
		for _ = 1, 51 do grave_wave:tick(1 / 60) end
		check(("第 %d 关出土期间没有可交战目标也不会提前胜利"):format(stage),
			#grave_wave.zombies == 0 and grave_wave.state == "playing")
		grave_wave:tick(1 / 60)
		local valid = not grave_wave.grave_rise and #grave_wave.zombies == #grave_wave.level.features - 1
		local seen = {}
		for _, z in ipairs(grave_wave.zombies) do
			local col = grave_wave.board:cell_at(z.x, grave_wave.board:row_bottom(z.row) - 1)
			local stone = col and grave_wave:feature_at(col, z.row)
			valid = valid and stone and not seen[stone]
				and (z.kind == "NormalZombie" or z.kind == "ConeZombie" or z.kind == "BucketZombie")
			if stone then seen[stone] = true end
		end
		check(("第 %d 关出土后各墓碑生成一只普僵、路障或铁桶"):format(stage), valid)
	end
	finish_adventure(night_battle)
	check("第 10 关通关解锁大喷菇", first_reward(night_battle) == "FumeShroom"
		and Save.adventure_cleared() == 10 and Adventure.cards(10)[21].kind == "FumeShroom")
	local menu = setmetatable({}, { __index = require "src.scenes.main_menu" })
	menu:enter(app)
	check("读档后封面显示下一关的场景和进度", menu.preview_name == "preview_Night"
		and menu.stats == i18n.t("menu.stats", 1, 11)
		and menu.adventure_btn.label == i18n.t "menu.adventure_resume")

	local function armor_defense(w)
		for _, zombie in ipairs(w.zombies) do
			local col, row = w.board:cell_at(zombie.x - 64, zombie.y - 1)
			if col and zombie.state ~= "die" and not zombie.charmed then
				if zombie.kind == "DoorZombie" and w:plant(3, row, "FumeShroom") then
					return true
				elseif zombie.kind == "FootballZombie" and w:plant(col, row, "HypnoShroom") then
					return true
				end
			end
		end
	end

	local eleventh_battle = setmetatable({}, { __index = Battle })
	eleventh_battle:enter(app, { adventure_stage = 11, picks = { 1, 3, 5, 7, 9, 19, 21 } })
	check("第 11 关从合法存档进入夜晚草坪且可以携带大喷菇",
		eleventh_battle.adventure_stage == 11 and eleventh_battle.world.board.key == "Night"
		and eleventh_battle.world.sun == 150 and not eleventh_battle.hud.fertilizer_btn)
	finish_adventure(eleventh_battle, armor_defense)
	check("第 11 关通关解锁魅惑菇与墓碑吞噬者", eleventh_battle.world.state == "won"
		and table.concat(eleventh_battle.adventure_rewards or {}, ",") == "HypnoShroom,Gravebuster")

	Save.reset()
	local twelfth_battle = setmetatable({}, { __index = Battle })
	twelfth_battle:enter(app, { adventure_stage = 12, picks = { 1, 3, 5, 7, 9, 19, 21, 23, 25 } })
	local graveyard = twelfth_battle.world
	local grave = graveyard.level.features[1]
	check("第 12 关可携带两种新植物，吞噬者只在墓碑格上种植",
		twelfth_battle.adventure_stage == 12 and twelfth_battle.hud.cards[8].kind == "HypnoShroom"
		and not graveyard:can_plant(5, 2, "Gravebuster") and graveyard:can_plant(grave.col, grave.row, "Gravebuster"))
	twelfth_battle:do_cmd { k = "plant", p = "Gravebuster", col = grave.col, row = grave.row, card = 9 }
	for _ = 1, 299 do
		twelfth_battle.host:advance()
	end
	check("墓碑吞噬者需要满 5 秒清除一座墓碑", graveyard:feature_at(grave.col, grave.row) ~= nil)
	twelfth_battle.host:advance()
	check("墓碑吞噬者消失后可在原格种植", not graveyard:feature_at(grave.col, grave.row)
		and not graveyard:plant_at(grave.col, grave.row) and graveyard:can_plant(grave.col, grave.row, "SmallPuff"))
	finish_adventure(twelfth_battle, armor_defense)
	check("第 12 关解锁肥料工具且卡池不增加", first_reward(twelfth_battle) == "fertilizer"
		and #Adventure.cards(12) == #Adventure.cards(11) and not twelfth_battle.hud.fertilizer_btn)
	click_button(twelfth_battle, twelfth_battle.result_buttons[1])
	check("下一关按钮打开第 13 关选卡", SWITCH and SWITCH.name == "seed_select" and SWITCH.params.adventure_stage == 13)

	local function defend_classic_night(w, bring_ice)
		local rows = { 3, 2, 4, 1, 5 }
		local pressure, count, nearest = {}, {}, {}
		local board, cluster = w.board, 0
		for _, z in ipairs(w.zombies) do
			if z.state ~= "die" and not z.charmed then
				local row = z.row
				pressure[row] = (pressure[row] or 0) + z.hp
				count[row] = (count[row] or 0) + 1
				if z.x < board:col_center(7) then cluster = cluster + 1 end
				if not nearest[row] or nearest[row].x > z.x then nearest[row] = z end
			end
		end
		for _, row in ipairs(rows) do
			local z = nearest[row]
			if z and z.x < board:col_center(6) then
				local col = math.floor((z.x - board.left) / board.cw) + 1
				if bring_ice and w.mowers[row].used and z.x < board:col_center(4.5) then
					if w:plant(col, row, "CherryBomb") or w:plant(col - 1, row, "CherryBomb") then return end
					if z.freeze_timer <= 0 then
						for _, r in ipairs(rows) do
							if w:plant(7, r, "IceShroom") or w:plant(6, r, "IceShroom") then return end
						end
					end
				end
				if (cluster >= 5 or z.x < board:col_center(3.6)) and pressure[row] > 500
					and (w:plant(col, row, "DoomShroom") or w:plant(col - 1, row, "DoomShroom")) then return end
				if pressure[row] >= 500 and (z.x < board:col_center(4.8) or count[row] >= 4) then
					for _, x in ipairs({ col, col - 1, col + 1 }) do
						if w:plant(x, row, "Jalapeno") or w:plant(x, row, "CherryBomb") then return end
					end
				end
				if z.hp >= 520 and (w:plant(col - 1, row, "HypnoShroom") or w:plant(col, row, "HypnoShroom")) then return end
				if z.x < board:col_center(3.2) and w:hammer(math.floor(z.x), math.floor(z.y - board.ch * 0.45)) then return end
				if w:plant(5, row, "WallNut") then return end
				local wall = w:plant_at(5, row)
				if wall and wall.hp < wall.max_hp * 0.45 and Fertilizer.use(w, 5, row) then return end
			end
		end

		for _, row in ipairs(rows) do
			local plant = w:plant_at(1, row)
			if plant and plant.kind == "SmallPuff" then
				if plant.on and w:plant(1, row, "SunFlower") then return end
			elseif not plant and w:plant(1, row, "SunFlower") then
				return
			end
		end
		-- 两行各叠一丛阳光菇，之后先铺火力再继续理财。
		for _, row in ipairs({ 2, 4 }) do
			local top = w:plant_at(2, row)
			if not top or top.kind == "SmallPuff" then
				if top and top.on and w:plant(2, row, "SunFlower") then return end
				if w:plant(2, row, "SmallPuff") then return end
			end
		end

		local pult = w:plant_price("Melonpult") ~= nil
		if pult then
			-- 二周目在补第二排投手前升级后排向日葵，给末波的应急植物留阳光。
			if w.sun >= 100 and w.time > 45 then
				for _, row in ipairs(rows) do
					local plant = w:plant_at(1, row)
					if plant and plant.kind == "SunFlower" and w:plant(1, row, "SunFlower") then return end
				end
			end
			for _, row in ipairs(rows) do
				local melon = w:plant_at(4, row)
				if melon and melon.kind == "Melonpult" and w:plant(4, row, "IceShroom") then return end
				if not melon and w:plant(4, row, "Melonpult") then return end
			end
		end
		for _, row in ipairs(rows) do
			if nearest[row] and not w:plant_at(3, row) and w:plant(3, row, "PeaShooter") then return end
		end
		if not pult or w.sun >= 400 then
			for _, row in ipairs(rows) do
				if nearest[row] and w:plant(4, row, "FumeShroom") then return end
				local at = w:plant_at(3, row)
				if at and (at.kind == "PeaShooter" or at.kind == "DoubleShooter" or at.kind == "SplitPea")
					and w:plant(3, row, "PeaShooter") then return end
			end
		end
		for _, row in ipairs(rows) do
			local z = nearest[row]
			if z then
				for col = 6, 5, -1 do
					if z.x > board:col_center(col) + 40 and w:plant(col, row, "SmallPuff") then return end
				end
			end
		end
	end
	local function practice_fertilizer(w)
		local lesson = w.level.night_lesson
		if not (lesson and lesson.kind == "fertilizer") then return false end
		local step = w.night_lesson
		local p = step == 5 and lesson.nut or step == 7 and lesson.wounded
		return p and Fertilizer.use(w, p.col, p.row)
	end
	do
		Save.reset()
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, { adventure_stage = 13, picks = { 1, 3, 5, 7, 9, 19, 21, 23, 25 } })
		battle.intro_active = false
		local world = battle.world
		local lesson = world.level.night_lesson
		local function advance_to(second)
			local ticks = math.floor((second - world.time) * 60 + 0.5)
			for _ = 1, ticks do battle.host:advance() end
		end
		local function pick_bag(bag)
			battle:mouse_button(app, 0, 1, bag.x, world.board:screen_y(bag.x, bag.y))
		end
		local function fertilize(item)
			battle:mouse_button(app, 0, 1, world.board:col_center(item.col), world.board:row_bottom(item.row) - 4)
		end
		battle:frame(app, 0)
		check("第 13 关开局显示肥料说明，等待场上发放肥料",
			Save.adventure_cleared() == 12 and battle.lesson_panel and #world.equipment == 0
			and not battle.hud.fertilizer_btn and not world:plant_at(lesson.nut.col, lesson.nut.row))
		advance_to(16)
		local nut = world:plant_at(lesson.nut.col, lesson.nut.row)
		local first = world.equipment[1]
		check("第 16 秒发第一袋肥料和示范坚果，常规出怪继续暂停",
			world.night_lesson == 5 and first and first.kind == "fertilizer" and nut and nut.kind == "WallNut"
			and world.next_wave == 1 and #world.zombies == 0)
		advance_to(20)
		pick_bag(first)
		battle.host:advance()
		fertilize { col = 2, row = 2 }
		check("从场上拾起一袋肥料，点空格仍持有",
			world.night_lesson == 5 and world.next_wave == 1 and world.held_equipment[1] == first)
		fertilize(nut)
		battle.host:advance()
		check("第一袋肥料通过战斗命令升级高坚果",
			world:plant_at(nut.col, nut.row).kind == "TallNut" and world.night_lesson == 6
			and world.sun == 150 and #world.equipment == 0 and not world.held_equipment[1])
		advance_to(24 + 2 / 60)
		local injured = world:plant_at(lesson.wounded.col, lesson.wounded.row)
		local second = world.equipment[1]
		check("升级说明四秒后发第二袋肥料并呈现受伤的大嘴坚果",
			world.night_lesson == 7 and second and second.kind == "fertilizer" and injured and injured.kind == "NutChomper"
			and injured.hp == 1 and injured.max_hp == 4000 and world.next_wave == 1)
		pick_bag(second)
		battle.host:advance()
		fertilize(lesson.wounded)
		battle.host:advance()
		check("第二袋肥料回满大嘴坚果韧性并进入最后说明",
			world.night_lesson == 8 and injured.hp == injured.max_hp and #world.equipment == 0)
		advance_to(28 + 4 / 60)
		check("满血说明结束后第 13 关首波倒计时为 5 秒",
			world.night_lesson == 9 and world.wave_clock.countdown == 5)
		advance_to(33 + 3 / 60)
		check("倒计时少一帧仍没有首波", world.next_wave == 1)
		battle.host:advance()
		check("倒计时满五秒才发第一波", world.next_wave == 2 and not world.night_lesson)
		advance_to(70.5 - 1 / 60)
		check("自然肥料产生前场上没有肥料袋", #world.equipment == 0)
		battle.host:advance()
		check("第 70.5 秒在草坪左上自然生成一袋肥料",
			#world.equipment == 1 and world.equipment[1].kind == "fertilizer" and world.equipment[1].x < world.board.left)
		battle:enter(app, { adventure_stage = 13, picks = { 1, 3, 5, 7, 9, 19, 21, 23, 25 } })
		battle.intro_active = false
		world = battle.world
		advance_to(47)
		check("教学袋过期后仍等待练习，场上没有补发的练习袋",
			world.night_lesson == 5 and #world.equipment == 0)
		advance_to(70.5)
		pick_bag(assert(world.equipment[1]))
		battle.host:advance()
		fertilize(lesson.nut)
		battle.host:advance()
		check("第 13 关可以拾取自然肥料继续过期后的教学",
			world.night_lesson == 6 and world:plant_at(lesson.nut.col, lesson.nut.row).kind == "TallNut")
		battle:enter(app, { adventure_stage = 13, picks = { 1, 3, 5, 7, 9, 19, 21, 23, 25 } })
		finish_adventure(battle, nil, function(w)
			if not practice_fertilizer(w) then defend_classic_night(w) end
		end)
		check("第 13 关正常完成教学并通关解锁胆小菇", first_reward(battle) == "ScaredyShroom"
			and Save.adventure_cleared() == 13 and Adventure.cards(13)[27].kind == "ScaredyShroom", battle.world.state)
	end

	local function flag_count(w)
		local count = 0
		for _, wave in ipairs(w.level.waves) do
			if wave.big then
				count = count + 1
			end
		end
		return count
	end
	-- 两列大喷菇守住主线，后排补火力处理舞王的跨行伴舞。
	local function defend_late_night(w, puff_secondary, sunflower_until, rows, pole_guard, rescue_col)
		rows = rows or { 3, 2, 4, 1, 5 }
		local pressure, nearest = {}, {}
		local board = w.board
		for _, z in ipairs(w.zombies) do
			if z.state ~= "die" and not z.charmed then
				local row = z.row
				pressure[row] = (pressure[row] or 0) + z.hp
				if not nearest[row] or z.x < nearest[row].x then nearest[row] = z end
			end
		end
		local function plant_in(kind, col, row, back_only)
			return w:plant(col, row, kind) or w:plant(col - 1, row, kind)
				or not back_only and w:plant(col + 1, row, kind)
		end
		if pole_guard == "tallnut" then
			-- 在舞王撑杆起跳前补高坚果，避免它进入后排后召唤伴舞。
			for _, z in ipairs(w.zombies) do
				if z.kind == "DancerPolZombie" and z.state == "walk" and not z.charmed
					and not z.vaulted and not z.vault_blocked and z.x < board:col_center(11) then
					for col = 6, 3, -1 do
						if z.x > board:col_center(col + 1.15) then
							local wall = w:plant_at(col, z.row)
							if wall and wall.kind == "WallNut" then
								if w:plant(col, z.row, "TallNut") or Fertilizer.use(w, col, z.row) then return end
							elseif not wall and w.sun >= 175 and w:plant(col, z.row, "WallNut") then return end
						end
					end
				end
			end
		end
		if pole_guard then
			-- 优先处理已经用完割草机的行，冻结可以种在其他行的空位。
			for _, row in ipairs(rows) do
				local z = nearest[row]
				if z and w.mowers[row].used and z.x < board:col_center(rescue_col or 4) then
					-- 伴舞可能直接落到草坪左侧，靠最左格的锤击范围仍能拦截。
					local strike_x = math.max(math.ceil(board.left), math.floor(z.x))
					if w:hammer(strike_x, math.floor(z.y - board.ch * 0.45)) then return end
					local col = math.max(1, math.floor((z.x - board.left) / board.cw) + 1)
					for _, r in ipairs({ row, row - 1, row + 1 }) do
						if plant_in("CherryBomb", col, r) or plant_in("DoomShroom", col, r) then return end
					end
					if z.freeze_timer <= 0 and w:affordable("IceShroom") then
						for _, r in ipairs(rows) do
							for c = 6, 9 do
								if w:plant(c, r, "IceShroom") then return end
							end
						end
					end
				end
			end
		end
		local buy_wall = not pole_guard or w.sun >= 180
		-- 毁灭菇卡冷却较长：撑杆关的紧急救援之后再优先把第 3 列的大喷菇升级成
		-- 毁灭大喷菇，否则冷却会被后面高压力行的应急种植抢走，整行输出断档。
		for _, row in ipairs(rows) do
			local fume = w:plant_at(3, row)
			if fume and fume.kind == "FumeShroom" and w:plant(3, row, "DoomShroom") then
				return
			end
		end
		for _, row in ipairs(rows) do
			local z = nearest[row]
			if z then
				for _, col in ipairs({ 3, 4, 1, 2 }) do
					local gun = w:plant_at(col, row)
					if gun and gun.kind == "DoomFume" and z.x > gun.x + 10
						and (z.x < board:col_center(7.3) or pressure[row] >= 2000) then
						if w:fire_doom_fume(col, row) then return end
						if z.x < board:col_center(6.1) and Fertilizer.use(w, col, row) then return end
					end
				end
				local col = math.floor((z.x - board.left) / board.cw) + 1
				if col <= 5 then
					if col <= 2 then
						if w:hammer(math.floor(z.x), math.floor(z.y - board.ch * 0.45)) then return end
						if plant_in("HypnoShroom", col, row) then return end
					end
					if z.hp >= 680 and plant_in("HypnoShroom", col - 1, row, true) then return end
					if (col <= 3 or pressure[row] >= 550) and plant_in("CherryBomb", col, row) then return end
					if (col <= 3 or pressure[row] >= 1000) and plant_in("DoomShroom", col, row) then return end
					if col <= 3 then
						if plant_in("IceShroom", col, row) then return end
						if w:plant(col - 1, row, "TallNut") or w:plant(col - 1, row, "WallNut") then return end
					end
				end
			end
		end
		-- 先用零费小喷菇叠阳光菇，主副卡各有一次独立机会。
		local function puff(col, row)
			return w:plant(col, row, "SmallPuff") or w:plant(col, row, "SmallPuff", puff_secondary)
		end
		for _, row in ipairs(rows) do
			local at = w:plant_at(2, row)
			if at and at.kind == "SmallPuff" and at.on and at.on.on then
				if w:plant(2, row, "SunFlower") then return end
			elseif (not at or at.kind == "SmallPuff") and puff(2, row) then return end
		end
		for _, row in ipairs(rows) do
			if w.time < sunflower_until and w:plant(1, row, "SunFlower") then return end
			if w.time >= sunflower_until and w.sun >= 175 and w:plant(1, row, "FumeShroom") then return end
		end
		for _, row in ipairs(rows) do
			local z = nearest[row]
			if z and z.x < board:col_center(9) then
				local fume = w:plant_at(3, row)
				if fume and fume.kind == "FumeShroom" and w:plant(3, row, "DoomShroom") then return end
				if not fume and w:plant(3, row, "FumeShroom") then return end
				if buy_wall and w:plant(5, row, "WallNut") then return end
				if (pole_guard ~= "tallnut" or w.sun >= 270) and w:plant(5, row, "TallNut") then return end
				if w:plant(4, row, "WallNut") or w:plant(4, row, "TallNut") then return end
				if z.x > board:col_center(5) + 60 and puff(5, row) then return end
			end
		end
		for _, row in ipairs(rows) do
			local fume = w:plant_at(3, row)
			if fume and fume.kind == "FumeShroom" and w:plant(3, row, "DoomShroom") then return end
			if not fume and w:plant(3, row, "FumeShroom") then return end
		end
		for _, row in ipairs(rows) do
			local p = w:plant_at(4, row)
			if p and p.kind == "Melonpult" and w:plant(4, row, "IceShroom") then return end
			if not p and w:plant(4, row, "Melonpult") then return end
		end
		for _, row in ipairs(rows) do
			local fume = w:plant_at(4, row)
			if fume and fume.kind == "FumeShroom" and w:plant(4, row, "DoomShroom") then return end
			if not fume and w:plant(4, row, "FumeShroom") then return end
			if fume and fume.kind == "FumeShroom" and w:plant(4, row, "IceShroom") then return end
		end
		for _, row in ipairs(rows) do
			if buy_wall and w:plant(5, row, "WallNut") then return end
			for _, col in ipairs({ 5, 4 }) do
				if w:plant(col, row, "TallNut") then return end
				local wall = w:plant_at(col, row)
				if wall and wall.hp < wall.max_hp * 0.45 and Fertilizer.use(w, col, row) then return end
			end
			local z = nearest[row]
			if z and z.x > board:col_center(5) + 60 and puff(5, row) then return end
		end
		for _, row in ipairs(rows) do
			local p = w:plant_at(1, row)
			if p and p.kind == "SunFlower" and w:plant(1, row, "SunFlower") then return end
			if p and p.kind == "TwinFlower" and w:plant(1, row, "WallNut") then return end
		end
	end

	local function late_night_picks(stage, replay)
		local deck = {
			SunFlower = true, CherryBomb = true, WallNut = true, TallNut = true,
			SmallPuff = true, FumeShroom = true, IceShroom = true, DoomShroom = true,
			HypnoShroom = not replay, Melonpult = replay,
		}
		local picks = {}
		local puff_secondary
		local cleared = stage - 1 + (replay and 45 or 0)
		for index, card in ipairs(Adventure.cards(cleared, stage)) do
			if deck[card.kind] and (not card.secondary or card.kind == "SmallPuff") then
				picks[#picks + 1] = index
				if card.secondary then puff_secondary = #picks end
			end
		end
		return picks, assert(puff_secondary)
	end

	local function finish_late_night(battle, puff_secondary, sunflower_until, rows, pole_guard, rescue_col)
		finish_adventure(battle, nil, function(w)
			defend_late_night(w, puff_secondary, sunflower_until or 70, rows, pole_guard, rescue_col)
		end)
	end
	Save.reset()
	local fourteenth_battle = setmetatable({}, { __index = Battle })
	fourteenth_battle:enter(app, { adventure_stage = 14, picks = { 1, 3, 5, 7, 9, 19, 21, 23, 27 } })
	local night14 = fourteenth_battle.world
	check("第 14 关接续夜战，开局 150 阳光，两旗且可选胆小菇",
		night14.board.key == "Night" and night14.sun == 150 and flag_count(night14) == 2
		and fourteenth_battle.hud.cards[9].kind == "ScaredyShroom")
	finish_adventure(fourteenth_battle, nil, defend_classic_night)
	check("第 14 关通关后解锁寒冰菇", first_reward(fourteenth_battle) == "IceShroom"
		and Save.adventure_cleared() == 14)
	click_button(fourteenth_battle, fourteenth_battle.result_buttons[1])
	check("第 14 关下一关按钮打开第 15 关选卡", SWITCH and SWITCH.name == "seed_select"
		and SWITCH.params.adventure_stage == 15)

	do
		Save.reset()
		local battle = setmetatable({}, { __index = Battle })
		local stage = { adventure_stage = 15, picks = { 1, 3, 5, 7, 9, 19, 21, 23, 27, 29 } }
		battle:enter(app, stage)
		battle.intro_active = false
		battle:frame(app, 0)
		local world = battle.world
		local lesson = world.level.night_lesson
		check("第 15 关有冻结教学界面、两旗且可选寒冰菇",
			world.board.key == "Night" and world.sun == 150 and flag_count(world) == 2 and #world.plants == 0
			and battle.hud.cards[10].kind == "IceShroom" and battle.lesson_panel)
		while world.time + 1e-9 < 4 do battle.host:advance() end
		local demos = {}
		for _, zombie in ipairs(world.zombies) do demos[#demos + 1] = zombie end
		local configured, occupied = 0, 0
		for _, item in ipairs(lesson.plants) do
			local plant = world:plant_at(item.col, item.row)
			if not world:feature_at(item.col, item.row) then
				configured = configured + 1
			end
			if plant and plant.kind == item.id then occupied = occupied + 1 end
		end
		check("第 4 秒只在无墓碑的演示格种植，并投放三只路障",
			world.night_lesson == 2 and configured < #lesson.plants and occupied == configured
			and #world.plants == occupied and #demos == 3 and world.next_wave == 1
			and demos[1].kind == "ConeZombie" and demos[2].kind == "ConeZombie" and demos[3].kind == "ConeZombie")
		local frozen = false
		for _ = 1, 60 * 120 do
			battle.host:advance()
			for _, zombie in ipairs(demos) do
				if zombie.freeze_cap == 200 and zombie.freeze_timer > 0 then frozen = true end
			end
			if world.night_lesson == 3 or world.state ~= "playing" then break end
		end
		check("演示可自动冻住一个目标，三只路障退出后才进入说明",
			frozen and world:alive_zombies() == 0 and world.night_lesson == 3 and world.next_wave == 1)
		local item = lesson.plants[1]
		local demo = assert(world:plant_at(item.col, item.row))
		check("用手套移走的示范植物可带入战斗", world:move_plant(item.col, item.row, 1, 1))
		for _ = 1, 240 do battle.host:advance() end
		check("清场说明四秒后清理原演示格并开始五秒倒计时",
			world.night_lesson == 4 and world.wave_clock.countdown == 5
			and #world.plants == 1 and world:plant_at(1, 1) == demo)
		for _ = 1, 299 do battle.host:advance() end
		check("第 15 关首波等待未满五秒时仍无常规敌人", world.next_wave == 1)
		battle.host:advance()
		check("第 15 关首波计时满五秒后进入正式夜战", world.next_wave == 2 and not world.night_lesson)
		battle:enter(app, stage)
		finish_adventure(battle, nil, function(w) defend_classic_night(w, true) end)
		check("第 15 关通关后解锁毁灭菇", first_reward(battle) == "DoomShroom"
			and Save.adventure_cleared() == 15 and Adventure.cards(15)[31].kind == "DoomShroom", battle.world.state)
	end

	Save.reset()
	local sixteenth_battle = setmetatable({}, { __index = Battle })
	local sixteenth = { adventure_stage = 16, picks = { 1, 3, 5, 7, 19, 21, 23, 27, 31 } }
	sixteenth_battle:enter(app, sixteenth)
	local night16 = sixteenth_battle.world
	check("第 16 关初始 150 阳光，三旗并可带毁灭菇",
		night16.sun == 150 and night16.board.key == "Night" and flag_count(night16) == 3
		and sixteenth_battle.hud.cards[9].kind == "DoomShroom")
	sixteenth_battle.intro_active = false
	sixteenth_battle:frame(app, 0.25)
	check("第 16 关开场提示期间计时继续，可操作卡片",
		sixteenth_battle.toast and sixteenth_battle.level.opening_hint == "adventure.doom_lesson"
		and night16.time > 0 and night16.next_wave == 1)
	night16.sun = 200
	local plant_x, plant_y = night16.board:col_center(3), night16.board:row_bottom(4) - night16.board.ch / 2
	for _, kind in ipairs({ "FumeShroom", "DoomShroom" }) do
		for _, card in ipairs(sixteenth_battle.hud.cards) do
			if card.kind == kind then
				sixteenth_battle:mouse_button(app, 0, 1, card.x + card.w / 2, card.y + card.h / 2)
				break
			end
		end
		sixteenth_battle:mouse_button(app, 0, 1, plant_x, plant_y)
		sixteenth_battle.host:advance()
	end
	local doom_fume = night16:plant_at(3, 4)
	check("第 16 关从卡槽叠种后得到毁灭大喷菇", doom_fume and doom_fume.kind == "DoomFume"
		and night16.sun == 0)
	local practice = night16:spawn_zombie("ConeZombie", 4)
	practice.x = night16.board:col_center(9)
	sixteenth_battle:mouse_button(app, 0, 1, plant_x, plant_y)
	for _ = 1, 20 do sixteenth_battle.host:advance() end
	check("点击第 16 关毁灭大喷菇后先播放动作", practice.hp == practice.max_hp)
	sixteenth_battle.host:advance()
	check("第 16 关手动喷击击中远处同行目标", practice.state == "die" and night16:plant_at(3, 4) == doom_fume)
	local picks16, puff16 = late_night_picks(16)
	sixteenth_battle:enter(app, { adventure_stage = 16, picks = picks16 })
	finish_late_night(sixteenth_battle, puff16)
	check("通关第 16 关可选择僵尸盲盒主副卡", first_reward(sixteenth_battle) == "PresentZombie"
		and Save.adventure_cleared() == 16 and Adventure.cards(16)[33].cost == -100
		and Adventure.cards(16)[34].cost == -200)

	Save.reset()
	local seventeenth_battle = setmetatable({}, { __index = Battle })
	seventeenth_battle:enter(app, { adventure_stage = 17, picks = { 7, 15 } })
	local helmet_lesson = seventeenth_battle.world
	seventeenth_battle.intro_active = false
	seventeenth_battle:frame(app, 0.25)
	check("第 17 关开场提醒橄榄帽用法，首波计时继续",
		seventeenth_battle.toast and helmet_lesson.time > 0
		and seventeenth_battle.level.opening_hint == "adventure.helmet_lesson")
	local board = helmet_lesson.board
	local nut_x, nut_y = board:col_center(4), board:row_bottom(2) - board.ch / 2
	wait_for_card(helmet_lesson, "TallNut")
	helmet_lesson.sun = 200
	for _, card in ipairs(seventeenth_battle.hud.cards) do
		seventeenth_battle:mouse_button(app, 0, 1, card.x + card.w / 2, card.y + card.h / 2)
		seventeenth_battle:mouse_button(app, 0, 1, nut_x, nut_y)
		seventeenth_battle.host:advance()
	end
	local tall = helmet_lesson:plant_at(4, 2)
	check("高坚果冷却完成后可从卡槽叠种", tall and tall.kind == "TallNut")
	local carrier = helmet_lesson:spawn_zombie("TallNutFootballZombie", 2)
	carrier.x = board:col_center(8)
	helmet_lesson.projectiles = {
		{ kind = "pea", row = 2, x = carrier.x - 14, y = carrier.y - 45, dmg = carrier.hp - 89 },
	}
	helmet_lesson:update_projectiles(1 / 60)
	local helmet = helmet_lesson.equipment[1]
	check("第 17 关敌人掉出可点击的橄榄帽", helmet and helmet.kind == "helmet")
	if helmet then
		seventeenth_battle:mouse_button(app, 0, 1, helmet.x, board:screen_y(helmet.x, helmet.y))
		seventeenth_battle.host:advance()
		check("实战点击地上的橄榄帽可拾取", helmet_lesson.held_equipment[1] == helmet)
		local sun = helmet_lesson.sun
		seventeenth_battle:mouse_button(app, 0, 1, nut_x, nut_y)
		seventeenth_battle.host:advance()
		local armored = helmet_lesson:plant_at(4, 2)
		check("实战把帽子放到高坚果上即可免费融合", armored and armored.kind == "TallNutFootball"
			and not helmet_lesson.held_equipment[1] and helmet_lesson.sun == sun)
	end
	check("重玩第 17 关仍显示橄榄帽提示",
		assert(Adventure.plan(17, 17, { 15 })).opening_hint == "adventure.helmet_lesson")

	local night17_picks = { 3, 5, 7, 19, 21, 23, 27, 31, 33, 34 }
	seventeenth_battle:enter(app, { adventure_stage = 17, picks = night17_picks })
	local night17 = seventeenth_battle.world
	check("第 17 关继续夜战三旗，盲盒进入出战卡槽", night17.board.key == "Night"
		and flag_count(night17) == 3 and seventeenth_battle.hud.cards[9].kind == "PresentZombie")
	seventeenth_battle:do_cmd { k = "plant", p = "PresentZombie", col = 3, row = 3, card = 9 }
	seventeenth_battle.host:advance()
	check("实战放下盲盒加 100 阳光并生成敌人，副卡仍可用", night17.sun == 250
		and night17.zombies[1].kind == "RandomPlusZombie" and night17:cooldown_left("PresentZombie", 9) > 49
		and night17:can_plant(4, 3, "PresentZombie", false, 10))
	seventeenth_battle:do_cmd { k = "plant", p = "PresentZombie", col = 4, row = 3, card = 10 }
	seventeenth_battle.host:advance()
	check("盲盒副卡加 200 阳光并独立冷却", night17.sun == 450 and #night17.zombies == 2
		and night17:cooldown_left("PresentZombie", 10) > 49)
	-- 选卡与使用盲盒已验，整关另用常规守法通关。
	local picks17, puff17 = late_night_picks(17)
	seventeenth_battle:enter(app, { adventure_stage = 17, picks = picks17 })
	-- 无割草机的行提前控场，给伴舞突破后的补种留出时间。
	finish_late_night(seventeenth_battle, puff17, nil, nil, "tallnut", 5.5)
	check("第 17 关通关解锁忧郁菇", first_reward(seventeenth_battle) == "GloomShroom"
		and Save.adventure_cleared() == 17)

	Save.reset()
	local eighteenth_battle = setmetatable({}, { __index = Battle })
	local night18_picks = { 3, 5, 7, 19, 21, 23, 27, 29, 31, 35 }
	eighteenth_battle:enter(app, { adventure_stage = 18, picks = night18_picks })
	local night18 = eighteenth_battle.world
	eighteenth_battle.intro_active = false
	eighteenth_battle:frame(app, 0.25)
	check("第 18 关开场紫卡提示不暂停，草坪没有预置植物",
		eighteenth_battle.toast and night18.time > 0 and #night18.plants == 0
		and eighteenth_battle.level.opening_hint == "adventure.gloom_lesson")
	check("第 18 关三旗，忧郁菇主卡开场冷却",
		flag_count(night18) == 3 and eighteenth_battle.hud.cards[10].kind == "GloomShroom"
		and night18:cooldown_left("GloomShroom", 10) > 29)
	-- 单独核对两张卡的真实结算，整关测试仍从 150 阳光的空场开局。
	wait_for_card(night18, "GloomShroom")
	check("忧郁菇主卡只能升级已有大喷菇", not night18:can_plant(5, 3, "GloomShroom"))
	night18.sun = 200
	local upgrade_x = night18.board:col_center(5)
	local upgrade_y = night18.board:row_bottom(3) - night18.board.ch / 2
	for _, index in ipairs({ 5, 10 }) do
		local card = eighteenth_battle.hud.cards[index]
		eighteenth_battle:mouse_button(app, 0, 1, card.x + card.w / 2, card.y + card.h / 2)
		eighteenth_battle:mouse_button(app, 0, 1, upgrade_x, upgrade_y)
		eighteenth_battle.host:advance()
	end
	local purple_cd = night18:cooldown_left("GloomShroom", 10)
	check("玩家先种大喷菇再支付 125 阳光升级，忧郁菇进入 30 秒冷却", night18.sun == 0
		and night18:plant_at(5, 3).kind == "GloomShroom"
		and purple_cd > 29.98 and purple_cd <= 30)
	local picks18, puff18 = late_night_picks(18)
	eighteenth_battle:enter(app, { adventure_stage = 18, picks = picks18 })
	-- 两条边路缺少相邻火力支援，先布置第一、五行。
	finish_late_night(eighteenth_battle, puff18, nil, { 1, 5, 3, 2, 4 })
	check("第 18 关通关解锁睡莲，重启后保留", first_reward(eighteenth_battle) == "LilyPad")
	Save.reset()
	check("读档可选睡莲", Save.adventure_cleared() == 18 and Adventure.cards(18)[37].kind == "LilyPad")

	local function pool_defense(w)
		for _, row in ipairs({ 2, 5, 1, 6 }) do
			if w:plant(1, row, "SunFlower") then
				return
			end
		end
		for _, zombie in ipairs(w.zombies) do
			local col, row = w.board:cell_at(zombie.x - 65, zombie.y - 1)
			if col and zombie.state ~= "die" and not zombie.charmed then
				if zombie.kind == "SnorkleZombie" then
					if w:plant(col, row, "Squash") or w:plant(col, row, "LilyPad") then
						return
					end
				elseif zombie.kind == "FootballZombie" then
					if w:plant(col, row, "Squash") or w:plant(col, row, "CherryBomb") then
						return
					end
				end
			end
		end
		for _, zombie in ipairs(w.zombies) do
			if zombie.state ~= "die" and not zombie.charmed then
				local row = zombie.row
				for col = 2, 4 do
					local existing = w:plant_at(col, row)
					if not existing and w.board:is_water(row, col) and w:plant(col, row, "LilyPad") then
						return
					end
					if (not existing or existing.layer == "Lily") and w:plant(col, row, "PeaShooter") then
						return
					end
				end
			end
		end
	end

	local function adventure_pool_picks(stage, replay)
		local deck = { PeaShooter = true, SunFlower = true, CherryBomb = true,
			WallNut = true, LilyPad = true, DoomShroom = true }
		if replay then
			deck.Squash, deck.Melonpult, deck.IceShroom = true, true, true
		else
			deck.Squash, deck.PotatoMine = stage >= 20, true
		end
		if stage >= 22 then
			deck.Tanglekelp = true
			deck.Jalapeno = stage >= 23 or replay
			deck.DoomShroom = stage == 22 and not replay
			if replay then
				deck.ThreePeater, deck.WallNut, deck.IceShroom = true, nil, nil
				if stage == 24 then
					-- 水路保留两张缠绕海草，陆路用地刺拦车，给后排留下输出时间。
					deck.Caltrop, deck.Squash = true, nil
				end
			elseif stage == 24 then
				deck.Caltrop, deck.PotatoMine = true, nil
			end
		end
		local picks = {}
		local lily_secondary, sun_secondary, kelp_secondary
		local cleared = stage - 1 + (replay and 45 or 0)
		for index, card in ipairs(Adventure.cards(cleared, stage)) do
			local kind = card.kind
			local secondary = (kind == "LilyPad" and (stage <= 21 or not replay))
				or (kind == "SunFlower" and stage <= 21 and not replay)
				or (kind == "Tanglekelp" and stage >= 22 and replay)
			if deck[kind] and (not card.secondary or secondary) then
				picks[#picks + 1] = index
				if card.secondary then
					if kind == "LilyPad" then lily_secondary = #picks end
					if kind == "SunFlower" then sun_secondary = #picks end
					if kind == "Tanglekelp" then kelp_secondary = #picks end
				end
			end
		end
		return picks, lily_secondary, sun_secondary, kelp_secondary
	end

	-- 先用土豆雷争取布置产阳光植物的时间。陆路与水路各留一列主火力。
	local function defend_opening_pool(w, lily_secondary, sun_secondary)
		local board = w.board
		local nearest, pressure, snorkle = {}, {}, {}
		for _, z in ipairs(w.zombies) do
			if z.state ~= "die" and not z.charmed then
				local row = z.row
				pressure[row] = (pressure[row] or 0) + z.hp
				if not nearest[row] or z.x < nearest[row].x then nearest[row] = z end
				if z.kind == "SnorkleZombie" then snorkle[row] = true end
			end
		end
		local function pad(col, row)
			return w:plant(col, row, "LilyPad") or w:plant(col, row, "LilyPad", lily_secondary)
		end
		local function place(col, row, kind)
			local target = w:plant_at(col, row)
			if not target and board:is_water(row, col) then
				return pad(col, row)
			end
			return w:plant(col, row, kind)
		end
		local rows = { 2, 5, 1, 6, 3, 4 }
		for _, row in ipairs(rows) do
			local z = nearest[row]
			if z and z.x < board:col_center(6) then
				local col = math.max(1, math.floor((z.x - board.left) / board.cw) + 1)
				if (pressure[row] > 650 or col <= 3) then
					for _, r in ipairs({ row, row - 1, row + 1 }) do
						if w:plant(col, r, "CherryBomb") or w:plant(col - 1, r, "CherryBomb") then return end
					end
				end
				if pressure[row] > 1450 or col <= 3 then
					for _, r in ipairs({ row, row - 1, row + 1 }) do
						if w:plant(col, r, "DoomShroom") or w:plant(col - 1, r, "DoomShroom") then return end
					end
				end
				if z.hp > 400 or snorkle[row] or col <= 4 then
					if w:plant(col - 1, row, "Squash") or w:plant(col, row, "Squash") then return end
					if snorkle[row] and (w:plant(5, row, "PotatoMine") or w:plant(4, row, "PotatoMine")) then return end
					if w:hammer(math.floor(z.x), math.floor(z.y - board.ch * 0.45)) then return end
				end
				if (col <= 5 or snorkle[row]) and place(math.min(4, col - 1), row, "WallNut") then return end
			end
		end
		for _, row in ipairs(rows) do
			local z = nearest[row]
			if z and z.x > board:col_center(6.5) and not board:is_water(row, 3)
				and w:plant(3, row, "PotatoMine") then return end
			local shooter = w:plant_at(3, row)
			if z and z.x < board:col_center(8.5) and (not shooter or shooter.layer == "Lily") then
				if place(3, row, "Melonpult") or place(3, row, "PeaShooter") then return end
			end
		end
		for _, row in ipairs(rows) do
			if w.time < 30 and not board:is_water(row, 1) then
				if w:plant(1, row, "SunFlower") then return end
				if sun_secondary and not w:plant_at(1, row)
					and w:plant(1, row, "SunFlower", sun_secondary) then return end
			end
		end
		for _, row in ipairs(rows) do
			if w.time >= 30 and place(1, row, "SunFlower") then return end
		end
		for _, row in ipairs(rows) do
			if w:plant(2, row, "SunFlower") then return end
		end
		for _, row in ipairs(rows) do
			if nearest[row] and place(3, row, "PeaShooter") then return end
		end
		for _, row in ipairs(rows) do
			local col = 2
			local attacker = w:plant_at(col, row)
			if attacker and attacker.kind == "Melonpult" and w:plant(col, row, "IceShroom") then return end
			if nearest[row] and (place(col, row, "Melonpult") or place(col, row, "PeaShooter")) then return end
		end
		for _, row in ipairs(rows) do
			local front = w:plant_at(5, row)
			if front and front.hp < front.max_hp * 0.4 and Fertilizer.use(w, 5, row) then return end
			if nearest[row] and place(5, row, "WallNut") then return end
			if nearest[row] and front and front.kind == "WallNut" and w:plant(5, row, "PotatoMine") then return end
		end
		for _, row in ipairs(rows) do
			if nearest[row] and w:plant(4, row, "PotatoMine") then return end
			if w.sun > 225 and place(4, row, "PeaShooter") then return end
		end
	end

	local function defend_pool_vehicles(w, lily_secondary, kelp_secondary)
		if w.kelp_lesson or w.heat_lesson then return end
		local board = w.board
		for _, z in ipairs(w.zombies) do
			if z.state ~= "die" and not z.charmed and z.x < board:col_center(10.4) then
				local row = z.row
				local col = math.min(board.cols, math.floor((z.x - board.left) / board.cw) + 1)
				if z.kind == "SubmarineZombie" then
					if w:plant(col - 1, row, "Tanglekelp") or w:plant(col, row, "Tanglekelp") then return end
					if kelp_secondary and (w:plant(col - 1, row, "Tanglekelp", kelp_secondary)
						or w:plant(col, row, "Tanglekelp", kelp_secondary)) then return end
					if w:plant(col - 1, row, "Squash") then return end
					if z.x < board:col_center(5) then
						for _, bank in ipairs({ row == 3 and 2 or 5, row == 3 and 4 or 3 }) do
							if w:plant(col - 1, bank, "CherryBomb") or w:plant(col, bank, "CherryBomb") then return end
						end
						if w:plant(col, row, "Jalapeno") or w:plant(col - 1, row, "Jalapeno") then return end
					end
				elseif z.kind == "DriverZombie" or z.kind == "SuperDriver" then
					if w:plant(col - 1, row, "Caltrop") or w:plant(col - 2, row, "Caltrop") then return end
					if z.x < board:col_center(8.5) then
						for target = 4, 1, -1 do
							if w:plant(target, row, "Jalapeno") then return end
						end
						if w:plant(col - 1, row, "Squash") or w:plant(col, row, "Squash") then return end
					end
				end
			end
		end
		if kelp_secondary and w.time >= 38 and w.sun >= 290 then
			for _, row in ipairs({ 3, 4 }) do
				for _, col in ipairs({ 3, 2, 4 }) do
					local p = w:plant_at(col, row)
					if p and p.kind == "Tanglekelp" and w:plant(col, row, "ThreePeater") then return end
					if not p and (w:plant(col, row, "Tanglekelp") or w:plant(col, row, "Tanglekelp", kelp_secondary)) then return end
				end
			end
		end
		defend_opening_pool(w, lily_secondary)
	end

	local function finish_adventure_pool(battle, lily_secondary, sun_secondary, kelp_secondary)
		finish_adventure(battle, nil, function(w)
			if battle.adventure_stage >= 22 then
				defend_pool_vehicles(w, lily_secondary, kelp_secondary)
			else
				defend_opening_pool(w, lily_secondary, sun_secondary)
			end
		end)
	end

	local i18n = require "src.ui.i18n"
	do
		local pool_picker = setmetatable({}, { __index = SeedSelect })
		pool_picker:enter(app)
		pool_picker:frame(app, 0)
		check("第 19 关选卡显示昼间蘑菇价格和短标签",
			pool_picker.stage == 19 and pool_picker.cards[37].kind == "LilyPad"
			and pool_picker.cards[19].cost == 75 and pool_picker.cards[20].cost == 150
			and pool_picker.options[20].label == i18n.t("adventure.secondary_compact", 150)
			and Adventure.cards(18, 18)[20].cost == 0)
		for _, index in ipairs({ 1, 3, 5, 19, 20, 37 }) do
			click_button(pool_picker, pool_picker.options[index])
		end
		click_button(pool_picker, pool_picker.buttons[#pool_picker.buttons])
		local nineteenth_battle = setmetatable({}, { __index = Battle })
		local pool19_params = SWITCH.params
		nineteenth_battle:enter(app, pool19_params)
		local pool19 = nineteenth_battle.world
		nineteenth_battle.intro_active = false
		nineteenth_battle:frame(app, 0.25)
		check("第 19 关显示睡莲提示，首波照常计时", nineteenth_battle.toast
			and nineteenth_battle.level.opening_hint == "adventure.pool_lesson"
			and not nineteenth_battle.tips and pool19.time > 0 and pool19.next_wave == 1)
		check("首个泳池关是 300 阳光、四条陆路两条水路、一旗",
			pool19.sun == 300 and pool19.board.key == "Pool" and pool19.board.rows == 6 and pool19.board.cols == 10
			and pool19:row_all_water(3) and pool19:row_all_water(4) and not pool19:row_has_water(5)
			and flag_count(pool19) == 1)
		check("陆生植物下水前必须有睡莲", not pool19:can_plant(3, 3, "PeaShooter")
			and not pool19:can_plant(3, 2, "LilyPad"))
		nineteenth_battle:do_cmd { k = "plant", p = "LilyPad", col = 3, row = 3, card = 6 }
		nineteenth_battle:do_cmd { k = "plant", p = "SmallPuff", col = 3, row = 3, card = 5 }
		nineteenth_battle.host:advance()
		local puff19 = pool19:plant_at(3, 3)
		check("睡莲承托白天清醒的副卡小喷菇并按选卡价结算",
			puff19 and puff19.on.kind == "LilyPad" and not puff19.asleep and pool19.sun == 125)

		for _ = 1, 60 * 9 do
			pool19:tick(1 / 60)
		end
		check("白天泳池有自动入账的天降阳光", pool19.sun == 150)
		nineteenth_battle:do_cmd { k = "plant", p = "LilyPad", col = 2, row = 4, card = 6 }
		nineteenth_battle:do_cmd { k = "plant", p = "SunFlower", col = 2, row = 4, card = 2 }
		nineteenth_battle.host:advance()
		local sunflower = pool19:plant_at(2, 4)
		check("第 19 关在睡莲上种向日葵会把睡莲染色",
			sunflower and sunflower.kind == "SunFlower" and sunflower.on.lily_crop == "SunFlower")
		local duck_target = pool19:spawn_zombie("NormalZombie", 3)
		duck_target.x = pool19.board:col_center(5)
		for _ = 1, 60 do
			pool19:tick(1 / 60)
		end
		check("白天小喷菇能正常开火", #pool19.projectiles > 0 or duck_target.hp < duck_target.max_hp)
		check("普通僵尸在水路换成泳圈形态", duck_target.kind == "ZombieDuck" and duck_target.row == 3)
		local picks19, lily19, sun19 = adventure_pool_picks(19)
		nineteenth_battle:enter(app, { adventure_stage = 19, picks = picks19 })
		finish_adventure_pool(nineteenth_battle, lily19, sun19)
		check("第 19 关通关解锁窝瓜", first_reward(nineteenth_battle) == "Squash" and Save.adventure_cleared() == 19)

		Save.reset()
		local twentieth_battle = setmetatable({}, { __index = Battle })
		local pool20_params = { adventure_stage = 20, picks = { 1, 3, 5, 37, 39, 7 } }
		twentieth_battle:enter(app, pool20_params)
		local pool20 = twentieth_battle.world
		check("第 20 关泳池一旗，读档可带窝瓜", pool20.board.key == "Pool" and pool20.sun == 300
			and flag_count(pool20) == 1 and twentieth_battle.hud.cards[5].kind == "Squash")
		for _, card_index in ipairs({ 4, 5, 6 }) do
			local card = twentieth_battle.hud.cards[card_index]
			twentieth_battle:do_cmd { k = "plant", p = card.kind, col = 4, row = 3, card = card_index }
			twentieth_battle.host:advance()
		end
		local nut20 = pool20:plant_at(4, 3)
		check("第 20 关实战睡莲上叠种窝瓜和坚果，融合体保留睡莲", nut20 and nut20.kind == "SquashNut"
			and nut20.hp == 4000 and nut20.on and nut20.on.kind == "LilyPad" and nut20.on.occupant == nut20)
		twentieth_battle:enter(app, pool20_params)
		pool20 = twentieth_battle.world
		for _, card_index in ipairs({ 6, 5 }) do
			local card = twentieth_battle.hud.cards[card_index]
			twentieth_battle:do_cmd { k = "plant", p = card.kind, col = 4, row = 1, card = card_index }
			twentieth_battle.host:advance()
		end
		check("第 20 关陆地上先种坚果再种窝瓜也能融合", pool20:plant_at(4, 1)
			and pool20:plant_at(4, 1).kind == "SquashNut")
		local picks20, lily20, sun20 = adventure_pool_picks(20)
		twentieth_battle:enter(app, { adventure_stage = 20, picks = picks20 })
		finish_adventure_pool(twentieth_battle, lily20, sun20)
		check("第 20 关通关解锁三线射手", first_reward(twentieth_battle) == "ThreePeater" and Save.adventure_cleared() == 20)

		Save.reset()
		local next_picker = setmetatable({}, { __index = SeedSelect })
		next_picker:enter(app)
		next_picker:frame(app, 0)
		local twenty_first_battle = setmetatable({}, { __index = Battle })
		twenty_first_battle:enter(app, { adventure_stage = 21, picks = { 1, 3, 5, 37, 39, 41 } })
		local pool21 = twenty_first_battle.world
		check("第 21 关泳池两旗，新增三线射手的主副卡都在选卡范围内",
			pool21.board.key == "Pool" and flag_count(pool21) == 2 and next_picker.stage == 21
			and next_picker.cards[41].cost == 275 and next_picker.cards[42].cost == 550
			and next_picker.options[42].y + next_picker.options[42].h <= 848)
		twenty_first_battle:do_cmd { k = "plant", p = "LilyPad", col = 2, row = 3, card = 4 }
		twenty_first_battle:do_cmd { k = "plant", p = "ThreePeater", col = 2, row = 3, card = 6 }
		twenty_first_battle.host:advance()
		check("第 21 关可用起始阳光在睡莲上部署三线射手",
			pool21.sun == 0 and pool21:plant_at(2, 3).kind == "ThreePeater")
		local picks21, lily21, sun21 = adventure_pool_picks(21)
		twenty_first_battle:enter(app, { adventure_stage = 21, picks = picks21 })
		finish_adventure_pool(twenty_first_battle, lily21, sun21)
		check("第 21 关通关解锁缠绕水草", first_reward(twenty_first_battle) == "Tanglekelp")
		Save.reset()
		check("重启后缠绕水草仍在可选卡池", Save.adventure_cleared() == 21 and Adventure.cards(21)[43].kind == "Tanglekelp")
	end

	local PoolAdventure = require "tests.lib.pool_adventure"
	for offset, reward in ipairs({ "Jalapeno", "Caltrop", "TorchWood" }) do
		local stage = 21 + offset
		local select = setmetatable({}, { __index = SeedSelect })
		select:enter(app)
		select:frame(app, 0)
		local picks, lily_secondary = adventure_pool_picks(stage)
		local unlocked = { "Tanglekelp", "Jalapeno", "Caltrop" }
		check(("读档接续第 %d 关并带入新解锁植物"):format(stage),
			select.stage == stage and select.cards[41 + 2 * offset].kind == unlocked[offset])
		for _, index in ipairs(picks) do
			click_button(select, select.options[index])
		end
		click_button(select, select.buttons[#select.buttons])
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, SWITCH.params)
		local world = battle.world
		check(("第 %d 关初始 300 阳光并按计划刷旗"):format(stage), world.board.key == "Pool"
			and world.sun == 300 and flag_count(world) == (offset == 1 and 2 or 3))
		if stage == 22 then
			check("第 22 关从空场进入水草弹教学", not world.kelp_demo and #world.plants == 0
				and not world.wave_start_time and battle.lesson_panel)
			battle.host:advance()
			check("先布置四株三线水草射手", #world.plants == 4 and world.kelp_lesson == 2)
			for _ = 1, 4 * 60 - 1 do battle.host:advance() end
			check("展示水草射手四秒期间不派兵", #world.zombies == 0 and world.next_wave == 1)
			battle.host:advance()
			local demo = world.kelp_demo
			check("第 22 关随后派出百万韧性的机械海豚",
				demo and demo.kind == "SubmarineZombie" and demo.hp == 1000000 and demo.max_hp == 1000000)
			local replay = World.new(assert(Adventure.plan(22, 66, { 1, 37, 41, 43 }, false)))
			check("二周目第 22 关直接进入守关", not replay.kelp_lesson and #replay.plants == 0
				and replay.wave_start_time == 0 and replay.wave_clock.countdown == 15)
			assert(replay:plant(2, 3, "Tanglekelp", 4))
			assert(replay:plant(2, 3, "ThreePeater", 3))
			check("水路按水草为底座叠种可得三线水草射手", replay:plant_at(2, 3).kind == "Threekelp")
			if demo then
				for _ = 1, 45 * 60 do
					battle.host:advance()
					if world.kelp_lesson == 4 then break end
				end
				check("教学由第三十一次水草弹击毁目标并完整播放退场",
					demo.kelp_hits == 31 and demo.state == "die" and demo.die_timer <= 0
					and world.kelp_lesson == 4 and world.next_wave == 1)
				for _ = 1, 4 * 60 + 5 * 60 - 1 do battle.host:advance() end
				check("收尾四秒加五秒准备，前一帧仍未出波", world.next_wave == 1)
				battle.host:advance()
				check("等待结束后出现第一波", world.next_wave == 2)
			end
		end
		if stage == 23 then
			local kinds = {}
			for _, wave in ipairs(world.level.waves) do
				for _, kind in ipairs(wave.list) do kinds[kind] = true end
			end
			check("第 23 关使用核对过的机械海豚、雪橇车和普通敌人池",
				kinds.SubmarineZombie and kinds.DriverZombie and kinds.PaperZombie and kinds.BucketZombie
				and kinds.ConeZombie and kinds.NormalZombie and not kinds.Dolphinrider)
			local probe = setmetatable({}, { __index = Battle })
			probe:enter(app, { adventure_stage = stage, picks = picks, skip_tips = true })
			local car = probe.world:spawn_zombie("DriverZombie", 2)
			-- 车尾在第八和第九列格心之间，地面层应合并画出末两列。
			car.x = probe.board:col_center(8)
			probe.host:advance()
			local strip = probe.ice_trails[2]
			local original_draw, drawn = strip.draw, 0
			strip.draw = function(self, batch, x, y)
				drawn = drawn + 1
				original_draw(self, batch, x, y)
			end
			probe:frame(app, 0)
			check("第 23 关把相邻两格冰面画成连续冰道", drawn == 1)
		end
		if stage == 24 then
			for _ = 1, 4 * 60 - 1 do battle.host:advance() end
			check("第 24 关先展示四秒提示并暂停常规出波",
				world.heat_lesson == 1 and world.next_wave == 1 and #world.zombies == 0 and battle.lesson_panel)
			battle.host:advance()
			check("提示结束后生成对照用的火焰地刺和普通地刺",
				world.heat_lesson == 2 and world:alive_zombies() == 2
				and world:plant_at(7, 5).kind == "JalaSpike" and world:plant_at(7, 6).kind == "Caltrop")
			local changed, infected = false, false
			for _ = 1, 100 * 60 do
				battle.host:advance()
				if world.heat_lesson == 3 and not changed then
					changed = world:plant_at(4, 5).kind == "CherrySplit"
						and world:alive_zombies() == 30 and world.next_wave == 1
				end
				for _, zombie in ipairs(world.zombies) do
					if world.heat_lesson == 3 and zombie.row == 6 and zombie.red_heat then
						infected = true
					end
				end
				if not world.heat_lesson then break end
			end
			check("红温传入对照行，两段演示清空 32 个目标且不用割草机",
				changed and infected and not world.heat_lesson and world.stats.killed == 32
				and not world.mowers[5].used and not world.mowers[6].used and world.next_wave == 1)
			for _ = 1, 5 * 60 - 1 do battle.host:advance() end
			check("教学清场后保留五秒准备时间", world.next_wave == 1)
			battle.host:advance()
			check("准备时间完毕进入第一波", world.next_wave == 2)
			local replay = World.new(assert(Adventure.plan(24, 68, picks, false)))
			check("二周目第 24 关显示限时红温提示并直接守关",
				#replay.plants == 0 and not replay.heat_lesson and replay.wave_start_time == 0
				and replay.level.opening_hint == "adventure.heat_damage" and replay.wave_clock.countdown == 15)
			local vehicle_wave = { list = { "SuperDriver", "SuperDriver" }, rows = { 1, 2 } }
			replay:set_feature(10, 2, "ice", 30)
			replay:spawn_wave(vehicle_wave)
			check("选中有冰道的行才刷雪橇冰车，干地改刷造冰的雪橇车",
				replay.zombies[1].kind == "DriverZombie" and replay.zombies[2].kind == "SuperDriver")
		end
		finish_adventure_pool(battle, lily_secondary)
		check(("第 %d 关清场后结算奖励 %s"):format(stage, reward),
			world.state == "won" and first_reward(battle) == reward and Save.adventure_cleared() == stage, world.state)
		Save.reset()
	end
	check("重启后第 24 关进度和树桩主副卡保留", Save.adventure_cleared() == 24
		and Adventure.cards(24)[49].kind == "TorchWood" and Adventure.cards(24)[50].secondary)

	for stage = 25, 26 do
		local select = setmetatable({}, { __index = SeedSelect })
		select:enter(app)
		select:frame(app, 0)
		local picks = { 1, 3, 5, 37, 39, 43, 45, 47, stage == 25 and 49 or 51 }
		check(("冒险第 %d 关从存档进入选卡"):format(stage),
			select.stage == stage and Adventure.can_enter(stage, Save.adventure_cleared()))
		check(("第 %d 关双排选卡留足价格宽度"):format(stage), select.options[1].w >= 87)
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, { adventure_stage = stage, picks = picks })
		local w = assert(battle.world)
		check(("冒险第 %d 关配置四十波、四面旗"):format(stage), #w.level.waves == 40 and flag_count(w) == 4 and w.sun == 300)
		if stage == 25 then
			check("第 25 关从空草坪开始，火炬树桩可选", #w.plants == 0
				and w.level.card_slots[9].kind == "TorchWood")
			local kinds = {}
			for _, wave in ipairs(w.level.waves) do
				for _, kind in ipairs(wave.list) do kinds[kind] = true end
			end
			check("第 25 关纳入三叉戟、机械海豚和雪橇冰车",
				kinds.DrownZombie and kinds.SubmarineZombie and kinds.SuperDriver and kinds.DoorZombie
				and kinds.ConeZombie and kinds.BucketZombie and kinds.NormalZombie and not kinds.Dolphinrider)
		else
			check("第 26 关从空草坪开始，已解锁地刺王", #w.plants == 0
				and w.level.card_slots[9].kind == "SpikeRock")
			local kinds = {}
			for _, wave in ipairs(w.level.waves) do
				for _, kind in ipairs(wave.list) do kinds[kind] = true end
			end
			check("第 26 关有普通雪橇车、雪橇冰车、机械海豚和三叉戟",
				kinds.DriverZombie and kinds.SuperDriver and kinds.SubmarineZombie and kinds.DrownZombie
				and kinds.ConeZombie and kinds.BucketZombie and kinds.NormalZombie and not kinds.Dolphinrider)
			battle.intro_active = false
			battle:frame(app, 0)
			check("第 26 关提示显示约十秒，战斗时钟继续",
				not battle.tips and battle.toast == i18n.t("adventure.spikerock_lesson")
				and battle.toast_t > 9.9 and w.time > 0)
			check("重玩第 26 关仍显示开场提示", Adventure.plan(26, 26, picks).opening_hint == w.level.opening_hint
				and w.level.opening_hint ~= nil)
			local x, y = w.board:col_center(6), w.board:row_bottom(5) - w.board.ch / 2
			local function click_plant(index)
				local card = battle.hud.cards[index]
				battle:mouse_button(app, 0, 1, card.x + card.w / 2, card.y + card.h / 2)
				battle:mouse_button(app, 0, 1, x, y)
				battle.host:advance()
			end
			wait_for_card(w, "SpikeRock")
			local before_upgrade = w.sun
			click_plant(9)
			check("第 26 关裸地拒绝地刺王，保留阳光", not w:plant_at(6, 5) and w.sun == before_upgrade)
			click_plant(8)
			click_plant(9)
			local spikes = w:plant_at(6, 5)
			check("第 26 关使用解锁卡片升级自己种下的地刺",
				spikes and spikes.kind == "SpikeRock" and w.sun == before_upgrade - 225)
			w:spawn_wave { list = { "DriverZombie" }, rows = { 5 } }
			local car = w.zombies[1]
			car.x = w.board:col_center(6) + w.board.cw / 2
			battle.host:advance()
			for _ = 1, 16 do battle.host:advance() end
			check("第 26 关地刺王扎胎前车辆和地刺王韧性未变",
				car.hp == car.max_hp and spikes.hp == spikes.max_hp)
			battle.host:advance()
			check("第 26 关地刺王扎破雪橇车轮胎并扣 50 韧性", car.state == "die" and spikes.hp == 400)
		end
		for _, index in ipairs(PoolAdventure.picks(stage, false)) do
			click_button(select, select.options[index])
		end
		click_button(select, select.buttons[#select.buttons])
		battle:enter(app, SWITCH.params)
		w = battle.world
		finish_adventure(battle, nil, function(world)
			PoolAdventure.defend_pick_stage(world, stage)
		end)
		local reward = stage == 25 and "SpikeRock" or nil
		check(("冒险第 %d 关清场、奖励及进度结算"):format(stage),
			w.state == "won" and first_reward(battle) == reward and Save.adventure_cleared() == stage, w.state)
		Save.reset()
	end

	local late_picker = setmetatable({}, { __index = SeedSelect })
	SWITCH = nil
	late_picker:enter(app)
	check("第 27 关从冒险入口直接开启传送带", SWITCH and SWITCH.name == "battle"
		and SWITCH.params.adventure_stage == 27 and not SWITCH.params.picks
		and not Adventure.plan(27, 25) and not Adventure.plan(27, 26, { 1 }))
	local belt_battle = setmetatable({}, { __index = Battle })
	belt_battle:enter(app, SWITCH.params)
	local belt_world = belt_battle.world
	check("第 27 关有四十波、四次旗波且最后一次收官",
		#belt_world.level.waves == 40 and flag_count(belt_world) == 4
		and belt_world.level.waves[#belt_world.level.waves].big
		and belt_world.level.waves[#belt_world.level.waves].final)
	local belt_enemies = {}
	for _, wave in ipairs(belt_world.level.waves) do
		for _, kind in ipairs(wave.list) do belt_enemies[kind] = true end
	end
	check("第 27 关从无预植的草坪开始，包含九种常规敌人",
		#belt_world.plants == 0 and not belt_battle.tips and not belt_enemies.BucketZombie
		and belt_enemies.NormalZombie and belt_enemies.ConeZombie and belt_enemies.SnorkleZombie
		and belt_enemies.Dolphinrider and belt_enemies.SubmarineZombie and belt_enemies.DriverZombie
		and belt_enemies.SuperDriver and belt_enemies.DrownZombie and belt_enemies.ElitePaperZombie)
	local belt_pool = belt_world.level.conveyor.list
	check("第 27 关睡莲和三线射手各占两个抽卡位置，地刺可抽取",
		table.concat(belt_pool, ",") == "LilyPad,LilyPad,Squash,ThreePeater,ThreePeater,TorchWood,Jalapeno,Caltrop,Tanglekelp,WallNut")
	check("第 27 关开场传送带为空", belt_world.sun == 0 and #belt_world.conveyor.items == 0)
	belt_world:tick(1 / 60)
	check("传送带战斗首帧送出第一张卡，HUD 能选中它", #belt_world.conveyor.items == 1
		and belt_battle.hud:card_at(305, 40, belt_world) == 1)
	local belt_level = belt_world.level
	local same_seed = require("src.battle.world").new(belt_level)
	same_seed:tick(1 / 60)
	check("传送带同一种子生成同一张卡且散列一致", same_seed:hash() == belt_world:hash())
	for _ = 1, 179 do same_seed:tick(1 / 60) end
	check("第 27 关两次发卡之间等待三秒", #same_seed.conveyor.items == 1)
	same_seed:tick(1 / 60)
	check("等足三秒后加入第二张卡", #same_seed.conveyor.items == 2)
	for _ = 1, 60 * 33 do
		same_seed:tick(1 / 60)
	end
	check("传送带停在十三张，且没有普通天降阳光",
		#same_seed.conveyor.items == 13 and #same_seed.suns == 0)
	local full_timer = same_seed.conveyor.timer
	for _ = 1, 60 * 4 do same_seed:tick(1 / 60) end
	check("传送带满槽时暂停发卡计时", #same_seed.conveyor.items == 13 and same_seed.conveyor.timer == full_timer)
	same_seed:take_conveyor(same_seed.conveyor.items[1])
	for _ = 1, 179 do same_seed:tick(1 / 60) end
	check("从满带取卡后等待余下的三秒", #same_seed.conveyor.items == 12)
	same_seed:tick(1 / 60)
	check("等待结束后补足十三张", #same_seed.conveyor.items == 13)

	local redraw_world = require("src.battle.world").new(belt_level)
	redraw_world.conveyor.items = { "LilyPad", "ThreePeater", "ThreePeater" }
	local draws = { { 10, 1 }, { 3, 1 }, { 8, 2 }, { 3, 2 }, { 6, 1 }, { 3, 1 } }
	local draw = 0
	redraw_world.rng = function(n)
		draw = draw + 1
		assert(n == draws[draw][1])
		return draws[draw][2]
	end
	redraw_world:conveyor_add()
	check("重复抽中时移除该种的全部候选条目再抽，卡池保持原样",
		draw == #draws and redraw_world.conveyor.items[4] == "Squash" and #belt_pool == 10)

	local first_card = belt_world.conveyor.items[1]
	local row = (first_card == "LilyPad" or first_card == "Tanglekelp") and 3 or 2
	belt_battle:do_cmd { k = "plant", p = first_card, col = 5, row = row }
	belt_battle.host:advance()
	check("传送带经正常战斗命令种植，卡牌移除且不扣阳光", #belt_world.conveyor.items == 0
		and belt_world.sun == 0 and belt_world:plant_at(5, row).kind == first_card)
	belt_battle.intro_active = false
	belt_battle:close_tips()
	for i = 1, 13 do belt_world.conveyor.items[i] = "WallNut" end
	belt_world.conveyor.items[1], belt_world.conveyor.items[13] = "LilyPad", "LilyPad"
	local last_card = belt_battle.hud:card_list(belt_world)[13]
	check("第十三张卡位于种子槽内",
		last_card.x + last_card.w < belt_battle.hud.panel_w and belt_battle.hud.panel_w < 1448)
	belt_battle:mouse_button(app, 0, 1, last_card.x + 8, last_card.y + 8)
	check("点选末张重复卡只选中第十三槽", belt_battle.selected_slot == 13 and belt_battle.selected == "LilyPad")
	local x = belt_world.board:col_center(6)
	local y = belt_world.board:row_bottom(4) - belt_world.board.ch / 2
	belt_battle:mouse_button(app, 0, 1, x, y)
	belt_battle.host:advance()
	check("种植末张重复卡时保留前面的同种卡", #belt_world.conveyor.items == 12
		and belt_world.conveyor.items[1] == "LilyPad" and belt_world:plant_at(6, 4).kind == "LilyPad")
	belt_world.state = "lost"
	belt_battle:frame(app, 0)
	click_button(belt_battle, belt_battle.result_buttons[1])
	check("传送带失败重试时仍不选卡且不写通关进度", SWITCH and SWITCH.name == "battle"
		and SWITCH.params.adventure_stage == 27 and not SWITCH.params.picks and Save.adventure_cleared() == 26)
	click_button(belt_battle, belt_battle.result_buttons[2])
	check("传送带失败可返回主菜单", SWITCH and SWITCH.name == "main_menu")

	belt_battle:enter(app, { adventure_stage = 27 })
	local scholar_roared = false
	finish_adventure(belt_battle, nil, function(w)
		PoolAdventure.defend_conveyor(w)
		for _, zombie in ipairs(w.zombies) do
			if zombie.kind == "ElitePaperZombie" and zombie.scholar_angry then
				scholar_roared = true
			end
		end
	end)
	check("第 27 关正常波次中的学者掉书后完成怒吼", scholar_roared)
	check("第 27 关用传送带通关并解锁海蘑菇", belt_battle.world.state == "won"
		and first_reward(belt_battle) == "SeaShroom" and Save.adventure_cleared() == 27, belt_battle.world.state)
	Save.reset()
	check("重启后保留第 27 关进度和海蘑菇主副卡", Save.adventure_cleared() == 27
		and Adventure.cards(27)[53].kind == "SeaShroom" and Adventure.cards(27)[54].secondary)

	local FogAdventure = require "tests.lib.fog_adventure"
	local MinerAdventure = require "tests.lib.miner_adventure"
	local fog_belt_defense = require "tests.lib.fog_belt_adventure"

	local function enter_fog_adventure(stage, replay)
		local picker = setmetatable({}, { __index = SeedSelect })
		SWITCH = nil
		picker:enter(app, { adventure_stage = stage })
		if Adventure.is_conveyor(stage) then
			assert(SWITCH and SWITCH.name == "battle" and SWITCH.params.adventure_stage == stage)
			local battle = setmetatable({}, { __index = Battle })
			battle:enter(app, SWITCH.params)
			return battle, fog_belt_defense(replay)
		end
		picker:frame(app, 0)
		local strategy = stage >= 33 and MinerAdventure or FogAdventure
		for _, index in ipairs(strategy.picks(stage, replay)) do
			click_button(picker, picker.options[index])
		end
		SWITCH = nil
		click_button(picker, picker.buttons[#picker.buttons])
		assert(SWITCH and SWITCH.name == "battle" and SWITCH.params.adventure_stage == stage)
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, SWITCH.params)
		return battle, strategy.defense(battle.world, stage, replay)
	end

	for offset, reward in ipairs({ "Plantern", "Cactus", "hammer" }) do
		local stage = 27 + offset
		local select = setmetatable({}, { __index = SeedSelect })
		select:enter(app)
		select:frame(app, 0)
		local want = {
			PeaShooter = true, SunFlower = true, LilyPad = true, SeaShroom = true,
			Squash = true, Tanglekelp = true, Plantern = true, Cactus = true,
		}
		local picks = {}
		for i, card in ipairs(select.cards) do
			if want[card.kind] and not card.secondary then
				picks[#picks + 1] = i
			end
		end
		check(("重启后正常选卡进入第 %d 关"):format(stage),
			select.stage == stage and #picks == 5 + offset)
		if stage == 30 then
			check("第 30 关完整卡池仍为三位数副卡价格留出宽度",
				select.options[#select.options].w >= 84 and select.options[#select.options].label:find("250", 1, true))
		end
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, { adventure_stage = stage, picks = picks })
		local w = assert(battle.world)
		check(("第 %d 关是夜晚泳池，150 初始阳光，迷雾层可绘制"):format(stage), w.board.key == "NightPool"
			and w.board.nightTint and w.sun == 150 and #w.fog == 30 and battle.fog_art
			and flag_count(w) == (stage == 30 and 2 or 1))
		check(("第 %d 关以正常绘制路径提交迷雾"):format(stage), pcall(battle.frame, battle, app, 0))
		if stage == 28 then
			check("第 28 关空草坪开局，常规敌人是普僵和路障", #w.plants == 0
				and table.concat(w.level.wave_pool, ",") == "NormalZombie,ConeZombie")
			battle.intro_active = false
			battle:frame(app, 0)
			check("第 28 关显示十秒水生产阳光提示且战斗继续",
				not battle.tips and battle.toast == i18n.t "adventure.sun_sea_lesson"
				and battle.toast_t > 9.9 and w.time > 0)
			local x, y = w.board:col_center(2), w.board:row_bottom(3) - w.board.ch / 2
			for _, kind in ipairs({ "SeaShroom", "SunFlower" }) do
				for _, card in ipairs(battle.hud.cards) do
					if card.kind == kind then
						battle:mouse_button(app, 0, 1, card.x + card.w / 2, card.y + card.h / 2)
						break
					end
				end
				battle:mouse_button(app, 0, 1, x, y)
				battle.host:advance()
			end
			local fused = w:plant_at(2, 3)
			check("雾夜提示期间可用卡片原地融合阳光海蘑菇",
				fused and fused.kind == "SunSeaShroom" and w.sun == 100
				and #w.suns == 2 and w.suns[1].value == 25 and w.suns[2].value == 25)
		elseif stage == 29 then
			battle.intro_active = false
			battle:frame(app, 0)
			check("第 29 关从空草坪开始，迷雾遮蔽且没有专项提示",
				#w.plants == 0 and not battle.tips and not battle.toast and w.fog[1].covered)
			for slot, card in ipairs(battle.hud.cards) do
				if card.kind == "Plantern" then
					battle:mouse_button(app, 0, 1, card.x + card.w / 2, card.y + card.h / 2)
					battle:mouse_button(app, 0, 1, w.board:col_center(7), w.board:row_bottom(2) - w.board.ch / 2)
					battle.host:advance()
					check("第 29 关可用 25 阳光种路灯花，冷却 15 秒",
						w:plant_at(7, 2) and w:plant_at(7, 2).kind == "Plantern"
						and w.sun == 125 and math.abs((w.cooldowns[slot] or 0) - 15) < 0.02)
					break
				end
			end
			local fog = require "src.battle.fog"
			check("路灯花给周围九格提供一级光照，迷雾照亮范围更远",
				fog.light_at(w.plants, 8, 3) == 1 and fog.light_at(w.plants, 9, 2) == 0
				and not w.fog[5].covered and w.fog[#w.fog].covered)
		elseif stage == 30 then
			check("第 30 关空草坪开局，入场时教学计时未开始",
				#w.plants == 0 and w.time == 0 and w.lumos_lesson == 1 and battle.lesson_panel and not battle.tips)
			local lamp_card, cactus_card
			for i, card in ipairs(w.level.card_slots) do
				if card.kind == "Plantern" then lamp_card = i end
				if card.kind == "Cactus" then cactus_card = i end
			end
			check("冒险仙人掌卡能与路灯花原位融合", lamp_card and cactus_card
				and w:plant(6, 6, "Plantern", lamp_card) and w:plant(6, 6, "Cactus", cactus_card)
				and w:plant_at(6, 6).kind == "LanternCactus" and w.sun == 0)
			battle:enter(app, { adventure_stage = stage, picks = picks })
			w = battle.world
			battle.intro_active = false
			local Text = require "src.ui.text"
			local draw = Text.draw
			local hint_visible = false
			Text.draw = function(batch, style, label, ...)
				hint_visible = hint_visible or label == i18n.t "adventure.lumos_fog"
				return draw(batch, style, label, ...)
			end
			local ok, err = pcall(battle.frame, battle, app, 0)
			Text.draw = draw
			check("第 30 关入场后绘制第一条光照提示", ok and hint_visible, tostring(err))

			local frame = 1
			local function advance_to(target)
				for _ = frame + 1, target do
					w:tick(1 / 60)
				end
				frame = target
			end
			advance_to(4 * 60)
			check("第 30 关四秒时切换光照提示，常规波次仍暂停",
				w.lumos_lesson == 2 and #w.plants == 0 and w.next_wave == 1)
			advance_to(8 * 60 - 1)
			check("第 30 关第八秒前不生成演示路灯花", w.lumos_lesson == 2 and #w.plants == 0)
			advance_to(8 * 60)
			local lamp = w:plant_at(6, 1)
			check("第 30 关第八秒免费生成演示路灯花", w.lumos_lesson == 3
				and lamp and lamp.kind == "Plantern" and w.sun == 150 and w.next_wave == 1)
			advance_to(13 * 60)
			local cactus = w:plant_at(5, 1)
			local fog = require "src.battle.fog"
			check("第 30 关第十三秒生成一级光照的流光仙人掌",
				w.lumos_lesson == 4 and cactus and cactus.kind == "LanternCactus"
				and fog.light_at(w.plants, 5, 1) == 1)
			advance_to(17 * 60)
			local brighter, wind = w:plant_at(5, 6), w:plant_at(8, 2)
			check("第 30 关第十七秒布置三级光照并派出两路演示普僵",
				w.lumos_lesson == 5 and brighter and brighter.kind == "LanternCactus"
				and fog.light_at(w.plants, 5, 6) == 3 and wind and wind.kind == "Blover"
				and #w.zombies == 2 and w.zombies[1].kind == "NormalZombie" and w.zombies[1].row == 1
				and w.zombies[2].kind == "NormalZombie" and w.zombies[2].row == 6 and w.next_wave == 1)
			if brighter then
				battle:fx_from_event { type = "lantern_laser", x = brighter.x, y = brighter.y, end_x = w.board.right }
				check("流光仙人掌光束沿战斗绘制路径显示", battle.fx[#battle.fx].life == 0.3
					and pcall(battle.frame, battle, app, 0))
				frame = frame + 1
			end
			advance_to(32 * 60 - 1)
			check("第 30 关演示阶段没有推进常规波次", w.lumos_lesson == 5 and not w.wave_start_time
				and w.next_wave == 1 and w.fog.blown_at and w.stats.killed == 2)
			advance_to(32 * 60)
			check("第 30 关第三十二秒进入五秒收尾", w.lumos_lesson == 6 and w.next_wave == 1 and w.wave_clock.countdown == 5)
			advance_to(37 * 60 - 1)
			check("第 30 关首波仍未开始", w.lumos_lesson == 6 and w.next_wave == 1)
			advance_to(37 * 60)
			check("第 30 关第三十七秒开始常规首波",
				not w.lumos_lesson and w.next_wave == 2 and #w.zombies == 1 and w.zombies[1].wave == 1)
			local replay = World.new(assert(Adventure.plan(30, 74, { 1 }, false)))
			check("第 30 关二周目空草坪开局，跳过光照教学并保留已解锁锤子",
				#replay.plants == 0 and not replay.lumos_lesson and not replay.level.lumos_lesson
				and replay.wave_start_time == 0 and replay.hammer_ready_at == 0 and flag_count(replay) == 3)
		end
		battle = enter_fog_adventure(stage, false)
		w = battle.world
		finish_adventure(battle, nil, FogAdventure.defense(w, stage, false))
		check(("第 %d 关清场后结算奖励 %s"):format(stage, reward),
			w.state == "won" and w.next_wave == (stage == 30 and 21 or 11)
			and first_reward(battle) == reward and Save.adventure_cleared() == stage, w.state)
		Save.reset()
		if stage == 28 then
			check("重启后第 28 关解锁路灯花主副卡",
				Save.adventure_cleared() == 28 and Adventure.cards(28)[55].kind == "Plantern"
				and Adventure.cards(28)[56].secondary)
		elseif stage == 29 then
			check("重启后第 29 关解锁仙人掌主副卡",
				Save.adventure_cleared() == 29 and Adventure.cards(29)[57].kind == "Cactus"
				and Adventure.cards(29)[58].secondary)
		end
	end
	check("重启后保存第 30 关进度，锤子没有进入种子卡槽",
		Save.adventure_cleared() == 30 and #Adventure.cards(30) == #Adventure.cards(29))

	for offset, reward in ipairs({ "Blover", "StarFruit", "Pumpkin" }) do
		local stage = 30 + offset
		local select = setmetatable({}, { __index = SeedSelect })
		select:enter(app)
		select:frame(app, 0)
		local want = {
			PeaShooter = true, SunFlower = true, LilyPad = true, SeaShroom = true, Tanglekelp = true,
			Squash = true, Cactus = true, Blover = true, StarFruit = true, SmallPuff = true,
		}
		local picks = {}
		for i, card in ipairs(select.cards) do
			if want[card.kind] and not card.secondary then
				picks[#picks + 1] = i
			end
		end
		check(("读档后可从正常选卡进入第 %d 关"):format(stage), select.stage == stage and #picks == 7 + offset)
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, { adventure_stage = stage, picks = picks })
		local w = assert(battle.world)
		check(("第 %d 关启用锤子且保留预期旗数"):format(stage), w.hammer_ready_at == 0
			and battle.hud:hammer_at(1470, 105) and flag_count(w) == (stage == 31 and 2 or 3))
		if stage == 31 then
			battle.intro_active = false
			battle:frame(app, 0)
			check("第 31 关从空草坪开始，木锤提示显示十秒并允许立即使用工具",
				#w.plants == 0 and w.sun == 150 and not battle.tips
				and battle.toast == i18n.t "adventure.hammer_lesson" and battle.toast_t > 9.9 and w.time > 0)
			battle:key(app, 52, 1)
			check("第 31 关按 4 拿起锤子", battle.tool == "hammer")
			local z = assert(w:spawn_zombie("NormalZombie", 2))
			z.x = w.board:col_center(6)
			local x, y = z.x, z.y - w.board.ch * 0.45
			battle:mouse_button(app, 0, 1, x, y)
			for _ = 1, 6 do battle.host:advance() end
			check("挥锤期间锁定点击位置，冷却尚未开始", w.hammer_strike and battle.tool == nil
				and w.hammer_ready_at == 0 and z.state ~= "die"
				and w.hammer_strike.x == math.floor(x) and w.hammer_strike.y == math.floor(y))
			battle:mouse_button(app, 0, 1, 1470, 105)
			check("挥锤期间点击工具不可再次选中", battle.tool == nil)
			battle.host:advance()
			check("点击战场经输入命令在第七帧落锤并进入冷却", z.state == "die" and not w.hammer_strike
				and w.hammer_ready_at - w.time > 59.9)
			battle:mouse_button(app, 0, 1, 1470, 105)
			check("冷却中点击锤子仍不可选", battle.tool == nil)
			battle:enter(app, { adventure_stage = stage, picks = picks })
			w = battle.world
			local replay = assert(Adventure.plan(31, 75, { 1 }, false))
			check("二周目第 31 关保留锤子和开场提示，并增加一面旗",
				replay.hammer_enabled and replay.opening_hint == "adventure.hammer_lesson"
				and flag_count(World.new(replay)) == 3)
		else
			battle.intro_active = false
			battle:frame(app, 0)
			check(("第 %d 关从空雾夜泳池开局，初始 150 阳光，无专项教学"):format(stage),
				w.board.key == "NightPool" and #w.plants == 0 and w.sun == 150 and not battle.tips
				and not w.level.opening_hint and w.time > 0)
			local pool = {}
			for _, wave in ipairs(w.level.waves) do
				for _, kind in ipairs(wave.list) do
					if kind ~= "FlagZombie" then
						pool[kind] = true
					end
				end
			end
			local kinds = {}
			for kind in pairs(pool) do kinds[#kinds + 1] = kind end
			table.sort(kinds)
			local expected = stage == 32 and "BucketZombie,ConeZombie,JackboxZombie,KirovZombie,NormalZombie"
				or "BalloonZombie,ConeZombie,JackboxZombie,MinerZombie,NormalZombie,PolevaulterZombie"
			check(("第 %d 关编队覆盖完整敌人池"):format(stage), table.concat(kinds, ",") == expected)
		end
		local defense
		battle, defense = enter_fog_adventure(stage, false)
		w = battle.world
		finish_adventure(battle, nil, defense)
		local waves = stage == 31 and 20 or 30
		check(("第 %d 关清场并结算奖励"):format(stage),
			w.state == "won" and w.next_wave == waves + 1 and #w.level.waves == waves
			and first_reward(battle) == reward
			and Save.adventure_cleared() == stage, w.state)
		Save.reset()
		if stage == 31 then
			local unlocked = Adventure.cards(31)
			check("第 31 关读档保留三叶草主副卡", Save.adventure_cleared() == 31
				and unlocked[#unlocked - 1].kind == "Blover" and unlocked[#unlocked].secondary)
		elseif stage == 32 then
			local unlocked = Adventure.cards(32)
			check("第 32 关读档保留杨桃主副卡", Save.adventure_cleared() == 32
				and unlocked[#unlocked - 1].kind == "StarFruit" and unlocked[#unlocked].kind == "StarFruit"
				and not unlocked[#unlocked - 1].secondary and unlocked[#unlocked].secondary)
		end
	end
	local cards = Adventure.cards(33)
	check("第 33 关读档保留南瓜主副卡", Save.adventure_cleared() == 33
		and cards[#cards - 1].kind == "Pumpkin" and cards[#cards].secondary)

	for offset, reward in ipairs({ "Magnetshroom", "CattailPlant" }) do
		local stage = 33 + offset
		local select = setmetatable({}, { __index = SeedSelect })
		select:enter(app)
		select:frame(app, 0)
		local want = {
			PeaShooter = true, SunFlower = true, LilyPad = true, SeaShroom = true, Tanglekelp = true,
			Cactus = true, Blover = stage == 34, StarFruit = true, SmallPuff = true, Magnetshroom = true,
			Plantern = stage == 35,
		}
		local picks = {}
		for i, card in ipairs(select.cards) do
			if want[card.kind] and not card.secondary then
				picks[#picks + 1] = i
			end
		end
		check(("第 %d 关从存档读取选卡池"):format(stage), select.stage == stage and #picks == 8 + offset)
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, { adventure_stage = stage, picks = picks })
		local w = assert(battle.world)
		check(("第 %d 关是四旗雾夜，初始阳光 150"):format(stage), flag_count(w) == 4
			and w.sun == 150 and w.board.key == "NightPool")
		if stage == 34 then
			battle.intro_active = false
			battle:frame(app, 0)
			check("第 34 关从空草坪开局，迷雾存在且没有专项提示",
				#w.plants == 0 and w.fog[1].covered and not battle.tips and not battle.toast and w.time > 0)
			local pool = {}
			for _, wave in ipairs(w.level.waves) do
				for _, kind in ipairs(wave.list) do pool[kind] = true end
			end
			local kinds = {}
			for kind in pairs(pool) do
				if kind ~= "FlagZombie" then kinds[#kinds + 1] = kind end
			end
			table.sort(kinds)
			check("第 34 关编队覆盖完整敌人池", table.concat(kinds, ",")
				== "BalloonZombie,ConeZombie,JackboxZombie,MinerZombie,NormalZombie,SnowDolphinrider")
			local lily = assert(w:place_preplant { id = "LilyPad", col = 7, row = 3 })
			local rider = assert(w:spawn_zombie("SnowDolphinrider", 3))
			rider.x = lily.x + 10
			for _ = 1, 76 do w:tick(1 / 60) end
			battle:handle_events()
			local splash
			for _, effect in ipairs(battle.fx) do
				if effect.kind == "splash" then
					splash = effect
					break
				end
			end
			check("第 34 关第 75 帧的白鲸落水进入战斗特效队列",
				splash and splash.x == rider.x and splash.y == w.board:row_bottom(3))
		else
			check("第 35 关空草坪开局，起始阳光 150",
				#w.plants == 0 and w.sun == 150 and w.time == 0 and w.magnet_lesson == 1
				and battle.lesson_panel and not battle.tips)
			battle.intro_active = false
			local Text = require "src.ui.text"
			local draw = Text.draw
			local hint_visible = false
			Text.draw = function(batch, style, label, ...)
				hint_visible = hint_visible or label == i18n.t "adventure.magnet_intro"
				return draw(batch, style, label, ...)
			end
			local ok, err = pcall(battle.frame, battle, app, 0)
			Text.draw = draw
			check("第 35 关显示磁力提示，同时推进战斗计时", ok and hint_visible and w.time > 0, tostring(err))
			local frame = 1
			local function advance_to(target)
				for _ = frame + 1, target do
					w:tick(1 / 60)
				end
				frame = target
			end
			local function plant_kind(col, row)
				local plant = w:plant_at(col, row)
				return plant and plant.kind
			end
			local function connects(first, last)
				local reached = { [first] = true }
				local changed = true
				while changed and not reached[last] do
					changed = false
					w:magnet_links(function(a, b)
						if reached[a] ~= reached[b] then
							reached[a], reached[b], changed = true, true, true
						end
					end)
				end
				return reached[last]
			end
			advance_to(5 * 60 - 1)
			check("第 35 关第五秒前场地保持空旷", w.magnet_lesson == 1 and #w.plants == 0)
			advance_to(5 * 60)
			check("第五秒免费摆放一对磁力菇和三叶草", w.magnet_lesson == 2
				and plant_kind(3, 2) == "Magnetshroom" and plant_kind(4, 1) == "Magnetshroom"
				and plant_kind(9, 1) == "Blover" and w.sun == 150)
			advance_to(17 * 60)
			local first_wind = w.fog.blown_at
			check("第十七秒加上海磁力菇并已吹散雾", w.magnet_lesson == 3 and first_wind
				and plant_kind(3, 3) == "SeaMagnet" and plant_kind(4, 4) == "SeaMagnet"
				and connects(w:plant_at(3, 2), w:plant_at(4, 4)))
			advance_to(29 * 60)
			check("第二十九秒磁性杨桃经水路加入第一组", w.magnet_lesson == 4
				and plant_kind(4, 5) == "MagnetStar" and plant_kind(5, 6) == "MagnetStar"
				and connects(w:plant_at(3, 2), w:plant_at(5, 6)))
			advance_to(41 * 60)
			check("第四十一秒放置第二组和第二株三叶草", w.magnet_lesson == 5
				and plant_kind(7, 5) == "MagnetCactus" and plant_kind(8, 6) == "Magnetshroom"
				and plant_kind(9, 1) == "Blover" and connects(w:plant_at(7, 5), w:plant_at(8, 6))
				and not connects(w:plant_at(3, 2), w:plant_at(7, 5)))
			advance_to(47 * 60)
			check("第四十七秒补上海磁力菇接通两组", w.magnet_lesson == 6 and w.fog.blown_at > first_wind
				and plant_kind(5, 3) == "SeaMagnet" and plant_kind(6, 4) == "SeaMagnet"
				and connects(w:plant_at(3, 2), w:plant_at(8, 6)) and w.sun == 150
				and not w.wave_start_time and #w.zombies == 0)
			advance_to(53 * 60)
			check("第五十三秒显示收尾提示并启动出怪倒计时", w.magnet_lesson == 7
				and w.wave_start_time and w.wave_clock.countdown == 5 and w.next_wave == 1)
			advance_to(58 * 60 - 1)
			check("第五十八秒前没有常规出怪", w.magnet_lesson == 7 and #w.zombies == 0)
			advance_to(58 * 60)
			check("第五十八秒结束磁力教学并派出首波僵尸", not w.magnet_lesson
				and w.next_wave == 2 and #w.zombies == 1 and w.zombies[1].wave == 1)

			local replay = World.new(assert(Adventure.plan(35, 79, { 1 }, false)))
			check("第 35 关二周目跳过演示，空场开局并增加一旗",
				#replay.plants == 0 and replay.sun == 150 and replay.wave_start_time == 0
				and not replay.magnet_lesson and flag_count(replay) == 5)
			battle:enter(app, { adventure_stage = stage, picks = picks })
			w = battle.world
			battle.intro_active = false
			for _ = 1, 5 * 60 do battle.host:advance() end
			for _, card in ipairs(battle.hud.cards) do
				if card.kind == "Plantern" then
					battle:mouse_button(app, 0, 1, card.x + card.w / 2, card.y + card.h / 2)
					break
				end
			end
			local x = w.board:col_center(3)
			local y = w.board:row_bottom(2) - w.board.ch / 2
			battle:mouse_button(app, 0, 1, x, y)
			battle.host:advance()
			battle:frame(app, 0)
			check("第 35 关从顶栏选路灯花叠在演示磁力菇上",
				w:plant_at(3, 2).kind == "LaternMagnet" and w.sun == 125)
			w:place_preplant { id = "Plantern", col = 2, row = 1 }
			w:place_preplant { id = "Plantern", col = 3, row = 1 }
			local target = assert(w:spawn_zombie("BucketZombie", 2))
			local target_x = w.board:col_center(6)
			target.x = target_x
			battle:frame(app, 0)
			local flash
			for _, effect in ipairs(battle.fx) do
				if effect.kind == "flash" and effect.x == target_x then
					flash = effect
					break
				end
			end
			-- 该帧触发 200 点光爆，并跨过一个濒死物理步。
			check("第 35 关二级光照吸桶并提交光爆，当帧额外扣一点濒死韧性",
				target.armor_hp == 0 and target.hp == 69 and target.headless and flash ~= nil)
		end
		local defense
		battle, defense = enter_fog_adventure(stage, false)
		w = battle.world
		finish_adventure(battle, nil, defense)
		check(("第 %d 关打完 40 波并结算奖励"):format(stage),
			w.state == "won" and w.next_wave == 41 and #w.level.waves == 40 and first_reward(battle) == reward
			and Save.adventure_cleared() == stage, w.state)
		if stage == 35 and w.state == "won" then
			SWITCH = nil
			click_button(battle, battle.result_buttons[1])
			check("猫尾草奖励结算后直接进入第 36 关传送带", SWITCH and SWITCH.name == "battle"
				and SWITCH.params.adventure_stage == 36 and not SWITCH.params.picks)
		end
		Save.reset()
		if stage == 34 then
			local unlocked = Adventure.cards(34)
			local primary, secondary = unlocked[#unlocked - 1], unlocked[#unlocked]
			check("第 34 关读档保留磁力菇主副卡", Save.adventure_cleared() == 34
				and primary.kind == "Magnetshroom" and not primary.secondary
				and secondary.kind == "Magnetshroom" and secondary.secondary)
		else
			local unlocked = Adventure.cards(35)
			local primary, secondary = unlocked[#unlocked - 1], unlocked[#unlocked]
			check("第 35 关读档保留猫尾草主副卡", Save.adventure_cleared() == 35
				and primary.kind == "CattailPlant" and not primary.secondary
				and secondary.kind == "CattailPlant" and secondary.secondary)
		end
	end

	local fog_belt = setmetatable({}, { __index = Battle })
	fog_belt:enter(app, { adventure_stage = 36 })
	local belt = assert(fog_belt.world)
	check("第 36 关空草坪直入四旗雾夜传送带", flag_count(belt) == 4
		and belt.board.key == "NightPool" and belt.board.rows == 6 and belt.board.cols == 10
		and not belt.level.card_slots and not fog_belt.tips and #belt.plants == 0 and belt.sun == 0
		and #belt.conveyor.items == 0)
	local belt_enemies = {}
	for _, wave in ipairs(belt.level.waves) do
		for _, kind in ipairs(wave.list) do
			belt_enemies[kind] = true
		end
	end
	local enemy_count = 0
	for _ in pairs(belt_enemies) do enemy_count = enemy_count + 1 end
	check("第 36 关四旗编队覆盖取证的十类常规僵尸",
		enemy_count == 11 and belt_enemies.FlagZombie and belt_enemies.NormalZombie
		and belt_enemies.ConeZombie and belt_enemies.JackboxZombie and belt_enemies.SnowDolphinrider
		and belt_enemies.BalloonZombie and belt_enemies.BucketZombie and belt_enemies.MinerZombie
		and belt_enemies.IronBalloonZombie and belt_enemies.SuperJackboxZombie and belt_enemies.KirovZombie)
	fog_belt.intro_active = false
	fog_belt:frame(app, 0)
	check("第 36 关战斗首帧发出第一张能从 HUD 选中的卡",
		#belt.conveyor.items == 1 and fog_belt.hud:card_at(305, 40, belt) == 1)
	for _ = 1, 239 do belt:tick(1 / 60) end
	check("第 36 关四秒前保留一张卡", #belt.conveyor.items == 1)
	belt:tick(1 / 60)
	check("第 36 关等足四秒后发出第二张卡", #belt.conveyor.items == 2)
	check("第 36 关的路灯花和杨桃各占两个抽卡位置",
		table.concat(belt.level.conveyor.list, ",")
		== "LilyPad,SeaShroom,StarFruit,StarFruit,Cactus,Plantern,Plantern,Blover,Pumpkin,IceShroom,Magnetshroom")

	local full_belt = World.new(belt.level)
	for _ = 1, 1 + 12 * 4 * 60 do full_belt:tick(1 / 60) end
	check("第 36 关传送带共容纳十三张卡", #full_belt.conveyor.items == 13)
	local held_timer = full_belt.conveyor.timer
	for _ = 1, 5 * 60 do full_belt:tick(1 / 60) end
	check("第 36 关满带暂停补卡且没有天降阳光",
		#full_belt.conveyor.items == 13 and full_belt.conveyor.timer == held_timer and #full_belt.suns == 0)
	full_belt:take_conveyor(full_belt.conveyor.items[1], 1)
	for _ = 1, 239 do full_belt:tick(1 / 60) end
	check("第 36 关取卡后继续等待余下的四秒", #full_belt.conveyor.items == 12)
	full_belt:tick(1 / 60)
	check("第 36 关等足四秒后补回十三张", #full_belt.conveyor.items == 13)
	local replay_belt = World.new(assert(Adventure.plan(36, 80, nil)))
	check("第 36 关二周目增加一旗并沿用四秒传送带",
		flag_count(replay_belt) == 5 and replay_belt.conveyor.interval == 4
		and replay_belt.level.conveyor.capacity == 13 and not replay_belt.level.card_slots)

	local function play_spare_belt_card()
		for _, kind in ipairs(belt.conveyor.items) do
			if kind ~= "Blover" and kind ~= "Magnetshroom" then
				for row = 1, belt.board.rows do
					for col = 3, belt.board.cols do
						if belt:plant(col, row, kind) then
							return true
						end
					end
				end
			end
		end
	end
	for _ = 1, 60 * 90 do
		if belt:conveyor_has("Blover") and belt:conveyor_has("Magnetshroom") then
			break
		end
		if #belt.conveyor.items == belt.level.conveyor.capacity then
			assert(play_spare_belt_card())
		end
		belt:tick(1 / 60)
	end
	local function plant_belt_fusion_card(kind)
		for _, card in ipairs(fog_belt.hud:card_list(belt)) do
			if card.kind == kind then
				fog_belt:mouse_button(app, 0, 1, card.x + card.w / 2, card.y + card.h / 2)
				fog_belt:mouse_button(app, 0, 1, belt.board:col_center(2), belt.board:row_bottom(2) - belt.board.ch / 2)
				fog_belt.host:advance()
				return true
			end
		end
	end
	local count = #belt.conveyor.items
	check("第 36 关用实际发出的两张传送带卡完成磁力三叶草融合",
		plant_belt_fusion_card("Magnetshroom") and plant_belt_fusion_card("Blover")
		and belt:plant_at(2, 2).kind == "MagnetBlover" and #belt.conveyor.items == count - 2 and belt.sun == 0)
	local armor = assert(belt:spawn_zombie("BucketZombie", 6))
	armor.x = belt.board:col_center(9)
	for _ = 1, 30 do belt:tick(1 / 60) end
	fog_belt:frame(app, 0)
	check("第 36 关融合株吹走迷雾并吸掉远处铁桶", belt.fog.offset > 0 and armor.armor_hp == 0)

	fog_belt:enter(app, { adventure_stage = 36 })
	finish_adventure(fog_belt, nil, fog_belt_defense(false))
	check("第 36 关从零阳光用传送带清场并解锁卷心菜投手",
		fog_belt.world.state == "won" and fog_belt.world.next_wave == 41 and #fog_belt.world.level.waves == 40
		and first_reward(fog_belt) == "Cabbagepult"
		and Save.adventure_cleared() == 36, fog_belt.world.state)
	Save.reset()
	cards = Adventure.cards(36)
	check("读档保留第 36 关通关和卷心菜主副卡",
		Save.adventure_cleared() == 36 and cards[#cards - 1].kind == "Cabbagepult" and cards[#cards].secondary)

	local function roof_defense(w, stage)
		local supply, front = w.level.pre[1].col, w.level.pre[2].col
		if stage == 38 and w:affordable("Jalapeno") then
			for _, zombie in ipairs(w.zombies) do
				local row = zombie.row
				if zombie.kind == "PogoZombie" and zombie.state ~= "die" and w.mowers[row].used
					and zombie.x < w.board:col_center(3) then
					for col = 1, 5 do
						if w:plant(col, row, "Jalapeno") then return end
					end
					for col = 1, 5 do
						local plant = w:shovel_target(col, row)
						if plant and plant.on then
							w:remove_plant(plant, "shovel")
							if w:plant(col, row, "Jalapeno") then return end
						end
					end
					for col = 1, 5 do
						if w.sun >= 150 and not w:plant_at(col, row) and w:plant(col, row, "Pot") then return end
					end
				end
			end
		end
		for _, row in ipairs({ 3, 2, 4, 1, 5 }) do
			if w:plant(supply, row, "SunFlower") then
				return
			end
		end
		if w:plant(3, 3, "Umbrellaleaf") then
			return
		end
		for _, zombie in ipairs(w.zombies) do
			if zombie.state ~= "die" and not zombie.charmed then
				local row = zombie.row
				if zombie.kind == "ImpZombie" then
					for col = w.board.cols, 1, -1 do
						if w:plant(col, row, "Jalapeno")
							or w.sun >= 150 and not w:plant_at(col, row) and w:plant(col, row, "Pot") then
							return
						end
					end
				end
				if (stage == 40 or stage == 41) and zombie.x < w.board:col_center(front + 1)
					and (w.mowers[row].used or stage == 41 and zombie.armor_hp >= 500) then
					for col = front, 1, -1 do
						if w:plant(col, row, "Jalapeno") then
							return
						end
					end
					if w.sun >= 150 and not w:plant_at(supply, row) and w:plant(supply, row, "Pot") then
						return
					end
				end
				local first_armor = zombie.armor_hp - zombie.armor2_hp
				local shielded = zombie.kind == "LadderZombie" and zombie.armor2_hp > 0
					or zombie.kind == "BucketNutZombie" and first_armor > 0
				if shielded or zombie.metal and (zombie.kind == "PogoZombie" or zombie.kind == "IronGargantuar") then
					if w:plant(front, row, "Magnetshroom")
						or stage == 40 and w:plant(front - 1, row, "Magnetshroom") then
						return
					end
					if stage == 40 and w.sun >= 125 and not w:plant_at(front - 1, row)
						and w:plant(front - 1, row, "Pot") then
						return
					end
				end
				if (zombie.x < w.board:col_center(2) or zombie.kind == "PogoZombie" or zombie.kind == "BucketZombie"
					or zombie.kind == "CatapultZombie" or zombie.kind == "CherryCatapultZombie"
					or zombie.kind == "MachineNutZombie" or zombie.kind == "SuperPogoZombie"
					or zombie.kind == "Gargantuar" or zombie.kind == "IronGargantuar")
					and w:hammer(math.floor(zombie.x), math.floor(zombie.y - w.board.ch * 0.45)) then
					return
				end
				if w:plant(front, row, "Cabbagepult") then
					return
				end
				if stage == 41 and w.time > 110 and w.sun < 260 then
					goto next_zombie
				end
				for col = front + 1, front + 2 do
					if w:plant(col, row, "Melonpult") or w:plant(col, row, "Cornpult") or w:plant(col, row, "Cabbagepult") then
						return
					end
					if not w:plant_at(col, row) and w.sun >= 125 and w:plant(col, row, "Pot") then
						return
					end
				end
			end
			::next_zombie::
		end
	end

	local function defend_four_flags(w, target_catapults, early_roof, rows, replay)
		local board = w.board
		rows = rows or { 3, 2, 4, 1, 5 }
		local melon_rows = { 2, 4, 3, 1, 5 }
		local reserve_opening = target_catapults and replay and w.next_wave <= 13
		local nearest, populations, weak = {}, {}, 0
		for _, zombie in ipairs(w.zombies) do
			if zombie.state ~= "die" and not zombie.charmed then
				local row = zombie.row
				populations[row] = (populations[row] or 0) + 1
				if not nearest[row] or zombie.x < nearest[row].x then nearest[row] = zombie end
				if zombie.hp <= 300 then weak = weak + 1 end
			end
		end
		for _, row in ipairs(melon_rows) do
			local plant = w:plant_at(5, row)
			if plant and plant.kind == "Melonpult" and w:plant(5, row, "IceShroom") then return end
		end
		if target_catapults then
			if reserve_opening then
				-- 二周目开局预留锤子和阳光，应对已经用掉清理车的快跳路线。
				for _, row in ipairs(rows) do
					local zombie = nearest[row]
					if zombie and zombie.kind == "PogoZombie" and zombie.x < board:col_center(7) then
						if w:hammer(math.floor(zombie.x), math.floor(zombie.y - board.ch * 0.45)) then return end
						if w.mowers[row].used then
							for _, col in ipairs({ 5, 4, 2, 3, 1 }) do
								if w:plant(col, row, "Jalapeno") then return end
								if col == 4 and w.sun >= 150 and not w:plant_at(col, row)
									and w:plant(col, row, "Pot") then return end
								if w:plant(col, row, "IceShroom") then return end
							end
						end
					end
				end
			end
			local reserve_hammer = false
			for _, row in ipairs(rows) do
				if w.mowers[row].used then reserve_hammer = true end
				local zombie = nearest[row]
				if zombie and w.mowers[row].used and zombie.x < board:col_center(4.4) then
					if w:hammer(math.floor(zombie.x), math.floor(zombie.y - board.ch * 0.45)) then return end
					-- 末几波的后排危机用樱桃炸弹补足辣椒的冷却间隔。
					if w.next_wave > #w.level.waves - 3 and w:affordable("CherryBomb") then
						local center = math.floor((zombie.x - board.left) / board.cw) + 1
						local near = { center, center - 1, center + 1 }
						for _, col in ipairs(near) do
							if w:plant(col, row, "CherryBomb") then return end
							if not w:plant_at(col, row) and w:plant(col, row, "Pot") then return end
						end
						for _, col in ipairs(near) do
							local plant = w:shovel_target(col, row)
							if plant and plant.on then
								w:remove_plant(plant, "shovel")
								if w:plant(col, row, "CherryBomb") then return end
							end
						end
					end
					if w:affordable("Jalapeno") then
						for col = 1, 3 do
							if w:plant(col, row, "Jalapeno") then return end
							if w.sun >= 150 and not w:plant_at(col, row) and w:plant(col, row, "Pot") then return end
						end
						-- 铲出一只后排花盆，给应急辣椒留种植位。
						for col = 1, 3 do
							local plant = w:shovel_target(col, row)
							if plant and plant.on and plant.kind ~= "Jalapeno" and not plant.on._removed then
								w:remove_plant(plant, "shovel")
								if w:plant(col, row, "Jalapeno") then return end
							end
						end
					end
				end
			end
			if w.next_wave >= 5 then
				-- 两把伞罩住后排产阳光花盆，避免同一发樱桃打掉相邻几路的承托层。
				for _, row in ipairs({ 2, 4 }) do
					if w:plant(2, row, "Umbrellaleaf") then return end
					if w.sun >= 125 and not w:plant_at(2, row) and w:plant(2, row, "Pot") then return end
				end
			end
			local aim, best = nil, 0
			for _, zombie in ipairs(w.zombies) do
				if zombie.kind == "CherryCatapultZombie" and zombie.state == "shoot" then
					local weight = 2
					for _, other in ipairs(w.zombies) do
						if other ~= zombie and other.state ~= "die" and other.row == zombie.row
							and math.abs(other.x - zombie.x) < board.cw * 0.65 then weight = weight + 1 end
					end
					if weight > best then aim, best = zombie, weight end
				end
			end
			-- 优先清掉开始投篮的车，给后排双子向日葵留下产阳光的时间。
			if aim and (aim.basketballs < 23 or best > 2) then
				if not reserve_opening and not reserve_hammer and w:hammer(math.floor(math.min(aim.x, board.right - 2)),
					math.floor(aim.y - board.ch * 0.45)) then return end
				-- 末两波攒一个辣椒冷却，留给已经冲过前排的目标。
				if w.sun >= 150 and w.next_wave < #w.level.waves - 1 then
					for col = 8, 3, -1 do
						if w:plant(col, aim.row, "Jalapeno") then return end
						if col >= 7 and w.sun >= 160 and not w:plant_at(col, aim.row)
							and w:plant(col, aim.row, "Pot") then return end
					end
				end
			end
		end
		local threatened = 0
		for _, row in ipairs(rows) do
			if nearest[row] and nearest[row].x < board:col_center(5.5) then threatened = threatened + 1 end
		end
		if threatened >= 2 then
			for _, row in ipairs(rows) do
				for _, col in ipairs({ 7, 5, 3 }) do
					if w:plant(col, row, "IceShroom") then return end
				end
			end
		end
		if w.sun >= 125 and threatened > 0 then
			local best_col, best_row, best = nil, nil, 4
			for row = 1, 5 do
				for col = 4, 8 do
					if w:can_plant(col, row, "DoomShroom") then
						local hits, x = 0, board:col_center(col)
						for _, zombie in ipairs(w.zombies) do
							if zombie.state ~= "die" and not zombie.charmed
								and ((zombie.x - x) / board.cw)^2 + (zombie.row - row)^2 < 4 then
								hits = hits + 1
							end
						end
						if hits > best then best_col, best_row, best = col, row, hits end
					end
				end
			end
			if best_col and w:plant(best_col, best_row, "DoomShroom") then return end
		end
		for _, row in ipairs(rows) do
			local zombie = nearest[row]
			if zombie and zombie.x < board:col_center(4.8) then
				if (populations[row] >= 4 or zombie.hp > 1300) and zombie.x >= board:col_center(2.8) then
					for col = 3, 9 do if w:plant(col, row, "CherryBomb") then return end end
				end
				if populations[row] >= 3 or zombie.hp > 950 then
					for col = 1, 10 do if w:plant(col, row, "Jalapeno") then return end end
					if w.sun >= 150 and not w:plant_at(1, row) and w:plant(1, row, "Pot") then return end
				end
				-- 用可补种的花盆拖住头排，让后方的投手继续输出。
				local col = math.max(1, math.floor((zombie.x - board.left) / board.cw))
				if zombie.hp >= 650 and zombie.kind ~= "Gargantuar" and w.sun >= 175
					and not w:plant_at(col, row) and w:plant(col, row, "Pot") then return end
				if w:hammer(math.floor(zombie.x), math.floor(zombie.y - board.ch * 0.45)) then return end
			end
		end
		local shooters = 0
		for _, row in ipairs(rows) do
			local plant = w:plant_at(3, row)
			if plant and plant.kind ~= "Pot" then shooters = shooters + 1 end
		end
		for _, row in ipairs(rows) do
			if w.sun >= (shooters < 3 and 150 or 50) then
				for col = 1, 2 do
					local plant = w:plant_at(col, row)
					if plant and plant.kind == "SunFlower" and w:plant(col, row, "SunFlower") then return end
				end
			end
		end
		if weak >= 8 then
			for _, row in ipairs(rows) do
				if w:gold_coffee(3, row) then return end
			end
		end
		for _, row in ipairs(rows) do
			if (not nearest[row] or nearest[row].x > board:col_center(3.5))
				and w.sun >= (shooters < 3 and 175 or 75) then
				if not w:plant_at(1, row) and w:plant(1, row, "Pot") then return end
				if w:plant(1, row, "SunFlower") then return end
			end
		end
		for _, row in ipairs(rows) do
			if nearest[row] or w.sun >= 200 then
				if w:plant(3, row, "Cabbagepult") then return end
				if not w:plant_at(3, row) and w.sun >= 125 and w:plant(3, row, "Pot") then return end
			end
		end
		for _, row in ipairs(rows) do
			if not (target_catapults and (row == 2 or row == 4))
				and (not nearest[row] or nearest[row].x > board:col_center(4))
				and w.sun >= (shooters < 4 and 175 or 75) then
				if not w:plant_at(2, row) and w:plant(2, row, "Pot") then return end
				if w:plant(2, row, "SunFlower") then return end
			end
		end
		for _, row in ipairs(rows) do
			local plant = w:plant_at(3, row)
			if plant and plant.kind == "Cabbagepult" and w:plant(3, row, "Marigold") then return end
			if w:plant(7, row, "Marigold") then return end
		end
		for _, col in ipairs({ 5, 7 }) do
			if (not reserve_opening or w.sun >= 450) and (col == 5 or w.sun >= 400) then
				for _, row in ipairs(melon_rows) do
					if w:plant(col, row, "Melonpult") then return end
					if early_roof and (w:plant(col, row, "Cornpult") or w:plant(col, row, "Cabbagepult")
						or w:plant(col - 1, row, "Cabbagepult")) then return end
					if not w:plant_at(col, row) and w.sun >= 325 and w:plant(col, row, "Pot") then return end
				end
			end
		end
	end

	local function check_terminal_roof(w, stage, expected_pool)
		local pots = {}
		for _, plant in ipairs(w.plants) do
			if plant.kind == "Pot" then
				pots[plant.row] = (pots[plant.row] or 0) + 1
			end
		end
		check(("第 %d 关以 15 个花盆和 3000 钱币开局"):format(stage),
			#w.plants == 15 and table.concat(pots, ",") == "3,3,3,3,3" and w.money == 3000)
		local pool, kinds = {}, {}
		for _, wave in ipairs(w.level.waves) do
			for _, kind in ipairs(wave.list) do
				if kind ~= "FlagZombie" and not pool[kind] then
					pool[kind] = true
					kinds[#kinds + 1] = kind
				end
			end
		end
		table.sort(kinds)
		check(("第 %d 关出怪覆盖 APK 敌人池"):format(stage), table.concat(kinds, ",") == expected_pool)
	end

	local function choose_roof_cards(select, want)
		for i, card in ipairs(select.cards) do
			if want[card.kind] and not card.secondary then
				click_button(select, select.options[i])
			end
		end
		SWITCH = nil
		click_button(select, select.buttons[#select.buttons])
	end

	local GoldRoof = require "tests.lib.gold_roof_adventure"
	local UmbrellaRoof = require "tests.lib.umbrella_roof_adventure"
	local roof_wave_cards = { SunFlower = true, Cabbagepult = true, Magnetshroom = true, Pot = true,
		Marigold = true, Melonpult = true, Jalapeno = true, DoomShroom = true, CherryBomb = true, IceShroom = true }
	local catapult_first_cards = { SunFlower = true, Cabbagepult = true, Magnetshroom = true, Pot = true,
		Marigold = true, Melonpult = true, Jalapeno = true, Umbrellaleaf = true, CherryBomb = true, IceShroom = true }
	for offset, reward in ipairs({ "Pot", "Cornpult", "Garlic", "Umbrellaleaf", "Marigold", "Melonpult", "CobCannon", false }) do
		local stage = 36 + offset
		local select = setmetatable({}, { __index = SeedSelect })
		select:enter(app)
		select:frame(app, 0)
		local want = { SunFlower = true, Cabbagepult = true, Magnetshroom = true, Pot = true, Cornpult = true,
			Garlic = stage < 44, Umbrellaleaf = true, Marigold = stage < 44, Jalapeno = stage == 38 or stage >= 40,
			Melonpult = stage >= 43, CobCannon = stage == 44, WallNut = stage == 44 }
		local early_roof = stage == 37 or stage == 39 or stage == 40
		if early_roof then
			want.IceShroom, want.DoomShroom, want.Jalapeno, want.CherryBomb = true, true, true, true
		end
		if stage == 41 then want = UmbrellaRoof.cards(false) end
		if stage == 42 then want = GoldRoof.cards(false) end
		choose_roof_cards(select, stage == 43 and roof_wave_cards or want)
		local total_picks = (stage == 42 or stage == 44) and 10 or stage == 41 and 9
			or 2 + offset + (early_roof and 4 or (stage == 38 or stage >= 40) and 1 or 0)
		check(("第 %d 关可从读档后的选卡入口进入"):format(stage),
			SWITCH and SWITCH.name == "battle" and SWITCH.params.adventure_stage == stage
			and #SWITCH.params.picks == total_picks)
		if stage == 41 then
			check("第 41 关卡池排成三行，价格按钮留足一行宽度",
				select.panels[#select.panels].y == select.panels[1].y + 2 * (select.layout.height + 12)
				and select.options[#select.options].w >= 87)
		end
		local params = assert(SWITCH).params
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, params)
		local w = assert(battle.world)
		local function click_roof_cell(col, row)
			local x, y, width, height = w.board:screen_cell_rect(col, row)
			battle:mouse_button(app, 0, 1, x + width / 2, y + height / 2)
		end
		check(("第 %d 关屋顶地形、300 阳光、旗数符合配置"):format(stage), w.board.key == "Roof" and w.level.roof_rules
			and w.board.cols == 10 and w.board.rows == 5 and w.sun == 300 and flag_count(w) == (stage >= 43 and 4 or stage >= 41 and 3 or stage >= 39 and 2 or 1))
		if stage == 37 then
			local pot_rows = {}
			for _, plant in ipairs(w.plants) do
				if plant.kind == "Pot" then
					pot_rows[plant.row] = (pot_rows[plant.row] or 0) + 1
				end
			end
			check("第 37 关开局每行有五个花盆承托，上场没有额外弹窗",
				#w.plants == 25 and table.concat(pot_rows, ",") == "5,5,5,5,5" and not battle.tips)
			local available_pot = false
			for _, card in ipairs(select.cards) do
				available_pot = available_pot or card.kind == "Pot"
			end
			check("第 37 关首通前选卡池还没有花盆", not available_pot)
			local pool = {}
			for _, wave in ipairs(w.level.waves) do
				for _, kind in ipairs(wave.list) do pool[kind] = true end
			end
			local enemy_count = 0
			for _ in pairs(pool) do enemy_count = enemy_count + 1 end
			check("第 37 关的出怪只包含普僵、路障与随末波入场的旗帜",
				enemy_count == 3 and pool.NormalZombie and pool.ConeZombie and pool.FlagZombie)
			local picks = { 1 }
			local replay = World.new(assert(Adventure.plan(37, 81, picks, false)))
			check("第 37 关二周目保留花盆开局并增加一旗",
				#replay.plants == 25 and flag_count(replay) == 2 and replay.sun == 300)

			battle.intro_active = false
			local cabbage_slot
			for i, card in ipairs(w.level.card_slots) do
				if card.kind == "Cabbagepult" then
					cabbage_slot = i
				end
			end
			if battle.tips then battle:close_tips() end
			battle:key(app, 48 + cabbage_slot, 1)
			click_roof_cell(8, 3)
			battle.host:advance()
			check("第 37 关点击裸瓦不消耗卷心菜卡阳光或冷却",
				w.sun == 300 and not w:plant_at(8, 3) and w.cooldowns[cabbage_slot] == 0)
			battle:key(app, 48 + cabbage_slot, 1)
			click_roof_cell(2, 3)
			battle.host:advance()
			local cabbage = w:plant_at(2, 3)
			check("点击屋顶斜坡的花盆，100 阳光种下卷心菜投手",
				cabbage and cabbage.kind == "Cabbagepult" and cabbage.on.kind == "Pot"
				and w.sun == 200 and math.abs(w.cooldowns[cabbage_slot] - 7.5) < 0.02)
			local cone = w:spawn_zombie("ConeZombie", 3)
			cone.x, cone.freeze_timer = w.board:col_center(8), 8
			for _ = 1, 360 do
				battle.host:advance()
				if cone.hp < cone.max_hp then break end
			end
			check("第 37 关卷心菜从斜坡抛到平顶并结算 40 伤害", cone.hp == cone.max_hp - 40)
			battle:frame(app, 0)
			battle:enter(app, params)
			w = battle.world
		end
		if stage == 38 then
			local pot_rows = {}
			for _, plant in ipairs(w.plants) do
				if plant.kind == "Pot" then
					pot_rows[plant.row] = (pot_rows[plant.row] or 0) + 1
				end
			end
			check("第 38 关开局每行三个花盆并直接进入战斗",
				#w.plants == 15 and table.concat(pot_rows, ",") == "3,3,3,3,3" and not battle.tips)
			local pool = {}
			for _, wave in ipairs(w.level.waves) do
				for _, kind in ipairs(wave.list) do pool[kind] = true end
			end
			local enemy_count = 0
			for _ in pairs(pool) do enemy_count = enemy_count + 1 end
			check("第 38 关编队包含普僵、路障、跳跳与旗帜",
				enemy_count == 4 and pool.NormalZombie and pool.ConeZombie and pool.PogoZombie and pool.FlagZombie)
			local replay = World.new(assert(Adventure.plan(38, 82, { 1 }, false)))
			check("第 38 关二周目保留十五盆并增加一旗",
				#replay.plants == 15 and flag_count(replay) == 2 and replay.sun == 300)
		end
		if stage == 39 then
			local pot_rows, pool = {}, {}
			for _, plant in ipairs(w.plants) do
				if plant.kind == "Pot" then
					pot_rows[plant.row] = (pot_rows[plant.row] or 0) + 1
				end
			end
			for _, wave in ipairs(w.level.waves) do
				for _, kind in ipairs(wave.list) do pool[kind] = true end
			end
			local count = 0
			for _ in pairs(pool) do count = count + 1 end
			check("第 39 关开局每行三个花盆，直接进入两旗战斗",
				#w.plants == 15 and table.concat(pot_rows, ",") == "3,3,3,3,3" and not battle.tips)
			check("第 39 关常规编队包含普僵、路障和铁桶", count == 4
				and pool.NormalZombie and pool.ConeZombie and pool.BucketZombie and pool.FlagZombie)
			local replay = World.new(assert(Adventure.plan(39, 83, { 1 }, false)))
			check("第 39 关二周目保留十五盆并增加一旗",
				#replay.plants == 15 and flag_count(replay) == 3 and replay.sun == 300)

			local corn_slot
			for i, card in ipairs(w.level.card_slots) do
				if card.kind == "Cornpult" then corn_slot = i end
			end
			battle.intro_active = false
			battle:key(app, 48 + assert(corn_slot), 1)
			click_roof_cell(3, 3)
			battle.host:advance()
			local corn = w:plant_at(3, 3)
			check("第 39 关从战前选择的玉米卡花费 100 阳光，在斜坡花盆种下",
				corn and corn.kind == "Cornpult" and corn.on.kind == "Pot" and w.sun == 200
				and math.abs(w.cooldowns[corn_slot] - 7.5) < 0.02)
			local bucket = w:spawn_zombie("BucketZombie", 3)
			bucket.x = w.board:col_center(8)
			for _ = 1, 6 * 60 do
				battle.host:advance()
				if bucket.armor_hp < 1100 then break end
			end
			check("第 39 关玉米越过斜坡并先消耗铁桶韧性",
				(bucket.armor_hp == 1080 or bucket.armor_hp == 1060) and bucket.hp - bucket.armor_hp == 270)
			battle:enter(app, params)
			w = battle.world
		end
		if stage == 40 then
			battle.intro_active = false
			local pot_rows, pool = {}, {}
			for _, plant in ipairs(w.plants) do
				if plant.kind == "Pot" then
					pot_rows[plant.row] = (pot_rows[plant.row] or 0) + 1
				end
			end
			for _, wave in ipairs(w.level.waves) do
				for _, kind in ipairs(wave.list) do pool[kind] = true end
			end
			local count = 0
			for _ in pairs(pool) do count = count + 1 end
			check("第 40 关开局每行三个花盆并直接进入两旗战斗",
				#w.plants == 15 and table.concat(pot_rows, ",") == "3,3,3,3,3" and not battle.tips)
			check("第 40 关编队覆盖六种常规僵尸与旗帜", count == 7 and pool.NormalZombie
				and pool.ConeZombie and pool.BucketZombie and pool.DoorZombie and pool.LadderZombie
				and pool.BucketNutZombie and pool.FlagZombie)
			local garlic_slot
			for i, card in ipairs(w.level.card_slots) do
				if card.kind == "Garlic" then garlic_slot = i end
			end
			local garlic_card = assert(battle.hud.cards[garlic_slot])
			battle:mouse_button(app, 0, 1, garlic_card.x + garlic_card.w / 2, garlic_card.y + garlic_card.h / 2)
			click_roof_cell(4, 1)
			battle.host:advance()
			local garlic = w:plant_at(4, 1)
			check("第 40 关可带上大蒜，以 50 阳光种到屋顶承托层",
				garlic and garlic.kind == "Garlic" and garlic.on.kind == "Pot" and w.sun == 250)
			local cone = w:spawn_zombie("ConeZombie", 1)
			cone.x = garlic.x + 10
			cone.bite_speed = 1
			for _ = 1, 19 do battle.host:advance() end
			check("第 40 关路障首口前大蒜满韧性", garlic.hp == 300 and not cone.garlic_wait)
			battle.host:advance()
			for _ = 1, 59 do battle.host:advance() end
			check("第 40 关咬大蒜后未满一秒时路障保持原行并只扣 15 韧性",
				cone.row == 1 and garlic.hp == 285)
			battle.host:advance()
			check("第 40 关路障满一秒改到相邻行", cone.row == 2 and cone.garlic_shift)
			local target = w:place_preplant { id = "IronNut", col = 5, row = 3 }
			local zombie = w:spawn_zombie("LadderZombie", 3)
			zombie.x = target.x + 10
			for _ = 1, 31 do battle.host:advance() end
			check("第 40 关扶梯在放置动画后架到铁桶坚果上", w.ladders[503] == target)
			battle.host:advance()
			local start_x = zombie.x
			for _ = 1, 20 do battle.host:advance() end
			check("第 40 关的扶梯僵尸架好后加速越过铁桶坚果",
				zombie.x < target.x and start_x - zombie.x > w.board.cw * 0.25
				and zombie.ladder_climb_left and target.hp == target.max_hp)
			local magnet = w:place_preplant { id = "Magnetshroom", col = 4, row = 3 }
			magnet.asleep = false
			battle.host:advance()
			local ladder = magnet.magnet_item
			check("第 40 关磁力菇回收已架设的扶梯", ladder and ladder.kind == "ladder" and not w.ladders[503])
			if ladder then
				local repair_target = w:place_preplant { id = "IronNut", col = 5, row = 2 }
				repair_target.hp = 100
				battle:mouse_button(app, 0, 1, ladder.x, w.board:screen_y(ladder.x, ladder.y))
				battle.host:advance()
				check("第 40 关可通过鼠标拾取磁力菇上的扶梯", w.held_equipment[1] == ladder)
				local x, y, cw, ch = w.board:screen_cell_rect(5, 2)
				battle:mouse_button(app, 0, 1, x + cw / 2, y + ch / 2)
				battle.host:advance()
				check("第 40 关可通过鼠标用扶梯修补铁桶坚果", repair_target.hp == 600 and not w.held_equipment[1])
			end
			local door_magnet = w:place_preplant { id = "Magnetshroom", col = 5, row = 5 }
			door_magnet.asleep = false
			local carrier = w:spawn_zombie("DoorZombie", 5)
			carrier.x = w.board:col_center(6)
			battle.host:advance()
			local door = door_magnet.magnet_item
			check("第 40 关磁力菇把铁门变为可拾取道具",
				door and door.kind == "door" and carrier.hp == 270 and carrier.armor2_hp == 0)
			if door then
				local repair_target = w:place_preplant { id = "IronNut", col = 5, row = 4 }
				repair_target.hp = 100
				battle:mouse_button(app, 0, 1, door.x, w.board:screen_y(door.x, door.y))
				battle.host:advance()
				check("第 40 关可通过鼠标拾取磁力菇上的铁门", w.held_equipment[1] == door)
				local x, y, cw, ch = w.board:screen_cell_rect(5, 4)
				battle:mouse_button(app, 0, 1, x + cw / 2, y + ch / 2)
				battle.host:advance()
				check("第 40 关可通过鼠标用铁门修补铁桶坚果", repair_target.hp == 600 and not w.held_equipment[1])
			end
			battle:enter(app, params)
			w = battle.world
		end
		if stage == 41 then
			battle.intro_active = false
			local pot_rows, pool = {}, {}
			for _, plant in ipairs(w.plants) do
				if plant.kind == "Pot" then
					pot_rows[plant.row] = (pot_rows[plant.row] or 0) + 1
				end
			end
			for _, wave in ipairs(w.level.waves) do
				for _, kind in ipairs(wave.list) do pool[kind] = true end
			end
			local count = 0
			for _ in pairs(pool) do count = count + 1 end
			check("第 41 关以 300 阳光、3000 钱币和 15 个花盆进入三旗屋顶",
				#w.plants == 15 and table.concat(pot_rows, ",") == "3,3,3,3,3" and not battle.tips
				and w.sun == 300 and w.money == 3000 and w.wave_clock.countdown == 15 and flag_count(w) == 3)
			check("第 41 关编队覆盖五种常规僵尸与旗帜", count == 6 and pool.NormalZombie
				and pool.ConeZombie and pool.CatapultZombie and pool.BungiZombie
				and pool.MachineNutZombie and pool.FlagZombie)
			local col, row = 3, 3
			local wall = w:place_preplant { id = "WallNut", col = col, row = row }
			local roller = w:spawn_zombie("MachineNutZombie", row)
			roller.machine_type, roller.x = "yellow", w.board:col_center(5)
			assert(w:hammer(math.floor(roller.x), math.floor(roller.y - w.board.ch * 0.45)))
			for _ = 1, 7 do w:tick(1 / 60) end
			for _ = 1, 70 do w:update_bowling(1 / 60) end
			local part = assert(w.equipment[1])
			local function pick()
				battle:mouse_button(app, 0, 1, part.x, w.board:screen_y(part.x, part.y))
				battle.host:advance()
			end
			pick()
			check("屋顶碎片可点击拾取", w.held_equipment[1] == part)
			battle:frame(app, 0)
			battle:key(app, 256, 1)
			battle.host:advance()
			check("Esc 将碎片放回战场", w.equipment[1] == part and not part.held_by)
			pick()
			local x, y, cw, ch = w.board:screen_cell_rect(col, row)
			battle:mouse_button(app, 0, 1, x + cw / 2, y + ch / 2)
			battle.host:advance()
			battle:frame(app, 0)
			check("在斜坡上点击坚果融合机械碎片，经由战斗命令结算",
				wall._removed and w:plant_at(col, row).kind == "MachineNut-3" and #w.equipment == 0)
			local nut = w:place_preplant { id = "WallNut", col = 2, row = 5 }
			local umbrella_slot
			for i, card in ipairs(w.level.card_slots) do
				if card.kind == "Umbrellaleaf" then umbrella_slot = i end
			end
			battle:key(app, 48 + assert(umbrella_slot), 1)
			click_roof_cell(2, 4)
			battle.host:advance()
			local umbrella = w:plant_at(2, 4)
			check("第 41 关可在邻行斜坡花盆上使用刚解锁的保护伞",
				umbrella and umbrella.kind == "Umbrellaleaf" and umbrella.on.kind == "Pot"
				and umbrella.hp == 1000 and w.sun == 200)
			local truck = w:spawn_zombie("CatapultZombie", 5)
			truck.x = w.board:col_center(w.board.cols) - w.board.cw * 0.1
			for _ = 1, 64 do battle.host:advance() end
			local ball = w.projectiles[1]
			check("第 41 关投篮车瞄准斜坡上的第二列", ball and ball.kind == "basketball"
				and ball.arc_target.col == 2 and ball.arc_target.row == 5)
			for _ = 1, 120 do battle.host:advance() end
			check("第 41 关篮球经过屋顶瞄点上方时保护伞尚未撑开", ball and not ball.reflect_wait
				and umbrella.anim == "idle")
			for _ = 1, 6 do
				if ball and ball.reflect_wait then break end
				battle.host:advance()
			end
			check("第 41 关屋顶保护伞在篮球碰到坚果时拦截",
				nut.hp == nut.max_hp and umbrella.anim == "block" and w.projectiles[1] == ball
				and ball.reflect_wait and not ball.arc_target)
			for _ = 1, 4 do battle.host:advance() end
			battle:frame(app, 0)
			check("第 41 关反弹篮球向上飞出，保护伞保持全部韧性",
				w.projectiles[1] == ball and ball.vy < 0 and ball.reflect_wait == 0
				and umbrella.hp == umbrella.max_hp)
			battle:mouse_button(app, 0, 1, 1730, 54)
			local umbrella_x, umbrella_y, umbrella_w, umbrella_h = w.board:screen_cell_rect(2, 4)
			battle:mouse_button(app, 0, 1, umbrella_x + umbrella_w / 2, umbrella_y + umbrella_h / 2)
			for _ = 1, 211 do battle.host:advance() end
			check("第 41 关铲掉保护伞后下一发篮球扣 60 韧性",
				umbrella._removed and nut.hp == nut.max_hp - 60)
			w.rng = function(count) return count end
			local bungi = w:spawn_zombie("BungiZombie", 1)
			battle.host:advance()
			check("第 41 关蹦极在斜坡上标记最后一株候选植物的格子",
				bungi.bungi_col == 2 and bungi.row == 5)
			local nut_x, nut_y, nut_w, nut_h = w.board:screen_cell_rect(2, 5)
			battle:mouse_button(app, 0, 1, nut_x + nut_w / 2, nut_y + nut_h / 2)
			battle.host:advance()
			check("第 41 关可以从屋顶原落点铲掉被标记的坚果", nut._removed and bungi.bungi_col == 2)
			local replacement = w:place_preplant { id = "WallNut", col = 2, row = 5 }
			for _ = 1, 478 do battle.host:advance() end
			check("第 41 关蹦极带走原格补种的坚果，留下花盆",
				replacement._removed and w:plant_at(2, 5).kind == "Pot")
			battle:enter(app, params)
			w = battle.world
		end
		if stage == 42 then
			local first_loop = assert(Adventure.plan(42, 42, { 1 }, false))
			local later_loop = assert(Adventure.plan(42, 86, { 1 }, false))
			check("通关第 45 关前重玩第 42 关仍有教学，后续周目直接进入四旗战斗",
				first_loop.gold_lesson and not later_loop.gold_lesson and not later_loop.opening_hint
				and later_loop.money == 3000 and flag_count({ level = later_loop }) == 4)
			battle.intro_active = false
			battle:close_tips()
			local barrier = w:place_preplant { id = "TallNut", col = 6, row = 5 }
			local jumper = w:spawn_zombie("SuperPogoZombie", 5)
			local start_x = w.board:col_center(8)
			jumper.x = start_x
			for _ = 1, 300 do battle.host:advance() end
			check("第 42 关瓜跳在屋顶原地蓄满五秒后起跳", jumper.x == start_x and jumper.big_jump_vy == 6)
			for _ = 1, 40 do battle.host:advance() end
			check("第 42 关屋顶大跳分帧推进并越过斜坡上的高坚果",
				(jumper.big_jump_height or 0) > 0 and jumper.x < barrier.x and barrier.hp == barrier.max_hp)
			for _ = 1, 56 do battle.host:advance() end
			check("第 42 关瓜跳落地后保留弹跳杆且大跳只触发一次",
				not jumper.big_jump_vy and jumper.metal and jumper.big_jump_done)
			battle:enter(app, params)
			w = battle.world
			battle.intro_active = false
			local producer = w:place_preplant { id = "Marigold", col = 5, row = 3 }
			producer.coin_timer = 1 / 60
			for _ = 1, 31 do battle.host:advance() end
			local config = require "src.config"
			local text = require "src.ui.text"
			local i18n = require "src.ui.i18n"
			local draw_text, balance_text = text.draw
			text.draw = function(batch, style, label, x, y, ...)
				if x == config.money_hud.x and y == config.money_hud.y then balance_text = label end
				return draw_text(batch, style, label, x, y, ...)
			end
			battle:frame(app, 0)
			local coin = w.suns[1]
			check("第 42 关钱币入场时 HUD 仍显示原余额", coin and coin.coin and coin.vy
				and balance_text == i18n.t("battle.gold_money", 3000))
			for _ = 1, 90 do battle.host:advance() end
			battle:frame(app, 0)
			text.draw = draw_text
			check("第 42 关钱币无需点击，抵达后 HUD 显示新增余额", coin and #w.suns == 0
				and w.money == 3000 + coin.value and balance_text == i18n.t("battle.gold_money", w.money))
			battle:enter(app, params)
			w = battle.world
			battle.intro_active = false
			local function coffee(col, row)
				battle:key(app, 69, 1)
				local x = w.board:col_center(col)
				local y = w.board:screen_y(x, w.board:row_bottom(row) - w.board.ch / 2)
				battle:mouse_button(app, 0, 1, x, y)
				battle:frame(app, 0)
			end
			check("第 42 关开场 3000 钱币，先显示金钱说明",
				w.money == 3000 and #w.plants == 15 and #w.zombies == 0 and not battle.tips)
			for _ = 1, 299 do battle.host:advance() end
			check("五秒介绍结束前常规出怪和演示植物都未入场",
				w.next_wave == 1 and not w.wave_start_time and #w.plants == 15 and #w.zombies == 0)
			battle.host:advance()
			check("说明结束后布置金盏花", w:plant_at(2, 3).kind == "Marigold" and #w.zombies == 0)
			battle.host:advance()
			local rows = {}
			for _, z in ipairs(w.zombies) do
				if z.kind == "NormalZombie" then rows[z.row] = true end
			end
			check("银卷心菜教学有五路普僵并补 1000 钱币",
				#w.zombies == 5 and rows[1] and rows[2] and rows[3] and rows[4] and rows[5]
				and w:plant_at(3, 2).kind == "SilverCabbage" and w.money == 4000
				and not w.wave_start_time and w.gold_tool)
			coffee(3, 2)
			check("金咖啡豆升级银卷心菜，花费 1000 钱币并预约大招",
				w:plant_at(3, 2).kind == "GoldCabbage" and w.money == 3000 and #w.projectiles == 0)
			for _ = 1, 239 do battle.host:advance() end
			check("升级后的四秒说明期间暂缓红眼巨人入场",
				w.gold_lesson == "link_hint" and not w:plant_at(5, 3) and w.next_wave == 1)
			battle.host:advance()
			local corn_count, giant_count = 0, 0
			for _, plant in ipairs(w.plants) do
				if plant.kind == "GoldCorn" and plant.on and plant.on.kind == "GoldPot" then
					corn_count = corn_count + 1
				end
			end
			for _, z in ipairs(w.zombies) do
				if z.kind == "RedGargantuar" and z.row == 3 then giant_count = giant_count + 1 end
			end
			check("教学第二段配置五株金花盆金玉米和五只红眼巨人",
				corn_count == 5 and giant_count == 5 and w.money == 7000)
			coffee(5, 3)
			local casting, bombs = 0, 0
			for _, plant in ipairs(w.plants) do
				if plant.kind == "GoldCorn" and plant.gold_cast_at and plant.anim == "shoot3" then
					casting = casting + 1
				end
			end
			for _, shot in ipairs(w.projectiles) do
				if shot.kind == "gold_bomb" then bombs = bombs + 1 end
			end
			check("在金花盆使用金咖啡豆只扣一次费用并联动五株",
				w.money == 4000 and bombs == 0 and casting == 5)
			for _ = 1, 360 do
				battle.host:advance()
				if not w.gold_lesson then break end
			end
			check("金玉米联动打完演示战并自动清理教学列",
				w.next_wave == 1 and w.wave_start_time and not w.gold_lesson and w.wave_clock.countdown == 5
				and not w:plant_at(5, 1) and not w:plant_at(5, 3) and not w:plant_at(5, 5))
			for _ = 1, 299 do battle.host:advance() end
			check("演示结束五秒之前保留第一波", w.next_wave == 1)
			battle.host:advance()
			check("演示结束满五秒放行第一波", w.next_wave == 2)
			battle:enter(app, params)
			w = battle.world
		end
		if stage == 43 then
			check_terminal_roof(w, stage, "BucketNutZombie,BucketZombie,ConeZombie,Gargantuar,NormalZombie")
			battle.intro_active = false
			battle:close_tips()
			for _, card in ipairs(battle.hud.cards) do
				if card.kind == "Melonpult" then
					battle:mouse_button(app, 0, 1, card.x + card.w / 2, card.y + card.h / 2)
					break
				end
			end
			local x, y, width, height = w.board:screen_cell_rect(3, 3)
			battle:mouse_button(app, 0, 1, x + width / 2, y + height / 2)
			battle.host:advance()
			local plant = w:plant_at(3, 3)
			check("第 43 关用初始 300 阳光把西瓜投手种在屋顶花盆上",
				plant.kind == "Melonpult" and plant.on.kind == "Pot" and w.sun == 0)
			local giant = w:spawn_zombie("Gargantuar", 3)
			local nearby = w:spawn_zombie("NormalZombie", 4)
			local distant = w:spawn_zombie("NormalZombie", 5)
			for _, zombie in ipairs({ giant, nearby, distant }) do
				zombie.x, zombie.freeze_timer = w.board:col_center(9), 6
			end
			for _ = 1, 300 do battle.host:advance() end
			check("第 43 关西瓜命中巨人并溅射相邻行，隔行无伤",
				giant.hp == giant.max_hp - 80 and nearby.hp == nearby.max_hp - 26 and distant.hp == distant.max_hp)
			giant.hp = giant.max_hp / 2 + 25
			-- 从第二次命中开始验证冻结中的投掷，留足投手的下一轮检查和飞行时间。
			giant.freeze_timer = 5
			for _ = 1, 300 do
				battle.host:advance()
				if giant.state == "throw" then
					break
				end
			end
			check("第 43 关西瓜使巨人跌破半血并开始投掷", giant.state == "throw" and #w.zombies == 3)
			for _ = 1, 30 do battle.host:advance() end
			check("第 43 关巨人解冻前暂停投掷动作", giant.freeze_timer > 0
				and giant.imp_throw_elapsed == 0 and #w.zombies == 3)
			for _ = 1, 5 * 60 + 160 do
				battle.host:advance()
				if w.zombies[4] then
					break
				end
			end
			local imp = w.zombies[4]
			check("第 43 关小鬼从屋顶空中入场", imp and imp.kind == "ImpZombie"
				and imp.state == "thrown" and imp.imp_height == 1.5 and imp.row == 3)
			for _ = 1, 100 do battle.host:advance() end
			check("第 43 关小鬼越过屋顶斜坡并恢复行进", imp and imp.state == "walk" and imp.x < giant.x)
			local pot = w:plant_at(5, 1)
			local nut = w:place_preplant { id = "WallNut", col = 5, row = 1 }
			local crusher = w:spawn_zombie("Gargantuar", 1)
			crusher.x = nut.x + w.board.cw * 0.3
			battle.host:advance()
			for _ = 1, 109 do battle.host:advance() end
			check("第 43 关巨人抬锤时屋顶坚果仍在花盆上",
				pot and nut.on == pot and crusher.state == "attack" and nut.hp == nut.max_hp)
			battle.host:advance()
			check("第 43 关落锤一并压碎坚果和花盆", pot and pot._removed and nut._removed)
			battle:enter(app, params)
			w = battle.world
		end
		if stage == 44 then
			check_terminal_roof(w, stage, "BucketZombie,CherryCatapultZombie,ConeZombie,IronGargantuar,NormalZombie,PogoZombie")
			-- 先验证屋顶的炮击和吸取输入，再重开无额外资源的整关测试。
			battle.intro_active = false
			w.sun = 1000
			assert(w:plant(4, 3, "Cornpult"))
			for _ = 1, 480 do w:tick(1 / 60) end
			assert(w:plant(5, 3, "Cornpult"))
			wait_for_card(w, "CobCannon")
			assert(w:plant(5, 3, "CobCannon"))
			local function click_cell(col, row)
				local x = w.board:col_center(col)
				local y = w.board:screen_y(x, w.board:row_bottom(row) - w.board.ch / 2)
				battle:mouse_button(app, 0, 1, x, y)
			end
			for _ = 1, 35 * 60 + 64 do battle.host:advance() end
			click_cell(4, 3)
			check("第 44 关入膛完成前点炮身不会瞄准", battle.tool ~= "cannon")
			battle.host:advance()
			click_cell(4, 3)
			check("点击玉米炮副格进入瞄准", battle.tool == "cannon")
			local aim_x = math.floor(w.board:col_center(3) + 20)
			local aim_y = math.floor(w.board:row_bottom(1) - w.board.ch / 2 + 12)
			battle:mouse_button(app, 0, 1, aim_x, w.board:screen_y(aim_x, aim_y))
			battle.host:advance()
			check("瞄准刚确认时等待射击动画", #w.projectiles == 0)
			for _ = 1, 113 do battle.host:advance() end
			local shot = w.projectiles[1]
			check("屋顶斜坡上保留鼠标的格内落点", shot and shot.kind == "cannon"
				and shot.arc_target.x == aim_x and shot.arc_target.row == 1
				and shot.arc_target.y - w.board.ch / 2 == aim_y)
			local giant = assert(w:spawn_zombie("IronGargantuar", 4))
			giant.x = w.board:col_center(6)
			for _, card in ipairs(battle.hud.cards) do
				if card.kind == "Magnetshroom" then
					battle:mouse_button(app, 0, 1, card.x + card.w / 2, card.y + card.h / 2)
					break
				end
			end
			click_cell(4, 4)
			battle.host:advance()
			check("第 44 关从顶栏种下的磁力菇能吸走机械巨人头颅",
				w:plant_at(4, 4).kind == "Magnetshroom" and not giant.metal and giant.hp == giant.max_hp // 3)
			local magnet = w:plant_at(4, 4)
			local pot = magnet.on
			giant.x = magnet.x + 20
			battle.host:advance()
			check("第 44 关掉头机械巨人仍会碾压屋顶植物和花盆",
				magnet._removed and pot._removed and giant.state == "walk" and not giant.metal)
			local cannon = w:plant_at(5, 3)
			local crusher = w:spawn_zombie("IronGargantuar", 3)
			-- 只让机械巨人的碰撞框覆盖副格，给主格的花盆留出间隙。
			crusher.x = w.board:col_center(4) - 0.3 * w.board.cw
			battle.host:advance()
			check("第 44 关从玉米炮左侧副格碾压时释放两格占用",
				cannon._removed and w:plant_at(5, 3).kind == "Pot" and not w:plant_at(4, 3))
			local defense_select = setmetatable({}, { __index = SeedSelect })
			defense_select:enter(app)
			defense_select:frame(app, 0)
			choose_roof_cards(defense_select, catapult_first_cards)
			check("第 44 关重新选卡后从完整开局进入四旗战斗", SWITCH and SWITCH.name == "battle"
				and SWITCH.params.adventure_stage == 44 and #SWITCH.params.picks == 10)
			battle:enter(app, assert(SWITCH).params)
			w = battle.world
		end
		local roof_rows = stage == 40 and { 5, 3, 2, 4, 1 } or nil
		local defend = stage == 42 and GoldRoof.defense(w, false)
			or stage == 41 and UmbrellaRoof.defense(w, false) or function(world)
			if stage >= 43 or early_roof then
				defend_four_flags(world, stage == 44, early_roof, roof_rows)
			else
				roof_defense(world, stage)
			end
		end
		finish_adventure(battle, nil, defend)
		local full_waves = stage <= 38 and 10 or stage <= 40 and 20 or stage <= 42 and 30 or 40
		check(("第 %d 关清场并结算奖励"):format(stage),
			w.state == "won" and #w.level.waves == full_waves and w.next_wave == full_waves + 1
			and first_reward(battle) == (reward or nil)
			and Save.adventure_cleared() == stage, w.state)
		if stage == 37 and w.state == "won" then
			SWITCH = nil
			click_button(battle, battle.result_buttons[1])
			check("领取花盆后接续第 38 关战前选卡",
				SWITCH and SWITCH.name == "seed_select" and SWITCH.params.adventure_stage == 38)
		end
		if stage == 38 and w.state == "won" then
			SWITCH = nil
			click_button(battle, battle.result_buttons[1])
			check("领取玉米投手后接续第 39 关战前选卡",
				SWITCH and SWITCH.name == "seed_select" and SWITCH.params.adventure_stage == 39)
		end
		if stage == 39 and w.state == "won" then
			SWITCH = nil
			click_button(battle, battle.result_buttons[1])
			check("领取大蒜后接续第 40 关战前选卡",
				SWITCH and SWITCH.name == "seed_select" and SWITCH.params.adventure_stage == 40)
		end
		if stage == 40 and w.state == "won" then
			SWITCH = nil
			click_button(battle, battle.result_buttons[1])
			check("领取叶子保护伞后接续第 41 关战前选卡",
				SWITCH and SWITCH.name == "seed_select" and SWITCH.params.adventure_stage == 41)
		end
		if stage == 41 and w.state == "won" then
			SWITCH = nil
			click_button(battle, battle.result_buttons[1])
			check("领取金盏花后接续第 42 关战前选卡",
				SWITCH and SWITCH.name == "seed_select" and SWITCH.params.adventure_stage == 42)
		end
		if stage == 42 and w.state == "won" then
			SWITCH = nil
			click_button(battle, battle.result_buttons[1])
			check("领取西瓜投手后接续第 43 关战前选卡",
				SWITCH and SWITCH.name == "seed_select" and SWITCH.params.adventure_stage == 43)
		end
		if stage == 43 and w.state == "won" then
			SWITCH = nil
			click_button(battle, battle.result_buttons[1])
			check("领取玉米加农炮后接续第 44 关战前选卡",
				SWITCH and SWITCH.name == "seed_select" and SWITCH.params.adventure_stage == 44)
		end
		Save.reset()
		if stage == 37 then
			local unlocked = Adventure.cards(37)
			local primary, secondary = unlocked[#unlocked - 1], unlocked[#unlocked]
			check("第 37 关读档保留花盆主副卡与基础冷却",
				Save.adventure_cleared() == 37 and primary.kind == "Pot" and not primary.secondary
				and primary.cost == 25 and secondary.kind == "Pot" and secondary.secondary and secondary.cost == 50)
		elseif stage == 38 then
			local unlocked = Adventure.cards(38)
			local primary, secondary = unlocked[#unlocked - 1], unlocked[#unlocked]
			check("第 38 关读档保留玉米投手主副卡", Save.adventure_cleared() == 38
				and primary.kind == "Cornpult" and not primary.secondary
				and secondary.kind == "Cornpult" and secondary.secondary and secondary.cost == 2 * primary.cost)
		elseif stage == 39 then
			local unlocked = Adventure.cards(39)
			local primary, secondary = unlocked[#unlocked - 1], unlocked[#unlocked]
			check("第 39 关读档保留大蒜主副卡", Save.adventure_cleared() == 39
				and primary.kind == "Garlic" and not primary.secondary
				and secondary.kind == "Garlic" and secondary.secondary and secondary.cost == 2 * primary.cost)
		elseif stage == 40 then
			local unlocked = Adventure.cards(40)
			local primary, secondary = unlocked[#unlocked - 1], unlocked[#unlocked]
			check("第 40 关读档保留叶子保护伞主副卡", Save.adventure_cleared() == 40
				and primary.kind == "Umbrellaleaf" and not primary.secondary
				and secondary.kind == "Umbrellaleaf" and secondary.secondary and secondary.cost == 2 * primary.cost)
		elseif stage == 41 then
			local unlocked = Adventure.cards(41)
			local primary, secondary = unlocked[#unlocked - 1], unlocked[#unlocked]
			check("第 41 关读档保留金盏花主副卡", Save.adventure_cleared() == 41
				and primary.kind == "Marigold" and not primary.secondary
				and secondary.kind == "Marigold" and secondary.secondary and secondary.cost == 2 * primary.cost)
		elseif stage == 42 then
			local unlocked = Adventure.cards(42)
			local primary, secondary = unlocked[#unlocked - 1], unlocked[#unlocked]
			check("第 42 关读档保留西瓜投手主副卡", Save.adventure_cleared() == 42
				and primary.kind == "Melonpult" and not primary.secondary and primary.cost == 300
				and secondary.kind == "Melonpult" and secondary.secondary and secondary.cost == 600)
		end
	end
	cards = Adventure.cards(44)
	check("读档保留第 44 关通关与玉米加农炮主副卡", Save.adventure_cleared() == 44
		and cards[#cards - 1].kind == "CobCannon" and cards[#cards].secondary)

	local final_select = setmetatable({}, { __index = SeedSelect })
	SWITCH = nil
	final_select:enter(app)
	check("第 44 关进度接续到第 45 关传送带", SWITCH and SWITCH.name == "battle"
		and SWITCH.params.adventure_stage == 45 and not SWITCH.params.picks)
	local final_battle = setmetatable({}, { __index = Battle })
	final_battle:enter(app, assert(SWITCH).params)
	local final_world = assert(final_battle.world)
	check_terminal_roof(final_world, 45, "BungiZombie,CatapultZombie,CherryCatapultZombie,ConeZombie,Gargantuar,"
		.. "IronGargantuar,LadderZombie,MachineNutZombie,NormalZombie,PogoZombie,SuperPogoZombie")
	check("第 45 关为零初始阳光的四旗屋顶传送带", final_world.board.key == "Roof" and flag_count(final_world) == 4
		and final_world.sun == 0 and not final_world.level.card_slots and final_world.conveyor.interval == 3)
	final_battle.intro_active = false
	final_world:tick(1 / 60)
	check("第 45 关战斗首帧发卡且不消耗阳光", #final_world.conveyor.items == 1 and final_world.sun == 0)
	for _ = 1, 179 do final_world:tick(1 / 60) end
	check("第 45 关两次发卡之间等待三秒", #final_world.conveyor.items == 1)
	final_world:tick(1 / 60)
	check("第 45 关等足三秒后发出第二张卡", #final_world.conveyor.items == 2)
	check("第 45 关花盆和西瓜投手各占三个抽卡位置",
		table.concat(final_world.level.conveyor.list, ",")
		== "Pot,Cornpult,Melonpult,Cabbagepult,Umbrellaleaf,Pot,Cornpult,Melonpult,Cabbagepult,Umbrellaleaf,Pot,Melonpult,IceShroom,Jalapeno")
	local full_belt = World.new(final_world.level)
	for _ = 1, 36 * 60 + 1 do full_belt:tick(1 / 60) end
	local full_timer = full_belt.conveyor.timer
	for _ = 1, 60 do full_belt:tick(1 / 60) end
	check("第 45 关满 13 张时暂停发卡，期间没有天降阳光",
		#full_belt.conveyor.items == 13 and full_belt.conveyor.timer == full_timer and #full_belt.suns == 0)
	local function final_belt_defense(w)
		local rows, defense_cols = { 3, 2, 4, 1, 5 }, { 2, 4, 6, 1, 3, 5 }
		local nearest, count, pressure = {}, {}, {}
		for _, zombie in ipairs(w.zombies) do
			if zombie.state ~= "die" and not zombie.charmed and not zombie.bungi_timer then
				local row = zombie.row
				count[row] = (count[row] or 0) + 1
				pressure[row] = (pressure[row] or 0) + math.min(1800, zombie.hp)
				if not nearest[row] or zombie.x < nearest[row].x then nearest[row] = zombie end
			end
		end
		local function plant_in_row(row, kind, columns)
			for _, col in ipairs(columns) do
				if w:plant(col, row, kind) then return true end
			end
		end
		for _, plant in ipairs(w.plants) do
			if (plant.kind == "Umbrellaleaf" or plant.kind == "CornUmbrella") and plant.hp <= 350
				and Fertilizer.use(w, plant.col, plant.row) then return end
		end
		for _, row in ipairs(rows) do
			local zombie = nearest[row]
			local exposed = w.mowers[row].used
			if zombie and zombie.x < w.board:col_center(exposed and 5.4 or 4.2)
				and (pressure[row] >= 2800 and (count[row] >= 3 or zombie.hp > 950)
					or exposed or zombie.x < w.board:col_center(2.8)) then
				if plant_in_row(row, "Jalapeno", { 7, 2, 4, 6, 1, 3, 5, 8 }) then return end
				if w:conveyor_has("Jalapeno") then
					for _, col in ipairs({ 7, 8, 6, 5, 4, 3, 2, 1 }) do
						local plant = w:shovel_target(col, row)
						if plant and plant.on then
							w:remove_plant(plant, "shovel")
							if w:plant(col, row, "Jalapeno") then return end
						end
					end
				end
				if zombie.x < w.board:col_center(3.5)
					and w:hammer(math.floor(zombie.x), math.floor(zombie.y - w.board.ch * 0.45)) then return end
			end
		end
		for _, col in ipairs(defense_cols) do
			for _, row in ipairs(rows) do
				local plant = w:plant_at(col, row)
				if plant and plant.kind == "Melonpult" and w:plant(col, row, "IceShroom") then return end
			end
		end
		for _, col in ipairs({ 6, 4, 2, 5, 3, 1, 8 }) do
			for _, row in ipairs(rows) do
				local plant = w:plant_at(col, row)
				if plant and (plant.kind == "Umbrellaleaf" and w:plant(col, row, "Cornpult")
					or plant.kind == "Cornpult" and w:plant(col, row, "Umbrellaleaf")) then return end
			end
		end
		for _, col in ipairs({ 2, 4, 6, 1, 3, 5, 7, 8 }) do
			for _, row in ipairs(rows) do
				if not w:plant_at(col, row) and w:plant(col, row, "Pot") then return end
			end
		end
		-- 后场两把伞覆盖五行，靠前的花盆留作辣椒落点。
		for _, row in ipairs({ 2, 4 }) do
			local covered
			for col = 1, 3 do
				local plant = w:plant_at(col, row)
				covered = covered or plant and (plant.kind == "CornUmbrella" or plant.kind == "Umbrellaleaf")
			end
			if not covered and plant_in_row(row, "Umbrellaleaf", { 2, 1, 3 }) then return end
		end
		-- 优先补回失去投手的行，免得其余行继续叠加火力。
		local defended = {}
		for _, plant in ipairs(w.plants) do
			if not plant._removed and (plant.kind == "Melonpult" or plant.kind == "WinterMelon"
				or plant.kind == "Cabbagepult" or plant.kind == "Cornpult") then
				defended[plant.row] = true
			end
		end
		for _, row in ipairs(rows) do
			if not defended[row] and (nearest[row] or w.time >= 35) then
				for _, kind in ipairs({ "Melonpult", "Cornpult", "Cabbagepult" }) do
					if plant_in_row(row, kind, { 2, 4, 6, 3, 5, 1, 8 }) then return end
				end
			end
		end
		local belt_count = #w.conveyor.items
		if (w.time > 100 or belt_count >= 8) and w:conveyor_has("Melonpult") then
			for _, col in ipairs(defense_cols) do
				for _, row in ipairs(rows) do
					local plant = w:shovel_target(col, row)
					if plant and plant.on and (plant.kind == "Cabbagepult" or plant.kind == "Cornpult" and belt_count >= 9) then
						w:remove_plant(plant, "shovel")
						if w:plant(col, row, "Melonpult") then return end
					end
				end
			end
		end
		for _, columns in ipairs({ { 2 }, { 4 }, { 6 }, { 1, 3, 5, 8 } }) do
			for _, row in ipairs(rows) do
				if plant_in_row(row, "Melonpult", columns) then return end
			end
		end
		for _, row in ipairs(rows) do
			if nearest[row] or w.time >= 35 then
				for _, kind in ipairs({ "Cabbagepult", "Cornpult" }) do
					if plant_in_row(row, kind, { 2, 4, 6, 3, 5, 1, 8 }) then return end
				end
			end
		end
		if belt_count >= 8 then
			for _, row in ipairs(rows) do
				if plant_in_row(row, "Umbrellaleaf", { 2, 4, 6, 1, 3, 5, 8 })
					or plant_in_row(row, "IceShroom", { 7, 2, 4, 6, 1, 3, 5, 8 }) then return end
			end
		end
	end
	finish_adventure(final_battle, nil, final_belt_defense)
	local rewards = final_battle.adventure_rewards
	check("第 45 关清场并解锁六种植物", final_world.state == "won"
		and rewards and table.concat(rewards, ",") == "ElectricOnion,Chrysantheautumn,IcePeach,FrozenPear,PassionFruit,PineFurnace"
		and Save.adventure_cleared() == 45, final_world.state)
	Save.reset()
	check("终关进度读档后保留，且没有第 46 关", Save.adventure_cleared() == 45 and Adventure.next_stage(45) == nil)
	SWITCH = nil
	click_button(final_battle, final_battle.result_buttons[1])
	check("终关结算进入新一周目第 1 关", SWITCH and SWITCH.name == "seed_select"
		and SWITCH.params.adventure_stage == 1)

	local replay_select = setmetatable({}, { __index = SeedSelect })
	replay_select:enter(app, SWITCH.params)
	replay_select:frame(app, 0)
	check("旧终关存档继续时保留全部植物并默认锁定七张",
		replay_select.stage == 1 and #replay_select.cards == #Adventure.cards(45) and replay_select:chosen_count() == 7)
	local locked, cards_fit = {}, true
	local Catalog = require "src.data.catalog"
	for index, card in ipairs(replay_select.cards) do
		if card.locked then
			locked[#locked + 1] = index
			check("戴夫只锁定基础植物主卡 " .. card.kind, not card.secondary
				and Catalog.plant(card.kind).kinds[1] == "基础植物")
		end
		local button = replay_select.options[index]
		cards_fit = cards_fit and button.w >= 87 and button.y + button.h < replay_select.buttons[#replay_select.buttons].y
	end
	check("二周目完整卡池留在确认区上方", cards_fit)
	click_button(replay_select, replay_select.options[locked[1]])
	check("点击戴夫卡不能移除，构建层也拒绝缺锁定卡", replay_select:chosen_count() == 7
		and not Adventure.plan(1, 45, { 1 }))
	local reopened_replay = setmetatable({}, { __index = SeedSelect })
	reopened_replay:enter(app)
	for _, index in ipairs(locked) do
		check("退出再进入仍保留同一张戴夫卡 " .. index, reopened_replay.options[index].active)
	end
	for _, i in ipairs({ 1, 3 }) do
		if not replay_select.options[i].active then
			click_button(replay_select, replay_select.options[i])
		end
	end
	for _, i in ipairs({ 2, 4, 5, 7 }) do
		if not replay_select.options[i].active then
			click_button(replay_select, replay_select.options[i])
		end
	end
	check("戴夫主卡计入十个卡槽上限", replay_select:chosen_count() == 10)
	SWITCH = nil
	click_button(replay_select, replay_select.buttons[#replay_select.buttons])
	local replay_battle = setmetatable({}, { __index = Battle })
	replay_battle:enter(app, assert(SWITCH).params)
	local replay = assert(replay_battle.world)
	check("二周目第 1 关跳过教程并增加十波", not replay.level.wave_start_plant and not replay.level.adventure_hint
		and #replay.level.waves == #Adventure.plan(1, 0, { 3 }).waves + 10 and replay.next_wave == 1)
	check("二周目第 1 关保留已解锁的手套、肥料和锤子",
		replay.level.glove_enabled and replay.fertilizer_due and replay.hammer_ready_at ~= nil)
	local save_path = Save.PATH
	Save.PATH = save_path .. "/invalid"
	finish_adventure(replay_battle, nil, defend_opening)
	Save.PATH = save_path
	check("二周目胜利落盘失败时保留原进度", replay.state == "won"
		and replay_battle.adventure_save_failed and Save.adventure_cleared() == 45)
	click_button(replay_battle, replay_battle.result_buttons[1])
	check("二周目第 1 关实际通过后进度进入第 2 关并且不重复解锁",
		replay.state == "won" and Save.adventure_cleared() == 46
		and Adventure.resume(46) == 2 and replay_battle.adventure_rewards == nil, replay.state)
	Save.reset()
	local next_replay = setmetatable({}, { __index = SeedSelect })
	next_replay:enter(app)
	local changed = false
	for _, index in ipairs(locked) do
		changed = changed or not next_replay.options[index].active
	end
	check("二周目读档接续第 2 关并刷新戴夫卡", next_replay.stage == 2 and next_replay:chosen_count() == 7 and changed)

	local settings = setmetatable({}, { __index = require "src.scenes.settings" })
	settings:enter(app)
	settings:frame(app, 0)
	click_button(settings, settings.dave_btn)
	Save.reset()
	next_replay:enter(app)
	check("从设置关闭戴夫选卡后读档可以自由选卡", next_replay:chosen_count() == 0
		and Adventure.plan(2, 46, { 1 }, Save.get("adventure_dave")) ~= nil)
	local conveyor_replay = Adventure.plan(45, 89)
	check("后续周目的传送带仍跳过选卡", conveyor_replay.conveyor and not conveyor_replay.card_slots
		and #conveyor_replay.waves == #Adventure.plan(45, 44).waves + 10)
	for stage = 1, 45 do
		local first_picks, replay_picks
		if not Adventure.is_conveyor(stage) then
			local required = Adventure.required_plant(stage)
			first_picks, replay_picks = { 1 }, { 1 }
			if required then
				for index, card in ipairs(Adventure.cards(stage - 1, stage)) do
					if card.kind == required and not card.secondary then
						first_picks[1] = index
						break
					end
				end
			end
		end
		local first = assert(Adventure.plan(stage, stage - 1, first_picks))
		for _, previous_rounds in ipairs({ 1, 2 }) do
			local level = assert(Adventure.plan(stage, previous_rounds * 45 + stage - 1, replay_picks, false))
			local wave = level.waves[#first.waves]
			check(("冒险第 %d 关第 %d 周目固定增加十波和一旗"):format(stage, previous_rounds + 1),
				#level.waves == #first.waves + 10 and flag_count({ level = level }) == flag_count({ level = first }) + 1
				and wave.big and wave.list[level.wave_pool and 1 or 2] == "FlagZombie"
				and wave.at == first.waves[#first.waves].at)
		end
	end
	local day_replay_cards = { PeaShooter = true, SunFlower = true, CherryBomb = true,
		WallNut = true, PotatoMine = true, Chomper = true, TallNut = true }
	local late_day_replay_cards = { PeaShooter = true, SunFlower = true, CherryBomb = true, WallNut = true,
		Melonpult = true, IceShroom = true, DoomShroom = true, Jalapeno = true, PotatoMine = true }
	for stage = 2, 9 do
		local replay_picker = setmetatable({}, { __index = SeedSelect })
		replay_picker:enter(app)
		replay_picker:frame(app, 0)
		check(("二周目读档接续第 %d 关"):format(stage), replay_picker.stage == stage
			and Save.adventure_cleared() == 44 + stage)
		local deck = stage >= 7 and late_day_replay_cards or day_replay_cards
		for index, card in ipairs(replay_picker.cards) do
			if deck[card.kind] and (not card.secondary or card.kind == "CherryBomb") then
				click_button(replay_picker, replay_picker.options[index])
			end
		end
		SWITCH = nil
		click_button(replay_picker, replay_picker.buttons[#replay_picker.buttons])
		assert(SWITCH and SWITCH.name == "battle" and SWITCH.params.adventure_stage == stage)
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, SWITCH.params)
		local world = battle.world
		local wave_count = stage <= 3 and 20 or stage <= 6 and 30 or 40
		check(("二周目第 %d 关空场开局并保留已解锁工具"):format(stage),
			world.board.key == "Day" and world.sun == 500 and #world.plants == 0
			and not world.glove_lesson and not world.practice_step and not battle.lesson_panel
			and #world.level.card_slots == #SWITCH.params.picks
			and world.level.glove_enabled and world.fertilizer_due and world.hammer_ready_at == 0
			and world.next_wave == 1 and world.wave_clock.countdown == 15
			and #world.level.waves == wave_count and flag_count(world) == wave_count // 10)
		local defend = stage >= 7 and DayAdventure.defend_replay or stage >= 4 and DayAdventure.defend or defend_opening
		finish_adventure(battle, nil, defend)
		Save.reset()
		check(("二周目第 %d 关打完 %d 波，重读存档并且不重复解锁"):format(stage, wave_count),
			world.state == "won" and world.next_wave == wave_count + 1 and not battle.adventure_rewards
			and Save.adventure_cleared() == 45 + stage, world.state)
		SWITCH = nil
		click_button(battle, assert(battle.result_buttons)[1])
		check(("二周目第 %d 关结算进入第 %d 关选卡"):format(stage, stage + 1),
			SWITCH and SWITCH.name == "seed_select" and SWITCH.params.adventure_stage == stage + 1)
	end
	for stage = 10, 18 do
		local replay_picker = setmetatable({}, { __index = SeedSelect })
		replay_picker:enter(app, { adventure_stage = stage })
		replay_picker:frame(app, 0)
		local puff_secondary
		if stage >= 16 then
			local picks
			picks, puff_secondary = late_night_picks(stage, true)
			for _, index in ipairs(picks) do
				click_button(replay_picker, replay_picker.options[index])
			end
		else
			local deck = { SunFlower = true, PeaShooter = true, SmallPuff = true, FumeShroom = true,
				Gravebuster = true, Melonpult = true, WallNut = true, CherryBomb = true, HypnoShroom = true }
			if stage >= 13 then
				deck.FumeShroom, deck.Gravebuster = nil, nil
				deck.IceShroom, deck.DoomShroom, deck.Jalapeno = true, true, true
			end
			for i, card in ipairs(replay_picker.cards) do
				if not card.secondary and deck[card.kind] then
					click_button(replay_picker, replay_picker.options[i])
				end
			end
		end
		click_button(replay_picker, replay_picker.buttons[#replay_picker.buttons])
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, SWITCH.params)
		local world = battle.world
		if puff_secondary then
			-- 留出时间种后排向日葵，补开战后被伴舞或撑杆突破的行。
			local sunflower_until = ({ [16] = 155, [17] = 205, [18] = 135 })[stage]
			local rows = stage == 17 and { 3, 2, 1, 4, 5 }
				or stage == 16 and { 1, 5, 3, 2, 4 } or nil
			finish_late_night(battle, puff_secondary, sunflower_until, rows, stage <= 17 and "tallnut" or nil)
		elseif stage >= 13 then
			finish_adventure(battle, nil, defend_classic_night)
		else
			finish_adventure(battle, function(w)
				if armor_defense(w) then return true end
				for _, z in ipairs(w.zombies) do
					if z.state ~= "die" and not z.charmed then
						if w:plant(3, z.row, "Melonpult") then return true end
						local col = w.board:cell_at(z.x, z.y - 1)
						if col and col <= 4 and w:plant(col, z.row, "CherryBomb") then return true end
					end
				end
			end)
		end
		local wave_count = stage >= 16 and 40 or stage >= 13 and 30 or 20
		check(("二周目第 %d 关从选卡进入，打完 %d 波后保存且不重复解锁"):format(stage, wave_count),
			battle.adventure_stage == stage and world.state == "won" and #world.level.waves == wave_count
			and world.next_wave == wave_count + 1 and not world.level.puff_lesson
			and not world.level.night_lesson and not battle.adventure_rewards
			and Save.adventure_cleared() == 45 + stage, world.state)
		Save.reset()
	end
	for stage = 19, 24 do
		local picker = setmetatable({}, { __index = SeedSelect })
		picker:enter(app, { adventure_stage = stage })
		picker:frame(app, 0)
		local picks, lily_secondary, _, kelp_secondary = adventure_pool_picks(stage, true)
		for _, index in ipairs(picks) do
			click_button(picker, picker.options[index])
		end
		click_button(picker, picker.buttons[#picker.buttons])
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, SWITCH.params)
		if stage == 19 then
			battle.intro_active = false
			battle:frame(app, 0)
			check("二周目第 19 关显示睡莲提示且倒计时继续",
				battle.toast == i18n.t "adventure.pool_lesson" and not battle.tips and battle.world.time > 0)
		end
		finish_adventure_pool(battle, lily_secondary, nil, kelp_secondary)
		local world = battle.world
		local wave_count = stage >= 23 and 40 or stage >= 21 and 30 or 20
		check(("二周目第 %d 关从正常入口打完 %d 波，通关进度已保存"):format(stage, wave_count),
			battle.adventure_stage == stage and world.state == "won" and #world.level.waves == wave_count
			and world.next_wave == wave_count + 1
			and not battle.adventure_rewards and Save.adventure_cleared() == 45 + stage, world.state)
		Save.reset()
	end
	for stage = 25, 27 do
		local picker = setmetatable({}, { __index = SeedSelect })
		SWITCH = nil
		picker:enter(app, { adventure_stage = stage })
		if stage ~= 27 then
			picker:frame(app, 0)
			for _, index in ipairs(PoolAdventure.picks(stage, true)) do
				click_button(picker, picker.options[index])
			end
			click_button(picker, picker.buttons[#picker.buttons])
		else
			check("二周目第 27 关仍直接进入传送带",
				SWITCH and SWITCH.name == "battle" and not SWITCH.params.picks)
		end
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, SWITCH.params)
		finish_adventure(battle, nil, function(world)
			if stage == 27 then
				PoolAdventure.defend_conveyor(world)
			else
				PoolAdventure.defend_pick_stage(world, stage)
			end
		end)
		local world = battle.world
		check(("二周目第 %d 关打完五十波后保存且不重复解锁"):format(stage),
			battle.adventure_stage == stage and world.state == "won" and #world.level.waves == 50
			and world.next_wave == 51 and flag_count(world) == 5
			and not battle.adventure_rewards and Save.adventure_cleared() == 45 + stage, world.state)
		Save.reset()
	end
	for stage = 28, 36 do
		local battle, defense = enter_fog_adventure(stage, true)
		local w = battle.world
		local waves = stage <= 29 and 20 or stage <= 31 and 30 or stage <= 33 and 40 or 50
		check(("二周目第 %d 关保留锤子且直接起算首波"):format(stage),
			w.level.hammer_enabled and w.wave_clock.countdown == 15 and not w.lumos_lesson and not w.magnet_lesson)
		finish_adventure(battle, nil, defense)
		check(("二周目第 %d 关从正常入口打完 %d 波，通关进度已保存"):format(stage, waves),
			w.state == "won" and w.next_wave == waves + 1 and #w.level.waves == waves
			and not battle.adventure_rewards and Save.adventure_cleared() == 45 + stage, w.state)
		Save.reset()
	end
	local roof_replay_cards = { SunFlower = true, Cabbagepult = true, Pot = true, Magnetshroom = true,
		Melonpult = true, IceShroom = true, DoomShroom = true, Jalapeno = true, CherryBomb = true }
	local catapult_replay_cards = { SunFlower = true, Cabbagepult = true, Pot = true, Umbrellaleaf = true,
		Marigold = true, Melonpult = true, IceShroom = true, DoomShroom = true, Jalapeno = true, CherryBomb = true }
	for stage = 37, 45 do
		local picker = setmetatable({}, { __index = SeedSelect })
		SWITCH = nil
		picker:enter(app, { adventure_stage = stage })
		if stage ~= 45 then
			picker:frame(app, 0)
			choose_roof_cards(picker, stage == 44 and catapult_replay_cards or stage == 43 and roof_wave_cards
				or stage == 42 and GoldRoof.cards(true)
				or stage == 41 and UmbrellaRoof.cards(true) or roof_replay_cards)
		else
			check("二周目第 45 关从传送带直接入场", SWITCH and SWITCH.name == "battle"
				and not SWITCH.params.picks)
		end
		assert(SWITCH and SWITCH.name == "battle" and SWITCH.params.adventure_stage == stage)
		local battle = setmetatable({}, { __index = Battle })
		battle:enter(app, SWITCH.params)
		local w = battle.world
		local waves = stage <= 38 and 20 or stage <= 40 and 30 or stage <= 42 and 40 or 50
		check(("二周目第 %d 关保留花盆，十五秒后出怪"):format(stage),
			#w.plants == (stage == 37 and 25 or 15) and w.wave_clock.countdown == 15 and not w.gold_lesson)
		local defend = stage == 45 and final_belt_defense
			or stage == 44 and function(world) defend_four_flags(world, true, nil, nil, true) end
			or stage == 42 and GoldRoof.defense(w, true)
			or stage == 41 and UmbrellaRoof.defense(w, true) or defend_four_flags
		finish_adventure(battle, nil, defend)
		Save.reset()
		check(("二周目第 %d 关打完 %d 波，通关记录可重读"):format(stage, waves),
			w.state == "won" and #w.level.waves == waves and w.next_wave == waves + 1
			and not battle.adventure_rewards and Save.adventure_cleared() == 45 + stage, w.state)
	end
	check("二周目终关后从第三周目第 1 关接续",
		Adventure.round(Save.adventure_cleared()) == 3 and Adventure.resume(Save.adventure_cleared()) == 1)
	Save.clear_progress()
	check("清除进度会重置冒险周目并保留戴夫选卡开关", Save.adventure_cleared() == 0
		and #Adventure.cards(0) == 4 and Save.get("adventure_dave") == false)

	local losing = setmetatable({}, { __index = Battle })
	losing:enter(app, { adventure_stage = 1, picks = { 3 } })
	losing.intro_active = false
	assert(losing.world:plant(1, 3, "SunFlower", 1))
	for _ = 1, 60 * 240 do
		losing.world:tick(1 / 60)
		if losing.world.state ~= "playing" then
			break
		end
	end
	losing:frame(app, 0)
	check("只种向日葵失败后没有解锁或推进冒险", losing.world.state == "lost"
		and Save.adventure_cleared() == 0 and not losing.adventure_rewards)
	click_button(losing, losing.result_buttons[1])
	check("失败后重试仍带同一批卡", SWITCH and SWITCH.name == "battle"
		and SWITCH.params.adventure_stage == 1 and #SWITCH.params.picks == 1 and SWITCH.params.picks[1] == 3)
end

os.remove(TMP_SAVE)
Save.reset()

if failures == 0 then
	print("\nSCENES OK")
else
	print(("\nFAILED: %d"):format(failures))
	os.exit(1)
end
