local Fertilizer = require "tests.lib.adventure_fertilizer"
local Adventure = require "src.modes.adventure"
local Host = require "src.battle.host"
-- 雾夜后段保留范围伤害和全场防空，同时处理从左侧出土的矿工。
local M = {}
local lawn_rows = { 2, 5, 1, 6 }
local water_rows = { 3, 4 }
local rows = { 2, 5, 1, 6, 3, 4 }

function M.picks(stage, replay)
	local wanted = {
		SunFlower = true, SeaShroom = true, Blover = true, LilyPad = true,
		FumeShroom = true, DoomShroom = true, Tanglekelp = true,
	}
	if replay then
		wanted[stage == 34 and "CherryBomb" or "Melonpult"], wanted.IceShroom = true, true
	else
		-- 第 35 关用全场冻结覆盖锤子冷却期间的玩偶匣突进。
		wanted.Jalapeno, wanted.IceShroom = stage ~= 35, true
	end
	if replay and stage == 33 then wanted.FumeShroom, wanted.Jalapeno = nil, true end
	if stage == 35 then
		wanted.Blover = nil
		wanted.Cactus, wanted.Magnetshroom = true, true
		if replay then wanted.FumeShroom = nil end
	end
	local picks = {}
	local cleared = stage - 1 + (replay and 45 or 0)
	for index, card in ipairs(Adventure.cards(cleared, stage, false)) do
		local secondary = stage == 34 and card.kind == "DoomShroom"
			or stage ~= 34 and card.kind == "SunFlower"
		if wanted[card.kind] and (not card.secondary or secondary) then
			picks[#picks + 1] = index
		end
	end
	return picks
end

function M.defense(w, stage, replay)
	local board = w.board
	local whales = stage == 34
	local whale_replay = whales and replay
	local miner_replay = stage == 33 and replay
	local air_column = stage == 35 and 10.3 or whale_replay and 6.5 or replay and 8.5 or 7
	local exposed_column = miner_replay and 4.2 or 4.5
	local reserve_from = whale_replay and 465 or whales and 690 or miner_replay and 365 or 575
	local function seed(col, row, kind, slot)
		local cost = w:plant_price(kind, slot)
		if not cost then return false end
		-- 第 33 关先建双子向日葵和冰瓜，再留出应急防空的预算。
		local reserve = whale_replay and (w.time > 930 and 75 or 145) or 100
		if (replay or whales) and w.time > reserve_from
			and kind ~= "Blover" and w.sun < cost + reserve then return false end
		return w:plant(col, row, kind, slot)
	end
	local function place(col, row, kind)
		return board:is_water(row, col) and not w:plant_at(col, row) and seed(col, row, "LilyPad")
			or seed(col, row, kind)
	end
	local sun_secondary, doom_secondary
	for slot, card in ipairs(w.level.card_slots) do
		if card.secondary and card.kind == "SunFlower" then sun_secondary = slot end
		if card.secondary and card.kind == "DoomShroom" then doom_secondary = slot end
	end
	local function sun(col, row)
		return seed(col, row, "SunFlower") or seed(col, row, "SunFlower", sun_secondary)
	end
	local function hammer(z)
		-- 最后几波把锤子留给接近左端的正面敌人。
		if whale_replay and w.next_wave >= 47 and (z.moving_right or z.x > board:col_center(3)) then return false end
		return w:hammer(math.floor(z.x), math.floor(z.y - board.ch * 0.45))
	end
	return function()
		local air, rear, front, pressure = {}, {}, {}, {}
		for _, z in ipairs(w.zombies) do
			local row = z.row
			if z.state ~= "die" and not z.charmed then
				if z.flying then
					if not air[row] or z.x < air[row].x then air[row] = z end
				elseif z.moving_right or z.underground and z.x < board:col_center(1) then
					rear[row] = z
				elseif not z.underground then
					if not front[row] or z.x < front[row].x then front[row] = z end
					if z.x < board:col_center(10.8) then pressure[row] = (pressure[row] or 0) + z.hp end
				end
			end
		end
		-- 已失去割草机的行出现近敌时，可以动用平时保留的阳光和全场冻结。
		local exposed
		for _, row in ipairs(rows) do
			local z = front[row]
			if z and w.mowers[row].used and z.x < board:col_center(exposed_column)
				and (not exposed or z.x < exposed.x) then exposed = z end
		end
		if exposed and (whales or miner_replay or stage == 35) then
			if miner_replay then
				for col = 1, board.cols do
					if w:plant(col, exposed.row, "Jalapeno") then return end
				end
			end
			if exposed.x < board:col_center(2.7) and hammer(exposed) then return end
			local col = (exposed.x - board.left) // board.cw
			if w:plant(col, exposed.row, "Tanglekelp") then return end
			if exposed.freeze_timer <= 0 then
				for _, row in ipairs(lawn_rows) do
					for c = 7, 10 do
						if not w:plant_at(c, row) and w:plant(c, row, "IceShroom") then return end
					end
				end
			end
		end
		if stage == 33 then
			-- 两条水路的火力提前补上，避免为追赶矿工而让泳圈僵尸成群通过。
			for _, row in ipairs(water_rows) do
				local z = front[row]
				if z and z.x < board:col_center(7) then
					for col = 2, 5 do
						local plant = w:plant_at(col, row)
						if not plant and w.sun > 175 and w:plant(col, row, "LilyPad") then return end
						if plant and plant.kind == "LilyPad" and w:plant(col, row, replay and "Melonpult" or "FumeShroom") then return end
						if plant and plant.kind == "Melonpult" and w:plant(col, row, "IceShroom") then return end
					end
				end
			end
		end
		if not replay and (stage == 33 or whales) then
			-- 割草机用完后先拦截贴近左侧的敌人，水路用缠绕水草和睡莲上的辣椒。
			for _, row in ipairs(rows) do
				local z = front[row]
				if z and w.mowers[row].used and z.x < board:col_center(4.6) then
					if hammer(z) then return end
					local col = math.max(1, (z.x - board.left) // board.cw)
					if board:is_water(row, col) and seed(col, row, "Tanglekelp") then return end
					for c = 1, 10 do
						if place(c, row, "Jalapeno") then return end
					end
				end
			end
		end
		if whale_replay then
			for _, row in ipairs(water_rows) do
				local z = front[row]
				if z and z.kind == "SnowDolphinrider" and not z.whale_jump
					and z.x < board:col_center(6) then
					local col = (z.x - board.left) // board.cw
					for c = col, math.max(1, col - 2), -1 do
						if not w:plant_at(c, row) then
							if seed(c, row, "Tanglekelp") or seed(c, row, "SeaShroom") or seed(c, row, "LilyPad") then return end
							for _, p in ipairs(w.plants) do
								if p.row == 7 - row and (p.kind == "LilyPad" or p.kind == "SeaShroom")
									and w:move_plant(p.col, p.row, c, row) then return end
							end
						end
					end
				end
			end
		end
		for _, row in ipairs(rows) do
			local z = air[row]
			if z and z.x < board:col_center(air_column) then
				if stage == 35 then
					if z.x < board:col_center(3) and hammer(z) then return end
					for col = 2, 6 do
						if board:col_center(col) >= z.x then break end
						local p = w:plant_at(col, row)
						if p and p.kind == "Cactus" and w:plant(col, row, "Magnetshroom") then return end
						if (not p or p.kind == "LilyPad") and w.sun >= 125 and place(col, row, "Cactus") then return end
					end
				end
				for col = 8, 10 do
					if seed(col, 2, "Blover") or seed(col, 5, "Blover") then return end
				end
				if z.x < board:col_center(replay and 6 or 4) and hammer(z) then return end
			end
		end
		if whale_replay and (exposed or w.time > 660) and w:affordable("CherryBomb") then
			local best, bx, by = 0
			for _, row in ipairs(lawn_rows) do
				for col = 1, 5 do
					if not w:plant_at(col, row) then
						local value = 0
						for _, z in ipairs(w.zombies) do
							if z.state ~= "die" and not z.charmed and math.abs(z.row - row) <= 1
								and math.abs(z.x - board:col_center(col)) < 1.2 * board.cw then
								value = value + z.hp + z.armor_hp
							end
						end
						if value > best then best, bx, by = value, col, row end
					end
				end
			end
			if best > 1000 and w:plant(bx, by, "CherryBomb") then return end
		end
		if whale_replay and w.next_wave >= 47 then
			for _, row in ipairs(rows) do
				local z = front[row]
				if z and z.x < board:col_center(2.5) then
					if hammer(z) then return end
					for _, lane in ipairs(lawn_rows) do
						for col = 7, 9 do
							if w:plant(col, lane, "IceShroom") then return end
						end
					end
				end
			end
		end
		local doom_slot = not w:affordable("DoomShroom") and doom_secondary or nil
		if (exposed or w.time > (whales and 450 or 400))
			and w:can_buy_plant("DoomShroom", false, doom_slot) then
			local near
			-- 二周目白鲸关的末段在前排解围，给缺割草机的后排留出缓冲。
			local danger_col = whale_replay and 5.3 or whales and 3.6 or 3.2
			for _, row in ipairs(rows) do
				local z = front[row] or air[row]
				if z and z.x < board:col_center(danger_col + (w.mowers[row].used and 1.5 or 0))
					and (not near or z.x < near.x) then near = z end
			end
			if near then
				local best, best_row, best_value
				for col = 1, 5 do
					local dx = (board:col_center(col) - near.x) / board.cw
					for _, row in ipairs(rows) do
						local plant = w:plant_at(col, row)
						if dx ^ 2 + (row - near.row) ^ 2 <= 10 and (not plant or plant.kind == "LilyPad")
							and w:can_plant(col, row, "DoomShroom", false, doom_slot) then
							local value = 0
							for _, z in ipairs(w.zombies) do
								local tx = (board:col_center(col) - z.x) / board.cw
								if not z.charmed and z.state ~= "die" and tx ^ 2 + (row - z.row) ^ 2 <= 12 then
									value = value + z.hp
								end
							end
							if not best_value or value > best_value then best, best_row, best_value = col, row, value end
						end
					end
				end
				if best and w:plant(best, best_row, "DoomShroom", doom_slot) then return end
				if w:can_hammer() and hammer(near) then return end
				for _, row in ipairs(lawn_rows) do
					if math.abs(row - near.row) <= 1 then
						for col = 2, 3 do
							local p = w:plant_at(col, row)
							if p and (p.kind == "SunFlower" or p.kind == "TwinFlower") then
								if Host.apply_cmd(w, { k = "shovel", col = col, row = row }) then return end
							end
						end
					end
				end
			end
		end
		if whales then
			for _, row in ipairs(water_rows) do
				local z = rear[row]
				if z and z.kind == "SnowDolphinrider" and z.x < board:col_center(6) then
					local cell = math.max(1, (z.x - board.left) // board.cw + 1)
					if seed(cell + 1, row, "Tanglekelp") or seed(cell, row, "Tanglekelp") then return end
				end
			end
		end
		for _, row in ipairs(lawn_rows) do
			local z = rear[row]
			if z and not z.underground and z.x > board.left and hammer(z) then return end
		end
		for _, row in ipairs(rows) do
			local z = front[row]
			if z and z.x < board:col_center(9) then
				local col = math.max(1, (z.x - board.left) // board.cw + 1)
				if col <= 6 and (z.in_water and seed(col - 1, row, "Tanglekelp")) then return end
				if col <= 7 and ((pressure[row] or 0) >= 700 or col <= 4) then
					for c = math.min(col - 1, 5), 1, -1 do
						if w:fire_doom_fume(c, row) then return end
						if col <= 5 then
							local p = w:plant_at(c, row)
							if p and p.kind == "DoomFume" and Fertilizer.use(w, c, row) then return end
						end
					end
				end
				if col <= 6 and ((pressure[row] or 0) > 1050 or col <= 4) then
					for c = 5, 10 do
						if not replay and seed(c, row, "Jalapeno") or col <= 4 and seed(c, row, "DoomShroom") then return end
					end
					if col <= 5 and (hammer(z) or whale_replay and seed(col - 1, row, "CherryBomb")) then return end
					if (replay or whales) and col <= 4 then
						for c = 1, 4 do
							if seed(c, 3, "IceShroom") or seed(c, 4, "IceShroom") then return end
						end
					end
				end
				local fume_range = replay and col <= 5 or not replay and w.time > 160 or (pressure[row] or 0) > 850
				if col >= 3 and not z.in_water and fume_range and seed(col - 1, row, "FumeShroom") then return end
			end
		end
	if stage == 35 and not replay and w.time > 120 then
		-- 磁性杨桃的出弹有起手延迟，泳圈成群时要给两条水路留出独立的范围火力。
		for _, row in ipairs(water_rows) do
			if front[row] and front[row].x < board:col_center(7) then
				for col = 3, 5 do
					local plant = w:plant_at(col, row)
					if plant and plant.kind == "FumeShroom" and seed(col, row, "DoomShroom") then return end
					if (not plant or plant.kind == "LilyPad") and place(col, row, "FumeShroom") then return end
				end
			end
		end
	end
		for _, row in ipairs(water_rows) do
			for col = 1, (replay and 4 or 3) do
				local p = w:plant_at(col, row)
				if not p and seed(col, row, "SeaShroom") or p and p.kind == "SeaShroom" and sun(col, row) then return end
			end
		end
		for col = 1, 3 do
			for _, row in ipairs(lawn_rows) do
				local p = w:plant_at(col, row)
				if not p and sun(col, row) then return end
			end
		end
		if whales and w.time > (replay and 550 or 350) then
			for _, row in ipairs(water_rows) do
				local z = front[row]
				if z and z.x < board:col_center(7) then
					for col = 2, 5 do
						local p = w:plant_at(col, row)
						if p and p.kind == "FumeShroom" and seed(col, row, "IceShroom") then return end
						if p and p.kind == "LilyPad" and seed(col, row, "FumeShroom") then return end
						if not p and w.sun >= 240 and seed(col, row, "LilyPad") then return end
					end
				end
			end
		end
		if whales and Fertilizer.available(w) and w.time > 125 then
			for col = 4, 7 do
				for _, row in ipairs(water_rows) do
					local p = w:plant_at(col, row)
					if not p and seed(col, row, "LilyPad") or p and p.kind == "LilyPad" and Fertilizer.use(w, col, row) then return end
				end
			end
		end
		if miner_replay and w.time > 80 then
			-- 先减速撑杆，以便后排继续覆盖成群的地面敌人。
			for _, row in ipairs(lawn_rows) do
				for col = 2, 6 do
					local plant = w:plant_at(col, row)
					if plant and plant.kind == "Melonpult" and seed(col, row, "IceShroom") then return end
				end
			end
		end
		if replay and w.time > 45 then
			for _, row in ipairs(rows) do
				local z = front[row] or rear[row]
				if z and z.x < board:col_center(9) then
					for _, col in ipairs({ 4, 5, 3, 2 }) do
						if w.sun >= 300 and place(col, row, "Melonpult") then return end
					end
					if (pressure[row] or 0) > 600 and z.x < board:col_center(5) then
						for c = 4, 8 do
							local p = w:plant_at(c, row)
							if p and Fertilizer.use(w, c, row) then return end
						end
						for _, p in ipairs(w.plants) do
							-- 二周目第 33 关，已有来敌且用过割草机的行要留下自己的火力。
							local exposed_lane = miner_replay and w.mowers[p.row].used and front[p.row]
							if not exposed_lane and p.row ~= row and p.col >= 3
								and (p.kind == "GloomShroom" or p.kind == "DoomFume" or p.kind == "Melonpult")
								and w:move_plant(p.col, p.row, math.min(4, math.max(1, (z.x - board.left) // board.cw)), row) then return end
						end
					end
				end
			end
		end
		if not replay or (whale_replay or miner_replay or stage == 35) and w.time >= 35 then
			for col = 1, 3 do
				for _, row in ipairs(lawn_rows) do
					local p = w:plant_at(col, row)
					if p and p.kind == "SunFlower" and w.sun >= 100 and sun(col, row) then return end
				end
			end
		end
		if w.time > 36 then
			for _, row in ipairs(rows) do
				local z = front[row]
				if z and z.x < board:col_center(6.5) then
					for c = 2, 5 do
						if not w:plant_at(c, row) and place(c, row, "FumeShroom")
							or seed(c, row, "FumeShroom")
							or (replay or stage == 33) and seed(c, row, "IceShroom") then return end
					end
				end
			end
			for _, row in ipairs(lawn_rows) do
				local p = w:plant_at(3, row)
				if p and p.kind == "FumeShroom" and seed(3, row, "DoomShroom") then return end
			end
			for col = 4, 6 do
				for _, row in ipairs(rows) do
					if w.sun >= 275 then
						local p = w:plant_at(col, row)
						if p and p.kind == "FumeShroom" and seed(col, row, "DoomShroom") then return end
						if not p or p.kind == "LilyPad" then
							if place(col, row, replay and "Melonpult" or "FumeShroom")
								or seed(col, row, "FumeShroom") then return end
						end
					end
				end
			end
		end
	end
end

return M
