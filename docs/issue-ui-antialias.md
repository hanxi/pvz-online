# 自绘边框的锯齿：MSAA 无效，用等效 SSAA

（对 soluna#131「边框的锯齿有办法处理不？」的回答）

## 结论

| 手段 | 结果 |
| --- | --- |
| `sapp_desc.sample_count = 4` | 无效 |
| `high_dpi = true` | 必要，但只做这个不够 |
| `high_dpi` + 坐标空间改 framebuffer 像素 | 有效 |
| 几何按整设备像素切 + 左右沿覆盖率 alpha | 与上一条配合才彻底 |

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

引擎侧 `d.high_dpi = true`。

> 坑：在 `sokol_main()` 里设了也会被覆盖。soluna 会调用主脚本返回表的 `init`，
> `init_desc` 按 `main.game` 的默认值把 `high_dpi` 写回 false。
> 解法：要么在 `main.game` 写 `high_dpi : true`（native 会一起开），要么在
> `init_settings()` 之后、`return d` 之前再赋值（用 `#if defined(__EMSCRIPTEN__)` 包住）。

## 3. 坐标空间也要换成物理像素

只放大画布不够：soluna 默认把 Lua 尺寸、投影、输入都折回逻辑(CSS)像素，几何仍落在
CSS 像素网格上，等于把 1× 的矢量图放大 2 倍看。wasm 下三处一起改：

- `get_app_info`：`width/height` 直接用 `sapp_width()/sapp_height()`，不除 `sapp_dpi_scale()`；
- `render_target_swapchain`：`dpi_scale` 取 1，投影 1:1 对应 swapchain（scissor 也随之不再折算）；
- `get_xy`：直接用 `ev->mouse_x/y`（sokol 给的已是 `targetX * dpi_scale`）；
  `RESIZED` 传 `framebuffer_width/height`。

效果：设计宽 1920、窗口 823 CSS px 时，缩放比从 0.42 变成 0.857，横条的一格就是
一个物理像素，圆角台阶只剩 0.5 CSS px。

## 4. 几何侧仍要做的四件事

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

## 7. 给上游的建议

- 加一个「坐标空间语义」开关（logical / physical），把 `get_app_info`、
  `render_target_swapchain`、`get_xy` 三处一起切；
- `init_desc` 覆写 `high_dpi` 这件事显式化（现在「C 侧设了、Lua 又改回去」很难排查）；
- 若要支持 MSAA，`util_make_pipeline` 里同步 `sample_count`。
