#!/usr/bin/env python3
"""房间服端到端测试：两个 WS 客户端进同一房间，验证开局/转发/desync 广播。

不依赖第三方库：自己实现最小 WS 客户端（握手 + 文本帧）。
用法：python3 tests/match/test_match.py
"""
import base64
import json
import os
import socket
import struct
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PORT = 9611
GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

failures = 0


def check(name, ok, detail=""):
    global failures
    if ok:
        print("  ok    %s" % name)
    else:
        failures += 1
        print("  FAIL  %s  %s" % (name, detail))


class WsClient:
    def __init__(self, port, timeout=5.0):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=timeout)
        key = base64.b64encode(os.urandom(16)).decode()
        req = (
            "GET / HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\n"
            "Connection: Upgrade\r\nSec-WebSocket-Key: %s\r\n"
            "Sec-WebSocket-Version: 13\r\n\r\n" % (port, key))
        self.sock.sendall(req.encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise RuntimeError("handshake closed")
            buf += chunk
        head, rest = buf.split(b"\r\n\r\n", 1)
        if b"101" not in head.split(b"\r\n")[0]:
            raise RuntimeError("handshake failed: %r" % head[:80])
        self.buf = rest

    def _read(self, n):
        while len(self.buf) < n:
            chunk = self.sock.recv(4096)
            if not chunk:
                return None
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def send(self, msg):
        payload = json.dumps(msg).encode()
        mask = os.urandom(4)
        head = bytes([0x81])
        n = len(payload)
        if n < 126:
            head += bytes([0x80 | n])
        else:
            head += bytes([0x80 | 126]) + struct.pack(">H", n)
        masked = bytes(payload[i] ^ mask[i % 4] for i in range(n))
        self.sock.sendall(head + mask + masked)

    def recv(self, timeout=5.0):
        self.sock.settimeout(timeout)
        head = self._read(2)
        if not head:
            return None
        b2 = head[1]
        n = b2 & 0x7F
        if n == 126:
            n = struct.unpack(">H", self._read(2))[0]
        elif n == 127:
            n = struct.unpack(">Q", self._read(8))[0]
        masked = (b2 & 0x80) != 0
        mask = self._read(4) if masked else None
        payload = self._read(n) if n else b""
        if payload and mask:
            payload = bytes(payload[i] ^ mask[i % 4] for i in range(len(payload)))
        try:
            return json.loads(payload.decode())
        except Exception:
            return {"raw": payload.decode(errors="replace")}

    def close(self):
        try:
            self.sock.close()
        except Exception:
            pass


def main():
    server = subprocess.Popen(
        [sys.executable, str(ROOT / "tools" / "match_server.py"), str(PORT), "--delay", "3"],
        cwd=str(ROOT), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    time.sleep(1.0)
    try:
        a = WsClient(PORT)
        a.send({"op": "join", "room": "TEST", "stage": 1018})
        wa = a.recv()
        check("A 收到 welcome", wa and wa.get("op") == "welcome", str(wa))
        check("A 是 slot1", wa and wa.get("slot") == 1, str(wa))
        check("A 还没对端", wa and wa.get("peer") is False, str(wa))

        b = WsClient(PORT)
        b.send({"op": "join", "room": "TEST", "stage": 1018})
        wb = b.recv()
        check("B 收到 welcome", wb and wb.get("op") == "welcome", str(wb))
        check("B 是 slot2", wb and wb.get("slot") == 2, str(wb))
        check("B 看到对端", wb and wb.get("peer") is True, str(wb))

        # A 先收到 peer_joined，然后双方各收到 start
        joined = a.recv()
        check("A 收到 peer_joined", joined and joined.get("op") == "peer_joined", str(joined))
        sa = a.recv()
        sb = b.recv()
        check("A 收到 start", sa and sa.get("op") == "start", str(sa))
        check("B 收到 start", sb and sb.get("op") == "start", str(sb))
        check("两端 seed 一致", sa and sb and sa.get("seed") == sb.get("seed"),
              "%s vs %s" % (sa and sa.get("seed"), sb and sb.get("seed")))
        check("start 带 slots=2", sa and sa.get("slots") == 2, str(sa))
        check("start 带 delay", sa and sa.get("delay") == 3, str(sa))

        # 输入转发：A 发第 5 帧，B 应该原样收到
        a.send({"op": "input", "tick": 5, "slot": 1,
                "cmds": [{"k": "plant", "col": 1, "row": 2, "p": "SunFlower", "seq": 1, "slot": 1}]})
        got = b.recv()
        check("B 收到 A 的输入", got and got.get("op") == "input", str(got))
        check("转发保留 tick", got and got.get("tick") == 5, str(got))
        check("转发改写 slot=1", got and got.get("slot") == 1, str(got))
        check("转发保留命令", got and len(got.get("cmds") or []) == 1, str(got))

        # A 不应该收到自己发的输入
        a.sock.settimeout(0.4)
        try:
            echo = a.recv(timeout=0.4)
        except socket.timeout:
            echo = None
        check("不回显给发送方", echo is None, str(echo))

        # 哈希一致：不广播 desync
        a.send({"op": "hash", "tick": 30, "slot": 1, "hash": 12345})
        hb = b.recv()
        check("B 收到 A 的哈希", hb and hb.get("op") == "hash" and hb.get("hash") == 12345, str(hb))
        b.send({"op": "hash", "tick": 30, "slot": 2, "hash": 12345})
        ha = a.recv()
        check("A 收到 B 的哈希", ha and ha.get("op") == "hash", str(ha))
        a.sock.settimeout(0.4)
        try:
            extra = a.recv(timeout=0.4)
        except socket.timeout:
            extra = None
        check("哈希一致不报 desync", not (extra and extra.get("op") == "desync"), str(extra))

        # 哈希不一致：广播 desync
        a.send({"op": "hash", "tick": 60, "slot": 1, "hash": 1})
        b.recv()  # 转发给 B
        b.send({"op": "hash", "tick": 60, "slot": 2, "hash": 2})
        desync = None
        for _ in range(3):
            msg = a.recv(timeout=1.0)
            if msg and msg.get("op") == "desync":
                desync = msg
                break
        check("哈希不一致广播 desync", desync and desync.get("tick") == 60, str(desync))

        # 断线通知
        b.close()
        left = None
        for _ in range(3):
            msg = a.recv(timeout=1.0)
            if msg and msg.get("op") == "peer_left":
                left = msg
                break
        check("对端退出会通知", left and left.get("slot") == 2, str(left))
        a.close()
    finally:
        server.terminate()
        try:
            server.wait(timeout=3)
        except Exception:
            server.kill()

    if failures == 0:
        print("\nMATCH OK")
        return 0
    print("\nFAILED: %d" % failures)
    return 1


if __name__ == "__main__":
    sys.exit(main())
