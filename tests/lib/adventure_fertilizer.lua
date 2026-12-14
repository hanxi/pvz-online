local M = {}

local function available_bag(world)
	for _, part in ipairs(world.equipment) do
		if part.kind == "fertilizer" and not part.held_by and part.life > 0 then
			return part
		end
	end
end

function M.available(world)
	local held = world.held_equipment[1]
	return held and held.kind == "fertilizer" or not held and available_bag(world) ~= nil
end

function M.reserve(world)
	if world.held_equipment[1] then return end
	local bag = available_bag(world)
	if bag and bag.life <= 1 then world:pick_equipment(bag.id, 1) end
end

function M.use(world, col, row)
	local held = world.held_equipment[1]
	local bag = held or available_bag(world)
	if not bag or bag.kind ~= "fertilizer" or not world:fertilizer_candidate(col, row) then return false end
	if not held and not world:pick_equipment(bag.id, 1) then return false end
	return world:use_equipment(col, row, 1)
end

return M
