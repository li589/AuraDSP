param(
    [Parameter(Mandatory=$true)]
    [string]$Command
)

# Thin compatibility wrapper: implementation moved to
# installer/build/windows/remote_win10.ps1 (2026-12-24).
$ErrorActionPreference = "Stop"
$Target = Join-Path $PSScriptRoot "..\..\..\installer\build\windows\remote_win10.ps1"
$global:LASTEXITCODE = 0
& $Target @PSBoundParameters
exit $LASTEXITCODE
