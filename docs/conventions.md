# 工程规范

代码与本文冲突时，先改其中一边，不要留两套说法。

## 1. 运行模型

- soluna（Sokol + ltask）单线程渲染循环，Lua 5.5。所有 IO 必须**非阻塞 + 每帧推进**，
  禁止在 `update(dt)` 里等待网络、文件或锁。
- 逻辑固定 60Hz；`src/core`、`src/data`、`src/battle`、`src/modes` 不 `require "soluna"`，
  保证能用 soluna 自带 Lua（`make host-lua`）无头测试。
- 桌面平台为 macOS / Linux / Windows，Android 通过 luamake 调用上游 NDK 目标，
  项目只构建 extlua 模块与 APK，不维护 CMake 或引擎启动桥。Web 试玩壳加载预构建的 wasm。

## 2. 目录与依赖

| 目录 | 放什么 | 不放什么 |
| --- | --- | --- |
| `src/` | 运行时 Lua（场景、逻辑、渲染、UI、网络） | C/JS、生成物 |
| `clibs/` | 自有 C 模块：`tls`、`lsocket`、`netjs`、`pvzmat` | 上游源码、Lua |
| `3rd/` | submodule：soluna / lsocket / mbedtls / jsonlua | 我们写的代码 |
| `patches/` | 对上游的本地补丁 + 说明 | 成品代码 |
| `platform/web/` | wasm 试玩壳 | 引擎/游戏源码 |
| `platform/android/` | luamake 自有模块构建、APK 打包和 Activity | 引擎启动桥、通用游戏逻辑和素材副本 |
| `platform/branding/` | 各平台共用的应用图标 SVG 和 PNG | 游戏运行时素材 |
| `website/` | 官网首页、介绍与下载入口 | 试玩运行时源码 |
| `assets/` | 美术原画、音频、字体和证书 | 图集、截图和构建缓存 |
| `data/` | 配表快照 | 生成物 |
| `gen/` `build/` | 管线生成物（不入库） | 手写文件 |
| `tools/` `tests/` `docs/` | 脚本、测试、文档 | 运行时依赖 |

依赖方向单向：`core ← data ← battle ← modes ← scenes ← app`；
`net` 独立，`view` / `ui` 依赖 `core` 与 soluna。

## 3. Lua

- **制表符缩进**，UTF-8 无 BOM；模块返回表，私有函数 `local`。
- 对象用 `M.new(...)` + `setmetatable`；每帧入口叫 `update(dt)`。
- 错误返回 `nil, err`，不随意 `error()`；不可恢复的初始化错误才抛。
- 注释写「为什么」，中文，密度对齐相邻代码。
- 禁止全局变量；`require` 从工程根写：`require "src.net.socket"`。
- 避免每帧分配大表或循环拼字符串；用 buffer 表 + `table.concat`。
- 时间、随机、外部 IO 要可注入（如 `http.new{ now = ... }`），否则无法测。

### UI / 文案 / 字体

- 固定文案走 `src/ui/i18n.lua` 的 `i18n.t`，中英同时改；植物/僵尸名用 `i18n.unit_name`，
  关卡名用 `i18n.level_name`。
- 字体先找系统字体（`config.font.families`，zh/en 同一组 CJK 候选），再回退
  `build/fonts/NotoSansSC-Regular.ttf`；不要写死某个 ttf 路径。切语言后必须
  `text.init(fonts.load(lang))` 并清 label 缓存。
- 文案只用 Noto Sans SC 覆盖的字符：不要 emoji、`⌊⌋` 等技术符号；取整公式用 `[]`，
  删除 `U+200E` 等不可见控制符，否则 `make font` 报缺字。
- 改完文案必须重跑 `make font`：`build/fonts` 是构建期的字符子集，不会自己跟着变。
  门禁 `make audit-font`（`tools/subset_font.py --check`）比对产物 cmap 与当前文案，
  缺字会打印来源文件；线上表现是「新加的那个字变方框」，其余字正常。
- 字库在 MEMFS 内沿用固定路径，正式构建的 HTTP URL 带内容哈希，可以长缓存。
  `--dev` 每次从工作区直接读取字体。
- UI 独立自绘：菜单/选关/设置/HUD/进度条统一走 `src/ui/theme.lua`
  （软陶立体风，使用苔绿背景、木框、奶油色卡面和叶绿主按钮，明暗分层由 `src/ui/clay.lua` 绘制）。
  保留绿色背景，内容面板也避免大块白底；不引用客户端 UI 切片。
- 设置页的横版/竖版选择落 `settings.display_mode`，旧档默认横版；窗口变化不覆盖选择。
  视口与逻辑棋盘分离，重排在帧任务中完成，战斗设置压栈返回同一个已暂停的世界。
  竖版战斗覆盖全部模式（普通 / 传送带 / 我是僵尸 / 诸神 / 冒险 / 联机），横竖版共用同一套
  逻辑命令：同输入必须得到同一个世界结果（回归 `tests/portrait_parity.lua`），弹窗交互
  回归在 `tests/portrait_overlay.lua`。方向匹配美术（植物朝上、僵尸朝下）走现有图集与流式分包链：
  从 `assets/art/` 生成 `build/clay/fx/facing/<实体>_<up|down>.png`（管线打成 `fx_facing_*`），映射写
  `src/data/facing.lua`，`src/view/facing.lua` 启动时注册；`src/view/actors.lua`
  在竖版（`projection` 存在）按同一套落点口径替换外观。僵尸**受伤后仍用方向图**：
  掉臂（本体血量低于 2/3，几发豌豆就触发）与掉防具在分层图里画不出来，但竖版僵尸
  几乎一进场就在挨打，一旦掉臂就退回侧视骨架，后半辈子都是侧视图、也丢掉分层动作；
  只有死亡、机器、撑杆/跳起/被扔这类方向图根本表达不了的形态才退回骨架
  （`src/view/actors.lua` 的 `facing_intact`）。缺方向图的实体仍是侧视骨架占位，
  `Actors.facing_placeholder` 会标出来。
  - 分包：方向图跟**实体自己的包**走（`tools/atlas_plan.py` 把 `fx_facing_*` 并入该实体
    的部件组），不能塞进公共 `battle_00`——否则每关都多背一整页，还会把必须随第一包
    加载的割草机/清洁车挤到 `battle_01`（`tests/content.lua` 会拦住）。
  - 尺寸：植物/僵尸在横版就统一归一到 `plant_h`/`zombie_h`，方向图同口径；
    但**平台层（`layer = Lily/Pot`）必须走 `Actors:height_for`**，否则睡莲在竖版会比横版高约 24%。
  - 新增映射必须同时补图，并重跑 `make assets` **和 `make rigs`**：图集重排会改 sprite id，
    只跑 `make assets` 会让 `gen/rigs` 拿着旧 id，割草机/骨架直接画不出来。
  - 动起来：方向图不是整张贴出去，而是先由 `tools/facing_layers.py` 按「行宽谷底」（脖子、腰、
    茎）切成 2~3 层，产出 `build/facing/<实体>_<朝向>_l<层号>.png` 与
    `gen/data/facing_layers.lua`（每层的挂点 / 父层 / 动画参数）；运行时
    `src/view/facing_rig.lua` 按父子关系做仿射，待机/行走循环由每层的 sway/bob/squash
    正弦参数驱动，射击/啃咬借侧视骨架的状态进度再叠加一次前冲。找不到接缝的整块角色
    （坚果、花盆等）不切层，用静态方向图按整身参数摆。
    - 层图与静态方向图同包（`fx_facing_<实体>_<朝向>_l<层号>` 也归该实体自己的包），
      `make assets` 会先跑切层再打包；任何一层没装上时整套层都不画，退回静态方向图。
    - 接缝位置不对的实体在 `assets/art/characters/facing_layers.json` 里覆盖：`seams` 给行号、
      空数组表示强制不切层，`split_legs: true` 才拆左右腿（默认不拆，正面视角两腿在胯部
      粘连，硬切会留一道裂缝）。改切层后必须重跑 `make assets`（层图要进图集）。
    - 门禁：`tests/portrait_gates.lua` 第 8 组要求层的挂点/角度随时间变化、摆幅 < 20°；
      第 1 组的「角色不旋转」也只拦 ≥ 20° 的大角度（分层摆动几度是正常动作）；
      第 9 组要求掉臂/掉防具的僵尸仍画方向图、只有死亡这类形态才回退骨架；
      第 10 组拿真实切层表 + 真实 `facing_rig` 把**每条**映射采整个周期的 8 个相位，
      要求都画出来且姿态不是常数（没有切层表、或参数被写成 0 会 FAIL），并要求没有任何一条
      映射的摆幅超过 20°。采样必须是多个相位：整块僵尸是 `wave=1` / `freq=2`，
      t=0 与 t=period/4 都落在 sin 的零点，只比这两帧会把「在动」误判成「不动」。
    - 摆幅在 `tools/facing_layers.py` 的 `anim_params` 里定：子层角度是累加的（父层 + 自身），
      三层角色最坏情况是 base+body+head，三者之和必须留在 20° 以内。早期版本摆幅只有一半，
      实测花盘质心只摆 ±1.5 像素、肉眼几乎看不出在动，后来加大到现在的值。
  - 门禁：`tests/portrait_gates.lua` 第 6 组要求每条映射的精灵（含层图）都在图集里、且拿真实
    实体画一遍真的被画出来（改错名字/朝向会 FAIL）；第 7 组要求平台层方向图与横版同大。
  - 现状：已登记 103 条映射（102 张方向图），按 297 关刷怪次数算覆盖僵尸约 89%、
    植物出现次数约 60%；其余仍是侧视占位，全量方向美术未补齐前不要把竖版写成「已完成」。
  - 抠底：方向图必须抠成透明底（僵尸图按品红程度抠掉带光晕的底，植物图按四角取样抠平底，
    尺寸分别归到 364 / 320），装图后必须重跑 `make assets` + `make rigs`；
    素材指纹变了还要跑一次 `make assets-update`，否则 `make verify` 的 audit-assets 会 FAIL。
  - 竖版 toast 提示带走入口区那条带子（y=220，`src/view/portrait_battle.lua`）：原先画在
    `hud.top - 66` 会盖住防线那一排的割草机；现在 toast 出现时入口提示带整条让位，防线与
    战场末行都不被压（带高 54，落在 220..274，战场从 284 开始）。改位置前先确认这两条。
  - 掉落物（化肥/金币）走 `WorldView:equipment_position`：竖版把棋盘 x 映射成屏幕 y，防线在
    战场下沿之外，被割草机推到房子一侧（棋盘 x < `b.left`）的掉落物会投影到卡牌栏底下，
    既看不见也点不到。现在按 `p.cw*0.5` / `p.ch*0.5` 内边距夹回战场内侧，绘制与拾取
    （`View:mouse_button` 的 56 设计像素手势 + `do_cmd { k = "pick_machine_fragment" }`）
    都调这同一个函数；改投影或战场尺寸时必须一起复核这条夹取，否则掉落物会重新消失。
  - 入口区的名称带（174）与提示带（`hint_band` / `lesson_panel`，220）必须画在实体**之后**
    （`src/view/portrait_battle.lua` 的 `View:draw`，在 `field_clip` 复位之后、`self.hud:draw`
    之前）：入场僵尸会压过这两条带子的文字，正文对比度会掉到 4.5:1 以下。
  - 验收要覆盖五/六/七路：全目录 297 关里只有 1307「阳光杨桃」是 7×10，它不在「精选挑战」
    的 featured 列表里，也不在「旅行」（诸神）里；`?pvz_scene=battle&pvz_stage=1307` 直进
    实测无效（仍停在主菜单）。可用入口是图鉴的示例关卡：
    图鉴 → 第 5 页 → 「土豆小喷菇」（`PotatoPuff`，`find_example` 命中 1307）→「游玩此关」。
- 竖版布局口径只写在 `src/view/portrait_metrics.lua`（设计画布 900×clamp(1600,2160)、卡牌栏高 448、
  战场视口 x=36/y=284/w=828/下沿留 352），视图与门禁共用同一组数字，改布局必须改这里。
- 全屏自绘界面的坐标一律读 `src/core/screen` 的 `design_w/design_h`（`Canvas:resize` 写入），
  不要写死 `config.design`（那是横版 1920×1080 常量）：竖版设计画布是 900×1600~2160，
  写死会把整块面板画到画布外，玩家只看到草坪。资源加载进度界面（`src/ui/progress.lua`）
  按画布自适应（横版 920×392、竖版 ≤828 宽并加高、进度条加粗），几何按画布尺寸缓存。
  `src/app.lua` 的 `App:activate` 在 gate / pending 分支先 `configure_canvas(scene)`，
  否则等待资源时进度界面还停在上一场景的版式上。回归在 `tests/display.lua`。
- 竖版页面标题区统一走 `theme.text_band` 轻量标题带：元游戏页由 `meta_common` 的
  `scene.title_band` 提供，不再压 200 高的深色页眉；首页 / 选关 / 选卡 / 设置本来就是这套。
  空态、提示这类平时不触发的分支也要跟着版式走（例如选关页空列表的「暂无内容」）。
- 竖版点格交互是「点卡选中、点格种植；预览跟手、松手确认、取消区取消」
  （`src/view/portrait_battle.lua` 的 `View:mouse_button`）：按下即出落点预览（触屏按下前
  `src/app.lua` 会先补一次 move，长按不动也能看到预览），松手落在哪一格就按哪一格结算——
  **不要求松手格等于按下格**（旧实现那样写会让跨格拖动静默什么都不做，与 Spec 的「松手确认」不符）。
  松手落在战场外一律取消本次落子（此时预览已消失）；落进底部卡牌栏（`PortraitHud:cancel_zone`，
  与卡牌栏共用同一组几何）连选中一起清掉。卡牌栏横向滑动与拖放种植用 30 设计像素手势阈值区分
  （`src/ui/portrait_hud.lua`）。回归在 `tests/display.lua`：旧逻辑下「拖动后按松手那一格种植」
  「松手落在取消区不种植并清选中」两条会 FAIL。
- **触达尺寸按屏幕逻辑像素验收**（Spec：至少 44、优先 48），不按设计像素：
  - 兜底在 `src/ui/touch.lua` 的 `Touch.min`（设计像素），由 `src/app.lua` 的 `configure_canvas`
    按当前 scale 换算：竖版目标 48、横版目标 44，并各带一个上限（竖版 120 = 360×800 恰好 48，
    横版 66 = 1280×720 恰好 44）。上限是版式能吸收的最大行高，封顶保证更小的窗口仍然可操作。
  - 按钮：短边不足就以中心为基准长大（画面与命中区一致，不做看不见的命中区）；
    滑条：命中区上下外扩；链接：高亮条与命中区一起长高。设置页横版版式按行高重排
    （`src/scenes/settings.lua` 的 `landscape_rows`），行距把卡片余量平均分掉。
  - 门禁 `tests/touch_targets.lua`：遍历全部场景的 Button / Slider / Link，
    竖版 360×800 要求 ≥48 CSS px、横版 1280×720 要求 ≥44 CSS px，并要求触达区之间不重叠
    （列表项按列表视口裁剪后再比）；横版手机 800×360 只验不重叠并打印实际尺寸。
  - 横版战斗 HUD 的命中框不是 Button（暂停 / 工具 / 卡），走 `src/ui/hud.lua` 的
    `Hud:hit_box_of`：工具两排统一 66 设计像素高（上排 8..74、下排锤子/金币 78..144），
    下沿不越过最紧的棋盘上沿（屋顶 grid.y=144），否则会抢掉第 1 行格子的点击；
    `Hud:touch_boxes` 把这些框列给门禁。门禁额外用屋顶关（stage 1359）强制算上四个工具，
    要求不压格子、不重叠、不小于 44 CSS px。
  - 已知缺口：比验收视口更小的窗口达不到 44（横版手机 800×360 实测最窄 22 CSS px），
    1920×1080 的横版设计画布在那里只有 scale 0.333，要另一套响应式横版版式才能补上。
- Web 站点壳的「已选择横版/竖版」提示条（`platform/web/src/style.css` 的 `#rotate`）必须
  `pointer-events: none`、只有两个按钮可点：它盖在画布顶部（竖版状态条与暂停按钮就在下面），
  Spec 要求方向锁失败或不匹配时「可提示旋转设备，不阻塞游戏」。
- Spec 的扩展门禁在 `tests/portrait_gates.lua`：角色方向自然（角色绘制全程不带旋转、植物只用 up、
  僵尸只用 down）、相邻格可辨（地砖与悬停高亮不越格）、点格准确（每格四角内缩 1px 映射回同一格）、
  卡牌无遮挡（战场与裁剪矩形都不得进入卡牌栏）、实际配色对对比度 ≥4.5:1。
- 画在草坪背景上的文字必须先垫 `theme.text_band`：草绿太亮，浅字直接压只有 2.7:1、
  深墨字只有 3.8:1，都到不了 4.5:1；垫带后浅字约 6.5:1。
- 静态 quad 在 `enter`/构造期建一次，禁止在 `frame` 里 `quad.quad(...)`；
  圆角形状按窗口比例懒建。新增自绘 quad 同步 `tools/manifest/visual_baseline.txt`。
- 圆角/胶囊用 `theme.chunk` / `pill` / `frame` / `card` / `bar`，不要在控件里自己拼 quad。
- 默认走片元 SDF（`clibs/pvzmat` 的 `rrect`）：一个形状 = 1 个 quad，半径/描边按同一
  坐标空间取整，覆盖量在片元里解析算，边缘与缩放、超采样无关。拿不到材质（单测 /
  没编 pvzmat / `PVZ_UI_SDF=0`）时退回逐行横条：按整窗口像素切、相邻 band 共用 y 边、
  在 `layer(K = 1.0001 / S)` 里画，`ROWS_PER_DESIGN_PX = 4` 不要调小，圆弧左右沿补
  1px 覆盖率边条。两条路径尺寸口径一致，换比例只重建一次。
- 描边用同一个形状（`round_rect` 的 `opts.rim`），`rim_px = round(rim*S)` 上下共用、
  内圈窗口 `[rim_px, H - rim_px]`；不要按设计坐标分别判上下（底部描边会细一档）。
- 超采样：`main.game` 的 `high_dpi : true` + 站点壳抬 `devicePixelRatio`
  （`?pvz_ss=1` 回退）。坐标空间保持上游语义（设计 → 窗口像素）：圆角是解析覆盖、
  不被像素量化，所以**不要**再为它去改 `get_app_info` / `render_target_swapchain` /
  `get_xy`；也不要改回 `sample_count = 4`（MSAA 对整数像素边界的横条无效）。
- 外部材质的 `bindings` 只存裸句柄：材质工厂里新建的 view/image 必须挂到返回表上
  （`keepalive`），否则 GC 的 `__gc` 会 `sg_destroy_view`，整批绘制静默消失。
- 不要在形状内部加白色/浅色高光条；层级用留白、细边线与颜色档位，不使用硬投影。
- 调色板按 WCAG 2.1：正文 ≥4.5:1、非文字元件 ≥3:1；状态不能只靠色相，
  走亮暗（反底/描边）。进度条轨道用 `header`，不要用 `mint_hi` / `cream` / `mint_lo`。

## 4. C 模块（`clibs/`）

- 一个模块一个目录：实现 + `*_extlua.c` 包装 + 需要时附 README。
- extlua 包装导出 `extlua_init`，调 `luaapi_init()`，注册 `soluna.<module>`；
  不依赖引擎导出 `lua_*` 符号。
- 内存谁分配谁释放；跨 Lua 边界的字符串一律拷贝；JS 桥返回的指针由 C 侧 `free`。
- userdata 同时实现 `__gc` 与 `__close`。
- 读缓冲、队列、消息体必须有上限（网络层：outbox 256KB、`max_body` 32MB）。
- 错误分类（`network` / `tls_protocol` / `tls_verify` / `tls_config` / `protocol`），
  不可重试的错误要让上层能识别。
- C 层不阻塞、不睡眠、不回调业务 Lua（除约定的 `close`）。

## 5. 网络契约

- 统一 transport：`status` / `recv` / `try_send` / `close`，外加
  `error` / `error_kind`；TLS 与明文同契约，协议层不感知。
- 协议层每帧 `update`，禁止等待；连接池、重试、重定向、超时都在 Lua 层。
- 安全默认：TLS 强校验 + 内置 CA；`insecure` 必须双开关；拒绝托管请求头；
  拒绝冲突 `Content-Length`；`https → http` 不跟随。
- 新增协议行为必须同时补 `tests/net/*.lua`、`tests/ws.lua` 或 `tests/net/web.lua`。

## 6. 资源与生成链

游戏源资源统一放在 `assets/`。美术按用途归档，同一角色的横竖版原画放在一起。

| 目录 | 内容 |
| --- | --- |
| `assets/art/characters/` | 角色立绘、方向图、关节和切层配置 |
| `assets/art/actions/` | 角色动作与状态帧，包括倒地姿势 |
| `assets/art/scenes/` | 地图底图、水面和地形 |
| `assets/art/effects/` | 弹丸、命中与粒子特效 |
| `assets/art/items/` | 工具、装备、货币和清场车辆 |
| `assets/audio/` | `bgm/` 背景音乐和 `sfx/` 音效 |
| `assets/fonts/`、`assets/tls/` | 字体源文件、证书和相应许可 |

构建流程从 `assets/art/` 读取原画，在 `build/clay/` 中准备切片和骨架。
发布包使用 `build/atlas/` 与 `gen/` 中的生成物，原画不随包分发。
平台图标仍由 `platform/branding/` 管理。

- `main.game` 是 datalist（`key : value`），值里不能有未加引号的空格。
- `.dl` 清单由 `tools/atlas_plan.py`、`pack_audio.py`、`export_rig.py` 生成，不手改。
- 图片只支持 PNG；音频用 ogg，上游 soluna ≥ `e4a9430` 已编入 stb_vorbis
  （格式矩阵见 `docs/engine-notes.md`）。
- 运行 `make data assets rigs`，由 Make 确保图集先于骨架生成。`export_rig` 读
  `build/atlas/entity_bundles.json` 决定包名，顺序反了 `gen/rigs.lua` 会是旧包名。
- 原画放入 `assets/art/`，由 `tools/clay_preview.py` 使用 ImageMagick 切图。更新 `tools/manifest/clay.json` 的 `sources` 后运行 `make assets-update audit-assets`。
- 素材/配表改动走 `tools/` 脚本；保持 `docs/apk-manifest.json` 与 `data/SOURCE.json` 可追溯。

## 7. 测试

| 命令 | 覆盖 |
| --- | --- |
| `make test` | 纯 Lua 逻辑 + JSON，无 IO（内容、IZ 构建、帧同步、UI、音频） |
| `make host-lua` | 编 `build/bin/lua`（soluna 自带 5.5，供所有宿主测试） |
| `make test-http` | URL/报文纯函数 + 本地 echo server |
| `make test-ws` | RFC6455：分片、控制帧、大包、背压、心跳 |
| `make test-tls` | 自签 CA：https/wss、证书失败、降级拦截 |
| `make test-hub` | 调试 hub 的 HTTP 端点与 WS 链路 |
| `make test-web` | Web 桥 Lua 适配层（假 `soluna.netjs`） |
| `make test-match` | 房间服协议 + 双 Lua 客户端对打 300 帧 |
| `make autotest` | 窗口内跑关，读 `[STATE]` 断言 |
| `make verify` | 交付前门禁（`test` + 各 audit + `test-match`） |

- 新行为先写用例；修 bug 的用例要能在旧代码上复现。
- 测试服务器统一放 `tools/`（`http_echo_server.py`、`ws_echo_server.py`、`debug_hub.py`）。
- 改网络/渲染必须跑全量。

## 8. 确定性四条（帧同步 / 回放）

`src/battle/` 的任何改动都要满足：

1. **步长固定**：只按整帧推进，逻辑层不读真实时钟、帧率、`os.time()`、`math.random()`。
2. **随机只看关卡 seed**：全部走 `World.rng`；新随机源加到 `World` 上。
3. **遍历顺序固定**：世界数组按 `ipairs` 处理；哈希/比对同序，不遍历 `pairs`。
4. **只经由命令改世界**：输入走 `Host:submit(cmd)` → `lockstep` → `Host.apply_cmd`；
   直接改 `world` 只能用于 `PVZ_LEGACY_BATTLE=1` 排查。

取证：`tests/host.lua`（同 seed 同命令 → 同哈希、卡帧、回放）与
`tests/match/lua_dual.lua`（真 WS 双开 300 帧）。

## 9. 文档与 Git

- `docs/` 一题一文：规范（本页）、引擎约束（engine-notes）、网络（network）、
  流式资源（asset-streaming）、历史问题（issue-*）。路径、命令、协议变更当次提交更新。
- 分支 `main`；提交信息 `type(scope): 中文摘要`，type 取
  `feat|fix|refactor|test|docs|chore`。
- 生成物与本地产物不入库：`gen/`、`build/`、`.shots/`、`platform/web/public/{game,runtime}`。
- submodule 只改指针，不改内容；上游修复后删补丁并同步 `patches/*/README.md`。
- 不提交私钥、token、`.env`；只提交公开的 CA bundle。

## 10. 已知例外

- DNS 解析在 `lsocket.connect` 内同步（纯 IP 走 `AI_NUMERICHOST` 不解析）；
  正式联网前需预解析或换异步方案。
- Web 没有原生 TCP：HTTP/WS 走浏览器消息桥，协议实现分叉为 `webws` / `webhttp`。
- TLS 不做 OCSP/CRL、SPKI pinning、客户端证书；吊销不在范围内。
