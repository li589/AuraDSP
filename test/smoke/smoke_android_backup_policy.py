#!/usr/bin/env python3
"""AND-48：Android 备份白名单契约门禁（2026-12-29）。

钉住产品口径（owner 2026-12-29 选 B：白名单备份）：

  1. Manifest 显式声明 allowBackup=true、dataExtractionRules 与 fullBackupContent；
  2. Android 12+ 的 data_extraction_rules.xml 同时覆盖 cloud-backup 与
     device-transfer，Android 11- 的 backup_rules.xml 覆盖 full-backup-content；
  3. 三处规则同口径：只 include filesDir/auradsp，排除可再生的
     auradsp/plugins、auradsp/milkdrop_builtins、auradsp_resources；
     sharedpref（独占模式设备音量状态）不在 include 白名单内，按白名单语义
     隐式排除，不写 exclude（Android lint 禁止 exclude 未 include 的路径）；
  4. 不得 include sharedpref / auradsp_resources / auradsp/plugins，也不得
     出现 sharedpref 的 include/exclude 规则。

纯源码/XML 扫描，任意平台可跑。
"""
import os
import re
import sys
import xml.etree.ElementTree as ET

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ANDROID = os.path.join(ROOT, "app", "auradsp_app", "android", "app", "src", "main")
MANIFEST = os.path.join(ANDROID, "AndroidManifest.xml")
XML_DIR = os.path.join(ANDROID, "res", "xml")
DATA_RULES = os.path.join(XML_DIR, "data_extraction_rules.xml")
BACKUP_RULES = os.path.join(XML_DIR, "backup_rules.xml")

INCLUDE = ("file", "auradsp")
EXCLUDES = {
    ("file", "auradsp/plugins"),
    ("file", "auradsp/milkdrop_builtins"),
    ("file", "auradsp_resources"),
}

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def rules_of(section):
    inc = set()
    exc = set()
    for el in section:
        tag = el.tag.split("}")[-1]
        pair = (el.attrib.get("domain", ""), el.attrib.get("path", ""))
        if tag == "include":
            inc.add(pair)
        elif tag == "exclude":
            exc.add(pair)
    return inc, exc


def check_section(label, section):
    inc, exc = rules_of(section)
    check(f"{label} 只 include filesDir/auradsp", inc == {INCLUDE},
          f"actual={sorted(inc)}")
    check(f"{label} 排除可再生/设备态目录", EXCLUDES <= exc,
          f"missing={sorted(EXCLUDES - exc)}")
    check(f"{label} 不 include 排除项",
          not (inc & EXCLUDES), f"overlap={sorted(inc & EXCLUDES)}")
    check(f"{label} 不出现 sharedpref 规则（隐式排除，避免 lint 拒绝）",
          not any(domain == "sharedpref" for domain, _ in inc | exc),
          f"sharedpref={sorted(p for p in inc | exc if p[0] == 'sharedpref')}")


def main():
    manifest = read(MANIFEST)
    check("Manifest 显式 allowBackup=true",
          re.search(r'android:allowBackup="true"', manifest) is not None)
    check("Manifest 指向 dataExtractionRules",
          'android:dataExtractionRules="@xml/data_extraction_rules"' in manifest)
    check("Manifest 指向 fullBackupContent",
          'android:fullBackupContent="@xml/backup_rules"' in manifest)

    check("data_extraction_rules.xml 在位", os.path.isfile(DATA_RULES))
    check("backup_rules.xml 在位", os.path.isfile(BACKUP_RULES))

    if os.path.isfile(DATA_RULES):
        root = ET.parse(DATA_RULES).getroot()
        check("data_extraction_rules 根元素正确",
              root.tag.split("}")[-1] == "data-extraction-rules", root.tag)
        for name in ("cloud-backup", "device-transfer"):
            section = root.find(name)
            check(f"data_extraction_rules 含 {name}", section is not None)
            if section is not None:
                check_section(f"data_extraction_rules/{name}", section)

    if os.path.isfile(BACKUP_RULES):
        root = ET.parse(BACKUP_RULES).getroot()
        check("backup_rules 根元素正确",
              root.tag.split("}")[-1] == "full-backup-content", root.tag)
        check_section("backup_rules", root)

    print()
    if FAIL:
        print(f"FAILED {len(FAIL)}: " + ", ".join(FAIL))
        return 1
    print("ALL PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
