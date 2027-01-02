# ==============================================================================
#  ARSENIK CLI - NETWORK / PORTS, IP & DPI
# ==============================================================================

[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name kept for backward compatibility.')]
param()

function global:ports {
    <#
    .SYNOPSIS
        Acik dinleme portlarini ve surecleri listeler. -Filter, -PublicOnly ve -Json destekler.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string]$Filter = '',

        [switch]$PublicOnly,

        [switch]$Json
    )

    $procNameMap = @{}
    $procPathMap = @{}
    foreach ($proc in @(Get-Process -ErrorAction SilentlyContinue)) {
        if ($null -eq $proc) { continue }
        $pidKey = [int]$proc.Id
        $procNameMap[$pidKey] = [string]$proc.ProcessName
        $procPath = ''
        if ($null -ne $proc.PSObject.Properties['Path']) {
            try { $procPath = [string]$proc.Path } catch { $procPath = '' }
        }
        if (-not [string]::IsNullOrWhiteSpace($procPath)) {
            $procPathMap[$pidKey] = $procPath
        }
    }

    $listeners = [System.Collections.Generic.List[object]]::new()
    if (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue) {
        foreach ($conn in @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue)) {
            if ($null -eq $conn) { continue }
            $owningPid = [int]$conn.OwningProcess
            $localAddr = [string]$conn.LocalAddress
            $pName = if ($procNameMap.ContainsKey($owningPid)) { $procNameMap[$owningPid] } else { 'Bilinmiyor' }
            $pPath = if ($procPathMap.ContainsKey($owningPid)) { $procPathMap[$owningPid] } else { '' }
            $isLocal = ($localAddr -eq '::1' -or $localAddr.StartsWith('127.', [StringComparison]::Ordinal) -or $localAddr.StartsWith('::ffff:127.', [StringComparison]::OrdinalIgnoreCase))
            $scope = if ($isLocal) { 'Yerel (Localhost)' } else { 'TUM AG (Disa Acik)' }
            $listeners.Add([pscustomobject]@{
                Proto    = 'TCP'
                Port     = [int]$conn.LocalPort
                Address  = $localAddr
                PID      = $owningPid
                Process  = $pName
                Path     = $pPath
                IsPublic = (-not $isLocal)
                Scope    = $scope
            })
        }
    }

    $sorted = @($listeners | Sort-Object Port, Address, PID)
    if ($PublicOnly) {
        $sorted = @($sorted | Where-Object { $_.IsPublic })
    }
    if (-not [string]::IsNullOrWhiteSpace($Filter)) {
        $f = [System.Management.Automation.WildcardPattern]::Escape($Filter.Trim().ToLowerInvariant())
        $sorted = @($sorted | Where-Object {
            ("$($_.Port)" -like "*$f*") -or
            ($_.Process.ToLowerInvariant() -like "*$f*") -or
            ($_.Address.ToLowerInvariant() -like "*$f*")
        })
    }

    if ($Json) {
        $payload = [ordered]@{
            Count     = $sorted.Count
            Filter    = $Filter
            PublicOnly = [bool]$PublicOnly
            Listeners = @($sorted)
        }
        return ($payload | ConvertTo-Json -Depth 4)
    }

    Write-ArsenikBanner -Title 'ACIK DINLEME PORTLARI (TCP LISTEN)' -Accent 'Amber'
    if ($sorted.Count -eq 0) {
        Write-Host '  Eslesen dinleyen TCP portu bulunamadi.' -ForegroundColor DarkGray
        Write-Host ''
        return
    }

    Write-Host ("  {0,-5} {1,-7} {2,-20} {3,-8} {4,-22} {5}" -f 'PROTO', 'PORT', 'YEREL ADRES', 'PID', 'ISLEM', 'KAPSAM') -ForegroundColor Gray
    $glyphsRef = (Get-Variable -Name 'ArsenikGlyphs' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    $ruleChar = if ($glyphsRef -and $glyphsRef.H) { [string]$glyphsRef.H } else { '-' }
    Write-Host ("  {0}" -f ($ruleChar * 80)) -ForegroundColor DarkGray
    foreach ($item in $sorted) {
        $color = if ($item.IsPublic) { [ConsoleColor]::Yellow } else { [ConsoleColor]::Green }
        $addrDisp = if ($item.Address.Length -gt 20) { $item.Address.Substring(0, 17) + '...' } else { $item.Address }
        $procDisp = if ($item.Process.Length -gt 22) { $item.Process.Substring(0, 19) + '...' } else { $item.Process }
        Write-Host ("  {0,-5} {1,-7} {2,-20} {3,-8} {4,-22} {5}" -f $item.Proto, $item.Port, $addrDisp, $item.PID, $procDisp, $item.Scope) -ForegroundColor $color
    }
    $pubCount = @($sorted | Where-Object { $_.IsPublic }).Count
    Write-Host ("`n  Toplam Dinleyici: {0} (Disa Acik: {1})  |  Kapat: killport <port>" -f $sorted.Count, $pubCount) -ForegroundColor Cyan
    Write-Host ''
}

function global:portlar      { ports @args }

function global:suphe        { ports @args }

function global:acik-portlar { ports @args }

# Port ve Ag Araclar (findport / killport / flushdns / myip)
function global:killport {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        # Tab: yalniz BU oturumun sureclerinin dinledigi portlar. killport sahibini sormadan zorla
        # sonlandirir; 135 (RpcSs), lsass ya da wininit portlarini onermek bir Enter ile sistemi
        # yeniden baslatmaya ya da mavi ekrana goturebilirdi. (Yalniz Tab'a basildiginda okunur.)
        [Parameter(Mandatory = $true, Position = 0)]
        [ArgumentCompleter({ param($commandName, $parameterName, $wordToComplete) $null = $commandName, $parameterName; Get-KaanProfileListeningPort -WordToComplete $wordToComplete -CurrentSessionOnly })]
        [int]$Port,
        [switch]$AllStates,
        [switch]$Force
    )
    $conns = @(if ($AllStates) {
        Get-NetTCPConnection -LocalPort $Port -ErrorAction SilentlyContinue
    } else {
        Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
    })
    if ($conns.Count -eq 0) {
        Write-Host "  Port $Port uzerinde dinleyen aktif surec bulunamadi." -ForegroundColor Green
        return
    }
    $handledPids = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($conn in $conns) {
        if ($null -eq $conn) { continue }
        $procId = [int]$conn.OwningProcess
        if (-not $handledPids.Add($procId)) { continue }
        if ($procId -le 4) {
            Write-Warning "Sistem cekirdek islemi (PID <= 4) korunuyor, sonlandirilamaz."
            continue
        }
        $procObj = Get-Process -Id $procId -ErrorAction SilentlyContinue
        $procName = if ($null -ne $procObj) { [string]$procObj.ProcessName } else { 'Bilinmiyor' }
        if (-not $PSCmdlet.ShouldProcess("PID $procId ($procName) / Port $Port", 'Stop-Process')) {
            continue
        }
        if (-not $Force -and $null -ne $procObj -and $null -ne $procObj.PSObject.Properties['SessionId'] -and $procObj.SessionId -eq 0 -and -not $PSCmdlet.ShouldContinue("PID $procId ($procName) Session 0 icinde calisan bir sistem/servis surecidir. Sonlandirmak isteniyor mu?", 'Kritik Sistem Sureci Uyarisi')) {
            continue
        }
        try {
            Stop-Process -Id $procId -Force -ErrorAction Stop
            Write-Host ("  [OK] Port {0} kullanan PID {1} ({2}) sonlandirildi." -f $Port, $procId, $procName) -ForegroundColor Green
        } catch {
            Write-Warning ("Port {0} kullanan PID {1} ({2}) sonlandirilamadi: {3}" -f $Port, $procId, $procName, $_.Exception.Message)
        }
    }
}

function global:findport {
    [CmdletBinding()]
    param(
        # Boru hatti: 80, 443 | findport ya da Get-NetTCPConnection nesneleri (LocalPort). Tab: dinlenen portlar.
        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true, ValueFromPipelineByPropertyName = $true)]
        [Alias('LocalPort')]
        [ArgumentCompleter({ param($commandName, $parameterName, $wordToComplete) $null = $commandName, $parameterName; Get-KaanProfileListeningPort -WordToComplete $wordToComplete })]
        [int]$Port,

        [switch]$Json
    )
    begin {
        # Get-NetTCPConnection | findport ayni portu IPv4 ve IPv6 icin ayri ayri getirir; her port bir kez sorgulanir
        $seenPorts = New-Object 'System.Collections.Generic.HashSet[int]'
        $jsonRows = [System.Collections.Generic.List[object]]::new()
    }
    process {
        if (-not $seenPorts.Add($Port)) { return }
        $conns = @(Get-NetTCPConnection -LocalPort $Port -ErrorAction SilentlyContinue)
        if ($conns.Count -eq 0) {
            if (-not $Json) {
                Write-Host "  Port $Port uzerinde dinleyen surec yok." -ForegroundColor Green
            }
            return
        }
        $seenEntries = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($c in $conns) {
            if ($null -eq $c) { continue }
            $owningPid = [int]$c.OwningProcess
            $localAddr = if ($null -ne $c.PSObject.Properties['LocalAddress']) { [string]$c.LocalAddress } else { '' }
            $stateText = if ($null -ne $c.PSObject.Properties['State']) { [string]$c.State } else { '' }
            $dedupKey = "$owningPid|$localAddr|$stateText"
            if (-not $seenEntries.Add($dedupKey)) { continue }
            $p = Get-Process -Id $owningPid -ErrorAction SilentlyContinue
            $pName = if ($null -ne $p) { [string]$p.ProcessName } else { 'Bilinmiyor' }
            $pPath = ''
            if ($null -ne $p -and $null -ne $p.PSObject.Properties['Path']) {
                try { $pPath = [string]$p.Path } catch { $pPath = '' }
            }
            if ($Json) {
                $jsonRows.Add([pscustomobject]@{
                    Port         = $Port
                    PID          = $owningPid
                    Process      = $pName
                    Path         = $pPath
                    LocalAddress = $localAddr
                    State        = $stateText
                })
            } else {
                $addrTag = if (-not [string]::IsNullOrWhiteSpace($localAddr)) { " [$localAddr]" } else { '' }
                $stateTag = if (-not [string]::IsNullOrWhiteSpace($stateText)) { " ($stateText)" } else { '' }
                $pathTag = if (-not [string]::IsNullOrWhiteSpace($pPath)) { " -> $pPath" } else { '' }
                Write-Host ("  Port {0}{1} -> PID: {2} ({3}){4}{5}" -f $Port, $addrTag, $owningPid, $pName, $stateTag, $pathTag) -ForegroundColor Cyan
            }
        }
    }
    end {
        if ($Json) {
            return ([ordered]@{
                Count   = $jsonRows.Count
                Matches = @($jsonRows)
            } | ConvertTo-Json -Depth 4)
        }
    }
}

function global:Get-KaanProfileListeningPort {
    <#
    .SYNOPSIS
        killport / findport icin Tab tamamlamasi: dinlenen yerel TCP portlari, kucukten buyuge.
    .DESCRIPTION
        Yalniz Tab'a basildiginda calisir (CIM sorgusu); profil acilisinda hicbir sey okunmaz.
    .PARAMETER CurrentSessionOnly
        Yalniz bu oturumun sureclerine ait portlar (killport icin). Oturum 0'daki hizmetler
        (RpcSs, lsass, wininit) onerilmez.
    #>
    [CmdletBinding()]
    param(
        [string]$WordToComplete = '',
        [switch]$CurrentSessionOnly
    )
    $connections = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue)
    if ($CurrentSessionOnly) {
        $session = (Get-Process -Id $PID).SessionId
        $connections = @($connections | Where-Object {
                $owner = Get-Process -Id ([int]$_.OwningProcess) -ErrorAction SilentlyContinue
                $owner -and $owner.SessionId -eq $session
            })
    }
    @($connections | ForEach-Object { [int]$_.LocalPort }) |
        Sort-Object -Unique | Where-Object { "$_".StartsWith($WordToComplete, [StringComparison]::Ordinal) } | ForEach-Object { "$_" }
}


function global:myip {
    [CmdletBinding()]
    param(
        [switch]$Json,
        [ValidateRange(1, 30)]
        [int]$TimeoutSec = 6
    )

    $httpClient = $null
    $ctx = $null
    $ctxCmd = Get-Command -Name 'Get-ArsenikNetworkContext' -CommandType Function -ErrorAction SilentlyContinue
    if ($null -eq $ctxCmd) {
        $getStandaloneProp = {
            param($Obj, [string]$Name, $Default = '')
            if ($null -eq $Obj) { return $Default }
            if ($Obj -is [System.Collections.IDictionary]) {
                if ($Obj.Contains($Name) -and $null -ne $Obj[$Name]) { return $Obj[$Name] }
                return $Default
            }
            $p = $Obj.PSObject.Properties[$Name]
            if ($null -ne $p -and $null -ne $p.Value) { return $p.Value }
            return $Default
        }
        $defaultIndexes = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | ForEach-Object { [int]$_.InterfaceIndex })
        $localAddresses = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {
            $null -ne $_ -and [string]$_.AddressState -eq 'Preferred' -and [string]$_.IPAddress -notlike '127.*' -and [string]$_.IPAddress -notlike '169.254.*'
        } | Sort-Object { $defaultIndexes -notcontains [int]$_.InterfaceIndex }, InterfaceAlias)
        $localIpv6List = @()
        try {
            $localIpv6List = @(Get-NetIPAddress -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object {
                if ($null -eq $_ -or [string]$_.AddressState -ne 'Preferred') { return $false }
                $addrText = [string]$_.IPAddress
                $parsedAddr = $null
                if (-not [System.Net.IPAddress]::TryParse($addrText, [ref]$parsedAddr)) { return $false }
                if ($parsedAddr.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetworkV6) { return $false }
                return ($addrText -ne '::1' -and $addrText -notlike 'fe80:*' -and $addrText -notlike 'fc*' -and $addrText -notlike 'fd*')
            } | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" } | Select-Object -Unique)
        } catch { $localIpv6List = @() }
        $gateways = @()
        try {
            if (Get-Command -Name 'Get-KaanProfileDefaultGateway' -CommandType Function -ErrorAction SilentlyContinue) {
                $gateways = @(Get-KaanProfileDefaultGateway)
            }
        } catch { $gateways = @() }
        $extIp = ''; $extIpv6 = ''; $city = ''; $region = ''; $country = ''; $org = ''
        try {
            $ipInfo = Invoke-RestMethod -Uri 'https://ipinfo.io/json' -UseBasicParsing -TimeoutSec $TimeoutSec -ErrorAction Stop
            $extIp   = [string](& $getStandaloneProp $ipInfo 'ip' '')
            $city    = [string](& $getStandaloneProp $ipInfo 'city' '')
            $region  = [string](& $getStandaloneProp $ipInfo 'region' '')
            $country = [string](& $getStandaloneProp $ipInfo 'country' '')
            $org     = [string](& $getStandaloneProp $ipInfo 'org' '')
        } catch {
            try {
                $ipFallback = Invoke-RestMethod -Uri 'https://api.ipify.org?format=json' -UseBasicParsing -TimeoutSec ([math]::Min($TimeoutSec, 3)) -ErrorAction Stop
                $extIp = [string](& $getStandaloneProp $ipFallback 'ip' '')
            } catch { $extIp = '' }
        }
        try {
            $v6Resp = Invoke-RestMethod -Uri 'https://api6.ipify.org?format=json' -UseBasicParsing -TimeoutSec ([math]::Min($TimeoutSec, 2)) -ErrorAction Stop
            $v6Cand = [string](& $getStandaloneProp $v6Resp 'ip' '')
            $parsedV6 = $null
            if (-not [string]::IsNullOrWhiteSpace($v6Cand) -and [System.Net.IPAddress]::TryParse($v6Cand.Trim(), [ref]$parsedV6) -and $parsedV6.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6) {
                $extIpv6 = $parsedV6.IPAddressToString
            }
        } catch { $extIpv6 = '' }
        $localRows = @(foreach ($address in $localAddresses) {
            [pscustomobject]@{
                IPAddress      = [string]$address.IPAddress
                PrefixLength   = [int]$address.PrefixLength
                InterfaceAlias = [string]$address.InterfaceAlias
                IsDefault      = ($defaultIndexes -contains [int]$address.InterfaceIndex)
            }
        })
        if ($Json) {
            return ([ordered]@{
                ExternalIp   = $extIp
                ExternalIpv6 = $extIpv6
                City         = $city
                Region       = $region
                Country      = $country
                Org          = $org
                Gateways     = @($gateways)
                LocalIpv4    = @($localRows)
                LocalIpv6    = @($localIpv6List)
            } | ConvertTo-Json -Depth 4)
        }
        if ($localRows.Count -eq 0) {
            Write-Host '  | Yerel IP      : etkin IPv4 adresi yok' -ForegroundColor Yellow
        }
        foreach ($row in $localRows) {
            $mark = if ($row.IsDefault) { '  (varsayilan)' } else { '' }
            Write-Host ("  | Yerel IP      : {0}/{1}  {2}{3}" -f $row.IPAddress, $row.PrefixLength, $row.InterfaceAlias, $mark) -ForegroundColor Cyan
        }
        if ($localIpv6List.Count -gt 0) {
            Write-Host ("  | Yerel IPv6    : {0}" -f ($localIpv6List -join ', ')) -ForegroundColor Cyan
        }
        if (-not [string]::IsNullOrWhiteSpace($extIp)) {
            $meta = @($city, $org | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join ', '
            $wanLine = if (-not [string]::IsNullOrWhiteSpace($meta)) { "{0} ({1})" -f $extIp, $meta } else { $extIp }
            if (-not [string]::IsNullOrWhiteSpace($extIpv6)) { $wanLine += " | IPv6: $extIpv6" }
            Write-Host ("  | Dis IP (WAN) : {0}" -f $wanLine) -ForegroundColor Green
        } else {
            Write-Warning 'Dis IP bilgisi alinamadi.'
        }
        return
    }
    try {
        if ($PSBoundParameters.ContainsKey('TimeoutSec') -and $ctxCmd.Parameters.ContainsKey('HttpClient') -and (Get-Command -Name 'New-ArsenikHttpClient' -CommandType Function -ErrorAction SilentlyContinue)) {
            $httpClient = New-ArsenikHttpClient -TimeoutSec $TimeoutSec
            $ctx = Get-ArsenikNetworkContext -HttpClient $httpClient
        } else {
            $ctx = Get-ArsenikNetworkContext
        }
    } finally {
        if ($null -ne $httpClient -and ($httpClient -is [System.IDisposable])) {
            try { $httpClient.Dispose() } catch { $null = $_ }
        }
    }

    if ($Json) {
        return ($ctx | ConvertTo-Json -Depth 4)
    }

    $getVal = {
        param($Obj, [string]$Name, $Default = '')
        if ($null -eq $Obj) { return $Default }
        if ($Obj -is [System.Collections.IDictionary]) {
            if ($Obj.Contains($Name) -and $null -ne $Obj[$Name]) { return $Obj[$Name] }
            return $Default
        }
        $prop = $Obj.PSObject.Properties[$Name]
        if ($null -ne $prop -and $null -ne $prop.Value) { return $prop.Value }
        return $Default
    }

    $sepDot = [char]0x00B7
    $externalIp   = [string](& $getVal $ctx 'ExternalIp' '--')
    $externalIpv6 = [string](& $getVal $ctx 'ExternalIpv6' '')
    $city         = [string](& $getVal $ctx 'City' '')
    $region       = [string](& $getVal $ctx 'Region' '')
    $country      = [string](& $getVal $ctx 'Country' '')
    $asn          = [string](& $getVal $ctx 'ASN' '')
    $isp          = [string](& $getVal $ctx 'ISP' '--')
    $adapterName  = [string](& $getVal $ctx 'AdapterName' '--')
    $medium       = [string](& $getVal $ctx 'Medium' 'Ethernet')
    $linkSpeed    = [string](& $getVal $ctx 'LinkSpeed' '--')
    $localIp      = [string](& $getVal $ctx 'LocalIp' '--')
    $localIpCidr  = [string](& $getVal $ctx 'LocalIpCidr' '')
    $allLocalIps  = @(& $getVal $ctx 'AllLocalIps' @())
    $gateway      = [string](& $getVal $ctx 'Gateway' '--')
    $allGateways  = @(& $getVal $ctx 'AllGateways' @())
    $systemDns    = [string](& $getVal $ctx 'SystemDns' '--')
    $allSystemDns = @(& $getVal $ctx 'AllSystemDns' @())
    $localDnsProxy = [string](& $getVal $ctx 'LocalDnsProxy' '')
    $dohServers   = @(& $getVal $ctx 'DohServers' @())
    $egressDns    = [string](& $getVal $ctx 'EgressDns' '--')
    $egressDnsPtr = [string](& $getVal $ctx 'EgressDnsPtr' '')
    $dnsProvider  = [string](& $getVal $ctx 'DnsProvider' '')
    $dnsProtocol  = [string](& $getVal $ctx 'DnsProtocol' '')
    $dnsServerPoP = [string](& $getVal $ctx 'DnsServerPoP' '')
    $coloIata     = [string](& $getVal $ctx 'ColoIata' '')
    $coloCity     = [string](& $getVal $ctx 'ColoCity' '')
    $coloCountry  = [string](& $getVal $ctx 'ColoCountry' '')
    $httpProtocol = [string](& $getVal $ctx 'HttpProtocol' '')
    $mtuVal       = & $getVal $ctx 'MtuBytes' $null
    $ipv6Enabled  = [bool](& $getVal $ctx 'IPv6Enabled' $false)
    $ipv6Address  = [string](& $getVal $ctx 'IPv6Address' '')
    $cgnatFlag    = [bool](& $getVal $ctx 'CgnatDetected' $false)
    $cgnatReason  = [string](& $getVal $ctx 'CgnatReason' '')

    $locStr = @($city, $region, $country | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_ -ne '--' }) -join ', '
    $wanStr = if (-not [string]::IsNullOrWhiteSpace($externalIpv6)) { "{0} | IPv6: {1}" -f $externalIp, $externalIpv6 } else { $externalIp }
    $ispStr = if (-not [string]::IsNullOrWhiteSpace($asn)) { "{0} $sepDot {1}" -f $asn, $isp } else { $isp }
    $nicStr = "{0} [{1}] $sepDot {2}" -f $adapterName, $medium, $linkSpeed
    $localDisp = if (-not [string]::IsNullOrWhiteSpace($localIpCidr) -and $localIpCidr -ne '--') { $localIpCidr } else { $localIp }
    $localGwStr = "{0} -> {1}" -f $localDisp, $gateway
    $sysDnsStr = if (-not [string]::IsNullOrWhiteSpace($localDnsProxy)) { "{0} [{1}]" -f $systemDns, $localDnsProxy } else { $systemDns }
    $allSysDnsJoined = if ($allSystemDns.Count -gt 0) { $allSystemDns -join ', ' } else { '' }
    $egMetaParts = @($egressDnsPtr, $dnsProvider, $dnsProtocol, $dnsServerPoP | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $dnsOutStr = if ($egMetaParts.Count -gt 0) { "{0} ({1})" -f $egressDns, ($egMetaParts -join " $sepDot ") } else { $egressDns }
    $protoStr = if (-not [string]::IsNullOrWhiteSpace($httpProtocol)) { $httpProtocol } else { '--' }
    $mtuStr   = if ($null -ne $mtuVal) { "$mtuVal B" } else { '--' }
    $ipv6Str  = if ($ipv6Enabled -and -not [string]::IsNullOrWhiteSpace($ipv6Address)) { "Aktif ($ipv6Address)" } else { 'Yok (IPv4)' }

    Write-ArsenikSection -Title 'AG & IP KIMLIGI' -Accent 'Cyan'
    Write-ArsenikKV -Key 'Dis IP (WAN)'     -Value $wanStr -ValueColor 'Green'
    Write-ArsenikKV -Key 'Lokasyon'         -Value $(if ($locStr) { $locStr } else { '--' }) -ValueColor 'Text'
    Write-ArsenikKV -Key 'ISS / ASN'        -Value $ispStr -ValueColor 'Text'
    Write-ArsenikKV -Key 'Bagdastirici'     -Value $nicStr -ValueColor 'Cyan'
    Write-ArsenikKV -Key 'Yerel IP / Gecit' -Value $localGwStr -ValueColor 'Cyan'
    $otherLocalIps = @($allLocalIps | Where-Object { $_ -and (-not ([string]$_).StartsWith("$localDisp ", [StringComparison]::OrdinalIgnoreCase)) -and ([string]$_ -ne $localDisp) })
    if ($otherLocalIps.Count -gt 0) {
        Write-ArsenikKV -Key 'Diger Yerel IP' -Value ([string]$otherLocalIps[0]) -ValueColor 'Muted'
        for ($li = 1; $li -lt $otherLocalIps.Count; $li++) {
            Write-ArsenikKV -Key ' ' -Value ([string]$otherLocalIps[$li]) -ValueColor 'Muted'
        }
    }
    if ($allGateways.Count -gt 1) {
        Write-ArsenikKV -Key 'Tum Gecitler' -Value ($allGateways -join ', ') -ValueColor 'Muted'
    }
    Write-ArsenikKV -Key 'Sistem DNS'       -Value $sysDnsStr -ValueColor 'Amber'
    if ($allSysDnsJoined -and $allSysDnsJoined -ne $systemDns) {
        Write-ArsenikKV -Key 'Tum Sistem DNS' -Value $allSysDnsJoined -ValueColor 'Amber'
    }
    if ($dohServers.Count -gt 0) {
        Write-ArsenikKV -Key 'DoH Sunuculari' -Value ([string]$dohServers[0]) -ValueColor 'Cyan'
        for ($di = 1; $di -lt $dohServers.Count; $di++) {
            Write-ArsenikKV -Key ' ' -Value ([string]$dohServers[$di]) -ValueColor 'Cyan'
        }
    }
    Write-ArsenikKV -Key 'Cikis DNS'        -Value $dnsOutStr -ValueColor 'Green'
    if (-not [string]::IsNullOrWhiteSpace($coloIata)) {
        Write-ArsenikKV -Key 'Cloudflare Edge' -Value ("{0} ({1}, {2})" -f $coloIata, $coloCity, $coloCountry) -ValueColor 'Purple'
    }
    Write-ArsenikKV -Key 'Protokol / MTU'   -Value ("{0} $sepDot MTU {1} $sepDot IPv6: {2}" -f $protoStr, $mtuStr, $ipv6Str) -ValueColor 'Text'
    if ($cgnatFlag) {
        Write-ArsenikKV -Key 'NAT / CGNAT'  -Value ("TESPIT EDILDI ({0})" -f $cgnatReason) -ValueColor 'Amber'
    }
    Write-ArsenikSectionEnd
    Write-Host ''
}

function global:benim-ip { myip @args }


#  DPI & SANSUR YONETIMI (GoodbyeDPI / Erisim Testi)
# ==============================================================================
function global:dpi-durum {
    [CmdletBinding()]
    param(
        [switch]$Json
    )
    $svc = Get-Service -Name 'GoodbyeDPI_KaanSuite' -ErrorAction SilentlyContinue
    $status = if ($svc) { [string]$svc.Status } else { 'Kurulu Degil' }
    $driver = @(Get-Service -Name 'WinDivert*' -ErrorAction SilentlyContinue)
    $driverStatus = if ($driver.Count -gt 0) { ($driver | ForEach-Object { "$($_.Name): $($_.Status)" }) -join ', ' } else { 'Yok' }
    $stateFile = "$env:ProgramData\KaanToolbox\GoodbyeDPI\kaan-dpi-state.json"
    $profileName = 'Bilinmiyor'
    if (Test-Path -LiteralPath $stateFile -PathType Leaf) {
        try {
            $stateObj = Get-Content -LiteralPath $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $stateObj -and $null -ne $stateObj.PSObject.Properties['Profile'] -and -not [string]::IsNullOrWhiteSpace([string]$stateObj.Profile)) {
                $profileName = [string]$stateObj.Profile
            }
        } catch { $profileName = 'Bilinmiyor' }
    }

    if ($Json) {
        return ([ordered]@{
            ServiceStatus = $status
            DriverStatus  = $driverStatus
            ActiveProfile = $profileName
        } | ConvertTo-Json -Depth 3)
    }

    $useUi = [bool](Get-Command -Name 'Write-ArsenikSection' -CommandType Function -ErrorAction SilentlyContinue)
    if ($useUi) {
        Write-ArsenikSection -Title 'DPI & SANSUR DURUMU' -Accent 'Cyan'
        Write-ArsenikKV -Key 'GoodbyeDPI Servisi' -Value $status       -ValueColor $(if ($status -eq 'Running') { 'Green' } else { 'Amber' })
        Write-ArsenikKV -Key 'WinDivert Surucusu' -Value $driverStatus -ValueColor 'Muted'
        Write-ArsenikKV -Key 'Aktif ISP Profili'  -Value $profileName  -ValueColor 'Cyan'
        Write-ArsenikSectionEnd
        Write-Host ''
    } else {
        Write-Host ''
        Write-Host '  [DPI & SANSUR DURUMU]' -ForegroundColor White
        Write-Host ("   * GoodbyeDPI Servisi : {0}" -f $status) -ForegroundColor $(if ($status -eq 'Running') { [ConsoleColor]::Green } else { [ConsoleColor]::Yellow })
        Write-Host ("   * WinDivert Surucusu : {0}" -f $driverStatus) -ForegroundColor DarkGray
        Write-Host ("   * Aktif ISP Profili  : {0}" -f $profileName) -ForegroundColor Cyan
        Write-Host ''
    }
}

function global:sansur-tara {
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseOutputTypeCorrectly', '', Justification = 'Returns object array or JSON string depending on -Json switch.')]
    param(
        [switch]$Json
    )
    $endpoints = [System.Collections.Generic.List[object]]::new()
    if (Get-KaanUtilRoot) {
        $null = Import-KaanProfileFunction -Name 'Test-KaanCensorshipStatus'
        if (Get-Command -Name 'Test-KaanCensorshipStatus' -ErrorAction Ignore) {
            if (-not $Json) {
                Write-Host "  [DPI] Filtrelenen uclara baglanti test ediliyor..." -ForegroundColor Cyan
            }
            $rawRows = @(Test-KaanCensorshipStatus)
            if (-not $Json) {
                return $rawRows
            }
            foreach ($r in $rawRows) {
                if ($null -eq $r) { continue }
                $rTarget = if ($null -ne $r.PSObject.Properties['Target']) { [string]$r.Target } else { '' }
                $rHost = if ($null -ne $r.PSObject.Properties['Host']) { [string]$r.Host } else { '' }
                $rOk = if ($null -ne $r.PSObject.Properties['Accessible']) { [bool]$r.Accessible } else { $false }
                $endpoints.Add([pscustomobject]@{
                    Target     = $rTarget
                    Host       = $rHost
                    Accessible = $rOk
                    StatusCode = $null
                    Method     = 'TLS'
                })
            }
            $blocked = @($endpoints | Where-Object { -not $_.Accessible }).Count
            return ([ordered]@{
                TimestampUtc = [DateTime]::UtcNow.ToString('o')
                TotalCount   = $endpoints.Count
                BlockedCount = $blocked
                Endpoints    = @($endpoints)
            } | ConvertTo-Json -Depth 5)
        }
    }
    if (-not $Json) {
        Write-Host "  [DPI] Temel erisim testi yapiliyor (Discord, Roblox, ECH)..." -ForegroundColor Cyan
    }
    $testEndpoints = @(
        @{ Name = 'Discord Web';    Url = 'https://discord.com' },
        @{ Name = 'Roblox API';     Url = 'https://www.roblox.com' },
        @{ Name = 'Cloudflare ECH'; Url = 'https://crypto.cloudflare.com/cdn-cgi/trace' }
    )
    foreach ($ep in $testEndpoints) {
        $accessible = $false
        $statusCode = $null
        $resp = $null
        try {
            $resp = Invoke-WebRequest -Uri $ep.Url -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop
            $statusCode = [int]$resp.StatusCode
            $accessible = $true
            if (-not $Json) {
                Write-Host ("  {0,-18} : ERISILEBILIR (HTTP {1})" -f $ep.Name, $statusCode) -ForegroundColor Green
            }
        } catch {
            $errResp = if ($_.Exception -and $_.Exception.PSObject.Properties['Response']) { $_.Exception.Response } else { $null }
            $errCode = $null
            if ($null -ne $errResp -and $null -ne $errResp.PSObject.Properties['StatusCode']) {
                try { $errCode = [int]$errResp.StatusCode } catch { $errCode = $null }
            }
            if ($errResp -is [System.IDisposable]) {
                try { $errResp.Dispose() } catch { $null = $_ }
            }
            if ($null -ne $errCode -and $errCode -ge 100 -and $errCode -lt 600) {
                $statusCode = $errCode
                $accessible = $true
                if (-not $Json) {
                    Write-Host ("  {0,-18} : ERISILEBILIR (HTTP {1})" -f $ep.Name, $statusCode) -ForegroundColor Green
                }
            } elseif (-not $Json) {
                Write-Host ("  {0,-18} : ENGELLENMIS / ZAMAN ASIMI" -f $ep.Name) -ForegroundColor Yellow
            }
        } finally {
            if ($resp -is [System.IDisposable]) {
                $resp.Dispose()
            } elseif ($null -ne $resp -and $null -ne $resp.PSObject.Properties['BaseResponse'] -and $resp.BaseResponse -is [System.IDisposable]) {
                $resp.BaseResponse.Dispose()
            }
        }
        $endpoints.Add([pscustomobject]@{
            Target     = [string]$ep.Name
            Host       = [string]$ep.Url
            Accessible = $accessible
            StatusCode = $statusCode
            Method     = 'HTTPS'
        })
    }
    if ($Json) {
        $blocked = @($endpoints | Where-Object { -not $_.Accessible }).Count
        return ([ordered]@{
            TimestampUtc = [DateTime]::UtcNow.ToString('o')
            TotalCount   = $endpoints.Count
            BlockedCount = $blocked
            Endpoints    = @($endpoints)
        } | ConvertTo-Json -Depth 5)
    }
}

function global:dpi-tara { sansur-tara @args }

function global:dpi-baslat {
    [CmdletBinding()]
    param(
        [ValidateSet('TurkTelekom', 'TurkNet', 'TurkNetTtl4', 'Superonline', 'SuperonlineAlt1', 'SuperonlineAlt2', 'SuperonlineAlt4', 'Vodafone',
            'Millenicom', 'Kablonet', 'TurkiyeGenel', 'Aggressive', 'Minimal', 'Auto-Select')]
        [Alias('Profile')]
        [string]$DpiProfile = 'TurkiyeGenel',
        [switch]$DryRun
    )
    $forwarded = @('-Profile', $DpiProfile) + @(if ($DryRun) { '-DryRun' })
    if ((Test-KaanProfileElevated -Command 'dpi-baslat' -Arguments $forwarded) -and (Import-KaanProfileFunction -Name 'Install-KaanGoodbyeDpi')) {
        Install-KaanGoodbyeDpi -Profile $DpiProfile -DryRun:$DryRun
    }
}

function global:dpi-durdur {
    [CmdletBinding()]
    param([switch]$DryRun)
    $forwarded = @(if ($DryRun) { '-DryRun' })
    if (Test-KaanProfileElevated -Command 'dpi-durdur' -Arguments $forwarded) {
        if (Import-KaanProfileFunction -Name 'Remove-KaanGoodbyeDpi') {
            Remove-KaanGoodbyeDpi -DryRun:$DryRun
        }
        if ((Get-Service -Name 'ZapretDPI_KaanSuite' -ErrorAction SilentlyContinue) -and (Import-KaanProfileFunction -Name 'Remove-KaanZapretDpi')) {
            Remove-KaanZapretDpi -KeepBinaries -DryRun:$DryRun
        }
    }
}

function global:dpi {
    <#
    .SYNOPSIS
        GoodbyeDPI sansur kalkanini yonetir (ac, kapat, durum, tara).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [ValidateSet('ac', 'baslat', 'on', 'start', 'kapat', 'durdur', 'off', 'stop', 'durum', 'status', 'tara', 'test', 'scan')]
        [string]$Eylem = 'durum',
        [Parameter(Position = 1)]
        [string]$Profil = 'TurkiyeGenel',
        [switch]$DryRun,
        [switch]$Json
    )
    switch ($Eylem.ToLowerInvariant()) {
        { $_ -in @('ac', 'baslat', 'on', 'start') } {
            dpi-baslat -DpiProfile $Profil -DryRun:$DryRun
        }
        { $_ -in @('kapat', 'durdur', 'off', 'stop') } {
            dpi-durdur -DryRun:$DryRun
        }
        { $_ -in @('tara', 'test', 'scan') } {
            sansur-tara -Json:$Json
        }
        default {
            dpi-durum -Json:$Json
        }
    }
}

