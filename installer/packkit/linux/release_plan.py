"""Linux 发布策略（2026-11-20 收编）。

与 Windows 的结构差异，全部收敛在这一个文件里：

- **四件固定组合**：deb / driver / appimage / portable 一次全出，没有
  「选几个模式」的发布概念（`pack.py --only` 是排障用的，不是发布用的）。
- **单档位**：产物名不含档位后缀（03 §5），所以一次发布只能一个资源档位。
  `normalize_tiers` 在这里把多档请求直接拒掉，而不是让后打的包静默覆盖。
- **无 Setup**：Linux 没有自研安装器，deb 由 apt 消费。
- **自检靠 dpkg/tar**：没有 Windows 那种 80 字节尾块，改为调
  `dpkg-deb --info/--contents` 与 `tar -tzf` 验证封装可读——这正是用户
  装包时 dpkg 会做的事，比自研校验更贴近真实失败面。
"""

from __future__ import annotations

import io
import platform
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

from .. import paths
from ..common import die, log
from ..deliver import DeliveryItem
from ..naming import DRIVER_REVISION, LINUX_MODES, RESOURCE_TIERS, LinuxArtifactNames
from ..release_api import Gate
from . import appimage

PACK_PY = paths.LINUX_DIR / "pack.py"

# Linux 打包的硬依赖（缺任一件都做不出可用的包）
REQUIRED_TOOLS = {
    "dpkg-deb": "deb 封装",
    "gzip": "changelog 压缩（-n 保证可复现）",
    "du": "Installed-Size 口径",
    "tar": "便携包",
}


def _tool_missing() -> list[str]:
    return [f"{c}（{why}）" for c, why in REQUIRED_TOOLS.items()
            if shutil.which(c) is None]


# 驱动包 modprobe 配置必须带齐的选项（INS-03：与 App 提示、三语 l10n、
# installer/linux/driver/README.md 同口径；少任何一项都会让「开机加载」与
# 「照提示手动加载」得到不同的卡）。
ALOOP_REQUIRED_OPTIONS = ("index=2", "enable=1")

# INS-03（2026-12-29）：官方 Linux 构建的 glibc 基线（03 §1）。宿主 glibc
# 高于基线时产物可能引用更高版本 GLIBC 符号，在 Ubuntu 22.04 上跑不起来。
GLIBC_BASELINE = (2, 35)


def _host_glibc_version() -> tuple[int, int] | None:
    try:
        lib, ver = platform.libc_ver()
    except Exception:
        return None
    if lib != "glibc" or not ver:
        return None
    parts = ver.split(".")
    try:
        return int(parts[0]), int(parts[1])
    except (ValueError, IndexError):
        return None


def glibc_gate(strict: bool = False) -> Gate:
    """宿主 glibc 基线门禁：>2.35 默认 WARN，strict（--publish/--strict）FAIL。"""
    ver = _host_glibc_version()
    if ver is None:
        status = "FAIL" if strict else "WARN"
        return Gate("glibc 基线", status,
                    "无法读取宿主 glibc 版本（官方发布需 Ubuntu 22.04 / glibc 2.35）")
    text = f"{ver[0]}.{ver[1]}"
    if ver > GLIBC_BASELINE:
        status = "FAIL" if strict else "WARN"
        return Gate(
            "glibc 基线", status,
            f"宿主 glibc {text} > 2.35（官方发布需 Ubuntu 22.04 / glibc 2.35；"
            "当前产物可能要求更高 GLIBC 符号）")
    return Gate("glibc 基线", "OK", f"宿主 glibc {text}（基线 2.35）")


def aloop_options(conf: str) -> list[str]:
    """取 modprobe 配置里生效的 `options snd-aloop …` 选项（跳过注释行）。"""
    out: list[str] = []
    for line in conf.splitlines():
        parts = line.split("#", 1)[0].split()
        if len(parts) >= 3 and parts[:2] == ["options", "snd-aloop"]:
            out.extend(parts[2:])
    return out


def _bundle_problems(bundle: Path) -> list[str]:
    """逐项列出 bundle 缺件，不抛异常（预检要一次看全，而不是看第一条）。"""
    if not bundle.is_dir():
        return [f"bundle 目录不存在: {bundle}"]
    problems = []
    for rel in paths.LINUX_BUNDLE_REQUIRED:
        p = bundle / rel
        if not p.is_file():
            problems.append(rel)
        elif rel == "auradsp_app" and not (p.stat().st_mode & 0o111):
            problems.append(f"{rel}（不可执行）")
    from .bundle import bundle_link_problems
    problems.extend(bundle_link_problems(bundle))
    return problems


class LinuxPlan:
    name = "linux"

    def __init__(self, bundle: Path | None = None) -> None:
        self.bundle = bundle or paths.LINUX_BUNDLE

    # ---- 门禁 ----
    def preflight(self, tiers: list[str], *, strict: bool = False) -> list[Gate]:
        gates: list[Gate] = []

        machine = platform.machine()
        if sys.platform != "linux":
            gates.append(Gate(
                "平台", "FAIL",
                "Linux 打包需在 Linux/WSL 执行（dpkg-deb 等不可替代）"))
        elif machine not in ("x86_64", "AMD64"):
            # INS-08：产物名/deb Architecture 写死 amd64/x86_64，
            # 异架构机打包只会产出标注不符的包，预检直接拦。
            gates.append(Gate(
                "平台", "FAIL",
                f"{sys.platform}/{machine}：Linux 产物为 amd64/x86_64，"
                "异架构机禁止打包"))
        else:
            gates.append(Gate("平台", "OK", f"{sys.platform}/{machine}"))

        gates.append(glibc_gate(strict))

        missing = _tool_missing()
        gates.append(Gate(
            "打包工具", "FAIL" if missing else "OK",
            f"缺 {', '.join(missing)}" if missing else
            f"{len(REQUIRED_TOOLS)} 件齐备（dpkg-deb/gzip/du/tar）"))

        problems = _bundle_problems(self.bundle)
        gates.append(Gate(
            "bundle", "FAIL" if problems else "OK",
            f"缺 {', '.join(problems)}" if problems else "四件载荷齐备"))

        for tier in tiers:
            required = {
                "full": ("auradsp-resource-full.zip",),
                "light": ("auradsp-resource-core.zip",
                          "auradsp-addon-headphone-ddc.zip"),
            }.get(tier, ())
            miss = [n for n in required if not (paths.PACKS_DIR / n).is_file()]
            if miss:
                status, detail = "FAIL", f"缺 {', '.join(miss)}"
            elif required:
                status, detail = "OK", f"{len(required)} 件齐备"
            elif tier == "addons":
                # INS-07：addons 实际合并 core/full/全部 addon 包，
                # 预检不得冒充 core 自带；缺底料由打包期 die。
                packs = sorted(paths.PACKS_DIR.glob("auradsp-*.zip")) \
                    if paths.PACKS_DIR.is_dir() else []
                status = "OK" if packs else "FAIL"
                detail = (f"addons：合并 {len(packs)} 个资源包（core/full/addon）"
                          if packs else "addons：资源包目录为空，无包可合并")
            elif tier == "none":
                status, detail = "OK", "none：清空 bundle 自带资源后出包"
            elif tier == "core":
                status, detail = "OK", "core：bundle 自带，无需资源包"
            else:
                status, detail = "FAIL", f"未知资源档位 {tier!r}"
            gates.append(Gate(f"资源包/{tier}", status, detail))

        # AppImage 工具：缓存未命中只是 WARN（首次构建会按 pins 下载）；
        # 钉版表缺失或 appimagetool 的 file 依赖缺失是 FAIL。
        try:
            blocking, notes = appimage.preflight()
            if blocking:
                gates.append(Gate("AppImage 工具", "FAIL", "；".join(blocking)))
            elif notes:
                gates.append(Gate("AppImage 工具", "WARN", "；".join(notes)))
            else:
                gates.append(Gate("AppImage 工具", "OK",
                                  "appimagetool/runtime 已缓存且哈希相符"))
        except SystemExit as exc:
            gates.append(Gate("AppImage 工具", "FAIL", str(exc)[:100]))

        reserved = [m.name for m in paths.LINUX_RESERVED_MANIFESTS if m.is_file()]
        gates.append(Gate(
            "预留清单", "OK" if len(reserved) == len(paths.LINUX_RESERVED_MANIFESTS) else "WARN",
            f"flatpak/snap 清单在位（{len(reserved)}/2，不产出商店包）"
            if reserved else "flatpak/snap 清单缺失"))
        return gates

    # ---- 计划 ----
    def tier_plans(self, tiers: list[str]):
        # Linux 单档：四模式一次全出
        return ((tiers[0], LINUX_MODES),)

    def default_tiers(self) -> tuple[str, ...]:
        return ("full",)

    def normalize_tiers(self, requested: list[str]) -> list[str]:
        unique = list(dict.fromkeys(requested))
        unknown = [t for t in unique if t not in RESOURCE_TIERS]
        if unknown:
            raise die(f"未知资源档位 {', '.join(unknown)}"
                      f"（可选: {', '.join(RESOURCE_TIERS)}）")
        if len(unique) > 1:
            raise die(
                "Linux 一次只能打一个资源档位（产物名不含档位，"
                f"多档会互相覆盖）：收到 {', '.join(unique)}。\n"
                "  要出两档请分两次发布（--resources-tiers 只给一个）。")
        return unique or ["core"]

    def versions_note(self, ver: dict[str, str]) -> str:
        names = LinuxArtifactNames(version=ver["AURADSP_VERSION"],
                                   tag=ver["AURADSP_TAG"])
        return (f"{ver['AURADSP_TAG']}（{names.build('deb')} / "
                f"{names.build('driver')} 等四件）")

    # ---- 执行 ----
    def prepare(self, build: bool, force: bool = False) -> None:
        if not build:
            return
        from . import build as build_mod
        build_mod.build_linux()

    def run_pack(self, tier: str, modes: tuple[str, ...], out_dir: Path,
                 what_if: bool, sign: bool = False,
                 cert_thumbprint: str | None = None,
                 signature_mode: str | None = None,
                 setup_signature_check: str | None = None) -> None:
        # INS-01：与 release_api.PlatformPlan 同签名；Windows 专属
        # 签名参数在 Linux 上显式拒绝，不静默忽略。
        if sign or cert_thumbprint or signature_mode or setup_signature_check:
            raise die("Linux 打包不支持 --sign/--cert-thumbprint/"
                      "--signature-mode/--setup-signature-check"
                      "（Windows Setup 签名专用参数）")
        cmd = [sys.executable, str(PACK_PY),
               "--only", ",".join(modes),
               "--resources", tier,
               "--bundle", str(self.bundle),
               "--out", str(out_dir)]
        if what_if:
            cmd.append("--what-if")
        log(f"打包[{tier}]: {' '.join(cmd[2:])}")
        subprocess.run(cmd, cwd=paths.ROOT, check=True)

    def expected_artifacts(self, tier: str, modes: tuple[str, ...],
                           out_dir: Path, ver: dict[str, str]) -> dict[str, Path]:
        names = LinuxArtifactNames(version=ver["AURADSP_VERSION"],
                                   tag=ver["AURADSP_TAG"])
        return {m: out_dir / names.build(m) for m in modes}

    def collect(self, tier_outputs, ver: dict[str, str]) -> list[DeliveryItem]:
        names = LinuxArtifactNames(version=ver["AURADSP_VERSION"],
                                   tag=ver["AURADSP_TAG"])
        notes = {
            "deb": "正式安装包（apt/dpkg）",
            "driver": "snd-aloop 驱动配置包",
            "appimage": "便携 AppImage（无 FUSE 用 --appimage-extract）",
            "portable": "便携 tar.gz（补充形态）",
        }
        items: list[DeliveryItem] = []
        for tier, outs in tier_outputs.items():
            for mode in LINUX_MODES:
                if mode in outs:
                    items.append(DeliveryItem(outs[mode],
                                              names.delivery(mode), notes[mode]))
        return items

    def post_check(self, files: list[Path], ver: dict[str, str],
                   signature_mode: str | None = None) -> None:
        """INS-14：验内容不只验封装——版本、必需件、配置内容都核对。

        signature_mode 仅 Android 的交付后 fail-closed 验签使用。

        未知文件名（含旧版本名）直接 die，不静默跳过；ver 缺失 die
        而不是 KeyError。错包/旧包穿不过自检才算自检。
        """
        version = (ver or {}).get("AURADSP_VERSION")
        tag = (ver or {}).get("AURADSP_TAG")
        if not version or not tag:
            raise die("post_check 缺版本号（AURADSP_VERSION/AURADSP_TAG），"
                      "无法核对交付件内容")
        names = LinuxArtifactNames(version=version, tag=tag)
        expected = {names.build(m): m for m in LINUX_MODES}
        for p in files:
            mode = expected.get(p.name)
            if mode is None:
                raise die(f"交付自检遇到未知文件（非本轮四件之一）: {p.name}")
            if not p.is_file():
                raise die(f"交付件不存在: {p}")
            if mode in ("deb", "driver"):
                self._check_deb(p, mode, version)
            elif mode == "portable":
                self._check_portable(p)
            else:
                self._check_appimage(p)

    @staticmethod
    def _dpkg_deb(flag: str, p: Path, binary: bool = False):
        r = subprocess.run(["dpkg-deb", flag, str(p)], capture_output=True,
                           text=not binary)
        if r.returncode != 0:
            err = r.stderr if isinstance(r.stderr, str) else \
                r.stderr.decode("utf-8", "replace")
            raise die(f"dpkg-deb {flag} 失败: {p.name}：{err.strip()[-300:]}")
        return r.stdout

    def _check_deb(self, p: Path, mode: str, version: str) -> None:
        log(f"deb 自检: {p.name}")
        info = self._dpkg_deb("--info", p)
        # dpkg-deb --info 字段行带一个前导空格；只认已知键、取首现，
        # 避免 Description 续行里的冒号冒充字段。
        fields = {}
        for line in info.splitlines():
            stripped = line.strip()
            if ": " in stripped:
                k, v = stripped.split(": ", 1)
                if k in ("Package", "Version", "Architecture") \
                        and k not in fields:
                    fields[k] = v.strip()
        want_pkg = "auradsp" if mode == "deb" else "auradsp-driver-loopback"
        want_ver = (f"{version}-1" if mode == "deb"
                    else f"{version}-{DRIVER_REVISION}")
        if fields.get("Package") != want_pkg:
            raise die(f"deb 包名不对: {p.name} 是 "
                      f"{fields.get('Package')!r}，应为 {want_pkg!r}")
        if fields.get("Version") != want_ver:
            raise die(f"deb Version 不对: {p.name} 是 "
                      f"{fields.get('Version')!r}，应为 {want_ver!r}（旧包/错包）")
        contents = self._dpkg_deb("--contents", p)
        entries = set()
        for line in contents.splitlines():
            for tok in line.split():
                if tok.startswith(("./", "/")):
                    entries.add(tok.removeprefix("./").lstrip("/"))
                    break
        if mode == "deb":
            required = {
                "usr/lib/auradsp/auradsp_app",
                "usr/lib/auradsp/lib/auradsp_projectm_bridge.so",
                "usr/lib/auradsp/lib/libprojectM-4.so.4",
            }
        else:
            required = {
                "etc/modules-load.d/auradsp-loopback.conf",
                "etc/modprobe.d/auradsp-loopback.conf",
                "usr/lib/auradsp-driver-loopback/auradsp-loopback-check",
            }
        missing = sorted(required - entries)
        if missing:
            raise die(f"deb 缺必需件: {p.name} 缺 {', '.join(missing)}")
        if mode == "driver":
            # modprobe 配置内容也要验（配置漂移靠清单看不出来）
            raw = self._dpkg_deb("--fsys-tarfile", p, binary=True)
            conf = None
            try:
                with tarfile.open(fileobj=io.BytesIO(raw)) as tf:
                    for member in tf.getmembers():
                        if member.name.removeprefix("./") == \
                                "etc/modprobe.d/auradsp-loopback.conf":
                            fh = tf.extractfile(member)
                            conf = fh.read().decode("utf-8", "replace") \
                                if fh else ""
            except tarfile.TarError as exc:
                raise die(f"driver deb 内容读不出: {p.name}（{exc}）")
            if not conf or "options snd-aloop" not in conf:
                raise die(f"driver deb 的 modprobe 配置不对: {p.name}"
                          "（缺 options snd-aloop）")
            # INS-03（2026-12-28）：卡号固定 index=2 是驱动包规格（03 §6）——
            # App 提示与三语 l10n 都写 `modprobe snd-aloop index=2 enable=1`。
            # 此前只查子串，配置漏了 index 照样放行（这正是漂移四周末被
            # 发现的原因）。按生效行（去注释）里的选项逐项核对。
            opts = aloop_options(conf)
            lack = [o for o in ALOOP_REQUIRED_OPTIONS if o not in opts]
            if lack:
                raise die(f"driver deb 的 modprobe 配置不对: {p.name}"
                          f"（options snd-aloop 缺 {' '.join(lack)}）")

    @staticmethod
    def _check_portable(p: Path) -> None:
        log(f"tar 自检: {p.name}")
        try:
            with tarfile.open(p, "r:gz") as tf:
                entries = {n.removeprefix("./").rstrip("/")
                           for n in tf.getnames()}
        except (tarfile.TarError, OSError, EOFError) as exc:
            raise die(f"便携包读不出: {p.name}（{exc}）")
        required = {
            "AuraDSP-Linux-x64/auradsp",
            "AuraDSP-Linux-x64/auradsp_app",
            "AuraDSP-Linux-x64/lib/auradsp_projectm_bridge.so",
            "AuraDSP-Linux-x64/lib/libprojectM-4.so.4",
        }
        missing = sorted(required - entries)
        if missing:
            raise die(f"便携包缺必需件: {p.name} 缺 {', '.join(missing)}")

    @staticmethod
    def _check_appimage(p: Path) -> None:
        log(f"AppImage 自检: {p.name}")
        if not (p.stat().st_mode & 0o111):
            raise die(f"AppImage 不可执行: {p.name}")
        with p.open("rb") as fh:
            head = fh.read(16)
            if head[:4] != b"\x7fELF":
                raise die(f"AppImage 不是 ELF 可执行文件: {p.name}")
            # type2 AppImage 在 ELF 头偏移 8 处有 AI\x02 标记
            if head[8:11] != b"AI\x02":
                raise die(f"AppImage 缺 type2 标记（AI\\x02）: {p.name}")
            # squashfs 载荷 magic（hsqs）分块扫，带重叠防跨块漏检
            fh.seek(0)
            tail = b""
            found = False
            while True:
                chunk = fh.read(1 << 20)
                if not chunk:
                    break
                if b"hsqs" in tail + chunk:
                    found = True
                    break
                tail = chunk[-3:]
            if not found:
                raise die(f"AppImage 缺 squashfs 载荷（hsqs）: {p.name}")


__all__ = ["LinuxPlan"]
