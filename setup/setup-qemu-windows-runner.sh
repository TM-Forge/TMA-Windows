#!/usr/bin/env bash
# Owner: Time And Time Studio
# Date: 2026-12-25 00:00 +0700
#
# One-shot Fedora setup for a Windows 11 VM in QEMU/KVM and a GitHub Actions
# self-hosted runner registered to TM-Forge/TMA-Windows.
#
# What it does:
#   1. Installs the Fedora host prerequisites (QEMU, genisoimage, curl, ssh).
#   2. Downloads Windows 11 Enterprise Evaluation, the actions runner, Git,
#      Python, PowerShell 7, OpenSSH and Visual Studio Build Tools.
#   3. Creates an unattended Windows install ISO (BIOS/MBR, LabConfig bypass,
#      local admin account, QEMU user-network setup download).
#   4. Boots QEMU in the background, waits for Windows and the first-logon
#      setup script to finish, then registers and starts the runner service.
#
# Usage:
#   RUNNER_TOKEN=<registration-token> ./setup/setup-qemu-windows-runner.sh
#   ./setup/setup-qemu-windows-runner.sh --token <registration-token>
#
# The registration token is short-lived and can be copied from:
#   https://github.com/TM-Forge/TMA-Windows/settings/actions/runners/new
#
# Optional environment / flags:
#   QEMU_WIN_DIR      VM directory (default: ~/TMWorks/qemu-windows-runner)
#   QEMU_CPUS         vCPUs (default: 12)
#   QEMU_MEMORY_MB    RAM in MiB (default: 20480)
#   QEMU_DISK_SIZE    qcow2 virtual size (default: 140G)
#   QEMU_SSH_PORT     hostfwd SSH port (default: 2222)
#   QEMU_HTTP_PORT    host HTTP staging port (default: 8080)
#   RUNNER_VERSION    actions runner version (default: 2.339.1)
#   --repo OWNER/REPO --name NAME --labels LABELS --force
#
# Requirements: Fedora host with KVM (/dev/kvm) and enough free disk space.

set -euo pipefail

REPO="TM-Forge/TMA-Windows"
RUNNER_NAME="qemu-windows"
RUNNER_LABELS="windows-qemu"
RUNNER_VERSION="${RUNNER_VERSION:-2.339.1}"
RUNNER_TOKEN="${RUNNER_TOKEN:-}"
VM_DIR="${QEMU_WIN_DIR:-$HOME/TMWorks/qemu-windows-runner}"
CPUS="${QEMU_CPUS:-12}"
MEMORY="${QEMU_MEMORY_MB:-20480}"
DISK_SIZE="${QEMU_DISK_SIZE:-140G}"
SSH_PORT="${QEMU_SSH_PORT:-2222}"
VNC_DISPLAY="${QEMU_VNC_DISPLAY:-1}"
HTTP_PORT="${QEMU_HTTP_PORT:-8080}"
FORCE=0

WINDOWS_ISO_URL="https://go.microsoft.com/fwlink/?linkid=2289031"
WINDOWS_ISO_NAME="Win11_EnterpriseEval_26100_en-us.iso"
OPENSSH_URL="https://github.com/PowerShell/Win32-OpenSSH/releases/download/10.4.0.0p1-Preview/OpenSSH-Win64.zip"
GIT_URL="https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/Git-2.56.1.2-64-bit.exe"
PYTHON_URL="https://www.python.org/ftp/python/3.11.9/python-3.11.9-amd64.exe"
PWSH_URL="https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/PowerShell-7.7.1-win-x64.zip"
VS_URL="https://aka.ms/vs/17/release/vs_buildtools.exe"
WINSDK_SETUP_URL="https://download.microsoft.com/download/46742ab5-6592-4968-a793-129e7f3bc55a/KIT_BUNDLE_WINDOWSSDK_MEDIACREATION/winsdksetup.exe"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
log() { printf '==> %s\n' "$*"; }
usage() { sed -n '2,34p' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo) REPO="${2:?--repo needs OWNER/REPO}"; shift 2 ;;
    --name) RUNNER_NAME="${2:?--name needs a value}"; shift 2 ;;
    --labels) RUNNER_LABELS="${2:?--labels needs a value}"; shift 2 ;;
    --token) RUNNER_TOKEN="${2:?--token needs a value}"; shift 2 ;;
    --dir) VM_DIR="${2:?--dir needs a path}"; shift 2 ;;
    --cpus) CPUS="${2:?--cpus needs a number}"; shift 2 ;;
    --memory) MEMORY="${2:?--memory needs MiB}"; shift 2 ;;
    --disk-size) DISK_SIZE="${2:?--disk-size needs a size}"; shift 2 ;;
    --ssh-port) SSH_PORT="${2:?--ssh-port needs a port}"; shift 2 ;;
    --http-port) HTTP_PORT="${2:?--http-port needs a port}"; shift 2 ;;
    --runner-version) RUNNER_VERSION="${2:?--runner-version needs a version}"; shift 2 ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1 (use --help)" ;;
  esac
done

[[ -r /etc/os-release ]] || die "/etc/os-release is missing"
# shellcheck disable=SC1091
source /etc/os-release
[[ ${ID:-} == "fedora" ]] || die "this script supports Fedora only (detected ${PRETTY_NAME:-unknown})"

SUDO=()
if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  command -v sudo >/dev/null || die "sudo is required"
  SUDO=(sudo)
fi

# --- host prerequisites -----------------------------------------------------
missing=()
for tool in qemu-system-x86_64 qemu-img genisoimage python3 curl ssh ssh-keygen scp; do
  command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
done
if ((${#missing[@]})); then
  command -v dnf >/dev/null || die "dnf is required to install: ${missing[*]}"
  log "Installing Fedora prerequisites (${missing[*]})"
  "${SUDO[@]}" dnf install -y qemu-system-x86-core qemu-img genisoimage python3 curl openssh-clients
fi

if [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
  die "/dev/kvm is unavailable; KVM is required for a usable Windows VM"
fi

if [[ -z "$RUNNER_TOKEN" ]]; then
  read -r -s -p "GitHub runner registration token for $REPO: " RUNNER_TOKEN
  printf '\n'
fi
[[ -n "$RUNNER_TOKEN" ]] || die "runner registration token is required"
[[ "$REPO" == */* ]] || die "--repo must be OWNER/REPO"
[[ "$CPUS" =~ ^[1-9][0-9]*$ ]] || die "--cpus must be a positive integer"
[[ "$MEMORY" =~ ^[1-9][0-9]*$ ]] || die "--memory must be a positive integer"
[[ "$SSH_PORT" =~ ^[1-9][0-9]*$ ]] || die "--ssh-port must be a positive integer"
[[ "$HTTP_PORT" =~ ^[1-9][0-9]*$ ]] || die "--http-port must be a positive integer"

mkdir -p "$VM_DIR"
VM_DIR="$(cd -- "$VM_DIR" && pwd)"
cd "$VM_DIR"

if [[ -f "$VM_DIR/qemu.pid" ]] && kill -0 "$(cat "$VM_DIR/qemu.pid" 2>/dev/null)" 2>/dev/null; then
  die "a QEMU instance from this directory is already running (pid $(cat "$VM_DIR/qemu.pid"))"
fi
if [[ -e "$VM_DIR/win11.qcow2" ]]; then
  if ((FORCE != 1)); then
    die "$VM_DIR/win11.qcow2 already exists; pass --force to replace the VM disk"
  fi
  rm -f "$VM_DIR/win11.qcow2"
fi

# --- staged files -----------------------------------------------------------
fetch() {
  local url="$1" dest="$2"
  if [[ -s "$dest" ]]; then
    return 0
  fi
  log "Downloading $(basename "$dest")"
  local tmp="${dest}.part"
  rm -f "$tmp"
  curl -fL --retry 5 --retry-delay 3 -o "$tmp" "$url"
  mv -f "$tmp" "$dest"
}

fetch "$WINDOWS_ISO_URL" "$WINDOWS_ISO_NAME"
fetch "$OPENSSH_URL" "OpenSSH-Win64.zip"
fetch "$GIT_URL" "Git-2.56.1.2-64-bit.exe"
fetch "$PYTHON_URL" "python-3.11.9-amd64.exe"
fetch "$PWSH_URL" "PowerShell-7.7.1-win-x64.zip"
fetch "$VS_URL" "vs_buildtools.exe"
fetch "$WINSDK_SETUP_URL" "winsdksetup.exe"
fetch "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-win-x64-${RUNNER_VERSION}.zip" \
  "actions-runner-win-x64-${RUNNER_VERSION}.zip"

if [[ ! -f "$VM_DIR/runner_key" ]]; then
  ssh-keygen -t ed25519 -N '' -f "$VM_DIR/runner_key" -C "tmos-qemu-runner" >/dev/null
fi
chmod 600 "$VM_DIR/runner_key"
PUBKEY="$(cat "$VM_DIR/runner_key.pub")"

# --- host HTTP server for first-logon downloads -----------------------------
if curl -fsSI "http://127.0.0.1:${HTTP_PORT}/" >/dev/null 2>&1; then
  die "host port ${HTTP_PORT} is already in use; set QEMU_HTTP_PORT"
fi
nohup python3 -m http.server "$HTTP_PORT" --bind 0.0.0.0 --directory "$VM_DIR" \
  >"$VM_DIR/http.log" 2>&1 &
HTTP_PID=$!
cleanup() {
  kill "$HTTP_PID" 2>/dev/null || true
}
trap cleanup EXIT
sleep 1
curl -fsSI "http://127.0.0.1:${HTTP_PORT}/" >/dev/null || die "host HTTP staging server failed to start"

# --- Windows first-logon setup script --------------------------------------
cat > "$VM_DIR/setup.ps1" <<'PSEOF'
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
Start-Transcript -Path C:\setup.log -Append
function Log([string]$m) { Write-Host $m; Add-Content -Path C:\setup-status.txt -Value $m }
function Download([string]$name, [string]$dest) {
  for ($i = 0; $i -ne 120; $i++) {
    try {
      Invoke-WebRequest -UseBasicParsing -Uri ('http://10.0.2.2:@HTTP_PORT@/' + $name) -OutFile $dest
      return
    } catch {
      Start-Sleep -Seconds 5
    }
  }
  throw "download failed: $name"
}
try {
  Log 'setup: start'
  New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name LongPathsEnabled -Value 1 -PropertyType DWord -Force | Out-Null
  Set-ExecutionPolicy -Scope LocalMachine -ExecutionPolicy RemoteSigned -Force -ErrorAction SilentlyContinue
  Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name 'fDenyTSConnections' -Value 0 -ErrorAction SilentlyContinue
  Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -Name 'UserAuthentication' -Value 0 -ErrorAction SilentlyContinue
  Enable-NetFirewallRule -DisplayGroup 'Remote Desktop' -ErrorAction SilentlyContinue

  Log 'setup: installing OpenSSH Server'
  try {
    Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0 -ErrorAction Stop | Out-Null
  } catch {
    Log ('setup: capability failed: ' + $_)
  }
  $needZip = $false
  $sshd = Get-Service sshd -ErrorAction SilentlyContinue
  if (-not $sshd) {
    $needZip = $true
  } else {
    try {
      Set-Service sshd -StartupType Automatic
      Start-Service sshd -ErrorAction Stop
    } catch {
      Log ('setup: capability sshd start failed: ' + $_)
      $needZip = $true
    }
  }
  if ($needZip) {
    Log 'setup: installing Win32-OpenSSH zip'
    Download 'OpenSSH-Win64.zip' 'C:\OpenSSH-Win64.zip'
    if (Test-Path 'C:\OpenSSH-Win64') { Remove-Item -Recurse -Force 'C:\OpenSSH-Win64' -ErrorAction SilentlyContinue }
    Expand-Archive -Path 'C:\OpenSSH-Win64.zip' -DestinationPath 'C:\' -Force
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File 'C:\OpenSSH-Win64\install-sshd.ps1'
    & icacls.exe 'C:\ProgramData\ssh' /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'Administrators:(OI)(CI)F' 'NT SERVICE\sshd:(OI)(CI)F' 2>$null | Out-Null
    Set-Service sshd -StartupType Automatic
    Start-Service sshd -ErrorAction SilentlyContinue
  }
  Start-Sleep -Seconds 2
  try { Restart-Service sshd -Force -ErrorAction Stop; Start-Sleep -Seconds 2 } catch { Log ('setup: sshd restart failed: ' + $_) }
  Log ('setup: sshd status: ' + (Get-Service sshd).Status)
  New-NetFirewallRule -Name 'SSH22' -DisplayName 'SSH22' -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow -Enabled True -Profile Any -ErrorAction SilentlyContinue | Out-Null

  $sshDir = Join-Path $env:USERPROFILE '.ssh'
  New-Item -ItemType Directory -Force -Path $sshDir | Out-Null
  $pub = '@PUBKEY@'
  Set-Content -Path (Join-Path $sshDir 'authorized_keys') -Value $pub -Encoding ASCII
  & icacls.exe $sshDir /inheritance:r /grant:r "$($env:USERNAME):(OI)(CI)F" 'SYSTEM:(OI)(CI)F' 'Administrators:(OI)(CI)F' | Out-Null
  & icacls.exe (Join-Path $sshDir 'authorized_keys') /inheritance:r /grant:r "$($env:USERNAME):F" 'SYSTEM:F' 'Administrators:F' | Out-Null
  $adminKeys = 'C:\ProgramData\ssh\administrators_authorized_keys'
  Set-Content -Path $adminKeys -Value $pub -Encoding ASCII
  & icacls.exe $adminKeys /inheritance:r /grant:r 'SYSTEM:F' 'Administrators:F' | Out-Null
  Log 'setup: ssh key installed'

  if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Log 'setup: installing Git'
    Download 'Git-2.56.1.2-64-bit.exe' 'C:\Git-installer.exe'
    $p = Start-Process -FilePath 'C:\Git-installer.exe' -ArgumentList '/VERYSILENT','/NORESTART','/NOCANCEL','/SP-','/CLOSEAPPLICATIONS' -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "Git install failed: $($p.ExitCode)" }
    $gitCmd = 'C:\Program Files\Git\cmd'
    $env:Path = $gitCmd + ';' + $env:Path
    $mp = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    if (($mp -split ';') -notcontains $gitCmd) {
      [Environment]::SetEnvironmentVariable('Path', ($mp.TrimEnd(';') + ';' + $gitCmd), 'Machine')
    }
    & "$gitCmd\git.exe" config --system core.longpaths true
    Log 'setup: git installed'
  }

  if (-not (Test-Path 'C:\Python311\python.exe')) {
    Log 'setup: installing Python 3.11.9'
    Download 'python-3.11.9-amd64.exe' 'C:\python-installer.exe'
    $p = Start-Process -FilePath 'C:\python-installer.exe' -ArgumentList '/quiet','InstallAllUsers=1','PrependPath=1','Include_test=0','TargetDir=C:\Python311' -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "Python install failed: $($p.ExitCode)" }
    $env:Path = 'C:\Python311;C:\Python311\Scripts;' + $env:Path
    Log 'setup: python installed'
  }

  if (-not (Test-Path 'C:\Program Files\PowerShell\7\pwsh.exe')) {
    Log 'setup: installing PowerShell 7'
    Download 'PowerShell-7.7.1-win-x64.zip' 'C:\pwsh.zip'
    $pwshDir = 'C:\Program Files\PowerShell\7'
    New-Item -ItemType Directory -Force -Path $pwshDir | Out-Null
    Expand-Archive -LiteralPath 'C:\pwsh.zip' -DestinationPath $pwshDir -Force
    $env:Path = $pwshDir + ';' + $env:Path
    $mp = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    if (($mp -split ';') -notcontains $pwshDir) {
      [Environment]::SetEnvironmentVariable('Path', ($mp.TrimEnd(';') + ';' + $pwshDir), 'Machine')
    }
    Log 'setup: powershell 7 installed'
  }

  $vswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
  $haveCpp = $false
  $vsPath = $null
  if (Test-Path $vswhere) {
    $found = & $vswhere -products * -latest -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null | Select-Object -First 1
    if ($found) { $haveCpp = $true; $vsPath = $found.Trim() }
  }
  if (-not $haveCpp) {
    Log 'setup: installing Visual Studio Build Tools'
    Download 'vs_buildtools.exe' 'C:\vs_buildtools.exe'
    $vsArgs = @(
      '--quiet','--wait','--norestart','--nocache','--installPath','C:\BuildTools',
      '--add','Microsoft.VisualStudio.Workload.VCTools',
      '--add','Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
      '--add','Microsoft.VisualStudio.Component.VC.ATLMFC',
      '--add','Microsoft.VisualStudio.Component.Windows11SDK.26100',
      '--includeRecommended'
    )
    $p = Start-Process -FilePath 'C:\vs_buildtools.exe' -ArgumentList $vsArgs -Wait -PassThru
    if ($p.ExitCode -ne 0 -and $p.ExitCode -ne 3010) { throw "VS Build Tools install failed: $($p.ExitCode)" }
    $vsPath = 'C:\BuildTools'
    Log 'setup: Visual Studio Build Tools installed'
  }
  if ($vsPath) {
    [Environment]::SetEnvironmentVariable('vs2022_install', $vsPath, 'Machine')
    $env:vs2022_install = $vsPath
    Log "setup: vs2022_install=$vsPath"
  }

  $dbgHelp = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\Debuggers\x64\dbghelp.dll'
  if (-not (Test-Path $dbgHelp)) {
    Log 'setup: installing Windows SDK Debugging Tools'
    Download 'winsdksetup.exe' 'C:\winsdksetup.exe'
    $p = Start-Process -FilePath 'C:\winsdksetup.exe' -ArgumentList '/features','OptionId.WindowsDesktopDebuggers','/quiet','/norestart' -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "Windows SDK Debugging Tools install failed: $($p.ExitCode)" }
    Log 'setup: Windows SDK Debugging Tools installed'
  }

  Log 'setup: extracting GitHub Actions runner'
  New-Item -ItemType Directory -Force -Path 'C:\actions-runner' | Out-Null
  if (-not (Test-Path 'C:\actions-runner\config.cmd')) {
    Download 'actions-runner-win-x64-@RUNNER_VERSION@.zip' 'C:\actions-runner\runner.zip'
    Expand-Archive -Path 'C:\actions-runner\runner.zip' -DestinationPath 'C:\actions-runner' -Force
    Remove-Item -Force 'C:\actions-runner\runner.zip' -ErrorAction SilentlyContinue
  }
  try { Add-MpPreference -ExclusionPath 'C:\actions-runner' -ErrorAction SilentlyContinue } catch {}

  Log 'TOOLS_READY'
  Set-Content -Path 'C:\vm-ready.txt' -Value 'ready' -Encoding ASCII
} catch {
  Log ('setup: ERROR: ' + $_)
  Set-Content -Path 'C:\vm-error.txt' -Value ($_ | Out-String) -Encoding ASCII
}
Stop-Transcript
PSEOF

python3 - "$VM_DIR/setup.ps1" "$PUBKEY" "$HTTP_PORT" "$RUNNER_VERSION" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1])
s = p.read_text()
s = s.replace('@PUBKEY@', sys.argv[2])
s = s.replace('@HTTP_PORT@', sys.argv[3])
s = s.replace('@RUNNER_VERSION@', sys.argv[4])
p.write_text(s)
PY

# --- unattended Windows answer file (BIOS/MBR install) ---------------------
mkdir -p "$VM_DIR/seed"
cat > "$VM_DIR/seed/autounattend.xml" <<XMLEOF
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
  <settings pass="windowsPE">
    <component name="Microsoft-Windows-International-Core-WinPE" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
      <SetupUILanguage><UILanguage>en-US</UILanguage></SetupUILanguage>
      <InputLocale>en-US</InputLocale>
      <SystemLocale>en-US</SystemLocale>
      <UILanguage>en-US</UILanguage>
      <UserLocale>en-US</UserLocale>
    </component>
    <component name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
      <RunSynchronous>
        <RunSynchronousCommand wcm:action="add"><Order>1</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassTPMCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>2</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassSecureBootCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>3</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassRAMCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>4</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassCPUCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>5</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassStorageCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add"><Order>6</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassDiskCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
      </RunSynchronous>
      <DiskConfiguration>
        <Disk wcm:action="add">
          <DiskID>0</DiskID>
          <WillWipeDisk>true</WillWipeDisk>
          <CreatePartitions>
            <CreatePartition wcm:action="add"><Order>1</Order><Type>Primary</Type><Size>500</Size></CreatePartition>
            <CreatePartition wcm:action="add"><Order>2</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition>
          </CreatePartitions>
          <ModifyPartitions>
            <ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Active>true</Active><Format>NTFS</Format><Label>System</Label></ModifyPartition>
            <ModifyPartition wcm:action="add"><Order>2</Order><PartitionID>2</PartitionID><Format>NTFS</Format><Label>Windows</Label><Letter>C</Letter></ModifyPartition>
          </ModifyPartitions>
        </Disk>
        <WillShowUI>OnError</WillShowUI>
      </DiskConfiguration>
      <ImageInstall>
        <OSImage>
          <InstallFrom><MetaData wcm:action="add"><Key>/IMAGE/INDEX</Key><Value>1</Value></MetaData></InstallFrom>
          <InstallTo><DiskID>0</DiskID><PartitionID>2</PartitionID></InstallTo>
          <WillShowUI>OnError</WillShowUI>
        </OSImage>
      </ImageInstall>
      <UserData>
        <AcceptEula>true</AcceptEula>
        <FullName>TM Forge</FullName>
        <Organization>TM-Forge</Organization>
      </UserData>
    </component>
  </settings>
  <settings pass="specialize">
    <component name="Microsoft-Windows-Deployment" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
      <RunSynchronous>
        <RunSynchronousCommand wcm:action="add"><Order>1</Order><Path>reg add HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System /v EnableLUA /t REG_DWORD /d 0 /f</Path></RunSynchronousCommand>
      </RunSynchronous>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
      <ComputerName>qemu-windows</ComputerName>
      <TimeZone>UTC</TimeZone>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
      <InputLocale>en-US</InputLocale>
      <SystemLocale>en-US</SystemLocale>
      <UILanguage>en-US</UILanguage>
      <UserLocale>en-US</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
      <OOBE>
        <HideEULAPage>true</HideEULAPage>
        <HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
        <HideLocalAccountScreen>true</HideLocalAccountScreen>
        <ProtectYourPC>3</ProtectYourPC>
        <SkipMachineOOBE>true</SkipMachineOOBE>
        <SkipUserOOBE>true</SkipUserOOBE>
      </OOBE>
      <UserAccounts>
        <AdministratorPassword><Value>TmosRunner2026!</Value><PlainText>true</PlainText></AdministratorPassword>
        <LocalAccounts>
          <LocalAccount wcm:action="add">
            <Name>runner</Name>
            <DisplayName>runner</DisplayName>
            <Group>Administrators</Group>
            <Password><Value>TmosRunner2026!</Value><PlainText>true</PlainText></Password>
          </LocalAccount>
        </LocalAccounts>
      </UserAccounts>
      <AutoLogon>
        <Enabled>true</Enabled>
        <Username>runner</Username>
        <Password><Value>TmosRunner2026!</Value><PlainText>true</PlainText></Password>
        <LogonCount>999</LogonCount>
      </AutoLogon>
      <FirstLogonCommands>
        <SynchronousCommand wcm:action="add">
          <Order>1</Order>
          <Description>TMOS VM setup</Description>
          <CommandLine>powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$ProgressPreference='SilentlyContinue'; for($i=0;$i -lt 120;$i++){try{Invoke-WebRequest -UseBasicParsing -Uri 'http://10.0.2.2:${HTTP_PORT}/setup.ps1' -OutFile 'C:\setup.ps1'; break}catch{Start-Sleep -Seconds 5}}; if (Test-Path 'C:\setup.ps1') { powershell.exe -NoProfile -ExecutionPolicy Bypass -File 'C:\setup.ps1' }"</CommandLine>
          <RequiresUserInput>false</RequiresUserInput>
        </SynchronousCommand>
      </FirstLogonCommands>
    </component>
  </settings>
</unattend>
XMLEOF

genisoimage -quiet -o "$VM_DIR/autounattend-bios.iso" -V OEMDRV -J -r "$VM_DIR/seed"

# --- create and boot the VM -------------------------------------------------
log "Creating $DISK_SIZE qcow2 disk"
qemu-img create -f qcow2 "$VM_DIR/win11.qcow2" "$DISK_SIZE" >/dev/null
rm -f "$VM_DIR/monitor.sock" "$VM_DIR/qemu.pid" "$VM_DIR/qemu.log"
log "Starting Windows 11 installation in QEMU"
qemu-system-x86_64 \
  -name qemu-windows-runner \
  -machine pc,accel=kvm \
  -cpu host -smp "$CPUS" -m "$MEMORY" \
  -drive file="$VM_DIR/win11.qcow2",format=qcow2,if=ide,index=0,media=disk,cache=writeback \
  -drive file="$VM_DIR/$WINDOWS_ISO_NAME",format=raw,if=ide,index=2,media=cdrom,readonly=on \
  -drive file="$VM_DIR/autounattend-bios.iso",format=raw,if=ide,index=3,media=cdrom,readonly=on \
  -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22" \
  -device e1000e,netdev=net0 \
  -vga std -display none \
  -vnc "127.0.0.1:${VNC_DISPLAY}" \
  -monitor "unix:$VM_DIR/monitor.sock,server,nowait" \
  -boot order=d,menu=off \
  -daemonize -pidfile "$VM_DIR/qemu.pid" -D "$VM_DIR/qemu.log"
QEMU_PID="$(cat "$VM_DIR/qemu.pid")"
log "QEMU started (pid $QEMU_PID); waiting for Windows setup and tools (10-30 minutes)"

SSH_OPTS=(-i "$VM_DIR/runner_key" -p "$SSH_PORT" -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 -o BatchMode=yes)

ready=0
for ((i = 1; i <= 480; i++)); do
  state="$(ssh "${SSH_OPTS[@]}" runner@127.0.0.1 \
    'cmd /c if exist C:\vm-ready.txt (echo READY) & if exist C:\vm-error.txt (echo ERROR)' \
    2>/dev/null || true)"
  if [[ "$state" == *READY* ]]; then
    ready=1
    break
  fi
  if [[ "$state" == *ERROR* ]]; then
    die "Windows setup failed inside the VM; see $VM_DIR/qemu.log and C:\\setup.log via SSH/VNC"
  fi
  if ((i % 12 == 0)); then
    log "Still waiting (${i}0s)... VNC: 127.0.0.1:$((5900 + VNC_DISPLAY))"
  fi
  sleep 10
done
((ready == 1)) || die "timed out waiting for Windows setup; inspect $VM_DIR/qemu.log and C:\\setup.log via SSH/VNC"

SERVICE_NAME="actions.runner.${REPO//\//-}.${RUNNER_NAME}"
log "Registering GitHub Actions runner $RUNNER_NAME for $REPO"
ssh "${SSH_OPTS[@]}" runner@127.0.0.1 \
  "cmd /c if exist C:\\actions-runner\\.runner (echo already-configured) else C:\\actions-runner\\config.cmd --unattended --url https://github.com/$REPO --token $RUNNER_TOKEN --name $RUNNER_NAME --labels $RUNNER_LABELS --work _work --runasservice"
ssh "${SSH_OPTS[@]}" runner@127.0.0.1 "cmd /c sc query $SERVICE_NAME" || true

log "Done."
printf '  VM directory : %s\n' "$VM_DIR"
printf '  SSH          : ssh -i %s -p %s runner@127.0.0.1\n' "$VM_DIR/runner_key" "$SSH_PORT"
printf '  VNC          : 127.0.0.1:%s\n' "$((5900 + VNC_DISPLAY))"
printf '  Windows user : runner / TmosRunner2026!\n'
printf '  Workflow     : runs-on: %s\n' "${RUNNER_LABELS%%,*}"
