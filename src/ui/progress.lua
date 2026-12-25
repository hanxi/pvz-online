-- 资源等待时的进度提示（Web 边玩边下 / 首屏装包共用）。
--
-- 轻扁平植物风：草坪背景 + 暖米黄圆角卡 + 胶囊进度条（叶绿填充、深墨绿文字），
-- 卡片里同时给「已到 / 总数」与一条小贴士轮播：首屏要等十几秒时有个能看的东西，
-- 而不是一块黑屏或一条干巴巴的进度条。
--
-- 版式跟随**当前画布**（src/core/screen 的 design_w/design_h，由 Canvas:resize 写入）：
-- 横版 920×392 居中，竖版收窄到 828 以内并加高、进度条加粗。不要写死 1920×1080——
-- 竖版设计画布是 900×1600~2160，写死会把整块面板画到画布外，玩家只看到草坪。
-- 几何按画布尺寸缓存，尺寸变了才重建（帧里不 new quad）。
-- 调用方：src/app.lua 的 gate 分支（场景挂起期间每帧调用）。
local screen = require "src.core.screen"
local config = require "src.config"
local text = require "src.ui.text"
local i18n = require "src.ui.i18n"
local theme = require "src.ui.theme"

local M = {}

-- 贴士每 TIP_SECONDS 换一条；用 os.clock 而不是帧计数，免得低帧率时闪得过快
local TIP_SECONDS = 4.5
local TIPS = { "progress.tip1", "progress.tip2", "progress.tip3", "progress.tip4" }

local ui, ui_key

local function layout()
	local dw = screen.design_w or config.design.w
	local dh = screen.design_h or config.design.h
	local portrait = dh > dw
	local w = portrait and math.min(828, dw - 72) or math.min(920, dw - 96)
	local h = portrait and 470 or 392
	local pad = portrait and 56 or 72
	return {
		dw = dw, dh = dh, portrait = portrait,
		x = math.floor((dw - w) / 2), y = math.floor((dh - h) / 2),
		w = w, h = h, pad = pad,
		bar_w = w - pad * 2, bar_h = portrait and 44 or 34,
		bar_y = math.floor((dh - h) / 2) + (portrait and 214 or 176),
	}
end

local function build(L)
	local c = theme.colors
	return {
		L = L,
		backdrop = theme.backdrop(),
		dash = theme.chunk(56, 8, c.lime, 4),
		panel = theme.card(L.x, L.y, L.w, L.h, c.cream, theme.RADIUS.panel),
		bar = theme.bar(L.bar_w, L.bar_h, { track = c.header, fill = c.lime, inset = 5 }),
	}
end

-- 画布尺寸变了才重建：窗口旋转 / 切换显示模式后下一帧就是新尺寸。
local function state()
	local L = layout()
	local key = ("%dx%d"):format(L.dw, L.dh)
	if not ui or ui_key ~= key then
		ui, ui_key = build(L), key
	end
	return ui
end

local function tip_of(now)
	local idx = math.floor(now / TIP_SECONDS) % #TIPS + 1
	return i18n.t(TIPS[idx])
end

function M.draw(batch, label, done, total, note)
	local c = theme.colors
	local s = state()
	local L = s.L
	done = math.max(0, math.floor(done or 0))
	total = math.max(1, math.floor(total or 0))
	local ratio = math.min(1, done / total)
	local pct = math.floor(ratio * 100 + 0.5)
	local left = L.x + L.pad

	s.backdrop.draw(batch)
	s.panel.draw(batch)
	s.dash:draw(batch, left, L.y + 44)

	text.draw(batch, 5, i18n.auto(label) or i18n.t "progress.preparing",
		left, L.y + 58, L.bar_w, 62, c.text_ink, "l")
	text.draw(batch, 2, note or i18n.t "progress.hint",
		left, L.y + 126, L.bar_w, 28, c.text_dim, "l")

	s.bar:draw(batch, left, L.bar_y, ratio, true)
	-- 计数与百分比各占一半、左右对齐：两块文字矩形不重叠，竖版窄屏也不会互相压。
	local half = math.floor(L.bar_w / 2)
	text.draw(batch, 2, i18n.t("progress.count", done, total),
		left, L.bar_y + L.bar_h + 12, half, 26, c.text_ink, "l")
	text.draw(batch, 4, ("%d%%"):format(pct),
		left + half, L.bar_y + L.bar_h + 4, half, 34, c.text_ink, "r")

	text.draw(batch, 8, tip_of(os.clock()), left, L.y + L.h - 70, L.bar_w, 30, c.text_dim, "l")
end

return M
