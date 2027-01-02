#!/usr/bin/env python3
"""Discard raw XCTest output from public stdout; retain it on the runner only."""
import json
import sys

PREFIX = "I1_CURTAIN_PHASE "
PHASES = {"rotation-before", "rotation-orientation", "rotation-after", "geometry", "ready", "labels", "capture", "ax", "plan", "dispatch", "wait", "return"}

for _line in sys.stdin:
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
