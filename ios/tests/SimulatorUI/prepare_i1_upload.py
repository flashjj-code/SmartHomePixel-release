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
if len(sys.argv) not in (5, 6) or (len(sys.argv) == 6 and sys.argv[5] != "--curtain-only"):
    raise ValueError("invalid share mode")
curtain_only = len(sys.argv) == 6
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
curtain_rows = None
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
            if folder_name == "evidence" and name == "curtain-summary.jsonl":
                raw = source.read_text(encoding="utf-8")
                allowed_keys = {"orientation", "attempt", "correlation", "intent", "observerMounted", "consumed", "count", "target", "wait", "axCount", "axThumb", "plan", "touchTrace", "sliderTrace", "appEvents", "runnerEvents", "runnerReturn", "lateStatus"}
                stage_name = re.compile(r"(?:touch-observer-armed|touch-began|touch-moved|touch-ended|touch-cancelled|editing-admitted|editing-blocked|preview-first|editing-ended|cancel|commit|consume|ax|runner-begin|runner-plan|runner-wait|runner-final|runner-return)(?:,(?:touch-observer-armed|touch-began|touch-moved|touch-ended|touch-cancelled|editing-admitted|editing-blocked|preview-first|editing-ended|cancel|commit|consume|ax|runner-begin|runner-plan|runner-wait|runner-final|runner-return))*")
                try:
                    rows = [json.loads(line) for line in raw.splitlines()]
                except json.JSONDecodeError as error:
                    raise ValueError("curtain summary is not sanitized") from error
                curtain_rows = rows
                for row in rows:
                    if set(row) != allowed_keys or row["orientation"] not in {"portrait", "landscape", "unknown"} or row["correlation"] not in {"matched", "app-only", "runner-only", "missing-both"} or row["intent"] not in {"yes", "unknown"} or row["observerMounted"] not in {"yes", "unknown"} or row["consumed"] not in {"yes", "unknown"}:
                        raise ValueError("curtain summary is not sanitized")
                    if any(row[k] != "unknown" and (isinstance(row[k], bool) or not isinstance(row[k], int)) for k in ("attempt", "count", "target", "wait", "axCount", "axThumb")):
                        raise ValueError("curtain summary is not sanitized")
                    if row["attempt"] != "unknown" and ((row["orientation"], row["attempt"]) not in {("portrait", 1), ("landscape", 2)}):
                        raise ValueError("curtain summary is not sanitized")
                    for key, low, high in (("count", 1, 2), ("target", 0, 100), ("wait", -1, 4), ("axCount", 0, 2), ("axThumb", 0, 100)):
                        if row[key] != "unknown" and not low <= row[key] <= high:
                            raise ValueError("curtain summary is not sanitized")
                    if row["plan"] != "unknown" and (not isinstance(row["plan"], dict) or set(row["plan"]) != {"startX", "startY", "endX", "endY", "basis", "dtMs", "axCount", "axThumb"} or row["plan"]["basis"] != "xctest-screen"):
                        raise ValueError("curtain summary is not sanitized")
                    if row["plan"] != "unknown" and any(isinstance(row["plan"][k], bool) or not isinstance(row["plan"][k], int) for k in ("startX", "startY", "endX", "endY", "dtMs")):
                        raise ValueError("curtain summary is not sanitized")
                    if row["plan"] != "unknown" and (row["plan"]["dtMs"] < 0 or any(abs(row["plan"][k]) >= 10_000_000 for k in ("startX", "startY", "endX", "endY"))):
                        raise ValueError("curtain summary is not sanitized")
                    if row["plan"] != "unknown" and any(row["plan"][k] != "unknown" and (isinstance(row["plan"][k], bool) or not isinstance(row["plan"][k], int)) for k in ("axCount", "axThumb")):
                        raise ValueError("curtain summary is not sanitized")
                    if row["plan"] != "unknown" and any(row["plan"][k] != "unknown" and not (0 <= row["plan"][k] <= max_value) for k, max_value in (("axCount", 2), ("axThumb", 100))):
                        raise ValueError("curtain summary is not sanitized")
                    if not isinstance(row["touchTrace"], list) or not isinstance(row["sliderTrace"], list) or not isinstance(row["appEvents"], list) or not isinstance(row["runnerEvents"], list):
                        raise ValueError("curtain summary is not sanitized")
                    if any(not isinstance(event, dict) or set(event) - {"event", "x", "y", "basis", "reason", "dtMs"} or event.get("event") not in {"touch-began", "touch-moved", "touch-ended", "touch-cancelled"} or event.get("basis") != "uikit-screen" or ("reason" in event and event["reason"] != "uikit-cancelled") for event in row["touchTrace"]):
                        raise ValueError("curtain summary is not sanitized")
                    if any(not {"x", "y", "dtMs"} <= event.keys() or any(isinstance(event[k], bool) or not isinstance(event[k], int) for k in ("x", "y", "dtMs")) for event in row["touchTrace"]):
                        raise ValueError("curtain summary is not sanitized")
                    if any(event["dtMs"] < 0 or abs(event["x"]) >= 10_000_000 or abs(event["y"]) >= 10_000_000 for event in row["touchTrace"]):
                        raise ValueError("curtain summary is not sanitized")
                    if any(not isinstance(event, dict) or set(event) - {"event", "preview", "target", "count", "axCount", "axThumb", "reason", "dtMs"} or event.get("event") not in {"editing-admitted", "editing-blocked", "preview-first", "editing-ended", "cancel", "commit", "consume", "ax"} or ("reason" in event and event["reason"] not in {"unadmitted", "no-preview", "revision", "epoch", "disappearance", "uikit-cancelled"}) for event in row["sliderTrace"]):
                        raise ValueError("curtain summary is not sanitized")
                    numeric_names = ("preview", "target", "count", "axCount", "axThumb", "dtMs")
                    if any(any(isinstance(event[k], bool) or not isinstance(event[k], int) for k in numeric_names if k in event) for event in row["sliderTrace"]):
                        raise ValueError("curtain summary is not sanitized")
                    ranges = {"preview": (0, 100), "target": (0, 100), "count": (1, 2), "axCount": (0, 2), "axThumb": (0, 100)}
                    if any(any(k in event and not ranges[k][0] <= event[k] <= ranges[k][1] for k in ranges) for event in row["sliderTrace"]):
                        raise ValueError("curtain summary is not sanitized")
                    for trace in (row["appEvents"], row["runnerEvents"]):
                        if any(not isinstance(event, dict) or set(event) != {"event", "sequence", "dtMs"} or not stage_name.fullmatch(event["event"]) for event in trace):
                            raise ValueError("curtain summary is not sanitized")
                        if any(isinstance(event["sequence"], bool) or not isinstance(event["sequence"], int) or isinstance(event["dtMs"], bool) or not isinstance(event["dtMs"], int) or event["dtMs"] < 0 for event in trace):
                            raise ValueError("curtain summary is not sanitized")
                        if [event["sequence"] for event in trace] != sorted(event["sequence"] for event in trace) or [event["dtMs"] for event in trace] != sorted(event["dtMs"] for event in trace):
                            raise ValueError("curtain summary is not sanitized")
                    if row["runnerReturn"] != "unknown" and (not isinstance(row["runnerReturn"], dict) or set(row["runnerReturn"]) != {"wait", "axCount", "axThumb"}):
                        raise ValueError("curtain summary is not sanitized")
                    if row["lateStatus"] not in {"possible-late-unverified", "unknown", "not-indicated"}:
                        raise ValueError("curtain summary is not sanitized")
                target_folder = staging / folder_name
                target_folder.mkdir(parents=True, exist_ok=True)
                from curtain_diag import scrub_coordinates
                (target_folder / name).write_text("\n".join(json.dumps(scrub_coordinates(row), separators=(",", ":")) for row in rows) + "\n", encoding="utf-8")
                copied.append(f"{folder_name}/{name}")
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

    if curtain_rows is None or len(curtain_rows) != 2 or {row.get("attempt") for row in curtain_rows} != {1, 2}:
        raise ValueError("curtain success evidence is incomplete")
    for row in curtain_rows:
        attempt = row["attempt"]
        if (row["orientation"], row["correlation"], row["consumed"], row["count"], row["wait"], row["axCount"]) != (
            ("portrait" if attempt == 1 else "landscape"), "matched", "yes", attempt, 1, attempt
        ) or row["plan"] == "unknown":
            raise ValueError("curtain attempt evidence is incomplete")
        returned = row["runnerReturn"]
        if not isinstance(returned, dict) or returned.get("wait") != -1 or returned.get("axCount") != 2:
            raise ValueError("curtain return-to-portrait evidence is incomplete")

    if curtain_only:
        from PIL import Image
        expected = {f"i1-owner-curtain-{orientation}-{edge}.png" for orientation in ("portrait", "landscape") for edge in ("before", "after")}
        control_dir = staging / "controls"
        if {Path(name).name for name in copied if name.startswith("controls/")} != expected:
            raise ValueError("curtain images incomplete after sanitization")
        pixels = set()
        for name in expected:
            with Image.open(control_dir / name) as image:
                image.load()
                normalized = image.convert("RGBA")
                pixels.add((normalized.size, normalized.tobytes()))
        if len(pixels) != 4:
            raise ValueError("duplicate curtain pixels after sanitization")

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
