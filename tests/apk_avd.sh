#!/usr/bin/env bash
# 只需本地开发镜像。用小型 SDK 替身复现软件模拟下传包后服务重启的情况。
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
[[ ! -L "$root/tmp" ]]
mkdir -p "$root/tmp"
base=$root/tmp
if [[ ${TMPDIR:-} == "$base"/agent-* ]]; then base=$TMPDIR; fi
work=$(mktemp -d "$base/avd-test-XXXXXX")
trap 'rm -rf -- "$work"' EXIT
export TMPDIR="$work" TMP="$work" TEMP="$work" ANDROID_SDK_ROOT="$work/sdk"
cd "$work"
mkdir -p tools tmp sdk/{platform-tools,emulator,system-images/android-30/google_apis/x86_64}
cp "$root/tools/run_apk_avd.sh" tools/
touch sdk/system-images/android-30/google_apis/x86_64/system.img
printf '#!/bin/sh\nexec sleep 90\n' >sdk/emulator/emulator
cat >sdk/platform-tools/adb <<'ADB'
#!/usr/bin/env bash
set -eu
case "$*" in
	start-server) ;;
	*"service check storagestats"*"service check package"*) touch ready ;;
	"shell -n getprop ro.product.cpu.abilist") test -f ready ;;
	"push -Z /test.apk /data/local/tmp/test.apk")
		# 安装前应重新检查两个服务。重复推送会因文件已存在而失败。
		test ! -f pushed
		touch pushed
		rm ready ;;
	"shell -n pm install -r /data/local/tmp/test.apk")
		test -f pushed && test -f ready || exit 2
		if [[ $(cat /test.apk) == bad ]]; then
			echo 'Failure [INSTALL_FAILED_NO_MATCHING_ABIS]' >&2
			exit 1
		fi
		if [[ $(cat /test.apk) == good && ! -f retry ]]; then
			touch retry
			rm ready
			echo 'cmd: Failure calling service package: Broken pipe (32)' >&2
			exit 1
		fi
		touch installed
		echo Success ;;
	"shell -n wm dismiss-keyguard") test -f installed ;;
	"shell -n cmd package resolve-activity --brief "*)
		if [[ ! -f queried && $(cat /test.apk) == good ]]; then
			touch queried
			echo 'No activity found'
			exit 0
		fi
		touch resolved
		echo 'com.LanPiaoPiao.PlantsVsZombiesRH/com.unity3d.player.UnityPlayerActivity' ;;
	"shell -n am start -n com.LanPiaoPiao.PlantsVsZombiesRH/com.unity3d.player.UnityPlayerActivity --es unity -force-gles30")
		test -f resolved
		if [[ $(cat /test.apk) == missing ]]; then echo 'Error type 3'; fi ;;
	logcat*) echo launched ;;
	*) echo "意外的 ADB 调用 $*" >&2; exit 1 ;;
esac
ADB
chmod +x sdk/{emulator/emulator,platform-tools/adb}
echo good > tmp/pvz4.1.apk
tools/run_apk_avd.sh >success.log 2>&1 || { cat success.log; exit 1; }
grep -qx launched success.log
test "$(grep -c '正在安装 APK' success.log)" = 2
echo bad > tmp/pvz4.1.apk
if tools/run_apk_avd.sh >failure.log 2>&1; then exit 1; fi
grep -q INSTALL_FAILED_NO_MATCHING_ABIS failure.log
test "$(grep -c '正在安装 APK' failure.log)" = 1
echo missing > tmp/pvz4.1.apk
if tools/run_apk_avd.sh >missing.log 2>&1; then exit 1; fi
grep -q 'Error type 3' missing.log
test -z "$(find tmp -name 'agent-*' -print -quit)"
test "$(cat tmp/pvz4.1.apk)" = missing
echo 'APK AVD OK'
