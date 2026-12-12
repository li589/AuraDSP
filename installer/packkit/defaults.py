"""默认层 `defaults/` 生成（资源计划 Part D）。

生成器是 App 自己的契约测试 `test/defaults_emit_test.dart`：配置默认值由
`AppConfig` 代码本尊导出，生成物与代码默认永不漂移；presets 复制出厂资产。

两条被实证的通道纪律（2026-11-12 开发机）：

1. **产出目录走包根标记文件，不走环境变量**——Windows 上 Python →
   cmd → flutter.bat 的多层包裹会把 `AURADSP_EMIT_DEFAULTS` 弄丢（rc=0
   却不产出，生成器静默跳过）。文件通道确定可达，生成器双通道都认。
   INS-12 起双通道同传：环境变量在场时生成器优先认它（并发各认各的），
   标记文件作 Windows 兜底；标记的写—跑—删全程持跨进程文件锁串行化，
   并发打包不再互相覆盖/误删标记（生成器只认固定标记名，唯一化标记
   文件名需要改生成器，锁是本侧能做的等价保证）。
2. **stdout 落真实临时文件、不用 PIPE**——管道继承会让 flutter test 的
   测试子进程在加载阶段断连。

INS-12 另两条：生成前把既有 `defaults/` 整目录改名挪走，成功判据是
本轮新产出的 manifest（陈旧 manifest 冒充不了）；flutter test 带超时，
挂死不再无限等待。
"""

from __future__ import annotations

import hashlib
import json
import os
import shutil
import subprocess
import tempfile
import time
import uuid
from contextlib import contextmanager
from pathlib import Path

from .common import die, log, warn
from .paths import APP_DIR

# flutter test 冷启动+编译可达数分钟；30 分钟足够宽，挂死也能收场
EMIT_TIMEOUT_S = 30 * 60
# 等另一轮打包释放标记锁的上限（对方一轮生成同为 EMIT_TIMEOUT_S 量级）
LOCK_TIMEOUT_S = 35 * 60


@contextmanager
def _marker_lock(timeout_s: float = LOCK_TIMEOUT_S):
    """跨进程互斥锁：标记文件写—跑—删期间独占。

    锁文件放系统临时目录（按 APP_DIR 路径哈希区分多克隆），不污染源码
    树。超时抛 TimeoutError，由调用方按 strict 口径处置。
    """
    key = hashlib.sha1(str(APP_DIR.resolve()).encode()).hexdigest()[:12]
    lock_path = Path(tempfile.gettempdir()) / f"auradsp-emit-defaults-{key}.lock"
    fh = lock_path.open("a+b")
    deadline = time.monotonic() + timeout_s
    try:
        while True:
            try:
                if os.name == "nt":
                    import msvcrt
                    fh.seek(0)
                    msvcrt.locking(fh.fileno(), msvcrt.LK_NBLCK, 1)
                else:
                    import fcntl
                    fcntl.flock(fh.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except OSError:
                if time.monotonic() >= deadline:
                    raise TimeoutError(
                        f"等默认层生成锁超时（{timeout_s:.0f}s）："
                        "另一轮打包可能挂死")
                time.sleep(0.2)
        try:
            yield
        finally:
            try:
                if os.name == "nt":
                    import msvcrt
                    fh.seek(0)
                    msvcrt.locking(fh.fileno(), msvcrt.LK_UNLCK, 1)
                else:
                    import fcntl
                    fcntl.flock(fh.fileno(), fcntl.LOCK_UN)
            except OSError:
                pass
    finally:
        fh.close()


def _discard(path: Path) -> None:
    if path.is_symlink() or path.is_file():
        path.unlink(missing_ok=True)
    elif path.is_dir():
        shutil.rmtree(path, ignore_errors=True)


def apply_defaults(work_staging: Path, what_if: bool, strict: bool = True) -> bool:
    """生成 `defaults/`，返回是否成功。

    `strict` 区分两平台的历史口径：Windows 发行包必须带默认层（缺即失败），
    Linux 侧一直把缺失降级为警告（App 侧有代码默认兜底，不阻塞打包）。
    默认 True 保持 Windows 行为逐字不变。
    """
    if what_if:
        log("defaults: what-if 跳过生成")
        return True
    flutter = shutil.which("flutter")
    if flutter is None:
        if strict:
            raise die("生成 defaults/ 需要 flutter 在 PATH 中"
                      "（默认层由 App 代码经契约测试导出）")
        warn("无 flutter，跳过 defaults/ 生成（App 回退代码默认）")
        return False

    log("defaults: 经 App 契约测试生成默认层…")
    # 必须写绝对路径：work_staging 可能是相对路径（--mode staging 直传
    # args.staging），而生成器进程的 CWD 是 app_dir，相对路径会被解析到
    # 包内、产出落错地方（2026-11-12 实证）。
    target = (work_staging / "defaults").resolve()
    stale = work_staging / f".defaults-stale-{os.getpid()}-{uuid.uuid4().hex[:8]}"

    def fail(msg: str) -> bool:
        # 失败即不带默认层：本轮半成品与上一轮陈旧层一并清掉，
        # 与警告文案一致，不让旧层冒充本轮产出。
        _discard(work_staging / "defaults")
        _discard(stale)
        if strict:
            raise die(msg)
        warn(f"{msg}，包将不带默认层")
        return False

    try:
        with _marker_lock():
            # INS-12 新鲜度：既有 defaults 整目录先挪走，生成后存在的
            # manifest 必然是本轮产出。
            if (work_staging / "defaults").exists() or \
                    (work_staging / "defaults").is_symlink():
                os.replace(work_staging / "defaults", stale)
            marker = APP_DIR / ".auradsp_emit_defaults"
            # 标记经唯一临时名原子落位；清理时只删自己写的那份
            tmp_marker = APP_DIR / f".auradsp_emit_defaults.{os.getpid()}-" \
                                   f"{uuid.uuid4().hex[:8]}.tmp"
            tmp_marker.write_text(str(target), encoding="utf-8")
            os.replace(tmp_marker, marker)
            try:
                env = dict(os.environ)
                env["AURADSP_EMIT_DEFAULTS"] = str(target)
                with tempfile.TemporaryFile(mode="w+b") as lf:
                    try:
                        r = subprocess.run(
                            [flutter, "test", "test/defaults_emit_test.dart"],
                            cwd=str(APP_DIR), stdout=lf,
                            stderr=subprocess.STDOUT, env=env,
                            timeout=EMIT_TIMEOUT_S)
                    except subprocess.TimeoutExpired:
                        return fail(f"defaults 生成超时"
                                    f"（flutter test 超过 {EMIT_TIMEOUT_S}s）")
                    if r.returncode != 0:
                        lf.seek(0)
                        tail = "\n".join(
                            lf.read().decode("utf-8", "replace")
                            .splitlines()[-15:])
                        return fail(f"defaults 生成失败"
                                    f"（flutter test rc={r.returncode}）：\n{tail}")
            finally:
                try:
                    if marker.read_text(encoding="utf-8") == str(target):
                        marker.unlink(missing_ok=True)
                except OSError:
                    pass
    except TimeoutError as exc:
        return fail(str(exc))

    manifest = work_staging / "defaults" / "manifest.json"
    if not manifest.is_file():
        return fail("defaults 生成未产出 manifest.json")
    try:
        data = json.loads(manifest.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return fail("defaults manifest.json 不是合法 JSON")
    if not isinstance(data, dict) or not data.get("files") or \
            not (work_staging / "defaults" / "config.default.json").is_file():
        return fail("defaults 生成不完整（manifest 缺 files 或缺 config.default.json）")
    _discard(stale)
    log("defaults: 默认层已生成（config.default.json + presets + manifest）")
    return True
