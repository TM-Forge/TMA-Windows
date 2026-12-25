# Build the TMA-Windows target with depot_tools autoninja.
# Default: use all logical processors in the VM.
param([int]$Jobs = 0)
$ErrorActionPreference = 'Stop'
if (-not $env:DEPOT_TOOLS_WIN_TOOLCHAIN) { $env:DEPOT_TOOLS_WIN_TOOLCHAIN = '0' }
if (-not $env:vs2022_install) {
  $vswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
  if (Test-Path $vswhere) {
    $vsPath = & $vswhere -products * -version '[17.0,18.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null | Select-Object -First 1
    if ($vsPath) { $env:vs2022_install = $vsPath.Trim() }
  }
}
if ($Jobs -le 0) { $Jobs = [Environment]::ProcessorCount }
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$chromiumSrc = if ($env:CHROMIUM_SRC) { $env:CHROMIUM_SRC } else { Join-Path $HOME 'chromium\src' }
$depotTools = if ($env:DEPOT_TOOLS) { $env:DEPOT_TOOLS } else { Join-Path $HOME 'depot_tools' }
$tmaOut = if ($env:TMA_OUT) { $env:TMA_OUT } else { Join-Path $chromiumSrc 'out\Default' }
$env:PATH = "$depotTools;$env:PATH"
Write-Host "Building tma with $Jobs parallel jobs"
cmd /c "autoninja.bat -C `"$tmaOut`" -j $Jobs tma"
if ($LASTEXITCODE -ne 0) { throw 'TMA-Windows build failed' }
