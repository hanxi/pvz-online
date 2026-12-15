local M = {}
local Fertilizer = require "tests.lib.adventure_fertilizer"

local land_rows = { 2, 5, 1, 6 }
local water_rows = { 3, 4 }

local function threats_by_row(w)
	local nearest, pressure = {}, {}
	local approach = w.board:col_center(11)
	for _, zombie in ipairs(w.zombies) do
		if zombie.state ~= "die" and not zombie.charmed then
			local row = zombie.row
			if not nearest[row] or zombie.x < nearest[row].x then nearest[row] = zombie end
			if zombie.x < approach then pressure[row] = (pressure[row] or 0) + zombie.hp end
		end
	end
	return nearest, pressure
end

local function fire_lane(w, row)
	for col = 1, 10 do
		local p = w:plant_at(col, row)
		if (not p or p.kind == "LilyPad") and w:plant(col, row, "Jalapeno") then return true end
	end
end

local function move_defense(w, row, col, kind)
	if (w.glove_timer or 0) > 0 then return false end
	for _, p in ipairs(w.plants) do
		if p.kind == kind and (p.row ~= row or p.col > col) and w:move_plant(p.col, p.row, col, row) then return true end
	end
	return false
end

function M.picks(stage, replay)
	if replay and stage == 26 then
		return { 3, 4, 21, 31, 37, 43, 44, 45, 47, 39 }
	end
	return { 3, 4, 5, 21, 31, 37, 43, 45, 47, 39 }
end

function M.defend_pick_stage(w, stage)
	local replay = w.level.hammer_enabled
	local submarine_replay = replay and stage == 26
	local kelp_secondary = submarine_replay and 7 or nil
	local board = w.board
	local nearest, pressure = threats_by_row(w)
	if submarine_replay and Fertilizer.available(w) then
		for _, row in ipairs(water_rows) do
			local count = 0
			for _, p in ipairs(w.plants) do
				if p.kind == "CattailPlant" and p.row == row then count = count + 1 end
			end
			if count < 2 then
				for col = 3, 5 do
					local p = w:plant_at(col, row)
					if p and p.kind == "LilyPad" and Fertilizer.use(w, col, row) then return end
					if not p and w:plant(col, row, "LilyPad") then return end
				end
			end
		end
	end
	if submarine_replay then
		-- 割草机已经用完的行先救场，再补其他行的阳光生产。
		for row = 1, 6 do
			local zombie = nearest[row]
			if zombie and w.mowers[row].used and zombie.x < board:col_center(4.3) then
				if fire_lane(w, row) or w:hammer(math.floor(zombie.x), math.floor(zombie.y - board.ch * 0.45)) then return end
				local col = math.max(1, math.floor((zombie.x - board.left) / board.cw))
				if not board:is_water(row, col) and w:plant(col, row, "Squash") then return end
				for col = 3, 6 do
					if w:fire_doom_fume(col, row) then return end
				end
			end
		end
	end
	for _, row in ipairs(land_rows) do
		local p = w:plant_at(1, row)
		if not p and (w:plant(1, row, "SunFlower") or w:plant(1, row, "SunFlower", 2)) then return end
	end
	for row = 1, 6 do
		local z = nearest[row]
		if z and z.x < board:col_center(10.4) then
			local col = math.min(10, math.floor((z.x - board.left) / board.cw) + 1)
			if z.kind == "DriverZombie" or z.kind == "SuperDriver" then
				for cell = col - 1, math.max(1, col - 2), -1 do
					if w:plant(cell, row, "Caltrop") or w:plant(cell, row, "Caltrop", 10) then return end
				end
				if col <= 8 and (move_defense(w, row, col - 1, "Caltrop")
					or move_defense(w, row, col - 1, "SpikeRock") or fire_lane(w, row)) then return end
				if replay and col <= 4 and w:hammer(math.floor(z.x), math.floor(z.y - board.ch * 0.45)) then return end
			elseif z.kind == "SubmarineZombie" then
				for cell = col - 1, math.max(1, col - 2), -1 do
					if w:plant(cell, row, "Tanglekelp") or kelp_secondary and w:plant(cell, row, "Tanglekelp", kelp_secondary)
						or replay and move_defense(w, row, cell, "Tanglekelp") then return end
				end
			end
			if col <= 7 and (pressure[row] > 1000 or col <= 4) then
				for _, r in ipairs({ row, row - 1, row + 1 }) do
					if w:plant(col - 1, r, "CherryBomb") or w:plant(col, r, "CherryBomb") then return end
					if col <= 3 and w:plant(col - 1, r, "DoomShroom") then return end
				end
				if w:plant(col - 1, row, "Squash") or w:plant(col, row, "Squash") then return end
				if col <= 4 and w:hammer(math.floor(z.x), math.floor(z.y - board.ch * 0.45)) then return end
			end
			if col < 9 and (pressure[row] >= 580 or col <= 5) then
				for cell = 3, 6 do
					if w:fire_doom_fume(cell, row) then return end
					if col <= 5 and w:ready_doom_fume(cell, row) == nil then
						local p = w:plant_at(cell, row)
						if p and p.kind == "DoomFume" and Fertilizer.use(w, cell, row) then return end
					end
				end
			end
			if col <= (replay and 7 or 6) and (pressure[row] > 900 or col <= (replay and 4 or 3))
				and fire_lane(w, row) then return end
		end
	end
	for _, row in ipairs(water_rows) do
		local p = w:plant_at(1, row)
		if not p or p.kind == "LilyPad" then
			if w:plant(1, row, "LilyPad") or w:plant(1, row, "SunFlower")
				or w:plant(1, row, "SunFlower", 2) then return end
		end
	end
	local economy_until = submarine_replay and 420 or 180
	local economy_sun = submarine_replay and 150 or 200
	if w.time < economy_until or w.sun >= economy_sun then
		for _, row in ipairs({ 2, 5, 1, 6, 3, 4 }) do
			if w:plant(1, row, "SunFlower") or w:plant(1, row, "SunFlower", 2) then return end
		end
	end
	if submarine_replay then
		-- 水路后排补一列向日葵，维持两张缠绕水草的消耗。
		for _, row in ipairs(water_rows) do
			if not w:plant_at(2, row) and w:plant(2, row, "LilyPad") then return end
			if w:plant(2, row, "SunFlower") or w:plant(2, row, "SunFlower", 2) then return end
		end
	end
	local function prepare(col, row)
		local plant = w:plant_at(col, row)
		if plant and plant.kind == "FumeShroom" then
			return w:plant(col, row, "DoomShroom")
		end
		if board:is_water(row, col) and not plant then
			return w:plant(col, row, "LilyPad")
		end
		return w:plant(col, row, "FumeShroom")
	end
	for _, row in ipairs({ 2, 5, 1, 6, 3, 4 }) do
		local z = nearest[row]
		if z and z.x < board:col_center(9) and (prepare(3, row) or w:fire_doom_fume(3, row)) then return end
	end
	for _, row in ipairs(land_rows) do
		if w:plant(2, row, "SunFlower") or w:plant(2, row, "SunFlower", 2) then return end
	end
	for col = 3, 5 do
		for _, row in ipairs({ 2, 5, 1, 6, 3, 4 }) do
			if w.sun >= (replay and 230 or 270) and prepare(col, row) then return end
		end
	end
	for _, row in ipairs(land_rows) do
		if w:plant(7, row, "Caltrop") or w:plant(6, row, "WallNut") then return end
	end
end

function M.defend_conveyor(w)
	local replay = w.level.hammer_enabled
	local board = w.board
	if Fertilizer.available(w) then
		for _, row in ipairs(land_rows) do
			local rocks
			for _, p in ipairs(w.plants) do
				if p.kind == "SpikeRock" and p.row == row and p.hp >= 150 then rocks = true end
			end
			for col = 10, 5, -1 do
				local p = w:plant_at(col, row)
				if p and p.kind == "Caltrop" and not rocks and Fertilizer.use(w, col, row) then return end
			end
		end
	end
	local nearest, pressure = threats_by_row(w)
	if w:conveyor_has("Jalapeno") then
		for _, center in ipairs({ 2, 5, 3, 4, 1, 6 }) do
			local risk = 0
			for row = math.max(1, center - 1), math.min(6, center + 1) do
				local z = nearest[row]
				if z and z.x < board:col_center(8.5) then risk = risk + pressure[row] end
			end
			if risk > 1500 then
				for col = 1, 7 do
					local p = w:plant_at(col, center)
					if p and p.kind == "ThreePeater" and w:plant(col, center, "Jalapeno") then return end
					if p and p.kind == "DarkThreePeater" and Fertilizer.use(w, col, center) then return end
				end
			end
		end
	end
	for _, z in ipairs(w.zombies) do
		if z.kind == "ElitePaperZombie" and z.scholar_angry and z.state ~= "die"
			and z.x < board:col_center(8) and z.x > board.left then
			local col = math.floor((z.x - board.left) / board.cw) + 1
			if w:plant(col - 1, z.row, "Squash") or w:plant(col, z.row, "Squash") then return end
			if col <= 6 then
				if fire_lane(w, z.row) or w:hammer(math.floor(z.x), math.floor(z.y - board.ch * 0.45)) then return end
				if w:plant(col - 1, z.row, "WallNut") or move_defense(w, z.row, col - 1, "Squash")
					or move_defense(w, z.row, col - 1, "SquashNut")
					or move_defense(w, z.row, col - 1, "TallNut") or move_defense(w, z.row, col - 1, "WallNut") then return end
			end
		end
	end
	for row = 1, 6 do
		local z = nearest[row]
		if z and z.x < board:col_center(10.4) then
			local col = math.min(10, math.floor((z.x - board.left) / board.cw) + 1)
			if z.kind == "DriverZombie" or z.kind == "SuperDriver" then
				if w:plant(col - 1, row, "Caltrop") or w:plant(col, row, "Caltrop") then return end
				if col <= 7 then
					if move_defense(w, row, col - 1, "SpikeRock") or move_defense(w, row, col - 1, "Caltrop")
						or fire_lane(w, row) or w:hammer(math.floor(z.x), math.floor(z.y - board.ch * 0.45)) then return end
				end
			elseif z.in_water and (z.kind == "Dolphinrider" or z.kind == "SubmarineZombie" or col <= 7) then
				if w:plant(col - 1, row, "Tanglekelp") or w:plant(col - 2, row, "Tanglekelp") then return end
				if z.kind == "Dolphinrider" and not z.vaulted and (w:plant(col - 2, row, "WallNut")
					or w:plant(col - 2, row, "LilyPad")) then return end
			end
			if col <= 7 and (pressure[row] > 1000 or col <= 5) then
				if w:plant(col - 1, row, "Squash") or w:plant(col, row, "Squash") then return end
				if fire_lane(w, row) then return end
				if w:plant(col - 1, row, "WallNut") or w:plant(col - 1, row, "LilyPad") then return end
				if col <= 4 and w:hammer(math.floor(z.x), math.floor(z.y - board.ch * 0.45)) then return end
			end
		end
	end
	for _, row in ipairs({ 2, 5, 3, 4, 1, 6 }) do
		for col = 4, 9 do
			local p = w:plant_at(col, row)
			local z = nearest[row]
			if p and (p.kind == "WallNut" or p.kind == "TallNut" or p.kind == "SquashNut")
				and z and z.x < p.x + board.cw * 1.5 then
				if Fertilizer.use(w, col, row) then return end
			end
		end
	end
	if w.level.cattail_unlocked and Fertilizer.available(w) then
		for _, row in ipairs(water_rows) do
			for col = 1, 3 do
				local p = w:plant_at(col, row)
				if p and p.kind == "LilyPad" and Fertilizer.use(w, col, row) then return end
			end
		end
	end
	for _, row in ipairs({ 2, 5, 3, 4, 1, 6 }) do
		local torch_exists
		for col = 4, 8 do
			local p = w:plant_at(col, row)
			if p and p.kind == "ThreeTorch" then torch_exists = true end
		end
		if not torch_exists then
			for col = 7, 4, -1 do
				local p = w:plant_at(col, row)
				if p and p.kind == "ThreePeater" and w:plant(col, row, "TorchWood") then return end
				if p and p.kind == "TorchWood" and w:plant(col, row, "ThreePeater") then return end
			end
		end
	end
	for col = 1, 8 do
		for _, row in ipairs(replay and { 2, 5, 3, 4 } or { 3, 4, 2, 5 }) do
			if col <= 4 and w:plant(col, row, "LilyPad") then return end
			local p = w:plant_at(col, row)
			if p and p.kind == "Tanglekelp" and w:plant(col, row, "ThreePeater") then return end
			if (not p or p.kind == "LilyPad") and board:is_water(row, col) and w:conveyor_has("ThreePeater")
				and w:plant(col, row, "Tanglekelp") then return end
			if w:plant(col, row, "ThreePeater") then return end
		end
	end
	for _, row in ipairs({ 4, 3, 2, 5, 1, 6 }) do
		if not w:plant_at(8, row) or w:plant_at(8, row).kind == "LilyPad" then
			if w:plant(8, row, "TorchWood") or (w:conveyor_has("TorchWood") and w:plant(8, row, "LilyPad")) then return end
		end
	end
	for _, row in ipairs(land_rows) do
		if w:plant(9, row, "Caltrop") or w:plant(8, row, "WallNut") then return end
	end
	for col = 6, 10 do
		for _, row in ipairs(water_rows) do
			if w:plant(col, row, "LilyPad") then return end
		end
	end
	for col = 1, 5 do
		for _, row in ipairs({ 1, 6 }) do
			if w:plant(col, row, "ThreePeater") then return end
		end
	end
	if #w.conveyor.items == w.level.conveyor.capacity then
		for _, kind in ipairs(w.conveyor.items) do
			for col = 10, 6, -1 do
				for row = 1, 6 do
					if w:plant(col, row, kind) then return end
				end
			end
		end
	end
end

return M
