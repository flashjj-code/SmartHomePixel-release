"""Loopback fixture only. No credentials are written to the report."""
import base64
import hashlib
import hmac
import http.client
import json
import secrets
import socket
import ssl
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "artifacts/verify"
LOG = OUT / "rereview"
LOG.mkdir(parents=True, exist_ok=True)
CERT = ROOT / "app/tests/fixtures/m25/a.cert.pem"
DEVICE = "test-phone"
report = {"protocol": "HTTP/1.1 over TLS", "steps": [], "status": "FAIL"}


def b64(data):
    return base64.b64encode(data).decode()


def decode(value):
    return base64.b64decode(value, validate=True)


def sha(data):
    return hashlib.sha256(data).digest()


def mac(key, message):
    return hmac.digest(key, message, "sha256")


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def step(name):
    row = {"name": name, "status": "FAIL"}
    report["steps"].append(row)
    return row


def exercise(root, qr):
    port = qr["port"]
    report["port"] = port
    der = ssl.PEM_cert_to_DER_cert(CERT.read_text())
    require(48271 <= port <= 48290 and decode(qr["cert_der_b64"]) == der, "QR mismatch")
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.load_verify_locations(cafile=str(CERT))
    token = None

    def request(name, path, obj=None, expected=200, signed=True, headers=None):
        row = step(name)
        method = "GET" if obj is None else "POST"
        body = b"" if obj is None else json.dumps(obj).encode()
        if signed and headers is None:
            ts = str(int(time.time()))
            nonce = secrets.token_hex(16)
            canonical = method + path + ts + nonce + sha(body).hex()
            headers = {"X-SH-Device": DEVICE, "X-SH-Timestamp": ts, "X-SH-Nonce": nonce,
                       "X-SH-Sig": b64(mac(token, canonical.encode()))}
        conn = http.client.HTTPSConnection("localhost", port, context=ctx, timeout=6)
        try:
            conn.connect()
            require(hmac.compare_digest(conn.sock.getpeercert(True), der), "certificate mismatch")
            row["tls"] = conn.sock.version()
            conn.request(method, path, body, headers or {})
            response = conn.getresponse()
            row["http"] = response.status
            require(response.version == 11 and response.status == expected, "unexpected HTTP result")
            return json.loads(response.read()), row, headers
        finally:
            conn.close()

    nonce = secrets.token_bytes(16)
    sid = qr["sid"]
    challenge = decode(qr["challenge"])
    start, row, _ = request("start", "/pair/start", {"sid": sid, "client_device_id": DEVICE,
                                                     "client_nonce": b64(nonce)}, signed=False)
    require(start["started"], "pair start failed")
    row["status"] = "PASS"
    pin = int.from_bytes(sha(challenge + sha(der) + nonce)[:4], "big") % 1000000
    key = f"{pin:06d}".encode() + challenge
    proof = mac(key, DEVICE.encode() + nonce + sid.encode())
    wrong = bytes([proof[0] ^ 1]) + proof[1:]
    denied, row, _ = request("wrong_mac", "/pair/verify", {"sid": sid, "client_mac": b64(wrong)},
                             expected=403, signed=False)
    require(denied == {"error": "bad_mac"}, "wrong MAC rejection")
    row.update(status="PASS", reason="bad_mac")
    result, row, _ = request("pair", "/pair/verify", {"sid": sid, "client_mac": b64(proof)}, signed=False)
    token = decode(result["lan_bind_token"])
    expected = mac(key, qr["pc_id"].encode() + nonce + token)
    require(len(token) == 32 and hmac.compare_digest(expected, decode(result["server_mac"])), "server MAC")
    row.update(status="PASS", server_mac_verified=True, token_bytes=len(token))
    homes, row, headers = request("homes", "/homes")
    require(homes == {"home-a": 1}, "version mismatch")
    row.update(status="PASS", homes=homes)
    for name, path, reason in [("cross_endpoint", "/homes/home-a/map", "signature"),
                               ("repeat_nonce", "/homes", "replay")]:
        result, row, _ = request(name, path, expected=401, headers=headers)
        require(result["error"] == reason, "wrong rejection")
        row.update(status="PASS", reason=reason)
    package, row, _ = request("download", "/homes/home-a/map")
    data = decode(package["files"]["map.json"])
    require(data == (root / "v1/map.json").read_bytes() and package["manifest"] == manifest("map.json", data)
            and len(package["files"]) == 1, "map mismatch")
    row.update(status="PASS", bytes=len(data), manifest_verified=True)
    capture = secrets.token_bytes(256)
    upload = {"capture_id": "cap_1", "manifest": manifest("frame", capture),
              "files": {"frame": b64(capture[::-1])}}
    target = root / "captures/cap_1/frame"
    result, row, _ = request("tampered_upload", "/homes/home-a/captures", upload, 422)
    require(result["error"] == "schema" and not target.exists(), "invalid capture accepted")
    row["status"] = "PASS"
    upload["files"]["frame"] = b64(capture)
    result, row, _ = request("upload", "/homes/home-a/captures", upload, 201)
    require(result["stored"] and target.read_bytes() == capture, "disk mismatch")
    row.update(status="PASS", disk_verified=True, bytes=len(capture), path="captures/cap_1/frame")


def manifest(name, data):
    return {"version": 1, "files": [{"path": name, "bytes": len(data), "sha256": sha(data).hex()}]}


def run(root, fallback):
    ready = root / "ready.json"
    row = step("fallback" if fallback else "listen")
    (root / "v1").mkdir()
    (root / "v1/map.json").write_bytes(b'{"map_version":1}')
    prefix = "fallback" if fallback else "server"
    err = LOG / (prefix + ".stderr")
    with (LOG / (prefix + ".stdout")).open("wb") as stdout, err.open("wb") as stderr:
        process = subprocess.Popen([sys.argv[1], "--headless", "--path", str(ROOT / "app"),
                                    "--script", "res://tools/run_minimal_sync_server.gd", "--",
                                    "--root=" + root.as_posix(), "--ready=" + ready.as_posix()],
                                   stdout=stdout, stderr=stderr)
        try:
            deadline = time.monotonic() + 8
            while not ready.exists() or not ready.stat().st_size:
                require(process.poll() is None and time.monotonic() < deadline, "startup failed")
                time.sleep(.02)
            qr = json.loads(ready.read_bytes())
            require((48272 if fallback else 48271) <= qr["port"] <= 48290, "port range")
            row.update(status="PASS", port=qr["port"])
            if not fallback:
                exercise(root, qr)
        finally:
            Path(str(ready) + ".stop").touch()
            try:
                process.wait(timeout=8)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
                raise
    row = step(prefix + "_exit")
    row.update(exit_code=process.returncode, stderr_bytes=err.stat().st_size)
    require(process.returncode == 0 and not err.stat().st_size, "check server logs")
    row["status"] = "PASS"


try:
    with tempfile.TemporaryDirectory() as folder:
        run(Path(folder), False)
    with socket.socket() as occupied, tempfile.TemporaryDirectory() as folder:
        occupied.bind(("127.0.0.1", 48271))
        occupied.listen()
        run(Path(folder), True)
    report["status"] = "PASS"
except Exception as exc:
    report["reason"] = type(exc).__name__ + (": " + str(exc) if type(exc) is ValueError else "")
    raise
finally:
    (OUT / "m25_sync_e2e.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report))
