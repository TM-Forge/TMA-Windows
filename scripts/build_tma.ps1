# Build the TMA-Windows target with depot_tools autoninja.
param([int]$Jobs = 4)
$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$chromiumSrc = if ($env:CHROMIUM_SRC) { $env:CHROMIUM_SRC } else { Join-Path $HOME 'chromium\src' }
$depotTools = if ($env:DEPOT_TOOLS) { $env:DEPOT_TOOLS } else { Join-Path $HOME 'depot_tools' }
$tmaOut = if ($env:TMA_OUT) { $env:TMA_OUT } else { Join-Path $chromiumSrc 'out\Default' }
$env:PATH = "$depotTools;$env:PATH"
cmd /c "autoninja.bat -C `"$tmaOut`" -j $Jobs tma"
if ($LASTEXITCODE -ne 0) { throw 'TMA-Windows build failed' }
