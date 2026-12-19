-- 诸神：进化 开局选择：难度 / 挑战进程 / 开局植物。
local God = require "src.modes.god"
local Save = require "src.save"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local i18n = require "src.ui.i18n"
local text = require "src.ui.text"
local audio = require "src.audio.audio"
local Common = require "src.scenes.meta_common"

local M = {}

local function plant_label(root)
	local st = God.plant_stat(root)
	return (st and st.name) or root
end

function M:enter(app, params)
	Common.setup(self)
	params = params or {}
	self.hell = params.hell == true
	local sh = Save.shooting()
	self.difficulty = "easy"
	self.process = "god"
	self.starter = "Peashooter"
	self.sh = sh
	self.back_button = Common.back(self, app, "travel")
	local function option_button(x, y, w, h, label, on_click)
		local b = Button.new { x = x, y = y, w = w, h = h, radius = 16, style = 8,
			label = label, color = theme.colors.cream, hover = theme.colors.peach_hi,
			press = theme.colors.peach, on_click = on_click }
		self.buttons[#self.buttons + 1] = b
		return b
	end
	self.diff_buttons = {}
	for i, key in ipairs(God.DIFFICULTY_ORDER) do
		local x = 150 + (i - 1) * 360
		self.diff_buttons[key] = option_button(x, 350, 300, 64, i18n.t("god." .. key), function()
			if not God.difficulty_unlocked(self.sh, key) then
				Common.toast(self, i18n.t "god.need_prev")
				audio.play "error"
				return
			end
			self.difficulty = key
			audio.play "select"
		end)
	end
	self.process_buttons = {}
	if not self.hell then
		for i, key in ipairs(God.PROCESS_ORDER) do
			local x = 150 + ((i - 1) % 5) * 320
			local y = 480
			local proc = God.PROCESS[key]
			self.process_buttons[key] = option_button(x, y, 290, 64, proc.name, function()
				if not God.process_unlocked(self.sh, key) then
					Common.toast(self, key == "endless" and i18n.t "god.endless_need" or i18n.t "god.need_prev")
					audio.play "error"
					return
				end
				self.process = key
				audio.play "select"
			end)
		end
	end
	-- 初始植物：只列出已解锁的基础植物
	self.roots = {}
	for _, root in ipairs(God.roots) do
		if God.plant_unlocked(self.sh, root) then self.roots[#self.roots + 1] = root end
	end
	self.root_buttons = {}
	for i, root in ipairs(self.roots) do
		local col, row = (i - 1) % 5, (i - 1) // 5
		local x, y = 150 + col * 330, 620 + row * 62
		self.root_buttons[#self.root_buttons + 1] = option_button(x, y, 300, 52, plant_label(root), function()
			self.starter = root
			audio.play "select"
		end)
	end
	self.buttons[#self.buttons + 1] = Button.new {
		x = 1480, y = 820, w = 280, h = 72, label = i18n.t "god.start",
		on_click = function()
			audio.play "click"
			app:switch("battle", { god = {
				difficulty = self.difficulty,
				process = self.hell and "god" or self.process,
				starter = self.starter,
				hell = self.hell,
				seed = 20261218,
			} })
		end,
	}
	self.toast = nil
	self.toast_t = 0
	audio.music "menu"
end

function M:mouse_move(app, x, y)
	Common.mouse_move(self, x, y)
end

function M:mouse_button(app, button, state, x, y)
	Common.mouse_button(self, button, state, x, y)
end

function M:key(app, keycode, state)
	if state == 1 and keycode == 256 then app:switch "travel" end
end

function M:frame(app, t)
	local batch = app.batch
	local c = theme.colors
	local sh = Save.shooting()
	self.sh = sh
	Common.frame(self, batch, self.hell and i18n.t "god.hell_map" or i18n.t "god.play",
		i18n.t("god.coins", sh.godCoins or 0))
	Common.draw_buttons(self, batch, t)
	text.draw(batch, 4, i18n.t "god.difficulty", 150, 300, 600, 36, c.text_ink, "l")
	for key, b in pairs(self.diff_buttons) do
		if self.difficulty == key then
			theme.frame(b.x, b.y, b.w, b.h, 0x00000000, 16, { rim = 4, rim_color = 0xff5fbf3a }):draw(batch)
		end
		if not God.difficulty_unlocked(sh, key) then
			text.draw(batch, 1, i18n.t "god.need_prev", b.x, b.y + b.h + 2, b.w, 22, c.text_dim)
		end
	end
	if not self.hell then
		text.draw(batch, 4, i18n.t "god.process", 150, 430, 600, 36, c.text_ink, "l")
		for key, b in pairs(self.process_buttons) do
			if self.process == key then
				theme.frame(b.x, b.y, b.w, b.h, 0x00000000, 16, { rim = 4, rim_color = 0xff5fbf3a }):draw(batch)
			end
		end
	end
	text.draw(batch, 4, i18n.t "god.starter", 150, 570, 600, 36, c.text_ink, "l")
	for i, b in ipairs(self.root_buttons) do
		local root = self.roots[i]
		if self.starter == root then
			theme.frame(b.x, b.y, b.w, b.h, 0x00000000, 16, { rim = 4, rim_color = 0xff5fbf3a }):draw(batch)
		end
	end
	local back = self.back_button
	text.draw(batch, 1, i18n.t("god.unlocked", #self.roots, #God.roots),
		back.x + back.w + 24, back.y + (back.h - 26) // 2, 700, 26, c.text_dim, "l")
	if self.toast and self.toast_t > 0 then
		text.draw(batch, 4, self.toast, 0, 940, 1920, 44, c.text_ink)
	end
	Common.update(self, 1 / 60)
end

return M
