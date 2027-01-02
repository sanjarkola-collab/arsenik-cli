# ==============================================================================
#  ARSENIK CLI - NETWORK / SPEEDTEST HISTORY & REPORTING
# ==============================================================================
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name kept for backward compatibility.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseOutputTypeCorrectly', '', Justification = 'Function returns composite, nullable, or -Json switch-dependent output.')]
param()

function global:Get-ArsenikSpeedHistoryPath {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [switch]$ForRead
    )

    if (-not [string]::IsNullOrWhiteSpace($env:ARSENIK_SPEED_HISTORY_PATH)) {
        return $env:ARSENIK_SPEED_HISTORY_PATH.Trim()
    }

    $localAppData = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($localAppData)) {
        try { $localAppData = [System.Environment]::GetFolderPath('LocalApplicationData') } catch { $null = $_ }
    }
    if ([string]::IsNullOrWhiteSpace($localAppData)) {
        $localAppData = [System.IO.Path]::GetTempPath()
    }
    $primaryFile = Join-Path (Join-Path (Join-Path $localAppData 'KaanUtil') 'data') 'speed_history.jsonl'

    if ($ForRead -and -not [System.IO.File]::Exists($primaryFile)) {
        try {
            $legacyRoot = Get-KaanProfileRoot
            if (-not [string]::IsNullOrWhiteSpace($legacyRoot)) {
                $legacyFile = Join-Path (Join-Path $legacyRoot 'data') 'speed_history.jsonl'
                if ([System.IO.File]::Exists($legacyFile)) {
                    return $legacyFile
                }
            }
        } catch { $null = $_ }
    }

    return $primaryFile
}

function global:Format-ArsenikHistoryTimestamp {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]
        [object]$Timestamp
    )
    if ($null -eq $Timestamp) { return '--' }
    if ($Timestamp -is [DateTime]) {
        $dtVal = if ($Timestamp.Kind -eq [DateTimeKind]::Utc) { $Timestamp.ToLocalTime() } else { $Timestamp }
        return $dtVal.ToString('yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    if ($Timestamp -is [DateTimeOffset]) {
        return $Timestamp.ToLocalTime().ToString('yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    $rawTs = [string]$Timestamp
    if ([string]::IsNullOrWhiteSpace($rawTs)) { return '--' }
    $dto = [DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse($rawTs, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$dto)) {
        return $dto.ToLocalTime().ToString('yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    $dt = [DateTime]::MinValue
    if ([DateTime]::TryParse($rawTs, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$dt)) {
        $dtVal = if ($dt.Kind -eq [DateTimeKind]::Utc) { $dt.ToLocalTime() } else { $dt }
        return $dtVal.ToString('yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    return $rawTs
}

function global:Show-ArsenikSpeedHistory {
    [CmdletBinding()]
    param(
        [ValidateRange(1, 500)]
        [int]$Last = 10,
        [string]$HistoryPath,
        [string]$CsvExportPath,
        [string]$ProfileFilter = '',
        [switch]$Json
    )

    $histFile = if (-not [string]::IsNullOrWhiteSpace($HistoryPath)) {
        $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($HistoryPath.Trim())
    } else {
        Get-ArsenikSpeedHistoryPath -ForRead
    }
    $gradeOrder = @('A+', 'A', 'B', 'C', 'D', 'F')
    $gradeCounts = [ordered]@{}
    foreach ($gk in $gradeOrder) { $gradeCounts[$gk] = 0 }
    if (-not [System.IO.File]::Exists($histFile)) {
        if ($Json) {
            return ([ordered]@{
                Count             = 0
                HistoryPath       = $histFile
                ProfileFilter     = if ($ProfileFilter -and $ProfileFilter -ne 'Default') { $ProfileFilter } else { $null }
                Download          = $null
                Upload            = $null
                Ping              = $null
                TrendDelta        = $null
                GradeDistribution = $gradeCounts
                Records           = @()
            } | ConvertTo-Json -Depth 5)
        }
        Write-Host ("  {0} Henuz kayitli hiz testi gecmisi bulunamadi ({1})." -f (Format-ArsenikBadge -Text 'BOS' -Level 'Info'), $histFile)
        return
    }

    $lines = [System.IO.File]::ReadAllLines($histFile) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    $allParsed = [System.Collections.Generic.List[PSCustomObject]]::new()
    $useProfFilter = (-not [string]::IsNullOrWhiteSpace($ProfileFilter) -and $ProfileFilter -ne 'Default')
    foreach ($ln in $lines) {
        try {
            $obj = $ln | ConvertFrom-Json -ErrorAction Stop
            if ($obj) {
                if ($useProfFilter) {
                    $mProp = $obj.PSObject.Properties['Mode']
                    $mVal = if ($null -ne $mProp) { [string]$mProp.Value } else { '' }
                    if (-not $mVal.Equals($ProfileFilter, [StringComparison]::OrdinalIgnoreCase)) { continue }
                }
                $allParsed.Add($obj)
            }
        } catch { $null = $_ }
    }
    $records = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($recItem in ($allParsed | Select-Object -Last $Last)) {
        $records.Add($recItem)
    }

    if ($records.Count -eq 0) {
        if ($Json) {
            return ([ordered]@{
                Count             = 0
                HistoryPath       = $histFile
                ProfileFilter     = if ($useProfFilter) { $ProfileFilter } else { $null }
                Download          = $null
                Upload            = $null
                Ping              = $null
                TrendDelta        = $null
                GradeDistribution = $gradeCounts
                Records           = @()
            } | ConvertTo-Json -Depth 5)
        }
        Write-Host ("  {0} Hiz gecmisi bos." -f (Format-ArsenikBadge -Text 'BOS' -Level 'Info'))
        return
    }

    $getProp = {
        param($Obj, [string]$Name)
        if ($null -eq $Obj) { return $null }
        $p = $Obj.PSObject.Properties[$Name]
        if ($null -ne $p) { return $p.Value }
        return $null
    }

    $tryParseDouble = {
        param([object]$Val)
        if ($null -eq $Val) { return $null }
        [double]$outNum = 0.0
        if ([double]::TryParse([string]$Val, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$outNum) -and -not [double]::IsNaN($outNum) -and -not [double]::IsInfinity($outNum)) {
            return $outNum
        }
        return $null
    }

    if (-not [string]::IsNullOrWhiteSpace($CsvExportPath)) {
        $CsvExportPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($CsvExportPath.Trim())
        try {
            $csvDir = Split-Path -Parent $CsvExportPath
            if ($csvDir -and -not [System.IO.Directory]::Exists($csvDir)) { $null = New-Item -Path $csvDir -ItemType Directory -Force }
            $csvCols = [System.Collections.Generic.List[string]]::new()
            $csvColSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($baseCol in @('Timestamp', 'Mode', 'DownloadMbps', 'UploadMbps', 'FastMbps', 'PingMs', 'JitterMs', 'DeltaDownMs', 'DeltaUpMs', 'Grade', 'Confidence', 'ISP')) {
                if ($csvColSet.Add($baseCol)) { $csvCols.Add($baseCol) }
            }
            foreach ($rec in $records) {
                if ($null -eq $rec) { continue }
                foreach ($prop in $rec.PSObject.Properties) {
                    if ($csvColSet.Add($prop.Name)) { $csvCols.Add($prop.Name) }
                }
            }
            $csvRows = foreach ($rec in $records) {
                $rowMap = [ordered]@{}
                foreach ($colName in $csvCols) {
                    $rowMap[$colName] = & $getProp $rec $colName
                }
                [pscustomobject]$rowMap
            }
            @($csvRows) | Export-Csv -LiteralPath $CsvExportPath -NoTypeInformation -Encoding UTF8 -Force
            if (-not $Json) {
                Write-Host "  [OK] Hiz gecmisi CSV disa aktarildi: $CsvExportPath" -ForegroundColor Green
            }
        } catch {
            if (-not $Json) {
                Write-Warning "CSV disa aktarilamadi ($CsvExportPath): $($_.Exception.Message)"
            }
        }
    }

    $dlVals = [System.Collections.Generic.List[double]]::new()
    $ulVals = [System.Collections.Generic.List[double]]::new()
    $pingVals = [System.Collections.Generic.List[double]]::new()

    if ($Json) {
        foreach ($r in $records) {
            $rDl   = & $tryParseDouble (& $getProp $r 'DownloadMbps')
            $rUl   = & $tryParseDouble (& $getProp $r 'UploadMbps')
            $rPing = & $tryParseDouble (& $getProp $r 'PingMs')
            $rGrd  = & $getProp $r 'Grade'
            if ($null -ne $rDl) { $dlVals.Add($rDl) }
            if ($null -ne $rUl) { $ulVals.Add($rUl) }
            if ($null -ne $rPing) { $pingVals.Add($rPing) }
            $gRaw = if ($rGrd) { [string]$rGrd } else { '' }
            if ($gRaw -and $gRaw -ne '--' -and $gRaw -ne 'Olculemedi') {
                if ($gradeCounts.Contains($gRaw)) { $gradeCounts[$gRaw]++ } else { $gradeCounts[$gRaw] = 1 }
            }
        }
        $dlSummary = if ($dlVals.Count -gt 0) {
            $s = $dlVals | Measure-Object -Minimum -Average -Maximum
            [ordered]@{ Min = [math]::Round($s.Minimum, 2); Avg = [math]::Round($s.Average, 2); Max = [math]::Round($s.Maximum, 2); P90 = [math]::Round((Get-KaanProfilePercentile -Values $dlVals.ToArray() -Percentile 0.90), 2) }
        } else { $null }
        $ulSummary = if ($ulVals.Count -gt 0) {
            $s = $ulVals | Measure-Object -Minimum -Average -Maximum
            [ordered]@{ Min = [math]::Round($s.Minimum, 2); Avg = [math]::Round($s.Average, 2); Max = [math]::Round($s.Maximum, 2); P90 = [math]::Round((Get-KaanProfilePercentile -Values $ulVals.ToArray() -Percentile 0.90), 2) }
        } else { $null }
        $pingSummary = if ($pingVals.Count -gt 0) {
            $s = $pingVals | Measure-Object -Minimum -Average -Maximum
            [ordered]@{ Min = [math]::Round($s.Minimum, 2); Avg = [math]::Round($s.Average, 2); Max = [math]::Round($s.Maximum, 2); P95 = [math]::Round((Get-KaanProfilePercentile -Values $pingVals.ToArray() -Percentile 0.95), 2) }
        } else { $null }
        $trendDelta = $null
        if ($records.Count -ge 2) {
            $lastRec = $records[$records.Count - 1]
            $prevRec = $records[$records.Count - 2]
            $lDl = & $tryParseDouble (& $getProp $lastRec 'DownloadMbps')
            $pDl = & $tryParseDouble (& $getProp $prevRec 'DownloadMbps')
            $lP  = & $tryParseDouble (& $getProp $lastRec 'PingMs')
            $pP  = & $tryParseDouble (& $getProp $prevRec 'PingMs')
            $trendDelta = [ordered]@{
                DownloadDeltaMbps = if ($null -ne $lDl -and $null -ne $pDl) { [math]::Round(($lDl - $pDl), 2) } else { $null }
                PingDeltaMs       = if ($null -ne $lP -and $null -ne $pP) { [math]::Round(($lP - $pP), 2) } else { $null }
            }
        }
        return ([ordered]@{
            Count             = $records.Count
            HistoryPath       = $histFile
            ProfileFilter     = if ($useProfFilter) { $ProfileFilter } else { $null }
            Download          = $dlSummary
            Upload            = $ulSummary
            Ping              = $pingSummary
            TrendDelta        = $trendDelta
            GradeDistribution = $gradeCounts
            Records           = @($records.ToArray())
        } | ConvertTo-Json -Depth 6)
    }

    $t = $global:ArsenikTheme
    Write-ArsenikBanner -Title 'HIZ TESTI GECMISI & TREND ANALIZI' -Subtitle ("Son {0} olcum ({1})" -f $records.Count, $histFile) -Accent 'Cyan'
    Write-Host ("  {0}{1,-19} {2,-7} {3,12} {4,12} {5,9} {6,8}{7}" -f $t.Amber, 'Tarih / Saat', 'Mod', 'Indirme', 'Yukleme', 'Ping', 'Grade', $t.Reset)
    Write-Host ("  {0}{1}{2}" -f $t.Muted, (([string]$global:ArsenikGlyphs.H) * 76), $t.Reset)

    foreach ($r in $records) {
        $rTs   = & $getProp $r 'Timestamp'
        $rMode = & $getProp $r 'Mode'
        $rDl   = & $tryParseDouble (& $getProp $r 'DownloadMbps')
        $rUl   = & $tryParseDouble (& $getProp $r 'UploadMbps')
        $rPing = & $tryParseDouble (& $getProp $r 'PingMs')
        $rGrd  = & $getProp $r 'Grade'
        $tsStr = Format-ArsenikHistoryTimestamp -Timestamp $rTs
        $modeStr = if ($null -ne $rMode -and -not [string]::IsNullOrWhiteSpace([string]$rMode)) { [string]$rMode } else { '--' }
        $dlStr = if ($null -ne $rDl) { "{0,7:N1} Mbps" -f $rDl } else { '         -- ' }
        $ulStr = if ($null -ne $rUl) { "{0,7:N1} Mbps" -f $rUl } else { '         -- ' }
        $pStr  = if ($null -ne $rPing) { "{0,5:N1} ms" -f $rPing } else { '     -- ' }
        $gRaw  = if ($rGrd) { [string]$rGrd } else { '--' }
        $gLvl  = switch ($gRaw) { 'A+' { 'OK' } 'A' { 'OK' } 'B' { 'Info' } 'C' { 'Warn' } 'D' { 'Warn' } 'F' { 'Err' } default { 'Skip' } }
        $gBadge = if ($gRaw -ne '--') { Format-ArsenikBadge -Text $gRaw -Level $gLvl } else { "$($t.Muted)--$($t.Reset)" }
        if ($null -ne $rDl) { $dlVals.Add($rDl) }
        if ($null -ne $rUl) { $ulVals.Add($rUl) }
        if ($null -ne $rPing) { $pingVals.Add($rPing) }
        if ($gRaw -ne '--' -and $gRaw -ne 'Olculemedi') {
            if ($gradeCounts.Contains($gRaw)) { $gradeCounts[$gRaw]++ } else { $gradeCounts[$gRaw] = 1 }
        }
        Write-Host ("  {0}{1,-19}{2} {3,-7} {4}{5,12}{2} {6}{7,12}{2} {8,9} {9}" -f $t.Text, $tsStr, $t.Reset, $modeStr, $t.Cyan, $dlStr, $t.Purple, $ulStr, $pStr, $gBadge)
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

function global:Get-ArsenikSpeedComparison {
    <#
    .SYNOPSIS
        Mevcut hiz testi sonucunu onceki kosu gecmisiyle deterministik olarak karsilastirir (ag cagrisi yapmaz).
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        [object]$Current = $null,
        [AllowNull()]
        [object[]]$PreviousEntries = @(),
        [string]$Mode = 'Full'
    )

    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $getP = {
        param($Obj, [string]$Name)
        if ($null -eq $Obj) { return $null }
        if ($Obj -is [System.Collections.IDictionary]) {
            if ($Obj.Contains($Name)) { return $Obj[$Name] }
            return $null
        }
        $pr = $Obj.PSObject.Properties[$Name]
        if ($null -ne $pr) { return $pr.Value }
        return $null
    }

    $entries = @($PreviousEntries | Where-Object { $null -ne $_ })
    if ($null -eq $Current -or $entries.Count -eq 0) {
        return [pscustomobject]@{
            HasPrevious       = $false
            PreviousTimestamp = $null
            PreviousMode      = $null
            DeltaDownloadMbps = $null
            DeltaUploadMbps   = $null
            DeltaPingMs       = $null
            DeltaJitterMs     = $null
            PreviousGrade     = $null
            CurrentGrade      = if ($null -ne $Current) { & $getP $Current 'Grade' } else { $null }
            TrendDirection    = 'Unknown'
            Sparkline         = ''
            Summary           = 'Karsilastirma icin yeterli onceki kosu yok.'
        }
    }

    $sameMode = @($entries | Where-Object { [string]::Equals([string](& $getP $_ 'Mode'), $Mode, [StringComparison]::OrdinalIgnoreCase) })
    $prev = if ($sameMode.Count -gt 0) { $sameMode[$sameMode.Count - 1] } else { $entries[$entries.Count - 1] }

    $cDl = & $getP $Current 'DownloadMbps'
    $cUl = & $getP $Current 'UploadMbps'
    $cPing = & $getP $Current 'PingMs'
    $cJit = & $getP $Current 'JitterMs'
    $cGrade = & $getP $Current 'Grade'

    $pDl = & $getP $prev 'DownloadMbps'
    $pUl = & $getP $prev 'UploadMbps'
    $pPing = & $getP $prev 'PingMs'
    $pJit = & $getP $prev 'JitterMs'
    $pGrade = & $getP $prev 'Grade'
    $pTs = & $getP $prev 'Timestamp'
    $pMode = & $getP $prev 'Mode'

    $tryParseCmp = {
        param([object]$Val)
        if ($null -eq $Val) { return $null }
        [double]$outNum = 0.0
        if ([double]::TryParse([string]$Val, [System.Globalization.NumberStyles]::Float, $inv, [ref]$outNum) -and -not [double]::IsNaN($outNum) -and -not [double]::IsInfinity($outNum)) {
            return $outNum
        }
        return $null
    }

    $cDlNum   = & $tryParseCmp $cDl
    $cUlNum   = & $tryParseCmp $cUl
    $cPingNum = & $tryParseCmp $cPing
    $cJitNum  = & $tryParseCmp $cJit
    $pDlNum   = & $tryParseCmp $pDl
    $pUlNum   = & $tryParseCmp $pUl
    $pPingNum = & $tryParseCmp $pPing
    $pJitNum  = & $tryParseCmp $pJit

    $dDl   = if ($null -ne $cDlNum -and $null -ne $pDlNum) { [math]::Round(($cDlNum - $pDlNum), 2) } else { $null }
    $dUl   = if ($null -ne $cUlNum -and $null -ne $pUlNum) { [math]::Round(($cUlNum - $pUlNum), 2) } else { $null }
    $dPing = if ($null -ne $cPingNum -and $null -ne $pPingNum) { [math]::Round(($cPingNum - $pPingNum), 2) } else { $null }
    $dJit  = if ($null -ne $cJitNum -and $null -ne $pJitNum) { [math]::Round(($cJitNum - $pJitNum), 2) } else { $null }

    $score = 0
    if ($null -ne $dDl) {
        if ($dDl -ge 5.0) { $score++ } elseif ($dDl -le -5.0) { $score-- }
    }
    if ($null -ne $dPing) {
        if ($dPing -le -2.0) { $score++ } elseif ($dPing -ge 2.0) { $score-- }
    }
    if ($null -ne $dUl) {
        if ($dUl -ge 2.0) { $score++ } elseif ($dUl -le -2.0) { $score-- }
    }
    $trend = if ($null -eq $dDl -and $null -eq $dUl -and $null -eq $dPing) {
        'Unknown'
    } elseif ($score -gt 0) {
        'Improved'
    } elseif ($score -lt 0) {
        'Degraded'
    } else {
        'Stable'
    }

    $dlSeries = [System.Collections.Generic.List[double]]::new()
    foreach ($pe in $entries) {
        $v = & $tryParseCmp (& $getP $pe 'DownloadMbps')
        if ($null -ne $v) { $dlSeries.Add($v) }
    }
    $cDlParsed = & $tryParseCmp $cDl
    if ($null -ne $cDlParsed) { $dlSeries.Add($cDlParsed) }
    $spark = ''
    if ($dlSeries.Count -gt 1 -and (Get-Command -Name 'Format-ArsenikSparkline' -CommandType Function -ErrorAction SilentlyContinue)) {
        $spark = Format-ArsenikSparkline -Values $dlSeries.ToArray()
    }

    $parts = [System.Collections.Generic.List[string]]::new()
    if ($null -ne $dDl) {
        $sgn = if ($dDl -ge 0) { '+' } else { '' }
        $parts.Add(("Indirme {0}{1} Mbps" -f $sgn, $dDl.ToString('0.##', $inv)))
    }
    if ($null -ne $dUl) {
        $sgn = if ($dUl -ge 0) { '+' } else { '' }
        $parts.Add(("Yukleme {0}{1} Mbps" -f $sgn, $dUl.ToString('0.##', $inv)))
    }
    if ($null -ne $dPing) {
        $sgn = if ($dPing -ge 0) { '+' } else { '' }
        $parts.Add(("Ping {0}{1} ms" -f $sgn, $dPing.ToString('0.##', $inv)))
    }
    $summary = if ($parts.Count -gt 0) { ($parts -join ' | ') + $(if ($spark) { "  Trend: $spark" } else { '' }) } else { 'Fark hesaplanamadi.' }

    return [pscustomobject]@{
        HasPrevious       = $true
        PreviousTimestamp = if ($null -ne $pTs) { [string]$pTs } else { $null }
        PreviousMode      = if ($null -ne $pMode) { [string]$pMode } else { $null }
        DeltaDownloadMbps = $dDl
        DeltaUploadMbps   = $dUl
        DeltaPingMs       = $dPing
        DeltaJitterMs     = $dJit
        PreviousGrade     = if ($null -ne $pGrade) { [string]$pGrade } else { $null }
        CurrentGrade      = if ($null -ne $cGrade) { [string]$cGrade } else { $null }
        TrendDirection    = $trend
        Sparkline         = $spark
        Summary           = $summary
    }
}

function global:Export-ArsenikSpeedReport {
    <#
    .SYNOPSIS
        Hiz testi sonuc nesnesini JSON, Markdown veya RFC-4180 CSV biciminde dosyaya aktarir.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$Report,
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [ValidateSet('Auto', 'Json', 'Markdown', 'Csv')]
        [string]$Format = 'Auto'
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw 'Export-ArsenikSpeedReport: Path bos olamaz.'
    }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $resolvedFormat = if ($Format -eq 'Auto') {
        $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
        switch ($ext) {
            '.md'       { 'Markdown' }
            '.markdown' { 'Markdown' }
            '.csv'      { 'Csv' }
            default     { 'Json' }
        }
    } else {
        $Format
    }

    $getP = {
        param($Obj, [string]$Name)
        if ($null -eq $Obj) { return $null }
        if ($Obj -is [System.Collections.IDictionary]) {
            if ($Obj.Contains($Name)) { return $Obj[$Name] }
            return $null
        }
        $pr = $Obj.PSObject.Properties[$Name]
        if ($null -ne $pr) { return $pr.Value }
        return $null
    }

    $fmtVal = {
        param($Val, [string]$Unit = '')
        if ($null -eq $Val -or [string]::IsNullOrWhiteSpace([string]$Val)) { return '--' }
        if ($Val -is [double] -or $Val -is [float] -or $Val -is [decimal]) {
            $numStr = ([double]$Val).ToString('0.##', $inv)
            return $(if ($Unit) { "$numStr $Unit" } else { $numStr })
        }
        return $(if ($Unit) { "$Val $Unit" } else { [string]$Val })
    }

    $csvCell = {
        param($Val)
        $s = if ($null -eq $Val) { '' } else { [string]$Val }
        $isNumeric = ($Val -is [int] -or $Val -is [int64] -or $Val -is [double] -or $Val -is [float] -or $Val -is [decimal])
        if (-not $isNumeric -and $s.Length -gt 0 -and $s[0] -in @('=', '+', '-', '@', "`t", "`r")) {
            $s = "'" + $s
        }
        if ($s -match '[,"\r\n]') {
            return '"' + $s.Replace('"', '""') + '"'
        }
        return $s
    }

    $speedProfile = & $getP $Report 'SpeedProfile'
    $consDl       = & $getP $Report 'ConsensusDl'
    $consUl       = & $getP $Report 'ConsensusUl'
    $conf         = & $getP $Report 'Confidence'
    $spread       = & $getP $Report 'SpreadPct'
    $wf           = & $getP $Report 'Waveform'
    $ok           = & $getP $Report 'Ookla'
    $cf           = & $getP $Report 'Cloudflare'
    $fast         = & $getP $Report 'FastCom'
    $pz           = & $getP $Report 'PingZero'
    $eval         = & $getP $Report 'ProfileEvaluation'
    $cmp          = & $getP $Report 'LastComparison'

    $wfGrade = & $getP $wf 'OfficialGrade'
    if ([string]::IsNullOrWhiteSpace([string]$wfGrade) -or $wfGrade -eq 'Olculemedi') { $wfGrade = & $getP $wf 'Grade' }
    $pingBest = & $getP $pz 'BestAvgMs'
    if ($null -eq $pingBest) { $pingBest = & $getP $ok 'PingMs' }
    if ($null -eq $pingBest) { $pingBest = & $getP $cf 'PingMs' }

    $content = switch ($resolvedFormat) {
        'Markdown' {
            $sb = [System.Text.StringBuilder]::new()
            [void]$sb.AppendLine('# Arsenik CLI Hiz Testi Raporu')
            [void]$sb.AppendLine('')
            [void]$sb.AppendLine(('- **Tarih (UTC):** {0}' -f [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', $inv)))
            [void]$sb.AppendLine(('- **Profil:** {0}' -f (& $fmtVal $speedProfile)))
            [void]$sb.AppendLine(('- **Guven:** {0}' -f (& $fmtVal $conf)))
            [void]$sb.AppendLine('')
            [void]$sb.AppendLine('| Metrik | Deger |')
            [void]$sb.AppendLine('|---|---|')
            [void]$sb.AppendLine(('| Konsensus Indirme | {0} |' -f (& $fmtVal $consDl 'Mbps')))
            [void]$sb.AppendLine(('| Konsensus Yukleme | {0} |' -f (& $fmtVal $consUl 'Mbps')))
            [void]$sb.AppendLine(('| Sapma | {0} |' -f $(if ($null -ne $spread) { '%' + ([double]$spread).ToString('0.##', $inv) } else { '--' })))
            [void]$sb.AppendLine(('| Bufferbloat Notu | {0} |' -f (& $fmtVal $wfGrade)))
            [void]$sb.AppendLine(('| En Iyi Ping | {0} |' -f (& $fmtVal $pingBest 'ms')))
            [void]$sb.AppendLine(('| Fast.com Akis | {0} |' -f (& $fmtVal (& $getP $fast 'DownloadMbps') 'Mbps')))
            if ($null -ne $eval) {
                [void]$sb.AppendLine('')
                [void]$sb.AppendLine('## Profil Degerlendirmesi')
                [void]$sb.AppendLine(('- **Durum:** {0} ({1}/100)' -f (& $fmtVal (& $getP $eval 'Status')), (& $fmtVal (& $getP $eval 'Score'))))
                $recTxt = & $getP $eval 'Recommendation'
                if (-not [string]::IsNullOrWhiteSpace([string]$recTxt)) {
                    [void]$sb.AppendLine(('- **Oneri:** {0}' -f $recTxt))
                }
            }
            if ($null -ne $cmp -and [bool](& $getP $cmp 'HasPrevious')) {
                [void]$sb.AppendLine('')
                [void]$sb.AppendLine('## Onceki Kosu Karsilastirmasi')
                [void]$sb.AppendLine(('- **Egim:** {0}' -f (& $fmtVal (& $getP $cmp 'TrendDirection'))))
                [void]$sb.AppendLine(('- **Ozet:** {0}' -f (& $fmtVal (& $getP $cmp 'Summary'))))
            }
            $sb.ToString()
        }
        'Csv' {
            $headers = 'TimestampUtc,SpeedProfile,ConsensusDlMbps,ConsensusUlMbps,SpreadPct,Confidence,BufferbloatGrade,PingMs,ProfileStatus,ProfileScore,TrendDirection,DeltaDlMbps,DeltaUlMbps,DeltaPingMs'
            $rowVals = @(
                [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', $inv),
                $speedProfile,
                $consDl,
                $consUl,
                $spread,
                $conf,
                $wfGrade,
                $pingBest,
                (& $getP $eval 'Status'),
                (& $getP $eval 'Score'),
                (& $getP $cmp 'TrendDirection'),
                (& $getP $cmp 'DeltaDownloadMbps'),
                (& $getP $cmp 'DeltaUploadMbps'),
                (& $getP $cmp 'DeltaPingMs')
            ) | ForEach-Object { & $csvCell $_ }
            $headers + "`r`n" + ($rowVals -join ',') + "`r`n"
        }
        default {
            ($Report | ConvertTo-Json -Depth 8)
        }
    }

    $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $expDir = Split-Path -Parent $Path
    if ($expDir -and -not [System.IO.Directory]::Exists($expDir)) {
        $null = New-Item -Path $expDir -ItemType Directory -Force
    }
    $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($content)
    [System.IO.File]::WriteAllBytes($Path, $bytes)
    return [pscustomobject]@{
        Path   = $Path
        Format = $resolvedFormat
        Bytes  = $bytes.Length
    }
}


