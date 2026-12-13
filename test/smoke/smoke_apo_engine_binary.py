# smoke_apo_engine_binary.py — 住 audiodg 的两个产物的二进制纪律门（设计 D2）
#
# auradsp_engine_apo.dll 与 AuraApo.dll 都要住进 audiodg（全 CFG 进程 +
# LPAC）：纪律必须在产物层成立，光看 CMake 旗标不够——本门纯 Python
# 解析 PE 本体断言：
#   ① 导出面：引擎的 auradsp_create / auradsp_abi、COM 入口的
#      DllGetClassObject 等四件在位（.def 表面未丢）；
#   ② 导入表：不得出现动态 CRT（vcruntime140*/msvcp140*/concrt140/
#      vccorlib140）——/MT 的证据；ucrtbase 是 Windows 系统组件，不禁；
#   ③ 导入面：每一条导入都必须已登记（ALLOWED_IMPORTS）或是系统 API 集
#      （api-ms-win-* / ext-ms-*）——新导入先登记、再进产物；
#   ④ Load Config：CFG 函数表在位（GuardFlags 的
#      IMAGE_GUARD_CF_FUNCTION_TABLE_PRESENT + 函数计数 > 0）；
#   ⑤ 反向对照：同一套规则审本地引擎（/MD、不设防 CFG）必须判红——
#      审计器自己失效时本门跟着红，不会静默变绿。
#
# 来历：2026-11-10 Part I 收口第 6 条把「CI 无导入表审计步骤、AuraApo.dll
# 未做导入表单列复核」登记为已知缺口——J5 只构建引擎，AuraApo.dll 在 J5b
# 构建而那里没有 PE 门。2026-12-13 补齐：两个产物各自独立 SKIP（文件缺席
# 不拖累另一个），J5 与 J5b 各在构建后调用；runner 登记 PLATFORM_WINDOWS。
import os
import struct
import sys

# Windows 控制台多为 cp1252：中文标签 print 会 UnicodeEncodeError
# 让门自杀（2026-11-10 J5 实测）；放宽为 replace 只损字形不损裁定。
try:
    sys.stdout.reconfigure(errors='replace')
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEFAULT_DLL = os.path.join(
    ROOT, 'core', 'desktop', 'windows', 'out', 'Release', 'auradsp_engine_apo.dll')
# COM 入口 DLL：路径口径同 smoke_apo_register.py（windows-drivers 构建真相源）。
DEFAULT_COM_DLL = os.path.join(
    ROOT, 'core', 'desktop', 'windows-drivers', 'out', 'Release', 'AuraApo.dll')
# 反向对照样本：本地引擎（住 App 进程，/MD）。只用于证明规则会咬，缺席即跳过对照。
DEFAULT_CONTROL_DLL = os.path.join(
    ROOT, 'core', 'desktop', 'windows', 'out', 'Release', 'auradsp_engine.dll')
BANNED_IMPORTS = {
    'vcruntime140.dll', 'vcruntime140_1.dll', 'vcruntime140d.dll',
    'msvcp140.dll', 'msvcp140_1.dll', 'msvcp140_2.dll', 'msvcp140d.dll',
    'msvcp140_atomic_wait.dll',
    'concrt140.dll', 'vccorlib140.dll',
}
# 导入白名单（2026-12-13 实测登记）：audiodg 内只许系统组件。实测
# auradsp_engine_apo.dll = version/kernel32/user32/ole32 +
# api-ms-win-core-synch，AuraApo.dll = ole32/kernel32。API 集
# （api-ms-win-* / ext-ms-*）随 SDK 版本增减，按前缀放行；其余任何新
# 导入都要先写进这张表——门会红着等人来登记。
ALLOWED_IMPORTS = {
    'kernel32.dll', 'ole32.dll', 'user32.dll', 'advapi32.dll', 'version.dll',
}
ENGINE_EXPORTS = ('auradsp_create', 'auradsp_abi')
COM_EXPORTS = ('DllCanUnloadNow', 'DllGetClassObject',
               'DllRegisterServer', 'DllUnregisterServer')
FAIL = []


def check(cond, label):
    print(('  PASS ' if cond else '  FAIL ') + label)
    if not cond:
        FAIL.append(label)


class PE:
    def __init__(self, data):
        self.d = data
        assert data[:2] == b'MZ', 'not a PE (no MZ)'
        self.pe_off = struct.unpack_from('<I', data, 0x3C)[0]
        assert data[self.pe_off:self.pe_off + 4] == b'PE\0\0', 'no PE signature'
        coff = self.pe_off + 4
        self.machine, self.nsec = struct.unpack_from('<HH', data, coff)
        opt_size = struct.unpack_from('<H', data, coff + 16)[0]
        self.opt = coff + 20
        magic = struct.unpack_from('<H', data, self.opt)[0]
        assert magic == 0x20B, f'expected PE32+ optional header, got {magic:#x}'
        self.dirs = self.opt + 112  # 数据目录起始（PE32+）
        self.sections = []
        sec_off = self.opt + opt_size
        for i in range(self.nsec):
            o = sec_off + 40 * i
            _name, vsize, vaddr, rawsize, rawptr = struct.unpack_from(
                '<8sIIII', data, o)
            self.sections.append((vaddr, max(vsize, 1), rawptr, rawsize))

    def dir(self, idx):
        return struct.unpack_from('<II', self.d, self.dirs + 8 * idx)

    def rva2off(self, rva):
        for vaddr, vsize, rawptr, rawsize in self.sections:
            if vaddr <= rva < vaddr + max(vsize, rawsize):
                return rawptr + (rva - vaddr)
        raise ValueError(f'RVA {rva:#x} not in any section')

    def cstr(self, off):
        end = self.d.index(b'\0', off)
        return self.d[off:end].decode('ascii', 'replace')

    def imports(self):
        rva, _size = self.dir(1)
        out = []
        if rva == 0:
            return out
        off = self.rva2off(rva)
        while True:
            fields = struct.unpack_from('<IIIII', self.d, off)
            if fields == (0, 0, 0, 0, 0):
                break
            out.append(self.cstr(self.rva2off(fields[3])).lower())
            off += 20
        return out

    def exports(self):
        rva, _size = self.dir(0)
        out = []
        if rva == 0:
            return out
        off = self.rva2off(rva)
        n_names = struct.unpack_from('<I', self.d, off + 24)[0]
        names_rva = struct.unpack_from('<I', self.d, off + 32)[0]
        names_off = self.rva2off(names_rva)
        for i in range(n_names):
            name_rva = struct.unpack_from('<I', self.d, names_off + 4 * i)[0]
            out.append(self.cstr(self.rva2off(name_rva)))
        return out

    def load_config_guard(self):
        """→ (guard_flags, cf_function_count) 或 None（无 Load Config）。"""
        rva, size = self.dir(10)
        if rva == 0 or size < 148:
            return None
        off = self.rva2off(rva)
        # IMAGE_LOAD_CONFIG_DIRECTORY64：GuardCFFunctionTable @128、
        # GuardCFFunctionCount @136、GuardFlags @144。
        _table, count = struct.unpack_from('<QQ', self.d, off + 128)
        flags = struct.unpack_from('<I', self.d, off + 144)[0]
        return flags, count


def is_api_set(name):
    return name.startswith('api-ms-win-') or name.startswith('ext-ms-')


R_NO_CRT = '导入表无动态 CRT（/MT 证据）'
R_ALLOWLIST = '导入面全部已登记（白名单 + API 集）'
R_CFG_FLAG = 'CFG 函数表标志在位'
R_CFG_COUNT = 'CFG 函数计数 > 0'


def audit(label, path, need_exports, quiet=False):
    """按 audiodg 纪律审一个 PE。→ {规则名: 通过与否}；quiet 只算不打印。"""
    pe = PE(open(path, 'rb').read())
    exps = pe.exports()
    imps = pe.imports()
    guard = pe.load_config_guard()
    bad = sorted(set(imps) & BANNED_IMPORTS)
    unregistered = sorted(
        i for i in imps if i not in ALLOWED_IMPORTS and not is_api_set(i))
    rules = {
        'machine x64': pe.machine == 0x8664,
        **{'export ' + e + ' 在位': e in exps for e in need_exports},
        'imports 含 kernel32.dll（解析健全性）': 'kernel32.dll' in imps,
        R_NO_CRT: not bad,
        R_ALLOWLIST: not unregistered,
        'Load Config 目录在位': guard is not None,
        R_CFG_FLAG: bool(guard and guard[0] & 0x100),
        R_CFG_COUNT: bool(guard and guard[1] > 0),
    }
    if quiet:
        return rules
    print(f'target[{label}]: {path}')
    print('    imports: ' + ', '.join(imps))
    detail = {
        R_NO_CRT: (': ' + str(bad)) if bad else '',
        R_ALLOWLIST: (': ' + str(unregistered)) if unregistered else '',
        R_CFG_FLAG: f' (GuardFlags={guard[0]:#x})' if guard else '',
        R_CFG_COUNT: f' (count={guard[1]})' if guard else '',
    }
    for name, ok in rules.items():
        check(ok, f'[{label}] {name}' + detail.get(name, ''))
    return rules


def main():
    engine = os.environ.get('AURADSP_APO_DLL', DEFAULT_DLL)
    com = os.environ.get('AURADSP_APO_COM_DLL', DEFAULT_COM_DLL)
    control = os.environ.get('AURADSP_MD_CONTROL_DLL', DEFAULT_CONTROL_DLL)
    audited = 0
    for label, path, exps in (('engine', engine, ENGINE_EXPORTS),
                              ('apo-com', com, COM_EXPORTS)):
        if not os.path.exists(path):
            # 只跳过缺席的那个产物，另一个照审（J5 没有 AuraApo.dll、
            # J5b 没有 windows/out 下的引擎，两个作业各审各的）。
            print(f'  SKIP [{label}] (missing {path})')
            continue
        audit(label, path, exps)
        audited += 1

    if os.path.exists(control):
        rules = audit('control', control, ENGINE_EXPORTS, quiet=True)
        check(not rules[R_NO_CRT], f'[control] /MD 样本被判「{R_NO_CRT}」')
        check(not rules[R_CFG_COUNT], f'[control] 不设防样本被判「{R_CFG_COUNT}」')
        check(not rules[R_ALLOWLIST], f'[control] /MD 样本被判「{R_ALLOWLIST}」')
    elif audited == 0:
        print(f'smoke_apo_engine_binary: SKIP (no target; {engine})')
        return 0
    else:
        print(f'  SKIP [control] (missing {control})')

    print('smoke_apo_engine_binary: ' + ('FAIL' if FAIL else 'PASS'))
    return 1 if FAIL else 0


if __name__ == '__main__':
    sys.exit(main())
