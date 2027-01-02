# ==============================================================================
#  RUN-E2ETESTS: MASTER END-TO-END TEST RUNNER
#  Windows PowerShell 5.1 & PowerShell 7+ Dual-Compatible Standalone Runner
# ==============================================================================
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [object[]]$Tier = @(1, 2, 3, 4),

    [Parameter(Position = 1)]
    [string[]]$Feature = @(),

    [ValidateSet('Current', 'PowerShell', 'Pwsh', 'Both')]
    [string]$Engine = 'Current',

    [switch]$VerboseOutput,
    [switch]$PassThru
)

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$tiersDir = Join-Path $scriptDir 'Tiers'
$frameworkScript = Join-Path $scriptDir 'TestFramework.ps1'

if (-not (Test-Path -LiteralPath $frameworkScript)) {
    Write-Error ('Test framework harness not found at: ' + $frameworkScript)
    exit 2
}

# Source the test assertion framework
. $frameworkScript

# Handle -Engine Both / PowerShell / Pwsh delegation if requested and not in target engine
$tierArg = ($Tier | ForEach-Object { [string]$_ }) -join ','
$childArgs = @('-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $MyInvocation.MyCommand.Path, '-Tier', $tierArg, '-Engine', 'Current')
if ($Feature.Count -gt 0) { $childArgs += @('-Feature', ($Feature -join ',')) }
if ($VerboseOutput) { $childArgs += '-VerboseOutput' }

if ($Engine -eq 'Both') {
    Write-Host "`n==========================================================================" -ForegroundColor Cyan
    Write-Host " [CROSS-ENGINE E2E TEST RUN] Executing on Windows PowerShell 5.1 & PS 7+" -ForegroundColor White
    Write-Host "==========================================================================" -ForegroundColor Cyan

    Write-Host "`n>>> [ENGINE 1/2] Windows PowerShell 5.1 (DesktopCLR)..." -ForegroundColor Yellow
    $p51Result = & powershell.exe @childArgs
    $p51Exit = $LASTEXITCODE
    $p51Result | Out-Host

    Write-Host "`n>>> [ENGINE 2/2] PowerShell 7+ (CoreCLR)..." -ForegroundColor Yellow
    $p7Result = & pwsh.exe @childArgs
    $p7Exit = $LASTEXITCODE
    $p7Result | Out-Host

    $anyFailed = ($p51Exit -ne 0 -or $p7Exit -ne 0)
    $totalFails = [math]::Abs($p51Exit) + [math]::Abs($p7Exit)
    Write-Host "`n==========================================================================" -ForegroundColor Cyan
    Write-Host (' [DUAL-ENGINE SUMMARY] PS 5.1 Exit: {0} | PS 7 Exit: {1} | Total Failed: {2}' -f $p51Exit, $p7Exit, $totalFails) -ForegroundColor $(if (-not $anyFailed) { 'Green' } else { 'Red' })
    Write-Host "==========================================================================" -ForegroundColor Cyan
    if ($PassThru) {
        return [PSCustomObject]@{
            Engine    = 'Both'
            PS51Exit  = $p51Exit
            PS7Exit   = $p7Exit
            Failed    = $totalFails
            Succeeded = (-not $anyFailed)
        }
    }
    exit $(if ($totalFails -gt 255) { 255 } else { $totalFails })
} elseif ($Engine -eq 'PowerShell' -and $PSVersionTable.PSVersion.Major -gt 5) {
    & powershell.exe @childArgs
    exit $LASTEXITCODE
} elseif ($Engine -eq 'Pwsh' -and $PSVersionTable.PSVersion.Major -le 5) {
    & pwsh.exe @childArgs
    exit $LASTEXITCODE
}

# Initialize test accumulator
Initialize-TestFramework -VerboseOutput:$VerboseOutput

# Normalize Tier input
$normalizedTiers = @(
    foreach ($t in $Tier) {
        if ($t -is [string] -and $t -match ',') {
            $t -split ',' | ForEach-Object { [int]$_.Trim() }
        } elseif ($t) {
            [int]$t
        }
    }
)
if ($normalizedTiers.Count -eq 0) { $normalizedTiers = @(1, 2, 3, 4) }

Write-Host "==========================================================================" -ForegroundColor Cyan
Write-Host (' ARSENIK E2E TEST SUITE RUNNER  [{0} {1}]' -f $PSVersionTable.PSEdition, $PSVersionTable.PSVersion) -ForegroundColor White
Write-Host "==========================================================================" -ForegroundColor Cyan
Write-Host (' Target Tiers: {0}' -f ($normalizedTiers -join ', ')) -ForegroundColor Gray
if ($Feature.Count -gt 0) {
    Write-Host (' Filtered Features: {0}' -f ($Feature -join ', ')) -ForegroundColor Gray
}

$swGlobal = [System.Diagnostics.Stopwatch]::StartNew()

# Execute Tier 1
if ($normalizedTiers -contains 1) {
    $t1File = Join-Path $tiersDir 'Tier1_FeatureCoverage.ps1'
    if (Test-Path -LiteralPath $t1File) {
        . $t1File
    } else {
        Write-Warning ('Tier 1 file not found: ' + $t1File)
    }
}

# Execute Tier 2
if ($normalizedTiers -contains 2) {
    $t2File = Join-Path $tiersDir 'Tier2_BoundaryCorner.ps1'
    if (Test-Path -LiteralPath $t2File) {
        . $t2File
    } else {
        Write-Warning ('Tier 2 file not found: ' + $t2File)
    }
}

# Execute Tier 3
if ($normalizedTiers -contains 3) {
    $t3File = Join-Path $tiersDir 'Tier3_CrossFeature.ps1'
    if (Test-Path -LiteralPath $t3File) {
        . $t3File
    } else {
        Write-Warning ('Tier 3 file not found: ' + $t3File)
    }
}

# Execute Tier 4
if ($normalizedTiers -contains 4) {
    $t4File = Join-Path $tiersDir 'Tier4_RealWorld.ps1'
    if (Test-Path -LiteralPath $t4File) {
        . $t4File
    } else {
        Write-Warning ('Tier 4 file not found: ' + $t4File)
    }
}

$swGlobal.Stop()
$allResults = Get-TestResults

# Apply Feature filter if specified (normalize comma-separated values from -Engine Both child delegation)
$normalizedFeatures = @(
    foreach ($feat in $Feature) {
        if ($feat -is [string] -and $feat.Contains(',')) {
            $feat -split ',' | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
        } elseif (-not [string]::IsNullOrWhiteSpace([string]$feat)) {
            ([string]$feat).Trim()
        }
    }
)
if ($normalizedFeatures.Count -gt 0) {
    $filteredResults = @($allResults | Where-Object {
        $item = $_
        $matched = $false
        foreach ($f in $normalizedFeatures) {
            if ($item.Feature -like "*$f*" -or $item.Suite -like "*$f*") { $matched = $true; break }
        }
        $matched
    })
} else {
    $filteredResults = $allResults
}

# Calculate statistics
$totalCount = $filteredResults.Count
$passedCount = @($filteredResults | Where-Object { $_.Passed }).Count
$failedCount = @($filteredResults | Where-Object { -not $_.Passed }).Count
$durationSec = [Math]::Round($swGlobal.Elapsed.TotalSeconds, 2)

# Group statistics by Tier
Write-Host "`n==========================================================================" -ForegroundColor Cyan
Write-Host "                     E2E TEST EXECUTION SUMMARY                           " -ForegroundColor White
Write-Host "==========================================================================" -ForegroundColor Cyan

$tierGroups = $filteredResults | Group-Object Tier | Sort-Object Name
foreach ($tg in $tierGroups) {
    $tTotal = $tg.Group.Count
    $tPassed = @($tg.Group | Where-Object { $_.Passed }).Count
    $tFailed = @($tg.Group | Where-Object { -not $_.Passed }).Count
    $tierColor = if ($tFailed -eq 0) { 'Green' } else { 'Yellow' }

    Write-Host ('  Tier {0,-2} : {1,3} Total | {2,3} Passed | {3,3} Failed' -f $tg.Name, $tTotal, $tPassed, $tFailed) -ForegroundColor $tierColor
}

Write-Host "--------------------------------------------------------------------------" -ForegroundColor DarkGray
$overallColor = if ($failedCount -eq 0) { 'Green' } else { 'Red' }
Write-Host ('  OVERALL : {0,3} Total | {1,3} Passed | {2,3} Failed | Duration: {3}s' -f $totalCount, $passedCount, $failedCount, $durationSec) -ForegroundColor $overallColor
Write-Host "==========================================================================" -ForegroundColor Cyan

# Display failure details
if ($failedCount -gt 0) {
    Write-Host "`nFailed Test Details:" -ForegroundColor Red
    $failedTests = @($filteredResults | Where-Object { -not $_.Passed })
    $idx = 0
    foreach ($ft in $failedTests) {
        $idx++
        Write-Host ('  [{0}] Tier {1} | {2} > {3}' -f $idx, $ft.Tier, $ft.Suite, $ft.TestName) -ForegroundColor DarkRed
        Write-Host ('      Error: {0}' -f $ft.Message) -ForegroundColor Yellow
    }
}

if ($PassThru) {
    return [PSCustomObject]@{
        Total      = $totalCount
        Passed     = $passedCount
        Failed     = $failedCount
        DurationS  = $durationSec
        Results    = $filteredResults
    }
}

if ($failedCount -gt 0) {
    $code = if ($failedCount -gt 255) { 255 } else { $failedCount }
    exit $code
}

exit 0
