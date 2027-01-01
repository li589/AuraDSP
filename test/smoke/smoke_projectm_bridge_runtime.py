#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_projectm_bridge_runtime.py — projectM 桥运行时实证（W3/W5）

W3 起桥自持 GL 上下文（隐藏 WGL 窗口 + 专用渲染线程），宿主不再
提供上下文。本用例在真 DLL 上钉住端到端行为：

  1. has_current_gl_context 报告平台层在位；
  2. create 成功（旧契约下宿主无上下文时恒失败）；
  3. 喂入合法 PCM 返回 0、非法样本（NaN）返回 -1；
  4. 渲染线程持续产帧：render_pixels 在超时内返回 0 且帧尺寸对；
  5. load_preset 语义实证（审计遗留推论项）：合法 .milk 返回 0，
     损坏 .milk 返回 -3（projectM 失败回调口径）；
  6. 异步 request/readback ABI：请求 ID、pending/ready/failure、当前路径回读、
     快速请求合并/旧请求 superseded 均符合契约；
  7. 无已提交预设的新实例在慢加载被腐蚀请求取代后，保留初始完成帧与空路径；
  8. resize 后新尺寸帧可取；destroy 返回 0；
  9. 双实例交错渲染各自使用正确尺寸的 WGL 上下文；第二实例存在后，
     第一实例改尺寸/预设仍能发布新帧且不破坏第二实例。
 10. PM-1：已提交预设在「被取代的慢加载成功污染 + 最新请求失败」后，
     桥自动重载已提交预设恢复出帧，不再永久冻结在最后一帧旧画面；
 11. PM-2：同步 load_preset 在渲染队列堵塞时 10s 超时返回 -4，
     不再无界自旋等待。

产物经环境变量定位（AURADSP_PM_BRIDGE_DLL / AURADSP_PM_SDK_BIN），
未设置时自 SKIP 退出 0（仓库惯例）；开发机门禁显式设置后实跑。
仅 Windows 有意义。
"""
import ctypes
import math
import os
import sys
import tempfile
import time

FAILS = []


def check(cond, msg):
    print(("  PASS " if cond else "  FAIL ") + msg)
    if not cond:
        FAILS.append(msg)


def _variant(base: str, **repl) -> str:
    out = base
    for k, v in repl.items():
        import re as _re
        out = _re.sub(rf"^{k}=.*$", f"{k}={v}", out, flags=_re.M)
    return out


MINIMAL_MILK = """[preset00]
fRating=3.000
fGammaAdj=1.000
fDecay=0.980
fVideoEchoZoom=1.000
fVideoEchoAlpha=0.000
nVideoEchoOrientation=0
nWaveMode=0
bAdditiveWaves=0
bWaveDots=0
bWaveThick=1
bModWaveAlphaByVolume=0
bMaximizeWaveColor=1
bTexWrap=1
bDarkenCenter=0
bRedBlueStereo=0
bBrighten=0
bDarken=0
bSolarize=0
bInvert=0
fWaveAlpha=0.800
fWaveScale=1.000
fWaveSmoothing=0.750
fWaveParam=0.000
fModWaveAlphaStart=0.750
fModWaveAlphaEnd=0.950
fWarpAnimSpeed=1.000
fWarpScale=1.000
fZoomExponent=1.000
fShader=0.000
zoom=1.000
rot=0.000
cx=0.500
cy=0.500
dx=0.000
dy=0.000
warp=0.010
sx=1.000
sy=1.000
wave_r=0.650
wave_g=0.650
wave_b=0.650
wave_a=1.000
wave_x=0.500
wave_y=0.500
ob_size=0.010
ob_r=0.000
ob_g=0.000
ob_b=0.000
ob_a=0.000
ib_size=0.010
ib_r=0.250
ib_g=0.250
ib_b=0.250
ib_a=0.000
nMotionVectorsX=12
nMotionVectorsY=9
mv_dx=0.000
mv_dy=0.000
mv_l=0.900
mv_r=1.000
mv_g=1.000
mv_b=1.000
mv_a=0.000
fCentDist=0.000
per_frame_1=zoom = 1.01;
per_frame_2=rot = 0.002;
"""


def _resolve_artifact(name: str) -> str:
    """未设环境变量时按 toolchain.json 的 artifacts 段自动解析。

    业主口径（2026-12-15）：跑测试不该要求先在命令行设一堆环境变量。
    解析不到返回空串，调用方维持 SKIP 语义。
    """
    try:
        repo_root = os.path.dirname(os.path.dirname(
            os.path.dirname(os.path.abspath(__file__))))
        tools_lib = os.path.join(repo_root, "tools", "lib")
        if tools_lib not in sys.path:
            sys.path.insert(0, tools_lib)
        import toolchain  # noqa: PLC0415

        return toolchain.resolve_artifact(name)
    except Exception:  # noqa: BLE001
        return ""


def main() -> int:
    bridge_path = os.environ.get("AURADSP_PM_BRIDGE_DLL", "")
    sdk_bin = os.environ.get("AURADSP_PM_SDK_BIN", "")
    if not bridge_path or not os.path.isfile(bridge_path):
        # 环境变量没给（或指了不存在的路径）→ 尝试 toolchain 自动解析
        auto_bridge = _resolve_artifact("projectm_bridge")
        if auto_bridge:
            bridge_path = auto_bridge
            if not sdk_bin:
                sdk_bin = _resolve_artifact("projectm_sdk_bin")
            print(f"  (自动解析产物: {bridge_path})")
    if not bridge_path or not os.path.isfile(bridge_path):
        print("  SKIP AURADSP_PM_BRIDGE_DLL 未设置或不存在，按惯例跳过")
        return 2
    if os.name != "nt":
        print("  SKIP 仅 Windows")
        return 2
    if sdk_bin and os.path.isdir(sdk_bin):
        os.add_dll_directory(sdk_bin)
    os.add_dll_directory(os.path.dirname(os.path.abspath(bridge_path)))

    dll = ctypes.CDLL(bridge_path)
    dll.auradsp_projectm_has_current_gl_context.restype = ctypes.c_int
    dll.auradsp_projectm_create.restype = ctypes.c_void_p
    dll.auradsp_projectm_create.argtypes = [ctypes.c_int, ctypes.c_int,
                                            ctypes.c_float]
    dll.auradsp_projectm_create_with_activity.restype = ctypes.c_void_p
    dll.auradsp_projectm_create_with_activity.argtypes = [
        ctypes.c_int, ctypes.c_int, ctypes.c_float, ctypes.c_int]
    dll.auradsp_projectm_destroy.restype = ctypes.c_int
    dll.auradsp_projectm_destroy.argtypes = [ctypes.c_void_p]
    dll.auradsp_projectm_get_width.restype = ctypes.c_int
    dll.auradsp_projectm_get_width.argtypes = [ctypes.c_void_p]
    dll.auradsp_projectm_get_height.restype = ctypes.c_int
    dll.auradsp_projectm_get_height.argtypes = [ctypes.c_void_p]
    dll.auradsp_projectm_resize.restype = ctypes.c_int
    dll.auradsp_projectm_resize.argtypes = [ctypes.c_void_p, ctypes.c_int,
                                            ctypes.c_int]
    dll.auradsp_projectm_set_active.restype = ctypes.c_int
    dll.auradsp_projectm_set_active.argtypes = [ctypes.c_void_p, ctypes.c_int]
    dll.auradsp_projectm_feed_pcm.restype = ctypes.c_int
    dll.auradsp_projectm_feed_pcm.argtypes = [ctypes.c_void_p,
                                              ctypes.POINTER(ctypes.c_float),
                                              ctypes.c_int, ctypes.c_int]
    dll.auradsp_projectm_load_preset.restype = ctypes.c_int
    dll.auradsp_projectm_load_preset.argtypes = [ctypes.c_void_p,
                                                 ctypes.c_char_p]
    dll.auradsp_projectm_request_preset_load.restype = ctypes.c_uint64
    dll.auradsp_projectm_request_preset_load.argtypes = [ctypes.c_void_p,
                                                          ctypes.c_char_p]
    dll.auradsp_projectm_read_preset_load.restype = ctypes.c_int
    dll.auradsp_projectm_read_preset_load.argtypes = [
        ctypes.c_void_p, ctypes.c_uint64, ctypes.POINTER(ctypes.c_char),
        ctypes.c_size_t]
    dll.auradsp_projectm_render_pixels.restype = ctypes.c_int
    dll.auradsp_projectm_render_pixels.argtypes = [ctypes.c_void_p,
                                                   ctypes.POINTER(ctypes.c_ubyte)]

    check(dll.auradsp_projectm_has_current_gl_context() == 1,
          "GL 平台层在位（has_current_gl_context == 1）")

    h = dll.auradsp_projectm_create(320, 180, 30.0)
    check(h is not None, "create(320x180) 成功（桥自持上下文）")
    if not h:
        return 1
    h = ctypes.c_void_p(h)
    check(dll.auradsp_projectm_get_width(h) == 320 and
          dll.auradsp_projectm_get_height(h) == 180, "尺寸回读 320x180")

    inactive = dll.auradsp_projectm_create_with_activity(160, 90, 30.0, 0)
    check(inactive is not None, "inactive 初始实例创建成功")
    if inactive:
        inactive = ctypes.c_void_p(inactive)
        inactive_buf = (ctypes.c_ubyte * (160 * 90 * 4))()
        check(dll.auradsp_projectm_render_pixels(inactive, inactive_buf) == -3,
              "inactive 初始实例不产生首帧")
        check(dll.auradsp_projectm_set_active(inactive, 1) == 0,
              "inactive 初始实例可恢复")
        deadline = time.time() + 5.0
        inactive_rc = -3
        while time.time() < deadline:
            inactive_rc = dll.auradsp_projectm_render_pixels(
                inactive, inactive_buf)
            if inactive_rc == 0:
                break
            time.sleep(0.02)
        check(inactive_rc == 0, "inactive 初始实例恢复后产帧")
        check(dll.auradsp_projectm_destroy(inactive) == 0,
              "inactive 初始实例 destroy 成功")

    frames = 576
    pcm = (ctypes.c_float * (frames * 2))()
    for i in range(frames):
        t = i / 48000.0
        pcm[i * 2] = 0.5 * math.sin(2.0 * math.pi * 440.0 * t)
        pcm[i * 2 + 1] = 0.5 * math.sin(2.0 * math.pi * 220.0 * t)
    check(dll.auradsp_projectm_feed_pcm(h, pcm, frames, 2) == 0,
          "合法 PCM 喂入返回 0")
    bad = (ctypes.c_float * 4)(0.0, float("nan"), 0.0, 0.0)
    check(dll.auradsp_projectm_feed_pcm(h, bad, 2, 2) == -1,
          "NaN 样本喂入返回 -1")

    tmp = tempfile.mkdtemp(prefix="pm_smoke_")
    good = os.path.join(tmp, "minimal.milk")
    with open(good, "w", encoding="utf-8") as f:
        f.write(MINIMAL_MILK)
    rc = dll.auradsp_projectm_load_preset(h, good.encode("utf-8"))
    check(rc == 0, "合法 .milk 加载返回 0（实得 %d）" % rc)
    cn_dir = os.path.join(tmp, "首选预设")
    os.makedirs(cn_dir, exist_ok=True)
    cn_good = os.path.join(cn_dir, "minimal.milk")
    with open(cn_good, "w", encoding="utf-8") as f:
        f.write(MINIMAL_MILK)
    rc = dll.auradsp_projectm_load_preset(h, cn_good.encode("utf-8"))
    check(rc == 0, "中文目录 .milk 加载返回 0（实得 %d）" % rc)
    corrupt = os.path.join(tmp, "corrupt.milk")
    with open(corrupt, "wb") as f:
        f.write(b"\x89PNG not a preset \x00\x01\x02" * 16)
    rc = dll.auradsp_projectm_load_preset(h, corrupt.encode("utf-8"))
    check(rc == -3, "损坏 .milk 加载返回 -3（实得 %d）" % rc)
    rc = dll.auradsp_projectm_load_preset(h, good.encode("utf-8"))
    check(rc == 0, "损坏后重新加载合法预设返回 0（实得 %d）" % rc)

    def request(path, handle=h):
        return dll.auradsp_projectm_request_preset_load(
            handle, path.encode("utf-8"))

    def wait_read(request_id, timeout=5.0, handle=h):
        current = ctypes.create_string_buffer(32768)
        deadline = time.time() + timeout
        while True:
            status = dll.auradsp_projectm_read_preset_load(
                handle, request_id, current, len(current))
            value = current.value.decode("utf-8", "replace") or None
            if status != 1 or time.time() >= deadline:
                return status, value
            time.sleep(0.01)

    alt_path = os.path.join(tmp, "async_variant.milk")
    with open(alt_path, "w", encoding="utf-8") as f:
        f.write(_variant(MINIMAL_MILK, **{"fDecay": "0.910"}))
    first = request(good)
    second = request(alt_path)
    check(first != 0 and second != 0 and first != second,
          "异步请求返回递增非零 ID")
    stale_status, _ = wait_read(first)
    check(stale_status == -4,
          "被后续请求取代的旧请求返回 -4（实得 %d）" % stale_status)
    status, current = wait_read(second)
    check(status == 0 and current == alt_path,
          "最新异步请求 ready 且回读当前路径（status=%d path=%s）" %
          (status, current))

    bad_request = request(corrupt)
    status, current = wait_read(bad_request)
    check(status == -3 and current == alt_path,
          "异步坏预设失败且保留上一当前路径（status=%d path=%s）" %
          (status, current))

    # Force a valid parse to remain in flight while a newer corrupt request
    # arrives. A superseded successful parse must not replace the previously
    # committed current path when the newer request fails.
    slow_path = os.path.join(tmp, "slow_valid.milk")
    with open(slow_path, "w", encoding="utf-8") as f:
        f.write(MINIMAL_MILK)
        for i in range(1, 20001):
            f.write("per_frame_%d=zoom=zoom+0.000001;\n" % i)
    stale_request = request(slow_path)
    time.sleep(0.1)
    race_started = time.time()
    newer_bad_request = request(corrupt)
    status, current = wait_read(newer_bad_request)
    race_elapsed = time.time() - race_started
    check(race_elapsed > 0.1,
          "竞态夹具确实重叠（新请求等待 %.3fs）" % race_elapsed)
    check(status == -3 and current == alt_path,
          "飞行中被取代的成功加载不回写当前路径"
          "（status=%d path=%s expected=%s）" %
          (status, current, alt_path))

    buf = (ctypes.c_ubyte * (320 * 180 * 4))()
    got = -3
    deadline = time.time() + 5.0
    while time.time() < deadline:
        dll.auradsp_projectm_feed_pcm(h, pcm, frames, 2)
        got = dll.auradsp_projectm_render_pixels(h, buf)
        if got == 0:
            break
        time.sleep(0.05)
    check(got == 0, "渲染线程产帧，render_pixels 返回 0（实得 %d）" % got)
    if got == 0:
        nonzero = sum(1 for i in range(0, len(buf), 997) if buf[i] != 0)
        print("  NOTE 非零采样点 %d（仅记录，像素内容随驱动而异）" % nonzero)

    # 预设切换判别（2026-11-23，宾机报「只有第一个预设能显示」）：
    # 桥以 smooth transition 加载，疑过渡期后续加载被静默吞。
    # A/B 两预设运动与配色差异显著：加载 B 并持续喂流渲染后，
    # 帧内容必须实质变化；再切回 A 必须再次变化。
    def grab(seconds: float) -> bytes:
        bb = (ctypes.c_ubyte * (320 * 180 * 4))()
        end = time.time() + seconds
        last = -3
        while time.time() < end:
            dll.auradsp_projectm_feed_pcm(h, pcm, frames, 2)
            last = dll.auradsp_projectm_render_pixels(h, bb)
            time.sleep(0.05)
        return bytes(bb) if last == 0 else b""

    def mean_diff(a: bytes, b: bytes) -> float:
        if not a or not b or len(a) != len(b):
            return -1.0
        step = 401
        tot = 0
        cnt = 0
        for i in range(0, len(a), step):
            tot += abs(a[i] - b[i])
            cnt += 1
        return tot / max(cnt, 1)

    def mean_rgb(frame: bytes):
        if not frame:
            return -1.0, -1.0, -1.0
        sums = [0, 0, 0]
        count = len(frame) // 4
        for i in range(0, len(frame), 4):
            sums[0] += frame[i]
            sums[1] += frame[i + 1]
            sums[2] += frame[i + 2]
        return tuple(value / count for value in sums)

    frame_a = grab(1.2)
    check(dll.auradsp_projectm_set_active(h, 0) == 0,
          "原生渲染 active=0 接受")
    # 不与 frame_a 直接比等：PM-1 修复后渲染已恢复为活态，grab 结束到
    # set_active 生效之间前台帧仍会前进一两帧（旧断言只因渲染被 PM-1
    # 冻结才恒成立）。真口径是「停活后不再产新帧」：停活期两段采样
    # 必须逐字节一致。
    inactive_1 = grab(0.4)
    inactive_2 = grab(0.4)
    check(bool(inactive_1) and inactive_1 == inactive_2,
          "active=0 时保留上一完成帧且不继续渲染")
    check(dll.auradsp_projectm_set_active(h, 1) == 0,
          "原生渲染 active=1 恢复")
    check(dll.auradsp_projectm_set_active(h, 2) == -1,
          "原生渲染 active 非法值拒绝")
    alt = os.path.join(tmp, "variant.milk")
    with open(alt, "w", encoding="utf-8") as f:
        f.write(_variant(MINIMAL_MILK,
                         **{"fDecay": "0.900", "zoom": "1.300",
                            "wave_r": "1.000", "wave_g": "0.050",
                            "wave_b": "0.050",
                            "per_frame_1": "zoom = 1.30;",
                            "per_frame_2": "rot = 0.05;"}))
    rc = dll.auradsp_projectm_load_preset(h, alt.encode("utf-8"))
    check(rc == 0, "第二个预设加载返回 0（实得 %d）" % rc)
    frame_b = grab(1.5)
    d_ab = mean_diff(frame_a, frame_b)
    check(d_ab > 1.0,
          "切换预设后帧内容实质变化（A/B 采样平均差 %.3f）" % d_ab)
    rc = dll.auradsp_projectm_load_preset(h, good.encode("utf-8"))
    check(rc == 0, "切回第一个预设返回 0（实得 %d）" % rc)
    frame_a2 = grab(1.5)
    d_ba = mean_diff(frame_b, frame_a2)
    check(d_ba > 1.0,
          "切回后帧内容再次变化（B/A2 采样平均差 %.3f）" % d_ba)

    # 内置预设真文件判别（r65；分类库扩展）：随包全部 .milk 必须
    # 可加载；三只历史内置另外渲染并验证画面互异。r64 时它们是
    # 'builtin:' 伪路径，桥恒拒绝、UI 恒显示同一默认画面。
    repo_root = os.path.dirname(os.path.dirname(
        os.path.dirname(os.path.abspath(__file__))))
    builtin_dir = os.path.join(
        repo_root, "app", "auradsp_app", "assets", "milkdrop")
    builtin_files = []
    for root, _dirs, files in os.walk(builtin_dir):
        for filename in files:
            if filename.lower().endswith((".milk", ".milkdrop")):
                builtin_files.append(os.path.join(root, filename))
    check(len(builtin_files) >= 87,
          "内置分类库至少 87 个脚本（实得 %d）" % len(builtin_files))
    for p in sorted(builtin_files):
        rel = os.path.relpath(p, builtin_dir)
        rc = dll.auradsp_projectm_load_preset(h, p.encode("utf-8"))
        check(rc == 0, "内置预设 %s 加载返回 0（实得 %d）" % (rel, rc))

    builtin_frames = {}
    # 2026-12-14：分类按视觉形态重建后（12 类 -> 9 类），这三只历史内置
    # 预设的目录随之变化（cosmic_warp 去 06_particles、bio_pulsar 去
    # 10_minimal、neon_vortex 去 09_sunset）。此处**不再硬编码分类路径**，
    # 改为按文件名在分类树里查找——以后再调整分类也不会让本用例变红。
    legacy_ids = ["cosmic_warp", "bio_pulsar", "neon_vortex"]
    by_name: dict[str, str] = {}
    for p in sorted(builtin_files):
        stem = os.path.splitext(os.path.basename(p))[0]
        by_name.setdefault(stem, p)
    for name in legacy_ids:
        p = by_name.get(name)
        rel = os.path.relpath(p, builtin_dir) if p else f"(未找到 {name})"
        check(p is not None, "历史内置预设文件在仓：%s" % rel)
        if p is None:
            continue
        rc = dll.auradsp_projectm_load_preset(h, p.encode("utf-8"))
        check(rc == 0, "历史内置预设 %s 加载返回 0（实得 %d）" % (name, rc))
        builtin_frames[name] = grab(1.5)
    names = sorted(builtin_frames)
    for i in range(len(names)):
        for j in range(i + 1, len(names)):
            d = mean_diff(builtin_frames[names[i]],
                          builtin_frames[names[j]])
            check(d > 1.0,
                  "内置预设 %s 与 %s 帧内容互异（采样平均差 %.3f）"
                  % (names[i], names[j], d))

    check(dll.auradsp_projectm_resize(h, 160, 90) == 0, "resize 返回 0")
    buf2 = (ctypes.c_ubyte * (160 * 90 * 4))()
    got = -3
    deadline = time.time() + 5.0
    while time.time() < deadline:
        got = dll.auradsp_projectm_render_pixels(h, buf2)
        if got == 0:
            break
        time.sleep(0.05)
    check(got == 0, "resize 后新尺寸帧可取（实得 %d）" % got)

    check(dll.auradsp_projectm_destroy(h) == 0, "destroy 返回 0")

    # Fresh-handle contamination regression: no preset has ever been committed.
    # A slow valid load enters projectM, then a newer corrupt request supersedes
    # it. The failed latest request must not publish the contaminating preset or
    # replace the initial completed frame with an unrequested visualization.
    fresh = dll.auradsp_projectm_create(320, 180, 30.0)
    check(fresh is not None, "新实例 create 成功（无已提交预设）")
    if not fresh:
        print("smoke_projectm_bridge_runtime: %s" % ("FAIL" if FAILS else "PASS"))
        return 1 if FAILS else 0
    fresh = ctypes.c_void_p(fresh)
    initial_buf = (ctypes.c_ubyte * (320 * 180 * 4))()
    got = -3
    deadline = time.time() + 5.0
    while time.time() < deadline:
        dll.auradsp_projectm_feed_pcm(fresh, pcm, frames, 2)
        got = dll.auradsp_projectm_render_pixels(fresh, initial_buf)
        if got == 0:
            break
        time.sleep(0.02)
    check(got == 0, "新实例初始完成帧可取（实得 %d）" % got)
    initial_frame = bytes(initial_buf) if got == 0 else None
    if initial_frame is not None:
        stale_request = request(slow_path, fresh)
        time.sleep(0.1)
        pending_path = ctypes.create_string_buffer(32768)
        pending_status = dll.auradsp_projectm_read_preset_load(
            fresh, stale_request, pending_path, len(pending_path))
        check(pending_status == 1 and
              not pending_path.value.decode("utf-8", "replace"),
              "慢合法请求已进入飞行且尚未提交路径")
        race_started = time.time()
        newer_bad_request = request(corrupt, fresh)
        status, current = wait_read(newer_bad_request, handle=fresh)
        race_elapsed = time.time() - race_started
        check(race_elapsed > 0.1,
              "新实例竞态夹具确实重叠（新请求等待 %.3fs）" % race_elapsed)
        check(status == -3,
              "新实例最新腐蚀请求失败（status=%d）" % status)
        check(current is None,
              "新实例无已提交预设时当前路径保持为空"
              "（path=%s）" % current)

        # Allow any erroneous resumed rendering to publish before inspecting.
        # A correct transaction stays render-blocked, so every snapshot remains
        # byte-identical to the initial completed frame.
        published_buf = (ctypes.c_ubyte * (320 * 180 * 4))()
        unchanged = True
        snapshots = 0
        deadline = time.time() + 0.3
        while time.time() < deadline:
            dll.auradsp_projectm_feed_pcm(fresh, pcm, frames, 2)
            rc = dll.auradsp_projectm_render_pixels(fresh, published_buf)
            if rc == 0:
                snapshots += 1
                if bytes(published_buf) != initial_frame:
                    unchanged = False
                    break
            time.sleep(0.02)
        check(unchanged and snapshots > 0,
              "污染后未发布新帧，保留初始完成帧"
              "（snapshots=%d unchanged=%s）" % (snapshots, unchanged))

    check(dll.auradsp_projectm_destroy(fresh) == 0, "新实例 destroy 返回 0")

    # PM-1（2026-11-30 增量审查）：已有已提交预设时，「被取代的慢加载成功
    # 污染 + 最新请求失败」不得把渲染永久冻结——桥必须自动重载已提交
    # 预设恢复出帧。修复前：restoration_required 闩死、blocked 恒 true，
    # render_pixels 永远只回最后一帧旧画面（两快照逐字节相同）。
    pm1 = dll.auradsp_projectm_create(320, 180, 30.0)
    check(pm1 is not None, "PM-1 实例 create 成功")
    if pm1:
        pm1 = ctypes.c_void_p(pm1)
        rc = dll.auradsp_projectm_load_preset(pm1, good.encode("utf-8"))
        check(rc == 0, "PM-1 先提交合法预设（实得 %d）" % rc)
        stale = request(slow_path, pm1)
        time.sleep(0.1)
        bad_req = request(corrupt, pm1)
        status, current = wait_read(bad_req, handle=pm1)
        check(status == -3 and current == good,
              "PM-1 竞态后最新请求失败且当前路径保留"
              "（status=%d path=%s）" % (status, current))

        def snap_pm1():
            bb = (ctypes.c_ubyte * (320 * 180 * 4))()
            end = time.time() + 0.8
            last = -3
            while time.time() < end:
                dll.auradsp_projectm_feed_pcm(pm1, pcm, frames, 2)
                last = dll.auradsp_projectm_render_pixels(pm1, bb)
                time.sleep(0.05)
            return bytes(bb) if last == 0 else b""

        f1 = snap_pm1()
        f2 = snap_pm1()
        d_pm1 = mean_diff(f1, f2)
        check(bool(f1) and bool(f2) and d_pm1 > 0.01,
              "PM-1 污染+最新失败后渲染恢复出新帧（帧差 %.4f）" % d_pm1)
        check(dll.auradsp_projectm_destroy(pm1) == 0,
              "PM-1 实例 destroy 返回 0")

    # Dual-instance WGL regression: one render thread loops both contexts.
    # Each instance must render through its own HDC/HGLRC after interleaving;
    # otherwise A's FBO/projectM work executes against B's current context.
    dual_a = dll.auradsp_projectm_create(256, 144, 30.0)
    dual_b = dll.auradsp_projectm_create(320, 180, 30.0)
    check(dual_a is not None and dual_b is not None,
          "双实例 create 成功（A=256x144 B=320x180）")
    if dual_a and dual_b:
        dual_a = ctypes.c_void_p(dual_a)
        dual_b = ctypes.c_void_p(dual_b)
        dual_a_preset = os.path.join(tmp, "dual_a.milk")
        dual_b_preset = os.path.join(tmp, "dual_b.milk")
        with open(dual_a_preset, "w", encoding="utf-8") as f:
            f.write(_variant(MINIMAL_MILK,
                             **{"fDecay": "0.970", "zoom": "1.050",
                                "wave_r": "1.000", "wave_g": "0.000",
                                "wave_b": "0.000",
                                "per_frame_1": "zoom = 1.05;",
                                "per_frame_2": "rot = 0.01;"}))
        with open(dual_b_preset, "w", encoding="utf-8") as f:
            f.write(_variant(MINIMAL_MILK,
                             **{"fDecay": "0.930", "zoom": "1.000",
                                "wave_r": "0.000", "wave_g": "1.000",
                                "wave_b": "0.000",
                                "per_frame_1": "zoom = 1.00;",
                                "per_frame_2": "rot = 0.05;"}))
        rc_a = dll.auradsp_projectm_load_preset(
            dual_a, dual_a_preset.encode("utf-8"))
        rc_b = dll.auradsp_projectm_load_preset(
            dual_b, dual_b_preset.encode("utf-8"))
        check(rc_a == 0 and rc_b == 0,
              "双实例加载不同预设成功（A=%d B=%d）" % (rc_a, rc_b))

        def grab_interleaved(a_size, b_size, seconds=4.0):
            aw, ah = a_size
            bw, bh = b_size
            a_buf = (ctypes.c_ubyte * (aw * ah * 4))()
            b_buf = (ctypes.c_ubyte * (bw * bh * 4))()
            a_rc = b_rc = -3
            end = time.time() + seconds
            while time.time() < end:
                dll.auradsp_projectm_feed_pcm(dual_a, pcm, frames, 2)
                a_rc = dll.auradsp_projectm_render_pixels(dual_a, a_buf)
                dll.auradsp_projectm_feed_pcm(dual_b, pcm, frames, 2)
                b_rc = dll.auradsp_projectm_render_pixels(dual_b, b_buf)
                time.sleep(0.02)
            return (bytes(a_buf) if a_rc == 0 else b"",
                    bytes(b_buf) if b_rc == 0 else b"", a_rc, b_rc)

        a_frame, b_frame, a_rc, b_rc = grab_interleaved((256, 144),
                                                        (320, 180))
        check(a_rc == 0 and len(a_frame) == 256 * 144 * 4,
              "双实例交错后 A 帧尺寸正确（rc=%d bytes=%d expected=%d）" %
              (a_rc, len(a_frame), 256 * 144 * 4))
        check(b_rc == 0 and len(b_frame) == 320 * 180 * 4,
              "双实例交错后 B 帧尺寸正确（rc=%d bytes=%d expected=%d）" %
              (b_rc, len(b_frame), 320 * 180 * 4))
        a_red, a_green, a_blue = mean_rgb(a_frame)
        b_red, b_green, b_blue = mean_rgb(b_frame)
        print("  NOTE 双实例帧 RGB 均值 A=(%.3f,%.3f,%.3f) B=(%.3f,%.3f,%.3f)" %
              (a_red, a_green, a_blue, b_red, b_green, b_blue))
        check(a_frame and b_frame and a_red > a_green * 1.5 and
              a_red > a_blue * 1.5 and b_green > b_red * 1.5 and
              b_green > b_blue * 1.5,
              "双实例交错帧分别保持 A 红色/B 绿色预设"
              "（A=(%.3f,%.3f,%.3f) B=(%.3f,%.3f,%.3f)）" %
              (a_red, a_green, a_blue, b_red, b_green, b_blue))

        # Invalidate A's last completed frame after B exists. A must publish a
        # fresh frame at the new size through its own context, not reuse stale
        # pixels or render into B's framebuffer.
        rc_resize = dll.auradsp_projectm_resize(dual_a, 288, 162)
        a_resized, b_after_resize, a_rc, b_rc = grab_interleaved(
            (288, 162), (320, 180))
        check(rc_resize == 0 and a_rc == 0 and
              len(a_resized) == 288 * 162 * 4,
              "B 存在后 A 改尺寸发布新帧（resize=%d rc=%d bytes=%d expected=%d）" %
              (rc_resize, a_rc, len(a_resized), 288 * 162 * 4))
        check(b_rc == 0 and len(b_after_resize) == 320 * 180 * 4,
              "A 改尺寸后 B 帧仍正确（rc=%d bytes=%d expected=%d）" %
              (b_rc, len(b_after_resize), 320 * 180 * 4))
        a_resized_red, a_resized_green, a_resized_blue = mean_rgb(a_resized)
        b_resized_red, b_resized_green, b_resized_blue = mean_rgb(b_after_resize)
        check(a_resized and b_after_resize and
              a_resized_red > a_resized_green * 1.5 and
              a_resized_red > a_resized_blue * 1.5 and
              b_resized_green > b_resized_red * 1.5 and
              b_resized_green > b_resized_blue * 1.5,
              "A 改尺寸后 A/B 帧分别保持红色/绿色预设"
              "（A=(%.3f,%.3f,%.3f) B=(%.3f,%.3f,%.3f)）" %
              (a_resized_red, a_resized_green, a_resized_blue,
               b_resized_red, b_resized_green, b_resized_blue))

        dual_a_changed = os.path.join(tmp, "dual_a_changed.milk")
        with open(dual_a_changed, "w", encoding="utf-8") as f:
            f.write(_variant(MINIMAL_MILK,
                             **{"fDecay": "0.900", "zoom": "1.350",
                                "wave_r": "1.000", "wave_g": "0.050",
                                "wave_b": "0.050",
                                "per_frame_1": "zoom = 1.35;",
                                "per_frame_2": "rot = 0.08;"}))
        rc_change = dll.auradsp_projectm_load_preset(
            dual_a, dual_a_changed.encode("utf-8"))
        a_changed, b_after_change, a_rc, b_rc = grab_interleaved(
            (288, 162), (320, 180), seconds=1.5)
        changed_diff = mean_diff(a_resized, a_changed)
        check(rc_change == 0 and a_rc == 0 and
              len(a_changed) == 288 * 162 * 4 and changed_diff > 1.0,
              "B 存在后 A 改预设发布变化新帧"
              "（load=%d rc=%d bytes=%d diff=%.3f）" %
              (rc_change, a_rc, len(a_changed), changed_diff))
        check(b_rc == 0 and len(b_after_change) == 320 * 180 * 4,
              "A 改预设后 B 帧仍正确（rc=%d bytes=%d expected=%d）" %
              (b_rc, len(b_after_change), 320 * 180 * 4))
        a_changed_red, a_changed_green, a_changed_blue = mean_rgb(a_changed)
        b_changed_red, b_changed_green, b_changed_blue = mean_rgb(b_after_change)
        check(a_changed and b_after_change and
              a_changed_red > a_changed_green * 1.5 and
              a_changed_red > a_changed_blue * 1.5 and
              b_changed_green > b_changed_red * 1.5 and
              b_changed_green > b_changed_blue * 1.5,
              "A 改预设后 A/B 帧分别保持红色/绿色预设"
              "（A=(%.3f,%.3f,%.3f) B=(%.3f,%.3f,%.3f)）" %
              (a_changed_red, a_changed_green, a_changed_blue,
               b_changed_red, b_changed_green, b_changed_blue))

        # Per-render scope only: process exit reclaims these contexts. The
        # existing single-instance destroy checks above cover that lifecycle.

    # PM-2（2026-11-30 增量审查）：同步 load_preset 必须有界等待。渲染队列
    # 是全桥单例：先建好 20 个独立实例，再一次性向它们各投递一只慢预设
    # （单只解析实测 ~0.9s，合计 ~19s 堵塞），随即对新实例调同步加载——
    # 修复前 for(;;) 自旋到队列排空才返回 0；修复后应在 10s 超时点
    # 返回 -4。注意投递必须与创建分开两段：create 与渲染线程同步
    # 握手，边建边投会让解析在投递期就被逐个排空（首版夹具实测堵塞
    # 只剩 ~0.9s 即此因）。
    pm2 = dll.auradsp_projectm_create(320, 180, 30.0)
    check(pm2 is not None, "PM-2 实例 create 成功")
    if pm2:
        pm2 = ctypes.c_void_p(pm2)
        blockers = []
        for _ in range(20):
            b = dll.auradsp_projectm_create(64, 64, 30.0)
            if b:
                blockers.append(ctypes.c_void_p(b))
        check(len(blockers) == 20,
              "PM-2 堵塞实例 20 个就绪（实得 %d）" % len(blockers))
        for b in blockers:
            request(slow_path, b)
        started = time.time()
        rc = dll.auradsp_projectm_load_preset(pm2, good.encode("utf-8"))
        elapsed = time.time() - started
        check(rc == -4 and 9.0 <= elapsed < 15.0,
              "PM-2 同步加载队列堵塞时超时返回 -4"
              "（rc=%d elapsed=%.1fs）" % (rc, elapsed))
        # pm2 与 blockers 均不 destroy：队列里仍有未完成任务引用其上下文，
        # 进程退出统一回收（与双实例节同口径）。

    print("smoke_projectm_bridge_runtime: %s" % ("FAIL" if FAILS else "PASS"))
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
