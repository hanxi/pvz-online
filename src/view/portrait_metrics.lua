-- 竖版布局口径：设计画布尺寸、HUD 上沿与战场视口只在这里定义一次。
--
-- 视图（portrait_battle / portrait_hud）和门禁（tests/portrait_world.lua 的触达与
-- 点格检查）必须读同一组数字，否则「格子不小于 44 CSS px」这类结论会被写死在测试里的
-- 旧常量掩盖过去——布局一改，测试照样绿。
local M = {}

-- 底部卡牌栏高度：两排卡（124×2 + 间距）+ 工具/取消按钮 + 上下留白。
M.bank_height = 448
-- 战场下沿到卡牌栏上沿的间距：留给入场提示、阴影和系统手势区。
M.field_gap = 352
-- 战场视口的左右边距与上沿（顶部状态条之下）。
M.field_x = 36
M.field_w = 828
M.field_y = 284

-- 竖版设计画布：宽固定 900，高按窗口比例取整并夹在 1600~2160 之间。
function M.design(canvas_w, canvas_h)
	local w = 900
	local h = math.floor(math.max(1600, math.min(2160, w * canvas_h / canvas_w)))
	return w, h
end

function M.bank_top(dh)
	return dh - M.bank_height
end

-- 战场视口：原行变成竖直路线，原列变成纵向位置。
function M.battlefield(dh)
	return { x = M.field_x, y = M.field_y, w = M.field_w, h = M.bank_top(dh) - M.field_gap }
end

return M
