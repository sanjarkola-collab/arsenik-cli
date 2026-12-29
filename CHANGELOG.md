# Changelog

Tüm önemli değişiklikler bu dosyada belgelenir.

## [v1.3.0] - 2026-12-29

### Eklenenler
- **Modüler Speedtest Mimarisi** (`subsystems/network/speedtest/`):
  - Tek parça `speedtest.ps1` (213.7 KB, 34 fonksiyon) soğuk başlatma SLA'sı korunarak 4 uyumlu alt modüle ayrıldı: `core.ps1` (11 fonksiyon), `engines.ps1` (9 fonksiyon), `history.ps1` (5 fonksiyon), `profiles.ps1` (11 fonksiyon) + ince `speedtest.ps1` yükleyici.
- **Karşılaştırma & Çoklu Format Raporlama** (`subsystems/network/speedtest/{history,profiles}.ps1`):
  - `Get-ArsenikSpeedComparison`: Ağ çağrısı gerektirmeyen deterministik önceki koşu fark/trend analizörü (`DeltaDownloadMbps`, `DeltaUploadMbps`, `DeltaPingMs`, `TrendDirection`: `Improved`/`Stable`/`Degraded`/`Unknown`, sparkline).
  - `Export-ArsenikSpeedReport`: `Json`, `Markdown` (tablolu rapor) ve RFC-4180 `Csv` dışa aktarım desteği.
  - `hiz-capraz` & `hiz-profil`: `-CompareLast` (canlı ve `-History -CompareLast` çevrimdışı mod) ve `-ExportFormat Auto|Json|Markdown|Csv` parametreleri eklendi.
- **Birleşik `-Json` CLI Sözleşmesi** (`subsystems/system/health.ps1`):
  - `otokapat` komutuna `-Json` desteği eklendi (geçerli süre pozitif ve geçersiz saat negatif yolları dahil); 7 temel CLI komutunun tamamı (`durum`, `temizle -DryRun`, `otokapat -Test`, `arsenik-doktor`, `profil-bench`, `env-bul`, `git-ozet`) `Set-StrictMode -Version Latest` altında doğrulandı.
- **CI/CD & Test Güçlendirmesi**:
  - `.github/workflows/release.yml` PSScriptAnalyzer kapısı `ci.yml` ile eşitlendi (`-Settings ./lint/PSScriptAnalyser.ps1 -Recurse`, `warningCeiling = 0`).
  - `.github/workflows/ci.yml` içine `Benchmark_M1_ColdStartup.ps1 -Iterations 5` soğuk başlatma SLA kapısı eklendi.
  - `Tier1_FeatureCoverage.ps1`: `F32.1–F32.3` modüler yükleme, `-CompareLast`, Markdown/CSV dışa aktarım ve 7 komut `-Json` sözleşme testleri eklendi.

### Düzeltilenler
- `Microsoft.PowerShell_profile.ps1`: Downstream AST senkronizasyonu ve `Set-StrictMode -Version Latest` uyumu için `mkcd` ve `fz` fonksiyonlarına `[CmdletBinding()]` eklendi; `view`, `tree`, `fz`, `ep` ve `prompt` içindeki `script:` / `global:` önbellek değişkenleri güvenli okuma ile korundu.
- `subsystems/core.ps1`: Windows PowerShell 5.1'de virgüllü argüman listelerinin iç içe `object[]` olarak bağlanmasını çözmek için `touch` içinde `ForEach-Object { $_ }` düzleştirmesi eklendi (`F32.4` pozitif/negatif regresyon testi ile doğrulandı).
- `Tests/Benchmark_M1_ColdStartup.ps1` & `.github/workflows/ci.yml`: `Format-Table` çıktısının dönüş hattını (`return $summaryTable`) kirletmesi `| Out-Host` ile giderildi, ölçüm öncesi 1'er warmup başlatması eklendi ve CI'da `SlaStatus` filtresi + `Install-ArsenikProfile.ps1 -DryRun` adımı eklendi.

## [v1.2.0] - 2026-12-29

### Eklenenler
- **Speedtest v3.6 Profil Motoru** (`subsystems/network/speedtest.ps1`):
  - `Get-ArsenikSpeedProfileCatalog` & `hiz-profil -List [-Json]` (6 hazır profil: `Oyun`, `Yayin`, `Toplanti`, `Hizli`, `Bufferbloat`, `Tam`).
  - `Get-ArsenikSpeedProfileVerdict`: Ağ çağrısı gerektirmeyen deterministik SLA değerlendirici (`PASS` / `WARN` / `FAIL` / `INFO`, 0–100 skor, aksiyon önerisi).
  - Tüm adlandırılmış `SpeedProfile` koşularında geçmiş kaydı (`Mode = $SpeedProfile`), `PROFIL DEGERLENDIRME` HUD bölümü ve `Show-ArsenikSpeedHistory -ProfileFilter` + `TrendDelta` desteği.
  - RFC 6598 (`100.64.0.0/10`) CGNAT algılama (`Get-ArsenikNetworkContext` + `myip` uyarısı).
  - `Show-ArsenikSpeedHistory -CsvExportPath -Json` istatistikleri (`Min/Avg/Max/P90/P95`, `GradeDistribution`), `waveform -Json` (`OfficialWaveformGrade`, `BloatSource`), `speedtest -Json`.
- **Modern PowerShell Profil Araçları** (`Microsoft.PowerShell_profile.ps1`, `subsystems/core.ps1`):
  - `zd` (MIT `ajeetdsouza/zoxide` ilhamlı, harici ikili gerektirmeyen frecency tabanlı dizin atlama aracı; `-AddPath`, `-List`, `-Prune`, `-Json`).
  - `dosya-hash` (`sha256` takma adı; `SHA256`/`SHA512`/`SHA384`/`SHA1`/`MD5` doğrulama, `-Expected`, `-Json`).
  - `profil-bench`, `env-bul` (sır maskeleme `<REDACTED>`, ölü/çifte PATH denetimi), `git-ozet` (`-C` ve dizi yakalama ile tam `git.exe` kararlılığı).
  - Sıfır-süreç Git durum rozetleri (`|MERGING`, `|REBASING`, `|CHERRY`), Windows Terminal OSC 9;9 CWD, `OnIdle` PSReadLine kısayolları (`Alt+Left/Right`, `Ctrl+Backspace`, `F2`, `-HistorySearchCursorMovesToEnd:$true`) ve geçmiş sır-sızıntı koruması (`-AddToHistoryHandler`).
- **Test & CI Güçlendirmesi**:
  - `Tier1_FeatureCoverage.ps1`: `F30.1–F30.3`, `F31.1–F31.3` (toplam 200 E2E test / motor).
  - `Adversarial_M1_Challenger.ps1`: `ADV-GIT-02`, `ADV-STRICT-01` (toplam 10 test).

### Düzeltilenler
- `prompt` içinde `Set-StrictMode -Version Latest` altında tanımsız `$global:LASTEXITCODE` / `$global:ArsenikLastHistId` koruması.
- `Microsoft.PowerShell_profile.ps1:11` üzerinde `$global:ArsenikProfileLoaded` StrictMode koruması.
- `Tier4_RealWorld.ps1:46` `pwsh` PSSA `PSAvoidUsingCmdletAliases` uyarısı (`uptime` -> `& (Get-Command -Name 'uptime' -CommandType Function)`).
- `subsystems/system/health.ps1` `Get-KaanUtilRoot` ve `$PSScriptRoot` koruma düzeltmeleri.
- `.github/workflows/release.yml`: `softprops/action-gh-release` `v3.0.6 -> v3.1.1`.

## [v1.1.0] - 2026-12-28
- `-Json` çıktı sözleşmeleri (`dnstest`, `pingzero`, `sansur-tara`, `dpi tara`, `driver-liste`, `cliguncelle`).
- `Test-ArsenikLocalPlugin` & `arsenik-eklenti validate|list|reload|help -Json`.
- `lint/PSScriptAnalyser.ps1` + CI `warningCeiling = 0` (205 eski tanı temizlendi).
- Bağımsız (standalone) `Write-Host` yedekleri (`myip`, `dpi-durum`, `uptime`, `temizle`, `pingzero`).

## [v1.0.0]
- İlk modüler, lazy-loaded çift-motor (PS 5.1 & PS 7+) Arsenik CLI sürümü.
