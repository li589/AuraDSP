"""`installer/android/pack.py` 的实现。

默认是「归集 + 校验」：复用 `flutter build` 已产出的 APK/AAB 与 KSU zip，
按发行名复制到 `--out`（默认 `dist/android/`），并写 SHA256 与 Android
清单。`--build` 才真正触发 Flutter/KSU 构建。

签名口径（用户 2026-12-04 裁定）：缺 `AURADSP_KEYSTORE*` 不失败，只告警；
debug 签名的产物照常归集，但清单标注 `debug`。签名损坏（apksigner/
jarsigner 返回非零）仍然失败。
"""

from __future__ import annotations

import argparse
import os
import platform as platform_mod
import sys
import unicodedata
from pathlib import Path

from .. import paths
from ..common import (argparse_config, die, log, open_progress_ui,
                      reconfigure_streams, ui_cancelled, ui_step, warn)
from ..naming import AndroidArtifactNames
from ..release_api import Gate
from . import artifacts, build as build_mod, signing


def parse_args(argv: list[str]) -> argparse.Namespace:
    ap = argparse.ArgumentParser(
        prog="pack.py (android)",
        description="AuraDSP Android 打包入口（APK/AAB/KSU；签名见 README）")
    ap.add_argument("--build", action="store_true",
                    help="先构建 Flutter APK/AAB、HAL 与 KSU 模块，再归集")
    ap.add_argument("--config", default="Release", type=argparse_config,
                    choices=("Release", "Debug"),
                    help="构建配置（Release/Debug，默认 Release；--build 与产物源选择均按此配置）")
    ap.add_argument("--out", type=Path, default=paths.ANDROID_DIST_DIR,
                    help="产物输出目录（默认 dist/android）")
    ap.add_argument("--ksu", choices=("auto", "require", "skip"), default="auto",
                    help="KSU 模块：auto=有 HAL .so 就打包（默认），"
                         "require=缺则失败，skip=跳过")
    ap.add_argument("--no-split", action="store_true", help="不产出 split APK")
    ap.add_argument("--no-universal", action="store_true", help="不产出 universal APK")
    ap.add_argument("--no-aab", action="store_true", help="不产出 AAB")
    ap.add_argument("--version", dest="version_override",
                    help="覆盖版本号（vXX.XX.X）")
    ap.add_argument("--what-if", action="store_true",
                    help="只推演路径与门禁，不构建/不复制/不写清单；"
                         "有阻塞门时退出码 2（可当门禁用）")
    ap.add_argument("--no-progress-ui", action="store_true",
                    help="不打开进度小窗（默认打开；等效 AURADSP_NO_UI=1）")
    return ap.parse_args(argv)


def _display_width(text: str) -> int:
    return sum(2 if unicodedata.east_asian_width(ch) in "WF" else 1 for ch in text)


def _pad(text: str, width: int) -> str:
    return text + " " * max(0, width - _display_width(text))


def print_gates(gates: list[Gate]) -> None:
    width = max(_display_width(g.name) for g in gates) + 2
    for g in gates:
        print(f"  {g.icon} {_pad(g.name, width)}{g.detail}")
    fails = [g for g in gates if g.status == "FAIL"]
    if fails:
        print(f"\n  {len(fails)} 项阻塞：{', '.join(g.name for g in fails)}")


def _preflight(args: argparse.Namespace, ver: dict[str, str],
               prop: dict[str, str],
               sources: dict[str, Path]) -> list[Gate]:
    gates: list[Gate] = []
    gates.append(Gate("平台", "OK", f"{sys.platform}/{platform_mod.machine()}"))

    flutter = build_mod.flutter_exe()
    if args.build:
        gates.append(Gate("Flutter", "OK" if flutter else
                          ("WARN" if args.what_if else "FAIL"),
                          flutter or "找不到 flutter（--build 需要）"))
    else:
        gates.append(Gate("Flutter", "OK" if flutter else "WARN",
                          flutter or "未找到（复用现有产物，不需要）"))

    sdk = signing.find_android_sdk()
    gates.append(Gate("Android SDK", "OK" if sdk else "WARN",
                      str(sdk) if sdk else "未找到；APK/AAB 验签将跳过"))

    apksigner = signing.find_apksigner()
    gates.append(Gate("apksigner", "OK" if apksigner else "WARN",
                      "可用" if apksigner else "未找到；APK 验签将跳过"))

    jarsigner = signing.find_jarsigner()
    gates.append(Gate("jarsigner", "OK" if jarsigner else "WARN",
                      jarsigner or "未找到；AAB 验签将跳过"))

    complete, _missing = signing.signing_env_status()
    gates.append(Gate("release 签名", "OK" if complete else "WARN",
                      signing.signing_env_detail()))

    if args.ksu == "skip":
        gates.append(Gate("KSU 模块", "OK", "跳过（--ksu skip）"))
    elif args.build:
        missing, _details = build_mod.hal_prerequisites(
            env=signing.child_signing_env(), root=paths.ROOT,
            hal_src=paths.ANDROID_HAL_EFFECT_DIR)
        hal_exists = paths.ANDROID_HAL_EFFECT_SO.is_file()
        if missing:
            prefix = ("HAL 构建前置缺失: " if hal_exists
                      else "缺 HAL 效果库且 HAL 构建前置缺失: ")
            detail = prefix + ", ".join(missing)
            if args.ksu == "require":
                gates.append(Gate("KSU 模块", "FAIL", detail))
            elif hal_exists:
                gates.append(Gate("KSU 模块", "WARN",
                                  detail + "（auto 将跳过 HAL 重建，沿用现有 .so；"
                                  "KSU 打包仍做全输入新鲜度检查，陈旧即失败）"))
            else:
                gates.append(Gate("KSU 模块", "WARN",
                                  detail + "（auto 将跳过 HAL/KSU）"))
        elif hal_exists:
            gates.append(Gate("KSU 模块", "OK",
                              f"HAL 效果库在位（{paths.ANDROID_HAL_EFFECT_SO.name}）；"
                              "构建阶段将重建"))
        elif args.ksu == "require":
            gates.append(Gate("KSU 模块", "OK",
                              "HAL 效果库将在构建阶段生成（--build，前置齐备）"))
        else:
            gates.append(Gate("KSU 模块", "WARN",
                              "缺 HAL 效果库；构建阶段将生成（--build）"))
    elif paths.ANDROID_HAL_EFFECT_SO.is_file():
        gates.append(Gate("KSU 模块", "OK",
                          f"HAL 效果库在位（{paths.ANDROID_HAL_EFFECT_SO.name}）"))
    elif args.ksu == "require":
        gates.append(Gate("KSU 模块", "FAIL",
                          f"缺 HAL 效果库: {paths.ANDROID_HAL_EFFECT_SO}"))
    else:
        gates.append(Gate("KSU 模块", "WARN",
                          "缺 HAL 效果库；auto 模式将跳过"))

    same = (prop["version"] == ver["AURADSP_TAG"]
            and prop["versionCode"] == ver["AURADSP_BUILD"])
    gates.append(Gate(
        "KSU 版本", "OK" if same else "WARN",
        f"module.prop {prop['version']}/code{prop['versionCode']}；"
        f"pubspec {ver['AURADSP_TAG']}/build{ver['AURADSP_BUILD']}"
        + ("" if same else "（模块独立版本线，确认是否有意）")))

    for mode, src in sources.items():
        if src.is_file():
            gates.append(Gate(f"产物/{mode}", "OK", src.name))
        elif args.build:
            gates.append(Gate(f"产物/{mode}", "OK", "构建后生成"))
        elif args.what_if:
            gates.append(Gate(f"产物/{mode}", "WARN", f"将缺失 {src.name}"))
        else:
            gates.append(Gate(f"产物/{mode}", "FAIL",
                              f"缺少 {src}（先 --build 或补构建）"))
    return gates


def _signature_report(sources: dict[str, Path],
                      env: dict[str, str] | None = None) -> dict[str, str]:
    """逐模式验签，返回 {模式: 签名描述}。

    INS-82（2026-12-28）：对**复制前的源产物**做（见 _main_impl 的调用点）；
    按模式而不是文件名返回，交付名由调用方按复制结果换算。
    """
    signatures: dict[str, str] = {}
    for mode, path in sources.items():
        if path.suffix.lower() not in (".apk", ".aab"):
            signatures[mode] = "KSU 模块（无 APK 签名）"
            continue
        info = signing.verify_artifact(path, env=env)
        signatures[mode] = signing.describe(info)
        if not info.available:
            warn(f"{path.name}: {signing.describe(info)}")
        elif not info.ok:
            raise die(f"{path.name} 验签失败：{info.detail}")
        elif info.debug:
            warn(f"{path.name}: {signing.describe(info)}")
        else:
            log(f"{path.name}: {signing.describe(info)}")
    return signatures


def main(argv: list[str]) -> int:
    if "--no-progress-ui" in argv:
        os.environ["AURADSP_NO_UI"] = "1"
    if any(a in argv for a in ("-h", "--help", "--what-if")):
        return _main_impl(argv)
    ui = open_progress_ui("AuraDSP 打包（Android）")
    try:
        rc = _main_impl(argv)
    except SystemExit as exc:
        if ui is not None:
            if exc.code in (0, None):
                ui.done(ok=True, text="")
            else:
                ui.done(ok=False, text=str(exc)[:120])
        raise
    if ui is not None:
        ui.done(ok=rc == 0, text="打包完成" if rc == 0 else f"退出码 {rc}")
    return rc


def _main_impl(argv: list[str]) -> int:
    reconfigure_streams()
    args = parse_args(argv)
    ver, prop, names = artifacts.resolve_all(args.version_override)
    sources = artifacts.artifact_sources(
        names, prop,
        split=not args.no_split,
        universal=not args.no_universal,
        aab=not args.no_aab,
        ksu=args.ksu,
        config=args.config,
    )

    gates = _preflight(args, ver, prop, sources)
    print(f"\nAuraDSP Android 打包（{ver['AURADSP_TAG']}，build {ver['AURADSP_BUILD']}）")
    print(f"  输出      {args.out}")
    print(f"  KSU       {prop['version']}/code{prop['versionCode']}（{args.ksu}）")
    print("\n门禁：")
    print_gates(gates)

    if args.what_if:
        print("\n（--what-if 只读；未构建、未复制、未写清单）")
        for mode, src in sources.items():
            print(f"  {mode:<12} {src.name} → {args.out / names.build(mode)}")
        blocking = [g for g in gates if g.status == "FAIL"]
        if blocking:
            # INS-82：只读推演也要如实报告「正式打包会在这里失败」。
            # 此前无条件 return 0，release_plan.run_pack(what_if=True) 以
            # check=True 调它也拿不到失败信号，--what-if 当不了门禁用。
            print(f"\n--what-if：{len(blocking)} 项阻塞"
                  f"（{', '.join(g.name for g in blocking)}），"
                  "正式打包会在这里失败。退出码 2。")
            return 2
        return 0

    blocking = [g for g in gates if g.status == "FAIL"]
    if blocking:
        raise die("预检未通过：" + "；".join(
            f"{g.name}={g.detail}" for g in blocking))

    child_env = signing.child_signing_env()
    if args.build:
        if ui_cancelled():
            raise die("用户从进度窗取消打包")
        ui_step("构建")
        build_mod.build_all(ksu=args.ksu, env=child_env, config=args.config)
        sources = artifacts.artifact_sources(
            names, prop,
            split=not args.no_split,
            universal=not args.no_universal,
            aab=not args.no_aab,
            ksu=args.ksu,
            config=args.config,
        )

    if ui_cancelled():
        raise die("用户从进度窗取消打包")
    ui_step("归集与校验")
    missing = [f"{mode}: {src}" for mode, src in sources.items()
               if not src.is_file()]
    if missing:
        raise die("Android 构建产物缺失：\n  " + "\n  ".join(missing)
                  + "\n先运行 `python installer/android/pack.py --build`，"
                    "或检查 Flutter 构建输出。")

    problems = artifacts.validate_sources(sources, prop)
    if problems:
        raise die("Android 产物结构校验失败：\n  " + "\n  ".join(problems))

    # INS-82（2026-12-28）：验签在复制之前、对源产物做。此前先 copy 再对
    # 交付件验签：验签失败时新产物已经落进 out 目录，而 SHA256SUMS 与
    # manifest 还是旧的——「新产物 + 旧清单」的混合态可能被后续步骤
    # （release.py 的 collect/post_check）当交付物取走。
    signatures = _signature_report(sources, env=child_env)
    produced = artifacts.copy_artifacts(sources, args.out, names)
    artifacts.write_sha256sums(args.out, list(produced.values()))
    artifacts.write_manifest(
        args.out, ver, prop, list(produced.values()),
        {produced[mode].name: sig for mode, sig in signatures.items()})

    print(f"\ndone. artifacts in {args.out}:")
    for mode in ("arm64-v8a", "armeabi-v7a", "universal", "aab", "ksu"):
        p = produced.get(mode)
        if p is not None:
            print(f"  {p.name}  ({p.stat().st_size / 1e6:.1f} MB)")
    return 0
