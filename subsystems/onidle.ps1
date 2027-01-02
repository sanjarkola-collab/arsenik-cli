# ==============================================================================
#  ARSENIK CLI - DEFERRED ON-IDLE INTERACTIVE SHELL INITIALIZER
#  Loaded lazily on first PowerShell.OnIdle tick (0 ms parse cost at boot)
# ==============================================================================
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Internal deferred profile initializer.')]
param()

function global:Invoke-ArsenikOnIdle {
    <#
    .SYNOPSIS
        Interaktif oturum acildiktan sonraki ilk bosta kalma (PowerShell.OnIdle) aninda
        VT modu, HKCU env/PATH esitleme, local\ eklentileri, PSReadLine ve zoxide kurulumunu yapar.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$SecretRx
    )

    try {
        # Deferred Win32 Virtual Terminal Mode (ENABLE_VIRTUAL_TERMINAL_PROCESSING)
        if (-not $env:WT_SESSION -and $PSVersionTable.PSVersion.Major -le 5) {
            try {
                $asm = $null
                foreach ($a in [System.AppDomain]::CurrentDomain.GetAssemblies()) {
                    if ($a.FullName.StartsWith('Microsoft.PowerShell.ConsoleHost,')) { $asm = $a; break }
                }
                if ($asm) {
                    $cc = $asm.GetType('Microsoft.PowerShell.ConsoleControl')
                    if ($cc) {
                        $flags = [System.Reflection.BindingFlags]'Static,Public,NonPublic'
                        $m = $cc.GetMethod('GetActiveScreenBufferHandle', $flags)
                        if ($m) {
                            $h = $m.Invoke($null, $null)
                            if ($h -and -not $h.IsInvalid) {
                                $getMode = $cc.GetMethod('GetMode', $flags)
                                $mode = [int]($getMode.Invoke($null, @($h)))
                                if (($mode -band 0x0004) -ne 0x0004) {
                                    $setMode = $cc.GetMethod('SetMode', $flags)
                                    $cmType = $asm.GetType('Microsoft.PowerShell.ConsoleControl+ConsoleModes')
                                    $newMode = [Enum]::ToObject($cmType, ($mode -bor 0x0004))
                                    $setMode.Invoke($null, @($h, $newMode))
                                }
                            }
                        }
                    }
                }
            } catch { $null = $_ }
        }

        # Deferred HKCU User Env + PATH Sync (avoids synchronous Microsoft.Win32.Registry JIT on boot)
        if (-not (Test-Path 'Function:\Sync-ArsenikUserEnv') -and -not [string]::IsNullOrWhiteSpace([string]$global:ArsenikProfileRoot)) {
            $envSyncPath = Join-Path $global:ArsenikProfileRoot 'profile.ps1'
            if ([System.IO.File]::Exists($envSyncPath)) { . $envSyncPath }
        }
        if (Test-Path 'Function:\Sync-ArsenikUserEnv') { Sync-ArsenikUserEnv }

        # Deferred Gitignored Local Plugins Loader (0ms no-op when local\ does not exist)
        if ($global:ArsenikProfileRoot) {
            $localPluginsDir = [System.IO.Path]::Combine($global:ArsenikProfileRoot, 'local')
            if ([System.IO.Directory]::Exists($localPluginsDir)) {
                try {
                    $localPluginFiles = [System.IO.Directory]::GetFiles($localPluginsDir, '*.ps1', [System.IO.SearchOption]::TopDirectoryOnly)
                    [Array]::Sort($localPluginFiles, [StringComparer]::OrdinalIgnoreCase)
                    foreach ($lpFile in $localPluginFiles) {
                        try {
                            . $lpFile
                            Write-ArsenikTrace 'LocalPlugin' ("Loaded: " + [System.IO.Path]::GetFileName($lpFile))
                        } catch {
                            Write-ArsenikTrace 'LocalPlugin' ("Failed (" + [System.IO.Path]::GetFileName($lpFile) + "): " + $_.Exception.Message)
                        }
                    }
                } catch {
                    Write-ArsenikTrace 'LocalPlugin' ("Directory scan failed: " + $_.Exception.Message)
                }
            }
        }

        # Deferred ServicePointManager Tuning (avoids synchronous System.Net JIT on startup)
        if ($PSVersionTable.PSVersion.Major -le 5) {
            try {
                try {
                    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12 -bor 3072
                } catch {
                    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
                }
                if ([System.Net.ServicePointManager]::DefaultConnectionLimit -lt 32) {
                    [System.Net.ServicePointManager]::DefaultConnectionLimit = 32
                }
                [System.Net.ServicePointManager]::Expect100Continue = $false
            } catch { $null = $_ }
        }

        # Deferred PSReadLine Keybindings, Predictive IntelliSense & Arsenik Night Palette
        if ('Microsoft.PowerShell.PSConsoleReadLine' -as [type]) {
            Set-PSReadLineOption -EditMode Windows -BellStyle None -HistoryNoDuplicates:$true -HistorySearchCursorMovesToEnd:$true -MaximumHistoryCount 10000
            Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
            Set-PSReadLineKeyHandler -Chord 'Ctrl+Spacebar' -Function MenuComplete
            Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
            Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
            Set-PSReadLineKeyHandler -Chord 'Ctrl+z' -Function Undo
            Set-PSReadLineKeyHandler -Chord 'Alt+LeftArrow' -Function BackwardWord
            Set-PSReadLineKeyHandler -Chord 'Alt+RightArrow' -Function NextWord
            Set-PSReadLineKeyHandler -Chord 'Ctrl+Backspace' -Function BackwardKillWord

            # Secret-leak history guard (zero startup cost, OnIdle)
            $global:ArsenikSecretRx = $SecretRx
            try {
                Set-PSReadLineOption -AddToHistoryHandler {
                    param([string]$line)
                    if ([string]::IsNullOrWhiteSpace($line)) { return $false }
                    return (-not [regex]::IsMatch($line, $global:ArsenikSecretRx, [System.Text.RegularExpressions.RegexOptions]::CultureInvariant))
                } -ErrorAction Stop
            } catch { $null = $_ }

            $esc = [char]0x1b
            try {
                Set-PSReadLineOption -Colors @{
                    Command  = "$esc[38;2;125;207;255m"
                    Parameter = "$esc[38;2;187;154;247m"
                    Operator = "$esc[38;2;137;221;255m"
                    Variable = "$esc[38;2;158;206;106m"
                    String   = "$esc[38;2;224;175;104m"
                    Number   = "$esc[38;2;255;158;100m"
                    Type     = "$esc[38;2;42;195;222m"
                    Comment  = "$esc[38;2;86;95;137m"
                    Keyword  = "$esc[38;2;187;154;247m"
                    Member   = "$esc[38;2;122;162;247m"
                    Error    = "$esc[38;2;247;118;142m"
                    Default  = "$esc[38;2;192;202;245m"
                } -ErrorAction SilentlyContinue
            } catch { $null = $_ }
            try {
                $psrlMods = @(Get-Module -Name PSReadLine -ErrorAction SilentlyContinue)
                $psrlMod = if ($psrlMods.Count -gt 0) { $psrlMods[0] } else { $null }
                if ($null -ne $psrlMod -and $psrlMod.Version -ge [version]'2.2.0') {
                    Set-PSReadLineOption -Colors @{ InlinePrediction = "$esc[38;2;86;95;137m" } -ErrorAction SilentlyContinue
                }
            } catch { $null = $_ }

            if ($PSVersionTable.PSVersion.Major -ge 7) {
                try {
                    Set-PSReadLineOption -PredictionSource HistoryAndPlugin -PredictionViewStyle ListView -ShowToolTips:$true -ErrorAction Stop
                } catch {
                    try {
                        Set-PSReadLineOption -PredictionSource History -PredictionViewStyle ListView -ErrorAction SilentlyContinue
                    } catch { $null = $_ }
                }
                try {
                    Set-PSReadLineKeyHandler -Key F2 -Function SwitchPredictionView -ErrorAction Stop
                } catch { $null = $_ }
            }

            # fzf Ctrl+R Interactive Deduplicated History Search
            $fzfCmd = Get-Command fzf.exe -ErrorAction SilentlyContinue
            if ($fzfCmd) {
                $global:ArsenikFzfExe = $fzfCmd.Source
                Set-PSReadLineKeyHandler -Chord 'Ctrl+r' -BriefDescription 'FzfHistorySearch' -Description 'fzf ile interaktif komut gecmisi arama' -ScriptBlock {
                    try {
                        $histPath = (Get-PSReadLineOption).HistorySavePath
                        if (-not $histPath -or -not [System.IO.File]::Exists($histPath)) { return }
                        $lines = [System.IO.File]::ReadAllLines($histPath, [System.Text.Encoding]::UTF8)
                        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
                        $uniqueRev = [System.Collections.Generic.List[string]]::new()
                        for ($idx = $lines.Length - 1; $idx -ge 0; $idx--) {
                            $ln = $lines[$idx]
                            if (-not [string]::IsNullOrWhiteSpace($ln) -and $seen.Add($ln)) {
                                $uniqueRev.Add($ln)
                            }
                        }
                        $fzfBin = if ($global:ArsenikFzfExe) { $global:ArsenikFzfExe } else { 'fzf.exe' }
                        $selected = $uniqueRev | & $fzfBin --height 45% --layout=reverse --border=rounded --prompt='  Gecmis > ' --no-sort
                        if (-not [string]::IsNullOrWhiteSpace($selected)) {
                            [Microsoft.PowerShell.PSConsoleReadLine]::RevertLine()
                            [Microsoft.PowerShell.PSConsoleReadLine]::Insert($selected)
                        }
                    } catch { $null = $_ }
                }
            }
        }

        # Deferred zoxide Smart Directory Jumper (z / zi) without iex
        $zoxCmd = Get-Command zoxide.exe -ErrorAction SilentlyContinue
        if ($zoxCmd) {
            try {
                $zoxInit = (& $zoxCmd.Source init powershell | Out-String)
                if (-not [string]::IsNullOrWhiteSpace($zoxInit)) {
                    . ([scriptblock]::Create($zoxInit))
                }
            } catch {
                Write-ArsenikTrace 'OnIdle' ('zoxide init failed: ' + $_.Exception.Message)
            }
        }
    } catch {
        Write-ArsenikTrace 'OnIdle' ('OnIdle setup failed: ' + $_.Exception.Message)
    }
}
