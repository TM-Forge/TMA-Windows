# Build the TMA-Windows target with depot_tools autoninja.
# Default: use all logical processors in the VM.
param([int]$Jobs = 0)
$ErrorActionPreference = 'Stop'
if ($Jobs -le 0) { $Jobs = [Environment]::ProcessorCount }
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$chromiumSrc = if ($env:CHROMIUM_SRC) { $env:CHROMIUM_SRC } else { Join-Path $HOME 'chromium\src' }
$depotTools = if ($env:DEPOT_TOOLS) { $env:DEPOT_TOOLS } else { Join-Path $HOME 'depot_tools' }
$tmaOut = if ($env:TMA_OUT) { $env:TMA_OUT } else { Join-Path $chromiumSrc 'out\Default' }
$env:PATH = "$depotTools;$env:PATH"
Write-Host "Building tma with $Jobs parallel jobs"
cmd /c "autoninja.bat -C `"$tmaOut`" -j $Jobs tma"
if ($LASTEXITCODE -ne 0) { throw 'TMA-Windows build failed' }
