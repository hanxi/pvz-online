#!/usr/bin/env python3
"""解码 Unity Mecanim 压缩动画曲线（AnimationClip.m_MuscleClip）。

格式与语义均按 AssetStudio 的 AnimationClipConverter / StreamedClip.ReadData：
  * m_StreamedClip.data：逐帧 { float32 time; int32 numKeys; numKeys × {int32 curveIndex;
    float32 c0,c1,c2,c3} }。c2 为出斜率，c3 为关键帧值；入斜率由前一个同曲线关键帧反推。
    第一帧只提供斜率，最后一帧在 +∞，因此真实帧是 [1, len-1)。
  * m_DenseClip：每帧每曲线的采样值。
  * m_ConstantClip：常量曲线，只在第 0 帧与最后一帧取值。

曲线索引 → 绑定：Transform 绑定（typeID 4）按维数占位（position/euler/scale 各 3，
rotation 4），其余绑定占 1。attribute 1=position，2=rotation，3=scale，4=euler。

与上游的一处差别：`find_binding` 在索引越过绑定表时返回 None（而不是抛错），
调用方随即停止解码这条 clip。共享 clip 常带本 prefab 没有的绑定（例如技能动画），
上游的抛错会让整个实体一条动画都拿不到；返回 None 只是丢掉那几条多余曲线。
参考：LanternMagnet / ScaredySun / YellowFootball 都靠这个才导得出来。

用法（独立跑一条 clip 自检）：
    python3 tools/decode_curves.py <clipPathId> --apk tmp/pvz4.1.apk
"""
from __future__ import annotations

import struct
import sys
from dataclasses import dataclass, field

CLASS_TRANSFORM = 4
CLASS_GAMEOBJECT = 1
CLASS_SPRITERENDERER = 212
ATTR_LIST = {1: "position", 2: "rotation", 3: "scale", 4: "euler"}
# 非 Transform 绑定里我们关心的属性（属性名 CRC32）
ATTR_IS_ACTIVE = 2086281974  # crc32("m_IsActive")：GameObject 显隐
ATTR_ENABLED = 3305885265  # crc32("m_Enabled")：SpriteRenderer 显隐
ATTR_SORTING_ORDER = 3762991556  # crc32("m_SortingOrder")：绘制顺序


def f32(v: int) -> float:
    return struct.unpack("<f", struct.pack("<I", v & 0xFFFFFFFF))[0]


def i32(v: int) -> int:
    return struct.unpack("<i", struct.pack("<I", v & 0xFFFFFFFF))[0]


def f32b(v: float) -> float:
    """按 float32 精度截断（Unity 的运算语义）。"""
    return struct.unpack("<f", struct.pack("<f", v))[0]


@dataclass
class CurveKey:
    index: int
    coeff: tuple[float, float, float, float]
    value: float = 0.0
    out_slope: float = 0.0


@dataclass
class Frame:
    time: float
    keys: list[CurveKey] = field(default_factory=list)


def next_in_slope(key: CurveKey, dx: float, rhs: CurveKey) -> float:
    """AssetStudio 的 StreamedCurveKey.CalculateNextInSlope。"""
    c0, c1, c2 = key.coeff[0], key.coeff[1], key.coeff[2]
    if c0 == 0 and c1 == 0 and c2 == 0:
        return float("inf")
    dx = max(dx, 1e-4)
    dy = f32b(rhs.value - key.value)
    length = f32b(1.0 / f32b(dx * dx))
    d1 = f32b(key.out_slope * dx)
    d2 = f32b(f32b(f32b(f32b(dy + dy) + dy) - d1) - d1) - f32b(c1 / length)
    return f32b(d2 / dx)


def read_streamed_frames(data: list[int]) -> list[Frame]:
    """把 m_StreamedClip.data 解成帧序列。"""
    frames: list[Frame] = []
    pos = 0
    n = len(data)
    while pos < n:
        if pos + 2 > n:
            break
        time = f32(data[pos])
        num_keys = i32(data[pos + 1])
        pos += 2
        if num_keys < 0:
            raise ValueError(f"frame at word {pos} has {num_keys} keys")
        frame = Frame(time=time)
        for _ in range(num_keys):
            if pos + 5 > n:
                break
            index = i32(data[pos])
            coeff = tuple(f32(data[pos + 1 + i]) for i in range(4))
            pos += 5
            frame.keys.append(
                CurveKey(index=index, coeff=coeff, out_slope=coeff[2], value=coeff[3])
            )
        frames.append(frame)
    return frames


def dimension(binding: dict) -> int:
    """Transform 绑定占用的曲线数：rotation 4，其余 3。"""
    return 4 if binding["attribute"] == 2 else 3


def find_binding(bindings: list[dict], index: int):
    """曲线索引 → 绑定（AssetStudio 的 FindBinding）；越界返回 None。"""
    curves = 0
    for b in bindings:
        if b["typeID"] == CLASS_TRANSFORM:
            attr = b["attribute"]
            curves += 4 if attr == 2 else (3 if attr in (1, 3, 4) else 1)
        else:
            curves += 1
        if curves > index:
            return b
    return None


def previous_frame(frames: list[Frame], curve_id: int, current: int) -> tuple[int, int]:
    """最近一个含该曲线的更早帧及其键序号（GetPreviousFrame）。"""
    for fi in range(current - 1, -1, -1):
        for ci, k in enumerate(frames[fi].keys):
            if k.index == curve_id:
                return fi, ci
    raise ValueError(f"no curve {curve_id} in any previous frame")


def next_curve(frame: Frame, current: int) -> int:
    """帧内下一条不同曲线的键序号（GetNextCurve）。"""
    index = frame.keys[current].index
    i = current + 1
    while i < len(frame.keys) and frame.keys[i].index == index:
        i += 1
    return i


@dataclass
class TransformCurve:
    path: str
    attribute: int
    keys: list[dict] = field(default_factory=list)  # {time, value[], in[], out[]}


@dataclass
class DecodedClip:
    name: str = ""
    length: float = 0.0
    position: list[TransformCurve] = field(default_factory=list)
    rotation: list[TransformCurve] = field(default_factory=list)
    scale: list[TransformCurve] = field(default_factory=list)
    euler: list[TransformCurve] = field(default_factory=list)
    floats: list[dict] = field(default_factory=list)
    # GameObject.m_IsActive：{path, keys:[{t, v}]}
    active: list[dict] = field(default_factory=list)
    # SpriteRenderer.m_Sprite（对象引用曲线）：{path, keys:[{t, sprite}]}
    sprites: list[dict] = field(default_factory=list)
    # SpriteRenderer.m_SortingOrder：{path, keys:[{t, v}]}
    sorting: list[dict] = field(default_factory=list)


def decode_clip(clip: dict, path_of: dict[int, str]) -> DecodedClip:
    """把 AnimationClip 的 m_MuscleClip 解成曲线。"""
    mc = clip["m_MuscleClip"]
    data = mc["m_Clip"]["data"]
    streamed = data["m_StreamedClip"]
    dense = data["m_DenseClip"]
    constant = data["m_ConstantClip"]
    bindings = clip["m_ClipBindingConstant"]["genericBindings"]

    out = DecodedClip(name=clip.get("m_Name", ""))
    groups: dict[tuple[str, int], TransformCurve] = {}
    # 对象引用曲线（SpriteRenderer.m_Sprite）的取值是 pptrCurveMapping 的下标
    pptr_mapping = (clip.get("m_ClipBindingConstant") or {}).get("pptrCurveMapping") or []

    def push_float(binding: dict, path: str, time: float, value: float) -> None:
        """非 Transform 绑定按属性分流：显隐 / 换图 / 排序 / 其它。"""
        type_id = binding.get("typeID")
        attribute = binding.get("attribute")
        if type_id == CLASS_GAMEOBJECT and attribute == ATTR_IS_ACTIVE:
            out.active.append({"path": path, "t": time, "v": value})
            return
        if type_id == CLASS_SPRITERENDERER and binding.get("isPPtrCurve"):
            index = int(round(value))
            sprite = 0
            if 0 <= index < len(pptr_mapping):
                sprite = pptr_mapping[index].get("m_PathID", 0)
            out.sprites.append({"path": path, "t": time, "sprite": sprite})
            return
        if type_id == CLASS_SPRITERENDERER and attribute == ATTR_SORTING_ORDER:
            out.sorting.append({"path": path, "t": time, "v": value})
            return
        if type_id == CLASS_SPRITERENDERER and attribute == ATTR_ENABLED:
            out.active.append({"path": path, "t": time, "v": value})
            return
        out.floats.append(
            {
                "path": path,
                "attribute": attribute,
                "typeID": type_id,
                "time": time,
                "value": value,
            }
        )

    def curve_for(path: str, attribute: int) -> TransformCurve:
        key = (path, attribute)
        c = groups.get(key)
        if c is None:
            c = TransformCurve(path=path, attribute=attribute)
            groups[key] = c
            bucket = {
                1: out.position,
                2: out.rotation,
                3: out.scale,
                4: out.euler,
            }.get(attribute)
            if bucket is not None:
                bucket.append(c)
        return c

    frames = read_streamed_frames(streamed["data"])
    sample_rate = dense["m_SampleRate"]
    last_dense = f32b(dense["m_FrameCount"] / sample_rate) if sample_rate else 0.0
    last_sample = frames[-2].time if len(frames) > 1 else 0.0
    out.length = max(last_dense, last_sample)

    # 流式关键帧（首帧只给斜率、末帧在 +∞，都不取）
    for fi in range(1, max(1, len(frames) - 1)):
        frame = frames[fi]
        keys = frame.keys
        ci = 0
        while ci < len(keys):
            curve = keys[ci]
            binding = find_binding(bindings, curve.index)
            if binding is None:
                break
            path = path_of.get(binding["path"], f"path_{binding['path']}")
            if binding["typeID"] == CLASS_TRANSFORM:
                dim = dimension(binding)
                pf_index, pc_index = previous_frame(frames, curve.index, fi)
                values: list[float] = []
                in_slopes: list[float] = []
                out_slopes: list[float] = []
                for k in range(dim):
                    key_curve = keys[ci]
                    prev_key = frames[pf_index].keys[pc_index + k]
                    dt = f32b(frame.time - frames[pf_index].time)
                    values.append(key_curve.value)
                    in_slopes.append(next_in_slope(prev_key, dt, key_curve))
                    out_slopes.append(key_curve.out_slope)
                    ci = next_curve(frame, ci)
                curve_for(path, binding["attribute"]).keys.append(
                    {"time": frame.time, "value": values, "in": in_slopes, "out": out_slopes}
                )
            else:
                push_float(binding, path, frame.time, curve.value)
                ci = next_curve(frame, ci)

    # 稠密采样
    stream_count = streamed["curveCount"] + (streamed.get("discreteCurveCount") or 0)
    for fi in range(dense["m_FrameCount"]):
        time = f32b(fi / sample_rate)
        offset = fi * dense["m_CurveCount"]
        ci = 0
        while ci < dense["m_CurveCount"]:
            binding = find_binding(bindings, stream_count + ci)
            if binding is None:
                break
            path = path_of.get(binding["path"], f"path_{binding['path']}")
            pos = offset + ci
            if binding["typeID"] == CLASS_TRANSFORM:
                dim = dimension(binding)
                values = list(dense["m_SampleArray"][pos : pos + dim])
                curve_for(path, binding["attribute"]).keys.append(
                    {"time": time, "value": values, "in": [0.0] * dim, "out": [0.0] * dim}
                )
                ci += dim
            else:
                push_float(binding, path, time, dense["m_SampleArray"][pos])
                ci += 1

    # 常量曲线（只取第 0 帧与最后一帧）
    for time in (0.0, out.length):
        ci = 0
        while ci < len(constant["data"]):
            binding = find_binding(bindings, stream_count + dense["m_CurveCount"] + ci)
            if binding is None:
                break
            path = path_of.get(binding["path"], f"path_{binding['path']}")
            if binding["typeID"] == CLASS_TRANSFORM:
                dim = dimension(binding)
                values = list(constant["data"][ci : ci + dim])
                curve_for(path, binding["attribute"]).keys.append(
                    {"time": time, "value": values, "in": [0.0] * dim, "out": [0.0] * dim}
                )
                ci += dim
            else:
                push_float(binding, path, time, constant["data"][ci])
                ci += 1

    return out


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    apk = "tmp/pvz4.1.apk"
    if "--apk" in sys.argv:
        apk = sys.argv[sys.argv.index("--apk") + 1]
    clip_id = int(args[0]) if args else 0
    import UnityPy

    env = UnityPy.load(apk)
    for o in env.objects:
        if o.type.name == "AnimationClip" and o.path_id == clip_id:
            decoded = decode_clip(o.read_typetree(), {})
            print(f"clip {clip_id} {decoded.name!r} length={decoded.length:.4f}")
            print(
                f"  position={len(decoded.position)} rotation={len(decoded.rotation)} "
                f"scale={len(decoded.scale)} euler={len(decoded.euler)} floats={len(decoded.floats)}"
            )
            return
    raise SystemExit(f"clip {clip_id} not found in {apk}")


if __name__ == "__main__":
    main()
