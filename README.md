# VMwareBot Auto-Update Repository

Repository distribusi binary `.exe` (tanpa token/password/config) untuk Auto-Update 80 PC Host & 27 VM per PC.

## Isi File
- `Host/HostSheetBridge.exe`
- `VM/VMQueueAgent.exe`
- `Watchdog/VMwareWatchdog.exe`
- `manifest.ini` (berisi URL raw + hash SHA256 otomatis)

## Cara Pakai di Google Spreadsheet (`PB Pipeline 80PC`)
Pada tab **`CONFIG PC`** baris **`DEFAULT`**:
- **`UpdateSource`** = `https://raw.githubusercontent.com/<USERNAME>/vmwarebot-updates/main/manifest.ini`
- **`AppVersion`** = naikkan angkanya (mis. `2.2.0` → `2.2.1`) setiap kali selesai push update baru.
