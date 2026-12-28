# ==============================================================================
#  TIER 4: REAL-WORLD SCENARIOS TEST SUITE
#  End-to-end user workflows, clean login simulation, interactive subsystem execution,
#  driver auditing, and session self-recovery.
# ==============================================================================

[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Captured output or E2E test harness state.')]
param()

$projectRoot = Get-ProjectRoot
$subsystemsDir = Join-Path $projectRoot 'subsystems'
$profilePath = Join-Path $projectRoot 'Microsoft.PowerShell_profile.ps1'

# ------------------------------------------------------------------------------
# 1. Fresh Interactive Login Boot
# ------------------------------------------------------------------------------
Describe 'Tier 4: Fresh Interactive Login Boot Simulation' -Tier 4 {
    It 'T4.1: Clean terminal boot loads profile with 0 errors and initializes prompt' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $errCount = $error.Count
            $p = & (Get-Command -Name 'prompt' -CommandType Function)
            Write-Output ('BOOT_ERRORS:' + $errCount)
            Write-Output ('BOOT_PROMPT_LEN:' + $p.Length)
            Write-Output 'BOOT_SUCCESSFUL'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'BOOT_ERRORS:0'
        Assert-Match -Actual $result.StdOut -Pattern 'BOOT_SUCCESSFUL'
    }
}

# ------------------------------------------------------------------------------
# 2. Interactive Discovery & System Inspection Walkthrough
# ------------------------------------------------------------------------------
Describe 'Tier 4: Interactive Discovery Walkthrough' -Tier 4 {
    It 'T4.2: User invokes yardim, inspects sistem, and runs durum and uptime' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            # 1. User views help
            yardim -Kategori 'sistem'
            # 2. User checks system status
            durum
            # 3. User checks uptime (via function lookup to avoid pwsh PSAvoidUsingCmdletAliases warning vs Get-Uptime)
            & (Get-Command -Name 'uptime' -CommandType Function)
            Write-Output 'DISCOVERY_WALKTHROUGH_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'DISCOVERY_WALKTHROUGH_OK'
    }
}

# ------------------------------------------------------------------------------
# 3. Network Diagnostic Quick Audit
# ------------------------------------------------------------------------------
Describe 'Tier 4: Network Diagnostic Quick Audit' -Tier 4 {
    It 'T4.3: User runs fast network check and pingzero without hanging or crashing' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            # Run quick ping to gateway or DNS
            try {
                pingzero -Count 1
                Write-Output 'NETWORK_AUDIT_OK'
            } catch {
                Write-Output ('NETWORK_AUDIT_ERROR:' + $_.Exception.Message)
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'NETWORK_AUDIT_OK'
    }
}

# ------------------------------------------------------------------------------
# 4. Hardware Driver Audit
# ------------------------------------------------------------------------------
Describe 'Tier 4: Hardware Driver Problem Audit' -Tier 4 {
    It 'T4.4: User inspects driver problem devices via driverguncelle -ProblemOnly' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            driverguncelle -ProblemOnly
            Write-Output 'DRIVER_AUDIT_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'DRIVER_AUDIT_OK'
    }
}

# ------------------------------------------------------------------------------
# 5. Profile Self-Reload in Dirty Environment
# ------------------------------------------------------------------------------
Describe 'Tier 4: Session Self-Recovery via reload-profile' -Tier 4 {
    It 'T4.5: User reloads profile cleanly via reload-profile after changing session variables' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            # Simulate dirty session
            $global:SomeRandomSessionVar = 'dirty'
            # Trigger reload
            reload-profile
            Write-Output 'RELOAD_PROFILE_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'RELOAD_PROFILE_OK'
    }
}
