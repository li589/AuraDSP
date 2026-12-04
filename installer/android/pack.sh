#!/usr/bin/env bash
# Android 打包转发壳：命令行与 pack.py 完全一致。
# 用法：bash installer/android/pack.sh --build --ksu require
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
python_bin="${PYTHON:-python3}"
if ! command -v "$python_bin" >/dev/null 2>&1; then
  python_bin="python"
fi
exec "$python_bin" "$here/pack.py" "$@"
