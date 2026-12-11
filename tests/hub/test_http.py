#!/usr/bin/env python3
"""调试 hub 自测：agent HTTP API + WS 游戏链路。

用法：python3 tests/hub/test_http.py   （需先 make lsocket-test）
"""
import json
import os
import socket
import subprocess
import sys
import time
import unittest
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LUA = os.environ.get("LUA", "lua")


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


class HubTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.port = free_port()
        cls.hub = subprocess.Popen(
            [sys.executable, os.path.join(ROOT, "tools/debug_hub.py"), str(cls.port)],
            cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        )
        cls.base = "http://127.0.0.1:%d" % cls.port
        cls.wait_for(lambda: cls.request("GET", "/v1/health")[0] == 200, 5)

        cls.game = subprocess.Popen(
            [LUA, os.path.join(ROOT, "tests/hub/ws.lua"), str(cls.port)],
            cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        )

        def ready():
            status, _headers, body = cls.request("GET", "/v1/health")
            return (status == 200 and body["data"]["ws"] == 1
                    and body["data"]["hello"] is not None
                    and body["data"]["state_seq"] >= 1)

        cls.wait_for(ready, 8)

    @classmethod
    def tearDownClass(cls):
        if cls.game.poll() is None:
            cls.game.terminate()
        try:
            cls.game.communicate(timeout=3)
        except subprocess.TimeoutExpired:
            cls.game.kill()
            cls.game.communicate()
        cls.hub.terminate()
        try:
            cls.hub.communicate(timeout=3)
        except subprocess.TimeoutExpired:
            cls.hub.kill()
            cls.hub.communicate()

    @classmethod
    def wait_for(cls, fn, timeout):
        deadline = time.time() + timeout
        while time.time() < deadline:
            try:
                if fn():
                    return
            except Exception:
                pass
            time.sleep(0.05)
        raise AssertionError("condition not met within %.1fs" % timeout)

    @classmethod
    def request(cls, method, path, obj=None, headers=None, timeout=10):
        if obj is None:
            data = None
        elif isinstance(obj, (bytes, bytearray)):
            data = bytes(obj)
        else:
            data = json.dumps(obj).encode()
        req = urllib.request.Request(cls.base + path, data=data, method=method)
        if data is not None and headers is None:
            req.add_header("Content-Type", "application/json")
        for key, value in (headers or {}).items():
            req.add_header(key, value)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                raw = resp.read()
                return resp.status, dict(resp.headers), json.loads(raw)
        except urllib.error.HTTPError as e:
            raw = e.read()
            return e.code, dict(e.headers), json.loads(raw) if raw else None

    def test_health(self):
        status, _headers, body = self.request("GET", "/v1/health")
        self.assertEqual(status, 200)
        self.assertEqual(body["code"], 0)
        self.assertEqual(body["data"]["ws"], 1)
        self.assertEqual(body["data"]["hello"]["game"], "pvz")
        self.assertGreaterEqual(body["data"]["state_seq"], 1)

    def test_state(self):
        status, _headers, body = self.request("GET", "/v1/state")
        self.assertEqual(status, 200)
        self.assertEqual(body["message"], "ok")
        seq = body["data"]["seq"]
        self.assertEqual(body["data"]["state"]["marker"], "lua")

        status, _headers, body = self.request("GET", "/v1/state?since=%d" % seq)
        self.assertEqual(status, 200)
        self.assertEqual(body["message"], "unchanged")
        self.assertTrue(body["data"]["unchanged"])

    def test_cmd_ack_and_idempotent(self):
        cmd = {"id": "ack-1", "k": "spawn", "kind": "ConeZombie", "row": 2}
        status, _headers, body = self.request("POST", "/v1/cmd?wait=5", cmd)
        self.assertEqual(status, 200)
        self.assertEqual(body["code"], 0)
        self.assertEqual(body["data"]["state"], "acked")
        self.assertTrue(body["data"]["ok"])
        first_ack = body["data"]["ack"]

        status, _headers, body = self.request("POST", "/v1/cmd?wait=0", cmd)
        self.assertEqual(status, 200)
        self.assertEqual(body["data"]["ack"], first_ack)
        self.assertTrue(body["data"]["ok"])

    def test_cmd_fail_ack(self):
        status, _headers, body = self.request(
            "POST", "/v1/cmd?wait=5", {"id": "fail-1", "k": "fail"})
        self.assertEqual(status, 200)
        self.assertEqual(body["data"]["state"], "acked")
        self.assertFalse(body["data"]["ok"])

    def test_cmd_conflict(self):
        self.request("POST", "/v1/cmd?wait=5", {"id": "dup-1", "k": "spawn", "row": 1})
        status, _headers, body = self.request(
            "POST", "/v1/cmd?wait=5", {"id": "dup-1", "k": "speed", "value": 2})
        self.assertEqual(status, 409)
        self.assertEqual(body["code"], 409)

    def test_cmd_pending_and_query(self):
        status, _headers, body = self.request(
            "POST", "/v1/cmd?wait=0", {"id": "slow-1", "k": "slow"})
        self.assertEqual(status, 202)
        self.assertEqual(body["data"]["state"], "pending")

        status, _headers, body = self.request("GET", "/v1/cmd/slow-1")
        self.assertEqual(status, 200)
        self.assertEqual(body["data"]["state"], "pending")

        def acked():
            status, _headers, body = self.request("GET", "/v1/cmd/slow-1")
            return status == 200 and body["data"]["state"] == "acked"

        self.wait_for(acked, 5)

    def test_unknown_cmd_id(self):
        status, _headers, body = self.request("GET", "/v1/cmd/nope")
        self.assertEqual(status, 404)
        self.assertEqual(body["code"], 404)

    def test_validation(self):
        status, _headers, _body = self.request(
            "POST", "/v1/cmd", {"k": "spawn"}, headers={"Content-Type": "text/plain"})
        self.assertEqual(status, 415)

        status, _headers, _body = self.request("POST", "/v1/cmd", {"k": 1})
        self.assertEqual(status, 400)

        status, _headers, _body = self.request("POST", "/v1/cmd", b"{bad")
        self.assertEqual(status, 400)

        status, _headers, _body = self.request("POST", "/v1/cmd")
        self.assertEqual(status, 400)

    def test_methods(self):
        status, _headers, _body = self.request("GET", "/v1/cmd")
        self.assertEqual(status, 405)
        status, _headers, _body = self.request("POST", "/v1/health", {})
        self.assertEqual(status, 405)
        status, _headers, _body = self.request("OPTIONS", "/v1/cmd")
        self.assertEqual(status, 405)
        status, _headers, _body = self.request("GET", "/nope")
        self.assertEqual(status, 404)

    def test_z_no_game_503(self):
        status, _headers, body = self.request(
            "POST", "/v1/cmd?wait=5", {"id": "quit-1", "k": "quit"})
        self.assertEqual(status, 200)
        self.assertTrue(body["data"]["ok"])

        def gone():
            status, _headers, body = self.request("GET", "/v1/health")
            return status == 200 and body["data"]["ws"] == 0

        self.wait_for(gone, 5)
        status, _headers, body = self.request(
            "POST", "/v1/cmd?wait=1", {"k": "spawn", "row": 1})
        self.assertEqual(status, 503)
        self.assertEqual(body["code"], 503)


if __name__ == "__main__":
    unittest.main(verbosity=2)
