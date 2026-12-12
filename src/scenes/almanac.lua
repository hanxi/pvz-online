-- 图鉴：植物/僵尸双页签、6×4 卡片、分页、按 tag 筛选。
-- 不新增美术：卡面只画名字/费用/冷却，详情放在顶部副标题与选中行。
local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local i18n = require "src.ui.i18n"
local Rules = require "src.battle.rules"
local Save = require "src.save"
local Actors = require "src.view.actors"
local assets = require "src.boot.assets"
local Common = require "src.scenes.meta_common"

local M = {}

-- Web 流式：图鉴卡面来自 cards 包（所有立绘）；不预载就只剩文字。
function M:preload()
	if not assets.enabled then
		return nil
	end
	local files, bundles = {}, { "cards" }
	for _, path in ipairs(assets.bundle_files("cards")) do
		files[#files + 1] = path
	end
	return assets.make_need(files, bundles, i18n.t "almanac.loading")
end

local COLS, ROWS_PER_PAGE = 6, 4
local PAGE_SIZE = COLS * ROWS_PER_PAGE
local GRID_X, GRID_Y = 132, 336
local CARD_W, CARD_H, GAP = 250, 112, 10
local DETAIL_Y = 836
local FILTERS = { "all", "输出", "爆发", "控制", "防御", "辅助", "生产", "磁力", "亡语", "魅惑", "召唤", "治疗", "大招", "战吼", "反伤", "防空" }

local function lower(s)
	return type(s) == "string" and string.lower(s) or ""
end

local function has_tag(def, tag)
	for _, t in ipairs(def.tags or {}) do
		if t == tag then
			return true
		end
	end
	return false
end

function M:enter(app)
	Common.setup(self)
	self.tab = "plant"
	self.page = 1
	self.filter = 1
	self.selected = nil
	self.buttons = {}
	self.toast = nil
	self.toast_t = 0
	self.card_bg = theme.chunk(CARD_W, CARD_H, theme.colors.cream_hi, 16)
	self.card_sel = theme.chunk(CARD_W, CARD_H, theme.colors.mint_hi, 16)
	-- 卡面立绘/骨架首帧：与战斗卡片同一套兜底，缩小到适应格子高度。
	self.actors = Actors.new({ cell_h = 56 })
	self.detail_bg = theme.chunk(1440, 70, theme.colors.cream_hi, 14)

	self.tab_plants = Button.new {
		x = 132, y = 268, w = 180, h = 56,
		label = i18n.t "almanac.plants",
		color = theme.colors.lime,
		on_click = function()
			self.tab = "plant"
			self.page = 1
		end,
	}
	self.tab_zombies = Button.new {
		x = 324, y = 268, w = 180, h = 56,
		label = i18n.t "almanac.zombies",
		color = theme.colors.cream,
		on_click = function()
			self.tab = "zombie"
			self.page = 1
		end,
	}
	self.filter_btn = Button.new {
		x = 920, y = 268, w = 300, h = 56,
		label = i18n.t("almanac.filter", self:filter_name()),
		color = theme.colors.mint,
		on_click = function()
			self.filter = self.filter % #FILTERS + 1
			self.page = 1
		end,
	}
	self.prev_btn = Button.new {
		x = 1460, y = 850, w = 70, h = 40,
		label = "‹",
		color = theme.colors.cream,
		on_click = function()
			self.page = math.max(1, self.page - 1)
		end,
	}
	self.next_btn = Button.new {
		x = 1540, y = 850, w = 70, h = 40,
		label = "›",
		color = theme.colors.cream,
		on_click = function()
			local max_page = math.max(1, math.ceil(#self:rows() / PAGE_SIZE))
			self.page = math.min(max_page, self.page + 1)
		end,
	}
	self.buttons = { self.tab_plants, self.tab_zombies, self.filter_btn, self.prev_btn, self.next_btn }
	Common.back(self, app, "main_menu")
end

function M:filter_name()
	local f = FILTERS[self.filter]
	return f == "all" and i18n.t "almanac.all" or f
end

function M:rows()
	local source = self.tab == "plant" and Rules.plants or Rules.zombies
	local tag = FILTERS[self.filter]
	local out = {}
	for id, def in pairs(source) do
		if tag == "all" or has_tag(def, tag) then
			out[#out + 1] = { id = id, def = def }
		end
	end
	table.sort(out, function(a, b)
		return lower(a.id) < lower(b.id)
	end)
	return out
end

function M:page_rows()
	local rows = self:rows()
	local from = (self.page - 1) * PAGE_SIZE + 1
	local out = {}
	for i = from, math.min(#rows, from + PAGE_SIZE - 1) do
		out[#out + 1] = rows[i]
	end
	return out
end

function M:mouse_move(app, x, y)
	Common.mouse_move(self, x, y)
end

function M:mouse_button(app, button, state, x, y)
	if Common.mouse_button(self, button, state, x, y) then
		return
	end
	if button ~= 0 or state ~= 1 then
		return
	end
	-- 卡片点击：算出行列，不依赖每帧重建的绘制顺序。
	local col = math.floor((x - GRID_X) / (CARD_W + GAP)) + 1
	local row = math.floor((y - GRID_Y) / (CARD_H + GAP)) + 1
	if col >= 1 and col <= COLS and row >= 1 and row <= ROWS_PER_PAGE then
		local index = (row - 1) * COLS + col
		local item = self:page_rows()[index]
		if item then
			self.selected = item.id
		end
	end
end

function M:key(app, keycode, state)
	if state ~= 1 then
		return
	end
	if keycode == 256 then
		app:switch "main_menu"
	elseif keycode == 259 then
		self.page = math.max(1, self.page - 1)
	elseif keycode == 258 then
		self.page = self.page + 1
	end
end

function M:frame(app, t)
	local total = #self:rows()
	local max_page = math.max(1, math.ceil(total / PAGE_SIZE))
	self.page = math.min(self.page, max_page)
	local rows = self:page_rows()
	local subtitle = i18n.t("meta.coins", Save.coins())
	if self.selected then
		local def = (self.tab == "plant" and Rules.plants or Rules.zombies)[self.selected]
		if def then
			subtitle = ("%s · cost %s · cd %s · hp %s"):format(
				self.selected, tostring(def.cost or "-"), tostring(def.cd or "-"), tostring(def.hp or "-"))
		end
	end
	Common.frame(self, app.batch, i18n.t("menu.almanac"), subtitle)
	self.filter_btn.label = i18n.t("almanac.filter", self:filter_name())
	Common.draw_buttons(self, app.batch, t)

	local c = theme.colors
	for i, item in ipairs(rows) do
		local col = (i - 1) % COLS
		local row = math.floor((i - 1) / COLS)
		local x = GRID_X + col * (CARD_W + GAP)
		local y = GRID_Y + row * (CARD_H + GAP)
		local selected = self.selected == item.id
		;(selected and self.card_sel or self.card_bg):draw(app.batch, x, y)
		text.draw(app.batch, 2, item.id, x + 12, y + 6, CARD_W - 24, 28, c.text_ink, "l")
		local info
		if self.tab == "plant" then
			info = ("%s  cd %s"):format(tostring(item.def.cost or "-"), tostring(item.def.cd or "-"))
		else
			info = ("hp %s"):format(tostring(item.def.hp or "-"))
		end
		text.draw(app.batch, 1, info, x + 12, y + 34, CARD_W - 24, 22, c.text_dim, "l")
		-- 立绘/骨架首帧：与战斗卡片同一套兜底，缩小到格子高度。
		self.actors:draw_ghost(app.batch, item.id, x + CARD_W / 2, y + CARD_H - 8,
			self.tab == "zombie", self.actors.plant_h)
	end

	-- 选中详情：完整列出数值/效果/弹道/tag/描述；从返回按钮右侧开始，不盖住返回。
	if self.selected then
		self.detail_bg:draw(app.batch, 348, DETAIL_Y)
		local def = (self.tab == "plant" and Rules.plants or Rules.zombies)[self.selected]
		if def then
			local line1, line2
			if self.tab == "plant" then
				line1 = ("cost %s · cd %s · hp %s · dmg %s · effect %s · proj %s"):format(
					tostring(def.cost or "-"), tostring(def.cd or "-"), tostring(def.hp or "-"),
					tostring(def.dmg or def.damage or "-"), tostring(def.effect or "support"),
					tostring(def.projectile or "-"))
			else
				line1 = ("hp %s · armor %s · speed %s"):format(
					tostring(def.hp or "-"), tostring(def.armor or "-"), tostring(def.speed or "-"))
			end
			line2 = ("tags: %s · %s"):format(
				table.concat(def.tags or {}, ", "), tostring(def.desc or ""))
			text.draw(app.batch, 1, line1, 364, DETAIL_Y + 8, 1060, 26, c.text_ink, "l")
			text.draw(app.batch, 1, line2, 364, DETAIL_Y + 38, 1060, 26, c.text_dim, "l")
		end
	end
	text.draw(app.batch, 2, ("%d / %d"):format(self.page, max_page),
		1630, DETAIL_Y + 20, 120, 26, c.text_dim, "l")
	if self.toast and self.toast_t > 0 then
		text.draw(app.batch, 4, self.toast, 0, 980, 1920, 50, c.text_ink)
	end
	Common.update(self, 1 / 60)
end

return M
