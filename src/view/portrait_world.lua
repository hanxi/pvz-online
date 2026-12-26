-- 纵向战场的地面和效果编排；只读取 World，不改变任何规则、随机数或实体坐标。
local theme = require "src.ui.theme"
local sprites = require "src.view.sprites"
local pq_stream = require "src.view.pq_stream"
local sun_art = require "src.view.sun"
local ClayFX = require "src.view.clay_fx"
local Coin = require "src.view.coin"
local FogArt = require "src.view.fog"
local Rules = require "src.battle.rules"
local Scenes = require "src.core.scenes"
local text = require "src.ui.text"
local i18n = require "src.ui.i18n"
local has_clip, clip = pcall(require, "soluna.material.clip")
local M = {}
local WorldView = {}
WorldView.__index = WorldView

local function icon(batch, name, x, y, size, angle)
	local id = sprites.get(name)
	local w, h = sprites.size(name)
	if not id or w <= 0 or h <= 0 then return false end
	batch:layer(size / math.max(w, h), angle or 0, x, y)
	batch:add(id, -w / 2, -h / 2)
	batch:layer()
	return true
end

-- 外部材质按百分之一量化几何；选整数比再配外层缩放，避免十格累积数像素偏差。
local function geometry_scales(x, y)
	local ratio, best_error, bx, by = y / x, math.huge, 1, 1
	for ix = 1, 255 do
		local iy = math.floor(ix * ratio + 0.5)
		if iy >= 1 and iy <= 255 then
			local error = math.abs(iy / ix - ratio)
			if error < best_error - 1e-12 or math.abs(error - best_error) < 1e-12 and ix > bx then
				best_error, bx, by = error, ix, iy
			end
		end
	end
	return bx / 100, by / 100, x * 100 / bx
end

function M.new(scene, projection)
	local self = setmetatable({ scene = scene, p = projection, assets = scene:visual_assets(), resources = {} }, WorldView)
	local p, b = projection, scene.board
	self.unit = math.min(p.cw, p.ch) / b.ch
	self.tiles = {}
	for row = 1, b.rows do
		for col = 1, b.cols do
			local x, y, w, h = p:cell_rect(col, row)
			local water = b:is_water(row, col)
			local color = water and ((row + col) % 2 == 0 and 0xff4b91a2 or 0xff448397)
				or ((row + col) % 2 == 0 and theme.colors.board or theme.colors.board_alt)
			self.tiles[#self.tiles + 1] = { x = x, y = y,
				fallback = theme.chunk(w - 1, h - 1, color, 0),
				lines = theme.chunk(w - 2, h - 2, 0x10002512, 0) }
		end
	end
	self.grave = theme.chunk(p.cw * 0.42, p.ch * 0.43, 0xff747b83, p.cw * 0.14,
		{ rim = 2, rim_color = 0xff393e48 })
	self.grave_base = theme.chunk(p.cw * 0.55, p.ch * 0.11, 0xff565d67, 6)
	self.crater = theme.pill(p.cw * 0.72, p.ch * 0.34, 0xaa452412)
	self.lava = theme.chunk(p.cw - 6, p.ch - 6, 0x778b3018, 6, { rim = 2, rim_color = 0xffed9348 })
	self.ice_trails = {}
	for i = 1, b.cols do self.ice_trails[i] = theme.chunk(p.cw * 0.34, p.ch * i - 6, 0xa9b9e3f4, 8,
		{ rim = 2, rim_color = 0xcfdfedf5 }) end
	self.link = theme.pill(512, 3, 0xdbffffff)
	local zh = math.min(p.cw, p.ch) * 1.04
	self.ice = theme.chunk(zh * 0.58, zh * 1.02, 0x55bfeaff, zh * 0.1, { rim = 2, rim_color = 0xddffffff })
	self.cold = theme.chunk(zh * 0.52, zh * 0.96, 0x147fd4ff, zh * 0.1, { rim = 2, rim_color = 0x99bfefff })
	self.heat = theme.chunk(zh * 0.52, zh * 0.96, 0x30e84528, zh * 0.1, { rim = 2, rim_color = 0xd0ff7951 })
	self.fertilizer = theme.pill(112, 52, theme.colors.cream)
	self.coin = theme.pill(72, 48, theme.colors.yellow)
	self.zh = zh
	self.fog = scene.world.fog and FogArt.new(b, p) or nil
	self.ground_clip = has_clip and clip.rect(p.w, p.h) or nil
	self.column_clips, self.rise_clips = {}, {}
	if has_clip then
		for col = 1, b.cols do
			self.column_clips[col] = clip.rect(math.ceil(p.w), math.ceil(p.ch))
			self.rise_clips[col] = clip.rect(math.ceil(p.w), math.ceil(math.max(1, 64 + (b.cols - col + 0.82) * p.ch)))
		end
	end
	return self
end

-- 只转置被裁出的地面贴片，人物、HUD、屋檐和房屋不跟着旋转。
function WorldView:background(batch)
	local p, b, scene = self.p, self.p.board, self.scene
	local name = scene.bg_name
	local id = sprites.get(name)
	if not id then name = "bg_" .. Scenes.art_key(b.key); id = sprites.get(name) end
	local _, ih = sprites.size(name)
	if not id then return false end
	local geometry = scene.scene and scene.scene.geometry or "day"
	local art_key = name:sub(4)
	local art_scene = Scenes.get(art_key)
	local anchor = art_key ~= b.key and art_scene and art_scene.art
		or b.art or art_scene and art_scene.art or self.assets.anchors[geometry] or self.assets.anchors.day
	local source_x = anchor.cw and b.cw / anchor.cw or self.assets.art_scale
	local source_y = anchor.ch and b.ch / anchor.ch or source_x
	if geometry == "pool" and not anchor.ch and ih > anchor.y then source_y = b.rows * b.ch / (ih - anchor.y) end
	local metrics = self.bg_metrics
	if not metrics or metrics.id ~= id or metrics.name ~= name then
		local qx, qy, outer = geometry_scales(source_x * p.ch / b.cw, source_y * p.cw / b.ch)
		metrics = { id = id, name = name, x = qx, y = qy, outer = outer }
		self.bg_metrics = metrics
	end
	local qx, qy, outer = metrics.x, metrics.y, metrics.outer
	local stream = pq_stream.sprite(id, { cos_angle = 1, sin_angle = 0, scale_x = qx, scale_y = qy })
	if not stream then return false end
	local function draw(shift)
		local x = p.x - anchor.y * qy * outer - (shift or 0) * p.cw / b.ch
		local y = p.y + p.h + anchor.x * qx * outer
		batch:layer(outer, -math.pi / 2, x, y)
		batch:add(stream, 0, 0)
		batch:layer()
	end
	if has_clip and b.slope_columns and b.slope_columns > 0 then
		-- 屋顶逐原列重排地砖，去掉背景的侧视坡移，逻辑屋顶高度仍由 Board 结算。
		for col = 1, b.cols do
			local _, y = p:cell_rect(col, 1)
			batch:add(self.column_clips[col], p.x, y)
			draw(b:slope_offset(b:col_center(col)))
			batch:add(clip.rect())
		end
	else
		if self.ground_clip then batch:add(self.ground_clip, p.x, p.y) end
		draw()
		if self.ground_clip then batch:add(clip.rect()) end
	end
	return true
end

function WorldView:ground(batch)
	local background = self:background(batch)
	for _, tile in ipairs(self.tiles) do
		local shape = background and tile.lines or tile.fallback
		shape:draw(batch, tile.x + 1, tile.y + 1)
	end
	local p, world, b = self.p, self.scene.world, self.p.board
	for _, cell in ipairs(world.level.lava_cells or {}) do
		local x, y = p:cell_rect(cell.col, cell.row)
		self.lava:draw(batch, x + 3, y + 3)
	end
	for _, feature in pairs(world.features) do
		local col, row = feature.col, feature.row
		if feature.kind == "grave" or feature.kind == "crater" then
			local x, y = p:foot(b:col_center(col), b:row_bottom(row))
			local actors = self.scene.actors
			if not (actors and actors.clay and actors:draw_clay_feature(batch, world, feature, x, y, p.cw, p.ch)) then
				if feature.kind == "grave" then
					y = y - p.ch * 0.12
					self.grave:draw(batch, x - self.grave.w / 2, y - self.grave.h)
					self.grave_base:draw(batch, x - self.grave_base.w / 2, y - self.grave_base.h)
				else
					local left, top = p:cell_rect(col, row)
					self.crater:draw(batch, left + p.cw * 0.14, top + p.ch * 0.45)
				end
			end
		elseif feature.kind == "ice" then
			local previous = world:feature_at(col - 1, row)
			if not previous or previous.kind ~= "ice" then
				local last = col
				for next_col = col + 1, b.cols do
					local next_cell = world:feature_at(next_col, row)
					if not next_cell or next_cell.kind ~= "ice" then break end
					last = next_col
				end
				local x, y = p:cell_rect(last, row)
				self.ice_trails[last - col + 1]:draw(batch, x + p.cw * 0.33, y + 3)
			end
		end
	end
	local unit = math.min(p.cw, p.ch) * 1.25 / 1.35
	for _, drop in ipairs(self.scene.pole_drops) do
		for _, piece in ipairs(self.assets.poles) do
			local x, y = p:foot(drop.x + piece.dx * b.cw * 1.25 / 1.35,
				drop.y - b:slope_offset(drop.x))
			local w, h = sprites.size(piece.art)
			icon(batch, piece.art, x, y, math.max(w, h) * unit / 100, -math.pi / 2)
		end
	end
end

function WorldView:magnet_links(batch)
	local world, p = self.scene.world, self.p
	world:magnet_links(function(a, b)
		local x, y = p:foot(a.x, a.y)
		local tx, ty = p:foot(b.x, b.y)
		y, ty = y - self.zh * 0.44, ty - self.zh * 0.44
		local dx, dy = tx - x, ty - y
		batch:layer(math.sqrt(dx * dx + dy * dy) / 512, math.atan(dy, dx), x, y)
		self.link:draw(batch, 0, -1.5)
		batch:layer()
	end)
end

function WorldView:projectiles(batch)
	local world, p, b, scene = self.scene.world, self.p, self.p.board, self.scene
	for _, shot in ipairs(world.projectiles) do
		local x, y
		if shot.row then
			local ground = b:row_bottom(shot.row)
			x, y = p:elevated(shot.x, ground, ground - shot.y)
		else
			-- 豌豆雷的环形散射沿地面跨行，没有固定路线或抛物高度。
			x, y = p:surface_point(shot.x, shot.y)
		end
		if shot.launch_id then
			x, y = scene.actors:shot_position(world, shot, x, y, p)
		end
		local name, size, angle = ClayFX.projectile(self.assets, shot, true)
		if shot.kind == "sun_pea" then
			sun_art.draw(batch, x, y, 26)
		elseif shot.kind == "cherry" and not self.assets.clay then
			scene.bullet_cherry:draw(batch, x - 11, y - 11)
		elseif shot.kind == "trident" then
			local direction = (shot.angle or math.pi) - math.pi / 2
			if not self.assets.clay or not icon(batch, self.assets.equipment.trident, x, y, 64, direction) then
				batch:layer(1, direction, x, y)
				scene.trident_shaft:draw(batch, -28, -2.5)
				for prong = -1, 1 do scene.trident_prong:draw(batch, 11, prong * 6 - 2) end
				batch:layer()
			end
		elseif not icon(batch, name, x, y, size, angle) then
			batch:add(shot.kind == "snow" and scene.bullet_snow or scene.bullet_pea, x - 10, y - 10)
		end
	end
	for _, bomb in ipairs(world.kirov_bombs) do
		local height = b:physics_y(bomb.x, b:row_bottom(bomb.row)) - bomb.y
		local x, y = p:elevated(bomb.x, b:row_bottom(bomb.row), height)
		if not self.assets.clay or not icon(batch, self.assets.equipment.bomb, x, y, 38) then
			scene.kirov_bomb:draw(batch, x - 16, y - 13)
		end
	end
	for _, ball in ipairs(world.rolling_balls) do
		if ball.life > 0 then
			local x, y = p:elevated(ball.x, ball.y, b.ch * 0.45)
			local radius = math.min(p.cw, p.ch) * 0.32
			icon(batch, self.assets.rolling[ball.kind], x, y, radius * 2, ball.x / (b.cw * 0.32))
		end
	end
end

function WorldView:effects(batch)
	local p, b, scene = self.p, self.p.board, self.scene
	for _, particle in ipairs(scene.dirt) do
		local ground = particle.world_ground_y or particle.ground_y - b:slope_offset(particle.x)
		local x, y = p:foot(particle.x, ground, particle.ground_y - particle.y)
		local w, h = sprites.size(particle.art)
		local age = particle.t / particle.life
		local scale = particle.scale * self.unit * (age > 0.72 and 1 - 0.55 * (age - 0.72) / 0.28 or 1)
		icon(batch, particle.art, x, y, math.max(w, h) * scale, particle.rot)
	end
	for _, effect in ipairs(scene.fx) do
		local ground = effect.ground_y or b:row_bottom(math.max(1, math.min(b.rows, math.ceil((effect.y - b.top) / b.ch))))
		local height = ground - effect.y + b:slope_offset(effect.x)
		local x, y = p:elevated(effect.x, ground, height)
		if effect.surface then x, y = p:surface_point(effect.x, effect.y - b:slope_offset(effect.x)) end
		local age = effect.t / effect.life
		if effect.kind == "lantern_laser" then
			local tx, ty = p:elevated(effect.end_x, ground, height)
			local dx, dy = tx - x, ty - y
			batch:layer(math.sqrt(dx * dx + dy * dy) / scene.lantern_beam.w, math.atan(dy, dx), x, y)
			scene.lantern_beam:draw(batch, 0, -scene.lantern_beam.h / 2)
			batch:layer()
		elseif effect.kind == "hit_burst" then
			local art = effect.cfg.art
			local index = math.min(#art, math.floor(age * effect.morph * #art) + 1)
			icon(batch, art[index], x, y, effect.cfg.size * (1 - age) * self.unit)
		else
			local frames = self.assets.effects[effect.kind]
			if frames and age >= 0 then
				local name = frames[math.min(#frames, math.floor(age * #frames) + 1)]
				local w, h = sprites.size(name)
				local scale = (effect.scale or 1) * self.unit
				if effect.kind == "muzzle" then scale = scale * (1 - 0.45 * age)
				elseif effect.kind == "explode" then scale = scale * (1 + 0.8 * age) end
				icon(batch, name, x, y, math.max(w, h) * scale,
					self.assets.clay and effect.kind == "muzzle" and -math.pi / 2 or nil)
			end
		end
	end
end

function WorldView:equipment_position(part)
	local ground = part.start_y or part.y
	local x, y = self.p:surface_point(part.x, ground, ground - part.y)
	-- 竖版下防线在战场下沿之外：被割草机推到房子一侧的掉落物会落到卡牌栏底下，
	-- 玩家既看不见也点不到。夹回战场内侧，绘制与拾取都按这个位置走。
	local p = self.p
	local left, right = p.x + p.cw * 0.5, p.x + p.w - p.cw * 0.5
	local top, bottom = p.y + p.ch * 0.5, p.y + p.h - p.ch * 0.5
	local clamped = false
	if x < left then x, clamped = left, true elseif x > right then x, clamped = right, true end
	if y < top then y, clamped = top, true elseif y > bottom then y, clamped = bottom, true end
	return x, y, clamped
end

function WorldView:equipment_icon(batch, part, x, y)
	if part.kind == "fertilizer" and not self.assets.equipment.fertilizer then
		self.fertilizer:draw(batch, x - 56, y - 26)
		text.draw(batch, 8, i18n.t "battle.fertilizer", x - 56, y - 26, 112, 52, theme.colors.text_ink)
	else icon(batch, self.assets.equipment[part.kind], x, y, 72) end
end

function WorldView:equipment(batch)
	local world, p, b = self.scene.world, self.p, self.p.board
	for _, part in ipairs(world.equipment) do
		if not part.held_by and (part.kind == "fertilizer" or part.life >= 4 or math.floor(part.life * 6) % 2 == 0) then
			local x, y = self:equipment_position(part)
			self:equipment_icon(batch, part, x, y)
		end
	end
	for _, plant in pairs(world.ladders) do
		local x, y = p:foot(plant.x, plant.y)
		icon(batch, self.assets.equipment.ladder, x, y - math.min(p.cw, p.ch) * 0.35,
			math.min(p.cw, p.ch) * 0.7)
	end
	local rise = world.grave_rise
	if rise then
		local remaining = math.max(0, 1 - (world.time - rise.at) / Rules.grave_rise.duration)
		local depth = b.ch * Rules.grave_rise.depth_in_rows * remaining
		for _, item in ipairs(rise.items) do
			local col = math.max(1, math.min(b.cols, math.floor((item.x - b.left) / b.cw) + 1))
			if has_clip then batch:add(self.rise_clips[col], p.x, p.y - 64) end
			local x, y = p:foot(item.x, b:row_bottom(item.row), -depth)
			self.scene.actors:draw_ghost(batch, item.kind, x, y, true, self.zh)
			if has_clip then batch:add(clip.rect()) end
		end
	end
end

function WorldView:statuses(batch)
	local world, p, b = self.scene.world, self.p, self.p.board
	for _, zombie in ipairs(world.zombies) do
		local height = zombie.state ~= "die" and zombie.big_jump_height and zombie.big_jump_height * b.ch / b:unity_row_height()
			or zombie.state == "thrown" and zombie.imp_height * b.ch / b:unity_row_height()
			or zombie.state ~= "die" and zombie.squash_launch_height and zombie.squash_launch_height * b.cw / 1.35 or 0
		local x, y = p:foot(zombie.x, b:zombie_shadow_y(zombie), height)
		y = y - (zombie.flying and 26 * self.zh / 190 or 0)
		if zombie.state ~= "die" then
			local shape = (zombie.freeze_timer or 0) > 0 and self.ice
				or zombie.cold and (zombie.slow_timer or 0) > 0 and self.cold or zombie.red_heat and self.heat
			if shape then shape:draw(batch, x - shape.w / 2, y - shape.h) end
			if (zombie.butter_timer or 0) > 1e-9 then
				icon(batch, self.assets.projectiles.butter, x, y - self.zh * 0.76, 34)
			end
		end
		if zombie.bungi_col and zombie.state ~= "die" then icon(batch, self.assets.equipment.target or "p16676", x, y - p.ch * 0.45, 64) end
	end
	for _, plant in ipairs(world.plants) do
		if plant.wet_until then
			local x, y = p:foot(plant.x, plant.y)
			icon(batch, "fx_particles_splash_2", x, y, 36)
		end
	end
end

function WorldView:fog_overlay(batch)
	if self.fog and self.scene.world.fog then FogArt.draw(batch, self.fog, self.scene.world.fog, self.scene.world.time) end
end

function WorldView:resource(sun)
	local record = self.resources[sun.id]
	if record then return record end
	local b = self.p.board
	local sky = not sun.vy and sun.y < b.top - 20
	local ground = (sun.ty or sun.y) + b.ch * 0.5
	if not sky then
		local nearest, distance
		for _, plant in ipairs(self.scene.world.plants) do
			local def = Rules.plants[plant.kind]
			local dx, dy = math.abs(plant.x - sun.x), math.abs(plant.y - sun.y)
			local d = dx + dy * 0.25
			if def and def.archetype == "producer" and dx < b.cw * 0.75 and dy < b.ch * 2
				and (not distance or d < distance) then nearest, distance = plant, d end
		end
		local row = math.max(1, math.min(b.rows, math.ceil(((sun.ty or sun.y) - b.top) / b.ch)))
		ground = nearest and nearest.y or b:row_bottom(row)
	end
	record = { ground = ground, sky = sky }
	self.resources[sun.id] = record
	return record
end

function WorldView:sun_position(sun)
	local b, p = self.p.board, self.p
	local record = self:resource(sun)
	local height = (sun.ty or sun.y) - (sun.auto_scale and b:screen_y(sun.x, sun.y) or sun.y)
	if sun.auto_scale and not sun.vy then
		-- 逻辑追踪与入账保持原样，只把剩余距离投到新的 HUD 目标。
		local cfg = require "src.config"
		local target = sun.coin and cfg.money_hud or cfg.sun_hud
		local tx, ty = sun.coin and target.x + target.w / 2 or target.icon_x,
			sun.coin and target.y + target.h / 2 or target.icon_y
		local dx, dy = (sun.x - tx) * 1.35 / b.cw, (b:screen_y(sun.x, sun.y) - ty) * b:unity_row_height() / b.ch
		local distance = math.sqrt(dx * dx + dy * dy)
		if not record.fly then
			local x, y = p:elevated(sun.x, record.ground, height)
			if record.sky then x, y = p.x + ((sun.id % b.rows) + 0.5) * p.cw, p.y - 64 end
			record.fly = { x = x, y = y, distance = math.max(0.001, distance) }
		end
		local hx, hy = 96, 88
		local view = self.scene.portrait_view
		if view then hx, hy = view.hud:resource_target(sun.coin) end
		local ratio = math.max(0, math.min(1, distance / record.fly.distance))
		return hx + (record.fly.x - hx) * ratio, hy + (record.fly.y - hy) * ratio
	end
	return p:elevated(sun.x, record.ground, height)
end

function WorldView:suns(batch, screen_space)
	local seen = {}
	for _, sun in ipairs(self.scene.world.suns) do
		seen[sun.id] = true
		local record = self:resource(sun)
		local in_screen = (sun.auto_scale and not sun.vy or record.sky) and true or false
		if in_screen == (screen_space == true) then
			local x, y = self:sun_position(sun)
			if sun.coin then
				if not (self.assets.clay and Coin.draw(batch, sun, self.scene.world.time, x, y)) then
					self.coin:draw(batch, x - 36, y - 24)
					text.draw(batch, 8, tostring(sun.value), x - 36, y - 24, 72, 48, theme.colors.text_ink)
				end
			else
				local scale = sun.auto_scale and sun.auto_scale / Rules.adventure_sun.scales[Rules.sky_sun_value] or 1
				if not sun_art.draw(batch, x, y, 76 * scale) then batch:add(self.scene.sun_bg, x - 26, y - 26) end
			end
		end
	end
	for id in pairs(self.resources) do if not seen[id] then self.resources[id] = nil end end
end

return M
