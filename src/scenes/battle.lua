-- 战斗场景：World（纯逻辑）+ Actors（骨骼）+ HUD 的编排层。
-- 输入：点卡片选植物，点草坪种植，点阳光收集，ESC/按钮暂停，R 重开。
local quad = require "soluna.material.quad"
local config = require "src.config"
local text = require "src.ui.text"
local sprites = require "src.view.sprites"
local audio = require "src.audio.audio"
local Scenes = require "src.core.scenes"
local World = require "src.battle.world"
local Rules = require "src.battle.rules"
local Build = require "src.modes.build"
local Host = require "src.battle.host"
local Catalog = require "src.data.catalog"
local Save = require "src.save"
local Button = require "src.ui.button"
local Day = require "src.modes.day"
local Actors = require "src.view.actors"
local Hud = require "src.ui.hud"
local perf = require "src.core.perf"

local M = {}

local HOVER_OK = 0x33ffe066
local HOVER_BAD = 0x55ff4444

-- 场景美术（客户端 1400×600 贴片）等比 1.8 放大后，把美术里的锚点对到网格左上角。
-- 与网页版 src/render/scenes.ts 同一套实测值（APK 1920×1080 帧归一化互相关 1.8 最优）。
local ART_SCALE = 1.8
local ART_ANCHOR = {
	day = { x = 223, y = 86.3 },
	night = { x = 223, y = 86.3 },
	fog = { x = 223, y = 86.3 },
	pool = { x = 223, y = 121.9 },
	roof = { x = 267, y = 62.7 },
}

-- 验收用自动打法（PVZ_AUTOPLAY=1）：不写死卡组与坐标，按「当前卡池 + 空地」贪心挑。
-- 优先级：产阳光 > 射手 > 肉盾 > 其余；产阳光的够了就先把输出补上。
-- 传送带关从带上取，我是僵尸关反过来放僵尸。这样 `make autotest --stage N` 对任意关卡都有意义。
local AP_ROLE_RANK = { producer = 1, shooter = 2, wall = 3, platform = 4, instant = 5, support = 6 }
local AP_PRODUCER_CAP = 4

-- 当前可用的卡：传送带看带上，普通关看卡池
local function ap_cards(world)
	local cards = {}
	if world.conveyor then
		for _, kind in ipairs(world.conveyor.items or {}) do
			cards[kind] = true
		end
	else
		for _, kind in ipairs(world.level.deck or {}) do
			cards[kind] = true
		end
	end
	local listed = {}
	for kind in pairs(cards) do
		local def = Rules.plants[kind]
		if def then
			listed[#listed + 1] = { kind = kind, rank = AP_ROLE_RANK[def.archetype] or 9 }
		end
	end
	return listed
end

local function ap_producers(world)
	local n = 0
	for _, p in ipairs(world.plants) do
		local def = Rules.plants[p.kind]
		if def and def.archetype == "producer" then
			n = n + 1
		end
	end
	return n
end

function M:enter(app, params)
	-- 关卡来源：调用方传 stage_id（选关页）或 PVZ_STAGE 环境变量（调试/验收）
	self.stage_id = (params and params.stage_id) or tonumber(os.getenv("PVZ_STAGE") or "") or nil
	if self.stage_id then
		local level, err = Build.plan(self.stage_id)
		if not level then
			print("[BATTLE] 关卡构建失败: " .. tostring(err))
			self.stage_id = nil
		end
		self.level = level
	end
	self.level = self.level or Day.level_1_1()
	self.board = self.level.board or require("src.core.board").legacy()
	self.scene = Scenes.get(self.level.sceneKey)
	self.world = World.new(self.level)
	local board = self.board

	-- 输入统一走 Host：单机是 loopback（slots=1 delay=0），与直调 World 等价；
	-- PVZ_LEGACY_BATTLE=1 时退回旧路径（排查回归用）。
	self.legacy = os.getenv("PVZ_LEGACY_BATTLE") ~= nil
	if not self.legacy then
		self.host = Host.new(self.world, { slots = 1, delay = 0, dt = 1 / 60 })
	end

	-- 压测入口（PVZ_BENCH_SPAWN=N）：右侧铺 N 个普僵，供 tools/bench.py 取样
	local bench_n = tonumber(os.getenv("PVZ_BENCH_SPAWN") or "")
	if bench_n and bench_n > 0 then
		for i = 1, bench_n do
			local row = (i - 1) % board.rows + 1
			local z = self.world:spawn_zombie("NormalZombie", row)
			if z then
				z.x = board.right + 40 + math.floor((i - 1) / board.rows) * 24
			end
		end
	end
	self.actors = Actors.new({ cell_h = board.ch })
	self.hud = Hud.new(self.level)
	self.selected = nil
	self.paused = false
	self.mx, self.my = config.design.w / 2, config.design.h / 2
	self.toast = nil
	self.toast_t = 0
	self.dt = 1 / 60
	self.autoplay = os.getenv("PVZ_AUTOPLAY") ~= nil
	self.ap_timer = 1
	self.dbg = os.getenv("PVZ_DEBUG") ~= nil
	self.time_scale = math.max(1, math.min(8, tonumber(os.getenv("PVZ_TIME_SCALE") or "1") or 1))
	self.dbg_timer = 0
	self.result_buttons = nil
	self.rewarded = false

	self.bg = quad.quad(config.design.w, config.design.h, config.colors.bg)
	-- 场景美术缺失时的草地色兜底（只是底色，不是程序化棋盘格）
	self.lawn_fill = quad.quad(board.cols * board.cw, board.rows * board.ch, 0xff4f8a3d)
	self.hover = quad.quad(board.cw - 6, board.ch - 6, HOVER_OK)
	self.hover_bad = quad.quad(board.cw - 6, board.ch - 6, HOVER_BAD)
	self.overlay = quad.quad(config.design.w, config.design.h, 0xaa020602)
	self.panel = quad.quad(780, 400, 0xee10240f)
	self.panel_edge = quad.quad(780, 4, 0x66ffe066)
	self.mower_body = quad.quad(54, 34, 0xff556055)
	self.mower_top = quad.quad(54, 10, 0xffaa3333)
	self.bullet_pea = quad.quad(20, 20, 0xff5fbf3a)
	self.bullet_snow = quad.quad(20, 20, 0xff86d8ff)
	self.bullet_glow_pea = quad.quad(10, 10, 0xffa8e878)
	self.bullet_glow_snow = quad.quad(10, 10, 0xffd8f4ff)
	self.sun_bg = quad.quad(52, 52, 0x33ffe066)

	audio.music "day"

	-- 网络调试通道：PVZ_DEBUG_WS=ws://127.0.0.1:9527 时才启用
	self.debug_client = nil
	local ws_url = os.getenv("PVZ_DEBUG_WS")
	if ws_url then
		local DebugClient = require "src.net.debug_client"
		self.debug_client = DebugClient.new(ws_url, {
			scene = "battle",
			interval = 0.25,
			snapshot = function()
				return snapshot_world(self.world)
			end,
			command = function(cmd)
				return self:debug_command(cmd)
			end,
			on_state = function(st)
				print("[NET] " .. tostring(st))
			end,
			on_error = function(err)
				print("[NET] error: " .. tostring(err))
			end,
		})
	end
end

-- 状态快照（网络 / 调试用）
function snapshot_world(world)
	local plants, zombies = {}, {}
	for _, p in ipairs(world.plants) do
		plants[#plants + 1] = { id = p.id, k = p.kind, c = p.col, r = p.row, hp = p.hp }
	end
	for _, z in ipairs(world.zombies) do
		zombies[#zombies + 1] = { id = z.id, k = z.kind, r = z.row, x = z.x, hp = z.hp, st = z.state }
	end
	return {
		time = world.time,
		sun = world.sun,
		wave = world.next_wave - 1,
		waves = #world.level.waves,
		killed = world.stats.killed,
		planted = world.stats.planted,
		state = world.state,
		plants = plants,
		zombies = zombies,
	}
end

-- 调试命令（服务器/hub 下发）
function M:debug_command(cmd)
	local k = cmd.k
	if k == "plant" then
		return self:do_cmd { k = "plant", col = cmd.col, row = cmd.row, p = cmd.kind }
	elseif k == "spawn" then
		self.world:spawn_zombie(cmd.kind or "NormalZombie", cmd.row or 1)
		return true
	elseif k == "speed" then
		self.time_scale = math.max(1, math.min(8, tonumber(cmd.value) or 1))
		return true
	elseif k == "pause" then
		self.paused = cmd.value and true or false
		return true
	elseif k == "shot" then
		-- 窗口截图（不截全屏、不抢焦点）；窗口 id 由外部写入 /tmp/pvz-winid
		local winid = os.getenv "PVZ_SHOT_WINID"
		if not winid or winid == "" then
			local f = io.open("/tmp/pvz-winid", "r")
			if f then
				winid = (f:read("a") or ""):gsub("%s+", "")
				f:close()
			end
		end
		if not winid or winid == "" then
			return false
		end
		local path = cmd.path or "/tmp/pvz-shot.png"
		local ok = os.execute(string.format("screencapture -x -o -l %s %q", winid, path))
		return ok == true or ok == 0
	end
	return false
end

function M:leave(app)
	audio.play "click"
	if self.debug_client then
		self.debug_client:close()
		self.debug_client = nil
	end
end

local function toast(self, msg)
	self.toast = msg
	self.toast_t = 1.8
end

-- 所有会改变世界的点击都从这里进：单机走 Host 排到下一帧，legacy 模式直调
function M:do_cmd(cmd)
	if self.host then
		local ok, reason = self.host:submit(cmd)
		if not ok then
			toast(self, reason)
		end
		return ok, reason
	end
	return Host.apply_cmd(self.world, cmd)
end

-- IZ 自动打法：行里有植物就抵在右侧放「植物僵尸」开火洗地，
-- 行里没植物了就放能突进的僵尸去吃脑子。投放列不能越过红线。
function M:autoplay_iz()
	local world = self.world
	local board = world.board
	local min_col = math.max(1, (world.level.redlineColumn or 0) + 1)
	local right = board.cols

	local shooters, dashers, others = {}, {}, {}
	for _, kind in ipairs(world.level.izZombies or {}) do
		local def = Rules.zombies[kind]
		if def then
			local entry = { kind = kind, cost = def.cost or 50, shooter = def.shooter, vault = def.vault }
			if def.shooter then
				shooters[#shooters + 1] = entry
			elseif def.vault then
				dashers[#dashers + 1] = entry
			else
				others[#others + 1] = entry
			end
		end
	end

	local function cheapest(list)
		local best
		for _, e in ipairs(list) do
			if not best or e.cost < best.cost then
				best = e
			end
		end
		return best
	end

	local rows = board.rows
	self.ap_row = ((self.ap_row or 1) - 1) % rows + 1
	for k = 0, rows - 1 do
		local row = ((self.ap_row - 1 + k) % rows) + 1
		if not world.brain_rows[row] then
			-- 默认拿最便宜的卡（钱少时先堆数量）；有植物僵尸时行内优先拿它洗地
			local pick = cheapest(shooters) or cheapest(others) or cheapest(dashers)
			local col = (pick and pick.shooter) and right or min_col
			if pick and world:can_place_zombie(pick.kind, row, col) then
				-- 逐道轮流放：否则会在同一行把阳光一次烧光，其它行的脑子永远没机会
				self.ap_row = (row % rows) + 1
				self:do_cmd { k = "place_zombie", p = pick.kind, row = row, col = col }
				return
			end
		end
	end
end

-- 自动打一步：IZ 关放僵尸，其他关卡种植物
function M:autoplay_step()
	local world = self.world
	if world.iz then
		self:autoplay_iz()
		return
	end

	local cards = ap_cards(world)
	if #cards == 0 then
		return
	end
	local producers = ap_producers(world)
	for _, card in ipairs(cards) do
		if card.rank == 1 and producers >= AP_PRODUCER_CAP then
			card.rank = 90     -- 产阳光的已够，先补输出
		end
	end
	table.sort(cards, function(x, y)
		if x.rank ~= y.rank then
			return x.rank < y.rank
		end
		return x.kind < y.kind
	end)
	for _, card in ipairs(cards) do
		for col = 1, math.min(world.board.cols, 5) do
			for row = 1, world.board.rows do
				if world:can_plant(col, row, card.kind) then
					self:do_cmd { k = "plant", col = col, row = row, p = card.kind }
					return
				end
			end
		end
	end
end

function M:handle_events()
	if self.dbg then
		return
	end
	for _, ev in ipairs(self.world.events) do
		local kind = ev.type
		if kind == "plant" then
			audio.play "plant"
		elseif kind == "shoot" then
			audio.play "shoot"
		elseif kind == "explode" then
			audio.play "explode"
		elseif kind == "sun_collect" then
			audio.play "sun"
		elseif kind == "mower" then
			audio.play "mower"
		elseif kind == "win" then
			audio.play "win"
		elseif kind == "lose" then
			audio.play "lose"
		elseif kind == "plant_eaten" then
			audio.play "chomp"
		end
	end
end

local function bg_name(self)
	-- 背景按场景取 assets/backgrounds/client/scenes/<SceneType>.webp（atlas 名 bg_<SceneType>）；
	-- 旧关卡没有 sceneKey，回退到白天。
	if not self._bg_name then
		self._bg_name = "bg_Day"
		local key = self.level and self.level.sceneKey
		if key and sprites.get("bg_" .. key) then
			self._bg_name = "bg_" .. key
		end
	end
	return self._bg_name
end

local function draw_background(self, batch)
	batch:add(self.bg, 0, 0)
	local name = bg_name(self)
	local bg = sprites.get(name)
	local b = self.board
	if not bg then
		batch:add(self.lawn_fill, b.left, b.top)
		return
	end
	local geom = (self.scene and self.scene.geometry) or "day"
	local anchor = ART_ANCHOR[geom] or ART_ANCHOR.day
	-- 客户端美术 1400×600：等比 1.8 放大，再把艺术锚点对齐到网格左上角
	batch:layer(ART_SCALE, b.x - anchor.x * ART_SCALE, b.y - anchor.y * ART_SCALE)
	batch:add(bg, 0, 0)
	batch:layer()
end

local function draw_mowers(self, batch, world)
	-- IZ 关没有割草机（world.mowers = {}），不能按下标去取
	-- 正式切片 assets/ui/mower.webp（图集名 mower）；缺图时退回彩色 quad 占位
	local icon = sprites.get "mower"
	local iw, ih = sprites.size "mower"
	for row = 1, self.board.rows do
		local mower = world.mowers[row]
		if mower and (not mower.used or mower.active) then
			local y = self.board:row_bottom(row) - 40
			if icon and iw > 0 and ih > 0 then
				-- 底边对齐原 quad 的 y+34，宽高不超过 58×40
				local s = math.min(58 / iw, 40 / ih)
				batch:layer(s, mower.x - 2, y + 34 - ih * s)
				batch:add(icon, 0, 0)
				batch:layer()
			else
				batch:add(self.mower_body, mower.x, y)
				batch:add(self.mower_top, mower.x, y + 4)
			end
		end
	end
end

local function draw_projectiles(self, batch, world)
	for _, p in ipairs(world.projectiles) do
		local name = p.kind == "snow" and "fx_projectiles_snow" or "fx_projectiles_pea"
		local icon = sprites.get(name)
		local iw, ih = sprites.size(name)
		if icon and iw > 0 and ih > 0 then
			local s = 26 / math.max(iw, ih)
			batch:layer(s, p.x - iw * s / 2, p.y - ih * s / 2)
			batch:add(icon, 0, 0)
			batch:layer()
		elseif p.kind == "snow" then
			batch:add(self.bullet_snow, p.x - 10, p.y - 10)
			batch:add(self.bullet_glow_snow, p.x - 5, p.y - 5)
		else
			batch:add(self.bullet_pea, p.x - 10, p.y - 10)
			batch:add(self.bullet_glow_pea, p.x - 5, p.y - 5)
		end
	end
end

local function draw_suns(self, batch, world)
	local icon = sprites.get "sun"
	for _, sun in ipairs(world.suns) do
		if icon then
			local sw, sh = sprites.size "sun"
			local s = 54 / math.max(sw, sh)
			batch:layer(s, sun.x - sw * s / 2, sun.y - sh * s / 2)
			batch:add(icon, 0, 0)
			batch:layer()
		else
			batch:add(self.sun_bg, sun.x - 26, sun.y - 26)
		end
	end
end

local function draw_hover(self, batch)
	if not self.selected then
		return
	end
	local col, row = self.board:cell_at(self.mx, self.my)
	if not col then
		return
	end
	if self.world.iz then
		-- IZ：放到点中的格子上（红线以右，允许与坚果重叠）
		local x, y = self.board:cell_rect(col, row)
		local ok = self.world:can_place_zombie(self.selected, row, col)
		batch:add(ok and self.hover or self.hover_bad, x + 3, y + 3)
		return
	end
	local x, y = self.board:cell_rect(col, row)
	local ok = self.world:can_plant(col, row, self.selected)
	batch:add(ok and self.hover or self.hover_bad, x + 3, y + 3)
end

local function draw_overlay(self, batch)
	if self.world.state == "playing" and not self.paused then
		return
	end
	batch:add(self.overlay, 0, 0)
	local px = (config.design.w - 780) / 2
	local py = (config.design.h - 400) / 2
	batch:add(self.panel, px, py)
	batch:add(self.panel_edge, px, py)
	if self.paused then
		text.draw(batch, 3, "已暂停", px, py + 70, 780, 110)
		text.draw(batch, 5, "ESC 继续 · 点击右上角继续", px, py + 220, 780, 50)
	elseif self.world.state == "won" then
		text.draw(batch, 3, "胜利！", px, py + 70, 780, 110)
		text.draw(batch, 5, "僵尸清空，草坪守住了", px, py + 210, 780, 50)
	else
		text.draw(batch, 3, "僵尸吃掉了你的脑子", px, py + 70, 780, 110)
		text.draw(batch, 5, "割草机用完了", px, py + 210, 780, 50)
	end
	if self.world.state ~= "playing" then
		text.draw(batch, 2, "R 重开 · ESC 返回", px, py + 250, 780, 40)
	end
end

-- 同类型里的下一关（选项页的顺序就是 stages.list 顺序）
local function next_stage_id(id, kind)
	local list = Catalog.stages(kind) or {}
	for i, stage in ipairs(list) do
		if stage.id == id then
			return list[i + 1] and list[i + 1].id or nil
		end
	end
	return nil
end

function M:ensure_result(app)
	if self.result_buttons then
		return self.result_buttons
	end
	local px = (config.design.w - 780) / 2
	local py = (config.design.h - 400) / 2
	local won = self.world.state == "won"
	local nxt = won and self.stage_id and next_stage_id(self.stage_id, self.level.kind) or nil
	self.result_buttons = {
		Button.new {
			x = px + 40,
			y = py + 300,
			w = 320,
			h = 76,
			label = won and (nxt and "下一关" or "选关") or "重试",
			on_click = function()
				audio.play "click"
				if won and nxt then
					local level = Build.plan(nxt)
					if level then
						Save.mark_play(nxt)
						app:switch("battle", { stage_id = nxt })
						return
					end
				elseif won then
					app:switch "level_select"
					return
				end
				app:switch("battle", { stage_id = self.stage_id })
			end,
		},
		Button.new {
			x = px + 420,
			y = py + 300,
			w = 320,
			h = 76,
			label = "返回选关",
			color = 0xff2b3b5a,
			hover = 0xff3a507a,
			press = 0xff1d2a3f,
			on_click = function()
				audio.play "click"
				app:switch "level_select"
			end,
		},
	}
	return self.result_buttons
end

function M:frame(app, t)
	local dt = self.dt
	local steps = self.time_scale
	perf.begin "logic"
	if not self.paused and self.world.state == "playing" then
		for _ = 1, steps do
			if self.host then
				self.host:advance()
			else
				self.world:tick(dt)
			end
			self:handle_events()
		end
	else
		self.world.events = {}
	end
	self.actors:update(self.world, (self.paused or self.world.state ~= "playing") and 0 or dt * steps)

	-- 结算：胜利用一次就记档（星星 = 3 - 用掉的割草机）
	if not self.rewarded and self.world.state ~= "playing" and self.stage_id then
		self.rewarded = true
		if self.world.state == "won" then
			local used = 0
			for _, mower in ipairs(self.world.mowers) do
				if mower.used then
					used = used + 1
				end
			end
			Save.mark_cleared(self.stage_id, self.world.time, math.max(1, 3 - used))
		end
	end
	if self.world.state ~= "playing" then
		self:ensure_result(app)
	end
	if self.debug_client then
		self.debug_client:update(dt)
	end

	if self.toast_t > 0 then
		self.toast_t = self.toast_t - dt
	end

	if self.autoplay and self.world.state == "playing" and not self.paused then
		-- 自动收集阳光（模拟玩家点击，否则经济会断）
		for i = #self.world.suns, 1, -1 do
			self:do_cmd { k = "collect", id = self.world.suns[i].id }
		end
		self.ap_timer = self.ap_timer - dt * steps
		if self.ap_timer <= 0 then
			self.ap_timer = 0.5
			self:autoplay_step()
		end
	end

	if self.dbg then
		self.dbg_timer = self.dbg_timer - dt
		if self.dbg_timer <= 0 then
			self.dbg_timer = 0.25
			local w = self.world
			local perf_line = perf.format()
			print(("[STATE] t=%.1f sun=%d plants=%d zombies=%d alive=%d bullets=%d suns=%d wave=%d/%d killed=%d planted=%d mode=%s state=%s%s"):format(
				w.time, w.sun, #w.plants, #w.zombies, w:alive_zombies(),
				#w.projectiles, #w.suns, w.next_wave - 1, #w.level.waves,
				w.stats.killed, w.stats.planted, w.level.mode or "level", w.state,
				perf_line ~= "" and (" " .. perf_line) or ""))
		end
	end

	perf.finish "logic"

	local batch = app.batch
	perf.begin "draw"
	draw_background(self, batch)
	draw_mowers(self, batch, self.world)
	self.actors:draw_plants(batch, self.world)
	self.actors:draw_zombies(batch, self.world)
	draw_projectiles(self, batch, self.world)
	draw_suns(self, batch, self.world)
	draw_hover(self, batch)
	self.hud:draw(batch, self.world, self)
	draw_overlay(self, batch)
	if self.result_buttons then
		for _, b in ipairs(self.result_buttons) do
			b:draw(batch)
		end
	end

	if self.toast and self.toast_t > 0 then
		text.draw(batch, 5, self.toast, 0, config.design.h - 150, config.design.w, 50)
	end
	perf.finish "draw"
end

function M:toggle_pause()
	self.paused = not self.paused
	audio.play "pause"
end

function M:mouse_move(app, x, y)
	self.mx, self.my = x, y
	if self.result_buttons then
		for _, b in ipairs(self.result_buttons) do
			b:mouse_move(x, y)
		end
	end
end

function M:mouse_button(app, button, state, x, y)
	-- 结算按钮要同时吃按下和松开（Button 在按下时置 pressed，松开才触发）
	if self.result_buttons and button == 0 then
		for _, b in ipairs(self.result_buttons) do
			if b:mouse_button(button, state, x, y) then
				return
			end
		end
	end
	if button ~= 0 or state ~= 1 then
		return
	end
	self.mx, self.my = x, y

	if self.hud:pause_at(x, y) and self.world.state == "playing" then
		self:toggle_pause()
		return
	end
	if self.paused or self.world.state ~= "playing" then
		return
	end

	if self.world:sun_at(x, y) then
		self:do_cmd { k = "collect", id = self.world:sun_at(x, y).id }
		audio.play "select"
		return
	end

	local _, kind = self.hud:card_at(x, y, self.world)
	if kind then
		if self.selected == kind then
			self.selected = nil
		else
			self.selected = kind
		end
		audio.play "select"
		return
	end

	if self.selected then
		local col, row = self.board:cell_at(x, y)
		if col then
			if self.world.iz then
				local ok, reason = self.world:can_place_zombie(self.selected, row, col)
				if not ok then
					toast(self, reason)
					audio.play "error"
				else
					self:do_cmd { k = "place_zombie", row = row, col = col, p = self.selected }
					self.selected = nil
				end
				return
			end
			local ok, reason = self.world:can_plant(col, row, self.selected)
			if not ok then
				toast(self, reason)
				audio.play "error"
			else
				self:do_cmd { k = "plant", col = col, row = row, p = self.selected }
				self.selected = nil
			end
		end
	end
end

function M:key(app, keycode, state)
	if state ~= 1 then
		return
	end
	if keycode == 256 then -- ESC
		if self.selected then
			self.selected = nil
		elseif self.world.state == "playing" then
			self:toggle_pause()
		elseif self.stage_id then
			app:switch "level_select"
		else
			app:switch "main_menu"
		end
	elseif keycode == 82 then -- R
		app:switch("battle", { stage_id = self.stage_id })
	elseif keycode == 32 then -- space
		if self.world.state == "playing" then
			self:toggle_pause()
		end
	elseif keycode >= 49 and keycode <= 57 then
		local idx = keycode - 48
		local list = self.hud:card_list(self.world)
		local card = list[idx]
		if card then
			self.selected = card.kind
		end
	end
end

return M