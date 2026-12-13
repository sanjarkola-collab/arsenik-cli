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

        $pathSegments = [System.Collections.Generic.List[string]]::new()
        $pathSeen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $addPathSegments = {
            param([string]$RawPath)
            if ([string]::IsNullOrWhiteSpace($RawPath)) { return }
            foreach ($seg in ($RawPath -split ';')) {
                $s = [System.Environment]::ExpandEnvironmentVariables($seg.Trim())
                if ([string]::IsNullOrWhiteSpace($s)) { continue }
                $norm = $s.Replace('/', '\').TrimEnd('\')
                if ([string]::IsNullOrWhiteSpace($norm)) { $norm = $s }
                if ($pathSeen.Add($norm)) {
                    $pathSegments.Add($s)
                }
            }
        }

        $machKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $false)
        if ($null -ne $machKey) {
            try {
                & $addPathSegments ([string]$machKey.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames))
            } finally { $machKey.Dispose() }
        }
        $userKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $false)
        if ($null -ne $userKey) {
            try {
                & $addPathSegments ([string]$userKey.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames))
            } finally { $userKey.Dispose() }
        }
        & $addPathSegments $env:PATH
        if ($pathSegments.Count -gt 0) {
            $env:PATH = ($pathSegments -join ';')
        }
    } catch { $null = $_ }
}

