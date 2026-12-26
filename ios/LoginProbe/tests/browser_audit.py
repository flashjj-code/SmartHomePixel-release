"""Simulator-only, read-only AX inspection. Never serialize browser content."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time


def classify(tree):
    text = json.dumps(tree, ensure_ascii=False).lower()
    if re.search(r'&&&start|70016|_json=|"(?:location|ssecurity|ticket)"\s*:|\\?"code\\?"\s*:', text):
        return "json"
    for reason, hint in [
        ("not-bound", "无法核对本次登录"), ("unsafe", "地址异常"), ("not-html", "未返回登录页面"),
        ("unexpected", "响应异常"), ("offline", "连接中断"), ("refused", "请求被拒绝"),
        ("timeout", "等待超时")
    ]:
        if hint in text:
            return reason
    if not re.search(r'(?<![a-z0-9._@/-])account\.xiaomi\.com(?![a-z0-9._:@/-])', text):
        return "no-exact-domain"
    if re.search(r'二维码|扫码|qr\s*code|scan (?:this|the) code', text):
        return "qr-visible"
    if re.search(r'@[\w.-]+\.[a-z]{2,}|\d{7,}|[?&]\w+=|[a-z0-9_+-]{32,}', text):
        # Inspect only visible labels below. AX metadata also has long opaque IDs.
        labels = []

        def visit(value):
            if isinstance(value, dict):
                for key, v in value.items():
                    if key.lower() in ("axlabel", "axvalue", "label", "value") and isinstance(v, str):
                        labels.append(v)
                    visit(v)
            elif isinstance(value, list):
                for v in value:
                    visit(v)
        visit(tree)
        if re.search(r'@[\w.-]+\.[a-z]{2,}|\d{7,}|[?&]\w+=|[a-z0-9_+-]{32,}', " ".join(labels).lower()):
            return "sensitive"
    if not re.search(r'textfield|text field|securetext|文本栏|输入框', text):
        return "no-fields"
    if not re.search(r'button|按钮', text) or not re.search(r'sign in|log in|登录', text):
        return "no-login"
    if not re.search(r'password|密码|email|邮箱|phone number|手机号码|手机号|xiaomi account|小米账|小米帐', text):
        return "no-identity-control"
    return "controls"


def execute(args, data=None):
    return subprocess.run(args, input=data, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          timeout=20, check=True).stdout


def inspect(axe, device, web=False):
    command = [axe, "describe-ui", "--udid", device]
    tree = json.loads(execute(command))
    if web:
        try:
            return [tree, json.loads(execute(command + ["--agent", "--web"]))]
        except (ValueError, subprocess.SubprocessError):
            pass
    return tree


def audit():
    axe, device, folder, helper, destination = sys.argv[1:]
    folder = Path(folder)
    # Verify the reader and stdout-only screenshot transport before the single launch.
    simctl = ["xcrun", "simctl"]
    capture = simctl + ["io", device, "screenshot", "--type=png", "-"]
    if "未登录" not in json.dumps(inspect(axe, device), ensure_ascii=False):
        return "reader-unavailable"
    if not execute(capture).startswith(b"\x89PNG"):
        return "capture-unavailable"
    bundle = "com.smarthomepixel.loginprobe"
    execute(simctl + ["terminate", device, bundle])
    os.environ["SIMCTL_CHILD_OS_ACTIVITY_MODE"] = "disable"
    os.environ["SIMCTL_CHILD_CFNETWORK_DIAGNOSTICS"] = "0"
    execute(simctl + ["launch", device, bundle, "anonymous"])
    end = time.monotonic() + 85
    outcome = "not-loaded"
    printed = False
    while time.monotonic() < end:
        time.sleep(2)
        if not printed and (folder / "api-host").exists():
            host = (folder / "api-host").read_text()
            if re.fullmatch(r"(?:(?:ak|c[0-9]{1,3})\.)?account\.xiaomi\.com", host):
                print("Scan API host", host)
            printed = True
        if (folder / "page-validated").exists() and not (folder / "reported").exists():
            print("Round match and HTML preflight passed: account.xiaomi.com")
            (folder / "reported").touch()
        loaded = (folder / "loaded").exists()
        outcome = classify(inspect(axe, device, loaded))
        if outcome in {"json", "unsafe", "not-bound", "not-html", "unexpected", "offline",
                       "refused", "sensitive", "timeout", "qr-visible"}:
            return outcome
        if loaded and outcome == "controls":
            time.sleep(1)
            if classify(inspect(axe, device, True)) != "controls":
                return "unstable"
            # Bytes stay in pipes. The helper emits only verified static label crops.
            try:
                safe = execute([helper], execute(capture))
            except subprocess.SubprocessError:
                return "controls-crop-withheld"
            if not safe.startswith(b"\x89PNG") or classify(inspect(axe, device, True)) != "controls":
                return "unstable"
            Path(destination).write_bytes(safe)
            return "verified"
    return "not-loaded" if outcome == "controls" else outcome


if __name__ == "__main__":
    try:
        result = audit()
    except Exception:
        result = "inspection-unavailable"
    print("Anonymous Safari check:", result)
    sys.exit(0 if result == "verified" else 1)
