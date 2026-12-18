local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local audio = require "src.audio.audio"
local Adventure = require "src.modes.adventure"
local Scenes = require "src.core.scenes"
local sprites = require "src.view.sprites"
local Save = require "src.save"
local i18n = require "src.ui.i18n"

local M = {}

local PREVIEW_X, PREVIEW_Y, PREVIEW_W, PREVIEW_H = 120, 185, 1120, 480
local LINKS = {
	{ "levels.title", "level_select" },
	{ "menu.almanac", "almanac" },
	{ "menu.match", "match" },
}
local EXTRAS = {
	{ "menu.garden", "garden" },
	{ "menu.shop", "shop" },
	{ "menu.achievements", "achievements" },
}

function M:enter(app)
	local c = theme.colors
	self.backdrop = theme.backdrop()
	self.header = theme.header()
	self.logo = theme.logo(64, 44)
	self.adventure_card = theme.card(88, 153, 1184, 774)
	self.links_card = theme.card(1320, 153, 512, 774)
	self.preview_frame = theme.card(PREVIEW_X, PREVIEW_Y, PREVIEW_W, PREVIEW_H, c.grass_dark, 14)
	self.links_divider = theme.rule(1352, 517, 448)

	local cleared = Save.adventure_cleared()
	local stage = Adventure.resume(cleared)
	local scene_key = Adventure.scene_key(stage)
	local scene = Scenes.get(scene_key)
	self.scene_label = i18n.scene_label(scene_key, scene and scene.label)
	self.preview_name = "preview_" .. scene_key
	self.stats = i18n.t("menu.stats", Adventure.round(cleared), stage)

	local function change_scene(name, params)
		return function()
			audio.play "click"
			app:switch(name, params)
		end
	end

	self.adventure_btn = Button.new {
		x = 812, y = 737, w = 428, h = 108,
		label = i18n.t(cleared > 0 and "menu.adventure_resume" or "menu.adventure_start"),
		on_click = change_scene "seed_select",
	}
	self.settings_btn = Button.new {
		x = 1650, y = 27, w = 182, h = 50, label = i18n.t "menu.settings", style = 2,
		color = c.mint_hi, hover = c.cream, press = c.mint_lo,
		on_click = change_scene("settings", { return_to = "main_menu" }),
	}
	self.buttons = {}
	for i, link in ipairs(LINKS) do
		self.buttons[#self.buttons + 1] = Button.new {
			x = 1352, y = 185 + (i - 1) * 108, w = 448, h = 82, radius = 20,
			label = i18n.t(link[1]), color = c.mint, hover = c.mint_hi, press = c.mint_lo,
			on_click = change_scene(link[2]),
		}
	end
	for i, link in ipairs(EXTRAS) do
		self.buttons[#self.buttons + 1] = Button.new {
			x = 1352, y = 554 + (i - 1) * 98, w = 448, h = 64, radius = 18, style = 8,
			label = i18n.t(link[1]), color = c.cream, hover = c.peach_hi, press = c.peach,
			on_click = change_scene(link[2]),
		}
	end
	self.buttons[#self.buttons + 1] = self.adventure_btn
	self.buttons[#self.buttons + 1] = self.settings_btn
	self.travel_btn = Button.new {
		x = 1650, y = 86, w = 182, h = 50, label = i18n.t "menu.travel", style = 2,
		color = c.peach_hi, hover = c.cream, press = c.peach,
		on_click = change_scene "travel",
	}
	self.buttons[#self.buttons + 1] = self.travel_btn
	audio.music "menu"
end

function M:mouse_move(app, x, y)
	for _, b in ipairs(self.buttons) do
		b:mouse_move(x, y)
	end
end

function M:mouse_button(app, button, state, x, y)
	for _, b in ipairs(self.buttons) do
		if b:mouse_button(button, state, x, y) then
			return
		end
	end
end

function M:key(app, keycode, state)
	if state ~= 1 then
		return
	end
	if keycode == 257 or keycode == 32 then -- Enter / Space
		self.adventure_btn.on_click()
	elseif keycode == 258 or keycode == 259 then -- Tab 进设置切语言
		self.settings_btn.on_click()
	end
end

function M:frame(app, t)
	local batch = app.batch
	local c = theme.colors
	self.backdrop.draw(batch)
	self.header.draw(batch)
	self.logo.draw(batch)
	text.draw(batch, 5, i18n.t "app.title", 152, 24, 900, 56, c.text_lime, "l")

	self.adventure_card.draw(batch)
	self.links_card.draw(batch)
	self.preview_frame.draw(batch)
	local preview = sprites.get(self.preview_name)
	if preview then
		local w, h = sprites.size(self.preview_name)
		if w > 0 and h > 0 then
			local scale = math.min(PREVIEW_W / w, PREVIEW_H / h)
			batch:layer(scale, PREVIEW_X + (PREVIEW_W - w * scale) / 2, PREVIEW_Y + (PREVIEW_H - h * scale) / 2)
			batch:add(preview, 0, 0)
			batch:layer()
		end
	end
	text.draw(batch, 5, self.scene_label, 120, 730, 660, 56, c.text_ink, "l")
	text.draw(batch, 8, self.stats, 120, 796, 660, 42, c.text_dim, "l")
	self.links_divider(batch)
	for _, b in ipairs(self.buttons) do
		b:draw(batch, t)
	end
end

return M
