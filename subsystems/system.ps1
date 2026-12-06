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
function global:Get-ArsenikWingetUpgradeList {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$WingetExe,
        [switch]$IncludeUnknown,
        [int]$TimeoutSeconds = 120
    )

    $scanArgs = @('upgrade', '--locale', 'en-US', '--accept-source-agreements')
    if ($IncludeUnknown) { $scanArgs += '--include-unknown' }

    $scanProc = Invoke-ArsenikCliProcess -FilePath $WingetExe -ArgumentList $scanArgs -TimeoutSeconds $TimeoutSeconds
    $lines = $scanProc.Output -split "`r?`n"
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
    } catch { }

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
                if ($line -match '^\s*(?<Name>.+?)\s{2,}(?<Id>[A-Za-z0-9_\-\.\\]+)\s{2,}(?<Ver>\S+)\s{2,}(?<Avail>\S+)') {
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
        $reqAdmin = ($item.Id -in $adminPackages) -or ($item.Id -match 'Docker|VPN|Runtime|Oracle|Java|System|Driver|Postman|PowerToys')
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
            RunningConflict = $hasConflict
        })
    }

    return $packages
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
        [int]$TimeoutSeconds = 180
    )

    $upArgs = @('upgrade', '--id', $Package.Id, '--exact', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($Silent) { $upArgs += '--silent' }
    if ($Force)  { $upArgs += '--force' }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $attempt = 0
    $maxAttempts = 2
    $procRes = $null
    $isLock = $false

    do {
        $attempt++
        if ($attempt -gt 1) {
            Start-Sleep -Seconds 2
        }
        $procRes = Invoke-ArsenikCliProcess -FilePath $WingetExe -ArgumentList $upArgs -TimeoutSeconds $TimeoutSeconds
        $code = $procRes.ExitCode
        $log = $procRes.CombinedLog
        $isLock = (-not $procRes.TimedOut) -and ($code -eq -1978335164 -or $log -match '0x8A150044|another installation|\b1618\b')
    } while ($isLock -and $attempt -lt $maxAttempts)

    $sw.Stop()
    $durationSec = [math]::Round($sw.Elapsed.TotalSeconds, 1)

    $downloadMB = [double]0.0
    foreach ($logLine in ($procRes.CombinedLog -split "`r?`n")) {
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

    $code = $procRes.ExitCode
    $fullLog = $procRes.CombinedLog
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
        if ($isLock) {
            $reason = 'Kaynak kilitli / baska kurulum suruyor (0x8A150044)'
        } elseif ($code -eq -2147024891 -or $fullLog -match '0x80070005|Access is denied|Erisim engellendi') {
            $reason = 'Yonetici yetkisi gerekiyor (0x80070005)'
        } elseif ($fullLog -match 'running|close|calisiyor') {
            $reason = 'Uygulama arka planda calisiyor'
        } elseif ($fullLog -match 'hash|checksum') {
            $reason = 'Indirme karmasi (Hash) uyusmazligi'
        } elseif ($fullLog -match 'pinned|sabitlenmis') {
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
        isaretler, her paketi izole sekilde gunceller (gecici kilitlerde otomatik 1 retry),
        sonuclari TrueColor HUD olarak sunar ve update_history.jsonl dosyasina kaydeder.
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    [OutputType([bool])]
    param(
        [Parameter(Position = 0)]
        [string]$Id,
        [string[]]$Exclude = @(),
        [switch]$Silent,
        [switch]$IncludeUnknown,
        [switch]$Full,
        [switch]$DryRun,
        [switch]$Force,
        [switch]$ListOnly,
        [switch]$Kapat,
        [switch]$PassThru
    )

    $isSimulation = ($PSBoundParameters.ContainsKey('WhatIf') -and $PSBoundParameters['WhatIf']) -or $DryRun
    $t = $global:ArsenikTheme
    $runSw = [System.Diagnostics.Stopwatch]::StartNew()

    $executiveReport = [System.Collections.Generic.List[PSCustomObject]]::new()
    if ($Full) {
        Write-ArsenikBanner -Title 'GUNCELLE-FULL | 4-Katmanli Ekosistem Guncelleme Motoru' -Subtitle 'Tier 1: Winget  |  Tier 2: CLI  |  Tier 3: Suruculer  |  Tier 4: Sistem' -Accent 'Cyan'
        Write-ArsenikSection -Title 'TIER 1/4 : UYGULAMA PAKETLERI (WINGET)' -Accent 'Cyan'
    } else {
        Write-ArsenikBanner -Title 'ARSENIK GUNCELLE | Winget Paket Yonetim Motoru' -Subtitle $(if ($isSimulation) { 'DryRun / WhatIf Simulasyon Modu' } else { 'Izole Paket Kurulumu & Otomatik Kilit Korumasi' }) -Accent 'Cyan'
    }

    $isAdmin = Test-KaanProfileElevated -Quiet
    if (-not $isAdmin) {
        Write-Host ("  {0} UYARI: Standart oturumda UAC isteyen paketler takilabilir. (Yonetici icin: yukselt guncelle)" -f (Format-ArsenikBadge -Text 'INFO' -Level 'Warn')) -ForegroundColor Yellow
    }

    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $winget) {
        Write-Host ("  {0} winget.exe bulunamadi. App Installer'i Microsoft Store'dan guncelleyin." -f (Format-ArsenikBadge -Text 'HATA' -Level 'Err'))
        return
    }
    $wingetExe = if (-not [string]::IsNullOrWhiteSpace([string]$winget.Source)) { [string]$winget.Source } else { [string]$winget.Name }

    Write-Host "  * Winget guncellemeleri taraniyor..." -ForegroundColor Cyan
    $scanTimeout = if ($isSimulation) { 8 } else { 120 }
    $packages = Get-ArsenikWingetUpgradeList -WingetExe $wingetExe -IncludeUnknown:$IncludeUnknown -TimeoutSeconds $scanTimeout

    if (-not [string]::IsNullOrWhiteSpace($Id)) {
        $idPattern = [System.Management.Automation.WildcardPattern]::new("*$Id*", [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
        $eslesen = @($packages | Where-Object { $idPattern.IsMatch([string]$_.Id) -or $idPattern.IsMatch([string]$_.Name) })
        $packages = [System.Collections.Generic.List[PSCustomObject]]::new()
        foreach ($e in $eslesen) { $packages.Add($e) | Out-Null }
        if ($packages.Count -eq 0) {
            Write-Host ("  {0} '{1}' ile eslesen guncellenebilir paket bulunamadi." -f (Format-ArsenikBadge -Text 'BOS' -Level 'Warn'), $Id)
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
            return
        }
    } else {
        Write-Host ("`n  {0} {1} guncellenebilir paket bulundu:`n" -f (Format-ArsenikBadge -Text 'BULUNDU' -Level 'Info'), $packages.Count)
        Write-Host ("  {0}{1,-3} {2,-28} {3,-30} {4,-24} {5}{6}" -f $t.Amber, '#', 'Paket Adi', 'Paket ID', 'Surum (Mevcut -> Yeni)', 'Durum / Yetki', $t.Reset)
        Write-Host ("  {0}{1}{2}" -f $t.Muted, (([string]$global:ArsenikGlyphs.H) * 98), $t.Reset)

        foreach ($p in $packages) {
            if ($p.RequiresAdmin) { $hasAdminPackage = $true }
            $pShort  = Format-ArsenikTruncate -Text $p.Name -MaxLength 28
            $idShort = Format-ArsenikTruncate -Text $p.Id -MaxLength 30
            $verStr  = Format-ArsenikTruncate -Text ("{0} -> {1}" -f $p.Current, $p.Available) -MaxLength 24
            $badge   = if ($p.RunningConflict) { Format-ArsenikBadge -Text 'ACIK/UAC' -Level 'Warn' }
                       elseif ($p.RequiresAdmin) { Format-ArsenikBadge -Text 'ADMIN' -Level 'Warn' }
                       else { Format-ArsenikBadge -Text 'USER' -Level 'OK' }
            Write-Host ("  {0}{1,-3}{2} {3,-28} {4}{5,-30}{2} {6,-24} {7}" -f $t.Cyan, $p.Index, $t.Reset, $pShort, $t.Muted, $idShort, $verStr, $badge)
        }
        Write-Host ''

        if ($ListOnly) {
            Write-Host ("  {0} Paketler listelendi, kurulum yapilmadi." -f (Format-ArsenikBadge -Text 'LIST' -Level 'Info'))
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
                return
            }
        }
    }

    $successCount = 0
    $failCount = 0
    $rebootCount = 0
    $totalDownloadedMB = [double]0.0
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()

    if (-not $isSimulation -and $packages.Count -gt 0) {
        if (-not $Silent -and -not $Id -and -not $Kapat -and [Environment]::UserInteractive) {
            if (-not $isAdmin -and $hasAdminPackage) {
                Write-Host "  [!] Bazi paketler Yonetici (Admin/UAC) izni gerektirir; standart oturumda takilabilir." -ForegroundColor Yellow
            }
            Write-Host "  [T]umu  [S]ec (Orn: 1,3,5 veya isim)  [H]aric tut  [Y]ukselt (Admin)  [I]ptal" -ForegroundColor Cyan
            $secim = Read-Host "  Seciminiz [Varsayilan: T]"
            if ([string]::IsNullOrWhiteSpace($secim)) { $secim = 'T' }

            if ($secim -match '^[iI]') {
                Write-Host "  [X] Guncelleme kullanici tarafindan iptal edildi." -ForegroundColor DarkGray
                return
            } elseif ($secim -match '^[yY]') {
                Write-Host "  -> Yonetici yetkileriyle yeni PowerShell oturumu aciliyor..." -ForegroundColor Green
                $upArgs = @()
                if ($Id) { $upArgs += $Id }
                if ($Full) { $upArgs += '-Full' }
                if ($IncludeUnknown) { $upArgs += '-IncludeUnknown' }
                yukselt guncelle @upArgs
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
                        return
                    }
                }
            }
        }

        $pkgIndex = 0
        foreach ($pkg in $packages) {
            $pkgIndex++
            Write-Host ("  [{0}/{1}] Guncelleniyor: {2} ({3} -> {4})..." -f $pkgIndex, $packages.Count, $pkg.Name, $pkg.Current, $pkg.Available) -ForegroundColor Cyan
            $res = Invoke-ArsenikWingetUpgrade -WingetExe $wingetExe -Package $pkg -Silent:$Silent -Force:$Force -TimeoutSeconds 180

            if ($res.Success) {
                $successCount++
                $totalDownloadedMB += $res.SizeMB
                if ($res.RebootRequired) { $rebootCount++ }
                $sizeNote = if ($res.SizeMB -gt 0) { " | {0:N1} MB" -f $res.SizeMB } else { '' }
                Write-Host ("     -> {0} {1}{2} ({3}s)" -f (Format-ArsenikBadge -Text 'OK' -Level 'OK'), $res.Note, $sizeNote, $res.DurationSec)
            } else {
                $failCount++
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
    }

    if ($Full) {
        Write-ArsenikSection -Title 'TIER 2/4 : GELISTIRICI & PAKET YONETICI CLI ARACLARI' -Accent 'Purple'
        $cliRes = cliguncelle -WhatIf:$isSimulation -Silent:$Silent -Force:$Force
        if ($cliRes) {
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

        Write-ArsenikBanner -Title 'ARSENIK 4-TIER EKOSISTEM GUNCELLEME RAPORU' -Accent 'Cyan' -Width 92
        Write-Host ("   {0,-17} {1,-22} {2,-13} {3,-24} {4}" -f 'Tier', 'Bilesen / Arac', 'Durum', 'Islem / Ayrinti', 'Teshis / Not') -ForegroundColor Gray
        Write-Host ("  {0}" -f (([string]$global:ArsenikGlyphs.H) * 94)) -ForegroundColor DarkGray
        foreach ($item in $executiveReport) {
            $lvl = switch ($item.Status) { 'Basarili' { 'OK' } 'Guncel' { 'OK' } 'Simulasyon' { 'Sim' } 'Atlandi' { 'Skip' } default { 'Warn' } }
            $badge = Format-ArsenikBadge -Text $item.Status -Level $lvl
            Write-Host ("   {0,-17} {1,-22} {2} {3,-24} {4}" -f $item.Tier, (Format-ArsenikTruncate -Text $item.Component -MaxLength 22), $badge, (Format-ArsenikTruncate -Text $item.Action -MaxLength 24), (Format-ArsenikTruncate -Text $item.Diagnostic -MaxLength 28))
        }
        Write-Host ''
    } else {
        $runSw.Stop()
        Write-ArsenikSection -Title 'GUNCELLEME OZET RAPORU' -Accent 'Cyan'
        Write-ArsenikKV -Key 'Taranan Paket'   -Value ([string]$packages.Count) -ValueColor 'White'
        Write-ArsenikKV -Key 'Basarili'        -Value ([string]$successCount)   -ValueColor 'Green'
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
                Timestamp    = (Get-Date).ToString('o')
                Mode         = if ($Full) { 'Full' } else { 'Standard' }
                Total        = $packages.Count
                Succeeded    = $successCount
                Failed       = $failCount
                DownloadedMB = [math]::Round($totalDownloadedMB, 2)
                DurationSec  = [math]::Round($runSw.Elapsed.TotalSeconds, 1)
            } | ConvertTo-Json -Compress
            [System.IO.File]::AppendAllText($histFile, ($rec + [Environment]::NewLine), [System.Text.UTF8Encoding]::new($false))
        } catch { }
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
        return [PSCustomObject]@{
            Success      = ($failCount -eq 0)
            Total        = $packages.Count
            Succeeded    = $successCount
            Failed       = $failCount
            DownloadedMB = [math]::Round($totalDownloadedMB, 2)
            Results      = $results
        }
    }
}

function global:guncelle-tam {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Position = 0)][string]$Id,
        [string[]]$Exclude = @(),
        [switch]$Silent,
        [switch]$IncludeUnknown,
        [switch]$DryRun,
        [switch]$Force,
        [switch]$ListOnly,
        [switch]$Kapat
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
        [switch]$DryRun,
        [switch]$Force,
        [switch]$ListOnly,
        [switch]$Kapat
    )
    $params = @{}
    foreach ($k in $PSBoundParameters.Keys) { $params[$k] = $PSBoundParameters[$k] }
    $params['Full'] = $true
    $params['IncludeUnknown'] = $true
    if ($PSBoundParameters.ContainsKey('WhatIf') -or $DryRun -or $WhatIfPreference -or $PSCmdlet.ShouldProcess('Sistem', 'guncelle-sistem')) {
        guncelle @params
    }
}

# ==============================================================================
#  CLI PROCESS RUNNER & DIAGNOSTICS HELPER
# ==============================================================================
function global:Invoke-ArsenikCliProcess {
    param(
        [string]$FilePath,
        [string[]]$ArgumentList,
        [int]$TimeoutSeconds = 180
    )
    $pinfo = New-Object System.Diagnostics.ProcessStartInfo
    $pinfo.FileName = $FilePath
    $pinfo.Arguments = (($ArgumentList | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' ')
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
            try { $proc.Kill() } catch { }
        } else {
            $exitCode = $proc.ExitCode
        }

        $outText = try { $outTask.GetAwaiter().GetResult() } catch { '' }
        $errText = try { $errTask.GetAwaiter().GetResult() } catch { '' }
    } finally {
        if ($proc) { $proc.Dispose() }
    }

    $combinedLog = ($outText + "`n" + $errText).Trim()

    $diag = 'Basarili'
    if ($timedOut) {
        $diag = "Network / API Timeout (Surec ${TimeoutSeconds}s icinde tamamlanamadi)"
    } elseif ($exitCode -ne 0) {
        if ($combinedLog -match '(?i)EACCES|EPERM|Access is denied|PermissionError|requires administrative|yetki' -or $exitCode -in @(5, 740)) {
            $diag = 'Elevation Required (UAC)'
        } elseif ($combinedLog -match '(?i)EBUSY|used by another process|locked|kilitli|in use') {
            $diag = 'Process Locked / In Use'
        } elseif ($combinedLog -match '(?i)ETIMEDOUT|ECONNREFUSED|timeout|timed out|Connection reset|WebException') {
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

# ==============================================================================
#  CLI GUNCELLE: GELİSTİRİCİ VE PAKET YÖNETİCİ CLI ARACLARI
# ==============================================================================
function global:cliguncelle {
    <#
    .SYNOPSIS
        CLI ve gelistirici paket yoneticilerini otomatik tarayip guncelleyen dayanikli motor.
    .DESCRIPTION
        npm (-g), pip/pipx, cargo, dotnet tool, uv, scoop, choco, gh extension gibi CLI araclarini
        otomatik tespit eder; kilitli, yetki isteyen veya ag hatasi veren araclarda sureci kesmeden
        180s zaman asimi korumasiyla gunceller ve detayli teshis raporu sunar.
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    [OutputType([PSCustomObject[]])]
    param(
        [switch]$DryRun,
        [switch]$Silent,
        [switch]$Force
    )

    $isSimulation = ($PSBoundParameters.ContainsKey('WhatIf') -and $PSBoundParameters['WhatIf']) -or $WhatIfPreference -or $DryRun
    if (-not $isSimulation) { $null = $PSCmdlet.ShouldProcess('CLI Araclari', 'Guncelle') }

    if (-not $Silent) {
        Write-Host "`n  ==========================================================================" -ForegroundColor Cyan
        Write-Host "   [CLI GUNCELLE] Gelistirici & Paket Yonetici CLI Araclari Motoru" -ForegroundColor White
        Write-Host "  ==========================================================================" -ForegroundColor Cyan
        if ($isSimulation) {
            Write-Host "  [WhatIf / DryRun Modu] Sadece tarama yapilacak, paket degisikligi uygulanmayacak.`n" -ForegroundColor DarkYellow
        }
    }

    $cliResults = [System.Collections.Generic.List[PSCustomObject]]::new()

    # 1. NPM (Global)
    $npmCmd = Get-Command npm.cmd, npm.exe, npm -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($npmCmd) {
        if (-not $Silent) { Write-Host "  [1/10] npm (-g) paketleri taraniyor..." -ForegroundColor Cyan }
        $npmExe = $npmCmd.Source
        if ($isSimulation) {
            $scanProc = Invoke-ArsenikCliProcess -FilePath $npmExe -ArgumentList @('-g', 'outdated', '--json') -TimeoutSeconds 3
            $outdatedCount = 0
            if ($scanProc.Output -and $scanProc.Output.Trim().StartsWith('{')) {
                try {
                    $json = $scanProc.Output | ConvertFrom-Json
                    if ($json) { $outdatedCount = @($json.PSObject.Properties).Count }
                } catch { }
            }
            $status = if ($outdatedCount -gt 0) { "Guncelleme Var ($outdatedCount paket)" } else { "Guncel" }
            if (-not $Silent) { Write-Host "     -> npm: $status" -ForegroundColor $(if ($outdatedCount -gt 0) { 'Yellow' } else { 'Green' }) }
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'npm (-g)'
                Status     = if ($outdatedCount -gt 0) { 'Guncelleme Var' } else { 'Guncel' }
                Action     = "npm -g outdated ($outdatedCount paket)"
                Diagnostic = 'Basarili'
            })
        } else {
            if (-not $Silent) { Write-Host "     -> npm paketleri guncelleniyor (npm update -g)..." -ForegroundColor Yellow }
            $upArgs = @('update', '-g')
            if ($Force) { $upArgs += '--force' }
            $procRes = Invoke-ArsenikCliProcess -FilePath $npmExe -ArgumentList $upArgs -TimeoutSeconds 180
            $isOk = ($procRes.ExitCode -eq 0)
            if (-not $Silent) { Write-Host ("     -> " + $(if ($isOk) { "[OK] npm paketleri guncellendi." } else { "[!] npm: " + $procRes.Diagnostic })) -ForegroundColor $(if ($isOk) { 'Green' } else { 'Yellow' }) }
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'npm (-g)'
                Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                Action     = 'npm update -g'
                Diagnostic = $procRes.Diagnostic
            })
        }
    } else {
        $cliResults.Add([PSCustomObject]@{
            Tool       = 'npm (-g)'
            Status     = 'Atlandi'
            Action     = 'npm bulunamadi'
            Diagnostic = 'Tool Not In PATH'
        })
    }

    # 2. PIP / PIPX (Python)
    $pipCmd = Get-Command pip.exe, pip -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pipCmd) {
        if (-not $Silent) { Write-Host "  [2/10] pip paketleri taraniyor..." -ForegroundColor Cyan }
        $pipExe = $pipCmd.Source
        if ($isSimulation) {
            $scanProc = Invoke-ArsenikCliProcess -FilePath $pipExe -ArgumentList @('list', '--outdated', '--format=json') -TimeoutSeconds 3
            $outdatedCount = 0
            if ($scanProc.Output -and $scanProc.Output.Trim().StartsWith('[')) {
                try {
                    $json = $scanProc.Output | ConvertFrom-Json
                    if ($json) { $outdatedCount = @($json).Count }
                } catch { }
            }
            $status = if ($outdatedCount -gt 0) { "Guncelleme Var ($outdatedCount paket)" } else { "Guncel" }
            if (-not $Silent) { Write-Host "     -> pip: $status" -ForegroundColor $(if ($outdatedCount -gt 0) { 'Yellow' } else { 'Green' }) }
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'pip'
                Status     = if ($outdatedCount -gt 0) { 'Guncelleme Var' } else { 'Guncel' }
                Action     = "pip list --outdated ($outdatedCount paket)"
                Diagnostic = 'Basarili'
            })
        } else {
            if (-not $Silent) { Write-Host "     -> pip motoru guncelleniyor (pip install --upgrade pip)..." -ForegroundColor Yellow }
            $procRes = Invoke-ArsenikCliProcess -FilePath $pipExe -ArgumentList @('install', '--upgrade', 'pip') -TimeoutSeconds 180
            $isOk = ($procRes.ExitCode -eq 0)
            if (-not $Silent) { Write-Host ("     -> " + $(if ($isOk) { "[OK] pip guncellendi." } else { "[!] pip: " + $procRes.Diagnostic })) -ForegroundColor $(if ($isOk) { 'Green' } else { 'Yellow' }) }
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'pip'
                Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                Action     = 'pip install --upgrade pip'
                Diagnostic = $procRes.Diagnostic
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

    # pipx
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

    # 3. Cargo (Rust)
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

    # 4. Dotnet Tool
    $dotnetCmd = Get-Command dotnet.exe, dotnet -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($dotnetCmd) {
        if (-not $Silent) { Write-Host "  [4/10] dotnet tool bilesenleri taraniyor..." -ForegroundColor Cyan }
        $dotnetExe = $dotnetCmd.Source
        $chkProc = Invoke-ArsenikCliProcess -FilePath $dotnetExe -ArgumentList @('tool', 'list', '-g') -TimeoutSeconds 30
        if ($chkProc.CombinedLog -match 'No .NET SDKs were found') {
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

    # 5. UV (Fast Python Packaging)
    $uvCmd = Get-Command uv.exe, uv -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($uvCmd) {
        if (-not $Silent) { Write-Host "  [5/10] uv araclari taraniyor..." -ForegroundColor Cyan }
        $uvExe = $uvCmd.Source
        if ($isSimulation) {
            $scanProc = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('tool', 'list') -TimeoutSeconds 30
            if (-not $Silent) { Write-Host "     -> uv: tool listesi tarandi." -ForegroundColor Green }
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'uv'
                Status     = 'Guncel'
                Action     = 'uv tool list'
                Diagnostic = 'Basarili'
            })
        } else {
            if (-not $Silent) { Write-Host "     -> uv araclari ve kendisi guncelleniyor..." -ForegroundColor Yellow }
            $upTools = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('tool', 'upgrade', '--all') -TimeoutSeconds 180
            $upSelf  = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('self', 'update') -TimeoutSeconds 60
            $isOk = ($upTools.ExitCode -eq 0 -and $upSelf.ExitCode -eq 0)
            if (-not $Silent) { Write-Host ("     -> " + $(if ($isOk) { "[OK] uv araclari ve motor guncellendi." } else { "[!] uv: " + $upTools.Diagnostic })) -ForegroundColor $(if ($isOk) { 'Green' } else { 'Yellow' }) }
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'uv'
                Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                Action     = 'uv tool upgrade --all & uv self update'
                Diagnostic = if ($isOk) { 'Basarili' } else { $upTools.Diagnostic }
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

    # 6. Scoop
    $scoopCmd = Get-Command scoop.cmd, scoop.ps1, scoop -ErrorAction SilentlyContinue | Select-Object -First 1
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
            $procRes = Invoke-ArsenikCliProcess -FilePath $scoopExe -ArgumentList @('update', '*') -TimeoutSeconds 180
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

    # 7. Chocolatey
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

    # 8. GitHub CLI (gh extensions)
    $ghCmd = Get-Command gh.exe, gh -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($ghCmd) {
        if (-not $Silent) { Write-Host "  [8/10] GitHub CLI (gh) eklentileri taraniyor..." -ForegroundColor Cyan }
        $ghExe = $ghCmd.Source
        if ($isSimulation) {
            $scanProc = Invoke-ArsenikCliProcess -FilePath $ghExe -ArgumentList @('extension', 'list') -TimeoutSeconds 30
            if (-not $Silent) { Write-Host "     -> gh: eklenti taramasi tamamlandi." -ForegroundColor Green }
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'gh'
                Status     = 'Guncel'
                Action     = 'gh extension list'
                Diagnostic = 'Basarili'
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

    # 9. PNPM (Global)
    $pnpmCmd = Get-Command pnpm.cmd, pnpm.exe, pnpm -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pnpmCmd) {
        if (-not $Silent) { Write-Host "  [9/10] pnpm (-g) paketleri taraniyor..." -ForegroundColor Cyan }
        $pnpmExe = $pnpmCmd.Source
        if ($isSimulation) {
            $cliResults.Add([PSCustomObject]@{ Tool = 'pnpm (-g)'; Status = 'Guncel'; Action = 'pnpm list -g --depth=0'; Diagnostic = 'Basarili' })
        } else {
            $procRes = Invoke-ArsenikCliProcess -FilePath $pnpmExe -ArgumentList @('update', '-g') -TimeoutSeconds 180
            $isOk = ($procRes.ExitCode -eq 0)
            $cliResults.Add([PSCustomObject]@{ Tool = 'pnpm (-g)'; Status = if ($isOk) { 'Basarili' } else { 'Basarisiz' }; Action = 'pnpm update -g'; Diagnostic = $procRes.Diagnostic })
        }
    } else {
        $cliResults.Add([PSCustomObject]@{ Tool = 'pnpm (-g)'; Status = 'Atlandi'; Action = 'pnpm bulunamadi'; Diagnostic = 'Tool Not In PATH' })
    }

    # 10. Bun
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

    # Standalone CLI Report (Arsenik Night TrueColor)
    if (-not $Silent) {
        Write-ArsenikBanner -Title 'CLI ARACLARI GUNCELLEME VE TESHIS RAPORU' -Accent 'Purple' -Width 78
        foreach ($r in $cliResults) {
            $lvl = switch -Wildcard ($r.Status) {
                'Basarili'   { 'OK' }
                'Guncel'     { 'OK' }
                'Atlandi'    { 'Skip' }
                '*Guncelleme*' { 'Warn' }
                default      { 'Err' }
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
        [switch]$Force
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
    } catch { }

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
                } catch { }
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
            $cmdArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command `"Start-Transcript -Path '$logFileEscaped' -Append; winget upgrade --all --include-unknown --accept-package-agreements --accept-source-agreements --silent --disable-interactivity; Stop-Transcript`""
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
