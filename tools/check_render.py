"""分别验证黏土图集和使用模拟部件的骨架播放器。"""
from pathlib import Path
import json
import os
import subprocess
import sys
import tempfile

import export_rig

ROOT = Path(__file__).resolve().parents[1]


def render_cases(work):
    # 假图集只需要动作时长和用于隐藏、换图、定位的节点。无需保存贴图或动画曲线。
    cases = json.loads((ROOT / "tests/render_cases.json").read_text())
    items, index = [], {}
    export_rig.RIG_DIR = work
    for key, case in cases.items():
        items.append((case["group"], key, key))
        parts = []
        for name, sid, active in [["root", 0, True], ["body", 1, True], *case["parts"]]:
            parts.append(dict(name=name, path="root/" + name if parts else "root",
                              spriteId=sid, active=active, position=[0, 0], scale=[1, 1]))
        clips = {state: {"length": length} for state, length in case["states"].items()}
        rig = dict(entity=key, parts=parts, states={k: [k] for k in clips}, clips=clips)
        (work / (key + ".json")).write_text(json.dumps(rig))
        arm = export_rig.arm_loss(rig) or {}
        for sid in [p["spriteId"] for p in parts] + list(arm.get("replace", {}).values()):
            if sid:
                index[str(sid)] = dict(width=100, height=100, pivot=[.5, .5])
    export_rig.write_rigs(items, index, {}, {}, work / "gen/rigs", verbose=False)


def main():
    lua = Path(sys.argv[1]).resolve()
    render = ROOT / "tests/render.lua"
    # 先用正在交付的图集和骨架验证角色、换帧和预载，不能让临时骨架影响这些检查。
    for suite in ("clay_bundles", "clay", "clay_rig", "portrait_gates"):
        subprocess.run([lua, ROOT / "tests" / (suite + ".lua")], cwd=ROOT, check=True)

    tmp = ROOT / "tmp"
    tmp.mkdir(exist_ok=True)
    run = Path(os.environ.get("TMPDIR") or tmp).resolve()
    if run.parent != tmp or not run.name.startswith("agent-"):
        run = tmp
    with tempfile.TemporaryDirectory(prefix="render-", dir=run) as work:
        render_cases(Path(work))
        env = dict(os.environ, LUA_PATH=str(ROOT / "?.lua") + ";;")
        subprocess.run([lua, render], cwd=work, env=env, check=True)


if __name__ == "__main__":
    main()
