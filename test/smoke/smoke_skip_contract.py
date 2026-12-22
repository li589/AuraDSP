#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_skip_contract.py — T11/T14（2026-12-17，owner 裁定 B + 复审细化）。

整脚本跳过统一用退出码 2：
  * runner 把 rc=2 计入 SKIPPED（不再计 PASS），全跳过时自己返回 2；
  * P11 的 PASS+SKIP 混合不得再打印 `[100%]`；
  * test/smoke/_skip.py 提供 SKIP_RC=2 / skip()，登记为 helper；
  * smoke 文件里不得再有「打印跳过原因后 rc=0」的旧形态。

本契约同时钉住「主契约语义」：
  * 主契约未执行（缺产物/缺环境）必须整脚本 rc=2；
  * 只有显式放行清单里的脚本可保留「先跑源码/反向断言、仅夹具段跳过」
    的 rc=0 形态，且每个放行项必须带理由；
  * 扫描按「跳过语义关键词 + rc=0 退出」定位，不再只认相邻行的字面
    `SKIP`/`sys.exit(0)`（旧实现会被 `return 0`、跨行文案绕过）。

附反向自检，证明扫描器不是恒绿。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
RUNNER = os.path.join(ROOT, "test", "runner.py")
HELPER = os.path.join(ROOT, "test", "smoke", "_skip.py")
REGISTRY = os.path.join(ROOT, "test", "smoke", "smoke_runner_registry.py")
SMOKE_DIR = os.path.join(ROOT, "test", "smoke")
FAIL = []

# 跳过语义关键词：紧邻 rc=0 出现即视为「跳过路径」（误报用放行清单吸收）。
SKIP_WORDS = (
    "SKIP", "跳过", "未执行", "不断言", "not installed", "not built",
    "missing", "不可用", "not available",
)

# 允许「主契约已执行、仅可选夹具段 rc=0 跳过」的脚本（理由必填）。
PARTIAL_OK = {
    "smoke_reverb_rate_consistency.py":
        "先跑 [S] 源码断言；缺 DLL 时仅行为段跳过，主契约源码部分已验证",
    "smoke_vaio_clock_grid.py":
        "先跑源码断言；缺编译器时仅夹具段跳过，主契约源码部分已验证",
    "smoke_android_hal_contract.py":
        "源码/反向对照已执行；仅 native 夹具缺编译器时跳过",
    "smoke_plugin_fault_latch.py":
        "源码不变式先执行；仅活体节缺引擎跳过（CHILD-SKIP 由父脚本解析）",
    "smoke_cross_mode_consistency.py":
        "worker 子进程以 JSON skipped 标记回报，父进程随即转 rc=2（顶层仍整脚本 SKIP）",
}


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def rc0_skip_lines(text):
    """返回「跳过语义 + rc=0 退出」所在行号（1-based）。

    窗口取 rc=0 前 5 行：足以覆盖跨行 print、if 分支与注释说明。只统计
    缩进不深于该 rc 行的跳过文案——同一函数更内层分支里的跳过说明（其
    已自行 return 2）不算作成功路径上的跳过。
    """
    lines = text.splitlines()
    hits = []
    for i, line in enumerate(lines):
        stripped = line.strip()
        if not (re.match(r"return\s+0\s*$", stripped)
                or stripped in ("sys.exit(0)", "exit(0)")):
            continue
        indent = len(line) - len(line.lstrip())
        flagged = False
        for back in range(max(0, i - 5), i + 1):
            candidate = lines[back]
            if len(candidate) - len(candidate.lstrip()) > indent:
                continue
            if any(word in candidate for word in SKIP_WORDS):
                flagged = True
                break
        if flagged:
            hits.append(i + 1)
    return hits


runner = read(RUNNER)
helper = read(HELPER)
registry = read(REGISTRY)

check("runner 识别 rc=2 为 SKIP", "elif rc == 2:" in runner)
check("rc=2 计入 skipped 而非 passed",
      "outcome = 'skip'" not in runner and
      "skipped += 1" in runner.split("elif rc == 2:", 1)[1][:900])
check("全跳过时 runner 返回 2",
      "ALL SMOKE TESTS SKIPPED" in runner and
      "return 2" in runner)
def mixed_branch(text):
    """PASSED WITH SKIPS 之后的混合分支正文（到下一个 elif 为止）。"""
    if "PASSED WITH SKIPS" not in text:
        return ""
    return text.split("PASSED WITH SKIPS", 1)[1].split("elif", 1)[0]


check("PASS+SKIP 混合不再打印 [100%]",
      bool(mixed_branch(runner)) and "[100%]" not in mixed_branch(runner))
check("strict 模式把 rc=2 判失败",
      "strict_env_skip" in runner and
      "strict: 整脚本跳过按未执行判失败" in runner)
check("空选择不得全绿",
      "NO SMOKE TESTS SELECTED" in runner)
check("helper 定义 SKIP_RC=2", "SKIP_RC = 2" in helper)
check("helper 以 SystemExit(SKIP_RC) 终止", "SystemExit(SKIP_RC)" in helper)
check("helper 写明主契约语义", "主契约" in helper)
check("helper argparse 用法错误退出 1（不冒充 SKIP）",
      "SmokeArgumentParser" in helper and "self.exit(1" in helper)
check("_skip.py 登记为 helper", '"_skip.py"' in registry)

# RV18-TLS-02：worker/子进程异常不得再返回 2（否则 runner 计 SKIPPED）。
asrc = read(os.path.join(SMOKE_DIR, "smoke_asrc_safety.py"))
check("ASRC worker 异常返回 1 而非 SKIP(2)",
      asrc.count("return 1  # RV18-TLS-02") >= 3)
check("runner 支持 strict 跳过开关",
      "--strict-env-skip" in runner and
      "AURADSP_SMOKE_STRICT" in runner)

# ---- 旧「跳过 + rc=0」形态：全目录扫描（放行清单外一律判红）----
offenders = []
for name in sorted(os.listdir(SMOKE_DIR)):
    if not name.endswith(".py") or name in ("_skip.py", "smoke_skip_contract.py"):
        continue
    if name in PARTIAL_OK:
        continue
    for line_no in rc0_skip_lines(read(os.path.join(SMOKE_DIR, name))):
        offenders.append(f"{name}:{line_no}")
check("无未放行的「跳过语义 + rc=0」形态", not offenders,
      ", ".join(offenders[:10]))

# ---- 放行清单自洽：不得残留已不存在的文件/缺理由项 ----
stale = [name for name in PARTIAL_OK
         if not os.path.isfile(os.path.join(SMOKE_DIR, name))]
check("放行清单无失效条目", not stale, ", ".join(stale[:8]))
blank = [name for name, why in PARTIAL_OK.items() if not why.strip()]
check("放行清单每条都有理由", not blank, ", ".join(blank[:8]))

# ---- 已迁移代表点：缺产物路径必须是 2（非 0）----
representative = {
    "smoke_pcm_tap.py": "return 2",
    "smoke_apo_engine.py": "return 2",
    "smoke_plugin_host_priority.py": "return 2",
    "smoke_milkdrop_render.py": "return 2",
    "smoke_projectm_bridge_runtime_linux.py": "return 2",
    "smoke_latency_real_resource.py": "return 2",
    "smoke_plugin_izotope_setproc.py": "sys.exit(2)",
    "smoke_plugin_prime_no_double_send.py": "return 2",
}
unmigrated = [f"{name}" for name, token in representative.items()
              if token not in read(os.path.join(SMOKE_DIR, name))]
check("代表脚本缺产物路径已迁移为 rc=2", not unmigrated,
      ", ".join(unmigrated[:8]))

# ---- RV22-TST-02/03/12：本轮新 skip 误伤形态全目录扫描 ----
# (a) environ.get("AURADSP_DLL", require_engine_lib()) 急切求值使显式
#     覆盖永不生效；(b) require_engine_lib 在首条 check 之后调用会把
#     已发生的 FAIL 吞成 SKIPPED；(c) 仓内夹具/源码缺失判 SKIP。
def eager_hit(text):
    return bool(re.search(r'environ\.get\(\s*"AURADSP_DLL",\s*'
                          r'(EA\.)?require_engine_lib', text))


def late_require_hit(text):
    first_check = min([m.start() for m in
                       re.finditer(r"^check\(|^\s+check\(", text, re.M)]
                      or [len(text)])
    return any(m.start() > first_check
               for m in re.finditer(r"require_engine_lib\(\)", text))


def fixture_skip_hit(text):
    return bool(re.search(r"SKIP \(fixture missing|fixture missing[^\n]*\n"
                          r"[^\n]*exit\(2\)", text, re.I))


eager, late_require, fixture_skip = [], [], []
for name in sorted(os.listdir(SMOKE_DIR)):
    if not name.endswith(".py") or name == "smoke_skip_contract.py":
        continue
    text = read(os.path.join(SMOKE_DIR, name))
    if eager_hit(text):
        eager.append(name)
    if late_require_hit(text):
        late_require.append(name)
    if fixture_skip_hit(text):
        fixture_skip.append(name)
check("无 environ.get 急切求值 require 形态", not eager, ", ".join(eager[:8]))
check("无 require 在首条 check 之后形态", not late_require,
      ", ".join(late_require[:8]))
check("无仓内夹具缺失 SKIP 形态", not fixture_skip,
      ", ".join(fixture_skip[:8]))
# 反向自检：三形态合成样本必须命中、合规样本不得误报
check("反向自检：急切求值样本命中",
      eager_hit('DLL = os.environ.get("AURADSP_DLL", EA.require_engine_lib())')
      and not eager_hit('DLL = os.environ.get("AURADSP_DLL") or EA.require_engine_lib()'))
check("反向自检：require 在 check 后样本命中",
      late_require_hit("check('a', True)\nDLL = EA.require_engine_lib()\n")
      and not late_require_hit("DLL = EA.require_engine_lib()\ncheck('a', True)\n"))
check("反向自检：夹具缺失 SKIP 样本命中",
      fixture_skip_hit("print('SKIP (fixture missing)')\nsys.exit(2)\n")
      and not fixture_skip_hit("print('FAIL fixture missing')\nsys.exit(1)\n"))

# ---- 反向自检：旧样本必须被扫描器命中 ----
synthetic_old = (
    "def main():\n"
    "    print('[SKIP] 缺产物')\n"
    "    return 0\n")
check("反向自检：跨行 SKIP+return 0 命中",
      rc0_skip_lines(synthetic_old) == [3])
synthetic_new = (
    "def main():\n"
    "    print('[SKIP] 缺产物')\n"
    "    return 2\n")
check("反向自检：迁移后的 rc=2 不误报",
      rc0_skip_lines(synthetic_new) == [])

print()
if FAIL:
    print("skip contract FAILURES:", FAIL)
    sys.exit(1)
print("skip contract: all checks passed")
