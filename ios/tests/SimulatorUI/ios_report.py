"""Copy explicitly named synthetic UI evidence, keeping failure captures out of the 15 formal shots."""
import json
from pathlib import Path
import re
import shutil
import sys


source, destination = map(Path, sys.argv[1:3])
test_status = int(sys.argv[3])
destination.mkdir(parents=True, exist_ok=True)
evidence = destination.parent / "evidence"
evidence.mkdir(exist_ok=True)


def attachments(value):
    if isinstance(value, list):
        for item in value:
            yield from attachments(item)
    elif isinstance(value, dict):
        if "exportedFileName" in value:
            yield value
        for child in value.values():
            yield from attachments(child)


def collect_timeline():
    events = []
    for name in ("app-timeline.log", "xcode-test.log"):
        path = destination.parent / name
        if not path.is_file():
            continue
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            match = re.search(r"\bI1_CONTROL (test[A-Za-z]+) (\d+\.\d+) ([a-z0-9-]+)$", line)
            if match:
                case, timestamp, event = match.groups()
                events.append((float(timestamp), case, event))
    lines = [f"{time:.3f} {case} {event}" for time, case, event in sorted(events)]
    (evidence / "timeline.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return events


events = collect_timeline()
manifest = json.loads((source / "manifest.json").read_text(encoding="utf-8"))
index = []
extra = []
for attachment in attachments(manifest):
    name = attachment.get("suggestedHumanReadableName", "")
    path = source / Path(attachment["exportedFileName"]).name
    suffix = path.suffix.lower()
    formal = suffix == ".png" and re.match(r"^i1-\d\d-", name)
    if suffix == ".png":
        detail = name.startswith(("i1-failure-screen-", "i1-diagnostic-first-screen", "i1-diagnostic-native-storage"))
    elif suffix == ".txt":
        detail = name.startswith(("i1-failure-hierarchy-", "i1-diagnostic-hierarchy"))
    else:
        detail = False
    if not (formal or detail):
        continue
    safe_name = Path(name).name
    if not safe_name.endswith(suffix):
        safe_name += suffix
    output = (destination if formal else evidence) / safe_name
    if output.exists():
        raise ValueError("Duplicate named UI evidence")
    if suffix == ".txt":
        # Defense in depth: never copy arbitrary XCTest values, payloads, or an unfiltered tree.
        safe = [line for line in path.read_text(encoding="utf-8", errors="replace").splitlines()
                if re.fullmatch(r"\d{1,3} type=\d{1,4} enabled=(?:true|false) frame=[?,0-9-]+ label=(?:-|mijia-device|[一-鿿，？]+)", line)]
        output.write_text("\n".join(safe) or "snapshot unavailable", encoding="utf-8")
    else:
        shutil.copyfile(path, output)
    (index if formal else extra).append(safe_name)

for folder, names in ((destination, index), (evidence, extra)):
    (folder / "index.json").write_text(json.dumps(sorted(names), indent=2), encoding="utf-8")
# Preserve missed taps even when a different test has already failed.
missed = []
for case in ("testApprovedEmptyHome", "testApprovedLogoutFailure", "testApprovedLogoutDiagnostics",
             "testPhotoLoginHouseSwitchRefreshRestoreAndLogout"):
    recorded = [event for _, test, event in events if test == case]
    if "reminder-hit" not in recorded:
        missed.append(case)
        reason = "expired" if "reminder-expired" in recorded else "unconfirmed"
        print(f"{case}: reminder {reason}")
(evidence / "unconfirmed-reminders.json").write_text(json.dumps(missed, indent=2), encoding="utf-8")
if test_status == 0 and len(index) != 15:
    raise ValueError(f"Expected fifteen explicitly named screenshots, got {len(index)}")
if test_status == 0 and missed:
    raise ValueError(f"Missing simulator confirmation of reminder tap: {missed}")
