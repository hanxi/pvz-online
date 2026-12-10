# TLS CA bundle

`cacert.pem` 是 Mozilla CA bundle（来自 certifi 2025.7.14），随游戏一起分发，
保证 macOS / Linux / Windows 使用同一套根证书。证书本身的再分发条款见
`LICENSE.certifi`（MPL 2.0）。

TLS 客户端查找 CA 的顺序：

1. `tls.wrap` 的 `ca_file` 参数（测试/私有 CA）
2. 环境变量 `PVZ_TLS_CA`
3. `assets/tls/cacert.pem`
4. 系统路径（macOS `/etc/ssl/cert.pem`、Linux `ca-certificates.crt` 等）

升级 CA bundle：

```sh
python3 -c "import certifi; print(certifi.where())"
cp "$(python3 -c 'import certifi; print(certifi.where())')" assets/tls/cacert.pem
```

`PVZ_TLS_INSECURE=1` 只是本地调试开关；只有同时传 `{ insecure = true }` 才会关闭校验。
