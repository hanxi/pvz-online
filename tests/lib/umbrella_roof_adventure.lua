local Fertilizer = require "tests.lib.adventure_fertilizer"
-- 用坚果伞维持前排，毁灭大喷菇清理成群敌人。
local M = {}
local rows = { 3, 2, 4, 1, 5 }
local front_col, fume_col = 7, 4

function M.cards(replay)
	return {
		SunFlower = true, Umbrellaleaf = true, WallNut = true, Pot = true,
		FumeShroom = true, DoomShroom = true, Jalapeno = true, IceShroom = true,
		Cabbagepult = true, Marigold = replay,
	}
end

local function replay_opening(w, nearest)
	local sun_count = 0
	for _, plant in ipairs(w.plants) do
		if plant.kind == "SunFlower" or plant.kind == "SunNut" or plant.kind == "TwinFlower" then
			sun_count = sun_count + 1
		end
	end
	if sun_count < 3 then
		for _, row in ipairs(rows) do
			if w:plant(2, row, "SunFlower") then return true end
		end
	end
	for _, row in ipairs(rows) do
		local zombie = nearest[row]
		if zombie and zombie.x < w.board:col_center(9.5) then
			for _, col in ipairs({ 4, 3, 6, 2 }) do
				local plant = w:plant_at(col, row)
				if plant and plant.kind == "Cabbagepult" and w:plant(col, row, "Marigold") then return true end
			end
			local covered
			for _, plant in ipairs(w.plants) do
				if plant.row == row and plant.x < zombie.x
					and (plant.kind == "Cabbagepult" or plant.kind == "SilverCabbage" or plant.kind == "GoldCabbage") then
					covered = true
					break
				end
			end
			if not covered or zombie.hp >= 500 and zombie.x < w.board:col_center(5) then
				for _, col in ipairs({ 4, 3, 6, 2, 1 }) do
					if zombie.x > w.board:col_center(col + 0.8) and w:plant(col, row, "Cabbagepult") then return true end
				end
			end
		end
	end
	for _, row in ipairs(rows) do
		if (not nearest[row] or nearest[row].x >= w.board:col_center(3.9)) and w.sun >= (sun_count < 4 and 50 or 100) then
			if w:plant(2, row, "SunFlower") then return true end
			local plant = w:plant_at(2, row)
			if plant and plant.kind == "SunFlower"
				and (w:plant(2, row, "WallNut") or w:plant(2, row, "SunFlower")) then return true end
		end
	end
end

function M.defense(w, replay)
	local board = w.board
	local function open_pot(col, row)
		return not w:plant_at(col, row) and w:plant(col, row, "Pot")
	end
	local function plant_or_pot(col, row, kind, reserve)
		return w:plant(col, row, kind) or w.sun >= reserve and open_pot(col, row)
	end
	local function use_doom(zombies)
		if #zombies < 5 or w.time <= 55 or not w:affordable("DoomShroom") then return end
		local best, target_col, target_row = replay and 3200 or 2700
		for _, row in ipairs(rows) do
			for col = 3, 9 do
				local plant = w:plant_at(col, row)
				if not plant and w.sun >= 150 or plant and plant.kind == "Pot" then
					local score = 0
					for _, zombie in ipairs(zombies) do
						local x = (zombie.x - board:col_center(col)) / board.cw
						if x^2 + (zombie.row - row)^2 <= 2.4^2 then
							score = score + zombie.hp + (zombie.x < board:col_center(fume_col + 1) and 500 or 0)
						end
					end
					if score > best then best, target_col, target_row = score, col, row end
				end
			end
		end
		return target_col and plant_or_pot(target_col, target_row, "DoomShroom", 150)
	end
	return function()
		local zombies, nearest, counts, pressure, rollers, catapults = {}, {}, {}, {}, {}, {}
		for _, zombie in ipairs(w.zombies) do
			if zombie.state ~= "die" and not zombie.charmed and not zombie.bungi_timer then
				local row = zombie.row
				zombies[#zombies + 1] = zombie
				counts[row] = (counts[row] or 0) + 1
				if zombie.x <= board:col_center(front_col + 0.5) then
					pressure[row] = (pressure[row] or 0) + zombie.hp
				end
				if not nearest[row] or zombie.x < nearest[row].x then nearest[row] = zombie end
				if not rollers[row] and zombie.kind == "MachineNutZombie" and not zombie.roll_stopped then
					rollers[row] = zombie
				end
				if zombie.catapult_target and zombie.state == "shoot" then
					catapults[zombie.catapult_target.row] = zombie.catapult_target
				end
			end
		end

		-- 挡在车前的花盆可能已被篮球打掉。先在远离碾压路线的后排留出辣椒落点。
		for _, zombie in ipairs(zombies) do
			if zombie.kind == "CatapultZombie" and zombie.basketballs <= 2 and w.mowers[zombie.row].used
				and w:cooldown_left("Jalapeno") <= 0 and w.sun < 150 then return end
		end
		if w:affordable("Jalapeno") then
			for _, row in ipairs(rows) do
				local zombie = nearest[row]
				if zombie and zombie.kind == "CatapultZombie" and zombie.basketballs == 0
					and zombie.x <= board:col_center(4.6) then
					for col = 1, 3 do
						if plant_or_pot(col, row, "Jalapeno", 150) then return end
					end
					for col = 1, 3 do
						local plant = w:shovel_target(col, row)
						if plant and plant.on and plant.kind ~= "Jalapeno"
							and zombie.x >= board:col_center(col + 1.25) then
							w:remove_plant(plant, "shovel")
							if w:plant(col, row, "Jalapeno") then return end
						end
					end
				end
			end
		end

		for _, row in ipairs(rows) do
			local zombie = nearest[row]
			if zombie and zombie.x >= board:col_center(fume_col) then
				local minimum = zombie.x < board:col_center(front_col) and 2 or 4
				if (counts[row] >= minimum or (pressure[row] or 0) > 1300) and w:fire_doom_fume(fume_col, row) then return end
			end
		end
		if w:can_hammer() then
			local target, best = nil, 0
			for _, zombie in ipairs(zombies) do
				local col = (zombie.x - board.left) / board.cw + 0.5
				-- 在余弹较少的投篮车驶入布防区前下锤，给后排留出补种花盆的时间。
				local low_ammo = zombie.kind == "CatapultZombie" and zombie.basketballs <= 6
				local priority = low_ammo and 900 or zombie.kind == "MachineNutZombie" and 600
					or zombie.kind == "CatapultZombie" and 450 or 0
				if col < 10.6 and (col <= 2.9 or low_ammo or priority > 0 and col <= front_col + 0.7
					and (not zombie.roll_stopped or zombie.machine_type == "yellow")) then
					local score = priority + zombie.hp * 0.3 + (10.6 - col) * 70
					if score > best then best, target = score, zombie end
				end
			end
			if target and w:hammer(math.floor(math.min(target.x, board.right - 2)),
				math.floor(target.y - board.ch * 0.45)) then return end
		end

		local backfield_ball
		for _, ball in ipairs(w.rolling_balls) do
			if ball.x <= board:col_center(5) then
				backfield_ball = true
				if open_pot(fume_col, ball.row) or w:plant(fume_col + 1, ball.row, "Jalapeno")
					or w:plant(fume_col - 1, ball.row, "Jalapeno") then return end
			end
		end
		for _, row in ipairs(rows) do
			if backfield_ball and (w:plant(fume_col + 1, row, "IceShroom")
				or w:plant(fume_col - 1, row, "IceShroom")) then return end
		end
		for _, row in ipairs(rows) do
			local zombie = nearest[row]
			if zombie and zombie.x < board:col_center(fume_col + 0.7)
				and ((pressure[row] or 0) >= 1000 or zombie.x < board:col_center(2.6)) then
				for _, col in ipairs({ front_col + 1, fume_col + 1, fume_col - 1, front_col, 1 }) do
					if plant_or_pot(col, row, "Jalapeno", 150) then return end
				end
			end
		end
		if use_doom(zombies) then return end

		if replay and w.gold_tool and w.money >= 1000 then
			for _, plant in ipairs(w.plants) do
				local zombie = nearest[plant.row]
				if plant.kind == "SilverCabbage" or plant.kind == "GoldCabbage" and zombie and plant.x < zombie.x
					and (pressure[plant.row] or 0) > 1750 then
					if w:gold_coffee(plant.col, plant.row) then return end
				end
			end
		end
		if replay and w.time < 85 and replay_opening(w, nearest) then return end

		for _, row in ipairs(rows) do
			local roller = rollers[row]
			if roller and roller.x <= board:col_center(front_col + 2.4) then
				local col = math.min(front_col, math.floor((roller.x - board.left) / board.cw))
				if col >= fume_col then
					local plant = w:plant_at(col, row)
					if plant and plant.kind == "Umbrellaleaf" and w:plant(col, row, "WallNut") then return end
					if plant_or_pot(col, row, "Umbrellaleaf", 125) then return end
				end
			end
		end
		for _, row in ipairs(rows) do
			local plant = catapults[row]
			local col = plant and plant.col or 2
			if plant or w.time > 70 and (row == 2 or row == 4) then
				local covered
				for _, umbrella in ipairs(w.plants) do
					if math.abs(umbrella.col - col) <= 1 and math.abs(umbrella.row - row) <= 1
						and (umbrella.kind == "Umbrellaleaf" or umbrella.kind == "NutUmbrella" or umbrella.kind == "CabbageUmbrella") then
						covered = true
						break
					end
				end
				if not covered then
					for _, near_row in ipairs({ row, row - 1, row + 1 }) do
						for _, near_col in ipairs({ col + 1, col - 1, col }) do
							if near_col >= 1 and near_col <= board.cols and near_row >= 1 and near_row <= board.rows
								and plant_or_pot(near_col, near_row, "Umbrellaleaf", plant and 125 or 185) then return end
						end
					end
				end
			end
		end

		-- 后段留出花盆加辣椒的预算，优先处理越过布防线的僵尸。
		if replay and w.time > 135 and w.sun < 150 then return end
		if not replay and w.sun < 250 then
			-- 有一行失去清洁车后，为应急辣椒、花盆和补伞保留阳光。
			for _, row in ipairs(rows) do
				if w.mowers[row].used then return end
			end
		end
		if Fertilizer.available(w) then
			for _, plant in ipairs(w.plants) do
				if ((plant.kind == "NutUmbrella" or plant.kind == "SunNut") and plant.hp < 1700
					or plant.kind == "CabbageUmbrella" and plant.hp < 600
					or plant.kind == "DoomFume" and (pressure[plant.row] or 0) > 1600
					and (plant.doom_fume_ready_at or 0) - w.time >= 7) and Fertilizer.use(w, plant.col, plant.row) then return end
			end
		end
		for _, row in ipairs(rows) do
			local zombie = nearest[row]
			if not zombie or zombie.x >= board:col_center(fume_col - 0.6) then
				local plant = w:plant_at(fume_col, row)
				if plant and plant.kind == "FumeShroom" and w:plant(fume_col, row, "DoomShroom") then return end
				if w:plant(fume_col, row, "FumeShroom") then return end
			end
		end
		for _, row in ipairs(rows) do
			local plant = w:plant_at(front_col, row)
			if plant and (plant.kind == "Umbrellaleaf" and w:plant(front_col, row, "WallNut")
				or plant.kind == "WallNut" and w:plant(front_col, row, "Umbrellaleaf")) then return end
		end
		for _, col in ipairs({ 2, 1 }) do
			for _, row in ipairs(rows) do
				local zombie = nearest[row]
				if not zombie or zombie.x > board:col_center(col + 1) then
					local plant = w:plant_at(col, row)
					if plant and plant.kind == "SunFlower" and w.sun >= (w.time < 60 and 125 or 50)
						and (w:plant(col, row, "WallNut") or w:plant(col, row, "SunFlower")) then return end
					if (col == 2 or w.time > 90) and plant_or_pot(col, row, "SunFlower", w.time < 40 and 75 or 125) then return end
				end
			end
		end
		for _, row in ipairs(rows) do
			local plant = w:plant_at(fume_col, row)
			if plant and plant.kind == "FumeShroom" and w:plant(fume_col, row, "DoomShroom")
				or w.sun >= 90 and open_pot(fume_col, row) then return end
		end
		for _, row in ipairs(rows) do
			local zombie = nearest[row]
			if (not zombie or zombie.x > board:col_center(front_col - 0.6)) and w.sun >= 120
				and plant_or_pot(front_col, row, "WallNut", 125) then return end
		end
		for _, col in ipairs({ 3, 2, 4, 5, 6, 7 }) do
			for _, row in ipairs(rows) do
				local zombie = nearest[row]
				if (not zombie or zombie.x > board:col_center(col)) and w.sun >= (w.time < 95 and 170 or 110)
					and plant_or_pot(col, row, "Cabbagepult", 156) then return end
			end
		end
	end
end

return M
