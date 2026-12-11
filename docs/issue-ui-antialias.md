# 自绘 UI 的边框锯齿：成因、为什么 MSAA 无效、SSAA 落地

对应上游讨论：[cloudwu/soluna#131「边框的锯齿有办法处理不？」](https://github.com/cloudwu/soluna/discussions/131)。

背景：本工程的菜单/选关/HUD 全部自绘（`src/ui/theme.lua` 用轴对齐 quad 拼圆角），
Web(wasm) 上胶囊/卡片边缘有明显的 1px 台阶，native 换小窗口时同样出现。下面是我们
在 soluna（Sokol + WebGPU 后端）上最终落地的方案，结论是 **等效 SSAA + 逐设备像素的
覆盖率抗锯齿**，不是 MSAA。

## TL;DR

| 做法 | 结论 |
| --- | --- |
| `sapp_desc.sample_count = 4`（MSAA） | **无效**。Web 端走 WebGPU 后端，emscripten 的 `antialias` 只在 GLES3 分支生效；更根本的是 band 边界落在整数像素上，4 个子采样点结果相同 |
| `high_dpi = true`（只放大 canvas 后备缓冲） | **不够**。soluna 默认把 Lua 尺寸 / 投影 / 输入都折回「逻辑(CSS)像素」，几何仍落在 CSS 像素网格上 |
| `high_dpi` + **坐标空间改成 framebuffer 像素** | **有效**：本工程 823×454 CSS → 1646×908 framebuffer，圆角台阶从 1 CSS px 降到 0.5 CSS px，再由浏览器缩回 |
| 几何侧逐设备像素切 band + 左右沿覆盖率 alpha | x 方向是解析积分，和分辨率无关；和上面叠加后视觉上无台阶 |

## 1. 锯齿从哪来

自绘圆角 = 把圆角矩形切成一条条**水平 band**，每行一条 quad：

- 相邻 band 必须共用同一条 y 边（否则透出背景出现横向细缝）；
- 行边界是整数像素 → 上下轮廓天然是阶梯；
- 左右沿是浮点，不足一像素的两头各补一条 1px、`alpha = 覆盖率` 的边条。

所以 **x 方向本来就有抗锯齿，y 方向的台阶只能靠屏幕分辨率**。设计画布 1920×1080
在 823 CSS px 宽的窗口里缩放比 `S = min(w/1920, h/1080) ≈ 0.42`，一行 band 恰好摊到
一个 CSS 像素，半圆端帽看起来就是楼梯。

## 2. 为什么 MSAA 不行

### 2.1 Web 端不是 WebGL2

本工程 wasm 由 `emcc --use-port=emdawnwebgpu` 编译，sokol 选的是 `SOKOL_WGPU`
（Dawn / WebGPU），不是 `SOKOL_GLES3`。sokol_app.h 里 `sample_count` 变成
`attrs.antialias` 的那条路只在 GLES3 分支存在，WebGPU 分支走的是离屏 msaa_tex + resolve。

> 顺带一个坑：如果真开 MSAA，soluna 的 `util_make_pipeline` 没有跟随
> `sg_query_desc().environment.defaults.sample_count`，`sg_apply_pipeline` 会报
> `VALIDATE_APIP_SWAPCHAIN_SAMPLE_COUNT`。要修就是建 pipeline 时显式同步这个值。

### 2.2 更根本：整数像素边界

MSAA 只对**图元边缘**做子采样。我们的 band 上下边界刻意对齐到整数像素（为了相邻行
严丝合缝、避免 1/256 定点错位漏缝），4 个采样点落在同一个像素内、覆盖判定完全一致，
resolve 后像素值不变 —— 采样数再多也不会变平滑。

## 3. 方案：放大 framebuffer（SSAA）+ 坐标空间换成物理像素

### 3.1 站点壳把 DPR 抬上去

`website/src/main.ts` 在加载任何东西之前 override `devicePixelRatio`：

```ts
const native_dpr = window.devicePixelRatio || 1
const supersample = (() => {
  const raw = new URLSearchParams(location.search).get('pvz_ss')
  if (raw === '0') return native_dpr                        // 不覆盖，用屏幕原生
  const fallback = Math.min(Math.max(native_dpr, 2), 3)      // 桌面 1→2；dpr=3 的手机按原生
  if (!raw) return fallback
  const n = Number(raw)
  return Number.isFinite(n) && n > 0 ? Math.min(n, 4) : fallback
})()
// 必须用 !==：写成 `> 1` 时，dpr=2 的屏上 `?pvz_ss=1` 会被当成「不覆盖」，回不到 1×
if (supersample !== native_dpr) {
  Object.defineProperty(window, 'devicePixelRatio', { configurable: true, get: () => supersample })
}
```

配合引擎侧 `d.high_dpi = true`，sokol 在 `_sapp_emsc_run` 里做两件事：

```c
if (_sapp.desc.high_dpi) _sapp.dpi_scale = emscripten_get_device_pixel_ratio();
_sapp.framebuffer_width  = (int)(w * _sapp.dpi_scale + 0.5f);
emscripten_set_canvas_element_size(_sapp.html5_canvas_selector, fb_w, fb_h);
```

CSS 尺寸不变、后备缓冲 ×2，浏览器合成时双线性缩小 → 等效 2×2 超采样。
`?pvz_ss=1` 用来回退成 1×，方便 A/B。

### 3.2 `high_dpi` 会被 Lua 的 init 回调覆写

在 `sokol_main()` 里设 `d.high_dpi = true` 之后，soluna 还会走：

```
pmain → 项目的 main.lua → soluna.api.init(desc)
      → soluna_app.init_desc(desc, settings)   // settings 来自 main.game
```

`init_desc` 按 `main.game` 的默认值把 `high_dpi` 写回 `false`。表现就是日志里
「赋值前 1、赋值后 0」。两种解法：

- 在 `main.game` 写 `high_dpi : true`（但 native 会一起开，Retina 上填充率 ×4，没验过性能）；
- **在 `init_settings()` 之后**再赋值（我们采用；`#if defined(__EMSCRIPTEN__)` 包住，native 不动）。

### 3.3 只放大画布不够：坐标空间也得是物理像素

soluna 默认的 dpi 语义是「Lua 看到逻辑像素」：

| 位置 | 原行为 |
| --- | --- |
| `entry.c: get_app_info` | `width = sapp_width() / dpi_scale` |
| `render_target.c: render_target_swapchain` | `logical = swapchain / dpi_scale`，`p->dpi_scale = dpi` |
| `render_target.c: render_target_scissor` | clip 按 `dpi_scale` 折算 |
| `appevent.h: get_xy` | 鼠标坐标除 `sapp_dpi_scale()` |

后果：画布 1646 宽了，但 Lua 拿到 823，`Canvas.scale` 仍是 0.42，band 的「设备像素」
其实是 CSS 像素 —— 等于把 1× 的矢量图放大 2 倍显示，边缘依旧硬。

我们的补丁（`patches/soluna/0004-web-highdpi.patch`，wasm-only）把四处统一成
**framebuffer 像素**：

```c
// entry.c: get_app_info
#if defined(__EMSCRIPTEN__)
    const int logical_width = fb_width;    // 不再 / safe_scale
    const int logical_height = fb_height;
#else
    ...
#endif

// render_target.c: render_target_swapchain
#if defined(__EMSCRIPTEN__)
    safe_scale = 1.0f;                     // 坐标 1:1 对应 swapchain 像素，scissor 也不再折算
#endif

// appevent.h: get_xy
// 直接用 sokol 给的 mouse_x/y（它已经是 targetX * dpi_scale 的物理像素）
```

改完 `S = 1646/1920 ≈ 0.857`，band 的 1 设备像素 = 1 物理像素，台阶变 0.5 CSS px。
native 侧 `dpi_scale` 恒为 1，与改动前完全一致。

## 4. 几何侧仍要做的三件事

放大只是把台阶变小，形状本身还得对：

1. **band 切在整设备像素上**：`W = round(w*S)`、`H = round(h*S)`，行边界取整、相邻行共用
   同一条 y；每设计像素最多切 `ROWS_PER_DESIGN_PX = 4` 行（DPR 大于它时台阶会成倍变粗）。
2. **左右沿覆盖率**：整像素部分一条 quad，两端各补 1px 且 `alpha = 覆盖比例`。这是解析
   积分，等于在 x 方向做到「无限分辨率」。
3. **抵消缩放的 layer**：`batch:layer(1.0001 / S)` 里画。引擎对 quad 位置做 1/256 定点
   截断、尺寸走 shader 浮点乘，设计坐标里 1px 一行的 band 会错开 ≤1/256 像素漏出细缝；
   `1.0001` 是为了让定点落到 4096 而不是被截到 4095。

### 4.1 描边容器：上下必须同一个整像素厚度

描边（rim）与填充共用同一套 band。`rim * S` 常带小数（3 × 0.857 = 2.57），若按设计坐标
分别判上下窗口，一侧进 3 行、另一侧只进 2 行 —— 底部描边比顶部细一档，看着还是「底边
不对」。改成先取整再上下共用：

```lua
local rim_px = math.min(math.floor(H / 2), math.max(1, math.floor(rim * S + 0.5)))
local inner_h_dev = H - rim_px * 2      -- 内圈窗口 [rim_px, H - rim_px]
```

历史坑（两代）：第一代把内圈高度写成外框高度（`h - ui` 应为 `inner_h - ui`），填充会
一路盖掉整条底部描边；第二代按设计坐标判窗口，于是出现上面的 3/2 不对称。

## 5. 代价与开关

- 填充率 ×4（2×2）。桌面 dpr=1 → 2×；dpr=3 的手机按原生 3×，不再往上抬。
- `?pvz_ss=1` 回到 1×（A/B 对照）；`?pvz_ss=0` 只是不 override dpr（屏幕本身 dpr≥2 时
  与默认无差别）；`?pvz_ss=N` 强制倍数，上限 4。
- 只对 `__EMSCRIPTEN__` 生效，native 保持 1×。

## 6. 怎么确认真的生效

```js
const c = document.querySelector('#canvas')
({ w: c.width, h: c.height, cw: c.clientWidth, ch: c.clientHeight, dpr: devicePixelRatio })
// 期望 w === cw * dpr，例如 { w: 1646, h: 908, cw: 823, ch: 454, dpr: 2 }
```

再确认两件事：版面是否仍等比留边（缩放比按 framebuffer 算，不能裁切）；点击是否命中
（鼠标坐标、resize、绘制三者必须是同一套像素）。

## 7. 给上游的建议

如果 soluna 想内置这条路径，最小改动是给「坐标空间语义」一个开关，而不是让每个项目打补丁：

- `main.game` 增加类似 `dpi_mode : logical | physical`（或 `sapp_desc` 里加字段），
  `physical` 时 `get_app_info` / `render_target_swapchain` / `get_xy` 全部按 framebuffer 像素；
- 同时把 `init_desc` 对 `high_dpi` 的覆写做成显式（现在「C 侧设了、Lua 又改回去」很难排查）；
- 若将来支持 MSAA：`util_make_pipeline` 建 pipeline 时同步
  `desc->sample_count = sg_query_desc().environment.defaults.sample_count`，否则 WebGPU 下
  会撞 `VALIDATE_APIP_SWAPCHAIN_SAMPLE_COUNT`。

## 8. 相关文件

| 文件 | 作用 |
| --- | --- |
| `patches/soluna/0004-web-highdpi.patch` | `entry.c`（high_dpi + get_app_info）、`render_target.c`、`appevent.h` |
| `website/src/main.ts` | `devicePixelRatio` override / `?pvz_ss` 开关 |
| `src/ui/theme.lua` | `plan_bands` / `span` / `rim_px` / `DRAW_SCALE_FIX` |
| `tests/ui.lua` 第 9 组 | 多比例下断言「填充不侵入上下描边带且上下等厚（设备像素）」 |

验证：`make test` / `make verify` 全绿；补丁在干净 `3rd/soluna` 树上 `git apply --check` 通过。

## 附：可直接贴到讨论区的回复

> 我在自己的 soluna 项目（PVZ 复刻，wasm + WebGPU）里刚踩完这个问题，结论是 **MSAA 没用，
> 要走「放大后备缓冲 + 把所有坐标换成物理像素」的等效 SSAA**。
>
> 1）先排除 MSAA。Web 端编译时用了 `--use-port=emdawnwebgpu`，sokol 选的是 `SOKOL_WGPU`；
> `sample_count` 转成 `attrs.antialias` 的那条路只在 `SOKOL_GLES3` 分支。就算真开 MSAA，
> 自绘的圆角横条边界刻意对齐整数像素，4 个子采样点判定一致，resolve 后不变。另外要开的话
> 得让 `util_make_pipeline` 跟随 `sg_query_desc().environment.defaults.sample_count`，
> 否则 `sg_apply_pipeline` 报 `VALIDATE_APIP_SWAPCHAIN_SAMPLE_COUNT`。
>
> 2）`high_dpi = true` 是必要的，但**只做这个不够**。soluna 默认把 Lua 尺寸、投影、
> 鼠标坐标都折回逻辑(CSS)像素（`get_app_info` 除 `sapp_dpi_scale()`、
> `render_target_swapchain` 除 dpi、`get_xy` 再除一次）。画布大了，但几何还是按 CSS 像素
> 切，等于 1× 的矢量图放大 2 倍看。要让 `get_app_info` / `render_target_swapchain` /
> `appevent.h` 的 `get_xy` 统一用 framebuffer 像素，缩放比才会从 0.42 变成 0.857。
>
> 3）还有个隐藏坑：`sokol_main()` 里设的 `d.high_dpi` 会被 Lua 的 init 回调覆盖
> （`soluna.api.init → soluna_app.init_desc(desc, settings)` 按 `main.game` 的默认值写回
> false）。要么在 `main.game` 写 `high_dpi : true`（native 会一起开），要么在
> `init_settings()` 之后、`return d` 之前再赋值（我是后者，`#if __EMSCRIPTEN__` 包住）。
>
> 4）几何侧别省：横条切在整设备像素、相邻行共用 y、左右沿按覆盖率给 alpha，再套一层
> `batch:layer(1.0001 / S)` 抵消 1/256 定点截断，否则放大后仍会看到细缝和忽粗忽细的描边。
>
> 站点壳那边把 `devicePixelRatio` 抬到 ≥2（我的实现里 `?pvz_ss=1` 可以回退对照），
> 效果就是 823×454 的窗口用 1646×908 渲染再缩回，圆角台阶从 1 CSS px 变成 0.5。
> 代价是填充率 ×4；所以我只给 wasm 开，native 保持 1×。
>
> 如果上游愿意内置，建议加一个「坐标空间语义」开关（logical / physical），把
> `get_app_info`、`render_target_swapchain`、`get_xy` 三处一起切；另外 `init_desc` 覆盖
> `high_dpi` 这件事最好显式化，太容易误判成「sokol 没生效」了。
