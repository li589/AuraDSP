#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""win_env_sanitize --log 必须同时写日志文件与实时终端输出。"""
import os
import pathlib
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "tools" / "build" / "win_env_sanitize.py"


@unittest.skipUnless(os.name == "nt", "win_env_sanitize 仅 Windows 可执行")
class TeeOutput(unittest.TestCase):
    def test_log_tee_streams_to_stdout(self):
        with tempfile.TemporaryDirectory() as td:
            log_path = pathlib.Path(td) / "child.log"
            child = (
                "import time\n"
                "print('tee-first', flush=True)\n"
                "time.sleep(0.6)\n"
                "print('tee-second', flush=True)\n"
            )
            proc = subprocess.Popen(
                [sys.executable, str(SCRIPT), "--log", str(log_path),
                 sys.executable, "-c", child],
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                text=True, encoding="utf-8", errors="replace", bufsize=1)
            seen = {}
            try:
                assert proc.stdout is not None
                for line in proc.stdout:
                    stripped = line.strip()
                    if stripped == "tee-first" and "first" not in seen:
                        seen["first"] = time.monotonic()
                    if stripped == "tee-second" and "second" not in seen:
                        seen["second"] = time.monotonic()
                        break
                rc = proc.wait(timeout=30)
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait()
                if proc.stdout is not None:
                    proc.stdout.close()
            self.assertEqual(rc, 0)
            self.assertIn("first", seen)
            self.assertIn("second", seen)
            self.assertGreaterEqual(
                seen["second"] - seen["first"], 0.3,
                "子进程输出应实时透传到终端，而非结束后一次性输出")
            log_text = log_path.read_text(encoding="utf-8", errors="replace")
            self.assertIn("tee-first", log_text)
            self.assertIn("tee-second", log_text)


if __name__ == "__main__":
    unittest.main()
