#!/usr/bin/env python3
"""agentd — file-drop job supervisor for AuraDSP remote work.

Runs on the target machine (Windows dev box, Kali, vm-linux). A client
(see jobctl.py) delivers job descriptions as JSON files into
<root>/inbox/ over scp; agentd executes them asynchronously, keeps
status/logs on disk under <root>/runs/<job-id>/, and never needs a
long-lived connection. SSH is only used for second-long file drops
and reads, which replaces the old nohup/schtasks + log-polling +
sleep pattern (see docs plan 2026-12-09).

Pure Python standard library, Python >= 3.10, same file on Windows
and Linux.

Job JSON (inbox/<anything>.json):
    {
      "id": "20261209-120000-ab12cd",   // required, [A-Za-z0-9._-]+
      "cmd": ["python3", "build.py"],  // required, argv array
      "cwd": "/path/to/workdir",       // optional
      "env": {"KEY": "value"},         // optional, merged over os.environ
      "timeout_s": 3600,               // optional, kills the process tree
      "tag": "gate"                    // optional, free-form label
    }

Per-job state (runs/<id>/):
    job.json     the job as received
    status.json  {"state": queued|running|done|failed|timeout|
                  cancelled|orphaned|rejected, "pid", "started_at",
                  "ended_at", "exit_code", "note"}
    stdout.log / stderr.log
    cancel       drop this file (jobctl does) to request cancellation

Supervisor lifecycle notes:
  - Single instance per root (pidfile agentd.pid in the root).
  - Restarting agentd never kills running jobs: jobs whose process is
    still alive are marked "orphaned" (still running, no longer
    tracked - reported honestly, never faked as done); jobs whose
    process is gone are closed as failed with a restart note.
"""
from __future__ import annotations

import json
import math
import os
import re
import signal
import subprocess
import sys
import time
from pathlib import Path

JOB_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$")

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass


def validate_spec(spec) -> str | None:
    """spec 入口类型/范围校验（TLS-75）：畸形投递在入口拒绝，
    不让单个坏任务楔死监视器。返回错误说明，合法返回 None。"""
    if not isinstance(spec, dict):
        return f"spec must be a JSON object, got {type(spec).__name__}"
    job_id = spec.get("id")
    if not isinstance(job_id, str) or not JOB_ID_RE.match(job_id):
        return f"invalid job id: {job_id!r}"
    cmd = spec.get("cmd")
    if not isinstance(cmd, list) or not cmd \
            or not all(isinstance(c, str) for c in cmd):
        return "cmd must be a non-empty argv array of strings"
    timeout = spec.get("timeout_s")
    if timeout is not None:
        if isinstance(timeout, bool) \
                or not isinstance(timeout, (int, float)) \
                or not math.isfinite(timeout) or timeout <= 0:
            return f"timeout_s must be a finite positive number: {timeout!r}"
    cwd = spec.get("cwd")
    if cwd is not None and not isinstance(cwd, str):
        return "cwd must be a string"
    env = spec.get("env")
    if env is not None:
        if not isinstance(env, dict) or not all(
                isinstance(k, str) and isinstance(v, str)
                for k, v in env.items()):
            return "env must be an object of string -> string"
    tag = spec.get("tag")
    if tag is not None and not isinstance(tag, str):
        return "tag must be a string"
    return None
TERMINAL = {"done", "failed", "timeout", "cancelled", "orphaned", "rejected"}


def now_iso() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%S%z", time.localtime())


def atomic_write_json(path: Path, data: dict) -> None:
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1),
                   encoding="utf-8")
    # Windows：目标文件正被 jobctl 的 scp 读取时 os.replace 会撞
    # sharing violation（PermissionError），短重试而不是丢状态。
    for attempt in range(10):
        try:
            os.replace(tmp, path)
            return
        except PermissionError:
            if attempt == 9:
                raise
            time.sleep(0.2)


def pid_alive(pid) -> bool:
    """TLS-81：PermissionError 表示进程存在但无权发信号（判活）；
    Windows 查 GetExitCodeProcess==STILL_ACTIVE（句柄未关的已退
    进程不再误判活），ctypes 设 argtypes/restype。"""
    if not isinstance(pid, int) or isinstance(pid, bool) or pid <= 0:
        return False
    if os.name == "nt":
        import ctypes
        from ctypes import wintypes
        kernel32 = ctypes.windll.kernel32  # type: ignore[attr-defined]
        kernel32.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL,
                                         wintypes.DWORD]
        kernel32.OpenProcess.restype = wintypes.HANDLE
        kernel32.GetExitCodeProcess.argtypes = [wintypes.HANDLE,
                                                ctypes.POINTER(wintypes.DWORD)]
        kernel32.GetExitCodeProcess.restype = wintypes.BOOL
        kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
        kernel32.CloseHandle.restype = wintypes.BOOL
        handle = kernel32.OpenProcess(0x1000, False, pid)  # QUERY_LIMITED
        if not handle:
            return False
        try:
            code = wintypes.DWORD()
            if kernel32.GetExitCodeProcess(handle, ctypes.byref(code)):
                return code.value == 259  # STILL_ACTIVE
            return False
        finally:
            kernel32.CloseHandle(handle)
    try:
        os.kill(pid, 0)
        return True
    except PermissionError:
        return True
    except (ProcessLookupError, OSError):
        return False


def kill_tree(proc: subprocess.Popen, pgid: int | None = None) -> None:
    """Kill the whole process tree/group of a running job.

    TLS-82：pgid 在启动时预记——主进程已退出时残留子进程仍可按
    预记的进程组杀掉，不再因 getpgid 失败而漏杀。"""
    try:
        if os.name == "nt":
            subprocess.run(
                ["taskkill", "/PID", str(proc.pid), "/T", "/F"],
                capture_output=True, timeout=15)
        else:
            target = pgid if pgid else os.getpgid(proc.pid)
            os.killpg(target, signal.SIGKILL)
    except Exception:
        try:
            proc.kill()
        except Exception:
            pass


def wait_bounded(proc: subprocess.Popen, timeout: float = 15.0):
    """TLS-82：wait 带超时，单个不退进程不阻塞整个监视器 tick。"""
    try:
        return proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        try:
            proc.kill()
        except Exception:
            pass
        try:
            return proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            return proc.poll()


class Job:
    def __init__(self, spec: dict, run_dir: Path):
        self.spec = spec
        self.id: str = spec["id"]
        self.run_dir = run_dir
        self.proc: subprocess.Popen | None = None
        self.pgid: int | None = None
        self.started_at: float | None = None
        self.status: dict = {
            "id": self.id,
            "state": "queued",
            "tag": spec.get("tag"),
            "cmd": spec.get("cmd"),
            "queued_at": now_iso(),
            "started_at": None,
            "ended_at": None,
            "exit_code": None,
            "pid": None,
            "note": None,
        }

    def write_status(self) -> None:
        atomic_write_json(self.run_dir / "status.json", self.status)

    def start(self) -> None:
        out = open(self.run_dir / "stdout.log", "ab")
        err = open(self.run_dir / "stderr.log", "ab")
        env = dict(os.environ)
        env.update({str(k): str(v) for k, v in
                    (self.spec.get("env") or {}).items()})
        kwargs: dict = {}
        if os.name == "nt":
            kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP
        else:
            kwargs["start_new_session"] = True
        self.proc = subprocess.Popen(
            self.spec["cmd"],
            cwd=self.spec.get("cwd") or None,
            env=env, stdout=out, stderr=err, **kwargs)
        self.started_at = time.time()
        if os.name != "nt":
            try:
                self.pgid = os.getpgid(self.proc.pid)
            except OSError:
                self.pgid = None
        self.status.update({
            "state": "running",
            "pid": self.proc.pid,
            "started_at": now_iso(),
        })
        self.write_status()

    def finish(self, state: str, exit_code, note: str | None = None) -> None:
        self.status.update({
            "state": state,
            "exit_code": exit_code,
            "ended_at": now_iso(),
            "note": note,
        })
        self.write_status()


class Agentd:
    def __init__(self, root: Path, max_parallel: int = 4,
                 poll_s: float = 0.5):
        self.root = root
        self.inbox = root / "inbox"
        self.runs = root / "runs"
        self.max_parallel = max_parallel
        self.poll_s = poll_s
        self.running: dict[str, Job] = {}
        self.log_file = root / "agentd.log"

    def log(self, msg: str) -> None:
        line = f"[{now_iso()}] {msg}\n"
        try:
            with open(self.log_file, "a", encoding="utf-8") as f:
                f.write(line)
        except OSError:
            pass
        try:
            # pythonw 下 sys.stdout 为 None，print 会抛 AttributeError
            print(line, end="", flush=True)
        except Exception:
            pass

    # -- startup ------------------------------------------------------
    def prepare(self) -> None:
        self.inbox.mkdir(parents=True, exist_ok=True)
        self.runs.mkdir(parents=True, exist_ok=True)
        self._claim_pidfile()
        self._reconcile_restart()

    def _claim_pidfile(self) -> None:
        pidfile = self.root / "agentd.pid"
        if pidfile.exists():
            try:
                old = int(pidfile.read_text().strip())
            except ValueError:
                old = -1
            if old != os.getpid() and pid_alive(old):
                raise SystemExit(
                    f"agentd already running (pid {old}, root {self.root})")
        pidfile.write_text(str(os.getpid()), encoding="utf-8")

    def _reconcile_restart(self) -> None:
        """Close out jobs left in a non-terminal state by a previous
        incarnation: alive -> orphaned, gone -> failed (restart)."""
        for status_path in sorted(self.runs.glob("*/status.json")):
            try:
                st = json.loads(status_path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError):
                continue
            if st.get("state") in TERMINAL or st.get("state") is None:
                continue
            pid = st.get("pid") or -1
            if st.get("state") == "running" and pid_alive(pid):
                st["state"] = "orphaned"
                st["note"] = ("supervisor restarted; process still "
                              "running but no longer tracked")
            else:
                st["state"] = "failed"
                st["exit_code"] = None
                st["ended_at"] = now_iso()
                st["note"] = "supervisor restarted before completion"
            atomic_write_json(status_path, st)
            self.log(f"reconciled {st.get('id')}: -> {st['state']}")

    # -- main loop ----------------------------------------------------
    def serve_forever(self) -> None:
        self.log(f"agentd up: root={self.root} pid={os.getpid()} "
                 f"max_parallel={self.max_parallel} cwd={os.getcwd()} "
                 f"PATH={os.environ.get('PATH')}")
        while True:
            try:
                self._tick()
            except Exception as exc:  # the supervisor must not die
                self.log(f"tick error: {exc!r}")
            time.sleep(self.poll_s)

    def _tick(self) -> None:
        self._reap()
        self._intake()

    def _reap(self) -> None:
        for job_id, job in list(self.running.items()):
            proc = job.proc
            assert proc is not None
            run_dir = job.run_dir
            # TLS-82：先 poll——进程已自然退出时终态以实际结果为准，
            # cancel 文件只对仍在运行的任务生效，不再竞态误记。
            rc = proc.poll()
            if rc is None and (run_dir / "cancel").exists():
                kill_tree(proc, job.pgid)
                wait_bounded(proc)
                job.finish("cancelled", proc.returncode, "cancel requested")
                self.log(f"{job_id}: cancelled")
                del self.running[job_id]
                continue
            if rc is None:
                timeout = job.spec.get("timeout_s")
                if timeout and job.started_at is not None and \
                        time.time() - job.started_at > float(timeout):
                    kill_tree(proc, job.pgid)
                    wait_bounded(proc)
                    job.finish("timeout", None,
                               f"killed after {timeout}s")
                    self.log(f"{job_id}: timeout after {timeout}s")
                    del self.running[job_id]
                continue
            job.finish("done" if rc == 0 else "failed", rc)
            self.log(f"{job_id}: {'done' if rc == 0 else 'failed'} rc={rc}")
            del self.running[job_id]

    def _intake(self) -> None:
        if len(self.running) >= self.max_parallel:
            return
        for path in sorted(self.inbox.glob("*.json")):
            if len(self.running) >= self.max_parallel:
                break
            self._start_one(path)

    def _start_one(self, path: Path) -> None:
        try:
            spec = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            # A job file may still be mid-scp: only reject once its
            # mtime is stable, never on a first partial read.
            try:
                age = time.time() - path.stat().st_mtime
            except OSError:
                return
            if age < 3.0:
                return
            self._reject(path, f"unreadable job file: {exc}")
            return
        err = validate_spec(spec)
        if err is not None:
            raw_id = spec.get("id") if isinstance(spec, dict) else None
            self._reject(path, err,
                         job_id=raw_id if isinstance(raw_id, str)
                         and JOB_ID_RE.match(raw_id) else None)
            return
        job_id = spec["id"]
        run_dir = self.runs / job_id
        if run_dir.exists():
            # TLS-74：重复 id 只拒绝新 spec，绝不触碰已有任务的
            # status.json（wait 方会把 rejected 当终态误报）。
            self._reject_duplicate(path, job_id)
            return
        run_dir.mkdir(parents=True)
        atomic_write_json(run_dir / "job.json", spec)
        job = Job(spec, run_dir)
        job.write_status()
        try:
            path.unlink()
        except OSError:
            pass
        try:
            job.start()
        except Exception as exc:
            import traceback
            detail = "".join(traceback.format_exception(exc)).strip()
            job.finish("failed", None,
                       f"spawn failed: {exc!r} "
                       f"filename={getattr(exc, 'filename', None)!r}")
            self.log(f"{job_id}: spawn failed:\n{detail}")
            return
        self.running[job.id] = job
        self.log(f"{job_id}: started pid={job.proc.pid} "
                 f"cmd={spec['cmd']!r}")

    def _reject_duplicate(self, path: Path, job_id: str) -> None:
        """TLS-74：重复 id 的新 spec 移入 rejected/ 区留痕，
        已有任务的 runs/<id>/status.json 一字不动。"""
        rejected_dir = self.root / "rejected"
        try:
            rejected_dir.mkdir(parents=True, exist_ok=True)
            dest = rejected_dir / (
                f"{job_id}.duplicate-{int(time.time() * 1000)}.json.bad")
            if path.exists():
                os.replace(path, dest)
            (rejected_dir / (dest.name + ".note")).write_text(
                f"duplicate job id: {job_id}\n", encoding="utf-8")
        except OSError:
            pass
        self.log(f"rejected {path.name}: duplicate job id: {job_id}")

    def _reject(self, path: Path, why: str, job_id: str | None = None) -> None:
        rid = job_id or f"rejected-{int(time.time())}-{path.stem}"
        rid = rid if JOB_ID_RE.match(rid) else "rejected"
        run_dir = self.runs / rid
        if (run_dir / "status.json").exists():
            # 已有任务状态绝不覆写（TLS-74 同口径）
            self._reject_duplicate(path, rid)
            return
        try:
            run_dir.mkdir(parents=True, exist_ok=True)
            atomic_write_json(run_dir / "status.json", {
                "id": rid, "state": "rejected", "note": why,
                "queued_at": now_iso(), "ended_at": now_iso(),
                "exit_code": None, "pid": None,
            })
            if path.exists():
                os.replace(path, run_dir / "job.json.bad")
        except OSError:
            pass
        self.log(f"rejected {path.name}: {why}")


def main(argv: list[str]) -> int:
    import argparse
    ap = argparse.ArgumentParser(description="agentd job supervisor")
    ap.add_argument("--root", default=os.environ.get(
        "AGENTD_ROOT", str(Path.home() / "agentd")),
        help="work directory (default ~/agentd or $AGENTD_ROOT)")
    ap.add_argument("--max-parallel", type=int, default=4)
    ap.add_argument("--poll-s", type=float, default=0.5)
    args = ap.parse_args(argv)
    root = Path(args.root).expanduser()
    if sys.stdout is None or sys.stderr is None:
        # pythonw（Windows 常驻形态）无控制台：stdout/stderr 为 None，
        # 重定向到 root/agentd.out，未捕获异常也有落点。
        root.mkdir(parents=True, exist_ok=True)
        out = open(root / "agentd.out", "a", encoding="utf-8",
                   buffering=1)
        if sys.stdout is None:
            sys.stdout = out
        if sys.stderr is None:
            sys.stderr = out
    daemon = Agentd(root,
                    max_parallel=args.max_parallel, poll_s=args.poll_s)
    daemon.prepare()
    try:
        daemon.serve_forever()
    except KeyboardInterrupt:
        daemon.log("agentd stopped by KeyboardInterrupt "
                   "(running jobs are left running)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
