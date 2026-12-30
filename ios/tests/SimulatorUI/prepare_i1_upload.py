"""Stage only curated, sanitized I1 simulator evidence for artifact upload."""
import json
import os
import re
import shutil
import sys
import tempfile
import uuid
from pathlib import Path

root = Path(sys.argv[1]).resolve()
out_arg = Path(sys.argv[2])
test_status = int(sys.argv[3])
report_status = int(sys.argv[4])
if not root.is_dir() or out_arg.name != "share" or out_arg.parent.resolve() != root:
    raise ValueError("candidate output must be the local i1-ui/share directory")
out = root / "share"
if out.exists() or out.is_symlink():
    # Preserve a prior candidate outside the upload path; never recursively delete it.
    retired = root / f".share-preserved-{uuid.uuid4().hex}"
    while retired.exists() or retired.is_symlink():
        retired = root / f".share-preserved-{uuid.uuid4().hex}"
    os.replace(out, retired)
if test_status != 0 or report_status != 0:
    raise SystemExit(test_status or report_status)
staging = Path(tempfile.mkdtemp(prefix=".share-staging-", dir=root))
folders = ("screenshots", "evidence", "supplemental", "scroll", "review", "controls")
copied = []
excluded_diagnostic_text = 0
try:
    try:
        from evidence_sanitize import MissingSanitizerDependency, sanitize_png
    except ImportError as error:
        raise SystemExit("QR screening dependencies are unavailable") from error
    for folder_name in folders:
        folder = root / folder_name
        index = folder / "index.json"
        if folder.is_symlink() or not folder.is_dir() or not index.is_file() or index.is_symlink():
            raise ValueError("curated evidence index is missing")
        names = json.loads(index.read_text(encoding="utf-8"))
        if not isinstance(names, list) or any(not isinstance(name, str) for name in names):
            raise ValueError("invalid curated screenshot index")
        seen_names = set()
        for name in names:
            if name in seen_names:
                raise ValueError("duplicate curated evidence name")
            seen_names.add(name)
            if Path(name).name != name:
                raise ValueError("unsafe curated screenshot name")
            source = folder / name
            if source.is_symlink() or not source.is_file():
                raise ValueError("indexed screenshot missing")
            if folder_name == "evidence" and re.fullmatch(
                r"i1-(?:failure-hierarchy|diagnostic-hierarchy)-[A-Za-z0-9_.-]+\.txt", name
            ):
                # Failure hierarchies stay on the runner; they can contain UI text.
                excluded_diagnostic_text += 1
                continue
            if not re.fullmatch(r"[A-Za-z0-9_.-]+\.png", name):
                raise ValueError("unsafe curated screenshot name")

            target_folder = staging / folder_name
            target_folder.mkdir(parents=True, exist_ok=True)
            target = target_folder / name
            try:
                sanitize_png(source, target)
            except MissingSanitizerDependency as error:
                raise SystemExit(str(error)) from None
            copied.append(f"{folder_name}/{name}")

    timeline = root / "app-timeline.log"
    if timeline.is_file():
        lines = timeline.read_text(encoding="utf-8", errors="replace").splitlines()
        sanitized = []
        for line in lines:
            raw = re.fullmatch(r"I1_CONTROL (test[A-Za-z]+) (\d+\.\d+) ([a-z0-9-]+)(?: scope=([0-9a-fA-F-]{36}))?", line)
            normalized = re.fullmatch(r"(\d+\.\d{3} test[A-Za-z]+ [a-z0-9-]+)(?: scope=([0-9a-fA-F-]{36}))?", line)
            if raw:
                output = f"{raw.group(2)} {raw.group(1)} {raw.group(3)}"
                scope = raw.group(4)
            elif normalized:
                output = normalized.group(1)
                scope = normalized.group(2)
            else:
                raise ValueError("timeline contains a non-sanitized line")
            if scope:
                try:
                    uuid.UUID(scope)
                except ValueError as error:
                    raise ValueError("timeline contains an invalid UUID scope") from error
            sanitized.append(output)
        (staging / "app-timeline.log").write_text("\n".join(sanitized) + ("\n" if sanitized else ""), encoding="utf-8")
    (staging / "candidate-manifest.json").write_text(
        json.dumps({"test_exit": test_status, "report_exit": report_status,
                    "screenshots": sorted(copied), "timeline": timeline.is_file(),
                    "qr_screened": True,
                    "excluded_diagnostic_text_count": excluded_diagnostic_text}, indent=2),
        encoding="utf-8",
    )
    os.replace(staging, out)
except BaseException:
    if staging.exists():
        shutil.rmtree(staging)
    raise
