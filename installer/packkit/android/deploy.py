"""`installer/android/deploy.py` 的实现：设备侧部署（真机操作）。

职责（全部走 adb，绝不触碰未授权设备）：

  --status            应用/模块/根与运行时挂载的只读状态报告
  --install-app       安装 dist/android 下的 APK（-r 覆盖安装）
  --uninstall-app     卸载 com.auradsp.app
  --flash-module      推送 KSU zip 并 ksud module install（重启后生效）
  --uninstall-module  ksud module uninstall <id>（重启后完成移除）
  --reboot            重启设备，可 --wait 轮询到 sys.boot_completed
  --list-devices      列出 adb 设备（不要求 --serial）
  --unlock            锁屏解锁（PIN / 密码 / 图案，可与上面动作组合）

解锁口径（`installer/packkit/android/unlock.py` 只放纯逻辑）：

- 凭据只从环境变量或指定文件读，**只读不打印、不落盘、不进仓库**；
  日志里只出现 `PIN(4)` / `password(8)` / `pattern(5 点)` 这种打码形态。
- 重启后设备停在锁屏时 adb 仍可用（密钥已授权），但 `am start` 会报
  `Activity class does not exist`；`--unlock` 用 `input` 注入解锁。
- 已知不可用场景：adb 未授权（`unauthorized`/`offline`）、FBE 要求开机
  输入 PIN（解锁前 adb 根本不可达）、部分 OEM 拦截注入输入。

安全口径（用户 2026-12-06 裁定）：
- 必须显式指定设备：`--serial` 或环境变量 `AURADSP_ANDROID_SERIAL`；
  工具绝不在多设备/未知设备上猜测目标。
- 可选白名单 `AURADSP_ANDROID_ALLOWED_SERIALS`（逗号分隔）：设置后
  只允许名单内序列号，用于把「红米 SukiSU 机器严禁操作」这类约束
  固化成工具行为而不是人的记忆。

adb 发现顺序：`--adb` → 环境 `AURADSP_ADB` → PATH → `ANDROID_HOME` /
`ANDROID_SDK_ROOT` 下的 `platform-tools/adb`。刻意不内置开发机路径。

模块语义（`core/android/ksu_module/`）：模块刷入后由 ksud 暂存于
`/data/adb/modules_update`，重启时 post-fs-data.sh 才建立 soundfx tmpfs
叠加与 odm xml bind；卸载同理要重启才真正拆除。本工具不擅自重启，
只在输出里提示。
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import sys
import time
import zipfile
from pathlib import Path

from .. import paths
from ..common import die, log, reconfigure_streams, warn
from . import unlock

APP_PACKAGE = "com.auradsp.app"
KSUD_CANDIDATES = (
    "ksud",  # 新版 KernelSU/SukiSU 的 ksud 在 root env 内
    "/data/adb/ksu/bin/ksud",
)
REMOTE_TMP = "/data/local/tmp"
# 远端用固定文件名：本地 zip 名由操作者选，不能进 root shell（2026-12-06 审查 R10）。
REMOTE_KSU_ZIP = f"{REMOTE_TMP}/auradsp-ksu-module.zip"
# Magisk / KernelSU 模块指南对 module.prop id 的规定。它同时保证 id 不含任何
# shell 元字符——id 会被拼进 root shell（R10）。
MODULE_ID_RE = re.compile(r"[a-zA-Z][a-zA-Z0-9._-]+")


# ---------------------------------------------------------------------------
# 纯函数区（单测覆盖，不触网不触设备）
# ---------------------------------------------------------------------------

def find_adb(explicit: str | None = None,
             env: dict[str, str] | None = None,
             which=shutil.which) -> str | None:
    """按文档顺序定位 adb 可执行文件；找不到返回 None。"""
    env = os.environ if env is None else env
    cand_expand = explicit or env.get("AURADSP_ADB")
    if cand_expand:
        p = Path(cand_expand).expanduser()
        return str(p) if p.is_file() else None
    on_path = which("adb")
    if on_path:
        return on_path
    for var in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        root = env.get(var)
        if not root:
            continue
        for name in ("adb.exe", "adb"):
            p = Path(root) / "platform-tools" / name
            if p.is_file():
                return str(p)
    return None


def resolve_serial(cli_serial: str | None,
                   env: dict[str, str] | None = None) -> str:
    """显式设备口径：`--serial` 优先，其次 `AURADSP_ANDROID_SERIAL`。"""
    env = os.environ if env is None else env
    serial = (cli_serial or env.get("AURADSP_ANDROID_SERIAL") or "").strip()
    if not serial:
        raise die("未指定设备。请用 --serial <序列号> 或环境变量 "
                  "AURADSP_ANDROID_SERIAL；多设备/未知设备上工具拒绝猜测"
                  "（可先 --list-devices 查看）")
    return serial


def check_allowlist(serial: str, env: dict[str, str] | None = None) -> None:
    """可选白名单：设置 `AURADSP_ANDROID_ALLOWED_SERIALS` 后仅放行名单内设备。"""
    env = os.environ if env is None else env
    raw = (env.get("AURADSP_ANDROID_ALLOWED_SERIALS") or "").strip()
    if not raw:
        return
    allowed = {s.strip() for s in raw.split(",") if s.strip()}
    if serial not in allowed:
        raise die(f"设备 {serial} 不在 AURADSP_ANDROID_ALLOWED_SERIALS 白名单内"
                  f"（{', '.join(sorted(allowed))}）")


def is_valid_module_id(value: str) -> bool:
    return MODULE_ID_RE.fullmatch(value) is not None


def parse_module_id(prop_text: str) -> str | None:
    """从 module.prop 文本中取 `id=`。

    不合规则的 id 按「没有 id」处理：调用方会报错停下，而不是把它带进
    设备上的 root shell。
    """
    for line in prop_text.splitlines():
        line = line.strip()
        if line.startswith("id="):
            value = line[3:].strip()
            return value if is_valid_module_id(value) else None
    return None


def read_module_id_from_zip(zip_path: Path) -> str | None:
    """读取 KSU zip 内 module.prop 的 id（不落盘解压）。"""
    try:
        with zipfile.ZipFile(zip_path) as zf:
            return parse_module_id(zf.read("module.prop").decode("utf-8", "replace"))
    except (OSError, KeyError, zipfile.BadZipFile):
        return None


_APK_NAME_RE = re.compile(r"^AuraDSP-(v[^-]+)-android-(.+)\.apk$")


def _pick_apk(hits: list[Path], what: str) -> Path | None:
    """同类候选唯一才选；多版本并存拒绝按 mtime 静默装错（INS-73）。"""
    if not hits:
        return None
    versions = {m.group(1) for p in hits
                if (m := _APK_NAME_RE.match(p.name))}
    if len(hits) > 1 and len(versions) > 1:
        names = ", ".join(sorted(p.name for p in hits))
        raise die(f"{what} 有多个版本并存（{names}）；"
                  "请用 --apk 显式指定，避免静默装错版本")
    return sorted(hits, key=lambda p: p.stat().st_mtime, reverse=True)[0]


def resolve_apk(dist_dir: Path, abi: str | None,
                explicit: Path | None = None,
                *, version: str | None = None) -> Path:
    """APK 选择：显式路径 > 按设备 ABI 的 split > universal。

    INS-73：split 名按通配解析（不硬编码版本）；`version` 给定时
    只认该版本（接受带/不带 v），缺件不回落其他版本。无版本参数
    时多版本并存直接拒绝。异 ABI split 永不作为回落。
    """
    if explicit is not None:
        if not explicit.is_file():
            raise die(f"APK 不存在: {explicit}")
        return explicit
    tag = None
    if version:
        tag = version if version.startswith("v") else f"v{version}"
    if abi:
        if tag:
            hit = dist_dir / f"AuraDSP-{tag}-android-{abi}.apk"
            if hit.is_file():
                return hit
            # 同版本 universal 仍可回落（下方 tag 分支）；异版本不行。
        else:
            hit = _pick_apk(
                list(dist_dir.glob(f"AuraDSP-*-android-{abi}.apk")),
                f"{abi} split APK")
            if hit is not None:
                return hit
    if tag:
        hit = dist_dir / f"AuraDSP-{tag}-android-universal.apk"
        if hit.is_file():
            return hit
        raise die(f"在 {dist_dir} 找不到 {tag} 的 universal APK"
                  "（不回落其他版本）")
    hit = _pick_apk(list(dist_dir.glob("AuraDSP-*-android-universal.apk")),
                    "universal APK")
    if hit is not None:
        return hit
    raise die(f"在 {dist_dir} 找不到 APK（先跑 installer/android/pack.py --build）")


def resolve_ksu_zip(dist_dir: Path, explicit: Path | None = None) -> Path:
    """KSU 模块选择：显式路径 > dist 内最新的 AuraDSP-KSU-*.zip。"""
    if explicit is not None:
        if not explicit.is_file():
            raise die(f"KSU 模块不存在: {explicit}")
        return explicit
    hits = sorted(dist_dir.glob("AuraDSP-KSU-*.zip"),
                  key=lambda p: p.stat().st_mtime, reverse=True)
    if not hits:
        raise die(f"在 {dist_dir} 找不到 KSU 模块 zip"
                  "（先跑 installer/android/pack.py --build）")
    return hits[0]


def su_shell(cmd: str) -> str:
    """构造 `su -c '<cmd>'` 的远端 shell 串。

    调用约定（实测生效）：adb shell 收到整条字符串后由设备 sh 解析，
    su -c 拿到的是单引号内的完整命令。命令由本工具生成、不含单引号。
    单引号检查挡不住 `;`、`$()` 等元字符，所以拼进命令的外部值必须先在
    来源处收紧：模块 id 过 MODULE_ID_RE，远端路径固定为 REMOTE_KSU_ZIP。
    """
    if "'" in cmd:
        raise ValueError("su_shell 命令不允许包含单引号")
    return f"su -c '{cmd}'"


def adb_argv(adb: str, serial: str, *args: str) -> list[str]:
    return [adb, "-s", serial, *args]


def install_argv(adb: str, serial: str, apk: Path) -> list[str]:
    return adb_argv(adb, serial, "install", "-r", str(apk))


def uninstall_argv(adb: str, serial: str, package: str = APP_PACKAGE) -> list[str]:
    return adb_argv(adb, serial, "uninstall", package)


def flash_push_argv(adb: str, serial: str, zip_path: Path) -> list[str]:
    return adb_argv(adb, serial, "push", str(zip_path), REMOTE_KSU_ZIP)


def flash_install_shell() -> str:
    attempts = " || ".join(f"{k} module install {REMOTE_KSU_ZIP}"
                           for k in KSUD_CANDIDATES)
    return su_shell(attempts)


def module_uninstall_shell(module_id: str) -> str:
    if not is_valid_module_id(module_id):
        raise ValueError(f"模块 id 不合规则: {module_id!r}")
    attempts = " || ".join(f"{k} module uninstall {module_id}"
                           for k in KSUD_CANDIDATES)
    return su_shell(attempts)


def reboot_argv(adb: str, serial: str) -> list[str]:
    return adb_argv(adb, serial, "reboot")


def parse_app_version(dumpsys_package: str) -> dict[str, str]:
    """从 `dumpsys package` 输出抽取 versionName/versionCode/lastUpdateTime。"""
    out: dict[str, str] = {}
    for line in dumpsys_package.splitlines():
        s = line.strip()
        for key in ("versionCode", "versionName", "lastUpdateTime",
                    "firstInstallTime"):
            prefix = f"{key}="
            if s.startswith(prefix):
                out[key] = s[len(prefix):].strip()
    return out


def build_status(probe: dict[str, str]) -> list[tuple[str, bool, str]]:
    """把远端探针输出汇总为 (名称, 是否通过, 说明) 列表（纯函数，单测覆盖）。"""
    rows: list[tuple[str, bool, str]] = []
    app_raw = probe.get("app_version", "")
    app_disabled = "com.auradsp.app" in probe.get("app_disabled", "")
    if app_raw.strip():
        ver = parse_app_version(app_raw)
        vcode = (ver.get("versionCode", "?").split() or ["?"])[0]
        if app_disabled:
            rows.append(("应用", False,
                         f"{ver.get('versionName', '?')} (code {vcode})，"
                         "已被系统禁用（pm enable com.auradsp.app 恢复）"))
        else:
            rows.append(("应用", True,
                         f"{ver.get('versionName', '?')} (code {vcode})"))
    else:
        rows.append(("应用", False, "未安装"))

    root_ok = "uid=0" in probe.get("root_id", "")
    rows.append(("Root", root_ok, "su 可用" if root_ok else "无 su/未授权"))

    presence = probe.get("module_present", "").strip()
    if presence == "present":
        markers = probe.get("module_markers", "").strip()
        if "remove" in markers:
            rows.append(("模块", False, "已标记卸载（等待重启生效）"))
        elif "disable" in markers:
            rows.append(("模块", False, "已安装但被禁用"))
        else:
            rows.append(("模块", True, "已安装且启用"))
    elif presence == "absent":
        rows.append(("模块", False, "未安装"))
    else:
        rows.append(("模块", False, f"无法判定: {presence or '无输出'}"))

    tmpfs = probe.get("soundfx_tmpfs", "").strip().isdigit() and \
        int(probe.get("soundfx_tmpfs", "0").strip() or 0) > 0
    xml_bind = probe.get("xml_bind", "").strip().isdigit() and \
        int(probe.get("xml_bind", "0").strip() or 0) > 0
    xml_entries = 0
    raw_entries = probe.get("xml_entries", "").strip()
    if raw_entries.isdigit():
        xml_entries = int(raw_entries)
    live_ok = tmpfs and xml_bind and xml_entries > 0
    rows.append(("运行时部署", live_ok,
                 f"tmpfs={'✓' if tmpfs else '✗'} "
                 f"xml-bind={'✓' if xml_bind else '✗'} "
                 f"注册项={xml_entries}"))
    return rows


# ---------------------------------------------------------------------------
# 解锁相关纯函数（凭据一律「只读不打印」，日志只出现打码形态）
# ---------------------------------------------------------------------------

def parse_wm_size(text: str) -> tuple[int, int]:
    """`adb shell wm size` → (W, H)；有 `Override size:` 时优先它。"""
    physical: tuple[int, int] | None = None
    override: tuple[int, int] | None = None
    for line in (text or "").splitlines():
        s = line.strip()
        m = re.search(r"(\d+)\s*x\s*(\d+)", s)
        if m is None:
            continue
        size = (int(m.group(1)), int(m.group(2)))
        if s.startswith("Override"):
            override = size
        elif s.startswith("Physical") and physical is None:
            physical = size
    if override is not None:
        return override
    if physical is not None:
        return physical
    raise die(f"无法从 `wm size` 输出解析屏幕尺寸: {text.strip() or '(空)'}")


def _read_first_line(path: str, read_text=None) -> str:
    """读凭据文件首个非空行；错误信息只含路径，绝不含内容。"""
    p = Path(path).expanduser()
    try:
        if read_text is not None:
            text = read_text(str(p))
        else:
            text = p.read_text(encoding="utf-8", errors="replace")
    except OSError as exc:
        raise die(f"凭据文件不可读: {path} — {exc.strerror or type(exc).__name__}")
    for line in (text or "").splitlines():
        if line.strip():
            return line.strip()
    raise die(f"凭据文件为空（需要首行放凭据）: {path}")


def resolve_unlock_secret(mode: str, env: dict[str, str] | None = None,
                          read_text=None) -> str:
    """按模式取凭据：环境变量优先，其次 `*_FILE` 首行。

    `password` 允许回落到 `AURADSP_UNLOCK_PIN`/`_PIN_FILE`（多数场景
    锁屏只有一个凭据）。`pattern` 的形态是 `1-2-3-6-9` 这类节点序列。
    """
    env = os.environ if env is None else env
    if mode == "pattern":
        pairs = [("AURADSP_UNLOCK_PATTERN", "AURADSP_UNLOCK_PATTERN_FILE")]
    elif mode == "password":
        pairs = [("AURADSP_UNLOCK_PASSWORD", "AURADSP_UNLOCK_PASSWORD_FILE"),
                 ("AURADSP_UNLOCK_PIN", "AURADSP_UNLOCK_PIN_FILE")]
    elif mode == "pin":
        pairs = [("AURADSP_UNLOCK_PIN", "AURADSP_UNLOCK_PIN_FILE")]
    else:
        raise die(f"未知解锁模式: {mode}（可选 {'/'.join(unlock.UNLOCK_MODES)}）")

    for value_var, file_var in pairs:
        value = (env.get(value_var) or "").strip()
        if value:
            return value
        path = (env.get(file_var) or "").strip()
        if path:
            return _read_first_line(path, read_text)
    hint = " 或 ".join(v for pair in pairs for v in pair if v)
    raise die(f"未提供 {mode} 凭据：请设置 {hint}（不要写进仓库/命令日志）")


def resolve_pattern_rect(
        size: tuple[int, int],
        env: dict[str, str] | None = None) -> tuple[int, int, int, int]:
    """图案面板矩形：`AURADSP_UNLOCK_PATTERN_RECT="x,y,w,h"` 缺省按屏幕推算。"""
    env = os.environ if env is None else env
    raw = (env.get("AURADSP_UNLOCK_PATTERN_RECT") or "").strip()
    if not raw:
        return unlock.default_pattern_rect(size)
    try:
        return unlock.parse_rect(raw)
    except ValueError as exc:
        raise die(f"AURADSP_UNLOCK_PATTERN_RECT 需为 \"x,y,w,h\": {exc}")


def lock_state_label(state: str) -> tuple[bool, str]:
    """锁屏状态 → (是否通过, 说明)，供 `--status` 行渲染。"""
    if state == "unlocked":
        return (True, "已解锁")
    if state == "locked":
        return (False, "锁屏中（--unlock 可自动解锁）")
    return (False, "无法判定（--unlock 仍会尝试注入后轮询）")


# ---------------------------------------------------------------------------
# 设备操作区（subprocess；单测不覆盖，验证走真机步骤）
# ---------------------------------------------------------------------------

class Adb:
    def __init__(self, adb: str, serial: str):
        self.adb = adb
        self.serial = serial

    def run(self, argv: list[str], *, check: bool = True) -> str:
        try:
            proc = subprocess.run(argv, capture_output=True, text=True,
                                  encoding="utf-8", errors="replace", timeout=300)
        except (OSError, subprocess.TimeoutExpired) as exc:
            raise die(f"命令执行失败: {' '.join(argv)} — {exc}")
        if check and proc.returncode != 0:
            tail = (proc.stderr or proc.stdout or "").strip().splitlines()[-3:]
            raise die(f"命令返回 {proc.returncode}: {' '.join(argv)}"
                      f"{(' — ' + ' / '.join(tail)) if tail else ''}")
        if proc.returncode != 0 and proc.stderr:
            # INS-79：adb 的离线/未找到报错走 stderr（如
            # `error: device '…' not found`）。check=False 的调用方
            # （get-state/wait_boot）靠返回值判状态，须把 stderr
            # 纳入证据；成功时仍只回 stdout，不污染正常解析。
            return (proc.stdout or "") + proc.stderr
        return proc.stdout

    def shell(self, cmd: str, *, root: bool = False, check: bool = True) -> str:
        full = su_shell(cmd) if root else cmd
        return self.run(adb_argv(self.adb, self.serial, "shell", full),
                        check=check)

    def get_state(self) -> str:
        out = self.run(adb_argv(self.adb, self.serial, "get-state"),
                       check=False).strip()
        return out or "unknown"

    def device_abi(self) -> str | None:
        abi = self.shell("getprop ro.product.cpu.abi", check=False).strip()
        return abi or None

    # -- 解锁相关（2026-12-06）------------------------------------------

    def lock_dumps(self) -> tuple[str, str]:
        """(window 判据行, user 判据行)：交给 `unlock.parse_lock_state`。"""
        window = self.shell(
            "dumpsys window 2>/dev/null | "
            "grep -E 'isKeyguardShowing=|mDreamingLockscreen=|mScreenLocked=' "
            "| head -40", check=False)
        user = self.shell(
            "dumpsys user 2>/dev/null | grep -E 'Started users state' "
            "| head -4", check=False)
        return window, user

    def screen_size(self) -> tuple[int, int]:
        return parse_wm_size(self.shell("wm size", check=False))

    def inject(self, argv: list[str], *, stdin_text: str | None = None) -> None:
        """执行一条 `input …` 注入。

        **刻意不走 `run()`**：`run()` 的错误信息会回显 argv，而注入的
        argv 里可能带凭据。这里失败只报退出码/异常类型，内容一律隐藏。

        R12（2026-12-06 审查）：凭据优先走 **stdin**。设备侧 `read -r s`
        取一行再交给 `input text "$s"`，本机 argv 里只剩这条固定脚本——
        要看明文得读 /proc/<pid>/fd，而不是一次 `ps` 就够。
        调用方在解锁轮询失败时回退到 argv 通道（既有可工作路径）。
        """
        if stdin_text is not None:
            remote = 'read -r s; input text "$s"'
            full = adb_argv(self.adb, self.serial, "shell", remote)
            try:
                proc = subprocess.run(full, input=stdin_text + "\n",
                                      capture_output=True, text=True,
                                      encoding="utf-8", errors="replace",
                                      timeout=60)
            except (OSError, subprocess.TimeoutExpired) as exc:
                raise die(f"注入命令执行失败（内容已隐藏）: {type(exc).__name__}")
            if proc.returncode != 0:
                warn(f"stdin 注入返回 {proc.returncode}（内容已隐藏）")
            return
        full = adb_argv(self.adb, self.serial, "shell", " ".join(argv))
        try:
            proc = subprocess.run(full, capture_output=True, text=True,
                                  encoding="utf-8", errors="replace",
                                  timeout=60)
        except (OSError, subprocess.TimeoutExpired) as exc:
            raise die(f"注入命令执行失败（内容已隐藏）: {type(exc).__name__}")
        if proc.returncode != 0:
            warn(f"注入命令返回 {proc.returncode}（内容已隐藏）")

    def read_boot_id(self) -> str:
        """当前启动周期标识（R14）。取不到返回空串。

        两个来源依次尝试：Android 的 ro.boot.boot_id，以及内核的
        /proc/sys/kernel/random/boot_id（每次启动都不同）。第一条非空行即结果。
        """
        out = self.shell(
            "getprop ro.boot.boot_id 2>/dev/null; "
            "cat /proc/sys/kernel/random/boot_id 2>/dev/null", check=False)
        for line in out.splitlines():
            if line.strip():
                return line.strip()
        return ""

    @staticmethod
    def _parse_boot_id_output(out: str) -> str:
        for line in (out or "").splitlines():
            text = line.strip()
            if text and not text.startswith("error:"):
                return text
        return ""

    @staticmethod
    def _parse_boot_completed_output(out: str, *,
                                      allow_unmarked: bool = False) -> str | None:
        """返回 0/1/空串；无法确认命令是否执行时返回 None。

        真实探测命令带 ``__AURA_BOOT_RC__`` 状态标记，避免把 adb 传输失败
        的空 stdout 误判成“启动标志已清零”。``allow_unmarked`` 只用于主机
        注入的简化 run 桩；生产路径必须看到退出标记。
        """
        text = (out or "").strip()
        match = re.search(r"__AURA_BOOT_RC__(\d+)\s*$", text)
        if match:
            if int(match.group(1)) != 0:
                return None
            text = text[:match.start()].strip()
        elif not allow_unmarked:
            return None
        if text in ("", "0", "1"):
            return text
        return None

    @staticmethod
    def _offline_evidence(state: str) -> bool:
        text = (state or "").strip().lower()
        # INS-79：真实 adb 格式 `error: device '<serial>' not found`
        # （含引号序列号，不含 "device not found" 子串）与
        # `error: closed` 都是断连证据。
        return (text in ("offline", "disconnected", "device offline")
                or "no devices" in text
                or "device not found" in text
                or "device offline" in text
                or re.search(r"error:\s*device\s+'[^']*'\s+not found",
                             text) is not None
                or "error: closed" in text)

    def wait_boot(self, timeout_s: int, previous_boot_id: str = "", *,
                  clock=time.time, sleep=time.sleep, run=None,
                  read_boot_id=None) -> bool:
        """等待设备进入**新的**启动周期并完成开机。

        R14：有重启前 boot id 时，先等 id 改变。没有基线（cmd_reboot 前读取
        失败）时，**不能**直接信任当前仍为 1 的旧 boot_completed：必须先
        观察到明确的 adb 断连，或启动标志合法地变为 0/空，之后才接受 1。

        有基线但持续读不到 boot id 时，只有已经确认发生重启（断连/标志清零/
        id 改变）后，连续约 10s（5 次 × 2s）读不到才允许降级；否则一直等到
        超时，绝不把“读不到 id”当成重启证据。

        ``clock`` / ``sleep`` / ``run`` / ``read_boot_id`` 可注入，主机单测
        不需要真机或真实等待。
        """
        run_fn = run or self.run
        injected_run = run is not None
        if read_boot_id is not None:
            read_id_fn = read_boot_id
        elif run is not None:
            # 注入 run 时也走同一解析路径，便于纯主机测试完整模拟 adb。
            read_id_fn = lambda: self._parse_boot_id_output(run_fn(
                adb_argv(
                    self.adb, self.serial, "shell",
                    "getprop ro.boot.boot_id 2>/dev/null; "
                    "cat /proc/sys/kernel/random/boot_id 2>/dev/null",
                ), check=False))
        else:
            read_id_fn = self.read_boot_id
        previous_boot_id = (previous_boot_id or "").strip()
        deadline = clock() + max(0, timeout_s)
        restart_seen = False
        boot_changed = False
        unknown_ticks = 0
        degrade_warned = False

        while clock() < deadline:
            # get-state 与 getprop 分开：传输错误的空输出不能充当“属性清零”
            # 的证据。get-state 明确 offline / device not found 才记断连。
            try:
                state = run_fn(
                    adb_argv(self.adb, self.serial, "get-state"),
                    check=False,
                )
            except SystemExit:
                state = "unknown"
            if self._offline_evidence(state):
                if not restart_seen:
                    log("已观察到 adb 断连，等待设备重新上线")
                restart_seen = True

            cur = ""
            completed = None
            if not self._offline_evidence(state):
                try:
                    cur = (read_id_fn() or "").strip()
                    raw_completed = run_fn(
                        adb_argv(
                            self.adb, self.serial, "shell",
                            "getprop sys.boot_completed; "
                            "echo __AURA_BOOT_RC__$?",
                        ), check=False)
                    completed = self._parse_boot_completed_output(
                        raw_completed, allow_unmarked=injected_run)
                except SystemExit:
                    cur, completed = "", None

                # 合法读到的 0/空表示新启动周期的属性服务尚未宣告完成。
                if completed in ("", "0"):
                    restart_seen = True

                if previous_boot_id and cur and cur != previous_boot_id:
                    restart_seen = True
                    boot_changed = True
                    unknown_ticks = 0
                elif previous_boot_id and not boot_changed and restart_seen \
                        and not cur:
                    # 只统计确认重启后的连续未知轮次；约 10s 后保留旧降级，
                    # 但此时 restart_seen 已保证不是旧周期。
                    unknown_ticks += 1
                    if unknown_ticks >= 5 and not degrade_warned:
                        warn("重启后持续读不到 boot id，降级为等待 boot_completed")
                        boot_changed = True
                        degrade_warned = True
                elif cur:
                    unknown_ticks = 0

            ready = (restart_seen and completed == "1"
                     and (not previous_boot_id or boot_changed))
            if ready:
                return True

            remaining = deadline - clock()
            if remaining <= 0:
                break
            sleep(min(2.0, remaining))
        if not restart_seen and not previous_boot_id:
            warn("未能观察到 adb 断连或 boot_completed 清零；"
                 "无 boot id 基线时拒绝把旧周期的 boot_completed=1 当作重启成功")
        return False


def _probe_status(d: Adb, module_id: str) -> dict[str, str]:
    if not is_valid_module_id(module_id):  # 下面拼进 root shell（R10）
        raise die(f"模块 id 不合规则: {module_id!r}")
    probes: dict[str, str] = {}
    probes["app_version"] = d.shell(
        f"dumpsys package {APP_PACKAGE} 2>/dev/null | "
        "grep -E 'versionCode|versionName' | head -2", check=False)
    probes["app_disabled"] = d.shell(
        f"pm list packages -d 2>/dev/null | grep {APP_PACKAGE}", check=False)
    probes["root_id"] = d.shell("id", root=True, check=False)
    probes["module_present"] = d.shell(
        f"test -d /data/adb/modules/{module_id} && echo present || echo absent",
        root=True, check=False).strip()
    probes["module_markers"] = d.shell(
        f"ls /data/adb/modules/{module_id}/disable "
        f"/data/adb/modules/{module_id}/remove 2>/dev/null", root=True,
        check=False)
    probes["soundfx_tmpfs"] = d.shell(
        'grep -c " /vendor/lib64/soundfx tmpfs" /proc/mounts', root=True,
        check=False)
    probes["xml_bind"] = d.shell(
        'grep -c " /odm/etc/audio_effects_config.xml " /proc/self/mountinfo',
        root=True, check=False)
    probes["xml_entries"] = d.shell(
        "grep -c auradsp /odm/etc/audio_effects_config.xml", root=True,
        check=False)
    return probes


def cmd_unlock(d: Adb, mode: str, secret: str, timeout_s: int) -> int:
    """锁屏解锁：判状态 → 注入 → 轮询。0=已解锁，3=仍未解锁。"""
    window, user = d.lock_dumps()
    state = unlock.parse_lock_state(window, user)
    masked = unlock.mask_secret(mode, secret)
    if state == "unlocked":
        log("设备已解锁，无需注入")
        return 0
    size = d.screen_size()
    rect = resolve_pattern_rect(size) if mode == "pattern" else None
    try:
        plan = unlock.build_unlock_plan(mode, secret, size, rect)
    except ValueError as exc:
        raise die(f"解锁计划构造失败: {exc}")
    log(f"锁屏状态 {state}；注入 {masked}（{len(plan)} 条 input，"
        f"屏幕 {size[0]}x{size[1]}，超时 {timeout_s}s）")

    def _is_text_step(argv: list[str]) -> bool:
        return len(argv) >= 2 and argv[0] == "input" and argv[1] == "text"

    def _run_plan(use_stdin: bool) -> None:
        for i, argv in enumerate(plan):
            if i:
                time.sleep(0.2)  # 给锁屏 UI 时间响应上一条注入
            if use_stdin and _is_text_step(argv):
                # R12：凭据走 stdin，不进本机 argv；传给 inject 的
                # argv 也净化掉凭据（INS-78 纵深防御）。
                d.inject(["input", "text"], stdin_text=secret)
            else:
                d.inject(argv)

    def _wait_unlocked(seconds: int) -> bool:
        deadline = time.time() + max(1, seconds)
        while time.time() < deadline:
            window, user = d.lock_dumps()
            if unlock.parse_lock_state(window, user) == "unlocked":
                return True
            time.sleep(0.5)
        return False

    text_mode = mode in ("pin", "password")
    _run_plan(use_stdin=text_mode)
    if _wait_unlocked(timeout_s):
        log("已解锁")
        return 0
    if text_mode:
        # R12（2026-12-06 审查）：部分 adb/设备组合无法把 stdin 透传给
        # `read`（pty 行缓冲、老 adb 行为差异），静默失败时解锁会失效。
        # 回退到既有可工作路径再试一次——此时凭据会进本机 argv，明确告警。
        warn("stdin 注入未解锁，回退为命令行传参重试"
             "（凭据将在本机进程列表短暂可见，勿在共享环境使用真实凭据）")
        _run_plan(use_stdin=False)
        if _wait_unlocked(timeout_s):
            log("已解锁（回退通道）")
            return 0
    log("解锁失败（仍未解锁）")
    return 3


def cmd_status(d: Adb, module_id: str) -> int:
    model = d.shell("getprop ro.product.model", check=False).strip()
    release = d.shell("getprop ro.build.version.release", check=False).strip()
    log(f"设备: {d.serial} ({model or '?'} / Android {release or '?'})")
    probes = _probe_status(d, module_id)
    rows = build_status(probes)
    ok = True
    for name, passed, detail in rows:
        icon = "OK" if passed else "!!"
        log(f"  [{icon}] {name}: {detail}")
        ok = ok and passed
    window, user = d.lock_dumps()
    lock_state = unlock.parse_lock_state(window, user)
    lock_ok, lock_detail = lock_state_label(lock_state)
    # 锁屏只作信息行，不参与 ok：保持 --status 既有退出码语义
    log(f"  [{'OK' if lock_ok else '!!'}] 锁屏: {lock_detail}")
    if lock_state == "locked":
        log("  提示: 锁屏状态下 App 进程/Activity 不可用（am start 会报 "
            "Activity does not exist）；--unlock 可自动解锁后重试")
    if not ok:
        log("状态未全部通过（模块未安装/未生效时先 --flash-module 并重启）")
        return 1
    return 0


def cmd_install_app(d: Adb, dist_dir: Path, explicit: Path | None) -> int:
    abi = d.device_abi()
    apk = resolve_apk(dist_dir, abi, explicit)
    log(f"安装 {apk.name} → {d.serial} (ABI={abi or '?'})")
    out = d.run(install_argv(d.adb, d.serial, apk))
    log(f"安装完成: {'Success' if 'Success' in out else out.strip()}")
    return 0


def cmd_uninstall_app(d: Adb) -> int:
    log(f"卸载 {APP_PACKAGE} ← {d.serial}")
    out = d.run(uninstall_argv(d.adb, d.serial))
    log(f"卸载完成: {out.strip()}")
    return 0


def cmd_flash_module(d: Adb, dist_dir: Path, explicit: Path | None) -> int:
    zip_path = resolve_ksu_zip(dist_dir, explicit)
    module_id = read_module_id_from_zip(zip_path)
    if not module_id:
        raise die(f"{zip_path.name} 内没有合规的 module.prop id"
                  f"（须匹配 {MODULE_ID_RE.pattern}）")
    log(f"刷入 {zip_path.name}（模块 {module_id}）→ {d.serial}")
    d.run(flash_push_argv(d.adb, d.serial, zip_path))
    log(f"已推送至 {REMOTE_KSU_ZIP}")
    ksud_shell = flash_install_shell()
    out = d.run(adb_argv(d.adb, d.serial, "shell", ksud_shell))
    log("ksud 安装输出末行: " +
        (" / ".join([ln for ln in out.strip().splitlines() if ln][-2:]) or "-"))
    log("模块已暂存，重启后生效（--reboot --wait 可一步完成）")
    return 0


def cmd_uninstall_module(d: Adb, dist_dir: Path) -> int:
    module_id = None
    prop = paths.KSU_MODULE_DIR / "module.prop"
    if prop.is_file():
        module_id = parse_module_id(prop.read_text(encoding="utf-8",
                                                   errors="replace"))
    if not module_id:
        zips = sorted(dist_dir.glob("AuraDSP-KSU-*.zip"))
        if zips:
            module_id = read_module_id_from_zip(zips[-1])
    if not module_id:
        raise die("无法确定模块 id（core/android/ksu_module/module.prop 缺失，"
                  f"或 id 不匹配 {MODULE_ID_RE.pattern}）")
    log(f"标记卸载模块 {module_id}（重启后完成移除）")
    d.run(adb_argv(d.adb, d.serial, "shell", module_uninstall_shell(module_id)))
    log("已标记。重启用 --reboot --wait；如需反悔："
        f"su -c 'ksud module restore {module_id}'（重启前有效）")
    return 0


def cmd_reboot(d: Adb, wait: bool, timeout_s: int) -> int:
    log(f"重启 {d.serial} …")
    # R14：先记下当前启动周期，wait_boot 靠它确认设备真的重启过（而不是
    # 在 reboot 命令返回后、设备掉线前的窗口里读到旧周期的 boot_completed=1）。
    prev_boot_id = d.read_boot_id() if wait else ""
    d.run(reboot_argv(d.adb, d.serial))
    if not wait:
        log("已发送重启指令（未等待）")
        return 0
    log(f"等待系统启动完成（上限 {timeout_s}s）…")
    if d.wait_boot(timeout_s, previous_boot_id=prev_boot_id):
        log("系统已启动完成")
        return 0
    raise die(f"等待启动超时（{timeout_s}s）；设备可能仍在启动，稍后手动 --status")


def cmd_list_devices(adb: str) -> int:
    try:
        proc = subprocess.run([adb, "devices", "-l"], capture_output=True,
                              text=True, encoding="utf-8", errors="replace",
                              timeout=60)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise die(f"adb devices 执行失败: {exc}")
    print(proc.stdout.rstrip())
    return 0


# ---------------------------------------------------------------------------
# CLI 入口（由 installer/android/deploy.py 薄壳调用）
# ---------------------------------------------------------------------------

def parse_args(argv: list[str]):
    import argparse

    ap = argparse.ArgumentParser(
        prog="deploy.py (android)",
        description="AuraDSP Android 真机部署（安装/卸载 APK、刷入/卸载 KSU "
                    "模块、重启、状态）")
    act = ap.add_mutually_exclusive_group()
    act.add_argument("--status", action="store_true",
                     help="只读状态报告（默认动作）")
    act.add_argument("--install-app", action="store_true",
                     help="安装 dist/android 的 APK（-r 覆盖）")
    act.add_argument("--uninstall-app", action="store_true",
                     help=f"卸载 {APP_PACKAGE}")
    act.add_argument("--flash-module", action="store_true",
                     help="推送并 ksud 安装 KSU 模块（重启后生效）")
    act.add_argument("--uninstall-module", action="store_true",
                     help="标记卸载 KSU 模块（重启后完成）")
    act.add_argument("--reboot", action="store_true", help="重启设备")
    ap.add_argument("--list-devices", action="store_true",
                    help="列出 adb 设备后退出（不需要 --serial）")
    ap.add_argument("--serial", help="目标设备序列号（或用 "
                                     "AURADSP_ANDROID_SERIAL）")
    ap.add_argument("--adb", help="adb 可执行路径（或用 AURADSP_ADB）")
    ap.add_argument("--apk", type=Path, help="指定 APK 路径（默认按设备 ABI 选）")
    ap.add_argument("--zip", dest="ksu_zip", type=Path,
                    help="指定 KSU 模块 zip（默认取 dist/android 最新）")
    ap.add_argument("--dist", type=Path, default=paths.ANDROID_DIST_DIR,
                    help="产物目录（默认 dist/android）")
    ap.add_argument("--wait", action="store_true", help="重启后等待启动完成")
    ap.add_argument("--wait-timeout", type=int, default=180,
                    help="--wait 的超时秒数（默认 180）")
    ap.add_argument("--unlock", action="store_true",
                    help="锁屏解锁（可与 --install-app/--flash-module 组合；"
                         "凭据见 AURADSP_UNLOCK_*）")
    ap.add_argument("--unlock-mode", choices=unlock.UNLOCK_MODES,
                    default="pin", help="锁屏凭据类型（默认 pin）")
    ap.add_argument("--unlock-timeout", type=int, default=20,
                    help="注入后等待「已解锁」的超时秒数（默认 20）")
    return ap.parse_args(argv)


def main(argv: list[str]) -> int:
    reconfigure_streams()
    args = parse_args(argv)

    adb = find_adb(args.adb)
    if not adb:
        raise die("找不到 adb：请设置 AURADSP_ADB 或把 platform-tools 放进 "
                  "PATH / ANDROID_HOME")
    if args.list_devices:
        return cmd_list_devices(adb)

    serial = resolve_serial(args.serial)
    check_allowlist(serial)

    d = Adb(adb, serial)
    state = d.get_state()
    if state != "device":
        hint = ("设备重启后未授权 ADB（或尚未开机完成），无法自动解锁："
                "请先手工解锁并在弹窗里勾选「始终允许」"
                if args.unlock else "检查连接/授权")
        raise die(f"设备 {serial} 当前状态为 {state}（需要 device；{hint}，"
                  "可先 --list-devices）。若设备刚重启且开机就要输入 PIN"
                  "（FBE），解锁前 adb 不可达，只能手工解锁")

    module_id = None
    prop = paths.KSU_MODULE_DIR / "module.prop"
    if prop.is_file():
        module_id = parse_module_id(prop.read_text(encoding="utf-8",
                                                   errors="replace"))
    module_id = module_id or "auradsp_jdsp"

    acts = (args.install_app or args.uninstall_app or args.flash_module
            or args.uninstall_module or args.reboot or args.status)
    unlock_rc = 0
    if args.unlock:
        secret = resolve_unlock_secret(args.unlock_mode)
        unlock_rc = cmd_unlock(d, args.unlock_mode, secret,
                               args.unlock_timeout)
        if unlock_rc != 0:
            if not acts:
                return unlock_rc
            warn("解锁未成功，继续执行后续动作（安装/刷入不依赖解锁态）")

    if args.install_app:
        return cmd_install_app(d, args.dist, args.apk)
    if args.uninstall_app:
        return cmd_uninstall_app(d)
    if args.flash_module:
        return cmd_flash_module(d, args.dist, args.ksu_zip)
    if args.uninstall_module:
        return cmd_uninstall_module(d, args.dist)
    if args.reboot:
        return cmd_reboot(d, args.wait, args.wait_timeout)
    if acts:
        return cmd_status(d, module_id)
    return unlock_rc
