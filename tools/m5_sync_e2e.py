"""Run the production Godot capture client against the M2.5 TLS service."""
import json
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LOGS = ROOT / "artifacts/verify/m5"
ENGINE = sys.argv[1]
PHASE = sys.argv[2]
BASE = [ENGINE, "--headless", "--path", str(ROOT / "app")]
LOGS.mkdir(parents=True, exist_ok=True)


def run(folder):
    ready = folder / "ready.json"
    with (LOGS / f"{PHASE}-server.stdout").open("wb") as out, (
        LOGS / f"{PHASE}-server.stderr"
    ).open("wb") as err:
        server = subprocess.Popen(
            BASE + ["--script", "res://tools/run_minimal_sync_server.gd", "--",
                    f"--root={folder.as_posix()}", f"--ready={ready.as_posix()}"],
            stdout=out, stderr=err,
        )
        try:
            end = time.monotonic() + 10
            while not ready.exists() or not ready.stat().st_size:
                if server.poll() is not None or time.monotonic() > end:
                    raise RuntimeError("M2.5 did not start")
                time.sleep(.02)
            with (LOGS / f"{PHASE}-client.stdout").open("wb") as client_out, (
                LOGS / f"{PHASE}-client.stderr"
            ).open("wb") as client_err:
                client = subprocess.run(
                    BASE + ["--script", "res://tests/integration/m5_upload.gd", "--",
                            ready.as_posix(), folder.as_posix()],
                    stdout=client_out, stderr=client_err, timeout=90,
                )
        finally:
            Path(str(ready) + ".stop").touch()
            try:
                server.wait(timeout=10)
            except subprocess.TimeoutExpired:
                server.kill()
                server.wait()
                raise
    sizes = {kind: (LOGS / f"{PHASE}-{kind}.stderr").stat().st_size for kind in ("client", "server")}
    print(json.dumps({"client_exit": client.returncode, "server_exit": server.returncode,
                      "stderr_bytes": sizes}))
    return int(client.returncode != 0 or server.returncode != 0 or any(sizes.values()))


with tempfile.TemporaryDirectory(prefix="m5-sync-") as temp:
    sys.exit(run(Path(temp)))
