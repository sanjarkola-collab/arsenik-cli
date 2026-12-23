# ==============================================================================
#  ARSENIK CLI - NETWORK / DNS & NEXTDNS
# ==============================================================================

function global:dnstest {
    [CmdletBinding()]
    param([string]$Domain = 'google.com')

    Write-ArsenikBanner -Title ("DNS & DoH COZUMLEME TESTI ($Domain)") -Accent 'Cyan'

    $nextDnsProfile = $env:NEXTDNS_PROFILE_ID
    if ([string]::IsNullOrWhiteSpace($nextDnsProfile)) { $nextDnsProfile = $env:KAANUTIL_NEXTDNS_PROFILE_ID }
    if ([string]::IsNullOrWhiteSpace($nextDnsProfile)) {
        try {
            $ndVault = Join-Path $env:LOCALAPPDATA 'winutil\nextdns-config.json'
            if (Test-Path -LiteralPath $ndVault -PathType Leaf) {
                $ndMeta = [IO.File]::ReadAllText($ndVault, [Text.Encoding]::UTF8) | ConvertFrom-Json
                if ($ndMeta -and $ndMeta.ProfileId) { $nextDnsProfile = [string]$ndMeta.ProfileId }
            }
        } catch { $null = $_ }
    }
    $nextDnsPath = if (-not [string]::IsNullOrWhiteSpace($nextDnsProfile)) { "$($nextDnsProfile.Trim())/dns-query" } else { 'dns-query' }
    $dohEndpoints = @(
        @{ Name = 'Mevcut Sistem DNS'; Type = 'System' }
        @{ Name = 'NextDNS (DoH)';     Url  = "https://dns.nextdns.io/${nextDnsPath}?name=${Domain}&type=A" }
        @{ Name = 'Cloudflare DoH';    Url  = "https://cloudflare-dns.com/dns-query?name=${Domain}&type=A" }
        @{ Name = 'Google DoH';        Url  = "https://dns.google/resolve?name=${Domain}&type=A" }
        @{ Name = 'Quad9 DoH';         Url  = "https://dns.quad9.net:5053/dns-query?name=${Domain}&type=A" }
        @{ Name = 'AdGuard DoH';       Url  = "https://dns.adguard-dns.com/dns-query?name=${Domain}&type=A" }
    )

    $fastestName = $null
    $fastestMs = 999999.0
    foreach ($ep in $dohEndpoints) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $ipStr = 'Cozulemedi'
        try {
            if ($ep.Type -eq 'System') {
                $addrs = [System.Net.Dns]::GetHostAddresses($Domain)
                if ($addrs -and $addrs.Count -gt 0) { $ipStr = $addrs[0].IPAddressToString }
            } else {
                $headers = @{ 'Accept' = 'application/dns-json' }
                $res = Invoke-RestMethod -Uri $ep.Url -Headers $headers -TimeoutSec 4 -ErrorAction Stop
                if ($res -and $res.Answer -and $res.Answer.Count -gt 0) {
                    $answer = ($res.Answer | Where-Object { $_.type -eq 1 -or $_.type -eq 28 } | Select-Object -First 1)
                    if ($answer) { $ipStr = $answer.data }
                }
            }
        } catch { Write-KaanProfileTrace -Scope 'DnsBench' -Message "Cozumleyici yanit vermedi ($Domain): $($_.Exception.Message)" }
        $sw.Stop()
        $ms = [math]::Round($sw.Elapsed.TotalMilliseconds, 1)
        $isOk = ($ipStr -ne 'Cozulemedi')
        if ($isOk -and $ms -lt $fastestMs) { $fastestMs = $ms; $fastestName = $ep.Name }
        Write-ArsenikKV -Key $ep.Name -Value ("{0,-18} ({1} ms)" -f $ipStr, $ms) -ValueColor $(if ($isOk) { 'Green' } else { 'Red' })
    }
    if ($fastestName) {
        Write-ArsenikKV -Key 'En Hizli' -Value ("{0} ({1} ms)" -f $fastestName, $fastestMs) -ValueColor 'Cyan'
    }
    Write-Host ''
}

function global:dns-test { dnstest @args }

# DNS SIZINTI VE COZUMLEYICI DENETIMI (dnsleak / dnsleaktest)
function global:dnsleak {
    <#
    .SYNOPSIS
        DNS recursor sızıntılarını, NextDNS DoH şifreleme durumunu ve aktif çözümleyicileri test eder.
    #>
    [CmdletBinding()]
    param()

    Write-ArsenikBanner -Title 'DNSLEAK | DNS Sizinti ve Recursor Denetimi' -Accent 'Cyan'

    # 1. Yerel Ag Bagdastiricisi DNS Yapilandirmasi
    Write-Host "  * Ag bagdastiricisi DNS ayarlari inceleniyor..." -ForegroundColor DarkGray
    try {
        Get-DnsClientServerAddress -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses.Count -gt 0 -and $_.InterfaceAlias -notmatch "Loopback|Default Switch" } | ForEach-Object {
            $alias = $_.InterfaceAlias
            $addrs = ($_.ServerAddresses | Where-Object { $_ -notmatch "^fec0:" -and $_ -notmatch "^fe80:" }) -join ", "
            if ($addrs) {
                Write-Host ("  | {0,-18} : {1}" -f $alias, $addrs) -ForegroundColor Gray
            }
        }
    } catch { $null = $_ }

    # 2. NextDNS Dogrudan Teshis & DoH Denetimi
    Write-Host "`n  * NextDNS DoH / Sifreli DNS durumu teshis ediliyor..." -ForegroundColor DarkGray
    $nextDnsInfo = $null
    try {
        $curlRaw = curl.exe -sL -m 4 -H "Accept: application/json" "https://test.nextdns.io"
        if ($curlRaw) {
            $nextDnsInfo = $curlRaw | ConvertFrom-Json
        }
    } catch { $null = $_ }
    if (-not $nextDnsInfo) {
        try {
            $nextDnsInfo = Invoke-RestMethod -Uri "https://test.nextdns.io" -TimeoutSec 4 -Headers @{ "Accept" = "application/json" } -ErrorAction Stop
        } catch {
            try {
                $resp = Invoke-WebRequest -Uri "https://test.nextdns.io" -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop; try { $html = if ($resp) { $resp.Content } else { "" } } finally { if ($resp -is [IDisposable]) { $resp.Dispose() } }
                $xhrMatch = [regex]::Match($html, 'https://([a-z0-9]+\.test\.nextdns\.io)/', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
                if ($xhrMatch.Success) {
                    $nextDnsInfo = Invoke-RestMethod -Uri $xhrMatch.Groups[0].Value -Headers @{ "Accept" = "application/json" } -TimeoutSec 3 -ErrorAction Stop
                }
            } catch { $null = $_ }
        }
    }

    if ($nextDnsInfo -and $nextDnsInfo.status -eq "ok") {
        $protoColor = if ($nextDnsInfo.protocol -in @("DOH", "DOT", "DOQ")) { [ConsoleColor]::Green } else { [ConsoleColor]::Yellow }
        Write-Host ("  | NextDNS Durumu   : AKTIF ({0})" -f $nextDnsInfo.server) -ForegroundColor Green
        Write-Host ("  | Sifreli Protokol : {0}" -f $nextDnsInfo.protocol) -ForegroundColor $protoColor
        if ($nextDnsInfo.profile) {
            Write-Host ("  | Profil Kimligi   : {0}" -f $nextDnsInfo.profile) -ForegroundColor Cyan
        }
    } else {
        Write-Host "  | NextDNS Durumu   : Dogrudan bagli degil veya standart DNS aktif." -ForegroundColor Yellow
    }

    # 3. Canli Recursor Sizinti Sondalari (Akamai & Google Global Anycast Probes)
    Write-Host "`n  * Canli DNS recursor sunucu sizinti sondalari calistiriliyor..." -ForegroundColor DarkGray
    $uniqueIps = [System.Collections.Generic.HashSet[string]]::new()

    # Sonda 1: Google Authoritative Resolver Probe
    try {
        $probeGoogle = Resolve-DnsName -Name "o-o.myaddr.l.google.com" -Type TXT -ErrorAction Stop | Select-Object -ExpandProperty Strings
        foreach ($s in $probeGoogle) {
            if ($s -match "client-subnet" -or $s -match "ecs") { continue }
            if ($s -match "^([0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3})$") {
                $uniqueIps.Add($Matches[1]) | Out-Null
            }
        }
    } catch { $null = $_ }

    # Sonda 2: Akamai Authoritative Resolver Probe
    try {
        $probeAkamai = Resolve-DnsName -Name "whoami.ds.akahelp.net" -Type TXT -ErrorAction Stop | Select-Object -ExpandProperty Strings
        for ($i = 0; $i -lt $probeAkamai.Count; $i++) {
            if ($probeAkamai[$i] -eq "ns" -and ($i + 1) -lt $probeAkamai.Count) {
                $nsIp = $probeAkamai[$i + 1]
                if ($nsIp -match "^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$") {
                    $uniqueIps.Add($nsIp) | Out-Null
                }
            }
        }
    } catch { $null = $_ }

    # Sonda 3: Hizli dnsleaktest.com (2 sn sessiz deneme)
    try {
        $testId = [System.Guid]::NewGuid().ToString("N")
        $body = @{ identifiers = @($testId) } | ConvertTo-Json -Compress
        $init = Invoke-RestMethod -Uri "https://www.dnsleaktest.com/api/v1/identifiers" -Method Post -Body $body -ContentType "application/json" -TimeoutSec 2 -ErrorAction Stop
        if ($init) {
            $null = [System.Net.Dns]::GetHostAddresses("$testId.test.dnsleaktest.com")
            $qBody = @{ queries = @($testId) } | ConvertTo-Json -Compress
            $leakRes = Invoke-RestMethod -Uri "https://www.dnsleaktest.com/api/v1/servers-for-result" -Method Post -Body $qBody -ContentType "application/json" -TimeoutSec 3 -ErrorAction Stop
            if ($leakRes) {
                foreach ($srv in $leakRes) {
                    if ($srv.ip_address) { $uniqueIps.Add([string]$srv.ip_address) | Out-Null }
                }
            }
        }
    } catch {
        # Failover Sonda 3B: bash.ws DNS Leak API (macvk/dnsleaktest)
        try {
            $bashId = (Invoke-RestMethod -Uri "https://bash.ws/id" -TimeoutSec 4).Trim()
            if ($bashId) {
                1..6 | ForEach-Object { try { $null = [System.Net.Dns]::GetHostAddresses("$($_).$bashId.bash.ws") } catch { $null = $_ } }
                Start-Sleep -Milliseconds 300
                $bashData = Invoke-RestMethod -Uri "https://bash.ws/dnsleak/test/${bashId}?json" -TimeoutSec 5
                foreach ($item in $bashData) {
                    if ($item.type -eq 'dns' -and $item.ip) { $uniqueIps.Add([string]$item.ip) | Out-Null }
                }
            }
        } catch { $null = $_ }
    }

    if ($uniqueIps.Count -eq 0) {
        Write-Host "  [UYARI] Recursor sunucu sorgulanamadi; internet baglantinizi denetleyin." -ForegroundColor Yellow
        Write-Host "  ==========================================================================" -ForegroundColor Cyan
        Write-Host ""
        return
    }

    Write-Host ""
    Write-Host ("  {0,-18} {1,-30} {2}" -f "RECURSOR IP", "HOSTNAME (PTR)", "SAGLAYICI / DURUM") -ForegroundColor Gray
    Write-Host "  --------------------------------------------------------------------------" -ForegroundColor DarkGray

    $leakDetected = $false
    $knownSecureCount = 0

    foreach ($ip in $uniqueIps) {
        $ptr = try { [System.Net.Dns]::GetHostEntry($ip).HostName } catch { "PTR Kaydi Yok" }
        $provider = "Bilinmeyen Cozumleyici"
        $statusColor = [ConsoleColor]::White

        # DIKKAT: buraya "$nextDnsInfo.status -eq 'ok'" gibi IP'DEN BAGIMSIZ bir kosul
        # EKLEME. Oyle bir kosul listedeki HER cozumleyiciyi -- gercek bir ISS
        # recursor'unu bile -- NextDNS sayar. Olculdu: NextDNS aktifken
        # dns.ttnet.com.tr ve ns1.superonline.net dahil 3/3 girdi "NextDNS" olarak
        # siniflandi, knownSecureCount=3/3, leakDetected=False ve ekrana
        # "[GUVENLI / SIZINTI YOK]" yazildi -- yani GERCEK bir sizinti gizlendi.
        # Siniflandirma YALNIZCA bu girdinin kendi IP'sine / PTR'sine bakmalidir.
        if ($ptr -like "*nextdns*" -or $ip -in @("45.90.28.0", "45.90.30.0", "45.11.106.155")) {
            $provider = "NextDNS Anycast Resolver"
            $statusColor = [ConsoleColor]::Green
            $knownSecureCount++
        } elseif ($ptr -like "*cloudflare*" -or $ptr -like "*one.one*" -or $ip -in @("1.1.1.1", "1.0.0.1")) {
            $provider = "Cloudflare DNS Resolver"
            $statusColor = [ConsoleColor]::Green
            $knownSecureCount++
        } elseif ($ptr -like "*google*" -or $ip -in @("8.8.8.8", "8.8.4.4")) {
            $provider = "Google Public DNS"
            $statusColor = [ConsoleColor]::Cyan
            $knownSecureCount++
        } elseif ($ptr -like "*quad9*" -or $ip -in @("9.9.9.9", "149.112.112.112")) {
            $provider = "Quad9 Secure DNS"
            $statusColor = [ConsoleColor]::Green
            $knownSecureCount++
        } elseif ([regex]::IsMatch([string]$ptr, "ttnet|turktelekom|superonline|vodafone|turknet|sol\.net|kablonet", 'IgnoreCase, CultureInvariant')) {
            $provider = "YEREL ISS COZUMLEYICISI (SIZINTI)"
            $statusColor = [ConsoleColor]::Red
            $leakDetected = $true
        } else {
            try {
                $ipMeta = Invoke-RestMethod -Uri "https://ipinfo.io/$ip/json" -TimeoutSec 3 -ErrorAction Stop
                if ($ipMeta -and $ipMeta.org) {
                    $locTag = if ($ipMeta.city) { " ($($ipMeta.city), $($ipMeta.country))" } else { '' }
                    $provider = "{0}{1}" -f $ipMeta.org, $locTag
                    $statusColor = [ConsoleColor]::Cyan
                }
            } catch { $null = $_ }
        }

        Write-Host ("  {0,-18} {1,-30} {2}" -f $ip, $ptr, $provider) -ForegroundColor $statusColor
    }

    Write-Host "  --------------------------------------------------------------------------" -ForegroundColor DarkGray

    if ($leakDetected) {
        Write-Host "  [KRITIK SIZINTI] Yerel ISS recursor sunuculari tespit edildi! DNS sorgulariniz servis saglayiciniz tarafindan izlenebilir." -ForegroundColor Red
    } elseif ($knownSecureCount -eq $uniqueIps.Count) {
        # "sifreli" DEME: bu sonda sifrelemeyi HIC olcmez, yalnizca recursor'un KIM
        # oldugunu tespit eder. Sifreleme bilgisi sadece NextDNS teshisi yanit
        # verdiyse (protocol alani) bilinir; onun disinda iddia edilemez.
        Write-Host ("  [ISS SIZINTISI YOK] Tespit edilen {0} recursor'un tamami taninan genel cozumleyici; yerel ISS sunucusu gorulmedi." -f $uniqueIps.Count) -ForegroundColor Green
        if ($nextDnsInfo -and $nextDnsInfo.protocol) {
            Write-Host ("  [BILGI] NextDNS teshisine gore aktif protokol: {0} (yalnizca bu bacak icin olculdu)." -f $nextDnsInfo.protocol) -ForegroundColor DarkGray
        } else {
            Write-Host "  [BILGI] Sifreleme durumu bu sondayla OLCULMEDI." -ForegroundColor DarkGray
        }
    } else {
        Write-Host ("  [BILGI] {0} adet recursor sunucu tespit edildi." -f $uniqueIps.Count) -ForegroundColor Yellow
    }

    Write-Host "  ==========================================================================" -ForegroundColor Cyan
    Write-Host ""
}

function global:dnsleaktest { dnsleak @args }

function global:dns         { dnsleak @args }


function global:flushdns {
    [CmdletBinding()]
    param()
    try {
        Clear-DnsClientCache -ErrorAction Stop
        Write-Host "  [OK] DNS onbellegi temizlendi." -ForegroundColor Green
    } catch {
        # DnsClient modulu yoksa ya da cagri reddedilirse Windows'un kendi araci denenir
        $reason = $_.Exception.Message
        $null = ipconfig.exe /flushdns
        if ($LASTEXITCODE -eq 0) {
            Write-Host "  [OK] DNS onbellegi temizlendi (ipconfig /flushdns)." -ForegroundColor Green
        } else {
            Write-Warning "DNS onbellegi temizlenemedi: $reason"
        }
    }
}

function global:dns-temizle { flushdns }


function global:nextdns-durum {
    <#
    .SYNOPSIS
        Salt-okunur NextDNS canli DoH/DoT, CLI servisi, Windows DoH ve yerel kasa durum panosu.
    #>
    [CmdletBinding()]
    param(
        [switch]$Json,
        [ValidateRange(1, 30)]
        [int]$TimeoutSec = 6
    )

    if (-not $Json -and -not $global:ArsenikUiLoaded) {
        $uiPath = Join-Path $PSScriptRoot 'ui.ps1'
        if (Test-Path -LiteralPath $uiPath) { . $uiPath }
    }

    $ndInfo = $null
    try {
        $ndInfo = Invoke-RestMethod -Uri 'https://test.nextdns.io/' -Headers @{ Accept = 'application/json' } -TimeoutSec $TimeoutSec -ErrorAction Stop
    } catch { $null = $_ }

    $isOk = ($null -ne $ndInfo -and $ndInfo.status -eq 'ok')
    $cliCmd = Get-Command -Name 'nextdns' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $cliStatus = 'Kurulu degil'
    if ($cliCmd) {
        try {
            $rawCli = (& $cliCmd.Source status 2>&1 | Out-String).Trim()
            $cliStatus = if ($rawCli) { $rawCli } else { 'kurulu' }
        } catch { $cliStatus = 'durum okunamadi' }
    }

    $dohList = @()
    try {
        $dohList = @(Get-DnsClientDohServerAddress -ErrorAction SilentlyContinue | Where-Object { $_.AutoUpgrade -eq $true -and $_.DohTemplate -like '*nextdns.io*' })
    } catch { $null = $_ }

    $vaultPath = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'winutil\nextdns-config.json' } else { '' }
    $vaultPresent = $false
    $apiKeySaved = $false
    $vaultReadable = $false
    if ($vaultPath -and (Test-Path -LiteralPath $vaultPath -PathType Leaf)) {
        $vaultPresent = $true
        try {
            $meta = [IO.File]::ReadAllText($vaultPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
            $apiKeySaved = ($null -ne $meta.PSObject.Properties['ApiKeyProtected'] -and -not [string]::IsNullOrWhiteSpace([string]$meta.ApiKeyProtected))
            $vaultReadable = $true
        } catch { $null = $_ }
    }

    if ($Json) {
        $ndObj = [ordered]@{
            Status          = if ($isOk) { 'ok' } else { 'unreachable' }
            Protocol        = if ($isOk) { [string]$ndInfo.protocol } else { $null }
            Server          = if ($isOk) { [string]$ndInfo.server } else { $null }
            Anycast         = if ($isOk) { [bool]$ndInfo.anycast } else { $null }
            ClientName      = if ($isOk -and $ndInfo.clientName) { [string]$ndInfo.clientName } else { $null }
            DeviceName      = if ($isOk -and $ndInfo.deviceName) { [string]$ndInfo.deviceName } else { $null }
            CliStatus       = $cliStatus
            WindowsDohCount = $dohList.Count
            VaultPresent    = $vaultPresent
            ApiKeySaved     = $apiKeySaved
        }
        return ($ndObj | ConvertTo-Json -Depth 3)
    }

    Write-ArsenikBanner -Title 'NEXTDNS DURUM | Canli DoH / CLI / Kasa' -Accent 'Cyan'

    Write-ArsenikSection -Title 'CANLI BAGLANTI (test.nextdns.io)' -Accent 'Blue'
    if ($isOk) {
        $protoOk = ($ndInfo.protocol -in @('DOH', 'DOT', 'DOQ'))
        Write-ArsenikKV -Key 'Durum'      -Value 'AKTIF (ok)' -ValueColor 'Green'
        Write-ArsenikKV -Key 'Protokol'   -Value ([string]$ndInfo.protocol) -ValueColor $(if ($protoOk) { 'Green' } else { 'Amber' })
        Write-ArsenikKV -Key 'Sunucu/PoP' -Value ("{0} (Anycast: {1})" -f $ndInfo.server, $ndInfo.anycast) -ValueColor 'Cyan'
        if ($ndInfo.clientName) { Write-ArsenikKV -Key 'Istemci' -Value ([string]$ndInfo.clientName) -ValueColor 'Text' }
        if ($ndInfo.deviceName) { Write-ArsenikKV -Key 'Cihaz'   -Value ([string]$ndInfo.deviceName) -ValueColor 'Text' }
    } else {
        Write-ArsenikKV -Key 'Durum' -Value 'ERISILEMEDI veya NextDNS aktif degil' -ValueColor 'Amber'
    }
    Write-ArsenikSectionEnd

    Write-ArsenikSection -Title 'NEXTDNS CLI & WINDOWS DOH' -Accent 'Purple'
    Write-ArsenikKV -Key 'NextDNS CLI' -Value $cliStatus -ValueColor $(if ($cliStatus -eq 'running') { 'Green' } elseif ($cliCmd) { 'Amber' } else { 'Muted' })
    Write-ArsenikKV -Key 'Windows DoH' -Value ("{0} aktif NextDNS sablonu" -f $dohList.Count) -ValueColor $(if ($dohList.Count -gt 0) { 'Green' } else { 'Amber' })

    if ($vaultPresent) {
        if ($vaultReadable) {
            Write-ArsenikKV -Key 'Yerel DPAPI Kasa' -Value ("Mevcut (API Anahtari: {0})" -f $(if ($apiKeySaved) { 'Sifreli Kayitli' } else { 'Yok' })) -ValueColor 'Green'
        } else {
            Write-ArsenikKV -Key 'Yerel DPAPI Kasa' -Value 'Okunamadi' -ValueColor 'Amber'
        }
    } else {
        Write-ArsenikKV -Key 'Yerel DPAPI Kasa' -Value 'Bulunamadi' -ValueColor 'Muted'
    }
    Write-ArsenikSectionEnd
    Write-Host ''
}
