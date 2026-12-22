"""Run after pc_prepare.py. All native credentials use fresh per-test targets."""
import ctypes
from ctypes import wintypes as w
import json
from pathlib import Path
import sys
import unittest
import uuid
from unittest.mock import patch

TOOLS = Path(__file__).resolve().parents[1] / "app" / "tools"
sys.path.insert(0, str(TOOLS))
import pc_platform as bridge
import pc_prepare as prepare
from pc_runtime import activate, active


def legacy_write(target, text):
    # CredWriteW permits binary data. The pywin32 binding requires a string.
    class Credential(ctypes.Structure):
        _fields_ = [
            ("flags", w.DWORD), ("type", w.DWORD), ("target", w.LPWSTR),
            ("comment", w.LPWSTR), ("written", w.FILETIME), ("size", w.DWORD),
            ("blob", ctypes.c_char_p), ("persist", w.DWORD), ("count", w.DWORD),
            ("attributes", w.LPVOID), ("alias", w.LPWSTR), ("user", w.LPWSTR),
        ]

    assert target.startswith("SmartHomeTest-")
    blob = text.encode("utf-8")
    record = Credential(type=1, target=target, size=len(blob), blob=blob, persist=2)
    if not ctypes.windll.advapi32.CredWriteW(ctypes.byref(record), 0):
        raise ctypes.WinError()


class PairingStartup(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        activate()
        import win32cred
        cls.vault = win32cred

    def setUp(self):
        self.root = "SmartHomeTest-" + uuid.uuid4().hex + "/"
        prefix = patch.object(bridge, "ROOT", self.root)
        prefix.start()
        self.addCleanup(prefix.stop)
        self.addCleanup(self.clean)

    def clean(self):
        names = ["m6/identity", "m6/phone/test", "m7/mijia/current"]
        names += ["m7/mijia/" + slot + "/" + field for slot in "ab"
                  for field in ("userId", "ua", "serviceToken", "expireTime")]
        errors = []
        for name in names:
            try:
                self.vault.CredDelete(self.root + name, 1)
            except Exception as exc:
                if getattr(exc, "winerror", None) != 1168:
                    errors.append(name)
            try:
                self.vault.CredRead(self.root + name, 1)
                errors.append(name)
            except Exception as exc:
                if getattr(exc, "winerror", None) != 1168:
                    errors.append(name)
        self.assertFalse(errors)

    def test_real_vault_round_trip(self):
        identity = bridge.identity(False)
        self.assertTrue(identity == bridge.identity(False))
        self.assertEqual(bridge.run(dict(cmd="load", id="test")), {})
        self.assertTrue(bridge.run(dict(cmd="save", id="test", token="fixture"))["ok"])
        self.assertEqual(bridge.run(dict(cmd="load", id="test")), {"token": "fixture"})
        for ua in ("测试", "fake-agent"):
            session = dict(userId="fixture", ua=ua, serviceToken="dummy", expireTime=12345)
            self.assertTrue(bridge.run(dict(cmd="mi_save", session=session))["ok"])
            self.assertEqual(bridge.run(dict(cmd="mi_load")), dict(session, expireTime="12345"))

    def test_utf8_records_and_corrupt_identity(self):
        legacy_write(self.root + "m6/identity", '{"host":"legacy"}')
        self.assertEqual(bridge.identity(False), {"host": "legacy"})
        legacy_write(self.root + "m6/phone/test", "old")
        self.assertEqual(bridge.run(dict(cmd="load", id="test")), {"token": "old"})
        legacy_write(self.root + "m7/mijia/current", '{"slot":"a","fields":["ua"]}')
        legacy_write(self.root + "m7/mijia/a/ua", "原会话")
        self.assertEqual(bridge.run(dict(cmd="mi_load")), {"ua": "原会话"})
        legacy_write(self.root + "m6/identity", "{")
        with self.assertRaises(json.JSONDecodeError):
            bridge.identity(False)
        self.assertEqual(bridge.read(self.vault, "m6/identity"), "{")

    def test_corrupt_session_is_not_treated_as_missing(self):
        self.assertEqual(bridge.run(dict(cmd="mi_load")), {})
        legacy_write(self.root + "m7/mijia/current", "null")
        for request in [dict(cmd="mi_load"), dict(cmd="mi_save", session=dict(ua="fake"))]:
            with self.assertRaises(ValueError):
                bridge.run(request)
        self.assertEqual(bridge.read(self.vault, "m7/mijia/current"), "null")

    def test_missing_vault_module(self):
        with patch.dict(sys.modules, {"win32cred": None}):
            with self.assertRaises(ImportError):
                prepare.validate(active())

    def test_ready_reuses_environment(self):
        with patch.object(prepare, "pip", side_effect=AssertionError):
            self.assertEqual(prepare.prepare(), "ok")


if __name__ == "__main__":
    unittest.main()
