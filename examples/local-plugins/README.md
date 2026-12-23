# Yerel Eklentiler (`local/`)

`arsenik-cli`, kişisel veya makineye özgü komutları çekirdek depodan ayırmak için `local/` dizinini destekler.

- `local/` dizini `.gitignore` içindedir; hiçbir yerel dosya sürüme dahil edilmez veya `Install-ArsenikProfile.ps1` tarafından silinmez/üzerine yazılmaz.
- `local\*.ps1` dosyaları profil açılışında (`Microsoft.PowerShell_profile.ps1`) ve `reload-profile` veya `arsenik-eklenti reload` çağrısında alfabetik sırayla ve `try/catch` korumalı olarak yüklenir.
- `local\` dizini yoksa açılış sırasında herhangi bir disk taraması yapılmaz.

## Örnek Eklenti

`local\ornek.ps1` adıyla UTF-8 BOM + CRLF biçiminde bir dosya oluşturarak özel fonksiyonlarınızı tanımlayabilirsiniz:

```powershell
function global:merhaba-yerel {
    [CmdletBinding()]
    param([string]$Isim = 'Dunya')
    Write-Output "Merhaba, $Isim"
}
```

## Yönetim Komutları

- `arsenik-eklenti list` — Yüklü yerel eklenti dosyalarını listeler.
- `arsenik-eklenti reload` — `local\*.ps1` dosyalarını yeniden yükler.
- `arsenik-eklenti help` — Kısa yardım gösterir.
