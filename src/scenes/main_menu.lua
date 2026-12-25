local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local audio = require "src.audio.audio"
local Adventure = require "src.modes.adventure"
local Scenes = require "src.core.scenes"
local sprites = require "src.view.sprites"
local Save = require "src.save"
local i18n = require "src.ui.i18n"

local M = { portrait_layout = true }

local PREVIEW_X, PREVIEW_Y, PREVIEW_W, PREVIEW_H = 120, 185, 1120, 480
local LINKS = {
	{ "levels.title", "level_select" },
	{ "menu.almanac", "almanac" },
	{ "menu.match", "match" },
	{ "menu.travel", "travel" },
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
		local b = Button.new {
			x = 1352, y = 185 + (i - 1) * 108, w = 448, h = 82, radius = 20,
			label = i18n.t(link[1]), color = c.mint, hover = c.mint_hi, press = c.mint_lo,
			on_click = change_scene(link[2]),
		}
		self.buttons[#self.buttons + 1] = b
		if link[2] == "travel" then self.travel_btn = b end
	end
	for i, link in ipairs(EXTRAS) do
		self.buttons[#self.buttons + 1] = Button.new {
			x = 1352, y = 659 + (i - 1) * 88, w = 448, h = 60, radius = 18, style = 8,
			label = i18n.t(link[1]), color = c.cream, hover = c.peach_hi, press = c.peach,
			on_click = change_scene(link[2]),
		}
	end
	self.buttons[#self.buttons + 1] = self.adventure_btn
	self.buttons[#self.buttons + 1] = self.settings_btn
	self:relayout(app)
	audio.music "menu"
end

function M:relayout(app)
	self.portrait = app.portrait == true
	self.backdrop = theme.backdrop()
	if self.portrait then
		self.preview = { x = 60, y = 188, w = 780, h = 310 }
		self.adventure_card = theme.card(36, 164, 828, 600)
		self.title_band = theme.text_band(828, 68)
		self.links_card = theme.card(36, 804, 828, 564)
		self.preview_frame = theme.card(60, 188, 780, 310, theme.colors.grass_dark)
		self.adventure_btn:set_bounds(60, 628, 780, 112)
		self.settings_btn:set_bounds(666, 28, 198, 112)
		for i = 1, 7 do
			self.buttons[i]:set_bounds(60 + ((i - 1) % 2) * 404, 828 + ((i - 1) // 2) * 130, 376, 112)
		end
	else
		self.preview = { x = PREVIEW_X, y = PREVIEW_Y, w = PREVIEW_W, h = PREVIEW_H }
		self.adventure_card = theme.card(88, 153, 1184, 774)
		self.links_card = theme.card(1320, 153, 512, 774)
		self.preview_frame = theme.card(PREVIEW_X, PREVIEW_Y, PREVIEW_W, PREVIEW_H, theme.colors.grass_dark, 14)
		self.links_divider = theme.rule(1352, 625, 448)
		self.adventure_btn:set_bounds(812, 737, 428, 112)
		self.settings_btn:set_bounds(1650, 27, 182, 50)
		for i = 1, 4 do self.buttons[i]:set_bounds(1352, 185 + (i - 1) * 108, 448, 82) end
		for i = 5, 7 do self.buttons[i]:set_bounds(1352, 659 + (i - 5) * 88, 448, 60) end
	end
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
	elseif keycode >= 49 and keycode <= 55 then
		self.buttons[keycode - 48].on_click()
	elseif keycode == 258 or keycode == 259 then -- Tab 进设置切语言
		self.settings_btn.on_click()
	end
end

function M:frame(app, t)
	local batch = app.batch
	local c = theme.colors
	self.backdrop.draw(batch)
	if not self.portrait then self.logo.draw(batch) end
	if self.portrait then self.title_band:draw(batch, 36, 30) end
	text.draw(batch, 5, i18n.t "app.title", self.portrait and 36 or 152, 40,
		self.portrait and 590 or 900, 56, self.portrait and c.text_cream or c.text_ink, "l")

	self.adventure_card.draw(batch)
	self.links_card.draw(batch)
	self.preview_frame.draw(batch)
	local p = self.preview
	local preview = sprites.get(self.preview_name)
	if preview then
		local w, h = sprites.size(self.preview_name)
		if w > 0 and h > 0 then
			local scale = math.min(p.w / w, p.h / h)
			batch:layer(scale, p.x + (p.w - w * scale) / 2, p.y + (p.h - h * scale) / 2)
			batch:add(preview, 0, 0)
			batch:layer()
		end
	end
	text.draw(batch, 5, self.scene_label, self.portrait and 60 or 120, self.portrait and 530 or 730,
		660, 56, c.text_ink, "l")
	text.draw(batch, 8, self.stats, self.portrait and 60 or 120, self.portrait and 584 or 796,
		660, 42, c.text_dim, "l")
	if not self.portrait then self.links_divider(batch) end
	for _, b in ipairs(self.buttons) do
		b:draw(batch, t)
	end
end

return M
