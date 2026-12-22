# ==============================================================================
#  ARSENIK CLI - SYSTEM & ADMIN SUBSYSTEM (Windows PowerShell 5.1)
#  durum, uptime, admin, sudo, su, yukselt, guncelle, drivermgr, otokapat, temizle, wau
# ==============================================================================

if (-not (Test-Path 'Function:\Get-KaanProfileRoot')) {
    $corePath = Join-Path $PSScriptRoot 'core.ps1'
    if (Test-Path -LiteralPath $corePath) { . $corePath }
}
if (-not $global:ArsenikUiLoaded) {
    $uiPath = Join-Path $PSScriptRoot 'ui.ps1'
    if (Test-Path -LiteralPath $uiPath) { . $uiPath }
}

# ==============================================================================
#  [4] SYSTEM & ADMIN TOOLS
#  Guncelleme, surucu, otomatik kapatma, RAM / oyun modu, temizlik, durum, uptime, stealer avcisi, betik denetimi, admin / sudo / su / yukselt, winget otomatik guncelleme, FreeLLM.
# ==============================================================================

# ==============================================================================
#  GUNCELLE: HIZLI WINGET VE EKOSISTEM GUNCELLEME (ARSENIK ENGINE v2)
# ==============================================================================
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

    $processHints = @{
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

    $packages = [System.Collections.Generic.List[PSCustomObject]]::new()
    $rawItems = [System.Collections.Generic.List[PSCustomObject]]::new()

    if ($sepIdx -gt 0) {
        $header = $lines[$sepIdx - 1]
        if ($header -match '(?i)^(?<NameCol>(?:Name|Ad|Isim)\s+)(?<IdCol>(?:Id|Kimlik|Tanitici)\s+)(?<VerCol>(?:Version|Surum)\s+)(?<AvailCol>(?:Available|Kullanilabilir)\s*)' -or
            $header -match '(?i)^(?<NameCol>\S+\s+)(?<IdCol>\S+\s+)(?<VerCol>\S+\s+)(?<AvailCol>\S+\s*)') {
            $nameWidth = $Matches['NameCol'].Length
            $idWidth   = $Matches['IdCol'].Length
            $verWidth  = $Matches['VerCol'].Length
            $rowPattern = "^(?<Name>.{0,$nameWidth})(?<Id>.{0,$idWidth})(?<Ver>.{0,$verWidth})(?<Avail>.*)$"
            for ($i = $sepIdx + 1; $i -lt $lines.Count; $i++) {
                $line = $lines[$i]
                if ([string]::IsNullOrWhiteSpace($line) -or $line -match '(?i)^\d+\s+(?:upgrades available|yukseltme var|guncellestirme kullanilabilir|paket)') { break }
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
                if ([string]::IsNullOrWhiteSpace($line) -or $line -match '(?i)^\d+\s+(?:upgrades available|yukseltme var|guncellestirme kullanilabilir|paket)') { break }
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
        $reqAdmin = (-not $isUserPortable) -and (($item.Id -in $adminPackages) -or ($item.Id -match 'Docker|VPN|Runtime|Oracle|Java|System|Driver|Postman|PowerToys'))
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

        if ((-not $procRes.TimedOut) -and ($code -eq -1978335107 -or $cleanLog -match '(?i)0x8A15007D|ADMIN_CONTEXT_ACTION_PROHIBITED') -and $effectiveIsAdmin -and -not $deElevateTried) {
            $deElevateTried = $true
            $runDeElevated = $true
            $procRes = & $invokeRunner $true
            $code = $procRes.ExitCode
            $cleanLog = Remove-ArsenikAnsiAndSpinner -Text $procRes.CombinedLog
        }

        if ($runDeElevated -and ($code -in @(0, 3010, -1978335189))) {
            $usedDeElevation = $true
        }

        $isLock = (-not $procRes.TimedOut) -and ($code -eq -1978335164 -or $code -eq 1618 -or $cleanLog -match '(?i)0x8A150044|another installation|\b1618\b')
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
        if ($code -eq -1978335107 -or $cleanLog -match '(?i)0x8A15007D|ADMIN_CONTEXT_ACTION_PROHIBITED') {
            $reason = 'Yonetici oturumunda kullanici-kapsamli (portable) paket guncellenemiyor; standart (Admin olmayan) terminalde calistirin (0x8A15007D)'
        } elseif ($code -eq 1618 -or $cleanLog -match '\b1618\b') {
            $reason = 'MSI yukleyici mesgul / baska kurulum suruyor (1618)'
        } elseif ($isLock) {
            $reason = 'Kaynak kilitli / baska kurulum suruyor (0x8A150044)'
        } elseif ($code -eq -1978335231 -or $cleanLog -match '(?i)0x8A150001') {
            $reason = 'WinGet dahili hatasi (0x8A150001)'
        } elseif ($code -eq -1978335217 -or $cleanLog -match '(?i)0x8A15000F') {
            $reason = 'Kaynak verisi eksik veya bulunamadi (0x8A15000F)'
        } elseif ($code -eq -1978335138 -or $cleanLog -match '(?i)0x8A15005E') {
            $reason = 'Kaynak veya sertifika uyusmazligi (0x8A15005E)'
        } elseif ($code -eq -2147024891 -or $cleanLog -match '(?i)0x80070005|Access is denied|Erisim engellendi') {
            $reason = 'Yonetici yetkisi gerekiyor (0x80070005)'
        } elseif ($cleanLog -match '(?i)running|close|calisiyor') {
            $reason = 'Uygulama arka planda calisiyor'
        } elseif ($cleanLog -match '(?i)hash|checksum') {
            $reason = 'Indirme karmasi (Hash) uyusmazligi'
        } elseif ($cleanLog -match '(?i)pinned|sabitlenmis') {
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
        $idPattern = [System.Management.Automation.WildcardPattern]::new("*$Id*", [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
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
        $kept = [System.Collections.Generic.List[PSCustomObject]]::new()
        foreach ($p in $packages) {
            $skip = $false
            foreach ($ex in $Exclude) {
                $exPat = [System.Management.Automation.WildcardPattern]::new("*$ex*", [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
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
            if ($Kapat -and -not $isSimulation -and -not $ListOnly) {
                Write-Host "`n  [GUNCELLE-KAPAT] Tum programlar zaten guncel. Sistem 60 saniye icinde kapatiliyor..." -ForegroundColor Green
                Write-Host "  (Kapatmayi iptal etmek icin: 'iptalkapat')`n" -ForegroundColor DarkGray
                shutdown.exe /s /t 60 /c "Guncelleme tamamlandi. Sistem guvenli sekilde kapatiliyor."
            }
            if ($PassThru) { return (& $newSummary -Ok $true) }
            return
        }
    } else {
        Write-Host ("`n  {0} {1} guncellenebilir paket bulundu:`n" -f (Format-ArsenikBadge -Text 'BULUNDU' -Level 'Info'), $packages.Count)
        Write-Host ("  {0}{1,-3} {2,-28} {3,-30} {4,-24} {5}{6}" -f $t.Amber, '#', 'Paket Adi', 'Paket ID', 'Surum (Mevcut -> Yeni)', 'Durum / Yetki', $t.Reset)
        Write-Host ("  {0}{1}{2}" -f $t.Muted, (([string]$global:ArsenikGlyphs.H) * 98), $t.Reset)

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

    if (-not $isSimulation -and $packages.Count -gt 0) {
        if (-not $Silent -and -not $Auto -and -not $Id -and -not $Kapat -and [Environment]::UserInteractive) {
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
                if ($Id) { $upArgs += $Id }
                if ($Full) { $upArgs += '-Full' }
                if ($IncludeUnknown) { $upArgs += '-IncludeUnknown' }
                if ($Source) { $upArgs += @('-Source', $Source) }
                if ($RefreshSources) { $upArgs += '-RefreshSources' }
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
                        $patt = [System.Management.Automation.WildcardPattern]::new("*$targetInput*", [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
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
                        $patt = [System.Management.Automation.WildcardPattern]::new("*$exInput*", [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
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
                    Update-MpSignature -ErrorAction SilentlyContinue
                    Write-Host ("     {0} Defender imzalari guncellendi." -f (Format-ArsenikBadge -Text 'OK' -Level 'OK'))
                    $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Defender Antivirus'; Status = 'Basarili'; Action = 'Update-MpSignature'; Diagnostic = 'Basarili' })
                } catch {
                    $executiveReport.Add([PSCustomObject]@{ Tier = '[Tier 4: System]'; Component = 'Defender Antivirus'; Status = 'Atlandi'; Action = 'Update-MpSignature'; Diagnostic = $_.Exception.Message })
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
        Write-Host ("  {0}" -f (([string]$global:ArsenikGlyphs.H) * 94)) -ForegroundColor DarkGray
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
            shutdown.exe /s /t 60 /c "Guncelleme tamamlandi. Sistem guvenli sekilde kapatiliyor."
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

# ==============================================================================
#  CLI PROCESS RUNNER & DIAGNOSTICS HELPER
# ==============================================================================
function global:Invoke-ArsenikCliProcess {
    [CmdletBinding()]
    param(
        [string]$FilePath,
        [string[]]$ArgumentList,
        [int]$TimeoutSeconds = 180
    )
    $pinfo = New-Object System.Diagnostics.ProcessStartInfo
    $pinfo.FileName = $FilePath
    $pinfo.Arguments = (($ArgumentList | ForEach-Object { Format-ArsenikCliArgument -Value $_ }) -join ' ')
    $pinfo.RedirectStandardOutput = $true
    $pinfo.RedirectStandardError = $true
    $pinfo.UseShellExecute = $false
    $pinfo.CreateNoWindow = $true
    $pinfo.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $pinfo.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)

    $proc = [System.Diagnostics.Process]::Start($pinfo)
    $timedOut = $false
    $exitCode = -1
    $outText = ''
    $errText = ''

    try {
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()

        if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) {
            $timedOut = $true
            try {
                & taskkill.exe /T /F /PID $proc.Id 2>$null | Out-Null
            } catch { $null = $_ }
            try {
                if (-not $proc.HasExited) { $proc.Kill() }
            } catch { $null = $_ }
        } else {
            $exitCode = $proc.ExitCode
        }

        if ($timedOut) {
            $outText = try { if ($outTask.Wait(400)) { $outTask.Result } else { '' } } catch { '' }
            $errText = try { if ($errTask.Wait(400)) { $errTask.Result } else { '' } } catch { '' }
        } else {
            $outText = try { $outTask.GetAwaiter().GetResult() } catch { '' }
            $errText = try { $errTask.GetAwaiter().GetResult() } catch { '' }
        }
    } finally {
        if ($proc) { $proc.Dispose() }
    }

    $combinedLog = ($outText + "`n" + $errText).Trim()
    $cleanDiagLog = Remove-ArsenikAnsiAndSpinner -Text $combinedLog

    $diag = 'Basarili'
    if ($timedOut) {
        $diag = "Network / API Timeout (Surec ${TimeoutSeconds}s icinde tamamlanamadi)"
    } elseif ($exitCode -ne 0) {
        if ($cleanDiagLog -match '(?i)EACCES|EPERM|Access is denied|PermissionError|requires administrative|yetki' -or $exitCode -in @(5, 740)) {
            $diag = 'Elevation Required (UAC)'
        } elseif ($cleanDiagLog -match '(?i)EBUSY|used by another process|os error 32|locked|kilitli|in use') {
            $diag = 'Process Locked / In Use'
        } elseif ($cleanDiagLog -match '(?i)ETIMEDOUT|ECONNREFUSED|timeout|timed out|Connection reset|WebException') {
            $diag = 'Network / API Timeout'
        } else {
            $diag = "Exit Code: $exitCode"
        }
    }

    return [PSCustomObject]@{
        ExitCode    = $exitCode
        TimedOut    = $timedOut
        Output      = $outText
        Error       = $errText
        CombinedLog = $combinedLog
        Diagnostic  = $diag
    }
}

function global:Invoke-ArsenikDeElevatedCliProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        [string[]]$ArgumentList = @(),
        [int]$TimeoutSeconds = 180
    )

    $runId = [Guid]::NewGuid().ToString('N')
    $tempRoot = if (-not [string]::IsNullOrWhiteSpace($env:TEMP)) { $env:TEMP } else { [System.IO.Path]::GetTempPath() }
    $cmdFile  = Join-Path $tempRoot "arsenik_de_${runId}.cmd"
    $outFile  = Join-Path $tempRoot "arsenik_de_${runId}.out"
    $errFile  = Join-Path $tempRoot "arsenik_de_${runId}.err"
    $doneTmp  = Join-Path $tempRoot "arsenik_de_${runId}.done.tmp"
    $doneFile = Join-Path $tempRoot "arsenik_de_${runId}.done"

    $escapeBatchArg = {
        param([string]$Val)
        $crt = Format-ArsenikCliArgument -Value $Val
        if ($crt -notmatch '^"' -and $crt -match '[&|<>^()%!]') {
            $crt = '"' + $crt + '"'
        }
        return $crt.Replace('%', '%%')
    }

    $hasComplexQuotes = $false
    foreach ($a in @($ArgumentList)) {
        if ($null -ne $a -and ($a.Contains('"') -or $a.Contains("`n") -or $a.Contains("`r"))) {
            $hasComplexQuotes = $true
            break
        }
    }

    if ($hasComplexQuotes) {
        $psHost = (Get-Process -Id $PID).Path
        if (-not $psHost -or [System.IO.Path]::GetFileName($psHost) -notin @('pwsh.exe', 'powershell.exe')) {
            $psHost = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
        }
        $payloadObj = [PSCustomObject]@{ FilePath = $FilePath; ArgumentList = @($ArgumentList) } | ConvertTo-Json -Compress -Depth 4
        $payloadB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($payloadObj))
        $psScript = '$p = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(''' + $payloadB64 + ''')) | ConvertFrom-Json; $a = @($p.ArgumentList); & $p.FilePath @a; exit $LASTEXITCODE'
        $encCmd = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($psScript))
        $invLine = ('"{0}" -NoLogo -NoProfile -NonInteractive -EncodedCommand {1}' -f $psHost.Replace('%', '%%'), $encCmd)
    } else {
        $exePart = & $escapeBatchArg $FilePath
        $argParts = @($ArgumentList | ForEach-Object { & $escapeBatchArg ([string]$_) })
        $invLine = if ($argParts.Count -gt 0) { $exePart + ' ' + ($argParts -join ' ') } else { $exePart }
    }

    $outEsc = $outFile.Replace('%', '%%')
    $errEsc = $errFile.Replace('%', '%%')
    $doneTmpEsc = $doneTmp.Replace('%', '%%')
    $doneEsc = $doneFile.Replace('%', '%%')

    $cmdLines = @(
        '@echo off'
        'setlocal DisableDelayedExpansion'
        'chcp 65001 >nul'
        ('{0} > "{1}" 2> "{2}"' -f $invLine, $outEsc, $errEsc)
        ('(echo %ERRORLEVEL%)> "{0}"' -f $doneTmpEsc)
        ('move /y "{0}" "{1}" >nul' -f $doneTmpEsc, $doneEsc)
    )
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($cmdFile, (($cmdLines -join "`r`n") + "`r`n"), $utf8NoBom)

    if (-not ('ArsenikDeElevateTokenLauncher' -as [type])) {
        $deElevTypeDef = @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;

public static class ArsenikDeElevateTokenLauncher {
    [StructLayout(LayoutKind.Sequential)]
    private struct STARTUPINFO {
        public int cb;
        public string lpReserved;
        public string lpDesktop;
        public string lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct PROCESS_INFORMATION {
        public IntPtr hProcess, hThread;
        public int dwProcessId, dwThreadId;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, int dwProcessId);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool OpenProcessToken(IntPtr ProcessHandle, uint DesiredAccess, out IntPtr TokenHandle);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool GetTokenInformation(IntPtr TokenHandle, int TokenInformationClass, out int TokenInformation, int TokenInformationLength, out int ReturnLength);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool DuplicateTokenEx(IntPtr hExistingToken, uint dwDesiredAccess, IntPtr lpTokenAttributes, int ImpersonationLevel, int TokenType, out IntPtr phNewToken);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CreateProcessWithTokenW(IntPtr hToken, int dwLogonFlags, string lpApplicationName, string lpCommandLine, int dwCreationFlags, IntPtr lpEnvironment, string lpCurrentDirectory, ref STARTUPINFO lpStartupInfo, out PROCESS_INFORMATION lpProcessInformation);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);

    public static int StartWithExplorerToken(string commandLine) {
        Process[] procs = Process.GetProcessesByName("explorer");
        if (procs == null || procs.Length == 0) {
            throw new InvalidOperationException("No active explorer.exe process found.");
        }
        int mySession = Process.GetCurrentProcess().SessionId;
        Process exp = null;
        foreach (Process p in procs) {
            if (p.SessionId == mySession) {
                exp = p;
                break;
            }
        }
        if (exp == null) exp = procs[0];

        IntPtr hProc = IntPtr.Zero;
        IntPtr hTok = IntPtr.Zero;
        IntPtr hDup = IntPtr.Zero;
        PROCESS_INFORMATION pi = new PROCESS_INFORMATION();
        try {
            hProc = OpenProcess(0x0400, false, exp.Id); // PROCESS_QUERY_INFORMATION
            if (hProc == IntPtr.Zero) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            if (!OpenProcessToken(hProc, 0x000A, out hTok)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()); // TOKEN_DUPLICATE|TOKEN_QUERY
            int tokenElevated = 0;
            int retLen = 0;
            if (GetTokenInformation(hTok, 20, out tokenElevated, 4, out retLen) && tokenElevated != 0) {
                throw new InvalidOperationException("explorer.exe token is already elevated.");
            }
            if (!DuplicateTokenEx(hTok, 0x018B, IntPtr.Zero, 2, 1, out hDup)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()); // TOKEN_QUERY|TOKEN_DUPLICATE|TOKEN_ASSIGN_PRIMARY|TOKEN_ADJUST_DEFAULT|TOKEN_ADJUST_SESSIONID
            STARTUPINFO si = new STARTUPINFO();
            si.cb = Marshal.SizeOf(si);
            if (!CreateProcessWithTokenW(hDup, 0, null, commandLine, 0x08000000, IntPtr.Zero, null, ref si, out pi)) { // CREATE_NO_WINDOW
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            }
            return pi.dwProcessId;
        } finally {
            if (pi.hThread != IntPtr.Zero) CloseHandle(pi.hThread);
            if (pi.hProcess != IntPtr.Zero) CloseHandle(pi.hProcess);
            if (hDup != IntPtr.Zero) CloseHandle(hDup);
            if (hTok != IntPtr.Zero) CloseHandle(hTok);
            if (hProc != IntPtr.Zero) CloseHandle(hProc);
        }
    }
}
'@
        Add-Type -TypeDefinition $deElevTypeDef -ErrorAction Stop
    }

    $cmdExe = Join-Path $env:SystemRoot 'System32\cmd.exe'
    if (-not (Test-Path -LiteralPath $cmdExe -PathType Leaf)) {
        $cc = Get-Command cmd.exe -ErrorAction SilentlyContinue
        $cmdExe = if ($cc -and $cc.Source) { $cc.Source } else { 'cmd.exe' }
    }
    $explorerCmdLine = if ($cmdFile.Contains(' ')) {
        '"{0}" /d /c ""{1}""' -f $cmdExe, $cmdFile
    } else {
        '"{0}" /d /c "{1}"' -f $cmdExe, $cmdFile
    }

    $proc = $null
    $launchedPid = 0
    $usedExplorerToken = $false
    $timedOut = $false
    $exitCode = -1
    $outText = ''
    $errText = ''
    $runasFailedEarly = $false
    $runasOut = ''
    $runasErr = ''

    $readTextSafe = {
        param([string]$Path)
        if (-not [System.IO.File]::Exists($Path)) { return '' }
        for ($r = 0; $r -lt 6; $r++) {
            try {
                $fs = [System.IO.FileStream]::new($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                try {
                    $sr = [System.IO.StreamReader]::new($fs, $utf8NoBom, $true)
                    try {
                        return $sr.ReadToEnd()
                    } finally {
                        $sr.Dispose()
                    }
                } finally {
                    $fs.Dispose()
                }
            } catch {
                Start-Sleep -Milliseconds 35
            }
        }
        return ''
    }

    try {
        try {
            $launchedPid = [ArsenikDeElevateTokenLauncher]::StartWithExplorerToken($explorerCmdLine)
            if ($launchedPid -gt 0) {
                $usedExplorerToken = $true
            }
        } catch {
            $launchedPid = 0
            $usedExplorerToken = $false
        }

        if ($usedExplorerToken) {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $expExitedAtMs = [double]-1.0
            $doneFound = $false

            while ($sw.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
                if ([System.IO.File]::Exists($doneFile)) {
                    $doneFound = $true
                    break
                }
                $childAlive = $false
                try {
                    $null = Get-Process -Id $launchedPid -ErrorAction Stop
                    $childAlive = $true
                } catch {
                    $childAlive = $false
                }
                if (-not $childAlive) {
                    if ($expExitedAtMs -lt 0) {
                        $expExitedAtMs = $sw.Elapsed.TotalMilliseconds
                    } elseif (($sw.Elapsed.TotalMilliseconds - $expExitedAtMs) -ge 500) {
                        break
                    }
                }
                Start-Sleep -Milliseconds 50
            }

            if (-not $doneFound -and [System.IO.File]::Exists($doneFile)) {
                $doneFound = $true
            }

            if ($doneFound) {
                $rawDone = & $readTextSafe $doneFile
                [int]$parsedCode = -1
                if (-not [int]::TryParse($rawDone.Trim(), [ref]$parsedCode)) {
                    $parsedCode = -1
                }
                $exitCode = $parsedCode
                $outText = & $readTextSafe $outFile
                $errText = & $readTextSafe $errFile
            } else {
                $childStillRunning = $false
                try {
                    $null = Get-Process -Id $launchedPid -ErrorAction Stop
                    $childStillRunning = $true
                } catch { $null = $_ }
                if ($childStillRunning -or $sw.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
                    $timedOut = $true
                    try { & taskkill.exe /T /F /PID $launchedPid 2>$null | Out-Null } catch { $null = $_ }
                    try {
                        $cimProcs = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                            $_.CommandLine -and $_.CommandLine.IndexOf($runId, [StringComparison]::OrdinalIgnoreCase) -ge 0
                        })
                        foreach ($cp in $cimProcs) {
                            try {
                                & taskkill.exe /T /F /PID $cp.ProcessId 2>$null | Out-Null
                            } catch {
                                try { Stop-Process -Id $cp.ProcessId -Force -ErrorAction SilentlyContinue } catch { $null = $_ }
                            }
                        }
                    } catch { $null = $_ }
                } else {
                    $runasFailedEarly = $true
                    $exitCode = -1
                }
                $outText = & $readTextSafe $outFile
                $errText = & $readTextSafe $errFile
            }
        } else {
            $runasCmd = Join-Path $env:SystemRoot 'System32\runas.exe'
            if (-not (Test-Path -LiteralPath $runasCmd -PathType Leaf)) {
                $rc = Get-Command runas.exe -ErrorAction SilentlyContinue
                $runasCmd = if ($rc -and $rc.Source) { $rc.Source } else { 'runas.exe' }
            }

            $pinfo = New-Object System.Diagnostics.ProcessStartInfo
            $pinfo.FileName = $runasCmd
            $pinfo.Arguments = ('/trustlevel:0x20000 "cmd.exe /c \"{0}\""' -f $cmdFile)
            $pinfo.RedirectStandardOutput = $true
            $pinfo.RedirectStandardError = $true
            $pinfo.UseShellExecute = $false
            $pinfo.CreateNoWindow = $true
            $pinfo.StandardOutputEncoding = $utf8NoBom
            $pinfo.StandardErrorEncoding = $utf8NoBom

            $proc = [System.Diagnostics.Process]::Start($pinfo)
            $outTask = $proc.StandardOutput.ReadToEndAsync()
            $errTask = $proc.StandardError.ReadToEndAsync()

            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $runasNonZeroAtMs = [double]-1.0
            $doneFound = $false

            while ($sw.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
                if ([System.IO.File]::Exists($doneFile)) {
                    $doneFound = $true
                    break
                }
                if ($proc.HasExited -and $proc.ExitCode -ne 0) {
                    if ($runasNonZeroAtMs -lt 0) {
                        $runasNonZeroAtMs = $sw.Elapsed.TotalMilliseconds
                    } elseif (($sw.Elapsed.TotalMilliseconds - $runasNonZeroAtMs) -ge 500) {
                        $runasFailedEarly = $true
                        break
                    }
                }
                Start-Sleep -Milliseconds 50
            }

            if (-not $doneFound -and -not $runasFailedEarly) {
                if ([System.IO.File]::Exists($doneFile)) {
                    $doneFound = $true
                } elseif ($proc.HasExited -and $proc.ExitCode -ne 0) {
                    $runasFailedEarly = $true
                }
            }

            $runasOut = try { if ($proc.HasExited) { $outTask.GetAwaiter().GetResult() } else { '' } } catch { '' }
            $runasErr = try { if ($proc.HasExited) { $errTask.GetAwaiter().GetResult() } else { '' } } catch { '' }

            if ($doneFound) {
                $rawDone = & $readTextSafe $doneFile
                [int]$parsedCode = -1
                if (-not [int]::TryParse($rawDone.Trim(), [ref]$parsedCode)) {
                    $parsedCode = -1
                }
                $exitCode = $parsedCode
                $outText = & $readTextSafe $outFile
                $errText = & $readTextSafe $errFile
            } elseif ($runasFailedEarly) {
                $exitCode = $proc.ExitCode
                $outText = $runasOut
                $errText = $runasErr
            } else {
                $timedOut = $true
                try {
                    $cimProcs = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                        $_.CommandLine -and $_.CommandLine.IndexOf($runId, [StringComparison]::OrdinalIgnoreCase) -ge 0
                    })
                    foreach ($cp in $cimProcs) {
                        try {
                            & taskkill.exe /T /F /PID $cp.ProcessId 2>$null | Out-Null
                        } catch {
                            try { Stop-Process -Id $cp.ProcessId -Force -ErrorAction SilentlyContinue } catch { $null = $_ }
                        }
                    }
                } catch { $null = $_ }
                if (-not $proc.HasExited) {
                    try { $proc.Kill() } catch { $null = $_ }
                }
                $outText = & $readTextSafe $outFile
                $errText = & $readTextSafe $errFile
            }
        }
    } finally {
        if ($proc) { $proc.Dispose() }
        foreach ($tf in @($cmdFile, $outFile, $errFile, $doneTmp, $doneFile)) {
            if ([System.IO.File]::Exists($tf)) {
                Remove-Item -LiteralPath $tf -Force -ErrorAction SilentlyContinue
            }
        }
    }

    $combinedLog = ($outText + "`n" + $errText).Trim()
    $cleanDiagLog = Remove-ArsenikAnsiAndSpinner -Text $combinedLog

    $diag = 'Basarili'
    if ($timedOut) {
        $diag = "Network / API Timeout (De-elevated surec ${TimeoutSeconds}s icinde tamamlanamadi)"
    } elseif ($runasFailedEarly) {
        $diag = "De-elevation (runas.exe) basarisiz (Exit Code: $exitCode)"
    } elseif ($exitCode -ne 0) {
        if ($cleanDiagLog -match '(?i)EACCES|EPERM|Access is denied|PermissionError|requires administrative|yetki' -or $exitCode -in @(5, 740)) {
            $diag = 'Elevation Required (UAC)'
        } elseif ($cleanDiagLog -match '(?i)EBUSY|used by another process|os error 32|locked|kilitli|in use') {
            $diag = 'Process Locked / In Use'
        } elseif ($cleanDiagLog -match '(?i)ETIMEDOUT|ECONNREFUSED|timeout|timed out|Connection reset|WebException') {
            $diag = 'Network / API Timeout'
        } else {
            $diag = "Exit Code: $exitCode"
        }
    }

    return [PSCustomObject]@{
        ExitCode          = $exitCode
        TimedOut          = $timedOut
        Output            = $outText
        Error             = $errText
        CombinedLog       = $combinedLog
        Diagnostic        = $diag
        UsedExplorerToken = $usedExplorerToken
    }
}

# ==============================================================================
#  CLI GUNCELLE: GELİSTİRİCİ VE PAKET YÖNETİCİ CLI ARACLARI
# ==============================================================================
function global:cliguncelle {
    <#
    .SYNOPSIS
        CLI ve gelistirici paket yoneticilerini otomatik tarayip guncelleyen dayanikli motor.
    .DESCRIPTION
        npm (-g), pip/pipx, cargo, dotnet tool, uv, scoop, choco, gh extension, pnpm, bun
        ve opsiyonel PowerShell modullerini otomatik tespit eder; kilitli, yetki isteyen veya
        ag hatasi veren araclarda sureci kesmeden zaman asimi korumasiyla gunceller ve teshis raporu sunar.
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    [OutputType([PSCustomObject[]])]
    param(
        [switch]$DryRun,
        [switch]$Silent,
        [switch]$Force,
        [switch]$IncludePipPackages,
        [switch]$IncludeModules,
        [string[]]$Tool = @(),
        [string[]]$Exclude = @()
    )

    $isSimulation = ($PSBoundParameters.ContainsKey('WhatIf') -and $PSBoundParameters['WhatIf']) -or $WhatIfPreference -or $DryRun
    if (-not $isSimulation) { $null = $PSCmdlet.ShouldProcess('CLI Araclari', 'Guncelle') }

    $shouldRunTool = {
        param([string[]]$Keys)
        if ($Tool -and $Tool.Count -gt 0) {
            $matchedInclude = $false
            foreach ($tItem in $Tool) {
                if ([string]::IsNullOrWhiteSpace($tItem)) { continue }
                $pat = [System.Management.Automation.WildcardPattern]::new($tItem.Trim(), [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
                foreach ($k in $Keys) {
                    if ($pat.IsMatch($k)) { $matchedInclude = $true; break }
                }
                if ($matchedInclude) { break }
            }
            if (-not $matchedInclude) { return $false }
        }
        if ($Exclude -and $Exclude.Count -gt 0) {
            foreach ($eItem in $Exclude) {
                if ([string]::IsNullOrWhiteSpace($eItem)) { continue }
                $pat = [System.Management.Automation.WildcardPattern]::new($eItem.Trim(), [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
                foreach ($k in $Keys) {
                    if ($pat.IsMatch($k)) { return $false }
                }
            }
        }
        return $true
    }

    if (-not $Silent) {
        Write-Host "`n  ==========================================================================" -ForegroundColor Cyan
        Write-Host "   [CLI GUNCELLE] Gelistirici & Paket Yonetici CLI Araclari Motoru" -ForegroundColor White
        Write-Host "  ==========================================================================" -ForegroundColor Cyan
        if ($isSimulation) {
            Write-Host "  [WhatIf / DryRun Modu] Sadece tarama yapilacak, paket degisikligi uygulanmayacak.`n" -ForegroundColor DarkYellow
        }
    }

    $cliResults = [System.Collections.Generic.List[PSCustomObject]]::new()

    # Pre-resolve uv & pip & python.exe so pip DryRun can leverage uv pip list --outdated
    $pipCmd = Get-Command pip.exe, pip -ErrorAction SilentlyContinue | Select-Object -First 1
    $pipExe = if ($pipCmd) { $pipCmd.Source } else { $null }
    $resolvedPython = $null
    if ($pipExe) {
        $pipScriptsDir = Split-Path -Path $pipExe -Parent
        $pyRoot = if ($pipScriptsDir) { Split-Path -Path $pipScriptsDir -Parent } else { $null }
        if ($pyRoot) {
            $candPy = Join-Path $pyRoot 'python.exe'
            if (Test-Path -LiteralPath $candPy -PathType Leaf) { $resolvedPython = $candPy }
        }
    }
    if (-not $resolvedPython) {
        $pyCmd = Get-Command python.exe -ErrorAction SilentlyContinue | Where-Object { $_.Source -and $_.Source -notmatch 'WindowsApps\\python\.exe$' } | Select-Object -First 1
        if ($pyCmd) { $resolvedPython = $pyCmd.Source }
    }
    $uvCmd = Get-Command uv.exe, uv -ErrorAction SilentlyContinue | Select-Object -First 1
    $uvExe = if ($uvCmd) { $uvCmd.Source } else { $null }

    # 1. NPM (Global)
    if (& $shouldRunTool @('npm', 'npm (-g)')) {
        $npmCmd = Get-Command npm.cmd, npm.exe, npm -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($npmCmd) {
            if (-not $Silent) { Write-Host "  [1/10] npm (-g) paketleri taraniyor..." -ForegroundColor Cyan }
            $npmExe = $npmCmd.Source
            $getNpmFiltered = {
                param([int]$TimeoutSec)
                $lsProc = Invoke-ArsenikCliProcess -FilePath $npmExe -ArgumentList @('ls', '-g', '--depth=0', '--json') -TimeoutSeconds $TimeoutSec
                $validList = [System.Collections.Generic.List[string]]::new()
                $skippedCount = 0
                $cleanLsOut = Remove-ArsenikAnsiAndSpinner -Text $lsProc.Output
                if (-not [string]::IsNullOrWhiteSpace($cleanLsOut)) {
                    $braceIdx = $cleanLsOut.IndexOf('{')
                    if ($braceIdx -ge 0) {
                        try {
                            $lsJson = $cleanLsOut.Substring($braceIdx) | ConvertFrom-Json
                            if ($lsJson -and $null -ne $lsJson.dependencies) {
                                foreach ($prop in $lsJson.dependencies.PSObject.Properties) {
                                    $dep = $prop.Value
                                    $isExtraneous = ($null -ne $dep) -and ($null -ne $dep.PSObject.Properties['extraneous']) -and ([bool]$dep.extraneous -eq $true)
                                    $hasBadResolved = ($null -ne $dep) -and ($null -ne $dep.PSObject.Properties['resolved']) -and ([string]$dep.resolved -match '^(?i)(file:|git\+|http)')
                                    $verStr = if (($null -ne $dep) -and ($null -ne $dep.PSObject.Properties['version'])) { [string]$dep.version } else { '' }
                                    $hasValidSemver = (-not [string]::IsNullOrWhiteSpace($verStr)) -and ($verStr -match '^\d+\.\d+\.\d+')
                                    if ($null -eq $dep -or $isExtraneous -or $hasBadResolved -or -not $hasValidSemver) {
                                        $skippedCount++
                                    } else {
                                        $validList.Add([string]$prop.Name)
                                    }
                                }
                            }
                        } catch { $null = $_ }
                    }
                }
                return [PSCustomObject]@{ Valid = $validList; Skipped = $skippedCount }
            }

            if ($isSimulation) {
                $scanProc = Invoke-ArsenikCliProcess -FilePath $npmExe -ArgumentList @('-g', 'outdated', '--json') -TimeoutSeconds 4
                $cleanOut = Remove-ArsenikAnsiAndSpinner -Text $scanProc.Output
                $cleanLog = Remove-ArsenikAnsiAndSpinner -Text $scanProc.CombinedLog
                $outdatedCount = 0
                $hasRegistryErr = $false
                if ($cleanOut -and $cleanOut.Trim().StartsWith('{')) {
                    try {
                        $json = $cleanOut | ConvertFrom-Json
                        if ($json) {
                            if ($null -ne $json.PSObject.Properties['error']) {
                                $hasRegistryErr = $true
                            } else {
                                $outdatedCount = @($json.PSObject.Properties).Count
                            }
                        }
                    } catch { $null = $_ }
                }
                if ($cleanLog -match '(?i)ENOVERSIONS|E404|EUNSUPPORTEDPROTOCOL|EINVALIDTAGNAME') {
                    $hasRegistryErr = $true
                }

                if ($scanProc.TimedOut) {
                    $rowStatus = 'Tarama Siniri (4s)'
                    $rowAction = 'npm -g outdated (4s siniri)'
                    $rowDiag   = 'Tarama Siniri (4s)'
                } elseif ($hasRegistryErr) {
                    $lsInfo = & $getNpmFiltered 3
                    $rowStatus = 'Kismi Tarama'
                    $rowAction = "npm ls -g ($($lsInfo.Valid.Count) gecerli, $($lsInfo.Skipped) dislandi)"
                    $rowDiag   = 'Kismi Tarama (ENOVERSIONS / kisitli paket)'
                } elseif ($outdatedCount -gt 0) {
                    $rowStatus = 'Guncelleme Var'
                    $rowAction = "npm -g outdated ($outdatedCount paket)"
                    $rowDiag   = 'Basarili'
                } else {
                    $rowStatus = 'Guncel'
                    $rowAction = 'npm -g outdated (0 paket)'
                    $rowDiag   = 'Basarili'
                }
                if (-not $Silent) { Write-Host "     -> npm: $rowStatus" -ForegroundColor $(if ($rowStatus -eq 'Guncel') { 'Green' } else { 'Yellow' }) }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'npm (-g)'
                    Status     = $rowStatus
                    Action     = $rowAction
                    Diagnostic = $rowDiag
                })
            } else {
                $lsInfo = & $getNpmFiltered 15
                $validNpmPkgs = @($lsInfo.Valid)
                $skippedLocalInvalid = $lsInfo.Skipped
                if (-not $Silent) { Write-Host "     -> npm paketleri guncelleniyor (npm update -g)..." -ForegroundColor Yellow }

                if ($validNpmPkgs.Count -eq 0) {
                    $upArgs = @('update', '-g')
                    if ($Force) { $upArgs += '--force' }
                    $procRes = Invoke-ArsenikCliProcess -FilePath $npmExe -ArgumentList $upArgs -TimeoutSeconds 90
                    $isOk = ($procRes.ExitCode -eq 0)
                    $diagMsg = if ($isOk -and $skippedLocalInvalid -gt 0) { "Basarili ($skippedLocalInvalid yerel/surumsuz atlandi)" } else { $procRes.Diagnostic }
                    if (-not $Silent) { Write-Host ("     -> " + $(if ($isOk) { "[OK] npm paketleri guncellendi." } else { "[!] npm: $diagMsg" })) -ForegroundColor $(if ($isOk) { 'Green' } else { 'Yellow' }) }
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'npm (-g)'
                        Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                        Action     = 'npm update -g'
                        Diagnostic = $diagMsg
                    })
                } else {
                    $npmState = @{
                        Ok           = 0
                        Unresolvable = 0
                        Locked       = 0
                        HardFail     = 0
                        LockedNames  = [System.Collections.Generic.List[string]]::new()
                        FailedNames  = [System.Collections.Generic.List[string]]::new()
                    }

                    $runNpmBatch = {
                        param([string[]]$Batch)
                        if (-not $Batch -or $Batch.Count -eq 0) { return }
                        $bArgs = @('update', '-g', '--no-audit', '--no-fund') + $Batch
                        if ($Force) { $bArgs += '--force' }
                        $bRes = Invoke-ArsenikCliProcess -FilePath $npmExe -ArgumentList $bArgs -TimeoutSeconds 60
                        $bLog = Remove-ArsenikAnsiAndSpinner -Text $bRes.CombinedLog

                        if ($bRes.ExitCode -eq 0) {
                            $npmState.Ok += $Batch.Count
                            return
                        }

                        if ($Batch.Count -gt 1 -and ($bRes.TimedOut -or ($bLog -match '(?i)ENOVERSIONS|E404|EUNSUPPORTEDPROTOCOL|EINVALIDTAGNAME|EBUSY|EPERM|ENOTEMPTY|EACCES|ETARGET|ERESOLVE'))) {
                            $mid = [int][math]::Floor($Batch.Count / 2)
                            $left  = @($Batch[0..($mid - 1)])
                            $right = @($Batch[$mid..($Batch.Count - 1)])
                            & $runNpmBatch -Batch $left
                            & $runNpmBatch -Batch $right
                            return
                        }

                        if ($Batch.Count -eq 1) {
                            $pkgOne = $Batch[0]
                            if ((-not $bRes.TimedOut) -and ($bLog -match '(?i)ENOVERSIONS|E404|EUNSUPPORTEDPROTOCOL|EINVALIDTAGNAME|ETARGET')) {
                                $npmState.Unresolvable++
                            } elseif ((-not $bRes.TimedOut) -and ($bLog -match '(?i)EBUSY|EPERM|ENOTEMPTY|EACCES')) {
                                $npmState.Locked++
                                $npmState.LockedNames.Add($pkgOne)
                            } else {
                                $npmState.HardFail++
                                $npmState.FailedNames.Add($pkgOne)
                            }
                            return
                        }

                        $npmState.HardFail += $Batch.Count
                    }

                    $chunkSize = 6
                    for ($ci = 0; $ci -lt $validNpmPkgs.Count; $ci += $chunkSize) {
                        $endIdx = [math]::Min($ci + $chunkSize - 1, $validNpmPkgs.Count - 1)
                        $chunk = @($validNpmPkgs[$ci..$endIdx])
                        & $runNpmBatch -Batch $chunk
                    }

                    $totalSkipped = $skippedLocalInvalid + $npmState.Unresolvable
                    if ($npmState.HardFail -gt 0) {
                        $npmStatus = 'Basarisiz'
                        $npmAction = 'npm update -g (izole)'
                        $npmDiag   = "Kismi hata ($($npmState.Ok) guncel, $($npmState.HardFail) basarisiz, $($npmState.Locked) kilitli, $totalSkipped atlandi)"
                    } elseif ($npmState.Locked -gt 0) {
                        $npmStatus = 'Kilitli (Aktif surec)'
                        $npmAction = 'npm update -g (izole)'
                        $npmDiag   = "Acik Node/MCP kilitli: $($npmState.LockedNames -join ', ') ($($npmState.Ok) guncel, $totalSkipped atlandi)"
                    } else {
                        $npmStatus = 'Basarili'
                        $npmAction = if ($npmState.Unresolvable -gt 0) { 'npm update -g (izole)' } else { 'npm update -g' }
                        $npmDiag   = if ($totalSkipped -gt 0) { "Basarili ($($npmState.Ok) guncel, $totalSkipped unresolvable/yerel atlandi)" } else { 'Basarili' }
                    }

                    if (-not $Silent) { Write-Host ("     -> " + $(if ($npmStatus -eq 'Basarili') { "[OK] npm: $npmDiag" } else { "[!] npm ($npmStatus): $npmDiag" })) -ForegroundColor $(if ($npmStatus -eq 'Basarili') { 'Green' } else { 'Yellow' }) }
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'npm (-g)'
                        Status     = $npmStatus
                        Action     = $npmAction
                        Diagnostic = $npmDiag
                    })
                }
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'npm (-g)'
                Status     = 'Atlandi'
                Action     = 'npm bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 2. PIP / PIPX (Python)
    if (& $shouldRunTool @('pip')) {
        if ($pipExe) {
            if (-not $Silent) { Write-Host "  [2/10] pip paketleri taraniyor..." -ForegroundColor Cyan }
            if ($isSimulation) {
                $scanProc = if ($uvExe -and $resolvedPython) {
                    Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('pip', 'list', '--outdated', '--python', $resolvedPython, '--format=json') -TimeoutSeconds 5
                } else {
                    Invoke-ArsenikCliProcess -FilePath $pipExe -ArgumentList @('list', '--outdated', '--format=json') -TimeoutSeconds 5
                }
                $cleanPipOut = Remove-ArsenikAnsiAndSpinner -Text $scanProc.Output
                $outdatedCount = 0
                $arrIdx = $cleanPipOut.IndexOf('[')
                if ($arrIdx -ge 0) {
                    try {
                        $json = $cleanPipOut.Substring($arrIdx) | ConvertFrom-Json
                        if ($json) { $outdatedCount = @($json).Count }
                    } catch { $null = $_ }
                }
                if ($scanProc.TimedOut) {
                    $rowStatus = 'Tarama Siniri (5s)'
                    $rowAction = 'pip list --outdated (5s siniri)'
                    $rowDiag   = 'Tarama Siniri (5s)'
                } else {
                    $rowStatus = if ($outdatedCount -gt 0) { 'Guncelleme Var' } else { 'Guncel' }
                    $rowAction = if ($uvExe -and $resolvedPython) { "uv pip list --outdated ($outdatedCount paket)" } else { "pip list --outdated ($outdatedCount paket)" }
                    $rowDiag   = 'Basarili'
                }
                if (-not $Silent) { Write-Host ("     -> pip: " + $(if ($scanProc.TimedOut) { 'Tarama Siniri (5s)' } elseif ($outdatedCount -gt 0) { "Guncelleme Var ($outdatedCount paket)" } else { 'Guncel' })) -ForegroundColor $(if ($outdatedCount -gt 0 -or $scanProc.TimedOut) { 'Yellow' } else { 'Green' }) }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'pip'
                    Status     = $rowStatus
                    Action     = $rowAction
                    Diagnostic = $rowDiag
                })
            } else {
                # Guard uv upgrade strictly to pip-managed uv
                $isUvPipManaged = $false
                if ($uvExe) {
                    if ($uvExe -match '(?i)\\Python[^\\]*\\Scripts\\uv\.exe$') {
                        $isUvPipManaged = $true
                    } else {
                        $showUv = Invoke-ArsenikCliProcess -FilePath $pipExe -ArgumentList @('show', 'uv') -TimeoutSeconds 10
                        if ($showUv.ExitCode -eq 0) { $isUvPipManaged = $true }
                    }
                }
                $pipTargets = @('pip')
                if ($isUvPipManaged) { $pipTargets += 'uv' }

                if (-not $Silent) { Write-Host ("     -> pip motoru guncelleniyor ({0})..." -f ($pipTargets -join ', ')) -ForegroundColor Yellow }
                $procRes = if ($resolvedPython) {
                    Invoke-ArsenikCliProcess -FilePath $resolvedPython -ArgumentList (@('-m', 'pip', 'install', '--upgrade') + $pipTargets) -TimeoutSeconds 180
                } else {
                    Invoke-ArsenikCliProcess -FilePath $pipExe -ArgumentList (@('install', '--upgrade') + $pipTargets) -TimeoutSeconds 180
                }
                $isOk = ($procRes.ExitCode -eq 0)
                $actionStr = 'pip install --upgrade ' + ($pipTargets -join ' ')
                $diagStr = $procRes.Diagnostic

                if ($isOk -and $IncludePipPackages) {
                    $outdatedList = @()
                    $listProc = if ($uvExe -and $resolvedPython) {
                        Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('pip', 'list', '--outdated', '--python', $resolvedPython, '--format=json') -TimeoutSeconds 30
                    } elseif ($resolvedPython) {
                        Invoke-ArsenikCliProcess -FilePath $resolvedPython -ArgumentList @('-m', 'pip', 'list', '--outdated', '--format=json') -TimeoutSeconds 60
                    } else {
                        Invoke-ArsenikCliProcess -FilePath $pipExe -ArgumentList @('list', '--outdated', '--format=json') -TimeoutSeconds 60
                    }
                    $cleanListOut = Remove-ArsenikAnsiAndSpinner -Text $listProc.Output
                    $arrIdx = $cleanListOut.IndexOf('[')
                    if ($arrIdx -ge 0) {
                        try {
                            $parsed = $cleanListOut.Substring($arrIdx) | ConvertFrom-Json
                            $outdatedList = @($parsed | ForEach-Object { [string]$_.name } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_ -notin @('pip', 'uv') })
                        } catch { $null = $_ }
                    }
                    if ($outdatedList.Count -gt 0) {
                        $pkgUpRes = if ($uvExe -and $resolvedPython) {
                            Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList (@('pip', 'install', '--python', $resolvedPython, '--upgrade') + $outdatedList) -TimeoutSeconds 300
                        } elseif ($resolvedPython) {
                            Invoke-ArsenikCliProcess -FilePath $resolvedPython -ArgumentList (@('-m', 'pip', 'install', '--upgrade') + $outdatedList) -TimeoutSeconds 300
                        } else {
                            Invoke-ArsenikCliProcess -FilePath $pipExe -ArgumentList (@('install', '--upgrade') + $outdatedList) -TimeoutSeconds 300
                        }
                        if ($pkgUpRes.ExitCode -ne 0) {
                            $isOk = $false
                            $diagStr = "pip/uv ok; paket guncelleme: $($pkgUpRes.Diagnostic)"
                        } else {
                            $diagStr = "Basarili ($($outdatedList.Count) ek paket guncellendi)"
                        }
                        $actionStr = "$actionStr (+$($outdatedList.Count) paket)"
                    }
                }

                if (-not $Silent) { Write-Host ("     -> " + $(if ($isOk) { "[OK] pip guncellendi." } else { "[!] pip: " + $diagStr })) -ForegroundColor $(if ($isOk) { 'Green' } else { 'Yellow' }) }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'pip'
                    Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                    Action     = $actionStr
                    Diagnostic = $diagStr
                })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'pip'
                Status     = 'Atlandi'
                Action     = 'pip bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # pipx
    if (& $shouldRunTool @('pipx')) {
        $pipxCmd = Get-Command pipx.exe, pipx -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($pipxCmd) {
            $pipxExe = $pipxCmd.Source
            if ($isSimulation) {
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'pipx'
                    Status     = 'Guncel'
                    Action     = 'pipx list'
                    Diagnostic = 'Basarili'
                })
            } else {
                $procRes = Invoke-ArsenikCliProcess -FilePath $pipxExe -ArgumentList @('upgrade-all') -TimeoutSeconds 180
                $isOk = ($procRes.ExitCode -eq 0)
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'pipx'
                    Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                    Action     = 'pipx upgrade-all'
                    Diagnostic = $procRes.Diagnostic
                })
            }
        }
    }

    # 3. Cargo (Rust)
    if (& $shouldRunTool @('cargo')) {
        $cargoCmd = Get-Command cargo.exe, cargo -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cargoCmd) {
            if (-not $Silent) { Write-Host "  [3/10] cargo paketleri denetleniyor..." -ForegroundColor Cyan }
            $cargoExe = $cargoCmd.Source
            $cargoUpdateCmd = Get-Command cargo-install-update.exe, cargo-install-update -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($cargoUpdateCmd) {
                if ($isSimulation) {
                    if (-not $Silent) { Write-Host "     -> cargo: cargo install-update simule edildi." -ForegroundColor Green }
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'cargo'
                        Status     = 'Guncel'
                        Action     = 'cargo install-update -l'
                        Diagnostic = 'Basarili'
                    })
                } else {
                    $procRes = Invoke-ArsenikCliProcess -FilePath $cargoExe -ArgumentList @('install-update', '-a') -TimeoutSeconds 180
                    $isOk = ($procRes.ExitCode -eq 0)
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'cargo'
                        Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                        Action     = 'cargo install-update -a'
                        Diagnostic = $procRes.Diagnostic
                    })
                }
            } else {
                if (-not $Silent) { Write-Host "     -> cargo kurulu, ancak cargo-install-update eklentisi yok." -ForegroundColor DarkGray }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'cargo'
                    Status     = 'Guncel'
                    Action     = 'cargo kurulu (cargo-install-update opsiyonel)'
                    Diagnostic = 'Basarili'
                })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'cargo'
                Status     = 'Atlandi'
                Action     = 'cargo bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 4. Dotnet Tool
    if (& $shouldRunTool @('dotnet', 'dotnet tool')) {
        $dotnetCmd = Get-Command dotnet.exe, dotnet -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($dotnetCmd) {
            if (-not $Silent) { Write-Host "  [4/10] dotnet tool bilesenleri taraniyor..." -ForegroundColor Cyan }
            $dotnetExe = $dotnetCmd.Source
            $dotnetTimeout = if ($isSimulation) { 3 } else { 15 }
            $chkProc = Invoke-ArsenikCliProcess -FilePath $dotnetExe -ArgumentList @('tool', 'list', '-g') -TimeoutSeconds $dotnetTimeout
            $cleanDotnetLog = Remove-ArsenikAnsiAndSpinner -Text $chkProc.CombinedLog
            if ($chkProc.TimedOut) {
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'dotnet tool'
                    Status     = if ($isSimulation) { 'Tarama Siniri (3s)' } else { 'Basarisiz' }
                    Action     = 'dotnet tool list -g'
                    Diagnostic = $chkProc.Diagnostic
                })
            } elseif ($cleanDotnetLog -match 'No .NET SDKs were found') {
                if (-not $Silent) { Write-Host "     -> dotnet: Sadece .NET Runtime kurulu (SDK bulunamadi)." -ForegroundColor DarkGray }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'dotnet tool'
                    Status     = 'Atlandi'
                    Action     = 'Sadece Runtime mevcut'
                    Diagnostic = 'Tool Not In PATH (SDK Eksik)'
                })
            } else {
                if ($isSimulation) {
                    if (-not $Silent) { Write-Host "     -> dotnet tool list -g tamamlandi." -ForegroundColor Green }
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'dotnet tool'
                        Status     = 'Guncel'
                        Action     = 'dotnet tool list -g'
                        Diagnostic = 'Basarili'
                    })
                } else {
                    $procRes = Invoke-ArsenikCliProcess -FilePath $dotnetExe -ArgumentList @('tool', 'update', '-g', '--all') -TimeoutSeconds 180
                    $isOk = ($procRes.ExitCode -eq 0)
                    if (-not $Silent) { Write-Host ("     -> " + $(if ($isOk) { "[OK] dotnet global tools guncellendi." } else { "[!] dotnet tool: " + $procRes.Diagnostic })) -ForegroundColor $(if ($isOk) { 'Green' } else { 'Yellow' }) }
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'dotnet tool'
                        Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                        Action     = 'dotnet tool update -g --all'
                        Diagnostic = $procRes.Diagnostic
                    })
                }
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'dotnet tool'
                Status     = 'Atlandi'
                Action     = 'dotnet bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 5. UV (Fast Python Packaging)
    if (& $shouldRunTool @('uv')) {
        if ($uvExe) {
            if (-not $Silent) { Write-Host "  [5/10] uv araclari taraniyor..." -ForegroundColor Cyan }
            if ($isSimulation) {
                $scanProc = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('tool', 'list') -TimeoutSeconds 3
                if (-not $Silent) { Write-Host ("     -> uv: " + $(if ($scanProc.TimedOut) { 'Tarama Siniri (3s)' } else { 'tool listesi tarandi.' })) -ForegroundColor $(if ($scanProc.TimedOut) { 'Yellow' } else { 'Green' }) }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'uv'
                    Status     = if ($scanProc.TimedOut) { 'Tarama Siniri (3s)' } else { 'Guncel' }
                    Action     = 'uv tool list'
                    Diagnostic = if ($scanProc.TimedOut) { 'Tarama Siniri (3s)' } else { 'Basarili' }
                })
            } else {
                if (-not $Silent) { Write-Host "     -> uv araclari ve motor denetleniyor..." -ForegroundColor Yellow }
                $upTools = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('tool', 'upgrade', '--all') -TimeoutSeconds 180
                $cleanUpToolsLog = Remove-ArsenikAnsiAndSpinner -Text $upTools.CombinedLog

                $toolsOk = ($upTools.ExitCode -eq 0)
                $lockedTools = [System.Collections.Generic.List[string]]::new()
                $failedTools = [System.Collections.Generic.List[string]]::new()
                $upgradedCount = 0

                if (-not $toolsOk -and ($cleanUpToolsLog -match '(?i)os error 32|being used by another process')) {
                    $listProc = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('tool', 'list') -TimeoutSeconds 10
                    $cleanList = Remove-ArsenikAnsiAndSpinner -Text $listProc.Output
                    $toolNames = [System.Collections.Generic.List[string]]::new()
                    foreach ($line in ($cleanList -split "`r?`n")) {
                        if ($line -cmatch '^([A-Za-z0-9._-]+)\s+v\S+') {
                            $toolNames.Add($Matches[1])
                        }
                    }
                    foreach ($tn in $toolNames) {
                        $tRes = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('tool', 'upgrade', $tn) -TimeoutSeconds 60
                        $tLog = Remove-ArsenikAnsiAndSpinner -Text $tRes.CombinedLog
                        if ($tRes.ExitCode -eq 0) {
                            $upgradedCount++
                        } elseif ((-not $tRes.TimedOut) -and ($tLog -match '(?i)os error 32|being used by another process')) {
                            $lockedTools.Add($tn)
                        } else {
                            $failedTools.Add($tn)
                        }
                    }
                    $toolsOk = ($failedTools.Count -eq 0)
                }

                $upSelf = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('self', 'update') -TimeoutSeconds 60
                $cleanSelfLog = Remove-ArsenikAnsiAndSpinner -Text $upSelf.CombinedLog
                $selfManagedByPip = ($upSelf.ExitCode -eq 2 -and $cleanSelfLog -match '(?i)Self-update is only available for uv binaries installed via the standalone installation scripts')
                $selfOk = ($upSelf.ExitCode -eq 0 -or $selfManagedByPip)

                $overallOk = ($toolsOk -and $selfOk)
                if ($lockedTools.Count -gt 0 -and $failedTools.Count -eq 0 -and $selfOk) {
                    $rowStatus = 'Kilitli (Aktif surec)'
                    $rowDiag = "Acik MCP/surec kilitli: $($lockedTools -join ', ') ($upgradedCount diger arac guncel)"
                } elseif ($overallOk) {
                    $rowStatus = 'Basarili'
                    $rowDiag = if ($selfManagedByPip) { 'Basarili (uv pip ile yonetiliyor)' } else { 'Basarili' }
                } else {
                    $rowStatus = 'Basarisiz'
                    if (-not $toolsOk) {
                        $rowDiag = if ($failedTools.Count -gt 0) { "Basarisiz araclar: $($failedTools -join ', ')" } else { $upTools.Diagnostic }
                    } else {
                        $rowDiag = "uv self update: $($upSelf.Diagnostic)"
                    }
                }

                if (-not $Silent) { Write-Host ("     -> " + $(if ($rowStatus -eq 'Basarili') { "[OK] uv: $rowDiag" } else { "[!] uv ($rowStatus): $rowDiag" })) -ForegroundColor $(if ($rowStatus -eq 'Basarili') { 'Green' } else { 'Yellow' }) }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'uv'
                    Status     = $rowStatus
                    Action     = if ($selfManagedByPip) { 'uv tool upgrade --all (pip-uv)' } else { 'uv tool upgrade --all & uv self update' }
                    Diagnostic = $rowDiag
                })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'uv'
                Status     = 'Atlandi'
                Action     = 'uv bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 6. Scoop
    if (& $shouldRunTool @('scoop')) {
        $scoopCmd = Get-Command scoop.cmd, scoop.exe, scoop.ps1, scoop -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($scoopCmd) {
            if (-not $Silent) { Write-Host "  [6/10] scoop paketleri taraniyor..." -ForegroundColor Cyan }
            $scoopExe = $scoopCmd.Source
            if ($isSimulation) {
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'scoop'
                    Status     = 'Guncel'
                    Action     = 'scoop status'
                    Diagnostic = 'Basarili'
                })
            } else {
                $isScoopPs1 = [string]::Equals([System.IO.Path]::GetExtension($scoopExe), '.ps1', [StringComparison]::OrdinalIgnoreCase)
                if ($isScoopPs1) {
                    $psHost = (Get-Process -Id $PID).Path
                    if (-not $psHost -or [System.IO.Path]::GetFileName($psHost) -notin @('pwsh.exe', 'powershell.exe')) {
                        $psHost = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
                    }
                    $procRes = Invoke-ArsenikCliProcess -FilePath $psHost -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scoopExe, 'update', '*') -TimeoutSeconds 180
                } else {
                    $procRes = Invoke-ArsenikCliProcess -FilePath $scoopExe -ArgumentList @('update', '*') -TimeoutSeconds 180
                }
                $isOk = ($procRes.ExitCode -eq 0)
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'scoop'
                    Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                    Action     = 'scoop update *'
                    Diagnostic = $procRes.Diagnostic
                })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'scoop'
                Status     = 'Atlandi'
                Action     = 'scoop bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 7. Chocolatey
    if (& $shouldRunTool @('choco', 'chocolatey')) {
        $chocoCmd = Get-Command choco.exe, choco -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($chocoCmd) {
            if (-not $Silent) { Write-Host "  [7/10] chocolatey paketleri taraniyor..." -ForegroundColor Cyan }
            $chocoExe = $chocoCmd.Source
            if ($isSimulation) {
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'chocolatey'
                    Status     = 'Guncel'
                    Action     = 'choco outdated'
                    Diagnostic = 'Basarili'
                })
            } else {
                $procRes = Invoke-ArsenikCliProcess -FilePath $chocoExe -ArgumentList @('upgrade', 'all', '-y') -TimeoutSeconds 180
                $isOk = ($procRes.ExitCode -eq 0)
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'chocolatey'
                    Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                    Action     = 'choco upgrade all -y'
                    Diagnostic = $procRes.Diagnostic
                })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'chocolatey'
                Status     = 'Atlandi'
                Action     = 'choco bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 8. GitHub CLI (gh extensions)
    if (& $shouldRunTool @('gh')) {
        $ghCmd = Get-Command gh.exe, gh -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($ghCmd) {
            if (-not $Silent) { Write-Host "  [8/10] GitHub CLI (gh) eklentileri taraniyor..." -ForegroundColor Cyan }
            $ghExe = $ghCmd.Source
            if ($isSimulation) {
                $scanProc = Invoke-ArsenikCliProcess -FilePath $ghExe -ArgumentList @('extension', 'list') -TimeoutSeconds 3
                if (-not $Silent) { Write-Host ("     -> gh: " + $(if ($scanProc.TimedOut) { 'Tarama Siniri (3s)' } else { 'eklenti taramasi tamamlandi.' })) -ForegroundColor $(if ($scanProc.TimedOut) { 'Yellow' } else { 'Green' }) }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'gh'
                    Status     = if ($scanProc.TimedOut) { 'Tarama Siniri (3s)' } else { 'Guncel' }
                    Action     = 'gh extension list'
                    Diagnostic = if ($scanProc.TimedOut) { 'Tarama Siniri (3s)' } else { 'Basarili' }
                })
            } else {
                $procRes = Invoke-ArsenikCliProcess -FilePath $ghExe -ArgumentList @('extension', 'upgrade', '--all') -TimeoutSeconds 180
                $isOk = ($procRes.ExitCode -eq 0)
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'gh'
                    Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                    Action     = 'gh extension upgrade --all'
                    Diagnostic = $procRes.Diagnostic
                })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'gh'
                Status     = 'Atlandi'
                Action     = 'gh bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 9. PNPM (Global)
    if (& $shouldRunTool @('pnpm', 'pnpm (-g)')) {
        $pnpmCmd = Get-Command pnpm.cmd, pnpm.exe, pnpm -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($pnpmCmd) {
            if (-not $Silent) { Write-Host "  [9/10] pnpm (-g) paketleri taraniyor..." -ForegroundColor Cyan }
            $pnpmExe = $pnpmCmd.Source
            if ($isSimulation) {
                $cliResults.Add([PSCustomObject]@{ Tool = 'pnpm (-g)'; Status = 'Guncel'; Action = 'pnpm list -g --depth=0'; Diagnostic = 'Basarili' })
            } else {
                $lsProc = Invoke-ArsenikCliProcess -FilePath $pnpmExe -ArgumentList @('ls', '-g', '--depth=0') -TimeoutSeconds 10
                $cleanPnpmLs = Remove-ArsenikAnsiAndSpinner -Text $lsProc.CombinedLog
                if ($lsProc.ExitCode -eq 0 -and ([string]::IsNullOrWhiteSpace($cleanPnpmLs) -or $cleanPnpmLs -match '(?i)No global packages found')) {
                    if (-not $Silent) { Write-Host "     -> [OK] pnpm: 0 global paket (guncel)." -ForegroundColor Green }
                    $cliResults.Add([PSCustomObject]@{ Tool = 'pnpm (-g)'; Status = 'Guncel'; Action = 'pnpm ls -g (0 paket)'; Diagnostic = 'Basarili (0 global paket)' })
                } else {
                    $procRes = Invoke-ArsenikCliProcess -FilePath $pnpmExe -ArgumentList @('update', '-g') -TimeoutSeconds 180
                    $isOk = ($procRes.ExitCode -eq 0)
                    $cliResults.Add([PSCustomObject]@{ Tool = 'pnpm (-g)'; Status = if ($isOk) { 'Basarili' } else { 'Basarisiz' }; Action = 'pnpm update -g'; Diagnostic = $procRes.Diagnostic })
                }
            }
        } else {
            $cliResults.Add([PSCustomObject]@{ Tool = 'pnpm (-g)'; Status = 'Atlandi'; Action = 'pnpm bulunamadi'; Diagnostic = 'Tool Not In PATH' })
        }
    }

    # 10. Bun
    if (& $shouldRunTool @('bun')) {
        $bunCmd = Get-Command bun.exe, bun -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($bunCmd) {
            if (-not $Silent) { Write-Host "  [10/10] bun denetleniyor..." -ForegroundColor Cyan }
            $bunExe = $bunCmd.Source
            if ($isSimulation) {
                $cliResults.Add([PSCustomObject]@{ Tool = 'bun'; Status = 'Guncel'; Action = 'bun --version'; Diagnostic = 'Basarili' })
            } else {
                $procRes = Invoke-ArsenikCliProcess -FilePath $bunExe -ArgumentList @('upgrade') -TimeoutSeconds 120
                $isOk = ($procRes.ExitCode -eq 0)
                $cliResults.Add([PSCustomObject]@{ Tool = 'bun'; Status = if ($isOk) { 'Basarili' } else { 'Basarisiz' }; Action = 'bun upgrade'; Diagnostic = $procRes.Diagnostic })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{ Tool = 'bun'; Status = 'Atlandi'; Action = 'bun bulunamadi'; Diagnostic = 'Tool Not In PATH' })
        }
    }

    # 11. Optional PowerShell Modules (-IncludeModules; zero-network in DryRun)
    if ($IncludeModules -and (& $shouldRunTool @('modules', 'psmodules', 'powershell modules'))) {
        if ($isSimulation) {
            $modNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($mp in (($env:PSModulePath -split ';') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
                if ([System.IO.Directory]::Exists($mp)) {
                    try {
                        foreach ($dir in [System.IO.Directory]::EnumerateDirectories($mp)) {
                            $null = $modNames.Add([System.IO.Path]::GetFileName($dir))
                        }
                    } catch { $null = $_ }
                }
            }
            $localModCount = $modNames.Count
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'psmodules'
                Status     = 'Guncel'
                Action     = "Get-Module ($localModCount yerel modul)"
                Diagnostic = 'Basarili (DryRun ag taramasi kapali)'
            })
        } else {
            try {
                if (Get-Command Update-PSResource -ErrorAction SilentlyContinue) {
                    Update-PSResource -TrustRepository -ErrorAction Stop
                    $cliResults.Add([PSCustomObject]@{ Tool = 'psmodules'; Status = 'Basarili'; Action = 'Update-PSResource'; Diagnostic = 'Basarili' })
                } elseif (Get-Command Update-Module -ErrorAction SilentlyContinue) {
                    Update-Module -ErrorAction Stop
                    $cliResults.Add([PSCustomObject]@{ Tool = 'psmodules'; Status = 'Basarili'; Action = 'Update-Module'; Diagnostic = 'Basarili' })
                } else {
                    $cliResults.Add([PSCustomObject]@{ Tool = 'psmodules'; Status = 'Atlandi'; Action = 'PSResourceGet/PowerShellGet yok'; Diagnostic = 'Tool Not Found' })
                }
            } catch {
                $cliResults.Add([PSCustomObject]@{ Tool = 'psmodules'; Status = 'Basarisiz'; Action = 'PS Module Update'; Diagnostic = $_.Exception.Message })
            }
        }
    }

    # Standalone CLI Report (Arsenik Night TrueColor)
    if (-not $Silent) {
        Write-ArsenikBanner -Title 'CLI ARACLARI GUNCELLEME VE TESHIS RAPORU' -Accent 'Purple' -Width 78
        foreach ($r in $cliResults) {
            $lvl = switch -Wildcard ($r.Status) {
                'Basarili'       { 'OK' }
                'Guncel'         { 'OK' }
                'Atlandi'        { 'Skip' }
                '*Guncelleme*'   { 'Warn' }
                'Kismi*'         { 'Warn' }
                'Tarama Siniri*' { 'Warn' }
                'Kilitli*'       { 'Warn' }
                default          { 'Err' }
            }
            $badge = Format-ArsenikBadge -Text $r.Status -Level $lvl
            Write-Host ("   {0} {1,-14} | {2,-32} | {3}" -f $badge, $r.Tool, (Format-ArsenikTruncate -Text $r.Action -MaxLength 32), $r.Diagnostic)
        }
        Write-Host ''
    }

    return $cliResults
}

function global:cli-guncelle {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [switch]$DryRun,
        [switch]$Silent,
        [switch]$Force,
        [switch]$IncludePipPackages,
        [switch]$IncludeModules,
        [string[]]$Tool = @(),
        [string[]]$Exclude = @()
    )
    if ($PSBoundParameters.ContainsKey('WhatIf') -or $DryRun -or $WhatIfPreference -or $PSCmdlet.ShouldProcess('CLI Araclari', 'cli-guncelle')) {
        cliguncelle @PSBoundParameters
    }
}

# ==============================================================================
#  SURUCU (DRIVER) GUNCELLEME VE DONANIM DENETIMI
# ==============================================================================


function global:driverguncelle {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [switch]$ProblemOnly,
        [switch]$Scan,
        [switch]$Install,
        [switch]$MicrosoftUpdate,
        [switch]$AutoReboot,
        [switch]$Offline,
        [Alias('List')]
        [switch]$ListAll,
        [switch]$Advanced,
        [string]$DriversPath,
        [switch]$DryRun,
        [switch]$ListOnly,
        [switch]$Silent,
        [switch]$Force
    )

    $isAdmin = Test-KaanProfileElevated -Quiet

    # 0. Hizli Salt-Okunur Sorunlu Aygit Taramasi (-ProblemOnly)
    if ($ProblemOnly) {
        Write-Host "  -> Sorunlu veya eksik PnP donanimlari denetleniyor (pnputil /enum-devices /problem)..." -ForegroundColor Gray
        if (Get-Command 'pnputil.exe' -ErrorAction SilentlyContinue) {
            $pnpOut = & pnputil.exe /enum-devices /problem 2>&1
            $pnpOut | ForEach-Object { Write-Host ("   " + $_) -ForegroundColor Gray }
        } else {
            $problemDevices = @(Get-PnpDevice -Status Error,Degraded,Unknown -ErrorAction SilentlyContinue)
            if ($problemDevices.Count -gt 0) {
                Write-Host ("  [!] {0} adet sorunlu donanim aygiti bulundu:" -f $problemDevices.Count) -ForegroundColor Yellow
                $problemDevices | Select-Object Status, Class, FriendlyName, InstanceId | Format-Table -AutoSize
            } else {
                Write-Host "  [OK] Sorunlu PnP aygiti bulunamadi." -ForegroundColor Green
            }
        }
        return
    }

    # 1. Donanim Degisikliklerini Tara (-Scan)
    if ($Scan) {
        if (-not $isAdmin) {
            Write-Host "  [!] Donanim taramasi (pnputil /scan-devices) icin Yonetici (Administrator) yetkisi gereklidir." -ForegroundColor Yellow
            Write-Host "      Tavsiye: Yonetici olarak calistirmak icin: 'yukselt donanim-guncelle -Scan'" -ForegroundColor DarkGray
            return
        }
        Write-Host "  -> Donanim degisiklikleri taranıyor (pnputil /scan-devices)..." -ForegroundColor Cyan
        if (Get-Command 'pnputil.exe' -ErrorAction SilentlyContinue) {
            & pnputil.exe /scan-devices | Out-Host
        }
        Write-Host "  [OK] Donanim taramasi tamamlandi." -ForegroundColor Green
        return
    }

    # 2. Surucu Listeleme (-List / -ListAll)
    if ($ListAll -or $ListOnly) {
        driver-liste
        return
    }

    $isSimulation = ($PSBoundParameters.ContainsKey('WhatIf') -and [bool]$PSBoundParameters['WhatIf']) -or [bool]$WhatIfPreference -or [bool]$DryRun
    if ($isSimulation -and -not $Install -and -not $DriversPath) {
        Write-Host "  [WhatIf / DryRun] PnP donanim ve surucu kontrolu yapildi (degisiklik uygulanmadi)." -ForegroundColor DarkYellow
        return
    }
    if (-not $isSimulation) { $null = $PSCmdlet.ShouldProcess('Donanim Suruculeri', 'driverguncelle') }

    if ($Install -and -not $isAdmin) {
        Write-Host "  [!] Surucu kurmak icin Yonetici (Administrator) yetkisi gereklidir." -ForegroundColor Yellow
        Write-Host "      Tavsiye: Yonetici olarak calistirmak icin terminale 'yukselt donanim-guncelle -Install' veya 'yukselt donanım-güncelle -Install' yazabilirsiniz." -ForegroundColor DarkGray
        return
    }

    $root = Get-KaanUtilRoot
    $repairScript = if ($root) { Join-Path $root 'scripts\driverguncelle.ps1' } else { $null }
    if ($repairScript -and (Test-Path -LiteralPath $repairScript -PathType Leaf) -and ($Install -or $Advanced -or $DriversPath)) {
        $forward = @{}
        $validParams = @('Install', 'AutoReboot', 'Offline', 'ListAll', 'Advanced', 'DriversPath', 'DryRun')
        foreach ($name in $PSBoundParameters.Keys) {
            if ($name -eq 'WhatIf') {
                $forward['DryRun'] = [bool]$PSBoundParameters['WhatIf']
            } elseif ($validParams -contains $name) {
                $forward[$name] = $PSBoundParameters[$name]
            }
        }
        if ($ListOnly) { $forward.Remove('Install') }
        & $repairScript @forward
        return
    }

    Write-ArsenikBanner -Title 'DRIVER GUNCELLE | Windows Aygit & Donanim Surucu Motoru' -Accent 'Cyan'

    # 1. PnP Aygit Saglik Taramasi
    Write-Host "  -> Sorunlu veya eksik PnP donanimlari denetleniyor..." -ForegroundColor Gray
    $problemDevices = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' })
    if ($problemDevices.Count -gt 0) {
        Write-Host ("  [!] {0} adet sorunlu veya eksik suruculu aygit tespit edildi:" -f $problemDevices.Count) -ForegroundColor Yellow
        $problemDevices | Select-Object Status, Class, FriendlyName, InstanceId | Format-Table -AutoSize
    } else {
        Write-Host "  [OK] Tum PnP donanim aygitlari saglikli durumda." -ForegroundColor Green
    }

    # 2. Microsoft Update Catalog Surucu Taramasi (PSWindowsUpdate veya yerel COM API)
    # Eger yerel bir -DriversPath belirtilmisse, Microsoft Update Catalog taramasi yalnizca -MicrosoftUpdate belirtildiginde yapilir.
    $driverFound = $false
    if (-not $DriversPath -or $MicrosoftUpdate) {
        if (Get-Module -ListAvailable -Name PSWindowsUpdate) {
            Write-Host "  -> Microsoft Update Catalog uzerinden guncel suruculer taranıyor (PSWindowsUpdate)..." -ForegroundColor Gray
            try {
                Import-Module PSWindowsUpdate -ErrorAction SilentlyContinue
                $driverUpdates = @(Get-WindowsUpdate -MicrosoftUpdate -Category "Drivers" -ErrorAction SilentlyContinue)
                if ($driverUpdates.Count -gt 0) {
                    $driverFound = $true
                    Write-Host ("  [*] {0} adet resmi donanim surucu guncellemesi mevcut:" -f $driverUpdates.Count) -ForegroundColor Cyan
                    $driverUpdates | Select-Object Title, KB, Size | Format-Table -AutoSize
                    if ($Install -and -not $isSimulation) {
                        Write-Host "  -> Suruculer yukleniyor (Otomatik yeniden baslatma kapali)..." -ForegroundColor Yellow
                        Get-WindowsUpdate -MicrosoftUpdate -Category "Drivers" -AcceptAll -Install -AutoReboot:$AutoReboot | Out-Host
                        Write-Host "  [OK] Surucu kurulumlari tamamlandi." -ForegroundColor Green
                    } elseif ($Install -and $isSimulation) {
                        Write-Host "  [SIM] DryRun/WhatIf aktif: surucu kurulumu simule edildi." -ForegroundColor DarkYellow
                    } elseif (-not $Install) {
                        Write-Host "  (Suruculeri kurmak icin: donanim-guncelle -Install)" -ForegroundColor DarkGray
                    }
                }
            } catch {
                Write-Host ("  [!] PSWindowsUpdate surucu sorgusu: " + $_.Exception.Message) -ForegroundColor DarkGray
            }
        }

        if (-not $driverFound) {
            # Native Microsoft.Update.Session COM Motoru (PSWindowsUpdate yoksa veya sifir sonuc verdiyse)
            try {
                Write-Host "  -> Windows Update COM API ile donanim suruculeri denetleniyor (Type='Driver')..." -ForegroundColor Gray
                $session = New-Object -ComObject Microsoft.Update.Session -ErrorAction Stop
                $searcher = $session.CreateUpdateSearcher()
                $searcher.Online = [bool]$MicrosoftUpdate -and (-not $Offline)
                $searchResult = $searcher.Search("IsInstalled=0 and Type='Driver' and IsHidden=0")
                $comDrivers = $searchResult.Updates
                if ($comDrivers -and $comDrivers.Count -gt 0) {
                    $driverFound = $true
                    Write-Host ("  [*] {0} adet resmi donanim surucu guncellemesi bulundu:" -f $comDrivers.Count) -ForegroundColor Cyan
                    foreach ($drv in $comDrivers) {
                        Write-Host ("   * {0}" -f $drv.Title) -ForegroundColor Gray
                    }
                    if ($Install -and -not $isSimulation) {
                        Write-Host "  -> COM motoru uzerinden suruculer indiriliyor ve kuruluyor..." -ForegroundColor Yellow
                        $coll = New-Object -ComObject Microsoft.Update.UpdateColl
                        foreach ($d in $comDrivers) { [void]$coll.Add($d) }
                        $downloader = $session.CreateUpdateDownloader()
                        $downloader.Updates = $coll
                        [void]$downloader.Download()
                        $installer = $session.CreateUpdateInstaller()
                        $installer.Updates = $coll
                        $res = $installer.Install()
                        Write-Host "  [OK] Surucu kurulumlari tamamlandi (Sonuc kodu: $($res.ResultCode))." -ForegroundColor Green
                    } elseif ($Install -and $isSimulation) {
                        Write-Host "  [SIM] DryRun/WhatIf aktif: COM surucu kurulumu simule edildi." -ForegroundColor DarkYellow
                    } elseif (-not $Install) {
                        Write-Host "  (Suruculeri kurmak icin: donanim-guncelle -Install)" -ForegroundColor DarkGray
                    }
                } else {
                    Write-Host "  [OK] Windows Update ve Surucu deposunda bekleyen yeni surucu guncellemesi yok." -ForegroundColor Green
                }
            } catch {
                Write-Host ("  [!] Windows Update COM API surucu tarama uyarisi: " + $_.Exception.Message) -ForegroundColor DarkGray
            }
        }
    }

    # 3. Yerel Klasorden INF Enjeksiyonu (DriversPath belirtilmisse)
    if ($DriversPath) {
        if (-not (Test-Path -LiteralPath $DriversPath)) {
            Write-Host "  [!] Belirtilen surucu dizini bulunamadi: $DriversPath" -ForegroundColor Yellow
        } else {
            Write-Host ("  -> Yerel klasorden PnPUtil ile surucu yukleniyor: " + $DriversPath) -ForegroundColor Yellow
            $infFiles = @(Get-ChildItem -Path $DriversPath -Filter '*.inf' -Recurse -File -ErrorAction SilentlyContinue)
            if ($infFiles.Count -eq 0) {
                Write-Host "  [!] Belirtilen klasorde hicbir .inf surucu dosyasi bulunamadi: $DriversPath" -ForegroundColor Yellow
            } else {
                Write-Host ("  [*] {0} adet .inf surucu paketi tespit edildi." -f $infFiles.Count) -ForegroundColor Gray
                # Dijital Imza / Authenticode Guvenlik Denetimi
                $catFiles = @(Get-ChildItem -Path $DriversPath -Filter '*.cat' -Recurse -File -ErrorAction SilentlyContinue)
                $unsignedCount = 0
                foreach ($cat in $catFiles) {
                    $sig = Get-AuthenticodeSignature -LiteralPath $cat.FullName -ErrorAction SilentlyContinue
                    if (-not $sig -or $sig.Status -ne 'Valid') {
                        $unsignedCount++
                        Write-Host ("  [!] Imzasiz/Dogrulanamayan Katalog: {0} ({1})" -f $cat.Name, $(if ($sig) { $sig.Status } else { 'Imza Yok' })) -ForegroundColor Yellow
                    }
                }
                if ($Install -and -not $isSimulation) {
                    pnputil.exe /add-driver "$DriversPath\*.inf" /subdirs /install | Out-Host
                } elseif ($Install -and $isSimulation) {
                    Write-Host "  [SIM] DryRun/WhatIf aktif: pnputil.exe /add-driver `"$DriversPath\*.inf`" /subdirs /install" -ForegroundColor DarkYellow
                } else {
                    Write-Host "  [PLANI] pnputil.exe /add-driver `"$DriversPath\*.inf`" /subdirs /install" -ForegroundColor DarkGray
                }
            }
        }
    }
}

function global:donanim-guncelle {
    <#
    .SYNOPSIS
        Windows aygit ve donanim surucu tarama ve guncelleme motoru.
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [switch]$ProblemOnly,
        [switch]$Scan,
        [switch]$Install,
        [switch]$MicrosoftUpdate,
        [switch]$AutoReboot,
        [switch]$Offline,
        [Alias('List')]
        [switch]$ListAll,
        [switch]$Advanced,
        [string]$DriversPath,
        [switch]$DryRun,
        [switch]$ListOnly,
        [switch]$Silent,
        [switch]$Force
    )
    if ($PSBoundParameters.ContainsKey('WhatIf') -or $DryRun -or $WhatIfPreference -or $PSCmdlet.ShouldProcess('Donanim Suruculeri', 'donanim-guncelle')) {
        driverguncelle @PSBoundParameters
    }
}

function global:donanım-güncelle {
    <#
    .SYNOPSIS
        Windows aygit ve donanim surucu tarama ve guncelleme motoru (Turkce karakterli tam sarmalayici).
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [switch]$ProblemOnly,
        [switch]$Scan,
        [switch]$Install,
        [switch]$MicrosoftUpdate,
        [switch]$AutoReboot,
        [switch]$Offline,
        [Alias('List')]
        [switch]$ListAll,
        [switch]$Advanced,
        [string]$DriversPath,
        [switch]$DryRun,
        [switch]$ListOnly,
        [switch]$Silent,
        [switch]$Force
    )
    if ($PSBoundParameters.ContainsKey('WhatIf') -or $DryRun -or $WhatIfPreference -or $PSCmdlet.ShouldProcess('Donanim Suruculeri', 'donanım-güncelle')) {
        driverguncelle @PSBoundParameters
    }
}

Set-Alias -Name '-guncelle'       -Value 'guncelle'        -Scope Global -ErrorAction SilentlyContinue
Set-Alias -Name 'güncelle'        -Value 'guncelle'        -Scope Global -ErrorAction SilentlyContinue
Set-Alias -Name 'güncelle-tam'    -Value 'guncelle-tam'    -Scope Global -ErrorAction SilentlyContinue
Set-Alias -Name 'güncelle-sistem' -Value 'guncelle-sistem' -Scope Global -ErrorAction SilentlyContinue
Set-Alias -Name 'cligüncelle'     -Value 'cliguncelle'     -Scope Global -ErrorAction SilentlyContinue

function global:driver-liste {
    <#
    .SYNOPSIS
        Windows tarafindan taninan imzali ve onayli aygit suruculerini listeler.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string]$Filter,

        [switch]$ProblemOnly,

        [string]$Class
    )

    Write-ArsenikBanner -Title 'DRIVER LISTE | Windows Onayli Suruculer' -Accent 'Cyan'

    if ($ProblemOnly) {
        Write-Host "  -> Donanim saglik durumu denetleniyor..." -ForegroundColor Yellow
        $errors = @(Get-PnpDevice -Status Error,Degraded -ErrorAction SilentlyContinue)
        if ($errors.Count -gt 0) {
            Write-Host ("`n  [!] {0} adet KRITIK / HATALI aygit bulundu:`n" -f $errors.Count) -ForegroundColor Red
            $errors | Select-Object Status, Class, FriendlyName, InstanceId | Format-Table -AutoSize
        } else {
            Write-Host "  [OK] Kritik veya hatali (Error/Degraded) donanim surucusu bulunamadi." -ForegroundColor Green
        }
        $unknown = @(Get-PnpDevice -Status Unknown -ErrorAction SilentlyContinue)
        if ($unknown.Count -gt 0) {
            Write-Host ("  [*] {0} adet baglantisi kesilmis / pasif aygit kaydi mevcut." -f $unknown.Count) -ForegroundColor DarkGray
        }
        Write-Host ''
        return
    }

    Write-Host "  -> Surucu veritabani sorgulaniyor (hizli CIM ozellik projeksiyonu)..." -ForegroundColor DarkGray
    $query = Get-CimInstance Win32_PnPSignedDriver -Property DeviceName, DriverVersion, Manufacturer, DriverDate, IsSigned, DeviceClass -ErrorAction SilentlyContinue | Where-Object { $_.DeviceName }

    if ($Filter) {
        $fLower = $Filter.ToLowerInvariant()
        $query = $query | Where-Object {
            ($null -ne $_.DeviceName -and $_.DeviceName.ToLowerInvariant().Contains($fLower)) -or
            ($null -ne $_.Manufacturer -and $_.Manufacturer.ToLowerInvariant().Contains($fLower))
        }
    }

    if ($Class) {
        $cLower = $Class.ToLowerInvariant()
        $query = $query | Where-Object { $null -ne $_.DeviceClass -and $_.DeviceClass.ToLowerInvariant().Contains($cLower) }
    }

    $sorted = @($query | Sort-Object DeviceName)
    if ($sorted.Count -eq 0) {
        Write-Host "  [!] Filtre ile eslesen surucu bulunamadi." -ForegroundColor Yellow
        Write-Host "  ==========================================================================`n" -ForegroundColor Cyan
        return
    }

    $sorted | Select-Object @{Name="Aygit Adi"; Expression={$_.DeviceName}},
                           @{Name="Surum"; Expression={$_.DriverVersion}},
                           @{Name="Uretici"; Expression={if ($_.Manufacturer) { $_.Manufacturer } else { "Bilinmiyor" }}},
                           @{Name="Imzali"; Expression={if ($_.IsSigned) { "[Imzali]" } else { "[Imzasiz]" }}} | Format-Table -AutoSize

    Write-Host ("  [OK] Toplam {0} adet Windows surucusu listelendi." -f $sorted.Count) -ForegroundColor Green
    Write-Host "  ==========================================================================`n" -ForegroundColor Cyan
}

# OTOKAPAT: Zaman Ayarli Guvenli Kapatma (Orn: otokapat 45, otokapat 45m, otokapat 01:30, otokapat -Test)
function global:otokapat {
    <#
    .SYNOPSIS
        Bilgisayari belirtilen sure veya tam saatte guvenle kapatir.
    .EXAMPLE
        otokapat 45         # 45 dakika sonra kapat
        otokapat 45m        # 45 dakika sonra kapat
        otokapat 2 saat     # 2 saat sonra kapat
        otokapat 01:30      # Gece 01:30'da kapat
        otokapat -Test      # Zamanlama simulasyonu (kapatma tetiklemez)
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
        [string[]]$SureInput,

        [switch]$Test
    )

    $isSimulation = $Test -or ($PSBoundParameters.ContainsKey('WhatIf') -and $PSBoundParameters['WhatIf']) -or $WhatIfPreference
    if (-not $isSimulation) { $null = $PSCmdlet.ShouldProcess('Bilgisayar', 'otokapat') }

    $filteredArgs = @()
    if ($SureInput) {
        foreach ($arg in $SureInput) {
            if ($arg -match '^-(Test|WhatIf|Confirm)$') {
                $isSimulation = $true
            } else {
                $filteredArgs += $arg
            }
        }
    }

    $sureStr = if ($filteredArgs.Count -gt 0) { ($filteredArgs -join " ").Trim() } else { "" }
    if ([string]::IsNullOrWhiteSpace($sureStr)) {
        if ($isSimulation) {
            $sureStr = "30m"
        } else {
            Write-Host ""
            Write-Host "  [OTOKAPAT] Kapatma suresi girin (Orn: 45, 45m, 2 saat, 01:30)" -ForegroundColor Yellow
            $sureStr = Read-Host "  Sure [Varsayilan: 30 dakika]"
            if ([string]::IsNullOrWhiteSpace($sureStr)) { $sureStr = "30m" }
        }
    }

    $dakika = 0
    $sureStrClean = $sureStr.Trim().ToLowerInvariant()

    if ($sureStrClean -match "^(\d{1,2}):(\d{2})$") {
        $hedefSaat = [int]$Matches[1]
        $hedefDakika = [int]$Matches[2]
        if ($hedefSaat -gt 23 -or $hedefDakika -gt 59) {
            Write-Host "  [!] Gecersiz saat formati: $sureStr (00:00 - 23:59 arasi giriniz)" -ForegroundColor Red
            return $false
        }
        $simdi = Get-Date
        $hedefTarih = Get-Date -Hour $hedefSaat -Minute $hedefDakika -Second 0
        if ($hedefTarih -le $simdi) { $hedefTarih = $hedefTarih.AddDays(1) }
        $fark = $hedefTarih - $simdi
        $dakika = [math]::Max(1, [int][math]::Round($fark.TotalMinutes))
    }
    elseif ($sureStrClean -match "(\d+)\s*(?:saat|sa|s|h)\s*(\d+)\s*(?:dakika|dak|dk|d|m|min)?") {
        $dakika = ([int]$Matches[1] * 60) + [int]$Matches[2]
    }
    elseif ($sureStrClean -match "^([\d\.,]+)\s*(?:saat|sa|s|h|hour|hours)$") {
        $saatSayi = [double]($Matches[1] -replace ",", ".")
        $dakika = [int][math]::Round($saatSayi * 60)
    }
    elseif ($sureStrClean -match "^(\d+)\s*(?:dakika|dak|dk|d|m|min)?$") {
        $dakika = [int]$Matches[1]
    }
    else {
        Write-Host "  [!] Sure formati anlasilamadi ($sureStr), varsayilan 30 dakika uygulaniyor." -ForegroundColor DarkYellow
        $dakika = 30
    }

    if ($dakika -le 0) { $dakika = 30 }
    $toplamSaniye = $dakika * 60
    $kapanisZamani = (Get-Date).AddMinutes($dakika)

    if ($isSimulation) {
        Write-ArsenikSection -Title 'OTOKAPAT - TEST / SIMULASYON' -Accent 'Amber'
        Write-ArsenikKV -Key 'Girilen Sure'    -Value $sureStr -ValueColor 'Text'
        Write-ArsenikKV -Key 'Hesaplanan Sure' -Value ("{0} dakika ({1} saniye)" -f $dakika, $toplamSaniye) -ValueColor 'Cyan'
        Write-ArsenikKV -Key 'Kapanis Zamani'  -Value $kapanisZamani.ToString('HH:mm:ss (dd.MM.yyyy)') -ValueColor 'Amber'
        Write-ArsenikKV -Key 'Durum'           -Value 'Test basarili (kapatma tetiklenmedi)' -ValueColor 'Green'
        Write-Host ''
        return $true
    }

    Write-ArsenikSection -Title 'OTOKAPAT - ZAMAN AYARLI KAPATMA' -Accent 'Red'
    Write-ArsenikKV -Key 'Girilen Sure'   -Value $sureStr -ValueColor 'Text'
    Write-ArsenikKV -Key 'Kapanis Zamani' -Value ("{0} ({1} dakika sonra)" -f $kapanisZamani.ToString('HH:mm:ss'), $dakika) -ValueColor 'Amber'

    $global:LASTEXITCODE = 0
    shutdown.exe /s /t $toplamSaniye /c "Otokapat: Bilgisayariniz kapatilacaktir."
    if ($LASTEXITCODE -eq 0) {
        Write-ArsenikKV -Key 'Durum' -Value 'Aktif (iptal: iptalkapat)' -ValueColor 'Green'
    } else {
        Write-ArsenikKV -Key 'Durum' -Value ("Baslatilamadi (Hata kodu: $LASTEXITCODE)") -ValueColor 'Red'
    }
    Write-Host ''
    return ($LASTEXITCODE -eq 0)
}

function global:iptalkapat {
    [CmdletBinding()]
    param()
    $global:LASTEXITCODE = 0
    shutdown.exe /a 2>$null
    Write-Host ("`n  {0} Zamanlanmis bilgisayar kapatma islemi iptal edildi.`n" -f (Format-ArsenikBadge -Text 'OK' -Level 'OK'))
}

function global:Test-KaanTrustedPath {
    [CmdletBinding()]
    [OutputType([bool])]
    param([string]$Path, [string[]]$Roots)
    # Duz StartsWith YANLIS olur: "C:\X\Ollama2" yolunu "C:\X\Ollama" altinda
    # sanar. DIZIN SINIRINA saygi gostermek icin sona ayirici eklenir.
    foreach ($r in $Roots) {
        $rNorm = $r.TrimEnd('\') + '\'
        if (($Path.TrimEnd('\') + '\').StartsWith($rNorm, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

# TEMIZLE: Temp, CrashDump, DNS ve Geri Donusum Kutusu Hizli Temizligi
function global:temizle {
    <#
    .SYNOPSIS
        Temp, CrashDump ve DNS onbellegini GUVENLI sekilde temizler.
    .DESCRIPTION
        Eski surum %TEMP% agacini yas filtresi ve izin listesi OLMADAN siliyordu.
        Bu, calisan yapay zeka / gelistirme araclarini (Antigravity, MCP sunuculari,
        IDE'ler, node) bozar: bu araclar acik dosyalarini ve soket/oturum
        durumlarini %TEMP% altinda tutar. Ayni kusur depo tarafinda
        Invoke-KaanTweak/CleanTempFiles icin daha once tespit edilip duzeltilmisti;
        profil surumu geride kalmisti.

        Kurallar:
          - 24 saatten YENI hicbir sey silinmez (varsayilan, -MinAgeHours ile ayarlanir).
          - Guvenilir arac kok dizinlerine hic dokunulmaz. Guven %TEMP%'in KENDISINE
            degil, ARAC DIZINLERINE verilir; yoksa izin listesi gercek dropper'lari
            da korurdu.
          - Dizinin LastWriteTime'i icindeki dosyalar degisince guncellenmez;
            bu yuzden CreationTime ile birlikte EN YENI damga esas alinir.
          - Prefetch ARTIK VARSAYILAN OLARAK SILINMEZ: silmek uygulama acilis
            surelerini OLCULEBILIR SEKILDE KOTULESTIRIR (dusuk gecikme hedefiyle
            celisir). Gercekten isteniyorsa -IncludePrefetch ile.
          - Geri Donusum Kutusu yalniz -GeriDonusum ile bosaltilir. Eskiden her
            calistirmada sorusuz ve kalici olarak bosaltiliyordu; "temp temizligi"
            isteyen birinin sildigi dosyalari geri alma sansi da gidiyordu.
    #>
    [CmdletBinding()]
    param(
        [int]$MinAgeHours = 24,
        [switch]$IncludePrefetch,
        [Alias('IncludeRecycleBin')]
        [switch]$GeriDonusum
    )

    Write-Host ""
    Write-Host "  * Sistem gecici dosyalari ve onbellekler temizleniyor..." -ForegroundColor Cyan

    # Guvenilir arac kok dizinleri - SABIT KULLANICI ADI YOK, hepsi ortam
    # degiskenlerinden turetilir.
    $trustedRoots = @(
        (Join-Path $env:LOCALAPPDATA 'Programs'),
        (Join-Path $env:LOCALAPPDATA 'Antigravity'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'),
        (Join-Path $env:APPDATA    'Code'),
        (Join-Path $env:APPDATA    'npm'),
        (Join-Path $env:USERPROFILE '.gemini'),
        (Join-Path $env:USERPROFILE '.claude'),
        (Join-Path $env:USERPROFILE '.hermes'),
        (Join-Path $env:USERPROFILE '.cache'),
        (Join-Path $env:USERPROFILE 'scoop'),
        'C:\MCP'
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }

    $esik = (Get-Date).AddHours(-[Math]::Abs($MinAgeHours))
    $silinen = 0; $korunan = 0; [long]$freedBytes = 0

    foreach ($kok in @($env:TEMP, "$env:SystemRoot\Temp", (Join-Path $env:LOCALAPPDATA 'CrashDumps'))) {
        if (-not $kok -or -not (Test-Path -LiteralPath $kok)) { continue }
        foreach ($item in @(Get-ChildItem -LiteralPath $kok -Force -ErrorAction SilentlyContinue)) {
            # En YENI damga: dizinlerde LastWriteTime yanilticidir.
            $damga = if ($item.CreationTime -gt $item.LastWriteTime) { $item.CreationTime } else { $item.LastWriteTime }
            if ($damga -gt $esik) { $korunan++; continue }
            if (Test-KaanTrustedPath -Path $item.FullName -Roots $trustedRoots) { $korunan++; continue }
            [long]$itemBytes = 0
            try {
                if ($item.PSIsContainer) {
                    $sum = (Get-ChildItem -LiteralPath $item.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
                    if ($sum) { $itemBytes = [long]$sum }
                } else {
                    $itemBytes = [long]$item.Length
                }
                Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
                $silinen++
                $freedBytes += $itemBytes
            } catch {
                $korunan++
            }
        }
    }

    if ($IncludePrefetch -and (Test-Path -LiteralPath "$env:SystemRoot\Prefetch")) {
        Get-ChildItem -LiteralPath "$env:SystemRoot\Prefetch" -Force -ErrorAction SilentlyContinue |
            Remove-Item -Force -ErrorAction SilentlyContinue
        Write-Host "  [!] Prefetch temizlendi - ilk acilislar bir sureligine YAVASLAYACAK." -ForegroundColor DarkYellow
    }

    Write-ArsenikSection -Title 'TEMIZLIK OZETI' -Accent 'Green'
    Write-ArsenikKV -Key 'Silinen Oge'    -Value ("$silinen oge ({0} kazanildi)" -f (Format-KaanProfileSize $freedBytes)) -ValueColor 'Green'
    Write-ArsenikKV -Key 'Korunan Oge'    -Value ("$korunan oge (son $([Math]::Abs($MinAgeHours))s veya arac dizini)") -ValueColor 'Muted'
    try {
        Clear-DnsClientCache -ErrorAction Stop
        Write-ArsenikKV -Key 'DNS Onbellek' -Value 'Temizlendi' -ValueColor 'Green'
    } catch {
        Write-ArsenikKV -Key 'DNS Onbellek' -Value ("Temizlenemedi: $($_.Exception.Message)") -ValueColor 'Muted'
    }
    if ($GeriDonusum) {
        try {
            Clear-RecycleBin -Force -ErrorAction Stop
            Write-ArsenikKV -Key 'Cop Kutusu' -Value 'Bosaltildi' -ValueColor 'Green'
        } catch {
            Write-ArsenikKV -Key 'Cop Kutusu' -Value ("Bosaltilamadi: $($_.Exception.Message)") -ValueColor 'Muted'
        }
    } else {
        Write-ArsenikKV -Key 'Cop Kutusu' -Value 'Dokunulmadi (temizle -GeriDonusum)' -ValueColor 'Muted'
    }
    Write-Host ''
}

# DURUM: Canli Donanim, CPU, GPU, RAM %, Disk, IPv4 ve Uptime HUD Tablosu
function global:durum {
    <#
    .SYNOPSIS
        Canli donanim, CPU, GPU, RAM %, disk, IPv4 ve uptime Arsenik Night HUD tablosu.
    #>
    [CmdletBinding()]
    param()

    $os  = Get-CimInstance Win32_OperatingSystem -Property Caption, BuildNumber, TotalVisibleMemorySize, FreePhysicalMemory, LastBootUpTime -ErrorAction SilentlyContinue
    $cpu = Get-CimInstance Win32_Processor -Property Name, LoadPercentage -ErrorAction SilentlyContinue | Select-Object -First 1
    $gpus = @(Get-CimInstance Win32_VideoController -Property Name -ErrorAction SilentlyContinue | Where-Object { -not [string]::IsNullOrWhiteSpace($_.Name) })
    $physGpus = @($gpus | Where-Object { $_.Name -notmatch 'Microsoft Basic|Remote Desktop|Parsec|Hyper-V|Virtual' })
    $gpuNames = if ($physGpus.Count -gt 0) { @($physGpus | ForEach-Object { $_.Name.Trim() }) } else { @($gpus | ForEach-Object { $_.Name.Trim() }) }
    $gpuDisplay = ($gpuNames | Select-Object -Unique) -join ' + '

    $totRam  = if ($os) { [math]::Round($os.TotalVisibleMemorySize / 1MB, 1) } else { 0 }
    $freeRam = if ($os) { [math]::Round($os.FreePhysicalMemory / 1MB, 1) } else { 0 }
    $usedRam = [math]::Round($totRam - $freeRam, 1)
    $ramPct  = if ($totRam -gt 0) { [math]::Round(($usedRam / $totRam) * 100) } else { 0 }
    $up      = if ($os -and $os.LastBootUpTime) { (Get-Date) - $os.LastBootUpTime } else { [timespan]::Zero }

    $localIp = '--'
    try {
        $ipObj = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -ne '127.0.0.1' -and $_.PrefixOrigin -ne 'WellKnown' } |
            Select-Object -First 1
        if ($ipObj) { $localIp = $ipObj.IPAddress }
    } catch { $null = $_ }

    Write-ArsenikBanner -Title 'SISTEM DURUMU | Donanim, Kaynak & Ag HUD' -Subtitle ("{0} (Build {1})" -f $os.Caption, $os.BuildNumber) -Accent 'Cyan'

    Write-ArsenikSection -Title 'GENEL & ISLEMCI' -Accent 'Blue'
    Write-ArsenikKV -Key 'Calisma Suresi' -Value ("{0} gun, {1} saat, {2} dk" -f $up.Days, $up.Hours, $up.Minutes) -ValueColor 'White'
    if ($cpu) {
        $cpuLoad = if ($null -ne $cpu.LoadPercentage) { [double]$cpu.LoadPercentage } else { 0.0 }
        $cpuBar  = Format-ArsenikBar -Percent $cpuLoad -Width 14 -ShowPercent
        Write-ArsenikKV -Key 'Islemci (CPU)' -Value (Format-ArsenikTruncate -Text ($cpu.Name -replace '\s+', ' ') -MaxLength 48) -ValueColor 'Cyan'
        Write-ArsenikKV -Key 'CPU Yuku'      -Value $cpuBar -ValueColor 'Text'
    }
    if (-not [string]::IsNullOrWhiteSpace($gpuDisplay)) {
        Write-ArsenikKV -Key 'Ekran Karti'   -Value (Format-ArsenikTruncate -Text $gpuDisplay -MaxLength 48) -ValueColor 'Purple'
    }
    Write-ArsenikKV -Key 'Yerel IPv4'    -Value $localIp -ValueColor 'Green'
    Write-ArsenikSectionEnd

    Write-ArsenikSection -Title 'BELLEK & DEPOLAMA' -Accent 'Cyan'
    $ramBar = Format-ArsenikBar -Percent $ramPct -Width 12 -ShowPercent
    Write-ArsenikKV -Key 'Bellek (RAM)' -Value ("{0} ({1}/{2} GB, {3} GB bos)" -f $ramBar, $usedRam, $totRam, $freeRam) -ValueColor 'Text'

    Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -Property DeviceID, Size, FreeSpace -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.Size -and $_.Size -gt 0) {
            $t = [math]::Round($_.Size / 1GB, 1)
            $f = [math]::Round($_.FreeSpace / 1GB, 1)
            $u = [math]::Round($t - $f, 1)
            $pct = if ($t -gt 0) { [math]::Round(($u / $t) * 100) } else { 0 }
            $dBar = Format-ArsenikBar -Percent $pct -Width 12 -ShowPercent
            Write-ArsenikKV -Key ("Surucu [{0}]" -f $_.DeviceID) -Value ("{0} ({1}/{2} GB, {3} GB bos)" -f $dBar, $u, $t, $f) -ValueColor 'Text'
        }
    }
    Write-ArsenikSectionEnd
    Write-Host ''
}

function global:uptime {
    <#
    .SYNOPSIS
        Sistemin, Windows oturumunun ve bu terminalin ne zamandir acik oldugunu gosterir.
    .DESCRIPTION
        Sistem suresi son tam acilistan (LastBootUpTime) sayilir. Hizli Baslangic aciksa
        "Kapat" cekirdegi hazirda beklettigi icin sureyi sifirlamaz; "Yeniden baslat" sifirlar.
        Oturum suresi bu oturumdaki ilk explorer.exe'nin baslangicindan okunur.
    .PARAMETER Pretty
        Linux 'uptime -p' aliskanligi icin kabul edilir; cikti zaten okunur bicimdedir. Kabul
        edilmeseydi -p ortak parametrelerle (PipelineVariable / ProgressAction) karisip anlasilmaz
        bir hata verirdi.
    #>
    [CmdletBinding()]
    param([Alias('p')][switch]$Pretty)
    $null = $Pretty
    $now = Get-Date
    $formatSpan = {
        param([TimeSpan]$Span)
        if ($Span.Days -gt 0) { '{0} gun {1:D2} sa {2:D2} dk' -f $Span.Days, $Span.Hours, $Span.Minutes }
        else { '{0:D2} sa {1:D2} dk' -f $Span.Hours, $Span.Minutes }
    }

    $boot = $null
    try {
        $boot = (Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime
    } catch { Write-KaanProfileTrace -Scope "uptime" -Message "Acilis zamani okunamadi: $($_.Exception.Message)" }

    $shellProcess = Get-Process -Id $PID
    $logon = $null
    try {
        $logon = Get-Process -Name explorer -ErrorAction SilentlyContinue |
            Where-Object { $_.SessionId -eq $shellProcess.SessionId -and $_.StartTime } |
            Sort-Object StartTime | Select-Object -First 1 -ExpandProperty StartTime
    } catch { Write-KaanProfileTrace -Scope "uptime" -Message "Oturum baslangici okunamadi: $($_.Exception.Message)" }

    Write-ArsenikSection -Title 'UPTIME' -Accent 'Cyan'
    if ($boot) {
        Write-ArsenikKV -Key 'Sistem acik'     -Value ("{0}  (acilis {1:yyyy-MM-dd HH:mm})" -f (& $formatSpan ($now - $boot)), $boot) -ValueColor 'Cyan'
    } else {
        Write-ArsenikKV -Key 'Sistem acik'     -Value 'okunamadi (ayrinti: kaantrace)' -ValueColor 'Amber'
    }
    if ($logon) {
        Write-ArsenikKV -Key 'Windows oturumu' -Value ("{0}  (giris {1:yyyy-MM-dd HH:mm})" -f (& $formatSpan ($now - $logon)), $logon) -ValueColor 'Cyan'
    }
    Write-ArsenikKV -Key 'Bu terminal'         -Value ("{0}  (baslangic {1:HH:mm})" -f (& $formatSpan ($now - $shellProcess.StartTime)), $shellProcess.StartTime) -ValueColor 'Green'
    Write-Host ''
}

# ==============================================================================
#  GELISTIRICI, GUC & GUVENLIK KISAYOLLARI
# ==============================================================================

# Yonetici Terminali Ac (Mevcut dizini korur; PS7 veya PS5.1 tespit eder)
function global:admin {
    [CmdletBinding()]
    param()
    # Calisan kabugun kendi exe'si acilir. PATH'te aranan 'pwsh.exe', kullanicinin yazabildigi
    # bir PATH klasorune birakilmis sahte bir pwsh.exe'yi yonetici olarak calistirabilirdi. ISE gibi
    # -NoExit / -EncodedCommand almayan bir ana bilgisayarda bu surumun kendi kabugu kullanilir.
    $hostExe = (Get-Process -Id $PID).Path
    if (-not $hostExe -or [System.IO.Path]::GetFileName($hostExe) -notin @('pwsh.exe', 'powershell.exe')) {
        $hostExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
    }
    # Tek tirnak KACISLANIR ve komut Base64 gecer: icinde ' veya bosluk olan bir dizin
    # (orn. "D:\Kaan's Proje") komutu bozamaz ve kod calistirmaya donusturemez.
    $command = "Set-Location -LiteralPath '{0}'" -f $PWD.Path.Replace("'", "''")
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($command))
    try {
        Start-Process -FilePath $hostExe -Verb RunAs -ArgumentList @('-NoExit', '-EncodedCommand', $encoded) -ErrorAction Stop
    } catch {
        Write-Warning "Yonetici terminali acilamadi (UAC onayi verilmemis olabilir): $($_.Exception.Message)"
    }
}

function global:sudo {
    # Windows 11 24H2'nin kendi sudo'su bir komutu yonetici olarak calistirir; bu tanim onu eziyor ve
    # argumanlari yutuyordu. Komut verilmisse yerel sudo.exe (yalniz System32'deki; PATH'te aranan bir
    # sudo.exe kullanicinin yazabildigi bir klasorden gelebilirdi) aynen calistirilir. Komutsuz ya da
    # sudo.exe yoksa eskisi gibi yonetici penceresi acilir.
    $nativeSudo = Get-KaanProfileNativeSudo
    if ($args.Count -gt 0 -and $nativeSudo) {
        & $nativeSudo @args
        return
    }
    if ($args.Count -gt 0) {
        Write-Host "  [!] Windows sudo bu sistemde yok; komut calistirilmadi. Yonetici penceresi aciliyor (komut icin: yukselt <komut>)." -ForegroundColor Yellow
    }
    admin
}

function global:Get-KaanProfileNativeSudo {
    <#
    .SYNOPSIS
        Windows 11'in yerel sudo.exe yolu (System32), yoksa $null.
    #>
    [CmdletBinding()]
    param()
    $path = Join-Path $env:SystemRoot 'System32\sudo.exe'
    if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    return $null
}

function global:su   { admin }

function global:yukselt {
    <#
    .SYNOPSIS
        Bir profil komutunu yeni bir YONETICI penceresinde calistirir (UAC onayi ister).
    .DESCRIPTION
        Komut adi yalniz bu profilde tanimli bir fonksiyon olabilir. Arguman metni birlestirilip
        calistirilmaz: her arguman tek tirnakli sabit olarak gecirilir (icindeki ' ikilenir);
        yalniz -Ad bicimindeki parametre adlari oldugu gibi kalir. Komut satiri -EncodedCommand
        ile tasinir, boylece kabuk ayristirmasi araya giremez.
    .EXAMPLE
        yukselt mmcss-ayar
    .EXAMPLE
        yukselt token-koru -DryRun
    #>
    # [Parameter] ozniteligi fonksiyonu zaten gelismis yapar; [CmdletBinding()] bunu yalniz acikca yazar
    [CmdletBinding()]
    param(
        # Tab: bu profilin tanimladigi komutlar (yukselt yalniz bunlari calistirir)
        [Parameter(Mandatory = $true, Position = 0)]
        [ArgumentCompleter({
            param($commandName, $parameterName, $wordToComplete)
            $null = $commandName, $parameterName
            $profileFile = (Get-Command -Name yukselt -CommandType Function -ErrorAction SilentlyContinue).ScriptBlock.File
            Get-Command -Name "$wordToComplete*" -CommandType Function -ErrorAction Ignore |
                Where-Object { $_.ScriptBlock.File -eq $profileFile -and $_.Name -cmatch '^[A-Za-z][A-Za-z0-9_-]*$' } |
                ForEach-Object { $_.Name } | Sort-Object -Unique
        })]
        [string]$Komut,

        [Parameter(Position = 1, ValueFromRemainingArguments = $true)]
        [string[]]$Argumanlar
    )

    if ($Komut -cnotmatch '^[A-Za-z][A-Za-z0-9_-]*$' -or -not (Get-Command -Name $Komut -CommandType Function -ErrorAction SilentlyContinue)) {
        Write-Host "  [!] '$Komut' bu profilde tanimli bir komut degil." -ForegroundColor Yellow
        return
    }

    $literal = { param([string]$Value) "'" + $Value.Replace("'", "''") + "'" }
    $parts = New-Object 'System.Collections.Generic.List[string]'
    $root = Get-KaanUtilRoot
    if ($root) { $parts.Add('$env:KAANUTIL_HOME = ' + (& $literal $root) + ';') }
    $parts.Add('& ' + (& $literal $Komut))
    foreach ($argument in @($Argumanlar)) {
        if ([string]::IsNullOrEmpty($argument)) { continue }
        if ($argument -cmatch '^-[A-Za-z][A-Za-z0-9]*:?$') { $parts.Add($argument) } else { $parts.Add((& $literal $argument)) }
    }
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes(($parts -join ' ')))
    $shell = (Get-Process -Id $PID).Path

    try {
        Start-Process -FilePath $shell -Verb RunAs -ArgumentList @('-NoExit', '-EncodedCommand', $encoded) -ErrorAction Stop | Out-Null
        Write-Host "  [OK] '$Komut' yonetici penceresinde baslatildi." -ForegroundColor Green
    } catch {
        Write-KaanProfileTrace -Scope "Elevation" -Message "yukselt ${Komut}: $($_.Exception.Message)"
        Write-Host "  [!] Yonetici penceresi acilamadi (UAC reddedildi veya engellendi)." -ForegroundColor Yellow
    }
}

# [WAU] Winget & Windows Update Otomatik Guncelleme Yoneticisi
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
        [switch]$Scan
    )

    $taskName = "KaanUtil-Winget-AutoUpdate"

    if ($Scan -or $Action -in @('scan', 'check')) {
        Write-Host "  [*] Windows Update taranıyor (Microsoft.Update.Session)..." -ForegroundColor Cyan
        try {
            $session = New-Object -ComObject Microsoft.Update.Session -ErrorAction Stop
            $searcher = $session.CreateUpdateSearcher()
            $searcher.Online = $false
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
            if (Get-Command 'usoclient.exe' -ErrorAction SilentlyContinue) {
                try {
                    Write-Host "  [*] usoclient ile arka plan taramasi tetikleniyor..." -ForegroundColor DarkCyan
                    Start-Process -FilePath 'usoclient.exe' -ArgumentList 'StartInteractiveScan' -NoNewWindow -Wait -ErrorAction SilentlyContinue
                } catch { $null = $_ }
            }
        }
        return
    }

    switch ($Action) {
        'enable' {
            $logDir = "$env:ProgramData\KaanToolbox\Logs"
            if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
            $logFile = Join-Path $logDir "WingetAutoUpdate.log"
            $logFileEscaped = $logFile.Replace("'", "''")
            $profEscaped = (Join-Path (Get-KaanProfileRoot) 'Microsoft.PowerShell_profile.ps1').Replace("'", "''")
            $cmdArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command `"Start-Transcript -Path '$logFileEscaped' -Append; . '$profEscaped'; guncelle -Auto -Silent; Stop-Transcript`""
            $taskAction = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $cmdArgs
            $trigger = New-ScheduledTaskTrigger -Daily -At 12:00
            $principal = New-ScheduledTaskPrincipal -UserId ([System.Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Highest
            $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
            Register-ScheduledTask -TaskName $taskName -Action $taskAction -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
            Write-Host "  [OK] Gunluk Winget otomatik guncelleme aktif edildi (Her gun 12:00)." -ForegroundColor Green
        }
        'disable' {
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
            Write-Host "  [OK] Otomatik guncelleme gorevi kaldirildi." -ForegroundColor Green
        }
        'run' {
            Start-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
            Write-Host "  [OK] Arka plan guncellemesi baslatildi." -ForegroundColor Green
        }
        'log' {
            $logFile = "$env:ProgramData\KaanToolbox\Logs\WingetAutoUpdate.log"
            if (Test-Path $logFile) { Get-Content $logFile -Tail 30 } else { Write-Host "Henuz log kaydi yok." -ForegroundColor Yellow }
        }
        default {
            $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
            Write-Host ("  | WAU Gorev Durumu: {0} (Yonetim: wau enable | wau disable | wau run | wau log | wau -Scan)" -f $(if ($task) { 'AKTIF' } else { 'DEVRE DISI' })) -ForegroundColor Cyan
        }
    }
}

function global:sistem-saglik {
    <#
    .SYNOPSIS
        Salt-okunur Windows 10/11 sistem, guvenlik, disk ve donanim uyumluluk saglik panosu.
    #>
    [CmdletBinding()]
    param(
        [switch]$Deep,
        [switch]$Json
    )

    if (-not $Json -and -not $global:ArsenikUiLoaded) {
        $uiPath = Join-Path $PSScriptRoot 'ui.ps1'
        if (Test-Path -LiteralPath $uiPath) { . $uiPath }
    }

    $cv = $null
    try { $cv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue } catch { $null = $_ }
    $buildStr = if ($cv) { "$($cv.CurrentBuildNumber).$($cv.UBR)" } else { [string][Environment]::OSVersion.Version.Build }
    $dispVer = if ($cv -and $cv.DisplayVersion) { [string]$cv.DisplayVersion } else { '-' }
    $pendingReboot = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
                     (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')

    $firmwareType = if ($env:firmware_type) { [string]$env:firmware_type } else { 'Bilinmiyor' }
    $bootPartStyle = 'Bilinmiyor'
    try {
        $bootDisk = Get-Disk -ErrorAction SilentlyContinue | Where-Object { $_.IsBoot -eq $true } | Select-Object -First 1
        if ($bootDisk -and $bootDisk.PartitionStyle) { $bootPartStyle = [string]$bootDisk.PartitionStyle }
    } catch { $null = $_ }

    $secureBoot = 'N/A'
    try { $secureBoot = [string](Confirm-SecureBootUEFI) } catch { $secureBoot = 'N/A' }
    $tpmText = 'N/A'
    try {
        $tpm = Get-Tpm -ErrorAction SilentlyContinue
        if ($tpm) { $tpmText = "Present=$($tpm.TpmPresent) Ready=$($tpm.TpmReady)" }
    } catch { $null = $_ }
    $vtx = 'N/A'
    try {
        $cpu = Get-CimInstance -ClassName Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cpu) { $vtx = [string]$cpu.VirtualizationFirmwareEnabled }
    } catch { $null = $_ }

    $wslInstalled = $false
    try {
        $wslSvc = Get-Service -Name 'WSLService', 'LxssManager' -ErrorAction SilentlyContinue
        $wslReg = Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Lxss'
        $wslInstalled = ($null -ne $wslSvc) -or $wslReg
    } catch { $null = $_ }
    $wslVtxMismatch = ($vtx -eq 'False' -and $wslInstalled)

    $brokenWmicTasks = @()
    try {
        $tasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Disabled' })
        foreach ($tk in $tasks) {
            foreach ($act in @($tk.Actions)) {
                $exec = if ($act.Execute) { [string]$act.Execute } else { '' }
                $arg = if ($act.Arguments) { [string]$act.Arguments } else { '' }
                if ($exec -match '(?i)(^|\\)wmic(\.exe)?$|CheckStatus\.bat$' -or $arg -match '(?i)CheckStatus\.bat') {
                    $brokenWmicTasks += ($tk.TaskPath + $tk.TaskName)
                    break
                }
            }
        }
    } catch { $null = $_ }

    $badPnp = @()
    try { $badPnp = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' -and $_.Status -ne 'Unknown' }) } catch { $null = $_ }
    $stoppedAuto = @()
    try { $stoppedAuto = @(Get-CimInstance -ClassName Win32_Service -ErrorAction SilentlyContinue | Where-Object { $_.StartMode -eq 'Auto' -and $_.State -ne 'Running' -and $_.DelayedAutoStart -ne $true }) } catch { $null = $_ }

    $trimText = 'Bilinmiyor'
    try {
        $fs = (fsutil behavior query DisableDeleteNotify 2>$null | Select-Object -First 1)
        if ($fs) { $trimText = $fs.Trim() }
    } catch { $null = $_ }

    $sysDrive = Get-PSDrive -Name C -ErrorAction SilentlyContinue
    $freeGb = if ($sysDrive) { [math]::Round($sysDrive.Free / 1GB, 1) } else { 0.0 }
    $tempMb = 0.0
    try {
        $tSum = (Get-ChildItem -LiteralPath $env:TEMP -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        if ($tSum) { $tempMb = [math]::Round($tSum / 1MB, 1) }
    } catch { $null = $_ }

    $deepChecks = $null
    if ($Deep) {
        $dism = (dism /online /cleanup-image /checkhealth 2>&1 | Select-String -Pattern 'corruption|bozulma|successfully|basariyla' | Select-Object -First 1)
        $wmi = (winmgmt /verifyrepository 2>&1 | Select-Object -First 1)
        $deepChecks = [ordered]@{
            DismCheckHealth = if ($dism) { $dism.ToString().Trim() } else { 'Tamamlandi' }
            WmiRepository   = if ($wmi) { $wmi.ToString().Trim() } else { 'Tamamlandi' }
        }
    }

    if ($Json) {
        $reportObj = [ordered]@{
            DisplayVersion          = $dispVer
            Build                   = $buildStr
            PendingReboot           = [bool]$pendingReboot
            FirmwareType            = $firmwareType
            BootPartitionStyle      = $bootPartStyle
            SecureBoot              = $secureBoot
            Tpm                     = $tpmText
            VirtualizationEnabled   = $vtx
            WslVtxMismatch          = [bool]$wslVtxMismatch
            FreeDiskGB              = $freeGb
            TempMB                  = $tempMb
            TrimStatus              = $trimText
            ProblemPnpCount         = $badPnp.Count
            StoppedAutoServiceCount = $stoppedAuto.Count
            BrokenWmicTaskCount     = $brokenWmicTasks.Count
            DeepChecks              = $deepChecks
        }
        return ($reportObj | ConvertTo-Json -Depth 4)
    }

    Write-ArsenikBanner -Title 'SISTEM SAGLIK | Uyumluluk & Donanim Denetimi' -Subtitle ("Surum {0} | Derleme {1}" -f $dispVer, $buildStr) -Accent 'Cyan'
    Write-ArsenikSection -Title 'PLATFORM & GUVENLIK' -Accent 'Blue'
    Write-ArsenikKV -Key 'Bekleyen Yeniden Baslat' -Value $(if ($pendingReboot) { 'EVET' } else { 'Hayir' }) -ValueColor $(if ($pendingReboot) { 'Amber' } else { 'Green' })
    Write-ArsenikKV -Key 'Firmware / Disk Stili'   -Value ("{0} / {1}" -f $firmwareType, $bootPartStyle) -ValueColor $(if ($firmwareType -eq 'UEFI' -and $bootPartStyle -eq 'GPT') { 'Green' } else { 'Amber' })
    Write-ArsenikKV -Key 'Secure Boot'             -Value $secureBoot -ValueColor $(if ($secureBoot -eq 'True') { 'Green' } else { 'Amber' })
    Write-ArsenikKV -Key 'TPM 2.0'                 -Value $tpmText -ValueColor $(if ($tpmText -like '*Ready=True*') { 'Green' } else { 'Amber' })
    Write-ArsenikKV -Key 'CPU Sanallastirma (VT)'  -Value $vtx -ValueColor $(if ($vtx -eq 'True') { 'Green' } else { 'Amber' })
    if ($wslVtxMismatch) {
        Write-ArsenikKV -Key 'WSL / VT-x Uyarisi'  -Value "BIOS'ta Intel VT-x/AMD-V kapali (UEFI girisi: shutdown /r /fw /t 0)" -ValueColor 'Amber'
    }
    Write-ArsenikSectionEnd

    Write-ArsenikSection -Title 'DISK, SURUCU & SERVISLER' -Accent 'Purple'
    Write-ArsenikKV -Key 'C: Bos Alan'             -Value ("{0} GB" -f $freeGb) -ValueColor $(if ($freeGb -ge 30) { 'Green' } else { 'Amber' })
    Write-ArsenikKV -Key 'Kullanici TEMP Boyutu'   -Value ("{0} MB" -f $tempMb) -ValueColor $(if ($tempMb -lt 1024) { 'Green' } else { 'Amber' })
    Write-ArsenikKV -Key 'SSD TRIM'                -Value $trimText -ValueColor $(if ($trimText -match '=\s*0') { 'Green' } else { 'Amber' })
    Write-ArsenikKV -Key 'Sorunlu PnP Aygiti'      -Value ([string]$badPnp.Count) -ValueColor $(if ($badPnp.Count -eq 0) { 'Green' } else { 'Amber' })
    Write-ArsenikKV -Key 'Durmus Otomatik Servis'  -Value ([string]$stoppedAuto.Count) -ValueColor $(if ($stoppedAuto.Count -eq 0) { 'Green' } else { 'Amber' })
    Write-ArsenikKV -Key 'Kirik wmic Gorevi'       -Value ([string]$brokenWmicTasks.Count) -ValueColor $(if ($brokenWmicTasks.Count -eq 0) { 'Green' } else { 'Amber' })
    Write-ArsenikSectionEnd

    if ($Deep -and $null -ne $deepChecks) {
        Write-ArsenikSection -Title 'DERIN KONTROL (-Deep)' -Accent 'Cyan'
        Write-ArsenikKV -Key 'DISM CheckHealth' -Value $deepChecks.DismCheckHealth -ValueColor 'Cyan'
        Write-ArsenikKV -Key 'WMI Deposu'       -Value $deepChecks.WmiRepository -ValueColor 'Cyan'
        Write-ArsenikSectionEnd
    }
    Write-Host ''
}

