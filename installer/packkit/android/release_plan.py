"""Android 发布策略（`installer/release.py --platform android`）。

与 Windows/Linux 的结构差异：

- **单档位 `release`**：Android 没有资源档位；APK/AAB/KSU 一次全出。
- **签名走 env**：`AURADSP_KEYSTORE*` 四变量缺一，Gradle 回退 debug 签名；
  发布编排只告警，不阻塞（用户 2026-12-04 裁定）。四变量齐备时自动升
  production（RV18-TLS-01，与 Windows INS-24 编排默认 production 对齐）：
  已配置正式签名却产出 debug 签名/验签不可用即 fail-closed。`--sign` 是
  Windows Setup 专用参数，Android 传了直接拒绝，避免误以为它在给 APK 签名。
- **自检在 pack.py 与 post_check 两处**：pack.py 校验构建输出，post_check
  校验归集后的交付名文件；两处都用同一套 `artifacts` 纯函数。
"""

from __future__ import annotations

import platform as platform_mod
import subprocess
import sys
from pathlib import Path

from .. import paths
from ..common import die, log, warn
from ..deliver import DeliveryItem
from ..naming import ANDROID_MODES, AndroidArtifactNames
from ..release_api import Gate
from . import signing
from ..version import resolve_version
from . import artifacts, build as build_mod, signing

PACK_PY = paths.ANDROID_DIR / "pack.py"


def _signing_complete(env: dict[str, str] | None) -> bool:
    """正式签名四变量是否齐备（RV18-TLS-01 自动升 production 的判据）。"""
    if not env:
        return False
    return all((env.get(name) or "").strip()
               for name in signing.SIGNING_ENV_VARS)


def _sources(names: AndroidArtifactNames, prop: dict[str, str],
             ksu: str) -> dict[str, Path]:
    return artifacts.artifact_sources(names, prop, ksu=ksu)


class AndroidPlan:
    name = "android"

    def __init__(self, ksu: str = "auto") -> None:
        self.ksu = ksu

    # ---- 门禁 ----
    def preflight(self, tiers: list[str], *, strict: bool = False) -> list[Gate]:
        gates: list[Gate] = [
            Gate("平台", "OK", f"{sys.platform}/{platform_mod.machine()}"),
        ]

        if not PACK_PY.is_file():
            gates.append(Gate("pack.py", "FAIL", f"缺失 {PACK_PY}"))
        else:
            gates.append(Gate("pack.py", "OK", PACK_PY.name))

        try:
            ver = resolve_version()
            prop = artifacts.read_module_prop()
            names = artifacts.module_names(ver, prop)
        except SystemExit as exc:
            gates.append(Gate("版本/KSU 元数据", "FAIL", str(exc)[:120]))
            return gates

        sources = _sources(names, prop, self.ksu)
        missing = [mode for mode, src in sources.items() if not src.is_file()]
        flutter = build_mod.flutter_exe()
        if missing and not flutter:
            gates.append(Gate(
                "构建产物", "FAIL",
                f"缺 {', '.join(missing)} 且找不到 flutter（先构建或装 Flutter）"))
        elif missing:
            gates.append(Gate(
                "构建产物", "WARN",
                f"缺 {', '.join(missing)}；--build 会重新构建"))
        else:
            gates.append(Gate("构建产物", "OK",
                              f"{len(sources)} 件齐备"))

        sdk = signing.find_android_sdk()
        gates.append(Gate("Android SDK", "OK" if sdk else "WARN",
                          str(sdk) if sdk else "未找到；验签将跳过"))
        apksigner = signing.find_apksigner()
        gates.append(Gate("apksigner", "OK" if apksigner else "WARN",
                          "可用" if apksigner else "未找到；APK 验签将跳过"))
        jarsigner = signing.find_jarsigner()
        gates.append(Gate("jarsigner", "OK" if jarsigner else "WARN",
                          jarsigner or "未找到；AAB 验签将跳过"))

        complete, _missing_env = signing.signing_env_status()
        gates.append(Gate("release 签名", "OK" if complete else "WARN",
                          signing.signing_env_detail()))

        if self.ksu == "skip":
            gates.append(Gate("KSU 模块", "OK", "跳过（--android-ksu skip）"))
        elif paths.ANDROID_HAL_EFFECT_SO.is_file():
            gates.append(Gate("KSU 模块", "OK",
                              f"HAL 效果库在位（{paths.ANDROID_HAL_EFFECT_SO.name}）"))
        elif self.ksu == "require":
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
        return gates

    # ---- 计划 ----
    def tier_plans(self, tiers: list[str]):
        return (("release", ANDROID_MODES),)

    def default_tiers(self) -> tuple[str, ...]:
        return ("release",)

    def normalize_tiers(self, requested: list[str]) -> list[str]:
        unique = list(dict.fromkeys(requested))
        if unique and unique != ["release"]:
            raise die(
                "Android 只有一个档位 release（APK/AAB/KSU 一次全出）："
                f"收到 {', '.join(unique)}。")
        return ["release"]

    def versions_note(self, ver: dict[str, str]) -> str:
        prop = artifacts.read_module_prop()
        names = artifacts.module_names(ver, prop)
        return (f"{ver['AURADSP_TAG']}（{names.build('universal')} / "
                f"{names.build('aab')}；KSU {prop['version']}/"
                f"code{prop['versionCode']}）")

    # ---- 执行 ----
    def prepare(self, build: bool, force: bool = False) -> None:
        if not build:
            return
        # toolchain.local.json / *_password_cmd 合成的签名变量也必须到达
        # Flutter/Gradle；只在父进程里查询状态不会改变 Gradle 的环境。
        build_mod.build_all(ksu=self.ksu, env=signing.child_signing_env())

    def run_pack(self, tier: str, modes: tuple[str, ...], out_dir: Path,
                 what_if: bool, sign: bool = False,
                 cert_thumbprint: str | None = None,
                 signature_mode: str | None = None,
                 setup_signature_check: str | None = None) -> None:
        # 2026-12-15：Android 现在也接受 --signature-mode。
        # 只有 `production` 有语义——它把「缺签名密钥」从 WARN 升级为硬失败，
        # 防止 debug 签名溜进发布产物。其余模式（test/unsigned）仍是
        # Windows Setup 专用，继续拒绝。
        if cert_thumbprint or setup_signature_check:
            raise die("Android 不支持 --cert-thumbprint/--setup-signature-check"
                      "（Windows Setup 专用）")
        if signature_mode and signature_mode not in ("production",):
            raise die("Android 仅支持 --signature-mode production；"
                      f"不支持 {signature_mode!r}")
        child_env = signing.child_signing_env()
        missing = [name for name in signing.SIGNING_ENV_VARS
                   if not (child_env.get(name) or "").strip()]
        # RV18-TLS-01：未显式指定模式但正式签名四变量齐备时自动升
        # production（同 Windows INS-24 编排口径）——已配置正式签名
        # 却产出 debug 签名产物必须在 post_check fail-closed，不能只
        # warn 送进交付目录。变量缺失时维持 2026-12-04 裁定：只告警
        # 不阻塞，debug 交付流程不变。--what-if 不升（同 Windows）。
        if signature_mode is None and not missing and not what_if:
            signature_mode = "production"
            log("正式签名变量齐备，编排自动采用 production 验签"
                "（debug 签名产物将被拒绝交付）")
        elif signature_mode is None and missing and not what_if:
            warn("正式签名变量不齐（缺 " + ", ".join(missing) +
                 "），产物将为 debug 签名并按 debug 口径交付")
        if signature_mode == "production" and missing:
            raise die(
                "production 模式要求正式签名，但缺少: "
                + ", ".join(missing)
                + "\n  可在 toolchain.local.json 的 signing.android 段配置"
                  "（支持 *_password_cmd 避免明文），或设这些环境变量。")
        elif sign:
            raise die("Android 签名由 AURADSP_KEYSTORE* 或 toolchain.json 的"
                      "signing.android 决定，不支持 --sign")
        cmd = [sys.executable, str(PACK_PY), "--out", str(out_dir)]
        if self.ksu != "auto":
            cmd += ["--ksu", self.ksu]
        if what_if:
            cmd.append("--what-if")
        log(f"打包[{tier}]: {' '.join(cmd[2:])}")
        # 不显式打印 env：其中包含 keystore/key 密码。
        subprocess.run(cmd, cwd=paths.ROOT, check=True, env=child_env)

    def expected_artifacts(self, tier: str, modes: tuple[str, ...],
                           out_dir: Path, ver: dict[str, str]) -> dict[str, Path]:
        prop = artifacts.read_module_prop()
        names = artifacts.module_names(ver, prop)
        return {mode: out_dir / names.build(mode)
                for mode in _sources(names, prop, self.ksu)}

    def collect(self, tier_outputs, ver: dict[str, str]) -> list[DeliveryItem]:
        prop = artifacts.read_module_prop()
        names = artifacts.module_names(ver, prop)
        notes = {
            "arm64-v8a": "64 位真机包（split APK）",
            "armeabi-v7a": "32 位兼容包（split APK）",
            "universal": "通用侧载包（含两个发行 ABI）",
            "aab": "Google Play 分发包",
            "ksu": "KSU 模块（Root 效果库注册）",
        }
        items: list[DeliveryItem] = []
        for tier, outs in tier_outputs.items():
            for mode in ANDROID_MODES:
                if mode in outs:
                    items.append(DeliveryItem(
                        outs[mode], names.delivery(mode), notes[mode]))
        return items

    def post_check(self, files: list[Path], ver: dict[str, str],
                   signature_mode: str | None = None,
                   production: bool = False) -> None:
        prop = artifacts.read_module_prop()
        names = artifacts.module_names(ver, prop)
        problems = artifacts.validate_files(files, names, prop)
        if problems:
            raise die("Android 交付自检失败：\n  " + "\n  ".join(problems))

        signature_files = [p for p in files
                           if p.suffix.lower() in (".apk", ".aab")]
        # 验签子进程同样保留父环境并叠加 toolchain 配置；只合成一次，
        # 避免每件产物都重复执行 *_password_cmd。
        verify_env = (signing.child_signing_env()
                      if signature_files else None)
        # RV18-TLS-01：run_pack 的自动升 production 不经参数回传到
        # post_check（release.py 只转发用户显式模式），故此处按同一
        # 判据复算：未显式指定且签名四变量齐备即 production。
        production_mode = (production or signature_mode == "production"
                           or (signature_mode is None
                               and _signing_complete(verify_env)))
        for p in signature_files:
            info = signing.verify_artifact(p, env=verify_env)
            if not info.available:
                message = f"{p.name}: {signing.describe(info)}"
                if production_mode:
                    raise die("production 要求完成 APK/AAB 验签，"
                              f"验签工具不可用，拒绝发布：{message}")
                warn(message)
            elif not info.ok:
                raise die(f"{p.name} 验签失败：{info.detail}")
            elif info.debug:
                message = f"{p.name}: {signing.describe(info)}"
                if production_mode:
                    raise die("production 拒绝 debug 签名产物：" + message)
                warn(message)
            else:
                log(f"{p.name}: {signing.describe(info)}")


__all__ = ["AndroidPlan"]
