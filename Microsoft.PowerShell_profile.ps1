# ==============================================================================
#  ARSENIK CLI - HIGH PERFORMANCE MODULAR ENTRY POINT (PS 5.1 & PS 7+ DUAL-CORE)
#  Target Latency: < 40ms startup | Subsystem Lazy-Loading | Arsenik Night HUD
# ==============================================================================

# -- 1. Idempotency Guard (Prevents duplicate initialization in nested shells)
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name kept for backward compatibility.')]
param()

if ($true -eq $ExecutionContext.SessionState.PSVariable.GetValue('global:ArsenikProfileLoaded')) { return }
$global:ArsenikProfileLoaded = $true

# -- 2. Silent Diagnostic Ring Buffer (Last 200 events, inspected via kaantrace)
$global:ArsenikProfileTrace = [System.Collections.Generic.List[string]]::new()
function global:Write-ArsenikTrace {
    param([string]$Scope, [string]$Message)
    if ($global:ArsenikProfileTrace.Count -ge 200) { $global:ArsenikProfileTrace.RemoveAt(0) }
    $entry = ('[{0}] [{1}] {2}' -f [DateTime]::Now.ToString('HH:mm:ss'), $Scope, $Message)
    $global:ArsenikProfileTrace.Add($entry)
}
function global:Write-KaanProfileTrace {
    param([string]$Scope, [string]$Message)
    Write-ArsenikTrace -Scope $Scope -Message $Message
}
function global:kaantrace {
    if ($global:ArsenikProfileTrace.Count -eq 0) {
        Write-Host '  Profil izi bos - kaydedilmis hata yok.' -ForegroundColor Green
        return
    }
    $errRegex = '\b(?:fail|failed|error|hata|not found|recursion|exception|hatasi)\b'
    $rxOpts = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    $errCount = 0
    $infoCount = 0
    foreach ($entry in $global:ArsenikProfileTrace) {
        if ([regex]::IsMatch($entry, $errRegex, $rxOpts)) { $errCount++ } else { $infoCount++ }
    }
    if ($errCount -eq 0) {
        Write-Host ("  [OK] Hata yok ({0} bilgi kaydi):" -f $infoCount) -ForegroundColor Green
    } else {
        Write-Host ("  [!] {0} hata, {1} bilgi kaydi:" -f $errCount, $infoCount) -ForegroundColor Yellow
    }
    foreach ($entry in $global:ArsenikProfileTrace) {
        $col = if ([regex]::IsMatch($entry, $errRegex, $rxOpts)) { 'Red' } else { 'DarkGray' }
        Write-Host ('  ' + $entry) -ForegroundColor $col
    }
}

# -- 3. Environment & Console UTF-8 Encoding
try {
    if ([Console]::OutputEncoding.CodePage -ne 65001 -or [Console]::OutputEncoding.GetPreamble().Length -gt 0) {
        [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    }
    $global:OutputEncoding = [Console]::OutputEncoding
    $ProgressPreference = 'SilentlyContinue'
} catch {
    Write-ArsenikTrace 'Init' ('Console encoding initialization failed: ' + $_.Exception.Message)
}

# -- 4. Fast Directory Navigation & Modern CLI Wrappers (eza / bat / chrome)
function global:..   { Set-Location .. }
function global:...  { Set-Location ..\.. }
function global:~    { Set-Location $HOME }

$script:ArsenikEzaExe = $null
$script:ArsenikEzaChecked = $false
function global:ll {
    if (-not $script:ArsenikEzaChecked) {
        $script:ArsenikEzaChecked = $true
        $cmd = Get-Command eza.exe -ErrorAction SilentlyContinue
        if ($cmd) { $script:ArsenikEzaExe = $cmd.Source }
    }
    if ($script:ArsenikEzaExe) {
        $hasPath = $false
        foreach ($a in $args) { if ("$a" -notlike '-*') { $hasPath = $true; break } }
        if ($hasPath) {
            & $script:ArsenikEzaExe --long --header --icons --git --group-directories-first @args
        } else {
            & $script:ArsenikEzaExe --long --header --icons --git --group-directories-first @args .
        }
    } else {
        if ($args.Count -gt 0) { Get-ChildItem @args } else { Get-ChildItem -LiteralPath $PWD.Path }
    }
}
function global:la {
    if (-not $script:ArsenikEzaChecked) {
        $script:ArsenikEzaChecked = $true
        $cmd = Get-Command eza.exe -ErrorAction Ignore
        if ($cmd) { $script:ArsenikEzaExe = $cmd.Source }
    }
    if ($script:ArsenikEzaExe) {
        $hasPath = $false
        foreach ($a in $args) { if ("$a" -notlike '-*') { $hasPath = $true; break } }
        if ($hasPath) {
            & $script:ArsenikEzaExe --long --all --header --icons --git --group-directories-first @args
        } else {
            & $script:ArsenikEzaExe --long --all --header --icons --git --group-directories-first @args .
        }
    } else {
        if ($args.Count -gt 0) { Get-ChildItem -Force @args } else { Get-ChildItem -LiteralPath $PWD.Path -Force }
    }
}

$script:ArsenikBatExe = $null
$script:ArsenikBatChecked = $false
function global:view {
    $batChecked = [bool](Get-Variable -Name 'ArsenikBatChecked' -Scope Script -ValueOnly -ErrorAction Ignore)
    if (-not $batChecked) {
        $script:ArsenikBatChecked = $true
        $cmd = Get-Command bat.exe -ErrorAction SilentlyContinue
        if ($cmd) { $script:ArsenikBatExe = $cmd.Source }
    }
    $batExe = Get-Variable -Name 'ArsenikBatExe' -Scope Script -ValueOnly -ErrorAction Ignore
    if ($batExe) {
        & $batExe --style=numbers,changes --paging=auto @args
    } else {
        Get-Content @args
    }
}

# Google Chrome On-Demand Fast Resolver (Zero Startup Disk I/O, No Alias Collision)
$script:ArsenikChromeExe = $null
function global:chrome {
    if (-not $script:ArsenikChromeExe -or -not [System.IO.File]::Exists($script:ArsenikChromeExe)) {
        $script:ArsenikChromeExe = if ([System.IO.File]::Exists('C:\Program Files\Google\Chrome\Application\chrome.exe')) {
            'C:\Program Files\Google\Chrome\Application\chrome.exe'
        } elseif ([System.IO.File]::Exists('C:\Program Files (x86)\Google\Chrome\Application\chrome.exe')) {
            'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe'
        } else {
            $null
        }
    }
    if ($script:ArsenikChromeExe) {
        & $script:ArsenikChromeExe @args
    } else {
        Write-Error "Google Chrome calistirilabilir dosyasi bulunamadi."
    }
}

# Modern QoL Helpers (Zero startup cost; tools lazy-resolved on first call)
function global:mkcd {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true, Position = 0)][string]$Path)
    $null = New-Item -ItemType Directory -Path $Path -Force -ErrorAction Stop
    Set-Location -LiteralPath $Path
}

function global:tree {
    $ezaChecked = [bool](Get-Variable -Name 'ArsenikEzaChecked' -Scope Script -ValueOnly -ErrorAction Ignore)
    if (-not $ezaChecked) {
        $script:ArsenikEzaChecked = $true
        $cmd = Get-Command eza.exe -ErrorAction SilentlyContinue
        if ($cmd) { $script:ArsenikEzaExe = $cmd.Source }
    }
    $ezaExe = Get-Variable -Name 'ArsenikEzaExe' -Scope Script -ValueOnly -ErrorAction Ignore
    if ($ezaExe) {
        & $ezaExe --tree --icons --level=3 @args
    } else {
        & tree.com /F /A @args
    }
}

$script:ArsenikFdExe = $null
$script:ArsenikFdChecked = $false
function global:fz {
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$Path = '.')
    $fzfCmd = Get-Command fzf.exe -ErrorAction SilentlyContinue
    if (-not $fzfCmd) { Write-Warning 'fzf.exe bulunamadi.'; return }
    $fdChecked = [bool](Get-Variable -Name 'ArsenikFdChecked' -Scope Script -ValueOnly -ErrorAction Ignore)
    if (-not $fdChecked) {
        $script:ArsenikFdChecked = $true
        $fdCmd = Get-Command fd.exe -ErrorAction SilentlyContinue
        if ($fdCmd) { $script:ArsenikFdExe = $fdCmd.Source }
    }
    $fdExe = Get-Variable -Name 'ArsenikFdExe' -Scope Script -ValueOnly -ErrorAction Ignore
    $items = if ($fdExe) {
        & $fdExe --hidden --exclude .git --max-depth 5 . -- $Path
    } else {
        Get-ChildItem -LiteralPath $Path -Recurse -Depth 3 -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }
    }
    $sel = $items | & $fzfCmd.Source --height 50% --layout=reverse --border=rounded --prompt='  fz > '
    if ([string]::IsNullOrWhiteSpace($sel)) { return }
    if (Test-Path -LiteralPath $sel -PathType Container) {
        Set-Location -LiteralPath $sel
    } else {
        Write-Output $sel
    }
}

function global:ep {
    $profRoot = Get-Variable -Name 'ArsenikProfileRoot' -Scope Global -ValueOnly -ErrorAction Ignore
    $profFile = if ($profRoot) { Join-Path $profRoot 'Microsoft.PowerShell_profile.ps1' } else { $PROFILE }
    $codeCmd = Get-Command code.cmd, code.exe, code -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($codeCmd) {
        & $codeCmd.Source $profFile
    } else {
        & notepad.exe $profFile
    }
}

# -- 5. Deferred Engine Event Hooks (Applies on first idle moment to eliminate startup lag)
$global:ArsenikOnIdleJobName = $null
if ($Host.Name -eq 'ConsoleHost' -and -not [Console]::IsOutputRedirected) {
    $idleJob = Register-EngineEvent -SourceIdentifier PowerShell.OnIdle -MaxTriggerCount 1 -SupportEvent -Action {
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
            if (-not (Test-Path 'Function:\Sync-ArsenikUserEnv')) {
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
                    try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12 -bor 3072 } catch { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12 }
                    if ([System.Net.ServicePointManager]::DefaultConnectionLimit -lt 32) {
                        [System.Net.ServicePointManager]::DefaultConnectionLimit = 32
                    }
                    [System.Net.ServicePointManager]::Expect100Continue = $false
                } catch { $null = $_ }
            }

            # Deferred Alias Collision Purge (eliminates synchronous startup delay)
            $aliasesToRemove = if ($PSVersionTable.PSVersion.Major -le 5) { @('curl', 'wget', 'gp', 'gl') } else { @('gp', 'gl') }
            foreach ($al in $aliasesToRemove) {
                try {
                    if ($ExecutionContext.InvokeProvider.Item.Exists(('Alias:' + $al), $true, $true)) {
                        $ExecutionContext.InvokeProvider.Item.Remove(('Alias:' + $al), $false, $true, $true)
                    }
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
                try {
                    Set-PSReadLineOption -AddToHistoryHandler {
                        param([string]$line)
                        if ([string]::IsNullOrWhiteSpace($line)) { return $false }
                        $secretRx = '(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{16,}|(?:AKIA|ASIA)[0-9A-Z]{16}|AIza[0-9A-Za-z\-_]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|glpat-[A-Za-z0-9_-]{20,}|(?i:Authorization\s*:\s*(?:Bearer|Basic)\s+\S+)|(?i:(?:-|--)(?:password|passwd|pwd|token|api[-_]?key|secret)\s+\S+)|://[^:/\s]+:[^@/\s]+@|(?i:(?:password|apikey|api[-_]?key|openrouter_api_key|secret|token)\s*[:=]\s*\S+)|(?i:ConvertTo-SecureString\s+.*-AsPlainText))'
                        return (-not [regex]::IsMatch($line, $secretRx, [System.Text.RegularExpressions.RegexOptions]::CultureInvariant))
                    } -ErrorAction Stop
                } catch { $null = $_ }

                $esc = [char]0x1b
                try {
                    Set-PSReadLineOption -Colors @{
                        Command          = "$esc[38;2;125;207;255m"
                        Parameter        = "$esc[38;2;187;154;247m"
                        Operator         = "$esc[38;2;137;221;255m"
                        Variable         = "$esc[38;2;158;206;106m"
                        String           = "$esc[38;2;224;175;104m"
                        Number           = "$esc[38;2;255;158;100m"
                        Type             = "$esc[38;2;42;195;222m"
                        Comment          = "$esc[38;2;86;95;137m"
                        Keyword          = "$esc[38;2;187;154;247m"
                        Member           = "$esc[38;2;122;162;247m"
                        Error            = "$esc[38;2;247;118;142m"
                        Default          = "$esc[38;2;192;202;245m"
                    } -ErrorAction SilentlyContinue
                } catch { $null = $_ }
                try {
                    $psrlMod = Get-Module -Name PSReadLine -ErrorAction SilentlyContinue | Select-Object -First 1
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
    $global:ArsenikOnIdleJobName = if ($idleJob) { [string]$idleJob.Name } else { $null }
}

# -- 6. Subsystem Path Resolution (Dynamic Dual-Directory Support, Global Scope)
$global:ArsenikProfileRoot = if ($PSScriptRoot -and [System.IO.Directory]::Exists([System.IO.Path]::Combine($PSScriptRoot, 'subsystems'))) {
    $PSScriptRoot
} else {
    [System.IO.Path]::Combine([Environment]::GetFolderPath('MyDocuments'), 'WindowsPowerShell')
}
$global:ArsenikSubsystemsDir = [System.IO.Path]::Combine($global:ArsenikProfileRoot, 'subsystems')

# -- 7. Hardened Lazy-Loading Engine
$global:ArsenikLoadedSubsystems = @{}
$global:ArsenikCommonValueParams = @('ErrorAction','WarningAction','InformationAction','ProgressAction','ErrorVariable','WarningVariable','InformationVariable','OutVariable','OutBuffer','PipelineVariable')
$global:ArsenikCommonSwitchParams = @('Verbose','Debug','WhatIf','Confirm')

function global:Test-ArsenikLazyStub {
    param([object]$CommandInfo)
    if ($null -eq $CommandInfo -or
        $CommandInfo.CommandType -ne [System.Management.Automation.CommandTypes]::Function -or
        $null -eq $CommandInfo.ScriptBlock) {
        return $false
    }
    return ($null -ne $CommandInfo.ScriptBlock.Ast.Find({
        param($n)
        $n -is [System.Management.Automation.Language.CommandAst] -and
        [string]::Equals($n.GetCommandName(), 'Invoke-ArsenikLazy', [StringComparison]::OrdinalIgnoreCase)
    }, $true))
}

function global:Invoke-ArsenikLazy {
    param(
        [string]$Module,
        [string]$Command,
        [object]$Arguments
    )

    if (-not $Module -or -not $Command) {
        Write-Error "Invoke-ArsenikLazy: Module ve Command parametreleri belirtilmelidir."
        return
    }

    if (-not $global:ArsenikLoadedSubsystems.ContainsKey($Module)) {
        if ($Module -cnotmatch '^[A-Za-z0-9_-]+$') {
            Write-Error ("Gecersiz alt sistem adi (yol gecisi engellendi): '$Module'")
            return
        }
        $targetScript = [System.IO.Path]::Combine($global:ArsenikSubsystemsDir, ($Module + '.ps1'))
        if ([System.IO.File]::Exists($targetScript)) {
            try {
                . $targetScript
                $global:ArsenikLoadedSubsystems[$Module] = [DateTime]::UtcNow
                Write-ArsenikTrace 'LazyLoader' ("Subsystem '$Module' successfully loaded from $targetScript")

                if ($global:ArsenikStubs -and $global:ArsenikStubs.ContainsKey($Module)) {
                    foreach ($stubName in $global:ArsenikStubs[$Module]) {
                        $targetCmd = Get-Command -Name $stubName -ErrorAction SilentlyContinue
                        if ($targetCmd -and $targetCmd.CommandType -eq [System.Management.Automation.CommandTypes]::Function -and -not (Test-ArsenikLazyStub $targetCmd)) {
                            Set-Item -Path ("Function:\global:" + $stubName) -Value $targetCmd.ScriptBlock -Force -ErrorAction SilentlyContinue -WhatIf:$false
                        } elseif ($targetCmd -and $targetCmd.CommandType -eq [System.Management.Automation.CommandTypes]::Alias) {
                            Remove-Item -Path ("Function:\global:" + $stubName) -Force -ErrorAction SilentlyContinue -WhatIf:$false
                        }
                    }
                }
            } catch {
                Write-ArsenikTrace 'LazyLoader' ("Error loading subsystem '$Module': " + $_.Exception.Message)
                Write-Error ("Arsenik alt sistemi '$Module' yuklenirken hata olustu: " + $_.Exception.Message)
                return
            }
        } else {
            Write-ArsenikTrace 'LazyLoader' ("Subsystem file not found: $targetScript")
            Write-Error ("Arsenik alt sistem dosyasi bulunamadi: $targetScript")
            return
        }
    }

    $cmdInfo = Get-Command -Name $Command -ErrorAction SilentlyContinue

    # Turkish normalization check
    if (-not $cmdInfo -or (Test-ArsenikLazyStub $cmdInfo)) {
        $norm = $Command.Replace('ı', 'i').Replace('İ', 'i').Replace('I', 'i').ToLowerInvariant()
        $norm = $norm.Replace('ç', 'c').Replace('ş', 's').Replace('ğ', 'g').Replace('ö', 'o').Replace('ü', 'u')
        if ($norm -ne $Command.ToLowerInvariant()) {
            $normCmd = Get-Command -Name $norm -ErrorAction SilentlyContinue
            if ($normCmd -and -not (Test-ArsenikLazyStub $normCmd)) {
                $cmdInfo = $normCmd
                $aliasSb = {
                    if ($MyInvocation.ExpectingInput) { $input | & $normCmd @args }
                    else { & $normCmd @args }
                }.GetNewClosure()
                Set-Item -Path ("Function:\global:" + $Command) -Value $aliasSb -Force -ErrorAction SilentlyContinue -WhatIf:$false
            }
        }
    }

    if (-not $cmdInfo) {
        Write-ArsenikTrace 'LazyLoader' ("Command '$Command' not found after loading '$Module'.")
        Write-Error ("Komut bulunamadi: '$Command'")
        return
    }

    if (Test-ArsenikLazyStub $cmdInfo) {
        Write-ArsenikTrace 'LazyLoader' ("Recursion prevented: Subsystem '$Module' failed to define command '$Command'.")
        try {
            Remove-Item -Path ("Function:\" + $Command) -Force -ErrorAction SilentlyContinue -WhatIf:$false
        } catch { $null = $_ }
        Write-Error ("Komut alt sistemde tanimlanmamis (sonsuz dongu engellendi): '$Command' in '$Module'")
        return
    }

    if ($cmdInfo.CommandType -eq [System.Management.Automation.CommandTypes]::Function -and $cmdInfo.ScriptBlock) {
        Set-Item -Path ("Function:\global:" + $Command) -Value $cmdInfo.ScriptBlock -Force -ErrorAction SilentlyContinue -WhatIf:$false
    } elseif ($cmdInfo.CommandType -eq [System.Management.Automation.CommandTypes]::Alias) {
        Remove-Item -Path ("Function:\global:" + $Command) -Force -ErrorAction SilentlyContinue -WhatIf:$false
    }

    $paramCmd = if ($cmdInfo.CommandType -eq [System.Management.Automation.CommandTypes]::Alias -and $cmdInfo.ResolvedCommand) {
        $cmdInfo.ResolvedCommand
    } else {
        $cmdInfo
    }

    # Zero-throw parameter resolver (exact -> alias -> unique prefix) avoiding ResolveParameter $Error pollution
    $resolveParamMeta = {
        param([object]$CmdInfoObj, [string]$RawName)
        if ($null -eq $CmdInfoObj -or $null -eq $CmdInfoObj.Parameters -or [string]::IsNullOrEmpty($RawName)) { return $null }
        foreach ($kv in $CmdInfoObj.Parameters.GetEnumerator()) {
            if ([string]::Equals($kv.Key, $RawName, [StringComparison]::OrdinalIgnoreCase)) { return $kv.Value }
        }
        foreach ($kv in $CmdInfoObj.Parameters.GetEnumerator()) {
            if ($kv.Value.Aliases) {
                foreach ($alName in $kv.Value.Aliases) {
                    if ([string]::Equals([string]$alName, $RawName, [StringComparison]::OrdinalIgnoreCase)) { return $kv.Value }
                }
            }
        }
        $prefixMatch = $null
        $prefixCount = 0
        foreach ($kv in $CmdInfoObj.Parameters.GetEnumerator()) {
            if ($kv.Key.StartsWith($RawName, [StringComparison]::OrdinalIgnoreCase)) {
                $prefixMatch = $kv.Value
                $prefixCount++
                if ($prefixCount -gt 1) { return $null }
            }
        }
        if ($prefixCount -eq 1) { return $prefixMatch }
        return $null
    }
    $hasCmdletBinding = ($null -ne $paramCmd -and $paramCmd.CmdletBinding -eq $true)

    # -- Fast & Robust Parameter Normalization (Dual Splatting Pattern) --
    $splatNamed = @{}
    $remArgs = [System.Collections.Generic.List[object]]::new()

    if ($Arguments -is [System.Collections.IDictionary]) {
        $splatNamed = $Arguments
    } elseif ($Arguments -is [System.Collections.IList] -and -not ($Arguments -is [string])) {
        $i = 0
        $count = $Arguments.Count
        $endOfOptions = $false
        while ($i -lt $count) {
            $item = $Arguments[$i]

            if ($endOfOptions) {
                $remArgs.Add($item)
                $i++
                continue
            }
            if ($item -is [string] -and $item -ceq '--') {
                $endOfOptions = $true
                $remArgs.Add($item)
                $i++
                continue
            }

            # Case A: Colon-suffixed parameter or switch: -Name:Value or -Switch:$val
            if ($item -is [string] -and $item.Length -ge 3 -and $item.StartsWith('-') -and $item.EndsWith(':') -and ($i + 1) -lt $count) {
                $rawName = $item.Substring(1, $item.Length - 2)
                $nextVal = $Arguments[$i + 1]

                $meta = & $resolveParamMeta $paramCmd $rawName
                $isCommonSwitch = ($hasCmdletBinding -and ($null -ne ($global:ArsenikCommonSwitchParams | Where-Object { [string]::Equals($_, $rawName, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1)))
                $isCommonValue  = ($hasCmdletBinding -and ($null -ne ($global:ArsenikCommonValueParams | Where-Object { [string]::Equals($_, $rawName, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1)))

                $paramName = if ($meta) { $meta.Name } else { $rawName }
                $isSwitch = if ($meta) {
                    $meta.ParameterType -eq [System.Management.Automation.SwitchParameter] -or $meta.ParameterType -eq [bool]
                } elseif ($isCommonSwitch) {
                    $true
                } else {
                    $false
                }

                $isBoolVal = ($nextVal -is [bool]) -or
                             (($isSwitch -or (-not $meta -and $hasCmdletBinding -and -not $isCommonValue)) -and ($nextVal -in @('True', 'False', '$true', '$false', 0, 1, '0', '1')))

                if ($isBoolVal -and ($meta -or $isCommonSwitch)) {
                    $boolVal = if ($nextVal -is [bool]) {
                        $nextVal
                    } elseif ($nextVal -in @(1, '1', 'True', '$true')) {
                        $true
                    } else {
                        $false
                    }
                    $splatNamed[$paramName] = $boolVal
                    $i += 2
                    continue
                } elseif (($meta -and -not $isSwitch) -or $isCommonValue) {
                    $splatNamed[$paramName] = $nextVal
                    $i += 2
                    continue
                }
            }

            # Case B: Standard named parameter or switch (including PS Common Parameters)
            if ($item -is [string] -and $item.Length -ge 2 -and $item.StartsWith('-') -and -not $item.EndsWith(':')) {
                $rawName = $item.Substring(1)
                $meta = & $resolveParamMeta $paramCmd $rawName

                if ($meta) {
                    if ($meta.ParameterType -eq [System.Management.Automation.SwitchParameter]) {
                        $splatNamed[$meta.Name] = $true
                        $i++
                        continue
                    } elseif (($i + 1) -lt $count) {
                        $splatNamed[$meta.Name] = $Arguments[$i + 1]
                        $i += 2
                        continue
                    }
                } elseif ($hasCmdletBinding -and ($null -ne ($global:ArsenikCommonSwitchParams | Where-Object { [string]::Equals($_, $rawName, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1))) {
                    $splatNamed[$rawName] = $true
                    $i++
                    continue
                } elseif ($hasCmdletBinding -and ($null -ne ($global:ArsenikCommonValueParams | Where-Object { [string]::Equals($_, $rawName, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1)) -and ($i + 1) -lt $count) {
                    $splatNamed[$rawName] = $Arguments[$i + 1]
                    $i += 2
                    continue
                }
            }

            # Case C: Positional or unmapped argument
            $remArgs.Add($item)
            $i++
        }
    } elseif ($null -ne $Arguments) {
        $remArgs.Add($Arguments)
    }

    $hasNamed = ($splatNamed.Count -gt 0)
    $hasRem   = ($remArgs.Count -gt 0)

    $pipedItems = $null
    $hasPipedData = $false
    if ($MyInvocation.ExpectingInput -and $null -ne $input) {
        $pipedItems = @($input)
        $hasPipedData = ($pipedItems.Count -gt 0)
    }

    if ($hasPipedData) {
        if ($hasNamed -and $hasRem) {
            $pipedItems | & $cmdInfo @splatNamed @remArgs
        } elseif ($hasNamed) {
            $pipedItems | & $cmdInfo @splatNamed
        } elseif ($hasRem) {
            $pipedItems | & $cmdInfo @remArgs
        } else {
            $pipedItems | & $cmdInfo
        }
    } else {
        if ($hasNamed -and $hasRem) {
            & $cmdInfo @splatNamed @remArgs
        } elseif ($hasNamed) {
            & $cmdInfo @splatNamed
        } elseif ($hasRem) {
            & $cmdInfo @remArgs
        } else {
            & $cmdInfo
        }
    }
}

# -- 8. Complete In-Memory Proxy Stub Registration
$global:ArsenikStubs = @{
    'core'     = @(
        'which', 'touch', 'grep', 'Format-KaanProfileSize', 'venv', 'arsenik-doktor',
        'profil-bench', 'env-bul', 'git-ozet', 'zd', 'dosya-hash',
        'gs', 'ga', 'gcommit', 'gp', 'gl', 'gd', 'gb', 'gco', 'gundo',
        'Get-KaanProfileRoot', 'Get-KaanUtilRoot', 'Test-KaanProfileElevated', 'Import-KaanProfileFunction', 'Get-KaanProfileShellFolder'
    )
    'system'   = @(
        'durum', 'uptime', 'admin', 'sudo', 'yukselt',
        'guncelle', 'guncelle-tam', 'guncelle-sistem', 'guncelle-full', 'cliguncelle', 'cli-guncelle',
        'donanim-guncelle', 'driver-liste', 'driverguncelle', 'sistem-saglik', 'otokapat', 'iptalkapat', 'temizle', 'wau'
    )
    'network'  = @(
        'bufferbloat', 'hiz-capraz', 'hiz-profil', 'speedtest', 'librespeed', 'pingzero',
        'fast', 'dnstest', 'dnsleak', 'nextdns-durum', 'flushdns',
        'ports', 'killport', 'findport',
        'myip',
        'waveform',
        'dpi', 'dpi-durum', 'sansur-tara', 'dpi-tara', 'dpi-baslat', 'dpi-durdur'
    )
    'tools'    = @('arsenik-eklenti', 'Get-ArsenikLocalPlugin', 'Test-ArsenikLocalPlugin', 'Invoke-ArsenikLocalPluginLoad')
    'help'     = @('yardim')
}
$script:stubs = $global:ArsenikStubs
$stubs = $global:ArsenikStubs

function global:which { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'which' $args } else { Invoke-ArsenikLazy 'core' 'which' $args } }
function global:touch { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'touch' $args } else { Invoke-ArsenikLazy 'core' 'touch' $args } }
function global:grep { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'grep' $args } else { Invoke-ArsenikLazy 'core' 'grep' $args } }
function global:Format-KaanProfileSize { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'Format-KaanProfileSize' $args } else { Invoke-ArsenikLazy 'core' 'Format-KaanProfileSize' $args } }
function global:venv { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'venv' $args } else { Invoke-ArsenikLazy 'core' 'venv' $args } }
function global:arsenik-doktor { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'arsenik-doktor' $args } else { Invoke-ArsenikLazy 'core' 'arsenik-doktor' $args } }
function global:profil-bench { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'profil-bench' $args } else { Invoke-ArsenikLazy 'core' 'profil-bench' $args } }
function global:env-bul { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'env-bul' $args } else { Invoke-ArsenikLazy 'core' 'env-bul' $args } }
function global:git-ozet { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'git-ozet' $args } else { Invoke-ArsenikLazy 'core' 'git-ozet' $args } }
function global:zd { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'zd' $args } else { Invoke-ArsenikLazy 'core' 'zd' $args } }
function global:dosya-hash { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'dosya-hash' $args } else { Invoke-ArsenikLazy 'core' 'dosya-hash' $args } }
function global:gs { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'gs' $args } else { Invoke-ArsenikLazy 'core' 'gs' $args } }
function global:ga { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'ga' $args } else { Invoke-ArsenikLazy 'core' 'ga' $args } }
function global:gcommit { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'gcommit' $args } else { Invoke-ArsenikLazy 'core' 'gcommit' $args } }
function global:gp { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'gp' $args } else { Invoke-ArsenikLazy 'core' 'gp' $args } }
function global:gl { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'gl' $args } else { Invoke-ArsenikLazy 'core' 'gl' $args } }
function global:gd { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'gd' $args } else { Invoke-ArsenikLazy 'core' 'gd' $args } }
function global:gb { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'gb' $args } else { Invoke-ArsenikLazy 'core' 'gb' $args } }
function global:gco { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'gco' $args } else { Invoke-ArsenikLazy 'core' 'gco' $args } }
function global:gundo { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'gundo' $args } else { Invoke-ArsenikLazy 'core' 'gundo' $args } }
function global:Get-KaanProfileRoot { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'Get-KaanProfileRoot' $args } else { Invoke-ArsenikLazy 'core' 'Get-KaanProfileRoot' $args } }
function global:Get-KaanUtilRoot { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'Get-KaanUtilRoot' $args } else { Invoke-ArsenikLazy 'core' 'Get-KaanUtilRoot' $args } }
function global:Test-KaanProfileElevated { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'Test-KaanProfileElevated' $args } else { Invoke-ArsenikLazy 'core' 'Test-KaanProfileElevated' $args } }
function global:Import-KaanProfileFunction { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'Import-KaanProfileFunction' $args } else { Invoke-ArsenikLazy 'core' 'Import-KaanProfileFunction' $args } }
function global:Get-KaanProfileShellFolder { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'core' 'Get-KaanProfileShellFolder' $args } else { Invoke-ArsenikLazy 'core' 'Get-KaanProfileShellFolder' $args } }
function global:durum { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'durum' $args } else { Invoke-ArsenikLazy 'system' 'durum' $args } }
function global:uptime { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'uptime' $args } else { Invoke-ArsenikLazy 'system' 'uptime' $args } }
function global:admin { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'admin' $args } else { Invoke-ArsenikLazy 'system' 'admin' $args } }
function global:sudo { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'sudo' $args } else { Invoke-ArsenikLazy 'system' 'sudo' $args } }
function global:yukselt { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'yukselt' $args } else { Invoke-ArsenikLazy 'system' 'yukselt' $args } }
function global:guncelle { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'guncelle' $args } else { Invoke-ArsenikLazy 'system' 'guncelle' $args } }
function global:guncelle-tam { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'guncelle-tam' $args } else { Invoke-ArsenikLazy 'system' 'guncelle-tam' $args } }
function global:guncelle-sistem { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'guncelle-sistem' $args } else { Invoke-ArsenikLazy 'system' 'guncelle-sistem' $args } }
function global:guncelle-full { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'guncelle-full' $args } else { Invoke-ArsenikLazy 'system' 'guncelle-full' $args } }
function global:cliguncelle { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'cliguncelle' $args } else { Invoke-ArsenikLazy 'system' 'cliguncelle' $args } }
function global:cli-guncelle { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'cli-guncelle' $args } else { Invoke-ArsenikLazy 'system' 'cli-guncelle' $args } }
function global:donanim-guncelle { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'donanim-guncelle' $args } else { Invoke-ArsenikLazy 'system' 'donanim-guncelle' $args } }
function global:driver-liste { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'driver-liste' $args } else { Invoke-ArsenikLazy 'system' 'driver-liste' $args } }
function global:driverguncelle { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'driverguncelle' $args } else { Invoke-ArsenikLazy 'system' 'driverguncelle' $args } }
function global:sistem-saglik { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'sistem-saglik' $args } else { Invoke-ArsenikLazy 'system' 'sistem-saglik' $args } }
function global:otokapat { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'otokapat' $args } else { Invoke-ArsenikLazy 'system' 'otokapat' $args } }
function global:iptalkapat { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'iptalkapat' $args } else { Invoke-ArsenikLazy 'system' 'iptalkapat' $args } }
function global:temizle { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'temizle' $args } else { Invoke-ArsenikLazy 'system' 'temizle' $args } }
function global:wau { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'system' 'wau' $args } else { Invoke-ArsenikLazy 'system' 'wau' $args } }
function global:bufferbloat { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'bufferbloat' $args } else { Invoke-ArsenikLazy 'network' 'bufferbloat' $args } }
function global:hiz-capraz { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'hiz-capraz' $args } else { Invoke-ArsenikLazy 'network' 'hiz-capraz' $args } }
function global:hiz-profil { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'hiz-profil' $args } else { Invoke-ArsenikLazy 'network' 'hiz-profil' $args } }
function global:speedtest { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'speedtest' $args } else { Invoke-ArsenikLazy 'network' 'speedtest' $args } }
function global:librespeed { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'librespeed' $args } else { Invoke-ArsenikLazy 'network' 'librespeed' $args } }
function global:pingzero { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'pingzero' $args } else { Invoke-ArsenikLazy 'network' 'pingzero' $args } }
function global:fast { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'fast' $args } else { Invoke-ArsenikLazy 'network' 'fast' $args } }
function global:dnstest { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'dnstest' $args } else { Invoke-ArsenikLazy 'network' 'dnstest' $args } }
function global:dnsleak { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'dnsleak' $args } else { Invoke-ArsenikLazy 'network' 'dnsleak' $args } }
function global:nextdns-durum { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'nextdns-durum' $args } else { Invoke-ArsenikLazy 'network' 'nextdns-durum' $args } }
function global:flushdns { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'flushdns' $args } else { Invoke-ArsenikLazy 'network' 'flushdns' $args } }
function global:ports { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'ports' $args } else { Invoke-ArsenikLazy 'network' 'ports' $args } }
function global:killport { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'killport' $args } else { Invoke-ArsenikLazy 'network' 'killport' $args } }
function global:findport { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'findport' $args } else { Invoke-ArsenikLazy 'network' 'findport' $args } }
function global:myip { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'myip' $args } else { Invoke-ArsenikLazy 'network' 'myip' $args } }
function global:waveform { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'waveform' $args } else { Invoke-ArsenikLazy 'network' 'waveform' $args } }
function global:dpi { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'dpi' $args } else { Invoke-ArsenikLazy 'network' 'dpi' $args } }
function global:dpi-durum { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'dpi-durum' $args } else { Invoke-ArsenikLazy 'network' 'dpi-durum' $args } }
function global:sansur-tara { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'sansur-tara' $args } else { Invoke-ArsenikLazy 'network' 'sansur-tara' $args } }
function global:dpi-tara { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'dpi-tara' $args } else { Invoke-ArsenikLazy 'network' 'dpi-tara' $args } }
function global:dpi-baslat { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'dpi-baslat' $args } else { Invoke-ArsenikLazy 'network' 'dpi-baslat' $args } }
function global:dpi-durdur { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'network' 'dpi-durdur' $args } else { Invoke-ArsenikLazy 'network' 'dpi-durdur' $args } }
function global:arsenik-eklenti { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'tools' 'arsenik-eklenti' $args } else { Invoke-ArsenikLazy 'tools' 'arsenik-eklenti' $args } }
function global:Get-ArsenikLocalPlugin { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'tools' 'Get-ArsenikLocalPlugin' $args } else { Invoke-ArsenikLazy 'tools' 'Get-ArsenikLocalPlugin' $args } }
function global:Test-ArsenikLocalPlugin { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'tools' 'Test-ArsenikLocalPlugin' $args } else { Invoke-ArsenikLazy 'tools' 'Test-ArsenikLocalPlugin' $args } }
function global:Invoke-ArsenikLocalPluginLoad { if ($MyInvocation.ExpectingInput) { $input | Invoke-ArsenikLazy 'tools' 'Invoke-ArsenikLocalPluginLoad' $args } else { Invoke-ArsenikLazy 'tools' 'Invoke-ArsenikLocalPluginLoad' $args } }

# Fast Global Aliases for Turkish-char / Hyphen Variants (Zero Function Parse Overhead)
    # Synchronous Alias Collision Purge (ensures gp/gl work even in redirected/non-interactive shells)
    $syncAliasesToRemove = if ($PSVersionTable.PSVersion.Major -le 5) { @('curl', 'wget', 'gp', 'gl') } else { @('gp', 'gl') }
    foreach ($sal in $syncAliasesToRemove) {
        try {
            if ($null -ne $ExecutionContext.SessionState.InvokeCommand.GetCommand($sal, [System.Management.Automation.CommandTypes]::Alias)) {
                $ExecutionContext.InvokeProvider.Item.Remove(('Alias:' + $sal), $false, $true, $true)
            }
        } catch { $null = $_ }
    }
    $script:arsenikAliases = @{
    'güncelle'         = 'guncelle'
    '-guncelle'        = 'guncelle'
    'güncelle-tam'     = 'guncelle-tam'
    'güncelle-sistem'  = 'guncelle-sistem'
    'güncelle-full'    = 'guncelle-full'
    'cligüncelle'      = 'cliguncelle'
    'donanım-güncelle' = 'donanim-guncelle'
    '-hiz-capraz'      = 'hiz-capraz'
    'hizcapraz'        = 'hiz-capraz'
    'dns-test'         = 'dnstest'
    'dns'              = 'dnsleak'
    'dnsleaktest'      = 'dnsleak'
    'dns-temizle'      = 'flushdns'
    'portlar'          = 'ports'
    'acik-portlar'     = 'ports'
    'suphe'            = 'ports'
    'benim-ip'         = 'myip'
    'waveform-cli'     = 'waveform'
    'waveform-test'    = 'waveform'
    'su'               = 'admin'
    'profil-saglik'    = 'arsenik-doktor'
    'profil-duzenle'   = 'ep'
    'sha256'           = 'dosya-hash'
}
foreach ($ak in $script:arsenikAliases.Keys) {
    $null = $ExecutionContext.InvokeProvider.Item.Set(('Alias:' + $ak), $script:arsenikAliases[$ak])
}

# -- 9. Arsenik Night TrueColor 2-Line HUD Prompt & Zero-Process Git Reader
$global:ArsenikIsAdmin = $null
$global:ArsenikLastHistId = -1

function global:Get-ArsenikGitBranch {
    $location = $ExecutionContext.SessionState.Path.CurrentLocation
    if ($location.Provider.Name -ne 'FileSystem') { return $null }

    $curr = $location.Path
    $gitPath = $null

    while ($curr) {
        $candidate = [System.IO.Path]::Combine($curr, '.git')
        if ([System.IO.Directory]::Exists($candidate)) {
            $gitPath = $candidate
            break
        } elseif ([System.IO.File]::Exists($candidate)) {
            try {
                $line = [System.IO.File]::ReadAllText($candidate).Trim()
                if ($line -match '^gitdir:\s*(.+)$') {
                    $rawDir = $matches[1].Trim()
                    $gitPath = if ([System.IO.Path]::IsPathRooted($rawDir)) {
                        $rawDir
                    } else {
                        [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($curr, $rawDir))
                    }
                    if ([System.IO.Directory]::Exists($gitPath)) { break }
                }
            } catch { $null = $_ }
            $gitPath = $candidate
            break
        }
        $parent = [System.IO.Path]::GetDirectoryName($curr)
        if ($parent -eq $curr -or [string]::IsNullOrEmpty($parent)) { break }
        $curr = $parent
    }

    if (-not $gitPath) { return $null }

    if ([System.IO.Directory]::Exists($gitPath)) {
        $headFile = [System.IO.Path]::Combine($gitPath, 'HEAD')
        if ([System.IO.File]::Exists($headFile)) {
            try {
                $head = [System.IO.File]::ReadAllText($headFile).Trim()
                $branchName = $null
                if ($head -match '^ref:\s*refs/heads/(.+)$') {
                    $branchName = $matches[1].Trim()
                } elseif ($head -match '^ref:\s*refs/tags/(.+)$') {
                    $branchName = 'tag:' + $matches[1].Trim()
                } elseif ($head -match '^ref:\s*(.+)$') {
                    $branchName = $matches[1].Trim()
                } elseif ($head -cmatch '^[0-9a-fA-F]{7,40}$') {
                    $branchName = $head.Substring(0, 7)
                }
                if ($branchName) {
                    $gitState = ''
                    if ([System.IO.File]::Exists([System.IO.Path]::Combine($gitPath, 'MERGE_HEAD'))) {
                        $gitState = '|MERGING'
                    } elseif ([System.IO.Directory]::Exists([System.IO.Path]::Combine($gitPath, 'rebase-merge')) -or [System.IO.Directory]::Exists([System.IO.Path]::Combine($gitPath, 'rebase-apply'))) {
                        $gitState = '|REBASING'
                    } elseif ([System.IO.File]::Exists([System.IO.Path]::Combine($gitPath, 'CHERRY_PICK_HEAD'))) {
                        $gitState = '|CHERRY'
                    }
                    return "$branchName$gitState"
                }
            } catch { $null = $_ }
        }
    }

    $hadLastExit = Test-Path -LiteralPath 'Variable:\global:LASTEXITCODE'
    $savedLastExit = if ($hadLastExit) { $global:LASTEXITCODE } else { $null }
    $prevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $branch = & git rev-parse --abbrev-ref HEAD 2>$null
        if ($LASTEXITCODE -eq 0 -and $branch -and $branch -ne 'HEAD') { return $branch.Trim() }
        if ($LASTEXITCODE -eq 0 -and $branch -eq 'HEAD') {
            $shortSha = & git rev-parse --short HEAD 2>$null
            if ($LASTEXITCODE -eq 0 -and $shortSha) { return $shortSha.Trim() }
        }
    } catch {
        $null = $_
    } finally {
        $ErrorActionPreference = $prevEap
        if ($hadLastExit) {
            $global:LASTEXITCODE = $savedLastExit
        } else {
            Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue
        }
    }

    return $null
}

function global:prompt {
    $lastSuccess = $?
    $hadLastExit = Test-Path -LiteralPath 'Variable:\global:LASTEXITCODE'
    $lastExit = if ($hadLastExit) { $global:LASTEXITCODE } else { $null }
    $curErrRef = if ($Error.Count -gt 0) { $Error[0] } else { $null }
    $prevErrRef = if (Test-Path -LiteralPath 'Variable:\global:ArsenikLastErrorRef') { $global:ArsenikLastErrorRef } else { $null }
    $isNewCmdletErr = ($null -ne $curErrRef -and -not [object]::ReferenceEquals($curErrRef, $prevErrRef) -and $curErrRef.FullyQualifiedErrorId -ne 'NativeCommandExit')
    $global:ArsenikLastErrorRef = $curErrRef
    if (-not (Test-Path -LiteralPath 'Variable:\global:ArsenikLastHistId')) { $global:ArsenikLastHistId = -1 }
    if (-not (Test-Path -LiteralPath 'Variable:\global:ArsenikIsAdmin')) { $global:ArsenikIsAdmin = $null }

    if ($null -eq $global:ArsenikIsAdmin) {
        $global:ArsenikIsAdmin = try {
            $currentIdentity = [Security.Principal.WindowsIdentity]::GetCurrent()
            try {
                ([Security.Principal.WindowsPrincipal]$currentIdentity).IsInRole(
                    [Security.Principal.WindowsBuiltInRole]::Administrator
                )
            } finally {
                if ($currentIdentity) { $currentIdentity.Dispose() }
            }
        } catch { $false }
    }

    $e = [char]0x1b
    $cReset  = "$e[0m"
    $cBold   = "$e[1m"
    $cCyan   = "$e[38;2;125;207;255m"
    $cPurple = "$e[38;2;187;154;247m"
    $cGreen  = "$e[38;2;158;206;106m"
    $cAmber  = "$e[38;2;224;175;104m"
    $cRed    = "$e[38;2;247;118;142m"

    $sChevron   = [char]0x276F # ❯
    $sBullet    = [char]0x2022 # •

    $loc = $ExecutionContext.SessionState.Path.CurrentLocation.Path
    $homeNorm = $HOME.TrimEnd('\')
    $displayPath = if ($loc.Equals($homeNorm, [System.StringComparison]::OrdinalIgnoreCase)) {
        '~'
    } elseif ($loc.StartsWith($homeNorm + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
        '~' + ($loc.Substring($homeNorm.Length) -replace '\\', '/')
    } else {
        $loc -replace '\\', '/'
    }

    # Smart path compaction for deep paths (> 4 segments)
    $pathParts = $displayPath.Split('/', [System.StringSplitOptions]::RemoveEmptyEntries)
    if ($pathParts.Length -gt 4) {
        $compactPath = $pathParts[0] + '/.../' + $pathParts[$pathParts.Length - 2] + '/' + $pathParts[$pathParts.Length - 1]
    } else {
        $compactPath = $displayPath
    }

    try {
        $newTitle = if ($global:ArsenikIsAdmin) { "Arsenik [ADMIN] $sBullet $displayPath" } else { "Arsenik $sBullet $displayPath" }
        if ($Host.UI.RawUI.WindowTitle -ne $newTitle) {
            $Host.UI.RawUI.WindowTitle = $newTitle
        }
    } catch { $null = $_ }

    # Last command duration (only when a new history item ran)
    $durSegment = ''
    try {
        $lastHist = Get-History -Count 1 -ErrorAction SilentlyContinue
        if ($lastHist -and $lastHist.Id -ne $global:ArsenikLastHistId) {
            $global:ArsenikLastHistId = $lastHist.Id
            if ($lastHist.EndExecutionTime -gt $lastHist.StartExecutionTime) {
                $ms = ($lastHist.EndExecutionTime - $lastHist.StartExecutionTime).TotalMilliseconds
                if ($ms -ge 60000) {
                    $durSegment = "  $cAmber" + ('{0:N1}m' -f ($ms / 60000.0)) + $cReset
                } elseif ($ms -ge 1000) {
                    $durSegment = "  $cAmber" + ('{0:N1}s' -f ($ms / 1000.0)) + $cReset
                } elseif ($ms -ge 100) {
                    $durSegment = "  $cAmber" + ('{0:N0}ms' -f $ms) + $cReset
                }
            }
        }
    } catch { $null = $_ }

    # Python Virtual Environment badge
    $venvName = $null
    if ($env:VIRTUAL_ENV) {
        $venvName = Split-Path -Leaf $env:VIRTUAL_ENV
    } elseif ($env:CONDA_DEFAULT_ENV -and $env:CONDA_DEFAULT_ENV -ne 'base') {
        $venvName = $env:CONDA_DEFAULT_ENV
    }
    $venvSegment = if ($venvName) { "  $cGreen($venvName)$cReset" } else { '' }

    $adminBadge = if ($global:ArsenikIsAdmin) { "$cRed$cBold[ADMIN]$cReset " } else { '' }
    $gitBranch  = Get-ArsenikGitBranch
    $gitSegment = if ($gitBranch) { " $cPurple($gitBranch)$cReset" } else { '' }

    $statusChevron = if ($lastSuccess) {
        "$cGreen$cBold$sChevron$cReset"
    } else {
        $exitHint = if (-not $isNewCmdletErr -and $null -ne $lastExit -and $lastExit -ne 0) { "[$lastExit] " } else { '[!] ' }
        "$cRed$cBold$exitHint$sChevron$cReset"
    }

    $oscCwd = ''
    if ($env:WT_SESSION -and -not [Console]::IsOutputRedirected -and $ExecutionContext.SessionState.Path.CurrentLocation.Provider.Name -eq 'FileSystem') {
        $oscCwd = "$e]9;9;$loc$e\"
    }
    if ($hadLastExit) { $global:LASTEXITCODE = $lastExit }
    return "$oscCwd$adminBadge$cCyan$cBold$compactPath$cReset$gitSegment$venvSegment$durSegment $statusChevron "
}

# -- 10. Interactive Categorized Help HUD (Delegated to help subsystem)
function global:yardim {
    [CmdletBinding()]
    param(
        [ArgumentCompleter({
            param($commandName, $parameterName, $wordToComplete)
            $null = $commandName, $parameterName
            @('sistem', 'bakim', 'ag', 'baglanti', 'arac', 'pratik', 'git', 'hepsi') |
                Where-Object { $_ -like "$wordToComplete*" }
        })]
        [Parameter(Position = 0)]
        [string]$Kategori
    )
    Invoke-ArsenikLazy -Module 'help' -Command 'yardim' -Arguments $PSBoundParameters
}

# -- 11. CommandNotFoundAction (Turkish Character & Hyphen Auto-Resolution)
$script:InCommandLookup = $false
$ExecutionContext.InvokeCommand.CommandNotFoundAction = {
    param([string]$commandName, [System.Management.Automation.CommandLookupEventArgs]$commandLookupEventArgs)
    if ($script:InCommandLookup -or [string]::IsNullOrWhiteSpace($commandName)) { return }
    if (-not $commandName.StartsWith('-') -and $commandName -notmatch '[çşğöüıİÇŞĞÖÜ]') { return }
    $script:InCommandLookup = $true
    try {
        $stripped = ($commandName -replace '^-+', '').Trim()
        $norm = $stripped.Replace('ı', 'i').Replace('İ', 'i').Replace('I', 'i').ToLowerInvariant()
        $norm = $norm.Replace('ç', 'c').Replace('ş', 's').Replace('ğ', 'g').Replace('ö', 'o').Replace('ü', 'u')
        $cmdTypes = [System.Management.Automation.CommandTypes]::Function -bor [System.Management.Automation.CommandTypes]::Alias
        $cmd = $ExecutionContext.SessionState.InvokeCommand.GetCommand($norm, $cmdTypes)
        if (-not $cmd) { $cmd = $ExecutionContext.SessionState.InvokeCommand.GetCommand($stripped, $cmdTypes) }
        if ($cmd) { $commandLookupEventArgs.Command = $cmd; $commandLookupEventArgs.StopSearch = $true }
    } finally { $script:InCommandLookup = $false }
}

# -- 12. Profile Self-Reload Utility (Clean Event & Subsystem Reset)
function global:reload-profile {
    $arsenikIdleName = Get-Variable -Name 'ArsenikOnIdleJobName' -Scope Global -ValueOnly -ErrorAction SilentlyContinue
    if (-not [string]::IsNullOrWhiteSpace($arsenikIdleName)) {
        Get-EventSubscriber -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.SourceIdentifier -eq 'PowerShell.OnIdle' -and $_.Action -and [string]$_.Action.Name -eq $arsenikIdleName } |
            Unregister-Event -Force -ErrorAction SilentlyContinue
        $global:ArsenikOnIdleJobName = $null
    }

    $global:ArsenikProfileLoaded = $false
    $global:ArsenikUiLoaded = $false
    $global:ArsenikIsAdmin = $null
    $global:ArsenikLastHistId = -1
    $global:ArsenikFzfExe = $null
    $script:ArsenikChromeExe = $null
    $script:ArsenikEzaExe = $null
    $script:ArsenikEzaChecked = $false
    $script:ArsenikBatExe = $null
    $script:ArsenikBatChecked = $false
    $script:ArsenikFdExe = $null
    $script:ArsenikFdChecked = $false
    if ($global:ArsenikLoadedSubsystems) { $global:ArsenikLoadedSubsystems.Clear() }

    $profDir = if ($global:ArsenikProfileRoot) { $global:ArsenikProfileRoot } elseif (-not [string]::IsNullOrWhiteSpace($PROFILE)) { Split-Path -Parent $PROFILE } else { $null }
    if ($profDir) {
        $envSync = Join-Path $profDir 'profile.ps1'
        if ([System.IO.File]::Exists($envSync)) { . $envSync }
    }
    if (Test-Path 'Function:\Sync-ArsenikUserEnv') { Sync-ArsenikUserEnv }
    $reloadTarget = if (-not [string]::IsNullOrWhiteSpace($PROFILE) -and [System.IO.File]::Exists($PROFILE)) {
        $PROFILE
    } elseif ($profDir -and [System.IO.File]::Exists((Join-Path $profDir 'Microsoft.PowerShell_profile.ps1'))) {
        Join-Path $profDir 'Microsoft.PowerShell_profile.ps1'
    } else {
        $null
    }
    if ($reloadTarget) {
        . $reloadTarget
        Write-Host '  [OK] Arsenik profili, env degiskenleri ve alt sistemler yeniden yuklendi.' -ForegroundColor Green
    } else {
        Write-Warning 'reload-profile: Yuklenecek profil dosyasi bulunamadi.'
    }
}
