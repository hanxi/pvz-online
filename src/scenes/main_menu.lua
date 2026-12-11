-- 主菜单：PvZ 2009「草坪台账」封面式版式。
-- 棕色导航带 + 亮绿草坪底；左侧大标题/导语（青柠字 + 棕描边），
-- 右侧奶油卡片里放草坪预览、统计便签和四个按钮；底部石板灰页脚。
local quad = require "soluna.material.quad"
local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local audio = require "src.audio.audio"
local data = require "src.data.index"
local Save = require "src.save"
local i18n = require "src.ui.i18n"

local M = {}

local CARD_X, CARD_Y, CARD_W, CARD_H = 1220, 128, 610, 860

function M:enter(app)
	local c = theme.colors
	self.backdrop = theme.backdrop()
	self.header = theme.header()
	self.footer = theme.footer()
	self.logo = theme.logo(64, 44)
	self.card = theme.card(CARD_X, CARD_Y, CARD_W, CARD_H)
	self.board = theme.board(CARD_X + 40, 224, CARD_W - 80, 296)
	self.note = theme.card(CARD_X + 40, 548, CARD_W - 80, 104, c.peach, theme.RADIUS.card_sm)
	self.kicker_dash = quad.quad(56, 6, c.lime)
	self.rule_hero = theme.rule(110, 540, 980)
	self.rule_card = theme.rule(CARD_X + 40, 202, CARD_W - 80)

	local bw, bh, gap = CARD_W - 80, 62, 12
	local bx = CARD_X + 40
	local by = 682
	self.buttons = {
		Button.new {
			x = bx,
			y = by,
			w = bw,
			h = bh,
			label = i18n.t "menu.start",
			color = c.lime,
			on_click = function()
				audio.play "click"
				app:switch "level_select"
			end,
		},
		Button.new {
			x = bx,
			y = by + (bh + gap),
			w = bw,
			h = bh,
			label = i18n.t "menu.continue",
			color = c.yellow,
			hover = c.yellow_hi,
			on_click = function()
				audio.play "click"
				local last = Save.last_stage()
				if last then
					app:switch("battle", { stage_id = last })
				else
					self.toast = i18n.t "menu.no_record"
				end
			end,
		},
		Button.new {
			x = bx,
			y = by + (bh + gap) * 2,
			w = bw,
			h = bh,
			label = i18n.t "menu.settings",
			color = c.mint,
			hover = c.mint_hi,
			press = c.mint_lo,
			on_click = function()
				audio.play "click"
				app:switch("settings", { return_to = "main_menu" })
			end,
		},
		Button.new {
			x = bx,
			y = by + (bh + gap) * 3,
			w = bw,
			h = bh,
			label = i18n.t "menu.quit",
			color = c.peach,
			hover = c.peach_hi,
			on_click = function()
				require("soluna.app").quit()
			end,
		},
	}

	self.stats = i18n.t("menu.stats",
		data.stage_count(), Save.cleared_count(), data.plant_count(), data.zombie_count())
	self.toast = nil
	audio.music "menu"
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
	if keycode == 256 then -- ESC
		require("soluna.app").quit()
	elseif keycode == 257 or keycode == 32 then -- Enter / Space
		audio.play "click"
		app:switch "level_select"
	elseif keycode == 258 or keycode == 259 then -- Tab 直接进设置切语言
		app:switch("settings", { return_to = "main_menu" })
	end
end

function M:frame(app, t)
	local batch = app.batch
	local c = theme.colors
	self.backdrop.draw(batch)
	self.header.draw(batch)
	self.footer.draw(batch)
	self.logo.draw(batch)

	-- 导航带：左品牌 + 右元信息
	text.draw(batch, 5, i18n.t "app.title", 152, 24, 900, 56, c.text_lime, "l")
	text.draw(batch, 2, i18n.t "app.meta", 1180, 34, 360, 30, c.text_cream, "r")
	text.draw(batch, 5, "No. 01", 1640, 24, 220, 56, c.text_yellow, "r")

	-- 左栏：提示语 + 大标题 + 导语 + 分隔线 + 标语 + 统计
	batch:add(self.kicker_dash, 110, 178)
	text.draw(batch, 2, i18n.t "menu.kicker", 182, 164, 980, 30, nil, "l")
	-- 英文标题字宽固定 0.5em，128px 会超出 1060 换行而压住导语，降一档
	local title_style = i18n.lang() == "en" and 9 or 3
	text.draw(batch, title_style, i18n.t "app.title", 110, 196, 1060, 172, c.text_lime, "l")
	text.draw(batch, 4, i18n.t "app.subtitle", 110, 396, 980, 104, nil, "l")
	self.rule_hero(batch)
	text.draw(batch, 5, i18n.t "menu.keep", 110, 562, 700, 64, nil, "l")
	text.draw(batch, 2, i18n.t "menu.mischief", 566, 588, 524, 30, c.text_dim, "l")

	-- 右栏：草坪预览 + 统计便签 + 菜单按钮
	self.card.draw(batch)
	text.draw(batch, 2, i18n.t "menu.turf", CARD_X + 40, 172, 300, 26, c.text_ink)
	text.draw(batch, 2, "09 × 05", CARD_X + CARD_W - 150, 172, 110, 26, c.text_dim)
	self.rule_card(batch)
	self.board.draw(batch)

	self.note.draw(batch)
	text.draw(batch, 2, self.stats, CARD_X + 64, 566, CARD_W - 128, 40, c.text_ink, "l")
	text.draw(batch, 2, i18n.t "menu.footer", CARD_X + 64, 610, CARD_W - 128, 22, c.text_dim, "l")

	for _, b in ipairs(self.buttons) do
		b:draw(batch, t)
	end

	-- 页脚
	text.draw(batch, 2, i18n.t "menu.footer", 92, self.footer.y + 18, 1200, 30, c.text_cream, "l")
	text.draw(batch, 4, "01 / 01", 1640, self.footer.y + 10, 220, 44, c.text_yellow, "r")

	if self.toast then
		text.draw(batch, 4, self.toast, 110, 710, 980, 60, c.text_ink)
	end
end

return M
