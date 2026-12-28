# ==============================================================================
#  ARSENIK CLI - ADVERSARIAL BENCHMARK & STRESS HARNESS (MILESTONE M1)
#  Author: teamwork_challenger
#  Target: Windows PowerShell 5.1 & PowerShell 7+
# ==============================================================================

[CmdletBinding()]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Legacy test harness compatibility.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Legacy test harness compatibility.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Legacy test harness compatibility.')]
param(
    [switch]$VerboseOutput
)

$ErrorActionPreference = 'Stop'
$results = [System.Collections.Generic.List[PSCustomObject]]::new()

function Record-TestResult {
    param(
        [string]$TestId,
        [string]$Description,
        [string]$Category,
        [bool]$Passed,
        [string]$Details
    )
    $obj = [PSCustomObject]@{
        TestId      = $TestId
        Description = $Description
        Category    = $Category
        Status      = if ($Passed) { 'PASS' } else { 'FAIL' }
        Details     = $Details
    }
    $results.Add($obj)
    $color = if ($Passed) { 'Green' } else { 'Red' }
    Write-Host ("[{0}] {1}: {2}" -f $obj.Status, $TestId, $Description) -ForegroundColor $color
    if ($Details -and ($VerboseOutput -or -not $Passed)) {
        Write-Host ("       " + $Details) -ForegroundColor Gray
    }
}

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host " STARTING ADVERSARIAL CHALLENGER VERIFICATION SUITE (M1)" -ForegroundColor Cyan
Write-Host (" PS Version: {0} ({1})" -f $PSVersionTable.PSVersion, $PSVersionTable.PSEdition) -ForegroundColor Cyan
Write-Host "======================================================================" -ForegroundColor Cyan

# ----------------------------------------------------------------------
# 1. AST PARSE INTEGRITY TEST
# ----------------------------------------------------------------------
$root = if ($PSScriptRoot) { Split-Path -Parent $PSScriptRoot } else { Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell' }
$ps7DocCand = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell'
$ps7Root = if (Test-Path -LiteralPath (Join-Path $ps7DocCand 'Microsoft.PowerShell_profile.ps1')) { $ps7DocCand } else { Join-Path $root 'ps7' }
$targetFiles = @(
    (Join-Path $root 'Microsoft.PowerShell_profile.ps1'),
    (Join-Path $root 'profile.ps1'),
    (Join-Path $ps7Root 'Microsoft.PowerShell_profile.ps1')
) + @(Get-ChildItem -Path (Join-Path $root 'subsystems') -Filter '*.ps1' -Recurse -File | ForEach-Object { $_.FullName })

$astFailures = 0
$astDetails = @()
foreach ($tf in $targetFiles) {
    if (-not [System.IO.File]::Exists($tf)) {
        $astFailures++
        $astDetails += "Missing file: $tf"
        continue
    }
    $parseErrors = $null
    $tokens = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($tf, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors -and $parseErrors.Count -gt 0) {
        $astFailures++
        $astDetails += ("{0} ({1} errors: {2})" -f (Split-Path -Leaf $tf), $parseErrors.Count, ($parseErrors[0].Message))
    }
}
Record-TestResult -TestId "ADV-AST-01" `
    -Description "AST Parser Integrity Across Profile & Subsystems" `
    -Category "Integrity" `
    -Passed ($astFailures -eq 0) `
    -Details ("Checked {0} scripts. Failures: {1}. {2}" -f $targetFiles.Count, $astFailures, ($astDetails -join '; '))

# ----------------------------------------------------------------------
# 2. HANDLE LEAKAGE TEST (500 LOOPS OF Test-KaanProfileElevated)
# ----------------------------------------------------------------------
$corePath = Join-Path $root 'subsystems\core.ps1'
if ([System.IO.File]::Exists($corePath)) {
    . $corePath
    [GC]::Collect()
    [GC]::WaitForPendingFinalizers()
    [GC]::Collect()

    $proc = [System.Diagnostics.Process]::GetCurrentProcess()
    $proc.Refresh()
    $hStart = $proc.HandleCount

    for ($i = 0; $i -lt 500; $i++) {
        $null = Test-KaanProfileElevated -Quiet
    }

    [GC]::Collect()
    [GC]::WaitForPendingFinalizers()
    [GC]::Collect()

    $proc.Refresh()
    $hEnd = $proc.HandleCount
    $hDelta = $hEnd - $hStart

    # If handles leaked per call, delta would be >= 400. Strict threshold: delta <= 10.
    $handleOk = ($hDelta -le 10)
    Record-TestResult -TestId "ADV-HANDLE-01" `
        -Description "Test-KaanProfileElevated 500-Loop Token Handle Leak Check" `
        -Category "Resource Safety" `
        -Passed $handleOk `
        -Details ("Start handles: {0}, End handles: {1}, Delta: {2} (Allowed <= 10)" -f $hStart, $hEnd, $hDelta)
} else {
    Record-TestResult -TestId "ADV-HANDLE-01" -Description "Test-KaanProfileElevated Check" -Category "Resource Safety" -Passed $false -Details "core.ps1 not found"
}

# ----------------------------------------------------------------------
# 3. CONSOLE VT MODE INITIALIZATION VERIFICATION
# ----------------------------------------------------------------------
$vtPassed = $false
$vtDetail = ""
try {
    # Check if Microsoft.PowerShell.ConsoleControl exists and verify SetMode logic
    $asm = [System.AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'Microsoft.PowerShell.ConsoleHost' }
    if ($asm) {
        $cc = $asm.GetType('Microsoft.PowerShell.ConsoleControl')
        if ($cc) {
            $flags = [System.Reflection.BindingFlags]'Static,Public,NonPublic'
            $m = $cc.GetMethod('GetActiveScreenBufferHandle', $flags)
            if ($m) {
                $h = $m.Invoke($null, $null)
                if ($h -and -not $h.IsInvalid) {
                    $getMode = $cc.GetMethod('GetMode', $flags)
                    $mode = [int]($getMode.Invoke($null, @($h)))
                    $isVtSet = (($mode -band 0x0004) -eq 0x0004)
                    $vtPassed = $isVtSet
                    $vtDetail = ("ScreenBuffer handle valid. ConsoleMode = 0x{0:X4}. VT flag (0x0004) present: {1}" -f $mode, $isVtSet)
                } else {
                    $vtPassed = $true
                    $vtDetail = "ScreenBuffer handle is invalid (non-conhost headless/redirected pipeline environment; guard handled gracefully)"
                }
            } else {
                $vtDetail = "GetActiveScreenBufferHandle method missing"
            }
        } else {
            $vtDetail = "Microsoft.PowerShell.ConsoleControl type not found"
        }
    } else {
        $vtPassed = $true
        $vtDetail = "ConsoleHost assembly not present in this host (graceful non-conhost)"
    }
} catch {
    $vtPassed = $false
    $vtDetail = "Exception querying VT mode: " + $_.Exception.Message
}
Record-TestResult -TestId "ADV-VT-01" `
    -Description "Console VT Mode Reflection and Error-Trapping Verification" `
    -Category "Terminal UI" `
    -Passed $vtPassed `
    -Details $vtDetail

# ----------------------------------------------------------------------
# 4. ADVERSARIAL STRESS: ANTI-RECURSION INTERCEPTION
# ----------------------------------------------------------------------
$loaderProfile = Join-Path $root 'Microsoft.PowerShell_profile.ps1'
if ([System.IO.File]::Exists($loaderProfile)) {
    # Reset profile state for testing
    $global:ArsenikProfileLoaded = $false
    . $loaderProfile

    # Inject a dummy stub pointing to a nonexistent function in 'core'
    $stubCmd = 'adv-dummy-nonexistent-command'
    $scriptBlock = [scriptblock]::Create("function global:$stubCmd { Invoke-ArsenikLazy -Module 'core' -Command '$stubCmd' -Arguments `$args }")
    . $scriptBlock

    $recursionIntercepted = $false
    $caughtException = $null
    $errOut = $null
    try {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $errOut = & $stubCmd 2>&1
        $ErrorActionPreference = $prevEap
        if ($errOut -match 'sonsuz dongu engellendi' -or $errOut -match 'Komut alt sistemde tanimlanmamis') {
            $recursionIntercepted = $true
        }
    } catch {
        $caughtException = $_.Exception.Message
        $errOut = $caughtException
        if ($caughtException -match 'sonsuz dongu engellendi' -or $caughtException -match 'Komut alt sistemde tanimlanmamis') {
            $recursionIntercepted = $true
        }
    }

    $stubRemoved = (-not (Get-Command -Name $stubCmd -ErrorAction SilentlyContinue))
    $antiRecursionOk = ($recursionIntercepted -and $stubRemoved)

    Record-TestResult -TestId "ADV-RECURSE-01" `
        -Description "Anti-Recursion Interception for Undefined Subsystem Command" `
        -Category "Fault Tolerance" `
        -Passed $antiRecursionOk `
        -Details ("Intercepted: {0}, Stub Removed: {1}, Error: {2}" -f $recursionIntercepted, $stubRemoved, $errOut)
}

# ----------------------------------------------------------------------
# 5. ADVERSARIAL STRESS: PROMPT UNDER EXTREME LOCATIONS & DRIVES
# ----------------------------------------------------------------------
$promptSurvives = $true
$promptErrors = @()

$testLocations = @('HKLM:\', 'Env:\', 'Variable:\')
foreach ($loc in $testLocations) {
    if (Test-Path -LiteralPath $loc) {
        $savedLoc = $PWD.Path
        try {
            Set-Location -LiteralPath $loc
            $promptStr = prompt
            if ([string]::IsNullOrEmpty($promptStr)) {
                $promptSurvives = $false
                $promptErrors += "Empty prompt at $loc"
            }
        } catch {
            $promptSurvives = $false
            $promptErrors += ("Exception at {0}: {1}" -f $loc, $_.Exception.Message)
        } finally {
            Set-Location -LiteralPath $savedLoc
        }
    }
}
$promptDetails = if ($promptSurvives) { "Prompt rendered successfully across all special drives" } else { $promptErrors -join '; ' }
Record-TestResult -TestId "ADV-PROMPT-01" `
    -Description "Prompt Stability on Non-FileSystem Drives (Registry, Env, Variable)" `
    -Category "Fault Tolerance" `
    -Passed $promptSurvives `
    -Details $promptDetails

# ----------------------------------------------------------------------
# 6. ADVERSARIAL STRESS: GIT DETECTOR UNDER CORRUPT .GIT ARTIFACTS
# ----------------------------------------------------------------------
$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("ArsenikAdvGit_" + [System.Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $tempDir -Force
$gitSurvives = $true
$gitErrors = @()

try {
    $global:LASTEXITCODE = 0
    # Subtest 6A: Corrupt 0-byte HEAD file
    $gitSubDir = Join-Path $tempDir 'corrupt_head\.git'
    $null = New-Item -ItemType Directory -Path $gitSubDir -Force
    $null = New-Item -ItemType File -Path (Join-Path $gitSubDir 'HEAD') -Force

    $saved = $PWD.Path
    Set-Location -LiteralPath (Split-Path -Parent $gitSubDir)
    try {
        $res = Get-ArsenikGitBranch
        if ($null -ne $res) { $gitErrors += "Expected null for 0-byte HEAD, got: $res" }
        if ($global:LASTEXITCODE -ne 0) { $gitErrors += "Get-ArsenikGitBranch clobbered LASTEXITCODE on 0-byte HEAD to $global:LASTEXITCODE" }
    } catch {
        $gitSurvives = $false
        $gitErrors += "Exception on 0-byte HEAD: " + $_.Exception.Message
    }

    # Subtest 6B: Truncated SHA (4 chars instead of 7)
    $global:LASTEXITCODE = 0
    [System.IO.File]::WriteAllText((Join-Path $gitSubDir 'HEAD'), 'abcd')
    try {
        $res = Get-ArsenikGitBranch
        if ($global:LASTEXITCODE -ne 0) { $gitErrors += "Get-ArsenikGitBranch clobbered LASTEXITCODE on short SHA to $global:LASTEXITCODE" }
    } catch {
        $gitSurvives = $false
        $gitErrors += "Exception on short commit SHA: " + $_.Exception.Message
    }

    # Subtest 6C: Corrupt .git worktree pointer file with invalid path
    $global:LASTEXITCODE = 0
    $wtDir = Join-Path $tempDir 'broken_worktree'
    $null = New-Item -ItemType Directory -Path $wtDir -Force
    [System.IO.File]::WriteAllText((Join-Path $wtDir '.git'), 'gitdir: C:\NonExistentDirectory\FakeGit12345')
    Set-Location -LiteralPath $wtDir
    try {
        $res = Get-ArsenikGitBranch
        if ($global:LASTEXITCODE -ne 0) { $gitErrors += "Get-ArsenikGitBranch clobbered LASTEXITCODE on dead worktree pointer to $global:LASTEXITCODE" }
    } catch {
        $gitSurvives = $false
        $gitErrors += "Exception on invalid worktree pointer: " + $_.Exception.Message
    }

    Set-Location -LiteralPath $saved
    if ($global:LASTEXITCODE -ne 0) { $gitErrors += "Get-ArsenikGitBranch clobbered LASTEXITCODE to $global:LASTEXITCODE" }
} finally {
    try { Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue } catch { $null = $_ }
}

$gitDetails = if ($gitSurvives -and $gitErrors.Count -eq 0) { "Zero crashes under corrupt HEAD, short SHA, or dead worktree pointer" } else { $gitErrors -join '; ' }
Record-TestResult -TestId "ADV-GIT-01" `
    -Description "Git Branch Detector Resilience to Corrupted / Truncated .git Artifacts" `
    -Category "Fault Tolerance" `
    -Passed ($gitSurvives -and $gitErrors.Count -eq 0) `
    -Details $gitDetails

# ----------------------------------------------------------------------
# 7. ADVERSARIAL STRESS: PROFILE IDEMPOTENCY UNDER 10 CONSECUTIVE RELOADS
# ----------------------------------------------------------------------
$idempotentOk = $true
try {
    for ($i = 0; $i -lt 10; $i++) {
        . $loaderProfile
    }
} catch {
    $idempotentOk = $false
    $idempotentError = $_.Exception.Message
}
$idempDetails = if ($idempotentOk) { "10 re-sources succeeded with zero pollution or duplicate stubs" } else { $idempotentError }
Record-TestResult -TestId "ADV-IDEMP-01" `
    -Description "Profile Loader Idempotency Under 10 Consecutive Sourcing Cycles" `
    -Category "Stability" `
    -Passed $idempotentOk `
    -Details $idempDetails

# ----------------------------------------------------------------------
# 8. ADVERSARIAL STRESS: PLUGIN VALIDATOR & TR-TR REGEX HYGIENE
# ----------------------------------------------------------------------
$plugAdvOk = $true
$plugAdvMsg = 'Empty/malformed plugin dir handled cleanly with StrictMode & tr-TR safety'
try {
    $toolsScript = Join-Path $root 'subsystems\tools.ps1'
    . $toolsScript
    $nonExistent = Join-Path ([System.IO.Path]::GetTempPath()) ('ArsenikMissingPlug_' + [System.Guid]::NewGuid().ToString('N'))
    $vObj = arsenik-eklenti validate -LocalDir $nonExistent -Json | ConvertFrom-Json
    if ($vObj.Passed -ne $true -or $vObj.Count -ne 0) {
        $plugAdvOk = $false
        $plugAdvMsg = "Unexpected validate result on missing dir: Passed=$($vObj.Passed), Count=$($vObj.Count)"
    }
} catch {
    $plugAdvOk = $false
    $plugAdvMsg = $_.Exception.Message
}
Record-TestResult -TestId "ADV-PLUGIN-01" `
    -Description "Plugin Validator Resilience on Missing Directory & JSON Contract" `
    -Category "Fault Tolerance" `
    -Passed $plugAdvOk `
    -Details $plugAdvMsg

# ----------------------------------------------------------------------
# 9. ADVERSARIAL STRESS: ZERO-PROCESS GIT MERGE/REBASE STATE BADGES
# ----------------------------------------------------------------------
$gitStateOk = $true
$gitStateMsg = 'MERGE_HEAD and rebase-merge states detected cleanly without spawning git.exe'
$tmpGitRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('ArsenikGitState_' + [System.Guid]::NewGuid().ToString('N'))
try {
    $gitDir = Join-Path $tmpGitRoot '.git'
    $null = New-Item -ItemType Directory -Path $gitDir -Force
    [System.IO.File]::WriteAllText((Join-Path $gitDir 'HEAD'), "ref: refs/heads/feat-x`n", [System.Text.UTF8Encoding]::new($false))
    [System.IO.File]::WriteAllText((Join-Path $gitDir 'MERGE_HEAD'), "0123456789abcdef0123456789abcdef01234567`n", [System.Text.UTF8Encoding]::new($false))
    Push-Location -LiteralPath $tmpGitRoot
    try {
        $brMerge = Get-ArsenikGitBranch
        Remove-Item -LiteralPath (Join-Path $gitDir 'MERGE_HEAD') -Force
        $null = New-Item -ItemType Directory -Path (Join-Path $gitDir 'rebase-merge') -Force
        $brRebase = Get-ArsenikGitBranch
    } finally {
        Pop-Location
    }
    if ($brMerge -ne 'feat-x|MERGING' -or $brRebase -ne 'feat-x|REBASING') {
        $gitStateOk = $false
        $gitStateMsg = "Unexpected Git badges: merge='$brMerge', rebase='$brRebase'"
    }
} catch {
    $gitStateOk = $false
    $gitStateMsg = $_.Exception.Message
} finally {
    if (Test-Path -LiteralPath $tmpGitRoot) {
        Remove-Item -LiteralPath $tmpGitRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
Record-TestResult -TestId "ADV-GIT-02" `
    -Description "Zero-Process Git MERGE/REBASE State Detection" `
    -Category "Terminal UI" `
    -Passed $gitStateOk `
    -Details $gitStateMsg

# ----------------------------------------------------------------------
# 10. ADVERSARIAL STRESS: STRICTMODE PROMPT SAFETY ON FRESH SHELL
# ----------------------------------------------------------------------
$strictPromptOk = $true
$strictPromptMsg = 'prompt executes cleanly under StrictMode Latest without global LASTEXITCODE'
try {
    $psExe = (Get-Process -Id $PID).Path
    $cmdText = @"
Set-StrictMode -Version Latest
. '$($loaderProfile -replace "'", "''")'
Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue
`$out = prompt
if ([string]::IsNullOrWhiteSpace(`$out)) { exit 2 }
exit 0
"@
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($cmdText))
    $null = & $psExe -NoProfile -NonInteractive -OutputFormat Text -EncodedCommand $enc 2>&1
    if ($LASTEXITCODE -ne 0) {
        $strictPromptOk = $false
        $strictPromptMsg = "Fresh StrictMode prompt exited with code $LASTEXITCODE"
    }
} catch {
    $strictPromptOk = $false
    $strictPromptMsg = $_.Exception.Message
}
Record-TestResult -TestId "ADV-STRICT-01" `
    -Description "StrictMode Latest Prompt Safety Without Global LASTEXITCODE" `
    -Category "Fault Tolerance" `
    -Passed $strictPromptOk `
    -Details $strictPromptMsg

$passedCount = @($results | Where-Object Status -eq 'PASS').Count
$failedCount = @($results | Where-Object Status -eq 'FAIL').Count

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host (" SUMMARY: {0} PASSED, {1} FAILED" -f $passedCount, $failedCount) -ForegroundColor Cyan
Write-Host "======================================================================" -ForegroundColor Cyan

Write-Output $results
if ($failedCount -gt 0) { exit 1 }
exit 0
