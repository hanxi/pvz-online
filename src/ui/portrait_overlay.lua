-- 竖版弹窗复用原场景按钮和诸神命令；只重排 UI，不改变奖励、存档或战斗规则。
local theme = require "src.ui.theme"
local Button = require "src.ui.button"
local text = require "src.ui.text"
local i18n = require "src.ui.i18n"
local Tips = require "src.ui.tips"
local God = require "src.modes.god"
local Rules = require "src.battle.rules"
local has_clip, clip = pcall(require, "soluna.material.clip")
local M = {}
local Overlay = {}
Overlay.__index = Overlay

local function compact(value)
	value = math.max(0, math.floor(value or 0))
	if value >= 1000000 then return ("%.1fm"):format(value / 1000000) end
	if value >= 1000 then return ("%.1fk"):format(value / 1000) end
	return tostring(value)
end

function M.new(scene, view)
	local self = setmetatable({ scene = scene, view = view, h = view.h }, Overlay)
	self.tint = theme.chunk(900, self.h, 0x99243024, 0)
	self.pause_y = (self.h - 704) / 2
	self.pause_panel = theme.card(60, self.pause_y, 780, 704)
	self.result_y = (self.h - 760) / 2
	self.result_panel = theme.card(48, self.result_y, 804, 760)
	self.tip_y = (self.h - 760) / 2
	self.tip_panel = theme.card(48, self.tip_y, 804, 760)
	self.god_status = theme.card(36, 164, 828, 108)
	self.hp_width = math.min(144, view.projection.cw - 6)
	self.hp_band = theme.chunk(self.hp_width, 28, 0xbb243024, 6)
	for i, b in ipairs(scene.pause_buttons) do
		b:set_bounds(108, self.pause_y + 188 + (i - 1) * 124, 684, 112)
	end
	scene.settings_button:set_bounds(108, self.pause_y + 560, 684, 112)
	self.menu_buttons, self.menu_scroll, self.menu_focus = {}, 0, 1
	self:sync_result()
	return self
end

function Overlay:cancel_input()
	self.menu_drag = nil
	for _, b in ipairs(self.menu_buttons) do b.pressed, b.hover = false, false end
	if self.refresh_button then self.refresh_button.pressed, self.refresh_button.hover = false, false end
	for _, b in ipairs(self.scene.pause_buttons or {}) do b.pressed, b.hover = false, false end
	for _, b in ipairs(self.scene.result_buttons or {}) do b.pressed, b.hover = false, false end
	self.scene.settings_button.pressed = false
end

function Overlay:sync_result()
	local buttons = self.scene.result_buttons
	if not buttons or buttons == self.result_buttons then return end
	for i, b in ipairs(buttons) do
		b.landscape = b.landscape or { b.x, b.y, b.w, b.h }
		b:set_bounds(108, self.result_y + 448 + (i - 1) * 128, 684, 112)
	end
	self.result_buttons = buttons
end

function Overlay:sync_tips()
	local tips = self.scene.tips
	if not tips then return end
	if self.tip_source ~= tips or self.tip_page ~= tips.page then
		self.tip_source, self.tip_page = tips, tips.page
		self.tip_chunks = Tips.pages(tips.pages[tips.page] or "", 180)
		if #self.tip_chunks == 0 then self.tip_chunks = { "" } end
		self.tip_chunk = 1
	end
end

function Overlay:advance_tip()
	self:sync_tips()
	if self.tip_chunk < #self.tip_chunks then self.tip_chunk = self.tip_chunk + 1
	else self.scene:advance_tips() end
end

function Overlay:sync_menu()
	local god = self.scene.world.god
	local menu = god and god.menu
	if not menu then self.menu_source = nil; return end
	local count = #menu.options
	if menu == self.menu_source and count == self.menu_count then return end
	self.menu_source, self.menu_count = menu, count
	self.view.hud:cancel_input()
	self.view.gesture = nil
	self.menu_scroll, self.menu_focus, self.menu_drag = 0, 1, nil
	local height = math.min(self.h - 96, 384 + math.max(1, count) * 188)
	self.menu_y, self.menu_h = (self.h - height) / 2, height
	self.menu_top, self.menu_bottom = self.menu_y + 192, self.menu_y + height - 156
	self.menu_max = math.max(0, count * 188 - (self.menu_bottom - self.menu_top))
	self.menu_panel = theme.card(48, self.menu_y, 804, height)
	self.menu_clip = has_clip and clip.rect(756, math.floor(self.menu_bottom - self.menu_top)) or nil
	self.menu_buttons = {}
	for i = 1, count do
		local b = Button.new { x = 72, y = self.menu_top + (i - 1) * 188, w = 756, h = 172,
			label = "", style = 4, color = theme.colors.cream,
			active_color = theme.colors.primary, active_text = theme.colors.text_light,
			on_click = function()
				local current = self.scene.world.god.menu
				if not current then return end
				self.scene:god_command { k = current.kind == "recruit" and "god_recruit" or "god_choose", index = i }
			end }
		self.menu_buttons[i] = b
	end
	self.refresh_button = Button.new { x = 72, y = self.menu_y + height - 136, w = 756, h = 112,
		label = "", color = theme.colors.mint,
		on_click = function()
			local current = self.scene.world.god.menu
			if current and current.can_refresh ~= false and (current.refresh or 0) > 0 then self.scene:god_command { k = "god_refresh" } end
		end }
end

function Overlay:mouse_move(x, y)
	local scene = self.scene
	if scene.paused then
		for _, b in ipairs(scene.pause_buttons) do b:mouse_move(x, y) end
		scene.settings_button:mouse_move(x, y)
		return
	end
	if scene.result_buttons then
		self:sync_result()
		for _, b in ipairs(scene.result_buttons) do b:mouse_move(x, y) end
		return
	end
	self:sync_menu()
	if not self.menu_source then return end
	if self.menu_drag and math.abs(y - self.menu_drag.y) > 24 then
		self.menu_drag.moved = true
		self.menu_scroll = math.max(0, math.min(self.menu_max, self.menu_drag.scroll + self.menu_drag.y - y))
	end
	local inside = y >= self.menu_top and y < self.menu_bottom
	for _, b in ipairs(self.menu_buttons) do b:mouse_move(inside and x or -1, inside and y + self.menu_scroll or -1) end
	self.refresh_button:mouse_move(x, y)
end

function Overlay:mouse_scroll(y)
	self:sync_menu()
	if self.menu_source then
		self.menu_scroll = math.max(0, math.min(self.menu_max, self.menu_scroll - y * 120))
		return true
	end
end

function Overlay:mouse_button(button, state, x, y)
	if button ~= 0 then return false end
	local scene = self.scene
	if scene.paused then
		for _, b in ipairs(scene.pause_buttons) do if b:mouse_button(button, state, x, y) then return true end end
		scene.settings_button:mouse_button(button, state, x, y)
		return true
	end
	if scene.result_buttons then
		self:sync_result()
		for _, b in ipairs(scene.result_buttons) do if b:mouse_button(button, state, x, y) then return true end end
		return true
	end
	if scene.intro_active then
		if state == 1 then scene.intro_active = false end
		return true
	end
	if scene.tips then
		if state == 0 and x >= 0 and y >= 0 then self:advance_tip() end
		return true
	end
	self:sync_menu()
	if not self.menu_source then return false end
	if self.refresh_button:mouse_button(button, state, x, y) then return true end
	local inside = y >= self.menu_top and y < self.menu_bottom
	if state == 1 and inside then self.menu_drag = { y = y, scroll = self.menu_scroll } end
	local allowed = inside and not (self.menu_drag and self.menu_drag.moved)
	for _, b in ipairs(self.menu_buttons) do
		if b:mouse_button(button, state, allowed and x or -1, allowed and y + self.menu_scroll or -1) then
			if state == 0 then self.menu_drag = nil end
			return true
		end
	end
	if state == 0 then self.menu_drag = nil end
	return true
end

function Overlay:key(keycode, state)
	if state ~= 1 then return false end
	local scene = self.scene
	if scene.tips and not scene.paused and (keycode == 257 or keycode == 256) then self:advance_tip(); return true end
	self:sync_menu()
	if not self.menu_source or scene.paused then return false end
	if keycode >= 49 and keycode <= 57 then
		local b = self.menu_buttons[keycode - 48]
		if b then b.on_click() end
	elseif keycode == 257 then
		local b = self.menu_buttons[self.menu_focus]
		if b then b.on_click() end
	elseif keycode == 82 then self.refresh_button.on_click()
	elseif keycode == 264 or keycode == 265 then
		self.menu_focus = math.max(1, math.min(self.menu_count, self.menu_focus + (keycode == 264 and 1 or -1)))
		local b = self.menu_buttons[self.menu_focus]
		if not b then return true end
		if b.y < self.menu_top + self.menu_scroll then self.menu_scroll = math.max(0, b.y - self.menu_top) end
		if b.y + b.h > self.menu_bottom + self.menu_scroll then self.menu_scroll = math.min(self.menu_max, b.y + b.h - self.menu_bottom) end
	elseif keycode == 256 or keycode == 32 then scene:toggle_pause()
	end
	return true
end

function Overlay:camera()
	local t = self.scene.intro_t or 0
	if not self.scene.intro_active then return 1, 0 end
	local zoom = 1.2 - 0.2 * math.min(1, t / 2.7)
	local shift = t < 1.35 and 80 * math.sin(t / 1.35 * math.pi) or -80 * math.sin(math.min(1, (t - 1.35) / 1.35) * math.pi)
	return zoom, shift
end

function Overlay:god_summary(batch)
	local scene, c = self.scene, theme.colors
	local god = scene.world.god
	if not god then return end
	self.god_status.draw(batch)
	text.draw(batch, 4, i18n.t("battle.god_status", math.floor(god.luck), scene.world:alive_zombies(), god:owned_count()),
		48, 168, 804, 38, c.text_ink, "l")
	text.draw(batch, 8, i18n.t("battle.god_shields", god.shield_total, god.standard_ms / 1000),
		48, 206, 804, 30, c.text_dim, "l")
	-- 业火与战术行和横版共用同一份文案（scene:god_fire_text），不各写一份。
	local fire = scene:god_fire_text()
	if fire then text.draw(batch, 8, fire, 48, 238, 804, 32, c.text_dim, "l") end
	local p = self.view.projection
	for _, plant in ipairs(scene.world.plants) do
		if plant.god_slot and not plant._removed then
			local x, y = p:foot(plant.x, plant.y)
			y = y - math.min(p.cw, p.ch) * 0.98
			self.hp_band:draw(batch, x - self.hp_width / 2, y - 28)
			local label = compact(plant.hp) .. "/" .. compact(plant.max_hp)
			if (plant.shield or 0) > 0 then label = label .. "+" .. compact(plant.shield) end
			if (text.measure(8, label) or 0) > self.hp_width then
				label = ("%d%%"):format(math.ceil(plant.hp / math.max(1, plant.max_hp) * 100))
				if (plant.shield or 0) > 0 then label = label .. "+" .. compact(plant.shield) end
			end
			text.draw(batch, 8, label, x - self.hp_width / 2, y - 28, self.hp_width, 28, c.text_light)
		end
	end
end

function Overlay:draw_intro(batch)
	local scene, p = self.scene, self.view.projection
	if not scene.intro_active then return end
	local t = scene.intro_t or 0
	for _, phase in ipairs(scene:visual_assets().intro) do
		local u = (t - phase.at) / 0.46
		if u >= 0 and u < 1 then
			local scale = u < 0.35 and 0.6 + 0.45 * u / 0.35 or 1.05 - 0.05 * (u - 0.35) / 0.65
			local cy = p.y + p.h / 2
			batch:layer(scale, 0, 450 * (1 - scale), cy * (1 - scale))
			text.draw(batch, 7, i18n.t(phase.key), 36, cy - 96, 828, 192, theme.colors.text_cream)
			batch:layer()
			return
		end
	end
end

function Overlay:draw_tips(batch)
	self:sync_tips()
	local c, tips = theme.colors, self.scene.tips
	self.tint:draw(batch, 0, 0)
	self.tip_panel.draw(batch)
	text.draw(batch, 5, i18n.t "battle.tips_title", 84, self.tip_y + 24, 732, 72, c.text_ink, "l")
	text.draw(batch, 4, self.tip_chunks[self.tip_chunk], 84, self.tip_y + 120, 732, 500, c.text_ink, "l")
	local final = tips.page == #tips.pages and self.tip_chunk == #self.tip_chunks
	local label = final and i18n.t "battle.tips_close" or i18n.t("battle.tips_page", tips.page, #tips.pages)
	text.draw(batch, 4, label, 84, self.tip_y + 660, 732, 64, c.text_dim)
end

function Overlay:draw_menu(batch, t)
	self:sync_menu()
	local menu, god, c = self.menu_source, self.scene.world.god, theme.colors
	self.tint:draw(batch, 0, 0)
	self.menu_panel.draw(batch)
	local title = menu.kind == "recruit" and "battle.god_recruit" or menu.kind == "expert" and "battle.god_expert"
		or menu.reason == "lucky" and "battle.god_lucky" or "battle.god_reward"
	text.draw(batch, 5, i18n.t(title), 72, self.menu_y + 24, 756, 64, c.text_ink, "l")
	text.draw(batch, 4, i18n.t("battle.god_refresh_hint", math.floor(god.luck), menu.refresh or 0),
		72, self.menu_y + 96, 756, 72, c.text_dim, "l")
	if self.menu_clip then batch:add(self.menu_clip, 72, self.menu_top) end
	batch:layer(1, 0, 0, -self.menu_scroll)
	for i, b in ipairs(self.menu_buttons) do
		local item = menu.options[i]
		local option = type(item) == "table" and item or { title = (God.plant_stat(item) or {}).name or tostring(item), desc = "" }
		b.active = self.menu_focus == i
		b:draw(batch, t)
		local color = b.active and c.text_light or c.text_ink
		text.draw(batch, 4, option.title or "", b.x + 20, b.y + 12, b.w - 40, 52, color, "l")
		text.draw(batch, 8, option.desc or "", b.x + 20, b.y + 72, b.w - 40, 88, color, "l")
	end
	batch:layer()
	if self.menu_clip then batch:add(clip.rect()) end
	self.refresh_button.label = i18n.t("battle.god_refresh", menu.refresh or 0)
	self.refresh_button:draw(batch, t)
end

function Overlay:result_message()
	local scene, world = self.scene, self.scene.world
	if scene.adventure_save_failed then return i18n.t "adventure.save_failed" end
	if world.state ~= "won" then return i18n.t "battle.lose_sub" end
	if scene.adventure_rewards and #scene.adventure_rewards > 0 then
		local names = {}
		for _, reward in ipairs(scene.adventure_rewards) do
			local def = Rules.plants[reward]
			if def then names[#names + 1] = i18n.unit_name(reward, def.name or reward)
			else names[#names + 1] = i18n.t("adventure." .. reward .. "_reward") end
		end
		return i18n.t("adventure.reward", table.concat(names, i18n.t "adventure.reward_separator"))
	end
	return i18n.t "battle.win_sub"
end

function Overlay:draw_result(batch, t)
	self:sync_result()
	local scene, c = self.scene, theme.colors
	self.tint:draw(batch, 0, 0)
	self.result_panel.draw(batch)
	text.draw(batch, 7, i18n.t(scene.world.state == "won" and "battle.win" or "battle.lose"),
		84, self.result_y + 24, 732, 120, c.text_ink)
	-- 诸神结算和横版共用 scene:god_result_text；其它模式沿用冒险/挑战文案。
	local message, hint
	if scene.world.god then
		message, hint = scene:god_result_text()
	else
		message, hint = self:result_message(), i18n.t "battle.result_hint"
	end
	text.draw(batch, 4, message or "", 84, self.result_y + 164, 732, 176, c.text_ink, "l")
	if hint then text.draw(batch, 8, hint, 84, self.result_y + 360, 732, 64, c.text_dim, "l") end
	for _, b in ipairs(scene.result_buttons) do b:draw(batch, t) end
end

function Overlay:draw_pause(batch, t)
	self.tint:draw(batch, 0, 0)
	self.pause_panel.draw(batch)
	text.draw(batch, 7, i18n.t "battle.paused", 84, self.pause_y + 32, 732, 132, theme.colors.text_ink)
	for _, b in ipairs(self.scene.pause_buttons) do b:draw(batch, t) end
	self.scene.settings_button:draw(batch, t)
end

function Overlay:draw(batch, t)
	if self.scene.paused then self:draw_pause(batch, t)
	elseif self.scene.result_buttons then self:draw_result(batch, t)
	elseif self.scene.tips and not self.scene.intro_active then self:draw_tips(batch)
	elseif self.scene.world.god and self.scene.world.god.menu then self:draw_menu(batch, t)
	else self:draw_intro(batch) end
end

return M
