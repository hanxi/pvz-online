-- 阳光贴图：客户端把一颗太阳做成三层叠图（assets/apk-manifest.json 的 sunParts）：
--   Sun3 大星芒（order 1）+ Sun2 小星芒（order 2）+ Sun1 中心亮球（order 3），
--   三层同心、按原尺寸比例叠在一起才是玩家认识的「带光刺的太阳」。
-- 以前只取了 Sun1（36×36 的亮球），画出来就是一颗普通黄球，看着像用错了资源。
local sprites = require "src.view.sprites"

local M = {}

-- 由外层到内层；NATIVE 是最外层的原始直径，用来把三层当整体缩放
M.LAYERS = {
	"fx_sun_Sun3_22640",
	"fx_sun_Sun2_24275",
	"fx_sun_Sun1_19523",
}
M.NATIVE = 100

-- (x, y) 是太阳中心，size 是最外层直径（设计 px）。缺图时返回 false，调用方自己兜底。
function M.draw(batch, x, y, size)
	local drew = false
	local s = (size or M.NATIVE) / M.NATIVE
	for _, name in ipairs(M.LAYERS) do
		local id = sprites.get(name)
		if id then
			local w, h = sprites.size(name)
			batch:layer(s, x - w * s / 2, y - h * s / 2)
			batch:add(id, 0, 0)
			batch:layer()
			drew = true
		end
	end
	return drew
end

return M
