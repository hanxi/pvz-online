local M = {}

function M.new(board)
	local clouds = {}
	for row = 1, board.rows do
		for col = math.max(1, board.cols - 4), board.cols do
			clouds[#clouds + 1] = {
				col = col, row = row, x = board:col_center(col),
				y = board:row_bottom(row) - board.ch * 0.64,
				return_delay = (board.cols - col) * 0.5,
				covered = true,
			}
		end
	end
	return clouds
end

-- 遮蔽只供渲染使用。植物的行动和索敌仍由正常战斗规则决定。
function M.update(clouds, plants, time, clear_until)
	local covered = time >= (clear_until or 0)
	for _, cloud in ipairs(clouds) do
		cloud.covered = not clear_until or time >= clear_until + cloud.return_delay
	end
	if not covered then
		return
	end
	for _, plant in ipairs(plants) do
		if plant.hp > 0 and (plant.kind == "Plantern" or plant.kind == "LanternCactus" or plant.kind == "TorchWood") then
			local nearest, distance = nil, 1.25 ^ 2
			for _, cloud in ipairs(clouds) do
				local dx = math.abs(cloud.col - plant.col)
				local dy = math.abs(cloud.row - plant.row)
				if plant.kind == "Plantern" then
					if dx <= 3 and dy <= 2 and dx + dy < 5 then
						cloud.covered = false
					end
				elseif plant.kind == "LanternCactus" then
					if dx + dy <= 1 then
						cloud.covered = false
					end
				else
					local d = dx * dx + dy * dy
					if d < distance then
						nearest, distance = cloud, d
					end
				end
			end
			if nearest then
				nearest.covered = false
			end
		end
	end
end

function M.light_at(plants, col, row)
	local light = 0
	for _, plant in ipairs(plants) do
		if plant.kind == "Plantern" and plant.hp > 0
			and math.abs(plant.col - col) <= 1 and math.abs(plant.row - row) <= 1 then
			light = light + 1
		end
	end
	return light
end

return M
