#!/usr/bin/env python3
"""Discard raw XCTest output from public stdout; retain it on the runner only."""
import json
import sys

PREFIX = "I1_CURTAIN_PHASE "
SAMPLE_PREFIX = "I1_CURTAIN_SAMPLE "
PHASES = {"rotation-before", "rotation-orientation", "rotation-after", "geometry", "ready", "labels", "capture", "ax", "plan", "dispatch", "wait", "return"}
REASONS = {"unavailable", "window-invalid", "window-empty", "orientation", "foreground", "slider-missing", "slider-disabled", "slider-not-hittable", "frame-invalid", "frame-small", "viewport", "point-invalid", "screen-bounds", "axis", "unstable", "deadline-overrun", "xctest-issue"}
QUERIES = {"none", "app-frame", "app-state", "slider-exists", "slider-enabled", "slider-hittable", "slider-frame", "app-origin", "app-right", "app-bottom", "slider-left", "slider-right", "slider-top", "slider-bottom", "plan-start", "plan-end", "dispatch-start", "dispatch-end"}
AXES = {"none", "app-right-x", "app-right-y", "app-bottom-x", "app-bottom-y", "slider-left-x", "slider-left-y", "slider-right-x", "slider-right-y", "slider-top-x", "slider-top-y", "slider-bottom-x", "slider-bottom-y"}


def valid_sample(row):
    required = {"state", "reason", "query", "axis", "attempt", "orientation"}
    if not isinstance(row, dict) or not required <= set(row) or set(row) - required - {"width", "height", "intersects", "deltaMilli"}:
        return False
    if row["state"] not in {"recovered", "deadline", "rejected", "query-issue"} or row["reason"] not in REASONS or row["query"] not in QUERIES or row["axis"] not in AXES or type(row["attempt"]) is not int or row["attempt"] not in {1, 2} or row["orientation"] not in {"portrait", "landscape"}:
        return False
    if ("width" in row) != ("height" in row) or any(type(row[k]) is not int or not 0 <= row[k] < 10000 for k in ("width", "height") if k in row):
        return False
    if "intersects" in row and type(row["intersects"]) is not bool:
        return False
    if row["reason"] == "axis":
        if row["axis"] == "none" or type(row.get("deltaMilli")) is not int or not 501 <= row["deltaMilli"] <= 9_999_999 or row.get("intersects") is not True:
            return False
    elif row["axis"] != "none" or "deltaMilli" in row:
        return False
    if row["reason"] == "viewport" and row.get("intersects") is not False:
        return False
    if row["state"] == "query-issue" and (row["reason"] != "xctest-issue" or row["query"] == "none"):
        return False
    if row["reason"] == "xctest-issue" and row["state"] != "query-issue":
        return False
    return True

for _line in sys.stdin:
    if _line.startswith(SAMPLE_PREFIX):
        try:
            sample = json.loads(_line[len(SAMPLE_PREFIX):])
            if valid_sample(sample):
                print(SAMPLE_PREFIX + json.dumps(sample, separators=(",", ":")), flush=True)
        except (ValueError, TypeError, KeyError):
            pass
        continue
    if not _line.startswith(PREFIX):
        continue
    try:
        row = json.loads(_line[len(PREFIX):])
        if not isinstance(row, dict) or set(row) not in ({"phase", "state", "attempt", "orientation"}, {"phase", "state", "attempt", "orientation", "width", "height", "observed", "basis"}):
            continue
        if row["phase"] not in PHASES or row["state"] not in {"begin", "observed", "failed"} or type(row["attempt"]) is not int or row["attempt"] not in {1, 2} or row["orientation"] not in {"portrait", "landscape"}:
            continue
        if "width" in row and (row["state"] != "observed" or row["basis"] != "app-frame" or row["observed"] not in {"portrait", "landscape", "square"} or any(type(row[k]) is not int or not 0 <= row[k] < 10000 for k in ("width", "height"))):
            continue
        print(PREFIX + json.dumps(row, separators=(",", ":")), flush=True)
    except (ValueError, TypeError, KeyError):
        continue
sys.stdout.write("XCTest output captured privately; sanitized curtain summary follows.\n")
