# Run a staged TMA-Windows build: .\scripts\run_tma.ps1 --app-id ID --size WxH --open-url URL
param([Parameter(ValueFromRemainingArguments = $true)] [string[]]$Args)
$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot = Split-Path -Parent $scriptDir
$version = (Get-Content -Raw (Join-Path $projectRoot 'APP_VERSION')).Trim()
$exe = if ($env:TMFORGE_APP_OUTPUT_ROOT) {
  Join-Path $env:TMFORGE_APP_OUTPUT_ROOT "TMA-Windows\tma-windows-$version\tma.exe"
} else {
  Join-Path $projectRoot "dist\tma-windows-$version\tma.exe"
}
if (-not (Test-Path $exe)) { throw "TMA-Windows executable not found: $exe" }
& $exe @Args
