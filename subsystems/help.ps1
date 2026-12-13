# ==============================================================================
#  ARSENIK CLI - MINIMALIST HELP & COMMAND GUIDE (PS 5.1 & PS 7+)
#  yardim (Clean 3-Category Functional Reference + Git)
# ==============================================================================

if (-not $global:ArsenikUiLoaded) {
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

    $t = $global:ArsenikTheme

    $sb = [System.Text.StringBuilder]::new(8192)
    $addRow = {
        param([string]$Cmd, [string]$Desc, [string]$Accent)
        [void]$sb.AppendLine(("  {0}{1,-20}{2}  {3}{4}{2}" -f $Accent, $Cmd, $t.Reset, $t.Text, $Desc))
    }
    $addNote = {
        param([string]$Note)
        [void]$sb.AppendLine(("  {0,-20}  {1}{2}{3}" -f '', $t.Muted, $Note, $t.Reset))
    }

    Write-ArsenikBanner -Title 'ARSENIK CLI' -Subtitle 'yardim <sistem|ag|arac|git|hepsi>' -Accent 'Cyan' -Width 64

    $kat = if ($Kategori) { $Kategori.ToLowerInvariant().Trim() } else { '' }
    $showAll = ($kat -in @('all', 'hepsi', 'full', 'tam'))

    $showSistem = $showAll -or [string]::IsNullOrWhiteSpace($kat) -or ($kat -in @('sistem', 'bakim', 'system'))
    $showAg     = $showAll -or [string]::IsNullOrWhiteSpace($kat) -or ($kat -in @('ag', 'baglanti', 'net', 'network'))
    $showArac   = $showAll -or [string]::IsNullOrWhiteSpace($kat) -or ($kat -in @('arac', 'pratik', 'tools', 'ai'))
    $showGit    = $showAll -or ($kat -in @('git'))

    if ($showSistem) {
        [void]$sb.AppendLine("`n  $($t.Blue)$($t.Bold)SISTEM$($t.Reset)")
        & $addRow 'guncelle'         'Winget guncelleyici (-Full|-Auto|-ListOnly|-Exclude|-Source|-RefreshSources|-TimeoutSeconds|-Kapat)' $t.Amber
        & $addNote '-> USER/PORTABLE paketlerde oto de-elevation (Explorer token: 0x8A15007D / -1978335107 cozumu)'
        & $addRow 'guncelle-full'    'Onaysiz 4-katmanli tam guncelleme (Winget + CLI + Moduller + Suruculer + Defender/WAU + Git)' $t.Amber
        & $addRow 'cliguncelle'      'npm, pip, uv, cargo, dotnet, pnpm, bun, gh, scoop, choco (cli-guncelle)' $t.Amber
        & $addNote '-> -Tool|-Exclude|-IncludePipPackages|-IncludeModules | npm/pip/uv kilit & hata izolasyonu'
        & $addRow 'donanim-guncelle' 'Donanim ve PnP surucu tarama/onarim ([-Install])' $t.Amber
        & $addRow 'temizle'          'Temp, onbellek ve cop kutusunu temizler' $t.Amber
        & $addRow 'durum'            'CPU, GPU, RAM, disk ve IPv4 ozeti' $t.Amber
        & $addRow 'otokapat <sure>'  'Zaman ayarli kapatma (Orn: 45, 01:30 | iptal: iptalkapat)' $t.Amber
        & $addRow 'admin / yukselt'  'Yonetici (Admin) terminal/komut baslatir' $t.Amber
        & $addRow 'uptime'           'Sistem, oturum ve terminal acik kalma suresi' $t.Amber
    }

    if ($showAg) {
        [void]$sb.AppendLine("`n  $($t.Cyan)$($t.Bold)AG$($t.Reset)")
        & $addRow 'hiz-capraz'             '5+1 motorlu capraz hiz, bufferbloat & senaryo testi (-Quick|-History|-CooldownSec|-Json)' $t.Cyan
        & $addNote '-> HTTP/2 sonda + HTTP/1.1 coklu akis | Tam CIDR/gecit/DNS/DoH/Proxy telemetrisi, P95Ms, SpreadPct & Confidence'
        & $addRow 'speedtest / librespeed' 'Resmi Ookla Speedtest CLI | Acik kaynak LibreSpeed CLI hiz olcumu' $t.Cyan
        & $addRow 'bufferbloat'      'Yuk altinda gecikme ve Bufferbloat notu (A+ - F)' $t.Cyan
        & $addRow 'pingzero'         'CS2, Valorant ve sunucu canli ping/jitter olcumu' $t.Cyan
        & $addRow 'dpi [ac|kapat]'   'Sansur engeli yonetimi (dpi-durum / sansur-tara)' $t.Cyan
        & $addRow 'dnsleak / myip'   'DNS sizinti denetimi | tam IPv4/IPv6 CIDR, gecit, DNS/DoH, yerel proxy & Egress PoP kimligi' $t.Cyan
        & $addRow 'flushdns'         'DNS cozucu onbellegini temizler' $t.Cyan
        & $addRow 'ports / killport' 'Acik portlari listeler veya <port> kapatir' $t.Cyan
    }

    if ($showArac) {
        [void]$sb.AppendLine("`n  $($t.Purple)$($t.Bold)ARACLAR$($t.Reset)")
        & $addRow 'arsenik-doktor'   'Profil sagligi ve CLI arac envanteri' $t.Purple
        & $addRow 'ai <soru>'        'Failover yapay zeka asistani (pipeline destekli)' $t.Purple
        & $addRow 'ytd / ytmp3'      'YouTube en yuksek kalite MP4 / MP3 indirici' $t.Purple
        & $addRow 'll / la / tree'    'Modern eza dosya listesi ve agac gorunumu (git + ikonlar)' $t.Purple
        & $addRow 'view / mkcd / fz'  'bat dosya goruntuleme | dizin olustur+gir | fd+fzf hizli atlama' $t.Purple
        & $addRow 'ep / reload-profile' 'Profili duzenle (profil-duzenle) | temiz yeniden yukle' $t.Purple
        & $addRow 'kaantrace'        'Profil hata ve olay gunlugunu gosterir' $t.Purple
    }

    if ($showGit) {
        [void]$sb.AppendLine("`n  $($t.Green)$($t.Bold)GIT$($t.Reset)")
        & $addRow 'gs / ga / gcommit' 'git status -sb | git add (-A) | git commit -m' $t.Green
        & $addRow 'gp / gl / gd'      'git push | git log -n 10 | git diff' $t.Green
        & $addRow 'gb / gco / gundo'  'git branch -a | git checkout | soft reset HEAD~1' $t.Green
    }

    [void]$sb.AppendLine(("`n  {0}PS {1} ({2}) | Tum komutlar: yardim hepsi{3}`n" -f $t.Muted, $PSVersionTable.PSVersion, $PSVersionTable.PSEdition, $t.Reset))
    Write-Host $sb.ToString()
}
