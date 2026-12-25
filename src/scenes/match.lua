-- 联机页：4 位房间码 + 房间服连接状态机。
--
-- 版式装饰来自 gen/data/menu_match.lua 的矩形（客户端联机菜单的截图裁片），
-- 没有单独美术，按 sprite 类别着色成海洋/沙滩色块。
-- 真正开局由房间服的 start 消息驱动：拿 seed/stage 切到 battle，并把 Match 实例一起带过去。
local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local i18n = require "src.ui.i18n"
local Save = require "src.save"
local Common = require "src.scenes.meta_common"
local Match = require "src.net.match"

local M = { portrait_layout = true }

local CODE_X, CODE_Y, CODE_W, CODE_H = 750, 320, 420, 112
local BTN_X, BTN_Y, BTN_W, BTN_H = 830, 500, 260, 74
local DEFAULT_URL = "ws://127.0.0.1:9600"

local SEA = {
	ocean = 0x442f7fbf,
	water = 0x442f7fbf,
	beach = 0x44e8d08a,
	Squalour = 0x333f8f3a,
}

local function valid_room(s)
	return type(s) == "string" and #s == 4 and s:match("^[A-Z0-9]+$") ~= nil
end

local function accept_char(keycode)
	if keycode >= 65 and keycode <= 90 then
		return string.char(keycode)
	end
	if keycode >= 48 and keycode <= 57 then
		return string.char(keycode)
	end
	return nil
end

function M:enter(app)
	Common.setup(self)
	local saved = Save.get("match_room", "")
	self.room = tostring(saved or ""):upper():gsub("[^A-Z0-9]", ""):sub(1, 4)
	self.url = os.getenv("PVZ_MATCH_WS") or Save.get("match_url") or DEFAULT_URL
	self.phase = "input"
	self.message = i18n.t "match.input"
	self.match = nil
	self.code_bg = theme.chunk(CODE_W, CODE_H, theme.colors.cream_hi, 22)

	-- 装饰：只保留落在内容卡里的矩形，避免压住页眉/页脚。
	self.decos = {}
	local ok, data = pcall(require, "gen.data.menu_match")
	if ok and type(data) == "table" then
		for _, item in ipairs(data.items or {}) do
			local r = item.rect
			if type(r) == "table" and #r >= 4 and r[2] >= 180 and r[2] <= 880 then
				local s = item.scale or { 1, 1 }
				local w = math.max(8, math.floor(r[3] * (s[1] or 1)))
				local h = math.max(8, math.floor(r[4] * (s[2] or 1)))
				-- 房间码/状态/按钮占中央区域，装饰只留在两侧，避免压住文案。
				local central = r[1] < 1400 and r[1] + w > 520 and r[2] < 800 and r[2] + h > 220
				if not central then
					self.decos[#self.decos + 1] = {
						x = r[1], y = r[2],
						shape = theme.chunk(w, h, SEA[item.sprite] or 0x22a8e22f, 12),
					}
				end
			end
		end
	end

	self.connect_btn = Button.new {
		x = BTN_X,
		y = BTN_Y,
		w = BTN_W,
		h = BTN_H,
		label = i18n.t "match.connect",
		color = theme.colors.lime,
		on_click = function()
			if self.match then
				self:disconnect()
			else
				self:connect(app)
			end
		end,
	}
	self.buttons[#self.buttons + 1] = self.connect_btn
	Common.back(self, app, "main_menu")
	self.room_keys = {}
	for ch in ("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"):gmatch(".") do
		local key = Button.new { x = 0, y = 0, w = 112, h = 112, label = ch, style = 5,
			color = theme.colors.mint, on_click = function()
				if not self.match and #self.room < 4 then self.room = self.room .. ch end
			end }
		self.room_keys[#self.room_keys + 1] = key
	end
	self.room_delete = Button.new { x = 0, y = 0, w = 124, h = 112, label = i18n.t "match.delete", style = 4,
		color = theme.colors.mint, on_click = function()
			if not self.match then self.room = self.room:sub(1, math.max(0, #self.room - 1)) end
		end }
	self:relayout(app)
end

function M:relayout(app)
	Common.relayout(self, app, 900)
	if not self.portrait then return end
	self.portrait_code = theme.chunk(660, 112, theme.colors.cream, 16)
	self.connect_btn:set_bounds(48, self.view_h - 286, 804, 112)
	self.room_delete:set_bounds(728, 330, 124, 112)
	for i, b in ipairs(self.room_keys) do b:set_bounds(48 + ((i - 1) % 6) * 136, 552 + ((i - 1) // 6) * 124, 124, 112) end
end

function M:connect(app)
	if self.match then
		return
	end
	if not valid_room(self.room) then
		Common.toast(self, i18n.t "match.input")
		return
	end
	Save.set("match_room", self.room)
	self.phase = "connecting"
	self.message = i18n.t "match.connecting"
	local match, err = Match.new {
		url = self.url,
		room = self.room,
		on_state = function(st)
			if st == "open" and self.phase == "connecting" then
				self.message = i18n.t "match.connecting"
			elseif (st == "closed" or st == "error") and self.phase ~= "started" then
				self.phase = "error"
				self.message = i18n.t("match.error") .. ": " .. tostring(st)
			end
		end,
		on_welcome = function()
			self.phase = "waiting"
			self.message = i18n.t "match.waiting"
		end,
		on_start = function(msg)
			self.phase = "started"
			self.message = i18n.t "match.started"
			app:switch("battle", {
				stage_id = msg.stage,
				seed = msg.seed,
				match = msg,
				match_client = self.match,
				skip_tips = true,
			})
		end,
		on_error = function(reason)
			self.phase = "error"
			self.message = i18n.t("match.error") .. ": " .. tostring(reason)
		end,
		on_peer_left = function()
			self.phase = "error"
			self.message = i18n.t "match.peer_left"
		end,
	}
	if not match then
		self.phase = "error"
		self.message = i18n.t("match.error") .. ": " .. tostring(err)
		return nil, err
	end
	self.match = match
	return match
end

function M:disconnect()
	if self.match then
		self.match:close()
		self.match = nil
	end
	if self.phase ~= "error" then
		self.phase = "input"
	end
	self.message = i18n.t "match.input"
end

function M:leave(app)
	self:disconnect()
end

function M:mouse_move(app, x, y)
	if self.portrait then
		for _, b in ipairs(self.room_keys) do b:mouse_move(x, y) end
		self.room_delete:mouse_move(x, y)
	end
	Common.mouse_move(self, x, y)
end

function M:mouse_button(app, button, state, x, y)
	if self.portrait then
		for _, b in ipairs(self.room_keys) do if b:mouse_button(button, state, x, y) then return end end
		if self.room_delete:mouse_button(button, state, x, y) then return end
	end
	Common.mouse_button(self, button, state, x, y)
end

function M:key(app, keycode, state)
	if state ~= 1 then
		return
	end
	if keycode == 256 then
		if self.match then
			self:disconnect()
		else
			app:switch "main_menu"
		end
		return
	elseif keycode == 259 then -- Backspace
		self.room = self.room:sub(1, math.max(0, #self.room - 1))
		return
	elseif keycode == 257 or keycode == 13 then -- Enter
		self:connect(app)
		return
	end
	local ch = accept_char(keycode)
	if ch and #self.room < 4 then
		self.room = self.room .. ch
	end
end

function M:frame(app, t)
	if self.match then
		self.match:update(1 / 60)
	end
	Common.update(self, 1 / 60)

	Common.frame(self, app.batch, i18n.t "match.title",
		i18n.t("match.server", self.url), function(batch)
			for _, d in ipairs(self.decos) do
				d.shape:draw(batch, d.x, d.y)
			end
		end)
	Common.draw_buttons(self, app.batch, t)

	local c = theme.colors
	self.connect_btn.label = self.match and i18n.t "match.cancel" or i18n.t "match.connect"
	if self.portrait then
		text.draw(app.batch, 5, i18n.t "match.room", 48, 264, 804, 52, c.text_ink, "l")
		self.portrait_code:draw(app.batch, 48, 330)
		for i = 1, 4 do
			local ch = self.room:sub(i, i)
			text.draw(app.batch, 6, ch ~= "" and ch or "-", 48 + (i - 1) * 165, 330, 165, 112, c.text_ink)
		end
		text.draw(app.batch, 4, self.toast or self.message, 48, 466, 804, 72, c.text_ink)
		for _, b in ipairs(self.room_keys) do b:draw(app.batch, t) end
		self.room_delete:draw(app.batch, t)
		self.connect_btn:draw(app.batch, t)
		return
	end

	-- 房间码：4 个格子，已输入的用实底，未输入的留空。
	text.draw(app.batch, 2, i18n.t("match.room"), 0, 258, 1920, 40, c.text_ink)
	self.code_bg:draw(app.batch, CODE_X, CODE_Y)
	for i = 1, 4 do
		local ch = self.room:sub(i, i)
		text.draw(app.batch, 3, ch ~= "" and ch or "-",
			CODE_X + (i - 1) * (CODE_W / 4), CODE_Y + 12, CODE_W / 4, CODE_H - 24,
			ch ~= "" and c.text_ink or c.text_dim)
	end
	text.draw(app.batch, 3, self.message, 0, 630, 1920, 70, c.text_ink)
	text.draw(app.batch, 1, i18n.t "match.hint", 260, 706, 1400, 60, c.text_dim)
	if self.toast and self.toast_t > 0 then
		text.draw(app.batch, 4, self.toast, 0, 930, 1920, 50, c.text_ink)
	end
end

return M
