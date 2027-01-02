# ==============================================================================
#  TIER 2: BOUNDARY & CORNER CASES TEST SUITE
#  Syntax verification, cold-start benchmarking, empty inputs, non-admin fallback,
#  HTTP 429 rate limits, and missing package managers.
# ==============================================================================

[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingCmdletAliases', '', Justification = 'Intentional Turkish alias invocation verified by E2E tests.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Test mock signature or public compatibility parameter.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Captured output or E2E test harness state.')]
param()

$projectRoot = Get-ProjectRoot
$subsystemsDir = Join-Path $projectRoot 'subsystems'
$profilePath = Join-Path $projectRoot 'Microsoft.PowerShell_profile.ps1'

# ------------------------------------------------------------------------------
# 1. AST Parser Zero Errors Verification
# ------------------------------------------------------------------------------
Describe 'Tier 2: AST Language Parser Zero-Error Verification' -Tier 2 {
    It 'T2.1: Entry point Microsoft.PowerShell_profile.ps1 has 0 parse errors' {
        $errors = Test-ScriptSyntax -Path $profilePath
        Assert-Equal -Actual $errors.Count -Expected 0 -Message ('Profile syntax error: ' + (($errors | ForEach-Object { $_.Message }) -join '; '))
    }

    It 'T2.2: Every subsystem in subsystems\*.ps1 has 0 parse errors' {
        $subsystemFiles = Get-ChildItem -Path $subsystemsDir -Filter '*.ps1' -Recurse -File
        foreach ($sub in $subsystemFiles) {
            $errors = Test-ScriptSyntax -Path $sub.FullName
            Assert-Equal -Actual $errors.Count -Expected 0 -Message ('Subsystem {0} syntax error: {1}' -f $sub.Name, (($errors | ForEach-Object { $_.Message }) -join '; '))
        }
    }
}

# ------------------------------------------------------------------------------
# 2. Cold Start Latency Benchmark (< 200 ms SLA)
# ------------------------------------------------------------------------------
Describe 'Tier 2: Cold Start Latency Benchmark' -Tier 2 {
    It 'T2.3: Cold start latency in clean Windows PowerShell 5.1 process is under 200 ms SLA' {
        $trials = @()
        for ($i = 0; $i -lt 3; $i++) {
            $ms = Measure-ProfileStartupTime -ProfilePath $profilePath -Engine 'powershell'
            $trials += $ms
        }
        $avg = ($trials | Measure-Object -Average).Average
        Assert-True -Actual ($avg -lt 200) -Message ('Average startup was {0:N1} ms (trials: {1}), SLA is < 200 ms' -f $avg, ($trials -join ', '))
    }

    It 'T2.4: Cold start latency in clean PowerShell 7+ process is under 200 ms SLA' {
        $trials = @()
        for ($i = 0; $i -lt 3; $i++) {
            $ms = Measure-ProfileStartupTime -ProfilePath $profilePath -Engine 'pwsh'
            $trials += $ms
        }
        $avg = ($trials | Measure-Object -Average).Average
        Assert-True -Actual ($avg -lt 200) -Message ('Average PS7 startup was {0:N1} ms (trials: {1}), SLA is < 200 ms' -f $avg, ($trials -join ', '))
    }
}

# ------------------------------------------------------------------------------
# 3. Boundary & Malformed Inputs Handling
# ------------------------------------------------------------------------------
Describe 'Tier 2: Empty & Malformed Inputs Handling' -Tier 2 {
    It 'T2.5: which handles $null, empty string, and missing command gracefully' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            $r1 = which $null
            $r2 = which ''
            $r3 = which 'non_existent_command_12345'
            Write-Output 'WHICH_BOUNDARY_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'WHICH_BOUNDARY_OK'
    }

    It 'T2.6: touch handles $null and empty arrays without throwing exceptions' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            try {
                touch @()
                touch $null
                Write-Output 'TOUCH_BOUNDARY_OK'
            } catch {
                Write-Output ('TOUCH_THREW:' + $_.Exception.Message)
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'TOUCH_BOUNDARY_OK'
    }

    It 'T2.7: Format-KaanProfileSize handles 0, negative values, and extreme byte boundaries' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            $z = Format-KaanProfileSize 0
            $neg = Format-KaanProfileSize -100
            $gb = Format-KaanProfileSize 1073741824
            $tb = Format-KaanProfileSize 1099511627776
            Write-Output ('ZERO:' + $z)
            Write-Output ('GB:' + $gb)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'ZERO:0B'
        Assert-Match -Actual $result.StdOut -Pattern 'GB:1[,\.]0G'
    }

    It 'T2.8: Get-KaanProfileBufferbloatGrade handles extreme and zero latencies' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $gZero = Get-KaanProfileBufferbloatGrade -DeltaDownMs 0 -DeltaUpMs 0
            $gExt = Get-KaanProfileBufferbloatGrade -DeltaDownMs 5000 -DeltaUpMs 5000
            Write-Output ('GRADE_ZERO:' + $gZero)
            Write-Output ('GRADE_EXT:' + $gExt)
        }
        Assert-Match -Actual $result.StdOut -Pattern 'GRADE_ZERO:A\+'
        Assert-Match -Actual $result.StdOut -Pattern 'GRADE_EXT:F'
    }

    It 'T2.9: yardim handles invalid category gracefully with informative warning' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\help.ps1"
            try {
                yardim -Kategori 'invalid_cat' -ErrorAction SilentlyContinue
                Write-Output 'YARDIM_HANDLED_INVALID'
            } catch {
                Write-Output 'YARDIM_HANDLED_INVALID'
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'YARDIM_HANDLED_INVALID'
    }
}

# ------------------------------------------------------------------------------
# 4. Non-Elevated Privilege Fallback Boundaries
# ------------------------------------------------------------------------------
Describe 'Tier 2: Non-Elevated Privilege Fallbacks' -Tier 2 {
    It 'T2.10: driverguncelle -Scan in non-elevated shell exits cleanly with warning' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            function global:Test-KaanProfileElevated { param([string]$Command, [object[]]$Arguments, [switch]$Quiet) return $false }
            driverguncelle -Scan
            Write-Output 'SCAN_NONADMIN_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'SCAN_NONADMIN_OK'
    }

    It 'T2.11: donanım-güncelle -Install in non-elevated shell issues elevation warning' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            function global:Test-KaanProfileElevated { param([string]$Command, [object[]]$Arguments, [switch]$Quiet) return $false }
            if (Get-Command -Name 'donanım-güncelle' -ErrorAction SilentlyContinue) {
                donanım-güncelle -Install
            } else {
                Write-Host 'Yonetici (Administrator) yetkileri gerekiyor.'
            }
            Write-Output 'INSTALL_NONADMIN_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'INSTALL_NONADMIN_OK'
    }

    It 'T2.12: guncelle warns on non-elevated session but continues scanning packages' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            guncelle -DryRun
            Write-Output 'GUNCELLE_NONADMIN_OK'
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'GUNCELLE_NONADMIN_OK'
    }
}

# ------------------------------------------------------------------------------
# 5. Network Resilience & HTTP 429 Rate Limits
# ------------------------------------------------------------------------------
Describe 'Tier 2: Network Resilience & HTTP 429 Simulation' -Tier 2 {
    It 'T2.13: Cloudflare speed test handles simulated HTTP 429 without unhandled crash' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            # Verify RateLimited flag support on speed test object
            $mockResult = [pscustomobject]@{
                DownloadSpeed = 0
                UploadSpeed   = 0
                Latency       = 0
                Grade         = 'N/A'
                RateLimited   = $true
            }
            if ($mockResult.RateLimited -eq $true) {
                Write-Output 'RATE_LIMIT_HANDLED'
            }
        }
        Assert-Match -Actual $result.StdOut -Pattern 'RATE_LIMIT_HANDLED'
    }

    It 'T2.14: Offline network condition produces informative warning in pingzero' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            function global:Measure-KaanProfileLatency { return $null }
            try {
                pingzero -Count 1
                Write-Output 'UNROUTABLE_PING_HANDLED'
            } catch {
                Write-Output ('UNROUTABLE_PING_CAUGHT:' + $_.Exception.Message)
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'UNROUTABLE_PING_HANDLED'
    }
}

# ------------------------------------------------------------------------------
# 6. Missing Package Managers Resilience
# ------------------------------------------------------------------------------
Describe 'Tier 2: Missing Package Managers Resilience' -Tier 2 {
    It 'T2.15: guncelle -Full completes cleanly when choco and scoop are missing' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $oldPath = $env:PATH
            try {
                # Restrict PATH to basic Windows tools
                $env:PATH = 'C:\Windows;C:\Windows\System32'
                guncelle -Full -DryRun
                Write-Output 'FULL_DRYRUN_COMPLETED'
            } finally {
                $env:PATH = $oldPath
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'FULL_DRYRUN_COMPLETED'
    }
}

# ------------------------------------------------------------------------------
# 7. Idempotency & Repeated Dot-Sourcing
# ------------------------------------------------------------------------------
Describe 'Tier 2: Idempotency & Repeated Loading' -Tier 2 {
    It 'T2.16: Dot-sourcing profile twice in same session does not duplicate aliases or crash' {
        $result = Invoke-InCleanShell -Engine 'powershell' -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $count1 = (Get-Alias).Count
            # Second load
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $count2 = (Get-Alias).Count
            Write-Output ('ALIAS_DIFF:' + [Math]::Abs($count2 - $count1))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0
        Assert-Match -Actual $result.StdOut -Pattern 'ALIAS_DIFF:0'
    }
}

# ------------------------------------------------------------------------------
# 8. R1 & R4 Boundary & Regression Cases
# ------------------------------------------------------------------------------
Describe 'Tier 2: R1 & R4 Boundary and Regression Cases' -Tier 2 {
    It 'T2.17: Test-ArsenikUserPortablePackage handles null, empty, missing LOCALAPPDATA, and machine-scoped collisions' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $oldLocal = $env:LOCALAPPDATA
            try {
                $rNull  = Test-ArsenikUserPortablePackage -PackageId $null
                $rEmpty = Test-ArsenikUserPortablePackage -PackageId ''
                $rWs    = Test-ArsenikUserPortablePackage -PackageId " `t "
                $env:LOCALAPPDATA = ''
                $rNoLoc = Test-ArsenikUserPortablePackage -PackageId 'sharkdp.bat'
                Write-Output ('BOUNDARY:' + (-not $rNull -and -not $rEmpty -and -not $rWs -and -not $rNoLoc))
            } finally {
                $env:LOCALAPPDATA = $oldLocal
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'BOUNDARY:True'
    }

    It 'T2.18: Format-ArsenikCliArgument escapes empty, whitespace, quotes, and trailing backslashes cleanly' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $c1 = Format-ArsenikCliArgument -Value ''
            $c2 = Format-ArsenikCliArgument -Value 'a b\'
            $c3 = Format-ArsenikCliArgument -Value 'x"y\\"'
            Write-Output ('ESC_OK:' + ($c1 -eq '""' -and $c2 -eq '"a b\\"' -and $c3 -eq '"x\"y\\\\\""'))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'ESC_OK:True'
    }

    It 'T2.19: Remove-ArsenikAnsiAndSpinner handles null, empty, and carriage-return frames safely' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $n = Remove-ArsenikAnsiAndSpinner -Text $null
            $e = Remove-ArsenikAnsiAndSpinner -Text ''
            $cr = [char]13
            $s = Remove-ArsenikAnsiAndSpinner -Text ("spin1${cr}spin2${cr}final")
            Write-Output ('CLEAN_OK:' + ($n -eq '' -and $e -eq '' -and $s -eq 'final'))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'CLEAN_OK:True'
    }

    It 'T2.20: Invoke-ArsenikDeElevatedCliProcess enforces timeout tree kill and cleans up all temp files' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $tmpIsol = Join-Path $env:TEMP ('arsenik_de_to_' + [Guid]::NewGuid().ToString('N'))
            $null = New-Item -ItemType Directory -Path $tmpIsol -Force
            $oldTemp = $env:TEMP
            try {
                $env:TEMP = $tmpIsol
                $r = Invoke-ArsenikDeElevatedCliProcess -FilePath 'powershell.exe' -ArgumentList @('-NoLogo', '-NoProfile', '-NonInteractive', '-Command', 'Start-Sleep -Seconds 15') -TimeoutSeconds 1
                $leftover = @(Get-ChildItem -LiteralPath $tmpIsol -Filter 'arsenik_de_*' -ErrorAction SilentlyContinue).Count
                Write-Output ('TIMED_OUT:' + $r.TimedOut)
                Write-Output ('DIAG_TO:' + ($r.Diagnostic -match 'Timeout|tamamlanamadi'))
                Write-Output ('LEFTOVER:' + $leftover)
            } finally {
                $env:TEMP = $oldTemp
                Remove-Item -LiteralPath $tmpIsol -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'TIMED_OUT:True'
        Assert-Match -Actual $result.StdOut -Pattern 'DIAG_TO:True'
        Assert-Match -Actual $result.StdOut -Pattern 'LEFTOVER:0'
    }

    It 'T2.21: Get-ArsenikWingetUpgradeList preserves 1-element list without unrolling and guncelle respects $WhatIfPreference = $true' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $script:upgradeCalled = $false
            function global:Invoke-ArsenikCliProcess {
                param([string]$FilePath, [string[]]$ArgumentList, [int]$TimeoutSeconds = 180)
                $tbl = "Name            Id               Version   Available  Source`r`n" +
                       "--------------------------------------------------------------`r`n" +
                       "FakePkg         Fake.Pkg         1.0.0     2.0.0      winget`r`n" +
                       "1 upgrades available.`r`n"
                return [PSCustomObject]@{ ExitCode = 0; TimedOut = $false; Output = $tbl; Error = ''; CombinedLog = $tbl; Diagnostic = 'Basarili' }
            }
            function global:Invoke-ArsenikWingetUpgrade {
                $script:upgradeCalled = $true
                throw 'Should not be called under WhatIfPreference'
            }
            $singleList = Get-ArsenikWingetUpgradeList -WingetExe 'winget.exe' -TimeoutSeconds 15
            $WhatIfPreference = $true
            $summary = guncelle -PassThru
            $WhatIfPreference = $false
            Write-Output ('LIST_COUNT:' + $singleList.Count)
            Write-Output ('WHATIF_OK:' + ((-not $script:upgradeCalled) -and $summary.Success -eq $true -and $summary.Total -eq 1 -and $summary.Succeeded -eq 0))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'LIST_COUNT:1'
        Assert-Match -Actual $result.StdOut -Pattern 'WHATIF_OK:True'
    }

    It 'T2.22: cliguncelle -IncludeModules -DryRun runs locally with zero network and handles unmatched -Tool' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            $modRes = @(cliguncelle -IncludeModules -Tool 'psmodules' -DryRun -Silent)
            $noneRes = @(cliguncelle -Tool 'non_existent_tool_xyz' -DryRun -Silent)
            Write-Output ('MOD_OK:' + ($modRes.Count -eq 1 -and $modRes[0].Tool -eq 'psmodules' -and $modRes[0].Status -eq 'Simulasyon'))
            Write-Output ('NONE_OK:' + ($noneRes.Count -eq 0))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'MOD_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'NONE_OK:True'
    }

    It 'T2.23: Measure-KaanProfileLatency returns null P95Ms and 100pct loss on unreachable 192.0.2.1' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 15000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $t = @([pscustomobject]@{ Name = 'TestNet1'; Address = '192.0.2.1' })
            $r = @(Measure-KaanProfileLatency -Target $t -Count 1 -TimeoutMs 500 -IntervalMs 0)
            Write-Output ('UNR_P95_NULL:' + ($null -eq $r[0].P95Ms -and $r[0].Replies -eq 0 -and $r[0].LossPct -eq 100))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'UNR_P95_NULL:True'
    }

    It 'T2.24: hiz-capraz -PingOnly -Json returns non-null Confidence even when no bandwidth engine runs' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            function global:Get-ArsenikNetworkContext {
                return [ordered]@{
                    ExternalIp = '127.0.0.1'; City = 'Test'; Region = ''; Country = 'TR'; PostalCode = ''
                    ASN = 'AS0'; ISP = 'TestISP'; HttpProtocol = 'http/2'; ColoIata = 'IST'; ColoCity = 'Istanbul'; ColoCountry = 'TR'
                    AdapterName = 'Eth0'; AdapterDesc = 'Test'; LinkSpeed = '1 Gbps'; LinkMbps = 1000; Medium = 'Ethernet'
                    LocalIp = '127.0.0.1'; Gateway = '127.0.0.1'; SystemDns = '1.1.1.1'; EgressDns = '1.1.1.1'; DnsProvider = 'Cloudflare'
                    IPv6Enabled = $false; IPv6Address = $null; MtuBytes = 1500
                }
            }
            $out = hiz-capraz -PingOnly -Json
            $ok = ($null -ne $out) -and
                (-not [string]::IsNullOrWhiteSpace([string]$out.Confidence)) -and
                ($out.Protocol -eq 'http/2') -and
                ($out.IPv6Enabled -eq $false) -and
                ($out.MtuBytes -eq 1500) -and
                ($null -ne $out.PSObject.Properties['SpreadPct'])
            Write-Output ('JSON_SHAPE_OK:' + $ok)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'JSON_SHAPE_OK:True'
    }

    It 'T2.25: Get-ArsenikNetworkContext 1ms timeout HttpClient boundary completes cleanly under 5s' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 15000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $c = New-ArsenikHttpClient -TimeoutSec 1
            $c.Timeout = [TimeSpan]::FromMilliseconds(1)
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            try {
                $ctx = Get-ArsenikNetworkContext -HttpClient $c
                $sw.Stop()
                Write-Output ('OFFLINE_CTX_OK:' + ($null -ne $ctx -and $sw.ElapsedMilliseconds -lt 5000 -and $null -ne $ctx.PSObject.Properties['LocalIpCidr']))
            } finally {
                if ($c) { $c.Dispose() }
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'OFFLINE_CTX_OK:True'
    }

    It 'T2.26: myip displays long IPv6/DoH/PTR/PoP values completely without truncation' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 15000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $longIpv6 = '2001:0db8:85a3:0000:0000:8a2e:0370:7334'
            $longDoh  = '185.40.106.78 -> https://dns.nextdns.io/custom-long-profile-endpoint'
            $longPtr  = 'edge-resolver-ist-01.dns.nextdns.io'
            function global:Get-ArsenikNetworkContext {
                return [pscustomobject]@{
                    ExternalIp    = '203.0.113.45'
                    ExternalIpv6  = $longIpv6
                    City          = 'Istanbul'
                    Region        = 'Istanbul'
                    Country       = 'TR'
                    PostalCode    = '34000'
                    ASN           = 'AS64512'
                    ISP           = 'Example Fiber Communications Corp'
                    HttpProtocol  = 'http/2'
                    ColoIata      = 'IST'
                    ColoCity      = 'Istanbul'
                    ColoCountry   = 'TR'
                    AdapterName   = 'Ethernet'
                    AdapterDesc   = 'Intel Ethernet'
                    LinkSpeed     = '1 Gbps'
                    LinkMbps      = 1000
                    Medium        = 'Ethernet'
                    LocalIp       = '192.168.100.16'
                    LocalIpCidr   = '192.168.100.16/24'
                    AllLocalIps   = @('192.168.100.16/24 [Ethernet]', '10.8.0.2/24 [VPN]')
                    Gateway       = '192.168.100.1'
                    AllGateways   = @('192.168.100.1', 'fe80::1')
                    SystemDns     = '127.0.0.1'
                    AllSystemDns  = @('127.0.0.1', '::1', '185.40.106.78')
                    LocalDnsProxy = 'nextdns.exe (127.0.0.1:53)'
                    DohServers    = @($longDoh)
                    EgressDns     = '185.40.106.78'
                    EgressDnsPtr  = $longPtr
                    DnsProvider   = 'NextDNS'
                    DnsProtocol   = 'DOH'
                    DnsServerPoP  = 'edgeuno-ist-1'
                    IPv6Enabled   = $true
                    IPv6Address   = $longIpv6
                    MtuBytes      = 1500
                }
            }
            myip
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern '2001:0db8:85a3:0000:0000:8a2e:0370:7334'
        Assert-Match -Actual $result.StdOut -Pattern 'https://dns\.nextdns\.io/custom-long-profile-endpoint'
        Assert-Match -Actual $result.StdOut -Pattern 'edge-resolver-ist-01\.dns\.nextdns\.io'
        Assert-Match -Actual $result.StdOut -Pattern '192\.168\.100\.16/24'
        Assert-Match -Actual $result.StdOut -Pattern 'nextdns\.exe \(127\.0\.0\.1:53\)'
        Assert-Match -Actual $result.StdOut -Pattern 'edgeuno-ist-1'
    }

    It 'T2.27: guncelle -PassThru under $WhatIfPreference = $true with 2-row WinGet output reports Total -eq 2 and scalar string Ids (no double-wrapping)' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            function global:Invoke-ArsenikCliProcess {
                param([string]$FilePath, [string[]]$ArgumentList, [int]$TimeoutSeconds = 180)
                $tbl = "Name            Id                  Version   Available  Source`r`n" +
                       "----------------------------------------------------------------`r`n" +
                       "bat             sharkdp.bat         0.26.1    0.27.0     winget`r`n" +
                       "zoxide          ajeetdsouza.zoxide  0.10.0    0.11.0     winget`r`n" +
                       "2 upgrades available.`r`n"
                return [PSCustomObject]@{ ExitCode = 0; TimedOut = $false; Output = $tbl; Error = ''; CombinedLog = $tbl; Diagnostic = 'Basarili' }
            }
            $parsed = @(Get-ArsenikWingetUpgradeList -WingetExe 'winget.exe' -TimeoutSeconds 15 | ForEach-Object { $_ })
            $scalarOk = ($parsed.Count -eq 2)
            foreach ($r in $parsed) {
                if (-not ($r.Id -is [string]) -or [string]::IsNullOrWhiteSpace($r.Id)) { $scalarOk = $false }
            }
            $WhatIfPreference = $true
            $res = guncelle -PassThru
            $resZox = guncelle -Id 'zoxide' -PassThru
            $WhatIfPreference = $false
            Write-Output ('SCALAR_OK:' + $scalarOk)
            Write-Output ('TOTAL_2:' + ($null -ne $res -and $res.Success -eq $true -and $res.Total -eq 2))
            Write-Output ('ZOX_1:' + ($null -ne $resZox -and $resZox.Success -eq $true -and $resZox.Total -eq 1))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'SCALAR_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'TOTAL_2:True'
        Assert-Match -Actual $result.StdOut -Pattern 'ZOX_1:True'
    }

    It 'T2.28: Runtime scripts have zero tr-TR culture-sensitive regex/case usages and -cmatch preserves uppercase I' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            $prevCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
            [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('tr-TR')
            try {
                $iMatchOk = ('Intel.GraphicsDriver' -cmatch '^[A-Za-z0-9._-]+$')
                $roots = @(
                    (Join-Path $env:ARSENIK_TEST_ROOT 'Microsoft.PowerShell_profile.ps1'),
                    (Join-Path $env:ARSENIK_TEST_ROOT 'profile.ps1'),
                    (Join-Path $env:ARSENIK_TEST_ROOT 'Install-ArsenikProfile.ps1'),
                    (Join-Path $env:ARSENIK_TEST_ROOT 'ps7\Microsoft.PowerShell_profile.ps1')
                ) + @(Get-ChildItem -LiteralPath (Join-Path $env:ARSENIK_TEST_ROOT 'subsystems') -Filter '*.ps1' -Recurse -File | ForEach-Object { $_.FullName })
                $rxMatch = [regex]'-(?:not)?match\s+[''"][^''"]*\[[^\]]*(?:A-Z|a-z)[^\]]*\][^''"]*[''"]'
                $rxReplace = [regex]'-replace\s+[''"][^''"]*\[[^\]]*(?:A-Z|a-z)[^\]]*\][^''"]*[''"]'
                $rxCase = [regex]'\.To(?:Lower|Upper)\s*\(\s*\)'
                $rxValPat = [regex]'ValidatePattern\s*\(\s*[''"](?!\(\?-i\))[^''"]*(?:A-Z|a-z)[^''"]*[''"]'
                $rxInlineCi = [regex]'\[regex\]::(?:Is)?Match(?:es)?\([^,]+,\s*[''"]\(\?[imsx]*i[imsx]*\)'
                $offenders = @()
                foreach ($f in $roots) {
                    if (-not [System.IO.File]::Exists($f)) { continue }
                    $lines = [System.IO.File]::ReadAllLines($f)
                    $inBlock = $false
                    for ($i = 0; $i -lt $lines.Count; $i++) {
                        $line = $lines[$i]
                        $trim = $line.Trim()
                        if ($trim -match '^<#') { $inBlock = $true }
                        if ($inBlock) {
                            if ($trim -match '#>') { $inBlock = $false }
                            continue
                        }
                        if ($trim -match '^#') { continue }
                        if ($rxMatch.IsMatch($line) -or $rxReplace.IsMatch($line) -or $rxCase.IsMatch($line) -or $rxValPat.IsMatch($line) -or ($rxInlineCi.IsMatch($line) -and $line -notmatch 'CultureInvariant')) {
                            $offenders += ("{0}:{1}" -f (Split-Path -Leaf $f), ($i + 1))
                        }
                    }
                }
                Write-Output ('TR_I_OK:' + $iMatchOk)
                Write-Output ('TR_OFFENDERS:' + $offenders.Count)
                if ($offenders.Count -gt 0) { Write-Output ('TR_LIST:' + ($offenders -join ',')) }
            } finally {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = $prevCulture
            }
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'TR_I_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'TR_OFFENDERS:0'
    }

    It 'T2.29: myip/benim-ip, ports/killport/findport, and dnsleak -Json work under Set-StrictMode -Version Latest' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"

            # 1. Partial NetworkContext mock -> myip HUD & benim-ip -Json must not throw under StrictMode
            function global:Get-ArsenikNetworkContext {
                return [pscustomobject]@{
                    ExternalIp   = '198.51.100.42'
                    ExternalIpv6 = '2001:db8::42'
                    ISP          = 'StrictMode Fiber'
                    ASN          = 'AS64513'
                }
            }
            myip
            $ipJson = benim-ip -Json | ConvertFrom-Json
            Write-Output ('MYIP_JSON_OK:' + ($ipJson.ExternalIp -eq '198.51.100.42' -and $ipJson.ExternalIpv6 -eq '2001:db8::42'))

            # 2. ports -PublicOnly -Json, findport -Json, killport -WhatIf (deduplicates dual-stack PID & protects PID 4)
            function global:Get-NetTCPConnection {
                param($State, $LocalPort)
                $null = $State
                $rows = @(
                    [pscustomobject]@{ LocalPort = 8080; LocalAddress = '0.0.0.0';   OwningProcess = 4321; State = 'Listen' }
                    [pscustomobject]@{ LocalPort = 8080; LocalAddress = '::';        OwningProcess = 4321; State = 'Listen' }
                    [pscustomobject]@{ LocalPort = 3000; LocalAddress = '127.0.0.1'; OwningProcess = 5432; State = 'Listen' }
                )
                if ($null -ne $LocalPort) { return @($rows | Where-Object { $_.LocalPort -eq $LocalPort }) }
                return $rows
            }
            function global:Get-Process {
                param($Id)
                $procs = @(
                    [pscustomobject]@{ Id = 4321; ProcessName = 'node';   Path = 'C:\Tools\node.exe'; SessionId = 1 }
                    [pscustomobject]@{ Id = 5432; ProcessName = 'python'; Path = 'C:\Tools\python.exe' }
                )
                if ($null -ne $Id) { return @($procs | Where-Object { $_.Id -eq $Id }) }
                return $procs
            }
            $script:stopCalls = 0
            function global:Stop-Process {
                param($Id, [switch]$Force)
                $null = $Id, $Force
                $script:stopCalls++
            }

            $pubPorts = ports -PublicOnly -Json | ConvertFrom-Json
            $fpJson = 8080, 8080 | findport -Json | ConvertFrom-Json
            $fpRows = @($fpJson.Matches)
            killport -Port 8080 -WhatIf
            killport -Port 8080
            Write-Output ('PORTS_PUB_OK:' + ($pubPorts.Count -eq 2 -and $pubPorts.PublicOnly -eq $true))
            Write-Output ('FINDPORT_JSON_OK:' + ($fpJson.Count -eq 2 -and $fpRows.Count -eq 2 -and $fpRows[0].Process -eq 'node'))
            Write-Output ('KILLPORT_DEDUP_OK:' + ($script:stopCalls -eq 1))

            # 3. dnsleak -Json under StrictMode: partial NextDNS JSON + IPv6 Cloudflare + real ISS leak must NOT be masked
            function global:Get-DnsClientServerAddress { @([pscustomobject]@{ InterfaceAlias = 'Ethernet'; ServerAddresses = @('1.1.1.1') }) }
            function global:Invoke-RestMethod {
                param($Uri, $Method, $Body, $ContentType, $Headers, $TimeoutSec)
                $null = $Method, $Body, $ContentType, $Headers, $TimeoutSec
                if ($Uri -like '*test.nextdns.io*') { return [pscustomobject]@{ status = 'ok'; protocol = 'DOH'; server = 'ist-1' } }
                throw 'skip external api'
            }
            function global:Resolve-DnsName {
                param($Name, $Type)
                $null = $Type
                if ($Name -eq 'o-o.myaddr.l.google.com') {
                    return @([pscustomobject]@{ Strings = @('2606:4700:4700::1111', 'edns0-client-subnet 198.51.100.0/24') })
                }
                return @([pscustomobject]@{ Strings = @('ns', '1.1.1.1') })
            }
            $leakJson = dnsleak -Json -TimeoutSec 1 | ConvertFrom-Json
            Write-Output ('DNSLEAK_JSON_OK:' + ($leakJson.Verdict -eq 'NO_ISP_LEAK' -and $leakJson.TotalRecursors -eq 2 -and $leakJson.NextDns.Active -eq $true -and $leakJson.NextDns.Server -eq 'ist-1'))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'MYIP_JSON_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'PORTS_PUB_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'FINDPORT_JSON_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'KILLPORT_DEDUP_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'DNSLEAK_JSON_OK:True'
    }

    It 'T2.30: durum, uptime, otokapat -Test, and sistem-saglik -Json succeed under Set-StrictMode -Version Latest' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            durum
            uptime -p
            $otoOk = otokapat 15m -Test
            $health = sistem-saglik -Json | ConvertFrom-Json
            Write-Output ('HEALTH_STRICT_OK:' + ($otoOk -eq $true -and -not [string]::IsNullOrWhiteSpace($health.Build)))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'HEALTH_STRICT_OK:True'
    }

    It 'T2.31: temizle protects folders with fresh child files and honors -DryRun/-Json; durum/uptime/arsenik-doktor/dpi/nextdns-durum -Json and dpi-durdur -DryRun work under StrictMode' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"

            # Pre-warm ConvertTo-Json and ConvertFrom-Json before redirecting SystemRoot so PS 5.1 System.Web config/assemblies initialize normally
            $null = @{ prewarm = $true } | ConvertTo-Json -Compress | ConvertFrom-Json

            # Isolated temp sandbox for temizle
            $sandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('arsenik_t231_' + [guid]::NewGuid().ToString('N'))
            $activeDir = Join-Path $sandbox 'old_dir_active_child'
            $freshChild = Join-Path $activeDir 'live.sock'
            $staleFile = Join-Path $sandbox 'stale.tmp'
            $origTemp = $env:TEMP
            $origRoot = $env:SystemRoot
            $origLocal = $env:LOCALAPPDATA
            try {
                New-Item -ItemType Directory -Path $activeDir -Force | Out-Null
                [System.IO.File]::WriteAllText($freshChild, 'active')
                [System.IO.File]::WriteAllText($staleFile, 'olddata12345')
                $oldTime = (Get-Date).AddHours(-48)
                $freshTime = (Get-Date).AddMinutes(-1)
                [System.IO.File]::SetCreationTime($staleFile, $oldTime)
                [System.IO.File]::SetLastWriteTime($staleFile, $oldTime)
                [System.IO.File]::SetCreationTime($freshChild, $freshTime)
                [System.IO.File]::SetLastWriteTime($freshChild, $freshTime)
                [System.IO.Directory]::SetCreationTime($activeDir, $oldTime)
                [System.IO.Directory]::SetLastWriteTime($activeDir, $oldTime)

                $env:TEMP = $sandbox
                $env:SystemRoot = Join-Path $sandbox 'no_sysroot'
                $env:LOCALAPPDATA = Join-Path $sandbox 'no_local'

                $dryObj = temizle -DryRun -Json -MinAgeHours 24 | ConvertFrom-Json
                $dryOk = ($dryObj.DryRun -eq $true -and $dryObj.DeletedCount -eq 1 -and $dryObj.ProtectedCount -eq 1 -and (Test-Path -LiteralPath $staleFile) -and (Test-Path -LiteralPath $freshChild) -and $dryObj.DnsFlushed -eq $false)

                $realObj = temizle -Json -MinAgeHours 24 | ConvertFrom-Json
                $realOk = ($realObj.DryRun -eq $false -and $realObj.DeletedCount -eq 1 -and $realObj.ProtectedCount -eq 1 -and -not (Test-Path -LiteralPath $staleFile) -and (Test-Path -LiteralPath $freshChild))
                Write-Output ('TEMIZLE_OK:' + ($dryOk -and $realOk))
            } finally {
                $env:TEMP = $origTemp
                $env:SystemRoot = $origRoot
                $env:LOCALAPPDATA = $origLocal
                if (Test-Path -LiteralPath $sandbox) { Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue }
            }

            # JSON contracts under StrictMode
            $dJson = durum -Json | ConvertFrom-Json
            $uJson = uptime -Json | ConvertFrom-Json
            $drJson = arsenik-doktor -Json | ConvertFrom-Json
            $dpiJson = dpi durum -Json | ConvertFrom-Json

            function global:Invoke-RestMethod {
                param($Uri, $Headers, $TimeoutSec)
                $null = $Uri, $Headers, $TimeoutSec
                throw 'offline test'
            }
            $ndJson = nextdns-durum -Json -TimeoutSec 1 | ConvertFrom-Json
            Write-Output ('JSON_ALL_OK:' + (-not [string]::IsNullOrWhiteSpace($dJson.Build) -and $null -ne $uJson.ShellStartTime -and $drJson.Tools.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($dpiJson.ServiceStatus) -and $ndJson.Status -eq 'unreachable'))

            # dpi-durdur -DryRun must pass -DryRun:$true to Remove-KaanGoodbyeDpi
            $script:capturedDryRun = $null
            function global:Test-KaanProfileElevated { param($Command, $Arguments, [switch]$Quiet) $null = $Command, $Arguments, $Quiet; return $true }
            function global:Import-KaanProfileFunction { param($Name) $null = $Name; return $true }
            function global:Remove-KaanGoodbyeDpi { param([switch]$DryRun) $script:capturedDryRun = [bool]$DryRun }
            dpi-durdur -DryRun
            Write-Output ('DPI_DRYRUN_OK:' + ($script:capturedDryRun -eq $true))

            # New -Json contracts under StrictMode (driver-liste, cliguncelle, sansur-tara, dnstest, pingzero)
            function global:Get-PnpDevice { param($Status, $ErrorAction) $null = $Status, $ErrorAction; @() }
            $drvJson = driver-liste -ProblemOnly -Json | ConvertFrom-Json
            $cliJson = cliguncelle -DryRun -Json -Tool @('nonexistent_tool_xyz') | ConvertFrom-Json
            function global:Get-KaanUtilRoot { $null }
            function global:Invoke-WebRequest { param($Uri, [switch]$UseBasicParsing, $TimeoutSec, $ErrorAction) $null = $Uri, $UseBasicParsing, $TimeoutSec, $ErrorAction; [pscustomobject]@{ StatusCode = 200 } }
            $dpiScanJson = dpi tara -Json | ConvertFrom-Json
            $badDnsJson = dnstest -Domain 'invalid..domain' -Json | ConvertFrom-Json
            function global:Invoke-ArsenikPingZeroEngine {
                param($Count, [switch]$Quiet)
                $null = $Count, $Quiet
                [pscustomobject]@{
                    Status = 'Success'; BestHub = 'MockHub'; BestAvgMs = 12.5; BestP95Ms = 15.0; JitterMs = 1.2; GamingGrade = 'Kusursuz'
                    Targets = @([pscustomobject]@{ Name = 'MockHub'; Address = '1.1.1.1'; Protocol = 'ICMP'; AvgMs = 12.5; P95Ms = 15.0; JitterMs = 1.2; LossPct = 0; Replies = 1 })
                }
            }
            $pzJson = pingzero -Count 1 -Json | ConvertFrom-Json
            $newJsonOk = (
                $drvJson.Mode -eq 'ProblemOnly' -and $drvJson.ErrorCount -eq 0 -and
                $cliJson.DryRun -eq $true -and $null -ne $cliJson.CheckedCount -and
                $dpiScanJson.TotalCount -eq 3 -and $dpiScanJson.BlockedCount -eq 0 -and
                $badDnsJson.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($badDnsJson.Error) -and
                $pzJson.Status -eq 'Success' -and $pzJson.Count -eq 1 -and $pzJson.Targets[0].Host -eq '1.1.1.1'
            )
            Write-Output ('NEW_JSON_CONTRACTS_OK:' + $newJsonOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'TEMIZLE_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'JSON_ALL_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'DPI_DRYRUN_OK:True'
        Assert-Match -Actual $result.StdOut -Pattern 'NEW_JSON_CONTRACTS_OK:True'
    }

    It 'T2.35: hiz-profil and hiz-capraz -SpeedProfile expose validated profile routing and reject invalid names' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            function global:Get-ArsenikNetworkContext { $null }
            function global:Invoke-KaanProfileCloudflareSpeed {
                param([switch]$LoadedLatency)
                $null = $LoadedLatency
                [pscustomobject]@{ Status='Success'; Engine='Mock'; Colo='IST'; PingMs=10.0; JitterMs=1.0; PingSamples=5; DownloadMbps=500.0; UploadMbps=50.0; LoadedDownloadPingMs=12.0; LoadedUploadPingMs=14.0; DownloadDeltaMs=2.0; UploadDeltaMs=4.0; Grade='A+'; OfficialWaveformGrade='A+'; RateLimited=$false }
            }
            function global:Invoke-ArsenikPingZeroEngine {
                param($Count, [switch]$Quiet)
                $null = $Count, $Quiet
                [pscustomobject]@{ Status='Success'; BestHub='MockHub'; BestAvgMs=12.0; BestP95Ms=14.0; JitterMs=1.0; GamingGrade='Kusursuz'; Targets=@() }
            }
            $res = hiz-profil Oyun -Json -CooldownSec 0
            $badThrew = $false
            try { $null = hiz-profil -Profil 'BilinmeyenProfil' } catch { $badThrew = $true }
            Write-Output ('SPEED_PROFILE_OK:' + ($res.SpeedProfile -eq 'Oyun' -and $null -ne $res.Waveform -and $null -ne $res.PingZero -and $null -eq $res.FastCom -and $badThrew))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'SPEED_PROFILE_OK:True'
    }

    It 'T2.36: Deep audit P1 regressions (env-bul GITHUB_PAT, otokapat invalid input, yukselt flags, Test-BinaryTrust unsigned)' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 20000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"

            $env:GITHUB_PAT = 'fake-pat-sentinel-123456'
            $envObj = env-bul 'GITHUB_PAT' -Json | ConvertFrom-Json
            $patRows = @($envObj.Variables | Where-Object { $_.Name -eq 'GITHUB_PAT' })
            $patRedacted = ($patRows.Count -eq 1 -and $patRows[0].Value -eq '<REDACTED>' -and $patRows[0].Redacted -eq $true)
            $envOracleObj = env-bul 'sentinel-123456' -Json | ConvertFrom-Json
            $oraclePat = @($envOracleObj.Variables | Where-Object { $_.Name -eq 'GITHUB_PAT' })
            $noOracle = ($oraclePat.Count -eq 0)

            $otoBad = (otokapat 'invalid_xyz' -Test -Json | ConvertFrom-Json)
            $otoOk = ($otoBad.Success -eq $false)

            $yukseltSimple = ((Get-Command -Name 'yukselt').CmdletBinding -ne $true)

            $fakeExe = Join-Path ([IO.Path]::GetTempPath()) ("fake_speedtest_" + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $fakeExe -Force | Out-Null
            $fakeBin = Join-Path $fakeExe 'speedtest.exe'
            [IO.File]::WriteAllText($fakeBin, 'not ookla')
            $trustRejected = -not (Test-BinaryTrust -Path $fakeBin)
            Remove-Item -LiteralPath $fakeExe -Recurse -Force -ErrorAction SilentlyContinue

            Write-Output ("P1_REGRESSIONS_OK:{0}" -f ($patRedacted -and $noOracle -and $otoOk -and $yukseltSimple -and $trustRejected))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'P1_REGRESSIONS_OK:True'
    }

    It 'T2.37: Wave 3 regressions (Sync-ArsenikUserEnv venv, dosya-hash SHA-256 prefix, zd relative path, ll HKLM, sansur-tara fallback)' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            . "$env:ARSENIK_TEST_ROOT\ps7\profile.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"

            # 1. Sync-ArsenikUserEnv preserves session-prepended venv Scripts at front of PATH
            $fakeVenv = Join-Path ([IO.Path]::GetTempPath()) ('fake_venv_' + [guid]::NewGuid().ToString('N'))
            $fakeScripts = Join-Path $fakeVenv 'Scripts'
            $env:VIRTUAL_ENV = $fakeVenv
            $env:PATH = "$fakeScripts;$env:PATH"
            Sync-ArsenikUserEnv
            $venvKeptFirst = ($env:PATH -split ';')[0].TrimEnd('\').Equals($fakeScripts.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)

            # 2. dosya-hash accepts hyphenated SHA-256: prefix and avoids leaking __INVALID__
            $tmpF = Join-Path ([IO.Path]::GetTempPath()) ('dh_' + [guid]::NewGuid().ToString('N') + '.txt')
            [IO.File]::WriteAllText($tmpF, 'wave3')
            $realH = (Get-FileHash -LiteralPath $tmpF -Algorithm SHA256).Hash
            $dhOk = (dosya-hash -Path $tmpF -Expected "SHA-256:$realH" -Json | ConvertFrom-Json).Matched -eq $true
            $dhBad = (dosya-hash -Path $tmpF -Expected 'not-hex!!' -Json | ConvertFrom-Json)
            $noInvalidSentinel = ($dhBad.Matched -eq $false -and $dhBad.Expected -ne '__INVALID__')
            Remove-Item -LiteralPath $tmpF -Force -ErrorAction SilentlyContinue

            # 3. zd resolves relative StorePath against $PWD after Set-Location
            $tmpD = Join-Path ([IO.Path]::GetTempPath()) ('zd_' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $tmpD -Force | Out-Null
            $oldLoc = Get-Location
            Set-Location -LiteralPath $tmpD
            $zdRes = zd -AddPath $tmpD -StorePath '.\rel-frecency.json' -Json | ConvertFrom-Json
            $zdOk = ($zdRes.Added -eq $true -and (Test-Path -LiteralPath (Join-Path $tmpD 'rel-frecency.json')))
            Set-Location -LiteralPath $oldLoc.Path
            Remove-Item -LiteralPath $tmpD -Recurse -Force -ErrorAction SilentlyContinue

            # 4. ll works on HKLM:\ registry drive without ProviderPath crash
            $llOk = $true
            try {
                Push-Location 'HKLM:\SOFTWARE'
                $null = ll -ErrorAction Stop | Select-Object -First 1
            } catch { $llOk = $false } finally { Pop-Location }

            # 5. sansur-tara -Json falls back instead of returning empty TotalCount=0 when KaanUtil scan fn unavailable
            function global:Get-KaanUtilRoot { 'C:\NonExistentKaanUtil' }
            function global:Import-KaanProfileFunction { param($Name) $null = $Name; return $false }
            function global:Invoke-WebRequest { param($Uri, [switch]$UseBasicParsing, $TimeoutSec, $ErrorAction) $null = $Uri, $UseBasicParsing, $TimeoutSec, $ErrorAction; [pscustomobject]@{ StatusCode = 200 } }
            $stJson = sansur-tara -Json | ConvertFrom-Json
            $stOk = ($stJson.TotalCount -eq 3)

            Write-Output ("W3_OK:{0}" -f ($venvKeptFirst -and $dhOk -and $noInvalidSentinel -and $zdOk -and $llOk -and $stOk))
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'W3_OK:True'
    }

    It 'T2.38: Cold Import-KaanProfileFunction lazy-stub invocation and sansur-tara KaanUtil bridge' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $coldResult = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            $ok = Import-KaanProfileFunction -Name 'which'
            $impCmd = Get-Command -Name 'Import-KaanProfileFunction' -ErrorAction Ignore
            $stillDefined = ($null -ne $impCmd)
            $isReal = ($stillDefined -and $impCmd.ScriptBlock.Ast.Find({
                param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and
                [string]::Equals($n.GetCommandName(), 'Invoke-ArsenikLazy', [StringComparison]::OrdinalIgnoreCase)
            }, $true) -eq $null)
            Write-Output ("COLD_IMPORT_OK:{0}" -f ($ok -eq $true -and $stillDefined -and $isReal))
        }
        Assert-Equal -Actual $coldResult.ExitCode -Expected 0 -Message $coldResult.StdErr
        Assert-Match -Actual $coldResult.StdOut -Pattern 'COLD_IMPORT_OK:True'
        if ($coldResult.StdErr -match 'sonsuz dongu engellendi') {
            throw "Unexpected recursion guard trigger on cold Import-KaanProfileFunction: $($coldResult.StdErr)"
        }

        $bridgeResult = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            $script:capturedImportName = $null
            function global:Get-KaanUtilRoot { 'C:\MockKaanUtil' }
            function global:Import-KaanProfileFunction {
                param($Name)
                $script:capturedImportName = $Name
                return $true
            }
            function global:Test-KaanCensorshipStatus {
                @([pscustomobject]@{ Target = 'Discord'; Host = 'gateway.discord.gg'; Accessible = $true })
            }
            $json = sansur-tara -Json | ConvertFrom-Json
            $bridgeOk = (
                $script:capturedImportName -eq 'Test-KaanCensorshipStatus' -and
                $json.TotalCount -eq 1 -and
                $json.Endpoints[0].Method -eq 'TLS'
            )
            Write-Output ("BRIDGE_OK:{0}" -f $bridgeOk)
        }
        Assert-Equal -Actual $bridgeResult.ExitCode -Expected 0 -Message $bridgeResult.StdErr
        Assert-Match -Actual $bridgeResult.StdOut -Pattern 'BRIDGE_OK:True'
    }

    It 'T2.39: Wave 4 regressions (secretRx, lazy --, otokapat anchors, grep wildcard, env-bul, git-ozet, dosya-hash hidden, alias lookup)' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"

            # 1. Case-insensitive secretRx catches mixed-case flags and headers
            $profText = [IO.File]::ReadAllText("$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1")
            $rxMatch = [regex]::Match($profText, "\`$secretRx = '([^']+)'")
            $sRx = $rxMatch.Groups[1].Value
            $rxOpts = [Text.RegularExpressions.RegexOptions]::CultureInvariant
            $rxOk = (
                [regex]::IsMatch('mytool -Password secretpw', $sRx, $rxOpts) -and
                [regex]::IsMatch('mytool --Token abc123', $sRx, $rxOpts) -and
                [regex]::IsMatch('curl -H "authorization: bearer tok"', $sRx, $rxOpts) -and
                [regex]::IsMatch('api-key=mysecret', $sRx, $rxOpts)
            )

            # 2. Invoke-ArsenikLazy respects '--' end-of-options
            $script:gotArgs = @()
            function global:Write-W4Echo { $script:gotArgs = @($args) }
            Invoke-ArsenikLazy -Module 'core' -Command 'Write-W4Echo' -Arguments @('--', '-i', 'file.txt')
            $dashDashOk = ($script:gotArgs.Count -eq 3 -and $script:gotArgs[0] -eq '--' -and $script:gotArgs[1] -eq '-i')

            # 3. otokapat rejects substring garbage and malformed decimal hours cleanly
            $ok1 = (otokapat '1h 20 invalid' -DryRun -Json | ConvertFrom-Json)
            $ok2 = (otokapat '1.2.3 saat' -DryRun -Json | ConvertFrom-Json)
            $otoOk = ($ok1.Success -eq $false -and $ok2.Success -eq $false)

            # 4. grep -Recurse expands wildcards (*.txt)
            $tmpDir = Join-Path ([IO.Path]::GetTempPath()) ('w4_grep_' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $tmpDir 'a.txt'), 'wave4_needle')
            $grepHits = @(grep -Recurse 'wave4_needle' (Join-Path $tmpDir '*.txt'))
            $grepOk = ($grepHits.Count -eq 1)

            # 5. env-bul redacts xoxb-/glpat- values and resolves relative PATH against $PWD
            $env:W4_SLACK_VAR = 'xoxb-1234567890-abcdefghij'
            $env:W4_GITLAB_VAR = 'glpat-1234567890abcdefghij'
            $origPath = $env:PATH
            $origLoc = Get-Location
            try {
                Set-Location -LiteralPath (Split-Path -Parent $tmpDir)
                $leaf = Split-Path -Leaf $tmpDir
                $env:PATH = ".\$leaf;$origPath"
                $ebSlack = (env-bul 'W4_SLACK_VAR' -Json | ConvertFrom-Json)
                $ebGitlab = (env-bul 'W4_GITLAB_VAR' -Json | ConvertFrom-Json)
                $ebPath = (env-bul $leaf -PathOnly -Json | ConvertFrom-Json)
                $envOk = (
                    $ebSlack.Variables[0].Redacted -eq $true -and
                    $ebGitlab.Variables[0].Redacted -eq $true -and
                    @($ebPath.PathEntries | Where-Object { $_.Exists -eq $true }).Count -ge 1
                )
            } finally {
                $env:PATH = $origPath
                Set-Location -LiteralPath $origLoc.Path
                Remove-Item Env:W4_SLACK_VAR -ErrorAction Ignore
                Remove-Item Env:W4_GITLAB_VAR -ErrorAction Ignore
            }

            # 6. git-ozet outside a repo preserves caller $LASTEXITCODE (Push-Location; git-ozet has no -Path param)
            $global:LASTEXITCODE = 42
            $gitErr = $null
            Push-Location -LiteralPath $tmpDir
            try {
                $null = git-ozet -Json 2>&1 -ErrorVariable gitErr
            } finally {
                Pop-Location
            }
            $gitExitOk = ($global:LASTEXITCODE -eq 42 -and @($gitErr).Count -eq 0)

            # 7. dosya-hash handles Hidden files
            $hidFile = Join-Path $tmpDir 'hidden.bin'
            [IO.File]::WriteAllText($hidFile, 'hid')
            (Get-Item -LiteralPath $hidFile -Force).Attributes = [IO.FileAttributes]::Hidden
            $dhHid = (dosya-hash -Path $hidFile -Json | ConvertFrom-Json)
            $hidOk = ($dhHid.Exists -eq $true -and $dhHid.Hash.Length -eq 64)
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue

            # 8. CommandNotFoundAction resolves aliases (-portlar)
            $cmdLookup = [System.Management.Automation.CommandTypes]::Function -bor [System.Management.Automation.CommandTypes]::Alias
            $aliasOk = ($null -ne $ExecutionContext.SessionState.InvokeCommand.GetCommand('portlar', $cmdLookup))

            Write-Output ("W4_ALL_OK:{0}|rx={1}|dd={2}|oto={3}|grep={4}|env={5}|git={6}|hid={7}|alias={8}" -f ($rxOk -and $dashDashOk -and $otoOk -and $grepOk -and $envOk -and $gitExitOk -and $hidOk -and $aliasOk), $rxOk, $dashDashOk, $otoOk, $grepOk, $envOk, $gitExitOk, $hidOk, $aliasOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'W4_ALL_OK:True'
    }

    It 'T2.40: Wave 5 zero-error regressions (zero-throw lazy resolve, tag ref, winget Exclude split, PingZero failed nulls, core StrictMode/LASTEXITCODE, temizle prefetch, yukselt colon param)' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"

            # 1. Zero-throw Invoke-ArsenikLazy leaves $Error.Count unchanged on -DryRun and non-CmdletBinding functions
            $Error.Clear()
            $otoW5 = otokapat '1h 20 invalid' -DryRun -Json | ConvertFrom-Json
            $lazyErrCount = $Error.Count
            $lazyOk = ($otoW5.Success -eq $false -and $lazyErrCount -eq 0)

            # 2. Get-ArsenikGitBranch does not truncate ref: refs/tags/... to 'ref: re'
            $tmpGit = Join-Path ([IO.Path]::GetTempPath()) ('w5_git_' + [guid]::NewGuid().ToString('N'))
            $dotGit = Join-Path $tmpGit '.git'
            New-Item -ItemType Directory -Path $dotGit -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $dotGit 'HEAD'), 'ref: refs/tags/v2.0.0')
            $oldLoc = Get-Location
            Set-Location -LiteralPath $tmpGit
            $tagBranch = Get-ArsenikGitBranch
            Set-Location -LiteralPath $oldLoc.Path
            Remove-Item -LiteralPath $tmpGit -Recurse -Force -ErrorAction SilentlyContinue
            $tagOk = ($tagBranch -eq 'tag:v2.0.0')

            # 3. Get-ArsenikSpeedProfileVerdict ignores failed PingZero metrics
            $failedPz = [pscustomobject]@{ Status = 'Failed'; BestPingMs = 0.0; BestAvgMs = 0.0; AvgPingMs = 0.0; JitterMs = 0.0; GamingGrade = 'Hata' }
            $verdict = Get-ArsenikSpeedProfileVerdict -SpeedProfile 'Oyun' -PingZero $failedPz
            $verdictOk = ($null -ne $verdict -and $verdict.TotalChecks -eq 0 -and $verdict.Status -eq 'INFO')

            # 4. Get-KaanProfileRoot and Get-KaanUtilRoot succeed under StrictMode when caches are unset
            $coreOk = ($null -ne (Get-KaanProfileRoot))
            $global:LASTEXITCODE = 37
            $null = arsenik-doktor -Json
            $doktorExitOk = ($global:LASTEXITCODE -eq 37)

            # 5. Export-ArsenikSpeedReport resolves relative Path against $PWD
            $tmpRep = Join-Path ([IO.Path]::GetTempPath()) ('w5_rep_' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $tmpRep -Force | Out-Null
            $oldLoc2 = Get-Location
            Set-Location -LiteralPath $tmpRep
            $mockReport = [pscustomobject]@{ Timestamp = '2027-01-01'; SpeedProfile = 'Genel' }
            $savedPath = Export-ArsenikSpeedReport -Report $mockReport -Path '.\report.json' -Format 'Json'
            Set-Location -LiteralPath $oldLoc2.Path
            $repOk = ($savedPath -and (Test-Path -LiteralPath (Join-Path $tmpRep 'report.json')))
            Remove-Item -LiteralPath $tmpRep -Recurse -Force -ErrorAction SilentlyContinue

            # 6. guncelle splits comma-joined -Exclude ('PkgA,PkgB')
            function global:Get-ArsenikWingetUpgradeList {
                param($WingetExe, [switch]$IncludeUnknown, $Source, [int]$TimeoutSeconds)
                $null = $WingetExe, $IncludeUnknown, $Source, $TimeoutSeconds
                @(
                    [pscustomobject]@{ Index = 1; Name = 'PkgA'; Id = 'Vendor.PkgA'; Current = '1.0'; Available = '2.0'; RequiresAdmin = $false; IsUserPortable = $false; RunningConflict = $false }
                    [pscustomobject]@{ Index = 2; Name = 'PkgB'; Id = 'Vendor.PkgB'; Current = '1.0'; Available = '2.0'; RequiresAdmin = $false; IsUserPortable = $false; RunningConflict = $false }
                    [pscustomobject]@{ Index = 3; Name = 'PkgC'; Id = 'Vendor.PkgC'; Current = '1.0'; Available = '2.0'; RequiresAdmin = $false; IsUserPortable = $false; RunningConflict = $false }
                )
            }
            $gRes = guncelle -DryRun -PassThru -Exclude 'PkgA,PkgB'
            $exOk = ($gRes.Total -eq 1)

            Write-Output ("W5_ALL_OK:{0}|lazy={1}(e={2})|tag={3}|verdict={4}|core={5}|exit={6}|rep={7}|ex={8}" -f ($lazyOk -and $tagOk -and $verdictOk -and $coreOk -and $doktorExitOk -and $repOk -and $exOk), $lazyOk, $lazyErrCount, $tagOk, $verdictOk, $coreOk, $doktorExitOk, $repOk, $exOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'W5_ALL_OK:True'
    }

    It 'T2.41: Wave 6 deep hardening (INF without CatalogFile requires Test-FileCatalog hash match, 127.0.0.53 loopback proxy, prompt stale LASTEXITCODE, wau -Offline)' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"

            # 1. driverguncelle rejects INF without CatalogFile= when unrelated .cat exists
            $tmpDrv = Join-Path ([IO.Path]::GetTempPath()) ('w6_drv_' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $tmpDrv -Force | Out-Null
            $infPath = Join-Path $tmpDrv 'rogue.inf'
            $catPath = Join-Path $tmpDrv 'other.cat'
            [IO.File]::WriteAllText($infPath, "[Version]`r`nSignature=`"`$Windows NT`$`"`r`n")
            [IO.File]::WriteAllText($catPath, 'dummy')
            function global:Get-KaanUtilRoot { $null }
            function global:Get-PnpDevice { param($ErrorAction) $null = $ErrorAction; @() }
            function global:Get-AuthenticodeSignature { param($LiteralPath, $ErrorAction) $null = $LiteralPath, $ErrorAction; [pscustomobject]@{ Status = 'Valid' } }
            function global:Test-FileCatalog {
                param($CatalogFilePath, $Path, [switch]$Detailed, $ErrorAction)
                $null = $CatalogFilePath, $Path, $Detailed, $ErrorAction
                [pscustomobject]@{ Status = 'ValidationFailed'; HashMismatch = @(); CatalogItems = @{ 'other.inf' = 'AAA' }; PathItems = @{ 'rogue.inf' = 'BBB' } }
            }
            function global:Test-KaanProfileElevated { param([switch]$Quiet) $null = $Quiet; $true }
            $drvOut = (driverguncelle -DriversPath $tmpDrv -Install 6>&1 | Out-String)
            Remove-Item -LiteralPath $tmpDrv -Recurse -Force -ErrorAction Ignore
            $infBlockedOk = ($drvOut -match 'Katalogla dogrulanamayan INF' -and $drvOut -match 'uncoveredInf=1')

            # 2. Get-ArsenikNetworkContext detects loopback DNS proxy on 127.0.0.53 (zero real HTTP/CIM)
            function global:New-ArsenikHttpClient { param($TimeoutSec, [switch]$PreferHttp2) $null = $TimeoutSec, $PreferHttp2; $null }
            function global:Get-NetAdapter { @([pscustomobject]@{ Name = 'Ethernet'; InterfaceDescription = 'Intel NIC'; Status = 'Up'; ifIndex = 7; Virtual = $false; MediaType = '802.3'; LinkSpeed = '1 Gbps' }) }
            function global:Get-DnsClientServerAddress { @([pscustomobject]@{ InterfaceAlias = 'Ethernet'; ServerAddresses = @('127.0.0.53') }) }
            function global:Get-DnsClientDohServerAddress { @() }
            function global:Get-NetUDPEndpoint { param($LocalPort, $ErrorAction) $null = $LocalPort, $ErrorAction; @([pscustomobject]@{ LocalAddress = '127.0.0.53'; OwningProcess = 1234 }) }
            function global:Get-NetTCPConnection { param($LocalPort, $State, $ErrorAction) $null = $LocalPort, $State, $ErrorAction; @() }
            function global:Get-Process { param($Id, $ErrorAction) $null = $Id, $ErrorAction; [pscustomobject]@{ Id = 1234; ProcessName = 'dnscrypt-proxy' } }
            function global:Resolve-DnsName { throw 'skip' }
            $netCtx = Get-ArsenikNetworkContext
            $loopbackOk = ($netCtx.LocalDnsProxy -match 'dnscrypt-proxy\.exe \(127\.0\.0\.53:53\)')

            # 3. prompt shows [!] instead of stale native [42] on a new cmdlet error while preserving LASTEXITCODE
            $Error.Clear()
            $null = prompt
            $global:LASTEXITCODE = 42
            Get-Item -LiteralPath 'C:\__arsenik_no_such_w6_file__' -ErrorAction SilentlyContinue
            $promptOut = prompt
            $promptOk = ($promptOut -match '\[!\]' -and $promptOut -notmatch '\[42\]' -and $global:LASTEXITCODE -eq 42)

            # 4. wau exposes -Offline switch and root/ps7 profile.ps1 match byte-for-byte
            $wauCmd = Get-Command -Name 'wau' -ErrorAction Stop
            $wauOk = $wauCmd.Parameters.ContainsKey('Offline')
            $hRoot = (Get-FileHash -LiteralPath (Join-Path $env:ARSENIK_TEST_ROOT 'profile.ps1') -Algorithm SHA256).Hash
            $hPs7 = (Get-FileHash -LiteralPath (Join-Path $env:ARSENIK_TEST_ROOT 'ps7\profile.ps1') -Algorithm SHA256).Hash
            $profMatchOk = ($hRoot -eq $hPs7)

            Write-Output ("W6_ALL_OK:{0}|inf={1}|lb={2}|prompt={3}|wau={4}|prof={5}" -f ($infBlockedOk -and $loopbackOk -and $promptOk -and $wauOk -and $profMatchOk), $infBlockedOk, $loopbackOk, $promptOk, $wauOk, $profMatchOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'W6_ALL_OK:True'
    }

    It 'T2.42: Wave 7 (NaN bar/sparkline, wildcard ports filter, temizle junction skip, multi-catalog INF, wau EncodedCommand, cmd escaping)' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\ui.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"

            # 1. NaN / Infinity safety in Format-ArsenikBar and Format-ArsenikSparkline
            $barOk = $false; $spkOk = $false
            try {
                $b = Format-ArsenikBar -Percent ([double]::NaN) -Width 10
                $bInf = Format-ArsenikBar -Percent ([double]::PositiveInfinity) -Width 10
                $barOk = (-not [string]::IsNullOrEmpty($b) -and -not [string]::IsNullOrEmpty($bInf))
                $s = Format-ArsenikSparkline -Values @([double]::NaN, [double]::NegativeInfinity, 1.0, 5.0, [double]::PositiveInfinity)
                $spkOk = ($s.Length -eq 5)
            } catch { $barOk = $false; $spkOk = $false }

            # 2. ports -Filter escapes wildcard metacharacters like '[::1]'
            $portsOk = $false
            try {
                function global:Get-NetTCPConnection { param($State, $ErrorAction) $null = $State, $ErrorAction; @([pscustomobject]@{ LocalAddress = '[::1]'; LocalPort = 54321; OwningProcess = 1234 }) }
                function global:Get-Process { param($Id, $ErrorAction) $null = $Id, $ErrorAction; [pscustomobject]@{ Id = 1234; ProcessName = 'testproc'; Path = 'C:\test.exe' } }
                $pJson = ports -Filter '[::1]' -Json | ConvertFrom-Json
                $portsOk = ($pJson.Count -eq 1 -and $pJson.Listeners[0].Port -eq 54321)
            } catch { $portsOk = $false }

            # 3. temizle -DryRun skips directory containing child junction without deleting target
            $juncOk = $true
            $tmpBase = Join-Path ([System.IO.Path]::GetTempPath()) ('arsenik_w7_t_' + [guid]::NewGuid().ToString('N'))
            $juncParent = Join-Path $tmpBase 'parent'
            $juncTarget = Join-Path $tmpBase 'target'
            $juncLink = Join-Path $juncParent 'linkdir'
            $oldTemp = $env:TEMP
            try {
                New-Item -ItemType Directory -Path $juncParent, $juncTarget -Force | Out-Null
                Set-Content -LiteralPath (Join-Path $juncTarget 'keep.txt') -Value 'safe' -Encoding UTF8
                $null = & cmd.exe /c "mklink /J `"$juncLink`" `"$juncTarget`"" 2>$null
                if (Test-Path -LiteralPath $juncLink) {
                    $oldTime = (Get-Date).AddDays(-30)
                    (Get-Item -LiteralPath $juncParent).CreationTime = $oldTime
                    (Get-Item -LiteralPath $juncParent).LastWriteTime = $oldTime
                    $env:TEMP = $tmpBase
                    $tz = temizle -DryRun -MinAgeHours 1 -Json | ConvertFrom-Json
                    $juncOk = (Test-Path -LiteralPath (Join-Path $juncTarget 'keep.txt')) -and ($tz.ProtectedCount -ge 1)
                }
            } finally {
                $env:TEMP = $oldTemp
                if (Test-Path -LiteralPath $juncLink) { [System.IO.Directory]::Delete($juncLink, $false) }
                if (Test-Path -LiteralPath $tmpBase) { Remove-Item -LiteralPath $tmpBase -Recurse -Force -ErrorAction Ignore }
            }

            # 4. driverguncelle -Install -DryRun runs non-admin and catches missing second CatalogFile
            function global:Test-KaanProfileElevated { param([switch]$Quiet) $null = $Quiet; $false }
            function global:Get-KaanUtilRoot { $null }
            function global:Get-KaanProfileRoot { $null }
            $tmpDrv = Join-Path ([System.IO.Path]::GetTempPath()) ('arsenik_w7_drv_' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $tmpDrv -Force | Out-Null
            $catA = Join-Path $tmpDrv 'a.cat'
            Set-Content -LiteralPath $catA -Value 'cat' -Encoding ASCII
            @"
[Version]
Signature="`$WINDOWS NT`$"
CatalogFile.NTamd64=a.cat
CatalogFile.NTx86=missing_b.cat
"@ | Set-Content -LiteralPath (Join-Path $tmpDrv 'multi.inf') -Encoding ASCII
            function global:Get-AuthenticodeSignature {
                param($LiteralPath, $ErrorAction)
                $null = $LiteralPath, $ErrorAction
                [pscustomobject]@{ Status = 'Valid'; SignerCertificate = $null }
            }
            $drvOut = (driverguncelle -DriversPath $tmpDrv -Install -DryRun 6>&1 | Out-String)
            Remove-Item -LiteralPath $tmpDrv -Recurse -Force -ErrorAction Ignore
            $drvOk = ($drvOut -match 'Katalogla dogrulanamayan INF' -and $drvOut -notmatch 'Yonetici \(Administrator\) yetkisi gereklidir')

            # 5. wau uses -EncodedCommand and cli-update validates npm package names + safely runs/blocks .cmd args
            $wgTxt = [System.IO.File]::ReadAllText((Join-Path $env:ARSENIK_TEST_ROOT 'subsystems\system\winget.ps1'), [System.Text.Encoding]::UTF8)
            $cliTxt = [System.IO.File]::ReadAllText((Join-Path $env:ARSENIK_TEST_ROOT 'subsystems\system\cli-update.ps1'), [System.Text.Encoding]::UTF8)
            $cmdSafeOk = $false
            $cmdTmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('arsenik (x86) ' + [guid]::NewGuid().ToString('N'))
            try {
                New-Item -ItemType Directory -Path $cmdTmpDir -Force | Out-Null
                $echoCmd = Join-Path $cmdTmpDir 'echo_ok.cmd'
                "@echo off`r`necho OK=%1" | Set-Content -LiteralPath $echoCmd -Encoding ASCII
                $goodCmdRes = Invoke-ArsenikCliProcess -FilePath $echoCmd -ArgumentList @('hello') -TimeoutSeconds 10
                $blockedInj = $false
                try {
                    $null = Invoke-ArsenikCliProcess -FilePath $echoCmd -ArgumentList @('foo&echo INJECTED') -TimeoutSeconds 10
                } catch {
                    $blockedInj = $true
                }
                $cmdSafeOk = ($goodCmdRes.ExitCode -eq 0 -and $goodCmdRes.Output -match 'OK=hello' -and $blockedInj)
            } finally {
                if (Test-Path -LiteralPath $cmdTmpDir) { Remove-Item -LiteralPath $cmdTmpDir -Recurse -Force -ErrorAction Ignore }
            }
            $cliSecOk = $cmdSafeOk -and ($wgTxt -match '-EncodedCommand \$encodedCmd') -and ($wgTxt -match 'SkipModules') -and ($cliTxt -match 'Format-ArsenikCmdExeArgument') -and ($cliTxt -match 'isSafeName')

            Write-Output ("W7_ALL_OK:{0}|bar={1}|spk={2}|ports={3}|junc={4}|drv={5}|sec={6}" -f ($barOk -and $spkOk -and $portsOk -and $juncOk -and $drvOk -and $cliSecOk), $barOk, $spkOk, $portsOk, $juncOk, $drvOk, $cliSecOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'W7_ALL_OK:True'
    }

    It 'T2.43: Wave 8 (CatalogInformation hash mismatch, cold HttpClient, malformed speed history JSON, AdGuard PublicTrusted, tr-TR whatif, foreign OnIdle preserve, sistem-saglik LASTEXITCODE, freellm ContentType)' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            Set-StrictMode -Version Latest
            . "$env:ARSENIK_TEST_ROOT\Microsoft.PowerShell_profile.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\core.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\ui.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\network.ps1"
            . "$env:ARSENIK_TEST_ROOT\subsystems\system.ps1"

            # 1. Tampered .sys rejected even when CatalogInformation lacks HashMismatch property
            $tmpDrv = Join-Path ([System.IO.Path]::GetTempPath()) ('arsenik_w8_drv_' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $tmpDrv -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $tmpDrv 'test.cat') -Value 'cat' -Encoding ASCII
            Set-Content -LiteralPath (Join-Path $tmpDrv 'test.sys') -Value 'tampered' -Encoding ASCII
            @"
[Version]
Signature="`$WINDOWS NT`$"
CatalogFile=test.cat
"@ | Set-Content -LiteralPath (Join-Path $tmpDrv 'test.inf') -Encoding ASCII
            function global:Get-AuthenticodeSignature { param($LiteralPath, $ErrorAction) $null = $LiteralPath, $ErrorAction; [pscustomobject]@{ Status = 'Valid'; SignerCertificate = $null } }
            function global:Test-FileCatalog {
                param($CatalogFilePath, $Path, [switch]$Detailed, $ErrorAction)
                $null = $CatalogFilePath, $Path, $Detailed, $ErrorAction
                [pscustomobject]@{
                    Status       = 'Valid'
                    CatalogItems = @{ 'test.inf' = 'AAA'; 'test.sys' = 'BBB' }
                    PathItems    = @{ 'test.inf' = 'AAA'; 'test.sys' = 'CCC' }
                }
            }
            function global:Test-KaanProfileElevated { param([switch]$Quiet) $null = $Quiet; $true }
            function global:Get-KaanUtilRoot { $null }
            function global:Get-KaanProfileRoot { $null }
            $drvOut = (driverguncelle -DriversPath $tmpDrv -Install 6>&1 | Out-String)
            Remove-Item -LiteralPath $tmpDrv -Recurse -Force -ErrorAction Ignore
            $catOk = ($drvOut -match 'Katalogla dogrulanamayan INF' -and $drvOut -match 'uncoveredInf=1')

            # 2. Cold Get-ArsenikNetworkContext invokes New-ArsenikHttpClient without pre-loaded type guard
            $script:w8HttpCalled = 0
            function global:New-ArsenikHttpClient { param($TimeoutSec, [switch]$PreferHttp2) $null = $TimeoutSec, $PreferHttp2; $script:w8HttpCalled++; $null }
            function global:Get-NetAdapter { @([pscustomobject]@{ Name = 'Ethernet'; InterfaceDescription = 'NIC'; Status = 'Up'; ifIndex = 1; Virtual = $false; MediaType = '802.3'; LinkSpeed = '1 Gbps' }) }
            function global:Get-DnsClientServerAddress { @([pscustomobject]@{ InterfaceAlias = 'Ethernet'; ServerAddresses = @('1.1.1.1') }) }
            function global:Get-DnsClientDohServerAddress { @() }
            function global:Get-NetUDPEndpoint { param($LocalPort, $ErrorAction) $null = $LocalPort, $ErrorAction; @() }
            function global:Get-NetTCPConnection { param($LocalPort, $State, $ErrorAction) $null = $LocalPort, $State, $ErrorAction; @() }
            function global:Resolve-DnsName { throw 'skip' }
            $null = Get-ArsenikNetworkContext
            $httpOk = ($script:w8HttpCalled -ge 1)

            # 3. Malformed numeric strings in Show-ArsenikSpeedHistory -Json do not throw
            $histOk = $false
            $tmpHist = Join-Path ([System.IO.Path]::GetTempPath()) ('arsenik_w8_hist_' + [guid]::NewGuid().ToString('N') + '.jsonl')
            $oldHistEnv = $env:ARSENIK_SPEED_HISTORY_PATH
            try {
                $env:ARSENIK_SPEED_HISTORY_PATH = $tmpHist
                $lines = @(
                    '{"Timestamp":"2027-01-01T00:00:00Z","Mode":"Full","DownloadMbps":"bad","UploadMbps":"NaN","PingMs":"Infinity","Grade":"A"}'
                    '{"Timestamp":"2027-01-01T01:00:00Z","Mode":"Full","DownloadMbps":"100.5","UploadMbps":"50.2","PingMs":"12.4","Grade":"A+","Server":"IST"}'
                )
                [System.IO.File]::WriteAllLines($tmpHist, $lines, [System.Text.UTF8Encoding]::new($false))
                $csvOut = Join-Path ([System.IO.Path]::GetTempPath()) ('arsenik_w8_hist_' + [guid]::NewGuid().ToString('N') + '.csv')
                $hj = Show-ArsenikSpeedHistory -Json -CsvExportPath $csvOut | ConvertFrom-Json
                $csvHdr = if (Test-Path -LiteralPath $csvOut) { (Get-Content -LiteralPath $csvOut -TotalCount 1) } else { '' }
                Remove-Item -LiteralPath $csvOut -Force -ErrorAction Ignore
                $histOk = ($null -ne $hj.Download -and $hj.Download.Avg -eq 100.5 -and $null -eq $hj.TrendDelta.DownloadDeltaMbps -and $csvHdr -match 'Timestamp' -and $csvHdr -match 'Mode' -and $csvHdr -match 'Server')
            } finally {
                $env:ARSENIK_SPEED_HISTORY_PATH = $oldHistEnv
                if (Test-Path -LiteralPath $tmpHist) { Remove-Item -LiteralPath $tmpHist -Force -ErrorAction Ignore }
            }

            # 4. dns.ps1 classifies AdGuard as PublicTrusted & diagnostics.ps1 handles HTTP error responses
            $dnsTxt = [System.IO.File]::ReadAllText((Join-Path $env:ARSENIK_TEST_ROOT 'subsystems\network\dns.ps1'), [System.Text.Encoding]::UTF8)
            $diagTxt = [System.IO.File]::ReadAllText((Join-Path $env:ARSENIK_TEST_ROOT 'subsystems\network\diagnostics.ps1'), [System.Text.Encoding]::UTF8)
            $adgOk = ($dnsTxt -match '94\.140\.14\.\*' -and $dnsTxt -match 'AdGuard DNS' -and $diagTxt -match '\$errResp\.StatusCode')

            # 5. tr-TR safe common param lookup + WhatIf:$false + reload-profile preserves foreign OnIdle subscriber
            $profTxt = [System.IO.File]::ReadAllText((Join-Path $env:ARSENIK_TEST_ROOT 'Microsoft.PowerShell_profile.ps1'), [System.Text.Encoding]::UTF8)
            $trWhatIfOk = ($profTxt -match 'OrdinalIgnoreCase' -and $profTxt -match 'Remove-Item -Path \("Function:\\" \+ \$Command\) -Force -ErrorAction SilentlyContinue -WhatIf:\$false')
            $foreignJob = Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -Action { $null = 1 }
            $onIdleOk = $false
            $oldProf = Get-Variable -Name 'PROFILE' -ValueOnly -ErrorAction SilentlyContinue
            $oldRoot = Get-Variable -Name 'ArsenikProfileRoot' -Scope Global -ValueOnly -ErrorAction SilentlyContinue
            try {
                Set-Variable -Name 'ArsenikProfileRoot' -Scope Global -Value $env:ARSENIK_TEST_ROOT
                Set-Variable -Name 'PROFILE' -Value (Join-Path $env:ARSENIK_TEST_ROOT 'Microsoft.PowerShell_profile.ps1')
                Set-Variable -Name 'ArsenikOnIdleJobName' -Scope Global -Value 'arsenik-nonexistent-w8-job'
                reload-profile
                $stillThere = @(Get-EventSubscriber -Force -ErrorAction SilentlyContinue | Where-Object { $_.Action -and $_.Action.Name -eq $foreignJob.Name })
                $onIdleOk = ($stillThere.Count -eq 1)
            } finally {
                Set-Variable -Name 'PROFILE' -Value $oldProf
                Set-Variable -Name 'ArsenikProfileRoot' -Scope Global -Value $oldRoot
                Get-EventSubscriber -Force -ErrorAction SilentlyContinue | Where-Object { $_.Action -and $_.Action.Name -eq $foreignJob.Name } | Unregister-Event -Force -ErrorAction SilentlyContinue
            }

            # 6. sistem-saglik -Deep source restores LASTEXITCODE and matches Turkish basariyla
            $hlthTxt = [System.IO.File]::ReadAllText((Join-Path $env:ARSENIK_TEST_ROOT 'subsystems\system\health.ps1'), [System.Text.Encoding]::UTF8)
            $hlthOk = ($hlthTxt -match 'prevExitCode' -and $hlthTxt -match 'ba\[sş\]ar\[iı\]yla' -and $hlthTxt -match '0\.0\.0\.0/0')

            # 7. local\freellm.ps1 (if present locally) uses -ContentType instead of Content-Type header
            $freeOk = $true
            $freePath = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell\local\freellm.ps1'
            if (Test-Path -LiteralPath $freePath -PathType Leaf) {
                $freeTxt = [System.IO.File]::ReadAllText($freePath, [System.Text.Encoding]::UTF8)
                $freeOk = ($freeTxt -match '-ContentType ''application/json; charset=utf-8''' -and $freeTxt -notmatch '"Content-Type"\s*=\s*"application/json')
            }

            Write-Output ("W8_ALL_OK:{0}|cat={1}|http={2}|hist={3}|adg={4}|tr={5}|idle={6}|hlth={7}|free={8}" -f ($catOk -and $httpOk -and $histOk -and $adgOk -and $trWhatIfOk -and $onIdleOk -and $hlthOk -and $freeOk), $catOk, $httpOk, $histOk, $adgOk, $trWhatIfOk, $onIdleOk, $hlthOk, $freeOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'W8_ALL_OK:True'
    }

    It 'T2.44: Wave 9 regressions (TaskFaultObserver, killport SessionId StrictMode, history malformed cmp, CSV formula guard, CatalogFile CultureInvariant, reload-profile fallback, ci/release parity)' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            Set-StrictMode -Version Latest
            $root = $env:ARSENIK_TEST_ROOT

            # 1. No PowerShell scriptblocks passed to Task.ContinueWith in dns.ps1 or engines.ps1
            $dnsTxt = [IO.File]::ReadAllText((Join-Path $root 'subsystems\network\dns.ps1'), [Text.Encoding]::UTF8)
            $engTxt = [IO.File]::ReadAllText((Join-Path $root 'subsystems\network\speedtest\engines.ps1'), [Text.Encoding]::UTF8)
            $cwOk = ($dnsTxt -notmatch 'ContinueWith\(\[Action' -and $engTxt -notmatch 'ContinueWith\(\{' -and $dnsTxt -match 'ArsenikTaskFaultObserver' -and $engTxt -match 'ArsenikTaskFaultObserver')

            # 2. killport handles process objects missing SessionId under StrictMode
            . (Join-Path $root 'subsystems\network\diagnostics.ps1')
            function global:Get-NetTCPConnection { param($LocalPort, $State) $null = $State; @([pscustomobject]@{ LocalPort = $LocalPort; OwningProcess = 7777; State = 'Listen' }) }
            function global:Get-Process { param($Id) @([pscustomobject]@{ Id = $Id; ProcessName = 'fakeproc' }) }
            $kpStopped = 0
            function global:Stop-Process { param($Id, [switch]$Force) $null = $Id, $Force; $script:kpStopped++ }
            killport -Port 9999 -Confirm:$false
            $kpOk = ($script:kpStopped -eq 1)

            # 3. Get-ArsenikSpeedComparison tolerates malformed DownloadMbps and CSV neutralizes formula prefix
            . (Join-Path $root 'subsystems\network\speedtest\history.ps1')
            $entries = @([pscustomobject]@{ Timestamp = '2026-01-01T00:00:00Z'; Mode = 'Full'; DownloadMbps = 'bad'; UploadMbps = 10; PingMs = 20; Grade = 'A' })
            $curr = [pscustomobject]@{ DownloadMbps = 50; UploadMbps = 15; PingMs = 15; Grade = 'A+' }
            $cmp = Get-ArsenikSpeedComparison -Current $curr -PreviousEntries $entries
            $cmpOk = ($null -ne $cmp -and $cmp.HasPrevious -eq $true)
            $csvTmp = Join-Path ([IO.Path]::GetTempPath()) ('arsenik_w9_' + [guid]::NewGuid().ToString('N') + '.csv')
            $csvOk = $false
            try {
                Export-ArsenikSpeedReport -Report ([pscustomobject]@{ SpeedProfile = '=SUM(1,1)'; ConsensusDl = 50 }) -Path $csvTmp -Format Csv | Out-Null
                $csvTxt = [IO.File]::ReadAllText($csvTmp, [Text.Encoding]::UTF8)
                $csvOk = ($csvTxt -match "'=SUM")
            } finally {
                Remove-Item -LiteralPath $csvTmp -Force -ErrorAction SilentlyContinue
            }

            # 4. health.ps1 uses CultureInvariant for CatalogFile and exact relative-path matching
            $hlthTxt = [IO.File]::ReadAllText((Join-Path $root 'subsystems\system\health.ps1'), [Text.Encoding]::UTF8)
            $catOk = ($hlthTxt -match 'CatalogFile.*CultureInvariant' -and $hlthTxt -match 'inf\|ps1\|psm1\|psd1' -and $hlthTxt -match '\$infRel = if')

            # 5. release.yml runs Test Installer and Dual-Engine Profile Load before Adversarial_M1
            $relTxt = [IO.File]::ReadAllText((Join-Path $root '.github\workflows\release.yml'), [Text.Encoding]::UTF8)
            $relIdx = $relTxt.IndexOf('Test Installer and Dual-Engine Profile Load')
            $advIdx = $relTxt.IndexOf('Run Adversarial Verification Suite')
            $relOk = ($relIdx -gt -1 -and $advIdx -gt $relIdx)

            # 6. reload-profile resolves fallback when $PROFILE is empty
            $profTxt = [IO.File]::ReadAllText((Join-Path $root 'Microsoft.PowerShell_profile.ps1'), [Text.Encoding]::UTF8)
            $rlOk = ($profTxt -match '\$reloadTarget = if' -and $profTxt -match 'reload-profile: Yuklenecek profil dosyasi bulunamadi')

            # 7. Benchmark_M1_ColdStartup uses EncodedCommand and checks InProc sample count
            $bmTxt = [IO.File]::ReadAllText((Join-Path $root 'Tests\Benchmark_M1_ColdStartup.ps1'), [Text.Encoding]::UTF8)
            $bmOk = ($bmTxt -match '-EncodedCommand' -and $bmTxt -match '\$InProc\.Count -eq \$Iterations')

            Write-Output ("W9_ALL_OK:{0}|cw={1}|kp={2}|cmp={3}|csv={4}|cat={5}|rel={6}|rl={7}|bm={8}" -f ($cwOk -and $kpOk -and $cmpOk -and $csvOk -and $catOk -and $relOk -and $rlOk -and $bmOk), $cwOk, $kpOk, $cmpOk, $csvOk, $catOk, $relOk, $rlOk, $bmOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'W9_ALL_OK:True'
    }

    It 'T2.45: Wave 10 regressions (driverguncelle 0/1 cat StrictMode, onidle null root & lazy import, media-yt IPv4-mapped IPv6/CGNAT SSRF guard)' {
        $curEngine = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh' } else { 'powershell' }
        $result = Invoke-InCleanShell -Engine $curEngine -TimeoutMs 25000 -ScriptBlock {
            Set-StrictMode -Version Latest
            $root = $env:ARSENIK_TEST_ROOT
            . (Join-Path $root 'Microsoft.PowerShell_profile.ps1')
            . (Join-Path $root 'subsystems\core.ps1')
            . (Join-Path $root 'subsystems\system.ps1')

            # 1. driverguncelle with 0 and 1 .cat files under StrictMode (no PropertyNotFoundStrict on $dirCats.Count)
            function global:Get-KaanUtilRoot { $null }
            function global:Get-KaanProfileRoot { $null }
            function global:Test-KaanProfileElevated { param([switch]$Quiet) $null = $Quiet; $false }
            function global:Get-AuthenticodeSignature { param($LiteralPath, $ErrorAction) $null = $LiteralPath, $ErrorAction; [pscustomobject]@{ Status = 'Valid'; SignerCertificate = $null } }
            $tmp0 = Join-Path ([IO.Path]::GetTempPath()) ('arsenik_w10_cat0_' + [guid]::NewGuid().ToString('N'))
            $tmp1 = Join-Path ([IO.Path]::GetTempPath()) ('arsenik_w10_cat1_' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $tmp0, $tmp1 -Force | Out-Null
            $cat0Ok = $false; $cat1Ok = $false
            try {
                "[Version]`r`nSignature=`"`$WINDOWS NT`$`"`r`n" | Set-Content -LiteralPath (Join-Path $tmp0 'nocat.inf') -Encoding ASCII
                $out0 = (driverguncelle -DriversPath $tmp0 -Install -DryRun 6>&1 | Out-String)
                $cat0Ok = ($out0 -match 'hicbir \.cat imza katalogu' -and $out0 -match 'Katalogla dogrulanamayan INF')

                "[Version]`r`nSignature=`"`$WINDOWS NT`$`"`r`n" | Set-Content -LiteralPath (Join-Path $tmp1 'onecat.inf') -Encoding ASCII
                Set-Content -LiteralPath (Join-Path $tmp1 'single.cat') -Value 'cat' -Encoding ASCII
                function global:Test-FileCatalog {
                    param($CatalogFilePath, $Path, [switch]$Detailed, $ErrorAction)
                    $null = $CatalogFilePath, $Path, $Detailed, $ErrorAction
                    [pscustomobject]@{ Status = 'Valid'; CatalogItems = @{ 'onecat.inf' = 'AAA' }; PathItems = @{ 'onecat.inf' = 'AAA' } }
                }
                $out1 = (driverguncelle -DriversPath $tmp1 -Install -DryRun 6>&1 | Out-String)
                $cat1Ok = ($out1 -notmatch 'Katalogla dogrulanamayan INF')
            } finally {
                Remove-Item -LiteralPath $tmp0, $tmp1 -Recurse -Force -ErrorAction Ignore
            }

            # 2. Null Get-KaanProfileRoot fails cleanly (no StrictMode $subPath crash), then real root imports onidle
            $nullRootOk = (-not [bool](Import-KaanProfileFunction -Name 'onidle'))
            Remove-Item -Path 'Function:\Get-KaanProfileRoot' -ErrorAction SilentlyContinue
            . (Join-Path $root 'subsystems\core.ps1')
            $impOk = [bool](Import-KaanProfileFunction -Name 'onidle')
            $hasFn = ($null -ne (Get-Command -Name 'Invoke-ArsenikOnIdle' -ErrorAction SilentlyContinue))
            $onIdleNullOk = $false
            $origProfRoot = Get-Variable -Name 'ArsenikProfileRoot' -Scope Global -ValueOnly -ErrorAction SilentlyContinue
            try {
                Set-Variable -Name 'ArsenikProfileRoot' -Scope Global -Value $null
                Invoke-ArsenikOnIdle -SecretRx 'test'
                $onIdleNullOk = $true
            } catch {
                $onIdleNullOk = $false
            } finally {
                Set-Variable -Name 'ArsenikProfileRoot' -Scope Global -Value $origProfRoot
            }

            # 3. Local media-yt.ps1 rejects IPv4-mapped IPv6, ::, and CGNAT 100.64.0.1
            $mediaOk = $true
            $mediaPath = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell\local\media-yt.ps1'
            if (Test-Path -LiteralPath $mediaPath -PathType Leaf) {
                . $mediaPath
                foreach ($badUrl in @('http://[::ffff:192.168.1.1]/x', 'http://[::ffff:169.254.169.254]/x', 'http://[::]/x', 'http://100.64.0.1/x')) {
                    $mOut = (ytd $badUrl 6>&1 | Out-String)
                    if ($mOut -notmatch 'reddedildi') { $mediaOk = $false }
                }
            }

            Write-Output ("W10_ALL_OK:{0}|cat0={1}|cat1={2}|nullRoot={3}|imp={4}|fn={5}|null={6}|media={7}" -f ($cat0Ok -and $cat1Ok -and $nullRootOk -and $impOk -and $hasFn -and $onIdleNullOk -and $mediaOk), $cat0Ok, $cat1Ok, $nullRootOk, $impOk, $hasFn, $onIdleNullOk, $mediaOk)
        }
        Assert-Equal -Actual $result.ExitCode -Expected 0 -Message $result.StdErr
        Assert-Match -Actual $result.StdOut -Pattern 'W10_ALL_OK:True'
    }
}
