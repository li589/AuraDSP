"""
三大关键插件（FabFilter Pro-Q 3 / iZotope Ozone 12 / Kushview Element FX）
挂载 → 卸载 全链路验证。

默认（无人值守，已挂入 test/runner.py）：
    扫描 → 加载 Slot 0 → 卸载；不打开任何原生窗口。
    `--gui`：额外执行「打开编辑器 → 0.5s → 关闭编辑器」，需本机桌面会话。

本机未安装任何目标插件时整体 SKIP（退出 0），与其它插件 smoke 一致。
DLL 定位顺序：$AURADSP_ENGINE_DLL → core/desktop/windows/out/Release →
test/ → 脚本同目录（兼容历史拷贝）。修复前硬编码从仓库根加载，单独运行
必 FileNotFoundError（审查 T-01）。
"""
import argparse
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

sys.stdout.reconfigure(line_buffering=True)
sys.stderr.reconfigure(line_buffering=True)

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HERE = os.path.dirname(os.path.abspath(__file__))


def find_engine_dll():
    cands = [
        os.environ.get('AURADSP_ENGINE_DLL'),
        os.path.join(ROOT, 'core', 'desktop', 'windows', 'out', 'Release',
                     'auradsp_engine.dll'),
        EA.resolve_engine_lib(),
        os.path.join(HERE, 'auradsp_engine.dll'),
    ]
    for p in cands:
        if p and os.path.exists(p):
            return p
    return None


def main():
    ap = argparse.ArgumentParser()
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
        return 0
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
            ('FabFilter Pro-Q 3', 'FabFilter'),
            ('Ozone 12', 'iZotope'),
            ('Element FX', 'Kushview'),
        ]

        for name_kw, vendor_kw in targets:
            # 名称命中但 vendor 不符 = 选错插件/元数据缺陷，判 FAIL
            # 而非 WARN 放行；优先选 vendor 相符的候选。
            named = [p for p in plugins
                     if name_kw.lower() in (p.get('name') or '').lower()]
            if not named:
                print(f'[SKIP] Plugin {name_kw} not found on this machine.')
                skipped.append(name_kw)
                continue
            matched = [p for p in named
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
            print(f"ID: {target.get('id')}")
            if not check(bool(target.get('id')),
                         f'{name_kw}: scan entry carries id'):
                continue
            if not check(bool(target.get('path'))
                         and os.path.exists(target['path']),
                         f'{name_kw}: scan path exists'):
                continue

            loaded = False
            try:
                res_load = lib.auradsp_plugin_slot_load(
                    h, 0, target['path'].encode('utf-8'),
                    target['id'].encode('utf-8'))
                print(f'Load Slot 0 result: {res_load}')
                if not check(res_load == 1,
                             f"load {target.get('name')}"):
                    continue
                loaded = True
                st = slot_status()
                check(st.get('hasActive') is True,
                      f'{name_kw}: hasActive after load')
                calls0 = st.get('processCalls', 0)

                # 真跑音频：解旁路 + 0.25 幅正弦，输出量级与
                # processCalls 前进双证（只 load/unload 不算验证）。
                check(lib.auradsp_plugin_slot_set_bypass(h, 0, 0) == 1,
                      f'{name_kw}: set_bypass(0)')
                frames = 512
                in_samples = []
                for i in range(frames):
                    v = 0.25 * math.sin(2.0 * math.pi * 997.0 * i / 48000.0)
                    in_samples.extend((v, v))
                in_arr = (ctypes.c_float * len(in_samples))(*in_samples)
                out_arr = (ctypes.c_float * len(in_samples))()
                for _ in range(20):
                    lib.auradsp_process(h, in_arr, out_arr, frames)
                    time.sleep(0.005)
                out_list = list(out_arr)
                peak = max(abs(x) for x in out_list)
                check(all(math.isfinite(x) for x in out_list),
                      f'{name_kw}: output finite')
                check(0.02 <= peak <= 2.0,
                      f'{name_kw}: output peak magnitude '
                      f'(peak={peak:.4f}, input 0.25)')
                st = slot_status()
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
                             f"unload {target.get('name')}"):
                        verified += 1
                        print(f"PASS: {target.get('name')} "
                              'load/process/unload verified!')
    finally:
        lib.auradsp_destroy(h)

    if failures:
        print(f'\nFAILED ({len(failures)}): {failures}')
        return 1
    if verified == 0:
        print('[SKIP] 本机未安装任何目标插件，跳过（退出 0）')
        return 0
    if skipped:
        print(f'\nPARTIAL: {verified} target plugin(s) verified; '
              f'not installed: {skipped}')
    else:
        print(f'\nALL {verified} TARGET PLUGIN(S) VERIFIED SUCCESSFULLY!')
    return 0

if __name__ == '__main__':
    sys.exit(main())
