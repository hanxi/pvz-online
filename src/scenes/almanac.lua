-- 图鉴复用战斗数值、卡面和关卡目录，融合资料由离线配表提供。
local text = require "src.ui.text"
local Button = require "src.ui.button"
local theme = require "src.ui.theme"
local i18n = require "src.ui.i18n"
local Rules = require "src.battle.rules"
local Save = require "src.save"
local Adventure = require "src.modes.adventure"
local Build = require "src.modes.build"
local Actors = require "src.view.actors"
local Catalog = require "src.data.catalog"
local assets = require "src.boot.assets"
local Common = require "src.scenes.meta_common"

local M = { portrait_layout = true }

local COLS, ROWS_PER_PAGE = 6, 4
local PAGE_SIZE = COLS * ROWS_PER_PAGE
local GRID_X, GRID_Y = 132, 336
local CARD_W, CARD_H, GAP = 250, 112, 10
local RECIPES_PER_PAGE = 5

local FILTERS = {
	plant = { "all", "输出", "生产", "控制", "防御", "辅助", "一级植物", "二级植物", "超级植物", "究极植物", "巨型植物", "塔防植物", "衍生植物" },
	zombie = { "all", "普通僵尸", "防具僵尸", "武器僵尸", "机械僵尸", "原型僵尸", "融合僵尸", "精英僵尸", "旅行僵尸", "地面", "水路", "空中" },
}
local SOURCE = { plant = Rules.plants, zombie = Rules.zombies }
local ROLES = {
	plant = { "usePlant", "prePlant", "izPlants" },
	zombie = { "izZombies", "zombiesToAppear" },
}

function M:preload()
	if not assets.enabled then
		return nil
	end
	local files, bundles = {}, { "cards" }
	-- 关节贴图随公共战斗包加载。复制文件列表，避免污染共享清单。
	if require("src.view.sprites").known("fx_joint_stem") then
		local stream = assets.stream()
		if stream then bundles[#bundles + 1] = stream.common end
	end
	for _, name in ipairs(bundles) do
		for _, file in ipairs(assets.bundle_files(name)) do files[#files+1] = file end
	end
	return assets.make_need(files, bundles, i18n.t "almanac.loading")
end

local function name_of(id, def)
	return i18n.unit_name(id, def and def.name or id)
end

local function localized(value)
	local key = "almanac.facet." .. value
	local label = i18n.t(key)
	return label == key and value or label
end

local function join(values)
	local parts = {}
	for _, value in ipairs(values or {}) do
		local part = value:match("^%s*(.-)%s*$")
		if part ~= "" then
			parts[#parts + 1] = localized(part)
		end
	end
	return table.concat(parts, " · ")
end

local function contains(values, target)
	for _, value in ipairs(values or {}) do
		if value == target then
			return true
		end
	end
	return false
end

local function trim(value)
	return ((value or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

local function shown(value)
	if type(value) ~= "number" then
		return "—"
	end
	local integer = math.tointeger(value)
	return integer and tostring(integer) or (("%.3f"):format(value):gsub("0+$", ""):gsub("%.$", ""))
end

local function sun(cost)
	if type(cost) == "number" and cost < 0 then
		return i18n.t("almanac.gain", shown(-cost))
	end
	return i18n.t("almanac.cost", shown(cost))
end

local function details_for(row, kind)
	local def, info = row.def, row.info
	local facts, wiki = {}, {}
	local function add(lines, key, value)
		if value and value ~= "" then
			lines[#lines + 1] = i18n.t("almanac." .. key, value)
		end
	end

	add(facts, "hp", shown(def.body or def.hp))
	if kind == "plant" then
		facts[#facts + 1] = sun(def.cost)
		add(facts, "cooldown", shown(def.cd))
		if def.interval and def.interval > 0 and (def.sun or 0) > 0 then
			facts[#facts + 1] = i18n.t("almanac.production", shown(def.interval), shown(def.sun))
		elseif def.dmg and def.dmg > 0 then
			add(facts, "attack", shown(def.dmg))
			if def.archetype == "shooter" and def.interval and def.interval > 0 then
				add(facts, "attack_interval", shown(def.interval))
			end
		end
	else
		if (def.armor or 0) > 0 then
			facts[#facts + 1] = i18n.t("almanac.armor", shown(def.armor1), shown(def.armor2))
		end
		add(facts, "attack", shown(def.dmg))
		add(facts, "speed", shown(def.speedCells))
		if def.cost and def.cost > 0 then
			add(facts, "iz_cost", shown(def.cost))
		end
		if def.water_form then
			add(facts, "water_form", name_of(def.water_form, Rules.zombies[def.water_form]))
		end
	end

	add(wiki, "environment", info.environment and localized(info.environment) or join(info.planting))
	for _, value in ipairs({ join(info.kinds), join(def.tags), trim(info.attackType or info.damageType) }) do
		if value ~= "" then
			wiki[#wiki + 1] = localized(value)
		end
	end
	add(wiki, "target", trim(info.targetRange))
	add(wiki, "area", trim(info.damageArea))
	add(wiki, "special_damage", trim(info.specialDamage))
	add(wiki, "resist", trim(info.resist))
	add(wiki, "aliases", join(info.aliases))
	return facts, wiki
end

local function recipe_name(unit)
	if unit.id then
		return name_of(unit.id, SOURCE[unit.kind][unit.id])
	end
	return unit.name
end

local function recipe_rows(recipes, row, kind, outgoing, evolve)
	local out = {}
	if kind == "plant" then
		local upgrades = {}
		for base, products in pairs(evolve) do
			for product in pairs(products) do
				if Rules.plants[base] and Rules.plants[product]
					and (outgoing and base == row.id or not outgoing and product == row.id) then
					upgrades[#upgrades + 1] = name_of(base, Rules.plants[base]) .. " + "
						.. name_of(product, Rules.plants[product])
				end
			end
		end
		table.sort(upgrades)
		for _, value in ipairs(upgrades) do
			out[#out + 1] = { title = value, note = i18n.t "almanac.upgrade" }
		end
	end
	for _, recipe_id in ipairs(row.info.recipes or {}) do
		local recipe = recipes[recipe_id]
		local result = recipe.result
		local show = not outgoing and result.kind == kind and result.id == row.id
		local materials = {}
		for _, material in ipairs(recipe.materials) do
			materials[#materials + 1] = recipe_name(material)
			show = show or (outgoing and material.kind == kind and material.id == row.id)
		end
		if show then
			local separator = recipe.ordered and " → " or " + "
			out[#out + 1] = {
				title = table.concat(materials, separator) .. "  =  " .. recipe_name(result),
				note = i18n.t(recipe.ordered and "almanac.ordered" or "almanac.reference"),
			}
		end
	end
	return out
end

-- 先找可亲手使用的关，再找预置或出怪候选，文案取对应角色。
local function find_example(kind, id)
	for _, field in ipairs(ROLES[kind]) do
		local mode = field:sub(1, 2) == "iz" and "customIZ" or "level"
		for _, stage in ipairs(Catalog.stages(mode) or {}) do
			local detail = Catalog.stage_detail(stage.id) or {}
			for _, item in ipairs(detail[field] or {}) do
				if (type(item) == "table" and item.id or item) == id then
					-- IZ 教程原始卡池可能超过 HUD 的槽位上限。
					local level = field == "izZombies" and Build.plan(stage.id)
					if field ~= "izZombies" or level and contains(level.izZombies, id) then
						return stage, field
					end
					break
				end
			end
		end
	end
end

local function nav_button(x, y, w, label, click)
	return Button.new {
		x = x, y = y, w = w, h = 48, label = label, style = 2,
		color = theme.colors.mint, active_color = theme.colors.primary,
		active_text = theme.colors.text_light, on_click = click,
	}
end

function M:enter(app, params)
	Common.setup(self)
	self.tab, self.page, self.filter = "plant", 1, 1
	self.selected, self.rows_cache, self.filter_open = nil, nil, false
	self.data = Catalog.raw "almanac" or {}
	self.evolve = (Catalog.raw "evolve" or {}).next or {}
	self.card_bg = theme.tile(CARD_W, CARD_H, theme.colors.cream, 16)
	self.card_hover = theme.tile(CARD_W, CARD_H, theme.colors.lime, 16)
	self.filter_card = theme.card(132, 336, 1548, 310, theme.colors.cream_hi)
	self.detail_art = theme.card(132, 330, 350, 482, theme.colors.mint_hi)
	self.detail_body = theme.card(510, 330, 1272, 482, theme.colors.cream_hi)
	self.actors = Actors.new({ cell_h = 56 })
	self.detail_actors = Actors.new({ cell_h = 180 })
	self.adventure_unlocks = {}
	for _, card in ipairs(Adventure.cards(0)) do
		self.adventure_unlocks[card.kind] = 0
	end
	local stage = Adventure.resume(0)
	while stage do
		for _, reward in ipairs(Adventure.rewards(stage) or {}) do
			if Rules.plants[reward] and self.adventure_unlocks[reward] == nil then
				self.adventure_unlocks[reward] = stage
			end
		end
		stage = Adventure.next_stage(stage)
	end

	self.tab_plants = nav_button(132, 268, 180, i18n.t "almanac.plants", function()
		self:switch_tab("plant")
	end)
	self.tab_zombies = nav_button(326, 268, 180, i18n.t "almanac.zombies", function()
		self:switch_tab("zombie")
	end)
	self.filter_btn = nav_button(920, 268, 300, self:filter_name(), function()
		self.filter_open = not self.filter_open
		self.layout_dirty = true
	end)
	self.prev_btn = nav_button(1432, 854, 70, "‹", function() self:flip(-1) end)
	self.next_btn = nav_button(1680, 854, 70, "›", function() self:flip(1) end)
	self.buttons = { self.tab_plants, self.tab_zombies, self.filter_btn, self.prev_btn, self.next_btn }
	local list_back = Common.back(self, app, "main_menu")
	self.list_buttons = self.buttons
	self.filter_buttons = {}
	for kind, filters in pairs(FILTERS) do
		local buttons = { self.tab_plants, self.tab_zombies, self.filter_btn, list_back }
		for i, value in ipairs(filters) do
			local x = 160 + ((i - 1) % 5) * 298
			local y = 364 + ((i - 1) // 5) * 84
			local title = value == "all" and i18n.t "almanac.all" or localized(value)
			buttons[#buttons + 1] = nav_button(x, y, 270, title, function()
				self.filter, self.filter_open, self.page, self.hover = i, false, 1, nil
				self.layout_dirty = true
				if self.meta_list then self.meta_list.scroll = 0 end
			end)
		end
		self.filter_buttons[kind] = buttons
	end

	local function section(key, x, width)
		return nav_button(x, 268, width, i18n.t("almanac." .. key), function()
			self.detail_section, self.recipe_page = key, 1
			self.layout_dirty = true
			if self.meta_list then self.meta_list.scroll = 0 end
		end)
	end
	self.overview_btn = section("overview", 510, 182)
	self.obtain_btn = section("obtain", 706, 230)
	self.combine_btn = section("combine", 950, 230)
	self.recipe_prev = nav_button(1432, 854, 70, "‹", function() self:flip(-1) end)
	self.recipe_next = nav_button(1680, 854, 70, "›", function() self:flip(1) end)
	self.detail_back = nav_button(116, 848, 200, i18n.t "almanac.back_to_units", function()
		self:close_detail()
	end)
	self.play_btn = nav_button(1536, 854, 246, i18n.t "almanac.play", function()
		if self.example then
			Save.mark_play(self.example.id)
			app:switch("battle", {
				stage_id = self.example.id,
				almanac_return = { tab = self.tab, filter = self.filter, unit = self.selected },
			})
		end
	end)
	self.all_buttons = {}
	local seen = {}
	local function include(buttons)
		for _, b in ipairs(buttons) do
			if not seen[b] then seen[b] = true; self.all_buttons[#self.all_buttons + 1] = b end
		end
	end
	include(self.list_buttons)
	for _, buttons in pairs(self.filter_buttons) do include(buttons) end
	include { self.overview_btn, self.obtain_btn, self.combine_btn, self.recipe_prev,
		self.recipe_next, self.detail_back, self.play_btn }
	if params and params.unit and FILTERS[params.tab] then
		self.tab = params.tab
		self.filter = FILTERS[self.tab][params.filter] and params.filter or 1
		for index, row in ipairs(self:rows()) do
			if row.id == params.unit then
				self.page = (index - 1) // PAGE_SIZE + 1
				self:open_detail(row)
				break
			end
		end
	end
	self:relayout(app)
end

function M:relayout(app)
	self.buttons = self.all_buttons
	local height = app.canvas and app.canvas.dh or 1080
	local content_h = math.ceil(PAGE_SIZE / 2) * 184 + 20
	if self.detail then
		content_h = self.detail_section == "overview" and
			300 + #self.facts * 96 + #self.wiki * 128 + (self.example and 128 or 0)
			or 300 + math.min(RECIPES_PER_PAGE, #self[self.detail_section]) * 200
	elseif self.filter_open then content_h = math.ceil(#FILTERS[self.tab] / 2) * 132 + 36 end
	Common.relayout(self, app, content_h, { top = 396, bottom = height - 316 })
	if self.portrait then
		self.portrait_bg = theme.tile(384, 164, theme.colors.cream, 16)
		self.portrait_hover = theme.tile(384, 164, theme.colors.lime, 16)
		self.tab_plants:set_bounds(48, 260, 248, 112)
		self.tab_zombies:set_bounds(316, 260, 248, 112)
		self.filter_btn:set_bounds(584, 260, 268, 112)
		self.back_button:set_bounds(48, height - 150, 384, 112)
		self.prev_btn:set_bounds(456, height - 150, 176, 112)
		self.next_btn:set_bounds(656, height - 150, 196, 112)
		for _, buttons in pairs(self.filter_buttons) do
			for i = 5, #buttons do
				local b = buttons[i]
				b.scroll_item = true
				b:set_bounds(48 + ((i - 5) % 2) * 408, 408 + ((i - 5) // 2) * 132, 384, 112)
			end
		end
		for i, b in ipairs { self.overview_btn, self.obtain_btn, self.combine_btn } do
			b:set_bounds(48 + (i - 1) * 268, 260, 248, 112)
		end
		self.detail_back:set_bounds(48, height - 150, 384, 112)
		self.play_btn:set_bounds(456, height - 150, 396, 112)
		self.recipe_prev:set_bounds(456, height - 150, 176, 112)
		self.recipe_next:set_bounds(656, height - 150, 196, 112)
		for _, b in ipairs(self.all_buttons) do b.style = 4 end
	end
	self.buttons = self:visible_buttons()
	self.layout_dirty, self.card_press = nil, nil
end

function M:switch_tab(kind)
	if self.tab ~= kind then
		self.tab, self.page, self.filter, self.hover = kind, 1, 1, nil
		self.filter_open = false
		self.layout_dirty = true
		if self.meta_list then self.meta_list.scroll = 0 end
	end
end

function M:filter_name()
	local filter = FILTERS[self.tab][self.filter]
	local label = filter == "all" and i18n.t "almanac.all" or localized(filter)
	return i18n.t("almanac.filter", label)
end

function M:rows()
	local key = table.concat({ self.tab, self.filter, i18n.lang() }, ":")
	if self.rows_cache and self.rows_cache.key == key then
		return self.rows_cache.rows
	end
	local rows, filter = {}, FILTERS[self.tab][self.filter]
	local source = self.data[self.tab .. "s"] or {}
	for id, def in pairs(SOURCE[self.tab]) do
		if def.id == id or not def.id then
			local info = source[id] or {}
			if filter == "all" or info.fusionTier == filter
				or (info.environment and info.environment:find(filter, 1, true))
				or contains(info.kinds, filter) or contains(def.tags, filter) then
				local order = self.tab == "plant" and (self.adventure_unlocks[id] or math.huge)
					or (info.fusionTier == "原型僵尸" and 0 or 1)
				rows[#rows + 1] = { id = id, def = def, info = info, name = name_of(id, def), order = order }
			end
		end
	end
	table.sort(rows, function(a, b)
		if a.order ~= b.order then
			return a.order < b.order
		end
		if a.name == b.name then
			return a.id < b.id
		end
		return a.name < b.name
	end)
	self.rows_cache = { key = key, rows = rows }
	return rows
end

function M:pages()
	return math.max(1, math.ceil(#self:rows() / PAGE_SIZE))
end

function M:page_rows()
	local rows, out = self:rows(), {}
	local first = (self.page - 1) * PAGE_SIZE + 1
	for i = first, math.min(#rows, first + PAGE_SIZE - 1) do
		out[#out + 1] = rows[i]
	end
	return out
end

function M:open_detail(row)
	self.layout_dirty = true
	if self.meta_list then self.meta_list.scroll = 0 end
	self.selected, self.detail = row.id, row
	self.detail_section, self.recipe_page = "overview", 1
	self.facts, self.wiki = details_for(row, self.tab)
	self.obtain = recipe_rows(self.data.recipes or {}, row, self.tab, false, self.evolve)
	self.combine = recipe_rows(self.data.recipes or {}, row, self.tab, true, self.evolve)
	self.example, self.example_role = find_example(self.tab, row.id)
	if self.tab == "plant" then
		local unlocked = self.adventure_unlocks[row.id]
		if unlocked then
			self.facts[#self.facts + 1] = unlocked == 0 and i18n.t "almanac.adventure_starter"
				or i18n.t("almanac.adventure_reward", unlocked)
		end
	end
end

function M:close_detail()
	self.selected, self.detail, self.hover = nil, nil, nil
	self.layout_dirty = true
	if self.meta_list then self.meta_list.scroll = 0 end
end

function M:recipe_pages()
	return math.max(1, math.ceil(#self[self.detail_section] / RECIPES_PER_PAGE))
end

function M:flip(delta)
	if self.meta_list then self.meta_list.scroll = 0 end
	if not self.detail then
		self.page = math.max(1, math.min(self:pages(), self.page + delta))
		self.hover = nil
	elseif self.detail_section ~= "overview" then
		self.recipe_page = math.max(1, math.min(self:recipe_pages(), self.recipe_page + delta))
	end
end

function M:visible_buttons()
	if not self.detail then
		if self.filter_open then
			return self.filter_buttons[self.tab]
		end
		return self.list_buttons
	end
	local buttons = { self.overview_btn, self.obtain_btn, self.combine_btn, self.detail_back }
	if self.detail_section == "overview" then
		if self.example then
			buttons[#buttons + 1] = self.play_btn
		end
	elseif self:recipe_pages() > 1 then
		buttons[#buttons + 1] = self.recipe_prev
		buttons[#buttons + 1] = self.recipe_next
	end
	return buttons
end

local function card_at(x, y)
	local dx, dy = x - GRID_X, y - GRID_Y
	local pitch_x, pitch_y = CARD_W + GAP, CARD_H + GAP
	local col, row = dx // pitch_x, dy // pitch_y
	if col >= 0 and col < COLS and row >= 0 and row < ROWS_PER_PAGE
		and dx % pitch_x < CARD_W and dy % pitch_y < CARD_H then
		return row * COLS + col + 1
	end
end

function M:portrait_card_at(x, y)
	local dx, dy = x - 48, y - 408
	local col, row = dx // 408, dy // 184
	if col >= 0 and col < 2 and row >= 0 and row < PAGE_SIZE / 2
		and dx % 408 < 384 and dy % 184 < 164 then return row * 2 + col + 1 end
end

function M:mouse_move(app, x, y)
	if self.portrait then
		self.buttons = self:visible_buttons()
		Common.mouse_move(self, x, y)
		if self.card_press and self.meta_list.drag and self.meta_list.drag.moved then self.card_press.moved = true end
		local inside = y >= self.meta_list.top and y < self.meta_list.bottom
		self.hover = inside and not self.detail and not self.filter_open and self:portrait_card_at(x, y + self.meta_list.scroll) or nil
		return
	end
	for _, b in ipairs(self:visible_buttons()) do
		b:mouse_move(x, y)
	end
	self.hover = not self.detail and card_at(x, y) or nil
end

function M:mouse_button(app, button, state, x, y)
	if self.portrait then
		self.buttons = self:visible_buttons()
		local list = self.meta_list
		local inside = y >= list.top and y < list.bottom
		if button == 0 and state == 1 and inside then
			self.card_press = { index = self:portrait_card_at(x, y + list.scroll), x = x, y = y }
		end
		if Common.mouse_button(self, button, state, x, y) then return end
		if button == 0 and state == 0 then
			local press = self.card_press
			self.card_press = nil
			local index = inside and self:portrait_card_at(x, y + list.scroll)
			if not self.detail and not self.filter_open and press and press.index == index and not press.moved
				and math.abs(x - press.x) < 24 and math.abs(y - press.y) < 24 then
				local row = index and self:page_rows()[index]
				if row then self:open_detail(row) end
			end
		end
		return
	end
	for _, b in ipairs(self:visible_buttons()) do
		if b:mouse_button(button, state, x, y) then
			return
		end
	end
	if button == 0 and state == 1 and not self.detail and not self.filter_open then
		local index = card_at(x, y)
		local row = index and self:page_rows()[index]
		if row then
			self:open_detail(row)
		end
	end
end

function M:mouse_scroll(app, y)
	if y == nil then y = app end
	if self.portrait then return Common.mouse_scroll(self, y) end
	if y ~= 0 then
		self:flip(y > 0 and -1 or 1)
	end
end

function M:key(app, keycode, state)
	if state ~= 1 then
		return
	end
	if keycode == 256 then
		if self.detail then
			self:close_detail()
		elseif self.filter_open then
			self.filter_open = false
			self.layout_dirty = true
		else
			app:switch "main_menu"
		end
	elseif self.detail and keycode >= 49 and keycode <= 51 then
		local buttons = { self.overview_btn, self.obtain_btn, self.combine_btn }
		buttons[keycode - 48].on_click()
	elseif keycode == 257 and not self.detail and not self.filter_open then
		local row = self:page_rows()[self.keyboard_index or 1]
		if row then self:open_detail(row) end
	elseif keycode == 70 and not self.detail then
		self.filter_open, self.layout_dirty = not self.filter_open, true
	elseif not self.detail and not self.filter_open and keycode >= 262 and keycode <= 265 then
		local cols = self.portrait and 2 or COLS
		local delta = keycode == 262 and 1 or keycode == 263 and -1 or keycode == 264 and cols or -cols
		self.keyboard_index = math.max(1, math.min(#self:page_rows(), (self.keyboard_index or 1) + delta))
		self.hover = self.keyboard_index
		if self.portrait then
			local y = 408 + ((self.keyboard_index - 1) // 2) * 184
			local list = self.meta_list
			if y < list.top + list.scroll then list.scroll = math.max(0, y - list.top) end
			if y + 164 > list.bottom + list.scroll then list.scroll = math.min(list.max, y + 164 - list.bottom) end
		end
	elseif keycode == 259 then
		self:flip(-1)
	elseif keycode == 258 then
		self:flip(1)
	end
end

local function draw_page(batch, page, pages)
	text.draw(batch, 2, ("%d / %d"):format(page, pages), 1510, 862, 160, 30, theme.colors.text_ink)
end

function M:draw_list(batch)
	local c = theme.colors
	local rows = self:page_rows()
	for i, row in ipairs(rows) do
		local col, line = (i - 1) % COLS, (i - 1) // COLS
		local x, y = GRID_X + col * (CARD_W + GAP), GRID_Y + line * (CARD_H + GAP)
		local background = self.hover == i and self.card_hover or self.card_bg
		background:draw(batch, x, y)
		text.draw(batch, 8, row.name, x + 14, y + 8, 158, 52, c.text_ink, "l")
		local plant = self.tab == "plant"
		local value = plant and sun(row.def.cost) or i18n.t("almanac.hp_total", shown(row.def.hp))
		text.draw(batch, 2, value, x + 14, y + 62, 148, 28, c.text_dim, "l")
		self.actors:draw_ghost(batch, row.id, x + 198, y + 92, not plant, 62)
	end
	if #rows == 0 then
		text.draw(batch, 1, i18n.t "meta.empty", GRID_X, 520, 1550, 44, c.text_dim)
	end
	draw_page(batch, self.page, self:pages())
end

function M:draw_detail(batch, t)
	local c = theme.colors
	local row = self.detail
	self.detail_art.draw(batch)
	self.detail_body.draw(batch)
	text.draw(batch, 5, row.name, 150, 352, 314, 128, c.text_ink)
	self.detail_actors:draw_specimen(batch, row.id, 307, 704, self.tab == "zombie", 174, t or 0)
	local classification = join({ row.info.fusionTier or "", row.info.rarity or "" })
	text.draw(batch, 8, classification, 150, 720, 314, 56, c.text_dim)
	text.draw(batch, 2, row.id, 150, 777, 314, 24, c.text_dim)

	if self.detail_section == "overview" then
		for i, value in ipairs(self.facts) do
			text.draw(batch, 4, value, 544, 356 + (i - 1) * 59, 540, 48, c.text_ink, "l")
		end
		for i, value in ipairs(self.wiki) do
			text.draw(batch, 8, value, 1100, 348 + (i - 1) * 56, 646, 54, c.text_ink, "l")
		end
		if self.example then
			text.draw(batch, 1, i18n.level_name(self.example) .. " · " .. i18n.t("almanac." .. self.example_role),
				348, 858, 1150, 38, c.text_ink, "l")
		end
		return
	end

	local recipes = self[self.detail_section]
	if #recipes == 0 then
		text.draw(batch, 1, i18n.t "almanac.no_recipes", 544, 370, 1180, 40, c.text_dim, "l")
	end
	local start = (self.recipe_page - 1) * RECIPES_PER_PAGE
	for i = 1, RECIPES_PER_PAGE do
		local recipe = recipes[start + i]
		if recipe then
			local y = 348 + (i - 1) * 88
			text.draw(batch, 1, recipe.title, 544, y, 1190, 46, c.text_ink, "l")
			text.draw(batch, 2, recipe.note, 544, y + 47, 1190, 28, c.text_dim, "l")
		end
	end
	if self:recipe_pages() > 1 then
		draw_page(batch, self.recipe_page, self:recipe_pages())
	end
end

function M:draw_portrait(batch, t)
	local c = theme.colors
	if self.detail then
		self.overview_btn.active = self.detail_section == "overview"
		self.obtain_btn.active = self.detail_section == "obtain"
		self.combine_btn.active = self.detail_section == "combine"
	else
		self.page = math.min(self.page, self:pages())
		self.tab_plants.active, self.tab_zombies.active = self.tab == "plant", self.tab == "zombie"
		self.filter_btn.label = self:filter_name()
	end
	Common.begin_list(self, batch)
	if self.detail then
		local row = self.detail
		text.draw(batch, 5, row.name, 72, 408, 540, 96, c.text_ink, "l")
		self.detail_actors:draw_specimen(batch, row.id, 744, 628, self.tab == "zombie", 184, t or 0)
		text.draw(batch, 8, join { row.info.fusionTier or "", row.info.rarity or "" }, 72, 524, 540, 72, c.text_dim, "l")
		text.draw(batch, 8, row.id, 72, 608, 540, 48, c.text_dim, "l")
		local y = 688
		if self.detail_section == "overview" then
			for _, value in ipairs(self.facts) do text.draw(batch, 4, value, 72, y, 756, 88, c.text_ink, "l"); y = y + 96 end
			for _, value in ipairs(self.wiki) do text.draw(batch, 4, value, 72, y, 756, 120, c.text_dim, "l"); y = y + 128 end
			if self.example then
				text.draw(batch, 4, i18n.level_name(self.example) .. " · " .. i18n.t("almanac." .. self.example_role),
					72, y, 756, 120, c.text_ink, "l")
			end
		else
			local recipes = self[self.detail_section]
			local start = (self.recipe_page - 1) * RECIPES_PER_PAGE
			if #recipes == 0 then text.draw(batch, 4, i18n.t "almanac.no_recipes", 72, y, 756, 88, c.text_dim, "l") end
			for i = 1, RECIPES_PER_PAGE do
				local recipe = recipes[start + i]
				if recipe then
					text.draw(batch, 4, recipe.title, 72, y, 756, 136, c.text_ink, "l")
					text.draw(batch, 8, recipe.note, 72, y + 144, 756, 48, c.text_dim, "l")
					y = y + 200
				end
			end
		end
	elseif self.filter_open then
		for i, b in ipairs(self.filter_buttons[self.tab]) do
			if i > 4 then b.active = i - 4 == self.filter; b:draw(batch, t) end
		end
	else
		local rows = self:page_rows()
		for i, row in ipairs(rows) do
			local x, y = 48 + ((i - 1) % 2) * 408, 408 + ((i - 1) // 2) * 184
			;(self.hover == i and self.portrait_hover or self.portrait_bg):draw(batch, x, y)
			text.draw(batch, 4, row.name, x + 16, y + 12, 244, 76, c.text_ink, "l")
			text.draw(batch, 8, self.tab == "plant" and sun(row.def.cost) or i18n.t("almanac.hp_total", shown(row.def.hp)),
				x + 16, y + 96, 244, 48, c.text_dim, "l")
			self.actors:draw_ghost(batch, row.id, x + 314, y + 136, self.tab ~= "plant", 96)
		end
	end
	Common.end_list(self, batch)
	for _, b in ipairs(self:visible_buttons()) do if not b.scroll_item then b:draw(batch, t) end end
	local page, pages = self.page, self:pages()
	if self.detail then page, pages = self.recipe_page, self.detail_section == "overview" and 1 or self:recipe_pages() end
	if not self.filter_open then
		text.draw(batch, 4, ("%d / %d"):format(page, pages), 48, self.view_h - 264, 804, 48, c.text_ink)
	end
end

function M:frame(app, t)
	if self.layout_dirty then self:relayout(app) end
	local batch = app.batch
	Common.frame(self, batch, i18n.t "menu.almanac", i18n.t("almanac.count", #self:rows()))
	if self.portrait then return self:draw_portrait(batch, t) end
	if self.detail then
		self.overview_btn.active = self.detail_section == "overview"
		self.obtain_btn.active = self.detail_section == "obtain"
		self.combine_btn.active = self.detail_section == "combine"
		self:draw_detail(batch, t)
	else
		self.page = math.min(self.page, self:pages())
		self.tab_plants.active = self.tab == "plant"
		self.tab_zombies.active = self.tab == "zombie"
		self.filter_btn.label = self:filter_name()
		if self.filter_open then
			self.filter_card.draw(batch)
			for i, button in ipairs(self.filter_buttons[self.tab]) do
				if i > 4 then
					button.active = i - 4 == self.filter
				end
			end
		else
			self:draw_list(batch)
		end
	end
	for _, b in ipairs(self:visible_buttons()) do
		b:draw(batch, t)
	end
end

return M
