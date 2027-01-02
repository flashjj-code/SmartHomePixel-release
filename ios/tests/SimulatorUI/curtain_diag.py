#!/usr/bin/env python3
"""Join the fixture-only app and XCTest curtain records into a public summary."""
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

PREFIX = "I1_CURTAIN_DIAG "
CASE = "testOwnerCurtainDragAcrossOrientations"
COMMON = {"v", "source", "caseName", "scope", "orientation", "attempt", "sequence", "uptimeMs", "event"}
APP_EVENTS = {
    "touch-observer-armed", "touch-began", "touch-moved", "touch-ended", "touch-cancelled",
    "editing-admitted", "editing-blocked", "preview-first", "editing-ended", "cancel", "commit", "consume", "ax",
}
RUNNER_EVENTS = {"runner-begin", "runner-plan", "runner-wait", "runner-final", "runner-return"}
APP_EXTRA = {
    "touch-began": {"x", "y", "basis"},
    "touch-moved": {"x", "y", "basis"},
    "touch-ended": {"x", "y", "basis"},
    "touch-cancelled": {"x", "y", "basis", "reason"},
    "editing-admitted": {"preview"},
    "editing-blocked": {"preview"},
    "preview-first": {"preview"},
    "editing-ended": {"preview", "reason"},
    "cancel": {"preview", "reason"},
    "commit": {"target"},
    "consume": {"count", "target"},
    "ax": {"axCount", "axThumb"},
}
RUNNER_EXTRA = {
    "runner-plan": {"startX", "startY", "endX", "endY", "axCount", "axThumb", "basis"},
    "runner-wait": {"wait", "axCount", "axThumb"},
    "runner-final": {"wait", "axCount", "axThumb"},
    "runner-return": {"wait", "axCount", "axThumb"},
}
REASONS = {"unadmitted", "no-preview", "revision", "epoch", "disappearance", "uikit-cancelled"}
UUID = re.compile(r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$")
MAX_POINT = 10_000_000


def load(path, source):
    rows, errors = [], []
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError:
        return rows, ["missing-app-log" if source == "app" else "missing-runner-log"]
    for line_no, line in enumerate(lines, 1):
        if source == "runner":
            if not line.startswith(PREFIX):
                continue
            line = line[len(PREFIX):]
        if not line.strip():
            continue
        try:
            record = json.loads(line)
        except Exception:
            errors.append("malformed-record")
            continue
        if not isinstance(record, dict):
            errors.append("non-object-record")
            continue
        event = record.get("event")
        extras = (APP_EXTRA if source == "app" else RUNNER_EXTRA).get(event, set())
        if set(record) - COMMON - extras or not COMMON <= record.keys():
            errors.append("schema")
            continue
        if record.get("source") != source or event not in (APP_EVENTS if source == "app" else RUNNER_EVENTS):
            errors.append("source-event")
            continue
        if record["caseName"] != CASE or not isinstance(record["scope"], str) or not UUID.fullmatch(record["scope"]):
            errors.append("identity")
            continue
        if any(isinstance(record[k], bool) or not isinstance(record[k], int) for k in ("v", "attempt", "sequence", "uptimeMs")):
            errors.append("numeric-common")
            continue
        if record["v"] != 1 or record["sequence"] < 1 or record["uptimeMs"] < 0 or record["attempt"] not in {0, 1, 2}:
            errors.append("value-range")
            continue
        if record["attempt"] in {1, 2}:
            expected_orientation = {1: "portrait", 2: "landscape"}[record["attempt"]]
            if record["orientation"] != expected_orientation:
                errors.append("orientation-attempt")
                continue
        elif source == "runner":
            if event != "runner-return" or record["orientation"] != "portrait":
                errors.append("orientation-attempt")
                continue
        elif event != "touch-observer-armed" or record["orientation"] != "unknown":
            errors.append("orientation-attempt")
            continue

        if "basis" in record and record["basis"] != ("uikit-screen" if source == "app" else "xctest-screen"):
            errors.append("basis")
            continue
        if "reason" in record and (not isinstance(record["reason"], str) or record["reason"] not in REASONS):
            errors.append("reason")
            continue
        reason_by_event = {
            "touch-cancelled": {"uikit-cancelled"},
            "editing-ended": {"unadmitted", "no-preview"},
            "cancel": {"revision", "epoch", "disappearance"},
        }
        if "reason" in record and record["reason"] not in reason_by_event.get(event, set()):
            errors.append("reason-event-mismatch")
            continue
        if event == "touch-cancelled" and "reason" not in record:
            errors.append("missing-cancel-reason")
            continue
        numeric_ranges = {
            "preview": (0, 100), "target": (0, 100), "count": (1, 2),
            "axCount": (0, 2), "axThumb": (0, 100),
            "x": (-MAX_POINT + 1, MAX_POINT - 1), "y": (-MAX_POINT + 1, MAX_POINT - 1),
            "startX": (-MAX_POINT + 1, MAX_POINT - 1), "startY": (-MAX_POINT + 1, MAX_POINT - 1),
            "endX": (-MAX_POINT + 1, MAX_POINT - 1), "endY": (-MAX_POINT + 1, MAX_POINT - 1),
            "wait": (-1, 4),
        }
        bad = False
        for key, (low, high) in numeric_ranges.items():
            if key in record and (isinstance(record[key], bool) or not isinstance(record[key], int) or not low <= record[key] <= high):
                bad = True
                break
        if bad:
            errors.append("numeric-range")
            continue
        if event in {"touch-began", "touch-moved", "touch-ended", "touch-cancelled"} and not {"x", "y", "basis"} <= record.keys():
            errors.append("missing-touch-point")
            continue
        if event == "touch-cancelled" and "reason" not in record:
            errors.append("missing-cancel-reason")
            continue
        if event == "runner-plan" and not {"startX", "startY", "endX", "endY", "basis", "axCount", "axThumb"} <= record.keys():
            errors.append("missing-runner-plan")
            continue
        if source == "runner" and event == "runner-return" and record["attempt"] != 0:
            errors.append("orientation-attempt")
            continue
        record["_line"] = line_no
        rows.append(record)

    previous_seq = 0
    previous_time = -1
    for record in rows:
        if record["sequence"] <= previous_seq:
            errors.append("sequence-order")
        if record["uptimeMs"] < previous_time:
            errors.append("time-order")
        previous_seq = record["sequence"]
        previous_time = record["uptimeMs"]
    return rows, errors


def attempt_key(record):
    return record["caseName"], record["scope"], record["orientation"], record["attempt"]


def stage_order(records, source, errors):
    by_key = defaultdict(list)
    for record in records:
        if record["attempt"] in {1, 2}:
            by_key[attempt_key(record)].append(record)
    for items in by_key.values():
        events = [r["event"] for r in items]
        if source == "runner":
            order = {"runner-begin": 0, "runner-plan": 1, "runner-wait": 2, "runner-final": 3}
            ordered = [order[e] for e in events if e in order]
            if ordered != sorted(ordered):
                errors.append("runner-causal-order")
            for name in ("runner-begin", "runner-plan", "runner-wait", "runner-final"):
                if events.count(name) > 1:
                    errors.append("runner-duplicate-stage")
            plan = next((r for r in items if r["event"] == "runner-plan"), None)
            final = next((r for r in items if r["event"] == "runner-final"), None)
            if plan and final and final["uptimeMs"] < plan["uptimeMs"]:
                errors.append("runner-time-window")
        else:
            for name in ("editing-blocked", "editing-ended", "commit", "consume", "ax"):
                if events.count(name) > 1:
                    errors.append("app-duplicate-stage")
            repeated = [name for name in ("preview-first", "editing-admitted") if events.count(name) > 1]
            commit_index = events.index("commit") if "commit" in events else -1
            reentry = [i for i, r in enumerate(items) if commit_index >= 0 and r["event"] in {"preview-first", "editing-admitted"} and i > commit_index]
            if repeated or reentry:
                cancel = [i for i, r in enumerate(items) if r["event"] == "cancel" and r.get("reason") == "revision"]
                if (any(events.count(name) > 2 for name in repeated) or commit_index < 0 or events.count("touch-began") != 1 or
                    any(events.count(name) > 1 for name in ("editing-ended", "commit", "consume")) or not reentry or
                    len(cancel) != 1 or events.count("cancel") != 1 or cancel[0] <= max(reentry) or
                    any(not (events.index(name) < commit_index < len(events) - 1 - events[::-1].index(name)) for name in repeated)):
                    errors.append("app-duplicate-stage")
            positions = {name: events.index(name) for name in set(events)}
            action_events = {"editing-admitted", "editing-blocked", "preview-first", "editing-ended", "commit", "consume"}
            if any(event in positions for event in action_events):
                if "touch-began" not in positions or any(positions[event] < positions["touch-began"] for event in action_events if event in positions):
                    errors.append("app-action-unanchored")
            causal = (("editing-admitted", "editing-ended"), ("editing-blocked", "editing-ended"),
                      ("editing-ended", "commit"), ("commit", "consume"), ("consume", "ax"),
                      ("touch-began", "consume"))
            for first, second in causal:
                if first in positions and second in positions and positions[first] >= positions[second]:
                    errors.append("app-causal-order")
            if "editing-blocked" in positions and ("commit" in positions or "consume" in positions):
                errors.append("blocked-edit-consumed")
            touch_order = [e for e in events if e in {"touch-began", "touch-moved", "touch-ended", "touch-cancelled"}]
            if touch_order and (touch_order[0] != "touch-began" or touch_order.count("touch-began") != 1):
                errors.append("touch-causal-order")
            if any(events.count(name) > 1 for name in ("touch-began", "touch-moved", "touch-ended", "touch-cancelled")):
                errors.append("touch-duplicate-stage")
            if "editing-admitted" in positions and "editing-blocked" in positions:
                errors.append("admission-conflict")
            if touch_order.count("touch-ended") + touch_order.count("touch-cancelled") > 1:
                errors.append("touch-causal-order")
            if "touch-moved" in touch_order and ("touch-began" not in touch_order or touch_order.index("touch-moved") < touch_order.index("touch-began")):
                errors.append("touch-causal-order")
            terminals = [i for i, event in enumerate(touch_order) if event in {"touch-ended", "touch-cancelled"}]
            if terminals and "touch-moved" in touch_order and touch_order.index("touch-moved") > terminals[0]:
                errors.append("touch-causal-order")


def public_summary(app, runner, output, success=False):
    errors = []
    app, ae = app
    runner, re_ = runner
    errors.extend(ae + re_)
    scopes = {r["scope"] for r in app + runner}
    if len(scopes) > 1:
        errors.append("multiple-run-scopes")
    if not app and not runner:
        errors.append("both-traces-missing")
    runner_attempts = {r["attempt"] for r in runner if r["attempt"] in {1, 2} and r["event"] == "runner-final"}
    returns = [r for r in runner if r["event"] == "runner-return"]
    if len(returns) > 1:
        errors.append("duplicate-runner-return")
    if any(r.get("attempt") != 0 or r.get("orientation") != "portrait" or r.get("wait") != -1 or r.get("axCount") != 2 for r in returns):
        errors.append("invalid-runner-return")
    observer_mounted = any(r["event"] == "touch-observer-armed" for r in app)
    stage_order(app, "app", errors)
    stage_order(runner, "runner", errors)
    first_consumes = [r for r in app if r["attempt"] == 1 and r["event"] == "consume" and r.get("count") == 1]
    second_actions = [r for r in app if r["attempt"] == 2 and r["event"] in {"touch-began", "editing-admitted", "editing-blocked", "preview-first"}]
    if second_actions and (len(first_consumes) != 1 or any(first_consumes[0]["sequence"] >= r["sequence"] for r in second_actions)):
        errors.append("app-attempt-order")
    first_commits = [r for r in app if r["attempt"] == 1 and r["event"] == "commit"]
    if len(first_commits) == 1:
        start = first_commits[0]["sequence"]
        reentry = [r for r in app if r["attempt"] == 1 and r["event"] in {"editing-admitted", "preview-first"} and r["sequence"] > start]
        convergence = [r for r in app if reentry and r["attempt"] == 1 and r["event"] == "cancel" and r.get("reason") == "revision" and r["sequence"] > start]
        second_drag = [r for r in app if r["attempt"] == 2 and r["event"] in {"touch-began", "touch-moved", "touch-ended", "touch-cancelled", "editing-admitted", "editing-blocked", "preview-first", "editing-ended", "commit", "consume"}]
        second_commits = [r for r in app if r["attempt"] == 2 and r["event"] == "commit"]
        second_reentry = [r for r in app if second_commits and r["attempt"] == 2 and r["event"] in {"editing-admitted", "preview-first"} and r["sequence"] > second_commits[0]["sequence"]]
        second_convergence = [r for r in app if second_reentry and r["attempt"] == 2 and r["event"] == "cancel" and r.get("reason") == "revision" and r["sequence"] > second_commits[0]["sequence"]]
        terminals = [r for r in app if r["attempt"] in {1, 2} and r["event"] in {"consume", "ax"} and r["sequence"] > start]
        anchors = first_consumes + second_actions + reentry + convergence + second_drag + second_convergence + terminals
        if anchors:
            end = max(r["sequence"] for r in anchors)
            window = [r["sequence"] for r in app if start <= r["sequence"] <= end]
            if any(b != a + 1 for a, b in zip(window, window[1:])):
                errors.append("app-sequence-gap")
    if success:
        expected = [(attempt, event) for attempt in (1, 2) for event in
                    ("runner-begin", "runner-plan", "runner-wait", "runner-final")]
        observed = [(r["attempt"], r["event"]) for r in runner if r["event"] != "runner-return"]
        if observed != expected:
            errors.append("successful-runner-stages")
        if len(returns) != 1 or not runner or runner[-1] is not returns[0]:
            errors.append("successful-runner-return-order")
        for attempt in (1, 2):
            stages = {r["event"]: r for r in runner if r["attempt"] == attempt}
            wait, final = stages.get("runner-wait"), stages.get("runner-final")
            if not stages.get("runner-plan") or stages["runner-plan"].get("axCount") != attempt - 1:
                errors.append("successful-plan-count")
            if not wait or not final or any(wait.get(k) != final.get(k) for k in ("wait", "axCount")) or wait.get("wait") != 1 or wait.get("axCount") != attempt:
                errors.append("successful-runner-result")
            consumption = [r for r in app if r["attempt"] == attempt and r["event"] == "consume"]
            if len(consumption) != 1 or consumption[0].get("count") != attempt:
                errors.append("successful-attempt-consumption-missing")
            app_events = [r["event"] for r in app if r["attempt"] == attempt]
            if any(app_events.count(event) != 1 for event in
                   ("touch-began", "touch-ended", "editing-ended", "commit", "consume")) or "editing-admitted" not in app_events:
                errors.append("successful-app-stages")
        consumes = [r["attempt"] for r in app if r["event"] == "consume"]
        if consumes != [1, 2]:
            errors.append("successful-consumption-order")
    app_keys = {attempt_key(r) for r in app if r["attempt"] in {1, 2}}
    runner_keys = {attempt_key(r) for r in runner if r["attempt"] in {1, 2}}
    all_keys = sorted(app_keys | runner_keys)
    for key in all_keys:
        if (key in app_keys) != (key in runner_keys):
            errors.append("unmatched-source")
    finals_by_attempt = {attempt: next((r for r in runner if r["attempt"] == attempt and r["event"] == "runner-final"), None)
                         for attempt in (1, 2)}
    completed_both = all(finals_by_attempt[a] is not None and finals_by_attempt[a].get("wait") == 1 and finals_by_attempt[a].get("axCount") == a for a in (1, 2))
    if completed_both:
        if any(not any(r["attempt"] == a and r["event"] == "runner-plan" for r in runner) for a in (1, 2)):
            errors.append("successful-attempt-missing-plan")
        for attempt in (1, 2):
            records = [r for r in app if r["attempt"] == attempt and r["event"] == "consume"]
            if len(records) != 1 or records[0].get("count") != attempt:
                errors.append("successful-attempt-consumption-missing")
        final_two = finals_by_attempt[2]
        if len(returns) != 1 or returns[0].get("sequence", 0) <= final_two.get("sequence", 0):
            errors.append("successful-runner-return-missing")
    summaries = []
    for key in all_keys:
        case, scope, orientation, attempt = key
        a = [r for r in app if r["attempt"] in {1, 2} and attempt_key(r) == key]
        x = [r for r in runner if r["attempt"] in {1, 2} and attempt_key(r) == key]
        correlated = bool(a and x)
        plan = next((r for r in x if r["event"] == "runner-plan"), None)
        final = next((r for r in reversed(x) if r["event"] in {"runner-final", "runner-wait"}), None)
        consumption = next((r for r in a if r["event"] == "consume"), None)
        if final and final.get("wait") == 1 and final.get("axCount") == attempt and consumption is None:
            errors.append("missing-consume-on-success")
        if consumption and consumption.get("count") != attempt:
            errors.append("consume-count-attempt")
        commit = next((r for r in a if r["event"] == "commit"), None)
        if commit and consumption and commit.get("target") is not None and consumption.get("target") is not None and commit["target"] != consumption["target"]:
            errors.append("commit-consume-target-mismatch")
        app_base = min((r["uptimeMs"] for r in a), default=0)
        runner_base = min((r["uptimeMs"] for r in x), default=0)
        app_ordered = sorted(a, key=lambda r: r["sequence"])
        runner_ordered = sorted(x, key=lambda r: r["sequence"])
        touch_rows = [r for r in app_ordered if r["event"].startswith("touch-") and r["event"] != "touch-observer-armed"]
        edit_rows = [r for r in app_ordered if r["event"] not in {
            "touch-observer-armed", "touch-began", "touch-moved", "touch-ended", "touch-cancelled"}]
        plan_public = "unknown" if plan is None else {
            "startX": plan["startX"], "startY": plan["startY"], "endX": plan["endX"], "endY": plan["endY"],
            "basis": plan["basis"], "dtMs": plan["uptimeMs"] - runner_base,
            "axCount": plan.get("axCount", "unknown"), "axThumb": plan.get("axThumb", "unknown"),
        }
        touches = [{"event": r["event"], "x": r["x"], "y": r["y"], "basis": r["basis"],
                    "dtMs": r["uptimeMs"] - app_base, **({"reason": r["reason"]} if "reason" in r else {})}
                   for r in touch_rows]
        slider = [{"event": r["event"], "dtMs": r["uptimeMs"] - app_base,
                   **({"preview": r["preview"]} if "preview" in r else {}),
                   **({"target": r["target"]} if "target" in r else {}),
                   **({"count": r["count"]} if "count" in r else {}),
                   **({"axCount": r["axCount"]} if "axCount" in r else {}),
                   **({"axThumb": r["axThumb"]} if "axThumb" in r else {}),
                   **({"reason": r["reason"]} if "reason" in r else {})}
                  for r in edit_rows]
        app_events = [{"event": r["event"], "sequence": r["sequence"], "dtMs": r["uptimeMs"] - app_base} for r in app_ordered]
        runner_events = [{"event": r["event"], "sequence": r["sequence"], "dtMs": r["uptimeMs"] - runner_base} for r in runner_ordered]
        returned = next((r for r in runner if r["event"] == "runner-return"), None)
        late_status = ("unknown" if not correlated else
                       "possible-late-unverified" if final and final.get("wait") == 2 and consumption else
                       "unknown" if not consumption else "not-indicated")
        summaries.append({
            "orientation": orientation, "attempt": attempt,
            "correlation": "matched" if correlated else "app-only" if a else "runner-only",
            "intent": "yes" if correlated and any(r["event"] in {"touch-began", "editing-admitted", "editing-blocked"} for r in a) else "unknown",
            "observerMounted": "yes" if correlated and observer_mounted else "unknown",
            "consumed": "yes" if correlated and consumption else "unknown",
            "count": consumption.get("count", "unknown") if correlated and consumption else "unknown",
            "target": consumption.get("target", "unknown") if correlated and consumption else "unknown",
            "wait": final.get("wait", "unknown") if final else "unknown",
            "axCount": final.get("axCount", "unknown") if final else "unknown",
            "axThumb": final.get("axThumb", "unknown") if final else "unknown",
            "plan": plan_public, "touchTrace": touches, "sliderTrace": slider,
            "appEvents": app_events, "runnerEvents": runner_events,
            "runnerReturn": "unknown" if returned is None or not correlated else {"wait": returned.get("wait", "unknown"),
                "axCount": returned.get("axCount", "unknown"), "axThumb": returned.get("axThumb", "unknown")},
            "lateStatus": late_status,
        })
    if not summaries:
        summaries.append({"orientation": "unknown", "attempt": "unknown", "correlation": "missing-both",
                          "intent": "unknown", "observerMounted": "unknown", "consumed": "unknown",
                          "count": "unknown", "target": "unknown", "wait": "unknown", "axCount": "unknown",
                          "axThumb": "unknown", "plan": "unknown", "touchTrace": [], "sliderTrace": [],
                          "appEvents": [], "runnerEvents": [], "runnerReturn": "unknown", "lateStatus": "unknown"})
    if errors:
        for row in summaries:
            row.update(correlation="unknown", intent="unknown", observerMounted="unknown", consumed="unknown", count="unknown", target="unknown", lateStatus="unknown")
    output.write_text("\n".join(json.dumps(row, separators=(",", ":")) for row in summaries) + "\n", encoding="utf-8")
    return errors, summaries


def scrub_coordinates(row):
    result = dict(row)
    if isinstance(result.get("plan"), dict):
        result["plan"] = {k: v for k, v in result["plan"].items() if k not in {"startX", "startY", "endX", "endY"}}
    result["touchTrace"] = [{k: v for k, v in item.items() if k not in {"x", "y"}} for item in result["touchTrace"]]
    return result


def run(app_path, runner_path, output, success=False):
    return public_summary(load(app_path, "app"), load(runner_path, "runner"), output, success)


if __name__ == "__main__":
    if len(sys.argv) not in (5, 6) or sys.argv[1] != "--both" or (len(sys.argv) == 6 and sys.argv[5] != "--success"):
        raise SystemExit(2)
    errors, summaries = run(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]), len(sys.argv) == 6)
    print("I1_CURTAIN_VALIDATION " + json.dumps({"status": "invalid" if errors else "valid", "errors": sorted(set(errors))}, separators=(",", ":")))
    for row in summaries:
        print("I1_CURTAIN_SUMMARY " + json.dumps(scrub_coordinates(row), separators=(",", ":")))
    if errors:
        print("curtain diagnostic unavailable: " + ",".join(sorted(set(errors))), file=sys.stderr)
        raise SystemExit(1)
