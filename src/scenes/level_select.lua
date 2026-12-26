-- 每个页签只展示一组有明确练习目标的关卡。
local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local clay = require "src.ui.clay"
local audio = require "src.audio.audio"
local Catalog = require "src.data.catalog"
local Challenges = require "src.data.challenges"
local Scenes = require "src.core.scenes"
local Save = require "src.save"
local i18n = require "src.ui.i18n"
local assets = require "src.boot.assets"

local M = { portrait_layout = true }

local COLS = 4
local CARD_W, CARD_H = 415, 222
local GRID_X, GRID_Y = 90, 252
local GAP_X, GAP_Y = 24, 24

local highlights = {
	[1034] = "SnowPeaShooter", [1021] = "PuffNut", [1288] = "TorchWood", [1172] = "FumeShroom",
	[1313] = "KelpNut", [1203] = "Bamboo", [1206] = "NutUmbrella", [1369] = "CabbageFume",
}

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
	self.band = theme.full_width_band(88, 0xffedbd76)
	self.band_edge = theme.full_width_band(3, c.ink)
	self.panels = {}
	for i, list in ipairs(self.lists) do
		local rows = math.max(1, math.ceil(#list / COLS))
		self.panels[i] = clay.panel(48, 208, 1824, 88 + rows * (CARD_H + GAP_Y) - GAP_Y)
	end
	local card_r = theme.RADIUS.card_sm
	self.card_shadow = theme.chunk(CARD_W + 4, CARD_H + 4, 0x2e000000, card_r + 2)
	self.card_hover = theme.chunk(CARD_W + 14, CARD_H + 14, c.lime, card_r + 7)
	self.card_rim = theme.chunk(CARD_W + 6, CARD_H + 6, c.ink, card_r + 3)
	self.card_bg = clay.tile(CARD_W, CARD_H, "cream", card_r)
	self.card_done = clay.tile(CARD_W, CARD_H, "leaf", card_r)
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
	self:relayout(app)
	audio.music "menu"
end

function M:relayout(app)
	self.portrait = app.portrait == true
	self.backdrop = theme.backdrop()
	for _, b in ipairs(self.buttons) do
		b.landscape = b.landscape or { b.x, b.y, b.w, b.h }
		if not self.portrait then b:set_bounds(table.unpack(b.landscape)) end
	end
	if self.portrait then
		-- 竖版最窄视口（360 宽）scale=0.4：触达区至少 44 CSS px，即设计尺寸 ≥110，
		-- 这里统一给 120（48 CSS px）。
		for i = 1, 2 do self.buttons[i]:set_bounds(48 + (i - 1) * 408, 176, 384, 120) end
		self.buttons[3]:set_bounds(584, 28, 124, 112)
		self.title_band = theme.text_band(828, 68)
		self.stats_band = theme.text_band(804, 40)
		self.buttons[4]:set_bounds(724, 28, 124, 112)
		if self.buttons[5] then self.buttons[5]:set_bounds(48, 1320, 792, 120) end
	end
	clay.menu(self, app.canvas and app.canvas.dh)
end

function M:visible()
	local cards = {}
	for i, stage in ipairs(self.lists[self.tab]) do
		local cols = self.portrait and 2 or COLS
		local col, row = (i - 1) % cols, (i - 1) // cols
		local w = self.portrait and 384 or CARD_W
		local h = CARD_H * w / CARD_W
		cards[i] = {
			stage = stage, w = w, h = h,
			x = (self.portrait and 48 or GRID_X) + col * (w + GAP_X),
			y = (self.portrait and 348 or GRID_Y) + row * (h + GAP_Y),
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
	return x >= card.x and x < card.x + card.w and y >= card.y and y < card.y + card.h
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
	if not self.portrait then
		self.header.draw(batch)
		self.logo.draw(batch)
		self.band(batch, 104)
		self.band_edge(batch, 189)
	end
	if self.portrait then self.title_band:draw(batch, 36, 30) end
	text.draw(batch, 5, i18n.t "levels.title", self.portrait and 48 or 152, 40,
		self.portrait and 510 or 800, 56, self.portrait and c.text_cream or c.text_lime, "l")
	local list = self.lists[self.tab]
	local cleared = 0
	for _, stage in ipairs(list) do
		if Save.cleared(stage.id) then
			cleared = cleared + 1
		end
	end
	if self.portrait then self.stats_band:draw(batch, 48, 302) end
	text.draw(batch, self.portrait and 8 or 2, i18n.t("levels.stats", cleared, #list),
		self.portrait and 48 or 560, self.portrait and 308 or 134, 680, 28,
		self.portrait and c.text_cream or c.text_ink, "l")
	for i, b in ipairs(self.buttons) do
		b.active = i == self.tab
		b:draw(batch, t)
	end

	if not self.portrait then self.panels[self.tab].draw(batch) end
	if #list == 0 then
		-- 空态必须跟着版式走：竖版沿用横版坐标（GRID_X / 1650 宽）会把文字画到 900 宽画布外。
		if self.portrait then
			text.draw(batch, 4, i18n.t "meta.empty", 48, 348, 804, 80, c.text_dim)
		else
			text.draw(batch, 1, i18n.t "meta.empty", GRID_X, GRID_Y, 1650, 80, c.text_dim)
		end
	end
	for _, card in ipairs(self:visible()) do
		local stage = card.stage
		local done = Save.cleared(stage.id)
		local hovered = hit(card, self.mx, self.my)
		local x, y = card.x, card.y - (hovered and 1 or 0)
		batch:layer(card.w / CARD_W, x, y)
		x, y = 0, 0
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
		local icon = highlights[stage.id] or ((Catalog.stage_detail(stage.id) or {}).izZombies or {})[1]
		if icon then clay.icon(batch, icon, CARD_W - (done and 150 or 48), 180, 62) end
		if done then
			self.pill_rim:draw(batch, x + CARD_W - 117, y + 170)
			self.pill:draw(batch, x + CARD_W - 114, y + 173)
			text.draw(batch, 2, i18n.t "levels.cleared", x + CARD_W - 114, y + 173, 96, 28, c.text_ink)
		end
		batch:layer()
	end
end

return M
