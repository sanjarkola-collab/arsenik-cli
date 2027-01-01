# ==============================================================================
#  ARSENIK CLI - MINIMALIST TRUECOLOR UI ENGINE (PS 5.1 & PS 7+ DUAL-CORE)
#  Clean, borderless Tokyo Night / Arsenik Night typography & micro-widgets
# ==============================================================================

$script:ArsenikEsc = [char]0x1b

$script:defaultTheme = @{
    Reset  = "$($script:ArsenikEsc)[0m"
    Bold   = "$($script:ArsenikEsc)[1m"
    Dim    = "$($script:ArsenikEsc)[2m"
    Muted  = "$($script:ArsenikEsc)[38;2;86;95;137m"
    Cyan   = "$($script:ArsenikEsc)[38;2;125;207;255m"
    Blue   = "$($script:ArsenikEsc)[38;2;122;162;247m"
    Purple = "$($script:ArsenikEsc)[38;2;187;154;247m"
    Green  = "$($script:ArsenikEsc)[38;2;158;206;106m"
    Amber  = "$($script:ArsenikEsc)[38;2;224;175;104m"
    Orange = "$($script:ArsenikEsc)[38;2;255;158;100m"
    Red    = "$($script:ArsenikEsc)[38;2;247;118;142m"
    Text   = "$($script:ArsenikEsc)[38;2;192;202;245m"
    White  = "$($script:ArsenikEsc)[38;2;230;235;255m"
}

$script:defaultGlyphs = @{
    TL    = [char]0x256D
    BL    = [char]0x2570
    H     = [char]0x2500
    V     = [char]0x2502
    Dot   = [char]0x2022
    Fill  = [char]0x2588
    Empty = [char]0x2591
    Arrow = [char]0x2192
}

$script:uiLoaded  = if (Test-Path -LiteralPath 'Variable:\global:ArsenikUiLoaded') { [bool](Get-Variable -Name 'ArsenikUiLoaded' -Scope Global -ValueOnly) } else { $false }
$script:curTheme  = if (Test-Path -LiteralPath 'Variable:\global:ArsenikTheme')    { Get-Variable -Name 'ArsenikTheme'  -Scope Global -ValueOnly } else { $null }
$script:curGlyphs = if (Test-Path -LiteralPath 'Variable:\global:ArsenikGlyphs')   { Get-Variable -Name 'ArsenikGlyphs' -Scope Global -ValueOnly } else { $null }

$script:themeReady = ($script:curTheme -is [System.Collections.IDictionary])
if ($script:themeReady) {
    foreach ($k in $script:defaultTheme.Keys) {
        if (-not $script:curTheme.Contains($k)) { $script:themeReady = $false; break }
    }
}
$script:glyphsReady = ($script:curGlyphs -is [System.Collections.IDictionary])
if ($script:glyphsReady) {
    foreach ($k in $script:defaultGlyphs.Keys) {
        if (-not $script:curGlyphs.Contains($k)) { $script:glyphsReady = $false; break }
    }
}
if ($script:uiLoaded -and $script:themeReady -and $script:glyphsReady) { return }

if (-not ($script:curTheme -is [System.Collections.IDictionary])) {
    $script:curTheme = @{}
    Set-Variable -Name 'ArsenikTheme' -Scope Global -Value $script:curTheme
}
foreach ($k in $script:defaultTheme.Keys) {
    if (-not $script:curTheme.Contains($k)) { $script:curTheme[$k] = $script:defaultTheme[$k] }
}

if (-not ($script:curGlyphs -is [System.Collections.IDictionary])) {
    $script:curGlyphs = @{}
    Set-Variable -Name 'ArsenikGlyphs' -Scope Global -Value $script:curGlyphs
}
foreach ($k in $script:defaultGlyphs.Keys) {
    if (-not $script:curGlyphs.Contains($k)) { $script:curGlyphs[$k] = $script:defaultGlyphs[$k] }
}

if ($script:uiLoaded) { return }
Set-Variable -Name 'ArsenikUiLoaded' -Scope Global -Value $true

function global:Get-ArsenikColor {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$Name = 'Text'
    )
    $t = Get-Variable -Name 'ArsenikTheme' -Scope Global -ValueOnly -ErrorAction SilentlyContinue
    if ($null -eq $t) { return '' }
    if (-not [string]::IsNullOrWhiteSpace($Name) -and $t.Contains($Name)) { return [string]$t[$Name] }
    if ($t.Contains('Text')) { return [string]$t['Text'] }
    return ''
}

function global:Format-ArsenikTruncate {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Text,
        [ValidateRange(4, 512)]
        [int]$MaxLength = 30
    )
    if ($null -eq $Text) { return '' }
    if ($Text.Length -le $MaxLength) { return $Text }
    return ($Text.Substring(0, $MaxLength - 3) + '...')
}

function global:Write-ArsenikBanner {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Title,
        [string]$Subtitle = '',
        [string]$Accent = 'Blue',
        [ValidateRange(40, 140)]
        [int]$Width = 64
    )
    $t = (Get-Variable -Name 'ArsenikTheme' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    $g = (Get-Variable -Name 'ArsenikGlyphs' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    $tBold = if ($t) { $t.Bold } else { '' }
    $tReset = if ($t) { $t.Reset } else { '' }
    $tMuted = if ($t) { $t.Muted } else { '' }
    $gH = if ($g -and $g.H) { [string]$g.H } else { '-' }
    $cAcc = Get-ArsenikColor -Name $Accent
    $maxConsoleWidth = 120
    try {
        if ($Host.UI -and $Host.UI.RawUI -and $Host.UI.RawUI.BufferSize.Width -gt 44) {
            $maxConsoleWidth = $Host.UI.RawUI.BufferSize.Width - 4
        }
    } catch { $null = $_ }
    $effectiveWidth = if ($PSBoundParameters.ContainsKey('Width')) { [math]::Min($Width, $maxConsoleWidth) } else { [math]::Min(64, $maxConsoleWidth) }
    $rule = $gH * [math]::Max(40, $effectiveWidth)

    Write-Host ''
    Write-Host ("  {0}{1}{2}{3}" -f $cAcc, $tBold, $Title, $tReset)
    if (-not [string]::IsNullOrWhiteSpace($Subtitle)) {
        Write-Host ("  {0}{1}{2}" -f $tMuted, $Subtitle, $tReset)
    }
    Write-Host ("  {0}{1}{2}" -f $tMuted, $rule, $tReset)
}

function global:Write-ArsenikSection {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Title,
        [string]$Accent = 'Blue'
    )
    $t = (Get-Variable -Name 'ArsenikTheme' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    $tBold = if ($t) { $t.Bold } else { '' }
    $tReset = if ($t) { $t.Reset } else { '' }
    $cAcc = Get-ArsenikColor -Name $Accent
    Write-Host ("`n  {0}{1}{2}{3}" -f $cAcc, $tBold, $Title, $tReset)
}

function global:Write-ArsenikSectionEnd {
    [CmdletBinding()]
    param()
}

function global:Write-ArsenikKV {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Key,
        [AllowNull()]
        [AllowEmptyString()]
        [string]$Value = '',
        [ValidateRange(6, 40)]
        [int]$KeyWidth = 18,
        [string]$ValueColor = 'Text',
        [string]$Accent = 'Cyan'
    )
    $t = (Get-Variable -Name 'ArsenikTheme' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    $tReset = if ($t) { $t.Reset } else { '' }
    $tMuted = if ($t) { $t.Muted } else { '' }
    $cVal = Get-ArsenikColor -Name $ValueColor
    $cKey = if ($PSBoundParameters.ContainsKey('Accent')) { Get-ArsenikColor -Name $Accent } else { $tMuted }
    $fmt = "  {0}{1,-$KeyWidth}{2}  {3}{4}{2}"
    Write-Host ($fmt -f $cKey, $Key, $tReset, $cVal, $Value)
}

function global:Format-ArsenikBar {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [double]$Percent = 0,
        [ValidateRange(4, 60)]
        [int]$Width = 18,
        [switch]$ShowPercent
    )
    $t = (Get-Variable -Name 'ArsenikTheme' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    $g = (Get-Variable -Name 'ArsenikGlyphs' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    $safePct = if ([double]::IsNaN($Percent) -or [double]::IsInfinity($Percent)) {
        if ([double]::IsPositiveInfinity($Percent)) { 100.0 } else { 0.0 }
    } else {
        $Percent
    }
    $clamped = [math]::Max(0.0, [math]::Min(100.0, $safePct))
    $filled = [int][math]::Round(($clamped / 100.0) * $Width)
    if ($filled -gt $Width) { $filled = $Width }
    $empty = $Width - $filled

    $barColor = if (-not $t) {
        ''
    } elseif ($clamped -lt 65.0) {
        $t.Green
    } elseif ($clamped -le 85.0) {
        $t.Amber
    } else {
        $t.Red
    }
    $tMuted = if ($t) { $t.Muted } else { '' }
    $tReset = if ($t) { $t.Reset } else { '' }
    $tText = if ($t) { $t.Text } else { '' }
    $gFill = if ($g -and $g.Fill) { [string]$g.Fill } else { '#' }
    $gEmpty = if ($g -and $g.Empty) { [string]$g.Empty } else { '-' }

    $fillStr = if ($filled -gt 0) { $gFill * $filled } else { '' }
    $emptyStr = if ($empty -gt 0) { $gEmpty * $empty } else { '' }
    $bar = "{0}{1}{2}{3}{4}" -f $barColor, $fillStr, $tMuted, $emptyStr, $tReset

    if ($ShowPercent) {
        return ("{0} {1}{2,3:N0}%{3}" -f $bar, $tText, $clamped, $tReset)
    }
    return $bar
}

function global:Format-ArsenikBadge {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text,
        [ValidateSet('OK', 'Warn', 'Err', 'Info', 'Skip', 'Sim')]
        [string]$Level = 'Info'
    )
    $t = (Get-Variable -Name 'ArsenikTheme' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    $color = if (-not $t) { '' } else {
        switch ($Level) {
            'OK'   { $t.Green }
            'Warn' { $t.Amber }
            'Err'  { $t.Red }
            'Info' { $t.Cyan }
            'Skip' { $t.Muted }
            'Sim'  { $t.Purple }
            default { $t.Text }
        }
    }
    $tBold = if ($t) { $t.Bold } else { '' }
    $tReset = if ($t) { $t.Reset } else { '' }
    return ("{0}{1}[{2}]{3}" -f $color, $tBold, $Text, $tReset)
}

function global:Format-ArsenikSparkline {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()]
        [double[]]$Values
    )
    if ($null -eq $Values -or @($Values).Count -eq 0) { return '' }
    $blocks = @(
        [char]0x2581, [char]0x2582, [char]0x2583, [char]0x2584,
        [char]0x2585, [char]0x2586, [char]0x2587, [char]0x2588
    )
    $finite = @($Values | Where-Object { -not [double]::IsNaN($_) -and -not [double]::IsInfinity($_) })
    if ($finite.Count -eq 0) { return ([string]$blocks[0] * $Values.Count) }
    $min = ($finite | Measure-Object -Minimum).Minimum
    $max = ($finite | Measure-Object -Maximum).Maximum
    $span = $max - $min
    $sb = [System.Text.StringBuilder]::new($Values.Count)
    foreach ($v in $Values) {
        if ([double]::IsNaN($v) -or [double]::IsNegativeInfinity($v)) {
            [void]$sb.Append($blocks[0])
        } elseif ([double]::IsPositiveInfinity($v)) {
            [void]$sb.Append($blocks[7])
        } elseif ($span -le 0.0001) {
            [void]$sb.Append($blocks[3])
        } else {
            $idx = [int][math]::Floor((($v - $min) / $span) * 7.0)
            if ($idx -lt 0) { $idx = 0 }
            if ($idx -gt 7) { $idx = 7 }
            [void]$sb.Append($blocks[$idx])
        }
    }
    return $sb.ToString()
}
