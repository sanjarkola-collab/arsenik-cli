# ==============================================================================
#  ARSENIK CLI - PORTABLE INSTALLER, UPDATER & UNINSTALLER (PS 5.1 & PS 7+)
#  Safe by default: fail-closed SHA-256 verification, backup, UTF-8 BOM, AST
#  check, zero iex. Local plugins under local\ are never modified or deleted.
# ==============================================================================
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch]$InstallTools,
    [switch]$Uninstall,
    [switch]$NoBackup,
    [switch]$DryRun,
    [string]$Repo = $env:ARSENIK_REPO,
    [string]$Version = $(if (-not [string]::IsNullOrWhiteSpace($env:ARSENIK_VERSION)) { $env:ARSENIK_VERSION } else { 'latest' }),
    [switch]$SkipIntegrityCheck
)

$ErrorActionPreference = 'Stop'
$isSim = ($PSBoundParameters.ContainsKey('WhatIf') -and [bool]$PSBoundParameters['WhatIf']) -or [bool]$WhatIfPreference -or [bool]$DryRun

# TLS 1.2 for Windows PowerShell 5.1
try {
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
} catch { $null = $_ }

$myDocs = [System.Environment]::GetFolderPath('MyDocuments')
if ([string]::IsNullOrWhiteSpace($myDocs)) { $myDocs = Join-Path $HOME 'Documents' }
$ps5Dir = Join-Path $myDocs 'WindowsPowerShell'
$ps7Dir = Join-Path $myDocs 'PowerShell'

Write-Host ''
Write-Host '  ARSENIK CLI KURULUM VE YONETIM MOTORU' -ForegroundColor Cyan
Write-Host ('  Hedef PS 5.1 : {0}' -f $ps5Dir) -ForegroundColor DarkGray
Write-Host ('  Hedef PS 7+  : {0}' -f $ps7Dir) -ForegroundColor DarkGray
if ($isSim) {
    Write-Host '  [SIM] DryRun/WhatIf modu aktif - dosya degisikligi yapilmayacak.' -ForegroundColor Yellow
}
Write-Host ''

# ------------------------------------------------------------------------------
#  UNINSTALL MODE (preserves gitignored local\ plugins)
# ------------------------------------------------------------------------------
if ($Uninstall) {
    if ($isSim) {
        Write-Host '  [SIM] Arsenik profil dosyalari kaldirilacak (local\ korunur) ve varsa son yedek geri yuklenecek.' -ForegroundColor Yellow
        return
    }
    if (-not $PSCmdlet.ShouldProcess($ps5Dir, 'Arsenik CLI kaldir')) { return }

    $rmErrors = [System.Collections.Generic.List[string]]::new()
    foreach ($target in @(
        (Join-Path $ps5Dir 'Microsoft.PowerShell_profile.ps1'),
        (Join-Path $ps5Dir 'profile.ps1'),
        (Join-Path $ps5Dir 'Install-ArsenikProfile.ps1'),
        (Join-Path $ps7Dir 'Microsoft.PowerShell_profile.ps1'),
        (Join-Path $ps7Dir 'profile.ps1')
    )) {
        if (Test-Path -LiteralPath $target) {
            try { Remove-Item -LiteralPath $target -Force -ErrorAction Stop }
            catch { $rmErrors.Add("$target : $($_.Exception.Message)") }
        }
    }
    foreach ($rmDir in @('subsystems', 'ps7', 'Tests', 'examples')) {
        $dirTarget = Join-Path $ps5Dir $rmDir
        if (Test-Path -LiteralPath $dirTarget) {
            try { Remove-Item -LiteralPath $dirTarget -Recurse -Force -ErrorAction Stop }
            catch { $rmErrors.Add("$dirTarget : $($_.Exception.Message)") }
        }
    }

    $backupsRoot = Join-Path $ps5Dir 'backups'
    if (Test-Path -LiteralPath $backupsRoot) {
        $latestBak = Get-ChildItem -LiteralPath $backupsRoot -Directory -Filter 'pre-install_*' -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -First 1
        if ($latestBak) {
            Write-Host ('  [*] Onceki yedek geri yukleniyor: {0}' -f $latestBak.FullName) -ForegroundColor Cyan
            foreach ($f in @('profile.ps1', 'Microsoft.PowerShell_profile.ps1')) {
                $src = Join-Path $latestBak.FullName $f
                if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $ps5Dir $f) -Force }
            }
            $bakSub = Join-Path $latestBak.FullName 'subsystems'
            if (Test-Path -LiteralPath $bakSub) {
                Copy-Item -LiteralPath $bakSub -Destination $ps5Dir -Recurse -Force
            }
            $bakPs7 = Join-Path $latestBak.FullName 'ps7'
            if (Test-Path -LiteralPath $bakPs7) {
                if (-not (Test-Path -LiteralPath $ps7Dir)) { $null = New-Item -Path $ps7Dir -ItemType Directory -Force }
                Get-ChildItem -LiteralPath $bakPs7 -Filter '*.ps1' -File -ErrorAction SilentlyContinue | ForEach-Object {
                    Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $ps7Dir $_.Name) -Force
                }
            }
        }
    }
    if ($rmErrors.Count -gt 0) {
        Write-Warning ("Bazi dosya/dizinler silinemedi (kilitli olabilir): " + ($rmErrors -join '; '))
    } else {
        Write-Host '  [OK] Arsenik CLI kaldirildi (local\ eklentileri korundu).' -ForegroundColor Green
    }
    return
}

# ------------------------------------------------------------------------------
#  SOURCE RESOLUTION (Local Repo vs Verified GitHub Release Artifact)
# ------------------------------------------------------------------------------
$tempBootstrap = $null
$sourceRoot = $null
$localRoot = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }

if ((Test-Path -LiteralPath (Join-Path $localRoot 'Microsoft.PowerShell_profile.ps1')) -and
    (Test-Path -LiteralPath (Join-Path $localRoot 'subsystems\core.ps1'))) {
    $sourceRoot = (Resolve-Path -LiteralPath $localRoot).Path
    Write-Host ('  [+] Yerel kaynak bulundu: {0}' -f $sourceRoot) -ForegroundColor Green
} else {
    if ([string]::IsNullOrWhiteSpace($Repo)) {
        throw "Uzak kurulum icin -Repo 'owner/repo' parametresi veya ARSENIK_REPO ortam degiskeni gereklidir."
    }
    if ($Repo -cnotmatch '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$') {
        throw "Gecersiz -Repo degeri: '$Repo' (beklenen bicim: owner/repo)."
    }
    if ([string]::IsNullOrWhiteSpace($Version) -or $Version -cnotmatch '^(latest|v[0-9A-Za-z._-]{1,64})$' -or $Version.Contains('..')) {
        throw "Gecersiz -Version degeri: '$Version' (beklenen: 'latest' veya 'v<surum>')."
    }

    $releaseBase = if ($Version -ceq 'latest') {
        "https://github.com/$Repo/releases/latest/download"
    } else {
        "https://github.com/$Repo/releases/download/" + [System.Uri]::EscapeDataString($Version)
    }
    $zipUrl = "$releaseBase/arsenik-cli.zip"
    $checksumUrl = "$releaseBase/release-checksums.txt"

    $tempBootstrap = Join-Path ([System.IO.Path]::GetTempPath()) ('arsenik_bootstrap_' + [System.Guid]::NewGuid().ToString('N'))
    $zipPath = Join-Path $tempBootstrap 'arsenik-cli.zip'
    $extractDir = Join-Path $tempBootstrap 'src'

    Write-Host ('  [*] Surum paketi indiriliyor ({0}): {1}' -f $Version, $zipUrl) -ForegroundColor Cyan
    if (-not $isSim) {
        $null = New-Item -Path $tempBootstrap -ItemType Directory -Force
        Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
        $actualHash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToUpperInvariant()

        if ($SkipIntegrityCheck) {
            Write-Warning ("SHA-256 dogrulamasi atlandi (-SkipIntegrityCheck). Indirilen SHA-256: $actualHash")
        } else {
            $expectedHash = $null
            try {
                $checksumResp = Invoke-WebRequest -Uri $checksumUrl -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
                $checksumText = if ($checksumResp.Content -is [byte[]]) {
                    [System.Text.Encoding]::UTF8.GetString($checksumResp.Content)
                } else {
                    [string]$checksumResp.Content
                }
                foreach ($line in ($checksumText -split "`r?`n")) {
                    if ([regex]::IsMatch($line, '^\s*([0-9A-Fa-f]{64})\s+\*?arsenik-cli\.zip\s*$', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
                        $m = [regex]::Match($line, '^\s*([0-9A-Fa-f]{64})\s+\*?arsenik-cli\.zip\s*$', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
                        $expectedHash = $m.Groups[1].Value.ToUpperInvariant()
                        break
                    }
                }
            } catch {
                if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue }
                throw "GUVENLIK: release-checksums.txt indirilemedi ($checksumUrl): $($_.Exception.Message). Fail-closed ilkesi geregi kurulum durduruldu."
            }

            if ([string]::IsNullOrWhiteSpace($expectedHash)) {
                if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue }
                throw "GUVENLIK: release-checksums.txt icinde arsenik-cli.zip icin gecerli SHA-256 satiri bulunamadi. Fail-closed ilkesi geregi kurulum durduruldu."
            }
            if ($actualHash -cne $expectedHash) {
                if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue }
                throw "GUVENLIK IHLALI: Indirilen arsenik-cli.zip SHA-256 uyusmazligi! Beklenen=$expectedHash, Bulunan=$actualHash"
            }
            Write-Host ('  [OK] SHA-256 dogrulandi: {0}...' -f $actualHash.Substring(0, 16)) -ForegroundColor Green
        }

        Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force
        $entryMatch = Get-ChildItem -LiteralPath $extractDir -Filter 'Microsoft.PowerShell_profile.ps1' -Recurse -File |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.DirectoryName 'subsystems\core.ps1') } |
            Select-Object -First 1
        if (-not $entryMatch) {
            throw "Indirilen surum arsivinde Arsenik profil dosyalari bulunamadi."
        }
        $sourceRoot = $entryMatch.DirectoryName
        Write-Host ('  [+] Arsiv acildi: {0}' -f $sourceRoot) -ForegroundColor Green
    } else {
        Write-Host ('  [SIM] Indirilecek surum arsivi: {0}' -f $zipUrl) -ForegroundColor Yellow
        Write-Host ('  [SIM] Dogrulanacak checksum   : {0}' -f $checksumUrl) -ForegroundColor Yellow
    }
}

try {
    $sameAsPs5 = $false
    if ($sourceRoot) {
        $normSrc = [System.IO.Path]::GetFullPath($sourceRoot).TrimEnd('\')
        $normDst = [System.IO.Path]::GetFullPath($ps5Dir).TrimEnd('\')
        $sameAsPs5 = [string]::Equals($normSrc, $normDst, [System.StringComparison]::OrdinalIgnoreCase)
    }

    # 1. Confirm before backup/install (local\ is never overwritten or deleted)
    $bakDir = $null
    if ($isSim) {
        Write-Host ('  [SIM] Kurulum dizinleri hazirlanacak: {0} ve {1}' -f $ps5Dir, $ps7Dir) -ForegroundColor Yellow
    } else {
        if (-not $PSCmdlet.ShouldProcess($ps5Dir, 'Arsenik CLI profil dosyalarini kur')) { return }

        # Backup existing files AFTER ShouldProcess so declined -Confirm leaves no orphan backup
        if (-not $NoBackup -and -not $sameAsPs5) {
            $existingPs5Prof = Join-Path $ps5Dir 'Microsoft.PowerShell_profile.ps1'
            $hasExisting = (Test-Path -LiteralPath $existingPs5Prof) -or
                           (Test-Path -LiteralPath (Join-Path $ps5Dir 'profile.ps1')) -or
                           (Test-Path -LiteralPath (Join-Path $ps5Dir 'subsystems')) -or
                           (Test-Path -LiteralPath (Join-Path $ps7Dir 'Microsoft.PowerShell_profile.ps1')) -or
                           (Test-Path -LiteralPath (Join-Path $ps7Dir 'profile.ps1'))
            if ($hasExisting) {
                $isArsenikAlready = $false
                if (Test-Path -LiteralPath $existingPs5Prof -PathType Leaf) {
                    try {
                        $headText = (Get-Content -LiteralPath $existingPs5Prof -TotalCount 10 -ErrorAction SilentlyContinue) -join "`n"
                        if ($headText -match 'ARSENIK CLI') { $isArsenikAlready = $true }
                    } catch { $null = $_ }
                }
                $bakPrefix = if ($isArsenikAlready) { 'upgrade_' } else { 'pre-install_' }
                $bakDir = Join-Path $ps5Dir ('backups\' + $bakPrefix + (Get-Date -Format 'yyyyMMdd_HHmmss_fff'))
                $bakPs7 = Join-Path $bakDir 'ps7'
                $null = New-Item -Path $bakDir, $bakPs7 -ItemType Directory -Force
                foreach ($f in @('profile.ps1', 'Microsoft.PowerShell_profile.ps1', 'Install-ArsenikProfile.ps1')) {
                    $p = Join-Path $ps5Dir $f
                    if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination (Join-Path $bakDir $f) -Force }
                }
                foreach ($bd in @('subsystems', 'ps7', 'Tests', 'examples')) {
                    $exD = Join-Path $ps5Dir $bd
                    if (Test-Path -LiteralPath $exD -PathType Container) { Copy-Item -LiteralPath $exD -Destination $bakDir -Recurse -Force }
                }
                foreach ($f in @('profile.ps1', 'Microsoft.PowerShell_profile.ps1')) {
                    $p7 = Join-Path $ps7Dir $f
                    if (Test-Path -LiteralPath $p7) { Copy-Item -LiteralPath $p7 -Destination (Join-Path $bakPs7 $f) -Force }
                }
                Write-Host ('  [+] Mevcut profil yedeklendi: {0}' -f $bakDir) -ForegroundColor Green
            }
        }

        if (-not (Test-Path -LiteralPath $ps5Dir)) { $null = New-Item -Path $ps5Dir -ItemType Directory -Force }
        if (-not (Test-Path -LiteralPath $ps7Dir)) { $null = New-Item -Path $ps7Dir -ItemType Directory -Force }

        try {
            if (-not $sameAsPs5) {
                foreach ($f in @('profile.ps1', 'Microsoft.PowerShell_profile.ps1', 'Install-ArsenikProfile.ps1')) {
                    $srcFile = Join-Path $sourceRoot $f
                    if (Test-Path -LiteralPath $srcFile) { Copy-Item -LiteralPath $srcFile -Destination (Join-Path $ps5Dir $f) -Force -ErrorAction Stop }
                }
                foreach ($dirName in @('subsystems', 'ps7', 'Tests', 'examples')) {
                    $srcDir = Join-Path $sourceRoot $dirName
                    if (Test-Path -LiteralPath $srcDir) {
                        $dstDir = Join-Path $ps5Dir $dirName
                        if (Test-Path -LiteralPath $dstDir) {
                            try {
                                Remove-Item -LiteralPath $dstDir -Recurse -Force -ErrorAction Stop
                            } catch {
                                throw "Eski dizin temizlenemedi ($dstDir): $($_.Exception.Message)"
                            }
                        }
                        Copy-Item -LiteralPath $srcDir -Destination $ps5Dir -Recurse -Force -ErrorAction Stop
                    }
                }
            }

            # Sync PowerShell 7+ and WinPS 5.1 env/PATH sync helper (profile.ps1) + PS7 delegation loader
            $ps7SourceDir = Join-Path $sourceRoot 'ps7'
            $srcProfileHelper = Join-Path $ps7SourceDir 'profile.ps1'
            if (Test-Path -LiteralPath $srcProfileHelper) {
                Copy-Item -LiteralPath $srcProfileHelper -Destination (Join-Path $ps7Dir 'profile.ps1') -Force -ErrorAction Stop
                if (-not $sameAsPs5) {
                    Copy-Item -LiteralPath $srcProfileHelper -Destination (Join-Path $ps5Dir 'profile.ps1') -Force -ErrorAction Stop
                }
            }
            $src7Loader = Join-Path $ps7SourceDir 'Microsoft.PowerShell_profile.ps1'
            if (Test-Path -LiteralPath $src7Loader) {
                Copy-Item -LiteralPath $src7Loader -Destination (Join-Path $ps7Dir 'Microsoft.PowerShell_profile.ps1') -Force -ErrorAction Stop
            }

            # Enforce UTF-8 BOM & Verify AST on all installed .ps1 files (recursive for modular subsystems)
            $utf8Bom = [System.Text.UTF8Encoding]::new($true)
            $installedScripts = @(
                (Join-Path $ps5Dir 'profile.ps1'),
                (Join-Path $ps5Dir 'Microsoft.PowerShell_profile.ps1'),
                (Join-Path $ps5Dir 'Install-ArsenikProfile.ps1'),
                (Join-Path $ps7Dir 'profile.ps1'),
                (Join-Path $ps7Dir 'Microsoft.PowerShell_profile.ps1')
            ) + @(Get-ChildItem -LiteralPath (Join-Path $ps5Dir 'subsystems') -Filter '*.ps1' -Recurse -File | Select-Object -ExpandProperty FullName)

            $astErrCount = 0
            foreach ($scriptPath in $installedScripts) {
                if (-not (Test-Path -LiteralPath $scriptPath)) { continue }
                Unblock-File -LiteralPath $scriptPath -ErrorAction SilentlyContinue
                $bytes = [System.IO.File]::ReadAllBytes($scriptPath)
                if ($bytes.Length -lt 3 -or $bytes[0] -ne 0xEF -or $bytes[1] -ne 0xBB -or $bytes[2] -ne 0xBF) {
                    $txt = [System.IO.File]::ReadAllText($scriptPath, [System.Text.Encoding]::UTF8)
                    [System.IO.File]::WriteAllText($scriptPath, $txt, $utf8Bom)
                }
                $tokens = $null; $errors = $null
                $null = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$errors)
                if ($errors.Count -gt 0) {
                    $astErrCount += $errors.Count
                    Write-Warning ('AST hatasi ({0}): {1}' -f (Split-Path $scriptPath -Leaf), $errors[0].Message)
                }
            }
            foreach ($extraDir in @('ps7', 'Tests', 'examples')) {
                $edPath = Join-Path $ps5Dir $extraDir
                if (Test-Path -LiteralPath $edPath -PathType Container) {
                    Get-ChildItem -LiteralPath $edPath -Filter '*.ps1' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
                        Unblock-File -LiteralPath $_.FullName -ErrorAction SilentlyContinue
                    }
                }
            }
            if ($astErrCount -gt 0) {
                throw "Kurulum sonrasi AST dogrulamasinda $astErrCount hata bulundu."
            }
            Write-Host ('  [OK] {0} profil ve alt sistem betigi UTF-8 BOM & AST dogrulamasiyla kuruldu.' -f $installedScripts.Count) -ForegroundColor Green
        } catch {
            $installErr = $_.Exception.Message
            if ($bakDir -and (Test-Path -LiteralPath $bakDir -PathType Container)) {
                Write-Warning "Kurulum basarisiz oldu ($installErr); yedekten geri donuluyor: $bakDir"
                foreach ($f in @('profile.ps1', 'Microsoft.PowerShell_profile.ps1', 'Install-ArsenikProfile.ps1')) {
                    $bf = Join-Path $bakDir $f
                    if (Test-Path -LiteralPath $bf -PathType Leaf) { Copy-Item -LiteralPath $bf -Destination (Join-Path $ps5Dir $f) -Force -ErrorAction SilentlyContinue }
                }
                foreach ($f7 in @('profile.ps1', 'Microsoft.PowerShell_profile.ps1')) {
                    $bf7 = Join-Path (Join-Path $bakDir 'ps7') $f7
                    if (Test-Path -LiteralPath $bf7 -PathType Leaf) { Copy-Item -LiteralPath $bf7 -Destination (Join-Path $ps7Dir $f7) -Force -ErrorAction SilentlyContinue }
                }
                foreach ($bd in @('subsystems', 'ps7', 'Tests', 'examples')) {
                    $bDir = Join-Path $bakDir $bd
                    if (Test-Path -LiteralPath $bDir -PathType Container) {
                        $dstB = Join-Path $ps5Dir $bd
                        if (Test-Path -LiteralPath $dstB) { Remove-Item -LiteralPath $dstB -Recurse -Force -ErrorAction SilentlyContinue }
                        Copy-Item -LiteralPath $bDir -Destination $ps5Dir -Recurse -Force -ErrorAction SilentlyContinue
                    }
                }
            }
            throw
        }
    }

    # 3. Optional Recommended CLI Tools via winget
    if ($InstallTools) {
        $recommendedTools = @(
            @{ Cmd = 'eza.exe';            Id = 'eza-community.eza' },
            @{ Cmd = 'bat.exe';            Id = 'sharkdp.bat' },
            @{ Cmd = 'fzf.exe';            Id = 'junegunn.fzf' },
            @{ Cmd = 'zoxide.exe';         Id = 'ajeetdsouza.zoxide' },
            @{ Cmd = 'rg.exe';             Id = 'BurntSushi.ripgrep.MSVC' },
            @{ Cmd = 'fd.exe';             Id = 'sharkdp.fd' },
            @{ Cmd = 'speedtest.exe';      Id = 'Ookla.Speedtest.CLI' },
            @{ Cmd = 'librespeed-cli.exe'; Id = 'LibreSpeed.librespeed-cli' }
        )
        $wingetCmd = Get-Command winget.exe -ErrorAction SilentlyContinue
        if (-not $wingetCmd) {
            Write-Warning 'winget.exe bulunamadi; onerilen CLI araclari atlandi.'
        } else {
            Write-Host "`n  [*] Onerilen CLI araclari denetleniyor..." -ForegroundColor Cyan
            foreach ($tool in $recommendedTools) {
                if (Get-Command $tool.Cmd -ErrorAction SilentlyContinue) {
                    Write-Host ('  [OK] {0} zaten kurulu.' -f $tool.Cmd) -ForegroundColor DarkGreen
                } elseif ($isSim) {
                    Write-Host ('  [SIM] Kurulacak: {0} ({1})' -f $tool.Cmd, $tool.Id) -ForegroundColor Yellow
                } else {
                    Write-Host ('  [->] Kuruluyor: {0} ({1})...' -f $tool.Cmd, $tool.Id) -ForegroundColor Yellow
                    & $wingetCmd.Source install --id $tool.Id --exact --accept-package-agreements --accept-source-agreements --disable-interactivity
                    if ($LASTEXITCODE -ne 0) {
                        Write-Warning ("{0} kurulumu sifirdan farkli kodla sonlandi ({1})." -f $tool.Id, $LASTEXITCODE)
                    }
                }
            }
        }
    }

    Write-Host ''
    Write-Host '  [TAMAMLANDI] Arsenik CLI kurulumu hazir!' -ForegroundColor Green
    Write-Host '  Etkinlestirmek icin terminali yeniden baslatin veya yazin: reload-profile' -ForegroundColor Cyan
    Write-Host '  Komut rehberi icin: yardim   |   Yerel eklentiler: arsenik-eklenti list' -ForegroundColor DarkGray
    Write-Host ''
} finally {
    if ($tempBootstrap -and (Test-Path -LiteralPath $tempBootstrap)) {
        Remove-Item -LiteralPath $tempBootstrap -Recurse -Force -ErrorAction SilentlyContinue
    }
}
