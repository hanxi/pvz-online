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
local config = require "src.config"
local sun_art = require "src.view.sun"
local Touch = require "src.ui.touch"

local Hud = {}
Hud.__index = Hud

local CARD_W, CARD_H, CARD_GAP = 96, 112, 10
local CARD_X, CARD_Y = 300, 18
local CARD_R = theme.RADIUS.card_sm
-- 卡面：名字（顶部 22px）+ 奶油立绘槽 + 价签胶囊
local ART_X, ART_Y, ART_H = 8, 28, 52
-- 立绘在槽里的最大高度（槽内留 6px 上下气口）
local ART_FIT = 40
local COST_H = 24
local COST_X, COST_Y = 8, CARD_H - COST_H - 6
local BADGE_W, BADGE_H = 38, 21

-- 顶栏高度按 APK 帧量测：棕色条 0..136，138 起已是草坪。
-- 超过 Pool 场景的网格上沿（grid.y=172）就会把第 1 行植物的头顶压暗。
local TOP_BAR_H = 138
-- 底板宽度只到卡槽末端，不横跨整条战场。APK 的种子槽是一块 804×88 的圆角木板
-- （extracted/sprites/SeedBank/SeedBank.png），右边是开放背景和独立的暂停按钮；
-- 做成全宽色条时，第 1 行右半场的僵尸头会整块压在条下（或反过来盖住条）。
local PANEL_R = 22
local PANEL_TAIL = 26
local SUN = config.sun_hud
-- 工具/暂停两排按触达兜底排（src/ui/touch.lua）：1280×720 下 44 逻辑像素 = 66 设计像素，
-- 两排都取 66 高，并且下沿不能超过最紧的棋盘上沿（屋顶 grid.y=144），否则会抢掉第 1 行格子的点击。
-- 上排 8..74（命中区 7..75），下排（锤子/金币）78..144，中间留 3px。
local FERTILIZER = { x = 1448, y = 8, w = 100, h = 66 }
local HAMMER = { x = 1438, y = 78, w = 120, h = 66 }
local GOLD = config.money_hud
-- 铲子/手套在暂停胶囊左侧；卡槽最多 11 张（到 x=1456）不打架。
-- 图标用 黏土原画切片（build/clay/fx/shovel、build/clay/fx/glove），由 battle_00 预载。
local GLOVE = { x = 1564, y = 8, w = 100, h = 66 }
local SHOVEL = { x = 1680, y = 8, w = 100, h = 66 }
local PAUSE = { x = 1796, y = 8, w = 100, h = 66 }
local BAR = { x = 1240, y = 1028, w = 380, h = 28 }
local WAVE = { w = 216, h = 44, dx = 0, dy = -62 }
-- 玩法美术（太阳/割草机）仍在 build/clay/fx，进战斗包；卡框与 HUD 其它元素自绘。
-- 太阳是三层叠图（Sun3+Sun2+Sun1），见 src/view/sun.lua。
local SUN_SIZE = SUN.icon_size

local MASK_STEPS = 20
-- 冷却/阳光不足的遮罩：半透明深棕（不能直接用不透明的 c.ink）
local MASK_COLOR = 0x8c3a1b0c
-- 遮罩按「已充能进度」从卡片底部往上长；cd 是剩余时间，所以要反过来取进度。
local function cooldown_mask_step(cd, recharge)
	if not recharge or recharge <= 0 then
		return MASK_STEPS
	end
	local k = math.ceil((1 - math.max(0, cd) / recharge) * MASK_STEPS)
	return math.max(1, math.min(MASK_STEPS, k))
end
Hud.cooldown_mask_step = cooldown_mask_step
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
	-- 触达兜底向下长时，命中区下沿夹在棋盘上沿之上（见 hit_box）
	local board = level.board
	self.hit_bottom = (board and (board.top or board.y)) or 155
	self.iz = level.mode == "iz"
	self.overlay_alpha = 0
	self.visuals = {}       -- kind -> { art = id, w, h } / { rig = Rig } / false（确认无外观）
	-- IZ 的卡组是僵尸（花阳光放僵尸），普通关是植物
	self.deck = (self.iz and level.izZombies) or level.card_slots or level.deck
	local belt_capacity = level.conveyor and level.conveyor.capacity
	self.compact_cards = belt_capacity and belt_capacity > 10
	self.card_w = self.compact_cards and 78 or CARD_W
	self.card_gap = self.compact_cards and 6 or CARD_GAP
	self.card_inner_w = self.card_w - ART_X * 2

	local c = theme.colors

	-- 有容量的传送带按满槽留宽，同时给右侧工具留出空间。左端的圆角画到屏幕外，
	-- 只留右端圆弧收边，不横跨整条战场（见 PANEL_R 的注释）。
	local slots = belt_capacity or math.max(6, math.min(10, #(self.deck or {})))
	if level.clay then slots = #self.deck end
	self.panel_w = CARD_X + slots * (self.card_w + self.card_gap) - self.card_gap + PANEL_TAIL
	self.top_bar = theme.chunk(self.panel_w + PANEL_R, TOP_BAR_H, c.cream_hi, PANEL_R)
	self.top_glow = quad.quad(self.panel_w - PANEL_R - 16, 10, c.header_hi)
	self.top_edge = quad.quad(self.panel_w - PANEL_R - 16, 1, c.border)

	-- 阳光胶囊：奶油底 + 深棕描边 + 黄色太阳
	self.sun = theme.frame(SUN.x, SUN.y, SUN.w, SUN.h, c.cream, SUN.h / 2)
	self.sun_fallback = quad.quad(56, 56, c.sun)

	-- 暂停胶囊：青柠底
	self.pause = theme.frame(PAUSE.x, PAUSE.y, PAUSE.w, PAUSE.h, c.lime, PAUSE.h / 2)

	-- 铲子/手套：未选中用奶油底，选中换成青柠；手套冷却时压半透明遮罩。
	-- 冒险按通关进度开手套。挑战关缺省冷却按 10s 算（build.lua）。
	self.shovel_btn = theme.frame(SHOVEL.x, SHOVEL.y, SHOVEL.w, SHOVEL.h, c.cream, SHOVEL.h / 2)
	self.shovel_on = theme.frame(SHOVEL.x, SHOVEL.y, SHOVEL.w, SHOVEL.h, c.lime, SHOVEL.h / 2)
	self.show_glove = not self.iz and level.glove_enabled ~= false
	if self.show_glove then
		self.glove_btn = theme.frame(GLOVE.x, GLOVE.y, GLOVE.w, GLOVE.h, c.cream, GLOVE.h / 2)
		self.glove_on = theme.frame(GLOVE.x, GLOVE.y, GLOVE.w, GLOVE.h, c.lime, GLOVE.h / 2)
		self.glove_dim = theme.chunk(GLOVE.w, GLOVE.h, MASK_COLOR, GLOVE.h / 2)
	end
	if level.fertilizer_interval and not level.fertilizer_on_field then
		local b = FERTILIZER
		self.fertilizer_icon = sprites.known("fx_clay_equipment_fertilizer") and "fx_clay_equipment_fertilizer" or nil
		self.fertilizer_btn = theme.frame(b.x, b.y, b.w, b.h, c.cream, b.h / 2)
		self.fertilizer_on = theme.frame(b.x, b.y, b.w, b.h, c.lime, b.h / 2)
	end
	if level.hammer_enabled then
		self.hammer_icon = sprites.known("fx_clay_hammer") and "fx_clay_hammer" or nil
		local b = HAMMER
		self.hammer_btn = theme.frame(b.x, b.y, b.w, b.h, c.cream, b.h / 2)
		self.hammer_on = theme.frame(b.x, b.y, b.w, b.h, c.lime, b.h / 2)
	end
	if level.money then
		self.coffee_icon = sprites.known("fx_clay_coffee_1") and "fx_clay_coffee_1" or nil
		local b = GOLD
		self.gold_btn = theme.frame(b.x, b.y, b.w, b.h, c.cream, b.h / 2)
		self.gold_on = theme.frame(b.x, b.y, b.w, b.h, c.yellow, b.h / 2)
	end

	-- 种子卡：薄荷圆角卡 + 奶油立绘槽 + 黄色价签胶囊
	self.card_rim = theme.chunk(self.card_w + 2, CARD_H + 2, c.border, CARD_R + 1)
	self.card_bg = theme.chunk(self.card_w, CARD_H, c.mint_hi, CARD_R)
	self.card_art = theme.chunk(self.card_inner_w, ART_H, c.cream, 10)
	self.sel_ring = theme.chunk(self.card_w + 10, CARD_H + 10, c.primary, CARD_R + 5)
	self.cost_rim = theme.chunk(self.card_inner_w + 4, COST_H + 4, c.ink, (COST_H + 4) / 2)
	self.cost_bg = theme.pill(self.card_inner_w, COST_H, c.yellow)
	if level.card_slots then
		self.secondary_badge = theme.pill(BADGE_W, BADGE_H, c.yellow)
	end

	-- 波次进度：棕底胶囊槽 + 青柠胶囊填充（轨道用深棕：青柠/奶油只有 1.3:1，
	-- 色弱或灰度下看不出进度；青柠/深棕 7.3:1）
	self.bar = theme.bar(BAR.w, BAR.h, { track = c.header, fill = c.lime })
	self.wave = theme.frame(BAR.x + WAVE.dx, BAR.y + WAVE.dy, WAVE.w, WAVE.h, c.cream,
		WAVE.h / 2)

	self.clay_style = level.clay or sprites.known("fx_clay_side_PeaShooter_1")
	if self.clay_style then
		local clay = require "src.ui.clay"
		self.top_bar = clay.tile(self.panel_w + PANEL_R, TOP_BAR_H + 8, "wood", 32)
		self.sun = clay.fixed(SUN.x, SUN.y, SUN.w, SUN.h, "cream", 52)
		self.pause = clay.fixed(PAUSE.x, PAUSE.y, PAUSE.w, PAUSE.h, "leaf", 28)
		self.shovel_btn = clay.fixed(SHOVEL.x, SHOVEL.y, SHOVEL.w, SHOVEL.h, "cream")
		self.glove_btn = clay.fixed(GLOVE.x, GLOVE.y, GLOVE.w, GLOVE.h, "cream")
		self.shovel_on = clay.fixed(SHOVEL.x, SHOVEL.y, SHOVEL.w, SHOVEL.h, "honey")
		self.glove_on = clay.fixed(GLOVE.x, GLOVE.y, GLOVE.w, GLOVE.h, "honey")
		self.card_bg = clay.tile(self.card_w, CARD_H, "cream", 18)
		self.card_art = theme.chunk(self.card_inner_w, ART_H, 0xfffff1c5, 12)
		self.cost_bg = clay.tile(self.card_inner_w, COST_H, "honey", 12)
		for name, box in pairs { hammer = HAMMER, fertilizer = FERTILIZER, gold = GOLD } do
			if self[name .. "_btn"] then
				self[name .. "_btn"] = clay.fixed(box.x, box.y, box.w, box.h, "cream")
				self[name .. "_on"] = clay.fixed(box.x, box.y, box.w, box.h, "honey")
			end
		end
		-- 冒险的传送带和十卡布局需要保留原波次槽位置。
		local x, y, width = BAR.x, BAR.y, BAR.w
		if level.clay then
			x, y = self.panel_w + 24, 80
			self.wave_bar_pos = { x = x, y = y }
			width = GLOVE.x - x - 24
		end
		self.wave = clay.fixed(x, y + WAVE.dy, WAVE.w, WAVE.h, "cream")
		self.bar = clay.meter(width, BAR.h)
	end
	self.cards = {}
	for i, entry in ipairs(not level.conveyor and self.deck or {}) do
		local slot = level.card_slots and i or nil
		local kind = slot and entry.kind or entry
		local x = CARD_X + (i - 1) * (CARD_W + CARD_GAP)
		local masks = {}
		for k = 1, MASK_STEPS do
			-- 冷却遮罩从卡片底部往上长，圆角跟卡体一致（看起来像液面）
			local kh = math.max(4, math.floor(CARD_H * k / MASK_STEPS))
			masks[k] = theme.chunk(CARD_W, kh, MASK_COLOR, math.min(CARD_R, kh / 2))
		end
		self.cards[i] = {
			kind = kind,
			slot = slot,
			secondary = slot and entry.secondary,
			lesson = slot and entry.lesson,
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

-- 触达兜底（src/ui/touch.lua）：工具/暂停/金币的命中框是按 1920×1080 设计画布写的，
-- 1280×720 下 64 设计像素只有 42.7 逻辑像素、38 只有 25.3。命中区统一加到 Touch.min：
-- 高度不够时向下长，上方紧邻另一排按钮所以不向上长；下沿不能越过棋盘上沿
-- （limit），否则会抢掉第 1 行格子的点击。画面尺寸不动：这些框在顶栏里排得很紧，
-- 一起长大会互相压住，也会把第 1 行植物的头顶压暗。
local function hit_box(box, limit)
	local m = Touch.min
	if m <= 0 then
		return box.x, box.y, box.w, box.h
	end
	local w = math.max(box.w, m)
	local h = math.max(box.h, m)
	local y = box.y
	if limit and y + h > limit then
		y = limit - h
	end
	return box.x - (w - box.w) / 2, y, w, h
end

function Hud:hit_box_of(box)
	return hit_box(box, self.hit_bottom)
end

local function in_box(self, box, x, y)
	local bx, by, bw, bh = self:hit_box_of(box)
	return x >= bx and x < bx + bw and y >= by and y < by + bh
end

function Hud:card_at(x, y, world)
	-- 传送带关：卡位显示的是带上现有的卡，不是固定卡组
	if world and world.conveyor then
		for i, kind in ipairs(world.conveyor.items) do
			local cx = CARD_X + (i - 1) * (self.card_w + self.card_gap)
			if in_box(self, { x = cx, y = CARD_Y, w = self.card_w, h = CARD_H }, x, y) then
				return i, kind
			end
		end
		return nil
	end
	for i, card in ipairs(self.cards) do
		if (not card.lesson or world:card_active(i)) and in_box(self, card, x, y) then
			return i, card.kind
		end
	end
	return nil
end

function Hud:card_list(world)
	if not world.conveyor then
		if not world.pea_lesson and not self.level.practice then
			return self.cards
		end
		local shown = {}
		for _, card in ipairs(self.cards) do
			if not card.lesson or world:card_active(card.slot) then
				shown[#shown + 1] = card
			end
		end
		return shown
	end
	local out = {}
	for i, kind in ipairs(world.conveyor.items) do
		out[i] = {
			kind = kind,
			slot = self.level.adventure and i or nil,
			x = CARD_X + (i - 1) * (self.card_w + self.card_gap),
			y = CARD_Y,
			w = self.card_w,
			h = CARD_H,
		}
	end
	return out
end

function Hud:pause_at(x, y)
	return in_box(self, PAUSE, x, y)
end

function Hud:shovel_at(x, y)
	if self.iz then
		return false
	end
	return in_box(self, SHOVEL, x, y)
end

function Hud:glove_at(x, y)
	if not self.show_glove then
		return false
	end
	return in_box(self, GLOVE, x, y)
end

function Hud:fertilizer_at(x, y)
	return self.fertilizer_btn and in_box(self, FERTILIZER, x, y) or false
end

function Hud:hammer_at(x, y)
	return self.hammer_btn and in_box(self, HAMMER, x, y) or false
end

function Hud:gold_at(x, y)
	return self.gold_btn and in_box(self, GOLD, x, y) or false
end

-- 门禁用（tests/touch_targets.lua）：横版 HUD 里所有可点命中框——暂停 + 工具 + 卡。
function Hud:touch_boxes(world)
	local out = { { key = "pause", box = PAUSE } }
	for _, entry in ipairs(self:tool_list(world, true)) do
		out[#out + 1] = { key = entry.key, box = entry.box }
	end
	for i, card in ipairs(self:card_list(world) or {}) do
		out[#out + 1] = { key = "card" .. i, box = card }
	end
	return out
end

-- 两种布局共用工具的可用性和命令入口；竖版只改变命中框。
function Hud:tool_list(world, potential)
	local out = {}
	local function add(key, box, icon, label, present)
		if present then out[#out + 1] = { key = key, box = box, icon = icon, label = label } end
	end
	add("shovel", SHOVEL, "fx_shovel", nil, not self.iz)
	add("glove", GLOVE, "fx_glove", nil, self.show_glove)
	add("fertilizer", FERTILIZER, self.fertilizer_icon, "battle.fertilizer", self.fertilizer_btn)
	add("hammer", HAMMER, self.hammer_icon, "battle.hammer", self.hammer_btn)
	add("gold_coffee", GOLD, self.coffee_icon, "battle.gold_money", self.gold_btn and (potential or world.gold_tool))
	return out
end

-- 顶栏底色：底板只覆盖阳光胶囊与卡槽（APK 的种子槽是 804×88 的圆角木板）。
-- 世界实体要比这一层更上：原版僵尸头会压过种子槽，见 src/scenes/battle.lua。
function Hud:draw_band(batch)
	self.top_bar:draw(batch, -PANEL_R, 0)
	if not self.clay_style then batch:add(self.top_edge, 0, TOP_BAR_H - 1) end
end

-- 阳光/卡片/暂停：画在世界实体之下（原版僵尸在 HUD 上层），棋盘上的
-- 僵尸/植物/弹道会压过它们。波次进度单独留在上层，见 draw_wave。
-- 阳光飞回动画的终点（HUD 太阳图标中心）；场景层用它做目标点，避免另写一份坐标。
function Hud.sun_target()
	return SUN.icon_x, SUN.icon_y
end

-- 工具按钮内容：官方铲子/手套切片（battle_00 预载），不再做自绘/文字回退。
local function draw_tool_button(batch, sprite, box)
	local id = sprites.get(sprite)
	if not id then
		return
	end
	local w, h = sprites.size(sprite)
	local s = math.min((box.w - 20) / w, (box.h - 14) / h)
	batch:layer(s, box.x + (box.w - w * s) / 2, box.y + (box.h - h * s) / 2)
	batch:add(id, 0, 0)
	batch:layer()
end

-- 阳光数字的候选字号：从大往小挑，保证位数变多时仍然单行、不溢出胶囊。
-- 3 号是 128px 标题，越降越大，不能进候选表。
local SUN_STYLES = { 6, 5, 4, 2 }

-- 战利品动画里 scene.sun_shown 是浮点（world.sun + f.value 累加），直接 tostring 会
-- 显示成 "5090.0"，多一个后缀就折行到第二行、溢出胶囊。这里先取整，再按量宽挑字号。
function Hud.sun_label(sun)
	local str = tostring(math.floor((sun or 0) + 0.5))
	local avail = SUN.w - 110
	local style = SUN_STYLES[1]
	for i = 1, #SUN_STYLES do
		style = SUN_STYLES[i]
		local wpx = text.measure(style, str)
		if not wpx or wpx <= avail then
			break
		end
	end
	return style, str
end

function Hud:draw_top(batch, world, scene)
	local c = theme.colors

	-- 阳光胶囊 + 三层太阳 + 棕色数字
	self.sun:draw(batch)
	if not sun_art.draw(batch, SUN.icon_x, SUN.icon_y, SUN_SIZE) then
		batch:add(self.sun_fallback, SUN.x + 24, SUN.y + (SUN.h - 56) / 2)
	end
	local sun_style, sun_str = Hud.sun_label(scene.sun_shown or world.sun)
	text.draw(batch, sun_style, sun_str, SUN.x + 88, SUN.y, SUN.w - 110, SUN.h, c.text_ink, "l")

	for _, card in ipairs(self:card_list(world)) do
		local def = self:def_of(card.kind)
		if not def then
			goto continue
		end
		local cd = world:cooldown_left(card.kind, card.slot)
		local cost = card.slot and world:plant_price(card.kind, card.slot) or def.cost
		local affordable = world.conveyor ~= nil or (cost and world.sun >= cost and cd <= 0)
		local selected = scene.selected == card.kind and (not card.slot or scene.selected_slot == card.slot)
		-- 选中时整张卡抬起 3px，并在外圈套一枚青柠光环
		local lift = selected and 3 or 0
		local x, y = card.x, card.y - lift

		if selected then
			self.sel_ring:draw(batch, x - 5, y - 5)
		end
		if not self.clay_style then self.card_rim:draw(batch, x - 1, y - 1) end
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

		local name = (world.level.card_names and world.level.card_names[card.kind]) or i18n.unit_name(card.kind, def.name)
		local limit = i18n.lang() == "en" and 10 or 5
		local label = cut(name, limit)
		if self.compact_cards then
			while limit > 1 and (text.measure(2, label) or 0) > card.w do
				limit = limit - 1
				label = cut(name, limit)
			end
		end
		text.draw(batch, 2, label, x, y + 3, card.w, 22, c.text_ink)

		if not self.clay_style then self.cost_rim:draw(batch, x + COST_X - 2, y + COST_Y - 2) end
		self.cost_bg:draw(batch, x + COST_X, y + COST_Y)
		local price = world.conveyor and "-" or tostring(cost)
		if card.secondary then
			self.secondary_badge:draw(batch, x + ART_X, y + ART_Y)
			text.draw(batch, 2, i18n.t "adventure.secondary_badge",
				x + ART_X, y + ART_Y, BADGE_W, BADGE_H, c.text_ink)
		end
		text.draw(batch, #price > 4 and 8 or 1, price,
			x + COST_X, y + COST_Y, self.card_inner_w, COST_H, c.text_ink)

		if cd > 0 and not world.conveyor then
			local recharge = self.level.adventure and Rules.adventure_card_cooldown[card.kind] or def.cd
			local k = cooldown_mask_step(cd, recharge)
			local mask = card.masks and card.masks[k]
			if mask then
				mask:draw(batch, x, y + CARD_H - mask.h)
			end
		elseif not affordable then
			self.dim:draw(batch, x, y)
		end
		::continue::
	end

	-- 铲子/手套（IZ 不显示铲子；移动工具除 IZ 外都显示）
	if not self.iz then
		local active = scene.tool == "shovel"
		;(active and self.shovel_on or self.shovel_btn):draw(batch)
		draw_tool_button(batch, "fx_shovel", SHOVEL)
	end
	if self.show_glove then
		local active = scene.tool == "glove"
		;(active and self.glove_on or self.glove_btn):draw(batch)
		if (world.glove_timer or 0) > 0 then
			self.glove_dim:draw(batch, GLOVE.x, GLOVE.y)
		end
		draw_tool_button(batch, "fx_glove", GLOVE)
	end

	if self.fertilizer_btn then
		local b = FERTILIZER
		local count = world.fertilizer_stock
		local frame = scene.tool == "fertilizer" and self.fertilizer_on or self.fertilizer_btn
		frame:draw(batch)

		local remaining = count > 0 and tostring(count) or ("%ds"):format(math.ceil(world.fertilizer_due - world.time))
		if self.fertilizer_icon then
			draw_tool_button(batch, self.fertilizer_icon, { x = b.x, y = b.y, w = 58, h = b.h })
			text.draw(batch, 2, remaining, b.x + 47, b.y, b.w - 50, b.h, c.text_ink)
		else
			text.draw(batch, 2, i18n.t "battle.fertilizer", b.x, b.y + 5, b.w, 25, c.text_ink)
			text.draw(batch, 2, remaining, b.x, b.y + 29, b.w, 28, c.text_dim)
		end
	end
	if self.hammer_btn then
		local b = HAMMER
		local remaining = math.ceil(world.hammer_ready_at - world.time - 1e-9)
		local caption = remaining > 0 and i18n.t("battle.hammer_time", remaining) or i18n.t "battle.hammer"
		local frame = (scene.tool == "hammer" or world.hammer_strike) and self.hammer_on or self.hammer_btn
		frame:draw(batch)
		if self.hammer_icon and remaining <= 0 then
			draw_tool_button(batch, self.hammer_icon, b)
		else
			text.draw(batch, 2, caption, b.x, b.y, b.w, b.h, theme.colors.text_ink)
		end
	end
	if self.gold_btn and world.gold_tool then
		local b = GOLD
		local frame = scene.tool == "gold_coffee" and self.gold_on or self.gold_btn
		frame:draw(batch)
		local width = b.w
		if self.coffee_icon then
			width = width - 54
			draw_tool_button(batch, self.coffee_icon, { x = b.x + width - 10, y = b.y, w = 60, h = b.h })
		end
		text.draw(batch, 2, i18n.t("battle.gold_money", world.money), b.x, b.y, width, b.h, c.text_ink)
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
	local pos = self.wave_bar_pos or BAR
	self.bar:draw(batch, pos.x, pos.y, self.iz and 0 or world:wave_progress(), true)
	self.wave:draw(batch)
	if self.iz then
		local left = #world.plants
		text.draw(batch, 2, i18n.t("battle.iz_status",
			world.brains or 0, world.brain_total or 0, left),
			pos.x + WAVE.dx, pos.y + WAVE.dy, WAVE.w, WAVE.h, c.text_ink)
		return
	end
	local wave_no = math.min(world.next_wave, #world.level.waves)
	local label = i18n.t("battle.wave", wave_no, #world.level.waves)
	if not world.wave_start_time then
		if world.level.wave_start_plant then
			local kind = world.level.wave_start_plant
			label = i18n.t("adventure.plant_first", i18n.unit_name(kind, Rules.plants[kind].name))
		elseif world.level.wave_start_move then
			label = i18n.t "adventure.move_first"
		end
	end
	text.draw(batch, 2, label,
		pos.x + WAVE.dx, pos.y + WAVE.dy, WAVE.w, WAVE.h, c.text_ink)
end

-- 兼容入口：整层 HUD（top + wave 同一层）。战斗场景分段画，别直接用它。
function Hud:draw(batch, world, scene)
	self:draw_top(batch, world, scene)
	self:draw_wave(batch, world)
end

return Hud
