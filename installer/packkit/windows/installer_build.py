"""安装器子项目构建联动（引导壳 + Flutter 向导）与 staging 全量构建。

这两个动作都只能在 Windows 上跑：引导壳需要 MSVC，向导需要
`flutter build windows`，staging 需要 `build_windows.ps1`。
"""

from __future__ import annotations

import hashlib
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

from ..common import die, log, normalize_config
from .signing import (export_test_certificate, resolve_signature_mode,
                      resolve_setup_signature_check,
                      resolve_signer_thumbprint, run_ps_file, sign_file)
from ..paths import (
    BOOTSTRAPPER_SRC,
    BUILD_DIR,
    BUILD_WINDOWS_PS1,
    ENV_SANITIZER,
    INSTALLER_BUILD_DIR,
    ROOT,
    WIZARD_DIR,
)


def installer_configure_args(args) -> list[str]:
    configure = ["cmake", "-S", str(BOOTSTRAPPER_SRC),
                 "-B", str(BUILD_DIR / "installer" / "bootstrapper"),
                 "-A", "x64"]
    signature_mode = resolve_signature_mode(args)
    # INS-31：策略先校验归一（unsigned+verify/未知值/大小写），
    # 再解析指纹——校验失败不触发证书库查询。
    check = resolve_setup_signature_check(args, signature_mode)
    publisher_thumb = resolve_signer_thumbprint(args)
    # 2026-12-18：verify 必须有发布者指纹，否则 CMake 在 configure 期
    # FATAL_ERROR「AURADSP_SETUP_SIGNATURE_CHECK requires
    # AURADSP_PUBLISHER_THUMBPRINT」，调用方只看到裸 CalledProcessError。
    # 提前按 sign_file 同口径 die，给出可执行的配置提示（production 缺
    # 正式证书是本机常见配置缺口，不得落到 CMake 报错里）。
    if check == "verify" and not publisher_thumb:
        raise die(f"{signature_mode} 签名未配置证书"
                  "（--cert-thumbprint 或 AURADSP_SIGN_PFX）")
    if check == "skip":
        log("警告: Setup 提权续跑关闭 Authenticode 校验；仅供明确选择的测试包使用")
    if publisher_thumb:
        configure.append(f"-DAURADSP_PUBLISHER_THUMBPRINT={publisher_thumb}")
    configure.append("-DAURADSP_SETUP_SIGNATURE_CHECK=" + ("ON" if check == "verify" else "OFF"))
    # 保留旧测试宏，但只允许由 unsigned + skip 显式生成。
    unsigned_test = signature_mode == "unsigned" and check == "skip"
    env_unsigned = os.environ.get("AURADSP_SETUP_UNSIGNED_TEST_ONLY") == "1"
    if env_unsigned and not unsigned_test:
        raise die("AURADSP_SETUP_UNSIGNED_TEST_ONLY 只能与 --signature-mode unsigned "
                  "和 --setup-signature-check skip 同时使用")
    if unsigned_test:
        configure.append("-DAURADSP_SETUP_UNSIGNED_TEST_ONLY=ON")
        log("警告: 显式构建未签名测试 Setup；仅限本地测试，生产默认仍失败关闭")
    else:
        configure.append("-DAURADSP_SETUP_UNSIGNED_TEST_ONLY=OFF")
    return configure


def _installer_config(args) -> str:
    return normalize_config(getattr(args, "build_type", "Release") or "Release")


def _flutter_build_flag(config: str) -> str:
    return "--debug" if config == "Debug" else "--release"


def build_installer_artifacts(args) -> Path:
    """--build-installer：构建引导壳与向导，汇集到 build/installer/dist。"""
    if os.name != "nt":
        raise die("--build-installer 只能在 Windows 上执行"
                  "（引导壳需 MSVC、向导需 flutter build windows）")
    dist = INSTALLER_BUILD_DIR
    signature_mode = resolve_signature_mode(args)
    config = _installer_config(args)
    boot_build = BUILD_DIR / "installer" / "bootstrapper"

    log(f"构建引导壳（cmake，{config}）…")
    configure = installer_configure_args(args)
    subprocess.run(configure, check=True)
    subprocess.run(["cmake", "--build", str(boot_build), "--config", config],
                   check=True)
    shell = boot_build / config / "bootstrapper.exe"
    if not shell.is_file():
        raise die(f"引导壳构建完成但产物缺失: {shell}")
    log(f"构建向导（flutter build windows，{config}）…")
    # 经 win_env_sanitize 启动：Windows 上 flutter 是 .bat 垫片，subprocess
    # 直接 spawn 批处理会 FileNotFoundError（CreateProcess 只补 .exe）；同时
    # 该脚本归一化环境变量大小写重复键——否则 MSBuild 会因
    # ArgumentException('path') 起不来编译器，编译"成功"却产出陈旧二进制。
    subprocess.run([sys.executable, str(ENV_SANITIZER), "flutter", "build",
                    "windows", _flutter_build_flag(config),
                    "--no-tree-shake-icons"],
                   cwd=WIZARD_DIR, check=True)

    runner = WIZARD_DIR / "build" / "windows" / "x64" / "runner" / config
    if not (runner / "auradsp_setup.exe").is_file():
        raise die(f"向导构建完成但产物缺失: {runner}")

    if dist.exists():
        shutil.rmtree(dist)
    (dist / "wizard").mkdir(parents=True)
    shutil.copy2(shell, dist / "bootstrapper.exe")
    shutil.copytree(runner, dist / "wizard", dirs_exist_ok=True)
    cert = dist / "AuraDSP_TestSign.cer"
    if signature_mode == "test":
        export_test_certificate(args, cert)
    write_installer_stamp(args, dist)
    log(f"installer 构建汇集完成: {dist}")
    return dist


STAMP_NAME = "installer-stamp.json"
# RV27-C-02：印章 v2 覆盖 wizard 全树。v1 只记 bootstrapper 与
# wizard exe 两件哈希，data/app.so（Dart 改动主要落点）/
# flutter_windows.dll/插件资产陈旧时复用比对全过——r56「改了
# 向导装的还是旧向导」同型残口。旧格式印章一律拒绝复用。
STAMP_VERSION = 2


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _wizard_tree_hashes(dist: Path) -> dict[str, str]:
    """wizard 全树相对路径（posix）→ SHA256，与 ZIP-W 清单同口径。"""
    wizard = dist / "wizard"
    return {f.relative_to(wizard).as_posix(): _sha256_file(f)
            for f in sorted(wizard.rglob("*")) if f.is_file()}


def _stamp_payload(args, dist: Path) -> dict:
    mode = resolve_signature_mode(args)
    return {
        "stampVersion": STAMP_VERSION,
        "buildType": _installer_config(args),
        "signatureMode": mode,
        "setupSignatureCheck": resolve_setup_signature_check(args, mode),
        "publisherThumbprint": resolve_signer_thumbprint(args),
        "bootstrapperSha256": _sha256_file(dist / "bootstrapper.exe"),
        "wizardSha256": _sha256_file(dist / "wizard" / "auradsp_setup.exe"),
        "wizardFiles": _wizard_tree_hashes(dist),
    }


def write_installer_stamp(args, dist: Path) -> Path:
    """INS-26：构建完成落策略/新鲜度印章，复用时逐项核对。"""
    stamp = dist / STAMP_NAME
    stamp.write_text(json.dumps(_stamp_payload(args, dist),
                                indent=2, sort_keys=True) + "\n",
                     encoding="utf-8", newline="\n")
    return stamp


def resolve_installer_dir(args) -> Path:
    if args.build_installer:
        if getattr(args, "_installer_built", False):
            return INSTALLER_BUILD_DIR
        return build_installer_artifacts(args)
    p = Path(args.installer_build_dir) if args.installer_build_dir else INSTALLER_BUILD_DIR
    if not (p / "bootstrapper.exe").is_file() or not (p / "wizard" / "auradsp_setup.exe").is_file():
        raise die(f"installer 构建目录不完整（需 bootstrapper.exe + wizard/）: {p}"
                  "；先 --build-installer 或用 --installer-build-dir 指定")
    # INS-26：复用必须有印章且与本轮策略/产物哈希逐项相符——
    # 旧 unsigned+skip 壳、旧 pin、被替换的向导不得与本轮签名
    # 模式错配出包。无印章（旧构建）一律要求重建。
    stamp = p / STAMP_NAME
    if not stamp.is_file():
        raise die(f"installer 构建目录缺 {STAMP_NAME} 印章（旧构建或手工拼凑）: {p}"
                  "；改向导/策略后必须 --build-installer 重建")
    try:
        recorded = json.loads(stamp.read_text(encoding="utf-8"))
    except (OSError, ValueError) as e:
        raise die(f"installer 印章不可读: {stamp}（{e}）；--build-installer 重建")
    # RV27-C-02 fail-closed：旧格式印章（v1，无 wizard 全树清单）
    # 即使两件哈希相符也不复用——数据面无从核对，必须重建落新章。
    if not isinstance(recorded, dict) \
            or recorded.get("stampVersion") != STAMP_VERSION \
            or not isinstance(recorded.get("wizardFiles"), dict):
        raise die(f"installer 印章为旧格式（需 stampVersion={STAMP_VERSION} "
                  f"+ wizard 全树清单）: {stamp}；--build-installer 重建")
    expected = _stamp_payload(args, p)
    mismatched = [k for k, v in expected.items() if recorded.get(k) != v]
    if mismatched:
        raise die("installer 复用印章与本轮不符（"
                  + ", ".join(mismatched)
                  + f"）: {p}；策略/向导已变，必须 --build-installer 重建")
    return p


def build_staging(args) -> None:
    """透传 build_windows.ps1 做全量构建（引擎/桥/ASIO/App → dist）。

    参数映射与调用统一走 `installer.build.windows.build`，ps1 流程本身不变。
    """
    if os.name != "nt":
        raise die("--build-staging 只能在 Windows 上执行（build_windows.ps1）")
    root_str = str(ROOT)
    if root_str not in sys.path:
        sys.path.insert(0, root_str)
    from installer.build.windows.build import (  # noqa: PLC0415
        invoke_build_script,
        staging_build_argv,
    )
    argv = staging_build_argv(args.build_type, args.skip_drivers,
                              force=bool(getattr(args, "force", False)))
    log(f"构建 staging: build_windows.ps1 {' '.join(argv)}")
    # 经 run_ps_file：pwsh 优先。build_windows.ps1 带 UTF-8 BOM 含中文，
    # 5.1 可正确解码；但 5.1 会继承 pwsh 7 的 PSModulePath 而加载错模块，
    # 故仍优先 pwsh。
    # stream=True：全量构建可达数分钟，实时输出到终端（构建脚本自身也写
    # build/reports/*.log），不把输出压到退出才吐（AGENT.md 构建输出口径）。
    r = invoke_build_script(
        argv, script=BUILD_WINDOWS_PS1, cwd=ROOT, stream=True,
        ps_runner=run_ps_file,
    )
    if r.returncode != 0:
        raise die(
            f"build_windows.ps1 失败（exit={r.returncode}）：构建输出已实时打印，"
            "详见上方终端与 build/reports/ 日志")


def installer_dir_status(path: Path | None = None) -> str:
    p = path or INSTALLER_BUILD_DIR
    if (p / "bootstrapper.exe").is_file() and (p / "wizard").is_dir():
        return "就绪"
    return "缺失（需 --build-installer）"
