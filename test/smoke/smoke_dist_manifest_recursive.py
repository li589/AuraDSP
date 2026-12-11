# -*- coding: utf-8 -*-
"""smoke_dist_manifest_recursive — 发行清单递归门禁（2026-12-06 全库审查 R15）。

dist_manifest.py 旧实现只遍历发行目录顶层：Linux bundle 把引擎与插件宿主
放在 `lib/`（App 的实际搜索路径），它们进了包却不在清单里——顶层哈希正确、
lib 内陈旧/被替换无法被发现，`--check` 也照样通过。

本门禁在临时目录构造 bundle 布局，锁定三条不变式：
  - 清单递归覆盖 `lib/` 下的受管产物，并记录目录相对路径；
  - 非产物文件（如 notes.txt）不入清单；
  - lib 内产物被改动后 `--check` 必须变红（退出码 2），重建后恢复通过。
"""
import os
import subprocess
import sys
import tempfile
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
    # 子进程固定 UTF-8 输出：Windows 控制台默认 cp936/cp1252，中文提示
    # 会被按本地编码写入管道，父进程按 utf-8 解码后成乱码。用 -X utf8
    # 而非 PYTHONIOENCODING——-I（isolated）会连带忽略 PYTHON* 环境变量。
    return subprocess.run([sys.executable, "-I", "-X", "utf8", str(TOOL), *args],
                          capture_output=True, text=True, encoding="utf-8",
                          errors="replace", check=False)


def main():
    with tempfile.TemporaryDirectory(prefix="dist_manifest_") as td:
        dist = Path(td)
        (dist / "auradsp_app").write_bytes(b"elf-main")
        (dist / "auradsp_engine.dll").write_bytes(b"dll-top")
        lib = dist / "lib"
        lib.mkdir()
        (lib / "libauradsp_engine.so").write_bytes(b"so-lib-v1")
        (lib / "plugin_host_x64").write_bytes(b"host-x64")
        (lib / "notes.txt").write_text("not an artifact")
        (dist / "resources").mkdir()
        (dist / "resources" / "helper.dll").write_bytes(b"dll-nested")

        r = run("--dist-dir", str(dist))
        check(r.returncode == 0, f"生成清单 rc={r.returncode}")
        manifest = (dist / "build-info.txt").read_text(encoding="utf-8")
        check("lib/libauradsp_engine.so" in manifest,
              "清单覆盖 lib/ 下的引擎库并记录相对路径")
        check("lib/plugin_host_x64" in manifest, "清单覆盖 lib/ 下的插件宿主")
        check("resources/helper.dll" in manifest, "清单覆盖其他子目录的受管产物")
        check("notes.txt" not in manifest, "非产物文件不入清单")

        r = run("--dist-dir", str(dist), "--check")
        check(r.returncode == 0, f"刚生成的清单校验通过 rc={r.returncode}")

        (lib / "libauradsp_engine.so").write_bytes(b"so-lib-v2-stale")
        r = run("--dist-dir", str(dist), "--check")
        out = r.stdout + r.stderr
        check(r.returncode == 2, f"lib 内产物被改动后校验变红 rc={r.returncode}")
        check("lib/libauradsp_engine.so" in out, "不一致报告点名 lib 内产物")

        r = run("--dist-dir", str(dist))
        check(r.returncode == 0 and
              run("--dist-dir", str(dist), "--check").returncode == 0,
              "重建清单后恢复一致")

        # 旧顶层格式（只记顶层行）必须判不一致并提示重建。
        old = "\n".join([
            "AuraDSP distribution manifest",
            "",
            "artifacts (sha256  bytes  name):",
            "0" * 64 + "  9  auradsp_app",
        ]) + "\n"
        (dist / "build-info.txt").write_text(old, encoding="utf-8")
        r = run("--dist-dir", str(dist), "--check")
        check(r.returncode == 2, "旧顶层格式清单被判不一致（一次性重建口径）")
        check("重建" in (r.stdout + r.stderr), "不一致输出给出重建提示")

    print("smoke_dist_manifest_recursive: " + ("FAIL" if FAILS else "PASS"))
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
