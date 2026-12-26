-- 入口：加载字体/精灵/音频，启动默认场景，返回 soluna 需要的 callback 表。
-- 日志尽量不缓冲：tools/autotest.py 靠 tail 实时读 [STATE]/[ERROR]。
-- 注意：soluna 不一定开放 io 库，拿不到 io.stdout 时静默跳过（不能让它把启动搞挂）。
if io and io.stdout and io.stdout.setvbuf then
	pcall(io.stdout.setvbuf, io.stdout, "no")
end

-- 启动期任何一步失败（改了 Lua、缺 extlua 模块、素材没就位）都会让 ltask 的 start
-- 服务退出：wasm 侧主线程随后卡在每帧的握手上，浏览器整页无响应，连 F5 都卸载不掉
-- 旧文档，只能关标签页重开。所以整段启动包进 xpcall：出错照样打完整堆栈，但返回一套
-- 空回调让帧循环活着——页面还能用，改完刷新就能重来。
local function boot(...)
	local soluna = require "soluna"
	local app = require "src.app"
	local fonts = require "src.boot.fonts"
	local text = require "src.ui.text"
	local sprites = require "src.view.sprites"
	local audio = require "src.audio.audio"
	local assets = require "src.boot.assets"
	local guard = require "src.boot.guard"

	soluna.set_window_title "植物大战僵尸 · Soluna"
	local platform = soluna.platform
	if platform == "windows" or platform == "macos" or platform == "linux" then
		local icon = require("soluna.file").load "platform/branding/icon-192.png"
		if icon then
			local data, w, h = require("soluna.image").load(icon)
			soluna.set_icon { data = data, w = w, h = h }
		end
	end

	local args = ...

	local loaded = fonts.load()
	text.init(loaded.cobj, loaded.ids)
	-- Web 和 Android 的首屏只装封面缩略图，战斗和卡面包由 App
	-- 的资源门控进场景前 ensure；桌面、PVZ_STREAM=0、以及缺 gen/data/stream.lua
	-- 的构建都走全量（后者没有分包口径，只载 boot 会让实体永远隐形）。
	if assets.enabled and assets.stream() then
		sprites.load_boot()
	else
		sprites.load()
	end
	audio.init()

	-- 竖版方向匹配美术（植物朝上 / 僵尸朝下）：注册实体映射；
	-- 图集里还没有对应精灵时，绘制按占位回退，不影响横版。
	require("src.view.facing").load()

	local ctx = app.new(args)
	local scene = (args.scene and tostring(args.scene))
		or os.getenv("PVZ_SCENE")
		or "main_menu"
	local clay = args.clay or os.getenv("PVZ_CLAY")
	if clay == "portrait" or clay == "landscape" then
		ctx.display_mode = clay
		require("src.platform").display_mode(clay)
		scene = "battle"
		ctx:switch(scene, { clay = true })
	else
		ctx:switch(scene)
	end
	if scene == "main_menu" and soluna.platform == "wasm" and assets.enabled then
		local catalog = require "src.data.catalog"
		local levels = catalog.stages "level"
		local first = levels and levels[1]
		local need = first and assets.level_need(first.id)
		if need then
			assets.request(need.files, true)
		end
	end

	-- 启动兜底只盖住 init；运行期（每帧绘制、每次输入）也会报错，而 soluna 的
	-- render_frame 会把帧回调的错误重新抛出去杀死 start 服务。见 src/boot/guard.lua。
	return guard.callbacks(ctx:callbacks())
end

local ok, cb = xpcall(boot, function (err)
	return tostring(err) .. "\n" .. tostring(debug and debug.traceback("", 2))
end, ...)

if ok then
	return cb
end

-- [BOOT] 前缀给站点壳用：platform/web/src/main.ts 把后面这段显示到页面上的错误条，
-- 不打开 DevTools 也能看到为什么起不来。
print("[BOOT] 启动失败：" .. tostring(cb))

local function idle() end

return {
	-- 帧回调必须留着：引擎每帧要和这个服务握手，服务死掉整页就卡死了
	frame = idle,
	cleanup = idle,
	event = idle,
}
