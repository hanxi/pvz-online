#!/bin/sh
# HTTP 客户端自测：先跑纯函数单测，再起本地 echo server 跑集成测试。
set -e
cd "$(dirname "$0")/.."

PORT="${HTTP_TEST_PORT:-19627}"
PORT2="${HTTP_TEST_PORT2:-19628}"
python3 tools/http_echo_server.py "$PORT" >/tmp/http_echo.log 2>&1 &
PID=$!
python3 tools/http_echo_server.py "$PORT2" >/tmp/http_echo2.log 2>&1 &
PID2=$!
trap 'kill $PID $PID2 2>/dev/null || true' EXIT

sleep 0.6
lua tests/net/unit.lua
lua tests/net/web.lua
HTTP_TEST_PORT="$PORT" HTTP_TEST_PORT2="$PORT2" lua tests/net/http.lua
