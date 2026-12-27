#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""run.py — tools/ 的唯一对外入口（统一调用器）。

背景：tools/ 过去有 10+ 个平级子目录与 8 个根级薄转发，调用方各自拼路径，
导致「脚本在哪」成为隐性契约（test/ 里 18 处写死 tools/lib/viz_frame.py）。
本调用器把「位置」从调用方收回注册表，调用方只认名字。

用法：
    python tools/run.py list                 列出全部工具（按 group 分组）
    python tools/run.py list --group gate    只看某一组
    python tools/run.py gate abi             跑 ABI 门禁
    python tools/run.py gate all             跑全部门禁（跳过 manual_only）
    python tools/run.py test tools           跑工具自身测试
    python tools/run.py <name> [args...]     调任意已注册工具，参数原样透传

设计约定：
  * 零第三方依赖：注册表是 JSON，只用标准库；
  * 平台门禁：registry 里 platforms 不含当前平台时明确拒绝，不让脚本神秘失败；
  * 编码统一：子进程一律 UTF-8，日志落 tools/logs/（不污染仓库根）；
  * 退出码透传：shell 里可直接 `run.py gate all || exit 1`。

新增工具：先在 tools/registry.json 登记，再写脚本。未登记的脚本 run.py 调不到。

兼容性：只用标准库；`from __future__ import annotations` 让 `dict | None`
这类注解在 3.7+ 都不会被求值，CI 的 Ubuntu 默认 Python 版本变化不影响。
"""
from __future__ import annotations

import argparse
import codecs
import json
import os
import platform
import subprocess
import sys
import threading
import time
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
ROOT = TOOLS.parent
REGISTRY = TOOLS / "registry.json"
LOG_DIR = TOOLS / "logs"

# 日志保留策略：每次执行写一个 name-<ts>.log，`gate all` 一次就是 8 个。
# 不清理会无限增长（94 个文件只用了几小时）。按「每个工具保留最近 N 次」
# 而不是按时间，因为低频工具（一年跑一次）的日志也有诊断价值。
LOG_KEEP_PER_TOOL = 5

# 本进程的 stdout/stderr 钉 UTF-8：注册表与工具描述含中文，宿主控制台
# 编码不可控（Windows 开发机 GBK、CI cp1252），不钉会在 print 时抛
# UnicodeEncodeError 崩掉整个调用器（与 win_env_sanitize.py 同型教训）。
for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        try:
            _stream.reconfigure(encoding="utf-8", errors="replace",
                                line_buffering=True)
        except (ValueError, OSError):
            pass  # 已被重定向到不支持重配的流时保持原样

# 平台归一：registry 与这里用同一套名字
PLATFORM = {"windows": "win", "linux": "linux", "darwin": "mac"}.get(
    platform.system().lower(), platform.system().lower())


def load_registry() -> dict:
    """读注册表；缺失即失败（不允许静默降级成「随便找找」）。"""
    if not REGISTRY.is_file():
        sys.exit(f"[run.py] 缺少注册表 {REGISTRY}；tools 工具必经注册后调用")
    data = json.loads(REGISTRY.read_text(encoding="utf-8"))
    defaults = data.get("defaults", {})
    for t in data["tools"]:
        t.setdefault("platforms", defaults.get("platforms", ["win", "linux", "mac"]))
        t.setdefault("interpreter", defaults.get("interpreter", "python"))
        t.setdefault("kind", "tool")
    return data


def find(reg: dict, name: str) -> dict | None:
    for t in reg["tools"]:
        if t["name"] == name:
            return t
    return None


def check_platform(tool: dict) -> None:
    if PLATFORM in tool["platforms"]:
        return
    sys.exit(
        f"[run.py] {tool['name']} 不支持当前平台 {PLATFORM}"
        f"（仅 {', '.join(tool['platforms'])}）")


def resolve(tool: dict) -> Path:
    p = (TOOLS / tool["path"]).resolve()
    if not p.is_file():
        sys.exit(f"[run.py] 注册项 {tool['name']} 指向的文件不存在："
                 f"{tool['path']}（注册表与磁盘已漂移）")
    return p


def command_for(tool: dict, path: Path) -> list[str]:
    """按 interpreter 组装启动命令。"""
    interp = tool["interpreter"]
    if interp == "pwsh":
        return ["pwsh", "-NoProfile", "-File", str(path)]
    if interp == "bash":
        return ["bash", str(path)]
    if interp == "cmd":
        # .bat/.cmd 必须经 cmd.exe /c 启动；直接执行会因找不到解释器失败。
        return ["cmd", "/c", str(path)]
    # python：Windows 上 `python`，其余 `python3` 优先
    exe = sys.executable or ("python" if PLATFORM == "win" else "python3")
    return [exe, str(path)]


def check_requirements(tool: dict) -> bool:
    """检查 requires 列出的前置路径；缺失时报 SKIP 而不是失败。

    有些门禁需要先出包（如 dist-manifest 需要 dist/<产品>-<平台>/）。
    把「环境没准备」和「内容有问题」分开，否则 gate all 会长期带假红。
    """
    missing = [r for r in tool.get("requires", [])
               if not (ROOT / r).exists()]
    if not missing:
        return True
    print(f"   SKIP 缺少前置：{', '.join(missing)}")
    return False


def _pump_stream(pipe, sink, parts: list[str], quiet: bool) -> None:
    """边读子进程管道边写终端/累积日志，避免长构建输出压到退出才吐。"""
    decoder = codecs.getincrementaldecoder("utf-8")("replace")
    try:
        while True:
            read1 = getattr(pipe, "read1", None)
            chunk = (read1(4096) if read1 is not None
                     else os.read(pipe.fileno(), 4096))
            if not chunk:
                break
            text = decoder.decode(chunk)
            if not text:
                continue
            parts.append(text)
            if not quiet:
                try:
                    sink.write(text)
                    sink.flush()
                except Exception:
                    pass
        tail = decoder.decode(b"", final=True)
        if tail:
            parts.append(tail)
            if not quiet:
                try:
                    sink.write(tail)
                    sink.flush()
                except Exception:
                    pass
    except Exception:
        pass
    finally:
        try:
            pipe.close()
        except Exception:
            pass


def run_tool(tool: dict, extra: list[str], quiet: bool = False,
             log: bool = True) -> tuple[int, float]:
    check_platform(tool)
    path = resolve(tool)
    cmd = command_for(tool, path) + extra

    env = dict(os.environ)
    env["PYTHONIOENCODING"] = "utf-8"
    env["PYTHONUTF8"] = "1"
    # 子进程 stdout 是管道时 Python 默认块缓冲；强制无缓冲，配合下面的
    # 流式读取让构建日志逐行实时出现。
    env["PYTHONUNBUFFERED"] = "1"
    # 剥离不完整的 GIT_CONFIG_* 环境：宿主/沙箱可能只设 GIT_CONFIG_COUNT
    # 而缺 GIT_CONFIG_KEY_0，使任何 git 命令以
    # 「missing config key GIT_CONFIG_KEY_0」退出 128，让依赖 git 的门禁假红。
    # 三者必须成对出现，缺一就整体剥掉（与 tools/probes/aoci_mcp.ps1 同口径）。
    #
    # 这是**默认行为**；toolchain.json 的 env 段可覆盖（值为 null 即删除，
    # 见 toolchain.py 的 overlay_env）。新设备部署时不必改这里的代码。
    gkeys = ["GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0"]
    if not all(env.get(k) for k in gkeys):
        for k in gkeys:
            env.pop(k, None)

    # 叠加 toolchain.json 的 env 段与 SDK/Android 变量（实现在 tools/lib/）
    try:
        _tc = _toolchain()
        if _tc is not None:
            env = _tc.overlay_env(env)
            # 把 toolchain 登记的 projectM 根导出成环境变量，
            # 由 CMakePresets.json 的 windows-x64 / linux-x64 预设消费
            # （预设里 cacheVariables 引用 $env{AURADSP_PROJECTM_ROOT}）。
            # 这是「toolchain.json → 标准 cmake --preset 构建」的唯一接缝。
            pm = _projectm_root(_tc)
            if pm:
                env["AURADSP_PROJECTM_ROOT"] = pm
                env.setdefault("AURADSP_BUILD_PROJECTM_BRIDGE", "ON")
    except Exception:  # noqa: BLE001  配置问题不得让调用器本身失败
        pass

    started = time.time()
    if not log:
        proc = subprocess.run(cmd, cwd=str(ROOT), env=env, text=True,
                              encoding="utf-8", errors="replace")
        return proc.returncode, time.time() - started

    proc = subprocess.Popen(cmd, cwd=str(ROOT), env=env,
                            stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE)
    out_parts: list[str] = []
    err_parts: list[str] = []
    threads = [
        threading.Thread(target=_pump_stream,
                         args=(proc.stdout, sys.stdout, out_parts, quiet),
                         daemon=True),
        threading.Thread(target=_pump_stream,
                         args=(proc.stderr, sys.stderr, err_parts, quiet),
                         daemon=True),
    ]
    for t in threads:
        t.start()
    try:
        rc = proc.wait()
    except KeyboardInterrupt:
        try:
            proc.terminate()
        except Exception:
            pass
        try:
            proc.wait()
        except Exception:
            pass
        raise
    finally:
        for t in threads:
            t.join()
    elapsed = time.time() - started

    LOG_DIR.mkdir(exist_ok=True)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    logfile = LOG_DIR / f"{tool['name']}-{stamp}.log"
    logfile.write_text(
        f"# {tool['name']} -> {tool['path']}\n"
        f"# argv: {' '.join(cmd)}\n"
        f"# rc={rc} {elapsed:.1f}s\n\n"
        f"{''.join(out_parts)}{''.join(err_parts)}", encoding="utf-8")
    prune_logs(tool["name"])
    return rc, elapsed


def _toolchain():
    """加载仓库根的 toolchain 模块；不可用时返回 None。

    配置/模块问题绝不能使调用器本身失败——工具链配置缺失时应当
    「按 PATH 继续跑」，诊断交给 `run.py check-toolchain`。
    """
    try:
        import importlib.util
        path = TOOLS / "lib" / "toolchain.py"
        if not path.is_file():
            return None
        spec = importlib.util.spec_from_file_location("aura_toolchain", path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod
    except Exception:  # noqa: BLE001
        return None


def _projectm_root(tc) -> str:
    """按当前平台/ABI 挑出可用的 projectM SDK 根；不可用返回空串。

    判据三条，缺一即不可用：
      1. 目录存在；
      2. 有 include/projectM-4/core.h（或 Release/include/...）；
      3. lib/（或 bin/、Release/src/libprojectM/）下有**与本 ABI 匹配**的库。

    **ABI 必须匹配，绝不跨族回退**：Windows 上 MSVC 只认 `projectM-4.lib`，
    MinGW 只认 `libprojectM-4.dll.a`。实测把 mingw 版喂给 MSVC 构建，
    CMake 得到 `AURADSP_PROJECTM_LIBRARY-NOTFOUND` 且 configure rc=1。
    宁可判定「不可用、桥关闭」，也不要让链接器拿到错误的库。

    登记了路径但尚未 build 过的情况很常见（Linux VM 实测：
    build/projectm-sdk/linux-x64/Release 里只有 config.h、没有 .so），
    此时返回空串，让桥保持关闭而不是让整个配置失败。
    """
    plat = PLATFORM
    is_mingw = bool(os.environ.get("MSYSTEM") or os.environ.get("MINGW_PREFIX"))

    # 候选顺序按平台；Windows 上**回退策略本身**就受 ABI 约束
    if plat == "win":
        order = (("projectm_windows_x64_mingw",)
                 if is_mingw else ("projectm_windows_x64_msvc",))
        allowed_libs = (["libprojectM-4.dll.a"] if is_mingw
                        else ["projectM-4.lib"])
    elif plat == "linux":
        order = ("projectm_linux_x64", "projectm")
        allowed_libs = ["libprojectM-4.so"]
    else:
        order = ("projectm_macos_arm64", "projectm_macos_x64", "projectm")
        allowed_libs = ["libprojectM-4.dylib", "libprojectM-4.so"]

    for key in order:
        root = tc.sdk(key)
        if not root or not Path(root).is_dir():
            continue
        r = Path(root)
        if not (r / "include" / "projectM-4" / "core.h").is_file():
            alt = r / "Release" / "include" / "projectM-4" / "core.h"
            if not alt.is_file():
                continue
            r = r / "Release"
        for libdir in (r / "lib", r / "bin", r / "Release" / "src" / "libprojectM"):
            if not libdir.is_dir():
                continue
            for name in allowed_libs:
                if (libdir / name).is_file():
                    return str(r)
                # 版本化 soname：libprojectM-4.so.4.2.0
                if any(libdir.glob(name + ".*")) and name.endswith(".so"):
                    return str(r)
    return ""


def prune_logs(name: str, keep: int = LOG_KEEP_PER_TOOL) -> int:
    """只保留该工具最近 keep 个日志，返回删除数。

    按工具分别保留而不是全局按时间：低频工具（一年跑一次）的日志
    也有诊断价值，不该被高频的 gate 挤掉。
    """
    try:
        logs = sorted(LOG_DIR.glob(f"{name}-*.log"),
                      key=lambda p: p.stat().st_mtime, reverse=True)
    except OSError:
        return 0
    removed = 0
    for old in logs[keep:]:
        try:
            old.unlink()
            removed += 1
        except OSError:
            pass  # 文件被占用（如正在查看）时保留，不阻断执行
    return removed


def cmd_list(reg: dict, group: str | None) -> int:
    groups: dict[str, list[dict]] = {}
    for t in reg["tools"]:
        groups.setdefault(t["group"], []).append(t)
    for g in sorted(groups):
        if group and g != group:
            continue
        print(f"\n[{g}]")
        for t in sorted(groups[g], key=lambda x: x["name"]):
            mark = ""
            if PLATFORM not in t["platforms"]:
                mark = f"  (仅 {','.join(t['platforms'])})"
            elif t.get("manual_only"):
                mark = "  (手动专用)"
            print(f"  {t['name']:<18} {t['desc']}{mark}")
    return 0


PLATFORM_TARGETS = ("windows", "linux", "android")


def cmd_group(reg: dict, group: str, targets: list[str]) -> int:
    """gate all / test tools 这类分组批量执行。"""
    # 复核（2026-12-17）：`test <name>` 此前被无条件短路成工具单测，
    # `test smoke` / `test dart-tests` 静默跑错对象。这里只把 `test tools`
    # （及无参）留给工具单测，其余交给下方通用的「all / 单个注册项」分派。
    if group == "test" and (not targets or targets == ["tools"]):
        # test 组按需跑：test tools => tools/tests 下的 unittest
        return run_tool_tests()
    # C-13（2026-12-27）：build/pack 取消 `all` 批量语义，改为显式平台名
    # （windows/linux/android）直达统一入口；`all` 明确拒绝，避免把组内
    # 平台专属/需参工具顺序跑一遍的脚枪。
    if group in ("build", "pack"):
        if not targets or targets[0].lower() == "all":
            print(f"[run.py] 已取消 `{group} all`；请用 `{group} windows|linux|android` "
                  f"或 `{group} --platform <p>`")
            return 2
        if targets[0].lower() in PLATFORM_TARGETS:
            tool = find(reg, group)
            if tool is None:
                sys.exit(f"[run.py] 未注册的工具：{group}")
            platform = targets[0].lower()
            rest = targets[1:]
            if any(a in ("--platform", "-p") or a.startswith("--platform=")
                   or a.startswith("-p=") for a in rest):
                print(f"[run.py] `{group} {platform}` 不能与 --platform 同时使用")
                return 2
            rc, _ = run_tool(tool, ["--platform", platform, *rest])
            return rc
    # 分组与工具同名时（如 `build`），批量执行必须排除同名工具本尊，
    # 避免递归调用自己。
    members = [t for t in reg["tools"]
               if t["group"] == group and t["name"] != group
               and not t.get("manual_only")]
    members = [t for t in members if PLATFORM in t["platforms"]]

    if targets == ["all"] or not targets:
        if not members:
            print(f"[run.py] 组 {group} 在当前平台没有可跑项")
            return 2
        results = []
        print(f"[run.py] 跑 {group} 组：{len(members)} 项\n")
        skipped = []
        for t in members:
            print(f"── {t['name']} ─ {t['desc']}")
            if not check_requirements(t):
                skipped.append(t["name"])
                print()
                continue
            # 复核（2026-12-17）：gate 组此前一律无参执行，engine-map /
            # dist-manifest 会走到「生成」分支写盘（前者改已跟踪的
            # engine/auradsp_engine.map），门禁永远无法判红。注册表用
            # check_args 声明各门禁的只校验参数。
            extra = list(t.get("check_args") or []) if group == "gate" else []
            rc, sec = run_tool(t, extra, log=True)
            status = "PASS" if rc == 0 else f"FAIL(rc={rc})"
            print(f"   {status}  {sec:.1f}s\n")
            results.append((t["name"], rc))
        failed = [n for n, rc in results if rc != 0]
        print("=" * 50)
        if not results:
            print(f"{group} 汇总结论：0/0 执行（全部跳过，零执行不判绿）")
            if skipped:
                print("跳过：" + ", ".join(skipped))
            return 2
        print(f"{group} 汇总结论：{len(results) - len(failed)}/{len(results)} 通过"
              + (f"，{len(skipped)} 项跳过（缺前置）" if skipped else ""))
        if skipped:
            print("跳过：" + ", ".join(skipped))
        if failed:
            print("失败：" + ", ".join(failed))
        return 0 if not failed else 1

    # 单个目标
    tool = find(reg, targets[0])
    if not tool:
        sys.exit(f"[run.py] 未注册的工具：{targets[0]}（先查 run.py list）")
    extra = targets[1:]
    # RV18-TLS-05：gate 单目标无显式参数时同样注入 check_args——
    # `gate engine-map` 此前走生成分支改写已跟踪的 .map，门禁写盘
    # 永不判红。用户显式传参（如 --write 重新生成）时尊重原样。
    if group == "gate" and not extra:
        extra = list(tool.get("check_args") or [])
    rc, _ = run_tool(tool, extra)
    return rc


def run_tool_tests() -> int:
    """跑 tools/tests/ 下全部 unittest（此前这 7 个测试无人调用，等同废测）。"""
    tdir = TOOLS / "tests"
    if not tdir.is_dir():
        print("[run.py] 没有 tools/tests 目录")
        return 0
    files = sorted(tdir.rglob("test_*.py"))
    if not files:
        print("[run.py] tools/tests 下没有 test_*.py")
        return 0
    print(f"[run.py] 跑工具自身测试：{len(files)} 个文件\n")
    failed = []
    for f in files:
        print(f"── {f.relative_to(TOOLS)}")
        proc = subprocess.run([sys.executable, str(f)], cwd=str(ROOT),
                              env={**os.environ, "PYTHONIOENCODING": "utf-8",
                                   "PYTHONUTF8": "1",
                                   "PYTHONUNBUFFERED": "1"},
                              text=True, encoding="utf-8", errors="replace")
        print(f"   {'PASS' if proc.returncode == 0 else 'FAIL'} "
              f"(rc={proc.returncode})\n")
        if proc.returncode != 0:
            failed.append(f.name)
    print("=" * 50)
    print(f"工具测试：{len(files) - len(failed)}/{len(files)} 通过")
    if failed:
        print("失败：" + ", ".join(failed))
    return 0 if not failed else 1


def cmd_verify(reg: dict) -> int:
    """一条命令跑完本地验证，**不需要先设任何环境变量**。

    业主口径（2026-12-15）：构建/测试/打包要能从根目录 json 自动跑起来。
    本命令依次执行：
        gate all  →  test tools  →  smoke  →  dart-tests
    步骤名与注册工具/分组名对偶（2026-12-17 T13）；dart-tests 在
    test 组注册，缺失时 verify 明确失败而不是静默跳过。
    并在开头打印本次自动解析到的构建产物清单——让人一眼看出哪些走了
    toolchain 配置、哪些走了系统 PATH、哪些缺失（缺失只会让相应用例
    SKIP，不会误报 FAIL）。
    """
    sys.path.insert(0, os.path.join(os.path.dirname(__file__), "lib"))
    artifacts_report: dict[str, str] = {}
    missing: list[str] = []
    try:
        import toolchain  # noqa: PLC0415

        applied = toolchain.export_artifacts_env()
        artifacts_report.update(applied)
        for name in ("projectm_bridge", "projectm_sdk_bin", "engine_windows",
                     "engine_linux", "plugin_host_x86"):
            if not toolchain.resolve_artifact(name):
                missing.append(name)
    except Exception:  # noqa: BLE001
        pass

    print("=" * 60)
    print("  AuraDSP 本地验证（零环境变量）")
    print("=" * 60)
    if artifacts_report:
        print("自动解析到的构建产物：")
        for k, v in artifacts_report.items():
            print(f"  {k} = {v}")
    if missing:
        print("未找到的产物（对应用例将 SKIP）：")
        for m in missing:
            print(f"  {m}")
    print()

    steps = verify_steps(reg)
    failed: list[str] = []
    for title, fn in steps:
        print(f"\n── {title} " + "─" * max(0, 50 - len(title)))
        try:
            rc = fn()
        except SystemExit as e:  # 子命令可能 sys.exit
            rc = e.code if isinstance(e.code, int) else 1
        # T11：平台不支持导致的全跳过（rc=2）不是失败；verify 已给
        # runner 传 --strict-env-skip，环境跳过（缺产物等）在 runner 内判 FAIL。
        if rc == 2 and title == "smoke":
            print(f"  SKIP {title}（平台不支持导致整脚本跳过，见 runner 汇总）")
            continue
        if rc != 0:
            failed.append(title)

    print("\n" + "=" * 60)
    if failed:
        print(f"verify 结论：{len(failed)} 项未通过 → {'、'.join(failed)}")
        return 1
    print("verify 结论：全部通过")
    return 0


def _run_registered_tool(reg: dict, name: str) -> int:
    """按注册名跑单个工具；缺失时返回 1（verify 不静默跳过）。"""
    tool = find(reg, name)
    if tool is None:
        print(f"  verify: 未注册 {name}（检查 registry/platforms）")
        return 1
    return run_tool(tool, [])[0]


def verify_steps(reg: dict) -> list[tuple[str, object]]:
    """verify 的四段步骤；名称与工具/分组名对偶，供测试钉住顺序。"""
    return [
        ("gate all", lambda: cmd_group(reg, "gate", ["all"])),
        ("test tools", lambda: run_tool_tests()),
        ("smoke", lambda: _run_smoke_suite()),
        ("dart-tests", lambda: _run_registered_tool(reg, "dart-tests")),
    ]


def _run_smoke_suite() -> int:
    """调 test/runner.py（它自己会注入产物，见其 _inject_artifacts）。

    verify 是发布前门禁：传 --strict-env-skip，缺产物/缺环境导致的
    rc=2 整脚本跳过判 FAIL；平台不支持的跳过仍由 runner 计 SKIP。
    PR CI 的 J3 保持裸跑（宽松），不启用 strict。
    """
    runner = os.path.join(os.path.dirname(os.path.dirname(
        os.path.abspath(__file__))), "test", "runner.py")
    if not os.path.isfile(runner):
        print("  跳过：找不到 test/runner.py")
        return 0
    env = dict(os.environ)
    env.setdefault("AURADSP_NO_UI", "1")
    return subprocess.run(
        [sys.executable, runner, "--strict-env-skip"], env=env).returncode


def main() -> int:
    reg = load_registry()

    if len(sys.argv) < 2 or sys.argv[1] in ("-h", "--help"):
        print(__doc__)
        print(f"当前平台：{PLATFORM}；已注册 {len(reg['tools'])} 个工具。")
        return 0 if len(sys.argv) >= 2 else 1

    first = sys.argv[1]
    rest = sys.argv[2:]

    if first == "list":
        group = None
        if "--group" in rest:
            group = rest[rest.index("--group") + 1]
        return cmd_list(reg, group)

    if first == "verify":
        return cmd_verify(reg)

    if first in ("gate", "test", "build", "gen", "pack"):
        if first in ("build", "pack"):
            # `build` / `pack` 同时是组名与统一入口工具名：
            #   无参或首参为选项 -> 调工具；首参为平台名 -> 统一入口 +
            #   --platform；否则（如 build sync-artifacts）走分组单目标。
            same_name_tool = find(reg, first)
            if same_name_tool is not None and (
                    not rest or rest[0].startswith("-")):
                rc, _ = run_tool(same_name_tool,
                                 direct_args(same_name_tool, rest))
                return rc
        return cmd_group(reg, first, rest)

    tool = find(reg, first)
    if not tool:
        sys.exit(f"[run.py] 未注册的工具：{first}\n"
                 f"        可用：python tools/run.py list")
    rc, _ = run_tool(tool, direct_args(tool, rest))
    return rc


def direct_args(tool: dict, rest: list[str]) -> list[str]:
    """直接调用 `run.py <name>` 的实参。

    与 cmd_group 的 gate 单目标同口径（RV18-TLS-05）：gate 组工具被无参
    直接调用时注入 check_args。2026-12-19 实测：`run.py param-contract-fresh`
    此前走生成分支把 fixture 就地重生并返回 0——门禁写盘、永不判红。
    用户显式传参（如 --write 重新生成）时尊重原样。
    """
    if tool.get("group") == "gate" and not rest:
        return list(tool.get("check_args") or [])
    return rest


if __name__ == "__main__":
    sys.exit(main())
