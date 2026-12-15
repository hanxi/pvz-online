# 自绘圆角/边框的锯齿：MSAA 无效，SSAA 与片元 SDF

（对 soluna#131「边框的锯齿有办法处理不？」的回答）

## 结论

| 手段 | 结果 |
| --- | --- |
| `sapp_desc.sample_count = 4` | 无效，见第 1 节 |
| `high_dpi` + 抬 dpr（等效 SSAA） | 有效，但几何若被像素量化则救不了边缘 |
| 圆角改走片元 SDF（解析覆盖） | 最彻底：与缩放、超采样无关，推荐 |
| 两者叠加 | 圆角靠 SDF，文字/精灵靠超采样；引擎侧只需一个开关 |

## 1. 为什么 MSAA 无效

- wasm 走 `--use-port=emdawnwebgpu` 时 sokol 是 `SOKOL_WGPU` 后端：`sample_count` 转成
  `attrs.antialias` 的代码只在 `SOKOL_GLES3` 分支存在。
- 更根本：横条拼出来的边框，行边界刻意对齐整数像素（为了让相邻行严丝合缝），
  4 个子采样点落在同一像素内、覆盖判定一致，resolve 后像素值不变。

真要开 MSAA，建 pipeline 时还需同步
`desc->sample_count = sg_query_desc().environment.defaults.sample_count`，
否则 `sg_apply_pipeline` 报 `VALIDATE_APIP_SWAPCHAIN_SAMPLE_COUNT`。

## 2. 路线 A：放大后备缓冲（SSAA）

页面端通过 DPR 扩大后备缓冲，浏览器将其缩回 CSS 尺寸。倍率默认在 2× 到 3× 之间。
Sokol 在启动或调整窗口时读取 DPR。站点按画布当前尺寸把后备缓冲的长边限制在 7680 像素，给浏览器的合成阶段留出余量。
例如，5120×1440 的窗口使用 1.5×。见 [WebGPU 默认设备限制](https://www.w3.org/TR/webgpu/#limits)。

```js
const native = window.devicePixelRatio || 1
const target = Math.min(Math.max(native, 2), 3)
Object.defineProperty(window, 'devicePixelRatio', {
  configurable: true,
  get: () => {
    const { width, height } = canvas.getBoundingClientRect()
    return Math.min(target, 7680 / Math.max(1, width, height))
  },
})
```

引擎侧是 soluna 原生设置，不用改 C：settings（`main.game`）里写 `high_dpi : true`。

> 坑：在 `sokol_main()` 里设也会被覆盖——主脚本 `init` 回调里 `init_desc` 按 settings
> 把 `high_dpi` 写回 false。要么直接写进 settings，要么在 `init_settings()` 之后赋值。

这条路线对文字/精灵立竿见影，但**对几何边缘取决于几何本身是否被像素量化**：

- 若圆角是「逐行横条」，它的尺度就按逻辑(CSS)像素算，台阶固定在一级 CSS 像素，
  必须把坐标空间也换成 framebuffer 像素（三处一起改）：
  `get_app_info` 的 `width/height` 不除 `sapp_dpi_scale()`；
  `render_target_swapchain` 的 `dpi_scale` 取 1；
  `get_xy` 直接收 `ev->mouse_x/y`、`RESIZED` 传 `framebuffer_width/height`。
- 横条本身还要做四件事，否则放大后仍有缝：
  行边界取整到整设备像素并共用同一条 y；左右沿按覆盖率给 alpha（整像素一条 quad，
  两头各补 1px 打折边条）；画在 `batch:layer(1.0001 / S)` 里，让 1/256 定点落在 4096；
  描边厚度 `rim_px = round(rim*S)` 上下共用，内圈窗口 `[rim_px, H - rim_px]`。
- 若圆角走 SDF（第 3 节），几何不再量化，**上面这些都不需要**，坐标空间保持上游语义。

代价：填充率 ×4（dpr 从 1 抬到 2）。dpr 本来就 ≥2 的手机/Retina 不增加像素。
用 `?pvz_ss=1` 请求 1×，用 `?pvz_ss=0` 请求原生 DPR。两种设置都受后备缓冲尺寸限制。

确认生效：

```js
const c = document.querySelector('canvas')
c.width === Math.round(c.getBoundingClientRect().width * devicePixelRatio)
```

再确认点击仍命中：绘制、尺寸、输入必须同一套像素。

## 3. 路线 B：圆角交给片元里的 SDF（推荐）

锯齿的根因不是分辨率不够，而是几何由轴对齐横条拼出来。圆角矩形可以直接算距离场，
在片元里做 1px 解析覆盖，和 Skia/Cairo 的光栅化同一口径：

```glsl
float sd_rbox(vec2 p, vec2 b, float r) {      // 内部为负
    vec2 q = abs(p) - b + vec2(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - r;
}
// fs：local 是相对形状中心、单位为本节坐标空间
float inside = -sd_rbox(v_local, v_half, v_radius);
float cov = clamp(inside + 0.5, 0.0, 1.0);                    // 边缘覆盖
float t   = clamp(inside - v_rim + 0.5, 0.0, 1.0);             // 描边内边界
vec4  col = mix(v_rimc, v_fill, t);
out_color = vec4(col.rgb, col.a * cov);
```

配套四点：

- 一个形状 = 1 个 quad：顶点着色器按 `gl_VertexIndex` 自己展开，并向外多扩 1px
  作为过渡带（否则最外圈采样不到 `cov < 1` 的部分，边缘又硬）。
- 宽/高/半径/描边都按同一坐标空间取整；描边上下左右自然等厚，不再逐行判窗。
- soluna 不必改引擎：做成 extlua 外部材质的一个分支即可（多 6 个顶点属性，
  总数 13，仍 ≤ 16）。坐标空间保持上游语义时，羽化宽度会变成 dpr 个设备像素，
  浏览器缩回后仍≈1 CSS px，无副作用。
- 代价：每个形状一次 draw call（可实例化合批），shader 多一个分支。

显式传入颜色（`0xAARRGGBB`）与描边色即可覆盖卡片、胶囊、进度条；阴影就是同一个
形状换半透明填充色，不需要单独一套几何。

## 4. 走外部材质的两个坑

- **分组**：相邻、同材质、同贴图的图元会并成一个 element，管线由**第一个实例**的
  sprite 标志决定。本项目给无纹理圆角单独注册 `sdf_rrect`、给骨骼注册
  `perspective_quad`，Soluna 按材质 ID 分批，两者不会并进同一 element；
  不需要改 `drawmgr` 的分组规则（0005 补丁已退役）。
- **生命周期**：`bindings` 只存 view 的裸句柄，不持 Lua 引用。材质初始化时新建的
  view / image 必须由调用方持住，否则 GC 一跑 `__gc` 就 `sg_destroy_view`，之后整批
  绘制静默失败；release 下 sokol 校验是关的，日志里一条错都没有。

## 5. 给上游的建议

- 圆角/胶囊这类纯色图元给一个内置 SDF 材质（quad + 半径 + 描边色），比每个项目
  重复一遍「横条 + 覆盖率边条」省事，也不依赖超采样。
- 把「坐标空间语义」做成显式开关（logical / physical），三处一起切，
  而不是让每个项目自己 patch。
- `init_desc` 覆写 `high_dpi` 这件事显式化（「C 侧设了、Lua 又改回去」很难排查）。
- 若要支持 MSAA，`util_make_pipeline` 里同步 `sample_count`。
