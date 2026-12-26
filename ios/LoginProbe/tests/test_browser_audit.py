"""Offline examples only. Do not request a live page in this test."""
from browser_audit import classify, read_one_frame
from io import BytesIO

sample = b"\xff\xd8fixture\xff\xd9"
wire = len(sample).to_bytes(4, "big") + sample
stream = BytesIO(wire * 2)
assert read_one_frame(stream) == sample and stream.tell() == len(wire)
for invalid in (b"status", wire[:-3], b"\x00\x00\x00\x04fake"):
    try:
        read_one_frame(BytesIO(invalid))
        raise AssertionError()
    except ValueError:
        pass
domain = {"AXLabel": "account.xiaomi.com"}
fields = [{"type": "TextField", "AXLabel": "Password"}, {"type": "Button", "AXLabel": "Sign in"}]
assert classify([domain] + fields) == "controls"
web = ["w1|tap,typeText|text-field|Password||", "w2|tap|button|Sign in||"]
assert classify([domain, {"rows": web}]) == "controls"
assert classify([domain, {"rows": web[1:]}]) == "no-fields"
assert classify([domain, {"rows": web[:1]}]) == "no-login"
assert classify([{"AXLabel": "http://localhost:8080/form"}] + fields, fixture=True) == "controls"
assert classify([{"AXLabel": "https://account.xiaomi.com/fe/service/login"}] + fields) == "controls"
assert classify([{"AXLabel": "http://account.xiaomi.com/fe/service/login"}] + fields) != "controls"
assert classify([domain]) != "controls"
assert classify(fields) != "controls"
assert classify([{"AXLabel": "account.xiaomi.com.invalid"}] + fields) != "controls"
for marker in ['&&&START&&&{}', '{"code": 70016}', '{"code":0}', '扫一扫二维码', '扫码登录']:
    assert classify([domain, {"AXValue": marker}] + fields) != "controls"
assert classify([domain, {"AXLabel": "?" + "x=" + "x"}] + fields) == "sensitive"
print("PASS browser evidence preflight")

# Exercise the controller offline. No subprocess or network is permitted here.
import contextlib
import io
import json
import os
from pathlib import Path
import tempfile
from unittest.mock import patch
import browser_audit as audit


def scenario(case):
    with tempfile.TemporaryDirectory() as work:
        folder = Path(work)
        destination = folder / "safe.png"
        permit = folder / "reader-permit"
        captures = []
        def fake_execute(command, data=None):
            if "launch" in command:
                (folder / "reader-ready").touch()
            if "describe-ui" in command:
                if case == "reader-error":
                    raise OSError()
                if not permit.exists():
                    return json.dumps([{"AXLabel": "未登录"}, {"AXLabel": "浏览页登录"}, {"AXLabel": "保存登录码"}]).encode()
                (folder / "loaded").touch()
                (folder / "audit-stage").write_text("regionalLocation" if case == "race" else "safari")
                if case == "race":
                    return json.dumps([{"AXLabel": "地址异常，停止验证"}]).encode()
                if case == "late-error":
                    raise OSError()
                if case == "json":
                    return json.dumps([domain, {"AXLabel": "&&&START&&&{}"}] + fields).encode()
                return json.dumps([domain] + fields).encode()
            if "screenshot" in command:
                captures.append(permit.exists())
                return b"\xff\xd8fixture\xff\xd9"
            if command[0] == "helper":
                if "--preflight" in command:
                    if case == "ocr-error":
                        raise OSError()
                    return b""
                return b"\x89PNGsafe"
            return b""
        args = ["audit", "axe", "device", str(folder), "helper", str(destination)]
        def fake_capture(*args):
            return fake_execute(["screenshot"])
        def fake_inspect(*args, **kwargs):
            return json.loads(fake_execute(["describe-ui"]))
        with patch.object(audit, "capture_frame", fake_capture), patch.object(audit, "execute", fake_execute), patch.object(audit, "inspect", fake_inspect), patch.object(audit.time, "sleep"), \
             patch.object(audit.sys, "argv", args), patch.dict(os.environ, ANONYMOUS_CHECK="true", READER_VERIFIED="true"), \
             contextlib.redirect_stdout(io.StringIO()) as log:
            code = audit.main()
        assert "fixture" not in log.getvalue()
        if case in ("reader-error", "ocr-error"):
            assert code == 2 and "not-run" in log.getvalue() and not permit.exists()
        elif case in ("json", "late-error", "race"):
            if case == "race":
                assert "regionalLocation" in log.getvalue()
            assert code == 1 and "failed" in log.getvalue() and permit.exists()
            assert True not in captures
        else:
            assert code == 0 and "verified" in log.getvalue()
            assert captures == [False, True] and destination.read_bytes() == b"\x89PNGsafe"
        assert destination.exists() == (case == "ok")


for case in ("reader-error", "ocr-error", "json", "late-error", "race", "ok"):
    scenario(case)
print("PASS offline audit states")
