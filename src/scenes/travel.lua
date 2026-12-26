-- 旅行入口：旅行挑战（诸神：进化）/ 独立炼狱 / 诸神图鉴。
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local clay = require "src.ui.clay"
local i18n = require "src.ui.i18n"
local text = require "src.ui.text"
local audio = require "src.audio.audio"
local Common = require "src.scenes.meta_common"

local M = { portrait_layout = true }

function M:preload()
	return require("src.boot.assets").hub_need()
end

function M:enter(app)
	Common.setup(self)
	Common.back(self, app, "main_menu")
	local function go(name, params)
		return function()
			audio.play "click"
			app:switch(name, params)
		end
	end
	self.buttons[#self.buttons + 1] = Button.new {
		x = 152, y = 330, w = 520, h = 96, label = i18n.t "god.challenge",
		color = theme.colors.lime, on_click = go "god_select",
	}
	self.buttons[#self.buttons + 1] = Button.new {
		x = 152, y = 452, w = 520, h = 96, label = i18n.t "god.hell_map",
		color = theme.colors.peach, hover = theme.colors.peach_hi, press = theme.colors.peach_lo,
		on_click = go("god_select", { hell = true }),
	}
	self.buttons[#self.buttons + 1] = Button.new {
		x = 152, y = 574, w = 520, h = 96, label = i18n.t "god.almanac",
		color = theme.colors.mint, on_click = go "god_almanac",
	}
	self:relayout(app)
	audio.music "menu"
end

function M:relayout(app)
	Common.relayout(self, app, 640)
	if self.portrait then
		for i = 2, 4 do self.buttons[i]:set_bounds(60, 284 + (i - 2) * 176, 780, 112) end
	end
	clay.menu(self)
end

function M:mouse_move(app, x, y)
	Common.mouse_move(self, x, y)
end

function M:mouse_button(app, button, state, x, y)
	Common.mouse_button(self, button, state, x, y)
end

function M:key(app, keycode, state)
	if state == 1 and keycode == 256 then app:switch "main_menu" end
end

function M:frame(app, t)
	Common.frame(self, app.batch, i18n.t "god.travel", i18n.t "god.title")
	Common.draw_buttons(self, app.batch, t)
	for i, id in ipairs { "GatlingPea", "HorseBoss", "SunFlower" } do
		local b = self.buttons[i+1]
		clay.icon(app.batch, id, b.x+52, b.y+b.h/2-4, 72)
	end
	if not self.portrait then
		clay.icon(app.batch, "ThreePeater", 1050, 530, 308)
		clay.icon(app.batch, "HorseBoss", 1440, 514, 386)
	end
	text.draw(app.batch, self.portrait and 4 or 2,
		i18n.t "god.challenge" .. " · " .. i18n.t "god.hell_map" .. " · " .. i18n.t "god.almanac",
		self.portrait and 60 or 160, self.portrait and 848 or 720,
		self.portrait and 780 or 1400, self.portrait and 96 or 40, theme.colors.text_dim, "l")
end

return M
