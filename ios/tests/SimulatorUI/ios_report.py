"""Copy explicitly named synthetic UI evidence, keeping failure captures out of the 15 formal shots."""
import json
from collections import Counter
from pathlib import Path
import re
import shutil
import sys


reminder_cases = (
    "testApprovedEmptyHome", "testApprovedLogoutFailure", "testApprovedLogoutDiagnostics",
    "testPhotoLoginHouseSwitchRefreshRestoreAndLogout", "testSupplementalViews", "testDeviceConfirmation",
    "testApprovedGuideAndReadOnlyDevice", "testApprovedControlCards", "testGatewayChildrenWithoutChannel",
    "testSplitRowsStayReadOnly", "testDiffuserDirection",
)
source, destination = map(Path, sys.argv[1:3])
test_status = int(sys.argv[3])
destination.mkdir(parents=True, exist_ok=True)
evidence = destination.parent / "evidence"
evidence.mkdir(exist_ok=True)
supplement = destination.parent / "supplemental"
supplement.mkdir(exist_ok=True)
expected = {
    "i1-extra-more-menu", "i1-extra-house-menu-landscape",
    "i1-extra-single-long-landscape", "i1-extra-long-house-menu",
    "i1-extra-reminder", "i1-extra-expired", "i1-extra-refresh",
    "i1-extra-offline-list", "i1-extra-expired-list",
    "i1-extra-expired-return", "i1-extra-room-overflow",
}
supplemental = []
scroll = destination.parent / "scroll"
scroll.mkdir(exist_ok=True)
endpoints = {"i1-scroll-houses-end-landscape", "i1-scroll-rooms-end"}
scrolled = []
review = destination.parent / "review"
review.mkdir(exist_ok=True)
cards = {"i1-review-card-portrait", "i1-review-card-landscape"}
reviewed = []
controls = destination.parent / "controls"
controls.mkdir(exist_ok=True)
captured = []
control_cards = {f"i1-card-{slug}-{edge}"
                 for slug in ("lamp","plug","wall","ac","purifier","speaker","tv","curtain",
                              "washer","heater","fan","menu","guide","guide-end")
                 for edge in ("portrait","landscape")}
control_cards |= {f"i1-card-{slug}-{edge}" for slug in ("small-menu","small-guide-end","speaker-more")
                  for edge in ("portrait","landscape")}
control_cards.add("i1-card-speaker-advanced-landscape")
control_cards |= {f"i1-card-split-{name}-portrait" for name in ("panel","triple","double","neutral")}
control_cards |= {f"i1-card-diffuser-{state}-portrait" for state in ("blocked","enable","disable")}


def attachments(value):
    if isinstance(value, list):
        for item in value:
            yield from attachments(item)
    elif isinstance(value, dict):
        if "exportedFileName" in value:
            yield value
        for child in value.values():
            yield from attachments(child)


app_receipts = Counter()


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
                if name == "app-timeline.log":
                    app_receipts[case, event] += 1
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
    base = Path(name).stem.split("_", 1)[0]
    additional = suffix == ".png" and base in expected
    endpoint = suffix == ".png" and base in endpoints
    card = suffix == ".png" and base in cards
    control = suffix == ".png" and base in control_cards
    if not (formal or detail or additional or endpoint or card or control):
        continue
    safe_name = Path(name).name
    if not safe_name.endswith(suffix):
        safe_name += suffix
    folder, names = (destination, index) if formal else (evidence, extra)
    if additional:
        folder, names = supplement, supplemental
    if endpoint:
        folder, names = scroll, scrolled
    if card:
        folder, names = review, reviewed
    if control:
        folder, names = controls, captured
    output = folder / safe_name
    if output.exists():
        raise ValueError("Duplicate named UI evidence")
    if suffix == ".txt":
        # Defense in depth: never copy arbitrary XCTest values, payloads, or an unfiltered tree.
        safe = [line for line in path.read_text(encoding="utf-8", errors="replace").splitlines()
                if re.fullmatch(r"\d{1,3} type=\d{1,4} enabled=(?:true|false) frame=[?,0-9-]+ label=(?:-|mijia-device|[一-鿿，？]+)", line)]
        output.write_text("\n".join(safe) or "snapshot unavailable", encoding="utf-8")
    else:
        shutil.copyfile(path, output)
    names.append(safe_name)

for folder, names in ((destination, index), (evidence, extra), (supplement, supplemental),
                      (scroll, scrolled), (review, reviewed), (controls, captured)):
    (folder / "index.json").write_text(json.dumps(sorted(names), indent=2), encoding="utf-8")
# Preserve missed taps even when a different test has already failed.
missed = []
for case in reminder_cases:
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

def require_events(case, *sequence):
    # The app and XCTest both report systemUptime. Independent press and
    # completion signals must belong to the same case and arrive in order.
    timeline = sorted((stamp, event) for stamp, test, event in events if test == case)
    last = -1
    for label in sequence:
        stamps = [stamp for stamp, event in timeline if event == label and stamp >= last]
        if not stamps:
            raise ValueError(f"{case}: missing or out-of-order {label}")
        last = stamps[0]


if test_status == 0:
    # Count lines in the app's own file, including duplicates at identical
    # timestamps. A runner trace alone cannot prove a device submission.
    for case, launches in (("testSplitRowsStayReadOnly", 4), ("testGatewayChildrenWithoutChannel", 8),
                           ("testDiffuserDirection", 3)):
        if app_receipts[case, "attached-login"] != 1 or app_receipts[case, "attached-home"] != launches - 1:
            raise ValueError(f"{case}: missing or duplicate app launch evidence")
    for case in reminder_cases:
        if app_receipts[case, "reminder-hit"] != 1 or app_receipts[case, "reminder-expired"]:
            raise ValueError(f"{case}: reminder was not dismissed by a single tap")
    require_events("testApprovedCodeFailure", "code-login-visible", "scan-hittable", "scan-hit",
                   "page-scan-failed", "code-failure-visible", "page-scan-ready",
                   "page-login-fetching", "code-back-verified")
    for case in reminder_cases:
        if case == "testPhotoLoginHouseSwitchRefreshRestoreAndLogout":
            require_events(case, "photo-dialog-shown", "save-dialog-isolated", "photo-cancel-hit",
                           "photo-dialog-shown", "save-dialog-isolated", "photo-save-hit")
        require_events(case, "scan-hit", "page-scan-ready", "photo-dialog-shown", "save-dialog-isolated",
                       "photo-save-hit", "page-scan-saved", "reminder-appeared", "reminder-hittable",
                       "reminder-hit", "reminder-disappeared", "reminder-absent")
    require_events("testApprovedPhotoDenied", "scan-hit", "page-scan-ready", "photo-dialog-shown",
                   "save-dialog-isolated", "photo-save-hit", "page-scan-denied", "page-scan-ready",
                   "photo-dialog-shown", "save-dialog-isolated", "photo-cancel-hit")
    require_events("testDeviceConfirmation", "review-isolated", "controls-isolated")
    require_events("testApprovedControlCards", "command-isolated", "command-dismissed")
    require_events("testSplitRowsStayReadOnly", "split-panel-verified", "split-triple-verified",
                   "split-double-verified", "split-neutral-verified")
    require_events("testDiffuserDirection", "diffuser-blocked-verified", "diffuser-enable",
                   "diffuser-enable-verified", "diffuser-disable", "diffuser-disable-verified")
    play = {stamp for stamp, case, event in events if case == "testApprovedControlCards" and event == "play-dispatched"}
    if len(play) != 1 or app_receipts["testApprovedControlCards", "play-dispatched"] != 1:
        raise ValueError("Expected exactly one simulator playback receipt")
    for hub in ("hub","lumi"):
        for kind in ("lamp","wall","curtain","plug"):
            expected_event = f"child-{hub}-{kind}"
            require_events("testGatewayChildrenWithoutChannel", expected_event, expected_event + "-verified")
            receipts = {stamp for stamp, case, event in events
                        if case == "testGatewayChildrenWithoutChannel" and event == expected_event}
            if len(receipts) != 1 or app_receipts["testGatewayChildrenWithoutChannel", expected_event] != 1:
                raise ValueError("Expected exactly one checked simulator receipt: " + expected_event)
    if any(event == "unexpected-handoff" for _, _, event in events):
        raise ValueError("Unexpected submission from a read-only or disabled control")
    for state in ("enable","disable"):
        receipts = {stamp for stamp, case, event in events
                    if case == "testDiffuserDirection" and event == f"diffuser-{state}"}
        if len(receipts) != 1 or app_receipts["testDiffuserDirection", f"diffuser-{state}"] != 1:
            raise ValueError("Missing or duplicate diffuser receipt: " + state)
    actual = {Path(name).stem.split("_", 1)[0] for name in supplemental}
    if actual != expected or len(supplemental) != len(expected):
        raise ValueError(f"Expected {len(expected)} supplemental screenshots, missing {sorted(expected - actual)}")
    if len(scrolled) != len(endpoints) or {Path(n).stem.split("_", 1)[0] for n in scrolled} != endpoints:
        raise ValueError("Missing or duplicate scroll endpoint evidence")
    if len(reviewed) != len(cards) or {Path(n).stem.split("_", 1)[0] for n in reviewed} != cards:
        raise ValueError("Missing or duplicate device confirmation evidence")
    if len(captured) != len(control_cards) or {Path(n).stem.split("_", 1)[0] for n in captured} != control_cards:
        raise ValueError("Missing or duplicate control or guide evidence")
