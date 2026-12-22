#!/usr/bin/env python3
"""`installer/shared/version_resolver.py` 命令行契约回归（INS-19，2026-12-20）。

发行门禁脚本：任何一种用法错误都必须以「error:」说明并返回 1，不得抛
回溯（IndexError）或把别的选项当成参数值。只读 pubspec，不写任何文件。
"""

from __future__ import annotations

import contextlib
import importlib.util
import io
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
RESOLVER = ROOT / "installer" / "shared" / "version_resolver.py"

FAILURES: list[str] = []


def check(name: str, cond: bool, extra: str = "") -> None:
    print(f"  {'PASS' if cond else 'FAIL'} {name} {extra}")
    if not cond:
        FAILURES.append(name)


def load():
    spec = importlib.util.spec_from_file_location("version_resolver", RESOLVER)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def run(mod, argv: list[str]) -> tuple[int | str, str, str]:
    """返回 (退出码或异常类型名, stdout, stderr)。"""
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        try:
            rc: int | str = mod.main(argv)
        except SystemExit as exc:
            # SystemExit(文本) 由解释器打印文本并以 1 退出；这里等价复现。
            rc = 1 if isinstance(exc.code, str) else (exc.code or 0)
            if isinstance(exc.code, str):
                err.write(exc.code)
        except Exception as exc:  # noqa: BLE001 - 回溯即失败
            rc = type(exc).__name__
    return rc, out.getvalue(), err.getvalue()


def main() -> int:
    mod = load()
    values = mod.resolve()
    tag = values["AURADSP_TAG"]

    rc, out, _ = run(mod, ["--get", "AURADSP_TAG"])
    check("--get AURADSP_TAG 打印标签", rc == 0 and out.strip() == tag, f"rc={rc} out={out.strip()!r}")

    rc, out, _ = run(mod, ["--check-tag", tag])
    check("--check-tag 正确标签通过", rc == 0 and "ok" in out, f"rc={rc} out={out.strip()!r}")

    rc, _, err = run(mod, ["--check-tag", "v99.99.9"])
    check("--check-tag 错误标签以 error 退出 1",
          rc == 1 and "error:" in err and "不一致" in err, f"rc={rc} err={err.strip()!r}")

    rc, _, err = run(mod, ["--get"])
    check("--get 缺值：明确报错而非 IndexError",
          rc == 1 and "缺少参数值" in err and "IndexError" not in str(rc),
          f"rc={rc} err={err.strip()!r}")

    rc, _, err = run(mod, ["--check-tag"])
    check("--check-tag 缺值：明确报错而非 IndexError",
          rc == 1 and "缺少参数值" in err, f"rc={rc} err={err.strip()!r}")

    rc, _, err = run(mod, ["--get", "--check-tag"])
    check("--get 后跟别的选项：按缺值报错，不把选项当变量名",
          rc == 1 and "缺少参数值" in err and "未知变量" not in err,
          f"rc={rc} err={err.strip()!r}")

    rc, out, _ = run(mod, ["--json"])
    check("--json 仍输出四个变量", rc == 0 and "AURADSP_TAG" in out, f"rc={rc}")

    rc, _, err = run(mod, ["--get", "NOPE"])
    check("--get 未知变量仍报「未知变量」",
          rc == 1 and "未知变量 NOPE" in err, f"rc={rc} err={err.strip()!r}")

    # RV22-INS-02: 未知/组合/多余参数 fail-closed
    for bad in (["--chek-tag", "v0.0.0"], ["--json", "--get"],
                ["--get", "AURADSP_TAG", "extra-junk"], ["--bogus"]):
        rc, out, err = run(mod, bad)
        check(f"用法错误 {bad} 报错不放行",
              rc == 1 and "未知参数" in err and "export" not in out,
              f"rc={rc} out={out.strip()!r} err={err.strip()!r}")

    print("version_resolver unit: " + ("FAIL" if FAILURES else "PASS"))
    return 1 if FAILURES else 0


if __name__ == "__main__":
    sys.exit(main())
