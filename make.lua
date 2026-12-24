-- 工程根的 luamake 入口：构建 wasm side module 或 Android 自有模块，引擎复用上游入口。
--
--   cd 3rd/soluna && ./bin/luamake-bin/bin/linux/luamake -compiler emcc   # 先出 soluna.js/wasm
--   ./3rd/soluna/bin/luamake-bin/bin/linux/luamake -compiler emcc        # 再出 bin/wasm/pvzmat.wasm
--
-- 桌面 native 用 Makefile（make engine / make pvzmat）；Android 由 platform/android/build.sh 调用。
local lm = require "luamake"
local fs = require "bee.filesystem"

lm.basedir = fs.current_path()
if lm.os == "android" then
	lm:import "platform/android/make.lua"
	return
end
lm.web = lm.compiler == "emcc"
lm.builddir = lm.web and "build/wasm" or "build/native"
lm.bindir = lm.web and "bin/wasm" or "bin/native"
lm.outputdir = lm.basedir / lm.builddir
lm:conf { c = "c11", cxx = "c++20", emcc = { c = "gnu11" } }

lm:import "clibs/pvzmat/make.lua"
lm:default "pvzmat"
