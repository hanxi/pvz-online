-- 屋顶钱币共用战斗时钟。面额和翻转分开画，侧边朝向镜头时数字仍能读清。
local sprites = require "src.view.sprites"
local text = require "src.ui.text"
local Rules = require "src.battle.rules"
local M = {}

function M.draw(batch, coin, time, x, y)
	local frame = 1 + (math.floor(time * 12 + 1e-6) + coin.id) % 4
	local key = (coin.value < 100 and "fx_clay_silver_coin_" or "fx_clay_gold_coin_") .. frame
	local id = sprites.get(key)
	if not id then return false end
	local w, h = sprites.size(key)
	local scale = (coin.auto_scale or Rules.adventure_coin.base_scale) / Rules.adventure_coin.base_scale
	batch:layer(scale, x, y)
	batch:layer(62 / h, 0, 0)
	batch:add(id, -w / 2, -h / 2)
	batch:layer()
	local label = tostring(coin.value)
	text.draw(batch, 2, label, -36, 18, 72, 26, 0xff442110)
	text.draw(batch, 2, label, -36, 16, 72, 26, 0xfffff8dc)
	batch:layer()
	return true
end

return M
