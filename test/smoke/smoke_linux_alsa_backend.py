# -*- coding: utf-8 -*-
"""smoke_linux_alsa_backend — ALSA 专家模式门禁（二期 A3，2026-11-02）。

两半：
  1. 源码不变量（无条件执行）：ALSA 实现文件在位、工厂按
     linuxAudioBackend 分派、AppConfig 三字段与 spawn 注入齐全、
     resolveAlsaDevice 纯函数在 alsa_ffi.dart（out/in 共用单源）。
  2. libasound 活体契约（ctypes 直绑，与 Dart 实现同口径）：
     对 "null" PCM 设备完成 open→hw_params 协商（48k/float32/
     period 256/buffer 2048＝8 periods，L-04 起）→writei 若干块→delay/avail 读数
     →drop+prepare 后续写→close；再打开采集侧 readi 一轮；
     不存在设备 hw:Loopback 应以负码干净失败。
     libasound 缺失时活体半自 SKIP（开发机无 ALSA 不等于产品
     失败）；CI 的 J3 装了 pulseaudio（依赖 libasound），活体
     半在流水线里实跑。
"""
import ctypes
import os
import sys

TEST_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(TEST_DIR)
APP = os.path.join(ROOT, "app", "auradsp_app")

FAILS = []


def check(cond, msg):
    print(("  PASS " if cond else "  FAIL ") + msg)
    if not cond:
        FAILS.append(msg)


def read(rel):
    with open(os.path.join(APP, rel), encoding="utf-8") as f:
        return f.read()


def source_invariants():
    ffi = read("lib/engine/audio_out/alsa_ffi.dart")
    out = read("lib/engine/audio_out/audio_out_alsa.dart")
    inp = read("lib/engine/audio_out/audio_in_alsa.dart")
    factory = read("lib/engine/audio_out/audio_out_factory.dart")
    config = read("lib/core/config.dart")
    core = read("lib/core/state/state_core.dart")
    linux_iso = read("lib/engine/audio_isolate_linux.dart")
    check("alsaOpenNegotiated" in ffi and "resolveAlsaDevice" in ffi,
          "alsa_ffi.dart 提供共享协商段与设备名解析")
    check("class AlsaAudioOut implements AudioOut" in out,
          "audio_out_alsa.dart 实现 AudioOut 端口")
    check("class AlsaAudioIn" in inp, "audio_in_alsa.dart 在位")
    check("linuxBackend == 'alsa'" in factory and "AlsaAudioOut(" in factory,
          "工厂按 linuxAudioBackend 分派 ALSA 实现")
    check(all(k in config for k in
              ("linuxAudioBackend", "alsaOutputDevice", "alsaCaptureDevice")),
          "AppConfig 含 ALSA 三字段")
    check("'linuxAudioBackend': config.linuxAudioBackend" in core,
          "spawn cfg 注入 linuxAudioBackend")
    check("_attachAlsaCapture" in linux_iso and "hw:Loopback" in linux_iso,
          "driver 专家路径直采 hw:Loopback")
    check("alsaMaxStalledRetries" in out and "alsaMaxStalledRetries" in inp,
          "ALSA 读写循环带无进展上限（防设备异常时泵空转）")
    # 2026-12-08 声道协商改版：声道返回码改用专属 chRc 并带逐级回退
    # （8→6→4→2，终失败抛错），原钉的 `rc = lib.hwParamsSetChannels`
    # 字面量随之失效；本钉改钉 chRc 的捕获与校验两构件，意图不变
    # （access/声道谈不拢必须失败，不得静默过关）。
    check("hw_params_set_channels" in ffi and "SetChannels" in ffi
          and "int chRc = lib.hwParamsSetChannels" in ffi
          and "if (chRc < 0)" in ffi,
          "协商校验 access/声道返回码（防帧布局错位静默过关）")
    check("alsaRateMatches" in linux_iso,
          "driver 专家路径校验采集协商率与泵率一致（防变速变调）")
    check("alsa-capture-unavailable" in linux_iso,
          "ALSA 采集失败有专属 note")
    # 全项目审查 DRV-02（2026-11-05）：Linux 输出流死亡必须能累计到
    # 端点死亡判定（旧逻辑只认 WASAPI HRESULT，PA/ALSA 永远凑不齐）。
    # 2026-11-10 细审 R-B 中 2 后机制变更：泵死亡计数改通用口径
    # （任何泵轮异常累计、仅成功轮清零），原 Linux 特判
    # （StateError + 后端名匹配）并入通用计数、不再单独存在
    # ——PA/ALSA 的 StateError 同为泵轮异常、照常累计。本钉
    # 改钉通用机制三构件：无条件累计 / 成功清零 / wasapiLost 出口。
    iso = read("lib/engine/audio_isolate.dart")
    check("audioOutErrRounds++" in iso
          and "audioOutErrRounds = 0; // 成功轮清零" in iso
          and "wasapiLost" in iso,
          "[DRV-02] 泵端点死亡通用计数（异常累计/成功清零/wasapiLost）")
    check("bufferPeriods: 8" in out and "bufferPeriods: 8" in inp,
          "L-04：ALSA 输出/采集均按 8 periods（2048 帧）协商缓冲")
    check("PlatformProfile.isLinux ? 0 : 5" in iso,
          "L-04：Linux 本地输出泵不再额外 sleep 5ms 吃掉缓冲余量")


SND_PCM_STREAM_PLAYBACK = 0
SND_PCM_STREAM_CAPTURE = 1
SND_PCM_ACCESS_RW_INTERLEAVED = 3
SND_PCM_FORMAT_FLOAT_LE = 14


def _negotiate(lib, pcm, period_want, buffer_periods=8):
    size = lib.snd_pcm_hw_params_sizeof()
    params = ctypes.create_string_buffer(size)
    lib.snd_pcm_hw_params_any(pcm, params)
    lib.snd_pcm_hw_params_set_access(pcm, params,
                                     SND_PCM_ACCESS_RW_INTERLEAVED)
    lib.snd_pcm_hw_params_set_format(pcm, params, SND_PCM_FORMAT_FLOAT_LE)
    lib.snd_pcm_hw_params_set_channels(pcm, params, 2)
    rate = ctypes.c_uint32(48000)
    direction = ctypes.c_int32(0)
    lib.snd_pcm_hw_params_set_rate_near(pcm, params, ctypes.byref(rate),
                                        ctypes.byref(direction))
    period = ctypes.c_uint64(period_want)
    lib.snd_pcm_hw_params_set_period_size_near(pcm, params,
                                               ctypes.byref(period),
                                               ctypes.byref(direction))
    buffer = ctypes.c_uint64(period_want * buffer_periods)
    lib.snd_pcm_hw_params_set_buffer_size_near(pcm, params,
                                               ctypes.byref(buffer),
                                               ctypes.byref(direction))
    rc = lib.snd_pcm_hw_params(pcm, params)
    if rc < 0:
        return None
    got_period = ctypes.c_uint64(0)
    lib.snd_pcm_hw_params_get_period_size(params, ctypes.byref(got_period),
                                          ctypes.byref(direction))
    got_buffer = ctypes.c_uint64(0)
    lib.snd_pcm_hw_params_get_buffer_size(params, ctypes.byref(got_buffer))
    return got_period.value, got_buffer.value


def live_contract():
    try:
        lib = ctypes.CDLL("libasound.so.2")
    except OSError:
        print("  SKIP libasound 不存在（活体半跳过）")
        return
    # 全签名（TST1-62）：无 argtypes 时 pcm 指针/size_t 帧数按 C int
    # 传参截断。snd_pcm_uframes_t = unsigned long，sframes_t = long。
    _pcm = ctypes.c_void_p
    _params = ctypes.c_void_p
    _uframes_p = ctypes.POINTER(ctypes.c_ulong)
    _dir_p = ctypes.POINTER(ctypes.c_int)
    lib.snd_pcm_open.restype = ctypes.c_int
    lib.snd_pcm_open.argtypes = [ctypes.POINTER(ctypes.c_void_p),
                                 ctypes.c_char_p, ctypes.c_int, ctypes.c_int]
    lib.snd_pcm_hw_params_sizeof.restype = ctypes.c_size_t
    lib.snd_pcm_hw_params_sizeof.argtypes = []
    lib.snd_pcm_hw_params_any.restype = ctypes.c_int
    lib.snd_pcm_hw_params_any.argtypes = [_pcm, _params]
    lib.snd_pcm_hw_params_set_access.restype = ctypes.c_int
    lib.snd_pcm_hw_params_set_access.argtypes = [_pcm, _params, ctypes.c_int]
    lib.snd_pcm_hw_params_set_format.restype = ctypes.c_int
    lib.snd_pcm_hw_params_set_format.argtypes = [_pcm, _params, ctypes.c_int]
    lib.snd_pcm_hw_params_set_channels.restype = ctypes.c_int
    lib.snd_pcm_hw_params_set_channels.argtypes = [_pcm, _params,
                                                   ctypes.c_uint]
    lib.snd_pcm_hw_params_set_rate_near.restype = ctypes.c_int
    lib.snd_pcm_hw_params_set_rate_near.argtypes = [
        _pcm, _params, ctypes.POINTER(ctypes.c_uint), _dir_p]
    lib.snd_pcm_hw_params_set_period_size_near.restype = ctypes.c_int
    lib.snd_pcm_hw_params_set_period_size_near.argtypes = [
        _pcm, _params, _uframes_p, _dir_p]
    lib.snd_pcm_hw_params_set_buffer_size_near.restype = ctypes.c_int
    lib.snd_pcm_hw_params_set_buffer_size_near.argtypes = [
        _pcm, _params, _uframes_p, _dir_p]
    lib.snd_pcm_hw_params.restype = ctypes.c_int
    lib.snd_pcm_hw_params.argtypes = [_pcm, _params]
    lib.snd_pcm_hw_params_get_period_size.restype = ctypes.c_int
    lib.snd_pcm_hw_params_get_period_size.argtypes = [_params, _uframes_p,
                                                      _dir_p]
    lib.snd_pcm_hw_params_get_buffer_size.restype = ctypes.c_int
    lib.snd_pcm_hw_params_get_buffer_size.argtypes = [_params, _uframes_p]
    lib.snd_pcm_prepare.restype = ctypes.c_int
    lib.snd_pcm_prepare.argtypes = [_pcm]
    lib.snd_pcm_drop.restype = ctypes.c_int
    lib.snd_pcm_drop.argtypes = [_pcm]
    lib.snd_pcm_close.restype = ctypes.c_int
    lib.snd_pcm_close.argtypes = [_pcm]
    lib.snd_pcm_delay.restype = ctypes.c_int
    lib.snd_pcm_delay.argtypes = [_pcm, ctypes.POINTER(ctypes.c_long)]
    lib.snd_pcm_writei.restype = ctypes.c_int64
    lib.snd_pcm_writei.argtypes = [_pcm, ctypes.c_void_p, ctypes.c_ulong]
    lib.snd_pcm_readi.restype = ctypes.c_int64
    lib.snd_pcm_readi.argtypes = [_pcm, ctypes.c_void_p, ctypes.c_ulong]
    lib.snd_strerror.restype = ctypes.c_char_p
    lib.snd_strerror.argtypes = [ctypes.c_int]

    def open_dev(name, stream):
        pcm = ctypes.c_void_p()
        rc = lib.snd_pcm_open(ctypes.byref(pcm), name.encode(), stream, 0)
        return rc, pcm

    rc, pcm = open_dev("null", SND_PCM_STREAM_PLAYBACK)
    check(rc >= 0 and pcm.value, f"open(null, playback) rc={rc}")
    if rc >= 0:
        neg = _negotiate(lib, pcm, 256)
        check(neg is not None, "hw_params 协商成功")
        if neg:
            check(neg[0] == 256 and neg[1] == 2048,
                  f"协商命中 period=256 buffer=2048（实际 {neg}）")
        lib.snd_pcm_prepare(pcm)
        block = (ctypes.c_float * (256 * 2))(*([0.25] * (256 * 2)))
        total = 0
        for _ in range(8):
            w = lib.snd_pcm_writei(pcm, block, 256)
            if w > 0:
                total += w
        check(total == 2048, f"writei 累计 {total} 帧（期望 2048）")
        dly = ctypes.c_int64(-1)
        lib.snd_pcm_delay(pcm, ctypes.byref(dly))
        check(0 <= dly.value <= 2048, f"delay 读数 {dly.value} 在界内")
        lib.snd_pcm_drop(pcm)
        lib.snd_pcm_prepare(pcm)
        w = lib.snd_pcm_writei(pcm, block, 256)
        check(w == 256, "drop+prepare 后续写成功")
        lib.snd_pcm_close(pcm)

    rc, cap = open_dev("null", SND_PCM_STREAM_CAPTURE)
    check(rc >= 0 and cap.value, f"open(null, capture) rc={rc}")
    if rc >= 0:
        _negotiate(lib, cap, 256)
        lib.snd_pcm_prepare(cap)
        buf = (ctypes.c_float * (256 * 2))()
        r = lib.snd_pcm_readi(cap, buf, 256)
        check(r == 256, f"readi 读满 {r} 帧")
        lib.snd_pcm_close(cap)

    rc, miss = open_dev("hw:Loopback", SND_PCM_STREAM_PLAYBACK)
    if rc >= 0 and miss.value:
        # 真机/已加载模块环境：打开成功同样合法，关掉即可。
        lib.snd_pcm_close(miss)
        print("  PASS hw:Loopback 可打开（snd-aloop 已加载）")
    else:
        err = lib.snd_strerror(rc)
        check(rc < 0 and bool(err), f"缺设备干净失败 rc={rc} {err}")


def main():
    source_invariants()
    live_contract()
    print("smoke_linux_alsa_backend: " + ("FAIL" if FAILS else "PASS"))
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
