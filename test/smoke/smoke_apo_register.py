"""smoke_apo_register.py — 自研 APO 注册往返验收。

验收标准（机器无关）：
  1. AuraApo.dll 存在；PE 导出表含 DllCanUnloadNow/DllGetClassObject/
     DllRegisterServer/DllUnregisterServer（纯 Python 解析，无需 dumpbin）。
  2. 非管理员 → 记 note 跳过注册往返（改系统状态，非提权不碰）。
  3. 管理员 → 先快照 APO/CLSID 两棵注册表树（值+子键递归），
     regsvr32 注册→断言两键与 InprocServer32 指向本 DLL→反注册
     →断言键消失；finally 无条件按快照还原原注册（装有正式版时
     跑一遍不得删掉其 APO 注册，TST1-33），并回读比对还原结果。
"""
import ctypes
import os
import struct
import subprocess
import sys
import winreg

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers', 'out', 'Release',
                   'AuraApo.dll')
CLSID = '{415AD8ED-7A45-4F4F-AC69-043830EBC174}'

FAIL = []


def check(name, cond, detail=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('  ' + detail if detail and not cond else ''))
    if not cond:
        FAIL.append(name)


def pe_exports(path):
    """最小 PE 导出表解析（PE32+ DLL），返回导出名集合。

    数据目录基址取 optsize-128（本工具链实测；dumpbin 交叉验证），
    并回退试 +96（规范值），以结构校验（名数/地址/ASCII）裁定，防链接器 quirk。
    """
    with open(path, 'rb') as f:
        data = f.read()
    if data[0:2] != b'MZ':
        return set()
    pe_off = struct.unpack('<I', data[0x3C:0x40])[0]
    if data[pe_off:pe_off + 4] != b'PE\x00\x00':
        return set()
    num_sec = struct.unpack('<H', data[pe_off + 6:pe_off + 8])[0]
    opt_off = pe_off + 24
    magic = struct.unpack('<H', data[opt_off:opt_off + 2])[0]
    if magic != 0x20B:
        return set()
    opt_size = struct.unpack('<H', data[pe_off + 20:pe_off + 22])[0]
    secoff = opt_off + opt_size
    secs = []
    for i in range(num_sec):
        o = secoff + i * 40
        vsz, vaddr, rawsz, rawptr = struct.unpack('<IIII', data[o + 8:o + 24])
        secs.append((vaddr, max(vsz, rawsz), rawptr))
    image_end = max(v + s for v, s, _ in secs)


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


check('AuraApo.dll exists', os.path.exists(DLL), DLL)
if not os.path.exists(DLL):
    print('APOREG FAILURES:', FAIL)
    sys.exit(1)

exps = pe_exports(DLL)
for fn in ('DllCanUnloadNow', 'DllGetClassObject', 'DllRegisterServer',
           'DllUnregisterServer'):
    check('exports %s' % fn, fn in exps)

ctypes.windll.shell32.IsUserAnAdmin.argtypes = []
ctypes.windll.shell32.IsUserAnAdmin.restype = ctypes.c_bool
is_admin = bool(ctypes.windll.shell32.IsUserAnAdmin())
if not is_admin:
    print('NOTE not admin: skip regsvr32 round-trip (system mutation)')
else:
    apo_key = r'SOFTWARE\Classes\AudioEngine\AudioProcessingObjects\%s' % CLSID
    clsid_base = r'SOFTWARE\Classes\CLSID\%s' % CLSID
    clsid_key = clsid_base + r'\InprocServer32'
    # DllRegisterServer 写 HKCR（管理员下落 HKLM\SOFTWARE\Classes）
    # 的 APO 键与 CLSID 树；快照/还原覆盖这两棵树的全部值与子键。
    reg_roots = (apo_key, clsid_base)
    _ACCESS = winreg.KEY_READ | winreg.KEY_WOW64_64KEY

    def snapshot_tree(sub):
        """递归快照一棵注册表树；键不存在返回 None。"""
        try:
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, sub, 0,
                                _ACCESS) as k:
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
                    subkeys[child] = snapshot_tree(sub + '\\' + child)
                    i += 1
                return (tuple(sorted(values)), subkeys)
        except FileNotFoundError:
            return None

    def delete_tree(sub):
        try:
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, sub, 0,
                                _ACCESS) as k:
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
            delete_tree(sub + '\\' + child)
        winreg.DeleteKeyEx(winreg.HKEY_LOCAL_MACHINE, sub,
                           winreg.KEY_WOW64_64KEY, 0)

    def restore_tree(sub, snap):
        delete_tree(sub)
        if snap is None:
            return
        values, subkeys = snap
        with winreg.CreateKeyEx(winreg.HKEY_LOCAL_MACHINE, sub, 0,
                                winreg.KEY_WRITE
                                | winreg.KEY_WOW64_64KEY) as k:
            for name, typ, data in values:
                winreg.SetValueEx(k, name, 0, typ, data)
        for child, child_snap in subkeys.items():
            restore_tree(sub + '\\' + child, child_snap)

    def key_exists(sub):
        return snapshot_tree(sub) is not None

    def key_value(sub, name):
        try:
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, sub, 0,
                                _ACCESS) as k:
                return winreg.QueryValueEx(k, name)[0]
        except OSError:
            return None

    saved = {sub: snapshot_tree(sub) for sub in reg_roots}
    if any(snap is not None for snap in saved.values()):
        print('NOTE pre-existing APO registration found; '
              'round-trip will restore it verbatim')
    try:
        r = subprocess.run(['regsvr32', '/s', DLL], capture_output=True,
                           timeout=120)
        check('regsvr32 register rc=0', r.returncode == 0,
              'rc=%d' % r.returncode)
        check('AudioProcessingObjects key present', key_exists(apo_key))
        check('CLSID InprocServer32 present', key_exists(clsid_key))
        inproc = key_value(clsid_key, '')
        check('InprocServer32 points at the built AuraApo.dll',
              inproc is not None
              and os.path.normcase(os.path.abspath(inproc))
              == os.path.normcase(os.path.abspath(DLL)),
              'inproc=%r' % (inproc,))
        check('InprocServer32 ThreadingModel is Both',
              key_value(clsid_key, 'ThreadingModel') == 'Both')
        r = subprocess.run(['regsvr32', '/s', '/u', DLL],
                           capture_output=True, timeout=120)
        check('regsvr32 unregister rc=0', r.returncode == 0,
              'rc=%d' % r.returncode)
        check('APO key gone after unregister', not key_exists(apo_key))
        check('CLSID InprocServer32 gone after unregister',
              not key_exists(clsid_key))
    finally:
        # 无条件还原运行前注册：异常/超时/断言失败都不得把正式版
        # APO 注册留在被删状态（TST1-33）。
        for sub in reg_roots:
            restore_tree(sub, saved[sub])
        restored = {sub: snapshot_tree(sub) for sub in reg_roots}
        check('pre-existing registration restored verbatim',
              restored == saved,
              'saved=%r restored=%r' % (saved, restored))

print()
if FAIL:
    print('APOREG FAILURES:', FAIL)
    sys.exit(1)
print('apo_register: all checks passed')
