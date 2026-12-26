#!/bin/sh
# 开发机专用：从网页版工作区刷新数据/素材快照（产物自包含，运行时不依赖旧工程）。
# 用法：tools/sync_snapshot.sh ../   （默认 ../）
set -e

cd "$(dirname "$0")/.."
SRC=${1:-..}

# 只同步配表，游戏美术由 assets/art 构建。

rsync -a "$SRC/content/pvzrh/4.1/" data/pvzrh/4.1/
rsync -a "$SRC/content/client/" data/client/

# 字体不再从 APK 同步：assets/fonts 保留完整 Noto Sans SC 源字体，
# runtime 小字库由 make font 在构建时裁剪，刷新快照不要覆盖它。
python3 tools/subset_font.py
python3 tools/gen_data.py
echo "snapshot synced from $SRC"
