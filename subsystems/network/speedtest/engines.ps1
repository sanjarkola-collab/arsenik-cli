# ==============================================================================
#  ARSENIK CLI - NETWORK / SPEEDTEST ENGINES
# ==============================================================================
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name kept for backward compatibility.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseOutputTypeCorrectly', '', Justification = 'Function returns composite, nullable, or -Json switch-dependent output.')]
param()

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
        param([switch]$UseHttp2, [int]$TimeoutSec = 60)
        $c = New-ArsenikHttpClient -TimeoutSec $TimeoutSec -PreferHttp2:$UseHttp2
        $c.DefaultRequestHeaders.Add('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) KaanProfile')
        $c
    }
    $headersRead = [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead
    $serverMs = {
        param($Response)
        $values = $null
        if ($Response.Headers.TryGetValues('Server-Timing', [ref]$values)) {
            $joined = ($values -join ', ')
            $reqDur = [regex]::Match($joined, 'cfReq(?:uest)?Dur(?:ation)?;[^,]*?dur=([0-9.]+)', ([System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant))
            if ($reqDur.Success) {
                $v = [double]$reqDur.Groups[1].Value
                if ($v -gt 0.01) { return $v }
            }
            $speedSum = 0.0
            foreach ($m in [regex]::Matches($joined, 'cfSpeed[^,;]*;[^,]*?dur=([0-9.]+)', ([System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant))) {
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

    $client = $null
    $latencyClient = $null
    $probeClient = $null
    try {
        $client = & $newClient -UseHttp2:$false
        $latencyClient = & $newClient -UseHttp2:$false -TimeoutSec 10
        $probeClient = & $newClient -UseHttp2:$true
    } catch {
        if ($client) { $client.Dispose() }
        if ($latencyClient) { $latencyClient.Dispose() }
        if ($probeClient) { $probeClient.Dispose() }
        throw
    }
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
        $consecLatFail = 0
        for ($i = 0; $i -lt 11 -and -not $result.RateLimited; $i++) {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            try {
                $resp = $latencyClient.GetAsync("$base/__down?bytes=0", $headersRead).GetAwaiter().GetResult()
                $elapsed = $sw.Elapsed.TotalMilliseconds
                try {
                    if (-not $resp.IsSuccessStatusCode) {
                        & $refused $resp
                        $consecLatFail++
                    } elseif ($i -eq 0) {
                        $consecLatFail = 0
                        $result.Colo = & $metaHeader $resp 'colo'
                        if (-not $result.Colo -and [string](& $metaHeader $resp 'CF-RAY') -cmatch '-([A-Z]{3})$') { $result.Colo = $Matches[1] }
                    } else {
                        $consecLatFail = 0
                        $latencies.Add([math]::Max(0.0, $elapsed - (& $serverMs $resp)))
                    }
                } finally { $resp.Dispose() }
            } catch {
                $consecLatFail++
                Write-KaanProfileTrace -Scope "Speed" -Message "Gecikme istegi: $($_.Exception.Message)"
            }
            if ($consecLatFail -ge 3) { break }
        }
        # 429 Fallback: yalniz speed.cloudflare.com HTTP 429 sinirlamasinda 1.1.1.1/cdn-cgi/trace dene (offline/blackhole'de degil)
        if ($result.RateLimited -and $base -eq 'https://speed.cloudflare.com') {
            & $say 'Cloudflare 429 tespit edildi; 1.1.1.1 Edge trace ile gecikme olculuyor...'
            $latencies.Clear()
            $consecTraceFail = 0
            for ($i = 0; $i -lt 11; $i++) {
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                try {
                    $resp = $latencyClient.GetAsync('https://1.1.1.1/cdn-cgi/trace', $headersRead).GetAwaiter().GetResult()
                    $elapsed = $sw.Elapsed.TotalMilliseconds
                    try {
                        if ($resp.IsSuccessStatusCode) {
                            $consecTraceFail = 0
                            if ($i -eq 0) {
                                $traceText = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                                if ($traceText -cmatch 'colo=([A-Z]{3})') { $result.Colo = $Matches[1] }
                            } else {
                                $latencies.Add($elapsed)
                            }
                        } else { $consecTraceFail++ }
                    } finally { $resp.Dispose() }
                } catch { $consecTraceFail++ }
                if ($consecTraceFail -ge 3) { break }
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
                        if (-not [string]::IsNullOrEmpty([ArsenikFastBenchV2]::LastWaitDiagnostic)) {
                            Write-KaanProfileTrace -Scope 'FastBench' -Message ("Cloudflare: " + [ArsenikFastBenchV2]::LastWaitDiagnostic)
                        }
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
                            $probe = [pscustomobject]@{ Start = $now; Task = $probeClient.GetAsync("$base/__down?bytes=0", $headersRead, $cts.Token) }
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
                                $role.Response = $null
                                if ($ok) {
                                    & $startStream $role
                                } else {
                                    $rejected++
                                    & $retire $role $null
                                }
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
        $latencyClient.Dispose()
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
            $psi = [System.Diagnostics.ProcessStartInfo]::new()
            $psi.FileName = $speedtestExe
            $psi.Arguments = '--accept-license --accept-gdpr -f json -p no'
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
            $psi.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
            $psi.CreateNoWindow = $true
            $rawOutput = @()
            $proc = [System.Diagnostics.Process]::Start($psi)
            if ($proc) {
                try {
                    $outTask = $proc.StandardOutput.ReadToEndAsync()
                    $errTask = $proc.StandardError.ReadToEndAsync()
                    if (-not $proc.WaitForExit(90000)) {
                        try {
                            $tkExe = Join-Path $env:SystemRoot 'System32\taskkill.exe'
                            & $tkExe /T /F /PID $proc.Id 2>$null | Out-Null
                        } catch { $null = $_ }
                        try { if (-not $proc.HasExited) { $proc.Kill() } } catch { $null = $_ }
                        $null = try { if ($outTask.Wait(400)) { $outTask.Result } else { '' } } catch { '' }
                        $null = try { if ($errTask.Wait(400)) { $errTask.Result } else { '' } } catch { '' }
                        Write-Host "  [!] Ookla Speedtest CLI zaman asimina ugradi (90 sn)." -ForegroundColor Yellow
                    } else {
                        $outText = try { $outTask.GetAwaiter().GetResult() } catch { '' }
                        $null = try { $errTask.GetAwaiter().GetResult() } catch { '' }
                        $rawOutput = @($outText -split "`r?`n")
                    }
                } finally {
                    $proc.Dispose()
                }
            }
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
                $dlLatProp = if ($parsed.download.PSObject.Properties['latency']) { $parsed.download.latency } else { $null }
                $hasUploadObj = ($null -ne $parsed.PSObject.Properties['upload'] -and $null -ne $parsed.upload)
                $ulLatProp = if ($hasUploadObj -and $parsed.upload.PSObject.Properties['latency']) { $parsed.upload.latency } else { $null }
                $ooklaLoadedDown = if ($null -ne $dlLatProp -and $dlLatProp.PSObject.Properties['iqm'] -and $null -ne $dlLatProp.iqm) { [math]::Round([double]$dlLatProp.iqm, 1) } else { $null }
                $ooklaLoadedUp   = if ($null -ne $ulLatProp -and $ulLatProp.PSObject.Properties['iqm'] -and $null -ne $ulLatProp.iqm) { [math]::Round([double]$ulLatProp.iqm, 1) } else { $null }
                $hasPingObj      = ($null -ne $parsed.PSObject.Properties['ping'] -and $null -ne $parsed.ping)
                $ooklaPing       = if ($hasPingObj -and $parsed.ping.PSObject.Properties['latency'] -and $null -ne $parsed.ping.latency) { [math]::Round([double]$parsed.ping.latency, 1) } else { $null }
                $ooklaJitter     = if ($hasPingObj -and $parsed.ping.PSObject.Properties['jitter'] -and $null -ne $parsed.ping.jitter) { [math]::Round([double]$parsed.ping.jitter, 1) } else { $null }
                $ooklaDeltaDown  = if ($null -ne $ooklaLoadedDown -and $null -ne $ooklaPing) { [math]::Max(0.0, [math]::Round($ooklaLoadedDown - $ooklaPing, 1)) } else { $null }
                $ooklaDeltaUp    = if ($null -ne $ooklaLoadedUp -and $null -ne $ooklaPing) { [math]::Max(0.0, [math]::Round($ooklaLoadedUp - $ooklaPing, 1)) } else { $null }
                $ooklaGrade      = if ($null -ne $ooklaDeltaDown -or $null -ne $ooklaDeltaUp) { Get-KaanProfileBufferbloatGrade -DeltaDownMs $ooklaDeltaDown -DeltaUpMs $ooklaDeltaUp } else { $null }
                $ooklaWfGrade    = if ($null -ne $ooklaDeltaDown -or $null -ne $ooklaDeltaUp) { Get-ArsenikWaveformOfficialGrade -DeltaDownMs $ooklaDeltaDown -DeltaUpMs $ooklaDeltaUp } else { $null }
                $srvObj          = if ($parsed.PSObject.Properties['server']) { $parsed.server } else { $null }
                $srvName         = if ($srvObj -and $srvObj.PSObject.Properties['name']) { [string]$srvObj.name } else { '' }
                $srvLoc          = if ($srvObj -and $srvObj.PSObject.Properties['location']) { [string]$srvObj.location } else { '' }
                $srvCountry      = if ($srvObj -and $srvObj.PSObject.Properties['country']) { [string]$srvObj.country } else { '' }
                $srvHost         = if ($srvObj -and $srvObj.PSObject.Properties['host']) { [string]$srvObj.host } else { '' }
                $srvId           = if ($srvObj -and $srvObj.PSObject.Properties['id']) { [string]$srvObj.id } else { '' }
                $locParts        = @($srvLoc, $srvCountry | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                $locJoined       = $locParts -join ', '
                $srvDisplay      = "{0} - {1}" -f $srvName, $(if ($locJoined) { $locJoined } else { $srvLoc })
                if ($srvId) { $srvDisplay += " [ID:$srvId]" }
                if ($srvHost) { $srvDisplay += " ($srvHost)" }
                $extIpVal        = if ($parsed.PSObject.Properties['interface'] -and $parsed.interface -and $parsed.interface.PSObject.Properties['externalIp'] -and $parsed.interface.externalIp) { [string]$parsed.interface.externalIp } else { $null }
                $ispVal          = if ($parsed.PSObject.Properties['isp']) { $parsed.isp } else { $null }
                $ulMbpsVal       = if ($hasUploadObj -and $parsed.upload.PSObject.Properties['bandwidth'] -and $null -ne $parsed.upload.bandwidth) { [math]::Round(([double]$parsed.upload.bandwidth * 8) / 1000000, 2) } else { $null }
                $resUrlVal       = if ($parsed.PSObject.Properties['result'] -and $parsed.result -and $parsed.result.PSObject.Properties['url'] -and $parsed.result.url) { $parsed.result.url } else { $null }

                $ooklaResult = [pscustomobject]@{
                    Status                = 'Success'
                    Engine                = 'Ookla Speedtest CLI'
                    Server                = $srvDisplay
                    ServerName            = $srvName
                    ServerLocation        = $locJoined
                    ServerCountry         = $srvCountry
                    ServerHost            = $srvHost
                    ServerId              = $srvId
                    ExternalIp            = $extIpVal
                    ISP                   = $ispVal
                    PingMs                = $ooklaPing
                    JitterMs              = $ooklaJitter
                    PacketLoss            = if ($null -ne $parsed.PSObject.Properties['packetLoss'] -and $null -ne $parsed.packetLoss) { [math]::Round([double]$parsed.packetLoss, 2) } else { 0.0 }
                    DownloadMbps          = [math]::Round(([double]$parsed.download.bandwidth * 8) / 1000000, 2)
                    UploadMbps            = $ulMbpsVal
                    LoadedDownloadPingMs  = $ooklaLoadedDown
                    LoadedUploadPingMs    = $ooklaLoadedUp
                    DeltaDown             = $ooklaDeltaDown
                    DeltaUp               = $ooklaDeltaUp
                    Grade                 = $ooklaGrade
                    OfficialWaveformGrade = $ooklaWfGrade
                    ResultUrl             = $resUrlVal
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

                $avgP = if ($pings.Count -gt 0) { [math]::Round(($pings | Measure-Object -Average).Average, 1) } else { $null }
                $jitt = $null
                if ($pings.Count -gt 1) {
                    $diffs = for ($idx = 1; $idx -lt $pings.Count; $idx++) { [math]::Abs($pings[$idx] - $pings[$idx - 1]) }
                    $jitt = [math]::Round(($diffs | Measure-Object -Average).Average, 1)
                }

                $dlBytes = 0
                $dlEngine = 'Ookla sunucusu (ping) + Cloudflare (indirme)'
                $dlSw = [System.Diagnostics.Stopwatch]::StartNew()
                try {
                    $dlData = $HttpClient.GetByteArrayAsync('https://speed.cloudflare.com/__down?bytes=25000000').GetAwaiter().GetResult()
                    $dlSw.Stop()
                    $dlBytes = $dlData.Length
                } catch { $dlSw.Stop() }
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
                try {
                    $tkExe = Join-Path $env:SystemRoot 'System32\taskkill.exe'
                    & $tkExe /T /F /PID $proc.Id 2>$null | Out-Null
                } catch { $null = $_ }
                try { if (-not $proc.HasExited) { $proc.Kill() } } catch { $null = $_ }
                $null = try { if ($outTask.Wait(400)) { $outTask.Result } else { '' } } catch { '' }
                $null = try { if ($errTask.Wait(400)) { $errTask.Result } else { '' } } catch { '' }
                return $null
            }
            $outText = try { $outTask.GetAwaiter().GetResult() } catch { '' }
            $null = try { $errTask.GetAwaiter().GetResult() } catch { '' }
            if ($proc.ExitCode -ne 0) { return $null }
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
        $dl = if ($item.PSObject.Properties['download'] -and $null -ne $item.download) { [math]::Round([double]$item.download, 2) } else { $null }
        $ul = if ($item.PSObject.Properties['upload'] -and $null -ne $item.upload) { [math]::Round([double]$item.upload, 2) } else { $null }
        $ping = if ($item.PSObject.Properties['ping'] -and $null -ne $item.ping) { [math]::Round([double]$item.ping, 1) } else { $null }
        $jitter = if ($item.PSObject.Properties['jitter'] -and $null -ne $item.jitter) { [math]::Round([double]$item.jitter, 1) } else { $null }
        $lsSrv = if ($item.PSObject.Properties['server']) { $item.server } else { $null }
        $srvName = if ($lsSrv -and $lsSrv.PSObject.Properties['name'] -and $lsSrv.name) { [string]$lsSrv.name } else { 'LibreSpeed Sunucusu' }
        $srvSponsor = if ($lsSrv -and $lsSrv.PSObject.Properties['sponsor'] -and $lsSrv.sponsor) { " ($($lsSrv.sponsor))" } else { '' }
        $lsCli = if ($item.PSObject.Properties['client']) { $item.client } else { $null }
        $isp = if ($lsCli -and $lsCli.PSObject.Properties['org'] -and $lsCli.org) { [string]$lsCli.org } elseif ($lsCli -and $lsCli.PSObject.Properties['isp'] -and $lsCli.isp) { [string]$lsCli.isp } else { '--' }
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
        if (-not $Json) {
            Write-Host "  [!] librespeed-cli bulunamadi veya yanit vermedi (winget install LibreSpeed.librespeed-cli)." -ForegroundColor Yellow
        }
        return $null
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
    foreach ($fbToken in @('YXNkZmFzZGxmbnNkYWZoYXNkZmhrYWxm')) {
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
                    if ($fastObj.PSObject.Properties['client'] -and $fastObj.client -and $fastObj.client.PSObject.Properties['isp'] -and $fastObj.client.isp) {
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
                $locCity = if ($primary.location.PSObject.Properties['city']) { $primary.location.city } else { $null }
                $locCountry = if ($primary.location.PSObject.Properties['country']) { $primary.location.country } else { $null }
                $locArr = @($locCity, $locCountry | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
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
                            if (-not [string]::IsNullOrEmpty([ArsenikFastBenchV2]::LastWaitDiagnostic)) {
                                Write-KaanProfileTrace -Scope 'FastBench' -Message ("FastCom: " + [ArsenikFastBenchV2]::LastWaitDiagnostic)
                            }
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

    $latency = @(Measure-KaanProfileLatency -Target $latencyTargets.ToArray() -Count $Count -TimeoutMs 1000 -IntervalMs 100 | Where-Object { $null -ne $_ })
    if ($latency.Count -eq 0) {
        if (-not $Quiet) {
            Write-Host '  [!] Hicbir hedefe ulasilamadi (ag cevrimdisi veya ICMP/TCP engelli).' -ForegroundColor Yellow
        }
        return [pscustomobject]@{
            Status          = 'Failed'
            Engine          = 'PingZero Parallel Latency Engine'
            BestPingMs      = $null
            BestAvgMs       = $null
            BestP95Ms       = $null
            BestHub         = ''
            AvgPingMs       = $null
            JitterMs        = $null
            GatewayAvgMs    = $null
            GatewayJitterMs = $null
            GamingGrade     = 'Yuksek (Takilma Riski)'
            Targets         = @()
        }
    }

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
                    if (-not ('ArsenikTaskFaultObserver' -as [type])) {
                        Add-Type -TypeDefinition 'using System.Threading.Tasks; public static class ArsenikTaskFaultObserver { public static void Observe(Task task) { if (task != null) { task.ContinueWith(delegate(Task t) { var ignored = t.Exception; if (ignored != null) { } }, TaskContinuationOptions.OnlyOnFaulted); } } }' -ErrorAction SilentlyContinue
                    }
                    if ('ArsenikTaskFaultObserver' -as [type]) { [ArsenikTaskFaultObserver]::Observe($cTask) }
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
        $pzGlyphs = (Get-Variable -Name 'ArsenikGlyphs' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
        $pzRule = if ($pzGlyphs -and $pzGlyphs.H) { [string]$pzGlyphs.H } else { '-' }
        Write-Host ("  {0,-24} {1,-16} {2,7} {3,7} {4,7} {5,7} {6,8} {7,6}" -f 'HEDEF', 'ADRES', 'MIN', 'ORT', 'P95', 'MAKS', 'JITTER', 'KAYIP') -ForegroundColor Gray
        Write-Host ("  {0}" -f ($pzRule * 86)) -ForegroundColor DarkGray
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
    $lowestPing = if ($best) { $best.MinMs } else { $null }
    $avgGamePing = if ($remote.Count) { [math]::Round(($remote | Measure-Object -Property AvgMs -Average).Average, 1) } else { $null }
    $gameJitter = if ($best -and $null -ne $best.JitterMs) { $best.JitterMs } else { $null }
    $bestP95 = if ($best -and $best.PSObject.Properties['P95Ms']) { $best.P95Ms } else { $null }

    $gamingGrade = if (-not $best) { 'Olculemedi' }
                   elseif ($best.AvgMs -lt 25 -and ($null -eq $gameJitter -or $gameJitter -le 5.0) -and ($null -eq $bestP95 -or [double]$bestP95 -lt 35.0)) { 'Kusursuz (E-Spor / Turnuva Duzeyi)' }
                   elseif ($best.AvgMs -lt 25) { 'Cok Iyi (Hafif Dalgalanma)' }
                   elseif ($best.AvgMs -lt 50) { 'Cok Iyi (Akici Rekabetci Oyun)' }
                   elseif ($best.AvgMs -lt 85) { 'Orta (Kabul Edilebilir Gecikme)' }
                   else { 'Yuksek (Takilma Riski)' }

    return [pscustomobject]@{
        Status          = if ($best) { 'Success' } else { 'Failed' }
        Engine          = 'PingZero Parallel Latency Engine'
        BestPingMs      = $lowestPing
        BestAvgMs       = if ($best) { $best.AvgMs } else { $null }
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

