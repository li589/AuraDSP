"""VAIO 驱动域：产物发现、新鲜度门、按需重编。

为什么需要新鲜度门：VAIO 驱动**不在** build_windows.ps1 的目标集里（那里
只编引擎/桥/ASIO），打包器只搬 `modern/x64/Release/AuraVaioDriver` 的现成
产物。于是「谁上次编的就是什么」——源码改了、包里还是旧驱动。实测踩过：
源码含 11-08 的 ControlDevice.cpp 改动（调试日志权限加固），发出去的驱动
仍是 11-05 的构建（sha256 都不一致）。这类「二进制与源码不符」最难发现：
包能装能用，只是没有新改动。
"""

from __future__ import annotations

import time
from pathlib import Path

from ..common import die, log, normalize_config
from ..paths import DRIVER_SRC_ROOT
from .signing import run_ps_file

# 驱动产物规范名（WDK 工程实际输出，modern/x64/Release/AuraVaioDriver/）。
# 旧名 AuraVaio.* 会让新鲜度门误报「产物缺失」（2026-11-09 CI 实锤）。
DRIVER_SYS_NAME = "AuraVaioDriver.sys"
DRIVER_CAT_NAME = "auravaiodriver.cat"
DRIVER_INF_NAME = "AuraVaioDriver.inf"
DRIVER_CER_NAME = "AuraDSP_TestSign.cer"
DRIVER_PAYLOAD_SUFFIXES = (".sys", ".inf", ".cat", ".cer")


def find_driver_dir(explicit: str | None,
                    config: str = "Release") -> Path | None:
    """定位 VAIO 驱动构建产物目录（含 .sys/.inf/.cat 的目录）。

    多份候选时取「文件类型最全（sys+inf+cat 齐备）且最新」的那份——构建
    树里常同时存在裸输出目录与打包目录，只有后者才带 .cat。
    RV27-C-01：Debug 配置只接受 Debug 目录（无则 None），不回落 Release。
    """
    if explicit:
        p = Path(explicit)
        return p if p.is_dir() else None
    cfg = normalize_config(config)
    parents = {sysfile.parent for sysfile in DRIVER_SRC_ROOT.rglob("*.sys")
               if "legacy" not in sysfile.parts}  # legacy 驱动不进发行包

    def has_payload(d: Path) -> bool:
        # 候选必须含 VAIO 载荷三件的准确文件名（审查 F-10）：只看
        # 后缀种类时，陈旧备份目录凑齐 sys+inf+cat 又更新 mtime
        # 即可劫持评分，把旧驱动当现行产物选走。
        try:
            return ((d / DRIVER_SYS_NAME).is_file()
                    and (d / DRIVER_CAT_NAME).is_file()
                    and any(f.is_file() and f.suffix.lower() == ".inf"
                            for f in d.iterdir()))
        except OSError:
            return False

    candidates = [d for d in parents if has_payload(d)]
    if cfg == "Debug":
        candidates = [d for d in candidates
                      if "debug" in (part.lower() for part in d.parts)]
    if not candidates:
        return None

    def score(d: Path) -> tuple[int, int, float]:
        # INS-34：只比载荷三件自身的 mtime（备份目录里无关文件
        # 被 touch 不得劫持选件）；Release 目录优先于 Debug。
        payload = [d / DRIVER_SYS_NAME, d / DRIVER_CAT_NAME]
        payload += [e for e in d.iterdir()
                    if e.is_file() and e.suffix.lower() == ".inf"]
        kinds = {e.suffix.lower() for e in payload}
        is_release = 1 if "release" in (part.lower() for part in d.parts) else 0
        return (len(kinds & {".sys", ".inf", ".cat"}), is_release, max(
            (e.stat().st_mtime for e in payload if e.is_file()), default=0))

    return max(candidates, key=score)


def driver_source_files() -> list[Path]:
    """驱动相关的全部输入（源码 + IPC 头 + inf + 工程文件）。"""
    out: list[Path] = []
    for pat in ("src/**/*.cpp", "src/**/*.c", "src/**/*.h",
                "src/**/*.hpp", "src/**/*.rc", "src/*.inf"):
        out.extend(DRIVER_SRC_ROOT.glob(pat))
    out.extend((DRIVER_SRC_ROOT.parent / "common").glob("*.h"))
    out.extend(DRIVER_SRC_ROOT.glob("modern/*.vcxproj"))
    return [p for p in out if p.is_file()]


def check_driver_freshness(driver_dir: Path) -> list[str]:
    """返回「产物比源码旧」的问题列表；空列表表示新鲜。"""
    problems: list[str] = []
    products = [driver_dir / DRIVER_SYS_NAME, driver_dir / DRIVER_CAT_NAME]
    missing = [p.name for p in products if not p.is_file()]
    if missing:
        return [f"驱动产物缺失: {', '.join(missing)}"]

    # INS-33：目录哈希绑定——.sys 在 Inf2Cat 后重编（源码更旧也
    # 照样）会使 .cat 与 .sys 脱钩，mtime 新鲜度门看不见。要求
    # .cat 不旧于 .sys（容差 2s 防同批落盘时序）。
    sys_mtime = products[0].stat().st_mtime
    cat_mtime = products[1].stat().st_mtime
    if sys_mtime > cat_mtime + 2:
        problems.append(
            f"{DRIVER_SYS_NAME} 比 {DRIVER_CAT_NAME} 新 "
            f"{int(sys_mtime - cat_mtime)}s：目录与驱动脱钩"
            "（.sys 在 Inf2Cat 后被重编），须重跑 Inf2Cat + sign_drivers.ps1")
    oldest_product = min(p.stat().st_mtime for p in products)
    newer: list[Path] = []
    for src in driver_source_files():
        try:
            if src.stat().st_mtime > oldest_product + 1:
                newer.append(src)
        except OSError:
            continue
    if newer:
        from ..paths import ROOT

        rel = sorted(str(p.relative_to(ROOT)) for p in newer)
        problems.append(
            f"驱动产物({oldest_product and products[0].name} "
            f"{time.strftime('%Y-%m-%d %H:%M', time.localtime(oldest_product))}) "
            f"早于 {len(newer)} 个源文件：{', '.join(rel[:6])}"
            + (" …" if len(rel) > 6 else ""))
    return problems


def build_driver(track: str = "modern", config: str = "Release") -> None:
    """按需重编 + 测试签名 VAIO 驱动（内核驱动只能用 signtool 签）。

    全面复审 S5b（2026-11-11 实测事故）：build_drivers.ps1 曾不向外传播
    MSBuild 退出码（powershell -File 默认 exit 0），check=True 形同虚设；
    随后 sign_drivers.ps1 给旧 .sys 重签名刷新了 mtime，纯 mtime 口径的
    新鲜度门被「洗绿」，pack 以退出码 0 发出了源码不符的旧驱动。脚本侧已
    修退出码传播；这里再加一条与签名无关的硬断言：构建脚本跑完后 .sys
    必须被本次构建实际重写（mtime 不早于构建开始），否则中止。
    """
    cfg = normalize_config(config)
    ddir = find_driver_dir(None, cfg)
    sys_path = (ddir / DRIVER_SYS_NAME) if ddir else None
    build_started = time.time()

    for script, argv in (
        ("build_drivers.ps1", ["-Track", track, "-Config", cfg]),
        ("sign_drivers.ps1", []),
    ):
        p = DRIVER_SRC_ROOT / script
        if not p.is_file():
            raise die(f"缺少驱动构建脚本: {p}")
        log(f"驱动构建: {script} {' '.join(argv)}")
        # 经 run_ps_file 跑：pwsh 优先，退回 5.1 时剥离 PS7 模块路径。
        # 裸 subprocess.run(["powershell",...]) 会继承 pwsh 7 的 PSModulePath，
        # 让 5.1 加载 PS7 版 Microsoft.PowerShell.Security 失败
        # （Get-AuthenticodeSignature → CommandNotFoundException）。
        r = run_ps_file(p, argv, cwd=DRIVER_SRC_ROOT)
        if r.returncode != 0:
            raise die(
                f"驱动脚本失败（{script} exit={r.returncode}）：\n"
                + (r.stdout or "")[-1600:] + (r.stderr or "")[-1600:])
        if script == "build_drivers.ps1":
            if sys_path is None:
                # 处女树（构建前全树无 .sys）时 sys_path 捕获为 None；
                # 构建已产出产物，重新定位一次再判（审查 F-10）。
                ddir = find_driver_dir(None, cfg)
                sys_path = (ddir / DRIVER_SYS_NAME) if ddir else None
            if sys_path is None or not sys_path.is_file():
                raise die("驱动构建后未找到 AuraVaioDriver.sys，中止打包")
            if sys_path.stat().st_mtime < build_started - 2:
                raise die(
                    "驱动构建脚本报告成功，但 AuraVaioDriver.sys 未被重写"
                    "（仍是旧构建）——拒绝继续打包，避免发出与源码不符的驱动")


def describe(driver_dir: Path | None) -> str:
    """给发布预检表用的一行状态。"""
    if driver_dir is None:
        return "缺失"
    problems = check_driver_freshness(driver_dir)
    if problems:
        return f"陈旧（{problems[0][:60]}…）"
    sysf = driver_dir / DRIVER_SYS_NAME
    stamp = time.strftime("%m-%d %H:%M", time.localtime(sysf.stat().st_mtime))
    return f"就绪（{stamp}）"
