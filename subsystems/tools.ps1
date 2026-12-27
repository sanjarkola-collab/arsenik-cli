# ==============================================================================
#  ARSENIK CLI - TOOLS & LOCAL PLUGIN SUBSYSTEM (Windows PowerShell 5.1 & PS 7+)
#  Get-ArsenikLocalPlugin, Invoke-ArsenikLocalPluginLoad, arsenik-eklenti
# ==============================================================================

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
    param(
        [string]$LocalDir
    )

    if ([string]::IsNullOrWhiteSpace($LocalDir)) {
        $root = if ($global:ArsenikProfileRoot) { $global:ArsenikProfileRoot } else { Split-Path -Parent $PSScriptRoot }
        $LocalDir = Join-Path $root 'local'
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

function global:arsenik-eklenti {
    <#
    .SYNOPSIS
        Arsenik CLI yerel eklenti (local/*.ps1) yonetim komutu.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [ValidateSet('list', 'reload', 'help', '')]
        [string]$Action = 'help',

        [string]$LocalDir
    )

    $mode = if ([string]::IsNullOrWhiteSpace($Action)) { 'help' } else { $Action.ToLowerInvariant() }
    switch ($mode) {
        'list' {
            $plugins = @(Get-ArsenikLocalPlugin -LocalDir $LocalDir)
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
        'reload' {
            $res = Invoke-ArsenikLocalPluginLoad -LocalDir $LocalDir -PassThru
            Write-Host ("  [OK] {0} yerel eklenti yuklendi." -f $res.Count) -ForegroundColor Green
            if ($res.Failed.Count -gt 0) {
                Write-Warning ("Yuklenemeyen eklenti(ler): " + ($res.Failed -join ', '))
                return $false
            }
            return $true
        }
        default {
            Write-ArsenikBanner -Title 'ARSENIK YEREL EKLENTI YONETICISI' -Accent 'Purple'
            Write-ArsenikKV -Key 'arsenik-eklenti list'   -Value 'Gitignored local\*.ps1 eklentilerini listeler' -ValueColor 'Text'
            Write-ArsenikKV -Key 'arsenik-eklenti reload' -Value 'Tum local\*.ps1 eklentilerini yeniden yukler' -ValueColor 'Text'
            Write-ArsenikKV -Key 'arsenik-eklenti help'   -Value 'Bu yardim ekranini gosterir' -ValueColor 'Text'
            Write-Host ''
            return $true
        }
    }
}
