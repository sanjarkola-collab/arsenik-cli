# ==============================================================================
#  ARSENIK CLI - NETWORK / DNS & NEXTDNS
# ==============================================================================

[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name kept for backward compatibility.')]
param()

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
            if (-not ('ArsenikTaskFaultObserver' -as [type])) {
                Add-Type -TypeDefinition 'using System.Threading.Tasks; public static class ArsenikTaskFaultObserver { public static void Observe(Task task) { if (task != null) { task.ContinueWith(delegate(Task t) { var ignored = t.Exception; if (ignored != null) { } }, TaskContinuationOptions.OnlyOnFaulted); } } }' -ErrorAction SilentlyContinue
            }
            if ('ArsenikTaskFaultObserver' -as [type]) { [ArsenikTaskFaultObserver]::Observe($connTask) }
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
                if (-not ('ArsenikTaskFaultObserver' -as [type])) {
                    Add-Type -TypeDefinition 'using System.Threading.Tasks; public static class ArsenikTaskFaultObserver { public static void Observe(Task task) { if (task != null) { task.ContinueWith(delegate(Task t) { var ignored = t.Exception; if (ignored != null) { } }, TaskContinuationOptions.OnlyOnFaulted); } } }' -ErrorAction SilentlyContinue
                }
                if ('ArsenikTaskFaultObserver' -as [type]) { [ArsenikTaskFaultObserver]::Observe($authTask) }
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
        [string]$NextDnsProfileId = '',
        [switch]$Json
    )

    $Domain = if ($null -eq $Domain) { '' } else { $Domain.Trim() }
    $lookupDomain = $Domain.TrimEnd('.')
    if (-not $Json) {
        Write-ArsenikBanner -Title ("DNS & DoH COZUMLEME TESTI ($Domain)") -Accent 'Cyan'
    }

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
        if ($Json) {
            return ([ordered]@{
                TimestampUtc = [DateTime]::UtcNow.ToString('o')
                Hostname     = $Domain
                Count        = 0
                Fastest      = $null
                Error        = $_.Exception.Message
                Results      = @()
            } | ConvertTo-Json -Depth 5)
        }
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
    $jsonRows = [System.Collections.Generic.List[object]]::new()
    try {
        foreach ($ep in $dohEndpoints) {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $ipStr = 'Cozulemedi'
            $errMsg = $null
            $protoLabel = if ($ep.ContainsKey('Type') -and $ep['Type'] -eq 'System') {
                'System'
            } elseif ($ep.RequiresHttp2 -and -not $supportsHttp2) {
                'DoT'
            } else {
                'DoH'
            }
            $serverLabel = if ($ep.ContainsKey('Url')) { [string]$ep['Url'] } else { 'OS-Resolver' }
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
                $errMsg = $_.Exception.Message
                Write-KaanProfileTrace -Scope 'DnsBench' -Message "Cozumleyici yanit vermedi ($($ep.Name) / $Domain): $($_.Exception.Message)"
            }
            $sw.Stop()
            $ms = [math]::Round($sw.Elapsed.TotalMilliseconds, 1)
            $isOk = ($ipStr -ne 'Cozulemedi')
            if ($isOk -and $ms -lt $fastestMs) { $fastestMs = $ms; $fastestName = $ep.Name }
            $jsonRows.Add([pscustomobject]@{
                Provider   = [string]$ep.Name
                Protocol   = $protoLabel
                Server     = $serverLabel
                LatencyMs  = $ms
                Status     = if ($isOk) { 'Ok' } else { 'Failed' }
                ResolvedIp = if ($isOk) { $ipStr } else { $null }
                Error      = $errMsg
            })
            if (-not $Json) {
                Write-ArsenikKV -Key $ep.Name -Value ("{0,-18} ({1} ms)" -f $ipStr, $ms) -ValueColor $(if ($isOk) { 'Green' } else { 'Red' })
            }
        }
    } finally {
        if ($dohClient) { $dohClient.Dispose() }
    }
    if ($Json) {
        $fastestObj = if ($fastestName) { [ordered]@{ Provider = $fastestName; LatencyMs = $fastestMs } } else { $null }
        return ([ordered]@{
            TimestampUtc = [DateTime]::UtcNow.ToString('o')
            Hostname     = $Domain
            Count        = $jsonRows.Count
            Fastest      = $fastestObj
            Results      = @($jsonRows)
        } | ConvertTo-Json -Depth 5)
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
        DNS recursor sizintilarini, NextDNS DoH sifreleme durumunu ve aktif cozumleyicileri test eder (-Json destekli).
    #>
    [CmdletBinding()]
    param(
        [switch]$Json,
        [ValidateRange(1, 30)]
        [int]$TimeoutSec = 4
    )

    $getProp = {
        param($Obj, [string]$Name, $Default = $null)
        if ($null -eq $Obj) { return $Default }
        if ($Obj -is [System.Collections.IDictionary]) {
            if ($Obj.Contains($Name)) { return $Obj[$Name] }
            return $Default
        }
        $p = $Obj.PSObject.Properties[$Name]
        if ($null -ne $p) { return $p.Value }
        return $Default
    }

    $tryAddIp = {
        param([System.Collections.Generic.HashSet[string]]$Set, [string]$Candidate)
        if ([string]::IsNullOrWhiteSpace($Candidate)) { return }
        $trimmed = $Candidate.Trim().Trim('"')
        $parsedIp = $null
        if ([System.Net.IPAddress]::TryParse($trimmed, [ref]$parsedIp)) {
            $null = $Set.Add($parsedIp.IPAddressToString)
        }
    }

    if (-not $Json) {
        Write-ArsenikBanner -Title 'DNSLEAK | DNS Sizinti ve Recursor Denetimi' -Accent 'Cyan'
        Write-Host "  * Ag bagdastiricisi DNS ayarlari inceleniyor..." -ForegroundColor DarkGray
    }

    # 1. Yerel Ag Bagdastiricisi DNS Yapilandirmasi
    $adapterDns = [System.Collections.Generic.List[object]]::new()
    try {
        foreach ($nicDns in @(Get-DnsClientServerAddress -ErrorAction SilentlyContinue)) {
            if ($null -eq $nicDns) { continue }
            $alias = [string](& $getProp $nicDns 'InterfaceAlias' '')
            if ([string]::IsNullOrWhiteSpace($alias) -or [regex]::IsMatch($alias, 'Loopback|Default Switch', 'IgnoreCase, CultureInvariant')) { continue }
            $rawServers = @(& $getProp $nicDns 'ServerAddresses' @())
            $filteredServers = @($rawServers | Where-Object { $_ -and ([string]$_ -notmatch '^fec0:') -and ([string]$_ -notmatch '^fe80:') })
            if ($filteredServers.Count -gt 0) {
                $adapterDns.Add([pscustomobject]@{ Interface = $alias; Servers = $filteredServers })
                if (-not $Json) {
                    Write-Host ("  | {0,-18} : {1}" -f $alias, ($filteredServers -join ', ')) -ForegroundColor Gray
                }
            }
        }
    } catch { $null = $_ }

    # 2. NextDNS Dogrudan Teshis & DoH Denetimi
    if (-not $Json) {
        Write-Host "`n  * NextDNS DoH / Sifreli DNS durumu teshis ediliyor..." -ForegroundColor DarkGray
    }
    $nextDnsInfo = $null
    try {
        $nextDnsInfo = Invoke-RestMethod -Uri 'https://test.nextdns.io' -TimeoutSec $TimeoutSec -Headers @{ 'Accept' = 'application/json' } -ErrorAction Stop
    } catch { $nextDnsInfo = $null }
    if ($null -eq $nextDnsInfo -or $null -eq (& $getProp $nextDnsInfo 'status' $null)) {
        try {
            $resp = Invoke-WebRequest -Uri 'https://test.nextdns.io' -UseBasicParsing -TimeoutSec ([math]::Min($TimeoutSec, 4)) -ErrorAction Stop
            try { $html = if ($resp) { [string]$resp.Content } else { '' } } finally {
                if ($resp -is [IDisposable]) { $resp.Dispose() }
                elseif ($resp -and $null -ne $resp.PSObject.Properties['BaseResponse'] -and $resp.BaseResponse -is [IDisposable]) { $resp.BaseResponse.Dispose() }
            }
            $xhrMatch = [regex]::Match($html, 'https://([a-z0-9]+\.test\.nextdns\.io)/', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
            if ($xhrMatch.Success) {
                $nextDnsInfo = Invoke-RestMethod -Uri $xhrMatch.Groups[0].Value -Headers @{ 'Accept' = 'application/json' } -TimeoutSec ([math]::Min($TimeoutSec, 4)) -ErrorAction Stop
            }
        } catch { $nextDnsInfo = $null }
    }
    if (($null -eq $nextDnsInfo -or $null -eq (& $getProp $nextDnsInfo 'status' $null)) -and (Get-Command 'curl.exe' -ErrorAction SilentlyContinue)) {
        $hadCurlExit = Test-Path -LiteralPath 'Variable:\global:LASTEXITCODE'
        $prevCurlExit = if ($hadCurlExit) { $global:LASTEXITCODE } else { $null }
        try {
            $global:LASTEXITCODE = 0
            $curlRaw = & curl.exe -sL -m $TimeoutSec -H 'Accept: application/json' 'https://test.nextdns.io' 2>$null
            if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace(($curlRaw | Out-String))) {
                $nextDnsInfo = ($curlRaw | Out-String) | ConvertFrom-Json -ErrorAction Stop
            }
        } catch { $nextDnsInfo = $null } finally {
            if ($hadCurlExit) { $global:LASTEXITCODE = $prevCurlExit } else { Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore }
        }
    }

    $ndStatus   = [string](& $getProp $nextDnsInfo 'status' '')
    $ndServer   = [string](& $getProp $nextDnsInfo 'server' '')
    $ndProtocol = [string](& $getProp $nextDnsInfo 'protocol' '')
    $ndProfile  = [string](& $getProp $nextDnsInfo 'profile' '')
    $nextDnsActive = ([string]::Equals($ndStatus, 'ok', [StringComparison]::OrdinalIgnoreCase))

    if (-not $Json) {
        if ($nextDnsActive) {
            $protoColor = if ($ndProtocol -in @('DOH', 'DOT', 'DOQ')) { [ConsoleColor]::Green } else { [ConsoleColor]::Yellow }
            Write-Host ("  | NextDNS Durumu   : AKTIF ({0})" -f $(if ($ndServer) { $ndServer } else { '--' })) -ForegroundColor Green
            Write-Host ("  | Sifreli Protokol : {0}" -f $(if ($ndProtocol) { $ndProtocol } else { '--' })) -ForegroundColor $protoColor
            if (-not [string]::IsNullOrWhiteSpace($ndProfile)) {
                Write-Host ("  | Profil Kimligi   : {0}" -f $ndProfile) -ForegroundColor Cyan
            }
        } else {
            Write-Host '  | NextDNS Durumu   : Dogrudan bagli degil veya standart DNS aktif.' -ForegroundColor Yellow
        }
        Write-Host "`n  * Canli DNS recursor sunucu sizinti sondalari calistiriliyor..." -ForegroundColor DarkGray
    }

    # 3. Canli Recursor Sizinti Sondalari (Akamai & Google Global Anycast Probes)
    $uniqueIps = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

    # Sonda 1: Google Authoritative Resolver Probe (IPv4 & IPv6)
    try {
        $probeGoogleRecords = @(Resolve-DnsName -Name 'o-o.myaddr.l.google.com' -Type TXT -ErrorAction Stop)
        foreach ($rec in $probeGoogleRecords) {
            foreach ($s in @(& $getProp $rec 'Strings' @())) {
                $strVal = [string]$s
                if ([regex]::IsMatch($strVal, 'client-subnet|ecs', 'IgnoreCase, CultureInvariant')) { continue }
                & $tryAddIp $uniqueIps $strVal
            }
        }
    } catch { $null = $_ }

    # Sonda 2: Akamai Authoritative Resolver Probe (IPv4 & IPv6)
    try {
        $probeAkamaiRecords = @(Resolve-DnsName -Name 'whoami.ds.akahelp.net' -Type TXT -ErrorAction Stop)
        $akamaiStrings = [System.Collections.Generic.List[string]]::new()
        foreach ($rec in $probeAkamaiRecords) {
            foreach ($s in @(& $getProp $rec 'Strings' @())) {
                $akamaiStrings.Add([string]$s)
            }
        }
        for ($i = 0; $i -lt $akamaiStrings.Count; $i++) {
            if ([string]::Equals($akamaiStrings[$i], 'ns', [StringComparison]::OrdinalIgnoreCase) -and ($i + 1) -lt $akamaiStrings.Count) {
                & $tryAddIp $uniqueIps $akamaiStrings[$i + 1]
            }
        }
    } catch { $null = $_ }

    # Sonda 3: Hizli dnsleaktest.com (sessiz deneme + bash.ws yedegi)
    try {
        $testId = [System.Guid]::NewGuid().ToString('N')
        $body = @{ identifiers = @($testId) } | ConvertTo-Json -Compress -Depth 4
        $init = Invoke-RestMethod -Uri 'https://www.dnsleaktest.com/api/v1/identifiers' -Method Post -Body $body -ContentType 'application/json' -TimeoutSec ([math]::Min($TimeoutSec, 3)) -ErrorAction Stop
        if ($init) {
            try { $null = [System.Net.Dns]::GetHostAddresses("$testId.test.dnsleaktest.com") } catch { $null = $_ }
            $qBody = @{ queries = @($testId) } | ConvertTo-Json -Compress -Depth 4
            $leakRes = Invoke-RestMethod -Uri 'https://www.dnsleaktest.com/api/v1/servers-for-result' -Method Post -Body $qBody -ContentType 'application/json' -TimeoutSec $TimeoutSec -ErrorAction Stop
            foreach ($srv in @($leakRes)) {
                $ipVal = [string](& $getProp $srv 'ip_address' '')
                & $tryAddIp $uniqueIps $ipVal
            }
        }
    } catch {
        # Failover Sonda 3B: bash.ws DNS Leak API (macvk/dnsleaktest)
        try {
            $bashRaw = Invoke-RestMethod -Uri 'https://bash.ws/id' -TimeoutSec $TimeoutSec -ErrorAction Stop
            $bashId = if ($null -ne $bashRaw) { ([string]$bashRaw).Trim() } else { '' }
            if ($bashId -cmatch '^[A-Za-z0-9_-]{1,64}$') {
                1..6 | ForEach-Object { try { $null = [System.Net.Dns]::GetHostAddresses("$($_).$bashId.bash.ws") } catch { $null = $_ } }
                Start-Sleep -Milliseconds 300
                $bashData = Invoke-RestMethod -Uri "https://bash.ws/dnsleak/test/${bashId}?json" -TimeoutSec ([math]::Max($TimeoutSec, 5)) -ErrorAction Stop
                foreach ($item in @($bashData)) {
                    $iType = [string](& $getProp $item 'type' '')
                    $iIp   = [string](& $getProp $item 'ip' '')
                    if ([string]::Equals($iType, 'dns', [StringComparison]::OrdinalIgnoreCase)) {
                        & $tryAddIp $uniqueIps $iIp
                    }
                }
            }
        } catch { $null = $_ }
    }

    if ($uniqueIps.Count -eq 0) {
        if ($Json) {
            return ([ordered]@{
                AdapterDns       = @($adapterDns)
                NextDns          = [ordered]@{ Active = $nextDnsActive; Server = $ndServer; Protocol = $ndProtocol; Profile = $ndProfile }
                Recursors        = @()
                LeakDetected     = $false
                KnownPublicCount = 0
                TotalRecursors   = 0
                Verdict          = 'UNREACHABLE'
            } | ConvertTo-Json -Depth 5)
        }
        Write-Host '  [UYARI] Recursor sunucu sorgulanamadi; internet baglantinizi denetleyin.' -ForegroundColor Yellow
        Write-Host '  ==========================================================================' -ForegroundColor Cyan
        Write-Host ''
        return
    }

    if (-not $Json) {
        Write-Host ''
        Write-Host ("  {0,-24} {1,-30} {2}" -f 'RECURSOR IP', 'HOSTNAME (PTR)', 'SAGLAYICI / DURUM') -ForegroundColor Gray
        Write-Host '  --------------------------------------------------------------------------' -ForegroundColor DarkGray
    }

    $leakDetected = $false
    $knownSecureCount = 0
    $recursorRows = [System.Collections.Generic.List[object]]::new()

    foreach ($ip in $uniqueIps) {
        $ptr = try { [System.Net.Dns]::GetHostEntry($ip).HostName } catch { 'PTR Kaydi Yok' }
        $provider = 'Bilinmeyen Cozumleyici'
        $statusColor = [ConsoleColor]::White
        $classification = 'Unknown'

        # DIKKAT: buraya "$nextDnsInfo.status -eq 'ok'" gibi IP'DEN BAGIMSIZ bir kosul
        # EKLEME. Oyle bir kosul listedeki HER cozumleyiciyi -- gercek bir ISS
        # recursor'unu bile -- NextDNS sayar. Siniflandirma YALNIZCA bu girdinin
        # kendi IP'sine / PTR'sine bakmalidir.
        if ($ptr -like '*nextdns*' -or $ip -in @('45.90.28.0', '45.90.30.0', '45.11.106.155') -or $ip -like '185.40.106.*' -or $ip -like '45.136.155.*' -or $ip.StartsWith('2a07:a8c0:', [StringComparison]::OrdinalIgnoreCase) -or $ip.StartsWith('2a07:a8c1:', [StringComparison]::OrdinalIgnoreCase)) {
            $provider = 'NextDNS Anycast Resolver'
            $statusColor = [ConsoleColor]::Green
            $classification = 'PublicTrusted'
            $knownSecureCount++
        } elseif ($ptr -like '*cloudflare*' -or $ptr -like '*one.one*' -or $ip -in @('1.1.1.1', '1.0.0.1') -or $ip.StartsWith('2606:4700:', [StringComparison]::OrdinalIgnoreCase)) {
            $provider = 'Cloudflare DNS Resolver'
            $statusColor = [ConsoleColor]::Green
            $classification = 'PublicTrusted'
            $knownSecureCount++
        } elseif ($ptr -like '*google*' -or $ip -in @('8.8.8.8', '8.8.4.4') -or $ip.StartsWith('2001:4860:4860:', [StringComparison]::OrdinalIgnoreCase)) {
            $provider = 'Google Public DNS'
            $statusColor = [ConsoleColor]::Cyan
            $classification = 'PublicTrusted'
            $knownSecureCount++
        } elseif ($ptr -like '*quad9*' -or $ip -in @('9.9.9.9', '149.112.112.112') -or $ip.StartsWith('2620:fe:', [StringComparison]::OrdinalIgnoreCase)) {
            $provider = 'Quad9 Secure DNS'
            $statusColor = [ConsoleColor]::Green
            $classification = 'PublicTrusted'
            $knownSecureCount++
        } elseif ($ptr -like '*adguard*' -or $ip -like '94.140.14.*' -or $ip -like '94.140.15.*' -or $ip.StartsWith('2a10:50c0:', [StringComparison]::OrdinalIgnoreCase)) {
            $provider = 'AdGuard DNS'
            $statusColor = [ConsoleColor]::Green
            $classification = 'PublicTrusted'
            $knownSecureCount++
        } elseif ([regex]::IsMatch([string]$ptr, 'ttnet|turktelekom|superonline|vodafone|turknet|turkcell|turksat|millenicom|netspeed|sol\.net|kablonet', 'IgnoreCase, CultureInvariant')) {
            $provider = 'YEREL ISS COZUMLEYICISI (SIZINTI)'
            $statusColor = [ConsoleColor]::Red
            $classification = 'IspLeak'
            $leakDetected = $true
        } else {
            try {
                $ipMeta = Invoke-RestMethod -Uri "https://ipinfo.io/$ip/json" -TimeoutSec ([math]::Min($TimeoutSec, 3)) -ErrorAction Stop
                $metaOrg = [string](& $getProp $ipMeta 'org' '')
                $metaCity = [string](& $getProp $ipMeta 'city' '')
                $metaCountry = [string](& $getProp $ipMeta 'country' '')
                if (-not [string]::IsNullOrWhiteSpace($metaOrg)) {
                    $locTag = if (-not [string]::IsNullOrWhiteSpace($metaCity)) { " ($metaCity, $metaCountry)" } else { '' }
                    if ([regex]::IsMatch($metaOrg, 'ttnet|turk\s*telekom|turktelekom|superonline|turkcell|vodafone|turknet|sol\.net|kablonet|turksat|millenicom|netspeed', 'IgnoreCase, CultureInvariant')) {
                        $provider = "YEREL ISS COZUMLEYICISI (SIZINTI) - {0}{1}" -f $metaOrg, $locTag
                        $statusColor = [ConsoleColor]::Red
                        $classification = 'IspLeak'
                        $leakDetected = $true
                    } else {
                        $provider = "{0}{1}" -f $metaOrg, $locTag
                        $statusColor = [ConsoleColor]::Cyan
                    }
                }
            } catch { $null = $_ }
        }

        $recursorRows.Add([pscustomobject]@{
            IP             = $ip
            PTR            = $ptr
            Provider       = $provider
            Classification = $classification
        })

        if (-not $Json) {
            Write-Host ("  {0,-24} {1,-30} {2}" -f $ip, $ptr, $provider) -ForegroundColor $statusColor
        }
    }

    $verdict = if ($leakDetected) { 'ISP_LEAK' } elseif ($knownSecureCount -eq $uniqueIps.Count) { 'NO_ISP_LEAK' } else { 'MIXED_OR_UNKNOWN' }

    if ($Json) {
        return ([ordered]@{
            AdapterDns       = @($adapterDns)
            NextDns          = [ordered]@{ Active = $nextDnsActive; Server = $ndServer; Protocol = $ndProtocol; Profile = $ndProfile }
            Recursors        = @($recursorRows)
            LeakDetected     = [bool]$leakDetected
            KnownPublicCount = $knownSecureCount
            TotalRecursors   = $uniqueIps.Count
            Verdict          = $verdict
        } | ConvertTo-Json -Depth 5)
    }

    Write-Host '  --------------------------------------------------------------------------' -ForegroundColor DarkGray

    if ($leakDetected) {
        Write-Host '  [KRITIK SIZINTI] Yerel ISS recursor sunuculari tespit edildi! DNS sorgulariniz servis saglayiciniz tarafindan izlenebilir.' -ForegroundColor Red
    } elseif ($knownSecureCount -eq $uniqueIps.Count) {
        # "sifreli" DEME: bu sonda sifrelemeyi HIC olcmez, yalnizca recursor'un KIM
        # oldugunu tespit eder. Sifreleme bilgisi sadece NextDNS teshisi yanit
        # verdiyse (protocol alani) bilinir; onun disinda iddia edilemez.
        Write-Host ("  [ISS SIZINTISI YOK] Tespit edilen {0} recursor'un tamami taninan genel cozumleyici; yerel ISS sunucusu gorulmedi." -f $uniqueIps.Count) -ForegroundColor Green
        if ($nextDnsActive -and -not [string]::IsNullOrWhiteSpace($ndProtocol)) {
            Write-Host ("  [BILGI] NextDNS teshisine gore aktif protokol: {0} (yalnizca bu bacak icin olculdu)." -f $ndProtocol) -ForegroundColor DarkGray
        } else {
            Write-Host '  [BILGI] Sifreleme durumu bu sondayla OLCULMEDI.' -ForegroundColor DarkGray
        }
    } else {
        Write-Host ("  [BILGI] {0} adet recursor sunucu tespit edildi." -f $uniqueIps.Count) -ForegroundColor Yellow
    }

    Write-Host '  ==========================================================================' -ForegroundColor Cyan
    Write-Host ''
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
        $global:LASTEXITCODE = -1
        $null = ipconfig.exe /flushdns
        if ($? -and $LASTEXITCODE -eq 0) {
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
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name.')]
    param(
        [switch]$Json,
        [ValidateRange(1, 30)]
        [int]$TimeoutSec = 6
    )

    $uiLoaded = (Test-Path -LiteralPath 'Variable:global:ArsenikUiLoaded') -and [bool](Get-Variable -Name 'ArsenikUiLoaded' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    if (-not $Json -and -not $uiLoaded -and -not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        $parentDir = Split-Path -Path $PSScriptRoot -Parent
        foreach ($cand in @((Join-Path $parentDir 'ui.ps1'), (Join-Path $PSScriptRoot 'ui.ps1'))) {
            if ($cand -and (Test-Path -LiteralPath $cand -PathType Leaf)) { . $cand; break }
        }
    }

    $ndInfo = $null
    try {
        $ndInfo = Invoke-RestMethod -Uri 'https://test.nextdns.io/' -Headers @{ Accept = 'application/json' } -TimeoutSec $TimeoutSec -ErrorAction Stop
    } catch { $null = $_ }

    $getNdProp = {
        param($Obj, [string]$Name, $Default = $null)
        if ($null -eq $Obj) { return $Default }
        if ($Obj -is [System.Collections.IDictionary]) {
            if ($Obj.Contains($Name)) { return $Obj[$Name] }
            return $Default
        }
        $p = $Obj.PSObject.Properties[$Name]
        if ($null -ne $p) { return $p.Value }
        return $Default
    }

    $ndStatus = [string](& $getNdProp $ndInfo 'status' '')
    $isOk = ([string]::Equals($ndStatus, 'ok', [StringComparison]::OrdinalIgnoreCase))
    $ndProto = if ($isOk) { [string](& $getNdProp $ndInfo 'protocol' '') } else { $null }
    $ndServer = if ($isOk) { [string](& $getNdProp $ndInfo 'server' '') } else { $null }
    $ndAnycastRaw = if ($isOk) { & $getNdProp $ndInfo 'anycast' $null } else { $null }
    $ndAnycast = if ($null -ne $ndAnycastRaw) { [bool]$ndAnycastRaw } else { $null }
    $ndClientName = if ($isOk) { [string](& $getNdProp $ndInfo 'clientName' '') } else { '' }
    $ndDeviceName = if ($isOk) { [string](& $getNdProp $ndInfo 'deviceName' '') } else { '' }
    $cliCmd = Get-Command -Name 'nextdns' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $cliStatus = 'Kurulu degil'
    if ($cliCmd) {
        $hadNdExit = Test-Path -LiteralPath 'Variable:\global:LASTEXITCODE'
        $prevNdExit = if ($hadNdExit) { $global:LASTEXITCODE } else { $null }
        $hadNativeNd = Test-Path -LiteralPath 'Variable:PSNativeCommandUseErrorActionPreference'
        $prevNativeNd = if ($hadNativeNd) { $PSNativeCommandUseErrorActionPreference } else { $null }
        try {
            $PSNativeCommandUseErrorActionPreference = $false
            $global:LASTEXITCODE = 0
            $rawCli = (& $cliCmd.Source status 2>&1 | Out-String).Trim()
            $cliStatus = if ($rawCli) { $rawCli } else { 'kurulu' }
        } catch { $cliStatus = 'durum okunamadi' } finally {
            if ($hadNativeNd) { $PSNativeCommandUseErrorActionPreference = $prevNativeNd } else { Remove-Variable -Name 'PSNativeCommandUseErrorActionPreference' -ErrorAction Ignore }
            if ($hadNdExit) { $global:LASTEXITCODE = $prevNdExit } else { Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore }
        }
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
            $apiKeySaved = ($null -ne $meta -and $null -ne $meta.PSObject.Properties['ApiKeyProtected'] -and -not [string]::IsNullOrWhiteSpace([string]$meta.ApiKeyProtected))
            $vaultReadable = $true
        } catch { $null = $_ }
    }

    if ($Json) {
        $ndObj = [ordered]@{
            Status          = if ($isOk) { 'ok' } else { 'unreachable' }
            Protocol        = if ($isOk -and -not [string]::IsNullOrWhiteSpace($ndProto)) { $ndProto } else { $null }
            Server          = if ($isOk -and -not [string]::IsNullOrWhiteSpace($ndServer)) { $ndServer } else { $null }
            Anycast         = $ndAnycast
            ClientName      = if ($isOk -and -not [string]::IsNullOrWhiteSpace($ndClientName)) { $ndClientName } else { $null }
            DeviceName      = if ($isOk -and -not [string]::IsNullOrWhiteSpace($ndDeviceName)) { $ndDeviceName } else { $null }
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
        $protoOk = ($ndProto -in @('DOH', 'DOT', 'DOQ'))
        Write-ArsenikKV -Key 'Durum'      -Value 'AKTIF (ok)' -ValueColor 'Green'
        Write-ArsenikKV -Key 'Protokol'   -Value $(if ($ndProto) { $ndProto } else { '--' }) -ValueColor $(if ($protoOk) { 'Green' } else { 'Amber' })
        Write-ArsenikKV -Key 'Sunucu/PoP' -Value ("{0} (Anycast: {1})" -f $ndServer, $ndAnycast) -ValueColor 'Cyan'
        if (-not [string]::IsNullOrWhiteSpace($ndClientName)) { Write-ArsenikKV -Key 'Istemci' -Value $ndClientName -ValueColor 'Text' }
        if (-not [string]::IsNullOrWhiteSpace($ndDeviceName)) { Write-ArsenikKV -Key 'Cihaz'   -Value $ndDeviceName -ValueColor 'Text' }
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
