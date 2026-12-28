# ==============================================================================
#  ARSENIK CLI - NETWORK SUBSYSTEM FACADE (PS 5.1 & PS 7+)
# ==============================================================================

#  speedtest, hiz-capraz, fast, pingzero, waveform, dnstest, dnsleak, nextdns-durum, ports, myip, dpi

[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
param()

if (-not (Test-Path 'Function:\Get-KaanProfileRoot')) {
    $corePath = Join-Path $PSScriptRoot 'core.ps1'
    if (Test-Path -LiteralPath $corePath) { . $corePath }
}
if (-not (Test-Path -LiteralPath 'Variable:\global:ArsenikUiLoaded') -or -not $global:ArsenikUiLoaded) {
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

$netModDir = Join-Path $PSScriptRoot 'network'
foreach ($mod in @('speedtest.ps1', 'dns.ps1', 'diagnostics.ps1')) {
    $modPath = Join-Path $netModDir $mod
    if (Test-Path -LiteralPath $modPath -PathType Leaf) { . $modPath }
}
