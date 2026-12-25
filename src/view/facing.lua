-- 竖版角色朝向：植物朝上、僵尸朝下。
-- 方向匹配美术由素材管线在装载时注册（新增美术走现有图集与流式分包链，不手改生成物）。
-- 没有注册时竖版回退侧视骨架占位，Actors.facing_placeholder 会标出来，
-- 供验收与门禁判断「角色朝向是否已经是成品」。
local M = {}

local FACING = {}

-- 素材装载时注册：Facing.register("PeaShooter", "up", "<图集精灵名>")
function M.register(kind, facing, art)
	if type(kind) ~= "string" or type(art) ~= "string" then
		return false
	end
	if facing ~= "up" and facing ~= "down" then
		return false
	end
	FACING[kind] = FACING[kind] or {}
	FACING[kind][facing] = art
	return true
end

function M.art(kind, facing)
	local entry = FACING[kind]
	return entry and entry[facing] or nil
end

-- 启动时把 src/data/facing.lua 的映射注册进来（素材管线产出的精灵名）。
-- 返回注册条数；映射里的精灵还没随包装载时，绘制会按「图集里没有」回退占位。
function M.load()
	local ok, art = pcall(require, "src.data.facing")
	if not ok or type(art) ~= "table" then
		return 0
	end
	local n = 0
	for kind, dirs in pairs(art) do
		for facing, sprite in pairs(dirs) do
			if M.register(kind, facing, sprite) then
				n = n + 1
			end
		end
	end
	return n
end

function M.registered(kind)
	return FACING[kind] ~= nil
end

function M.clear()
	FACING = {}
end

return M
