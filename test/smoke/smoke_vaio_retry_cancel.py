#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""契约：VAIO 启动失败的自愈重试必须在模式切走时被取消。

为何是源码契约：缺陷在真机（开发机本机）定罪——用户先选 VAIO
输入/输出，驱动未装、桥 start rc=-1 登记 5s 自愈重试；随后切到
WASAPI 录制×WASAPI 输出测试，attach/detach 每约 5s 循环：重试
触发 startVaioBridge，其首行无条件 windowsCapture.detach 拆掉
正在跑的 WASAPI 链，start 又必失败、链自动重挂后下个周期再被
拆（iso 日志 2026-12-02 22:15 场次：vaiomode retry 与
capturemode detached 同毫秒，viz max=0.701 证明窗口内音频真通）。
根源：stopOtherBridges 只认 bridgeManager.activeId，启动失败的
桥从未入 active 账，切模式时无人清 vaioRetryPending——设计注释
本意「直到成功或停桥（含模式切走）」，实际够不着。运行时复现
需要真机驱动缺失 + 模式切换序列，CI/开发机批处理不可复现，
故钉修复结构。

契约：
1. stopOtherBridges 在 keep != 'vaio' 时必须清除 VAIO 待重试
   登记（直接清 vaioRetryPending 或调用清登记的函数），且不得
   被 activeId 的早退挡住（原函数 cur==null 即 return）。
2. 泵循环重试触发点必须有第二道防线：windowsCapture 在跑或
   已有其它桥 active 时取消登记而不是触发 startVaioBridge。
3. stopVaioBridge 仍须先清登记再判 active（既有纪律不回退）。
4. startVaioBridge 失败仍登记重试（自愈本意不回退）。
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ISO = ROOT / "app/auradsp_app/lib/engine/audio_isolate.dart"

failures = []


def check(name, ok, detail=""):
    print(("PASS " if ok else "FAIL ") + name + ((" :: " + detail) if (detail and not ok) else ""))
    if not ok:
        failures.append(name)


def func_body(src, signature):
    i = src.find(signature)
    if i < 0:
        return ""
    j = src.find("{", i)
    if j < 0:
        return ""
    depth = 0
    for k in range(j, len(src)):
        if src[k] == "{":
            depth += 1
        elif src[k] == "}":
            depth -= 1
            if depth == 0:
                return src[j:k + 1]
    return ""


def main():
    src = ISO.read_text(encoding="utf-8")

    # 1. stopOtherBridges 清登记且不被早退挡住
    body = func_body(src, "void stopOtherBridges(String keep)")
    check("stopOtherBridges exists", bool(body))
    if body:
        clears = ("vaioRetryPending = false" in body) or ("cancelVaioRetry" in body)
        check("stopOtherBridges clears VAIO retry when leaving VAIO mode",
              clears and "vaio" in body)
        early = body.find("if (cur == null || cur == keep) return;")
        clear_at = body.find("vaioRetryPending = false")
        if clear_at < 0:
            clear_at = body.find("cancelVaioRetry")
        check("retry clear is not behind the activeId early return",
              clear_at >= 0 and (early < 0 or clear_at < early),
              f"clear_at={clear_at} early={early}")

    # 2. 泵循环触发点第二道防线（只看 if 块本体，不许借下方桥段的词）
    fire = src.find("vaioRetryPending &&")
    check("pump-loop retry fire site exists", fire >= 0)
    if fire >= 0:
        block = func_body(src[fire:], "vaioRetryPending &&")
        guard = ("windowsCapture.active" in block) or ("bridgeManager.active" in block)
        cancels = ("vaioRetryPending = false" in block)
        calls = ("startVaioBridge(" in block)
        check("fire site refuses to fire while another pipeline is active",
              guard and cancels and calls,
              f"guard={guard} cancels={cancels} calls={calls}")

    # 3. stopVaioBridge 先清登记
    body3 = func_body(src, "void stopVaioBridge()")
    check("stopVaioBridge exists", bool(body3))
    if body3:
        c = body3.find("vaioRetryPending = false")
        a = body3.find("isActive('vaio')")
        check("stopVaioBridge clears retry before the isActive early return",
              c >= 0 and a >= 0 and c < a)

    # 4. 失败仍登记重试（startVaioBridge 带命名参数表，func_body
    # 会停在参数表括号上，故按定义偏移后的窗口判读；返回类型已改为
    # Future<void>，按异步/同步定义都匹配，避免签名演进再次误判）
    m4 = re.search(r"\b(?:Future<void>|void)\s+startVaioBridge\s*\(", src)
    d4 = m4.start() if m4 else -1
    check("startVaioBridge exists", d4 >= 0)
    if d4 >= 0:
        window4 = src[d4:d4 + 6000]
        check("start failure still arms the self-heal retry",
              "vaioRetryPending = true" in window4)

    print()
    if failures:
        print(f"FAILED {len(failures)} checks: {failures}")
        return 1
    print("ALL PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
