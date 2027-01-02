# ==============================================================================
#  ARSENIK CLI - COLD STARTUP LATENCY SLA BENCHMARK (MILESTONE M1)
#  Author: teamwork_challenger
# ==============================================================================

[CmdletBinding()]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Legacy test harness compatibility.')]
param(
    [int]$Iterations = 10
)

$ErrorActionPreference = 'Stop'

function Measure-ProcessExecution {
    param(
        [string]$FilePath,
        [string]$Arguments
    )
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $FilePath
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $proc = $null
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $proc.WaitForExit()
        $sw.Stop()
        $stdout = $outTask.GetAwaiter().GetResult()
        $stderr = $errTask.GetAwaiter().GetResult()
        return [PSCustomObject]@{
            TotalWallClockMs = $sw.ElapsedMilliseconds
            ExitCode         = $proc.ExitCode
            Output           = $stdout.Trim()
            ErrorOutput      = $stderr.Trim()
        }
    } finally {
        if ($proc -is [System.IDisposable]) { $proc.Dispose() }
    }
}

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host " RUNNING COLD STARTUP LATENCY SLA BENCHMARK ($Iterations Iterations)" -ForegroundColor Cyan
Write-Host "======================================================================" -ForegroundColor Cyan

# --- 1. WINDOWS POWERSHELL 5.1 ---
Write-Host "`n[1/2] Benchmarking Windows PowerShell 5.1 (powershell.exe)..." -ForegroundColor Yellow

$ps5BaseRuns = @()
$ps5LoadedRuns = @()
$ps5InProcRuns = @()

$repoRootPS5 = if ($PSScriptRoot) { Split-Path -Parent $PSScriptRoot } else { Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell' }
$profilePS5 = Join-Path $repoRootPS5 'Microsoft.PowerShell_profile.ps1'

# Warmup spawn (unmeasured) to eliminate cold-cache / AV first-trial spikes on CI runners
$null = Measure-ProcessExecution -FilePath 'powershell.exe' -Arguments '-NoLogo -NonInteractive -InputFormat Text -Command exit'

for ($i = 1; $i -le $Iterations; $i++) {
    # A. Baseline (-NoProfile)
    $resBase = Measure-ProcessExecution -FilePath 'powershell.exe' -Arguments '-NoLogo -NoProfile -NonInteractive -InputFormat Text -Command exit'
    $ps5BaseRuns += $resBase.TotalWallClockMs

    # B. Loaded (Default with profile)
    $resLoaded = Measure-ProcessExecution -FilePath 'powershell.exe' -Arguments '-NoLogo -NonInteractive -InputFormat Text -Command exit'
    $ps5LoadedRuns += $resLoaded.TotalWallClockMs

    # C. In-process profile sourcing stopwatch (EncodedCommand avoids nested-quote breakage for paths with spaces)
    $escPS5 = $profilePS5.Replace("'", "''")
    $inProcCmd = "`$sw = [System.Diagnostics.Stopwatch]::StartNew(); . '$escPS5'; `$sw.Stop(); Write-Host `$sw.ElapsedMilliseconds"
    $inProcEnc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($inProcCmd))
    $resInProc = Measure-ProcessExecution -FilePath 'powershell.exe' -Arguments ('-NoLogo -NoProfile -NonInteractive -InputFormat Text -EncodedCommand ' + $inProcEnc)
    if ($resInProc.ExitCode -eq 0 -and $resInProc.Output -match '\d+') {
        $ps5InProcRuns += [int]($matches[0])
    }

    Write-Host ("  Iteration {0:D2}/{1:D2} -> Base: {2,4} ms | Loaded: {3,4} ms | Net: {4,4} ms | In-Proc: {5,4} ms" -f `
        $i, $Iterations, $resBase.TotalWallClockMs, $resLoaded.TotalWallClockMs, ($resLoaded.TotalWallClockMs - $resBase.TotalWallClockMs), $resInProc.Output) -ForegroundColor Gray
}

# --- 2. POWERSHELL 7+ ---
Write-Host "`n[2/2] Benchmarking PowerShell 7+ (pwsh.exe)..." -ForegroundColor Yellow

$ps7BaseRuns = @()
$ps7LoadedRuns = @()
$ps7InProcRuns = @()

$ps7DocCand = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Microsoft.PowerShell_profile.ps1'
$profilePS7 = if (Test-Path -LiteralPath $ps7DocCand) { $ps7DocCand } else { Join-Path $repoRootPS5 'ps7\Microsoft.PowerShell_profile.ps1' }

# Warmup spawn (unmeasured) to eliminate cold-cache / AV first-trial spikes on CI runners
$null = Measure-ProcessExecution -FilePath 'pwsh.exe' -Arguments '-NoLogo -NonInteractive -Command exit'

for ($i = 1; $i -le $Iterations; $i++) {
    # A. Baseline (-NoProfile)
    $resBase = Measure-ProcessExecution -FilePath 'pwsh.exe' -Arguments '-NoLogo -NoProfile -NonInteractive -Command exit'
    $ps7BaseRuns += $resBase.TotalWallClockMs

    # B. Loaded (Default with profile)
    $resLoaded = Measure-ProcessExecution -FilePath 'pwsh.exe' -Arguments '-NoLogo -NonInteractive -Command exit'
    $ps7LoadedRuns += $resLoaded.TotalWallClockMs

    # C. In-process profile sourcing stopwatch (EncodedCommand avoids nested-quote breakage for paths with spaces)
    $escPS7 = $profilePS7.Replace("'", "''")
    $inProcCmd = "`$sw = [System.Diagnostics.Stopwatch]::StartNew(); . '$escPS7'; `$sw.Stop(); Write-Host `$sw.ElapsedMilliseconds"
    $inProcEnc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($inProcCmd))
    $resInProc = Measure-ProcessExecution -FilePath 'pwsh.exe' -Arguments ('-NoLogo -NoProfile -NonInteractive -EncodedCommand ' + $inProcEnc)
    if ($resInProc.ExitCode -eq 0 -and $resInProc.Output -match '\d+') {
        $ps7InProcRuns += [int]($matches[0])
    }

    Write-Host ("  Iteration {0:D2}/{1:D2} -> Base: {2,4} ms | Loaded: {3,4} ms | Net: {4,4} ms | In-Proc: {5,4} ms" -f `
        $i, $Iterations, $resBase.TotalWallClockMs, $resLoaded.TotalWallClockMs, ($resLoaded.TotalWallClockMs - $resBase.TotalWallClockMs), $resInProc.Output) -ForegroundColor Gray
}

# Calculate statistics
function Get-BenchmarkStats {
    param([string]$Platform, [int[]]$Base, [int[]]$Loaded, [int[]]$InProc)

    $avgBase = ($Base | Measure-Object -Average).Average
    $avgLoaded = ($Loaded | Measure-Object -Average).Average
    $avgInProc = ($InProc | Measure-Object -Average).Average
    $minLoaded = ($Loaded | Measure-Object -Minimum).Minimum
    $maxLoaded = ($Loaded | Measure-Object -Maximum).Maximum
    $minInProc = ($InProc | Measure-Object -Minimum).Minimum
    $maxInProc = ($InProc | Measure-Object -Maximum).Maximum
    $netOverhead = $avgLoaded - $avgBase

    $hasValidSamples = ($Base.Count -eq $Iterations -and $Loaded.Count -eq $Iterations -and $InProc.Count -eq $Iterations -and $avgInProc -gt 0)
    return [PSCustomObject]@{
        Platform        = $Platform
        AvgBaselineMs   = [math]::Round($avgBase, 1)
        AvgLoadedMs     = [math]::Round($avgLoaded, 1)
        NetOverheadMs   = [math]::Round($netOverhead, 1)
        MinLoadedMs     = $minLoaded
        MaxLoadedMs     = $maxLoaded
        AvgInProcMs     = [math]::Round($avgInProc, 1)
        MinInProcMs     = $minInProc
        MaxInProcMs     = $maxInProc
        TargetSlaMs     = 200
        SlaStatus       = if ($hasValidSamples -and $netOverhead -lt 200 -and $avgInProc -lt 200) { 'PASS' } else { 'FAIL' }
    }
}

$statPS5 = Get-BenchmarkStats -Platform 'Windows PowerShell 5.1' -Base $ps5BaseRuns -Loaded $ps5LoadedRuns -InProc $ps5InProcRuns
$statPS7 = Get-BenchmarkStats -Platform 'PowerShell 7.6+' -Base $ps7BaseRuns -Loaded $ps7LoadedRuns -InProc $ps7InProcRuns

Write-Host "`n======================================================================" -ForegroundColor Cyan
Write-Host " BENCHMARK SUMMARY & SLA AUDIT (< 200 ms SLA)" -ForegroundColor Cyan
Write-Host "======================================================================" -ForegroundColor Cyan

$summaryTable = @($statPS5, $statPS7)
$summaryTable | Format-Table Platform, AvgBaselineMs, AvgLoadedMs, NetOverheadMs, AvgInProcMs, TargetSlaMs, SlaStatus -AutoSize | Out-Host

return $summaryTable
