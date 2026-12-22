<#
.SYNOPSIS
  AuraVAIO 驱动装载 / 卸载 / 状态查询（Phase 4 验收 ①：设备管理器识别 AuraVAIO）。

.DESCRIPTION
  双轨支持：-Track modern（WDK 28000，Win10 1809+/Win11）| legacy（EWDK 19041，Win7/8/8.1）。
  产物目录随轨取：modern → .\modern\x64\<Config>\AuraVaioDriver\，
  legacy → .\legacy\x64\<Config>\AuraVaioDriverLegacy\。

  为什么需要脚本而不是一条 pnputil：AuraVAIO 是 **root 枚举** 的软件设备（无硬件），
  pnputil 只把驱动包装进 DriverStore，**不会**创建设备节点；还需要 devcon
  显式创建 `Root\AuraVAIO` 才会触发 AddDevice/StartDevice。

  -Action status    只读体检（默认）：包是否存在、测试签名开关、已装设备、证书。
  -Action install   需管理员：可选测试签名 → 幂等清理 → pnputil 入栈 → devcon 建节点 → 复验。
  -Action uninstall 需管理员：移除全部设备节点 + 从 DriverStore 删除全部同名驱动包。
  -Action cleanup   需管理员：把环境收敛到「1 个 MEDIA 节点 + 1 份在用驱动包」，
                    移除重复安装残留的备用 ID 节点与陈旧 oem 包；不卸载驱动。
  -DryRun           预演：只打印将移除的节点 / 驱动包清单，不做任何改动
                    （对 install / uninstall / cleanup 有效）。

  幂等口径（2026-11-09）：INF 同时声明 `Root\AuraVAIO`（主）与
  `Root\AuraVaioDriver`（备）两个硬件 ID；`devcon install` 返回非零时节点**可能
  已经建好**，旧逻辑直接 fallback 就会造出第二个节点。现在安装前清理改为
  按硬件 ID 全量枚举 + 精确移除（不解析 devcon 输出文本），fallback 只在
  「节点数仍为 0」时发生，安装结束后再收敛一次。验收判据：MEDIA 节点数 == 1。

  安全口径：install / uninstall / cleanup 都需要管理员，并且会明确告知将要执行的动作；
  脚本**不会**替你重启机器——需要重启时会打印命令后停止。

.EXAMPLE
  # 只读体检（任何权限）
  .\install_driver.ps1

.EXAMPLE
  # 以管理员身份安装 modern 轨（未签名 → 先测试签名，需已开 testsigning 并重启过）
  Start-Process powershell -Verb RunAs -ArgumentList '-NoExit','-File',"$PWD\install_driver.ps1",'-Action','install'

.EXAMPLE
# 卸载并清理测试证书
.\install_driver.ps1 -Action uninstall -RemoveTestCert

.EXAMPLE
  # 只读预演清理计划（不改动系统）
  .\install_driver.ps1 -Action cleanup -DryRun

.EXAMPLE
  # 实跑收敛：移除重复节点与陈旧驱动包，保留一套可用驱动
  .\install_driver.ps1 -Action cleanup
#>
param(
    [ValidateSet('modern', 'legacy')] [string]$Track  = 'modern',
    [ValidateSet('Debug', 'Release')] [string]$Config = 'Debug',
    [ValidateSet('status', 'install', 'uninstall', 'cleanup')] [string]$Action = 'status',

    # install: 跳过测试签名步骤，直接把包交给 PnP（包必须已可信签名）
    [switch]$SkipSign,

    # 生成/复用测试证书时使用的主题名
    [string]$CertSubject = 'CN=AuraDSP Project',

    # uninstall: 顺带删除上面那张测试证书（含 Root / TrustedPublisher 两份）
    [switch]$RemoveTestCert,

    # 预演：只列出将移除的节点 / 驱动包，不做任何改动
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

#=============================================================================
# 环境
#=============================================================================

$IsAdmin = ([Security.Principal.WindowsPrincipal] `
            [Security.Principal.WindowsIdentity]::GetCurrent()
           ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

$Root = $PSScriptRoot

$PackageDir = if ($Track -eq 'modern') {
    Join-Path $Root "modern\x64\$Config\AuraVaioDriver"
} else {
    Join-Path $Root "legacy\x64\$Config\AuraVaioDriverLegacy"
}
$InfPath  = Join-Path $PackageDir 'AuraVaioDriver.inf'
$SysPath  = Join-Path $PackageDir 'AuraVaioDriver.sys'
$CatPath  = Join-Path $PackageDir 'auravaiodriver.cat'

# devcon 是创建 root 枚举设备节点的标准工具；WDK 会把它放在 Tools 下的版本目录里。
# 顺带排查几个历史位置（10.0.28000.0 / x64 / amd64）。
function Find-Devcon {
    # [RV22 C-07] 显式指定真优先（注释与实现对齐）；设了但无效要明示。
    if ($env:AURADSP_DEVCON) {
        if (Test-Path $env:AURADSP_DEVCON) { return $env:AURADSP_DEVCON }
        Write-Warning "AURADSP_DEVCON 指向不存在的路径，忽略: $env:AURADSP_DEVCON"
    }
    $candidates = @(
        (Join-Path $PackageDir 'devcon.exe'),
        (Join-Path $Root 'devcon.exe'),
        "${env:ProgramFiles(x86)}\Windows Kits\10\Tools\x64\devcon.exe",
        "${env:ProgramFiles(x86)}\Windows Kits\10\Tools\amd64\devcon.exe"
    )
    foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
    # 版本目录递归枚举降序取最新（同 Find-SignTool 口径，不写死版本）。
    $toolsRoot = "${env:ProgramFiles(x86)}\Windows Kits\10\Tools"
    if (Test-Path $toolsRoot) {
        $hit = Get-ChildItem $toolsRoot -Filter 'devcon.exe' -Recurse -ErrorAction SilentlyContinue |
               Where-Object { $_.FullName -match '\\x64\\' } |
               Sort-Object FullName -Descending | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    $cmd = Get-Command devcon.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    # 兜底：驱动目录树内随包分发的 devcon.exe（不硬编码某台机器的盘符）
    $localHit = Get-ChildItem -Path $Root -Filter 'devcon.exe' -Recurse -ErrorAction SilentlyContinue |
                Select-Object -First 1
    if ($localHit) { return $localHit.FullName }
    return $null
}

function Find-SignTool {
    $binRoot = "${env:ProgramFiles(x86)}\Windows Kits\10\bin"
    if (-not (Test-Path $binRoot)) { return $null }
    $hit = Get-ChildItem $binRoot -Filter 'signtool.exe' -Recurse -ErrorAction SilentlyContinue |
           Where-Object { $_.FullName -match '\\x64\\' } |
           Sort-Object FullName -Descending | Select-Object -First 1
    return $hit.FullName
}

# 设备节点使用的硬件 ID 必须与 INF 的 [Manufacturer] 段一致。
$HwId       = 'Root\AuraVAIO'
$HwIdAlt    = 'Root\AuraVaioDriver'
$DeviceName = 'AuraVAIO*'

#=============================================================================
# 设备节点 / DriverStore 枚举与收敛（不解析 devcon 输出文本）
#=============================================================================

function Get-AuraMediaNodes {
    # 只认两个硬件 ID；同名但不属于本驱动的 MEDIA 设备不会被误判。
    $all = @(Get-PnpDevice -Class MEDIA -ErrorAction SilentlyContinue)
    $result = @()
    foreach ($d in $all) {
        $hw = @((Get-PnpDeviceProperty -InstanceId $d.InstanceId `
                    -KeyName 'DEVPKEY_Device_HardwareIds' -ErrorAction SilentlyContinue).Data)
        $matched = @($hw | Where-Object { $_ -eq $HwId -or $_ -eq $HwIdAlt } | Select-Object -First 1)
        if ($matched.Count -gt 0) {
            $result += [pscustomobject]@{
                InstanceId   = $d.InstanceId
                HardwareId   = $matched[0]
                Status       = $d.Status
                FriendlyName = $d.FriendlyName
            }
        }
    }
    return $result
}

function Get-AuraDriverPackages {
    # 解析 pnputil /enum-drivers，兼容中英文键名；每次 add-driver 都会留一份 oem 包。
    $out = & "$env:SystemRoot\System32\pnputil.exe" /enum-drivers 2>&1 | Out-String
    $blocks = [regex]::Split($out, "(?=发布名称\s*:|Published Name\s*:)")
    $result = @()
    foreach ($b in $blocks) {
        if ($b -notmatch 'auravaiodriver\.inf') { continue }
        $pub = ([regex]::Match($b, '(?:发布名称|Published Name)\s*:\s*(\S+)')).Groups[1].Value
        $ver = ([regex]::Match($b, '(?:驱动程序版本|Driver Version)\s*:\s*([^\r\n]+)')).Groups[1].Value.Trim()
        if ($pub) {
            $result += [pscustomobject]@{ PublishedName = $pub; DriverVersion = $ver }
        }
    }
    return $result
}

function Get-AuraInUseInf {
    param([object[]]$Nodes)
    $names = @()
    foreach ($n in @($Nodes)) {
        $v = (Get-PnpDeviceProperty -InstanceId $n.InstanceId `
                -KeyName 'DEVPKEY_Device_DriverInfPath' -ErrorAction SilentlyContinue).Data
        if ($v) { $names += @($v)[0] }
    }
    return @($names | Select-Object -Unique)
}

function Remove-AuraNode {
    param([string]$InstanceId, [string]$HardwareId)
    # Win10 1809+ 支持按实例 ID 精确移除，比 devcon remove <HWID> 更精确。
    $out = & "$env:SystemRoot\System32\pnputil.exe" /remove-device $InstanceId 2>&1 | Out-String
    if ($LASTEXITCODE -eq 0) { return $true }
    Write-Host ("    pnputil 返回 {0}：{1}" -f $LASTEXITCODE, $out.Trim()) -ForegroundColor Yellow
    $devcon = Find-Devcon
    if ($devcon) {
        & $devcon remove $HardwareId 2>&1 | ForEach-Object { Write-Host "    $_" }
        return $true
    }
    return $false
}

function Invoke-Cleanup {
    param(
        [switch]$All,      # 完全清理：0 节点 / 0 包（install、uninstall 用）
        [switch]$Preview   # 只打印计划，不改动系统
    )
    if (-not $IsAdmin -and -not $Preview) {
        throw 'cleanup / install / uninstall 需要管理员权限，请提权后重跑。'
    }

    $nodes = @(Get-AuraMediaNodes)
    $pkgs  = @(Get-AuraDriverPackages)
    Write-Host ''
    Write-Host ("[清理] 当前：MEDIA 节点 {0} 个 / DriverStore 同名包 {1} 个" -f $nodes.Count, $pkgs.Count) -ForegroundColor Cyan

    # 收敛模式保留主 HWID 的节点 + 它正在用的 INF；完全清理模式什么都不留。
    $keepNode = $null
    $keepPkgs = @()
    if (-not $All) {
        $primary = @($nodes | Where-Object { $_.HardwareId -eq $HwId } | Select-Object -First 1)
        if ($primary.Count -gt 0) { $keepNode = $primary[0] }
        elseif ($nodes.Count -gt 0) { $keepNode = $nodes[0] }
        if ($keepNode) { $keepPkgs = @(Get-AuraInUseInf -Nodes @($keepNode)) }
        if ($keepPkgs.Count -eq 0 -and $pkgs.Count -gt 0) {
            $keepPkgs = @(($pkgs | Sort-Object DriverVersion -Descending | Select-Object -First 1).PublishedName)
        }
    }

    $removeNodes = @($nodes | Where-Object { -not $keepNode -or $_.InstanceId -ne $keepNode.InstanceId })
    $removePkgs  = @($pkgs  | Where-Object { $keepPkgs -notcontains $_.PublishedName })

    Write-Host ("  保留节点  : {0}" -f $(if ($keepNode) { "$($keepNode.InstanceId) [$($keepNode.HardwareId)]" } else { '（无，完全清理）' }))
    Write-Host ("  保留驱动包: {0}" -f $(if ($keepPkgs.Count -gt 0) { $keepPkgs -join ', ' } else { '（无，完全清理）' }))
    Write-Host ("  将移除    : 节点 {0} 个 / 驱动包 {1} 个" -f $removeNodes.Count, $removePkgs.Count)
    foreach ($n in $removeNodes) { Write-Host ("    NODE  {0}  [{1}]" -f $n.InstanceId, $n.HardwareId) }
    foreach ($p in $removePkgs)  { Write-Host ("    PKG   {0}  ({1})" -f $p.PublishedName, $p.DriverVersion) }

    if ($Preview) {
        Write-Host '  [预演] 未做任何改动。' -ForegroundColor Yellow
        return $true
    }

    $failed = 0
    foreach ($n in $removeNodes) {
        Write-Host ("  移除节点 {0} ..." -f $n.InstanceId)
        if (-not (Remove-AuraNode -InstanceId $n.InstanceId -HardwareId $n.HardwareId)) { $failed++ }
    }
    foreach ($p in $removePkgs) {
        Write-Host ("  删除驱动包 {0} ..." -f $p.PublishedName)
        & "$env:SystemRoot\System32\pnputil.exe" /delete-driver $p.PublishedName /uninstall /force 2>&1 |
            ForEach-Object { Write-Host "    $_" }
    }

    Start-Sleep -Seconds 1
    $afterNodes = @(Get-AuraMediaNodes)
    $afterPkgs  = @(Get-AuraDriverPackages)
    Write-Host ("[清理后] MEDIA 节点 {0} 个 / DriverStore 同名包 {1} 个，移除失败 {2} 项" -f `
                $afterNodes.Count, $afterPkgs.Count, $failed) -ForegroundColor Cyan
    # WIN-24：返回达标与否，install 据此拦截（同版本先未签名后
    # 补签会被 DriverStore 判已存在跳过暂存，清理未达标继续装
    # 只会续用旧未签名 .cat）。
    if ($All) {
        if ($afterNodes.Count -eq 0 -and $afterPkgs.Count -eq 0) {
            Write-Host '  完全清理达标（0 节点 / 0 包）。' -ForegroundColor Green
            return $true
        }
        Write-Host '  未完全清空（部分包可能被系统占用，见上方 pnputil 输出）。' -ForegroundColor Yellow
        return $false
    }
    if ($afterNodes.Count -eq 1) {
        Write-Host '  收敛达标：MEDIA 节点数 == 1。' -ForegroundColor Green
        return $true
    }
    Write-Host ("  未达标：MEDIA 节点数 {0}，期望 1。" -f $afterNodes.Count) -ForegroundColor Yellow
    return $false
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

function Set-AuraCaptureFormat {
    if (-not ('AuraCaptureFormat' -as [type])) { Add-Type -TypeDefinition $AuraCaptureFormatCs -Language CSharp }
    $k = $null
    for ($i = 0; $i -lt 15 -and -not $k; $i++) {
        $k = Get-AuraCaptureEndpointKey
        if (-not $k) { Start-Sleep -Seconds 1 }
    }
    if (-not $k) {
        Write-Host '  WARN: 未找到 AuraVAIO 捕获端点，跳过设备格式校正' -ForegroundColor Yellow
        return $false
    }
    $id = '{0.0.1.00000000}.' + $k.PSChildName
    $before = [AuraCaptureFormat]::Get($id)
    if ([AuraCaptureFormat]::IsCanonical($before)) {
        Write-Host "  捕获端点格式已符合规范：$before" -ForegroundColor Green
        return $true
    }
    $after = [AuraCaptureFormat]::SetCanonical($id)
    if ([AuraCaptureFormat]::IsCanonical($after)) {
        Write-Host "  捕获端点格式已校正：$before -> $after" -ForegroundColor Green
        return $true
    }
    Write-Host "  WARN: 捕获端点格式校正未生效：$before -> $after" -ForegroundColor Yellow
    return $false
}
#=============================================================================
# 只读体检
#=============================================================================

function Show-Status {
    Write-Host ''
    Write-Host '=========== AuraVAIO 装载状态体检 ===========' -ForegroundColor Cyan

    Write-Host ''
    Write-Host "[1] 驱动包（Track=$Track / Config=$Config）"
    foreach ($pair in @(
        @('INF', $InfPath), @('SYS', $SysPath), @('CAT', $CatPath)
    )) {
        $name, $p = $pair
        if (Test-Path $p) {
            $f = Get-Item $p
            Write-Host ("  {0,-4} OK   {1,10:N0} B  {2}" -f $name, $f.Length, $p) -ForegroundColor Green
        } else {
            Write-Host ("  {0,-4} 缺失 {1}" -f $name, $p) -ForegroundColor Red
        }
    }
    if (-not (Test-Path $InfPath)) {
        Write-Host "  → 先构建：.\build_drivers.ps1 -Track $Track -Config $Config" -ForegroundColor Yellow
    }
    if (Test-Path $CatPath) {
        $sig = Get-AuthenticodeSignature $CatPath
        if ($sig.SignerCertificate) {
            Write-Host ("  CAT 签名者: {0} [{1}]" -f $sig.SignerCertificate.Subject, $sig.Status) -ForegroundColor Green
        } else {
            Write-Host '  CAT 无签名者（裸目录，安装将 Code 52）' -ForegroundColor Red
        }
    }

    Write-Host ''
    Write-Host '[2] 权限'
    Write-Host ("  当前会话管理员: {0}" -f $IsAdmin) -ForegroundColor $(if ($IsAdmin) { 'Green' } else { 'Yellow' })
    if (-not $IsAdmin) {
        Write-Host '  → install / uninstall 需要提权运行本脚本' -ForegroundColor Yellow
    }

    Write-Host ''
    Write-Host '[3] 测试签名开关（未签名 .sys 必须开）'
    if ($IsAdmin) {
        $bcd = & "$env:SystemRoot\System32\bcdedit.exe" /enum '{current}' 2>&1
        $ts  = $bcd | Select-String -Pattern '^\s*testsigning\s+(\S+)'
        if ($ts) {
            $v = $ts.Matches[0].Groups[1].Value
            Write-Host ("  testsigning = {0}" -f $v) -ForegroundColor $(if ($v -eq 'Yes') { 'Green' } else { 'Yellow' })
        } else {
            Write-Host '  testsigning = <未设置>（等同 No）' -ForegroundColor Yellow
        }
    } else {
        Write-Host '  需管理员才能读 bcdedit' -ForegroundColor DarkGray
    }

    Write-Host ''
    Write-Host '[4] 已安装的 MEDIA 设备节点（按硬件 ID 精确匹配）'
    $nodes = @(Get-AuraMediaNodes)
    if ($nodes.Count -eq 0) {
        Write-Host '  （未发现 AuraVAIO 设备节点）' -ForegroundColor Yellow
    } else {
        $nodes | Select-Object Status, HardwareId, InstanceId | Format-Table -AutoSize | Out-String | Write-Host
    }
    if ($nodes.Count -eq 1) {
        Write-Host '  → 验收判据：MEDIA 节点数 == 1，通过' -ForegroundColor Green
    } else {
        Write-Host ("  → 验收判据：MEDIA 节点数 == 1，当前 {0} 个（重复安装残留，跑 -Action cleanup 收敛）" -f $nodes.Count) -ForegroundColor Yellow
    }

    Write-Host ''
    Write-Host '[5] DriverStore 中的同名驱动包'
    $pkgs = @(Get-AuraDriverPackages)
    Write-Host ("  auravaiodriver.inf 共 {0} 份：{1}" -f $pkgs.Count,
        $(if ($pkgs.Count -gt 0) { ($pkgs | ForEach-Object { $_.PublishedName }) -join ', ' } else { '（无）' }))
    if ($pkgs.Count -gt 1) {
        Write-Host '  → 存在历次安装残留的旧包，跑 -Action cleanup 收敛到 1 份' -ForegroundColor Yellow
    }

    Write-Host ''
    Write-Host '[6] 音频端点（验收 ①：出现在输出设备列表）'
    try {
        $eps = @(Get-PnpDevice -Class AudioEndpoint -Status OK -ErrorAction SilentlyContinue)
        # 端点名形如「扬声器 (AuraVAIO Virtual Audio Device)」，必须用包含匹配；
        # 旧写法 -like 'AuraVAIO*' 永远匹配不到，会报出「0 个」的假阴性。
        $mine = @($eps | Where-Object { $_.FriendlyName -like '*AuraVAIO*' })
        Write-Host ("  本机 OK 音频端点共 {0} 个；名称含 AuraVAIO 的 {1} 个" -f $eps.Count, $mine.Count)
        Write-Host '  → 每个 MEDIA 节点派生 1 个扬声器 + 1 个麦克风端点；端点数 ≈ 节点数 × 2' -ForegroundColor DarkGray
        if ($mine.Count -gt 0) { $mine | Select-Object FriendlyName, InstanceId | Format-Table -AutoSize | Out-String | Write-Host }
    } catch {
        Write-Host "  枚举音频端点失败: $($_.Exception.Message)" -ForegroundColor Yellow
    }

    Write-Host ''
    Write-Host '[7] 捕获端点设备格式（WIN-21：44.1/48/96k、2/8ch，float32 或受支持 PCM）'
    try {
        $capFmt = Get-AuraCaptureFormatSummary
        Write-Host ("  {0}" -f $capFmt)
        if ($capFmt -eq '<无捕获端点>') {
            Write-Host '  → 捕获端点尚未就绪（刚安装时偶发，稍后重跑 status）' -ForegroundColor Yellow
        } elseif ([AuraCaptureFormat]::IsCanonical($capFmt)) {
            Write-Host '  → 采样率/声道已锁定，位深受支持；读端按几何换算' -ForegroundColor Green
        } else {
            Write-Host '  → 与捕获 pin 的 48k/2ch 锁定不一致：重跑 -Action install 自动校正；' -ForegroundColor Yellow
            Write-Host '     或 tools\vaio_set_format.exe set AuraVAIO 48000 2 32 32 float capture' -ForegroundColor Yellow
        }
    } catch {
        Write-Host "  读取捕获端点格式失败: $($_.Exception.Message)" -ForegroundColor Yellow
    }

    Write-Host ''
    Write-Host '=============================================' -ForegroundColor Cyan
    Write-Host ''
}

#=============================================================================
# 测试签名
#=============================================================================

function New-TestSignature {
    param([string]$SignTool)

    Write-Host ''
    Write-Host '[签名] 未签名驱动需要测试签名 + testsigning 开关' -ForegroundColor Cyan

    # 复用已存在的证书，避免每次 install 都堆一张。
    $cert = Get-ChildItem Cert:\LocalMachine\My |
            Where-Object { $_.Subject -eq $CertSubject } |
            Sort-Object NotAfter -Descending | Select-Object -First 1

    if (-not $cert) {
        Write-Host "  生成自签名测试证书 $CertSubject"
        $cert = New-SelfSignedCertificate `
                    -Type CodeSigningCert `
                    -Subject $CertSubject `
                    -CertStoreLocation 'Cert:\LocalMachine\My' `
                    -KeyUsage DigitalSignature `
                    -KeyLength 2048 `
                    -NotAfter (Get-Date).AddYears(3) `
                    # -Type CodeSigningCert 已带 1.3.6.1.5.5.7.3.3；再写一份会生成
                    # 重复 EKU（2.5.29.37=code,code）。
    } else {
        Write-Host "  复用已有证书: $($cert.Thumbprint)"
    }

    # Root：让链可信；TrustedPublisher：让 PnP 不再弹「是否信任此发布者」。
    foreach ($store in 'Root', 'TrustedPublisher') {
        $target = "Cert:\LocalMachine\$store"
        $already = Get-ChildItem $target | Where-Object { $_.Thumbprint -eq $cert.Thumbprint }
        if (-not $already) {
            Write-Host "  导入 $store"
            $tmp = Join-Path $env:TEMP "aura_test_$($cert.Thumbprint).cer"
            Export-Certificate -Cert $cert -FilePath $tmp | Out-Null
            Import-Certificate -FilePath $tmp -CertStoreLocation $target | Out-Null
            Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        }
    }

    Write-Host "  签名 $CatPath"
    # 新版 signtool 的 /sha1（不加 /sm）只搜 CurrentUser\My，选不到
    # LocalMachine\My 里的测试证书 → "No certificates were found"。
    # 显式指定机器存储后 /sha1 才能按指纹命中。
    & $SignTool sign /v /fd SHA256 /sm /s My /sha1 $cert.Thumbprint $CatPath
    if ($LASTEXITCODE -ne 0) { throw "signtool 签名失败 (exit $LASTEXITCODE)" }
    # WIN-24：签后验签名者（裸 .cat 曾致 Code 52）。
    $sig = Get-AuthenticodeSignature $CatPath
    if (-not $sig.SignerCertificate -or
        $sig.SignerCertificate.Thumbprint -ne $cert.Thumbprint) {
        throw ".cat 签名者校验失败：$($sig.Status)"
    }
    Write-Host "  .cat 签名者 OK: $($sig.SignerCertificate.Subject)" -ForegroundColor Green

    # testsigning 未开时给命令但**不擅自改启动配置**。
    $bcd = & "$env:SystemRoot\System32\bcdedit.exe" /enum '{current}' 2>&1
    $ts  = $bcd | Select-String -Pattern '^\s*testsigning\s+Yes'
    if (-not $ts) {
        Write-Host ''
        Write-Host '  !! testsigning 未开启，驱动无法加载。请手动执行后重启：' -ForegroundColor Yellow
        Write-Host '       bcdedit /set testsigning on' -ForegroundColor Yellow
        Write-Host '       shutdown /r /t 0' -ForegroundColor Yellow
        Write-Host '  （脚本不代改启动配置，也不代重启）' -ForegroundColor DarkGray
        return $false
    }
    return $true
}

#=============================================================================
# install
#=============================================================================

function Invoke-Install {
    if (-not $IsAdmin -and -not $DryRun) { throw 'install 需要管理员权限，请以管理员身份重跑本脚本。' }
    if (-not $DryRun -and -not (Test-Path $InfPath)) { throw "找不到 INF: $InfPath（先构建）" }

    $devcon = Find-Devcon
    $signtool = Find-SignTool

    Write-Host ''
    Write-Host '即将执行：' -ForegroundColor Yellow
    Write-Host "  1) 测试签名       : $(if ($SkipSign -or -not $signtool) { '跳过' } else { $CatPath })"
    Write-Host  '  2) 幂等清理       : 移除全部 AuraVAIO 节点 + 全部同名 oem 包'
    Write-Host "  3) 驱动入 DriverStore: pnputil /add-driver `"$InfPath`" /install"
    Write-Host "  4) 创建设备节点 + 收敛到单节点: devcon install `"$InfPath`" $HwId"
    Write-Host  '  5) 校正捕获端点格式   : IPolicyConfig 48k/2ch（优先 float32）+ 回读'
    Write-Host ''

    # 预演模式不签名（签名会改写 .cat），也不要求 signtool / testsigning。
    if (-not $DryRun) {
        if (-not $SkipSign) {
            if (-not $signtool) { throw '找不到 signtool.exe；请用 -SkipSign 或自行签名后重试。' }
            $ok = New-TestSignature -SignTool $signtool
            if (-not $ok) { throw '测试签名前置条件未满足（testsigning 未开），已停止。' }
        }
    }

    # 安装前把环境清成「0 节点 / 0 同名包」(DRV 规约)，避免重复安装层层叠加。
    # 清完必须能重建节点：没有 devcon 时拒绝实跑，防止把机器清成不可用。
    if (-not $devcon -and -not $DryRun) {
        throw '未找到 devcon.exe：完全清理后无法重建 root 设备节点，已停止。请放置 devcon.exe（或设环境变量 AURADSP_DEVCON），或改用 -Action cleanup 只做收敛。'
    }

    Write-Host ''
    Write-Host '[1/5] 安装前幂等清理' -ForegroundColor Cyan
    if ($DryRun) { Invoke-Cleanup -All -Preview | Out-Null }
    elseif (-not (Invoke-Cleanup -All)) {
        throw '安装前清理未达标（残留节点/旧包），已停止，避免 DriverStore 续用旧包。'
    }
    if ($DryRun) {
        Write-Host '  [预演] 后续 add-driver / devcon install 步骤跳过。' -ForegroundColor Yellow
        return
    }

    Write-Host ''
    Write-Host '[2/5] 把驱动包装入 DriverStore'
    & "$env:SystemRoot\System32\pnputil.exe" /add-driver $InfPath /install
    if ($LASTEXITCODE -ne 0) { throw "pnputil 失败 (exit $LASTEXITCODE)" }

    Write-Host ''
    Write-Host '[3/5] 创建 root 枚举设备节点'
    if ($devcon) {
        & $devcon install $InfPath $HwId
        # devcon 返回非零不代表节点没建好：按实际节点数决定是否 fallback。
        $created = @(Get-AuraMediaNodes)
        if ($created.Count -eq 0) {
            Write-Host "  $HwId 未建成节点，改用备用硬件 ID $HwIdAlt" -ForegroundColor Yellow
            & $devcon install $InfPath $HwIdAlt
        }
    }

    Write-Host ''
    Write-Host '[4/5] 复验 + 收敛到单节点' -ForegroundColor Cyan
    Start-Sleep -Seconds 2
    Invoke-Cleanup

    Write-Host ''
    Write-Host '[5/5] 校正捕获端点设备格式（WIN-21：48000/2ch，优先 float32）' -ForegroundColor Cyan
    Set-AuraCaptureFormat | Out-Null

    Show-Status
}

#=============================================================================
# uninstall
#=============================================================================

function Invoke-Uninstall {
    if (-not $IsAdmin -and -not $DryRun) { throw 'uninstall 需要管理员权限，请以管理员身份重跑本脚本。' }

    Write-Host ''
    Write-Host '即将执行：' -ForegroundColor Yellow
    Write-Host '  1) 移除全部 AuraVAIO MEDIA 设备节点（主 + 备两个硬件 ID）'
    Write-Host '  2) 删除 DriverStore 中全部 auravaiodriver.inf 包（逐份 oemXX.inf）'
    if ($RemoveTestCert) { Write-Host "  3) 删除测试证书 : $CertSubject（Root + TrustedPublisher）" } else { Write-Host '  3) 保留测试证书（-RemoveTestCert 可删）' }
    Write-Host ''

    if ($DryRun) { Invoke-Cleanup -All -Preview } else { Invoke-Cleanup -All }
    if ($DryRun) {
        Write-Host '  [预演] 证书清理跳过。' -ForegroundColor Yellow
        return
    }

    if ($RemoveTestCert) {
        Write-Host ''
        Write-Host '[清理] 删除测试证书'
        foreach ($store in 'Root', 'TrustedPublisher', 'My') {
            Get-ChildItem "Cert:\LocalMachine\$store" -ErrorAction SilentlyContinue |
                Where-Object { $_.Subject -eq $CertSubject } |
                ForEach-Object {
                    Write-Host "  移除 $store\$($_.Thumbprint)"
                    Remove-Item $_.PSPath -Force -ErrorAction SilentlyContinue
                }
        }
    }

    Write-Host ''
    Write-Host '卸载完成。设备管理器应已无 AuraVAIO 条目。' -ForegroundColor Green
}

#=============================================================================
# 入口
#=============================================================================

switch ($Action) {
    'status'    { Show-Status }
    'install'   { Invoke-Install }
    'uninstall' { Invoke-Uninstall }
    'cleanup'   { if ($DryRun) { Invoke-Cleanup -Preview } else { Invoke-Cleanup } }
}
