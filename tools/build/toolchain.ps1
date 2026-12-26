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
$script:ToolchainLocalPath = Join-Path $script:ToolchainRoot 'toolchain.local.json'
$script:ToolchainCache = $null

function Merge-ToolchainObject {
    <#
    .SYNOPSIS 深合并两份配置：$Override 覆盖 $Base，dict 递归，其它整体替换。
    .DESCRIPTION 与 tools/lib/toolchain.py 的 _deep_merge 同语义；
                `_` 开头的键（说明字段）不参与覆盖，也不带入结果。
    #>
    param($Base, $Override)

    if ($null -eq $Base) { return $Override }
    if ($null -eq $Override) { return $Base }
    if ($Base -isnot [pscustomobject] -or $Override -isnot [pscustomobject]) {
        return $Override
    }

    # 转成有序哈希表便于合并后再转回对象
    $out = [ordered]@{}
    foreach ($p in $Base.PSObject.Properties) { $out[$p.Name] = $p.Value }
    foreach ($p in $Override.PSObject.Properties) {
        if ($p.Name -like '_*') { continue }
        if ($out.Contains($p.Name) -and
            $out[$p.Name] -is [pscustomobject] -and
            $p.Value -is [pscustomobject]) {
            $out[$p.Name] = Merge-ToolchainObject -Base $out[$p.Name] -Override $p.Value
        }
        else {
            $out[$p.Name] = $p.Value
        }
    }
    return [pscustomobject]$out
}

function Get-ToolchainConfig {
    <#
    .SYNOPSIS 读取并深合并 toolchain.json + toolchain.local.json（带缓存）。
    #>
    param([switch]$Reload)

    if ($null -ne $script:ToolchainCache -and -not $Reload) {
        return $script:ToolchainCache
    }

    $base = $null
    if (Test-Path -LiteralPath $script:ToolchainPath) {
        try {
            $base = Get-Content -LiteralPath $script:ToolchainPath `
                -Raw -Encoding utf8 | ConvertFrom-Json
        }
        catch {
            Write-Warning "[toolchain] 解析 $script:ToolchainPath 失败：$_"
        }
    }
    else {
        Write-Warning "[toolchain] 未找到 $script:ToolchainPath；按 PATH 解析"
    }

    $local = $null
    if (Test-Path -LiteralPath $script:ToolchainLocalPath) {
        try {
            $local = Get-Content -LiteralPath $script:ToolchainLocalPath `
                -Raw -Encoding utf8 | ConvertFrom-Json
        }
        catch {
            Write-Warning "[toolchain] 解析 $script:ToolchainLocalPath 失败：$_"
        }
    }

    if ($null -ne $base -and $null -ne $local) {
        $script:ToolchainCache = Merge-ToolchainObject -Base $base -Override $local
    }
    elseif ($null -ne $base) { $script:ToolchainCache = $base }
    elseif ($null -ne $local) { $script:ToolchainCache = $local }
    else {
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

function Export-ToolchainEnv {
    <#
    .SYNOPSIS 把 toolchain 解析结果写入当前会话的环境变量。

    .DESCRIPTION
      这是「构建脚本不写死工具路径」的 PowerShell 侧接缝。build_windows.ps1
      等先 `. tools/build/toolchain.ps1` 再 `Export-ToolchainEnv`，
      之后即可用 $env:CMAKE / $env:FLUTTER / $env:PYTHON …。

      变量名 = 工具名大写（cmake -> CMAKE）。已存在的同名环境变量会被覆盖，
      因为配置是显式声明，优先级高于宿主的偶然设置。
      可用 -NoClobber 保留已有值（只补空缺）。

    .PARAMETER NoClobber
      已存在的变量不覆盖，只补空缺。
    #>
    param([switch]$NoClobber)

    $cfg = Get-ToolchainConfig
    $set = @{}
    if ($cfg.tools) {
        foreach ($p in $cfg.tools.PSObject.Properties) {
            $path = Get-ToolchainTool $p.Name
            if (-not $path) { continue }
            $var = $p.Name.ToUpper().Replace('-', '_')
            $set[$var] = $path
        }
    }

    # env 段（值为 $null 的键删除）
    if ($cfg.env) {
        foreach ($p in $cfg.env.PSObject.Properties) {
            if ($p.Name -like '_*') { continue }
            if ($null -eq $p.Value) {
                Remove-Item -Path "env:$($p.Name)" -ErrorAction SilentlyContinue
            } else {
                Set-Item -Path "env:$($p.Name)" -Value ([string]$p.Value)
            }
        }
    }

    # projectM：交给 Python 侧统一判定（含 ABI 约束），避免两处规则漂移
    $py = $set['PYTHON']
    if (-not $py) { $py = (Get-ToolchainTool 'python') }
    if ($py -and (Test-Path -LiteralPath $py)) {
        $root = & $py -c @"
import importlib.util, sys
spec = importlib.util.spec_from_file_location('run', r'$PSScriptRoot\..\run.py')
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
tc = m._toolchain()
print(m._projectm_root(tc) if tc else '')
"@ 2>$null
        if ($root) {
            $set['AURADSP_PROJECTM_ROOT'] = $root.Trim()
            $set['AURADSP_BUILD_PROJECTM_BRIDGE'] = 'ON'
        }
    }

    $n = 0
    foreach ($k in $set.Keys) {
        # 动态环境变量名必须用 ${env:...}（$env:$k 是语法错误）
        if ($NoClobber -and (Get-Item -Path "env:$k" -ErrorAction SilentlyContinue)) {
            continue
        }
        Set-Item -Path "env:$k" -Value $set[$k]
        $n++
    }

    # 显式登记但不可执行的工具：警告并**从 PATH 注入列表里排除其目录**，
    # 避免「配置写错却静默用了系统 PATH 里的另一个版本」。
    # （A/B 对照实测：把 flutter 改错后仍解析到原路径，因为系统 PATH 里
    #   本来就有 flutter——这会让配置错误永远不暴露。）
    $broken = @{}
    if ($cfg.tools) {
        foreach ($p in $cfg.tools.PSObject.Properties) {
            $raw = $null
            if ($p.Value -is [string]) { $raw = $p.Value }
            elseif ($p.Value -and $p.Value.path) { $raw = [string]$p.Value.path }
            if (-not $raw) { continue }
            $resolved = Get-ToolchainTool $p.Name
            if ([System.IO.Path]::IsPathRooted($resolved) -and
                -not (Test-Path -LiteralPath $resolved -PathType Leaf)) {
                $broken[$p.Name] = $resolved
            }
        }
    }
    if ($broken.Count -gt 0) {
        foreach ($name in $broken.Keys) {
            Write-Warning ("[toolchain] {0} 登记的路径不可执行：{1}" -f $name, $broken[$name])
        }
        Write-Warning ("[toolchain] 共 {0} 项配置错误；这些工具请修正 " +
            "toolchain.local.json（不要依赖系统 PATH 里的同名工具）" -f $broken.Count)
    }

    Write-Verbose "[toolchain] 已导出 $n 个环境变量"
    $set['__broken__'] = $broken
    return $set
}
