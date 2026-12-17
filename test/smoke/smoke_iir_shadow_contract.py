#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_iir_shadow_contract.py — IIR 系数三集源码契约（R-C06 / P-072 / P-090）。

为何是源码契约而非纯运行时判别：撕裂的运行时后果与合法切换瞬态
在量级上不可分——极端设计（±12 dB zigzag、order 6）在块边界整集
切换下单线程峰值已达 153（4 块翻转）/ 4280（1 块翻转），并发翻转
时修复前后均达 ~1e5..1e6 且全有限，任何固定界都无法把「撕裂极点」
与「共享 z 状态的泵激瞬态」分开（实测记录见计划 R-C06 注记）。
故撕裂的消除靠结构保证，本 smoke 钉住该结构：

  1. MultimodalEQ 带 B/T 两套影子集与发布/在途索引字段；
  2. eq_publish_iir 带 P-064 同款守卫（在途计数 + 上次发布快照）；
  3. AxisInterpolation 的 IIR 设计只经安全目标集指针（tc1/tc2/td0/td1/
     tsec）写 HSHOSVF，选集排除活动集与 RT 在途集；
  4. Enable 与 AxisInterpolation 都会重试延后的发布；
  5. Process 的 IIR 支路块首只载入一次活动集索引，样本循环用本地
     指针/步长索引，不再出现 jdsp->mEQ.nSec / jdsp->mEQ.c1[ 直读；
  6. 构造函数初始化发布簿记；PATCHES.md 有 P-072 登记。
运行时侧由原生 multimodal_eq_concurrency_test 的 race_iir（温和
设计 soak + 终局提交可闻）与 iir_st 对照兜底。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
EQ_C = os.path.join(ROOT, "engine", "legacy", "jdsp", "Effects", "multimodalEQ.c")
HDR = os.path.join(ROOT, "engine", "legacy", "jdsp", "jdsp_header.h")
PATCHES = os.path.join(ROOT, "engine", "legacy", "PATCHES.md")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


src = open(EQ_C, encoding="utf-8").read()
hdr = open(HDR, encoding="utf-8").read()
patches = open(PATCHES, encoding="utf-8").read()

for field in ("c1S", "c2S", "d0S", "d1S", "secS", "nSecS",
              "overallGainS", "c1T", "c2T", "d0T", "d1T", "secT",
              "nSecT", "overallGainT", "iirActive", "iirPendingSet",
              "iirRtSet", "iirSwapProc", "iirPending"):
    check("影子集字段 %s 在位" % field, field in hdr)

check("eq_publish_iir 定义在位", "static int eq_publish_iir(JamesDSPLib *jdsp)" in src)
pub = src.split("static int eq_publish_iir")[1].split("static int eq_refresh_fir")[0]
check("发布守卫含在途计数与发布快照",
      "convInFlight" in pub and "iirSwapProc" in pub and "iirPending" in pub)
check("发布经原子翻转 iirActive", "eq_iir_active_store" in pub)
check("发布使用显式 pendingSet（不再由 1-active 推断）",
      "iirPendingSet" in pub and
      "eq_iir_active_store(jdsp, 1 - eq_iir_active_load(jdsp))" not in src)

check("HSHOSVF 调用恰 2 处且都写目标集",
      src.count("HSHOSVF(jdsp->fs, designFreq, order, dB, overallGain, tc1 + i * nSec") == 2,
      "count=%d" % src.count("HSHOSVF("))
check("不存在向 A 集直写系数的旧形态",
      "jdsp->mEQ.sec[i] = HSHOSVF" not in src and
      "jdsp->mEQ.c1 + i * jdsp->mEQ.nSec" not in src)
check("安全集排除活动集与 RT 在途集",
      "iirRtSet" in src and
      "if (s == activeSet) continue;" in src and
      "if (inFlight != 0 && s == rtSet) continue;" in src)
check("写侧记录 pendingSet",
      "jdsp->mEQ.iirPendingSet = target;" in src)

check("发布重试点 >= 2（AxisInterpolation + Enable）",
      src.count("eq_publish_iir(jdsp);") >= 3,
      "calls=%d" % src.count("eq_publish_iir(jdsp);"))

proc = src.split("void MultimodalEqualizerProcess")[1]
check("Process 块首只载入一次活动集", proc.count("eq_iir_active_load(jdsp)") == 1,
      "loads=%d" % proc.count("eq_iir_active_load(jdsp)"))
check("样本循环用本地指针/步长索引",
      "c1[i * nSec + j]" in proc and "d0[i * nSec + j]" in proc and
      "sec[i]" in proc)
# 块首的集选择行是唯一允许的共享读：nSec 选择行含 nSecS+nSec 两次
# 出现、c1/c2/d0/d1/sec 选择行同理各两次（S 与非 S）；样本循环内
# 不得再出现任何 jdsp->mEQ.<系数> 直读。
check("共享系数仅在块首选择行出现（每字段恰 3 次）",
      all(proc.count("jdsp->mEQ.%s" % f) == 3
          for f in ("c1", "c2", "d0", "d1", "sec", "nSec")) and
      proc.count("jdsp->mEQ.overallGain") == 3,
      "counts=%s" % {f: proc.count("jdsp->mEQ.%s" % f)
                     for f in ("c1", "c2", "d0", "d1", "sec", "nSec",
                               "overallGain")})

ctor = src.split("void MultimodalEqualizerConstructor")[1].split("void MultimodalEqualizerDestructor")[0]
check("构造函数初始化发布簿记",
      "jdsp->mEQ.iirActive = 0;" in ctor and
      "jdsp->mEQ.iirPending = 0;" in ctor and
      "jdsp->mEQ.iirPendingSet = 0;" in ctor and
      "jdsp->mEQ.iirRtSet = 0;" in ctor)

check("PATCHES.md 有 P-072 登记", "## P-072" in patches)
check("PATCHES.md 有 P-090 登记", "## P-090" in patches)

print("smoke_iir_shadow_contract: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
