"""Keep the engine's expected certificate rejection separately from GUT errors."""
import json
import subprocess
import sys
from pathlib import Path

app = Path(__file__).resolve().parents[1]
logs = app.parent / "artifacts/verify/rereview"
logs.mkdir(parents=True, exist_ok=True)
result = {}
for identity in ("a", "b"):
    p = subprocess.run([sys.argv[1], "--headless", "--path", str(app),
                        "-s", "res://tools/m25_tls_client.gd", "--", identity],
                       capture_output=True, timeout=15)
    (logs / f"tls-{identity}.stdout").write_bytes(p.stdout)
    (logs / f"tls-{identity}.stderr").write_bytes(p.stderr)
    p.check_returncode()
    errors = [line for line in p.stderr.splitlines() if b"ERROR:" in line]
    if identity == "a" and p.stderr:
        raise RuntimeError(p.stderr)
    if identity == "b" and errors != [b"ERROR: TLS handshake error: -9984"]:
        raise RuntimeError(p.stderr)
    result[identity.upper() + "/A"] = json.loads(p.stdout.splitlines()[-1])
print(json.dumps(result))
