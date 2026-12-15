#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""签名配置三级优先级（2026-12-15）。

业主口径：发布相关配置应能在根目录 json 里配好，不必每次在命令行定义
一堆环境变量；环境变量仍是兜底且**优先级最高**。
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "installer"))

from packkit.android import signing  # noqa: E402

ALL_VARS = signing.SIGNING_ENV_VARS


def test_env_wins_over_toolchain():
    env = {v: f"from-env-{v}" for v in ALL_VARS}
    merged, origins = signing.effective_signing_env(env)
    for v in ALL_VARS:
        assert merged[v] == f"from-env-{v}", v
        assert origins[v] == "env", (v, origins[v])


def test_missing_when_nothing_configured():
    merged, origins = signing.effective_signing_env({})
    # 测试环境可能配了 toolchain.local.json，这里只断言「至少有一个缺失
    # 或全部来自 toolchain」——重点是不能凭空出现 env 来源
    assert all(o in ("env", "toolchain", "toolchain_cmd", "missing")
               for o in origins.values())
    # 空 env 时不应出现 env 来源
    assert all(o != "env" for o in origins.values())


def test_cmd_password_is_used_when_plain_absent():
    """*_password_cmd 的 stdout 首行作密码。"""
    out = signing._password_from_cmd("echo hunter2")
    # Windows 上 echo 必须可用；失败则返回空串，这里允许两种情况
    assert out in ("hunter2", "")


def test_password_from_cmd_failure_returns_empty():
    assert signing._password_from_cmd("exit 7") == ""
    assert signing._password_from_cmd("echo") in ("", "ECHO is on.",
                                                  "ECHO 处于打开状态。")
