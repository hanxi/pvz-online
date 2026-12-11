#!/usr/bin/env python3
"""TLS 集成测试：自签 CA、https、wss、证书校验失败、降级拦截。

依赖：openssl、lua、python3。用于 make test-tls。
"""
import os
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LUA = os.environ.get("LUA", "lua")


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def gen_ca(path):
    path.mkdir(parents=True, exist_ok=True)
    cert, key = path / "cert.pem", path / "key.pem"
    subprocess.run(
        [
            "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
            "-keyout", str(key), "-out", str(cert), "-days", "2",
            "-subj", "/CN=PVZ Test CA",
            "-addext", "basicConstraints=critical,CA:TRUE",
            "-addext", "keyUsage=critical,keyCertSign,cRLSign",
        ],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    return str(cert), str(key)


def gen_server(path, ca_cert, ca_key, san):
    path.mkdir(parents=True, exist_ok=True)
    cert, key, csr = path / "cert.pem", path / "key.pem", path / "req.csr"
    ext = path / "ext.cnf"
    ext.write_text(
        "[v3]\nsubjectAltName=%s\nbasicConstraints=CA:FALSE\n"
        "keyUsage=digitalSignature,keyEncipherment\n"
        "extendedKeyUsage=serverAuth\n" % san
    )
    subprocess.run(
        [
            "openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes",
            "-keyout", str(key), "-out", str(csr), "-subj", "/CN=localhost",
        ],
        check=True,
        cwd=str(path),
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    subprocess.run(
        [
            "openssl", "x509", "-req", "-in", str(csr),
            "-CA", ca_cert, "-CAkey", ca_key, "-CAcreateserial",
            "-out", str(cert), "-days", "1",
            "-extfile", str(ext), "-extensions", "v3",
        ],
        check=True,
        cwd=str(path),
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    return str(cert), str(key)


def wait_port(port, timeout=8):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            s = socket.create_connection(("127.0.0.1", port), timeout=0.2)
            s.close()
            return True
        except OSError:
            time.sleep(0.05)
    return False


def start(args):
    return subprocess.Popen(
        args, cwd=str(ROOT), stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True,
    )


def main():
    with tempfile.TemporaryDirectory(prefix="pvz-tls-") as td:
        tmp = Path(td)
        ca_cert, ca_key = gen_ca(tmp / "ca")
        bad_ca, _ = gen_ca(tmp / "other-ca")
        good_cert, good_key = gen_server(tmp / "good", ca_cert, ca_key,
                                         "DNS:localhost,IP:127.0.0.1")
        bad_cert, bad_key = gen_server(tmp / "bad", ca_cert, ca_key, "DNS:localhost")

        good = free_port()
        bad = free_port()
        wss = free_port()
        plain = free_port()
        procs = []
        try:
            procs.append(start([sys.executable, "tools/http_echo_server.py", str(good),
                                "--cert", good_cert, "--key", good_key]))
            procs.append(start([sys.executable, "tools/http_echo_server.py", str(bad),
                                "--cert", bad_cert, "--key", bad_key]))
            procs.append(start([sys.executable, "tools/ws_echo_server.py", str(wss),
                                "--cert", good_cert, "--key", good_key]))
            procs.append(start([sys.executable, "tools/http_echo_server.py", str(plain)]))
            for port in (good, bad, wss, plain):
                if not wait_port(port):
                    raise RuntimeError("server did not start on %d" % port)

            env = os.environ.copy()
            env["PVZ_TLS_CA"] = ca_cert
            cmd = [
                LUA, "tests/net/tls.lua",
                "https://127.0.0.1:%d" % good,
                "https://127.0.0.1:%d" % bad,
                "wss://127.0.0.1:%d" % wss,
                "http://127.0.0.1:%d" % plain,
                ca_cert,
                bad_ca,
            ]
            r = subprocess.run(cmd, cwd=str(ROOT), env=env, text=True)
            if r.returncode != 0:
                raise SystemExit(r.returncode)

            env_insecure = env.copy()
            env_insecure["PVZ_TLS_INSECURE"] = "1"
            cmd_insecure = cmd + ["insecure"]
            r = subprocess.run(cmd_insecure, cwd=str(ROOT), env=env_insecure, text=True)
            if r.returncode != 0:
                raise SystemExit(r.returncode)
        finally:
            for p in procs:
                p.terminate()
            for p in procs:
                try:
                    p.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    p.kill()


if __name__ == "__main__":
    main()
