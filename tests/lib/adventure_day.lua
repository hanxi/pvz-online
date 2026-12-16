-- 冒险白天末段的无头打法。套娃和远程僵尸共用同一套出怪时钟。
local M = {}
local rows = { 3, 2, 4, 1, 5 }

function M.defend(w)
	local board = w.board
	local nearest, pressure, elites = {}, {}, {}
	for _, zombie in ipairs(w.zombies) do
		if zombie.state ~= "die" and not zombie.charmed then
			local row = zombie.row
			pressure[row] = (pressure[row] or 0) + zombie.hp
			if not nearest[row] or zombie.x < nearest[row].x then nearest[row] = zombie end
			if zombie.kind == "CherryPaperZombie" or zombie.kind == "IronPeaZombie" then
				elites[#elites + 1] = zombie
			end
		end
	end
	local function plant_card(kind, col, row)
		if w:plant(col, row, kind) then return true end
		for slot, card in ipairs(w.level.card_slots) do
			if card.kind == kind and card.secondary and w:plant(col, row, kind, slot) then return true end
		end
		return false
	end
	local function blast_near(zombie)
		local col = math.floor((zombie.x - board.left) / board.cw) + 1
		if col >= 1 and zombie.x < board:col_center(board.cols + 0.2) then
			for _, tile in ipairs({ col, col - 1, col + 1 }) do
				if not w:plant_at(tile, zombie.row) and plant_card("CherryBomb", tile, zombie.row) then return true end
			end
		end
	end
	-- 先拦远程，再补经济和持续火力。
	for _, zombie in ipairs(elites) do
		local row = zombie.row
		local defender = w:plant_at(6, row)
		if zombie.kind == "CherryPaperZombie" then
			if defender and defender.kind == "WallNut" and plant_card("CherryBomb", 6, row) then return end
			if not defender and zombie.x > board:col_center(6.5) and plant_card("WallNut", 6, row) then return end
		end
		if (not defender or defender.kind ~= "CherryNut" or w.sun >= 350)
			and zombie.hp >= 600 and blast_near(zombie) then return end
	end
	for _, row in ipairs(rows) do
		local zombie = nearest[row]
		if zombie and zombie.x < board:col_center(6.7) then
			local col = math.max(1, math.floor((zombie.x - board.left) / board.cw))
			if (pressure[row] > 1800 or zombie.x < board:col_center(3.5) and pressure[row] > 620)
				and blast_near(zombie) then return end
			if w:plant(col, row, "TallNut") or plant_card("WallNut", col, row)
				or w.sun >= 225 and plant_card("Chomper", col, row) then return end
			if zombie.x < board:col_center(2.5)
				and w:hammer(math.floor(zombie.x), math.floor(zombie.y - board.ch * 0.45)) then return end
		end
	end
	for _, row in ipairs(rows) do
		local zombie = nearest[row]
		if zombie and zombie.x > board:col_center(7.5) and zombie.x < board:col_center(10.7)
			and not w:plant_at(5, row) and plant_card("PotatoMine", 5, row) then return end
		if zombie and zombie.x < board:col_center(8) and zombie.x > board:col_center(3.6)
			and not w:plant_at(3, row) and w:plant(3, row, "PeaShooter") then return end
	end
	for _, col in ipairs({ 1, 2 }) do
		for _, row in ipairs(rows) do
			local plant = w:plant_at(col, row)
			if w.sun >= (col == 1 and 50 or 150)
				and (not nearest[row] or nearest[row].x > board:col_center(col + 2))
				and (not plant or plant.kind == "SunFlower") and w:plant(col, row, "SunFlower") then return end
		end
	end
	if w.next_wave >= 8 and w.sun >= 225 then
		for _, row in ipairs(rows) do
			local defender = w:plant_at(6, row)
			if not defender and (not nearest[row] or nearest[row].x > board:col_center(6.6))
				and plant_card("WallNut", 6, row) then return end
			if defender and defender.kind == "WallNut" and plant_card("CherryBomb", 6, row) then return end
		end
	end
	for _, row in ipairs(rows) do
		local zombie = nearest[row]
		if zombie then
			for _, col in ipairs({ 5, 4 }) do
				local plant = w:plant_at(col, row)
				if plant and plant.kind == "PeaShooter" and plant_card("PotatoMine", col, row) then return end
				if plant and plant.kind == "PotatoMine" and w:plant(col, row, "PeaShooter") then return end
				if plant and plant.kind == "WallNut" and zombie.kind ~= "CherryPaperZombie"
					and plant_card("PotatoMine", col, row) then return end
			end
		end
	end
	for _, col in ipairs({ 3, 4, 5 }) do
		for _, row in ipairs(rows) do
			local plant = w:plant_at(col, row)
			local zombie = nearest[row]
			if (not zombie or zombie.x > board:col_center(col + 0.6))
				and (col == 3 or w.sun >= 125)
				and (not plant or plant.kind == "PeaShooter" or plant.kind == "DoubleShooter" or plant.kind == "SplitPea")
				and w:plant(col, row, "PeaShooter") then return end
		end
	end
	for _, row in ipairs(rows) do
		local zombie = nearest[row]
		if zombie and zombie.x > board:col_center(8) and pressure[row] > 1200
			and w:plant(7, row, "PotatoMine") then return end
	end
end

function M.defend_replay(w)
	local board = w.board
	local nearest, pressure = {}, {}
	for _, z in ipairs(w.zombies) do
		if z.state ~= "die" and not z.charmed and z.x < board:col_center(7.5) then
			local row = z.row
			pressure[row] = (pressure[row] or 0) + z.hp
			if not nearest[row] or nearest[row].x > z.x then nearest[row] = z end
		end
	end
	for _, row in ipairs(rows) do
		local z = nearest[row]
		if z and z.x < board:col_center(4.2) then
			if z.x < board:col_center(2.5)
				and w:hammer(math.floor(z.x), math.floor(z.y - board.ch * 0.45)) then return end
			for _, col in ipairs({ 7, 8, 3, 4 }) do
				if not w:plant_at(col, row) and w:plant(col, row, "Jalapeno") then return end
			end
		end
		if z and pressure[row] >= 2800 and z.x < board:col_center(6.5) then
			local col = math.floor((z.x - board.left) / board.cw) + 1
			for _, tile in ipairs({ col, col + 1, col - 1 }) do
				if not w:plant_at(tile, row) and w:plant(tile, row, "DoomShroom") then return end
			end
		end
	end
	-- 开局先种向日葵和豌豆，攒够一株西瓜加一张地雷后开始铺冰瓜阵。
	if w.sun >= 325 and w.time > 60 then
		for _, row in ipairs(rows) do
			for _, col in ipairs({ 4, 5, 2 }) do
				local p = w:plant_at(col, row)
				if p and p.kind == "Melonpult" and w:plant(col, row, "IceShroom") then return end
				if not p and (not nearest[row] or nearest[row].x > board:col_center(col + 1.4))
					and w:plant(col, row, "Melonpult") then return end
			end
		end
	end
	M.defend(w)
end

return M
