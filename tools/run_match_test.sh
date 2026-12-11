#!/bin/sh
# 联机门禁：起房间服 → 双 Lua 客户端真打一局 → 再跑房间服协议测试（自带服务进程）。
set -e
cd "$(dirname "$0")/.."

LUA="${LUA:-lua}"
PORT="${MATCH_TEST_PORT:-9612}"
python3 tools/match_server.py "$PORT" --delay 2 >/tmp/pvz-match.log 2>&1 &
PID=$!
trap 'kill $PID 2>/dev/null || true' EXIT

sleep 0.6
MATCH_TEST_PORT="$PORT" "$LUA" tests/match/lua_dual.lua

kill $PID 2>/dev/null || true
wait $PID 2>/dev/null || true
trap - EXIT

python3 tests/match/test_match.py
