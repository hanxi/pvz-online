local Adventure = require "src.modes.adventure"
local Rules = require "src.battle.rules"
local Save = require "src.save"
local assets = require "src.boot.assets"
local audio = require "src.audio.audio"
local sprites = require "src.view.sprites"
local Common = require "src.scenes.meta_common"
local Button = require "src.ui.button"
local i18n = require "src.ui.i18n"
local text = require "src.ui.text"
local theme = require "src.ui.theme"

local M = { portrait_layout = true }
local has_clip, clip = pcall(require, "soluna.material.clip")
local PANEL_Y = 326
local MAX_COLUMNS = 16
local WIDE = { height = 450, title_y = 28, art_y = 80, art_h = 168,
	main_y = 270, secondary_y = 346, button_h = 58 }
local COMPACT = { height = 238, title_y = 4, art_y = 52, art_h = 65,
	main_y = 125, secondary_y = 179, button_h = 45 }
local DENSE = { height = 155, title_y = 0, art_y = 43, art_h = 33,
	main_y = 77, secondary_y = 115, button_h = 32 }

local function fit_title(name, style, width)
	local natural = text.measure(style, name)
	if not natural or natural <= width then
		return name, 1
	end
	local label, longest = name, natural
	for pos in name:gmatch("[- ]()") do
		local first, second = name:sub(1, pos - 1):gsub(" $", ""), name:sub(pos)
		local a, b = text.measure(style, first), text.measure(style, second)
		if a and b and math.max(a, b) < longest then
			label, longest = first .. "\n" .. second, math.max(a, b)
		end
	end
	return label, math.min(1, width / longest)
end

function M:preload()
	return assets.hub_need()
end

function M:chosen_count()
	local count = 0
	for _, button in ipairs(self.options) do
		count = count + (button.active and 1 or 0)
	end
	return count
end

function M:toggle_card(index)
	local button = self.options[index]
	if self.cards[index].locked then
		Common.toast(self, i18n.t "adventure.dave_locked")
		return
	end
	if self.cards[index].secondary and not self.options[index - 1].active then
		Common.toast(self, i18n.t "adventure.need_main")
		return
	end
	if not button.active and self:chosen_count() >= Adventure.max_cards then
		Common.toast(self, i18n.t("adventure.card_limit", Adventure.max_cards))
		return
	end
	button.active = not button.active
	if not button.active and not self.cards[index].secondary then
		self.options[index + 1].active = false
	end
	self.toast = nil
	audio.play "select"
end

function M:start(app)
	local picks = {}
	for index, button in ipairs(self.options) do
		if button.active then
			picks[#picks + 1] = index
		end
	end
	if #picks == 0 then
		Common.toast(self, i18n.t "adventure.need_card")
		return
	end
	if self.required_index and not self.options[self.required_index].active then
		Common.toast(self, self.required_note)
		return
	end
	app:switch("battle", { adventure_stage = self.stage, picks = picks })
end

function M:enter(app, params)
	Common.setup(self)
	local cleared = Save.adventure_cleared()
	local resume = Adventure.resume(cleared)
	local stage = params and params.adventure_stage
	self.stage = Adventure.can_enter(stage, cleared) and stage or resume
	if Adventure.is_conveyor(self.stage) then
		return app:switch("battle", { adventure_stage = self.stage })
	end
	local round = Adventure.round(cleared)
	self.title = i18n.t("adventure.stage", self.stage)
	self.cards = Adventure.cards(cleared, self.stage, Save.get("adventure_dave", true))
	self.options, self.panels = {}, {}
	self.required_note, self.required_index = nil, nil
	self.subtitle = round > 1 and i18n.t("adventure.round", round) or i18n.t "menu.adventure"
	self.has_dave_cards = false
	local required = round == 1 and Adventure.required_plant(self.stage)
	if required then
		self.required_note = i18n.t("adventure.requires_plant", i18n.unit_name(required, Rules.plants[required].name))
	end
	local c = theme.colors
	local count = #self.cards // 2
	local rows = count > 2 * MAX_COLUMNS and 3 or count > 8 and 2 or 1
	local columns = (count + rows - 1) // rows
	local layout = rows == 3 and DENSE or rows == 2 and COMPACT or WIDE
	self.layout = layout
	-- 限制每行卡数，让中英文主副卡价格在按钮里同一行显示。
	local gap, inset, grid_w = 24, layout == COMPACT and 12 or 24, 1656
	if rows == 3 or columns >= 13 then
		gap, inset, grid_w = 10, 5, Common.CARD.w - 16
	end
	local panel_w = math.min(350, (grid_w - (columns - 1) * gap) // columns)
	local button_w = panel_w - 2 * inset
	local main_label = button_w < 140 and "adventure.main_compact" or "adventure.main"
	local secondary_label = button_w < 140 and "adventure.secondary_compact" or "adventure.secondary"
	self.panel_w = panel_w
	self.title_style = panel_w < 224 and 2 or 5
	for i, card in ipairs(self.cards) do
		local index = (i - 1) // 2
		local row = index // columns
		local row_count = math.min(columns, count - row * columns)
		local x0 = (1920 - row_count * panel_w - (row_count - 1) * gap) // 2
		local x = x0 + (index % columns) * (panel_w + gap)
		local y = PANEL_Y + row * (layout.height + 12)
		if not card.secondary then
			if card.kind == required then
				self.required_index = i
			end
			local name = i18n.unit_name(card.kind, Rules.plants[card.kind].name)
			local label, scale = fit_title(name, self.title_style, panel_w - 8)
			self.panels[#self.panels + 1] = { kind = card.kind, x = x, y = y, label = label, title_scale = scale,
				shape = theme.card(x, y, panel_w, layout.height, c.cream_hi) }
		end
		local label = card.locked and "adventure.dave_card" or card.secondary and secondary_label or main_label
		local button = Button.new {
			x = x + inset, y = y + (card.secondary and layout.secondary_y or layout.main_y),
			w = button_w, h = layout.button_h,
			label = i18n.t(label, card.cost),
			style = 2, color = c.mint, active_color = card.locked and c.yellow or c.primary,
			active_text = card.locked and c.text_ink or c.text_light,
			active = card.locked,
			on_click = function() self:toggle_card(i) end,
		}
		self.has_dave_cards = self.has_dave_cards or card.locked == true
		self.options[i] = button
		self.buttons[#self.buttons + 1] = button
	end
	Common.back(self, app)
	self.buttons[#self.buttons + 1] = Button.new {
		x = 1464, y = 848, w = 322, h = 64, label = i18n.t "adventure.start",
		on_click = function() self:start(app) end,
	}
	self.start_btn, self.back_btn = self.buttons[#self.buttons], self.buttons[#self.buttons - 1]
	self:relayout(app)
end

function M:relayout(app)
	self.portrait = app.portrait == true
	self.backdrop = theme.backdrop()
	self.landscape_panels = self.landscape_panels or self.panels
	self.landscape_layout = self.landscape_layout or self.layout
	self.landscape_panel_w = self.landscape_panel_w or self.panel_w
	self.landscape_title_style = self.landscape_title_style or self.title_style
	for _, b in ipairs(self.buttons) do
		b.landscape = b.landscape or { b.x, b.y, b.w, b.h }
		if not self.portrait then b:set_bounds(table.unpack(b.landscape)) end
	end
	if not self.portrait then
		self.panels, self.layout = self.landscape_panels, self.landscape_layout
		self.panel_w, self.title_style = self.landscape_panel_w, self.landscape_title_style
		return
	end
	self.layout = { height = 440, title_y = 12, art_y = 72, art_h = 92,
		main_y = 192, secondary_y = 312, button_h = 108 }
		self.title_band = theme.text_band(828, 300)
	self.panel_w, self.title_style = 384, 4
	self.panels = {}
	for i, source in ipairs(self.landscape_panels) do
		local x, y = 48 + ((i - 1) % 2) * 408, 340 + ((i - 1) // 2) * 464
		local name = i18n.unit_name(source.kind, Rules.plants[source.kind].name)
		local label, scale = fit_title(name, self.title_style, 360)
		self.panels[i] = { kind = source.kind, x = x, y = y, label = label, title_scale = scale,
			shape = theme.card(x, y, 384, 440) }
		self.options[i * 2 - 1]:set_bounds(x + 20, y + 192, 344, 112)
		self.options[i * 2]:set_bounds(x + 20, y + 312, 344, 112)
	end
	local h = app.canvas.dh
	self.list_bottom = h - 300
	self.scroll_max = math.max(0, math.ceil(#self.panels / 2) * 464 - (self.list_bottom - 340))
	self.scroll = math.min(self.scroll or 0, self.scroll_max)
	self.drag = nil
	self.list_clip = has_clip and clip.rect(828, self.list_bottom - 340) or nil
	self.back_btn:set_bounds(48, h - 150, 228, 112)
	self.status_band = theme.text_band(828, 84)
	self.start_btn:set_bounds(300, h - 150, 540, 112)
end

function M:frame(app, t)
	local batch = app.batch
	local c = theme.colors
	Common.update(self)
	if self.portrait then
		self.backdrop.draw(batch)
		self.title_band:draw(batch, 36, 24)
		text.draw(batch, 5, self.title, 48, 40, 792, 72, c.text_cream, "l")
		text.draw(batch, 8, self.subtitle, 48, 126, 792, 42, c.text_cream, "l")
		text.draw(batch, 8, self.required_note or i18n.t "adventure.choose", 48, 216, 792, 96, c.text_cream, "l")
		if self.list_clip then batch:add(self.list_clip, 36, 340) end
		batch:layer(1, 0, 0, -(self.scroll or 0))
	else
		Common.frame(self, batch, self.title, self.subtitle)
	end
	local prompt = self.has_dave_cards and "adventure.dave_choose" or "adventure.choose"
	if not self.portrait then text.draw(batch, 2, i18n.t(prompt), 132, 270, 900, 38, c.text_dim, "l") end
	if self.required_note and not self.portrait then
		text.draw(batch, 2, self.required_note, 1032, 270, 754, 38, c.text_dim, "r")
	end
	local layout = self.layout
	for _, panel in ipairs(self.panels) do
		panel.shape.draw(batch)
		local scale = panel.title_scale
		batch:layer(scale, panel.x, panel.y + layout.title_y)
		text.draw(batch, self.title_style, panel.label, 0, 0, self.panel_w / scale, 48 / scale, c.text_ink)
		batch:layer()
		local art = sprites.get(panel.kind)
		if art then
			local w, h = sprites.size(panel.kind)
			local scale = math.min(198 / w, (self.panel_w - 32) / w, layout.art_h / h)
			batch:layer(scale, panel.x + (self.panel_w - w * scale) / 2,
				panel.y + layout.art_y + (layout.art_h - h * scale) / 2)
			batch:add(art, 0, 0)
			batch:layer()
		end
	end
	local status = self.toast or i18n.t("adventure.card_count", self:chosen_count(), Adventure.max_cards)
	if self.portrait then
		for _, b in ipairs(self.options) do b:draw(batch, t) end
		batch:layer()
		if self.list_clip then batch:add(clip.rect()) end
		self.status_band:draw(batch, 36, app.canvas.dh - 272)
		text.draw(batch, 4, status, 48, app.canvas.dh - 264, 792, 80, c.text_cream)
		self.back_btn:draw(batch, t)
		self.start_btn:draw(batch, t)
	else
		text.draw(batch, 2, status, 360, 848, 1056, 64, c.text_ink, "r")
		Common.draw_buttons(self, batch, t)
	end
end

function M:mouse_move(_, x, y)
	if not self.portrait then return Common.mouse_move(self, x, y) end
	if self.drag and math.abs(y - self.drag.y) > 24 then
		self.drag.moved = true
		self.scroll = math.max(0, math.min(self.scroll_max, self.drag.scroll + self.drag.y - y))
	end
	for _, b in ipairs(self.options) do b:mouse_move(x, y >= 340 and y < self.list_bottom and y + self.scroll or -1) end
	self.back_btn:mouse_move(x, y)
	self.start_btn:mouse_move(x, y)
end

function M:mouse_button(_, button, state, x, y)
	if not self.portrait then return Common.mouse_button(self, button, state, x, y) end
	if self.back_btn:mouse_button(button, state, x, y) or self.start_btn:mouse_button(button, state, x, y) then return end
	if button ~= 0 then return end
	local inside = y >= 340 and y < self.list_bottom
	if state == 1 and inside then self.drag = { y = y, scroll = self.scroll } end
	local allowed = inside and not (self.drag and self.drag.moved)
	for _, b in ipairs(self.options) do
		b:mouse_button(button, state, allowed and x or -1, allowed and y + self.scroll or -1)
	end
	if state == 0 then self.drag = nil end
end

function M:mouse_scroll(_, y)
	if self.portrait then self.scroll = math.max(0, math.min(self.scroll_max, self.scroll - y * 120)) end
end

function M:key(app, keycode, state)
	if state == 1 then
		if keycode == 256 then
			app:switch "main_menu"
		elseif keycode == 257 then
			self:start(app)
		end
	end
end

return M
