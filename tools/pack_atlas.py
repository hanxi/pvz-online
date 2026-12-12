#!/usr/bin/env python3
"""兼容入口：真正的图集规划/打包在 tools/atlas_plan.py。

历史上这个脚本把 UI/背景/立绘逐个转 PNG 再各写一条 .dl，并按实体分包；
引擎没有图集卸载 API、每次 load_sprites 会重排并整页重传最后一页（docs/issue-atlas-page-waste.md），
那样会把显存推到 GB 级。现在统一由 atlas_plan 装箱、分包、裁分辨率。

保留这个文件名是为了 `make assets` 与旧脚本调用不失效。
用法：python3 tools/atlas_plan.py [--report]
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import atlas_plan

if __name__ == "__main__":
    print("pack_atlas.py 已并入 tools/atlas_plan.py")
    sys.exit(atlas_plan.main())
