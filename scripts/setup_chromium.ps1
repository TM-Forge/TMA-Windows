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
$syncJobs = [Environment]::ProcessorCount
cmd /c "gclient.bat sync --no-history --jobs=$syncJobs"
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

# Compile ShellFileSelectHelper on Windows for file inputs. Remove any stale
# insertion from platform-specific source lists and put it in the common list.
$shellBuild = Join-Path $chromiumSrc 'content\shell\BUILD.gn'
$shellText = Get-Content -Raw $shellBuild
$shellText = [regex]::Replace($shellText, '(?m)^\s*"browser/shell_file_select_helper\.(?:cc|h)",\r?\n', '')
$anchor = '    "browser/shell_platform_delegate.h",'
if (-not $shellText.Contains($anchor)) { throw 'ShellFileSelectHelper anchor missing' }
$insert = "    `"browser/shell_file_select_helper.cc`",`n    `"browser/shell_file_select_helper.h`",`n"
$shellText = $shellText.Replace($anchor, $insert + $anchor)
Set-Content -LiteralPath $shellBuild -Value $shellText -NoNewline

# session_event.cc is always compiled but references SessionError's out-of-line
# constructor/destructor. Compile session_error.cc unconditionally too, so
# enable_device_bound_sessions = false does not leave an undefined symbol in
# Windows links (session_error.cc otherwise sits behind that feature guard).
$netBuild = Join-Path $chromiumSrc 'net\BUILD.gn'
$netText = Get-Content -Raw $netBuild
if ($netText.Contains('      "device_bound_sessions/session_error.cc",')) {
  $netText = $netText.Replace('      "device_bound_sessions/session_error.cc",', '')
  $netText = $netText.Replace('      "device_bound_sessions/session_error.h",', '')
  $eventAnchor = '    "device_bound_sessions/session_event.cc",'
  if (-not $netText.Contains($eventAnchor)) { throw 'net session_event anchor missing' }
  $eventInsert = "    `"device_bound_sessions/session_error.cc`",`n    `"device_bound_sessions/session_error.h`",`n"
  $netText = $netText.Replace($eventAnchor, $eventInsert + $eventAnchor)
  $netText = $netText.Replace("`r`n", "`n")
  Set-Content -LiteralPath $netBuild -Value $netText -NoNewline
}

# Keep the Windows feature pruning aligned with App/TMA/scripts/setup_chromium.sh.
# Linux-only platform args (Ozone Wayland, GTK/GLib, PipeWire, ALSA, Qt, CUPS,
# Linux installer) are intentionally omitted. enable_library_cdms stays at the
# Windows default: media/cdm/BUILD.gn on Windows unconditionally depends on
# :cdm_paths, which is only generated when enable_library_cdms is true.
$gnArgs = @"
use_remoteexec = false
use_siso = false
is_debug = false
symbol_level = 0
blink_symbol_level = 0
# Official release optimization: PGO + ThinLTO + profile-guided code layout.
is_official_build = true
use_thin_lto = true
optimize_for_size = false
chrome_pgo_phase = 2
enable_call_graph_profile_sort = true
target_os = "win"
target_cpu = "x64"
is_cfi = false
use_cfi_icall = false
dcheck_always_on = false
v8_dcheck_always_on = false
enable_expensive_dchecks = false
partition_alloc_dcheck_always_on = false
use_alloc_token = false
v8_force_optimize_speed = true
v8_use_external_startup_data = true
include_both_v8_snapshots = false
allow_avx512 = false
enable_remoting = false
enable_chromoting_crashpad = false
enable_reporting = false
enable_media_remoting = false
enable_media_remoting_rpc = false
enable_vr = false
enable_openxr = false
enable_hosted_apps = false
enable_session_service = false
enable_paint_preview = false
enable_screen_ai_browsertests = false
enable_browser_speech_service = false
enable_message_center = false
enable_chrome_notifications = false
enable_widevine = false
enable_av1_decoder = false
enable_dav1d_decoder = false
enable_libaom = false
enable_jxl_decoder = false
enable_gwp_asan = false
enable_pseudolocales = false
enable_nocompile_tests = false
enable_perfetto_unittests = false
media_use_libvpx = false
enable_disk_cache_sql_backend = false
disable_brotli_filter = false
enable_hls_demuxer = false
enable_mse_mpeg2ts_stream_parser = false
enable_media_drm_storage = false
enable_cdm_storage_id = false
enable_offline_pages = false
enable_hangout_services_extension = false
enable_rlz = false
enable_cardboard = false
enable_cast_receiver = false
proprietary_codecs = true
ffmpeg_branding = "Chrome"
media_use_ffmpeg = true
# Match TMA-Linux: keep FFmpeg for audio/demux, drop software video decoders.
enable_ffmpeg_video_decoders = false
angle_enable_wgpu = false
angle_enable_vulkan_validation_layers = false
angle_enable_perfetto = false
angle_debug_layers_enabled = false
angle_assert_always_on = false
swiftshader_enable_astc = false
use_on_device_model_service = false
enable_constraints = false
webnn_use_litert = false
build_tflite_with_xnnpack = false
build_litert_with_xnnpack = false
enable_compute_pressure = false
devtools_bundle = false
optimize_webui = true
enable_webui_generate_code_cache = true
rtc_enable_sctp = false
rtc_include_dav1d_in_internal_decoder_factory = false
chrome_wide_echo_cancellation_supported = false
media_use_iamf_tools = false
enable_vrp_flags = false
tint_build_msl_writer = false
# Windows D3D Dawn requires the HLSL writer (do not disable like Linux).
tint_build_hlsl_writer = true
v8_enable_temporal_support = false
v8_use_perfetto = false
use_v8_context_snapshot = true
enable_trace_logging = false
optional_trace_events_enabled = false
enable_perfetto_zlib = false
enable_perfetto_re2 = false
enable_perfetto_system_consumer = false
enable_perfetto_grpc = false
enable_perfetto_x64_cpu_opt = false
enterprise_proxy = false
enable_device_bound_sessions = false
include_transport_security_state_preload_list = false
enable_oop_printing = false
use_clang_modules = false
disable_fieldtrial_testing_config = false
tma_version = "$version"
tma_chromium_version = "$chromiumTag"
"@
& (Join-Path $scriptDir 'uncompressed_resources.ps1') -ChromiumSrc $chromiumSrc
$env:PATH = "$depotTools;$env:PATH"
Write-Host 'Ensuring Chromium PGO profile and V8 builtins profile'
$pgoTxt = Join-Path $chromiumSrc 'chrome\build\win64.pgo.txt'
$pgoName = (Get-Content -Raw -LiteralPath $pgoTxt).Trim()
$pgoProfile = Join-Path $chromiumSrc "chrome\build\pgo_profiles\$pgoName"
if (-not (Test-Path -LiteralPath $pgoProfile) -or (Get-Item -LiteralPath $pgoProfile).Length -le 0) {
  & python (Join-Path $chromiumSrc 'tools\update_pgo_profiles.py') --target=win64 update --gs-url-base=chromium-optimization-profiles/pgo_profiles
  if ($LASTEXITCODE -ne 0) { throw 'PGO profile download failed' }
}
& python (Join-Path $chromiumSrc 'v8\tools\builtins-pgo\download_profiles.py') download --depot-tools $depotTools --check-v8-revision --quiet
if ($LASTEXITCODE -ne 0) { throw 'V8 builtins PGO profile download failed' }
New-Item -ItemType Directory -Force -Path $tmaOut | Out-Null
$argsPath = Join-Path $tmaOut 'args.gn'
$desiredArgs = $gnArgs.Trim()
if (Test-Path $argsPath) {
  $currentArgs = (Get-Content -Raw $argsPath).Trim()
  if ($currentArgs -ne $desiredArgs) {
    Write-Host 'GN args changed; regenerating while keeping reusable build outputs'
  }
}
Set-Content -LiteralPath $argsPath -Value $gnArgs -Encoding ascii
Push-Location $chromiumSrc
& (Join-Path $depotTools 'gn.bat') gen $tmaOut
if ($LASTEXITCODE -ne 0) { throw 'gn gen failed' }
Pop-Location
Write-Host "TMA-Windows Chromium setup complete: $tmaOut"
