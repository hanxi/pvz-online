#!/usr/bin/env python3
"""帧时间基准：起窗口跑一关，解析 [STATE] 里的 cpu / avg / max（来自 src/core/perf.lua）。

用法：
  python3 tools/bench.py                        # 默认 8 秒、不铺额外僵尸
  python3 tools/bench.py --spawn 200            # 右侧铺 200 个普僵再取样
  python3 tools/bench.py --spawn 200 --assert-avg 3.0

前提：make engine data assets rigs；GUI 相关操作需在沙箱外运行（Metal 会白屏）。
注意：avg 是最近 240 帧的滑动平均（毫秒）；p50/p95 是这些窗口值的分位数。
"""
import argparse
import os
import re
import signal
import statistics
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOG = Path("/tmp/pvz-bench.log")
STATE_RE = re.compile(r"\[STATE\] (.*)")
KV_RE = re.compile(r"(\w+)=([\w./]+)")


def parse_state(line):
    m = STATE_RE.search(line)
    if not m:
        return None
    return dict(KV_RE.findall(m.group(1)))


def kill(proc):
    try:
        os.killpg(os.getpgid(proc.pid), signal.SIGTERM)
    except ProcessLookupError:
        return
    for _ in range(20):
        if proc.poll() is not None:
            return
        time.sleep(0.1)
    try:
        os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
    except ProcessLookupError:
        pass


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seconds", type=float, default=8.0)
    ap.add_argument("--spawn", type=int, default=0, help="额外铺多少普僵（PVZ_BENCH_SPAWN）")
    ap.add_argument("--assert-avg", type=float, default=0.0, help="avg 的 p50 超过该值则退出码 1")
    args = ap.parse_args()

    engine = ROOT / "3rd" / "soluna" / "bin" / "macos" / "release" / "soluna"
    if not engine.exists():
        print("engine missing: run make engine")
        return 2

    env = dict(os.environ)
    env.update({
        "PVZ_SCENE": "battle",
        "PVZ_DEBUG": "1",
        "PVZ_AUTOPLAY": "1",
        "PVZ_TIME_SCALE": "1",
    })
    if args.spawn > 0:
        env["PVZ_BENCH_SPAWN"] = str(args.spawn)

    kill_all()
    log = open(LOG, "w")
    proc = subprocess.Popen(
        ["./run.sh"], cwd=str(ROOT), env=env,
        stdout=log, stderr=subprocess.STDOUT, start_new_session=True,
    )
    print("started pid=%d log=%s spawn=%d" % (proc.pid, LOG, args.spawn))

    samples = []
    deadline = time.time() + args.seconds
    try:
        while time.time() < deadline:
            time.sleep(0.25)
            if not LOG.exists():
                continue
            for line in LOG.read_text(errors="replace").splitlines():
                st = parse_state(line)
                if st and "avg" in st:
                    samples.append(st)
    finally:
        kill(proc)
        log.close()

    # 去掉预热的前 4 个采样（约 1 秒）
    warm = samples[4:] if len(samples) > 8 else samples
    if not warm:
        print("no [STATE] with perf fields; 检查 PVZ_DEBUG 是否生效")
        return 1

    def nums(key):
        out = []
        for st in warm:
            try:
                out.append(float(st[key]))
            except (KeyError, ValueError):
                pass
        return out

    avg = nums("avg")
    mx = nums("max")
    cpu = nums("cpu")
    if not avg:
        print("perf fields missing in [STATE]")
        return 1

    p50 = statistics.median(avg)
    p95 = sorted(avg)[max(0, int(len(avg) * 0.95) - 1)]
    print("samples=%d (warm)" % len(warm))
    print("avg ms : p50=%.2f p95=%.2f" % (p50, p95))
    print("max ms : max=%.2f" % max(mx) if mx else "max ms : n/a")
    print("cpu ms : last=%.2f" % cpu[-1] if cpu else "cpu ms : n/a")
    print("entities: zombies=%s plants=%s" % (
        warm[-1].get("zombies", "?"), warm[-1].get("plants", "?")))

    if args.assert_avg > 0 and p50 > args.assert_avg:
        print("FAIL: avg p50 %.2f > %.2f" % (p50, args.assert_avg))
        return 1
    return 0


def kill_all():
    subprocess.run(["pkill", "-9", "-f", "release/soluna"], capture_output=True)


if __name__ == "__main__":
    sys.exit(main())
