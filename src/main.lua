-- 入口：加载字体/精灵/音频，启动默认场景，返回 soluna 需要的 callback 表。
-- 日志尽量不缓冲：tools/autotest.py 靠 tail 实时读 [STATE]/[ERROR]。
-- 注意：soluna 不一定开放 io 库，拿不到 io.stdout 时静默跳过（不能让它把启动搞挂）。
if io and io.stdout and io.stdout.setvbuf then
	pcall(io.stdout.setvbuf, io.stdout, "no")
end

local soluna = require "soluna"
local app = require "src.app"
local fonts = require "src.boot.fonts"
local text = require "src.ui.text"
local sprites = require "src.view.sprites"
local audio = require "src.audio.audio"

soluna.set_window_title "植物大战僵尸 · Soluna"

local args = ...

local loaded = fonts.load()
text.init(loaded.cobj, loaded.ids)
sprites.load()
audio.init()

local ctx = app.new(args)
local scene = (args.scene and tostring(args.scene))
        or os.getenv("PVZ_SCENE")
        or "main_menu"
ctx:switch(scene)

return ctx:callbacks()