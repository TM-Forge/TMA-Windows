# TMA-Windows — Time Mini App สำหรับ Windows

เชลล์หน้าต่างแอปบน Windows ที่ใช้ Chromium Views สำหรับ Windows โดยเฉพาะ

## ภาพรวม

TMA-Windows เป็นโปรเจกต์แยกสำหรับ Windows โดยเฉพาะ ใช้สร้างหน้าต่างแอปแบบ frameless ที่มีแถบปุ่มควบคุมของ TMA เอง รองรับการเปิด URL ผ่าน argument และการปลุกหน้าต่างเดิมผ่าน named mutex/pipe ของ Windows โปรเจกต์นี้เป็นโปรเจกต์เฉพาะ Windows

## ฟีเจอร์

- Windows เท่านั้น (`is_win`) ใช้ Chromium `content_shell` + Views
- ต้องส่ง argument ด้วย `--` เท่านั้น: `--app-id ID`, `--size WxH`, `--open-url URL`
- กำหนด identity ด้วย `--app-id ID` และขนาดหน้าต่างด้วย `--size WxH` (ต้องระบุ)
- ปลุกหน้าต่างที่เปิดอยู่ด้วย `--activate` ผ่าน named pipe `\\.\pipe\TMOS-TMA-<app-id>-activate`
- ล็อก single instance ด้วย Windows named mutex
- โลโก้/สี/ปุ่ม caption และ fullscreen (F11) แบบเดียวกับ TMA
- รองรับ Widevine CDM ผ่าน `WidevineCdm\...\win_x64\libwidevinecdm.dll` เมื่อมีไฟล์แนบ

## ความต้องการ

- Windows 10/11 x64
- Visual Studio 2022 พร้อม C++ desktop workload และ Windows SDK
- Python 3 และ Git
- GitHub Actions self-hosted Windows runner (`windows-qemu`) สำหรับ build/release

## วิธีรัน

```powershell
.\tma.exe --app-id tma --size 1280x720 --open-url https://example.com
.\scripts\run_tma.ps1 --app-id tma --size 1280x720 --open-url https://example.com
.\scripts\run_tma.ps1 --app-id TMG --size 1280x720 --open-url http://127.0.0.1:8652/
.\scripts\run_tma.ps1 --activate
```

## build บน GitHub

build ทั้งหมดทำบน GitHub Actions เท่านั้น โดยรันบน self-hosted runner `windows-qemu` ซึ่งเป็น Windows 11 VM บน QEMU/KVM

- repository: `https://github.com/TM-Forge/TMA-Windows`
- workflow: `.github/workflows/build-release.yml`
- trigger: `workflow_dispatch` (สั่ง build เองผ่าน GitHub Actions)
- asset ที่ได้: `tma-windows-<version>.zip` พร้อม `.sha256`

### เตรียม QEMU Windows runner ครั้งเดียว

บนเครื่อง Fedora ที่มี KVM และพื้นที่ว่างพอ (อย่างน้อย ~80 GB) รัน:

```bash
./scripts/setup-qemu-windows-runner.sh --token <runner-registration-token>
```

สคริปต์จะติดตั้ง QEMU, ดาวน์โหลด Windows 11 Enterprise Evaluation, สร้าง ISO สำหรับติดตั้งแบบ unattended (BIOS/MBR), ติดตั้ง Git/Python/PowerShell 7/Visual Studio Build Tools/Windows SDK และ GitHub Actions runner ลงทะเบียนให้ repo นี้ พร้อม start service ให้อัตโนมัติ

- token สร้างได้จาก `https://github.com/TM-Forge/TMA-Windows/settings/actions/runners/new`
- ค่าเริ่มต้น: VM อยู่ที่ `~/TMWorks/qemu-windows-runner`, SSH `127.0.0.1:2222`, VNC `127.0.0.1:5901`
- ดูตัวเลือกเพิ่มเติม: `./scripts/setup-qemu-windows-runner.sh --help`

ขั้นตอนใน workflow:
1. ติดตั้ง Python และ depot_tools
2. รัน `scripts/setup_chromium.ps1` เพื่อ pin Chromium และ graft `//tma`
3. รัน `scripts/build_tma.ps1` เพื่อ build target `tma`
4. รัน `scripts/package_tma.ps1` เพื่อแพ็ก `tma.exe` และ runtime files เป็น ZIP
5. สร้าง GitHub Release

## asset ของ release

`tma-windows-<version>.zip` ประกอบด้วยโฟลเดอร์ `tma-windows-<version>/`:

- `tma.exe`
- `content_shell.pak`, `icudtl.dat`, `snapshot_blob.bin`, `v8_context_snapshot.bin`
- DLL ของ ANGLE/Vulkan ที่มีใน build (`libEGL.dll`, `libGLESv2.dll`, `d3dcompiler_47.dll`, `vulkan-1.dll`)
- `locales/` และ `WidevineCdm/` เมื่อมี
- `APP_VERSION`, `LICENSE`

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
