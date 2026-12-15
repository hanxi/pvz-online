local Catalog = require "src.data.catalog"

local M = {}

-- 按练习顺序列出公开关卡。原始关卡 ID 继续用于图鉴、存档与联机。
local featured = {
	level = { 1034, 1021, 1288, 1172, 1313, 1203, 1206, 1369 },
	customIZ = { 101, 404, 417, 503 },
}

function M.stages(kind)
	local list = {}
	for _, id in ipairs(featured[kind] or {}) do
		local stage = Catalog.stage(id)
		if stage and stage.kind == kind then
			list[#list + 1] = stage
		end
	end
	return list
end

function M.next_stage(id, kind)
	local list = M.stages(kind)
	for i, stage in ipairs(list) do
		if stage.id == id then
			return list[i + 1] and list[i + 1].id
		end
	end
end

return M
