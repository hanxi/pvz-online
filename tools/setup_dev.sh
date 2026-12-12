#!/bin/sh
# 初始化 PVZ 本地开发环境（Linux / macOS）。
#
# 幂等：重复执行只补缺失的依赖和产物。
# 用法：tools/setup_dev.sh [选项]，选项见 --help。
set -eu

ROOT=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

GIT_CONFIG_TMP=
cleanup() {
        if [ -n "$GIT_CONFIG_TMP" ]; then
                rm -f "$GIT_CONFIG_TMP"
        fi
}
trap cleanup EXIT HUP INT TERM

SKIP_ENGINE=0
SKIP_ASSETS=0
MINIMAL=0
INSTALL_DEPS=1
RUN_VERIFY=0
SUBMODULES_ONLY=0
PYTHON_BIN=${PYTHON:-}

usage() {
        cat <<'EOF'
用法: tools/setup_dev.sh [选项]

  --skip-engine      跳过 native 引擎（Linux glibc < 2.38 或只开发 Web 时）
  --skip-assets      跳过配表/图集/音频/骨骼（已有 gen/ 与 build/ 时）
  --minimal          资源用最小清单（ASSETS_MINIMAL=1，产物小但大量实体无外观）
  --no-install       Python 依赖缺失时只报错，不自动 pip install
  --python PATH      指定 Python（默认按 Makefile 的候选顺序查找）
  --verify           初始化完成后跑一次 make test
  --submodules-only  只初始化 submodule（make setup 内部用）
  -h, --help         显示本帮助
EOF
}

log() { printf '\n==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

while [ $# -gt 0 ]; do
        case "$1" in
                --skip-engine) SKIP_ENGINE=1 ;;
                --skip-assets) SKIP_ASSETS=1 ;;
                --minimal) MINIMAL=1 ;;
                --no-install) INSTALL_DEPS=0 ;;
                --python)
                        [ $# -ge 2 ] || die "--python 需要路径"
                        PYTHON_BIN=$2
                        shift
                        ;;
                --python=*) PYTHON_BIN=${1#*=} ;;
                --verify) RUN_VERIFY=1 ;;
                --submodules-only) SUBMODULES_ONLY=1 ;;
                -h|--help) usage; exit 0 ;;
                *) usage; die "未知参数: $1" ;;
        esac
        shift
done

[ -f Makefile ] || die "请在仓库根目录运行（找不到 Makefile）"

OS=$(uname -s)
case "$OS" in
        Darwin|Linux) ;;
        *) die "只支持 Linux / macOS，当前是 $OS" ;;
esac

setup_submodules() {
        log "初始化 submodule"
        # 不用 /dev/null：本机全局配置可能同时带 URL 改写和 safe.directory。
        # 用临时 global config 只保留 safe.directory，既避开 https→ssh 改写，也兼容
        # “仓库属主与当前用户不一致”（root 跑 uid 502 的仓库）的情况。
        # 优先使用指定的临时目录，默认放仓库 tmp/。
        mkdir -p "$ROOT/tmp"
        GIT_CONFIG_TMP=$(mktemp "${TMPDIR:-$ROOT/tmp}/pvz-gitconfig.XXXXXX")
        git config --file "$GIT_CONFIG_TMP" --add safe.directory "$ROOT"
        git_submodule() {
                GIT_CONFIG_GLOBAL="$GIT_CONFIG_TMP" git submodule "$@"
        }
        # 先只初始化顶层四个；mbedtls 的 framework / jsonlua 的 test 不参与构建，
        # 不跟 --recursive，避免多下几十 MB。
        git_submodule update --init 3rd/soluna 3rd/lsocket 3rd/mbedtls 3rd/jsonlua
        # 克隆中断后 HEAD 可能已对齐，但索引和工作树尚未创建，update 会跳过检出。
        # 仅恢复只剩 .git 且没有索引的目录，保留用户的删除、未跟踪文件和本地修改。
        recover_checkouts() {
                GIT_CONFIG_GLOBAL="$GIT_CONFIG_TMP" git -C "$1" submodule --quiet foreach '
                        set -e
                        index=$(git rev-parse --git-path index)
                        [ ! -e "$index" ] || exit 0
                        entries=$(ls -A)
                        if [ "$entries" != .git ]; then
                                echo "error: $PWD 缺少 Git 索引，请先检查本地文件" >&2
                                exit 1
                        fi
                        echo "恢复未完成的检出 $PWD"
                        git restore --source=HEAD --staged --worktree -- .
                '
        }
        recover_checkouts .
        # 已检出的依赖不会重复下载，补齐中断时可能遗漏的任意嵌套依赖。
        git_submodule update --init --recursive 3rd/soluna
        recover_checkouts 3rd/soluna
        [ -f 3rd/soluna/3rd/lua/lua.h ] || die "submodule 未就绪：检查 3rd/soluna"
        [ -f 3rd/soluna/bin/luamake-bin/bin/linux/luamake ] \
                || [ -f 3rd/soluna/bin/luamake-bin/bin/linux_arm64/luamake ] \
                || [ -f 3rd/soluna/bin/luamake-bin/bin/osx_arm64/luamake ] \
                || [ -f 3rd/soluna/bin/luamake-bin/bin/osx/luamake ] \
                || die "luamake 缺失：检查 3rd/soluna 是否完整检出"
}

if [ "$SUBMODULES_ONLY" = 1 ]; then
        have git || die "缺少 git"
        setup_submodules
        log "完成"
        exit 0
fi

log "检查基础工具"
for c in git make cc; do
        have "$c" || {
                case "$OS" in
                        Darwin) die "缺少 $c：先装 Xcode Command Line Tools（xcode-select --install）" ;;
                        *) die "缺少 $c：sudo apt-get install build-essential" ;;
                esac
        }
done
if [ "$OS" = Darwin ]; then
        xcode-select -p >/dev/null 2>&1 || die "缺少 Xcode Command Line Tools：xcode-select --install"
fi

# Python：优先用 --python / PYTHON，否则按 Makefile 的候选顺序找。
if [ -z "$PYTHON_BIN" ]; then
        for p in python3 python3.14 python3.13 python3.12 python3.11 \
                /opt/homebrew/bin/python3 /opt/homebrew/bin/python3.14 \
                /usr/local/bin/python3 /usr/bin/python3; do
                if have "$p"; then
                        PYTHON_BIN=$p
                        break
                fi
        done
fi
[ -n "$PYTHON_BIN" ] || die "找不到 Python 3：安装 python3 后重试"
"$PYTHON_BIN" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 8) else 1)' \
        || die "$PYTHON_BIN 版本过低，需要 Python 3.8+"

if ! "$PYTHON_BIN" -c 'import PIL, numpy, fontTools' >/dev/null 2>&1; then
        if [ "$INSTALL_DEPS" = 0 ]; then
                die "缺少 Python 依赖 Pillow/numpy/fonttools；去掉 --no-install 或手动 pip install"
        fi
        log "安装 Python 依赖 Pillow / numpy / fonttools"
        if ! "$PYTHON_BIN" -m pip --version >/dev/null 2>&1; then
                "$PYTHON_BIN" -m ensurepip --upgrade >/dev/null 2>&1 \
                        || die "$PYTHON_BIN 没有 pip：安装 python3-pip 或用 --python 指定别的解释器"
        fi
        PIP_USER=
        if ! "$PYTHON_BIN" -c 'import sys; raise SystemExit(0 if sys.prefix != sys.base_prefix else 1)' >/dev/null 2>&1; then
                PIP_USER=--user
        fi
        pip_install() {
                "$PYTHON_BIN" -m pip install --disable-pip-version-check $PIP_USER "$@" \
                        pillow numpy fonttools
        }
        if ! pip_install; then
                # Ubuntu 24.04 / Homebrew Python 的 PEP 668
                if ! pip_install --break-system-packages; then
                        # 最后尝试不带 --user（root / CI 的受管环境）
                        PIP_USER=
                        pip_install --break-system-packages \
                                || die "Python 依赖安装失败；检查网络或手动执行：$PYTHON_BIN -m pip install pillow numpy fonttools"
                fi
        fi
        "$PYTHON_BIN" -c 'import PIL, numpy, fontTools' >/dev/null 2>&1 \
                || die "Python 依赖安装后仍无法 import；检查 $PYTHON_BIN 的 site-packages"
fi
PYTHON_DESC=$("$PYTHON_BIN" -c 'import sys, PIL, numpy, fontTools; print("%d.%d.%d / Pillow %s / numpy %s / fonttools %s" % (sys.version_info[0], sys.version_info[1], sys.version_info[2], PIL.__version__, numpy.__version__, fontTools.version))')
log "Python: $PYTHON_BIN ($PYTHON_DESC)"
export PYTHON="$PYTHON_BIN"

setup_submodules

if [ "$SKIP_ENGINE" = 0 ]; then
        log "检查 native 引擎工具链"
        if [ "$OS" = Linux ]; then
                # 先查 glibc：旧发行版装了 ninja 也跑不了预编译 luamake。
                glibc=$(getconf GNU_LIBC_VERSION 2>/dev/null | awk '{print $2}' || true)
                if [ -n "$glibc" ] && ! awk -v v="$glibc" 'BEGIN {
                        split(v, a, "."); exit !(a[1] > 2 || (a[1] == 2 && a[2] >= 38))
                }'; then
                        die "当前 glibc $glibc < 2.38：3rd/soluna 的预编译 luamake 跑不起来。
用 Ubuntu 24.04+，或加 --skip-engine 只初始化资源与网络模块；Web 版用 tools/run_web.sh"
                fi
        fi
        have ninja || {
                case "$OS" in
                        Darwin) die "缺少 ninja：brew install ninja" ;;
                        *) die "缺少 ninja：sudo apt-get install ninja-build" ;;
                esac
        }
        if [ "$OS" = Linux ]; then
                if have pkg-config; then
                        missing=
                        for p in fontconfig gl x11 xrandr xi xxf86vm xcursor alsa; do
                                pkg-config --exists "$p" 2>/dev/null || missing="$missing $p"
                        done
                        if [ -n "$missing" ]; then
                                die "缺少 native 构建开发包:$missing
Ubuntu/Debian:
  sudo apt-get install build-essential ninja-build pkg-config libfontconfig1-dev \\
    libgl1-mesa-dev libglu1-mesa-dev libx11-dev libxrandr-dev libxi-dev \\
    libxxf86vm-dev libxcursor-dev libasound2-dev"
                        fi
                else
                        warn "未找到 pkg-config，跳过 fontconfig/GL/X11/ALSA 开发包检查"
                fi
        else
                if have pkg-config && ! pkg-config --exists fontconfig 2>/dev/null; then
                        die "缺少 fontconfig：brew install pkg-config fontconfig"
                fi
        fi

        log "编译 native 引擎 + pvzmat"
        make engine
else
        log "跳过 native 引擎（--skip-engine）"
fi

log "编译宿主测试用 Lua 5.5"
make host-lua

if [ "$SKIP_ASSETS" = 0 ]; then
        log "生成配表 / 图集 / 音频 / 骨骼"
        if [ "$MINIMAL" = 1 ]; then
                make ASSETS_MINIMAL=1 data assets rigs
        else
                make data assets rigs
        fi
else
        log "跳过资源构建（--skip-assets）"
fi

log "编译网络模块 lsocket / tls"
make lsocket tls

if [ "$RUN_VERIFY" = 1 ]; then
        log "运行 make test"
        make test
fi

log "完成"
printf '  Python : %s\n' "$PYTHON_BIN"
if [ "$SKIP_ENGINE" = 0 ]; then
        printf '  启动   : ./run.sh\n'
else
        printf '  引擎   : 未构建（--skip-engine）；Web 用 tools/run_web.sh\n'
fi
printf '  自测   : make test / make verify\n'
