-- 旅行入口：旅行挑战（诸神：进化）/ 独立炼狱 / 诸神图鉴。
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local i18n = require "src.ui.i18n"
local text = require "src.ui.text"
local audio = require "src.audio.audio"
local Common = require "src.scenes.meta_common"

local M = {}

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
	audio.music "menu"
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
	text.draw(app.batch, 2, "旅行挑战：诸神：进化 · 独立炼狱 · 诸神图鉴",
		160, 720, 1400, 40, theme.colors.text_dim, "l")
end

return M
