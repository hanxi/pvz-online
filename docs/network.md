# 网络层

单机与联网共用「命令 → 权威世界 → 快照」路径。传输分两条：

- **WebSocket / WSS**：高频双向，战斗命令与状态快照。
- **HTTP/1.1 / HTTPS**：低频请求-响应（登录、配置、回放、调试 REST）。

两者共用 `src/net/socket.lua` 的非阻塞 transport；明文与 TLS 只是实现，协议层不感知。
不对外暴露裸 TCP/UDP。

## 分层

```
src/net/socket.lua        transport 底座：native 走 lsocket / tls，Web 走 netjs 桥
src/net/url.lua           ws/wss/http/https 解析
src/net/http_msg.lua      纯函数：请求序列化 + 响应解析
src/net/http_conn.lua     连接生命周期：握手、收发、keep-alive
src/net/http_client.lua   并发、队列、重试、重定向、取消、统计
src/net/websocket.lua     RFC6455 客户端（帧 / 分片 / ping-pong）
src/net/webws.lua         Web：浏览器 WebSocket（消息语义）
src/net/webhttp.lua       Web：浏览器 fetch（并发 / 超时 / 取消）
src/net/client.lua        通用 WS 客户端：重连 + 心跳 + JSON 分发
src/net/debug_client.lua  调试业务：上报 state、接收 cmd、回 ack
clibs/lsocket             上游 TCP 库 + extlua 包装
clibs/tls                 mbedTLS transport（非阻塞握手 / 读写 / CA / 主机名校验）
clibs/netjs               wasm 网络桥（EM_JS + C 原子队列）
```

## transport 契约

```lua
sock:status()        -- "connecting" | "open" | "closed" | "error"
sock:recv(max)       -- data | nil,"again" | nil,"closed" | nil,"error"
sock:try_send(str)   -- n | nil,"again" | nil,"closed"
sock:close()         -- 幂等；终态后安全
```

TLS 额外提供 `error()` / `error_kind()`。协议层每帧 `update(dt)` 推进，禁止等待。
`try_send` 一次系统调用，写不完留到下一帧；WS outbox 上限 256KB，超限按背压断线。

## lsocket 与 extlua

- 上游 <http://tset.de/lsocket/>（MIT），submodule `3rd/lsocket`；只额外维护
  `clibs/lsocket/lsocket_extlua.c`。
- 只做非阻塞 socket；`connect` 内联阻塞 `getaddrinfo`（纯 IP 走 `AI_NUMERICHOST`），
  也未暴露 `TCP_NODELAY`。
- soluna 的 extlua 机制自带 Lua C API 替身，release 构建也能从外部 `.so` / `.dylib` 加载，
  不要求引擎导出 `lua_*`。`make lsocket` 把 `3rd/soluna/extlua/extlua.c` 一并编进模块，
  `nm -u build/lib/lsocket.* | grep lua` 应为空。
- `socket.lua` 加载顺序：`package.searchpath` 找 dylib → 游戏内经 `soluna.extlua.load`
  → 宿主 Lua 测试走 `build/lib/test` → 都没有则 Web 桥。

## TLS

- mbedTLS 3.6.8（`3rd/mbedtls`，Apache-2.0）；不用系统 OpenSSL，三端行为一致。
- `TLS.wrap(transport, host, opts)` 叠加在 `socket.lua` 的 Wrap 上，不直接操作 fd。
- 握手在 `status()` 里推进：`WANT_READ/WANT_WRITE` 保持 `connecting`，完成才 `open`；
  失败进入终态，不阻塞主循环。
- 默认 `MBEDTLS_SSL_VERIFY_REQUIRED`：证书链、有效期、主机名；SNI 用 `server_name`，
  IP 按 IP SAN 校验。最低 TLS 1.2，ALPN 固定 `http/1.1`。
- CA 查找：`opts.ca_file` → `PVZ_TLS_CA` → `assets/tls/cacert.pem` → 系统路径。
  内置的是 certifi 的 Mozilla CA bundle（MPL 2.0）。
- `insecure = true` 必须同时设 `PVZ_TLS_INSECURE=1` 才生效，并打印 stderr 警告。
- 错误分类：`tls_verify` / `tls_protocol`（不可重试）、`network`（按连接错误处理）。
  `https` 失败不降级为 `http`。

```sh
make tls       # build/lib/tls.<ext>（注册 soluna.tls）
make tls-test  # 宿主 Lua 普通模块，供 test-tls
make test-tls  # 自签 CA + https/wss + 校验失败 + 降级拦截
```

## HTTP/1.1

```lua
local http = require "src.net.http_client"
local hc = http.new { concurrency = 4, timeout = 30 }
local id = hc:request {
	url = "https://127.0.0.1:9527/v1/cmd",
	method = "POST",
	headers = { ["content-type"] = "application/json" },
	body = json.encode { k = "spawn", kind = "ConeZombie", row = 2 },
	on_done = function(res) end,
	on_error = function(err) end,
}
hc:update(dt)  -- 每帧驱动连接、读写、超时、重试
```

- 状态：连接 `idle → connecting → active → idle`；请求 `queued → assigned → sending →
  reading → done|error`。
- `>= 400` 是正常响应走 `on_done`；`res.ok` 仅 2xx。
- body 结束按优先级：chunked → `Content-Length` → `Connection: close` 读到 EOF；
  `HEAD` / `204` / `304` 无 body。头累计上限 64KB，body 默认 32MB。
- 默认 `connect=5s`、`total=30s`；请求级 `timeout` 覆盖 total。时钟默认 `os.time()`，
  可注入 `now`。
- 只重试「未写入任何字节」或「复用前连接已关闭」的请求，限 `GET/HEAD/OPTIONS` 或带
  `idempotency_key` 的写请求；最多 2 次，退避 1s/2s。TLS 校验/协议错误不重试。
- 重定向最多 3 跳；303 改 GET，307/308 保留方法与 body；跨 origin 去掉
  `Authorization`；`https → http` 不跟随。
- 空闲连接按 `scheme://host:port` 复用（`idle_timeout` 30s）；并发上限 4，队列上限 32；
  不做 pipelining。
- 不自动解析 JSON：body 可能很大，解析时机交给业务。

## WebSocket

- `websocket.lua`：非阻塞状态机，每帧 `update(dt)`；`send` 只在 `open` 后接受。
- 握手 10s 超时，响应头必须带 `Upgrade: websocket`，头累计上限 64KB。
- 默认 `max_message = 8MB`；超过、非法控制帧、保留 opcode 直接 error；
  应用长期不 `poll()` 时 inbox 超限按 `inbox overflow` 断线。
- 心跳默认关（`ping_interval=0`）；开启后连续 3 个 interval 收不到任何字节按
  `ping timeout` 断线。
- `client.lua` 处理自动重连与 JSON 分发；`debug_client.lua` 固定走 WS。

## json.lua

`3rd/jsonlua`（actboy168/json.lua，MIT，RFC 8259）。目录名用 `jsonlua` 是因为
`require` 会把点转成斜杠，`3rd/json.lua` 无法直接 require。没有中间封装：
`encode` / `decode` 失败直接抛错。`json.null`、空对象/空数组、键排序输出可用；
业务边界（`client.lua`）用 pcall 转换并记录。

## 调试协议

JSON Lines over WebSocket：

| 方向 | 消息 |
| --- | --- |
| 游戏 → hub | `{"t":"hello","game":"pvz","v":1,"scene":"battle"}` |
| 游戏 → hub | `{"t":"state","time":12.3,"sun":550,"wave":2,"waves":5,"plants":[...]}` |
| hub → 游戏 | `{"t":"cmd","id":1,"k":"plant","col":1,"row":3,"kind":"PeaShooter"}` |
| hub → 游戏 | `{"t":"cmd","id":2,"k":"spawn","kind":"ConeZombie","row":2}` |
| 游戏 → hub | `{"t":"ack","id":1,"ok":true}` |

`make hub` 起 WS + HTTP（同端口，`127.0.0.1:9527`）。HTTP 是 agent 控制面：

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/v1/health` | WS 连接数、hello、state_seq、pending、uptime |
| GET | `/v1/state[?since=N]` | 最新快照；未变化只回 seq |
| POST | `/v1/cmd?wait=S` | 下发并等 ack；默认 5s，上限 30s |
| GET | `/v1/cmd/<id>` | 查询 ack / pending |

响应统一 `{"code":0,"message":"ok","data":{...}}`。wait 内 ack 返回 200，
超时 202；没有游戏连接 503；同 id 不同内容 409；坏 JSON 400。
同 id + 同内容只执行一次，记录保留 5 分钟 / 256 条。
**安全**：只监听 loopback，不返回 CORS 头，`OPTIONS` 405，POST 必须
`Content-Type: application/json`。远程访问用 SSH 转发。

单机 `[STATE]` 文本通道（`PVZ_DEBUG=1`）仍保留，`make autotest` 用它。

## Web 端桥

浏览器没有原生 TCP。`pvzmat.wasm`（extlua side module）同时注册
`ext.material.perspective_quad`、`ext.material.sdf_rrect` 和 `soluna.netjs`：

| 文件 | 作用 |
| --- | --- |
| `clibs/netjs/soluna_netjs.c` | `EM_JS` 调 WebSocket / fetch；worker 用 `proxyToMainThread`，回调把数据写进共享内存 C 队列（原子锁） |
| `clibs/pvzmat/web_init.c` | side module 的 `extlua_init`：材质 + 网络 |
| `src/net/webws.lua` | 与 `websocket.lua` 同 API |
| `src/net/webhttp.lua` | 与 `http_client.lua` 同 API |

不用 `--js-library`：pthread 下主线程与 Lua worker 各有一份 JS 实例，
JS 数组队列不共享；必须走共享内存 + 原子锁。`socket.available()` 为 false 时，
`client.lua` 用 `webws`，`http_client.M.new` 委托 `webhttp`。

- ws 桥：状态、收件队列（64 条 / 单条 1MB，溢出按 `WebSocket receive queue overflow` 断线）；只接受文本；
  浏览器不支持自定义 ping；终态前先取完已投递消息。
- fetch 桥：整块 body；`redirect: "follow"`、`credentials: "omit"`；取消用
  AbortController；不自动重试；`https → http` 判错（与 native 对齐）。
- 站点需 COOP/COEP 才能用 pthread；`docker/nginx.conf` 与 `platform/web/_headers` 已配。

## 帧同步合作

两端各自算，只同步输入，服务端不跑战斗：

```
src/battle/host.lua     命令→World 唯一入口（单机 loopback / 联机 / 回放）
src/net/lockstep.lua    输入延迟环（submit/flush/receive/ready/take/check）
src/net/match.lua       房间服适配（welcome/start/input/hash/desync/peer_left）
tools/match_server.py   WS 房间服（房间码、满 2 人、转发、desync 广播）
```

1. 输入延迟 `delay` 帧；每帧每个 slot 必须封一个输入包（可为空）。
2. 收齐 `slots` 个包才推进，缺包卡帧，不允许先跑后补。
3. `tick < delay` 预热直接放行。
4. 每 30 帧比 `World:hash()`（FNV-1a，量化 1e-3，数组序），不一致判 desync。
5. 种子来自房间服 `start.seed`，两端必须一致。
6. `Host.replay(level, log, dt, until_tick)` 用同一份命令日志复现。

菜单入口是 `src/scenes/match.lua`：4 位房间码走键盘输入，连接地址优先
`PVZ_MATCH_WS`，其次 `save.settings.match_url`，默认 `ws://127.0.0.1:9600`。
收到 `start` 后带 `match_client` 切到 `battle`（同时传 `seed/stage`，`skip_tips=true`）。

战斗侧接入口：

- `Build.plan(stage_id, seed)`：两端用服务端种子生成同一份波次。
- `Host.new` 用 `slots/slot/delay` 并按 `coop=true` 拦跨半场种植。
- `match:bind(host)` 把 lockstep 输入/哈希接到房间，`match:ready()` 报准备。
- 每帧先 `match:update(dt)` 再 `host:advance()`；缺对端输入时界面显示「等待对端」。
- `on_peer_left` / `on_error` 只打标记，帧末 `match:close()` 并回联机页；结算不提供下一关。

已知边界：合作只做「两人共享阳光 + 各自半场」校验；断线重连目前只能重新开局
（命令日志已录制，接上回放即可续局）。

## 测试

```
make test-http   # URL/报文纯函数 + 本地 echo server
make test-ws     # 控制帧 / 分片 / 大包 / 坏握手 / 背压
make test-tls    # 自签 CA：https/wss / 校验失败 / 降级拦截
make test-web    # Web 桥 Lua 适配层（假 soluna.netjs）
make test-hub    # hub HTTP 端点 + WS 双向链路
make test-match  # 房间服协议 + 双客户端对打 300 帧（含 shovel/move 命令一致性）
make test        # 含 tests/match_scene.lua：假 Match 验状态机/Host 绑定/断线收尾
```

浏览器侧 EM_JS / C 队列不在 Node 单测范围内，由 `make web-ext` 产物与 Docker 启动日志验证。
