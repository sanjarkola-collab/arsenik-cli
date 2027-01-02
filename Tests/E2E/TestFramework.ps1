# ==============================================================================
#  ARSENIK E2E TEST FRAMEWORK (Windows PowerShell 5.1 & PowerShell 7+ Dual-Compat)
#  Zero-dependency, standalone assertion DSL, test runner & process isolator
# ==============================================================================

# Script-level test accumulator
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseOutputTypeCorrectly', '', Justification = 'Function returns composite, nullable, or -Json switch-dependent output.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Existing test/helper API name kept for backward compatibility.')]
param()

$script:TestResults = [System.Collections.Generic.List[PSCustomObject]]::new()
$script:CurrentSuite = ''
$script:CurrentTier = 0
$script:CurrentFeature = ''
$script:VerboseReporting = $false

function global:Initialize-TestFramework {
    [CmdletBinding()]
    param(
        [int]$Tier = 0,
        [string]$Feature = '',
        [switch]$VerboseOutput
    )
    $script:TestResults.Clear()
    $script:CurrentSuite = ''
    $script:CurrentTier = $Tier
    $script:CurrentFeature = $Feature
    $script:VerboseReporting = [bool]$VerboseOutput
}

function global:Get-ProjectRoot {
    <#
    .SYNOPSIS
        Resolves canonical profile repository root.
    #>
    [OutputType([string])]
    param()
    $root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    if (Test-Path -LiteralPath (Join-Path $root 'Microsoft.PowerShell_profile.ps1')) {
        return $root
    }
    # Fallback to standard Documents\WindowsPowerShell location
    $standardPath = Join-Path ([System.Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell'
    if (Test-Path -LiteralPath (Join-Path $standardPath 'Microsoft.PowerShell_profile.ps1')) {
        return $standardPath
    }
    return $root
}

function global:Describe {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$Name,
        [Parameter(Mandatory = $true, Position = 1)][scriptblock]$ScriptBlock,
        [int]$Tier = 1,
        [string]$Feature = ''
    )
    $prevSuite = $script:CurrentSuite
    $prevTier = $script:CurrentTier
    $prevFeature = $script:CurrentFeature

    $script:CurrentSuite = $Name
    if ($Tier -gt 0) { $script:CurrentTier = $Tier }
    if (-not [string]::IsNullOrWhiteSpace($Feature)) { $script:CurrentFeature = $Feature }

    Write-Host ("`n=== [Tier {0}] {1} ===" -f $script:CurrentTier, $Name) -ForegroundColor Cyan

    try {
        & $ScriptBlock
    } catch {
        $msg = ('Suite setup/execution failure in {0}: {1}' -f $Name, $_.Exception.Message)
        Write-Host ('  [SUITE ERROR] {0}' -f $msg) -ForegroundColor Red
        $script:TestResults.Add([PSCustomObject]@{
            Suite       = $Name
            Tier        = $script:CurrentTier
            Feature     = $script:CurrentFeature
            TestName    = 'Suite Execution'
            Passed      = $false
            Message     = $msg
            DurationMs  = 0
        })
    } finally {
        $script:CurrentSuite = $prevSuite
        $script:CurrentTier = $prevTier
        $script:CurrentFeature = $prevFeature
    }
}

function global:Context {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$Name,
        [Parameter(Mandatory = $true, Position = 1)][scriptblock]$ScriptBlock
    )
    $prevSuite = $script:CurrentSuite
    $script:CurrentSuite = ('{0} > {1}' -f $script:CurrentSuite, $Name)
    try {
        & $ScriptBlock
    } finally {
        $script:CurrentSuite = $prevSuite
    }
}

function global:It {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$Name,
        [Parameter(Mandatory = $true, Position = 1)][scriptblock]$ScriptBlock
    )
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $testPassed = $true
    $failureMessage = ''

    try {
        & $ScriptBlock
    } catch {
        $testPassed = $false
        $failureMessage = $_.Exception.Message
    } finally {
        $sw.Stop()
    }

    $result = [PSCustomObject]@{
        Suite       = $script:CurrentSuite
        Tier        = $script:CurrentTier
        Feature     = $script:CurrentFeature
        TestName    = $Name
        Passed      = $testPassed
        Message     = $failureMessage
        DurationMs  = [Math]::Round($sw.Elapsed.TotalMilliseconds, 2)
    }
    $script:TestResults.Add($result)

    if ($testPassed) {
        if ($script:VerboseReporting) {
            Write-Host ('  [PASS] {0} ({1} ms)' -f $Name, $result.DurationMs) -ForegroundColor Green
        }
    } else {
        Write-Host ('  [FAIL] {0} ({1} ms)' -f $Name, $result.DurationMs) -ForegroundColor Red
        Write-Host ('         Reason: {0}' -f $failureMessage) -ForegroundColor DarkRed
    }
}

# --- Assertions ---

function global:Assert-True {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]$Actual,
        [Parameter(Position = 1)][string]$Message = 'Expected condition to be True, but was False'
    )
    if (-not [bool]$Actual) {
        throw [System.InvalidOperationException]::new($Message)
    }
}

function global:Assert-False {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]$Actual,
        [Parameter(Position = 1)][string]$Message = 'Expected condition to be False, but was True'
    )
    if ([bool]$Actual) {
        throw [System.InvalidOperationException]::new($Message)
    }
}

function global:Assert-Equal {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]$Actual,
        [Parameter(Position = 1)]$Expected,
        [Parameter(Position = 2)][string]$Message = ''
    )
    if ($Actual -ne $Expected) {
        $detail = if ($Message) { $Message } else { ('Expected [{0}] but got [{1}]' -f $Expected, $Actual) }
        throw [System.InvalidOperationException]::new($detail)
    }
}

function global:Assert-NotEqual {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]$Actual,
        [Parameter(Position = 1)]$Expected,
        [Parameter(Position = 2)][string]$Message = ''
    )
    if ($Actual -eq $Expected) {
        $detail = if ($Message) { $Message } else { ('Expected values not to be equal, but both were [{0}]' -f $Actual) }
        throw [System.InvalidOperationException]::new($detail)
    }
}

function global:Assert-Null {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]$Actual,
        [Parameter(Position = 1)][string]$Message = 'Expected value to be Null'
    )
    if ($null -ne $Actual) {
        throw [System.InvalidOperationException]::new($Message)
    }
}

function global:Assert-NotNull {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]$Actual,
        [Parameter(Position = 1)][string]$Message = 'Expected value not to be Null'
    )
    if ($null -eq $Actual) {
        throw [System.InvalidOperationException]::new($Message)
    }
}

function global:Assert-Match {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][AllowEmptyString()][AllowNull()][string]$Actual = '',
        [Parameter(Mandatory = $true, Position = 1)][string]$Pattern,
        [Parameter(Position = 2)][string]$Message = ''
    )
    if ([string]::IsNullOrEmpty($Actual) -or ($Actual -notmatch $Pattern)) {
        $detail = if ($Message) { $Message } else { ('Expected text to match pattern [{0}] but got [{1}]' -f $Pattern, $Actual) }
        throw [System.InvalidOperationException]::new($detail)
    }
}

function global:Assert-NotMatch {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][AllowEmptyString()][AllowNull()][string]$Actual = '',
        [Parameter(Mandatory = $true, Position = 1)][string]$Pattern,
        [Parameter(Position = 2)][string]$Message = ''
    )
    if (-not [string]::IsNullOrEmpty($Actual) -and ($Actual -match $Pattern)) {
        $detail = if ($Message) { $Message } else { ('Expected text NOT to match pattern [{0}]' -f $Pattern) }
        throw [System.InvalidOperationException]::new($detail)
    }
}

function global:Assert-Throws {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)][scriptblock]$ScriptBlock,
        [Parameter(Position = 1)][string]$ExpectedError = '',
        [Parameter(Position = 2)][string]$Message = ''
    )
    $threw = $false
    $errMessage = ''
    try {
        & $ScriptBlock
    } catch {
        $threw = $true
        $errMessage = $_.Exception.Message
    }
    if (-not $threw) {
        $detail = if ($Message) { $Message } else { 'Expected exception was not thrown' }
        throw [System.InvalidOperationException]::new($detail)
    }
    if ($ExpectedError -and ($errMessage -notmatch $ExpectedError)) {
        throw [System.InvalidOperationException]::new(('Threw unexpected error: [{0}], expected match: [{1}]' -f $errMessage, $ExpectedError))
    }
}

# --- Environment & Isolation Helpers ---

function global:Test-ScriptSyntax {
    <#
    .SYNOPSIS
        Parses a .ps1 script using PowerShell AST Parser and returns syntax errors.
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.Language.ParseError[]])]
    param(
        [Parameter(Mandatory = $true)][string]$Path
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        throw [System.IO.FileNotFoundException]::new(('Script file not found: ' + $Path))
    }
    $tokens = $null
    $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    return @($errors)
}

function global:Invoke-InCleanShell {
    <#
    .SYNOPSIS
        Executes a scriptblock inside a brand new, isolated child process (powershell or pwsh).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][scriptblock]$ScriptBlock,
        [ValidateSet('powershell', 'pwsh')][string]$Engine = 'powershell',
        [int]$TimeoutMs = 15000
    )
    $sbStr = $ScriptBlock.ToString()
    if ($sbStr -match '^\s*param\(\$dir\)') {
        $callerDir = (Get-Variable -Name mockDir -Scope 1 -ErrorAction SilentlyContinue).Value
        if ($callerDir) {
            $escapedDir = $callerDir.Replace("'", "''")
            $sbStr = "& { $sbStr } '$escapedDir'"
        }
    }
    $projRootEsc = (Get-ProjectRoot).Replace("'", "''")
    $ps7DocCand = Join-Path ([System.Environment]::GetFolderPath('MyDocuments')) 'PowerShell'
    $ps7RootResolved = if (Test-Path -LiteralPath (Join-Path $ps7DocCand 'Microsoft.PowerShell_profile.ps1')) { $ps7DocCand } else { Join-Path (Get-ProjectRoot) 'ps7' }
    $ps7RootEsc = $ps7RootResolved.Replace("'", "''")
    $sbStr = "`$env:ARSENIK_TEST_ROOT = '$projRootEsc'; `$env:ARSENIK_PS7_TEST_ROOT = '$ps7RootEsc'; " + $sbStr
    $encoded = [System.Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($sbStr))
    $exe = if ($Engine -eq 'pwsh') { 'pwsh.exe' } else { 'powershell.exe' }

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $exe
    $psi.Arguments = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand ' + $encoded
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true

    $proc = $null
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $stdOutTask = $proc.StandardOutput.ReadToEndAsync()
        $stdErrTask = $proc.StandardError.ReadToEndAsync()

        $exited = $proc.WaitForExit($TimeoutMs)
        if (-not $exited) {
            try { $proc.Kill() } catch { $null = $_ }
            throw [System.TimeoutException]::new(('Clean shell execution timed out after {0} ms' -f $TimeoutMs))
        }

        $stdout = $stdOutTask.GetAwaiter().GetResult()
        $stderr = $stdErrTask.GetAwaiter().GetResult()
        $exitCode = $proc.ExitCode
    } finally {
        if ($proc -is [System.IDisposable]) { $proc.Dispose() }
    }

    return [PSCustomObject]@{
        ExitCode = $exitCode
        StdOut   = $stdout
        StdErr   = $stderr
    }
}

function global:Measure-ProfileStartupTime {
    <#
    .SYNOPSIS
        Accurately measures cold profile load time in an isolated process.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ProfilePath,
        [ValidateSet('powershell', 'pwsh')][string]$Engine = 'powershell'
    )
    $cmd = ('$sw = [System.Diagnostics.Stopwatch]::StartNew(); . "{0}"; $sw.Stop(); Write-Output $sw.ElapsedMilliseconds' -f ($ProfilePath -replace '"', '\"'))
    $result = Invoke-InCleanShell -Engine $Engine -ScriptBlock ([scriptblock]::Create($cmd)) -TimeoutMs 10000
    if ($result.ExitCode -ne 0) {
        throw [System.InvalidOperationException]::new(('Profile load failed with code {0}: {1}' -f $result.ExitCode, $result.StdErr))
    }
    $ms = 0
    if ([long]::TryParse($result.StdOut.Trim(), [ref]$ms)) {
        return $ms
    }
    return 9999
}

function global:New-MockGitRepository {
    <#
    .SYNOPSIS
        Creates a temporary mock git directory with .git\HEAD for prompt testing.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$Branch = 'feature/bufferbloat-p1'
    )
    $gitDir = Join-Path $Path '.git'
    $null = New-Item -ItemType Directory -Path $gitDir -Force
    $headFile = Join-Path $gitDir 'HEAD'
    [System.IO.File]::WriteAllText($headFile, ('ref: refs/heads/' + $Branch + "`n"), [System.Text.Encoding]::ASCII)
    return $Path
}

function global:Remove-MockGitRepository {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)
    if (Test-Path -LiteralPath $Path) {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function global:Get-TestResults {
    return @($script:TestResults)
}
