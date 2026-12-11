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
local theme = require "src.ui.theme"
local Day = require "src.modes.day"
local Actors = require "src.view.actors"
local Hud = require "src.ui.hud"
local assets = require "src.boot.assets"
local sun_art = require "src.view.sun"
local perf = require "src.core.perf"
local i18n = require "src.ui.i18n"

local M = {}

local HOVER_OK = 0x33ffe066
local HOVER_BAD = 0x55ff4444

-- 玩法美术（割草机随特效包进战斗）；UI 切片已不再使用。
local MOWER_ART = "fx_mower"
-- 阳光是三层叠图（Sun3+Sun2+Sun1），缩放按外层星芒直径算，见 src/view/sun.lua。
local SUN_SIZE = 96
-- 种植破土的泥土（客户端 dirtbig / dirtsmall 精灵表，已按 Sprite 矩形裁成单块）
local DIRT_ART = {
	"fx_particles_dirtbig_0", "fx_particles_dirtbig_1", "fx_particles_dirtbig_2", "fx_particles_dirtbig_3",
	"fx_particles_dirtbig_4", "fx_particles_dirtbig_5", "fx_particles_dirtbig_6", "fx_particles_dirtbig_7",
	"fx_particles_dirtsmall_0", "fx_particles_dirtsmall_3", "fx_particles_dirtsmall_6",
	"fx_particles_dirtsmall_9", "fx_particles_dirtsmall_12", "fx_particles_dirtsmall_15",
}
-- 子弹贴图按弹族分：僵尸子弹也是 pea，但外形不同，不能一律画成豌豆。
local PROJ_ART = {
	pea = "fx_projectiles_ProjectilePea",
	snow = "fx_projectiles_ProjectileSnowPea",
	zpea = "fx_projectiles_ProjectileZombie",
}
-- 命中/枪口/爆炸特效帧（atlas 名与 assets/fx/particles 一致）
local FX_FRAMES = {
	pea = { "fx_particles_splat_0", "fx_particles_splat_1", "fx_particles_splat_2",
		"fx_particles_splat_3", "fx_particles_splat_4" },
	snow = { "fx_particles_SnowPea_splats_0", "fx_particles_SnowPea_splats_1",
		"fx_particles_SnowPea_splats_2", "fx_particles_SnowPea_splats_3" },
	zpea = { "fx_particles_RedSplat_0", "fx_particles_RedSplat_1", "fx_particles_RedSplat_2",
		"fx_particles_RedSplat_3", "fx_particles_RedSplat_4" },
	muzzle = { "fx_particles_muzzle" },
	explode = { "fx_particles_ExplosionPowie", "fx_particles_ExplosionSpudow",
		"fx_particles_ExplosionCloud" },
}
-- 入场：先左右扫一遍草坪，再播「准备 / 安放 / 开战」大字。
-- PVZ_SKIP_INTRO=1 或自动打法（autotest/bench）下直接进入可操作状态。
local INTRO_LEN = 3.6
local INTRO_TEXT = {
	{ at = 2.02, key = "battle.ready" },
	{ at = 2.52, key = "battle.set" },
	{ at = 3.02, key = "battle.go" },
}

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

-- 资源门控（Web 边玩边下）：先把本关要用的图集包 + 骨架 lua 等到本地再建 World。
-- App:activate 在 enter 之前调用；native / PVZ_STREAM=0 下返回 nil，行为不变。
function M:preload(params)
	local id = (params and params.stage_id) or tonumber(os.getenv("PVZ_STAGE") or "") or nil
	return assets.level_need(id)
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
	self.fx = {}          -- 枪口/命中/爆炸的短命特效
	self.fx_art = {}
	self.dirt = {}        -- 种植破土甩出的土块（抛物落地）
	self.intro_t = 0
	self.intro_active = not (self.autoplay or os.getenv("PVZ_SKIP_INTRO")
		or os.getenv("PVZ_NO_INTRO"))

	self.bg = quad.quad(config.design.w, config.design.h, config.colors.bg)
	-- 场景美术缺失时的草地色兜底（只是底色，不是程序化棋盘格）
	self.lawn_fill = quad.quad(board.cols * board.cw, board.rows * board.ch, 0xff4f8a3d)
	self.hover = quad.quad(board.cw - 6, board.ch - 6, HOVER_OK)
	self.hover_bad = quad.quad(board.cw - 6, board.ch - 6, HOVER_BAD)
	self.overlay = quad.quad(config.design.w, config.design.h, 0x993a1b0c)
	self.panel = theme.card((config.design.w - 780) / 2, (config.design.h - 400) / 2, 780, 400)
	-- 真缺美术的实体（aliases.json 的 known gap）用一块草绿占位 + 名字，
	-- 至少让玩家看见自己种下的位置和种类。
	self.placeholder = theme.chunk(board.cw * 0.55, 58, 0xaa2f7a2a, 18)
	self.mower_body = quad.quad(54, 34, 0xff556055)
	self.mower_top = quad.quad(54, 10, 0xffaa3333)
	self.bullet_pea = quad.quad(20, 20, 0xff5fbf3a)
	self.bullet_snow = quad.quad(20, 20, 0xff86d8ff)
	self.bullet_glow_pea = quad.quad(10, 10, 0xffa8e878)
	self.bullet_glow_snow = quad.quad(10, 10, 0xffd8f4ff)
	self.sun_bg = quad.quad(52, 52, 0x33ffe066)

	audio.battle_music(self.level.sceneKey)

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
	self.toast = i18n.auto(msg)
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
	for _, ev in ipairs(self.world.events) do
		self:fx_from_event(ev)
	end
	if self.dbg then
		return
	end
	for _, ev in ipairs(self.world.events) do
		local kind = ev.type
		if kind == "plant" then
			audio.play "plant"
			-- 破土：植株头顶出土那一下再甩一把土块（落点用格子锚定）
			if ev.col and ev.row then
				self:spawn_dirt(self.board:col_center(ev.col), self.board:row_bottom(ev.row))
			end
		elseif kind == "shoot" then
			audio.play "shoot"
		elseif kind == "explode" then
			audio.play "explode"
		elseif kind == "sun_collect" then
			audio.play "sun"
		elseif kind == "mower" then
			audio.play "mower"
		elseif kind == "win" then
			audio.stop_music(0.6)
			audio.play "win"
		elseif kind == "lose" then
			audio.stop_music(0.6)
			audio.play "lose"
		elseif kind == "plant_eaten" then
			audio.play "chomp"
		elseif kind == "wave" then
			-- 末波直接切 boss 曲；大波拉警报，普通波只报一次波次音。
			if ev.last then
				audio.music "boss"
			elseif ev.big then
				audio.play "siren"
			else
				audio.play "wave"
			end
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
	-- 背景锚点优先用场景自己的 art（同一 geometry 下 BigPool/旅行屋顶/海滩的
	-- 网格左上角在贴图上的位置并不一样）；缺省才退到 geometry 实测值。
	local anchor = b.art or ART_ANCHOR[geom] or ART_ANCHOR.day
	-- 客户端美术 1400×600：等比 1.8 放大，再把艺术锚点对齐到网格左上角
	batch:layer(ART_SCALE, b.x - anchor.x * ART_SCALE, b.y - anchor.y * ART_SCALE)
	batch:add(bg, 0, 0)
	batch:layer()
end

local function draw_mowers(self, batch, world)
	-- IZ 关没有割草机（world.mowers = {}），不能按下标去取
	-- assets/fx/mower/mower.webp（图集名 fx_mower）；缺图时退回彩色 quad 占位
	local icon = sprites.get(MOWER_ART)
	local iw, ih = sprites.size(MOWER_ART)
	-- 大小按格子走：客户端的割草机差不多一格宽（以前写死 58×40，只有小方块那么大）
	local mw = self.board.cw * 0.96
	local mh = self.board.ch * 0.66
	-- mower.x 是碰撞用的逻辑位置，从草坪左沿 -46 起步向右滚；图里的车身在画面右半，
	-- 所以把图的右缘钉在「第一列左沿 + cw*0.14」上，滚动时整张图跟着逻辑位置走。
	local home = self.board.left - 46
	for row = 1, self.board.rows do
		local mower = world.mowers[row]
		if mower and (not mower.used or mower.active) then
			local y = self.board:row_bottom(row)
			if icon and iw > 0 and ih > 0 then
				local s = math.min(mw / iw, mh / ih)
				local x = self.board.left + self.board.cw * 0.14 - mw + (mower.x - home)
				batch:layer(s, x, y - 6 - ih * s)
				batch:add(icon, 0, 0)
				batch:layer()
			else
				local x = mower.x - 2
				batch:add(self.mower_body, x, y - 40)
				batch:add(self.mower_top, x, y - 36)
			end
		end
	end
end

local function draw_projectiles(self, batch, world)
	for _, p in ipairs(world.projectiles) do
		local name = PROJ_ART[p.kind] or PROJ_ART.pea
		local icon = sprites.get(name)
		local iw, ih = sprites.size(name)
		if icon and iw > 0 and ih > 0 then
			-- 飞行中的轻微缩放呼吸：豌豆不是完全静止的贴图，射出去能看出在飞。
			local base = p.kind == "zpea" and 30 or 26
			local s = (base / math.max(iw, ih)) * (1 + 0.06 * math.sin(p.x * 0.11 + p.row))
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
	for _, sun in ipairs(world.suns) do
		-- 三层星芒太阳；图集本帧还没到时退回一个黄圆，别让阳光隐形
		if not sun_art.draw(batch, sun.x, sun.y, SUN_SIZE) then
			batch:add(self.sun_bg, sun.x - 26, sun.y - 26)
		end
	end
end

local function draw_hover(self, batch)
	if not self.selected then
		return
	end
	local col, row = self.board:cell_at(self.mx, self.my)
	if col then
		local x, y = self.board:cell_rect(col, row)
		local ok
		if self.world.iz then
			-- IZ：放到点中的格子上（红线以右，允许与坚果重叠）
			ok = self.world:can_place_zombie(self.selected, row, col)
		else
			ok = self.world:can_plant(col, row, self.selected)
		end
		batch:add(ok and self.hover or self.hover_bad, x + 3, y + 3)
	end
	-- 手上那张卡对应实体跟着鼠标走（和客户端一致），格线高亮的是松手后的落点。
	-- 预览用骨架 idle/walk 首帧，尺寸与场上实体同一口径。
	local lift = self.world.iz and self.actors.zombie_h or self.actors.plant_h
	self.actors:draw_ghost(batch, self.selected, self.mx, self.my + lift * 0.35, self.world.iz)
end

local function smoothstep(u)
	if u <= 0 then
		return 0
	elseif u >= 1 then
		return 1
	end
	return u * u * (3 - 2 * u)
end

-- 入场相机：0~2.15s 先停在右侧，再向左扫，最后回中；最后 0.55s 回 1 倍。
-- 1.35 倍 + 最多 +320 平移，保证 ReversalPool/BigPool 这类背景锚点偏右的
-- 场景也不会在左边露出贴图外的黑边。
local function intro_camera(t)
	local zoom, x = 1.35, 320
	if t >= 0.55 and t < 1.45 then
		x = 320 + (-420 - 320) * smoothstep((t - 0.55) / 0.9)
	elseif t >= 1.45 and t < 2.15 then
		x = -420 + 420 * smoothstep((t - 1.45) / 0.7)
	elseif t >= 2.15 then
		x = 0
		zoom = 1.35 - 0.35 * smoothstep((t - 2.15) / 0.55)
	end
	return zoom, x
end

-- 短命特效：一帧一帧推，播完就删。
function M:spawn_fx(kind, x, y, scale, life)
	if not FX_FRAMES[kind] then
		return
	end
	self.fx[#self.fx + 1] = {
		kind = kind, x = x, y = y, t = 0,
		life = life or (kind == "muzzle" and 0.12 or 0.28),
		scale = scale or 1,
	}
end

local function fx_art(self, name)
	local id = self.fx_art[name]
	if id == nil then
		id = sprites.get(name)
		if id == nil and sprites.known(name) then
			return nil      -- 图集里有但本帧还没载入：不要缓存成“永远没有”
		end
		id = id or false
		self.fx_art[name] = id
	end
	return id or nil
end

local function update_fx(self, dt)
	for i = #self.fx, 1, -1 do
		local e = self.fx[i]
		e.t = e.t + dt
		if e.t >= e.life then
			table.remove(self.fx, i)
		end
	end
end

local function draw_fx(self, batch)
	for _, e in ipairs(self.fx) do
		local frames = FX_FRAMES[e.kind]
		if frames then
			local u = e.t / e.life
			local idx = math.min(#frames, math.floor(u * #frames) + 1)
			local name = frames[idx]
			local icon = fx_art(self, name)
			if icon then
				local iw, ih = sprites.size(name)
				local s = e.scale
				if e.kind == "muzzle" then
					s = s * (1 - 0.45 * u)
				elseif e.kind == "explode" then
					s = s * (1 + 0.8 * u)
				end
				batch:layer(s, e.x - iw * s / 2, e.y - ih * s / 2)
				batch:add(icon, 0, 0)
				batch:layer()
			end
		end
	end
end

-- 种植破土：种子落土时甩出一把土块（客户端 dirtbig/dirtsmall 颗粒，已裁成单块），
-- 0.5s 内抛物落地并消失。纯表现层，不进 World / 帧同步。
function M:spawn_dirt(x, y)
	local n = math.min(8, #DIRT_ART)
	for i = 1, n do
		local u = (i - 1) / (n - 1)          -- 0..1 横向铺开
		local dir = u * 2 - 1                 -- -1..1
		self.dirt[#self.dirt + 1] = {
			art = DIRT_ART[(i * 3) % #DIRT_ART + 1],
			x = x + dir * 26,
			y = y - 8,
			vx = dir * 150,
			vy = -230 - 40 * (i % 3),
			t = 0,
			life = 0.42 + 0.05 * (i % 3),
			scale = 0.9 + 0.12 * (i % 3),
		}
	end
end

local function update_dirt(self, dt)
	for i = #self.dirt, 1, -1 do
		local d = self.dirt[i]
		d.t = d.t + dt
		if d.t >= d.life then
			table.remove(self.dirt, i)
		else
			d.vy = d.vy + 1100 * dt
			d.x = d.x + d.vx * dt
			d.y = d.y + d.vy * dt
		end
	end
end

local function draw_dirt(self, batch)
	for _, d in ipairs(self.dirt) do
		local id = fx_art(self, d.art)
		if id then
			local w, h = sprites.size(d.art)
			local s = d.scale
			batch:layer(s, d.x - w * s / 2, d.y - h * s / 2)
			batch:add(id, 0, 0)
			batch:layer()
		end
	end
end

-- 子弹命中/枪口火光/爆炸都由 World 的事件驱动，不靠逐帧轮询。
function M:fx_from_event(ev)
	if ev.type == "shoot" then
		self:spawn_fx("muzzle", ev.x, ev.y, 1.0)
	elseif ev.type == "hit" then
		local kind = FX_FRAMES[ev.kind] and ev.kind or "pea"
		self:spawn_fx(kind, ev.x, ev.y, 1.0, 0.26)
	elseif ev.type == "explode" then
		self:spawn_fx("explode", ev.x, ev.y, 2.2, 0.5)
	end
end

-- 真缺美术的实体：草绿占位块 + 名字，至少看得见种在哪一格。
local function draw_placeholder(self, batch, plant)
	local p = self.placeholder
	local x = plant.x - p.w / 2
	local y = plant.y - p.h
	p:draw(batch, x, y)
	local def = Rules.plants[plant.kind]
	local name = i18n.unit_name(plant.kind, def and def.name or plant.kind)
	text.draw(batch, 2, name, plant.x - self.board.cw / 2, y - 26, self.board.cw, 24, "F6EFD2")
end

local function draw_intro(self, batch)
	if not self.intro_active then
		return
	end
	local t = self.intro_t
	for _, phase in ipairs(INTRO_TEXT) do
		local u = (t - phase.at) / 0.46
		if u >= 0 and u < 1 then
			-- 0.6 倍弹出到 1.05，再轻轻收回 1.0
			local scale = (u < 0.35) and (0.6 + 0.45 * smoothstep(u / 0.35)) or (1.05 - 0.05 * smoothstep((u - 0.35) / 0.65))
			local cx, cy = config.design.w / 2, config.design.h / 2 - 40
			batch:layer(scale, 0, cx * (1 - scale), cy * (1 - scale))
			text.draw(batch, 3, i18n.t(phase.key), 0, cy - 110, config.design.w, 220,
				theme.colors.text_lime)
			batch:layer()
			break
		end
	end
end

local function draw_overlay(self, batch)
	if self.world.state == "playing" and not self.paused then
		return
	end
	batch:add(self.overlay, 0, 0)
	self.panel.draw(batch)
	local px = (config.design.w - 780) / 2
	local py = (config.design.h - 400) / 2
	local c = theme.colors
	-- 标题框给到 150 高：英文长句（如 The zombies ate your brain）会换两行，
	-- 单行中文 72px 居中也在框内，不会压到下面的副标题。
	if self.paused then
		text.draw(batch, 7, i18n.t "battle.paused", px, py + 36, 780, 150, c.text_ink)
		text.draw(batch, 5, i18n.t "battle.pause_hint", px, py + 196, 780, 44, c.text_dim)
	elseif self.world.state == "won" then
		text.draw(batch, 7, i18n.t "battle.win", px, py + 36, 780, 150, c.text_ink)
		text.draw(batch, 5, i18n.t "battle.win_sub", px, py + 196, 780, 44, c.text_dim)
	else
		text.draw(batch, 7, i18n.t "battle.lose", px, py + 36, 780, 150, c.text_ink)
		text.draw(batch, 5, i18n.t "battle.lose_sub", px, py + 196, 780, 44, c.text_dim)
	end
	if self.world.state ~= "playing" then
		text.draw(batch, 2, i18n.t "battle.result_hint", px, py + 246, 780, 36, c.text_dim)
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
			label = won and (nxt and i18n.t "battle.next" or i18n.t "battle.levels") or i18n.t "battle.retry",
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
			label = i18n.t "battle.back_select",
			color = theme.colors.mint,
			hover = theme.colors.mint_hi,
			press = theme.colors.mint_lo,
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
	-- 入场只挡输入和 HUD，不冻结世界：否则传送带/计时类关卡会晚开局，
	-- 结算（state 已不是 playing）时立即结束入场，按钮才可点。
	if self.intro_active then
		self.intro_t = self.intro_t + dt
		if self.intro_t >= INTRO_LEN or self.world.state ~= "playing" then
			self.intro_active = false
		end
	end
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
	if not self.paused then
		update_fx(self, dt * steps)
		update_dirt(self, dt * steps)
	end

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
	-- 入场相机只作用于世界层，HUD 与大字不跟着扫。
	local zoom, cam_x = 1, 0
	if self.intro_active then
		zoom, cam_x = intro_camera(self.intro_t)
	end
	batch:layer(zoom, 0, (1 - zoom) * config.design.w / 2 + cam_x,
		(1 - zoom) * config.design.h / 2)
	draw_background(self, batch)
	-- 顶栏棕色条先画：第 1 行的僵尸头会伸到条的高度里，世界层要盖在条上；
	-- 卡片/阳光/暂停这些控件仍在世界层之后画（见下方 hud:draw）。
	if not self.intro_active then
		self.hud:draw_band(batch)
	end
	draw_mowers(self, batch, self.world)
	self.actors:draw_plants(batch, self.world, function(b, plant)
		draw_placeholder(self, b, plant)
	end, self.board.cw)
	self.actors:draw_zombies(batch, self.world)
	draw_dirt(self, batch)
	draw_projectiles(self, batch, self.world)
	draw_suns(self, batch, self.world)
	draw_fx(self, batch)
	if not self.intro_active then
		draw_hover(self, batch)
	end
	batch:layer()
	draw_intro(self, batch)
	if not self.intro_active then
		self.hud:draw(batch, self.world, self)
	end
	draw_overlay(self, batch)
	if self.result_buttons then
		for _, b in ipairs(self.result_buttons) do
			b:draw(batch, t)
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
	-- 入场中点击/ESC 直接跳过相机与大字，不把点击当成种植物。
	if self.intro_active then
		if button == 0 and state == 1 then
			self.intro_active = false
		end
		return
	end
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
		if self.intro_active then
			self.intro_active = false
			return
		end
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