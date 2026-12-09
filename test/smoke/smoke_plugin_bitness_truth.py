# -*- coding: utf-8 -*-
"""smoke_plugin_bitness_truth — 插件位数判定必须区分「未知」（2026-12-07 B2）。

`pluginBinaryBitness()` 返回三态：64 / 32 / **0 = 读不出**（不是有效 PE/ELF、
被加密壳包装、权限不足）。历史上三条格式路径对 0 的处理不一致：

  VST2  `!= 32`  → 0 按 64 位（宽松，不误报）
  VST3  `== 64`  → 0 判成 32 位（误报）
  CLAP  `== 64`  → 同上

而扫描器更严重：`!= 64` 把 0 也送进 `fill32BitIncompatible` 并直接 return，
`queryMetadata` 永不执行——插件表现为「显示 32 位 + 永远挂不上」。一包多插件
的二进制藏在 bundle 深层，最容易触发这种"读不出"。

本门禁锁三件事：
  1. 扫描器只在明确 32 位时才走 32 位不可加载分支；
  2. 三条格式路径对「未知」的口径一致（都不得判成 32 位）；
  3. 逻辑表驱动：0 在旧/新口径下的判定差异必须成立。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCANNER = os.path.join(ROOT, "engine", "plugins", "driver", "plugin_scanner.cpp")
VST3 = os.path.join(ROOT, "engine", "plugins", "formats", "vst3", "vst3_metadata.cpp")
CLAP = os.path.join(ROOT, "engine", "plugins", "formats", "clap", "clap_metadata.cpp")
VST2 = os.path.join(ROOT, "engine", "plugins", "formats", "vst2", "vst2_metadata.cpp")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return f.read()


def old_is_32bit(bits):
    """修复前口径：`!= 64`（未知被当成 32 位）。"""
    return bits != 64


def new_is_32bit(bits):
    """修复后口径：只有明确 32 位才算 32 位。"""
    return bits == 32


def main():
    scanner = read(SCANNER)
    vst3 = read(VST3)
    clap = read(CLAP)
    vst2 = read(VST2)

    print("扫描器：未知位数不得进 32 位不可加载分支")
    check("scanner 用三态显式判定", "const int bits = pluginBinaryBitness(wpath);" in scanner)
    check("scanner 只在 bits == 32 时拦截",
          "if (bits == 32) {" in scanner,
          "找不到 `if (bits == 32) {`")
    check("scanner 不再用 `!= 64` 拦 32 位",
          "pluginBinaryBitness(wpath) != 64" not in scanner,
          "仍有 `pluginBinaryBitness(wpath) != 64`——未知会被判成 32 位")
    check("32 位分支仍产出不可加载条目",
          "fill32BitIncompatible(meta, filePath, format, wpath);" in scanner)

    print("三条格式路径：未知不得判成 32 位")
    check("VST3 用 `!= 32` 口径", "meta.is64Bit = (binBitness != 32);" in vst3,
          "VST3 仍是 `== 64`（0 会被标成 32 位）")
    check("CLAP 用 `!= 32` 口径", "meta.is64Bit = (binBitness != 32);" in clap,
          "CLAP 仍是 `== 64`")
    check("VST2 保持 `!= 32` 口径（既有正确实现）",
          "pluginBinaryBitness(wpath) != 32" in vst2,
          "VST2 口径被改动，需重新评估")

    print("逻辑表驱动：0 的新旧判定必须分叉")
    for bits, label in ((0, "未知"), (32, "32 位"), (64, "64 位")):
        old = old_is_32bit(bits)
        new = new_is_32bit(bits)
        if bits == 0:
            check(f"{label}(0)：旧口径判 32 位、新口径不判", old and not new)
        elif bits == 32:
            check(f"{label}(32)：新旧都判 32 位", old and new)
        else:
            check(f"{label}(64)：新旧都不判 32 位", not old and not new)

    print("smoke_plugin_bitness_truth: " + ("FAIL" if FAIL else "PASS"))
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
