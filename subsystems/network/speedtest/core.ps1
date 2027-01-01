# ==============================================================================
#  ARSENIK CLI - NETWORK / SPEEDTEST CORE HELPERS
# ==============================================================================
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name kept for backward compatibility.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseOutputTypeCorrectly', '', Justification = 'Function returns composite, nullable, or -Json switch-dependent output.')]
param()

function global:Test-BinaryTrust {
    [OutputType([bool])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$ExpectedPublisher = ''
    )
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $false }

        # 1. Reparse Point / Symbolic Link cozumleme
        $resolvedPath = $Path
        try {
            $item = Get-Item -LiteralPath $Path -ErrorAction Stop
            if ($item.LinkType -and $item.Target) {
                $target = $item.Target
                if ($target -is [array]) { $target = $target[0] }
                $candTarget = if ([System.IO.Path]::IsPathRooted([string]$target)) {
                    [string]$target
                } else {
                    [System.IO.Path]::GetFullPath([System.IO.Path]::Combine((Split-Path -Parent $Path), [string]$target))
                }
                if (Test-Path -LiteralPath $candTarget) {
                    $resolvedPath = $candTarget
                }
            } elseif ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
                if ([System.Environment]::Version.Major -ge 6) {
                    $linkTarget = [System.IO.File]::ResolveLinkTarget($Path, $true)
                    if ($linkTarget -and (Test-Path -LiteralPath $linkTarget.FullName)) {
                        $resolvedPath = $linkTarget.FullName
                    }
                }
            }
        } catch { $null = $_ }

        if (-not (Test-Path -LiteralPath $resolvedPath)) { return $false }

        # 2. Authenticode Dijital Imza Denetimi
        $sig = $null
        try {
            $sig = Get-AuthenticodeSignature -LiteralPath $resolvedPath -ErrorAction SilentlyContinue
        } catch { $null = $_ }

        if ($sig -and $sig.Status -eq 'Valid') {
            if ($ExpectedPublisher) {
                $subject = if ($sig.SignerCertificate) { [string]$sig.SignerCertificate.Subject } else { '' }
                if ($subject -like $ExpectedPublisher) {
                    return $true
                } else {
                    Write-Host "  [IMZA] Imza gecerli ama yayinci beklenenden farkli: $(Split-Path $resolvedPath -Leaf) -> $subject" -ForegroundColor Yellow
                    return $false
                }
            }
            return $true
        }

        # 3. Bilinen Resmi Imzasiz CLI Araclari Icin Guvenli Dogrulama
        $leaf = Split-Path $resolvedPath -Leaf
        if ($leaf -ieq 'speedtest.exe') {
            # Eger symlink ise hedefini cozumle (dizi ve goreli hedef guvenli)
            $targetPath = $resolvedPath
            try {
                $item = Get-Item -LiteralPath $resolvedPath -ErrorAction SilentlyContinue
                if ($item -and $item.Target) {
                    $rawTarget = [string](@($item.Target)[0])
                    if (-not [string]::IsNullOrWhiteSpace($rawTarget)) {
                        $targetPath = if ([System.IO.Path]::IsPathRooted($rawTarget)) {
                            $rawTarget
                        } else {
                            [System.IO.Path]::GetFullPath([System.IO.Path]::Combine((Split-Path -Parent $resolvedPath), $rawTarget))
                        }
                    }
                }
            } catch { $null = $_ }

            $trustedHashes = @(
                'C73C4AC2A7CDC48829FE0F9D7EC91CA41C8B434490D4EB3205AAD69C7AA3B921', # v1.2.0.84 x64
                '2EAEAE1C0DDC5E5830E53F9FDB5437B1B1E383921E90E2D122F0EC2555EC2945', # v1.1.1 x64
                'CF2886E2024ED53C8D40BF6BF167576DA6CA2DCB2C793A602B73489BF3F7EF81'  # v1.0.0 x64
            )
            $currentHash = ''
            try {
                $currentHash = (Get-FileHash -LiteralPath $targetPath -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant()
            } catch {
                try { $currentHash = (Get-FileHash -LiteralPath $resolvedPath -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant() } catch { $null = $_ }
            }

            if ($currentHash -and ($trustedHashes -contains $currentHash)) {
                return $true
            }
        }

        $statusText = if ($sig) { $sig.Status } else { 'yok' }
        Write-Host "  [IMZA] Gecersiz/eksik Authenticode imzasi: $(Split-Path $Path -Leaf) (Durum: $statusText)" -ForegroundColor Yellow
        return $false
    }
    catch {
        Write-Host "  [IMZA] Imza dogrulanamadi ($(Split-Path $Path -Leaf)): $($_.Exception.Message)" -ForegroundColor Yellow
        return $false
    }
}

function global:Find-KaanProfileOoklaSpeedtestExe {
    <#
    .SYNOPSIS
        Resmi Ookla Speedtest CLI ikili dosyasini arar ve guvenilirligini dogrular.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $cmd = Get-Command speedtest.exe -ErrorAction SilentlyContinue
    $exe = if ($cmd) { $cmd.Source } else { $null }
    if (-not $exe) {
        $hasValidPathDir = $false
        if ($env:PATH) {
            foreach ($p in ($env:PATH -split ';')) {
                if ($p -and [System.IO.Directory]::Exists($p.Trim())) {
                    $hasValidPathDir = $true
                    break
                }
            }
        }
        if ($hasValidPathDir) {
            $candidates = @(
                "$env:LOCALAPPDATA\Microsoft\WinGet\Links\speedtest.exe",
                "$env:ProgramFiles\Speedtest\speedtest.exe",
                "$env:LOCALAPPDATA\Programs\speedtest\speedtest.exe"
            )
            foreach ($cand in $candidates) {
                if (Test-Path -LiteralPath $cand) { $exe = $cand; break }
            }
        }
    }

    if ($exe -and (Test-Path -LiteralPath $exe)) {
        if (Test-BinaryTrust -Path $exe -ExpectedPublisher "*Ookla*") {
            return $exe
        }
    }
    return $null
}

function global:Get-KaanProfileDefaultGateway {
    <#
    .SYNOPSIS
        Etkin IPv4 ag gecitlerini dondurur (ayni adres bir kez).
    .DESCRIPTION
        Get-NetRoute bir CIM sorgusudur (~0,5 s ve NetTCPIP modulu); .NET'in arayuz listesi ayni
        bilgiyi modul yuklemeden, milisaniyeler icinde verir. Yalniz calisan, geri dongu ve tunel
        olmayan arayuzler ile 0.0.0.0 olmayan gecitler sayilir.
    #>
    [CmdletBinding()]
    param()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($nic in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($nic.OperationalStatus -ne [System.Net.NetworkInformation.OperationalStatus]::Up) { continue }
        if ($nic.NetworkInterfaceType -in @([System.Net.NetworkInformation.NetworkInterfaceType]::Loopback, [System.Net.NetworkInformation.NetworkInterfaceType]::Tunnel)) { continue }
        foreach ($gateway in $nic.GetIPProperties().GatewayAddresses) {
            $address = $gateway.Address
            if ($address.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork -or $address.Equals([System.Net.IPAddress]::Any)) { continue }
            if ($seen.Add($address.ToString())) { $address.ToString() }
        }
    }
}

function global:Measure-KaanProfileLatency {
    <#
    .SYNOPSIS
        Hedeflere paralel ICMP yankisi gonderir; gecikme, jitter ve kaybi olcer.
    .DESCRIPTION
        Her turda tum hedeflere ayni anda birer yanki gider (her hedefin kendi Ping nesnesi) ve tur,
        en yavas yanit ya da zaman asimi kadar surer: sure hedef sayisiyla degil tur sayisiyla buyur.
        Jitter, ayni hedefin ardisik yanitlari arasindaki farklarin ortalamasidir (RFC 3550'deki
        anlamiyla); farkli sunucularin pingleri arasindaki fark degildir. Yanit gelmeyen hedefte Min,
        Ortalama, Maks ve Jitter bos kalir, Kayip %100 olur.
    .PARAMETER Target
        Name ve Address alanli nesneler (hashtable da olur).
    .PARAMETER Count
        Hedef basina yanki sayisi.
    .PARAMETER TimeoutMs
        Tek yankinin zaman asimi.
    .PARAMETER IntervalMs
        Turlar arasindaki bekleme.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object[]]$Target,
        [ValidateRange(1, 100)][int]$Count = 10,
        [ValidateRange(100, 10000)][int]$TimeoutMs = 1000,
        [ValidateRange(0, 5000)][int]$IntervalMs = 100
    )
    $targets = @($Target)
    $samples = @(foreach ($t in $targets) { , [System.Collections.Generic.List[double]]::new() })
    $pingers = @(foreach ($t in $targets) { [System.Net.NetworkInformation.Ping]::new() })
    try {
        # A target that has not answered the first three rounds is not asked again: one host that
        # drops ICMP would otherwise hold every round for the full timeout (~11 s for 10 rounds)
        $silent = @(foreach ($t in $targets) { $false })
        for ($round = 0; $round -lt $Count; $round++) {
            $tasks = @(for ($i = 0; $i -lt $targets.Count; $i++) {
                if ($silent[$i]) { $null; continue }
                try { $pingers[$i].SendPingAsync([string]$targets[$i].Address, $TimeoutMs) }
                catch {
                    # Still busy with a request that outlived the wait: a fresh Ping, this echo lost
                    $pingers[$i].Dispose()
                    $pingers[$i] = [System.Net.NetworkInformation.Ping]::new()
                    $null
                }
            })
            $pending = @($tasks | Where-Object { $null -ne $_ })
            if ($pending.Count) {
                try { [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$pending, $TimeoutMs + 200) } catch { $null = $_ }
            }
            for ($i = 0; $i -lt $targets.Count; $i++) {
                $task = $tasks[$i]
                if ($null -ne $task -and $task.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion -and $task.Result.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                    $samples[$i].Add([double]$task.Result.RoundtripTime)
                }
                if ($round -eq 2 -and $samples[$i].Count -eq 0) { $silent[$i] = $true }
            }
            if ($IntervalMs -gt 0 -and ($round + 1) -lt $Count) {
                Start-Sleep -Milliseconds $IntervalMs
            }
        }
    } finally {
        foreach ($p in $pingers) { $p.Dispose() }
    }

    for ($i = 0; $i -lt $targets.Count; $i++) {
        $rtts = $samples[$i]
        $jitter = $null
        if ($rtts.Count -gt 1) {
            $diffs = for ($k = 1; $k -lt $rtts.Count; $k++) { [math]::Abs($rtts[$k] - $rtts[$k - 1]) }
            $jitter = [math]::Round(($diffs | Measure-Object -Average).Average, 1)
        }
        $p95 = if ($rtts.Count -gt 0) {
            $p95Raw = Get-KaanProfilePercentile -Values $rtts.ToArray() -Percentile 0.95
            if ($null -ne $p95Raw) { [math]::Round($p95Raw, 1) } else { $null }
        } else { $null }
        [pscustomobject]@{
            Name     = [string]$targets[$i].Name
            Address  = [string]$targets[$i].Address
            MinMs    = if ($rtts.Count) { ($rtts | Measure-Object -Minimum).Minimum } else { $null }
            AvgMs    = if ($rtts.Count) { [math]::Round(($rtts | Measure-Object -Average).Average, 1) } else { $null }
            MaxMs    = if ($rtts.Count) { ($rtts | Measure-Object -Maximum).Maximum } else { $null }
            P95Ms    = $p95
            JitterMs = $jitter
            LossPct  = [math]::Round(100 * ($Count - $rtts.Count) / $Count, 0)
            Replies  = $rtts.Count
        }
    }
}

function global:Get-KaanProfileBufferbloatGrade {
    <#
    .SYNOPSIS
        Yuk altindaki gecikme artisindan (ms) Waveform tarzi not: A+ <=5, A <=15, B <=30, C <=60, D <=100, F.
    .DESCRIPTION
        Esikler Waveform Bufferbloat test metodolojisiyle uyumludur:
        <= 5 ms  : A+
        <= 15 ms : A
        <= 30 ms : B
        <= 60 ms : C
        <= 100 ms: D
        > 100 ms : F
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()][object]$DeltaMs,
        [AllowNull()][object]$DeltaDownMs,
        [AllowNull()][object]$DeltaUpMs
    )
    if ($null -ne $DeltaDownMs -or $null -ne $DeltaUpMs) {
        $dDown = if ($null -ne $DeltaDownMs) { [double]$DeltaDownMs } else { 0.0 }
        $dUp   = if ($null -ne $DeltaUpMs)   { [double]$DeltaUpMs }   else { 0.0 }
        $d = [math]::Max($dDown, $dUp)
    } elseif ($null -ne $DeltaMs) {
        $d = [double]$DeltaMs
    } else {
        return 'Olculemedi'
    }

    if ($d -le 5.0) { 'A+' }
    elseif ($d -le 15.0) { 'A' }
    elseif ($d -le 30.0) { 'B' }
    elseif ($d -le 60.0) { 'C' }
    elseif ($d -le 100.0) { 'D' }
    else { 'F' }
}

function global:Get-KaanProfilePercentile {
    <#
    .SYNOPSIS
        Siralanmis orneklerden dogrusal aradegerli yuzdelik (0..1); ornek yoksa $null.
    #>
    [CmdletBinding()]
    [OutputType([double])]
    param([double[]]$Values, [ValidateRange(0.0, 1.0)][double]$Percentile)
    $sorted = @($Values | Sort-Object)
    if ($sorted.Count -eq 0) { return $null }
    $position = ($sorted.Count - 1) * $Percentile
    $low = [math]::Floor($position)
    $high = [math]::Ceiling($position)
    if ($low -eq $high) { return [double]$sorted[$low] }
    return [double]($sorted[$low] + ($sorted[$high] - $sorted[$low]) * ($position - $low))
}

function global:Ensure-ArsenikFastBench {
    [CmdletBinding()]
    [OutputType([bool])]
    param()
    if ('ArsenikFastBenchV2' -as [type]) { return $true }
    try { Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue } catch { $null = $_ }
    $fastCs = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;

public static class ArsenikFastBenchV2
{
    private static string _lastWaitDiagnostic = string.Empty;
    public static string LastWaitDiagnostic { get { return _lastWaitDiagnostic; } }

    public static double MeasureMbps(HttpClient client, string[] urls, int workers, int warmupMs, int measureMs, bool appendRange)
    {
        if (client == null || urls == null || urls.Length == 0 || workers <= 0 || measureMs <= 0) return 0.0;
        if (warmupMs < 0) warmupMs = 0;
        long measuredBytes = 0;
        int measuring = 0;
        var cts = new CancellationTokenSource(warmupMs + measureMs + 3000);
        var token = cts.Token;
        bool disposeCtsNow = false;
        try
        {
            var tasks = new Task[workers];
            for (int i = 0; i < workers; i++)
            {
                string baseUrl = urls[i % urls.Length];
                string reqUrl = baseUrl;
                if (appendRange)
                {
                    string sep = baseUrl.Contains("?") ? "&" : "?";
                    reqUrl = baseUrl + sep + "range=0-26214399";
                }
                tasks[i] = Task.Run(async () =>
                {
                    var buf = new byte[65536];
                    while (!token.IsCancellationRequested)
                    {
                        try
                        {
                            using (var resp = await client.GetAsync(reqUrl, HttpCompletionOption.ResponseHeadersRead, token).ConfigureAwait(false))
                            {
                                if (!resp.IsSuccessStatusCode) break;
                                using (var st = await resp.Content.ReadAsStreamAsync().ConfigureAwait(false))
                                {
                                    int n;
                                    while ((n = await st.ReadAsync(buf, 0, buf.Length, token).ConfigureAwait(false)) > 0)
                                    {
                                        if (Interlocked.CompareExchange(ref measuring, 0, 0) == 1)
                                            Interlocked.Add(ref measuredBytes, n);
                                    }
                                }
                            }
                        }
                        catch (OperationCanceledException) { break; }
                        catch (ObjectDisposedException) { break; }
                        catch (HttpRequestException) { break; }
                        catch (IOException) { break; }
                    }
                });
            }
            if (warmupMs > 0) Thread.Sleep(warmupMs);
            var sw = Stopwatch.StartNew();
            Interlocked.Exchange(ref measuring, 1);
            Thread.Sleep(measureMs);
            Interlocked.Exchange(ref measuring, 0);
            sw.Stop();
            cts.Cancel();
            _lastWaitDiagnostic = string.Empty;
            try
            {
                bool completed = Task.WaitAll(tasks, 1500);
                disposeCtsNow = completed;
                if (!completed)
                {
                    _lastWaitDiagnostic = "Timeout waiting 1500ms for download worker tasks after cancellation.";
                    Task.WhenAll(tasks).ContinueWith(_ => { try { cts.Dispose(); } catch { } });
                }
            }
            catch (AggregateException aggEx)
            {
                disposeCtsNow = true;
                var nonCancelErrors = new List<string>();
                foreach (var inner in aggEx.Flatten().InnerExceptions)
                {
                    if (!(inner is OperationCanceledException))
                    {
                        nonCancelErrors.Add(inner.GetType().Name + ": " + inner.Message);
                    }
                }
                if (nonCancelErrors.Count > 0)
                {
                    _lastWaitDiagnostic = "Worker task fault(s): " + string.Join(" | ", nonCancelErrors.ToArray());
                }
                else
                {
                    _lastWaitDiagnostic = "Worker tasks cancelled cleanly.";
                }
            }
            if (measuredBytes <= 0 || sw.Elapsed.TotalMilliseconds < 100) return 0.0;
            return ((measuredBytes * 8.0) / sw.Elapsed.TotalSeconds) / 1000000.0;
        }
        finally
        {
            if (disposeCtsNow) { try { cts.Dispose(); } catch { } }
        }
    }
}
'@
    try {
        if ($PSVersionTable.PSEdition -eq 'Core') {
            Add-Type -TypeDefinition $fastCs -ErrorAction Stop
        } else {
            Add-Type -TypeDefinition $fastCs -ReferencedAssemblies @('System.Net.Http') -ErrorAction Stop
        }
        return [bool]('ArsenikFastBenchV2' -as [type])
    } catch {
        Write-KaanProfileTrace -Scope 'FastBench' -Message "ArsenikFastBenchV2 derlenemedi: $($_.Exception.Message)"
        return $false
    }
}

function global:New-ArsenikHttpClient {
    [CmdletBinding()]
    param(
        [ValidateRange(1, 600)]
        [int]$TimeoutSec = 60,
        [switch]$PreferHttp2
    )
    try { Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue } catch { $null = $_ }
    if (-not ('System.Net.Http.HttpClient' -as [type])) { return $null }

    $socketsHandlerType = 'System.Net.Http.SocketsHttpHandler' -as [type]
    $versionPolicyType = 'System.Net.Http.HttpVersionPolicy' -as [type]
    if ($socketsHandlerType -and $versionPolicyType) {
        $handler = [System.Net.Http.SocketsHttpHandler]::new()
        $handler.PooledConnectionLifetime = [TimeSpan]::FromMinutes(2)
        $handler.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
        if ($PreferHttp2) {
            $handler.EnableMultipleHttp2Connections = $true
        }
        $client = [System.Net.Http.HttpClient]::new($handler, $true)
        if ($PreferHttp2) {
            $client.DefaultRequestVersion = [version]'2.0'
            $client.DefaultVersionPolicy = [System.Net.Http.HttpVersionPolicy]::RequestVersionOrLower
        } else {
            $client.DefaultRequestVersion = [version]'1.1'
            $client.DefaultVersionPolicy = [System.Net.Http.HttpVersionPolicy]::RequestVersionOrLower
        }
        $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
        $client.DefaultRequestHeaders.ExpectContinue = $false
        return $client
    }

    try {
        $secProto = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
        if ([Enum]::IsDefined([System.Net.SecurityProtocolType], 'Tls13')) {
            $secProto = $secProto -bor ([System.Net.SecurityProtocolType]'Tls13')
        }
        [System.Net.ServicePointManager]::SecurityProtocol = $secProto
    } catch { $null = $_ }
    if ([System.Net.ServicePointManager]::DefaultConnectionLimit -lt 32) {
        [System.Net.ServicePointManager]::DefaultConnectionLimit = 32
    }
    [System.Net.ServicePointManager]::Expect100Continue = $false

    $handler = [System.Net.Http.HttpClientHandler]::new()
    $handler.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
    $client = [System.Net.Http.HttpClient]::new($handler, $true)
    $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
    $client.DefaultRequestHeaders.ExpectContinue = $false
    return $client
}

function global:Get-ArsenikWaveformOfficialGrade {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()][object]$DeltaDownMs,
        [AllowNull()][object]$DeltaUpMs
    )
    if ($null -eq $DeltaDownMs -and $null -eq $DeltaUpMs) { return $null }
    $dDown = if ($null -ne $DeltaDownMs) { [double]$DeltaDownMs } else { 0.0 }
    $dUp   = if ($null -ne $DeltaUpMs)   { [double]$DeltaUpMs }   else { 0.0 }
    $d = [math]::Max($dDown, $dUp)
    if ($d -lt 5.0)       { 'A+' }
    elseif ($d -lt 30.0)  { 'A' }
    elseif ($d -lt 60.0)  { 'B' }
    elseif ($d -lt 200.0) { 'C' }
    elseif ($d -lt 400.0) { 'D' }
    else                  { 'F' }
}

function global:Invoke-ArsenikCooldown {
    [CmdletBinding()]
    param(
        [int]$Seconds = 4,
        [string]$Reason = 'Kuyruk & TCP penceresi sogutmasi'
    )
    if ($Seconds -le 0) { return }
    $t = $global:ArsenikTheme
    if (-not [Console]::IsOutputRedirected -and [Environment]::UserInteractive) {
        for ($s = $Seconds; $s -gt 0; $s--) {
            Write-Host ("`r  {0}Sogutma:{1} {2} ({3}s)   " -f $t.Muted, $t.Reset, $Reason, $s) -NoNewline
            Start-Sleep -Seconds 1
        }
        Write-Host "`r                                                                        `r" -NoNewline
    } else {
        Write-Host ("  {0}Sogutma:{1} {2}s ({3})" -f $t.Muted, $t.Reset, $Seconds, $Reason)
        Start-Sleep -Seconds $Seconds
    }
}

function global:Get-ArsenikNetworkContext {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        $HttpClient
    )

    $ctx = [ordered]@{
        ExternalIp    = '--'
        ExternalIpv6  = ''
        City          = '--'
        Region        = ''
        Country       = ''
        PostalCode    = ''
        ASN           = ''
        ISP           = '--'
        HttpProtocol  = ''
        ColoIata      = ''
        ColoCity      = ''
        ColoCountry   = ''
        AdapterName   = '--'
        AdapterDesc   = ''
        LinkSpeed     = '--'
        LinkMbps      = 0
        Medium        = 'Ethernet'
        LocalIp       = '--'
        LocalIpCidr   = '--'
        AllLocalIps   = @()
        Gateway       = '--'
        AllGateways   = @()
        SystemDns     = '--'
        AllSystemDns  = @()
        LocalDnsProxy = ''
        DohServers    = @()
        EgressDns     = '--'
        EgressDnsPtr  = ''
        DnsProvider   = 'Standart / ISS'
        DnsProtocol   = ''
        DnsServerPoP  = ''
        IPv6Enabled   = $false
        IPv6Address   = $null
        MtuBytes      = $null
        CgnatDetected = $false
        CgnatReason   = ''
    }

    # 1. Local adapter (default-route physical preferred), IPv4/IPv6/CIDR/MTU, Gateways, System DNS, Proxy & DoH
    # Fast path uses pure .NET NetworkInterface + Registry (<50ms in PS 5.1 & PS 7+) to avoid ~4.5s CIM module imports,
    # while honoring Function overrides when unit/E2E tests mock Get-NetAdapter / Get-DnsClient* / Resolve-DnsName.
    $testUserMockFn = {
        param([string]$FnName)
        $item = Get-Item -LiteralPath ("Function:\$FnName") -ErrorAction SilentlyContinue
        return ($null -ne $item -and [string]::IsNullOrEmpty([string]$item.ModuleName))
    }
    $hasMockNet     = & $testUserMockFn 'Get-NetAdapter'
    $hasMockRoute   = & $testUserMockFn 'Get-NetRoute'
    $hasMockIp      = & $testUserMockFn 'Get-NetIPAddress'
    $hasMockDns     = & $testUserMockFn 'Get-DnsClientServerAddress'
    $hasMockDoh     = & $testUserMockFn 'Get-DnsClientDohServerAddress'
    $hasMockUdp     = & $testUserMockFn 'Get-NetUDPEndpoint'
    $hasMockResolve = & $testUserMockFn 'Resolve-DnsName'
    $dnsWaitMs = 800
    try {
        if ($null -ne $HttpClient -and $HttpClient.PSObject.Properties['Timeout'] -and $HttpClient.Timeout -is [TimeSpan]) {
            $tMs = [int][math]::Floor($HttpClient.Timeout.TotalMilliseconds)
            if ($tMs -gt 0 -and $tMs -lt $dnsWaitMs) { $dnsWaitMs = $tMs }
        }
    } catch { $null = $_ }

    try {
        $excludedNicTypes = @(
            [System.Net.NetworkInformation.NetworkInterfaceType]::Loopback,
            [System.Net.NetworkInformation.NetworkInterfaceType]::Tunnel
        )
        $allNics = @()
        $upNics = @()
        if (-not $hasMockNet) {
            try {
                $allNics = @([System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces())
            } catch { $null = $_ }
            $upNics = @($allNics | Where-Object {
                $_.OperationalStatus -eq [System.Net.NetworkInformation.OperationalStatus]::Up -and
                ($_.NetworkInterfaceType -notin $excludedNicTypes)
            })
        }

        $localIpList = [System.Collections.Generic.List[string]]::new()
        $localIpSeen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $gwList = [System.Collections.Generic.List[string]]::new()
        $gwSeen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $dnsList = [System.Collections.Generic.List[string]]::new()
        $dnsSeen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $hasLoopbackDns = $false
        $matchedNic = $null

        if ($hasMockNet) {
            $upAdapters = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
            $upIfSet = [System.Collections.Generic.HashSet[int]]::new()
            foreach ($uaItem in $upAdapters) { [void]$upIfSet.Add([int]$uaItem.ifIndex) }

            $adapter = $null
            if ($hasMockRoute) {
                $defRoute = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
                    Sort-Object { $_.RouteMetric + $_.InterfaceMetric } | Select-Object -First 1
                if ($defRoute) {
                    $adapter = $upAdapters | Where-Object { $_.ifIndex -eq $defRoute.InterfaceIndex } | Select-Object -First 1
                }
            }
            if (-not $adapter) {
                $adapter = $upAdapters |
                    Where-Object { -not $_.Virtual -and -not [regex]::IsMatch([string]$_.InterfaceDescription, 'Loopback|Virtual|Npcap|Hyper-V|WSL', 'IgnoreCase, CultureInvariant') } |
                    Select-Object -First 1
            }
            if (-not $adapter) { $adapter = $upAdapters | Select-Object -First 1 }

            if ($adapter) {
                $ctx.AdapterName = [string]$adapter.Name
                $ctx.AdapterDesc = [string]$adapter.InterfaceDescription
                $ctx.LinkSpeed   = [string]$adapter.LinkSpeed
                if ([regex]::IsMatch([string]$adapter.MediaType, '802\.11|Wireless', 'IgnoreCase, CultureInvariant') -or
                    [regex]::IsMatch([string]$adapter.Name, 'Wi-Fi|WLAN', 'IgnoreCase, CultureInvariant')) {
                    $ctx.Medium = 'Wi-Fi'
                }
                $spdM = [regex]::Match($ctx.LinkSpeed, '([0-9]+(?:\.[0-9]+)?)\s*(Gbps|Mbps)', 'IgnoreCase, CultureInvariant')
                if ($spdM.Success) {
                    $spdVal = [double]$spdM.Groups[1].Value
                    $ctx.LinkMbps = if ([string]::Equals($spdM.Groups[2].Value, 'Gbps', [StringComparison]::OrdinalIgnoreCase)) { [int][math]::Round($spdVal * 1000) } else { [int][math]::Round($spdVal) }
                }
            }

            if ($hasMockIp) {
                $mockIps = @(Get-NetIPAddress -ErrorAction SilentlyContinue)
                foreach ($ipo in $mockIps) {
                    if (-not $ipo -or [string]::IsNullOrWhiteSpace([string]$ipo.IPAddress)) { continue }
                    $ipText = ([string]$ipo.IPAddress -replace '%.*$', '')
                    if ($ipText -eq '127.0.0.1' -or $ipText -eq '::1' -or
                        $ipText.StartsWith('fe80:', [StringComparison]::OrdinalIgnoreCase) -or
                        $ipText.StartsWith('169.254.', [StringComparison]::Ordinal)) { continue }
                    if ($upIfSet.Count -gt 0 -and $null -ne $ipo.PSObject.Properties['InterfaceIndex'] -and -not $upIfSet.Contains([int]$ipo.InterfaceIndex)) { continue }
                    $cidr = if ($null -ne $ipo.PSObject.Properties['PrefixLength'] -and [int]$ipo.PrefixLength -gt 0) { "$ipText/$($ipo.PrefixLength)" } else { $ipText }
                    $alias = if ($null -ne $ipo.PSObject.Properties['InterfaceAlias'] -and -not [string]::IsNullOrWhiteSpace([string]$ipo.InterfaceAlias)) { " [$($ipo.InterfaceAlias)]" } else { '' }
                    $entry = "$cidr$alias"
                    if ($localIpSeen.Add($entry)) { $localIpList.Add($entry) }
                    if ($adapter -and $null -ne $ipo.PSObject.Properties['InterfaceIndex'] -and [int]$ipo.InterfaceIndex -eq [int]$adapter.ifIndex) {
                        if ($ctx.LocalIp -eq '--' -and $ipText -notmatch ':') {
                            $ctx.LocalIp = $ipText
                            $ctx.LocalIpCidr = $cidr
                        }
                        if (-not $ctx.IPv6Enabled -and $ipText -match ':') {
                            $ctx.IPv6Address = $ipText
                            $ctx.IPv6Enabled = $true
                        }
                    }
                }
            }
        } else {
            $virtualRx = 'Loopback|Virtual|Npcap|Hyper-V|WSL|TAP-Windows|Wintun|ZeroTier|Tailscale'
            $hasIpv4Gw = {
                param($nicObj)
                try {
                    foreach ($g in $nicObj.GetIPProperties().GatewayAddresses) {
                        if ($g -and $g.Address -and $g.Address.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork -and -not $g.Address.Equals([System.Net.IPAddress]::Any)) {
                            return $true
                        }
                    }
                } catch { $null = $_ }
                return $false
            }
            $matchedNic = $upNics | Where-Object {
                (-not [regex]::IsMatch([string]$_.Description, $virtualRx, 'IgnoreCase, CultureInvariant')) -and (& $hasIpv4Gw $_)
            } | Select-Object -First 1
            if (-not $matchedNic) {
                $matchedNic = $upNics | Where-Object { & $hasIpv4Gw $_ } | Select-Object -First 1
            }
            if (-not $matchedNic) {
                $matchedNic = $upNics | Where-Object { -not [regex]::IsMatch([string]$_.Description, $virtualRx, 'IgnoreCase, CultureInvariant') } | Select-Object -First 1
            }
            if (-not $matchedNic) {
                $matchedNic = $upNics | Select-Object -First 1
            }

            if ($matchedNic) {
                $ctx.AdapterName = [string]$matchedNic.Name
                $ctx.AdapterDesc = [string]$matchedNic.Description
                if ($matchedNic.NetworkInterfaceType -eq [System.Net.NetworkInformation.NetworkInterfaceType]::Wireless80211 -or
                    [regex]::IsMatch([string]$matchedNic.Name, 'Wi-Fi|WLAN', 'IgnoreCase, CultureInvariant')) {
                    $ctx.Medium = 'Wi-Fi'
                }
                if ($matchedNic.Speed -gt 0) {
                    $mbps = [math]::Round(($matchedNic.Speed / 1000000.0), 1)
                    $ctx.LinkMbps = [int][math]::Round($mbps)
                    if ($mbps -ge 1000) {
                        $gbps = [math]::Round(($mbps / 1000.0), 1)
                        $gbpsTxt = if ($gbps -eq [math]::Floor($gbps)) { [string][int]$gbps } else { $gbps.ToString([System.Globalization.CultureInfo]::InvariantCulture) }
                        $ctx.LinkSpeed = "$gbpsTxt Gbps"
                    } else {
                        $ctx.LinkSpeed = "$([int][math]::Round($mbps)) Mbps"
                    }
                }
            }
        }

        # Collect local IPs, gateways, MTU, IPv6, and (when not mocked) System DNS from pure .NET NICs
        foreach ($nicItem in $upNics) {
            try {
                $ipProps = $nicItem.GetIPProperties()
                if (-not $ipProps) { continue }
                foreach ($gwa in $ipProps.GatewayAddresses) {
                    if (-not $gwa -or -not $gwa.Address) { continue }
                    $ga = $gwa.Address
                    if ($ga.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
                        if ($ga.Equals([System.Net.IPAddress]::Any)) { continue }
                        $gs = $ga.ToString()
                        if ($gwSeen.Add($gs)) { $gwList.Add($gs) }
                    } elseif ($ga.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6) {
                        if ($ga.Equals([System.Net.IPAddress]::IPv6Any)) { continue }
                        $gs = ($ga.ToString() -replace '%.*$', '')
                        if ($gs -and $gwSeen.Add($gs)) { $gwList.Add($gs) }
                    }
                }
                foreach ($ua in $ipProps.UnicastAddresses) {
                    if (-not $ua -or -not $ua.Address) { continue }
                    $addr = $ua.Address
                    $ipText = ($addr.ToString() -replace '%.*$', '')
                    if ([string]::IsNullOrWhiteSpace($ipText) -or $ipText -eq '127.0.0.1' -or $ipText -eq '::1' -or
                        $ipText.StartsWith('fe80:', [StringComparison]::OrdinalIgnoreCase) -or
                        $ipText.StartsWith('169.254.', [StringComparison]::Ordinal)) { continue }
                    $cidr = if ($ua.PrefixLength -gt 0) { "$ipText/$($ua.PrefixLength)" } else { $ipText }
                    $alias = if ($nicItem.Name) { " [$($nicItem.Name)]" } else { '' }
                    $entry = "$cidr$alias"
                    if ($localIpSeen.Add($entry)) { $localIpList.Add($entry) }
                    if ($matchedNic -and $nicItem.Id -eq $matchedNic.Id) {
                        if ($ctx.LocalIp -eq '--' -and $addr.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
                            $ctx.LocalIp = $ipText
                            $ctx.LocalIpCidr = $cidr
                        }
                        if (-not $ctx.IPv6Enabled -and $addr.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6 -and
                            -not $addr.IsIPv6LinkLocal -and -not $addr.IsIPv6Multicast -and -not [System.Net.IPAddress]::IsLoopback($addr) -and
                            -not $ipText.StartsWith('fc', [StringComparison]::OrdinalIgnoreCase) -and -not $ipText.StartsWith('fd', [StringComparison]::OrdinalIgnoreCase) -and
                            -not $addr.Equals([System.Net.IPAddress]::IPv6Any) -and -not $addr.Equals([System.Net.IPAddress]::IPv6None)) {
                            $ctx.IPv6Address = $ipText
                            $ctx.IPv6Enabled = $true
                        }
                    }
                }
                if (-not $hasMockDns) {
                    $nicDns = [System.Collections.Generic.List[string]]::new()
                    foreach ($da in $ipProps.DnsAddresses) {
                        if (-not $da) { continue }
                        $sStr = ($da.ToString() -replace '%.*$', '')
                        if ([string]::IsNullOrWhiteSpace($sStr) -or $sStr.StartsWith('fec0:0:0:ffff::', [StringComparison]::OrdinalIgnoreCase)) { continue }
                        if ($dnsSeen.Add($sStr)) {
                            $dnsList.Add($sStr)
                            if ($sStr -eq '127.0.0.1' -or $sStr -eq '::1' -or $sStr.StartsWith('127.', [StringComparison]::Ordinal)) {
                                $hasLoopbackDns = $true
                            }
                        }
                        if ($matchedNic -and $nicItem.Id -eq $matchedNic.Id -and $da.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
                            $nicDns.Add($sStr)
                        }
                    }
                    if ($matchedNic -and $nicItem.Id -eq $matchedNic.Id -and $ctx.SystemDns -eq '--' -and $nicDns.Count -gt 0) {
                        $ctx.SystemDns = ($nicDns -join ', ')
                    }
                }
            } catch { $null = $_ }
        }

        if (-not $matchedNic -and $upNics.Count -gt 0) {
            $matchedNic = $upNics[0]
        }
        if ($matchedNic) {
            try {
                $mProps = $matchedNic.GetIPProperties()
                if ($mProps) {
                    try {
                        $v4Props = $mProps.GetIPv4Properties()
                        if ($v4Props -and $v4Props.Mtu -gt 0) { $ctx.MtuBytes = [int]$v4Props.Mtu }
                    } catch {
                        try {
                            $v6Props = $mProps.GetIPv6Properties()
                            if ($v6Props -and $v6Props.Mtu -gt 0) { $ctx.MtuBytes = [int]$v6Props.Mtu }
                        } catch { $null = $_ }
                    }
                }
            } catch { $null = $_ }
        }

        $ctx.AllLocalIps = [string[]]$localIpList.ToArray()
        $ctx.AllGateways = [string[]]$gwList.ToArray()
        if ($gwList.Count -gt 0) {
            $v4Gw = $gwList | Where-Object { $_ -notmatch ':' } | Select-Object -First 1
            $ctx.Gateway = if ($v4Gw) { [string]$v4Gw } else { [string]$gwList[0] }
        } elseif (-not $hasMockNet) {
            $gw = Get-KaanProfileDefaultGateway | Select-Object -First 1
            if ($gw) {
                $ctx.Gateway = [string]$gw
                $ctx.AllGateways = @([string]$gw)
            }
        }

        # When Get-DnsClientServerAddress is mocked (tests), honor mock results cleanly
        if ($hasMockDns) {
            $allDnsEntries = @(Get-DnsClientServerAddress -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses -and $_.ServerAddresses.Count -gt 0 })
            foreach ($de in $allDnsEntries) {
                foreach ($sa in $de.ServerAddresses) {
                    $sStr = [string]$sa
                    if (-not [string]::IsNullOrWhiteSpace($sStr) -and $dnsSeen.Add($sStr)) {
                        $dnsList.Add($sStr)
                        if ($sStr -eq '127.0.0.1' -or $sStr -eq '::1' -or $sStr.StartsWith('127.', [StringComparison]::Ordinal)) {
                            $hasLoopbackDns = $true
                        }
                    }
                }
            }
        }
        $ctx.AllSystemDns = [string[]]$dnsList.ToArray()
        if ($ctx.SystemDns -eq '--' -and $dnsList.Count -gt 0) {
            $ctx.SystemDns = ($dnsList -join ', ')
        }

        # Local DNS Proxy detection on port 53 (when 127.0.0.1 or ::1 is in System DNS)
        if ($hasLoopbackDns -or $ctx.SystemDns -match '127\.0\.0\.1|::1') {
            try {
                $proxyHits = [System.Collections.Generic.List[string]]::new()
                $proxySeen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                if ($hasMockUdp) {
                    $eps = @(Get-NetUDPEndpoint -LocalPort 53 -ErrorAction SilentlyContinue)
                    if (& $testUserMockFn 'Get-NetTCPConnection') {
                        $eps += @(Get-NetTCPConnection -LocalPort 53 -State Listen -ErrorAction SilentlyContinue)
                    }
                    foreach ($ep in $eps) {
                        $la = [string]$ep.LocalAddress
                        if ($la -notlike '127.*' -and $la -notin @('::1', '0.0.0.0', '::')) { continue }
                        $owningPid = [int]$ep.OwningProcess
                        if ($owningPid -le 4) { continue }
                        $proc = Get-Process -Id $owningPid -ErrorAction SilentlyContinue
                        if ($proc -and -not [string]::IsNullOrWhiteSpace($proc.ProcessName)) {
                            $pName = if ($proc.ProcessName.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $proc.ProcessName } else { "$($proc.ProcessName).exe" }
                            $tag = "$pName ($la`:53)"
                            if ($proxySeen.Add($tag)) { $proxyHits.Add($tag) }
                        }
                    }
                } else {
                    $netstatExe = Join-Path $env:SystemRoot 'System32\netstat.exe'
                    $nsLines = @(& $netstatExe -ano 2>$null)
                    foreach ($nl in $nsLines) {
                        $lineText = [string]$nl
                        $m = [regex]::Match($lineText, '^\s*UDP\s+(\[?::1?\]?|127\.\d{1,3}\.\d{1,3}\.\d{1,3}|0\.0\.0\.0):53\s+\S+\s+(\d+)\s*$', 'IgnoreCase, CultureInvariant')
                        if (-not $m.Success) {
                            $m = [regex]::Match($lineText, '^\s*TCP\s+(\[?::1?\]?|127\.\d{1,3}\.\d{1,3}\.\d{1,3}|0\.0\.0\.0):53\s+\S+\s+(?:LISTENING|LISTEN)\s+(\d+)\s*$', 'IgnoreCase, CultureInvariant')
                        }
                        if (-not $m.Success) { continue }
                        $la = $m.Groups[1].Value.Trim('[', ']')
                        $owningPid = [int]$m.Groups[2].Value
                        if ($owningPid -le 4) { continue }
                        $proc = Get-Process -Id $owningPid -ErrorAction SilentlyContinue
                        if ($proc -and -not [string]::IsNullOrWhiteSpace($proc.ProcessName)) {
                            $pName = if ($proc.ProcessName.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $proc.ProcessName } else { "$($proc.ProcessName).exe" }
                            $tag = "$pName ($la`:53)"
                            if ($proxySeen.Add($tag)) { $proxyHits.Add($tag) }
                        }
                    }
                }
                if ($proxyHits.Count -gt 0) {
                    $ctx.LocalDnsProxy = ($proxyHits -join ', ')
                }
            } catch { $null = $_ }
        }

        # Windows DoH server rules: fast Registry path (<2ms) unless Get-DnsClientDohServerAddress is mocked
        try {
            $dohList = [System.Collections.Generic.List[string]]::new()
            $dohSeen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            if ($hasMockDoh) {
                foreach ($dh in @(Get-DnsClientDohServerAddress -ErrorAction SilentlyContinue)) {
                    if ($dh -and -not [string]::IsNullOrWhiteSpace([string]$dh.ServerAddress) -and -not [string]::IsNullOrWhiteSpace([string]$dh.DohTemplate)) {
                        $dhStr = "$($dh.ServerAddress) -> $($dh.DohTemplate)"
                        if ($dohSeen.Add($dhStr)) { $dohList.Add($dhStr) }
                    }
                }
            } else {
                $wkPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters\DohWellKnownServers'
                if ($dnsSeen.Count -gt 0 -and (Test-Path -LiteralPath $wkPath)) {
                    foreach ($sub in @(Get-ChildItem -LiteralPath $wkPath -ErrorAction SilentlyContinue)) {
                        if (-not $dnsSeen.Contains($sub.PSChildName)) { continue }
                        $props = Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue
                        $tpl = if ($props -and $props.PSObject.Properties['Template']) { [string]$props.Template } else { '' }
                        if (-not [string]::IsNullOrWhiteSpace($tpl)) {
                            $dhStr = "$($sub.PSChildName) -> $tpl"
                            if ($dohSeen.Add($dhStr)) { $dohList.Add($dhStr) }
                        }
                    }
                }
                $ifDohBase = 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters\InterfaceSpecificParameters'
                if (Test-Path -LiteralPath $ifDohBase) {
                    foreach ($ifKey in @(Get-ChildItem -LiteralPath $ifDohBase -ErrorAction SilentlyContinue)) {
                        foreach ($dohRel in @('DohInterfaceSettings\Doh', 'DohInterfaceSettings\Doh6')) {
                            $dohSub = Join-Path $ifKey.PSPath $dohRel
                            if (Test-Path -LiteralPath $dohSub) {
                                foreach ($srvKey in @(Get-ChildItem -LiteralPath $dohSub -ErrorAction SilentlyContinue)) {
                                    $sProps = Get-ItemProperty -LiteralPath $srvKey.PSPath -ErrorAction SilentlyContinue
                                    $tpl = if ($sProps -and $sProps.PSObject.Properties['DohTemplate']) { [string]$sProps.DohTemplate } elseif ($sProps -and $sProps.PSObject.Properties['Template']) { [string]$sProps.Template } else { '' }
                                    if (-not [string]::IsNullOrWhiteSpace($tpl)) {
                                        $dhStr = "$($srvKey.PSChildName) -> $tpl"
                                        if ($dohSeen.Add($dhStr)) { $dohList.Add($dhStr) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            $ctx.DohServers = [string[]]$dohList.ToArray()
        } catch { $null = $_ }
    } catch { $null = $_ }

    # 2. Actual Egress DNS Resolver (whoami.akamai.net) + fast reverse PTR (bounded by $dnsWaitMs <= 800ms)
    if ($hasMockResolve) {
        try {
            $eg = Resolve-DnsName -Name 'whoami.akamai.net' -Type A -QuickTimeout -ErrorAction Stop | Select-Object -First 1 -ExpandProperty IPAddress
            if ($eg) { $ctx.EgressDns = [string]$eg }
        } catch { $null = $_ }
    } else {
        try {
            $dnsTask = [System.Net.Dns]::GetHostAddressesAsync('whoami.akamai.net')
            if ($dnsTask.Wait($dnsWaitMs) -and $dnsTask.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion) {
                $v4Addr = @($dnsTask.Result | Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork }) | Select-Object -First 1
                if ($v4Addr) { $ctx.EgressDns = $v4Addr.ToString() }
            }
        } catch { $null = $_ }
    }
    if ($ctx.EgressDns -ne '--') {
        try {
            $ptrTask = [System.Net.Dns]::GetHostEntryAsync($ctx.EgressDns)
            if ($ptrTask.Wait($dnsWaitMs) -and $ptrTask.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion -and $ptrTask.Result -and $ptrTask.Result.HostName) {
                $ctx.EgressDnsPtr = [string]$ptrTask.Result.HostName
            }
        } catch { $null = $_ }
    }

    # 3. External IPv4/IPv6, Geolocation, ASN, ISP, Cloudflare Edge & DNS Protocol/PoP
    $probeTimeoutMs = 1500
    try {
        if ($null -ne $HttpClient -and $null -ne $HttpClient.PSObject.Properties['Timeout'] -and $HttpClient.Timeout -is [TimeSpan]) {
            $httpMs = [int][math]::Floor($HttpClient.Timeout.TotalMilliseconds)
            if ($httpMs -gt 0) {
                $probeTimeoutMs = [math]::Min(30000, [math]::Max(1500, $httpMs))
            }
        }
    } catch { $null = $_ }
    $fetchWithTimeout = {
        param($Client, [string]$Url, [int]$TimeoutMs = $probeTimeoutMs, [switch]$AcceptJson, [string]$Referer = '')
        if (-not $Client -or [string]::IsNullOrWhiteSpace($Url)) { return $null }
        $cts = [System.Threading.CancellationTokenSource]::new($TimeoutMs)
        $req = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, $Url)
        try {
            if ($null -ne $Client.PSObject.Properties['DefaultRequestVersion'] -and $null -ne $Client.DefaultRequestVersion) {
                $req.Version = $Client.DefaultRequestVersion
            }
            if ($null -ne $Client.PSObject.Properties['DefaultVersionPolicy'] -and $null -ne $Client.DefaultVersionPolicy) {
                $req.VersionPolicy = $Client.DefaultVersionPolicy
            }
            if ($AcceptJson) {
                $null = $req.Headers.TryAddWithoutValidation('Accept', 'application/json')
            }
            if (-not [string]::IsNullOrWhiteSpace($Referer)) {
                $null = $req.Headers.TryAddWithoutValidation('Referer', $Referer)
            }
            $resp = $Client.SendAsync($req, $cts.Token).GetAwaiter().GetResult()
            try {
                if ($resp -and $resp.IsSuccessStatusCode) {
                    return $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                }
            } finally {
                if ($resp) { $resp.Dispose() }
            }
        } catch {
            $null = $_
        } finally {
            $req.Dispose()
            $cts.Dispose()
        }
        return $null
    }

    $metaOk = $false
    $metaClient = $HttpClient
    $ownsClient = $false
    try {
        if (-not $metaClient -and ('System.Net.Http.HttpClient' -as [type])) {
            $metaClient = New-ArsenikHttpClient -TimeoutSec 5 -PreferHttp2
            if ($metaClient) {
                $metaClient.DefaultRequestHeaders.Add('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36')
                $ownsClient = $true
            }
        }
        if ($metaClient) {
            $rawMeta = & $fetchWithTimeout $metaClient 'https://speed.cloudflare.com/meta' $probeTimeoutMs -Referer 'https://speed.cloudflare.com/'
            if ($rawMeta -and $rawMeta.Trim().StartsWith('{')) {
                $m = $rawMeta | ConvertFrom-Json -ErrorAction Stop
                if ($m -and $m.clientIp) {
                    $ctx.ExternalIp   = [string]$m.clientIp
                    $ctx.City         = if ($m.city) { [string]$m.city } else { '--' }
                    $ctx.Region       = [string]$m.region
                    $ctx.Country      = [string]$m.country
                    $ctx.PostalCode   = [string]$m.postalCode
                    $ctx.ASN          = if ($m.asn) { "AS$($m.asn)" } else { '' }
                    $ctx.ISP          = if ($m.asOrganization) { [string]$m.asOrganization } else { '--' }
                    $ctx.HttpProtocol = [string]$m.httpProtocol
                    if ($m.colo) {
                        $ctx.ColoIata    = [string]$m.colo.iata
                        $ctx.ColoCity    = [string]$m.colo.city
                        $ctx.ColoCountry = [string]$m.colo.cca2
                    }
                    $metaOk = $true
                }
            }
        }
    } catch {
        Write-KaanProfileTrace -Scope 'NetworkContext' -Message "speed.cloudflare.com/meta alinamadi: $($_.Exception.Message)"
    }

    if (-not $metaOk -and $metaClient) {
        try {
            $rawIp = & $fetchWithTimeout $metaClient 'https://ipinfo.io/json' $probeTimeoutMs
            if ($rawIp -and $rawIp.Trim().StartsWith('{')) {
                $ip = $rawIp | ConvertFrom-Json -ErrorAction Stop
                if ($ip -and $ip.ip) {
                    $ctx.ExternalIp = [string]$ip.ip
                    $ctx.City       = if ($ip.city) { [string]$ip.city } else { '--' }
                    $ctx.Region     = [string]$ip.region
                    $ctx.Country    = [string]$ip.country
                    $ctx.PostalCode = [string]$ip.postal
                    $ctx.ISP        = if ($ip.org) { [string]$ip.org } else { '--' }
                }
            }
        } catch { $null = $_ }
    }

    # Fallback External IPv4 via api4.ipify.org (<= 1500ms)
    if ($ctx.ExternalIp -eq '--' -and $metaClient) {
        try {
            $rawV4 = & $fetchWithTimeout $metaClient 'https://api4.ipify.org' $probeTimeoutMs
            if (-not [string]::IsNullOrWhiteSpace($rawV4)) {
                $parsedV4 = $null
                if ([System.Net.IPAddress]::TryParse($rawV4.Trim(), [ref]$parsedV4) -and $parsedV4.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
                    $ctx.ExternalIp = $parsedV4.ToString()
                }
            }
        } catch { $null = $_ }
    }

    # External IPv6 via api6.ipify.org (<= 1500ms) ONLY when IPv6Enabled is $true
    if ($ctx.IPv6Enabled -and $metaClient) {
        try {
            $rawV6 = & $fetchWithTimeout $metaClient 'https://api6.ipify.org' $probeTimeoutMs
            if (-not [string]::IsNullOrWhiteSpace($rawV6)) {
                $parsedV6 = $null
                if ([System.Net.IPAddress]::TryParse($rawV6.Trim(), [ref]$parsedV6) -and $parsedV6.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6) {
                    $ctx.ExternalIpv6 = $parsedV6.ToString()
                }
            }
        } catch { $null = $_ }
    }

    # Fast DNS Protocol & PoP check via https://test.nextdns.io/ (<= 1500ms, only protocol & server PoP)
    if ($metaClient) {
        try {
            $ndRaw = & $fetchWithTimeout $metaClient 'https://test.nextdns.io/' $probeTimeoutMs -AcceptJson
            $ndObj = $null
            if (-not [string]::IsNullOrWhiteSpace($ndRaw)) {
                if ($ndRaw.Trim().StartsWith('{')) {
                    $ndObj = $ndRaw | ConvertFrom-Json -ErrorAction SilentlyContinue
                } else {
                    $xhrMatch = [regex]::Match($ndRaw, 'https://([a-z0-9]+\.test\.nextdns\.io)/', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
                    if ($xhrMatch.Success) {
                        $ndRaw2 = & $fetchWithTimeout $metaClient $xhrMatch.Value $probeTimeoutMs -AcceptJson
                        if (-not [string]::IsNullOrWhiteSpace($ndRaw2) -and $ndRaw2.Trim().StartsWith('{')) {
                            $ndObj = $ndRaw2 | ConvertFrom-Json -ErrorAction SilentlyContinue
                        }
                    }
                }
            }
            if ($ndObj -and $ndObj.PSObject.Properties['status'] -and $ndObj.status -eq 'ok') {
                if ($ndObj.PSObject.Properties['protocol'] -and -not [string]::IsNullOrWhiteSpace([string]$ndObj.protocol)) {
                    $ctx.DnsProtocol = [string]$ndObj.protocol
                }
                if ($ndObj.PSObject.Properties['server'] -and -not [string]::IsNullOrWhiteSpace([string]$ndObj.server)) {
                    $ctx.DnsServerPoP = [string]$ndObj.server
                }
            }
        } catch { $null = $_ }
    }
    if ([string]::IsNullOrWhiteSpace($ctx.DnsProtocol) -and $ctx.DohServers.Count -gt 0 -and $ctx.EgressDns -ne '--') {
        $egPrefix = "$($ctx.EgressDns) ->"
        if (@($ctx.DohServers | Where-Object { $_.StartsWith($egPrefix, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0) {
            $ctx.DnsProtocol = 'DOH'
        }
    }

    if ($ownsClient -and $metaClient) { $metaClient.Dispose() }

    # Expanded DnsProvider classification across ALL signals
    $dnsRxOpts = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    $dnsTxtFinal = (@($ctx.SystemDns) + @($ctx.AllSystemDns) + @($ctx.LocalDnsProxy) + @($ctx.DohServers) + @($ctx.EgressDns) + @($ctx.EgressDnsPtr)) -join ' '
    if ([regex]::IsMatch($dnsTxtFinal, 'nextdns|45\.90\.28\.|45\.90\.30\.|45\.11\.106\.|185\.40\.106\.|45\.136\.155\.|2a07:a8c0:|2a07:a8c1:', $dnsRxOpts)) {
        $ctx.DnsProvider = 'NextDNS'
    } elseif ([regex]::IsMatch($dnsTxtFinal, 'cloudflare|one\.one|1\.1\.1\.1|1\.0\.0\.1|2606:4700:', $dnsRxOpts)) {
        $ctx.DnsProvider = 'Cloudflare'
    } elseif ([regex]::IsMatch($dnsTxtFinal, 'google|8\.8\.8\.8|8\.8\.4\.4|2001:4860:', $dnsRxOpts)) {
        $ctx.DnsProvider = 'Google'
    } elseif ([regex]::IsMatch($dnsTxtFinal, 'quad9|9\.9\.9\.9|149\.112\.112\.|2620:fe::', $dnsRxOpts)) {
        $ctx.DnsProvider = 'Quad9'
    } elseif ([regex]::IsMatch($dnsTxtFinal, 'adguard|94\.140\.14\.|94\.140\.15\.|2a10:50c0:', $dnsRxOpts)) {
        $ctx.DnsProvider = 'AdGuard'
    }
    # RFC 6598 CGNAT detection (100.64.0.0/10 on local IP or default gateway)
    $cgnatRx = '^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d{1,3}\.\d{1,3}(?:/|$|\s)'
    $cgnatCandidates = @($ctx.LocalIp, $ctx.Gateway) + @($ctx.AllLocalIps) + @($ctx.AllGateways)
    foreach ($cand in $cgnatCandidates) {
        $candStr = [string]$cand
        if (-not [string]::IsNullOrWhiteSpace($candStr) -and $candStr -ne '--' -and [regex]::IsMatch($candStr, $cgnatRx, [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) {
            $ctx.CgnatDetected = $true
            $ctx.CgnatReason = 'RFC 6598 100.64.0.0/10 (CGNAT)'
            break
        }
    }
    return [pscustomobject]$ctx
}

