param(
    [Parameter(Mandatory = $true)][int]$TargetPid,
    [Parameter(Mandatory = $true)][string]$OutFile,
    [int]$IntervalSec = 1,
    [int]$MaxDurationSec = 3600
)

# Thin compatibility wrapper: implementation moved to
# installer/build/windows/gpu_sampler.ps1 (2026-12-24).
$ErrorActionPreference = "Stop"
$Target = Join-Path $PSScriptRoot "..\..\..\installer\build\windows\gpu_sampler.ps1"
$global:LASTEXITCODE = 0
& $Target @PSBoundParameters
exit $LASTEXITCODE
