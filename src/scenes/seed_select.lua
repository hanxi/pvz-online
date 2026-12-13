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
local PANEL_H, GAP, PANEL_Y = 450, 24, 326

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
	self.title = i18n.t("adventure.stage", self.stage)
	self.cards = Adventure.cards(cleared)
	self.options, self.panels = {}, {}
	local required = Adventure.required_plant(self.stage)
	if required then
		self.required_note = i18n.t("adventure.requires_plant", i18n.unit_name(required, Rules.plants[required].name))
	end
	local c = theme.colors
	local columns = #self.cards // 2
	local panel_w = math.min(350, (1656 - (columns - 1) * GAP) // columns)
	self.panel_w = panel_w
	local x0 = (1920 - columns * panel_w - (columns - 1) * GAP) // 2
	for i, card in ipairs(self.cards) do
		local x = x0 + ((i - 1) // 2) * (panel_w + GAP)
		if not card.secondary then
			if card.kind == required then
				self.required_index = i
			end
			self.panels[#self.panels + 1] = { kind = card.kind, x = x,
				shape = theme.card(x, PANEL_Y, panel_w, PANEL_H, c.cream_hi) }
		end
		local button = Button.new {
			x = x + 24, y = PANEL_Y + (card.secondary and 346 or 270), w = panel_w - 48, h = 58,
			label = i18n.t(card.secondary and "adventure.secondary" or "adventure.main", card.cost),
			style = 2, color = c.mint, active_color = c.lime,
			on_click = function() self:toggle_card(i) end,
		}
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
	Common.frame(self, batch, self.title, i18n.t "menu.adventure")
	text.draw(batch, 2, i18n.t "adventure.choose", 132, 270, 900, 38, c.text_dim, "l")
	if self.required_note then
		text.draw(batch, 2, self.required_note, 1032, 270, 754, 38, c.text_dim, "r")
	end
	local title_style = self.panel_w < 224 and 2 or 5
	for _, panel in ipairs(self.panels) do
		panel.shape.draw(batch)
		local name = i18n.unit_name(panel.kind, Rules.plants[panel.kind].name)
		text.draw(batch, title_style, name, panel.x, PANEL_Y + 28, self.panel_w, 48, c.text_ink)
		local art = sprites.get(panel.kind)
		if art then
			local w, h = sprites.size(panel.kind)
			local scale = math.min(math.min(198, self.panel_w - 32) / w, 168 / h)
			batch:layer(scale, panel.x + (self.panel_w - w * scale) / 2, PANEL_Y + 80 + (168 - h * scale) / 2)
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
