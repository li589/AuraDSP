#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""整脚本跳过约定（T11，2026-12-17；T14 细化主契约语义）。

退出码语义（只约束 runner 调用的登记 smoke 顶层，不是全仓协议）：
  * 0 = 本脚本**主契约断言**全部执行并通过；
  * 2 = 整脚本未执行主契约（缺产物/缺环境），runner 计 SKIPPED，绝不
        冒充 PASS。即使先后执行了前置/基线检查，只要主契约一条都没跑，
        也必须整脚本 SKIP；
  * 其它非零/崩溃/超时 = FAIL。

「部分段落跳过」只在主契约已验证、且输出写明哪一段未验证时才允许返回
0；哪类脚本属于该情形由 `test/smoke/smoke_skip_contract.py` 的放行清单
显式登记。要求产物必须实跑的发布门禁可给 runner 传 --strict-env-skip
把 rc=2 判为失败。
"""
import argparse
import sys

SKIP_RC = 2


class SmokeArgumentParser(argparse.ArgumentParser):
    """argparse 用法错误默认退出 2，与整脚本 SKIP 撞码（RV18-TLS-02）：
    参数写错会被 runner 计成 SKIPPED 吞掉真实失败。用本类解析的 smoke
    用法错误退出 1（FAIL），rc=2 只留给真正的整脚本跳过。"""

    def error(self, message):
        self.print_usage(sys.stderr)
        self.exit(1, f"{self.prog}: error: {message}\n")


def skip(message):
    """打印跳过原因并以 SKIP_RC 终止整脚本。"""
    print(message)
    raise SystemExit(SKIP_RC)
