# ==============================================================================
#  ARSENIK CLI - CORE & INFRASTRUCTURE SUBSYSTEM (Dual PS 5.1 & PS 7+ Compliant)
#  Shared Helpers: Get-KaanProfileRoot, Test-KaanProfileElevated, Import-KaanProfileFunction
#  Unix Tools: which, touch, grep, ll, la, venv, Format-KaanProfileSize
#  Git Shortcuts: gs, ga, gcommit, gp, gl, gd, gb, gco, gundo
# ==============================================================================

# -- 0. Register Subsystem Load Status in Global Tracking Table
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Profile/subsystem shares state across lazy-loaded scopes without runtime Get-Variable overhead.')]
param()

if (-not (Test-Path 'Variable:global:ArsenikLoadedSubsystems') -or $null -eq $global:ArsenikLoadedSubsystems) {
    $global:ArsenikLoadedSubsystems = @{}
}
$global:ArsenikLoadedSubsystems['core'] = [DateTime]::UtcNow

# -- 1. Shell Folder Resolver (OneDrive & Local Profile Redirection Safe)
function global:Get-KaanProfileShellFolder {
    <#
    .SYNOPSIS
        Kullanici kabuk klasorlerini (OneDrive / Yerel) cozumler.
    .DESCRIPTION
        [Environment]::GetFolderPath yonlendirilmis (ornegin OneDrive\Masaustu veya OneDrive\Belgeler)
        konumunu dondurur. Standart USERPROFILE bileseni OneDrive yonlendirmesini kacirabilir.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [ValidateSet('Desktop', 'MyDocuments')]
        [string]$Name
    )
    try {
        return [System.Environment]::GetFolderPath($Name)
    } catch {
        return $null
    }
}

# -- 2. Profile Root Directory Resolver
function global:Get-KaanProfileRoot {
    <#
    .SYNOPSIS
        Arsenik profil kok dizinini cozumler ($PSScriptRoot ustu veya Documents\WindowsPowerShell).
    .DESCRIPTION
        Sirasayla onbellek, PSScriptRoot ust klasoru, $PROFILE klasoru ve standart
        belgeler dizinlerini tarayarak Arsenik alt sistemlerini barindiran kok dizini bulur.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [switch]$KaanUtil
    )

    # If caller explicitly asks for KaanUtil project folder, delegate to KaanUtil resolver
    if ($KaanUtil) {
        return (Get-KaanUtilRoot)
    }

    # 1. Fast-Path: Cached Profile Root
    $cachedProfRoot = Get-Variable -Name 'ArsenikProfileRoot' -Scope Script -ValueOnly -ErrorAction Ignore
    if ($cachedProfRoot -and (Test-Path -LiteralPath $cachedProfRoot -PathType Container)) {
        return $cachedProfRoot
    }

    # 2. PSScriptRoot Parent Resolution (running inside subsystems\core.ps1)
    if ($PSScriptRoot) {
        $parent = Split-Path -Parent $PSScriptRoot
        if (Test-Path -LiteralPath (Join-Path $parent 'subsystems') -PathType Container) {
            $script:ArsenikProfileRoot = $parent
            return $parent
        }
        if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'subsystems') -PathType Container) {
            $script:ArsenikProfileRoot = $PSScriptRoot
            return $PSScriptRoot
        }
    }

    # 3. $PROFILE Directory Resolution
    if ($PROFILE) {
        $profileDir = Split-Path -Parent $PROFILE
        if (Test-Path -LiteralPath (Join-Path $profileDir 'subsystems') -PathType Container) {
            $script:ArsenikProfileRoot = $profileDir
            return $profileDir
        }
    }

    # 4. Standard Documents Directory Candidates
    $myDocs = Get-KaanProfileShellFolder -Name 'MyDocuments'
    $docCandidates = [System.Collections.Generic.List[string]]::new()
    $docCandidates.Add((Join-Path $HOME 'Documents\WindowsPowerShell'))
    $docCandidates.Add((Join-Path $HOME 'Documents\PowerShell'))
    if (-not [string]::IsNullOrWhiteSpace($myDocs)) {
        $docCandidates.Add((Join-Path $myDocs 'WindowsPowerShell'))
        $docCandidates.Add((Join-Path $myDocs 'PowerShell'))
    }
    foreach ($cand in $docCandidates) {
        if (-not [string]::IsNullOrWhiteSpace($cand) -and (Test-Path -LiteralPath (Join-Path $cand 'subsystems') -PathType Container)) {
            $script:ArsenikProfileRoot = $cand
            return $cand
        }
    }

    # 5. Fallback Default
    $defaultPath = Join-Path $HOME 'Documents\WindowsPowerShell'
    $script:ArsenikProfileRoot = $defaultPath
    return $defaultPath
}

# Helper: External KaanUtil Workspace Resolver (for backward compatibility & tools)
function global:Get-KaanUtilRoot {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    # Fast-path cache
    $cachedKaanRoot = Get-Variable -Name 'KaanUtilCachedRoot' -Scope Global -ValueOnly -ErrorAction Ignore
    if ($cachedKaanRoot -and (Test-Path -LiteralPath $cachedKaanRoot -PathType Container)) {
        return $cachedKaanRoot
    }

    $candidateDirs = @()
    if ($env:KAANUTIL_HOME) { $candidateDirs += $env:KAANUTIL_HOME }
    $candidateDirs += @(
        (Join-Path $env:USERPROFILE 'Desktop\KaanUtil'),
        (Join-Path $env:USERPROFILE 'Desktop\kaanutil'),
        (Join-Path $env:USERPROFILE 'Downloads\KaanUtil\KaanUtil'),
        (Join-Path $env:USERPROFILE 'Downloads\KaanUtil'),
        (Join-Path $env:USERPROFILE 'Desktop\Kaan Proje\kaanutil'),
        (Join-Path $env:LOCALAPPDATA 'KaanUtil')
    )
    $shellDesktop = Get-KaanProfileShellFolder -Name 'Desktop'
    $shellDocuments = Get-KaanProfileShellFolder -Name 'MyDocuments'
    if (-not [string]::IsNullOrWhiteSpace($shellDesktop)) {
        $candidateDirs += @(
            (Join-Path $shellDesktop 'KaanUtil'),
            (Join-Path $shellDesktop 'kaanutil'),
            (Join-Path $shellDesktop 'Kaan Proje\kaanutil')
        )
    }
    if (-not [string]::IsNullOrWhiteSpace($shellDocuments)) {
        $candidateDirs += (Join-Path $shellDocuments 'KaanUtil')
    }
    $profRoot = Get-KaanProfileRoot
    if ($profRoot) { $candidateDirs += $profRoot }

    foreach ($cand in $candidateDirs) {
        if (-not [string]::IsNullOrWhiteSpace($cand) -and (Test-Path -LiteralPath (Join-Path $cand 'functions') -PathType Container)) {
            $resolved = (Resolve-Path -LiteralPath $cand).Path
            $global:KaanUtilCachedRoot = $resolved
            return $resolved
        }
    }
    foreach ($cand in $candidateDirs) {
        if (-not [string]::IsNullOrWhiteSpace($cand) -and (Test-Path -LiteralPath (Join-Path $cand 'Start-KaanUtil.ps1') -PathType Leaf)) {
            $resolved = (Resolve-Path -LiteralPath $cand).Path
            $global:KaanUtilCachedRoot = $resolved
            return $resolved
        }
    }
    return $null
}

# -- 3. Administrator Privilege Verification
function global:Test-KaanProfileElevated {
    <#
    .SYNOPSIS
        Mevcut PowerShell surecinin Yonetici (Administrator) yetkisine sahip olup olmadigini dogrular.
    .DESCRIPTION
        WindowsIdentity ve WindowsPrincipal nesnelerini kullanarak Administrator rolunu denetler.
        Guvenli bellek yonetimi icin WindowsIdentity nesnesi try/finally icinde Dispose() edilir.
        -Command parametresi verildiginde ve yetki yoksa kullaniciya yonlendirici uyari basar.
        -DryRun parametresi varsa degisiklik yapilmayacagi icin $true dondurur.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Position = 0)]
        [string]$Command,

        [Parameter(Position = 1)]
        [object[]]$Arguments,

        [switch]$Quiet
    )

    # 1. -DryRun check: if passed in Arguments, allow non-elevated execution as preview
    if ($Arguments -and @($Arguments | Where-Object { [string]::Equals([string]$_, '-DryRun', [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0) {
        return $true
    }

    # 2. Native WindowsIdentity Administrator check with clean resource disposal
    $isAdmin = $false
    $identity = $null
    try {
        $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = [System.Security.Principal.WindowsPrincipal]::new($identity)
        $isAdmin = $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        $fbIdentity = $null
        try {
            $fbIdentity = [Security.Principal.WindowsIdentity]::GetCurrent()
            $principal = New-Object Security.Principal.WindowsPrincipal($fbIdentity)
            $isAdmin = $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
        } catch {
            $isAdmin = $false
        } finally {
            if ($null -ne $fbIdentity) { $fbIdentity.Dispose() }
        }
    } finally {
        if ($null -ne $identity) {
            $identity.Dispose()
        }
    }

    if ($isAdmin) {
        return $true
    }

    # 3. Inform user if Command was specified and not silenced
    if (-not [string]::IsNullOrWhiteSpace($Command) -and -not $Quiet) {
        Write-Host ("  [!] '$Command' yonetici kabugu ister; hicbir sey degistirilmedi. -DryRun ile onizleyebilirsiniz.") -ForegroundColor Yellow
        $argStr = if ($Arguments) { $Arguments -join ' ' } else { '' }
        Write-Host ("      Yonetici penceresinde calistirmak icin: yukselt $Command $argStr").TrimEnd() -ForegroundColor DarkGray
        if (Get-Command -Name 'Write-ArsenikTrace' -CommandType Function -ErrorAction SilentlyContinue) {
            Write-ArsenikTrace 'Elevation' "$Command yonetici yetkisi olmadan cagrildi; calistirilmadi."
        }
    }

    return $false
}

# -- 4. Dynamic Subsystem & Function Loader (Unified Subsystem & KaanUtil Bridge)
function global:Import-KaanProfileFunction {
    <#
    .SYNOPSIS
        Dinamik alt sistem ve fonksiyon yukleyici (Arsenik Subsystem & KaanUtil Bridge).
    .DESCRIPTION
        Iki modu destekler:
        1. Alt Sistem Modu: -Subsystem <ad> [-Function <ad>]
           $global:ArsenikLoadedSubsystems tablosunu kontrol eder. Alt sistem henuz yuklenmemisse
           subsystems\<ad>.ps1 dosyasini dot-source ile yukler ve yukleme zamanini kaydeder.
        2. Fonksiyon / Isim Modu: -Name <ad>
           Oturumdaki mevcut fonksiyonlari, Arsenik alt sistem komutlarini veya KaanUtil
           functions/ dizinindeki dosyalari dinamik olarak yukler.
    #>
    [CmdletBinding(DefaultParameterSetName = 'ByName')]
    [OutputType([bool])]
    param(
        [Parameter(ParameterSetName = 'ByName', Position = 0, Mandatory = $true)]
        [Alias('Command')]
        [string]$Name,

        [Parameter(ParameterSetName = 'BySubsystem', Mandatory = $true)]
        [string]$Subsystem,

        [Parameter(ParameterSetName = 'BySubsystem', Mandatory = $false)]
        [string]$Function
    )

    # Ensure ArsenikLoadedSubsystems hashtable exists
    if (-not (Test-Path 'Variable:global:ArsenikLoadedSubsystems') -or $null -eq $global:ArsenikLoadedSubsystems) {
        $global:ArsenikLoadedSubsystems = @{}
    }

    # -- MODE 1: Explicit Subsystem Loading (-Subsystem [ -Function ])
    if ($PSCmdlet.ParameterSetName -eq 'BySubsystem' -or (-not [string]::IsNullOrWhiteSpace($Subsystem))) {
        $subKey = $Subsystem.Trim().ToLowerInvariant()
        if ($subKey -cnotmatch '^[a-z0-9_-]+$') {
            Write-Host "  [HATA] Gecersiz alt sistem adi (yol gecisi engellendi): '$Subsystem'" -ForegroundColor Red
            return $false
        }
        if (-not $global:ArsenikLoadedSubsystems.ContainsKey($subKey)) {
            $root = Get-KaanProfileRoot
            if ([string]::IsNullOrWhiteSpace([string]$root)) {
                Write-Host "  [HATA] Arsenik profil kok dizini belirlenemedi ('$subKey')." -ForegroundColor Red
                return $false
            }
            $subsystemsDir = Join-Path $root 'subsystems'
            $subPath = Join-Path $subsystemsDir ($subKey + '.ps1')
            if (-not (Test-Path -LiteralPath $subPath -PathType Leaf)) {
                if (Get-Command -Name 'Write-ArsenikTrace' -CommandType Function -ErrorAction SilentlyContinue) {
                    Write-ArsenikTrace 'Subsystem' "Alt sistem dosyasi bulunamadi: $subPath"
                }
                Write-Host "  [HATA] Arsenik alt sistemi bulunamadi: $subPath" -ForegroundColor Red
                return $false
            }
            try {
                . $subPath
                $global:ArsenikLoadedSubsystems[$subKey] = [DateTime]::UtcNow
                if (Get-Command -Name 'Write-ArsenikTrace' -CommandType Function -ErrorAction SilentlyContinue) {
                    Write-ArsenikTrace 'Subsystem' "Alt sistem basariyla yuklendi: $subKey"
                }
            } catch {
                if (Get-Command -Name 'Write-ArsenikTrace' -CommandType Function -ErrorAction SilentlyContinue) {
                    Write-ArsenikTrace 'Subsystem' "Alt sistem yuklenirken hata: $($_.Exception.Message)"
                }
                Write-Host "  [HATA] Alt sistem '$subKey' yuklenirken hata olustu: $($_.Exception.Message)" -ForegroundColor Red
                return $false
            }
        }

        # If a specific function was requested, verify its existence
        if (-not [string]::IsNullOrWhiteSpace($Function)) {
            return [bool](Get-Command -Name $Function -CommandType Function -ErrorAction SilentlyContinue)
        }
        return $true
    }

    # -- MODE 2: Function Resolution by Name (-Name <string>)
    # 1. Fast-Path: Function already active in session (skip unloaded lazy stubs!)
    $existingCmd = Get-Command -Name $Name -CommandType Function -ErrorAction Ignore
    $isLazyStub = ($null -ne $existingCmd -and $null -ne $existingCmd.ScriptBlock -and $null -ne $existingCmd.ScriptBlock.Ast.Find({
        param($n)
        $n -is [System.Management.Automation.Language.CommandAst] -and
        [string]::Equals($n.GetCommandName(), 'Invoke-ArsenikLazy', [StringComparison]::OrdinalIgnoreCase)
    }, $true))
    if ($existingCmd -and -not $isLazyStub) {
        return $true
    }

    # 2. Check if $Name matches a known Arsenik subsystem
    $knownSubsystems = @('core', 'system', 'network', 'tools', 'help', 'ui', 'onidle')
    $nameLower = $Name.Trim().Replace('ı', 'i').Replace('İ', 'i').Replace('I', 'i').Replace('ç', 'c').Replace('Ç', 'c').Replace('ş', 's').Replace('Ş', 's').Replace('ğ', 'g').Replace('Ğ', 'g').Replace('ö', 'o').Replace('Ö', 'o').Replace('ü', 'u').Replace('Ü', 'u').ToLowerInvariant()
    if ($knownSubsystems -contains $nameLower) {
        return (Import-KaanProfileFunction -Subsystem $nameLower)
    }

    # 3. Known Subsystem Command Mapping Table
    $subsystemMap = @{
        'which'='core'; 'touch'='core'; 'grep'='core'; 'll'='core'; 'la'='core'; 'venv'='core';
        'arsenik-doktor'='core'; 'profil-saglik'='core'; 'Format-KaanProfileSize'='core';
        'gs'='core'; 'ga'='core'; 'gcommit'='core'; 'gp'='core'; 'gl'='core'; 'gd'='core'; 'gb'='core'; 'gco'='core'; 'gundo'='core';
        'Get-KaanProfileRoot'='core'; 'Get-KaanUtilRoot'='core'; 'Test-KaanProfileElevated'='core'; 'Import-KaanProfileFunction'='core'; 'Get-KaanProfileShellFolder'='core';
        'durum'='system'; 'uptime'='system'; 'admin'='system'; 'sudo'='system'; 'su'='system'; 'yukselt'='system';
        'guncelle'='system'; 'güncelle'='system'; '-guncelle'='system'; 'guncelle-tam'='system'; 'güncelle-tam'='system'; 'guncelle-sistem'='system'; 'güncelle-sistem'='system'; 'guncelle-full'='system'; 'güncelle-full'='system';
        'profil-bench'='core'; 'env-bul'='core'; 'git-ozet'='core'; 'zd'='core'; 'dosya-hash'='core';
        'Test-ArsenikLocalPlugin'='tools';
        'cliguncelle'='system'; 'cli-guncelle'='system'; 'cligüncelle'='system';
        'donanim-guncelle'='system'; 'donanım-güncelle'='system'; 'driverguncelle'='system'; 'driver-liste'='system'; 'sistem-saglik'='system'; 'sistem-sağlık'='system';
        'otokapat'='system'; 'iptalkapat'='system'; 'temizle'='system'; 'wau'='system';
        'bufferbloat'='network'; 'hiz-capraz'='network'; 'hiz-profil'='network'; 'hizcapraz'='network'; '-hiz-capraz'='network'; 'speedtest'='network'; 'librespeed'='network'; 'pingzero'='network';
        'fast'='network'; 'dnstest'='network'; 'dns-test'='network'; 'dnsleak'='network'; 'dns'='network'; 'dnsleaktest'='network'; 'flushdns'='network'; 'dns-temizle'='network'; 'nextdns-durum'='network';
        'ports'='network'; 'portlar'='network'; 'acik-portlar'='network'; 'suphe'='network'; 'killport'='network'; 'findport'='network';
        'myip'='network'; 'benim-ip'='network';
        'waveform'='network'; 'waveform-cli'='network'; 'waveform-test'='network';
        'dpi'='network'; 'dpi-durum'='network'; 'sansur-tara'='network'; 'dpi-tara'='network'; 'dpi-baslat'='network'; 'dpi-durdur'='network';
        'arsenik-eklenti'='tools'; 'get-arseniklocalplugin'='tools'; 'invoke-arseniklocalpluginload'='tools';
        'Invoke-ArsenikOnIdle'='onidle';
        'yardim'='help'
    }

    if ($subsystemMap.ContainsKey($nameLower)) {
        $targetSub = $subsystemMap[$nameLower]
        $null = Import-KaanProfileFunction -Subsystem $targetSub
        if (Get-Command -Name $Name -CommandType Function, Alias -ErrorAction SilentlyContinue) {
            return $true
        }
    }

    # 4. Fallback: External KaanUtil functions/ Directory AST Loader
    $functionsDir = $null
    $kRoot = Get-KaanUtilRoot
    if ($kRoot) {
        $candFDir = Join-Path $kRoot 'functions'
        if (Test-Path -LiteralPath $candFDir -PathType Container) {
            $functionsDir = $candFDir
        }
    }

    if (-not $functionsDir) {
        if (Get-Command -Name 'Write-ArsenikTrace' -CommandType Function -ErrorAction SilentlyContinue) {
            Write-ArsenikTrace 'KaanCommand' "$Name icin KaanUtil functions klasoru bulunamadi."
        }
        Write-Host "  [HATA] $Name icin KaanUtil kaynak klasoru (functions\) bulunamadi. KAANUTIL_HOME degiskenini ayarlayin." -ForegroundColor Red
        return $false
    }

    # Build or retrieve cached AST dictionary of functions
    $buildIndex = {
        $map = [System.Collections.Generic.Dictionary[string,string]]::new([StringComparer]::OrdinalIgnoreCase)
        $files = @(Get-ChildItem -LiteralPath $functionsDir -Recurse -Filter '*.ps1' -File -ErrorAction SilentlyContinue)
        foreach ($f in $files) { $map[$f.BaseName] = $f.FullName }
        $definition = [regex]::new('(?m)^[ \t]*function[ \t]+(?:global:|script:)?([A-Za-z][\w-]*)', [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
        foreach ($f in $files) {
            foreach ($match in $definition.Matches([System.IO.File]::ReadAllText($f.FullName))) {
                $fnName = $match.Groups[1].Value
                if (-not $map.ContainsKey($fnName)) { $map[$fnName] = $f.FullName }
            }
        }
        $global:KaanProfileFunctionIndex = [pscustomobject]@{ Root = $functionsDir; Map = $map }
    }

    $cache = Get-Variable -Name 'KaanProfileFunctionIndex' -Scope Global -ValueOnly -ErrorAction Ignore
    if ($null -eq $cache -or -not [string]::Equals([string]$cache.Root, $functionsDir, [StringComparison]::OrdinalIgnoreCase) -or -not $cache.Map.ContainsKey($Name)) {
        & $buildIndex
    }
    $index = $global:KaanProfileFunctionIndex.Map
    if (-not $index.ContainsKey($Name)) {
        Write-Host "  [HATA] $Name bu KaanUtil klasorunde yok: $functionsDir" -ForegroundColor Red
        return $false
    }

    try {
        $sources = [System.Collections.Generic.List[string]]::new()
        $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $queue = [System.Collections.Generic.Queue[string]]::new()
        $queue.Enqueue($index[$Name])
        while ($queue.Count -gt 0) {
            $path = $queue.Dequeue()
            if (-not $seen.Add($path)) { continue }
            $text = [System.IO.File]::ReadAllText($path)
            $tokens = $null
            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$parseErrors)
            if ($parseErrors -and $parseErrors.Count -gt 0) { throw "$path ayristirilamadi: $($parseErrors[0].Message)" }
            $sources.Add($text)
            foreach ($cmdAst in $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true)) {
                $cmdName = $cmdAst.GetCommandName()
                if ($cmdName -and $index.ContainsKey($cmdName)) { $queue.Enqueue($index[$cmdName]) }
            }
            foreach ($strAst in $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true)) {
                $strVal = $strAst.Value
                if ($strVal -and $index.ContainsKey($strVal)) { $queue.Enqueue($index[$strVal]) }
            }
        }

        $module = New-Module -Name "KaanUtil.$Name" -ArgumentList @($sources.ToArray(), $Name) -ScriptBlock {
            param([string[]]$Sources, [string]$Export)
            foreach ($src in $Sources) { . ([scriptblock]::Create($src)) }
            Export-ModuleMember -Function $Export
        }
        Import-Module -ModuleInfo $module -Global -Force
    } catch {
        if (Get-Command -Name 'Write-ArsenikTrace' -CommandType Function -ErrorAction SilentlyContinue) {
            Write-ArsenikTrace 'KaanCommand' "$Name yuklenemedi: $($_.Exception.Message)"
        }
        Write-Host "  [HATA] $Name yuklenemedi: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
    return [bool](Get-Command -Name $Name -CommandType Function -ErrorAction Ignore)
}

# -- 5. Size Formatting Utility
function global:Format-KaanProfileSize {
    <#
    .SYNOPSIS
        Bayt degerlerini B, K, M, G formatinda okunabilir metne donusturur.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Position = 0, ValueFromPipeline = $true)]
        [long]$Bytes
    )
    process {
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        if ($Bytes -ge 1TB) { return (($Bytes / 1TB).ToString('0.0', $inv) + 'T') }
        if ($Bytes -ge 1GB) { return (($Bytes / 1GB).ToString('0.0', $inv) + 'G') }
        if ($Bytes -ge 1MB) { return (($Bytes / 1MB).ToString('0.0', $inv) + 'M') }
        if ($Bytes -ge 1KB) { return (($Bytes / 1KB).ToString('0.0', $inv) + 'K') }
        return "${Bytes}B"
    }
}

# -- 6. Unix-Style CLI Utilities
function global:which {
    <#
    .SYNOPSIS
        Bir komutun nereden calistigini gosterir (Linux which). -a: tum eslesmeler, oncelik sirasiyla.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0, ValueFromPipeline = $true, ValueFromRemainingArguments = $true)]
        [ArgumentCompleter({
            param($commandName, $parameterName, $wordToComplete)
            $null = $commandName, $parameterName
            $savedCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
                Get-Command -Name ([WildcardPattern]::Escape($wordToComplete) + '*') -ErrorAction Ignore | ForEach-Object { $_.Name } |
                    Where-Object { $_ -notmatch '[\*\?\[\]]' } | Sort-Object -Unique | Select-Object -First 100
            } finally {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = $savedCulture
            }
        })]
        [object[]]$Name,
        [Alias('a')][switch]$All
    )
    process {
        foreach ($commandName in @($Name | ForEach-Object { $_ } | ForEach-Object { [string]$_ })) {
            $found = @(Get-Command -Name $commandName -All:$All -ErrorAction SilentlyContinue)
            if (-not $All) { $found = @($found | Select-Object -First 1) }
            if ($found.Count -eq 0) {
                Write-Warning "'$commandName' bulunamadi."
                continue
            }
            foreach ($command in $found) {
                $location = switch ([string]$command.CommandType) {
                    'Application'    { $command.Source }
                    'ExternalScript' { $command.Source }
                    'Alias'          { "-> $($command.Definition)" }
                    default          { if ($command.Source) { $command.Source } else { '(profil / oturum)' } }
                }
                [pscustomobject]@{ Ad = $command.Name; Tur = [string]$command.CommandType; Konum = $location }
            }
        }
    }
}

function global:touch {
    <#
    .SYNOPSIS
        Dosya yoksa bos olarak olusturur; varsa (dosya ya da dizin) degistirilme zamanini simdi yapar.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false, Position = 0, ValueFromPipeline = $true, ValueFromRemainingArguments = $true)]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Path
    )
    process {
        if ($null -eq $Path -or @($Path).Count -eq 0) { return }
        foreach ($item in @($Path | ForEach-Object { $_ } | Where-Object { $null -ne $_ -and [string]$_ -ne '' } | ForEach-Object { if ($_ -is [System.IO.FileSystemInfo]) { $_.FullName } else { [string]$_ } })) {
            $provider = $null
            $drive = $null
            $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($item, [ref]$provider, [ref]$drive)
            if ($provider.Name -ne 'FileSystem') {
                Write-Warning "touch '$item': yalniz dosya sisteminde calisir (bulunulan konum: $($provider.Name))."
                continue
            }
            try {
                if ([System.IO.Directory]::Exists($fullPath)) {
                    [System.IO.Directory]::SetLastWriteTime($fullPath, [DateTime]::Now)
                } elseif ([System.IO.File]::Exists($fullPath)) {
                    [System.IO.File]::SetLastWriteTime($fullPath, [DateTime]::Now)
                } else {
                    [System.IO.File]::Create($fullPath).Dispose()
                }
            } catch {
                Write-Warning "touch '$item': $($_.Exception.Message)"
            }
        }
    }
}

function global:grep {
    <#
    .SYNOPSIS
        Metin arar (Linux grep): dosyalarda veya boru hattindan gelen ciktida.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$Pattern,
        [Parameter(Position = 1, ValueFromRemainingArguments = $true)][object[]]$Path,
        [Alias('i')][switch]$IgnoreCase,
        [Alias('v')][switch]$Invert,
        [Alias('r')][switch]$Recurse,
        [Alias('F')][switch]$Fixed,
        [Parameter(ValueFromPipeline = $true)][psobject]$InputObject
    )
    begin {
        $search = @{ Pattern = $Pattern; CaseSensitive = -not $IgnoreCase; NotMatch = [bool]$Invert; SimpleMatch = [bool]$Fixed }
        $objects = [System.Collections.Generic.List[object]]::new()
        $textPipe = $null
        $sawText = $false
        $invariant = [System.Globalization.CultureInfo]::InvariantCulture
    }
    process {
        if ($null -eq $InputObject -or @($Path | Where-Object { $_ }).Count -gt 0) { return }
        if ($InputObject -is [string]) {
            $sawText = $true
            $previousCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
            if ($IgnoreCase) { [System.Threading.Thread]::CurrentThread.CurrentCulture = $invariant }
            try {
                if ($null -eq $textPipe) {
                    $textPipe = { Select-String @search }.GetSteppablePipeline([System.Management.Automation.CommandOrigin]::Internal)
                    $textPipe.Begin($PSCmdlet)
                }
                $textPipe.Process($InputObject)
            } finally {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = $previousCulture
            }
        } else {
            $objects.Add($InputObject)
        }
    }
    end {
        $Path = @($Path | ForEach-Object { $_ } | ForEach-Object { [string]$_ } | Where-Object { $_ })
        if ($Path.Count -eq 0 -and $objects.Count -eq 0 -and -not $sawText) {
            Write-Warning "Kullanim: grep <desen> <dosya...>  veya  <komut> | grep <desen>"
            return
        }
        $previousCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
        if ($IgnoreCase) { [System.Threading.Thread]::CurrentThread.CurrentCulture = $invariant }
        try {
            if ($null -ne $textPipe) { $textPipe.End() }
            if ($Path.Count -gt 0) {
                if ($Recurse) {
                    $expandedPaths = New-Object System.Collections.Generic.List[string]
                    foreach ($pItem in $Path) {
                        if ([System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters([string]$pItem)) {
                            foreach ($rp in @(Resolve-Path -Path $pItem -ErrorAction SilentlyContinue)) {
                                $expandedPaths.Add($rp.ProviderPath)
                            }
                        } else {
                            $expandedPaths.Add([string]$pItem)
                        }
                    }
                    $dirPaths = @($expandedPaths | Where-Object { Test-Path -LiteralPath $_ -PathType Container })
                    $filePaths = @($expandedPaths | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
                    if ($dirPaths.Count -gt 0) {
                        Get-ChildItem -LiteralPath $dirPaths -Recurse -File -ErrorAction SilentlyContinue | Select-String @search
                    }
                    if ($filePaths.Count -gt 0) {
                        Select-String -LiteralPath $filePaths @search
                    }
                } else {
                    Select-String -Path $Path @search
                }
            } elseif ($objects.Count -gt 0) {
                $objects | Out-String -Stream | Select-String @search
            }
        } finally {
            if ($null -ne $textPipe -and $textPipe -is [System.IDisposable]) { $textPipe.Dispose() }
            [System.Threading.Thread]::CurrentThread.CurrentCulture = $previousCulture
        }
    }
}

# ll / la are defined in root Microsoft.PowerShell_profile.ps1 (eza-powered with fallback).
# Do not redefine them here so loading core.ps1 never shadows eza.

function global:arsenik-doktor {
    <#
    .SYNOPSIS
        Arsenik CLI profil saglik, yuklu alt sistem ve arac envanteri panosu.
    #>
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name.')]
    param(
        [switch]$Json
    )

    $uiLoaded = (Test-Path -LiteralPath 'Variable:global:ArsenikUiLoaded') -and [bool](Get-Variable -Name 'ArsenikUiLoaded' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)
    if (-not $Json -and -not $uiLoaded) {
        $uiPath = Join-Path $PSScriptRoot 'ui.ps1'
        if (Test-Path -LiteralPath $uiPath -PathType Leaf) { . $uiPath }
    }

    $isAdmin = Test-KaanProfileElevated -Quiet
    $loadedDict = if (Test-Path -LiteralPath 'Variable:global:ArsenikLoadedSubsystems') { (Get-Variable -Name 'ArsenikLoadedSubsystems' -Scope Global -ValueOnly -ErrorAction SilentlyContinue) } else { $null }
    $loadedKeys = @(if ($loadedDict -is [System.Collections.IDictionary] -and $loadedDict.Count -gt 0) { $loadedDict.Keys | Sort-Object })
    $loadedMods = if ($loadedKeys.Count -gt 0) { $loadedKeys -join ', ' } else { '(henuz yok)' }

    $traceList = @(if (Test-Path -LiteralPath 'Variable:global:ArsenikProfileTrace') { (Get-Variable -Name 'ArsenikProfileTrace' -Scope Global -ValueOnly -ErrorAction SilentlyContinue) })
    $traceCount = $traceList.Count
    $traceErrCount = if ($traceCount -gt 0) {
        $tRxOpts = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
        @($traceList | Where-Object { [regex]::IsMatch([string]$_, '\b(?:fail|failed|error|hata|not found|recursion|exception|hatasi)\b', $tRxOpts) }).Count
    } else { 0 }
    $cp = [Console]::OutputEncoding.CodePage

    $tools = @(
        @{ Name = 'pwsh';       Cmd = 'pwsh.exe';           Args = @('--version') },
        @{ Name = 'winget';     Cmd = 'winget.exe';         Args = @('--version') },
        @{ Name = 'git';        Cmd = 'git.exe';            Args = @('--version') },
        @{ Name = 'eza';        Cmd = 'eza.exe';            Args = @('--version') },
        @{ Name = 'bat';        Cmd = 'bat.exe';            Args = @('--version') },
        @{ Name = 'fzf';        Cmd = 'fzf.exe';            Args = @('--version') },
        @{ Name = 'zoxide';     Cmd = 'zoxide.exe';         Args = @('--version') },
        @{ Name = 'rg';         Cmd = 'rg.exe';             Args = @('--version') },
        @{ Name = 'fd';         Cmd = 'fd.exe';             Args = @('--version') },
        @{ Name = 'gh';         Cmd = 'gh.exe';             Args = @('--version') },
        @{ Name = 'delta';      Cmd = 'delta.exe';          Args = @('--version') },
        @{ Name = 'starship';   Cmd = 'starship.exe';       Args = @('--version') },
        @{ Name = 'lazygit';    Cmd = 'lazygit.exe';        Args = @('--version') },
        @{ Name = 'nextdns';    Cmd = 'nextdns.exe';        Args = @('version') },
        @{ Name = 'bun';        Cmd = 'bun.exe';            Args = @('--version') },
        @{ Name = 'speedtest';  Cmd = 'speedtest.exe';      Args = @('--version') },
        @{ Name = 'librespeed'; Cmd = 'librespeed-cli.exe'; Args = @('--version') },
        @{ Name = 'iperf3';     Cmd = 'iperf3.exe';         Args = @('--version') },
        @{ Name = 'node';       Cmd = 'node.exe';           Args = @('--version') },
        @{ Name = 'python';     Cmd = 'python.exe';         Args = @('--version') },
        @{ Name = 'uv';         Cmd = 'uv.exe';             Args = @('--version') },
        @{ Name = 'cargo';      Cmd = 'cargo.exe';          Args = @('--version') },
        @{ Name = 'yt-dlp';     Cmd = 'yt-dlp.exe';         Args = @('--version') },
        @{ Name = 'ffmpeg';     Cmd = 'ffmpeg.exe';         Args = @('-version') }
    )

    $toolRows = [System.Collections.Generic.List[object]]::new()
    $hadLastExit = Test-Path -LiteralPath 'Variable:\global:LASTEXITCODE'
    $savedLastExit = if ($hadLastExit) { $global:LASTEXITCODE } else { $null }
    try {
        foreach ($tool in $tools) {
            $found = if ($tool.Cmd -eq 'python.exe') {
                Get-Command -Name $tool.Cmd -CommandType Application -All -ErrorAction Ignore | Where-Object { $_.Source -notmatch '(?i)\\WindowsApps\\python\.exe$' } | Select-Object -First 1
            } else {
                Get-Command -Name $tool.Cmd -ErrorAction Ignore | Select-Object -First 1
            }
            if ($found) {
                $ver = ''
                try {
                    $PSNativeCommandUseErrorActionPreference = $false
                    $raw = (& $found.Source @($tool.Args) 2>$null | Select-Object -First 1)
                    if ($raw) { $ver = ([string]$raw).Trim() }
                } catch { $null = $_ }
                $toolRows.Add([ordered]@{
                    Name      = $tool.Name
                    Installed = $true
                    Path      = [string]$found.Source
                    Version   = $ver
                })
            } else {
                $toolRows.Add([ordered]@{
                    Name      = $tool.Name
                    Installed = $false
                    Path      = $null
                    Version   = $null
                })
            }
        }
    } finally {
        if ($hadLastExit) {
            $global:LASTEXITCODE = $savedLastExit
        } else {
            Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore
        }
    }

    if ($Json) {
        return ([ordered]@{
            PSVersion        = [string]$PSVersionTable.PSVersion
            PSEdition        = [string]$PSVersionTable.PSEdition
            Pid              = $PID
            IsAdmin          = [bool]$isAdmin
            CodePage         = $cp
            EncodingName     = [Console]::OutputEncoding.EncodingName
            LoadedSubsystems = @($loadedKeys)
            TraceCount       = $traceCount
            TraceErrorCount  = $traceErrCount
            Tools            = @($toolRows.ToArray())
        } | ConvertTo-Json -Depth 4)
    }

    $t = (Get-Variable -Name 'ArsenikTheme' -Scope Global -ValueOnly -ErrorAction SilentlyContinue)

    Write-ArsenikBanner -Title 'ARSENIK DOKTOR | Profil Saglik & Arac Envanteri' -Subtitle ("PowerShell {0} ({1}) | PID: {2}" -f $PSVersionTable.PSVersion, $PSVersionTable.PSEdition, $PID) -Accent 'Cyan'

    Write-ArsenikSection -Title 'OTURUM & PROFIL' -Accent 'Blue'
    Write-ArsenikKV -Key 'Yetki'            -Value $(if ($isAdmin) { 'Yonetici [ADMIN]' } else { 'Standart Kullanici' }) -ValueColor $(if ($isAdmin) { 'Green' } else { 'Amber' })
    Write-ArsenikKV -Key 'Konsol Kodlama'   -Value ("CodePage {0} ({1})" -f $cp, [Console]::OutputEncoding.EncodingName) -ValueColor $(if ($cp -eq 65001) { 'Green' } else { 'Amber' })
    Write-ArsenikKV -Key 'Yuklu AltSistem'  -Value $loadedMods -ValueColor 'Cyan'
    $traceSummary = if ($traceErrCount -eq 0) { "0 hata ({0} bilgi)" -f $traceCount } else { "{0} hata / {1} kayit (incele: kaantrace)" -f $traceErrCount, $traceCount }
    Write-ArsenikKV -Key 'Trace Gunlugu'    -Value $traceSummary -ValueColor $(if ($traceErrCount -eq 0) { 'Green' } else { 'Amber' })
    Write-ArsenikSectionEnd

    Write-ArsenikSection -Title 'CLI ARAC ENVANTERI' -Accent 'Purple'
    foreach ($tr in $toolRows) {
        if ($tr.Installed) {
            $badge = Format-ArsenikBadge -Text 'OK' -Level 'OK'
            $verShort = Format-ArsenikTruncate -Text ([string]$tr.Version) -MaxLength 44
            Write-Host ("  {0} {1,-12}{2} {3}{4}{2}" -f $badge, $tr.Name, $t.Reset, $t.Text, $verShort)
        } else {
            $badge = Format-ArsenikBadge -Text 'YOK' -Level 'Skip'
            Write-Host ("  {0} {1,-12}{2} {3}PATH icinde bulunamadi{2}" -f $badge, $tr.Name, $t.Reset, $t.Muted)
        }
    }
    Write-ArsenikSectionEnd
    Write-Host ''
}

function global:venv {
    <#
    .SYNOPSIS
        Bulunulan dizindeki Python sanal ortamini (.venv, venv, env) otomatik aktiflestirir.
    #>
    [CmdletBinding()]
    param()
    $candidates = @('.\.venv\Scripts\Activate.ps1', '.\venv\Scripts\Activate.ps1', '.\env\Scripts\Activate.ps1')
    foreach ($p in $candidates) {
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            try {
                . $p
                Write-Host "  [OK] Aktif: $p" -ForegroundColor Green
            } catch {
                Write-Warning ("Sanal ortam aktiflestirilemedi ($p): $($_.Exception.Message)")
            }
            return
        }
    }
    Write-Host "  [!] .venv klasoru bulunamadi." -ForegroundColor Yellow
}

# -- 7. Git Fast Shortcuts (Invariant Arguments Preservation)
function global:gs { git status -sb @args }
function global:ga { if ($args.Count -gt 0) { git add @args } else { git add -A } }
function global:gcommit { if ($args.Count -gt 0) { git commit -m ($args -join ' ') } else { git commit -m "update" } }
function global:gp { git push @args }
function global:gl { git log --oneline -n 10 @args }
function global:gd { git diff @args }
function global:gb { if ($args.Count -gt 0) { git branch @args } else { git branch -a } }
function global:gco { if ($args.Count -gt 0) { git checkout @args } else { git checkout main } }
function global:gundo {
    if (-not (Get-Command -Name 'git' -CommandType Application -ErrorAction SilentlyContinue)) {
        Write-Host "  [!] git bulunamadi." -ForegroundColor Yellow
        return
    }
    $global:LASTEXITCODE = -1
    git reset --soft HEAD~1
    if ($? -and $LASTEXITCODE -eq 0) {
        Write-Host "  [OK] Son commit geri alindi (degisiklikler staged korundu)." -ForegroundColor Green
    } else {
        Write-Host "  [!] Son commit geri alinamadi (git deposu veya onceki commit yok)." -ForegroundColor Yellow
    }
}

# -- 8. Modern Profile Diagnostics & Productivity Helpers (Lazy-Loaded, -Json Safe)
function global:profil-bench {
    <#
    .SYNOPSIS
        Aktif PowerShell profilinin soguk acilis suresini (SLA: PS 5.1 < 100 ms, PS 7+ < 200 ms) olcer.
    #>
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name.')]
    param(
        [ValidateRange(1, 10)]
        [int]$Iterations = 3,
        [switch]$Json
    )

    $profRoot = if (Get-Command -Name 'Get-KaanProfileRoot' -CommandType Function -ErrorAction SilentlyContinue) {
        Get-KaanProfileRoot
    } else { '' }
    $profScript = ''
    if (Test-Path -LiteralPath 'Variable:global:ArsenikProfileRoot') {
        $arRoot = [string](Get-Variable -Name 'ArsenikProfileRoot' -Scope Global -ValueOnly -ErrorAction Ignore)
        if ($arRoot -and (Test-Path -LiteralPath (Join-Path $arRoot 'Microsoft.PowerShell_profile.ps1') -PathType Leaf)) {
            $profScript = Join-Path $arRoot 'Microsoft.PowerShell_profile.ps1'
        }
    }
    if (-not $profScript -and $profRoot -and (Test-Path -LiteralPath (Join-Path $profRoot 'assets\KaanProfile.ps1') -PathType Leaf)) {
        $profScript = Join-Path $profRoot 'assets\KaanProfile.ps1'
    }
    if (-not $profScript -and $PROFILE -and (Test-Path -LiteralPath ([string]$PROFILE) -PathType Leaf)) {
        $profScript = [string]$PROFILE
    }

    $targetSla = if ($PSVersionTable.PSVersion.Major -ge 7) { 200 } else { 100 }
    $samples = [System.Collections.Generic.List[double]]::new()
    $hostExe = (Get-Process -Id $PID).Path
    if (-not $hostExe -or [System.IO.Path]::GetFileName($hostExe) -notin @('pwsh.exe', 'powershell.exe')) {
        $hostExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
    }

    if ($profScript) {
        $hadBenchExit = Test-Path -LiteralPath 'Variable:\global:LASTEXITCODE'
        $prevBenchExit = if ($hadBenchExit) { $global:LASTEXITCODE } else { $null }
        try {
            $escapedProf = $profScript.Replace("'", "''")
            $probeCode = "`$sw=[Diagnostics.Stopwatch]::StartNew(); . '$escapedProf'; `$sw.Stop(); [Console]::WriteLine([math]::Round(`$sw.Elapsed.TotalMilliseconds, 2).ToString([Globalization.CultureInfo]::InvariantCulture))"
            $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($probeCode))
            for ($i = 0; $i -lt $Iterations; $i++) {
                try {
                    $outLine = (& $hostExe -NoLogo -NoProfile -NonInteractive -EncodedCommand $enc 2>$null | Select-Object -Last 1)
                    $msVal = 0.0
                    if ([double]::TryParse(([string]$outLine).Trim(), [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$msVal)) {
                        $samples.Add($msVal)
                    }
                } catch { $null = $_ }
            }
        } finally {
            if ($hadBenchExit) { $global:LASTEXITCODE = $prevBenchExit } else { Remove-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore }
        }
    }

    $avgMs = 0.0; $minMs = 0.0; $maxMs = 0.0
    if ($samples.Count -gt 0) {
        $st = $samples | Measure-Object -Minimum -Average -Maximum
        $avgMs = [math]::Round([double]$st.Average, 2)
        $minMs = [math]::Round([double]$st.Minimum, 2)
        $maxMs = [math]::Round([double]$st.Maximum, 2)
    }
    $loadedDict = if (Test-Path -LiteralPath 'Variable:global:ArsenikLoadedSubsystems') { Get-Variable -Name 'ArsenikLoadedSubsystems' -Scope Global -ValueOnly -ErrorAction Ignore } else { $null }
    $loadedKeys = @(if ($loadedDict -is [System.Collections.IDictionary] -and $loadedDict.Count -gt 0) { $loadedDict.Keys | Sort-Object })
    $slaPass = ($samples.Count -gt 0) -and ($avgMs -lt $targetSla)

    if ($Json) {
        return ([ordered]@{
            PSVersion        = [string]$PSVersionTable.PSVersion
            PSEdition        = [string]$PSVersionTable.PSEdition
            ProfilePath      = $profScript
            Iterations       = $samples.Count
            SamplesMs        = @($samples.ToArray())
            MinMs            = $minMs
            AvgMs            = $avgMs
            MaxMs            = $maxMs
            TargetSlaMs      = $targetSla
            SlaPass          = [bool]$slaPass
            LoadedSubsystems = @($loadedKeys)
        } | ConvertTo-Json -Depth 4)
    }

    $useUi = [bool](Get-Command -Name 'Write-ArsenikSection' -CommandType Function -ErrorAction SilentlyContinue)
    if ($useUi) {
        Write-ArsenikSection -Title 'PROFIL ACILIS BENCHMARK' -Accent 'Cyan'
        Write-ArsenikKV -Key 'Motor'       -Value ("PS {0} ({1})" -f $PSVersionTable.PSVersion, $PSVersionTable.PSEdition) -ValueColor 'Text'
        Write-ArsenikKV -Key 'Profil'      -Value $(if ($profScript) { $profScript } else { '(bulunamadi)' }) -ValueColor 'Muted'
        Write-ArsenikKV -Key 'Olcumler'    -Value ("Min {0} ms | Ort {1} ms | Maks {2} ms ({3} tur)" -f $minMs, $avgMs, $maxMs, $samples.Count) -ValueColor $(if ($slaPass) { 'Green' } else { 'Amber' })
        Write-ArsenikKV -Key 'SLA (<ms)'   -Value ("{0} ms -> {1}" -f $targetSla, $(if ($slaPass) { 'PASS' } else { 'YAVAS' })) -ValueColor $(if ($slaPass) { 'Green' } else { 'Red' })
        Write-ArsenikSectionEnd
        Write-Host ''
    } else {
        Write-Host ("  [PROFIL-BENCH] PS {0} | Min={1}ms Avg={2}ms Max={3}ms | SLA<{4}ms: {5}" -f $PSVersionTable.PSVersion, $minMs, $avgMs, $maxMs, $targetSla, $slaPass) -ForegroundColor $(if ($slaPass) { 'Green' } else { 'Yellow' })
    }
}

function global:env-bul {
    <#
    .SYNOPSIS
        Ortam degiskenlerini ve PATH girdilerini filtreler; sir/token degerlerini otomatik maskeler (-Json destekli).
    #>
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name.')]
    param(
        [Parameter(Position = 0)]
        [string]$Filter = '',
        [switch]$PathOnly,
        [switch]$DeadOnly,
        [switch]$Json
    )

    $filterNorm = if ($Filter) { $Filter.Trim().ToLowerInvariant() } else { '' }
    $secretNameRx = '(?i)(?:KEY|TOKEN|SECRET|PASS|PWD|AUTH|HASH|SESSION|CRED|CERT|COOKIE|PRIVATE|(?:^|_)PAT$|CONN|DSN|WEBHOOK|BEARER|JWT|SMTP|DATABASE_URL|REDIS_URL|MONGO|POSTGRES)'
    $secretValRx = '(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{16,}|(?:AKIA|ASIA)[0-9A-Z]{16}|AIza[0-9A-Za-z\-_]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|glpat-[A-Za-z0-9_-]{20,}|://[^:/\s]+:[^@/\s]+@)'

    $envRows = [System.Collections.Generic.List[object]]::new()
    if (-not $PathOnly -and -not $DeadOnly) {
        $allVars = [Environment]::GetEnvironmentVariables()
        foreach ($k in ($allVars.Keys | Sort-Object)) {
            $kStr = [string]$k
            $vStr = [string]$allVars[$k]
            $isSecret = [regex]::IsMatch($kStr, $secretNameRx, [System.Text.RegularExpressions.RegexOptions]::CultureInvariant) -or
                        [regex]::IsMatch($vStr, $secretValRx, [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)
            if ($filterNorm) {
                $matchName = $kStr.ToLowerInvariant().Contains($filterNorm)
                $matchVal = (-not $isSecret) -and $vStr.ToLowerInvariant().Contains($filterNorm)
                if (-not $matchName -and -not $matchVal) { continue }
            }
            $envRows.Add([pscustomobject]@{
                Name     = $kStr
                Value    = if ($isSecret) { '<REDACTED>' } else { $vStr }
                Redacted = [bool]$isSecret
            })
        }
    }

    $pathRows = [System.Collections.Generic.List[object]]::new()
    if ($PathOnly -or $DeadOnly -or -not $filterNorm) {
        $seenPaths = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $rawPath = [string]([Environment]::GetEnvironmentVariable('PATH'))
        foreach ($seg in ($rawPath -split ';')) {
            $trimmed = $seg.Trim().Trim('"')
            if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }
            $expanded = [Environment]::ExpandEnvironmentVariables($trimmed)
            $checkPath = if ([System.IO.Path]::IsPathRooted($expanded)) { $expanded } else { Join-Path $PWD.Path $expanded }
            if ($filterNorm -and -not $trimmed.ToLowerInvariant().Contains($filterNorm) -and -not $expanded.ToLowerInvariant().Contains($filterNorm)) {
                continue
            }
            $exists = try { [System.IO.Directory]::Exists($checkPath) } catch { $false }
            $normDup = $checkPath.Replace('/', '\').TrimEnd('\')
            if ([string]::IsNullOrWhiteSpace($normDup)) { $normDup = $checkPath }
            $isDup = -not $seenPaths.Add($normDup)
            if ($DeadOnly -and $exists) { continue }
            $pathRows.Add([pscustomobject]@{
                Path      = $trimmed
                Expanded  = $checkPath
                Exists    = [bool]$exists
                Duplicate = [bool]$isDup
            })
        }
    }

    if ($Json) {
        return ([ordered]@{
            Filter        = $Filter
            PathOnly      = [bool]$PathOnly
            DeadOnly      = [bool]$DeadOnly
            EnvCount      = $envRows.Count
            PathCount     = $pathRows.Count
            DeadPathCount = @($pathRows | Where-Object { -not $_.Exists }).Count
            DuplicateCount = @($pathRows | Where-Object { $_.Duplicate }).Count
            Variables     = @($envRows.ToArray())
            PathEntries   = @($pathRows.ToArray())
        } | ConvertTo-Json -Depth 4)
    }

    $useUi = [bool](Get-Command -Name 'Write-ArsenikSection' -CommandType Function -ErrorAction SilentlyContinue)
    if ($useUi) {
        Write-ArsenikSection -Title 'ORTAM & PATH DENETIMI' -Accent 'Cyan'
        foreach ($row in $envRows) {
            $valDisp = if ($row.Value.Length -gt 70) { $row.Value.Substring(0, 67) + '...' } else { $row.Value }
            Write-ArsenikKV -Key $row.Name -Value $valDisp -ValueColor $(if ($row.Redacted) { 'Amber' } else { 'Text' })
        }
        foreach ($pr in $pathRows) {
            $tags = @()
            if (-not $pr.Exists) { $tags += 'OLU' }
            if ($pr.Duplicate) { $tags += 'CIFTE' }
            $status = if ($tags.Count -gt 0) { '[' + ($tags -join ',') + '] ' } else { '[OK] ' }
            $col = if (-not $pr.Exists) { 'Red' } elseif ($pr.Duplicate) { 'Amber' } else { 'Green' }
            Write-ArsenikKV -Key 'PATH' -Value ($status + $pr.Path) -ValueColor $col
        }
        Write-ArsenikSectionEnd
        Write-Host ''
    } else {
        foreach ($row in $envRows) { Write-Host ("  {0} = {1}" -f $row.Name, $row.Value) }
        foreach ($pr in $pathRows) { Write-Host ("  PATH [{0}] {1}" -f $(if ($pr.Exists) { 'OK' } else { 'DEAD' }), $pr.Path) }
    }
}

function global:git-ozet {
    <#
    .SYNOPSIS
        Mevcut dizindeki Git deposunun dal, ahead/behind, dosya durumu ve son commit ozetini gosterir (-Json destekli).
    #>
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name.')]
    param(
        [switch]$Json
    )

    $gitCmds = @(Get-Command git.exe, git -ErrorAction SilentlyContinue)
    if ($gitCmds.Count -eq 0) {
        if ($Json) { return ([ordered]@{ InGitRepo = $false; Error = 'git bulunamadi' } | ConvertTo-Json -Depth 3) }
        Write-Warning 'git bulunamadi.'
        return
    }
    $gitCmd = $gitCmds[0]

    $locInfo = $ExecutionContext.SessionState.Path.CurrentLocation
    if ($locInfo.Provider.Name -ne 'FileSystem' -or [string]::IsNullOrWhiteSpace($locInfo.ProviderPath)) {
        if ($Json) { return ([ordered]@{ InGitRepo = $false; RepoRoot = $null } | ConvertTo-Json -Depth 3) }
        Write-Host '  [!] Mevcut dizin bir dosya sistemi Git deposu degil.' -ForegroundColor Yellow
        return
    }
    $cwd = $locInfo.ProviderPath

    $invokeGit = {
        param([string]$WorkDir, [string]$GitArgs)
        $p = $null
        try {
            $psi = [System.Diagnostics.ProcessStartInfo]::new()
            $psi.FileName = $gitCmd.Source
            $psi.Arguments = $GitArgs
            $psi.WorkingDirectory = $WorkDir
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
            $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
            $p = [System.Diagnostics.Process]::Start($psi)
            if ($null -eq $p) {
                return @{ ExitCode = -1; Lines = @() }
            }
            $errTask = $p.StandardError.ReadToEndAsync()
            $outText = $p.StandardOutput.ReadToEnd()
            if (-not $p.WaitForExit(5000)) {
                try { $p.Kill() } catch { $null = $_ }
                return @{ ExitCode = -1; Lines = @() }
            }
            try { $null = $errTask.Wait(1000) } catch { $null = $_ }
            $lines = @(if (-not [string]::IsNullOrEmpty($outText)) { $outText -split '\r?\n' })
            return @{ ExitCode = [int]$p.ExitCode; Lines = $lines }
        } catch {
            return @{ ExitCode = -1; Lines = @() }
        } finally {
            if ($p -is [System.IDisposable]) { $p.Dispose() }
        }
    }

    $repoRoot = ''
    $rootRes = & $invokeGit $cwd 'rev-parse --show-toplevel'
    if ($rootRes.ExitCode -eq 0 -and $rootRes.Lines.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace([string]$rootRes.Lines[0])) {
        $repoRoot = ([string]$rootRes.Lines[0]).Trim()
    }

    if ([string]::IsNullOrWhiteSpace($repoRoot)) {
        if ($Json) { return ([ordered]@{ InGitRepo = $false; RepoRoot = $null } | ConvertTo-Json -Depth 3) }
        Write-Host '  [!] Mevcut dizin bir Git deposu degil.' -ForegroundColor Yellow
        return
    }
    $branch = ''
    $brRes = & $invokeGit $repoRoot 'rev-parse --abbrev-ref HEAD'
    if ($brRes.ExitCode -eq 0 -and $brRes.Lines.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace([string]$brRes.Lines[0])) {
        $branch = ([string]$brRes.Lines[0]).Trim()
    }
    $upstream = ''
    $ahead = 0
    $behind = 0
    $upRes = & $invokeGit $repoRoot 'rev-parse --abbrev-ref --symbolic-full-name @{u}'
    if ($upRes.ExitCode -eq 0 -and $upRes.Lines.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace([string]$upRes.Lines[0])) {
        $upstream = ([string]$upRes.Lines[0]).Trim()
        $abRes = & $invokeGit $repoRoot 'rev-list --left-right --count HEAD...@{u}'
        if ($abRes.ExitCode -eq 0 -and $abRes.Lines.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace([string]$abRes.Lines[0])) {
            $parts = ([string]$abRes.Lines[0]).Trim() -split '\s+'
            if ($parts.Count -ge 2) {
                $null = [int]::TryParse($parts[0], [ref]$ahead)
                $null = [int]::TryParse($parts[1], [ref]$behind)
            }
        }
    }

    $staged = 0; $modified = 0; $untracked = 0
    $statusRes = & $invokeGit $repoRoot 'status --porcelain'
    if ($statusRes.ExitCode -eq 0) {
        foreach ($sl in $statusRes.Lines) {
            if ([string]::IsNullOrEmpty($sl) -or $sl.Length -lt 2) { continue }
            $x = $sl[0]; $y = $sl[1]
            if ($x -eq '?' -and $y -eq '?') { $untracked++ }
            else {
                if ($x -ne ' ') { $staged++ }
                if ($y -ne ' ') { $modified++ }
            }
        }
    }

    $recent = @()
    $logRes = & $invokeGit $repoRoot 'log --oneline -n 3'
    if ($logRes.ExitCode -eq 0) {
        $recent = @($logRes.Lines | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
    }

    $payload = [ordered]@{
        InGitRepo     = $true
        RepoRoot      = $repoRoot
        Branch        = $branch
        Upstream      = $upstream
        Ahead         = $ahead
        Behind        = $behind
        Staged        = $staged
        Modified      = $modified
        Untracked     = $untracked
        Clean         = ($staged -eq 0 -and $modified -eq 0 -and $untracked -eq 0)
        RecentCommits = @($recent)
    }

    if ($Json) { return ($payload | ConvertTo-Json -Depth 4) }

    $useUi = [bool](Get-Command -Name 'Write-ArsenikSection' -CommandType Function -ErrorAction SilentlyContinue)
    if ($useUi) {
        Write-ArsenikSection -Title 'GIT DEPO OZETI' -Accent 'Green'
        Write-ArsenikKV -Key 'Depo'     -Value $repoRoot -ValueColor 'Muted'
        $brLine = if ($upstream) { "$branch -> $upstream (+$ahead / -$behind)" } else { $branch }
        Write-ArsenikKV -Key 'Dal'      -Value $brLine -ValueColor 'Purple'
        $stLine = if ($payload.Clean) { 'Temiz (0 degisiklik)' } else { "Staged: $staged | Degisen: $modified | Izlenmeyen: $untracked" }
        Write-ArsenikKV -Key 'Durum'    -Value $stLine -ValueColor $(if ($payload.Clean) { 'Green' } else { 'Amber' })
        foreach ($c in $recent) { Write-ArsenikKV -Key 'Commit' -Value $c -ValueColor 'Text' }
        Write-ArsenikSectionEnd
        Write-Host ''
    } else {
        Write-Host ("  [GIT] {0} ({1}) | staged={2} modified={3} untracked={4}" -f $repoRoot, $branch, $staged, $modified, $untracked) -ForegroundColor Cyan
    }
}

function global:zd {
    <#
    .SYNOPSIS
        Dis bagimlilik gerektirmeyen frecency tabanli hizli dizin atlama araci (zoxide ilhamli, -Json destekli).
    #>
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name.')]
    param(
        [Parameter(Position = 0)]
        [string]$Query = '',
        [Alias('Add')]
        [string]$AddPath = '',
        [switch]$List,
        [switch]$Prune,
        [switch]$Json,
        [string]$StorePath = ''
    )

    $dbFile = if (-not [string]::IsNullOrWhiteSpace($StorePath)) {
        $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($StorePath.Trim())
    } else {
        $baseDir = if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) { $env:LOCALAPPDATA } else { [IO.Path]::GetTempPath() }
        Join-Path $baseDir 'ArsenikCLI\dir-frecency.json'
    }

    $entries = [System.Collections.Generic.List[object]]::new()
    if ([System.IO.File]::Exists($dbFile)) {
        try {
            $raw = [System.IO.File]::ReadAllText($dbFile, [System.Text.Encoding]::UTF8)
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $parsed = $raw | ConvertFrom-Json -ErrorAction Stop
                foreach ($row in @($parsed)) {
                    if ($null -ne $row -and $null -ne $row.PSObject.Properties['Path'] -and -not [string]::IsNullOrWhiteSpace([string]$row.Path)) {
                        $sc = if ($null -ne $row.PSObject.Properties['Score']) { [double]$row.Score } else { 1.0 }
                        $lu = if ($null -ne $row.PSObject.Properties['LastUtc'] -and -not [string]::IsNullOrWhiteSpace([string]$row.LastUtc)) { [string]$row.LastUtc } else { [DateTime]::UtcNow.ToString('o') }
                        $entries.Add([pscustomobject]@{ Path = [string]$row.Path; Score = $sc; LastUtc = $lu })
                    }
                }
            }
        } catch { $null = $_ }
    }

    $saveDb = {
        $dbDir = Split-Path -Parent $dbFile
        if ($dbDir -and -not [System.IO.Directory]::Exists($dbDir)) { $null = New-Item -ItemType Directory -Path $dbDir -Force }
        $jsonText = ConvertTo-Json -InputObject @($entries.ToArray()) -Depth 4
        [System.IO.File]::WriteAllText($dbFile, $jsonText, [System.Text.UTF8Encoding]::new($false))
    }

    $nowUtc = [DateTime]::UtcNow
    $calcRank = {
        param($Entry)
        $ageHours = 24.0
        $dto = [DateTimeOffset]::MinValue
        if ([DateTimeOffset]::TryParse([string]$Entry.LastUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$dto)) {
            $ageHours = [math]::Max(0.0, ($nowUtc - $dto.UtcDateTime).TotalHours)
        }
        $weight = if ($ageHours -lt 1.0) { 4.0 } elseif ($ageHours -lt 24.0) { 2.0 } elseif ($ageHours -lt 168.0) { 1.0 } else { 0.5 }
        return [math]::Round([double]$Entry.Score * $weight, 3)
    }

    if ($Prune) {
        $kept = [System.Collections.Generic.List[object]]::new()
        $removed = 0
        foreach ($e in $entries) {
            if ([System.IO.Directory]::Exists($e.Path)) { $kept.Add($e) } else { $removed++ }
        }
        $entries = $kept
        & $saveDb
        if ($Json) { return ([ordered]@{ StorePath = $dbFile; Removed = $removed; Remaining = $entries.Count } | ConvertTo-Json -Depth 3) }
        Write-Host ("  [OK] Olmus kayit temizlendi: {0} | Kalan: {1}" -f $removed, $entries.Count) -ForegroundColor Green
        return
    }

    if (-not [string]::IsNullOrWhiteSpace($AddPath)) {
        $fullAdd = try { (Resolve-Path -LiteralPath $AddPath -ErrorAction Stop).ProviderPath } catch { $AddPath }
        if (-not [System.IO.Directory]::Exists($fullAdd)) {
            if ($Json) { return ([ordered]@{ Added = $false; Path = $fullAdd; Error = 'Dizin bulunamadi' } | ConvertTo-Json -Depth 3) }
            Write-Warning "Dizin bulunamadi: $fullAdd"
            return
        }
        $found = $null
        foreach ($e in $entries) {
            if ($e.Path.Equals($fullAdd, [StringComparison]::OrdinalIgnoreCase)) { $found = $e; break }
        }
        if ($found) {
            $found.Score = [math]::Round([double]$found.Score + 1.0, 2)
            $found.LastUtc = $nowUtc.ToString('o')
        } else {
            $entries.Add([pscustomobject]@{ Path = $fullAdd; Score = 1.0; LastUtc = $nowUtc.ToString('o') })
        }
        & $saveDb
        if ($Json) { return ([ordered]@{ Added = $true; Path = $fullAdd; Count = $entries.Count } | ConvertTo-Json -Depth 3) }
        Write-Host ("  [OK] Dizin frecency listesine islendi: {0}" -f $fullAdd) -ForegroundColor Green
        return
    }

    $ranked = @(@(foreach ($e in $entries) {
        [pscustomobject]@{
            Path    = $e.Path
            Score   = $e.Score
            Rank    = (& $calcRank $e)
            LastUtc = $e.LastUtc
            Exists  = [System.IO.Directory]::Exists($e.Path)
        }
    }) | Sort-Object -Property @{ Expression = { $_.Rank }; Descending = $true }, @{ Expression = { $_.Path }; Descending = $false })

    if ($List -or [string]::IsNullOrWhiteSpace($Query)) {
        if ($Json) { return ([ordered]@{ StorePath = $dbFile; Count = $ranked.Count; Entries = @($ranked) } | ConvertTo-Json -Depth 4) }
        if ($ranked.Count -eq 0) {
            Write-Host '  [i] Kayitli dizin yok. Eklemek icin: zd -AddPath <dizin>' -ForegroundColor DarkGray
            return
        }
        $useUi = [bool](Get-Command -Name 'Write-ArsenikSection' -CommandType Function -ErrorAction SilentlyContinue)
        if ($useUi) {
            Write-ArsenikSection -Title 'HIZLI DIZINLER (FRECENCY)' -Accent 'Cyan'
            foreach ($r in ($ranked | Select-Object -First 15)) {
                $col = if ($r.Exists) { 'Text' } else { 'Red' }
                Write-ArsenikKV -Key ("{0,5:N1}" -f $r.Rank) -Value $r.Path -ValueColor $col
            }
            Write-ArsenikSectionEnd
            Write-Host ''
        } else {
            foreach ($r in ($ranked | Select-Object -First 15)) {
                Write-Host ("  {0,5:N1}  {1}" -f $r.Rank, $r.Path)
            }
        }
        return
    }

    $q = $Query.Trim().ToLowerInvariant()
    $leafMatches = @($ranked | Where-Object {
        $_.Exists -and ([System.IO.Path]::GetFileName($_.Path.TrimEnd('\', '/'))).ToLowerInvariant().Contains($q)
    })
    $target = if ($leafMatches.Count -gt 0) {
        $leafMatches[0]
    } else {
        @($ranked | Where-Object { $_.Exists -and $_.Path.ToLowerInvariant().Contains($q) }) | Select-Object -First 1
    }

    if (-not $target) {
        if (Test-Path -LiteralPath $Query -PathType Container) {
            $fullDirect = (Resolve-Path -LiteralPath $Query).ProviderPath
            Set-Location -LiteralPath $fullDirect
            if ($Json) { return ([ordered]@{ Jumped = $true; Path = $fullDirect; Query = $Query } | ConvertTo-Json -Depth 3) }
            return
        }
        if ($Json) { return ([ordered]@{ Jumped = $false; Path = $null; Query = $Query } | ConvertTo-Json -Depth 3) }
        Write-Host ("  [!] Eslesen dizin bulunamadi: '{0}'" -f $Query) -ForegroundColor Yellow
        return
    }

    foreach ($e in $entries) {
        if ($e.Path.Equals($target.Path, [StringComparison]::OrdinalIgnoreCase)) {
            $e.Score = [math]::Round([double]$e.Score + 1.0, 2)
            $e.LastUtc = $nowUtc.ToString('o')
            break
        }
    }
    & $saveDb
    Set-Location -LiteralPath $target.Path
    if ($Json) { return ([ordered]@{ Jumped = $true; Path = $target.Path; Query = $Query; Rank = $target.Rank } | ConvertTo-Json -Depth 3) }
}

function global:dosya-hash {
    <#
    .SYNOPSIS
        Dosya ozet (SHA256/SHA512/SHA384/SHA1/MD5) hesaplar ve istege bagli beklenen ozetle dogrular (-Json destekli).
    #>
    [CmdletBinding()]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseApprovedVerbs', '', Justification = 'Public Turkish CLI command name.')]
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Path,
        [ValidateSet('SHA256', 'SHA512', 'SHA384', 'SHA1', 'MD5')]
        [string]$Algorithm = 'SHA256',
        [string]$Expected = '',
        [switch]$Json
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        if ($Json) { return ([ordered]@{ Exists = $false; Path = $Path; Algorithm = $Algorithm; Hash = $null; Matched = $false } | ConvertTo-Json -Depth 3) }
        Write-Warning "Dosya bulunamadi: $Path"
        return
    }

    $fi = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    $h = (Get-FileHash -LiteralPath $fi.FullName -Algorithm $Algorithm -ErrorAction Stop).Hash.ToUpperInvariant()
    $expClean = ''
    if (-not [string]::IsNullOrWhiteSpace($Expected)) {
        $stripped = [regex]::Replace($Expected.Trim(), '^(?:sha-?(?:1|256|384|512)|md5)[:\s=]+', '', ([System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant)) -replace '[\s:-]+', ''
        if ($stripped -cmatch '^[0-9A-Fa-f]+$') {
            $expClean = $stripped.ToUpperInvariant()
        } else {
            $expClean = '__INVALID__'
        }
    }
    $matched = if ($expClean -eq '__INVALID__') { $false } elseif (-not [string]::IsNullOrWhiteSpace($expClean)) { $h.Equals($expClean, [StringComparison]::OrdinalIgnoreCase) } else { $null }

    if ($Json) {
        return ([ordered]@{
            Exists    = $true
            Path      = $fi.FullName
            Algorithm = $Algorithm
            Hash      = $h
            SizeBytes = [int64]$fi.Length
            Expected  = if (-not [string]::IsNullOrWhiteSpace($Expected)) { if ($expClean -eq '__INVALID__') { $Expected.Trim() } else { $expClean } } else { $null }
            Matched   = $matched
        } | ConvertTo-Json -Depth 3)
    }

    $useUi = [bool](Get-Command -Name 'Write-ArsenikSection' -CommandType Function -ErrorAction SilentlyContinue)
    if ($useUi) {
        Write-ArsenikSection -Title ("DOSYA OZET ($Algorithm)") -Accent 'Cyan'
        Write-ArsenikKV -Key 'Dosya' -Value $fi.FullName -ValueColor 'Muted'
        Write-ArsenikKV -Key 'Boyut' -Value ("{0:N0} bayt" -f $fi.Length) -ValueColor 'Text'
        Write-ArsenikKV -Key $Algorithm -Value $h -ValueColor 'Cyan'
        if ($null -ne $matched) {
            Write-ArsenikKV -Key 'Dogrulama' -Value $(if ($matched) { 'ESLESIYOR [OK]' } else { 'UYUSMUYOR [!]' }) -ValueColor $(if ($matched) { 'Green' } else { 'Red' })
        }
        Write-ArsenikSectionEnd
        Write-Host ''
    } else {
        Write-Host ("  {0}  {1}" -f $h, $fi.Name) -ForegroundColor Cyan
        if ($null -ne $matched) {
            Write-Host ("  Dogrulama: {0}" -f $(if ($matched) { 'ESLESIYOR' } else { 'UYUSMUYOR' })) -ForegroundColor $(if ($matched) { 'Green' } else { 'Red' })
        }
    }
}
