# ==============================================================================
#  ARSENIK CLI - NETWORK / SPEEDTEST PROFILES & CLI COMMANDS
# ==============================================================================
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name kept for backward compatibility.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseOutputTypeCorrectly', '', Justification = 'Function returns composite, nullable, or -Json switch-dependent output.')]
param()

function global:Get-ArsenikSpeedProfileCatalog {
    <#
    .SYNOPSIS
        Hazir hiz testi profillerinin (Oyun, Yayin, Toplanti, Hizli, Tam, Bufferbloat) metadatasini ve SLA hedeflerini dondurur.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param()

    return @(
        [pscustomobject]@{
            Name             = 'Oyun'
            Summary          = 'Rekabetci oyun gecikmesi ve yuk altinda bufferbloat profili'
            Engines          = @('Waveform', 'PingZero')
            DefaultCooldownSec = 2
            TargetSla        = 'Ping < 35 ms, P95 < 50 ms, Jitter <= 5 ms, Bufferbloat <= B'
        }
        [pscustomobject]@{
            Name             = 'Yayin'
            Summary          = '4K/8K akis, Netflix OCA throttling ve ham indirme kapasitesi profili'
            Engines          = @('Cloudflare', 'FastCom', 'Ookla')
            DefaultCooldownSec = 4
            TargetSla        = 'Netflix >= %75, Indirme >= 50 Mbps, Yukleme >= 15 Mbps'
        }
        [pscustomobject]@{
            Name             = 'Toplanti'
            Summary          = 'Goruntulu toplanti, VoIP jitter ve yukleme kararlıligi profili'
            Engines          = @('Waveform', 'Cloudflare', 'PingZero')
            DefaultCooldownSec = 2
            TargetSla        = 'Bufferbloat <= B, Jitter <= 10 ms, Yukleme >= 10 Mbps'
        }
        [pscustomobject]@{
            Name             = 'Hizli'
            Summary          = 'Kisa sureli Cloudflare + Waveform + PingZero(5) ozet kontrolu'
            Engines          = @('Cloudflare', 'Waveform', 'PingZero')
            DefaultCooldownSec = 1
            TargetSla        = 'Indirme >= 25 Mbps, Bufferbloat <= C'
        }
        [pscustomobject]@{
            Name             = 'Bufferbloat'
            Summary          = 'Sadece Waveform metodolojisiyle yuk altinda gecikme analizi'
            Engines          = @('Waveform')
            DefaultCooldownSec = 0
            TargetSla        = 'Waveform Notu A+/A/B'
        }
        [pscustomobject]@{
            Name             = 'Tam'
            Summary          = '5 motor + LibreSpeed CLI dahil tam capraz dogrulama testi'
            Engines          = @('Waveform', 'Ookla', 'Cloudflare', 'LibreSpeed', 'FastCom', 'PingZero')
            DefaultCooldownSec = 4
            TargetSla        = 'Konsensus dogrulamasi ve Bufferbloat <= B'
        }
    )
}

function global:Get-ArsenikSpeedProfileVerdict {
    <#
    .SYNOPSIS
        Olcum sonuclarini secilen SpeedProfile SLA hedeflerine gore deterministik olarak degerlendirir (ag cagrisi yapmaz).
    #>
    [CmdletBinding()]
    param(
        [string]$SpeedProfile = 'Default',
        $Waveform = $null,
        $Ookla = $null,
        $Cloudflare = $null,
        $LibreSpeed = $null,
        $FastCom = $null,
        $PingZero = $null,
        $ConsensusDl = $null,
        $ConsensusUl = $null
    )

    $null = $LibreSpeed
    $getP = {
        param($Obj, [string]$Name)
        if ($null -eq $Obj) { return $null }
        $pr = $Obj.PSObject.Properties[$Name]
        if ($null -ne $pr) { return $pr.Value }
        return $null
    }

    $wfGrade = [string](& $getP $Waveform 'OfficialGrade')
    if ([string]::IsNullOrWhiteSpace($wfGrade) -or $wfGrade -eq 'Olculemedi') { $wfGrade = [string](& $getP $Waveform 'Grade') }
    $gradeRank = switch ($wfGrade) { 'A+' { 5 } 'A' { 4 } 'B' { 3 } 'C' { 2 } 'D' { 1 } 'F' { 0 } default { -1 } }

    $pingStatus = [string](& $getP $PingZero 'Status')
    $pingOk = ($pingStatus -eq 'Success')
    $pingVal = if ($pingOk) { & $getP $PingZero 'BestAvgMs' } else { $null }
    $p95Val  = if ($pingOk) { & $getP $PingZero 'BestP95Ms' } else { $null }
    $jitVal  = if ($pingOk) { & $getP $PingZero 'JitterMs' } else { $null }
    if ($null -eq $jitVal) { $jitVal = & $getP $Cloudflare 'JitterMs' }
    if ($null -eq $jitVal) { $jitVal = & $getP $Ookla 'JitterMs' }
    $fastPct = & $getP $FastCom 'ThrottlePct'
    $dlVal   = if ($null -ne $ConsensusDl) { [double]$ConsensusDl } elseif ($null -ne (& $getP $Ookla 'DownloadMbps')) { [double](& $getP $Ookla 'DownloadMbps') } elseif ($null -ne (& $getP $Cloudflare 'DownloadMbps')) { [double](& $getP $Cloudflare 'DownloadMbps') } else { $null }
    $ulVal   = if ($null -ne $ConsensusUl) { [double]$ConsensusUl } elseif ($null -ne (& $getP $Ookla 'UploadMbps')) { [double](& $getP $Ookla 'UploadMbps') } elseif ($null -ne (& $getP $Cloudflare 'UploadMbps')) { [double](& $getP $Cloudflare 'UploadMbps') } else { $null }

    $checks = [System.Collections.Generic.List[object]]::new()
    switch ($SpeedProfile) {
        'Oyun' {
            if ($null -ne $pingVal) { $checks.Add([pscustomobject]@{ Metric = 'Oyun Ping'; Actual = ("{0} ms" -f $pingVal); Target = '< 35 ms'; Passed = ([double]$pingVal -lt 35.0) }) }
            if ($null -ne $p95Val)  { $checks.Add([pscustomobject]@{ Metric = 'P95 Gecikme'; Actual = ("{0} ms" -f $p95Val); Target = '< 50 ms'; Passed = ([double]$p95Val -lt 50.0) }) }
            if ($null -ne $jitVal)  { $checks.Add([pscustomobject]@{ Metric = 'Jitter'; Actual = ("{0} ms" -f $jitVal); Target = '<= 5 ms'; Passed = ([double]$jitVal -le 5.0) }) }
            if ($gradeRank -ge 0)   { $checks.Add([pscustomobject]@{ Metric = 'Bufferbloat'; Actual = $wfGrade; Target = 'A+/A/B'; Passed = ($gradeRank -ge 3) }) }
        }
        'Yayin' {
            if ($null -ne $fastPct) { $checks.Add([pscustomobject]@{ Metric = 'Netflix Orani'; Actual = ("%{0}" -f $fastPct); Target = '>= %75'; Passed = ([double]$fastPct -ge 75.0) }) }
            if ($null -ne $dlVal)   { $checks.Add([pscustomobject]@{ Metric = 'Indirme Hizi'; Actual = ("{0} Mbps" -f $dlVal); Target = '>= 50 Mbps'; Passed = ([double]$dlVal -ge 50.0) }) }
            if ($null -ne $ulVal)   { $checks.Add([pscustomobject]@{ Metric = 'Yukleme Hizi'; Actual = ("{0} Mbps" -f $ulVal); Target = '>= 15 Mbps'; Passed = ([double]$ulVal -ge 15.0) }) }
        }
        'Toplanti' {
            if ($gradeRank -ge 0)   { $checks.Add([pscustomobject]@{ Metric = 'Bufferbloat'; Actual = $wfGrade; Target = 'A+/A/B'; Passed = ($gradeRank -ge 3) }) }
            if ($null -ne $jitVal)  { $checks.Add([pscustomobject]@{ Metric = 'Jitter'; Actual = ("{0} ms" -f $jitVal); Target = '<= 10 ms'; Passed = ([double]$jitVal -le 10.0) }) }
            if ($null -ne $ulVal)   { $checks.Add([pscustomobject]@{ Metric = 'Yukleme Hizi'; Actual = ("{0} Mbps" -f $ulVal); Target = '>= 10 Mbps'; Passed = ([double]$ulVal -ge 10.0) }) }
        }
        'Tam' {
            if ($null -ne $dlVal)   { $checks.Add([pscustomobject]@{ Metric = 'Indirme Hizi'; Actual = ("{0} Mbps" -f $dlVal); Target = '>= 25 Mbps'; Passed = ([double]$dlVal -ge 25.0) }) }
            if ($gradeRank -ge 0)   { $checks.Add([pscustomobject]@{ Metric = 'Bufferbloat'; Actual = $wfGrade; Target = 'A+/A/B'; Passed = ($gradeRank -ge 3) }) }
        }
        'Bufferbloat' {
            if ($gradeRank -ge 0)   { $checks.Add([pscustomobject]@{ Metric = 'Bufferbloat'; Actual = $wfGrade; Target = 'A+/A/B'; Passed = ($gradeRank -ge 3) }) }
        }
        default {
            if ($null -ne $dlVal)   { $checks.Add([pscustomobject]@{ Metric = 'Indirme Hizi'; Actual = ("{0} Mbps" -f $dlVal); Target = '>= 25 Mbps'; Passed = ([double]$dlVal -ge 25.0) }) }
            if ($gradeRank -ge 0)   { $checks.Add([pscustomobject]@{ Metric = 'Bufferbloat'; Actual = $wfGrade; Target = 'A+/A/B/C'; Passed = ($gradeRank -ge 2) }) }
        }
    }

    $total = $checks.Count
    $passed = @($checks | Where-Object { $_.Passed }).Count
    $score = if ($total -gt 0) { [int][math]::Round(($passed / [double]$total) * 100.0) } else { 0 }
    $status = if ($total -eq 0) {
        'INFO'
    } elseif ($passed -eq $total) {
        'PASS'
    } elseif ($passed -eq 0 -or ($gradeRank -eq 0) -or ($null -ne $pingVal -and [double]$pingVal -ge 85.0)) {
        'FAIL'
    } else {
        'WARN'
    }

    $rec = if ($status -eq 'PASS') {
        'Hat secilen profil icin hedef SLA degerlerini karsiliyor.'
    } elseif ($gradeRank -ge 0 -and $gradeRank -le 1) {
        "Yuk altinda yuksek gecikme ($wfGrade): Router'da SQM/CAKE/QoS etkinlestirin ve kablo baglantisi tercih edin."
    } elseif ($SpeedProfile -eq 'Yayin' -and $null -ne $fastPct -and [double]$fastPct -lt 75.0) {
        "Netflix/CDN peering farki (%$fastPct): Farkli DNS veya VPN/ISP peering kontrolu yapin."
    } elseif ($status -eq 'INFO') {
        'Yeterli olcum verisi toplanamadi; baglantiyi kontrol edip testi tekrarlayin.'
    } else {
        'Bazi hedefler sinirda kaldi; Ethernet kablosu ve arka plan indirme kontrolu onerilir.'
    }

    return [pscustomobject]@{
        Profile        = $SpeedProfile
        Status         = $status
        Score          = $score
        PassedCount    = $passed
        TotalChecks    = $total
        Checks         = @($checks.ToArray())
        Recommendation = $rec
    }
}

function global:hiz-capraz {
    <#
    .SYNOPSIS
        5 motorlu senkronize capraz dogrulama ag ve hiz testi (Arsenik Engine v3).
    .DESCRIPTION
        Waveform Bufferbloat, Ookla Speedtest, Cloudflare Edge (+ otomatik LibreSpeed 429 yedegi),
        Fast.com (8-akimli CDN) ve PingZero (ICMP + TCP 443 fallback) motorlarini calistirir;
        sonuclari gorsel hiz cubuklari, fiziksel hat verimliligi, 4 senaryo uygunluk skoru ve
        gecmis trendleriyle sunar.
    #>
    [CmdletBinding()]
    param(
        [switch]$CrossValidate,
        [switch]$OoklaOnly,
        [switch]$CloudflareOnly,
        [switch]$LibreSpeedOnly,
        [switch]$IncludeLibreSpeed,
        [switch]$FastOnly,
        [Alias('Latency')]
        [switch]$PingOnly,
        [Alias('BufferbloatOnly', 'Waveform')]
        [switch]$WaveformOnly,
        [Alias('Hizli')]
        [switch]$Quick,
        [ValidateSet('Default', 'Oyun', 'Yayin', 'Toplanti', 'Hizli', 'Tam', 'Bufferbloat')]
        [Alias('Profil')]
        [string]$SpeedProfile = 'Default',
        [Alias('Gecmis')]
        [switch]$History,
        [ValidateRange(1, 100)]
        [int]$HistoryCount = 10,
        [Alias('Sogutma')]
        [ValidateRange(0, 30)]
        [int]$CooldownSec = 4,
        [switch]$CompareLast,
        [string]$ExportPath,
        [ValidateSet('Auto', 'Json', 'Markdown', 'Csv')]
        [string]$ExportFormat = 'Auto',
        [switch]$Web,
        [switch]$Json
    )

    if ($Web) {
        Write-Host "  * Waveform Bufferbloat resmi web araci aciliyor..." -ForegroundColor Cyan
        Start-Process 'https://www.waveform.com/tools/bufferbloat'
        return
    }

    if ($History) {
        if ($CompareLast) {
            $histRes = Show-ArsenikSpeedHistory -Last ([math]::Max(2, $HistoryCount)) -CsvExportPath $(if ($ExportFormat -eq 'Csv' -or ($ExportPath -and $ExportPath.ToLowerInvariant().EndsWith('.csv'))) { $ExportPath } else { '' }) -ProfileFilter $SpeedProfile -Json
            $histObj = if ($histRes -is [string]) { $histRes | ConvertFrom-Json } else { $histRes }
            $histEntries = @()
            if ($null -ne $histObj -and $null -ne $histObj.PSObject.Properties['Records'] -and $null -ne $histObj.Records) {
                $histEntries = @($histObj.Records)
            } elseif ($null -ne $histObj -and $null -ne $histObj.PSObject.Properties['Entries'] -and $null -ne $histObj.Entries) {
                $histEntries = @($histObj.Entries)
            }
            $cmpObj = if ($histEntries.Count -ge 2) {
                $latest = $histEntries[$histEntries.Count - 1]
                $prior = @($histEntries[0..($histEntries.Count - 2)])
                $modeVal = if ($SpeedProfile -ne 'Default') { $SpeedProfile } elseif ($null -ne $latest.PSObject.Properties['Mode'] -and $latest.Mode) { [string]$latest.Mode } else { 'Full' }
                Get-ArsenikSpeedComparison -Current $latest -PreviousEntries $prior -Mode $modeVal
            } else {
                Get-ArsenikSpeedComparison -Current $(if ($histEntries.Count -eq 1) { $histEntries[0] } else { $null }) -PreviousEntries @() -Mode $SpeedProfile
            }
            $histOut = [pscustomobject]@{
                SpeedProfile   = $SpeedProfile
                History        = $histObj
                LastComparison = $cmpObj
            }
            if (-not [string]::IsNullOrWhiteSpace($ExportPath) -and -not ($ExportFormat -eq 'Csv' -or $ExportPath.ToLowerInvariant().EndsWith('.csv'))) {
                try {
                    $null = Export-ArsenikSpeedReport -Report $histOut -Path $ExportPath -Format $ExportFormat
                } catch {
                    Write-Warning "Rapor disa aktarilamadi ($ExportPath): $($_.Exception.Message)"
                }
            }
            if ($Json) { return ($histOut | ConvertTo-Json -Depth 8) }
            $useHistUi = [bool](Get-Command -Name 'Write-ArsenikSection' -CommandType Function -ErrorAction SilentlyContinue)
            if ($useHistUi) {
                Write-ArsenikSection -Title 'ONCEKI KOSU KARSILASTIRMASI (-CompareLast)' -Accent 'Cyan'
                Write-ArsenikKV -Key 'Egim' -Value $cmpObj.TrendDirection -ValueColor $(if ($cmpObj.TrendDirection -eq 'Improved') { 'Green' } elseif ($cmpObj.TrendDirection -eq 'Degraded') { 'Red' } else { 'Amber' })
                Write-ArsenikKV -Key 'Ozet' -Value $cmpObj.Summary -ValueColor 'Text'
                Write-ArsenikSectionEnd
                Write-Host ''
            } else {
                Write-Host ("  [CompareLast] {0}: {1}" -f $cmpObj.TrendDirection, $cmpObj.Summary) -ForegroundColor Cyan
            }
            return
        }
        return (Show-ArsenikSpeedHistory -Last $HistoryCount -CsvExportPath $ExportPath -ProfileFilter $SpeedProfile -Json:$Json)
    }

    $profWaveform = $false
    $profOokla = $false
    $profCf = $false
    $profFast = $false
    $profPing = $false
    switch ($SpeedProfile) {
        'Oyun' {
            $profWaveform = $true; $profPing = $true
            if (-not $PSBoundParameters.ContainsKey('CooldownSec')) { $CooldownSec = 2 }
        }
        'Yayin' {
            $profCf = $true; $profFast = $true; $profOokla = $true
        }
        'Toplanti' {
            $profWaveform = $true; $profCf = $true; $profPing = $true
            if (-not $PSBoundParameters.ContainsKey('CooldownSec')) { $CooldownSec = 2 }
        }
        'Hizli' {
            $Quick = $true
            if (-not $PSBoundParameters.ContainsKey('CooldownSec')) { $CooldownSec = 1 }
        }
        'Bufferbloat' {
            $WaveformOnly = $true
        }
        'Tam' {
            $CrossValidate = $true; $IncludeLibreSpeed = $true
        }
    }

    $hasProfFlags  = $profWaveform -or $profOokla -or $profCf -or $profFast -or $profPing
    $runSpecific   = $OoklaOnly -or $CloudflareOnly -or $LibreSpeedOnly -or $FastOnly -or $PingOnly -or $WaveformOnly -or $Quick -or $hasProfFlags
    $runAll        = ((-not $runSpecific) -or $CrossValidate) -and (-not $Quick)
    $runOokla      = $runAll -or $OoklaOnly -or $profOokla
    $runCloudflare = $runAll -or $CloudflareOnly -or $Quick -or $profCf
    $runLibre      = $LibreSpeedOnly -or $IncludeLibreSpeed
    $runFast       = $runAll -or $FastOnly -or $profFast
    $runPing       = $runAll -or $PingOnly -or $Quick -or $profPing
    $runWaveform   = $runAll -or $WaveformOnly -or $profWaveform

    $t = $global:ArsenikTheme
    Write-ArsenikBanner -Title 'CAPRAZ DOGRULAMA HIZ TESTI | 5 MOTORLU AG & BUFFERBLOAT ANALIZI' -Subtitle '1. Waveform (Bufferbloat) | 2. Ookla | 3. Cloudflare/LibreSpeed | 4. Fast.com | 5. PingZero' -Accent 'Cyan' -Width 82

    $ooklaResult    = $null
    $cfResult       = $null
    $libreResult    = $null
    $fastResult     = $null
    $pingResult     = $null
    $waveformResult = $null
    $netCtx         = $null

    $activeEngineCount = @($runWaveform, $runOokla, $runCloudflare, $runLibre, $runFast, $runPing | Where-Object { $_ }).Count
    $useCooldown = ($CooldownSec -gt 0) -and ($activeEngineCount -gt 1)

    try { Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue } catch { $null = $_ }
    $httpClient = New-ArsenikHttpClient -TimeoutSec 60 -PreferHttp2:$false
    if ($httpClient) {
        $httpClient.DefaultRequestHeaders.Add('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36')
        $httpClient.DefaultRequestHeaders.Add('Referer', 'https://speed.cloudflare.com/')
    }

    try {
        # 0. AG KIMLIGI, LOKASYON & DNS
        $netCtx = Get-ArsenikNetworkContext
        if ($netCtx) {
            Write-ArsenikSection -Title 'AG KIMLIGI & DNS' -Accent 'Blue'
            $sepDot = [char]0x00B7
            $locStr = @($netCtx.City, $netCtx.Region, $netCtx.Country | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_ -ne '--' }) -join ', '
            if ([string]::IsNullOrWhiteSpace($locStr)) { $locStr = '--' }
            $wanStr = if (-not [string]::IsNullOrWhiteSpace($netCtx.ExternalIpv6)) { "{0} | IPv6: {1}" -f $netCtx.ExternalIp, $netCtx.ExternalIpv6 } else { $netCtx.ExternalIp }
            $ispStr = if ($netCtx.ASN) { "{0} $sepDot {1}" -f $netCtx.ASN, $netCtx.ISP } else { $netCtx.ISP }
            $nicStr = "{0} [{1}] $sepDot {2}" -f $netCtx.AdapterName, $netCtx.Medium, $netCtx.LinkSpeed
            $localDisp = if (-not [string]::IsNullOrWhiteSpace($netCtx.LocalIpCidr) -and $netCtx.LocalIpCidr -ne '--') { $netCtx.LocalIpCidr } else { $netCtx.LocalIp }
            $localGwStr = "{0} -> {1}" -f $localDisp, $netCtx.Gateway
            $sysDnsStr = if (-not [string]::IsNullOrWhiteSpace($netCtx.LocalDnsProxy)) { "{0} [{1}]" -f $netCtx.SystemDns, $netCtx.LocalDnsProxy } else { $netCtx.SystemDns }
            $allSysDnsJoined = if ($netCtx.AllSystemDns -and @($netCtx.AllSystemDns).Count -gt 0) { @($netCtx.AllSystemDns) -join ', ' } else { '' }
            $egMetaParts = @($netCtx.EgressDnsPtr, $netCtx.DnsProvider, $netCtx.DnsProtocol, $netCtx.DnsServerPoP | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $dnsOutStr = if ($egMetaParts.Count -gt 0) { "{0} ({1})" -f $netCtx.EgressDns, ($egMetaParts -join " $sepDot ") } else { $netCtx.EgressDns }
            $edgeStr = if ($netCtx.ColoIata) { "{0} ({1}, {2})" -f $netCtx.ColoIata, $netCtx.ColoCity, $netCtx.ColoCountry } else { '--' }
            $protoStr = if (-not [string]::IsNullOrWhiteSpace($netCtx.HttpProtocol)) { $netCtx.HttpProtocol } else { '--' }
            $mtuStr   = if ($null -ne $netCtx.MtuBytes) { "$($netCtx.MtuBytes) B" } else { '--' }
            $ipv6Str  = if ($netCtx.IPv6Enabled -and $netCtx.IPv6Address) { "Aktif ($($netCtx.IPv6Address))" } else { 'Yok (IPv4)' }

            Write-ArsenikKV -Key 'Dis IP (WAN)'     -Value $wanStr     -ValueColor 'Cyan'
            Write-ArsenikKV -Key 'Lokasyon'         -Value $locStr     -ValueColor 'Text'
            Write-ArsenikKV -Key 'ISS / ASN'        -Value $ispStr     -ValueColor 'Text'
            Write-ArsenikKV -Key 'Bagdastirici'     -Value $nicStr     -ValueColor 'Muted'
            Write-ArsenikKV -Key 'Yerel IP / Gecit' -Value $localGwStr -ValueColor 'Cyan'
            $otherLocalIps = @($netCtx.AllLocalIps | Where-Object { $_ -and (-not $_.StartsWith("$localDisp ", [StringComparison]::OrdinalIgnoreCase)) -and ($_ -ne $localDisp) })
            if ($otherLocalIps.Count -gt 0) {
                Write-ArsenikKV -Key 'Diger Yerel IP' -Value $otherLocalIps[0] -ValueColor 'Muted'
                for ($li = 1; $li -lt $otherLocalIps.Count; $li++) {
                    Write-ArsenikKV -Key ' ' -Value $otherLocalIps[$li] -ValueColor 'Muted'
                }
            }
            if ($netCtx.AllGateways -and @($netCtx.AllGateways).Count -gt 1) {
                Write-ArsenikKV -Key 'Tum Gecitler' -Value (@($netCtx.AllGateways) -join ', ') -ValueColor 'Muted'
            }
            Write-ArsenikKV -Key 'Sistem DNS'       -Value $sysDnsStr  -ValueColor 'Amber'
            if ($allSysDnsJoined -and $allSysDnsJoined -ne $netCtx.SystemDns) {
                Write-ArsenikKV -Key 'Tum Sistem DNS' -Value $allSysDnsJoined -ValueColor 'Amber'
            }
            if ($netCtx.DohServers -and @($netCtx.DohServers).Count -gt 0) {
                $dohArr = @($netCtx.DohServers)
                Write-ArsenikKV -Key 'DoH Sunuculari' -Value $dohArr[0] -ValueColor 'Cyan'
                for ($di = 1; $di -lt $dohArr.Count; $di++) {
                    Write-ArsenikKV -Key ' ' -Value $dohArr[$di] -ValueColor 'Cyan'
                }
            }
            Write-ArsenikKV -Key 'Cikis DNS'        -Value $dnsOutStr  -ValueColor 'Green'
            Write-ArsenikKV -Key 'Cloudflare Edge'  -Value $edgeStr    -ValueColor 'Purple'
            Write-ArsenikKV -Key 'Protokol / MTU'   -Value ("{0} $sepDot MTU {1} $sepDot IPv6: {2}" -f $protoStr, $mtuStr, $ipv6Str) -ValueColor 'Text'
            Write-ArsenikSectionEnd
        }

        $needCooldown = $false

        # 1. WAVEFORM BUFFERBLOAT
        $cfSpeed = $null
        if ($runWaveform) {
            Write-ArsenikSection -Title '[1/5] WAVEFORM BUFFERBLOAT (Yuk Altinda Gecikme Sondalari)' -Accent 'Cyan'
            $wfTargetStr = if ($netCtx -and $netCtx.ColoIata) { "speed.cloudflare.com [$($netCtx.ColoIata) - $($netCtx.ColoCity)]" } else { 'speed.cloudflare.com' }
            Write-ArsenikKV -Key 'Test Sunucusu' -Value $wfTargetStr -ValueColor 'Muted'
            try {
                $cfSpeed = Invoke-KaanProfileCloudflareSpeed -LoadedLatency
            } catch {
                Write-Host "  [!] Bufferbloat olcumu basarisiz: $($_.Exception.Message)" -ForegroundColor Yellow
            }
            if ($cfSpeed -and (-not $cfSpeed.RateLimited -or ($null -ne $cfSpeed.Grade -and $cfSpeed.Grade -ne 'Olculemedi'))) {
                $waveformResult = ConvertTo-KaanProfileWaveformResult -Speed $cfSpeed
                Write-KaanProfileBufferbloatReport -Result $waveformResult
            } elseif ($cfSpeed -and $cfSpeed.RateLimited) {
                Write-Host "  [*] Cloudflare 429 nedeniyle Waveform IQM verisi [2/5] Ookla motorundan tamamlanacak..." -ForegroundColor Cyan
            }
            Write-ArsenikSectionEnd
            $needCooldown = $true
        }

        # 2. OOKLA SPEEDTEST
        if ($runOokla -or ($runWaveform -and (-not $waveformResult -or $waveformResult.Grade -eq 'Olculemedi'))) {
            if ($useCooldown -and $needCooldown) {
                Invoke-ArsenikCooldown -Seconds $CooldownSec -Reason 'Waveform -> Ookla kuyruk & TCP sogutmasi'
            }
            Write-ArsenikSection -Title '[2/5] OOKLA SPEEDTEST (Yerel ISS Kapasitesi & Ham Hiz)' -Accent 'Green'
            $ooklaResult = Invoke-ArsenikOoklaEngine -HttpClient $httpClient
            $ooklaOk = ($ooklaResult -and $ooklaResult.Status -eq 'Success')
            if ($ooklaOk) {
                Write-ArsenikKV -Key 'Test Sunucusu' -Value $ooklaResult.Server -ValueColor 'Green'
                Write-ArsenikKV -Key 'ISS'           -Value $ooklaResult.ISP    -ValueColor 'Text'
                Write-ArsenikKV -Key 'Gecikme'       -Value ("{0} ms (Jitter: +-{1} ms | Kayip: %{2})" -f $ooklaResult.PingMs, $ooklaResult.JitterMs, $ooklaResult.PacketLoss) -ValueColor 'Green'
                Write-ArsenikKV -Key 'Indirme'       -Value ("{0} Mbps  [{1} MB/s]" -f $ooklaResult.DownloadMbps, [math]::Round($ooklaResult.DownloadMbps / 8, 2)) -ValueColor 'Cyan'
                if ($ooklaResult.UploadMbps -gt 0) {
                    Write-ArsenikKV -Key 'Yukleme'   -Value ("{0} Mbps  [{1} MB/s]" -f $ooklaResult.UploadMbps, [math]::Round($ooklaResult.UploadMbps / 8, 2)) -ValueColor 'Purple'
                }
                if ($ooklaResult.ResultUrl) {
                    Write-ArsenikKV -Key 'Rapor URL' -Value $ooklaResult.ResultUrl -ValueColor 'Muted'
                }
            } else {
                Write-Host "  [*] Ookla CLI/HTTP baglantisi aktif degil; Cloudflare & Fast.com motorlarina devrediliyor..." -ForegroundColor Cyan
            }
            Write-ArsenikSectionEnd

            # Cross-fill Waveform Bufferbloat from Ookla IQM if Cloudflare hit HTTP 429
            if ($ooklaOk -and $runWaveform -and (-not $waveformResult -or $waveformResult.Grade -eq 'Olculemedi') -and $ooklaResult.Grade) {
                $wfSynth = [pscustomobject]@{
                    PingMs               = $ooklaResult.PingMs
                    UnloadedPingMs       = $ooklaResult.PingMs
                    JitterMs             = $ooklaResult.JitterMs
                    DownloadMbps         = $ooklaResult.DownloadMbps
                    UploadMbps           = $ooklaResult.UploadMbps
                    LoadedDownloadPingMs = $ooklaResult.LoadedDownloadPingMs
                    LoadedUploadPingMs   = $ooklaResult.LoadedUploadPingMs
                    DownloadDeltaMs      = $ooklaResult.DeltaDown
                    UploadDeltaMs        = $ooklaResult.DeltaUp
                    Grade                = $ooklaResult.Grade
                }
                $waveformResult = ConvertTo-KaanProfileWaveformResult -Speed $wfSynth
                Write-ArsenikSection -Title 'WAVEFORM BUFFERBLOAT (Ookla IQM Capraz Yedek)' -Accent 'Cyan'
                Write-KaanProfileBufferbloatReport -Result $waveformResult
                Write-ArsenikSectionEnd
            }
            $needCooldown = $true
        }

        # 3. CLOUDFLARE SPEEDTEST (+ Otomatik LibreSpeed Yedek Motoru)
        if ($runCloudflare) {
            if ($useCooldown -and $needCooldown -and (-not $cfSpeed)) {
                Invoke-ArsenikCooldown -Seconds $CooldownSec -Reason 'Cloudflare Edge oncesi sogutma'
            }
            Write-ArsenikSection -Title '[3/5] CLOUDFLARE EDGE (speed.cloudflare.com)' -Accent 'Blue'
            if (-not $cfSpeed) {
                try {
                    if ($Quick -and -not $runAll) {
                        $cfSpeed = Invoke-KaanProfileCloudflareSpeed -LoadedLatency -LoadSeconds 3 -MaxBytes 25000000
                    } else {
                        $cfSpeed = Invoke-KaanProfileCloudflareSpeed -LoadedLatency:$runWaveform
                    }
                } catch {
                    Write-Host "  [!] Cloudflare olcumu basarisiz: $($_.Exception.Message)" -ForegroundColor Yellow
                }
            }
            if ($cfSpeed) {
                $cfResult = [pscustomobject]@{
                    Status                = if ($null -ne $cfSpeed.DownloadMbps -or $null -ne $cfSpeed.PingMs) { 'Success' } else { 'Failed' }
                    Engine                = $cfSpeed.Engine
                    Colo                  = $cfSpeed.Colo
                    PingMs                = $cfSpeed.PingMs
                    JitterMs              = $cfSpeed.JitterMs
                    PingSamples           = $cfSpeed.PingSamples
                    DownloadMbps          = $cfSpeed.DownloadMbps
                    UploadMbps            = $cfSpeed.UploadMbps
                    RateLimited           = $cfSpeed.RateLimited
                    OfficialWaveformGrade = if ($null -ne $cfSpeed.PSObject.Properties['OfficialWaveformGrade']) { $cfSpeed.OfficialWaveformGrade } else { $null }
                }
                if ($Quick -and -not $runAll -and (-not $waveformResult) -and ($null -ne $cfSpeed.Grade -and $cfSpeed.Grade -ne 'Olculemedi')) {
                    $waveformResult = ConvertTo-KaanProfileWaveformResult -Speed $cfSpeed
                }
                $mbpsText = { param($v) if ($null -eq $v) { 'olculemedi' } else { "{0} Mbps  [{1} MB/s]" -f $v, [math]::Round($v / 8, 2) } }
                $sepDot = [char]0x00B7
                $cfSrvLabel = if ($netCtx -and $netCtx.ColoIata) { "speed.cloudflare.com [$($netCtx.ColoIata) $sepDot $($netCtx.ColoCity), $($netCtx.ColoCountry)]" } elseif ($cfResult.Colo) { "speed.cloudflare.com [$($cfResult.Colo)]" } else { 'speed.cloudflare.com' }
                Write-ArsenikKV -Key 'Test Sunucusu' -Value $cfSrvLabel -ValueColor 'Muted'
                Write-ArsenikKV -Key 'Edge Ping'     -Value ("{0} ms (Jitter: +-{1} ms | {2} ornek)" -f $cfResult.PingMs, $cfResult.JitterMs, $cfResult.PingSamples) -ValueColor 'Green'
                Write-ArsenikKV -Key 'Indirme'       -Value (& $mbpsText $cfResult.DownloadMbps) -ValueColor 'Cyan'
                Write-ArsenikKV -Key 'Yukleme'       -Value (& $mbpsText $cfResult.UploadMbps)   -ValueColor 'Purple'
                if ($cfSpeed.RateLimited) {
                    Write-Host "  [!] Cloudflare istek sinirina takildi (HTTP 429); LibreSpeed acik kaynak yedegi kontrol ediliyor..." -ForegroundColor Yellow
                }
            }
            Write-ArsenikSectionEnd
            $needCooldown = $true
        }

        if ($runLibre -or (($runAll -or $CloudflareOnly) -and ((-not $cfResult) -or $cfResult.RateLimited -or ($null -eq $cfResult.DownloadMbps)))) {
            if ($useCooldown -and $needCooldown) {
                Invoke-ArsenikCooldown -Seconds ([math]::Min($CooldownSec, 2)) -Reason 'LibreSpeed yedek olcum sogutmasi'
            }
            $libreTitle = if ($runLibre) { '[3B] LIBRESPEED CLI (Acik Kaynak Motor)' } else { '[3B] LIBRESPEED CLI (Otomatik 429 Yedek Motoru)' }
            Write-ArsenikSection -Title $libreTitle -Accent 'Cyan'
            $libreResult = Invoke-ArsenikLibreSpeedEngine
            if ($libreResult -and $libreResult.Status -eq 'Success') {
                Write-ArsenikKV -Key 'Test Sunucusu' -Value $libreResult.Server -ValueColor 'Green'
                Write-ArsenikKV -Key 'Gecikme'       -Value ("{0} ms (Jitter: +-{1} ms)" -f $libreResult.PingMs, $libreResult.JitterMs) -ValueColor 'Green'
                Write-ArsenikKV -Key 'Indirme'       -Value ("{0} Mbps  [{1} MB/s]" -f $libreResult.DownloadMbps, [math]::Round($libreResult.DownloadMbps / 8, 2)) -ValueColor 'Cyan'
                if ($libreResult.UploadMbps -gt 0) {
                    Write-ArsenikKV -Key 'Yukleme'   -Value ("{0} Mbps  [{1} MB/s]" -f $libreResult.UploadMbps, [math]::Round($libreResult.UploadMbps / 8, 2)) -ValueColor 'Purple'
                }
            } else {
                Write-Host "  [*] LibreSpeed CLI yanit vermedi." -ForegroundColor DarkGray
            }
            Write-ArsenikSectionEnd
            $needCooldown = $true
        }

        # 4. FAST.COM (Netflix Open Connect CDN - 6-Stream + Warm-up)
        if ($runFast -and $httpClient) {
            if ($useCooldown -and $needCooldown) {
                Invoke-ArsenikCooldown -Seconds $CooldownSec -Reason 'Fast.com CDN oncesi hat sogutmasi'
            }
            Write-ArsenikSection -Title '[4/5] FAST.COM (Netflix Open Connect CDN - Throttling Tespiti)' -Accent 'Purple'
            try {
                $baseDl = if ($ooklaResult -and $ooklaResult.DownloadMbps -gt 0) {
                    $ooklaResult.DownloadMbps
                } elseif ($cfResult -and $cfResult.DownloadMbps -gt 0) {
                    $cfResult.DownloadMbps
                } else { 0.0 }
                $fastResult = Invoke-ArsenikFastEngine -HttpClient $httpClient -BaselineDownloadMbps $baseDl
                Write-ArsenikKV -Key 'Test Sunucusu' -Value $fastResult.Server -ValueColor 'Green'
                $fastDlText = if ($fastResult.DownloadMbps) { "{0} Mbps  [{1} MB/s]" -f $fastResult.DownloadMbps, [math]::Round($fastResult.DownloadMbps / 8, 2) } else { 'olculemedi' }
                Write-ArsenikKV -Key 'Akis Hizi'     -Value $fastDlText -ValueColor $(if ($fastResult.DownloadMbps) { 'Cyan' } else { 'Amber' })
                $tColor = if ($null -eq $fastResult.ThrottlePct) { 'Muted' } elseif ($fastResult.ThrottlePct -ge 75) { 'Green' } elseif ($fastResult.ThrottlePct -ge 50) { 'Amber' } else { 'Red' }
                Write-ArsenikKV -Key 'Throttling'    -Value $fastResult.ThrottlingGrade -ValueColor $tColor
            } catch {
                Write-Host "  [!] Fast.com testi hatasi: $($_.Exception.Message)" -ForegroundColor Yellow
            }
            Write-ArsenikSectionEnd
            $needCooldown = $true
        }

        # 5. PINGZERO
        if ($runPing) {
            if ($useCooldown -and $needCooldown) {
                Invoke-ArsenikCooldown -Seconds $CooldownSec -Reason 'PingZero oncesi hat sogutmasi'
            }
            Write-ArsenikSection -Title '[5/5] PINGZERO (Paralel Gecikme, Jitter & Kayip Motoru)' -Accent 'Amber'
            $pzCount = if ($Quick -and -not $runAll) { 5 } else { 10 }
            $pingResult = Invoke-ArsenikPingZeroEngine -Count $pzCount -Quiet:($Quick -and -not $runAll)
            if ($pingResult.Status -eq 'Success') {
                $pzP95Str = if ($null -ne $pingResult.BestP95Ms) { (", P95 {0} ms" -f $pingResult.BestP95Ms) } else { '' }
                Write-ArsenikKV -Key 'En Iyi Sunucu' -Value ("{0} - ort. {1} ms{2}, jitter +-{3} ms" -f $pingResult.BestHub, $pingResult.BestAvgMs, $pzP95Str, $pingResult.JitterMs) -ValueColor 'Green'
                if (-not ($Quick -and -not $runAll)) {
                    Write-ArsenikKV -Key 'E-Spor Durumu' -Value $pingResult.GamingGrade -ValueColor 'Cyan'
                }
            } else {
                Write-Host "  Uzak hedeflerin hicbiri yanitlamadi (guvenlik duvari ya da baglanti yok)." -ForegroundColor Yellow
            }
            Write-ArsenikSectionEnd
        }
    } finally {
        if ($httpClient) { $httpClient.Dispose() }
    }

    # --------------------------------------------------------------------------
    # 5'LI BUYUK CAPRAZ DOGRULAMA HUD TABLOSU
    # --------------------------------------------------------------------------
    $scaleCap = 1000.0
    $capVals = @(
        if ($ooklaResult) { $ooklaResult.DownloadMbps }
        if ($cfResult) { $cfResult.DownloadMbps }
        if ($libreResult) { $libreResult.DownloadMbps }
        if ($fastResult) { $fastResult.DownloadMbps }
    )
    foreach ($val in $capVals) {
        if ($null -ne $val -and [double]$val -gt $scaleCap) { $scaleCap = [double]$val }
    }

    $validDlList = @($capVals | Where-Object { $null -ne $_ -and [double]$_ -gt 0 } | ForEach-Object { [double]$_ })
    $consensusDl = if ($validDlList.Count -gt 0) { [math]::Round((Get-KaanProfilePercentile -Values $validDlList -Percentile 0.5), 2) } else { $null }
    $ulValsList = @(
        if ($ooklaResult -and $ooklaResult.UploadMbps -gt 0) { [double]$ooklaResult.UploadMbps }
        if ($cfResult -and $cfResult.UploadMbps -gt 0) { [double]$cfResult.UploadMbps }
        if ($libreResult -and $libreResult.UploadMbps -gt 0) { [double]$libreResult.UploadMbps }
    )
    $consensusUl = if ($ulValsList.Count -gt 0) { [math]::Round((Get-KaanProfilePercentile -Values $ulValsList -Percentile 0.5), 2) } else { $null }

    $peerRatio = $null
    if ($ooklaResult -and $ooklaResult.DownloadMbps -and $cfResult -and $cfResult.DownloadMbps) {
        $peerRatio = [math]::Round(([double]$cfResult.DownloadMbps / [double]$ooklaResult.DownloadMbps) * 100.0, 0)
    }
    $bwEnginesOk = @($ooklaResult, $cfResult, $libreResult, $fastResult | Where-Object { $_ -and $_.Status -eq 'Success' -and $_.DownloadMbps -gt 0 }).Count
    $no429 = -not ($cfResult -and $cfResult.RateLimited)
    $noLoss = (-not $ooklaResult) -or ($ooklaResult.PacketLoss -le 0.5)
    $agreeOk = ($null -eq $peerRatio) -or ($peerRatio -ge 75 -and $peerRatio -le 130)
    $confLabel = if ($bwEnginesOk -ge 2 -and ($no429 -or $libreResult) -and $noLoss -and $agreeOk) { 'DOGRULANDI' } elseif ($bwEnginesOk -ge 1) { 'ORTA' } else { 'TEKRAR OLCUN' }

    $spreadPct = $null
    if ($validDlList.Count -ge 2 -and $null -ne $consensusDl -and $consensusDl -gt 0) {
        $dlMinMax = $validDlList | Measure-Object -Minimum -Maximum
        $spreadPct = [math]::Round((([double]$dlMinMax.Maximum - [double]$dlMinMax.Minimum) / [double]$consensusDl) * 100.0, 1)
    }

    # History comparison & append (Full, Quick, and all named SpeedProfile runs)
    $prevComparisonText = $null
    $lastComparisonObj = $null
    if ($runAll -or $Quick -or $SpeedProfile -ne 'Default') {
        $getHistProp = {
            param($Obj, [string]$Name)
            if ($null -eq $Obj) { return $null }
            $p = $Obj.PSObject.Properties[$Name]
            if ($null -ne $p) { return $p.Value }
            return $null
        }
        $currMode = if ($SpeedProfile -ne 'Default') { $SpeedProfile } elseif ($Quick -and -not $runAll) { 'Quick' } else { 'Full' }
        $currDl   = if ($ooklaResult -and $ooklaResult.DownloadMbps) { [double]$ooklaResult.DownloadMbps } elseif ($cfResult -and $cfResult.DownloadMbps) { [double]$cfResult.DownloadMbps } elseif ($libreResult -and $libreResult.DownloadMbps) { [double]$libreResult.DownloadMbps } else { $null }
        $currUl   = if ($ooklaResult -and $ooklaResult.UploadMbps) { [double]$ooklaResult.UploadMbps } elseif ($cfResult -and $cfResult.UploadMbps) { [double]$cfResult.UploadMbps } elseif ($libreResult -and $libreResult.UploadMbps) { [double]$libreResult.UploadMbps } else { $null }
        $cf1111 = if ($pingResult -and $pingResult.Targets) { ($pingResult.Targets | Where-Object { $_.Address -eq '1.1.1.1' -and $_.Replies -gt 0 } | Select-Object -First 1) } else { $null }
        $currPing = if ($ooklaResult -and $null -ne $ooklaResult.PingMs) { [double]$ooklaResult.PingMs } elseif ($cfResult -and $null -ne $cfResult.PingMs) { [double]$cfResult.PingMs } elseif ($libreResult -and $null -ne $libreResult.PingMs) { [double]$libreResult.PingMs } elseif ($cf1111) { [double]$cf1111.AvgMs } else { $null }
        $currJit  = if ($cfResult -and $null -ne $cfResult.JitterMs) { [double]$cfResult.JitterMs } elseif ($ooklaResult -and $null -ne $ooklaResult.PSObject.Properties['JitterMs'] -and $null -ne $ooklaResult.JitterMs) { [double]$ooklaResult.JitterMs } else { $null }
        $wfOfficialGrade = & $getHistProp $waveformResult 'OfficialGrade'
        $wfGrade         = & $getHistProp $waveformResult 'Grade'
        $okOfficialGrade = & $getHistProp $ooklaResult 'OfficialWaveformGrade'
        $okGrade         = & $getHistProp $ooklaResult 'Grade'
        $rawGrade = if ($wfOfficialGrade -and $wfOfficialGrade -ne 'Olculemedi') { $wfOfficialGrade } elseif ($okOfficialGrade) { $okOfficialGrade } elseif ($wfGrade -and $wfGrade -ne 'Olculemedi') { $wfGrade } elseif ($okGrade -and $okGrade -ne 'Olculemedi') { $okGrade } else { $null }

        try {
            $histReadFile = Get-ArsenikSpeedHistoryPath -ForRead
            $prevEntries = [System.Collections.Generic.List[PSCustomObject]]::new()
            if (-not [string]::IsNullOrWhiteSpace($histReadFile) -and [System.IO.File]::Exists($histReadFile)) {
                $nonEmptyHistLines = [System.IO.File]::ReadAllLines($histReadFile) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Last 10
                foreach ($hl in $nonEmptyHistLines) {
                    try { $o = $hl | ConvertFrom-Json -ErrorAction Stop; if ($o) { $prevEntries.Add($o) } } catch { $null = $_ }
                }
            }
            $currSnapshot = [pscustomobject]@{
                Mode         = $currMode
                DownloadMbps = $currDl
                UploadMbps   = $currUl
                PingMs       = $currPing
                JitterMs     = $currJit
                Grade        = $rawGrade
            }
            $lastComparisonObj = Get-ArsenikSpeedComparison -Current $currSnapshot -PreviousEntries $prevEntries.ToArray() -Mode $currMode
            if ($lastComparisonObj -and $lastComparisonObj.HasPrevious) {
                $prevComparisonText = $lastComparisonObj.Summary
            }
        } catch { $null = $_ }

        try {
            if ($null -ne $currDl -or $null -ne $currPing) {
                $histWriteFile = Get-ArsenikSpeedHistoryPath
                $histDir = Split-Path -Parent $histWriteFile
                if ($histDir -and -not [System.IO.Directory]::Exists($histDir)) { $null = New-Item -Path $histDir -ItemType Directory -Force }
                $rec = [pscustomobject]@{
                    Timestamp    = (Get-Date).ToString('o')
                    Mode         = $currMode
                    DownloadMbps = $currDl
                    UploadMbps   = $currUl
                    FastMbps     = if ($fastResult -and $fastResult.DownloadMbps) { [double]$fastResult.DownloadMbps } else { $null }
                    PingMs       = $currPing
                    JitterMs     = $currJit
                    DeltaDownMs  = & $getHistProp $waveformResult 'DeltaDown'
                    DeltaUpMs    = & $getHistProp $waveformResult 'DeltaUp'
                    Grade        = $rawGrade
                    Confidence   = if ($Quick -and -not $runAll) { 'QUICK' } else { $confLabel }
                    ISP          = if ($netCtx) { $netCtx.ISP } else { $null }
                } | ConvertTo-Json -Compress
                [System.IO.File]::AppendAllText($histWriteFile, ($rec + [Environment]::NewLine), [System.Text.UTF8Encoding]::new($false))
            }
        } catch { $null = $_ }
    }

    if ($runAll) {
        Write-ArsenikBanner -Title "5'LI CAPRAZ DOGRULAMA AG KALITESI VE PERFORMANS TABLOSU" -Accent 'Cyan' -Width 88
        $rowFmt = "  {0,-23} {1,-10} {2,-10} {3,-14} {4,-16} {5}"
        Write-Host ("{0}{1}{2}" -f $t.Muted, ($rowFmt -f 'BENCHMARK MOTORU', 'PING', 'JITTER', 'INDIRME', 'YUKLEME / NOT', 'ORAN'), $t.Reset)
        $prGlyphs = (Get-Variable -Name 'ArsenikGlyphs' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
        $prRule = if ($prGlyphs -and $prGlyphs.H) { [string]$prGlyphs.H } else { '-' }
        Write-Host ("{0}  {1}{2}" -f $t.Muted, ($prRule * 88), $t.Reset)

        $cell = { param($Value, [string]$Format) if ($null -eq $Value -or "$Value" -eq '') { '--' } else { $Format -f $Value } }

        if ($ooklaResult -and $ooklaResult.Status -eq 'Success') {
            $bar = Format-ArsenikBar -Percent (([double]$ooklaResult.DownloadMbps / $scaleCap) * 100.0) -Width 10
            $ulVal = if ($ooklaResult.UploadMbps -gt 0) { & $cell $ooklaResult.UploadMbps '{0} Mbps' } else { 'Tamamlandi' }
            Write-Host ($rowFmt -f '1. Ookla Speedtest', (& $cell $ooklaResult.PingMs '{0} ms'), (& $cell $ooklaResult.JitterMs '+-{0} ms'), (& $cell $ooklaResult.DownloadMbps '{0} Mbps'), $ulVal, $bar) -ForegroundColor Green
        } else {
            Write-Host ($rowFmt -f '1. Ookla Speedtest', '--', '--', '--', 'Devredildi', '') -ForegroundColor DarkGray
        }
        if ($cfResult -and $cfResult.Status -eq 'Success') {
            $bar = if ($cfResult.DownloadMbps) { Format-ArsenikBar -Percent (([double]$cfResult.DownloadMbps / $scaleCap) * 100.0) -Width 10 } else { '' }
            Write-Host ($rowFmt -f '2. Cloudflare Edge', (& $cell $cfResult.PingMs '{0} ms'), (& $cell $cfResult.JitterMs '+-{0} ms'), (& $cell $cfResult.DownloadMbps '{0} Mbps'), (& $cell $cfResult.UploadMbps '{0} Mbps'), $bar) -ForegroundColor Cyan
        } else {
            Write-Host ($rowFmt -f '2. Cloudflare Edge', '--', '--', '--', 'Olculemedi', '') -ForegroundColor DarkGray
        }
        if ($libreResult -and $libreResult.Status -eq 'Success') {
            $bar = if ($libreResult.DownloadMbps) { Format-ArsenikBar -Percent (([double]$libreResult.DownloadMbps / $scaleCap) * 100.0) -Width 10 } else { '' }
            Write-Host ($rowFmt -f '2B. LibreSpeed CLI', (& $cell $libreResult.PingMs '{0} ms'), (& $cell $libreResult.JitterMs '+-{0} ms'), (& $cell $libreResult.DownloadMbps '{0} Mbps'), (& $cell $libreResult.UploadMbps '{0} Mbps'), $bar) -ForegroundColor Blue
        }
        if ($fastResult -and $fastResult.Status -eq 'Success' -and $fastResult.DownloadMbps) {
            $bar = Format-ArsenikBar -Percent (([double]$fastResult.DownloadMbps / $scaleCap) * 100.0) -Width 10
            Write-Host ($rowFmt -f '3. Fast.com (Netflix)', 'OCA Akis', '--', (& $cell $fastResult.DownloadMbps '{0} Mbps'), 'Video CDN', $bar) -ForegroundColor Magenta
        } else {
            Write-Host ($rowFmt -f '3. Fast.com (Netflix)', 'OCA Akis', '--', '--', 'Olculemedi', '') -ForegroundColor DarkGray
        }
        if ($pingResult -and $pingResult.Status -eq 'Success') {
            $pzShortGrade = switch -Wildcard ($pingResult.GamingGrade) {
                'Kusursuz*' { 'E-Spor: Kusursuz' }
                'Cok Iyi*'  { 'E-Spor: Cok Iyi' }
                'Orta*'     { 'E-Spor: Orta' }
                default     { 'Yuksek Gecikme' }
            }
            Write-Host ($rowFmt -f '4. PingZero (E-Spor)', (& $cell $pingResult.BestAvgMs '{0} ms'), (& $cell $pingResult.JitterMs '+-{0} ms'), '--', $pzShortGrade, '') -ForegroundColor Yellow
        } else {
            Write-Host ($rowFmt -f '4. PingZero (E-Spor)', '--', '--', '--', 'Olculemedi', '') -ForegroundColor DarkGray
        }
        if ($waveformResult -and $waveformResult.Status -eq 'Success') {
            $bar = if ($waveformResult.DownloadMbps) { Format-ArsenikBar -Percent (([double]$waveformResult.DownloadMbps / $scaleCap) * 100.0) -Width 10 } else { '' }
            $wfTblGrade = if ($waveformResult.OfficialGrade -and $waveformResult.OfficialGrade -ne 'Olculemedi') { $waveformResult.OfficialGrade } else { $waveformResult.Grade }
            Write-Host ($rowFmt -f '5. Waveform Buffer', (& $cell $waveformResult.UnloadedPingMs '{0} ms'), (& $cell $waveformResult.JitterMs '+-{0} ms'), (& $cell $waveformResult.DownloadMbps '{0} Mbps'), "Grade: $wfTblGrade", $bar) -ForegroundColor Green
        } else {
            Write-Host ($rowFmt -f '5. Waveform Buffer', '--', '--', '--', 'Olculemedi', '') -ForegroundColor DarkGray
        }

        Write-ArsenikSection -Title 'SENTEZ & DOGRULUK DENETIMI' -Accent 'Blue'
        if ($netCtx) {
            $recapLocal = if (-not [string]::IsNullOrWhiteSpace($netCtx.LocalIpCidr) -and $netCtx.LocalIpCidr -ne '--') { $netCtx.LocalIpCidr } else { $netCtx.LocalIp }
            $recapDnsTag = @($netCtx.DnsProvider, $netCtx.DnsProtocol | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join ' '
            $recapDns = if ($recapDnsTag) { "$($netCtx.SystemDns) -> $($netCtx.EgressDns) ($recapDnsTag)" } else { "$($netCtx.SystemDns) -> $($netCtx.EgressDns)" }
            Write-ArsenikKV -Key 'IP / DNS' -KeyWidth 20 -Value ("Dis IP: {0} | Yerel: {1} | DNS: {2}" -f $netCtx.ExternalIp, $recapLocal, $recapDns) -ValueColor 'Cyan'
        }
        if ($null -ne $consensusDl) {
            $ulConsStr = if ($null -ne $consensusUl) { " | {0} Mbps yukleme" -f $consensusUl } else { '' }
            $spStr = if ($null -ne $spreadPct) { " | Sapma: %{0}" -f $spreadPct } else { '' }
            Write-ArsenikKV -Key 'Konsensus Hiz' -KeyWidth 20 -Value ("{0} Mbps indirme{1} (medyan{2})" -f $consensusDl, $ulConsStr, $spStr) -ValueColor 'Cyan'
        }
        if ($ooklaResult -and $ooklaResult.DownloadMbps) {
            Write-ArsenikKV -Key 'Ham Kapasite' -KeyWidth 20 -Value ("{0} Mbps indirme ({1})" -f $ooklaResult.DownloadMbps, $ooklaResult.ISP) -ValueColor 'Green'
        }
        if ($netCtx -and $netCtx.LinkMbps -gt 0 -and $null -ne $consensusDl) {
            if ($netCtx.LinkMbps -eq 100 -and $consensusDl -ge 85) {
                Write-ArsenikKV -Key 'Fiziksel Hat' -KeyWidth 20 -Value '100 Mbps Fiziksel Port/Kablo Siniri! (Cat5e/Cat6 GbE kontrol edin)' -ValueColor 'Red'
            } elseif ($netCtx.LinkMbps -ge 1000 -and $consensusDl -ge 880) {
                $effPct = [math]::Round(($consensusDl / 940.0) * 100.0, 1)
                Write-ArsenikKV -Key 'Fiziksel Hat' -KeyWidth 20 -Value ("%{0:N1} GbE Hat Verimliligi (~940 Mbps TCP tavanina ulasildi)" -f [math]::Min(100.0, $effPct)) -ValueColor 'Green'
            } else {
                $linkPct = [math]::Round(($consensusDl / [double]$netCtx.LinkMbps) * 100.0, 1)
                Write-ArsenikKV -Key 'Fiziksel Hat' -KeyWidth 20 -Value ("{0} [{1}] kullanim %{2:N1}" -f $netCtx.LinkSpeed, $netCtx.Medium, $linkPct) -ValueColor 'Text'
            }
        }
        if ($null -ne $peerRatio) {
            $peerNote = if ($peerRatio -ge 80) { "Tutarli (%{0} Cloudflare/Ookla eslesmesi)" -f $peerRatio } else { "Yurtdisi/Peering dususu (%{0} Cloudflare/Ookla)" -f $peerRatio }
            Write-ArsenikKV -Key 'Peering Tutarlilik' -KeyWidth 20 -Value $peerNote -ValueColor $(if ($peerRatio -ge 80) { 'Green' } else { 'Amber' })
        }
        $wfDispGrade = if ($waveformResult -and $waveformResult.OfficialGrade -and $waveformResult.OfficialGrade -ne 'Olculemedi') { $waveformResult.OfficialGrade } elseif ($waveformResult) { $waveformResult.Grade } else { $null }
        if ($waveformResult) {
            $wfStrictNote = if ($wfDispGrade -and $waveformResult.Grade -and $waveformResult.Grade -ne 'Olculemedi' -and $wfDispGrade -ne $waveformResult.Grade) { " | Siki esik: $($waveformResult.Grade)" } else { '' }
            Write-ArsenikKV -Key 'Bufferbloat (WF)' -KeyWidth 20 -Value ("[ {0} ] - Indirme: {1}, Yukleme: {2}{3}" -f $wfDispGrade, $waveformResult.DownloadDeltaMs, $waveformResult.UploadDeltaMs, $wfStrictNote) -ValueColor 'Amber'
            if ($waveformResult.PSObject.Properties['BloatSource'] -and $waveformResult.BloatSource) {
                Write-ArsenikKV -Key 'Bloat Kaynagi' -KeyWidth 20 -Value $waveformResult.BloatSource -ValueColor $(if ($waveformResult.BloatSource -like 'Temiz*') { 'Green' } else { 'Amber' })
            }
        }
        $okOfficialGradeProp = if ($ooklaResult) { $ooklaResult.PSObject.Properties['OfficialWaveformGrade'] } else { $null }
        $okGradeProp = if ($ooklaResult) { $ooklaResult.PSObject.Properties['Grade'] } else { $null }
        $okOfficialGradeVal = if ($null -ne $okOfficialGradeProp) { $okOfficialGradeProp.Value } else { $null }
        $okGradeVal = if ($null -ne $okGradeProp) { $okGradeProp.Value } else { $null }
        $okDispGrade = if ($okOfficialGradeVal) { $okOfficialGradeVal } else { $okGradeVal }
        if ($ooklaResult -and $okDispGrade) {
            $okStrictNote = if ($okGradeVal -and $okGradeVal -ne $okDispGrade) { " | Siki esik: $okGradeVal" } else { '' }
            $okDeltaDown = if ($null -ne $ooklaResult.PSObject.Properties['DeltaDown']) { $ooklaResult.DeltaDown } else { $null }
            $okDeltaUp   = if ($null -ne $ooklaResult.PSObject.Properties['DeltaUp']) { $ooklaResult.DeltaUp } else { $null }
            $okQueueNote = if ((($null -ne $okDeltaDown -and $okDeltaDown -ge 1000) -or ($null -ne $okDeltaUp -and $okDeltaUp -ge 1000)) -and $waveformResult -and ($null -ne $waveformResult.DeltaDown -and $waveformResult.DeltaDown -lt 200) -and ($null -ne $waveformResult.DeltaUp -and $waveformResult.DeltaUp -lt 200)) { ' (Coklu-akis TCP kuyruk doyumu)' } else { '' }
            Write-ArsenikKV -Key 'Bufferbloat (Ookla)' -KeyWidth 20 -Value ("[ {0} ] - Indirme: +{1} ms, Yukleme: +{2} ms{3}{4}" -f $okDispGrade, $okDeltaDown, $okDeltaUp, $okStrictNote, $okQueueNote) -ValueColor 'Amber'
        }
        if ($netCtx -and $netCtx.Medium -eq 'Wi-Fi' -and (($pingResult -and $pingResult.GatewayJitterMs -gt 3) -or ($wfDispGrade -in @('C','D','F')))) {
            Write-ArsenikKV -Key 'Wi-Fi Uyarisi' -KeyWidth 20 -Value 'Kablosuz ag (Wi-Fi) airtime kuyrugu gecikmeyi artiriyor; kablo onerilir.' -ValueColor 'Amber'
        }
        $worstGrade = if ($wfDispGrade -in @('D','F')) { $wfDispGrade } elseif ($okDispGrade -in @('D','F')) { $okDispGrade } else { $null }
        if ($worstGrade) {
            Write-ArsenikKV -Key 'Oneri' -KeyWidth 20 -Value "Router'da SQM/CAKE/QoS acin." -ValueColor 'Red'
        }
        if ($fastResult) {
            Write-ArsenikKV -Key 'Streaming/OCA' -KeyWidth 20 -Value $fastResult.ThrottlingGrade -ValueColor 'Cyan'
        }
        if ($pingResult -and $pingResult.Status -eq 'Success') {
            Write-ArsenikKV -Key 'Rekabetci Oyun' -KeyWidth 20 -Value ("En iyi sunucu {0} ms ({1})" -f $pingResult.BestAvgMs, $pingResult.BestHub) -ValueColor 'Green'
        }

        # Measurement Confidence Audit
        $confLevel = if ($confLabel -eq 'DOGRULANDI') { 'OK' } elseif ($confLabel -eq 'ORTA') { 'Warn' } else { 'Err' }
        $confBadge = Format-ArsenikBadge -Text $confLabel -Level $confLevel
        $confDetail = "{0} hiz motoru | Sogutma: {1}s | HTTP 429: {2}" -f $bwEnginesOk, $CooldownSec, $(if ($no429) { 'Yok' } else { 'Var (Yedeklendi)' })
        Write-ArsenikKV -Key 'Olcum Guveni' -KeyWidth 20 -Value ("{0} {1}" -f $confBadge, $confDetail) -ValueColor 'Text'
        Write-ArsenikSectionEnd

        # 4-Scenario Readiness Scorecard
        Write-ArsenikSection -Title 'SENARYO UYGUNLUGU' -Accent 'Purple'
        $gradeScore = if ($wfDispGrade -in @('A+','A')) { 3 } elseif ($wfDispGrade -eq 'B') { 2 } elseif ($wfDispGrade -eq 'C') { 1 } else { 0 }
        $gamePingVal = if ($pingResult -and $pingResult.Status -eq 'Success') { [double]$pingResult.BestAvgMs } else { 999.0 }
        $gameRate = if ($gamePingVal -lt 35 -and $gradeScore -ge 2) { @('MUKEMMEL','OK') } elseif ($gamePingVal -lt 60 -and $gradeScore -ge 1) { @('IYI','Info') } elseif ($gamePingVal -lt 95) { @('ORTA','Warn') } else { @('ZAYIF','Err') }
        $streamVal = if ($fastResult -and $fastResult.DownloadMbps) { [double]$fastResult.DownloadMbps } elseif ($consensusDl) { [double]$consensusDl } else { 0.0 }
        $streamRate = if ($streamVal -ge 100) { @('MUKEMMEL','OK') } elseif ($streamVal -ge 35) { @('IYI','Info') } elseif ($streamVal -ge 15) { @('ORTA','Warn') } else { @('ZAYIF','Err') }
        $baseJit = if ($cfResult -and $null -ne $cfResult.JitterMs) { [double]$cfResult.JitterMs } elseif ($ooklaResult -and $null -ne $ooklaResult.PSObject.Properties['JitterMs'] -and $null -ne $ooklaResult.JitterMs) { [double]$ooklaResult.JitterMs } else { 5.0 }
        $meetRate = if ($gradeScore -ge 2 -and $baseJit -le 5) { @('MUKEMMEL','OK') } elseif ($gradeScore -ge 1 -and $baseJit -le 15) { @('IYI','Info') } elseif ($baseJit -le 30) { @('ORTA','Warn') } else { @('ZAYIF','Err') }
        $ulVal = if ($null -ne $consensusUl) { [double]$consensusUl } else { 0.0 }
        $broadRate = if ($ulVal -ge 30 -and $gradeScore -ge 2) { @('MUKEMMEL','OK') } elseif ($ulVal -ge 15 -and $gradeScore -ge 1) { @('IYI','Info') } elseif ($ulVal -ge 6) { @('ORTA','Warn') } else { @('ZAYIF','Err') }

        Write-ArsenikKV -Key 'Rekabetci Oyun'    -KeyWidth 20 -Value ("{0} (Ping: {1} ms, Bufferbloat: {2})" -f (Format-ArsenikBadge -Text $gameRate[0] -Level $gameRate[1]), $gamePingVal, $(if ($wfDispGrade) { $wfDispGrade } else { '--' })) -ValueColor 'Text'
        Write-ArsenikKV -Key '4K/8K Yayin Izleme' -KeyWidth 20 -Value ("{0} (Netflix OCA / CDN: {1} Mbps)" -f (Format-ArsenikBadge -Text $streamRate[0] -Level $streamRate[1]), $streamVal) -ValueColor 'Text'
        Write-ArsenikKV -Key 'Goruntulu Toplanti' -KeyWidth 20 -Value ("{0} (Jitter: +-{1} ms, Yuk Kalitesi: {2})" -f (Format-ArsenikBadge -Text $meetRate[0] -Level $meetRate[1]), $baseJit, $(if ($wfDispGrade) { $wfDispGrade } else { '--' })) -ValueColor 'Text'
        Write-ArsenikKV -Key 'Canli Yayin/Bulut'  -KeyWidth 20 -Value ("{0} (Yukleme: {1} Mbps)" -f (Format-ArsenikBadge -Text $broadRate[0] -Level $broadRate[1]), $ulVal) -ValueColor 'Text'
        if ($prevComparisonText) {
            Write-ArsenikKV -Key 'Onceki Olcum' -KeyWidth 20 -Value $prevComparisonText -ValueColor 'Muted'
        }
        Write-ArsenikSectionEnd
        Write-Host ''
    }

    if ($Quick -and -not $runAll) {
        Write-ArsenikSection -Title 'HIZLI CAPRAZ OZET - hiz-capraz -Quick' -Accent 'Cyan'
        if ($netCtx) {
            Write-ArsenikKV -Key 'ISS / Edge' -Value ("{0} | CF Edge: {1}" -f $netCtx.ISP, $(if ($netCtx.ColoIata) { $netCtx.ColoIata } else { '--' })) -ValueColor 'Muted'
            $qLocal = if (-not [string]::IsNullOrWhiteSpace($netCtx.LocalIpCidr) -and $netCtx.LocalIpCidr -ne '--') { $netCtx.LocalIpCidr } else { $netCtx.LocalIp }
            $qDnsTag = @($netCtx.DnsProvider, $netCtx.DnsProtocol | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join ' '
            $qDns = if ($qDnsTag) { "$($netCtx.SystemDns) -> $($netCtx.EgressDns) ($qDnsTag)" } else { "$($netCtx.SystemDns) -> $($netCtx.EgressDns)" }
            Write-ArsenikKV -Key 'IP / DNS' -Value ("Dis IP: {0} | Yerel: {1} | DNS: {2}" -f $netCtx.ExternalIp, $qLocal, $qDns) -ValueColor 'Cyan'
        }
        if ($cfResult) {
            Write-ArsenikKV -Key 'Indirme / Yukleme' -Value ("{0} Mbps indirme | {1} Mbps yukleme" -f $cfResult.DownloadMbps, $cfResult.UploadMbps) -ValueColor 'Cyan'
            Write-ArsenikKV -Key 'Edge Ping / Jitter' -Value ("{0} ms (Jitter: +-{1} ms)" -f $cfResult.PingMs, $cfResult.JitterMs) -ValueColor 'Green'
        }
        if ($waveformResult) {
            $qGrade = if ($waveformResult.OfficialGrade -and $waveformResult.OfficialGrade -ne 'Olculemedi') { $waveformResult.OfficialGrade } else { $waveformResult.Grade }
            $qLvl = switch ($qGrade) { 'A+' { 'OK' } 'A' { 'OK' } 'B' { 'Info' } 'C' { 'Warn' } 'D' { 'Warn' } 'F' { 'Err' } default { 'Skip' } }
            Write-ArsenikKV -Key 'Bufferbloat' -Value ("{0} (Indirme: {1}, Yukleme: {2})" -f (Format-ArsenikBadge -Text $qGrade -Level $qLvl), $waveformResult.DownloadDeltaMs, $waveformResult.UploadDeltaMs) -ValueColor 'Amber'
        }
        if ($pingResult -and $pingResult.Status -eq 'Success') {
            $qP95Str = if ($null -ne $pingResult.BestP95Ms) { (", P95 {0} ms" -f $pingResult.BestP95Ms) } else { '' }
            Write-ArsenikKV -Key 'Oyun Ping' -Value ("{0} ms{1} ({2}) | {3}" -f $pingResult.BestAvgMs, $qP95Str, $pingResult.BestHub, $pingResult.GamingGrade) -ValueColor 'Green'
        }
        if ($prevComparisonText) {
            Write-ArsenikKV -Key 'Onceki Olcum' -Value $prevComparisonText -ValueColor 'Muted'
        }
        Write-ArsenikSectionEnd
        Write-Host ''
    }

    $profileEval = if ($SpeedProfile -ne 'Default') {
        Get-ArsenikSpeedProfileVerdict -SpeedProfile $SpeedProfile -Waveform $waveformResult -Ookla $ooklaResult -Cloudflare $cfResult -LibreSpeed $libreResult -FastCom $fastResult -PingZero $pingResult -ConsensusDl $consensusDl -ConsensusUl $consensusUl
    } else { $null }

    if ($null -ne $profileEval -and -not $Quick -and -not $Json) {
        Write-ArsenikSection -Title ("PROFIL DEGERLENDIRME ({0})" -f $SpeedProfile) -Accent 'Purple'
        $pLvl = switch ($profileEval.Status) { 'PASS' { 'OK' } 'WARN' { 'Warn' } 'FAIL' { 'Err' } default { 'Info' } }
        Write-ArsenikKV -Key 'Durum / Skor' -Value ("{0} ({1}/100)" -f (Format-ArsenikBadge -Text $profileEval.Status -Level $pLvl), $profileEval.Score) -ValueColor 'Text'
        foreach ($chk in @($profileEval.Checks)) {
            $cLvl = if ($chk.Passed) { 'OK' } else { 'Warn' }
            Write-ArsenikKV -Key $chk.Metric -Value ("{0} {1} (Hedef: {2})" -f (Format-ArsenikBadge -Text $(if ($chk.Passed) { 'OK' } else { 'UYARI' }) -Level $cLvl), $chk.Actual, $chk.Target) -ValueColor 'Text'
        }
        if ($prevComparisonText) {
            Write-ArsenikKV -Key 'Onceki Olcum' -Value $prevComparisonText -ValueColor 'Muted'
        }
        if (-not [string]::IsNullOrWhiteSpace($profileEval.Recommendation)) {
            Write-ArsenikKV -Key 'Oneri' -Value $profileEval.Recommendation -ValueColor 'Cyan'
        }
        Write-ArsenikSectionEnd
        Write-Host ''
    }

    if ($CompareLast -and $null -ne $lastComparisonObj -and -not $Json) {
        Write-ArsenikSection -Title 'ONCEKI KOSU KARSILASTIRMASI (-CompareLast)' -Accent 'Cyan'
        Write-ArsenikKV -Key 'Egim' -Value $lastComparisonObj.TrendDirection -ValueColor $(if ($lastComparisonObj.TrendDirection -eq 'Improved') { 'Green' } elseif ($lastComparisonObj.TrendDirection -eq 'Degraded') { 'Red' } else { 'Amber' })
        Write-ArsenikKV -Key 'Ozet' -Value $lastComparisonObj.Summary -ValueColor 'Text'
        Write-ArsenikSectionEnd
        Write-Host ''
    }

    $outObj = [pscustomobject]@{
        SpeedProfile      = $SpeedProfile
        ProfileEvaluation = $profileEval
        LastComparison    = $lastComparisonObj
        NetworkContext    = $netCtx
        CooldownSec    = $CooldownSec
        ConsensusDl    = $consensusDl
        ConsensusUl    = $consensusUl
        SpreadPct      = $spreadPct
        Confidence     = $confLabel
        Protocol       = if ($netCtx -and -not [string]::IsNullOrWhiteSpace($netCtx.HttpProtocol)) { $netCtx.HttpProtocol } else { $null }
        IPv6Enabled    = if ($netCtx) { [bool]$netCtx.IPv6Enabled } else { $false }
        MtuBytes       = if ($netCtx) { $netCtx.MtuBytes } else { $null }
        Waveform       = $waveformResult
        Ookla          = $ooklaResult
        Cloudflare     = $cfResult
        LibreSpeed     = $libreResult
        FastCom        = $fastResult
        PingZero       = $pingResult
    }
    if (-not [string]::IsNullOrWhiteSpace($ExportPath)) {
        try {
            $expInfo = Export-ArsenikSpeedReport -Report $outObj -Path $ExportPath -Format $ExportFormat
            Write-Host ("  [OK] Capraz test raporu disa aktarildi ({0}): {1}" -f $expInfo.Format, $expInfo.Path) -ForegroundColor Green
        } catch {
            Write-Warning "Rapor disa aktarilamadi ($ExportPath): $($_.Exception.Message)"
        }
    }
    if ($Json) {
        return $outObj
    }
}

function global:hiz-profil {
    <#
    .SYNOPSIS
        Hazir hiz testi profillerini listeler veya calistirir: Oyun, Yayin, Toplanti, Hizli, Tam, Bufferbloat.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [ValidateSet('Oyun', 'Yayin', 'Toplanti', 'Hizli', 'Tam', 'Bufferbloat', 'Default')]
        [string]$Profil = 'Oyun',
        [switch]$List,
        [switch]$CompareLast,
        [switch]$Json,
        [ValidateRange(0, 30)]
        [int]$CooldownSec = 2,
        [string]$ExportPath,
        [ValidateSet('Auto', 'Json', 'Markdown', 'Csv')]
        [string]$ExportFormat = 'Auto'
    )
    if ($List) {
        $catalog = @(Get-ArsenikSpeedProfileCatalog)
        if ($Json) { return ($catalog | ConvertTo-Json -Depth 4) }
        $useUi = [bool](Get-Command -Name 'Write-ArsenikSection' -CommandType Function -ErrorAction SilentlyContinue)
        if ($useUi) {
            Write-ArsenikSection -Title 'HIZ TESTI PROFILLERI (hiz-profil <ad>)' -Accent 'Cyan'
            foreach ($p in $catalog) {
                Write-ArsenikKV -Key $p.Name -Value ("{0} | SLA: {1}" -f ($p.Engines -join '+'), $p.TargetSla) -ValueColor 'Text'
            }
            Write-ArsenikSectionEnd
            Write-Host ''
        } else {
            foreach ($p in $catalog) {
                Write-Host ("  {0,-12} {1} | SLA: {2}" -f $p.Name, ($p.Engines -join '+'), $p.TargetSla)
            }
        }
        return
    }
    $hpParams = @{
        SpeedProfile = $Profil
        CompareLast  = [bool]$CompareLast
        Json         = [bool]$Json
        ExportFormat = $ExportFormat
    }
    if ($PSBoundParameters.ContainsKey('CooldownSec')) { $hpParams['CooldownSec'] = $CooldownSec }
    if (-not [string]::IsNullOrWhiteSpace($ExportPath)) { $hpParams['ExportPath'] = $ExportPath }
    return (hiz-capraz @hpParams)
}

function global:fast        { hiz-capraz -FastOnly @args }

function global:waveform {
    <#
    .SYNOPSIS
        Waveform Bufferbloat Testini (https://www.waveform.com/tools/bufferbloat) CLI uzerinde calistirir.
    .DESCRIPTION
        Waveform'un test metodolojisini terminale tasir:
        1. Yuksuz temel gecikme & jitter (sunucu isleme suresi dusulmus medyan)
        2. Indirme ve yukleme hizi (Cloudflare resmi motor yontemi, 90. yuzdelik)
        3. Hat 4 paralel akisla doyurulurken ayri baglantidan gecikme sondalari (indirme ve yukleme artisi)
        4. A+, A, B, C, D, F notu (Get-KaanProfileBufferbloatGrade)
        Olcum hiz-capraz ile ayni motoru (Invoke-KaanProfileCloudflareSpeed) kullanir; eskiden bu komut
        hiz-capraz'in 5. motorunun ~200 satirlik bir kopyasiydi.
        -Web anahtari ile dogrudan resmi Waveform web sayfasini tarayicida acar.
    #>
    [CmdletBinding()]
    param(
        [switch]$Web,
        [switch]$Browser,
        [switch]$Json,
        [switch]$Quiet,
        [switch]$SkipDownload,
        [switch]$SkipUpload,
        [ValidateRange(3, 30)]
        [int]$LoadSeconds = 5
    )

    if ($Web -or $Browser) {
        Write-Host "  * Waveform Bufferbloat resmi web araci tarayicida aciliyor..." -ForegroundColor Cyan
        Start-Process "https://www.waveform.com/tools/bufferbloat"
        return
    }

    if (-not $Quiet) {
        Write-ArsenikBanner -Title 'WAVEFORM BUFFERBLOAT TESTI' -Subtitle 'https://www.waveform.com/tools/bufferbloat' -Accent 'Cyan'
    }

    try {
        $speed = Invoke-KaanProfileCloudflareSpeed -LoadedLatency -Quiet:$Quiet -SkipDownload:$SkipDownload -SkipUpload:$SkipUpload -LoadSeconds $LoadSeconds
    } catch {
        Write-Host ("  {0} Bufferbloat olcumu basarisiz: {1}" -f (Format-ArsenikBadge -Text 'HATA' -Level 'Err'), $_.Exception.Message)
        return
    }
    $result = ConvertTo-KaanProfileWaveformResult -Speed $speed
    if (-not $Quiet) {
        Write-KaanProfileBufferbloatReport -Result $result -Detailed
        Write-Host ''
    }

    if ($Json) {
        $bloatSrc = if ($result.PSObject.Properties['BloatSource']) { $result.BloatSource } else { $null }
        $wfOffGrade = if ($result.PSObject.Properties['OfficialGrade']) { $result.OfficialGrade } elseif ($speed.PSObject.Properties['OfficialWaveformGrade']) { $speed.OfficialWaveformGrade } else { $null }
        return [pscustomobject]@{
            Grade                 = $result.Grade
            OfficialWaveformGrade = $wfOffGrade
            BloatSource           = $bloatSrc
            GradeExplanation      = $result.GradeText
            UnloadedPingMs        = $result.UnloadedPingMs
            JitterMs              = $result.JitterMs
            DownloadMbps          = $result.DownloadMbps
            DownloadLoadedPingMs  = $result.LoadedDownloadPingMs
            DownloadDeltaMs       = $speed.DownloadDeltaMs
            UploadMbps            = $result.UploadMbps
            UploadLoadedPingMs    = $result.LoadedUploadPingMs
            UploadDeltaMs         = $speed.UploadDeltaMs
            WebUrl                = "https://www.waveform.com/tools/bufferbloat"
            Timestamp             = (Get-Date).ToString("o")
        }
    }
}

function global:waveform-cli  { waveform @args }

function global:waveform-test { waveform @args }

function global:bufferbloat {
    <#
    .SYNOPSIS
        Bufferbloat olcumunu calistirir (Waveform metodolojisi veya Cloudflare).
    #>
    # Anahtarlar acikca iletilir: eskiden kalan argumanlar [string[]] olarak aktariliyordu ve '-Json' hedefte
    # anahtar degil konumsal bir metin olup hata veriyordu (Sonnet incelemesinde bulundu).
    [CmdletBinding()]
    param(
        [switch]$Cross,
        [switch]$Json,
        [switch]$Web,
        [switch]$Browser,
        [Alias('PingOnly')]
        [switch]$Quick
    )
    if ($Web -or $Browser) {
        Write-Host "  * Waveform Bufferbloat resmi web araci tarayicida aciliyor..." -ForegroundColor Cyan
        Start-Process "https://www.waveform.com/tools/bufferbloat"
        return
    }
    if ($Quick) {
        Write-Host "`n  [*] Hizli Bufferbloat On-Denetimi (Yuksuz Gecikme & Jitter)..." -ForegroundColor Cyan
        pingzero -Count 3
        return
    }
    if ($Cross) {
        # Yalniz -CloudflareOnly yuk altinda gecikme olcmez: "bufferbloat -Cross" bufferbloat'i hic olcmuyordu.
        # Capraz dogrulama: Cloudflare hiz motoru ve Waveform yuk-altinda-gecikme motoru birlikte.
        hiz-capraz -CloudflareOnly -WaveformOnly -Json:$Json -Web:$Web
    } else {
        waveform -Json:$Json -Web:$Web
    }
}

function global:speedtest {
    <#
    .SYNOPSIS
        Resmi Ookla Speedtest CLI istemcisini donma ve zaman asimi (timeout) korumasiyla calistirir;
        bulunamazsa veya kilitlenirse 5 motorlu capraz ag ve hiz testine devreder.
    #>
    [CmdletBinding()]
    param(
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$CliArgs,
        [ValidateRange(5, 600)]
        [int]$TimeoutSeconds = 90,
        [switch]$Json
    )

    $speedtestExe = Find-KaanProfileOoklaSpeedtestExe

    $executed = $false
    if ($speedtestExe) {
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = $speedtestExe
        $psi.Arguments = if ($Json) {
            $baseArgs = @('--accept-license', '--accept-gdpr', '-f', 'json')
            if ($CliArgs -and $CliArgs.Count -gt 0) {
                $filteredCli = New-Object System.Collections.Generic.List[string]
                for ($ci = 0; $ci -lt $CliArgs.Count; $ci++) {
                    $tok = [string]$CliArgs[$ci]
                    if ($tok -in @('-f', '--format')) { $ci++; continue }
                    if ($tok -match '^(?:-f=|--format=)') { continue }
                    $filteredCli.Add($tok)
                }
                $baseArgs += $filteredCli.ToArray()
            }
            (@($baseArgs | ForEach-Object { if (Get-Command -Name 'Format-ArsenikCliArgument' -CommandType Function -ErrorAction SilentlyContinue) { Format-ArsenikCliArgument -Value ([string]$_) } else { [string]$_ } }) -join ' ')
        } elseif ($CliArgs -and $CliArgs.Count -gt 0) {
            if (Get-Command -Name 'Format-ArsenikCliArgument' -CommandType Function -ErrorAction SilentlyContinue) {
                (@($CliArgs | ForEach-Object { Format-ArsenikCliArgument -Value ([string]$_) }) -join ' ')
            } else {
                (@($CliArgs | ForEach-Object { $s = [string]$_; if ($s -match '[\s"]') { '"' + $s.Replace('"', '\"') + '"' } else { $s } }) -join ' ')
            }
        } else {
            '--accept-license --accept-gdpr'
        }
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = [bool]$Json
        $psi.RedirectStandardError = [bool]$Json
        if ($Json) {
            $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
            $psi.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
        }
        $psi.CreateNoWindow = [bool]$Json

        $proc = $null
        try {
            $proc = [System.Diagnostics.Process]::Start($psi)
            if ($proc) {
                $stdOutTask = if ($Json) { $proc.StandardOutput.ReadToEndAsync() } else { $null }
                $stdErrTask = if ($Json) { $proc.StandardError.ReadToEndAsync() } else { $null }
                $completed = $proc.WaitForExit($TimeoutSeconds * 1000)
                if (-not $completed) {
                    if (-not $Json) {
                        Write-Host "  [!] Speedtest $TimeoutSeconds saniye icinde yanit vermedi (zaman asimi), sonlandiriliyor..." -ForegroundColor Yellow
                    }
                    try {
                        $tkExe = Join-Path $env:SystemRoot 'System32\taskkill.exe'
                        & $tkExe /T /F /PID $proc.Id 2>$null | Out-Null
                    } catch { $null = $_ }
                    try { if (-not $proc.HasExited) { $proc.Kill() } } catch { $null = $_ }
                    if ($stdOutTask) { $null = try { if ($stdOutTask.Wait(400)) { $stdOutTask.Result } else { '' } } catch { '' } }
                    if ($stdErrTask) { $null = try { if ($stdErrTask.Wait(400)) { $stdErrTask.Result } else { '' } } catch { '' } }
                } else {
                    if ($stdErrTask) { $null = try { $stdErrTask.GetAwaiter().GetResult() } catch { '' } }
                    if ($proc.ExitCode -eq 0) {
                        if ($Json -and $stdOutTask) {
                            $stJsonOut = (try { $stdOutTask.GetAwaiter().GetResult() } catch { '' }).Trim()
                            if (-not [string]::IsNullOrWhiteSpace($stJsonOut)) {
                                $executed = $true
                                return $stJsonOut
                            }
                        } else {
                            $executed = $true
                        }
                    }
                }
            }
        } catch {
            if (-not $Json) {
                Write-Host "  [!] Ookla Speedtest CLI calistirma hatasi: $($_.Exception.Message)" -ForegroundColor Yellow
            }
        } finally {
            if ($proc) { $proc.Dispose() }
        }
    }

    if (-not $executed) {
        if ($Json) {
            $fallbackRes = hiz-capraz -OoklaOnly -Json
            return ($fallbackRes | ConvertTo-Json -Depth 6)
        }
        Write-Host "  [*] Ookla CLI bulunamadi veya tamamlanamadi; 5 motorlu capraz ag ve hiz testine (hiz-capraz) devrediliyor..." -ForegroundColor Cyan
        hiz-capraz
    }
}

function global:pingzero {
    <#
    .SYNOPSIS
        Riot Games, Valve CS2, Blizzard, Cloudflare ve Google sunucularina paralel gecikme ve jitter olcer (-Json destekli).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [ValidateRange(1, 100)]
        [int]$Count = 10,

        [switch]$Json
    )
    $useUi = [bool](Get-Command -Name 'Write-ArsenikBanner' -CommandType Function -ErrorAction SilentlyContinue)
    if (-not $Json) {
        if ($useUi) {
            Write-ArsenikBanner -Title 'PINGZERO | Rekabetci Oyun & DNS Gecikme Testi' -Accent 'Amber'
        } else {
            Write-Host ''
            Write-Host '  [PINGZERO] REKABETCI OYUN SUNUCULARI GECIKME & JITTER TESTI' -ForegroundColor White
        }
    }
    $res = Invoke-ArsenikPingZeroEngine -Count $Count -Quiet:$Json
    if ($Json) {
        $rawTargets = if ($null -ne $res -and $null -ne $res.PSObject.Properties['Targets']) { @($res.Targets) } else { @() }
        $mappedTargets = @(
            foreach ($row in $rawTargets) {
                if ($null -eq $row) { continue }
                $rowHost = if ($null -ne $row.PSObject.Properties['Address']) { [string]$row.Address } else { '' }
                $rowP95 = if ($null -ne $row.PSObject.Properties['P95Ms']) { $row.P95Ms } else { $null }
                $rowAvg = if ($null -ne $row.PSObject.Properties['AvgMs']) { $row.AvgMs } else { $null }
                $rowJit = if ($null -ne $row.PSObject.Properties['JitterMs']) { $row.JitterMs } else { $null }
                $rowLoss = if ($null -ne $row.PSObject.Properties['LossPct']) { $row.LossPct } else { 100 }
                $rowReplies = if ($null -ne $row.PSObject.Properties['Replies']) { [int]$row.Replies } else { 0 }
                $rowProto = if ($null -ne $row.PSObject.Properties['Protocol']) { [string]$row.Protocol } else { 'ICMP' }
                [pscustomobject]@{
                    Name     = [string]$row.Name
                    Host     = $rowHost
                    Protocol = $rowProto
                    AvgMs    = $rowAvg
                    P95Ms    = $rowP95
                    JitterMs = $rowJit
                    LossPct  = $rowLoss
                    Status   = if ($rowReplies -gt 0) { 'Ok' } else { 'Timeout' }
                }
            }
        )
        $payload = [ordered]@{
            TimestampUtc = [DateTime]::UtcNow.ToString('o')
            Status       = if ($null -ne $res -and $null -ne $res.PSObject.Properties['Status']) { [string]$res.Status } else { 'Failed' }
            BestHub      = if ($null -ne $res -and $null -ne $res.PSObject.Properties['BestHub']) { [string]$res.BestHub } else { '' }
            BestAvgMs    = if ($null -ne $res -and $null -ne $res.PSObject.Properties['BestAvgMs']) { $res.BestAvgMs } else { $null }
            BestP95Ms    = if ($null -ne $res -and $null -ne $res.PSObject.Properties['BestP95Ms']) { $res.BestP95Ms } else { $null }
            JitterMs     = if ($null -ne $res -and $null -ne $res.PSObject.Properties['JitterMs']) { $res.JitterMs } else { $null }
            GamingGrade  = if ($null -ne $res -and $null -ne $res.PSObject.Properties['GamingGrade']) { [string]$res.GamingGrade } else { '' }
            Count        = $mappedTargets.Count
            Targets      = $mappedTargets
        }
        return ($payload | ConvertTo-Json -Depth 5)
    }
    if ($null -ne $res -and $res.Status -eq 'Success') {
        $p95Note = if ($null -ne $res.BestP95Ms) { (", P95 {0} ms" -f $res.BestP95Ms) } else { '' }
        $bestText = "{0} - ort. {1} ms{2}, jitter +-{3} ms" -f $res.BestHub, $res.BestAvgMs, $p95Note, $res.JitterMs
        if ($useUi) {
            Write-ArsenikKV -Key 'En Iyi Sunucu' -Value $bestText -ValueColor 'Green'
            Write-ArsenikKV -Key 'E-Spor Durumu' -Value $res.GamingGrade -ValueColor 'Cyan'
        } else {
            Write-Host "  En Iyi Sunucu : $bestText" -ForegroundColor Green
            Write-Host "  E-Spor Durumu : $($res.GamingGrade)" -ForegroundColor Cyan
        }
    } else {
        Write-Host "  Uzak hedeflerin hicbiri ICMP yanitlamadi." -ForegroundColor Yellow
    }
    Write-Host ''
}

