# ==============================================================================
#  ARSENIK CLI - SYSTEM / CLI TOOL UPDATER
# ==============================================================================

# ==============================================================================
#  CLI PROCESS RUNNER & DIAGNOSTICS HELPER
# ==============================================================================
function script:Format-ArsenikCmdExeArgument {
    param(
        [string]$Value,
        [switch]$IsFilePath
    )
    if ($null -eq $Value) { return '""' }
    if ($IsFilePath) {
        if ($Value -match '[\r\n\0"%&|<>^!]') { throw 'Gecersiz cmd.exe karakteri iceren dosya yolu reddedildi.' }
        if ($Value -match '[\s()]') { return ('"' + $Value + '"') }
        return $Value
    }
    if ($Value -match '[\r\n\0"%&|<>^()!]') { throw 'Gecersiz cmd.exe metakarakteri iceren arguman reddedildi.' }
    if ($Value -match '\s') { return ('"' + $Value + '"') }
    return $Value
}

function global:Invoke-ArsenikCliProcess {
    [CmdletBinding()]
    param(
        [string]$FilePath,
        [string[]]$ArgumentList,
        [int]$TimeoutSeconds = 180
    )
    $pinfo = New-Object System.Diagnostics.ProcessStartInfo
    $ext = [System.IO.Path]::GetExtension($FilePath)
    if ($ext -in @('.cmd', '.bat')) {
        $sysCmdExe = Join-Path $env:SystemRoot 'System32\cmd.exe'
        $pinfo.FileName = $sysCmdExe
        $safeTarget = Format-ArsenikCmdExeArgument -Value $FilePath -IsFilePath
        $safeArgs = @($ArgumentList | ForEach-Object { Format-ArsenikCmdExeArgument -Value $_ }) -join ' '
        $pinfo.Arguments = "/d /v:off /s /c `"call $safeTarget $safeArgs`""
    } else {
        $pinfo.FileName = $FilePath
        $pinfo.Arguments = (($ArgumentList | ForEach-Object { Format-ArsenikCliArgument -Value $_ }) -join ' ')
    }
    $pinfo.RedirectStandardOutput = $true
    $pinfo.RedirectStandardError = $true
    $pinfo.UseShellExecute = $false
    $pinfo.CreateNoWindow = $true
    $pinfo.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $pinfo.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)

    $proc = [System.Diagnostics.Process]::Start($pinfo)
    $timedOut = $false
    $exitCode = -1
    $outText = ''
    $errText = ''

    try {
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()

        if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) {
            $timedOut = $true
            try {
                $tkExe = Join-Path $env:SystemRoot 'System32\taskkill.exe'
                & $tkExe /T /F /PID $proc.Id 2>$null | Out-Null
            } catch { $null = $_ }
            try {
                if (-not $proc.HasExited) { $proc.Kill() }
            } catch { $null = $_ }
        } else {
            $exitCode = $proc.ExitCode
        }

        if ($timedOut) {
            $outText = try { if ($outTask.Wait(400)) { $outTask.Result } else { '' } } catch { '' }
            $errText = try { if ($errTask.Wait(400)) { $errTask.Result } else { '' } } catch { '' }
        } else {
            $outText = try { $outTask.GetAwaiter().GetResult() } catch { '' }
            $errText = try { $errTask.GetAwaiter().GetResult() } catch { '' }
        }
    } finally {
        if ($proc) { $proc.Dispose() }
    }

    $combinedLog = ($outText + "`n" + $errText).Trim()
    $cleanDiagLog = Remove-ArsenikAnsiAndSpinner -Text $combinedLog

    $diag = 'Basarili'
    if ($timedOut) {
        $diag = "Network / API Timeout (Surec ${TimeoutSeconds}s icinde tamamlanamadi)"
    } elseif ($exitCode -ne 0) {
        if ($cleanDiagLog -match '(?i)EACCES|EPERM|Access is denied|PermissionError|requires administrative|yetki' -or $exitCode -in @(5, 740)) {
            $diag = 'Elevation Required (UAC)'
        } elseif ($cleanDiagLog -match '(?i)EBUSY|used by another process|os error 32|locked|kilitli|in use') {
            $diag = 'Process Locked / In Use'
        } elseif ($cleanDiagLog -match '(?i)ETIMEDOUT|ECONNREFUSED|timeout|timed out|Connection reset|WebException') {
            $diag = 'Network / API Timeout'
        } else {
            $diag = "Exit Code: $exitCode"
        }
    }

    return [PSCustomObject]@{
        ExitCode    = $exitCode
        TimedOut    = $timedOut
        Output      = $outText
        Error       = $errText
        CombinedLog = $combinedLog
        Diagnostic  = $diag
    }
}

function global:Invoke-ArsenikDeElevatedCliProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        [string[]]$ArgumentList = @(),
        [int]$TimeoutSeconds = 180
    )

    $runId = [Guid]::NewGuid().ToString('N')
    $tempRoot = if (-not [string]::IsNullOrWhiteSpace($env:TEMP)) { $env:TEMP } else { [System.IO.Path]::GetTempPath() }
    $cmdFile  = Join-Path $tempRoot "arsenik_de_${runId}.cmd"
    $outFile  = Join-Path $tempRoot "arsenik_de_${runId}.out"
    $errFile  = Join-Path $tempRoot "arsenik_de_${runId}.err"
    $doneTmp  = Join-Path $tempRoot "arsenik_de_${runId}.done.tmp"
    $doneFile = Join-Path $tempRoot "arsenik_de_${runId}.done"

    $escapeBatchArg = {
        param([string]$Val)
        $crt = Format-ArsenikCliArgument -Value $Val
        if ($crt -notmatch '^"' -and $crt -match '[&|<>^()%!]') {
            $crt = '"' + $crt + '"'
        }
        return $crt.Replace('%', '%%')
    }

    $hasComplexQuotes = ($FilePath.Contains('"') -or $FilePath.Contains("`n") -or $FilePath.Contains("`r"))
    if (-not $hasComplexQuotes) {
        foreach ($a in @($ArgumentList)) {
            if ($null -ne $a -and ($a.Contains('"') -or $a.Contains("`n") -or $a.Contains("`r"))) {
                $hasComplexQuotes = $true
                break
            }
        }
    }

    if ($hasComplexQuotes) {
        $psHost = (Get-Process -Id $PID).Path
        if (-not $psHost -or [System.IO.Path]::GetFileName($psHost) -notin @('pwsh.exe', 'powershell.exe')) {
            $psHost = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
        }
        $payloadObj = [PSCustomObject]@{ FilePath = $FilePath; ArgumentList = @($ArgumentList) } | ConvertTo-Json -Compress -Depth 4
        $payloadB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($payloadObj))
        $psScript = '$p = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(''' + $payloadB64 + ''')) | ConvertFrom-Json; $a = @($p.ArgumentList); & $p.FilePath @a; exit $LASTEXITCODE'
        $encCmd = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($psScript))
        $invLine = ('"{0}" -NoLogo -NoProfile -NonInteractive -EncodedCommand {1}' -f $psHost.Replace('%', '%%'), $encCmd)
    } else {
        $exePart = & $escapeBatchArg $FilePath
        $argParts = @($ArgumentList | ForEach-Object { & $escapeBatchArg ([string]$_) })
        $isBatchTarget = ([string]::Equals([System.IO.Path]::GetExtension($FilePath), '.cmd', [StringComparison]::OrdinalIgnoreCase) -or [string]::Equals([System.IO.Path]::GetExtension($FilePath), '.bat', [StringComparison]::OrdinalIgnoreCase))
        $coreInv = if ($argParts.Count -gt 0) { $exePart + ' ' + ($argParts -join ' ') } else { $exePart }
        $invLine = if ($isBatchTarget) { 'call ' + $coreInv } else { $coreInv }
    }

    $outEsc = $outFile.Replace('%', '%%')
    $errEsc = $errFile.Replace('%', '%%')
    $doneTmpEsc = $doneTmp.Replace('%', '%%')
    $doneEsc = $doneFile.Replace('%', '%%')

    $cmdLines = @(
        '@echo off'
        'setlocal DisableDelayedExpansion'
        'chcp 65001 >nul'
        ('{0} > "{1}" 2> "{2}"' -f $invLine, $outEsc, $errEsc)
        ('(echo %ERRORLEVEL%)> "{0}"' -f $doneTmpEsc)
        ('move /y "{0}" "{1}" >nul' -f $doneTmpEsc, $doneEsc)
    )
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($cmdFile, (($cmdLines -join "`r`n") + "`r`n"), $utf8NoBom)

    if (-not ('ArsenikDeElevateTokenLauncher' -as [type])) {
        $deElevTypeDef = @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;

public static class ArsenikDeElevateTokenLauncher {
    [StructLayout(LayoutKind.Sequential)]
    private struct STARTUPINFO {
        public int cb;
        public string lpReserved;
        public string lpDesktop;
        public string lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct PROCESS_INFORMATION {
        public IntPtr hProcess, hThread;
        public int dwProcessId, dwThreadId;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, int dwProcessId);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool OpenProcessToken(IntPtr ProcessHandle, uint DesiredAccess, out IntPtr TokenHandle);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool GetTokenInformation(IntPtr TokenHandle, int TokenInformationClass, out int TokenInformation, int TokenInformationLength, out int ReturnLength);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool DuplicateTokenEx(IntPtr hExistingToken, uint dwDesiredAccess, IntPtr lpTokenAttributes, int ImpersonationLevel, int TokenType, out IntPtr phNewToken);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CreateProcessWithTokenW(IntPtr hToken, int dwLogonFlags, string lpApplicationName, string lpCommandLine, int dwCreationFlags, IntPtr lpEnvironment, string lpCurrentDirectory, ref STARTUPINFO lpStartupInfo, out PROCESS_INFORMATION lpProcessInformation);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);

    public static int StartWithExplorerToken(string commandLine) {
        Process[] procs = Process.GetProcessesByName("explorer");
        if (procs == null || procs.Length == 0) {
            throw new InvalidOperationException("No active explorer.exe process found.");
        }
        int mySession;
        using (Process self = Process.GetCurrentProcess()) {
            mySession = self.SessionId;
        }
        Process exp = null;
        try {
            foreach (Process p in procs) {
                if (p.SessionId == mySession) {
                    exp = p;
                    break;
                }
            }
            if (exp == null) {
                throw new InvalidOperationException("No active explorer.exe process found in current session.");
            }
        } catch {
            foreach (Process p in procs) { p.Dispose(); }
            throw;
        }

        IntPtr hProc = IntPtr.Zero;
        IntPtr hTok = IntPtr.Zero;
        IntPtr hDup = IntPtr.Zero;
        PROCESS_INFORMATION pi = new PROCESS_INFORMATION();
        try {
            hProc = OpenProcess(0x0400, false, exp.Id); // PROCESS_QUERY_INFORMATION
            if (hProc == IntPtr.Zero) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            if (!OpenProcessToken(hProc, 0x000A, out hTok)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()); // TOKEN_DUPLICATE|TOKEN_QUERY
            int tokenElevated = 0;
            int retLen = 0;
            if (GetTokenInformation(hTok, 20, out tokenElevated, 4, out retLen) && tokenElevated != 0) {
                throw new InvalidOperationException("explorer.exe token is already elevated.");
            }
            if (!DuplicateTokenEx(hTok, 0x018B, IntPtr.Zero, 2, 1, out hDup)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()); // TOKEN_QUERY|TOKEN_DUPLICATE|TOKEN_ASSIGN_PRIMARY|TOKEN_ADJUST_DEFAULT|TOKEN_ADJUST_SESSIONID
            STARTUPINFO si = new STARTUPINFO();
            si.cb = Marshal.SizeOf(si);
            if (!CreateProcessWithTokenW(hDup, 0, null, commandLine, 0x08000000, IntPtr.Zero, null, ref si, out pi)) { // CREATE_NO_WINDOW
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            }
            return pi.dwProcessId;
        } finally {
            if (pi.hThread != IntPtr.Zero) CloseHandle(pi.hThread);
            if (pi.hProcess != IntPtr.Zero) CloseHandle(pi.hProcess);
            if (hDup != IntPtr.Zero) CloseHandle(hDup);
            if (hTok != IntPtr.Zero) CloseHandle(hTok);
            if (hProc != IntPtr.Zero) CloseHandle(hProc);
            foreach (Process p in procs) { p.Dispose(); }
        }
    }
}
'@
        Add-Type -TypeDefinition $deElevTypeDef -ErrorAction Stop
    }

    $cmdExe = Join-Path $env:SystemRoot 'System32\cmd.exe'
    if (-not (Test-Path -LiteralPath $cmdExe -PathType Leaf)) {
        $cc = Get-Command cmd.exe -ErrorAction SilentlyContinue
        $cmdExe = if ($cc -and $cc.Source) { $cc.Source } else { 'cmd.exe' }
    }
    $explorerCmdLine = if ($cmdFile.Contains(' ')) {
        '"{0}" /d /c ""{1}""' -f $cmdExe, $cmdFile
    } else {
        '"{0}" /d /c "{1}"' -f $cmdExe, $cmdFile
    }

    $proc = $null
    $launchedPid = 0
    $usedExplorerToken = $false
    $timedOut = $false
    $exitCode = -1
    $outText = ''
    $errText = ''
    $runasFailedEarly = $false
    $runasOut = ''
    $runasErr = ''

    $readTextSafe = {
        param([string]$Path)
        if (-not [System.IO.File]::Exists($Path)) { return '' }
        for ($r = 0; $r -lt 6; $r++) {
            try {
                $fs = [System.IO.FileStream]::new($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                try {
                    $sr = [System.IO.StreamReader]::new($fs, $utf8NoBom, $true)
                    try {
                        return $sr.ReadToEnd()
                    } finally {
                        $sr.Dispose()
                    }
                } finally {
                    $fs.Dispose()
                }
            } catch {
                Start-Sleep -Milliseconds 35
            }
        }
        return ''
    }

    try {
        try {
            $launchedPid = [ArsenikDeElevateTokenLauncher]::StartWithExplorerToken($explorerCmdLine)
            if ($launchedPid -gt 0) {
                $usedExplorerToken = $true
            }
        } catch {
            $launchedPid = 0
            $usedExplorerToken = $false
        }

        if ($usedExplorerToken) {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $expExitedAtMs = [double]-1.0
            $doneFound = $false

            while ($sw.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
                if ([System.IO.File]::Exists($doneFile)) {
                    $doneFound = $true
                    break
                }
                $childAlive = $false
                try {
                    $null = Get-Process -Id $launchedPid -ErrorAction Stop
                    $childAlive = $true
                } catch {
                    $childAlive = $false
                }
                if (-not $childAlive) {
                    if ($expExitedAtMs -lt 0) {
                        $expExitedAtMs = $sw.Elapsed.TotalMilliseconds
                    } elseif (($sw.Elapsed.TotalMilliseconds - $expExitedAtMs) -ge 500) {
                        break
                    }
                }
                Start-Sleep -Milliseconds 50
            }

            if (-not $doneFound -and [System.IO.File]::Exists($doneFile)) {
                $doneFound = $true
            }

            if ($doneFound) {
                $rawDone = & $readTextSafe $doneFile
                [int]$parsedCode = -1
                if (-not [int]::TryParse($rawDone.Trim(), [ref]$parsedCode)) {
                    $parsedCode = -1
                }
                $exitCode = $parsedCode
                $outText = & $readTextSafe $outFile
                $errText = & $readTextSafe $errFile
            } else {
                $childStillRunning = $false
                try {
                    $null = Get-Process -Id $launchedPid -ErrorAction Stop
                    $childStillRunning = $true
                } catch { $null = $_ }
                if ($childStillRunning -or $sw.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
                    $timedOut = $true
                    $tkExe = Join-Path $env:SystemRoot 'System32\taskkill.exe'
                    try { & $tkExe /T /F /PID $launchedPid 2>$null | Out-Null } catch { $null = $_ }
                    try {
                        $cimProcs = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                            $_.CommandLine -and $_.CommandLine.IndexOf($runId, [StringComparison]::OrdinalIgnoreCase) -ge 0
                        })
                        foreach ($cp in $cimProcs) {
                            try {
                                & $tkExe /T /F /PID $cp.ProcessId 2>$null | Out-Null
                            } catch {
                                try { Stop-Process -Id $cp.ProcessId -Force -ErrorAction SilentlyContinue } catch { $null = $_ }
                            }
                        }
                    } catch { $null = $_ }
                } else {
                    $runasFailedEarly = $true
                    $exitCode = -1
                }
                $outText = & $readTextSafe $outFile
                $errText = & $readTextSafe $errFile
            }
        } else {
            $runasCmd = Join-Path $env:SystemRoot 'System32\runas.exe'
            if (-not (Test-Path -LiteralPath $runasCmd -PathType Leaf)) {
                $rc = Get-Command runas.exe -ErrorAction SilentlyContinue
                $runasCmd = if ($rc -and $rc.Source) { $rc.Source } else { 'runas.exe' }
            }

            $pinfo = New-Object System.Diagnostics.ProcessStartInfo
            $sysCmdExe = Join-Path $env:SystemRoot 'System32\cmd.exe'
            $pinfo.FileName = $runasCmd
            if ($cmdFile -match '[\r\n\0"%&|<>^!]') { throw 'Gecersiz cmd.exe karakteri iceren yardimci dosya yolu reddedildi.' }
            $pinfo.Arguments = ('/trustlevel:0x20000 "{0} /d /v:off /c \"{1}\""' -f $sysCmdExe, $cmdFile)
            $pinfo.RedirectStandardOutput = $true
            $pinfo.RedirectStandardError = $true
            $pinfo.UseShellExecute = $false
            $pinfo.CreateNoWindow = $true
            $pinfo.StandardOutputEncoding = $utf8NoBom
            $pinfo.StandardErrorEncoding = $utf8NoBom

            $proc = [System.Diagnostics.Process]::Start($pinfo)
            $outTask = $proc.StandardOutput.ReadToEndAsync()
            $errTask = $proc.StandardError.ReadToEndAsync()

            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $runasNonZeroAtMs = [double]-1.0
            $doneFound = $false

            while ($sw.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
                if ([System.IO.File]::Exists($doneFile)) {
                    $doneFound = $true
                    break
                }
                if ($proc.HasExited -and $proc.ExitCode -ne 0) {
                    if ($runasNonZeroAtMs -lt 0) {
                        $runasNonZeroAtMs = $sw.Elapsed.TotalMilliseconds
                    } elseif (($sw.Elapsed.TotalMilliseconds - $runasNonZeroAtMs) -ge 500) {
                        $runasFailedEarly = $true
                        break
                    }
                }
                Start-Sleep -Milliseconds 50
            }

            if (-not $doneFound -and -not $runasFailedEarly) {
                if ([System.IO.File]::Exists($doneFile)) {
                    $doneFound = $true
                } elseif ($proc.HasExited -and $proc.ExitCode -ne 0) {
                    $runasFailedEarly = $true
                }
            }

            $runasOut = try { if ($proc.HasExited) { $outTask.GetAwaiter().GetResult() } else { '' } } catch { '' }
            $runasErr = try { if ($proc.HasExited) { $errTask.GetAwaiter().GetResult() } else { '' } } catch { '' }

            if ($doneFound) {
                $rawDone = & $readTextSafe $doneFile
                [int]$parsedCode = -1
                if (-not [int]::TryParse($rawDone.Trim(), [ref]$parsedCode)) {
                    $parsedCode = -1
                }
                $exitCode = $parsedCode
                $outText = & $readTextSafe $outFile
                $errText = & $readTextSafe $errFile
            } elseif ($runasFailedEarly) {
                $exitCode = $proc.ExitCode
                $outText = $runasOut
                $errText = $runasErr
            } else {
                $timedOut = $true
                try {
                    $cimProcs = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                        $_.CommandLine -and $_.CommandLine.IndexOf($runId, [StringComparison]::OrdinalIgnoreCase) -ge 0
                    })
                    foreach ($cp in $cimProcs) {
                        try {
                            $tkExe = Join-Path $env:SystemRoot 'System32\taskkill.exe'
                            & $tkExe /T /F /PID $cp.ProcessId 2>$null | Out-Null
                        } catch {
                            try { Stop-Process -Id $cp.ProcessId -Force -ErrorAction SilentlyContinue } catch { $null = $_ }
                        }
                    }
                } catch { $null = $_ }
                if (-not $proc.HasExited) {
                    try { $proc.Kill() } catch { $null = $_ }
                }
                $outText = & $readTextSafe $outFile
                $errText = & $readTextSafe $errFile
            }
        }
    } finally {
        if ($proc) { $proc.Dispose() }
        foreach ($tf in @($cmdFile, $outFile, $errFile, $doneTmp, $doneFile)) {
            for ($rmTry = 0; $rmTry -lt 6 -and [System.IO.File]::Exists($tf); $rmTry++) {
                Remove-Item -LiteralPath $tf -Force -ErrorAction SilentlyContinue
                if ([System.IO.File]::Exists($tf)) { Start-Sleep -Milliseconds 40 }
            }
        }
    }

    $combinedLog = ($outText + "`n" + $errText).Trim()
    $cleanDiagLog = Remove-ArsenikAnsiAndSpinner -Text $combinedLog

    $diag = 'Basarili'
    if ($timedOut) {
        $diag = "Network / API Timeout (De-elevated surec ${TimeoutSeconds}s icinde tamamlanamadi)"
    } elseif ($runasFailedEarly) {
        $diag = "De-elevation (runas.exe) basarisiz (Exit Code: $exitCode)"
    } elseif ($exitCode -ne 0) {
        if ($cleanDiagLog -match '(?i)EACCES|EPERM|Access is denied|PermissionError|requires administrative|yetki' -or $exitCode -in @(5, 740)) {
            $diag = 'Elevation Required (UAC)'
        } elseif ($cleanDiagLog -match '(?i)EBUSY|used by another process|os error 32|locked|kilitli|in use') {
            $diag = 'Process Locked / In Use'
        } elseif ($cleanDiagLog -match '(?i)ETIMEDOUT|ECONNREFUSED|timeout|timed out|Connection reset|WebException') {
            $diag = 'Network / API Timeout'
        } else {
            $diag = "Exit Code: $exitCode"
        }
    }

    return [PSCustomObject]@{
        ExitCode          = $exitCode
        TimedOut          = $timedOut
        Output            = $outText
        Error             = $errText
        CombinedLog       = $combinedLog
        Diagnostic        = $diag
        UsedExplorerToken = $usedExplorerToken
    }
}

# ==============================================================================
#  CLI GUNCELLE: GELİSTİRİCİ VE PAKET YÖNETİCİ CLI ARACLARI
# ==============================================================================
function global:cliguncelle {
    <#
    .SYNOPSIS
        CLI ve gelistirici paket yoneticilerini otomatik tarayip guncelleyen dayanikli motor.
    .DESCRIPTION
        npm (-g), pip/pipx, cargo, dotnet tool, uv, scoop, choco, gh extension, pnpm, bun
        ve opsiyonel PowerShell modullerini otomatik tespit eder; kilitli, yetki isteyen veya
        ag hatasi veren araclarda sureci kesmeden zaman asimi korumasiyla gunceller ve teshis raporu sunar.
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    [OutputType([PSCustomObject[]])]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseOutputTypeCorrectly', '', Justification = 'Return type includes dynamic/nullable/composite PowerShell values.')]
    param(
        [switch]$DryRun,
        [switch]$Silent,
        [switch]$Force,
        [switch]$IncludePipPackages,
        [switch]$IncludeModules,
        [string[]]$Tool = @(),
        [string[]]$Exclude = @(),
        [switch]$Json
    )

    $effectiveSilent = ($Silent -or $Json)
    $isSimulation = ($PSBoundParameters.ContainsKey('WhatIf') -and $PSBoundParameters['WhatIf']) -or $WhatIfPreference -or $DryRun
    if (-not $isSimulation -and -not $PSCmdlet.ShouldProcess('CLI Araclari', 'Guncelle')) { return }

    $shouldRunTool = {
        param([string[]]$Keys)
        if ($Tool -and $Tool.Count -gt 0) {
            $matchedInclude = $false
            foreach ($tItem in $Tool) {
                if ([string]::IsNullOrWhiteSpace($tItem)) { continue }
                $pat = [System.Management.Automation.WildcardPattern]::new($tItem.Trim(), [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
                foreach ($k in $Keys) {
                    if ($pat.IsMatch($k)) { $matchedInclude = $true; break }
                }
                if ($matchedInclude) { break }
            }
            if (-not $matchedInclude) { return $false }
        }
        if ($Exclude -and $Exclude.Count -gt 0) {
            foreach ($eItem in $Exclude) {
                if ([string]::IsNullOrWhiteSpace($eItem)) { continue }
                $pat = [System.Management.Automation.WildcardPattern]::new($eItem.Trim(), [System.Management.Automation.WildcardOptions]'IgnoreCase, CultureInvariant')
                foreach ($k in $Keys) {
                    if ($pat.IsMatch($k)) { return $false }
                }
            }
        }
        return $true
    }

    if (-not $effectiveSilent) {
        Write-Host "`n  ==========================================================================" -ForegroundColor Cyan
        Write-Host "   [CLI GUNCELLE] Gelistirici & Paket Yonetici CLI Araclari Motoru" -ForegroundColor White
        Write-Host "  ==========================================================================" -ForegroundColor Cyan
        if ($isSimulation) {
            Write-Host "  [WhatIf / DryRun Modu] Sadece tarama yapilacak, paket degisikligi uygulanmayacak.`n" -ForegroundColor DarkYellow
        }
    }

    $cliResults = [System.Collections.Generic.List[PSCustomObject]]::new()

    # Pre-resolve uv & pip & python.exe so pip DryRun can leverage uv pip list --outdated
    $pipCmd = Get-Command pip.exe, pip -ErrorAction SilentlyContinue | Select-Object -First 1
    $pipExe = if ($pipCmd) { $pipCmd.Source } else { $null }
    $resolvedPython = $null
    if ($pipExe) {
        $pipScriptsDir = Split-Path -Path $pipExe -Parent
        $pyRoot = if ($pipScriptsDir) { Split-Path -Path $pipScriptsDir -Parent } else { $null }
        if ($pyRoot) {
            $candPy = Join-Path $pyRoot 'python.exe'
            if (Test-Path -LiteralPath $candPy -PathType Leaf) { $resolvedPython = $candPy }
        }
    }
    if (-not $resolvedPython) {
        $pyCmd = Get-Command python.exe -ErrorAction SilentlyContinue | Where-Object { $_.Source -and $_.Source -notmatch 'WindowsApps\\python\.exe$' } | Select-Object -First 1
        if ($pyCmd) { $resolvedPython = $pyCmd.Source }
    }
    $uvCmd = Get-Command uv.exe, uv -ErrorAction SilentlyContinue | Select-Object -First 1
    $uvExe = if ($uvCmd) { $uvCmd.Source } else { $null }

    # 1. NPM (Global)
    if (& $shouldRunTool @('npm', 'npm (-g)')) {
        $npmCmd = Get-Command npm.cmd, npm.exe, npm -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($npmCmd) {
            if (-not $effectiveSilent) { Write-Host "  [1/10] npm (-g) paketleri taraniyor..." -ForegroundColor Cyan }
            $npmExe = $npmCmd.Source
            $getNpmFiltered = {
                param([int]$TimeoutSec)
                $lsProc = Invoke-ArsenikCliProcess -FilePath $npmExe -ArgumentList @('ls', '-g', '--depth=0', '--json') -TimeoutSeconds $TimeoutSec
                $validList = [System.Collections.Generic.List[string]]::new()
                $skippedCount = 0
                $cleanLsOut = Remove-ArsenikAnsiAndSpinner -Text $lsProc.Output
                if (-not [string]::IsNullOrWhiteSpace($cleanLsOut)) {
                    $braceIdx = $cleanLsOut.IndexOf('{')
                    if ($braceIdx -ge 0) {
                        try {
                            $lsJson = $cleanLsOut.Substring($braceIdx) | ConvertFrom-Json
                            if ($lsJson -and $null -ne $lsJson.dependencies) {
                                foreach ($prop in $lsJson.dependencies.PSObject.Properties) {
                                    $dep = $prop.Value
                                    $isExtraneous = ($null -ne $dep) -and ($null -ne $dep.PSObject.Properties['extraneous']) -and ([bool]$dep.extraneous -eq $true)
                                    $hasBadResolved = ($null -ne $dep) -and ($null -ne $dep.PSObject.Properties['resolved']) -and ([string]$dep.resolved -match '^(?i)(file:|git\+|http)')
                                    $verStr = if (($null -ne $dep) -and ($null -ne $dep.PSObject.Properties['version'])) { [string]$dep.version } else { '' }
                                    $hasValidSemver = (-not [string]::IsNullOrWhiteSpace($verStr)) -and ($verStr -match '^\d+\.\d+\.\d+')
                                    $pkgName = [string]$prop.Name
                                    $isSafeName = [regex]::IsMatch($pkgName, '^(@[A-Za-z0-9._-]+/)?[A-Za-z0-9][A-Za-z0-9._-]*$', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
                                    if ($null -eq $dep -or $isExtraneous -or $hasBadResolved -or -not $hasValidSemver -or -not $isSafeName) {
                                        $skippedCount++
                                    } else {
                                        $validList.Add($pkgName)
                                    }
                                }
                            }
                        } catch { $null = $_ }
                    }
                }
                return [PSCustomObject]@{ Valid = $validList; Skipped = $skippedCount }
            }

            if ($isSimulation) {
                $scanProc = Invoke-ArsenikCliProcess -FilePath $npmExe -ArgumentList @('-g', 'outdated', '--json') -TimeoutSeconds 4
                $cleanOut = Remove-ArsenikAnsiAndSpinner -Text $scanProc.Output
                $cleanLog = Remove-ArsenikAnsiAndSpinner -Text $scanProc.CombinedLog
                $outdatedCount = 0
                $hasRegistryErr = $false
                $parsedNpmJson = $false
                $outBraceIdx = if ($cleanOut) { $cleanOut.IndexOf('{') } else { -1 }
                if ($outBraceIdx -ge 0) {
                    try {
                        $json = $cleanOut.Substring($outBraceIdx) | ConvertFrom-Json
                        if ($json) {
                            if ($null -ne $json.PSObject.Properties['error']) {
                                $hasRegistryErr = $true
                            } else {
                                $outdatedCount = @($json.PSObject.Properties).Count
                                $parsedNpmJson = $true
                            }
                        }
                    } catch { $null = $_ }
                }
                $rxCI = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
                if ([regex]::IsMatch($cleanLog, 'ENOVERSIONS|E404|EUNSUPPORTEDPROTOCOL|EINVALIDTAGNAME', $rxCI)) {
                    $hasRegistryErr = $true
                }

                if ($scanProc.TimedOut) {
                    $rowStatus = 'Tarama Siniri (4s)'
                    $rowAction = 'npm -g outdated (4s siniri)'
                    $rowDiag   = 'Tarama Siniri (4s)'
                } elseif ($hasRegistryErr) {
                    $lsInfo = & $getNpmFiltered 3
                    $rowStatus = 'Kismi Tarama'
                    $rowAction = "npm ls -g ($($lsInfo.Valid.Count) gecerli, $($lsInfo.Skipped) dislandi)"
                    $rowDiag   = 'Kismi Tarama (ENOVERSIONS / kisitli paket)'
                } elseif (-not $parsedNpmJson -and $scanProc.ExitCode -ne 0) {
                    $rowStatus = 'Kontrol Edilemedi'
                    $rowAction = 'npm -g outdated'
                    $rowDiag   = $scanProc.Diagnostic
                } elseif ($outdatedCount -gt 0) {
                    $rowStatus = 'Guncelleme Var'
                    $rowAction = "npm -g outdated ($outdatedCount paket)"
                    $rowDiag   = 'Basarili'
                } else {
                    $rowStatus = 'Guncel'
                    $rowAction = 'npm -g outdated (0 paket)'
                    $rowDiag   = 'Basarili'
                }
                if (-not $effectiveSilent) { Write-Host "     -> npm: $rowStatus" -ForegroundColor $(if ($rowStatus -eq 'Guncel') { 'Green' } else { 'Yellow' }) }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'npm (-g)'
                    Status     = $rowStatus
                    Action     = $rowAction
                    Diagnostic = $rowDiag
                })
            } else {
                $lsInfo = & $getNpmFiltered 15
                $validNpmPkgs = @($lsInfo.Valid)
                $skippedLocalInvalid = $lsInfo.Skipped
                if (-not $effectiveSilent) { Write-Host "     -> npm paketleri guncelleniyor (npm update -g)..." -ForegroundColor Yellow }

                if ($validNpmPkgs.Count -eq 0 -and $skippedLocalInvalid -gt 0) {
                    if (-not $effectiveSilent) { Write-Host "     -> [OK] npm: guncellenecek kayitli paket yok ($skippedLocalInvalid yerel/surumsuz atlandi)." -ForegroundColor Green }
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'npm (-g)'
                        Status     = 'Guncel'
                        Action     = 'npm update -g (atlandi)'
                        Diagnostic = "Atlandi ($skippedLocalInvalid yerel/surumsuz)"
                    })
                } elseif ($validNpmPkgs.Count -eq 0) {
                    $upArgs = @('update', '-g')
                    if ($Force) { $upArgs += '--force' }
                    $procRes = Invoke-ArsenikCliProcess -FilePath $npmExe -ArgumentList $upArgs -TimeoutSeconds 90
                    $isOk = ($procRes.ExitCode -eq 0)
                    $diagMsg = if ($isOk -and $skippedLocalInvalid -gt 0) { "Basarili ($skippedLocalInvalid yerel/surumsuz atlandi)" } else { $procRes.Diagnostic }
                    if (-not $effectiveSilent) { Write-Host ("     -> " + $(if ($isOk) { "[OK] npm paketleri guncellendi." } else { "[!] npm: $diagMsg" })) -ForegroundColor $(if ($isOk) { 'Green' } else { 'Yellow' }) }
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'npm (-g)'
                        Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                        Action     = 'npm update -g'
                        Diagnostic = $diagMsg
                    })
                } else {
                    $npmState = @{
                        Ok           = 0
                        Unresolvable = 0
                        Locked       = 0
                        HardFail     = 0
                        LockedNames  = [System.Collections.Generic.List[string]]::new()
                        FailedNames  = [System.Collections.Generic.List[string]]::new()
                    }

                    $runNpmBatch = {
                        param([string[]]$Batch)
                        if (-not $Batch -or $Batch.Count -eq 0) { return }
                        $bArgs = @('update', '-g', '--no-audit', '--no-fund') + $Batch
                        if ($Force) { $bArgs += '--force' }
                        $bRes = Invoke-ArsenikCliProcess -FilePath $npmExe -ArgumentList $bArgs -TimeoutSeconds 60
                        $bLog = Remove-ArsenikAnsiAndSpinner -Text $bRes.CombinedLog

                        if ($bRes.ExitCode -eq 0) {
                            $npmState.Ok += $Batch.Count
                            return
                        }

                        $rxCI = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
                        if ($bRes.TimedOut) {
                            foreach ($tPkg in $Batch) {
                                $npmState.HardFail++
                                $npmState.FailedNames.Add($tPkg)
                            }
                            return
                        }
                        if ($Batch.Count -gt 1) {
                            $mid = [int][math]::Floor($Batch.Count / 2)
                            $left  = @($Batch[0..($mid - 1)])
                            $right = @($Batch[$mid..($Batch.Count - 1)])
                            & $runNpmBatch -Batch $left
                            & $runNpmBatch -Batch $right
                            return
                        }

                        if ($Batch.Count -eq 1) {
                            $pkgOne = $Batch[0]
                            if ((-not $bRes.TimedOut) -and [regex]::IsMatch($bLog, 'ENOVERSIONS|E404|EUNSUPPORTEDPROTOCOL|EINVALIDTAGNAME|ETARGET', $rxCI)) {
                                $npmState.Unresolvable++
                            } elseif ((-not $bRes.TimedOut) -and [regex]::IsMatch($bLog, 'EBUSY|EPERM|ENOTEMPTY|EACCES', $rxCI)) {
                                $npmState.Locked++
                                $npmState.LockedNames.Add($pkgOne)
                            } else {
                                $npmState.HardFail++
                                $npmState.FailedNames.Add($pkgOne)
                            }
                            return
                        }

                        $npmState.HardFail += $Batch.Count
                    }

                    $chunkSize = 6
                    for ($ci = 0; $ci -lt $validNpmPkgs.Count; $ci += $chunkSize) {
                        $endIdx = [math]::Min($ci + $chunkSize - 1, $validNpmPkgs.Count - 1)
                        $chunk = @($validNpmPkgs[$ci..$endIdx])
                        & $runNpmBatch -Batch $chunk
                    }

                    $totalSkipped = $skippedLocalInvalid + $npmState.Unresolvable
                    if ($npmState.HardFail -gt 0) {
                        $npmStatus = 'Basarisiz'
                        $npmAction = 'npm update -g (izole)'
                        $npmDiag   = "Kismi hata ($($npmState.Ok) guncel, $($npmState.HardFail) basarisiz, $($npmState.Locked) kilitli, $totalSkipped atlandi)"
                    } elseif ($npmState.Locked -gt 0) {
                        $npmStatus = 'Kilitli (Aktif surec)'
                        $npmAction = 'npm update -g (izole)'
                        $npmDiag   = "Acik Node/MCP kilitli: $($npmState.LockedNames -join ', ') ($($npmState.Ok) guncel, $totalSkipped atlandi)"
                    } else {
                        $npmStatus = 'Basarili'
                        $npmAction = if ($npmState.Unresolvable -gt 0) { 'npm update -g (izole)' } else { 'npm update -g' }
                        $npmDiag   = if ($totalSkipped -gt 0) { "Basarili ($($npmState.Ok) guncel, $totalSkipped unresolvable/yerel atlandi)" } else { 'Basarili' }
                    }

                    if (-not $effectiveSilent) { Write-Host ("     -> " + $(if ($npmStatus -eq 'Basarili') { "[OK] npm: $npmDiag" } else { "[!] npm ($npmStatus): $npmDiag" })) -ForegroundColor $(if ($npmStatus -eq 'Basarili') { 'Green' } else { 'Yellow' }) }
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'npm (-g)'
                        Status     = $npmStatus
                        Action     = $npmAction
                        Diagnostic = $npmDiag
                    })
                }
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'npm (-g)'
                Status     = 'Atlandi'
                Action     = 'npm bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 2. PIP / PIPX (Python)
    if (& $shouldRunTool @('pip')) {
        if ($pipExe) {
            if (-not $effectiveSilent) { Write-Host "  [2/10] pip paketleri taraniyor..." -ForegroundColor Cyan }
            if ($isSimulation) {
                $scanProc = if ($uvExe -and $resolvedPython) {
                    Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('pip', 'list', '--outdated', '--python', $resolvedPython, '--format=json') -TimeoutSeconds 5
                } else {
                    Invoke-ArsenikCliProcess -FilePath $pipExe -ArgumentList @('list', '--outdated', '--format=json') -TimeoutSeconds 5
                }
                $cleanPipOut = Remove-ArsenikAnsiAndSpinner -Text $scanProc.Output
                $outdatedCount = 0
                $parsedPipJson = $false
                $arrIdx = $cleanPipOut.IndexOf('[')
                if ($arrIdx -ge 0) {
                    try {
                        $json = $cleanPipOut.Substring($arrIdx) | ConvertFrom-Json
                        if ($null -ne $json) {
                            $outdatedCount = @($json).Count
                            $parsedPipJson = $true
                        }
                    } catch { $null = $_ }
                }
                if ($scanProc.TimedOut) {
                    $rowStatus = 'Tarama Siniri (5s)'
                    $rowAction = 'pip list --outdated (5s siniri)'
                    $rowDiag   = 'Tarama Siniri (5s)'
                } elseif (-not $parsedPipJson -and $scanProc.ExitCode -ne 0) {
                    $rowStatus = 'Kontrol Edilemedi'
                    $rowAction = if ($uvExe -and $resolvedPython) { 'uv pip list --outdated' } else { 'pip list --outdated' }
                    $rowDiag   = $scanProc.Diagnostic
                } else {
                    $rowStatus = if ($outdatedCount -gt 0) { 'Guncelleme Var' } else { 'Guncel' }
                    $rowAction = if ($uvExe -and $resolvedPython) { "uv pip list --outdated ($outdatedCount paket)" } else { "pip list --outdated ($outdatedCount paket)" }
                    $rowDiag   = 'Basarili'
                }
                if (-not $effectiveSilent) { Write-Host ("     -> pip: " + $(if ($scanProc.TimedOut) { 'Tarama Siniri (5s)' } elseif ($outdatedCount -gt 0) { "Guncelleme Var ($outdatedCount paket)" } else { 'Guncel' })) -ForegroundColor $(if ($outdatedCount -gt 0 -or $scanProc.TimedOut) { 'Yellow' } else { 'Green' }) }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'pip'
                    Status     = $rowStatus
                    Action     = $rowAction
                    Diagnostic = $rowDiag
                })
            } else {
                # Guard uv upgrade strictly to pip-managed uv
                $isUvPipManaged = $false
                if ($uvExe) {
                    if ($uvExe -match '(?i)\\Python[^\\]*\\Scripts\\uv\.exe$') {
                        $isUvPipManaged = $true
                    } else {
                        $showUv = Invoke-ArsenikCliProcess -FilePath $pipExe -ArgumentList @('show', 'uv') -TimeoutSeconds 10
                        if ($showUv.ExitCode -eq 0) { $isUvPipManaged = $true }
                    }
                }
                $pipTargets = @('pip')
                if ($isUvPipManaged) { $pipTargets += 'uv' }

                if (-not $effectiveSilent) { Write-Host ("     -> pip motoru guncelleniyor ({0})..." -f ($pipTargets -join ', ')) -ForegroundColor Yellow }
                $procRes = if ($resolvedPython) {
                    Invoke-ArsenikCliProcess -FilePath $resolvedPython -ArgumentList (@('-m', 'pip', 'install', '--upgrade') + $pipTargets) -TimeoutSeconds 180
                } else {
                    Invoke-ArsenikCliProcess -FilePath $pipExe -ArgumentList (@('install', '--upgrade') + $pipTargets) -TimeoutSeconds 180
                }
                $isOk = ($procRes.ExitCode -eq 0)
                $actionStr = 'pip install --upgrade ' + ($pipTargets -join ' ')
                $diagStr = $procRes.Diagnostic

                if ($isOk -and $IncludePipPackages) {
                    $outdatedList = @()
                    $listProc = if ($uvExe -and $resolvedPython) {
                        Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('pip', 'list', '--outdated', '--python', $resolvedPython, '--format=json') -TimeoutSeconds 30
                    } elseif ($resolvedPython) {
                        Invoke-ArsenikCliProcess -FilePath $resolvedPython -ArgumentList @('-m', 'pip', 'list', '--outdated', '--format=json') -TimeoutSeconds 60
                    } else {
                        Invoke-ArsenikCliProcess -FilePath $pipExe -ArgumentList @('list', '--outdated', '--format=json') -TimeoutSeconds 60
                    }
                    $cleanListOut = Remove-ArsenikAnsiAndSpinner -Text $listProc.Output
                    $arrIdx = $cleanListOut.IndexOf('[')
                    if ($arrIdx -ge 0) {
                        try {
                            $parsed = $cleanListOut.Substring($arrIdx) | ConvertFrom-Json
                            $outdatedList = @($parsed | ForEach-Object { [string]$_.name } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_ -notin @('pip', 'uv') })
                        } catch { $null = $_ }
                    }
                    if ($outdatedList.Count -gt 0) {
                        $pkgUpRes = if ($uvExe -and $resolvedPython) {
                            Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList (@('pip', 'install', '--python', $resolvedPython, '--upgrade') + $outdatedList) -TimeoutSeconds 300
                        } elseif ($resolvedPython) {
                            Invoke-ArsenikCliProcess -FilePath $resolvedPython -ArgumentList (@('-m', 'pip', 'install', '--upgrade') + $outdatedList) -TimeoutSeconds 300
                        } else {
                            Invoke-ArsenikCliProcess -FilePath $pipExe -ArgumentList (@('install', '--upgrade') + $outdatedList) -TimeoutSeconds 300
                        }
                        if ($pkgUpRes.ExitCode -ne 0) {
                            $isOk = $false
                            $diagStr = "pip/uv ok; paket guncelleme: $($pkgUpRes.Diagnostic)"
                        } else {
                            $diagStr = "Basarili ($($outdatedList.Count) ek paket guncellendi)"
                        }
                        $actionStr = "$actionStr (+$($outdatedList.Count) paket)"
                    }
                }

                if (-not $effectiveSilent) { Write-Host ("     -> " + $(if ($isOk) { "[OK] pip guncellendi." } else { "[!] pip: " + $diagStr })) -ForegroundColor $(if ($isOk) { 'Green' } else { 'Yellow' }) }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'pip'
                    Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                    Action     = $actionStr
                    Diagnostic = $diagStr
                })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'pip'
                Status     = 'Atlandi'
                Action     = 'pip bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # pipx
    if (& $shouldRunTool @('pipx')) {
        $pipxCmd = Get-Command pipx.exe, pipx -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($pipxCmd) {
            $pipxExe = $pipxCmd.Source
            if ($isSimulation) {
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'pipx'
                    Status     = 'Simulasyon'
                    Action     = 'pipx list'
                    Diagnostic = 'Simulasyon'
                })
            } else {
                $procRes = Invoke-ArsenikCliProcess -FilePath $pipxExe -ArgumentList @('upgrade-all') -TimeoutSeconds 180
                $isOk = ($procRes.ExitCode -eq 0)
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'pipx'
                    Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                    Action     = 'pipx upgrade-all'
                    Diagnostic = $procRes.Diagnostic
                })
            }
        }
    }

    # 3. Cargo (Rust)
    if (& $shouldRunTool @('cargo')) {
        $cargoCmd = Get-Command cargo.exe, cargo -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cargoCmd) {
            if (-not $effectiveSilent) { Write-Host "  [3/10] cargo paketleri denetleniyor..." -ForegroundColor Cyan }
            $cargoExe = $cargoCmd.Source
            $cargoUpdateCmd = Get-Command cargo-install-update.exe, cargo-install-update -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($cargoUpdateCmd) {
                if ($isSimulation) {
                    if (-not $effectiveSilent) { Write-Host "     -> cargo: cargo install-update simule edildi." -ForegroundColor Green }
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'cargo'
                        Status     = 'Simulasyon'
                        Action     = 'cargo install-update -l'
                        Diagnostic = 'Simulasyon'
                    })
                } else {
                    $procRes = Invoke-ArsenikCliProcess -FilePath $cargoExe -ArgumentList @('install-update', '-a') -TimeoutSeconds 180
                    $isOk = ($procRes.ExitCode -eq 0)
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'cargo'
                        Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                        Action     = 'cargo install-update -a'
                        Diagnostic = $procRes.Diagnostic
                    })
                }
            } else {
                if (-not $effectiveSilent) { Write-Host "     -> cargo kurulu, ancak cargo-install-update eklentisi yok." -ForegroundColor DarkGray }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'cargo'
                    Status     = 'Guncel'
                    Action     = 'cargo kurulu (cargo-install-update opsiyonel)'
                    Diagnostic = 'Basarili'
                })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'cargo'
                Status     = 'Atlandi'
                Action     = 'cargo bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 4. Dotnet Tool
    if (& $shouldRunTool @('dotnet', 'dotnet tool')) {
        $dotnetCmd = Get-Command dotnet.exe, dotnet -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($dotnetCmd) {
            if (-not $effectiveSilent) { Write-Host "  [4/10] dotnet tool bilesenleri taraniyor..." -ForegroundColor Cyan }
            $dotnetExe = $dotnetCmd.Source
            $dotnetTimeout = if ($isSimulation) { 3 } else { 15 }
            $chkProc = Invoke-ArsenikCliProcess -FilePath $dotnetExe -ArgumentList @('tool', 'list', '-g') -TimeoutSeconds $dotnetTimeout
            $cleanDotnetLog = Remove-ArsenikAnsiAndSpinner -Text $chkProc.CombinedLog
            if ($chkProc.TimedOut) {
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'dotnet tool'
                    Status     = if ($isSimulation) { 'Tarama Siniri (3s)' } else { 'Basarisiz' }
                    Action     = 'dotnet tool list -g'
                    Diagnostic = $chkProc.Diagnostic
                })
            } elseif ($cleanDotnetLog -match 'No .NET SDKs were found') {
                if (-not $effectiveSilent) { Write-Host "     -> dotnet: Sadece .NET Runtime kurulu (SDK bulunamadi)." -ForegroundColor DarkGray }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'dotnet tool'
                    Status     = 'Atlandi'
                    Action     = 'Sadece Runtime mevcut'
                    Diagnostic = 'Tool Not In PATH (SDK Eksik)'
                })
            } else {
                if ($isSimulation) {
                    if (-not $effectiveSilent) { Write-Host "     -> dotnet tool list -g tamamlandi." -ForegroundColor Green }
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'dotnet tool'
                        Status     = 'Guncel'
                        Action     = 'dotnet tool list -g'
                        Diagnostic = 'Basarili'
                    })
                } else {
                    $procRes = Invoke-ArsenikCliProcess -FilePath $dotnetExe -ArgumentList @('tool', 'update', '-g', '--all') -TimeoutSeconds 180
                    $isOk = ($procRes.ExitCode -eq 0)
                    if (-not $effectiveSilent) { Write-Host ("     -> " + $(if ($isOk) { "[OK] dotnet global tools guncellendi." } else { "[!] dotnet tool: " + $procRes.Diagnostic })) -ForegroundColor $(if ($isOk) { 'Green' } else { 'Yellow' }) }
                    $cliResults.Add([PSCustomObject]@{
                        Tool       = 'dotnet tool'
                        Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                        Action     = 'dotnet tool update -g --all'
                        Diagnostic = $procRes.Diagnostic
                    })
                }
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'dotnet tool'
                Status     = 'Atlandi'
                Action     = 'dotnet bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 5. UV (Fast Python Packaging)
    if (& $shouldRunTool @('uv')) {
        if ($uvExe) {
            if (-not $effectiveSilent) { Write-Host "  [5/10] uv araclari taraniyor..." -ForegroundColor Cyan }
            if ($isSimulation) {
                $scanProc = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('tool', 'list') -TimeoutSeconds 3
                if (-not $effectiveSilent) { Write-Host ("     -> uv: " + $(if ($scanProc.TimedOut) { 'Tarama Siniri (3s)' } else { 'tool listesi tarandi.' })) -ForegroundColor $(if ($scanProc.TimedOut) { 'Yellow' } else { 'Green' }) }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'uv'
                    Status     = if ($scanProc.TimedOut) { 'Tarama Siniri (3s)' } else { 'Guncel' }
                    Action     = 'uv tool list'
                    Diagnostic = if ($scanProc.TimedOut) { 'Tarama Siniri (3s)' } else { 'Basarili' }
                })
            } else {
                if (-not $effectiveSilent) { Write-Host "     -> uv araclari ve motor denetleniyor..." -ForegroundColor Yellow }
                $upTools = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('tool', 'upgrade', '--all') -TimeoutSeconds 180
                $cleanUpToolsLog = Remove-ArsenikAnsiAndSpinner -Text $upTools.CombinedLog

                $toolsOk = ($upTools.ExitCode -eq 0)
                $lockedTools = [System.Collections.Generic.List[string]]::new()
                $failedTools = [System.Collections.Generic.List[string]]::new()
                $upgradedCount = 0

                $rxCI = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
                if (-not $toolsOk -and [regex]::IsMatch($cleanUpToolsLog, 'os error 32|being used by another process', $rxCI)) {
                    $listProc = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('tool', 'list') -TimeoutSeconds 10
                    $cleanList = Remove-ArsenikAnsiAndSpinner -Text $listProc.Output
                    $toolNames = [System.Collections.Generic.List[string]]::new()
                    foreach ($line in ($cleanList -split "`r?`n")) {
                        if ($line -cmatch '^([A-Za-z0-9._-]+)\s+v\S+') {
                            $toolNames.Add($Matches[1])
                        }
                    }
                    foreach ($tn in $toolNames) {
                        $tRes = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('tool', 'upgrade', $tn) -TimeoutSeconds 60
                        $tLog = Remove-ArsenikAnsiAndSpinner -Text $tRes.CombinedLog
                        if ($tRes.ExitCode -eq 0) {
                            $upgradedCount++
                        } elseif ((-not $tRes.TimedOut) -and [regex]::IsMatch($tLog, 'os error 32|being used by another process', $rxCI)) {
                            $lockedTools.Add($tn)
                        } else {
                            $failedTools.Add($tn)
                        }
                    }
                    $toolsOk = ($listProc.ExitCode -eq 0 -and $toolNames.Count -gt 0 -and $failedTools.Count -eq 0)
                }

                $upSelf = Invoke-ArsenikCliProcess -FilePath $uvExe -ArgumentList @('self', 'update') -TimeoutSeconds 60
                $cleanSelfLog = Remove-ArsenikAnsiAndSpinner -Text $upSelf.CombinedLog
                $selfManagedByPip = ($upSelf.ExitCode -eq 2 -and $cleanSelfLog -match '(?i)Self-update is only available for uv binaries installed via the standalone installation scripts')
                $selfOk = ($upSelf.ExitCode -eq 0 -or $selfManagedByPip)

                $overallOk = ($toolsOk -and $selfOk)
                if ($lockedTools.Count -gt 0 -and $failedTools.Count -eq 0 -and $selfOk) {
                    $rowStatus = 'Kilitli (Aktif surec)'
                    $rowDiag = "Acik MCP/surec kilitli: $($lockedTools -join ', ') ($upgradedCount diger arac guncel)"
                } elseif ($overallOk) {
                    $rowStatus = 'Basarili'
                    $rowDiag = if ($selfManagedByPip) { 'Basarili (uv pip ile yonetiliyor)' } else { 'Basarili' }
                } else {
                    $rowStatus = 'Basarisiz'
                    if (-not $toolsOk) {
                        $rowDiag = if ($failedTools.Count -gt 0) { "Basarisiz araclar: $($failedTools -join ', ')" } else { $upTools.Diagnostic }
                    } else {
                        $rowDiag = "uv self update: $($upSelf.Diagnostic)"
                    }
                }

                if (-not $effectiveSilent) { Write-Host ("     -> " + $(if ($rowStatus -eq 'Basarili') { "[OK] uv: $rowDiag" } else { "[!] uv ($rowStatus): $rowDiag" })) -ForegroundColor $(if ($rowStatus -eq 'Basarili') { 'Green' } else { 'Yellow' }) }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'uv'
                    Status     = $rowStatus
                    Action     = if ($selfManagedByPip) { 'uv tool upgrade --all (pip-uv)' } else { 'uv tool upgrade --all & uv self update' }
                    Diagnostic = $rowDiag
                })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'uv'
                Status     = 'Atlandi'
                Action     = 'uv bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 6. Scoop
    if (& $shouldRunTool @('scoop')) {
        $scoopCmd = Get-Command scoop.cmd, scoop.exe, scoop.ps1, scoop -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($scoopCmd) {
            if (-not $effectiveSilent) { Write-Host "  [6/10] scoop paketleri taraniyor..." -ForegroundColor Cyan }
            $scoopExe = $scoopCmd.Source
            if ($isSimulation) {
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'scoop'
                    Status     = 'Simulasyon'
                    Action     = 'scoop status'
                    Diagnostic = 'Simulasyon'
                })
            } else {
                $isScoopPs1 = [string]::Equals([System.IO.Path]::GetExtension($scoopExe), '.ps1', [StringComparison]::OrdinalIgnoreCase)
                if ($isScoopPs1) {
                    $psHost = (Get-Process -Id $PID).Path
                    if (-not $psHost -or [System.IO.Path]::GetFileName($psHost) -notin @('pwsh.exe', 'powershell.exe')) {
                        $psHost = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
                    }
                    $procRes = Invoke-ArsenikCliProcess -FilePath $psHost -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scoopExe, 'update', '*') -TimeoutSeconds 180
                } else {
                    $procRes = Invoke-ArsenikCliProcess -FilePath $scoopExe -ArgumentList @('update', '*') -TimeoutSeconds 180
                }
                $isOk = ($procRes.ExitCode -eq 0)
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'scoop'
                    Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                    Action     = 'scoop update *'
                    Diagnostic = $procRes.Diagnostic
                })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'scoop'
                Status     = 'Atlandi'
                Action     = 'scoop bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 7. Chocolatey
    if (& $shouldRunTool @('choco', 'chocolatey')) {
        $chocoCmd = Get-Command choco.exe, choco -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($chocoCmd) {
            if (-not $effectiveSilent) { Write-Host "  [7/10] chocolatey paketleri taraniyor..." -ForegroundColor Cyan }
            $chocoExe = $chocoCmd.Source
            if ($isSimulation) {
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'chocolatey'
                    Status     = 'Simulasyon'
                    Action     = 'choco outdated'
                    Diagnostic = 'Simulasyon'
                })
            } else {
                $procRes = Invoke-ArsenikCliProcess -FilePath $chocoExe -ArgumentList @('upgrade', 'all', '-y') -TimeoutSeconds 180
                $isOk = ($procRes.ExitCode -eq 0)
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'chocolatey'
                    Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                    Action     = 'choco upgrade all -y'
                    Diagnostic = $procRes.Diagnostic
                })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'chocolatey'
                Status     = 'Atlandi'
                Action     = 'choco bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 8. GitHub CLI (gh extensions)
    if (& $shouldRunTool @('gh')) {
        $ghCmd = Get-Command gh.exe, gh -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($ghCmd) {
            if (-not $effectiveSilent) { Write-Host "  [8/10] GitHub CLI (gh) eklentileri taraniyor..." -ForegroundColor Cyan }
            $ghExe = $ghCmd.Source
            if ($isSimulation) {
                $scanProc = Invoke-ArsenikCliProcess -FilePath $ghExe -ArgumentList @('extension', 'list') -TimeoutSeconds 3
                if (-not $effectiveSilent) { Write-Host ("     -> gh: " + $(if ($scanProc.TimedOut) { 'Tarama Siniri (3s)' } else { 'eklenti taramasi tamamlandi.' })) -ForegroundColor $(if ($scanProc.TimedOut) { 'Yellow' } else { 'Green' }) }
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'gh'
                    Status     = if ($scanProc.TimedOut) { 'Tarama Siniri (3s)' } else { 'Guncel' }
                    Action     = 'gh extension list'
                    Diagnostic = if ($scanProc.TimedOut) { 'Tarama Siniri (3s)' } else { 'Basarili' }
                })
            } else {
                $procRes = Invoke-ArsenikCliProcess -FilePath $ghExe -ArgumentList @('extension', 'upgrade', '--all') -TimeoutSeconds 180
                $isOk = ($procRes.ExitCode -eq 0)
                $cliResults.Add([PSCustomObject]@{
                    Tool       = 'gh'
                    Status     = if ($isOk) { 'Basarili' } else { 'Basarisiz' }
                    Action     = 'gh extension upgrade --all'
                    Diagnostic = $procRes.Diagnostic
                })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'gh'
                Status     = 'Atlandi'
                Action     = 'gh bulunamadi'
                Diagnostic = 'Tool Not In PATH'
            })
        }
    }

    # 9. PNPM (Global)
    if (& $shouldRunTool @('pnpm', 'pnpm (-g)')) {
        $pnpmCmd = Get-Command pnpm.cmd, pnpm.exe, pnpm -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($pnpmCmd) {
            if (-not $effectiveSilent) { Write-Host "  [9/10] pnpm (-g) paketleri taraniyor..." -ForegroundColor Cyan }
            $pnpmExe = $pnpmCmd.Source
            if ($isSimulation) {
                $cliResults.Add([PSCustomObject]@{ Tool = 'pnpm (-g)'; Status = 'Simulasyon'; Action = 'pnpm list -g --depth=0'; Diagnostic = 'Simulasyon' })
            } else {
                $lsProc = Invoke-ArsenikCliProcess -FilePath $pnpmExe -ArgumentList @('ls', '-g', '--depth=0') -TimeoutSeconds 10
                $cleanPnpmLs = Remove-ArsenikAnsiAndSpinner -Text $lsProc.CombinedLog
                if ($lsProc.ExitCode -eq 0 -and ([string]::IsNullOrWhiteSpace($cleanPnpmLs) -or $cleanPnpmLs -match '(?i)No global packages found')) {
                    if (-not $effectiveSilent) { Write-Host "     -> [OK] pnpm: 0 global paket (guncel)." -ForegroundColor Green }
                    $cliResults.Add([PSCustomObject]@{ Tool = 'pnpm (-g)'; Status = 'Guncel'; Action = 'pnpm ls -g (0 paket)'; Diagnostic = 'Basarili (0 global paket)' })
                } else {
                    $procRes = Invoke-ArsenikCliProcess -FilePath $pnpmExe -ArgumentList @('update', '-g') -TimeoutSeconds 180
                    $isOk = ($procRes.ExitCode -eq 0)
                    $cliResults.Add([PSCustomObject]@{ Tool = 'pnpm (-g)'; Status = if ($isOk) { 'Basarili' } else { 'Basarisiz' }; Action = 'pnpm update -g'; Diagnostic = $procRes.Diagnostic })
                }
            }
        } else {
            $cliResults.Add([PSCustomObject]@{ Tool = 'pnpm (-g)'; Status = 'Atlandi'; Action = 'pnpm bulunamadi'; Diagnostic = 'Tool Not In PATH' })
        }
    }

    # 10. Bun
    if (& $shouldRunTool @('bun')) {
        $bunCmd = Get-Command bun.exe, bun -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($bunCmd) {
            if (-not $effectiveSilent) { Write-Host "  [10/10] bun denetleniyor..." -ForegroundColor Cyan }
            $bunExe = $bunCmd.Source
            if ($isSimulation) {
                $cliResults.Add([PSCustomObject]@{ Tool = 'bun'; Status = 'Simulasyon'; Action = 'bun --version'; Diagnostic = 'Simulasyon' })
            } else {
                $procRes = Invoke-ArsenikCliProcess -FilePath $bunExe -ArgumentList @('upgrade') -TimeoutSeconds 120
                $isOk = ($procRes.ExitCode -eq 0)
                $cliResults.Add([PSCustomObject]@{ Tool = 'bun'; Status = if ($isOk) { 'Basarili' } else { 'Basarisiz' }; Action = 'bun upgrade'; Diagnostic = $procRes.Diagnostic })
            }
        } else {
            $cliResults.Add([PSCustomObject]@{ Tool = 'bun'; Status = 'Atlandi'; Action = 'bun bulunamadi'; Diagnostic = 'Tool Not In PATH' })
        }
    }

    # 11. Optional PowerShell Modules (-IncludeModules; zero-network in DryRun)
    if ($IncludeModules -and (& $shouldRunTool @('modules', 'psmodules', 'powershell modules'))) {
        if ($isSimulation) {
            $modNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($mp in (($env:PSModulePath -split ';') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
                if ([System.IO.Directory]::Exists($mp)) {
                    try {
                        foreach ($dir in [System.IO.Directory]::EnumerateDirectories($mp)) {
                            $null = $modNames.Add([System.IO.Path]::GetFileName($dir))
                        }
                    } catch { $null = $_ }
                }
            }
            $localModCount = $modNames.Count
            $cliResults.Add([PSCustomObject]@{
                Tool       = 'psmodules'
                Status     = 'Simulasyon'
                Action     = "Get-Module ($localModCount yerel modul)"
                Diagnostic = 'Basarili (DryRun ag taramasi kapali)'
            })
        } else {
            try {
                if (Get-Command Update-PSResource -ErrorAction SilentlyContinue) {
                    Update-PSResource -AcceptLicense -Confirm:$false -ErrorAction Stop
                    $cliResults.Add([PSCustomObject]@{ Tool = 'psmodules'; Status = 'Basarili'; Action = 'Update-PSResource'; Diagnostic = 'Basarili' })
                } elseif (Get-Command Update-Module -ErrorAction SilentlyContinue) {
                    Update-Module -Confirm:$false -ErrorAction Stop
                    $cliResults.Add([PSCustomObject]@{ Tool = 'psmodules'; Status = 'Basarili'; Action = 'Update-Module'; Diagnostic = 'Basarili' })
                } else {
                    $cliResults.Add([PSCustomObject]@{ Tool = 'psmodules'; Status = 'Atlandi'; Action = 'PSResourceGet/PowerShellGet yok'; Diagnostic = 'Tool Not Found' })
                }
            } catch {
                $cliResults.Add([PSCustomObject]@{ Tool = 'psmodules'; Status = 'Basarisiz'; Action = 'PS Module Update'; Diagnostic = $_.Exception.Message })
            }
        }
    }

    # Standalone CLI Report (Arsenik Night TrueColor)
    if (-not $effectiveSilent) {
        Write-ArsenikBanner -Title 'CLI ARACLARI GUNCELLEME VE TESHIS RAPORU' -Accent 'Purple' -Width 78
        foreach ($r in $cliResults) {
            $lvl = switch -Wildcard ($r.Status) {
                'Basarili'       { 'OK' }
                'Guncel'         { 'OK' }
                'Atlandi'        { 'Skip' }
                '*Guncelleme*'   { 'Warn' }
                'Kismi*'         { 'Warn' }
                'Tarama Siniri*' { 'Warn' }
                'Kilitli*'       { 'Warn' }
                default          { 'Err' }
            }
            $badge = Format-ArsenikBadge -Text $r.Status -Level $lvl
            Write-Host ("   {0} {1,-14} | {2,-32} | {3}" -f $badge, $r.Tool, (Format-ArsenikTruncate -Text $r.Action -MaxLength 32), $r.Diagnostic)
        }
        Write-Host ''
    }

    if ($Json) {
        $isElevated = if (Get-Command -Name 'Test-KaanProfileElevated' -CommandType Function -ErrorAction SilentlyContinue) {
            [bool](Test-KaanProfileElevated -Quiet)
        } else {
            try {
                $winId = [System.Security.Principal.WindowsIdentity]::GetCurrent()
                try {
                    ([Security.Principal.WindowsPrincipal]$winId).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
                } finally {
                    if ($winId -is [System.IDisposable]) { $winId.Dispose() }
                }
            } catch { $false }
        }
        $updatedCount = @($cliResults | Where-Object { $_.Status -eq 'Basarili' }).Count
        $skippedCount = @($cliResults | Where-Object { $_.Status -in @('Atlandi', 'Guncel') }).Count
        $failedCount = @($cliResults | Where-Object { $_.Status -notin @('Basarili', 'Guncel', 'Atlandi', 'Simulasyon', 'Tarandi') -and $_.Status -notlike '*Guncelleme*' -and $_.Status -notlike 'Kismi*' -and $_.Status -notlike 'Tarama Siniri*' -and $_.Status -notlike 'Kilitli*' }).Count
        return ([ordered]@{
            TimestampUtc = [DateTime]::UtcNow.ToString('o')
            DryRun       = [bool]$isSimulation
            IsAdmin      = $isElevated
            CheckedCount = $cliResults.Count
            UpdatedCount = $updatedCount
            SkippedCount = $skippedCount
            FailedCount  = $failedCount
            Tools        = @($cliResults)
        } | ConvertTo-Json -Depth 5)
    }

    return $cliResults
}

function global:cli-guncelle {
    [CmdletBinding(SupportsShouldProcess = $true)]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name.')]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Wrapper forwards ShouldProcess parameters directly to cliguncelle.')]
    param(
        [switch]$DryRun,
        [switch]$Silent,
        [switch]$Force,
        [switch]$IncludePipPackages,
        [switch]$IncludeModules,
        [string[]]$Tool = @(),
        [string[]]$Exclude = @(),
        [switch]$Json
    )
    cliguncelle @PSBoundParameters
}

