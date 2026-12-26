#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""兼容薄壳：实现已迁入 installer/build/resources/build_packages.py。"""

from __future__ import annotations

import sys
from pathlib import Path

_ROOT = Path(__file__).resolve().parents[3]
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from installer.build.resources.build_packages import main  # noqa: E402

if __name__ == "__main__":
    sys.exit(main())
