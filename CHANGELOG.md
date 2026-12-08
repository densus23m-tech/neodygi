# CHANGELOG â€” VMwareBot (Host, VM, Watchdog & Apps Script)

Catatan resmi setiap versi rilis di repository `densus23m-tech/neodygi` untuk memudahkan pemantauan perubahan maupun **rollback ke versi sebelumnya** jika diperlukan.

---

## v3.6.1 (Canary — Khusus PC TES `TESS`) — 2026-12-08 07:33 WIB
**Fokus:** Auto-Solve Patroli AI (Opsi A) — perbaikan sinkronisasi `WatchdogSha256` di `manifest_test.ini` + auto-recover & diagnostik akurat `TB_ID_ERROR` di `VMQueueAgent.exe`.
- **VM (`canary/VMQueueAgent.exe`)** — SHA256: `34cde386295adeced70fb0f35cb427aec04e23440e642aba2afa741a3739530c`
  - **`RestoreTbIdpwAndResume` Auto-Recover & Diagnostik TB:** Fallback baca `sampleId` dari baris `idpb:` jika tidak ada `id_Kelar:`/`id_ERROR:`, auto-recover `idpw.txt` dari `idpw.last_backup.txt` bila file `idpw.txt` TB sempat terhapus, dan kirim pesan WA yang jelas jika `idpw.txt` TB benar-benar kosong (tanpa looping tekan OK/F3).
- **Watchdog (`canary/VMwareWatchdog.exe`)** — SHA256: `98bffe6655c982cd7b4f26710ec2fb8423a5a158fbb465d00572f271a8fb2348`
  - Sinkronkan `WatchdogSha256` di `manifest_test.ini` yang sempat tertinggal pada `v3.6.0` agar rule auto-dismiss **`"Taking ownership of this virtual machine failed"`** (`OK`) aktif di Canary `TESS`.
- **Host (`canary/HostSheetBridge.exe`)** — SHA256: `04c9e8fc7998f70abd93206102743187d66682ac8999dedc6bc015d24109ee19` *(sama dengan v3.6.0)*
- **Status Rollout:** Canary via `manifest_test.ini` (`RestartVmsOnVmUpdate=false` — **0 VM di-restart**; `manifest.ini` & baris `DEFAULT` produksi tetap di `v3.6.0`).

---

## v3.4.8 (Canary — Khusus PC TES `TESS` / `DESKTOP-PCLPLTL`) — 2026-12-07 20:33 WIB
**Fokus:** Auto-Solve Patroli AI (Opsi A) — menambahkan rule otomatis di `VMwareWatchdog.exe` untuk popup VMware Workstation baru yang tertangkap di `LOG NOTIF VMWARE` (`BELUM ADA RULE` pada `TESS`, `18:41:32 WIB`).
- **Watchdog (`canary/VMwareWatchdog.exe`)** — SHA256: `98bffe6655c982cd7b4f26710ec2fb8423a5a158fbb465d00572f271a8fb2348`
  - Rule baru: Popup **`"Taking ownership of this virtual machine failed"`** (*"The virtual machine is in use by an application on your host computer"*, tombol **`OK`**) → otomatis klik **`OK`** secara aman (tanpa menghapus `.lck` dan tanpa mematikan VM yang sedang berjalan).
- **Host (`canary/HostSheetBridge.exe`)** — SHA256: `207ef09a242143694286fd52415dede65275e6490d4a7d89fe986e3cb362d24f` *(tidak berubah dari v3.4.7)*
- **VM (`canary/VMQueueAgent.exe`)** — SHA256: `86a558e9d6c7235b68cbbc301176e2e7eab83a7a1e917c1dfeece72de2b4e3ce` *(tidak berubah dari v3.4.7 — 0 VM di-restart saat auto-update!)*
- **Status Rollout:** Canary via `manifest_test.ini` (`manifest.ini` & baris `DEFAULT` produksi tetap di `v3.4.7`).

---

## v3.6.0 (Produksi Stabil — Audit Menyeluruh Anti-Hapus `idpw.txt` & Anti-Nabrak) — 2026-12-07 21:46 WIB
**Fokus:** Audit & perbaikan tuntas seluruh celah kehilangan `idpw.txt`, salah lapor "Stok Kosong", bentrok boot 36 VM, dan double-take.
- **Host (`Host/HostSheetBridge.exe`)** — SHA256: `04c9e8fc7998f70abd93206102743187d66682ac8999dedc6bc015d24109ee19`
  - **Protokol Status Akurat (`OK` / `PAUSED` / `TB_RESTORE` / `EMPTY`):** Tidak lagi salah mengirim `Status=EMPTY` saat `Auto Ambil ID = TIDAK` (`paused: true`) atau saat VM `TB` di-skip (`tbSkipped: true`).
  - **Gelombang Bertahap Anti-SSD Penuh:** Start & Restart VM berjalan per **6 VM** dengan **jeda 12 detik antar gelombang** (menghilangkan *boot storm* SSD pada PC 36 VM).
  - **Anti-Double-Take 5 Menit/VM**, **Auto-Split 2 Jendela Urut `inventory.vmls`** (buka tab per 6 VM), **Auto-Fix `.lck` Linked Clone Base VM**, **Fix `ResolveVmName` Chrome Remote Desktop**, serta **Manual `REOPEN_TABS`** + tools `BUKA_ULANG_TAB_VMWARE.bat`.
- **VM (`VM/VMQueueAgent.exe`)** — SHA256: `2729f5606b5569f7821d1c77809531eee5dc1636f5fcb5a8a579101ea2c30f68`
  - **Aturan Besi Anti-Hapus `C:\ID\idpw.txt`:** `WriteEmptyIdpw` kini memblokir keras penimpaan jika masih ada baris `idpb:` aktif, jika status `PAUSED` / `TB_RESTORE`, atau jika bukan benar-benar `Status=EMPTY` di 4 fungsi (`ProcessNotification`, `SwitchCmd`, `TargetedVmCmd`, `RoomConfig`). Otomatis backup ke `C:\ID\idpw.last_backup.txt` sebelum menulis ulang.
  - **Startup Pasif Murni (0% kill Macro/Z-Launcher)** + **Auto-Solve `MacroRecorder.exe - System Error (0xc0000005)` & Reopen Script**.
  - **VM TB 2-Tahap:** Tidak pernah ambil stok JOB; percobaan ke-1 ubah `id_Kelar`/`id_ERROR` → `idpb:` + OK + F3; jika terulang <30 menit kirim alert WA `TB_ID_ERROR` (digabung di laporan 30 menit).
  - **Self-Update Anti-Hilang:** `Environment.Exit(0)` + `_vm_self_swap.bat` (`taskkill` + `copy /y` 20×) + Mutex retry 30× (15 detik) + `ResponseTimeoutMs=180000` (3 menit).
- **Installer (`Host/SetupEngine.ps1`):** Bersihkan `queue\switch_cmd.txt` & `.req`/`.resp` basi sebelum install baru, reset bertahap per 6 VM (jeda 10s), tunggu hingga 110 detik untuk 36 VM.
- **Watchdog (`Watchdog/VMwareWatchdog.exe`)** — SHA256: `3cf4a3222d8792526287a08a478e66e50e498d6d1ca9339a51257e0fc7a7be58` (auto-solve `Take Ownership`, `I Copied It`, `Failed to lock` + `.lck` cleanup, `Too many concurrent operations`).

---

## v3.4.3 (Produksi Aktif Semua PC) — 2026-12-07 16:53 WIB
**Fokus:** Urutan Rapi & Buka Tab Lebih Dulu untuk PC 4 Room (36 VM / 2 Jendela VMware Workstation) — 0 VM di-restart saat auto-update!
- **Host (`Host/HostSheetBridge.exe`)** — SHA256: `33abe8357d4922bcb2c7bf8a13c494becd67577d4a6c8c0e8918c32162f1f2cb`
  - **Urutan Folder Library (`inventory.vmls`) + Natural Sort:** Membaca pembagian folder Library VMware (misal `VM KE 1` & `VM KE 2`, atau `1` & `2`) + natural numeric sort (`VM 1..27`, `VM 28..36`) sehingga tidak pernah acak antar jendela.
  - **Buka Tab Dulu → Baru Power-On (Jendela 1 dulu, lalu Jendela 2):**
    1. Membuka seluruh tab Jendela 1 (`VM KE 1` / 27 VM) secara berurutan via `vmware.exe` → jeda 4 detik agar posisi GUI tertata rapi → menyalakan seluruh VM Jendela 1.
    2. Lanjut membuka Jendela 2 terpisah (`vmware.exe -n`) dengan seluruh tab `VM KE 2` (9 VM) secara berurutan → jeda 4 detik → menyalakan seluruh VM Jendela 2.
- **VM & Watchdog:** Tidak berubah dari `v3.4.2` (0 VM di-restart saat rollout).

---

## v3.4.2 (Produksi Aktif Semua PC) — 2026-12-07 16:16 WIB
**Fokus:** Auto-Fix tuntas popup **`Failed to lock the file`** / **`Module 'Disk' power on failed`** pada VM Linked Clone (`-cl1.vmdk`) pasca PC tiba-tiba restart/mati lampu — 0 VM di-restart saat auto-update!
- **Host (`Host/HostSheetBridge.exe`)** — SHA256: `f0982365cfece68ea3214e75d87dee848dc1481856f0c5ca4ebfc367da2dbe50`
  - **Pembersihan `.lck` Yatim Hingga Folder Base/Master VM (`CleanupOrphanLocksForVms`):** Saat 0 `vmware-vmx.exe` berjalan (PC baru restart), otomatis menghapus folder & file `*.lck` di seluruh folder VM target **termasuk seluruh folder sibling/induk Linked Clone** di direktori `Virtual Machines` sebelum menyalakan VM.
- **Watchdog (`Watchdog/VMwareWatchdog.exe`)** — SHA256: `af0dd4846c83a5c7c541f393c77552c32eba28ab1b4778acd735df2011de5e12`
  - **Auto-Solve `Failed to lock the file` / `Module 'Disk' power on failed`:** Otomatis membaca path `.vmdk` dari dialog error, membersihkan `*.lck` yatim di folder VM + folder `parentFileNameHint` (Base VM), lalu klik **`OK`** agar tidak nyangkut di layar.
- **VM (`VM/VMQueueAgent.exe`)** — SHA256: `f738844bd4b17b1ba5a2ce4bf6de7f8b7c52ed907976b6c1137836cd0b79466a` *(tidak berubah dari v3.4.1 — 0 VM di-restart!)*.

---

## v3.4.1 (Canary — Khusus PC TES `PC-01`) — 2026-12-07 15:45 WIB
**Fokus:** Detektor DC Berulang Zero-Touch (`C:\Ssc\LogPB.txt`) + Auto-Split 2 Jendela VMware untuk PC 4 Room (36 VM / batas 29 tab VMware 12) + seluruh fitur Phase 2 (`v3.4.0`).
- **VM (`canary/VMQueueAgent.exe`)** — SHA256: `f738844bd4b17b1ba5a2ce4bf6de7f8b7c52ed907976b6c1137836cd0b79466a`
  - **Passive LogPB DC-Loop Watcher (`C:\Ssc\LogPB.txt`):** Memakai `FileSystemWatcher` lokal 100% pasif **HANYA saat `PointBlank.exe` TIDAK berjalan** (sebelum PB mulai — 0% CPU/disk/Shared Folder saat gameplay!). Jika `id_Login:` yang sama muncul **≥ 3× dalam 30 menit**, menulis sinyal ringan `queue\alerts\dc_<SafeId>.dcloop` (cooldown 30 menit per VM).
- **Host (`canary/HostSheetBridge.exe`)** — SHA256: `a990d218bc0b20d349399bd5e9578b4fc9fc461b14e9a8fdc92c60be679b060b`
  - **DC-Loop 30-Min Aggregator (`IngestDcLoopAlerts`):** Mengumpulkan semua sinyal `.dcloop` dari VM di PC yang sama dalam rolling window 30 menit dan mengirim 1 laporan ringkas ke WA/Dashboard: `PC 1 - 3 ID DC Berulang kali ( VM 1, VM 2, VM 3 )` (cooldown 15 menit).
  - **36-VM (4-Room) 2-Window VMware Auto-Split (`StartVmxBatchParallel`):** Jika target VM > 27 (batas hard 29 tab per jendela di VMware Workstation 12), otomatis membagi: Jendela 1 = 27 VM pertama (`vmrun start gui`), Jendela 2 = sisa VM (VM 28–36) dibuka lewat `vmware.exe -n -x` (jendela baru terpisah).
- **Status Rollout:** Canary khusus `PC-01` (`manifest_test.ini`), produksi tetap di `v3.3.1` sampai acc rollout.

---

## v3.4.0 (Canary — Khusus PC TES `PC-01`) — 2026-12-07 14:52 WIB
**Fokus:** Phase 2 — Auto-Check Website Point Blank ID (`pointblank.id/news/page`) + Auto-Update `C:\Zepetto\PointBlank\PBLauncher.exe` Pasca Maintenance Selasa (tanpa bergantung pada user!) + Host Auto-Recovery VM Mati Mendadak (`>= 10 menit`, cooldown 30 menit).
- **Host (`canary/HostSheetBridge.exe`)** — SHA256: `c407b2a1738116325f242b90b243cda86bc576d08353d942afde0b900765118e`
  - **Perintah `MT_RESUME:<YYYYMMDD>` (Anti-Loop 1× per Selasa):**
    - Jika `C:\Zepetto\PointBlank\PBLauncher.exe` ada di Host: buka launcher → pantau `PBLauncher.log` (`UPDATER_STATE_PATCH_END`, klik aman tombol `UPDATE` saat `PATCH_COMMAND_WAIT`, auto-retry 5 menit hingga 6× jika `UPDATER_STATE_FAIL`/server masih MT) → tutup `PBLauncher.exe` → otomatis nyalakan semua VM aktif dari snapshot!
    - Jika `PBLauncher.exe` tidak ada di Host (PB di dalam VM): otomatis lewati update Host → langsung nyalakan semua VM aktif agar auto-update di dalam VM!
  - **Host Auto-Recovery VM Mati (`CheckAndRecoverMissingVms`):** Jika VM nyala < snapshot selama ≥ 10 menit di luar jam MT Selasa, otomatis menyalakan hanya VM yang hilang (cooldown 30 menit).
- **Bot WA (`BotWA\bot.js` + `INSTALL_AUTOSTART_BOTWA.bat`):**
  - Auto-cek website `pointblank.id` tiap 5 menit di hari Selasa (`07:00–12:00 WIB`) + fallback `10:05 WIB` → otomatis picu `MT_RESUME` & lapor WA.
  - Perintah baru: `!cekmt`, `!mtselesai [PC]`, `!reboot <PC>`, `!startvm <PC>`, `!rename <Lama> <Baru>`, `!help`, plus Auto-Report `08:00 & 20:00 WIB` dan template ringkas stok per stage.
- **Status Rollout:** Canary khusus `PC-01` (`manifest_test.ini`), produksi tetap di `v3.3.1` sampai acc rollout.

---

## v3.3.1 (Produksi Aktif Semua PC) — 2026-12-07 13:48 WIB
**Fokus:** Promosi Produksi penuh setelah lulus seluruh tes live di PC TES (`TESS`) — All-in-One Setup 1-Klik (`VMwareBot_SETUP_1KLIK.bat`), SmartBoot pasca restart PC (≤3 menit, snapshot VM aktif anti VM cadangan, mode `gui` paralel cepat, tahan MT Selasa `05:00–10:00 WIB`), Auto-WIB (`SE Asia Standard Time`), Watchdog Auto-Solve (`Take Ownership` & `I Copied It`), Auto-Nama Google Remote Desktop (`host.json` dengan konversi rapi `|` → `-`), serta kontrol remote `RENAME_PC:<nama>` / `REBOOT_HOST:<id>` / `START_ALL_VMS` dari `CONFIG PC`. Heartbeat kembali normal **5 menit** untuk efisiensi 80 PC.
- **Host (`Host/HostSheetBridge.exe`)** — SHA256: `2c8eed629482fd24f0c0623888f05179eddad8bf4fb01dffc67e4af14d0718f8`
- **Watchdog (`Watchdog/VMwareWatchdog.exe`)** — SHA256: `fb6236a316f069a32f9bf5d1d2082ef7d3ace3bde51a3544de521dbc570b7dc4`
- **VM (`VM/VMQueueAgent.exe`)** — SHA256: `02e437f417d331bc0a1a5fde00a08031429f7a271a7a544783087f1d7468fa49` *(0 VM di-restart saat rollout `v3.3.1` dari `v3.1.8`!)*
- **Rollback cepat:** Kembalikan `manifest.ini` ke commit `71e7d8d` (`v3.1.8`) dan ubah `CONFIG PC!J2` ke `v3.1.8`.

---

## v3.2.1 (Canary — Khusus PC TES `DESKTOP-PCLPLTL`) — 2026-12-07 12:10 WIB
**Fokus:** Auto-Solve perdana dari patroli `LOG NOTIF VMWARE` — menambahkan 2 rule otomatis di `VMwareWatchdog.exe` untuk 2 popup VMware nyata yang tertangkap (`BELUM ADA RULE`).
- **Watchdog (`canary/VMwareWatchdog.exe`)** — SHA256: `fb6236a316f069a32f9bf5d1d2082ef7d3ace3bde51a3544de521dbc570b7dc4`
  - Rule 1: Popup **`"This virtual machine appears to be in use"`** → otomatis klik **`Take Ownership`** (tanpa mematikan VM).
  - Rule 2: Popup **`"This virtual machine might have been moved or copied"`** → otomatis klik **`I Copied It`** (tanpa mematikan VM).
  - Filter ketat `#32770` + proses/judul VMware tetap dipertahankan 100%.
- **Host (`canary/HostSheetBridge.exe`)** — SHA256: `bffd33a38fd4296546b52d33eb852378ac92e6654164dc9481cf8dfb823ff613` *(sama dengan v3.2.0)*
- **Status Rollout:** Canary khusus `DESKTOP-PCLPLTL` (`manifest.ini` produksi tetap di `v3.1.8`).

---

## v3.2.0 (Canary — Khusus PC TES `DESKTOP-PCLPLTL`) — 2026-12-07 11:52 WIB
**Fokus:** Smart Boot Auto-Start VM saat PC baru restart (≤ 3 menit uptime, anti nyalain VM cadangan, mode `gui` paralel cepat, tahan MT Selasa `05:00–10:00` WIB) + Pengaman auto-restore `_Single X-Code AIO.mcr` + installer 1-klik `AUTO_INSTALL_VM_1KLIK.bat`.
- **Host (`canary/HostSheetBridge.exe`)** — SHA256: `bffd33a38fd4296546b52d33eb852378ac92e6654164dc9481cf8dfb823ff613`
  - **Deteksi Restart PC Akurat (`<= 180 detik`):** Pakai Win32 `GetTickCount64()` + `last_autostart_boot.txt` (tidak pernah salah jalan saat auto-update / restart aplikasi).
  - **Snapshot VM Aktif (`Host\active_vms_snapshot.txt`):** Otomatis mencatat daftar `.vmx` yang benar-benar sedang menyala (`vmrun list`) saat PC sehat; VM cadangan yang mati 100% tidak pernah ikut dinyalakan. Fallback: hanya tab terbuka di `VMware\preferences.ini`.
  - **Auto-Start Bersamaan Mode `gui`:** Bersihkan folder `*.lck` yatim saat 0 VM jalan → nyalakan semua VM target secara paralel cepat (`Semaphore(4,4)`) + 1× Retry Pass → lapor ke `ALERTS WA`.
  - **Tahan Maintenance Selasa (`05:00–10:00` WIB):** Jika PC restart di jam MT Selasa, auto-start ditahan & lapor `BOOT_MT_HOLD`.
  - **Crash-Recovery Swap MCR:** Jika PC mati di tengah proses `AUTO_INSTALL_VM_1KLIK.bat`, Host otomatis mengembalikan `_Single X-Code AIO.mcr` asli dari `Backup_MCR_Asli\`.
- **Installer Baru:** `AUTO_INSTALL_VM_1KLIK.bat` — Otomatis backup & pindah `_Single X-Code AIO.mcr` → pasang `Install_VMwareBot.mcr` → restart semua VM (4 paralel) → tunggu 60 detik → kembalikan file asli + verifikasi >10 KB → restart semua VM untuk GB normal.
- **Status Rollout:** Canary via `manifest_test.ini` khusus `DESKTOP-PCLPLTL` (`manifest.ini` produksi tetap di `v3.1.8`).

---

## v3.1.8 (Produksi Aktif Semua PC) — 2026-12-05 19:35 WIB (Commit `71e7d8d`)
**Fokus:** Stabilitas penuh 5 tes live (`reset hard` 4 paralel, hapus `/a` & `F3`, auto-detect Room tanpa tag manual, 100% Zero-Touch GB).
- **Host (`Host/HostSheetBridge.exe`)** — SHA256: `d6d93d5a14f79d82dc7e778df8c42cfb85b136d5e863c04371426aa06a2e062f`
- **VM (`VM/VMQueueAgent.exe`)** — SHA256: `02e437f417d331bc0a1a5fde00a08031429f7a271a7a544783087f1d7468fa49`
- **Watchdog (`Watchdog/VMwareWatchdog.exe`)** — SHA256: `4480a825caba8cfb4439e1d43d3a4ee929fbef2507580a4a6dc9ddf964251f91`

---

## v3.1.4 â€” 2026-12-05 18:26 WIB
**Fokus:** Hapus pengiriman tombol `F3` setelah membuka Macro di Startup Gate (karena saat dibuka langsung otomatis Play â€” mengirim `F3` malah berisiko mem-pause Macro).
- **VM (`VMQueueAgent.exe`)** â€” SHA256: `dbb59f9e4616e6e6e49663185e1ada3aae3f8fcdb49d4a0093a8a97b1c2ecc8c`
  - Setelah Startup Gate selesai (StopPB + MacroRecorder kill â†’ update/kode/ID â†’ lapor `.pong`), cukup jalankan `MacroRecorder.exe /a` (atau shortcut Desktop) **tanpa menekan `F3`**, lalu langsung masuk **100% Zero-Touch GB**.
- **Host (`HostSheetBridge.exe`)** â€” SHA256: `407d42524a14635c8120f14e6e3a50ef0a47c537791ced9e6fa5d1dfb913a2b6`
- **Watchdog (`VMwareWatchdog.exe`)** â€” SHA256: `4480a825caba8cfb4439e1d43d3a4ee929fbef2507580a4a6dc9ddf964251f91`

---

## v3.1.3 â€” 2026-12-05 18:25 WIB (Commit `e8b3f3a`)
**Fokus:** Fix tuntas VM nyangkut di Editor `Jitbit Macro Recorder` / `Z-Launcher` â€” ikut menutup seluruh proses `StopPB.vbs` + menjalankan Jitbit dengan **`/a` (Auto-Play)** dan jaring pengaman `F3` jika Editor masih terbuka.
- **VM (`VMQueueAgent.exe`)** â€” SHA256: `4273c3423e2f2c0a5d068ea3d91349360e8987090629701c23032570c7b0ce04`
  - Pada Startup Gate, tutup bersih seluruh proses dari `StopPB.vbs` (`PointBlank`, `ZLauncher`, `CB`, `notepad`, `WerFault`) + `MacroRecorder` sebelum memproses update/kode/ID.
  - Selesai Startup Gate: jalankan `MacroRecorder.exe /a "Z:\Documents\_Single X-Code AIO.mcr"` (Auto-Play langsung tanpa nyangkut di Editor), plus cek 2,5 detik kemudian: jika jendela `"Jitbit Macro Recorder"` Editor masih terlihat, otomatis fokus & tekan `F3` (Play).
  - Setelah Macro berjalan â†’ masuk 100% Zero-Touch GB (tidur total).
- **Host (`HostSheetBridge.exe`)** â€” SHA256: `407d42524a14635c8120f14e6e3a50ef0a47c537791ced9e6fa5d1dfb913a2b6` *(sama dengan v3.1.2 â€” Host tetap online 100% dan langsung me-restart 27/27 VM paralel 4 jalur)*
- **Watchdog (`VMwareWatchdog.exe`)** â€” SHA256: `4480a825caba8cfb4439e1d43d3a4ee929fbef2507580a4a6dc9ddf964251f91`

---

## v3.1.2 â€” 2026-12-05 18:18 WIB (Commit `3cec9e2`)
**Fokus:** Cegah VM nyangkut di layar `Z-Launcher` saat Startup Gate + hapus status `NO_RESPONSE` palsu di `DATABASE KODE` (`PongTimeoutMinutes=0`).
- **VM (`VMQueueAgent.exe`)** â€” SHA256: `15a587dd1bac741d423534964707f53fe0c37239c9bd414431b4fdbc38d8863a`
  - Pada Startup Gate, `StopMacroRecorderProcesses()` ikut menutup `PBLauncher` / `ZLauncher` / `Z-Launcher(ID)` / `PointBlank` yang sempat terbuka setengah di detik awal boot, lalu menjalankan `_Single X-Code AIO` dari Desktop dalam kondisi bersih agar tidak pernah nyangkut di Z-Launcher.
- **Host (`HostSheetBridge.exe`)** â€” SHA256: `407d42524a14635c8120f14e6e3a50ef0a47c537791ced9e6fa5d1dfb913a2b6`
  - Default `PongTimeoutMinutes = 0` (termasuk clamp min `0` agar tidak ada status `NO_RESPONSE` palsu di mode Zero-Touch GB).
  - Tetap mencakup perbaikan penuh `LaunchSelfSwap` (retry 15Ã— setelah restart VM selesai) + `Semaphore(4,4)` (27/27 VM restart bersih).
- **Watchdog (`VMwareWatchdog.exe`)** â€” SHA256: `4480a825caba8cfb4439e1d43d3a4ee929fbef2507580a4a6dc9ddf964251f91`

---

## v3.1.1 â€” 2026-12-05 18:15 WIB (Commit `93c9b0b`)
**Fokus:** Perbaikan reliabilitas restart serentak 27â€“36 VM (**maksimal 4 `vmrun.exe` paralel via `Semaphore(4,4)`** + tunggu penuh hingga selesai) agar IPC VMware Workstation tidak drop/timeout dan **100% seluruh VM (27/27) ter-restart bersih** dalam ~15â€“20 detik.
- **Host (`HostSheetBridge.exe`)** â€” SHA256: `beb07b4b0d72e1d851f85b7968ff8ec70c40014f94f9b633de730aa972df0d08`
  - Unifikasi `ExecuteVmrunResetBatch` dengan `Semaphore(4,4)` (maks 4 proses `vmrun` serentak, timeout tunggu 120 detik) + fallback `soft â†’ hard` + laporan `VM_RESTART_DONE` (`X/Y VM berhasil`).
- **VM (`VMQueueAgent.exe`)** â€” SHA256: `00e51e38489637b40841311fdc09a924376256ac8163f1199c8b6ccfd6d0501f`
  - Cap versi `v3.1.1` (Startup Gate + Zero-Touch GB).
- **Watchdog (`VMwareWatchdog.exe`)** â€” SHA256: `4480a825caba8cfb4439e1d43d3a4ee929fbef2507580a4a6dc9ddf964251f91`

---

## v3.1.0 â€” 2026-12-05 18:10 WIB (Commit `e9e0323`)
**Fokus:** Arsitektur tunggal **Startup Gate (5â€“10 detik awal boot) + 100% Zero-Touch GB + Kendali Restart Presisi dari Host (`vmrun`)**. Menghilangkan semua mekanisme tumpang tindih di dalam VM.
- **VM (`VMQueueAgent.exe`)** â€” SHA256: `9ee014910a4e1556b7a92419633d33645501280b4fc707286c4860c97cd01136`
  - **Fase A â€” Startup Gate (1Ã— saat masuk Windows):** Tutup proses `MacroRecorder` jika keburu buka â†’ selesaikan semua tugas sekali jalan (auto-update EXE, `switch_cmd`, `vm_cmds` 1-VM, rename kode `DATABASE ROOM`, `code_rules`, `vm_flags`, kirim 1Ã— `.pong`) â†’ jalankan ulang script `_Single X-Code AIO` dari Desktop VM â†’ tidur total.
  - **Fase B â€” Selama GB Berjalan:** **100% Zero-Touch** (sama persis seringan versi 3 Desember: 0 akses Shared Folder, 0 ping-pong, 0 cek kode, 0 reboot dari dalam VM; hanya bangun saat muncul popup `"ID telah habis"` untuk tukar `idpw.txt`).
- **Host (`HostSheetBridge.exe`)** â€” SHA256: `3d4ae3c6584133be54ff6fe29df4296d55dee66a183335ebd3570cd400159b1f`
  - Kendali restart penuh & presisi dari PC Host via `vmrun reset` (paralel, fallback `soft â†’ hard`):
    - Ganti 1 VM (`EXP 100%` / Preemption customer) â†’ restart **hanya 1 VM tersebut**.
    - Ganti kode/ID di `DATABASE ROOM` â†’ restart **hanya VM di Room yang berubah**.
    - Update `VMQueueAgent.exe` / Macro / `SwitchCmd` â†’ restart **semua VM serentak**.
    - Update Host / Watchdog saja â†’ **0 VM di-restart**.
- **Apps Script (`Code.gs`)**
  - Dropdown `Aksi Room` disederhanakan menjadi `KODE_REBOOT` dan `GANTI_ID_REBOOT` (setiap perubahan kode/ID langsung dieksekusi bersih lewat restart Host).
- **Watchdog (`VMwareWatchdog.exe`)** â€” SHA256: `4480a825caba8cfb4439e1d43d3a4ee929fbef2507580a4a6dc9ddf964251f91`

---

## v3.0.6 â€” 2026-12-05 18:00 WIB (Commit `582611b`)
**Fokus:** Perbaikan krusial `LaunchSelfSwap` di `HostSheetBridge.exe` (tidak lagi balapan dengan restart VM, pakai retry loop 15Ã— sampai EXE lama keluar lalu otomatis menyalakan Host baru).
- **Host (`HostSheetBridge.exe`)** â€” SHA256: `2bc9648f9a499c0b6defcb4fcfccc55d990abb385c8d58348123e1dfbba1c54e`
  - `LaunchSelfSwap` dipanggil **tepat sebelum `ExitApp()`** (setelah restart VM selesai), bukan saat download, dan menggunakan retry loop 15Ã— agar `HostSheetBridge.exe` dijamin 100% menyala kembali setelah update gabungan Host + VM.
- **VM (`VMQueueAgent.exe`)** â€” SHA256: `1b6c13efdd072b9fbd6acaf400ee134d017cf69d89fb68dc14874fcbeeb6be00` *(sama dengan v3.0.5 â€” update Host saja, VM tidak di-restart)*
- **Watchdog (`VMwareWatchdog.exe`)** â€” SHA256: `4480a825caba8cfb4439e1d43d3a4ee929fbef2507580a4a6dc9ddf964251f91`

---

## v3.0.5 â€” 2026-12-05 17:49 WIB (Commit `74665f7`)
**Fokus:** Restart serentak **100% anti-gagal** (`ResolveVmrunPath` x86/x64 + fallback `DiscoverAllVmxPaths` + fallback `reset hard` jika `soft` gagal + laporan hasil live ke `ALERTS WA`) + pemicu update VM serentak untuk verifikasi live.
- **Host (`HostSheetBridge.exe`)** â€” SHA256: `76d004892d24022fa83e3663e85b1f79e7780293500af709d2fa107d0e3f3178`
  - Auto-cari `vmrun.exe` di `Program Files (x86)` maupun `Program Files`.
  - Jika `vmrun -T ws list` mengembalikan 0 padahal `vmware-vmx` menyala, otomatis fallback ke `DiscoverAllVmxPaths`.
  - Jika `vmrun reset soft` gagal, otomatis fallback ke `reset hard`, lalu kirim laporan hasil `VM_RESTART_DONE` (`X/Y VM berhasil`) ke Google Sheet.
- **VM (`VMQueueAgent.exe`)** â€” SHA256: `1b6c13efdd072b9fbd6acaf400ee134d017cf69d89fb68dc14874fcbeeb6be00`
  - Cap versi startup `v3.0.5` (Zero-Polling + Pause Macro saat update + Auto-Room Server/PW) sehingga memicu update & restart serentak di seluruh VM.
- **Watchdog (`VMwareWatchdog.exe`)** â€” SHA256: `4480a825caba8cfb4439e1d43d3a4ee929fbef2507580a4a6dc9ddf964251f91`

---

## v3.0.4 â€” 2026-12-05 17:42 WIB (Commit `169eeae`)
**Fokus:** Restart semua VM **serentak/paralel** (jeda 0,5 detik saja, total ~14 detik untuk 27 VM) saat ada update `VMQueueAgent.exe` / Macro â€” tidak lagi menunggu bergantian 12 detik/VM.
- **Host (`HostSheetBridge.exe`)** â€” SHA256: `3873ee709d02e4717f304285d51929fcd4dab21a30857de3499a1fd80b67375f`
  - `RestartAllRunningVmsStaggered` mengirim perintah `vmrun reset soft` secara paralel ke semua VM (jeda 500ms antar thread), jauh lebih cepat.
- **VM (`VMQueueAgent.exe`)** â€” SHA256: `08fd9e066be5668ae87a2b5c0b0259c1c059ff87bc031e11f8c861138b87bf31` *(sama dengan v3.0.3, sehingga update 3.0.3 â†’ 3.0.4 tidak me-restart VM)*
- **Watchdog (`VMwareWatchdog.exe`)** â€” SHA256: `4480a825caba8cfb4439e1d43d3a4ee929fbef2507580a4a6dc9ddf964251f91`

---

## v3.0.3 â€” 2026-12-05 17:37 WIB (Commit `e70b9ac`)
**Fokus:** Startup cepat (5â€“15 detik) + **Pause Macro (`F3`) otomatis saat ada update `VMQueueAgent.exe`, selesaikan semua tugas startup, lalu Resume Macro (`F3`) lagi!**
- **VM (`VMQueueAgent.exe`)** â€” SHA256: `08fd9e066be5668ae87a2b5c0b0259c1c059ff87bc031e11f8c861138b87bf31`
  - Ganti jeda startup 35â€“75 detik menjadi cek cepat begitu Shared Folder siap (mulai detik ke-5, retry tiap 3 detik maks 45 detik, lalu berhenti total masuk Zero-Polling).
  - Jika ada update `VMQueueAgent.exe` di Shared Folder: otomatis **Pause Macro (`F3`)** dulu â†’ timpa diri sendiri (`--resume-macro`) â†’ selesaikan `room_configs`/`code_rules`/lapor `.pong` â†’ **Resume Macro (`F3`)** otomatis!
  - Pada boot normal tanpa update: langsung kirim 1Ã— `.pong` (<0,05 detik) tanpa menghentikan Macro, lalu 0 polling saat GB.
- **Host (`HostSheetBridge.exe`)** â€” SHA256: `cb988dbe732dcd8e261620d7ac1f3276646d8d5eb1863b851d11ddace12eaf8f` *(sama dengan v3.0.2)*
- **Watchdog (`VMwareWatchdog.exe`)** â€” SHA256: `4480a825caba8cfb4439e1d43d3a4ee929fbef2507580a4a6dc9ddf964251f91`

---

## v3.0.2 â€” 2026-12-05 17:25 WIB (Commit `f73ccd4`)
**Fokus:** Auto-Restart VM bertahap saat `VMQueueAgent.exe` berubah (tanpa restart VM jika hanya Host/Watchdog yang berubah) + Changelog & panduan rollback.
- **Host (`HostSheetBridge.exe`)** â€” SHA256: `cb988dbe732dcd8e261620d7ac1f3276646d8d5eb1863b851d11ddace12eaf8f`
  - Tambah flag `RestartVmsOnVmUpdate=true`: jika `VM\VMQueueAgent.exe` mendapat update baru, Host otomatis me-restart semua VM aktif secara bertahap (`StaggerDelaySec`) agar seluruh VM langsung up-to-date.
  - Jika hanya `HostSheetBridge.exe` atau `VMwareWatchdog.exe` yang berubah, **VM tidak di-restart** (PB tetap berjalan normal).
- **VM (`VMQueueAgent.exe`)** â€” SHA256: `6b084c6b8797456cc3e438dee355e55a5a6355d0857bf1aaea11ced0a0df69e9` *(sama dengan v3.0.1, sehingga update dari 3.0.1 â†’ 3.0.2 tidak me-restart VM)*
- **Watchdog (`VMwareWatchdog.exe`)** â€” SHA256: `4480a825caba8cfb4439e1d43d3a4ee929fbef2507580a4a6dc9ddf964251f91`

---

## v3.0.1 â€” 2026-12-05 17:21 WIB (Commit `bf2ca72`)
**Fokus:** Mode **Zero-Polling saat GB** (hilangkan potensi DC bergantian) + Auto-deteksi Room dari Server & Password + Integrasi GB Customer (DYGI V6 & BOT-EXP).
- **VM (`VMQueueAgent.exe`)** â€” SHA256: `6b084c6b8797456cc3e438dee355e55a5a6355d0857bf1aaea11ced0a0df69e9`
  - Default `PingPongIntervalSeconds=0`: **0 akses Shared Folder (HGFS) saat PB sedang GB**.
  - Lapor kode `C:\` & Room dilakukan **1Ã— saat startup VM** (jeda acak 35â€“75 detik setelah boot + cek auto-update) **dan tiap kali selesai rotasi ID**.
  - Auto-deteksi Room langsung dari **Server + Channel + Password** (contoh: `BUNDIR JOB training 016 PW97 ...` â†’ `training-016-pw97`), tidak perlu tag `room1`â€“`room4` manual.
  - Dukungan penuh `ProcessTargetedVmCommandIfPending` (`queue\vm_cmds\<VM>.cmd`) untuk ganti ID **hanya 1 VM** (saat EXP customer â‰¥ 100% atau preemption antrean customer).
  - Semua fitur ubah kode (`DATABASE ROOM`, `ATURAN KODE`, `SwitchCmd`) tetap berjalan penuh saat rotasi ID & startup.
- **Host (`HostSheetBridge.exe`)** â€” SHA256: `7c2a060d29c9b9969ab53d26002f3f69a3a9d9031cb20fc06cc67e05bad4c79b`
  - Default `PongTimeoutMinutes=0` (tidak ada alert `VM_NO_RESPONSE` palsu pada mode Zero-Polling).
  - Teruskan `room` & `modeGb` ke Apps Script saat rotasi ID, serta tulis `queue\vm_cmds\<VM>.cmd` untuk perintah per-VM.
- **Apps Script (`Code.gs`)**
  - Auto-daftar PC baru di `CONFIG PC` (`ensurePcInConfigSheet_`).
  - Auto-rangkum kode `C:\` semua VM â†’ 1 baris per Room di `DATABASE ROOM` (Kode JOB, Kode TB, `ModeGB`).
  - Integrasi `ANTRIAN JOKI GB` (DYGI V6): `CUSTOMER_FIRST` / `CUSTOMER_ONLY`, auto-isi `PROSES GB EXP CHAR`, deteksi `REALISASI >= 100%` (ganti 1 VM + tulis `CHAR DONE`), auto-preemption tarik balik ID ternak ke Baris 2 `[PRIORITAS]` saat antrean customer masuk.

---

## v2.2.0 â€” 2026-12-05 (Commit `797a11b`)
**Fokus:** Rilis stabil pertama Auto-Update GitHub (Zero-Touch Host-only monitoring, Watchdog `#32770` strict filter, Pipeline 4 tahap + `OUT CLAN` FIFO).
- Monitoring Host-only tanpa WMI / `Process.Responding` / CPU polling / `*.lck`.
- Watchdog filter ketat kelas `#32770` + fix filter `.vmxf`.
- Pipeline `GO V2 â†’ OUT CLAN â†’ GO D1 â†’ GO M1/B1 â†’ GB TITLE (+ QC QuickChange.txt) â†’ STOK BARU`.

---

## Cara Rollback (Kembali ke Versi Sebelumnya)
Jika sewaktu-waktu ingin kembali ke versi sebelumnya (misalnya ke commit `bf2ca72` atau `797a11b`):
1. Di PC Admin, buka PowerShell di folder `C:\Users\PC LANA\.gemini\antigravity\scratch\vmwarebot-updates` lalu jalankan:
   ```powershell
   git checkout <KODE_COMMIT> -- Host VM Watchdog manifest.ini
   git commit -m "Rollback ke <VERSI>"
   git push origin main
   ```
2. Di Google Sheet `PB Pipeline 80PC` â†’ tab **`CONFIG PC`**, ubah `AppVersion` ke nomor baru (misal `3.0.1-rollback`).
3. Semua PC Host otomatis mengunduh & kembali ke binary versi tersebut dalam â‰¤5 menit.
