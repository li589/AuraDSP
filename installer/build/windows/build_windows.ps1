<#
.SYNOPSIS
    AuraDSP Windows 一键全栈构建、产物整理与资源打包工具 (build_windows.ps1)

.DESCRIPTION
    此脚本整合 Windows 全流程构建与资源分发：
    1. 进程自检：检查正在运行的 auradsp_app.exe；-Force 时自动结束进程解除文件锁定；
    2. C++ 核心引擎：自动编译/更新 auradsp_engine.dll；
    3. C++ 驱动常驻桥：编译 auravm_bridge.dll、auravaio_bridge.dll、auraasio_bridge.dll；
    4. Flutter 桌面端：编译 auradsp_app.exe 及其 Windows Runner 运行环境；
    5. 声学资源包匹配：自动将 DDC 耳机校准库、Liveprog 脚本与核心脉冲挂载到 resources/；
    6. 分发产物整理 (Dist)：统一汇流至 dist/AuraDSP-Windows-x64 绿色便携目录，
       写入 build-info.txt（版本 / 提交 / SHA256 清单），支持一键 zip 归档。

.EXAMPLE
    .\installer\build\windows\build_windows.ps1
    .\installer\build\windows\build_windows.ps1 -Package
    .\installer\build\windows\build_windows.ps1 -Package -BuildAddons
#>

[CmdletBinding()]
param(
    [ValidateSet("Release", "Debug")]
    [string]$BuildType = "Release",

    [switch]$Package = $false,
    [switch]$BuildAddons = $false,
    [switch]$SkipEngine = $false,
    [switch]$SkipDrivers = $false,
    [switch]$SkipFlutter = $false,
    [switch]$SkipHostX86 = $false,
    [switch]$SkipHostArm64 = $false,
    # [加固 2026-11-30] 跳过 [3b] 测试目标编译——这些目标只服务 smoke 门禁，
    # 不进入发行包；3b 的 MSBuild 曾两次僵死卡住整条 -Package 流水线。
    # 门禁应另跑 run_smoke_relevant.bat；发行急用时可跳过本步。
    [switch]$SkipTestTargets = $false,
    # 默认不自动终止占用进程；-Force 显式开启。
    # 统一 CLI 用 -Force/-NoForce 显式传参（-File 模式不支持 -Force:$false）。
    [switch]$Force,
    [switch]$NoForce
)

$ErrorActionPreference = "Stop"

# 默认 $Force=$false；-Force 开启、-NoForce 显式关闭（兼容统一 CLI 传参）。
if ($NoForce -and $Force) {
    throw "-Force 与 -NoForce 不能同时使用"
}
if ($NoForce) {
    $Force = $false
}

# TLS-111: Debug must not produce a same-named release zip with
# mixed-config payloads (Debug app + Release bridges).
if ($Package -and $BuildType -ne "Release") {
    throw "-Package requires -BuildType Release (got $BuildType)"
}
# TLS-110: track skipped steps; recorded into build-info so stale
# payloads are never silently attributed to the current commit.
$SkippedSteps = @()
if ($SkipEngine) { $SkippedSteps += "SkipEngine" }
if ($SkipDrivers) { $SkippedSteps += "SkipDrivers" }
if ($SkipFlutter) { $SkippedSteps += "SkipFlutter" }
if ($SkipHostX86) { $SkippedSteps += "SkipHostX86" }
if ($SkipHostArm64) { $SkippedSteps += "SkipHostArm64" }
if ($SkipTestTargets) { $SkippedSteps += "SkipTestTargets" }
if ($Package -and $SkippedSteps.Count -gt 0) {
    Write-Host ("  -> WARNING: packaging with skipped steps: " +
        ($SkippedSteps -join ', ') +
        " (payloads may be stale; recorded in build-info.txt)") `
        -ForegroundColor DarkYellow
}

# M3（2026-10-29）：统一走根 CMakePresets（构建树 build/windows/x64），
# 产物仍写回 core/desktop/{windows,windows-drivers}/out/<Config>/。
$BuildPreset = "windows-x64-$($BuildType.ToLower())"
$ConfigureArgs = @("--preset", "windows-x64")
if ($SkipDrivers) { $ConfigureArgs += "-DAURADSP_BUILD_BRIDGES=OFF" } else { $ConfigureArgs += "-DAURADSP_BUILD_BRIDGES=ON" }

# 项目根目录解析（脚本位于 installer/build/windows/，仓库根为三级父目录）
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
# 本脚本在 installer/build/windows/ —— 上跳三层才是仓库根。
# （2026-12-12 由 tools/windows/ 迁到 tools/build/windows/；2026-12-24 再迁入
#   installer/build/windows/，层级同为三层，仍用三级上跳。）
$ProjectRoot = (Resolve-Path "$ScriptDir\..\..\..").Path
Set-Location $ProjectRoot

# --- toolchain.json 统一工具链（2026-12-12）---
# 本脚本内部一律用裸命令名（flutter / python / cmake …）交给 Invoke-Clean，
# 因此这里把 toolchain 解析出的路径**所在目录**并入 PATH，而不是逐个替换
# 调用点。这样：
#   * 配置里登记的工具优先于系统 PATH 里的同名工具；
#   * 新增调用点无需再改（Invoke-Clean 照常按名字找）；
#   * 换机器只改 toolchain.local.json。
$ToolchainPs1 = Join-Path $ProjectRoot "tools\build\toolchain.ps1"
if (Test-Path -LiteralPath $ToolchainPs1) {
    . $ToolchainPs1
    $tcEnv = Export-ToolchainEnv
    $broken = $tcEnv['__broken__']
    if ($broken -and $broken.Count -gt 0) {
        # 配置里有不可执行路径：这是**配置错误**，不能静默用系统 PATH 顶上。
        # A/B 对照实测过：把 flutter 改错后构建仍成功（系统 PATH 里有同名工具），
        # 配置错误因此永远不暴露。这里明确中止，让人去改 toolchain.local.json。
        Write-Host ""
        Write-Host "  [toolchain] 以下工具登记了路径但不可执行：" -ForegroundColor Red
        foreach ($name in $broken.Keys) {
            Write-Host ("    {0,-12} {1}" -f $name, $broken[$name]) -ForegroundColor Red
        }
        Write-Host "  修正 toolchain.local.json 后重试。" -ForegroundColor Red
        Write-Host "  （构建不会回退到系统 PATH 里的同名工具——那会让配置错误隐形）" -ForegroundColor DarkGray
        throw "工具链配置错误：$($broken.Count) 个工具的登记路径不存在"
    }
    # 把 toolchain 登记的工具目录前置到 PATH，但有两条纪律：
    #
    # 1. **不能遮蔽关键解释器**。实测踩过：gcc/g++ 登记在
    #    msys64\ucrt64\bin，该目录里也有 python.exe（msys 自带版，缺本项目
    #    需要的环境），整体前置后构建脚本里的 `python` 被劫持成它，
    #    Invoke-Clean 调 sanitizer 直接 9009，cmake 配置全灭。
    #    因此只前置「配置里真正登记了可执行文件」的目录，且若该目录里
    #    同时含 python.exe/git.exe 而我们登记的那几个工具不在此目录，就跳过。
    #
    # 2. 被跳过的目录不丢功能：对应工具仍可用 $env:GCC / $env:GPP 等
    #    绝对路径直接调用。
    $criticalNames = @('python.exe', 'python3.exe', 'git.exe')
    $registeredIn = @{}     # 目录 -> 该目录下登记的工具 exe 名（小写）
    foreach ($k in $tcEnv.Keys) {
        if ($k -eq '__broken__') { continue }
        $v = $tcEnv[$k]
        if ($v -and (Test-Path -LiteralPath $v -PathType Leaf)) {
            $d = Split-Path -Parent $v
            if (-not $registeredIn.ContainsKey($d)) { $registeredIn[$d] = @() }
            $registeredIn[$d] += (Split-Path -Leaf $v).ToLower()
        }
    }
    # python / python3 是同一解释器的两个入口：登记了其中任一个，就视为
    # 本目录是「我们要的 Python」，允许前置（否则会把真正的 Python 目录
    # 也一并跳过，导致 python 只剩系统 PATH 里的偶然版本）。
    $pythonEntries = @('python.exe', 'python3.exe')

    $safeDirs = @()
    $dropped = @()
    foreach ($d in $registeredIn.Keys) {
        $shadow = $null
        foreach ($crit in $criticalNames) {
            if (-not (Test-Path -LiteralPath (Join-Path $d $crit) -PathType Leaf)) {
                continue
            }
            # 该目录里「登记过的」同名工具
            $declared = $registeredIn[$d]
            $covered = $false
            if ($crit -in $pythonEntries) {
                $covered = ($declared | Where-Object { $_ -in $pythonEntries }).Count -gt 0
            }
            else {
                $covered = $declared -contains $crit.ToLower()
            }
            if (-not $covered) { $shadow = $crit; break }
        }
        if ($shadow) { $dropped += "$d（含未登记的 $shadow）" }
        else { $safeDirs += $d }
    }

    if ($safeDirs.Count -gt 0) {
        $env:PATH = ($safeDirs -join ";") + ";" + $env:PATH
        Write-Host "  [toolchain] 已前置 $($safeDirs.Count) 个工具目录到 PATH" -ForegroundColor DarkGray
    }
    foreach ($dd in $dropped) {
        Write-Host "  [toolchain] 跳过前置 $dd —— 会遮蔽同名关键工具" -ForegroundColor DarkGray
    }
    if ($env:AURADSP_PROJECTM_ROOT) {
        Write-Host "  [toolchain] projectM = $env:AURADSP_PROJECTM_ROOT" -ForegroundColor DarkGray
    } else {
        Write-Host "  [toolchain] projectM 未登记或不可用 —— 视效桥将不参与构建" -ForegroundColor DarkYellow
    }
}
else {
    Write-Warning "未找到 $ToolchainPs1，工具路径按系统 PATH 解析"
}

# 本次构建起点：用于判定产物是不是"这次编出来的"。
# 编译失败时 cmake 会留下旧产物，只看文件存在就会误报就绪（见下方 freshness 校验）。
$BuildStartedAt = Get-Date

# 最新源文件时间：产物必须比它新才算"与当前源码同步"。
# 不用 BuildStartedAt 做基准——目标本就最新时 cmake 不会重编，产物时间戳
# 天然早于构建起点，那样会误报"陈旧"。
$SourceRoots = @((Join-Path $ProjectRoot "engine"), (Join-Path $ProjectRoot "core")) |
Where-Object { Test-Path $_ }
$SourceNewest = (Get-ChildItem -Path $SourceRoots -Include *.c, *.cpp, *.h, *.hpp, *.cc `
        -Recurse -File -ErrorAction SilentlyContinue |
    Measure-Object -Property LastWriteTime -Maximum).Maximum
if (-not $SourceNewest) { $SourceNewest = [datetime]::MinValue }

# -------------------------------------------------------------------------
# 环境归一化（2026-11-09）
# -------------------------------------------------------------------------
# 某些宿主环境（CI 包装器 / 沙箱代理 / 多层进程继承）会让原生环境块里出现
# `PATH` / `path` / `Path` 等大小写重复键，甚至每个变量都出现两份。
# Windows 查找变量本身大小写不敏感，但 **.NET Framework** 的
# `ProcessStartInfo.EnvironmentVariables` 内部是大小写敏感的 Hashtable，
# 把原生块灌进去时第二个 "path" 撞键抛 ArgumentException('path')。
#
# 这条异常发生在 MSBuild 的 ToolTask.GetProcessStartInfo 里，于是
# **CL.exe 根本没被拉起**：编译目标既不产出、也不让上层脚本失败，
# 最坏情况是脚本只检查"文件存在"就宣布就绪 —— 静默产出陈旧二进制。
# 本仓库实踩过：引擎 DLL 时间戳停在两天前，构建脚本却打印"核心引擎就绪"。
#
# 修法：所有外部命令经 tools/build/win_env_sanitize.py 归一化环境后再启动。
# PATH 取所有变体的并集，其余变量保留首次出现的值。
$EnvSanitizer = Join-Path $ProjectRoot "tools\build\win_env_sanitize.py"

# MSBuild 并行度上限。VS 生成器默认按逻辑核数并行（32 核机器上 /m:32），
# C++ 大 TU 同时编译的内存峰值可超过 8GB——机器内存紧张时（旁边还开着
# 虚拟机）进程会被直接杀掉，表现为构建无任何报错地中断、日志为空。
# 限到 8 并发后内存峰值可控，构建时间基本不受影响。
# 用 `-m:8` 而非 `/m:8`：MSBuild 两者等价，但 `/m:8` 从 Git-Bash 调用时会被
# MSYS 的路径转换吃掉斜杠（变成 `m:8`），MSBuild 随即报 MSB1008。
$BuildJobs = 8

# 清理残留构建进程（2026-12-08 修复自杀式竞态）。
#
# 病史：旧实现用 `Get-CimInstance Win32_Process` 枚举所有进程的命令行，
# 匹配"命令行含本仓库路径"的 MSBuild/cmake/cl/link/mspdbsrv 并 kill。
# 两个致命问题：
#   1) 在本宿主环境里 `Get-CimInstance` 会挂起（无输出、无异常），导致
#      Invoke-Clean 在 START 之后永远走不到 END，整条流水线每次 10 分钟
#      超时。trace 日志里只有 START 没有 END 就是证据。
#   2) 即便 CIM 可用，"命令行含本仓库路径"也会匹配到**本次构建自己刚
#      启动的** cmake/cl/link，形成自己杀自己的竞态。
#
# 新实现只做两件安全的事：
#   - 不碰 cmake/cl/link/MSBuild——它们是短命进程，残留概率极低，
#     误杀代价却是整轮构建失败；真有残留时由下一次构建的自然超时兜底。
#   - 只清理 mspdbsrv.exe：它是 MSBuild 的常驻节点服务，唯一会跨构建
#     存活、且重启完全无害的进程。用 Get-Process（不走 WMI）枚举，
#     并加超时保护，杜绝再次挂起。
function Stop-StaleBuildProcesses {
    try {
        $jobs = @(Get-Process -Name "mspdbsrv" -ErrorAction SilentlyContinue |
            Where-Object { $_.StartTime -lt $BuildStartedAt.AddMinutes(-5) })
        foreach ($p in $jobs) {
            Write-Host ("  -> 清理残留 mspdbsrv (PID {0})" -f $p.Id) -ForegroundColor DarkYellow
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Write-Host "  -> 跳过进程清理（枚举失败：$($_.Exception.Message)）" -ForegroundColor DarkYellow
    }
}

function Invoke-Clean {
    param(
        [Parameter(Mandatory = $true)][string[]]$Cmd,
        [string]$Log = "",
        [int]$Retries = 3
    )
    $envArgs = $Cmd
    if ($Log) {
        # 编译日志走原始字节直写：MSBuild 输出含非本地代码页字符，
        # 经 PowerShell 管道会被转码炸掉（UnicodeEncodeError: 'gbk' codec...）。
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Log) | Out-Null
        $envArgs = @("--log", $Log) + $Cmd
    }
    $attempt = 0
    $TraceLog = Join-Path $ProjectRoot "build\reports\build_trace.log"
    while ($true) {
        $attempt++
        Stop-StaleBuildProcesses
        $sw = [Diagnostics.Stopwatch]::StartNew()
        Add-Content -Path $TraceLog -Encoding utf8 -Value (
            "{0}  START  attempt={1}  {2}" -f (Get-Date -Format "HH:mm:ss"), $attempt, ($Cmd -join ' '))
        & python $EnvSanitizer @envArgs
        $rc = $LASTEXITCODE
        Add-Content -Path $TraceLog -Encoding utf8 -Value (
            "{0}  END    attempt={1}  exit={2}  {3:N1}s  {4}" -f (Get-Date -Format "HH:mm:ss"), $attempt, $rc, $sw.Elapsed.TotalSeconds, ($Cmd -join ' '))
        if ($rc -eq 0) { return }
        if ($attempt -ge $Retries) {
            if ($Log -and (Test-Path $Log)) {
                Write-Host "---- 编译日志尾部 ($Log) ----" -ForegroundColor DarkYellow
                Get-Content -Path $Log -Tail 40 -ErrorAction SilentlyContinue |
                ForEach-Object { Write-Host $_ }
            }
            throw "外部命令失败 (exit=$LASTEXITCODE，重试 $attempt 次): $($Cmd -join ' ')"
        }
        # 间歇性失败（进程被外部终止 / 上一次 MSBuild 节点尚在退出）重试即可过，
        # 单独复跑同一命令总是成功，故重试比直接失败更合适。
        Write-Host ("  -> 外部命令失败 (exit=$LASTEXITCODE)，第 $attempt 次，3 秒后重试: {0}" -f ($Cmd -join ' ')) -ForegroundColor DarkYellow
        Start-Sleep -Seconds 3
    }
}

# 产物存在性校验（硬判据）：编译"成功"却找不到产物，必须中止。
#
# 注意：这里**不能**用"产物时间戳 vs 最新源文件时间"做硬判据——git checkout
# 会把工作树里所有文件的 mtime 刷新成检出时间，于是"没改动的源文件"也会显得
# 比产物新，合法跳过重编的目标（本次的 auraasio_driver）会被误判为陈旧。
# 真正可靠且曾经被漏掉的硬判据是**构建命令的退出码**：MSBuild 因环境变量
# 键重复起不来时会返回 1，而旧脚本只检查文件存在，于是静默产出陈旧二进制。
# 由 Invoke-Clean 的退出码检查兜住，这里只负责"产物必须存在"。
function Assert-Fresh {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$Label = ""
    )
    if (-not (Test-Path $Path)) {
        throw "编译完成但未找到产物: $Path"
    }
    $item = Get-Item $Path
    if ($item.LastWriteTime -lt $SourceNewest) {
        # 提示而非中止：目标本就最新时 cmake 不会重编，产物时间天然偏旧。
        Write-Host ("  -> 提示: {0}时间戳 {1} 早于最新源文件 {2}（若该目标确实无需改动则属正常）" -f `
                $Label, $item.LastWriteTime, $SourceNewest) -ForegroundColor DarkGray
    }
    return $item
}

# 旧便携目录清理后的硬门禁：删除失败/文件被占用时绝不能把残留混进本轮
# Copy-Item 与后续 zip。目录不存在，或存在但完全为空，才允许继续。
function Assert-DistPortableClean {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [System.Management.Automation.ErrorRecord[]]$CleanupErrors = @()
    )
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if (-not $item.PSIsContainer) {
        throw "dist 便携路径存在且不是目录: $Path；请关闭占用进程并人工清理后重试"
    }

    $children = @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction Stop)
    if ($children.Count -eq 0) {
        if ($CleanupErrors.Count -gt 0) {
            Write-Host "  -> 警告: 旧 dist 删除过程有 $($CleanupErrors.Count) 条错误，但目录已为空" -ForegroundColor DarkYellow
        }
        return
    }

    $remainingFiles = @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue)
    $sample = ($remainingFiles | Select-Object -First 5 | ForEach-Object { $_.FullName }) -join '; '
    if (-not $sample) {
        $sample = ($children | Select-Object -First 5 | ForEach-Object { $_.FullName }) -join '; '
    }
    $deleteDetail = ""
    if ($CleanupErrors.Count -gt 0) {
        $deleteDetail = "；最近删除错误: $($CleanupErrors[-1].Exception.Message)"
    }
    throw "旧 dist 清理后仍有 $($children.Count) 个顶层项目（递归文件 $($remainingFiles.Count) 个）：$sample。" +
        "请关闭正在运行的 auradsp_app.exe、资源管理器预览或杀毒扫描等占用进程后重试；已中止打包，避免旧文件混入 zip。$deleteDetail"
}

# -------------------------------------------------------------------------
# Progress UI step mirroring (2026-11-24): when the release orchestrator
# runs this script with AURADSP_PROGRESS_EVENTS pointing at its relay
# events file, step banners are appended there as JSON lines so they show
# in the same progress window. No env var = no-op; any failure is silent.
# -------------------------------------------------------------------------
function Send-UiStep([string]$Text) {
    if (-not $env:AURADSP_PROGRESS_EVENTS) { return }
    try {
        $json = '{"t":"step","text":"' + $Text + '"}'
        [IO.File]::AppendAllText($env:AURADSP_PROGRESS_EVENTS, $json + "`n", (New-Object System.Text.UTF8Encoding $false))
    } catch { }
}

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "         AuraDSP Windows 全栈构建与产物整理流水线           " -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  根目录   : $ProjectRoot"
Write-Host "  构建模式 : $BuildType"
$PackageText = if ($Package) { '是 (生成 zip)' } else { '否 (仅输出目录)' }
Write-Host "  自动打包 : $PackageText"
Write-Host "============================================================`n" 
Write-Host "`n"
# -------------------------------------------------------------------------
# Step 1: 进程锁定检测与自动释放
# -------------------------------------------------------------------------
Write-Host "[1/6] 检查运行中进程与文件锁..." -ForegroundColor Yellow
Send-UiStep "[1/6] 检查运行中进程与文件锁..."

# 清理**本仓库构建树**相关的残留 MSBuild/cmake 进程（详见 Stop-StaleBuildProcesses）。
Stop-StaleBuildProcesses

$RunningApps = Get-Process -Name "auradsp_app" -ErrorAction SilentlyContinue
if ($RunningApps) {
    $AppPids = ($RunningApps | ForEach-Object { $_.Id }) -join ', '
    if ($Force) {
        Write-Host "  发现正在运行的 auradsp_app.exe (PID: $($AppPids))，正在自动终止以释放 DLL 锁..." -ForegroundColor DarkYellow
        $RunningApps | Stop-Process -Force
        Start-Sleep -Milliseconds 600
        Write-Host "  -> 进程已退出，文件锁已成功释放。" -ForegroundColor Green
    }
    else {
        Write-Error "检测到 auradsp_app.exe 正在运行！请先关闭应用，或加上 -Force 参数以自动释放文件锁。"
    }
}
else {
    Write-Host "  -> 无进程锁定，状态良好。" -ForegroundColor Green
}

# -------------------------------------------------------------------------
# Step 2: C++ 核心引擎编译 (auradsp_engine.dll)
# -------------------------------------------------------------------------
if (-not $SkipEngine) {
    Write-Host "`n[2/6] 检查与编译 C++ 核心引擎 (auradsp_engine.dll)..." -ForegroundColor Yellow
Send-UiStep "[2/6] 编译 C++ 核心引擎..."
    $EngineOutDir = Join-Path $ProjectRoot "core\desktop\windows\out"

    Write-Host "  配置 CMake (预设 windows-x64，构建树 build/windows/x64)..."
    Invoke-Clean (@("cmake") + $ConfigureArgs) `
        -Log (Join-Path $ProjectRoot "build\reports\cmake_configure.log") | Out-Null

    # R3（M6 审查遗留）：auradsp_plugin_host target 仅在 AURADSP_PLUGIN_HOST_REMOTE=ON
    # 时存在（Windows 默认 ON；非 Windows / 裁剪配置为 OFF）。从 CMake 缓存读取实际
    # 值决定 target 集合，避免 OFF 时构建因 target 不存在而失败。
    $CMakeCache = Join-Path $ProjectRoot "build\windows\x64\CMakeCache.txt"
    $HostRemote = $true
    if (Test-Path $CMakeCache) {
        $CacheLine = Select-String -Path $CMakeCache -Pattern '^AURADSP_PLUGIN_HOST_REMOTE:BOOL=(ON|OFF)' | Select-Object -First 1
        if ($CacheLine -and $CacheLine.Matches[0].Groups[1].Value -eq 'OFF') { $HostRemote = $false }
    }
    $EngineTargets = @("auradsp_engine")
    if ($HostRemote) { $EngineTargets += "plugin_host_x64" }
    # APO 纪律版引擎（System APO 真处理载荷，pack.py 必备资产）：
    # 同样按 CMake 缓存决定 target 是否存在（AURADSP_BUILD_APO_ENGINE 默认 ON）。
    $ApoEngine = $true
    if (Test-Path $CMakeCache) {
        $ApoCacheLine = Select-String -Path $CMakeCache -Pattern '^AURADSP_BUILD_APO_ENGINE:BOOL=(ON|OFF)' | Select-Object -First 1
        if ($ApoCacheLine -and $ApoCacheLine.Matches[0].Groups[1].Value -eq 'OFF') { $ApoEngine = $false }
    }
    if ($ApoEngine) { $EngineTargets += "auradsp_engine_apo" }

    Write-Host "  编译 $BuildType 引擎动态库$(if ($HostRemote) { '与进程外插件宿主' })..."
    Invoke-Clean (@("cmake", "--build", "--preset", $BuildPreset, "--target") + $EngineTargets + "--", "-m:$BuildJobs", "-nodeReuse:false") `
        -Log (Join-Path $ProjectRoot "build\reports\build_engine.log")

    $EngineDll = Join-Path $EngineOutDir "$BuildType\auradsp_engine.dll"
    $EngineItem = Assert-Fresh -Path $EngineDll -Label "核心引擎 "
    $EngineSize = $EngineItem.Length
    Write-Host "  -> 核心引擎就绪: auradsp_engine.dll ($([math]::Round($EngineSize / 1MB, 2)) MB)" -ForegroundColor Green

    # smoke 的引擎 DLL 来自 test/binaries/windows/（T1，2026-12-12 起集中存放）：
    # 每轮构建后以新鲜产物覆盖，防止旧副本遮蔽新构建
    # （2026-11-24 批A 门禁实踩：冻结旧副本令 liveprog/gmem 冒烟跑旧 DLL）。
    # 注意：不能再写 test\ 根——smoke_layout_contract 会判红（实测踩中）。
    $BinDir = Join-Path $ProjectRoot "test\binaries\windows"
    $null = New-Item -ItemType Directory -Force -Path $BinDir
    Copy-Item -LiteralPath $EngineDll -Destination (Join-Path $BinDir "auradsp_engine.dll") -Force

    if ($ApoEngine) {
        $ApoEngineDll = Join-Path $EngineOutDir "$BuildType\auradsp_engine_apo.dll"
        $null = Assert-Fresh -Path $ApoEngineDll -Label "APO 引擎 "
        Write-Host "  -> APO 纪律版引擎就绪: auradsp_engine_apo.dll" -ForegroundColor Green
    }

    if ($HostRemote) {
        $PluginHostExe = Join-Path $EngineOutDir "$BuildType\plugin_host_x64.exe"
        $null = Assert-Fresh -Path $PluginHostExe -Label "64 位插件宿主 "
        Write-Host "  -> 64 位插件宿主就绪: plugin_host_x64.exe" -ForegroundColor Green

        # 双宿主架构：编译 32 位位桥宿主 plugin_host_x86.exe
        if (-not $SkipHostX86) {
            Write-Host "  配置与编译 32 位位桥插件宿主 (plugin_host_x86.exe)..."
            $X86BuildDir = Join-Path $ProjectRoot "core\desktop\windows\build-x86"
            if (-not (Test-Path $X86BuildDir)) {
                Invoke-Clean @("cmake", "-S", (Join-Path $ProjectRoot "core\desktop\windows"),
                    "-B", $X86BuildDir, "-G", "Visual Studio 18 2026", "-A", "Win32") | Out-Null
            }
            Invoke-Clean @("cmake", "--build", $X86BuildDir, "--config", $BuildType,
                "--target", "plugin_host_x86", "--", "-m:$BuildJobs", "-nodeReuse:false") `
                -Log (Join-Path $ProjectRoot "build\reports\build_host_x86.log")
            $PluginHostX86Exe = Join-Path $EngineOutDir "$BuildType\plugin_host_x86.exe"
            if (Test-Path $PluginHostX86Exe) {
                $null = Assert-Fresh -Path $PluginHostX86Exe -Label "32 位位桥插件宿主 "
                Write-Host "  -> 32 位位桥插件宿主就绪: plugin_host_x86.exe" -ForegroundColor Green
            }
            else {
                Write-Host "  -> 警告: plugin_host_x86.exe 未生成（32 位插件将不可用）" -ForegroundColor DarkYellow
            }
        }

        # 多架构宿主（PLG-57）：编译 ARM64 原生宿主 plugin_host_arm64.exe。
        # 工具链缺失（未安装 VS ARM64 组件）时警告跳过，不伪造产物。
        if (-not $SkipHostArm64) {
            Write-Host "  配置与编译 ARM64 原生插件宿主 (plugin_host_arm64.exe)..."
            $Arm64BuildPreset = "windows-arm64-$($BuildType.ToLower())"
            try {
                Invoke-Clean @("cmake", "--preset", "windows-arm64") `
                    -Log (Join-Path $ProjectRoot "build\reports\cmake_configure_arm64.log") | Out-Null
                Invoke-Clean @("cmake", "--build", "--preset", $Arm64BuildPreset,
                    "--target", "plugin_host_arm64", "--", "-m:$BuildJobs", "-nodeReuse:false") `
                    -Log (Join-Path $ProjectRoot "build\reports\build_host_arm64.log")
                $PluginHostArm64Exe = Join-Path $EngineOutDir "$BuildType\plugin_host_arm64.exe"
                if (Test-Path $PluginHostArm64Exe) {
                    $null = Assert-Fresh -Path $PluginHostArm64Exe -Label "ARM64 原生插件宿主 "
                    Write-Host "  -> ARM64 原生插件宿主就绪: plugin_host_arm64.exe" -ForegroundColor Green
                }
                else {
                    Write-Host "  -> 警告: plugin_host_arm64.exe 未生成（ARM64 插件将不可用）" -ForegroundColor DarkYellow
                }
            }
            catch {
                Write-Host "  -> 警告: ARM64 工具链不可用，跳过 plugin_host_arm64.exe（$($_.Exception.Message)）" -ForegroundColor DarkYellow
            }
        }
    }
    else {
        Write-Host "  -> AURADSP_PLUGIN_HOST_REMOTE=OFF：跳过进程外插件宿主（引擎走进程内路径）" -ForegroundColor DarkGray
    }
}
else {
    Write-Host "`n[2/6] 已跳过核心引擎编译 (-SkipEngine)" -ForegroundColor DarkGray
}

# -------------------------------------------------------------------------
# Step 3: C++ 驱动与常驻桥编译 (auravm / auravaio / auraasio)
# -------------------------------------------------------------------------
if (-not $SkipDrivers) {
    Write-Host "`n[3/6] 检查与编译 C++ 驱动常驻桥..." -ForegroundColor Yellow
Send-UiStep "[3/6] 编译 C++ 驱动常驻桥..."
    $DriversOutDir = Join-Path $ProjectRoot "core\desktop\windows-drivers\out"

    Write-Host "  配置 CMake (预设 windows-x64；桥与引擎同一构建树)..."
    Invoke-Clean (@("cmake") + $ConfigureArgs) `
        -Log (Join-Path $ProjectRoot "build\reports\cmake_configure_drivers.log") | Out-Null

    Write-Host "  编译桥接动态库 (auradsp_bridges: vm / vaio / asio)..."
    Invoke-Clean @("cmake", "--build", "--preset", $BuildPreset, "--target", "auradsp_bridges", "--", "-m:$BuildJobs", "-nodeReuse:false") `
        -Log (Join-Path $ProjectRoot "build\reports\build_bridges.log")

    Write-Host "  编译 ASIO 虚拟驱动 (auraasio_driver，发行包必需)..."
    Invoke-Clean @("cmake", "--build", "--preset", $BuildPreset, "--target", "auraasio_driver", "--", "-m:$BuildJobs", "-nodeReuse:false") `
        -Log (Join-Path $ProjectRoot "build\reports\build_asio.log")
    $AsioDrvPath = Join-Path $DriversOutDir "$BuildType\auraasio_driver.dll"
    if (Test-Path $AsioDrvPath) {
        $null = Assert-Fresh -Path $AsioDrvPath -Label "ASIO 驱动 "
        Write-Host "  -> ASIO 驱动就绪: auraasio_driver.dll" -ForegroundColor Green
    }
    else {
        Write-Host "  -> 警告: auraasio_driver.dll 未生成 (pack.py 的 driver/setup 模式将报错)" -ForegroundColor DarkYellow
    }

    foreach ($Bridge in @("auravm_bridge.dll", "auravaio_bridge.dll", "auraasio_bridge.dll")) {
        $DllPath = Join-Path $DriversOutDir "$BuildType\$Bridge"
        if (Test-Path $DllPath) {
            $null = Assert-Fresh -Path $DllPath -Label "桥接模块 "
            Write-Host "  -> 桥接模块就绪: $Bridge" -ForegroundColor Green
        }
        else {
            Write-Host "  -> 警告: $Bridge 未生成 (如非必须模式可跳过)" -ForegroundColor DarkYellow
        }
    }
}
else {
    Write-Host "`n[3/6] 已跳过驱动常驻桥编译 (-SkipDrivers)" -ForegroundColor DarkGray
}

# -------------------------------------------------------------------------
# Step 3b: 编译 smoke 门禁依赖的测试专用目标
# -------------------------------------------------------------------------
# `test/runner.py --smoke` 里有 13 个用例依赖一批独立的小型测试程序
# （test_plugin_chain / test_host_quarantine / test_dll_dirs / rt_drain_test /
# vaio_pump_wait_test / vm_detect / vm_pump_test / vm_parallel_test /
# apo_inspect / silence_gate_test / AuraApo …）。这些目标不在发行目标集里，
# 标准构建不会产出，于是**干净构建后跑门禁必然 FAIL 13 项**——
# 与代码质量无关，纯粹是前置产物缺失。
# 故把它们并入构建流水线：门禁要跑，先把门禁要用的东西建出来。
if ($SkipTestTargets) {
    Write-Host "`n[3b/6] 已按 -SkipTestTargets 跳过 smoke 测试目标编译" -ForegroundColor DarkYellow
    Write-Host "  -> 注意：smoke 门禁需另行 run_smoke_relevant.bat" -ForegroundColor DarkYellow
} elseif (-not $SkipDrivers) {
    Write-Host "`n[3b/6] 编译 smoke 门禁依赖的测试目标..." -ForegroundColor Yellow
Send-UiStep "[3b/6] 编译 smoke 测试目标..."
    $TestTargets = @(
        "test_plugin_chain", "test_host_quarantine", "test_dll_dirs",
        "rt_drain_test", "vaio_pump_wait_test", "vm_detect",
        "vm_pump_test", "vm_parallel_test", "apo_inspect",
        "silence_gate_test", "AuraApo", "apo_config",
        "channel_map_test", "auradsp_test_latency", "apo_engine_test"
    )
    Invoke-Clean (@("cmake", "--build", "--preset", $BuildPreset, "--target") + $TestTargets + "--", "-m:$BuildJobs", "-nodeReuse:false") `
        -Log (Join-Path $ProjectRoot "build\reports\build_test_targets.log")
    # 校验产物：多数是 .exe，AuraApo 是 DLL（APO 驱动），按实际扩展名找。
    # TLS-113: only this config's out dirs count (a recursive
    # filename hit anywhere matched stale artifacts), and the hit
    # must not predate the newest source file.
    $OutDirs = @(
        (Join-Path $ProjectRoot "core\desktop\windows\out\$BuildType"),
        (Join-Path $ProjectRoot "core\desktop\windows-drivers\out\$BuildType")
    ) | Where-Object { Test-Path $_ }
    $Missing = @()
    foreach ($t in $TestTargets) {
        $ext = if ($t -eq "AuraApo") { ".dll" } elseif ($t -eq "auradsp_test_latency") { ".clap" } else { ".exe" }
        $hit = @($OutDirs | ForEach-Object {
            Get-ChildItem -Path $_ -Filter "$t$ext" -File `
                -ErrorAction SilentlyContinue })
        if ($hit.Count -eq 0) { $Missing += "$t$ext"; continue }
        $newest = ($hit | Measure-Object LastWriteTime -Maximum).Maximum
        if ($newest -lt $SourceNewest) {
            Write-Host ("  -> WARNING: $t$ext predates newest source; " +
                "smoke may run a stale binary") -ForegroundColor DarkYellow
        }
    }
    if ($Missing.Count -gt 0) {
        throw "smoke 门禁依赖的测试目标未产出: $($Missing -join ', ')"
    }
    Write-Host "  -> 测试目标就绪: $($TestTargets.Count) 个" -ForegroundColor Green

    # apo_engine_test 要求 auradsp_engine_apo.dll 与 AuraApo.dll 同目录
    # （windows-drivers\out\<Config>）：AuraApo 由本步构建直接落位，纪律版
    # 引擎来自 Step 2 的引擎树产物——复制新鲜件对齐三件套，不再靠手动放置
    # （2026-11-24 批A 门禁实踩：同目录旧件冻结致参数块版本不一致全红）。
    $ApoSrc = Join-Path $ProjectRoot "core\desktop\windows\out\$BuildType\auradsp_engine_apo.dll"
    $ApoDstDir = Join-Path $ProjectRoot "core\desktop\windows-drivers\out\$BuildType"
    if ((Test-Path $ApoSrc) -and (Test-Path $ApoDstDir)) {
        Copy-Item -LiteralPath $ApoSrc -Destination $ApoDstDir -Force
        Write-Host "  -> APO 测试三件套已对齐: auradsp_engine_apo.dll 已同步到驱动产物目录" -ForegroundColor Green
    } else {
        # TLS-113: alignment must not skip silently
        Write-Host ("  -> WARNING: APO test trio NOT aligned " +
            "(src exists=$(Test-Path $ApoSrc), dst exists=$(Test-Path $ApoDstDir)); " +
            "apo_engine_test may load a stale engine") -ForegroundColor DarkYellow
    }
} elseif ($SkipDrivers) {
    Write-Host "`n[3b/6] WARNING: -SkipDrivers also skips smoke test targets; run run_smoke_relevant.bat separately" -ForegroundColor DarkYellow
}

# -------------------------------------------------------------------------
# Step 4: 编译 Flutter 桌面应用 (auradsp_app.exe)
# -------------------------------------------------------------------------
# MilkDrop 脚本开发源在仓库 assets/milkdrop，Flutter 只能打包包内资源，
# 构建前镜像一份，避免"开发目录有、包里没有"的漂移。
if (-not $SkipFlutter) {
    Write-Host "`n[3c/6] 同步 MilkDrop 脚本到 Flutter 资源..." -ForegroundColor Yellow
    python "$ProjectRoot\tools\themes\resource_pipeline\sync_milkdrop_assets.py"
    if ($LASTEXITCODE -ne 0) {
        Write-Host "  -> 警告: MilkDrop 脚本镜像失败，包内预设可能缺件或与开发源不一致" -ForegroundColor DarkYellow
    }
}

if (-not $SkipFlutter) {
    Write-Host "`n[4/6] 编译 Flutter 桌面端 (auradsp_app)..." -ForegroundColor Yellow
Send-UiStep "[4/6] 编译 Flutter 桌面端..."
    $FlutterAppDir = Join-Path $ProjectRoot "app\auradsp_app"
    Set-Location $FlutterAppDir

    $FlutterArgs = @("build", "windows", "--no-tree-shake-icons")
    if ($BuildType -eq "Release") {
        $FlutterArgs += "--release"
    }
    else {
        $FlutterArgs += "--debug"
    }

    Write-Host "  执行: flutter $($FlutterArgs -join ' ')..."
    # Flutter 的 Windows 构建同样经 MSBuild 调编译器，环境必须先归一化
    Invoke-Clean (@("flutter") + $FlutterArgs) `
        -Log (Join-Path $ProjectRoot "build\reports\build_flutter.log")

    Set-Location $ProjectRoot
    $RunnerOutDir = Join-Path $FlutterAppDir "build\windows\x64\runner\$BuildType"
    $AppExe = Join-Path $RunnerOutDir "auradsp_app.exe"
    if (-not (Test-Path $AppExe)) {
        throw "Flutter 构建完成但未找到可执行文件: $AppExe"
    }
    Write-Host "  -> 桌面端主程序构建成功: auradsp_app.exe" -ForegroundColor Green
}
else {
    Write-Host "`n[4/6] 已跳过 Flutter 编译 (-SkipFlutter)" -ForegroundColor DarkGray
    $RunnerOutDir = Join-Path $ProjectRoot "app\auradsp_app\build\windows\x64\runner\$BuildType"
}

# -------------------------------------------------------------------------
# Step 5: 整理与归集发布包 (dist/AuraDSP-Windows-x64)
# -------------------------------------------------------------------------
Write-Host "`n[5/6] 规整分发产物与声学资源目录..." -ForegroundColor Yellow
Send-UiStep "[5/6] 规整分发产物与资源目录..."
$DistRoot = Join-Path $ProjectRoot "dist"
$DistPortable = Join-Path $DistRoot "AuraDSP-Windows-x64"

# 本轮原子替换留下的陈旧目录（末尾统一提示用户择时清理）。
$StaleDirs = @()

if (Test-Path $DistPortable) {
    # 原子替换（2026-12-07）：**不删** dist/AuraDSP-Windows-x64。
    #
    # 病史：此前按 300 个一批 Remove-Item 清空旧 dist，逐轮被宿主环境的批量
    # 删除守卫拦下（[safe-delete][SAFE_DELETE_BULK_GUARD_ERROR]），整条
    # -Package 流水线在 [5/6] 中断——多次构建都因此拿不到 zip。
    #
    # 改为「整目录改名 → 建新目录 → 填内容」。改名只动目录项、不触碰任何
    # 文件，guard 不拦。
    #
    # 为什么用**时间戳**而不是固定 .stale：守卫的确认阈值是「一轮删除 > 50
    # 个文件」（SAFE_DELETE_BULK_CONFIRM_REQUIRED），脚本无法自行确认。固定
    # 名字会在下一轮残留下来，使 Move-Item 因目标非空而失败；时间戳让每轮
    # 都有唯一的落点，互不影响。旧目录由用户/清理工具处理（见末尾提示）。
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $stale = "$DistPortable.stale-$stamp"
    try {
        Move-Item -Path $DistPortable -Destination $stale -Force -ErrorAction Stop
        Write-Host "  -> 旧 dist 已改名为 $(Split-Path -Leaf $stale)（由用户择时清理）" -ForegroundColor DarkGray
        $StaleDirs += $stale
    } catch {
        # 目录被占用（应用仍在跑、或杀软扫描中）：退回分批删，保证能出包。
        # 删除错误必须收集并在末尾由 Assert-DistPortableClean 判定；绝不能
        # SilentlyContinue 后让残留旧文件混入本轮 zip。
        Write-Host "  -> 提示: dist 目录无法改名（$($_.Exception.Message)），退回分批清理" -ForegroundColor DarkYellow
        $cleanupErrors = @([System.Management.Automation.ErrorRecord]$_)
        $BatchSize = 300
        $AllFiles = @(Get-ChildItem -Path $DistPortable -Recurse -File -Force -ErrorAction SilentlyContinue)
        for ($i = 0; $i -lt $AllFiles.Count; $i += $BatchSize) {
            $end = [math]::Min($i + $BatchSize, $AllFiles.Count)
            try {
                Remove-Item -LiteralPath $AllFiles[$i..($end - 1)].FullName -Force -ErrorAction Stop
            } catch {
                $cleanupErrors += [System.Management.Automation.ErrorRecord]$_
                Write-Host "  -> 删除旧 dist 文件失败: $($_.Exception.Message)" -ForegroundColor DarkYellow
            }
        }
        $AllDirs = @(Get-ChildItem -Path $DistPortable -Recurse -Directory -Force -ErrorAction SilentlyContinue |
            Sort-Object { $_.FullName.Length } -Descending)
        foreach ($d in $AllDirs) {
            try {
                Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction Stop
            } catch {
                $cleanupErrors += [System.Management.Automation.ErrorRecord]$_
            }
        }
        try {
            Remove-Item -LiteralPath $DistPortable -Recurse -Force -ErrorAction Stop
        } catch {
            $cleanupErrors += [System.Management.Automation.ErrorRecord]$_
        }
        Assert-DistPortableClean -Path $DistPortable -CleanupErrors $cleanupErrors
    }
}
# 改名成功时旧路径不存在；首次构建也不存在。两种情况都直接通过。
Assert-DistPortableClean -Path $DistPortable
New-Item -ItemType Directory -Path $DistPortable -Force | Out-Null

Write-Host "  同步主程序运行目录到 dist/AuraDSP-Windows-x64..."
Copy-Item -Path "$RunnerOutDir\*" -Destination $DistPortable -Recurse -Force

# 确保 resources 目录完整性
$DistResources = Join-Path $DistPortable "resources"
if (-not (Test-Path $DistResources)) {
    New-Item -ItemType Directory -Path $DistResources -Force | Out-Null
}

# 验证核心资源
$DdcCount = (Get-ChildItem -Path "$DistResources\ddc" -Recurse -File -ErrorAction SilentlyContinue).Count
$LiveprogCount = (Get-ChildItem -Path "$DistResources\liveprog" -Recurse -File -ErrorAction SilentlyContinue).Count
$ConvCount = (Get-ChildItem -Path "$DistResources\convolver" -Recurse -File -ErrorAction SilentlyContinue).Count

Write-Host "  -> 随包内置资源验证: DDC 耳机校准 ($DdcCount 文件), Liveprog 脚本 ($LiveprogCount 文件), 核心卷积 ($ConvCount 文件)" -ForegroundColor Green
# TLS-114: counts need a floor - zero resources must not pass.
if ($DdcCount -eq 0 -or $LiveprogCount -eq 0 -or $ConvCount -eq 0) {
    $msg = "bundled resources incomplete (ddc=$DdcCount liveprog=$LiveprogCount convolver=$ConvCount)"
    if ($Package) { throw "$msg; refusing to package" }
    Write-Host "  -> WARNING: $msg" -ForegroundColor DarkYellow
}

# RV27-C-03 顺序：先落 projectM 桥对、再 pack staging 补 driver/。
# pack 入口对 staging 模式同样先 check_staging 要求桥对在位
# （PM-NORM-1 缺桥拒包门不豁免）；旧顺序干净机 runner 副本无桥对
# 时 staging 补齐只警告、driver/ 不落位，dist 不自包含。
# projectM 桥（发行必需件，PM-NORM-1）：编排归 installer/packkit——
# packkit/windows/projectm.py 自 vendor 源码构建 libprojectM SDK
# 并构建桥、把桥对落进 staging。失败即 throw 中止构建，不再有
# 「未设环境变量就跳过、包里没有 MilkDrop 也照常发行」的降级
# 路径（规范见 installer/docs/07 §8.5）。
# 先清 staging 里的旧桥对，防上一轮产物冒充本轮（老事故口径）。
foreach ($f in @("auradsp_projectm_bridge.dll", "projectM-4.dll", "projectM-3.dll")) {
    $stale = Join-Path $DistPortable $f
    if (Test-Path $stale) { Remove-Item $stale -Force }
}
if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
    throw "projectM 构建需要 python，未找到——发行必需件，中止构建"
}
python "$ProjectRoot\installer\packkit\windows\projectm.py" $DistPortable
if ($LASTEXITCODE -ne 0) {
    throw "projectM 构建失败（发行必需件）——查上方 [projectm] 输出，中止构建"
}
Write-Host "  -> projectM 桥已随包 (auradsp_projectm_bridge.dll + projectM-4.dll)" -ForegroundColor Green

# 绿色目录自包含化：把 driver/ 驱动资产（ASIO 本体只进 driver/，根目录不放驱动）补进分发
# 目录，使其与便携 zip / 安装载荷同布局——直接打开目录里的应用
# 即可测全部驱动面板，不必再解压便携包（pack.py 的 staging
# 模式与打包共用同一组装函数）。资产缺失（如 -SkipDrivers 未
# 构建驱动）或驱动陈旧时仅警告不中断：目录仍可测非驱动功能。
$PackPy = Join-Path $ProjectRoot "installer\windows\pack.py"
if (Get-Command python -ErrorAction SilentlyContinue) {
    Write-Host "  补齐 dist 目录驱动资产 (pack.py --mode staging)..."
    # --no-progress-ui：本脚本是非交互全自动流水线，进度小窗会等待交互而
    # 永久阻塞（2026-12-12 实测：--build-staging 卡在此步 2 分钟无输出）。
    python $PackPy --mode staging --staging $DistPortable --config $BuildType --no-progress-ui
    if ($LASTEXITCODE -ne 0) {
        Write-Host "  -> 警告: driver 资产补齐未完成，dist 目录可能缺 driver/（详见上方 pack 输出）" -ForegroundColor DarkYellow
    }
}
else {
    Write-Host "  -> 警告: 未找到 python，跳过 driver 资产补齐（dist 目录缺 driver/）" -ForegroundColor DarkYellow
}

# 产物的规范化（2026-11-05）：写 build-info.txt（版本 / 提交 / 分支 /
# 工作区状态 / 受管产物 SHA256），使绿色包可追溯。清单自全库审查 R15 起
# 递归覆盖子目录（data/ 等），不再只记顶层——只记顶层时子目录里被替换的
# 受管产物不会被发现。
Write-Host "  写入发行产物清单 (build-info.txt)..."
$ManifestPy = Join-Path $ProjectRoot "tools\gates\dist_manifest.py"
if (Get-Command python -ErrorAction SilentlyContinue) {
    python $ManifestPy --dist-dir $DistPortable
    if ($LASTEXITCODE -ne 0) {
        throw "dist_manifest failed (exit=$LASTEXITCODE); build-info not trustworthy"
    }
    # TLS-110: append skipped steps + key payload hashes so a stale
    # payload is visible in build-info, not attributed to HEAD.
    $infoPath = Join-Path $DistPortable "build-info.txt"
    if (Test-Path $infoPath) {
        $lines = @("", "skipped_steps: " +
            $(if ($SkippedSteps.Count) { $SkippedSteps -join ',' } else { 'none' }))
        foreach ($rel in @("data\app.so", "auradsp_app.exe",
                           "driver\auradsp_engine_apo.dll")) {
            $fp = Join-Path $DistPortable $rel
            if (Test-Path $fp) {
                $h = (Get-FileHash -LiteralPath $fp -Algorithm SHA256).Hash
                $mt = (Get-Item $fp).LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss")
                $lines += "payload $rel sha256=$h mtime=$mt"
            }
        }
        Add-Content -Path $infoPath -Encoding utf8 -Value $lines
    }
}
else {
    Write-Host "  -> 警告: 未找到 python，跳过 build-info.txt（产物本身已就绪）" -ForegroundColor DarkYellow
}

# -------------------------------------------------------------------------
# Step 6: 资源全量扩展包构建与最终打包归档
# -------------------------------------------------------------------------
if ($BuildAddons) {
    Write-Host "`n[6/6] 生成独立扩展资源包 (installer/build/resources/build_packages.py)..." -ForegroundColor Yellow
Send-UiStep "[6/6] 生成独立扩展资源包..."
    python "$ProjectRoot\installer\build\resources\build_packages.py"
    if ($LASTEXITCODE -ne 0) {
        throw "build_packages.py failed (exit=$LASTEXITCODE)"
    }
}

if ($Package) {
    Write-Host "`n打包绿色便携 zip 归档..." -ForegroundColor Yellow
    # INS-4（2026-11-30 增量审查）：直压前必须过非 warn 驱动签名门。
    # 此前本路径只有 Step 5 staging 的 warn-only 检查，等于无门——
    # 2026-11-29 的未签名包正是这样出的。verify 模式只验签不打包，
    # 失败即中止，绝不带着未签名驱动出 zip。
    if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
        throw "打包前签名验证需要 python，未找到——拒绝在无签名门的情况下出包"
    }
    Write-Host "  打包前驱动签名验证 (pack.py --mode verify)..."
    # TLS-108：发行打包传 --require-driver，缺 driver/ 硬失败——
    # 旧行为是"无载荷可验，警告后通过"，仍出无驱动 zip（签名门形同虚设）。
    python $PackPy --mode verify --require-driver --staging $DistPortable --no-progress-ui
    if ($LASTEXITCODE -ne 0) {
        throw "驱动签名验证未通过 (exit=$LASTEXITCODE)，拒绝打包——详见上方 pack 输出"
    }
    $ZipPath = Join-Path $DistRoot "AuraDSP-Windows-x64.zip"
    # TLS-114: compress to a temp zip, verify with --check-archive,
    # only then replace (failed compression must not leave a
    # half-written zip where the good one was).
    $ZipTmp = Join-Path $DistRoot "AuraDSP-Windows-x64.zip.tmp"
    if (Test-Path $ZipTmp) { Remove-Item -Path $ZipTmp -Force }
    Write-Host "  压缩 dist/AuraDSP-Windows-x64 -> $ZipPath..."
    Compress-Archive -Path "$DistPortable\*" -DestinationPath $ZipTmp -CompressionLevel Optimal
    python $ManifestPy --check-archive $ZipTmp
    if ($LASTEXITCODE -ne 0) {
        Remove-Item -Path $ZipTmp -Force -ErrorAction SilentlyContinue
        throw "zip check-archive failed (exit=$LASTEXITCODE); refusing to deliver"
    }
    Move-Item -Path $ZipTmp -Destination $ZipPath -Force
    $ZipSizeMB = [math]::Round((Get-Item $ZipPath).Length / 1MB, 2)
    Write-Host "  -> 压缩包生成完成: $ZipPath ($ZipSizeMB MB)" -ForegroundColor Green
}

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host "                 AuraDSP Windows 构建全部就绪!              " -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  绿色便携目录 : $DistPortable"
Write-Host "  启动可执行程序: $DistPortable\auradsp_app.exe"
if ($Package) {
    Write-Host "  便携发布压缩包: $DistRoot\AuraDSP-Windows-x64.zip"
}
Write-Host "============================================================`n"

# 原子替换留下的旧产物目录：脚本不自动清（宿主的批量删除守卫要求人工确认），
# 只如实告知位置，避免用户以为 dist/ 里出现了莫名其妙的目录。
if ($StaleDirs.Count -gt 0) {
    Write-Host "提示: 以下旧产物目录已改名保留，可择时手动删除（每项约数百 MB）:" -ForegroundColor DarkGray
    foreach ($sd in $StaleDirs) {
        Write-Host "  $sd" -ForegroundColor DarkGray
    }
    Write-Host ""
}
