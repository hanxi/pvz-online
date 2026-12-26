-- make lantern 后运行。逐个核对横版部件、竖版方向图和切层在同一分包内。
local atlas = require "gen.data.atlas"
local rigs = require "gen.rigs"
local facing = require "src.view.facing"
facing.load()
local count = 0
for key, entry in pairs(rigs) do
	local body = require("gen.rigs." .. key)
	local sid = body.parts[2].sprite
	assert(sid > 900000 and atlas["p" .. sid], key)
	assert(atlas["p" .. sid].bundle == entry.bundle, key)
	if entry.kind ~= "props" then
		local direction = entry.kind == "plants" and "up" or "down"
		local art = assert(facing.art(key, direction), key)
		local layer = assert(facing.layers(key, direction), key)
		assert(atlas[art], art)
		for _, part in ipairs(layer.layers) do
			assert(atlas[part.sprite].bundle == atlas[art].bundle, part.sprite)
		end
	end
	count = count + 1
end
assert(count > 0)
print("lantern rigs", count)
local rules = require "src.battle.rules"
for _, group in ipairs { rules.plants, rules.zombies } do
	for key in pairs(group) do
		assert(rigs[key], key)
		assert(atlas[key] and atlas[key].bundle == "cards", key)
	end
end
for name, item in pairs(atlas) do
	local sid = name:match("^p(%d+)$")
	assert(not sid or tonumber(sid) > 900000, name)
end
