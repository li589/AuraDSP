#!/usr/bin/env python3
"""Thin compatibility wrapper: implementation moved to
installer/build/windows/perf_regression.py (2026-12-24).

Keeps the legacy `python tools/build/windows/perf_regression.py ...` command
line working; all arguments and exit codes pass through unchanged.
"""
import runpy
from pathlib import Path

_TARGET = (Path(__file__).resolve().parents[3] / "installer" / "build"
           / "windows" / "perf_regression.py")

if __name__ == "__main__":
    runpy.run_path(str(_TARGET), run_name="__main__")
