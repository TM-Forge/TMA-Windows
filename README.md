# TMA-Windows — Time Mini App สำหรับ Windows

เชลล์หน้าต่างแอปบน Windows ที่ใช้ Chromium Views สำหรับ Windows โดยเฉพาะ

## ภาพรวม

TMA-Windows เป็นโปรเจกต์แยกสำหรับ Windows โดยเฉพาะ ใช้สร้างหน้าต่างแอปแบบ frameless ที่มีแถบปุ่มควบคุมของ TMA เอง รองรับการเปิด URL ผ่าน argument และการปลุกหน้าต่างเดิมผ่าน named mutex/pipe ของ Windows โปรเจกต์นี้เป็นโปรเจกต์เฉพาะ Windows

## ฟีเจอร์

- Windows เท่านั้น (`is_win`) ใช้ Chromium `content_shell` + Views
- เปิด URL ได้ด้วย `tma.exe URL`, `--open-url URL`, `--open-url=URL`
- กำหนด identity ได้ด้วย `--app-id ID` และขนาดขั้นต่ำด้วย `--size WxH`
- ปลุกหน้าต่างที่เปิดอยู่ด้วย `--activate` ผ่าน named pipe `\\.\pipe\TMOS-TMA-<app-id>-activate`
- ล็อก single instance ด้วย Windows named mutex
- โลโก้/สี/ปุ่ม caption และ fullscreen (F11) แบบเดียวกับ TMA
- รองรับ Widevine CDM ผ่าน `WidevineCdm\...\win_x64\libwidevinecdm.dll` เมื่อมีไฟล์แนบ

## ความต้องการ

- Windows 10/11 x64
- Visual Studio 2022 พร้อม C++ desktop workload และ Windows SDK
- Python 3 และ Git
- GitHub Actions `windows-latest` สำหรับ build/release

## วิธีรัน

หลังแตกไฟล์ ZIP แล้ว ให้รัน `install.bat` เพื่อติดตั้งไปที่ `%USERPROFILE%\TMWorks\tma` และแทนที่ของเดิมถ้ามีอยู่แล้ว จากนั้นรัน `tma.exe` ได้โดยตรง

```powershell
.\install.bat
%USERPROFILE%\TMWorks\tma\tma.exe --open-url https://example.com
.\scripts\run_tma.ps1 --open-url https://example.com
.\scripts\run_tma.ps1 --app-id TMG --size 1280x720 --open-url http://127.0.0.1:8652/
.\scripts\run_tma.ps1 --activate
```

## build บน GitHub

build ทั้งหมดทำบน GitHub Actions เท่านั้น โดยรันบน `windows-latest`

- repository: `https://github.com/TM-Gamine/TMA-Windows`
- workflow: `.github/workflows/build-release.yml`
- trigger: `workflow_dispatch` หรือ push tag `v*`
- asset ที่ได้: `tma-windows-<version>.zip` พร้อม `.sha256`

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
- `tma.conf`, `APP_VERSION`, `LICENSE` และ `install.bat`

## การตั้งค่า

`tma.conf` ใช้กำหนดค่า identity ของแอป:

| คีย์ | ค่าเริ่มต้น | คำอธิบาย |
|---|---|---|
| `app_name` | `tma` | ชื่อไฟล์ executable (`tma.exe`) |
| `app_id` | `tma` | identity สำหรับ mutex/pipe ของ Windows |
| `version` | `1.0.0` | เวอร์ชันของ TMA-Windows |
| `startup` | `url:https://example.com` | URL เริ่มต้นเมื่อไม่ส่ง argument |
| `min_width` | `320` | ความกว้างขั้นต่ำของเนื้อหา (px) |
| `min_height` | `200` | ความสูงขั้นต่ำของเนื้อหา (px) |

## repo ที่เกี่ยวข้อง

- [TMA-Linux](https://github.com/TM-Gamine/TMA-Linux)
- [TMB-Linux](https://github.com/TM-Gamine/TMB-Linux)
- [TMG-Linux](https://github.com/TM-Gamine/TMG-Linux)
- [TML-Linux](https://github.com/TM-Gamine/TML-Linux)
- [TMS-Linux](https://github.com/TM-Gamine/TMS-Linux)
- [TMSystem](https://github.com/TM-Gamine/TMSystem)

## สัญญาอนุญาต

GPL-3.0-or-later ดูรายละเอียดได้ที่ [LICENSE](LICENSE)
