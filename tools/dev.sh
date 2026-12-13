#!/bin/sh
# Docker 开发 / 测试容器（Linux、macOS 通用）。
#
#   tools/dev.sh build            # 构建 dev 工具镜像（只到 Dockerfile 的 dev 阶段）
#   tools/dev.sh test             # 容器内 make test
#   tools/dev.sh verify           # 容器内 make verify（首次自动补 data assets rigs）
#   tools/dev.sh make TARGET…     # 容器内跑任意 make 目标，如 tools/dev.sh make test-tls
#   tools/dev.sh shell            # 进容器 bash（仓库挂在 /src）
#   tools/dev.sh web [参数…]      # 委托 tools/run_web.sh --dev：Web 开发，改完刷新浏览器
#   tools/dev.sh down             # 删掉本工具起的残留容器
#   tools/dev.sh clean            # down + 删除 dev 镜像
#
# 定位：给「没装 native 工具链 / glibc < 2.38 / 只想跑无头测试」的机器用一份
# 固定的 Ubuntu 24.04 工具链。它不替代 native 运行（容器里没有 Metal/GLX），
# 玩本体用 ./run.sh，Web 用 tools/run_web.sh。
#
# 隔离：build/bin（宿主 Lua）与 build/lib/test（宿主 C 模块）是平台相关产物，
# 容器里用 tmpfs 覆盖，避免 macOS 的 Mach-O / dylib 与容器 Linux 互相污染；
# 同理以宿主机 uid/gid 运行，gen/ 与 build/ 的产物不会变成 root 所有。
#
# 环境变量：DEV_IMAGE（默认 pvz-dev:local）、DOCKERHUB（默认 docker1.hanxi.cc，
# 国内加速站；海外直连传 docker.io）、PIP_INDEX_URL（透传给镜像构建）。
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

IMAGE=${DEV_IMAGE:-pvz-dev:local}
DOCKERHUB=${DOCKERHUB:-docker1.hanxi.cc}
LABEL=com.pvz.dev
# tmpfs：宿主编译器的平台产物不能带进容器，容器编的也不必留回宿主。
# 必须带 exec：docker 的 tmpfs 默认 noexec，否则容器里编出的 build/bin/lua 跑不了。
TMPFS_BIN="--tmpfs /src/build/bin:rw,exec,mode=1777,size=64m"
TMPFS_TEST="--tmpfs /src/build/lib/test:rw,exec,mode=1777,size=64m"

usage() {
	sed -n '2,/^$/p' "$0" | sed -n 's/^# \{0,1\}//p'
}

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

need_docker() {
	command -v docker >/dev/null 2>&1 || die "需要 docker：本机没装，或不在 PATH 里"
	docker info >/dev/null 2>&1 || die "docker daemon 没在运行（或当前用户无权限）"
}

image_exists() { docker image inspect "$IMAGE" >/dev/null 2>&1; }

cmd_build() {
	need_docker
	local_args=""
	if [ -n "${PIP_INDEX_URL:-}" ]; then
		local_args="--build-arg PIP_INDEX_URL=$PIP_INDEX_URL"
	fi
	log "构建 $IMAGE（Dockerfile dev 阶段，DOCKERHUB=$DOCKERHUB）"
	# shellcheck disable=SC2086 # 只有 --build-arg KEY=VALUE，不含空白
	docker build --target dev --build-arg "DOCKERHUB=$DOCKERHUB" $local_args -t "$IMAGE" .
}

# 镜像缺失时自动构建一次：日常只有 Dockerfile/toolchain 变了才需要重来。
ensure_image() {
	if ! image_exists; then
		log "dev 镜像 $IMAGE 不存在，先构建（只需一次）"
		cmd_build
	fi
}

# 容器内跑命令：仓库读写挂载 + 宿主 uid/gid + 隔离平台产物。
docker_dev() {
	need_docker
	ensure_image
	# build/ 下的挂载点是宿主的：先占出来，缺目录时 docker 会自己建，
	# 但显式创建能保证 --tmpfs 落在预期位置。
	mkdir -p build/bin build/lib/test tmp
	tty=""
	if [ -t 0 ] && [ -t 1 ]; then
		tty="-it"
	fi
	# rootless docker 里容器 root 已映射到宿主用户，再指定 --user 反而会把
	# gen/ build/ 的产物写成 subuid；只有 rootful 才做 uid/gid 映射。
	user_arg=""
	if ! docker info --format '{{.SecurityOptions}}' 2>/dev/null | grep -q rootless; then
		user_arg="--user $(id -u):$(id -g)"
	fi
	# GIT_CONFIG_* 只给 safe.directory：容器里 uid 与仓库属主通常不一致，
	# 又没有宿主机的 git 配置可用。
	# 不 exec：cmd_test / cmd_verify 需要先补一次产物再跑目标。
	# shellcheck disable=SC2086 # $tty / $user_arg / $TMPFS_* 都是无空白的开关
	docker run --rm $tty \
		--name "pvz-dev-$$" \
		--label "$LABEL=true" \
		$user_arg \
		-e HOME=/tmp \
		-e GIT_CONFIG_COUNT=1 \
		-e GIT_CONFIG_KEY_0=safe.directory \
		-e GIT_CONFIG_VALUE_0=/src \
		$TMPFS_BIN $TMPFS_TEST \
		-v "$ROOT:/src" \
		-w /src \
		"$IMAGE" "$@"
}

has_gen_data() {
	[ -f gen/data/stages.lua ] && [ -f gen/data/plants.lua ] && [ -f gen/data/zombies.lua ] && [ -f gen/data/almanac.lua ]
}

has_full_resources() {
	[ -f gen/data/stream.lua ] || return 1
	[ -f build/stream_plan.json ] || return 1
	[ -f build/atlas/entity_bundles.json ] || return 1
	[ -f gen/rigs.lua ] || return 1
	# gen/rigs 里 tier_*.lua 是多实体聚合表，逐实体骨架才算齐
	for f in gen/rigs/*.lua; do
		[ -e "$f" ] || return 1
		case "$f" in
		*/tier_*) ;;
		*) return 0 ;;
		esac
	done
	return 1
}

cmd_test() {
	# make test 只读 gen/data（配表），没配表时先在容器里生成一次。
	if ! has_gen_data; then
		log "gen/data 缺失，先在容器里生成配表（make data）"
		docker_dev make data
	fi
	docker_dev make test "$@"
}

cmd_verify() {
	# verify 要跑 audit-stream / audit-rigs / audit-assets：需要完整的
	# gen/data + gen/rigs + build/atlas + build/stream_plan.json。
	if ! has_full_resources; then
		log "资源产物不完整，先在容器里跑 make data assets rigs（首次较慢）"
		docker_dev make data assets rigs
	fi
	docker_dev make verify "$@"
}

cmd_down() {
	need_docker
	ids=$(docker ps -aq --filter "label=$LABEL=true" || true)
	if [ -n "$ids" ]; then
		# shellcheck disable=SC2086 # 容器 id 每行一个
		docker rm -f $ids >/dev/null
		echo "已删除容器：$(echo "$ids" | tr '\n' ' ')"
	else
		echo "没有本工具起的容器"
	fi
}

cmd_clean() {
	cmd_down
	if image_exists; then
		docker rmi "$IMAGE" >/dev/null
		echo "已删除镜像：$IMAGE"
	fi
}

cmd=${1:-}
[ $# -gt 0 ] && shift
case "$cmd" in
build) cmd_build ;;
test) cmd_test "$@" ;;
verify) cmd_verify "$@" ;;
make)
	[ $# -gt 0 ] || die "用法：tools/dev.sh make TARGET…（如 make test-tls）"
	docker_dev make "$@"
	;;
shell) docker_dev bash ;;
web) exec sh tools/run_web.sh --dev "$@" ;;
down) cmd_down ;;
clean) cmd_clean ;;
-h | --help | help | "")
	usage
	;;
*)
	usage
	die "未知子命令：$cmd"
	;;
esac
