#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""兼容薄壳：实现已迁入 installer/build/android/build_watch_dex.py。"""

from __future__ import annotations

import sys
from pathlib import Path

_ROOT = Path(__file__).resolve().parents[2]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from installer.build.android.build_watch_dex import main  # noqa: E402

if __name__ == "__main__":
    sys.exit(main())
