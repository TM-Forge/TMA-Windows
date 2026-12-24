# Stage TMA-Windows runtime files and create the GitHub release ZIP.
$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot = Split-Path -Parent $scriptDir
. (Join-Path $scriptDir 'tma_conf.ps1')
$conf = Get-TmaConf (Join-Path $projectRoot 'tma.conf')
$appName = if ($conf.ContainsKey('app_name')) { $conf['app_name'] } else { 'tma' }
$version = (Get-Content -Raw (Join-Path $projectRoot 'APP_VERSION')).Trim()
$chromiumSrc = if ($env:CHROMIUM_SRC) { $env:CHROMIUM_SRC } else { Join-Path $HOME 'chromium\src' }
$tmaOut = if ($env:TMA_OUT) { $env:TMA_OUT } else { Join-Path $chromiumSrc 'out\Default' }
$distRoot = if ($env:TMOS_APP_OUTPUT_ROOT) { Join-Path $env:TMOS_APP_OUTPUT_ROOT 'TMA-Windows' } else { Join-Path $projectRoot 'dist' }
$stage = Join-Path $distRoot "tma-windows-$version"
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force -Path $stage | Out-Null

$exe = Join-Path $tmaOut "$appName.exe"
if (-not (Test-Path $exe)) { throw "TMA executable missing: $exe" }
Copy-Item -Force $exe (Join-Path $stage "$appName.exe")

foreach ($name in @('content_shell.pak', 'icudtl.dat', 'snapshot_blob.bin', 'v8_context_snapshot.bin',
                    'd3dcompiler_47.dll', 'libEGL.dll', 'libGLESv2.dll', 'vk_swiftshader.dll',
                    'vk_swiftshader_icd.json', 'vulkan-1.dll', 'manifest.json', 'libwidevinecdm.dll')) {
  $source = Join-Path $tmaOut $name
  if (Test-Path $source) { Copy-Item -Force $source (Join-Path $stage $name) }
}
foreach ($dir in @('locales', 'WidevineCdm')) {
  $source = Join-Path $tmaOut $dir
  if (Test-Path $source) { Copy-Item -Recurse -Force $source (Join-Path $stage $dir) }
}
Copy-Item -Force (Join-Path $projectRoot 'tma.conf') (Join-Path $stage 'tma.conf')
Copy-Item -Force (Join-Path $projectRoot 'APP_VERSION') (Join-Path $stage 'APP_VERSION')
Copy-Item -Force (Join-Path $projectRoot 'LICENSE') (Join-Path $stage 'LICENSE')
Copy-Item -Force (Join-Path $projectRoot 'install.bat') (Join-Path $stage 'install.bat')
New-Item -ItemType Directory -Force -Path $distRoot | Out-Null
$zip = Join-Path $distRoot "tma-windows-$version.zip"
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path $stage -DestinationPath $zip -Force
$hash = (Get-FileHash -Algorithm SHA256 $zip).Hash.ToLower()
Set-Content -LiteralPath "$zip.sha256" -Value "$hash  tma-windows-$version.zip"
Write-Host "Packed: $zip"
