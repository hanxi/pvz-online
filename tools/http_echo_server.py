#!/usr/bin/env python3
"""最小 HTTP 回显服务器（测试用，标准库，手写响应）。

用法：python3 tools/http_echo_server.py [port]

端点：
  GET/POST /echo      回显 method / path / headers / body（JSON）
  GET /chunked        Transfer-Encoding: chunked + trailer
  GET /close          Connection: close 的 close-delimited body
  GET /stale          声明 keep-alive 后立即断连（验证客户端复用旧连接时重试）
  HEAD /echo          只有头部、带 Content-Length 但无 body
  GET /status/204     204 No Content（无 body）
  GET /redirect       302 → /echo?from=redirect
  GET /retry          首次 503 + Retry-After: 1，之后 200 "ok"
  GET /slow?ms=N      sleep N 毫秒后 200
  GET /conns          已建立的 TCP 连接总数（JSON）
"""
import argparse
import json
import ssl
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

LOCK = threading.Lock()
CONNECTIONS = 0
RETRY_LEFT = 1


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def setup(self):
        super().setup()
        global CONNECTIONS
        with LOCK:
            CONNECTIONS += 1

    def log_message(self, fmt, *args):
        pass

    def _send_json(self, code, obj, headers=None):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def _send_text(self, code, text, headers=None):
        data = text.encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(data)))
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def _path(self):
        return urlparse(self.path)

    def do_HEAD(self):
        parsed = self._path()
        if parsed.path == "/echo":
            # 故意声明 Content-Length 但不发 body：客户端必须按 HEAD 处理，不能等 body
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", "42")
            self.end_headers()
        else:
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()

    def do_GET(self):
        parsed = self._path()
        path = parsed.path
        if path == "/echo":
            self._send_json(200, {
                "method": "GET",
                "path": parsed.path,
                "query": parsed.query,
                "headers": dict(self.headers),
                "body": "",
            }, headers={"X-Mixed-Case": "yes"})
        elif path == "/chunked":
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            self.wfile.write(b"6\r\nhello-\r\n7\r\nchunked\r\n0\r\nX-Trailer: yes\r\n\r\n")
        elif path == "/close":
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(b"bye")
            self.close_connection = True
        elif path == "/stale":
            # 不声明 close，让客户端把连接放回池子；随即断开制造 stale keep-alive
            data = b"hi"
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            self.wfile.flush()
            self.close_connection = True
        elif path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "/echo?from=redirect")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif path == "/redirect303":
            self.send_response(303)
            self.send_header("Location", "/echo?from=303")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif path == "/redirect307":
            self.send_response(307)
            self.send_header("Location", "/echo?from=307")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif path == "/redirect-loop":
            self.send_response(302)
            self.send_header("Location", "/redirect-loop")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif path == "/redirect-cross":
            to = parse_qs(parsed.query).get("to", [""])[0]
            self.send_response(302)
            self.send_header("Location", to)
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif path == "/status/404":
            self._send_text(404, "not found")
        elif path == "/status/204":
            self.send_response(204)
            self.end_headers()
        elif path == "/redirect-downgrade":
            port = self.server.server_address[1]
            self.send_response(302)
            self.send_header("Location", "http://127.0.0.1:%d/echo?downgrade=1" % port)
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif path == "/retry":
            global RETRY_LEFT
            with LOCK:
                hit = RETRY_LEFT > 0
                if hit:
                    RETRY_LEFT -= 1
            if hit:
                self._send_text(503, "", {"Retry-After": "1"})
            else:
                self._send_text(200, "ok")
        elif path == "/slow":
            ms = int(parse_qs(parsed.query).get("ms", ["1000"])[0])
            time.sleep(ms / 1000.0)
            self._send_text(200, "slow")
        elif path == "/conns":
            with LOCK:
                total = CONNECTIONS
            self._send_json(200, {"total": total})
        elif path == "/conn-id":
            self._send_json(200, {"conn": id(self.connection)})
        else:
            self._send_text(404, "not found")

    def do_POST(self):
        parsed = self._path()
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length) if length else b""
        if parsed.path == "/echo":
            self._send_json(200, {
                "method": "POST",
                "path": parsed.path,
                "query": parsed.query,
                "headers": dict(self.headers),
                "body": body.decode("utf-8", "replace"),
            })
        elif parsed.path in ("/redirect303", "/redirect307"):
            code = 303 if parsed.path == "/redirect303" else 307
            self.send_response(code)
            self.send_header("Location", "/echo?from=%d" % code)
            self.send_header("Content-Length", "0")
            self.end_headers()
        else:
            self._send_text(404, "not found")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("port", nargs="?", type=int, default=19627)
    ap.add_argument("--cert", default=None, help="TLS 证书文件；配合 --key 开启 https")
    ap.add_argument("--key", default=None, help="TLS 私钥文件")
    args = ap.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    if args.cert:
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(args.cert, args.key)
        server.socket = ctx.wrap_socket(server.socket, server_side=True)
    server.daemon_threads = True
    server.serve_forever()


if __name__ == "__main__":
    main()
