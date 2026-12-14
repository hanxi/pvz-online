#!/usr/bin/env python3
"""在 IL2CPP 反编译产物里反查「谁调用了某方法、传了哪个枚举/常量」。

客户端把「某弹种命中播哪个粒子」写死在子弹脚本里：先 mov w0, #粒子枚举
再 bl Board.CreateParticle.SetParticle。只靠资源侧猜不出来，必须看代码。
本工具读反编译产物（dump.cs、可选的 symbols.tsv / calls.tsv 与 libil2cpp.so，
都在仓外或 tmp/，不入库），反汇编调用方方法，把调用点的立即数翻译成枚举名。

用法:
  # 所有调 SetParticle 的地方，w0 按 ParticleType 翻译（--caller 可先缩小范围）
  python3 tools/inspect_il2cpp_calls.py --callee CreateParticle.SetParticle \
      --enum ParticleType --caller '^Bullet_'
  # 只看某个类的方法调了什么
  python3 tools/inspect_il2cpp_calls.py --caller '^Bullet_butter$'
  # 不给 --caller 时走 calls.tsv 的反向索引（全量调用图）
  python3 tools/inspect_il2cpp_calls.py --callee ParticleManager.SetParticle \
      --enum ParticleType

依赖 pip3 install capstone。产物目录默认 tmp/apk-extract/il2cpp，
找不到时用 --dump-dir / --so 指定。

只打印 w0（类型枚举/首个整型参数）。没有直接 bl 到目标的类（例如经
Bullet.HitZombie 或 ParticleManager 的包装方法转发）需要先反查包装方法，
看它的调用方把什么传进 w0，工具不会自动跟这层间接。
"""
import argparse
import bisect
import os
import re
import sys

try:
    import capstone
except ImportError:
    sys.exit("缺少 capstone，请先 pip3 install capstone")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_DUMP_DIR = os.path.join(ROOT, "tmp", "apk-extract", "il2cpp")
DEFAULT_SO = os.path.join(ROOT, "tmp", "apk-extract", "lib", "arm64-v8a", "libil2cpp.so")
ARG_REGS = ("w0",)  # 只看第一个参数：枚举/类型码都在 w0
CLASS_RE = re.compile(r"\b(?:class|struct|interface|enum)\s+([\w`.<>]+)")
OFFSET_RE = re.compile(r"//\s*RVA\s+0x[0-9a-f]+\s+Offset\s+0x([0-9a-f]+)")


class Image:
    """dump.cs + symbols.tsv + calls.tsv + .so 的最小索引。"""

    def __init__(self, dump_dir, so_path):
        self.dump_dir = dump_dir
        dump_path = os.path.join(dump_dir, "dump.cs")
        tsv = os.path.join(dump_dir, "symbols.tsv")
        # symbols.tsv 是预索引，没有就从 dump.cs 现算（自包含：只要 dump.cs + .so）
        if os.path.exists(tsv):
            self.symbols = self._symbols(tsv)
        else:
            self.symbols = self._symbols_from_dump(dump_path)
        if not self.symbols:
            sys.exit("%s 里没有解析出方法，dump.cs 格式变了？" % dump_dir)
        # 方法边界：按 file_offset 排序，下一个方法的起点就是当前方法的终点
        self.offsets = sorted({s["offset"] for s in self.symbols})
        self.by_rva, self.by_offset = {}, {}
        for s in self.symbols:
            self.by_rva.setdefault(s["rva"], (s["type"], s["method"]))
            self.by_offset.setdefault(s["offset"], (s["type"], s["method"]))
        self.calls = self._calls(os.path.join(dump_dir, "calls.tsv"))
        with open(so_path, "rb") as fh:
            self.text = fh.read()
        self.md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_ARM)

    @staticmethod
    def _symbols_from_dump(path):
        """dump.cs 每个方法行尾都带 `// RVA 0x.. Offset 0x..`，按 class 嵌套还原类型名。"""
        rows, stack, pending, depth = [], [], None, 0
        with open(path, encoding="utf-8", errors="ignore") as fh:
            for line in fh:
                m = OFFSET_RE.search(line)
                if m:
                    head = line[:m.start()].strip()
                    if "(" in head:
                        name = head[:head.index("(")].split()[-1]
                        typ = ".".join(s[1] for s in stack) or "<global>"
                        rows.append({"type": typ, "method": name,
                                     "rva": 0, "offset": int(m.group(1), 16)})
                c = CLASS_RE.search(line)
                if c and "//" not in line[:c.start()]:
                    pending = c.group(1).split(".")[-1].split("<")[0]
                opens, closes = line.count("{"), line.count("}")
                if pending and opens:
                    stack.append((depth + 1, pending))
                    pending = None
                depth += opens - closes
                while stack and stack[-1][0] > depth:
                    stack.pop()
        return rows

    @staticmethod
    def _symbols(path):
        rows = []
        with open(path, encoding="utf-8", errors="ignore") as fh:
            next(fh, None)  # 表头
            for line in fh:
                cols = line.rstrip("\n").split("\t")
                if len(cols) < 5:
                    continue
                try:
                    rows.append({"type": cols[1], "method": cols[2],
                                 "rva": int(cols[3], 16), "offset": int(cols[4], 16)})
                except ValueError:
                    continue
        return rows

    @staticmethod
    def _calls(path):
        callee = {}
        if not os.path.exists(path):
            return callee
        with open(path, encoding="utf-8", errors="ignore") as fh:
            next(fh, None)
            for line in fh:
                cols = line.split()
                if len(cols) < 2:
                    continue
                try:
                    callee.setdefault(int(cols[1], 16), []).append(int(cols[0], 16))
                except ValueError:
                    continue
        return callee

    def end_of(self, offset):
        i = bisect.bisect_right(self.offsets, offset)
        return self.offsets[i] if i < len(self.offsets) else len(self.text)

    def name_at(self, offset):
        # capstone 的地址空间就是文件偏移，直接用 offset 查名字
        hit = self.by_offset.get(offset)
        return "%s.%s" % hit if hit else "sub_%x" % offset

    def callers_of(self, rva):
        out = []
        for caller_rva in self.calls.get(rva, []):
            hit = self.by_rva.get(caller_rva)
            if hit:
                out.append(hit)
        return out

    def find_method(self, spec):
        """按 Type.Method 或单独的方法名找符号，支持 `*` 通配（嵌套类名里也有点）。"""
        if "." in spec:
            rx = re.compile("^%s$" % re.escape(spec).replace(r"\*", ".*"))
            hits = [s for s in self.symbols if rx.match("%s.%s" % (s["type"], s["method"]))]
        else:
            hits = [s for s in self.symbols if s["method"] == spec]
        # 同 offset 的泛型实例只保留一条
        seen, out = set(), []
        for s in hits:
            if s["offset"] not in seen:
                seen.add(s["offset"])
                out.append(s)
        return out


def enum_map(dump_path, name):
    if not name:
        return {}
    text = open(dump_path, encoding="utf-8", errors="ignore").read()
    m = re.search(r"enum %s\s*\{(.*?)\}" % re.escape(name), text, re.S)
    if not m:
        return {}
    out = {}
    for k, v in re.findall(r"(\w+)\s*=\s*(-?\d+)", m.group(1)):
        out.setdefault(int(v), k)
    return out


def bl_sites(img, start, end):
    """返回 [(调用点地址, 目标地址, {w0: 立即数})]，立即数取调用点之前最后一次赋值。

    立即数在 bl 之后作废：调用会覆写 w0-w7，不能把上一个调用的实参顺带给下一个。
    """
    regs, hits = {}, []
    for ins in img.md.disasm(img.text[start:end], start):
        if ins.mnemonic in ("mov", "movz", "movn"):
            parts = ins.op_str.split(", ")
            if len(parts) == 2:
                dst, src = parts
                if src in ("wzr", "xzr"):
                    regs[dst] = 0
                elif src.startswith("#"):
                    try:
                        regs[dst] = int(src[1:], 0)
                    except ValueError:
                        regs.pop(dst, None)
                else:
                    regs.pop(dst, None)
        elif ins.mnemonic == "bl":
            try:
                target = int(ins.op_str.lstrip("#"), 16)
            except ValueError:
                regs.clear()
                continue
            hits.append((ins.address, target, {r: regs[r] for r in ARG_REGS if r in regs}))
            regs.clear()
        elif ins.mnemonic == "ret":
            break
    return hits


def fmt_args(regs, names):
    out = []
    for r in ARG_REGS:
        if r not in regs:
            continue
        value = regs[r]
        label = names.get(value)
        out.append("%s=%s(%d)" % (r, label, value) if label else "%s=%d" % (r, value))
    return " ".join(out)


def main():
    ap = argparse.ArgumentParser(description="反查 IL2CPP 调用点及其立即数参数")
    ap.add_argument("--dump-dir", default=DEFAULT_DUMP_DIR)
    ap.add_argument("--so", default=DEFAULT_SO)
    ap.add_argument("--caller", metavar="REGEX", help="调用方类名（含 * 通配），如 '^Bullet_'")
    ap.add_argument("--callee", metavar="TYPE.METHOD", help="被调方法，如 CreateParticle.SetParticle")
    ap.add_argument("--enum", dest="enum_name", help="把 w0 翻译成该枚举名，如 ParticleType")
    args = ap.parse_args()

    for path in (os.path.join(args.dump_dir, "dump.cs"), args.so):
        if not os.path.exists(path):
            sys.exit("找不到 %s；用 --dump-dir / --so 指定反编译产物" % path)
    if not args.caller and not args.callee:
        ap.error("至少要给 --caller 或 --callee")

    img = Image(args.dump_dir, args.so)
    names = enum_map(os.path.join(args.dump_dir, "dump.cs"), args.enum_name)
    callees = img.find_method(args.callee) if args.callee else []
    if args.callee and not callees:
        sys.exit("%s 不在反编译符号里；方法名或类名写错了？" % args.callee)
    callee_offsets = {s["offset"] for s in callees}
    if not args.caller and any(s["rva"] == 0 for s in callees):
        sys.exit("dump.cs 里没有 RVA，对不上 calls.tsv；改用 --caller 指定调用方类名")

    if args.caller:
        rx = re.compile(args.caller.replace("*", ".*"))
        methods = [s for s in img.symbols if rx.match(s["type"])]
    else:
        picked, seen = [], set()
        for sym in callees:
            for typ, meth in img.callers_of(sym["rva"]):
                if (typ, meth) not in seen:
                    seen.add((typ, meth))
                    picked.append({"type": typ, "method": meth})
        methods = []
        for meth in picked:
            methods.extend(img.find_method("%s.%s" % (meth["type"], meth["method"])))
        if not methods:
            sys.exit("calls.tsv 里没有调用方；改用 --caller 指定类名")

    seen, lines = set(), set()
    for meth in methods:
        key = (meth["type"], meth["method"], meth["offset"])
        if key in seen:
            continue
        seen.add(key)
        body_end = img.end_of(meth["offset"])
        for site, target, regs in bl_sites(img, meth["offset"], body_end):
            if args.callee and target not in callee_offsets:
                continue
            line = "%-44s %-46s %s" % (
                "%s.%s" % (meth["type"], meth["method"]),
                "+0x%x -> %s" % (site - meth["offset"], img.name_at(target)),
                fmt_args(regs, names))
            if line in lines:
                continue
            print(line)
            lines.add(line)
    if not lines:
        print("没有匹配的调用点；确认 --caller / --callee")


if __name__ == "__main__":
    try:
        main()
    except BrokenPipeError:  # 管道给 head 时提前关闭
        pass
