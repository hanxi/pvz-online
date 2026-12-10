-- 内容一致性校验（纯 Lua，不依赖 soluna）。
-- 返回 { ok, errors, warnings, stats }；错误表示数据不可用，警告表示缺资源但还能跑。
local M = {}

local function push(list, fmt, ...)
	list[#list + 1] = select("#", ...) > 0 and fmt:format(...) or fmt
end

function M.run()
	local Catalog = require "src.data.catalog"
	Catalog.reset()

	local errors, warnings = {}, {}
	local stats = {}

	local stages = Catalog.stages()
	if not stages then
		return { ok = false, errors = { "gen/data/stages.lua 不可用" }, warnings = warnings, stats = stats }
	end
	local scenes = Catalog.scenes()
	if not scenes then
		return { ok = false, errors = { "gen/data/scenes.lua 不可用" }, warnings = warnings, stats = stats }
	end

	stats.stages = #stages
	stats.scenes = 0
	for _ in pairs(scenes) do
		stats.scenes = stats.scenes + 1
	end

	-- 1) 关卡元数据
	local kind_count = { level = 0, customIZ = 0 }
	local seen_id = {}
	for _, stage in ipairs(stages) do
		if not stage.id then
			push(errors, "关卡缺少 id: %s", tostring(stage.file))
		elseif seen_id[stage.id] then
			push(errors, "关卡 id 重复: %s", tostring(stage.id))
		else
			seen_id[stage.id] = true
		end
		if stage.kind then
			kind_count[stage.kind] = (kind_count[stage.kind] or 0) + 1
		else
			push(errors, "关卡缺少 kind: %s", tostring(stage.file))
		end
		local scene = scenes[stage.sceneKey]
		if not scene then
			push(errors, "关卡 %s 的场景不存在: %s", tostring(stage.file), tostring(stage.sceneKey))
		end
		if stage.maxWave and (stage.maxWave < 1 or stage.maxWave > 60) then
			push(errors, "关卡 %s 的 maxWave 越界: %s", tostring(stage.file), tostring(stage.maxWave))
		end
		if stage.theSun and stage.theSun < 0 then
			push(errors, "关卡 %s 的 theSun 为负: %s", tostring(stage.file), tostring(stage.theSun))
		end
	end
	stats.level = kind_count.level
	stats.customIZ = kind_count.customIZ

	-- 2) 场景几何
	for key, scene in pairs(scenes) do
		if type(scene.rows) ~= "number" or scene.rows < 1 or scene.rows > 7 then
			push(errors, "场景 %s 的 rows 非法: %s", key, tostring(scene.rows))
		end
		if type(scene.cols) ~= "number" or scene.cols < 1 then
			push(errors, "场景 %s 的 cols 非法: %s", key, tostring(scene.cols))
		end
		local grid = scene.grid
		if type(grid) ~= "table" or not (grid.x and grid.y and grid.cw and grid.ch)
			or grid.cw <= 0 or grid.ch <= 0 then
			push(errors, "场景 %s 的 grid 非法", key)
		end
		for _, row in ipairs(scene.waterRows or {}) do
			if row < 1 or row > (scene.rows or 0) then
				push(errors, "场景 %s 的 waterRows 越界: %s", key, tostring(row))
			end
		end
		for _, cell in ipairs(scene.waterCells or {}) do
			if cell.col < 1 or cell.col > (scene.cols or 0) or cell.row < 1 or cell.row > (scene.rows or 0) then
				push(errors, "场景 %s 的 waterCells 越界: (%s,%s)", key, tostring(cell.col), tostring(cell.row))
			end
		end
	end

	-- 3) 关卡明细与实体闭包
	local plants, zombies = {}, {}
	stats.convay = 0
	stats.iz = 0
	stats.missing_art = 0
	local detail_missing = 0
	for _, stage in ipairs(stages) do
		local detail = Catalog.stage_detail(stage.id)
		if type(detail) ~= "table" or not detail.file then
			detail_missing = detail_missing + 1
		else
			if detail.convay then
				stats.convay = stats.convay + 1
			end
			for _, id in ipairs(detail.usePlant or {}) do
				if id == nil or id == "" then
					push(errors, "关卡 %s 的卡池含空 id", tostring(stage.file))
				end
				plants[id] = true
			end
			for _, id in ipairs(detail.zombiesToAppear or {}) do
				zombies[id] = true
			end
			for _, item in ipairs(detail.prePlant or {}) do
				plants[item.id] = true
				local scene = scenes[stage.sceneKey]
				if scene and item.col and item.row then
					if item.col < 1 or item.col > scene.cols or item.row < 1 or item.row > scene.rows then
						-- 客户端编辑器允许把植物摆到草坪外（实测 1 例：level1288 的 Day 场景摆了第 6 行）。
						-- 这是数据现状，不是生成错误；P3 构建关卡时按场景行列裁剪。
						stats.preplant_outside = (stats.preplant_outside or 0) + 1
						warnings[#warnings + 1] = ("关卡 %s 的预置植物在场景外: %s (%s,%s)"):format(
							tostring(stage.file), tostring(item.id), tostring(item.col), tostring(item.row))
					end
				end
			end
			for _, item in ipairs(detail.izPlants or {}) do
				plants[item.id] = true
			end
			for _, id in ipairs(detail.izZombies or {}) do
				zombies[id] = true
			end
			if stage.kind == "customIZ" then
				stats.iz = stats.iz + 1
				if not (detail.izPlants and #detail.izPlants > 0) then
					warnings[#warnings + 1] = ("IZ 关卡 %s 没有预置植物"):format(tostring(stage.file))
				end
				if detail.redlineColumn == nil then
					warnings[#warnings + 1] = ("IZ 关卡 %s 没有 redlineColumn"):format(tostring(stage.file))
				end
			end
		end
	end
	if detail_missing > 0 then
		push(errors, "stage_units 缺少 %d 个关卡的明细", detail_missing)
	end

	stats.plants = 0
	stats.zombies = 0
	for id in pairs(plants) do
		stats.plants = stats.plants + 1
		local unit, err = Catalog.plant(id)
		if not unit then
			push(errors, "卡池引用了不存在的植物: %s (%s)", tostring(id), tostring(err))
		else
			if unit.cost == nil or unit.cd == nil then
				warnings[#warnings + 1] = ("植物 %s 缺 cost/cd"):format(id)
			end
			if unit.art and unit.art.missing then
				stats.missing_art = stats.missing_art + 1
			end
		end
	end
	for id in pairs(zombies) do
		stats.zombies = stats.zombies + 1
		local unit, err = Catalog.zombie(id)
		if not unit then
			push(errors, "出怪池引用了不存在的僵尸: %s (%s)", tostring(id), tostring(err))
		else
			if unit.hp == nil then
				warnings[#warnings + 1] = ("僵尸 %s 缺 hp"):format(id)
			end
			if unit.art and unit.art.missing then
				stats.missing_art = stats.missing_art + 1
			end
		end
	end

	-- 4) 规模门槛（297 关是硬约束）
	if stats.stages ~= 297 then
		push(errors, "关卡数应为 297，实际 %d", stats.stages)
	end
	if stats.scenes < 19 then
		push(errors, "场景数少于 19，实际 %d", stats.scenes)
	end

	return {
		ok = #errors == 0,
		errors = errors,
		warnings = warnings,
		stats = stats,
	}
end

return M
