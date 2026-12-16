"""Android 签名状态与产物验签。

设计口径（用户 2026-12-04 裁定）：

- **缺签名环境变量时维持 Gradle 的静默回退**（release 构建落 debug 签名）。
  本模块只负责如实报告，不把「缺密钥」升级成打包失败——本地验证需要它。
- **但已签名产物的签名必须可验证**：apksigner/jarsigner 报告签名损坏时
  打包失败；debug 证书只告警，并在清单里记明 `signing: debug`，避免
  把调试包误当发布包。

工具定位顺序：

  APK  apksigner.jar（build-tools/<ver>/lib/apksigner.jar，java -jar 调用）
       → PATH 上的 apksigner 可执行文件
  AAB  jarsigner（JAVA_HOME/bin 或 PATH）

找不到工具时返回 `available=False`，调用方按 WARN 处理；这与「密钥缺失
静默回退」同属不阻塞口径，但会在日志/清单中留下明确证据。
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path

from .. import paths

SIGNING_ENV_VARS = (
    "AURADSP_KEYSTORE",
    "AURADSP_KEYSTORE_PASSWORD",
    "AURADSP_KEY_ALIAS",
    "AURADSP_KEY_PASSWORD",
)

DEBUG_DN_MARKER = "CN=Android Debug"


def _toolchain_signing() -> dict:
    """读 toolchain.json / toolchain.local.json 的 signing.android 段。

    业主口径（2026-12-15）：发布相关配置应能在根目录 json 里配好，
    不必每次在命令行定义一堆环境变量；环境变量仍是兜底且**优先级最高**。

    配置形如：
        "signing": { "android": {
            "keystore": "D:/keys/a.jks",
            "store_password_cmd": "python tools/lib/secret.py get ks",
            "key_alias": "auradsp",
            "key_password_cmd": "..." } }
    `*_password_cmd` 取命令 stdout 末行作密码（避免明文入库）。
    """
    try:
        import importlib.util

        here = Path(__file__).resolve()
        # installer/packkit/android/signing.py -> 仓库根
        root = here.parents[3]
        mod_path = root / "tools" / "lib" / "toolchain.py"
        if not mod_path.is_file():
            return {}
        spec = importlib.util.spec_from_file_location(
            "aura_tc_signing", mod_path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        sec = (mod.load().get("signing") or {})
        if isinstance(sec, dict):
            android = sec.get("android")
            return android if isinstance(android, dict) else {}
        return {}
    except Exception:  # noqa: BLE001
        return {}


_PASSWORD_KEYS = {
    "AURADSP_KEYSTORE_PASSWORD": ("store_password", "store_password_cmd"),
    "AURADSP_KEY_PASSWORD": ("key_password", "key_password_cmd"),
}


def _password_from_cmd(cmd: str) -> str:
    """执行取密码命令，返回 stdout 首行。失败返回空（不抛）。"""
    try:
        import subprocess as _sp

        r = _sp.run(cmd, shell=True, capture_output=True, text=True,
                    timeout=30)
        if r.returncode != 0:
            return ""
        out = (r.stdout or "").strip().splitlines()
        return out[0].strip() if out else ""
    except Exception:  # noqa: BLE001
        return ""


def effective_signing_env(
    env: dict[str, str] | None = None,
) -> tuple[dict[str, str], dict[str, str]]:
    """合成「有效的签名环境」：**环境变量优先，toolchain 配置兜底**。

    返回 (合成后的映射, 每个值的来源说明)。来源可能为
    `env` / `toolchain` / `toolchain_cmd` / `missing`。
    """
    source = dict(os.environ if env is None else env)
    cfg = _toolchain_signing()
    merged: dict[str, str] = {}
    origins: dict[str, str] = {}

    for var in SIGNING_ENV_VARS:
        v = (source.get(var) or "").strip()
        if v:
            merged[var] = v
            origins[var] = "env"
            continue
        if var in _PASSWORD_KEYS:
            plain, cmd_key = _PASSWORD_KEYS[var]
            p = str(cfg.get(plain) or "").strip()
            if p:
                merged[var] = p
                origins[var] = "toolchain"
                continue
            c = str(cfg.get(cmd_key) or "").strip()
            if c:
                pv = _password_from_cmd(c)
                if pv:
                    merged[var] = pv
                    origins[var] = "toolchain_cmd"
                    continue
        else:
            # keystore / alias：配置键名与变量名一一对应（小写下划线）
            key = {"AURADSP_KEYSTORE": "keystore",
                   "AURADSP_KEY_ALIAS": "key_alias"}.get(var, "")
            if key:
                p = str(cfg.get(key) or "").strip()
                if p:
                    merged[var] = p
                    origins[var] = "toolchain"
                    continue
        origins[var] = "missing"

    return merged, origins


@dataclass(frozen=True)
class SignatureInfo:
    """一次验签结论。`available=False` 表示工具缺失，不是签名无效。"""

    available: bool
    ok: bool
    debug: bool = False
    dn: str = ""
    sha256: str = ""
    detail: str = ""


def child_signing_env(env: dict[str, str] | None = None) -> dict[str, str]:
    """返回保留父环境、并叠加有效签名值的子进程环境。

    ``effective_signing_env`` 只含四个签名变量，不能直接拿去替换整个
    ``os.environ``（否则 PATH/JAVA_HOME/ANDROID_HOME 都会丢失）。这里也不
    删除父环境中的缺失变量：空值等价于未配置，保留它可避免改变既有行为。
    """
    merged, _origins = effective_signing_env(env)
    child = dict(os.environ if env is None else env)
    for name, value in merged.items():
        if value:
            child[name] = value
    return child


def signing_env_status(env: dict[str, str] | None = None) -> tuple[bool, list[str]]:
    """返回 (四变量是否齐备, 缺失变量名列表)。

    2026-12-15：改为「环境变量优先，toolchain.json 的 signing.android 兜底」。
    环境变量显式给了就用它，否则读根目录 json 配置（含 *_password_cmd）。
    """
    merged, _origins = effective_signing_env(env)
    missing = [name for name in SIGNING_ENV_VARS
               if not (merged.get(name) or "").strip()]
    return (not missing, missing)


def signing_env_detail(env: dict[str, str] | None = None) -> str:
    merged, origins = effective_signing_env(env)
    complete, missing = signing_env_status(env)
    if complete:
        srcs = sorted({origins.get(v, "?") for v in SIGNING_ENV_VARS})
        via = "环境变量" if srcs == ["env"] else "toolchain.json"
        return f"四变量齐备（{via}，release 使用正式签名）"
    return ("缺 " + ", ".join(missing)
            + "；Gradle 将回退 debug 签名（仅本地验证，发布产物必须带齐）")


def find_android_sdk() -> Path | None:
    """按 env → local.properties 的顺序定位 Android SDK。"""
    for name in ("ANDROID_HOME", "ANDROID_SDK_ROOT", "ANDROID_SDK"):
        raw = os.environ.get(name)
        if raw:
            p = Path(raw).expanduser()
            if p.is_dir():
                return p

    local = paths.ANDROID_LOCAL_PROPERTIES
    if local.is_file():
        try:
            text = local.read_text(encoding="utf-8", errors="replace")
        except OSError:
            return None
        for line in text.splitlines():
            line = line.strip()
            if line.startswith("sdk.dir="):
                p = Path(line.split("=", 1)[1].strip()).expanduser()
                if p.is_dir():
                    return p
    return None


def _version_key(name: str) -> tuple[int, ...]:
    return tuple(int(part) if part.isdigit() else 0
                 for part in re.split(r"[.\-]", name))


def _build_tools_dirs(sdk: Path | None = None) -> list[Path]:
    sdk = sdk or find_android_sdk()
    if sdk is None:
        return []
    root = sdk / "build-tools"
    if not root.is_dir():
        return []
    return sorted((p for p in root.iterdir() if p.is_dir()),
                  key=lambda p: _version_key(p.name), reverse=True)


def find_java() -> str | None:
    java_home = os.environ.get("JAVA_HOME")
    if java_home:
        exe = Path(java_home) / "bin" / ("java.exe" if os.name == "nt" else "java")
        if exe.is_file():
            return str(exe)
    return shutil.which("java") or shutil.which("java.exe")


def find_apksigner() -> list[str] | None:
    """返回可直接拼到子进程前的命令前缀（java -jar … 或可执行文件）。"""
    override = os.environ.get("AURADSP_APKSIGNER_JAR")
    jar: Path | None = Path(override).expanduser() if override else None
    if jar is not None and not jar.is_file():
        jar = None
    if jar is None:
        for bt in _build_tools_dirs():
            candidate = bt / "lib" / "apksigner.jar"
            if candidate.is_file():
                jar = candidate
                break
    if jar is not None:
        java = find_java()
        if java:
            return [java, "-jar", str(jar)]
        # INS-68：jar 在场但无 java 时继续试 PATH（模块头「jar → PATH」
        # 口径），不得直接放弃验签。

    exe = shutil.which("apksigner") or shutil.which("apksigner.bat")
    return [exe] if exe else None


def find_jarsigner() -> str | None:
    java_home = os.environ.get("JAVA_HOME")
    if java_home:
        exe = Path(java_home) / "bin" / ("jarsigner.exe" if os.name == "nt"
                                         else "jarsigner")
        if exe.is_file():
            return str(exe)
    return shutil.which("jarsigner") or shutil.which("jarsigner.exe")


def _first_match(pattern: str, text: str) -> str:
    m = re.search(pattern, text)
    return m.group(1).strip() if m else ""


def verify_apk(path: Path, tool: list[str] | None = None,
               env: dict[str, str] | None = None) -> SignatureInfo:
    """调用 apksigner 验签 APK；工具缺失时 available=False。"""
    tool = tool or find_apksigner()
    if not tool:
        return SignatureInfo(False, False, detail="apksigner 不可用（找不到 build-tools 或 java）")
    run_kwargs = {"env": env} if env is not None else {}
    r = subprocess.run([*tool, "verify", "--print-certs", str(path)],
                       capture_output=True, text=True, errors="replace",
                       **run_kwargs)
    out = (r.stdout or "") + (r.stderr or "")
    if r.returncode != 0:
        return SignatureInfo(True, False, detail=out.strip()[:400])
    # apksigner 输出格式随 build-tools 版本漂移（Signer #1 / V2
    # Signer / Signer (minSdkVersion=…) 前缀），只锚定证书字段本身。
    dn = _first_match(r"certificate DN:\s*(.+)", out)
    digest = _first_match(
        r"certificate SHA-256 digest:\s*([0-9a-fA-F:]+)", out)
    sha256 = digest.replace(":", "").lower()
    # INS-68：rc=0 不够——必须解析到 DN 与完整 SHA-256 摘要才 ok，
    # 防工具被劫持/输出格式变化/空输出时把未验包记为「正式签名」。
    if not dn or len(sha256) != 64:
        return SignatureInfo(
            True, False, dn=dn, sha256=sha256,
            detail="apksigner rc=0 但未解析到证书 DN/SHA-256 摘要"
                   f"（DN={'有' if dn else '缺'}，摘要={'有' if sha256 else '缺'}）")
    return SignatureInfo(
        available=True,
        ok=True,
        debug=DEBUG_DN_MARKER in dn or DEBUG_DN_MARKER in out,
        dn=dn,
        sha256=sha256,
    )


def verify_aab(path: Path, tool: str | None = None,
               env: dict[str, str] | None = None) -> SignatureInfo:
    """用 jarsigner 验签 AAB（AAB 是 JAR 签名，不是 APK v2/v3）。"""
    tool = tool or find_jarsigner()
    if not tool:
        return SignatureInfo(False, False, detail="jarsigner 不可用（找不到 JDK）")
    run_kwargs = {"env": env} if env is not None else {}
    r = subprocess.run([tool, "-verify", "-verbose", "-certs", str(path)],
                       capture_output=True, text=True, errors="replace",
                       **run_kwargs)
    out = (r.stdout or "") + (r.stderr or "")
    unsigned = "jar is unsigned" in out.lower()
    if r.returncode != 0 or unsigned:
        detail = "jar is unsigned" if unsigned else out.strip()[:400]
        return SignatureInfo(True, False, detail=detail)
    dn = _first_match(r"X\.509,\s*(.+)", out)
    digest = _first_match(r"SHA-256 digest:\s*([0-9a-fA-F:]+)", out)
    # INS-68：同 verify_apk，rc=0 但无证书 DN 不得 ok。
    if not dn:
        return SignatureInfo(
            True, False,
            detail="jarsigner rc=0 但未解析到证书 DN（X.509）")
    return SignatureInfo(
        available=True,
        ok=True,
        debug=DEBUG_DN_MARKER in out,
        dn=dn,
        sha256=digest.replace(":", "").lower(),
    )


def verify_artifact(path: Path, env: dict[str, str] | None = None) -> SignatureInfo:
    if path.suffix.lower() == ".aab":
        return verify_aab(path, env=env)
    return verify_apk(path, env=env)


def describe(info: SignatureInfo) -> str:
    if not info.available:
        return f"未验签（{info.detail}）"
    if not info.ok:
        return f"验签失败（{info.detail}）"
    if info.debug:
        return "debug 签名（不可用于发布）"
    who = info.dn or "正式证书"
    if info.sha256:
        return f"正式签名 {who}（SHA-256 {info.sha256[:16]}…）"
    return f"正式签名 {who}"
