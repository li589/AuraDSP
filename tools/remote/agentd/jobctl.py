#!/usr/bin/env python3
"""jobctl — client for agentd, the file-drop job supervisor.

Runs on the operator machine. Every operation is a short scp/ssh
round-trip (drop a file, fetch a small file); nothing waits inside a
long-lived connection. `wait` polls with short connections and a
hard bound — the formal replacement for the old "nohup + sleep +
read the log" pattern.

Usage:
    jobctl [--ssh-config PATH] [--root agentd] [--remote-os posix|windows]
        submit HOST (job.json | --tag T --cwd D --timeout S -- cmd...)
        status HOST [JOB_ID]
        log    HOST JOB_ID [--tail N] [--stderr]
        wait   HOST JOB_ID [--timeout S] [--interval S]
        cancel HOST JOB_ID
        deploy HOST [--start]

Exit codes: 0 ok / job done; 1 job ended not-done (or usage error);
2 wait bound reached with the job still running; 3 transport error.
"""
from __future__ import annotations

import argparse
import json
import re
import secrets
import shlex
import subprocess
import sys
import tempfile
import time
from pathlib import Path

TERMINAL = {"done", "failed", "timeout", "cancelled", "orphaned", "rejected"}

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

# TLS-76/77：与 agentd 同口径的 id 正则；host/root 白名单形态校验，
# 挡 scp 路径穿越、ssh 命令注入与 host 选项注入（-oProxyCommand）。
JOB_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$")
_HOST_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._@-]*$")
_ROOT_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._/-]*$")


def valid_job_id(job_id) -> bool:
    return isinstance(job_id, str) and bool(JOB_ID_RE.match(job_id))


def valid_host(host) -> bool:
    return isinstance(host, str) and bool(_HOST_RE.match(host))


def valid_root(root) -> bool:
    if not isinstance(root, str) or not _ROOT_RE.match(root):
        return False
    return ".." not in root.split("/")


class Transport:
    def __init__(self, host: str, ssh_config: str | None, root: str,
                 remote_os: str):
        if not valid_host(host):
            raise TransportError(f"invalid host: {host!r}")
        if not valid_root(root.strip("/")):
            raise TransportError(f"invalid root: {root!r}")
        self.host = host
        self.root = root.strip("/")
        self.remote_os = remote_os
        self.ssh_opts: list[str] = []
        if ssh_config:
            self.ssh_opts = ["-F", ssh_config]

    def _run(self, argv: list[str]) -> subprocess.CompletedProcess:
        return subprocess.run(argv, capture_output=True, text=True, errors="replace",
                              timeout=60)

    def put(self, local: Path, remote_rel: str) -> None:
        r = self._run(["scp", *self.ssh_opts, str(local),
                       f"{self.host}:{self.root}/{remote_rel}"])
        if r.returncode != 0:
            raise TransportError(f"scp put {remote_rel}: {r.stderr.strip()}")

    def put_atomic(self, local: Path, remote_rel: str) -> None:
        """TLS-84：先传临时名再远端 rename 入位，agentd 永不读到
        半截 JSON。临时名不以 .json 结尾，inbox 扫描不会误收。"""
        tmp_rel = remote_rel + f".part-{secrets.token_hex(4)}"
        self.put(local, tmp_rel)
        if self.remote_os == "windows":
            src = f"{self.root}/{tmp_rel}".replace("/", chr(92))
            dst = f"{self.root}/{remote_rel}".replace("/", chr(92))
            self.ssh(f"move /Y {src} {dst}")
        else:
            self.ssh("mv -- " + shlex.quote(f"~/{self.root}/{tmp_rel}")
                     + " " + shlex.quote(f"~/{self.root}/{remote_rel}"))

    def fetch_text(self, remote_rel: str) -> str | None:
        with tempfile.TemporaryDirectory() as td:
            local = Path(td) / "f"
            r = self._run(["scp", *self.ssh_opts,
                           f"{self.host}:{self.root}/{remote_rel}",
                           str(local)])
            if r.returncode != 0 or not local.exists():
                return None
            return local.read_text(encoding="utf-8", errors="replace")

    def ssh(self, command: str) -> str:
        # Windows 目标的默认 shell 可能是 PowerShell 5.1（开发机
        # 实测）：mkdir/move/dir 是别名、& 不是分隔符。本文件生成的
        # Windows 命令一律 cmd 语法，经 cmd /c 包装后两种默认 shell
        # 都能跑。内层命令不得含双引号（路径已由 valid_root /
        # valid_job_id 白名单保证无空格无引号）。
        if self.remote_os == "windows":
            if '"' in command:
                raise TransportError(
                    f"windows ssh command must not contain quotes: "
                    f"{command!r}")
            command = f'cmd /c "{command}"'
        return self.ssh_raw(command)

    def ssh_raw(self, command: str) -> str:
        """不包装直发（Windows 上即 PowerShell 语法，deploy --start
        的 schtasks 调用走这里）。"""
        r = self._run(["ssh", *self.ssh_opts, self.host, command])
        if r.returncode != 0:
            raise TransportError(f"ssh: {r.stderr.strip()}")
        return r.stdout


class TransportError(Exception):
    pass


def gen_job_id() -> str:
    return time.strftime("%Y%m%d-%H%M%S") + "-" + secrets.token_hex(3)


def read_status(t: Transport, job_id: str) -> dict | None:
    text = t.fetch_text(f"runs/{job_id}/status.json")
    if text is None:
        return None
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        return None


def cmd_submit(t: Transport, args) -> int:
    # TLS-86：job_file 与 -- cmd 并存必须报错，不静默丢 cmd
    if args.job_file and args.cmd:
        print("submit: give either a job.json file or -- cmd..., not both",
              file=sys.stderr)
        return 1
    if args.job_file:
        spec = json.loads(Path(args.job_file).read_text(encoding="utf-8"))
        if not isinstance(spec, dict):
            print("submit: job file must contain a JSON object",
                  file=sys.stderr)
            return 1
    else:
        if not args.cmd:
            print("submit: give a job.json file or -- cmd...", file=sys.stderr)
            return 1
        spec = {"cmd": args.cmd}
        if args.tag:
            spec["tag"] = args.tag
        if args.cwd:
            spec["cwd"] = args.cwd
        if args.timeout:
            spec["timeout_s"] = args.timeout
    spec.setdefault("id", gen_job_id())
    # TLS-76：id 拼路径前必须过正则（本地+远端双向穿越）
    if not valid_job_id(spec["id"]):
        print(f"submit: invalid job id: {spec['id']!r}", file=sys.stderr)
        return 1
    if not isinstance(spec.get("cmd"), list) or not spec["cmd"] \
            or not all(isinstance(c, str) for c in spec["cmd"]):
        print("submit: cmd must be a non-empty argv array of strings",
              file=sys.stderr)
        return 1
    # TLS-84：同 id 已有任务时报错，不静默覆写排队/运行中的任务
    if read_status(t, spec["id"]) is not None:
        print(f"submit: job id already exists: {spec['id']}",
              file=sys.stderr)
        return 1
    with tempfile.TemporaryDirectory() as td:
        local = Path(td) / f"{spec['id']}.json"
        local.write_text(json.dumps(spec, ensure_ascii=False),
                         encoding="utf-8")
        t.put_atomic(local, f"inbox/{spec['id']}.json")
    print(spec["id"])
    return 0


def fmt_status(st: dict) -> str:
    parts = [f"{st.get('id')}: {st.get('state')}"]
    if st.get("pid"):
        parts.append(f"pid={st['pid']}")
    if st.get("exit_code") is not None:
        parts.append(f"exit={st['exit_code']}")
    if st.get("tag"):
        parts.append(f"tag={st['tag']}")
    if st.get("started_at"):
        parts.append(f"started={st['started_at']}")
    if st.get("ended_at"):
        parts.append(f"ended={st['ended_at']}")
    if st.get("note"):
        parts.append(f"note={st['note']}")
    return " ".join(parts)


def cmd_status(t: Transport, args) -> int:
    if args.job_id and not valid_job_id(args.job_id):
        print(f"invalid job id: {args.job_id!r}", file=sys.stderr)
        return 1
    if args.job_id:
        st = read_status(t, args.job_id)
        if st is None:
            print(f"{args.job_id}: unknown (no status file yet)")
            return 1
        print(fmt_status(st))
        return 0 if st.get("state") in TERMINAL or \
            st.get("state") == "running" else 1
    # list recent runs
    if t.remote_os == "windows":
        # runs 为空时 dir /b 返回非零，& exit /b 0 把空表当正常
        out = t.ssh(f"dir /b {t.root.replace('/', chr(92))}\\runs "
                    f"2>nul & exit /b 0")
    else:
        out = t.ssh(f"ls -1 ~/{t.root}/runs 2>/dev/null | tail -20")
    ids = [ln.strip() for ln in out.splitlines() if ln.strip()]
    for job_id in ids[-20:]:
        st = read_status(t, job_id)
        print(fmt_status(st) if st else f"{job_id}: ?")
    return 0


def cmd_log(t: Transport, args) -> int:
    if not valid_job_id(args.job_id):
        print(f"invalid job id: {args.job_id!r}", file=sys.stderr)
        return 1
    name = "stderr.log" if args.stderr else "stdout.log"
    text = t.fetch_text(f"runs/{args.job_id}/{name}")
    if text is None:
        print(f"no {name} for {args.job_id} yet", file=sys.stderr)
        return 1
    lines = text.splitlines()
    if args.tail:
        lines = lines[-args.tail:]
    print("\n".join(lines))
    return 0


def cmd_wait(t: Transport, args) -> int:
    if not valid_job_id(args.job_id):
        print(f"invalid job id: {args.job_id!r}", file=sys.stderr)
        return 1
    deadline = time.time() + args.timeout if args.timeout else None
    last_state = None
    while True:
        st = read_status(t, args.job_id)
        if st is not None:
            state = st.get("state")
            if state != last_state:
                print(fmt_status(st), flush=True)
                last_state = state
            if state in TERMINAL:
                return 0 if state == "done" else 1
        if deadline is not None and time.time() >= deadline:
            print(f"wait bound reached; last state: {last_state or 'unknown'}")
            return 2
        time.sleep(args.interval)


def cmd_cancel(t: Transport, args) -> int:
    if not valid_job_id(args.job_id):
        print(f"invalid job id: {args.job_id!r}", file=sys.stderr)
        return 1
    with tempfile.TemporaryDirectory() as td:
        local = Path(td) / "cancel"
        local.write_bytes(b"")
        t.put(local, f"runs/{args.job_id}/cancel")
    print(f"cancel requested: {args.job_id}")
    return 0


WINDOWS_TASK = "AuraDSP-agentd"
WINDOWS_LAUNCHER = (
    "@echo off\r\n"
    "rem AuraDSP agentd launcher (jobctl deploy --start, windows)\r\n"
    'for /f "delims=" %%P in (\'where pythonw 2^>nul\') '
    'do set "PYW=%%P"\r\n'
    "if not defined PYW exit /b 1\r\n"
    '"%PYW%" "%~dp0agentd.py" --root "%~dp0."\r\n'
)


def _deploy_start_windows(t: Transport) -> int:
    """Windows 常驻：投递 launcher .cmd + 计划任务 ONLOGON 拉起
    并立即运行一次。ssh 会话一断子进程树即被杀，agentd 必须脱离
    ssh 会话（计划任务），不能 Start-Process 了事。"""
    profile = t.ssh_raw("$env:USERPROFILE").strip()
    if not re.match(r"^[A-Za-z]:\\[^\s\"]+$", profile):
        print(f"deploy --start: unexpected USERPROFILE {profile!r}; "
              "start manually via Task Scheduler: pythonw "
              f"%USERPROFILE%\\{t.root}\\agentd.py "
              f"--root %USERPROFILE%\\{t.root}", file=sys.stderr)
        return 1
    root_win = t.root.replace("/", chr(92))
    with tempfile.TemporaryDirectory() as td:
        local = Path(td) / "agentd-launch.cmd"
        local.write_bytes(WINDOWS_LAUNCHER.encode("ascii"))
        t.put(local, "agentd-launch.cmd")
    before = (t.fetch_text("agentd.pid") or "").strip()
    launcher = f"{profile}\\{root_win}\\agentd-launch.cmd"
    t.ssh_raw(
        f"schtasks /Create /TN {WINDOWS_TASK} /SC ONLOGON /F "
        f'/TR "cmd /c {launcher}"; '
        f"if ($LASTEXITCODE -ne 0) {{ exit $LASTEXITCODE }}; "
        f"schtasks /Run /TN {WINDOWS_TASK}; exit $LASTEXITCODE")
    pid = ""
    for _ in range(20):
        pid = (t.fetch_text("agentd.pid") or "").strip()
        if pid:
            break
        time.sleep(0.5)
    if not pid:
        print("deploy --start: task created and run, but no pidfile "
              "appeared; check agentd.log / agentd.out on target",
              file=sys.stderr)
        return 1
    if before and before == pid:
        print(f"agentd already running (pid {pid}); updated agentd.py "
              "takes effect after a restart (kill the pid, then "
              f"schtasks /Run /TN {WINDOWS_TASK})")
    else:
        print(f"agentd started via task {WINDOWS_TASK} (ONLOGON), "
              f"pid {pid}")
    return 0


def cmd_deploy(t: Transport, args) -> int:
    # Fresh targets have no agentd root yet; scp cannot create it.
    if t.remote_os == "windows":
        root_win = t.root.replace("/", chr(92))
        # if not exist 守卫使重复 deploy 幂等（mkdir 已存在目录
        # 返回非零）；cmd mkdir 默认连带创建中间目录。
        t.ssh(f"if not exist {root_win}\\inbox mkdir {root_win}\\inbox"
              f" & if not exist {root_win}\\runs mkdir {root_win}\\runs")
    else:
        t.ssh(f"mkdir -p ~/{t.root}/inbox ~/{t.root}/runs")
    src = Path(__file__).with_name("agentd.py")
    t.put(src, "agentd.py")
    print(f"agentd.py -> {t.host}:~/{t.root}/agentd.py")
    if args.start:
        if t.remote_os == "windows":
            return _deploy_start_windows(t)
        out = t.ssh(
            f"mkdir -p ~/{t.root} && "
            f"(nohup python3 ~/{t.root}/agentd.py --root ~/{t.root} "
            f">~/{t.root}/agentd.out 2>&1 &) ; sleep 1; "
            f"cat ~/{t.root}/agentd.pid 2>/dev/null")
        print(f"started, pid: {out.strip()}")
    else:
        print("start on the target with:")
        print(f"  nohup python3 ~/{t.root}/agentd.py --root ~/{t.root} &")
    return 0


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(prog="jobctl", description=__doc__)
    ap.add_argument("--ssh-config", default=None,
                    help="ssh -F config file (default: ssh's own default)")
    ap.add_argument("--root", default="agentd",
                    help="remote agentd root, relative to home (default: agentd)")
    ap.add_argument("--remote-os", choices=["posix", "windows"],
                    default="posix")
    sub = ap.add_subparsers(dest="op", required=True)

    p = sub.add_parser("submit")
    p.add_argument("host")
    p.add_argument("job_file", nargs="?")
    p.add_argument("--tag")
    p.add_argument("--cwd")
    p.add_argument("--timeout", type=float)
    # The job argv is NOT an argparse positional: REMAINDER mis-fires
    # next to the optional job_file and swallows jobctl's own options
    # (first field run: every job tried to exec '--tag'). main()
    # splits argv at the first '--' by hand instead.

    p = sub.add_parser("status")
    p.add_argument("host")
    p.add_argument("job_id", nargs="?")

    p = sub.add_parser("log")
    p.add_argument("host")
    p.add_argument("job_id")
    p.add_argument("--tail", type=int)
    p.add_argument("--stderr", action="store_true")

    p = sub.add_parser("wait")
    p.add_argument("host")
    p.add_argument("job_id")
    p.add_argument("--timeout", type=float, default=1800,
                   help="max seconds to wait (default 1800)")
    p.add_argument("--interval", type=float, default=5)

    p = sub.add_parser("cancel")
    p.add_argument("host")
    p.add_argument("job_id")

    p = sub.add_parser("deploy")
    p.add_argument("host")
    p.add_argument("--start", action="store_true")

    # TLS-86：手工 -- 切分只对 submit 生效（job argv 在首个 -- 后）；
    # 其它子命令的尾随参数交给 argparse 报错，不再被静默吞掉。
    job_cmd: list[str] = []
    ops = {"submit", "status", "log", "wait", "cancel", "deploy"}
    op = next((a for a in argv if a in ops), None)
    if op == "submit" and "--" in argv:
        idx = argv.index("--")
        job_cmd = argv[idx + 1:]
        argv = argv[:idx]
    args = ap.parse_args(argv)
    args.cmd = job_cmd
    try:
        t = Transport(args.host, args.ssh_config, args.root, args.remote_os)
    except TransportError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    handler = {
        "submit": cmd_submit, "status": cmd_status, "log": cmd_log,
        "wait": cmd_wait, "cancel": cmd_cancel, "deploy": cmd_deploy,
    }[args.op]
    try:
        return handler(t, args)
    except TransportError as exc:
        print(f"transport error: {exc}", file=sys.stderr)
        return 3
    except (OSError, json.JSONDecodeError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
