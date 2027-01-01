# ==============================================================================
#  ARSENIK CLI - USER ENVIRONMENT VARIABLE SYNCHRONIZER (PS 7+ / WinPS 5.1)
#  Location: Documents\PowerShell\profile.ps1 & Documents\WindowsPowerShell\profile.ps1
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
        $regPaths = [System.Collections.Generic.List[string]]::new()
        $regSeen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $addToList = {
            param([string]$RawPath, [System.Collections.Generic.List[string]]$TargetList, [System.Collections.Generic.HashSet[string]]$SeenSet)
            if ([string]::IsNullOrWhiteSpace($RawPath)) { return }
            foreach ($seg in ($RawPath -split ';')) {
                $s = [System.Environment]::ExpandEnvironmentVariables($seg.Trim())
                if ([string]::IsNullOrWhiteSpace($s)) { continue }
                $norm = $s.Replace('/', '\').TrimEnd('\')
                if ([string]::IsNullOrWhiteSpace($norm)) { $norm = $s }
                if ($SeenSet.Add($norm)) {
                    $TargetList.Add($s)
                }
            }
        }

        $machKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $false)
        if ($null -ne $machKey) {
            try {
                & $addToList ([string]$machKey.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)) $regPaths $regSeen
            } finally { $machKey.Dispose() }
        }
        $userKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $false)
        if ($null -ne $userKey) {
            try {
                & $addToList ([string]$userKey.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)) $regPaths $regSeen
            } finally { $userKey.Dispose() }
        }

        $pathSegments = [System.Collections.Generic.List[string]]::new()
        $pathSeen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        # Aktif sanal ortam / oturum icinde basa eklenen ozel PATH girislerini koru (demote etme)
        if (-not [string]::IsNullOrWhiteSpace($env:VIRTUAL_ENV)) {
            $venvScripts = [System.IO.Path]::Combine($env:VIRTUAL_ENV, 'Scripts')
            & $addToList $venvScripts $pathSegments $pathSeen
        }
        foreach ($curSeg in ($env:PATH -split ';')) {
            $cs = [System.Environment]::ExpandEnvironmentVariables($curSeg.Trim())
            if ([string]::IsNullOrWhiteSpace($cs)) { continue }
            $cnorm = $cs.Replace('/', '\').TrimEnd('\')
            if ([string]::IsNullOrWhiteSpace($cnorm)) { $cnorm = $cs }
            if (-not $regSeen.Contains($cnorm) -and $pathSeen.Add($cnorm)) {
                $pathSegments.Add($cs)
            }
        }
        foreach ($rp in $regPaths) {
            $rnorm = $rp.Replace('/', '\').TrimEnd('\')
            if ([string]::IsNullOrWhiteSpace($rnorm)) { $rnorm = $rp }
            if ($pathSeen.Add($rnorm)) { $pathSegments.Add($rp) }
        }
        if ($pathSegments.Count -gt 0) {
            $env:PATH = ($pathSegments -join ';')
        }
    } catch { $null = $_ }
}
