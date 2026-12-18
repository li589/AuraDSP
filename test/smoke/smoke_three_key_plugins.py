"""
三大关键插件（FabFilter Pro-Q 3 / iZotope Ozone 12 / Kushview Element FX）
挂载 → 卸载 全链路验证。

默认（无人值守，已挂入 test/runner.py）：
    扫描 → 加载 Slot 0 → 卸载；不打开任何原生窗口。
    `--gui`：额外执行「打开编辑器 → 0.5s → 关闭编辑器」，需本机桌面会话。

    音频断言分两层（2026-12-14）：宿主保证（加载/init、解除旁路、
    processCalls 前进、engine 侧 inRms 证明输入到达槽、有限输出、干净
    卸载）是硬 FAIL；输出量级是插件自身的直通属性（每目标显式声明
    expect_pass_through），未达成时只报 [WARN] 环境/插件状态并附观测值，
    不判宿主失败。

本机未安装任何目标插件时整体 SKIP（退出 0），与其它插件 smoke 一致。
DLL 定位顺序：$AURADSP_ENGINE_DLL → core/desktop/windows/out/Release →
test/ → 脚本同目录（兼容历史拷贝）。修复前硬编码从仓库根加载，单独运行
必 FileNotFoundError（审查 T-01）。
"""
import ctypes
import json
import math
import os
import sys
import time

# --- engine_artifact：测试二进制路径的唯一解析入口（T1，2026-12-12）---
# 二进制已集中到 test/binaries/<platform>/，禁止再拼 test/ 根字面路径。
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _skip import SmokeArgumentParser  # noqa: E402

sys.stdout.reconfigure(line_buffering=True)
sys.stderr.reconfigure(line_buffering=True)

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HERE = os.path.dirname(os.path.abspath(__file__))


def find_engine_dll():
    cands = [
        os.environ.get('AURADSP_ENGINE_DLL'),
        EA.resolve_engine_lib(),
        EA.resolve_engine_lib(),
        os.path.join(HERE, 'auradsp_engine.dll'),
    ]
    for p in cands:
        if p and os.path.exists(p):
            return p
    return None


def _norm(text):
    """名称归一化：'KV-Element-FX' -> 'kv element fx'（快扫 name 是
    文件/bundle stem，不含厂商前缀）。"""
    return ' '.join(str(text or '').lower()
                    .replace('-', ' ').replace('_', ' ').split())


def _matches(meta, name_kw):
    """快扫条目匹配：name / bundleName / path 任一命中归一化关键词。

    快扫 name 取 bundle/file stem（makeQuickMeta，plugin_scanner.cpp:137-177），
    所以 'Element FX' 只能命中 'KV-Element-FX' 的 bundle/路径。
    """
    needle = _norm(name_kw)
    if not needle:
        return False
    return any(needle in _norm(meta.get(key))
               for key in ('name', 'bundleName', 'path'))


def main():
    ap = SmokeArgumentParser()
    ap.add_argument('--gui', action='store_true',
                    help='加载后打开/关闭插件编辑器（需要桌面会话）')
    args = ap.parse_args()

    env_dll = os.environ.get('AURADSP_ENGINE_DLL')
    if env_dll and not os.path.exists(env_dll):
        print(f'[FAIL] AURADSP_ENGINE_DLL points to missing file: {env_dll}')
        return 1
    dll_path = find_engine_dll()
    if not dll_path:
        print('[SKIP] auradsp_engine.dll 未找到（先构建 core/desktop/windows）')
        return 2
    print(f'Engine DLL: {dll_path}')
    lib = ctypes.CDLL(dll_path)

    lib.auradsp_create.restype = ctypes.c_void_p
    lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int32]
    lib.auradsp_destroy.argtypes = [ctypes.c_void_p]

    lib.auradsp_plugin_scan.restype = ctypes.c_int32
    lib.auradsp_plugin_scan.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                        ctypes.c_int32]

    lib.auradsp_plugin_get_all.restype = ctypes.c_int32
    lib.auradsp_plugin_get_all.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                           ctypes.c_int32]

    lib.auradsp_plugin_slot_load.restype = ctypes.c_int32
    lib.auradsp_plugin_slot_load.argtypes = [ctypes.c_void_p, ctypes.c_int32,
                                             ctypes.c_char_p, ctypes.c_char_p]

    lib.auradsp_plugin_slot_unload.restype = ctypes.c_int32
    lib.auradsp_plugin_slot_unload.argtypes = [ctypes.c_void_p, ctypes.c_int32]

    lib.auradsp_plugin_slot_show_editor.restype = ctypes.c_int32
    lib.auradsp_plugin_slot_show_editor.argtypes = [ctypes.c_void_p,
                                                    ctypes.c_int32,
                                                    ctypes.c_char_p]

    lib.auradsp_plugin_slot_close_editor.restype = ctypes.c_int32
    lib.auradsp_plugin_slot_close_editor.argtypes = [ctypes.c_void_p,
                                                     ctypes.c_int32]
    lib.auradsp_plugin_slot_set_bypass.restype = ctypes.c_int32
    lib.auradsp_plugin_slot_set_bypass.argtypes = [ctypes.c_void_p,
                                                   ctypes.c_int32,
                                                   ctypes.c_int32]
    lib.auradsp_plugin_slot_get_status.restype = ctypes.c_int32
    lib.auradsp_plugin_slot_get_status.argtypes = [ctypes.c_void_p,
                                                   ctypes.c_int32,
                                                   ctypes.c_char_p,
                                                   ctypes.c_int32]
    lib.auradsp_process.argtypes = [ctypes.c_void_p,
                                    ctypes.POINTER(ctypes.c_float),
                                    ctypes.POINTER(ctypes.c_float),
                                    ctypes.c_int32]

    h = lib.auradsp_create(48000.0, 1024)
    if not h:
        print('[FAIL] auradsp_create failed')
        return 1
    print('Created AuraDSP engine:', h)

    failures = []
    warns = []

    def check(cond, msg):
        print(('[PASS] ' if cond else '[FAIL] ') + msg)
        if not cond:
            failures.append(msg)
        return cond

    def slot_status():
        buf = ctypes.create_string_buffer(65536)
        rc = lib.auradsp_plugin_slot_get_status(h, 0, buf, len(buf))
        if rc <= 0 or rc > len(buf):
            check(False, 'slot_get_status rc=%s' % rc)
            return {}
        try:
            return json.loads(buf.value[:rc].decode('utf-8'))
        except ValueError as e:
            check(False, 'slot_get_status bad JSON: %s' % e)
            return {}

    verified = 0
    skipped = []
    try:
        count = lib.auradsp_plugin_scan(h, None, 0)
        check(count >= 0, 'plugin_scan rc=%s' % count)
        buf = ctypes.create_string_buffer(524288)
        rc_all = lib.auradsp_plugin_get_all(h, buf, 524288)
        check(rc_all >= 0, 'plugin_get_all rc=%s' % rc_all)
        try:
            plugins = json.loads(buf.value.decode('utf-8'))
        except ValueError as e:
            check(False, 'plugin_get_all bad JSON: %s' % e)
            plugins = []
        check(isinstance(plugins, list), 'plugin list is a JSON array')
        if not isinstance(plugins, list):
            plugins = []
        print(f'Scanned {len(plugins)} plugin entries (scan rc={count})')

        targets = [
            # (name_kw, vendor_kw, expect_pass_through, why)
            # expect_pass_through = 插件自身的直通属性，不是宿主保证：
            # EQ/主控类应直通（FabFilter Demo/授权状态会静音，属插件状态）；
            # 机架宿主空图默认输出数字静音（独立 ctypes 宿主已复现）。
            ('FabFilter Pro-Q 3', 'FabFilter', True,
             'pass-through EQ; FabFilter demo/licence state can mute it'),
            ('Ozone 12', 'iZotope', True,
             'pass-through mastering host (reports latency; silence before '
             'the latency line is flushed is a test-window artifact)'),
            ('Element FX', 'Kushview', False,
             'rack host boots with an empty patch; main output is digital '
             'silence by design (verified in an engine-independent host)'),
        ]

        for name_kw, vendor_kw, expect_passthrough, why in targets:
            # 名称命中但 vendor 不符 = 选错插件/元数据缺陷，判 FAIL 而非放行。
            # 先精确名称、再 vendor 相符优先挑选候选（避免 'Ozone 12'
            # 子串命中 'Ozone 12 Bass Control'，以及 CLAP 条目 vendor=Unknown）。
            named = [p for p in plugins if _matches(p, name_kw)]
            if not named:
                print(f'[SKIP] Plugin {name_kw} not found on this machine.')
                skipped.append(name_kw)
                continue
            exact = [p for p in named
                     if _norm(p.get('name')) == _norm(name_kw)]
            pool = exact or named
            matched = [p for p in pool
                       if vendor_kw.lower()
                       in (p.get('vendor') or '').lower()]
            if not check(bool(matched),
                         f'{name_kw}: vendor == {vendor_kw} '
                         f'(candidates: '
                         f'{[(p.get("name"), p.get("vendor")) for p in named]})'):
                continue
            target = matched[0]
            print('\n==========================================')
            print(f"Testing: {target.get('name')} ({target.get('format')})")
            print(f"Path: {target.get('path')}")
            print(f"Vendor: {target.get('vendor')} | "
                  f"Version: {target.get('version')}")
            print(f"Quick-scan id: {target.get('id')!r} "
                  '(quick scan is file-header only; load resolves real id)')
            if not check(bool(target.get('path'))
                         and os.path.exists(target['path']),
                         f'{name_kw}: scan path exists'):
                continue

            fails_before = len(failures)
            loaded = False
            try:
                # 快扫条目没有 id（makeQuickMeta 不设 id）：传 NULL，
                # 加载路自己解析真实 id（99962781 之前的口径）。
                res_load = lib.auradsp_plugin_slot_load(
                    h, 0, target['path'].encode('utf-8'),
                    target['id'].encode('utf-8') if target.get('id') else None)
                print(f'Load Slot 0 result: {res_load}')
                if not check(res_load == 1,
                             f"load {target.get('name')}"):
                    continue
                loaded = True
                st = slot_status()
                check(st.get('hasActive') is True,
                      f'{name_kw}: hasActive after load')
                plug = st.get('plugin') or {}
                # 加载后的身份来自插件自报元数据（不是快扫种子）：
                # id 非空、路径一致、fromQuickScan 已清除。
                # （status JSON 见 plugin_host_manager.cpp:664-669，
                #   PluginMetadata::toJson 见 plugin_json.cpp:55-81）
                check(bool(plug.get('id')),
                      f'{name_kw}: post-load metadata carries real id '
                      f'(id={plug.get("id")!r})')
                check(plug.get('path') == target.get('path'),
                      f'{name_kw}: post-load metadata path matches')
                check(plug.get('fromQuickScan') is False,
                      f'{name_kw}: post-load metadata is not a quick-scan seed')
                calls0 = st.get('processCalls', 0)

                # 真跑音频：解旁路 + 0.25 幅正弦。宿主保证（硬 FAIL）：
                # inRms 证明输入到达槽、processCalls 前进、有限输出。
                check(lib.auradsp_plugin_slot_set_bypass(h, 0, 0) == 1,
                      f'{name_kw}: set_bypass(0)')
                # P-041 解旁路是异步发布：等 bypassed=False 再测，否则前几块
                # 测到的是引擎直通而不是插件输出。
                settled = False
                deadline = time.time() + 2.0
                while time.time() < deadline:
                    if slot_status().get('bypassed') is False:
                        settled = True
                        break
                    time.sleep(0.005)
                if not check(settled, f'{name_kw}: bypass settled'):
                    continue
                frames = 512
                in_samples = []
                for i in range(frames):
                    v = 0.25 * math.sin(2.0 * math.pi * 997.0 * i / 48000.0)
                    in_samples.extend((v, v))
                in_arr = (ctypes.c_float * len(in_samples))(*in_samples)
                out_arr = (ctypes.c_float * len(in_samples))()
                latency = int(st.get('latency', 0) or 0)
                # 有延迟的插件先跑满延迟线再测末块：Ozone 12 latency=11802，
                # 20 块×512=10240 样本不够，末块必为 0（测试窗口伪静音）。
                blocks = min(200, 20 + (latency + frames - 1) // frames)
                peaks = []
                for _ in range(blocks):
                    lib.auradsp_process(h, in_arr, out_arr, frames)
                    peaks.append(max(abs(x) for x in out_arr))
                    time.sleep(0.005)
                out_list = list(out_arr)
                peak_last = peaks[-1]
                peak_any = max(peaks)
                check(all(math.isfinite(x) for x in out_list),
                      f'{name_kw}: output finite')
                st = slot_status()
                check(st.get('inRms', 0) > 0.1,
                      f'{name_kw}: engine input reached the slot '
                      f'(inRms={st.get("inRms")})')
                out_rms = st.get('outRms', 0)
                if expect_passthrough:
                    if 0.02 <= peak_last <= 2.0 and out_rms > 0.01:
                        check(True,
                              f'{name_kw}: pass-through audio '
                              f'(peak_last={peak_last:.4f}, '
                              f'peak_any={peak_any:.4f}, '
                              f'outRms={out_rms:.4f}, input 0.25)')
                    else:
                        # 量级未达成 = 插件状态/环境事实，不是宿主缺陷：
                        # 只报 WARN，附观测值，不加入 failures。
                        warn = (f'{name_kw}: pass-through expectation not met '
                                f'(plugin/environment state, not a host '
                                f'failure): peak_last={peak_last:.4f} '
                                f'peak_any={peak_any:.4f} '
                                f'outRms={out_rms:.4f} '
                                f'maxDiff={st.get("maxDiff")} '
                                f'latency={latency}; reason: {why}')
                        print(f'[WARN] {warn}')
                        print('        expected 0.02 <= peak_last <= 2.0 for '
                              'a 0.25 sine input (pass-through plugin '
                              'property); host guarantees still apply')
                        warns.append(warn)
                else:
                    print(f'[INFO] {name_kw}: pass-through not expected '
                          f'({why}); observed peak_last={peak_last:.4f} '
                          f'peak_any={peak_any:.4f} outRms={out_rms:.4f} '
                          f'maxDiff={st.get("maxDiff")}')
                check(st.get('processCalls', 0) > calls0,
                      f'{name_kw}: processCalls advanced '
                      f'({calls0} -> {st.get("processCalls")})')

                if args.gui:
                    editor_title = (f"{target.get('name')} - AuraDSP Host"
                                    .encode('utf-8'))
                    res_editor = lib.auradsp_plugin_slot_show_editor(
                        h, 0, editor_title)
                    print(f'Show Editor Slot 0 result: {res_editor}')
                    # 已安装插件编辑器打开失败是 FAIL，不再按插件
                    # 名特赦（缺运行时依赖同样如实报红）。
                    check(res_editor == 1,
                          f"open editor for {target.get('name')}")
                    time.sleep(0.5)
                    res_close = lib.auradsp_plugin_slot_close_editor(h, 0)
                    print(f'Close Editor Slot 0 result: {res_close}')
                    check(res_close == 1,
                          f"close editor for {target.get('name')}")
            finally:
                if loaded:
                    res_unload = lib.auradsp_plugin_slot_unload(h, 0)
                    print(f'Unload Slot 0 result: {res_unload}')
                    if check(res_unload == 1,
                             f"unload {target.get('name')}") \
                            and len(failures) == fails_before:
                        verified += 1
                        print(f"PASS: {target.get('name')} "
                              'load/process/unload verified!')
    finally:
        lib.auradsp_destroy(h)

    if failures:
        print(f'\nFAILED ({len(failures)}): {failures}')
        return 1
    if warns:
        print(f'\nWARNED ({len(warns)}): {warns}')
    if verified == 0:
        print('[SKIP] 本机未安装任何目标插件，整脚本跳过（退出 2）')
        return 2
    if skipped:
        print(f'\nPARTIAL: {verified} target plugin(s) verified; '
              f'not installed: {skipped}')
        # 目标插件清单未覆盖全 → 主契约未完成，计整脚本 SKIP（T14）。
        return 2
    print(f'\nALL {verified} TARGET PLUGIN(S) VERIFIED SUCCESSFULLY!')
    return 0

if __name__ == '__main__':
    sys.exit(main())
