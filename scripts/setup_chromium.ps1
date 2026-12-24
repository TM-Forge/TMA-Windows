# Pin and graft TMA-Windows onto a Chromium checkout (Windows only).
$ErrorActionPreference = 'Stop'
if (-not $env:DEPOT_TOOLS_WIN_TOOLCHAIN) { $env:DEPOT_TOOLS_WIN_TOOLCHAIN = '0' }
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot = Split-Path -Parent $scriptDir
. (Join-Path $scriptDir 'tma_conf.ps1')

$conf = Get-TmaConf (Join-Path $projectRoot 'tma.conf')
$appName = if ($conf.ContainsKey('app_name')) { $conf['app_name'] } else { 'tma' }
$appId = if ($conf.ContainsKey('app_id')) { $conf['app_id'] } else { $appName }
$version = if ($conf.ContainsKey('version')) { $conf['version'] } else { '1.0.0' }
$startup = if ($conf.ContainsKey('startup')) { $conf['startup'] } else { 'url:https://example.com' }
if (-not $startup.StartsWith('url:')) { throw "tma.conf startup must be url:<url>" }
$startupUrl = $startup.Substring(4)
$minWidth = if ($conf.ContainsKey('min_width')) { [int]$conf['min_width'] } else { 320 }
$minHeight = if ($conf.ContainsKey('min_height')) { [int]$conf['min_height'] } else { 200 }
$chromiumTag = (Get-Content -Raw (Join-Path $projectRoot 'CHROMIUM_VERSION')).Trim()

$chromiumSrc = if ($env:CHROMIUM_SRC) { $env:CHROMIUM_SRC } else { Join-Path $HOME 'chromium\src' }
$chromiumParent = Split-Path -Parent $chromiumSrc
$depotTools = if ($env:DEPOT_TOOLS) { $env:DEPOT_TOOLS } else { Join-Path $HOME 'depot_tools' }
$tmaOut = if ($env:TMA_OUT) { $env:TMA_OUT } else { Join-Path $chromiumSrc 'out\Default' }

if (-not (Test-Path $depotTools)) {
  git clone --depth 1 https://chromium.googlesource.com/chromium/tools/depot_tools.git $depotTools
  if ($LASTEXITCODE -ne 0) { throw 'depot_tools clone failed' }
}
$env:PATH = "$depotTools;$env:PATH"

if (-not (Test-Path (Join-Path $chromiumSrc '.gn'))) {
  New-Item -ItemType Directory -Force -Path $chromiumParent | Out-Null
  Push-Location $chromiumParent
  cmd /c "fetch.bat --no-history chromium"
  if ($LASTEXITCODE -ne 0) { throw 'fetch Chromium failed' }
  Pop-Location
}
if (-not (Test-Path (Join-Path $chromiumSrc '.gn'))) {
  throw "Chromium checkout missing at $chromiumSrc"
}

$at = (& git -C $chromiumSrc describe --tags --exact-match 2>$null)
if ($at -ne $chromiumTag) {
  & git -C $chromiumSrc fetch --no-tags --depth 1 origin "refs/tags/${chromiumTag}:refs/tags/${chromiumTag}"
  if ($LASTEXITCODE -ne 0) { throw "cannot fetch Chromium tag $chromiumTag" }
  & git -C $chromiumSrc checkout --force --detach "refs/tags/$chromiumTag"
  if ($LASTEXITCODE -ne 0) { throw "cannot checkout Chromium tag $chromiumTag" }
}

Push-Location $chromiumParent
cmd /c "gclient.bat sync --no-history --jobs=4"
if ($LASTEXITCODE -ne 0) { throw 'gclient sync failed' }
Pop-Location

# Chromium pins a specific Windows SDK version. On windows-latest the local
# Visual Studio/SDK may be a different installed version, so align the two
# Chromium toolchain scripts with the SDK actually present.
$sdkIncludeRoot = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\Include'
$installedSdk = Get-ChildItem -Directory -LiteralPath $sdkIncludeRoot -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -match '^10\.0\.[0-9]+\.0$' -and (Test-Path (Join-Path $_.FullName 'um\windows.h')) } |
  Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if ($installedSdk) {
  $sdkVersion = $installedSdk.Name
  foreach ($relative in @('build\vs_toolchain.py', 'build\toolchain\win\setup_toolchain.py')) {
    $toolchainFile = Join-Path $chromiumSrc $relative
    if (Test-Path $toolchainFile) {
      $toolchainText = Get-Content -Raw $toolchainFile
      $updatedText = [regex]::Replace($toolchainText, "SDK_VERSION = '[0-9.]+'", "SDK_VERSION = '$sdkVersion'")
      if ($updatedText -ne $toolchainText) {
        Set-Content -LiteralPath $toolchainFile -Value $updatedText -NoNewline
      }
    }
  }
  Write-Host "Using installed Windows SDK: $sdkVersion"
}

# Graft the Windows-only TMA source tree.
$tmaDest = Join-Path $chromiumSrc 'tma'
if (Test-Path $tmaDest) { Remove-Item -Recurse -Force $tmaDest }
Copy-Item -Recurse -Force (Join-Path $projectRoot 'tma') $tmaDest

# Hook //tma into the root BUILD.gn.
$rootBuild = Join-Path $chromiumSrc 'BUILD.gn'
$marker = '# --- TMA hook (added by scripts/setup_chromium.ps1) ---'
$rootText = Get-Content -Raw $rootBuild
if (-not $rootText.Contains($marker)) {
  $hook = @"

$marker
group("tma_hook") {
  testonly = true
  deps = [ "//tma:tma" ]
}
"@
  Add-Content -LiteralPath $rootBuild -Value $hook -NoNewline
}

# Grant //tma/* visibility to the CDM renderer component.
$cdmBuild = Join-Path $chromiumSrc 'components\cdm\renderer\BUILD.gn'
if (Test-Path $cdmBuild) {
  $cdmText = Get-Content -Raw $cdmBuild
  if (-not $cdmText.Contains('    "//tma/*",')) {
    $cdmText = $cdmText -replace '  visibility = \[\r?\n', "  visibility = [`n    `"//tma/*`",`n"
    Set-Content -LiteralPath $cdmBuild -Value $cdmText -NoNewline
  }
}

# Compile ShellFileSelectHelper on Windows for file inputs.
$shellBuild = Join-Path $chromiumSrc 'content\shell\BUILD.gn'
$shellText = Get-Content -Raw $shellBuild
if (-not $shellText.Contains('browser/shell_file_select_helper.cc')) {
  $anchor = '    "browser/shell_platform_delegate.h",'
  if (-not $shellText.Contains($anchor)) { throw 'ShellFileSelectHelper anchor missing' }
  $insert = "    `"browser/shell_file_select_helper.cc`",`n    `"browser/shell_file_select_helper.h`",`n"
  $shellText = $shellText.Replace($anchor, $insert + $anchor)
  Set-Content -LiteralPath $shellBuild -Value $shellText -NoNewline
}

$gnArgs = @"
use_remoteexec = false
use_siso = false
is_debug = false
symbol_level = 0
blink_symbol_level = 0
# Avoid ThinLTO/official build overhead so the Windows build fits CI limits.
is_official_build = false
use_thin_lto = false
optimize_for_size = false
chrome_pgo_phase = 0
target_os = "win"
target_cpu = "x64"
enable_library_cdms = false
enable_widevine = false
proprietary_codecs = true
ffmpeg_branding = "Chrome"
media_use_ffmpeg = true
enable_remoting = false
enable_reporting = false
tma_app_name = "$appName"
tma_app_id = "$appId"
tma_version = "$version"
tma_startup_url = "$startupUrl"
tma_min_width = $minWidth
tma_min_height = $minHeight
tma_chromium_version = "$chromiumTag"
"@
New-Item -ItemType Directory -Force -Path $tmaOut | Out-Null
Push-Location $chromiumSrc
& (Join-Path $depotTools 'gn.bat') gen $tmaOut "--args=$gnArgs"
if ($LASTEXITCODE -ne 0) { throw 'gn gen failed' }
Pop-Location
Write-Host "TMA-Windows Chromium setup complete: $tmaOut"
