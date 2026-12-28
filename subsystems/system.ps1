# ==============================================================================
#  ARSENIK CLI - SYSTEM SUBSYSTEM FACADE (PS 5.1 & PS 7+)
# ==============================================================================

#  durum, uptime, admin, sudo, yukselt, guncelle, guncelle-full, cliguncelle, donanim-guncelle, sistem-saglik, temizle, wau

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

$sysModDir = Join-Path $PSScriptRoot 'system'
foreach ($mod in @('winget.ps1', 'cli-update.ps1', 'health.ps1')) {
    $modPath = Join-Path $sysModDir $mod
    if (Test-Path -LiteralPath $modPath -PathType Leaf) { . $modPath }
}
