-- 中英共用一份带拉丁字形的 CJK 字体：soluna 一个字号只能绑一个字体，
-- 没有逐字回退；英文模式里仍有“简体中文”这类汉字标签，必须保证同一字体覆盖两种文字。
local CJK_FAMILIES = {
	"Noto Sans SC",
	"SimHei",
	"Microsoft YaHei",
	"微软雅黑",
	"PingFang SC",
	"Heiti SC",
	"Yuanti SC",
	"STYuanti-SC-Regular",
	"Source Han Sans SC Regular",
	"Noto Sans CJK SC",
	"Noto Sans SC",
	"WenQuanYi Micro Hei",
	"WenQuanYi Zen Hei",
}

-- 全局常量：设计画布、棋盘几何、字体键、配色
local sun_hud = { x = 24, y = 16, w = 252, h = 104, icon_size = 74 }
sun_hud.icon_x = sun_hud.x + 22 + sun_hud.icon_size / 2
sun_hud.icon_y = sun_hud.y + sun_hud.h / 2
local M = {
	-- 客户端设计画布 1920×1080，view/canvas 负责缩放到窗口
	design = { w = 1920, h = 1080 },
	sun_hud = sun_hud,
	money_hud = { x = 1567, y = 78, w = 326, h = 66 },

	-- 字体：系统字体优先，找不到再用工程内兜底。
	-- zh/en 用同一组 CJK 候选（都含拉丁字形），避免切英文后汉字变方框。
	-- build/fonts/NotoSansSC-Regular.ttf 是 tools/subset_font.py 从完整 Noto 源字体
	-- 裁出来的 runtime 字体（Web 读不到系统字体，走这条）。
	font = {
		families = {
			zh = CJK_FAMILIES,
			en = CJK_FAMILIES,
		},
		fallback = {
			zh = "build/fonts/NotoSansSC-Regular.ttf",
			en = "build/fonts/NotoSansSC-Regular.ttf",
		},
	},

	-- 兼容旧调用点（gen/fonts.lua 的 key 仍然按这个路径生成）
	font_files = {
		body = "build/fonts/NotoSansSC-Regular.ttf",
	},

	-- 战斗实体尺寸：骨骼按「118px 株高」基准标定（枪口偏移等派生量也是这个口径），
	-- 实际绘制高度随格高等比缩放（见 src/view/actors.lua），换场景要一起换算。
	entity = {
		base_cell_h = 120,
		plant_h = 118,
		zombie_h = 190,
	},

	-- 白天草坪：10 列 × 5 行，1400×600，居中
	board = {
		cols = 10,
		rows = 5,
		cw = 140,
		ch = 120,
		x = 260,
		y = 240,
	},

	colors = {
		bg = 0xff0a1a0a,
		text = 0xffffffff,
		dim = 0xb3ffffff,
		panel = 0xd9101820,
		panel_dark = 0xee0b1a10,
		panel_line = 0x88ffd93d,
		accent = 0xffffd93d,
		accent_dim = 0xaa8a6a1f,
		lawn_a = 0xcc4f8a3d,
		lawn_b = 0xcc468039,
		grid = 0x33ffffff,
	},
}

return M
