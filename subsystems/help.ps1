# ==============================================================================
#  ARSENIK CLI - MINIMALIST HELP & COMMAND GUIDE (PS 5.1 & PS 7+)
#  yardim (Clean 3-Category Functional Reference + Git)
# ==============================================================================

[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
param()

if (-not (Test-Path -LiteralPath 'Variable:\global:ArsenikUiLoaded') -or -not $global:ArsenikUiLoaded) {
    $uiPath = Join-Path $PSScriptRoot 'ui.ps1'
    if (Test-Path -LiteralPath $uiPath) { . $uiPath }
}

function global:yardim {
    [CmdletBinding()]
    param(
        [ArgumentCompleter({
            param($commandName, $parameterName, $wordToComplete)
            $null = $commandName, $parameterName
            @('sistem', 'bakim', 'ag', 'baglanti', 'arac', 'pratik', 'git', 'hepsi') |
                Where-Object { $_ -like "$wordToComplete*" }
        })]
        [Parameter(Position = 0)]
        [string]$Kategori
    )

    $t = (Get-Variable -Name 'ArsenikTheme' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    if (-not $t) {
        $t = @{ Reset = ''; Bold = ''; Blue = ''; Amber = ''; Cyan = ''; Purple = ''; Green = ''; Text = '' }
    }

    $sb = [System.Text.StringBuilder]::new(4096)
    $addRow = {
        param([string]$Cmd, [string]$Desc, [string]$Accent)
        [void]$sb.AppendLine(("  {0}{1,-20}{2}  {3}{4}{2}" -f $Accent, $Cmd, $t.Reset, $t.Text, $Desc))
    }

    Write-ArsenikBanner -Title 'ARSENIK CLI' -Subtitle 'yardim <sistem|ag|arac|git|hepsi>' -Accent 'Cyan' -Width 64

    $katRaw = if ($Kategori) { $Kategori.Trim() } else { '' }
    $kat = $katRaw.Replace('ı', 'i').Replace('İ', 'i').Replace('I', 'i').ToLowerInvariant()
    $kat = $kat.Replace('ç', 'c').Replace('ş', 's').Replace('ğ', 'g').Replace('ö', 'o').Replace('ü', 'u')
    $showAll = ($kat -in @('all', 'hepsi', 'full', 'tam'))

    $showSistem = $showAll -or [string]::IsNullOrWhiteSpace($kat) -or ($kat -in @('sistem', 'bakim', 'system'))
    $showAg     = $showAll -or [string]::IsNullOrWhiteSpace($kat) -or ($kat -in @('ag', 'baglanti', 'net', 'network'))
    $showArac   = $showAll -or [string]::IsNullOrWhiteSpace($kat) -or ($kat -in @('arac', 'pratik', 'tools', 'ai'))
    $showGit    = $showAll -or ($kat -in @('git'))
    if (-not ($showSistem -or $showAg -or $showArac -or $showGit)) {
        [void]$sb.AppendLine("`n  $($t.Amber)[!] Bilinmeyen kategori: '$Kategori'. Gecerli kategoriler: sistem, bakim, ag, baglanti, arac, pratik, git, hepsi$($t.Reset)")
    }

    if ($showSistem) {
        [void]$sb.AppendLine("`n  $($t.Blue)$($t.Bold)SISTEM$($t.Reset)")
        & $addRow 'guncelle'         'Winget paket guncelleyici (-Full|-Auto|-ListOnly)' $t.Amber
        & $addRow 'guncelle-full'    'Onaysiz tam guncelleme (Winget+CLI+Surucu+Git)' $t.Amber
        & $addRow 'cliguncelle'      'CLI araclarini gunceller (npm, pip, uv, gh, bun) (-Json)' $t.Amber
        & $addRow 'donanim-guncelle' 'Donanim ve PnP surucu tarama/onarim (-Install)' $t.Amber
        & $addRow 'temizle'          'Temp/onbellek temizler (-DryRun|-Json|-GeriDonusum)' $t.Amber
        & $addRow 'sistem-saglik'    'Disk, TPM, VT-x, Win11 uyumluluk (-Deep|-Json)' $t.Amber
        & $addRow 'durum'            'CPU, GPU, RAM, disk ve IPv4 ozeti (-Json)' $t.Amber
        & $addRow 'otokapat <sure>'  'Zaman ayarli kapatma (-Test|-Json | iptalkapat)' $t.Amber
        & $addRow 'admin / yukselt'  'Yonetici (Admin) terminal/komut baslatir' $t.Amber
        & $addRow 'uptime'           'Sistem, oturum ve terminal suresi (-Json)' $t.Amber
    }

    if ($showAg) {
        [void]$sb.AppendLine("`n  $($t.Cyan)$($t.Bold)AG$($t.Reset)")
        & $addRow 'hiz-capraz'       '5 motorlu test (-CompareLast|-ExportPath *.md|*.csv)' $t.Cyan
        & $addRow 'hiz-profil'       'Hazir profil: -List | Oyun|Yayin|Toplanti|Tam' $t.Cyan
        & $addRow 'speedtest'        'Resmi Ookla Speedtest CLI (-Json | yedek: hiz-capraz)' $t.Cyan
        & $addRow 'bufferbloat'      'Yuk altinda gecikme ve Bufferbloat notu (A+ - F)' $t.Cyan
        & $addRow 'pingzero'         'Oyun sunuculari canli ping, P95 ve jitter (-Json)' $t.Cyan
        & $addRow 'dpi [ac|kapat]'   'Sansur kalkanini yonetir (-DryRun|-Json|tara)' $t.Cyan
        & $addRow 'dnstest/dnsleak'  'DNS/DoH hiz (-Json) | sizinti denetimi (-Json)' $t.Cyan
        & $addRow 'myip'             'Tam IPv4/IPv6, gecit, DoH ve ISP kimligi (-Json)' $t.Cyan
        & $addRow 'nextdns-durum'    'Canli NextDNS DoH/DoT, CLI ve kasa (-Json)' $t.Cyan
        & $addRow 'flushdns'         'DNS cozucu onbellegini temizler' $t.Cyan
        & $addRow 'ports / killport' 'Dinleyen portlar (-PublicOnly|-Json) | killport -WhatIf' $t.Cyan
    }

    if ($showArac) {
        [void]$sb.AppendLine("`n  $($t.Purple)$($t.Bold)ARACLAR$($t.Reset)")
        & $addRow 'arsenik-doktor'   'Profil sagligi ve CLI envanteri (-Json)' $t.Purple
        & $addRow 'profil-bench'     'Profil soguk acilis SLA olcumu (-Json)' $t.Purple
        & $addRow 'env-bul'          'Ortam/PATH denetimi (-PathOnly|-DeadOnly|-Json)' $t.Purple
        & $addRow 'zd / dosya-hash'  'Frecency dizin atla (-Add|-List) | SHA256 (sha256)' $t.Purple
        & $addRow 'arsenik-eklenti'  'Yerel eklentiler: list|validate|reload (-Json)' $t.Purple
        & $addRow 'll / la / tree'   'Modern eza dosya listesi ve agac gorunumu' $t.Purple
        & $addRow 'view / mkcd / fz' 'bat goruntule | klasor ac+gir | fzf hizli atla' $t.Purple
        & $addRow 'z / zi / Ctrl+R'  'zoxide dizin atlama | fzf komut gecmisi arama' $t.Purple
        & $addRow 'reload-profile'   'Profili temiz yeniden yukler (duzenle: ep)' $t.Purple
        & $addRow 'kaantrace'        'Profil hata ve olay gunlugunu gosterir' $t.Purple
    }

    if ($showGit) {
        [void]$sb.AppendLine("`n  $($t.Green)$($t.Bold)GIT$($t.Reset)")
        & $addRow 'gs / ga / gcommit' 'git status -sb | git add (-A) | git commit -m' $t.Green
        & $addRow 'gp / gl / gd'      'git push | git log -n 10 | git diff' $t.Green
        & $addRow 'gb / gco / gundo'  'git branch -a | git checkout | soft reset HEAD~1' $t.Green
        & $addRow 'git-ozet'          'Dal, ahead/behind, dosya durumu ozeti (-Json)' $t.Green
    }

    [void]$sb.AppendLine(("`n  {0}PS {1} ({2}) | Tum komutlar: yardim hepsi{3}`n" -f $t.Muted, $PSVersionTable.PSVersion, $PSVersionTable.PSEdition, $t.Reset))
    Write-Host $sb.ToString()
}
