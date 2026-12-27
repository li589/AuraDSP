# -*- coding: utf-8 -*-
"""smoke_ci_workflow — CI 工作流结构门禁（S4 补强，2026-11-01）。

.github/workflows/ci.yml 是 S4 落地的流水线；本门禁用纯文本
断言（不依赖 PyYAML，两平台的 Python 都能跑）守住它的骨架，防止
后续编辑误删 job 或断掉依赖：
  - 十一个 job id 齐全（J1..J8 与方案 §4.1 对应，另 J5b
    build-apo-windows、J6b dart-tests-windows、J9 build-app-android
    为后续增设，2026-12-04 M-A5 补进本清单）
  - smoke-linux、dart-tests-linux 与 build-app-linux 都 needs
    build-engine-linux（App 的 linux CMake 按仓库相对路径引用引擎
    产物 .so，与 dart-tests-linux 的真探针同理）
    （前者要引擎产物跑功能门禁，后者有真探针断言依赖 .so 在位）
  - J9 必须真的构建 release split/universal/AAB，并跑
    installer/android/pack.py 做验签与结构校验后上传（不能退回
    只编 debug APK 的旧形态）
  - 触发分支含 feature/linux（分支策略：feature/linux 只向 dev 合并，
    其 push 必须被 CI 守住）
"""
import os
import re
import sys

TEST_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(TEST_DIR)
WF = os.path.join(ROOT, ".github", "workflows", "ci.yml")

JOBS = ["gate-static", "build-engine-linux", "smoke-linux", "abi-linux",
        "build-engine-windows", "build-apo-windows", "dart-tests-linux",
        "dart-tests-windows", "asset-guard", "build-app-linux",
        "build-app-android"]

FAILS = []


def check(cond, msg):
    print(("  PASS " if cond else "  FAIL ") + msg)
    if not cond:
        FAILS.append(msg)


def job_block(text, job):
    m = re.search(rf"^  {re.escape(job)}:\n(.*?)(?=^  [a-z]|\Z)",
                  text, re.M | re.S)
    return m.group(1) if m else ""


def main():
    if not os.path.isfile(WF):
        check(False, f"工作流文件缺失：{WF}")
        return 1
    text = open(WF, encoding="utf-8").read()
    for job in JOBS:
        check(re.search(rf"^  {re.escape(job)}:", text, re.M) is not None,
              f"job {job} 存在")
    check(re.search(r"^    name: J6 dart-tests-linux$", text, re.M) is not None,
          "J6 job 显示名为 J6 dart-tests-linux")
    for job in ("smoke-linux", "dart-tests-linux", "build-app-linux"):
        check("needs: build-engine-linux" in job_block(text, job),
              f"{job} needs build-engine-linux")
    # CI-3：新 job 落地时结构哨兵必须同步（此前清单停在旧 8 个，
    # 删新 job 或断其 needs 这道门不会红）。
    check("needs: build-engine-windows" in job_block(
        text, "build-apo-windows"),
        "build-apo-windows needs build-engine-windows")
    # RV27-D-01：J6b 除引擎外还要 J5b 产出的桥 DLL，needs 必须含
    # build-apo-windows，否则桥产物下载无来源、桥用例回恒 skip。
    j6b_needs = re.search(r"^    needs:(.*)$", job_block(
        text, "dart-tests-windows"), re.M)
    check(j6b_needs is not None
          and "build-engine-windows" in j6b_needs.group(1)
          and "build-apo-windows" in j6b_needs.group(1),
          "dart-tests-windows needs 引擎与桥两个产物 job")
    # T15（2026-12-17 复审 finding-7）：CI 曾只在 workflow 里隐式依赖引擎，
    # 测试端默认 probeSkip、Dart runner 又只看退出码——产物损坏/ABI 不符会
    # 静默 skip 后全绿。两个 Dart job 必须显式强制（变量名与测试内一致），
    # 并下载对应引擎产物到解析候选路径。
    for job, art in (("dart-tests-linux", "libauradsp_engine-linux"),
                     ("dart-tests-windows", "libauradsp_engine-windows")):
        block = job_block(text, job)
        check("AURADSP_REQUIRE_ENGINE_LIB: '1'" in block,
              f"{job} 设置 AURADSP_REQUIRE_ENGINE_LIB=1")
        check("AURADSP_CI: '1'" in block,
              f"{job} 设置 AURADSP_CI=1（workflow 漏接变量时的兜底）")
        check("actions/download-artifact" in block and art in block,
              f"{job} 下载引擎产物 {art}")
        # RV27-D-02：golden enforce 与 REQUIRE_ENGINE_LIB 同口径钉住，
        # 删/改名即像素比对静默停摆、CI 仍全绿。
        check("AURA_GOLDEN_ENFORCE: '1'" in block,
              f"{job} 设置 AURA_GOLDEN_ENFORCE=1")
    # RV27-D-01 残余：桥 DLL（vaio/vm，不依赖 ASIO SDK）由 J5b
    # ci_check 构建上传、J6b 下载到 findBridgeDll 候选落点并设
    # REQUIRE_BRIDGE 使 bridge_plugin_worker_test 真执行、缺失判红；
    # ASIO 桥需 Steinberg SDK（CI 无）仍明示 skip，豁免口径钉在
    # _engine_lib.dart，不得静默扩大到 vaio/vm。
    j5b = job_block(text, "build-apo-windows")
    check("actions/upload-artifact" in j5b
          and "auradsp-bridge-windows" in j5b
          and "auravaio_bridge.dll" in j5b
          and "auravm_bridge.dll" in j5b,
          "J5b 上传桥产物 auradsp-bridge-windows（vaio+vm）")
    j6b = job_block(text, "dart-tests-windows")
    check("actions/download-artifact" in j6b
          and "auradsp-bridge-windows" in j6b
          and "core/desktop/windows-drivers/out/Release" in j6b,
          "J6b 下载桥产物到 windows-drivers/out/Release")
    check("AURADSP_REQUIRE_BRIDGE_LIB: '1'" in j6b,
          "J6b 设置 AURADSP_REQUIRE_BRIDGE_LIB=1")
    check("AURADSP_REQUIRE_BRIDGE_LIB" not in job_block(
        text, "dart-tests-linux"),
        "J6（Linux）不设 REQUIRE_BRIDGE（桥为 Windows 专属）")
    engine_lib = os.path.join(
        ROOT, "app", "auradsp_app", "test", "_engine_lib.dart")
    lib_text = (open(engine_lib, encoding="utf-8").read()
                if os.path.isfile(engine_lib) else "")
    check("AURADSP_REQUIRE_ASIO_BRIDGE_LIB" in lib_text,
          "ASIO 桥豁免为显式单独开关（SDK 缺失明示 skip）")
    # CI-2：geometry atomic 步零匹配必须报错——ctest 默认零用例
    # 退出 0，J2 又是下游 needs 根，假绿会向全链传播。
    geo = [ln for ln in text.splitlines() if "geometry_atomic_test" in ln]
    check(any("--no-tests=error" in ln for ln in geo),
          "geometry_atomic_test 步带 --no-tests=error")
    # CI-4：J 编号唯一（此前 Linux/Windows 两个 Dart job 同标
    # J6，「J6 红」有歧义）。以各 job 的 name: 行为准对账。
    labels = re.findall(r"^    name: (J[0-9]+[a-z]?) ", text, re.M)
    check(len(labels) == len(set(labels)),
          f"job name 的 J 编号唯一（实际 {labels}）")
    # M-A5：J9 不得退回「只编 debug」的旧形态；必须构建三形态并走
    # pack.py 的验签/结构校验，产物上传保留 7 天。
    j9 = job_block(text, "build-app-android")
    check("flutter build apk --release" in j9 and "--split-per-abi" in j9,
          "J9 构建 release split APK")
    check(re.search(r"flutter build apk --release(?:\s|$)", j9, re.M) is not None,
          "J9 构建 release universal APK")
    check("flutter build appbundle --release" in j9,
          "J9 构建 release AAB")
    check("installer/android/pack.py" in j9,
          "J9 跑 installer/android/pack.py")
    check("actions/upload-artifact" in j9 and "retention-days: 7" in j9,
          "J9 上传产物且保留 7 天")
    # RV27-A-11：Dart 静默异常扫描必须进 J1，不能只在本地 gate all 跑。
    j1 = job_block(text, "gate-static")
    check("tools/run.py swallow" in j1,
          "J1 运行 Dart swallow 扫描门禁")
    check("feature/linux" in text, "触发分支含 feature/linux")
    print("smoke_ci_workflow: " + ("FAIL" if FAILS else "PASS"))
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
