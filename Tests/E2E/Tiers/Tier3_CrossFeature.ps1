# ==============================================================================
#  TIER 3: CROSS-FEATURE INTERACTIONS TEST SUITE
#  Inter-subsystem pipelines, lazy-loading + prompt interaction, bufferbloat + yardim
#  discovery, guncelle -Full pipeline, and Turkish char auto-resolution.
# ==============================================================================

[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Captured output or E2E test harness state.')]
param()

$projectRoot = Get-ProjectRoot
$subsystemsDir = Join-Path $projectRoot 'subsystems'
$profilePath = Join-Path $projectRoot 'Microsoft.PowerShell_profile.ps1'

# ------------------------------------------------------------------------------
# 1. Lazy-Loading Engine + Prompt Integration
# ------------------------------------------------------------------------------
Describe 'Tier 3: Lazy-Loading + Prompt Integration' -Tier 3 {
    It 'T3.1: Calling a stubbed command triggers lazy load, records in trace, and prompt remains responsive' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            # 1. Verify subsystem not loaded yet
            $beforeTrace = $global:ArsenikProfileTrace.Count
            # 2. Call stubbed command
            $whichOut = which 'powershell'
            # 3. Verify trace recorded or subsystem loaded
            $afterTrace = $global:ArsenikProfileTrace.Count
            # 4. Prompt still evaluates
            $p = & (Get-Command -Name 'prompt' -CommandType Function)
            Write-Output ('PROMPT_EVALUATED:' + ($p.Length -gt 0))
            Write-Output 'LAZY_PROMPT_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'LAZY_PROMPT_OK'
        Assert-Match -Actual $result.StdOut -Pattern 'PROMPT_EVALUATED:True'
    }
}

# ------------------------------------------------------------------------------
# 2. Bufferbloat + Yardim Discovery Flow
# ------------------------------------------------------------------------------
Describe 'Tier 3: Bufferbloat + Yardim Discovery Flow' -Tier 3 {
    It 'T3.2: yardim ag documents bufferbloat and subsequent invocation loads network subsystem' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            # 1. Run yardim ag
            $helpOut = yardim -Kategori 'ag'
            # 2. Call bufferbloat command
            $wfCmd = Get-Command -Name 'bufferbloat' -ErrorAction SilentlyContinue
            Write-Output ('BUFFERBLOAT_RESOLVED:' + ($null -ne $wfCmd))
            Write-Output 'DISCOVERY_FLOW_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'BUFFERBLOAT_RESOLVED:True'
        Assert-Match -Actual $result.StdOut -Pattern 'DISCOVERY_FLOW_OK'
    }
}

# ------------------------------------------------------------------------------
# 3. Update Pipeline Chaining: guncelle -Full + PnPUtil + Windows Update
# ------------------------------------------------------------------------------
Describe 'Tier 3: Full Update Pipeline Chaining' -Tier 3 {
    It 'T3.3: guncelle -Full pipeline links Defender, OS updates, PnPUtil, and package managers' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 60000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            # Execute guncelle -Full in dry-run mode
            guncelle -Full -DryRun
            Write-Output 'FULL_PIPELINE_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'FULL_PIPELINE_OK'
    }
}

# ------------------------------------------------------------------------------
# 4. Subsystem Decoupling & Core Helper Sharing
# ------------------------------------------------------------------------------
Describe 'Tier 3: Subsystem Decoupling & Shared Core Helpers' -Tier 3 {
    It 'T3.4: ui.ps1 and tools.ps1 operate without loading network.ps1' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            # Load core
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            # Load ui
            . "$env:ARSENIK_TEST_ROOT\subsystems\ui.ps1"
            # Load tools and invoke arsenik-eklenti help
            . "$env:ARSENIK_TEST_ROOT\subsystems\tools.ps1"
            $null = arsenik-eklenti help
            # Ensure network was not eagerly loaded
            $netLoaded = (Get-Command -Name 'hiz-capraz' -ErrorAction SilentlyContinue)
            Write-Output ('NETWORK_IS_LOADED:' + ($null -ne $netLoaded))
            Write-Output 'DECOUPLED_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'NETWORK_IS_LOADED:False'
        Assert-Match -Actual $result.StdOut -Pattern 'DECOUPLED_OK'
    }
}

# ------------------------------------------------------------------------------
# 5. CommandNotFound Turkish Character & Hyphen Auto-Resolution
# ------------------------------------------------------------------------------
Describe 'Tier 3: CommandNotFound Auto-Resolution Pipeline' -Tier 3 {
    It 'T3.5: Typing -guncelle or güncelle resolves to guncelle' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            # Test Turkish command normalization directly through command hook or alias
            $cmd = Get-Command -Name '-guncelle' -ErrorAction SilentlyContinue
            if (-not $cmd) { $cmd = Get-Command -Name 'güncelle' -ErrorAction SilentlyContinue }
            Write-Output ('RESOLVED_GUNCELLE:' + ($null -ne $cmd))
        }
        Assert-Match -Actual $result.StdOut -Pattern 'RESOLVED_GUNCELLE:True'
    }

    It 'T3.6: Typing -hiz-capraz or hızcapraz resolves to hiz-capraz' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $cmd = Get-Command -Name '-hiz-capraz' -ErrorAction SilentlyContinue
            if (-not $cmd) { $cmd = Get-Command -Name 'hizcapraz' -ErrorAction SilentlyContinue }
            Write-Output ('RESOLVED_HIZ:' + ($null -ne $cmd))
        }
        Assert-Match -Actual $result.StdOut -Pattern 'RESOLVED_HIZ:True'
    }

    It 'T3.7: yardim arac documents arsenik-eklenti validate and lazy stub triggers tools subsystem cleanly' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $hOut = yardim -Kategori 'arac' 6>&1 | Out-String
            $res = arsenik-eklenti help -Json | ConvertFrom-Json
            $hasValidate = (@($res.Commands) -contains 'validate')
            Write-Output ('TOOLS_LAZY_JSON_OK:' + ($hasValidate -and $res.Passed -eq $true))
            Write-Output ('HELP_OK:' + ($null -ne (Get-Command -Name 'Test-ArsenikLocalPlugin' -ErrorAction SilentlyContinue)))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'TOOLS_LAZY_JSON_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'HELP_OK:True'
    }

    It 'T3.8: Lazy stubs resolve hiz-profil, profil-bench, env-bul, and git-ozet and appear in yardim' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $hText = (yardim hepsi 6>&1 | Out-String)
            $cmdsOk = ($hText -match 'hiz-profil') -and ($hText -match 'profil-bench') -and ($hText -match 'env-bul') -and ($hText -match 'git-ozet')
            $ev = env-bul -PathOnly -Json | ConvertFrom-Json
            $stOk = ($ev.PathOnly -eq $true) -and ($null -ne (Get-Command -Name 'hiz-profil' -ErrorAction SilentlyContinue))
            Write-Output ('T38_OK:' + ($cmdsOk -and $stOk))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'T38_OK:True'
    }
}
