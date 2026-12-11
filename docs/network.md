# 网络层

目标：单机与联网共用一套「命令 → 权威世界 → 快照」路径，调试通道是网络层的一个命名空间，
而不是独立系统。传输层按两条通道设计：

- **WebSocket / WSS**：高频双向，战斗命令与状态快照的主通道（已落地，TLS 见下）。
- **HTTP/1.1 / HTTPS**：低频请求-响应，登录、拉配置、上传回放、调试 REST（已落地，TLS 见下）。

两者共用 `src/net/socket.lua` 传输底座与同一套消息语义，不引入第二套 IO 模型，也不对外
暴露裸 TCP/UDP 接口。明文与 TLS 只是 transport 的两种实现，HTTP/WS 协议层不感知。

## 分层

```
目录约定：3rd/ 只放 vendored 上游，我们自己的 C 模块与包装放 clibs/（对齐 soluna_examples
的 clibs/extlua 形态），website/ 是预构建运行时的站点壳，不参与编译。

src/net/socket.lua       传输底座：native 用 lsocket（可选 TLS）；Web 端没有 socket，走消息式 netjs 桥
clibs/tls/tls.c          TLS transport：mbedTLS 非阻塞握手 / 读写 / CA / 主机名校验
3rd/mbedtls              mbedTLS submodule（v3.6.8，Apache-2.0）
clibs/tls/tls_extlua.c   extlua 包装：注册 Lua 模块 "soluna.tls"
assets/tls/cacert.pem    内置 Mozilla CA bundle（certifi，随包分发）
src/net/url.lua          URL 解析：ws/wss/http/https 共用一份
src/net/http_msg.lua     纯函数：请求序列化 + 响应报文解析（无 IO）
src/net/http_conn.lua    一条连接的生命周期：握手、收发、keep-alive 复用
src/net/http_client.lua  调度：并发、队列、重试、重定向、取消、统计
src/net/websocket.lua    RFC6455 客户端（握手 / 帧 / 掩码 / 分片 / ping-pong / close）
src/net/webws.lua        Web 端 WS 适配：浏览器原生 WebSocket（消息语义，不解析帧）
src/net/webhttp.lua      Web 端 HTTP 适配：浏览器 fetch（并发 / 超时 / 取消 / 统计）
clibs/netjs/soluna_netjs.c  wasm side module：EM_JS 桥 + C 侧原子队列，注册 Lua 模块 "soluna.netjs"
clibs/pvzmat/web_init.c     wasm side module 的统一 extlua_init（材质 + 网络）
3rd/jsonlua               JSON 库 submodule（actboy168/json.lua，MIT，RFC 8259），require "3rd.jsonlua.json"
src/net/client.lua       通用 WS 客户端：自动重连 + 心跳 + JSON 分发（native / Web 共用）
src/net/debug_client.lua 调试业务：上报 state、接收 cmd、回 ack（固定 WS）
```

HTTP 四件套与调试 hub 的 HTTP 端点已落地：`make test-http` 跑纯函数单测 + 本地 echo
server 集成，`make test-hub` 跑 hub 的 HTTP 端点与 WS 双向链路。TLS 由 `make test-tls`
覆盖 https/wss、证书校验失败与降级拦截。Web 桥的 Lua 适配层（`tests/net/web.lua`）
有单测；浏览器侧（EM_JS + C 队列）必须经 emcc 构建，由 `make web-ext` 的产物与
Docker 启动日志验证（无 GPU 容器只能验到 `soluna.netjs` 加载成功）。
`debug_client` 按约定只走 WS，HTTP 端点面向 curl / CI / 浏览器。

`websocket.lua` 是非阻塞状态机，每帧 `update(dt)` 推进，绝不在主线程等待 IO：

```lua
local c = require("src.net.websocket").new("ws://127.0.0.1:9527")
c:update(dt)              -- connect → handshake → 读帧 / 发 pong
if c:state_name() == "open" then
	c:send("hello")
end
for _, msg in ipairs(c:poll()) do ... end
```

`send` 只在 `open` 后接受；未 open 返回 `nil, state`，不把数据帧提前塞进握手 outbox。
WS 输出缓冲上限 256 KB，控制帧 ping/pong/close 由 `update` 自动处理。
`ws.new` 选项：`timeout`（握手，默认 10s）、`ping_interval`（默认 0 关闭）、
`max_message`（默认 8 MB）、`ca_file` / `insecure`（仅 wss）。握手响应必须带
`Upgrade: websocket`，头累计超 64 KB 直接失败；`ping_interval > 0` 时，连续 3 个 interval
收不到任何字节（含 pong）按 `ping timeout` 断线，黑洞网络不会永远停在 open。
超过 `max_message`、收到非法控制帧或保留 opcode（0x3–0x7）时直接进入 error；应用层长期
不 `poll()` 时，收件缓存累计超过 `max_message` 同样按 `inbox overflow` 断线，不无界增长。

## lsocket（3rd/lsocket）

- 上游 <http://tset.de/lsocket/>（Gunnar Zötl，MIT），以 submodule 引入镜像
  <https://github.com/cloudwu/lsocket>，pin `8e7752c5b06b889e2d7f91ebff769e0b2b70574d`。
- 不改 submodule 内容；本项目只额外维护一个包装文件 `clibs/lsocket/lsocket_extlua.c`。
- 我们用它的 TCP client 能力（`connect` / `select` / `recv` / `send` / `status` / `close`），
  WebSocket 与 HTTP 协议都在 Lua 层实现。Web 端没有原生 TCP：浏览器自带 WebSocket 与
  fetch，只能走消息语义，不能复用 `websocket.lua` 的帧编解码（见「Web 端桥」）。
- `src/net/socket.lua` 把 lsocket 的返回风格（`false` = EAGAIN、`nil` = 对端关闭）
  适配成统一的 `status / recv / try_send / close`。
- lsocket 只做非阻塞 socket（`O_NONBLOCK`），但 `connect` 内联了阻塞的 `getaddrinfo`
  （host 是纯 IP 时走 `AI_NUMERICHOST`，不解析）；也没有暴露 `setsockopt`，无法设
  `TCP_NODELAY`。这两点见 HTTP 章节的「DNS 与 TLS」。

### 引擎集成：extlua 外部模块（引擎零改动）

soluna 的 extlua 机制不要求引擎导出 `lua_*` 符号：`extlua/extlua.c`（由 `gen.lua` 生成）
为每个 Lua C API 提供本地替身，函数指针表由引擎 `external.c` 写入 `lua_getextraspace`，
模块在 `extlua_init` 里调 `luaapi_init()` 就能拿到。官方 `sample.so` 在 release 构建
（`-fvisibility=hidden`）下本来就可正常加载。

`clibs/lsocket/lsocket_extlua.c`（在 submodule 外）是包装层：导出 `extlua_init`，注册
`lsocket → luaopen_lsocket`。`make lsocket` 会把 `3rd/soluna/extlua/extlua.c` 一并编进
dylib，`nm -u build/lib/lsocket.dylib | grep lua` 为空，不依赖宿主导出任何符号。

`src/net/socket.lua` 的加载顺序：

1. `package.searchpath("lsocket", package.cpath)` 找 dylib（`build/lib/`）；
2. 游戏内（能 `require "soluna.extlua"`）：`package.loadlib(path, "extlua_init")`
   + `soluna.extlua.load(init)`，再 `require "lsocket"`；
3. 宿主 lua（`make test-ws`）：直接 `require "lsocket"`，用 `build/lib/test/` 里的普通 C 模块；
4. 找不到时降级（Web 端接 JS 桥）。

引擎保持上游 pin `899cca4`，已无本地补丁（#127 的 spritemgr 修复已进上游，见
[patches/soluna/README.md](../patches/soluna/README.md)）；`perspective_quad` 的
`scale_x/scale_y` 不再 patch 上游，而是派生到 `clibs/pvzmat/`。上游答复与排查结论见
[upstream-extlua-symbols.md](upstream-extlua-symbols.md)。

> 本机构建注意：若 `bin/sokol-tools-bin/bin/osx_arm64/sokol-shdc` 被系统 kill（未签名二进制
> 在部分 macOS 版本上会被 AMFI 静默杀），可临时用 x86_64 版本替代后构建：
> `cp bin/sokol-tools-bin/bin/osx/sokol-shdc bin/sokol-tools-bin/bin/osx_arm64/sokol-shdc`。
> 这属于本机工具链修复，不进 patch。

## TLS 传输（clibs/tls/tls.c）

TLS 只做传输层：它实现与 `socket.lua` 完全相同的字节流契约，`http_msg` / `http_conn` /
`http_client` / `websocket` 不感知加密，也不为 TLS 复制一套协议状态机。

```
raw TCP (lsocket) → Wrap (status/recv/try_send/close) → tls.c → HTTP / WS
```

### 选型

- 后端选用 **mbedTLS 3.6.8**（Apache-2.0），以 submodule 固定在 `3rd/mbedtls`，pin `v3.6.8`。
- 不用系统 OpenSSL：macOS / Linux / Windows 的系统库版本、可执行文件依赖和证书库路径都不一致；
  vendored mbedTLS 让三端编出同一份行为，升级只改 submodule pin。
- TLS 只负责加密与证书校验，不做 HTTP/2、代理、cookie、连接池；这些仍在上层。

### 契约与生命周期

```lua
local socket = require "src.net.socket"

-- 推荐入口：TLS 由 scheme 决定，调用方拿到的仍是统一 transport
local sock = assert(socket.connect("api.example.com", 443, {
	tls = true,
	server_name = "api.example.com", -- 默认等于 host；证书按它校验
	ca_file = "assets/tls/cacert.pem", -- 可选，默认走下一节的查找顺序
	insecure = false,                -- 仅本地调试，见下
}))
```

- `TLS.wrap(transport, host, opts)` 接收 `socket.lua` 的 `Wrap`，再叠加 mbedTLS；不直接操作
  raw fd，因此 connect / select / DNS 仍只有一份实现。
- `status()` 负责推进握手：`mbedtls_ssl_handshake()` 返回 `WANT_READ/WANT_WRITE` 时保持
  `"connecting"`，完成才变 `"open"`；握手失败进入 `"error"`，不会阻塞主循环。
- mbedTLS 的 BIO 回调通过 Lua C API 调用下层的 `status/recv/try_send/close`：
  - 发送：C 侧维护加密发送缓冲（按需从 4 KB 翻倍增长），下层一次没写完就留到下一帧，
    `try_send` 返回 `nil, "again"`；
  - 接收：C 侧维护明文输入缓冲（同样按需增长），`recv` 返回 `nil, "again"` 表示暂时
    没有完整记录；
  - 对端 close / 证书 / 协议错误都会进入终态，终态后句柄可安全 `close()`（幂等）。
- 上层仍按 `http_conn` 的 `connecting → sending → reading` 推进；TLS 握手时间计入
  `connect` 阶段（默认 5s），不会额外增加一层超时。

### CA 策略

结论：**内置 CA bundle，不依赖系统证书库**。

- `assets/tls/cacert.pem` 是 Mozilla CA bundle（来自 certifi，146 张根证书，MPL 2.0，
  许可证见 `assets/tls/LICENSE.certifi`），随游戏一起分发，三端一致。
- 查找顺序：
  1. 调用方显式 `ca_file`（测试、私有 CA、企业内网）；
  2. 环境变量 `PVZ_TLS_CA`（部署时覆盖，不重新打包）；
  3. `assets/tls/cacert.pem`（相对当前工作目录）；
  4. 系统路径（macOS `/etc/ssl/cert.pem`、Linux `ca-certificates.crt` 等）作为兜底。
- 为什么不用系统库：mbedTLS 不读取 macOS Keychain / Windows 证书存储；Linux 发行版路径也
  不统一。内置 bundle 让「同一客户端版本 → 同一信任集」，升级 CA 是显式发版动作。
- 更新 CA：按 `assets/tls/README.md` 从 certifi 复制新的 `cacert.pem`，跑 `make test-tls`
  后随版本提交；运行期不联网拉证书。
- 后续可加 SPKI pinning（`opts.pin_sha256`）给自有服务端做二次校验；当前版本未实现。

### 校验与安全边界

- 默认 `MBEDTLS_SSL_VERIFY_REQUIRED`：校验证书链、有效期、主机名；SNI 使用 `server_name`，
  IP 地址按 IP SAN 校验。
- 最低 TLS 1.2，mbedTLS 默认可协商 TLS 1.3；ALPN 固定 `http/1.1`（HTTP/2 不在范围内）。
- `insecure = true` 必须同时设置环境变量 `PVZ_TLS_INSECURE=1` 才生效，并在 stderr 打印警告；
  两个条件缺一不可，避免业务代码误关校验。
- 错误分类：
  - `tls_verify`：证书链 / 主机名 / 有效期失败，**不可重试**；
  - `tls_protocol`：握手或记录层协议失败，**不可重试**；
  - `network`：TCP 关闭、发送失败等，交给上层按连接错误处理。
  `http_conn` 把前两类标成 `retryable=false`，不会对证书错误做退避重试。
- 不静默降级：`https` 请求失败就是失败，不会回退到 `http`；重定向从 `https` 指向 `http`
  时直接把 3xx 交给业务，不跟随。
- 认证 token 只走 `https`（本机调试地址除外）；token 不进日志、不进 state 快照。

### HTTPS / WSS 接入

- `http_client` 接受 `http` / `https`，默认端口 80 / 443；`http.new` 支持
  `tls_ca_file`、`tls_insecure`，单个请求也可传 `tls = { ca_file=..., insecure=..., server_name=... }`。
- 重定向：相对 / 同 scheme / `http → https` 允许，`https → http` 拒绝；跨 origin 时丢掉
  `Authorization` 并改写 `Host`。
- `websocket.new` 接受 `ws` / `wss`，`opts.ca_file` / `opts.insecure` 透传；WS 帧编解码
  完全复用 `websocket.lua`，TLS 只替换底层字节流。
- Web 端不变：浏览器 `WebSocket` / `fetch` 自己处理 TLS，`webws.lua` / `webhttp.lua` 不加载
  `tls`，也不读 CA 文件。

### 平台与构建

```sh
make tls          # build/lib/tls.<dylib|so|dll>（extlua 模块，注册 soluna.tls）
make tls-test     # 宿主 Lua 普通 C 模块（require "tls"），供 test-tls
make test-tls     # 自签 CA + https + wss + 校验失败 + 降级拦截
```

- macOS / Linux：`cc -shared`，无额外系统库；`nm -u build/lib/tls.* | grep lua` 为空，
  与 lsocket 一样不依赖引擎导出 `lua_*`。
- Windows（MinGW）：`NETLIB_EXT=dll`，额外链接 `-lbcrypt`（mbedTLS entropy）与 `-lws2_32`；
  证书路径默认按工作目录查找，工作目录不可控时用 `PVZ_TLS_CA` 指向绝对路径。
- 运行期只加载 `build/lib/tls.*`；未 `make tls` 时 `https/wss` 明确报
  `tls not found (run: make tls)`，不会退回明文。

### 已知限制

- 未配置 session cache / 恢复、OCSP、CRL、客户端证书、证书 pinning；需要时在 `tls.c` 的
  `conf` 初始化处扩展。
- DNS 仍是 lsocket 的阻塞 `getaddrinfo`（见 HTTP 章节）；TLS 没有改变这一点。
- 不支持代理、HTTP/2、HTTP/3；TLS 只解决「字节流加密 + 服务端身份」。

## HTTP/1.1 客户端

定位：低频、请求-响应型交互。和 WS 共用 socket 底座与 `url.lua`，但协议状态机、错误模型、
超时策略独立。**非目标**：HTTP 服务端、pipelining、HTTP/2、cookie jar、代理、gzip、缓存层。

### 模块职责

```
src/net/url.lua         ws/wss/http/https 解析；IPv6 方括号、相对 Location 解析
src/net/http_msg.lua    纯函数：拼请求、解响应（状态行 / 头 / chunked / body）
src/net/http_conn.lua   连接对象：connect → 一个在途请求 → keep-alive 复用
src/net/http_client.lua 对外入口：并发、队列、重试、重定向、取消、统计
```

为什么不按「单请求状态机 + 连接池」两层切：keep-alive 下**连接是长期对象、请求是短生命对象**。
把 `connecting` 塞进请求状态机，会让「同一连接连续跑两个请求」变成特例；而「拼报文 / 解报文」
是纯函数，拆出来才能不启 socket 就覆盖 chunked、trailers、畸形头等边界。

`websocket.lua` 的 `parse_url` 迁入 `url.lua`；WS 握手响应复用 `http_msg.lua` 的响应头解析。

### 传输底座契约（本次一并改掉）

`socket.lua` 只暴露非阻塞接口：

```
sock:status()        -> "connecting" | "open" | "closed" | "error"
sock:recv(max)       -> data | nil, "again" | nil, "closed" | nil, "error"
sock:try_send(str)   -> n(已写字节数) | nil, "again" | nil, "closed"
sock:close()
```

TLS 后端额外提供 `sock:error()` / `sock:error_kind()`（`tls_verify` / `tls_protocol` / `network`），
明文后端不要求实现；`http_conn` 只在方法存在时读取。

现有 `Wrap:send()` 内部「40 × `select(0.05)`」在渲染线程上最多阻塞 2 秒，是当前 WS 路径
就存在的隐患，**删除**。`websocket.lua` 改为每帧 `try_send` 刷 outbox，写不完留到下一帧；
outbox 设上限（256 KB），超限按背压断线并上报，主循环永不阻塞。

### 客户端 API

```lua
local http = require "src.net.http_client"
local json = require "3rd.jsonlua.json"

local hc = http.new {
	concurrency = 4,       -- 同时在途请求数（也是 socket 上限）
	idle_timeout = 30,     -- 空闲连接回收（秒）
	now = nil,             -- 可选：注入时钟，测试用（默认 os.time）
	tls_ca_file = nil,     -- 可选：CA 文件；nil 走 assets/tls/cacert.pem 等默认顺序
	tls_insecure = false,  -- 可选：仅本地调试，需 PVZ_TLS_INSECURE=1 配合
}

local id = hc:request {
	method = "POST",
	url = "https://127.0.0.1:9527/v1/cmd",
	headers = { ["content-type"] = "application/json" },
	body = json.encode { k = "spawn", kind = "ConeZombie", row = 2 },
	timeout = 5,           -- 总时限，须大于长轮询 wait
	idempotency_key = nil, -- 非幂等写要重试时提供
	tls = nil,             -- 可选：{ ca_file=..., insecure=..., server_name=... } 覆盖客户端默认
	on_done = function(res)  -- res.status / res.ok / res.reason / res.headers / res.body / res.url
	end,
	on_error = function(err) -- err.kind / err.stage / err.message / err.written / err.retryable
	end,
}

hc:update(dt)   -- 每帧一次：驱动连接、读写、超时、重试、派发回调
hc:cancel(id)   -- 排队中的出队；在途的关连接（不归还池）
hc:close()
hc:stats()      -- 在途 / 排队 / 空闲连接数、累计字节、重试次数
```

约定：

- 请求头的键入口统一小写化，上线时按规范首字母大写；响应头统一小写，重复头用 `", "`
  合并，`set-cookie` 单独保留数组。头表不接受 `host`、`connection`、`content-length`
  这类由客户端托管的字段，传入即报错（避免拼出歧义报文）。
- **不自动解析 JSON**：隐式 decode 会在主线程上放大 body（32 MB JSON 能卡整帧）。
  业务自己 `json.decode(res.body)`，解析时机由调用方决定。
- 回调在 `hc:update()` 末尾统一派发（先收集事件、再执行），handler 里可安全地发新请求或
  cancel 旧请求；handler 抛错用 pcall 兜住，只记日志。
- 显式声明**没有 cookie jar**：认证走 `Authorization: Bearer`，避免原生/浏览器两套 cookie 语义。

### 两个状态机

连接（`http_conn`，keep-alive 下长期存活）：

```
idle → connecting → active(sending / reading) → idle
                        ↘ closing(Connection: close / 协议错 / 取消)
```

请求（`http_client` 侧，短生命）：

```
queued → assigned → sending → reading → done | error
```

- HTTP 状态码 `>= 400` 是「正常响应」，走 `on_done`；`res.ok` 为 `status` 在 2xx。
- body 结束条件按优先级：`Transfer-Encoding: chunked` → chunked 解析（吃掉 chunk extension
  与 trailer），`Content-Length` → 定长，`Connection: close` → 读到 EOF；`HEAD` / `204` / `304`
  无 body。两者同时出现以 TE 为准；`Content-Length` 重复且不一致按 `protocol` 错误。
- 只认 `HTTP/1.0` / `HTTP/1.1`；响应头累计上限 64 KB，body 上限 32 MB（可配置）。body 用
  chunk 表累积、结束时 `table.concat` 一次，避免 `s = s .. chunk` 的 O(n²)。
- 请求头固定带 `Host`（默认端口不带 `:port`，IPv6 用 `[::1]`）、`Connection: keep-alive|close`、
  `Accept-Encoding: identity`（不做 gzip，服务端回明文）、`User-Agent`；有 body 带
  `Content-Length`。忽略 `100-continue`，body 直接跟头发。
- `sending` 每帧最多一次 `try_send`（一次 send 系统调用），内核缓冲写不下就留到下一帧，
  无进展触发 send stall 超时。

### 超时、重试、取消

默认时钟是 `os.time()`（墙钟、秒级精度，最坏 1s 偏差），可用 `now` 注入任意数字时钟；
不用 `dt` 累加：暂停或掉帧时累加会让超时漂移。引擎没有暴露毫秒级墙钟 API，需要更细粒度时
自己注入。

| 阶段 | 默认 | 说明 |
| --- | --- | --- |
| connect | 5s | TCP + TLS 握手，不含 DNS；总时长不超过 total |
| total | 30s | 请求级 `timeout` 覆盖；send / 首字节 / body 均受它约束 |

send stall、首字节、body 空闲不再单独设阈值：它们都由 `timeout` 统一控制，避免出现
「业务设 `timeout=60`，却被固定 5s 首字节阈值砍掉」这类隐性提前失败。

- 只在「尚未写入任何字节」或「复用前连接已被对端关闭」时重试，且限 `GET/HEAD/OPTIONS` 或
  带 `idempotency_key` 的写请求；最多 2 次，退避 1s / 2s（秒级时钟）。已写入字节后不重试
  ——服务端可能已执行，重复提交需要业务侧幂等键去重。
- TLS 的 `tls_verify` / `tls_protocol` 错误 `retryable=false`，不参与上述重试；
  `network` 错误按普通连接失败处理。
- `429/503` 带 `Retry-After` 时按该值延后重新入队，仅限幂等请求。
- `cancel()`：排队中的直接出队；在途的关闭连接（不能半途复用），回调 `aborted`。
- `close()`：排队与在途请求全部回调 `aborted`，连接全部关闭；场景切换必须调用。

### 重定向

- 最多 3 跳；`location` 允许相对路径，由 `url.lua` 解析。
- `303` → GET，丢掉 body 与 `content-length` / `content-type`；`307/308` 保留方法与 body；
  其余 3xx 按浏览器习惯 POST → GET、GET 保持。
- 跨 origin 时丢掉 `Authorization`，改写 `Host`；改写方法或 body 后不再视为幂等。
- `https → http` 不跟随，3xx 原样交给业务；`http → https` 允许。

### 连接复用与并发

- 池按 `scheme://host:port` 分组，每组最多 2 条空闲连接，`idle_timeout` 到期回收。
- 全局并发 `concurrency`，队列 FIFO、上限 32；满了直接 `on_error{kind="queue_full"}`，
  不隐式丢弃。
- 不做 pipelining：一条连接同一时刻只有一个在途请求。
- `stats()` 暴露在途 / 排队 / 空闲连接、累计字节与重试次数，供 HUD 与压测断言。

### DNS

- `lsocket.connect` 在调用线程做 `getaddrinfo`，域名解析会卡住整帧（实测源码 419 行）。
  约定：游戏连 IP 或 `127.0.0.1`；需要域名时在加载页一次性预解析并缓存（`lsocket.resolve`
  同样是阻塞调用，只能放在启动/过场），运行期不再解析。Web 端交给浏览器。
- TLS 不改变 DNS 行为：`socket.connect` 先完成 TCP connect，再在 `status()` 里推进 TLS 握手。
  证书校验用的是 `server_name`，与 DNS 解析结果无关；IP 直连时按 IP SAN 校验。
- 小包延迟：`TCP_NODELAY` 无法设置，本地回环无感；跨网调试若出现 ~40ms 抖动，再在
  lsocket 的 connect 路径补 `setsockopt(TCP_NODELAY)`，不影响上层。

TLS 的选型、CA 策略、错误分类与平台构建见上一节「TLS 传输」。

### 业务约定

HTTP 承担低频请求-响应（登录、配置、回放上传、排行榜），WS 承担实时下行。业务接口统一
JSON，并且**同时**使用 HTTP 状态码与业务码：

```json
{ "code": 0, "message": "ok", "data": {}, "trace_id": "..." }
```

- `2xx` + `code == 0` 为成功；`401/403/404/409/422/429` 表达认证、校验、限流等语义，body
  仍是同一信封；`5xx` 由客户端按可重试错误处理。
- 客户端把 `2xx` 当成功，`4xx` 交给业务展示 `message`，`5xx` 进重试与告警。
- 收发都走 `3rd.jsonlua.json`；上游对 NaN / Inf / 环引用 / 混合键表会报错，
  调用边界（`client.lua`）用 pcall 转换并记录，不静默写 `null`。
- 时间统一毫秒整数 UTC；`trace_id` 回填日志，方便与服务端对齐。

### 测试

```
make test-http      # 纯函数单测 + tools/http_echo_server.py 集成
make test-ws        # WebSocket：控制帧 / 分片 / 大包 / 坏握手 / 背压
make test-web       # Web 桥：Node 跑 JS 库 + 假 soluna.netjs 跑 Lua 适配层
make test-tls       # 自签 CA：https / wss / 证书校验失败 / 降级拦截
```

- `tests/net/unit.lua`：url 解析 / 相对跳转、请求拼装（Host / CL / 托管头）、响应解析
  （CL、chunked + extension + trailer、重复头、set-cookie、204/HEAD、1xx、close-delimited、
  冲突 CL、头/body 超限、尾随数据）。
- `tests/net/http.lua`：GET/POST、keep-alive 复用、`Connection: close`、chunked / close-delimited、
  相对重定向、`503 + Retry-After` 重试、总超时、cancel、托管头 / 非法方法 / 非法 TLS 参数拒绝；
  404 作为正常响应、64KB POST、303 改 GET、307 保留 body、重定向上限、跨 origin 去 Authorization、
  `max_body`、queue_limit、close 取消、回调内发新请求、stats；HEAD / 204 无 body 且不阻塞、
  响应头大小写不敏感、连接拒绝（kind=connect）、stale keep-alive 复用旧连接自动重试、
  首字节超过 5s 仍由 `timeout` 决定、非法 timeout 拒绝。
- `tests/ws.lua`：echo、握手后首帧、分片重组、max_message、inbox 超限、保留 opcode 拒绝、
  握手头超限、缺少 `Upgrade` 的 101 拒绝、心跳超时断线、服务端 ping 自动 pong、服务端 close、
  非 101 握手、open 前 send 拒绝、64KB 大包、outbox 超限、close 幂等、
  `src.net.client` 的 open/状态/文本/JSON 分发与坏 URL 退避、传输层 `<close>` 确定性关闭。
- `tests/net/tls.lua`：https 200、CA 链 / 错误信任锚 / 主机名不匹配（`tls_verify` 不可重试）、
  `PVZ_TLS_CA` 默认查找、64KB body、keep-alive、并发、chunked / close-delimited、重定向与降级拦截、
  insecure 双开关、反复握手失败清理、CA 路径错误、TLS 连明文端口的 `tls_protocol`、wss 32KB 回显、
  TLS 句柄的 `<close>` 确定性释放。
- `tests/tls/test_tls.py`：生成独立 CA + 服务端证书链，拉起 https / 主机名错误 / wss / 明文四个
  本地服务器，调 `tests/net/tls.lua` 并清理进程；`make test-tls` 入口。
- `tests/net/web.lua`：webws / webhttp 的并发、排队、超时、取消、错误与参数校验（假 `soluna.netjs`），
  终态尾帧不丢、未 open 发送拒绝、非表 opts / spec / 非法 timeout 拒绝。
  浏览器侧的 EM_JS/C 队列不在 Node 单测范围内（旧的 `tests/web/bridge_test.cjs` 随
  `--js-library` 方案一起删除）。
- 时钟可注入：`http.new{ now = fake_clock }`；集成测试用真实 `os.time` 与 20ms 步进。
- `make test-hub`：hub 的 agent HTTP（wait/202 查询、幂等、409/503/415）与 WS 双向链路。

## json.lua（3rd/jsonlua）

- 上游 <https://github.com/actboy168/json.lua>（actboy168，MIT），以 submodule 引入，
  pin `ff2ed03a3573f1140fd06b128ffb7add4b5b705d`（2026-05-21），纯 Lua，RFC 8259 全过 JSONTestSuite。
- 路径用 `3rd/jsonlua`（而非仓库名 `3rd/json.lua`）：目录名带点会破坏 `require` 的
  「点转斜杠」映射，改名后 `require "3rd.jsonlua.json"` 能直接命中，不需要任何加载垫片。
- **没有中间封装**，不改上游语义：`encode` / `decode` 失败直接抛错（带行列信息）。
- 语义要点：`json.null`（null 解出为哨兵，对象字段不丢；编码时传它得到 `null`）、
  `json.createEmptyObject()` / `json.isObject()`（区分空对象与空数组）、空表编码为 `[]`、
  对象键排序输出（报文稳定，便于断言与回放）、稀疏数组；需要 `supportSparseArray`
  等开关直接改模块表。
- 错误处理在边界：`src/net/client.lua` 用 pcall——解码失败按文本透传（如 `[STATE]` 行），
  编码失败返回 `nil, err`；`debug_client` 对同一个错误只打印一次，不静默丢帧。

## 调试协议（JSON Lines over WebSocket）

| 方向 | 消息 | 说明 |
| --- | --- | --- |
| 游戏 → hub | `{"t":"hello","game":"pvz","v":1,"scene":"battle"}` | 握手后立刻发 |
| 游戏 → hub | `{"t":"state","time":12.3,"sun":550,"wave":2,"waves":5,"killed":3,"planted":5,"state":"playing","plants":[...],"zombies":[...]}` | 每 0.25s |
| hub → 游戏 | `{"t":"cmd","id":1,"k":"plant","col":1,"row":3,"kind":"PeaShooter"}` | 调试命令 |
| hub → 游戏 | `{"t":"cmd","id":2,"k":"spawn","kind":"ConeZombie","row":2}` | 生成僵尸 |
| hub → 游戏 | `{"t":"cmd","id":3,"k":"speed","value":4}` / `{"k":"pause","value":true}` | 调速 / 暂停 |
| 游戏 → hub | `{"t":"ack","id":1,"ok":true}` | 命令结果 |

HTTP 只是 **agent 控制面**：由 AI agent / 脚本调用，用来读快照、下发命令并等待 ack；
游戏业务本身不走 HTTP（`debug_client` 固定 WS）。HTTP 消息体就是同一条 `cmd` / `ack`，
hub 只补 `t` 与缺省的 `id`。

单机仍保留 `[STATE]` 文本通道（`PVZ_DEBUG=1`）：CI 环境不需要起 hub，`make autotest` 用它。

## 调试 hub

```sh
make hub                          # 127.0.0.1:9527（WS + HTTP 同端口），state 落盘 /tmp/pvz-hub-state.json
PVZ_DEBUG_WS=ws://127.0.0.1:9527 PVZ_SCENE=battle ./run.sh
```

hub 从 stdin 读 JSON 行并广播给所有连接；也可用 `--exec 'json' --exec-delay N` 定时注入
（自动测试用）。游戏端断线每 2s 自动重连，state 持续刷新。

### HTTP 接口（agent 控制面）

WS 与 HTTP **同端口**：请求带 `Upgrade: websocket` 走 WS 分支，其余按 HTTP 处理。
设计目标是「一次 HTTP 调用完成一件事」，不要求 agent 理解 WS 或长轮询：

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/v1/health` | `data`: `ws` 连接数、`hello`（game/scene）、`state_seq`、`pending`、`uptime` |
| GET | `/v1/state[?since=N]` | 最新快照 `data:{seq,state}`；`since>=seq` 时只回 `{seq,unchanged:true}`；无数据 `state:null` |
| POST | `/v1/cmd?wait=S` | 下发命令并等 ack；`wait` 默认 5s、上限 30s，`wait=0` 立即返回 |
| GET | `/v1/cmd/<id>` | 按 id 查命令状态：`acked` 带 ack，`pending` 带 age |

响应统一为 `{"code":0,"message":"ok","data":{...}}`；错误 `code` 即 HTTP 状态码，
`message` 给人看。命令结果：

- wait 内收到 ack：`200`，`data:{id,state:"acked",ok,ack,age}`；
- wait 超时：`202`，`data:{id,state:"pending",age}`，之后用 `GET /v1/cmd/<id>` 轮询；
- 没有游戏连接：`503`；`id` 已被不同内容占用：`409`；坏 JSON / 缺 `k`：`400`。

**幂等**：agent 可自带 `id`（字符串或数字）；同 `id` + 同内容只执行一次，重试直接拿
回原 ack；同 `id` 不同内容返回 409。不带 `id` 时 hub 生成 `c1`、`c2`……。命令记录保留
5 分钟 / 最多 256 条。

**安全**：只监听 `127.0.0.1`；不返回 CORS 头，`OPTIONS` 为 405；POST 必须
`Content-Type: application/json`——跨站页面无法完成该请求（simple request 只能发
text/plain，会被 415 拒绝）。需要远程访问时用 SSH 端口转发，不要把 hub 暴露到公网。

```sh
curl -s localhost:9527/v1/health | jq .
curl -s localhost:9527/v1/state | jq .
curl -s -XPOST 'localhost:9527/v1/cmd?wait=5' \
  -H 'Content-Type: application/json' \
  -d '{"id":"spawn-1","k":"spawn","kind":"ConeZombie","row":2}'
curl -s localhost:9527/v1/cmd/spawn-1 | jq .
```

agent 的典型循环：`GET /v1/health` 等 `ws=1` → `GET /v1/state` 决策 →
`POST /v1/cmd?wait=5` 拿 ack → 失败或超时就 `GET /v1/cmd/<id>` 补查。

## Web 端桥

浏览器没有原生 TCP，`require "lsocket"` 会失败。Web 端不用 socket 抽象，而是浏览器
直接提供的两条消息通道，由 `pvzmat.wasm` 这个 extlua side module 承载：

| 文件 | 作用 |
| --- | --- |
| `clibs/netjs/soluna_netjs.c` | `EM_JS` 内联 WebSocket / fetch；worker 侧用 `proxyToMainThread` 把建连/发送/关闭投到主线程，主线程回调把数据写进 wasm 共享内存里的 C 队列（`atomic_flag` 保护） |
| `clibs/pvzmat/web_init.c` | side module 的 `extlua_init`：同时注册 `ext.material.perspective_quad` 与 `soluna.netjs` |
| `src/net/webws.lua` | 与 `websocket.lua` 同 API，`client.lua` / `debug_client.lua` 直接复用 |
| `src/net/webhttp.lua` | 与 `http_client.lua` 同 API：并发 / 排队 / 超时 / 取消 / 统计 |

为什么不用 `--js-library`：pthread 下主线程与 Lua worker 各有一份 JS 实例，JS 数组
队列不共享，主线程收到的消息 worker 永远读不到。因此浏览器回调必须落在主线程，
消息通过共享内存 + 原子锁交给 Lua；side module 加载由 `cpath=/bin/wasm/?.wasm`
交给 `main.game` 的 `extlua_preload : pvzmat`。

选择方式：`socket.available()` 为 false（Web）时，`client.lua` 用 `webws`，
`http_client.M.new` 委托给 `webhttp`。Web 端 `websocket.lua` / `http_conn.lua` /
`http_msg.lua` 不参与——浏览器已经完成帧、Content-Length、chunked、重定向与 TLS，
Lua 只处理消息。

- ws 桥：连接状态、收件队列（256 KB / 1024 条上限，溢出按 1009 关闭）；发送只接受文本；
  浏览器不支持自定义 ping，心跳交给服务端或业务层；`onerror` 后即使浏览器再发 `onclose`
  也保持 `error` 不变。`webws` 在进入终态时会先把浏览器已投递的消息取完再释放句柄，
  不会丢「最后一帧 + close」；`poll()` 仍能拿到这些尾消息。
- fetch 桥：整块 body，不分块；`redirect: "follow"`、`credentials: "omit"`；取消用
  AbortController；不做自动重试（避免重复副作用），重试策略留给业务。取消或释放后
  到达的响应不再回写，避免已取消请求被「复活」；`http_free` 对未完成请求会先 abort。
  浏览器仍会自动跟随重定向，但 `https → http` 的降级响应会被判为错误
  （`https downgraded to http`），与 native 的拦截策略对齐：请求已经发出，只能拒收响应。
- 超时：`webhttp` 用注入时钟逐帧检查，超时先 abort 再回调 `kind="timeout"`。
- CORS：hub 已带 `*`；业务服务端需允许页面来源，自定义头会触发 preflight。

构建接线：`website/` 是站点壳（形态对齐 cloudwu/deepfuture 的 `website/`），只加载预构建的
wasm 运行时并把它所需的游戏文件写进 MEMFS，不参与编译。网络桥与骨骼镜像材质合并成一个
extlua side module（`clibs/pvzmat/make.lua`，由工程根 `make.lua` 构建，产物
`bin/wasm/pvzmat.wasm`），站点把它打进清单并用 `cpath=/bin/wasm/?.wasm` 交给
`main.game` 的 `extlua_preload : pvzmat`。`make test-web` 覆盖 Lua 适配层；side module
用 `make web-ext` 构建，浏览器侧由 Docker 启动日志验证。

注意：soluna 的 Web 构建使用 pthread（`USE_PTHREADS=1`），部署需要 COOP/COEP 响应头，
否则 SharedArrayBuffer 不可用。

## 帧同步合作（Host / Lockstep / 房间服）

P7 落地的是「两端各自算，只同步输入」的确定性帧同步，服务端不跑战斗：

```
src/battle/host.lua      命令→World 的唯一入口（单机 loopback / 联机 / 回放共用）
src/net/lockstep.lua     输入延迟环（submit/flush/receive/ready/take/check）
src/net/match.lua        房间服适配层（welcome/start/input/hash/desync/peer_left）
tools/match_server.py    WS 房间服（房间码、满 2 人开局、转发、desync 广播）
```

规则：

1. 输入延迟 `delay` 帧，本地按下后在 `tick+delay` 生效；每帧每个 slot 必须封一个输入包（可为空）；
2. 收齐 `slots` 个包才能推进，缺包就是卡帧（`stalls`），不允许「先跑后补」；
3. 启动预热：`tick < delay` 的帧没有任何命令可能生效，直接放行，避免开局就卡死；
4. 每 30 帧比一次 `World:hash()`（FNV-1a，量化 1e-3，数组顺序），不一致立刻判 desync；
5. 建关种子来自房间服的 `start.seed`（`Build.plan(stage, seed)`），两端必须用同一份；
6. 回放：`Host.replay(level, log, dt, until_tick)` 应用同一份命令日志，能复现同一个世界。

```sh
make test-match   # 房间服协议 22 项 + 双 Lua 客户端真打 300 帧比对哈希
tests/host.lua    # 哈希确定性 / loopback / 卡帧 / desync / 回放 / 合作半场（make test 内）
```

已知边界：合作只做了「两人共享阳光 + 各自半场」的校验（`Host:can`），房间服不做匹配与持久化；
断线重连还只能重新开局（命令日志已录制，接上回放即可续局）。

## 后续（联网游戏）

1. 把 `battle` 从「直接改 world」改为「发命令、收快照」，单机走 loopback，联网走 WS；
2. server 独立进程复用 `src/battle/world.lua`（纯逻辑、固定 60Hz、确定性 RNG）；
3. 快照按 id 做增量（新增/删除/变更字段），高频场景换二进制序列化；
4. `seed + 命令序列` 支持断线重连与确定性回放；
5. 低频接口（登录、配置、回放上传）走 HTTP，实时下行留在 WS；HTTP 不做高频轮询，
   需要等待事件时用长轮询，频率超过 2Hz 一律改 WS。
6. 正式环境登录 / 回放上传只走 https，实时下行走 wss；调试 hub 仍只监听 loopback 明文。
