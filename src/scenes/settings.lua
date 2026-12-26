-- 设置页：语言（中文/English，系统字体随之切换）+ 音乐/音效音量 + 静音。
--
-- 「草坪台账」版式：棕色导航带 + 奶油大卡片；分区标题棕色、分隔线棕色、
-- 语言是青柠/薄荷药丸，音量滑条是薄荷槽 + 青柠填充 + 黄芥末钮。
local quad = require "soluna.material.quad"
local config = require "src.config"
local text = require "src.ui.text"
local Button = require "src.ui.button"
local Link = require "src.ui.link"
local Slider = require "src.ui.slider"
local theme = require "src.ui.theme"
local Touch = require "src.ui.touch"
local audio = require "src.audio.audio"
local Save = require "src.save"
local i18n = require "src.ui.i18n"
local platform = require "src.platform"

-- 场景冒烟测试（无 soluna.font）时 fonts 不存在，设置页只显示占位字体名。
local ok_fonts, fonts = pcall(require, "src.boot.fonts")
if not ok_fonts then
	fonts = nil
end

local M = { portrait_layout = true }

local CARD_X, CARD_Y, CARD_W, CARD_H = 300, 176, 1320, 800
local CARD_PAD = 14
local LABEL_X, LABEL_W = 360, 560
local ROW_H = 56

-- 横版行序：按钮、滑条、链接的命中区都按触达兜底（src/ui/touch.lua）排成等高行，
-- 余量平均分给行距。1280×720 下行高 66 设计像素 = 44 逻辑像素，正好塞满卡片；
-- 比验收视口更小的横版窗口排不下时，行距收到 4 并把卡片撑高（超出画布，属于验收范围外）。
local ROWS = { "sec_lang", "lang", "display", "rule_a", "sec_audio", "music", "sfx", "mute",
	"dave", "rule_b", "links", "save", "hint", "back" }

local function landscape_rows(H)
	local heights = {
		sec_lang = 44, lang = H, display = H, rule_a = 2, sec_audio = 44, music = H, sfx = H,
		mute = H, dave = H, rule_b = 2, links = H, save = H, hint = 26, back = math.max(68, H),
	}
	local total = 0
	for _, key in ipairs(ROWS) do
		total = total + heights[key]
	end
	local gap = (CARD_H - CARD_PAD * 2 - total) / (#ROWS - 1)
	local card_h = CARD_H
	if gap < 4 then
		gap = 4
		card_h = total + gap * (#ROWS - 1) + CARD_PAD * 2
	end
	local pos, y = {}, CARD_Y + CARD_PAD
	for _, key in ipairs(ROWS) do
		pos[key] = y
		y = y + heights[key] + gap
	end
	return pos, card_h
end

local LANGS = {
	{ key = "zh", label = "settings.lang.zh" },
	{ key = "en", label = "settings.lang.en" },
}

-- 竖版正文字号：竖版设计画布只有 900 宽（scale 0.4~0.5），style 2 的 18px 落到屏幕上
-- 只有 7~9 CSS px，中文根本读不清；竖版的小按钮统一用 style 4（28px），与「清除进度」
-- 同档。横版仍然用构造时的 style 2，不动它的观感。
local PORTRAIT_SMALL_STYLE = 4
-- 竖版哪些按钮算「小按钮」（语言 / 显示模式 / 试玩 / 三个开关）
local SMALL_KEYS = { "preview_btn", "mute_btn", "auto_sun_btn", "dave_btn" }

-- 仓库用短名称，Wiki 致谢保留完整地址，方便直接查找资料。
local LINKS = {
	{ label = "settings.link.source", slug = "hanxi/pvz-online",
		url = "https://github.com/hanxi/pvz-online" },
	{ label = "settings.link.engine", slug = "cloudwu/soluna",
		url = "https://github.com/cloudwu/soluna" },
	{ label = "settings.link.wiki", url = "https://wiki.biligame.com/pvzrh" },
}

local function font_info()
	if not fonts then
		return "?", "system"
	end
	local info = fonts.current()
	return info.family or "?", info.source or "system"
end

function M:enter(app, params)
	params = params or {}
	self.return_to = params.return_to or "main_menu"
	self.tab = params.tab
	self.resume_scene = params.resume_scene

	local c = theme.colors
	self.mx, self.my = -1, -1
	self.backdrop = theme.backdrop()
	self.header = theme.header()
	self.footer = theme.footer()
	self.logo = theme.logo(64, 44)
	self.card = theme.card(CARD_X, CARD_Y, CARD_W, CARD_H)
	self.dash_lang = quad.quad(40, 6, c.lime)
	self.dash_audio = quad.quad(40, 6, c.lime)
	self.rule_a = theme.rule(LABEL_X, 392, CARD_W - 120)
	self.rule_b = theme.rule(LABEL_X, 741, CARD_W - 120)

	-- 语言：两个分段药丸，选中态复用 Button 的 hover 底色（青柠）
	self.lang_buttons = {}
	for i, item in ipairs(LANGS) do
		self.lang_buttons[i] = Button.new {
			x = 1000 + (i - 1) * 190,
			y = 282,
			w = 170,
			h = 54,
			label = i18n.t(item.label),
			style = 2,
			color = c.mint_hi,
			hover = c.cream,
			press = c.mint_lo,
			-- 选中语言：青柠底；未选中悬停只是略亮的奶油，不会和选中混淆
			active_color = c.primary,
			active_text = c.text_light,
			on_click = function()
				self:set_language(item.key)
			end,
		}
	end

	self.mode_buttons = {}
	for i, mode in ipairs { "landscape", "portrait" } do
		self.mode_buttons[i] = Button.new {
			x = 1000 + (i - 1) * 190, y = 344, w = 170, h = 44,
			label = i18n.t("settings.display." .. mode), style = 2,
			color = c.mint_hi, active_color = c.primary, active_text = c.text_light,
			on_click = function() app:set_display_mode(mode) end,
		}
	end

	self.preview_btn = Button.new {
		x = 1380, y = 344, w = 200, h = 44, style = 2,
		label = i18n.t "settings.display.preview", color = c.mint,
		on_click = function()
			if self.resume_scene then return end
			app:set_display_mode("portrait")
			app:switch("battle", { portrait_demo = true })
		end,
	}

	-- 音量：滑条 + 左右微调按钮，改动立即落 save.json 并更新 bus 增益
	self.music_slider = Slider.new {
		x = 1000,
		y = 506,
		w = 440,
		value = (audio.get_volume and audio.get_volume "music") or 1.0,
		on_change = function(v)
			if audio.set_volume then
				audio.set_volume("music", v)
			end
		end,
	}
	self.sfx_slider = Slider.new {
		x = 1000,
		y = 596,
		w = 440,
		value = (audio.get_volume and audio.get_volume "sfx") or 1.0,
		on_change = function(v)
			if audio.set_volume then
				audio.set_volume("sfx", v)
			end
		end,
	}
	self.music_minus = Button.new {
		x = 916, y = 484, w = 56, h = 56, label = "−", style = 5,
		on_click = function()
			self.music_slider:set_value(self.music_slider.value - 0.1, true)
			audio.play "click"
		end,
	}
	self.music_plus = Button.new {
		x = 1452, y = 484, w = 56, h = 56, label = "+", style = 5,
		on_click = function()
			self.music_slider:set_value(self.music_slider.value + 0.1, true)
			audio.play "click"
		end,
	}
	self.sfx_minus = Button.new {
		x = 916, y = 574, w = 56, h = 56, label = "−", style = 5,
		on_click = function()
			self.sfx_slider:set_value(self.sfx_slider.value - 0.1, true)
			audio.play "click"
		end,
	}
	self.sfx_plus = Button.new {
		x = 1452, y = 574, w = 56, h = 56, label = "+", style = 5,
		on_click = function()
			self.sfx_slider:set_value(self.sfx_slider.value + 0.1, true)
			audio.play "click"
		end,
	}

	-- 静音与自动拾取阳光同排：左侧静音，右侧自动拾取，不拆新分区。
	self.mute_btn = Button.new {
		x = 1000, y = 638, w = 220, h = 44,
		label = "",
		style = 2,
		color = c.mint_hi,
		hover = c.cream,
		press = c.mint_lo,
		active_color = c.primary,
		active_text = c.text_light,
		on_click = function()
			if audio.set_muted then
				audio.set_muted(not (audio.is_muted and audio.is_muted()))
			end
			audio.play "click"
		end,
	}

	self.auto_sun_btn = Button.new {
		x = 1410, y = 638, w = 190, h = 44,
		label = "",
		style = 2,
		color = c.mint_hi,
		hover = c.cream,
		press = c.mint_lo,
		active_color = c.primary,
		active_text = c.text_light,
		on_click = function()
			Save.set("auto_sun", not Save.get("auto_sun", false))
			audio.play "click"
		end,
	}

	self.dave_btn = Button.new {
		x = 1410, y = 692, w = 190, h = 40,
		label = "", style = 2, color = c.mint_hi, active_color = c.primary, active_text = c.text_light,
		on_click = function()
			Save.set("adventure_dave", not Save.get("adventure_dave", true))
			audio.play "click"
		end,
	}

	-- 存档：清进度保留设置（见 src/save.lua 的 clear_progress）。
	-- 清除是破坏性动作，所以按钮要点两次：第一次只把文案切成「确认清除？」（3 秒有效），
	-- 第二次才真清。清完只有进度变了，语言/音量本来就没动，不用重载字体和音频。
	self.clear_armed_until = nil
	self.cleared_until = nil
	self.now = 0
	self.clear_btn = Button.new {
		x = 1310,
		y = 790,
		w = 250,
		h = 52,
		label = i18n.t "settings.save.clear",
		style = 4,
		color = c.peach,
		hover = c.peach_hi,
		press = c.peach_lo,
		-- 确认态用更深的桃色：色块差异 + 文案变化两重提示，不只靠颜色（见 theme 对比度口径）
		active_color = c.peach_lo,
		on_click = function()
			audio.play "click"
			local t = self.now or 0
			if self.clear_armed_until and t < self.clear_armed_until then
				Save.clear_progress()
				self.clear_armed_until = nil
				self.cleared_until = t + 1.5
				return
			end
			self.clear_armed_until = t + 3
		end,
	}

	-- 外链：文字链接而不是按钮——链接只是一句话，套上药丸底既重又长（见 src/ui/link.lua）
	self.links = {}
	for i, item in ipairs(LINKS) do
		self.links[i] = Link.new {
			-- 前两项保留仓库短名称的间距，末项给完整地址留出更宽的位置。
			x = 590 + (i - 1) * 292,
			y = 756,
			w = item.slug and 265 or 415,
			text = "",
			on_click = function()
				audio.play "click"
				platform.open_url(item.url)
			end,
		}
	end
	platform.set_cursor(nil)

	-- 返回与退出并排：两个按钮合计 840，在卡片里居中（300..1620）
	self.back_btn = Button.new {
		x = 540,
		y = 886,
		w = 400,
		h = 68,
		label = i18n.t "settings.back",
		style = 4,
		color = c.lime,
		on_click = function()
			self:back(app)
		end,
	}

	-- 退出游戏：native 直接关窗口；Web 由站点壳尝试关标签页（见 src/platform.lua）
	self.quit_btn = Button.new {
		x = 980,
		y = 886,
		w = 400,
		h = 68,
		label = i18n.t "settings.quit",
		style = 4,
		color = c.peach,
		hover = c.peach_hi,
		on_click = function()
			-- 两端差异都收在 src/platform.lua：native 关窗口；Web 停 BGM 后交给站点壳
			platform.quit()
		end,
	}

	-- 跨服务调用会让出（ltask.call）：放在 enter 末尾，保证字段都建好再让出
	-- （见 src/app.lua 的 run_enter）。
	self:relayout(app)
	if not self.resume_scene then audio.music "menu" end
end

function M:relayout(app)
	self.portrait = app.portrait == true
	self.backdrop = theme.backdrop()
	self.footer = theme.footer()
	local controls = { self.music_minus, self.music_plus, self.sfx_minus, self.sfx_plus,
		self.mute_btn, self.auto_sun_btn, self.dave_btn, self.clear_btn, self.back_btn, self.quit_btn, self.preview_btn }
	for _, b in ipairs(self.lang_buttons) do controls[#controls + 1] = b end
	for _, b in ipairs(self.mode_buttons) do controls[#controls + 1] = b end
	for _, b in ipairs(controls) do
		b.landscape = b.landscape or { b.x, b.y, b.w, b.h }
		-- set_bounds 在尺寸变了时会用 opts 重建并盖掉 style，所以先把横版字号记下来
		b.landscape_style = b.landscape_style or b.style
		if not self.portrait then b:set_bounds(table.unpack(b.landscape)) end
	end
	-- 小按钮的字号跟着版式走：横版回构造时的 style，竖版换成大的那个。
	-- 必须在 set_bounds 之后设，否则会被重建盖回去。
	local function each_small(fn)
		for _, key in ipairs(SMALL_KEYS) do fn(self[key]) end
		for _, b in ipairs(self.lang_buttons) do fn(b) end
		for _, b in ipairs(self.mode_buttons) do fn(b) end
	end
	for _, link in ipairs(self.links) do
		link.landscape = link.landscape or { link.x, link.y, link.fallback_w }
		link:set_bounds(table.unpack(link.landscape))
	end
	if not self.portrait then
		-- 横版：行高跟触达兜底走（1280×720 → 66 设计像素 = 44 逻辑像素）
		local H = math.max(44, Touch.min)
		local L, card_h = landscape_rows(H)
		local side = math.max(56, H)
		self.L, self.LH = L, H
		self.card = theme.card(CARD_X, CARD_Y, CARD_W, card_h)
		self.rule_a = theme.rule(LABEL_X, L.rule_a, CARD_W - 120)
		self.rule_b = theme.rule(LABEL_X, L.rule_b, CARD_W - 120)
		for i, b in ipairs(self.lang_buttons) do b:set_bounds(1000 + (i - 1) * 190, L.lang, 170, H) end
		for i, b in ipairs(self.mode_buttons) do b:set_bounds(1000 + (i - 1) * 190, L.display, 170, H) end
		self.preview_btn:set_bounds(1380, L.display, 200, H)
		self.music_minus:set_bounds(1000 - 12 - side, L.music, side, H)
		self.music_plus:set_bounds(1440 + 12, L.music, side, H)
		self.sfx_minus:set_bounds(1000 - 12 - side, L.sfx, side, H)
		self.sfx_plus:set_bounds(1440 + 12, L.sfx, side, H)
		self.music_slider:set_bounds(1000, L.music + (H - 18) / 2, 440, false)
		self.sfx_slider:set_bounds(1000, L.sfx + (H - 18) / 2, 440, false)
		self.mute_btn:set_bounds(1000, L.mute, 220, H)
		self.auto_sun_btn:set_bounds(1410, L.mute, 190, H)
		self.dave_btn:set_bounds(1410, L.dave, 190, H)
		self.clear_btn:set_bounds(1310, L.save, 250, H)
		local bh = math.max(68, H)
		self.back_btn:set_bounds(540, L.back, 400, bh)
		self.quit_btn:set_bounds(980, L.back, 400, bh)
		for i, link in ipairs(self.links) do
			-- 链接命中区（高亮条）以文字为中心上下长到 H，行顶对齐
			link:set_bounds(590 + (i - 1) * 292, L.links + 4 + (H - 34) / 2, i < 3 and 265 or 415)
		end
		each_small(function(b) b.style = b.landscape_style end)
		return
	end
	local h = app.canvas.dh
	-- 竖版：卡片只包住内容（链接行的触达区底边 + 内边距），高屏不再在卡片里留一大片
	-- 空白。链接的命中区按触达兜底会上下长到 Touch.min（src/ui/link.lua 的 hit_rect，
	-- 竖版封顶 120），卡片底边与返回/退出按钮都要让开它，否则高亮条会溢出卡片、点链接
	-- 会误触到按钮。
	local LINK_Y = 1300
	local LINK_HIT_BOTTOM = LINK_Y + 73   -- 命中区高 120、顶边 y - 47 时的底边
	local card_h = LINK_HIT_BOTTOM + 24 - 164
	self.card = theme.card(36, 164, 828, card_h)
	for i, b in ipairs(self.lang_buttons) do b:set_bounds(60 + (i - 1) * 404, 260, 376, 112) end
	for i, b in ipairs(self.mode_buttons) do b:set_bounds(60 + (i - 1) * 276, 456, 248, 112) end
	self.preview_btn:set_bounds(612, 456, 228, 112)
	self.music_minus:set_bounds(60, 636, 112, 112)
	self.music_plus:set_bounds(732, 636, 112, 112)
	self.sfx_minus:set_bounds(60, 816, 112, 112)
	self.sfx_plus:set_bounds(732, 816, 112, 112)
	self.music_slider:set_bounds(190, 680, 514, true)
	self.sfx_slider:set_bounds(190, 860, 514, true)
	self.mute_btn:set_bounds(60, 976, 376, 112)
	self.auto_sun_btn:set_bounds(464, 976, 376, 112)
	self.dave_btn:set_bounds(60, 1136, 376, 112)
	self.clear_btn:set_bounds(464, 1136, 376, 112)
	-- 返回/退出贴页脚上方（页脚带高 64：按钮底边最多到 h - 88，离页脚顶边留 24），
	-- 但不能钻进链接的命中区。上面几行的行距就是按「最矮的竖版设计高 1600
	--（360×640 这类窗口）也刚好排得下」收紧的：链接命中区底 1373 + 24 + 120 = 1517，
	-- 离页脚顶 1536 只差 19；再压就轮到按钮盖页脚了。
	local foot_y = math.max(164 + card_h + 24, h - 200)
	self.back_btn:set_bounds(60, foot_y, 376, 112)
	self.quit_btn:set_bounds(464, foot_y, 376, 112)
	for i, link in ipairs(self.links) do link:set_bounds(60 + (i - 1) * 268, LINK_Y, 240) end
	each_small(function(b) b.style = PORTRAIT_SMALL_STYLE end)
end

function M:set_language(lang)
	if i18n.lang() == lang then
		return
	end
	i18n.set_lang(lang)
	if fonts then
		local loaded = fonts.load(lang)
		text.init(loaded.cobj, loaded.ids)
	end
	text.clear()
	audio.play "click"
end

function M:back(app)
	audio.play "click"
	platform.set_cursor(nil)
	local params
	if self.return_to == "level_select" then
		params = { tab = self.tab }
	end
	if self.resume_scene then
		app:pop()
	else
		app:switch(self.return_to, params)
	end
end

function M:mouse_move(app, x, y)
	self.mx, self.my = x, y
	for _, b in ipairs(self.lang_buttons) do
		b:mouse_move(x, y)
	end
	for _, b in ipairs(self.mode_buttons) do b:mouse_move(x, y) end
	if not self.resume_scene then self.preview_btn:mouse_move(x, y) end
	self.music_minus:mouse_move(x, y)
	self.music_plus:mouse_move(x, y)
	self.sfx_minus:mouse_move(x, y)
	self.sfx_plus:mouse_move(x, y)
	self.mute_btn:mouse_move(x, y)
	self.auto_sun_btn:mouse_move(x, y)
	self.dave_btn:mouse_move(x, y)
	self.clear_btn:mouse_move(x, y)
	self.back_btn:mouse_move(x, y)
	self.quit_btn:mouse_move(x, y)
	local on_link = false
	for _, link in ipairs(self.links) do
		link:mouse_move(x, y)
		on_link = on_link or link.hover
	end
	-- 手型光标只在可点文字上出（按钮自己不换光标，见 src/platform.lua）
	platform.set_cursor(on_link and "pointing_hand" or nil)
	self.music_slider:mouse_move(x, y)
	self.sfx_slider:mouse_move(x, y)
end

function M:mouse_button(app, button, state, x, y)
	self.mx, self.my = x, y
	-- 滑条先吃：拖动中松手落在按钮上也应该结束拖动，而不是误触按钮
	if self.music_slider:mouse_button(button, state, x, y) then
		return
	end
	if self.sfx_slider:mouse_button(button, state, x, y) then
		return
	end
	for _, b in ipairs(self.lang_buttons) do
		if b:mouse_button(button, state, x, y) then
			return
		end
	end
	for _, b in ipairs(self.mode_buttons) do
		if b:mouse_button(button, state, x, y) then return end
	end
	if not self.resume_scene and self.preview_btn:mouse_button(button, state, x, y) then return end
	for _, b in ipairs({
		self.music_minus, self.music_plus, self.sfx_minus, self.sfx_plus,
		self.mute_btn, self.auto_sun_btn, self.dave_btn, self.clear_btn, self.back_btn, self.quit_btn,
	}) do
		if b:mouse_button(button, state, x, y) then
			return
		end
	end
	for _, link in ipairs(self.links) do
		if link:mouse_button(button, state, x, y) then
			return
		end
	end
end

function M:key(app, keycode, state)
	if state ~= 1 then
		return
	end
	if keycode == 256 then -- ESC
		self:back(app)
	elseif keycode == 263 or keycode == 262 then
		app:set_display_mode(keycode == 263 and "landscape" or "portrait")
	elseif keycode == 80 and not self.resume_scene then
		self.preview_btn.on_click()
	elseif keycode == 258 or keycode == 259 then -- Tab 在两种语言间切换
		self:set_language(i18n.lang() == "zh" and "en" or "zh")
	end
end

function M:frame(app, t)
	self.now = t or self.now or 0
	local batch = app.batch
	local c = theme.colors

	self.backdrop.draw(batch)
	self.header.draw(batch)
	self.footer.draw(batch)
	self.logo.draw(batch)
	if self.portrait then
		self:draw_portrait(app, t)
		return
	end
	text.draw(batch, 5, i18n.t "settings.title", 152, 24, 800, 56, c.text_lime, "l")

	self.card.draw(batch)
	-- 横版行位置由 relayout 按触达兜底算出（见 landscape_rows）
	local L, H = self.L, self.LH or 44

	-- 语言与字体
	batch:add(self.dash_lang, LABEL_X, L.sec_lang)
	text.draw(batch, 5, i18n.t "settings.section.language", LABEL_X, L.sec_lang + 4, 620, 40, c.text_ink, "l")
	local lang = i18n.lang()
	for i, b in ipairs(self.lang_buttons) do
		local item = LANGS[i]
		b.label = i18n.t(item.label)
		b.active = (lang == item.key)
		b:draw(batch, t)
	end
	text.draw(batch, 1, i18n.t "settings.display", LABEL_X, L.display, LABEL_W, H, c.text_ink, "l")
	for i, b in ipairs(self.mode_buttons) do
		local mode = i == 1 and "landscape" or "portrait"
		b.label = i18n.t("settings.display." .. mode)
		b.active = Save.display_mode() == mode
		b:draw(batch, t)
	end
	if not self.resume_scene then self.preview_btn:draw(batch, t) end
	self.rule_a(batch)

	-- 音频
	batch:add(self.dash_audio, LABEL_X, L.sec_audio)
	text.draw(batch, 5, i18n.t "settings.section.audio", LABEL_X, L.sec_audio + 4, 620, 40, c.text_ink, "l")
	text.draw(batch, 1, i18n.t "settings.music", LABEL_X, L.music, LABEL_W, H, c.text_ink, "l")
	text.draw(batch, 1, i18n.t "settings.sfx", LABEL_X, L.sfx, LABEL_W, H, c.text_ink, "l")
	self.music_slider:draw(batch)
	self.sfx_slider:draw(batch)
	text.draw(batch, 1, i18n.t("settings.volume", math.floor(self.music_slider.value * 100 + 0.5)),
		1520, L.music, 80, H, c.text_ink, "l")
	text.draw(batch, 1, i18n.t("settings.volume", math.floor(self.sfx_slider.value * 100 + 0.5)),
		1520, L.sfx, 80, H, c.text_ink, "l")

	-- 静音
	text.draw(batch, 1, i18n.t "settings.mute", LABEL_X, L.mute, LABEL_W, H, c.text_ink, "l")
	local muted = audio.is_muted and audio.is_muted()
	self.mute_btn.label = i18n.t(muted and "settings.on" or "settings.off")
	self.mute_btn.active = muted
	self.mute_btn:draw(batch, t)

	-- 开启后 World.tick 收走可点选的阳光。冒险阳光由关卡规则在飞行后自动入账。
	text.draw(batch, 1, i18n.t "settings.auto_sun", 1240, L.mute, 170, H, c.text_ink, "l")
	local auto_sun = Save.get("auto_sun", false) and true or false
	self.auto_sun_btn.label = i18n.t(auto_sun and "settings.on" or "settings.off")
	self.auto_sun_btn.active = auto_sun
	self.auto_sun_btn:draw(batch, t)
	text.draw(batch, 1, i18n.t "settings.adventure_dave", LABEL_X, L.dave, LABEL_W, H, c.text_ink, "l")
	local dave = Save.get("adventure_dave", true)
	self.dave_btn.label = i18n.t(dave and "settings.on" or "settings.off")
	self.dave_btn.active = dave
	self.dave_btn:draw(batch, t)
	self.music_minus:draw(batch, t)
	self.music_plus:draw(batch, t)
	self.sfx_minus:draw(batch, t)
	self.sfx_plus:draw(batch, t)
	self.rule_b(batch)

	-- 点击在系统浏览器里打开（见 src/platform.lua）。
	text.draw(batch, 1, i18n.t "settings.section.links", LABEL_X, L.links, 220, H, c.text_ink, "l")
	for i, link in ipairs(self.links) do
		local item = LINKS[i]
		link.text_display = i18n.t(item.label, item.slug or item.url)
		link:draw(batch)
	end

	-- 存档：清进度保留设置。确认态有时限（见 enter 的 on_click），过时自动退回。
	local now = self.now
	local armed = self.clear_armed_until and now < self.clear_armed_until or false
	if self.clear_armed_until and not armed then
		self.clear_armed_until = nil
	end
	local cleared = self.cleared_until and now < self.cleared_until or false
	if self.cleared_until and not cleared then
		self.cleared_until = nil
	end
	text.draw(batch, 1, i18n.t "settings.save", LABEL_X, L.save, LABEL_W, H, c.text_ink, "l")
	text.draw(batch, 8, i18n.t "settings.save.desc", 940, L.save, 350, H, c.text_dim, "l")
	self.clear_btn.label = armed and i18n.t "settings.save.confirm"
		or (cleared and i18n.t "settings.save.done" or i18n.t "settings.save.clear")
	self.clear_btn.active = armed
	self.clear_btn:draw(batch, t)

	text.draw(batch, 2, i18n.t "settings.hint", LABEL_X, L.hint, CARD_W - 120, 26, c.text_dim, "l")
	self.back_btn.label = i18n.t "settings.back"
	self.back_btn:draw(batch, t)
	self.quit_btn.label = i18n.t "settings.quit"
	self.quit_btn:draw(batch, t)

	-- 页脚
	text.draw(batch, 2, i18n.t "menu.footer", 92, self.footer.y + 18, 1200, 30, c.text_cream, "l")
end

function M:draw_portrait(app, t)
	local batch, c = app.batch, theme.colors
	text.draw(batch, 5, i18n.t "settings.title", 152, 24, 680, 56, c.text_lime, "l")
	self.card.draw(batch)
	text.draw(batch, 5, i18n.t "settings.section.language", 60, 194, 780, 52, c.text_ink, "l")
	text.draw(batch, 5, i18n.t "settings.display", 60, 390, 780, 52, c.text_ink, "l")
	for i, b in ipairs(self.lang_buttons) do
		b.label, b.active = i18n.t(LANGS[i].label), i18n.lang() == LANGS[i].key
		b:draw(batch, t)
	end
	for i, b in ipairs(self.mode_buttons) do
		local mode = i == 1 and "landscape" or "portrait"
		b.label, b.active = i18n.t("settings.display." .. mode), Save.display_mode() == mode
		b:draw(batch, t)
	end
	if not self.resume_scene then self.preview_btn:draw(batch, t) end
	for _, pair in ipairs { { "music", self.music_slider, 586 }, { "sfx", self.sfx_slider, 766 } } do
		text.draw(batch, 4, i18n.t("settings." .. pair[1]), 60, pair[3], 500, 48, c.text_ink, "l")
		text.draw(batch, 4, i18n.t("settings.volume", math.floor(pair[2].value * 100 + 0.5)),
			620, pair[3], 220, 48, c.text_dim, "r")
		pair[2]:draw(batch)
	end
	for _, b in ipairs { self.music_minus, self.music_plus, self.sfx_minus, self.sfx_plus } do b:draw(batch, t) end
	local muted = audio.is_muted and audio.is_muted()
	self.mute_btn.label = i18n.t "settings.mute" .. "\n" .. i18n.t(muted and "settings.on" or "settings.off")
	self.mute_btn.active = muted
	local auto = Save.get("auto_sun", false)
	self.auto_sun_btn.label = i18n.t "settings.auto_sun" .. "\n" .. i18n.t(auto and "settings.on" or "settings.off")
	self.auto_sun_btn.active = auto
	local dave = Save.get("adventure_dave", true)
	self.dave_btn.label = i18n.t "settings.adventure_dave" .. "\n" .. i18n.t(dave and "settings.on" or "settings.off")
	self.dave_btn.active = dave
	local armed = self.clear_armed_until and self.now < self.clear_armed_until
	local cleared = self.cleared_until and self.now < self.cleared_until
	self.clear_btn.label = i18n.t(armed and "settings.save.confirm" or cleared and "settings.save.done" or "settings.save.clear")
	self.clear_btn.active = armed
	for _, b in ipairs { self.mute_btn, self.auto_sun_btn, self.dave_btn, self.clear_btn, self.back_btn, self.quit_btn } do
		b:draw(batch, t)
	end
	for i, link in ipairs(self.links) do
		link.text_display = i18n.t(LINKS[i].label, "")
		link:draw(batch)
	end
	-- 页脚文字：横版写在页脚带上，竖版不写就只剩一条孤零零的青柠短杠
	text.draw(batch, 2, i18n.t "menu.footer", 92, self.footer.y + 18, 736, 30, c.text_cream, "l")
end

return M
