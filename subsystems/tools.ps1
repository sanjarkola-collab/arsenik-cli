# ==============================================================================
#  ARSENIK CLI - TOOLS SUBSYSTEM (Windows PowerShell 5.1 & PS 7+)
#  freellm, ai, kaanutil, kaangui, kaan-compile, kaan-test, cdk, goto-kaan
# ==============================================================================

if (-not (Test-Path 'Function:\Import-KaanProfileFunction')) {
    $corePath = Join-Path $PSScriptRoot 'core.ps1'
    if (Test-Path -LiteralPath $corePath) { . $corePath }
}
if (-not $global:ArsenikUiLoaded) {
    $uiPath = Join-Path $PSScriptRoot 'ui.ps1'
    if (Test-Path -LiteralPath $uiPath) { . $uiPath }
}

# [FREELLM] Tekil FreeLLM / Failover CLI
function global:freellm {
    <#
    .SYNOPSIS
        Tek komutla yerel FreeLLMAPI servisini yonetir veya sifir-port failover motoruna soru sorar.
    .DESCRIPTION
        Profilde iki ayri global:freellm tanimi olamaz: PowerShell son tanimi
        sessizce oncekini ezer. Bu tekil fonksiyon start/stop/open gibi servis
        komutlarini ve chat/models/health/status gibi sifir-port komutlarini
        ayni sozlesmede toplar.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Position = 0)]
        [string]$Subcommand,

        [Parameter(Position = 1, ValueFromRemainingArguments = $true)]
        [string[]]$RemainingArgs,

        [Parameter(ValueFromPipeline = $true)]
        [psobject]$InputObject
    )

    begin {
        $pipelineData = New-Object System.Collections.Generic.List[string]
    }
    process {
        if ($null -ne $InputObject) {
            $pipelineData.Add(($InputObject | Out-String).TrimEnd())
        }
    }
    end {
        $apiUrl = "http://localhost:3001"
        $appDir = $null
        $nodeCmd = Get-Command node.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        $nodePath = if ($nodeCmd) { $nodeCmd.Source } elseif (Test-Path 'C:\Program Files\nodejs\node.exe') { 'C:\Program Files\nodejs\node.exe' } else { 'node' }
        $mcpServer = $null
        # Once ortam degiskeni, sonra tasinabilir kullanici yollari, en sonda bu
        # makineye ozgu eski sabit yollar. Sabit surucu harfi TASINABILIR DEGILDIR;
        # baska bir makinede sessizce bulunamaz.
        $mcpCandidates = @()
        if ($env:KAAN_MCP_SERVER) { $mcpCandidates += $env:KAAN_MCP_SERVER }
        if ($env:KAAN_MCP_ROOT)   { $mcpCandidates += (Join-Path $env:KAAN_MCP_ROOT 'multi_provider_failover_mcp.js') }
        $mcpCandidates += @(
            (Join-Path $env:LOCALAPPDATA 'MCP\multi_provider_failover_mcp.js'),
            (Join-Path $env:USERPROFILE  '.mcp\multi_provider_failover_mcp.js'),
            'C:\MCP\multi_provider_failover_mcp.js',
            'D:\MCP\multi_provider_failover_mcp.js'
        )
        foreach ($c in $mcpCandidates) {
            if (Test-Path $c -PathType Leaf) { $mcpServer = $c; break }
        }
        if (-not $mcpServer) {
            $hermesCwd = if ($env:HERMES_HOME) { $env:HERMES_HOME } else { $env:USERPROFILE }
            $fallbackPaths = @(
                (Join-Path $hermesCwd '.hermes\mcp\multi_provider_failover_mcp.js'),
                (Join-Path $hermesCwd 'MCP\multi_provider_failover_mcp.js')
            )
            foreach ($p in $fallbackPaths) {
                if (Test-Path $p -PathType Leaf) { $mcpServer = $p; break }
            }
        }
        if (-not $mcpServer) {
            Write-Verbose "[freellm] multi_provider_failover_mcp.js bulunamadi; MCP tabanli komutlar calismayabilir."
        }

        # FreeLLMAPI yerel uygulama dizini coklu profil konumlarinda ara
        $appDirCandidates = @(
            (Join-Path ([Environment]::GetFolderPath('UserProfile')) ".gemini\antigravity\scratch\freellmapi"),
            (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) "freellmapi"),
            (Join-Path ([Environment]::GetFolderPath('UserProfile')) ".freellmapi")
        )
        $appDirFound = $null
        foreach ($d in $appDirCandidates) {
            if (Test-Path $d -PathType Container) { $appDirFound = $d; break }
        }
        if ($appDirFound) { $appDir = $appDirFound }

        function Invoke-KaanFreeLlmJsonRpc {
            [CmdletBinding()]
            param([string]$ToolName, [hashtable]$Arguments = @{})
            if (-not $mcpServer -or -not (Test-Path -LiteralPath $mcpServer)) {
                Write-Host "  [!] multi_provider_failover_mcp.js bulunamadi. MCP sunucusu tanimli degil." -ForegroundColor Yellow
                return $null
            }
            $payload = @{ jsonrpc = '2.0'; id = 1; method = 'tools/call'; params = @{ name = $ToolName; arguments = $Arguments } } | ConvertTo-Json -Depth 8 -Compress
            $global:LASTEXITCODE = 0
            $raw = & $nodePath -e @'
const { spawnSync } = require('node:child_process');
const payload = process.argv[1];
const server = process.argv[2];
const child = spawnSync('node', [server], { input: payload + '\n', encoding: 'utf8', timeout: 120000 });
if (child.error) { console.error(child.error.message); process.exit(1); }
if (child.status !== 0) { process.stderr.write(child.stderr || ''); process.exit(child.status || 1); }
const lines = (child.stdout || '').trim().split(/\r?\n/).filter(Boolean);
for (const line of lines) {
  const msg = JSON.parse(line);
  if (msg.id !== 1) continue;
  if (msg.error) { console.error(msg.error.message || JSON.stringify(msg.error)); process.exit(2); }
  const content = msg.result && msg.result.content && msg.result.content[0] ? msg.result.content[0].text : '';
  const meta = msg.result ? msg.result._meta : null;
  console.log(JSON.stringify({ content, meta }));
  process.exit(0);
}
process.exit(3);
'@ $payload $mcpServer
            if ($LASTEXITCODE -ne 0) { return $null }
            try { return ($raw | ConvertFrom-Json -ErrorAction Stop) } catch { return $null }
        }

        if (-not $Subcommand -and -not $RemainingArgs -and $pipelineData.Count -eq 0) { $Subcommand = 'help' }
        $query = if ($RemainingArgs) { ($RemainingArgs -join ' ').Trim() } else { '' }
        if ($Subcommand -and $Subcommand -notin @('start', 'stop', 'restart', 'open', 'models', 'health', 'status', 'help', 'chat', 'say')) {
            $query = if ($query) { "$Subcommand $query" } else { $Subcommand }
            $Subcommand = 'chat'
        }
        if ($pipelineData.Count -gt 0) {
            $pipedText = ($pipelineData -join "`n").Trim()
            $query = if ($query) { "$query`n`n--- [Dosya / Girdi Metni] ---`n$pipedText" } else { $pipedText }
            if ($Subcommand -notin @('start', 'stop', 'restart', 'open', 'models', 'health', 'status')) {
                $Subcommand = 'chat'
            }
        }

        switch ($Subcommand) {
            'start' {
                $existing = Get-NetTCPConnection -LocalPort 3001 -State Listen -ErrorAction SilentlyContinue
                if ($existing) { Write-Host "  [OK] FreeLLMAPI zaten calisiyor (Port 3001)." -ForegroundColor Green; return $true }
                if (-not $appDir -or -not (Test-Path -LiteralPath $appDir)) { Write-Host "  [!] FreeLLMAPI dizini bulunamadi." -ForegroundColor Red; return $false }
                Start-Process -FilePath $nodePath -ArgumentList "server/dist/index.js" -WorkingDirectory $appDir -WindowStyle Hidden
                Write-Host "  [OK] FreeLLMAPI arka planda baslatildi: $apiUrl" -ForegroundColor Green
                return $true
            }
            'stop' {
                $existing = Get-NetTCPConnection -LocalPort 3001 -State Listen -ErrorAction SilentlyContinue
                if ($existing) {
                    $existing | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force -ErrorAction SilentlyContinue }
                    Write-Host "  [OK] FreeLLMAPI servisi durduruldu." -ForegroundColor Yellow
                } else {
                    Write-Host "  FreeLLMAPI zaten calismiyor." -ForegroundColor DarkGray
                }
                return $true
            }
            'restart' { freellm stop | Out-Null; Start-Sleep -Seconds 1; return (freellm start) }
            'open' { Start-Process $apiUrl; return $true }
            'models' {
                Write-Host "`n  [FreeLLM] Ucretsiz model katalog ozeti:" -ForegroundColor Cyan
                if ($appDir -and (Test-Path -LiteralPath (Join-Path $appDir 'server\data\freeapi.db'))) {
                    & $nodePath -e @'
const { DatabaseSync } = require('node:sqlite');
const db = new DatabaseSync(process.argv[1]);
const rows = db.prepare('SELECT platform, model_id, display_name, intelligence_rank, context_window FROM models WHERE enabled=1 ORDER BY intelligence_rank ASC LIMIT 15').all();
for (const r of rows) console.log('  * [' + r.platform + '] ' + (r.display_name || r.model_id) + ' (Rank: ' + r.intelligence_rank + ', Context: ' + r.context_window + ')');
'@ (Join-Path $appDir 'server\data\freeapi.db')
                } else {
                    Write-Host "  Katalog veritabani bulunamadi." -ForegroundColor Yellow
                }
                return $true
            }
            'health' {
                $res = Invoke-KaanFreeLlmJsonRpc -ToolName 'test_all_providers'
                if ($res) { Write-Host $res.content -ForegroundColor Cyan; return $true }
                return $false
            }
            'status' {
                $conn = Get-NetTCPConnection -LocalPort 3001 -State Listen -ErrorAction SilentlyContinue
                Write-Host ("`n  FreeLLMAPI servis durumu: {0}" -f $(if ($conn) { 'AKTIF (Port 3001)' } else { 'KAPALI' })) -ForegroundColor $(if ($conn) { [ConsoleColor]::Green } else { [ConsoleColor]::Yellow })
                $res = Invoke-KaanFreeLlmJsonRpc -ToolName 'get_failover_status'
                if ($res) { Write-Host $res.content -ForegroundColor Cyan }
                return $true
            }
            { $_ -in @('chat', 'say') } {
                if ([string]::IsNullOrWhiteSpace($query)) { $query = Read-Host "  Soru / Prompt" }
                if ([string]::IsNullOrWhiteSpace($query)) { return $false }
                Write-Host "`n  [FreeLLM Yanitliyor...]`n" -ForegroundColor DarkCyan
                $res = Invoke-KaanFreeLlmJsonRpc -ToolName 'chat_completion' -Arguments @{ prompt = $query; provider = 'freellm' }
                if (-not $res -and -not [string]::IsNullOrWhiteSpace($env:OPENROUTER_API_KEY)) {
                    $orModel = if (-not [string]::IsNullOrWhiteSpace($env:OPENROUTER_MODEL)) { $env:OPENROUTER_MODEL } else { 'openrouter/auto' }
                    Write-Host ("  [OpenRouter API Fallback ({0})]..." -f $orModel) -ForegroundColor Cyan
                    try {
                        $body = @{
                            model = $orModel
                            messages = @(@{ role = "user"; content = $query })
                        } | ConvertTo-Json -Depth 5
                        $resp = Invoke-RestMethod -Uri "https://openrouter.ai/api/v1/chat/completions" `
                            -Method Post `
                            -Headers @{ "Authorization" = "Bearer $env:OPENROUTER_API_KEY"; "Content-Type" = "application/json" } `
                            -Body $body `
                            -TimeoutSec 30
                        if ($resp.choices -and $resp.choices[0].message) {
                            Write-Host $resp.choices[0].message.content -ForegroundColor Green
                            Write-Host ("`n--- [OpenRouter | Model: {0}] ---" -f $resp.model) -ForegroundColor DarkGray
                            return $true
                        }
                    } catch {
                        Write-KaanProfileTrace -Scope "OpenRouterFallback" -Message "OpenRouter API hatasi: $($_.Exception.Message)"
                    }
                }
                if (-not $res) { Write-Host "  [!] FreeLLM / OpenRouter istegi basarisiz." -ForegroundColor Red; return $false }
                Write-Host $res.content -ForegroundColor Green
                if ($res.meta) { Write-Host ("`n--- [{0} | Model: {1}{2}] ---" -f $res.meta.provider, $res.meta.model, $(if ($res.meta.cached) { ' | CACHED' } else { '' })) -ForegroundColor DarkGray }
                return $true
            }
            default {
                Write-ArsenikBanner -Title 'FREELLM / FAILOVER AI CLI' -Accent 'Purple'
                Write-ArsenikKV -Key 'freellm <soru>'     -Value 'Tek seferlik soru sorar (veya: ai <soru>)' -ValueColor 'Text'
                Write-ArsenikKV -Key 'freellm status'     -Value 'Servis + failover durumunu gosterir' -ValueColor 'Text'
                Write-ArsenikKV -Key 'freellm models'     -Value 'Ucretsiz model katalogunu listeler' -ValueColor 'Text'
                Write-ArsenikKV -Key 'freellm health'     -Value 'Saglayici sagligini test eder' -ValueColor 'Text'
                Write-ArsenikKV -Key 'freellm start/stop' -Value 'FreeLLMAPI port 3001 servisini yonetir' -ValueColor 'Text'
                Write-ArsenikKV -Key 'freellm open'       -Value 'Dashboard uzerinden tarayicida acar' -ValueColor 'Text'
                Write-Host ''
                return $true
            }
        }
    }
}

# Kisa ad; boru hatti girdisi de iletilir: Get-Content log.txt | ai ozetle
function global:ai {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
        [string[]]$PromptArgs,

        [Parameter(ValueFromPipeline = $true)]
        [psobject]$InputObject
    )
    begin {
        $pipeItems = [System.Collections.Generic.List[psobject]]::new()
    }
    process {
        if ($null -ne $InputObject) {
            $pipeItems.Add($InputObject)
        }
    }
    end {
        if ($pipeItems.Count -gt 0) {
            $pipeItems | freellm @PromptArgs
        } else {
            freellm @PromptArgs
        }
    }
}

