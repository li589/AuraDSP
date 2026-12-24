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
     check_driver_payload_signed（AST 判读，注释/死代码不算）；
  2. build_windows.ps1 在 Compress-Archive 之前有行首实际调用
     --mode verify（注释与 Write-Host 字符串里的子串不算）；
  3. verify 调用紧跟 $LASTEXITCODE 检查且其块内 throw 中止
     （调用了但不看结果等于没门）；
  4. 变异反向自检：摘真调用留注释、摘 throw、注释掉验签调用，
     上述判读必须变红（TST1-13）。
"""
import ast
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PS1 = os.path.join(ROOT, "installer", "build", "windows", "build_windows.ps1")
MODES = os.path.join(ROOT, "installer", "packkit", "windows", "modes.py")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def modes_gate_ok(text):
    """AST 判读：MODE_FUNCS['verify'] is mode_verify，且 mode_verify
    函数体顶层语句直接调用 check_driver_payload_signed(warn_only=False)。
    注释、字符串、嵌套死分支里的同名文本都不算数。"""
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return False
    registered = False
    verify_fn = None
    for node in tree.body:
        if isinstance(node, ast.Assign) and any(
                isinstance(t, ast.Name) and t.id == "MODE_FUNCS"
                for t in node.targets) and isinstance(node.value, ast.Dict):
            for key, val in zip(node.value.keys, node.value.values):
                if (isinstance(key, ast.Constant) and key.value == "verify"
                        and isinstance(val, ast.Name)
                        and val.id == "mode_verify"):
                    registered = True
        if isinstance(node, ast.FunctionDef) and node.name == "mode_verify":
            verify_fn = node
    if not registered or verify_fn is None:
        return False
    for stmt in verify_fn.body:
        if not isinstance(stmt, ast.Expr):
            continue
        call = stmt.value
        if not isinstance(call, ast.Call):
            continue
        func = call.func
        name = func.id if isinstance(func, ast.Name) else (
            func.attr if isinstance(func, ast.Attribute) else None)
        if name != "check_driver_payload_signed":
            continue
        if any(kw.arg == "warn_only"
               and isinstance(kw.value, ast.Constant)
               and kw.value.value is False for kw in call.keywords):
            return True
    return False


def _ps_code_lines(text):
    """逐行剥 PowerShell 注释与字符串字面量，返回非空代码行列表。

    注释与 Write-Host 字符串里出现 --mode verify 不得冒充真调用
    （TST1-13）。处理单/双引号、'' 转义与反引号转义；here-string
    本脚本未用，不在此列。"""
    lines = []
    for raw in text.splitlines():
        out = []
        i = 0
        while i < len(raw):
            ch = raw[i]
            if ch == "#":
                break
            if ch == "`" and i + 1 < len(raw):
                out.append(raw[i + 1])
                i += 2
                continue
            if ch in "'\"":
                quote = ch
                i += 1
                while i < len(raw):
                    if raw[i] == "`" and quote == '"' and i + 1 < len(raw):
                        i += 2
                        continue
                    if raw[i] == quote:
                        if quote == "'" and raw[i + 1:i + 2] == "'":
                            i += 2
                            continue
                        i += 1
                        break
                    i += 1
                out.append("''")
                continue
            out.append(ch)
            i += 1
        code = "".join(out).strip()
        if code:
            lines.append(code)
    return lines


def ps1_gate_ok(text):
    """行首实际调用 --mode verify，且紧随其后的代码行是
    if ($LASTEXITCODE -ne 0) { throw ... }，且该调用在行首
    Compress-Archive 实际调用之前。"""
    lines = _ps_code_lines(text)
    verify_at = [i for i, ln in enumerate(lines) if re.match(
        r"&?\s*python(?:\.exe)?\s+\$PackPy\s+--mode\s+verify\b", ln)]
    zip_at = [i for i, ln in enumerate(lines)
              if re.match(r"Compress-Archive\b", ln)]
    if len(verify_at) != 1 or not zip_at:
        return False
    v = verify_at[0]
    if v >= zip_at[0] or v + 2 >= len(lines):
        return False
    return (re.match(r"if\s*\(\s*\$LASTEXITCODE\s+-ne\s+0\s*\)\s*\{",
                     lines[v + 1]) is not None
            and re.match(r"throw\b", lines[v + 2]) is not None)


modes = open(MODES, encoding="utf-8").read()
check("MODE_FUNCS 注册 verify 且 mode_verify 顶层以 warn_only=False "
      "调用签名门（AST）", modes_gate_ok(modes))

ps1 = open(PS1, encoding="utf-8").read()
check("ps1 行首实际调用 --mode verify、紧跟 LASTEXITCODE+throw、"
      "且在 Compress-Archive 之前", ps1_gate_ok(ps1))

# 变异反向自检（TST1-13）：每种摘除形态都必须被判读抓红。
_mut_no_call = "\n".join(
    ln for ln in ps1.splitlines()
    if not re.match(r"\s*python\s+\$PackPy\s+--mode\s+verify\b", ln))
check("变异：摘真调用留注释/Write-Host 子串 -> 红",
      "--mode verify" in _mut_no_call and not ps1_gate_ok(_mut_no_call))
_mut_no_throw = "\n".join(
    ln for ln in ps1.splitlines()
    if "驱动签名验证未通过" not in ln)
check("变异：摘 throw 只留 LASTEXITCODE 判断 -> 红",
      not ps1_gate_ok(_mut_no_throw))
_mut_commented = modes.replace(
    "    check_driver_payload_signed(driver_dir, warn_only=False)",
    "    # check_driver_payload_signed(driver_dir, warn_only=False)")
check("变异：验签调用改注释 -> 红",
      _mut_commented != modes and not modes_gate_ok(_mut_commented))
_mut_warn = modes.replace("warn_only=False", "warn_only=True")
check("变异：warn_only 改 True -> 红",
      _mut_warn != modes and not modes_gate_ok(_mut_warn))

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
