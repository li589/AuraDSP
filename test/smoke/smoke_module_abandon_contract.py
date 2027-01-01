#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_module_abandon_contract — 按次加载 token/所有权 API 契约（PLG-60）。

背景（2026-12-10 Carla 卸载闪退定罪，见 engine/platform/port/module.h）：
VST2 实例走完 activate→process→deactivate→DESTROY 后真卸载（dlclose /
FreeLibrary）会让 DPF/JUCE 系插件在加载期注册的 TLS/GType 等进程级状态
被销毁，宿主随后在任意线程 abort。铁律是：凡被格式实例类真正实例化过的
VST2 模块，卸载一律只登记泄漏、禁止真卸载。

旧 API 的 module_abandon 只是登记、module_close 不查登记表，铁律靠调用方
纪律；且不能简单让 module_close 查全局名单——同一映像被元数据扫描再次
LoadLibrary/dlopen 时引用计数 +1，那次扫描结束必须照常 close 还回自己
这一份。PLG-60 改为按次加载 token/所有权 API：
  * 每次 module_open_utf8 返回独立 ModuleLoadToken，拥有该次加载的一份
    引用计数；释放必须走 module_release(token)；
  * token 的释放策略 Close（默认，真卸载）/ Abandon（只登记泄漏）由
    port 层 module_release 强制执行；
  * 不再公开裸句柄的 module_close / module_abandon，调用方无法绕过 token。

本门禁钉住：
  1. module.h 声明 token/所有权 API，且不再声明裸 module_close/module_abandon；
  2. 三平台 module_release 的 Abandon 分支不含 dlclose/FreeLibrary，Close
     分支才真正卸载；module_mark_abandoned 只置 Abandon；
  3. VST2 实例层零裸 close/abandon，打开后标记 Abandon，释放只走 module_release；
  4. VST2 元数据 TempModule 析构只走 module_release，VSTPluginMain 前标记 Abandon；
  5. CLAP/VST3 实例层保持默认 Close（走 module_release，不标记 Abandon）。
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
    check("module.h 声明 ModuleLoadToken", "struct ModuleLoadToken" in header)
    check("module.h 声明 ModuleReleaseMode/Outcome",
          "enum class ModuleReleaseMode" in header and
          "enum class ModuleReleaseOutcome" in header)
    check("module.h 声明 module_open_utf8 返回 token",
          "ModuleLoadToken module_open_utf8(const char* utf8_path);" in header)
    check("module.h 声明 module_mark_abandoned",
          "void module_mark_abandoned(ModuleLoadToken& token);" in header)
    check("module.h 声明 module_release",
          "ModuleReleaseOutcome module_release(ModuleLoadToken& token);" in header)
    check("module.h 不再公开裸 module_close/module_abandon",
          "void module_close(void*" not in header and
          "void module_abandon(void*" not in header)

    for rel in PORTS:
        src = read(rel)
        base = os.path.basename(rel)
        check("module_open_utf8 返回 token — " + base,
              "ModuleLoadToken module_open_utf8(const char* utf8_path)" in src)
        body = function_body(src, "ModuleReleaseOutcome module_release(ModuleLoadToken& token)")
        check("module_release 存在 — " + base, body is not None)
        if body:
            i = body.find("if (token.releaseMode == ModuleReleaseMode::Abandon)")
            j = body.find("return ModuleReleaseOutcome::Abandoned;", i) if i >= 0 else -1
            abandon_branch = body[i:j] if i >= 0 and j >= 0 else ""
            unload = "dlclose(" if "dlclose(" in body else "FreeLibrary("
            check("module_release 的 Abandon 分支不卸载 — " + base,
                  bool(abandon_branch) and "dlclose(" not in abandon_branch and
                  "FreeLibrary(" not in abandon_branch)
            check("module_release 的 Close 分支真正卸载 — " + base,
                  unload in body and "ModuleReleaseOutcome::Closed" in body)
        mark = function_body(src, "void module_mark_abandoned(ModuleLoadToken& token)")
        check("module_mark_abandoned 只置 Abandon — " + base,
              mark is not None and "ModuleReleaseMode::Abandon" in mark and
              "dlclose(" not in mark and "FreeLibrary(" not in mark)

    inst = read("engine/plugins/formats/vst2/vst2_instance.cpp")
    closes = inst.count("platform::module_close(")
    abandons = inst.count("platform::module_abandon(")
    releases = inst.count("platform::module_release(")
    check("VST2 实例层不出现裸 module_close/module_abandon",
          closes == 0 and abandons == 0, "close=%d abandon=%d" % (closes, abandons))
    check("VST2 实例层打开后标记 Abandon 并只走 module_release",
          "platform::module_mark_abandoned(m_module)" in inst and releases >= 4,
          "release=%d" % releases)

    meta = read("engine/plugins/formats/vst2/vst2_metadata.cpp")
    dtor = function_body(meta, "~TempModule()")
    check("VST2 元数据 TempModule 析构只走 module_release",
          dtor is not None and "platform::module_release(module)" in dtor and
          "module_close" not in dtor and "module_abandon" not in dtor)
    check("VST2 元数据在 VSTPluginMain 前标记 Abandon",
          "platform::module_mark_abandoned(module.module)" in meta and
          "module_close" not in meta and "module_abandon" not in meta)

    # CLAP/VST3 实例层保持默认 Close：走 module_release，不标记 Abandon。
    for rel in ("engine/plugins/formats/clap/clap_instance.cpp",
                "engine/plugins/formats/vst3/vst3_instance.cpp"):
        src = read(rel)
        check("CLAP/VST3 实例层走 module_release 默认 Close — "
              + os.path.basename(os.path.dirname(rel)),
              "platform::module_release(" in src and
              "platform::module_close(" not in src and
              "platform::module_abandon(" not in src and
              "platform::module_mark_abandoned(" not in src)

    direct = read("engine/plugins/tests/plugin_host_direct.cpp")
    check("plugin_host_direct 迁移到 token API 并含 token 行为测试",
          "ModuleLoadToken" in direct and
          "ModuleReleaseOutcome::Abandoned" in direct and
          "ModuleReleaseOutcome::Closed" in direct and
          "module_close" not in direct and "module_abandon" not in direct)

    if FAILS:
        print("MODULE_ABANDON_CONTRACT FAILURES:", FAILS)
        return 1
    print("module_abandon_contract: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
