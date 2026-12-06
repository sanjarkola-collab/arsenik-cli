# ==============================================================================
#  ARSENIK CLI - USER ENVIRONMENT VARIABLE SYNCHRONIZER
#  Location: Documents\WindowsPowerShell\profile.ps1
#  Refreshes user environment variables from HKCU to prevent stale parent values
# ==============================================================================

function global:Sync-ArsenikUserEnv {
    try {
        $regKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $false)
        if ($null -ne $regKey) {
            try {
                $syncKeys = @('GITHUB_TOKEN', 'GITHUB_PERSONAL_ACCESS_TOKEN', 'GH_TOKEN', 'GITHUB_PAT', 'GITHUB_USER')
                foreach ($k in $syncKeys) {
                    $val = $regKey.GetValue($k, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                    if ($null -ne $val) {
                        $strVal = [System.Environment]::ExpandEnvironmentVariables([string]$val)
                        if (-not [string]::IsNullOrEmpty($strVal)) {
                            [System.Environment]::SetEnvironmentVariable($k, $strVal, [System.EnvironmentVariableTarget]::Process)
                        }
                    }
                }
            } finally {
                $regKey.Dispose()
            }
        }
    } catch { $null = $_ }
}

