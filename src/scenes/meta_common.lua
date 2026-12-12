-- 元游戏场景的公共版式：背景/页眉/页脚/内容卡/返回按钮。
-- 图鉴、商店、花园、成就、联机页共用，避免每个场景各写一份坐标。
local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local i18n = require "src.ui.i18n"

local M = {}

M.CARD = { x = 92, y = 176, w = 1736, h = 760 }

function M.setup(scene)
	scene.backdrop = theme.backdrop()
	scene.header = theme.header()
	scene.footer = theme.footer()
	scene.logo = theme.logo(64, 44)
	scene.card = theme.card(M.CARD.x, M.CARD.y, M.CARD.w, M.CARD.h)
	scene.buttons = {}
end

function M.back(scene, app, return_to)
	local b = Button.new {
		x = M.CARD.x + 24,
		y = M.CARD.y + M.CARD.h - 88,
		w = 200,
		h = 64,
		label = i18n.t "meta.back",
		color = theme.colors.mint,
		hover = theme.colors.mint_hi,
		press = theme.colors.mint_lo,
		on_click = function()
			app:switch(return_to or "main_menu")
		end,
	}
	scene.buttons[#scene.buttons + 1] = b
	return b
end

function M.frame(scene, batch, title, subtitle, underlay)
	local c = theme.colors
	scene.backdrop.draw(batch)
	scene.header.draw(batch)
	scene.footer.draw(batch)
	scene.logo.draw(batch)
	text.draw(batch, 5, i18n.t "app.title", 152, 24, 900, 56, c.text_lime, "l")
	text.draw(batch, 2, subtitle or "", 1180, 34, 500, 30, c.text_cream, "r")
	scene.card.draw(batch)
	-- underlay：卡片底与标题之间的装饰层（联机页的海洋/沙滩色块）。
	if underlay then
		underlay(batch)
	end
	text.draw(batch, 6, title, M.CARD.x + 40, M.CARD.y + 20, M.CARD.w - 80, 84, c.text_ink, "l")
end

function M.mouse_move(scene, x, y)
	for _, b in ipairs(scene.buttons or {}) do
		b:mouse_move(x, y)
	end
end

function M.mouse_button(scene, button, state, x, y)
	for _, b in ipairs(scene.buttons or {}) do
		if b:mouse_button(button, state, x, y) then
			return true
		end
	end
	return false
end

function M.draw_buttons(scene, batch, t)
	for _, b in ipairs(scene.buttons or {}) do
		b:draw(batch, t)
	end
end

function M.toast(scene, msg, seconds)
	scene.toast = msg
	scene.toast_t = seconds or 2
end

-- toast 倒计时：元游戏场景都按真实秒数衰减，避免提示一直挂在屏幕上。
function M.update(scene, dt)
	if scene.toast_t and scene.toast_t > 0 then
		scene.toast_t = scene.toast_t - (dt or 1 / 60)
		if scene.toast_t <= 0 then
			scene.toast = nil
		end
	end
end

return M
