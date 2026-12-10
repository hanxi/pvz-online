#!/bin/sh
# 开发机专用：从网页版工作区刷新数据/素材快照（产物自包含，运行时不依赖旧工程）。
# 用法：tools/sync_snapshot.sh ../   （默认 ../）
set -e

cd "$(dirname "$0")/.."
SRC=${1:-..}

rsync -a --delete \
	--exclude 'anim-parts' \
	--exclude 'anim-rigs' \
	--exclude 'fonts' \
	--exclude '/anim/' \
	"$SRC/public/assets/" assets/

rsync -a "$SRC/content/pvzrh/4.1/" data/pvzrh/4.1/
rsync -a "$SRC/content/client/" data/client/

cp "$SRC/apk-extract/extracted/fonts/fzcq.ttf" assets/fonts/fzcq.ttf
cp "$SRC/apk-extract/extracted/fonts/汉仪夏日体W.ttf" assets/fonts/hanyi.ttf
cp "$SRC/apk-extract/extracted/fonts/黑体.ttf" assets/fonts/heiti.ttf
cp "$SRC/apk-extract/extracted/fonts/LiberationSans.ttf" assets/fonts/latin.ttf

python3 tools/gen_data.py
echo "snapshot synced from $SRC"