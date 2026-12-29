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


def _ps_env(extra_env: dict[str, str] | None = None) -> dict[str, str]:
    """构造 PowerShell 子进程环境：剥离 PS7 模块路径，避免 5.1 误加载。

    从 pwsh 7 会话（或任何 PS7 进程）经 Python `subprocess` 拉起
    `powershell.exe`（5.1）时会**继承被污染的 PSModulePath**——前几段是
    `...\\PowerShell\\7\\Modules`。5.1 先命中 PS7 版的
    Microsoft.PowerShell.Security，导致 `Get-AuthenticodeSignature` 等命令
    `CommandNotFoundException`（2026-12-12 驱动重签实测）。直接
    `& powershell.exe` 不出这个问题，因为 PowerShell 宿主会重置路径；
    Python subprocess 不会。

    Windows 环境变量大小写不敏感，`os.environ` 里真实键名可能是
    `PSMODULEPATH`（全大写）。必须大小写无关地定位、并删掉所有变体，
    否则残留的 `PSMODULEPATH` 仍会把污染带进子进程。
    """
    env = os.environ.copy()
    # 大小写无关地找出所有 psmodulepath 变体
    keys = [k for k in env if k.lower() == "psmodulepath"]
    raw = env[keys[0]] if keys else ""
    for k in keys:
        del env[k]
    paths = [p for p in raw.split(";") if "powershell\\7" not in p.lower()]
    env["PSModulePath"] = ";".join(paths)
    if extra_env:
        env.update(extra_env)
    return env


def _ps_exe() -> tuple[str, bool]:
    """选 PowerShell 可执行文件，返回 (路径, 是否需清洗 PSModulePath)。

    优先 pwsh 7（原生 UTF-8、无 5.1 模块污染）；退回 5.1 时必须清洗环境。
    """
    pwsh = shutil.which("pwsh")
    if pwsh:
        return pwsh, False
    ps = shutil.which("powershell") or "powershell"
    return ps, True


def run_ps_file(script: Path, argv: list[str] | None = None, *,
                cwd: Path | str | None = None,
                timeout: int | None = None,
                extra_env: dict[str, str] | None = None,
                stream: bool = False
                ) -> subprocess.CompletedProcess[str]:
    """跨 PowerShell 版本安全地跑 `.ps1` 脚本（`-File` 模式）。

    与 `_run_ps` 同源的环境策略：pwsh 优先；退回 5.1 时剥离 PS7 模块路径，
    修掉「PSModulePath 污染 → 5.1 命令找不到」这类跨版本故障。
    调用方负责判定 returncode（脚本自身的退出码要能被看见，不做 check）。

    stream 语义（2026-12-13，Codex review 指出）：
    - ``False``（默认）：capture_output 捕获 stdout/stderr，返回完整文本。
      适合短命令（读指纹、驱动签名等），调用方失败时能拼出诊断。
    - ``True``：**不捕获**，子进程直接继承宿主 stdout/stderr，实时打印。
      用于 build_windows.ps1 这类数分钟长构建——此前的 capture_output
      会把整段构建输出压到退出时才吐出，构建期间无进度、失败无实时诊断。
      这也是 AGENT.md 的既定口径：构建输出由被调脚本自理（build_windows.ps1
      自身写 build/reports/*.log）或日志轮询判完成，不在宿主里重定向等待。
      stream=True 时返回值的 stdout/stderr 为 None，失败诊断以 returncode
      + 实时终端输出 + 被调脚本自身日志为准。
    """
    exe, needs_clean = _ps_exe()
    env = _ps_env(extra_env) if (needs_clean or extra_env) else None
    cmd = [exe, "-NoProfile", "-ExecutionPolicy", "Bypass",
           "-File", str(script)] + list(argv or [])
    try:
        if stream:
            # 继承宿主 stdout/stderr，实时输出；不设 text（未捕获）。
            return subprocess.run(
                cmd, cwd=str(cwd) if cwd else None, env=env,
                timeout=timeout)
        return subprocess.run(
            cmd, capture_output=True, text=True, errors="replace",
            cwd=str(cwd) if cwd else None, env=env,
            timeout=timeout)
    except subprocess.TimeoutExpired:
        raise RuntimeError(
            f"PowerShell 脚本超时（{timeout}s）: {script.name}") from None


def _run_ps(ps: str, extra_env: dict[str, str] | None = None
            ) -> subprocess.CompletedProcess[str]:
    """跨 PowerShell 版本安全运行命令（pwsh 优先，Windows PowerShell 则隔离 PSModulePath）。

    extra_env 合入子进程环境——敏感值（PFX 口令）走环境传递，
    绝不拼进 -Command 命令串（进程列表可见，INS-13）。
    """
    exe, needs_clean = _ps_exe()
    env = _ps_env(extra_env) if (needs_clean or extra_env) else None
    try:
        return subprocess.run(
            [exe, "-NoProfile", "-Command", ps],
            capture_output=True, text=True, errors="replace", timeout=60,
            env=env)
    except subprocess.TimeoutExpired:
        # INS-41：超时按失败关闭的统一口径，不抛裸堆栈绕过门禁判读
        raise RuntimeError("PowerShell 查询超时（60s）") from None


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
                    # INS-28：只有链未受信类状态可走 .cer 背书——测试签名
                    # 在构建机未装测试根时 Status=UnknownError/NotTrusted
                    # （签名脚本以「有签名者」为 OK 口径，见 sign_drivers.ps1）。
                    # HashMismatch/NotSigned 等完整性状态无条件拒绝：
                    # 签名者存在不等于目录未被篡改，随包 .cer 救不回。
                    if status not in ("UnknownError", "NotTrusted"):
                        problems.append(
                            f"随包 .cat 签名状态 {status}（完整性失败，"
                            f".cer 背书不放行）: {cat.name}"
                            "——目录在签名后被改动或与 .sys/.inf 脱钩，"
                            "须重新 Inf2Cat + sign_drivers.ps1")
                        continue
                    # 背书收紧：随包 AuraDSP_TestSign.cer 必须在场且
                    # 指纹与签名者一致（装错证书等于没装）。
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
                    log(f"驱动签名门: {cat.name} 状态 {status}，"
                        "随包测试证书背书放行")
                    if "auravaio" in cat.name.lower() or not signer_thumb:
                        signer_thumb = thumb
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
    """解析签名模式：test / production / unsigned。

    INS-31：矛盾组合显式拒绝，不静默改义——旧 --sign 等价
    production，与显式非 production 模式同现即冲突；test 模式
    证书由本机测试证决定，显式 thumbprint 会被忽略，同样拒绝。
    """
    raw = getattr(args, "signature_mode", None)
    if raw is not None and isinstance(raw, str) and raw:
        mode = raw.lower()
        if getattr(args, "sign", False) and mode != "production":
            raise die("--sign（等价 production）与 "
                      f"--signature-mode {mode} 矛盾，二选一")
    elif getattr(args, "sign", False):
        mode = "production"  # 兼容旧 --sign 入口
    else:
        mode = "unsigned"
    if mode not in {"test", "production", "unsigned"}:
        raise die("签名模式必须是 test、production 或 unsigned")
    if mode == "test" and (getattr(args, "cert_thumbprint", "")
                           or os.environ.get("AURADSP_CERT_THUMBPRINT", "")):
        raise die("test 签名模式使用本机测试证书，"
                  "不得同时给 --cert-thumbprint/AURADSP_CERT_THUMBPRINT")
    return mode


def resolve_setup_signature_check(args, signature_mode: str) -> str:
    """归一 Setup 验签策略（INS-31）：大小写不敏感、未知值拒绝、
    unsigned+verify 在配置期拒绝（无 pin 迟至 CMake 才 FATAL）。

    默认策略按签名模式区分（2026-12-13 owner 裁定）：
    - production：默认 verify（正式证书链可信，提权续跑做 Authenticode
      链校验是有效的安全门）。
    - unsigned / test：默认 skip。unsigned 本无签名可验；test 用自签测试
      证书，其链根天然不受信（除非目标机预导入），默认 verify 会让每个
      test 包在提权安装时报「Setup Authenticode or publisher verification
      failed」。测试包以「可安装性」优先，不把不可控的链信任当门禁——
      防篡改/正式发布门禁由 production 模式的 verify 承担。
    显式 --setup-signature-check verify 仍可对 test 生效（需自行信任证书）。
    """
    raw = getattr(args, "setup_signature_check", None)
    if raw is not None and not isinstance(raw, str):
        raw = None
    check = (raw or "").strip().lower() or (
        "skip" if signature_mode in ("unsigned", "test") else "verify")
    if check not in {"verify", "skip"}:
        raise die("Setup 验签策略必须是 verify 或 skip")
    if signature_mode == "unsigned" and check == "verify":
        raise die("unsigned 签名模式无发布者 pin，"
                  "不能同时要求 --setup-signature-check verify")
    if signature_mode == "production" and check == "skip":
        raise die("production 签名模式不得关闭 Setup 验签"
                  "（--setup-signature-check skip 仅限 test/unsigned）")
    return check


def _test_cert_thumbprint() -> str:
    """创建/复用当前用户的本机测试代码签名证书，只返回指纹。"""
    if os.name != "nt":
        raise die("测试签名只能在 Windows 上执行")
    ps = (
        "$c = Get-ChildItem Cert:\\CurrentUser\\My | "
        "Where-Object { $_.Subject -eq 'CN=AuraDSP Test Signing' -and "
        "$_.HasPrivateKey -and $_.NotBefore -le (Get-Date) -and "
        "$_.NotAfter -gt (Get-Date) -and "
        "($_.EnhancedKeyUsageList.ObjectId -contains '1.3.6.1.5.5.7.3.3') } | "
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
    """解析 signtool.exe；支持未加入 PATH 的 Windows SDK 安装。

    查找顺序（2026-12-12 接入 toolchain）：
      1. toolchain.json 的 tools.signtool 登记路径（换机器只改配置）
      2. `raw` 若本身是可用路径 / 能在 PATH 找到
      3. Windows Kits 根目录下按版本扫描（toolchain 登记为空时的兜底）

    第 3 步原来硬编码 `Windows Kits 安装目录`，换 SDK 安装
    位置或非系统盘时就断；现在根目录也优先取 toolchain 的
    sdk.windows_sdk_root / 环境变量 WindowsSdkDir。
    """
    # 1. toolchain 登记
    try:
        from .. import toolchain_bridge as _tb
        resolved = _tb.tool_path("signtool")
        if resolved and resolved != "signtool":
            p = Path(resolved)
            if p.is_file():
                return str(p)
    except Exception:  # noqa: BLE001  配置问题不阻断签名流程
        pass

    # 2. 调用方显式给的名字
    found = shutil.which(raw)
    if found:
        return found
    candidate = Path(raw)
    if candidate.is_file():
        return str(candidate)

    # 3. Windows Kits 兜底：根目录优先来自 toolchain / 环境变量
    roots: list[Path] = []
    try:
        from .. import toolchain_bridge as _tb
        tc = _tb._load_toolchain()
        if tc is not None:
            sdk_root = tc.sdk("windows_sdk_root")
            if sdk_root:
                roots.append(Path(sdk_root))
    except Exception:  # noqa: BLE001
        pass
    env_root = os.environ.get("WindowsSdkDir")
    if env_root:
        roots.append(Path(env_root))
    # 兜底：%ProgramFiles(x86)% 下的默认安装位置（不写死盘符与版本目录）
    pf86 = os.environ.get("ProgramFiles(x86)") or os.environ.get("ProgramFiles")
    if pf86:
        roots.append(Path(pf86) / "Windows Kits" / "10")

    for root in roots:
        base = root if root.name == "10" else root / "10"
        matches = sorted(base.glob("bin/*/x64/signtool.exe")) \
            if base.is_dir() else []
        if matches:
            return str(matches[-1])
    raise die(f"找不到 signtool.exe: {raw}")


_thumb_cache: dict[tuple, str] = {}


def _pfx_stamp(pfx: str) -> tuple:
    try:
        st = Path(pfx).stat()
        return (pfx, st.st_mtime_ns, st.st_size)
    except OSError:
        return (pfx, None, None)


def resolve_signer_thumbprint(args) -> str:
    """解析构建期发布者 pin；PFX 与显式 thumbprint 使用同一真相源。

    INS-41：结果按 (模式, 显式指纹, PFX 文件印) 缓存——configure/
    导出/逐产物签名共用同一指纹，并行打包新证不再使 pin 与
    签名者分叉。
    """
    mode = resolve_signature_mode(args)
    cache_key = (mode, getattr(args, "cert_thumbprint", "") or "",
                 os.environ.get("AURADSP_CERT_THUMBPRINT", ""),
                 _pfx_stamp(os.environ.get("AURADSP_SIGN_PFX", "")))
    if cache_key in _thumb_cache:
        return _thumb_cache[cache_key]
    thumb = _resolve_signer_thumbprint_uncached(args, mode)
    _thumb_cache[cache_key] = thumb
    return thumb


def _resolve_signer_thumbprint_uncached(args, mode: str) -> str:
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


# Authenticode 可签的 PE/目录后缀；zip/tar 等无 SIP 提供者（INS-25）
SIGNABLE_SUFFIXES = {".exe", ".dll", ".sys", ".cat", ".msi", ".ocx", ".cpl"}


def _import_pfx_thumbprint(pfx: str) -> str:
    """把 PFX 导入 CurrentUser 证书存储区并返回指纹（INS-40）。

    signtool /f + /p 把口令放进 argv，进程列表可见；改导入证书
    存储区后以 /sha1 签名，口令只经子进程环境进 PowerShell。
    """
    ps_path = pfx.replace("'", "''")
    r = _run_ps(
        "$c = Import-PfxCertificate -FilePath '" + ps_path + "' "
        "-CertStoreLocation Cert:\\CurrentUser\\My "
        "-Password (ConvertTo-SecureString $env:AURADSP_PFX_PASS_IN "
        "-AsPlainText -Force); Write-Output $c.Thumbprint",
        extra_env={"AURADSP_PFX_PASS_IN":
                   os.environ.get("AURADSP_SIGN_PASS", "")})
    out = (r.stdout or "").strip()
    if r.returncode != 0 or not out:
        raise die(f"无法导入 PFX 证书: {pfx}")
    thumb = out.splitlines()[0].strip().replace(" ", "")
    if not re.fullmatch(r"[0-9a-fA-F]{40}", thumb):
        raise die("PFX 导入返回了无效 thumbprint")
    return thumb.upper()


def sign_file(args, path: Path) -> None:
    """按显式签名模式签名产物；正式模式缺凭据直接失败。

    INS-25：仅 PE 类产物送 signtool；driver/portable 的 zip
    跳过并明示（完整性由 SHA256SUMS 清单承担），不再中途失败
    留半成品。
    """
    mode = resolve_signature_mode(args)
    if mode == "unsigned":
        return
    if path.suffix.lower() not in SIGNABLE_SUFFIXES:
        log(f"sign[{mode}]: 跳过非 PE 产物 {path.name}"
            "（Authenticode 无此格式 SIP，完整性靠 SHA256SUMS）")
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
    if not thumb and pfx:
        thumb = _import_pfx_thumbprint(pfx)
    cmd += ["/sha1", thumb]
    cmd.append(str(path))
    log(f"sign[{mode}]: {path.name}")
    try:
        subprocess.run(cmd, check=True)
    except (OSError, subprocess.CalledProcessError) as e:
        rc = getattr(e, "returncode", "spawn")
        raise die(f"signtool 签名失败（rc={rc}）: {path.name}")
    # RV22-INS-05：signtool 可由 toolchain/环境推导命中，rc=0 不等于
    # 真签上了——假 signtool 返回 0 即「签名成功」。签后复验产物
    # 签名者指纹与 pin 一致；状态口径与 .cat 门同式：链未受信类
    # （测试证 UnknownError/NotTrusted）靠指纹背书，完整性类
    # （HashMismatch/NotSigned 等）无条件拒绝。
    try:
        status, signer = authenticode_info(path)
    except RuntimeError as e:
        raise die(f"signtool 签后复验无法执行（{e}）: {path.name}")
    if not signer or signer.upper() != thumb.upper():
        raise die(f"signtool 签后复验失败：{path.name} 签名者 "
                  f"{signer[:8] or '无'}… 与 pin {thumb[:8]}… 不一致")
    if status not in ("Valid", "UnknownError", "NotTrusted"):
        raise die(f"signtool 签后复验失败：{path.name} 签名状态 {status}")
