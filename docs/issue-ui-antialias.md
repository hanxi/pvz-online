# 自绘边框的锯齿：MSAA 无效，SSAA 与片元 SDF

（对 soluna#131「边框的锯齿有办法处理不？」的回答）

## 结论

| 手段 | 结果 |
| --- | --- |
| `sapp_desc.sample_count = 4` | 无效 |
| `high_dpi = true` | 必要，但只做这个不够 |
| `high_dpi` + 坐标空间改 framebuffer 像素 | 有效 |
| 几何按整设备像素切 + 左右沿覆盖率 alpha | 与上一条配合才彻底 |
| 圆角矩形改走片元里的 SDF（解析覆盖） | 最彻底：与缩放、超采样都无关 |
| `high_dpi` + SDF（几何不再量化） | 最小改动：只开一个开关，坐标空间不用动 |

## 1. 为什么 MSAA 无效

- wasm 侧若用 `--use-port=emdawnwebgpu`，sokol 走 `SOKOL_WGPU`；`sample_count` 转成
  `attrs.antialias` 只在 `SOKOL_GLES3` 分支存在。
- 更根本：自绘边框是一行行轴对齐横条，行边界刻意对齐整数像素（为了相邻行严丝合缝），
  4 个子采样点落在同一像素内、覆盖判定一致，resolve 后像素值不变。

若确实要开 MSAA，建 pipeline 时需同步：
`desc->sample_count = sg_query_desc().environment.defaults.sample_count`，
否则 `sg_apply_pipeline` 报 `VALIDATE_APIP_SWAPCHAIN_SAMPLE_COUNT`。

## 2. 放大后备缓冲

页面侧抬 dpr（CSS 尺寸不变，后备缓冲 ×dpr，浏览器合成时缩回）：

```js
const native = window.devicePixelRatio || 1
const target = Math.min(Math.max(native, 2), 3)   // 桌面 1→2；dpr=3 的手机按原生
// 必须用 !==：写成 >1 时 dpr=2 的屏上 ?ss=1 会被当成「不覆盖」，回不到 1×
if (target !== native) {
  Object.defineProperty(window, 'devicePixelRatio', { configurable: true, get: () => target })
}
```

引擎侧 `d.high_dpi = true`。最省事的写法是在游戏的 settings（`main.game`）里写
`high_dpi : true`——这是 soluna 原生设置，不需要改 C。

> 坑：在 `sokol_main()` 里设了也会被覆盖。soluna 会调用主脚本返回表的 `init`，
> `init_desc` 按 `main.game` 的默认值把 `high_dpi` 写回 false。所以要么直接写进
> `main.game`，要么在 `init_settings()` 之后、`return d` 之前再赋值。

## 3. 坐标空间：只在几何被像素量化时才需要换

只放大画布时，soluna 默认把 Lua 尺寸、投影、输入都折回逻辑(CSS)像素。这本身没问题——
问题在于几何如果是「逐像素横条」，它的尺度是用这个缩放算的，台阶就固定在一级 CSS
像素上，超采样只改善贴图采样、对几何边缘无效。这种情形下要一起改三处：

- `get_app_info`：`width/height` 直接用 `sapp_width()/sapp_height()`，不除 `sapp_dpi_scale()`；
- `render_target_swapchain`：`dpi_scale` 取 1，投影 1:1 对应 swapchain（scissor 也随之不再折算）；
- `get_xy`：直接用 `ev->mouse_x/y`（sokol 给的已是 `targetX * dpi_scale`）；
  `RESIZED` 传 `framebuffer_width/height`。

**但如果圆角改走片元 SDF（第 7 节），这三处可以不改**：几何不再被像素量化，
坐标空间保持上游语义（设计 → 逻辑像素）即可，输入/RESIZED 也继续沿用上游的 dpi 折算。
代价是 SDF 的 1px 羽化变成 `dpr` 个设备像素（浏览器缩回后仍是≈ 1 CSS px）；
收益是引擎侧零改动，只留一个 `high_dpi` 开关。

## 4. 横条路径（旧做法）仍要做的四件事

如果还在用逐行横条拼圆角，第 3 节的坐标空间改了之后，几何侧还有四件事：

- 横条切在整设备像素：`W = round(w*S)`、`H = round(h*S)`，相邻行共用同一条 y；
- 左右沿按覆盖率给 alpha：整像素部分一条 quad，两头不足一像素处各补 1px 边条（这是解析
  积分，x 方向与分辨率无关）；
- 画在 `batch:layer(1.0001 / S)` 里：引擎对位置做 1/256 定点截断、尺寸走浮点乘，
  这样能把定点钉在 4096，避免相邻横条错开 1/256 漏出细缝；
- 描边厚度取整后上下共用：`rim_px = round(rim*S)`，内圈窗口 `[rim_px, H - rim_px]`。
  否则 `rim*S` 带小数时（3×0.857 = 2.57）一侧进 3 行、另一侧只进 2 行，底部描边细一档。

## 5. 代价与开关

填充率 ×4。只给 wasm 开，native 保持 1×。加一个 query 参数便于 A/B（`?ss=1` 回退 1×，
`?ss=0` 不覆盖 dpr）。

## 6. 怎么确认生效

```js
const c = document.querySelector('canvas')
c.width === c.clientWidth * devicePixelRatio   // 例如 1646 === 823 * 2
```

再确认点击仍命中：绘制、尺寸、输入必须是同一套像素。

## 7. 更彻底的做法：圆角交给片元里的 SDF

锯齿的根因不是「分辨率不够」，而是几何本身是轴对齐横条拼出来的。圆角矩形可以直接
算距离场，在片元里做 1px 解析覆盖（和 Skia/Cairo 光栅化同一口径），与屏幕缩放无关，
也不需要超采样：

```glsl
float sd_rbox(vec2 p, vec2 b, float r) {      // 内部为负
    vec2 q = abs(p) - b + vec2(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - r;
}
// fs：local 是相对中心、单位为设备像素
float inside = -sd_rbox(v_local, v_half, v_radius);
float cov = clamp(inside + 0.5, 0.0, 1.0);                       // 边缘覆盖
float t   = clamp(inside - v_rim + 0.5, 0.0, 1.0);                // 描边内边界
vec4  col = mix(v_rimc, v_fill, t);
out_color = vec4(col.rgb, col.a * cov);
```

配套要点：

- 一个形状 = 1 个 quad：顶点着色器按 `gl_VertexIndex` 自己展开，并向外多扩 1px
  作为过渡带（否则最外圈采样不到 `cov < 1` 的部分，边缘又硬了）；
- 宽/高/半径/描边全部用**设备像素**（设计坐标 × 缩放后再取整），描边上下左右自然等厚；
- 在 soluna 里不必改引擎：这整套做成 extlua 外部材质的一个分支即可（多 6 个顶点属性，
  总属性数 13，仍 ≤ 16）；
- 代价：每个形状一次 draw call（可用实例化合批），以及 shader 多一个分支。

## 8. 如果走外部材质，两个 API 侧的坑

- **分组**：`drawmgr` 把相邻的同材质图元并成一个 element，premultiplied / straight
  管线的选择取决于**第一个实例**的 sprite 标志。若新分支是无纹理图元（`sprite < 0`），
  又紧跟在有纹理的实例后面，就会被并进去按错的混合模式画（半透明色明显发黑）。
  建议：`append_external_material` 里对「有无纹理」也断开分组。
- **生命周期**：`bindings` 只拷贝 view 的裸句柄，不持 Lua 引用。材质初始化时新建的
  view / image 若没有自己持住，Lua GC 一跑 `__gc` 就 `sg_destroy_view`，之后整批绘制
  静默失败；release 下 sokol 的校验是关掉的，日志里一条错都没有。让工厂返回表里
  带上这些对象即可。

## 9. 给上游的建议

- 加一个「坐标空间语义」开关（logical / physical），把 `get_app_info`、
  `render_target_swapchain`、`get_xy` 三处一起切；
- `init_desc` 覆写 `high_dpi` 这件事显式化（现在「C 侧设了、Lua 又改回去」很难排查）；
- 若要支持 MSAA，`util_make_pipeline` 里同步 `sample_count`；
- 圆角/胶囊这类纯色图元可以给一个内置的 SDF 材质（quad + 半径 + 描边色），
  比在每个项目里重复一遍“横条 + 覆盖率边条”更省事。
