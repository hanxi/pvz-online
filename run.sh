#!/bin/sh
# 启动 PVZ（Soluna/Lua 版）。
# 首次使用：make setup && make engine && make data assets
set -e

cd "$(dirname "$0")"

ENGINE=3rd/soluna/bin/macos/release/soluna
if [ ! -x "$ENGINE" ]; then
	echo "engine not found: $ENGINE" >&2
	echo "run: make setup engine" >&2
	exit 1
fi

if [ ! -f build/atlas/battle.dl ]; then
	echo "warning: runtime assets missing (run: make data assets)" >&2
fi

# extlua 外部模块（材质 sample、网络 lsocket / tls）的查找路径。引擎内置 cpath 只有 ./?.so，
# 而 main.game 的键不会进命令行 args，只能用 cpath= 覆盖。
CPATH='./?.so;./build/lib/?.dylib;./build/lib/?.so;./build/lib/?.dll;./3rd/soluna/bin/macos/release/?.so;./3rd/soluna/bin/linux/release/?.so'

exec "$ENGINE" main.game cpath="$CPATH" "$@"