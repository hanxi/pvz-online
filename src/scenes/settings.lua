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
local audio = require "src.audio.audio"
local Save = require "src.save"
local i18n = require "src.ui.i18n"
local platform = require "src.platform"

-- 场景冒烟测试（无 soluna.font）时 fonts 不存在，设置页只显示占位字体名。
local ok_fonts, fonts = pcall(require, "src.boot.fonts")
if not ok_fonts then
	fonts = nil
end

local M = {}

local CARD_X, CARD_Y, CARD_W, CARD_H = 300, 176, 1320, 800
local LABEL_X, LABEL_W = 360, 560
local ROW_H = 56

local LANGS = {
	{ key = "zh", label = "settings.lang.zh" },
	{ key = "en", label = "settings.lang.en" },
}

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
	self.page = params.page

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
			active_color = c.lime,
			active_text = c.text_ink,
			on_click = function()
				self:set_language(item.key)
			end,
		}
	end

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
		active_color = c.lime,
		active_text = c.text_ink,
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
		active_color = c.lime,
		active_text = c.text_ink,
		on_click = function()
			Save.set("auto_sun", not Save.get("auto_sun", false))
			audio.play "click"
		end,
	}

	self.dave_btn = Button.new {
		x = 1410, y = 692, w = 190, h = 40,
		label = "", style = 2, color = c.mint_hi, active_color = c.lime,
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
	audio.music "menu"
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
		params = { tab = self.tab, page = self.page }
	end
	app:switch(self.return_to, params)
end

function M:mouse_move(app, x, y)
	self.mx, self.my = x, y
	for _, b in ipairs(self.lang_buttons) do
		b:mouse_move(x, y)
	end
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
	text.draw(batch, 5, i18n.t "settings.title", 152, 24, 800, 56, c.text_lime, "l")
	text.draw(batch, 2, i18n.t "app.meta", 1180, 34, 360, 30, c.text_cream, "r")

	self.card.draw(batch)

	-- 语言与字体
	batch:add(self.dash_lang, LABEL_X, 206)
	text.draw(batch, 5, i18n.t "settings.section.language", LABEL_X, 218, 620, 52, c.text_ink, "l")
	local lang = i18n.lang()
	for i, item in ipairs(self.lang_buttons) do
		local b = self.lang_buttons[i]
		b.label = i18n.t(item.label)
		b.active = (lang == item.key)
		b:draw(batch, t)
	end
	local family, source = font_info()
	local source_label = source == "system" and i18n.t "settings.font_system" or i18n.t "settings.font_bundled"
	text.draw(batch, 2, i18n.t("settings.font", family) .. " (" .. source_label .. ")",
		LABEL_X, 348, 920, 26, c.text_dim, "l")
	self.rule_a(batch)

	-- 音频
	batch:add(self.dash_audio, LABEL_X, 412)
	text.draw(batch, 5, i18n.t "settings.section.audio", LABEL_X, 424, 620, 52, c.text_ink, "l")
	text.draw(batch, 1, i18n.t "settings.music", LABEL_X, 488, LABEL_W, ROW_H, c.text_ink, "l")
	text.draw(batch, 1, i18n.t "settings.sfx", LABEL_X, 578, LABEL_W, ROW_H, c.text_ink, "l")
	self.music_slider:draw(batch)
	self.sfx_slider:draw(batch)
	text.draw(batch, 1, i18n.t("settings.volume", math.floor(self.music_slider.value * 100 + 0.5)),
		1520, 488, 80, ROW_H, c.text_ink, "l")
	text.draw(batch, 1, i18n.t("settings.volume", math.floor(self.sfx_slider.value * 100 + 0.5)),
		1520, 578, 80, ROW_H, c.text_ink, "l")

	-- 静音
	text.draw(batch, 1, i18n.t "settings.mute", LABEL_X, 632, LABEL_W, ROW_H, c.text_ink, "l")
	local muted = audio.is_muted and audio.is_muted()
	self.mute_btn.label = i18n.t(muted and "settings.on" or "settings.off")
	self.mute_btn.active = muted
	self.mute_btn:draw(batch, t)

	-- 自动拾取阳光：默认关（与原版手动点击一致），开启后 World.tick 收走场上阳光
	text.draw(batch, 1, i18n.t "settings.auto_sun", 1240, 632, 170, ROW_H, c.text_ink, "l")
	local auto_sun = Save.get("auto_sun", false) and true or false
	self.auto_sun_btn.label = i18n.t(auto_sun and "settings.on" or "settings.off")
	self.auto_sun_btn.active = auto_sun
	self.auto_sun_btn:draw(batch, t)
	text.draw(batch, 1, i18n.t "settings.adventure_dave", LABEL_X, 686, LABEL_W, 52, c.text_ink, "l")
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
	text.draw(batch, 1, i18n.t "settings.section.links", LABEL_X, 752, 220, 48, c.text_ink, "l")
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
	text.draw(batch, 1, i18n.t "settings.save", LABEL_X, 792, LABEL_W, 52, c.text_ink, "l")
	text.draw(batch, 8, i18n.t "settings.save.desc", 940, 798, 350, 40, c.text_dim, "l")
	self.clear_btn.label = armed and i18n.t "settings.save.confirm"
		or (cleared and i18n.t "settings.save.done" or i18n.t "settings.save.clear")
	self.clear_btn.active = armed
	self.clear_btn:draw(batch, t)

	text.draw(batch, 2, i18n.t "settings.hint", LABEL_X, 852, CARD_W - 120, 26, c.text_dim, "l")
	self.back_btn.label = i18n.t "settings.back"
	self.back_btn:draw(batch, t)
	self.quit_btn.label = i18n.t "settings.quit"
	self.quit_btn:draw(batch, t)

	-- 页脚
	text.draw(batch, 2, i18n.t "menu.footer", 92, self.footer.y + 18, 1200, 30, c.text_cream, "l")
	text.draw(batch, 2, i18n.t "app.meta", 1640, self.footer.y + 20, 220, 28, c.text_cream, "r")
end

return M
