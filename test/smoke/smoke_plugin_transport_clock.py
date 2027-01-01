# -*- coding: utf-8 -*-
"""smoke_plugin_transport_clock.py — PLG-77 传输时间轴诚实口径门禁。

编译并运行 engine/plugins/tests/plugin_transport_clock_test.cpp：
断言 VST3/VST2/CLAP 三格式 flags 只声明自由运行宿主可诚实提供的
事实，且 VST2 samplePos/nanoSeconds、CLAP steady_time/song_pos_seconds
随块推进。同时做源码接线检查（实例层确实使用统一口径）。
"""
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, "engine", "plugins", "tests",
                   "plugin_transport_clock_test.cpp")
FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8", errors="replace") as f:
        return f.read()


def main():
    cxx = shutil.which("g++") or shutil.which("clang++") or shutil.which("c++")
    check("native C++ compiler available", cxx is not None)
    if cxx:
        with tempfile.TemporaryDirectory(prefix="auradsp_transport_clock_") as td:
            exe = os.path.join(td, "transport_clock_test.exe")
            build = subprocess.run(
                [cxx, "-std=c++17", "-I", os.path.join(ROOT, "engine"),
                 SRC, "-o", exe],
                capture_output=True, text=True, errors="replace", timeout=120)
            if build.stdout:
                sys.stdout.write(build.stdout)
            if build.stderr:
                sys.stderr.write(build.stderr)
            check("transport clock fixture compiles", build.returncode == 0,
                  f"rc={build.returncode}")
            if build.returncode == 0:
                run = subprocess.run([exe], capture_output=True, text=True,
                                     errors="replace", timeout=60)
                sys.stdout.write(run.stdout)
                if run.stderr:
                    sys.stderr.write(run.stderr)
                check("transport clock fixture rc=0", run.returncode == 0,
                      f"rc={run.returncode}")

    vst3 = read("engine/plugins/formats/vst3/vst3_instance.cpp")
    vst2 = read("engine/plugins/formats/vst2/vst2_instance.cpp")
    clap = read("engine/plugins/formats/clap/clap_instance.cpp")
    check("VST3 uses shared honest flags",
          "context.state = transport::kVst3Flags;" in vst3 and
          "kProjectTimeMusicValid" not in vst3 and
          "kBarPositionValid" not in vst3 and
          "kCycleValid" not in vst3)
    check("VST2 advances continuous sample clock",
          "m_continuousSamples += static_cast<int64_t>(numFrames);" in vst2 and
          "transport::Vst2SamplePos(m_continuousSamples)" in vst2 and
          "transport::Vst2NanoSeconds(m_continuousSamples, sr)" in vst2)
    check("VST2 drops ppq/bars valid flags",
          "kVstPpqPosValid" not in vst2 and "kVstBarsValid" not in vst2)
    check("CLAP sets steady_time and seconds timeline",
          "proc.steady_time = transport::SteadyTime(m_continuousSamples);" in clap and
          "transport::ClapSecondsFromSamples(" in clap and
          "transport::kClapFlags" in clap and
          "CLAP_TRANSPORT_HAS_BEATS_TIMELINE" not in clap)

    print("smoke_plugin_transport_clock: " + ("FAIL" if FAIL else "PASS"))
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
