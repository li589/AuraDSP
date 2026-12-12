# -*- coding: utf-8 -*-
"""state_source.py — AppModel 状态库合并读取器（源码契约冒烟共用）。

B2/B3 把 Windows 管线、Linux/Android 状态从 state_audio_modes.dart 拆成
`state.dart` 的 part；只读单文件的旧契约在机械迁移后会假红
（review-83caf966 finding-6）。本模块按 state.dart 的 part 指令收集实际
文件并返回合并文本，按方法名/语句检索即可跨 part 命中。

Dart 同库内不允许重复定义，因此合并文本对 func_body/method_body 这类
“首个匹配”检索是安全的。
"""
import os
import re


def state_library_source(lib_dir):
    """lib_dir: auradsp_app/lib 目录；返回 state.dart + 全部 part 的合并文本。"""
    core = os.path.join(str(lib_dir), "core")
    main_path = os.path.join(core, "state.dart")
    with open(main_path, encoding="utf-8-sig", errors="replace") as handle:
        main = handle.read()
    chunks = [main]
    parts = re.findall(r"^\s*part\s+['\"]([^'\"]+)['\"];", main, re.M)
    if not parts:
        raise ValueError("state.dart 无 part 指令：合并读取面为空（TST1-36）")
    for rel in parts:
        path = os.path.normpath(os.path.join(core, rel))
        # part 缺失不得静默跳过：合并文本缺段会让 not-in 断言恒真。
        if not os.path.isfile(path):
            raise FileNotFoundError("state part 缺失: %s" % path)
        with open(path, encoding="utf-8-sig", errors="replace") as handle:
            chunks.append(handle.read())
    return "\n".join(chunks)
