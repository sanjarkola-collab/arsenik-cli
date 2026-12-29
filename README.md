# Arsenik CLI

[![Arsenik CLI CI](https://github.com/sanjarkola-collab/arsenik-cli/actions/workflows/ci.yml/badge.svg)](https://github.com/sanjarkola-collab/arsenik-cli/actions/workflows/ci.yml)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%26%207%2B-5391FE?style=for-the-badge&logo=powershell&logoColor=white)
![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D6?style=for-the-badge&logo=windows&logoColor=white)
![Lisans](https://img.shields.io/badge/License-MIT-green?style=for-the-badge)

**Arsenik CLI**, Windows PowerShell **5.1** ve PowerShell **7+** (`pwsh`) için geliştirilmiş; **PS 5.1 < 100 ms / PS 7+ < 200 ms SLA** soğuk başlatma hedefli modüler terminal profili, **5+1 motorlu çapraz hız & Bufferbloat analizörü (`hiz-capraz` v3)**, **4 katmanlı sistem güncelleyici (`guncelle` / `guncelle-full` / `cliguncelle`)** ve TrueColor HUD arayüzüdür.

Aynı zamanda [`KaanUtil`](https://github.com/sanjarkola-collab/KaanUtil) projesindeki gömülü `assets\KaanProfile.ps1` konsol katmanının üst kaynak deposudur.

---

## Öne Çıkanlar

- **Anında Açılış (Lazy-Loading & `OnIdle`):** Tüm alt sistemler (`core`, `system/{winget,health,cli-update}`, `network/{diagnostics,dns,speedtest/{core,engines,history,profiles}}`, `tools`, `help`, `ui`) yalnızca ilgili komut çağrıldığında yüklenir; PSReadLine, `fzf`, `zoxide`, VT modu ve ortam değişkeni eşitlemesi `PowerShell.OnIdle` olayında sessizce tamamlanır (`PS 5.1 < 100 ms / PS 7+ < 200 ms SLA`).
- **Arsenik Night TrueColor HUD:** Tek satırlı, sıfır süreçli `.git/HEAD` okuyuculu, sanal ortam (`venv`/`conda`), `[ADMIN]` rozeti ve son komut süresi göstergeli modern istem (`prompt`).
- **`hiz-capraz` v3 (Çapraz Hız & Bufferbloat Motoru):**
  1. **Waveform Bufferbloat** (TLS ön-ısıtmalı, 4 paralel akış, yerel ağ geçidi + `1.1.1.1` eşzamanlı ICMP sondalarıyla `Bloat Kaynagi` teşhisi)
  2. **Ookla Speedtest CLI** (Authenticode / WinGet SHA-256 doğrulamalı + HTTP yedekli)
  3. **Cloudflare Edge + Otomatik LibreSpeed CLI Yedeği** (PS 5.1 gigabit çoklu akış desteği & HTTP 429 otomatik devri)
  4. **Fast.com (Netflix OCA)** (8 paralel akışlı video CDN & ISP throttling tespiti)
  5. **PingZero** (Paralel ICMP + ICMP engelleyen oyun sunucuları için otomatik **TCP 443** fallback + **P95** gecikme metriği)
  - Ek olarak **HTTP/2 sonda + HTTP/1.1 çoklu akış izolasyonu** (`SocketsHttpHandler`), saf `.NET` hızlı **IPv4/IPv6 CIDR, tüm aktif ağ geçitleri, IPv4+IPv6 DNS, yerel DNS proxy (`nextdns.exe`), Windows IPv4/IPv6 DoH uç noktaları ve Egress DNS PTR/Protokol/PoP + MTU telemetrisi** (`hiz-capraz` & `myip`), **Konsensus Hız**, motorlar arası **`SpreadPct`** sapması, tüm modlarda birleşik **`Confidence`** skoru, **Fiziksel Hat Verimliliği** (100 Mbps port/kablo tespiti dahil), **4 Senaryo Uygunluk Puanı**, `-Quick`, `-History`, `-CompareLast` (önceki koşu delta/trend özeti), `-ExportPath` (`JSON`/`Markdown`/`CSV`) ve `-ExportFormat` desteği.
- **`guncelle`, `guncelle-full` & `cliguncelle` (Dayanıklı Paket & CLI Güncelleyici):**
  - Yönetici oturumunda kullanıcı kapsamlı (`USER/PORTABLE`) WinGet paketleri için `explorer.exe` birincil token klonlama (`CreateProcessWithTokenW`) ile gerçek de-elevation (`0x8A15007D` / `-1978335107` çözümü), `-Auto`, `-Source`, `-RefreshSources` ve `-TimeoutSeconds` desteği.
  - `guncelle-full` ile sıfır onaylı 4 katmanlı tam güncelleme (Winget + CLI + PS Modülleri + PnP Sürücüler + Defender/WAU + Arsenik CLI Git auto-sync).
  - `cliguncelle` / `cli-guncelle` için `-Tool`, `-Exclude`, `-IncludePipPackages`, `-IncludeModules` filtreleri, 6'lı paket kümeleme ve zaman aşımı/hata ikili arama (`bisect`) izolasyonu.
- **Yerel Eklentiler (`local\*.ps1`):** Git tarafından izlenmeyen kişisel betiklerinizi `arsenik-eklenti` ile güvenli şekilde yönetin (`examples\local-plugins\README.md`).
- **Dual-Engine E2E & Adversarial Doğrulama:** Windows PowerShell 5.1 ve PowerShell 7+ üzerinde çift motorlu E2E paketi + Adversarial güvenlik paketi + PSScriptAnalyzer kapısı + Build Provenance sürüm hattı.

---

## Kolay Kurulum (Hızlı Başlangıç)

> Tüm kurulum yöntemleri sürüm paketini (`arsenik-cli.zip`) `release-checksums.txt` üzerinden **fail-closed SHA-256** ile doğrular (`iex` kullanılmaz), mevcut profilinizi `backups\pre-install_*` altına otomatik yedekler, `local\` eklentilerinize dokunmaz, **UTF-8 BOM** ve **AST sözdizimi** doğrulaması yapar.

### 1. Sürüm Sabitlemeli / Doğrudan Kurulum (Git gerekmez)

```powershell
$env:ARSENIK_REPO = 'sanjarkola-collab/arsenik-cli'
$s = "$env:TEMP\Install-ArsenikProfile.ps1"
Invoke-RestMethod "https://github.com/$env:ARSENIK_REPO/releases/latest/download/Install-ArsenikProfile.ps1" -OutFile $s
& $s -Repo $env:ARSENIK_REPO -Version latest
```

### 2. Önerilen CLI Araçlarıyla Birlikte Tam Kurulum

Eksik olan `eza`, `bat`, `fzf`, `zoxide`, `ripgrep`, `fd`, `speedtest` ve `librespeed-cli` araçlarını `winget` ile otomatik kurar:

```powershell
& $s -Repo $env:ARSENIK_REPO -Version latest -InstallTools
```

### 3. Git ile Klonlayarak Kurulum

```powershell
git clone "https://github.com/sanjarkola-collab/arsenik-cli.git" "$env:TEMP\arsenik-cli"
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
    Stubs -->|Talep Aninda| Sys["subsystems/system.ps1\n(winget, health, cli-update)"]
    Stubs -->|Talep Aninda| Net["subsystems/network.ps1\n(diagnostics, dns, speedtest)"]
    Stubs -->|Talep Aninda| Tools["subsystems/tools.ps1"]
    Stubs -->|Talep Aninda| Help["subsystems/help.ps1"]
    Core & Sys & Net & Tools & Help --> UI["subsystems/ui.ps1"]
```

---

## Komut Rehberi (`yardim hepsi`)

### Sistem (`subsystems/system.ps1`)
| Komut | Açıklama |
|---|---|
| `guncelle` | Winget paket güncelleyici; `USER/PORTABLE` paketlerde `explorer.exe` token de-elevation (`0x8A15007D` çözümü) (`-Full`, `-Auto`, `-ListOnly`, `-Exclude`, `-Source`, `-RefreshSources`, `-TimeoutSeconds`, `-DryRun`, `-Kapat`) |
| `guncelle-full` | Onaysız 4 katmanlı tam ekosistem güncelleyici (Winget + CLI + Modüller + Sürücüler + Defender/WAU + Git senkronizasyonu) (`-SkipGitSync`, `-SkipModules`, `-DryRun`) |
| `cliguncelle` / `cli-guncelle` | `npm`, `pip`, `pipx`, `uv`, `cargo`, `dotnet tool`, `pnpm`, `bun`, `gh`, `scoop`, `choco` güncelleyici; genel `npm`/`pip`/`uv` hata ve kilit izolasyonu (`-Tool`, `-Exclude`, `-IncludePipPackages`, `-IncludeModules`, `-DryRun`) |
| `donanim-guncelle` | Donanım & PnP sürücü tarama/onarım (`-ProblemOnly`, `-Scan`, `-Install`, `-DryRun`) |
| `temizle` | 24 saatten eski güvenli Temp/CrashDump/DNS temizliği (`-GeriDonusum`, `-IncludePrefetch`) |
| `sistem-saglik` | Disk, SSD TRIM, TPM, SecureBoot, VT-x, sorunlu PnP aygıtı ve durmuş servis panosu (`-Deep`, `-Json`) |
| `durum` | CPU, GPU, RAM, disk ve IPv4 TrueColor HUD özeti |
| `otokapat <süre>` | Zaman ayarlı kapatma (`45`, `2 saat`, `01:30`, `-Test`, `-Json` \| iptal: `iptalkapat`) |
| `admin` / `yukselt` | Yönetici (Admin) terminali veya komutu güvenli `-EncodedCommand` ile başlatır |
| `uptime` | Sistem, Windows oturumu ve terminal çalışma süresi |

### Ağ ve Hız (`subsystems/network.ps1`)
| Komut | Açıklama |
|---|---|
| `hiz-capraz` | 5+1 motorlu çapraz hız & Bufferbloat analizi; `-CompareLast`, `-ExportPath *.md\|*.csv\|*.json`, `-ExportFormat`, `-SpeedProfile`, `-Quick`, `-History`, `-Json` |
| `hiz-profil` | Hazır hız profili çalıştırıcı/kataloğu (`-List`, `-CompareLast`, `-ExportPath`, `-ExportFormat`, `-Json`) |
| `speedtest` / `librespeed` | Resmi Ookla Speedtest CLI \| Açık kaynak LibreSpeed CLI hız ölçümü |
| `bufferbloat` / `waveform` | Yük altında gecikme ve Waveform notu (`A+` – `F`) + `Bloat Kaynagi` teşhisi |
| `pingzero` | Oyun sunucuları (Riot TR, CS2 Viyana/Frankfurt, Blizzard) paralel ICMP + TCP 443 ping/jitter |
| `dpi [ac\|kapat\|durum\|tara]` | GoodbyeDPI sansür engeli yönetimi ve erişim testi (`dpi-durum -Json`) |
| `dnstest` / `dnsleak` / `nextdns-durum` / `myip` | RFC 8484 DoH hız testi, IPv4/IPv6 DNS sızıntı denetimi (`-Json`), canlı NextDNS CLI/DPAPI kasa panosu (`-Json`) ve tam IPv4/IPv6 CIDR, geçit, DoH/proxy (`nextdns.exe`), Egress DNS PTR/PoP & ASN kimliği (`-Json`) |
| `flushdns` / `ports` / `killport` / `findport` | DNS önbelleği temizleme, dinleyen TCP portları (`-PublicOnly`, `-Json`), PID tekilleştirmeli/korumalı port kapatma (`-WhatIf`) ve boru hattı port sorgusu (`-Json`) |

### Araçlar ve Git (`subsystems/core.ps1`, `subsystems/tools.ps1`)
| Komut | Açıklama |
|---|---|
| `arsenik-doktor` | Profil sağlığı, yüklü alt sistemler ve CLI aracı envanteri |
| `arsenik-eklenti` | Gitignored `local\*.ps1` kullanıcı eklentilerini listeler/yeniden yükler |
| `ll` / `la` / `tree` / `view` | `eza` dosya listesi/ağaç görünümü ve `bat` renkli dosya görüntüleyici |
| `mkcd` / `fz` / `ep` | Dizin oluştur + gir \| `fd`+`fzf` etkileşimli atlama \| profili düzenle (`profil-duzenle`) |
| `z` / `zi` / `Ctrl+R` | `zoxide` dizin atlama ve `fzf` tekilleştirilmiş geçmiş arama |
| `gs` / `ga` / `gcommit` / `gp` / `gl` / `gd` / `gb` / `gco` / `gundo` | Hızlı Git kısayolları |
| `reload-profile` / `kaantrace` | Profili temiz yeniden yükler / profil olay günlüğünü gösterir |

---

## İsteğe Bağlı Ortam Değişkenleri

- `NEXTDNS_PROFILE_ID`: `dnstest` komutunda özel NextDNS profil kimliği kullanmak için
- `ARSENIK_REPO` / `ARSENIK_VERSION`: `Install-ArsenikProfile.ps1` uzak sürüm kurulum kaynağı ve etiket sabitleme için
- Kişisel araçlar (AI, medya indirici vb.) için `local\*.ps1` eklenti dizinini kullanın (`examples\local-plugins\README.md`).

---

## Doğrulama ve Test

```powershell
# Adversarial güvenlik & dayanıklılık paketi
& .\Tests\Adversarial_M1_Challenger.ps1

# Soğuk başlatma SLA ölçümü (PS 5.1 < 100 ms / PS 7+ < 200 ms SLA)
& .\Tests\Benchmark_M1_ColdStartup.ps1 -Iterations 5

# Dual-Engine E2E paketi (PS 5.1 + PS 7+, Tier 1-3)
& .\Tests\E2E\Run-E2ETests.ps1 -Tier 1,2,3 -Engine Both
```

---

## Lisans

Bu proje **MIT Lisansı** altında sunulmaktadır. Ayrıntılar için [`LICENSE`](LICENSE) dosyasına bakın.
