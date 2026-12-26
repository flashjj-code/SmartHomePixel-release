"""Offline examples only. Do not request a live page in this test."""
from browser_audit import classify

domain = {"AXLabel": "account.xiaomi.com"}
fields = [{"type": "TextField", "AXLabel": "Password"}, {"type": "Button", "AXLabel": "Sign in"}]
assert classify([domain] + fields) == "controls"
assert classify([domain]) != "controls"
assert classify(fields) != "controls"
assert classify([{"AXLabel": "account.xiaomi.com.invalid"}] + fields) != "controls"
for marker in ['&&&START&&&{}', '{"code": 70016}', '{"code":0}', '扫一扫二维码', '扫码登录']:
    assert classify([domain, {"AXValue": marker}] + fields) != "controls"
assert classify([domain, {"AXLabel": "?" + "x=" + "x"}] + fields) == "sensitive"
print("PASS browser evidence preflight")
