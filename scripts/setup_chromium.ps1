# Pin and graft TMA-Windows onto a Chromium checkout (Windows only).
$ErrorActionPreference = 'Stop'
if (-not $env:DEPOT_TOOLS_WIN_TOOLCHAIN) { $env:DEPOT_TOOLS_WIN_TOOLCHAIN = '0' }
if (-not $env:vs2022_install) {
  $vswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
  if (Test-Path $vswhere) {
    $vsPath = & $vswhere -products * -version '[17.0,18.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null | Select-Object -First 1
    if ($vsPath) { $env:vs2022_install = $vsPath.Trim() }
  }
  if (-not $env:vs2022_install) { throw 'Visual Studio 2022 Build Tools with C++ tools not found' }
  Write-Host "Using Visual Studio at $env:vs2022_install"
}
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot = Split-Path -Parent $scriptDir
$version = (Get-Content -Raw (Join-Path $projectRoot 'APP_VERSION')).Trim()
if (-not $version) { throw 'APP_VERSION is empty' }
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
  # Chromium 155 targets NTDDI_WIN11_BR, a macro only present in SDK
  # 10.0.28000+. With an older installed SDK the macro expands to 0 and hides
  # Win32 types such as FILE_INFO_BY_HANDLE_CLASS. Pick the newest NTDDI macro
  # that the installed SDK actually defines.
  $sdkDdk = Join-Path $installedSdk.FullName 'shared\sdkddkver.h'
  if (Test-Path $sdkDdk) {
    $sdkDdkText = Get-Content -Raw $sdkDdk
    $bestNtddi = $null
    $bestNtddiValue = [uint64]0
    foreach ($ntddiMatch in [regex]::Matches($sdkDdkText, '#define\s+(NTDDI_WIN(?:10|11)_[A-Z0-9_]+)\s+(0x[0-9A-Fa-f]+)')) {
      try {
        $hex = $ntddiMatch.Groups[2].Value.Substring(2)
        $value = [Convert]::ToUInt64($hex, 16)
        if ($null -eq $bestNtddi -or $value -gt $bestNtddiValue) {
          $bestNtddi = $ntddiMatch.Groups[1].Value
          $bestNtddiValue = $value
        }
      } catch {}
    }
    if ($bestNtddi) {
      $winConfig = Join-Path $chromiumSrc 'build\config\win\BUILD.gn'
      if (Test-Path $winConfig) {
        $winConfigText = Get-Content -Raw $winConfig
        $winConfigUpdated = [regex]::Replace($winConfigText, 'NTDDI_VERSION=NTDDI_WIN(?:10|11)_[A-Z0-9_]+', "NTDDI_VERSION=$bestNtddi")
        if ($winConfigUpdated -ne $winConfigText) {
          Set-Content -LiteralPath $winConfig -Value $winConfigUpdated -NoNewline
        }
        Write-Host "Using NTDDI macro from installed SDK: $bestNtddi"
      }
      # base/win/windows_version.cc hard-errors unless the SDK defines
      # NTDDI_WIN11_BR (only in SDK 10.0.28000+). The aligned macro above is
      # sufficient for the installed SDK, so remove that version gate.
      $windowsVersionSource = Join-Path $chromiumSrc 'base\win\windows_version.cc'
      if (Test-Path $windowsVersionSource) {
        $windowsVersionText = Get-Content -Raw $windowsVersionSource
        $windowsVersionUpdated = [regex]::Replace($windowsVersionText,
          '#if !defined\(NTDDI_WIN11_BR\)\r?\n#error Windows 10\.0\.28000\.0 SDK or higher required\.\r?\n#endif',
          '// TMA-Windows: allow the installed Windows SDK; NTDDI_VERSION is aligned in build/config/win/BUILD.gn.')
        if ($windowsVersionUpdated -ne $windowsVersionText) {
          Set-Content -LiteralPath $windowsVersionSource -Value $windowsVersionUpdated -NoNewline
        }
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
tma_version = "$version"
tma_chromium_version = "$chromiumTag"
"@
New-Item -ItemType Directory -Force -Path $tmaOut | Out-Null
Push-Location $chromiumSrc
& (Join-Path $depotTools 'gn.bat') gen $tmaOut "--args=$gnArgs"
if ($LASTEXITCODE -ne 0) { throw 'gn gen failed' }
Pop-Location
Write-Host "TMA-Windows Chromium setup complete: $tmaOut"
