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
import secrets
import subprocess
import sys
import tempfile
import time
from pathlib import Path

TERMINAL = {"done", "failed", "timeout", "cancelled", "orphaned", "rejected"}


class Transport:
    def __init__(self, host: str, ssh_config: str | None, root: str,
                 remote_os: str):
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
    if args.job_file:
        spec = json.loads(Path(args.job_file).read_text(encoding="utf-8"))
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
    with tempfile.TemporaryDirectory() as td:
        local = Path(td) / f"{spec['id']}.json"
        local.write_text(json.dumps(spec, ensure_ascii=False),
                         encoding="utf-8")
        t.put(local, f"inbox/{spec['id']}.json")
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
        out = t.ssh(f"dir /b {t.root.replace('/', chr(92))}\\runs")
    else:
        out = t.ssh(f"ls -1 ~/{t.root}/runs 2>/dev/null | tail -20")
    ids = [ln.strip() for ln in out.splitlines() if ln.strip()]
    for job_id in ids[-20:]:
        st = read_status(t, job_id)
        print(fmt_status(st) if st else f"{job_id}: ?")
    return 0


def cmd_log(t: Transport, args) -> int:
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
    with tempfile.TemporaryDirectory() as td:
        local = Path(td) / "cancel"
        local.write_bytes(b"")
        t.put(local, f"runs/{args.job_id}/cancel")
    print(f"cancel requested: {args.job_id}")
    return 0


def cmd_deploy(t: Transport, args) -> int:
    # Fresh targets have no agentd root yet; scp cannot create it.
    if t.remote_os == "windows":
        t.ssh(f"mkdir {t.root.replace('/', chr(92))} 2>nul & mkdir "
               f"{t.root.replace('/', chr(92))}\\inbox 2>nul & mkdir "
               f"{t.root.replace('/', chr(92))}\\runs 2>nul")
    else:
        t.ssh(f"mkdir -p ~/{t.root}/inbox ~/{t.root}/runs")
    src = Path(__file__).with_name("agentd.py")
    t.put(src, "agentd.py")
    print(f"agentd.py -> {t.host}:~/{t.root}/agentd.py")
    if args.start:
        if t.remote_os == "windows":
            print("Windows: start it once via Task Scheduler / "
                  "Invoke-DevTask, e.g. pythonw "
                  f"%USERPROFILE%\\{t.root}\\agentd.py "
                  f"--root %USERPROFILE%\\{t.root}")
            return 0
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

    job_cmd: list[str] = []
    if "--" in argv:
        idx = argv.index("--")
        job_cmd = argv[idx + 1:]
        argv = argv[:idx]
    args = ap.parse_args(argv)
    args.cmd = job_cmd
    t = Transport(args.host, args.ssh_config, args.root, args.remote_os)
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
