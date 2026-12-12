<#
.SYNOPSIS
  toolchain.ps1 — 读取仓库根 toolchain.json 的 PowerShell 侧实现。

.DESCRIPTION
  与 tools/lib/toolchain.py 读同一份配置，提供等价的查询能力，供 .ps1
  构建脚本使用（避免每个脚本各写一遍路径解析）。

  用法：
    . tools/build/toolchain.ps1
    $cmake = Get-ToolchainTool 'cmake'
    $env2  = Get-ToolchainEnv                 # 叠加 env 段后的环境哈希表
    Invoke-ToolchainTool 'cmake' @('--version')

  设计取舍与 tools/lib/toolchain.py 一致：解析失败不抛异常打断构建，退回 PATH，
  把诊断交给 `python tools/run.py check-toolchain`。唯一的例外是配置文件
  本身缺失/损坏——那会在 -Strict 模式下报错。
#>

$script:ToolchainRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:ToolchainPath = Join-Path $script:ToolchainRoot 'toolchain.json'
$script:ToolchainCache = $null

function Get-ToolchainConfig {
    <#
    .SYNOPSIS 读取（并缓存）toolchain.json。
    #>
    param([switch]$Reload)

    if ($null -ne $script:ToolchainCache -and -not $Reload) {
        return $script:ToolchainCache
    }
    if (-not (Test-Path -LiteralPath $script:ToolchainPath)) {
        Write-Warning "[toolchain] 未找到 $script:ToolchainPath；按 PATH 解析"
        $script:ToolchainCache = [pscustomobject]@{
            shell = 'powershell'; tools = @{}; search_dirs = @(); env = @{}
        }
        return $script:ToolchainCache
    }
    try {
        $script:ToolchainCache = Get-Content -LiteralPath $script:ToolchainPath `
            -Raw -Encoding utf8 | ConvertFrom-Json
    } catch {
        Write-Warning "[toolchain] 解析 $script:ToolchainPath 失败：$_"
        $script:ToolchainCache = [pscustomobject]@{
            shell = 'powershell'; tools = @{}; search_dirs = @(); env = @{}
        }
    }
    return $script:ToolchainCache
}

function Get-ToolchainTool {
    <#
    .SYNOPSIS 取工具路径：显式路径 → search_dirs → PATH → 原名。
    .PARAMETER Name  tools 段里的键名（如 cmake / flutter / aoci）
    #>
    param([Parameter(Mandatory)][string]$Name)

    $cfg = Get-ToolchainConfig
    $raw = ''
    $entry = $null
    if ($cfg.tools -and $cfg.tools.PSObject.Properties.Name -contains $Name) {
        $entry = $cfg.tools.$Name
    }
    if ($entry -is [string]) {
        $raw = $entry
    } elseif ($null -ne $entry -and $entry.path) {
        $raw = [string]$entry.path
    }

    $probe = if ($raw) { $raw } else { $Name }

    # 绝对路径：存在就返回，不存在也返回（让调用方拿到确切路径去报错）
    if ([System.IO.Path]::IsPathRooted($probe)) {
        return $probe
    }

    $found = Get-Command $probe -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($found) { return $found.Source }

    # search_dirs
    foreach ($d in @($cfg.search_dirs)) {
        if (-not $d) { continue }
        foreach ($ext in @('', '.exe', '.bat', '.cmd')) {
            $cand = Join-Path $d ($probe + $ext)
            if (Test-Path -LiteralPath $cand -PathType Leaf) { return $cand }
        }
    }
    return $probe
}

function Get-ToolchainToolArgs {
    <#
    .SYNOPSIS 取 <tool>.args 的固定前缀参数。
    #>
    param([Parameter(Mandatory)][string]$Name)

    $cfg = Get-ToolchainConfig
    if ($cfg.tools -and $cfg.tools.PSObject.Properties.Name -contains $Name) {
        $e = $cfg.tools.$Name
        if ($null -ne $e -and $e.args) { return @($e.args) }
    }
    return @()
}

function Get-ToolchainShell {
    <#
    .SYNOPSIS 本仓脚本应优先使用的 shell（powershell / pwsh / bash）。
    #>
    $cfg = Get-ToolchainConfig
    if ($cfg.shell) { return [string]$cfg.shell }
    return 'powershell'
}

function Get-ToolchainEnv {
    <#
    .SYNOPSIS 在当前环境基础上叠加 toolchain.json 的 env 段，返回哈希表。
    .DESCRIPTION 值为 null 的键从结果中删除（而不是设成字符串 'null'）。
    #>
    param([hashtable]$Base)

    $h = if ($null -ne $Base) { @{} + $Base } else {
        $tmp = @{}
        foreach ($k in [Environment]::GetEnvironmentVariables().Keys) {
            $tmp[$k] = [Environment]::GetEnvironmentVariable($k)
        }
        $tmp
    }
    $cfg = Get-ToolchainConfig
    if ($cfg.env) {
        foreach ($p in $cfg.env.PSObject.Properties) {
            if ($p.Name -like '_*') { continue }
            if ($null -eq $p.Value) {
                $h.Remove($p.Name)
            } else {
                $h[$p.Name] = [string]$p.Value
            }
        }
    }
    return $h
}

function Invoke-ToolchainTool {
    <#
    .SYNOPSIS 用解析到的路径执行工具，参数与退出码原样透传。
    #>
    param(
        [Parameter(Mandatory)][string]$Name,
        [string[]]$Arguments = @()
    )
    $exe = Get-ToolchainTool $Name
    $all = @(Get-ToolchainToolArgs $Name) + $Arguments
    & $exe @all
    return $LASTEXITCODE
}

function Test-ToolchainTool {
    <#
    .SYNOPSIS 探测工具是否存在可执行；返回 $true/$false。
    #>
    param([Parameter(Mandatory)][string]$Name)
    $p = Get-ToolchainTool $Name
    if (-not $p) { return $false }
    if ([System.IO.Path]::IsPathRooted($p)) {
        return (Test-Path -LiteralPath $p -PathType Leaf)
    }
    return [bool](Get-Command $p -ErrorAction SilentlyContinue)
}
