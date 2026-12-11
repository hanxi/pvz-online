-- 资源等待时的进度提示（Web 边玩边下 / 首屏装包共用）。
--
-- 「草坪台账」口径：亮绿草坪底 + 奶油圆角卡 + 胶囊进度条（青柠填充、棕色文字）。
-- 卡片里同时给「已到 / 总数」与一张小贴士轮播：首屏要等十几秒时有个能看的东西，
-- 而不是一块黑屏或一条干巴巴的进度条。几何在首次绘制时建一次（之后每帧复用）。
-- 调用方：src/app.lua 的 gate 分支（场景挂起期间每帧调用）。
local config = require "src.config"
local text = require "src.ui.text"
local i18n = require "src.ui.i18n"
local theme = require "src.ui.theme"

local M = {}

local PANEL_W, PANEL_H = 920, 392
local PX = (config.design.w - PANEL_W) / 2
local PY = (config.design.h - PANEL_H) / 2
local PAD = 72
local BAR_W, BAR_H = PANEL_W - PAD * 2, 34
local BAR_X, BAR_Y = PX + PAD, PY + 176

-- 贴士每 TIP_SECONDS 换一条；用 os.clock 而不是帧计数，免得低帧率时闪得过快
local TIP_SECONDS = 4.5
local TIPS = { "progress.tip1", "progress.tip2", "progress.tip3", "progress.tip4" }

local ui

local function build()
	local c = theme.colors
	ui = {
		backdrop = theme.backdrop(),
		dash = theme.chunk(56, 8, c.lime, 4),
		panel = theme.card(PX, PY, PANEL_W, PANEL_H, c.cream, theme.RADIUS.panel),
		bar = theme.bar(BAR_W, BAR_H, { track = c.header, fill = c.lime, inset = 5 }),
	}
	return ui
end

local function tip_of(now)
	local idx = math.floor(now / TIP_SECONDS) % #TIPS + 1
	return i18n.t(TIPS[idx])
end

function M.draw(batch, label, done, total, note)
	local c = theme.colors
	local state = ui or build()
	done = math.max(0, math.floor(done or 0))
	total = math.max(1, math.floor(total or 0))
	local ratio = math.min(1, done / total)
	local pct = math.floor(ratio * 100 + 0.5)

	state.backdrop.draw(batch)
	state.panel.draw(batch)
	state.dash:draw(batch, PX + PAD, PY + 44)

	text.draw(batch, 5, i18n.auto(label) or i18n.t "progress.preparing",
		PX + PAD, PY + 58, PANEL_W - PAD * 2, 62, c.text_ink, "l")
	text.draw(batch, 2, note or i18n.t "progress.hint",
		PX + PAD, PY + 126, PANEL_W - PAD * 2, 28, c.text_dim, "l")

	state.bar:draw(batch, BAR_X, BAR_Y, ratio, true)
	text.draw(batch, 2, i18n.t("progress.count", done, total),
		BAR_X, BAR_Y + BAR_H + 12, BAR_W * 0.7, 26, c.text_ink, "l")
	text.draw(batch, 4, ("%d%%"):format(pct),
		BAR_X + BAR_W * 0.5, BAR_Y + BAR_H + 4, BAR_W * 0.5, 34, c.text_ink, "r")

	text.draw(batch, 8, tip_of(os.clock()), PX + PAD, PY + PANEL_H - 70,
		PANEL_W - PAD * 2, 30, c.text_dim, "l")
end

return M
