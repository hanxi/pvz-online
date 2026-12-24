#!/usr/bin/env bash
# 用 Android SDK / NDK 构建原生 APK。工作目录必须为空，签名密钥由调用方提供。
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
work=$(realpath -m "${1:?用法：platform/android/build.sh 工作目录 APK路径}")
output=$(realpath -m "${2:?缺少 APK 输出路径}")
mkdir -p "$work" "$(dirname "$output")"
if [[ -n $(ls -A "$work") ]]; then
    echo "Android 工作目录需为空：$work" >&2
    exit 1
fi

sdk=${ANDROID_SDK_ROOT:-${ANDROID_HOME:?需要 Android SDK}}
ndk="$sdk/ndk/28.2.13676358"
tools="$sdk/build-tools/35.0.0"
android_jar="$sdk/platforms/android-35/android.jar"
soluna=${PVZ_SOLUNA_SOURCE:-$root/3rd/soluna}
host_lua=${PVZ_HOST_LUA:-$root/build/bin/lua}
abis=${PVZ_ANDROID_ABIS:-arm64-v8a x86_64}
llvm="$ndk/toolchains/llvm/prebuilt/linux-x86_64"
strip="$llvm/bin/llvm-strip"
luamake="$soluna/bin/luamake-bin/bin/linux/luamake"
host_dir=$(realpath -m --relative-to="$soluna" "$(dirname "$host_lua")")
soluna_source=$(realpath -m --relative-to="$root" "$soluna")

build_native() {
    # 显式生成各 ABI 的 Ninja 文件，避免复用桌面或 wasm 的旧构建配置。
    "$luamake" init "$@"
    "$luamake" "$@"
}

for abi in $abis; do
    case "$abi" in
        arm64-v8a) arch=aarch64 ;;
        x86_64) arch=x86_64 ;;
        *) echo "不支持的 Android ABI：$abi" >&2; exit 1 ;;
    esac
    # luamake 的输出目录按项目根拼接，统一传相对路径以兼容仓外工作目录。
    engine_build=$(realpath -m --relative-to="$soluna" "$work/$abi/engine")
    engine_bin=$(realpath -m --relative-to="$soluna" "$work/$abi/lib")
    module_build=$(realpath -m --relative-to="$root" "$work/$abi/modules")
    module_bin=$(realpath -m --relative-to="$root" "$work/$abi/lib")
    # 引擎的 GLES、Lua 内嵌与平台桥全部使用上游构建规则。
    (cd "$soluna" && build_native -os android -ndk "$ndk/" -arch "$arch" -mode release \
        -builddir "$engine_build" -bindir "$engine_bin" -host_lua_dir "$host_dir" \
        -j "${PVZ_BUILD_JOBS:-4}" libsoluna_android)
    build_native -os android -ndk "$ndk/" -arch "$arch" -mode release \
        -builddir "$module_build" -bindir "$module_bin" -soluna_source "$soluna_source" \
        -j "${PVZ_BUILD_JOBS:-4}"
    mkdir -p "$work/package/lib/$abi"
    for lib in soluna_android pvzmat lsocket tls; do
        "$strip" --strip-unneeded "$work/$abi/lib/lib$lib.so" -o "$work/package/lib/$abi/lib$lib.so"
    done
    "$strip" --strip-unneeded "$llvm/sysroot/usr/lib/$arch-linux-android/libc++_shared.so" \
        -o "$work/package/lib/$abi/libc++_shared.so"
done

cp -R platform/android/res "$work/res"
python3 tools/package_release.py android-icon "$work/res"
"$tools/aapt2" compile --dir "$work/res" -o "$work/resources.zip"
"$tools/aapt2" link -I "$android_jar" --manifest platform/android/AndroidManifest.xml \
    --version-code "${PVZ_ANDROID_VERSION_CODE:-1}" --version-name "${PVZ_ANDROID_VERSION_NAME:-nightly}" \
    -o "$work/unsigned.apk" "$work/resources.zip"
python3 tools/package_release.py android-assets "$work/unsigned.apk"
mkdir -p "$work/classes"
javac --release 8 -cp "$android_jar" -d "$work/classes" platform/android/GameActivity.java
"$tools/d8" --min-api 29 --lib "$android_jar" --output "$work/package" \
    "$work/classes/cc/hanxi/pvzonline/GameActivity.class"
(cd "$work/package" && zip -q -0 -r "$work/unsigned.apk" classes.dex lib)
"$tools/zipalign" -P 16 -f 4 "$work/unsigned.apk" "$work/aligned.apk"

sign() {
    "$tools/apksigner" sign --ks "$1" --ks-key-alias "${PVZ_ANDROID_KEY_ALIAS:-androiddebugkey}" \
        --ks-pass env:PVZ_ANDROID_STORE_PASSWORD --key-pass env:PVZ_ANDROID_KEY_PASSWORD \
        --v4-signing-enabled false --out "$output" "$work/aligned.apk"
}

if [[ -n ${PVZ_ANDROID_KEYSTORE_BASE64:-} ]]; then
    printf '%s' "$PVZ_ANDROID_KEYSTORE_BASE64" | base64 --decode | sign /dev/stdin
else
    export PVZ_ANDROID_STORE_PASSWORD=${PVZ_ANDROID_STORE_PASSWORD:-android}
    export PVZ_ANDROID_KEY_PASSWORD=${PVZ_ANDROID_KEY_PASSWORD:-android}
    sign "${PVZ_ANDROID_KEYSTORE:-$HOME/.android/debug.keystore}"
fi
"$tools/apksigner" verify "$output"
"$tools/zipalign" -c -P 16 4 "$output"
