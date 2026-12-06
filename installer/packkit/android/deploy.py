"""`installer/android/deploy.py` 的实现：设备侧部署（真机操作）。

职责（全部走 adb，绝不触碰未授权设备）：

  --status            应用/模块/根与运行时挂载的只读状态报告
  --install-app       安装 dist/android 下的 APK（-r 覆盖安装）
  --uninstall-app     卸载 com.auradsp.app
  --flash-module      推送 KSU zip 并 ksud module install（重启后生效）
  --uninstall-module  ksud module uninstall <id>（重启后完成移除）
  --reboot            重启设备，可 --wait 轮询到 sys.boot_completed
  --list-devices      列出 adb 设备（不要求 --serial）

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
import shutil
import subprocess
import sys
import time
import zipfile
from pathlib import Path

from .. import paths
from ..common import die, log, reconfigure_streams, warn

APP_PACKAGE = "com.auradsp.app"
KSUD_CANDIDATES = (
    "ksud",  # 新版 KernelSU/SukiSU 的 ksud 在 root env 内
    "/data/adb/ksu/bin/ksud",
)
REMOTE_TMP = "/data/local/tmp"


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


def parse_module_id(prop_text: str) -> str | None:
    """从 module.prop 文本中取 `id=`。"""
    for line in prop_text.splitlines():
        line = line.strip()
        if line.startswith("id="):
            value = line[3:].strip()
            return value or None
    return None


def read_module_id_from_zip(zip_path: Path) -> str | None:
    """读取 KSU zip 内 module.prop 的 id（不落盘解压）。"""
    try:
        with zipfile.ZipFile(zip_path) as zf:
            return parse_module_id(zf.read("module.prop").decode("utf-8", "replace"))
    except (OSError, KeyError, zipfile.BadZipFile):
        return None


def resolve_apk(dist_dir: Path, abi: str | None,
                explicit: Path | None = None) -> Path:
    """APK 选择：显式路径 > 按设备 ABI 的 split > universal。"""
    if explicit is not None:
        if not explicit.is_file():
            raise die(f"APK 不存在: {explicit}")
        return explicit
    if abi:
        hit = dist_dir / f"AuraDSP-v0.1.0-android-{abi}.apk"
        if hit.is_file():
            return hit
    for pattern in ("AuraDSP-*-android-universal.apk", "AuraDSP-*-android-*.apk"):
        hits = sorted(dist_dir.glob(pattern), key=lambda p: p.stat().st_mtime,
                      reverse=True)
        if hits:
            return hits[0]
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
    return adb_argv(adb, serial, "push", str(zip_path),
                    f"{REMOTE_TMP}/{zip_path.name}")


def flash_install_shell(zip_path: Path) -> str:
    remote = f"{REMOTE_TMP}/{zip_path.name}"
    attempts = " || ".join(f"{k} module install {remote}" for k in KSUD_CANDIDATES)
    return su_shell(attempts)


def module_uninstall_shell(module_id: str) -> str:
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

    def wait_boot(self, timeout_s: int) -> bool:
        deadline = time.time() + timeout_s
        while time.time() < deadline:
            try:
                out = self.run(adb_argv(self.adb, self.serial, "shell",
                                        "getprop sys.boot_completed"),
                               check=False).strip()
            except SystemExit:
                out = ""
            if out == "1":
                return True
            time.sleep(2)
        return False


def _probe_status(d: Adb, module_id: str) -> dict[str, str]:
    probes: dict[str, str] = {}
    probes["app_version"] = d.shell(
        f"dumpsys package {APP_PACKAGE} 2>/dev/null | "
        "grep -E 'versionCode|versionName' | head -2", check=False)
    probes["app_disabled"] = d.shell(
        f"pm list packages -d 2>/dev/null | grep {APP_PACKAGE}", check=False)
    probes["keyguard"] = d.shell(
        "dumpsys window 2>/dev/null | grep -m1 isKeyguardShowing=true",
        check=False)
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
    locked = "isKeyguardShowing=true" in probes.get("keyguard", "")
    if locked:
        log("  提示: 设备处于锁屏。重启后首次解锁前，App 进程/Activity "
            "不可用（am start 会报 Activity does not exist），解锁后重试即可")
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
        raise die(f"{zip_path.name} 内没有可解析的 module.prop id")
    log(f"刷入 {zip_path.name}（模块 {module_id}）→ {d.serial}")
    d.run(flash_push_argv(d.adb, d.serial, zip_path))
    log(f"已推送至 {REMOTE_TMP}/{zip_path.name}")
    ksud_shell = flash_install_shell(zip_path)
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
        raise die("无法确定模块 id（core/android/ksu_module/module.prop 缺失）")
    log(f"标记卸载模块 {module_id}（重启后完成移除）")
    d.run(adb_argv(d.adb, d.serial, "shell", module_uninstall_shell(module_id)))
    log("已标记。重启用 --reboot --wait；如需反悔："
        f"su -c 'ksud module restore {module_id}'（重启前有效）")
    return 0


def cmd_reboot(d: Adb, wait: bool, timeout_s: int) -> int:
    log(f"重启 {d.serial} …")
    d.run(reboot_argv(d.adb, d.serial))
    if not wait:
        log("已发送重启指令（未等待）")
        return 0
    log(f"等待系统启动完成（上限 {timeout_s}s）…")
    if d.wait_boot(timeout_s):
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
        raise die(f"设备 {serial} 当前状态为 {state}（需要 device；"
                  "检查连接/授权，可先 --list-devices）")

    module_id = None
    prop = paths.KSU_MODULE_DIR / "module.prop"
    if prop.is_file():
        module_id = parse_module_id(prop.read_text(encoding="utf-8",
                                                   errors="replace"))
    module_id = module_id or "auradsp_jdsp"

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
    return cmd_status(d, module_id)
