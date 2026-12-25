-- 触达兜底（设计像素）：Spec 要求触达区按屏幕逻辑像素验收——至少 44、优先 48。
--
-- 版式里的尺寸是按设计画布写的，窗口变小整张画面等比缩小：48 设计像素的按钮在
-- 1280×720 横版只有 32 逻辑像素。app 按当前 scale 把目标逻辑像素换算成设计像素写进
-- M.min（src/app.lua 的 configure_canvas），控件在构造/重排时把自己加到位：
--   * Button：短边不足就以中心为基准长大（画面与命中区一致，不做看不见的命中区）
--   * Slider：命中区上下外扩到 M.min
--   * Link：高亮条与命中区一起长高
-- M.min == 0 表示不兜底（宿主单测、字体未就绪时）。
local M = { min = 0 }

-- 把矩形以中心为基准加到 min_touch（只长大，不缩小）
function M.fit(x, y, w, h)
	local m = M.min
	if m > 0 and type(x) == "number" and type(y) == "number" then
		local gw, gh = math.max(0, m - w), math.max(0, m - h)
		x, y, w, h = x - gw / 2, y - gh / 2, w + gw, h + gh
	end
	return x, y, w, h
end

-- 命中区上下各要外扩多少，才能让 h + 2*pad 不小于 min_touch
function M.pad(h, base)
	local m = M.min
	if m <= 0 then
		return base
	end
	return math.max(base, (m - h) / 2)
end

-- 命中区高度：至少 min_touch
function M.height(h)
	local m = M.min
	return m > 0 and math.max(h, m) or h
end

return M
