#!/usr/bin/env bash
# 在隔离的 Linux 容器中用 ADB 核对 tmp/pvz4.1.apk。Ctrl+C 丢弃模拟器与测试存档。
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
apk="$root/tmp/pvz4.1.apk"
image=${DEV_IMAGE:-pvz-dev:local}
[[ ! -L "$root/tmp" ]] || { echo 'tmp 目录不能是符号链接。' >&2; exit 1; }
[[ -f "$apk" ]] || { echo "找不到 $apk" >&2; exit 1; }
docker image inspect "$image" >/dev/null 2>&1 || {
	echo "请先用 make dev-build 准备 $image，或用 DEV_IMAGE 指定已有的开发镜像。" >&2
	exit 1
}

RUN_TMP=$(mktemp -d "$root/tmp/agent-XXXXXX")
export TMPDIR="$RUN_TMP" TMP="$RUN_TMP" TEMP="$RUN_TMP"
run_id=${RUN_TMP##*/agent-}
run_id=${run_id,,}
name="codex-tmp-$run_id-avd"
cleanup() {
	local status=$? id
	trap - EXIT HUP INT TERM
	id=$(docker ps -aq --filter label=com.openai.codex.managed=true \
		--filter "label=com.openai.codex.run=$run_id" --filter "name=^/$name$") || status=1
	if [[ -n "$id" ]]; then
		docker rm -f "$id" >/dev/null || { echo "未能清理容器 $name ($id)" >&2; status=1; }
	fi
	if [[ -d "$RUN_TMP" && ! -L "$RUN_TMP" ]]; then find "$RUN_TMP" -depth -delete || status=1; fi
	if [[ -e "$RUN_TMP" || -L "$RUN_TMP" ]]; then echo "未能清理 $RUN_TMP" >&2; status=1; fi
	exit "$status"
}
trap cleanup EXIT
trap 'exit 130' HUP INT TERM

sdk=$RUN_TMP/sdk
system=system-images/android-30/google_apis/x86_64
fetch() {
	local dest=$1 archive=$2 hash=$3
	mkdir -p "$dest"
	echo "下载 ${archive##*/}"
	curl -fsSL --retry 3 "https://dl.google.com/android/repository/$archive" -o "$RUN_TMP/sdk.zip"
	echo "$hash  $RUN_TMP/sdk.zip" | sha256sum -c -
	unzip -q "$RUN_TMP/sdk.zip" -d "$dest"
	rm "$RUN_TMP/sdk.zip"
}
if [[ -z ${ANDROID_SDK_ROOT:-} ]]; then
	fetch "$sdk" platform-tools_r37.0.3-linux.zip 214548146cadb2ca3508143d8a1d4be4c59de5bb837253e3ede89ed74cf450d1
	fetch "$sdk" emulator-linux_x64-16970787.zip a4405349d8a9c52136ab7861e5331dc40e85574bd91cb8889a298a2ff4c52e26
	fetch "$sdk/${system%/*}" sys-img/google_apis/x86_64-30_r16.zip daae27654be74ae83a484daea4db2c0c77b4f4ad661a645bd5f36d96ce03e4d5
else
	# 复用工具链时只取这三个组件，避免把宿主 SDK 的其他内容暴露给容器。
	mkdir -p "$sdk/${system%/*}"
	for component in platform-tools emulator "$system"; do
		cp -aH --reflink=auto "$ANDROID_SDK_ROOT/$component" "$sdk/$component"
	done
fi
for file in platform-tools/adb emulator/emulator "$system/system.img"; do
	[[ -f "$sdk/$file" ]] || { echo "缺少 $sdk/$file" >&2; exit 1; }
done
cp --reflink=auto "$apk" "$RUN_TMP/test.apk"

# 不挂整份项目，不向宿主开放 ADB 或模拟器端口。
mkdir "$RUN_TMP/state"
accel=off
gpu=${PVZ_AVD_GPU:-swiftshader_indirect}
devices=()
if [[ -c /dev/kvm && -r /dev/kvm && -w /dev/kvm ]]; then
	accel=on
	devices=(--device /dev/kvm --group-add "$(stat -c %g /dev/kvm)")
fi
echo "KVM $accel, GPU $gpu"
echo "另开终端可查看设备、截图或录制 30 秒。素材保存在 $RUN_TMP/state，退出时删除。"
echo "docker exec $name /sdk/platform-tools/adb devices"
echo "docker exec $name /sdk/platform-tools/adb emu screenrecord screenshot /work"
printf 'docker exec %s /sdk/platform-tools/adb exec-out screencap -p > %q\n' "$name" "$RUN_TMP/state/screen.png"
echo "docker exec $name /sdk/platform-tools/adb emu screenrecord start --time-limit 30 /work/play.webm"
docker run --rm -i --init --name "$name" --network none --cap-drop ALL \
	"${devices[@]}" -e ACCEL="$accel" -e AVD_GPU="$gpu" \
	--label com.openai.codex.managed=true --label "com.openai.codex.run=$run_id" \
	--security-opt no-new-privileges --user "$(id -u):$(id -g)" \
	-v "$sdk:/sdk:ro" -v "$RUN_TMP/test.apk:/test.apk:ro" -v "$RUN_TMP/state:/work" -w /work \
	--tmpfs /home/avd:rw,mode=1777 --tmpfs /tmp:rw,mode=1777 \
	-e HOME=/home/avd -e TMPDIR=/work -e TMP=/work -e TEMP=/work \
	-e ANDROID_HOME=/sdk -e ANDROID_SDK_ROOT=/sdk \
	"$image" bash -se <<'GUEST'
set -eu
export PATH=/sdk/platform-tools:/sdk/emulator:$PATH
export ANDROID_AVD_HOME=/work/.android/avd
mkdir -p "$ANDROID_AVD_HOME/api30.avd"
printf 'path=%s/api30.avd\ntarget=android-30\n' "$ANDROID_AVD_HOME" > "$ANDROID_AVD_HOME/api30.ini"
cat > "$ANDROID_AVD_HOME/api30.avd/config.ini" <<'AVD'
AvdId=api30
abi.type=x86_64
hw.cpu.arch=x86_64
hw.cpu.ncore=2
hw.ramSize=3072
hw.lcd.width=360
hw.lcd.height=640
hw.lcd.density=120
hw.gpu.enabled=yes
hw.gpu.mode=swiftshader_indirect
hw.camera.back=none
hw.camera.front=none
image.sysdir.1=system-images/android-30/google_apis/x86_64/
disk.dataPartition.size=6G
tag.id=google_apis
tag.display=Google APIs
vm.heapSize=384
AVD
adb start-server
clock=()
if [[ $ACCEL == off ]]; then
	# 软件翻译追不上实时时钟时，Android 会在传包、安装期间反复重启系统服务。
	export ANDROID_I_WANT_MY_TCG=yes
	clock=(-qemu -icount shift=0,sleep=off)
fi
emulator -avd api30 -no-window -no-audio -no-boot-anim -no-snapshot -no-metrics \
	-accel "$ACCEL" -gpu "$AVD_GPU" -feature -Vulkan "${clock[@]}" >emulator.log 2>&1 &
pid=$!
trap 'tail -n 20 emulator.log >&2' ERR
wait_for_android() {
	local deadline=$((SECONDS + 1200))
	# 低速模拟时 system_server 可能在传输期间重启，boot_completed 仍保持为 1。
	until timeout 45 adb shell -n '[ "$(getprop sys.boot_completed)" = 1 ] &&
		[ "$(service check storagestats)" = "Service storagestats: found" ] &&
		[ "$(service check package)" = "Service package: found" ]' 2>/dev/null; do
		kill -0 "$pid"
		if (( SECONDS >= deadline )); then echo 'Android 启动超时' >&2; return 1; fi
		sleep 5
	done
}
echo '等待 Android 11 启动。纯软件模拟首次启动可能需要十几分钟。'
wait_for_android
echo 'Android 已启动，正在核对 CPU 和传输 APK。'
adb shell -n getprop ro.product.cpu.abilist
adb push -Z /test.apk /data/local/tmp/test.apk
for attempt in 1 2; do
	wait_for_android
	echo '正在安装 APK。'
	if adb shell -n pm install -r /data/local/tmp/test.apk >install.log 2>&1; then
		cat install.log
		break
	fi
	cat install.log >&2
	# 仅在服务重启中断了安装时重试，签名、架构等错误直接报出。
	if [[ $attempt == 2 ]] || ! grep -Eq "Broken pipe|Can't find service: package|DeadSystemException" install.log; then
		exit 1
	fi
	echo 'Android 包管理器中断，等待服务恢复。' >&2
	sleep 10
done
adb shell -n wm dismiss-keyguard
package=com.LanPiaoPiao.PlantsVsZombiesRH
activity=$package/com.unity3d.player.UnityPlayerActivity
# 重启后的用户尚未解锁时，pm path 能查到 APK，但 am start 会报 Error type 3 并返回 0。
deadline=$((SECONDS + 300))
until timeout 45 adb shell -n cmd package resolve-activity --brief -a android.intent.action.MAIN \
	-c android.intent.category.LAUNCHER "$package" | grep -Fxq "$activity"; do
	kill -0 "$pid"
	if (( SECONDS >= deadline )); then echo "未找到游戏入口 $activity" >&2; exit 1; fi
	sleep 5
done
if ! adb shell -n am start -n "$activity" --es unity -force-gles30 >start.log 2>&1 || grep -q '^Error' start.log; then
	cat start.log >&2
	exit 1
fi
echo '已请求启动游戏。可用上方截图命令核实画面，Ctrl+C 结束。'
adb logcat -T 200 -v brief Unity:V IL2CPP:I ndk_translation:I AndroidRuntime:E ActivityTaskManager:I DEBUG:F '*:S'
GUEST
