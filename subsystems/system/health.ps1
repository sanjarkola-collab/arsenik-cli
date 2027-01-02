# ==============================================================================
#  ARSENIK CLI - SYSTEM / DRIVERS, ADMIN & HEALTH
# ==============================================================================

# ==============================================================================
#  SURUCU (DRIVER) GUNCELLEME VE DONANIM DENETIMI
# ==============================================================================


[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name kept for backward compatibility.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseOutputTypeCorrectly', '', Justification = 'Function returns composite, nullable, or -Json switch-dependent output.')]
param()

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

    $isSimulation = ($PSBoundParameters.ContainsKey('WhatIf') -and [bool]$PSBoundParameters['WhatIf']) -or [bool]$WhatIfPreference -or [bool]$DryRun

    # 1. Donanim Degisikliklerini Tara (-Scan)
    if ($Scan) {
        if ($isSimulation) {
            Write-Host "  [WhatIf / DryRun] pnputil /scan-devices simule edildi." -ForegroundColor DarkYellow
            return
        }
        if (-not $isAdmin) {
            Write-Host "  [!] Donanim taramasi (pnputil /scan-devices) icin Yonetici (Administrator) yetkisi gereklidir." -ForegroundColor Yellow
            Write-Host "      Tavsiye: Yonetici olarak calistirmak icin: 'yukselt donanim-guncelle -Scan'" -ForegroundColor DarkGray
            return
        }
        Write-Host "  -> Donanim degisiklikleri taranıyor (pnputil /scan-devices)..." -ForegroundColor Cyan
        $pnputilExe = Join-Path $env:SystemRoot 'System32\pnputil.exe'
        if (Test-Path -LiteralPath $pnputilExe -PathType Leaf) {
            & $pnputilExe /scan-devices | Out-Host
        }
        Write-Host "  [OK] Donanim taramasi tamamlandi." -ForegroundColor Green
        return
    }

    # 2. Surucu Listeleme (-List / -ListAll)
    if ($ListAll -or $ListOnly) {
        driver-liste
        return
    }

    if ($isSimulation -and -not $Install -and -not $DriversPath) {
        Write-Host "  [WhatIf / DryRun] PnP donanim ve surucu kontrolu yapildi (degisiklik uygulanmadi)." -ForegroundColor DarkYellow
        return
    }
    if (-not $isSimulation -and $Install -and -not $PSCmdlet.ShouldProcess('Donanim Suruculeri', 'driverguncelle')) { return }

    if ($Install -and -not $isSimulation -and -not $isAdmin) {
        Write-Host "  [!] Surucu kurmak icin Yonetici (Administrator) yetkisi gereklidir." -ForegroundColor Yellow
        Write-Host "      Tavsiye: Yonetici olarak calistirmak icin terminale 'yukselt donanim-guncelle -Install' veya 'yukselt donanım-güncelle -Install' yazabilirsiniz." -ForegroundColor DarkGray
        return
    }

    $root = if (Get-Command -Name 'Get-KaanUtilRoot' -CommandType Function -ErrorAction SilentlyContinue) {
        Get-KaanUtilRoot
    } elseif (Get-Command -Name 'Get-KaanProfileRoot' -CommandType Function -ErrorAction SilentlyContinue) {
        Get-KaanProfileRoot
    } else {
        $null
    }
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
        if ($isSimulation -and -not $forward.ContainsKey('DryRun')) {
            $forward['DryRun'] = $true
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
                        if ([int]$res.ResultCode -eq 2) {
                            Write-Host "  [OK] Surucu kurulumlari tamamlandi (Sonuc kodu: $($res.ResultCode))." -ForegroundColor Green
                        } else {
                            Write-Host "  [!] Surucu kurulumlari tam basarili degil (Sonuc kodu: $($res.ResultCode))." -ForegroundColor Yellow
                        }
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
            $infFiles = @(Get-ChildItem -LiteralPath $DriversPath -Filter '*.inf' -Recurse -File -ErrorAction SilentlyContinue |
                Where-Object { [string]::Equals($_.Extension, '.inf', [StringComparison]::OrdinalIgnoreCase) })
            if ($infFiles.Count -eq 0) {
                Write-Host "  [!] Belirtilen klasorde hicbir .inf surucu dosyasi bulunamadi: $DriversPath" -ForegroundColor Yellow
            } else {
                Write-Host ("  [*] {0} adet .inf surucu paketi tespit edildi." -f $infFiles.Count) -ForegroundColor Gray
                # Dijital Imza / Authenticode 1:1 INF <-> .cat Guvenlik Denetimi
                $catFiles = @(Get-ChildItem -LiteralPath $DriversPath -Filter '*.cat' -Recurse -File -ErrorAction SilentlyContinue |
                    Where-Object { [string]::Equals($_.Extension, '.cat', [StringComparison]::OrdinalIgnoreCase) })
                $unsignedCount = 0
                $uncoveredInfCount = 0
                $validCatsByDir = @{}
                foreach ($cat in $catFiles) {
                    $sig = Get-AuthenticodeSignature -LiteralPath $cat.FullName -ErrorAction SilentlyContinue
                    if (-not $sig -or $sig.Status -ne 'Valid') {
                        $unsignedCount++
                        Write-Host ("  [!] Imzasiz/Dogrulanamayan Katalog: {0} ({1})" -f $cat.Name, $(if ($sig) { $sig.Status } else { 'Imza Yok' })) -ForegroundColor Yellow
                    } else {
                        $dKey = $cat.DirectoryName.TrimEnd('\').ToLowerInvariant()
                        if (-not $validCatsByDir.ContainsKey($dKey)) { $validCatsByDir[$dKey] = New-Object System.Collections.Generic.List[string] }
                        $validCatsByDir[$dKey].Add($cat.FullName)
                    }
                }
                foreach ($inf in $infFiles) {
                    $dKey = $inf.DirectoryName.TrimEnd('\').ToLowerInvariant()
                    $dirCats = if ($validCatsByDir.ContainsKey($dKey)) { @($validCatsByDir[$dKey]) } else { @() }
                    $infText = try { [System.IO.File]::ReadAllText($inf.FullName) } catch { '' }
                    $catMatches = [regex]::Matches($infText, '^\s*CatalogFile(?:\.NTamd64(?:\.[^\s=]+)?|\.NTx86(?:\.[^\s=]+)?|\.NTarm64(?:\.[^\s=]+)?|\.NT)?\s*=\s*"?([^"\r\n;]+)"?', ([System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::Multiline -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant))
                    $infCovered = $false
                    if ($catMatches.Count -gt 0) {
                        $dirPrefix = [System.IO.Path]::GetFullPath($inf.DirectoryName).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
                        $allCatsOk = $true
                        foreach ($cm in $catMatches) {
                            $relCat = $cm.Groups[1].Value.Trim()
                            $catCandidate = if ([System.IO.Path]::IsPathRooted($relCat)) { [System.IO.Path]::GetFullPath($relCat) } else { [System.IO.Path]::GetFullPath((Join-Path $inf.DirectoryName $relCat)) }
                            if (-not ($catCandidate.StartsWith($dirPrefix, [StringComparison]::OrdinalIgnoreCase) -and ($dirCats -contains $catCandidate))) {
                                $allCatsOk = $false
                                break
                            }
                            if (Get-Command -Name 'Test-FileCatalog' -ErrorAction SilentlyContinue) {
                                try {
                                    $catRes = Test-FileCatalog -CatalogFilePath $catCandidate -Path $inf.DirectoryName -Detailed -ErrorAction Stop
                                    $hasMismatch = ($null -ne $catRes.PSObject.Properties['HashMismatch'] -and $catRes.HashMismatch -and @($catRes.HashMismatch).Count -gt 0)
                                    $hasUncatalogedCode = $false
                                    $catNormMap = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                                    if ($catRes.CatalogItems -and $catRes.PathItems) {
                                        foreach ($ckItem in $catRes.CatalogItems.Keys) {
                                            $ckNorm = ([string]$ckItem).Replace('/', '\').TrimStart('\')
                                            $catNormMap[$ckNorm] = [string]$catRes.CatalogItems[$ckItem]
                                        }
                                        $codeExtRx = [regex]::new('\.(sys|dll|exe|drv|ocx|cpl|scr|cat|msi|inf|ps1|psm1|psd1|bat|cmd|vbs|vbe|js|jse|wsf|wsh|hta|msc|reg|sct|wsc)$', ([System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant))
                                        foreach ($pkItem in $catRes.PathItems.Keys) {
                                            $pkNorm = ([string]$pkItem).Replace('/', '\').TrimStart('\')
                                            if ($catNormMap.ContainsKey($pkNorm)) {
                                                if (-not [string]::Equals($catNormMap[$pkNorm], [string]$catRes.PathItems[$pkItem], [StringComparison]::OrdinalIgnoreCase)) {
                                                    $hasMismatch = $true
                                                    break
                                                }
                                            } elseif ($codeExtRx.IsMatch($pkNorm)) {
                                                $hasUncatalogedCode = $true
                                                break
                                            }
                                        }
                                    }
                                    if ($catRes.Status -ne 'Valid') {
                                        $dirLen = [System.IO.Path]::GetFullPath($inf.DirectoryName).TrimEnd('\', '/').Length + 1
                                        $infFull = [System.IO.Path]::GetFullPath($inf.FullName)
                                        $infRel = if ($infFull.Length -gt $dirLen) { $infFull.Substring($dirLen).Replace('/', '\') } else { $inf.Name }
                                        $ck = if ($catRes.CatalogItems) { @($catRes.CatalogItems.Keys | Where-Object { [string]::Equals(([string]$_).Replace('/', '\').TrimStart('\'), $infRel, [StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1 } else { $null }
                                        $pk = if ($catRes.PathItems) { @($catRes.PathItems.Keys | Where-Object { [string]::Equals(([string]$_).Replace('/', '\').TrimStart('\'), $infRel, [StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1 } else { $null }
                                        if ($hasMismatch -or $hasUncatalogedCode -or -not $ck -or -not $pk -or -not [string]::Equals([string]$catRes.CatalogItems[$ck], [string]$catRes.PathItems[$pk], [StringComparison]::OrdinalIgnoreCase)) {
                                            $allCatsOk = $false
                                            break
                                        }
                                    } elseif ($hasMismatch -or $hasUncatalogedCode) {
                                        $allCatsOk = $false
                                        break
                                    }
                                } catch {
                                    $allCatsOk = $false
                                    break
                                }
                            }
                        }
                        $infCovered = $allCatsOk
                    } elseif ($dirCats.Count -gt 0 -and (Get-Command -Name 'Test-FileCatalog' -ErrorAction SilentlyContinue)) {
                        foreach ($catCandidate in $dirCats) {
                            try {
                                $catRes = Test-FileCatalog -CatalogFilePath $catCandidate -Path $inf.DirectoryName -Detailed -ErrorAction Stop
                                $hasMismatch = ($null -ne $catRes.PSObject.Properties['HashMismatch'] -and $catRes.HashMismatch -and @($catRes.HashMismatch).Count -gt 0)
                                $hasUncatalogedCode = $false
                                $catNormMap = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                                if ($catRes.CatalogItems -and $catRes.PathItems) {
                                    foreach ($ckItem in $catRes.CatalogItems.Keys) {
                                        $ckNorm = ([string]$ckItem).Replace('/', '\').TrimStart('\')
                                        $catNormMap[$ckNorm] = [string]$catRes.CatalogItems[$ckItem]
                                    }
                                    $codeExtRx = [regex]::new('\.(sys|dll|exe|drv|ocx|cpl|scr|cat|msi|inf|ps1|psm1|psd1|bat|cmd|vbs|vbe|js|jse|wsf|wsh|hta|msc|reg|sct|wsc)$', ([System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant))
                                    foreach ($pkItem in $catRes.PathItems.Keys) {
                                        $pkNorm = ([string]$pkItem).Replace('/', '\').TrimStart('\')
                                        if ($catNormMap.ContainsKey($pkNorm)) {
                                            if (-not [string]::Equals($catNormMap[$pkNorm], [string]$catRes.PathItems[$pkItem], [StringComparison]::OrdinalIgnoreCase)) {
                                                $hasMismatch = $true
                                                break
                                            }
                                        } elseif ($codeExtRx.IsMatch($pkNorm)) {
                                            $hasUncatalogedCode = $true
                                            break
                                        }
                                    }
                                }
                                $infDirPrefix = $inf.DirectoryName.TrimEnd('\') + '\'
                                $infRel = if ($inf.FullName.StartsWith($infDirPrefix, [StringComparison]::OrdinalIgnoreCase)) { $inf.FullName.Substring($infDirPrefix.Length).Replace('/', '\') } else { $inf.Name }
                                $ck = if ($catRes.CatalogItems) { @($catRes.CatalogItems.Keys | Where-Object { [string]::Equals(([string]$_).Replace('/', '\').TrimStart('\'), $infRel, [StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1 } else { $null }
                                $pk = if ($catRes.PathItems) { @($catRes.PathItems.Keys | Where-Object { [string]::Equals(([string]$_).Replace('/', '\').TrimStart('\'), $infRel, [StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1 } else { $null }
                                if (-not $hasMismatch -and -not $hasUncatalogedCode -and $ck -and $pk -and [string]::Equals([string]$catRes.CatalogItems[$ck], [string]$catRes.PathItems[$pk], [StringComparison]::OrdinalIgnoreCase)) {
                                    $infCovered = $true
                                    break
                                }
                            } catch { $null = $_ }
                        }
                    }
                    if (-not $infCovered) {
                        $uncoveredInfCount++
                        Write-Host ("  [!] Katalogla dogrulanamayan INF: {0}" -f $inf.FullName) -ForegroundColor Yellow
                    }
                }
                if ($catFiles.Count -eq 0) {
                    Write-Host "  [!] Guvenlik engeli: klasorde hicbir .cat imza katalogu bulunamadi." -ForegroundColor Red
                }
                if ($Install -and -not $isSimulation) {
                    if ($catFiles.Count -eq 0 -or $unsignedCount -gt 0 -or $uncoveredInfCount -gt 0) {
                        Write-Host ("  [ENGEL] Imzasiz veya katalogsuz surucu paketi kurulmadi (cat={0}, unsigned={1}, uncoveredInf={2})." -f $catFiles.Count, $unsignedCount, $uncoveredInfCount) -ForegroundColor Red
                    } else {
                        $pnputilExe = Join-Path $env:SystemRoot 'System32\pnputil.exe'
                        $infPattern = Join-Path $DriversPath '*.inf'
                        $global:LASTEXITCODE = 0
                        & $pnputilExe /add-driver $infPattern /subdirs /install | Out-Host
                        if ($LASTEXITCODE -notin @(0, 3010)) {
                            Write-Host ("  [!] pnputil.exe hata kodu ile cikti: $LASTEXITCODE") -ForegroundColor Red
                        }
                    }
                } elseif ($Install -and $isSimulation) {
                    Write-Host "  [SIM] DryRun/WhatIf aktif: pnputil.exe /add-driver `"$(Join-Path $DriversPath '*.inf')`" /subdirs /install" -ForegroundColor DarkYellow
                } else {
                    Write-Host "  [PLANI] pnputil.exe /add-driver `"$(Join-Path $DriversPath '*.inf')`" /subdirs /install" -ForegroundColor DarkGray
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
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Wrapper forwards ShouldProcess parameters directly to driverguncelle.')]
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
    driverguncelle @PSBoundParameters
}

function global:donanım-güncelle {
    <#
    .SYNOPSIS
        Windows aygit ve donanim surucu tarama ve guncelleme motoru (Turkce karakterli tam sarmalayici).
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Wrapper forwards ShouldProcess parameters directly to driverguncelle.')]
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
        Windows tarafindan taninan imzali ve onayli aygit suruculerini listeler (-Json destekli).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string]$Filter,

        [switch]$ProblemOnly,

        [string]$Class,

        [switch]$Json
    )

    if (-not $Json) {
        Write-ArsenikBanner -Title 'DRIVER LISTE | Windows Onayli Suruculer' -Accent 'Cyan'
    }

    if ($ProblemOnly) {
        if (-not $Json) {
            Write-Host "  -> Donanim saglik durumu denetleniyor..." -ForegroundColor Yellow
        }
        $errors = @(Get-PnpDevice -Status Error,Degraded -ErrorAction SilentlyContinue)
        $unknown = @(Get-PnpDevice -Status Unknown -ErrorAction SilentlyContinue)
        if ($Json) {
            $errRows = @(foreach ($d in $errors) {
                if ($null -eq $d) { continue }
                [pscustomobject]@{
                    Status       = [string]$d.Status
                    Class        = [string]$d.Class
                    FriendlyName = [string]$d.FriendlyName
                    InstanceId   = [string]$d.InstanceId
                }
            })
            $unkRows = @(foreach ($d in $unknown) {
                if ($null -eq $d) { continue }
                [pscustomobject]@{
                    Status       = [string]$d.Status
                    Class        = [string]$d.Class
                    FriendlyName = [string]$d.FriendlyName
                    InstanceId   = [string]$d.InstanceId
                }
            })
            return ([ordered]@{
                Mode           = 'ProblemOnly'
                ErrorCount     = $errRows.Count
                UnknownCount   = $unkRows.Count
                ProblemDevices = $errRows
                UnknownDevices = $unkRows
            } | ConvertTo-Json -Depth 5)
        }
        if ($errors.Count -gt 0) {
            Write-Host ("`n  [!] {0} adet KRITIK / HATALI aygit bulundu:`n" -f $errors.Count) -ForegroundColor Red
            $errors | Select-Object Status, Class, FriendlyName, InstanceId | Format-Table -AutoSize
        } else {
            Write-Host "  [OK] Kritik veya hatali (Error/Degraded) donanim surucusu bulunamadi." -ForegroundColor Green
        }
        if ($unknown.Count -gt 0) {
            Write-Host ("  [*] {0} adet baglantisi kesilmis / pasif aygit kaydi mevcut." -f $unknown.Count) -ForegroundColor DarkGray
        }
        Write-Host ''
        return
    }

    if (-not $Json) {
        Write-Host "  -> Surucu veritabani sorgulaniyor (hizli CIM ozellik projeksiyonu)..." -ForegroundColor DarkGray
    }
    $query = @(Get-CimInstance Win32_PnPSignedDriver -Property DeviceName, DriverVersion, Manufacturer, DriverDate, IsSigned, DeviceClass -ErrorAction SilentlyContinue | Where-Object { $null -ne $_ -and $_.DeviceName })

    if ($Filter) {
        $fLower = $Filter.ToLowerInvariant()
        $query = @($query | Where-Object {
            ($null -ne $_.DeviceName -and ([string]$_.DeviceName).ToLowerInvariant().Contains($fLower)) -or
            ($null -ne $_.Manufacturer -and ([string]$_.Manufacturer).ToLowerInvariant().Contains($fLower))
        })
    }

    if ($Class) {
        $cLower = $Class.ToLowerInvariant()
        $query = @($query | Where-Object { $null -ne $_.DeviceClass -and ([string]$_.DeviceClass).ToLowerInvariant().Contains($cLower) })
    }

    $sorted = @($query | Sort-Object DeviceName)
    if ($Json) {
        $drvRows = @(foreach ($drv in $sorted) {
            $drvDate = if ($null -ne $drv.PSObject.Properties['DriverDate'] -and $null -ne $drv.DriverDate) {
                try { ([datetime]$drv.DriverDate).ToString('yyyy-MM-dd') } catch { [string]$drv.DriverDate }
            } else { $null }
            [pscustomobject]@{
                DeviceName    = [string]$drv.DeviceName
                DriverVersion = [string]$drv.DriverVersion
                Manufacturer  = if ($drv.Manufacturer) { [string]$drv.Manufacturer } else { 'Bilinmiyor' }
                DeviceClass   = [string]$drv.DeviceClass
                DriverDate    = $drvDate
                IsSigned      = [bool]$drv.IsSigned
            }
        })
        return ([ordered]@{
            Mode    = 'All'
            Filter  = if ($Filter) { $Filter } else { '' }
            Class   = if ($Class) { $Class } else { '' }
            Count   = $drvRows.Count
            Drivers = $drvRows
        } | ConvertTo-Json -Depth 5)
    }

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

        [switch]$Test,

        [switch]$Json
    )

    $isSimulation = $Test -or ($PSBoundParameters.ContainsKey('WhatIf') -and $PSBoundParameters['WhatIf']) -or $WhatIfPreference

    $filteredArgs = @()
    if ($SureInput) {
        foreach ($arg in $SureInput) {
            if ([regex]::IsMatch($arg, '^-(?:Test|WhatIf)$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
                $isSimulation = $true
            } elseif ($arg -match '^-Json$') {
                $Json = $true
            } else {
                $filteredArgs += $arg
            }
        }
    }

    $sureStr = if ($filteredArgs.Count -gt 0) { ($filteredArgs -join " ").Trim() } else { "" }
    if ([string]::IsNullOrWhiteSpace($sureStr)) {
        if ($isSimulation -or $Json) {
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
            if ($Json) {
                return ([ordered]@{
                    Success    = $false
                    DryRun     = [bool]$isSimulation
                    Input      = $sureStr
                    Minutes    = $null
                    Seconds    = $null
                    ShutdownAt = $null
                    Triggered  = $false
                    Error      = "Gecersiz saat formati: $sureStr (00:00 - 23:59 arasi giriniz)"
                } | ConvertTo-Json -Depth 3)
            }
            Write-Host "  [!] Gecersiz saat formati: $sureStr (00:00 - 23:59 arasi giriniz)" -ForegroundColor Red
            return $false
        }
        $simdi = Get-Date
        $hedefTarih = Get-Date -Hour $hedefSaat -Minute $hedefDakika -Second 0
        if ($hedefTarih -le $simdi) { $hedefTarih = $hedefTarih.AddDays(1) }
        $fark = $hedefTarih - $simdi
        $dakika = [math]::Max(1, [int][math]::Round($fark.TotalMinutes))
    }
    elseif ($sureStrClean -match "^(\d+)\s*(?:saat|sa|s|h)\s*(\d+)\s*(?:dakika|dak|dk|d|m|min)?$") {
        $hrs = 0.0; $mins = 0.0
        if (-not [double]::TryParse($Matches[1], [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$hrs) -or
            -not [double]::TryParse($Matches[2], [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$mins) -or
            ($hrs * 60 + $mins) -gt 5256000) {
            $dakika = 5256001
        } else {
            $dakika = [int][math]::Round(($hrs * 60) + $mins)
        }
    }
    elseif ($sureStrClean -match "^([\d\.,]+)\s*(?:saat|sa|s|h|hour|hours)$") {
        $saatSayi = 0.0
        if (-not [double]::TryParse(($Matches[1] -replace ",", "."), [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$saatSayi)) {
            if ($Json) {
                return ([ordered]@{
                    Success = $false; DryRun = [bool]$isSimulation; Input = $sureStr; Minutes = $null; Seconds = $null; ShutdownAt = $null; Triggered = $false
                    Error = "Sure formati anlasilamadi: $sureStr (Orn: 45, 45m, 2 saat, 01:30)"
                } | ConvertTo-Json -Depth 3)
            }
            Write-Host "  [!] Sure formati anlasilamadi: $sureStr (Orn: 45, 45m, 2 saat, 01:30)" -ForegroundColor Red
            return $false
        }
        $dakika = if ([double]::IsNaN($saatSayi) -or [double]::IsInfinity($saatSayi) -or ($saatSayi * 60) -gt 5256000) { 5256001 } else { [int][math]::Round($saatSayi * 60) }
    }
    elseif ($sureStrClean -match "^(\d+)\s*(?:dakika|dak|dk|d|m|min)?$") {
        $mVal = 0.0
        if (-not [double]::TryParse($Matches[1], [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$mVal) -or $mVal -gt 5256000) {
            $dakika = 5256001
        } else {
            $dakika = [int]$mVal
        }
    }
    else {
        if ($Json) {
            return ([ordered]@{
                Success    = $false
                DryRun     = [bool]$isSimulation
                Input      = $sureStr
                Minutes    = $null
                Seconds    = $null
                ShutdownAt = $null
                Triggered  = $false
                Error      = "Sure formati anlasilamadi: $sureStr (Orn: 45, 45m, 2 saat, 01:30)"
            } | ConvertTo-Json -Depth 3)
        }
        Write-Host "  [!] Sure formati anlasilamadi: $sureStr (Orn: 45, 45m, 2 saat, 01:30)" -ForegroundColor Red
        return $false
    }

    if ($dakika -le 0) {
        if ($Json) {
            return ([ordered]@{
                Success    = $false
                DryRun     = [bool]$isSimulation
                Input      = $sureStr
                Minutes    = $dakika
                Seconds    = $null
                ShutdownAt = $null
                Triggered  = $false
                Error      = "Kapatma suresi 0'dan buyuk olmalidir."
            } | ConvertTo-Json -Depth 3)
        }
        Write-Host "  [!] Kapatma suresi 0'dan buyuk olmalidir." -ForegroundColor Red
        return $false
    }
    $toplamSaniye = [int64]$dakika * 60
    if ($toplamSaniye -gt 315360000) {
        if ($Json) {
            return ([ordered]@{
                Success    = $false
                DryRun     = [bool]$isSimulation
                Input      = $sureStr
                Minutes    = $dakika
                Seconds    = $toplamSaniye
                ShutdownAt = $null
                Triggered  = $false
                Error      = "Maksimum shutdown suresi asildi (315360000 saniye)."
            } | ConvertTo-Json -Depth 3)
        }
        Write-Host "  [!] Maksimum shutdown suresi asildi (315360000 saniye)." -ForegroundColor Red
        return $false
    }
    $kapanisZamani = (Get-Date).AddMinutes($dakika)

    if (-not $isSimulation -and -not $PSCmdlet.ShouldProcess("$dakika dakika ($toplamSaniye sn)", 'Bilgisayari kapat (shutdown.exe)')) {
        return $false
    }

    if ($isSimulation) {
        if ($Json) {
            return ([ordered]@{
                Success    = $true
                DryRun     = $true
                Input      = $sureStr
                Minutes    = $dakika
                Seconds    = $toplamSaniye
                ShutdownAt = $kapanisZamani.ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
                Triggered  = $false
                ExitCode   = 0
            } | ConvertTo-Json -Depth 3)
        }
        Write-ArsenikSection -Title 'OTOKAPAT - TEST / SIMULASYON' -Accent 'Amber'
        Write-ArsenikKV -Key 'Girilen Sure'    -Value $sureStr -ValueColor 'Text'
        Write-ArsenikKV -Key 'Hesaplanan Sure' -Value ("{0} dakika ({1} saniye)" -f $dakika, $toplamSaniye) -ValueColor 'Cyan'
        Write-ArsenikKV -Key 'Kapanis Zamani'  -Value $kapanisZamani.ToString('HH:mm:ss (dd.MM.yyyy)') -ValueColor 'Amber'
        Write-ArsenikKV -Key 'Durum'           -Value 'Test basarili (kapatma tetiklenmedi)' -ValueColor 'Green'
        Write-ArsenikSectionEnd
        Write-Host ''
        return $true
    }

    $global:LASTEXITCODE = 0
    $shutdownExe = Join-Path $env:SystemRoot 'System32\shutdown.exe'
    & $shutdownExe /s /t $toplamSaniye /c "Otokapat: Bilgisayariniz kapatilacaktir."
    $shutdownExit = $LASTEXITCODE
    $ok = ($shutdownExit -eq 0)
    if ($Json) {
        return ([ordered]@{
            Success    = [bool]$ok
            DryRun     = $false
            Input      = $sureStr
            Minutes    = $dakika
            Seconds    = $toplamSaniye
            ShutdownAt = $kapanisZamani.ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
            Triggered  = [bool]$ok
            ExitCode   = $shutdownExit
        } | ConvertTo-Json -Depth 3)
    }

    Write-ArsenikSection -Title 'OTOKAPAT - ZAMAN AYARLI KAPATMA' -Accent 'Red'
    Write-ArsenikKV -Key 'Girilen Sure'   -Value $sureStr -ValueColor 'Text'
    Write-ArsenikKV -Key 'Kapanis Zamani' -Value ("{0} ({1} dakika sonra)" -f $kapanisZamani.ToString('HH:mm:ss'), $dakika) -ValueColor 'Amber'
    if ($ok) {
        Write-ArsenikKV -Key 'Durum' -Value 'Aktif (iptal: iptalkapat)' -ValueColor 'Green'
    } else {
        Write-ArsenikKV -Key 'Durum' -Value ("Baslatilamadi (Hata kodu: $shutdownExit)") -ValueColor 'Red'
    }
    Write-ArsenikSectionEnd
    Write-Host ''
    return $ok
}

function global:iptalkapat {
    [CmdletBinding()]
    param()
    $shutdownExe = Join-Path $env:SystemRoot 'System32\shutdown.exe'
    $global:LASTEXITCODE = 0
    & $shutdownExe /a 2>$null
    $exitCode = [int]$LASTEXITCODE
    if ($exitCode -eq 0) {
        Write-Host ("`n  {0} Zamanlanmis bilgisayar kapatma islemi iptal edildi.`n" -f (Format-ArsenikBadge -Text 'OK' -Level 'OK'))
    } elseif ($exitCode -eq 1116) {
        Write-Host ("`n  {0} Iptal edilecek zamanlanmis bir kapatma islemi bulunamadi.`n" -f (Format-ArsenikBadge -Text 'INFO' -Level 'Info'))
    } else {
        Write-Host ("`n  {0} Zamanlanmis kapatma iptal edilemedi (Hata kodu: {1}).`n" -f (Format-ArsenikBadge -Text 'WARN' -Level 'Warn'), $exitCode)
    }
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
        Bu, calisan gelistirme araclarini (IDE'ler, node, paket yoneticileri ve
        kullanici nokta-dizinleri) bozar: bu araclar acik dosyalarini ve soket/oturum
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
        [switch]$GeriDonusum,
        [Alias('WhatIfPreview')]
        [switch]$DryRun,
        [switch]$Json
    )

    $uiLoaded = (Test-Path -LiteralPath 'Variable:global:ArsenikUiLoaded') -and [bool]$global:ArsenikUiLoaded
    if (-not $Json -and -not $uiLoaded -and -not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        $parentDir = Split-Path -Path $PSScriptRoot -Parent
        foreach ($cand in @((Join-Path $parentDir 'ui.ps1'), (Join-Path $PSScriptRoot 'ui.ps1'))) {
            if ($cand -and (Test-Path -LiteralPath $cand -PathType Leaf)) { . $cand; break }
        }
    }

    if (-not $Json) {
        Write-Host ""
        if ($DryRun) {
            Write-Host "  * [DryRun] Sistem gecici dosyalari ve onbellekler taraniyor (silme yapilmayacak)..." -ForegroundColor Cyan
        } else {
            Write-Host "  * Sistem gecici dosyalari ve onbellekler temizleniyor..." -ForegroundColor Cyan
        }
    }

    # Guvenilir arac kok dizinleri - SABIT KULLANICI ADI YOK, hepsi ortam
    # degiskenlerinden turetilir.
    $userDotRoots = @(
        if (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE) -and (Test-Path -LiteralPath $env:USERPROFILE -PathType Container)) {
            Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Force -ErrorAction Ignore |
                Where-Object { $_.Name.StartsWith('.', [StringComparison]::Ordinal) } |
                ForEach-Object { $_.FullName }
        }
    )
    $trustedRoots = @(
        (Join-Path $env:LOCALAPPDATA 'Programs'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'),
        (Join-Path $env:APPDATA    'Code'),
        (Join-Path $env:APPDATA    'npm'),
        (Join-Path $env:USERPROFILE 'scoop')
    ) + $userDotRoots | Where-Object { $_ -and (Test-Path -LiteralPath $_) }

    $esik = (Get-Date).AddHours(-[Math]::Abs($MinAgeHours))
    $silinen = 0; $korunan = 0; [long]$freedBytes = 0
    $dnsFlushed = $false
    $recycleEmptied = $false
    $prefetchCleaned = $false

    $hasTrustedFn = [bool](Get-Command -Name 'Test-KaanTrustedPath' -CommandType Function -ErrorAction SilentlyContinue)
    foreach ($kok in @($env:TEMP, "$env:SystemRoot\Temp", (Join-Path $env:LOCALAPPDATA 'CrashDumps'))) {
        if (-not $kok -or -not (Test-Path -LiteralPath $kok)) { continue }
        foreach ($item in @(Get-ChildItem -LiteralPath $kok -Force -ErrorAction SilentlyContinue)) {
            if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { $korunan++; continue }
            # En YENI damga: dizinlerde LastWriteTime yanilticidir.
            $damga = if ($item.CreationTime -gt $item.LastWriteTime) { $item.CreationTime } else { $item.LastWriteTime }
            if ($damga -gt $esik) { $korunan++; continue }
            if ($hasTrustedFn -and (Test-KaanTrustedPath -Path $item.FullName -Roots $trustedRoots)) { $korunan++; continue }
            [long]$itemBytes = 0
            try {
                if ($item.PSIsContainer) {
                    $stack = [System.Collections.Generic.Stack[string]]::new()
                    $stack.Push($item.FullName)
                    $hasReparseChild = $false
                    $hasFreshChild = $false
                    while ($stack.Count -gt 0 -and -not $hasReparseChild -and -not $hasFreshChild) {
                        $curDir = $stack.Pop()
                        foreach ($child in @(Get-ChildItem -LiteralPath $curDir -Force -ErrorAction SilentlyContinue)) {
                            if (($child.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                                $hasReparseChild = $true
                                break
                            }
                            if ($child.PSIsContainer) {
                                $stack.Push($child.FullName)
                            } else {
                                if ($child.LastWriteTime -gt $esik -or $child.CreationTime -gt $esik) {
                                    $hasFreshChild = $true
                                    break
                                }
                                $itemBytes += [long]$child.Length
                            }
                        }
                    }
                    if ($hasReparseChild -or $hasFreshChild) {
                        $korunan++
                        continue
                    }
                } else {
                    $itemBytes = [long]$item.Length
                }
                if (-not $DryRun) {
                    Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
                }
                $silinen++
                $freedBytes += $itemBytes
            } catch {
                $korunan++
            }
        }
    }

    if ($IncludePrefetch -and -not $DryRun -and (Test-Path -LiteralPath "$env:SystemRoot\Prefetch")) {
        $pfItems = @(Get-ChildItem -LiteralPath "$env:SystemRoot\Prefetch" -Force -ErrorAction SilentlyContinue)
        $pfFailed = 0
        $pfRemoved = 0
        foreach ($pf in $pfItems) {
            try {
                Remove-Item -LiteralPath $pf.FullName -Recurse -Force -ErrorAction Stop
                $pfRemoved++
            } catch {
                $pfFailed++
            }
        }
        $prefetchCleaned = ($pfFailed -eq 0 -and ($pfRemoved -gt 0 -or $pfItems.Count -eq 0))
        if (-not $Json) {
            if ($prefetchCleaned) {
                Write-Host "  [!] Prefetch temizlendi ($pfRemoved oge) - ilk acilislar bir sureligine YAVASLAYACAK." -ForegroundColor DarkYellow
            } else {
                Write-Host "  [!] Prefetch kismen veya hic temizlenemedi ($pfRemoved silindi, $pfFailed engellendi; yonetici yetkisi gerekebilir)." -ForegroundColor Yellow
            }
        }
    }

    $dnsStatusText = 'Atlandi (-DryRun)'
    if (-not $DryRun) {
        try {
            Clear-DnsClientCache -ErrorAction Stop
            $dnsFlushed = $true
            $dnsStatusText = 'Temizlendi'
        } catch {
            $dnsStatusText = "Temizlenemedi: $($_.Exception.Message)"
        }
    }

    $recycleStatusText = if ($GeriDonusum) { 'Atlandi (-DryRun)' } else { 'Dokunulmadi (temizle -GeriDonusum)' }
    if ($GeriDonusum -and -not $DryRun) {
        try {
            Clear-RecycleBin -Force -ErrorAction Stop
            $recycleEmptied = $true
            $recycleStatusText = 'Bosaltildi'
        } catch {
            $recycleStatusText = "Bosaltilamadi: $($_.Exception.Message)"
        }
    }

    $freedDisplay = if (Get-Command -Name 'Format-KaanProfileSize' -CommandType Function -ErrorAction SilentlyContinue) {
        Format-KaanProfileSize $freedBytes
    } else {
        "$freedBytes B"
    }
    if ($Json) {
        return ([ordered]@{
            DryRun            = [bool]$DryRun
            MinAgeHours       = [Math]::Abs($MinAgeHours)
            DeletedCount      = $silinen
            ProtectedCount    = $korunan
            FreedBytes        = $freedBytes
            FreedDisplay      = $freedDisplay
            DnsFlushed        = [bool]$dnsFlushed
            RecycleBinEmptied = [bool]$recycleEmptied
            PrefetchCleaned   = [bool]$prefetchCleaned
        } | ConvertTo-Json -Depth 3)
    }

    $sectionTitle = if ($DryRun) { 'TEMIZLIK OZETI [DryRun]' } else { 'TEMIZLIK OZETI' }
    $countLabel = if ($DryRun) { 'Silinecek Oge' } else { 'Silinen Oge' }
    $gainLabel = if ($DryRun) { 'kazanilacak' } else { 'kazanildi' }
    $protectedNote = "$korunan oge (son $([Math]::Abs($MinAgeHours)) saatten yeni, aktif alt dosya veya arac dizini)"
    $useUi = [bool](Get-Command -Name 'Write-ArsenikSection' -CommandType Function -ErrorAction SilentlyContinue)
    if ($useUi) {
        Write-ArsenikSection -Title $sectionTitle -Accent 'Green'
        Write-ArsenikKV -Key $countLabel     -Value ("$silinen oge ($freedDisplay $gainLabel)") -ValueColor 'Green'
        Write-ArsenikKV -Key 'Korunan Oge'   -Value $protectedNote -ValueColor 'Muted'
        Write-ArsenikKV -Key 'DNS Onbellek'  -Value $dnsStatusText -ValueColor $(if ($dnsFlushed) { 'Green' } else { 'Muted' })
        Write-ArsenikKV -Key 'Cop Kutusu'    -Value $recycleStatusText -ValueColor $(if ($recycleEmptied) { 'Green' } else { 'Muted' })
        Write-ArsenikSectionEnd
        Write-Host ''
    } else {
        Write-Host "  [$sectionTitle]" -ForegroundColor Green
        Write-Host "  $countLabel : $silinen oge ($freedDisplay $gainLabel)" -ForegroundColor Green
        Write-Host "  Korunan Oge   : $protectedNote" -ForegroundColor Gray
        Write-Host "  DNS Onbellek  : $dnsStatusText" -ForegroundColor Gray
        Write-Host "  Cop Kutusu    : $recycleStatusText" -ForegroundColor Gray
        Write-Host ''
    }
}

# DURUM: Canli Donanim, CPU, GPU, RAM %, Disk, IPv4 ve Uptime HUD Tablosu
function global:durum {
    <#
    .SYNOPSIS
        Canli donanim, CPU, GPU, RAM %, disk, IPv4 ve uptime Arsenik Night HUD tablosu.
    #>
    [CmdletBinding()]
    param(
        [switch]$Json
    )

    $uiLoaded = (Test-Path -LiteralPath 'Variable:global:ArsenikUiLoaded') -and [bool]$global:ArsenikUiLoaded
    if (-not $Json -and -not $uiLoaded -and -not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        $parentDir = Split-Path -Path $PSScriptRoot -Parent
        foreach ($cand in @((Join-Path $parentDir 'ui.ps1'), (Join-Path $PSScriptRoot 'ui.ps1'))) {
            if ($cand -and (Test-Path -LiteralPath $cand -PathType Leaf)) { . $cand; break }
        }
    }

    $os  = Get-CimInstance Win32_OperatingSystem -Property Caption, BuildNumber, TotalVisibleMemorySize, FreePhysicalMemory, LastBootUpTime -ErrorAction SilentlyContinue
    $cpu = Get-CimInstance Win32_Processor -Property Name, LoadPercentage -ErrorAction SilentlyContinue | Select-Object -First 1
    $gpus = @(Get-CimInstance Win32_VideoController -Property Name -ErrorAction SilentlyContinue | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties['Name'] -and -not [string]::IsNullOrWhiteSpace([string]$_.Name) })
    $physGpus = @($gpus | Where-Object { -not [regex]::IsMatch([string]$_.Name, 'Microsoft Basic|Remote Desktop|Parsec|Hyper-V|Virtual', 'IgnoreCase, CultureInvariant') })
    $gpuNames = if ($physGpus.Count -gt 0) { @($physGpus | ForEach-Object { ([string]$_.Name).Trim() }) } else { @($gpus | ForEach-Object { ([string]$_.Name).Trim() }) }
    $gpuDisplay = ($gpuNames | Select-Object -Unique) -join ' + '

    $osCaption = if ($null -ne $os -and $null -ne $os.PSObject.Properties['Caption']) { [string]$os.Caption } else { 'Windows' }
    $osBuild   = if ($null -ne $os -and $null -ne $os.PSObject.Properties['BuildNumber']) { [string]$os.BuildNumber } else { [string][Environment]::OSVersion.Version.Build }
    $totRam    = if ($null -ne $os -and $null -ne $os.PSObject.Properties['TotalVisibleMemorySize'] -and $os.TotalVisibleMemorySize) { [math]::Round([double]$os.TotalVisibleMemorySize / 1MB, 1) } else { 0.0 }
    $freeRam   = if ($null -ne $os -and $null -ne $os.PSObject.Properties['FreePhysicalMemory'] -and $os.FreePhysicalMemory) { [math]::Round([double]$os.FreePhysicalMemory / 1MB, 1) } else { 0.0 }
    $usedRam   = [math]::Round([math]::Max(0.0, $totRam - $freeRam), 1)
    $ramPct    = if ($totRam -gt 0) { [math]::Round(($usedRam / $totRam) * 100) } else { 0 }
    $up        = if ($null -ne $os -and $null -ne $os.PSObject.Properties['LastBootUpTime'] -and $os.LastBootUpTime) { (Get-Date) - $os.LastBootUpTime } else { [timespan]::Zero }

    $localIp = '--'
    try {
        $defRoute = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1
        $ipObjs = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object {
                $null -ne $_ -and
                $_.IPAddress -ne '127.0.0.1' -and
                -not ([string]$_.IPAddress).StartsWith('169.254.', [StringComparison]::Ordinal) -and
                $_.PrefixOrigin -ne 'WellKnown' -and
                -not [regex]::IsMatch([string]$_.InterfaceAlias, 'Loopback|vEthernet|Hyper-V|WSL|Bluetooth|Teredo|isatap', 'IgnoreCase, CultureInvariant')
            })
        $ipObj = if ($defRoute) {
            $ipObjs | Where-Object { $_.InterfaceIndex -eq $defRoute.InterfaceIndex } | Select-Object -First 1
        } else { $null }
        if (-not $ipObj) { $ipObj = $ipObjs | Select-Object -First 1 }
        if ($null -ne $ipObj -and $null -ne $ipObj.PSObject.Properties['IPAddress']) { $localIp = [string]$ipObj.IPAddress }
    } catch { $null = $_ }

    $cpuLoad = 0.0
    $cpuName = ''
    if ($null -ne $cpu) {
        $cpuLoadRaw = if ($null -ne $cpu.PSObject.Properties['LoadPercentage']) { $cpu.LoadPercentage } else { $null }
        $cpuLoad = if ($null -ne $cpuLoadRaw) { [double]$cpuLoadRaw } else { 0.0 }
        $cpuName = if ($null -ne $cpu.PSObject.Properties['Name']) { ([string]$cpu.Name) -replace '\s+', ' ' } else { 'Bilinmiyor' }
    }

    $diskRows = [System.Collections.Generic.List[object]]::new()
    foreach ($disk in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -Property DeviceID, Size, FreeSpace -ErrorAction SilentlyContinue)) {
        if ($null -eq $disk -or $null -eq $disk.PSObject.Properties['Size'] -or -not $disk.Size -or [double]$disk.Size -le 0) { continue }
        $t = [math]::Round([double]$disk.Size / 1GB, 1)
        $freeRaw = if ($null -ne $disk.PSObject.Properties['FreeSpace'] -and $null -ne $disk.FreeSpace) { [double]$disk.FreeSpace } else { 0.0 }
        $f = [math]::Round($freeRaw / 1GB, 1)
        $u = [math]::Round([math]::Max(0.0, $t - $f), 1)
        $pct = if ($t -gt 0) { [math]::Round(($u / $t) * 100) } else { 0 }
        $diskRows.Add([ordered]@{
            DeviceID    = [string]$disk.DeviceID
            UsedGB      = $u
            TotalGB     = $t
            FreeGB      = $f
            UsedPercent = $pct
        })
    }

    if ($Json) {
        return ([ordered]@{
            OS             = $osCaption
            Build          = $osBuild
            UptimeSeconds  = [int][math]::Max(0, [math]::Floor($up.TotalSeconds))
            CpuName        = if ($cpuName) { $cpuName } else { $null }
            CpuLoadPercent = $cpuLoad
            Gpu            = if (-not [string]::IsNullOrWhiteSpace($gpuDisplay)) { $gpuDisplay } else { $null }
            LocalIPv4      = $localIp
            RamUsedGB      = $usedRam
            RamTotalGB     = $totRam
            RamFreeGB      = $freeRam
            RamPercent     = $ramPct
            Disks          = @($diskRows.ToArray())
        } | ConvertTo-Json -Depth 4)
    }

    Write-ArsenikBanner -Title 'SISTEM DURUMU | Donanim, Kaynak & Ag HUD' -Subtitle ("{0} (Build {1})" -f $osCaption, $osBuild) -Accent 'Cyan'

    Write-ArsenikSection -Title 'GENEL & ISLEMCI' -Accent 'Blue'
    Write-ArsenikKV -Key 'Calisma Suresi' -Value ("{0} gun, {1} saat, {2} dk" -f $up.Days, $up.Hours, $up.Minutes) -ValueColor 'White'
    if ($null -ne $cpu) {
        $cpuBar  = Format-ArsenikBar -Percent $cpuLoad -Width 14 -ShowPercent
        Write-ArsenikKV -Key 'Islemci (CPU)' -Value (Format-ArsenikTruncate -Text $cpuName -MaxLength 48) -ValueColor 'Cyan'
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

    foreach ($dr in $diskRows) {
        $dBar = Format-ArsenikBar -Percent $dr.UsedPercent -Width 12 -ShowPercent
        Write-ArsenikKV -Key ("Surucu [{0}]" -f $dr.DeviceID) -Value ("{0} ({1}/{2} GB, {3} GB bos)" -f $dBar, $dr.UsedGB, $dr.TotalGB, $dr.FreeGB) -ValueColor 'Text'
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
    param(
        [Alias('p')][switch]$Pretty,
        [switch]$Json
    )
    $null = $Pretty
    $now = Get-Date
    $formatSpan = {
        param([TimeSpan]$Span)
        if ($Span.Days -gt 0) { '{0} gun {1:D2} sa {2:D2} dk' -f $Span.Days, $Span.Hours, $Span.Minutes }
        else { '{0:D2} sa {1:D2} dk' -f $Span.Hours, $Span.Minutes }
    }

    $boot = $null
    try {
        $osBoot = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        if ($null -ne $osBoot -and $null -ne $osBoot.PSObject.Properties['LastBootUpTime']) {
            $boot = $osBoot.LastBootUpTime
        }
    } catch { Write-KaanProfileTrace -Scope 'uptime' -Message "Acilis zamani okunamadi: $($_.Exception.Message)" }

    $shellProcess = Get-Process -Id $PID -ErrorAction SilentlyContinue
    $shellStart = if ($null -ne $shellProcess -and $null -ne $shellProcess.PSObject.Properties['StartTime']) { $shellProcess.StartTime } else { $now }
    $logon = $null
    try {
        $logon = Get-Process -Name explorer -ErrorAction SilentlyContinue |
            Where-Object { $null -ne $shellProcess -and $_.SessionId -eq $shellProcess.SessionId -and $null -ne $_.PSObject.Properties['StartTime'] -and $_.StartTime } |
            Sort-Object StartTime | Select-Object -First 1 -ExpandProperty StartTime
    } catch { Write-KaanProfileTrace -Scope 'uptime' -Message "Oturum baslangici okunamadi: $($_.Exception.Message)" }

    if ($Json) {
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        return ([ordered]@{
            BootTime             = if ($boot) { $boot.ToString('o', $inv) } else { $null }
            SystemUptimeSeconds  = if ($boot) { [int][math]::Max(0, [math]::Floor(($now - $boot).TotalSeconds)) } else { $null }
            SessionLogonTime     = if ($logon) { $logon.ToString('o', $inv) } else { $null }
            SessionUptimeSeconds = if ($logon) { [int][math]::Max(0, [math]::Floor(($now - $logon).TotalSeconds)) } else { $null }
            ShellStartTime       = $shellStart.ToString('o', $inv)
            ShellUptimeSeconds   = [int][math]::Max(0, [math]::Floor(($now - $shellStart).TotalSeconds))
        } | ConvertTo-Json -Depth 3)
    }

    $uiLoaded = (Test-Path -LiteralPath 'Variable:global:ArsenikUiLoaded') -and [bool]$global:ArsenikUiLoaded
    if (-not $uiLoaded -and -not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        $parentDir = Split-Path -Path $PSScriptRoot -Parent
        foreach ($cand in @((Join-Path $parentDir 'ui.ps1'), (Join-Path $PSScriptRoot 'ui.ps1'))) {
            if ($cand -and (Test-Path -LiteralPath $cand -PathType Leaf)) { . $cand; break }
        }
    }

    $useUi = [bool](Get-Command -Name 'Write-ArsenikSection' -CommandType Function -ErrorAction SilentlyContinue)
    if ($useUi) {
        Write-ArsenikSection -Title 'UPTIME' -Accent 'Cyan'
        if ($boot) {
            Write-ArsenikKV -Key 'Sistem acik'     -Value ("{0}  (acilis {1:yyyy-MM-dd HH:mm})" -f (& $formatSpan ($now - $boot)), $boot) -ValueColor 'Cyan'
        } else {
            Write-ArsenikKV -Key 'Sistem acik'     -Value 'okunamadi (ayrinti: kaantrace)' -ValueColor 'Amber'
        }
        if ($logon) {
            Write-ArsenikKV -Key 'Windows oturumu' -Value ("{0}  (giris {1:yyyy-MM-dd HH:mm})" -f (& $formatSpan ($now - $logon)), $logon) -ValueColor 'Cyan'
        }
        Write-ArsenikKV -Key 'Bu terminal'         -Value ("{0}  (baslangic {1:HH:mm})" -f (& $formatSpan ($now - $shellStart)), $shellStart) -ValueColor 'Green'
        Write-ArsenikSectionEnd
        Write-Host ''
        return
    }

    Write-Host ''
    if ($boot) {
        Write-Host ("  Sistem acik      : {0}   (acilis {1:yyyy-MM-dd HH:mm})" -f (& $formatSpan ($now - $boot)), $boot) -ForegroundColor Cyan
    } else {
        Write-Host '  Sistem acik      : okunamadi (ayrinti: kaantrace)' -ForegroundColor Yellow
    }
    if ($logon) {
        Write-Host ("  Windows oturumu  : {0}   (giris {1:yyyy-MM-dd HH:mm})" -f (& $formatSpan ($now - $logon)), $logon) -ForegroundColor Cyan
    }
    Write-Host ("  Bu terminal      : {0}   (baslangic {1:HH:mm})" -f (& $formatSpan ($now - $shellStart)), $shellStart) -ForegroundColor Cyan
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
    param(
        [string]$Komut
    )

    $Argumanlar = @($args)
    if ([string]::IsNullOrWhiteSpace($Komut)) {
        Write-Host "  [!] Kullanim: yukselt <komut> [argumanlar...]" -ForegroundColor Yellow
        return
    }
    $normKomut = $Komut.Replace('ı', 'i').Replace('İ', 'i').Replace('I', 'i').Replace('ç', 'c').Replace('Ç', 'c').Replace('ş', 's').Replace('Ş', 's').Replace('ğ', 'g').Replace('Ğ', 'g').Replace('ö', 'o').Replace('Ö', 'o').Replace('ü', 'u').Replace('Ü', 'u').ToLowerInvariant()
    if ($normKomut -cnotmatch '^[A-Za-z][A-Za-z0-9_-]*$' -or (-not (Get-Command -Name $normKomut -CommandType Function -ErrorAction SilentlyContinue) -and -not (Get-Command -Name $Komut -CommandType Function -ErrorAction SilentlyContinue))) {
        Write-Host "  [!] '$Komut' bu profilde tanimli bir komut degil." -ForegroundColor Yellow
        return
    }
    $Komut = if (Get-Command -Name $Komut -CommandType Function -ErrorAction SilentlyContinue) { $Komut } else { $normKomut }
    $resolvedCmdObj = Get-Command -Name $Komut -CommandType Function -ErrorAction SilentlyContinue

    $literal = { param([string]$Value) "'" + $Value.Replace("'", "''") + "'" }
    $parts = New-Object 'System.Collections.Generic.List[string]'
    $root = if (Get-Command -Name 'Get-KaanUtilRoot' -CommandType Function -ErrorAction SilentlyContinue) {
        Get-KaanUtilRoot
    } elseif (Get-Command -Name 'Get-KaanProfileRoot' -CommandType Function -ErrorAction SilentlyContinue) {
        Get-KaanProfileRoot
    } else {
        $null
    }
    $curPwd = $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.Path
    if (-not [string]::IsNullOrWhiteSpace($curPwd)) { $parts.Add('Set-Location -LiteralPath ' + (& $literal $curPwd) + ';') }
    if ($root) { $parts.Add('$env:KAANUTIL_HOME = ' + (& $literal $root) + ';') }
    if ($resolvedCmdObj -and $resolvedCmdObj.ScriptBlock -and -not [string]::IsNullOrWhiteSpace($resolvedCmdObj.ScriptBlock.File)) {
        $cmdFile = [string]$resolvedCmdObj.ScriptBlock.File
        if ($cmdFile -match '\\local\\[^\\]+\.ps1$' -and (Test-Path -LiteralPath $cmdFile -PathType Leaf)) {
            $parts.Add('. ' + (& $literal $cmdFile) + ';')
        }
    }
    $parts.Add('& ' + (& $literal $Komut))
    $argArr = @($Argumanlar)
    for ($ai = 0; $ai -lt $argArr.Count; $ai++) {
        $argument = $argArr[$ai]
        if ($null -eq $argument) { continue }
        if ($argument -is [bool]) {
            $parts.Add($(if ($argument) { '$true' } else { '$false' }))
            continue
        }
        $argStr = [string]$argument
        if ($argStr.Length -eq 0) {
            $parts.Add("''")
            continue
        }
        if ($argStr -cmatch '^-[A-Za-z][A-Za-z0-9_]*:(?:\$true|\$false|true|false)$') {
            $splitColon = $argStr -split ':', 2
            $bLit = if ($splitColon[1] -imatch 'true') { '$true' } else { '$false' }
            $parts.Add($splitColon[0] + ':' + $bLit)
        } elseif ($argStr -cmatch '^(-[A-Za-z][A-Za-z0-9_]*):(.+)$') {
            $parts.Add($Matches[1] + ':' + (& $literal $Matches[2]))
        } elseif ($argStr -cmatch '^-[A-Za-z][A-Za-z0-9_]*:$' -and ($ai + 1) -lt $argArr.Count) {
            $nextArg = $argArr[$ai + 1]
            $ai++
            if ($nextArg -is [bool]) {
                $parts.Add($argStr + $(if ($nextArg) { '$true' } else { '$false' }))
            } elseif ([string]$nextArg -imatch '^(?:\$true|\$false|true|false)$') {
                $parts.Add($argStr + $(if ([string]$nextArg -imatch 'true') { '$true' } else { '$false' }))
            } else {
                $parts.Add($argStr + (& $literal ([string]$nextArg)))
            }
        } elseif ($argStr -cmatch '^-[A-Za-z][A-Za-z0-9_]*$') { $parts.Add($argStr) } else { $parts.Add((& $literal $argStr)) }
    }
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes(($parts -join ' ')))
    $shell = try { (Get-Process -Id $PID -ErrorAction Stop).Path } catch { $null }
    if ([string]::IsNullOrWhiteSpace($shell) -or [System.IO.Path]::GetFileName($shell) -notin @('pwsh.exe', 'powershell.exe')) {
        $shell = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
    }

    try {
        Start-Process -FilePath $shell -Verb RunAs -ArgumentList @('-NoExit', '-EncodedCommand', $encoded) -ErrorAction Stop | Out-Null
        Write-Host "  [OK] '$Komut' yonetici penceresinde baslatildi." -ForegroundColor Green
    } catch {
        Write-KaanProfileTrace -Scope "Elevation" -Message "yukselt ${Komut}: $($_.Exception.Message)"
        Write-Host "  [!] Yonetici penceresi acilamadi (UAC reddedildi veya engellendi)." -ForegroundColor Yellow
    }
}

# [WAU] Winget & Windows Update Otomatik Guncelleme Yoneticisi

function global:sistem-saglik {
    <#
    .SYNOPSIS
        Salt-okunur Windows 10/11 sistem, guvenlik, disk ve donanim uyumluluk saglik panosu.
    #>
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name.')]
    param(
        [switch]$Deep,
        [switch]$Json
    )

    $uiLoaded = (Test-Path -LiteralPath 'Variable:global:ArsenikUiLoaded') -and [bool](Get-Variable -Name 'ArsenikUiLoaded' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    if (-not $Json -and -not $uiLoaded -and -not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        $parentDir = Split-Path -Path $PSScriptRoot -Parent
        foreach ($cand in @((Join-Path $parentDir 'ui.ps1'), (Join-Path $PSScriptRoot 'ui.ps1'))) {
            if ($cand -and (Test-Path -LiteralPath $cand -PathType Leaf)) { . $cand; break }
        }
    }

    $cv = $null
    try { $cv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue } catch { $null = $_ }
    $cvBuild = if ($null -ne $cv -and $null -ne $cv.PSObject.Properties['CurrentBuildNumber']) { [string]$cv.CurrentBuildNumber } else { [string][Environment]::OSVersion.Version.Build }
    $cvUbr = if ($null -ne $cv -and $null -ne $cv.PSObject.Properties['UBR'] -and $null -ne $cv.UBR) { [string]$cv.UBR } else { '' }
    $buildStr = if (-not [string]::IsNullOrWhiteSpace($cvUbr)) { "$cvBuild.$cvUbr" } else { $cvBuild }
    $dispVer = if ($null -ne $cv -and $null -ne $cv.PSObject.Properties['DisplayVersion'] -and $cv.DisplayVersion) { [string]$cv.DisplayVersion } else { '-' }
    $pendingReboot = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
                     (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')

    $firmwareType = if ($env:firmware_type) { [string]$env:firmware_type } else { 'Bilinmiyor' }
    $bootPartStyle = 'Bilinmiyor'
    try {
        $bootDisk = Get-Disk -ErrorAction SilentlyContinue | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties['IsBoot'] -and $_.IsBoot -eq $true } | Select-Object -First 1
        if ($null -ne $bootDisk -and $null -ne $bootDisk.PSObject.Properties['PartitionStyle'] -and $bootDisk.PartitionStyle) { $bootPartStyle = [string]$bootDisk.PartitionStyle }
    } catch { $null = $_ }

    $secureBoot = 'N/A'
    try { $secureBoot = [string](Confirm-SecureBootUEFI) } catch { $secureBoot = 'N/A' }
    $tpmText = 'N/A'
    try {
        $tpm = Get-Tpm -ErrorAction SilentlyContinue
        if ($null -ne $tpm -and $null -ne $tpm.PSObject.Properties['TpmPresent'] -and $null -ne $tpm.PSObject.Properties['TpmReady']) {
            $tpmText = "Present=$($tpm.TpmPresent) Ready=$($tpm.TpmReady)"
        }
    } catch { $null = $_ }
    $vtx = 'N/A'
    try {
        $cpu = Get-CimInstance -ClassName Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $cpu -and $null -ne $cpu.PSObject.Properties['VirtualizationFirmwareEnabled']) { $vtx = [string]$cpu.VirtualizationFirmwareEnabled }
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
        $tasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $null -ne $_ -and $_.State -ne 'Disabled' })
        foreach ($tk in $tasks) {
            foreach ($act in @($tk.Actions)) {
                if ($null -eq $act) { continue }
                $exec = if ($null -ne $act.PSObject.Properties['Execute'] -and $act.Execute) { [string]$act.Execute } else { '' }
                $arg = if ($null -ne $act.PSObject.Properties['Arguments'] -and $act.Arguments) { [string]$act.Arguments } else { '' }
                if ([regex]::IsMatch($exec, '(^|\\)wmic(\.exe)?$|CheckStatus\.bat$', 'IgnoreCase, CultureInvariant') -or [regex]::IsMatch($arg, 'CheckStatus\.bat', 'IgnoreCase, CultureInvariant')) {
                    $brokenWmicTasks += ($tk.TaskPath + $tk.TaskName)
                    break
                }
            }
        }
    } catch { $null = $_ }

    $badPnp = @()
    try { $badPnp = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $null -ne $_ -and $_.Status -ne 'OK' -and $_.Status -ne 'Unknown' }) } catch { $null = $_ }
    $stoppedAuto = @()
    try {
        $stoppedAuto = @(Get-CimInstance -ClassName Win32_Service -ErrorAction SilentlyContinue | Where-Object {
            $null -ne $_ -and $_.StartMode -eq 'Auto' -and $_.State -ne 'Running' -and -not ($null -ne $_.PSObject.Properties['DelayedAutoStart'] -and $_.DelayedAutoStart -eq $true)
        })
    } catch { $null = $_ }

    $trimText = 'Bilinmiyor'
    $hadFsExit = Test-Path -LiteralPath 'Variable:\global:LASTEXITCODE'
    $prevFsExit = if ($hadFsExit) { $global:LASTEXITCODE } else { $null }
    try {
        $fsutilExe = Join-Path $env:SystemRoot 'System32\fsutil.exe'
        $fs = (& $fsutilExe behavior query DisableDeleteNotify 2>$null | Select-Object -First 1)
        if ($fs) { $trimText = $fs.Trim() }
    } catch { $null = $_ } finally {
        if ($hadFsExit) { $global:LASTEXITCODE = $prevFsExit } else { Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore }
    }

    $sysDriveLetter = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd(':', '\') } else { 'C' }
    $sysDrive = Get-PSDrive -Name $sysDriveLetter -ErrorAction SilentlyContinue
    $freeGb = if ($sysDrive) { [math]::Round($sysDrive.Free / 1GB, 1) } else { 0.0 }
    $tempMb = 0.0
    try {
        $tSum = (Get-ChildItem -LiteralPath $env:TEMP -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        if ($tSum) { $tempMb = [math]::Round($tSum / 1MB, 1) }
    } catch { $null = $_ }

    $deepChecks = $null
    if ($Deep) {
        $hadPrevExit = Test-Path -LiteralPath 'Variable:global:LASTEXITCODE'
        $prevExitCode = if ($hadPrevExit) { $global:LASTEXITCODE } else { $null }
        $hadNativePref = Test-Path -LiteralPath 'Variable:PSNativeCommandUseErrorActionPreference'
        $prevNativePref = if ($hadNativePref) { $PSNativeCommandUseErrorActionPreference } else { $null }
        try {
            $PSNativeCommandUseErrorActionPreference = $false
            $dismExe = Join-Path $env:SystemRoot 'System32\dism.exe'
            $winmgmtExe = Join-Path $env:SystemRoot 'System32\wbem\WinMgmt.exe'
            $global:LASTEXITCODE = -1
            $dismRaw = (& $dismExe /online /cleanup-image /checkhealth 2>&1 | Out-String)
            $dismExit = $LASTEXITCODE
            $dismRxOpts = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
            $dismMatch = ($dismRaw -split "\r?\n" | Where-Object { [regex]::IsMatch($_, 'corruption|bozulma|successfully|ba[sş]ar[iı]yla|no component store', $dismRxOpts) } | Select-Object -First 1)
            $dismText = if ($dismExit -eq 740 -or [regex]::IsMatch($dismRaw, '740|elevated|yonetici|yönetici', $dismRxOpts)) {
                'Yonetici yetkisi gerekli (yukselt sistem-saglik -Deep)'
            } elseif ($dismMatch) {
                $dismMatch.Trim()
            } elseif ($dismExit -eq 0) {
                'Tamamlandi'
            } else {
                "Hata (kod: $dismExit)"
            }

            $global:LASTEXITCODE = -1
            $wmiRaw = (& $winmgmtExe /verifyrepository 2>&1 | Out-String)
            $wmiExit = $LASTEXITCODE
            $wmiLine = ($wmiRaw -split "\r?\n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1)
            $wmiText = if ($wmiExit -eq 5 -or [regex]::IsMatch($wmiRaw, 'access is denied|erisim engellendi|erişim engellendi', $dismRxOpts)) {
                'Yonetici yetkisi gerekli (yukselt sistem-saglik -Deep)'
            } elseif ($wmiLine) {
                $wmiLine.Trim()
            } elseif ($wmiExit -eq 0) {
                'Tamamlandi'
            } else {
                "Hata (kod: $wmiExit)"
            }

            $deepChecks = [ordered]@{
                DismCheckHealth = $dismText
                WmiRepository   = $wmiText
            }
        } finally {
            if ($hadNativePref) { $PSNativeCommandUseErrorActionPreference = $prevNativePref } else { Remove-Variable -Name 'PSNativeCommandUseErrorActionPreference' -ErrorAction SilentlyContinue }
            if ($hadPrevExit) { $global:LASTEXITCODE = $prevExitCode } else { Remove-Variable -Name 'LASTEXITCODE' -Scope Global -ErrorAction SilentlyContinue }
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

