# -*- coding: utf-8 -*-
"""smoke_runner_lock — 资源锁与 CPU 空载等待的行为回归（2026-12-12）。

为什么需要本门禁
----------------
`smoke_vm_parallel.py` 断言**墙钟性能**（并行加速比、straggler fan-in
截止）。全量跑时若机器同时在做构建或别的测试，它会偶发红，单独跑却
必过——最难判读的一类失败。runner 因此对这类用例加了跨进程独占锁 +
CPU 空载等待（`EXCLUSIVE_SMOKES`）。

锁本身若退化（不再等待、拿到锁也不检查负载、陈旧锁永不清理），
上面那条判读链路就断了：使用者会再次面对「全量红、单跑绿」的迷惑。
本门禁把这些行为钉住。

覆盖：
  [L1] EXCLUSIVE_SMOKES 里的文件名真实存在
  [L2] 锁是互斥的：持有期间第二次获取必须等待（而不是直接进入）
  [L3] 释放后可以再次获取
  [L4] 陈旧锁（mtime 超时）会被清理，不会永久卡死
  [L5] _cpu_busy_ratio 返回 0..1 的合理值（不抛异常）
  [L6] 空载时 wait_for_idle_cpu 很快返回 True

用法：python test/smoke/smoke_runner_lock.py
"""
import importlib.util
import os
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FAILS = []


def check(ok, msg):
    print(("  PASS " if ok else "  FAIL ") + msg)
    if not ok:
        FAILS.append(msg)


def load_runner():
    spec = importlib.util.spec_from_file_location(
        "aura_runner", ROOT / "test" / "runner.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def main() -> int:
    print("=" * 60)
    print("  runner 资源锁行为回归")
    print("=" * 60)

    r = load_runner()

    # ── [L1] 名单里的文件必须真实存在，否则锁白加 ──────────────
    smoke_dir = ROOT / "test" / "smoke"
    missing = [n for n in r.EXCLUSIVE_SMOKES
               if not (smoke_dir / n).is_file()]
    check(not missing, "[L1] EXCLUSIVE_SMOKES 全部文件存在"
                       + (f"  缺={missing}" if missing else ""))

    # ── [L2]/[L3] 互斥与可重入 ───────────────────────────────
    lock_dir = ROOT / ".tmp" / "locks"
    lock_dir.mkdir(parents=True, exist_ok=True)
    probe = "_lock_probe"
    lock_file = lock_dir / f"{probe}.lock"
    lock_file.unlink(missing_ok=True)

    held = []
    with r.exclusive_resource(probe, log=lambda m: held.append(m)):
        # 持锁期间，另一次获取应被阻塞（这里用短超时验「拿不到」）
        os.environ["AURADSP_LOCK_TIMEOUT_S"] = "1"
        try:
            t0 = time.time()
            with r.exclusive_resource(probe, log=lambda m: None) as got:
                elapsed = time.time() - t0
            check(got is False and elapsed >= 0.8,
                  "[L2] 持锁期间第二次获取被阻塞（未直接进入）")
        finally:
            os.environ.pop("AURADSP_LOCK_TIMEOUT_S", None)

    check(not lock_file.exists(), "[L3] 退出上下文后锁文件已删除")

    # 释放后可再拿
    with r.exclusive_resource(probe, log=lambda m: None) as again:
        check(again is True, "[L3b] 释放后可再次获取")

    # ── [L4] 陈旧锁清理 ─────────────────────────────────────
    # 注意用 AURADSP_LOCK_STALE_S（陈旧判据）而不是 LOCK_TIMEOUT_S
    # （等待上限）：两者语义不同，混用会让互斥性失效。
    lock_file.write_text("99999", encoding="utf-8")
    old = time.time() - 9999
    os.utime(lock_file, (old, old))
    os.environ["AURADSP_LOCK_TIMEOUT_S"] = "5"
    os.environ["AURADSP_LOCK_STALE_S"] = "60"
    try:
        with r.exclusive_resource(probe, log=lambda m: None) as got:
            check(got is True, "[L4] 陈旧锁被清理后可获取")
    finally:
        os.environ.pop("AURADSP_LOCK_TIMEOUT_S", None)
        os.environ.pop("AURADSP_LOCK_STALE_S", None)
        lock_file.unlink(missing_ok=True)

    # ── [L5] CPU 采样合理性 ─────────────────────────────────
    try:
        ratio = r._cpu_busy_ratio(0.2)
        check(isinstance(ratio, float) and 0.0 <= ratio <= 1.0,
              f"[L5] _cpu_busy_ratio 返回 0..1（实测 {ratio:.3f}）")
    except Exception as e:  # noqa: BLE001
        check(False, f"[L5] _cpu_busy_ratio 抛出异常: {e}")

    # ── [L6] 空载时快速返回 ─────────────────────────────────
    t0 = time.time()
    idle = r.wait_for_idle_cpu(max_wait_s=2.0)
    took = time.time() - t0
    # 机器繁忙时这里可能 False，那不算失败——只要求「不卡满」与不抛异常
    check(took < 2.5, f"[L6] wait_for_idle_cpu 未卡满（{took:.1f}s，"
                      f"结果={'空载' if idle else '仍繁忙'}）")

    print("=" * 60)
    if FAILS:
        print(f"smoke_runner_lock: FAIL ({len(FAILS)})")
        return 1
    print("smoke_runner_lock: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
