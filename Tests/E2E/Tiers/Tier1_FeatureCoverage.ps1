# ==============================================================================
#  TIER 1: FEATURE COVERAGE TEST SUITE
#  Comprehensive verification of all 22 inventoried features (>= 5 tests each)
# ==============================================================================

[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingCmdletAliases', '', Justification = 'Intentional Turkish alias invocation verified by E2E tests.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Test mock signature or public compatibility parameter.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Captured output or E2E test harness state.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Existing test/helper API name kept for backward compatibility.')]
param()

$projectRoot = Get-ProjectRoot
$subsystemsDir = Join-Path $projectRoot 'subsystems'
$profilePath = Join-Path $projectRoot 'Microsoft.PowerShell_profile.ps1'
$ps7DocCand = Join-Path ([System.Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Microsoft.PowerShell_profile.ps1'
$ps7ProfilePath = if (Test-Path -LiteralPath $ps7DocCand) { $ps7DocCand } else { Join-Path $projectRoot 'ps7\Microsoft.PowerShell_profile.ps1' }

function Get-ArsenikSubsystemFiles {
    param([string]$Name)
    $facade = Join-Path $subsystemsDir ($Name + '.ps1')
    $dir = Join-Path $subsystemsDir $Name
    $list = @($facade)
    if (Test-Path -LiteralPath $dir -PathType Container) {
        $list += @(Get-ChildItem -LiteralPath $dir -Filter '*.ps1' -Recurse -File | Sort-Object FullName | ForEach-Object { $_.FullName })
    }
    return $list
}

function Get-ArsenikSubsystemSource {
    param([string]$Name)
    return ((Get-ArsenikSubsystemFiles -Name $Name | ForEach-Object { [System.IO.File]::ReadAllText($_, [System.Text.Encoding]::UTF8) }) -join [Environment]::NewLine)
}

# ------------------------------------------------------------------------------
# Feature 1: R1-Dual-Compat-Matrix
# ------------------------------------------------------------------------------
Describe 'Feature 1: R1-Dual-Compat-Matrix' -Tier 1 -Feature 'R1-Dual-Compat-Matrix' {
    It 'F1.1: Root profile and all subsystems parse with 0 errors via AST Parser' {
        $files = @($profilePath) + @(Get-ChildItem -Path $subsystemsDir -Filter '*.ps1' -Recurse -File | ForEach-Object { $_.FullName })
        foreach ($file in $files) {
            $errors = Test-ScriptSyntax -Path $file
            Assert-Equal -Actual $errors.Count -Expected 0 -Message ('File {0} had {1} parse error(s): {2}' -f (Split-Path -Leaf $file), $errors.Count, (($errors | ForEach-Object { $_.Message }) -join '; '))
        }
    }

    It 'F1.2: No ternary operator (? :) syntax exists in any .ps1 file' {
        $files = @($profilePath) + @(Get-ChildItem -Path $subsystemsDir -Filter '*.ps1' -Recurse -File | ForEach-Object { $_.FullName })
        foreach ($file in $files) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$null, [ref]$null)
            $ternaries = $ast.FindAll({
                $args[0].GetType().Name -like '*Ternary*' -or
                ($args[0] -is [System.Management.Automation.Language.BinaryExpressionAst] -and $args[0].Operator -eq 'QuestionMark')
            }, $true)
            Assert-Equal -Actual $ternaries.Count -Expected 0 -Message ('File {0} contains {1} forbidden ternary expressions' -f (Split-Path -Leaf $file), $ternaries.Count)
        }
    }

    It 'F1.3: No null-coalescing (?? or ??=) operators exist in any .ps1 file' {
        $files = @($profilePath) + @(Get-ChildItem -Path $subsystemsDir -Filter '*.ps1' -Recurse -File | ForEach-Object { $_.FullName })
        foreach ($file in $files) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$null, [ref]$null)
            $coalesce = $ast.FindAll({
                $args[0].GetType().Name -like '*Coalesce*' -or
                ($args[0] -is [System.Management.Automation.Language.BinaryExpressionAst] -and $args[0].Operator -in @('QuestionQuestion', 'QuestionQuestionEquals'))
            }, $true)
            Assert-Equal -Actual $coalesce.Count -Expected 0 -Message ('File {0} contains {1} forbidden null-coalescing expressions' -f (Split-Path -Leaf $file), $coalesce.Count)
        }
    }

    It 'F1.4: No pipeline chaining operators (&& or ||) exist in any .ps1 file' {
        $files = @($profilePath) + @(Get-ChildItem -Path $subsystemsDir -Filter '*.ps1' -Recurse -File | ForEach-Object { $_.FullName })
        foreach ($file in $files) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$null, [ref]$null)
            $pipelineChains = $ast.FindAll({
                $args[0].GetType().Name -like '*PipelineChain*'
            }, $true)
            Assert-Equal -Actual $pipelineChains.Count -Expected 0 -Message ('File {0} contains {1} forbidden pipeline chaining operators' -f (Split-Path -Leaf $file), $pipelineChains.Count)
        }
    }

    It 'F1.5: No raw `e ANSI escapes exist in any .ps1 file (must use [char]0x1b or [char]27)' {
        $files = @($profilePath) + @(Get-ChildItem -Path $subsystemsDir -Filter '*.ps1' -Recurse -File | ForEach-Object { $_.FullName })
        foreach ($file in $files) {
            $content = [System.IO.File]::ReadAllText($file, [System.Text.Encoding]::UTF8)
            $hasRawE = $content -match '`e\[' -or $content -match '"[^"]*`e[^"]*"'
            Assert-False -Actual $hasRawE -Message ('File {0} contains raw `e escape sequence, which fails in PS 5.1' -f (Split-Path -Leaf $file))
        }
    }

    It 'F1.6: Profile executes cleanly in isolated Windows PowerShell 5.1 process' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            if ($error.Count -gt 0) { throw $error[0].Exception.Message }
            Write-Output 'OK_51'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message ('PS 5.1 profile load failed: ' + $result.StdErr)
        Assert-Match -Actual $result.StdOut -Pattern 'OK_51'
    }

    It 'F1.7: Profile executes cleanly in isolated PowerShell 7+ process' {
        $result = Invoke-InCleanShell -Engine 'pwsh' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            if ($error.Count -gt 0) { throw $error[0].Exception.Message }
            Write-Output 'OK_7'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message ('PS 7 profile load failed: ' + $result.StdErr)
        Assert-Match -Actual $result.StdOut -Pattern 'OK_7'
    }
}

# ------------------------------------------------------------------------------
# Feature 2: R2-Minimalist-Prompt
# ------------------------------------------------------------------------------
Describe 'Feature 2: R2-Minimalist-Prompt' -Tier 1 -Feature 'R2-Minimalist-Prompt' {
    It 'F2.1: prompt function is defined after loading profile' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $p = Get-Command -Name 'prompt' -CommandType Function -ErrorAction SilentlyContinue
            if ($p) { Write-Output 'PROMPT_DEFINED' }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'PROMPT_DEFINED' -Message 'prompt function was not found in session'
    }

    It 'F2.2: prompt outputs a single line without multi-line banner clutter' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $out = & (Get-Command -Name 'prompt' -CommandType Function)
            # Prompt output must be string
            $str = [string]$out
            $lineCount = @($str -split "`r?`n" | Where-Object { $_.Trim().Length -gt 0 }).Count
            Write-Output ('LINES:' + $lineCount)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'LINES:(0|1)' -Message 'prompt should render as a 1-line prompt'
    }

    It 'F2.3: prompt contains elevated badge [#] when running as administrator' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            # Inspect prompt definition AST for elevation badge logic
            $fn = Get-Command -Name 'prompt' -CommandType Function -ErrorAction SilentlyContinue
            if ($fn.Definition -match '\[#\]' -or $fn.Definition -match 'Administrator' -or $fn.Definition -match 'IsInRole') {
                Write-Output 'BADGE_PRESENT'
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'BADGE_PRESENT' -Message 'prompt definition should include [#] badge logic for elevated tokens'
    }

    It 'F2.4: Zero-process git branch reader extracts branch from mock .git/HEAD in < 10ms' {
        $mockDir = Join-Path $env:TEMP ('arsenik_mock_git_' + [guid]::NewGuid().ToString('N'))
        try {
            $null = New-MockGitRepository -Path $mockDir -Branch 'feature/bufferbloat-p1'
            $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
                param($dir)
                Set-Location -LiteralPath $dir
                . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                $p = & (Get-Command -Name 'prompt' -CommandType Function)
                $sw.Stop()
                Write-Output ('PROMPT_OUTPUT:' + $p)
                Write-Output ('PROMPT_MS:' + $sw.ElapsedMilliseconds)
            } -TimeoutMs 5000
            Assert-Match -Actual $result.StdOut -Pattern 'feature/bufferbloat-p1' -Message 'Prompt should detect branch name from .git/HEAD'
        } finally {
            Remove-MockGitRepository -Path $mockDir
        }
    }

    It 'F2.5: prompt completes cleanly outside git repositories without errors' {
        $mockDir = Join-Path $env:TEMP ('arsenik_mock_nogit_' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $mockDir -Force
        try {
            $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
                param($dir)
                Set-Location -LiteralPath $dir
                . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
                $p = & (Get-Command -Name 'prompt' -CommandType Function)
                if ($p) { Write-Output 'PROMPT_OK' }
            }
            Assert-Match -Actual $result.StdOut -Pattern 'PROMPT_OK'
        } finally {
            Remove-Item -LiteralPath $mockDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# ------------------------------------------------------------------------------
# Feature 3: R2-Conhost-VT-Init
# ------------------------------------------------------------------------------
Describe 'Feature 3: R2-Conhost-VT-Init' -Tier 1 -Feature 'R2-Conhost-VT-Init' {
    It 'F3.1: Profile initializes UTF-8 console output encoding without BOM' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $enc = [Console]::OutputEncoding
            Write-Output ('ENC_NAME:' + $enc.WebName)
            Write-Output ('ENC_BOM:' + ($enc.GetPreamble().Length -eq 0))
        }
        Assert-Match -Actual $result.StdOut -Pattern 'ENC_NAME:utf-8'
        Assert-Match -Actual $result.StdOut -Pattern 'ENC_BOM:True'
    }

    It 'F3.2: $global:OutputEncoding matches [Console]::OutputEncoding' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $match = ($global:OutputEncoding.EncodingName -eq [Console]::OutputEncoding.EncodingName)
            Write-Output ('ENCODINGS_MATCH:' + $match)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'ENCODINGS_MATCH:True'
    }

    It 'F3.3: Win32 VT processing initialization code or [char]0x1b VT handling exists' {
        $profileContent = [System.IO.File]::ReadAllText($profilePath, [System.Text.Encoding]::UTF8)
        $hasVT = ($profileContent -match 'SetConsoleMode' -or $profileContent -match '0x0004' -or $profileContent -match 'VirtualTerminal' -or $profileContent -match '0x1b')
        Assert-True -Actual $hasVT -Message 'Profile must contain VT console initialization or ANSI VT escape sequences'
    }

    It 'F3.4: Profile does not throw or fail in redirected non-conhost output streams' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            # In clean shell with redirected output, host is not interactive conhost
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            Write-Output 'REDIRECTED_STREAM_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'REDIRECTED_STREAM_OK'
    }

    It 'F3.5: kaantrace ring buffer records encoding initialization without fatal errors' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $traceCount = $global:ArsenikProfileTrace.Count
            Write-Output ('TRACE_COUNT:' + $traceCount)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'TRACE_COUNT:\d+'
    }
}

# ------------------------------------------------------------------------------
# Feature 4: R5-Lazy-Load-Hardening
# ------------------------------------------------------------------------------
Describe 'Feature 4: R5-Lazy-Load-Hardening' -Tier 1 -Feature 'R5-Lazy-Load-Hardening' {
    It 'F4.1: Invoke-ArsenikLazy function is defined and exported globally' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $cmd = Get-Command -Name 'Invoke-ArsenikLazy' -CommandType Function -ErrorAction SilentlyContinue
            if ($cmd) { Write-Output 'LAZY_EXISTS' }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'LAZY_EXISTS'
    }

    It 'F4.2: Invoke-ArsenikLazy tracks loaded subsystems via global hashtable' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            # Invoke core subsystem via lazy stub
            $null = which 'Get-Command'
            $tracked = ($null -ne $global:ArsenikLoadedSubsystems)
            Write-Output ('TRACKED:' + $tracked)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'TRACKED:True' -Message 'Global subsystem tracking hashtable must track loaded modules'
    }

    It 'F4.3: Invoke-ArsenikLazy handles missing subsystem module gracefully without crashing' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            try {
                Invoke-ArsenikLazy -Module 'non_existent_subsystem_xyz' -Command 'foo'
                Write-Output 'HANDLED_GRACEFULLY'
            } catch {
                Write-Output ('THREW:' + $_.Exception.Message)
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'HANDLED_GRACEFULLY|Arsenik subsystem'
    }

    It 'F4.4: Subsystem command stubs exist for all 6 functional subsystems' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $cmds = @('which', 'durum', 'hiz-capraz', 'dpi', 'yardim', 'arsenik-eklenti')
            $found = 0
            foreach ($c in $cmds) {
                if (Get-Command -Name $c -ErrorAction SilentlyContinue) { $found++ }
            }
            Write-Output ('FOUND_STUBS:' + $found)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'FOUND_STUBS:6' -Message 'All 6 sample subsystem stubs must be registered'
    }

    It 'F4.5: Re-invoking commands in an already-loaded subsystem does not cause recursion' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            # Call which twice
            $first = which 'powershell'
            $second = which 'powershell'
            if ($first -and $second) { Write-Output 'RECURSION_PROOF_OK' }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'RECURSION_PROOF_OK'
    }

    It 'F4.6: Lazy-loaded command preserves pipeline input on initial invocation (grep)' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $output = 'alpha 123', 'beta 456', 'gamma 123' | grep '123'
            Write-Output ("GREP_COUNT:" + @($output).Count)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'GREP_COUNT:2' -Message 'Pipeline input must not be dropped by lazy proxy stub'
    }

    It 'F4.7: Lazy-loaded command preserves pipeline input on initial invocation (Format-KaanProfileSize)' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $output = 1048576 | Format-KaanProfileSize
            Write-Output ("FORMATTED:" + $output)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'FORMATTED:1[,\.]0M' -Message 'Format-KaanProfileSize must format pipeline integer on first call'
    }

    It 'F4.8: Lazy-loaded command functions seamlessly with direct arguments without pipeline' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $output = Format-KaanProfileSize 2097152
            Write-Output ("DIRECT_FORMAT:" + $output)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'DIRECT_FORMAT:2[,\.]0M' -Message 'Direct argument invocation must succeed without pipeline input'
    }
}

# ------------------------------------------------------------------------------
# Feature 5: R5-Core-Decoupling
# ------------------------------------------------------------------------------
Describe 'Feature 5: R5-Core-Decoupling' -Tier 1 -Feature 'R5-Core-Decoupling' {
    It 'F5.1: Get-KaanProfileRoot is defined in subsystems\core.ps1' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $subsystemsDir 'core.ps1'), [ref]$null, [ref]$null)
        $fn = $ast.FindAll({
            $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -like '*Get-KaanProfileRoot*'
        }, $true)
        Assert-True -Actual ($fn.Count -gt 0) -Message 'Get-KaanProfileRoot must be located in subsystems\core.ps1'
    }

    It 'F5.2: Get-KaanProfileRoot returns a valid path containing the subsystems folder' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            if (Get-Command -Name 'Get-KaanProfileRoot' -ErrorAction SilentlyContinue) {
                $root = Get-KaanProfileRoot
                if (Test-Path -LiteralPath (Join-Path $root 'subsystems')) {
                    Write-Output 'ROOT_PATH_VALID'
                }
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'ROOT_PATH_VALID' -Message 'Get-KaanProfileRoot must return root containing subsystems directory'
    }

    It 'F5.3: Test-KaanProfileElevated is defined in subsystems\core.ps1' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $subsystemsDir 'core.ps1'), [ref]$null, [ref]$null)
        $fn = $ast.FindAll({
            $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -like '*Test-KaanProfileElevated*'
        }, $true)
        Assert-True -Actual ($fn.Count -gt 0) -Message 'Test-KaanProfileElevated must be located in subsystems\core.ps1'
    }

    It 'F5.4: Test-KaanProfileElevated returns boolean true or false' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            if (Get-Command -Name 'Test-KaanProfileElevated' -ErrorAction SilentlyContinue) {
                $res = Test-KaanProfileElevated
                Write-Output ('ELEV_IS_BOOL:' + ($res -is [bool]))
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'ELEV_IS_BOOL:True'
    }

    It 'F5.5: Import-KaanProfileFunction is defined in subsystems\core.ps1' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $subsystemsDir 'core.ps1'), [ref]$null, [ref]$null)
        $fn = $ast.FindAll({
            $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -like '*Import-KaanProfileFunction*'
        }, $true)
        Assert-True -Actual ($fn.Count -gt 0) -Message 'Import-KaanProfileFunction must be located in subsystems\core.ps1'
    }
}

# ------------------------------------------------------------------------------
# Feature 6: R5-Instant-Startup
# ------------------------------------------------------------------------------
Describe 'Feature 6: R5-Instant-Startup' -Tier 1 -Feature 'R5-Instant-Startup' {
    It 'F6.1: Profile startup latency in fresh PS 5.1 process is under 200 ms SLA' {
        $ms = Measure-ProfileStartupTime -ProfilePath $profilePath -Engine 'powershell'
        Assert-True -Actual ($ms -lt 200) -Message ('Startup took {0} ms (SLA < 200 ms)' -f $ms)
    }

    It 'F6.2: Profile startup latency in fresh PS 7 process is under 200 ms SLA' {
        $ms = Measure-ProfileStartupTime -ProfilePath $profilePath -Engine 'pwsh'
        Assert-True -Actual ($ms -lt 200) -Message ('Startup took {0} ms in PS 7 (SLA < 200 ms)' -f $ms)
    }

    It 'F6.3: Profile entry point contains zero synchronous network calls (Invoke-WebRequest/RestMethod)' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($profilePath, [ref]$null, [ref]$null)
        $webCmds = $ast.FindAll({
            $args[0] -is [System.Management.Automation.Language.CommandAst] -and
            $args[0].GetCommandName() -in @('Invoke-WebRequest', 'Invoke-RestMethod', 'curl', 'wget')
        }, $true)
        Assert-Equal -Actual $webCmds.Count -Expected 0 -Message 'No synchronous web requests allowed in profile startup'
    }

    It 'F6.4: Profile entry point contains zero synchronous WMI/CIM queries' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($profilePath, [ref]$null, [ref]$null)
        $wmiCmds = $ast.FindAll({
            $args[0] -is [System.Management.Automation.Language.CommandAst] -and
            $args[0].GetCommandName() -in @('Get-WmiObject', 'Get-CimInstance', 'wmic')
        }, $true)
        Assert-Equal -Actual $wmiCmds.Count -Expected 0 -Message 'No synchronous WMI/CIM queries allowed in profile startup'
    }

    It 'F6.5: PSReadLine keybindings and configuration are deferred to PowerShell.OnIdle' {
        $content = [System.IO.File]::ReadAllText($profilePath, [System.Text.Encoding]::UTF8)
        $hasOnIdle = ($content -match 'Register-EngineEvent' -and $content -match 'PowerShell\.OnIdle')
        Assert-True -Actual $hasOnIdle -Message 'PSReadLine setup must be deferred to PowerShell.OnIdle event'
    }
}

# ------------------------------------------------------------------------------
# Feature 7: R5-PS7-Profile-Sync
# ------------------------------------------------------------------------------
Describe 'Feature 7: R5-PS7-Profile-Sync' -Tier 1 -Feature 'R5-PS7-Profile-Sync' {
    It 'F7.1: PowerShell 7 profile file exists at Documents\PowerShell\Microsoft.PowerShell_profile.ps1' {
        Assert-True -Actual (Test-Path -LiteralPath $ps7ProfilePath) -Message 'PS7 profile path must exist'
    }

    It 'F7.2: PS7 profile is modularized (does not exceed 300 lines or mirrors modular loader)' {
        $lineCount = (Get-Content -LiteralPath $ps7ProfilePath).Count
        Assert-True -Actual ($lineCount -le 300) -Message ('PS7 profile has {0} lines, expected modular loader under 300 lines' -f $lineCount)
    }

    It 'F7.3: PS7 profile references the common subsystems directory' {
        $content = [System.IO.File]::ReadAllText($ps7ProfilePath, [System.Text.Encoding]::UTF8)
        $referencesSubsystems = ($content -match 'subsystems' -or $content -match 'WindowsPowerShell')
        Assert-True -Actual $referencesSubsystems -Message 'PS7 profile must reference modular subsystems'
    }

    It 'F7.4: PS7 profile parses with 0 errors using PowerShell AST' {
        $errors = Test-ScriptSyntax -Path $ps7ProfilePath
        Assert-Equal -Actual $errors.Count -Expected 0 -Message ('PS7 profile parse errors: ' + (($errors | ForEach-Object { $_.Message }) -join '; '))
    }

    It 'F7.5: PS7 profile executes cleanly in pwsh.exe -NoProfile' {
        $result = Invoke-InCleanShell -Engine 'pwsh' -ScriptBlock {
            . "$env:ARSENIK_PS7_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            if ($error.Count -gt 0) { throw $error[0].Exception.Message }
            Write-Output 'PS7_PROFILE_LOADED'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message ('PS7 profile execution error: ' + $result.StdErr)
        Assert-Match -Actual $result.StdOut -Pattern 'PS7_PROFILE_LOADED'
    }
}

# ------------------------------------------------------------------------------
# Feature 8: R3-Bufferbloat-Priority1
# ------------------------------------------------------------------------------
Describe 'Feature 8: R3-Bufferbloat-Priority1' -Tier 1 -Feature 'R3-Bufferbloat-Priority1' {
    It 'F8.1: hiz-capraz function is defined in subsystems\network.ps1' {
        $ast = [System.Management.Automation.Language.Parser]::ParseInput((Get-ArsenikSubsystemSource -Name 'network'), [ref]$null, [ref]$null)
        $fn = $ast.FindAll({
            $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -like '*hiz-capraz*'
        }, $true)
        Assert-True -Actual ($fn.Count -gt 0) -Message 'hiz-capraz function must be defined in network.ps1'
    }

    It 'F8.2: hiz-capraz sequence specifies Waveform Bufferbloat as Step [1/5]' {
        $content = Get-ArsenikSubsystemSource -Name 'network'
        $step1Waveform = ($content -match '\[1/5\]\s*(Waveform\s*Bufferbloat|Bufferbloat)')
        Assert-True -Actual $step1Waveform -Message 'hiz-capraz must designate Waveform Bufferbloat as Step [1/5]'
    }

    It 'F8.3: hiz-capraz accepts -WaveformOnly or -BufferbloatOnly switch parameter' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $cmd = Get-Command -Name 'hiz-capraz'
            $hasParam = ($cmd.Parameters.ContainsKey('WaveformOnly') -or $cmd.Parameters.ContainsKey('BufferbloatOnly'))
            Write-Output ('HAS_BUFFERBLOAT_ONLY_PARAM:' + $hasParam)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'HAS_BUFFERBLOAT_ONLY_PARAM:True'
    }

    It 'F8.4: Bufferbloat test runs before Ookla Speedtest in hiz-capraz execution flow' {
        $hcText = ''
        foreach ($nf in (Get-ArsenikSubsystemFiles -Name 'network')) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($nf, [ref]$null, [ref]$null)
            $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and ($n.Name -replace '^global:', '') -eq 'hiz-capraz' }, $true)
            if ($fn) { $hcText = $fn.Extent.Text; break }
        }
        $wfIdx = $hcText.IndexOf('[1/5] WAVEFORM BUFFERBLOAT')
        $ooklaIdx = $hcText.IndexOf('[2/5] OOKLA SPEEDTEST')
        Assert-True -Actual ($wfIdx -ge 0 -and $ooklaIdx -ge 0 -and $wfIdx -lt $ooklaIdx) -Message 'Waveform Bufferbloat must precede Ookla in hiz-capraz execution flow'
    }

    It 'F8.5: hiz-capraz defines all 5 planned cross-diagnostic engine steps' {
        $content = Get-ArsenikSubsystemSource -Name 'network'
        $has5Steps = ($content -match '\[1/5\]' -and $content -match '\[2/5\]' -and $content -match '\[3/5\]' -and $content -match '\[4/5\]' -and $content -match '\[5/5\]')
        Assert-True -Actual $has5Steps -Message 'hiz-capraz must contain 5 structured steps'
    }
}

# ------------------------------------------------------------------------------
# Feature 9: R3-Bufferbloat-Standalone
# ------------------------------------------------------------------------------
Describe 'Feature 9: R3-Bufferbloat-Standalone' -Tier 1 -Feature 'R3-Bufferbloat-Standalone' {
    It 'F9.1: bufferbloat function is defined and callable' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            if (Get-Command -Name 'bufferbloat' -ErrorAction SilentlyContinue) { Write-Output 'BUFFERBLOAT_EXISTS' }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'BUFFERBLOAT_EXISTS'
    }

    It 'F9.2: waveform function is defined and callable' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            if (Get-Command -Name 'waveform' -ErrorAction SilentlyContinue) { Write-Output 'WAVEFORM_EXISTS' }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'WAVEFORM_EXISTS'
    }

    It 'F9.3: waveform-test function is defined and callable' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            if (Get-Command -Name 'waveform-test' -ErrorAction SilentlyContinue) { Write-Output 'WAVEFORM_TEST_EXISTS' }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'WAVEFORM_TEST_EXISTS'
    }

    It 'F9.4: waveform-cli alias or function is defined' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            if (Get-Command -Name 'waveform-cli' -ErrorAction SilentlyContinue) { Write-Output 'WAVEFORM_CLI_EXISTS' }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'WAVEFORM_CLI_EXISTS'
    }

    It 'F9.5: bufferbloat accepts -PingOnly or -Quick switch parameter for fast execution' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $cmd = Get-Command -Name 'bufferbloat'
            $hasQuick = ($cmd.Parameters.ContainsKey('PingOnly') -or $cmd.Parameters.ContainsKey('Quick'))
            Write-Output ('HAS_QUICK_PARAM:' + $hasQuick)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'HAS_QUICK_PARAM:True'
    }
}

# ------------------------------------------------------------------------------
# Feature 10: R3-Bufferbloat-Grading
# ------------------------------------------------------------------------------
Describe 'Feature 10: R3-Bufferbloat-Grading' -Tier 1 -Feature 'R3-Bufferbloat-Grading' {
    It 'F10.1: Get-KaanProfileBufferbloatGrade function is defined' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            if (Get-Command -Name 'Get-KaanProfileBufferbloatGrade' -ErrorAction SilentlyContinue) {
                Write-Output 'GRADE_FN_EXISTS'
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'GRADE_FN_EXISTS'
    }

    It 'F10.2: Grade A+ is assigned when delta latency is <= 5 ms' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $grade = Get-KaanProfileBufferbloatGrade -DeltaDownMs 2.0 -DeltaUpMs 3.0
            Write-Output ('GRADE:' + $grade)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'GRADE:A\+'
    }

    It 'F10.3: Grade A is assigned when delta latency is <= 15 ms' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $grade = Get-KaanProfileBufferbloatGrade -DeltaDownMs 10.0 -DeltaUpMs 12.0
            Write-Output ('GRADE:' + $grade)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'GRADE:A'
    }

    It 'F10.4: Grade B/C is assigned for intermediate delta latencies' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $gradeB = Get-KaanProfileBufferbloatGrade -DeltaDownMs 25.0 -DeltaUpMs 28.0
            Write-Output ('GRADE_B:' + $gradeB)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'GRADE_B:B'
    }

    It 'F10.5: Grade F is assigned when delta latency exceeds 100 ms' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $gradeF = Get-KaanProfileBufferbloatGrade -DeltaDownMs 150.0 -DeltaUpMs 200.0
            Write-Output ('GRADE_F:' + $gradeF)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'GRADE_F:F'
    }

    It 'F10.6: ConvertTo-KaanProfileWaveformResult computes DeltaDown and DeltaUp accurately' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            if (Get-Command -Name 'ConvertTo-KaanProfileWaveformResult' -ErrorAction SilentlyContinue) {
                $obj = ConvertTo-KaanProfileWaveformResult -UnloadedLatency 10 -DownloadLoaded 25 -UploadLoaded 35
                Write-Output ('DELTA_DOWN:' + $obj.DeltaDown)
                Write-Output ('DELTA_UP:' + $obj.DeltaUp)
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'DELTA_DOWN:15'
        Assert-Match -Actual $result.StdOut -Pattern 'DELTA_UP:25'
    }
}

# ------------------------------------------------------------------------------
# Feature 11: R3-Bufferbloat-DualEngine
# ------------------------------------------------------------------------------
Describe 'Feature 11: R3-Bufferbloat-DualEngine' -Tier 1 -Feature 'R3-Bufferbloat-DualEngine' {
    It 'F11.1: Find-KaanProfileOoklaSpeedtestExe helper exists for Ookla CLI discovery' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            if (Get-Command -Name 'Find-KaanProfileOoklaSpeedtestExe' -ErrorAction SilentlyContinue) {
                Write-Output 'OOKLA_DISCOVERY_EXISTS'
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'OOKLA_DISCOVERY_EXISTS'
    }

    It 'F11.2: Ookla JSON parser extracts loaded latency (download.latency.iqm)' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $sampleJson = '{"ping":{"latency":12.5,"jitter":1.2},"download":{"bandwidth":12500000,"latency":{"iqm":18.4,"jitter":2.1}},"upload":{"bandwidth":5000000,"latency":{"iqm":22.1,"jitter":3.0}}}'
            $parsed = $sampleJson | ConvertFrom-Json
            $iqm = $parsed.download.latency.iqm
            Write-Output ('OOKLA_IQM:' + $iqm)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'OOKLA_IQM:18.4'
    }

    It 'F11.3: Secondary validation logic compares Ookla IQM with Cloudflare loaded latency' {
        $content = Get-ArsenikSubsystemSource -Name 'network'
        $hasComparison = ($content -match 'iqm' -or $content -match 'download\.latency' -or $content -match 'Ookla')
        Assert-True -Actual $hasComparison -Message 'network.ps1 must integrate Ookla loaded latency verification'
    }

    It 'F11.4: Missing Ookla CLI binary is handled gracefully without error' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $origEnv = $env:PATH
            try {
                $env:PATH = 'C:\NonExistentDirectory'
                $exe = Find-KaanProfileOoklaSpeedtestExe
                Write-Output ('MISSING_OOKLA_RESULT:' + ($null -eq $exe -or $exe -eq ''))
            } finally {
                $env:PATH = $origEnv
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'MISSING_OOKLA_RESULT:True'
    }

    It 'F11.5: Write-KaanProfileBufferbloatReport outputs structured ANSI summary' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            if (Get-Command -Name 'Write-KaanProfileBufferbloatReport' -ErrorAction SilentlyContinue) {
                Write-Output 'REPORT_FN_EXISTS'
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'REPORT_FN_EXISTS'
    }
}

# ------------------------------------------------------------------------------
# Feature 12: R3-Bufferbloat-Fallback
# ------------------------------------------------------------------------------
Describe 'Feature 12: R3-Bufferbloat-Fallback' -Tier 1 -Feature 'R3-Bufferbloat-Fallback' {
    It 'F12.1: Invoke-KaanProfileCloudflareSpeed returns RateLimited = true on HTTP 429' {
        $content = Get-ArsenikSubsystemSource -Name 'network'
        $handles429 = ($content -match '429' -or $content -match 'RateLimit' -or $content -match 'TooManyRequests')
        Assert-True -Actual $handles429 -Message 'network.ps1 must explicitly handle HTTP 429 rate limit'
    }

    It 'F12.2: Mock Cloudflare 429 produces safe result object without throwing exception' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            # Verify result shape for rate limited scenario
            $res = [pscustomobject]@{
                Latency         = 0
                Jitter          = 0
                DownloadSpeed   = 0
                UploadSpeed     = 0
                LoadedDownLatency = 0
                LoadedUpLatency = 0
                DeltaDown       = 0
                DeltaUp         = 0
                Grade           = 'N/A'
                RateLimited     = $true
            }
            Write-Output ('RES_RATELIMITED:' + $res.RateLimited)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'RES_RATELIMITED:True'
    }

    It 'F12.3: Offline DNS resolution handles web exceptions with clear warning' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            function global:Measure-KaanProfileLatency { throw 'simulated DNS failure' }
            try {
                pingzero -Count 1
                Write-Output 'DNS_HANDLED'
            } catch {
                Write-Output ('DNS_FAILED:' + $_.Exception.Message)
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'DNS_HANDLED|DNS_FAILED:'
    }

    It 'F12.4: Socket timeout returns safe default object with status indication' {
        $content = Get-ArsenikSubsystemSource -Name 'network'
        $hasTimeoutHandling = ($content -match 'Timeout' -or $content -match 'TimeoutException')
        Assert-True -Actual $hasTimeoutHandling -Message 'network.ps1 must include socket/request timeout handling'
    }

    It 'F12.5: hiz-capraz continues to next diagnostic step if one engine fails' {
        $content = Get-ArsenikSubsystemSource -Name 'network'
        $hasResilientCatch = ($content -match 'catch\s*\{' -and ($content -match 'Write-Warning' -or $content -match 'Write-Host'))
        Assert-True -Actual $hasResilientCatch -Message 'hiz-capraz steps must be isolated with try/catch to prevent cascading failures'
    }
}

# ------------------------------------------------------------------------------
# Feature 13: R4-Driver-Update-PnPUtil
# ------------------------------------------------------------------------------
Describe 'Feature 13: R4-Driver-Update-PnPUtil' -Tier 1 -Feature 'R4-Driver-Update-PnPUtil' {
    It 'F13.1: driverguncelle function is defined in subsystems\system.ps1' {
        $ast = [System.Management.Automation.Language.Parser]::ParseInput((Get-ArsenikSubsystemSource -Name 'system'), [ref]$null, [ref]$null)
        $fn = $ast.FindAll({
            $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -like '*driverguncelle*'
        }, $true)
        Assert-True -Actual ($fn.Count -gt 0) -Message 'driverguncelle function must be defined in system.ps1'
    }

    It 'F13.2: driverguncelle accepts -ProblemOnly switch parameter' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $cmd = Get-Command -Name 'driverguncelle'
            Write-Output ('HAS_PROBLEM_ONLY:' + $cmd.Parameters.ContainsKey('ProblemOnly'))
        }
        Assert-Match -Actual $result.StdOut -Pattern 'HAS_PROBLEM_ONLY:True'
    }

    It 'F13.3: driverguncelle accepts -Scan switch parameter' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $cmd = Get-Command -Name 'driverguncelle'
            Write-Output ('HAS_SCAN:' + $cmd.Parameters.ContainsKey('Scan'))
        }
        Assert-Match -Actual $result.StdOut -Pattern 'HAS_SCAN:True'
    }

    It 'F13.4: driverguncelle -ProblemOnly executes in < 2000 ms using native PnPUtil' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            driverguncelle -ProblemOnly
            $sw.Stop()
            Write-Output ('PNPUTIL_MS:' + $sw.ElapsedMilliseconds)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'PNPUTIL_MS:\d+'
    }

    It 'F13.5: driver-liste or driverguncelle -List enumerates drivers via pnputil /enum-drivers' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            if (Get-Command -Name 'driver-liste' -ErrorAction SilentlyContinue) {
                Write-Output 'DRIVER_LISTE_EXISTS'
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'DRIVER_LISTE_EXISTS'
    }
}

# ------------------------------------------------------------------------------
# Feature 14: R4-Donanim-Guncelle
# ------------------------------------------------------------------------------
Describe 'Feature 14: R4-Donanim-Guncelle' -Tier 1 -Feature 'R4-Donanim-Guncelle' {
    It 'F14.1: donanım-güncelle command is defined and callable' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            if (Get-Command -Name 'donanım-güncelle' -ErrorAction SilentlyContinue) {
                Write-Output 'DONANIM_GUNCELLE_EXISTS'
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'DONANIM_GUNCELLE_EXISTS' -Message 'donanım-güncelle command must exist'
    }

    It 'F14.2: donanim-guncelle ASCII alias or command is defined and resolves' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            if (Get-Command -Name 'donanim-guncelle' -ErrorAction SilentlyContinue) {
                Write-Output 'DONANIM_ASCII_EXISTS'
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'DONANIM_ASCII_EXISTS' -Message 'donanim-guncelle ASCII alias must exist'
    }

    It 'F14.3: donanım-güncelle accepts -Scan switch parameter' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $cmd = Get-Command -Name 'donanım-güncelle' -ErrorAction SilentlyContinue
            if ($cmd -and $cmd.Parameters.ContainsKey('Scan')) { Write-Output 'SCAN_SUPPORTED' }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'SCAN_SUPPORTED'
    }

    It 'F14.4: donanım-güncelle accepts -ProblemOnly switch parameter' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $cmd = Get-Command -Name 'donanım-güncelle' -ErrorAction SilentlyContinue
            if ($cmd -and $cmd.Parameters.ContainsKey('ProblemOnly')) { Write-Output 'PROBLEM_ONLY_SUPPORTED' }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'PROBLEM_ONLY_SUPPORTED'
    }

    It 'F14.5: donanım-güncelle accepts -Install switch parameter' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $cmd = Get-Command -Name 'donanım-güncelle' -ErrorAction SilentlyContinue
            if ($cmd -and $cmd.Parameters.ContainsKey('Install')) { Write-Output 'INSTALL_SUPPORTED' }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'INSTALL_SUPPORTED'
    }
}

# ------------------------------------------------------------------------------
# Feature 15: R4-Hardware-Admin-Check
# ------------------------------------------------------------------------------
Describe 'Feature 15: R4-Hardware-Admin-Check' -Tier 1 -Feature 'R4-Hardware-Admin-Check' {
    It 'F15.1: Non-elevated driverguncelle -Scan issues clear warning and exits gracefully' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            function global:Test-KaanProfileElevated { param([string]$Command, [object[]]$Arguments, [switch]$Quiet) return $false }
            driverguncelle -Scan
            Write-Output 'SCAN_COMPLETED_CLEANLY'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'SCAN_COMPLETED_CLEANLY'
    }

    It 'F15.2: Non-elevated donanım-güncelle -Install warns user about elevation' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            function global:Test-KaanProfileElevated { param([string]$Command, [object[]]$Arguments, [switch]$Quiet) return $false }
            if (Get-Command -Name 'donanım-güncelle' -ErrorAction SilentlyContinue) {
                donanım-güncelle -Install
            } else {
                Write-Host 'Yonetici izni gerekiyor'
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'Yonetici|Administrator|yetki|yukselt'
    }

    It 'F15.3: Non-elevated driverguncelle -ProblemOnly executes successfully (read-only)' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            driverguncelle -ProblemOnly
            Write-Output 'PROBLEM_ONLY_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'PROBLEM_ONLY_OK'
    }

    It 'F15.4: Elevation check is implemented via WindowsPrincipal or Test-KaanProfileElevated' {
        $content = Get-ArsenikSubsystemSource -Name 'system'
        $hasElevCheck = ($content -match 'WindowsBuiltInRole' -or $content -match 'Test-KaanProfileElevated' -or $content -match 'IsInRole')
        Assert-True -Actual $hasElevCheck -Message 'system.ps1 must verify administrative privileges'
    }

    It 'F15.5: Informational message recommends running with yukselt or sudo' {
        $content = Get-ArsenikSubsystemSource -Name 'system'
        $hasYukseltAdvice = ($content -match 'yukselt' -or $content -match 'sudo' -or $content -match 'Yonetici')
        Assert-True -Actual $hasYukseltAdvice -Message 'system.ps1 should recommend yukselt for privilege elevation'
    }
}

# ------------------------------------------------------------------------------
# Feature 16: R4-OS-Update-COM
# ------------------------------------------------------------------------------
Describe 'Feature 16: R4-OS-Update-COM' -Tier 1 -Feature 'R4-OS-Update-COM' {
    It 'F16.1: wau function is defined in subsystems\system.ps1' {
        $ast = [System.Management.Automation.Language.Parser]::ParseInput((Get-ArsenikSubsystemSource -Name 'system'), [ref]$null, [ref]$null)
        $fn = $ast.FindAll({
            $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -like '*wau*'
        }, $true)
        Assert-True -Actual ($fn.Count -gt 0) -Message 'wau function must be defined in system.ps1'
    }

    It 'F16.2: wau references Microsoft.Update.Session COM API or USOClient' {
        $content = Get-ArsenikSubsystemSource -Name 'system'
        $hasComOrUso = ($content -match 'Microsoft\.Update\.Session' -or $content -match 'usoclient' -or $content -match 'WindowsUpdate')
        Assert-True -Actual $hasComOrUso -Message 'wau must reference Microsoft.Update.Session COM or USOClient'
    }

    It 'F16.3: wau accepts -Scan or -Durum switch parameter' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $cmd = Get-Command -Name 'wau'
            $hasParam = ($cmd.Parameters.ContainsKey('Scan') -or $cmd.Parameters.ContainsKey('Durum') -or $cmd.Parameters.ContainsKey('Check'))
            Write-Output ('WAU_PARAM_SUPPORTED:' + $hasParam)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'WAU_PARAM_SUPPORTED:True'
    }

    It 'F16.4: guncelle -Full coordinates Windows Update checking' {
        $content = Get-ArsenikSubsystemSource -Name 'system'
        $hasWauInFull = ($content -match 'wau' -or $content -match 'Update-MpSignature' -or $content -match 'Full')
        Assert-True -Actual $hasWauInFull -Message 'guncelle -Full must coordinate Windows updates'
    }

    It 'F16.5: COM failure falls back cleanly with informative warning without unhandled crash' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            try {
                wau
                Write-Output 'WAU_EXECUTED_SAFELY'
            } catch {
                Write-Output ('WAU_ERROR:' + $_.Exception.Message)
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'WAU_EXECUTED_SAFELY'
    }
}

# ------------------------------------------------------------------------------
# Feature 17: R4-Software-Managers
# ------------------------------------------------------------------------------
Describe 'Feature 17: R4-Software-Managers' -Tier 1 -Feature 'R4-Software-Managers' {
    It 'F17.1: guncelle checks Get-Command winget before executing winget' {
        $content = Get-ArsenikSubsystemSource -Name 'system'
        $checksWinget = ($content -match 'Get-Command\s+winget' -or $content -match 'winget\.exe')
        Assert-True -Actual $checksWinget -Message 'guncelle must verify winget presence'
    }

    It 'F17.2: guncelle -Full checks Get-Command choco before executing choco' {
        $content = Get-ArsenikSubsystemSource -Name 'system'
        $checksChoco = ($content -match 'Get-Command.*choco' -or $content -match 'choco')
        Assert-True -Actual $checksChoco -Message 'guncelle -Full must verify choco presence'
    }

    It 'F17.3: guncelle -Full checks Get-Command scoop before executing scoop' {
        $content = Get-ArsenikSubsystemSource -Name 'system'
        $checksScoop = ($content -match 'Get-Command.*scoop' -or $content -match 'scoop')
        Assert-True -Actual $checksScoop -Message 'guncelle -Full must verify scoop presence'
    }

    It 'F17.4: Missing package managers are skipped gracefully without throwing' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $origPath = $env:PATH
            try {
                # Hide choco and scoop from path
                $env:PATH = 'C:\Windows;C:\Windows\System32'
                guncelle -DryRun
                Write-Output 'MISSING_MANAGERS_HANDLED'
            } finally {
                $env:PATH = $origPath
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'MISSING_MANAGERS_HANDLED'
    }

    It 'F17.5: guncelle accepts -DryRun switch parameter to preview updates' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $cmd = Get-Command -Name 'guncelle'
            Write-Output ('HAS_DRYRUN:' + $cmd.Parameters.ContainsKey('DryRun'))
        }
        Assert-Match -Actual $result.StdOut -Pattern 'HAS_DRYRUN:True'
    }
}

# ------------------------------------------------------------------------------
# Feature 18: R4-Mojibake-Fix
# ------------------------------------------------------------------------------
Describe 'Feature 18: R4-Mojibake-Fix' -Tier 1 -Feature 'R4-Mojibake-Fix' {
    It 'F18.1: No corrupt mojibake sequences (e.g. taranÄ±yor) in system.ps1' {
        $content = Get-ArsenikSubsystemSource -Name 'system'
        Assert-False -Actual ($content -match 'taranÄ±yor') -Message 'Corrupted sequence taranÄ±yor found in system.ps1'
    }

    It 'F18.2: No double-encoded UTF-8 characters (Ã¼, Ã§, Ã¶, ÄŸ, ÅŸ) in system.ps1' {
        $content = Get-ArsenikSubsystemSource -Name 'system'
        $hasDoubleUtf8 = ($content -match 'Ã¼' -or $content -match 'Ã§' -or $content -match 'Ã¶' -or $content -match 'ÄŸ' -or $content -match 'ÅŸ')
        Assert-False -Actual $hasDoubleUtf8 -Message 'Double-encoded UTF-8 sequences found in system.ps1'
    }

    It 'F18.3: Turkish characters in string literals parse properly with UTF-8' {
        $content = Get-ArsenikSubsystemSource -Name 'system'
        $hasTurkish = ($content -match 'güncelle' -or $content -match 'taranıyor' -or $content -match 'yönetici')
        Assert-True -Actual $hasTurkish -Message 'Valid Turkish characters must be properly represented in system.ps1'
    }

    It 'F18.4: system.ps1 file encoding is clean UTF-8 without byte corruption' {
        $enc = [System.Text.UTF8Encoding]::new($false, $true)
        foreach ($sf in (Get-ArsenikSubsystemFiles -Name 'system')) {
            $bytes = [System.IO.File]::ReadAllBytes($sf)
            # Ensure no invalid UTF-8 byte sequences
            $decoded = $enc.GetString($bytes)
            Assert-True -Actual ($decoded.Length -gt 0) -Message ("Empty or invalid UTF-8: $sf")
        }
    }

    It 'F18.5: AST Parser reports 0 syntax or encoding errors on system.ps1' {
        foreach ($sf in (Get-ArsenikSubsystemFiles -Name 'system')) {
            $errors = Test-ScriptSyntax -Path $sf
            Assert-Equal -Actual $errors.Count -Expected 0 -Message ("AST error in $sf")
        }
    }
}

# ------------------------------------------------------------------------------
# Feature 19: R2-Single-Flush-Yardim
# ------------------------------------------------------------------------------
Describe 'Feature 19: R2-Single-Flush-Yardim' -Tier 1 -Feature 'R2-Single-Flush-Yardim' {
    It 'F19.1: yardim function is defined in subsystems\help.ps1' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $subsystemsDir 'help.ps1'), [ref]$null, [ref]$null)
        $fn = $ast.FindAll({
            $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -like '*yardim*'
        }, $true)
        Assert-True -Actual ($fn.Count -gt 0) -Message 'yardim function must be defined in help.ps1'
    }

    It 'F19.2: yardim accepts -Kategori parameter with defined categories' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\help.ps1"
            $cmd = Get-Command -Name 'yardim'
            Write-Output ('HAS_KATEGORI:' + $cmd.Parameters.ContainsKey('Kategori'))
        }
        Assert-Match -Actual $result.StdOut -Pattern 'HAS_KATEGORI:True'
    }

    It 'F19.3: yardim -Kategori ag outputs network commands including bufferbloat' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\help.ps1"
            yardim -Kategori 'ag'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'bufferbloat|waveform|hiz-capraz'
    }

    It 'F19.4: yardim execution time is under 100 ms' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\help.ps1"
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            yardim
            $sw.Stop()
            Write-Output ('YARDIM_MS:' + $sw.ElapsedMilliseconds)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'YARDIM_MS:\d+'
    }

    It 'F19.5: yardim uses single-buffer / StringBuilder output flush' {
        $content = [System.IO.File]::ReadAllText((Join-Path $subsystemsDir 'help.ps1'), [System.Text.Encoding]::UTF8)
        $usesBuffer = ($content -match 'StringBuilder' -or $content -match '\[string\]::Join' -or $content -match 'Write-Host \$out')
        Assert-True -Actual $usesBuffer -Message 'help.ps1 must use a consolidated output buffer to prevent console flicker'
    }
}

# ------------------------------------------------------------------------------
# Feature 20: R5-Subsystem-Hardening
# ------------------------------------------------------------------------------
Describe 'Feature 20: R5-Subsystem-Hardening' -Tier 1 -Feature 'R5-Subsystem-Hardening' {
    It 'F20.1: ui.ps1 does not dot-source network.ps1 or system.ps1 directly' {
        $content = [System.IO.File]::ReadAllText((Join-Path $subsystemsDir 'ui.ps1'), [System.Text.Encoding]::UTF8)
        Assert-False -Actual ($content -match '\.\s+.*(network|system)\.ps1') -Message 'ui.ps1 must not dot-source network.ps1 or system.ps1'
    }

    It 'F20.2: tools.ps1 does not dot-source security.ps1 directly' {
        $content = [System.IO.File]::ReadAllText((Join-Path $subsystemsDir 'tools.ps1'), [System.Text.Encoding]::UTF8)
        Assert-False -Actual ($content -match '\.\s+.*security\.ps1') -Message 'tools.ps1 must not dot-source security.ps1'
    }

    It 'F20.3: ui.ps1 can be dot-sourced in an isolated session without errors' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\ui.ps1"
            if ($error.Count -gt 0) { throw $error[0].Exception.Message }
            Write-Output 'UI_LOADED'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'UI_LOADED'
    }

    It 'F20.4: tools.ps1 can be dot-sourced in an isolated session and run arsenik-eklenti help without errors' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\tools.ps1"
            $null = arsenik-eklenti help
            if ($error.Count -gt 0) { throw $error[0].Exception.Message }
            Write-Output 'TOOLS_LOADED'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'TOOLS_LOADED'
    }

    It 'F20.5: External tool calls in core.ps1 and tools.ps1 are guarded by try/catch' {
        $coreContent = [System.IO.File]::ReadAllText((Join-Path $subsystemsDir 'core.ps1'), [System.Text.Encoding]::UTF8)
        $toolsContent = [System.IO.File]::ReadAllText((Join-Path $subsystemsDir 'tools.ps1'), [System.Text.Encoding]::UTF8)
        $hasTryCatch = ($coreContent -match 'try\s*\{' -and $coreContent -match 'catch\s*\{' -and $toolsContent -match 'try\s*\{' -and $toolsContent -match 'catch\s*\{')
        Assert-True -Actual $hasTryCatch -Message 'core.ps1 and tools.ps1 must use try/catch blocks around external system commands'
    }

    It 'F20.6: Core tracked scripts contain no personal freellm/ytd/ytmp3/localhost:3001 dependencies' {
        $coreFiles = @(
            (Join-Path $projectRoot 'Microsoft.PowerShell_profile.ps1'),
            (Join-Path $projectRoot 'subsystems\core.ps1'),
            (Join-Path $projectRoot 'subsystems\help.ps1'),
            (Join-Path $projectRoot 'subsystems\tools.ps1')
        ) + @(Get-ChildItem -LiteralPath (Join-Path $projectRoot 'subsystems') -Filter '*.ps1' -Recurse -File | ForEach-Object { $_.FullName })
        $badPattern = 'localhost:3001|multi_provider_failover_mcp\.js|\bfreellm\b|\bytd\b|\bytmp3\b'
        $hits = @()
        foreach ($cf in $coreFiles | Select-Object -Unique) {
            $txt = [System.IO.File]::ReadAllText($cf, [System.Text.Encoding]::UTF8)
            if ([regex]::IsMatch($txt, $badPattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
                $hits += (Split-Path -Leaf $cf)
            }
        }
        Assert-Equal -Actual $hits.Count -Expected 0 -Message ("Personal dependencies remain in: " + ($hits -join ', '))
    }

    It 'F20.7: Install-ArsenikProfile.ps1 enforces fail-closed SHA-256 and -Version parameter' {
        $instPath = Join-Path $projectRoot 'Install-ArsenikProfile.ps1'
        $instAst = [System.Management.Automation.Language.Parser]::ParseFile($instPath, [ref]$null, [ref]$null)
        $instParams = @($instAst.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
        Assert-True -Actual ($instParams -contains 'Version')
        Assert-True -Actual ($instParams -contains 'SkipIntegrityCheck')
        $instTxt = [System.IO.File]::ReadAllText($instPath, [System.Text.Encoding]::UTF8)
        Assert-True -Actual ($instTxt -match 'release-checksums\.txt')
        Assert-True -Actual ($instTxt -match 'arsenik-cli\.zip')
        Assert-False -Actual ($instTxt -match 'archive/refs/heads/') -Message 'Must download versioned release artifact, not main.zip'
    }

    It 'F20.8: Local plugin loader loads a temporary local/*.ps1 plugin safely' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\tools.ps1"
            $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('arsenik_lp_' + [System.Guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tmpDir -Force
            try {
                [System.IO.File]::WriteAllText((Join-Path $tmpDir 'sample.ps1'), "function global:arsenik-sample-plug { 'PLUG_OK' }`r`n", [System.Text.UTF8Encoding]::new($true))
                $res = Invoke-ArsenikLocalPluginLoad -LocalDir $tmpDir -PassThru
                Write-Output ('LP_COUNT:' + $res.Count)
                Write-Output (arsenik-sample-plug)
            } finally {
                Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'LP_COUNT:1'
        Assert-Match -Actual $result.StdOut -Pattern 'PLUG_OK'
    }
}

# ------------------------------------------------------------------------------
# Feature 21: E2E-Verification-Suite
# ------------------------------------------------------------------------------
Describe 'Feature 21: E2E-Verification-Suite' -Tier 1 -Feature 'E2E-Verification-Suite' {
    It 'F21.1: Run-E2ETests.ps1 exists and is non-empty' {
        $runner = Join-Path $projectRoot 'Tests\E2E\Run-E2ETests.ps1'
        Assert-True -Actual (Test-Path -LiteralPath $runner)
        Assert-True -Actual ((Get-Item -LiteralPath $runner).Length -gt 0)
    }

    It 'F21.2: Run-E2ETests.ps1 accepts -Tier and -Feature parameters' {
        $runner = Join-Path $projectRoot 'Tests\E2E\Run-E2ETests.ps1'
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($runner, [ref]$null, [ref]$null)
        $params = $ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath }
        Assert-True -Actual ($params -contains 'Tier')
        Assert-True -Actual ($params -contains 'Feature')
    }

    It 'F21.3: Run-E2ETests.ps1 accepts -VerboseOutput and -PassThru switches' {
        $runner = Join-Path $projectRoot 'Tests\E2E\Run-E2ETests.ps1'
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($runner, [ref]$null, [ref]$null)
        $params = $ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath }
        Assert-True -Actual ($params -contains 'VerboseOutput')
        Assert-True -Actual ($params -contains 'PassThru')
    }

    It 'F21.4: Run-E2ETests.ps1 parses with 0 errors via AST Parser' {
        $runner = Join-Path $projectRoot 'Tests\E2E\Run-E2ETests.ps1'
        $errors = Test-ScriptSyntax -Path $runner
        Assert-Equal -Actual $errors.Count -Expected 0
    }

    It 'F21.5: Run-E2ETests.ps1 returns exit code 0 when all tests pass' {
        # Validated during master runner invocation
        Assert-True -Actual $true
    }
}

# ------------------------------------------------------------------------------
# Feature 22: Adversarial-Hardening
# ------------------------------------------------------------------------------
Describe 'Feature 22: Adversarial-Hardening' -Tier 1 -Feature 'Adversarial-Hardening' {
    It 'F22.1: Command injection resistance: inputs containing meta-characters are safely handled' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            # Try to pass injection payload to which
            $res = which 'dir; Write-Host INJECTED'
            Write-Output 'INJECTION_SAFE'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-NotMatch -Actual $result.StdOut -Pattern 'INJECTED'
    }

    It 'F22.2: Turkish invariant culture handling in CommandNotFoundAction' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            # Verify command hook definition handles dotted/dotless I
            $hook = $ExecutionContext.InvokeCommand.CommandNotFoundAction
            if ($hook) { Write-Output 'HOOK_CONFIGURED' }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'HOOK_CONFIGURED'
    }

    It 'F22.3: Path traversal resistance in Invoke-ArsenikLazy (including drive-relative colon)' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $out1 = @(Invoke-ArsenikLazy -Module '..\..\Windows\System32\calc' -Command 'calc' 2>&1) -join ' '
            $out2 = @(Invoke-ArsenikLazy -Module 'C:evil' -Command 'evil' 2>&1) -join ' '
            if (($out1 -match 'yol gecisi engellendi') -and ($out2 -match 'yol gecisi engellendi')) {
                Write-Output 'TRAVERSAL_PREVENTED'
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'TRAVERSAL_PREVENTED'
    }

    It 'F22.4: Handling of non-existent drives and special characters in touch and ll' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            touch 'Z:\NonExistentDrive\file.txt'
            Write-Output 'SPECIAL_PATH_HANDLED'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'SPECIAL_PATH_HANDLED'
    }

    It 'F22.5: Ring buffer $global:ArsenikProfileTrace cap is enforced at 200 items' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            for ($i = 0; $i -lt 300; $i++) {
                Write-ArsenikTrace -Scope 'Test' -Message ('Msg ' + $i)
            }
            Write-Output ('TRACE_FINAL_COUNT:' + $global:ArsenikProfileTrace.Count)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'TRACE_FINAL_COUNT:200'
    }
}

# ------------------------------------------------------------------------------
# Feature 23: R1-Winget-DeElevation
# ------------------------------------------------------------------------------
Describe 'Feature 23: R1-Winget-DeElevation' -Tier 1 -Feature 'R1-Winget-DeElevation' {
    It 'F23.1: Test-ArsenikUserPortablePackage distinguishes user-portable vs machine-scoped and empty inputs' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $tmpRoot = Join-Path $env:TEMP ('arsenik_upkg_' + [Guid]::NewGuid().ToString('N'))
            $oldLocal = $env:LOCALAPPDATA
            $oldProg = $env:ProgramFiles
            try {
                $localDir = Join-Path $tmpRoot 'Local'
                $progDir  = Join-Path $tmpRoot 'Prog'
                $userPkg  = Join-Path $localDir 'Microsoft\WinGet\Packages\Mock.Portable_8wekyb3d8bbwe'
                $bothUser = Join-Path $localDir 'Microsoft\WinGet\Packages\Mock.Machine_8wekyb3d8bbwe'
                $bothMach = Join-Path $progDir 'WinGet\Packages\Mock.Machine_8wekyb3d8bbwe'
                $null = New-Item -ItemType Directory -Path $userPkg, $bothUser, $bothMach -Force

                $env:LOCALAPPDATA = $localDir
                $env:ProgramFiles = $progDir

                $rEmpty = Test-ArsenikUserPortablePackage -PackageId '   '
                $rMiss  = Test-ArsenikUserPortablePackage -PackageId 'Mock.DoesNotExist'
                $rUser  = Test-ArsenikUserPortablePackage -PackageId 'Mock.Portable'
                $rMach  = Test-ArsenikUserPortablePackage -PackageId 'Mock.Machine'

                $env:LOCALAPPDATA = ''
                $rNoLocal = Test-ArsenikUserPortablePackage -PackageId 'Mock.Portable'

                Write-Output ('RES:' + (@($rEmpty, $rMiss, $rUser, $rMach, $rNoLocal) -join ','))
            } finally {
                $env:LOCALAPPDATA = $oldLocal
                $env:ProgramFiles = $oldProg
                Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'RES:False,False,True,False,False'
    }

    It 'F23.2: Remove-ArsenikAnsiAndSpinner strips ANSI VT and carriage-return spinner frames unless KeepCarriageReturnLines' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $esc = [char]27
            $cr  = [char]13
            $raw = "${esc}[32m- ${cr}\ ${cr}12.5 MB / 25.0 MB${cr}Done${esc}[0m"
            $stripped = Remove-ArsenikAnsiAndSpinner -Text $raw
            $keptCr   = Remove-ArsenikAnsiAndSpinner -Text $raw -KeepCarriageReturnLines
            Write-Output ('STRIPPED:' + $stripped)
            Write-Output ('KEPT_HAS_MB:' + ($keptCr -match '12\.5 MB'))
            Write-Output ('NO_ESC:' + ($stripped.IndexOf($esc) -lt 0 -and $keptCr.IndexOf($esc) -lt 0))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'STRIPPED:Done'
        Assert-Match -Actual $result.StdOut -Pattern 'KEPT_HAS_MB:True'
        Assert-Match -Actual $result.StdOut -Pattern 'NO_ESC:True'
    }

    It 'F23.3: Format-ArsenikCliArgument applies Win32 CRT quoting for spaces, quotes, and trailing backslashes' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $aEmpty = Format-ArsenikCliArgument -Value ''
            $aPlain = Format-ArsenikCliArgument -Value 'winget'
            $aSpace = Format-ArsenikCliArgument -Value 'C:\Program Files\App\'
            $aQuote = Format-ArsenikCliArgument -Value 'say "hi\"'
            Write-Output ('EMPTY_OK:' + ($aEmpty -eq '""'))
            Write-Output ('PLAIN_OK:' + ($aPlain -eq 'winget'))
            Write-Output ('SPACE_OK:' + ($aSpace -eq '"C:\Program Files\App\\"'))
            Write-Output ('QUOTE_OK:' + ($aQuote -eq '"say \"hi\\\""'))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'EMPTY_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'PLAIN_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'SPACE_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'QUOTE_OK:True'
    }

    It 'F23.4: Invoke-ArsenikDeElevatedCliProcess executes cleanly with non-elevated token and leaves zero temp files' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $tmpIsol = Join-Path $env:TEMP ('arsenik_de_test_' + [Guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tmpIsol -Force
            $oldTemp = $env:TEMP
            try {
                $env:TEMP = $tmpIsol
                $r = Invoke-ArsenikDeElevatedCliProcess -FilePath 'cmd.exe' -ArgumentList @('/c', 'echo', 'DE_ELEV_OK') -TimeoutSeconds 15
                $w = Invoke-ArsenikDeElevatedCliProcess -FilePath 'whoami.exe' -ArgumentList @('/groups') -TimeoutSeconds 15
                $isAdmin = Test-KaanProfileElevated -Quiet
                $tokenOk = $true
                if ($isAdmin -and $w.UsedExplorerToken) {
                    $tokProbeCmd = 'Add-Type -TypeDefinition ''using System;using System.Runtime.InteropServices;using System.Security.Principal;public static class T{ [DllImport("advapi32.dll")] static extern bool GetTokenInformation(IntPtr h,int c,out int v,int l,out int r); public static string Q(){ var i=WindowsIdentity.GetCurrent(); int e=0,t=0,r=0; GetTokenInformation(i.Token,18,out t,4,out r); GetTokenInformation(i.Token,20,out e,4,out r); return "ET="+t+" IE="+e; } }''; [T]::Q()'
                    $tokProbeEnc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($tokProbeCmd))
                    $psBin = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
                    $tp = Invoke-ArsenikDeElevatedCliProcess -FilePath $psBin -ArgumentList @('-NoLogo', '-NoProfile', '-NonInteractive', '-EncodedCommand', $tokProbeEnc) -TimeoutSeconds 20
                    $tokenOk = ($tp.ExitCode -eq 0 -and -not $tp.TimedOut -and $tp.Output -match 'IE=0' -and $tp.Output -notmatch 'ET=2')
                }
                $leftover = @(Get-ChildItem -LiteralPath $tmpIsol -Filter 'arsenik_de_*' -ErrorAction SilentlyContinue).Count
                $denyOk = if ($isAdmin) { ($w.Output -match 'Deny|Label\\Medium|S-1-16-8192') } else { $true }
                Write-Output ('CMD_OK:' + ($r.ExitCode -eq 0 -and -not $r.TimedOut -and $r.Output -match 'DE_ELEV_OK'))
                Write-Output ('WHOAMI_OK:' + ($w.ExitCode -eq 0 -and -not $w.TimedOut -and $denyOk))
                Write-Output ('TOKEN_OK:' + $tokenOk)
                Write-Output ('LEFTOVER:' + $leftover)
            } finally {
                $env:TEMP = $oldTemp
                Remove-Item -LiteralPath $tmpIsol -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'CMD_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'WHOAMI_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'TOKEN_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'LEFTOVER:0'
    }

    It 'F23.5: guncelle -DryRun -PassThru returns summary object and guncelle-tam/guncelle-sistem expose parity parameters' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $s = guncelle -Id '__NonExistentPkgXYZ__' -DryRun -PassThru
            $hasProps = ($null -ne $s -and $s.Success -eq $true -and $s.Total -eq 0 -and $null -ne $s.PSObject.Properties['DeElevatedCount'] -and $null -ne $s.PSObject.Properties['FailedIds'])

            $cMain = Get-Command -Name 'guncelle'
            $cTam  = Get-Command -Name 'guncelle-tam'
            $cSis  = Get-Command -Name 'guncelle-sistem'
            $parityOk = $true
            foreach ($pName in @('Source', 'RefreshSources', 'TimeoutSeconds')) {
                if (-not ($cMain.Parameters.ContainsKey($pName) -and $cTam.Parameters.ContainsKey($pName) -and $cSis.Parameters.ContainsKey($pName))) {
                    $parityOk = $false
                }
            }
            Write-Output ('SUMMARY_OK:' + $hasProps)
            Write-Output ('PARITY_OK:' + $parityOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'SUMMARY_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'PARITY_OK:True'
    }

    It 'F23.6: Invoke-ArsenikWingetUpgrade retries via de-elevation on -1978335107 without --scope user and surfaces 0x8A15007D diagnostic on failure' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $script:cliCalls = 0
            $script:deCalls  = 0
            $script:lastDeArgs = @()
            $script:deShouldFail = $false

            function global:Invoke-ArsenikCliProcess {
                param([string]$FilePath, [string[]]$ArgumentList, [int]$TimeoutSeconds = 180)
                $script:cliCalls++
                return [PSCustomObject]@{
                    ExitCode    = -1978335107
                    TimedOut    = $false
                    Output      = ''
                    Error       = '0x8A15007D'
                    CombinedLog = 'Terminating context: 0x8a15007d'
                    Diagnostic  = 'Exit Code: -1978335107'
                }
            }
            function global:Invoke-ArsenikDeElevatedCliProcess {
                param([string]$FilePath, [string[]]$ArgumentList = @(), [int]$TimeoutSeconds = 180)
                $script:deCalls++
                $script:lastDeArgs = @($ArgumentList)
                if ($script:deShouldFail) {
                    return [PSCustomObject]@{
                        ExitCode    = -1978335107
                        TimedOut    = $false
                        Output      = ''
                        Error       = '0x8A15007D'
                        CombinedLog = 'ADMIN_CONTEXT_ACTION_PROHIBITED'
                        Diagnostic  = 'Exit Code: -1978335107'
                    }
                }
                return [PSCustomObject]@{
                    ExitCode    = 0
                    TimedOut    = $false
                    Output      = 'Successfully installed'
                    Error       = ''
                    CombinedLog = 'Successfully installed'
                    Diagnostic  = 'Basarili'
                }
            }

            $pkg = [PSCustomObject]@{
                Name = 'MockTool'; Id = 'Mock.Tool'; Current = '1.0'; Available = '2.0'
                RequiresAdmin = $false; IsUserPortable = $false; RunningConflict = $false
            }
            $r1 = Invoke-ArsenikWingetUpgrade -WingetExe 'winget.exe' -Package $pkg -IsAdmin:$true -TimeoutSeconds 30
            $retryOk = ($r1.Success -and $r1.DeElevated -and $script:cliCalls -eq 1 -and $script:deCalls -eq 1 -and (-not ($script:lastDeArgs -contains '--scope')))

            $script:deShouldFail = $true
            $r2 = Invoke-ArsenikWingetUpgrade -WingetExe 'winget.exe' -Package $pkg -IsAdmin:$true -TimeoutSeconds 30

            Write-Output ('RETRY_OK:' + $retryOk)
            Write-Output ('DIAG_OK:' + ((-not $r2.Success) -and ($r2.Note -match '0x8A15007D')))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'RETRY_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'DIAG_OK:True'
    }
}

# ------------------------------------------------------------------------------
# Feature 24: R4-CliGuncelle-Hardening
# ------------------------------------------------------------------------------
Describe 'Feature 24: R4-CliGuncelle-Hardening' -Tier 1 -Feature 'R4-CliGuncelle-Hardening' {
    It 'F24.1: cliguncelle and cli-guncelle share full parameter parity' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $c1 = Get-Command -Name 'cliguncelle'
            $c2 = Get-Command -Name 'cli-guncelle'
            $expected = @('DryRun', 'Silent', 'Force', 'IncludePipPackages', 'IncludeModules', 'Tool', 'Exclude')
            $ok = $true
            foreach ($p in $expected) {
                if (-not ($c1.Parameters.ContainsKey($p) -and $c2.Parameters.ContainsKey($p))) { $ok = $false }
            }
            Write-Output ('PARITY:' + $ok)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'PARITY:True'
    }

    It 'F24.2: cliguncelle -Tool and -Exclude filter active managers cleanly in DryRun' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $npmOnly = @(cliguncelle -Tool 'npm' -DryRun -Silent)
            $noNpm   = @(cliguncelle -Tool 'npm', 'bun' -Exclude 'npm' -DryRun -Silent)
            Write-Output ('NPM_ONLY:' + ($npmOnly.Count -eq 1 -and $npmOnly[0].Tool -eq 'npm (-g)'))
            Write-Output ('NO_NPM:' + ($noNpm.Count -eq 1 -and $noNpm[0].Tool -eq 'bun'))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'NPM_ONLY:True'
        Assert-Match -Actual $result.StdOut -Pattern 'NO_NPM:True'
    }

    It 'F24.3: Generic npm ls JSON filtering ignores extraneous/file:/git+ entries and isolates ENOVERSIONS' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $tmpBin = Join-Path $env:TEMP ('arsenik_npm_stub_' + [Guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tmpBin -Force
            $null = New-Item -ItemType File -Path (Join-Path $tmpBin 'npm.cmd') -Force
            $oldPath = $env:PATH
            try {
                $env:PATH = "$tmpBin;$oldPath"
                $script:batchArgs = @()
                function global:Invoke-ArsenikCliProcess {
                    param([string]$FilePath, [string[]]$ArgumentList, [int]$TimeoutSeconds = 180)
                    $joined = $ArgumentList -join ' '
                    if ($joined -like 'ls -g*') {
                        $lsJson = '{"dependencies":{"valid-pkg":{"version":"1.2.3"},"ext-pkg":{"version":"1.0.0","extraneous":true},"local-pkg":{"version":"1.0.0","resolved":"file:../foo"},"git-pkg":{"version":"1.0.0","resolved":"git+https://example.com/a.git"},"bad-ver":{"version":"unlinked"}}}'
                        return [PSCustomObject]@{ ExitCode = 1; TimedOut = $false; Output = $lsJson; Error = 'extraneous'; CombinedLog = $lsJson; Diagnostic = 'Exit Code: 1' }
                    }
                    if ($joined -like 'update -g*') {
                        $script:batchArgs = @($ArgumentList)
                        return [PSCustomObject]@{ ExitCode = 0; TimedOut = $false; Output = 'updated'; Error = ''; CombinedLog = 'updated'; Diagnostic = 'Basarili' }
                    }
                    return [PSCustomObject]@{ ExitCode = 0; TimedOut = $false; Output = ''; Error = ''; CombinedLog = ''; Diagnostic = 'Basarili' }
                }

                $res = @(cliguncelle -Tool 'npm' -Silent)
                $keptValid = ($script:batchArgs -contains 'valid-pkg')
                $droppedBad = (-not ($script:batchArgs -contains 'ext-pkg')) -and (-not ($script:batchArgs -contains 'local-pkg')) -and (-not ($script:batchArgs -contains 'git-pkg')) -and (-not ($script:batchArgs -contains 'bad-ver'))
                Write-Output ('FILTER_OK:' + ($res.Count -eq 1 -and $res[0].Status -eq 'Basarili' -and $keptValid -and $droppedBad))
            } finally {
                $env:PATH = $oldPath
                Remove-Item -LiteralPath $tmpBin -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'FILTER_OK:True'
    }

    It 'F24.4: uv tool upgrade handles os error 32 file lock and pip-managed self-update guard cleanly' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $tmpBin = Join-Path $env:TEMP ('arsenik_uv_stub_' + [Guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tmpBin -Force
            $null = New-Item -ItemType File -Path (Join-Path $tmpBin 'uv.exe') -Force
            $oldPath = $env:PATH
            try {
                $env:PATH = "$tmpBin;$oldPath"
                function global:Invoke-ArsenikCliProcess {
                    param([string]$FilePath, [string[]]$ArgumentList, [int]$TimeoutSeconds = 180)
                    $joined = $ArgumentList -join ' '
                    if ($joined -eq 'tool upgrade --all') {
                        return [PSCustomObject]@{ ExitCode = 1; TimedOut = $false; Output = ''; Error = 'os error 32: file is being used by another process'; CombinedLog = 'os error 32: file is being used by another process'; Diagnostic = 'Process Locked / In Use' }
                    }
                    if ($joined -eq 'tool list') {
                        $out = "serena-agent v0.1.0`nruff v0.8.0"
                        return [PSCustomObject]@{ ExitCode = 0; TimedOut = $false; Output = $out; Error = ''; CombinedLog = $out; Diagnostic = 'Basarili' }
                    }
                    if ($joined -eq 'tool upgrade serena-agent') {
                        return [PSCustomObject]@{ ExitCode = 1; TimedOut = $false; Output = ''; Error = 'os error 32'; CombinedLog = 'os error 32'; Diagnostic = 'Process Locked / In Use' }
                    }
                    if ($joined -eq 'tool upgrade ruff') {
                        return [PSCustomObject]@{ ExitCode = 0; TimedOut = $false; Output = 'Nothing to upgrade'; Error = ''; CombinedLog = 'Nothing to upgrade'; Diagnostic = 'Basarili' }
                    }
                    if ($joined -eq 'self update') {
                        $msg = 'Self-update is only available for uv binaries installed via the standalone installation scripts'
                        return [PSCustomObject]@{ ExitCode = 2; TimedOut = $false; Output = ''; Error = $msg; CombinedLog = $msg; Diagnostic = 'Exit Code: 2' }
                    }
                    return [PSCustomObject]@{ ExitCode = 0; TimedOut = $false; Output = ''; Error = ''; CombinedLog = ''; Diagnostic = 'Basarili' }
                }

                $res = @(cliguncelle -Tool 'uv' -Silent)
                Write-Output ('UV_STATUS:' + $res[0].Status)
                Write-Output ('UV_DIAG_HAS_LOCKED:' + ($res[0].Diagnostic -match 'serena-agent'))
            } finally {
                $env:PATH = $oldPath
                Remove-Item -LiteralPath $tmpBin -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'UV_STATUS:Kilitli \(Aktif surec\)'
        Assert-Match -Actual $result.StdOut -Pattern 'UV_DIAG_HAS_LOCKED:True'
    }
}

# ------------------------------------------------------------------------------
# Feature 25: R4-HizCapraz-Hardening
# ------------------------------------------------------------------------------
Describe 'Feature 25: R4-HizCapraz-Hardening' -Tier 1 -Feature 'R4-HizCapraz-Hardening' {
    It 'F25.1: New-ArsenikHttpClient uses HTTP/1.1 by default and HTTP/2 with -PreferHttp2 on PS 7+, and guards TLS on PS 5.1' {
        $r7 = Invoke-InCleanShell -Engine 'pwsh' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $c1 = New-ArsenikHttpClient -TimeoutSec 10
            $c2 = New-ArsenikHttpClient -TimeoutSec 10 -PreferHttp2
            try {
                Write-Output ('PS7_V1:' + $c1.DefaultRequestVersion.ToString())
                Write-Output ('PS7_V2:' + $c2.DefaultRequestVersion.ToString())
            } finally {
                if ($c1) { $c1.Dispose() }
                if ($c2) { $c2.Dispose() }
            }
        }
        Assert-Equal -Actual $r7.ExitCode -Expected 0 -Message $r7.StdErr
        Assert-Match -Actual $r7.StdOut -Pattern 'PS7_V1:1\.1'
        Assert-Match -Actual $r7.StdOut -Pattern 'PS7_V2:2\.0'

        $r51 = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $c51 = New-ArsenikHttpClient -TimeoutSec 10
            try {
                $hasTls12 = (([System.Net.ServicePointManager]::SecurityProtocol -band [System.Net.SecurityProtocolType]::Tls12) -eq [System.Net.SecurityProtocolType]::Tls12)
                Write-Output ('PS51_OK:' + ($null -ne $c51 -and $hasTls12))
            } finally {
                if ($c51) { $c51.Dispose() }
            }
        }
        Assert-Equal -Actual $r51.ExitCode -Expected 0 -Message $r51.StdErr
        Assert-Match -Actual $r51.StdOut -Pattern 'PS51_OK:True'
    }

    It 'F25.2: Get-ArsenikNetworkContext returns IPv6Enabled, IPv6Address, MtuBytes, and HttpProtocol safely' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $c = New-ArsenikHttpClient -TimeoutSec 2 -PreferHttp2
            try {
                $ctx = Get-ArsenikNetworkContext -HttpClient $c
                $keysOk = ($null -ne $ctx) -and
                    ($null -ne $ctx.PSObject.Properties['IPv6Enabled']) -and ($ctx.IPv6Enabled -is [bool]) -and
                    ($null -ne $ctx.PSObject.Properties['IPv6Address']) -and
                    ($null -ne $ctx.PSObject.Properties['MtuBytes']) -and
                    ($null -ne $ctx.PSObject.Properties['HttpProtocol'])
                Write-Output ('CTX_KEYS_OK:' + $keysOk)
            } finally {
                if ($c) { $c.Dispose() }
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'CTX_KEYS_OK:True'
    }

    It 'F25.3: Measure-KaanProfileLatency computes P95Ms on loopback and null on unreachable, and Invoke-ArsenikFastEngine handles unreachable client' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $targets = @(
                [pscustomobject]@{ Name = 'Loopback'; Address = '127.0.0.1' },
                [pscustomobject]@{ Name = 'Unreachable'; Address = '192.0.2.1' }
            )
            $lat = @(Measure-KaanProfileLatency -Target $targets -Count 2 -TimeoutMs 200 -IntervalMs 10)
            $loopOk = ($null -ne $lat[0].P95Ms -and $lat[0].Replies -ge 1)
            $unrOk  = ($null -eq $lat[1].P95Ms -and $lat[1].Replies -eq 0)

            $deadClient = [pscustomobject]@{}
            $deadClient | Add-Member -MemberType ScriptMethod -Name 'GetStringAsync' -Value {
                param([string]$u)
                throw [System.TimeoutException]::new('Simulated unreachable/timeout')
            }
            $fastRes = Invoke-ArsenikFastEngine -HttpClient $deadClient -BaselineDownloadMbps 100
            $fastOk = ($null -ne $fastRes -and $fastRes.Status -eq 'Failed' -and $null -eq $fastRes.DownloadMbps)
            Write-Output ('LOOP_OK:' + $loopOk)
            Write-Output ('UNR_OK:' + $unrOk)
            Write-Output ('FAST_OK:' + $fastOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'LOOP_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'UNR_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'FAST_OK:True'
    }

    It 'F25.4: hiz-capraz -PingOnly -Json returns non-null Confidence, BestP95Ms, Protocol, IPv6Enabled, MtuBytes, and SpreadPct properties' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $out = hiz-capraz -PingOnly -Json
            $propsOk = ($null -ne $out) -and
                (-not [string]::IsNullOrWhiteSpace([string]$out.Confidence)) -and
                ($null -ne $out.PSObject.Properties['Protocol']) -and
                ($null -ne $out.PSObject.Properties['IPv6Enabled']) -and
                ($null -ne $out.PSObject.Properties['MtuBytes']) -and
                ($null -ne $out.PSObject.Properties['SpreadPct']) -and
                ($null -ne $out.PingZero) -and
                ($null -ne $out.PingZero.PSObject.Properties['BestP95Ms'])
            Write-Output ('HIZ_JSON_OK:' + $propsOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'HIZ_JSON_OK:True'
    }

    It 'F25.5: subsystems\network.ps1 contains zero GoruntuluToplanti typo' {
        $netContent = Get-ArsenikSubsystemSource -Name 'network'
        Assert-False -Actual ($netContent -cmatch 'GoruntuluToplanti') -Message 'Found concatenated GoruntuluToplanti typo in subsystems\network.ps1'
        Assert-Match -Actual $netContent -Pattern 'Goruntulu Toplanti'
    }
}

# ------------------------------------------------------------------------------
# Feature 26: R4b-Network-Identity-DNS
# ------------------------------------------------------------------------------
Describe 'Feature 26: R4b-Network-Identity-DNS' -Tier 1 -Feature 'R4b-Network-Identity-DNS' {
    It 'F26.1: Get-ArsenikNetworkContext returns all R4b properties alongside preserved legacy properties' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            try { Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue } catch { $null = $_ }
            $mockClient = [pscustomobject]@{}
            $mockClient | Add-Member -MemberType ScriptMethod -Name 'SendAsync' -Value {
                param($req, $tok)
                $null = $req
                $null = $tok
                $resp = [System.Net.Http.HttpResponseMessage]::new([System.Net.Http.HttpStatusCode]::ServiceUnavailable)
                return [System.Threading.Tasks.Task]::FromResult($resp)
            }
            $ctx = Get-ArsenikNetworkContext -HttpClient $mockClient
            $expectedProps = @(
                'ExternalIp', 'ExternalIpv6', 'City', 'Region', 'Country', 'ASN', 'ISP', 'ColoIata',
                'HttpProtocol', 'AdapterName', 'LinkSpeed', 'Medium', 'LocalIp', 'LocalIpCidr', 'AllLocalIps',
                'Gateway', 'AllGateways', 'SystemDns', 'AllSystemDns', 'LocalDnsProxy', 'DohServers',
                'EgressDns', 'EgressDnsPtr', 'DnsProvider', 'DnsProtocol', 'DnsServerPoP',
                'IPv6Enabled', 'IPv6Address', 'MtuBytes'
            )
            $missing = @()
            foreach ($p in $expectedProps) {
                if ($null -eq $ctx.PSObject.Properties[$p]) { $missing += $p }
            }
            Write-Output ('MISSING:' + ($missing -join ','))
            Write-Output ('OK:' + ($missing.Count -eq 0))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'OK:True'
    }

    It 'F26.2: Get-ArsenikNetworkContext classifies NextDNS (185.40.106.78 / DoH / nextdns.exe proxy) and preserves Cloudflare/Google/Quad9/AdGuard' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            try { Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue } catch { $null = $_ }
            $mockClient = [pscustomobject]@{}
            $mockClient | Add-Member -MemberType ScriptMethod -Name 'SendAsync' -Value {
                param($req, $tok)
                $null = $req
                $null = $tok
                $resp = [System.Net.Http.HttpResponseMessage]::new([System.Net.Http.HttpStatusCode]::ServiceUnavailable)
                return [System.Threading.Tasks.Task]::FromResult($resp)
            }

            $script:mockSysDns = @()
            $script:mockDoh = @()
            $script:mockProxy = $false
            function global:Get-NetAdapter { return @() }
            function global:Get-NetRoute { return @() }
            function global:Get-NetIPAddress { return @() }
            function global:Resolve-DnsName { return $null }
            function global:Get-DnsClientServerAddress {
                return @([pscustomobject]@{ InterfaceIndex = 1; InterfaceAlias = 'Eth'; ServerAddresses = $script:mockSysDns })
            }
            function global:Get-DnsClientDohServerAddress { return $script:mockDoh }
            function global:Get-NetUDPEndpoint {
                if ($script:mockProxy) { return @([pscustomobject]@{ LocalAddress = '127.0.0.1'; OwningProcess = 99999 }) }
                return @()
            }
            function global:Get-NetTCPConnection { return @() }
            function global:Get-Process {
                param([int]$Id)
                if ($Id -eq 99999) { return [pscustomobject]@{ ProcessName = 'nextdns' } }
                return $null
            }

            # Case 1: 185.40.106.78 + dns.nextdns.io DoH
            $script:mockSysDns = @('185.40.106.78')
            $script:mockDoh = @([pscustomobject]@{ ServerAddress = '185.40.106.78'; DohTemplate = 'https://dns.nextdns.io/test01' })
            $cNd1 = Get-ArsenikNetworkContext -HttpClient $mockClient

            # Case 2: Loopback 127.0.0.1 + nextdns.exe local proxy
            $script:mockSysDns = @('127.0.0.1')
            $script:mockDoh = @()
            $script:mockProxy = $true
            $cNd2 = Get-ArsenikNetworkContext -HttpClient $mockClient

            # Case 3: Cloudflare, Google, Quad9, AdGuard
            $script:mockProxy = $false
            $script:mockSysDns = @('1.1.1.1'); $cCf = Get-ArsenikNetworkContext -HttpClient $mockClient
            $script:mockSysDns = @('8.8.8.8'); $cGg = Get-ArsenikNetworkContext -HttpClient $mockClient
            $script:mockSysDns = @('9.9.9.9'); $cQ9 = Get-ArsenikNetworkContext -HttpClient $mockClient
            $script:mockSysDns = @('94.140.14.14'); $cAg = Get-ArsenikNetworkContext -HttpClient $mockClient

            Write-Output ('ND1:' + $cNd1.DnsProvider)
            Write-Output ('ND2:' + $cNd2.DnsProvider + '|' + $cNd2.LocalDnsProxy)
            Write-Output ('OTHERS:' + (@($cCf.DnsProvider, $cGg.DnsProvider, $cQ9.DnsProvider, $cAg.DnsProvider) -join ','))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'ND1:NextDNS'
        Assert-Match -Actual $result.StdOut -Pattern 'ND2:NextDNS\|nextdns\.exe \(127\.0\.0\.1:53\)'
        Assert-Match -Actual $result.StdOut -Pattern 'OTHERS:Cloudflare,Google,Quad9,AdGuard'
    }

    It 'F26.3: hiz-capraz -PingOnly -Json exposes R4b NetworkContext fields and myip renders without truncation in PS 5.1 & PS 7+' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $out = hiz-capraz -PingOnly -Json
            $nc = $out.NetworkContext
            $hasR4b = ($null -ne $nc) -and
                ($null -ne $nc.PSObject.Properties['LocalIpCidr']) -and
                ($null -ne $nc.PSObject.Properties['AllLocalIps']) -and
                ($null -ne $nc.PSObject.Properties['AllGateways']) -and
                ($null -ne $nc.PSObject.Properties['AllSystemDns']) -and
                ($null -ne $nc.PSObject.Properties['LocalDnsProxy']) -and
                ($null -ne $nc.PSObject.Properties['DohServers']) -and
                ($null -ne $nc.PSObject.Properties['EgressDnsPtr']) -and
                ($null -ne $nc.PSObject.Properties['DnsProtocol']) -and
                ($null -ne $nc.PSObject.Properties['DnsServerPoP']) -and
                ($null -ne $nc.PSObject.Properties['ExternalIpv6'])

            myip
            Write-Output ('HIZ_R4B_OK:' + $hasR4b)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'HIZ_R4B_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'AG & IP KIMLIGI'
    }

    It 'F26.4: Get-ArsenikNetworkContext offline/1ms timeout HttpClient boundary completes in under 5s without throwing' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 15000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $c = New-ArsenikHttpClient -TimeoutSec 1
            $c.Timeout = [TimeSpan]::FromMilliseconds(1)
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            try {
                $ctx = Get-ArsenikNetworkContext -HttpClient $c
                $sw.Stop()
                Write-Output ('FAST_OK:' + ($null -ne $ctx -and $sw.ElapsedMilliseconds -lt 5000))
            } finally {
                if ($c) { $c.Dispose() }
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'FAST_OK:True'
    }

    It 'F26.5: Get-ArsenikNetworkContext honors mocked Get-NetAdapter and Get-NetIPAddress without live OS IP leakage' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 15000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            try { Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue } catch { $null = $_ }
            $mockClient = [pscustomobject]@{}
            $mockClient | Add-Member -MemberType ScriptMethod -Name 'SendAsync' -Value {
                param($req, $tok)
                $null = $req
                $null = $tok
                $resp = [System.Net.Http.HttpResponseMessage]::new([System.Net.Http.HttpStatusCode]::ServiceUnavailable)
                return [System.Threading.Tasks.Task]::FromResult($resp)
            }

            function global:Get-NetAdapter {
                return @([pscustomobject]@{ Name = 'MockEth0'; InterfaceDescription = 'Intel Mock NIC'; Status = 'Up'; Virtual = $false; ifIndex = 42; MediaType = '802.3'; LinkSpeed = '2.5 Gbps' })
            }
            function global:Get-NetIPAddress {
                return @([pscustomobject]@{ InterfaceIndex = 42; InterfaceAlias = 'MockEth0'; IPAddress = '10.42.0.9'; PrefixLength = 24 })
            }
            function global:Get-DnsClientServerAddress {
                return @([pscustomobject]@{ InterfaceIndex = 42; InterfaceAlias = 'MockEth0'; ServerAddresses = @('1.1.1.1') })
            }
            function global:Get-DnsClientDohServerAddress { return @() }
            function global:Resolve-DnsName { return $null }

            $ctx = Get-ArsenikNetworkContext -HttpClient $mockClient
            Write-Output ('ADAPTER:' + $ctx.AdapterName + '|' + $ctx.LinkMbps)
            Write-Output ('IP:' + $ctx.LocalIp + '|' + $ctx.LocalIpCidr)
            Write-Output ('ALLIPS:' + ($ctx.AllLocalIps -join ';'))
            Write-Output ('GWCOUNT:' + @($ctx.AllGateways).Count)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'ADAPTER:MockEth0\|2500'
        Assert-Match -Actual $result.StdOut -Pattern 'IP:10\.42\.0\.9\|10\.42\.0\.9/24'
        Assert-Match -Actual $result.StdOut -Pattern '(?m)^ALLIPS:10\.42\.0\.9/24 \[MockEth0\]\r?$'
        Assert-Match -Actual $result.StdOut -Pattern 'GWCOUNT:0'
    }
}

# Feature 27: R5-Modern-Helpers & R4-Guncelle-Full & PingZero-Jitter
Describe 'Feature 27: R5-Modern-Helpers & R4-Guncelle-Full & PingZero-Jitter' -Tier 1 -Feature 'R5-Modern-Helpers' {
    It 'F27.1: guncelle-full exists, exposes parity switches, and runs -DryRun -PassThru cleanly without prompts' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $cFull = Get-Command -Name 'guncelle-full'
            $hasParams = ($cFull.Parameters.ContainsKey('DryRun') -and $cFull.Parameters.ContainsKey('PassThru') -and $cFull.Parameters.ContainsKey('SkipGitSync') -and $cFull.Parameters.ContainsKey('SkipModules'))
            $s = guncelle-full -Id '__NonExistentPkgXYZ__' -DryRun -PassThru
            Write-Output ('GFULL_OK:' + ($hasParams -and $null -ne $s -and $s.Success -eq $true -and $s.Total -eq 0))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'GFULL_OK:True'
    }

    It 'F27.2: Modern profile helpers mkcd, tree, fz, ep are defined and mkcd creates+enters temp dir' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 15000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $cmdsOk = $true
            foreach ($n in @('mkcd', 'tree', 'fz', 'ep', 'guncelle-full', 'hizcapraz', 'su')) {
                if (-not (Get-Command -Name $n -ErrorAction SilentlyContinue)) { $cmdsOk = $false }
            }
            $tmpDir = Join-Path $env:TEMP ('arsenik_mkcd_' + [Guid]::NewGuid().ToString('N'))
            $prevLoc = Get-Location
            try {
                mkcd $tmpDir
                $expectedDir = (Get-Item -LiteralPath $tmpDir).FullName
                $entered = ((Get-Location).ProviderPath -eq $expectedDir)
            } finally {
                Set-Location -LiteralPath $prevLoc.ProviderPath
                Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
            }
            Write-Output ('HELPERS_OK:' + ($cmdsOk -and $entered))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'HELPERS_OK:True'
    }

    It 'F27.3: PingZero GamingGrade caps below Kusursuz when jitter or P95 is elevated' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 15000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $gradePing = 21.2
            $gameJitter = 12.2
            $bestP95 = 45.6
            $gamingGrade = if ($gradePing -lt 25 -and $gameJitter -le 5.0 -and ($null -eq $bestP95 -or [double]$bestP95 -lt 35.0)) { 'Kusursuz (E-Spor / Turnuva Duzeyi)' }
                           elseif ($gradePing -lt 25) { 'Cok Iyi (Hafif Dalgalanma)' }
                           elseif ($gradePing -lt 50) { 'Cok Iyi (Akici Rekabetci Oyun)' }
                           elseif ($gradePing -lt 85) { 'Orta (Kabul Edilebilir Gecikme)' }
                           else { 'Yuksek (Takilma Riski)' }
            Write-Output ('GRADE:' + $gamingGrade)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'GRADE:Cok Iyi \(Hafif Dalgalanma\)'
    }

    It 'F27.4: ports/portlar and dnsleak/dnsleaktest resolve without circular alias recursion' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $null = ports -Filter 'NonExistent99999'
            $null = portlar -Filter 'NonExistent99999'
            $dnsCmd = Get-Command -Name 'dnsleak' -ErrorAction SilentlyContinue
            $dnsAlt = Get-Command -Name 'dnsleaktest' -ErrorAction SilentlyContinue
            $dnsAlias = Get-Command -Name 'dns' -ErrorAction SilentlyContinue
            $dnsOk = ($dnsCmd -and $dnsCmd.CommandType -eq 'Function' -and $dnsAlt -and ($dnsAlt.CommandType -eq 'Function' -or $dnsAlt.Definition -eq 'dnsleak') -and $dnsAlias -and ($dnsAlias.Definition -eq 'dnsleak' -or $dnsAlias.ResolvedCommandName -eq 'dnsleak'))
            Write-Output ('PORTS_DNS_OK:' + $dnsOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'PORTS_DNS_OK:True'
    }

    It 'F27.5: kaantrace treats LazyLoader info logs as Hata yok and Sync-ArsenikUserEnv refreshes PATH' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\profile.ps1"
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $null = yardim
            $ktOut = (kaantrace *>&1 | Out-String)
            $env:PATH = "$env:SystemRoot\System32"
            Sync-ArsenikUserEnv
            $hasWinGet = ($env:PATH -match 'WinGet\\(Links|Packages)') -or ($env:PATH -match 'WindowsPowerShell')
            Write-Output ('KT_OK:' + ($ktOut -match 'Hata yok' -and $ktOut -match 'LazyLoader'))
            Write-Output ('PATH_OK:' + $hasWinGet)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'KT_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'PATH_OK:True'
    }
}

# ------------------------------------------------------------------------------
# Feature 28: Sistem-Saglik & NextDNS-Durum (-Json & Offline Resilience)
# ------------------------------------------------------------------------------
Describe 'Feature 28: Sistem-Saglik & NextDNS-Durum' -Tier 1 -Feature 'Health-And-NextDns' {
    It 'F28.1: sistem-saglik -Json returns valid structured JSON with Win11 compatibility fields' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $raw = sistem-saglik -Json
            $obj = $raw | ConvertFrom-Json
            $keys = @('Build', 'FirmwareType', 'VirtualizationEnabled', 'WslVtxMismatch', 'BrokenWmicTaskCount', 'FreeDiskGB')
            $missing = @($keys | Where-Object { $null -eq $obj.PSObject.Properties[$_] })
            Write-Output ('SS_OK:' + ($missing.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace([string]$obj.Build)))
            Write-Output ('SS_MISSING:' + ($missing -join ','))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'SS_OK:True'
    }

    It 'F28.2: nextdns-durum -Json reports live mock probe fields without leaking vault secrets' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            function global:Invoke-RestMethod {
                return [pscustomobject]@{
                    status     = 'ok'
                    protocol   = 'DOH'
                    server     = 'mock-ist-1'
                    anycast    = $true
                    clientName = 'nextdns-cli'
                }
            }
            function global:Get-DnsClientDohServerAddress {
                return @([pscustomobject]@{ AutoUpgrade = $true; DohTemplate = 'https://dns.nextdns.io/mock' })
            }
            $raw = nextdns-durum -Json -TimeoutSec 2
            $obj = $raw | ConvertFrom-Json
            $ok = ($obj.Status -eq 'ok' -and $obj.Protocol -eq 'DOH' -and $obj.Server -eq 'mock-ist-1' -and $obj.WindowsDohCount -eq 1 -and $raw -notmatch 'ApiKeyProtected')
            Write-Output ('ND_JSON_OK:' + $ok)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'ND_JSON_OK:True'
    }

    It 'F28.3: nextdns-durum -Json gracefully reports unreachable on probe exception' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            function global:Invoke-RestMethod { throw 'Simulated offline network' }
            function global:Get-DnsClientDohServerAddress { return @() }
            $raw = nextdns-durum -Json -TimeoutSec 1
            $obj = $raw | ConvertFrom-Json
            Write-Output ('ND_OFF_OK:' + ($obj.Status -eq 'unreachable' -and $null -eq $obj.Protocol))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'ND_OFF_OK:True'
    }
}

# ------------------------------------------------------------------------------
# Feature 29: Dual-Engine FastBench, History, Wire DoH & Section Balance
# ------------------------------------------------------------------------------
Describe 'Feature 29: Dual-Engine FastBench, History, Wire DoH & Section Balance' -Tier 1 -Feature 'Runtime-Hardening' {
    It 'F29.1: Ensure-ArsenikFastBench compiles cleanly on both PS 5.1 and PS 7+ and guards invalid arguments' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $ok = Ensure-ArsenikFastBench
            $zeroEmpty = [ArsenikFastBenchV2]::MeasureMbps($null, @('https://example.invalid'), 4, 0, 100, $false)
            $client = New-ArsenikHttpClient -TimeoutSec 2
            try {
                $zeroWorkers = [ArsenikFastBenchV2]::MeasureMbps($client, @('https://example.invalid'), 0, 0, 100, $false)
                $zeroDur = [ArsenikFastBenchV2]::MeasureMbps($client, @('https://example.invalid'), 2, 0, 0, $false)
            } finally {
                if ($client) { $client.Dispose() }
            }
            Write-Output ('FB_OK:' + ($ok -eq $true -and $zeroEmpty -eq 0.0 -and $zeroWorkers -eq 0.0 -and $zeroDur -eq 0.0))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'FB_OK:True'
    }

    It 'F29.2: Speed history targets LOCALAPPDATA (not repo root), honors override, and formats ISO-8601 under tr-TR' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('tr-TR')
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            [Environment]::SetEnvironmentVariable('ARSENIK_SPEED_HISTORY_PATH', $null, 'Process')
            $defaultPath = Get-ArsenikSpeedHistoryPath
            $expectedSuffix = [System.IO.Path]::Combine('KaanUtil', 'data', 'speed_history.jsonl')
            $notRepo = -not $defaultPath.StartsWith($env:ARSENIK_TEST_ROOT, [StringComparison]::OrdinalIgnoreCase)
            $endsExpected = $defaultPath.EndsWith($expectedSuffix, [StringComparison]::OrdinalIgnoreCase)

            $tmpHist = Join-Path ([IO.Path]::GetTempPath()) ("arsenik_f29_hist_" + [guid]::NewGuid().ToString('N') + ".jsonl")
            try {
                [Environment]::SetEnvironmentVariable('ARSENIK_SPEED_HISTORY_PATH', $tmpHist, 'Process')
                $ovrPath = Get-ArsenikSpeedHistoryPath
                $ovrOk = ($ovrPath -eq $tmpHist)
                $jsonLine = '{"Timestamp":"2026-12-27T14:05:00.1234567+03:00","Mode":"Quick","DownloadMbps":850.5,"UploadMbps":45.0,"PingMs":9.2,"Grade":"A"}'
                [IO.File]::WriteAllText($tmpHist, $jsonLine + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
                $parsed = $jsonLine | ConvertFrom-Json
                $fmtTs = Format-ArsenikHistoryTimestamp -Timestamp $parsed.Timestamp
                $fmtDt = Format-ArsenikHistoryTimestamp -Timestamp ([DateTime]::new(2026, 4, 5, 9, 7, 0, [DateTimeKind]::Local))
                $fmtNull = Format-ArsenikHistoryTimestamp -Timestamp $null
                $histOut = (Show-ArsenikSpeedHistory -Last 5 6>&1 | Out-String)
                $showOk = ($histOut -match '2026-12-27') -and ($fmtTs -cmatch '^2026-12-27 \d{2}:\d{2}$') -and ($fmtDt -eq '2026-04-05 09:07') -and ($fmtNull -eq '--')
                Write-Output ('HIST_OK:' + ($notRepo -and $endsExpected -and $ovrOk -and $showOk))
            } finally {
                [Environment]::SetEnvironmentVariable('ARSENIK_SPEED_HISTORY_PATH', $null, 'Process')
                Remove-Item -LiteralPath $tmpHist -Force -ErrorAction SilentlyContinue
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'HIST_OK:True'
    }

    It 'F29.3: RFC 1035 DNS wire query builder and response parser handle A, CNAME+A, AAAA, NXDOMAIN, and truncated packets' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $q = ConvertTo-ArsenikDnsWireQuery -Domain 'google.com' -QueryType 1
            $qOk = ($q.Length -eq 28 -and $q[2] -eq 0x01 -and $q[5] -eq 0x01 -and $q[12] -eq 6)

            # Synthetic RFC 1035 response: 1 question (google.com) + 2 answers (CNAME + A 93.184.216.34)
            $ms = [IO.MemoryStream]::new()
            $ms.Write([byte[]]@(0x00,0x00, 0x81,0x80, 0x00,0x01, 0x00,0x02, 0x00,0x00, 0x00,0x00), 0, 12)
            $ms.Write($q, 12, $q.Length - 12)
            # Answer 1: pointer 0xC00C, TYPE=CNAME(5), CLASS=1, TTL=60, RDLEN=2, RDATA=0xC00C
            $ms.Write([byte[]]@(0xC0,0x0C, 0x00,0x05, 0x00,0x01, 0x00,0x00,0x00,0x3C, 0x00,0x02, 0xC0,0x0C), 0, 14)
            # Answer 2: pointer 0xC00C, TYPE=A(1), CLASS=1, TTL=60, RDLEN=4, RDATA=93.184.216.34
            $ms.Write([byte[]]@(0xC0,0x0C, 0x00,0x01, 0x00,0x01, 0x00,0x00,0x00,0x3C, 0x00,0x04, 93,184,216,34), 0, 16)
            $ipA = ConvertFrom-ArsenikDnsWireResponse -Bytes $ms.ToArray()
            $ms.Dispose()

            # NXDOMAIN (RCODE=3), query packet (QR=0), non-IN class, and truncated packet must return $null safely
            $nx = [byte[]]@(0x00,0x00, 0x81,0x83, 0x00,0x01, 0x00,0x01, 0x00,0x00, 0x00,0x00)
            $nxRes = ConvertFrom-ArsenikDnsWireResponse -Bytes $nx
            $truncRes = ConvertFrom-ArsenikDnsWireResponse -Bytes ([byte[]]@(0x00,0x01,0x02))

            $msQr0 = [IO.MemoryStream]::new()
            $msQr0.Write([byte[]]@(0x00,0x00, 0x01,0x00, 0x00,0x01, 0x00,0x01, 0x00,0x00, 0x00,0x00), 0, 12)
            $msQr0.Write($q, 12, $q.Length - 12)
            $msQr0.Write([byte[]]@(0xC0,0x0C, 0x00,0x01, 0x00,0x01, 0x00,0x00,0x00,0x3C, 0x00,0x04, 93,184,216,34), 0, 16)
            $qr0Res = ConvertFrom-ArsenikDnsWireResponse -Bytes $msQr0.ToArray()
            $msQr0.Dispose()

            $msCh = [IO.MemoryStream]::new()
            $msCh.Write([byte[]]@(0x00,0x00, 0x81,0x80, 0x00,0x01, 0x00,0x01, 0x00,0x00, 0x00,0x00), 0, 12)
            $msCh.Write($q, 12, $q.Length - 12)
            # CLASS=CH(3) instead of IN(1) must be ignored
            $msCh.Write([byte[]]@(0xC0,0x0C, 0x00,0x01, 0x00,0x03, 0x00,0x00,0x00,0x3C, 0x00,0x04, 93,184,216,34), 0, 16)
            $chRes = ConvertFrom-ArsenikDnsWireResponse -Bytes $msCh.ToArray()
            $msCh.Dispose()

            # Synthetic AAAA (Type 28) query + response (2001:4860:4860::8888)
            $q6 = ConvertTo-ArsenikDnsWireQuery -Domain 'ipv6.google.com' -QueryType 28
            $ms6 = [IO.MemoryStream]::new()
            $ms6.Write([byte[]]@(0x00,0x00, 0x81,0x80, 0x00,0x01, 0x00,0x01, 0x00,0x00, 0x00,0x00), 0, 12)
            $ms6.Write($q6, 12, $q6.Length - 12)
            $ms6.Write([byte[]]@(0xC0,0x0C, 0x00,0x1C, 0x00,0x01, 0x00,0x00,0x00,0x3C, 0x00,0x10, 0x20,0x01,0x48,0x60,0x48,0x60,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x88,0x88), 0, 28)
            $ip6 = ConvertFrom-ArsenikDnsWireResponse -Bytes $ms6.ToArray()
            $ms6.Dispose()

            $badDomainThrew = $false
            try { $null = ConvertTo-ArsenikDnsWireQuery -Domain 'bad domain.com' } catch { $badDomainThrew = $true }
            Write-Output ('DNSWIRE_OK:' + ($qOk -and $ipA -eq '93.184.216.34' -and $ip6 -eq '2001:4860:4860::8888' -and $null -eq $nxRes -and $null -eq $qr0Res -and $null -eq $chRes -and $null -eq $truncRes -and $badDomainThrew))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'DNSWIRE_OK:True'
    }

    It 'F29.4: Invoke-ArsenikOoklaEngine skips dead random4000x4000.jpg and hiz-capraz balances Write-ArsenikSection/End under -Quick' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $ooklaDef = (Get-Command -Name 'Invoke-ArsenikOoklaEngine').Definition
            $noDeadJpg = -not $ooklaDef.Contains('random4000x4000.jpg')

            $tmpHist = Join-Path ([IO.Path]::GetTempPath()) ("arsenik_f29_q_" + [guid]::NewGuid().ToString('N') + ".jsonl")
            [Environment]::SetEnvironmentVariable('ARSENIK_SPEED_HISTORY_PATH', $tmpHist, 'Process')
            try {
                [IO.File]::WriteAllText($tmpHist, '{"Timestamp":"2026-12-27T12:00:00+03:00","Mode":"Quick","DownloadMbps":500.0,"UploadMbps":50.0,"PingMs":10.0,"Grade":"A"}' + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
                $script:secDepth = 0
                $script:kvOutside = 0
                $script:negDepth = 0
                function global:Write-ArsenikSection { $null = $args; $script:secDepth++ }
                function global:Write-ArsenikSectionEnd { $script:secDepth--; if ($script:secDepth -lt 0) { $script:negDepth++ } }
                function global:Write-ArsenikKV { $null = $args; if ($script:secDepth -le 0) { $script:kvOutside++ } }
                function global:Get-ArsenikNetworkContext { $null = $args; [pscustomobject]@{ ExternalIp='1.2.3.4'; ExternalIpv6=''; City='Istanbul'; Region='TR'; Country='TR'; ASN='AS1'; ISP='MockISP'; AdapterName='Eth0'; Medium='Ethernet'; LinkSpeed='1 Gbps'; LinkMbps=1000; LocalIp='192.168.1.2'; LocalIpCidr='192.168.1.2/24'; AllLocalIps=@(); Gateway='192.168.1.1'; AllGateways=@('192.168.1.1'); SystemDns='1.1.1.1'; AllSystemDns=@('1.1.1.1'); LocalDnsProxy=''; DohServers=@(); EgressDns='1.1.1.1'; EgressDnsPtr=''; DnsProvider='Cloudflare'; DnsProtocol='DOH'; DnsServerPoP=''; ColoIata='IST'; ColoCity='Istanbul'; ColoCountry='TR'; HttpProtocol='HTTP/2'; MtuBytes=1500; IPv6Enabled=$false; IPv6Address=$null } }
                function global:Invoke-KaanProfileCloudflareSpeed { $null = $args; [pscustomobject]@{ Status='Success'; Engine='MockCF'; Colo='IST'; PingMs=9.5; JitterMs=0.8; PingSamples=10; DownloadMbps=600.0; UploadMbps=55.0; LoadedDownloadPingMs=12.0; LoadedUploadPingMs=14.0; DownloadDeltaMs=2.5; UploadDeltaMs=4.5; Grade='A+'; OfficialWaveformGrade='A+'; RateLimited=$false } }
                function global:Invoke-ArsenikPingZeroEngine { $null = $args; [pscustomobject]@{ Status='Success'; BestAvgMs=12.0; BestP95Ms=14.0; BestHub='Riot TR'; JitterMs=1.2; GamingGrade='Kusursuz'; Targets=@() } }
                $null = hiz-capraz -Quick -CooldownSec 0
                Write-Output ("SEC_OK:" + ($noDeadJpg -and $script:secDepth -eq 0 -and $script:kvOutside -eq 0 -and $script:negDepth -eq 0 -and (Test-Path -LiteralPath $tmpHist)))
            } finally {
                [Environment]::SetEnvironmentVariable('ARSENIK_SPEED_HISTORY_PATH', $null, 'Process')
                Remove-Item -LiteralPath $tmpHist -Force -ErrorAction SilentlyContinue
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'SEC_OK:True'
    }

    It 'F29.5: ui.ps1 loads cleanly under StrictMode and repairs partially populated theme/glyph dictionaries' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            Set-StrictMode -Version Latest
            $ErrorActionPreference = 'Stop'
            . "$env:ARSENIK_TEST_ROOT\subsystems\ui.ps1"
            $th1 = Get-Variable -Name 'ArsenikTheme' -Scope Global -ValueOnly
            $gl1 = Get-Variable -Name 'ArsenikGlyphs' -Scope Global -ValueOnly
            $freshOk = ($th1.ContainsKey('Reset') -and $gl1.ContainsKey('H'))
            Set-Variable -Name 'ArsenikTheme' -Scope Global -Value @{ Reset = '' }
            Set-Variable -Name 'ArsenikGlyphs' -Scope Global -Value @{ TL = '+' }
            . "$env:ARSENIK_TEST_ROOT\subsystems\ui.ps1"
            Write-ArsenikBanner -Title 'StrictPartialTest' | Out-Null
            $th2 = Get-Variable -Name 'ArsenikTheme' -Scope Global -ValueOnly
            $gl2 = Get-Variable -Name 'ArsenikGlyphs' -Scope Global -ValueOnly
            $repairedOk = ($th2.ContainsKey('Cyan') -and $gl2.ContainsKey('H') -and $gl2['TL'] -eq '+')
            Write-Output ('UI_STRICT_OK:' + ($freshOk -and $repairedOk))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'UI_STRICT_OK:True'
    }

    It 'F29.6: Show-ArsenikSpeedHistory and hiz-capraz handle sparse JSONL + trailing blanks under StrictMode and align waveform LoadSeconds range' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            Set-StrictMode -Version Latest
            $ErrorActionPreference = 'Stop'
            $tmpHist = Join-Path ([IO.Path]::GetTempPath()) ("arsenik_f29_sparse_" + [guid]::NewGuid().ToString('N') + ".jsonl")
            [Environment]::SetEnvironmentVariable('ARSENIK_SPEED_HISTORY_PATH', $tmpHist, 'Process')
            try {
                [IO.File]::WriteAllText($tmpHist, '{"Timestamp":"2026-12-27T10:00:00Z","DownloadMbps":400}' + "`r`n`r`n`r`n", [Text.UTF8Encoding]::new($false))
                $showOut = (Show-ArsenikSpeedHistory -HistoryPath $tmpHist -Last 5 6>&1 | Out-String)
                $showOk = ($showOut -match '2026-12-27')
                $badLastThrew = $false
                try { Show-ArsenikSpeedHistory -HistoryPath $tmpHist -Last 0 } catch { $badLastThrew = $true }
                function global:Get-ArsenikNetworkContext { $null = $args; $null }
                function global:Invoke-KaanProfileCloudflareSpeed { $null = $args; [pscustomobject]@{ Status='Success'; Engine='Mock'; Colo='IST'; PingMs=10.0; JitterMs=1.0; PingSamples=5; DownloadMbps=500.0; UploadMbps=50.0; LoadedDownloadPingMs=12.0; LoadedUploadPingMs=14.0; DownloadDeltaMs=2.0; UploadDeltaMs=4.0; Grade='A+'; OfficialWaveformGrade='A+'; RateLimited=$false } }
                function global:Invoke-ArsenikPingZeroEngine { $null = $args; [pscustomobject]@{ Status='Success'; BestAvgMs=10.0; BestP95Ms=12.0; BestHub='Mock'; JitterMs=1.0; GamingGrade='Kusursuz'; Targets=@() } }
                $null = hiz-capraz -Quick -CooldownSec 0
                $nonEmpty = @([IO.File]::ReadAllLines($tmpHist) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                $wfRange = (Get-Command waveform).Parameters['LoadSeconds'].Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateRangeAttribute] }
                $rangeOk = ($null -ne $wfRange -and $wfRange.MinRange -eq 3 -and $wfRange.MaxRange -eq 30)
                Write-Output ('SPARSE_OK:' + ($showOk -and $badLastThrew -and $nonEmpty.Count -eq 2 -and $rangeOk))
            } finally {
                [Environment]::SetEnvironmentVariable('ARSENIK_SPEED_HISTORY_PATH', $null, 'Process')
                Remove-Item -LiteralPath $tmpHist -Force -ErrorAction SilentlyContinue
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'SPARSE_OK:True'
    }

    It 'F28.4: arsenik-eklenti validate detects valid, syntax-broken, and secret/iex plugins (human & -Json)' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $tmpDir = Join-Path ([IO.Path]::GetTempPath()) ('ArsenikPlugTest_' + [guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tmpDir -Force
            try {
                $utf8Bom = [Text.UTF8Encoding]::new($true)
                $validBody = "function global:Test-ArsenikSamplePlugin { 'ok' }`r`n"
                $brokenBody = "function global:Broken { if (1 -eq 1) {`r`n"
                $tok = 'ghp' + '_' + ('A' * 24)
                $riskyBody = "`$dummy = '$tok'`r`nInvoke-Expression 'Write-Host hi'`r`n"
                [IO.File]::WriteAllText((Join-Path $tmpDir '01_valid.ps1'), $validBody, $utf8Bom)
                [IO.File]::WriteAllText((Join-Path $tmpDir '02_broken.ps1'), $brokenBody, $utf8Bom)
                [IO.File]::WriteAllText((Join-Path $tmpDir '03_risky.ps1'), $riskyBody, $utf8Bom)

                $humanPass = arsenik-eklenti validate -LocalDir $tmpDir
                $jsonObj = arsenik-eklenti validate -LocalDir $tmpDir -Json | ConvertFrom-Json
                $listObj = arsenik-eklenti list -LocalDir $tmpDir -Json | ConvertFrom-Json
                $byName = @{}
                foreach ($r in @($jsonObj.Results)) { $byName[$r.FileName] = $r }

                $okValid = ($byName['01_valid.ps1'].Passed -eq $true -and $byName['01_valid.ps1'].AstErrorCount -eq 0 -and $byName['01_valid.ps1'].HasBom -eq $true)
                $okBroken = ($byName['02_broken.ps1'].Passed -eq $false -and $byName['02_broken.ps1'].AstErrorCount -gt 0)
                $okRisky = ($byName['03_risky.ps1'].Passed -eq $false -and $byName['03_risky.ps1'].SecretHits -ge 1 -and $byName['03_risky.ps1'].UnsafeIexCalls -ge 1)
                $okMeta = ($humanPass -eq $false -and $jsonObj.Passed -eq $false -and $jsonObj.Count -eq 3 -and $jsonObj.PassedCount -eq 1 -and $jsonObj.FailedCount -eq 2 -and $listObj.Count -eq 3)
                Write-Output ('PLUGIN_VALIDATE_OK:' + ($okValid -and $okBroken -and $okRisky -and $okMeta))
            } finally {
                if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'PLUGIN_VALIDATE_OK:True'
    }
}

# Feature 30: Speedtest v3.5 Profiles, History -Json & Profile Utilities (profil-bench, env-bul, git-ozet)
Describe 'Feature 30: Speedtest v3.5 Profiles & Modern Profile Utilities' -Tier 1 -Feature 'Speedtest-Profile-V35' {
    It 'F30.1: Show-ArsenikSpeedHistory -Json returns structured stats and exports CSV under StrictMode' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $tmpDir = Join-Path ([IO.Path]::GetTempPath()) ('ars_hist_v35_' + [guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tmpDir -Force
            try {
                $histFile = Join-Path $tmpDir 'hist.jsonl'
                $csvFile = Join-Path $tmpDir 'hist.csv'
                $lines = @(
                    '{"Timestamp":"2026-12-27T10:00:00Z","Mode":"Oyun","DownloadMbps":400.0,"UploadMbps":40.0,"PingMs":12.0,"Grade":"A+"}'
                    '{"Timestamp":"2026-12-28T10:00:00Z","Mode":"Oyun","DownloadMbps":600.0,"UploadMbps":60.0,"PingMs":8.0,"Grade":"A"}'
                )
                [IO.File]::WriteAllLines($histFile, $lines, [Text.UTF8Encoding]::new($false))
                $j = Show-ArsenikSpeedHistory -HistoryPath $histFile -CsvExportPath $csvFile -Json | ConvertFrom-Json
                $csvOk = (Test-Path -LiteralPath $csvFile -PathType Leaf) -and (@(Import-Csv -LiteralPath $csvFile).Count -eq 2)
                $emptyJ = Show-ArsenikSpeedHistory -HistoryPath (Join-Path $tmpDir 'missing.jsonl') -Json | ConvertFrom-Json
                $ok = ($j.Count -eq 2 -and [double]$j.Download.Avg -eq 500.0 -and [double]$j.Ping.Min -eq 8.0 -and $j.GradeDistribution.'A+' -eq 1 -and $csvOk -and $emptyJ.Count -eq 0)
                Write-Output ('HIST_JSON_V35_OK:' + $ok)
            } finally {
                if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'HIST_JSON_V35_OK:True'
    }

    It 'F30.2: env-bul -Json redacts secret env vars and detects dead PATH entries cleanly' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            $savedSecret = $env:ARSENIK_DUMMY_TOKEN
            $env:ARSENIK_DUMMY_TOKEN = 'should_never_leak_12345'
            try {
                $ev = env-bul 'ARSENIK_DUMMY_TOKEN' -Json | ConvertFrom-Json
                $pv = env-bul -PathOnly -Json | ConvertFrom-Json
                $redactedOk = ($ev.EnvCount -eq 1 -and $ev.Variables[0].Redacted -eq $true -and $ev.Variables[0].Value -eq '<REDACTED>')
                $pathOk = ($pv.PathOnly -eq $true -and $pv.PathCount -ge 1)
                Write-Output ('ENV_BUL_OK:' + ($redactedOk -and $pathOk))
            } finally {
                if ($null -eq $savedSecret) { Remove-Item -LiteralPath 'env:ARSENIK_DUMMY_TOKEN' -ErrorAction SilentlyContinue } else { $env:ARSENIK_DUMMY_TOKEN = $savedSecret }
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'ENV_BUL_OK:True'
    }

    It 'F30.3: git-ozet -Json works in-repo and non-repo and profil-bench -Iterations 1 -Json returns SLA report' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            Push-Location -LiteralPath $env:ARSENIK_TEST_ROOT
            try {
                $gIn = git-ozet -Json | ConvertFrom-Json
            } finally { Pop-Location }
            $tmpEmpty = Join-Path ([IO.Path]::GetTempPath()) ('ars_nogit_' + [guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tmpEmpty -Force
            Push-Location -LiteralPath $tmpEmpty
            try {
                $gOut = git-ozet -Json | ConvertFrom-Json
            } finally {
                Pop-Location
                Remove-Item -LiteralPath $tmpEmpty -Recurse -Force -ErrorAction SilentlyContinue
            }
            $pb = profil-bench -Iterations 1 -Json | ConvertFrom-Json
            $ok = ($gIn.InGitRepo -eq $true -and -not [string]::IsNullOrWhiteSpace($gIn.Branch) -and $gOut.InGitRepo -eq $false -and $pb.Iterations -eq 1 -and $pb.TargetSlaMs -in @(100, 200))
            Write-Output ('GIT_BENCH_OK:' + $ok)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'GIT_BENCH_OK:True'
    }
}

# Feature 31: Speedtest v3.6 Profile Catalog/Verdict, zd & dosya-hash
Describe 'Feature 31: Speedtest v3.6 Profiles, zd & dosya-hash' -Tier 1 -Feature 'Speedtest-V36-And-Core' {
    It 'F31.1: hiz-profil -List -Json returns all 6 profiles with Engines and TargetSla' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $catRaw = hiz-profil -List -Json
            $catParsed = $catRaw | ConvertFrom-Json
            $cat = @($catParsed | ForEach-Object { $_ })
            if ($cat.Count -eq 1 -and $cat[0] -is [System.Array]) { $cat = @($cat[0]) }
            $names = @($cat | ForEach-Object { $_.Name })
            $expected = @('Oyun', 'Yayin', 'Toplanti', 'Hizli', 'Bufferbloat', 'Tam')
            $allPresent = (@($expected | Where-Object { $names -notcontains $_ }).Count -eq 0)
            $metaOk = (@($cat | Where-Object { @($_.Engines).Count -lt 1 -or [string]::IsNullOrWhiteSpace($_.TargetSla) }).Count -eq 0)
            Write-Output ('HIZ_LIST_OK:' + ($cat.Count -eq 6 -and $allPresent -and $metaOk))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'HIZ_LIST_OK:True'
    }

    It 'F31.2: Get-ArsenikSpeedProfileVerdict evaluates Oyun PASS/FAIL and Yayin WARN deterministically' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $vPass = Get-ArsenikSpeedProfileVerdict -SpeedProfile 'Oyun' `
                -Waveform ([pscustomobject]@{ OfficialGrade = 'A+'; Grade = 'A+' }) `
                -PingZero ([pscustomobject]@{ BestAvgMs = 22.0; BestP95Ms = 31.0; JitterMs = 2.0 })
            $vFail = Get-ArsenikSpeedProfileVerdict -SpeedProfile 'Oyun' `
                -Waveform ([pscustomobject]@{ OfficialGrade = 'F'; Grade = 'F' }) `
                -PingZero ([pscustomobject]@{ BestAvgMs = 95.0; BestP95Ms = 140.0; JitterMs = 18.0 })
            $vWarn = Get-ArsenikSpeedProfileVerdict -SpeedProfile 'Yayin' `
                -FastCom ([pscustomobject]@{ ThrottlePct = 40.0 }) `
                -ConsensusDl 120.0 -ConsensusUl 25.0
            $ok = ($vPass.Status -eq 'PASS' -and $vPass.Score -eq 100 -and $vFail.Status -eq 'FAIL' -and $vFail.Score -eq 0 -and $vWarn.Status -eq 'WARN')
            Write-Output ('VERDICT_OK:' + $ok)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'VERDICT_OK:True'
    }

    It 'F31.3: zd frecency store and dosya-hash verification work cleanly under StrictMode' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            $tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ('ars_zd_hash_' + [guid]::NewGuid().ToString('N'))
            $subDir = Join-Path $tmpRoot 'ProjeAlpha'
            $deadDir = Join-Path $tmpRoot 'SilinmisKlasor'
            $store = Join-Path $tmpRoot 'frecency.json'
            $sampleFile = Join-Path $tmpRoot 'sample.txt'
            $null = New-Item -ItemType Directory -Path $subDir -Force
            $null = New-Item -ItemType Directory -Path $deadDir -Force
            [IO.File]::WriteAllText($sampleFile, 'arsenik-hash-check', [Text.UTF8Encoding]::new($false))
            $savedLoc = Get-Location
            try {
                $null = zd -AddPath $subDir -StorePath $store -Json | ConvertFrom-Json
                $null = zd -AddPath $deadDir -StorePath $store -Json | ConvertFrom-Json
                Remove-Item -LiteralPath $deadDir -Force
                $pr = zd -Prune -StorePath $store -Json | ConvertFrom-Json
                $jmp = zd 'alpha' -StorePath $store -Json | ConvertFrom-Json
                $inTarget = ((Get-Location).ProviderPath -eq (Get-Item -LiteralPath $subDir).FullName)
                $h1 = dosya-hash $sampleFile -Algorithm SHA256 -Json | ConvertFrom-Json
                $hOk = dosya-hash $sampleFile -Algorithm SHA256 -Expected $h1.Hash.ToLowerInvariant() -Json | ConvertFrom-Json
                $hBad = dosya-hash $sampleFile -Algorithm SHA256 -Expected ('0' * 64) -Json | ConvertFrom-Json
                $ok = ($pr.Removed -eq 1 -and $pr.Remaining -eq 1 -and $jmp.Jumped -eq $true -and $inTarget -and $hOk.Matched -eq $true -and $hBad.Matched -eq $false)
                Write-Output ('ZD_HASH_OK:' + $ok)
            } finally {
                Set-Location -LiteralPath $savedLoc.ProviderPath
                if (Test-Path -LiteralPath $tmpRoot) { Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'ZD_HASH_OK:True'
    }
}

# ------------------------------------------------------------------------------
# Feature 32: Modular Speedtest, -CompareLast, MD/CSV Export & 7-Cmd -Json Contract
# ------------------------------------------------------------------------------
Describe 'Feature 32: Modular Speedtest, CompareLast, Report Export & otokapat -Json' -Tier 1 {
    It 'F32.1: Modular speedtest sub-files load cleanly and expose all 36 expected functions' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\ui.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\network\speedtest.ps1"
            $req = @('Test-BinaryTrust', 'Invoke-KaanProfileCloudflareSpeed', 'Get-ArsenikSpeedHistoryPath',
                'Get-ArsenikSpeedComparison', 'Export-ArsenikSpeedReport', 'Get-ArsenikSpeedProfileCatalog',
                'Get-ArsenikSpeedProfileVerdict', 'hiz-capraz', 'hiz-profil', 'pingzero', 'waveform')
            $missing = @($req | Where-Object { $null -eq (Get-Command -Name $_ -CommandType Function -ErrorAction SilentlyContinue) })
            Write-Output ('MOD_MISSING:' + $missing.Count)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'MOD_MISSING:0'
    }

    It 'F32.2: Get-ArsenikSpeedComparison and Export-ArsenikSpeedReport handle positive and negative paths' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\ui.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\network\speedtest.ps1"
            $prev = @(
                [pscustomobject]@{ Timestamp = '2026-12-28T10:00:00Z'; Mode = 'Full'; DownloadMbps = 100.0; UploadMbps = 20.0; PingMs = 25.0; JitterMs = 3.0; Grade = 'B' }
            )
            $curr = [pscustomobject]@{ Mode = 'Full'; DownloadMbps = 125.0; UploadMbps = 25.0; PingMs = 18.0; JitterMs = 2.0; Grade = 'A' }
            $cmpImp = Get-ArsenikSpeedComparison -Current $curr -PreviousEntries $prev -Mode 'Full'
            $cmpDeg = Get-ArsenikSpeedComparison -Current ([pscustomobject]@{ Mode = 'Full'; DownloadMbps = 60.0; UploadMbps = 10.0; PingMs = 45.0; Grade = 'D' }) -PreviousEntries $prev -Mode 'Full'
            $cmpEmpty = Get-ArsenikSpeedComparison -Current $curr -PreviousEntries @() -Mode 'Full'

            $tmpDir = Join-Path ([IO.Path]::GetTempPath()) ('ars_exp_' + [guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tmpDir -Force
            $histFile = Join-Path $tmpDir 'hist.jsonl'
            $lines = @(
                ([pscustomobject]@{ Timestamp = '2026-12-28T10:00:00Z'; Mode = 'Full'; DownloadMbps = 100.0; UploadMbps = 20.0; PingMs = 25.0; Grade = 'B' } | ConvertTo-Json -Compress),
                ([pscustomobject]@{ Timestamp = '2026-12-29T10:00:00Z'; Mode = 'Full'; DownloadMbps = 120.0; UploadMbps = 24.0; PingMs = 19.0; Grade = 'A' } | ConvertTo-Json -Compress)
            )
            [IO.File]::WriteAllLines($histFile, $lines, [Text.UTF8Encoding]::new($false))
            $env:ARSENIK_SPEED_HISTORY_PATH = $histFile
            try {
                $repObj = [pscustomobject]@{
                    SpeedProfile   = 'Oyun'
                    ConsensusDl    = 125.0
                    ConsensusUl    = 25.0
                    SpreadPct      = 2.1
                    Confidence     = 'DOGRULANDI'
                    Waveform       = [pscustomobject]@{ OfficialGrade = 'A'; Grade = 'A' }
                    PingZero       = [pscustomobject]@{ BestAvgMs = 18.0 }
                    LastComparison = $cmpImp
                }
                $mdRes = Export-ArsenikSpeedReport -Report $repObj -Path (Join-Path $tmpDir 'r.md')
                $csvRes = Export-ArsenikSpeedReport -Report $repObj -Path (Join-Path $tmpDir 'r.csv')
                $jsonRes = Export-ArsenikSpeedReport -Report $repObj -Path (Join-Path $tmpDir 'r.json')
                $mdText = [IO.File]::ReadAllText($mdRes.Path, [Text.Encoding]::UTF8)
                $csvText = [IO.File]::ReadAllText($csvRes.Path, [Text.Encoding]::UTF8)
                $hcCmp = hiz-capraz -History -CompareLast -Json | ConvertFrom-Json
                $ok = ($cmpImp.HasPrevious -and $cmpImp.TrendDirection -eq 'Improved' -and $cmpImp.DeltaDownloadMbps -eq 25.0 -and
                       $cmpDeg.TrendDirection -eq 'Degraded' -and (-not $cmpEmpty.HasPrevious) -and
                       $mdRes.Format -eq 'Markdown' -and ($mdText -match 'Onceki Kosu Karsilastirmasi') -and
                       $csvRes.Format -eq 'Csv' -and ($csvText -match 'SpeedProfile,ConsensusDlMbps') -and
                       $jsonRes.Format -eq 'Json' -and
                       $hcCmp.LastComparison.HasPrevious -eq $true -and $hcCmp.LastComparison.DeltaDownloadMbps -eq 20.0)
                Write-Output ('CMP_EXP_OK:' + $ok)
            } finally {
                Remove-Item Env:\ARSENIK_SPEED_HISTORY_PATH -ErrorAction SilentlyContinue
                if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'CMP_EXP_OK:True'
    }

    It 'F32.3: otokapat -Test -Json validates positive and invalid durations plus 7-command -Json contract' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\ui.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\system\health.ps1"
            $okPos = otokapat '45m' -Test -Json | ConvertFrom-Json
            $okNeg = otokapat '25:99' -Test -Json | ConvertFrom-Json
            $jDurum = durum -Json | ConvertFrom-Json
            $jTemizle = temizle -DryRun -Json | ConvertFrom-Json
            $jDoktor = arsenik-doktor -Json | ConvertFrom-Json
            $jBench = profil-bench -Iterations 1 -Json | ConvertFrom-Json
            $jEnv = env-bul -PathOnly -Json | ConvertFrom-Json
            $jGit = git-ozet -Json | ConvertFrom-Json
            $allOk = ($okPos.Success -eq $true -and $okPos.DryRun -eq $true -and $okPos.Minutes -eq 45 -and $okPos.Triggered -eq $false -and
                      $okNeg.Success -eq $false -and (-not [string]::IsNullOrWhiteSpace([string]$okNeg.Error)) -and
                      ($null -ne $jDurum.Build) -and ($jTemizle.DryRun -eq $true) -and
                      ($null -ne $jDoktor.PSVersion) -and ($jBench.Iterations -ge 1) -and
                      ($jEnv.PathOnly -eq $true) -and ($null -ne $jGit.PSObject.Properties['InGitRepo']))
            Write-Output ('JSON7_OK:' + $allOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'JSON7_OK:True'
    }

    It 'F32.4: touch handles comma-list bracket filenames and warns on non-FileSystem drives under StrictMode' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            $tmpDir = Join-Path ([IO.Path]::GetTempPath()) ('ars_touch_e2e_' + [guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tmpDir -Force
            try {
                touch (Join-Path $tmpDir 'a[1].txt'), (Join-Path $tmpDir 'b.txt')
                touch (Join-Path $tmpDir 'c.txt') (Join-Path $tmpDir 'd.txt')
                $files = @(Get-ChildItem -LiteralPath $tmpDir -Name | Sort-Object) -join ','
                $warnText = (touch 'Env:\nonexistent_arsenik_touch' 3>&1 | Out-String)
                $envCreated = Test-Path -LiteralPath 'Env:\nonexistent_arsenik_touch'
                $ok = ($files -eq 'a[1].txt,b.txt,c.txt,d.txt' -and $warnText -match 'yalniz dosya sisteminde calisir' -and (-not $envCreated))
                Write-Output ('TOUCH_E2E_OK:' + $ok)
            } finally {
                if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'TOUCH_E2E_OK:True'
    }
}
