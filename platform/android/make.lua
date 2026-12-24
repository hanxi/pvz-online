-- 引擎用 Soluna 自带的 Android 目标；这里仅构建游戏的 extlua 模块。
local lm = require "luamake"
local fs = require "bee.filesystem"

lm.basedir = fs.current_path()
lm.rootdir = lm.basedir
lm.outputdir = lm.basedir / lm.builddir
lm:conf {
	c = "c11",
	cxx = "c++20",
	android = {
		sys = "android29",
		flags = { "-fPIC", lm.mode ~= "debug" and "-O2" },
	},
}

lm:import "../../clibs/pvzmat/make.lua"
local engine = lm.basedir / (lm.soluna_source or "3rd/soluna")
lm.rootdir = lm.basedir

lm:dll "liblsocket" {
	sources = {
		"clibs/lsocket/lsocket_extlua.c",
		"3rd/lsocket/lsocket.c",
		engine / "extlua/extlua.c",
	},
	includes = { engine / "3rd/lua", "3rd/lsocket" },
}

lm:dll "libtls" {
	sources = {
		"clibs/tls/tls.c",
		"clibs/tls/tls_extlua.c",
		"3rd/mbedtls/library/*.c",
		engine / "extlua/extlua.c",
	},
	includes = { engine / "3rd/lua", "3rd/mbedtls/include" },
}

lm:default { "libpvzmat", "liblsocket", "libtls" }
