# Arsenik CLI

[![Arsenik CLI CI](https://github.com/sanjarkola-collab/arsenik-cli/actions/workflows/ci.yml/badge.svg)](https://github.com/sanjarkola-collab/arsenik-cli/actions/workflows/ci.yml)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%26%207%2B-5391FE?logo=powershell&logoColor=white)
![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D6?logo=windows&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-green)

**Arsenik CLI**, Windows PowerShell **5.1** ve PowerShell **7+** (`pwsh`) için geliştirilmiş; **< 100 ms** soğuk başlatma hedefli modüler terminal profili, **5+1 motorlu çapraz hız & Bufferbloat analizörü (`hiz-capraz` v3)**, **4 katmanlı sistem güncelleyici (`guncelle`)** ve TrueColor HUD arayüzüdür.

---

## Öne Çıkanlar

- **Anında Açılış (Lazy-Loading & OnIdle):** Tüm alt sistemler (`core`, `system`, `network`, `tools`, `help`, `ui`) yalnızca ilgili komut çağrıldığında yüklenir; PSReadLine, `fzf`, `zoxide`, VT modu ve ortam değişkeni eşitlemesi `PowerShell.OnIdle` olayında sessizce tamamlanır.
- **Arsenik Night TrueColor HUD:** Tek satırlı, sıfır süreçli `.git/HEAD` okuyuculu, sanal ortam (`venv`/`conda`), `[ADMIN]` rozeti ve son komut süresi göstergeli modern istem (`prompt`).
- **`hiz-capraz` v3 (Çapraz Hız & Bufferbloat Motoru):**
  1. **Waveform Bufferbloat** (TLS ön-ısıtmalı, 4 paralel akış, yerel ağ geçidi + `1.1.1.1` eşzamanlı ICMP sondalarıyla `Bloat Kaynagi` teşhisi)
  2. **Ookla Speedtest CLI** (Authenticode / WinGet SHA-256 doğrulamalı + HTTP yedekli)
  3. **Cloudflare Edge + Otomatik LibreSpeed CLI Yedeği** (PS 5.1 gigabit çoklu akış desteği & HTTP 429 otomatik devri)
  4. **Fast.com (Netflix OCA)** (8 paralel akışlı video CDN & ISP throttling tespiti)
  5. **PingZero** (Paralel ICMP + ICMP engelleyen oyun sunucuları için otomatik **TCP 443** fallback)
  - Ek olarak **Konsensus Hız**, **Fiziksel Hat Verimliliği** (100 Mbps port/kablo tespiti dahil), **4 Senaryo Uygunluk Puanı**, `-Quick`, `-History`, `-ExportPath` desteği.
- **Dual-Engine E2E & Adversarial Doğrulama:** Windows PowerShell 5.1 ve PowerShell 7+ üzerinde 143 testlik E2E paketi + 7 testlik Adversarial paketi.

---

## Kolay Kurulum (Hızlı Başlangıç)

> Tüm kurulum yöntemleri betiği önce geçici dosyaya indirip çalıştırır (`iex` kullanılmaz), mevcut profilinizi `backups\pre-install_*` altına otomatik yedekler, **UTF-8 BOM** ve **AST sözdizimi** doğrulaması yapar.

### 1. Tek Satır Doğrudan Kurulum (Git gerekmez)

```powershell
$s = "$env:TEMP\Install-ArsenikProfile.ps1"; Invoke-RestMethod 'https://raw.githubusercontent.com/sanjarkola-collab/arsenik-cli/main/Install-ArsenikProfile.ps1' -OutFile $s; & $s
```

### 2. Önerilen CLI Araçlarıyla Birlikte Tam Kurulum

Eksik olan `eza`, `bat`, `fzf`, `zoxide`, `ripgrep`, `fd`, `speedtest`, `librespeed-cli` ve `yt-dlp` araçlarını `winget` ile otomatik kurar:

```powershell
$s = "$env:TEMP\Install-ArsenikProfile.ps1"; Invoke-RestMethod 'https://raw.githubusercontent.com/sanjarkola-collab/arsenik-cli/main/Install-ArsenikProfile.ps1' -OutFile $s; & $s -InstallTools
```

### 3. Git ile Klonlayarak Kurulum

```powershell
git clone https://github.com/sanjarkola-collab/arsenik-cli.git "$env:TEMP\arsenik-cli"
& "$env:TEMP\arsenik-cli\Install-ArsenikProfile.ps1" -InstallTools
```

### 4. Ön İzleme (`-DryRun`) ve Kaldırma (`-Uninstall`)

```powershell
& .\Install-ArsenikProfile.ps1 -DryRun
& .\Install-ArsenikProfile.ps1 -Uninstall
```

Kurulumdan sonra mevcut terminali yeniden başlatın veya `reload-profile` yazın.

---

## Mimari

```mermaid
flowchart LR
    PS5["Windows PowerShell 5.1\nMicrosoft.PowerShell_profile.ps1"] --> Stubs["Lazy Stubs + OnIdle"]
    PS7["PowerShell 7+\nps7/Microsoft.PowerShell_profile.ps1"] --> PS5
    Stubs -->|Talep Aninda| Core["subsystems/core.ps1"]
    Stubs -->|Talep Aninda| Sys["subsystems/system.ps1"]
    Stubs -->|Talep Aninda| Net["subsystems/network.ps1"]
    Stubs -->|Talep Aninda| Tools["subsystems/tools.ps1"]
    Stubs -->|Talep Aninda| Help["subsystems/help.ps1"]
    Core & Sys & Net & Tools & Help --> UI["subsystems/ui.ps1"]
```

---

## Komut Rehberi (`yardim hepsi`)

### Sistem (`system.ps1`)
| Komut | Açıklama |
|---|---|
| `guncelle` | Winget paket güncelleyici (`-Full`, `-ListOnly`, `-Exclude`, `-DryRun`, `-Kapat`) |
| `cliguncelle` | `npm`, `pip`, `pipx`, `uv`, `cargo`, `dotnet tool`, `pnpm`, `bun`, `gh`, `scoop`, `choco` güncelleyici |
| `donanim-guncelle` | Donanım & PnP sürücü tarama/onarım (`-ProblemOnly`, `-Scan`, `-Install`, `-DryRun`) |
| `temizle` | 24 saatten eski güvenli Temp/CrashDump/DNS temizliği (`-GeriDonusum`, `-IncludePrefetch`) |
| `durum` | CPU, GPU, RAM, disk ve IPv4 TrueColor HUD özeti |
| `otokapat <süre>` | Zaman ayarlı kapatma (`45`, `2 saat`, `01:30`, `-Test` \| iptal: `iptalkapat`) |
| `admin` / `yukselt` | Yönetici (Admin) terminali veya komutu güvenli `-EncodedCommand` ile başlatır |
| `uptime` | Sistem, Windows oturumu ve terminal çalışma süresi |

### Ağ ve Hız (`network.ps1`)
| Komut | Açıklama |
|---|---|
| `hiz-capraz` | 5+1 motorlu çapraz hız & Bufferbloat analizi (`-Quick`, `-History`, `-HistoryCount`, `-LibreSpeedOnly`, `-IncludeLibreSpeed`, `-PingOnly`, `-WaveformOnly`, `-CooldownSec`, `-ExportPath`, `-Json`) |
| `speedtest` / `librespeed` | Resmi Ookla Speedtest CLI \| Açık kaynak LibreSpeed CLI hız ölçümü |
| `bufferbloat` / `waveform` | Yük altında gecikme ve Waveform notu (`A+` – `F`) + `Bloat Kaynagi` teşhisi |
| `pingzero` | Oyun sunucuları (Riot TR, CS2 Viyana/Frankfurt, Blizzard) paralel ICMP + TCP 443 ping/jitter |
| `dpi [ac\|kapat\|durum\|tara]` | GoodbyeDPI sansür engeli yönetimi ve erişim testi |
| `dnstest` / `dnsleak` / `myip` | DoH çözümleme hızı, DNS sızıntı denetimi ve dış IP/ASN/Edge kimliği |
| `flushdns` / `ports` / `killport` | DNS önbelleği temizleme, dinleyen TCP portları listeleme ve port kapatma |

### Araçlar ve Git (`core.ps1`, `tools.ps1`)
| Komut | Açıklama |
|---|---|
| `arsenik-doktor` | Profil sağlığı, yüklü alt sistemler ve 19 CLI aracı envanteri |
| `ai <soru>` / `freellm` | Failover yapay zeka asistanı (pipeline destekli) |
| `ytd` / `ytmp3` | YouTube en yüksek kalite MP4 / MP3 indirici (`yt-dlp`) |
| `ll` / `la` / `view` | `eza` dosya listesi ve `bat` renkli dosya görüntüleyici |
| `z` / `zi` / `Ctrl+R` | `zoxide` dizin atlama ve `fzf` tekilleştirilmiş geçmiş arama |
| `gs` / `ga` / `gcommit` / `gp` / `gl` / `gd` / `gb` / `gco` / `gundo` | Hızlı Git kısayolları |
| `reload-profile` / `kaantrace` | Profili temiz yeniden yükler / profil olay günlüğünü gösterir |

---

## İsteğe Bağlı Ortam Değişkenleri

- `NEXTDNS_PROFILE_ID`: `dnstest` komutunda özel NextDNS profil kimliği kullanmak için
- `OPENROUTER_API_KEY` / `OPENROUTER_MODEL`: `ai` / `freellm` OpenRouter yedek uç noktası için (varsayılan: `openrouter/auto`)

---

## Doğrulama ve Test

```powershell
# Adversarial güvenlik & dayanıklılık paketi
& .\Tests\Adversarial_M1_Challenger.ps1

# Soğuk başlatma SLA ölçümü (< 200 ms)
& .\Tests\Benchmark_M1_ColdStartup.ps1 -Iterations 5

# Dual-Engine E2E paketi (PS 5.1 + PS 7+, 143 test)
& .\Tests\E2E\Run-E2ETests.ps1 -Tier 1,2,3,4 -Engine Both
```

## Lisans

[MIT](LICENSE)
