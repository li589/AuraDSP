<#
.SYNOPSIS
  AuraDSP bundled AuraVAIO driver installer (self-contained, flat layout).

.DESCRIPTION
  Unlike the repository's development script install_driver.ps1 (which expects
  the source-tree layout modern/x64/<Config>/AuraVaioDriver and a WDK signtool),
  this script works on the shipped flat driver/ folder next to this file.

  Exit codes:
    0  success / status OK
    2  administrator required
    3  test-signing mode required (see README.txt)  <- wizard surfaces a warning
    4  driver package files missing
    5  pnputil failed
    6  devcon failed
    7  devcon.exe missing (DriverStore staged, device node not created)
    8  installed or uninstalled, reboot required for the change to take
       effect (devcon exits 1 when the previous driver image is still
       loaded and cannot unload until reboot; the install/uninstall
       itself succeeded)
    9  uninstall: the device node was removed, but one or more staged
       DriverStore packages could not be deleted (see WARN lines)
       (INS-38, 2026-12-28: this used to be exit 0 "with warnings")
  Exit 4 is install-only: uninstall works from the published package and
  the hardware ID, so a missing .inf/.cat/.sys must not block removal.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\install_vaio.ps1 -Action status
  powershell -NoProfile -ExecutionPolicy Bypass -File .\install_vaio.ps1 -Action install
  powershell -NoProfile -ExecutionPolicy Bypass -File .\install_vaio.ps1 -Action uninstall
#>
param(
    [ValidateSet('status', 'install', 'uninstall')] [string]$Action = 'status',
    [switch]$SkipSignCheck,
    [switch]$RemoveTestCert
)

$ErrorActionPreference = 'Stop'
$Root     = $PSScriptRoot
$Inf      = Join-Path $Root 'AuraVaioDriver.inf'
$Cat      = Join-Path $Root 'auravaiodriver.cat'
$Sys      = Join-Path $Root 'AuraVaioDriver.sys'
$Cert     = Join-Path $Root 'AuraDSP_TestSign.cer'
$Devcon   = Join-Path $Root 'devcon.exe'
$Log      = Join-Path $env:TEMP 'auradsp-vaio-install.log'
$HwId     = 'Root\AuraVAIO'
$HwIdAlt  = 'Root\AuraVaioDriver'
$BcdEdit  = "$env:SystemRoot\System32\bcdedit.exe"
$PnpUtil  = "$env:SystemRoot\System32\pnputil.exe"

function Write-Log {
    param([string]$Message)
    $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $Message
    try { Add-Content -Path $Log -Value $line -Encoding UTF8 } catch { }
    Write-Host $line
}

function Test-Admin {
    return ([Security.Principal.WindowsPrincipal] `
            [Security.Principal.WindowsIdentity]::GetCurrent()
           ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-TestSigning {
    $out = & $BcdEdit /enum '{current}' 2>&1
    if ($LASTEXITCODE -ne 0) {
        # INS-39: query failure is not "testsigning off" -- return
        # $null so callers fail closed instead of misreporting.
        Write-Log "WARN: bcdedit query failed (exit $LASTEXITCODE); testsigning state unknown."
        return $null
    }
    return [bool]($out | Select-String -Pattern '^\s*testsigning\s+Yes')
}

function Show-SignGuide {
    Write-Log 'AuraVAIO is TEST-SIGNED. 64-bit Windows (Win7/8.1/10/11) refuses'
    Write-Log 'test-signed kernel drivers unless test-signing is enabled.'
    Write-Log 'Option A (persistent): elevated cmd -> bcdedit /set testsigning on, reboot.'
    Write-Log '  If blocked by Secure Boot: disable Secure Boot in BIOS (suspend BitLocker).'
    Write-Log '  Windows 11: also turn off Core isolation / Memory Integrity if it still fails.'
    Write-Log 'Option B (one boot only): Advanced startup -> Startup Settings -> F7.'
    Write-Log 'See README.txt in this folder for the full guide.'
}

function Install-TestCertificate {
    if (-not (Test-Path $Cert)) {
        Write-Log 'WARN: AuraDSP_TestSign.cer not found; PnP may prompt for publisher trust.'
        return
    }
    & "$env:SystemRoot\System32\certutil.exe" -addstore -f 'Root' $Cert | Out-Null
    & "$env:SystemRoot\System32\certutil.exe" -addstore -f 'TrustedPublisher' $Cert | Out-Null
    Write-Log 'Test certificate imported into Root + TrustedPublisher stores.'
}

function Get-VaioDevices {
    # Root-enumerated instance IDs are ROOT\MEDIA\<n> -- they do NOT
    # contain the hardware ID, so matching InstanceId against 'AuraVAIO'
    # never matches (status used to always report 0 devices). Match
    # the friendly name / hardware IDs instead.
    $found = @()
    # INS-39: -PresentOnly -- ghost (non-present) nodes must not
    # pollute status / 259 / uninstall-residue verdicts.
    $cands = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue |
               Where-Object { $_.InstanceId -like 'ROOT\*' -or $_.Class -eq 'MEDIA' })
    foreach ($d in $cands) {
        $hit = $false
        if ($d.FriendlyName -match 'AuraVAIO') { $hit = $true }
        if (-not $hit) {
            try {
                $hw = (Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds' -ErrorAction Stop).Data
                foreach ($h in @($hw)) { if ($h -match 'AuraVAIO|AuraVaioDriver') { $hit = $true; break } }
            } catch { }
        }
        if ($hit) { $found += $d }
    }
    return $found
}

$script:VaioRemovePended = $false
function Remove-DevconDevices {
    if (-not (Test-Path $Devcon)) { return }
    foreach ($id in @($HwId, $HwIdAlt)) {
        $rmOut = & $Devcon remove $id 2>&1
        $rmOut | ForEach-Object { Write-Log "  devcon: $_" }
        # "Removed on reboot" / "ready to be removed ... reboot":
        # the device (and the loaded driver image) only actually
        # goes away at reboot. This is the ONLY userspace-visible
        # signal -- after package deletion the service entry and
        # the device both vanish from enumeration while the image
        # stays loaded in the kernel.
        if ($rmOut | Select-String -Pattern 'reboot') { $script:VaioRemovePended = $true }
    }
}

function Get-StagedVaioPackages {
    # Published oemXX.inf names of staged AuraVaioDriver packages.
    # Parse /enum-drivers in per-driver blocks, tolerant of localized
    # (zh-CN / en-US) pnputil key names.
    $enumOut = & $PnpUtil /enum-drivers 2>&1 | Out-String
    $drvBlocks = [regex]::Split($enumOut, "(?=\u53d1\u5e03\u540d\u79f0\s*:|Published Name\s*:)")
    $oemNames = @()
    foreach ($b in $drvBlocks) {
        if ($b -notmatch 'auravaiodriver\.inf') { continue }
        $pub = ([regex]::Match($b, '(?:\u53d1\u5e03\u540d\u79f0|Published Name)\s*:\s*(\S+)')).Groups[1].Value
        if ($pub) { $oemNames += $pub }
    }
    return @($oemNames | Select-Object -Unique)
}

function Remove-StagedVaioPackages {
    # INS-29: delete already-staged AuraVaioDriver packages.
    # DriverStore package identity (INF + file Authenticode hashes)
    # does NOT include the catalog signature, so a same-version
    # re-signed repair package is judged "already exists" and the
    # old unsigned .cat keeps serving (Code 52, r52). Install must
    # delete the old package first, exactly like uninstall.
    $failed = $false
    $oemNames = @(Get-StagedVaioPackages)
    if ($oemNames.Count -eq 0) {
        Write-Log 'No staged AuraVaioDriver package in DriverStore.'
    } else {
        foreach ($oem in $oemNames) {
            $delOut = & $PnpUtil /delete-driver $oem /uninstall /force 2>&1
            $delCode = $LASTEXITCODE
            $delOut | ForEach-Object { Write-Log "  pnputil($oem): $_" }
            if ($delCode -ne 0) {
                Write-Log "WARN: pnputil /delete-driver $oem failed (exit $delCode)."
                $failed = $true
            }
        }
    }
    return (-not $failed)
}

function Test-DriverFiles {
    foreach ($p in @($Inf, $Cat, $Sys)) {
        if (-not (Test-Path $p)) {
            Write-Log "ERROR: missing driver file: $p"
            return $false
        }
    }
    return $true
}

#=============================================================================
# 捕获端点格式校正（WIN-21，2026-12-13）
#=============================================================================
#
# 捕获 pin 只发布 44.1/48/96k、2/8ch（PCM16/24/32 或 float32，AuraVaoTables.h 的
# AuraWaveCaptureDataRangesStream）。Windows 把端点「设备格式」持久化在
# 注册表里；旧驱动时代协商出的 44.1k 在换驱动后仍会保留，导致捕获端点
# 建不出流。安装末尾用与声音设置「高级」页相同的 IPolicyConfig::
# SetDeviceFormat 校正回规范格式，并回读确认。
#
# 用 Add-Type 内联 C# 调 COM，不新增二进制：vaio_set_format.exe 是开发
# 工具、按约定不进发行包。
$AuraCaptureFormatCs = @'
using System;
using System.Runtime.InteropServices;

public static class AuraCaptureFormat
{
    [ComImport]
    [Guid("f8679f50-850a-41cf-9c72-430f290290c8")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPolicyConfig
    {
        [PreserveSig] int GetMixFormat([MarshalAs(UnmanagedType.LPWStr)] string id, out IntPtr fmt);
        [PreserveSig] int GetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string id, [MarshalAs(UnmanagedType.Bool)] bool isDefault, out IntPtr fmt);
        [PreserveSig] int ResetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string id);
        [PreserveSig] int SetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string id, IntPtr endpointFormat, IntPtr mixFormat);
    }

    private static void U16(byte[] b, int off, int v)
    {
        b[off] = (byte)v;
        b[off + 1] = (byte)(v >> 8);
    }

    private static void U32(byte[] b, int off, int v)
    {
        b[off] = (byte)v;
        b[off + 1] = (byte)(v >> 8);
        b[off + 2] = (byte)(v >> 16);
        b[off + 3] = (byte)(v >> 24);
    }

    private static IPolicyConfig Create()
    {
        Type t = Type.GetTypeFromCLSID(new Guid("870af99c-171d-4f9e-af0d-e63df40c2bc9"));
        return (IPolicyConfig)Activator.CreateInstance(t);
    }

    // WAVEFORMATEXTENSIBLE builder: fixed 48000 Hz / 2 ch, requested bit depth.
    private static byte[] Build(ushort bits, ushort valid, bool isFloat)
    {
        byte[] b = new byte[40];
        U16(b, 0, 0xFFFE);
        U16(b, 2, 2);
        U32(b, 4, 48000);
        U32(b, 8, 48000 * 2 * (bits / 8));
        U16(b, 12, 2 * (bits / 8));
        U16(b, 14, bits);
        U16(b, 16, 22);
        U16(b, 18, valid);
        U32(b, 20, 3);
        b[24] = isFloat ? (byte)0x03 : (byte)0x01;
        b[30] = 0x10;
        b[32] = 0x80;
        b[33] = 0x00;
        b[34] = 0x00;
        b[35] = 0xAA;
        b[36] = 0x00;
        b[37] = 0x38;
        b[38] = 0x9B;
        b[39] = 0x71;
        return b;
    }

    public static string Describe(byte[] b)
    {
        if (b == null || b.Length < 18) return "unreadable";
        int tag = b[0] | (b[1] << 8);
        int ch = b[2] | (b[3] << 8);
        int rate = b[4] | (b[5] << 8) | (b[6] << 16) | (b[7] << 24);
        int cont = b[14] | (b[15] << 8);
        int valid = cont;
        string sub = tag == 3 ? "float" : (tag == 1 ? "pcm" : "tag" + tag);
        if (tag == 0xFFFE && b.Length >= 40)
        {
            valid = b[18] | (b[19] << 8);
            bool isFloat = b[24] == 0x03 && b[25] == 0x00 && b[26] == 0x00 && b[27] == 0x00 &&
                           b[28] == 0x00 && b[29] == 0x00 && b[30] == 0x10 && b[31] == 0x00 &&
                           b[32] == 0x80 && b[33] == 0x00 && b[34] == 0x00 && b[35] == 0xAA &&
                           b[36] == 0x00 && b[37] == 0x38 && b[38] == 0x9B && b[39] == 0x71;
            sub = isFloat ? "float" : "pcm";
        }
        if (valid == 0) valid = cont;
        return string.Format("rate={0} ch={1} container={2} valid={3} type={4}", rate, ch, cont, valid, sub);
    }

    public static string Get(string deviceId)
    {
        IPolicyConfig cfg = Create();
        IntPtr p;
        try
        {
            int hr = cfg.GetDeviceFormat(deviceId, false, out p);
            if (hr != 0) return "GetDeviceFormat failed 0x" + hr.ToString("X8");
            try
            {
                int cb = Marshal.ReadInt16(p, 16);
                int total = 18 + cb;
                if (total < 18) total = 18;
                if (total > 40) total = 40;
                byte[] b = new byte[total];
                Marshal.Copy(p, b, 0, total);
                return Describe(b);
            }
            finally
            {
                Marshal.FreeCoTaskMem(p);
            }
        }
        finally
        {
            Marshal.ReleaseComObject(cfg);
        }
    }

    private static string SetOne(string deviceId, ushort bits, ushort valid, bool isFloat)
    {
        IPolicyConfig cfg = Create();
        byte[] raw = Build(bits, valid, isFloat);
        IntPtr p = Marshal.AllocHGlobal(raw.Length);
        try
        {
            Marshal.Copy(raw, 0, p, raw.Length);
            int hr = cfg.SetDeviceFormat(deviceId, p, IntPtr.Zero);
            if (hr != 0) return "SetDeviceFormat failed 0x" + hr.ToString("X8");
        }
        finally
        {
            Marshal.FreeHGlobal(p);
            Marshal.ReleaseComObject(cfg);
        }
        return Get(deviceId);
    }

    public static string SetCanonical(string deviceId)
    {
        string current = Get(deviceId);
        if (IsCanonical(current)) return current;
        // Prefer float32; fall back to PCM16/24 when the audio service refuses
        // a float device format for a microphone endpoint.
        string r = SetOne(deviceId, 32, 32, true);
        if (IsCanonical(r)) return r;
        r = SetOne(deviceId, 16, 16, false);
        if (IsCanonical(r)) return r;
        r = SetOne(deviceId, 24, 24, false);
        return r;
    }

    public static bool IsCanonical(string s)
    {
        if (s == null) return false;
        int rate = 0, ch = 0, p;
        p = s.IndexOf("rate=");
        if (p < 0) return false;
        p += 5;
        while (p < s.Length && s[p] >= '0' && s[p] <= '9')
        {
            rate = rate * 10 + (s[p] - '0');
            p++;
        }
        p = s.IndexOf(" ch=");
        if (p < 0) return false;
        p += 4;
        while (p < s.Length && s[p] >= '0' && s[p] <= '9')
        {
            ch = ch * 10 + (s[p] - '0');
            p++;
        }
        if (!(rate == 44100 || rate == 48000 || rate == 96000)) return false;
        if (!(ch == 2 || ch == 8)) return false;
        if (s.Contains(" container=32 valid=32 type=float")) return true;
        if (s.Contains(" container=16 valid=16 type=pcm")) return true;
        if (s.Contains(" container=24 valid=24 type=pcm")) return true;
        if (s.Contains(" container=32 ") && s.EndsWith(" type=pcm"))
        {
            int v = 0;
            p = s.IndexOf("valid=");
            if (p < 0) return false;
            p += 6;
            while (p < s.Length && s[p] >= '0' && s[p] <= '9')
            {
                v = v * 10 + (s[p] - '0');
                p++;
            }
            return v >= 8 && v <= 32;
        }
        return false;
    }
}
'@

function Get-AuraCaptureEndpointKey {
    $root = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture'
    foreach ($k in @(Get-ChildItem $root -ErrorAction SilentlyContinue)) {
        $desc = (Get-ItemProperty -Path (Join-Path $k.PSPath 'Properties') -ErrorAction SilentlyContinue).'{b3f8fa53-0004-438e-9003-51a46e139bfc},6'
        if ($desc -notlike '*AuraVAIO*') { continue }
        # 换驱动/Cleanup 后旧节点的端点键会短暂保留（DeviceState 仍为 1），
        # 优先只认活动端点，避免把格式写到一个已移除的设备上。
        $state = (Get-ItemProperty -Path $k.PSPath -ErrorAction SilentlyContinue).DeviceState
        if ($null -ne $state -and $state -ne 1) { continue }
        return $k
    }
    return $null
}

function Get-AuraCaptureFormatRaw {
    $k = Get-AuraCaptureEndpointKey
    if (-not $k) { return $null }
    $raw = (Get-ItemProperty -Path (Join-Path $k.PSPath 'Properties') -ErrorAction SilentlyContinue).'{f19f064d-082c-4e27-bc73-6882a1bb8e4c},0'
    if (-not $raw -or $raw.Length -lt 26) { return $null }
    # 属性存储里的 REG_BINARY 带 8 字节 PROPVARIANT 头（41 00 00 00 01 00 00 00），
    # WAVEFORMATEX 从偏移 8 开始；不剥掉会把 tag 读成 0x41。
    if ($raw[0] -eq 0x41 -and $raw[1] -eq 0 -and $raw[2] -eq 0 -and $raw[3] -eq 0) {
        return [byte[]]($raw[8..($raw.Length - 1)])
    }
    return [byte[]]$raw
}

function Get-AuraCaptureFormatSummary {
    $raw = Get-AuraCaptureFormatRaw
    if (-not $raw -or $raw.Length -lt 18) { return '<无捕获端点>' }
    if (-not ('AuraCaptureFormat' -as [type])) { Add-Type -TypeDefinition $AuraCaptureFormatCs -Language CSharp }
    return [AuraCaptureFormat]::Describe([byte[]]$raw)
}

function Set-VaioCaptureFormat {
    if (-not ('AuraCaptureFormat' -as [type])) { Add-Type -TypeDefinition $AuraCaptureFormatCs -Language CSharp }
    $k = $null
    for ($i = 0; $i -lt 15 -and -not $k; $i++) {
        $k = Get-AuraCaptureEndpointKey
        if (-not $k) { Start-Sleep -Seconds 1 }
    }
    if (-not $k) {
        Write-Log "WARN: AuraVAIO capture endpoint not found; skipped format correction."
        return $false
    }
    $id = '{0.0.1.00000000}.' + $k.PSChildName
    $before = [AuraCaptureFormat]::Get($id)
    if ([AuraCaptureFormat]::IsCanonical($before)) {
        Write-Log "Capture endpoint format already canonical: $before"
        return $true
    }
    $after = [AuraCaptureFormat]::SetCanonical($id)
    if ([AuraCaptureFormat]::IsCanonical($after)) {
        Write-Log "Capture endpoint format corrected: $before -> $after"
        return $true
    }
    Write-Log "WARN: capture format correction did not stick: $before -> $after"
    return $false
}
Write-Log "AuraVAIO $Action | $Root"

if ($Action -eq 'status') {
    Write-Log "  INF/CAT/SYS present : $(Test-DriverFiles)"
    Write-Log "  devcon.exe present  : $(Test-Path $Devcon)"
    Write-Log "  administrator       : $(Test-Admin)"
    Write-Log "  testsigning         : $(Get-TestSigning)"
    $devs = @(Get-VaioDevices)
    Write-Log "  installed devices   : $($devs.Count)"
    try {
        $capFmt = Get-AuraCaptureFormatSummary
        Write-Log "  capture format      : $capFmt"
        if ($capFmt -eq '<无捕获端点>') {
            Write-Log "WARN: capture endpoint not found yet; retry -Action status after the device settles."
        } elseif (-not [AuraCaptureFormat]::IsCanonical($capFmt)) {
            Write-Log "WARN: capture endpoint should be 44.1/48/96k with 2/8ch (float32 or supported PCM); re-run -Action install to correct it."
        }
    } catch {
        Write-Log "WARN: cannot read capture endpoint format: $_"
    }
    exit 0
}

if (-not (Test-Admin)) {
    Write-Log 'ERROR: run this script as Administrator (install/uninstall).'
    exit 2
}
# INS-38: only install needs the shipped .inf/.cat/.sys. Uninstall removes
# the already-published package by name and the device node by hardware ID,
# so a damaged or incomplete driver folder must not make the driver
# un-removable (it used to exit 4 here before even trying).
if ($Action -eq 'install' -and -not (Test-DriverFiles)) { exit 4 }

if ($Action -eq 'install') {
    if (-not $SkipSignCheck -and -not (Get-TestSigning)) {
        Show-SignGuide
        Write-Log 'Stopped: enable test-signing mode and reboot, then run -Action install again.'
        exit 3
    }
    Install-TestCertificate
    Remove-DevconDevices   # clean stale node, matches the DRV convention
    # INS-29: delete staged package(s) BEFORE add-driver, or a
    # re-signed repair package is skipped by package identity and
    # the old unsigned .cat survives. Failure is fatal: continuing
    # would report success while the broken package stays staged.
    if (-not (Remove-StagedVaioPackages)) {
        Write-Log 'ERROR: could not delete the previously staged driver package;'
        Write-Log '       refusing to install over it (stale .cat would survive).'
        exit 5
    }

    & $PnpUtil /add-driver $Inf /install 2>&1 | ForEach-Object { Write-Log "  pnputil: $_" }
    if ($LASTEXITCODE -ne 0) {
        # pnputil exits 259 (ERROR_NO_MORE_ITEMS) when the package
        # is already staged and no device needs (re)installing --
        # the normal state on a repair install with the driver
        # already current (hit on vm-win10 2026-11-14: pnputil had
        # published the INF and updated the device, yet exited 259
        # and the wizard reported "VAIO driver install failed").
        # Judge by the resulting system state (device present), not
        # the exit code alone; same doctrine as the devcon verdict
        # below.
        if ($LASTEXITCODE -eq 259 -and @(Get-VaioDevices).Count -gt 0) {
            Write-Log 'pnputil reported nothing to do (exit 259) and the VAIO'
            Write-Log '      device is present: the current driver is already'
            Write-Log '      installed. Continuing.'
        } else {
            Write-Log "ERROR: pnputil failed (exit $LASTEXITCODE)."
            exit 5
        }
    }
    if (-not (Test-Path $Devcon)) {
        Write-Log 'WARN: devcon.exe missing. The package is in DriverStore but the'
        Write-Log '      root-enumerated device node was NOT created. Put the WDK'
        Write-Log '      devcon.exe into this folder and re-run -Action install.'
        exit 7
    }
    $devconOut = & $Devcon install $Inf $HwId 2>&1
    $devconCode = $LASTEXITCODE
    $devconOut | ForEach-Object { Write-Log "  devcon: $_" }
    if ($devconCode -ne 0) {
        # devcon exits 1 when the install succeeded but a reboot is
        # required -- classically because the previously installed
        # driver image is still loaded (pended for deletion after
        # uninstall) and cannot unload until reboot. setupapi then
        # reports ERROR_SUCCESS_REBOOT_REQUIRED while devcon itself
        # prints "Drivers installed successfully" yet returns 1.
        # Judge by the resulting system state, not the exit code
        # alone (same approach as the dev script install_driver.ps1,
        # which counts device nodes after devcon).
        # INS-39: do not rely on the English success string alone
        # (localized devcon output). We removed the old node before
        # pnputil, so a present device after devcon install means
        # the node was (re)created; exit 1 then is reboot-required.
        $devconOk = [bool]($devconOut | Select-String -SimpleMatch 'Drivers installed successfully')
        $devsNow = @(Get-VaioDevices)
        if ($devconCode -eq 1 -and $devsNow.Count -gt 0) {
            Write-Log 'Installed. NOTE: the previous driver is still loaded in memory,'
            Write-Log '      so a REBOOT is required before the new driver takes effect.'
            Write-Log '      (devcon exit 1 here means reboot-required, not failure.)'
            Set-VaioCaptureFormat | Out-Null
            exit 8
        }
        Write-Log "ERROR: devcon install failed (exit $devconCode)."
        exit 6
    }
    Set-VaioCaptureFormat | Out-Null
    Write-Log 'Done. Check Device Manager / Windows Sound settings for AuraVAIO.'
    exit 0
}

if ($Action -eq 'uninstall') {
    Remove-DevconDevices
    # Delete staged packages via the shared helper (INS-29): the
    # same enumeration install uses before add-driver.
    $pkgDeleteFailed = -not (Remove-StagedVaioPackages)

    if ($RemoveTestCert) {
        $thumb = $null
        if (Test-Path $Cert) {
            try {
                $x = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2
                $x.Import($Cert)
                $thumb = $x.Thumbprint
            } catch {
                Write-Log "WARN: cannot read test certificate: $_"
            }
        }
        if ($thumb) {
            foreach ($store in @('Root', 'TrustedPublisher', 'My')) {
                & "$env:SystemRoot\System32\certutil.exe" -delstore $store $thumb 2>&1 |
                    ForEach-Object { Write-Log "  certutil($store): $_" }
            }
            Write-Log 'Test certificate removed from Root / TrustedPublisher / My.'
        } else {
            Write-Log 'WARN: no certificate thumbprint available; skipped cert cleanup.'
        }
    }
    # If the service entry survives package deletion, the loaded
    # driver image is pended for deletion and stays in memory until
    # reboot; a reinstall before that reboot lands in the
    # reboot-required state (install exit 8). Say so in the log.
    $svcLeft = Get-CimInstance Win32_SystemDriver -Filter "Name='AuraVaioDriver'" -ErrorAction SilentlyContinue
    $devsLeft = @(Get-VaioDevices)
    if ($svcLeft -or $devsLeft.Count -gt 0 -or $script:VaioRemovePended) {
        Write-Log 'NOTE: the loaded AuraVaioDriver is still in memory (pended for deletion).'
        Write-Log '      It unloads on REBOOT; reinstalling before a reboot will report'
        Write-Log '      "installed, reboot required" (exit 8) instead of a plain success.'
    }

    if ($pkgDeleteFailed) {
        # INS-38: a package left in the DriverStore is a failed uninstall,
        # not a warning. The App and the wizard judge by exit code; exit 0
        # here used to report a still-staged package as removed.
        Write-Log 'ERROR: device node removed, but one or more DriverStore packages could not be deleted (see WARN lines above).'
        Write-Log '       Re-run -Action uninstall after a reboot (the package may be held by the loaded driver image).'
        exit 9
    }
    if ($svcLeft -or $devsLeft.Count -gt 0 -or $script:VaioRemovePended) {
        # Removal is staged, but the loaded driver image / device node only
        # goes away on reboot. Exit 8 lets the App and wizard show the
        # reboot-required state instead of reporting a plain success.
        Write-Log 'Done. Device node and DriverStore package removed; REBOOT required to unload the old driver image.'
        exit 8
    }
    Write-Log 'Done. Device node and DriverStore package removed.'
    exit 0
}
