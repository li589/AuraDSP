#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_module_abandon_contract — 已实例化 VST2 模块「只泄漏不卸载」的静态契约（PLG-60）。

背景（2026-12-10 Carla 卸载闪退定罪，见 engine/platform/port/module.h）：
VST2 实例走完 activate→process→deactivate→DESTROY 后真卸载（dlclose /
FreeLibrary）会让 DPF/JUCE 系插件在加载期注册的 TLS/GType 等进程级状态
被销毁，宿主随后在任意线程 abort。铁律是：凡被格式实例类真正实例化过的
VST2 模块，卸载一律 module_abandon（登记泄漏），禁止 module_close。

module_abandon 在 port 层只是登记，module_close 不查登记表——这是有意的：
同一映像之后被元数据扫描再次 LoadLibrary/dlopen 时引用计数 +1，那次扫描
结束必须照常 close 把自己这一份还回去；若 close 见到登记过的句柄就拒绝，
每次扫描都会多留一份引用。「是否把铁律下沉到 port 层强制」属裁定。

在本裁定之前，这条纪律只靠调用方自觉。本门禁把它钉成可机检的契约：
  1. module_abandon 的各平台实现只登记，函数体内不得出现 dlclose/FreeLibrary；
  2. VST2 实例层（vst2_instance.cpp）不得出现任何 platform::module_close 调用；
  3. VST2 元数据扫描（vst2_metadata.cpp 的 TempModule）只在「从未实例化」
     的分支上 module_close，已实例化分支走 module_abandon。
新增调用方漏用 abandon 时这里判红。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FAILS = []


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return f.read()


def check(name, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail and not cond else ""))
    if not cond:
        FAILS.append(name)


def function_body(src, signature_prefix):
    """取以 signature_prefix 开头的那一行起、到配平的右花括号为止的函数体。"""
    i = src.find(signature_prefix)
    if i < 0:
        return None
    j = src.find("{", i)
    depth = 0
    for k in range(j, len(src)):
        if src[k] == "{":
            depth += 1
        elif src[k] == "}":
            depth -= 1
            if depth == 0:
                return src[j:k + 1]
    return None


PORTS = (
    "engine/plugins/platform/win32/plugin_module.cpp",
    "engine/platform/linux/module_linux.cpp",
    "engine/platform/android/module_android.cpp",
)


def main():
    header = read("engine/platform/port/module.h")
    check("module.h 声明 module_abandon", "void module_abandon(void* module);" in header)
    check("module.h 写明适用面（仅 VST2 实例；CLAP/VST3 与扫描类维持 close）",
          "仅格式实例类" in header and "元数据/扫描类短开模块" in header)

    for rel in PORTS:
        src = read(rel)
        body = function_body(src, "void module_abandon(void* module)")
        ok = body is not None and "dlclose(" not in body and "FreeLibrary(" not in body
        check("module_abandon 只登记不卸载 — " + os.path.basename(rel), ok)

    inst = read("engine/plugins/formats/vst2/vst2_instance.cpp")
    closes = inst.count("platform::module_close(")
    abandons = inst.count("platform::module_abandon(")
    check("VST2 实例层不出现 module_close（已实例化模块只 abandon）",
          closes == 0 and abandons >= 4, "close=%d abandon=%d" % (closes, abandons))

    meta = read("engine/plugins/formats/vst2/vst2_metadata.cpp")
    dtor = function_body(meta, "~TempModule()")
    ok = dtor is not None
    if ok:
        branches = dtor.split("if (instantiated)", 1)
        ok = (len(branches) == 2
              and "module_abandon(module)" in branches[1].split("} else {", 1)[0]
              and "module_close(module)" in branches[1].split("} else {", 1)[1])
    check("VST2 元数据扫描：已实例化分支 abandon，未实例化分支 close", ok)

    # 其它格式（CLAP/VST3）按 module.h 的口径维持 module_close：这里是文档
    # 事实的锚点，口径若改需同步改 module.h 与本门禁。
    for rel in ("engine/plugins/formats/clap/clap_instance.cpp",
                "engine/plugins/formats/vst3/vst3_instance.cpp"):
        check("CLAP/VST3 实例层仍走 module_close（口径见 module.h）— "
              + os.path.basename(os.path.dirname(rel)),
              "platform::module_close(" in read(rel)
              and "platform::module_abandon(" not in read(rel))

    if FAILS:
        print("MODULE_ABANDON_CONTRACT FAILURES:", FAILS)
        return 1
    print("module_abandon_contract: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
