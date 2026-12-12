-- 战斗 HUD：阳光、卡槽、冷却、选中框、暂停、波次进度。
-- 形状口径：棕色种子槽带 + 奶油阳光胶囊（棕色数字）+ 薄荷圆角种子卡 +
-- 黄色价签胶囊 + 青柠暂停胶囊 + 胶囊波次进度。所有几何在构造时预生成。
local quad = require "soluna.material.quad"
local text = require "src.ui.text"
local theme = require "src.ui.theme"
local sprites = require "src.view.sprites"
local rig = require "src.view.rig"
local rigs = require "gen.rigs"
local Rules = require "src.battle.rules"
local i18n = require "src.ui.i18n"
local sun_art = require "src.view.sun"

local Hud = {}
Hud.__index = Hud

local CARD_W, CARD_H, CARD_GAP = 96, 112, 10
local CARD_X, CARD_Y = 300, 18
local CARD_R = theme.RADIUS.card_sm
-- 卡面：名字（顶部 22px）+ 奶油立绘槽 + 价签胶囊
local ART_X, ART_Y, ART_W, ART_H = 8, 28, CARD_W - 16, 52
-- 立绘在槽里的最大高度（槽内留 6px 上下气口）
local ART_FIT = 40
local COST_W, COST_H = 64, 24
local COST_X, COST_Y = (CARD_W - COST_W) / 2, CARD_H - COST_H - 6

-- 顶栏高度按 APK 帧量测：棕色条 0..136，138 起已是草坪。
-- 超过 Pool 场景的网格上沿（grid.y=172）就会把第 1 行植物的头顶压暗。
local TOP_BAR_H = 138
-- 底板宽度只到卡槽末端，不横跨整条战场。APK 的种子槽是一块 804×88 的圆角木板
-- （extracted/sprites/SeedBank/SeedBank.png），右边是开放背景和独立的暂停按钮；
-- 做成全宽色条时，第 1 行右半场的僵尸头会整块压在条下（或反过来盖住条）。
local PANEL_R = 22
local PANEL_TAIL = 26
local SUN = { x = 24, y = 16, w = 252, h = 104 }
local PAUSE = { x = 1796, y = 22, w = 100, h = 64 }
local BAR = { x = 1240, y = 1028, w = 380, h = 28 }
local WAVE = { w = 216, h = 44, dx = 0, dy = -62 }
-- 玩法美术（太阳/割草机）仍在 assets/fx，进战斗包；卡框与 HUD 其它元素自绘。
-- 太阳是三层叠图（Sun3+Sun2+Sun1），见 src/view/sun.lua。
local SUN_SIZE = 74

local MASK_STEPS = 20
-- 冷却/阳光不足的遮罩：半透明深棕（不能直接用不透明的 c.ink）
local MASK_COLOR = 0x8c3a1b0c
-- 卡面文字框只有 96×20：英文名（如 Winter Melon = 108px）会换行压到立绘上，
-- 按语言截断，与选关卡同一口径。
local function cut(s, n)
	if type(s) ~= "string" then
		return ""
	end
	local ok, pos = pcall(utf8.offset, s, n + 1)
	if not ok or not pos then
		return s
	end
	return s:sub(1, pos - 1) .. "…"
end

function Hud.new(level)
	local self = setmetatable({}, Hud)
	self.level = level
	self.iz = level.mode == "iz"
	self.overlay_alpha = 0
	self.visuals = {}       -- kind -> { art = id, w, h } / { rig = Rig } / false（确认无外观）
	-- IZ 的卡组是僵尸（花阳光放僵尸），普通关是植物
	self.deck = (self.iz and level.izZombies) or level.deck

	local c = theme.colors

	-- 棕色种子槽带：宽度跟着卡槽走（传送带取 6 格的余量）。左端的圆角画到屏幕外，
	-- 只留右端圆弧收边，不横跨整条战场（见 PANEL_R 的注释）。
	local slots = math.max(6, math.min(10, #(self.deck or {})))
	self.panel_w = CARD_X + slots * (CARD_W + CARD_GAP) - CARD_GAP + PANEL_TAIL
	self.top_bar = theme.chunk(self.panel_w + PANEL_R, TOP_BAR_H, c.header, PANEL_R)
	self.top_glow = quad.quad(self.panel_w - PANEL_R - 16, 10, c.header_hi)
	self.top_edge = quad.quad(self.panel_w - PANEL_R - 16, 4, c.header_dark)

	-- 阳光胶囊：奶油底 + 深棕描边 + 黄色太阳
	self.sun = theme.frame(SUN.x, SUN.y, SUN.w, SUN.h, c.cream, SUN.h / 2)
	self.sun_fallback = quad.quad(56, 56, c.sun)

	-- 暂停胶囊：青柠底
	self.pause = theme.frame(PAUSE.x, PAUSE.y, PAUSE.w, PAUSE.h, c.lime, PAUSE.h / 2)

	-- 种子卡：薄荷圆角卡 + 奶油立绘槽 + 黄色价签胶囊
	self.card_shadow = theme.chunk(CARD_W + 4, CARD_H + 4, 0x33000000, CARD_R + 2)
	self.card_rim = theme.chunk(CARD_W + 6, CARD_H + 6, c.ink, CARD_R + 3)
	self.card_bg = theme.chunk(CARD_W, CARD_H, c.mint_hi, CARD_R)
	self.card_art = theme.chunk(ART_W, ART_H, c.cream, 10)
	self.sel_ring = theme.chunk(CARD_W + 10, CARD_H + 10, c.lime, CARD_R + 5)
	self.cost_rim = theme.chunk(COST_W + 4, COST_H + 4, c.ink, (COST_H + 4) / 2)
	self.cost_bg = theme.pill(COST_W, COST_H, c.yellow)

	-- 波次进度：棕底胶囊槽 + 青柠胶囊填充（轨道用深棕：青柠/奶油只有 1.3:1，
	-- 色弱或灰度下看不出进度；青柠/深棕 7.3:1）
	self.bar = theme.bar(BAR.w, BAR.h, { track = c.header, fill = c.lime })
	self.wave = theme.frame(BAR.x + WAVE.dx, BAR.y + WAVE.dy, WAVE.w, WAVE.h, c.cream,
		WAVE.h / 2)

	self.cards = {}
	for i, kind in ipairs(self.deck or {}) do
		local x = CARD_X + (i - 1) * (CARD_W + CARD_GAP)
		local masks = {}
		for k = 1, MASK_STEPS do
			-- 冷却遮罩从卡片底部往上长，圆角跟卡体一致（看起来像液面）
			local kh = math.max(4, math.floor(CARD_H * k / MASK_STEPS))
			masks[k] = theme.chunk(CARD_W, kh, MASK_COLOR, math.min(CARD_R, kh / 2))
		end
		self.cards[i] = {
			kind = kind,
			x = x,
			y = CARD_Y,
			w = CARD_W,
			h = CARD_H,
			masks = masks,
		}
	end
	self.dim = theme.chunk(CARD_W, CARD_H, MASK_COLOR, CARD_R)
	return self
end

function Hud:def_of(kind)
	if self.iz then
		return Rules.zombies[kind]
	end
	return Rules.plants[kind]
end

-- 卡面立绘：优先图集里的 portrait（cards 包，名字就是实体 key）。
-- 没有立绘的实体（如 PeaPuff / LilyPad：只有骨架、没有 portrait 切片）用骨架
-- idle 首帧兜底——状态切换时的插值在这里没用，静帧直接取首帧姿态。
function Hud:card_visual(kind)
	local got = self.visuals[kind]
	if got ~= nil then
		return got or nil
	end
	local art = sprites.get(kind)
	if art then
		local w, h = sprites.size(kind)
		self.visuals[kind] = { art = art, w = w, h = h }
		return self.visuals[kind]
	end
	local meta = rigs[kind]
	if not meta then
		if sprites.known(kind) then
			return nil      -- 图集里有但本帧还没载入：不能缓存成无外观
		end
		self.visuals[kind] = false
		return nil
	end
	local r = rig.new(kind, { unit = ART_FIT / meta.height })
	if not r then
		return nil      -- battle 图集本帧还没上传：不缓存，下一帧再建
	end
	r:play("idle")
	r.blend_from = nil
	r:update(0)
	self.visuals[kind] = { rig = r }
	return self.visuals[kind]
end

function Hud:card_at(x, y, world)
	-- 传送带关：卡位显示的是带上现有的卡，不是固定卡组
	if world and world.conveyor then
		for i, kind in ipairs(world.conveyor.items) do
			local cx = CARD_X + (i - 1) * (CARD_W + CARD_GAP)
			if x >= cx and x < cx + CARD_W and y >= CARD_Y and y < CARD_Y + CARD_H then
				return i, kind
			end
		end
		return nil
	end
	for i, card in ipairs(self.cards) do
		if x >= card.x and x < card.x + card.w and y >= card.y and y < card.y + card.h then
			return i, card.kind
		end
	end
	return nil
end

function Hud:card_list(world)
	if not world.conveyor then
		return self.cards
	end
	local out = {}
	for i, kind in ipairs(world.conveyor.items) do
		out[i] = {
			kind = kind,
			x = CARD_X + (i - 1) * (CARD_W + CARD_GAP),
			y = CARD_Y,
			w = CARD_W,
			h = CARD_H,
		}
	end
	return out
end

function Hud:pause_at(x, y)
	return x >= PAUSE.x and x < PAUSE.x + PAUSE.w and y >= PAUSE.y and y < PAUSE.y + PAUSE.h
end

-- 顶栏底色：底板只覆盖阳光胶囊与卡槽（APK 的种子槽是 804×88 的圆角木板）。
-- 世界实体要比这一层更上：原版僵尸头会压过种子槽，见 src/scenes/battle.lua。
function Hud:draw_band(batch)
	self.top_bar:draw(batch, -PANEL_R, 0)
	batch:add(self.top_glow, 0, 2)
	batch:add(self.top_edge, 0, TOP_BAR_H - 4)
end

-- 阳光/卡片/暂停：画在世界实体之下（原版僵尸在 HUD 上层），棋盘上的
-- 僵尸/植物/弹道会压过它们。波次进度单独留在上层，见 draw_wave。
function Hud:draw_top(batch, world, scene)
	local c = theme.colors

	-- 阳光胶囊 + 三层太阳 + 棕色数字
	self.sun:draw(batch)
	if not sun_art.draw(batch, SUN.x + 22 + SUN_SIZE / 2, SUN.y + SUN.h / 2, SUN_SIZE) then
		batch:add(self.sun_fallback, SUN.x + 24, SUN.y + (SUN.h - 56) / 2)
	end
	text.draw(batch, 6, tostring(world.sun), SUN.x + 88, SUN.y, SUN.w - 110, SUN.h, c.text_ink, "l")

	for _, card in ipairs(self:card_list(world)) do
		local def = self:def_of(card.kind)
		if not def then
			goto continue
		end
		local cd = world:cooldown_left(card.kind)
		local affordable = world.conveyor ~= nil or (world.sun >= def.cost and cd <= 0)
		local selected = scene.selected == card.kind
		-- 选中时整张卡抬起 3px，并在外圈套一枚青柠光环
		local lift = selected and 3 or 0
		local x, y = card.x, card.y - lift

		if selected then
			self.sel_ring:draw(batch, x - 5, y - 5)
		end
		self.card_shadow:draw(batch, x + 3, y + 5)
		self.card_rim:draw(batch, x - 3, y - 3)
		self.card_bg:draw(batch, x, y)
		self.card_art:draw(batch, x + ART_X, y + ART_Y)

		local art = self:card_visual(card.kind)
		if art and art.art then
			local s = math.min(ART_FIT / art.w, ART_FIT / art.h)
			batch:layer(s, x + (card.w - art.w * s) / 2, y + ART_Y + (ART_H - art.h * s) / 2)
			batch:add(art.art, 0, 0)
			batch:layer()
		elseif art then
			-- 骨架静帧：draw 的 (x, y) 是脚底中心
			art.rig:draw(batch, x + card.w / 2, y + ART_Y + ART_H - 4)
		end

		text.draw(batch, 2,
			cut(i18n.unit_name(card.kind, def.name), i18n.lang() == "en" and 10 or 5),
			x, y + 3, card.w, 22, c.text_ink)

		self.cost_rim:draw(batch, x + COST_X - 2, y + COST_Y - 2)
		self.cost_bg:draw(batch, x + COST_X, y + COST_Y)
		text.draw(batch, 1, world.conveyor and "-" or tostring(def.cost),
			x + COST_X, y + COST_Y, COST_W, COST_H, c.text_ink)

		if cd > 0 and not world.conveyor then
			local k = math.ceil(cd / def.cd * MASK_STEPS)
			k = math.max(1, math.min(MASK_STEPS, k))
			local mask = card.masks and card.masks[k]
			if mask then
				mask:draw(batch, x, y + CARD_H - mask.h)
			end
		elseif not affordable then
			self.dim:draw(batch, x, y)
		end
		::continue::
	end

	-- 暂停胶囊
	self.pause:draw(batch)
	text.draw(batch, 2, scene.paused and i18n.t "battle.resume" or i18n.t "battle.pause",
		PAUSE.x, PAUSE.y, PAUSE.w, PAUSE.h, c.text_ink)
end

-- 波次进度（IZ 没有波次，换成“脑子 / 剩余植物”）：贴在最后一行地面附近，
-- 被僵尸脚底踩住就读不出来了，所以画在世界实体之上。
function Hud:draw_wave(batch, world)
	local c = theme.colors
	self.bar:draw(batch, BAR.x, BAR.y, self.iz and 0 or world:wave_progress(), true)
	self.wave:draw(batch)
	if self.iz then
		local left = #world.plants
		text.draw(batch, 2, i18n.t("battle.iz_status",
			world.brains or 0, world.brain_total or 0, left),
			BAR.x + WAVE.dx, BAR.y + WAVE.dy, WAVE.w, WAVE.h, c.text_ink)
		return
	end
	local wave_no = math.min(world.next_wave, #world.level.waves)
	text.draw(batch, 2, i18n.t("battle.wave", wave_no, #world.level.waves),
		BAR.x + WAVE.dx, BAR.y + WAVE.dy, WAVE.w, WAVE.h, c.text_ink)
end

-- 兼容入口：整层 HUD（top + wave 同一层）。战斗场景分段画，别直接用它。
function Hud:draw(batch, world, scene)
	self:draw_top(batch, world, scene)
	self:draw_wave(batch, world)
end

return Hud
