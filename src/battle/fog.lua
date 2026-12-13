local Rules = require "src.battle.rules"

local M = {}

-- Unity 场景中的迷雾组从 x=2 移到 x=12，退、回速度分别是 20 和 1 单位/秒。
local TRAVEL = 10
local CLEAR_SPEED = 20
local RETURN_SPEED = 1
local RETURN_AFTER = 30

local function ease(t)
	if t < 0.5 then
		return 4 * t ^ 3
	end
	return 1 - (2 - 2 * t) ^ 3 / 2
end

local function offset_at(clouds, time)
	if not clouds.blown_at then
		return 0
	end
	local elapsed = time - clouds.blown_at
	if elapsed >= RETURN_AFTER then
		local progress = math.min(1, (elapsed - RETURN_AFTER) * RETURN_SPEED / TRAVEL)
		return TRAVEL * (1 - ease(progress))
	end
	local distance = TRAVEL - clouds.blow_from
	if elapsed * CLEAR_SPEED >= distance then
		return TRAVEL
	end
	return clouds.blow_from + distance * ease(elapsed * CLEAR_SPEED / distance)
end

function M.new(board)
	local clouds = { offset = 0 }
	for row = 1, board.rows do
		for col = math.max(1, board.cols - 4), board.cols do
			clouds[#clouds + 1] = {
				col = col, row = row, x = board:col_center(col),
				y = board:row_bottom(row) - board.ch * 0.64,
				covered = true,
				alpha = 1,
			}
		end
	end
	return clouds
end

function M.blow(clouds, time)
	clouds.blow_from = offset_at(clouds, time)
	clouds.blown_at = time
end

-- 遮蔽只供渲染使用。植物的行动和索敌仍由正常战斗规则决定。
function M.update(clouds, plants, time, dt)
	clouds.offset = offset_at(clouds, time)
	if clouds.blown_at and time - clouds.blown_at >= RETURN_AFTER + TRAVEL / RETURN_SPEED then
		clouds.blown_at, clouds.blow_from = nil, nil
	end
	for _, cloud in ipairs(clouds) do
		cloud.covered = true
	end
	for _, plant in ipairs(plants) do
		local def = Rules.plants[plant.kind]
		local range = def and def.fog_light
		if range and plant.hp > 0 and not plant._removed then
			for _, cloud in ipairs(clouds) do
				local dx = math.abs(cloud.col - plant.col)
				local dy = math.abs(cloud.row - plant.row)
				if range == "wide" and dx <= 3 and dy <= 2 and dx + dy < 5
					or range == "cross" and dx + dy <= 1 then
					cloud.covered = false
				end
			end
		end
	end
	for _, cloud in ipairs(clouds) do
		if cloud.covered then
			cloud.alpha = math.min(1, cloud.alpha + dt)
		else
			cloud.alpha = math.max(0, cloud.alpha - dt)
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
