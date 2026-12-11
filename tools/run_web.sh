#!/bin/sh
# Web(wasm) 版一键启动：构建镜像（可选）→ 起容器 → 打印地址。
#
#   tools/run_web.sh                    # 构建并前台运行，Ctrl+C 停止
#   tools/run_web.sh --detach           # 后台运行（容器名 pvz-web-run）
#   tools/run_web.sh --no-build         # 跳过构建，直接跑现有镜像
#   tools/run_web.sh --port 8080        # 换端口
#   tools/run_web.sh --dockerhub docker.io   # 海外构建不加速
#
# 环境变量：WEB_IMAGE（默认 pvz-web:web）、WEB_CONTAINER（默认 pvz-web-run）。
# 首次构建要编 wasm 运行时 + 全量资源，约十几分钟；之后改 Lua/站点会重跑资源管线。
set -e

cd "$(dirname "$0")/.."

IMAGE=${WEB_IMAGE:-pvz-web:web}
CONTAINER=${WEB_CONTAINER:-pvz-web-run}
DOCKERHUB=${DOCKERHUB:-docker1.hanxi.cc}
PORT=8090
PORT_EXPLICIT=0
BUILD=1
DETACH=0

usage() {
	sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
	case "$1" in
	--port)
		PORT=$2
		PORT_EXPLICIT=1
		shift 2
		;;
	--image)
		IMAGE=$2
		shift 2
		;;
	--dockerhub)
		DOCKERHUB=$2
		shift 2
		;;
	--no-build)
		BUILD=0
		shift
		;;
	--detach)
		DETACH=1
		shift
		;;
	-h|--help)
		usage
		exit 0
		;;
	*)
		echo "未知参数：$1（--help 看用法）" >&2
		exit 2
		;;
	esac
done

command -v docker >/dev/null 2>&1 || {
	echo "需要 docker：本机没装，或不在 PATH 里" >&2
	exit 1
}
docker info >/dev/null 2>&1 || {
	echo "docker daemon 没在运行（或当前用户无权限）" >&2
	exit 1
}

if [ "$BUILD" = 1 ]; then
	# 构建上下文要带已检出的子模块（Dockerfile 里不联网 clone）。
	if [ ! -f 3rd/soluna/3rd/lua/lua.h ]; then
		echo "3rd/ 子模块未检出：先跑 git submodule update --init --recursive" >&2
		exit 1
	fi
	echo "构建 $IMAGE（首次约十几分钟；DOCKERHUB=$DOCKERHUB）…"
	docker build --build-arg "DOCKERHUB=$DOCKERHUB" -t "$IMAGE" .
elif ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
	echo "镜像 $IMAGE 不存在：去掉 --no-build 先构建一次" >&2
	exit 1
fi

# 宿主机端口预检：显式 --port 被占直接报错；默认 8090 被占则向后顺延，
# 避免 docker run 抛一屏 networking 错误。
port_busy() {
	if command -v ss >/dev/null 2>&1; then
		ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$1$"
	elif command -v lsof >/dev/null 2>&1; then
		lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1
	else
		return 1
	fi
}

if port_busy "$PORT"; then
	if [ "$PORT_EXPLICIT" = 1 ]; then
		echo "端口 $PORT 已被占用：换一个 --port，或先停掉占用它的进程" >&2
		exit 1
	fi
	OLD_PORT=$PORT
	PORT=$((PORT + 10))
	while [ "$PORT" -le 8199 ] && port_busy "$PORT"; do
		PORT=$((PORT + 1))
	done
	if [ "$PORT" -gt 8199 ]; then
		echo "8090 附近端口都被占用：用 --port 指定一个空闲端口" >&2
		exit 1
	fi
	echo "端口 $OLD_PORT 已被占用，改用 $PORT"
fi

if [ "$DETACH" = 1 ]; then
	docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
	docker run -d --name "$CONTAINER" -p "$PORT:8080" "$IMAGE" >/dev/null
	echo "已启动：http://localhost:$PORT"
	echo "日志：docker logs -f $CONTAINER    停止：docker rm -f $CONTAINER"
else
	echo "启动：http://localhost:$PORT （Ctrl+C 停止）"
	exec docker run --rm --name "$CONTAINER" -p "$PORT:8080" "$IMAGE"
fi
