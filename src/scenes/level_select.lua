-- 每个页签只展示一组有明确练习目标的关卡。
local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local audio = require "src.audio.audio"
local Catalog = require "src.data.catalog"
local Challenges = require "src.data.challenges"
local Scenes = require "src.core.scenes"
local Save = require "src.save"
local i18n = require "src.ui.i18n"
local assets = require "src.boot.assets"

local M = {}

local COLS = 4
local CARD_W, CARD_H = 415, 222
local GRID_X, GRID_Y = 90, 252
local GAP_X, GAP_Y = 24, 24

local TABS = {
	{ kind = "level", label = "levels.tab.plants" },
	{ kind = "customIZ", label = "levels.tab.iz" },
}

function M:preload()
	return assets.hub_need()
end

function M:enter(app, params)
	self.tab = params and params.tab == 2 and 2 or 1
	self.lists = {}
	for i, tab in ipairs(TABS) do
		self.lists[i] = Challenges.stages(tab.kind)
	end

	local c = theme.colors
	self.backdrop = theme.backdrop()
	self.header = theme.header()
	self.logo = theme.logo(64, 44)
	self.band = theme.full_width_band(88, c.lime)
	self.band_edge = theme.full_width_band(3, c.ink)
	self.panels = {}
	for i, list in ipairs(self.lists) do
		local rows = math.max(1, math.ceil(#list / COLS))
		self.panels[i] = theme.card(48, 208, 1824, 88 + rows * (CARD_H + GAP_Y) - GAP_Y)
	end
	local card_r = theme.RADIUS.card_sm
	self.card_shadow = theme.chunk(CARD_W + 4, CARD_H + 4, 0x2e000000, card_r + 2)
	self.card_hover = theme.chunk(CARD_W + 14, CARD_H + 14, c.lime, card_r + 7)
	self.card_rim = theme.chunk(CARD_W + 6, CARD_H + 6, c.ink, card_r + 3)
	self.card_bg = theme.chunk(CARD_W, CARD_H, c.mint_hi, card_r)
	self.card_done = theme.chunk(CARD_W, CARD_H, c.mint, card_r)
	self.pill_rim = theme.chunk(102, 34, c.ink, 17)
	self.pill = theme.pill(96, 28, c.yellow)

	self.buttons = {}
	for i, tab in ipairs(TABS) do
		self.buttons[i] = Button.new {
			x = 48 + (i - 1) * 256, y = 124, w = 240, h = 48, label = i18n.t(tab.label), style = 8,
			color = c.mint_hi, hover = c.cream, press = c.mint_lo,
			active_color = c.ink, active_text = c.text_lime,
			on_click = function()
				audio.play "click"
				self.tab = i
			end,
		}
	end
	self.buttons[#self.buttons + 1] = Button.new {
		x = 1560, y = 28, w = 140, h = 48, label = i18n.t "levels.settings", style = 2,
		color = c.mint_hi, hover = c.cream, press = c.mint_lo,
		on_click = function()
			audio.play "click"
			app:switch("settings", { return_to = "level_select", tab = self.tab })
		end,
	}
	self.buttons[#self.buttons + 1] = Button.new {
		x = 1716, y = 28, w = 140, h = 48, label = i18n.t "levels.back", style = 2,
		color = c.peach, hover = c.peach_hi,
		on_click = function() app:switch "main_menu" end,
	}
	local last = Catalog.stage(Save.last_stage())
	if last then
		self.buttons[#self.buttons + 1] = Button.new {
			x = 1464, y = 124, w = 392, h = 48, label = i18n.t "levels.replay", style = 8,
			color = c.yellow, hover = c.yellow_hi,
			on_click = function()
				audio.play "click"
				app:switch("battle", { stage_id = last.id })
			end,
		}
	end
	self.mx, self.my = -1, -1
	audio.music "menu"
end

function M:visible()
	local cards = {}
	for i, stage in ipairs(self.lists[self.tab]) do
		local col, row = (i - 1) % COLS, (i - 1) // COLS
		cards[i] = {
			stage = stage,
			x = GRID_X + col * (CARD_W + GAP_X), y = GRID_Y + row * (CARD_H + GAP_Y),
		}
	end
	return cards
end

function M:mouse_move(app, x, y)
	self.mx, self.my = x, y
	for _, b in ipairs(self.buttons) do
		b:mouse_move(x, y)
	end
end

local function hit(card, x, y)
	return x >= card.x and x < card.x + CARD_W and y >= card.y and y < card.y + CARD_H
end

function M:mouse_button(app, button, state, x, y)
	if button ~= 0 then
		return
	end
	self.mx, self.my = x, y
	for _, b in ipairs(self.buttons) do
		if b:mouse_button(button, state, x, y) then
			return
		end
	end
	if state == 1 then
		for _, card in ipairs(self:visible()) do
			if hit(card, x, y) then
				audio.play "select"
				Save.mark_play(card.stage.id)
				app:switch("battle", { stage_id = card.stage.id })
				return
			end
		end
	end
end

function M:key(app, keycode, state)
	if state ~= 1 then
		return
	end
	if keycode == 256 then
		app:switch "main_menu"
	elseif keycode == 258 or keycode == 259 or keycode == 262 or keycode == 263 then
		self.tab = self.tab % #TABS + 1
	end
end

function M:frame(app, t)
	local batch = app.batch
	local c = theme.colors
	self.backdrop.draw(batch)
	self.header.draw(batch)
	self.logo.draw(batch)
	text.draw(batch, 5, i18n.t "levels.title", 152, 24, 800, 56, c.text_lime, "l")

	self.band(batch, 104)
	self.band_edge(batch, 189)
	local list = self.lists[self.tab]
	local cleared = 0
	for _, stage in ipairs(list) do
		if Save.cleared(stage.id) then
			cleared = cleared + 1
		end
	end
	text.draw(batch, 2, i18n.t("levels.stats", cleared, #list), 560, 134, 680, 28, c.text_ink, "l")
	for i, b in ipairs(self.buttons) do
		b.active = i == self.tab
		b:draw(batch, t)
	end

	self.panels[self.tab].draw(batch)
	if #list == 0 then
		text.draw(batch, 1, i18n.t "meta.empty", GRID_X, GRID_Y, 1650, 80, c.text_dim)
	end
	for _, card in ipairs(self:visible()) do
		local stage = card.stage
		local done = Save.cleared(stage.id)
		local hovered = hit(card, self.mx, self.my)
		local x, y = card.x, card.y - (hovered and 4 or 0)
		self.card_shadow:draw(batch, x + 5, card.y + 7)
		if hovered then
			self.card_hover:draw(batch, x - 7, y - 7)
		end
		self.card_rim:draw(batch, x - 3, y - 3)
		;(done and self.card_done or self.card_bg):draw(batch, x, y)

		local scene = Scenes.get(stage.sceneKey)
		local scene_label = scene and scene.label or tostring(stage.sceneKey or "?")
		local goal_key = "challenge." .. stage.id
		local title = stage.kind == "customIZ" and i18n.t(goal_key .. ".title") or i18n.level_name(stage)
		text.draw(batch, 4, title, x + 20, y + 19, CARD_W - 40, 49, c.text_ink, "l")
		text.draw(batch, 8, i18n.t(goal_key), x + 20, y + 79, CARD_W - 40, 76, c.text_ink, "l")
		text.draw(batch, 2, i18n.scene_label(stage.sceneKey, scene_label),
			x + 20, y + 171, CARD_W - 160, 30, c.text_dim, "l")
		if done then
			self.pill_rim:draw(batch, x + CARD_W - 117, y + 170)
			self.pill:draw(batch, x + CARD_W - 114, y + 173)
			text.draw(batch, 2, i18n.t "levels.cleared", x + CARD_W - 114, y + 173, 96, 28, c.text_ink)
		end
	end
end

return M
