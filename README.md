# Arsenik CLI

[![Arsenik CLI CI](https://github.com/sanjarkola-collab/arsenik-cli/actions/workflows/ci.yml/badge.svg)](https://github.com/sanjarkola-collab/arsenik-cli/actions/workflows/ci.yml)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%26%207%2B-5391FE?style=for-the-badge&logo=powershell&logoColor=white)
![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D6?style=for-the-badge&logo=windows&logoColor=white)
![Lisans](https://img.shields.io/badge/License-MIT-green?style=for-the-badge)

**Arsenik CLI**, Windows PowerShell **5.1** ve PowerShell **7+** (`pwsh`) için geliştirilmiş; **< 100 ms** soğuk başlatma hedefli modüler terminal profili, **5+1 motorlu çapraz hız & Bufferbloat analizörü (`hiz-capraz` v3)**, **4 katmanlı sistem güncelleyici (`guncelle` / `guncelle-full` / `cliguncelle`)** ve TrueColor HUD arayüzüdür.

Aynı zamanda [`KaanUtil`](https://github.com/sanjarkola-collab/KaanUtil) projesindeki gömülü `assets\KaanProfile.ps1` konsol katmanının üst kaynak deposudur.

---

## Öne Çıkanlar

- **Anında Açılış (Lazy-Loading & `OnIdle`):** Tüm alt sistemler (`core`, `system`, `network`, `tools`, `help`, `ui`) yalnızca ilgili komut çağrıldığında yüklenir; PSReadLine, `fzf`, `zoxide`, VT modu ve ortam değişkeni eşitlemesi `PowerShell.OnIdle` olayında sessizce tamamlanır.
- **Arsenik Night TrueColor HUD:** Tek satırlı, sıfır süreçli `.git/HEAD` okuyuculu (`LASTEXITCODE` koruyan), sanal ortam (`venv`/`conda`), `[ADMIN]` rozeti ve son komut süresi göstergeli modern istem (`prompt`).
- **Saf .NET Hızlı Ağ & DNS Telemetrisi (`Get-ArsenikNetworkContext` & `myip`):** PowerShell 7+ üzerinde saniyeler süren CIM modül içe aktarmalarını (`NetAdapter`/`NetTCPIP`/`DnsClient`) atlayarak saf `.NET NetworkInterface` ve doğrudan kayıt defteri DoH okuma yolunu kullanır; tam IPv4/IPv6 CIDR, tüm ağ geçitleri, sistem DNS, yerel port 53 proxy (`nextdns.exe`), Windows DoH uç noktaları, Egress DNS PTR/PoP ve MTU bilgilerini saniyenin altında toplar.
- **`hiz-capraz` v3 (5+1 Motorlu Çapraz Hız & Bufferbloat Analizörü):**
  1. **Waveform Bufferbloat** (TLS ön-ısıtmalı, 4 paralel akış, yerel ağ geçidi + `1.1.1.1` eşzamanlı ICMP sondalarıyla `Bloat Kaynagi` teşhisi)
  2. **Ookla Speedtest CLI** (Authenticode / WinGet SHA-256 doğrulamalı + HTTP yedekli)
  3. **Cloudflare Edge + Otomatik LibreSpeed CLI Yedeği** (PS 5.1 gigabit çoklu akış desteği & HTTP 429 otomatik devri)
  4. **Fast.com (Netflix OCA)** (8 paralel akışlı video CDN & ISP kısıtlama tespiti)
  5. **PingZero** (Paralel ICMP + ICMP engelleyen oyun sunucuları için otomatik **TCP 443** fallback + **P95** gecikme metriği)
  - Ek olarak **HTTP/2 sonda + HTTP/1.1 çoklu akış izolasyonu** (`SocketsHttpHandler`), **Konsensus Hız**, motorlar arası **`SpreadPct`** sapması, birleşik **`Confidence`** skoru, **Fiziksel Hat Verimliliği** (100 Mbps port/kablo tespiti), **4 Senaryo Uygunluk Puanı**, `-Quick`, `-History`, `-ExportPath` ve `-Json` desteği.
- **`guncelle`, `guncelle-full` & `cliguncelle` (Dayanıklı Sistem & CLI Güncelleyici):**
  - Yönetici oturumunda kullanıcı kapsamlı (`USER/PORTABLE`) WinGet paketleri için `explorer.exe` birincil token klonlama (`CreateProcessWithTokenW`) + SAFER yedekli gerçek de-elevation (`0x8A15007D` / `-1978335107` çözümü).
  - `guncelle-full` ile onaysız 4 katmanlı tam güncelleme (WinGet + CLI araçları + PowerShell Modülleri + PnP Sürücüler + Defender/WAU + Arsenik CLI Git eşitlemesi).
  - `cliguncelle` / `cli-guncelle` için `-Tool`, `-Exclude`, `-IncludePipPackages`, `-IncludeModules` filtreleri, kümeleme ve zaman aşımı/hata ikili arama (`bisect`) izolasyonu.
- **Dual-Engine E2E & Adversarial Doğrulama:** Windows PowerShell 5.1 ve PowerShell 7+ üzerinde **177 testlik Dual-Engine E2E paketi** (Tier 1, 2, 3), **7 testlik Adversarial M1 paketi**, soğuk başlatma SLA ölçümü ve PSScriptAnalyzer güvenlik kapısı.

---

## Hızlı Kurulum

> Tüm kurulum yöntemleri betiği önce geçici dosyaya indirip çalıştırır (`iex` kullanılmaz), mevcut profilinizi `backups\pre-install_*` altına otomatik yedekler, **UTF-8 BOM** ve **AST sözdizimi** doğrulaması yapar.

### 1. Tek Satır Doğrudan Kurulum (Git gerekmez)

```powershell
$s = "$env:TEMP\Install-ArsenikProfile.ps1"; Invoke-RestMethod 'https://raw.githubusercontent.com/sanjarkola-collab/arsenik-cli/main/Install-ArsenikProfile.ps1' -OutFile $s; & $s
```

### 2. Önerilen CLI Araçlarıyla Tam Kurulum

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

Kurulumdan sonra terminali yeniden başlatın veya `reload-profile` çalıştırın.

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

### Sistem (`subsystems/system.ps1`)
| Komut | Açıklama |
| --- | --- |
| `guncelle` | WinGet paket güncelleyici; `USER/PORTABLE` paketlerde token de-elevation (`0x8A15007D` çözümü) (`-Full`, `-Auto`, `-ListOnly`, `-Exclude`, `-Source`, `-RefreshSources`, `-TimeoutSeconds`, `-DryRun`, `-Kapat`) |
| `guncelle-full` | Onaysız 4 katmanlı tam ekosistem güncelleyici (WinGet + CLI + Modüller + Sürücüler + Defender/WAU + Git senkronizasyonu) (`-SkipGitSync`, `-SkipModules`, `-DryRun`) |
| `cliguncelle` / `cli-guncelle` | `npm`, `pip`, `pipx`, `uv`, `cargo`, `dotnet tool`, `pnpm`, `bun`, `gh`, `scoop`, `choco` güncelleyici; hata ve kilit izolasyonu (`-Tool`, `-Exclude`, `-IncludePipPackages`, `-IncludeModules`, `-DryRun`) |
| `donanim-guncelle` | Donanım & PnP sürücü tarama/onarım (`-ProblemOnly`, `-Scan`, `-Install`, `-DryRun`) |
| `temizle` | 24 saatten eski güvenli Temp/CrashDump/DNS temizliği (`-GeriDonusum`, `-IncludePrefetch`) |
| `sistem-saglik` | Disk, SSD TRIM, TPM, SecureBoot, VT-x, Win11 uyumluluk, sorunlu PnP aygıtı ve durmuş servis panosu (`-Deep`, `-Json`) |
| `durum` | CPU, GPU, RAM, disk ve IPv4 TrueColor HUD özeti |
| `otokapat <süre>` | Zaman ayarlı kapatma (`45`, `2 saat`, `01:30`, `-Test` \| iptal: `iptalkapat`) |
| `admin` / `yukselt` | Yönetici (Admin) terminali veya komutu güvenli `-EncodedCommand` ile başlatır |
| `uptime` | Sistem, Windows oturumu ve terminal çalışma süresi |

### Ağ ve Hız (`subsystems/network.ps1`)
| Komut | Açıklama |
| --- | --- |
| `hiz-capraz` | 5+1 motorlu çapraz hız & Bufferbloat analizi; saf .NET ağ/IP/CIDR/DNS/DoH/Proxy & IPv6/MTU telemetrisi, `P95Ms`, `SpreadPct` ve birleşik `Confidence` (`-Quick`, `-History`, `-HistoryCount`, `-LibreSpeedOnly`, `-IncludeLibreSpeed`, `-PingOnly`, `-WaveformOnly`, `-CooldownSec`, `-ExportPath`, `-Json`) |
| `speedtest` / `librespeed` | Resmi Ookla Speedtest CLI \| Açık kaynak LibreSpeed CLI hız ölçümü |
| `bufferbloat` / `waveform` | Yük altında gecikme, Waveform notu (`A+` – `F`) ve `Bloat Kaynagi` teşhisi |
| `pingzero` | Oyun sunucuları (Riot TR, CS2 Viyana/Frankfurt, Blizzard) paralel ICMP + TCP 443 ping/jitter |
| `dpi [ac\|kapat\|durum\|tara]` | GoodbyeDPI sansür engeli yönetimi ve erişim testi |
| `dnstest` / `dnsleak` / `nextdns-durum` / `myip` | DoH çözümleme hızı, DNS sızıntı denetimi, canlı NextDNS CLI/DPAPI kasa panosu (`-Json`) ve tam IPv4/IPv6 CIDR, geçit, DoH/proxy, Egress DNS PTR/PoP & ASN kimliği |
| `flushdns` / `ports` / `killport` | DNS önbelleği temizleme, dinleyen TCP portları listeleme ve port kapatma |

### Araçlar ve Git (`subsystems/core.ps1`, `subsystems/tools.ps1`)
| Komut | Açıklama |
| --- | --- |
| `arsenik-doktor` | Profil sağlığı, yüklü alt sistemler ve 24 CLI aracı envanteri |
| `ai <soru>` / `freellm` | Failover yapay zeka asistanı (pipeline destekli) |
| `ytd` / `ytmp3` | YouTube en yüksek kalite MP4 / MP3 indirici (`yt-dlp`) |
| `ll` / `la` / `tree` / `view` | `eza` dosya listesi/ağaç görünümü ve `bat` renkli dosya görüntüleyici |
| `mkcd` / `fz` / `ep` | Dizin oluştur + gir \| `fd`+`fzf` etkileşimli atlama \| profili düzenle (`profil-duzenle`) |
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
# Adversarial güvenlik & dayanıklılık paketi (7 test)
& .\Tests\Adversarial_M1_Challenger.ps1

# Soğuk başlatma SLA ölçümü (< 200 ms SLA, < 100 ms hedef)
& .\Tests\Benchmark_M1_ColdStartup.ps1 -Iterations 5

# Dual-Engine E2E paketi (PS 5.1 + PS 7+, Tier 1-3: 177 test x 2 motor)
& .\Tests\E2E\Run-E2ETests.ps1 -Tier 1,2,3 -Engine Both
```

---

## Lisans

Bu proje **MIT Lisansı** altında sunulmaktadır. Ayrıntılar için [`LICENSE`](LICENSE) dosyasına bakın.
