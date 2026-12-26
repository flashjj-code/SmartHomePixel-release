"""Exercise real Safari rendering against a loopback-only, non-submitting fixture."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import sys
import threading
import time

from browser_audit import capture_png, classify, execute, inspect

FORM = b"""<!doctype html><html lang="en"><head>
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; form-action 'none'">
<style>body { margin:60px 32px; font:22px -apple-system; color:#111; background:white }
input,button {display:block; margin:20px 0; font:22px -apple-system; width:95%; padding:8px}
button { background:#eee; color:black; border:none } </style></head>
<body><h2>Sign in</h2><label>Password<input type="text" aria-label="Password" autocomplete="off"></label>
<button type="button">Sign in</button><p>Forgot password?</p><p>Privacy policy</p></body></html>"""
NEGATIVE = b'&&&START&&&{"code":70016}'


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path not in ("/form", "/negative"):
            self.send_error(404)
            return
        form = self.path == "/form"
        body = FORM if form else NEGATIVE
        self.send_response(200)
        self.send_header("Content-Type", ("text/html" if form else "text/plain") + "; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def require(condition):
    if not condition:
        raise ValueError()


def run():
    global stage
    axe, device, helper = sys.argv[1:]
    app = "com.smarthomepixel.readerfixture"
    with ThreadingHTTPServer(("localhost", 0), Fixture) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        negative_blocked = False
        for mode in ("negative", "form"):
            stage = mode + "-launch"
            execute(["xcrun", "simctl", "launch", device, app, "fixture", str(server.server_port), mode])
            print("Fixture launched:", mode, flush=True)
            stage = mode + "-container"
            documents = Path(execute(["xcrun", "simctl", "get_app_container", device, app, "data"])
                             .decode().strip()) / "Documents"
            stage = mode + "-load"
            for _ in range(180):
                if (documents / "ready").exists():
                    break
                require(not (documents / "failed").exists())
                time.sleep(.5)
            require((documents / "ready").exists())
            (documents / "ready").unlink()
            print("Fixture loaded:", mode, flush=True)
            time.sleep(3)
            stage = mode + "-web-ax"
            for attempt in range(2):
                try:
                    result = classify(inspect(axe, device, True, fixture=True), fixture=True)
                except ValueError:
                    result = "reader-unavailable"
                print(stage, result, flush=True)
                if result == ("json" if mode == "negative" else "controls"):
                    break
                time.sleep(3)
            if mode == "negative":
                negative_blocked = result == "json"
                print("Negative identified before capture:", negative_blocked, flush=True)
            else:
                require(result == "controls")
                stage = "fixture-screenshot-pipe"
                image, transport = capture_png(device, fixture=True)
                require(image.startswith(b"\x89PNG"))
                stage = "fixture-vision-crop"
                safe = execute([helper], image)
                require(safe.startswith(b"\x89PNG") and 0 < len(safe) < len(image))
                print("Positive AX, memory pipe, OCR and safe crop passed", flush=True)
            stage = mode + "-terminate"
            execute(["xcrun", "simctl", "terminate", device, app])
        server.shutdown()
        stage = "negative-check"
        require(negative_blocked)
        Path(helper).with_suffix(".pipe").write_text(transport)


if __name__ == "__main__":
    stage = "setup"
    try:
        run()
    except subprocess.CalledProcessError as error:
        print("Reader not ready:", stage, "exit", error.returncode)
        sys.exit(2)
    except Exception as error:
        print("Reader not ready:", stage, type(error).__name__)
        sys.exit(2)
