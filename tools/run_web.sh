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
# 重跑是覆盖式的：先停掉同名容器，再停掉占着目标端口的本项目容器（pvz-web-run /
# pvz-web-dev、其他 pvz-web-* 或同一镜像起的），端口固定不漂移。还占着就是别的
# 进程，报错并打印占用者，换端口用 --port。
#
# 开发模式（--dev）只解包一次镜像里的站点壳（index.html + JS + wasm 运行时）到
# build/dev/html，然后把 src/、gen/、build/atlas、build/audio、main.game… 直接
# 挂进容器；改完存盘刷新浏览器即可，不需要任何 docker build。只有「新增/删除
# 文件」（新 Lua 模块、图集页数变化）才要重跑本命令或加 --watch 让它自动重写清单。
# 站点壳（platform/web/src/*.ts、index.html）变了不在此列：那要正常构建一次镜像。
# side module（bin/wasm/pvzmat.wasm）例外：它由 clibs/ + make.lua 编出，挂的是
# 工作区那份，比源码旧时自动用镜像的 side 阶段重编（不劳驾 emsdk、不用重建整个镜像）。
#
# 环境变量：WEB_IMAGE（默认 pvz-web:web）、WEB_CONTAINER（默认 pvz-web-run）、
# WEB_DEV_CONTAINER（默认 pvz-web-dev）。
# 首次构建要装工具链 + 编 wasm + 全量资源，约十几分钟；之后 docker 层缓存按输入生效：
# 只改 src/ 时只重跑站点打包（实测 ~5s），改 assets/data 才重跑资源管线，动 3rd/ 才重编 wasm。
set -e

cd "$(dirname "$0")/.."

IMAGE=${WEB_IMAGE:-pvz-web:web}
SIDE_IMAGE=$IMAGE-side
CONTAINER=${WEB_CONTAINER:-pvz-web-run}
DEV_CONTAINER=${WEB_DEV_CONTAINER:-pvz-web-dev}
DEV_ROOT=build/dev/html
DOCKERHUB=${DOCKERHUB:-docker1.hanxi.cc}
PORT=8090
BUILD=1
DETACH=0
DEV=0
WATCH=0

usage() {
	# 头部注释一直连到第一个非注释行；按空行截取会把后面的代码也打出来
	awk 'NR > 1 && !/^#/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "$0"
}

while [ $# -gt 0 ]; do
	case "$1" in
	--port)
		PORT=$2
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
		echo "3rd/ 子模块未检出：先跑 make setup" >&2
		exit 1
	fi
	echo "构建 $IMAGE（首次约十几分钟；之后只重跑变化的那一段；DOCKERHUB=$DOCKERHUB）…"
	docker build --build-arg "DOCKERHUB=$DOCKERHUB" -t "$IMAGE" .
elif ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
	echo "镜像 $IMAGE 不存在：去掉 --no-build 先构建一次" >&2
	exit 1
fi

# 上次的同名容器先停掉：docker run --name 会因名字冲突直接失败，
# 它自己占着的端口也会被下面预检算成占用。重跑就等于「停旧的开新的」。
TARGET=$CONTAINER
if [ "$DEV" = 1 ]; then
	TARGET=$DEV_CONTAINER
fi
docker rm -f "$TARGET" >/dev/null 2>&1 || true

# 宿主机端口预检：先摘掉本项目自己的容器，再看剩下的占用者是谁。
# 不向后顺延：地址来回漂（8090→8100→8110）只会让浏览器停在旧端口。
port_busy() {
	if command -v ss >/dev/null 2>&1; then
		ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$1$"
	elif command -v lsof >/dev/null 2>&1; then
		lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1
	else
		return 1
	fi
}

port_holder() {
	if command -v ss >/dev/null 2>&1; then
		ss -ltnp 2>/dev/null | awk -v p=":$1\$" '$4 ~ p' | sed 's/^/  /'
	elif command -v lsof >/dev/null 2>&1; then
		lsof -nP -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | sed 's/^/  /'
	fi
}

# 占着 $PORT 的容器里，属于本项目的（同名 / pvz-web-* / 同一镜像）一并停掉：
# 典型来源是上次前台 Ctrl+C 没落到 docker，或另一个终端跑过 make web / make web-dev。
reclaim_port() {
	_port=$1
	_ids=$(docker ps -q --filter "publish=$_port" 2>/dev/null || true)
	if [ -z "$_ids" ]; then
		# 老 docker 没有 publish 过滤器：按端口映射文本粗筛
		_ids=$(docker ps --format '{{.ID}} {{.Ports}}' 2>/dev/null |
			awk -v p=":$_port->" 'index($0, p) {print $1}')
	fi
	for _id in $_ids; do
		_name=$(docker inspect --format '{{.Name}}' "$_id" 2>/dev/null | sed 's|^/||')
		_img=$(docker inspect --format '{{.Config.Image}}' "$_id" 2>/dev/null || true)
		case "$_name" in
		"$CONTAINER" | "$DEV_CONTAINER" | pvz-web-*) ;;
		*)
			if [ "$_img" != "$IMAGE" ]; then
				echo "端口 $_port 被容器 ${_name:-$_id}（镜像 ${_img:-未知}）占着，不是本项目起的，不动它" >&2
				continue
			fi
			;;
		esac
		echo "停掉占用端口 $_port 的旧容器 ${_name:-$_id}"
		docker rm -f "$_id" >/dev/null 2>&1 || true
	done
}

reclaim_port "$PORT"

# 容器刚摘掉时端口映射未必立刻撤干净，最多等 2 秒再判定
i=0
while [ "$i" -lt 20 ] && port_busy "$PORT"; do
	sleep 0.1
	i=$((i + 1))
done

if port_busy "$PORT"; then
	echo "端口 $PORT 被占用：" >&2
	port_holder "$PORT" >&2
	echo "  不是本项目的容器就手动处理，或换端口：--port 8081" >&2
	exit 1
fi

# bin/wasm/pvzmat.wasm 由 clibs/ + make.lua 编出，--dev 挂的是工作区这份：它比源码
# 旧时浏览器只报 "No preload extlua 'ext.material.sdf_rrect'" 这类缺模块错误，看着像
# Lua 写错，其实只是产物没重编。缺文件也算过期（否则会静默退回镜像里那份）。
side_module_stale() {
	[ -f bin/wasm/pvzmat.wasm ] || return 0
	[ -n "$(find clibs make.lua -newer bin/wasm/pvzmat.wasm -print -quit 2>/dev/null)" ]
}

# 用镜像的 side 阶段重编（等价 make web-ext，只是跑在容器里）：宿主不一定装 emsdk，
# Ubuntu 22.04 上预编译 luamake 还要 glibc ≥ 2.38。产物从中间镜像里取出来，中间镜像
# 用完就删；层缓存留在 builder 里，下次只重跑 clibs 变了的那一段。
rebuild_side_module() {
	echo "重编 side module：bin/wasm/pvzmat.wasm 缺失或比 clibs/ 旧 …"
	docker build --build-arg "DOCKERHUB=$DOCKERHUB" --target side -t "$SIDE_IMAGE" . || {
		echo "side module 重编失败：宿主有 emsdk 时可直接 make web-ext，否则先重建一次镜像" >&2
		exit 1
	}
	_cid=$(docker create "$SIDE_IMAGE")
	mkdir -p bin/wasm
	if ! docker cp "$_cid:/src/bin/wasm/pvzmat.wasm" bin/wasm/pvzmat.wasm; then
		echo "side module 产物拷出失败：镜像里没有 /src/bin/wasm/pvzmat.wasm" >&2
		docker rm -f "$_cid" >/dev/null 2>&1 || true
		docker rmi "$SIDE_IMAGE" >/dev/null 2>&1 || true
		exit 1
	fi
	docker rm "$_cid" >/dev/null
	docker rmi "$SIDE_IMAGE" >/dev/null 2>&1 || true
	echo "side module 已更新（$(wc -c < bin/wasm/pvzmat.wasm | tr -d ' ') bytes）"
}

if [ "$DEV" = 1 ]; then
	command -v python3 >/dev/null 2>&1 || {
		echo "开发模式需要 python3（只用来生成站点清单）" >&2
		exit 1
	}
	# 站点壳（index.html / JS 包 / wasm 运行时）从镜像里解包一次，之后按镜像 ID 复用。
	IMAGE_ID=$(docker image inspect "$IMAGE" --format '{{.Id}}')
	# --dev 只挂游戏文件，站点壳（index.html / JS 包 / wasm 运行时）来自镜像：壳改过却
	# 忘了重建镜像时，浏览器刷新永远是旧页面（典型症状：仍然只有一块黑画布 +
	# 「加载资源 x/94」，没有 #loading 那张进度卡）。
	# 分两类报，因为后果不一样：
	#   shell  浏览器直接加载的壳，--dev 下改了看不到，必须重建镜像；
	#   build  只在镜像构建期跑的脚本（prepare:runtime 等），影响的是镜像里的站点
	#          产物与 make web-dist，--dev 的清单由 tools/web_root.py 现场算，不受影响。
	# platform/web/ 下的 README、_headers、dist 不参与 nginx 试玩壳检查。public/ 是 prepare:runtime
	# 的产物（仓库里没有跟踪文件），本地跑过构建就会比镜像新，也不参与判定。
	IMAGE_CREATED=$(docker image inspect "$IMAGE" --format '{{.Created}}')
	STALE=$(python3 - "$IMAGE_CREATED" <<'PY'
import datetime
import os
import re
import sys

# docker inspect 给的是纳秒精度（9 位小数），fromisoformat 只认≤6 位
stamp = re.sub(r'\.(\d{6})\d*', r'.\1', sys.argv[1].strip())
if stamp.endswith('Z'):
    stamp = stamp[:-1] + '+00:00'
created = datetime.datetime.fromisoformat(stamp).timestamp()


def newer(paths):
    return sorted(p for p in paths if os.path.isfile(p) and os.path.getmtime(p) > created)


shell = [
    'platform/web/index.html',
    'platform/web/package.json',
    'platform/web/vite.config.ts',
    'platform/web/tsconfig.json',
    'docker/nginx.conf',
]
for root, dirs, files in os.walk('platform/web/src'):
    dirs[:] = [d for d in dirs if d not in ('node_modules', 'dist')]
    shell.extend(os.path.join(root, name) for name in files)

build = []
for root, dirs, files in os.walk('platform/web/scripts'):
    dirs[:] = [d for d in dirs if d != 'node_modules']
    build.extend(os.path.join(root, name) for name in files)

for path in newer(shell):
    print('shell\t' + path)
for path in newer(build):
    print('build\t' + path)
PY
	) || true
	SHELL_STALE=$(printf '%s\n' "$STALE" | awk -F '\t' '$1 == "shell" { print $2 }')
	BUILD_STALE=$(printf '%s\n' "$STALE" | awk -F '\t' '$1 == "build" { print $2 }')
	if [ -n "$SHELL_STALE" ]; then
		STALE_N=$(printf '%s\n' "$SHELL_STALE" | wc -l | tr -d ' ')
		echo "⚠ 站点壳有 $STALE_N 个文件比镜像新：--dev 不挂壳，刷新仍然是旧页面。" >&2
		printf '%s\n' "$SHELL_STALE" | sed -n '1,5s/^/    /p' >&2
		if [ "$STALE_N" -gt 5 ]; then
			echo "    …" >&2
		fi
		echo "  先重建镜像：docker build --build-arg DOCKERHUB=$DOCKERHUB -t $IMAGE ." >&2
	fi
	if [ -n "$BUILD_STALE" ]; then
		echo "ℹ 镜像的站点产物是旧构建脚本生成的：$(printf '%s\n' "$BUILD_STALE" | tr '\n' ' ')" >&2
		echo "  只影响镜像/Docker 里的站点产物与 make web-dist、部署；--dev 的清单由 tools/web_root.py 现场生成，不受影响。" >&2
		echo "  想让镜像跟上（并清掉这条提示）就重建一次。" >&2
	fi
	if side_module_stale; then
		rebuild_side_module
	fi
	if [ "$(cat "$DEV_ROOT/.image" 2>/dev/null || true)" != "$IMAGE_ID" ]; then
		echo "解包镜像里的站点壳与运行时 → $DEV_ROOT …"
		rm -rf "$DEV_ROOT"
		mkdir -p "$DEV_ROOT"
		CID=$(docker create "$IMAGE")
		docker cp "$CID:/usr/share/nginx/html/." "$DEV_ROOT" >/dev/null
		docker rm "$CID" >/dev/null
		cp "$DEV_ROOT/game/manifest.json" "$DEV_ROOT/game/.release-manifest.json"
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
