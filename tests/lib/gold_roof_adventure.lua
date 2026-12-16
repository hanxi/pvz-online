local Fertilizer = require "tests.lib.adventure_fertilizer"
-- 屋顶回归走战前选卡、金花盆联动和常规清场。
local M = {}
local lanes = { 3, 2, 4, 1, 5 }

function M.cards(replay)
	return {
		SunFlower = true, Marigold = true, Cabbagepult = true, Pot = true,
		Umbrellaleaf = true, Magnetshroom = true, IceShroom = true, DoomShroom = true,
		Jalapeno = true, Cornpult = not replay, Melonpult = replay,
	}
end

function M.defense(w, replay)
	local board = w.board
	local gold_demo_used
	local reserve = replay and 210 or 115
	local grow_at = replay and 200 or 95
	local escape_column = replay and 2.2 or 3.6
	local function open_pot(col, row, cash)
		return w.sun >= cash and not w:plant_at(col, row) and w:plant(col, row, "Pot")
	end
	local function hammer(z)
		if not replay and w.next_wave >= 26 and z.kind ~= "SuperPogoZombie" and z.x > board:col_center(1.5) then
			return false
		end
		return w:hammer(math.floor(z.x), math.floor(z.y - board.ch * 0.45))
	end
	local function doom(zombies)
		if not w:affordable("DoomShroom") then return end
		local best, target_col, target_row = 1600
		for col = 1, 8 do
			local x = board:col_center(col)
			for row = 1, 5 do
				if w:can_plant(col, row, "DoomShroom") then
					local score = 0
					for _, z in ipairs(zombies) do
						local distance = ((x - z.x) / board.cw) ^ 2 + (row - z.row) ^ 2
						if distance <= 2.4 ^ 2 then
							score = score + math.min(1800, z.hp) + (z.x < board:col_center(3.7) and 450 or 0)
						end
					end
					if score > best then best, target_col, target_row = score, col, row end
				end
			end
		end
		return target_col and w:plant(target_col, target_row, "DoomShroom")
	end
	return function()
		if w.gold_lesson == "upgrade" and w:gold_coffee(3, 2) then return end
		if w.gold_lesson == "defend" and not gold_demo_used and w:gold_coffee(5, 3) then
			gold_demo_used = true
			return
		end
		local zombies, front, pogo, catapult, pressure = {}, {}, {}, {}, {}
		local closer, urgencies = nil, 0
		for _, z in ipairs(w.zombies) do
			if z.state ~= "die" and not z.charmed and not z.bungi_timer then
				zombies[#zombies+1] = z
				if not front[z.row] or z.x < front[z.row].x then front[z.row] = z end
				if not closer or z.x < closer.x then closer = z end
				if z.x < board:col_center(6) then pressure[z.row] = (pressure[z.row] or 0) + z.hp end
				if z.x < board:col_center(3.8) then urgencies = urgencies + 1 end
				if z.kind == "SuperPogoZombie" and z.metal
					and (not pogo[z.row] or z.x < pogo[z.row].x) then pogo[z.row] = z end
				if z.catapult_target then catapult[z.catapult_target.row] = z end
			end
		end

		-- 有敌人绕到后排时先清场边，再敲已经开始推进的投篮车。
		if closer and closer.x < board:col_center(2.5) and hammer(closer) then return end
		for _, z in ipairs(zombies) do
			if z.kind == "CatapultZombie" and (z.basketballs == 0 or z.x < board:col_center(7))
				and hammer(z) then return end
		end

		if not w.gold_lesson and w.money >= 1000 then
			for _, plant in ipairs(w.plants) do
				if plant.kind == "SilverCabbage" and w:gold_coffee(plant.col, plant.row) then return end
			end
			for _, plant in ipairs(w.plants) do
				if plant.kind == "Cabbagepult" and plant.col <= 5 and w.sun >= 190
					and w:plant(plant.col, plant.row, "Marigold") then return end
			end
		end

		if not w.gold_lesson and w.gold_tool and w.money >= 1000 and #zombies >= 4 then
			local condition = urgencies >= 2 or #zombies >= 12
			if condition then
				for _, plant in ipairs(w.plants) do
					if (plant.kind == "GoldCabbage" and #zombies >= 5 or plant.kind == "GoldCorn" and urgencies >= 2)
						and w:gold_coffee(plant.col, plant.row) then return end
				end
			end
		end

		for _, row in ipairs(lanes) do
			local z = pogo[row]
			if z and z.x < board:col_center(10.5) then
				-- 在瓜跳落地前就配好前方的磁力菇，避免落地后才找花盆。
				local columns = { 8, 7, 6, 5, 4, 3, 2, 1 }
				for _, col in ipairs(columns) do
					local gap = z.x - board:col_center(col)
					if gap >= 0 and gap < board.cw * 2.5
						and w:plant(col, row, "Magnetshroom") then return end
				end
				for _, col in ipairs(columns) do
					if z.x > board:col_center(col) and z.x < board:col_center(col + 2.5)
						and open_pot(col, row, 125) then return end
				end
				if z.x < board:col_center(5.7) and w:affordable("Magnetshroom") then
					for _, col in ipairs({ 4, 3, 5, 2, 6 }) do
						local plant = w:shovel_target(col, row)
						if plant and plant.on and (plant.kind == "Cornpult" or plant.kind == "Cabbagepult")
							and math.abs(z.x - board:col_center(col)) < board.cw * 2 then
							w:remove_plant(plant, "shovel")
							if w:plant(col, row, "Magnetshroom") then return end
						end
					end
				end
			end
		end

		if closer and (closer.x < board:col_center(4.5) or urgencies >= 3) then
			if doom(zombies) then return end
			for _, row in ipairs(lanes) do
				if front[row] and front[row].x < board:col_center(4.7)
					and ((pressure[row] or 0) >= 1150 or front[row].x < board:col_center(escape_column)
						or not replay and w.mowers[row].used) then
					for col = 1, 7 do
						if w:plant(col, row, "Jalapeno") then return end
						if open_pot(col, row, 150) then return end
					end
				end
			end
			if urgencies >= 3 then
				for col = 2, 8 do
					for _, row in ipairs(lanes) do
						if w:plant(col, row, "IceShroom") then return end
					end
				end
			end
			if closer.x < board:col_center(3.2) and hammer(closer) then return end
		end

		for _, row in ipairs(lanes) do
			local z = front[row]
			if z and z.x < board:col_center(5.2) then
				local col = (z.x - board.left) // board.cw
				for c = math.min(col, 6), math.max(2, col-2), -1 do
					local p = w:plant_at(c, row)
					if p and ((p.kind == "Umbrellaleaf" and w:plant(c, row, "Cornpult"))
						or (p.kind == "Cornpult" and w:plant(c, row, "Umbrellaleaf"))) then return end
				end
			end
		end

		for _, row in ipairs(lanes) do
			local z = catapult[row]
			if z and z.state == "shoot" then
				local p = z.catapult_target
				local covered
				for _, other in ipairs(w.plants) do
					if (other.kind == "Umbrellaleaf" or other.kind == "CornUmbrella")
						and math.abs(other.row - row)<= 1 and math.abs(other.col - p.col)<= 1 then covered = true
						break
					end
				end
				if not covered then
					for _, r in ipairs({row, row+1, row-1}) do
						for _, c in ipairs({p.col+1, p.col-1, p.col}) do
							if w:plant(c, r, "Umbrellaleaf") then return end
						end
					end
					if not replay and z.x < board.right and hammer(z) then return end
				end
			end
		end

		if replay then
			for _, row in ipairs(lanes) do
				local z = front[row]
				if z and z.x < board:col_center(7.5) then
					local existing
					for c = 1, 7 do
						local p = w:plant_at(c, row)
						if p and (p.kind == "Cabbagepult" or p.kind == "Melonpult" or p.kind == "GoldCabbage"
							or p.kind == "Cornpult" or p.kind == "WinterMelon") then existing = true; break end
					end
					if not existing then
						for _, c in ipairs({4, 3, 5, 6, 2}) do
							if z.x > board:col_center(c) and w:plant(c, row, "Cabbagepult") then return end
						end
					end
				end
			end
		end

		if Fertilizer.available(w) then
			for _, p in ipairs(w.plants) do
				if (p.kind == "Umbrellaleaf" or p.kind == "CornUmbrella" or p.kind == "SunNut")
					and p.hp < p.max_hp * 0.6 and Fertilizer.use(w, p.col, p.row) then return end
			end
		end
		for _, c in ipairs({2, 1}) do
			for _, row in ipairs(lanes) do
				local p = w:plant_at(c, row)
				local z = front[row]
				if (not z or z.x > board:col_center(replay and 3.5 or 2.8))
					and (c == 2 or w.time > (replay and 80 or 55)) and w.sun >= (c == 2 and 50 or 125) then
					if not p and open_pot(c, row, 75) then return end
					if p and p.kind == "Pot" and w:plant(c, row, "SunFlower") then return end
				end
			end
		end

		for _, row in ipairs(lanes) do
			local p = w:plant_at(2, row)
			if p and p.kind == "SunFlower" and w.sun >= grow_at then
				if w:plant(2, row, "WallNut") then return end
				if w:plant(2, row, "SunFlower") then return end
			end
		end

		-- 第三旗前及早补投手，保留阳光补花盆。
		local expand_sun = 175
		if not replay and w.time > 90 and w.sun >= expand_sun then
			for _, row in ipairs(lanes) do
				local z = front[row]
				if not z or z.x > board:col_center(5.5) then
					for _, col in ipairs({ 3, 4, 5, 6, 7, 8 }) do
						local plant = w:plant_at(col, row)
						if plant and plant.kind == "Pot"
							and (w:plant(col, row, "Cabbagepult") or w:plant(col, row, "Cornpult")) then return end
						if open_pot(col, row, expand_sun) then return end
					end
				end
			end
		end

		for _, row in ipairs(lanes) do
			local z = front[row]
			-- 首周目在瓜跳进入后排前补屋顶火力。
			local attack_col = replay and 6.6 or w.time < 125 and 6 or 8.5
			if z and z.x < board:col_center(attack_col) and w.sun >= 100 then
				for _, c in ipairs({4, 3, 5, 6, 2, 7}) do
					local p = w:plant_at(c, row)
					if z.x > board:col_center(c) then
						if p and p.kind == "Melonpult" and w:plant(c, row, "IceShroom") then return end
						local cost = (pressure[row] or 0) > 900 and reserve or reserve + 25
						if w.sun >= cost and (w:plant(c, row, "Melonpult") or w:plant(c, row, "Cabbagepult")) then return end
						if replay and open_pot(c, row, 200) then return end
					end
				end
			end
		end
	end
end

return M
