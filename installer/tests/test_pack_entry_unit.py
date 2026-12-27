#!/usr/bin/env python3
"""统一打包入口 `installer/pack.py` 单测（纯参数解析/宿主校验，不触发打包）。

不引入 pytest：本仓测试一律 `python <file>` 直跑，CI 亦同。
"""

from __future__ import annotations

import importlib.util
import io
import sys
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

_INSTALLER = Path(__file__).resolve().parents[1]
_ENTRY = _INSTALLER / "pack.py"
_SPEC = importlib.util.spec_from_file_location("auradsp_pack_entry", _ENTRY)
assert _SPEC is not None and _SPEC.loader is not None
pack_entry = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(pack_entry)

FAILURES: list[str] = []


def check(name: str, cond: bool, extra: str = "") -> None:
    print(f"  {'PASS' if cond else 'FAIL'} {name} {extra}")
    if not cond:
        FAILURES.append(name)


def _run(argv: list[str], *, host: str = "windows",
         platform_main=None):
    out, err = io.StringIO(), io.StringIO()
    calls: list[tuple[str, list[str]]] = []

    def fake_platform_main(platform: str):
        def _main(rest: list[str]) -> int:
            calls.append((platform, list(rest)))
            return 0 if platform_main is None else platform_main(rest)
        return _main

    with mock.patch.object(pack_entry, "_host_platform", return_value=host), \
            mock.patch.object(pack_entry, "_platform_main",
                              side_effect=fake_platform_main), \
            redirect_stdout(out), redirect_stderr(err):
        rc = pack_entry.main(argv)
    return rc, out.getvalue(), err.getvalue(), calls


def test_help_and_usage() -> None:
    print("== 帮助与用法 ==")
    rc, out, err, calls = _run([])
    check("无参数返回 0", rc == 0 and not calls, f"rc={rc}")
    check("无参数打印用法", "用法:" in out and "--platform" in out)
    rc, out, err, calls = _run(["--help"])
    check("--help 返回 0", rc == 0 and "用法:" in out and not calls)
    rc, out, err, calls = _run(["-h"])
    check("-h 返回 0", rc == 0 and "用法:" in out and not calls)
    rc, out, err, calls = _run(["--platform", "linux", "--help"],
                               host="windows")
    check("平台 --help 跳过宿主校验并透传",
          rc == 0 and calls == [("linux", ["--help"])], str(calls))
    rc, out, err, calls = _run(["--platform", "windows", "--help"],
                               host="linux")
    check("Windows --help 在非 Windows 宿主仍可看帮助",
          rc == 0 and calls == [("windows", ["--help"])], str(calls))


def test_platform_parsing_and_errors() -> None:
    print("== --platform 解析与错误 ==")
    rc, out, err, calls = _run(["--platform"])
    check("--platform 缺值返回 2", rc == 2 and "缺少取值" in err, err)
    rc, out, err, calls = _run(["--platform="])
    check("--platform= 空值返回 2", rc == 2 and "不支持的平台" in err, err)
    rc, out, err, calls = _run(["--platform", "macos"])
    check("非法平台返回 2", rc == 2 and "不支持的平台" in err, err)
    rc, out, err, calls = _run(["--platform", "linux", "--what-if"],
                               host="windows")
    check("Linux 目标在 Windows 宿主被拒",
          rc == 2 and "Linux 打包只能在 Linux 宿主执行" in err, err)
    rc, out, err, calls = _run(["--platform", "windows", "--what-if"],
                               host="linux")
    check("Windows 目标在 Linux 宿主被拒",
          rc == 2 and "Windows 打包只能在 Windows 宿主执行" in err, err)
    rc, out, err, calls = _run(["--platform", "android", "--what-if"],
                               host="macos")
    check("Android 目标在 macOS 宿主被拒",
          rc == 2 and "Android 打包只能在 Windows/Linux 宿主执行" in err, err)
    rc, out, err, calls = _run(["--platform", "linux", "--build"],
                               host="linux")
    check("Linux 目标在 Linux 宿主放行",
          rc == 0 and calls == [("linux", ["--build"])], str(calls))
    rc, out, err, calls = _run(["--platform", "android", "--ksu", "require"],
                               host="windows")
    check("Android 目标在 Windows 宿主放行",
          rc == 0 and calls == [("android", ["--ksu", "require"])],
          str(calls))
    rc, out, err, calls = _run(["--platform", "android", "--ksu", "require"],
                               host="linux")
    check("Android 目标在 Linux 宿主放行",
          rc == 0 and calls == [("android", ["--ksu", "require"])],
          str(calls))


def test_platform_forms_and_passthrough() -> None:
    print("== 平台写法与参数透传 ==")
    cases = [
        (["--platform=linux", "--build", "--config", "Debug"],
         "linux", "linux", ["--build", "--config", "Debug"]),
        (["-p", "windows", "--mode", "all"],
         "windows", "windows", ["--mode", "all"]),
        (["-p=android", "--ksu", "require"],
         "android", "linux", ["--ksu", "require"]),
        (["--build", "--platform", "android", "--ksu", "skip"],
         "android", "windows", ["--build", "--ksu", "skip"]),
    ]
    for argv, expected_platform, host, expected_rest in cases:
        rc, out, err, calls = _run(argv, host=host)
        check(f"解析 {argv[0]}",
              rc == 0 and calls == [(expected_platform, expected_rest)],
              str(calls))
    platform, rest = pack_entry._extract_platform(
        ["--platform", "android", "--ksu", "require"])
    check("_extract_platform 基本解析",
          platform == "android" and rest == ["--ksu", "require"])
    platform, rest = pack_entry._extract_platform(["--platform=LINUX"])
    check("_extract_platform 归一大小写",
          platform == "linux" and rest == [])
    try:
        pack_entry._extract_platform(["--platform"])
    except ValueError as exc:
        check("_extract_platform 缺值抛 ValueError", "缺少取值" in str(exc))
    else:
        check("_extract_platform 缺值抛 ValueError", False)
    rc, out, err, calls = _run(["--platform", "windows", "--platform"],
                               host="windows")
    check("重复 --platform 末项缺值返回 2", rc == 2 and not calls, err)


def main() -> int:
    test_help_and_usage()
    test_platform_parsing_and_errors()
    test_platform_forms_and_passthrough()
    if FAILURES:
        print(f"\ntest_pack_entry_unit: {len(FAILURES)} FAIL")
        return 1
    print("\ntest_pack_entry_unit: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
