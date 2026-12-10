#!/usr/bin/env python3
"""合作对局房间服：房间码 / 准备 / seed / 输入包与哈希转发（WebSocket，127.0.0.1）。

协议（JSON 文本帧，两端对称）：
  客户端 → 服务
    {"op":"join","room":"ABCD"}            进房（同一 room 满 2 人即开局）
    {"op":"ready"}                          标记准备（两人都 ready 才开局；也可只靠满员）
    {"op":"input","tick":T,"slot":S,"cmds":[...]}   本帧输入包（可以为空数组）
    {"op":"hash","tick":T,"slot":S,"hash":H}        世界哈希（每 30 帧一次）
    {"op":"bye"}
  服务 → 客户端
    {"op":"welcome","room":R,"slot":1|2,"slots":2,"peer":true|false}
    {"op":"start","seed":N,"stage":ID,"slots":2,"delay":D}
    {"op":"input",...} / {"op":"hash",...}   对端转发（不改内容）
    {"op":"peer_left","slot":S}
    {"op":"error","message":"..."}

为什么服务端只转发不计算：帧同步的对局状态在两端各自演算，服务只做房间与广播。
服务端也做最轻的一致性检查：两端同一 tick 的 hash 不同就广播 desync 并关房。

用法：
  python3 tools/match_server.py [port]
  python3 tools/match_server.py 9600 --delay 3
"""
import argparse
import json
import socket
import sys
import threading
import time

sys.path.insert(0, __file__.rsplit("/", 1)[0])
import debug_hub as hub  # 复用 Reader / read_frame / frame / GUID

MAX_PLAYERS = 2


class Room:
    def __init__(self, code, stage, delay):
        self.code = code
        self.stage = stage
        self.delay = delay
        self.seed = int(time.time() * 1000) % 2147483647
        self.players = []          # [conn, ...]
        self.ready = set()         # slot
        self.hashes = {}           # tick -> {slot: hash}
        self.lock = threading.Lock()
        self.started = False
        self.closed = False


rooms = {}
rooms_lock = threading.Lock()


def send(conn, msg):
    try:
        conn.sendall(hub.frame(0x1, json.dumps(msg, ensure_ascii=False).encode("utf-8")))
        return True
    except Exception:
        return False


def broadcast(room, msg, skip=None):
    for conn in list(room.players):
        if conn is not skip:
            send(conn, msg)


def slot_of(room, conn):
    for i, c in enumerate(room.players):
        if c is conn:
            return i + 1
    return None


def maybe_start(room):
    with room.lock:
        if room.started or len(room.players) < MAX_PLAYERS:
            return
        if room.ready and len(room.ready) < len(room.players):
            return
        room.started = True
    print("[match] room %s start seed=%d stage=%s delay=%d"
          % (room.code, room.seed, room.stage, room.delay), flush=True)
    broadcast(room, {"op": "start", "seed": room.seed, "stage": room.stage,
                     "slots": MAX_PLAYERS, "delay": room.delay})


def drop_room(room):
    with rooms_lock:
        if rooms.get(room.code) is room:
            rooms.pop(room.code, None)
    print("[match] room %s closed" % room.code, flush=True)


def on_message(room, conn, msg):
    op = msg.get("op") if isinstance(msg, dict) else None
    slot = slot_of(room, conn)

    if op == "ready":
        room.ready.add(slot)
        maybe_start(room)
        return

    if op == "input":
        tick = msg.get("tick")
        if not isinstance(tick, int) or tick < 0:
            send(conn, {"op": "error", "message": "input.tick 非法"})
            return
        cmds = msg.get("cmds") or []
        if len(cmds) > 64:
            send(conn, {"op": "error", "message": "单帧命令过多"})
            return
        broadcast(room, {"op": "input", "tick": tick, "slot": slot, "cmds": cmds}, skip=conn)
        return

    if op == "hash":
        tick = msg.get("tick")
        h = msg.get("hash")
        if not isinstance(tick, int) or not isinstance(h, int):
            return
        with room.lock:
            row = room.hashes.setdefault(tick, {})
            row[slot] = h
            peers = dict(row)
            if len(peers) >= MAX_PLAYERS:
                room.hashes.pop(tick, None)
        broadcast(room, {"op": "hash", "tick": tick, "slot": slot, "hash": h}, skip=conn)
        if len(peers) >= MAX_PLAYERS:
            values = {v for v in peers.values()}
            if len(values) > 1:
                print("[match] room %s DESYNC tick=%d %s" % (room.code, tick, peers), flush=True)
                broadcast(room, {"op": "desync", "tick": tick, "hashes": peers})
                room.closed = True
        return

    if op == "bye":
        # 只关自己这条连接：关房会让对端来不及收到 peer_left
        return "close"

    send(conn, {"op": "error", "message": "未知 op: %s" % op})


def handle(conn):
    room = None
    try:
        # --- WebSocket 握手 ---
        data = b""
        while b"\r\n\r\n" not in data:
            chunk = conn.recv(4096)
            if not chunk:
                return
            data += chunk
            if len(data) > 64 * 1024:
                return
        head = data.split(b"\r\n\r\n", 1)[0].decode("latin-1")
        key = None
        for line in head.split("\r\n")[1:]:
            if line.lower().startswith("sec-websocket-key:"):
                key = line.split(":", 1)[1].strip()
        if not key:
            conn.sendall(b"HTTP/1.1 400 Bad Request\r\n\r\n")
            return
        import base64
        import hashlib
        accept = base64.b64encode(
            hashlib.sha1((key + hub.GUID).encode()).digest()).decode()
        conn.sendall((
            "HTTP/1.1 101 Switching Protocols\r\n"
            "Upgrade: websocket\r\nConnection: Upgrade\r\n"
            "Sec-WebSocket-Accept: %s\r\n\r\n" % accept).encode())
        reader = hub.Reader(conn)

        # --- 第一帧必须是 join ---
        opcode, payload = hub.read_frame(reader)
        if opcode is None:
            return
        msg = json.loads(payload.decode("utf-8") or "{}")
        code = str(msg.get("room") or "").strip().upper()[:8] or "LOBBY"
        stage = msg.get("stage")
        delay = int(msg.get("delay") or 3)

        with rooms_lock:
            room = rooms.get(code)
            if room is None:
                room = Room(code, stage, max(0, min(6, delay)))
                rooms[code] = room
            if len(room.players) >= MAX_PLAYERS:
                send(conn, {"op": "error", "message": "房间已满"})
                return
            room.players.append(conn)
            slot = len(room.players)
        send(conn, {"op": "welcome", "room": room.code, "slot": slot,
                    "slots": MAX_PLAYERS, "peer": len(room.players) > 1,
                    "stage": room.stage})
        print("[match] room %s join slot=%d (%d/%d)"
              % (room.code, slot, len(room.players), MAX_PLAYERS), flush=True)
        broadcast(room, {"op": "peer_joined", "slot": slot}, skip=conn)
        maybe_start(room)

        # --- 收发循环 ---
        while not room.closed:
            opcode, payload = hub.read_frame(reader)
            if opcode is None:
                break
            if opcode == 0x8:      # close
                break
            if opcode == 0x9:      # ping
                conn.sendall(hub.frame(0xA, payload or b""))
                continue
            if opcode not in (0x1, 0x2):
                continue
            try:
                msg = json.loads((payload or b"").decode("utf-8"))
            except Exception:
                continue
            if on_message(room, conn, msg) == "close":
                break
    except Exception as e:
        print("[match] connection error: %s" % e, flush=True)
    finally:
        if room is not None:
            slot = slot_of(room, conn)
            with room.lock:
                if conn in room.players:
                    room.players.remove(conn)
                room.ready.discard(slot)
            if slot:
                broadcast(room, {"op": "peer_left", "slot": slot})
            if not room.players:
                drop_room(room)
        try:
            conn.close()
        except Exception:
            pass


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("port", nargs="?", type=int, default=9600)
    ap.add_argument("--delay", type=int, default=3, help="默认输入延迟帧（客户端可覆盖）")
    args = ap.parse_args()

    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", args.port))
    srv.listen(16)
    print("match server on ws://127.0.0.1:%d (rooms of %d, delay=%d)"
          % (args.port, MAX_PLAYERS, args.delay), flush=True)
    while True:
        conn, _ = srv.accept()
        threading.Thread(target=handle, args=(conn,), daemon=True).start()


if __name__ == "__main__":
    main()
