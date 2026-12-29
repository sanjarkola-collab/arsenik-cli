# ==============================================================================
#  ARSENIK CLI - NETWORK / SPEEDTEST & BUFFERBLOAT (MODULAR FACADE)
#  Sub-modules:
#    speedtest\core.ps1     - Binary trust, latency, HTTP client, network context
#    speedtest\engines.ps1  - Cloudflare, Ookla, LibreSpeed, Fast.com, PingZero
#    speedtest\history.ps1  - Speed history, comparison deltas, JSON/MD/CSV export
#    speedtest\profiles.ps1 - Profile catalog, SLA verdict, hiz-capraz & CLI aliases
# ==============================================================================
param()

$speedtestSubDir = Join-Path $PSScriptRoot 'speedtest'
foreach ($stPart in @('core.ps1', 'engines.ps1', 'history.ps1', 'profiles.ps1')) {
    $stPath = Join-Path $speedtestSubDir $stPart
    if (Test-Path -LiteralPath $stPath -PathType Leaf) {
        . $stPath
    }
}

Set-Alias -Name '-hiz-capraz' -Value 'hiz-capraz' -Scope Global -ErrorAction SilentlyContinue
Set-Alias -Name 'hizcapraz'   -Value 'hiz-capraz' -Scope Global -ErrorAction SilentlyContinue
