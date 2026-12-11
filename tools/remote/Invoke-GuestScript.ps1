# Invoke-GuestScript.ps1 - run a Python script on the guest VM (vm-win10)
# from the dev machine, with stdout/stderr captured to local log files.
#
# Why this shape: nested interactive ssh sessions through the Tailscale
# relay have repeatedly wedged for tens of minutes. The reliable pattern
# is Start-Process ssh -Wait with redirected output to files, then read
# the files. Run this script itself via Invoke-DevTask.ps1 (schtasks)
# for long jobs so a hung ssh client cannot hold your session hostage.
#
# Usage:
#   .\Invoke-GuestScript.ps1 -Script guest_telemetry.py -Tag tele1 `
#       -KnownHostsFile C:\path\to\known_hosts `
#       [-GuestHost 192.168.204.129] [-GuestUser li] [-Key C:\Users\likr\guest_key]
# The script file must sit next to this one (it is copied to the guest
# home first). Python args go in -PyArgs as ONE string (arrays do not
# survive nested ssh/powershell quoting):
#   .\Invoke-GuestScript.ps1 -Script guest_telemetry.py -Tag t -PyArgs '--samples 40 --interval 0.3'
param(
    [Parameter(Mandatory = $true)][string]$Script,
    [Parameter(Mandatory = $true)][string]$Tag,
    [string]$GuestHost = '192.168.204.129',
    [string]$GuestUser = 'li',
    [string]$Key = 'C:\Users\likr\guest_key',
    [Parameter(Mandatory = $true)][string]$KnownHostsFile,
    [string]$WorkDir = 'C:\Users\likr',
    [string]$PyArgs = '',
    [int]$TimeoutSec = 1800
)
$ErrorActionPreference = 'Stop'
# TLS-94: parameter whitelist (Tag feeds file names, Script a guest path)
if ($Tag -notmatch '^[A-Za-z0-9_-]+$') { throw "invalid Tag: $Tag" }
if ($Script -notmatch '^[A-Za-z0-9_-]+\.py$') {
    throw "invalid Script (plain .py basename only): $Script"
}
if ($TimeoutSec -lt 1) { throw "TimeoutSec must be >= 1" }
if (-not (Test-Path $KnownHostsFile)) { throw "known_hosts not found: $KnownHostsFile" }
$src = Join-Path $PSScriptRoot $Script
if (-not (Test-Path $src)) { throw "script not found: $src" }
$resultLog = Join-Path $WorkDir ("guestrun_{0}.log" -f $Tag)
$outLog = Join-Path $WorkDir ("guestrun_{0}_out.log" -f $Tag)
$errLog = Join-Path $WorkDir ("guestrun_{0}_err.log" -f $Tag)
"start $(Get-Date -Format HH:mm:ss) script=$Script tag=$Tag" | Out-File $resultLog
& scp -i $Key -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$KnownHostsFile" -o ConnectTimeout=8 $src ("{0}@{1}:C:/Users/{2}/{3}" -f $GuestUser, $GuestHost, $GuestUser, $Script)
# F-7 (review 2026-11-24): a failed scp must stop the run -- otherwise
# ssh happily executes the guest's stale copy from a previous run and
# its output is filed as this run's result.
if ($LASTEXITCODE -ne 0) { throw "scp to guest failed (rc=$LASTEXITCODE); refusing to run a possibly stale copy of $Script" }
$pyArgSuffix = ''
if ($PyArgs) { $pyArgSuffix = ' ' + $PyArgs }
$remote = "python C:\Users\$GuestUser\$Script$pyArgSuffix"
# F-7: ServerAlive bounds a wedged relay to ~60s instead of the
# tens-of-minutes hang this script's header warns about; ConnectTimeout
# alone only covers connection establishment.
$p = Start-Process ssh -ArgumentList '-i', $Key, '-o', 'StrictHostKeyChecking=yes', '-o', ('"UserKnownHostsFile={0}"' -f $KnownHostsFile), '-o', 'ConnectTimeout=8', '-o', 'ServerAliveInterval=15', '-o', 'ServerAliveCountMax=4', ("{0}@{1}" -f $GuestUser, $GuestHost), $remote -PassThru -RedirectStandardOutput $outLog -RedirectStandardError $errLog -NoNewWindow
# TLS-94: total timeout - a wedged guest run must not hang forever
if (-not $p.WaitForExit($TimeoutSec * 1000)) {
    try { $p.Kill() } catch {}
    "TIMEOUT after ${TimeoutSec}s; ssh client killed" | Out-File $resultLog -Append -Encoding utf8
    Get-Content $outLog -Encoding UTF8 -ErrorAction SilentlyContinue | Out-File $resultLog -Append -Encoding utf8
    Get-Content $errLog -Encoding UTF8 -ErrorAction SilentlyContinue | Out-File $resultLog -Append -Encoding utf8
    Get-Content $resultLog -Encoding UTF8
    exit 124
}
"ssh rc=$($p.ExitCode)" | Out-File $resultLog -Append -Encoding utf8
Get-Content $outLog -Encoding UTF8 -ErrorAction SilentlyContinue | Out-File $resultLog -Append -Encoding utf8
# TLS-94: stderr in full - the traceback tail is the diagnostic part
# (old version kept only the first 5 lines)
Get-Content $errLog -Encoding UTF8 -ErrorAction SilentlyContinue | Out-File $resultLog -Append -Encoding utf8
"DONE" | Out-File $resultLog -Append -Encoding utf8
Get-Content $resultLog -Encoding UTF8
# TLS-94: propagate the guest exit code (old version always exited 0)
exit $p.ExitCode
