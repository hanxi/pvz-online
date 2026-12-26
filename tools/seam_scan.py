"""叶尖缝（部件叠压暗线）扫描与回归门禁。

问题形态：部件 A 的贴图边缘有一圈偏暗的半透明描边，A 画在更早绘制的部件 B 之上，
这圈描边落在 B 的实心内部时，屏上就出现一条 1~3 设备像素宽的暗缝（向日葵叶尖最典型）。
成因与修法见 docs/anim-review.md「叶尖缝」；修正手段是 tools/manifest/seam_order_fixes.json
把 A 的 order 调到 B 之下（只改绘制顺序，不动贴图、不动骨骼）。

两种用法：
  python3 tools/seam_scan.py --scan            列出所有候选部件对（人工过筛）
  python3 tools/seam_scan.py --verify          只查白名单里的 rig，有缝即退出码 1（CI 门禁）
  python3 tools/seam_scan.py --verify KEY,...  指定 rig 键
可选 --fps、--json 输出路径、--sheet 输出对照图（默认只在 --scan 时出）。
"""
import argparse, importlib.util, json, sys
from collections import defaultdict
from pathlib import Path
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location("ar", ROOT / "tools/anim_review.py")
ar = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(ar)

DARK_RATIO = 0.55   # 比自身不透明亮度的 p90 暗到这个比例算「暗描边」
SAME_MAT = 40.0     # 与下层色的亮度差在这以内算同材质（否则是正常的分层阴影）
COVER = 0.95        # 下层必须实心
THRESH = 30.0       # 压暗强度门限（灰阶），低于它肉眼在 1x 下看不见
MAXPTS = 4000


def load(rigs, fps):
    args = type("A", (), {"fps": fps, "keys": rigs, "states": None})()
    return ar.parse_dump(ar.run_dump(args, None))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--scan", action="store_true")
    ap.add_argument("--verify", nargs="?", const="", default=None)
    ap.add_argument("--fps", type=int, default=20)
    ap.add_argument("--json", default=str(ROOT / "build/seam_scan.json"))
    ap.add_argument("--limit", type=int, default=12, help="--scan 时出对照图的候选数")
    args = ap.parse_args()
    if not args.scan and args.verify is None:
        ap.error("需要 --scan 或 --verify")

    fixes = {}
    wl = ROOT / "tools/manifest/seam_order_fixes.json"
    if wl.exists():
        fixes = (json.loads(wl.read_text(encoding="utf-8")) or {}).get("rigs") or {}

    # 白名单按 rig 文件名记录（export_rig 按 rig_file 应用），校验时要换成 rig 键
    ent_path = ROOT / "tools/manifest/rig_entities.full.json"
    file2key = {}
    if ent_path.exists():
        ents = json.loads(ent_path.read_text(encoding="utf-8"))
        for kind, table in ents.items():
            for key, rig_file in table.items():
                file2key[rig_file] = key
    wl_parts = set()
    wl_pairs = {}   # (rig 键, 部件名) -> 必须退让的部件名
    for rf, m in fixes.items():
        key = file2key.get(rf, rf)
        for pname, v in m.items():
            under = v.get("under") if isinstance(v, dict) else None
            wl_parts.add((key, pname))
            if under:
                wl_pairs[(key, pname)] = (under, rf)

    # 只验当前导出到 gen/rigs 的骨架：干净克隆只导出默认可玩的 8 套，
    # 全量清单里的其它实体没有骨架数据，硬查会失败。
    gen_rigs = ROOT / "gen" / "rigs"
    # tier_*.lua 是按流式包聚合的多实体表，不是单骨架，别算进「已导出」
    exported = {p.stem for p in gen_rigs.glob("*.lua")
                if not p.stem.startswith("tier_")} if gen_rigs.is_dir() else set()
    if args.verify is not None:
        keys = [k.strip() for k in args.verify.split(",") if k.strip()]
        if not keys:
            keys = [k for k in sorted({k for k, _ in wl_parts}) if not exported or k in exported]
    else:
        keys = []
    if args.verify is not None and not keys:
        print("skip: 当前没有导出到 gen/rigs 的白名单骨架（先 make rigs）", file=sys.stderr)
        return 0

    rigs = load(keys, args.fps)
    print("rigs = %d" % len(rigs), file=sys.stderr)

    tex = {}

    def tex_info(sid):
        if sid in tex:
            return tex[sid]
        p = ROOT / "build/clay/anim-parts" / (str(sid) + ".png")
        arr = np.array(Image.open(p).convert("RGBA")).astype(np.float32) if p.exists() else None
        info = None
        if arr is not None:
            a = arr[..., 3] / 255.0
            solid = a >= 0.95
            base = arr[..., 1][solid] if solid.any() else arr[..., 1][a > 0.05]
            gs = float(np.median(base)) if base.size else 0.0
            p90 = float(np.percentile(base, 90)) if base.size else 0.0
            m = (a > 0.05) & (a < 0.95) & (arr[..., 1] < DARK_RATIO * p90)
            ys, xs = np.nonzero(m)
            if len(ys):
                if len(ys) > MAXPTS:
                    sel = np.random.default_rng(0).choice(len(ys), MAXPTS, replace=False)
                    ys, xs = ys[sel], xs[sel]
                info = {"arr": arr, "ys": ys, "xs": xs, "a": a[ys, xs],
                        "g": arr[ys, xs, 1], "gs": gs}
        tex[sid] = info
        return info

    def sample(arr, inv, T, sx, sy):
        u = inv[0, 0] * (sx - T[0]) + inv[0, 1] * (sy - T[1])
        v = inv[1, 0] * (sx - T[0]) + inv[1, 1] * (sy - T[1])
        iu = np.rint(u).astype(np.int32)
        iv = np.rint(v).astype(np.int32)
        hb, wb, _ = arr.shape
        ok = (iu >= 0) & (iu < wb) & (iv >= 0) & (iv < hb)
        a = np.zeros(len(sx), np.float32)
        g = np.zeros(len(sx), np.float32)
        a[ok] = arr[iv[ok], iu[ok], 3] / 255.0
        g[ok] = arr[iv[ok], iu[ok], 1]
        return a, g

    hits = defaultdict(lambda: {"px": 0, "max": 0.0, "frames": 0, "sample": None})
    for key, rig in rigs.items():
        for sname, st in rig["states"].items():
            for fr in st["frames"]:
                parts = sorted(enumerate(fr["parts"]), key=lambda kv: (kv[1]["order"], kv[0]))
                lower = []
                for _, p in parts:
                    sid = p["sid"]
                    if not sid:
                        continue
                    e = tex_info(sid)
                    if e is None:
                        lower.append(p); continue
                    M, T = ar.part_affine(p, 1.0, 0.0, 0.0, False)
                    sx = M[0, 0] * e["xs"] + M[0, 1] * e["ys"] + T[0]
                    sy = M[1, 0] * e["xs"] + M[1, 1] * e["ys"] + T[1]
                    # 校验模式只看白名单部件，且只查它声明的那个下层部件
                    if args.verify is not None and (key, p["name"]) not in wl_parts:
                        lower.append(p); continue
                    target = wl_pairs.get((key, p["name"]), (None, None))[0]
                    for q in lower:
                        if args.verify is not None and target and q["name"] != target:
                            continue
                        arrB = tex_info(q["sid"]) if q["sid"] else None
                        if arrB is None:
                            continue
                        Mb, Tb = ar.part_affine(q, 1.0, 0.0, 0.0, False)
                        aB, gB = sample(arrB["arr"], np.linalg.inv(Mb), Tb, sx, sy)
                        good = (aB > COVER) & (np.abs(gB - e["gs"]) <= SAME_MAT)
                        if not good.any():
                            continue
                        d = e["a"][good] * (gB[good] - e["g"][good])
                        keep = d > THRESH
                        if not keep.any():
                            continue
                        k = (key, p["name"], q["name"])
                        h = hits[k]
                        h["px"] += int(keep.sum())
                        h["max"] = max(h["max"], float(d[keep].max()))
                        h["frames"] += 1
                        if h["sample"] is None:
                            h["sample"] = (key, sname, fr["f"], p["i"])
                    lower.append(p)

    keys_sorted = sorted(hits.items(), key=lambda kv: -kv[1]["max"])
    if args.verify is not None:
        bad = [(k, v) for k, v in keys_sorted if v["max"] > THRESH]
        label = "白名单 %d 对部件" % len(wl_pairs) if wl_pairs else "全部部件"
        if not bad:
            print("seam 检查通过：%s、%d 个 rig、%d 帧，0 处叠压暗线" % (
                label, len(rigs), sum(sum(len(s["frames"]) for s in r["states"].values()) for r in rigs.values())))
            return 0
        print("发现 %d 处叠压暗线（门限 %.0f 灰阶）：" % (len(bad), THRESH))
        for (rig, a, b), v in bad[:20]:
            print("  %-16s %-34s 压过 %-30s 最深 %.0f  帧次 %d" % (
                rig, a.split("/")[-1], b.split("/")[-1], v["max"], v["frames"]))
        return 1

    out = {("%s|%s|%s" % k): {"px": v["px"], "max": round(v["max"], 1), "frames": v["frames"]}
           for k, v in keys_sorted}
    Path(args.json).parent.mkdir(parents=True, exist_ok=True)
    Path(args.json).write_text(json.dumps(out, indent=1, ensure_ascii=False))
    print("候选部件对 %d 组（门限 %.0f 灰阶），明细 %s" % (len(out), THRESH, args.json))
    for (rig, a, b), v in keys_sorted[:25]:
        print("  %-16s %-30s 压过 %-28s 最深 %5.0f 帧次 %3d" % (
            rig, a.split("/")[-1], b.split("/")[-1], v["max"], v["frames"]))
    return 0


if __name__ == "__main__":
    sys.exit(main() or 0)
