-- 全局常量：设计画布、棋盘几何、字体键、配色
local M = {
	-- 客户端设计画布 1920×1080，view/canvas 负责缩放到窗口
	design = { w = 1920, h = 1080 },

	-- 字体键与构建期注册表（gen/fonts.lua）对应
	font_files = {
		title = "assets/fonts/fzcq.ttf",
		card = "assets/fonts/hanyi.ttf",
		body = "assets/fonts/heiti.ttf",
		num = "assets/fonts/latin.ttf",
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
		accent = 0xffffd93d,
		lawn_a = 0xcc4f8a3d,
		lawn_b = 0xcc468039,
		grid = 0x33ffffff,
	},
}

return M