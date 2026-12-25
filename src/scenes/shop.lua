-- 商店：客户端 goods.json 的 4 个商品，金币购买后写入 inventory。
local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local i18n = require "src.ui.i18n"
local Save = require "src.save"
local Common = require "src.scenes.meta_common"

local M = { portrait_layout = true }

local KEYS = { [0] = "fertilizer", [1] = "herbicide", [2] = "record", [3] = "fertilizer" }
local ROW_H = 118

local function goods()
	local ok, data = pcall(require, "gen.data.goods")
	if not ok or type(data) ~= "table" then
		return {}
	end
	return data.items or {}
end

local function item_key(item)
	return KEYS[item.itemType] or "fertilizer"
end

function M:enter(app)
	Common.setup(self)
	self.items = goods()
	self.buttons = {}
	self.toast = nil
	self.toast_t = 0
	self.rows = {}
	self.row_bg = theme.chunk(1320, 90, theme.colors.cream_hi, 14)

	for i, item in ipairs(self.items) do
		local key = item_key(item)
		local buy = Button.new {
			x = 1480,
			y = 312 + (i - 1) * ROW_H,
			w = 260,
			h = 66,
			label = i18n.t "shop.buy",
			color = theme.colors.lime,
			on_click = function()
				local ok, err = Save.spend_coins(item.cost or 0)
				if not ok then
					Common.toast(self, i18n.auto(err))
					return
				end
				Save.add_item(key, item.countPerBuy or 1)
				Common.toast(self, ("%s +%d"):format(item.description or key, item.countPerBuy or 1))
			end,
		}
		self.buttons[#self.buttons + 1] = buy
		self.rows[i] = { item = item, key = key, buy = buy }
	end
	Common.back(self, app, "main_menu")
	self:relayout(app)
end

function M:relayout(app)
	Common.relayout(self, app, #self.rows * 232)
	if not self.portrait then return end
	self.portrait_row = theme.chunk(792, 212, theme.colors.cream, 16)
	for i, row in ipairs(self.rows) do
		row.buy.scroll_item = true
		row.buy:set_bounds(620, 328 + (i - 1) * 232, 204, 112)
	end
end

function M:mouse_scroll(_, y)
	Common.mouse_scroll(self, y)
end

function M:mouse_move(app, x, y)
	Common.mouse_move(self, x, y)
end

function M:mouse_button(app, button, state, x, y)
	Common.mouse_button(self, button, state, x, y)
end

function M:key(app, keycode, state)
	if state == 1 and keycode == 256 then
		app:switch "main_menu"
	end
end

function M:frame(app, t)
	Common.frame(self, app.batch, i18n.t "menu.shop", i18n.t("meta.coins", Save.coins()))
	Common.draw_buttons(self, app.batch, t)
	local c = theme.colors
	if self.portrait then
		Common.begin_list(self, app.batch)
		for i, row in ipairs(self.rows) do
			local y = 272 + (i - 1) * 232
			self.portrait_row:draw(app.batch, 48, y)
			text.draw(app.batch, 4, row.item.description or row.key, 72, y + 16, 724, 52, c.text_ink, "l")
			text.draw(app.batch, 8, i18n.t("meta.coins", row.item.cost or 0) .. " · +" .. (row.item.countPerBuy or 1),
				72, y + 78, 520, 44, c.text_dim, "l")
			text.draw(app.batch, 8, i18n.t("shop.owned", Save.inventory(row.key)), 72, y + 140, 520, 44, c.text_dim, "l")
			row.buy:draw(app.batch, t)
		end
		Common.end_list(self, app.batch)
		if self.toast and self.toast_t > 0 then
			-- 竖版：面板底边在 view_h-190、按钮从 view_h-150 开始，提示只能落在中间的
			-- 绿色带上（不能压住列表末行，也不能压到面板外沿）。
			text.draw(app.batch, 4, self.toast, 48, self.view_h - 190, 804, 40, theme.colors.text_cream)
		end
		Common.update(self, 1 / 60)
		return
	end
	for i, row in ipairs(self.rows) do
		local y = 300 + (i - 1) * ROW_H
		self.row_bg:draw(app.batch, 132, y)
		text.draw(app.batch, 2, row.item.description or row.key, 158, y + 8, 760, 34, c.text_ink, "l")
		text.draw(app.batch, 1, ("%s · %d 金币 · +%d"):format(
			row.key, row.item.cost or 0, row.item.countPerBuy or 1),
			158, y + 46, 900, 28, c.text_dim, "l")
		text.draw(app.batch, 1, i18n.t("shop.owned", Save.inventory(row.key)),
			1080, y + 30, 360, 30, c.text_dim, "r")
	end
	if self.toast and self.toast_t > 0 then
		text.draw(app.batch, 4, self.toast, 0, 930, 1920, 50, c.text_ink)
	end
	Common.update(self, 1 / 60)
end

return M
