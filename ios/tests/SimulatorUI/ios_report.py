"""Copy explicitly named synthetic UI evidence, keeping failure captures out of the 15 formal shots."""
import json
from collections import Counter
from pathlib import Path
import re
import shutil
import sys
import uuid


legacy_reminder_cases = (
    "testApprovedEmptyHome", "testApprovedLogoutFailure", "testApprovedLogoutDiagnostics",
    "testPhotoLoginHouseSwitchRefreshRestoreAndLogout", "testSupplementalViews", "testDeviceConfirmation",
    "testApprovedGuideAndReadOnlyDevice", "testApprovedControlCards", "testGatewayChildrenWithoutChannel",
    "testSplitRowsStayReadOnly", "testDiffuserDirection",
)
owner_controls = {
    "i1-owner-unknown-refresh", "i1-owner-unknown-choice",
    "i1-owner-curtain-portrait-before", "i1-owner-curtain-portrait-after",
    "i1-owner-curtain-landscape-before", "i1-owner-curtain-landscape-after",
    "i1-owner-disabled-hollow",
    "i1-owner-cold-failure-readonly", "i1-owner-cold-failure-ready",
    "i1-owner-cold-readonly", "i1-owner-cold-ready",
    "i1-owner-list-b-keys-portrait", "i1-owner-list-b-keys-landscape",
    "i1-owner-list-b-local-key-wait",
    "i1-owner-unknown-menu-return",
    *(f"i1-owner-list-b-parent-{scene}" for scene in ("panel", "triple", "double", "neutral")),
    *(f"i1-owner-curtain-known-{value}-{orientation}"
      for value in (0, 100) for orientation in ("portrait", "landscape")),
    "i1-owner-foreground-ready",
    "i1-owner-cold-outstanding-expired",
}
parent_key_case = "testListBParentKeysUseTheirOwnAddresses"
owner_screenshot_cases = {
    "i1-owner-unknown-refresh": "testUnknownSwitchTapReadsAndLongPressCanWrite",
    "i1-owner-unknown-choice": "testUnknownSwitchTapReadsAndLongPressCanWrite",
    "i1-owner-unknown-menu-return": "testOwnerUnknownSwitchSlideAwayAndBackgroundMenu",
    "i1-owner-disabled-hollow": "testOwnerDisabledSliderIsFaintAndHollow",
    "i1-owner-cold-failure-readonly": "testOwnerColdSnapshotStaysReadOnly",
    "i1-owner-cold-failure-ready": "testOwnerColdSnapshotStaysReadOnly",
    "i1-owner-cold-readonly": "testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld",
    "i1-owner-cold-ready": "testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld",
    "i1-owner-list-b-keys-portrait": parent_key_case,
    "i1-owner-list-b-keys-landscape": parent_key_case,
    "i1-owner-list-b-local-key-wait": parent_key_case,
    "i1-owner-foreground-ready": "testOwnerForegroundCanOperateDuringHeldSameHomeRefresh",
    "i1-owner-cold-outstanding-expired": "testOwnerColdRestartWithOutstandingPropertyRequiresScan",
}
for scene in ("panel", "triple", "double", "neutral"):
    owner_screenshot_cases[f"i1-owner-list-b-parent-{scene}"] = "testListBRequestsNoSplitRows"
for value in (0, 100):
    for orientation in ("portrait", "landscape"):
        owner_screenshot_cases[f"i1-owner-curtain-known-{value}-{orientation}"] = "testOwnerCurtainKnownEndpointsKeepRawPercentages"
for orientation in ("portrait", "landscape"):
    owner_screenshot_cases[f"i1-owner-curtain-{orientation}-before"] = "testOwnerCurtainDragAcrossOrientations"
    owner_screenshot_cases[f"i1-owner-curtain-{orientation}-after"] = "testOwnerCurtainDragAcrossOrientations"
owner_required_events = {
    ("testOwnerDisabledSliderIsFaintAndHollow", "owner-disabled-hollow-verified"),
    ("testOwnerColdSnapshotStaysReadOnly", "owner-cold-readonly"),
    ("testOwnerColdSnapshotStaysReadOnly", "owner-cold-readonly-visible"),
    ("testOwnerColdSnapshotStaysReadOnly", "owner-cold-ready"),
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "owner-cold-snapshot-saved"),
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "owner-restart-requests-settled"),
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "attached-home"),
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "owner-cold-inventory-entered"),
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "owner-cold-held-visible"),
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "owner-cold-inventory-released"),
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "owner-cold-held-ready"),
    ("testListBRequestsNoSplitRows", "owner-list-b-request"),
    ("testListBRequestsNoSplitRows", "owner-list-b-returned-splits"),
    (parent_key_case, "owner-list-b-returned-splits"),
    (parent_key_case, "owner-list-b-left-write-entered"),
    (parent_key_case, "owner-list-b-parent-addresses"),
    (parent_key_case, "owner-list-b-local-key-wait"),
    (parent_key_case, "owner-list-b-parent-write-10-1-0"),
    (parent_key_case, "owner-list-b-parent-write-11-1-0"),
    (parent_key_case, "owner-list-b-parent-write-12-1-0"),
    ("testUnknownSwitchTapReadsAndLongPressCanWrite", "owner-unknown-long-press-no-read"),
    ("testOwnerUnknownSwitchSlideAwayAndBackgroundMenu", "owner-unknown-slide-away"),
    ("testOwnerUnknownSwitchSlideAwayAndBackgroundMenu", "owner-unknown-menu-return"),
    ("testOwnerForegroundCanOperateDuringHeldSameHomeRefresh", "owner-foreground-inventory-entered"),
    ("testOwnerForegroundCanOperateDuringHeldSameHomeRefresh", "owner-foreground-held-write"),
    ("testOwnerForegroundCanOperateDuringHeldSameHomeRefresh", "owner-foreground-inventory-released"),
    ("testOwnerColdRestartWithOutstandingPropertyRequiresScan", "attached-login"),
    ("testOwnerColdRestartWithOutstandingPropertyRequiresScan", "owner-restart-property-entered"),
    ("testOwnerColdRestartWithOutstandingPropertyRequiresScan", "attached-expired"),
    ("testOwnerColdRestartWithOutstandingPropertyRequiresScan", "owner-restart-property-fenced"),
}
owner_required_app_counts = {
    ("testOwnerColdSnapshotStaysReadOnly", "attached-home"): 1,
    ("testOwnerColdSnapshotStaysReadOnly", "owner-cold-readonly"): 1,
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "attached-home"): 1,
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "owner-restart-requests-settled"): 1,
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "owner-cold-inventory-entered"): 1,
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "owner-cold-inventory-released"): 1,
    ("testListBRequestsNoSplitRows", "owner-list-b-request"): 4,
    ("testListBRequestsNoSplitRows", "owner-list-b-returned-splits"): 4,
    (parent_key_case, "owner-list-b-returned-splits"): 1,
    (parent_key_case, "owner-list-b-left-write-entered"): 1,
    (parent_key_case, "owner-list-b-parent-write-10-1-0"): 1,
    (parent_key_case, "owner-list-b-parent-write-11-1-0"): 1,
    (parent_key_case, "owner-list-b-parent-write-12-1-0"): 1,
    ("testOwnerUnknownSwitchSlideAwayAndBackgroundMenu", "attached-login"): 1,
    ("testOwnerForegroundCanOperateDuringHeldSameHomeRefresh", "owner-foreground-inventory-entered"): 1,
    ("testOwnerForegroundCanOperateDuringHeldSameHomeRefresh", "owner-foreground-inventory-released"): 1,
    ("testOwnerColdRestartWithOutstandingPropertyRequiresScan", "attached-login"): 1,
    ("testOwnerColdRestartWithOutstandingPropertyRequiresScan", "owner-restart-property-entered"): 1,
    ("testOwnerColdRestartWithOutstandingPropertyRequiresScan", "attached-expired"): 1,
}
owner_required_runner_events = {
    ("testOwnerDisabledSliderIsFaintAndHollow", "owner-disabled-hollow-verified"),
    ("testOwnerColdSnapshotStaysReadOnly", "owner-cold-readonly-visible"),
    ("testOwnerColdSnapshotStaysReadOnly", "owner-cold-ready"),
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "owner-cold-held-visible"),
    ("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", "owner-cold-held-ready"),
    (parent_key_case, "owner-list-b-parent-addresses"),
    (parent_key_case, "owner-list-b-local-key-wait"),
    ("testUnknownSwitchTapReadsAndLongPressCanWrite", "owner-unknown-long-press-no-read"),
    ("testOwnerUnknownSwitchSlideAwayAndBackgroundMenu", "owner-unknown-slide-away"),
    ("testOwnerUnknownSwitchSlideAwayAndBackgroundMenu", "owner-unknown-menu-return"),
    ("testOwnerForegroundCanOperateDuringHeldSameHomeRefresh", "owner-foreground-held-write"),
    ("testOwnerColdRestartWithOutstandingPropertyRequiresScan", "owner-restart-property-fenced"),
}
formal_screenshot_cases = {}
_screenshot_test = None
for _line in Path(__file__).with_name("MijiaUITests.swift").read_text(encoding="utf-8").splitlines():
    _method = re.match(r"^    (?:@MainActor )?func (test[A-Za-z0-9_]+)\(", _line)
    if _method:
        _screenshot_test = _method.group(1)
        continue
    if re.match(r"^    (?:@MainActor )?func ", _line):
        _screenshot_test = None
        continue
    if _screenshot_test:
        for _name in re.findall(r'saveScreenshot\("(i1-\d\d-[a-z0-9-]+)"\)', _line):
            formal_screenshot_cases[_name] = _screenshot_test


def validate_owner_controls(actual, required=None):
    missing = sorted((owner_controls if required is None else required) - set(actual))
    if missing:
        raise ValueError("Missing owner control screenshots: " + ", ".join(missing))


def normalize_test_case(value):
    if not isinstance(value, str):
        return None
    match = re.search(r"test[A-Za-z0-9_]+", value.rsplit("/", 1)[-1])
    return match.group(0) if match else None


def xctest_case_observed(text, case):
    return re.search(
        rf"(?m)^\s*Test Case\s+['\"].*\b{re.escape(case)}(?:\(\))?\]?['\"]\s+(?:started|passed|failed)\.",
        text,
    ) is not None


def expected_attachment_case(name):
    if name in owner_screenshot_cases:
        return owner_screenshot_cases[name]
    if name in formal_screenshot_cases:
        return formal_screenshot_cases[name]
    if name in expected or name in endpoints:
        return "testSupplementalViews"
    if name in cards:
        return "testDeviceConfirmation"
    if name.startswith("i1-card-split-"):
        return "testListBRequestsNoSplitRows"
    if name.startswith("i1-card-diffuser-"):
        return "testDiffuserDirection"
    if name.startswith(("i1-card-menu-", "i1-card-guide-", "i1-card-small-menu-", "i1-card-small-guide-end-")):
        return "testApprovedGuideAndReadOnlyDevice"
    if name.startswith("i1-card-"):
        return "testApprovedControlCards"
    return None


def validate_cold_snapshot_saves(actual, scoped, restart_case_executed=False):
    case = "testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld"
    event = "owner-cold-snapshot-saved"
    if any(name == event and test != case for test, name in actual):
        raise ValueError("Cold snapshot save was attributed to another test case")
    app_rows = sorted((row for row in scoped if row.get("case") == case and
                       row.get("event") == event and row.get("source") == "app-timeline.log"),
                      key=lambda row: (row.get("line", 0), row.get("time", 0)))
    if not app_rows:
        raise ValueError("Missing App cold snapshot save receipt")
    if any(previous.get("time", 0) >= current.get("time", 0)
           for previous, current in zip(app_rows, app_rows[1:])):
        raise ValueError("Cold snapshot saves share a timestamp or are out of order")
    restart_rows = [row for row in scoped if row.get("case") == case and
                    row.get("event") == "attached-home" and row.get("source") == "app-timeline.log"]
    if len(restart_rows) != 1 or not any(row.get("line", -1) < restart_rows[0].get("line", -1) and
                                         row.get("time", 0) < restart_rows[0].get("time", 0)
                                         for row in app_rows):
        raise ValueError("No cold snapshot save was observed before the same-case app restart")
    if restart_case_executed:
        settled = [row for row in scoped if row.get("case") == case and
                   row.get("event") == "owner-restart-requests-settled" and
                   row.get("source") == "app-timeline.log"]
        if len(settled) != 1:
            raise ValueError("Expected one app request-settled receipt before the cold-held app restart")
        if any(row.get("line", -1) >= settled[0].get("line", -1) or
               row.get("time", 0) >= settled[0].get("time", 0) for row in app_rows):
            raise ValueError("Cold snapshot saves were not all ordered before request settlement")
        if not (settled[0].get("line", -1) < restart_rows[0].get("line", -1) and
                settled[0].get("time", 0) < restart_rows[0].get("time", 0)):
            raise ValueError("Request settlement was not ordered before the same-case app restart")


def validate_owner_events(actual, scoped, app_request_receipts=None, restart_case_executed=True):
    actual = list(actual)
    restart_case = "testOwnerColdRestartWithOutstandingPropertyRequiresScan"
    settled_case = "testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld"
    restart_app_events = {
        (settled_case, "owner-restart-requests-settled"),
        (restart_case, "attached-login"),
        (restart_case, "owner-restart-property-entered"),
        (restart_case, "attached-expired"),
    }
    restart_runner_events = {(restart_case, "owner-restart-property-fenced")}
    restart_events = restart_app_events | restart_runner_events
    required_events = owner_required_events if restart_case_executed else owner_required_events - restart_events
    missing = sorted(required_events - set(actual))
    if missing:
        labels = [f"{case}:{event}" for case, event in missing]
        raise ValueError("Missing owner simulator events: " + ", ".join(labels))
    requests = actual.count(("testListBRequestsNoSplitRows", "owner-list-b-request"))
    if app_request_receipts is not None:
        if app_request_receipts != 4:
            raise ValueError(f"Missing or duplicate owner app request receipts ({app_request_receipts}/4)")
    elif requests < 4:
        raise ValueError(f"Missing owner simulator event testListBRequestsNoSplitRows:owner-list-b-request ({requests}/4)")
    app_scoped_receipts = Counter(
        (row.get("case"), row.get("event")) for row in scoped if row.get("source") == "app-timeline.log"
    )
    expected_app_counts = owner_required_app_counts if restart_case_executed else {
        pair: expected for pair, expected in owner_required_app_counts.items()
        if pair not in restart_app_events
    }
    wrong_app_counts = sorted(
        (pair, app_scoped_receipts[pair], expected)
        for pair, expected in expected_app_counts.items()
        if app_scoped_receipts[pair] != expected
    )
    if wrong_app_counts:
        details = ", ".join(f"{case}:{event}={count}/{expected}" for (case, event), count, expected in wrong_app_counts)
        raise ValueError("Missing or duplicate owner app event receipts: " + details)
    runner_scoped_receipts = Counter(
        (row.get("case"), row.get("event")) for row in scoped if row.get("source") == "xcode-test.log"
    )
    settled_pair = (settled_case, "owner-restart-requests-settled")
    if restart_case_executed and runner_scoped_receipts[settled_pair] != 0:
        raise ValueError("Restart request settlement must come from the app timeline")
    wrong_restart_sources = [
        ("app", pair, app_scoped_receipts[pair], runner_scoped_receipts[pair])
        for pair in restart_app_events if restart_case_executed
        if app_scoped_receipts[pair] != 1 or runner_scoped_receipts[pair] != 0
    ] + [
        ("runner", pair, app_scoped_receipts[pair], runner_scoped_receipts[pair])
        for pair in restart_runner_events if restart_case_executed
        if runner_scoped_receipts[pair] != 1 or app_scoped_receipts[pair] != 0
    ]
    if wrong_restart_sources:
        raise ValueError("Restart event source/count mismatch")
    required_runner_events = owner_required_runner_events if restart_case_executed else owner_required_runner_events - restart_runner_events
    missing_runner = sorted(pair for pair in required_runner_events if runner_scoped_receipts[pair] != 1)
    if missing_runner:
        labels = [f"{case}:{event}" for case, event in missing_runner]
        raise ValueError("Missing or duplicate owner XCTest runner events: " + ", ".join(labels))
    scopes_by_case = {}
    for case, event in required_events:
        rows = [row for row in scoped if (row.get("case"), row.get("event")) == (case, event)]
        required = actual.count((case, event))
        if len(rows) < required:
            raise ValueError(f"Missing UUID scope for owner event {case}:{event}")
        for row in rows:
            scope = row.get("scope", "")
            try:
                canonical = str(uuid.UUID(scope))
            except (ValueError, TypeError, AttributeError):
                raise ValueError(f"Missing or invalid UUID scope for owner event {case}:{event}")
            scopes_by_case.setdefault(case, set()).add(canonical)
    for case, scopes in scopes_by_case.items():
        if len(scopes) != 1:
            raise ValueError(f"Owner events reused across UUID scopes: {case}")
    validate_cold_snapshot_saves(actual, scoped, restart_case_executed=restart_case_executed)
    cold_failure_scopes = scopes_by_case.get("testOwnerColdSnapshotStaysReadOnly", set())
    cold_held_scopes = scopes_by_case.get("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", set())
    if cold_failure_scopes and cold_failure_scopes == cold_held_scopes:
        raise ValueError("Cold failure and held-request tests reused one UUID scope")


def validate_list_b_count_records(records, scoped, test_status):
    case = "testListBRequestsNoSplitRows"
    expected = ["panel", "triple", "double", "neutral"]
    if test_status != 0:
        raise ValueError("List B count assertions are not verified because the XCTest run did not pass")
    if any(row["case"] != case for row in records):
        raise ValueError("List B count event is attributed to another test case")
    records = sorted(records, key=lambda row: (row["time"], row.get("line", 0)))
    scenes = [row["scene"] for row in records]
    if scenes != expected:
        raise ValueError("Missing, duplicate, or out-of-order List B count event for panel/triple/double/neutral")
    if any(row.get("source") != "xcode-test.log" for row in records):
        raise ValueError("List B count events must come from the XCTest runner log")
    if any(row["requests"] != 1 or row["split_reads"] != 0 or row["write_attempts"] != 0 for row in records):
        raise ValueError("List B count event has nonzero or unexpected request/read/write values")
    if any(row.get("source") != "xcode-test.log" for row in records):
        raise ValueError("List B count event did not come from XCTest")
    count_scopes = set()
    for row in records:
        try:
            count_scopes.add(str(uuid.UUID(row["scope"])))
        except (ValueError, TypeError, AttributeError):
            raise ValueError("List B count event is missing a valid UUID scope")
    app_rows = sorted(
        (row for row in scoped if row.get("case") == case and row.get("source") == "app-timeline.log"),
        key=lambda row: row.get("line", row.get("time", 0)),
    )
    expected_app_events = ["attached-login"]
    for scene_index in range(4):
        if scene_index:
            expected_app_events.append("attached-home")
        expected_app_events.extend(("owner-list-b-request", "owner-list-b-returned-splits"))
    relevant = [row for row in app_rows if row.get("event") in set(expected_app_events)]
    if [row.get("event") for row in relevant] != expected_app_events:
        raise ValueError("List B app launches, requests, or split-response receipts are missing, repeated, or misordered")
    requests = [row for row in relevant if row.get("event") == "owner-list-b-request"]
    returned = [row for row in relevant if row.get("event") == "owner-list-b-returned-splits"]
    if len(requests) != 4 or len(returned) != 4:
        raise ValueError("List B requires exactly four app requests and four split-response receipts")
    if any(request.get("line", -1) >= response.get("line", -1)
           for request, response in zip(requests, returned)):
        raise ValueError("List B split-response receipt precedes its request")
    request_scopes = {str(uuid.UUID(row["scope"])) for row in requests}
    if len(count_scopes) != 1 or request_scopes != count_scopes:
        raise ValueError("List B count event UUID scope does not match its request receipts")
    request_times = [row["time"] for row in requests]
    count_times = [row["time"] for row in records]
    if any(left >= right for left, right in zip(request_times, request_times[1:])):
        raise ValueError("List B requests were not separated by the four app launches")
    app_rows = sorted((row for row in scoped if row.get("case") == case and
                       row.get("source") == "app-timeline.log" and
                       row.get("event") in {"attached-login", "attached-home", "owner-list-b-request",
                                             "owner-list-b-returned-splits"}), key=lambda row: row.get("line", 0))
    expected_app_events = ["attached-login"]
    for scene_index in range(4):
        if scene_index: expected_app_events.append("attached-home")
        expected_app_events.extend(("owner-list-b-request", "owner-list-b-returned-splits"))
    if [row.get("event") for row in app_rows] != expected_app_events:
        raise ValueError("List B app launches, requests, or split-return receipts were missing/repeated/out of order")
    app_requests = [row for row in app_rows if row.get("event") == "owner-list-b-request"]
    app_returns = [row for row in app_rows if row.get("event") == "owner-list-b-returned-splits"]
    if any(req.get("line", -1) >= returned.get("line", -1) for req, returned in zip(app_requests, app_returns)):
        raise ValueError("List B split-return receipt preceded its app request")
    if any(not req["time"] < rec["time"] or returned["time"] > rec["time"]
           for req, returned, rec in zip(app_requests, app_returns, records)):
        raise ValueError("List B request/return/count times were not ordered")
    if any(not count_times[i] < request_times[i+1] for i in range(3)):
        raise ValueError("List B counter receipts did not separate the next app launch")
    request_times = [row["time"] for row in requests]
    count_times = [row["time"] for row in records]
    if any(a >= b for a, b in zip(request_times, request_times[1:])):
        raise ValueError("List B requests are not separated by app launches")
    for index, (request, response, count) in enumerate(zip(requests, returned, records)):
        if not request["time"] < count["time"] or response["time"] > count["time"]:
            raise ValueError("List B request/response/count order is invalid")
        if index < 3 and not count["time"] < request_times[index + 1]:
            raise ValueError("List B count event did not precede the next app launch request")


def write_owner_verification(test_status, missing_controls, uuid_status, reason="", list_b_counts_verified=False):
    request_count = app_receipts["testListBRequestsNoSplitRows", "owner-list-b-request"]
    list_b_verified = test_status == 0 and list_b_counts_verified
    parent_key_writes = {
        event: app_receipts[parent_key_case, event]
        for event in ("owner-list-b-parent-write-10-1-0", "owner-list-b-parent-write-11-1-0", "owner-list-b-parent-write-12-1-0")
    }
    parent_key_verified = test_status == 0 and app_receipts[parent_key_case, "owner-list-b-returned-splits"] == 1 and \
        app_receipts[parent_key_case, "owner-list-b-left-write-entered"] == 1 and \
        runner_receipts[parent_key_case, "owner-list-b-local-key-wait"] == 1 and \
        runner_receipts[parent_key_case, "owner-list-b-parent-addresses"] == 1 and set(parent_key_writes.values()) == {1}
    report = {
        "list_b_request_parameter": "observed" if request_count >= 4 else "missing",
        "list_b_request_receipts": request_count,
        "overall_xctest_status": test_status,
        "list_b_case_execution": "four_case_scoped_count_events_observed" if list_b_verified else "unverified_case_run_or_assertions_incomplete",
        "parent_card_visible": "xctest_assertion_events_observed" if list_b_verified else "unverified_case_run_or_assertions_incomplete",
        "split_rows_absent": "xctest_assertion_events_observed" if list_b_verified else "unverified_case_run_or_assertions_incomplete",
        "split_row_read_write_counts": "xctest_scoped_counters_zero" if list_b_verified else "unverified_missing_or_nonpassing_counter_events",
        "split_row_count_assertion_source": "owner-list-b-counts-<scene>-<requests>-<splitReads>-<writeAttempts> emitted after assertions",
        "list_b_parent_keys_writes": parent_key_writes,
        "list_b_parent_keys_verified": parent_key_verified,
        "required_owner_screenshots_missing": sorted(missing_controls),
        "same_uuid_event_grouping": uuid_status,
    }
    if reason:
        report["reason"] = reason
    (controls / "verification.json").write_text(json.dumps(report, indent=2), encoding="utf-8")


if len(sys.argv) == 3 and sys.argv[1] == "--check-owner-controls":
    actual = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
    validate_owner_controls(actual)
    print("PASS: all owner control screenshots are indexed")
    raise SystemExit(0)
if len(sys.argv) == 3 and sys.argv[1] == "--check-owner-events":
    actual = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
    validate_owner_events(((row["case"], row["event"]) for row in actual), actual)
    print("PASS: all owner simulator events are present")
    raise SystemExit(0)
if len(sys.argv) == 3 and sys.argv[1] == "--check-listb-counts":
    sample = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
    validate_list_b_count_records(sample["records"], sample["scoped_events"], sample["test_status"])
    print("PASS: all four case-scoped List B counter events are zero")
    raise SystemExit(0)

source, destination = map(Path, sys.argv[1:3])
test_status = int(sys.argv[3])
if len(sys.argv) != 5 or sys.argv[4].lower() not in {"true", "false"}:
    raise SystemExit("Expected explicit true/false diagnostic mode")
diagnostic_mode = sys.argv[4].lower() == "true"
destination.mkdir(parents=True, exist_ok=True)
evidence = destination.parent / "evidence"
evidence.mkdir(exist_ok=True)
curtain_summary = destination.parent / "curtain-summary.jsonl"
if curtain_summary.is_file():
    safe_curtain_summary = evidence / "curtain-summary.jsonl"
    shutil.copyfile(curtain_summary, safe_curtain_summary)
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
control_cards |= owner_controls


def attachments(value, test_case=None):
    if isinstance(value, list):
        for item in value:
            yield from attachments(item, test_case)
    elif isinstance(value, dict):
        test_case = value.get("testIdentifier", value.get("owner", test_case))
        if "exportedFileName" in value:
            row = dict(value)
            row["_test_case"] = test_case
            yield row
        for key, child in value.items():
            if key not in {"testIdentifier", "owner"}:
                yield from attachments(child, test_case)


def expected_screenshot_case(name):
    if name in owner_screenshot_cases:
        return owner_screenshot_cases[name]
    if name in formal_screenshot_cases:
        return formal_screenshot_cases[name]
    if name in expected or name in endpoints:
        return "testSupplementalViews"
    if name in cards:
        return "testDeviceConfirmation"
    if name.startswith("i1-card-split-"):
        return "testListBRequestsNoSplitRows"
    if name.startswith("i1-card-diffuser-"):
        return "testDiffuserDirection"
    if name.startswith(("i1-card-menu-", "i1-card-guide-", "i1-card-small-menu-", "i1-card-small-guide-end-")):
        return "testApprovedGuideAndReadOnlyDevice"
    if name.startswith("i1-card-"):
        return "testApprovedControlCards"
    return None


def normalize_test_case(value):
    if not isinstance(value, str):
        return None
    found = re.search(r"test[A-Za-z0-9_]+", value.rsplit("/", 1)[-1])
    return found.group(0) if found else None


app_receipts = Counter()
runner_receipts = Counter()
scoped_events = []
list_b_count_records = []


def collect_timeline():
    events = []
    for name in ("app-timeline.log", "xcode-test.log"):
        path = destination.parent / name
        if not path.is_file():
            continue
        for line_number, line in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines()):
            match = re.search(r"\bI1_CONTROL (test[A-Za-z]+) (\d+\.\d+) ([a-z0-9-]+)(?: scope=([0-9a-fA-F-]{36}))?$", line)
            if match:
                case, timestamp, event, scope = match.groups()
                event_time = float(timestamp)
                events.append((event_time, case, event))
                if scope:
                    scoped_events.append({"case": case, "event": event, "scope": scope,
                                          "source": name, "time": event_time, "line": line_number})
                if event.startswith("owner-list-b-counts-"):
                    counts = re.fullmatch(r"owner-list-b-counts-(panel|triple|double|neutral)-([0-9]+)-([0-9]+)-([0-9]+)", event)
                    if not counts:
                        raise ValueError(f"Malformed List B count event for {case}")
                    scene, requests, split_reads, write_attempts = counts.groups()
                    list_b_count_records.append({
                        "case": case, "event": event, "scope": scope, "scene": scene,
                        "requests": int(requests), "split_reads": int(split_reads),
                        "write_attempts": int(write_attempts), "time": event_time,
                        "source": name, "line": line_number,
                    })
                if name == "app-timeline.log":
                    app_receipts[case, event] += 1
                elif name == "xcode-test.log":
                    runner_receipts[case, event] += 1
    lines = [f"{time:.3f} {case} {event}" for time, case, event in sorted(events)]
    (evidence / "timeline.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return events


events = collect_timeline()
manifest = json.loads((source / "manifest.json").read_text(encoding="utf-8"))
manifest_owner = any(Path(row.get("suggestedHumanReadableName", "")).stem in owner_controls
                     for row in attachments(manifest))
xcode_log = destination.parent / "xcode-test.log"
owner_mode = (not diagnostic_mode) or manifest_owner or any(test == "testListBRequestsNoSplitRows" for _, test, _ in events)
if xcode_log.is_file() and "testListBRequestsNoSplitRows" in xcode_log.read_text(encoding="utf-8", errors="replace"):
    owner_mode = True
restart_case = "testOwnerColdRestartWithOutstandingPropertyRequiresScan"
restart_attachment = "i1-owner-cold-outstanding-expired"
xcode_text = xcode_log.read_text(encoding="utf-8", errors="replace") if xcode_log.is_file() else ""
# Only the explicit workflow diagnostic input can permit a legacy suite without this case.
restart_case_logged = xctest_case_observed(xcode_text, restart_case)
restart_case_evidence = (
    any(test == restart_case for _, test, _ in events)
    or any(normalize_test_case(row.get("_test_case")) == restart_case
           or Path(row.get("suggestedHumanReadableName", "")).stem.split("_", 1)[0] == restart_attachment
           for row in attachments(manifest))
)
if not diagnostic_mode and not restart_case_logged:
    raise ValueError("Normal I1 workflow requires an XCTest execution record for the cold restart case")
if diagnostic_mode and not restart_case_logged and restart_case_evidence:
    raise ValueError("Restart events or attachment exist without an XCTest execution record")
restart_case_executed = restart_case_logged
active_owner_controls = set(owner_controls)
if not restart_case_executed:
    active_owner_controls.discard(restart_attachment)
reminder_cases = tuple(case for case in legacy_reminder_cases
                       if not owner_mode or case != "testSplitRowsStayReadOnly")
index = []
extra = ["curtain-summary.jsonl"] if (evidence / "curtain-summary.jsonl").is_file() else []
seen_exported_screenshots = set()
for attachment in attachments(manifest):
    name = attachment.get("suggestedHumanReadableName", "")
    exported_name = Path(attachment["exportedFileName"]).name
    path = source / exported_name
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
    if suffix == ".png" and (formal or additional or endpoint or card or control):
        if exported_name in seen_exported_screenshots:
            raise ValueError("One exported screenshot is assigned to multiple evidence names")
        seen_exported_screenshots.add(exported_name)
        expected_case = expected_attachment_case(base)
        if expected_case is not None:
            actual_case = normalize_test_case(attachment.get("_test_case"))
            if actual_case != expected_case:
                raise ValueError(f"Screenshot {base}: expected test {expected_case}, got {actual_case or 'missing'}")
        if attachment.get("isAssociatedWithFailure") is not False:
            raise ValueError(f"Screenshot {base}: failure-associated or missing failure flag")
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
if owner_mode:
    actual_owner_controls = {Path(name).stem.split("_", 1)[0] for name in captured}
    missing_owner_controls = active_owner_controls - actual_owner_controls
    write_owner_verification(
        test_status, missing_owner_controls,
        "unverified" if missing_owner_controls else "pending",
        "Required owner screenshots are missing; UUID event checks were not reached." if missing_owner_controls else "",
    )
    validate_owner_controls(actual_owner_controls, active_owner_controls)
# Preserve missed taps even when a different test has already failed.
missed = []
for case in reminder_cases:
    recorded = [event for _, test, event in events if test == case]
    if "reminder-hit" not in recorded:
        missed.append(case)
        reason = "expired" if "reminder-expired" in recorded else "unconfirmed"
        print(f"{case}: reminder {reason}")
(evidence / "unconfirmed-reminders.json").write_text(json.dumps(missed, indent=2), encoding="utf-8")
if test_status == 0:
    actual_formal = {Path(name).stem.split("_", 1)[0] for name in index}
    if actual_formal != set(formal_screenshot_cases):
        missing = sorted(set(formal_screenshot_cases) - actual_formal)
        extra_formal = sorted(actual_formal - set(formal_screenshot_cases))
        raise ValueError(f"Formal screenshot names differ from source: missing={missing}, extra={extra_formal}")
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


def require_owner_scoped_sequence(case, sequence):
    rows = []
    for event, source in sequence:
        matches = [row for row in scoped_events if row.get("case") == case and
                   row.get("event") == event and row.get("source") == source]
        if len(matches) != 1:
            raise ValueError(f"{case}: expected one {source} receipt for {event}, got {len(matches)}")
        rows.append(matches[0])
    times = [row["time"] for row in rows]
    if any(previous >= current for previous, current in zip(times, times[1:])):
        raise ValueError(f"{case}: owner events share a timestamp or are out of order")


if owner_mode:
    try:
        actual_owner_events = [(case, event) for _, case, event in events]
        validate_owner_events(actual_owner_events, scoped_events,
                              app_receipts["testListBRequestsNoSplitRows", "owner-list-b-request"],
                              restart_case_executed=restart_case_executed)
        validate_list_b_count_records(list_b_count_records, scoped_events, test_status)
        require_owner_scoped_sequence("testOwnerColdSnapshotStaysReadOnly", (
            ("attached-home", "app-timeline.log"), ("owner-cold-readonly", "app-timeline.log"),
            ("owner-cold-readonly-visible", "xcode-test.log"), ("owner-cold-ready", "xcode-test.log")))
        require_owner_scoped_sequence("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", (
            ("attached-home", "app-timeline.log"),
            ("owner-cold-inventory-entered", "app-timeline.log"), ("owner-cold-held-visible", "xcode-test.log"),
            ("owner-cold-inventory-released", "app-timeline.log"), ("owner-cold-held-ready", "xcode-test.log")))
        if restart_case_executed:
            require_owner_scoped_sequence("testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld", (
                ("owner-restart-requests-settled", "app-timeline.log"),
                ("attached-home", "app-timeline.log")))
        require_events("testListBRequestsNoSplitRows", "owner-list-b-request")
        require_owner_scoped_sequence("testListBParentKeysUseTheirOwnAddresses", (
            ("owner-list-b-returned-splits", "app-timeline.log"),
            ("owner-list-b-left-write-entered", "app-timeline.log"),
            ("owner-list-b-local-key-wait", "xcode-test.log"),
            ("owner-list-b-parent-write-10-1-0", "app-timeline.log"),
            ("owner-list-b-parent-write-11-1-0", "app-timeline.log"),
            ("owner-list-b-parent-write-12-1-0", "app-timeline.log"),
            ("owner-list-b-parent-addresses", "xcode-test.log")))
        require_owner_scoped_sequence("testOwnerUnknownSwitchSlideAwayAndBackgroundMenu", (
            ("owner-unknown-slide-away", "xcode-test.log"),
            ("owner-unknown-menu-return", "xcode-test.log")))
        require_owner_scoped_sequence("testOwnerForegroundCanOperateDuringHeldSameHomeRefresh", (
            ("owner-foreground-inventory-entered", "app-timeline.log"),
            ("owner-foreground-held-write", "xcode-test.log"),
            ("owner-foreground-inventory-released", "app-timeline.log")))
        if restart_case_executed:
            require_owner_scoped_sequence(restart_case, (
                ("attached-login", "app-timeline.log"),
                ("owner-restart-property-entered", "app-timeline.log"),
                ("attached-expired", "app-timeline.log"),
                ("owner-restart-property-fenced", "xcode-test.log")))
    except ValueError as error:
        write_owner_verification(test_status, set(), "unverified", str(error))
        raise
    write_owner_verification(test_status, set(), "verified_scoped_events", list_b_counts_verified=True)


if test_status == 0:
    # Count lines in the app's own file, including duplicates at identical
    # timestamps. A runner trace alone cannot prove a device submission.
    launch_checks = [("testGatewayChildrenWithoutChannel", 8), ("testDiffuserDirection", 3)]
    if owner_mode:
        launch_checks.append(("testListBRequestsNoSplitRows", 4))
    else:
        launch_checks.append(("testSplitRowsStayReadOnly", 4))
    for case, launches in launch_checks:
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
    if not owner_mode:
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
    actual_controls = {Path(n).stem.split("_", 1)[0] for n in captured}
    expected_controls = (control_cards - owner_controls | active_owner_controls) if owner_mode else control_cards - owner_controls
    if owner_mode:
        validate_owner_controls(actual_controls, active_owner_controls)
    if len(captured) != len(expected_controls) or actual_controls != expected_controls:
        raise ValueError("Missing or duplicate control or guide evidence")
