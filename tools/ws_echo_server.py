#!/usr/bin/env python3
"""最小 WebSocket 回显服务器（测试用，手写 RFC6455，不依赖第三方库）。

用法：python3 tools/ws_echo_server.py [port]
行为：收到 text 帧回 "echo:" + payload；ping 回 pong；close 回 close。
"""
import argparse
import base64
import hashlib
import socket
import ssl
import struct
import sys
import threading
import time

GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


class Reader:
    def __init__(self, conn):
        self.conn = conn
        self.buf = b""

    def read(self, n):
        while len(self.buf) < n:
            chunk = self.conn.recv(4096)
            if not chunk:
                return None
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out


def read_frame(r):
    head = r.read(2)
    if not head:
        return None, None
    b1, b2 = head[0], head[1]
    opcode = b1 & 0x0F
    masked = (b2 & 0x80) != 0
    length = b2 & 0x7F
    if length == 126:
        length = struct.unpack(">H", r.read(2))[0]
    elif length == 127:
        length = struct.unpack(">Q", r.read(8))[0]
    mask = r.read(4) if masked else None
    payload = r.read(length) if length else b""
    if payload and mask:
        payload = bytes(payload[i] ^ mask[i % 4] for i in range(len(payload)))
    return opcode, payload


def frame(opcode, payload, fin=True):
    first = (0x80 if fin else 0) | opcode
    if len(payload) < 126:
        head = bytes([first, len(payload)])
    elif len(payload) < 65536:
        head = bytes([first, 126]) + struct.pack(">H", len(payload))
    else:
        head = bytes([first, 127]) + struct.pack(">Q", len(payload))
    return head + payload


def handle(conn):
    r = Reader(conn)
    data = b""
    while b"\r\n\r\n" not in data:
        chunk = conn.recv(1024)
        if not chunk:
            conn.close()
            return
        data += chunk
    head, _, rest = data.partition(b"\r\n\r\n")
    try:
        path = head.split(b"\r\n", 1)[0].split(b" ")[1].decode()
    except (IndexError, UnicodeDecodeError):
        path = "/"
    if path == "/bad-handshake":
        conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
        conn.close()
        return
    if path == "/bad-upgrade":
        # 101 但缺 Upgrade 头：客户端应拒绝
        conn.sendall(b"HTTP/1.1 101 Switching Protocols\r\nSec-WebSocket-Accept: x\r\n\r\n")
        conn.close()
        return
    if path == "/big-head":
        # 永远不发 \r\n\r\n：验证客户端对握手头的 64KB 上限
        conn.sendall(b"HTTP/1.1 101 Switching Protocols\r\n")
        chunk = b"X-Junk: " + b"y" * 100 + b"\r\n"
        try:
            for _ in range(800):
                conn.sendall(chunk)
        except OSError:
            pass
        time.sleep(0.5)
        conn.close()
        return
    key = ""
    for line in head.decode(errors="replace").split("\r\n"):
        if line.lower().startswith("sec-websocket-key:"):
            key = line.split(":", 1)[1].strip()
    accept = base64.b64encode(hashlib.sha1((key + GUID).encode()).digest()).decode()
    conn.sendall((
        "HTTP/1.1 101 Switching Protocols\r\n"
        "Upgrade: websocket\r\nConnection: Upgrade\r\n"
        "Sec-WebSocket-Accept: %s\r\n\r\n" % accept
    ).encode())
    r.buf = rest + r.buf
    if path == "/silent":
        # 握手后什么都不回，也不回 pong：验证心跳超时
        time.sleep(5)
        conn.close()
        return
    if path == "/close":
        conn.sendall(frame(0x8, b""))
        conn.close()
        return
    if path == "/initial":
        conn.sendall(frame(0x1, b"initial"))
    elif path == "/fragment":
        conn.sendall(frame(0x1, b"frag", False))
        conn.sendall(frame(0x0, b"ment", True))
    elif path == "/reserved":
        conn.sendall(frame(0x3, b"nope"))
    elif path == "/burst":
        for _ in range(4):
            conn.sendall(frame(0x1, b"y" * 100))
    elif path == "/ping":
        conn.sendall(frame(0x9, b"p"))
    while True:
        op, payload = read_frame(r)
        if op is None:
            break
        if op == 0x8:
            conn.sendall(frame(0x8, b""))
            break
        if op == 0x9:
            conn.sendall(frame(0xA, payload))
        elif op == 0xA and path == "/ping":
            conn.sendall(frame(0x1, b"pong-ok"))
        elif path == "/json" and op in (0x1, 0x2):
            conn.sendall(frame(0x1, b'{"ok":true}'))
        elif op in (0x1, 0x2):
            conn.sendall(frame(0x1, b"echo:" + payload))
    conn.close()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("port", nargs="?", type=int, default=19527)
    ap.add_argument("--cert", default=None, help="TLS 证书文件；配合 --key 开启 wss")
    ap.add_argument("--key", default=None, help="TLS 私钥文件")
    args = ap.parse_args()
    port = args.port
    ctx = None
    if args.cert:
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(args.cert, args.key)
    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", port))
    srv.listen(8)
    print("ws echo listening on %d%s" % (port, " (tls)" if ctx else ""), flush=True)
    while True:
        conn, _ = srv.accept()
        if ctx:
            try:
                conn = ctx.wrap_socket(conn, server_side=True)
            except Exception as e:
                print("tls accept failed:", e, flush=True)
                conn.close()
                continue
        threading.Thread(target=handle, args=(conn,), daemon=True).start()


if __name__ == "__main__":
    main()