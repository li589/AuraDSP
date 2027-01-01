# -*- coding: utf-8 -*-
"""Android 效果库（libauradsp_effect.so）HAL 契约门禁（2026-12-05，审查 P0）。

钉住 docs/20-执行/五域审查复核与修复计划-2026-12-05.md 的 T1/T2/T3：

  A. 源码契约（任意平台，不依赖 NDK / adb）
     A1 setParameter 显式接住 Parameter::specific 与 offload / sinkMetadata /
        sourceMetadata，default 分支不再对非活动 tag 取 specific
        （原先落进 __assert2，直接中止 hal_audio_default）；
     A2 任何路径都不再从输出 FMQ 读取（本进程是它的生产者）；
     A3 工作缓冲容量与单次读取量只由 registrar/DataPlaneLimits.h 决定；
     A4 引擎包装只走带期望几何的 auradsp_process_geometry，open()/reset() 都
        重新钉死打开宽度；
     A5 channels.count / channels.mode 不经 named 参数面放行；
     A6 open() 持锁时不再调用 close()（自锁），几何只接受 2/4/6/8；
     A7 AidlEffectBase::open 先让引擎校验配置再分配资源，引擎打开后的三个
        失败出口统一回收（此前失败后不关引擎、不清 FMQ / EventFlag）。
     A8 锁模型（审查 T5）：mState 是原子量；工作线程的引擎处理与状态回写不在
        控制面 mMutex 内，引擎处理在数据面 mDataMutex 的块内；RESET 的引擎重建
        持 mDataMutex 且不持 mMutex；参数面转发引擎的调用在 mMutex 外；close()
        不持 mMutex join，join 先于资源回收（2026-10-08 回归面）。
     A11 P1（docs/20-执行/Android-HAL多声道与多采样率计划书-2026-12-06.md
        §4.2/§4.6/§4.8）：open 全面 fail-open（只有"数据面物理不可解释"才硬拒）、
        PASS_THROUGH 会话不调引擎、模式重钉在块锁内且不 self-call close/open、
        channels.mode/count 在 HAL 侧拦截、session.state 定长遥测。
     A12 P2（同文档 §4.4/§4.8）：setParameter(common) 换率只做"旁通 + 排队"，
        绝不在 binder 线程上 create/destroy；数据面每块读 mBypass 并整块原样回写；
        重建线程按需创建、只在 close/open 生命周期内 join、引擎调用只包在
        mDataMutex 的临界段里；失败保持旁通 + 60 s 退避；session.state 的
        rebuilding 可达且 replay_failed 真实接线；引擎侧 reconfigure 存在且
        reset() 是它的薄封装。
  B. 主机夹具（有 C++ 编译器时；缺失则内部 SKIP）：直接编译
     DataPlaneLimits.h + GeometryIntent.h，断言容量/分块/1ch 直通与几何参数规则。
  C. 反向自检：把修复前的源码形态喂给同一组检查，必须逐条报出。

本门禁只做静态契约与纯计算夹具。活体行为分两层另设：引擎语义见
smoke_geometry_pin.py，包装层（真实 AuradspEngine.cpp 接真实引擎产物）见
smoke_android_hal_engine_host.py。

用法：python test/smoke/smoke_android_hal_contract.py（退出码 0 = 全绿）
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HAL = os.path.join(ROOT, "core", "android", "hal")
EFFECT_BASE = os.path.join(HAL, "src", "AidlEffectBase.cpp")
EFFECT_BASE_H = os.path.join(HAL, "include", "registrar", "AidlEffectBase.h")
ENGINE = os.path.join(HAL, "effect", "AuradspEngine.cpp")
ENGINE_H = os.path.join(HAL, "include", "registrar", "Engine.h")
LIMITS_H = os.path.join(HAL, "include", "registrar", "DataPlaneLimits.h")
GEOMETRY_H = os.path.join(HAL, "include", "registrar", "GeometryIntent.h")
STUB_IMPL = os.path.join(ROOT, "core", "android", "stubs", "stub_impl.cpp")
EFFECT_CMAKE = os.path.join(HAL, "effect", "CMakeLists.txt")

FAIL = []

# 违反项代码 → 人读说明。顺序即输出顺序。
VIOLATION_TEXT = {
    "A1.no_specific_case": "setParameter 缺 case Parameter::specific",
    "A1.ignored_tag": "setParameter 未显式接住 offload/sinkMetadata/sourceMetadata",
    "A1.default_gets_specific": "setParameter default 分支对非活动 tag 取 specific（__assert2 中止进程）",
    "A1.specific_not_forwarded": "setParameter 不再把 specific 转给 setParameterSpecific",
    "A2.output_mq_read": "从输出 FMQ 读取（本进程是它的生产者，框架等待的产出会被丢弃）",
    "A3.sizing_not_single_sourced": "工作缓冲容量未经 DataPlaneLimits.h 规则计算",
    "A3.chunk_not_single_sourced": "单次读取量未经 DataPlaneLimits.h 规则计算",
    "A3.unbounded_input_read": "输入 FMQ 仍按 availableToRead() 整量读进工作缓冲",
    "A4.plain_process": "引擎包装仍调用无期望几何的 auradsp_process",
    "A4.no_geometry_request": "open/reset 未请求并钉死引擎几何",
    "A4.process_not_pinned": "process 未走带期望几何的 auradsp_process_geometry",
    "A5.named_geometry_not_rejected": "channels.count/channels.mode 仍可经 named 参数面改写引擎几何",
    "A6.open_calls_close": "open() 持锁调用 close()（非递归锁自锁）",
    "A6.open_channel_range": "open() 未把几何限制在 2/4/6/8",
    "A7.open_failure_cleanup": "AidlEffectBase::open 在引擎打开后的失败路径未回收资源，或引擎未先于资源打开",
    "A8.state_atomic": "mState 不是 std::atomic<State>（控制面写、工作线程无锁读）",
    "A8.worker_lock_spans_process": "processOnce 持 mMutex 期间调用引擎处理（慢参数调用会卡住音频）",
    "A8.worker_lock_spans_status_write": "processOnce 持 mMutex 期间写状态队列（最长 50ms，卡住全部 binder 调用）",
    "A8.process_outside_data_mutex": "引擎处理不在 mDataMutex 的「读-处理-写」块内（与 RESET 的引擎重建失去互斥）",
    "A8.reset_not_data_excluded": "command(RESET) 的引擎重建不在 mDataMutex 内，或仍持 mMutex",
    "A8.param_forward_under_control_mutex": "setParameter/getParameter 持 mMutex 转发引擎调用",
    "A8.close_join_order": "close() 持 mMutex 时 join 工作线程，或 join 之前就回收资源（2026-10-08 死锁回归面）",
    "A9.size_zero_guard": "ashmem_create_region 未提前拒绝 size==0（pwrite 偏移 size-1 回绕）",
    "A9.file_fallback_guarded": "效果库构建仍可能回退到普通文件后备（框架 libfmq 会静默成 invalid efGroup）",
    "A9.cmake_define": "effect/CMakeLists.txt 未给正式效果库定义 AURADSP_EFFECT_LIB",
    "A10.width_not_single_sourced": "数据面宽度仍每块从 mCommon 现算，或 setParameter(common) 未告警宽度不符",
}

# A11（P1）：顺序即输出顺序。
A11_TEXT = {
    "A11.open_not_fail_open": "open() 仍按几何/采样率拒绝会话（计划书 §4.2：只有非 float32、帧数越界、异宽才硬拒）",
    "A11.engine_reject_not_fail_open": "引擎 open 失败后不降级直通（回收 MQ / 直接把 open 打成错误）",
    "A11.asym_width_not_rejected": "open() 不再硬拒输入/输出异宽（无法安全直通的唯一物理场景）",
    "A11.frame_count_not_rejected": "open() 不再硬拒 frameCount≤0 或 >16384",
    "A11.passthrough_not_in_data_plane": "processOnce 的 PASS_THROUGH 会话仍调用引擎（或未把直通身份取进块内）",
    "A11.mode_switch_not_block_locked": "channels.mode 重钉不在 mDataMutex 块内（或未走 setGeometryMode）",
    "A11.geometry_param_self_reopen": "几何参数路径 self-call 引擎 close()/open()（计划书 §6.2 硬约束）",
    "A11.geometry_param_not_intercepted": "几何命名参数未在 HAL 侧拦截，直接转发给引擎参数面",
    "A11.session_state_unserved": "getNamedParam(\"session.state\") 未由 HAL 侧回答",
    "A11.session_state_capacity_guard": "session.state 未按 sizeof 校验调用方容量（会写出半截 ABI）",
    "A11.session_state_layout_unpinned": "Engine.h 未定义 SessionStateFrame 定长结构或缺少尺寸 static_assert",
    "A11.engine_setmode_missing": "AuradspEngine 未提供 setMode（几何代重钉，不重建）",
}

# A12（P2）：顺序即输出顺序。
A12_TEXT = {
    "A12.rate_change_no_rebuild": "setParameter(common) 换率既不置旁通也不排重建（会继续用旧率实例处理新率样本＝变调）",
    "A12.setparam_rebuilds_inline": "setParameter 在 binder 线程上直接调引擎 reconfigure/open/close（慢调用会卡死 audioserver）",
    "A12.bypass_not_in_data_plane": "processOnce 未在块内读 mBypass（旁通窗口仍把样本交给引擎）",
    "A12.rebuild_thread_lifecycle": "重建线程不是「按需创建 + close 前 join」或 join 在 mMutex 内/资源回收之后",
    "A12.reconfigure_not_block_locked": "重建线程调引擎 reconfigure 不在 mDataMutex 临界段内（与 process 失去互斥）",
    "A12.open_no_double_session_guard": "open() 未检查残留的重建线程（close/open 竞态会双开）",
    "A12.engine_reconfigure_missing": "AuradspEngine 未提供 reconfigure（换率重建）或 reset() 未委托给它",
    "A12.rebuilding_unreachable": "session.state 的 rebuilding 不可达 / replay_failed 仍写死 0",
    "A12.backoff_missing": "重建失败没有 60 s 退避记录（会反复重建、反复断音）",
    "A12.replay_failed_not_degraded": "重放部分失败仍报 processing（AND-17 要求 degraded(replay_failed)）",
}


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return f.read()


def function_body(text, signature):
    """返回以 signature 起始的函数定义（签名行到配对的右花括号）；找不到返回 None。
    先 blank 注释（TST1-21）：注释里的花括号/调用不得截断函数体或冒充实现。"""
    text = blank_comments(text)
    start = text.find(signature)
    if start < 0:
        return None
    brace = text.find("{", start)
    if brace < 0:
        return None
    depth = 0
    for i in range(brace, len(text)):
        ch = text[i]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return text[start:i + 1]
    return None


def impl_body(text, impl_signature, signature):
    """AND-12 异常屏障后 binder 入口是薄包装（open→openImpl 等），
    契约不变量住在 Impl 体内：优先取 Impl，缺失时回退旧名
    （反向自检的修复前夹具只有旧名形态）。"""
    body = function_body(text, impl_signature)
    return body if body is not None else function_body(text, signature)


def blank_comments(text):
    """把 // 与 /* */ 注释替换成等长空白：下标不变，注释里的括弧与调用不再干扰
    花括号配对与调用点检索。字符串字面量原样跳过。"""
    out = list(text)
    i, n = 0, len(text)
    while i < n:
        ch = text[i]
        if ch == '"' or ch == "'":
            quote = ch
            i += 1
            while i < n and text[i] != quote:
                i += 2 if text[i] == "\\" else 1
            i += 1
        elif text.startswith("//", i):
            while i < n and text[i] != "\n":
                out[i] = " "
                i += 1
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            end = n if end < 0 else end + 2
            for k in range(i, end):
                if out[k] != "\n":
                    out[k] = " "
            i = end
        else:
            i += 1
    return "".join(out)


def lock_scopes(body, mutex_name):
    """body 内每一段持有 mutex_name 的区间 [起点, 终点)：从 lock_guard /
    unique_lock 语句起，到它所在花括号块的右括号（在函数体直接加锁则到函数末尾）。
    模板参数可省略（CTAD：std::lock_guard lg(mMutex);）。"""
    scopes = []
    pattern = (r"(?:lock_guard|unique_lock|scoped_lock)(?:\s*<[^>]*>)?\s+\w+\s*\(\s*%s\s*\)"
               % re.escape(mutex_name))
    for m in re.finditer(pattern, body):
        depth, opener, i = 0, -1, m.start() - 1
        while i >= 0:
            if body[i] == "}":
                depth += 1
            elif body[i] == "{":
                if depth == 0:
                    opener = i
                    break
                depth -= 1
            i -= 1
        if opener < 0:
            scopes.append((m.start(), len(body)))
            continue
        depth, end = 0, len(body)
        for j in range(opener, len(body)):
            if body[j] == "{":
                depth += 1
            elif body[j] == "}":
                depth -= 1
                if depth == 0:
                    end = j
                    break
        scopes.append((m.start(), end))
    return scopes


def held(at, scopes):
    return any(start <= at < end for start, end in scopes)


def a9_violations(stub_impl, effect_cmake):
    """T10：stub 的 FMQ 后备必须失败关闭。"""
    v = []
    if not re.search(r"if\s*\(\s*size\s*==\s*0\s*\)\s*\{", stub_impl):
        v.append("A9.size_zero_guard")
    call_idx = stub_impl.find("file_backed_region(n, size);")
    guard_open = stub_impl.rfind("#ifndef AURADSP_EFFECT_LIB", 0, call_idx) if call_idx >= 0 else -1
    guard_close = stub_impl.find("#endif", call_idx) if call_idx >= 0 else -1
    if call_idx < 0 or guard_open < 0 or guard_close < 0:
        v.append("A9.file_fallback_guarded")
    if "AURADSP_EFFECT_LIB=1" not in effect_cmake:
        v.append("A9.cmake_define")
    return v


def a10_violations(effect_base_cpp, effect_base_h):
    """T7 第二子项：数据面宽度以 open() 捕获的 mChannels 为单源。"""
    v = []
    process = function_body(effect_base_cpp, "void AidlEffectBase::processOnce()") or ""
    if "mChannels" not in process:
        v.append("A10.width_not_single_sourced")
    if "mChannels" not in effect_base_h:
        v.append("A10.width_not_single_sourced")
    set_param = impl_body(effect_base_cpp,
                          "AidlEffectBase::setParameterImpl(const Parameter& in_param)",
                          "AidlEffectBase::setParameter(const Parameter& in_param)") or ""
    if not re.search(r"channelsNow\s*!=\s*mChannels", set_param):
        v.append("A10.width_not_single_sourced")
    return v


def a11_violations(effect_base_cpp, engine_cpp, engine_h):
    """P1（2026-12-06 计划书 §4.2/§4.6/§4.8）：open fail-open、直通数据面、
    模式重钉、session.state 遥测。"""
    v = []
    base_open = blank_comments(
        impl_body(effect_base_cpp, "::ndk::ScopedAStatus AidlEffectBase::openImpl(",
                  "::ndk::ScopedAStatus AidlEffectBase::open(") or "")
    # 1) 1/3/5/7ch、越界率、引擎失败都必须是"挂上但直通"，不再是 open 的拒绝理由。
    if ("mPassThrough = true" not in base_open or
            not all(tok in base_open for tok in ("kUnsupportedWidth", "kRateOutOfRange",
                                                 "kEngineReject"))):
        v.append("A11.open_not_fail_open")
    # 2) 引擎 open 失败到 MQ 分配之间不得出现拒绝出口，且必须记 degraded。
    engine_open = base_open.find("mEngine->open(")
    mq_alloc = base_open.find("make_shared<StatusMQ>")
    end = mq_alloc if (engine_open >= 0 and mq_alloc > engine_open) else len(base_open)
    between = base_open[engine_open:end] if engine_open >= 0 else ""
    if (engine_open < 0 or "kDegraded" not in between or
            "fromExceptionCode" in between or "releaseResourcesLocked" in between):
        v.append("A11.engine_reject_not_fail_open")
    # 3) 保留硬拒的只有物理不可解释的两类（这里是异宽；帧数上限见下一项）。
    if "inCh != outCh" not in base_open:
        v.append("A11.asym_width_not_rejected")
    if "kDataPlaneMaxFrames" not in base_open:
        v.append("A11.frame_count_not_rejected")

    # 4) 直通会话的数据面：块内不调引擎，状态回写照常。
    process = blank_comments(
        function_body(effect_base_cpp, "void AidlEffectBase::processOnce()") or "")
    engine_call = process.find("mEngine->process(")
    # 守卫形态（TST1-21）：engineActive 必须由 !passThrough 派生且
    # process 必须落在 if (engineActive) 块内，守卫文本在场不够。
    guard_ok = bool(re.search(
        r"engineActive\s*=\s*!passThrough\b[^;]*;", process)) and bool(
        re.search(r"if\s*\(\s*engineActive\s*\)\s*\{[^}]*mEngine\s*->\s*process\s*\(",
                  process, re.S))
    if "mPassThrough" not in process or engine_call < 0 or not guard_ok:
        v.append("A11.passthrough_not_in_data_plane")

    # 5) 几何命名参数在 HAL 侧拦截；mode 重钉在块锁内，且绝不 self-call close/open。
    apply_ext = blank_comments(
        function_body(effect_base_cpp, "AidlEffectBase::applyVendorExt(") or "")
    if ("applyGeometryNamedParam(" not in apply_ext or
            "geometryParamKind(" not in apply_ext):
        v.append("A11.geometry_param_not_intercepted")
    apply_geom = blank_comments(
        function_body(effect_base_cpp, "AidlEffectBase::applyGeometryNamedParam(") or "")
    mode_calls = [m.start() for m in re.finditer(r"setGeometryMode\s*\(", apply_geom)]
    if (not mode_calls or
            any(not held(at, lock_scopes(apply_geom, "mDataMutex")) for at in mode_calls)):
        v.append("A11.mode_switch_not_block_locked")
    if re.search(r"mEngine\s*->\s*(?:close|open)\s*\(", apply_geom):
        v.append("A11.geometry_param_self_reopen")

    # 6) session.state：HAL 侧回答 + 容量守卫 + 定长 ABI（结构在 Engine.h）。
    read_ext = function_body(effect_base_cpp, "AidlEffectBase::readVendorExt(") or ""
    if "kSessionStateParam" not in read_ext or "SessionStateFrame" not in read_ext:
        v.append("A11.session_state_unserved")
    if "sizeof(SessionStateFrame)" not in read_ext:
        v.append("A11.session_state_capacity_guard")
    if ("struct SessionStateFrame" not in engine_h or
            "static_assert(sizeof(SessionStateFrame)" not in engine_h):
        v.append("A11.session_state_layout_unpinned")

    # 7) 引擎侧的模式重钉入口：只发布几何代号，不重建。
    set_mode = function_body(engine_cpp, "bool AuradspEngine::setMode(") or ""
    if not set_mode or "auradsp_request_geometry(" not in set_mode:
        v.append("A11.engine_setmode_missing")

    return v


def a12_violations(effect_base_cpp, effect_base_h, engine_cpp, engine_h):
    """P2（2026-12-06 计划书 §4.4/§4.8）：换率只做"旁通 + 后台重建"。
    红线：① binder 线程绝不做 create/destroy；② 检测到换率的那一块起输出必须是
    原声直通；③ 重建失败保持旁通、绝不回旧率引擎；④ 重建线程只在 open/close 的
    生命周期内存在；⑤ 慢调用只包在 mDataMutex 的临界段里。"""
    v = []
    set_param = blank_comments(
        impl_body(effect_base_cpp,
                  "AidlEffectBase::setParameterImpl(const Parameter& in_param)",
                  "AidlEffectBase::setParameter(const Parameter& in_param)") or "")
    # ① 换率检测必须是"置旁通 + 排队"，不能什么都不做。
    if "mBypass" not in set_param or "requestRebuildLocked(" not in set_param:
        v.append("A12.rate_change_no_rebuild")
    # ② 慢活不在 binder 线程上。
    if re.search(r"mEngine\s*->\s*(?:reconfigure|open|close)\s*\(", set_param):
        v.append("A12.setparam_rebuilds_inline")

    # ③ 数据面每块读旁通标志（relaxed 原子读），为真时不调引擎。
    process = blank_comments(
        function_body(effect_base_cpp, "void AidlEffectBase::processOnce()") or "")
    if not re.search(r"engineActive\s*=[^;]*!\s*mBypass\.load\s*\(", process):
        v.append("A12.bypass_not_in_data_plane")

    # ④ 重建线程的生命周期：按需创建（只在请求路径里 spawn）、close 前 join、
    #    join 不持 mMutex 且在资源回收之前、open 里拒绝残留线程（不双开）。
    request_body = blank_comments(
        function_body(effect_base_cpp, "void AidlEffectBase::requestRebuildLocked(") or "")
    stop_body = blank_comments(
        function_body(effect_base_cpp, "void AidlEffectBase::stopRebuildThread()") or "")
    close_body = blank_comments(
        impl_body(effect_base_cpp, "AidlEffectBase::closeImpl()",
                  "AidlEffectBase::close()") or "")
    open_body = blank_comments(
        impl_body(effect_base_cpp, "::ndk::ScopedAStatus AidlEffectBase::openImpl(",
                  "::ndk::ScopedAStatus AidlEffectBase::open(") or "")
    join_at = stop_body.find("mRebuildThread.join()")
    stop_at = close_body.find("stopRebuildThread(")
    release_at = close_body.find("releaseResourcesLocked(")
    if ("mRebuildThread = std::thread" not in request_body or join_at < 0 or
            stop_at < 0 or release_at < 0 or stop_at > release_at or
            held(join_at, lock_scopes(stop_body, "mMutex"))):
        v.append("A12.rebuild_thread_lifecycle")
    if "mRebuildThread.joinable()" not in open_body:
        v.append("A12.open_no_double_session_guard")

    # ⑤ 重建线程的引擎调用只在 mDataMutex 临界段内（与「读-处理-写」块互斥）。
    loop_body = blank_comments(
        function_body(effect_base_cpp, "void AidlEffectBase::rebuildLoop()") or "")
    reconfigure_calls = [m.start() for m in re.finditer(r"mEngine\s*->\s*reconfigure\s*\(",
                                                        loop_body)]
    if (not reconfigure_calls or
            any(not held(at, lock_scopes(loop_body, "mDataMutex")) for at in reconfigure_calls)):
        v.append("A12.reconfigure_not_block_locked")

    # ⑥ 引擎侧重入口：reconfigure 真的重建并重钉 + 重放；reset 委托给它。
    engine_reconf = function_body(engine_cpp, "bool AuradspEngine::reconfigureLocked(") or ""
    engine_reset = function_body(engine_cpp, "void AuradspEngine::reset()") or ""
    if (not engine_reconf or "auradsp_create(" not in engine_reconf or
            "pinGeometryLocked(" not in engine_reconf or
            "replayParamsLocked(" not in engine_reconf or
            "reconfigureLocked(mRate)" not in engine_reset):
        v.append("A12.engine_reconfigure_missing")

    # ⑦ 遥测：rebuilding 可达、replay_failed 真实接线（不是写死 0）。
    fill = function_body(effect_base_cpp, "AidlEffectBase::fillSessionStateLocked(") or ""
    if ("kRebuilding" not in effect_base_cpp or "out->replayFailed = mReplayFailed" not in fill):
        v.append("A12.rebuilding_unreachable")

    # ⑦b AND-17：重放部分失败必须发布 degraded(replay_failed)，不能报 processing。
    if ("kReplayFailed" not in effect_base_cpp or
            "mSessionReason = SessionReasonCode::kReplayFailed" not in effect_base_cpp):
        v.append("A12.replay_failed_not_degraded")

    # ⑧ 失败退避：请求路径与重建线程都用同一份 60 s 退避记录。
    # 退避字面值钉死 60s（TST1-49）：只查 token 时改 1/3600 照绿。
    backoff_code = blank_comments(effect_base_cpp)
    if not ("mRateFailUntil" in set_param and "mRateFailUntil" in loop_body
            and re.search(r"#define\s+AURADSP_RATE_REBUILD_BACKOFF_SECONDS\s+60\b",
                          backoff_code)
            and re.search(r"kRateRebuildBackoff\s*=\s*std::chrono::seconds\s*\(\s*"
                          r"AURADSP_RATE_REBUILD_BACKOFF_SECONDS\s*\)", backoff_code)
            and re.search(r"mRateFailUntil\s*=\s*std::chrono::steady_clock::now\(\)"
                          r"\s*\+\s*kRateRebuildBackoff", backoff_code)):
        v.append("A12.backoff_missing")

    return v


def violations(effect_base_cpp, engine_cpp, limits_h, effect_base_h=""):
    """源码契约的纯函数形式：返回违反项代码列表（空 = 通过）。供反向自检复用。"""
    v = []

    set_param = impl_body(effect_base_cpp,
                          "AidlEffectBase::setParameterImpl(const Parameter& in_param)",
                          "AidlEffectBase::setParameter(const Parameter& in_param)") or ""
    if not re.search(r"case\s+Parameter::specific\s*:", set_param):
        v.append("A1.no_specific_case")
    if not all(re.search(r"case\s+Parameter::%s\s*:" % tag, set_param)
               for tag in ("offload", "sinkMetadata", "sourceMetadata")):
        v.append("A1.ignored_tag")
    tail = re.search(r"default\s*:(.*)$", set_param, re.S)
    if tail and "get<Parameter::specific>" in tail.group(1):
        v.append("A1.default_gets_specific")
    if "setParameterSpecific(in_param.get<Parameter::specific>())" not in set_param:
        v.append("A1.specific_not_forwarded")

    if re.search(r"mOutputMQ\s*->\s*read\s*\(", effect_base_cpp):
        v.append("A2.output_mq_read")

    # A3 形态断言（TST1-21）：返回值必须被用——裸调用丢弃结果不算单源。
    base_code = blank_comments(effect_base_cpp)
    if not re.search(r"if\s*\(\s*!\s*dataPlaneWorkFloats\s*\(", base_code) or (
            limits_h and "dataPlaneWorkFloats(" not in blank_comments(limits_h)):
        v.append("A3.sizing_not_single_sourced")
    if not re.search(r"=\s*dataPlaneChunkFloats\s*\(", base_code) or (
            limits_h and "dataPlaneChunkFloats(" not in blank_comments(limits_h)):
        v.append("A3.chunk_not_single_sourced")
    if re.search(r"mInputMQ\s*->\s*read\s*\(\s*mWorkBuffer\.data\(\)\s*,\s*"
                 r"mInputMQ\s*->\s*availableToRead\s*\(\s*\)\s*\)", effect_base_cpp):
        v.append("A3.unbounded_input_read")

    if re.search(r"\bauradsp_process\s*\(", engine_cpp):
        v.append("A4.plain_process")
    if "auradsp_request_geometry(" not in engine_cpp:
        v.append("A4.no_geometry_request")
    process_body = function_body(engine_cpp, "void AuradspEngine::process(") or ""
    # 换率重建（P2）之后 reset() 是 reconfigure(mRate) 的薄封装，重钉发生在
    # reconfigureLocked 里——所以"重新钉几何"的判据跟着下沉一层。
    reconfigure_body = function_body(engine_cpp, "bool AuradspEngine::reconfigureLocked(") or ""

    def repins(signature):
        body = function_body(engine_cpp, signature) or ""
        if "pinGeometryLocked(" in body:
            return True
        return "reconfigureLocked(" in body and "pinGeometryLocked(" in reconfigure_body

    pinned_everywhere = all(
        repins(sig)
        for sig in ("bool AuradspEngine::open(", "void AuradspEngine::reset()"))
    if ("auradsp_process_geometry(" not in process_body or
            "mPinned" not in process_body or not pinned_everywhere):
        v.append("A4.process_not_pinned")

    set_named = function_body(engine_cpp, "bool AuradspEngine::setNamedParam(") or ""
    pinned_def = function_body(engine_cpp, "bool isPinnedGeometryId(") or ""
    if (not re.search(r"if\s*\(\s*isPinnedGeometryId\s*\(\s*id\s*\)\s*\)\s*\{[^}]*return\s+false\s*;",
                      set_named, re.S)
            or not all(re.search(r'strcmp\s*\(\s*id\s*,\s*"%s"\s*\)\s*==\s*0' % pid,
                                 pinned_def)
                       for pid in ("channels.count", "channels.mode"))):
        v.append("A5.named_geometry_not_rejected")

    open_body = function_body(engine_cpp, "bool AuradspEngine::open(") or ""
    if re.search(r"(?<![A-Za-z_])close\s*\(\s*\)\s*;", open_body):
        v.append("A6.open_calls_close")
    if not all(tok in open_body for tok in ("channels != 2", "channels != 4",
                                            "channels != 6", "channels != 8")):
        v.append("A6.open_channel_range")

    # A7：AidlEffectBase::open 在引擎打开之后的三个失败出口（FMQ 无效、EventFlag
    # 创建失败、初始 specific 被拒）都必须回收资源；引擎打开挪到分配之前。
    base_open = impl_body(effect_base_cpp, "::ndk::ScopedAStatus AidlEffectBase::openImpl(",
                          "::ndk::ScopedAStatus AidlEffectBase::open(") or ""
    engine_open_at = base_open.find("mEngine->open(")
    first_alloc_at = base_open.find("make_shared<StatusMQ>")
    cleanups = [m.start() for m in re.finditer(r"releaseResourcesLocked\s*\(\s*\)\s*;",
                                               base_open)]
    # 每处回收须在失败分支内（前有 if 条件）且紧随 return 出口，
    # 数次数不核对出口曾可被无条件回收凑数（TST1-21）。
    def _cleanup_ok(at):
        before = base_open[max(0, at - 400):at]
        after = base_open[at:at + 160]
        return "if" in before and "return" in after
    if (len(cleanups) < 3 or not all(_cleanup_ok(at) for at in cleanups[:3])
            or engine_open_at < 0 or first_alloc_at < 0
            or engine_open_at > first_alloc_at):
        v.append("A7.open_failure_cleanup")

    # A8：锁模型（审查 T5）。控制面 mMutex 与数据面 mDataMutex 分工：
    #   - 工作线程的音频路径（引擎处理、状态回写）不得在 mMutex 内；
    #   - 引擎处理必须在 mDataMutex 的块内，RESET 的引擎重建同样且不持 mMutex；
    #   - 参数面转发引擎的调用在 mMutex 外；
    #   - close() 不持 mMutex join，且 join 先于资源回收（2026-10-08 回归面）。
    if not re.search(r"std::atomic\s*<\s*State\s*>\s+mState", effect_base_h):
        v.append("A8.state_atomic")
    process_once = blank_comments(
        function_body(effect_base_cpp, "void AidlEffectBase::processOnce()") or "")
    control_in_worker = lock_scopes(process_once, "mMutex")
    data_in_worker = lock_scopes(process_once, "mDataMutex")
    process_calls = [m.start() for m in re.finditer(r"mEngine\s*->\s*process\s*\(", process_once)]
    if not process_calls or any(held(at, control_in_worker) for at in process_calls):
        v.append("A8.worker_lock_spans_process")
    status_writes = [m.start() for m in re.finditer(r"->\s*writeBlocking\s*\(", process_once)]
    if not status_writes or any(held(at, control_in_worker) for at in status_writes):
        v.append("A8.worker_lock_spans_status_write")
    if not process_calls or any(not held(at, data_in_worker) for at in process_calls):
        v.append("A8.process_outside_data_mutex")
    command_body = blank_comments(
        impl_body(effect_base_cpp, "AidlEffectBase::commandImpl(CommandId in_commandId)",
                  "AidlEffectBase::command(CommandId in_commandId)") or "")
    resets = [m.start() for m in re.finditer(r"mEngine\s*->\s*reset\s*\(", command_body)]
    if (not resets or any(not held(at, lock_scopes(command_body, "mDataMutex"))
                          for at in resets)
            or any(held(at, lock_scopes(command_body, "mMutex")) for at in resets)):
        v.append("A8.reset_not_data_excluded")
    for impl_sig, signature, forward in (
            ("AidlEffectBase::setParameterImpl(const Parameter& in_param)",
             "AidlEffectBase::setParameter(const Parameter& in_param)", r"setParameterSpecific\s*\("),
            ("AidlEffectBase::getParameterImpl(const Parameter::Id& in_paramId",
             "AidlEffectBase::getParameter(const Parameter::Id& in_paramId", r"getParameterSpecific\s*\(")):
        body = blank_comments(impl_body(effect_base_cpp, impl_sig, signature) or "")
        calls = [m.start() for m in re.finditer(forward, body)]
        if not calls or any(held(at, lock_scopes(body, "mMutex")) for at in calls):
            v.append("A8.param_forward_under_control_mutex")
    close_body = blank_comments(
        impl_body(effect_base_cpp, "AidlEffectBase::closeImpl()",
                  "AidlEffectBase::close()") or "")
    joins = [m.start() for m in re.finditer(r"mThread\s*\.\s*join\s*\(", close_body)]
    releases = [m.start() for m in re.finditer(r"releaseResourcesLocked\s*\(|deleteEventFlag\s*\(", close_body)]
    if (not joins or any(held(at, lock_scopes(close_body, "mMutex")) for at in joins)
            or any(rel < max(joins) for rel in releases)):
        v.append("A8.close_join_order")

    # 去重并保持声明顺序
    seen = set(v)
    return [code for code in VIOLATION_TEXT if code in seen]


def source_contract():
    for path in (EFFECT_BASE, EFFECT_BASE_H, ENGINE, ENGINE_H, LIMITS_H, GEOMETRY_H, STUB_IMPL,
                 EFFECT_CMAKE):
        check("源码存在 %s" % os.path.relpath(path, ROOT).replace(os.sep, "/"),
              os.path.isfile(path), path)
    if FAIL:
        return
    found = violations(read(EFFECT_BASE), read(ENGINE), read(LIMITS_H), read(EFFECT_BASE_H))
    found += a9_violations(read(STUB_IMPL), read(EFFECT_CMAKE))
    found += a10_violations(read(EFFECT_BASE), read(EFFECT_BASE_H))
    for code in VIOLATION_TEXT:
        check("HAL 源码契约 %s" % code, code not in found,
              VIOLATION_TEXT[code])
    found11 = a11_violations(read(EFFECT_BASE), read(ENGINE), read(ENGINE_H))
    for code in A11_TEXT:
        check("HAL 源码契约 %s" % code, code not in found11, A11_TEXT[code])
    found12 = a12_violations(read(EFFECT_BASE), read(EFFECT_BASE_H), read(ENGINE), read(ENGINE_H))
    for code in A12_TEXT:
        check("HAL 源码契约 %s" % code, code not in found12, A12_TEXT[code])


# T10 修复前的 stub 形态（244ae184：无 size 守卫、文件后备无宏守卫）与 CMake。
PRE_FIX_STUB = r'''
int ashmem_create_region(const char* name, size_t size) {
    const char* n = name ? name : "spike_ashmem";
    int fd = memfd_create(n, MFD_CLOEXEC);
    char zero = 0;
    pwrite(fd, &zero, 1, static_cast<off_t>(size - 1));
    fd = file_backed_region(n, size);
    if (fd >= 0) return fd;
    return -1;
}
'''
PRE_FIX_CMAKE = r'''
add_library(auradsp_effect SHARED ${AIDL_GEN_SOURCES})
'''

# 修复前的源码形态（节选自 244ae184，去掉与本检查无关的行）。
PRE_FIX_EFFECT_BASE = r'''
::ndk::ScopedAStatus AidlEffectBase::setParameter(const Parameter& in_param) {
    std::lock_guard lg(mMutex);
    switch (in_param.getTag()) {
        case Parameter::deviceDescription:
            break;  // accepted, ignored
        default:
            return setParameterSpecific(in_param.get<Parameter::specific>());
    }
    return ::ndk::ScopedAStatus::ok();
}
::ndk::ScopedAStatus AidlEffectBase::command(CommandId in_commandId) {
        case CommandId::RESET:
            if (mState != State::INIT) {
                mEngine->reset();
                if (mInputMQ) mInputMQ->read(mWorkBuffer.data(), mInputMQ->availableToRead());
                if (mOutputMQ) mOutputMQ->read(mWorkBuffer.data(), mOutputMQ->availableToRead());
            }
}
void AidlEffectBase::open(const Parameter::Common& common) {
    mStatusMQ = std::make_shared<StatusMQ>(1, true);
    if (!mEngine->open(48000, 2, 1024)) return ::ndk::ScopedAStatus::ok();
    mWorkBuffer.resize(std::max(inFloats, outFloats));
}
::ndk::ScopedAStatus AidlEffectBase::getParameter(const Parameter::Id& in_paramId,
                                                  Parameter* _aidl_return) {
    std::lock_guard lg(mMutex);
    auto st = getParameterSpecific(in_paramId, &specific);
}
void AidlEffectBase::processOnce() {
    uint32_t efState = 0;
    if (!mEfGroup || ::android::OK != mEfGroup->wait(kEventFlagDataMqNotEmpty, &efState,
                                                     kEfWaitTimeoutNs, true)) {
        return;
    }
    std::lock_guard lg(mMutex);
    if (mState != State::PROCESSING && mState != State::DRAINING) return;
    while (mState == State::PROCESSING || mState == State::DRAINING) {
        if (!mInputMQ->read(mWorkBuffer.data(), chunk)) break;
        mEngine->process(mWorkBuffer.data(), mWorkBuffer.data(), chunk / safeCh, safeCh);
        if (!mOutputMQ->write(mWorkBuffer.data(), chunk)) break;
    }
    /* Bounded: must never hold mMutex forever. */
    mStatusMQ->writeBlocking(&status, 1, kStatusWriteTimeoutNs);
}
::ndk::ScopedAStatus AidlEffectBase::close() {
    {
        std::lock_guard lg(mMutex);
        if (mState == State::INIT) {
            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_STATE);
        }
        mState = State::INIT;
    }
    if (mEfGroup) mEfGroup->wake(kEventFlagDataMqNotEmpty);
    if (mThread.joinable()) mThread.join();
    std::lock_guard lg(mMutex);
    if (mEfGroup) {
        EventFlag::deleteEventFlag(&mEfGroup);
        mEfGroup = nullptr;
    }
    return ::ndk::ScopedAStatus::ok();
}
'''
# 修复前的成员声明（244ae184 的 AidlEffectBase.h）：一把锁、非原子的状态。
PRE_FIX_EFFECT_BASE_H = r'''
    std::mutex mMutex;
    State mState = State::INIT;
'''
PRE_FIX_ENGINE = r'''
bool AuradspEngine::open(int sampleRate, int channels, size_t framesPerBuffer) {
    if (channels < 1 || channels > AURADSP_CH_MAX) {
        return false;
    }
    if (mHandle) close();
    return true;
}
void AuradspEngine::process(const float* in, float* out, size_t frames, int channels) {
    auradsp_process(mHandle, in, out, static_cast<int>(frames));
}
void AuradspEngine::reset() {
    if (fresh) {
        auradsp_destroy(mHandle);
        mHandle = fresh;
    }
}
bool AuradspEngine::setNamedParam(const char* id, const void* value, size_t bytes) {
    return setEngineParam(id, value, static_cast<uint32_t>(bytes));
}
'''
# P1 之前的 HAL 形态（2026-12-06 计划书开工前）：1/3/5/7ch、越界率与引擎失败
# 一律拒绝 open；直通会话不存在；几何参数被引擎参数面挡掉；没有 session.state。
PRE_P1_EFFECT_BASE = r'''
::ndk::ScopedAStatus AidlEffectBase::open(const Parameter::Common& common,
                                          const std::optional<Parameter::Specific>& specific,
                                          OpenEffectReturn* ret) {
    if (!mEngine->open(common.input.base.sampleRate, inCh, inFrames)) {
        ALOGE("%s open: engine rejected config", mName.c_str());
        return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);
    }
}
void AidlEffectBase::processOnce() {
    std::lock_guard data(mDataMutex);
    mEngine->process(mWorkBuffer.data(), mWorkBuffer.data(), 1, 2);
}
::ndk::ScopedAStatus AidlEffectBase::applyGeometryNamedParam(const std::string& name,
                                                             const uint8_t* value,
                                                             size_t bytes) {
    mEngine->close();
    return ::ndk::ScopedAStatus::ok();
}
::ndk::ScopedAStatus AidlEffectBase::applyVendorExt(const VendorExtension& ext) {
    return ::ndk::ScopedAStatus::ok();
}
::ndk::ScopedAStatus AidlEffectBase::readVendorExt(const VendorExtension& ext,
                                                   std::vector<uint8_t>* out) {
    return ::ndk::ScopedAStatus::ok();
}
'''

# P2 之前的形态（P1 收尾时）：setParameter(common) 只更新回读、数据面没有旁通、
# reset() 自己用旧 mRate 重建、session.state 的 replay_failed 写死 0。
PRE_P2_EFFECT_BASE = r'''
::ndk::ScopedAStatus AidlEffectBase::setParameter(const Parameter& in_param) {
    switch (in_param.getTag()) {
        case Parameter::common: {
            std::lock_guard lg(mMutex);
            mCommon = in_param.get<Parameter::common>();
            ALOGI("%s setParameter: common sr=%d", mName.c_str(),
                  mCommon.input.base.sampleRate);
            /* 修复前的"就地重建"形态：慢调用直接在 binder 线程上。 */
            mEngine->reconfigure(mCommon.input.base.sampleRate);
            break;
        }
        case Parameter::specific:
            return setParameterSpecific(in_param.get<Parameter::specific>());
    }
    return ::ndk::ScopedAStatus::ok();
}
void AidlEffectBase::processOnce() {
    {
        std::lock_guard data(mDataMutex);
        mEngine->process(mWorkBuffer.data(), mWorkBuffer.data(), 1, 2);
    }
}
::ndk::ScopedAStatus AidlEffectBase::close() {
    if (mThread.joinable()) mThread.join();
    {
        std::lock_guard lg(mMutex);
        releaseResourcesLocked();
    }
    return ::ndk::ScopedAStatus::ok();
}
void AidlEffectBase::fillSessionStateLocked(SessionStateFrame* out) const {
    out->clampedParamCount = 0;
    out->replayFailed = 0;
}
'''
PRE_P2_ENGINE = r'''
void AuradspEngine::reset() {
    auradsp_handle fresh = auradsp_create(static_cast<float>(mRate), static_cast<int>(mBlock));
    if (!fresh) return;
}
'''

EXPECTED_REVERSE = [    "A1.no_specific_case",
    "A1.ignored_tag",
    "A1.default_gets_specific",
    "A2.output_mq_read",
    "A3.sizing_not_single_sourced",
    "A3.chunk_not_single_sourced",
    "A3.unbounded_input_read",
    "A4.plain_process",
    "A4.no_geometry_request",
    "A4.process_not_pinned",
    "A5.named_geometry_not_rejected",
    "A6.open_calls_close",
    "A6.open_channel_range",
    "A7.open_failure_cleanup",
    # A8.close_join_order 不在其中：244ae184 的 close() 顺序本来就对，它是防回归项。
    "A8.state_atomic",
    "A8.worker_lock_spans_process",
    "A8.worker_lock_spans_status_write",
    "A8.process_outside_data_mutex",
    "A8.reset_not_data_excluded",
    "A8.param_forward_under_control_mutex",
]


FIXED_EFFECT_BASE = (
    '::ndk::ScopedAStatus AidlEffectBase::setParameter(const Parameter& in_param) {\n'
    '        case Parameter::offload:\n'
    '        case Parameter::sinkMetadata:\n'
    '        case Parameter::sourceMetadata:\n'
    '        case Parameter::specific:\n'
    '            return setParameterSpecific(in_param.get<Parameter::specific>());\n'
    '        default:\n'
    '            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);\n'
    '}\n'
    '::ndk::ScopedAStatus AidlEffectBase::open(const Parameter::Common& common) {\n'
    '    if (!mEngine->open(48000, 2, 1024)) return ::ndk::ScopedAStatus::ok();\n'
    '    mStatusMQ = std::make_shared<StatusMQ>(1, true);\n'
    '    if (!mStatusMQ->isValid()) { releaseResourcesLocked(); return st; }\n'
    '    if (!mEfGroup) { releaseResourcesLocked(); return st; }\n'
    '    if (!st.isOk()) { releaseResourcesLocked(); return st; }\n'
    '    size_t workFloats, engineBlockFloats;\n'
    '    if (!dataPlaneWorkFloats(1024, 1024, 2, 2, &workFloats, &engineBlockFloats)) return st;\n'
    '    const size_t chunk = dataPlaneChunkFloats(inAvailNow, outRoomNow, mWorkBuffer.size(), mEngineBlockFloats, 2);\n'
    '}\n'
    # A8：修复后的锁模型形态。
    '::ndk::ScopedAStatus AidlEffectBase::getParameter(const Parameter::Id& in_paramId,\n'
    '                                                  Parameter* _aidl_return) {\n'
    '    {\n'
    '        std::lock_guard lg(mMutex);\n'
    '        _aidl_return->set<Parameter::common>(mCommon);\n'
    '    }\n'
    '    auto st = getParameterSpecific(in_paramId, &specific);\n'
    '    return ::ndk::ScopedAStatus::ok();\n'
    '}\n'
    'void AidlEffectBase::processOnce() {\n'
    '    {\n'
    '        /* 持 mMutex 只为拷贝句柄 {随即释放}。 */\n'
    '        std::lock_guard lg(mMutex);\n'
    '        inputMQ = mInputMQ;\n'
    '        outputMQ = mOutputMQ;\n'
    '        statusMQ = mStatusMQ;\n'
    '    }\n'
    '    while (mState == State::PROCESSING || mState == State::DRAINING) {\n'
    '        std::lock_guard data(mDataMutex);\n'
    '        mEngine->process(mWorkBuffer.data(), mWorkBuffer.data(), chunk / safeCh, 2);\n'
    '        if (!outputMQ->write(mWorkBuffer.data(), chunk)) break;\n'
    '    }\n'
    '    if (!statusMQ->writeBlocking(&status, 1, kStatusWriteTimeoutNs)) return;\n'
    '}\n'
    '::ndk::ScopedAStatus AidlEffectBase::command(CommandId in_commandId) {\n'
    '    case CommandId::RESET: {\n'
    '        std::shared_ptr<DataMQ> inputMQ;\n'
    '        {\n'
    '            std::lock_guard lg(mMutex);\n'
    '            inputMQ = mInputMQ;\n'
    '        }\n'
    '        {\n'
    '            std::lock_guard data(mDataMutex);\n'
    '            mEngine->reset();\n'
    '            drainInputQueue(inputMQ.get());\n'
    '        }\n'
    '        break;\n'
    '    }\n'
    '    return ::ndk::ScopedAStatus::ok();\n'
    '}\n'
    'void publishReplayState(int replayFailed) {\n'
    '    if (replayFailed > 0) { mSessionState = SessionStateCode::kDegraded;\n'
    '        mSessionReason = SessionReasonCode::kReplayFailed; }\n'
    '}\n'
    '::ndk::ScopedAStatus AidlEffectBase::close() {\n'
    '    EventFlag* efGroup = nullptr;\n'
    '    {\n'
    '        std::lock_guard lg(mMutex);\n'
    '        mState = State::INIT;\n'
    '        efGroup = mEfGroup;\n'
    '    }\n'
    '    if (efGroup) efGroup->wake(kEventFlagDataMqNotEmpty);\n'
    '    if (mThread.joinable()) mThread.join();\n'
    '    {\n'
    '        std::lock_guard lg(mMutex);\n'
    '        releaseResourcesLocked();\n'
    '    }\n'
    '    return ::ndk::ScopedAStatus::ok();\n'
    '}\n')
FIXED_EFFECT_BASE_H = (
    '    std::mutex mMutex;\n'
    '    std::mutex mDataMutex;\n'
    '    std::atomic<State> mState{State::INIT};\n')
# 2026-10-08 那次死锁的形态：持 mMutex join。A8.close_join_order 必须抓住它。
DEADLOCK_CLOSE = (
    '::ndk::ScopedAStatus AidlEffectBase::close() {\n'
    '    std::lock_guard lg(mMutex);\n'
    '    mState = State::INIT;\n'
    '    if (mThread.joinable()) mThread.join();\n'
    '    releaseResourcesLocked();\n'
    '    return ::ndk::ScopedAStatus::ok();\n'
    '}\n')
FIXED_ENGINE = (
    'bool AuradspEngine::open(int sampleRate, int channels, size_t framesPerBuffer) {\n'
    '    if (channels != 2 && channels != 4 && channels != 6 && channels != 8) return false;\n'
    '    closeLocked();\n'
    '    if (!pinGeometryLocked(channels, 0)) return false;\n'
    '}\n'
    'void AuradspEngine::process(const float* in, float* out, size_t frames, int channels) {\n'
    '    auradsp_process_geometry(mHandle, in, out, static_cast<int>(frames), &mPinned);\n'
    '}\n'
    'void AuradspEngine::reset() {\n'
    '    if (!pinGeometryLocked(mChannels, mPinned.mode)) return;\n'
    '}\n'
    'bool AuradspEngine::setNamedParam(const char* id, const void* value, size_t bytes) {\n'
    '    if (isPinnedGeometryId(id)) { return false; }\n'
    '    return true;\n'
    '}\n'
    'bool pinGeometryLocked(int channels, int mode) {\n'
    '    auradsp_request_geometry(mHandle, static_cast<int32_t>(channels), 0, &generation);\n'
    '}\n'
    'bool isPinnedGeometryId(const char* id) {\n'
    '    return std::strcmp(id, "channels.count") == 0 || std::strcmp(id, "channels.mode") == 0;\n'
    '}\n')


def reverse_self_check():
    """门禁对修复前形态必须逐条报出，否则说明检查是空转。"""
    found = violations(PRE_FIX_EFFECT_BASE, PRE_FIX_ENGINE, "", PRE_FIX_EFFECT_BASE_H)
    check("反向自检：修复前形态命中全部违反项", found == EXPECTED_REVERSE,
          "got=%s" % found)
    fixed = violations(FIXED_EFFECT_BASE, FIXED_ENGINE,
                       "dataPlaneWorkFloats( dataPlaneChunkFloats(", FIXED_EFFECT_BASE_H)
    check("反向自检：修复后形态零违反", fixed == [], "got=%s" % fixed)
    deadlock = violations(DEADLOCK_CLOSE + FIXED_EFFECT_BASE, FIXED_ENGINE,
                          "dataPlaneWorkFloats( dataPlaneChunkFloats(", FIXED_EFFECT_BASE_H)
    check("反向自检：持 mMutex join 的 close 被抓住", "A8.close_join_order" in deadlock,
          "got=%s" % deadlock)
    pre9 = a9_violations(PRE_FIX_STUB, PRE_FIX_CMAKE)
    check("反向自检：修复前 stub/CMake 命中 A9 全部",
          sorted(pre9) == sorted(["A9.size_zero_guard", "A9.file_fallback_guarded",
                                  "A9.cmake_define"]), "got=%s" % pre9)
    pre10 = a10_violations(PRE_FIX_EFFECT_BASE, PRE_FIX_EFFECT_BASE_H)
    check("反向自检：修复前宽度现算命中 A10", "A10.width_not_single_sourced" in pre10,
          "got=%s" % pre10)
    pre11 = a11_violations(PRE_P1_EFFECT_BASE, "", "")
    check("反向自检：P1 前的 HAL 形态命中 A11 全部",
          sorted(pre11) == sorted(A11_TEXT.keys()), "got=%s" % pre11)
    pre12 = a12_violations(PRE_P2_EFFECT_BASE, "", PRE_P2_ENGINE, "")
    check("反向自检：P2 前的 HAL 形态命中 A12 全部",
          sorted(pre12) == sorted(A12_TEXT.keys()), "got=%s" % pre12)
    # TST1-21 变异：把修复形态整段注释掉 / 丢弃返回值，必须判红。
    commented = "/*\n" + FIXED_EFFECT_BASE + "*/\n"
    cv = violations(commented, FIXED_ENGINE,
                    "dataPlaneWorkFloats( dataPlaneChunkFloats(", FIXED_EFFECT_BASE_H)
    check("反向自检：注释掉的修复形态不算实现（A1/A3/A7 命中）",
          all(c in cv for c in ("A1.no_specific_case", "A3.sizing_not_single_sourced",
                                "A7.open_failure_cleanup")), "got=%s" % cv)
    discarded = FIXED_EFFECT_BASE.replace(
        "if (!dataPlaneWorkFloats(", "dataPlaneWorkFloats(").replace(
        "const size_t chunk = dataPlaneChunkFloats(", "dataPlaneChunkFloats(")
    dv = violations(discarded, FIXED_ENGINE,
                    "dataPlaneWorkFloats( dataPlaneChunkFloats(", FIXED_EFFECT_BASE_H)
    check("反向自检：A3 丢弃返回值被抓住",
          "A3.sizing_not_single_sourced" in dv
          and "A3.chunk_not_single_sourced" in dv, "got=%s" % dv)
    brace_comment = ("void AidlEffectBase::processOnce() { /* } */ "
                     "std::lock_guard data(mDataMutex); "
                     "mEngine->process(a,b,1,2); "
                     "mStatusMQ->writeBlocking(&s,1,0); }")
    check("反向自检：注释内花括号不截断函数体",
          "writeBlocking" in (function_body(brace_comment,
                                            "void AidlEffectBase::processOnce()") or ""))


NATIVE = r'''
#include <algorithm>
#include <cstddef>
#include <cstdio>
#include "registrar/DataPlaneLimits.h"
#include "registrar/Engine.h"
#include "registrar/GeometryIntent.h"

using namespace jamesdsp::registrar;

static int failures = 0;
static void check(const char* name, bool ok) {
    std::printf("%s  %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) ++failures;
}

int main() {
    // 立体声、输入输出同为 1024 帧：两条 FMQ 各 2048 float 的 2 倍。
    size_t work = 0, block = 0;
    check("sizing 1024fx2 ok", dataPlaneWorkFloats(1024, 1024, 2, 2, &work, &block));
    check("work buffer = 2x max(in,out)", work == 4096);
    check("engine block = inFrames*inCh", block == 2048);

    // 修复前的规则：chunk = min(可读, 可写)，缓冲只有 1x。漏拍后可读 2x 即越界。
    check("pre-fix rule overflows the 1x buffer in a backlog",
          std::min<size_t>(4096, 4096) > 2048);

    // 漏拍：可读 2x、可写 2x -> 单次只取一个引擎块，由外层循环分两次消化。
    check("backlog capped to one engine block",
          dataPlaneChunkFloats(4096, 4096, work, block, 2) == 2048);
    check("normal one-block read", dataPlaneChunkFloats(2048, 4096, work, block, 2) == 2048);
    check("out-room limited", dataPlaneChunkFloats(4096, 1000, work, block, 2) == 1000);
    check("odd availability floors to whole frames",
          dataPlaneChunkFloats(1501, 4096, work, block, 2) == 1500);
    check("sub-frame availability yields 0 (loop exits, no spin)",
          dataPlaneChunkFloats(1, 4096, work, block, 2) == 0);
    check("empty input yields 0", dataPlaneChunkFloats(0, 4096, work, block, 2) == 0);
    check("zero channels yields 0 (no division)", dataPlaneChunkFloats(4096, 4096, work, block, 0) == 0);

    // 不变量：任意可读/可写下，读取量整帧、不超过较小者、不超过 min(缓冲, 引擎块)。
    bool inv = true;
    for (size_t a = 0; a <= 3 * block; a += 7)
        for (size_t r = 0; r <= 3 * block; r += 11)
            for (size_t ch : {2u, 4u, 6u, 8u}) {
                const size_t c = dataPlaneChunkFloats(a, r, work, block, ch);
                inv = inv && c % ch == 0 && c <= a && c <= r && c <= work && c <= block;
            }
    check("invariants over an availability grid", inv);

    // RESET 排空模型：按缓冲分块读，有界且必然终止。
    size_t avail = 2 * block, reads = 0, largest = 0;
    while (avail) {
        const size_t n = std::min(avail, work);
        largest = std::max(largest, n);
        avail -= n;
        ++reads;
    }
    check("reset drain bounded by the work buffer", largest <= work);
    check("reset drain terminates", reads >= 1 && reads <= 2);

    // 其它几何
    size_t w6 = 0, b6 = 0;
    check("sizing 512fx6 ok", dataPlaneWorkFloats(512, 512, 6, 6, &w6, &b6));
    check("sizing 512fx6 values", w6 == 6144 && b6 == 3072);
    check("6ch backlog capped", dataPlaneChunkFloats(6144, 6144, w6, b6, 6) == 3072);
    size_t wa = 0, ba = 0;
    check("sizing 512f in / 1024f out ok", dataPlaneWorkFloats(512, 1024, 2, 2, &wa, &ba));
    check("asymmetric frames: work follows the larger side, block follows input",
          wa == 4096 && ba == 1024);
    size_t wmax = 0, bmax = 0;
    check("sizing accepts the 16384-frame ceiling",
          dataPlaneWorkFloats(16384, 16384, 8, 8, &wmax, &bmax) && wmax == 262144 && bmax == 131072);

    // P1（2026-12-06）：1ch 同宽是合法的数据面——引擎没有该几何，走 PASS_THROUGH。
    size_t w1 = 0, b1 = 0;
    check("sizing 1024fx1 ok (1ch is a legal pass-through data plane)",
          dataPlaneWorkFloats(1024, 1024, 1, 1, &w1, &b1));
    check("sizing 1024fx1 values", w1 == 2048 && b1 == 1024);
    check("1ch chunk floors to whole frames", dataPlaneChunkFloats(1024, 4096, w1, b1, 1) == 1024);
    check("3ch / 5ch / 7ch sizing is legal too (only the engine lacks them)",
          dataPlaneWorkFloats(1024, 1024, 3, 3, &w1, &b1) && w1 == 6144 && b1 == 3072 &&
          dataPlaneWorkFloats(1024, 1024, 7, 7, &w1, &b1) && w1 == 14336 && b1 == 7168);
    // 异宽在数据面上仍然无解：两条 FMQ 元素数不同，不可原样回写（open 硬拒）。
    check("asymmetric 2ch/6ch sizing computes but is rejected by open()",
          dataPlaneWorkFloats(1024, 1024, 2, 6, &w1, &b1) && w1 == 12288 && b1 == 2048);

    // 几何命名参数规则（P1 §4.6）：只有 mode 0/1 能在原宽度上重钉。
    check("geometry kind channels.mode", geometryParamKind("channels.mode") == GeometryParamKind::kMode);
    check("geometry kind channels.count", geometryParamKind("channels.count") == GeometryParamKind::kCount);
    check("geometry kind other", geometryParamKind("bass.gain") == GeometryParamKind::kOther);
    check("geometry kind null", geometryParamKind(nullptr) == GeometryParamKind::kOther);
    check("geometry payload must be exactly one int32",
          geometryPayloadOk(4) && !geometryPayloadOk(2) && !geometryPayloadOk(8) &&
          !geometryPayloadOk(0));
    check("mode 0/1 allowed on an open session",
          geometryModeAllowed(0, 6) && geometryModeAllowed(1, 6));
    check("mode outside 0/1 rejected", !geometryModeAllowed(2, 6) && !geometryModeAllowed(-1, 6));
    check("geometry rejected before open", !geometryModeAllowed(0, 0) && !geometryModeAllowed(1, 0));

    // session.state 遥测 ABI（P1 §4.8）：定长、无指针，App 按 sizeof 整块回读。
    check("session.state frame is a fixed 40 B", sizeof(SessionStateFrame) == 40);
    check("session.state pinned_generation at offset 24",
          offsetof(SessionStateFrame, pinnedGeneration) == 24);
    check("session.state trailing counters pinned",
          offsetof(SessionStateFrame, clampedParamCount) == 32 &&
          offsetof(SessionStateFrame, replayFailed) == 36);
    check("session.state enum values",
          SessionStateCode::kProcessing == 0 && SessionStateCode::kPassThrough == 1 &&
          SessionStateCode::kDegraded == 2 && SessionStateCode::kRebuilding == 3 &&
          SessionReasonCode::kNone == 0 && SessionReasonCode::kUnsupportedWidth == 1 &&
          SessionReasonCode::kRateOutOfRange == 2 && SessionReasonCode::kEngineReject == 3 &&
          SessionReasonCode::kGeometryMismatch == 4 &&
          SessionReasonCode::kReplayFailed == 5);

    // 越界拒绝，且不写出参
    size_t sentinel = 12345;
    check("rejects frames above the engine ceiling",
          !dataPlaneWorkFloats(16385, 1024, 2, 2, &sentinel, &sentinel) && sentinel == 12345);
    check("rejects zero frames",
          !dataPlaneWorkFloats(0, 1024, 2, 2, &sentinel, &sentinel) && sentinel == 12345);
    check("rejects negative frames",
          !dataPlaneWorkFloats(1024, -1, 2, 2, &sentinel, &sentinel) && sentinel == 12345);
    check("rejects 9 channels",
          !dataPlaneWorkFloats(1024, 1024, 9, 2, &sentinel, &sentinel) && sentinel == 12345);
    check("rejects 0 channels",
          !dataPlaneWorkFloats(1024, 1024, 2, 0, &sentinel, &sentinel) && sentinel == 12345);
    check("rejects null out-params", !dataPlaneWorkFloats(1024, 1024, 2, 2, nullptr, &sentinel));

    std::printf(failures ? "NATIVE DATA PLANE FAILURES: %d\n" : "NATIVE DATA PLANE ALL PASS\n",
                failures);
    return failures ? 1 : 0;
}
'''


def native_fixture():
    cxx = shutil.which("g++") or shutil.which("clang++") or shutil.which("c++")
    if not cxx:
        print("SKIP  主机 C++ 编译器不可用，DataPlaneLimits 夹具未编译")
        return
    with tempfile.TemporaryDirectory(prefix="auradsp_hal_contract_") as td:
        src = os.path.join(td, "data_plane_limits.cpp")
        exe = os.path.join(td, "data_plane_limits.exe")
        with open(src, "w", encoding="utf-8", newline="\n") as f:
            f.write(NATIVE)
        build = subprocess.run(
            [cxx, "-std=c++17", "-Wall", "-Werror", "-I", os.path.join(HAL, "include"),
             src, "-o", exe], capture_output=True, text=True, errors="replace", timeout=120)
        if build.stdout:
            sys.stdout.write(build.stdout)
        if build.stderr:
            sys.stderr.write(build.stderr)
        check("DataPlaneLimits 夹具可编译", build.returncode == 0,
              "rc=%d" % build.returncode)
        if build.returncode != 0:
            return
        run = subprocess.run([exe], capture_output=True, text=True, errors="replace", timeout=60)
        sys.stdout.write(run.stdout)
        if run.stderr:
            sys.stderr.write(run.stderr)
        check("DataPlaneLimits 夹具 rc=0", run.returncode == 0,
              "rc=%d" % run.returncode)


MASK32 = 0xFFFFFFFF
LEGACY_HDR = 12
LEGACY_MAX_P = 1 << 20
LEGACY_MAX_V = 4 << 20


def _legacy_accepts_32bit(psize, vsize, buflen):
    """修复前口径：32 位 size_t 上 paddedPsize + vsize 会回绕。"""
    padded = ((psize + 3) & ~3) & MASK32
    return ((buflen - LEGACY_HDR) & MASK32) >= ((padded + vsize) & MASK32)


def _legacy_accepts_current(psize, vsize, buflen):
    """修复后口径：vsize 上限 + 64 位比较。"""
    if not 4 <= psize <= LEGACY_MAX_P or vsize > LEGACY_MAX_V:
        return False
    padded = (psize + 3) & ~3
    return buflen - LEGACY_HDR >= padded + vsize


def legacy_param_bounds():
    """R4（2026-12-06 审查）：经典参数包的 32 位长度回绕。

    当前 HAL 只构建 aarch64（so 实测 ARM aarch64、customize.sh 硬编码
    /vendor/lib64），现网不可触发；但 App 的 abiFilters 含 armeabi-v7a、
    未来也可能出 32 位 HAL。这里锁两件事：源码保留 vsize 上限与 64 位长度
    运算，且报告描述的回绕构造在现行算法下必须被拒。
    """
    src = read(os.path.join(HAL, "src", "AidlEffectBase.cpp"))
    n_vsize = src.count("vsize > kLegacyParamMaxVsize")
    check("R4 SET/GET 两处都有 vsize 上限", n_vsize == 2, "实际 %d 处" % n_vsize)
    check("R4 长度运算走 64 位中间量", src.count("paddedPsize64") >= 4,
          "实际 %d 次" % src.count("paddedPsize64"))
    check("R4 GET 写回前核对实际缓冲",
          "out->size() < kLegacyParamHeader + paddedPsize" in src)
    check("R4 常量上限存在", "kLegacyParamMaxVsize = 4u << 20" in src)
    # 模型与源码对账（TST1-49）：常量/比较方向/64 位形态逐项钉源码，
    # Python 复刻模型不再是唯一证据。
    code = blank_comments(src)
    check("R4 模型常量与源码一致（hdr/psize/vsize 上限）",
          "kLegacyParamHeader = 3 * sizeof(uint32_t)" in code
          and "kLegacyParamMaxPsize = 1u << 20" in code
          and LEGACY_HDR == 12 and LEGACY_MAX_P == (1 << 20)
          and LEGACY_MAX_V == (4 << 20))
    check("R4 两处 64 位 padded 计算形态一致",
          code.count("const uint64_t paddedPsize64 = "
                     "(static_cast<uint64_t>(psize) + 3u) & ~uint64_t{3};") == 2)
    check("R4 两处长度比较方向为 avail < padded+vsize 拒绝",
          code.count("if (avail < paddedPsize64 + vsize)") == 2)
    check("R4 两处 psize 上下限校验",
          code.count("psize < sizeof(uint32_t) || psize > kLegacyParamMaxPsize") == 2)

    psize, vsize, buflen = 12, (1 << 32) - 12, 60
    check("R4 回绕构造在旧算法下确实绕过（对照）",
          _legacy_accepts_32bit(psize, vsize, buflen))
    check("R4 回绕构造在现行算法下被拒",
          not _legacy_accepts_current(psize, vsize, buflen))
    check("R4 正常/大而合法的值区不被误杀",
          _legacy_accepts_current(12, 48, 72)
          and _legacy_accepts_current(16, 262144, 262172))


def main():
    source_contract()
    reverse_self_check()
    legacy_param_bounds()
    native_fixture()
    print("----")
    if FAIL:
        print("FAIL  smoke_android_hal_contract: %d 项未通过" % len(FAIL))
        for name in FAIL:
            print("      - " + name)
        return 1
    print("smoke_android_hal_contract: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
