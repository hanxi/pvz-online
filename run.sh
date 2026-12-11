#!/bin/sh
# 启动 PVZ（Soluna/Lua 版）。
# 首次使用：make setup && make engine && make data assets
# 本机没有编译环境（或只想在浏览器里看）时用 Web 版：tools/run_web.sh
set -e

cd "$(dirname "$0")"

# 引擎产物按平台分目录（3rd/soluna/make.lua 的 lm.bindir = bin/<os>/<mode>）。
# 早先这里写死 macos，Linux 上必然找不到；现在跟 Makefile 的口径对齐。
case "$(uname -s)" in
Darwin)
	ENGINE=3rd/soluna/bin/macos/release/soluna
	;;
Linux)
	ENGINE=3rd/soluna/bin/linux/release/soluna
	;;
MINGW* | MSYS* | CYGWIN*)
	ENGINE=3rd/soluna/bin/windows/release/soluna.exe
	;;
*)
	echo "unsupported platform: $(uname -s)" >&2
	exit 1
	;;
esac
if [ ! -x "$ENGINE" ]; then
	echo "engine not found: $ENGINE" >&2
	echo "run: make setup engine   # native 构建；编不了（缺 glibc/编译器）时用 Web 版：tools/run_web.sh" >&2
	exit 1
fi

if [ ! -f build/atlas/battle.dl ]; then
	echo "warning: runtime assets missing (run: make data assets)" >&2
fi

# extlua 外部模块（材质 sample、网络 lsocket / tls）的查找路径。引擎内置 cpath 只有 ./?.so，
# 而 main.game 的键不会进命令行 args，只能用 cpath= 覆盖。
CPATH='./?.so;./build/lib/?.dylib;./build/lib/?.so;./build/lib/?.dll;./3rd/soluna/bin/macos/release/?.so;./3rd/soluna/bin/linux/release/?.so'

exec "$ENGINE" main.game cpath="$CPATH" "$@"
