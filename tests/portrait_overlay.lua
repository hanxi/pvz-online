-- 竖版弹窗交互回归：暂停 / 结算 / tips 子页 / 诸神奖励·刷新·招募·专家 / 滚动与拖动取消。
-- 全部走真实 Battle 场景 + PortraitOverlay，不改 World 规则，也不碰玩家存档。
package.path = "./?.lua;" .. package.path

local failures = 0
local function check(name, ok, detail)
	if ok then
		print("  ok    " .. name)
	else
		failures = failures + 1
		print("  FAIL  " .. name .. " " .. tostring(detail or ""))
	end
end

local Save = require "src.save"
local TMP_SAVE = "tmp/agent-portrait-overlay-save.json"
os.remove(TMP_SAVE)
Save.PATH = TMP_SAVE
Save.reset()

local atlas = require "gen.data.atlas"
local names, ids, next_id = {}, {}, 0
local function sprite_id(name)
	if not ids[name] then next_id = next_id + 1; ids[name] = next_id; names[next_id] = name end
	return ids[name]
end
local sprites = { epoch = 0 }
function sprites.get(name)
	if name and (atlas[name] or name:match("^p%d+$")) then return sprite_id(name) end
end
function sprites.known(name) return atlas[name] ~= nil end
function sprites.size(name)
	local info = atlas[name]
	return info and info.w or 100, info and info.h or 100
end
local bundle = setmetatable({}, { __index = function(_, name) return sprite_id(name) end })
function sprites.bundle() return bundle end
function sprites.load() return true end
package.loaded["src.view.sprites"] = sprites
package.loaded["soluna"] = { platform = "wasm", set_mouse_cursor = function() end }
package.loaded["soluna.material.quad"] = { quad = function(w, h, c) return { w = w, h = h, c = c } end }
package.loaded["soluna.material.clip"] = { rect = function(w, h)
	assert(math.type(w or 0) == "integer" and math.type(h or 0) == "integer", "裁剪尺寸必须为整数")
	return { clip = true, w = w, h = h }
end }
local labels = {}
package.loaded["src.ui.text"] = {
	draw = function(_, _, label)
		assert(type(label) == "string" or type(label) == "number", "真实 text.draw 不能渲染空文案")
		assert(label ~= "app.meta", "不能把内部文案键画给玩家")
		labels[#labels + 1] = label
	end,
	clear = function() end, init = function() end, measure = function() return nil end,
}
package.loaded["ext.material.sdf_rrect"] = { rrect = function() return "rrect" end }
package.loaded["ext.material.perspective_quad"] = { supports_brightness = true,
	sprite = function(id, opts) return { sprite = id, opts = opts, epoch = sprites.epoch } end }
package.loaded["src.audio.audio"] = { play = function() end, music = function() end,
	battle_music = function() end, stop_music = function() end }
package.loaded["src.boot.assets"] = { enabled = false, tick = function() end,
	gate = function() end, level_need = function() end, hub_need = function() end }

local clips, commands = 0, 0
local batch = { layer = function() end, add = function(_, primitive)
	assert(not (type(primitive) == "table" and primitive.draw), "不能把自绘形状交给 batch:add")
	if type(primitive) == "table" and primitive.clip then
		clips = clips + (primitive.w and 1 or -1)
		assert(clips >= 0, "裁剪栈下溢")
	end
	commands = commands + 1
end }

local App = require "src.app"
Save.set("display_mode", "portrait")
local app = App.new { batch = batch, width = 390, height = 844 }
check("测试应用按保存的竖版启动", app.display_mode == "portrait")

-- 竖版对全部模式开放：普通 / 传送带 / 我是僵尸 都必须拿到纵向视图。
do
	local Catalog = require "src.data.catalog"
	local seen = {}
	for _, stage in ipairs(Catalog.stages()) do
		local scene = app:switch("battle", { stage_id = stage.id, skip_tips = true })
		local mode = scene.world.iz and "iz" or scene.world.conveyor and "conveyor" or "normal"
		if not seen[mode] then
			seen[mode] = true
			check("竖版对 " .. mode .. " 模式开放（关卡 " .. tostring(stage.id) .. "）",
				scene.portrait_view ~= nil and scene.toast == nil)
			local ok, err = pcall(app.frame, app)
			check("竖版 " .. mode .. " 首帧不崩", ok, err)
		end
	end
	check("覆盖普通 / 传送带 / 我是僵尸 三种模式", seen.normal and seen.conveyor and seen.iz)
end

-- 诸神模式：真实 GodRun + Host 命令，验证奖励 / 刷新 / 招募 / 专家与滚动、拖动取消。
do
	local scene = app:switch("battle", { god = {
		difficulty = "easy", process = "god", starter = "Peashooter", seed = 20261218,
	} })
	scene.intro_active = false
	scene.world.rng = function() return 1 end
	app:frame()
	local god = scene.world.god
	check("诸神战斗拿到竖版视图", scene.portrait_view ~= nil and god ~= nil)
	if scene.portrait_view and god then
		local overlay = scene.portrait_view.overlay_ui
		local issued = {}
		local real_command = scene.god_command
		scene.god_command = function(self, cmd)
			issued[#issued + 1] = cmd
			return real_command(self, cmd)
		end
		local function press(x, y)
			scene:mouse_move(app, x, y)
			scene:mouse_button(app, 0, 1, x, y)
			scene:mouse_button(app, 0, 0, x, y)
		end
		local function tap(b) press(b.x + 20, b.y + 20) end

		-- 奖励窗口：真实波次触发，选项数与按钮数一致，点第一项走 god_choose 并关窗。
		god.wave = 3
		god:start_wave(4)
		app:frame()
		local menu = god.menu
		check("诸神奖励窗在竖版打开", menu ~= nil and menu.kind == "reward")
		if menu then
			overlay:sync_menu()
			check("竖版奖励按钮数与真实选项一致", #overlay.menu_buttons == #menu.options, #overlay.menu_buttons)
			local b = overlay.menu_buttons[1]
			check("奖励按钮在 900 宽视口内", b.x >= 0 and b.x + b.w <= 900)
			tap(b)
			check("点奖励项发出 god_choose 并关闭窗口",
				#issued == 1 and issued[1].k == "god_choose" and issued[1].index == 1 and god.menu == nil,
				issued[1] and issued[1].k)
		end

		-- 刷新：真实刷新次数递减，选项重新生成。
		local reward = god:open_reward("normal")
		overlay:sync_menu()
		local refresh_before = reward.refresh or 0
		check("刷新窗口带真实刷新次数", refresh_before > 0 and overlay.refresh_button ~= nil, refresh_before)
		if refresh_before > 0 then
			tap(overlay.refresh_button)
			check("点刷新发出 god_refresh 并扣次数",
				issued[#issued].k == "god_refresh" and (god.menu.refresh or 0) == refresh_before - 1,
				god.menu and god.menu.refresh)
		end
		local frozen = scene.world:hash()
		overlay:mouse_button(0, 1, overlay.refresh_button.x + 20, overlay.refresh_button.y + 20)
		check("奖励窗打开时不误触世界", scene.world:hash() == frozen)

		-- 招募：竖版必须发 god_recruit，走真实招募规则。
		local recruit = { kind = "recruit", refresh = 0, can_refresh = false,
			options = god:recruit_options(Save.shooting()) }
		check("招募候选非空", #recruit.options > 0, #recruit.options)
		god.menu = recruit
		overlay:sync_menu()
		local owned_before = god:owned_count()
		tap(overlay.menu_buttons[1])
		check("点招募项发出 god_recruit", issued[#issued].k == "god_recruit" and issued[#issued].index == 1,
			issued[#issued] and issued[#issued].k)
		check("招募按真实规则拿到新植物", god:owned_count() == owned_before + 1,
			god:owned_count() .. " vs " .. owned_before)

		-- 专家：竖版与横版同口径发 god_choose，由 GodRun:choose 分派到专家。
		local expert = { kind = "expert", refresh = 0, can_refresh = false,
			options = god:build_expert_options() }
		check("专家候选非空", #expert.options > 0, #expert.options)
		god.menu = expert
		overlay:sync_menu()
		tap(overlay.menu_buttons[1])
		check("点专家项发出 god_choose", issued[#issued].k == "god_choose" and issued[#issued].index == 1,
			issued[#issued] and issued[#issued].k)
		check("专家选择后窗口关闭", god.menu == nil)

		-- 多选项滚动 + 拖动取消：拖动不能当点击。
		local many = { kind = "reward", reason = "normal", refresh = 0, can_refresh = false, options = {} }
		for i = 1, 8 do many.options[i] = { type = "other", title = "选项" .. i, desc = "描述" .. i } end
		god.menu = many
		overlay:sync_menu()
		check("多选项窗口可滚动", overlay.menu_max > 0, overlay.menu_max)
		overlay:mouse_scroll(-1)
		check("滚轮把列表滚到上限内", overlay.menu_scroll > 0 and overlay.menu_scroll <= overlay.menu_max,
			overlay.menu_scroll)
		overlay:mouse_scroll(5)
		check("反向滚动回到顶部", overlay.menu_scroll == 0, overlay.menu_scroll)
		local before = #issued
		local first = overlay.menu_buttons[1]
		scene:mouse_move(app, first.x + 20, first.y + 20)
		scene:mouse_button(app, 0, 1, first.x + 20, first.y + 20)
		-- 手指上滑：列表跟着滚，松开时不能当成点击。
		scene:mouse_move(app, first.x + 20, first.y - 80)
		scene:mouse_button(app, 0, 0, first.x + 20, first.y - 80)
		check("拖动列表不触发选择", #issued == before and overlay.menu_scroll > 0, #issued - before)
		local second = overlay.menu_buttons[2]
		press(second.x + 20, second.y - overlay.menu_scroll + 20)
		check("滚动后仍能按屏幕坐标选择", #issued == before + 1 and issued[#issued].index == 2, issued[#issued])

		-- 键盘：数字选选项、R 刷新、上下键移动焦点。
		god.menu = god:open_reward("normal")
		overlay:sync_menu()
		local count_before = #issued
		scene:key(app, 50, 1)
		check("数字键 2 选择第二项", #issued == count_before + 1 and issued[#issued].index == 2,
			issued[#issued] and issued[#issued].index)
		god.menu = god:open_reward("normal")
		overlay:sync_menu()
		scene:key(app, 264, 1)
		check("下方向键把焦点移到第二项", overlay.menu_focus == 2, overlay.menu_focus)
		scene:key(app, 265, 1)
		scene:key(app, 265, 1)
		check("上方向键在顶部被夹住", overlay.menu_focus == 1, overlay.menu_focus)
		local refresh_menu = god.menu
		if (refresh_menu.refresh or 0) > 0 then
			local n = #issued
			scene:key(app, 82, 1)
			check("R 键刷新", #issued == n + 1 and issued[#issued].k == "god_refresh", issued[#issued])
		end

		-- 暂停：诸神窗口与战斗状态都必须原样保留。
		local keep = god.menu
		scene:toggle_pause()
		check("暂停时保留诸神窗口", scene.paused and god.menu == keep)
		local resume = scene.pause_buttons[1]
		check("暂停按钮在竖版视口内", resume.x >= 0 and resume.x + resume.w <= 900
			and scene.settings_button.x + scene.settings_button.w <= 900)
		local time = scene.world.time
		app:frame()
		check("暂停期间世界不推进", scene.world.time == time and god.menu == keep)
		tap(resume)
		check("继续按钮恢复战斗且窗口仍在", not scene.paused and god.menu == keep)

		-- tips：一页过长时先翻子页，最后才推进原页。
		god.menu = nil
		scene.tips = { pages = { string.rep("僵尸来了。", 60), "第二页" }, page = 1 }
		scene.tips_t = 0
		overlay:sync_tips()
		check("长 tips 拆成多个子页", #overlay.tip_chunks > 1, #overlay.tip_chunks)
		local chunks = #overlay.tip_chunks
		for _ = 1, chunks - 1 do overlay:advance_tip() end
		check("子页翻完前不推进原页", scene.tips ~= nil and scene.tips.page == 1)
		overlay:advance_tip()
		check("子页翻完后推进原页", scene.tips ~= nil and scene.tips.page == 2)
		overlay:advance_tip()
		check("最后一页翻完即关闭", scene.tips == nil)

		-- 结算：按钮重排进竖版视口，点击仍走原回调。
		god:finish("lose")
		app:frame()
		check("结算按钮生成", scene.result_buttons ~= nil and #scene.result_buttons > 0)
		if scene.result_buttons then
			overlay:sync_result()
			local inside = true
			for _, b in ipairs(scene.result_buttons) do
				inside = inside and b.x >= 0 and b.x + b.w <= 900 and b.y + b.h <= app.canvas.dh
			end
			check("结算按钮落在竖版视口内", inside)
			local ok = pcall(overlay.draw, overlay, batch, 0)
			check("结算面板可绘制", ok)
		end
		check("绘制后裁剪栈恢复", clips == 0, clips)
		check("产生实际绘制命令", commands > 100, commands)
	end
end

-- 拖放取消区：卡牌拖到世界外（卡栏/取消按钮）松手，既不种植也清掉选中。
do
	local scene = app:switch("battle", { portrait_demo = true })
	scene.intro_active = false
	app:frame()
	local view = scene.portrait_view
	check("试玩关拿到竖版视图", view ~= nil)
	if view then
		local card = view.cards[1]
		local x, y, w, h = view.projection:cell_rect(2, 3)
		local before = scene.world:hash()
		scene:mouse_move(app, card.x + 40, card.y + 40)
		scene:mouse_button(app, 0, 1, card.x + 40, card.y + 40)
		scene:mouse_move(app, x + w / 2, y + h / 2)
		check("拖动越过阈值进入种植手势", scene.selected == card.kind, tostring(scene.selected))
		local cancel = view.hud.cancel
		scene:mouse_move(app, cancel.x + 20, cancel.y + 20)
		scene:mouse_button(app, 0, 0, cancel.x + 20, cancel.y + 20)
		check("拖到取消区松手不种植且清除选中",
			scene.world:plant_at(2, 3) == nil and scene.selected == nil and scene.world:hash() == before,
			tostring(scene.selected))
	end
end

-- 我是僵尸：时停按钮不与工具重叠，文案随开关变化（不能只靠颜色区分）。
do
	local i18n = require "src.ui.i18n"
	local Catalog = require "src.data.catalog"
	local iz_id
	for _, stage in ipairs(Catalog.stages()) do
		local scene = app:switch("battle", { stage_id = stage.id, skip_tips = true })
		if scene.world and scene.world.iz then iz_id = stage.id; break end
	end
	check("找到我是僵尸关卡", iz_id ~= nil, tostring(iz_id))
	if iz_id then
		local scene = app:switch("battle", { stage_id = iz_id, skip_tips = true })
		scene.intro_active = false
		app:frame()
		local hud = scene.portrait_view and scene.portrait_view.hud
		local stop
		if hud then
			for _, b in ipairs(hud.tools) do if not b.entry then stop = b end end
		end
		check("IZ 竖版有时停按钮", stop ~= nil)
		if stop then
			local overlap = false
			for _, b in ipairs(hud.tools) do
				if b ~= stop and b.x < stop.x + stop.w and stop.x < b.x + b.w then overlap = true end
			end
			check("时停按钮不与工具或取消区重叠", not overlap and stop.x + stop.w <= hud.cancel.x)
			scene:toggle_time_stop()
			app:frame()
			check("时停开启后文案变化", stop.label == i18n.t "battle.time_stop_on", tostring(stop.label))
			scene:toggle_time_stop()
			app:frame()
			check("时停关闭后文案恢复", stop.label == i18n.t "battle.time_stop", tostring(stop.label))
		end
	end
end

-- 教程提示：竖版必须能画出教程面板（theme.frame 是方法调用，写错会整帧报错）。
do
	local scene = app:switch("battle", { portrait_demo = true })
	scene.intro_active = false
	scene.world.pea_lesson = 1
	local ok, err = pcall(app.frame, app)
	check("竖版教程提示面板绘制不报错", ok, err)
	check("教程提示文案来自共用判定", scene:lesson_text() ~= nil)
end

-- HUD 暂停胶囊：必须走真实输入路径（按下 + 松开）就能暂停。
-- 以前按下后立刻 cancel_input 清掉 pause.pressed，松开永远点不中，只剩键盘能暂停。
do
	local scene = app:switch("battle", { portrait_demo = true })
	scene.intro_active = false
	local pause = scene.portrait_view.hud.pause
	local x, y = pause.x + pause.w / 2, pause.y + pause.h / 2
	scene:mouse_move(app, x, y)
	scene:mouse_button(app, 0, 1, x, y)
	scene:mouse_button(app, 0, 0, x, y)
	check("竖版 HUD 暂停胶囊按下+松开能暂停", scene.paused == true, tostring(scene.paused))
	local resume = scene.pause_buttons[1]
	scene:mouse_button(app, 0, 1, resume.x + 20, resume.y + 20)
	scene:mouse_button(app, 0, 0, resume.x + 20, resume.y + 20)
	check("暂停面板的继续按钮恢复战斗", scene.paused == false, tostring(scene.paused))
	-- 工具按钮不受影响：铲子仍能选中。
	local shovel
	for _, b in ipairs(scene.portrait_view.hud.tools) do
		if b.entry and b.entry.key == "shovel" then shovel = b end
	end
	scene:mouse_button(app, 0, 1, shovel.x + 20, shovel.y + 20)
	scene:mouse_button(app, 0, 0, shovel.x + 20, shovel.y + 20)
	check("竖版工具按钮按下+松开仍可用", scene.tool == "shovel", tostring(scene.tool))
end

os.remove(TMP_SAVE)
if failures > 0 then error("竖版弹窗回归失败：" .. failures) end
print("all portrait overlay tests passed")
