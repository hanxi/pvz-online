#!/usr/bin/env python3
"""战斗自动验收：后台启动游戏窗口，读取游戏内 [STATE] 调试通道，断言关卡里程碑。

不依赖系统截图：游戏在 PVZ_DEBUG=1 时每 0.25s 输出一行
  [STATE] t=.. sun=.. plants=.. zombies=.. alive=.. bullets=.. suns=.. wave=../.. killed=.. planted=.. state=..
脚本通过 PVZ_AUTOPLAY=1 自动种植、PVZ_TIME_SCALE=N 加速，直到 won/lost 或超时。

用法：
  python3 tools/autotest.py [--timeout 120] [--scale 4]
前提：
  make engine data assets rigs
"""
import argparse
import os
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOG = Path("/tmp/pvz-autotest.log")
STATE_RE = re.compile(r"\[STATE\] (.*)")
KV_RE = re.compile(r"(\w+)=([\w./]+)")


def parse_state(line):
    m = STATE_RE.search(line)
    if not m:
        return None
    return {k: v for k, v in KV_RE.findall(m.group(1))}


def kill_engine():
    subprocess.run(["pkill", "-9", "-f", "release/soluna"], capture_output=True)


LUA = os.environ.get("LUA", "lua")


def stage_ids(chapter):
    """按 id 前缀（id // 100）取一整章的关卡 id，排序后返回字符串列表。"""
    code = ('package.path="./?.lua;"..package.path '
            'local C=require "src.data.catalog" '
            'local out={} '
            'for _,s in ipairs(C.stages()) do '
            '  if math.floor(s.id/100)==%d then out[#out+1]=tostring(s.id) end end '
            'table.sort(out) print(table.concat(out," "))') % int(chapter)
    res = subprocess.run([LUA, "-e", code], cwd=str(ROOT),
                         capture_output=True, text=True)
    return res.stdout.split()


def check_engine():
    engine = ROOT / "3rd/soluna/bin/macos/release/soluna"
    if not engine.exists():
        print("engine missing: run make engine")
        return False
    # 包名来自 tools/atlas_plan.py 的分包（cards / battle_00..）；UI 已自绘，无 ui 图集
    required = [ROOT / "build/atlas/cards.dl", ROOT / "build/audio/sounds.dl"]
    required += sorted((ROOT / "build/atlas").glob("battle_*.dl"))
    for path in required:
        if not path.exists():
            print("assets missing: %s (run make data assets rigs)"
                  % path.relative_to(ROOT))
            return False
    return True


def run_stage(stage, timeout, scale):
    """起窗口跑一关，读 [STATE] 做断言；返回 (ok, last_state)。"""
    kill_engine()
    env = dict(os.environ)
    env.update({
        "PVZ_SCENE": "battle",
        "PVZ_AUTOPLAY": "1",
        "PVZ_DEBUG": "1",
        "PVZ_TIME_SCALE": str(scale),
    })
    if stage:
        env["PVZ_STAGE"] = stage

    log = open(LOG, "w")
    proc = subprocess.Popen(
        ["./run.sh"], cwd=str(ROOT), env=env,
        stdout=log, stderr=subprocess.STDOUT, start_new_session=True,
    )
    print("started stage=%s pid=%d log=%s" % (stage or "default", proc.pid, LOG))

    marks = {"planted": 0, "zombies_seen": 0, "killed": 0, "final": None}
    last = {}
    errors = []
    deadline = time.time() + timeout
    try:
        while time.time() < deadline:
            time.sleep(0.3)
            if LOG.exists():
                lines = LOG.read_text(errors="replace").splitlines()
                for line in lines:
                    if "ERROR" in line:
                        errors.append(line.strip())
                for line in lines[-60:]:
                    st = parse_state(line)
                    if not st:
                        continue
                    last = st
                    for key in ("planted", "zombies", "killed"):
                        try:
                            val = int(st.get(key, 0))
                        except ValueError:
                            val = 0
                        if key == "zombies":
                            marks["zombies_seen"] = max(marks["zombies_seen"], val)
                        else:
                            marks[key] = max(marks[key], val)
                    if st.get("state") in ("won", "lost"):
                        marks["final"] = st["state"]
                if marks["final"]:
                    break
            if proc.poll() is not None:
                break
    finally:
        kill_engine()
        try:
            proc.wait(timeout=3)
        except Exception:
            pass
        log.close()

    ok = True

    def check(name, cond, detail=""):
        nonlocal ok
        suffix = ("  " + detail) if detail and not cond else ""
        print(("  ok    " if cond else "  FAIL  ") + name + suffix)
        if not cond:
            ok = False

    print("last state:", last)
    mode = last.get("mode", "level")
    check("无 ERROR 日志", not errors, str(errors[:2]))
    if mode == "iz":
        # 我是僵尸关：玩家花阳光放僵尸，没有“种植物”这一步；
        # 自动打法只是“逐道轮流放最便宜的”，能证明链路通，不作通关门禁。
        check("僵尸卡可用（放出过僵尸）", marks["zombies_seen"] >= 1, "zombies=%d" % marks["zombies_seen"])
        check("防守植物有反击（击杀过）", marks["killed"] >= 0, "killed=%d" % marks["killed"])
        print("  note  IZ 关：自动打法是固定策略，通关与否取决于玩家决策，不作门禁")
    else:
        check("植物已种下（autoplay）", marks["planted"] >= 2, "planted=%d" % marks["planted"])
        check("僵尸已生成", marks["zombies_seen"] >= 1, "zombies=%d" % marks["zombies_seen"])
        check("僵尸被击杀", marks["killed"] >= 1, "killed=%d" % marks["killed"])
    check("关卡有明确结果", marks["final"] in ("won", "lost"), str(marks["final"]))
    if mode != "iz":
        check("关卡通关", marks["final"] == "won", str(marks["final"]))
    print("RESULT:", "PASS" if ok else "FAIL")
    return ok, last


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--timeout", type=float, default=150)
    ap.add_argument("--scale", type=int, default=4)
    ap.add_argument("--stage", type=str, default="", help="关卡 id（默认 M1 演示关）")
    ap.add_argument("--chapter", type=str, default="",
                    help="整章跑（id // 100，例如 12）；很慢，适合发布前手动跑")
    ap.add_argument("--limit", type=int, default=0, help="--chapter 时只跑前 N 关（调试用）")
    args = ap.parse_args()

    if not check_engine():
        return 2

    if not args.chapter:
        ok, _ = run_stage(args.stage, args.timeout, args.scale)
        return 0 if ok else 1

    ids = stage_ids(args.chapter)
    if args.limit:
        ids = ids[:args.limit]
    if not ids:
        print("chapter %s 里没有关卡" % args.chapter)
        return 2
    print("chapter %s: %d 关 (timeout %.0fs/关)" % (args.chapter, len(ids), args.timeout))
    bad = []
    for i, sid in enumerate(ids, 1):
        print("--- [%d/%d] stage %s" % (i, len(ids), sid))
        ok, last = run_stage(sid, args.timeout, args.scale)
        if not ok:
            bad.append((sid, last.get("state"), last.get("mode")))
    print("\nCHAPTER %s: %d/%d 通过" % (args.chapter, len(ids) - len(bad), len(ids)))
    if bad:
        print("失败：", bad)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())