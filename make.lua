-- 工程根的 luamake 入口：只构建 wasm 侧的 extlua side module，不参与引擎。
--
--   cd 3rd/soluna && ./bin/luamake-bin/bin/linux/luamake -compiler emcc   # 先出 soluna.js/wasm
--   ./3rd/soluna/bin/luamake-bin/bin/linux/luamake -compiler emcc        # 再出 bin/wasm/pvzmat.wasm
--
-- native 用 Makefile（make engine / make pvzmat），不走本文件；这里保留 native 分支
-- 只是让 luamake 在没传 -compiler emcc 时也能解析。
local lm = require "luamake"
local fs = require "bee.filesystem"

lm.basedir = fs.current_path()
lm.web = lm.compiler == "emcc"
lm.builddir = lm.web and "build/wasm" or "build/native"
lm.bindir = lm.web and "bin/wasm" or "bin/native"
lm.outputdir = lm.basedir / lm.builddir
lm:conf { c = "c11", cxx = "c++20", emcc = { c = "gnu11" } }

lm:import "clibs/pvzmat/make.lua"
lm:default "pvzmat"
