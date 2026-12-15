-- 当前窗口缩放与设计画布四周的留边（Canvas:resize 写入）。
--
-- 单独一个模块是为了不制造依赖环：Canvas 要写它、自绘 UI（theme）要读它，
-- 两边都只依赖这个文件。默认 1（纯 Lua 测试没有窗口，就按设计像素 1:1）。
local M = { scale = 1, margin_x = 0, margin_y = 0 }

function M.set_scale(s)
	s = tonumber(s)
	if s and s > 0 and s ~= M.scale then
		M.scale = s
	end
end

return M
