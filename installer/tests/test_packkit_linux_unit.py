#!/usr/bin/env python3
"""packkit/linux 单测（平台无关，Windows 与 Linux 都能跑）。

与另外两个测试的分工：

- `tests/test_packkit_unit.py`   平台无关内核纯函数
- `windows/tests/test_pack_fixture.py`  Windows CLI 行为契约（真跑四模式）
- 本文件                        Linux 平台层的**纯函数与策略**：命名、档位
                                门禁、ELF 判型、权限规范化、control/changelog
                                正文、钉版表解析、换行规范化

真正的 dpkg-deb / appimagetool 打包不在单测里（需要 Linux），由
`.github/workflows/windows-installer.yml` 的 ubuntu job 端到端跑。

不引入 pytest：本仓测试一律 `python <file>` 直跑。
"""

from __future__ import annotations

import hashlib
import io
import json
import os
import sys
import tarfile
import tempfile
from contextlib import nullcontext
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

_INSTALLER = Path(__file__).resolve().parents[1]
if str(_INSTALLER) not in sys.path:
    sys.path.insert(0, str(_INSTALLER))

from packkit import defaults, naming  # noqa: E402
from packkit.linux import (  # noqa: E402
    appimage, build as pm_build, bundle as bundle_mod, deb, driver_deb,
    modes, perms, portable, textio,
)
from packkit.linux.release_plan import LinuxPlan  # noqa: E402

FAILURES: list[str] = []
SKIPPED: list[str] = []

# Windows 只有「只读」一个位，os.chmod(0o755) 不产生 POSIX 权限；权限位断言
# 只在 POSIX 上跑（CI 的 ubuntu job 会真正覆盖这一段）。
POSIX = os.name == "posix"


def check(name: str, cond: bool, extra: str = "") -> None:
    print(f"  {'PASS' if cond else 'FAIL'} {name} {extra}")
    if not cond:
        FAILURES.append(name)


def check_mode(name: str, path: Path, want: int) -> None:
    """POSIX 权限断言；非 POSIX 记为 SKIP。"""
    if not POSIX:
        print(f"  SKIP {name}（非 POSIX：无 755/644 概念）")
        SKIPPED.append(name)
        return
    got = path.stat().st_mode & 0o777
    print(f"  {'PASS' if got == want else 'FAIL'} {name} 0o{got:o}")
    if got != want:
        FAILURES.append(name)


# ---------------------------------------------------------------------------
# 命名（03 §5 口径）
# ---------------------------------------------------------------------------

def test_naming() -> None:
    print("== Linux 命名 ==")
    n = naming.LinuxArtifactNames(version="0.1.0", tag="v0.1.0")
    check("deb 名", n.build("deb") == "auradsp_0.1.0_amd64.deb",
          f"→ {n.build('deb')}")
    check("driver deb 名（含独立 revision）",
          n.build("driver") == "auradsp-driver-loopback_0.1.0-2_all.deb")
    check("appimage 名",
          n.build("appimage") == "AuraDSP-v0.1.0-x86_64.AppImage")
    check("portable 名",
          n.build("portable") == "AuraDSP-Linux-x64-v0.1.0.tar.gz")
    check("交付名 = 构建名（不改名）",
          all(n.delivery(m) == n.build(m) for m in naming.LINUX_MODES))

    # 产物名不含档位 → 这正是「单档门禁」存在的理由
    check("产物名不含档位后缀",
          "Full" not in n.build("portable") and "Light" not in n.build("portable"))

    try:
        n.build("setup")
        check("未知模式应抛错", False)
    except ValueError:
        check("未知模式应抛错", True)


# ---------------------------------------------------------------------------
# 档位与模式门禁
# ---------------------------------------------------------------------------

def test_modes() -> None:
    print("== 模式与档位门禁 ==")
    check("parse_only 空值=全量", modes.parse_only("") == naming.LINUX_MODES)
    check("parse_only 乱序也按标准顺序",
          modes.parse_only("portable,deb") == ("deb", "portable"))
    try:
        modes.parse_only("deb,rpm")
        check("未知模式应拒绝", False)
    except SystemExit:
        check("未知模式应拒绝", True)

    check("单档通过", modes.resolve_tiers(["light"]) == "light")
    check("重复档位视作一个", modes.resolve_tiers(["full", "full"]) == "full")
    try:
        modes.resolve_tiers(["light", "full"])
        check("多档必须拒绝（否则同名覆盖）", False)
    except SystemExit:
        check("多档必须拒绝（否则同名覆盖）", True)

    plan = LinuxPlan()
    try:
        plan.normalize_tiers(["full", "light"])
        check("编排层同样拒绝多档", False)
    except SystemExit:
        check("编排层同样拒绝多档", True)
    check("默认档位 full", plan.default_tiers() == ("full",))
    check("tier_plans 四模式一次全出",
          plan.tier_plans(["full"]) == (("full", naming.LINUX_MODES),))


# ---------------------------------------------------------------------------
# ELF 判型与权限规范化
# ---------------------------------------------------------------------------

def test_perms() -> None:
    print("== ELF 判型与权限规范化 ==")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        elf = root / "app"
        elf.write_bytes(b"\x7fELF" + b"\x02\x01\x01" + b"\x00" * 60)
        txt = root / "readme.txt"
        txt.write_text("hello\n", encoding="utf-8")
        empty = root / "empty"
        empty.write_bytes(b"")
        sub = root / "sub"
        sub.mkdir()
        inner = sub / "lib.so"
        inner.write_bytes(b"\x7fELF" + b"\x00" * 32)
        link = root / "link"
        link.symlink_to("app")

        check("ELF magic 命中", perms.is_elf(elf))
        check("文本不误判为 ELF", not perms.is_elf(txt))
        check("空文件不误判", not perms.is_elf(empty))

        # 先打乱权限，验证规范化能纠回
        for p in (elf, txt, empty, inner):
            os.chmod(p, 0o600)
        os.chmod(sub, 0o700)

        stats = perms.normalize_tree(root)
        check_mode("目录 755", sub, 0o755)
        check_mode("ELF 755", elf, 0o755)
        check_mode("文本 644", txt, 0o644)
        check_mode("空文件 644", empty, 0o644)
        check_mode("嵌套 ELF 755", inner, 0o755)
        check("符号链接保持原样", link.is_symlink())
        check("统计含 ELF 2 个", stats["elf"] == 2, f"→ {stats}")
        check("统计计入链接", stats["symlinks"] == 1, f"→ {stats}")

        # 这条是收编的核心收益：不依赖 file 命令也能正确判型
        perms.make_executable(txt)
        check_mode("显式可执行位可恢复", txt, 0o755)


# ---------------------------------------------------------------------------
# control / changelog 正文
# ---------------------------------------------------------------------------

def test_deb_meta() -> None:
    print("== deb 元数据正文 ==")
    ctl = deb.control_text("0.1.0", 12345)
    check("包名", "Package: auradsp\n" in ctl)
    check("版本带 -1 修订号", "Version: 0.1.0-1\n" in ctl)
    check("架构 amd64", "Architecture: amd64\n" in ctl)
    check("Installed-Size 用传入值", "Installed-Size: 12345\n" in ctl)
    check("t64 双写依赖", "libgtk-3-0t64 | libgtk-3-0" in ctl)
    check("Recommends 驱动包", "auradsp-driver-loopback" in ctl)
    check("Description 续行以空格缩进",
          "\n AuraDSP takes over the system audio path" in ctl)
    check("control 以换行结尾", ctl.endswith("\n"))
    check("control 不含 CR", "\r" not in ctl)

    log = deb.changelog_text("0.1.0", "Thu, 20 Nov 2026 14:00:00 +0800")
    check("changelog 首行格式",
          log.startswith("auradsp (0.1.0-1) stable; urgency=medium\n"))
    check("changelog 含签名行",
          " -- AuraDSP Project <3119317786@qq.com>  Thu, 20 Nov 2026" in log)

    dlog = driver_deb.changelog_text("0.1.0", "Thu, 20 Nov 2026 14:00:00 +0800")
    check("驱动包 changelog 带独立 revision（0.1.0-2）",
          dlog.startswith("auradsp-driver-loopback (0.1.0-2) stable;"))
    check("驱动包 package_version = {version}-{DRIVER_REVISION}",
          driver_deb.package_version("0.1.0") == "0.1.0-2"
          and naming.DRIVER_REVISION == 2)
    dctl = driver_deb.CONTROL.format(version=driver_deb.package_version("0.1.0"))
    check("驱动包 control Version 带 revision",
          "Version: 0.1.0-2\n" in dctl)

    check("postinst 只在 configure 跑",
          '"$1" = "configure"' in deb.POSTINST)
    check("postrm 处理 remove/purge",
          '"remove"' in deb.POSTRM and '"purge"' in deb.POSTRM)
    check("驱动 postinst 尽力加载 snd-aloop",
          "modprobe snd-aloop" in driver_deb.POSTINST)
    # INS-03（2026-12-28）：卡号固定 index=2 是驱动包规格（03 §6 / driver
    # README，2026-11-02 裁定）——此前配置只有 enable=1，与 App 提示和三语
    # l10n 的 `modprobe snd-aloop index=2 enable=1` 不是同一张卡。
    check("INS-03 驱动 modprobe 配置固定 index=2 且单卡",
          "options snd-aloop index=2 enable=1" in driver_deb.MODPROBE_CONF)
    check("INS-03 自检脚本含卡号自检",
          "expected 2" in driver_deb.CHECK_SCRIPT)


# ---------------------------------------------------------------------------
# 工具钉版表
# ---------------------------------------------------------------------------

def test_tools_pins() -> None:
    print("== AppImage 钉版表 ==")
    pins = appimage.read_pins()
    check("解析出 appimagetool", "appimagetool" in pins)
    check("解析出 type2-runtime", "type2-runtime" in pins)
    check("哈希为 64 位小写",
          all(len(t.sha256) == 64 and t.sha256 == t.sha256.lower()
              for t in pins.values()))
    check("URL 为 https",
          all(t.url.startswith("https://") for t in pins.values()))

    with tempfile.TemporaryDirectory() as tmp:
        bad = Path(tmp) / "bad.pins"
        bad.write_text("onlythree columns\n", encoding="utf-8")
        try:
            appimage.read_pins(bad)
            check("坏行应报错", False)
        except SystemExit:
            check("坏行应报错", True)

        short = Path(tmp) / "short.pins"
        short.write_text("tool 1.0 deadbeef https://x/y\n", encoding="utf-8")
        try:
            appimage.read_pins(short)
            check("SHA256 长度不足应报错", False)
        except SystemExit:
            check("SHA256 长度不足应报错", True)

    blocking, notes = appimage.preflight()
    check("preflight 返回两段结构", isinstance(blocking, list) and isinstance(notes, list))


# ---------------------------------------------------------------------------
# 换行规范化（真实踩坑）
# ---------------------------------------------------------------------------

def test_textio() -> None:
    print("== 文本换行规范化 ==")
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / "a.desktop"
        src.write_bytes(b"[Desktop Entry]\r\nName=AuraDSP\r\n")
        check("读入即 LF", "\r" not in textio.read_text_lf(src))

        dest = Path(tmp) / "b.desktop"
        textio.copy_text_lf(src, dest)
        raw = dest.read_bytes()
        check("输出无 CR", b"\r" not in raw, f"→ {raw!r}")
        check("输出内容保留", b"Name=AuraDSP" in raw)

        bom = Path(tmp) / "bom.desktop"
        bom.write_bytes(b"\xef\xbb\xbf[Desktop Entry]\n")
        check("去 BOM", textio.read_text_lf(bom).startswith("[Desktop Entry]"))


def test_release_plan_contract() -> None:
    """INS-01/07/08：release.py 调用形状、档位取值、架构门。"""
    print("== release_plan 契约 (INS-01/07/08) ==")
    from unittest import mock
    plan = LinuxPlan(bundle=Path("/nonexistent-bundle"))
    # INS-01：release.py 无条件转发 signature_mode/setup_signature_check
    with mock.patch("packkit.linux.release_plan.subprocess.run") as run:
        try:
            plan.run_pack("core", ("deb",), Path("/tmp/out"), what_if=True,
                          sign=False, cert_thumbprint=None,
                          signature_mode=None, setup_signature_check=None)
            check("INS-01 run_pack 接受编排转发参数", run.called)
        except TypeError as exc:
            check("INS-01 run_pack 接受编排转发参数", False, str(exc))
    for kw in ({"signature_mode": "production"},
               {"setup_signature_check": "verify"}):
        try:
            plan.run_pack("core", ("deb",), Path("/tmp/out"), what_if=True, **kw)
            check(f"INS-01 非空 {list(kw)[0]} 必须拒绝", False)
        except SystemExit:
            check(f"INS-01 非空 {list(kw)[0]} 必须拒绝", True)
        except TypeError:
            check(f"INS-01 非空 {list(kw)[0]} 必须拒绝", False, "TypeError")
    # INS-07：未知档位在 normalize 即拒绝；addons/none 预检文案不说谎
    try:
        plan.normalize_tiers(["bogus"])
        check("INS-07 未知档位拒绝", False)
    except SystemExit:
        check("INS-07 未知档位拒绝", True)
    gates = {g.name: g for g in plan.preflight(["addons"])}
    g = gates.get("资源包/addons")
    check("INS-07 addons 预检不称 core 自带",
          g is not None and "core：bundle 自带" not in g.detail,
          g.detail if g else "缺 gate")
    gates = {g.name: g for g in plan.preflight(["none"])}
    g = gates.get("资源包/none")
    check("INS-07 none 预检明示清空资源",
          g is not None and "core：bundle 自带" not in g.detail,
          g.detail if g else "缺 gate")
    # INS-08：非 x86_64 架构预检 FAIL（同时伪装 Linux 宿主，
    # 否则 Windows 上先被宿主门短路、走不到架构门）
    with mock.patch("packkit.linux.release_plan.platform.machine",
                    return_value="aarch64"), \
            mock.patch("packkit.linux.release_plan.sys.platform", "linux"):
        gates = plan.preflight(["core"])
    check("INS-08 aarch64 平台门 FAIL",
          any(g.status == "FAIL" and "aarch64" in g.detail for g in gates),
          "; ".join(f"{g.name}={g.status}:{g.detail}" for g in gates[:2]))


def _make_bundle(root: Path) -> Path:
    """最小完整 bundle（必需件齐备，projectM 核心为相对 soname 链接）。"""
    b = root / "bundle"
    (b / "lib").mkdir(parents=True)
    app = b / "auradsp_app"
    app.write_bytes(b"\x7fELF" + b"\x00" * 60)
    os.chmod(app, 0o755)
    for rel in ("lib/libauradsp_engine.so", "lib/plugin_host_x64",
                "lib/plugin_host_x86", "lib/auradsp_projectm_bridge.so",
                "lib/libprojectM-4.so.4.2.0"):
        (b / rel).write_bytes(b"\x7fELF" + b"\x00" * 32)
    (b / "lib/libprojectM-4.so.4").symlink_to("libprojectM-4.so.4.2.0")
    return b


def _expect_die(name: str, fn) -> None:
    try:
        fn()
        check(name, False, "未 die")
    except SystemExit:
        check(name, True)
    except Exception as exc:  # noqa: BLE001 - 要区分 die 与裸异常
        check(name, False, f"裸异常 {type(exc).__name__}: {exc}")


def test_ins09_bundle_links() -> None:
    print("== INS-09 bundle 逃逸链接 ==")
    if not POSIX:
        # symlink/可执行位语义属 POSIX；Windows 上建链需特权且
        # exec 位不存在，整组跳过（CI ubuntu job 全跑）。
        print("  SKIP INS-09 整组（非 POSIX）")
        SKIPPED.append("INS-09 bundle 逃逸链接")
        return
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        b = _make_bundle(root)
        try:
            bundle_mod.check_bundle(b)
            check("INS-09 相对内部 soname 链接放行", True)
        except SystemExit as exc:
            check("INS-09 相对内部 soname 链接放行", False, str(exc))
        # 绝对链接（哪怕指向 bundle 内）也拒：进包即泄漏构建机路径
        (b / "lib/abs.so").symlink_to(str(b / "lib/libauradsp_engine.so"))
        _expect_die("INS-09 绝对链接拒绝", lambda: bundle_mod.check_bundle(b))
        (b / "lib/abs.so").unlink()
        # 相对逃逸链接
        outside = root / "outside.so"
        outside.write_bytes(b"x")
        (b / "lib/esc.so").symlink_to("../../outside.so")
        _expect_die("INS-09 相对逃逸链接拒绝",
                    lambda: bundle_mod.check_bundle(b))
        (b / "lib/esc.so").unlink()
        # 必需件本身是逃逸链接：is_file 跟随放行也要拒
        (b / "lib/libprojectM-4.so.4").unlink()
        (b / "lib/libprojectM-4.so.4").symlink_to(str(outside))
        _expect_die("INS-09 必需件为逃逸链接拒绝",
                    lambda: bundle_mod.check_bundle(b))
        # 目录链接逃逸同样拒
        (b / "lib/libprojectM-4.so.4").unlink()
        (b / "lib/libprojectM-4.so.4").symlink_to("libprojectM-4.so.4.2.0")
        (b / "data-link").symlink_to(str(root))
        _expect_die("INS-09 目录逃逸链接拒绝",
                    lambda: bundle_mod.check_bundle(b))


def test_ins13_appimage_tools() -> None:
    print("== INS-13 AppImage 工具钉版/下载 ==")
    from unittest import mock
    sha = "a" * 64
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        dup = root / "dup.pins"
        dup.write_text(f"t 1 {sha} https://x/t\nt 2 {sha} https://x/t2\n",
                       encoding="utf-8")
        _expect_die("INS-13 read_pins 重名拒绝",
                    lambda: appimage.read_pins(dup))
        nonhex = root / "nonhex.pins"
        nonhex.write_text(f"t 1 {'z' * 64} https://x/t\n", encoding="utf-8")
        _expect_die("INS-13 read_pins 非 hex sha 拒绝",
                    lambda: appimage.read_pins(nonhex))
        http = root / "http.pins"
        http.write_text(f"t 1 {sha} http://x/t\n", encoding="utf-8")
        _expect_die("INS-13 read_pins 非 https 拒绝",
                    lambda: appimage.read_pins(http))
        upper = root / "upper.pins"
        upper.write_text(f"t 1 {'A' * 64} https://x/t\n", encoding="utf-8")
        check("INS-13 大写 hex 归一小写",
              appimage.read_pins(upper)["t"].sha256 == sha)

        # 下载临时名唯一（并发不互截）
        dest = root / "tool.bin"
        p1, p2 = appimage._part_path(dest), appimage._part_path(dest)
        check("INS-13 _part_path 唯一且同目录 .part",
              p1 != p2 and p1.parent == root and p1.name.endswith(".part"))

        # 缓存哈希不符：删后重新下载一次并成功（与预检文案一致）
        good = b"good-tool"
        tool = appimage.PinnedTool(
            "t", "1", hashlib.sha256(good).hexdigest(), "https://x/tool.bin")
        cache = root / "cache"
        cache.mkdir()
        (cache / "tool.bin").write_bytes(b"corrupt")
        calls = []

        def fake_download(url, d):
            calls.append(url)
            d.write_bytes(good)

        with mock.patch.object(appimage, "_download", fake_download):
            got = appimage.fetch_pinned(tool, cache)
        check("INS-13 坏缓存重新下载后成功",
              got.read_bytes() == good and len(calls) == 1)
        # 刚下载就哈希不符：不再循环下载，直接 die
        (cache / "tool.bin").unlink()
        calls.clear()

        def bad_download(url, d):
            calls.append(url)
            d.write_bytes(b"still-bad")

        with mock.patch.object(appimage, "_download", bad_download):
            _expect_die("INS-13 新下载哈希不符 die",
                        lambda: appimage.fetch_pinned(tool, cache))
        check("INS-13 新下载只下一次", len(calls) == 1)


def test_ins14_post_check() -> None:
    print("== INS-14 post_check 内容校验 ==")
    from unittest import mock
    plan = LinuxPlan()
    ver = {"AURADSP_VERSION": "0.1.0", "AURADSP_TAG": "v0.1.0"}
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        # ver 空：die 而非 KeyError
        _expect_die("INS-14 ver 空 die 非 KeyError",
                    lambda: plan.post_check([], {}))
        # 未知后缀不静默跳过
        mystery = root / "mystery.zip"
        mystery.write_bytes(b"PK")
        _expect_die("INS-14 未知文件类型 die",
                    lambda: plan.post_check([mystery], ver))
        # 旧版本文件名的 deb 拒
        old = root / "auradsp_0.0.9_amd64.deb"
        old.write_bytes(b"!<arch>\n")
        _expect_die("INS-14 旧版本名 deb die",
                    lambda: plan.post_check([old], ver))

        def fake_dpkg(info: str, contents: str, conf: bytes = b""):
            def run(cmd, **kw):
                if "--info" in cmd:
                    out = info
                elif "--contents" in cmd:
                    out = contents
                elif "--fsys-tarfile" in cmd:
                    buf = io.BytesIO()
                    with tarfile.open(fileobj=buf, mode="w") as tf:
                        data = conf
                        ti = tarfile.TarInfo(
                            "./etc/modprobe.d/auradsp-loopback.conf")
                        ti.size = len(data)
                        tf.addfile(ti, io.BytesIO(data))
                    return mock.Mock(returncode=0, stdout=buf.getvalue(),
                                     stderr=b"")
                else:
                    raise AssertionError(cmd)
                return mock.Mock(returncode=0, stdout=out, stderr="")
            return run

        deb_path = root / "auradsp_0.1.0_amd64.deb"
        deb_path.write_bytes(b"!<arch>\n")
        good_contents = "\n".join(
            f"-rwxr-xr-x root/root 1 2026-01-01 00:00 {p}" for p in (
                "./usr/lib/auradsp/auradsp_app",
                "./usr/lib/auradsp/lib/auradsp_projectm_bridge.so",
                "./usr/lib/auradsp/lib/libprojectM-4.so.4"))
        # 真实 dpkg-deb --info 字段行带前导空格
        info = " Package: auradsp\n Version: 0.1.0-1\n Architecture: amd64\n"
        with mock.patch("packkit.linux.release_plan.subprocess.run",
                        fake_dpkg(info, good_contents)):
            try:
                plan.post_check([deb_path], ver)
                check("INS-14 deb 版本+projectM 件齐备放行", True)
            except SystemExit as exc:
                check("INS-14 deb 版本+projectM 件齐备放行", False, str(exc))
        bad_info = info.replace("0.1.0-1", "0.0.9-1")
        with mock.patch("packkit.linux.release_plan.subprocess.run",
                        fake_dpkg(bad_info, good_contents)):
            _expect_die("INS-14 deb Version 不符 die",
                        lambda: plan.post_check([deb_path], ver))
        no_bridge = good_contents.replace(
            "auradsp_projectm_bridge.so", "other.so")
        with mock.patch("packkit.linux.release_plan.subprocess.run",
                        fake_dpkg(info, no_bridge)):
            _expect_die("INS-14 deb 缺 projectM 桥 die",
                        lambda: plan.post_check([deb_path], ver))

        # driver deb：modprobe 配置内容也要验
        drv = root / "auradsp-driver-loopback_0.1.0-2_all.deb"
        drv.write_bytes(b"!<arch>\n")
        drv_info = (" Package: auradsp-driver-loopback\n Version: 0.1.0-2\n"
                    " Architecture: all\n")
        drv_contents = "\n".join(
            f"-rw-r--r-- root/root 1 2026-01-01 00:00 {p}" for p in (
                "./etc/modules-load.d/auradsp-loopback.conf",
                "./etc/modprobe.d/auradsp-loopback.conf",
                "./usr/lib/auradsp-driver-loopback/auradsp-loopback-check"))
        # INS-03：放行样本用产品里的真实配置——发布自检必须接受
        # driver_deb 自己生成的内容，两边才不会各说各话。
        with mock.patch("packkit.linux.release_plan.subprocess.run",
                        fake_dpkg(drv_info, drv_contents,
                                  driver_deb.MODPROBE_CONF.encode("utf-8"))):
            try:
                plan.post_check([drv], ver)
                check("INS-14 driver deb 内容齐备放行", True)
            except SystemExit as exc:
                check("INS-14 driver deb 内容齐备放行", False, str(exc))
        # INS-03：漏 index 的配置（漂移四周末被发现的那个形态）必须被拒。
        with mock.patch("packkit.linux.release_plan.subprocess.run",
                        fake_dpkg(drv_info, drv_contents,
                                  b"options snd-aloop enable=1\n")):
            _expect_die("INS-14 driver modprobe 缺 index=2 die",
                        lambda: plan.post_check([drv], ver))
        # 注释掉的 options 不算生效配置。
        with mock.patch("packkit.linux.release_plan.subprocess.run",
                        fake_dpkg(drv_info, drv_contents,
                                  b"# options snd-aloop index=2 enable=1\n")):
            _expect_die("INS-14 driver modprobe 只有注释 die",
                        lambda: plan.post_check([drv], ver))
        with mock.patch("packkit.linux.release_plan.subprocess.run",
                        fake_dpkg(drv_info, drv_contents, b"# empty\n")):
            _expect_die("INS-14 driver modprobe 内容不对 die",
                        lambda: plan.post_check([drv], ver))

        # portable tar：必需件集合
        def make_tar(path: Path, names: list[str]) -> None:
            with tarfile.open(path, "w:gz") as tf:
                for n in names:
                    data = b"x"
                    ti = tarfile.TarInfo(n)
                    ti.size = len(data)
                    tf.addfile(ti, io.BytesIO(data))

        tar_path = root / "AuraDSP-Linux-x64-v0.1.0.tar.gz"
        make_tar(tar_path, ["AuraDSP-Linux-x64/auradsp",
                            "AuraDSP-Linux-x64/auradsp_app",
                            "AuraDSP-Linux-x64/lib/auradsp_projectm_bridge.so",
                            "AuraDSP-Linux-x64/lib/libprojectM-4.so.4"])
        try:
            plan.post_check([tar_path], ver)
            check("INS-14 portable 内容齐备放行", True)
        except SystemExit as exc:
            check("INS-14 portable 内容齐备放行", False, str(exc))
        make_tar(tar_path, ["AuraDSP-Linux-x64/auradsp_app"])
        _expect_die("INS-14 portable 缺 projectM 件 die",
                    lambda: plan.post_check([tar_path], ver))

        # AppImage：ELF + type2 标记 + squashfs magic
        img = root / "AuraDSP-v0.1.0-x86_64.AppImage"
        img.write_bytes(b"\x7fELF\x02\x01\x01\x00AI\x02" + b"\x00" * 64
                        + b"hsqs" + b"\x00" * 64)
        os.chmod(img, 0o755)
        if POSIX:
            try:
                plan.post_check([img], ver)
                check("INS-14 AppImage 结构齐备放行", True)
            except SystemExit as exc:
                check("INS-14 AppImage 结构齐备放行", False, str(exc))
            img.write_bytes(b"\x7fELF" + b"\x00" * 128)
            os.chmod(img, 0o755)
            _expect_die("INS-14 假 AppImage（仅 ELF）die",
                        lambda: plan.post_check([img], ver))
        else:
            # AppImage 可执行位检查属 POSIX 语义，非 POSIX 跳过。
            print("  SKIP INS-14 AppImage 两例（非 POSIX）")
            SKIPPED.append("INS-14 AppImage")


def test_ins15_atomic_outputs() -> None:
    print("== INS-15 产物原子落位 ==")
    from unittest import mock
    import subprocess as sp
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        b = _make_bundle(root)
        out = root / "out"
        out.mkdir()

        real_run = sp.run  # patch 的是全局 subprocess.run，先存原函数

        def dispatch(fail_cmd: str, seen: list):
            def run(cmd, **kw):
                seen.append(list(cmd))
                if cmd[0] == fail_cmd:
                    # 工具把半成品写进它拿到的输出路径后失败
                    Path(cmd[-1] if fail_cmd == "dpkg-deb"
                         else cmd[2]).write_bytes(b"PARTIAL")
                    return mock.Mock(returncode=1, stdout="",
                                     stderr="boom")
                return real_run(cmd, **kw)
            return run

        # deb 失败不毁旧包
        final = out / "auradsp_0.1.0_amd64.deb"
        final.write_bytes(b"GOOD-OLD")
        seen: list = []
        with mock.patch.object(deb.subprocess, "run",
                               dispatch("dpkg-deb", seen)):
            _expect_die("INS-15 deb 构建失败 die",
                        lambda: deb.build(b, "0.1.0", out))
        check("INS-15 deb 失败旧包完好", final.read_bytes() == b"GOOD-OLD")
        check("INS-15 deb 输出先写临时名",
              all(str(final) != c[-1] for c in seen if c[0] == "dpkg-deb"))
        check("INS-15 deb 无临时残留",
              not [p for p in out.iterdir() if p != final])

        # driver deb 失败不毁旧包
        dfinal = out / "auradsp-driver-loopback_0.1.0-2_all.deb"
        dfinal.write_bytes(b"GOOD-OLD")
        seen = []
        with mock.patch.object(driver_deb.subprocess, "run",
                               dispatch("dpkg-deb", seen)):
            _expect_die("INS-15 driver 构建失败 die",
                        lambda: driver_deb.build("0.1.0", out))
        check("INS-15 driver 失败旧包完好",
              dfinal.read_bytes() == b"GOOD-OLD")

        # portable 失败不毁旧包（tar --help 探针放行真跑）
        pfinal = out / "AuraDSP-Linux-x64-v0.1.0.tar.gz"
        pfinal.write_bytes(b"GOOD-OLD")

        def tar_run(cmd, **kw):
            if "--help" in cmd:
                return real_run(cmd, **kw)
            Path(cmd[2]).write_bytes(b"PARTIAL")
            return mock.Mock(returncode=1, stdout="", stderr="boom")

        with mock.patch.object(portable.subprocess, "run", tar_run):
            _expect_die("INS-15 portable 构建失败 die",
                        lambda: portable.build(b, "0.1.0", out))
        check("INS-15 portable 失败旧包完好",
              pfinal.read_bytes() == b"GOOD-OLD")
        check("INS-15 portable 无临时残留",
              sorted(p.name for p in out.iterdir()) ==
              sorted([final.name, dfinal.name, pfinal.name]))

        # 成功路径：真 tar 落到最终名
        got = portable.build(b, "0.1.0", out)
        check("INS-15 portable 成功原子落位",
              got == pfinal and pfinal.read_bytes()[:2] == b"\x1f\x8b")


def test_ins12_defaults() -> None:
    print("== INS-12 默认层标记/新鲜度 ==")
    from unittest import mock
    import subprocess as sp
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        app_dir = root / "app"
        app_dir.mkdir()
        work = root / "staging"
        (work / "defaults").mkdir(parents=True)
        (work / "defaults/manifest.json").write_text(
            json.dumps({"version": "0.0.1", "files": []}), encoding="utf-8")
        (work / "defaults/config.default.json").write_text("{}", "utf-8")

        def no_emit(cmd, **kw):
            return mock.Mock(returncode=0)

        with mock.patch.object(defaults, "APP_DIR", app_dir), \
                mock.patch.object(defaults.shutil, "which",
                                  return_value="/usr/bin/flutter"), \
                mock.patch.object(defaults.subprocess, "run", no_emit):
            ok = defaults.apply_defaults(work, what_if=False, strict=False)
        check("INS-12 陈旧 manifest 不冒充成功", ok is False)
        check("INS-12 失败后不留陈旧 defaults",
              not (work / "defaults/manifest.json").exists())
        check("INS-12 标记文件已清理",
              not (app_dir / ".auradsp_emit_defaults").exists())

        seen_env = {}

        def emit(cmd, **kw):
            seen_env.update(kw.get("env") or {})
            target = Path(seen_env["AURADSP_EMIT_DEFAULTS"])
            target.mkdir(parents=True, exist_ok=True)
            (target / "manifest.json").write_text(
                json.dumps({"version": "0.1.0", "files": ["config.default.json"]}),
                encoding="utf-8")
            (target / "config.default.json").write_text("{}", "utf-8")
            check("INS-12 生成期标记指向本轮目标",
                  (app_dir / ".auradsp_emit_defaults").read_text(
                      encoding="utf-8") == str(target))
            return mock.Mock(returncode=0)

        with mock.patch.object(defaults, "APP_DIR", app_dir), \
                mock.patch.object(defaults.shutil, "which",
                                  return_value="/usr/bin/flutter"), \
                mock.patch.object(defaults.subprocess, "run", emit):
            ok = defaults.apply_defaults(work, what_if=False, strict=False)
        check("INS-12 本轮生成成功", ok is True)
        check("INS-12 环境通道同传目标",
              seen_env.get("AURADSP_EMIT_DEFAULTS") ==
              str((work / "defaults").resolve()))

        def hang(cmd, **kw):
            raise sp.TimeoutExpired(cmd, kw.get("timeout"))

        with mock.patch.object(defaults, "APP_DIR", app_dir), \
                mock.patch.object(defaults.shutil, "which",
                                  return_value="/usr/bin/flutter"), \
                mock.patch.object(defaults.subprocess, "run", hang):
            ok = defaults.apply_defaults(work, what_if=False, strict=False)
        check("INS-12 生成超时不无限等待", ok is False)

        # 标记锁：已被占时第二方限时等待后放弃，不踩踏
        with mock.patch.object(defaults, "APP_DIR", app_dir):
            with defaults._marker_lock(timeout_s=1):
                try:
                    with defaults._marker_lock(timeout_s=0.2):
                        check("INS-12 标记锁互斥", False, "第二方拿到锁")
                except TimeoutError:
                    check("INS-12 标记锁互斥", True)


def test_ins10_projectm_stamp() -> None:
    print("== INS-10 projectM SDK 印章 ==")
    from unittest import mock
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        src = root / "vendor"
        (src / "src").mkdir(parents=True)
        (src / "CMakeLists.txt").write_text("v1\n", encoding="utf-8")
        (src / "src/a.cpp").write_text("int a;\n", encoding="utf-8")
        install = root / "install"
        (install / "lib").mkdir(parents=True)
        (install / "include/projectM-4").mkdir(parents=True)
        (install / "include/projectM-4/core.h").write_text("", "utf-8")
        (install / "lib/libprojectM-4.so.4.2.0").write_bytes(b"so")
        (install / "lib/libprojectM-4.so.4").symlink_to(
            "libprojectM-4.so.4.2.0")
        (install / "lib/libprojectM-4.so").symlink_to("libprojectM-4.so.4")

        check("INS-10 无印章需重编",
              pm_build._sdk_rebuild_reason(install, src) is not None)
        pm_build._write_sdk_stamp(install, src)
        check("INS-10 印章相符免重编",
              pm_build._sdk_rebuild_reason(install, src) is None)
        (src / "src/a.cpp").write_text("int a; // vendor 更新\n",
                                       encoding="utf-8")
        check("INS-10 vendor 变更触发重编",
              pm_build._sdk_rebuild_reason(install, src) is not None)
        pm_build._write_sdk_stamp(install, src)
        (install / "lib/libprojectM-4.so.4").unlink()
        check("INS-10 soname 链接缺失触发重编",
              pm_build._sdk_rebuild_reason(install, src) is not None)

        # _build_projectm：印章不符时先重编 SDK 再编桥；相符时不重编
        (install / "lib/libprojectM-4.so.4").symlink_to(
            "libprojectM-4.so.4.2.0")
        fake_root = root / "repo"
        (fake_root / "vendor/libprojectm").mkdir(parents=True)
        # vendor 源码指到上面 src（符号链接目录）
        (fake_root / "vendor/libprojectm/source").symlink_to(
            src, target_is_directory=True)
        bridge_so = root / "bridge.so"
        bridge_so.write_bytes(b"so")
        rebuilt = []
        with mock.patch.object(pm_build, "ROOT", fake_root), \
                mock.patch.object(pm_build, "PM_SDK_INSTALL", install), \
                mock.patch.object(pm_build, "PM_BRIDGE_SO", bridge_so), \
                mock.patch.object(pm_build, "_run", lambda *a: None), \
                mock.patch.object(
                    pm_build, "_build_pm_sdk",
                    lambda: (rebuilt.append(1),
                             pm_build._write_sdk_stamp(install, src))):
            pm_build._build_projectm(external_sdk=False)
            check("INS-10 印章相符不重编 SDK", rebuilt == [])
            (src / "CMakeLists.txt").write_text("v2\n", encoding="utf-8")
            pm_build._build_projectm(external_sdk=False)
            check("INS-10 vendor 更新后重编 SDK", rebuilt == [1])


def test_linux_pack_cli_config() -> None:
    print("== Linux pack CLI --config ==")
    from packkit.linux import cli as lcli
    args = lcli.parse_args(["--build", "--config", "debug",
                            "--no-progress-ui"])
    check("--config 归一 Debug", args.build and args.config == "Debug")
    check("--no-progress-ui 解析", args.no_progress_ui)
    args = lcli.parse_args([])
    check("默认 config Release", args.config == "Release")
    with tempfile.TemporaryDirectory() as td:
        with mock.patch.object(lcli, "resolve_version",
                               return_value={"AURADSP_VERSION": "0.1.0",
                                             "AURADSP_TAG": "v0.1.0"}), \
                mock.patch.object(lcli.modes, "parse_only", return_value=[]), \
                mock.patch.object(lcli.build_mod, "build_linux_config") as blc, \
                mock.patch.object(lcli.bundle_mod, "staged_bundle",
                                  return_value=nullcontext(Path(td))) as sb, \
                mock.patch.object(lcli, "refresh_dist_manifest"), \
                mock.patch.object(lcli.modes, "run",
                                  return_value=SimpleNamespace(artifacts={})), \
                mock.patch.object(lcli, "_check_reserved"):
            rc = lcli.main(["--build", "--config", "Debug",
                            "--no-progress-ui"])
    check("--config 透传到 build_linux_config",
          rc == 0 and blc.call_args.args == ("Debug",),
          str(blc.call_args))
    check("Debug 默认选 debug bundle",
          rc == 0 and sb.call_args.args[0] == lcli.LINUX_BUNDLE_DEBUG,
          str(sb.call_args))
    with tempfile.TemporaryDirectory() as td:
        with mock.patch.object(lcli, "resolve_version",
                               return_value={"AURADSP_VERSION": "0.1.0",
                                             "AURADSP_TAG": "v0.1.0"}), \
                mock.patch.object(lcli.modes, "parse_only", return_value=[]), \
                mock.patch.object(lcli.bundle_mod, "staged_bundle",
                                  return_value=nullcontext(Path(td))) as sb, \
                mock.patch.object(lcli, "refresh_dist_manifest"), \
                mock.patch.object(lcli.modes, "run",
                                  return_value=SimpleNamespace(artifacts={})), \
                mock.patch.object(lcli, "_check_reserved"):
            rc = lcli.main(["--config", "Debug", "--bundle", td,
                            "--no-progress-ui"])
    check("显式 --bundle 覆盖 config 默认",
          rc == 0 and sb.call_args.args[0] == Path(td),
          str(sb.call_args))


def test_ins03_check_script() -> None:
    """INS-03：自检脚本的卡号自检（合成 /proc/asound 经 $AURA_PROC_ASOUND 喂入）。

    只在 POSIX + bash 上实跑（CI 的 ubuntu job 覆盖）；其余平台记 SKIP。
    断言只看卡号行——模块在位 / aplay 两项取决于宿主环境，不在这里判。
    """
    print("== INS-03 驱动自检脚本卡号自检 ==")
    import shutil
    import subprocess as sp
    if not POSIX or shutil.which("bash") is None:
        print("  SKIP INS-03 自检脚本实跑（需 POSIX + bash）")
        SKIPPED.append("INS-03 auradsp-loopback-check 实跑")
        return
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        script = root / "auradsp-loopback-check"
        script.write_bytes(driver_deb.CHECK_SCRIPT.encode("utf-8"))
        syntax = sp.run(["bash", "-n", str(script)], capture_output=True,
                        text=True, encoding="utf-8", errors="replace")
        check("INS-03 自检脚本语法合法", syntax.returncode == 0,
              syntax.stderr.strip()[-200:])

        seq = [0]

        def run(cards: dict) -> str:
            """cards: {卡号: 卡 id}，另建 Loopback 目录项模拟 /proc/asound/Loopback。"""
            seq[0] += 1
            asound = root / f"asound{seq[0]}"
            asound.mkdir()
            for idx, cid in cards.items():
                (asound / f"card{idx}").mkdir()
                (asound / f"card{idx}" / "id").write_text(cid + "\n",
                                                         encoding="utf-8")
            if "Loopback" in cards.values():
                (asound / "Loopback").mkdir()
            env = dict(os.environ, AURA_PROC_ASOUND=str(asound))
            r = sp.run(["bash", str(script)], env=env, capture_output=True,
                       text=True, encoding="utf-8", errors="replace")
            return r.stdout + r.stderr

        out = run({"0": "HDA", "2": "Loopback"})
        check("INS-03 卡号为 2 → OK", "OK   Loopback card is at index 2" in out,
              out)
        check("INS-03 卡号为 2 时无卡号 MISS 行",
              "MISS Loopback card is at index" not in out, out)
        out = run({"0": "Loopback"})
        check("INS-03 卡号漂移到 0 → MISS 并报出实际卡号",
              "MISS Loopback card is at index 0, expected 2" in out, out)
        out = run({"0": "HDA", "12": "Loopback"})
        check("INS-03 两位数卡号也认得出",
              "MISS Loopback card is at index 12, expected 2" in out, out)
        out = run({"0": "HDA"})
        check("INS-03 没有 Loopback 卡时不冒出卡号行",
              "Loopback card is at index" not in out, out)


def test_ins03_version_and_glibc() -> None:
    print("== INS-03 驱动包 revision 与 glibc 基线 ==")
    from packkit.linux import release_plan as rp

    plan = LinuxPlan()
    # 版本：驱动包 0.1.0-2 > 0.1.0（apt 可升级），主包仍 0.1.0-1。
    check("驱动包 revision 2 大于旧 0.1.0",
          driver_deb.package_version("0.1.0") == "0.1.0-2")
    check("主包版本仍为 {version}-1",
          "Version: 0.1.0-1\n" in deb.control_text("0.1.0", 1))

    # glibc 基线：2.35 OK；2.39 默认 WARN、strict FAIL；读不到默认 WARN、strict FAIL。
    with mock.patch.object(rp.platform, "libc_ver", return_value=("glibc", "2.35")):
        g = rp.glibc_gate()
        check("glibc 2.35 → OK", g.status == "OK" and "2.35" in g.detail, g.detail)
    with mock.patch.object(rp.platform, "libc_ver", return_value=("glibc", "2.39")):
        g = rp.glibc_gate()
        check("glibc 2.39 默认 WARN", g.status == "WARN" and "2.39" in g.detail, g.detail)
        gs = rp.glibc_gate(strict=True)
        check("glibc 2.39 strict FAIL", gs.status == "FAIL", gs.detail)
    with mock.patch.object(rp.platform, "libc_ver", return_value=("", "")):
        g = rp.glibc_gate()
        check("glibc 读不到默认 WARN", g.status == "WARN", g.detail)
        gs = rp.glibc_gate(strict=True)
        check("glibc 读不到 strict FAIL", gs.status == "FAIL", gs.detail)

    # preflight 接线：strict 透传到 glibc 门禁。
    with mock.patch.object(rp.platform, "libc_ver", return_value=("glibc", "2.39")), \
            mock.patch.object(rp.platform, "machine", return_value="x86_64"), \
            mock.patch.object(rp.sys, "platform", "linux"):
        gates = {g.name: g for g in plan.preflight(["core"])}
        check("preflight 默认 glibc WARN",
              gates.get("glibc 基线") is not None
              and gates["glibc 基线"].status == "WARN")
        gates = {g.name: g for g in plan.preflight(["core"], strict=True)}
        check("preflight strict glibc FAIL",
              gates.get("glibc 基线") is not None
              and gates["glibc 基线"].status == "FAIL")


def main() -> int:
    for fn in (test_naming, test_modes, test_perms, test_deb_meta,
               test_tools_pins, test_textio, test_release_plan_contract,
               test_ins09_bundle_links, test_ins13_appimage_tools,
               test_ins14_post_check, test_ins15_atomic_outputs,
               test_ins03_check_script, test_ins03_version_and_glibc,
               test_ins12_defaults, test_ins10_projectm_stamp,
               test_linux_pack_cli_config):
        fn()
        print()
    if SKIPPED:
        print(f"（{len(SKIPPED)} 项权限断言在非 POSIX 上跳过；CI ubuntu job 全跑）")
    print(f"{'ALL PASS' if not FAILURES else 'FAILURES: ' + ', '.join(FAILURES)}")
    return 0 if not FAILURES else 1


if __name__ == "__main__":
    raise SystemExit(main())
