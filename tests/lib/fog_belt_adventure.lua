local Fertilizer = require "tests.lib.adventure_fertilizer"
local Host = require "src.battle.host"
local rows = { 2, 5, 1, 6, 3, 4 }
local dry = { 2, 5, 1, 6 }
local outer_first = { 6, 1, 5, 2, 4, 3 }
local outer_dry = { 6, 1, 5, 2 }
local wet = { 3, 4 }
local first_round_cattails = { 4, 3 }
local rear_columns = { 1, 2, 4, 5, 6, 7, 8, 9 }
local replay_columns = { 2, 4, 5, 6, 7, 8, 9 }
local function defend(w, replay)
	local board = w.board
	-- 外侧路线只能从一侧获得杨桃支援，首周目优先在后排补足火力。
	local rows = replay and rows or outer_first
	local dry = replay and dry or outer_dry
	local front, pressure, miners = {}, {}, {}
	local flying, close, close_count, balloon = 0, 0, 0, false
	local hammer_target, hammer_value
	for _, z in ipairs(w.zombies) do
		if z.state ~= "die" and not z.charmed then
			if not z.flying and not z.underground and not z.moving_right then
				if not front[z.row] or z.x < front[z.row].x then front[z.row] = z end
				if z.x < board:col_center(8) then pressure[z.row] = (pressure[z.row] or 0) + z.hp end
			end
			if z.kind == "MinerZombie" and z.moving_right and not z.underground then miners[z.row] = z end
			if z.flying then
				flying = flying + 1
				if z.kind == "BalloonZombie" and z.x < board:col_center(6.5) then balloon = true end
			elseif not z.underground and z.x < board:col_center(4) and not z.moving_right then
				close = close + z.hp
				close_count = close_count + 1
			end
			if w:can_hammer() and z.x > board.left and z.x < board.right - board.cw * 0.3 and not z.underground then
				local value = 0
				if z.kind == "KirovZombie" and z.x < board:col_center(7) then value = 900 end
				if z.kind == "IronBalloonZombie" and z.x < board:col_center(5) then value = 1300 end
				if z.kind == "SuperJackboxZombie" and z.x < board:col_center(4) then value = 950 end
				if z.kind == "SnowDolphinrider" and z.x < board:col_center(5) and not z.moving_right and not z.whale_jump then
					value = 1600
				end
				if z.x < board:col_center(2.6) and not z.moving_right then value = value + 1600 end
				if value > 0 then
					for _, other in ipairs(w.zombies) do
						if other ~= z and other.state ~= "die" and other.row == z.row and math.abs(other.x - z.x) < board.cw * 0.45 then
							value = value + other.hp
						end
					end
					if not hammer_value or value > hammer_value then hammer_value, hammer_target = value, z end
				end
			end
		end
	end
	for _, row in ipairs(wet) do
		local z = front[row]
		if z and z.kind == "SnowDolphinrider" and not z.whale_jump and z.x < board:col_center(8) then
			local col = (z.x - board.left) // board.cw
			for c = col, math.max(1, col - 2), -1 do
				local p = w:plant_at(c, row)
				if not p and (w:plant(c, row, "SeaShroom") or w:plant(c, row, "LilyPad")) then return end
				if not p and col <= 4 and (w.glove_timer or 0) <= 0 then
					for _, other in ipairs(w.plants) do
						if other.row == 7 - row and (other.kind == "LilyPad" or other.kind == "SeaShroom")
							and w:move_plant(other.col, other.row, c, row) then return end
					end
				end
			end
		end
	end
	if balloon then
		for col = 8, 10 do
			if w:plant(col, 2, "Blover") or w:plant(col, 5, "Blover") then return end
		end
	end
	if close >= 1150 or close_count >= 3 or flying >= 4 and close_count >= 2 then
		for col = 8, 10 do
			if w:plant(col, 2, "IceShroom") or w:plant(col, 5, "IceShroom") then return end
		end
	end
	if hammer_target and (not balloon or hammer_target.kind ~= "BalloonZombie" or hammer_target.x < board:col_center(2))
		and w:hammer(math.floor(hammer_target.x), math.floor(hammer_target.y - board.ch * 0.45)) then return end

	if replay then
		for _, p in ipairs(w.plants) do
			if p.kind == "MagnetStar" then
				for _, part in ipairs(w.equipment) do
					if part.kind == "bucket" and w:pick_equipment(part.id, 1) and w:use_equipment(p.col, p.row, 1) then return end
				end
			end
		end
	end

	-- 首周目优先在下侧水路的后排建立猫尾草，尽早覆盖整片草坪。
	if Fertilizer.available(w) then
		for col = replay and 2 or 1, 6 do
			for _, row in ipairs(replay and wet or first_round_cattails) do
				local support = w:plant_at(col, row)
				if support and support.kind == "LilyPad" and Fertilizer.use(w, col, row) then return end
				if not support and w:plant(col, row, "LilyPad") then return end
			end
		end
	end
	for col = 2, 5 do
		for _, row in ipairs(wet) do
			local p = w:plant_at(col, row)
			if p and p.kind == "CattailPlant" and w:plant(col, row, "Pumpkin") then return end
			if p and p.kind == "SeaShroom" and w:plant(col, row, "Magnetshroom") then return end
		end
	end
	if not replay then
		for _, row in ipairs(dry) do
			local z = front[row]
			if w.mowers[row].used and z and z.x < board:col_center(8) then
				local p = w:plant_at(1, row)
				if not p and w:plant(1, row, "StarFruit") then return end
				if p and p.kind == "StarFruit" and w:plant(1, row, "Pumpkin") then return end
			end
		end
	end
	for _, row in ipairs(dry) do
		local miner = miners[row]
		if miner and miner.x < board:col_center(4) then
			for _, col in ipairs({ 4, 5, 3, 6 }) do
				if w:plant(col, row, "StarFruit") or w:plant(col, row, "Pumpkin") then return end
			end
		end
	end

	for col = 2, 5 do
		for _, row in ipairs(rows) do
			local p = w:plant_at(col, row)
			if p and p.kind == "Cactus" then
				if w:plant(col, row, "Magnetshroom") then return end
			end
			if p and p.kind == "Magnetshroom" and w:plant(col, row, "Cactus") then return end
			if replay and p and p.kind == "Magnetshroom"
				and w:plant(col, row, "StarFruit") then return end
			if p and p.kind == "StarFruit" and row ~= 3 and row ~= 4
				and w:plant(col, row, "Magnetshroom") then return end
		end
	end
	for _, row in ipairs(rows) do
		local z = front[row]
		if z and z.x < board:col_center(8) then
			if z.in_water then
				for col = 7, 2, -1 do
					if board:col_center(col) < z.x and w:plant(col, row, "SeaShroom") then return end
				end
			end
			for _, col in ipairs({ 2, 3, 5, 6, 7 }) do
				local p = w:plant_at(col, row)
				if (not p or p.kind == "LilyPad") and w:plant(col, row, "StarFruit") then return end
				if p and (p.kind == "StarFruit" or p.kind == "MagnetCactus" or p.kind == "CattailPlant")
					and (pressure[row] or 0) > 420 and w:plant(col, row, "Pumpkin") then return end
			end
		end
	end
	for _, col in ipairs(replay and replay_columns or rear_columns) do
		for _, row in ipairs(rows) do
			local p = w:plant_at(col, row)
			if not p or p.kind == "LilyPad" then
				if w:plant(col, row, "StarFruit") then return end
				if col <= 5 and w:plant(col, row, "Cactus") then return end
			end
		end
	end
	for _, row in ipairs(wet) do
		for col = 2, 5 do
			if w:plant(col, row, "LilyPad") then return end
		end
		for _, col in ipairs({ 5, 6, 7, 4, 8, 3 }) do
			if not w:plant_at(col, row) and w:plant(col, row,"SeaShroom") then return end
		end
	end
	for col = 2, 6 do
		for _, row in ipairs(rows) do
			local p = w:plant_at(col, row)
			if p and (p.kind == "CattailPlant" or p.kind == "MagnetCactus" or p.kind == "StarFruit")
				and w:plant(col, row, "Pumpkin") then return end
		end
	end
	for col = 2, 5 do
		for _, row in ipairs(dry) do
			if not w:plant_at(col, row) and w:plant(col, row, "Magnetshroom") then return end
		end
	end
	-- 留着应急卡，用其他卡腾挪传送带空间。
	if #w.conveyor.items >= 6 then
		for _, kind in ipairs(w.conveyor.items) do
			if kind ~= "IceShroom" and kind ~= "Blover" then
				for _, row in ipairs(rows) do
					for col = 7, 10 do
						if w:plant(col, row, kind) then return end
					end
				end
			end
		end
		if #w.conveyor.items >= 12 then
			for col = 8, 10 do
				if w:plant(col, 2, "IceShroom") or w:plant(col, 5, "Blover") then return end
			end
			for _, row in ipairs(dry) do
				local p = w:plant_at(10, row)
				if p and (p.kind == "Plantern" or p.kind == "Pumpkin") and Host.apply_cmd(w, { k = "shovel", col = 10, row = row }) then return end
			end
		end
	end
end

return function(replay)
	return function(w)
		defend(w, replay)
	end
end
