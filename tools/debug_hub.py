#!/usr/bin/env python3
"""调试 hub：WS 与 HTTP 同端口（默认 9527）。

WS 是游戏通道（协议不变）：游戏连入后发 hello / state / ack，hub 下发 cmd。
HTTP 是 agent 通道：一条请求完成「下发命令 + 等待 ack」，适合 AI agent / 脚本：

  GET  /v1/health                 游戏是否在线、scene、state_seq、pending
  GET  /v1/state[?since=N]        最新快照；since 未变化时只回 seq
  POST /v1/cmd?wait=S            下发命令并等 ack（默认 5s，上限 30s）
  GET  /v1/cmd/<id>              按 id 查命令状态（wait 超时后轮询用）

约定：
- 响应统一 {"code":0,"message":"ok","data":{...}}；错误 code = HTTP 状态码。
- POST 必须 Content-Type: application/json（挡住跨站 simple request）。
- 客户端可自带 id 做幂等：同 id 同内容只执行一次；同 id 不同内容返回 409。
- 未在 wait 内收到 ack 返回 202 + state=pending，记录保留 5 分钟。
- 只监听 127.0.0.1；不返回 CORS 头，浏览器页面不能读响应。

stdin 仍可贴 JSON 行广播（人肉调试），--exec 用于一次性注入。

用法：python3 tools/debug_hub.py [port]
"""
import argparse
import base64
import hashlib
import json
import socket
import struct
import sys
import threading
import time
from collections import OrderedDict
from urllib.parse import parse_qs, unquote, urlparse

GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
STATE_FILE = "/tmp/pvz-hub-state.json"

MAX_BODY = 64 * 1024
MAX_WAIT = 30.0
DEFAULT_WAIT = 5.0
CMD_TTL = 300.0
CMD_CAP = 256

clients = []
clients_lock = threading.Lock()

state_lock = threading.Lock()
latest_state = None
latest_hello = None
state_seq = 0
last_state_print = 0.0

cmds_lock = threading.Lock()
cmds = OrderedDict()
next_cmd_id = 0

http_lock = threading.Lock()
http_count = 0
started_at = time.time()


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


def frame(opcode, payload):
    if len(payload) < 126:
        head = bytes([0x80 | opcode, len(payload)])
    else:
        head = bytes([0x80 | opcode, 126]) + struct.pack(">H", len(payload))
    return head + payload


def broadcast(payload: bytes):
    with clients_lock:
        dead = []
        for c in clients:
            try:
                c.sendall(frame(0x1, payload))
            except Exception:
                dead.append(c)
        for c in dead:
            clients.remove(c)


def has_clients():
    with clients_lock:
        return len(clients) > 0


def store_state(msg):
    global latest_state, state_seq, last_state_print
    with state_lock:
        state_seq += 1
        latest_state = msg
        seq = state_seq
        now = time.time()
        should_print = now - last_state_print >= 1.0
        if should_print:
            last_state_print = now
    try:
        with open(STATE_FILE, "w") as f:
            json.dump(msg, f, ensure_ascii=False)
    except OSError as e:
        print("[hub] state write failed:", e, flush=True)
    if should_print:
        print("[state] t=%.1f sun=%s plants=%s zombies=%s wave=%s/%s killed=%s state=%s" % (
            msg.get("time", 0), msg.get("sun"), len(msg.get("plants") or []),
            len(msg.get("zombies") or []), msg.get("wave"), msg.get("waves"),
            msg.get("killed"), msg.get("state")), flush=True)
    return seq


def store_hello(msg):
    global latest_hello
    with state_lock:
        latest_hello = msg
    print("[hello]", json.dumps(msg, ensure_ascii=False), flush=True)


def normalize_id(raw):
    if isinstance(raw, bool) or not isinstance(raw, (str, int, float)):
        return None
    if isinstance(raw, float) and raw.is_integer():
        raw = int(raw)
    text = str(raw)
    return text if text else None


def on_ack(msg):
    cid = normalize_id(msg.get("id"))
    if not cid:
        print("[ack] missing id:", json.dumps(msg, ensure_ascii=False), flush=True)
        return
    with cmds_lock:
        rec = cmds.get(cid)
        if rec is None:
            print("[ack] unknown id=%s" % cid, flush=True)
            return
        if rec["state"] == "pending":
            rec["state"] = "acked"
            rec["ack"] = msg
            rec["event"].set()
    print("[ack] id=%s ok=%s" % (cid, msg.get("ok")), flush=True)


def dispatch_ws_message(msg):
    t = msg.get("t")
    if t == "state":
        store_state(msg)
    elif t == "hello":
        store_hello(msg)
    elif t == "ack":
        on_ack(msg)


def prune_commands_locked(now):
    for cid, rec in list(cmds.items()):
        if now - rec["created"] > CMD_TTL:
            cmds.pop(cid, None)
    while len(cmds) > CMD_CAP:
        cmds.popitem(last=False)


def prepare_command(body, source):
    """校验并把命令登记到幂等表；返回 (record, is_new)。"""
    global next_cmd_id
    if not isinstance(body, dict):
        raise ValueError("body must be a json object")
    k = body.get("k")
    if not isinstance(k, str) or not k:
        raise ValueError("missing k")

    raw_id = body.get("id")
    if raw_id is None:
        generated = True
    else:
        cid = normalize_id(raw_id)
        if cid is None:
            raise ValueError("id must be string or number")
        generated = False
    if generated:
        with cmds_lock:
            while True:
                next_cmd_id += 1
                cid = "c%d" % next_cmd_id
                if cid not in cmds:
                    break

    body["t"] = "cmd"
    body["id"] = cid
    canonical = {key: value for key, value in body.items() if key != "id"}
    fingerprint = json.dumps(canonical, sort_keys=True, ensure_ascii=False,
                             separators=(",", ":"))

    now = time.time()
    with cmds_lock:
        prune_commands_locked(now)
        rec = cmds.get(cid)
        if rec is not None:
            if rec["fingerprint"] != fingerprint:
                raise KeyError(cid)
            return rec, False
        rec = {
            "id": cid,
            "body": body,
            "fingerprint": fingerprint,
            "state": "pending",
            "ack": None,
            "created": now,
            "source": source,
            "event": threading.Event(),
        }
        cmds[cid] = rec
    return rec, True


def broadcast_command(rec):
    line = json.dumps(rec["body"], ensure_ascii=False)
    print("[hub] ->", line, flush=True)
    broadcast(line.encode())


def cmd_result(rec, status_if_pending=202):
    with cmds_lock:
        state = rec["state"]
        ack = rec["ack"]
        age = round(time.time() - rec["created"], 3)
    if state == "acked":
        return 200, {
            "code": 0, "message": "ok",
            "data": {
                "id": rec["id"], "state": "acked",
                "ok": bool((ack or {}).get("ok")), "ack": ack, "age": age,
            },
        }
    return status_if_pending, {
        "code": 0, "message": "pending",
        "data": {"id": rec["id"], "state": "pending", "age": age},
    }


def submit_command(body, wait, source):
    """下发命令；返回 (http_status, envelope)。wait=0 不等待。"""
    if not has_clients():
        return 503, {"code": 503, "message": "no game client connected"}
    try:
        rec, is_new = prepare_command(body, source)
    except KeyError:
        return 409, {"code": 409, "message": "id already used for a different command"}
    except ValueError as e:
        return 400, {"code": 400, "message": str(e)}

    if is_new:
        if not has_clients():
            with cmds_lock:
                cmds.pop(rec["id"], None)
            return 503, {"code": 503, "message": "no game client connected"}
        broadcast_command(rec)
    if wait > 0 and rec["state"] != "acked":
        rec["event"].wait(wait)
    return cmd_result(rec)


def queue_only(body, source):
    """stdin / --exec 用：只登记并广播，不等 ack。"""
    try:
        rec, is_new = prepare_command(body, source)
    except KeyError as e:
        print("[hub] id conflict:", e, flush=True)
        return
    except ValueError as e:
        print("[hub] bad cmd:", e, flush=True)
        return
    if is_new:
        broadcast_command(rec)


def http_send(conn, status, obj):
    body = json.dumps(obj, ensure_ascii=False).encode()
    reason = {
        200: "OK", 202: "Accepted", 400: "Bad Request",
        404: "Not Found", 405: "Method Not Allowed", 409: "Conflict",
        413: "Payload Too Large", 415: "Unsupported Media Type",
        503: "Service Unavailable",
    }.get(status, "OK")
    head = (
        "HTTP/1.1 %d %s\r\n"
        "Content-Type: application/json; charset=utf-8\r\n"
        "Content-Length: %d\r\n"
        "Connection: close\r\n\r\n" % (status, reason, len(body))
    ).encode()
    conn.sendall(head + body)


def http_error(conn, status, message):
    http_send(conn, status, {"code": status, "message": message})


def health_data():
    with clients_lock:
        ws = len(clients)
    with state_lock:
        seq = state_seq
        hello = latest_hello
    with cmds_lock:
        pending = sum(1 for rec in cmds.values() if rec["state"] == "pending")
    with http_lock:
        http = http_count
    return {
        "code": 0, "message": "ok",
        "data": {
            "ws": ws, "hello": hello, "state_seq": seq,
            "pending": pending, "http": http, "uptime": round(time.time() - started_at, 1),
        },
    }


def state_data(since):
    with state_lock:
        seq = state_seq
        state = latest_state
    if state is None:
        return {"code": 0, "message": "empty", "data": {"seq": 0, "state": None}}
    if since is not None and since >= seq:
        return {"code": 0, "message": "unchanged", "data": {"seq": seq, "unchanged": True}}
    return {"code": 0, "message": "ok", "data": {"seq": seq, "state": state}}


def find_command(cid):
    with cmds_lock:
        return cmds.get(cid)


def http_session(conn, r, method, target, headers):
    global http_count
    with http_lock:
        http_count += 1

    parsed = urlparse(target)
    path = parsed.path
    query = parse_qs(parsed.query)

    if method == "GET" and path == "/v1/health":
        http_send(conn, 200, health_data())
        return
    if method == "GET" and path == "/v1/state":
        since = None
        if query.get("since"):
            try:
                since = int(query["since"][0])
            except ValueError:
                http_error(conn, 400, "bad since")
                return
        http_send(conn, 200, state_data(since))
        return
    if method == "GET" and path.startswith("/v1/cmd/"):
        cid = unquote(path[len("/v1/cmd/"):])
        rec = find_command(cid)
        if rec is None:
            http_error(conn, 404, "unknown command id")
            return
        status, envelope = cmd_result(rec, status_if_pending=200)
        http_send(conn, status, envelope)
        return

    if method == "POST" and path == "/v1/cmd":
        if headers.get("transfer-encoding"):
            http_error(conn, 400, "chunked request body is not supported")
            return
        try:
            length = int(headers.get("content-length") or 0)
        except ValueError:
            http_error(conn, 400, "bad content-length")
            return
        if length <= 0:
            http_error(conn, 400, "missing body")
            return
        if length > MAX_BODY:
            http_error(conn, 413, "body too large")
            return
        ctype = headers.get("content-type", "").lower()
        if not ctype.startswith("application/json"):
            http_error(conn, 415, "content-type must be application/json")
            return
        raw = r.read(length)
        if raw is None:
            return
        try:
            body = json.loads(raw.decode())
        except Exception:
            http_error(conn, 400, "bad json")
            return
        wait = DEFAULT_WAIT
        if query.get("wait"):
            try:
                wait = float(query["wait"][0])
            except ValueError:
                http_error(conn, 400, "bad wait")
                return
            wait = min(max(wait, 0.0), MAX_WAIT)
        status, envelope = submit_command(body, wait, "http")
        http_send(conn, status, envelope)
        return

    known = path in ("/v1/health", "/v1/state", "/v1/cmd") or path.startswith("/v1/cmd/")
    if known:
        http_error(conn, 405, "method not allowed")
    else:
        http_error(conn, 404, "not found")


def read_request_head(conn):
    data = b""
    while b"\r\n\r\n" not in data:
        chunk = conn.recv(1024)
        if not chunk:
            return None
        data += chunk
        if len(data) > 64 * 1024:
            return None
    head, _, rest = data.partition(b"\r\n\r\n")
    return head, rest


def parse_head(head):
    lines = head.decode(errors="replace").split("\r\n")
    if not lines or not lines[0]:
        return None
    parts = lines[0].split(" ")
    if len(parts) != 3:
        return None
    method, target, version = parts
    headers = {}
    for line in lines[1:]:
        if ":" in line:
            key, _, value = line.partition(":")
            headers[key.strip().lower()] = value.strip()
    return method, target, version, headers


def ws_session(conn, r, headers, rest):
    key = headers.get("sec-websocket-key", "")
    accept = base64.b64encode(hashlib.sha1((key + GUID).encode()).digest()).decode()
    conn.sendall((
        "HTTP/1.1 101 Switching Protocols\r\n"
        "Upgrade: websocket\r\nConnection: Upgrade\r\n"
        "Sec-WebSocket-Accept: %s\r\n\r\n" % accept
    ).encode())
    r.buf = rest + r.buf
    with clients_lock:
        clients.append(conn)
    try:
        while True:
            op, payload = read_frame(r)
            if op is None:
                break
            if op == 0x8:
                conn.sendall(frame(0x8, b""))
                break
            if op == 0x9:
                conn.sendall(frame(0xA, payload))
                continue
            if op != 0x1:
                continue
            try:
                msg = json.loads(payload.decode(errors="replace"))
            except Exception:
                print("[hub] non-json:", payload[:120], flush=True)
                continue
            if isinstance(msg, dict):
                dispatch_ws_message(msg)
    except Exception as e:
        print("[hub] conn error:", e, flush=True)
    finally:
        with clients_lock:
            if conn in clients:
                clients.remove(conn)
        conn.close()


def handle(conn):
    try:
        got = read_request_head(conn)
        if got is None:
            conn.close()
            return
        head, rest = got
        parsed = parse_head(head)
        if parsed is None:
            http_error(conn, 400, "bad request")
            conn.close()
            return
        method, target, _version, headers = parsed
        r = Reader(conn)
        r.buf = rest
        if headers.get("upgrade", "").lower() == "websocket":
            ws_session(conn, r, headers, b"")
        else:
            try:
                http_session(conn, r, method, target, headers)
            finally:
                conn.close()
    except Exception as e:
        print("[hub] request error:", e, flush=True)
        try:
            conn.close()
        except OSError:
            pass


def stdin_loop():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except Exception:
            print("[hub] bad json:", line, flush=True)
            continue
        if not isinstance(msg, dict):
            print("[hub] line must be a json object", flush=True)
            continue
        queue_only(msg, "stdin")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("port", nargs="?", type=int, default=9527)
    ap.add_argument("--exec", dest="exec_json", default=None, help="启动后广播一次的 JSON")
    ap.add_argument("--exec-delay", dest="exec_delay", type=float, default=2.0)
    args = ap.parse_args()

    threading.Thread(target=stdin_loop, daemon=True).start()
    if args.exec_json:
        def fire():
            time.sleep(args.exec_delay)
            try:
                msg = json.loads(args.exec_json)
            except Exception:
                print("[hub] bad --exec json", flush=True)
                return
            if isinstance(msg, dict):
                queue_only(msg, "exec")
        threading.Thread(target=fire, daemon=True).start()

    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", args.port))
    srv.listen(16)
    print("hub listening on %d (WS + agent HTTP, state -> %s)" % (args.port, STATE_FILE), flush=True)
    while True:
        conn, _ = srv.accept()
        threading.Thread(target=handle, args=(conn,), daemon=True).start()


if __name__ == "__main__":
    main()
