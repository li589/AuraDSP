param(
    [Parameter(Mandatory = $true)][int]$TargetPid,
    [Parameter(Mandatory = $true)][string]$OutFile,
    [int]$IntervalSec = 1,
    [int]$MaxDurationSec = 3600
)

# GPU sampler for perf_regression.py (ASCII only: Windows PowerShell 5.1
# reads UTF-8-without-BOM as ANSI, so non-ASCII comments can break parsing).
# Output columns (tab separated):
#   t_ms  gpu_total  gpu_3d  dedicated  shared
# dedicated/shared are bytes. Filter counters by instance "pid_<pid>_".
if ($IntervalSec -lt 1) { throw "IntervalSec must be >= 1" }
if ($MaxDurationSec -lt 1) { throw "MaxDurationSec must be >= 1" }
$sep = [char]9
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$sw = [System.Diagnostics.Stopwatch]::StartNew()
"t_ms${sep}gpu_total${sep}gpu_3d${sep}dedicated${sep}shared" |
    Out-File -FilePath $OutFile -Encoding utf8

# TLS-101: probe counter availability first. Counter names are
# localized on non-English Windows; silently emitting zero rows
# forever made "sampler broken" indistinguishable from "no GPU".
try {
    $probe = Get-Counter -Counter '\GPU Engine(*)\Utilization Percentage' -ErrorAction Stop
    if (-not $probe.CounterSamples) { throw "no samples" }
} catch {
    "# ERROR: GPU counters unavailable (localized counter names?): $($_.Exception.Message)" |
        Out-File -FilePath $OutFile -Append -Encoding utf8
    exit 2
}

while ($true) {
    # TLS-101: stop when the target process is gone or the cap hits,
    # so an orphaned sampler cannot grow OutFile without bound.
    if (-not (Get-Process -Id $TargetPid -ErrorAction SilentlyContinue)) {
        "# target pid $TargetPid exited" |
            Out-File -FilePath $OutFile -Append -Encoding utf8
        break
    }
    if ($sw.Elapsed.TotalSeconds -ge $MaxDurationSec) {
        "# max duration ${MaxDurationSec}s reached" |
            Out-File -FilePath $OutFile -Append -Encoding utf8
        break
    }
    $t = $sw.ElapsedMilliseconds
    $total = 0.0
    $three = 0.0
    $ded = 0.0
    $shr = 0.0
    $matched = $false
    try {
        $samples = (Get-Counter -Counter '\GPU Engine(*)\Utilization Percentage',
            '\GPU Process Memory(*)\Dedicated Usage',
            '\GPU Process Memory(*)\Shared Usage' `
                -ErrorAction SilentlyContinue).CounterSamples
        foreach ($x in $samples) {
            if ($x.InstanceName -notmatch ("pid_" + $TargetPid + "_")) { continue }
            $matched = $true
            if ($x.Path -like '*Utilization Percentage*') {
                $total += $x.CookedValue
                if ($x.InstanceName -like '*engtype_3d*') { $three += $x.CookedValue }
            } elseif ($x.Path -like '*Dedicated Usage*') {
                $ded += $x.CookedValue
            } elseif ($x.Path -like '*Shared Usage*') {
                $shr += $x.CookedValue
            }
        }
    } catch {}
    if (-not $matched) {
        # Counter instance may not exist yet; still emit a zero row so callers
        # can distinguish "no GPU activity" from "sampler never started".
    }
    # InvariantCulture: F2 must not emit a comma decimal separator
    [string]::Format($inv, "{0}${sep}{1:F2}${sep}{2:F2}${sep}{3:F0}${sep}{4:F0}",
            $t, $total, $three, $ded, $shr) |
        Out-File -FilePath $OutFile -Append -Encoding utf8
    Start-Sleep -Milliseconds (1000 * $IntervalSec)
}
