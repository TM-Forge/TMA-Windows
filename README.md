# TMA-Windows — Time Mini App สำหรับ Windows

เชลล์หน้าต่างแอปบน Windows ที่ใช้ Chromium Views สำหรับ Windows โดยเฉพาะ

## ภาพรวม

TMA-Windows เป็นโปรเจกต์แยกสำหรับ Windows โดยเฉพาะ ใช้สร้างหน้าต่างแอปแบบ frameless ที่มีแถบปุ่มควบคุมของ TMA เอง รองรับการเปิด URL ผ่าน argument และการปลุกหน้าต่างเดิมผ่าน named mutex/pipe ของ Windows โปรเจกต์นี้เป็นโปรเจกต์เฉพาะ Windows

## ฟีเจอร์

- Windows เท่านั้น (`is_win`) ใช้ Chromium `content_shell` + Views
- ต้องส่ง argument ด้วย `--` เท่านั้น: `--app-id ID`, `--size WxH`, `--open-url URL`
- กำหนด identity ด้วย `--app-id ID` และขนาดหน้าต่างด้วย `--size WxH` (ต้องระบุ)
- ปลุกหน้าต่างที่เปิดอยู่ด้วย `--activate` ผ่าน named pipe `\\.\pipe\TMFORGE-TMA-<app-id>-activate`
- ล็อก single instance ด้วย Windows named mutex
- โลโก้/สี/ปุ่ม caption และ fullscreen (F11) แบบเดียวกับ TMA

## ความต้องการ

- Windows 10/11 x64 (เครื่องจริงหรือ Windows VM) สำหรับ build
- Visual Studio 2022 พร้อม C++ desktop workload และ Windows SDK
- Windows SDK Debugging Tools (`dbghelp.dll`)
- Python 3, Git และ PowerShell 7

## วิธีรัน

```powershell
.\tma.exe --app-id tma --size 1280x720 --open-url https://example.com
.\scripts\run_tma.ps1 --app-id tma --size 1280x720 --open-url https://example.com
.\scripts\run_tma.ps1 --app-id TMG --size 1280x720 --open-url http://127.0.0.1:8652/
.\scripts\run_tma.ps1 --activate
```

## build และ release ในเครื่อง (Windows)

repo นี้ไม่ใช้ GitHub Actions build แล้ว — build และปล่อย release จากเครื่อง Windows จริงโดยตรง

หลัง clone repo นี้มา สามารถรันใน PowerShell 7:

```powershell
pwsh -File .\local-build-release.ps1
```

สคริปต์จะตรวจและติดตั้ง prerequisite, pin Chromium + graft `//tma`, build `tma.exe`, แพ็ก `tma-windows-<version>.zip` และ `.sha256` จากนั้นจะใช้ token จาก `$env:GITHUB_TOKEN` ถ้าตั้งไว้ หรือถาม GitHub token แบบ hidden input (`Read-Host -AsSecureString`) เพื่อสร้าง/อัปเดต release และอัปโหลด asset ขึ้น `TM-Forge/TMA-Windows` ให้อัตโนมัติ (token ไม่ถูกเก็บใน repo)

- asset ที่ได้: `tma-windows-<version>.zip` พร้อม `.sha256`
- build output อยู่ที่ `.tmforge-local\output\apps\TMA-Windows\`
- กำหนดจำนวน job ได้ด้วย `$env:JOBS` (ค่าเริ่มต้นคือจำนวน logical processor)

### สร้าง Windows VM บน Fedora (local-only)

ถ้ายังไม่มีเครื่อง Windows จริง สามารถสร้าง Windows 11 VM บน Fedora ที่มี KVM ได้:

```bash
./setup/setup-qemu-windows-runner.sh --dir ~/TM-Forge/qemu-windows-runner
```

สคริปต์จะติดตั้ง QEMU, สร้าง Windows 11 VM พร้อม OpenSSH, Git, Python 3.11, PowerShell 7, Visual Studio Build Tools และ Windows SDK/Debugging Tools จากนั้นพิมพ์คำสั่ง SSH ให้ — **ไม่มีการติดตั้งหรือลงทะเบียน GitHub Actions runner** และไม่ต้องใช้ runner token

## asset ของ release

`tma-windows-<version>.zip` ประกอบด้วยโฟลเดอร์ `tma-windows-<version>/`:

- `tma.exe`
- `content_shell.pak`, `icudtl.dat`, `snapshot_blob.bin`, `v8_context_snapshot.bin`
- DLL ของ ANGLE/Vulkan ที่มีใน build (`libEGL.dll`, `libGLESv2.dll`, `d3dcompiler_47.dll`, `vulkan-1.dll`)
- `LICENSE`

ไม่แพ็ก `locales/` และไม่สร้างโฟลเดอร์ `locales/` ตอนรัน (แพตช์ `ui/base/ui_base_paths.cc` ให้ `create_dir = false` แบบเดียวกับ TMA-Linux)

## การตั้งค่า

ไม่มีการใช้ `tma.conf` แล้ว — ชื่อ executable ถูกล็อกเป็น `tma.exe` และเวอร์ชันอ่านจาก `APP_VERSION`

`--app-id`, `--size` และ `--open-url` ต้องส่งตอนรันด้วย `--` ครบทั้งสามค่า ถ้าไม่ส่งจะไม่เปิดหน้าต่างและจบด้วย error

## repo ที่เกี่ยวข้อง

- [TMA-Linux](https://github.com/TM-Forge/TMA-Linux)
- [TMB-Linux](https://github.com/TM-Forge/TMB-Linux)
- [TMG-Linux](https://github.com/TM-Forge/TMG-Linux)
- [TML-Linux](https://github.com/TM-Forge/TML-Linux)
- [TMS-Linux](https://github.com/TM-Forge/TMS-Linux)
- [TMSystem](https://github.com/TM-Forge/TMSystem)

## สัญญาอนุญาต

GPL-3.0-or-later ดูรายละเอียดได้ที่ [LICENSE](LICENSE)
