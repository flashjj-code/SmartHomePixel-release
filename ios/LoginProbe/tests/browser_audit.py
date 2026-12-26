"""Simulator-only, read-only AX inspection. Never serialize browser content."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time


def classify(tree, *, fixture=False):
    text = json.dumps(tree, ensure_ascii=False).lower()
    if re.search(r'\{\s*"(?:code|message|error|location|sid)"\s*:', text.replace(chr(92), "")):
        return "json"
    if re.search(r'&&&start|70016|_json=|"(?:location|ssecurity|ticket)"\s*:|\\?"code\\?"\s*:', text):
        return "json"
    for reason, hint in [
        ("not-bound", "无法核对本次登录"), ("unsafe", "地址异常"), ("not-html", "未返回登录页面"),
        ("unexpected", "响应异常"), ("offline", "连接中断"), ("refused", "请求被拒绝"),
        ("timeout", "等待超时")
    ]:
        if hint in text:
            return reason
    domain = "localhost" if fixture else "account.xiaomi.com"
    suffix = r'(?![a-z0-9._@-])' if fixture else r'(?![a-z0-9._:@/-])'
    origin = "http" if fixture else "https"
    bare = re.search(r'(?<![a-z0-9._@/-])' + re.escape(domain) + suffix, text)
    absolute = re.search(r'(?<![a-z0-9+.-])' + origin + r'://' + re.escape(domain)
                         + (r':\d+/' if fixture else r'/fe/service/login(?:[?"]|$)'), text)
    if not (bare or absolute):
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
    # Require actual controls, not a JSON/error page mentioning field names.
    controls = []

    def collect(node):
        if isinstance(node, dict):
            role = str(node.get("role") or node.get("type") or node.get("AXRole") or "").lower()
            name = str(node.get("label") or node.get("AXLabel") or node.get("name") or "").lower()
            controls.append((role, name))
            for item in node.values():
                collect(item)
        elif isinstance(node, list):
            for item in node:
                collect(item)
        elif isinstance(node, str):
            for row in node.splitlines():
                cells = row.split("|")
                if len(cells) >= 4 and re.fullmatch(r"w[0-9]+", cells[0]):
                    controls.append((cells[2].lower(), cells[3].lower()))

    collect(tree)
    if not any(re.search(r'text[- ]?field|securetext|textbox|文本栏|输入框', r) for r, _ in controls):
        return "no-fields"
    if not any(re.search(r'button|按钮', r) and re.fullmatch(r'sign in|log in|login|登录|登入', n.strip())
               for r, n in controls):
        return "no-login"
    if not re.search(r'password|密码|email|邮箱|phone number|手机号码|手机号|xiaomi account|小米账|小米帐', text):
        return "no-identity-control"
    return "controls"


def execute(args, data=None):
    # The first simulator launch may need to initialize Safari's services.
    timeout = 150 if args[:2] == ["xcrun", "simctl"] else 60
    return subprocess.run(args, input=data, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          timeout=timeout, check=True).stdout


def read_one_frame(pipe):
    length = int.from_bytes(pipe.read(4), "big")
    if not 4 <= length <= 12_000_000:
        raise ValueError()
    frame = pipe.read(length)
    if len(frame) != length or not frame.startswith(b"\xff\xd8") or not frame.endswith(b"\xff\xd9"):
        raise ValueError()
    return frame


def capture_frame(axe, device):
    # AXe's raw stdout protocol supplies one length-prefixed JPEG. Never open
    # a video file or record a sequence. Stop the producer at the first frame.
    from threading import Timer
    with subprocess.Popen([axe, "stream-video", "--udid", device, "--format", "raw",
                           "--quality", "100", "--fps", "1"],
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as child:
        timer = Timer(60, child.kill)
        timer.start()
        try:
            return read_one_frame(child.stdout)
        finally:
            timer.cancel()
            child.terminate()
            try:
                child.wait(timeout=3)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()


def inspect(axe, device, web=False, fixture=False):
    command = [axe, "describe-ui", "--udid", device]
    modes = [("minimal", ["--minimal-keys"]), ("native", [])]
    if web:
        modes.append(("web", ["--agent", "--web"]))
    trees = []
    # The hosting application tree does not include the Safari address bar
    # or static WebContent. Read individual elements without sending any input.
    if web:
        modes.extend([("address", ["--point", p]) for p in ("195,72", "195,90", "195,60")])
        modes.extend([("content", ["--point", p]) for p in
                      ("48,108", "80,125", "50,148", "120,171", "120,211", "100,266", "100,285", "162,335", "165,390")])
    for name, options in modes:
        if name in ("address", "content"):
            if fixture and any("未登录" in json.dumps(t, ensure_ascii=False) for t in trees):
                break
            current = classify(trees, fixture=fixture)
            if current in ("json", "controls", "qr-visible", "sensitive"):
                break
            if name == "address" and current != "no-exact-domain":
                continue
        if trees and name == "native":
            continue
        try:
            read = subprocess.run(command + options, capture_output=True, timeout=65)
            if read.returncode:
                if fixture:
                    failure = read.stderr.lower() + read.stdout.lower()
                    categories = [b"timeout", b"timed out", b"framework", b"xcode", b"connection", b"permission",
                                  b"not booted", b"not found", b"unable to locate", b"axserver", b"treeunavailable"]
                    tags = [word.decode() for word in categories if word in failure]
                    print("AX mode", name, "exit", read.returncode, tags, flush=True)
                continue
            tree = json.loads(read.stdout)
            if tree:
                trees.append(tree)
                if fixture:
                    summary = json.dumps(tree, ensure_ascii=False).lower()
                    hints = [tag for tag in ("localhost", "safari", "webview", "textfield", "text-field", "button",
                                               "password", "sign in", "start", "alert", "springboard")
                             if tag in summary]
                    print("AX mode", name, classify(trees, fixture=True), hints, flush=True)
        except (ValueError, subprocess.TimeoutExpired) as error:
            if fixture:
                print("AX mode", name, type(error).__name__, flush=True)
    if not trees:
        raise ValueError()
    return trees


class Progress:
    stage = "setup"
    permitted = False


REJECTIONS = {
    "duplicate", "serviceRedirect", "addressRedirect", "scanInvalid", "pollInvalid",
    "scanRedirect", "scanResponseMismatch", "scanResponseInvalid", "regionalLocation",
    "otherLocation", "locationShape", "roundMismatch", "pageRedirect", "pageResponseMismatch",
    "pageNotHTML", "safariRedirect"
}


def read_stage(folder):
    path = folder / "audit-stage"
    if not path.exists():
        return "pending"
    value = path.read_text()
    return value if value in REJECTIONS | {"begin", "scanRequest", "pageRequest", "safari"} else "unknown"


def audit(progress):
    axe, device, folder, helper, destination = sys.argv[1:]
    folder = Path(folder)
    # Verify the reader and stdout-only screenshot transport before the single launch.
    simctl = ["xcrun", "simctl"]
    bundle = "com.smarthomepixel.loginprobe"
    progress.stage = "isolation"
    if any((folder / name).exists() for name in ("reader-ready", "reader-permit", "request-possible",
                                                "loaded", "api-host", "page-validated", "audit-stage")):
        return "stale-run"
    progress.stage = "terminate-fixture"
    execute(simctl + ["terminate", device, bundle])
    os.environ["SIMCTL_CHILD_OS_ACTIVITY_MODE"] = "disable"
    os.environ["SIMCTL_CHILD_CFNETWORK_DIAGNOSTICS"] = "0"
    progress.stage = "launch-dormant"
    execute(simctl + ["launch", device, bundle, "anonymous"])
    progress.stage = "wait-for-reader"
    for _ in range(180):
        if (folder / "reader-ready").exists():
            break
        time.sleep(0.5)
    else:
        return "app-not-ready"
    progress.stage = "accessibility"
    # Read the same native controls through one coherent snapshot. AXe may
    # temporarily lose the active process immediately after a cold launch.
    for attempt in range(3):
        try:
            native = inspect(axe, device, True, fixture=True)
        except ValueError:
            native = []
        labels = json.dumps(native, ensure_ascii=False)
        for y, label in [(380, "未登录"), (424, "浏览页登录"), (484, "保存登录码")]:
            if label not in labels:
                try:
                    point = execute([axe, "describe-ui", "--udid", device, "--point", "195," + str(y)])
                    labels += json.dumps(json.loads(point), ensure_ascii=False)
                except (ValueError, subprocess.SubprocessError):
                    pass
        if all(label in labels for label in ("未登录", "浏览页登录", "保存登录码")):
            break
        if attempt < 2:
            time.sleep(3)
    else:
        return "missing-native-controls"
    progress.stage = "screenshot-pipe"
    fixture = capture_frame(axe, device)
    if not fixture.startswith(b"\xff\xd8"):
        return "capture-unavailable"
    progress.stage = "native-image-match"
    execute([helper, "--preflight", str(folder / "11-empty.png")], fixture)
    print("Reader preflight passed", flush=True)
    if os.environ.get("ANONYMOUS_CHECK") != "true" or os.environ.get("READER_VERIFIED") != "true":
        return "disabled"
    progress.stage = "permit"
    progress.permitted = True
    print("Anonymous request may start", flush=True)
    (folder / "reader-permit").touch(exist_ok=False)
    progress.stage = "await-response"
    end = time.monotonic() + 85
    outcome = "not-loaded"
    printed = False
    while time.monotonic() < end:
        time.sleep(2)
        loaded = (folder / "loaded").exists()
        progress.stage = "rendered-ax" if loaded else "waiting-ax"
        outcome = classify(inspect(axe, device, loaded))
        # Re-read after AX: the app may have completed while the reader ran.
        stage = read_stage(folder)
        if not printed and (folder / "api-host").exists():
            host = (folder / "api-host").read_text()
            if re.fullmatch(r"(?:(?:ak|c[0-9]{1,3})\.)?account\.xiaomi\.com", host):
                print("Scan API host", host)
            printed = True
        if (folder / "page-validated").exists() and not (folder / "reported").exists():
            print("Round match and HTML preflight passed: account.xiaomi.com")
            (folder / "reported").touch()
        if stage in REJECTIONS:
            return stage
        if outcome == "unsafe":
            return "unconfirmed-ax-rejection"
        if outcome in {"json", "not-bound", "not-html", "unexpected", "offline",
                       "refused", "sensitive", "timeout", "qr-visible"}:
            return outcome
        if loaded and stage == "safari" and outcome == "controls":
            progress.stage = "repeat-ax"
            time.sleep(1)
            if classify(inspect(axe, device, True)) != "controls":
                return "unstable"
            # Bytes stay in pipes. The helper emits only verified static label crops.
            try:
                safe = execute([helper], capture_frame(axe, device))
            except subprocess.SubprocessError:
                return "controls-crop-withheld"
            if not safe.startswith(b"\x89PNG") or classify(inspect(axe, device, True)) != "controls":
                return "unstable"
            progress.stage = "publish-safe-crop"
            Path(destination).write_bytes(safe)
            return "verified"
    return "not-loaded" if outcome == "controls" else outcome


def main():
    progress = Progress()
    try:
        result = audit(progress)
    except subprocess.TimeoutExpired:
        result = "timeout"
    except subprocess.CalledProcessError as error:
        result = "exit-" + str(error.returncode)
    except (ValueError, OSError):
        result = "invalid-output"
    except Exception:
        result = "unexpected-error"
    if progress.permitted:
        try:
            stage = read_stage(Path(sys.argv[3]))
            print("Anonymous phase:", stage, flush=True)
            if stage in REJECTIONS:
                result = stage
        except OSError:
            result = "unreadable-phase"
    state = "not-run" if not progress.permitted else "failed"
    if result == "verified" and progress.permitted and Path(sys.argv[-1]).is_file():
        state = "verified"
    print("Anonymous Safari check:", state, progress.stage, result, flush=True)
    return {"not-run": 2, "failed": 1, "verified": 0}[state]


if __name__ == "__main__":
    sys.exit(main())
