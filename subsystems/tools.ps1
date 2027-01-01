# ==============================================================================
#  ARSENIK CLI - TOOLS & LOCAL PLUGIN SUBSYSTEM (Windows PowerShell 5.1 & PS 7+)
#  Get-ArsenikLocalPlugin, Invoke-ArsenikLocalPluginLoad, arsenik-eklenti
# ==============================================================================

[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name kept for backward compatibility.')]
param()

if (-not (Test-Path 'Function:\Import-KaanProfileFunction')) {
    $corePath = Join-Path $PSScriptRoot 'core.ps1'
    if (Test-Path -LiteralPath $corePath) { . $corePath }
}
if (-not (Test-Path -LiteralPath 'Variable:\global:ArsenikUiLoaded') -or -not $global:ArsenikUiLoaded) {
    $uiPath = Join-Path $PSScriptRoot 'ui.ps1'
    if (Test-Path -LiteralPath $uiPath) { . $uiPath }
}

function global:Get-ArsenikLocalPlugin {
    <#
    .SYNOPSIS
        Gitignored local\ klasorundeki kullanici eklenti (.ps1) dosyalarini listeler.
    #>
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseOutputTypeCorrectly', '', Justification = 'Returns array of plugin validation objects.')]
    param(
        [string]$LocalDir
    )

    if ([string]::IsNullOrWhiteSpace($LocalDir)) {
        $profRootVar = $ExecutionContext.SessionState.PSVariable.GetValue('global:ArsenikProfileRoot')
        $root = if (-not [string]::IsNullOrWhiteSpace([string]$profRootVar)) { [string]$profRootVar } else { Split-Path -Parent $PSScriptRoot }
        $LocalDir = Join-Path $root 'local'
    } else {
        $LocalDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LocalDir)
    }

    try {
        if (-not [System.IO.Directory]::Exists($LocalDir)) {
            return @()
        }
        $files = [System.IO.Directory]::GetFiles($LocalDir, '*.ps1', [System.IO.SearchOption]::TopDirectoryOnly)
        [Array]::Sort($files, [StringComparer]::OrdinalIgnoreCase)
        return @(
            foreach ($f in $files) {
                $fi = [System.IO.FileInfo]::new($f)
                [PSCustomObject]@{
                    Name          = $fi.BaseName
                    FileName      = $fi.Name
                    FullName      = $fi.FullName
                    Length        = $fi.Length
                    LastWriteTime = $fi.LastWriteTime
                }
            }
        )
    } catch {
        if (Get-Command -Name 'Write-ArsenikTrace' -ErrorAction SilentlyContinue) {
            Write-ArsenikTrace -Scope 'LocalPlugin' -Message ("Eklenti listeleme hatasi: " + $_.Exception.Message)
        }
        return @()
    }
}

function global:Invoke-ArsenikLocalPluginLoad {
    <#
    .SYNOPSIS
        Gitignored local\*.ps1 eklentilerini alfabetik sirayla ve hata korumali olarak yukler.
    #>
    [CmdletBinding()]
    param(
        [string]$LocalDir,
        [switch]$PassThru
    )

    $plugins = @(Get-ArsenikLocalPlugin -LocalDir $LocalDir)
    $loaded = [System.Collections.Generic.List[string]]::new()
    $failed = [System.Collections.Generic.List[string]]::new()

    foreach ($plugin in $plugins) {
        try {
            . $plugin.FullName
            $loaded.Add($plugin.FileName)
            if (Get-Command -Name 'Write-ArsenikTrace' -ErrorAction SilentlyContinue) {
                Write-ArsenikTrace -Scope 'LocalPlugin' -Message ("Yuklendi: " + $plugin.FileName)
            }
        } catch {
            $failed.Add($plugin.FileName)
            if (Get-Command -Name 'Write-ArsenikTrace' -ErrorAction SilentlyContinue) {
                Write-ArsenikTrace -Scope 'LocalPlugin' -Message ("Yukleme hatasi (" + $plugin.FileName + "): " + $_.Exception.Message)
            } else {
                Write-Warning ("Yerel eklenti yuklenemedi (" + $plugin.FileName + "): " + $_.Exception.Message)
            }
        }
    }

    if ($PassThru) {
        return [PSCustomObject]@{
            Loaded = @($loaded)
            Failed = @($failed)
            Count  = $loaded.Count
        }
    }
}

function global:Test-ArsenikLocalPlugin {
    <#
    .SYNOPSIS
        local\*.ps1 eklenti dosyalarini AST sozdizimi, UTF-8 BOM/CRLF, gizli anahtar ve Invoke-Expression acisindan dogrular.
    #>
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseOutputTypeCorrectly', '', Justification = 'Returns array of plugin validation objects.')]
    param(
        [string]$LocalDir
    )

    $plugins = @(Get-ArsenikLocalPlugin -LocalDir $LocalDir)
    $rxOpts = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    $rxSecret = [regex]::new('(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{16,}|(?:AKIA|ASIA)[0-9A-Z]{16}|AIza[0-9A-Za-z\-_]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|glpat-[A-Za-z0-9_-]{20,})', $rxOpts)
    $rxUnsafeIex = [regex]::new('(?:\bInvoke-Expression\b|\biex\b)', $rxOpts)

    $results = [System.Collections.Generic.List[object]]::new()
    foreach ($p in $plugins) {
        $issues = [System.Collections.Generic.List[string]]::new()
        $warnings = [System.Collections.Generic.List[string]]::new()
        $hasBom = $false
        $hasBareLf = $false
        $astErrorCount = 0
        $secretHitCount = 0
        $unsafeIexCount = 0

        try {
            $bytes = [System.IO.File]::ReadAllBytes($p.FullName)
            $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
            if (-not $hasBom) {
                $warnings.Add('UTF-8 BOM eksik (PS 5.1 Turkce karakter uyumu icin onerilir).')
            }
            $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
            $text = $utf8NoBom.GetString($bytes)
            if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
            $hasBareLf = [regex]::IsMatch($text, '(?<!\r)\n')
            if ($hasBareLf) {
                $warnings.Add('Satir sonu CRLF degil (yalniz LF bulundu).')
            }

            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($p.FullName, [ref]$null, [ref]$parseErrors)
            if ($null -ne $parseErrors -and @($parseErrors).Count -gt 0) {
                $astErrorCount = @($parseErrors).Count
                $issues.Add(("AST sozdizimi hatasi ({0}): {1}" -f $astErrorCount, $parseErrors[0].Message))
            }

            # Strip comment-only lines for IEX check; scan all lines for secrets
            $lines = $text -split "`r?`n"
            foreach ($line in $lines) {
                if ($rxSecret.IsMatch($line)) {
                    $secretHitCount++
                }
            }
            if ($null -ne $ast) {
                $cmds = @($ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.CommandAst]
                }, $true))
                foreach ($cmd in $cmds) {
                    $cName = $cmd.GetCommandName()
                    if (-not [string]::IsNullOrWhiteSpace($cName) -and $rxUnsafeIex.IsMatch($cName)) {
                        $unsafeIexCount++
                    }
                }
            }
            if ($secretHitCount -gt 0) {
                $issues.Add(("Olasi gizli anahtar/token deseni tespit edildi ({0} satir)." -f $secretHitCount))
            }
            if ($unsafeIexCount -gt 0) {
                $warnings.Add(("Invoke-Expression/iex kullanimi tespit edildi ({0} cagri)." -f $unsafeIexCount))
            }
        } catch {
            $issues.Add(("Dosya okunamadi: {0}" -f $_.Exception.Message))
        }

        $results.Add([PSCustomObject]@{
            Name           = $p.Name
            FileName       = $p.FileName
            FullName       = $p.FullName
            HasBom         = $hasBom
            HasBareLf      = $hasBareLf
            AstErrorCount  = $astErrorCount
            SecretHits     = $secretHitCount
            UnsafeIexCalls = $unsafeIexCount
            Passed         = ($issues.Count -eq 0)
            Issues         = @($issues)
            Warnings       = @($warnings)
        })
    }

    return @($results)
}

function global:arsenik-eklenti {
    <#
    .SYNOPSIS
        Arsenik CLI yerel eklenti (local/*.ps1) yonetim ve dogrulama komutu (-Json destekli).
    #>
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseOutputTypeCorrectly', '', Justification = 'Returns bool or JSON string depending on -Json switch.')]
    param(
        [Parameter(Position = 0)]
        [ValidateSet('list', 'validate', 'reload', 'help', '')]
        [string]$Action = 'help',

        [string]$LocalDir,

        [switch]$Json
    )

    $resolvedDir = if (-not [string]::IsNullOrWhiteSpace($LocalDir)) {
        $LocalDir
    } else {
        $root = if (Test-Path -LiteralPath 'Variable:\global:ArsenikProfileRoot') { [string](Get-Variable -Name 'ArsenikProfileRoot' -Scope Global -ValueOnly) } else { '' }
        if ([string]::IsNullOrWhiteSpace($root)) { $root = Split-Path -Parent $PSScriptRoot }
        Join-Path $root 'local'
    }

    $mode = if ([string]::IsNullOrWhiteSpace($Action)) { 'help' } else { $Action.ToLowerInvariant() }
    switch ($mode) {
        'list' {
            $plugins = @(Get-ArsenikLocalPlugin -LocalDir $resolvedDir)
            if ($Json) {
                $payload = [ordered]@{
                    Action   = 'list'
                    LocalDir = $resolvedDir
                    Count    = $plugins.Count
                    Passed   = $true
                    Plugins  = @($plugins | ForEach-Object {
                        [ordered]@{
                            Name          = $_.Name
                            FileName      = $_.FileName
                            FullName      = $_.FullName
                            Length        = $_.Length
                            LastWriteTime = $_.LastWriteTime.ToString('o')
                        }
                    })
                }
                return ($payload | ConvertTo-Json -Depth 5)
            }
            Write-ArsenikBanner -Title 'YEREL EKLENTILER (local/*.ps1)' -Accent 'Purple'
            if ($plugins.Count -eq 0) {
                Write-Host '  Yuklenecek yerel eklenti bulunamadi (local/*.ps1).' -ForegroundColor DarkGray
                Write-Host '  Ornek rehber: examples\local-plugins\README.md' -ForegroundColor DarkGray
            } else {
                foreach ($p in $plugins) {
                    Write-ArsenikKV -Key $p.FileName -Value ("{0} bayt | {1:yyyy-MM-dd HH:mm}" -f $p.Length, $p.LastWriteTime) -ValueColor 'Text'
                }
            }
            Write-Host ''
            return $true
        }
        'validate' {
            $checks = @(Test-ArsenikLocalPlugin -LocalDir $resolvedDir)
            $failed = @($checks | Where-Object { -not $_.Passed })
            $allPassed = ($failed.Count -eq 0)
            if ($Json) {
                $payload = [ordered]@{
                    Action      = 'validate'
                    LocalDir    = $resolvedDir
                    Count       = $checks.Count
                    PassedCount = @($checks | Where-Object { $_.Passed }).Count
                    FailedCount = $failed.Count
                    Passed      = $allPassed
                    Results     = @($checks)
                }
                return ($payload | ConvertTo-Json -Depth 6)
            }
            Write-ArsenikBanner -Title 'YEREL EKLENTI GUVENLIK & AST DENETIMI' -Accent 'Purple'
            if ($checks.Count -eq 0) {
                Write-Host '  Denetlenecek yerel eklenti bulunamadi (local/*.ps1).' -ForegroundColor DarkGray
            } else {
                foreach ($c in $checks) {
                    $lvl = if (-not $c.Passed) { 'Err' } elseif ($c.Warnings.Count -gt 0) { 'Warn' } else { 'OK' }
                    $lbl = if (-not $c.Passed) { 'HATA' } elseif ($c.Warnings.Count -gt 0) { 'UYARI' } else { 'TEMIZ' }
                    $badge = Format-ArsenikBadge -Text $lbl -Level $lvl
                    $detail = if ($c.Issues.Count -gt 0) { $c.Issues -join ' | ' } elseif ($c.Warnings.Count -gt 0) { $c.Warnings -join ' | ' } else { 'AST/BOM/Guvenlik OK' }
                    Write-Host ("  {0} {1,-26} {2}" -f $badge, $c.FileName, $detail)
                }
            }
            Write-Host ''
            return $allPassed
        }
        'reload' {
            $res = Invoke-ArsenikLocalPluginLoad -LocalDir $resolvedDir -PassThru
            $ok = (@($res.Failed).Count -eq 0)
            if ($Json) {
                $payload = [ordered]@{
                    Action   = 'reload'
                    LocalDir = $resolvedDir
                    Count    = [int]$res.Count
                    Passed   = $ok
                    Loaded   = @($res.Loaded)
                    Failed   = @($res.Failed)
                }
                return ($payload | ConvertTo-Json -Depth 5)
            }
            Write-Host ("  [OK] {0} yerel eklenti yuklendi." -f $res.Count) -ForegroundColor Green
            if (@($res.Failed).Count -gt 0) {
                Write-Warning ("Yuklenemeyen eklenti(ler): " + ($res.Failed -join ', '))
                return $false
            }
            return $true
        }
        default {
            if ($Json) {
                $payload = [ordered]@{
                    Action   = 'help'
                    LocalDir = $resolvedDir
                    Count    = 4
                    Passed   = $true
                    Commands = @('list', 'validate', 'reload', 'help')
                }
                return ($payload | ConvertTo-Json -Depth 4)
            }
            Write-ArsenikBanner -Title 'ARSENIK YEREL EKLENTI YONETICISI' -Accent 'Purple'
            Write-ArsenikKV -Key 'arsenik-eklenti list'     -Value 'Gitignored local\*.ps1 eklentilerini listeler (-Json)' -ValueColor 'Text'
            Write-ArsenikKV -Key 'arsenik-eklenti validate' -Value 'AST, BOM/CRLF, gizli anahtar ve iex denetimi (-Json)' -ValueColor 'Text'
            Write-ArsenikKV -Key 'arsenik-eklenti reload'   -Value 'Tum local\*.ps1 eklentilerini yeniden yukler (-Json)' -ValueColor 'Text'
            Write-ArsenikKV -Key 'arsenik-eklenti help'     -Value 'Bu yardim ekranini gosterir (-Json)' -ValueColor 'Text'
            Write-Host ''
            return $true
        }
    }
}
