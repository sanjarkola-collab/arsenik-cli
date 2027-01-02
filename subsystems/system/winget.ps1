# ==============================================================================
#  ARSENIK CLI - SYSTEM / WINGET & WAU
# ==============================================================================

# ==============================================================================
#  GUNCELLE: HIZLI WINGET VE EKOSISTEM GUNCELLEME (ARSENIK ENGINE v2)
# ==============================================================================
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name kept for backward compatibility.')]
param()

function global:Remove-ArsenikAnsiAndSpinner {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$Text,
        [switch]$KeepCarriageReturnLines
    )
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $clean = if ($Text.IndexOf([char]27) -ge 0) {
        [regex]::Replace($Text, '(?:\x1B\[[0-?]*[ -/]*[@-~]|\x1B\][^\x07]*(?:\x07|\x1B\\)|\x1B[@-_])', '')
    } else {
        $Text
    }
    if (-not $KeepCarriageReturnLines -and $clean.IndexOf([char]13) -ge 0) {
        $clean = [regex]::Replace($clean, '(?m)^[^\n]*\r(?!\n)', '')
    }
    return $clean
}

function global:Format-ArsenikCliArgument {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()]
        [string]$Value
    )
    if ([string]::IsNullOrEmpty($Value)) { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }
    $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    return ('"' + $escaped + '"')
}

function global:Test-ArsenikUserPortablePackage {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [string]$PackageId
    )
    if ([string]::IsNullOrWhiteSpace($PackageId) -or [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        return $false
    }
    $userPkgRoot = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (-not (Test-Path -LiteralPath $userPkgRoot -PathType Container)) {
        return $false
    }
    $filter = $PackageId + '_*'
    $userMatches = @(Get-ChildItem -LiteralPath $userPkgRoot -Filter $filter -Directory -ErrorAction SilentlyContinue)
    if ($userMatches.Count -eq 0) {
        return $false
    }
    if (-not [string]::IsNullOrWhiteSpace($env:ProgramFiles)) {
        $machinePkgRoot = Join-Path $env:ProgramFiles 'WinGet\Packages'
        if (Test-Path -LiteralPath $machinePkgRoot -PathType Container) {
            $machineMatches = @(Get-ChildItem -LiteralPath $machinePkgRoot -Filter $filter -Directory -ErrorAction SilentlyContinue)
            if ($machineMatches.Count -gt 0) {
                return $false
            }
        }
    }
    return $true
}

function global:Get-ArsenikWingetUpgradeList {
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseOutputTypeCorrectly', '', Justification = 'Return type includes dynamic/nullable/composite PowerShell values.')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$WingetExe,
        [switch]$IncludeUnknown,
        [string]$Source,
        [int]$TimeoutSeconds = 120
    )

    $scanArgs = @('upgrade', '--locale', 'en-US', '--accept-source-agreements')
    if (-not [string]::IsNullOrWhiteSpace($Source)) { $scanArgs += @('--source', $Source) }
    if ($IncludeUnknown) { $scanArgs += '--include-unknown' }

    $scanProc = Invoke-ArsenikCliProcess -FilePath $WingetExe -ArgumentList $scanArgs -TimeoutSeconds $TimeoutSeconds
    $cleanOutput = Remove-ArsenikAnsiAndSpinner -Text $scanProc.Output
    $lines = $cleanOutput -split "`r?`n"
    $sepIdx = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^-{20,}') { $sepIdx = $i; break }
    }

    $adminPackages = @(
        'Docker.DockerDesktop', 'Oracle.JavaRuntimeEnvironment', 'Proton.ProtonVPN',
        'Microsoft.PowerToys', 'Git.Git', 'Postman.Postman', 'Node.js', 'OpenJS.NodeJS',
        'Python.Launcher', 'Google.Chrome'
    )

    # Detect running processes that commonly lock upgrades
    $runningNames = @{}
    try {
        foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
            if ($p.ProcessName) { $runningNames[$p.ProcessName.ToLowerInvariant()] = $true }
        }
    } catch { $null = $_ }

    $processHints = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $rawHints = @{
        'Google.Chrome'            = @('chrome')
        'Microsoft.VisualStudioCode' = @('code')
        'Discord.Discord'          = @('discord')
        'Docker.DockerDesktop'     = @('docker desktop', 'com.docker.backend')
        'Microsoft.PowerToys'      = @('powertoys')
        'Microsoft.Edge'           = @('msedge')
        'Mozilla.Firefox'          = @('firefox')
        'Postman.Postman'          = @('postman')
        'Telegram.TelegramDesktop' = @('telegram')
        'WhatsApp.WhatsApp'        = @('whatsapp')
    }
    foreach ($hk in $rawHints.Keys) { $processHints[$hk] = $rawHints[$hk] }

    $packages = [System.Collections.Generic.List[PSCustomObject]]::new()
    $rawItems = [System.Collections.Generic.List[PSCustomObject]]::new()

    if ($sepIdx -gt 0) {
        $rxOptsCI = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
        $header = $lines[$sepIdx - 1]
        $hdrMatch = [regex]::Match($header, '^(?<NameCol>(?:Name|Ad|Isim)\s+)(?<IdCol>(?:Id|Kimlik|Tanitici)\s+)(?<VerCol>(?:Version|Surum)\s+)(?<AvailCol>(?:Available|Kullanilabilir)\s*)', $rxOptsCI)
        if (-not $hdrMatch.Success) {
            $hdrMatch = [regex]::Match($header, '^(?<NameCol>\S+\s+)(?<IdCol>\S+\s+)(?<VerCol>\S+\s+)(?<AvailCol>\S+\s*)', $rxOptsCI)
        }
        if ($hdrMatch.Success) {
            $nameWidth = $hdrMatch.Groups['NameCol'].Value.Length
            $idWidth   = $hdrMatch.Groups['IdCol'].Value.Length
            $verWidth  = $hdrMatch.Groups['VerCol'].Value.Length
            $rowPattern = "^(?<Name>.{0,$nameWidth})(?<Id>.{0,$idWidth})(?<Ver>.{0,$verWidth})(?<Avail>.*)$"
            for ($i = $sepIdx + 1; $i -lt $lines.Count; $i++) {
                $line = $lines[$i]
                if ([string]::IsNullOrWhiteSpace($line) -or [regex]::IsMatch($line, '^\d+\s+(?:upgrades available|yukseltme var|guncellestirme kullanilabilir|paket)', $rxOptsCI)) { break }
                if ($line -match $rowPattern) {
                    $pName = $Matches['Name'].Trim()
                    $packageId = $Matches['Id'].Trim()
                    $pVer = $Matches['Ver'].Trim()
                    $pAvail = ($Matches['Avail'].Trim() -split '\s{2,}')[0].Trim()
                    if (-not [string]::IsNullOrWhiteSpace($packageId) -and $packageId -notin @('Id', 'Kimlik', 'Tanitici')) {
                        $rawItems.Add([PSCustomObject]@{ Name = $pName; Id = $packageId; Current = $pVer; Available = $pAvail })
                    }
                }
            }
        }
        if ($rawItems.Count -eq 0) {
            for ($i = $sepIdx + 1; $i -lt $lines.Count; $i++) {
                $line = $lines[$i]
                if ([string]::IsNullOrWhiteSpace($line) -or [regex]::IsMatch($line, '^\d+\s+(?:upgrades available|yukseltme var|guncellestirme kullanilabilir|paket)', $rxOptsCI)) { break }
                if ($line -cmatch '^\s*(?<Name>.+?)\s{2,}(?<Id>[A-Za-z0-9_\-\.\\]+)\s{2,}(?<Ver>\S+)\s{2,}(?<Avail>\S+)') {
                    $pName = $Matches['Name'].Trim()
                    $packageId = $Matches['Id'].Trim()
                    $pVer = $Matches['Ver'].Trim()
                    $pAvail = $Matches['Avail'].Trim()
                    if (-not [string]::IsNullOrWhiteSpace($packageId) -and $packageId -notin @('Id', 'Kimlik', 'Tanitici')) {
                        $rawItems.Add([PSCustomObject]@{ Name = $pName; Id = $packageId; Current = $pVer; Available = $pAvail })
                    }
                }
            }
        }
    }

    $idx = 0
    foreach ($item in $rawItems) {
        $idx++
        $isUserPortable = Test-ArsenikUserPortablePackage -PackageId $item.Id
        $reqAdmin = (-not $isUserPortable) -and (($item.Id -in $adminPackages) -or [regex]::IsMatch([string]$item.Id, 'Docker|VPN|Runtime|Oracle|Java|System|Driver|Postman|PowerToys', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant))
        $hasConflict = $false
        if ($processHints.ContainsKey($item.Id)) {
            foreach ($procName in $processHints[$item.Id]) {
                if ($runningNames.ContainsKey($procName)) { $hasConflict = $true; break }
            }
        }
        $packages.Add([PSCustomObject]@{
            Index           = $idx
            Name            = $item.Name
            Id              = $item.Id
            Current         = $item.Current
            Available       = $item.Available
            RequiresAdmin   = $reqAdmin
            IsUserPortable  = $isUserPortable
            RunningConflict = $hasConflict
        })
    }

    return ,$packages
}
Set-Alias -Name 'Get-ArsenikWingetUpgrades' -Value 'Get-ArsenikWingetUpgradeList' -Scope Global -ErrorAction SilentlyContinue

function global:Invoke-ArsenikWingetUpgrade {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$WingetExe,
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$Package,
        [switch]$Silent,
        [switch]$Force,
        [string]$Source,
        [switch]$IsAdmin,
        [int]$TimeoutSeconds = 180
    )

    $effectiveIsAdmin = if ($PSBoundParameters.ContainsKey('IsAdmin')) { [bool]$IsAdmin } else { [bool](Test-KaanProfileElevated -Quiet) }
    $isUserPortable = if ($null -ne $Package.PSObject.Properties['IsUserPortable']) {
        [bool]$Package.IsUserPortable
    } else {
        Test-ArsenikUserPortablePackage -PackageId ([string]$Package.Id)
    }

    # Note: Do NOT pass --scope user when de-elevated; non-elevated user context targets user-portable packages natively.
    $upArgs = @('upgrade', '--id', $Package.Id, '--exact', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if (-not [string]::IsNullOrWhiteSpace($Source)) { $upArgs += @('--source', $Source) }
    if ($Silent) { $upArgs += '--silent' }
    if ($Force)  { $upArgs += '--force' }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $attempt = 0
    $maxAttempts = 2
    $procRes = $null
    $isLock = $false
    $deElevateTried = $false
    $usedDeElevation = $false
    $code = -1
    $cleanLog = ''

    $invokeRunner = {
        param([bool]$UseDeElevated)
        if ($UseDeElevated) {
            return (Invoke-ArsenikDeElevatedCliProcess -FilePath $WingetExe -ArgumentList $upArgs -TimeoutSeconds $TimeoutSeconds)
        }
        return (Invoke-ArsenikCliProcess -FilePath $WingetExe -ArgumentList $upArgs -TimeoutSeconds $TimeoutSeconds)
    }

    do {
        $attempt++
        if ($attempt -gt 1) {
            Start-Sleep -Seconds 2
        }
        $runDeElevated = $deElevateTried -or ($effectiveIsAdmin -and $isUserPortable)
        if ($runDeElevated) { $deElevateTried = $true }
        $procRes = & $invokeRunner $runDeElevated
        $code = $procRes.ExitCode
        $cleanLog = Remove-ArsenikAnsiAndSpinner -Text $procRes.CombinedLog

        $rxCI = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
        if ((-not $procRes.TimedOut) -and ($code -eq -1978335107 -or [regex]::IsMatch($cleanLog, '0x8A15007D|ADMIN_CONTEXT_ACTION_PROHIBITED', $rxCI)) -and $effectiveIsAdmin -and -not $deElevateTried) {
            $deElevateTried = $true
            $runDeElevated = $true
            $procRes = & $invokeRunner $true
            $code = $procRes.ExitCode
            $cleanLog = Remove-ArsenikAnsiAndSpinner -Text $procRes.CombinedLog
        }

        if ($runDeElevated -and ($code -in @(0, 3010, -1978335189))) {
            $usedDeElevation = $true
        }

        $isLock = (-not $procRes.TimedOut) -and ($code -eq -1978335164 -or $code -eq 1618 -or [regex]::IsMatch($cleanLog, '0x8A150044|another installation|\b1618\b', $rxCI))
    } while ($isLock -and $attempt -lt $maxAttempts)

    $sw.Stop()
    $durationSec = [math]::Round($sw.Elapsed.TotalSeconds, 1)

    $downloadMB = [double]0.0
    $sizeText = Remove-ArsenikAnsiAndSpinner -Text $procRes.CombinedLog -KeepCarriageReturnLines
    foreach ($logLine in ($sizeText -split "`r`n|`r|`n")) {
        if ($logLine -match '(\d+(?:\.\d+)?)\s*(MB|KB|GB)') {
            $val = [double]$Matches[1]
            $unit = $Matches[2].ToUpperInvariant()
            $mb = switch ($unit) {
                'KB' { $val / 1024.0 }
                'GB' { $val * 1024.0 }
                default { $val }
            }
            if ($mb -gt $downloadMB) { $downloadMB = [Math]::Round($mb, 2) }
        }
    }

    $rebootRequired = ($code -eq 3010)

    if ($procRes.TimedOut) {
        $isSuccess = $false
        $statusName = 'Zaman Asimi'
        $reason = "Zaman asimi (${TimeoutSeconds}s sure doldu)"
    } elseif ($code -in @(0, 3010, -1978335189)) {
        $isSuccess = $true
        $statusName = 'Basarili'
        $reason = if ($rebootRequired) { 'Basarili (Yeniden baslatma gerekli)' } elseif ($code -eq -1978335189) { 'Zaten guncel' } else { 'Basarili' }
    } else {
        $isSuccess = $false
        $statusName = 'Basarisiz'
        $rxCI = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
        if ($code -eq -1978335107 -or [regex]::IsMatch($cleanLog, '0x8A15007D|ADMIN_CONTEXT_ACTION_PROHIBITED', $rxCI)) {
            $reason = 'Yonetici oturumunda kullanici-kapsamli (portable) paket guncellenemiyor; standart (Admin olmayan) terminalde calistirin (0x8A15007D)'
        } elseif ($code -eq 1618 -or $cleanLog -match '\b1618\b') {
            $reason = 'MSI yukleyici mesgul / baska kurulum suruyor (1618)'
        } elseif ($isLock) {
            $reason = 'Kaynak kilitli / baska kurulum suruyor (0x8A150044)'
        } elseif ($code -eq -1978335231 -or [regex]::IsMatch($cleanLog, '0x8A150001', $rxCI)) {
            $reason = 'WinGet dahili hatasi (0x8A150001)'
        } elseif ($code -eq -1978335217 -or [regex]::IsMatch($cleanLog, '0x8A15000F', $rxCI)) {
            $reason = 'Kaynak verisi eksik veya bulunamadi (0x8A15000F)'
        } elseif ($code -eq -1978335138 -or [regex]::IsMatch($cleanLog, '0x8A15005E', $rxCI)) {
            $reason = 'Kaynak veya sertifika uyusmazligi (0x8A15005E)'
        } elseif ($code -eq -2147024891 -or [regex]::IsMatch($cleanLog, '0x80070005|Access is denied|Erisim engellendi', $rxCI)) {
            $reason = 'Yonetici yetkisi gerekiyor (0x80070005)'
        } elseif ([regex]::IsMatch($cleanLog, 'running|close|calisiyor', $rxCI)) {
            $reason = 'Uygulama arka planda calisiyor'
        } elseif ([regex]::IsMatch($cleanLog, 'hash|checksum', $rxCI)) {
            $reason = 'Indirme karmasi (Hash) uyusmazligi'
        } elseif ([regex]::IsMatch($cleanLog, 'pinned|sabitlenmis', $rxCI)) {
            $reason = 'Paket sabitlenmis (Pinned)'
        } else {
            $reason = "Kurulum hatasi (Cikis kodu: $code)"
        }
    }

    return [PSCustomObject]@{
        Name           = $Package.Name
        Id             = $Package.Id
        Current        = $Package.Current
        Available      = $Package.Available
        Success        = $isSuccess
        RebootRequired = $rebootRequired
        DeElevated     = $usedDeElevation
        ExitCode       = $code
        Status         = $statusName
        SizeMB         = $downloadMB
        DurationSec    = $durationSec
        Note           = $reason
    }
}

function global:guncelle {
    <#
    .SYNOPSIS
        Akilli, dayanikli ve seffaf Winget/Sistem guncelleme motoru (Arsenik Engine v2).
    .DESCRIPTION
        Kullanilabilir guncellemeleri tarar, calisan surec cakismalarini ve admin gereksinimini
        isaretler, her paketi izole sekilde gunceller (gecici kilitlerde otomatik 1 retry,
        yonetici oturumunda kullanici-kapsamli paketler icin otomatik de-elevation),
        sonuclari TrueColor HUD olarak sunar ve update_history.jsonl dosyasina kaydeder.
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Position = 0)]
        [string]$Id,
        [string[]]$Exclude = @(),
        [switch]$Silent,
        [switch]$Auto,
        [switch]$IncludeUnknown,
        [switch]$Full,
        [switch]$DryRun,
        [switch]$Force,
        [switch]$ListOnly,
        [switch]$Kapat,
        [switch]$PassThru,
        [string]$Source,
        [switch]$RefreshSources,
        [switch]$SkipModules,
        [switch]$SkipGitSync,
        [ValidateRange(30, 900)]
        [int]$TimeoutSeconds = 180
    )

    $isSimulation = ($PSBoundParameters.ContainsKey('WhatIf') -and $PSBoundParameters['WhatIf']) -or $WhatIfPreference -or $DryRun
    $t = $global:ArsenikTheme
    $runSw = [System.Diagnostics.Stopwatch]::StartNew()

    $newSummary = {
        param(
            [bool]$Ok = $true,
            [int]$Tot = 0,
            [int]$Succ = 0,
            [int]$Fail = 0,
            [double]$DlMB = 0.0,
            [int]$DeElev = 0,
            [string[]]$FailIds = @(),
            [object[]]$ResList = @()
        )
        return [PSCustomObject]@{
            Success         = $Ok
            Total           = $Tot
            Succeeded       = $Succ
            Failed          = $Fail
            DownloadedMB    = [math]::Round($DlMB, 2)
            DeElevatedCount = $DeElev
            FailedIds       = @($FailIds)
            Results         = @($ResList)
        }
    }

    $executiveReport = [System.Collections.Generic.List[PSCustomObject]]::new()
    if ($Full) {
        Write-ArsenikBanner -Title 'GUNCELLE-FULL | 4-Katmanli Ekosistem Guncelleme Motoru' -Subtitle 'Tier 1: Winget  |  Tier 2: CLI  |  Tier 3: Suruculer  |  Tier 4: Sistem' -Accent 'Cyan'
        Write-ArsenikSection -Title 'TIER 1/4 : UYGULAMA PAKETLERI (WINGET)' -Accent 'Cyan'
    } else {
        Write-ArsenikBanner -Title 'ARSENIK GUNCELLE | Winget Paket Yonetim Motoru' -Subtitle $(if ($isSimulation) { 'DryRun / WhatIf Simulasyon Modu' } else { 'Izole Paket Kurulumu & Otomatik Kilit Korumasi' }) -Accent 'Cyan'
    }

    $isAdmin = Test-KaanProfileElevated -Quiet

    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $winget) {
        Write-Host ("  {0} winget.exe bulunamadi. App Installer'i Microsoft Store'dan guncelleyin." -f (Format-ArsenikBadge -Text 'HATA' -Level 'Err'))
        if ($PassThru) { return (& $newSummary -Ok $false) }
        return
    }
    $wingetExe = if (-not [string]::IsNullOrWhiteSpace([string]$winget.Source)) { [string]$winget.Source } else { [string]$winget.Name }

    if ($RefreshSources) {
        if ($isSimulation) {
            Write-Host ("  {0} Kaynak yenileme (winget source update) simulasyon geregi atlandi." -f (Format-ArsenikBadge -Text 'SIM' -Level 'Sim'))
        } else {
            Write-Host "  * Winget kaynaklari yenileniyor (winget source update)..." -ForegroundColor Cyan
            $null = Invoke-ArsenikCliProcess -FilePath $wingetExe -ArgumentList @('source', 'update') -TimeoutSeconds 60
        }
    }

    Write-Host "  * Winget guncellemeleri taraniyor..." -ForegroundColor Cyan
    $scanTimeout = if ($isSimulation) { 6 } else { [math]::Min($TimeoutSeconds, 120) }
    $packages = @(Get-ArsenikWingetUpgradeList -WingetExe $wingetExe -IncludeUnknown:$IncludeUnknown -Source $Source -TimeoutSeconds $scanTimeout | ForEach-Object { $_ })

    if (-not [string]::IsNullOrWhiteSpace($Id)) {
        $escId = [System.Management.Automation.WildcardPattern]::Escape($Id)
        $idPattern = [System.Management.Automation.WildcardPattern]::new("*$escId*", [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
        $eslesen = @($packages | Where-Object { $idPattern.IsMatch([string]$_.Id) -or $idPattern.IsMatch([string]$_.Name) })
        $packages = [System.Collections.Generic.List[PSCustomObject]]::new()
        foreach ($e in $eslesen) { $packages.Add($e) | Out-Null }
        if ($packages.Count -eq 0) {
            Write-Host ("  {0} '{1}' ile eslesen guncellenebilir paket bulunamadi." -f (Format-ArsenikBadge -Text 'BOS' -Level 'Warn'), $Id)
            if ($PassThru) { return (& $newSummary -Ok $true) }
            return
        }
    }

    if ($Exclude -and $Exclude.Count -gt 0 -and $packages.Count -gt 0) {
        $expandedExclude = @($Exclude | ForEach-Object { ([string]$_) -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $kept = [System.Collections.Generic.List[PSCustomObject]]::new()
        foreach ($p in $packages) {
            $skip = $false
            foreach ($ex in $expandedExclude) {
                $escEx = [System.Management.Automation.WildcardPattern]::Escape($ex)
                $exPat = [System.Management.Automation.WildcardPattern]::new("*$escEx*", [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
                if ($exPat.IsMatch([string]$p.Id) -or $exPat.IsMatch([string]$p.Name)) { $skip = $true; break }
            }
            if (-not $skip) { $kept.Add($p) | Out-Null }
        }
        $packages = $kept
    }

    $hasAdminPackage = $false
    $hasUserPortablePackage = $false
    if ($packages.Count -eq 0) {
        Write-Host ("  {0} Guncellenecek yeni Winget paketi bulunamadi. Tum programlar guncel!" -f (Format-ArsenikBadge -Text 'OK' -Level 'OK'))
        if ($Full) {
            $executiveReport.Add([PSCustomObject]@{
                Tier       = '[Tier 1: Apps]'
                Component  = 'Winget Packages'
                Status     = 'Guncel'
                Action     = 'Tum uygulamalar guncel'
                Diagnostic = 'Basarili'
            })
        } else {
            if ($Kapat -and -not $isSimulation -and -not $ListOnly -and $PSCmdlet.ShouldProcess($env:COMPUTERNAME, '60 saniye icinde bilgisayari kapat')) {
                Write-Host "`n  [GUNCELLE-KAPAT] Tum programlar zaten guncel. Sistem 60 saniye icinde kapatiliyor..." -ForegroundColor Green
                Write-Host "  (Kapatmayi iptal etmek icin: 'iptalkapat')`n" -ForegroundColor DarkGray
                $shutdownExe = Join-Path $env:SystemRoot 'System32\shutdown.exe'
                & $shutdownExe /s /t 60 /c "Guncelleme tamamlandi. Sistem guvenli sekilde kapatiliyor."
            }
            if ($PassThru) { return (& $newSummary -Ok $true) }
            return
        }
    } else {
        Write-Host ("`n  {0} {1} guncellenebilir paket bulundu:`n" -f (Format-ArsenikBadge -Text 'BULUNDU' -Level 'Info'), $packages.Count)
        Write-Host ("  {0}{1,-3} {2,-28} {3,-30} {4,-24} {5}{6}" -f $t.Amber, '#', 'Paket Adi', 'Paket ID', 'Surum (Mevcut -> Yeni)', 'Durum / Yetki', $t.Reset)
        $wgGlyphs = (Get-Variable -Name 'ArsenikGlyphs' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
        $wgRule = if ($wgGlyphs -and $wgGlyphs.H) { [string]$wgGlyphs.H } else { '-' }
        Write-Host ("  {0}{1}{2}" -f $t.Muted, ($wgRule * 98), $t.Reset)

        foreach ($p in $packages) {
            if ($p.RequiresAdmin) { $hasAdminPackage = $true }
            if ($p.IsUserPortable) { $hasUserPortablePackage = $true }
            $pShort  = Format-ArsenikTruncate -Text $p.Name -MaxLength 28
            $idShort = Format-ArsenikTruncate -Text $p.Id -MaxLength 30
            $verStr  = Format-ArsenikTruncate -Text ("{0} -> {1}" -f $p.Current, $p.Available) -MaxLength 24
            $badge   = if ($p.RunningConflict) { Format-ArsenikBadge -Text 'ACIK/UAC' -Level 'Warn' }
                       elseif ($p.RequiresAdmin) { Format-ArsenikBadge -Text 'ADMIN' -Level 'Warn' }
                       elseif ($p.IsUserPortable) { Format-ArsenikBadge -Text 'USER/PORTABLE' -Level 'OK' }
                       else { Format-ArsenikBadge -Text 'USER' -Level 'OK' }
            Write-Host ("  {0}{1,-3}{2} {3,-28} {4}{5,-30}{2} {6,-24} {7}" -f $t.Cyan, $p.Index, $t.Reset, $pShort, $t.Muted, $idShort, $verStr, $badge)
        }
        Write-Host ''

        if (-not $isAdmin -and $hasAdminPackage) {
            Write-Host ("  {0} UYARI: Standart oturumda UAC isteyen paketler takilabilir. (Yonetici icin: yukselt guncelle)" -f (Format-ArsenikBadge -Text 'INFO' -Level 'Warn')) -ForegroundColor Yellow
        }

        if ($ListOnly) {
            Write-Host ("  {0} Paketler listelendi, kurulum yapilmadi." -f (Format-ArsenikBadge -Text 'LIST' -Level 'Info'))
            if ($PassThru) { return (& $newSummary -Ok $true -Tot $packages.Count) }
            return
        }

        if ($isSimulation) {
            Write-Host ("  {0} Tarama tamamlandi, simulasyon geregi kurulum yapilmadi." -f (Format-ArsenikBadge -Text 'SIM' -Level 'Sim'))
            if ($Full) {
                foreach ($p in $packages) {
                    $executiveReport.Add([PSCustomObject]@{
                        Tier       = '[Tier 1: Apps]'
                        Component  = $p.Name
                        Status     = 'Simulasyon'
                        Action     = ("{0} -> {1}" -f $p.Current, $p.Available)
                        Diagnostic = 'Basarili'
                    })
                }
            } else {
                if ($PassThru) { return (& $newSummary -Ok $true -Tot $packages.Count) }
                return
            }
        }
    }

    $successCount = 0
    $failCount = 0
    $rebootCount = 0
    $deElevatedCount = 0
    $failedIds = [System.Collections.Generic.List[string]]::new()
    $totalDownloadedMB = [double]0.0
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()

    if (-not $isSimulation -and -not $ListOnly -and -not $PSCmdlet.ShouldProcess('Sistem paketleri (WinGet/CLI/Surucu/Sistem)', 'guncelle')) {
        if ($PassThru) { return (& $newSummary -Ok $true -Tot $packages.Count) }
        return
    }

    if (-not $isSimulation -and $packages.Count -gt 0) {
        $exClean = @($Exclude | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if (-not $Silent -and -not $Auto -and -not $Id -and -not $Kapat -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
            if (-not $isAdmin -and $hasAdminPackage) {
                Write-Host "  [!] Bazi paketler Yonetici (Admin/UAC) izni gerektirir; standart oturumda takilabilir." -ForegroundColor Yellow
            }
            Write-Host "  [T]umu  [S]ec (Orn: 1,3,5 veya isim)  [H]aric tut  [Y]ukselt (Admin)  [I]ptal" -ForegroundColor Cyan
            $secim = Read-Host "  Seciminiz [Varsayilan: T]"
            if ([string]::IsNullOrWhiteSpace($secim)) { $secim = 'T' }

            if ($secim -match '^[iI]') {
                Write-Host "  [X] Guncelleme kullanici tarafindan iptal edildi." -ForegroundColor DarkGray
                if ($PassThru) { return (& $newSummary -Ok $true) }
                return
            } elseif ($secim -match '^[yY]') {
                if ($hasUserPortablePackage) {
                    Write-Host "  [!] UYARI: Bekleyen paketler arasinda kullanici-kapsamli (USER/PORTABLE) paketler var; yukseltilen oturumda otomatik de-elevate edilerek kurulacaktir." -ForegroundColor Yellow
                }
                Write-Host "  -> Yonetici yetkileriyle yeni PowerShell oturumu aciliyor..." -ForegroundColor Green
                $upArgs = @()
                if ($Id) { $upArgs += @('-Id', $Id) }
                if ($Full) { $upArgs += '-Full' }
                if ($IncludeUnknown) { $upArgs += '-IncludeUnknown' }
                if ($Source) { $upArgs += @('-Source', $Source) }
                if ($RefreshSources) { $upArgs += '-RefreshSources' }
                if ($Force) { $upArgs += '-Force' }
                if ($Silent) { $upArgs += '-Silent' }
                if ($Kapat) { $upArgs += '-Kapat' }
                if ($SkipModules) { $upArgs += '-SkipModules' }
                if ($SkipGitSync) { $upArgs += '-SkipGitSync' }
                if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) { $upArgs += @('-TimeoutSeconds', [string]$TimeoutSeconds) }
                if ($exClean.Count -gt 0) {
                    $upArgs += @('-Exclude', ($exClean -join ','))
                }
                yukselt guncelle @upArgs
                if ($PassThru) { return (& $newSummary -Ok $true) }
                return
            } elseif ($secim -match '^[sS]') {
                $targetInput = Read-Host "  Secilecek Paket Numaralari (1,3) veya ID/Isim"
                if (-not [string]::IsNullOrWhiteSpace($targetInput)) {
                    $filt = @()
                    if ($targetInput -match '^\s*\d+(\s*,\s*\d+)*\s*$') {
                        $nums = @($targetInput -split ',' | ForEach-Object { [int]$_.Trim() })
                        $filt = @($packages | Where-Object { $_.Index -in $nums })
                    } else {
                        $escTarget = [System.Management.Automation.WildcardPattern]::Escape($targetInput)
                        $patt = [System.Management.Automation.WildcardPattern]::new("*$escTarget*", [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
                        $filt = @($packages | Where-Object { $patt.IsMatch([string]$_.Id) -or $patt.IsMatch([string]$_.Name) })
                    }
                    if ($filt.Count -gt 0) {
                        $packages = [System.Collections.Generic.List[PSCustomObject]]::new()
                        foreach ($f in $filt) { $packages.Add($f) | Out-Null }
                    } else {
                        Write-Host "  [!] Eslesen paket bulunamadi, islem iptal edildi." -ForegroundColor Yellow
                        if ($PassThru) { return (& $newSummary -Ok $true) }
                        return
                    }
                }
            } elseif ($secim -match '^[hH]') {
                $exInput = Read-Host "  Haric tutulacak Numara (1,2) veya ID/Isim"
                if (-not [string]::IsNullOrWhiteSpace($exInput)) {
                    $kept = [System.Collections.Generic.List[PSCustomObject]]::new()
                    if ($exInput -match '^\s*\d+(\s*,\s*\d+)*\s*$') {
                        $nums = @($exInput -split ',' | ForEach-Object { [int]$_.Trim() })
                        foreach ($p in $packages) { if ($p.Index -notin $nums) { $kept.Add($p) | Out-Null } }
                    } else {
                        $escExIn = [System.Management.Automation.WildcardPattern]::Escape($exInput)
                        $patt = [System.Management.Automation.WildcardPattern]::new("*$escExIn*", [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
                        foreach ($p in $packages) { if (-not $patt.IsMatch([string]$p.Id) -and -not $patt.IsMatch([string]$p.Name)) { $kept.Add($p) | Out-Null } }
                    }
                    $packages = $kept
                    if ($packages.Count -eq 0) {
                        Write-Host "  [!] Tum paketler haric tutuldu." -ForegroundColor DarkGray
                        if ($PassThru) { return (& $newSummary -Ok $true) }
                        return
                    }
                }
            }
        }

        $pkgIndex = 0
        foreach ($pkg in $packages) {
            $pkgIndex++
            Write-Host ("  [{0}/{1}] Guncelleniyor: {2} ({3} -> {4})..." -f $pkgIndex, $packages.Count, $pkg.Name, $pkg.Current, $pkg.Available) -ForegroundColor Cyan
            $res = Invoke-ArsenikWingetUpgrade -WingetExe $wingetExe -Package $pkg -Silent:$Silent -Force:$Force -Source $Source -IsAdmin:$isAdmin -TimeoutSeconds $TimeoutSeconds

            if ($res.Success) {
                $successCount++
                $totalDownloadedMB += $res.SizeMB
                if ($res.RebootRequired) { $rebootCount++ }
                if ($res.DeElevated) { $deElevatedCount++ }
                $sizeNote = if ($res.SizeMB -gt 0) { " | {0:N1} MB" -f $res.SizeMB } else { '' }
                $deNote = if ($res.DeElevated) { ' [DE-ELEVATED]' } else { '' }
                Write-Host ("     -> {0} {1}{2}{3} ({4}s)" -f (Format-ArsenikBadge -Text 'OK' -Level 'OK'), $res.Note, $deNote, $sizeNote, $res.DurationSec)
            } else {
                $failCount++
                $failedIds.Add([string]$pkg.Id)
                Write-Host ("     -> {0} {1} ({2}s)" -f (Format-ArsenikBadge -Text 'HATA' -Level 'Warn'), $res.Note, $res.DurationSec)
            }

            $results.Add($res)
            if ($Full) {
                $actionStr = if ($res.SizeMB -gt 0) { "{0:N1} MB ({1}s)" -f $res.SizeMB, $res.DurationSec } else { "Guncellendi ({0}s)" -f $res.DurationSec }
                $executiveReport.Add([PSCustomObject]@{
                    Tier       = '[Tier 1: Apps]'
                    Component  = $pkg.Name
                    Status     = $res.Status
                    Action     = $actionStr
                    Diagnostic = $res.Note
                })
            }
        }

        if ($successCount -gt 0) {
            if (-not (Test-Path 'Function:\Sync-ArsenikUserEnv')) {
                $envSyncScript = Join-Path (Get-KaanProfileRoot) 'profile.ps1'
                if ([System.IO.File]::Exists($envSyncScript)) { . $envSyncScript }
            }
            if (Test-Path 'Function:\Sync-ArsenikUserEnv') { Sync-ArsenikUserEnv }
        }
    }

    if ($Full) {
        Write-ArsenikSection -Title 'TIER 2/4 : GELISTIRICI & PAKET YONETICI CLI ARACLARI' -Accent 'Purple'
        $cliRes = @(cliguncelle -WhatIf:$isSimulation -Silent:$Silent -Force:$Force -IncludeModules:($Auto -and -not $SkipModules))
        if ($cliRes.Count -gt 0) {
            foreach ($c in $cliRes) {
                $executiveReport.Add([PSCustomObject]@{
                    Tier       = '[Tier 2: CLI]'
                    Component  = $c.Tool
                    Status     = $c.Status
                    Action     = $c.Action
                    Diagnostic = $c.Diagnostic
                })
            }
        }

        Write-ArsenikSection -Title 'TIER 3/4 : DONANIM & AYGIT SURUCULERI' -Accent 'Amber'
        try {
            driverguncelle -WhatIf:$isSimulation -Silent:$Silent -Force:$Force
            $executiveReport.Add([PSCustomObject]@{
                Tier       = '[Tier 3: Driver]'
                Component  = 'Windows PnP & Drivers'
                Status     = if ($isSimulation) { 'Simulasyon' } else { 'Basarili' }
                Action     = 'Donanim ve surucu sagligi tarandi'
                Diagnostic = 'Basarili'
            })
        } catch {
            $executiveReport.Add([PSCustomObject]@{
                Tier       = '[Tier 3: Driver]'
                Component  = 'Windows PnP & Drivers'
                Status     = 'Basarisiz'
                Action     = 'Surucu taramasi'
                Diagnostic = $_.Exception.Message
            })
        }

        Write-ArsenikSection -Title 'TIER 4/4 : SISTEM GUVENLIGI VE BAKIM' -Accent 'Green'
        if (Get-Command Update-MpSignature -ErrorAction SilentlyContinue) {
            Write-Host "  -> Microsoft Defender antivirus imzalari denetleniyor..." -ForegroundColor Yellow
            if (-not $isSimulation) {
                try {
                    Update-MpSignature -ErrorAction Stop
                    Write-Host ("     {0} Defender imzalari guncellendi." -f (Format-ArsenikBadge -Text 'OK' -Level 'OK'))
                    $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Defender Antivirus'; Status = 'Basarili'; Action = 'Update-MpSignature'; Diagnostic = 'Basarili' })
                } catch {
                    Write-Host ("     {0} Defender imzalari guncellenemedi: {1}" -f (Format-ArsenikBadge -Text 'HATA' -Level 'Err'), $_.Exception.Message)
                    $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Defender Antivirus'; Status = 'Basarisiz'; Action = 'Update-MpSignature'; Diagnostic = $_.Exception.Message })
                }
            } else {
                Write-Host ("     {0} Defender imza guncellemesi simule edildi." -f (Format-ArsenikBadge -Text 'SIM' -Level 'Sim'))
                $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Defender Antivirus'; Status = 'Simulasyon'; Action = 'Update-MpSignature'; Diagnostic = 'Basarili' })
            }
        }
        if (Get-Command wau -ErrorAction SilentlyContinue) {
            if (-not $isSimulation) {
                try {
                    wau -Scan
                    $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Windows Update (WAU)'; Status = 'Basarili'; Action = 'wau -Scan'; Diagnostic = 'Basarili' })
                } catch {
                    $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Windows Update (WAU)'; Status = 'Atlandi'; Action = 'wau -Scan'; Diagnostic = $_.Exception.Message })
                }
            } else {
                $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Windows Update (WAU)'; Status = 'Simulasyon'; Action = 'wau -Scan'; Diagnostic = 'Basarili' })
            }
        }
        if (-not $SkipGitSync) {
            $repoRoot = Get-KaanProfileRoot
            $gitCmd = Get-Command git.exe, git -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($gitCmd -and $repoRoot -and (Test-Path -LiteralPath (Join-Path $repoRoot '.git'))) {
                if ($isSimulation) {
                    $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Arsenik CLI (Git)'; Status = 'Simulasyon'; Action = 'git pull --ff-only'; Diagnostic = 'Basarili' })
                } else {
                    try {
                        $dirtyRes = Invoke-ArsenikCliProcess -FilePath $gitCmd.Source -ArgumentList @('-C', $repoRoot, 'status', '--porcelain') -TimeoutSeconds 10
                        $originRes = Invoke-ArsenikCliProcess -FilePath $gitCmd.Source -ArgumentList @('-C', $repoRoot, 'remote', 'get-url', 'origin') -TimeoutSeconds 10
                        if ($originRes.ExitCode -ne 0) {
                            $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Arsenik CLI (Git)'; Status = 'Atlandi'; Action = 'git pull --ff-only'; Diagnostic = 'origin remote yok' })
                        } elseif (-not [string]::IsNullOrWhiteSpace($dirtyRes.Output)) {
                            $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Arsenik CLI (Git)'; Status = 'Atlandi'; Action = 'git pull --ff-only'; Diagnostic = 'Yerel degisiklik mevcut' })
                        } else {
                            $pullRes = Invoke-ArsenikCliProcess -FilePath $gitCmd.Source -ArgumentList @('-C', $repoRoot, 'pull', '--ff-only') -TimeoutSeconds 20
                            if ($pullRes.ExitCode -eq 0) {
                                $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Arsenik CLI (Git)'; Status = 'Basarili'; Action = 'git pull --ff-only'; Diagnostic = 'Senkronize' })
                            } else {
                                $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Arsenik CLI (Git)'; Status = 'Basarisiz'; Action = 'git pull --ff-only'; Diagnostic = $pullRes.Diagnostic })
                            }
                        }
                    } catch {
                        $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Arsenik CLI (Git)'; Status = 'Basarisiz'; Action = 'git pull --ff-only'; Diagnostic = $_.Exception.Message })
                    }
                }
            }
        }

        Write-ArsenikBanner -Title 'ARSENIK 4-TIER EKOSISTEM GUNCELLEME RAPORU' -Accent 'Cyan' -Width 92
        Write-Host ("   {0,-17} {1,-22} {2,-13} {3,-24} {4}" -f 'Tier', 'Bilesen / Arac', 'Durum', 'Islem / Ayrinti', 'Teshis / Not') -ForegroundColor Gray
        $wgGlyphs2 = (Get-Variable -Name 'ArsenikGlyphs' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
        $wgRule2 = if ($wgGlyphs2 -and $wgGlyphs2.H) { [string]$wgGlyphs2.H } else { '-' }
        Write-Host ("  {0}" -f ($wgRule2 * 94)) -ForegroundColor DarkGray
        foreach ($item in $executiveReport) {
            $lvl = switch -Wildcard ($item.Status) {
                'Basarili'       { 'OK' }
                'Guncel'         { 'OK' }
                'Simulasyon'     { 'Sim' }
                'Atlandi'        { 'Skip' }
                'Kismi*'         { 'Warn' }
                'Tarama Siniri*' { 'Warn' }
                'Kilitli*'       { 'Warn' }
                '*Guncelleme*'   { 'Warn' }
                default          { 'Warn' }
            }
            $badge = Format-ArsenikBadge -Text $item.Status -Level $lvl
            Write-Host ("   {0,-17} {1,-22} {2} {3,-24} {4}" -f $item.Tier, (Format-ArsenikTruncate -Text $item.Component -MaxLength 22), $badge, (Format-ArsenikTruncate -Text $item.Action -MaxLength 24), (Format-ArsenikTruncate -Text $item.Diagnostic -MaxLength 28))
        }
        Write-Host ''

        # Tier 2-4 basarisizliklarini $failCount toplamina ekle (-Kapat, history ve -PassThru guvenligi)
        foreach ($er in $executiveReport) {
            if ($er.Tier -ne '[Tier 1: Apps]' -and ($er.Status -in @('Basarisiz', 'Zaman Asimi'))) {
                $failCount++
                $failedIds.Add("$($er.Tier) $($er.Component)")
            }
        }
    } else {
        $runSw.Stop()
        Write-ArsenikSection -Title 'GUNCELLEME OZET RAPORU' -Accent 'Cyan'
        Write-ArsenikKV -Key 'Taranan Paket'   -Value ([string]$packages.Count) -ValueColor 'White'
        Write-ArsenikKV -Key 'Basarili'        -Value ([string]$successCount)   -ValueColor 'Green'
        if ($deElevatedCount -gt 0) {
            Write-ArsenikKV -Key 'De-Elevated' -Value ([string]$deElevatedCount) -ValueColor 'Cyan'
        }
        Write-ArsenikKV -Key 'Basarisiz/Atla'  -Value ([string]$failCount)      -ValueColor $(if ($failCount -gt 0) { 'Amber' } else { 'Muted' })
        Write-ArsenikKV -Key 'Indirilen Veri'  -Value ("{0:N2} MB" -f $totalDownloadedMB) -ValueColor 'Cyan'
        Write-ArsenikKV -Key 'Toplam Sure'     -Value ("{0:N1} s" -f $runSw.Elapsed.TotalSeconds) -ValueColor 'Text'
        Write-ArsenikSectionEnd

        foreach ($r in $results) {
            $lvl = if ($r.Success) { 'OK' } elseif ($r.Status -eq 'Zaman Asimi') { 'Err' } else { 'Warn' }
            $sizeStr = if ($r.SizeMB -gt 0) { "{0,6:N1} MB" -f $r.SizeMB } else { "     -   " }
            Write-Host ("   {0} {1,-28} | {2} | {3,5:N1}s | {4}" -f (Format-ArsenikBadge -Text $r.Status -Level $lvl), (Format-ArsenikTruncate -Text $r.Name -MaxLength 28), $sizeStr, $r.DurationSec, $r.Note)
        }
        Write-Host ''
    }

    if ($rebootCount -gt 0) {
        Write-Host ("  {0} {1} paket kurulumun tamamlanmasi icin yeniden baslatma (Reboot) gerektiriyor!" -f (Format-ArsenikBadge -Text 'REBOOT' -Level 'Warn'), $rebootCount)
    }

    # Append summary to update_history.jsonl on real runs
    if (-not $isSimulation -and -not $ListOnly -and $results.Count -gt 0) {
        try {
            $histDir = Join-Path (Get-KaanProfileRoot) 'data'
            if (-not [System.IO.Directory]::Exists($histDir)) { $null = New-Item -Path $histDir -ItemType Directory -Force }
            $histFile = Join-Path $histDir 'update_history.jsonl'
            $rec = [pscustomobject]@{
                Timestamp       = (Get-Date).ToString('o')
                Mode            = if ($Full) { 'Full' } else { 'Standard' }
                Total           = $packages.Count
                Succeeded       = $successCount
                Failed          = $failCount
                DeElevatedCount = $deElevatedCount
                FailedIds       = @($failedIds)
                DownloadedMB    = [math]::Round($totalDownloadedMB, 2)
                DurationSec     = [math]::Round($runSw.Elapsed.TotalSeconds, 1)
            } | ConvertTo-Json -Compress
            [System.IO.File]::AppendAllText($histFile, ($rec + [Environment]::NewLine), [System.Text.UTF8Encoding]::new($false))
        } catch { $null = $_ }
    }

    if ($Kapat -and -not $isSimulation -and -not $ListOnly) {
        if ($failCount -gt 0) {
            Write-Host "  [!] UYARI: Bazi guncellemeler basarisiz oldu ($failCount hata). Guvenlik geregi sistem kapatilmiyor." -ForegroundColor Red
        } else {
            Write-Host "  [GUNCELLE-KAPAT] Tum sistem guncellemeleri tamamlandi. Sistem 60s icinde kapatiliyor... (iptal: 'iptalkapat')" -ForegroundColor Green
            $shutdownExe = Join-Path $env:SystemRoot 'System32\shutdown.exe'
            & $shutdownExe /s /t 60 /c "Guncelleme tamamlandi. Sistem guvenli sekilde kapatiliyor."
        }
    }

    if ($PassThru) {
        return (& $newSummary -Ok ($failCount -eq 0) -Tot $packages.Count -Succ $successCount -Fail $failCount -DlMB $totalDownloadedMB -DeElev $deElevatedCount -FailIds @($failedIds) -ResList @($results))
    }
}

function global:guncelle-tam {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Position = 0)][string]$Id,
        [string[]]$Exclude = @(),
        [switch]$Silent,
        [switch]$Auto,
        [switch]$IncludeUnknown,
        [switch]$DryRun,
        [switch]$Force,
        [switch]$ListOnly,
        [switch]$Kapat,
        [switch]$PassThru,
        [string]$Source,
        [switch]$RefreshSources,
        [switch]$SkipModules,
        [switch]$SkipGitSync,
        [ValidateRange(30, 900)]
        [int]$TimeoutSeconds = 180
    )
    $params = @{}
    foreach ($k in $PSBoundParameters.Keys) { $params[$k] = $PSBoundParameters[$k] }
    $params['Full'] = $true
    if ($PSBoundParameters.ContainsKey('WhatIf') -or $DryRun -or $WhatIfPreference -or $PSCmdlet.ShouldProcess('Sistem', 'guncelle-tam')) {
        guncelle @params
    }
}

function global:guncelle-sistem {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Position = 0)][string]$Id,
        [string[]]$Exclude = @(),
        [switch]$Silent,
        [switch]$Auto,
        [switch]$DryRun,
        [switch]$Force,
        [switch]$ListOnly,
        [switch]$Kapat,
        [switch]$PassThru,
        [string]$Source,
        [switch]$RefreshSources,
        [switch]$SkipModules,
        [switch]$SkipGitSync,
        [ValidateRange(30, 900)]
        [int]$TimeoutSeconds = 180
    )
    $params = @{}
    foreach ($k in $PSBoundParameters.Keys) { $params[$k] = $PSBoundParameters[$k] }
    $params['Full'] = $true
    $params['IncludeUnknown'] = $true
    if ($PSBoundParameters.ContainsKey('WhatIf') -or $DryRun -or $WhatIfPreference -or $PSCmdlet.ShouldProcess('Sistem', 'guncelle-sistem')) {
        guncelle @params
    }
}

function global:guncelle-full {
    <#
    .SYNOPSIS
        Onaysiz 4-katmanli tam ekosistem guncelleyici (Winget + CLI + Moduller + Suruculer + Defender/WAU + Git).
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name.')]
    param(
        [Parameter(Position = 0)][string]$Id,
        [string[]]$Exclude = @(),
        [switch]$Silent,
        [switch]$IncludeUnknown,
        [switch]$DryRun,
        [switch]$Force,
        [switch]$ListOnly,
        [switch]$Kapat,
        [switch]$PassThru,
        [string]$Source,
        [switch]$RefreshSources,
        [switch]$SkipGitSync,
        [switch]$SkipModules,
        [ValidateRange(30, 900)]
        [int]$TimeoutSeconds = 180
    )
    $params = @{}
    foreach ($k in $PSBoundParameters.Keys) { $params[$k] = $PSBoundParameters[$k] }
    $params['Full'] = $true
    $params['Auto'] = $true
    if ($PSBoundParameters.ContainsKey('WhatIf') -or $DryRun -or $WhatIfPreference -or $PSCmdlet.ShouldProcess('Sistem', 'guncelle-full')) {
        guncelle @params
    }
}


function global:wau {
    <#
    .SYNOPSIS
        Winget ve Windows Update Otomatik Guncelleme Yoneticisi.
    .DESCRIPTION
        Microsoft.Update.Session COM API ve USOClient uzerinden Windows Update denetimi
        ve Winget arka plan zamanlanmis gorev yonetimi.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Action')]
    param(
        [Parameter(ParameterSetName = 'Action', Position = 0)]
        [ValidateSet('status', 'enable', 'disable', 'run', 'log', 'scan')]
        [string]$Action = 'status',

        [Parameter(ParameterSetName = 'Scan')]
        [Alias('Durum', 'Check')]
        [switch]$Scan,

        [switch]$Offline
    )

    $taskName = "KaanUtil-Winget-AutoUpdate"

    if ($Scan -or $Action -eq 'scan') {
        Write-Host "  [*] Windows Update taranıyor (Microsoft.Update.Session)..." -ForegroundColor Cyan
        try {
            $session = New-Object -ComObject Microsoft.Update.Session -ErrorAction Stop
            $searcher = $session.CreateUpdateSearcher()
            $searcher.Online = (-not $Offline)
            $searchResult = $searcher.Search("IsInstalled=0 and Type='Software' and IsHidden=0")
            $updates = $searchResult.Updates
            if ($null -eq $updates -or $updates.Count -eq 0) {
                Write-Host "  [OK] Windows Update guncel. Bekleyen guncelleme yok." -ForegroundColor Green
            } else {
                Write-Host ("  [!] {0} adet bekleyen Windows guncellemesi bulundu:" -f $updates.Count) -ForegroundColor Yellow
                foreach ($u in $updates) {
                    Write-Host ("   * {0}" -f $u.Title) -ForegroundColor Gray
                }
            }
        } catch {
            Write-Host ("  [!] Windows Update COM API erisimi basarisiz oldu: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
            $usoExe = Join-Path $env:SystemRoot 'System32\usoclient.exe'
            if (Test-Path -LiteralPath $usoExe -PathType Leaf) {
                try {
                    Write-Host "  [*] usoclient ile arka plan taramasi tetikleniyor..." -ForegroundColor DarkCyan
                    Start-Process -FilePath $usoExe -ArgumentList 'StartInteractiveScan' -NoNewWindow -Wait -ErrorAction SilentlyContinue
                } catch { $null = $_ }
            }
        }
        return
    }

    switch ($Action) {
        'enable' {
            $isElev = if (Get-Command -Name 'Test-KaanProfileElevated' -CommandType Function -ErrorAction SilentlyContinue) {
                [bool](Test-KaanProfileElevated -Quiet)
            } else { $false }
            if (-not $isElev) {
                Write-Host "  [!] Zamanlanmis gorev kaydi icin Yonetici (Admin) yetkisi onerilir (Limited kipinde kaydediliyor)." -ForegroundColor Yellow
            }
            $logDir = Join-Path $env:LOCALAPPDATA 'KaanUtil\Logs'
            if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
            $logFile = Join-Path $logDir "WingetAutoUpdate.log"
            $logFileEscaped = $logFile.Replace("'", "''")
            $profEscaped = (Join-Path (Get-KaanProfileRoot) 'Microsoft.PowerShell_profile.ps1').Replace("'", "''")
            $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $innerCmd = "Start-Transcript -Path '$logFileEscaped' -Append; . '$profEscaped'; guncelle -Auto -Silent; Stop-Transcript"
            $encodedCmd = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($innerCmd))
            $cmdArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -EncodedCommand $encodedCmd"
            $taskAction = New-ScheduledTaskAction -Execute $psExe -Argument $cmdArgs
            $trigger = New-ScheduledTaskTrigger -Daily -At 12:00
            $winId = [System.Security.Principal.WindowsIdentity]::GetCurrent()
            try {
                $principal = New-ScheduledTaskPrincipal -UserId $winId.Name -LogonType Interactive -RunLevel Limited
            } finally {
                if ($winId -is [System.IDisposable]) { $winId.Dispose() }
            }
            $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
            Register-ScheduledTask -TaskName $taskName -Action $taskAction -Trigger $trigger -Principal $principal -Settings $settings -Force -ErrorAction Stop | Out-Null
            Write-Host "  [OK] Gunluk Winget otomatik guncelleme aktif edildi (Her gun 12:00, Limited yetki)." -ForegroundColor Green
        }
        'disable' {
            $existingTask = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
            if ($null -eq $existingTask) {
                Write-Host "  [BILGI] Kaldirilacak aktif gorev bulunamadi ($taskName)." -ForegroundColor Yellow
            } else {
                Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
                Write-Host "  [OK] Otomatik guncelleme gorevi kaldirildi." -ForegroundColor Green
            }
        }
        'run' {
            $existingTask = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
            if ($null -eq $existingTask) {
                Write-Host "  [!] Gorev bulunamadi ($taskName). Once 'wau enable' calistirin." -ForegroundColor Yellow
            } else {
                Start-ScheduledTask -TaskName $taskName -ErrorAction Stop
                Write-Host "  [OK] Arka plan guncellemesi baslatildi." -ForegroundColor Green
            }
        }
        'log' {
            $logFile = Join-Path $env:LOCALAPPDATA 'KaanUtil\Logs\WingetAutoUpdate.log'
            $legacyLog = "$env:ProgramData\KaanToolbox\Logs\WingetAutoUpdate.log"
            $activeLog = if (Test-Path -LiteralPath $logFile) { $logFile } elseif (Test-Path -LiteralPath $legacyLog) { $legacyLog } else { $null }
            if ($activeLog) { Get-Content -LiteralPath $activeLog -Tail 30 } else { Write-Host "Henuz log kaydi yok." -ForegroundColor Yellow }
        }
        default {
            $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
            Write-Host ("  | WAU Gorev Durumu: {0} (Yonetim: wau enable | wau disable | wau run | wau log | wau -Scan)" -f $(if ($task) { 'AKTIF' } else { 'DEVRE DISI' })) -ForegroundColor Cyan
        }
    }
}

