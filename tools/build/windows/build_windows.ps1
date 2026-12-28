<#
.SYNOPSIS
    Thin compatibility wrapper: Windows full-stack build implementation
    moved to installer/build/windows/build_windows.ps1 (2026-12-24).
    All parameters are forwarded unchanged.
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
    [switch]$SkipTestTargets = $false,
    [switch]$Force,
    [switch]$NoForce
)

$ErrorActionPreference = "Stop"
$Target = Join-Path $PSScriptRoot "..\..\..\installer\build\windows\build_windows.ps1"
$global:LASTEXITCODE = 0
& $Target @PSBoundParameters
exit $LASTEXITCODE
