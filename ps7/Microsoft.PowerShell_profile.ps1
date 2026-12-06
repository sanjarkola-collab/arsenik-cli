# ==============================================================================
#  ARSENIK CLI - POWERSHELL 7+ CANONICAL DELEGATION LOADER
#  Location: Documents\PowerShell\Microsoft.PowerShell_profile.ps1
#  Delegates to canonical modular root in Documents\WindowsPowerShell
# ==============================================================================

# 1. Resolve canonical profile path with high-speed single-pass verification
$canonicalProfile = [System.IO.Path]::Combine($HOME, 'Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1')
if (-not [System.IO.File]::Exists($canonicalProfile)) {
    $canonicalProfile = [System.IO.Path]::Combine([Environment]::GetFolderPath('MyDocuments'), 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1')
}
if (-not [System.IO.File]::Exists($canonicalProfile) -and $PSScriptRoot) {
    $repoParent = [System.IO.Path]::Combine([System.IO.Path]::GetDirectoryName($PSScriptRoot), 'Microsoft.PowerShell_profile.ps1')
    if ([System.IO.File]::Exists($repoParent)) { $canonicalProfile = $repoParent }
}

# 2. Dot-source canonical loader if present
if ([System.IO.File]::Exists($canonicalProfile)) {
    . $canonicalProfile
} else {
    Write-Warning "Arsenik kanonik profili bulunamadi: $canonicalProfile"
}
