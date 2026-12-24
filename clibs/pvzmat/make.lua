-- wasm side module（材质 + 网络桥）与 Android 材质模块。
--
-- 由工程根 make.lua 在 -compiler emcc 下 import。native 的 pvzmat 仍走
-- `make pvzmat`（pvz_material.c 自己的 extlua_init），这里额外把 web_init.c
-- 与 soluna_netjs.c 编进来，组成一个 side module：
--   ext.material.perspective_quad  骨骼部件的水平镜像/非均匀缩放
--   ext.material.sdf_rrect         无纹理的 SDF 圆角矩形
--   soluna.netjs                   浏览器 WebSocket / fetch 桥
-- main.game 只需通过 extlua_preload : pvzmat 加载一次。
local lm = require "luamake"
local platform = require "bee.platform"
local fs = require "bee.filesystem"

lm.rootdir = lm.basedir
local engine = lm.basedir / (lm.soluna_source or "3rd/soluna")
local web = lm.compiler == "emcc"

local host = platform.os == "windows" and "win32" or platform.os == "macos"
	and (platform.Arch == "arm64" and "osx_arm64" or "osx")
	or (platform.Arch == "arm64" and "linux_arm64" or "linux")
local lang = web and "wgsl" or lm.os == "android" and "glsl310es"
	or lm.os == "windows" and "hlsl4" or lm.os == "macos" and "metal_macos" or "glsl430"
local shader = lm.outputdir / "perspective_quad.glsl.h"

lm:runlua "pvzmat_shader" {
	script = engine / "clibs/soluna/shader2c.lua",
	inputs = { "clibs/pvzmat/perspective_quad.glsl" },
	outputs = { shader },
	args = { engine / "bin/sokol-tools-bin/bin" / host / ("sokol-shdc" .. (lm.os == "windows" and ".exe" or "")),
		"$in", "$out", lang },
}

lm:dll(lm.os == "android" and "libpvzmat" or "pvzmat") {
	sources = {
		"clibs/pvzmat/pvz_material.c",
		web and "clibs/pvzmat/web_init.c",
		web and "clibs/netjs/soluna_netjs.c",
		engine / "extlua/extlua.c",
		engine / "extlua/materialapi.c",
	},
	objdeps = { "pvzmat_shader" },
	includes = { engine / "3rd/lua", engine / "3rd", engine / "extlua", lm.outputdir },
	-- web_init.c 提供统一的 extlua_init，pvz_material.c 里的那份要关掉。
	defines = { web and "PVZ_MAT_WEB_COMBINED=1" },
	emcc = {
		flags = { "-pthread", "-fPIC", "-fwasm-exceptions" },
		ldflags = { "-pthread", "-fwasm-exceptions" },
	},
}
