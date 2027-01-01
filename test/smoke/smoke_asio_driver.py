"""smoke_asio_driver.py — AuraDSP 自研虚拟 ASIO 驱动 (auraasio_driver.dll) 冒烟验收

依据：docs/adr/ADR-008-asio-driver-identity-and-architecture.md
验收标准：
  1. auraasio_driver.dll 存在，PE 导出表包含 DllCanUnloadNow, DllGetClassObject,
     DllRegisterServer, DllUnregisterServer。
  2. 进程内 COM 握手：直接通过 DllGetClassObject 创建 IASIO 接口实例，验证纯净现代 COM 契约。
  3. IASIO 能力协商：
     - init 成功
     - getDriverName 返回 "AuraDSP Driver"（Steinberg 商标合规定名）
     - getDriverVersion 返回 1
     - getChannels 返回 (2, 2)（立体声 In/Out）
     - getBufferSize 返回 (64, 2048, 256, -1)（支持 2 的幂次阶跃）
     - getSampleRate / setSampleRate 契约自洽
     - canSampleRate 正确甄别 44.1k/48k/96k/192k 与非法采样率
     - getChannelInfo 返回 Float32LSB 格式与正规声道名
  4. 实时双缓冲与时钟驱动（Phase 1 动态验证）：
     - createBuffers 成功分配 64 字节对齐双缓冲地址
     - start 启动 MMCSS 高精度时钟泵，在 100ms 内收到 ~19 次 bufferSwitch 回调
     - stop 干净停止时钟，disposeBuffers 释放双缓冲
  5. 注册表与系统探测（若具备管理员权限则全量往返验证，非管理员记 note 跳过系统变异）。
     档位/参数块/驱动注册一律先快照、finally 还原原值（TST1-15）：
     异常、超时、断言失败都不得把用户档位或既有注册留在改后状态。
"""

import ctypes
from ctypes import wintypes
import math
import os
import struct
import subprocess
import sys
import time
import winreg

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL_PATH = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers', 'out', 'Release', 'auraasio_driver.dll')
PROBE_EXE = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers', 'out', 'Release', 'asio_probe.exe')

FAIL = []

def check(name, cond, detail=''):
    status = 'PASS  ' if cond else 'FAIL  '
    msg = status + name + (('  ' + detail) if (detail and not cond) else '')
    print(msg)
    if not cond:
        FAIL.append(name)

# GUID 结构定义
class GUID(ctypes.Structure):
    _fields_ = [
        ('Data1', wintypes.DWORD),
        ('Data2', wintypes.WORD),
        ('Data3', wintypes.WORD),
        ('Data4', wintypes.BYTE * 8)
    ]

# {4B617572-6144-5350-4153-494F44727631}
CLSID_AuraAsioDriver = GUID(
    0x4B617572, 0x6144, 0x5350,
    (wintypes.BYTE * 8)(0x41, 0x53, 0x49, 0x4F, 0x44, 0x72, 0x76, 0x31)
)

IID_IClassFactory = GUID(
    0x00000001, 0x0000, 0x0000,
    (wintypes.BYTE * 8)(0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46)
)

# 最小 PE 导出表解析
def pe_exports(path):
    with open(path, 'rb') as f:
        data = f.read()
    if data[0:2] != b'MZ':
        return set()
    pe_off = struct.unpack('<I', data[0x3C:0x40])[0]
    if data[pe_off:pe_off + 4] != b'PE\x00\x00':
        return set()
    num_sec = struct.unpack('<H', data[pe_off + 6:pe_off + 8])[0]
    opt_off = pe_off + 24
    if struct.unpack('<H', data[opt_off:opt_off + 2])[0] != 0x20B:
        return set()
    opt_size = struct.unpack('<H', data[pe_off + 20:pe_off + 22])[0]
    secoff = opt_off + opt_size
    secs = []
    for i in range(num_sec):
        o = secoff + i * 40
        vsz, vaddr, rawsz, rawptr = struct.unpack('<IIII', data[o + 8:o + 24])
        secs.append((vaddr, max(vsz, rawsz), rawptr))

    def raw(rva):
        for vaddr, span, rawptr in secs:
            if vaddr <= rva < vaddr + span:
                return rawptr + (rva - vaddr)
        return None

    def try_base(dd_off):
        exp_rva = struct.unpack('<I', data[dd_off:dd_off + 4])[0]
        base = raw(exp_rva)
        if base is None:
            return None
        n_names = struct.unpack('<I', data[base + 24:base + 28])[0]
        if not (0 < n_names <= 512):
            return None
        addr_names = struct.unpack('<I', data[base + 32:base + 36])[0]
        names = set()
        for i in range(n_names):
            p = raw(addr_names + i * 4)
            if p is None:
                return None
            rva = struct.unpack('<I', data[p:p + 4])[0]
            q = raw(rva)
            if q is None:
                return None
            end = data.find(b'\x00', q)
            if end < 0 or end - q > 256:
                return None
            try:
                nm = data[q:end].decode('ascii')
            except UnicodeDecodeError:
                return None
            if not nm or not all(c.isprintable() or c == '_' for c in nm):
                return None
            names.add(nm)
        return names

    for dd_off in (opt_off + opt_size - 128, opt_off + 96):
        names = try_base(dd_off)
        if names:
            return names
    return set()

print('== smoke_asio_driver ==')

# 1. 检查文件与导出
check('auraasio_driver.dll exists', os.path.exists(DLL_PATH), DLL_PATH)
if not os.path.exists(DLL_PATH):
    print('ASIO DRIVER FAILURES:', FAIL)
    sys.exit(1)

exps = pe_exports(DLL_PATH)
for fn in ('DllCanUnloadNow', 'DllGetClassObject', 'DllRegisterServer', 'DllUnregisterServer'):
    check('exports %s' % fn, fn in exps)

# 2. 进程内 COM 握手与能力协商
dll = ctypes.OleDLL(DLL_PATH)
dll.DllGetClassObject.argtypes = [ctypes.POINTER(GUID),
                                  ctypes.POINTER(GUID),
                                  ctypes.POINTER(ctypes.c_void_p)]
dll.DllGetClassObject.restype = ctypes.c_long

# 首实例段期望档位 2：先保存环境档位并钉 2（旧实现直接读环境值，
# 环境为 8 时首检必红——2026-12-02 修正；文末按 _saved_ch 还原，
# 与 6/8 档位段共用同一份保存）。
REG_PATH = r'SOFTWARE\AuraDSP\AsioDriver'
try:
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, REG_PATH) as _k:
        _reg_key_existed = True
        try:
            _saved_ch = winreg.QueryValueEx(_k, 'Channels')  # (值, 类型)
        except OSError:
            _saved_ch = None
except OSError:
    _reg_key_existed = False
    _saved_ch = None


def _restore_tier():
    """finally 还原 Channels 档位原值/原类型（或删除冒烟新建的键）。"""
    if _saved_ch is not None:
        with winreg.CreateKey(winreg.HKEY_CURRENT_USER, REG_PATH) as _k:
            winreg.SetValueEx(_k, 'Channels', 0, _saved_ch[1], _saved_ch[0])
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, REG_PATH) as _k:
            now = winreg.QueryValueEx(_k, 'Channels')
        if now != _saved_ch:
            raise RuntimeError(
                'Channels tier restore mismatch: %r != %r' % (now, _saved_ch))
    elif _reg_key_existed:
        with winreg.CreateKey(winreg.HKEY_CURRENT_USER, REG_PATH) as _k:
            try:
                winreg.DeleteValue(_k, 'Channels')
            except OSError:
                pass
    else:
        # 键为冒烟新建：先删档位值，仅当无外来值/子键时才删键，
        # 不连带清掉运行期间他人写入的内容。
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, REG_PATH,
                                0, winreg.KEY_ALL_ACCESS) as _k:
                try:
                    winreg.DeleteValue(_k, 'Channels')
                except OSError:
                    pass
                n_sub, n_val, _ = winreg.QueryInfoKey(_k)
            if n_sub == 0 and n_val == 0:
                winreg.DeleteKey(winreg.HKEY_CURRENT_USER, REG_PATH)
        except OSError:
            pass


def _restore_params_block():
    """finally 还原参数块：发布运行前快照（或中性基线）并关句柄。

    参数块辅助函数在 try 内定义；本函数只经 globals 取用，try
    在定义前异常时安全空转。"""
    buf = globals().get('_params_buf')
    publish = globals().get('params_publish')
    if buf is not None and publish is not None:
        original = globals().get('_params_original')
        if original is not None:
            publish(original[0], original[1], original[2],
                    raw_str=(original[3], original[4], original[5]))
        else:
            publish('bass.enable=0;bass.gain=0.0;post.gain=0.0;'
                    'channels.mode=0;channels.upmix_fill=0', 0)
    view = globals().get('_params_view')
    handle = globals().get('_params_handle')
    kernel32 = globals().get('_kernel32')
    if kernel32 is not None:
        if view:
            kernel32.UnmapViewOfFile(ctypes.c_void_p(view))
        if handle:
            kernel32.CloseHandle(ctypes.c_void_p(handle))
    globals()['_params_buf'] = None
    globals()['_params_view'] = None
    globals()['_params_handle'] = None


def _abort():
    # COM 握手/init/createBuffers 失败后继续解引用空 vtbl 只会崩
    # 并掩盖真因；立即中止，外层 finally 仍还原档位/参数块。
    print('ASIO DRIVER FAILURES:', FAIL)
    sys.exit(1)


with winreg.CreateKey(winreg.HKEY_CURRENT_USER, REG_PATH) as _k:
    winreg.SetValueEx(_k, 'Channels', 0, winreg.REG_DWORD, 2)

try:

    pFactory = ctypes.c_void_p()
    hr = dll.DllGetClassObject(ctypes.byref(CLSID_AuraAsioDriver), ctypes.byref(IID_IClassFactory), ctypes.byref(pFactory))
    check('DllGetClassObject(CLSID_AuraAsioDriver) S_OK',
          hr == 0 and bool(pFactory.value), f'hr={hex(hr)}')
    if hr != 0 or not pFactory.value:
        _abort()

    pVtbl = ctypes.cast(pFactory.value, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p)))[0]
    CreateInstanceFunc = ctypes.WINFUNCTYPE(
        ctypes.c_long, ctypes.c_void_p, ctypes.c_void_p, ctypes.POINTER(GUID), ctypes.POINTER(ctypes.c_void_p)
    )(pVtbl[3])

    pAsio = ctypes.c_void_p()
    hr = CreateInstanceFunc(pFactory.value, None, ctypes.byref(CLSID_AuraAsioDriver), ctypes.byref(pAsio))
    check('IClassFactory::CreateInstance S_OK',
          hr == 0 and bool(pAsio.value), f'hr={hex(hr)}')
    if hr != 0 or not pAsio.value:
        _abort()

    pAsioVtbl = ctypes.cast(pAsio.value, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p)))[0]

    # 3. IASIO 方法逐项验收
    # 3: init
    InitFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.c_void_p)(pAsioVtbl[3])
    init_ok = InitFunc(pAsio.value, None)
    check('IASIO::init returned true', init_ok == 1)
    if init_ok != 1:
        _abort()

    # 4: getDriverName
    GetNameFunc = ctypes.WINFUNCTYPE(None, ctypes.c_void_p, ctypes.c_char_p)(pAsioVtbl[4])
    name_buf = ctypes.create_string_buffer(32)
    GetNameFunc(pAsio.value, name_buf)
    driver_name = name_buf.value.decode('ascii')
    check('IASIO::getDriverName is "AuraDSP Driver"', driver_name == 'AuraDSP Driver', driver_name)

    # 5: getDriverVersion
    GetVerFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p)(pAsioVtbl[5])
    ver = GetVerFunc(pAsio.value)
    check('IASIO::getDriverVersion >= 1', ver >= 1, f'ver={ver}')

    # 9: getChannels
    GetChannelsFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.POINTER(ctypes.c_long), ctypes.POINTER(ctypes.c_long))(pAsioVtbl[9])
    num_in = ctypes.c_long()
    num_out = ctypes.c_long()
    res_ch = GetChannelsFunc(pAsio.value, ctypes.byref(num_in), ctypes.byref(num_out))
    check('IASIO::getChannels returns (2, 2)', res_ch == 0 and num_in.value == 2 and num_out.value == 2,
          f'in={num_in.value}, out={num_out.value}')

    # 10: getLatencies
    GetLatFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.POINTER(ctypes.c_long), ctypes.POINTER(ctypes.c_long))(pAsioVtbl[10])
    in_lat = ctypes.c_long()
    out_lat = ctypes.c_long()
    res_lat = GetLatFunc(pAsio.value, ctypes.byref(in_lat), ctypes.byref(out_lat))
    check('IASIO::getLatencies returns OK', res_lat == 0 and in_lat.value > 0 and out_lat.value > 0)

    # 11: getBufferSize
    GetBufFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.POINTER(ctypes.c_long), ctypes.POINTER(ctypes.c_long), ctypes.POINTER(ctypes.c_long), ctypes.POINTER(ctypes.c_long))(pAsioVtbl[11])
    b_min, b_max, b_pref, b_gran = ctypes.c_long(), ctypes.c_long(), ctypes.c_long(), ctypes.c_long()
    res_buf = GetBufFunc(pAsio.value, ctypes.byref(b_min), ctypes.byref(b_max), ctypes.byref(b_pref), ctypes.byref(b_gran))
    check('IASIO::getBufferSize returns (64, 2048, 256, -1)',
          res_buf == 0 and b_min.value == 64 and b_max.value == 2048 and b_pref.value == 256 and b_gran.value == -1,
          f'min={b_min.value}, max={b_max.value}, pref={b_pref.value}, gran={b_gran.value}')

    # 12 & 13 & 14: Sample rate handling
    CanSrFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.c_double)(pAsioVtbl[12])
    GetSrFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.POINTER(ctypes.c_double))(pAsioVtbl[13])
    SetSrFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.c_double)(pAsioVtbl[14])

    check('IASIO::canSampleRate accepts standard rates',
          CanSrFunc(pAsio.value, 44100.0) == 0 and
          CanSrFunc(pAsio.value, 48000.0) == 0 and
          CanSrFunc(pAsio.value, 96000.0) == 0 and
          CanSrFunc(pAsio.value, 192000.0) == 0)
    check('IASIO::canSampleRate rejects non-standard rate', CanSrFunc(pAsio.value, 11025.0) != 0)

    sr = ctypes.c_double()
    res_sr = GetSrFunc(pAsio.value, ctypes.byref(sr))
    check('IASIO::getSampleRate default is 48000.0',
          res_sr == 0 and sr.value == 48000.0, f'rc={res_sr} sr={sr.value}')

    check('IASIO::setSampleRate 96000 OK', SetSrFunc(pAsio.value, 96000.0) == 0)
    res_sr = GetSrFunc(pAsio.value, ctypes.byref(sr))
    check('IASIO::getSampleRate now 96000.0',
          res_sr == 0 and sr.value == 96000.0, f'rc={res_sr} sr={sr.value}')
    check('IASIO::setSampleRate back to 48000 OK',
          SetSrFunc(pAsio.value, 48000.0) == 0)

    # 18: getChannelInfo
    class ASIOChannelInfo(ctypes.Structure):
        _fields_ = [
            ('channel', ctypes.c_long),
            ('isInput', ctypes.c_long),
            ('isActive', ctypes.c_long),
            ('channelGroup', ctypes.c_long),
            ('type', ctypes.c_long),
            ('name', ctypes.c_char * 32)
        ]

    GetChInfoFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.POINTER(ASIOChannelInfo))(pAsioVtbl[18])
    ci = ASIOChannelInfo(0, 0, 0, 0, 0, b'')
    res_ci = GetChInfoFunc(pAsio.value, ctypes.byref(ci))
    # ASIOSTFloat32LSB is 19
    check('IASIO::getChannelInfo(Out 0) format is Float32LSB (19)',
          res_ci == 0 and ci.type == 19 and ci.name.decode('ascii').startswith('Out 1'),
          f'type={ci.type}, name={ci.name.decode("ascii")}')

    # 4. 双缓冲与时钟泵线程测试
    class ASIOBufferInfo(ctypes.Structure):
        _fields_ = [
            ('isInput', ctypes.c_long),
            ('channelNum', ctypes.c_long),
            ('buffers', ctypes.c_void_p * 2)
        ]

    BufferSwitchProto = ctypes.WINFUNCTYPE(None, ctypes.c_long, ctypes.c_long)
    SampleRateChangeProto = ctypes.WINFUNCTYPE(None, ctypes.c_double)
    AsioMessageProto = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_long, ctypes.c_long, ctypes.c_void_p, ctypes.POINTER(ctypes.c_double))
    BufferSwitchTimeInfoProto = ctypes.WINFUNCTYPE(ctypes.c_void_p, ctypes.c_void_p, ctypes.c_long, ctypes.c_long)

    class ASIOCallbacks(ctypes.Structure):
        _fields_ = [
            ('bufferSwitch', BufferSwitchProto),
            ('sampleRateDidChange', SampleRateChangeProto),
            ('asioMessage', AsioMessageProto),
            ('bufferSwitchTimeInfo', BufferSwitchTimeInfoProto)
        ]

    # 诊断 Future 选择子（只读；2026-11-22 审查 N5 裁定保留）。
    # 控制类选择子（SetBypass/GetBypass/SetParam/GetParam/
    # ApplyParamsString/SetChannels/GetChannels）已删除——控制面
    # 走参数块（生产 App 同一通道，见下方 params_publish）。
    kAuraAsioFutureGetWasapiRenderedFrames = 0x41555201
    kAuraAsioFutureGetWasapiTargetRate      = 0x41555202
    kAuraAsioFutureIsWasapiOpen             = 0x41555203
    kAuraAsioFutureIsDspLoaded              = 0x41555210
    kAuraAsioFutureGetDspProcessedFrames    = 0x41555216
    kAuraAsioFutureCopyLastOutputBlock      = 0x41555217

    class AuraAsioBlockCopy(ctypes.Structure):
        _fields_ = [
            ('outL', ctypes.POINTER(ctypes.c_float)),
            ('outR', ctypes.POINTER(ctypes.c_float)),
            ('maxSamples', ctypes.c_long),
            ('copiedSamples', ctypes.c_long)
        ]

    FutureFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.c_long, ctypes.c_void_p)(pAsioVtbl[22])

    # ---- 参数块（S4 生产控制面）：本冒烟扮演 App 写者 ----
    # 布局与 AsioDriverShared.h 的 AsioDriverParamsBlock 逐字对齐：
    # magic@0 version@4 seq@8 bypass@12 payloadBytes@16 mute@20，
    # payload@64（NUL 结尾 UTF-8 参数串，cap 8127），v4 字符串槽从
    # 8192 起（6 槽，见 AsioDriverShared.h）。写序与 Dart 发布者一致：
    # v2 奇偶 seqlock：seq 奇数开窗 -> 写载荷/字节数/bypass/mute ->
    # seq 偶数发布（驱动以稳定偶数 seq 变化为应用触发）。驱动只
    # Open 不 Create，本冒烟负责创建。
    _kernel32 = ctypes.WinDLL('kernel32', use_last_error=True)
    _kernel32.CreateFileMappingW.argtypes = [
        ctypes.c_void_p, ctypes.c_void_p, ctypes.c_ulong,
        ctypes.c_ulong, ctypes.c_ulong, ctypes.c_wchar_p]
    _kernel32.CreateFileMappingW.restype = ctypes.c_void_p
    _kernel32.MapViewOfFile.argtypes = [
        ctypes.c_void_p, ctypes.c_ulong, ctypes.c_ulong,
        ctypes.c_ulong, ctypes.c_size_t]
    _kernel32.MapViewOfFile.restype = ctypes.c_void_p
    _kernel32.OpenFileMappingW.argtypes = [
        ctypes.c_ulong, ctypes.c_bool, ctypes.c_wchar_p]
    _kernel32.OpenFileMappingW.restype = ctypes.c_void_p
    _kernel32.UnmapViewOfFile.argtypes = [ctypes.c_void_p]
    _kernel32.UnmapViewOfFile.restype = ctypes.c_bool
    _kernel32.CloseHandle.argtypes = [ctypes.c_void_p]
    _kernel32.CloseHandle.restype = ctypes.c_bool
    _PARAMS_MAGIC = 0x50444141  # 'AADP'
    _STR_SLOT_IDS = ['eq.curve', 'arbmag.string', 'liveprog.code',
                     'liveprogmc.code', 'convolver.ir.path', 'ddc.load']
    _STR_SLOT_CAPS = [4096, 262144, 4194304, 4194304, 4096, 4096]
    _STR_SLOT_OFFSETS = [8192, 12288, 274432, 1323008, 2371584, 2375680]
    _params_buf = None
    _params_view = None
    _params_handle = None
    _params_original = None  # (payload, bypass, mute, str_mask, str_lens, str_slots)
    _params_seq = [0]
    _params_err = [0]

    def params_ensure():
        global _params_buf, _params_view, _params_handle, _params_original
        if _params_buf is not None:
            return True
        h = _kernel32.CreateFileMappingW(ctypes.c_void_p(-1), None, 0x04, 0, 4194304,
                                         'Local\\AuraDSP_AsioDriverParams')
        if not h:
            _params_err[0] = ctypes.get_last_error()
            return False
        already = ctypes.get_last_error() == 183  # ERROR_ALREADY_EXISTS
        view = _kernel32.MapViewOfFile(ctypes.c_void_p(h), 0x000F001F,
                                       0, 0, 4194304)
        if not view:
            _params_err[0] = ctypes.get_last_error()
            _kernel32.CloseHandle(ctypes.c_void_p(h))
            return False
        _params_handle = h
        _params_view = view
        _params_buf = (ctypes.c_char * 4194304).from_address(view)
        if not already:
            ctypes.memset(view, 0, 4194304)
            struct.pack_into('<II', _params_buf, 0, _PARAMS_MAGIC, 5)
            _params_original = None
            return True
        # 撞上既有块：先验块头再写。magic/version 不符说明不是
        # 本协议的块（或版本已演进），拒绝劫持写入、判 FAIL，
        # 不得按旧号继续发布（TST1-15/47 相邻硬化）。
        magic, version = struct.unpack_from('<II', _params_buf, 0)
        if magic != _PARAMS_MAGIC or version != 5:
            _params_err[0] = -1
            _restore_params_block()
            return False
        # seq 奇数 = 他人正在发布：等其落偶再快照，避免撕裂读与
        # 奇偶反转；超时仍奇则拒绝写入。
        for _ in range(100):
            seq = struct.unpack_from('<i', _params_buf, 8)[0]
            if seq % 2 == 0:
                break
            time.sleep(0.01)
        else:
            _params_err[0] = -2
            _restore_params_block()
            return False
        # TST1-16：即使落到偶 seq，也不能假定没有活跃写者——运行中的
        # App 会持续发布。无我方写入的短观察窗内若 seq 变化，说明存在
        # 活跃写者，拒绝接管该段（不隔离、不改写），避免与生产 App 抢写
        # 造成假红假绿。只有观察窗内 seq 恒定才认领。
        for _ in range(5):
            time.sleep(0.02)
            if struct.unpack_from('<i', _params_buf, 8)[0] != seq:
                _params_err[0] = -4
                _restore_params_block()
                return False
        _params_seq[0] = seq
        bypass, payload_bytes, mute = struct.unpack_from(
            '<iIi', _params_buf, 12)
        if not 0 <= payload_bytes <= 8127:
            _params_err[0] = -3
            _restore_params_block()
            return False
        payload = bytes(_params_buf[64:64 + payload_bytes])
        str_mask = struct.unpack_from('<I', _params_buf, 32)[0]
        str_lens = [struct.unpack_from('<I', _params_buf, 36 + 4 * s)[0]
                    for s in range(len(_STR_SLOT_IDS))]
        str_slots = [bytes(_params_buf[off:off + cap])
                     for off, cap in zip(_STR_SLOT_OFFSETS, _STR_SLOT_CAPS)]
        _params_original = (payload, bypass, mute, str_mask, str_lens, str_slots)
        return True

    def params_publish(payload, bypass, mute=0, strings=None, raw_str=None):
        # v2 奇偶 seqlock（与生产 App 发布器同协议）：seq 先置奇（写入
        # 窗）-> 写载荷/字节数/bypass/mute/字符串槽 -> seq 置偶（稳定发布）。
        # 旧 v1 写法（写毕 seq+1、块头 version=1）自参数块 v2 迁移起被
        # 驱动整体拒绝——2026-12-02 本冒烟按此修正，下方 DSP 段才真正
        # 行使参数通道（此前 bypass=1 的 PASS 是驱动默认值的假绿）。
        if not params_ensure():
            raise RuntimeError(
                'params block unavailable err=%d' % _params_err[0])
        data = payload if isinstance(payload, bytes) \
            else payload.encode('utf-8')
        if len(data) > 8127:
            raise ValueError('params payload too long: %d' % len(data))
        str_updates = {}
        if strings is not None:
            for s, sid in enumerate(_STR_SLOT_IDS):
                if sid not in strings:
                    continue
                text = strings[sid]
                raw = text.encode('utf-8') if isinstance(text, str) \
                    else bytes(text)
                cap = _STR_SLOT_CAPS[s]
                if len(raw) > cap - 1:
                    end = cap - 1
                    while end > 0 and (raw[end] & 0xC0) == 0x80:
                        end -= 1
                    raw = raw[:end]
                str_updates[s] = raw

        def _bump_seq():
            # 有符号 32 位回绕保持奇偶：seq 恒为偶数发布点 +1/-1。
            v = (_params_seq[0] + 1) & 0xFFFFFFFF
            _params_seq[0] = v - 0x100000000 if v >= 0x80000000 else v
            struct.pack_into('<i', _params_buf, 8, _params_seq[0])

        _bump_seq()
        ctypes.memmove(ctypes.addressof(_params_buf) + 64, data + b'\x00', len(data) + 1)
        struct.pack_into('<I', _params_buf, 16, len(data))
        struct.pack_into('<i', _params_buf, 12, bypass)
        struct.pack_into('<i', _params_buf, 20, mute)
        if raw_str is not None:
            mask, lens, slots = raw_str
            for s, (off, cap) in enumerate(zip(_STR_SLOT_OFFSETS, _STR_SLOT_CAPS)):
                struct.pack_into('<I', _params_buf, 36 + 4 * s, lens[s])
                ctypes.memmove(ctypes.addressof(_params_buf) + off,
                               slots[s], cap)
            struct.pack_into('<I', _params_buf, 32, mask)
        elif strings is not None:
            mask = struct.unpack_from('<I', _params_buf, 32)[0]
            for s, raw in str_updates.items():
                off = _STR_SLOT_OFFSETS[s]
                ctypes.memmove(ctypes.addressof(_params_buf) + off,
                               raw + b'\x00', len(raw) + 1)
                struct.pack_into('<I', _params_buf, 36 + 4 * s, len(raw))
                mask |= (1 << s)
            struct.pack_into('<I', _params_buf, 32, mask)
        _bump_seq()

    def _telemetry_read(offset, fmt):
        h = _kernel32.OpenFileMappingW(
            0x0004, False, 'Local\\AuraDSP_AsioDriverTelemetry')
        if not h:
            return None
        try:
            view = _kernel32.MapViewOfFile(ctypes.c_void_p(h), 0x0004,
                                           0, 0, 4096)
            if not view:
                return None
            try:
                buf = (ctypes.c_char * 4096).from_address(view)
                if struct.unpack_from('<I', buf, 0)[0] != 0x54444141:
                    return None  # 'AADT' magic 不符
                return struct.unpack_from(fmt, buf, offset)[0]
            finally:
                _kernel32.UnmapViewOfFile(ctypes.c_void_p(view))
        finally:
            _kernel32.CloseHandle(ctypes.c_void_p(h))

    def telemetry_u32(offset):
        return _telemetry_read(offset, '<I')

    def telemetry_f32(offset):
        return _telemetry_read(offset, '<f')

    def telemetry_floats(offset, count):
        h = _kernel32.OpenFileMappingW(
            0x0004, False, 'Local\\AuraDSP_AsioDriverTelemetry')
        if not h:
            return None
        try:
            view = _kernel32.MapViewOfFile(ctypes.c_void_p(h), 0x0004,
                                           0, 0, 4096)
            if not view:
                return None
            try:
                buf = (ctypes.c_char * 4096).from_address(view)
                if struct.unpack_from('<I', buf, 0)[0] != 0x54444141:
                    return None
                return [struct.unpack_from('<f', buf, offset + 4 * i)[0]
                        for i in range(count)]
            finally:
                _kernel32.UnmapViewOfFile(ctypes.c_void_p(view))
        finally:
            _kernel32.CloseHandle(ctypes.c_void_p(h))


    switch_count = 0
    test_mode = 'sine'
    test_dc_val = 0.1

    def py_buffer_switch(idx, direct):
        global switch_count
        switch_count += 1
        # 模拟 DAW：向当前选中的输出缓冲区写入音频信号
        ptr_l = buf_infos[2].buffers[idx]
        ptr_r = buf_infos[3].buffers[idx]
        if ptr_l and ptr_r:
            arr_t = ctypes.c_float * 256
            buf_l = arr_t.from_address(ptr_l)
            buf_r = arr_t.from_address(ptr_r)
            if test_mode == 'sine':
                for i in range(256):
                    s = 0.2 * math.sin(2.0 * math.pi * 440.0 * (switch_count * 256 + i) / 48000.0)
                    buf_l[i] = s
                    buf_r[i] = s
            elif test_mode == 'dc':
                for i in range(256):
                    buf_l[i] = test_dc_val
                    buf_r[i] = test_dc_val

    cb_switch = BufferSwitchProto(py_buffer_switch)
    cb_sr = SampleRateChangeProto(lambda sr: None)
    cb_msg = AsioMessageProto(lambda s, v, m, o: 0)

    callbacks = ASIOCallbacks(cb_switch, cb_sr, cb_msg, BufferSwitchTimeInfoProto())

    buf_infos = (ASIOBufferInfo * 4)(
        ASIOBufferInfo(1, 0, (ctypes.c_void_p * 2)()),
        ASIOBufferInfo(1, 1, (ctypes.c_void_p * 2)()),
        ASIOBufferInfo(0, 0, (ctypes.c_void_p * 2)()),
        ASIOBufferInfo(0, 1, (ctypes.c_void_p * 2)())
    )

    CreateBuffersFunc = ctypes.WINFUNCTYPE(
        ctypes.c_long, ctypes.c_void_p, ctypes.POINTER(ASIOBufferInfo), ctypes.c_long, ctypes.c_long, ctypes.POINTER(ASIOCallbacks)
    )(pAsioVtbl[19])

    res_create = CreateBuffersFunc(pAsio.value, buf_infos, 4, 256, ctypes.byref(callbacks))
    check('IASIO::createBuffers S_OK', res_create == 0)
    all_bufs_valid = all(bool(buf_infos[i].buffers[0] and buf_infos[i].buffers[1]) for i in range(4))
    check('IASIO double-buffers allocated non-null', all_bufs_valid)
    if res_create != 0 or not all_bufs_valid:
        _abort()

    StartFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p)(pAsioVtbl[7])
    StopFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p)(pAsioVtbl[8])
    DisposeFunc = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p)(pAsioVtbl[20])

    _block_ok = params_ensure()
    if _block_ok:
        check('params block writer ready (smoke acts as App writer)', True)
    elif _params_err[0] == 5:  # ERROR_ACCESS_DENIED
        # 2026-12-02 起参数块在 Local\ 命名空间（App/DAW 同会话用户
        # 进程创建，Global\ 只许服务/管理员令牌——定罪见
        # AsioDriverShared.h），本冒烟同进程创建应恒成功；仍被拒
        # （err 5）属环境异常，相关段落按 NOTE 跳过（与文末非管理员
        # 跳过注册往返同例）。
        print('NOTE params block unavailable: Local namespace access denied '
              '(abnormal environment); params-block sections skipped here')
    else:
        check('params block writer ready (smoke acts as App writer)', False,
              f'params block err={_params_err[0]} '
              '(-1=header magic/version mismatch, -2=seq stuck odd, '
              '-3=payloadBytes out of range, -4=active external writer, '
              'else Win32 error)')
    check('IASIO::start S_OK', StartFunc(pAsio.value) == 0)

    # 256 采样 @ 48kHz = 5.333ms / 块；100ms 应收到 18~20 次回调
    time.sleep(0.1)
    pump_ok = (15 <= switch_count <= 25)
    check(f'Audio pump active: received {switch_count} switches in 100ms (expected ~19)', pump_ok)

    # Phase 2：验证 WASAPI 直通汇状态与渲染帧数
    ASE_SUCCESS = 0x3f4847a0

    def copy_block(instance, blk, label):
        # 每次拷贝前清零目标并复位 copiedSamples，查 rc 与拷贝数：
        # 失败时峰值读到的是 0（断言变红），不是上一块陈旧数据
        # 冒充本块结果（TST1-47）。
        for ptr in (blk.outL, blk.outR):
            ctypes.memset(ctypes.cast(ptr, ctypes.c_void_p).value,
                          0, blk.maxSamples * ctypes.sizeof(ctypes.c_float))
        blk.copiedSamples = 0
        rc = FutureFunc(instance, kAuraAsioFutureCopyLastOutputBlock,
                        ctypes.byref(blk))
        check('CopyLastOutputBlock (%s) ASE_SUCCESS & copied==256' % label,
              rc == ASE_SUCCESS and blk.copiedSamples == 256,
              f'rc={hex(rc)} copied={blk.copiedSamples}')
        return rc == ASE_SUCCESS and blk.copiedSamples == 256

    is_wasapi_open = ctypes.c_long(0)
    res_open = FutureFunc(pAsio.value, kAuraAsioFutureIsWasapiOpen, ctypes.byref(is_wasapi_open))
    check('IASIO::future(kAuraAsioFutureIsWasapiOpen) ASE_SUCCESS', res_open == ASE_SUCCESS)

    target_rate = ctypes.c_double(0.0)
    res_tr = FutureFunc(pAsio.value, kAuraAsioFutureGetWasapiTargetRate, ctypes.byref(target_rate))
    check('IASIO::future(kAuraAsioFutureGetWasapiTargetRate) ASE_SUCCESS', res_tr == ASE_SUCCESS)

    rendered_frames = ctypes.c_uint64(0)
    res_rf = FutureFunc(pAsio.value, kAuraAsioFutureGetWasapiRenderedFrames, ctypes.byref(rendered_frames))
    check('IASIO::future(kAuraAsioFutureGetWasapiRenderedFrames) ASE_SUCCESS', res_rf == ASE_SUCCESS)

    check('Phase 2 WASAPI open flag is 0/1 and target rate sane',
          is_wasapi_open.value in (0, 1)
          and math.isfinite(target_rate.value)
          and target_rate.value >= 0.0,
          f'open={is_wasapi_open.value} targetRate={target_rate.value}')
    if is_wasapi_open.value == 1:
        check('Phase 2 WASAPI sink active & rendering frames (>0)',
              rendered_frames.value > 0 and target_rate.value > 0.0,
              f'rendered={rendered_frames.value}, targetRate={target_rate.value}')
    else:
        # 无默认端点/headless 时 sink 关闭是合法环境状态，只记
        # NOTE；但已渲染帧数与关闭状态矛盾时不得静默放行。
        check('Phase 2 WASAPI closed implies no rendered frames',
              rendered_frames.value == 0,
              f'rendered={rendered_frames.value}')
        print(f'NOTE: WASAPI default endpoint not available or headless environment; sink idle (rendered={rendered_frames.value})')

    # Phase 3：验证外部动态 DSP 引擎接入、旁路控制与波形 A/B 实测
    is_dsp_loaded = ctypes.c_long(0)
    res_dsp = FutureFunc(pAsio.value, kAuraAsioFutureIsDspLoaded, ctypes.byref(is_dsp_loaded))
    check('IASIO::future(kAuraAsioFutureIsDspLoaded) ASE_SUCCESS & loaded==1',
          res_dsp == ASE_SUCCESS and is_dsp_loaded.value == 1,
          f'res={hex(res_dsp)}, loaded={is_dsp_loaded.value}')

    # 旁路与参数：改走参数块（生产控制面）。参数块是稀疏覆盖，
    # 未列出的参数保持引擎现值，因此这里测的是当前默认处理链，
    # 而非假设空效果链。
    if _block_ok:
        # [2026-12-11 校准] 参数块是 Local\ 全局共享的**稀疏覆盖**：块里没列的
        # 参数保持引擎现值，因此上一次运行或别的程序留在块里的状态会顺延到
        # 本次。本段开始前显式建立干净基线（bass 关、post.gain 0），断言不依赖
        # 外部状态。
        params_publish('bass.enable=0;bass.gain=0.0;post.gain=0.0', 0)
        time.sleep(1.0)

        # 波形 A/B 实测：注入 440Hz 正弦，读稳态峰值。
        # [校准 2026-12-11] 原用 DC 0.1 + 单点 out_l[10]：引擎含 DC 阻断器，
        # 直流阶跃经其产生衰减瞬态（bypass 直通才保 0.1；引擎处理时读数随
        # 采样时机跳变成负过冲），测不出稳定增益。正弦稳态不受 DC 阻断器影响
        # （440Hz 远高于拐点，增益≈1），峰值稳定——这才是正确的增益测量法，
        # 不放松任何容差（仍 ±2%）。
        test_mode = 'sine'

        def peak_of(a, n=256):
            m = 0.0
            for i in range(n):
                v = abs(a[i])
                if v > m:
                    m = v
            return m

        out_l = (ctypes.c_float * 256)()
        out_r = (ctypes.c_float * 256)()
        blk = AuraAsioBlockCopy(out_l, out_r, 256, 0)
        inp_peak = 0.2  # 注入正弦峰（见 py_buffer_switch sine 分支）

        # 测试 A：参数块 bypass=1 时输出应等于干声正弦峰 0.2
        params_publish('post.gain=0.0', 1)
        time.sleep(0.15)
        copy_block(pAsio.value, blk, 'bypass')
        pk_a = peak_of(out_l)
        check('Bypass=1 (via params block) dry waveform matches input peak 0.2 (+-2%)',
              abs(pk_a - inp_peak) < inp_peak * 0.02, f'peak={pk_a:.4f}')
        spec_bypass = telemetry_floats(264, 32)
        if spec_bypass is None:
            print('NOTE telemetry spectrum bypass check skipped: telemetry '
                  'block unavailable')
        else:
            check('Bypass=1 zeroes telemetry spectrum (no stale bars)',
                  max(abs(v) for v in spec_bypass) < 1e-6,
                  'max=%.6f' % max(abs(v) for v in spec_bypass))

        # 先读取处理态 0 dB 基线。旁路干声用于验证 ASIO 缓冲直通，
        # 不能作为默认处理链的增益基线；默认链包含动态效果，需充分预热。
        params_publish('post.gain=0.0', 0)
        time.sleep(3.0)
        copy_block(pAsio.value, blk, 'active 0dB baseline')
        pk_0db = peak_of(out_l)
        check('Active DSP 0dB baseline is measurable', pk_0db > 0.0,
              f'peak={pk_0db:.4f}')
        # [2026-12-11 新增] 默认处理链在当前默认参数下对 0.2 峰正弦透明：实测
        # unity = 0.999986（3s 预热后的稳态）。这是**现状事实的回归防护**，不是
        # 新产品语义——若日后产品决定引入默认染色，此断言会红，届时须经 owner
        # 拍板后调整门禁，不得放宽容差。
        check('Active DSP 0dB is unity through default chain (vs injected sine peak, +-2%)',
              abs(pk_0db - inp_peak) < inp_peak * 0.02, f'peak={pk_0db:.4f}')
        spec_active = telemetry_floats(264, 32)
        if spec_active is None:
            print('NOTE telemetry spectrum active check skipped: telemetry '
                  'block unavailable')
        else:
            check('Active DSP publishes non-zero telemetry spectrum',
                  max(spec_active) > 1e-4,
                  'max=%.6f' % max(spec_active))
        eng_ch2 = telemetry_u32(588)
        eng_mode2 = telemetry_u32(592)
        eng_ready2 = telemetry_u32(596)
        if eng_ch2 is None and not _block_ok:
            print('NOTE telemetry v5 engine geometry check skipped')
        else:
            check('telemetry v5 reports active 2ch matrix engine',
                  eng_ch2 == 2 and eng_mode2 == 0 and eng_ready2 == 1,
                  f'ch={eng_ch2} mode={eng_mode2} ready={eng_ready2}')

        # 测试 B：与相同实例、相同处理链预热后的 0 dB 比较，保持 ±2% 比例容差。
        params_publish('post.gain=6.0', 0)
        time.sleep(3.0)
        copy_block(pAsio.value, blk, 'post.gain +6dB')
        pk_b = peak_of(out_l)
        ratio = pk_b / pk_0db if pk_0db != 0 else 0.0
        check('Bypass=0 DSP post.gain +6dB (via params block) doubles active-chain amplitude (ratio ~2.0 +-2%)',
              abs(ratio - 2.0) < 0.04, f'peak={pk_b:.4f}, ratio={ratio:.4f}')

        # 测试 C：0 dB 复位后应回到同一处理态基线，而非旁路干声峰值。
        params_publish('post.gain=0.0', 0)
        time.sleep(3.0)
        copy_block(pAsio.value, blk, 'post.gain reset 0dB')
        pk_c = peak_of(out_l)
        check('DSP post.gain 0dB (via params block) returns to active-chain baseline (+-2%)',
              abs(pk_c - pk_0db) < pk_0db * 0.02, f'peak={pk_c:.4f}, base={pk_0db:.4f}')

        # 测试 D：多对参数串整串应用。**口径订正（2026-12-11）**：原断言把
        # 「整串总增益」当成「post.gain 项增益」去卡 2.0，但串里还有
        # bass.gain=10.0 —— bass 段在 440Hz 上真实贡献 +0.425dB（实测 1.0501），
        # 整串总增益本就 = 2.0 × 1.0501 = 2.0953，原断言因此恒红，与产品缺陷无关。
        # 现拆成两条，各自与同一基线比：
        #   D1 同 bass 基线下的 post.gain 项——两串都含同样 bass 项，比值抵消
        #      bass 的静态贡献，应精确 2.0（实测 1.9953）。
        #   D2 bass 项确实被应用——与 bass.enable=0 的同串基线比，应抬升 >2%
        #      （实测 +5.01%；阈值取 2% 保守下限，既有 ±2% 比例容差不放宽）。
        params_publish('bass.enable=1;bass.gain=10.0;post.gain=0.0', 0)
        time.sleep(3.0)
        copy_block(pAsio.value, blk, 'bass baseline')
        pk_bass0 = peak_of(out_l)
        params_publish('bass.enable=1;bass.gain=10.0;post.gain=6.0', 0)
        time.sleep(3.0)
        copy_block(pAsio.value, blk, 'bass + post.gain 6dB')
        pk_bass6 = peak_of(out_l)
        ratio_bass_same = pk_bass6 / pk_bass0 if pk_bass0 != 0 else 0.0
        check('Multi-pair params string: post.gain term doubles amplitude vs same-bass baseline (ratio ~2.0 +-2%)',
              abs(ratio_bass_same - 2.0) < 0.04, f'peak={pk_bass6:.4f}, ratio={ratio_bass_same:.4f}')

        params_publish('bass.enable=0;bass.gain=10.0;post.gain=0.0', 0)
        time.sleep(3.0)
        copy_block(pAsio.value, blk, 'bass disabled baseline')
        pk_bassoff = peak_of(out_l)
        ratio_bass_only = pk_bass0 / pk_bassoff if pk_bassoff != 0 else 0.0
        check('Multi-pair params string: bass term applied (level above bass-disabled baseline by >2%)',
              ratio_bass_only > 1.02, f'ratio={ratio_bass_only:.4f}')

        # 段末复位共享块：bass.enable 在稀疏覆盖下是**残留项**，不复位会污染本
        # 进程后续段，更会污染**下一次运行**（块是 Local\ 全局共享、跨进程留存）。
        # 十一轮「关效果测绝对值」失败的根因正是共享块段间互相踩。
        params_publish('bass.enable=0;bass.gain=0.0;post.gain=0.0', 0)
        time.sleep(0.15)

        # 测试 D3（ENG-14，2026-12-24；RV27-B-05 扩到 v4）：v4 字符串槽端到端。liveprog.code
        # 含分号/换行，分隔载荷承载不了；写入块尾字符串槽后，DAW 进程内
        # 引擎应编译并执行脚本（增益 0.5），输出峰值相对 0dB 基线减半。
        LP_CODE = ('desc:asio_slot_gain\n'
                   '@init\n'
                   'gain = 0.5;\n'
                   '@sample\n'
                   'spl0 *= gain;\n'
                   'spl1 *= gain;\n')
        params_publish('liveprog.enable=1;post.gain=0.0', 0,
                       strings={'liveprog.code': LP_CODE})
        time.sleep(3.0)
        copy_block(pAsio.value, blk, 'liveprog.code string slot')
        pk_lp = peak_of(out_l)
        ratio_lp = pk_lp / pk_0db if pk_0db != 0 else 0.0
        check('v4 string slot liveprog.code reaches DAW-side engine (gain 0.5 -> ratio ~0.5 +-5%)',
              abs(ratio_lp - 0.5) < 0.05,
              f'peak={pk_lp:.4f}, ratio={ratio_lp:.4f}')
        params_publish('liveprog.enable=0;post.gain=0.0', 0,
                       strings={'liveprog.code': ''})
        time.sleep(0.5)


    # 测试 E：DSP 累计处理帧数统计
    dsp_frames = ctypes.c_uint64(0)
    res_df = FutureFunc(pAsio.value, kAuraAsioFutureGetDspProcessedFrames, ctypes.byref(dsp_frames))
    check('IASIO::future(kAuraAsioFutureGetDspProcessedFrames) > 0',
          res_df == ASE_SUCCESS and dsp_frames.value > 0, f'dsp_frames={dsp_frames.value}')

    # 恢复默认测试模式
    test_mode = 'sine'

    check('IASIO::stop S_OK', StopFunc(pAsio.value) == 0)
    check('IASIO::disposeBuffers S_OK', DisposeFunc(pAsio.value) == 0)

    # 先释放实例一：测试 F 用注册表档位新建实例二（档位在 init 时
    # 读定，同实例无法热切换——与真实 DAW 重开设备同语义）。
    ReleaseFunc = ctypes.WINFUNCTYPE(ctypes.c_ulong, ctypes.c_void_p)(pAsioVtbl[2])
    ref_asio = ReleaseFunc(pAsio.value)
    check('IASIO object released cleanly (ref=0)', ref_asio == 0, f'ref={ref_asio}')

    # 测试 F：多声道档位（2 -> 6）经注册表档位（生产口径，替代已
    # 删的 SetChannels 选择子）：写 HKCU Channels=6 后新建实例，
    # init 按档位定宽；引擎实际宽度以遥测块 channels 回读为准。
    with winreg.CreateKey(winreg.HKEY_CURRENT_USER, REG_PATH) as _k:
        winreg.SetValueEx(_k, 'Channels', 0, winreg.REG_DWORD, 6)

    pAsio2 = ctypes.c_void_p()
    hr2 = CreateInstanceFunc(pFactory.value, None, ctypes.byref(CLSID_AuraAsioDriver), ctypes.byref(pAsio2))
    check('IClassFactory::CreateInstance (tier-6 instance) S_OK',
          hr2 == 0 and bool(pAsio2.value), f'hr={hex(hr2)}')
    if hr2 != 0 or not pAsio2.value:
        _abort()
    init6_ok = InitFunc(pAsio2.value, None)
    check('IASIO::init (tier-6) returned true', init6_ok == 1)
    if init6_ok != 1:
        _abort()

    n_in6 = ctypes.c_long(0)
    n_out6 = ctypes.c_long(0)
    res_ch6 = GetChannelsFunc(pAsio2.value, ctypes.byref(n_in6), ctypes.byref(n_out6))
    check('getChannels follows registry tier (6, 6)', res_ch6 == 0 and n_in6.value == 6 and n_out6.value == 6,
          f'in={n_in6.value} out={n_out6.value}')

    ci5 = ASIOChannelInfo(5, 1, 0, 0, 0, b'')   # channel=5, isInput=1
    res_ci5 = GetChInfoFunc(pAsio2.value, ctypes.byref(ci5))
    check('getChannelInfo(In 6) valid Float32LSB',
          res_ci5 == 0 and ci5.type == 19 and ci5.name.decode('ascii').startswith('In 6'),
          f'res={res_ci5} name={ci5.name}')
    ci6 = ASIOChannelInfo(6, 0, 0, 0, 0, b'')   # channel=6, isInput=0（越界）
    check('getChannelInfo(Out 7) out-of-range rejected', GetChInfoFunc(pAsio2.value, ctypes.byref(ci6)) != 0)

    buf6 = (ASIOBufferInfo * 12)(
        *[ASIOBufferInfo(1, c, (ctypes.c_void_p * 2)()) for c in range(6)],
        *[ASIOBufferInfo(0, c, (ctypes.c_void_p * 2)()) for c in range(6)]
    )
    mch_switches = [0]
    mch_mode = ['all']  # 'all' = 六声道同送；'ch4' = 仅声道索引 4 送信号


    def py_buffer_switch6(idx, direct):
        mch_switches[0] += 1
        arr = ctypes.c_float * 256
        for o in range(6):                       # 输出位于索引 6..11
            p = buf6[6 + o].buffers[idx]
            if p:
                b = arr.from_address(p)
                v = 0.05 if (mch_mode[0] == 'all' or o == 4) else 0.0
                for i in range(256):
                    b[i] = v


    cb6 = BufferSwitchProto(py_buffer_switch6)
    callbacks6 = ASIOCallbacks(cb6, cb_sr, cb_msg, BufferSwitchTimeInfoProto())

    res_create6 = CreateBuffersFunc(pAsio2.value, buf6, 12, 256, ctypes.byref(callbacks6))
    check('createBuffers 6in+6out S_OK', res_create6 == 0)
    bufs6_valid = all(bool(buf6[i].buffers[0] and buf6[i].buffers[1])
                      for i in range(12))
    check('6ch double-buffers allocated non-null', bufs6_valid)
    if res_create6 != 0 or not bufs6_valid:
        _abort()
    check('start (6ch) S_OK', StartFunc(pAsio2.value) == 0)
    time.sleep(0.12)
    check(f'6ch pump active: {mch_switches[0]} switches (expected ~22)',
          12 <= mch_switches[0] <= 30)

    # 引擎宽度回读：遥测块 channels（dawCh）应为档位 6
    daw_ch = telemetry_u32(24)
    if daw_ch is None and not _block_ok:
        print('NOTE telemetry dawCh check skipped: telemetry block '
              'unavailable in this environment')
    else:
        check('telemetry dawCh == 6 (driver tier authoritative)', daw_ch == 6, f'dawCh={daw_ch}')

    # r65 v3 逐声道遥测判别（v4 保留同布局；主页恒 2 格同亮的回归钉）：只给输出
    # 声道索引 4 送信号——peakInCh 必须只有 [4] 非零（处理前取数，
    # 与引擎无关）；peakOutCh[4] 须显著压过其余声道（折叠前逐声道）。
    tele_ver = telemetry_u32(4)
    if tele_ver is None and not _block_ok:
        print('NOTE telemetry v4 per-channel check skipped: telemetry '
              'block unavailable in this environment')
    else:
        check('telemetry version == 5', tele_ver == 5, f'ver={tele_ver}')
        eng_ch6 = telemetry_u32(588)
        eng_mode6 = telemetry_u32(592)
        eng_ready6 = telemetry_u32(596)
        check('telemetry v5 engine geometry (6ch matrix)',
              eng_ch6 == 6 and eng_mode6 == 0 and eng_ready6 == 1,
              f'ch={eng_ch6} mode={eng_mode6} ready={eng_ready6}')
        mch_mode[0] = 'ch4'
        time.sleep(0.15)
        pin = [telemetry_f32(520 + 4 * c) for c in range(8)]
        pout = [telemetry_f32(552 + 4 * c) for c in range(8)]
        mch_mode[0] = 'all'
        if any(v is None for v in pin[:6]) or \
                any(v is None for v in pout[:6]):
            check('telemetry per-channel peaks readable', False,
                  f'pin={pin} pout={pout}')
        else:
            others_in = max(pin[c] for c in range(6) if c != 4)
            check('peakInCh discriminates ch4-only signal',
                  pin[4] > 0.03 and others_in < 0.005,
                  f'pin4={pin[4]:.4f} others_max={others_in:.4f}')
            # 输出侧不断言「独大」：冒烟无 App 在场，引擎声道模式
            # 为编译缺省 stereo——离散声道按 channel_map 折叠口径
            # 折入驻留声道（实测 SL 0.05 折入 L 得 0.0354 = 0.05×
            # 0.7071），输出分布由引擎矩阵决定、与遥测无关。输出
            # 侧只钉逐声道性本身：被喂声道在场、六声道互不相同
            # （全等 = 广播拷贝的失败形态）、且有声道保持静默。
            spread_out = max(pout[:6]) - min(pout[:6])
            check('peakOutCh per-channel (not a broadcast copy)',
                  pout[4] > 0.01 and spread_out > 0.005
                  and min(pout[:6]) < 0.005,
                  'pout=[' + ' '.join(f'{v:.4f}' for v in pout[:6]) + ']')

    out_l6 = (ctypes.c_float * 256)()
    out_r6 = (ctypes.c_float * 256)()
    blk6 = AuraAsioBlockCopy(out_l6, out_r6, 256, 0)
    copy_block(pAsio2.value, blk6, '6ch')

    check('stop (6ch) S_OK', StopFunc(pAsio2.value) == 0)
    check('disposeBuffers (6ch) S_OK', DisposeFunc(pAsio2.value) == 0)
    ref_asio2 = ReleaseFunc(pAsio2.value)
    check('IASIO object (tier-6) released cleanly (ref=0)', ref_asio2 == 0, f'ref={ref_asio2}')

    # 测试 G：REAPER 调用序回归（2026-11-24 定罪）：宿主先
    # createBuffers 再 setSampleRate 时，驱动会销毁重建引擎；重建
    # 路径曾漏钉 channels.count，引擎声道数回落默认 2——8 声道流
    # 被当成立体声处理、声道模式拨动全程无效（宾机 REAPER 实测）。
    # 本段按 REAPER 的顺序（createBuffers → setSampleRate → start）
    # 在档位 8 下复演，并以逐声道遥测钉第三轮 owner 裁定后的真实分布：
    # 只喂输出声道 4（SL）时，mode 0 恒走矩阵下混→上混（SL 折入 L：
    # FL=0.05×0.7071×0.6325≈0.0224，SL=0.05×0.7071×0.4472≈0.0158，
    # 其余无源门控为 0）；mode 1 才逐声道离散（仅 SL=0.05）。
    if not _block_ok:
        print('NOTE REAPER-order regression skipped: params block '
              'inaccessible in this environment')
    else:
        with winreg.CreateKey(winreg.HKEY_CURRENT_USER, REG_PATH) as _k:
            winreg.SetValueEx(_k, 'Channels', 0, winreg.REG_DWORD, 8)

        pAsio3 = ctypes.c_void_p()
        hr3 = CreateInstanceFunc(pFactory.value, None, ctypes.byref(CLSID_AuraAsioDriver), ctypes.byref(pAsio3))
        check('IClassFactory::CreateInstance (REAPER-order instance) S_OK',
              hr3 == 0 and bool(pAsio3.value), f'hr={hex(hr3)}')
        if hr3 != 0 or not pAsio3.value:
            _abort()
        init8_ok = InitFunc(pAsio3.value, None)
        check('IASIO::init (REAPER-order) returned true', init8_ok == 1)
        if init8_ok != 1:
            _abort()
        n_in8 = ctypes.c_long(0)
        n_out8 = ctypes.c_long(0)
        res_ch8 = GetChannelsFunc(pAsio3.value, ctypes.byref(n_in8), ctypes.byref(n_out8))
        check('getChannels follows registry tier (8, 8)',
              res_ch8 == 0 and n_in8.value == 8 and n_out8.value == 8,
              f'in={n_in8.value} out={n_out8.value}')

        buf8 = (ASIOBufferInfo * 16)(
            *[ASIOBufferInfo(1, c, (ctypes.c_void_p * 2)()) for c in range(8)],
            *[ASIOBufferInfo(0, c, (ctypes.c_void_p * 2)()) for c in range(8)]
        )

        _sw8 = [0]
        sig8 = [0.0] * 8
        sig8[4] = 0.05
        def py_buffer_switch8(idx, direct):
            arr = ctypes.c_float * 256
            _sw8[0] += 1
            for o in range(8):                   # 输出位于索引 8..15
                p = buf8[8 + o].buffers[idx]
                if p:
                    b = arr.from_address(p)
                    amp = sig8[o]
                    if amp != 0.0:
                        # [校准 2026-12-11] 喂 440Hz 正弦（峰 0.05），而非恒定
                        # 直流——直流经引擎 DC 阻断器为瞬态，测不出稳态折叠幅度；
                        # 正弦稳态峰不受影响，断言的 0.0354/0.025/0.05 即稳态峰值。
                        for i in range(256):
                            b[i] = amp * math.sin(
                                2.0 * math.pi * 440.0 * (_sw8[0] * 256 + i) / 48000.0)
                    else:
                        for i in range(256):
                            b[i] = 0.0

        cb8 = BufferSwitchProto(py_buffer_switch8)
        callbacks8 = ASIOCallbacks(cb8, cb_sr, cb_msg, BufferSwitchTimeInfoProto())
        res_create8 = CreateBuffersFunc(pAsio3.value, buf8, 16, 256,
                                        ctypes.byref(callbacks8))
        check('createBuffers (8ch, before setSampleRate) S_OK',
              res_create8 == 0)
        bufs8_valid = all(bool(buf8[i].buffers[0] and buf8[i].buffers[1])
                          for i in range(16))
        check('8ch double-buffers allocated non-null', bufs8_valid)
        if res_create8 != 0 or not bufs8_valid:
            _abort()
        check('setSampleRate 48000 after createBuffers (REAPER order) S_OK',
              SetSrFunc(pAsio3.value, 48000.0) == 0)
        check('start (REAPER-order 8ch) S_OK', StartFunc(pAsio3.value) == 0)

        params_publish('channels.mode=0;channels.upmix_fill=0', 0)
        time.sleep(0.45)
        pout_m = [telemetry_f32(552 + 4 * c) for c in range(8)]
        if any(v is None for v in pout_m):
            check('REAPER-order matrix peaks readable', False,
                  f'pout={pout_m}')
        else:
            check('REAPER-order: matrix mode SL-only folds into L then upmixes '
                  '(FL≈0.0224, SL≈0.0158, no discrete passthrough)',
                  0.020 < pout_m[0] < 0.025 and 0.014 < pout_m[4] < 0.018
                  and pout_m[1] < 0.005 and pout_m[2] < 0.005
                  and pout_m[3] < 0.005 and pout_m[5] < 0.005,
                  'pout=[' + ' '.join(f'{v:.4f}' for v in pout_m) + ']')
        eng8_ch = telemetry_u32(588)
        eng8_mode = telemetry_u32(592)
        eng8_ready = telemetry_u32(596)
        check('telemetry v5 engine geometry (stream 8 auto -> engine 8 matrix)',
              eng8_ch == 8 and eng8_mode == 0 and eng8_ready == 1,
              f'ch={eng8_ch} mode={eng8_mode} ready={eng8_ready}')
        params_publish('channels.mode=1', 0)
        time.sleep(0.45)
        pout_d = [telemetry_f32(552 + 4 * c) for c in range(8)]
        if any(v is None for v in pout_d):
            check('REAPER-order discrete peaks readable', False,
                  f'pout={pout_d}')
        else:
            check('REAPER-order: discrete mode after setSampleRate recreate '
                  '(SL only 0.05)',
                  0.045 < pout_d[4] < 0.055 and pout_d[0] < 0.005,
                  'pout=[' + ' '.join(f'{v:.4f}' for v in pout_d) + ']')
        check('telemetry v5 engineMode follows mode=1',
              telemetry_u32(592) == 1,
              f'mode={telemetry_u32(592)}')

        # ---- W6 / W-05 第 8 轮：流宽 8 + 手动 4.0，引擎宽/序与矩阵填充 ----
        # 只喂流声道 6（8 宽流里的 BL）：4 宽离散引擎必须把它 gather 到引擎
        # BL（索引 2），而不是把流前 4 位（FL FR C LFE）当成 4.0。
        sig8[:] = [0.0] * 8
        sig8[6] = 0.05
        params_publish('channels.countMode=1;channels.count=4;'
                       'channels.mode=1;channels.upmix_fill=0', 0)
        time.sleep(0.55)
        e_ch = telemetry_u32(588)
        e_mode = telemetry_u32(592)
        e_ready = telemetry_u32(596)
        check('manual 4.0 with 8ch stream: engineChannels=4 mode=1 ready',
              e_ch == 4 and e_mode == 1 and e_ready == 1,
              f'ch={e_ch} mode={e_mode} ready={e_ready}')
        check('manual 4.0 keeps DAW stream width 8 in telemetry',
              telemetry_u32(24) == 8, f'dawCh={telemetry_u32(24)}')
        pin4 = [telemetry_f32(520 + 4 * c) for c in range(4)]
        pout4 = [telemetry_f32(552 + 4 * c) for c in range(4)]
        if any(v is None for v in pin4 + pout4):
            check('manual 4.0 discrete telemetry readable', False,
                  f'pin={pin4} pout={pout4}')
        else:
            check('manual 4.0 discrete maps stream BL (slot 6) to engine BL (2)',
                  pin4[2] > 0.045 and pin4[0] < 0.005 and
                  pin4[1] < 0.005 and pin4[3] < 0.005,
                  'pin=' + ' '.join(f'{v:.4f}' for v in pin4))
            check('manual 4.0 discrete output keeps BL at engine slot 2',
                  pout4[2] > 0.045 and pout4[0] < 0.005 and
                  pout4[1] < 0.005 and pout4[3] < 0.005,
                  'pout=' + ' '.join(f'{v:.4f}' for v in pout4))

        # 矩阵 4.0：FL/FR 有源时 upmix_fill=0 不应铺满 BL/BR，fill=1 必须铺满。
        sig8[:] = [0.0] * 8
        sig8[0] = 0.05
        sig8[1] = 0.05
        params_publish('channels.countMode=1;channels.count=4;'
                       'channels.mode=0;channels.upmix_fill=0', 0)
        time.sleep(0.65)
        pout_f0 = [telemetry_f32(552 + 4 * c) for c in range(4)]
        params_publish('channels.countMode=1;channels.count=4;'
                       'channels.mode=0;channels.upmix_fill=1', 0)
        time.sleep(0.55)
        pout_f1 = [telemetry_f32(552 + 4 * c) for c in range(4)]
        if any(v is None for v in pout_f0 + pout_f1):
            check('manual 4.0 matrix fill telemetry readable', False,
                  f'f0={pout_f0} f1={pout_f1}')
        else:
            check('manual 4.0 matrix fill=0 leaves inactive BL/BR silent',
                  pout_f0[0] > 0.01 and pout_f0[1] > 0.01 and
                  pout_f0[2] < 0.005 and pout_f0[3] < 0.005,
                  'pout=' + ' '.join(f'{v:.4f}' for v in pout_f0))
            check('manual 4.0 matrix fill=1 fills BL/BR (matrix != discrete)',
                  pout_f1[2] > 0.01 and pout_f1[3] > 0.01,
                  'pout=' + ' '.join(f'{v:.4f}' for v in pout_f1))
        check('manual 4.0 matrix telemetry engineMode=0',
              telemetry_u32(592) == 0 and telemetry_u32(588) == 4,
              f'ch={telemetry_u32(588)} mode={telemetry_u32(592)}')

        # 自动档（countMode=0）回落到流宽 8；恢复默认信号供后续段落。
        params_publish('channels.countMode=0;channels.mode=0;'
                       'channels.upmix_fill=0', 0)
        time.sleep(0.55)
        check('auto countMode=0 restores engine width to stream width 8',
              telemetry_u32(588) == 8 and telemetry_u32(592) == 0,
              f'ch={telemetry_u32(588)} mode={telemetry_u32(592)}')
        sig8[:] = [0.0] * 8
        sig8[4] = 0.05

        check('stop (REAPER-order 8ch) S_OK', StopFunc(pAsio3.value) == 0)
        check('disposeBuffers (REAPER-order 8ch) S_OK', DisposeFunc(pAsio3.value) == 0)
        ref_asio3 = ReleaseFunc(pAsio3.value)
        check('IASIO object (REAPER-order) released cleanly (ref=0)', ref_asio3 == 0, f'ref={ref_asio3}')

    # 注册表档位由外层 finally 还原（_restore_tier），此处不再
    # 手工复原——异常路径同样覆盖（TST1-15）。

    # Release factory（两个 IASIO 实例已分别在各段末尾释放）
    FactoryRelease = ctypes.WINFUNCTYPE(ctypes.c_ulong, ctypes.c_void_p)(pVtbl[2])
    ref_fact = FactoryRelease(pFactory.value)
    check('ClassFactory released cleanly (ref=0)', ref_fact == 0, f'ref={ref_fact}')

    # 5. 管理员注册往返测试与 asio_probe 联动验证
    ctypes.windll.shell32.IsUserAnAdmin.argtypes = []
    ctypes.windll.shell32.IsUserAnAdmin.restype = ctypes.c_bool
    is_admin = bool(ctypes.windll.shell32.IsUserAnAdmin())
    if not is_admin:
        print('NOTE not admin: skip system-wide regsvr32 round-trip')
    else:
        # DllRegisterServer/UnregisterServer 触及的四棵树（HKCR 写
        # 落 HKLM\SOFTWARE\Classes，与第一棵同树；HKCU 为回退
        # 注册与反注册清理面）。往返前快照、finally 还原：探针
        # 超时/异常不得注销掉运行前既有系统注册（TST1-15）。
        _clsid_str = '{4B617572-6144-5350-4153-494F44727631}'
        _reg_roots = (
            (winreg.HKEY_LOCAL_MACHINE,
             r'SOFTWARE\Classes\CLSID' + '\\' + _clsid_str),
            (winreg.HKEY_LOCAL_MACHINE, r'SOFTWARE\ASIO\AuraDSP Driver'),
            (winreg.HKEY_CURRENT_USER,
             r'Software\Classes\CLSID' + '\\' + _clsid_str),
            (winreg.HKEY_CURRENT_USER, r'Software\ASIO\AuraDSP Driver'),
        )
        _REG_ACCESS = winreg.KEY_READ | winreg.KEY_WOW64_64KEY

        def _snapshot_tree(root, sub):
            try:
                with winreg.OpenKey(root, sub, 0, _REG_ACCESS) as k:
                    values = []
                    i = 0
                    while True:
                        try:
                            name, data, typ = winreg.EnumValue(k, i)
                        except OSError:
                            break
                        values.append((name, typ, data))
                        i += 1
                    subkeys = {}
                    i = 0
                    while True:
                        try:
                            child = winreg.EnumKey(k, i)
                        except OSError:
                            break
                        subkeys[child] = _snapshot_tree(
                            root, sub + '\\' + child)
                        i += 1
                    return (tuple(sorted(values)), subkeys)
            except FileNotFoundError:
                return None

        def _delete_tree(root, sub):
            try:
                with winreg.OpenKey(root, sub, 0, _REG_ACCESS) as k:
                    children = []
                    i = 0
                    while True:
                        try:
                            children.append(winreg.EnumKey(k, i))
                        except OSError:
                            break
                        i += 1
            except FileNotFoundError:
                return
            for child in children:
                _delete_tree(root, sub + '\\' + child)
            winreg.DeleteKeyEx(root, sub, winreg.KEY_WOW64_64KEY, 0)

        def _restore_tree(root, sub, snap):
            _delete_tree(root, sub)
            if snap is None:
                return
            values, subkeys = snap
            with winreg.CreateKeyEx(
                    root, sub, 0,
                    winreg.KEY_WRITE | winreg.KEY_WOW64_64KEY) as k:
                for name, typ, data in values:
                    winreg.SetValueEx(k, name, 0, typ, data)
            for child, child_snap in subkeys.items():
                _restore_tree(root, sub + '\\' + child, child_snap)

        def _reg_value(root, sub, name):
            try:
                with winreg.OpenKey(root, sub, 0, _REG_ACCESS) as k:
                    return winreg.QueryValueEx(k, name)[0]
            except OSError:
                return None

        _saved_reg = {(root, sub): _snapshot_tree(root, sub)
                      for root, sub in _reg_roots}
        if any(snap is not None for snap in _saved_reg.values()):
            print('NOTE pre-existing ASIO registration found; '
                  'round-trip will restore it verbatim')
        try:
            r_reg = subprocess.run(['regsvr32', '/s', DLL_PATH],
                                   capture_output=True, timeout=120)
            check('regsvr32 register rc=0', r_reg.returncode == 0,
                  'rc=%d' % r_reg.returncode)
            _inproc = _reg_value(
                winreg.HKEY_LOCAL_MACHINE,
                r'SOFTWARE\Classes\CLSID' + '\\' + _clsid_str
                + r'\InprocServer32', '')
            check('registered InprocServer32 points at built driver DLL',
                  _inproc is not None
                  and os.path.normcase(os.path.abspath(_inproc))
                  == os.path.normcase(os.path.abspath(DLL_PATH)),
                  'inproc=%r' % (_inproc,))
            check('ASIO discovery key carries the driver CLSID',
                  _reg_value(winreg.HKEY_LOCAL_MACHINE,
                             r'SOFTWARE\ASIO\AuraDSP Driver', 'CLSID')
                  == _clsid_str)

            # 验证 asio_probe 是否能识别 AuraDSP Driver
            if os.path.exists(PROBE_EXE):
                r_probe = subprocess.run(
                    [PROBE_EXE, '--only', 'AuraDSP Driver'],
                    capture_output=True, text=True, errors="replace",
                    timeout=120)
                check('asio_probe rc=0 and finds AuraDSP Driver',
                      r_probe.returncode == 0
                      and 'AuraDSP Driver' in r_probe.stdout,
                      'rc=%d out=%s' % (r_probe.returncode,
                                        r_probe.stdout))
            else:
                check('asio_probe present for registration round-trip',
                      False, PROBE_EXE)

            r_unreg = subprocess.run(['regsvr32', '/s', '/u', DLL_PATH],
                                     capture_output=True, timeout=120)
            check('regsvr32 unregister rc=0', r_unreg.returncode == 0,
                  'rc=%d' % r_unreg.returncode)
            check('ASIO discovery key gone after unregister',
                  _snapshot_tree(winreg.HKEY_LOCAL_MACHINE,
                                 r'SOFTWARE\ASIO\AuraDSP Driver') is None)
            check('InprocServer32 gone after unregister',
                  _snapshot_tree(
                      winreg.HKEY_LOCAL_MACHINE,
                      r'SOFTWARE\Classes\CLSID' + '\\' + _clsid_str
                      + r'\InprocServer32') is None)
        finally:
            for root, sub in _reg_roots:
                _restore_tree(root, sub, _saved_reg[(root, sub)])
            _restored_reg = {(root, sub): _snapshot_tree(root, sub)
                             for root, sub in _reg_roots}
            check('pre-existing ASIO registration restored verbatim',
                  _restored_reg == _saved_reg)

finally:
    _restore_params_block()
    _restore_tier()
print()
if FAIL:
    print('ASIO DRIVER FAILURES:', FAIL)
    sys.exit(1)
print('asio_driver: all checks passed')
