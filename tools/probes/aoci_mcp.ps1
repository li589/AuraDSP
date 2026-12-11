# aoci_mcp.ps1 — 长驻 AOCI MCP 会话驱动（单次调用）
#
# 背景（2026-12-10 实证）：本仓 AOCI 为 Volumes v1 布局，CLI 的
# `index update` / `index agent plan` / `update-entry` 一律返回
#「该命令或兼容写入路径不支持修改Volumes v1正式认知」，写入只能走 MCP。
# 另外本会话环境带 `GIT_CONFIG_COUNT=1` 却缺 `GIT_CONFIG_KEY_0`，
# 会让 AOCI 内部 git 调用报 `safe_inventory_git_query_failed`，
# 因此子进程必须剥离这三个变量。
#
# 用法：
#   pwsh -File tools/probes/aoci_mcp.ps1 -Tool aoci_maintain -ArgsJson '{}'
#   pwsh -File tools/probes/aoci_mcp.ps1 -Tool aoci_update_entry -ArgsJsonPath tmp\batch.json
#
# 输出：工具返回的 result 原文（JSON）。
param(
    [Parameter(Mandatory = $true)][string]$Tool,
    [string]$ArgsJson = '{}',
    [string]$ArgsJsonPath = '',
    [string]$AociExe = '',
    [string]$Repo = '',
    [int]$TimeoutSec = 900
)

# TLS-128: no hardcoded dev-machine paths. Repo defaults to the
# clone this script lives in; exe from -AociExe / $env:AOCI_EXE / PATH.
if (-not $Repo) {
    $Repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}
if (-not $AociExe) { $AociExe = $env:AOCI_EXE }
if (-not $AociExe) {
    $cmd = Get-Command aoci -ErrorAction SilentlyContinue
    if ($cmd) { $AociExe = $cmd.Source }
}
if (-not $AociExe -or -not (Test-Path $AociExe)) {
    throw "aoci exe not found (pass -AociExe or set AOCI_EXE): $AociExe"
}
if (-not (Test-Path $Repo)) { throw "repo not found: $Repo" }

if ($ArgsJsonPath) {
    $ArgsJson = Get-Content -Path $ArgsJsonPath -Raw -Encoding utf8
}

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $AociExe
$psi.Arguments = "mcp --repo `"$Repo`""
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.UseShellExecute = $false
$psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
$psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
# 剥离坏掉的 git 配置环境（否则 AOCI 内部 git 查询失败）
foreach ($k in @('GIT_CONFIG_COUNT', 'GIT_CONFIG_KEY_0', 'GIT_CONFIG_VALUE_0')) {
    [void]$psi.EnvironmentVariables.Remove($k)
}

$proc = [System.Diagnostics.Process]::Start($psi)
# TLS-129: drain stderr asynchronously so a chatty server cannot
# fill the pipe and deadlock the session.
$errLines = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
$errHandler = {
    if ($EventArgs.Data) { $Event.MessageData.Enqueue($EventArgs.Data) }
}
Register-ObjectEvent -InputObject $proc -EventName ErrorDataReceived `
    -Action $errHandler -MessageData $errLines | Out-Null
$proc.BeginErrorReadLine()

function Send-Line([string]$line) {
    $proc.StandardInput.WriteLine($line)
    $proc.StandardInput.Flush()
}

function Read-ResultLine([int]$id) {
    # TLS-129: async read with a real deadline (blocking ReadLine
    # made TimeoutSec unenforceable when the server never replies).
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $task = $proc.StandardOutput.ReadLineAsync()
        $remainMs = [int](($deadline - (Get-Date)).TotalMilliseconds)
        if ($remainMs -le 0 -or -not $task.Wait($remainMs)) { break }
        $line = $task.Result
        if ($null -eq $line) { break }
        if ($line -notmatch '"jsonrpc"') { continue }
        try { $msg = $line | ConvertFrom-Json } catch { continue }
        if ($msg.id -eq $id) { return $line }
    }
    return $null
}

try {
    Send-Line '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"aoci-mcp-driver","version":"1"}}}'
    $init = Read-ResultLine 1
    if ($null -eq $init) {
        # TLS-129: initialize failure aborts instead of continuing blind
        $errText = ($errLines.ToArray() -join "`n")
        Write-Error "initialize failed/timeout. stderr: $errText"
        exit 2
    }
    Send-Line '{"jsonrpc":"2.0","method":"notifications/initialized"}'

    $payload = '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"' + $Tool + '","arguments":' + $ArgsJson + '}}'
    Send-Line $payload
    $result = Read-ResultLine 2
    if ($null -eq $result) {
        $errText = ($errLines.ToArray() -join "`n")
        Write-Error "TIMEOUT/EOF waiting for $Tool (${TimeoutSec}s). stderr: $errText"
        exit 2
    }
    Write-Output $result
}
finally {
    try { $proc.Kill() } catch { }
    try { [void]$proc.WaitForExit(5000) } catch { }
}
