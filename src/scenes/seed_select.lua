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

local M = {}
local PANEL_Y = 326
local WIDE = { height = 450, title_y = 28, art_y = 80, art_h = 168,
	main_y = 270, secondary_y = 346, button_h = 58 }
local COMPACT = { height = 238, title_y = 4, art_y = 52, art_h = 65,
	main_y = 125, secondary_y = 179, button_h = 45 }
local DENSE = { height = 155, title_y = 0, art_y = 43, art_h = 33,
	main_y = 77, secondary_y = 115, button_h = 32 }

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
	local columns = count > 42 and (count + 2) // 3 or count > 8 and (count + 1) // 2 or count
	local layout = count > 42 and DENSE or count > 8 and COMPACT or WIDE
	self.layout = layout
	-- 后段卡池更宽，紧凑布局把空间留给主副卡文案和三位数的阳光价格。
	local gap, inset, grid_w = 24, layout == COMPACT and 12 or 24, 1656
	if columns >= 14 then
		gap, inset, grid_w = 10, 7, 1780
	end
	local panel_w = math.min(350, (grid_w - (columns - 1) * gap) // columns)
	local button_w = panel_w - 2 * inset
	local main_label = button_w < 140 and "adventure.main_compact" or "adventure.main"
	local secondary_label = button_w < 140 and "adventure.secondary_compact" or "adventure.secondary"
	self.panel_w = panel_w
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
			self.panels[#self.panels + 1] = { kind = card.kind, x = x, y = y,
				shape = theme.card(x, y, panel_w, layout.height, c.cream_hi) }
		end
		local label = card.locked and "adventure.dave_card" or card.secondary and secondary_label or main_label
		local button = Button.new {
			x = x + inset, y = y + (card.secondary and layout.secondary_y or layout.main_y),
			w = button_w, h = layout.button_h,
			label = i18n.t(label, card.cost),
			style = 2, color = c.mint, active_color = card.locked and c.yellow or c.lime,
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
end

function M:frame(app, t)
	local batch = app.batch
	local c = theme.colors
	Common.update(self)
	Common.frame(self, batch, self.title, self.subtitle)
	local prompt = self.has_dave_cards and "adventure.dave_choose" or "adventure.choose"
	text.draw(batch, 2, i18n.t(prompt), 132, 270, 900, 38, c.text_dim, "l")
	if self.required_note then
		text.draw(batch, 2, self.required_note, 1032, 270, 754, 38, c.text_dim, "r")
	end
	local layout = self.layout
	local title_style = self.panel_w < 224 and 2 or 5
	for _, panel in ipairs(self.panels) do
		panel.shape.draw(batch)
		local name = i18n.unit_name(panel.kind, Rules.plants[panel.kind].name)
		text.draw(batch, title_style, name, panel.x, panel.y + layout.title_y, self.panel_w, 48, c.text_ink)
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
	text.draw(batch, 2, status, 360, 848, 1056, 64, c.text_ink, "r")
	Common.draw_buttons(self, batch, t)
end

function M:mouse_move(_, x, y)
	Common.mouse_move(self, x, y)
end

function M:mouse_button(_, button, state, x, y)
	Common.mouse_button(self, button, state, x, y)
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
