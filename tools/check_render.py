"""分开验证当前主题和依赖快照骨骼层级的渲染用例。"""
from pathlib import Path
import os
import subprocess
import sys
import tempfile

import export_rig

ROOT = Path(__file__).resolve().parents[1]


def main():
    lua = Path(sys.argv[1]).resolve()
    atlas = (ROOT / "gen/data/atlas.lua").read_text(encoding="utf-8")
    render = ROOT / "tests/render.lua"
    if '"fx_clay_' not in atlas:
        subprocess.run([lua, render], cwd=ROOT, check=True)
        return

    # 先用正在交付的图集和骨架验证角色、换帧和预载，不能让临时骨架影响这些检查。
    for suite in ("lantern", "clay", "clay_rig", "portrait_gates"):
        subprocess.run([lua, ROOT / "tests" / (suite + ".lua")], cwd=ROOT, check=True)

    # render.lua 的假图集验证多部件骨架、断臂换图和 clip 时钟。按快照原始像素
    # 导出独立骨架，不引用黏土单图的降采样尺寸，不覆盖游戏的 gen/ 或 build/。
    tmp = ROOT / "tmp"
    tmp.mkdir(exist_ok=True)
    run = Path(os.environ.get("TMPDIR") or tmp).resolve()
    if run.parent != tmp or not run.name.startswith("agent-"):
        run = tmp
    with tempfile.TemporaryDirectory(prefix="render-", dir=run) as work:
        items = export_rig.load_manifest(ROOT / "tools/manifest/rig_entities.full.json")
        export_rig.write_rigs(items, export_rig.load_index(), {}, {}, Path(work) / "gen/rigs", verbose=False)
        env = dict(os.environ, LUA_PATH=str(ROOT / "?.lua") + ";;")
        subprocess.run([lua, render], cwd=work, env=env, check=True)


if __name__ == "__main__":
    main()
