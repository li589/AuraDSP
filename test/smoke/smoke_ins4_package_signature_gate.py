#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_ins4_package_signature_gate.py — build_windows.ps1 -Package 直压
路径不得绕过驱动签名门（INS-4 源码契约）。

背景：-Package 路径此前只调 pack.py --mode staging（签名检查恒
warn-only）便直接 Compress-Archive 出 zip，全程无非 warn 验签——
2026-11-29 未签名包正是这条路径出的（release.py 路径有门、不受
影响）。修复口径：packkit 新增 verify 模式（对 staging 的 driver/
跑 check_driver_payload_signed(warn_only=False)），ps1 在压缩前
调用且失败即中止。

断言：
  1. modes.py 注册 verify 模式且其实现以 warn_only=False 调用
     check_driver_payload_signed；
  2. build_windows.ps1 在 Compress-Archive 之前调用 --mode verify；
  3. verify 调用与 Compress-Archive 之间有 $LASTEXITCODE 失败处理
     （调用了但不看结果等于没门）。
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PS1 = os.path.join(ROOT, "tools", "windows", "build_windows.ps1")
MODES = os.path.join(ROOT, "installer", "packkit", "windows", "modes.py")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


modes = open(MODES, encoding="utf-8").read()
check("MODE_FUNCS 注册 verify 模式",
      re.search(r'"verify"\s*:\s*mode_verify', modes) is not None)
m = re.search(r"def mode_verify\(.*?(?=\ndef |\Z)", modes, re.S)
check("mode_verify 以 warn_only=False 跑签名门",
      m is not None and "check_driver_payload_signed" in m.group(0)
      and "warn_only=False" in m.group(0))

ps1 = open(PS1, encoding="utf-8").read()
verify_at = ps1.find("--mode verify")
zip_at = ps1.find("Compress-Archive")
check("ps1 存在 --mode verify 调用", verify_at >= 0)
check("verify 调用在 Compress-Archive 之前",
      verify_at >= 0 and zip_at >= 0 and verify_at < zip_at)
between = ps1[verify_at:zip_at] if 0 <= verify_at < zip_at else ""
check("verify 失败有 $LASTEXITCODE 中止处理",
      "$LASTEXITCODE" in between)

# finding17：旧 dist 分批删除不能吞掉错误后继续打包。
clean_fn = re.search(
    r"function Assert-DistPortableClean\s*\{(.*?)\n\}", ps1, re.S)
clean_body = clean_fn.group(1) if clean_fn else ""
check("存在 Assert-DistPortableClean 清理后硬门禁", bool(clean_body))
check("清理后检查顶层子项并对残留 throw",
      "Get-ChildItem -LiteralPath $Path -Force" in clean_body
      and "$children.Count -eq 0" in clean_body
      and "throw" in clean_body and "请关闭正在运行" in clean_body)
clean_calls = [m.start() for m in re.finditer(
    r"Assert-DistPortableClean\s+-Path\s+\$DistPortable", ps1)]
copy_at = ps1.find('Copy-Item -Path "$RunnerOutDir\\*"')
check("复制新 staging 前调用清洁门禁（改名后与删除回退路径）",
      len(clean_calls) >= 2 and copy_at > max(clean_calls))
fallback = ps1[ps1.find("退回分批清理"):copy_at]
check("回退删除不再使用 SilentlyContinue 吞掉 Remove-Item 致命错误",
      "Remove-Item" in fallback
      and 'Remove-Item' not in re.sub(
          r"Remove-Item[^\n]*-ErrorAction\s+Stop", "", fallback))
check("删除错误被收集并交给清洁门禁",
      "$cleanupErrors +=" in fallback
      and "-CleanupErrors $cleanupErrors" in fallback)

# 有 PowerShell 时做真实语法解析；没有则 SKIP，不影响非 Windows 门禁。
powershell = shutil.which("pwsh") or shutil.which("powershell")
if not powershell:
    print("SKIP PowerShell 语法解析：PATH 中无 pwsh/powershell")
else:
    parser = (
        "$errors = $null; "
        f"$tokens = $null; "
        f"[System.Management.Automation.Language.Parser]::ParseFile("
        f"'{PS1.replace(chr(39), chr(39) * 2)}', [ref]$tokens, [ref]$errors) > $null; "
        "if ($errors.Count) { $errors | ForEach-Object { Write-Error $_.Message }; "
        "exit 1 } else { 'PARSE_OK' }"
    )
    proc = subprocess.run([powershell, "-NoProfile", "-NonInteractive",
                           "-Command", parser],
                          capture_output=True, text=True, errors="replace", timeout=120)
    check("build_windows.ps1 通过 PowerShell 语法解析",
          proc.returncode == 0 and "PARSE_OK" in proc.stdout,
          (proc.stdout + proc.stderr)[-1000:])

    # 在临时目录仅执行辅助函数，验证“非空即 throw / 空目录放行”；
    # 不 dot-source 整个构建脚本，绝不触发完整打包。
    harness = r'''
$ErrorActionPreference = 'Stop'
$source = Get-Content -LiteralPath $env:AURA_PS1 -Raw
$match = [regex]::Match($source, '(?ms)^function Assert-DistPortableClean \{.*?^\}')
if (-not $match.Success) { throw 'function not found' }
. ([scriptblock]::Create($match.Value))
$root = Join-Path $env:AURA_TMP 'dist'
New-Item -ItemType Directory -Path $root | Out-Null
Assert-DistPortableClean -Path $root
Set-Content -LiteralPath (Join-Path $root 'stale.dll') -Value 'x'
$blocked = $false
try { Assert-DistPortableClean -Path $root } catch { $blocked = $true }
if (-not $blocked) { throw 'nonempty dist was accepted' }
Remove-Item -LiteralPath (Join-Path $root 'stale.dll') -Force
Assert-DistPortableClean -Path $root
Remove-Item -LiteralPath $root -Force
Assert-DistPortableClean -Path $root
'CLEAN_GUARD_OK'
'''
    with tempfile.TemporaryDirectory(prefix="aura_dist_clean_") as td:
        env = dict(os.environ, AURA_PS1=PS1, AURA_TMP=td)
        proc = subprocess.run([powershell, "-NoProfile", "-NonInteractive",
                               "-Command", harness],
                              capture_output=True, text=True, errors="replace", env=env,
                              timeout=120)
        check("清洁门禁临时目录实测：空/不存在放行，残留文件 throw",
              proc.returncode == 0 and "CLEAN_GUARD_OK" in proc.stdout,
              (proc.stdout + proc.stderr)[-1000:])

print()
if FAIL:
    print("SMOKE FAIL: %d check(s) failed" % len(FAIL))
    sys.exit(1)
print("SMOKE PASS")
