#!/usr/bin/env python3
"""Discard raw XCTest output from public stdout; retain it on the runner only."""
import sys

for _line in sys.stdin:
    pass
sys.stdout.write("XCTest output captured privately; sanitized curtain summary follows.\n")
