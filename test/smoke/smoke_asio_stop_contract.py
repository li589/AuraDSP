#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_asio_stop_contract.py — ASIO 停流失败关闭契约
（ASIO-1 / ASIO-2 源码契约钉子）。

背景（2026-11-30 增量审查 ASIO-1/ASIO-2）：
  stop() 超时失败关闭做对了（保留 m_started 与句柄供重试），
  但 disposeBuffers() 无条件吞掉 stop() 返回值：线程可能还
  活着就 DestroyEngine + 释放全部缓冲——控制/泵线程迟退后
  触碰已销毁引擎与已释放缓冲（UAF）。且 m_pendingParamString
  由 control 线程写、DAW 线程（FinishEngineSetup）读，
  std::string 跨线程无同步（数据竞态）。

契约（源码级断言，压测留开发机/宾机专项）：
  1. disposeBuffers 必须检查 stop() 返回值，失败即中止
     销毁（DestroyEngine 出现在 stop 检查之后）；
  2. start() 保留 m_started 门（已启动不叠加第二对线程）；
  3. stop() 失败返回点在首个 CloseHandle 之前（失败不丢句柄）；
  4. m_pendingParamString 有互斥保护：头文件声明 mutex 成员，
     .cpp 中加锁点 >= 2（写侧 PullParamsFromBlock + 读侧
     FinishEngineSetup）。
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DRV = ROOT / "core" / "desktop" / "windows-drivers" / "04_asio_driver"
CPP = (DRV / "AuraAsioDriver.cpp").read_text(encoding="utf-8", errors="replace")
HDR = (DRV / "AuraAsioDriver.h").read_text(encoding="utf-8", errors="replace")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def func_body(src: str, signature: str) -> str:
    i = src.find(signature)
    if i < 0:
        return ""
    j = src.find("\nASIOError AuraAsioDriver::", i + len(signature))
    k = src.find("\nvoid AuraAsioDriver::", i + len(signature))
    ends = [x for x in (j, k) if x > 0]
    return src[i:min(ends) if ends else len(src)]


dispose = func_body(CPP, "AuraAsioDriver::disposeBuffers()")
check("disposeBuffers 函数可定位", bool(dispose))
m = re.search(r"if\s*\(\s*stop\(\)\s*!=\s*ASE_OK\s*\)", dispose)
check("ASIO-1: disposeBuffers 检查 stop() 返回值", m is not None)
destroy_at = dispose.find("m_engineLoader.DestroyEngine")
check("ASIO-1: stop 检查在 DestroyEngine 之前",
      m is not None and destroy_at > m.start(),
      f"check_at={m.start() if m else -1}, destroy_at={destroy_at}")

start = func_body(CPP, "AuraAsioDriver::start()")
check("ASIO-1: start() 保留 m_started 门",
      "if (m_started) {" in start)
# WIN-92: stop 超时后 start 不得假成功，须先重试 stop。
check("WIN-92: start() stopPending 先重试 stop",
      "stopPending" in start and "if (stop() != ASE_OK)" in start)
# WIN-02: init 重入不改档；createBuffers 查 dispose 返回 + 查重。
check("WIN-02: init 已分配/已启动时 no-op",
      "if (m_started || m_buffersAllocated) return ASIOTrue;" in CPP)
create = func_body(CPP, "AuraAsioDriver::createBuffers(")
check("WIN-02: createBuffers 检查 disposeBuffers 返回值",
      "if (disposeBuffers() != ASE_OK) return ASE_HWMalfunction;" in create)
check("WIN-02: createBuffers 重复 channelNum 查重",
      "bufferInfos[j].channelNum == bufferInfos[i].channelNum" in create)
# WIN-92: Release 拆不掉整实例 quarantine，不强行 delete/Unload。
check("WIN-92: Release 失败 quarantine 泄漏保命",
      "disposeBuffers() != ASE_OK" in CPP.split("::Release()")[1].split("::init")[0])

stop = func_body(CPP, "AuraAsioDriver::stop()")
fail_ret = stop.find("return ASE_HWMalfunction")
first_close = stop.find("CloseHandle")
check("ASIO-1: stop() 失败返回在 CloseHandle 之前（不丢句柄）",
      fail_ret > 0 and (first_close < 0 or fail_ret < first_close),
      f"fail_ret={fail_ret}, first_close={first_close}")

check("ASIO-2: 头文件声明 param string mutex",
      "std::mutex m_paramStringMutex" in HDR)
locks = CPP.count("m_paramStringMutex")
check("ASIO-2: .cpp 加锁点 >= 2（写侧+读侧）", locks >= 2, f"count={locks}")

print()
if FAIL:
    print("SMOKE FAIL: %d check(s) failed" % len(FAIL))
    sys.exit(1)
print("SMOKE PASS")
