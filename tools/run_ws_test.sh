#!/bin/sh
# WebSocket 客户端自测：起本地 echo server，跑 tests/ws.lua，结束后清理。
set -e
cd "$(dirname "$0")/.."

LUA="${LUA:-lua}"
PORT="${WS_TEST_PORT:-19527}"
python3 tools/ws_echo_server.py "$PORT" >/tmp/ws_echo.log 2>&1 &
PID=$!
trap 'kill $PID 2>/dev/null || true' EXIT

sleep 0.6
WS_TEST_PORT="$PORT" "$LUA" tests/ws.lua