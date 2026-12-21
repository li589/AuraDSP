#!/usr/bin/env python3
"""Android 发版工程化静态契约门禁（M-A5，2026-12-04）。

只扫源码/工作流/忽略规则，不构建、不连设备、不需要 Android SDK：

1. `installer/android/pack.py` / `pack.sh` 是薄入口，实现收在
   `installer/packkit/android/`（与 Windows/Linux 同分层）；
2. 命名真相源给出五类产物名，KSU 版本取自 module.prop；
3. 16KB 页对齐 / 必需 `.so` / KSU zip 结构校验仍是硬门禁；
4. 签名四环境变量口径固定，缺密钥只告警（用户 2026-12-04 裁定）；
5. `release.py --platform android` 与 `test/runner.py --android` 已接线；
6. CI J9 真的构建 split/universal/AAB 并归集上传，而不是只编 debug；
7. `.gitignore` 挡住 keystore/jks/key.properties；
8. 锁屏解锁：`unlock.py` 纯逻辑 + `deploy.py --unlock` 接线 + 凭据不落仓库。

任意平台可跑。
"""

import os
import re
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(
    os.path.abspath(__file__))))
INSTALLER = os.path.join(ROOT, "installer")
if INSTALLER not in sys.path:
    sys.path.insert(0, INSTALLER)

from packkit import naming  # noqa: E402
from packkit.android import artifacts, signing, unlock  # noqa: E402

PACK_PY = os.path.join(INSTALLER, "android", "pack.py")
PACK_SH = os.path.join(INSTALLER, "android", "pack.sh")
PACKKIT_ANDROID = os.path.join(INSTALLER, "packkit", "android")
CI = os.path.join(ROOT, ".github", "workflows", "ci.yml")
RUNNER = os.path.join(ROOT, "test", "runner.py")
GITIGNORE = os.path.join(ROOT, ".gitignore")
ANDROID_DOC = os.path.join(ROOT, "docs", "20-执行",
                           "Android构建部署速查-2026-12-06.md")
DEPLOY_PACKKIT = os.path.join(PACKKIT_ANDROID, "deploy.py")

FAILURES = []


def check(label, ok, detail=""):
    if ok:
        print(f"  PASS {label}")
    else:
        FAILURES.append(label)
        print(f"  FAIL {label} {detail}")


def read(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        return fh.read()


def job_block(text, job):
    m = re.search(rf"^  {re.escape(job)}:\n(.*?)(?=^  [a-z]|\Z)",
                  text, re.M | re.S)
    return m.group(1) if m else ""


def make_elf64(p_align):
    """最小可解析 ELF64：一个 PT_LOAD，p_align 由参数指定。"""
    ehdr = bytearray(64)
    ehdr[0:4] = b"\x7fELF"
    ehdr[4] = 2          # ELFCLASS64
    ehdr[5] = 1          # little endian
    struct.pack_into("<Q", ehdr, 0x20, 64)   # e_phoff
    struct.pack_into("<H", ehdr, 0x36, 56)   # e_phentsize
    struct.pack_into("<H", ehdr, 0x38, 1)    # e_phnum
    phdr = bytearray(56)
    struct.pack_into("<I", phdr, 0, 1)       # PT_LOAD
    struct.pack_into("<Q", phdr, 48, p_align)
    return bytes(ehdr + phdr)


def raises_value_error(fn):
    try:
        fn()
    except ValueError:
        return True
    return False


def test_unlock_logic():
    """锁屏解锁纯逻辑：状态判定 / 图案坐标 / 注入计划 / 打码（2026-12-06）。"""
    print("== 锁屏解锁（unlock.py） ==")

    user_locked = ("Users:\n"
                   "    Started users state: [0=RUNNING_LOCKED]\n")
    user_unlocked = "    Started users state: [0=RUNNING_UNLOCKED]\n"
    win_locked = ("  mDreamingLockscreen=false\n"
                  "  isKeyguardShowing=true\n"
                  "  mScreenLocked=true\n")
    win_unlocked = ("  mDreamingLockscreen=false\n"
                    "  isKeyguardShowing=false\n"
                    "  mScreenLocked=false\n")
    check("parse_lock_state: keyguard=true 优先于 RUNNING_UNLOCKED → locked（FBE 息屏只重锁 Keyguard）",
          unlock.parse_lock_state(win_locked, user_unlocked) == "locked")
    check("parse_lock_state: RUNNING_UNLOCKED（keyguard=false）→ unlocked",
          unlock.parse_lock_state(win_unlocked, user_unlocked) == "unlocked")
    check("parse_lock_state: RUNNING_LOCKED → locked",
          unlock.parse_lock_state(win_unlocked, user_locked) == "locked")
    check("parse_lock_state: 无 user 输出时用 isKeyguardShowing=true → locked",
          unlock.parse_lock_state(win_locked, "") == "locked")
    check("parse_lock_state: keyguard=false + mScreenLocked=false → unlocked",
          unlock.parse_lock_state(win_unlocked, "") == "unlocked")
    check("parse_lock_state: 空输出 → unknown",
          unlock.parse_lock_state("", "") == "unknown")

    square = (0, 0, 300, 300)
    pts = unlock.pattern_points(square, "1")
    check("pattern_points: 1 号点 = 左上格中心", pts == [(50, 50)], f"actual={pts}")
    pts = unlock.pattern_points(square, "5")
    check("pattern_points: 5 号点 = 正中", pts == [(150, 150)], f"actual={pts}")
    pts = unlock.pattern_points(square, "9")
    check("pattern_points: 9 号点 = 右下格中心", pts == [(250, 250)],
          f"actual={pts}")
    pts = unlock.pattern_points(square, "1-2-3-6-9")
    check("pattern_points: 5 点序列完整换算",
          pts == [(50, 50), (150, 50), (250, 50), (250, 150), (250, 250)],
          f"actual={pts}")
    for bad in ("", "1-0", "1-10", "1-a", "1--2", "   "):
        check(f"pattern_points: 非法序列 {bad!r} 抛 ValueError",
              raises_value_error(
                  lambda b=bad: unlock.pattern_points(square, b)))
    check("pattern_points: 非法 rect 抛 ValueError",
          raises_value_error(
              lambda: unlock.pattern_points((0, 0, 0, 300), "1-2")))
    check("parse_rect: \"10,20,300,300\" 可解析",
          unlock.parse_rect("10,20,300,300") == (10, 20, 300, 300))
    check("parse_rect: 少于 4 项抛 ValueError",
          raises_value_error(lambda: unlock.parse_rect("10,20,300")))
    size = (1272, 2800)  # D2 实测
    rect = unlock.default_pattern_rect(size)
    check("default_pattern_rect: 居中 0.8W 正方形",
          rect[2] == rect[3] and abs(rect[2] - 0.8 * size[0]) <= 2
          and rect[0] == (size[0] - rect[2]) // 2, f"actual={rect}")

    pin_plan = unlock.build_unlock_plan("pin", "1234", size)
    check("build_unlock_plan(pin): 4 条（唤醒/上滑/文本/确认）",
          len(pin_plan) == 4, f"actual={pin_plan}")
    check("build_unlock_plan(pin): 顺序 224 → swipe → text → 66",
          pin_plan[0] == ["input", "keyevent", str(unlock.WAKEUP_KEYEVENT)]
          and pin_plan[1][:3] == ["input", "swipe", str(size[0] // 2)]
          and pin_plan[2] == ["input", "text", "1234"]
          and pin_plan[3] == ["input", "keyevent", "66"])
    check("build_unlock_plan(pin): 除 text 那条外不含明文",
          all("1234" not in arg for argv in pin_plan[:2] + pin_plan[3:]
              for arg in argv))
    check("build_unlock_plan(pin): PIN 含非数字抛 ValueError",
          raises_value_error(
              lambda: unlock.build_unlock_plan("pin", "12a4", size)))
    check("build_unlock_plan(password): 非纯数字可接受",
          unlock.build_unlock_plan("password", "a b#1", size)[2]
          == ["input", "text", "'a b#1'"])
    check("build_unlock_plan: 未知模式抛 ValueError",
          raises_value_error(
              lambda: unlock.build_unlock_plan("face", "x", size)))

    pat_plan = unlock.build_unlock_plan("pattern", "1-2-3-6-9", size)
    check("build_unlock_plan(pattern): 2 头 + 4 段 swipe + 1 确认 = 7 条",
          len(pat_plan) == 7, f"actual={pat_plan}")
    check("build_unlock_plan(pattern): 首条唤醒、末条确认",
          pat_plan[0] == ["input", "keyevent", str(unlock.WAKEUP_KEYEVENT)]
          and pat_plan[-1] == ["input", "keyevent", "66"]
          and all(a[1] == "swipe" for a in pat_plan[1:-1]))
    check("build_unlock_plan(pattern): 全程不含图案明文",
          all("1-2-3-6-9" not in arg for argv in pat_plan for arg in argv))
    check("build_unlock_plan(pattern): 单点序列抛 ValueError",
          raises_value_error(
              lambda: unlock.build_unlock_plan("pattern", "5", size)))

    check("mask_secret(pin) = PIN(4) 且不泄漏",
          unlock.mask_secret("pin", "1234") == "PIN(4)")
    masked_pw = unlock.mask_secret("password", "hunter2!x")
    check("mask_secret(password) = password(9) 且不泄漏",
          masked_pw == "password(9)" and "hunter2" not in masked_pw)
    masked_pat = unlock.mask_secret("pattern", "1-2-3-6-9")
    check("mask_secret(pattern) = pattern(5 点) 且不泄漏",
          masked_pat == "pattern(5 点)" and "1-2-3" not in masked_pat)
    check("mask_secret: 未知模式抛 ValueError",
          raises_value_error(lambda: unlock.mask_secret("face", "x")))

    # ---- 接线：deploy.py 用上了纯逻辑，且不打印凭据 ----
    deploy_text = read(DEPLOY_PACKKIT)
    for flag in ("--unlock", "--unlock-mode", "--unlock-timeout",
                 "AURADSP_UNLOCK_PIN", "AURADSP_UNLOCK_PIN_FILE",
                 "AURADSP_UNLOCK_PATTERN", "AURADSP_UNLOCK_PATTERN_RECT"):
        check(f"deploy.py 接线 {flag}", flag in deploy_text)
    check("deploy.py 用 mask_secret 打码且用 parse_lock_state 判状态",
          "unlock.mask_secret(" in deploy_text
          and "unlock.parse_lock_state(" in deploy_text
          and "已解锁" in deploy_text
          and "解锁失败（仍未解锁）" in deploy_text)
    check("deploy.py 注入走 inject()（失败不回显 argv，防止凭据泄漏）",
          "def inject(" in deploy_text
          and "内容已隐藏" in deploy_text)

    # ---- 文档口径：不落仓库凭据 ----
    doc_text = read(ANDROID_DOC)
    check("文档有「锁屏解锁」章节", "锁屏解锁" in doc_text)
    check("文档覆盖凭据来源与三条限制",
          all(k in doc_text for k in ("AURADSP_UNLOCK_PIN",
                                      "OEM", "FBE", "未授权")))
    check("文档明示不要把 PIN 写进仓库", "不要把 PIN 写进仓库" in doc_text)


def main():
    # ---- 入口与分层 ----
    print("== 入口与分层 ==")
    check("installer/android/pack.py 存在", os.path.isfile(PACK_PY))
    check("installer/android/pack.sh 存在", os.path.isfile(PACK_SH))
    for name in ("__init__.py", "build.py", "signing.py", "artifacts.py",
                 "cli.py", "release_plan.py", "deploy.py", "unlock.py"):
        path = os.path.join(PACKKIT_ANDROID, name)
        check(f"packkit/android/{name} 存在", os.path.isfile(path))

    deploy_py = os.path.join(INSTALLER, "android", "deploy.py")
    check("installer/android/deploy.py 存在（真机部署薄壳）",
          os.path.isfile(deploy_py))
    if os.path.isfile(deploy_py):
        deploy_text = read(deploy_py)
        check("deploy.py 是薄入口（导入 packkit.android.deploy.main）",
              "from packkit.android.deploy import main" in deploy_text
              and "raise SystemExit(main(" in deploy_text)

    if os.path.isfile(PACK_PY):
        pack_text = read(PACK_PY)
        check("pack.py 是薄入口（导入 packkit.android.cli.main）",
              "from packkit.android.cli import main" in pack_text
              and "raise SystemExit(main(" in pack_text)
    if os.path.isfile(PACK_SH):
        sh_text = read(PACK_SH)
        check("pack.sh 转发到 pack.py",
              "exec" in sh_text and "pack.py" in sh_text)

    # ---- 命名真相源 ----
    print("== 命名真相源 ==")
    check("ANDROID_MODES 覆盖五类产物",
          naming.ANDROID_MODES == ("arm64-v8a", "armeabi-v7a", "universal",
                                   "aab", "ksu"),
          f"actual={naming.ANDROID_MODES}")
    names = naming.AndroidArtifactNames(
        version="0.1.0", tag="v0.1.0", module_version="v0.5.8",
        module_code="13")
    expected = {
        "arm64-v8a": "AuraDSP-v0.1.0-android-arm64-v8a.apk",
        "armeabi-v7a": "AuraDSP-v0.1.0-android-armeabi-v7a.apk",
        "universal": "AuraDSP-v0.1.0-android-universal.apk",
        "aab": "AuraDSP-v0.1.0.aab",
        "ksu": "AuraDSP-KSU-v0.5.8-code13.zip",
    }
    for mode, want in expected.items():
        check(f"产物名 {mode}", names.build(mode) == want,
              f"actual={names.build(mode)}")
        check(f"交付名 {mode} = 构建名", names.delivery(mode) == want)

    # ---- 结构校验口径 ----
    print("== 结构校验口径 ==")
    check("16KB 页对齐下限", artifacts.MIN_PAGE_ALIGN == 0x4000)
    for lib in ("libauradsp_engine.so", "libauradsp_audio.so",
                "libauradsp_projectm_bridge.so"):
        check(f"必需库 {lib}", lib in artifacts.REQUIRED_LIBS)
    check("KSU zip 必含 files/libauradsp_effect.so",
          "files/libauradsp_effect.so" in artifacts.KSU_REQUIRED_ENTRIES)

    ok_elf = make_elf64(0x4000)
    check("ELF 16KB 对齐可解析",
          artifacts.elf_load_alignments(ok_elf) == [0x4000])
    bad_elf = make_elf64(0x1000)
    check("ELF 4KB 对齐被识别为不合格",
          min(artifacts.elf_load_alignments(bad_elf)) < artifacts.MIN_PAGE_ALIGN)

    # ---- 签名口径 ----
    print("== 签名口径 ==")
    check("签名四环境变量固定",
          signing.SIGNING_ENV_VARS == (
              "AURADSP_KEYSTORE", "AURADSP_KEYSTORE_PASSWORD",
              "AURADSP_KEY_ALIAS", "AURADSP_KEY_PASSWORD"))
    # 2026-12-15 设计：环境变量优先、toolchain.json 的 signing.android
    # 兜底（含 *_password_cmd）。本机若已配置，空环境应判为「正式签名」；
    # 未配置才回退 debug。2026-12-17 复核：原断言未考虑配置兜底，属既有红。
    merged0, origins0 = signing.effective_signing_env({})
    from_cfg = any(v in ("toolchain", "toolchain_cmd")
                   for v in origins0.values())
    complete, missing = signing.signing_env_status({})
    if from_cfg:
        check("toolchain 签名配置兜底（空环境）→ 正式签名",
              complete and not missing)
    else:
        check("空环境判定为缺密钥（回退 debug，不阻塞）",
              not complete and missing == list(signing.SIGNING_ENV_VARS))
    complete, missing = signing.signing_env_status({
        "AURADSP_KEYSTORE": "x", "AURADSP_KEYSTORE_PASSWORD": "x",
        "AURADSP_KEY_ALIAS": "x", "AURADSP_KEY_PASSWORD": "x"})
    check("四变量齐备判定为正式签名", complete and not missing)

    # ---- 发布编排与 runner 接线 ----
    print("== 发布编排与 runner 接线 ==")
    release_text = read(os.path.join(INSTALLER, "release.py"))
    check("release.py 接受 --platform android",
          re.search(r'"android"', release_text) is not None
          and "packkit.android.release_plan" in release_text)
    runner_text = read(RUNNER)
    check("runner 提供 --android 静态契约分组",
          '"--android"' in runner_text and "ANDROID_SMOKES" in runner_text)
    check("runner 的 ANDROID_SMOKES 包含本门禁",
          "smoke_android_installer_contract.py" in runner_text)

    # ---- CI J9 ----
    print("== CI J9 ==")
    ci_text = read(CI)
    j9 = job_block(ci_text, "build-app-android")
    check("J9 build-app-android 存在", bool(j9))
    if j9:
        check("J9 构建 split APK",
              "flutter build apk --release" in j9
              and "--split-per-abi" in j9)
        check("J9 构建 universal APK",
              re.search(r"flutter build apk --release(?:\s|$)", j9, re.M)
              is not None)
        check("J9 构建 AAB",
              "flutter build appbundle --release" in j9)
        check("J9 带 --no-tree-shake-icons",
              j9.count("--no-tree-shake-icons") >= 3)
        check("J9 跑 Android 打包/结构/验签入口",
              "installer/android/pack.py" in j9)
        check("J9 跑 Android 平台层单测",
              "installer/tests/test_android_pack_unit.py" in j9)
        check("J9 不依赖已损坏的 setup-android action",
              not re.search(r"uses:\s*android-actions/setup-android", j9))
        check("J9 上传产物且保留期 7 天",
              "actions/upload-artifact" in j9
              and "retention-days: 7" in j9)

    # ---- 私钥忽略 ----
    print("== 私钥忽略 ==")
    gitignore = read(GITIGNORE)
    for pattern in ("*.keystore", "*.jks", "key.properties"):
        check(f".gitignore 忽略 {pattern}",
              any(line.strip() == pattern
                  for line in gitignore.splitlines()))

    test_unlock_logic()

    if FAILURES:
        print(f"\nsmoke_android_installer_contract: {len(FAILURES)} FAIL")
        return 1
    print("\nsmoke_android_installer_contract: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
