-- 配表访问层（兼容入口）：真正的加载与索引在 src/data/catalog.lua。
-- 保留这些函数是为了不动现有调用点（main_menu 的统计、tests/run.lua 的配表断言）。
local Catalog = require "src.data.catalog"

local M = {}

function M.stages()
	return Catalog.raw "stages"
end

function M.plants()
	return Catalog.raw "plants"
end

function M.zombies()
	return Catalog.raw "zombies"
end

function M.stage_count()
	local s = M.stages()
	return s and s.count or 0
end

function M.plant_count()
	local p = M.plants()
	return p and p.count or 0
end

function M.zombie_count()
	local z = M.zombies()
	return z and z.count or 0
end

return M
