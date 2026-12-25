-- 成就页：8 条成就的进度与领取奖励。
-- 解锁在战斗结算/花园收获时由 Achievements.refresh 写入；本页只负责展示与发金币。
local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local i18n = require "src.ui.i18n"
local Save = require "src.save"
local Achievements = require "src.data.achievements"
local Common = require "src.scenes.meta_common"

local M = { portrait_layout = true }

local ROW_X, ROW_Y, ROW_W, ROW_H, ROW_GAP = 132, 288, 1656, 64, 6
local BTN_W, BTN_H = 200, 54

local function label_of(item, key)
	if i18n.lang() == "en" and item[key .. "_en"] then
		return item[key .. "_en"]
	end
	return item[key]
end

function M:enter(app)
	Common.setup(self)
	Achievements.refresh()
	self.rows = {}
	self.toast = nil
	self.toast_t = 0
	self.row_bg = theme.chunk(ROW_W, ROW_H, theme.colors.cream_hi, 14)
	self.row_done = theme.chunk(ROW_W, ROW_H, theme.colors.mint_hi, 14)
	-- 进度条在构造时把 100 档填充都生成好，帧里只挑一档，不新建几何。
	self.bar = theme.bar(252, 20, { track = theme.colors.mint_lo, fill = theme.colors.lime })

	for i, item in ipairs(Achievements.list) do
		local y = ROW_Y + (i - 1) * (ROW_H + ROW_GAP)
		local btn = Button.new {
			x = ROW_X + ROW_W - BTN_W - 12,
			y = y + (ROW_H - BTN_H) // 2,
			w = BTN_W,
			h = BTN_H,
			label = i18n.t "achievements.claim",
			color = theme.colors.yellow,
			on_click = function()
				local state = Save.achievement(item.id)
				if not (state and state.unlocked) then
					Common.toast(self, i18n.t "achievements.locked")
					return
				end
				if not Save.claim_achievement(item.id) then
					Common.toast(self, i18n.t "achievements.claimed")
					return
				end
				Save.add_coins(item.reward)
				Common.toast(self, i18n.t("achievements.reward", item.reward))
			end,
		}
		self.buttons[#self.buttons + 1] = btn
		self.rows[#self.rows + 1] = { item = item, y = y, btn = btn }
	end
	Common.back(self, app, "main_menu")
	self:relayout(app)
end

function M:relayout(app)
	Common.relayout(self, app, #self.rows * 268)
	if not self.portrait then return end
	self.portrait_row = theme.chunk(792, 244, theme.colors.cream, 16)
	self.portrait_done = theme.chunk(792, 244, theme.colors.mint, 16)
	self.portrait_bar = theme.bar(480, 22, { track = theme.colors.header, fill = theme.colors.lime })
	for i, row in ipairs(self.rows) do
		row.btn.scroll_item = true
		row.btn:set_bounds(620, 392 + (i - 1) * 268, 204, 112)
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
	Common.frame(self, app.batch, i18n.t("menu.achievements"),
		i18n.t("meta.coins", Save.coins()))
	local c = theme.colors
	if self.portrait then Common.begin_list(self, app.batch) end
	for i, row in ipairs(self.rows) do
		local item = row.item
		local state = Save.achievement(item.id)
		local unlocked = state and state.unlocked
		local claimed = state and state.claimed
		if self.portrait then
			local y = 272 + (i - 1) * 268
			;(unlocked and self.portrait_done or self.portrait_row):draw(app.batch, 48, y)
			text.draw(app.batch, 4, label_of(item, "name"), 72, y + 12, 724, 52, c.text_ink, "l")
			text.draw(app.batch, 8, label_of(item, "desc"), 72, y + 70, 724, 56, c.text_dim, "l")
			local have, need = Achievements.progress(item)
			self.portrait_bar:draw(app.batch, 72, y + 156, need > 0 and math.min(1, have / need) or 1)
			text.draw(app.batch, 8, ("%d / %d · %s"):format(have, need, i18n.t("achievements.coins", item.reward)),
				72, y + 190, 504, 40, c.text_dim, "l")
			row.btn.label = i18n.t(not unlocked and "achievements.locked" or claimed and "achievements.claimed" or "achievements.claim")
			row.btn.active = claimed and true or false
			row.btn:draw(app.batch, t)
			goto next_row
		end
		;(unlocked and self.row_done or self.row_bg):draw(app.batch, ROW_X, row.y)
		text.draw(app.batch, 4, label_of(item, "name"), ROW_X + 20, row.y + 4, 620, 32, c.text_ink, "l")
		text.draw(app.batch, 2, label_of(item, "desc"), ROW_X + 20, row.y + 38, 760, 22, c.text_dim, "l")

		-- 进度条：未解锁也显示做了多少，避免「到底差什么」看不出来。
		local have, need = Achievements.progress(item)
		local ratio = need > 0 and math.min(1, have / need) or 1
		self.bar:draw(app.batch, ROW_X + 820, row.y + 24, ratio, true)
		text.draw(app.batch, 1, ("%d / %d"):format(have, need),
			1220, row.y + 18, 120, 28, c.text_dim, "l")
		text.draw(app.batch, 1, i18n.t("achievements.coins", item.reward),
			1360, row.y + 18, 200, 28, c.text_dim, "l")

		if not unlocked then
			row.btn.label = i18n.t "achievements.locked"
			row.btn.active = false
		elseif claimed then
			row.btn.label = i18n.t "achievements.claimed"
			row.btn.active = true
		else
			row.btn.label = i18n.t "achievements.claim"
			row.btn.active = false
		end
		row.btn:draw(app.batch, t)
		::next_row::
	end
	if self.portrait then Common.end_list(self, app.batch) end
	-- 返回按钮由 Common.back 创建，必须在这里统一绘制；否则只有点击区没有外观。
	Common.draw_buttons(self, app.batch, t)
	Common.update(self, 1 / 60)
	if self.toast and self.toast_t > 0 then
		if self.portrait then
			-- 竖版：面板底边在 view_h-190、按钮从 view_h-150 开始，提示只能落在中间的绿色带上。
			text.draw(app.batch, 4, self.toast, 48, self.view_h - 190, 804, 40, theme.colors.text_cream)
		else
			text.draw(app.batch, 4, self.toast, 0, 930, 1920, 50, c.text_ink)
		end
	end
end

return M
