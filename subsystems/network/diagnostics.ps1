# ==============================================================================
#  ARSENIK CLI - NETWORK / PORTS, IP & DPI
# ==============================================================================

function global:ports {
    <#
    .SYNOPSIS
        Acik dinleme portlarini ve surecleri listeler. Opsiyonel -Filter ile port/surec filtreler.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string]$Filter = ''
    )

    Write-ArsenikBanner -Title 'ACIK DINLEME PORTLARI (TCP LISTEN)' -Accent 'Amber'

    $procMap = @{}
    Get-Process -ErrorAction SilentlyContinue | ForEach-Object { $procMap[$_.Id] = $_.ProcessName }

    $listeners = [System.Collections.Generic.List[object]]::new()
    if (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue) {
        Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | ForEach-Object {
            $pName = if ($procMap.ContainsKey([int]$_.OwningProcess)) { $procMap[[int]$_.OwningProcess] } else { 'Bilinmiyor' }
            $scope = if ($_.LocalAddress -in @('127.0.0.1', '::1')) { 'Yerel (Localhost)' } else { 'TUM AG (Disa Acik)' }
            $listeners.Add([pscustomobject]@{ Proto = 'TCP'; Port = [int]$_.LocalPort; Address = $_.LocalAddress; PID = $_.OwningProcess; Process = $pName; Scope = $scope })
        }
    }
    $sorted = @($listeners | Sort-Object Port)
    if (-not [string]::IsNullOrWhiteSpace($Filter)) {
        $f = $Filter.Trim().ToLowerInvariant()
        $sorted = @($sorted | Where-Object { ("$($_.Port)" -like "*$f*") -or ($_.Process.ToLowerInvariant() -like "*$f*") })
    }

    Write-Host ("  {0,-5} {1,-7} {2,-18} {3,-8} {4,-22} {5}" -f 'PROTO', 'PORT', 'YEREL ADRES', 'PID', 'ISLEM', 'KAPSAM') -ForegroundColor Gray
    Write-Host ("  {0}" -f (([string]$global:ArsenikGlyphs.H) * 76)) -ForegroundColor DarkGray
    foreach ($item in $sorted) {
        $color = if ($item.Scope -like '*TUM AG*') { [ConsoleColor]::Yellow } else { [ConsoleColor]::Green }
        Write-Host ("  {0,-5} {1,-7} {2,-18} {3,-8} {4,-22} {5}" -f $item.Proto, $item.Port, $item.Address, $item.PID, $item.Process, $item.Scope) -ForegroundColor $color
    }
    Write-Host ("`n  Toplam Dinleyici: {0}  (Kapat: killport <port>)" -f $sorted.Count) -ForegroundColor Cyan
    Write-Host ''
}

function global:portlar      { ports @args }

function global:suphe        { ports @args }

function global:acik-portlar { ports @args }

# Port ve Ag Araclar (findport / killport / flushdns / myip)
function global:killport {
    [CmdletBinding()]
    param(
        # Tab: yalniz BU oturumun sureclerinin dinledigi portlar. killport sahibini sormadan zorla
        # sonlandirir; 135 (RpcSs), lsass ya da wininit portlarini onermek bir Enter ile sistemi
        # yeniden baslatmaya ya da mavi ekrana goturebilirdi. (Yalniz Tab'a basildiginda okunur.)
        [Parameter(Mandatory = $true, Position = 0)]
        [ArgumentCompleter({ param($commandName, $parameterName, $wordToComplete) $null = $commandName, $parameterName; Get-KaanProfileListeningPort -WordToComplete $wordToComplete -CurrentSessionOnly })]
        [int]$Port
    )
    $conns = @(Get-NetTCPConnection -LocalPort $Port -ErrorAction SilentlyContinue)
    if ($conns.Count -eq 0) {
        Write-Host "  Port $Port uzerinde dinleyen aktif surec bulunamadi." -ForegroundColor Green
        return
    }
    $conns | ForEach-Object {
        $procId = [int]$_.OwningProcess
        if ($procId -gt 4) {
            Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue
            Write-Host ("  [OK] Port {0} kullanan PID {1} sonlandirildi." -f $Port, $procId) -ForegroundColor Green
        } else {
            Write-Warning "Sistem cekirdek islemi (PID <= 4) korunuyor, sonlandirilamaz."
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
        [int]$Port
    )
    begin {
        # Get-NetTCPConnection | findport ayni portu IPv4 ve IPv6 icin ayri ayri getirir; her port bir kez sorgulanir
        $seenPorts = New-Object 'System.Collections.Generic.HashSet[int]'
    }
    process {
        if (-not $seenPorts.Add($Port)) { return }
        $conns = @(Get-NetTCPConnection -LocalPort $Port -ErrorAction SilentlyContinue)
        if ($conns.Count -eq 0) { Write-Host "  Port $Port uzerinde dinleyen surec yok." -ForegroundColor Green; return }
        foreach ($c in $conns) {
            $p = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
            Write-Host ("  Port {0} -> PID: {1} ({2})" -f $Port, $c.OwningProcess, $(if ($p) { $p.ProcessName } else { 'Bilinmiyor' })) -ForegroundColor Cyan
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
    param()
    $ctx = Get-ArsenikNetworkContext
    $sepDot = [char]0x00B7
    $locStr = @($ctx.City, $ctx.Region, $ctx.Country | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_ -ne '--' }) -join ', '
    $wanStr = if (-not [string]::IsNullOrWhiteSpace($ctx.ExternalIpv6)) { "{0} | IPv6: {1}" -f $ctx.ExternalIp, $ctx.ExternalIpv6 } else { $ctx.ExternalIp }
    $ispStr = if ($ctx.ASN) { "{0} $sepDot {1}" -f $ctx.ASN, $ctx.ISP } else { $ctx.ISP }
    $nicStr = "{0} [{1}] $sepDot {2}" -f $ctx.AdapterName, $ctx.Medium, $ctx.LinkSpeed
    $localDisp = if (-not [string]::IsNullOrWhiteSpace($ctx.LocalIpCidr) -and $ctx.LocalIpCidr -ne '--') { $ctx.LocalIpCidr } else { $ctx.LocalIp }
    $localGwStr = "{0} -> {1}" -f $localDisp, $ctx.Gateway
    $sysDnsStr = if (-not [string]::IsNullOrWhiteSpace($ctx.LocalDnsProxy)) { "{0} [{1}]" -f $ctx.SystemDns, $ctx.LocalDnsProxy } else { $ctx.SystemDns }
    $allSysDnsJoined = if ($ctx.AllSystemDns -and @($ctx.AllSystemDns).Count -gt 0) { @($ctx.AllSystemDns) -join ', ' } else { '' }
    $egMetaParts = @($ctx.EgressDnsPtr, $ctx.DnsProvider, $ctx.DnsProtocol, $ctx.DnsServerPoP | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $dnsOutStr = if ($egMetaParts.Count -gt 0) { "{0} ({1})" -f $ctx.EgressDns, ($egMetaParts -join " $sepDot ") } else { $ctx.EgressDns }
    $protoStr = if (-not [string]::IsNullOrWhiteSpace($ctx.HttpProtocol)) { $ctx.HttpProtocol } else { '--' }
    $mtuStr   = if ($null -ne $ctx.MtuBytes) { "$($ctx.MtuBytes) B" } else { '--' }
    $ipv6Str  = if ($ctx.IPv6Enabled -and $ctx.IPv6Address) { "Aktif ($($ctx.IPv6Address))" } else { 'Yok (IPv4)' }

    Write-ArsenikSection -Title 'AG & IP KIMLIGI' -Accent 'Cyan'
    Write-ArsenikKV -Key 'Dis IP (WAN)'     -Value $wanStr -ValueColor 'Green'
    Write-ArsenikKV -Key 'Lokasyon'         -Value $(if ($locStr) { $locStr } else { '--' }) -ValueColor 'Text'
    Write-ArsenikKV -Key 'ISS / ASN'        -Value $ispStr -ValueColor 'Text'
    Write-ArsenikKV -Key 'Bagdastirici'     -Value $nicStr -ValueColor 'Cyan'
    Write-ArsenikKV -Key 'Yerel IP / Gecit' -Value $localGwStr -ValueColor 'Cyan'
    $otherLocalIps = @($ctx.AllLocalIps | Where-Object { $_ -and (-not $_.StartsWith("$localDisp ", [StringComparison]::OrdinalIgnoreCase)) -and ($_ -ne $localDisp) })
    if ($otherLocalIps.Count -gt 0) {
        Write-ArsenikKV -Key 'Diger Yerel IP' -Value $otherLocalIps[0] -ValueColor 'Muted'
        for ($li = 1; $li -lt $otherLocalIps.Count; $li++) {
            Write-ArsenikKV -Key ' ' -Value $otherLocalIps[$li] -ValueColor 'Muted'
        }
    }
    if ($ctx.AllGateways -and @($ctx.AllGateways).Count -gt 1) {
        Write-ArsenikKV -Key 'Tum Gecitler' -Value (@($ctx.AllGateways) -join ', ') -ValueColor 'Muted'
    }
    Write-ArsenikKV -Key 'Sistem DNS'       -Value $sysDnsStr -ValueColor 'Amber'
    if ($allSysDnsJoined -and $allSysDnsJoined -ne $ctx.SystemDns) {
        Write-ArsenikKV -Key 'Tum Sistem DNS' -Value $allSysDnsJoined -ValueColor 'Amber'
    }
    if ($ctx.DohServers -and @($ctx.DohServers).Count -gt 0) {
        $dohArr = @($ctx.DohServers)
        Write-ArsenikKV -Key 'DoH Sunuculari' -Value $dohArr[0] -ValueColor 'Cyan'
        for ($di = 1; $di -lt $dohArr.Count; $di++) {
            Write-ArsenikKV -Key ' ' -Value $dohArr[$di] -ValueColor 'Cyan'
        }
    }
    Write-ArsenikKV -Key 'Cikis DNS'        -Value $dnsOutStr -ValueColor 'Green'
    if ($ctx.ColoIata) {
        Write-ArsenikKV -Key 'Cloudflare Edge' -Value ("{0} ({1}, {2})" -f $ctx.ColoIata, $ctx.ColoCity, $ctx.ColoCountry) -ValueColor 'Purple'
    }
    Write-ArsenikKV -Key 'Protokol / MTU'   -Value ("{0} $sepDot MTU {1} $sepDot IPv6: {2}" -f $protoStr, $mtuStr, $ipv6Str) -ValueColor 'Text'
    Write-ArsenikSectionEnd
    Write-Host ''
}

function global:benim-ip { myip }


#  DPI & SANSUR YONETIMI (GoodbyeDPI / Erisim Testi)
# ==============================================================================
function global:dpi-durum {
    [CmdletBinding()]
    param()
    $svc = Get-Service -Name 'GoodbyeDPI_KaanSuite' -ErrorAction SilentlyContinue
    $status = if ($svc) { [string]$svc.Status } else { 'Kurulu Degil' }
    $driver = @(Get-Service -Name 'WinDivert*' -ErrorAction SilentlyContinue)
    $driverStatus = if ($driver.Count -gt 0) { ($driver | ForEach-Object { "$($_.Name): $($_.Status)" }) -join ', ' } else { 'Yok' }
    $stateFile = "$env:ProgramData\KaanToolbox\GoodbyeDPI\kaan-dpi-state.json"
    $profileName = if (Test-Path $stateFile) {
        try { (Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json).Profile } catch { 'Bilinmiyor' }
    } else { 'Bilinmiyor' }

    Write-ArsenikSection -Title 'DPI & SANSUR DURUMU' -Accent 'Cyan'
    Write-ArsenikKV -Key 'GoodbyeDPI Servisi' -Value $status       -ValueColor $(if ($status -eq 'Running') { 'Green' } else { 'Amber' })
    Write-ArsenikKV -Key 'WinDivert Surucusu' -Value $driverStatus -ValueColor 'Muted'
    Write-ArsenikKV -Key 'Aktif ISP Profili'  -Value $profileName  -ValueColor 'Cyan'
    Write-ArsenikSectionEnd
    Write-Host ''
}

function global:sansur-tara {
    if (Get-KaanUtilRoot) {
        if (Import-KaanProfileFunction -Name 'Test-KaanCensorshipStatus') {
            Write-Host "  [DPI] Filtrelenen uclara baglanti test ediliyor..." -ForegroundColor Cyan
            Test-KaanCensorshipStatus
        }
        return
    }
    Write-Host "  [DPI] Temel erisim testi yapiliyor (Discord, Roblox, ECH)..." -ForegroundColor Cyan
    $testEndpoints = @(
        @{ Name = 'Discord Web';    Url = 'https://discord.com' },
        @{ Name = 'Roblox API';     Url = 'https://www.roblox.com' },
        @{ Name = 'Cloudflare ECH'; Url = 'https://crypto.cloudflare.com/cdn-cgi/trace' }
    )
    foreach ($ep in $testEndpoints) {
        try {
            $resp = Invoke-WebRequest -Uri $ep.Url -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop
            Write-Host ("  {0,-18} : ERISILEBILIR (HTTP {1})" -f $ep.Name, $resp.StatusCode) -ForegroundColor Green
        } catch {
            Write-Host ("  {0,-18} : ENGELLENMIS / ZAMAN ASIMI" -f $ep.Name) -ForegroundColor Yellow
        }
    }
}

function global:dpi-tara { sansur-tara @args }

function global:dpi-baslat {
    [CmdletBinding()]
    param(
        [ValidateSet('TurkTelekom', 'TurkNet', 'TurkNetTtl4', 'Superonline', 'SuperonlineAlt2', 'SuperonlineAlt4', 'Vodafone',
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
    if ((Test-KaanProfileElevated -Command 'dpi-durdur' -Arguments $forwarded) -and (Import-KaanProfileFunction -Name 'Remove-KaanGoodbyeDpi')) {
        Remove-KaanGoodbyeDpi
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
        [switch]$DryRun
    )
    switch ($Eylem.ToLowerInvariant()) {
        { $_ -in @('ac', 'baslat', 'on', 'start') } {
            dpi-baslat -DpiProfile $Profil -DryRun:$DryRun
        }
        { $_ -in @('kapat', 'durdur', 'off', 'stop') } {
            dpi-durdur -DryRun:$DryRun
        }
        { $_ -in @('tara', 'test', 'scan') } {
            sansur-tara
        }
        default {
            dpi-durum
        }
    }
}

