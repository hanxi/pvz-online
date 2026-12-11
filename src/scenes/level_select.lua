-- 选关页：297 关的网格（冒险 205 / 我是僵尸 92），分页 + 通关标记。
-- 「草坪台账」版式：棕色导航带 + 青柠页签带 + 奶油大卡片；关卡是薄荷小卡，
-- 悬停抬起，已通关挂青柠药丸。数据全部来自 gen/data/stages.lua。
local quad = require "soluna.material.quad"
local config = require "src.config"
local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local audio = require "src.audio.audio"
local Catalog = require "src.data.catalog"
local Scenes = require "src.core.scenes"
local Save = require "src.save"
local i18n = require "src.ui.i18n"
local assets = require "src.boot.assets"

local M = {}

local COLS, ROWS = 6, 4
local PER_PAGE = COLS * ROWS
local CARD_W, CARD_H = 275, 162
local GRID_X, GRID_Y = 90, 238
local GAP_X, GAP_Y = 18, 12

local TABS = {
	{ kind = "level", label = "levels.tab.adventure" },
	{ kind = "customIZ", label = "levels.tab.iz" },
}

local function cut(s, n)
	if type(s) ~= "string" then
		return ""
	end
	local ok, pos = pcall(utf8.offset, s, n + 1)
	if not ok or not pos then
		return s
	end
	return s:sub(1, pos - 1) .. "…"
end

-- 资源门控（Web 边玩边下）：cards 包（卡面立绘）+ 卡面字体，进选关前就绪。
function M:preload()
	return assets.hub_need()
end

function M:enter(app, params)
	self.tab = 1
	self.page = 1
	self.lists = {}
	for i, tab in ipairs(TABS) do
		self.lists[i] = Catalog.stages(tab.kind) or {}
	end
	if params and params.tab then
		self.tab = math.max(1, math.min(#TABS, params.tab))
	end
	if params and params.page then
		self.page = math.max(1, tonumber(params.page) or 1)
	end

	local c = theme.colors
	self.backdrop = theme.backdrop()
	self.header = theme.header()
	self.footer = theme.footer()
	self.logo = theme.logo(64, 44)
	self.band = quad.quad(config.design.w, 88, c.lime)
	self.band_edge = quad.quad(config.design.w, 3, c.ink)
	self.panel = theme.card(48, 208, 1824, 744)
	local card_r = theme.RADIUS.card_sm
	self.card_shadow = theme.chunk(CARD_W + 4, CARD_H + 4, 0x2e000000, card_r + 2)
	self.card_hover = theme.chunk(CARD_W + 14, CARD_H + 14, c.lime, card_r + 7)
	self.card_rim = theme.chunk(CARD_W + 6, CARD_H + 6, c.ink, card_r + 3)
	self.card_bg = theme.chunk(CARD_W, CARD_H, c.mint_hi, card_r)
	self.card_done = theme.chunk(CARD_W, CARD_H, c.mint, card_r)
	-- 已通关徽标：黄底 + 深棕描边。lime/yellow 在色弱下和薄荷卡几乎同亮度（1.2:1），
	-- 不靠描边就分不出边界（描边对卡面 11.6:1）。
	self.pill_rim = theme.chunk(102, 34, c.ink, 17)
	self.pill = theme.pill(96, 28, c.yellow)

	self.buttons = {}
	for i, tab in ipairs(TABS) do
		local w, h = 240, 48
		local x = 48 + (i - 1) * (w + 16)
		self.buttons[#self.buttons + 1] = Button.new {
			x = x,
			y = 124,
			w = w,
			h = h,
			label = i18n.t(tab.label),
			style = 8,
			color = c.mint_hi,
			hover = c.cream,
			press = c.mint_lo,
			-- 选中页签：深棕底 + 青柠字，和未选中的薄荷底一眼分开
			active_color = c.ink,
			active_text = c.text_lime,
			on_click = function()
				audio.play "click"
				self.tab = i
				self.page = 1
				text.clear()
			end,
		}
	end
	local nav_y = 124
	self.prev_btn = Button.new {
		x = config.design.w - 384,
		y = nav_y,
		w = 160,
		h = 48,
		label = i18n.t "levels.prev",
		style = 2,
		color = c.yellow,
		hover = c.yellow_hi,
		on_click = function()
			self:flip(-1)
		end,
	}
	self.next_btn = Button.new {
		x = config.design.w - 208,
		y = nav_y,
		w = 160,
		h = 48,
		label = i18n.t "levels.next",
		style = 2,
		color = c.yellow,
		hover = c.yellow_hi,
		on_click = function()
			self:flip(1)
		end,
	}
	self.settings_btn = Button.new {
		x = 1560,
		y = 28,
		w = 140,
		h = 48,
		label = i18n.t "levels.settings",
		style = 2,
		color = c.mint_hi,
		hover = c.cream,
		press = c.mint_lo,
		on_click = function()
			audio.play "click"
			app:switch("settings", {
				return_to = "level_select",
				tab = self.tab,
				page = self.page,
			})
		end,
	}
	self.back_btn = Button.new {
		x = 1716,
		y = 28,
		w = 140,
		h = 48,
		label = i18n.t "levels.back",
		style = 2,
		color = c.peach,
		hover = c.peach_hi,
		on_click = function()
			app:switch "main_menu"
		end,
	}
	self.mx, self.my = -1, -1
	-- 跨服务调用会让出（ltask.call）：放在 enter 末尾，保证字段都建好再让出
	-- （见 src/app.lua 的 run_enter）。
	audio.music "menu"
end

function M:pages()
	local list = self.lists[self.tab] or {}
	return math.max(1, math.ceil(#list / PER_PAGE))
end

function M:flip(delta)
	local page = self.page + delta
	local max_page = self:pages()
	if page < 1 then
		page = 1
	elseif page > max_page then
		page = max_page
	end
	if page ~= self.page then
		self.page = page
		text.clear()
		audio.play "tap"
	end
end

local function card_rect(index_on_page)
	local col = (index_on_page - 1) % COLS
	local row = math.floor((index_on_page - 1) / COLS)
	return GRID_X + col * (CARD_W + GAP_X), GRID_Y + row * (CARD_H + GAP_Y)
end

function M:visible()
	local list = self.lists[self.tab] or {}
	local base = (self.page - 1) * PER_PAGE
	local out = {}
	for i = 1, PER_PAGE do
		local stage = list[base + i]
		if not stage then
			break
		end
		local x, y = card_rect(i)
		out[i] = { stage = stage, x = x, y = y, w = CARD_W, h = CARD_H, index = base + i }
	end
	return out
end

function M:mouse_move(app, x, y)
	self.mx, self.my = x, y
	for _, b in ipairs(self.buttons) do
		b:mouse_move(x, y)
	end
	self.prev_btn:mouse_move(x, y)
	self.next_btn:mouse_move(x, y)
	self.settings_btn:mouse_move(x, y)
	self.back_btn:mouse_move(x, y)
end

function M:mouse_scroll(y)
	self:flip(y > 0 and -1 or 1)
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
	if self.prev_btn:mouse_button(button, state, x, y) then
		return
	end
	if self.next_btn:mouse_button(button, state, x, y) then
		return
	end
	if self.settings_btn:mouse_button(button, state, x, y) then
		return
	end
	if self.back_btn:mouse_button(button, state, x, y) then
		return
	end
	if state ~= 1 then
		return
	end
	for _, card in ipairs(self:visible()) do
		if x >= card.x and x < card.x + card.w and y >= card.y and y < card.y + card.h then
			audio.play "select"
			Save.mark_play(card.stage.id)
			app:switch("battle", { stage_id = card.stage.id })
			return
		end
	end
end

function M:key(app, keycode, state)
	if state ~= 1 then
		return
	end
	if keycode == 256 then -- ESC
		app:switch "main_menu"
	elseif keycode == 263 then -- ←
		self:flip(-1)
	elseif keycode == 262 then -- →
		self:flip(1)
	elseif keycode == 258 or keycode == 259 then -- Tab 切页签
		self.tab = (self.tab % #TABS) + 1
		self.page = 1
		text.clear()
	end
end

function M:frame(app, t)
	local batch = app.batch
	local c = theme.colors
	self.backdrop.draw(batch)
	self.header.draw(batch)
	self.footer.draw(batch)
	self.logo.draw(batch)

	-- 导航带
	text.draw(batch, 5, i18n.t "levels.title", 152, 24, 800, 56, c.text_lime, "l")
	text.draw(batch, 2, i18n.t "app.meta", 960, 34, 560, 30, c.text_cream, "r")

	-- 青柠页签带：页签 + 统计 + 翻页
	batch:add(self.band, 0, 104)
	batch:add(self.band_edge, 0, 189)
	local total = #(self.lists[self.tab] or {})
	text.draw(batch, 2, i18n.t("levels.stats", total, Save.cleared_count(), self.page, self:pages()),
		560, 134, 880, 28, c.text_ink, "l")

	for i, b in ipairs(self.buttons) do
		b.label = i18n.t(TABS[i].label)
		b.active = (i == self.tab)
		b:draw(batch, t)
	end
	self.prev_btn.label = i18n.t "levels.prev"
	self.next_btn.label = i18n.t "levels.next"
	self.settings_btn.label = i18n.t "levels.settings"
	self.back_btn.label = i18n.t "levels.back"
	self.prev_btn:draw(batch, t)
	self.next_btn:draw(batch, t)
	self.settings_btn:draw(batch, t)
	self.back_btn:draw(batch, t)

	-- 关卡网格
	self.panel.draw(batch)
	local ink, ink_dim = c.text_ink, c.text_dim
	for _, card in ipairs(self:visible()) do
		local stage = card.stage
		local done = Save.cleared(stage.id)
		local hovered = self.mx >= card.x and self.mx < card.x + card.w
			and self.my >= card.y and self.my < card.y + card.h
		local x, y = card.x, card.y - (hovered and 4 or 0)
		self.card_shadow:draw(batch, x + 5, card.y + 7)
		if hovered then
			self.card_hover:draw(batch, x - 7, y - 7)
		end
		self.card_rim:draw(batch, x - 3, y - 3)
		local body = done and self.card_done or self.card_bg
		body:draw(batch, x, y)

		local scene = Scenes.get(stage.sceneKey)
		local scene_label = scene and scene.label or tostring(stage.sceneKey or "?")
		local display_name = i18n.level_name(stage)
		text.draw(batch, 8, cut(display_name, i18n.lang() == "en" and 18 or 10),
			x + 18, y + 14, card.w - 36, 32, ink, "l")
		text.draw(batch, 2, cut(i18n.scene_label(stage.sceneKey, scene_label), 13),
			x + 18, y + 52, card.w - 36, 24, ink_dim, "l")
		text.draw(batch, 2, i18n.t("levels.card_no", card.index) .. "  " .. tostring(stage.id),
			x + 18, y + card.h - 40, card.w - 130, 28, ink_dim, "l")
		if done then
			self.pill_rim:draw(batch, x + card.w - 117, y + card.h - 45)
			self.pill:draw(batch, x + card.w - 114, y + card.h - 42)
			text.draw(batch, 2, i18n.t "levels.cleared", x + card.w - 114, y + card.h - 42,
				96, 28, ink)
		end
	end

	-- 页脚
	text.draw(batch, 2, i18n.t "menu.footer", 92, self.footer.y + 18, 1200, 30, c.text_cream, "l")
	text.draw(batch, 4, ("%02d / %02d"):format(self.page, self:pages()),
		1640, self.footer.y + 10, 220, 44, c.text_yellow, "r")
end

return M
