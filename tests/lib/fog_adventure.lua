
local Fertilizer = require "tests.lib.adventure_fertilizer"
local Adventure = require "src.modes.adventure"

-- 只用已选卡、合法落点和已解锁的工具推进整场战斗。
local dry_rows = { 2, 5, 1, 6 }
local all_rows = { 2, 5, 1, 6, 3, 4 }
local wet = { 3, 4 }

local M = {}

function M.picks(stage, replay)
	local wanted = {
		PeaShooter = true, SunFlower = true, CherryBomb = true, FumeShroom = true,
		DoomShroom = true, LilyPad = true, Tanglekelp = true, SmallPuff = true, Jalapeno = true,
	}
	local secondary = { SunFlower = true }
	if stage == 32 and replay then
		wanted.PeaShooter, wanted.SmallPuff = nil, nil
		wanted.Cactus, wanted.Magnetshroom = true, true
	end
	if stage == 30 or stage == 31 then
		wanted.PeaShooter, wanted.CherryBomb, wanted.SmallPuff = nil, nil, nil
		wanted.SeaShroom, wanted.Cactus = true, true
		secondary.Cactus = true
		if replay then wanted.Jalapeno, wanted.Blover = nil, true end
	end
	local picks = {}
	local cleared = stage - 1 + (replay and 45 or 0)
	for index, card in ipairs(Adventure.cards(cleared, stage, false)) do
		if wanted[card.kind] and (not card.secondary or secondary[card.kind]) then
			picks[#picks + 1] = index
		end
	end
	return picks
end

local function defend(world, stage, replay, secondary)
	local sunflower_secondary = secondary.SunFlower
	local board = world.board
	local front, air, pressure = {}, {}, {}
	for _, z in ipairs(world.zombies) do
		if z.state ~= "die" and not z.charmed and z.x > board.left then
			local row = z.row
			if not front[row] or z.x < front[row].x then front[row] = z end
			if z.flying and (not air[row] or z.x < air[row].x) then air[row] = z end
			if z.x < board:col_center(10.7) then pressure[row] = (pressure[row] or 0) + z.hp end
		end
	end
	local function place(col, row, kind)
		local p = world:plant_at(col, row)
		if not p and board:is_water(row, col) and kind ~= "SeaShroom" and kind ~= "Tanglekelp" then
			return world:plant(col, row, "LilyPad")
		end
		return world:plant(col, row, kind)
	end
	local function hammer(z)
		return world:hammer(math.floor(z.x), math.floor(z.y - board.ch * 0.45))
	end
	for _, row in ipairs(all_rows) do
		local z = air[row]
		if z and z.x < board:col_center(10.5) then
			if stage == 31 and z.x < board:col_center(8) then
				for col = 6, 8 do
					if world:plant(col, 2, "Blover") or world:plant(col, 5, "Blover") then return end
				end
				if z.x < board:col_center(5) and hammer(z) then return end
				if board:is_water(row, 2) and z.x > board:col_center(2.5)
					and world.sun >= 150 and place(2, row, "Cactus") then return end
			end
			if stage == 32 and z.x < board:col_center(5.5) then
				if hammer(z) then return end
				for c = 7, 10 do
					if place(c, row, "Jalapeno") then return end
				end
				local col = math.max(1, (z.x - board.left) // board.cw + 1)
				for _, r in ipairs({ row, row - 1, row + 1 }) do
					if world:plant(col, r, "CherryBomb") or world:plant(col - 1, r, "CherryBomb") then return end
				end
				for c = 1, 5 do
					if board:col_center(c) < z.x and world:plant(c, row, "DoomShroom") then return end
				end
			end
			if replay and stage == 32 and z.kind == "KirovZombie" then
				for col = 2, 7 do
					if board:col_center(col) >= z.x then break end
					local plant = world:plant_at(col, row)
					if plant and plant.kind == "Cactus" and world:plant(col, row, "Magnetshroom") then return end
				end
			end
			local cover
			for _, p in ipairs(world.plants) do
				if p.row == row and (p.kind == "Cactus" or p.kind == "LanternCactus") and p.x < z.x then
					cover = true
					break
				end
			end
			if not cover then
				-- 用僵尸前方的空格补防空，后排已种满后仍可用较靠右的格子。
				for col = 1, board.cols do
					if board:col_center(col) >= z.x then break end
					if world.sun >= 125 or world:plant_at(col, row) then
						if place(col, row, "Cactus") then return end
						if secondary.Cactus and world:plant(col, row, "Cactus", secondary.Cactus) then return end
					end
				end
				if z.x < board:col_center(8) then
					for col = 4, 8 do
						if world:plant(col, 2, "Blover") or world:plant(col, 5, "Blover") then return end
					end
					if (replay or z.x < board:col_center(6)) and hammer(z) then return end
				end
				if world.sun < 125 and z.x < board:col_center(6) then return end
			end
		end
	end
	if replay and stage == 32 and Fertilizer.available(world) then
		for _, row in ipairs(wet) do
			for col = 2, 4 do
				local p = world:plant_at(col, row)
				if p and p.kind == "LilyPad" and Fertilizer.use(world, col, row) then return end
				if not p and world:plant(col, row, "LilyPad") then return end
			end
		end
	end
	for _, row in ipairs(dry_rows) do
		if not world:plant_at(1, row) and (world:plant(1, row, "SunFlower")
			or sunflower_secondary and world:plant(1, row, "SunFlower", sunflower_secondary)) then return end
	end
	if stage == 31 and world.sun >= 200 then
		-- 水路预留防空格，避免海蘑菇占满左侧后只能用锤子击落。
		for _, row in ipairs(wet) do
			if place(2, row, "Cactus") then return end
		end
	end
	for _, row in ipairs(all_rows) do
		local z = front[row]
		if z and z.x < board:col_center(10.5) then
			local col = math.max(1, math.min(10, (z.x - board.left) // board.cw + 1))
			if z.in_water and z.x < board:col_center(7) and (col <= 5 or z.hp >= 420) then
				if world:plant(col - 1, row, "Tanglekelp") or world:plant(col - 2, row, "Tanglekelp") then return end
			end
			if col <= 8 and ((pressure[row] or 0) >= 550 or col <= 5) then
				for cell = 2, 6 do
					if world:fire_doom_fume(cell, row) then return end
				end
			end
			if col <= 6 and ((pressure[row] or 0) > 700 or col <= 4) then
				for _, r in ipairs({ row, row - 1, row + 1 }) do
					if world:plant(col - 1, r, "CherryBomb") or world:plant(col, r, "CherryBomb") then return end
				end
				if col <= 4 and hammer(z) then return end
				if (stage == 31 or replay and stage == 30) and col <= 5 and board:is_water(row, col) and hammer(z) then return end
				if board:is_water(row, col - 1) and world:plant(col - 1, row, "LilyPad") then return end
			end
			if col <= 5 then
				for cell = 4, 9 do
					if world:plant(cell, row, "Jalapeno") then return end
					if col <= (stage == 30 and 4 or 3) and world:plant(cell, row, "DoomShroom") then return end
				end
			end
		end
	end
	if stage == 31 or stage == 30 and replay then
		for _, row in ipairs(wet) do
			for col = 1, 3 do
				local p = world:plant_at(col, row)
				if not p and (stage ~= 31 or col ~= 2) and world:plant(col, row, "SeaShroom")
					or p and p.kind == "SeaShroom" and world:plant(col, row, "SunFlower") then return end
			end
		end
		for _, row in ipairs(wet) do
			local z = front[row]
			if z and not z.flying and z.x < board:col_center(8) then
				for col = 2, 5 do
					if not world:plant_at(col, row) and world:plant(col, row, "LilyPad") then return end
				end
			end
		end
	end
	local function attacker(col, row)
		local p = world:plant_at(col, row)
		if p and p.kind == "FumeShroom" then return world:plant(col, row, "DoomShroom") end
		if p and (p.kind == "PeaShooter" or p.kind == "DoubleShooter" or p.kind == "SplitPea") then
			return world:plant(col, row, "PeaShooter")
		end
		if not p and board:is_water(row, col) then return world:plant(col, row, "LilyPad") end
		return world:plant(col, row, "FumeShroom") or world:plant(col, row, "PeaShooter")
	end
	for _, row in ipairs(all_rows) do
		local z = front[row]
		if z and not z.flying and z.x < board:col_center(8) and attacker(3, row) then return end
	end
	for _, row in ipairs(all_rows) do
		if world.time > 18 and place(1, row, "SunFlower") then return end
	end
	for _, row in ipairs(dry_rows) do
		if world:plant(2, row, "SunFlower") or sunflower_secondary and world:plant(2, row, "SunFlower", sunflower_secondary) then return end
	end
	for _, row in ipairs(all_rows) do
		if world.time >= 27 and attacker(3, row) then return end
	end
	for col = 7, 4, -1 do
		for _, row in ipairs(dry_rows) do
			if world:plant(col, row, "SmallPuff") then return end
		end
		for _, row in ipairs(wet) do
			if world:plant(col, row, "SeaShroom") then return end
		end
	end
	for col = 4, 5 do
		for _, row in ipairs(all_rows) do
			if world.sun >= (stage == 30 and 200 or 125) and attacker(col, row) then return end
		end
	end
end

function M.defense(world, stage, replay)
	local secondary = {}
	for slot, card in ipairs(world.level.card_slots) do
		if card.secondary then secondary[card.kind] = slot end
	end
	return function(w) defend(w, stage, replay, secondary) end
end

return M
