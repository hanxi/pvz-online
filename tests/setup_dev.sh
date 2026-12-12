#!/bin/sh
# 离线复现 submodule 克隆完成、尚未检出时中断的状态。
set -eu
root=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
mkdir -p "$root/tmp"
work=$(mktemp -d "${TMPDIR:-$root/tmp}/setup-test.XXXXXX")
trap 'rm -r -- "$work" </dev/null' EXIT
export TMPDIR="$work" GIT_ALLOW_PROTOCOL=file GIT_CONFIG_GLOBAL=/dev/null
cd "$work"
commit_all() {
        git add .
        git -c user.name=test -c user.email=test@example.invalid commit -qm fixture
}

git init -q dep
(
        cd dep
        mkdir -p bin/linux
        touch lua.h bin/linux/luamake
        commit_all
)
git init -q soluna
(
        cd soluna
        git submodule add -q "$work/dep" 3rd/lua
        git submodule add -q "$work/dep" bin/luamake-bin
        commit_all
)
git init -q project
cd project
mkdir tools
cp "$root/tools/setup_dev.sh" tools/
touch Makefile
git submodule add -q "$work/soluna" 3rd/soluna
for name in jsonlua lsocket mbedtls; do
        git submodule add -q "$work/dep" "3rd/$name"
done
commit_all

# 保留 HEAD 和 .git，模拟 git clone --no-checkout。
interrupt_checkout() {
        mv "$1" "$1.old"
        mkdir "$1"
        mv "$1.old/.git" "$1/"
        (cd "$1" && unlink "$(git rev-parse --git-path index)")
}
interrupt_checkout 3rd/soluna
interrupt_checkout 3rd/jsonlua
sh tools/setup_dev.sh --submodules-only
test -f 3rd/jsonlua/lua.h
interrupt_checkout 3rd/soluna/bin/luamake-bin
echo local >3rd/soluna/3rd/lua/lua.h
git -C 3rd/lsocket rm -q lua.h
sh tools/setup_dev.sh --submodules-only
test -f 3rd/soluna/bin/luamake-bin/bin/linux/luamake
test "$(cat 3rd/soluna/3rd/lua/lua.h)" = local
test ! -e 3rd/lsocket/lua.h

interrupt_checkout 3rd/mbedtls
echo local >3rd/mbedtls/lua.h
if sh tools/setup_dev.sh --submodules-only >"$work/conflict.log" 2>&1; then
        exit 1
fi
grep -q '缺少 Git 索引' "$work/conflict.log"
test "$(cat 3rd/mbedtls/lua.h)" = local
