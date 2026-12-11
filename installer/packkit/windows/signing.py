"""Authenticode 校验与 signtool 签名钩子。

两类门禁，语义不同，别混：

- **载荷签名门**（`check_driver_payload_signed`）：验的是要发出去的
  `driver/` 目录里实际那份 `.cat`。r52 事故就是壳层验过源目录、载荷里
  却是 Inf2Cat 重生成的裸 `.cat`，宾机 testsigning 开着仍报 Code 52。
  发行路径必须拒绝，staging 便利路径只警告。
- **产物签名钩子**（`sign_file`）：给 setup/portable 包做可选代码签名，
  证书未配置时跳过而不是失败。
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

from ..common import die, log


def _run_ps(ps: str, extra_env: dict[str, str] | None = None
            ) -> subprocess.CompletedProcess[str]:
    """跨 PowerShell 版本安全运行命令（pwsh 优先，Windows PowerShell 则隔离 PSModulePath）。

    extra_env 合入子进程环境——敏感值（PFX 口令）走环境传递，
    绝不拼进 -Command 命令串（进程列表可见，INS-13）。
    """
    exe = shutil.which("pwsh") or shutil.which("powershell") or "powershell"
    env = None
    if exe.lower().endswith("powershell.exe") or exe.lower() == "powershell" \
            or extra_env:
        env = os.environ.copy()
        # 避免 Windows PowerShell 5.1 误加载 PS7 模块导致 FormatXmlUpdateException
        paths = [p for p in env.get("PSModulePath", "").split(";") if "powershell\\7" not in p.lower()]
        env["PSModulePath"] = ";".join(paths)
        if extra_env:
            env.update(extra_env)
    return subprocess.run(
        [exe, "-NoProfile", "-Command", ps],
        capture_output=True, text=True, errors="replace", timeout=60, env=env)


def authenticode_info(path: Path) -> tuple[str, str]:
    """经 PowerShell 读 Authenticode 状态与签名者指纹。

    返回 (Status, 指纹)；无签名者时指纹为空串。状态/指纹均为 ASCII，
    中文 Windows 的控制台编码不影响解析。
    """
    ps_path = str(path).replace("'", "''")
    ps = (
        f"$s = Get-AuthenticodeSignature -LiteralPath '{ps_path}'; "
        "if ($s.SignerCertificate) { Write-Output "
        "($s.Status.ToString() + '|' + $s.SignerCertificate.Thumbprint) } "
        "else { Write-Output ($s.Status.ToString() + '|') }"
    )
    r = _run_ps(ps)
    out = (r.stdout or "").strip().splitlines()
    if r.returncode != 0 or not out or "|" not in out[0]:
        raise RuntimeError(f"Get-AuthenticodeSignature 失败: {path}")
    status, _, thumb = out[0].partition("|")
    return status.strip(), thumb.strip()


def cert_thumbprint(path: Path) -> str:
    """读 .cer（DER/PEM 证书文件）的指纹。"""
    ps_path = str(path).replace("'", "''")
    ps = (
        "Write-Output ([System.Security.Cryptography.X509Certificates."
        f"X509Certificate2]::new('{ps_path}').Thumbprint)"
    )
    r = _run_ps(ps)
    out = (r.stdout or "").strip()
    if r.returncode != 0 or not out:
        raise RuntimeError(f"无法读取随包证书指纹: {path}")
    return out.splitlines()[0].strip()


def check_driver_payload_signed(dest: Path, *, warn_only: bool) -> None:
    """随包 driver/ 签名门（r52 事故，2026-11-19）。

    载荷 `.cat` 必须 Authenticode Valid 且有签名者；随包 `.cer` 若在场，
    其指纹必须与签名者一致（装错证书等于没装）；`.cer` 缺失只警告
    （与 install_vaio.ps1 的 WARN 口径一致，官方 sign_drivers.ps1 本就
    不导出 .cer）。

    `warn_only` 仅用于 staging 便利路径与 `--allow-unsigned-driver`
    的 fixture 测试；发行打包严禁降级。
    """
    problems: list[str] = []
    cats = sorted(f for f in dest.iterdir()
                  if f.is_file() and f.suffix.lower() == ".cat")
    signer_thumb = ""

    if not cats:
        problems.append("随包 driver/ 缺 .cat 目录文件")
    elif sys.platform != "win32":
        if not warn_only:
            raise SystemExit("正式 Windows 驱动包必须在 Windows 上验证 .cat 签名")
        log(f"警告: 非 Windows 平台跳过 fixture 签名验证: {cats[0]}")
        return
    else:
        # 载荷里每一只 .cat 都验（审查 F-9）：只验一只时，载荷构成
        # 变化后其余 .cat 会漏验。签名者指纹以 VAIO .cat 的为准
        # （.cer 一致性检查的对象是驱动签名者），无 VAIO .cat 时
        # 取第一只有效签名者。
        for cat in cats:
            try:
                status, thumb = authenticode_info(cat)
                if not thumb:
                    problems.append(
                        f"随包 .cat 未签名（无签名者证书）: {cat.name}"
                        "——Inf2Cat 后必须跑 sign_drivers.ps1 签名，或打包时加 "
                        "--build-driver；未签名的包在目标机报 Code 52、VAIO 不启动")
                    continue
                if status != "Valid":
                    # 测试签名在构建机未装测试根时 Status=UnknownError（签名
                    # 脚本以「有签名者」为 OK 口径，见 sign_drivers.ps1）。
                    # 门不把测试签名误杀，但收紧背书：随包 AuraDSP_TestSign.cer
                    # 必须在场且指纹与签名者一致（装错证书等于没装）。
                    cer = dest / "AuraDSP_TestSign.cer"
                    backed = False
                    if cer.is_file():
                        try:
                            backed = (cert_thumbprint(cer).upper()
                                      == thumb.upper())
                        except RuntimeError:
                            backed = False
                    if not backed:
                        problems.append(
                            f"随包 .cat 签名状态 {status} 且无随包测试证书背书"
                            f"（缺 AuraDSP_TestSign.cer 或指纹不一致）: {cat.name}")
                    continue
                if "auravaio" in cat.name.lower() or not signer_thumb:
                    signer_thumb = thumb
            except RuntimeError as e:
                problems.append(f"随包 .cat 签名无法验证（{e}）: {cat.name}")

    if not problems and signer_thumb:
        cer = dest / "AuraDSP_TestSign.cer"
        if cer.is_file():
            try:
                cer_thumb = cert_thumbprint(cer)
            except RuntimeError as e:
                cer_thumb = ""
                problems.append(f"随包 AuraDSP_TestSign.cer 指纹无法读取（{e}）")
            if cer_thumb and cer_thumb.upper() != signer_thumb.upper():
                problems.append(
                    "随包 AuraDSP_TestSign.cer 与 .cat 签名者指纹不一致，"
                    "装机导入的证书验不了驱动签名")
        else:
            log("警告: 随包 driver/ 缺 AuraDSP_TestSign.cer，"
                "装机时 PnP 可能提示发布者不受信任（install_vaio 同口径 WARN）")

    if problems:
        if warn_only:
            for p in problems:
                log(f"警告: {p}（staging 不拦截；发行打包仍会拒绝）")
            return
        raise die("VAIO 驱动签名门未通过，拒绝打包:\n  - "
                  + "\n  - ".join(problems))
    if signer_thumb:
        log(f"驱动签名门通过: {cat.name} 签名者 {signer_thumb[:8]}…")


def resolve_signature_mode(args) -> str:
    """解析签名模式：test / production / unsigned。"""
    raw = getattr(args, "signature_mode", None)
    if raw is not None and isinstance(raw, str) and raw:
        mode = raw.lower()
    elif getattr(args, "sign", False):
        mode = "production"  # 兼容旧 --sign 入口
    else:
        mode = "unsigned"
    if mode not in {"test", "production", "unsigned"}:
        raise die("签名模式必须是 test、production 或 unsigned")
    return mode


def _test_cert_thumbprint() -> str:
    """创建/复用当前用户的本机测试代码签名证书，只返回指纹。"""
    if os.name != "nt":
        raise die("测试签名只能在 Windows 上执行")
    ps = (
        "$c = Get-ChildItem Cert:\\CurrentUser\\My | "
        "Where-Object { $_.Subject -eq 'CN=AuraDSP Test Signing' -and "
        "$_.HasPrivateKey -and $_.NotAfter -gt (Get-Date) } | "
        "Sort-Object NotAfter -Descending | Select-Object -First 1; "
        "if (-not $c) { $c = New-SelfSignedCertificate -Type CodeSigningCert "
        "-Subject 'CN=AuraDSP Test Signing' "
        "-CertStoreLocation Cert:\\CurrentUser\\My "
        "-NotAfter (Get-Date).AddYears(2) }; "
        "Write-Output $c.Thumbprint"
    )
    r = _run_ps(ps)
    out = (r.stdout or "").strip()
    if r.returncode != 0 or not out:
        raise die("无法创建或读取本机测试签名证书")
    thumb = out.splitlines()[0].strip().replace(" ", "")
    if not re.fullmatch(r"[0-9a-fA-F]{40}", thumb):
        raise die("本机测试证书返回了无效 thumbprint")
    return thumb.upper()


def export_test_certificate(args, dest: Path) -> None:
    """导出测试证书公钥，绝不导出私钥。"""
    if resolve_signature_mode(args) != "test":
        return
    if os.name != "nt":
        raise die("测试签名证书只能在 Windows 上导出")
    thumb = resolve_signer_thumbprint(args)
    ps_dest = str(dest).replace("'", "''")
    ps = (
        "$c = Get-ChildItem Cert:\\CurrentUser\\My\\" + thumb + "; "
        f"Export-Certificate -Cert $c -FilePath '{ps_dest}' -Type CERT | Out-Null"
    )
    r = _run_ps(ps)
    if r.returncode != 0 or not dest.is_file():
        raise die(f"无法导出测试签名证书: {dest}")


def _resolve_signtool(raw: str) -> str:
    """解析 signtool.exe；支持未加入 PATH 的 Windows SDK 安装。"""
    found = shutil.which(raw)
    if found:
        return found
    candidate = Path(raw)
    if candidate.is_file():
        return str(candidate)
    root = Path(r"C:\\Program Files (x86)\\Windows Kits")
    matches = sorted(root.glob("10/bin/*/x64/signtool.exe")) if root.is_dir() else []
    if matches:
        return str(matches[-1])
    raise die(f"找不到 signtool.exe: {raw}")


def resolve_signer_thumbprint(args) -> str:
    """解析构建期发布者 pin；PFX 与显式 thumbprint 使用同一真相源。"""
    mode = resolve_signature_mode(args)
    if mode == "unsigned":
        return ""
    if mode == "test":
        return _test_cert_thumbprint()
    thumb = (getattr(args, "cert_thumbprint", "")
             or os.environ.get("AURADSP_CERT_THUMBPRINT", ""))
    pfx = os.environ.get("AURADSP_SIGN_PFX", "")
    if not thumb and pfx and os.name == "nt":
        ps_path = pfx.replace("'", "''")
        # INS-13：口令经子进程环境传递（$env:AURADSP_PFX_PASS_IN），
        # 不拼进 -Command 命令串；失败走 die 统一错误口径，不再抛
        # RuntimeError 绕过进度窗失败播报。
        r = _run_ps(
            "$c = [System.Security.Cryptography.X509Certificates."
            f"X509Certificate2]::new('{ps_path}', $env:AURADSP_PFX_PASS_IN); "
            "Write-Output $c.Thumbprint; $c.Dispose()",
            extra_env={
                "AURADSP_PFX_PASS_IN": os.environ.get("AURADSP_SIGN_PASS", ""),
            })
        out = (r.stdout or "").strip()
        if r.returncode != 0 or not out:
            raise die(f"无法从 PFX 读取发布者指纹: {pfx}")
        thumb = out.splitlines()[0].strip()
    thumb = thumb.replace(" ", "")
    if thumb and not re.fullmatch(r"[0-9a-fA-F]{40}", thumb):
        raise die("发布者证书 thumbprint 必须是 40 位 SHA-1 十六进制")
    return thumb.upper()


def sign_file(args, path: Path) -> None:
    """按显式签名模式签名产物；正式模式缺凭据直接失败。"""
    mode = resolve_signature_mode(args)
    if mode == "unsigned":
        return
    if os.name != "nt":
        raise die(f"{mode} 签名只能在 Windows 上执行")
    thumb = resolve_signer_thumbprint(args)
    explicit_thumb = (getattr(args, "cert_thumbprint", "")
                      or os.environ.get("AURADSP_CERT_THUMBPRINT", ""))
    pfx = os.environ.get("AURADSP_SIGN_PFX", "")
    if not thumb and not pfx:
        raise die(f"{mode} 签名未配置证书（--cert-thumbprint 或 AURADSP_SIGN_PFX）")
    signtool = _resolve_signtool(getattr(args, "signtool", "signtool.exe"))
    cmd = [signtool, "sign", "/fd", "SHA256"]
    if mode == "production":
        cmd += ["/tr", "http://timestamp.digicert.com", "/td", "SHA256"]
    if explicit_thumb or mode == "test":
        cmd += ["/sha1", thumb]
    else:
        cmd += ["/f", pfx, "/p", os.environ.get("AURADSP_SIGN_PASS", "")]
    cmd.append(str(path))
    log(f"sign[{mode}]: {path.name}")
    try:
        subprocess.run(cmd, check=True)
    except (OSError, subprocess.CalledProcessError) as e:
        rc = getattr(e, "returncode", "spawn")
        raise die(f"signtool 签名失败（rc={rc}）: {path.name}")
