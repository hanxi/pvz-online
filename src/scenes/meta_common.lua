-- 元游戏场景的公共版式：背景/页眉/页脚/内容卡/返回按钮。
-- 图鉴、商店、花园、成就、联机页共用，避免每个场景各写一份坐标。
local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local i18n = require "src.ui.i18n"
local has_clip, clip = pcall(require, "soluna.material.clip")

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
	scene.back_button = b
	return b
end

-- 元游戏页面按内容重排；滚动只作用于列表，不缩小整张横版页面。
function M.relayout(scene, app, content_h, bounds)
	scene.portrait = app.portrait == true
	scene.view_h = app.canvas and app.canvas.dh or 1080
	scene.backdrop = theme.backdrop()
	scene.header = theme.header()
	-- 竖版标题区用轻量标题带（与首页 / 选关 / 选卡 / 设置同一口径），
	-- 不再压一条 200 高的深色页眉：扁平的层级靠留白与浅色带表达。
	scene.title_band = scene.portrait and theme.text_band(828, 184) or nil
	scene.footer = theme.footer()
	for _, b in ipairs(scene.buttons) do
		b.meta_landscape = b.meta_landscape or { b.x, b.y, b.w, b.h }
		if not scene.portrait then b:set_bounds(table.unpack(b.meta_landscape)) end
	end
	if not scene.portrait then
		scene.card = theme.card(M.CARD.x, M.CARD.y, M.CARD.w, M.CARD.h)
		scene.meta_list = nil
		return
	end
	scene.card = theme.card(36, 220, 828, scene.view_h - 410)
	bounds = bounds or {}
	local top, bottom = bounds.top or 260, bounds.bottom or scene.view_h - 212
	local max_scroll = math.max(0, content_h - (bottom - top))
	local scroll = scene.meta_list and scene.meta_list.scroll or 0
	scene.meta_list = { top = top, bottom = bottom, max = max_scroll,
		scroll = math.min(scroll, max_scroll), clip = has_clip and clip.rect(828, bottom - top) or nil }
	if scene.back_button then scene.back_button:set_bounds(48, scene.view_h - 150, 804, 112) end
end

function M.begin_list(scene, batch)
	local list = scene.meta_list
	if list.clip then batch:add(list.clip, 36, list.top) end
	batch:layer(1, 0, 0, -list.scroll)
end

function M.end_list(scene, batch)
	batch:layer()
	if scene.meta_list.clip then batch:add(clip.rect()) end
end

function M.mouse_scroll(scene, y)
	local list = scene.meta_list
	if list then list.scroll = math.max(0, math.min(list.max, list.scroll - y * 120)) end
end

function M.frame(scene, batch, title, subtitle, underlay)
	local c = theme.colors
	scene.backdrop.draw(batch)
	if scene.portrait then
		scene.title_band:draw(batch, 36, 20)
		text.draw(batch, 6, title, 48, 24, 804, 84, c.text_cream, "l")
		text.draw(batch, 4, subtitle or "", 48, 120, 804, 56, c.text_cream, "l")
		scene.card.draw(batch)
		return
	end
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
	local list = scene.meta_list
	if list and list.drag and math.abs(y - list.drag.y) > 24 then
		list.drag.moved = true
		list.scroll = math.max(0, math.min(list.max, list.drag.scroll + list.drag.y - y))
	end
	for _, b in ipairs(scene.buttons or {}) do
		if list and b.scroll_item then
			local inside = y >= list.top and y < list.bottom
			b:mouse_move(inside and x or -1, inside and y + list.scroll or -1)
		else
			b:mouse_move(x, y)
		end
	end
end

function M.mouse_button(scene, button, state, x, y)
	local list = scene.meta_list
	if list and button == 0 and state == 1 and y >= list.top and y < list.bottom then
		list.drag = { y = y, scroll = list.scroll }
	end
	for _, b in ipairs(scene.buttons or {}) do
		local bx, by = x, y
		if list and b.scroll_item then
			local allowed = y >= list.top and y < list.bottom and not (list.drag and list.drag.moved)
			bx, by = allowed and x or -1, allowed and y + list.scroll or -1
		end
		if b:mouse_button(button, state, bx, by) then
			if list and state == 0 then list.drag = nil end
			return true
		end
	end
	if list and state == 0 then list.drag = nil end
	return false
end

function M.draw_buttons(scene, batch, t)
	for _, b in ipairs(scene.buttons or {}) do
		if not (scene.portrait and b.scroll_item) then b:draw(batch, t) end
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
