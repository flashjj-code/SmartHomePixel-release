"""Atomically publish the three curated smoke PNGs after shared sanitation."""
import json
import os
import shutil
import sys
import tempfile
import uuid
from pathlib import Path

SMOKE_NAMES = (
    "13pro-01-entry.png",
    "13pro-14-room-list-landscape-bottom.png",
    "13pro-15-all-done.png",
)

root = Path(sys.argv[1]).resolve()
out_arg = Path(sys.argv[2])
if not root.is_dir() or out_arg.name != "share" or out_arg.parent.resolve() != root:
    raise ValueError("smoke candidate output must be the local sim-smoke/share directory")
out = root / "share"
if out.exists() or out.is_symlink():
    retired = root / f".share-preserved-{uuid.uuid4().hex}"
    while retired.exists() or retired.is_symlink():
        retired = root / f".share-preserved-{uuid.uuid4().hex}"
    os.replace(out, retired)

staging = Path(tempfile.mkdtemp(prefix=".share-staging-", dir=root))
try:
    try:
        from evidence_sanitize import MissingSanitizerDependency, sanitize_png
    except ImportError as error:
        raise SystemExit("QR screening dependencies are unavailable") from error

    for name in SMOKE_NAMES:
        source = root / name
        if source.is_symlink() or not source.is_file():
            raise ValueError("required smoke screenshot is missing")
        try:
            sanitize_png(source, staging / name)
        except MissingSanitizerDependency as error:
            raise SystemExit(str(error)) from None

    (staging / "candidate-manifest.json").write_text(
        json.dumps({"smoke_exit": 0, "screenshots": list(SMOKE_NAMES), "qr_screened": True}, indent=2),
        encoding="utf-8",
    )
    os.replace(staging, out)
except BaseException:
    if staging.exists():
        shutil.rmtree(staging)
    raise
