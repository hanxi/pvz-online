-- 选关页：297 关的网格（冒险 205 / 我是僵尸 92），分页 + 通关标记。
-- 数据全部来自 gen/data/stages.lua（真名、真场景），点击进入 battle。
local quad = require "soluna.material.quad"
local config = require "src.config"
local text = require "src.ui.text"
local Button = require "src.ui.button"
local sprites = require "src.view.sprites"
local audio = require "src.audio.audio"
local Catalog = require "src.data.catalog"
local Scenes = require "src.core.scenes"
local Save = require "src.save"

local M = {}

local COLS, ROWS = 6, 4
local PER_PAGE = COLS * ROWS
local CARD_W, CARD_H = 296, 176
local GRID_X, GRID_Y = 40, 250
local GAP_X, GAP_Y = 12, 12

local TABS = {
	{ kind = "level", label = "冒险关卡" },
	{ kind = "customIZ", label = "我是僵尸" },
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

function M:enter(app, params)
	self.tab = 1
	self.page = 1
	self.lists = {}
	for i, tab in ipairs(TABS) do
		local list = Catalog.stages(tab.kind) or {}
		self.lists[i] = list
	end
	if params and params.tab then
		self.tab = math.max(1, math.min(#TABS, params.tab))
	end

	self.card_bg = quad.quad(CARD_W, CARD_H, 0xdd1b2a14)
	self.card_done = quad.quad(CARD_W, CARD_H, 0xdd2f5c24)
	self.card_hover = quad.quad(CARD_W, CARD_H, 0xffeeee88)
	self.bg = quad.quad(config.design.w, config.design.h, 0xff0a1a0a)
	self.bar = quad.quad(config.design.w, 210, 0xaa000000)

	self.buttons = {}
	for i, tab in ipairs(TABS) do
		local w, h = 260, 64
		local x = 40 + (i - 1) * (w + 16)
		self.buttons[#self.buttons + 1] = Button.new {
			x = x,
			y = 160,
			w = w,
			h = h,
			label = tab.label,
			style = 2,
			on_click = function()
				audio.play "click"
				self.tab = i
				self.page = 1
				text.clear()
			end,
		}
	end
	local nav_y = 160
	self.prev_btn = Button.new {
		x = config.design.w - 420,
		y = nav_y,
		w = 170,
		h = 64,
		label = "上一页",
		style = 2,
		on_click = function()
			self:flip(-1)
		end,
	}
	self.next_btn = Button.new {
		x = config.design.w - 220,
		y = nav_y,
		w = 170,
		h = 64,
		label = "下一页",
		style = 2,
		on_click = function()
			self:flip(1)
		end,
	}
	self.back_btn = Button.new {
		x = 40,
		y = config.design.h - 96,
		w = 220,
		h = 64,
		label = "返回",
		style = 2,
		color = 0xff5a2b2b,
		hover = 0xff7a3a3a,
		press = 0xff3f1d1d,
		on_click = function()
			app:switch "main_menu"
		end,
	}
	self.mx, self.my = -1, -1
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
		out[i] = { stage = stage, x = x, y = y, w = CARD_W, h = CARD_H }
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

function M:frame(app)
	local batch = app.batch
	local bg_sprite = sprites.get "levelselect_bg"
	batch:add(self.bg, 0, 0)
	if bg_sprite then
		local sw, sh = sprites.size "levelselect_bg"
		local s = math.max(config.design.w / sw, config.design.h / sh)
		batch:layer(s, (config.design.w - sw * s) / 2, (config.design.h - sh * s) / 2)
		batch:add(bg_sprite, 0, 0)
		batch:layer()
	end
	batch:add(self.bar, 0, 0)

	text.draw(batch, 3, "选择关卡", 40, 30, 900, 110)
	local total = #(self.lists[self.tab] or {})
	text.draw(batch, 2, ("共 %d 关 · 已通关 %d · 第 %d/%d 页")
		:format(total, Save.cleared_count(), self.page, self:pages()), 980, 60, 900, 60)

	for i, b in ipairs(self.buttons) do
		b.label = TABS[i].label
		b:draw(batch)
	end
	self.prev_btn:draw(batch)
	self.next_btn:draw(batch)
	self.back_btn:draw(batch)

	for _, card in ipairs(self:visible()) do
		local stage = card.stage
		local done = Save.cleared(stage.id)
		local hovered = self.mx >= card.x and self.mx < card.x + card.w
			and self.my >= card.y and self.my < card.y + card.h
		batch:add(done and self.card_done or self.card_bg, card.x, card.y)
		if hovered then
			batch:add(self.card_hover, card.x, card.y + card.h - 4)
			batch:add(self.card_hover, card.x, card.y)
		end

		local scene = Scenes.get(stage.sceneKey)
		local scene_label = scene and scene.label or tostring(stage.sceneKey or "?")
		text.draw(batch, 2, cut(stage.name or stage.file or "", 12), card.x + 8, card.y + 14, card.w - 16, 44)
		text.draw(batch, 1, cut(scene_label, 10), card.x + 8, card.y + 66, card.w - 16, 34)
		text.draw(batch, 1, tostring(stage.id), card.x + 8, card.y + 106, card.w - 16, 30)
		if done then
			text.draw(batch, 1, "已通关", card.x + card.w - 110, card.y + card.h - 44, 100, 30)
		end
	end
end

return M
