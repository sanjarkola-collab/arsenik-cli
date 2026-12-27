# ==============================================================================
#  ARSENIK CLI - NETWORK / DNS & NEXTDNS
# ==============================================================================

function global:ConvertTo-ArsenikDnsWireQuery {
    [CmdletBinding()]
    [OutputType([byte[]])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Domain,
        [ValidateSet(1, 28)]
        [int]$QueryType = 1
    )

    $clean = $Domain.Trim().TrimEnd('.')
    if ([string]::IsNullOrWhiteSpace($clean) -or $clean.IndexOfAny([char[]]@(' ', "`t", "`r", "`n")) -ge 0) {
        throw "Gecersiz alan adi: $Domain"
    }
    $ascii = [System.Globalization.IdnMapping]::new().GetAscii($clean)
    if ([string]::IsNullOrWhiteSpace($ascii) -or $ascii.Length -gt 253) {
        throw "Gecersiz alan adi uzunlugu: $Domain"
    }
    $labels = @($ascii -split '\.')
    $ms = [System.IO.MemoryStream]::new()
    try {
        # RFC 1035 / RFC 8484 header: ID=0x0000, RD=1 (0x0100), QDCOUNT=1
        $ms.Write([byte[]]@(0x00, 0x00, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00), 0, 12)
        foreach ($lbl in $labels) {
            if ([string]::IsNullOrEmpty($lbl)) { throw "Bos DNS etiketi: $Domain" }
            $lblBytes = [System.Text.Encoding]::ASCII.GetBytes($lbl)
            if ($lblBytes.Length -lt 1 -or $lblBytes.Length -gt 63) {
                throw "Gecersiz DNS etiket uzunlugu ($($lblBytes.Length)): $lbl"
            }
            $ms.WriteByte([byte]$lblBytes.Length)
            $ms.Write($lblBytes, 0, $lblBytes.Length)
        }
        $ms.WriteByte(0x00)
        $ms.Write([byte[]]@([byte](($QueryType -shr 8) -band 0xFF), [byte]($QueryType -band 0xFF), 0x00, 0x01), 0, 4)
        return (, $ms.ToArray())
    } finally {
        $ms.Dispose()
    }
}

function global:ConvertFrom-ArsenikDnsWireResponse {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]
        [byte[]]$Bytes
    )

    if ($null -eq $Bytes -or $Bytes.Length -lt 12) { return $null }
    if (($Bytes[2] -band 0x80) -eq 0) { return $null }
    $rcode = $Bytes[3] -band 0x0F
    if ($rcode -ne 0) { return $null }

    $qdCount = ([int]$Bytes[4] -shl 8) -bor [int]$Bytes[5]
    $anCount = ([int]$Bytes[6] -shl 8) -bor [int]$Bytes[7]
    if ($anCount -le 0) { return $null }

    $skipName = {
        param([byte[]]$Buf, [int]$Pos)
        $len = $Buf.Length
        $steps = 0
        while ($Pos -lt $len -and $steps -lt 128) {
            $steps++
            $b = $Buf[$Pos]
            if ($b -eq 0) { return ($Pos + 1) }
            if (($b -band 0xC0) -eq 0xC0) {
                if (($Pos + 2) -gt $len) { return -1 }
                return ($Pos + 2)
            }
            if (($b -band 0xC0) -ne 0) { return -1 }
            $Pos += 1 + $b
            if ($Pos -gt $len) { return -1 }
        }
        return -1
    }

    $pos = 12
    for ($q = 0; $q -lt $qdCount; $q++) {
        $pos = & $skipName $Bytes $pos
        if ($pos -lt 0 -or ($pos + 4) -gt $Bytes.Length) { return $null }
        $pos += 4
    }

    $ipv4 = $null
    $ipv6 = $null
    for ($a = 0; $a -lt $anCount; $a++) {
        $pos = & $skipName $Bytes $pos
        if ($pos -lt 0 -or ($pos + 10) -gt $Bytes.Length) { break }
        $rType = ([int]$Bytes[$pos] -shl 8) -bor [int]$Bytes[$pos + 1]
        $rClass = ([int]$Bytes[$pos + 2] -shl 8) -bor [int]$Bytes[$pos + 3]
        $rdLen = ([int]$Bytes[$pos + 8] -shl 8) -bor [int]$Bytes[$pos + 9]
        $pos += 10
        if ($rdLen -lt 0 -or ($pos + $rdLen) -gt $Bytes.Length) { break }
        if ($rClass -eq 1 -and $rType -eq 1 -and $rdLen -eq 4 -and -not $ipv4) {
            $addrBytes = [byte[]]::new(4)
            [Array]::Copy($Bytes, $pos, $addrBytes, 0, 4)
            $ipv4 = ([System.Net.IPAddress]::new($addrBytes)).IPAddressToString
        } elseif ($rClass -eq 1 -and $rType -eq 28 -and $rdLen -eq 16 -and -not $ipv6) {
            $addrBytes = [byte[]]::new(16)
            [Array]::Copy($Bytes, $pos, $addrBytes, 0, 16)
            $ipv6 = ([System.Net.IPAddress]::new($addrBytes)).IPAddressToString
        }
        $pos += $rdLen
    }

    if ($ipv4) { return $ipv4 }
    return $ipv6
}

function global:Invoke-ArsenikDotQuery {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerHost,
        [Parameter(Mandatory = $true)]
        [byte[]]$WireQuery,
        [ValidateRange(500, 15000)]
        [int]$TimeoutMs = 4000
    )

    $tcp = [System.Net.Sockets.TcpClient]::new()
    try {
        $connTask = $tcp.ConnectAsync($ServerHost, 853)
        if (-not $connTask.Wait($TimeoutMs)) {
            $null = $connTask.ContinueWith([Action[System.Threading.Tasks.Task]]{ param($t) $null = $t.Exception }, [System.Threading.Tasks.TaskContinuationOptions]::OnlyOnFaulted)
            throw "DoT baglanti zaman asimi ($ServerHost`:853)"
        }
        $tcp.ReceiveTimeout = $TimeoutMs
        $tcp.SendTimeout = $TimeoutMs
        $ssl = [System.Net.Security.SslStream]::new($tcp.GetStream(), $false)
        try {
            $sslProto = [System.Security.Authentication.SslProtocols]::Tls12
            if ([Enum]::IsDefined([System.Security.Authentication.SslProtocols], 'Tls13')) {
                $sslProto = $sslProto -bor ([System.Security.Authentication.SslProtocols]'Tls13')
            }
            $authTask = $ssl.AuthenticateAsClientAsync($ServerHost, $null, $sslProto, $false)
            if (-not $authTask.Wait($TimeoutMs)) {
                $null = $authTask.ContinueWith([Action[System.Threading.Tasks.Task]]{ param($t) $null = $t.Exception }, [System.Threading.Tasks.TaskContinuationOptions]::OnlyOnFaulted)
                throw "DoT TLS el sikisma zaman asimi ($ServerHost`:853)"
            }
            $pkt = [byte[]]::new(2 + $WireQuery.Length)
            $pkt[0] = [byte](($WireQuery.Length -shr 8) -band 0xFF)
            $pkt[1] = [byte]($WireQuery.Length -band 0xFF)
            [Array]::Copy($WireQuery, 0, $pkt, 2, $WireQuery.Length)
            $ssl.Write($pkt, 0, $pkt.Length)
            $ssl.Flush()

            $hdr = [byte[]]::new(2)
            $read = 0
            while ($read -lt 2) {
                $n = $ssl.Read($hdr, $read, 2 - $read)
                if ($n -le 0) { throw "DoT yanit basligi kesildi ($ServerHost)" }
                $read += $n
            }
            $respLen = ([int]$hdr[0] -shl 8) -bor [int]$hdr[1]
            if ($respLen -lt 12 -or $respLen -gt 65535) {
                throw "Gecersiz DoT yanit uzunlugu ($respLen)"
            }
            $respBuf = [byte[]]::new($respLen)
            $read = 0
            while ($read -lt $respLen) {
                $n = $ssl.Read($respBuf, $read, $respLen - $read)
                if ($n -le 0) { throw "DoT yanit govdesi kesildi ($ServerHost)" }
                $read += $n
            }
            return (ConvertFrom-ArsenikDnsWireResponse -Bytes $respBuf)
        } finally {
            $ssl.Dispose()
        }
    } finally {
        $tcp.Dispose()
    }
}

function global:dnstest {
    [CmdletBinding()]
    param(
        [string]$Domain = 'google.com',
        [string]$NextDnsProfileId = ''
    )

    $Domain = if ($null -eq $Domain) { '' } else { $Domain.Trim() }
    $lookupDomain = $Domain.TrimEnd('.')
    Write-ArsenikBanner -Title ("DNS & DoH COZUMLEME TESTI ($Domain)") -Accent 'Cyan'

    $nextDnsProfile = $NextDnsProfileId
    if ([string]::IsNullOrWhiteSpace($nextDnsProfile)) { $nextDnsProfile = $env:NEXTDNS_PROFILE_ID }
    if ([string]::IsNullOrWhiteSpace($nextDnsProfile)) { $nextDnsProfile = $env:KAANUTIL_NEXTDNS_PROFILE_ID }
    if ([string]::IsNullOrWhiteSpace($nextDnsProfile) -and -not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        try {
            $ndVault = Join-Path $env:LOCALAPPDATA 'winutil\nextdns-config.json'
            if (Test-Path -LiteralPath $ndVault -PathType Leaf) {
                $ndMeta = [IO.File]::ReadAllText($ndVault, [Text.Encoding]::UTF8) | ConvertFrom-Json
                if ($ndMeta -and $ndMeta.ProfileId) { $nextDnsProfile = [string]$ndMeta.ProfileId }
            }
        } catch { $null = $_ }
    }
    $cleanNextDnsProfile = if (-not [string]::IsNullOrWhiteSpace($nextDnsProfile)) { $nextDnsProfile.Trim().Trim('/') } else { '' }
    $nextDnsPath = if (-not [string]::IsNullOrWhiteSpace($cleanNextDnsProfile)) { "${cleanNextDnsProfile}/dns-query" } else { 'dns-query' }

    $wireQueryA = $null
    $dnsParamA = $null
    $wireQueryAAAA = $null
    $dnsParamAAAA = $null
    try {
        $wireQueryA = ConvertTo-ArsenikDnsWireQuery -Domain $Domain -QueryType 1
        $dnsParamA = [Convert]::ToBase64String($wireQueryA).TrimEnd('=').Replace('+', '-').Replace('/', '_')
        $wireQueryAAAA = ConvertTo-ArsenikDnsWireQuery -Domain $Domain -QueryType 28
        $dnsParamAAAA = [Convert]::ToBase64String($wireQueryAAAA).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    } catch {
        Write-KaanProfileTrace -Scope 'DnsBench' -Message "DNS wire sorgusu olusturulamadi ($Domain): $($_.Exception.Message)"
        Write-ArsenikKV -Key 'Hata' -Value $_.Exception.Message -ValueColor 'Red'
        Write-Host ''
        return
    }

    $supportsHttp2 = [bool]('System.Net.Http.SocketsHttpHandler' -as [type])
    $dohEndpoints = @(
        @{ Name = 'Mevcut Sistem DNS'; Type = 'System' }
        @{ Name = 'NextDNS (DoH)';     Url  = "https://dns.nextdns.io/${nextDnsPath}"; DotHost = 'dns.nextdns.io'; RequiresHttp2 = $false }
        @{ Name = 'Cloudflare DoH';    Url  = 'https://cloudflare-dns.com/dns-query';  DotHost = 'cloudflare-dns.com'; RequiresHttp2 = $false }
        @{ Name = 'Google DoH';        Url  = 'https://dns.google/dns-query';          DotHost = 'dns.google'; RequiresHttp2 = $false }
        @{ Name = $(if ($supportsHttp2) { 'Quad9 DoH' } else { 'Quad9 DoH (DoT)' }); Url = 'https://dns.quad9.net/dns-query'; DotHost = 'dns.quad9.net'; RequiresHttp2 = $true }
        @{ Name = 'AdGuard DoH';       Url  = 'https://dns.adguard-dns.com/dns-query'; DotHost = 'dns.adguard-dns.com'; RequiresHttp2 = $false }
    )

    $dohClient = $null
    if (Get-Command -Name 'New-ArsenikHttpClient' -CommandType Function -ErrorAction SilentlyContinue) {
        $dohClient = New-ArsenikHttpClient -TimeoutSec 4 -PreferHttp2
    } else {
        try { Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue } catch { $null = $_ }
        if ('System.Net.Http.HttpClient' -as [type]) {
            try {
                [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
            } catch { $null = $_ }
            $dohClient = [System.Net.Http.HttpClient]::new()
            $dohClient.Timeout = [TimeSpan]::FromSeconds(4)
        }
    }

    $sendWireDoh = {
        param($Client, [hashtable]$Endpoint, [byte[]]$WireBytes, [string]$B64Param)
        if ($Endpoint.RequiresHttp2 -and -not $supportsHttp2 -and -not [string]::IsNullOrWhiteSpace($Endpoint.DotHost)) {
            # .NET Framework 4.8 (WinPS 5.1) lacks HTTP/2; Quad9 DoH requires HTTP/2 (returns 505 on HTTP/1.1),
            # so query Quad9 over RFC 7858 DNS-over-TLS (port 853) using the same RFC 1035 wire query.
            return [pscustomobject]@{
                Ok = $true
                Ip = (Invoke-ArsenikDotQuery -ServerHost $Endpoint.DotHost -WireQuery $WireBytes -TimeoutMs 4000)
            }
        }
        if (-not $Client) { return [pscustomobject]@{ Ok = $false; Ip = $null } }
        $reqUrl = "$($Endpoint.Url)?dns=$B64Param"
        $req = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, $reqUrl)
        try {
            if ($null -ne $Client.PSObject.Properties['DefaultRequestVersion'] -and $null -ne $Client.DefaultRequestVersion) {
                $req.Version = $Client.DefaultRequestVersion
            }
            if ($null -ne $Client.PSObject.Properties['DefaultVersionPolicy'] -and $null -ne $Client.DefaultVersionPolicy) {
                $req.VersionPolicy = $Client.DefaultVersionPolicy
            }
            $null = $req.Headers.TryAddWithoutValidation('Accept', 'application/dns-message')
            $resp = $Client.SendAsync($req).GetAwaiter().GetResult()
            try {
                if ($resp.IsSuccessStatusCode) {
                    $respBytes = $resp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
                    return [pscustomobject]@{
                        Ok = $true
                        Ip = (ConvertFrom-ArsenikDnsWireResponse -Bytes $respBytes)
                    }
                } elseif ([int]$resp.StatusCode -eq 505 -and -not [string]::IsNullOrWhiteSpace($Endpoint.DotHost)) {
                    return [pscustomobject]@{
                        Ok = $true
                        Ip = (Invoke-ArsenikDotQuery -ServerHost $Endpoint.DotHost -WireQuery $WireBytes -TimeoutMs 4000)
                    }
                } else {
                    Write-KaanProfileTrace -Scope 'DnsBench' -Message "DoH HTTP $([int]$resp.StatusCode) ($($Endpoint.Name) / $Domain)"
                    return [pscustomobject]@{ Ok = $false; Ip = $null }
                }
            } finally {
                if ($resp) { $resp.Dispose() }
            }
        } finally {
            $req.Dispose()
        }
    }

    $fastestName = $null
    $fastestMs = 999999.0
    try {
        foreach ($ep in $dohEndpoints) {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $ipStr = 'Cozulemedi'
            try {
                if ($ep.ContainsKey('Type') -and $ep['Type'] -eq 'System') {
                    $addrs = [System.Net.Dns]::GetHostAddresses($lookupDomain)
                    if ($addrs -and $addrs.Count -gt 0) { $ipStr = $addrs[0].IPAddressToString }
                } else {
                    $qRes = & $sendWireDoh $dohClient $ep $wireQueryA $dnsParamA
                    if ($qRes -and -not [string]::IsNullOrWhiteSpace($qRes.Ip)) {
                        $ipStr = $qRes.Ip
                    } elseif ($qRes -and $qRes.Ok -and $wireQueryAAAA) {
                        $qRes6 = & $sendWireDoh $dohClient $ep $wireQueryAAAA $dnsParamAAAA
                        if ($qRes6 -and -not [string]::IsNullOrWhiteSpace($qRes6.Ip)) {
                            $ipStr = $qRes6.Ip
                        }
                    }
                }
            } catch {
                Write-KaanProfileTrace -Scope 'DnsBench' -Message "Cozumleyici yanit vermedi ($($ep.Name) / $Domain): $($_.Exception.Message)"
            }
            $sw.Stop()
            $ms = [math]::Round($sw.Elapsed.TotalMilliseconds, 1)
            $isOk = ($ipStr -ne 'Cozulemedi')
            if ($isOk -and $ms -lt $fastestMs) { $fastestMs = $ms; $fastestName = $ep.Name }
            Write-ArsenikKV -Key $ep.Name -Value ("{0,-18} ({1} ms)" -f $ipStr, $ms) -ValueColor $(if ($isOk) { 'Green' } else { 'Red' })
        }
    } finally {
        if ($dohClient) { $dohClient.Dispose() }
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
