#!/bin/sh
# Web(wasm) 版启动：构建镜像（可选）→ 起容器 → 打印地址。
#
#   tools/run_web.sh                    # 构建并前台运行，Ctrl+C 停止
#   tools/run_web.sh --detach           # 后台运行（容器名 pvz-web-run）
#   tools/run_web.sh --no-build         # 跳过构建，直接跑现有镜像
#   tools/run_web.sh --port 8080        # 换端口
#   tools/run_web.sh --dockerhub docker.io   # 海外构建不加速
#   tools/run_web.sh --dev              # 开发模式：不重建镜像，挂载仓库目录（见下）
#   tools/run_web.sh --dev --watch      # 再盯住文件集变化，新增/删除文件自动生效
#
# 开发模式（--dev）只解包一次镜像里的站点壳（index.html + JS + wasm 运行时）到
# build/dev/html，然后把 src/、gen/、build/atlas、build/audio、main.game… 直接
# 挂进容器；改完存盘刷新浏览器即可，不需要任何 docker build。只有「新增/删除
# 文件」（新 Lua 模块、图集页数变化）才要重跑本命令或加 --watch 让它自动重写清单。
# 站点壳（website/src/*.ts、index.html）变了不在此列：那要正常构建一次镜像。
#
# 环境变量：WEB_IMAGE（默认 pvz-web:web）、WEB_CONTAINER（默认 pvz-web-run）、
# WEB_DEV_CONTAINER（默认 pvz-web-dev）。
# 首次构建要装工具链 + 编 wasm + 全量资源，约十几分钟；之后 docker 层缓存按输入生效：
# 只改 src/ 时只重跑站点打包（实测 ~5s），改 assets/data 才重跑资源管线，动 3rd/ 才重编 wasm。
set -e

cd "$(dirname "$0")/.."

IMAGE=${WEB_IMAGE:-pvz-web:web}
CONTAINER=${WEB_CONTAINER:-pvz-web-run}
DEV_CONTAINER=${WEB_DEV_CONTAINER:-pvz-web-dev}
DEV_ROOT=build/dev/html
DOCKERHUB=${DOCKERHUB:-docker1.hanxi.cc}
PORT=8090
PORT_EXPLICIT=0
BUILD=1
DETACH=0
DEV=0
WATCH=0

usage() {
	sed -n '2,/^$/p' "$0" | sed -n 's/^# \{0,1\}//p'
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
	--dev)
		DEV=1
		shift
		;;
	--watch)
		WATCH=1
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

if [ "$DEV" = 1 ] && docker image inspect "$IMAGE" >/dev/null 2>&1; then
	# 开发模式默认复用现有镜像：为了改一行 Lua 重建镜像本身就违背了 --dev 的意义
	:
elif [ "$BUILD" = 1 ]; then
	# 构建上下文要带已检出的子模块（Dockerfile 里不联网 clone）。
	if [ ! -f 3rd/soluna/3rd/lua/lua.h ]; then
		echo "3rd/ 子模块未检出：先跑 git submodule update --init --recursive" >&2
		exit 1
	fi
	echo "构建 $IMAGE（首次约十几分钟；之后只重跑变化的那一段；DOCKERHUB=$DOCKERHUB）…"
	docker build --build-arg "DOCKERHUB=$DOCKERHUB" -t "$IMAGE" .
elif ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
	echo "镜像 $IMAGE 不存在：去掉 --no-build 先构建一次" >&2
	exit 1
fi

# 同名容器先停掉：否则它自己占着的端口会被下面预检当成「被别人占用」，
# 每次重跑都往 8100/8110 顺延。先删再探，重跑就还在原端口。
if [ "$DEV" = 1 ]; then
	docker rm -f "$DEV_CONTAINER" >/dev/null 2>&1 || true
elif [ "$DETACH" = 1 ]; then
	docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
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

if [ "$DEV" = 1 ]; then
	command -v python3 >/dev/null 2>&1 || {
		echo "开发模式需要 python3（只用来生成站点清单）" >&2
		exit 1
	}
	# 站点壳（index.html / JS 包 / wasm 运行时）从镜像里解包一次，之后按镜像 ID 复用。
	IMAGE_ID=$(docker image inspect "$IMAGE" --format '{{.Id}}')
	# --dev 只挂游戏文件，站点壳来自镜像：壳改过却忘了重建镜像时，浏览器刷新永远是旧页面
	# （典型症状：仍然只有一块黑画布 + 「加载资源 x/94」，没有 #loading 那张进度卡）。
	IMAGE_CREATED=$(docker image inspect "$IMAGE" --format '{{.Created}}')
	if ! python3 - "$IMAGE_CREATED" <<'PY'
import datetime
import os
import re
import sys

# docker inspect 给的是纳秒精度（9 位小数），fromisoformat 只认≤6 位
stamp = re.sub(r'\.(\d{6})\d*', r'.\1', sys.argv[1].strip())
if stamp.endswith('Z'):
    stamp = stamp[:-1] + '+00:00'
created = datetime.datetime.fromisoformat(stamp).timestamp()
newest = 0.0
for base, dirs, files in os.walk('website'):
    dirs[:] = [d for d in dirs if d not in ('node_modules', 'public', 'dist')]
    for name in files:
        newest = max(newest, os.path.getmtime(os.path.join(base, name)))
sys.exit(0 if newest <= created else 1)
PY
	then
		echo "⚠ website/ 里有文件比镜像新：--dev 不挂站点壳，刷新仍然是旧页面。" >&2
		echo "  先重建镜像：docker build --build-arg DOCKERHUB=$DOCKERHUB -t $IMAGE ." >&2
	fi
	if [ "$(cat "$DEV_ROOT/.image" 2>/dev/null || true)" != "$IMAGE_ID" ]; then
		echo "解包镜像里的站点壳与运行时 → $DEV_ROOT …"
		rm -rf "$DEV_ROOT"
		mkdir -p "$DEV_ROOT"
		CID=$(docker create "$IMAGE")
		docker cp "$CID:/usr/share/nginx/html/." "$DEV_ROOT" >/dev/null
		docker rm "$CID" >/dev/null
		printf '%s\n' "$IMAGE_ID" > "$DEV_ROOT/.image"
	fi
	python3 tools/web_root.py --out "$DEV_ROOT/game/manifest.json" --fallback "$DEV_ROOT/game"

	# 目录挂载优先用工作区里的现成产物；缺了就用镜像里那份兜底（挂空目录会 404）。
	# 每个 -v 目标都必须在容器里先存在：父目录 /usr/share/nginx/html 本身是只读挂载，
	# runc 没法在它下面 mkdir 出挂载点，镜像里少了哪个目录（典型是 assets/audio，只有
	# 素材闭包里带文件时才出现在站点）就直接 "create mountpoint … read-only file system"。
	# 所以在 DEV_ROOT 里先占出挂载点：空目录/空文件会被 -v 原样覆盖，镜像里已有的不受影响。
	place_mountpoint() {
		if [ -d "$PWD/$1" ]; then
			mkdir -p "$DEV_ROOT/game/$1"
		else
			mkdir -p "$(dirname "$DEV_ROOT/game/$1")"
			[ -e "$DEV_ROOT/game/$1" ] || : > "$DEV_ROOT/game/$1"
		fi
	}

	MOUNTS=""
	for p in src gen build/atlas build/audio build/fonts assets/audio 3rd/jsonlua bin/wasm; do
		if [ -e "$p" ]; then
			place_mountpoint "$p"
			MOUNTS="$MOUNTS -v $PWD/$p:/usr/share/nginx/html/game/$p:ro"
		fi
	done
	if [ -e main.game ]; then
		place_mountpoint main.game
		MOUNTS="$MOUNTS -v $PWD/main.game:/usr/share/nginx/html/game/main.game:ro"
	fi

	# shellcheck disable=SC2086 # MOUNTS 里只有 -v 与不含空白的路径
	docker run -d --name "$DEV_CONTAINER" -p "$PORT:8080" \
		-v "$PWD/$DEV_ROOT:/usr/share/nginx/html:ro" $MOUNTS "$IMAGE" >/dev/null
	# nginx 起来要 200ms 左右，先探通再报地址，免得刚打开就 connection reset
	i=0
	while [ "$i" -lt 20 ] && command -v curl >/dev/null 2>&1; do
		if curl -fsS -o /dev/null "http://127.0.0.1:$PORT/" 2>/dev/null; then
			break
		fi
		i=$((i + 1))
		sleep 0.15
	done
	echo "开发模式：http://localhost:$PORT （改文件存盘后刷新浏览器；Ctrl+C 只停监听）"
	echo "停止：docker rm -f $DEV_CONTAINER"
	if [ "$WATCH" = 1 ]; then
		echo "监听新增/删除的文件（容器继续跑）…"
		exec python3 tools/web_root.py --out "$DEV_ROOT/game/manifest.json" --fallback "$DEV_ROOT/game" --watch
	fi
	exit 0
fi

if [ "$DETACH" = 1 ]; then
	docker run -d --name "$CONTAINER" -p "$PORT:8080" "$IMAGE" >/dev/null
	echo "已启动：http://localhost:$PORT"
	echo "日志：docker logs -f $CONTAINER    停止：docker rm -f $CONTAINER"
else
	echo "启动：http://localhost:$PORT （Ctrl+C 停止）"
	exec docker run --rm --name "$CONTAINER" -p "$PORT:8080" "$IMAGE"
fi
