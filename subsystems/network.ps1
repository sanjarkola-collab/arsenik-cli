# ==============================================================================
#  ARSENIK CLI - NETWORK & SPEED SUBSYSTEM (Windows PowerShell 5.1 & PS 7+)
#  speedtest, hiz-capraz, fast, pingzero, waveform, dnstest, ports, myip
# ==============================================================================

if (-not (Test-Path 'Function:\Get-KaanProfileRoot')) {
    $corePath = Join-Path $PSScriptRoot 'core.ps1'
    if (Test-Path -LiteralPath $corePath) { . $corePath }
}
if (-not $global:ArsenikUiLoaded) {
    $uiPath = Join-Path $PSScriptRoot 'ui.ps1'
    if (Test-Path -LiteralPath $uiPath) { . $uiPath }
}
if (-not (Test-Path 'Function:\Write-KaanProfileTrace')) {
    function global:Write-KaanProfileTrace {
        param([string]$Scope = 'Network', [string]$Message = '')
        if (Get-Command -Name 'Write-ArsenikTrace' -CommandType Function -ErrorAction SilentlyContinue) {
            Write-ArsenikTrace -Scope $Scope -Message $Message
        }
    }
}

# ==============================================================================
# ==============================================================================
#  HIZ-CAPRAZ: 5 Motorlu Capraz Dogrulama Ag ve Hiz Testi
#  1. Waveform Bufferbloat: Yuk altinda gecikme (bloat) ve baglanti kalitesi
#  2. Ookla Speedtest CLI: Yerel ISS ara baglanti kapasitesi ve ham hiz
#  3. Cloudflare (speed.cloudflare.com): Cok boyutlu paket davranisi ve yuk alti gecikme
#  4. Fast.com (Netflix CDN): Netflix Open Connect CDN ile ISS video throttling tespiti
#  5. PingZero: CS2, Valorant ve sunucu roundtrip ping testi
# ==============================================================================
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
                if (Test-Path -LiteralPath $target) {
                    $resolvedPath = [System.IO.Path]::GetFullPath($target)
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
            # Eger symlink ise hedefini cozumle
            $targetPath = $resolvedPath
            try {
                $item = Get-Item -LiteralPath $resolvedPath -ErrorAction SilentlyContinue
                if ($item -and $item.Target) { $targetPath = [string]$item.Target }
            } catch { $null = $_ }

            $trustedHashes = @(
                'C73C4AC2A7CDC48829FE0F9D7EC91CA41C8B434490D4EB3205AAD69C7AA3B921', # v1.2.0.84 x64
                '2EAEAE1C0DDC5E5830E53F9FDB5437B1B1E383921E90E2D122F0EC2555EC2945', # v1.1.1 x64
                'CF2886E2024ED53C8D40BF6BF167576DA6CA2DCB2C793A602B73489BF3F7EF81'  # v1.0.0 x64
            )
            # WinGet Packages veya WinGet Links altindaki resmi Ookla kurulumu
            $wingetPkgRoot = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages\Ookla.Speedtest.CLI_'
            $wingetLink = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\speedtest.exe'
            $isWingetOokla = [System.IO.Path]::GetFullPath($targetPath).StartsWith($wingetPkgRoot, [StringComparison]::OrdinalIgnoreCase) -or
                             [System.IO.Path]::GetFullPath($resolvedPath).StartsWith($wingetPkgRoot, [StringComparison]::OrdinalIgnoreCase) -or
                             [System.IO.Path]::GetFullPath($resolvedPath).Equals($wingetLink, [StringComparison]::OrdinalIgnoreCase)

            $currentHash = ''
            try {
                $currentHash = (Get-FileHash -LiteralPath $targetPath -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant()
            } catch {
                try { $currentHash = (Get-FileHash -LiteralPath $resolvedPath -Algorithm SHA256 -ErrorAction Stop).Hash.ToUpperInvariant() } catch { $null = $_ }
            }

            if ($isWingetOokla -or ($currentHash -and ($trustedHashes -contains $currentHash))) {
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
using System.Diagnostics;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;

public static class ArsenikFastBenchV2
{
    public static double MeasureMbps(HttpClient client, string[] urls, int workers, int warmupMs, int measureMs, bool appendRange)
    {
        if (client == null || urls == null || urls.Length == 0) return 0.0;
        long measuredBytes = 0;
        int measuring = 0;
        using (var cts = new CancellationTokenSource(warmupMs + measureMs + 3000))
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
                    while (!cts.IsCancellationRequested)
                    {
                        try
                        {
                            using (var resp = await client.GetAsync(reqUrl, HttpCompletionOption.ResponseHeadersRead, cts.Token).ConfigureAwait(false))
                            {
                                if (!resp.IsSuccessStatusCode) break;
                                using (var st = await resp.Content.ReadAsStreamAsync().ConfigureAwait(false))
                                {
                                    int n;
                                    while ((n = await st.ReadAsync(buf, 0, buf.Length, cts.Token).ConfigureAwait(false)) > 0)
                                    {
                                        if (Volatile.Read(ref measuring) == 1)
                                            Interlocked.Add(ref measuredBytes, n);
                                    }
                                }
                            }
                        }
                        catch { break; }
                    }
                });
            }
            Thread.Sleep(warmupMs);
            var sw = Stopwatch.StartNew();
            Volatile.Write(ref measuring, 1);
            Thread.Sleep(measureMs);
            Volatile.Write(ref measuring, 0);
            sw.Stop();
            cts.Cancel();
            try { Task.WaitAll(tasks, 1500); } catch { }
            if (measuredBytes <= 0 || sw.Elapsed.TotalMilliseconds < 100) return 0.0;
            return ((measuredBytes * 8.0) / sw.Elapsed.TotalSeconds) / 1000000.0;
        }
    }
}
'@
    try {
        Add-Type -TypeDefinition $fastCs -ReferencedAssemblies System.Net.Http -ErrorAction Stop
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

function global:Invoke-KaanProfileCloudflareSpeed {
    <#
    .SYNOPSIS
        speed.cloudflare.com'u Cloudflare'in acik kaynak test motorunun yontemiyle olcer; istenirse yuk altinda gecikme (bufferbloat).
    .DESCRIPTION
        Yontem github.com/cloudflare/speedtest varsayilanlaridir:
          Gecikme  : bos isteklerde ilk bayta kadar gecen sure, sunucunun Server-Timing ile bildirdigi isleme
                     suresi dusulerek; medyan. Jitter ardisik farklarin ortalamasidir.
          Hiz      : istek boyutu kademeli buyur (indirme 100 KB..100 MB, yukleme 100 KB..50 MB). Istek basina
                     hiz govdenin ilk baytindan sonuna kadar olculur; 10 ms'den kisa istekler sayilmaz, sonuc
                     90. yuzdeliktir. Bir istek 1 sn'yi gecince o yon biter.
        Onceki olcum tek bir 20 MB istegin toplam suresiydi: TCP yavas baslangici ve gecikme de sureye girdigi
        icin hizli hatlarda sonuc gercegin cok altinda kaliyordu.
        -LoadedLatency: her yonde LoadSeconds boyunca 4 paralel akisla hat doyurulur ve ayri bir baglantidan
        gecikme sondalari gonderilir; artis = yukte medyan - bosta medyan. Yuk akislari tamamen .NET icinde
        akar; sonda yanitlari Task.WaitAny olay dongusunde geldikleri anda damgalanir.
    .PARAMETER LoadedLatency
        Yuk altinda gecikme (bufferbloat) olcumunu da yapar.
    .PARAMETER LoadSeconds
        Yuk altinda gecikme icin her yonun suresi.
    .PARAMETER MaxBytes
        Tek istegin en buyuk boyutu (varsayilan 100 MB).
    .PARAMETER SkipBandwidth
        Kademeli hiz olcumunu atlar; bos gecikme (ve -LoadedLatency ile yuk altinda gecikme) yine olculur.
    .PARAMETER Quiet
        Ara adim satirlarini yazmaz.
    #>
    [CmdletBinding()]
    param(
        [switch]$SkipDownload,
        [switch]$SkipUpload,
        [switch]$SkipBandwidth,
        [switch]$LoadedLatency,
        [ValidateRange(3, 30)][int]$LoadSeconds = 5,
        [ValidateRange(1000000, 99999999)][long]$MaxBytes = 99999999,
        [switch]$Quiet,
        # Testler icin yerel bir sunucu; varsayilan speed.cloudflare.com
        [string]$BaseUri = 'https://speed.cloudflare.com'
    )
    $null = $Quiet
    try { Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue } catch { $null = $_ }
    if (-not ('System.Net.Http.HttpClient' -as [type])) { throw "System.Net.Http.HttpClient bulunamadi." }

    $base = $BaseUri.TrimEnd('/')
    $say = { param([string]$Text) if (-not $Quiet) { Write-Host "  * $Text" -ForegroundColor Gray } }
    if ($PSVersionTable.PSEdition -eq 'Desktop') {
        if ([System.Net.ServicePointManager]::DefaultConnectionLimit -lt 32) {
            [System.Net.ServicePointManager]::DefaultConnectionLimit = 32
        }
        $servicePoint = [System.Net.ServicePointManager]::FindServicePoint([uri]$base)
        if ($servicePoint.ConnectionLimit -lt 32) { $servicePoint.ConnectionLimit = 32 }
        $servicePoint.Expect100Continue = $false
    }
    $newClient = {
        param([switch]$UseHttp2)
        $c = New-ArsenikHttpClient -TimeoutSec 60 -PreferHttp2:$UseHttp2
        $c.DefaultRequestHeaders.Add('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) KaanProfile')
        $c
    }
    $headersRead = [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead
    $serverMs = {
        param($Response)
        $values = $null
        if ($Response.Headers.TryGetValues('Server-Timing', [ref]$values)) {
            $joined = ($values -join ', ')
            $reqDur = [regex]::Match($joined, '(?i)cfReq(?:uest)?Dur(?:ation)?;[^,]*?dur=([0-9.]+)')
            if ($reqDur.Success) {
                $v = [double]$reqDur.Groups[1].Value
                if ($v -gt 0.01) { return $v }
            }
            $speedSum = 0.0
            foreach ($m in [regex]::Matches($joined, '(?i)cfSpeed[^,;]*;[^,]*?dur=([0-9.]+)')) {
                $speedSum += [double]$m.Groups[1].Value
            }
            if ($speedSum -gt 0.01) { return $speedSum }
            $durations = @(foreach ($m in [regex]::Matches($joined, 'dur=([0-9.]+)')) { [double]$m.Groups[1].Value })
            if ($durations.Count) { return [double](($durations | Measure-Object -Maximum).Maximum) }
        }
        return 0.0
    }
    $metaHeader = {
        param($Response, [string]$Name)
        $values = $null
        if ($Response.Headers.TryGetValues($Name, [ref]$values)) { return [string]@($values)[0] }
        return $null
    }
    $median = { param($Values) Get-KaanProfilePercentile -Values @($Values) -Percentile 0.5 }
    $jitterOf = {
        param([double[]]$Values)
        if ($Values.Count -lt 2) { return $null }
        $diffs = for ($k = 1; $k -lt $Values.Count; $k++) { [math]::Abs($Values[$k] - $Values[$k - 1]) }
        [math]::Round(($diffs | Measure-Object -Average).Average, 1)
    }

    $client = & $newClient -UseHttp2:$false
    $probeClient = & $newClient -UseHttp2:$true
    $buffer = [byte[]]::new(262144)
    $payload = $null
    $result = [ordered]@{
        Status = 'Failed'; Engine = 'Cloudflare (speed.cloudflare.com, resmi motor yontemi)'; Colo = $null
        PingMs = $null; JitterMs = $null; DownloadMbps = $null; UploadMbps = $null
        LoadedDownloadPingMs = $null; LoadedUploadPingMs = $null; DownloadDeltaMs = $null; UploadDeltaMs = $null; Grade = $null
        OfficialWaveformGrade = $null; PingSamples = 0; DownLoadProbes = 0; UpLoadProbes = 0
        GatewayDeltaDownMs = $null; GatewayDeltaUpMs = $null; IcmpEdgeDeltaDownMs = $null; IcmpEdgeDeltaUpMs = $null
        BloatSource = $null; RateLimited = $false
    }
    # Cloudflare cok sik testte HTTP 429 ile istek sinirlar (olculdu). Reddedilen istek sayilmaz, o asama durur:
    # eskiden reddedilen yuk akisi aninda yeniden aciliyor (istek firtinasi) ve akmayan "yuk" 0 ms artis, yani
    # sahte bir iyi not uretiyordu.
    $refused = {
        param($Response)
        $code = [int]$Response.StatusCode
        if ($code -eq 429) { $result.RateLimited = $true }
        Write-KaanProfileTrace -Scope "Speed" -Message "speed.cloudflare.com HTTP $code dondu."
    }
    try {
        # -- Gecikme: 1 isinma + 10 ornek (ayni baglanti; TLS el sikismasi olcume girmez)
        & $say 'Bos gecikme olculuyor (10 ornek, sunucu suresi dusulur)...'
        $latencies = [System.Collections.Generic.List[double]]::new()
        for ($i = 0; $i -lt 11 -and -not $result.RateLimited; $i++) {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            try {
                $resp = $client.GetAsync("$base/__down?bytes=0", $headersRead).GetAwaiter().GetResult()
                $elapsed = $sw.Elapsed.TotalMilliseconds
                try {
                    if (-not $resp.IsSuccessStatusCode) { & $refused $resp }
                    elseif ($i -eq 0) {
                        $result.Colo = & $metaHeader $resp 'colo'
                        if (-not $result.Colo -and [string](& $metaHeader $resp 'CF-RAY') -cmatch '-([A-Z]{3})$') { $result.Colo = $Matches[1] }
                    }
                    else { $latencies.Add([math]::Max(0.0, $elapsed - (& $serverMs $resp))) }
                } finally { $resp.Dispose() }
            } catch { Write-KaanProfileTrace -Scope "Speed" -Message "Gecikme istegi: $($_.Exception.Message)" }
        }
        # 429 Fallback: speed.cloudflare.com sinirlandiginda 1.1.1.1/cdn-cgi/trace uzerinden edge gecikmesini olc
        if (($result.RateLimited -or $latencies.Count -eq 0) -and $base -eq 'https://speed.cloudflare.com') {
            & $say 'Cloudflare 429 tespit edildi; 1.1.1.1 Edge trace ile gecikme olculuyor...'
            $latencies.Clear()
            for ($i = 0; $i -lt 11; $i++) {
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                try {
                    $resp = $client.GetAsync('https://1.1.1.1/cdn-cgi/trace', $headersRead).GetAwaiter().GetResult()
                    $elapsed = $sw.Elapsed.TotalMilliseconds
                    try {
                        if ($resp.IsSuccessStatusCode) {
                            if ($i -eq 0) {
                                $traceText = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                                if ($traceText -cmatch 'colo=([A-Z]{3})') { $result.Colo = $Matches[1] }
                            } else {
                                $latencies.Add($elapsed)
                            }
                        }
                    } finally { $resp.Dispose() }
                } catch { $null = $_ }
            }
        }
        if ($latencies.Count -eq 0) {
            if ($result.RateLimited) { throw "speed.cloudflare.com istek sinirina takildi (HTTP 429); birkac dakika sonra tekrar deneyin." }
            throw "speed.cloudflare.com yanit vermedi."
        }
        $unloaded = & $median $latencies
        $result.PingMs = [math]::Round($unloaded, 1)
        $result.JitterMs = & $jitterOf $latencies.ToArray()
        $result.PingSamples = $latencies.Count

        # -- Bant genisligi: kademeli boyutlar, istek basina hiz, 90. yuzdelik
        $measureSets = {
            param([object[]]$Sets, [scriptblock]$Once)
            $mbps = [System.Collections.Generic.List[double]]::new()
            :sets foreach ($set in $Sets) {
                for ($n = 0; $n -lt $set[1]; $n++) {
                    $sample = $null
                    try { $sample = & $Once ([long]$set[0]) } catch { Write-KaanProfileTrace -Scope "Speed" -Message "Hiz istegi ($($set[0]) B): $($_.Exception.Message)" }
                    if ($result.RateLimited) { break sets }
                    if ($null -eq $sample) { continue }
                    if ($sample.DurationMs -ge 10) { $mbps.Add(($sample.Bytes * 8.0) / ($sample.DurationMs / 1000.0) / 1000000.0) }
                    if ($sample.DurationMs -ge 1000) { break sets }
                }
            }
            $p90 = Get-KaanProfilePercentile -Values $mbps.ToArray() -Percentile 0.9
            if ($null -eq $p90) { $null } else { [math]::Round($p90, 2) }
        }
        if (-not $SkipDownload -and -not $SkipBandwidth) {
            & $say 'Indirme hizi olculuyor (100 KB -> 100 MB kademeli istekler)...'
            $downloadOnce = {
                param([long]$Bytes)
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                $resp = $client.GetAsync("$base/__down?bytes=$Bytes", $headersRead).GetAwaiter().GetResult()
                try {
                    if (-not $resp.IsSuccessStatusCode) { & $refused $resp; return $null }
                    $bodyStart = $sw.Elapsed.TotalMilliseconds
                    $stream = $resp.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
                    $total = 0L
                    while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) { $total += $read }
                    [pscustomobject]@{ Bytes = $total; DurationMs = $sw.Elapsed.TotalMilliseconds - $bodyStart }
                } finally { $resp.Dispose() }
            }
            # Cloudflare 100 000 000 bayt ve ustunu 403 ile reddeder (olculdu); en buyuk istek 99 999 999 bayttir
            $downloadSets = @(@(100000, 2), @(1000000, 3), @(10000000, 3), @(25000000, 3), @(99999999, 2)) | Where-Object { $_[0] -le $MaxBytes }
            $result.DownloadMbps = & $measureSets $downloadSets $downloadOnce
            if (-not $result.RateLimited -and $null -ne $result.DownloadMbps -and [double]$result.DownloadMbps -ge 150.0 -and $MaxBytes -ge 25000000 -and $base -eq 'https://speed.cloudflare.com') {
                if (Ensure-ArsenikFastBench) {
                    try {
                        [string[]]$cfUrls = @("$base/__down?bytes=50000000")
                        $parallelMbps = [ArsenikFastBenchV2]::MeasureMbps($client, $cfUrls, 4, 600, 2200, $false)
                        if ($parallelMbps -gt [double]$result.DownloadMbps) {
                            $result.DownloadMbps = [math]::Round($parallelMbps, 2)
                        }
                    } catch {
                        Write-KaanProfileTrace -Scope 'Speed' -Message "Cloudflare 4-akim gigabit tamamlama hatasi: $($_.Exception.Message)"
                    }
                }
            }
        }
        if (-not $SkipUpload -and -not $SkipBandwidth -and -not $result.RateLimited) {
            & $say 'Yukleme hizi olculuyor (100 KB -> 25 MB kademeli istekler)...'
            $uploadMax = [math]::Min($MaxBytes, 25000000)
            $payload = [byte[]]::new($uploadMax)
            (New-Object System.Random).NextBytes($payload)
            $uploadOnce = {
                param([long]$Bytes)
                $content = [System.Net.Http.ByteArrayContent]::new($payload, 0, [int]$Bytes)
                try {
                    $sw = [System.Diagnostics.Stopwatch]::StartNew()
                    $resp = $client.PostAsync("$base/__up", $content).GetAwaiter().GetResult()
                    $elapsed = $sw.Elapsed.TotalMilliseconds
                    try {
                        if (-not $resp.IsSuccessStatusCode) { & $refused $resp; return $null }
                        # Sunucu suresi DUSULMEZ: __up'ta Server-Timing govdenin alinmasini da kapsar ve dusulunce
                        # aktarim suresi sifira yaklasip hiz binlerce Mbps cikiyordu (olculdu). Yalniz bos gecikme dusulur.
                        [pscustomobject]@{ Bytes = $Bytes; DurationMs = $elapsed - $unloaded }
                    } finally { $resp.Dispose() }
                } finally { $content.Dispose() }
            }
            $uploadSets = @(@(100000, 2), @(1000000, 2), @(10000000, 3), @(25000000, 2)) | Where-Object { $_[0] -le $uploadMax }
            $result.UploadMbps = & $measureSets $uploadSets $uploadOnce
        }

        # Istek sinirina takildiysa yuk asamasi yapilmaz: reddedilecek istekler siniri yalniz uzatir
        if ($LoadedLatency -and -not $result.RateLimited) {
            # Pre-warm $probeClient TLS/HTTP keep-alive session before saturating link
            for ($w = 0; $w -lt 2; $w++) {
                try {
                    $wResp = $probeClient.GetAsync("$base/__down?bytes=0", $headersRead).GetAwaiter().GetResult()
                    $wResp.Dispose()
                } catch { $null = $_ }
            }

            # Unloaded ICMP baseline for local gateway and 1.1.1.1 edge (for BloatSource diagnosis)
            $gwIp = Get-KaanProfileDefaultGateway | Select-Object -First 1
            $baseGwMs = $null
            $baseIcmpEdgeMs = $null
            try {
                $icmpBaseTargets = [System.Collections.Generic.List[object]]::new()
                if ($gwIp) { $icmpBaseTargets.Add([pscustomobject]@{ Name = 'GW'; Address = $gwIp }) }
                $icmpBaseTargets.Add([pscustomobject]@{ Name = 'Edge'; Address = '1.1.1.1' })
                $icmpBase = @(Measure-KaanProfileLatency -Target $icmpBaseTargets.ToArray() -Count 3 -TimeoutMs 500 -IntervalMs 30)
                foreach ($ib in $icmpBase) {
                    if ($ib.Name -eq 'GW' -and $null -ne $ib.AvgMs) { $baseGwMs = [double]$ib.AvgMs }
                    if ($ib.Name -eq 'Edge' -and $null -ne $ib.AvgMs) { $baseIcmpEdgeMs = [double]$ib.AvgMs }
                }
            } catch { $null = $_ }

            # -- Yuk altinda gecikme: tek is parcacikli olay dongusu. Bekleyen her gorev (akis okumalari, yuklemeler,
            #    sonda) Task.WaitAny'ye verilir; biten gorev o anda damgalanir, okuma hemen yeniden kurulur.
            $runLoaded = {
                param([bool]$Upload)
                $streams = 4
                $cts = [System.Threading.CancellationTokenSource]::new()
                $loadClient = & $newClient -UseHttp2:$false
                $probes = [System.Collections.Generic.List[double]]::new()
                $gwProbes = [System.Collections.Generic.List[double]]::new()
                $edgeIcmpProbes = [System.Collections.Generic.List[double]]::new()
                $gwPinger = if ($gwIp) { [System.Net.NetworkInformation.Ping]::new() } else { $null }
                $edgePinger = [System.Net.NetworkInformation.Ping]::new()
                $roles = [System.Collections.Generic.List[object]]::new()
                $accepted = 0
                $rejected = 0
                $warmupMs = 1500.0
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                # Bir yuvayi (yeniden) baslatir; rol nesnesi yerinde guncellenir
                $startStream = {
                    param($Role)
                    $Role.Response = $null
                    $Role.Stream = $null
                    if ($Upload) {
                        $Role.Kind = 'post'
                        $chunkLen = [math]::Min($payload.Length, 4194304)
                        $Role.Content = [System.Net.Http.ByteArrayContent]::new($payload, 0, $chunkLen)
                        $Role.Task = $loadClient.PostAsync("$base/__up", $Role.Content, $cts.Token)
                    } else {
                        $Role.Kind = 'head'
                        $Role.Content = $null
                        $Role.Task = $loadClient.GetAsync("$base/__down?bytes=99999999", $headersRead, $cts.Token)
                    }
                }
                # Reddedilen yuva yeniden ACILMAZ: aninda yeniden istemek 429'u istek firtinasina ceviriyordu
                $retire = {
                    param($Role, $Response)
                    if ($Response) { & $refused $Response; $Response.Dispose() }
                    if ($Role.Content) { $Role.Content.Dispose(); $Role.Content = $null }
                    $Role.Kind = 'dead'
                    $Role.Task = $null
                }
                try {
                    for ($s = 0; $s -lt $streams; $s++) {
                        $role = [pscustomobject]@{ Kind = $null; Task = $null; Content = $null; Response = $null; Stream = $null }
                        & $startStream $role
                        $roles.Add($role)
                    }
                    $probe = $null
                    $gwTask = $null
                    $edgeTask = $null
                    $nextProbeAt = $warmupMs
                    $endAt = $warmupMs + ($LoadSeconds * 1000.0)
                    while ($sw.Elapsed.TotalMilliseconds -lt $endAt) {
                        $live = @($roles | Where-Object { $_.Kind -ne 'dead' })
                        if ($live.Count -eq 0) { break }
                        $now = $sw.Elapsed.TotalMilliseconds
                        if ($null -eq $probe -and $now -ge $nextProbeAt) {
                            $probe = [pscustomobject]@{ Start = $now; Task = $probeClient.GetAsync("$base/__down?bytes=0", $headersRead) }
                            if ($gwPinger -and $null -eq $gwTask) {
                                try { $gwTask = $gwPinger.SendPingAsync($gwIp, 400) } catch { $gwTask = $null }
                            }
                            if ($edgePinger -and $null -eq $edgeTask) {
                                try { $edgeTask = $edgePinger.SendPingAsync('1.1.1.1', 600) } catch { $edgeTask = $null }
                            }
                        }
                        if ($gwTask -and $gwTask.IsCompleted) {
                            if ($gwTask.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion -and $gwTask.Result.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                                $gwProbes.Add([double]$gwTask.Result.RoundtripTime)
                            }
                            $gwTask = $null
                        }
                        if ($edgeTask -and $edgeTask.IsCompleted) {
                            if ($edgeTask.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion -and $edgeTask.Result.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                                $edgeIcmpProbes.Add([double]$edgeTask.Result.RoundtripTime)
                            }
                            $edgeTask = $null
                        }
                        $waitTasks = [System.Collections.Generic.List[System.Threading.Tasks.Task]]::new()
                        foreach ($role in $live) { $waitTasks.Add($role.Task) }
                        if ($probe) { $waitTasks.Add($probe.Task) }
                        $timeout = [int][math]::Max(1, [math]::Min($endAt - $now, $(if ($probe) { 250 } else { $nextProbeAt - $now })))
                        $index = [System.Threading.Tasks.Task]::WaitAny($waitTasks.ToArray(), $timeout)
                        $now = $sw.Elapsed.TotalMilliseconds
                        if ($index -lt 0) { continue }
                        if ($probe -and $index -eq $live.Count) {
                            if ($probe.Task.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion) {
                                $resp = $probe.Task.Result
                                try {
                                    # Yalniz yukun gercekten aktigi bir anda alinan sonda sayilir (loadedLatencyMaxPoints = 20)
                                    if ($resp.IsSuccessStatusCode -and ($Upload -or $accepted -gt 0)) {
                                        if ($probes.Count -ge 20) { $probes.RemoveAt(0) }
                                        $probes.Add([math]::Max(0.0, $now - $probe.Start - (& $serverMs $resp)))
                                    }
                                } finally { $resp.Dispose() }
                            }
                            $probe = $null
                            $nextProbeAt = $now + 400
                            continue
                        }
                        $role = $live[$index]
                        $ok = $role.Task.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion
                        switch ($role.Kind) {
                            'head' {
                                if ($ok -and $role.Task.Result.IsSuccessStatusCode) {
                                    # Govde .NET icinde Stream.Null'a akar: okumalar PowerShell dongusunden gecseydi
                                    # hizli hatlarda dongu darbogaz olur, hat doymaz ve sonda damgalari gecikirdi
                                    $accepted++
                                    $role.Response = $role.Task.Result
                                    $role.Stream = $role.Response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
                                    $role.Kind = 'read'
                                    $role.Task = $role.Stream.CopyToAsync([System.IO.Stream]::Null, 262144, $cts.Token)
                                } else {
                                    $rejected++
                                    & $retire $role $(if ($ok) { $role.Task.Result })
                                }
                            }
                            'read' {
                                $role.Response.Dispose()
                                & $startStream $role
                            }
                            'post' {
                                if ($ok -and $role.Task.Result.IsSuccessStatusCode) {
                                    $accepted++
                                    $role.Task.Result.Dispose()
                                    $role.Content.Dispose()
                                    & $startStream $role
                                } else {
                                    $rejected++
                                    & $retire $role $(if ($ok) { $role.Task.Result })
                                }
                            }
                        }
                    }
                } finally {
                    # Iptal, sonra yanitlari kapat (bekleyen okumalari o bitirir), sonra hepsini tek seferde bekle
                    $cts.Cancel()
                    foreach ($role in $roles) { if ($role.Response) { $role.Response.Dispose() } }
                    $pending = @($roles | Where-Object { $null -ne $_.Task } | ForEach-Object { $_.Task }) + @(if ($probe) { $probe.Task }) + @(if ($gwTask) { $gwTask }) + @(if ($edgeTask) { $edgeTask })
                    if ($pending.Count) { try { [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]$pending, 3000) } catch { $null = $_ } }
                    foreach ($role in $roles) {
                        if ($role.Task -and $role.Kind -ne 'read' -and $role.Task.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion -and $role.Task.Result -is [System.IDisposable]) { $role.Task.Result.Dispose() }
                        if ($role.Content) { $role.Content.Dispose() }
                    }
                    if ($probe -and $probe.Task.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion) { $probe.Task.Result.Dispose() }
                    if ($gwPinger) { $gwPinger.Dispose() }
                    if ($edgePinger) { $edgePinger.Dispose() }
                    $loadClient.Dispose()
                    $cts.Dispose()
                }
                # Bir yukleme istegi suresi icinde bitmeyebilir: reddedilmeden akan her yukleme de kabul sayilir
                if ($Upload) { $accepted += @($roles | Where-Object { $_.Kind -eq 'post' }).Count }
                Write-KaanProfileTrace -Scope "Speed" -Message ("Yuk ({0}): {1} sonda, {2} kabul / {3} ret ({4} sn, {5} akis)." -f $(if ($Upload) { 'yukleme' } else { 'indirme' }), $probes.Count, $accepted, $rejected, $LoadSeconds, $streams)
                $gwMed = if ($gwProbes.Count -gt 0) { [math]::Round((& $median $gwProbes), 1) } else { $null }
                $edgeIcmpMed = if ($edgeIcmpProbes.Count -gt 0) { [math]::Round((& $median $edgeIcmpProbes), 1) } else { $null }
                # Hic yuk kabul edilmediyse olcum yoktur: "0 ms artis" sahte bir iyi not olurdu
                [pscustomobject]@{
                    LoadedPingMs = if ($accepted -gt 0 -and $probes.Count) { [math]::Round((& $median $probes), 1) } else { $null }
                    Probes       = $probes.Count
                    GwLoadedMs   = $gwMed
                    EdgeIcmpMs   = $edgeIcmpMed
                }
            }
            if (-not $SkipDownload) {
                & $say ("Indirme yukunde gecikme olculuyor ({0} sn, 4 paralel akis)..." -f $LoadSeconds)
                $down = & $runLoaded $false
                $result.LoadedDownloadPingMs = $down.LoadedPingMs
                $result.DownLoadProbes = $down.Probes
                if ($null -ne $down.LoadedPingMs) { $result.DownloadDeltaMs = [math]::Round([math]::Max(0.0, $down.LoadedPingMs - $unloaded), 1) }
                if ($null -ne $down.GwLoadedMs -and $null -ne $baseGwMs) { $result.GatewayDeltaDownMs = [math]::Round([math]::Max(0.0, $down.GwLoadedMs - $baseGwMs), 1) }
                if ($null -ne $down.EdgeIcmpMs -and $null -ne $baseIcmpEdgeMs) { $result.IcmpEdgeDeltaDownMs = [math]::Round([math]::Max(0.0, $down.EdgeIcmpMs - $baseIcmpEdgeMs), 1) }
            }
            # Indirme yukunden yukleme yukune gecmeden once kuyruk bosaltma sogutmasi (2 sn)
            if (-not $SkipUpload -and -not $result.RateLimited) {
                if (-not $SkipDownload) { Start-Sleep -Seconds 2 }
                & $say ("Yukleme yukunde gecikme olculuyor ({0} sn, 4 paralel akis)..." -f $LoadSeconds)
                if ($null -eq $payload) {
                    $payload = [byte[]]::new(8388608)
                    (New-Object System.Random).NextBytes($payload)
                }
                $up = & $runLoaded $true
                $result.LoadedUploadPingMs = $up.LoadedPingMs
                $result.UpLoadProbes = $up.Probes
                if ($null -ne $up.LoadedPingMs) { $result.UploadDeltaMs = [math]::Round([math]::Max(0.0, $up.LoadedPingMs - $unloaded), 1) }
                if ($null -ne $up.GwLoadedMs -and $null -ne $baseGwMs) { $result.GatewayDeltaUpMs = [math]::Round([math]::Max(0.0, $up.GwLoadedMs - $baseGwMs), 1) }
                if ($null -ne $up.EdgeIcmpMs -and $null -ne $baseIcmpEdgeMs) { $result.IcmpEdgeDeltaUpMs = [math]::Round([math]::Max(0.0, $up.EdgeIcmpMs - $baseIcmpEdgeMs), 1) }
                Start-Sleep -Seconds 1
            }
            $deltas = @($result.DownloadDeltaMs, $result.UploadDeltaMs | Where-Object { $null -ne $_ })
            $maxDelta = if ($deltas.Count) { ($deltas | Measure-Object -Maximum).Maximum } else { $null }
            $result.Grade = Get-KaanProfileBufferbloatGrade -DeltaMs $maxDelta
            $result.OfficialWaveformGrade = Get-ArsenikWaveformOfficialGrade -DeltaDownMs $result.DownloadDeltaMs -DeltaUpMs $result.UploadDeltaMs
            $gwDeltas = @($result.GatewayDeltaDownMs, $result.GatewayDeltaUpMs | Where-Object { $null -ne $_ })
            $maxGwDelta = if ($gwDeltas.Count) { ($gwDeltas | Measure-Object -Maximum).Maximum } else { 0.0 }
            if ($null -ne $maxDelta) {
                if ($maxDelta -le 15.0) {
                    $result.BloatSource = 'Temiz (Duzgun Kuyruk)'
                } elseif ($maxGwDelta -ge 15.0 -and $maxGwDelta -ge (0.5 * $maxDelta)) {
                    $result.BloatSource = 'Yerel Ag / Wi-Fi / NIC Kuyrugu'
                } else {
                    $result.BloatSource = 'Router / ONT WAN Kuyrugu (SQM/CAKE Onerilir)'
                }
            }
        }
        $result.Status = 'Success'
    } finally {
        $client.Dispose()
        $probeClient.Dispose()
    }
    [pscustomobject]$result
}

function global:ConvertTo-KaanProfileWaveformResult {
    <#
    .SYNOPSIS
        Invoke-KaanProfileCloudflareSpeed sonucundan veya ham gecikmelerden bufferbloat sonuc nesnesi.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Speed')]
    param(
        [Parameter(ParameterSetName = 'Speed', Mandatory = $false, Position = 0)][psobject]$Speed,
        [Parameter(ParameterSetName = 'Raw')][double]$UnloadedLatency = 0,
        [Parameter(ParameterSetName = 'Raw')][double]$DownloadLoaded = 0,
        [Parameter(ParameterSetName = 'Raw')][double]$UploadLoaded = 0
    )

    if ($PSCmdlet.ParameterSetName -eq 'Raw' -or (-not $Speed -and ($PSBoundParameters.ContainsKey('UnloadedLatency') -or $PSBoundParameters.ContainsKey('DownloadLoaded') -or $PSBoundParameters.ContainsKey('UploadLoaded')))) {
        $deltaDown = [math]::Max(0.0, [math]::Round(($DownloadLoaded - $UnloadedLatency), 2))
        $deltaUp   = [math]::Max(0.0, [math]::Round(($UploadLoaded - $UnloadedLatency), 2))
        $grade = Get-KaanProfileBufferbloatGrade -DeltaDownMs $deltaDown -DeltaUpMs $deltaUp
        $gradeText = switch ($grade) {
            'A+' { "Mukemmel - Sifir Bufferbloat. Oyun, yayin ve konferans icin ideal." }
            'A'  { "Cok Iyi - Minimal yuk gecikmesi. Rekabetci oyunlarda gecikme hissedilmez." }
            'B'  { "Iyi - Kabul edilebilir hafif gecikme. Normal kullanimda sorunsuz." }
            'C'  { "Orta - Yuk altinda ping dalgalanmasi var. Oyun sirasinda indirme/yukleme yapilmamali." }
            'D'  { "Zayif - Yuksek tampon birikmesi. Hat doluyken takilmalar olusur." }
            'F'  { "Kritik Bufferbloat - Ciddi gecikme patlamalari! Router SQM (Cake/FQ-CoDel) onerilir." }
            default { "Yuk altinda gecikme sondasi donmedi; not verilemedi." }
        }
        return [pscustomobject]@{
            Status               = 'Success'
            Engine               = 'Waveform Bufferbloat Engine'
            Grade                = $grade
            GradeText            = $gradeText
            UnloadedPingMs       = $UnloadedLatency
            JitterMs             = 0
            LoadedDownloadPingMs = $DownloadLoaded
            DeltaDown            = $deltaDown
            DownloadDeltaMs      = "+$deltaDown ms"
            LoadedUploadPingMs   = $UploadLoaded
            DeltaUp              = $deltaUp
            UploadDeltaMs        = "+$deltaUp ms"
            DownloadMbps         = 0
            UploadMbps           = 0
        }
    }

    $grade = if ($Speed -and $Speed.Grade) { [string]$Speed.Grade } else { 'Olculemedi' }
    $gradeText = switch ($grade) {
        'A+' { "Mukemmel - Sifir Bufferbloat. Oyun, yayin ve konferans icin ideal." }
        'A'  { "Cok Iyi - Minimal yuk gecikmesi. Rekabetci oyunlarda gecikme hissedilmez." }
        'B'  { "Iyi - Kabul edilebilir hafif gecikme. Normal kullanimda sorunsuz." }
        'C'  { "Orta - Yuk altinda ping dalgalanmasi var. Oyun sirasinda indirme/yukleme yapilmamali." }
        'D'  { "Zayif - Yuksek tampon birikmesi. Hat doluyken takilmalar olusur." }
        'F'  { "Kritik Bufferbloat - Ciddi gecikme patlamalari! Router SQM (Cake/FQ-CoDel) onerilir." }
        default { "Yuk altinda gecikme sondasi donmedi; not verilemedi." }
    }
    $dDown = if ($Speed -and $null -ne $Speed.DownloadDeltaMs) { [double]$Speed.DownloadDeltaMs } elseif ($Speed -and $null -ne $Speed.LoadedDownloadPingMs -and $null -ne $Speed.PingMs) { [math]::Round([math]::Max(0.0, ([double]$Speed.LoadedDownloadPingMs - [double]$Speed.PingMs)), 1) } else { $null }
    $dUp = if ($Speed -and $null -ne $Speed.UploadDeltaMs) { [double]$Speed.UploadDeltaMs } elseif ($Speed -and $null -ne $Speed.LoadedUploadPingMs -and $null -ne $Speed.PingMs) { [math]::Round([math]::Max(0.0, ([double]$Speed.LoadedUploadPingMs - [double]$Speed.PingMs)), 1) } else { $null }
    $officialGrade = Get-ArsenikWaveformOfficialGrade -DeltaDownMs $dDown -DeltaUpMs $dUp
    $deltaText = { param($v) if ($null -eq $v) { 'olculemedi' } else { "+{0} ms" -f $v } }
    [pscustomobject]@{
        Status               = 'Success'
        Engine               = 'Waveform Bufferbloat Engine (speed.cloudflare.com)'
        Grade                = $grade
        OfficialGrade        = $(if ($officialGrade) { $officialGrade } else { 'Olculemedi' })
        GradeText            = $gradeText
        UnloadedPingMs       = $(if ($Speed) { $Speed.PingMs } else { 0 })
        JitterMs             = $(if ($Speed) { $Speed.JitterMs } else { 0 })
        LoadedDownloadPingMs = $(if ($Speed) { $Speed.LoadedDownloadPingMs } else { $null })
        DeltaDown            = $dDown
        DownloadDeltaMs      = (& $deltaText $dDown)
        LoadedUploadPingMs   = $(if ($Speed) { $Speed.LoadedUploadPingMs } else { $null })
        DeltaUp              = $dUp
        UploadDeltaMs        = (& $deltaText $dUp)
        DownloadMbps         = $(if ($Speed) { $Speed.DownloadMbps } else { $null })
        UploadMbps           = $(if ($Speed) { $Speed.UploadMbps } else { $null })
        GatewayDeltaDownMs   = $(if ($Speed -and $Speed.PSObject.Properties['GatewayDeltaDownMs']) { $Speed.GatewayDeltaDownMs } else { $null })
        GatewayDeltaUpMs     = $(if ($Speed -and $Speed.PSObject.Properties['GatewayDeltaUpMs']) { $Speed.GatewayDeltaUpMs } else { $null })
        BloatSource          = $(if ($Speed -and $Speed.PSObject.Properties['BloatSource']) { $Speed.BloatSource } else { $null })
    }
}

function global:Write-KaanProfileBufferbloatReport {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][psobject]$Result, [switch]$Detailed)

    $wfOfficial = Get-ArsenikWaveformOfficialGrade -DeltaDownMs $Result.DeltaDown -DeltaUpMs $Result.DeltaUp
    $displayGrade = if ($wfOfficial) { $wfOfficial } else { $Result.Grade }
    $displayText = switch ($displayGrade) {
        'A+' { "Mukemmel - Sifir Bufferbloat. Oyun, yayin ve konferans icin ideal." }
        'A'  { "Cok Iyi - Minimal yuk gecikmesi. Rekabetci oyunlarda gecikme hissedilmez." }
        'B'  { "Iyi - Kabul edilebilir hafif gecikme. Normal kullanimda sorunsuz." }
        'C'  { "Orta - Yuk altinda ping dalgalanmasi var. Oyun sirasinda indirme/yukleme yapilmamali." }
        'D'  { "Zayif - Yuksek tampon birikmesi. Hat doluyken takilmalar olusur." }
        'F'  { "Kritik Bufferbloat - Ciddi gecikme patlamalari! Router SQM (Cake/FQ-CoDel) onerilir." }
        default { "Yuk altinda gecikme sondasi donmedi; not verilemedi." }
    }
    $lvl = switch ($displayGrade) {
        'A+' { 'OK' } 'A' { 'OK' } 'B' { 'Info' } 'C' { 'Warn' } 'D' { 'Warn' } 'F' { 'Err' } default { 'Skip' }
    }
    $badge = Format-ArsenikBadge -Text $displayGrade -Level $lvl
    $strictTag = if ($wfOfficial -and $Result.Grade -and $Result.Grade -ne 'Olculemedi' -and $wfOfficial -ne $Result.Grade) { "  (Siki profil esigi: $($Result.Grade))" } else { '' }

    $loadedStr = {
        param($Loaded, $Delta)
        if ($null -eq $Loaded) { return @('olculemedi', 'Muted') }
        $d = [math]::Max(0.0, [double]$Loaded - [double]$Result.UnloadedPingMs)
        $col = if ($d -lt 30) { 'Green' } elseif ($d -lt 60) { 'Amber' } else { 'Red' }
        @(("{0} ms ({1})" -f $Loaded, $Delta), $col)
    }
    $down = & $loadedStr $Result.LoadedDownloadPingMs $Result.DownloadDeltaMs
    $up   = & $loadedStr $Result.LoadedUploadPingMs $Result.UploadDeltaMs

    Write-ArsenikKV -Key 'Waveform Notu' -Value ("{0} {1}{2}" -f $badge, $displayText, $strictTag) -ValueColor 'Text'
    Write-ArsenikKV -Key 'Temel Gecikme' -Value ("{0} ms (Jitter: +-{1} ms)" -f $Result.UnloadedPingMs, $Result.JitterMs) -ValueColor 'Text'
    Write-ArsenikKV -Key 'Indirmede'     -Value $down[0] -ValueColor $down[1]
    Write-ArsenikKV -Key 'Yuklemede'     -Value $up[0]   -ValueColor $up[1]
    if ($Detailed) {
        $dlTxt = if ($null -eq $Result.DownloadMbps) { 'olculemedi' } else { "{0} Mbps  [{1} MB/s]" -f $Result.DownloadMbps, [math]::Round($Result.DownloadMbps / 8, 2) }
        $ulTxt = if ($null -eq $Result.UploadMbps)   { 'olculemedi' } else { "{0} Mbps  [{1} MB/s]" -f $Result.UploadMbps, [math]::Round($Result.UploadMbps / 8, 2) }
        Write-ArsenikKV -Key 'Indirme Hizi' -Value $dlTxt -ValueColor 'Cyan'
        Write-ArsenikKV -Key 'Yukleme Hizi' -Value $ulTxt -ValueColor 'Purple'
    }
    if ($Result.PSObject.Properties['BloatSource'] -and -not [string]::IsNullOrWhiteSpace($Result.BloatSource)) {
        $bsCol = if ($Result.BloatSource -like 'Temiz*') { 'Green' } elseif ($Result.BloatSource -like 'Yerel*') { 'Amber' } else { 'Cyan' }
        Write-ArsenikKV -Key 'Bloat Kaynagi' -Value $Result.BloatSource -ValueColor $bsCol
    }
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
                        if ($la -notin @('127.0.0.1', '::1', '0.0.0.0', '::')) { continue }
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
                    $nsLines = @(& netstat.exe -ano 2>$null)
                    foreach ($nl in $nsLines) {
                        $lineText = [string]$nl
                        $m = [regex]::Match($lineText, '^\s*UDP\s+(\[?::1?\]?|127\.0\.0\.1|0\.0\.0\.0):53\s+\S+\s+(\d+)\s*$', 'IgnoreCase, CultureInvariant')
                        if (-not $m.Success) {
                            $m = [regex]::Match($lineText, '^\s*TCP\s+(\[?::1?\]?|127\.0\.0\.1|0\.0\.0\.0):53\s+\S+\s+(?:LISTENING|LISTEN)\s+(\d+)\s*$', 'IgnoreCase, CultureInvariant')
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
                if (Test-Path -LiteralPath $wkPath) {
                    foreach ($sub in @(Get-ChildItem -LiteralPath $wkPath -ErrorAction SilentlyContinue)) {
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

    # 3. External IPv4/IPv6, Geolocation, ASN, ISP, Cloudflare Edge & DNS Protocol/PoP (strict <= 1500ms probe caps)
    $fetchWithTimeout = {
        param($Client, [string]$Url, [int]$TimeoutMs = 1500, [switch]$AcceptJson, [string]$Referer = '')
        if (-not $Client -or [string]::IsNullOrWhiteSpace($Url)) { return $null }
        $cts = [System.Threading.CancellationTokenSource]::new($TimeoutMs)
        $req = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, $Url)
        try {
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
            $rawMeta = & $fetchWithTimeout $metaClient 'https://speed.cloudflare.com/meta' 1500 -Referer 'https://speed.cloudflare.com/'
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
            $rawIp = & $fetchWithTimeout $metaClient 'https://ipinfo.io/json' 1500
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
            $rawV4 = & $fetchWithTimeout $metaClient 'https://api4.ipify.org' 1500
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
            $rawV6 = & $fetchWithTimeout $metaClient 'https://api6.ipify.org' 1500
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
            $ndRaw = & $fetchWithTimeout $metaClient 'https://test.nextdns.io/' 1500 -AcceptJson
            $ndObj = $null
            if (-not [string]::IsNullOrWhiteSpace($ndRaw)) {
                if ($ndRaw.Trim().StartsWith('{')) {
                    $ndObj = $ndRaw | ConvertFrom-Json -ErrorAction SilentlyContinue
                } else {
                    $xhrMatch = [regex]::Match($ndRaw, 'https://([a-z0-9]+\.test\.nextdns\.io)/', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
                    if ($xhrMatch.Success) {
                        $ndRaw2 = & $fetchWithTimeout $metaClient $xhrMatch.Value 1500 -AcceptJson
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
    $dnsTxtFinal = (@($ctx.SystemDns) + @($ctx.AllSystemDns) + @($ctx.LocalDnsProxy) + @($ctx.DohServers) + @($ctx.EgressDns) + @($ctx.EgressDnsPtr)) -join ' '
    if ([regex]::IsMatch($dnsTxtFinal, 'nextdns|45\.90\.28\.|45\.90\.30\.|45\.11\.106\.|185\.40\.106\.|45\.136\.155\.|2a07:a8c0:|2a07:a8c1:', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
        $ctx.DnsProvider = 'NextDNS'
    } elseif ([regex]::IsMatch($dnsTxtFinal, 'cloudflare|one\.one|1\.1\.1\.1|1\.0\.0\.1|2606:4700:', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
        $ctx.DnsProvider = 'Cloudflare'
    } elseif ([regex]::IsMatch($dnsTxtFinal, 'google|8\.8\.8\.8|8\.8\.4\.4|2001:4860:', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
        $ctx.DnsProvider = 'Google'
    } elseif ([regex]::IsMatch($dnsTxtFinal, 'quad9|9\.9\.9\.9|149\.112\.112\.|2620:fe::', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
        $ctx.DnsProvider = 'Quad9'
    } elseif ([regex]::IsMatch($dnsTxtFinal, 'adguard|94\.140\.14\.|94\.140\.15\.|2a10:50c0:', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
        $ctx.DnsProvider = 'AdGuard'
    }
    return [pscustomobject]$ctx
}

function global:Invoke-ArsenikOoklaEngine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        $HttpClient
    )

    $ooklaResult = $null
    $speedtestExe = Find-KaanProfileOoklaSpeedtestExe
    $ooklaExecuted = $false

    if ($speedtestExe) {
        try {
            Write-Host "  * Ookla Speedtest CLI baglantisi sinaniyor..." -ForegroundColor Gray
            $global:LASTEXITCODE = 0
            $rawOutput = & $speedtestExe --accept-license --accept-gdpr -f json -p no 2>&1
            $parsed = $null
            foreach ($line in @($rawOutput)) {
                $lineStr = "$line".Trim()
                if ($lineStr -match '"type"\s*:\s*"result"' -or ($lineStr -match '"download"' -and $lineStr -match '"bandwidth"')) {
                    try {
                        $candidate = $lineStr | ConvertFrom-Json -ErrorAction Stop
                        if ($candidate -and $candidate.download -and [double]$candidate.download.bandwidth -gt 0) {
                            $parsed = $candidate
                            break
                        }
                    } catch { $null = $_ }
                }
            }
            if ($parsed -and -not $parsed.PSObject.Properties['error'] -and $parsed.download -and [double]$parsed.download.bandwidth -gt 0) {
                $ooklaLoadedDown = if ($parsed.download.latency -and $parsed.download.latency.iqm) { [math]::Round([double]$parsed.download.latency.iqm, 1) } else { $null }
                $ooklaLoadedUp   = if ($parsed.upload.latency -and $parsed.upload.latency.iqm) { [math]::Round([double]$parsed.upload.latency.iqm, 1) } else { $null }
                $ooklaPing       = [math]::Round([double]$parsed.ping.latency, 1)
                $ooklaDeltaDown  = if ($null -ne $ooklaLoadedDown) { [math]::Max(0.0, [math]::Round($ooklaLoadedDown - $ooklaPing, 1)) } else { $null }
                $ooklaDeltaUp    = if ($null -ne $ooklaLoadedUp) { [math]::Max(0.0, [math]::Round($ooklaLoadedUp - $ooklaPing, 1)) } else { $null }
                $ooklaGrade      = if ($null -ne $ooklaDeltaDown -or $null -ne $ooklaDeltaUp) { Get-KaanProfileBufferbloatGrade -DeltaDownMs $ooklaDeltaDown -DeltaUpMs $ooklaDeltaUp } else { $null }
                $ooklaWfGrade    = if ($null -ne $ooklaDeltaDown -or $null -ne $ooklaDeltaUp) { Get-ArsenikWaveformOfficialGrade -DeltaDownMs $ooklaDeltaDown -DeltaUpMs $ooklaDeltaUp } else { $null }
                $srvName         = [string]$parsed.server.name
                $srvLoc          = [string]$parsed.server.location
                $srvCountry      = [string]$parsed.server.country
                $srvHost         = [string]$parsed.server.host
                $srvId           = [string]$parsed.server.id
                $locParts        = @($srvLoc, $srvCountry | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                $locJoined       = $locParts -join ', '
                $srvDisplay      = "{0} - {1}" -f $srvName, $(if ($locJoined) { $locJoined } else { $srvLoc })
                if ($srvId) { $srvDisplay += " [ID:$srvId]" }
                if ($srvHost) { $srvDisplay += " ($srvHost)" }

                $ooklaResult = [pscustomobject]@{
                    Status                = 'Success'
                    Engine                = 'Ookla Speedtest CLI'
                    Server                = $srvDisplay
                    ServerName            = $srvName
                    ServerLocation        = $locJoined
                    ServerCountry         = $srvCountry
                    ServerHost            = $srvHost
                    ServerId              = $srvId
                    ExternalIp            = if ($parsed.interface -and $parsed.interface.externalIp) { [string]$parsed.interface.externalIp } else { $null }
                    ISP                   = $parsed.isp
                    PingMs                = $ooklaPing
                    JitterMs              = [math]::Round([double]$parsed.ping.jitter, 1)
                    PacketLoss            = if ($null -ne $parsed.packetLoss) { [math]::Round([double]$parsed.packetLoss, 2) } else { 0.0 }
                    DownloadMbps          = [math]::Round(([double]$parsed.download.bandwidth * 8) / 1000000, 2)
                    UploadMbps            = [math]::Round(([double]$parsed.upload.bandwidth * 8) / 1000000, 2)
                    LoadedDownloadPingMs  = $ooklaLoadedDown
                    LoadedUploadPingMs    = $ooklaLoadedUp
                    DeltaDown             = $ooklaDeltaDown
                    DeltaUp               = $ooklaDeltaUp
                    Grade                 = $ooklaGrade
                    OfficialWaveformGrade = $ooklaWfGrade
                    ResultUrl             = if ($parsed.result -and $parsed.result.url) { $parsed.result.url } else { $null }
                }
                $ooklaExecuted = $true
            } else {
                Write-Host "  [!] Ookla CLI cikti vermedi; HTTP motoruna geciliyor..." -ForegroundColor Cyan
            }
        } catch {
            Write-Host "  [!] Ookla CLI calisma hatasi: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }

    if (-not $ooklaExecuted -and $HttpClient) {
        try {
            Write-Host "  * Ookla altyapi sunucu listesi aliniyor..." -ForegroundColor Gray
            $clientXml = $HttpClient.GetStringAsync('https://www.speedtest.net/speedtest-config.php').GetAwaiter().GetResult()
            $xmlDoc = [xml]$clientXml
            $cIsp = $xmlDoc.settings.client.isp

            $serversJson = $HttpClient.GetStringAsync('https://www.speedtest.net/api/js/servers?engine=js').GetAwaiter().GetResult()
            $targetServer = ($serversJson | ConvertFrom-Json) | Select-Object -First 1

            if ($targetServer) {
                $baseUrl = $targetServer.url -replace '/upload\.php$', ''
                $pings = [System.Collections.Generic.List[double]]::new()
                for ($p = 0; $p -lt 4; $p++) {
                    $swP = [System.Diagnostics.Stopwatch]::StartNew()
                    try {
                        $pResp = $HttpClient.GetStringAsync("$baseUrl/latency.txt").GetAwaiter().GetResult()
                        $swP.Stop()
                        if ($pResp -match 'test=test') { $pings.Add([math]::Round($swP.Elapsed.TotalMilliseconds, 1)) }
                    } catch { $swP.Stop() }
                }

                $avgP = if ($pings.Count -gt 0) { [math]::Round(($pings | Measure-Object -Average).Average, 1) } else { 0 }
                $jitt = 0.0
                if ($pings.Count -gt 1) {
                    $diffs = for ($idx = 1; $idx -lt $pings.Count; $idx++) { [math]::Abs($pings[$idx] - $pings[$idx - 1]) }
                    $jitt = [math]::Round(($diffs | Measure-Object -Average).Average, 1)
                }

                $dlSw = [System.Diagnostics.Stopwatch]::StartNew()
                $dlBytes = 0
                try {
                    $dlData = $HttpClient.GetByteArrayAsync("$baseUrl/random4000x4000.jpg").GetAwaiter().GetResult()
                    $dlSw.Stop()
                    $dlBytes = $dlData.Length
                } catch { $dlSw.Stop() }

                $dlEngine = 'Ookla Dogrudan Altyapi'
                if ($dlBytes -eq 0) {
                    $dlSw = [System.Diagnostics.Stopwatch]::StartNew()
                    try {
                        $dlData = $HttpClient.GetByteArrayAsync('https://speed.cloudflare.com/__down?bytes=25000000').GetAwaiter().GetResult()
                        $dlSw.Stop()
                        $dlBytes = $dlData.Length
                        $dlEngine = 'Ookla sunucusu (ping) + Cloudflare (indirme)'
                    } catch { $dlSw.Stop() }
                }
                $dlMbps = if ($dlSw.Elapsed.TotalSeconds -gt 0 -and $dlBytes -gt 0) {
                    [math]::Round((($dlBytes * 8) / 1000000) / $dlSw.Elapsed.TotalSeconds, 2)
                } else { $null }

                if ($dlMbps -and $dlMbps -gt 0) {
                    $ooklaResult = [pscustomobject]@{
                        Status       = 'Success'
                        Engine       = $dlEngine
                        Server       = "$($targetServer.sponsor) ($($targetServer.name))"
                        ISP          = $cIsp
                        PingMs       = $avgP
                        JitterMs     = $jitt
                        PacketLoss   = 0.0
                        DownloadMbps = $dlMbps
                        UploadMbps   = $null
                        Grade        = $null
                        ResultUrl    = $null
                    }
                }
            }
        } catch { $null = $_ }
    }

    return $ooklaResult
}

function global:Find-ArsenikLibreSpeedExe {
    [CmdletBinding()]
    [OutputType([string])]
    param()
    $cmd = Get-Command librespeed-cli.exe, librespeed-cli -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and (Test-Path -LiteralPath $cmd.Source)) { return $cmd.Source }
    $linkPath = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\librespeed-cli.exe'
    if (Test-Path -LiteralPath $linkPath) { return $linkPath }
    $pkgRoot = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (Test-Path -LiteralPath $pkgRoot) {
        $found = Get-ChildItem -LiteralPath $pkgRoot -Filter 'librespeed-cli.exe' -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($found) { return $found.FullName }
    }
    return $null
}

function global:Invoke-ArsenikLibreSpeedEngine {
    [CmdletBinding()]
    param([int]$TimeoutSeconds = 45)

    $exe = Find-ArsenikLibreSpeedExe
    if (-not $exe) { return $null }

    Write-Host "  * LibreSpeed CLI (acik kaynak motor) olcumu baslatiliyor..." -ForegroundColor Gray
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $exe
    $psi.Arguments = '--json --concurrent 4'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)

    $proc = $null
    $outText = ''
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        if ($proc) {
            $outTask = $proc.StandardOutput.ReadToEndAsync()
            $errTask = $proc.StandardError.ReadToEndAsync()
            if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) {
                try { $proc.Kill() } catch { $null = $_ }
                return $null
            }
            $outText = $outTask.GetAwaiter().GetResult()
            $null = $errTask.GetAwaiter().GetResult()
        }
    } catch {
        Write-KaanProfileTrace -Scope 'LibreSpeed' -Message "LibreSpeed CLI hatasi: $($_.Exception.Message)"
        return $null
    } finally {
        if ($proc) { $proc.Dispose() }
    }

    if ([string]::IsNullOrWhiteSpace($outText)) { return $null }
    try {
        $parsed = $outText | ConvertFrom-Json -ErrorAction Stop
        $item = @($parsed) | Select-Object -First 1
        if (-not $item) { return $null }
        $dl = if ($null -ne $item.download) { [math]::Round([double]$item.download, 2) } else { $null }
        $ul = if ($null -ne $item.upload) { [math]::Round([double]$item.upload, 2) } else { $null }
        $ping = if ($null -ne $item.ping) { [math]::Round([double]$item.ping, 1) } else { $null }
        $jitter = if ($null -ne $item.jitter) { [math]::Round([double]$item.jitter, 1) } else { $null }
        $srvName = if ($item.server -and $item.server.name) { [string]$item.server.name } else { 'LibreSpeed Sunucusu' }
        $srvSponsor = if ($item.server -and $item.server.sponsor) { " ($($item.server.sponsor))" } else { '' }
        $isp = if ($item.client -and $item.client.org) { [string]$item.client.org } elseif ($item.client -and $item.client.isp) { [string]$item.client.isp } else { '--' }
        if ($dl -and $dl -gt 0) {
            return [pscustomobject]@{
                Status       = 'Success'
                Engine       = 'LibreSpeed CLI (Acik Kaynak)'
                Server       = "$srvName$srvSponsor"
                ISP          = $isp
                PingMs       = $ping
                JitterMs     = $jitter
                DownloadMbps = $dl
                UploadMbps   = $ul
            }
        }
    } catch {
        Write-KaanProfileTrace -Scope 'LibreSpeed' -Message "LibreSpeed JSON ayristirilamadi: $($_.Exception.Message)"
    }
    return $null
}

function global:librespeed {
    <#
    .SYNOPSIS
        Acik kaynak LibreSpeed CLI hiz olcumunu calistirir.
    #>
    [CmdletBinding()]
    param([switch]$Json)

    if (-not $Json) {
        Write-ArsenikBanner -Title 'LIBRESPEED CLI | Acik Kaynak Hiz Olcumu' -Accent 'Cyan'
    }
    $res = Invoke-ArsenikLibreSpeedEngine
    if (-not $res) {
        Write-Host "  [!] librespeed-cli bulunamadi veya yanit vermedi (winget install LibreSpeed.librespeed-cli)." -ForegroundColor Yellow
        return
    }
    if ($Json) { return $res }
    Write-ArsenikKV -Key 'Test Sunucusu' -Value $res.Server -ValueColor 'Green'
    Write-ArsenikKV -Key 'Gecikme'       -Value ("{0} ms (Jitter: +-{1} ms)" -f $res.PingMs, $res.JitterMs) -ValueColor 'Green'
    Write-ArsenikKV -Key 'Indirme'       -Value ("{0} Mbps  [{1} MB/s]" -f $res.DownloadMbps, [math]::Round($res.DownloadMbps / 8, 2)) -ValueColor 'Cyan'
    if ($res.UploadMbps -gt 0) {
        Write-ArsenikKV -Key 'Yukleme'   -Value ("{0} Mbps  [{1} MB/s]" -f $res.UploadMbps, [math]::Round($res.UploadMbps / 8, 2)) -ValueColor 'Purple'
    }
    Write-Host ''
}

function global:Invoke-ArsenikFastEngine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $HttpClient,
        [double]$BaselineDownloadMbps = 0.0
    )

    $fastTokens = [System.Collections.Generic.List[string]]::new()
    try {
        $fHtml = $HttpClient.GetStringAsync('https://fast.com').GetAwaiter().GetResult()
        if (-not [string]::IsNullOrWhiteSpace($fHtml)) {
            $jsMatch = [regex]::Match($fHtml, '(?:^|["''/])(app-[a-zA-Z0-9_-]+\.js)', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
            if ($jsMatch.Success -and -not [string]::IsNullOrWhiteSpace($jsMatch.Groups[1].Value)) {
                $jsCode = $HttpClient.GetStringAsync("https://fast.com/$($jsMatch.Groups[1].Value)").GetAwaiter().GetResult()
                if (-not [string]::IsNullOrWhiteSpace($jsCode)) {
                    $tokMatch = [regex]::Match($jsCode, 'token\s*:\s*["'']([a-zA-Z0-9_-]+)["'']', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
                    if ($tokMatch.Success -and -not [string]::IsNullOrWhiteSpace($tokMatch.Groups[1].Value)) {
                        $fastTokens.Add($tokMatch.Groups[1].Value)
                    }
                }
            }
        }
    } catch {
        Write-KaanProfileTrace -Scope 'FastCom' -Message "Fast.com dinamik token alinamadi: $($_.Exception.Message)"
    }
    foreach ($fbToken in @('YXNkZmFzZGxmbnNkYWZoYXNkZmhrYWxm', 'dG9rZW46IldYVjR5ZkJBNVgi')) {
        if (-not $fastTokens.Contains($fbToken)) { $fastTokens.Add($fbToken) }
    }

    $fastDlMbps = 0.0
    $fastServerName = 'Netflix Open Connect (OCA)'
    $fastServerLoc  = '--'
    $fastServerHost = '--'
    $fastClientIsp  = $null
    $targets = @()

    foreach ($fToken in $fastTokens) {
        if ([string]::IsNullOrWhiteSpace($fToken)) { continue }
        try {
            $fastApiUrl = "https://api.fast.com/netflix/speedtest/v2?https=true&token=$fToken&urlCount=5"
            $fastJson = $HttpClient.GetStringAsync($fastApiUrl).GetAwaiter().GetResult()
            if ([string]::IsNullOrWhiteSpace($fastJson)) { continue }
            $fastObj = $fastJson | ConvertFrom-Json -ErrorAction Stop
            if ($fastObj -and $fastObj.PSObject.Properties['targets'] -and $null -ne $fastObj.targets) {
                $parsed = @($fastObj.targets)
                if ($parsed.Count -gt 0) {
                    $targets = $parsed
                    if ($fastObj.PSObject.Properties['client'] -and $fastObj.client -and $fastObj.client.isp) {
                        $fastClientIsp = [string]$fastObj.client.isp
                    }
                    break
                }
            }
        } catch {
            Write-KaanProfileTrace -Scope 'FastCom' -Message "Fast.com API sorgusu basarisiz: $($_.Exception.Message)"
        }
    }

    if ($targets.Count -gt 0) {
        $validTargets = @($targets | Where-Object {
            if ($null -eq $_ -or -not $_.PSObject.Properties['url'] -or [string]::IsNullOrWhiteSpace([string]$_.url)) { return $false }
            $parsedUri = $null
            if (-not [System.Uri]::TryCreate([string]$_.url, [System.UriKind]::Absolute, [ref]$parsedUri)) { return $false }
            return ($parsedUri.Scheme -eq 'http' -or $parsedUri.Scheme -eq 'https')
        })
        if ($validTargets.Count -gt 0) {
            Write-Host "  * Netflix OCA dugumlerinden 8-akimli gigabit olcumu baslatiliyor (1s isinma + 3.5s olcum)..." -ForegroundColor Gray

            if ($PSVersionTable.PSEdition -eq 'Desktop') {
                if ([System.Net.ServicePointManager]::DefaultConnectionLimit -lt 32) {
                    [System.Net.ServicePointManager]::DefaultConnectionLimit = 32
                }
                foreach ($vt in $validTargets) {
                    try {
                        $sp = [System.Net.ServicePointManager]::FindServicePoint([uri]$vt.url)
                        if ($sp.ConnectionLimit -lt 32) { $sp.ConnectionLimit = 32 }
                        $sp.Expect100Continue = $false
                    } catch { $null = $_ }
                }
            }

            $primary = $validTargets[0]
            $pUri = $null
            if ([System.Uri]::TryCreate([string]$primary.url, [System.UriKind]::Absolute, [ref]$pUri) -and $pUri) {
                $fastServerHost = $pUri.Host
            }
            if ($primary.PSObject.Properties['location'] -and $primary.location) {
                $locArr = @($primary.location.city, $primary.location.country | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                if ($locArr.Count -gt 0) { $fastServerLoc = ($locArr -join ', ') }
            }
            $sepDot = [char]0x00B7
            $fastServerName = if ($fastServerLoc -ne '--') { "Netflix OCA ($fastServerHost $sepDot $fastServerLoc)" } else { "Netflix OCA ($fastServerHost)" }

            # 8 concurrent time-windowed streaming workers (prevents slow overseas OCA stragglers from skewing throughput)
            $benchReady = Ensure-ArsenikFastBench

            $fastClient = New-ArsenikHttpClient -TimeoutSec 15 -PreferHttp2:$false
            if ($fastClient) {
                $fastClient.DefaultRequestHeaders.Add('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36')
                try {
                    [string[]]$targetUrlArr = @($validTargets | ForEach-Object { [string]$_.url } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                    if ($targetUrlArr.Count -gt 0) {
                        if ($benchReady) {
                            $mbps = [ArsenikFastBenchV2]::MeasureMbps($fastClient, $targetUrlArr, 8, 1000, 3500, $true)
                            if ($mbps -gt 0) { $fastDlMbps = [math]::Round($mbps, 2) }
                        } else {
                            # Fallback if Add-Type is blocked
                            try {
                                $u0 = $targetUrlArr[0]
                                $sep0 = if ($u0.Contains('?')) { '&' } else { '?' }
                                $swFast = [System.Diagnostics.Stopwatch]::StartNew()
                                $bytes0 = $fastClient.GetByteArrayAsync("${u0}${sep0}range=0-12582911").GetAwaiter().GetResult()
                                $swFast.Stop()
                                if ($bytes0 -and $bytes0.Length -gt 0 -and $swFast.Elapsed.TotalSeconds -gt 0) {
                                    $fastDlMbps = [math]::Round((($bytes0.Length * 8.0) / $swFast.Elapsed.TotalSeconds) / 1000000.0, 2)
                                }
                            } catch {
                                Write-KaanProfileTrace -Scope 'FastCom' -Message "Fast.com fallback indirme hatasi: $($_.Exception.Message)"
                            }
                        }
                    }
                } finally {
                    $fastClient.Dispose()
                }
            }
        } else {
            Write-Host "  [!] Fast.com gecerli hedef URL donmedi; test kilitlenmeden devam ediliyor." -ForegroundColor DarkGray
        }
    } else {
        Write-Host "  [!] Fast.com API uclarina ulasilamadi; test kilitlenmeden devam ediliyor." -ForegroundColor DarkGray
    }

    $throttleRatio = $null
    if ($fastDlMbps -le 0) {
        $throttleStatus = 'Netflix CDN hizi olculemedi'
    } elseif ($BaselineDownloadMbps -gt 0) {
        $throttleRatio = [math]::Round(($fastDlMbps / $BaselineDownloadMbps) * 100, 1)
        $ratioText = '%{0}' -f $throttleRatio
        if ($throttleRatio -ge 75) {
            $throttleStatus = "Kisitlama YOK (Tam Hiz - $ratioText)"
        } elseif ($throttleRatio -ge 50) {
            $throttleStatus = "Hafif Peering Farki ($ratioText)"
        } else {
            $throttleStatus = "UYARI: Video Throttling Tespiti! ($ratioText)"
        }
    } else {
        $throttleStatus = "Netflix CDN hizi: {0} Mbps (karsilastirma baz hizi yok)" -f $fastDlMbps
    }

    return [pscustomobject]@{
        Status          = if ($fastDlMbps -gt 0) { 'Success' } else { 'Failed' }
        Engine          = 'Fast.com (Netflix CDN)'
        Server          = $fastServerName
        ServerHost      = $fastServerHost
        ServerLocation  = $fastServerLoc
        ClientISP       = $fastClientIsp
        DownloadMbps    = if ($fastDlMbps -gt 0) { $fastDlMbps } else { $null }
        ThrottlingRatio = if ($null -ne $throttleRatio) { '%{0}' -f $throttleRatio } else { '--' }
        ThrottlingGrade = $throttleStatus
        ThrottlePct     = $throttleRatio
    }
}

function global:Invoke-ArsenikPingZeroEngine {
    [CmdletBinding()]
    param(
        [ValidateRange(1, 100)]
        [int]$Count = 10,
        [switch]$Quiet
    )

    $latencyTargets = [System.Collections.Generic.List[object]]::new()
    foreach ($gw in @(Get-KaanProfileDefaultGateway | Select-Object -First 1)) {
        $latencyTargets.Add([pscustomobject]@{ Name = 'Ag Gecidi (yerel)'; Address = $gw; Local = $true; Category = 'Local' })
    }
    foreach ($t in @(
        @{ Name = 'Cloudflare Edge';       Address = '1.1.1.1';         Category = 'DNS' },
        @{ Name = 'Google Public DNS';     Address = '8.8.8.8';         Category = 'DNS' },
        @{ Name = 'Quad9 DNS';             Address = '9.9.9.9';         Category = 'DNS' },
        @{ Name = 'Riot Games TR (Ist.)';  Address = '104.160.143.212'; Category = 'Game' },
        @{ Name = 'Valve CS2 (Viyana)';    Address = '146.66.155.1';    Category = 'Game' },
        @{ Name = 'Valve CS2 (Frankfurt)'; Address = '155.133.226.1';   Category = 'Game' },
        @{ Name = 'Blizzard EU Hub';       Address = '185.60.112.157';  Category = 'Game' }
    )) {
        $latencyTargets.Add([pscustomobject]@{ Name = $t.Name; Address = $t.Address; Local = $false; Category = $t.Category })
    }

    $latency = @(Measure-KaanProfileLatency -Target $latencyTargets.ToArray() -Count $Count -TimeoutMs 1000 -IntervalMs 100)

    # TCP 443 Fallback for ICMP-blocked game hubs
    $localAddrs = @($latencyTargets | Where-Object { $_.Local } | ForEach-Object { $_.Address })
    foreach ($row in $latency) {
        $row | Add-Member -NotePropertyName 'Protocol' -NotePropertyValue 'ICMP' -Force
        if ($row.Replies -eq 0 -and ($row.Address -notin $localAddrs)) {
            $tcpSamples = [System.Collections.Generic.List[double]]::new()
            for ($tp = 0; $tp -lt 3; $tp++) {
                $tcpClient = $null
                try {
                    $tcpClient = [System.Net.Sockets.TcpClient]::new()
                    $swTcp = [System.Diagnostics.Stopwatch]::StartNew()
                    $cTask = $tcpClient.ConnectAsync($row.Address, 443)
                    if ($cTask.Wait(600) -and $tcpClient.Connected) {
                        $swTcp.Stop()
                        $tcpSamples.Add([math]::Round($swTcp.Elapsed.TotalMilliseconds, 1))
                    } else {
                        $swTcp.Stop()
                    }
                } catch { $null = $_ } finally {
                    if ($tcpClient) { $tcpClient.Dispose() }
                }
            }
            if ($tcpSamples.Count -gt 0) {
                $row.Protocol = 'TCP'
                $row.Replies = $tcpSamples.Count
                $row.LossPct = [math]::Round(100 * (3 - $tcpSamples.Count) / 3, 0)
                $row.MinMs = ($tcpSamples | Measure-Object -Minimum).Minimum
                $row.AvgMs = [math]::Round(($tcpSamples | Measure-Object -Average).Average, 1)
                $row.MaxMs = ($tcpSamples | Measure-Object -Maximum).Maximum
                $tcpP95Raw = Get-KaanProfilePercentile -Values $tcpSamples.ToArray() -Percentile 0.95
                $tcpP95 = if ($null -ne $tcpP95Raw) { [math]::Round($tcpP95Raw, 1) } else { $null }
                $row | Add-Member -NotePropertyName 'P95Ms' -NotePropertyValue $tcpP95 -Force
                if ($tcpSamples.Count -gt 1) {
                    $tDiffs = for ($k = 1; $k -lt $tcpSamples.Count; $k++) { [math]::Abs($tcpSamples[$k] - $tcpSamples[$k - 1]) }
                    $row.JitterMs = [math]::Round(($tDiffs | Measure-Object -Average).Average, 1)
                }
            }
        }
    }

    if (-not $Quiet) {
        Write-Host ("  {0,-24} {1,-16} {2,7} {3,7} {4,7} {5,7} {6,8} {7,6}" -f 'HEDEF', 'ADRES', 'MIN', 'ORT', 'P95', 'MAKS', 'JITTER', 'KAYIP') -ForegroundColor Gray
        Write-Host ("  {0}" -f (([string]$global:ArsenikGlyphs.H) * 86)) -ForegroundColor DarkGray
        $fmt = { param($v) if ($null -eq $v) { '--' } else { '{0:0.#}' -f $v } }
        foreach ($row in $latency) {
            $color = if ($row.Replies -eq 0) { 'Red' } elseif ($row.LossPct -gt 0 -or $row.JitterMs -gt 10) { 'Yellow' } else { 'Green' }
            $dispName = if ($row.Protocol -eq 'TCP') { "$($row.Name) [TCP]" } else { $row.Name }
            $rowP95 = if ($row.PSObject.Properties['P95Ms']) { $row.P95Ms } else { $null }
            Write-Host ("  {0,-24} {1,-16} {2,7} {3,7} {4,7} {5,7} {6,8} {7,5}%" -f (Format-ArsenikTruncate -Text $dispName -MaxLength 24), $row.Address, (& $fmt $row.MinMs), (& $fmt $row.AvgMs), (& $fmt $rowP95), (& $fmt $row.MaxMs), (& $fmt $row.JitterMs), $row.LossPct) -ForegroundColor $color
        }
    }

    $gwRow = $latency | Where-Object { $_.Address -in $localAddrs } | Select-Object -First 1
    $gameAddrs = @($latencyTargets | Where-Object { $_.Category -eq 'Game' } | ForEach-Object Address)
    $remote = @($latency | Where-Object { $_.Replies -gt 0 -and $_.Address -in $gameAddrs })
    if ($remote.Count -eq 0) {
        $remote = @($latency | Where-Object { $_.Replies -gt 0 -and $_.Address -notin $localAddrs })
    }
    $best = $remote | Sort-Object AvgMs | Select-Object -First 1
    $lowestPing = if ($best) { $best.MinMs } else { 9999.0 }
    $avgGamePing = if ($remote.Count) { [math]::Round(($remote | Measure-Object -Property AvgMs -Average).Average, 1) } else { 0.0 }
    $gameJitter = if ($best -and $null -ne $best.JitterMs) { $best.JitterMs } else { 0.0 }
    $bestP95 = if ($best -and $best.PSObject.Properties['P95Ms']) { $best.P95Ms } else { $null }

    $gradePing = if ($best) { $best.AvgMs } else { 9999.0 }
    $gamingGrade = if ($gradePing -lt 25 -and $gameJitter -le 5.0 -and ($null -eq $bestP95 -or [double]$bestP95 -lt 35.0)) { 'Kusursuz (E-Spor / Turnuva Duzeyi)' }
                   elseif ($gradePing -lt 25) { 'Cok Iyi (Hafif Dalgalanma)' }
                   elseif ($gradePing -lt 50) { 'Cok Iyi (Akici Rekabetci Oyun)' }
                   elseif ($gradePing -lt 85) { 'Orta (Kabul Edilebilir Gecikme)' }
                   else { 'Yuksek (Takilma Riski)' }

    return [pscustomobject]@{
        Status          = if ($best) { 'Success' } else { 'Failed' }
        Engine          = 'PingZero Parallel Latency Engine'
        BestPingMs      = $lowestPing
        BestAvgMs       = if ($best) { $best.AvgMs } else { 0.0 }
        BestP95Ms       = $bestP95
        BestHub         = if ($best) { $best.Name } else { '' }
        AvgPingMs       = $avgGamePing
        JitterMs        = $gameJitter
        GatewayAvgMs    = if ($gwRow) { $gwRow.AvgMs } else { $null }
        GatewayJitterMs = if ($gwRow) { $gwRow.JitterMs } else { $null }
        GamingGrade     = $gamingGrade
        Targets         = $latency
    }
}

function global:Show-ArsenikSpeedHistory {
    [CmdletBinding()]
    param(
        [int]$Last = 10
    )

    $histFile = Join-Path (Join-Path (Get-KaanProfileRoot) 'data') 'speed_history.jsonl'
    if (-not [System.IO.File]::Exists($histFile)) {
        Write-Host ("  {0} Henuz kayitli hiz testi gecmisi bulunamadi ({1})." -f (Format-ArsenikBadge -Text 'BOS' -Level 'Info'), $histFile)
        return
    }

    $lines = [System.IO.File]::ReadAllLines($histFile) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    $records = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($ln in ($lines | Select-Object -Last $Last)) {
        try {
            $obj = $ln | ConvertFrom-Json -ErrorAction Stop
            if ($obj) { $records.Add($obj) }
        } catch { $null = $_ }
    }

    if ($records.Count -eq 0) {
        Write-Host ("  {0} Hiz gecmisi bos." -f (Format-ArsenikBadge -Text 'BOS' -Level 'Info'))
        return
    }

    $t = $global:ArsenikTheme
    Write-ArsenikBanner -Title 'HIZ TESTI GECMISI & TREND ANALIZI' -Subtitle ("Son {0} olcum ({1})" -f $records.Count, $histFile) -Accent 'Cyan'
    Write-Host ("  {0}{1,-19} {2,-7} {3,12} {4,12} {5,9} {6,8}{7}" -f $t.Amber, 'Tarih / Saat', 'Mod', 'Indirme', 'Yukleme', 'Ping', 'Grade', $t.Reset)
    Write-Host ("  {0}{1}{2}" -f $t.Muted, (([string]$global:ArsenikGlyphs.H) * 76), $t.Reset)

    $dlVals = [System.Collections.Generic.List[double]]::new()
    $ulVals = [System.Collections.Generic.List[double]]::new()
    $pingVals = [System.Collections.Generic.List[double]]::new()
    $gradeOrder = @('A+', 'A', 'B', 'C', 'D', 'F')
    $gradeCounts = [ordered]@{}
    foreach ($gk in $gradeOrder) { $gradeCounts[$gk] = 0 }
    foreach ($r in $records) {
        $tsStr = try { ([DateTime]::Parse($r.Timestamp)).ToString('yyyy-MM-dd HH:mm') } catch { [string]$r.Timestamp }
        $dlStr = if ($null -ne $r.DownloadMbps) { "{0,7:N1} Mbps" -f [double]$r.DownloadMbps } else { '         -- ' }
        $ulStr = if ($null -ne $r.UploadMbps) { "{0,7:N1} Mbps" -f [double]$r.UploadMbps } else { '         -- ' }
        $pStr  = if ($null -ne $r.PingMs) { "{0,5:N1} ms" -f [double]$r.PingMs } else { '     -- ' }
        $gRaw  = if ($r.Grade) { [string]$r.Grade } else { '--' }
        $gLvl  = switch ($gRaw) { 'A+' { 'OK' } 'A' { 'OK' } 'B' { 'Info' } 'C' { 'Warn' } 'D' { 'Warn' } 'F' { 'Err' } default { 'Skip' } }
        $gBadge = if ($gRaw -ne '--') { Format-ArsenikBadge -Text $gRaw -Level $gLvl } else { "$($t.Muted)--$($t.Reset)" }
        if ($null -ne $r.DownloadMbps) { $dlVals.Add([double]$r.DownloadMbps) }
        if ($null -ne $r.UploadMbps) { $ulVals.Add([double]$r.UploadMbps) }
        if ($null -ne $r.PingMs) { $pingVals.Add([double]$r.PingMs) }
        if ($gRaw -ne '--' -and $gRaw -ne 'Olculemedi') {
            if ($gradeCounts.Contains($gRaw)) { $gradeCounts[$gRaw]++ } else { $gradeCounts[$gRaw] = 1 }
        }
        Write-Host ("  {0}{1,-19}{2} {3,-7} {4}{5,12}{2} {6}{7,12}{2} {8,9} {9}" -f $t.Text, $tsStr, $t.Reset, $r.Mode, $t.Cyan, $dlStr, $t.Purple, $ulStr, $pStr, $gBadge)
    }

    $gradeDistParts = @(foreach ($kv in $gradeCounts.GetEnumerator()) {
        if ($kv.Value -gt 0) {
            $dLvl = switch ($kv.Key) { 'A+' { 'OK' } 'A' { 'OK' } 'B' { 'Info' } 'C' { 'Warn' } 'D' { 'Warn' } 'F' { 'Err' } default { 'Skip' } }
            "{0} x{1}" -f (Format-ArsenikBadge -Text $kv.Key -Level $dLvl), $kv.Value
        }
    })
    if ($dlVals.Count -gt 0 -or $ulVals.Count -gt 0 -or $pingVals.Count -gt 0 -or $gradeDistParts.Count -gt 0) {
        Write-ArsenikSection -Title 'TREND OZETI (MIN / ORT / MAKS)' -Accent 'Blue'
        if ($dlVals.Count -gt 0) {
            $dlStats = $dlVals | Measure-Object -Minimum -Average -Maximum
            $sparkDl = Format-ArsenikSparkline -Values $dlVals.ToArray()
            Write-ArsenikKV -Key 'Indirme (Mbps)' -Value ("Min: {0:N1} | Ort: {1:N1} | Maks: {2:N1}" -f $dlStats.Minimum, $dlStats.Average, $dlStats.Maximum) -ValueColor 'Cyan'
            if ($sparkDl) { Write-ArsenikKV -Key 'Indirme Trendi' -Value $sparkDl -ValueColor 'Cyan' }
        }
        if ($ulVals.Count -gt 0) {
            $ulStats = $ulVals | Measure-Object -Minimum -Average -Maximum
            $sparkUl = Format-ArsenikSparkline -Values $ulVals.ToArray()
            Write-ArsenikKV -Key 'Yukleme (Mbps)' -Value ("Min: {0:N1} | Ort: {1:N1} | Maks: {2:N1}" -f $ulStats.Minimum, $ulStats.Average, $ulStats.Maximum) -ValueColor 'Purple'
            if ($sparkUl) { Write-ArsenikKV -Key 'Yukleme Trendi' -Value $sparkUl -ValueColor 'Purple' }
        }
        if ($pingVals.Count -gt 0) {
            $pStats = $pingVals | Measure-Object -Minimum -Average -Maximum
            $sparkP = Format-ArsenikSparkline -Values $pingVals.ToArray()
            Write-ArsenikKV -Key 'Ping (ms)' -Value ("Min: {0:N1} | Ort: {1:N1} | Maks: {2:N1}" -f $pStats.Minimum, $pStats.Average, $pStats.Maximum) -ValueColor 'Green'
            if ($sparkP) { Write-ArsenikKV -Key 'Ping Trendi' -Value $sparkP -ValueColor 'Amber' }
        }
        if ($gradeDistParts.Count -gt 0) {
            Write-ArsenikKV -Key 'Bufferbloat Notu' -Value ($gradeDistParts -join '  ') -ValueColor 'Text'
        }
        Write-ArsenikSectionEnd
    }
    Write-Host ''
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
        [Alias('Gecmis')]
        [switch]$History,
        [ValidateRange(1, 100)]
        [int]$HistoryCount = 10,
        [Alias('Sogutma')]
        [ValidateRange(0, 30)]
        [int]$CooldownSec = 4,
        [string]$ExportPath,
        [switch]$Web,
        [switch]$Json
    )

    if ($Web) {
        Write-Host "  * Waveform Bufferbloat resmi web araci aciliyor..." -ForegroundColor Cyan
        Start-Process 'https://www.waveform.com/tools/bufferbloat'
        return
    }

    if ($History) {
        Show-ArsenikSpeedHistory -Last $HistoryCount
        return
    }

    $runSpecific   = $OoklaOnly -or $CloudflareOnly -or $LibreSpeedOnly -or $FastOnly -or $PingOnly -or $WaveformOnly -or $Quick
    $runAll        = ((-not $runSpecific) -or $CrossValidate) -and (-not $Quick)
    $runOokla      = $runAll -or $OoklaOnly
    $runCloudflare = $runAll -or $CloudflareOnly -or $Quick
    $runLibre      = $LibreSpeedOnly -or $IncludeLibreSpeed
    $runFast       = $runAll -or $FastOnly
    $runPing       = $runAll -or $PingOnly -or $Quick
    $runWaveform   = $runAll -or $WaveformOnly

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
            $needCooldown = $true
        }

        # 2. OOKLA SPEEDTEST
        if ($runOokla -or ($runWaveform -and (-not $waveformResult -or $waveformResult.Grade -eq 'Olculemedi'))) {
            if ($useCooldown -and $needCooldown) {
                Invoke-ArsenikCooldown -Seconds $CooldownSec -Reason 'Waveform -> Ookla kuyruk & TCP sogutmasi'
            }
            Write-ArsenikSection -Title '[2/5] OOKLA SPEEDTEST (Yerel ISS Kapasitesi & Ham Hiz)' -Accent 'Green'
            $ooklaResult = Invoke-ArsenikOoklaEngine -HttpClient $httpClient
            if ($ooklaResult -and $ooklaResult.Status -eq 'Success') {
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
                Write-ArsenikSectionEnd

                # Cross-fill Waveform Bufferbloat from Ookla IQM if Cloudflare hit HTTP 429
                if ($runWaveform -and (-not $waveformResult -or $waveformResult.Grade -eq 'Olculemedi') -and $ooklaResult.Grade) {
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
                }
            } else {
                Write-Host "  [*] Ookla CLI/HTTP baglantisi aktif degil; Cloudflare & Fast.com motorlarina devrediliyor..." -ForegroundColor Cyan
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
                    OfficialWaveformGrade = $cfSpeed.OfficialWaveformGrade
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
                Write-ArsenikSectionEnd
            }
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
                Write-ArsenikSectionEnd
            } else {
                Write-Host "  [*] LibreSpeed CLI yanit vermedi." -ForegroundColor DarkGray
            }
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
                Write-ArsenikSectionEnd
            } catch {
                Write-Host "  [!] Fast.com testi hatasi: $($_.Exception.Message)" -ForegroundColor Yellow
            }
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
                if (-not ($Quick -and -not $runAll)) {
                    $pzP95Str = if ($null -ne $pingResult.BestP95Ms) { (", P95 {0} ms" -f $pingResult.BestP95Ms) } else { '' }
                    Write-ArsenikKV -Key 'En Iyi Sunucu' -Value ("{0} - ort. {1} ms{2}, jitter +-{3} ms" -f $pingResult.BestHub, $pingResult.BestAvgMs, $pzP95Str, $pingResult.JitterMs) -ValueColor 'Green'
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

    if ($runAll) {
        Write-ArsenikBanner -Title "5'LI CAPRAZ DOGRULAMA AG KALITESI VE PERFORMANS TABLOSU" -Accent 'Cyan' -Width 88
        $rowFmt = "  {0,-23} {1,-10} {2,-10} {3,-14} {4,-16} {5}"
        Write-Host ("{0}{1}{2}" -f $t.Muted, ($rowFmt -f 'BENCHMARK MOTORU', 'PING', 'JITTER', 'INDIRME', 'YUKLEME / NOT', 'ORAN'), $t.Reset)
        Write-Host ("{0}  {1}{2}" -f $t.Muted, (([string]$global:ArsenikGlyphs.H) * 88), $t.Reset)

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
        $okDispGrade = if ($ooklaResult -and $ooklaResult.OfficialWaveformGrade) { $ooklaResult.OfficialWaveformGrade } elseif ($ooklaResult) { $ooklaResult.Grade } else { $null }
        if ($ooklaResult -and $okDispGrade) {
            $okStrictNote = if ($ooklaResult.Grade -and $ooklaResult.Grade -ne $okDispGrade) { " | Siki esik: $($ooklaResult.Grade)" } else { '' }
            $okQueueNote = if ((($ooklaResult.DeltaDown -ge 1000) -or ($ooklaResult.DeltaUp -ge 1000)) -and $waveformResult -and ($waveformResult.DeltaDown -lt 200) -and ($waveformResult.DeltaUp -lt 200)) { ' (Coklu-akis TCP kuyruk doyumu)' } else { '' }
            Write-ArsenikKV -Key 'Bufferbloat (Ookla)' -KeyWidth 20 -Value ("[ {0} ] - Indirme: +{1} ms, Yukleme: +{2} ms{3}{4}" -f $okDispGrade, $ooklaResult.DeltaDown, $ooklaResult.DeltaUp, $okStrictNote, $okQueueNote) -ValueColor 'Amber'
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

        # 4-Scenario Readiness Scorecard
        Write-ArsenikSection -Title 'SENARYO UYGUNLUGU' -Accent 'Purple'
        $gradeScore = if ($wfDispGrade -in @('A+','A')) { 3 } elseif ($wfDispGrade -eq 'B') { 2 } elseif ($wfDispGrade -eq 'C') { 1 } else { 0 }
        $gamePingVal = if ($pingResult -and $pingResult.Status -eq 'Success') { [double]$pingResult.BestAvgMs } else { 999.0 }
        $gameRate = if ($gamePingVal -lt 35 -and $gradeScore -ge 2) { @('MUKEMMEL','OK') } elseif ($gamePingVal -lt 60 -and $gradeScore -ge 1) { @('IYI','Info') } elseif ($gamePingVal -lt 95) { @('ORTA','Warn') } else { @('ZAYIF','Err') }
        $streamVal = if ($fastResult -and $fastResult.DownloadMbps) { [double]$fastResult.DownloadMbps } elseif ($consensusDl) { [double]$consensusDl } else { 0.0 }
        $streamRate = if ($streamVal -ge 100) { @('MUKEMMEL','OK') } elseif ($streamVal -ge 35) { @('IYI','Info') } elseif ($streamVal -ge 15) { @('ORTA','Warn') } else { @('ZAYIF','Err') }
        $baseJit = if ($cfResult -and $null -ne $cfResult.JitterMs) { [double]$cfResult.JitterMs } elseif ($ooklaResult) { [double]$ooklaResult.JitterMs } else { 5.0 }
        $meetRate = if ($gradeScore -ge 2 -and $baseJit -le 5) { @('MUKEMMEL','OK') } elseif ($gradeScore -ge 1 -and $baseJit -le 15) { @('IYI','Info') } elseif ($baseJit -le 30) { @('ORTA','Warn') } else { @('ZAYIF','Err') }
        $ulVal = if ($null -ne $consensusUl) { [double]$consensusUl } else { 0.0 }
        $broadRate = if ($ulVal -ge 30 -and $gradeScore -ge 2) { @('MUKEMMEL','OK') } elseif ($ulVal -ge 15 -and $gradeScore -ge 1) { @('IYI','Info') } elseif ($ulVal -ge 6) { @('ORTA','Warn') } else { @('ZAYIF','Err') }

        Write-ArsenikKV -Key 'Rekabetci Oyun'    -KeyWidth 20 -Value ("{0} (Ping: {1} ms, Bufferbloat: {2})" -f (Format-ArsenikBadge -Text $gameRate[0] -Level $gameRate[1]), $gamePingVal, $(if ($wfDispGrade) { $wfDispGrade } else { '--' })) -ValueColor 'Text'
        Write-ArsenikKV -Key '4K/8K Yayin Izleme' -KeyWidth 20 -Value ("{0} (Netflix OCA / CDN: {1} Mbps)" -f (Format-ArsenikBadge -Text $streamRate[0] -Level $streamRate[1]), $streamVal) -ValueColor 'Text'
        Write-ArsenikKV -Key 'Goruntulu Toplanti' -KeyWidth 20 -Value ("{0} (Jitter: +-{1} ms, Yuk Kalitesi: {2})" -f (Format-ArsenikBadge -Text $meetRate[0] -Level $meetRate[1]), $baseJit, $(if ($wfDispGrade) { $wfDispGrade } else { '--' })) -ValueColor 'Text'
        Write-ArsenikKV -Key 'Canli Yayin/Bulut'  -KeyWidth 20 -Value ("{0} (Yukleme: {1} Mbps)" -f (Format-ArsenikBadge -Text $broadRate[0] -Level $broadRate[1]), $ulVal) -ValueColor 'Text'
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
        Write-ArsenikSectionEnd
    }

    # History comparison & append (both Full and Quick runs)
    if ($runAll -or $Quick) {
        try {
            $histDir = Join-Path (Get-KaanProfileRoot) 'data'
            $histFile = Join-Path $histDir 'speed_history.jsonl'
            $prevEntries = [System.Collections.Generic.List[PSCustomObject]]::new()
            if ([System.IO.File]::Exists($histFile)) {
                foreach ($hl in ([System.IO.File]::ReadAllLines($histFile) | Select-Object -Last 10)) {
                    try { $o = $hl | ConvertFrom-Json -ErrorAction SilentlyContinue; if ($o) { $prevEntries.Add($o) } } catch { $null = $_ }
                }
            }
            $currMode = if ($Quick -and -not $runAll) { 'Quick' } else { 'Full' }
            $sameModeEntries = @($prevEntries | Where-Object { $_.Mode -eq $currMode })
            $prevEntry = if ($sameModeEntries.Count -gt 0) { $sameModeEntries[$sameModeEntries.Count - 1] } elseif ($prevEntries.Count -gt 0) { $prevEntries[$prevEntries.Count - 1] } else { $null }
            $currDl   = if ($ooklaResult -and $ooklaResult.DownloadMbps) { [double]$ooklaResult.DownloadMbps } elseif ($cfResult -and $cfResult.DownloadMbps) { [double]$cfResult.DownloadMbps } elseif ($libreResult -and $libreResult.DownloadMbps) { [double]$libreResult.DownloadMbps } else { $null }
            $currUl   = if ($ooklaResult -and $ooklaResult.UploadMbps) { [double]$ooklaResult.UploadMbps } elseif ($cfResult -and $cfResult.UploadMbps) { [double]$cfResult.UploadMbps } elseif ($libreResult -and $libreResult.UploadMbps) { [double]$libreResult.UploadMbps } else { $null }
            $cf1111 = if ($pingResult -and $pingResult.Targets) { ($pingResult.Targets | Where-Object { $_.Address -eq '1.1.1.1' -and $_.Replies -gt 0 } | Select-Object -First 1) } else { $null }
            $currPing = if ($ooklaResult -and $null -ne $ooklaResult.PingMs) { [double]$ooklaResult.PingMs } elseif ($cfResult -and $null -ne $cfResult.PingMs) { [double]$cfResult.PingMs } elseif ($libreResult -and $null -ne $libreResult.PingMs) { [double]$libreResult.PingMs } elseif ($cf1111) { [double]$cf1111.AvgMs } else { $null }

            if ($prevEntry -and $null -ne $currDl -and $null -ne $prevEntry.DownloadMbps) {
                $dDl = [math]::Round($currDl - [double]$prevEntry.DownloadMbps, 1)
                $dSign = if ($dDl -ge 0) { '+' } else { '' }
                $pDiff = if ($null -ne $currPing -and $null -ne $prevEntry.PingMs) {
                    $dp = [math]::Round($currPing - [double]$prevEntry.PingMs, 1)
                    $pSign = if ($dp -ge 0) { '+' } else { '' }
                    (" | Ping: {0}{1} ms" -f $pSign, $dp)
                } else { '' }
                $histDls = @($prevEntries | Where-Object { $null -ne $_.DownloadMbps } | ForEach-Object { [double]$_.DownloadMbps })
                if ($null -ne $currDl) { $histDls += $currDl }
                $spark = if ($histDls.Count -gt 1) { '  Trend: ' + (Format-ArsenikSparkline -Values $histDls) } else { '' }
                Write-ArsenikKV -Key 'Onceki Olcum' -KeyWidth 20 -Value ("Indirme {0}{1} Mbps{2}{3}" -f $dSign, $dDl, $pDiff, $spark) -ValueColor 'Muted'
            }

            if ($null -ne $currDl -or $null -ne $currPing) {
                if (-not [System.IO.Directory]::Exists($histDir)) { $null = New-Item -Path $histDir -ItemType Directory -Force }
                $rawGrade = if ($waveformResult -and $waveformResult.OfficialGrade -and $waveformResult.OfficialGrade -ne 'Olculemedi') { $waveformResult.OfficialGrade } elseif ($ooklaResult -and $ooklaResult.OfficialWaveformGrade) { $ooklaResult.OfficialWaveformGrade } elseif ($waveformResult -and $waveformResult.Grade -and $waveformResult.Grade -ne 'Olculemedi') { $waveformResult.Grade } elseif ($ooklaResult -and $ooklaResult.Grade -and $ooklaResult.Grade -ne 'Olculemedi') { $ooklaResult.Grade } else { $null }
                $rec = [pscustomobject]@{
                    Timestamp    = (Get-Date).ToString('o')
                    Mode         = if ($Quick) { 'Quick' } else { 'Full' }
                    DownloadMbps = $currDl
                    UploadMbps   = $currUl
                    FastMbps     = if ($fastResult -and $fastResult.DownloadMbps) { [double]$fastResult.DownloadMbps } else { $null }
                    PingMs       = $currPing
                    JitterMs     = if ($cfResult -and $null -ne $cfResult.JitterMs) { [double]$cfResult.JitterMs } elseif ($ooklaResult) { [double]$ooklaResult.JitterMs } else { $null }
                    DeltaDownMs  = if ($waveformResult) { $waveformResult.DeltaDown } else { $null }
                    DeltaUpMs    = if ($waveformResult) { $waveformResult.DeltaUp } else { $null }
                    Grade        = $rawGrade
                    Confidence   = if ($Quick -and -not $runAll) { 'QUICK' } else { $confLabel }
                    ISP          = if ($netCtx) { $netCtx.ISP } else { $null }
                } | ConvertTo-Json -Compress
                [System.IO.File]::AppendAllText($histFile, ($rec + [Environment]::NewLine), [System.Text.UTF8Encoding]::new($false))
            }
        } catch { $null = $_ }
        if ($runAll) { Write-ArsenikSectionEnd; Write-Host '' }
    }

    $outObj = [pscustomobject]@{
        NetworkContext = $netCtx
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
            $expDir = Split-Path -Parent $ExportPath
            if ($expDir -and -not [System.IO.Directory]::Exists($expDir)) { $null = New-Item -Path $expDir -ItemType Directory -Force }
            [System.IO.File]::WriteAllText($ExportPath, ($outObj | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
            Write-Host "  [OK] Capraz test raporu disa aktarildi: $ExportPath" -ForegroundColor Green
        } catch {
            Write-Warning "Rapor disa aktarilamadi ($ExportPath): $($_.Exception.Message)"
        }
    }
    if ($Json) {
        return $outObj
    }
}

function global:fast        { hiz-capraz -FastOnly @args }

# ==============================================================================
#  WAVEFORM BUFFERBLOAT TEST MOTORU (CLI & Web)
#  Referans: https://www.waveform.com/tools/bufferbloat
# ==============================================================================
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
        [ValidateRange(1, 30)]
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
    Write-KaanProfileBufferbloatReport -Result $result -Detailed
    Write-Host ''

    if ($Json) {
        return [pscustomobject]@{
            Grade                = $result.Grade
            GradeExplanation     = $result.GradeText
            UnloadedPingMs       = $result.UnloadedPingMs
            JitterMs             = $result.JitterMs
            DownloadMbps         = $result.DownloadMbps
            DownloadLoadedPingMs = $result.LoadedDownloadPingMs
            DownloadDeltaMs      = $speed.DownloadDeltaMs
            UploadMbps           = $result.UploadMbps
            UploadLoadedPingMs   = $result.LoadedUploadPingMs
            UploadDeltaMs        = $speed.UploadDeltaMs
            WebUrl               = "https://www.waveform.com/tools/bufferbloat"
            Timestamp            = (Get-Date).ToString("o")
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


# ==============================================================================
#  SPEEDTEST: Resmi Ookla Speedtest CLI Dogrudan Calistirici
# ==============================================================================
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
        [int]$TimeoutSeconds = 90
    )

    $speedtestExe = Find-KaanProfileOoklaSpeedtestExe

    $executed = $false
    if ($speedtestExe) {
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = $speedtestExe
        $psi.Arguments = if ($CliArgs -and $CliArgs.Count -gt 0) { $CliArgs -join ' ' } else { '--accept-license --accept-gdpr' }
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $false
        $psi.RedirectStandardError = $false
        $psi.CreateNoWindow = $false

        $proc = $null
        try {
            $proc = [System.Diagnostics.Process]::Start($psi)
            if ($proc) {
                $completed = $proc.WaitForExit($TimeoutSeconds * 1000)
                if (-not $completed) {
                    Write-Host "  [!] Speedtest $TimeoutSeconds saniye icinde yanit vermedi (zaman asimi), sonlandiriliyor..." -ForegroundColor Yellow
                    try { $proc.Kill() } catch { $null = $_ }
                } else {
                    $executed = ($proc.ExitCode -eq 0)
                }
            }
        } catch {
            Write-Host "  [!] Ookla Speedtest CLI calistirma hatasi: $($_.Exception.Message)" -ForegroundColor Yellow
        } finally {
            if ($proc) { $proc.Dispose() }
        }
    }

    if (-not $executed) {
        Write-Host "  [*] Ookla CLI bulunamadi veya tamamlanamadi; 5 motorlu capraz ag ve hiz testine (hiz-capraz) devrediliyor..." -ForegroundColor Cyan
        hiz-capraz
    }
}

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

function global:pingzero {
    <#
    .SYNOPSIS
        Riot Games, Valve CS2, Blizzard, Cloudflare ve Google sunucularina paralel gecikme ve jitter olcer.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [ValidateRange(1, 100)]
        [int]$Count = 10
    )
    Write-ArsenikBanner -Title 'PINGZERO | Rekabetci Oyun & DNS Gecikme Testi' -Accent 'Amber'
    $res = Invoke-ArsenikPingZeroEngine -Count $Count
    if ($res.Status -eq 'Success') {
        $p95Note = if ($null -ne $res.BestP95Ms) { (", P95 {0} ms" -f $res.BestP95Ms) } else { '' }
        Write-ArsenikKV -Key 'En Iyi Sunucu' -Value ("{0} - ort. {1} ms{2}, jitter +-{3} ms" -f $res.BestHub, $res.BestAvgMs, $p95Note, $res.JitterMs) -ValueColor 'Green'
        Write-ArsenikKV -Key 'E-Spor Durumu' -Value $res.GamingGrade -ValueColor 'Cyan'
    } else {
        Write-Host "  Uzak hedeflerin hicbiri ICMP yanitlamadi." -ForegroundColor Yellow
    }
    Write-Host ''
}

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

# YouTube Indirici (Indirilenler / Downloads klasorune kaydeder)
function global:ytd {
    <#
    .SYNOPSIS
        YouTube ve desteklenen sitelerden en yuksek kalitede MP4 video indirir.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string]$Url
    )
    if ([string]::IsNullOrWhiteSpace($Url) -and [Environment]::UserInteractive) {
        $Url = Read-Host "  [YTD] Indirilecek video linki / URL"
    }
    if ([string]::IsNullOrWhiteSpace($Url)) {
        Write-Host "  [!] Gecerli bir video baglantisi girilmedi." -ForegroundColor Yellow
        return
    }
    $cleanUrl = $Url.Trim().Trim('"', "'")
    $ytdlp = Get-Command yt-dlp.exe, yt-dlp -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $ytdlp) {
        Write-Host "  [!] yt-dlp bulunamadi. Yuklemek icin: winget install yt-dlp" -ForegroundColor Red
        return
    }
    $dlDir = Join-Path $HOME "Downloads"
    if (-not (Test-Path $dlDir)) { New-Item -ItemType Directory -Path $dlDir -Force | Out-Null }
    Write-Host "  [YTD] Video indiriliyor: $cleanUrl" -ForegroundColor Cyan
    & $ytdlp.Source --no-playlist -P $dlDir -f "bestvideo+bestaudio/best" --merge-output-format mp4 $cleanUrl
}

function global:ytmp3 {
    <#
    .SYNOPSIS
        YouTube ve desteklenen sitelerden en yuksek kalitede MP3 ses cikarir.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string]$Url
    )
    if ([string]::IsNullOrWhiteSpace($Url) -and [Environment]::UserInteractive) {
        $Url = Read-Host "  [YTMP3] Indirilecek ses/muzik linki / URL"
    }
    if ([string]::IsNullOrWhiteSpace($Url)) {
        Write-Host "  [!] Gecerli bir video/muzik baglantisi girilmedi." -ForegroundColor Yellow
        return
    }
    $cleanUrl = $Url.Trim().Trim('"', "'")
    $ytdlp = Get-Command yt-dlp.exe, yt-dlp -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $ytdlp) {
        Write-Host "  [!] yt-dlp bulunamadi. Yuklemek icin: winget install yt-dlp" -ForegroundColor Red
        return
    }
    $dlDir = Join-Path $HOME "Downloads"
    if (-not (Test-Path $dlDir)) { New-Item -ItemType Directory -Path $dlDir -Force | Out-Null }
    Write-Host "  [YTMP3] Ses (MP3) cikariliyor: $cleanUrl" -ForegroundColor Cyan
    & $ytdlp.Source --no-playlist -P $dlDir -x --audio-format mp3 --audio-quality 0 $cleanUrl
}

Set-Alias -Name '-hiz-capraz' -Value 'hiz-capraz' -Scope Global -ErrorAction SilentlyContinue
Set-Alias -Name 'hizcapraz'   -Value 'hiz-capraz' -Scope Global -ErrorAction SilentlyContinue

# ==============================================================================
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