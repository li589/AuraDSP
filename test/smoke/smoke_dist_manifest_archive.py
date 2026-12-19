# -*- coding: utf-8 -*-
"""smoke_dist_manifest_archive — 归档内清单哈希门禁（2026-12-09，R15 残余）。

R15 的目录级 `--check` 只能校验归档**前**的发行目录；归档环节若混入
陈旧/被替换文件（打包脚本 exclude 规则漂移、错目录压缩），包内
`build-info.txt` 与实际成员就此分离而无人发现。`--check-archive` 把同一
清单当作归档成员的校验基准：成员可带一层发行名前缀，以清单所在目录
为相对基准比对。

本门禁在临时目录构造 bundle 并打成 zip / tar.gz，锁定四条不变式：
  - 原样归档（带前缀）校验通过（退出码 0）；
  - 归档内产物被替换（同名不同字节）必须变红（退出码 2）并点名；
  - 归档内产物缺失必须变红（退出码 2）；
  - 归档内无清单时判缺失（退出码 1），不冒充通过。
"""
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path

TEST_DIR = Path(__file__).resolve().parents[1]
ROOT = TEST_DIR.parent
TOOL = ROOT / "tools" / "gates" / "dist_manifest.py"

FAILS = []


def check(cond, msg):
    print(("  PASS " if cond else "  FAIL ") + msg)
    if not cond:
        FAILS.append(msg)


def run(*args):
    # 与 smoke_dist_manifest_recursive 同口径：子进程固定 UTF-8 输出。
    return subprocess.run([sys.executable, "-I", "-X", "utf8", str(TOOL), *args],
                          capture_output=True, text=True, encoding="utf-8",
                          errors="replace", check=False)


def build_dist(dist: Path):
    (dist / "auradsp_app").write_bytes(b"elf-main")
    lib = dist / "lib"
    lib.mkdir()
    (lib / "libauradsp_engine.so").write_bytes(b"so-lib-v1")
    (lib / "plugin_host_x64").write_bytes(b"host-x64")
    (lib / "notes.txt").write_text("not an artifact")


def pack_zip(dist: Path, out: Path, prefix="AuraDSP-Linux-x64",
             tamper=None, drop=None):
    with zipfile.ZipFile(out, "w") as zf:
        for p in sorted(dist.rglob("*")):
            if not p.is_file():
                continue
            rel = p.relative_to(dist).as_posix()
            if drop and rel == drop:
                continue
            data = p.read_bytes()
            if tamper and rel == tamper:
                data = data + b"-tampered"
            zf.writestr(f"{prefix}/{rel}" if prefix else rel, data)


def pack_tar(dist: Path, out: Path, prefix="AuraDSP-Linux-x64"):
    with tarfile.open(out, "w:gz") as tf:
        for p in sorted(dist.rglob("*")):
            if p.is_file():
                rel = p.relative_to(dist).as_posix()
                tf.add(p, arcname=f"{prefix}/{rel}" if prefix else rel)


def main():
    with tempfile.TemporaryDirectory(prefix="dist_manifest_arc_") as td:
        td = Path(td)
        dist = td / "bundle"
        dist.mkdir()
        build_dist(dist)
        r = run("--dist-dir", str(dist), "--platform", "AuraDSP-Linux-x64")
        check(r.returncode == 0, f"生成清单 rc={r.returncode}")

        good_zip = td / "good.zip"
        pack_zip(dist, good_zip)
        r = run("--check-archive", str(good_zip))
        check(r.returncode == 0, f"原样 zip（带前缀）校验通过 rc={r.returncode}")

        # 2026-12-17 复核：构建脚本按 TLS-114 先写 .zip.tmp 再验包，
        # 扩展名不是 .zip；类型必须按魔数嗅探，否则正常打包被拒。
        good_tmp = td / "good.zip.tmp"
        good_tmp.write_bytes(good_zip.read_bytes())
        r = run("--check-archive", str(good_tmp))
        check(r.returncode == 0,
              f".zip.tmp 归档（魔数嗅探）校验通过 rc={r.returncode}")

        good_tar = td / "good.tar.gz"
        pack_tar(dist, good_tar)
        r = run("--check-archive", str(good_tar))
        check(r.returncode == 0, f"原样 tar.gz（带前缀）校验通过 rc={r.returncode}")

        flat_zip = td / "flat.zip"
        pack_zip(dist, flat_zip, prefix="")
        r = run("--check-archive", str(flat_zip))
        check(r.returncode == 0, f"无前缀 zip 校验通过 rc={r.returncode}")

        bad_zip = td / "tampered.zip"
        pack_zip(dist, bad_zip, tamper="lib/libauradsp_engine.so")
        r = run("--check-archive", str(bad_zip))
        out = r.stdout + r.stderr
        check(r.returncode == 2, f"归档内产物被替换后变红 rc={r.returncode}")
        check("lib/libauradsp_engine.so" in out, "不一致报告点名被替换的产物")

        miss_zip = td / "missing.zip"
        pack_zip(dist, miss_zip, drop="lib/plugin_host_x64")
        r = run("--check-archive", str(miss_zip))
        check(r.returncode == 2, f"归档内产物缺失后变红 rc={r.returncode}")

        nomanifest = td / "nomanifest.zip"
        with zipfile.ZipFile(nomanifest, "w") as zf:
            zf.writestr("AuraDSP-Linux-x64/auradsp_app", b"elf-main")
        r = run("--check-archive", str(nomanifest))
        check(r.returncode == 1, f"归档无清单判缺失 rc={r.returncode}")

        r = run("--check-archive", str(td / "does-not-exist.zip"))
        check(r.returncode == 1, f"归档文件不存在判缺失 rc={r.returncode}")

    print("smoke_dist_manifest_archive: " + ("FAIL" if FAILS else "PASS"))
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
