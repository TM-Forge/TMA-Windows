# Build TMA-Windows on this Windows machine and publish the result as a
# TM-Forge GitHub release. The GitHub token is requested at runtime with hidden
# input and is never stored in the repository.
$ErrorActionPreference = 'Stop'

$githubOrg = 'TM-Forge'
$githubRepo = 'TMA-Windows'
$appName = 'TMA-Windows'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot = $scriptDir
$scriptsDir = Join-Path $projectRoot 'scripts'
Set-Location $projectRoot

$version = (Get-Content -Raw (Join-Path $projectRoot 'APP_VERSION')).Trim()
if (-not $version) { throw 'APP_VERSION is empty' }

if (-not $env:TMFORGE_SOURCE_ROOT) { $env:TMFORGE_SOURCE_ROOT = $projectRoot }
if (-not $env:TMFORGE_APP_OUTPUT_ROOT) {
  $env:TMFORGE_APP_OUTPUT_ROOT = Join-Path $projectRoot '.tmforge-local\output\apps'
}
New-Item -ItemType Directory -Force -Path $env:TMFORGE_APP_OUTPUT_ROOT | Out-Null

$jobs = 0
if ($env:JOBS) {
  if (-not [int]::TryParse($env:JOBS, [ref]$jobs) -or $jobs -le 0) {
    throw 'JOBS must be a positive integer'
  }
}
if ($jobs -le 0) { $jobs = [Environment]::ProcessorCount }

Write-Host "Building $appName with $jobs job(s)"
& (Join-Path $scriptsDir 'install_deps.ps1')
$chromiumSrc = if ($env:CHROMIUM_SRC) { $env:CHROMIUM_SRC } else { Join-Path $HOME 'chromium\src' }
$tmaOut = if ($env:TMA_OUT) { $env:TMA_OUT } else { Join-Path $chromiumSrc 'out\Default' }
if ((Test-Path (Join-Path $chromiumSrc '.gn')) -and
    (Test-Path (Join-Path $tmaOut 'args.gn')) -and
    (Test-Path (Join-Path $tmaOut 'build.ninja'))) {
  Write-Host 'Reusing existing Chromium checkout and build directory; skipping setup/sync'
} else {
  & (Join-Path $scriptsDir 'setup_chromium.ps1')
}
& (Join-Path $scriptsDir 'build_tma.ps1') -Jobs $jobs
& (Join-Path $scriptsDir 'package_tma.ps1')

$distRoot = Join-Path $env:TMFORGE_APP_OUTPUT_ROOT 'TMA-Windows'
$zip = Join-Path $distRoot "tma-windows-$version.zip"
$sha = "${zip}.sha256"
if (-not (Test-Path $zip)) { throw "release asset missing: $zip" }
if (-not (Test-Path $sha)) { throw "release checksum missing: $sha" }

$token = if ($env:GITHUB_TOKEN) { $env:GITHUB_TOKEN } else { '' }
while (-not $token) {
  $secure = Read-Host "GitHub token (hidden input) for $githubOrg/$githubRepo release" -AsSecureString
  if ($null -eq $secure) { continue }
  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try {
    $token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
  } finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
  }
  if (-not $token) { Write-Host 'A GitHub token is required.' }
}

$api = "https://api.github.com/repos/$githubOrg/$githubRepo"
$uploadApi = "https://uploads.github.com/repos/$githubOrg/$githubRepo"
$tag = "v$version"
$headers = @{
  Authorization = "Bearer $token"
  Accept = 'application/vnd.github+json'
  'User-Agent' = 'TMFORGE-local-release'
  'X-GitHub-Api-Version' = '2022-11-28'
}

$release = $null
try {
  $release = Invoke-RestMethod -Method Get -Uri "$api/releases/tags/$tag" -Headers $headers
} catch {
  $status = $null
  if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
    $status = [int]$_.Exception.Response.StatusCode
  }
  if ($status -ne 404) { throw }
}

if (-not $release) {
  $payload = @{
    tag_name = $tag
    name = "$appName $version"
    generate_release_notes = $true
  } | ConvertTo-Json
  $release = Invoke-RestMethod -Method Post -Uri "$api/releases" -Headers $headers `
    -ContentType 'application/json' -Body $payload
}
$releaseId = $release.id
if (-not $releaseId) { throw 'release id is missing' }

Write-Host "Uploading release assets to $githubOrg/$githubRepo@$tag"
foreach ($file in @($zip, $sha)) {
  $name = Split-Path -Leaf $file
  if (-not (Test-Path $file) -or (Get-Item $file).Length -le 0) {
    throw "release file missing or empty: $file"
  }
  $encoded = [uri]::EscapeDataString($name)
  $uploaded = $false
  for ($attempt = 1; $attempt -le 4 -and -not $uploaded; $attempt++) {
    $assets = @(Invoke-RestMethod -Method Get -Uri "$api/releases/$releaseId/assets" -Headers $headers)
    foreach ($existing in @($assets | Where-Object { $_.name -eq $name })) {
      Invoke-RestMethod -Method Delete -Uri "$api/releases/assets/$($existing.id)" -Headers $headers | Out-Null
    }
    if ($attempt -gt 1) { Start-Sleep -Seconds (2 * $attempt) }
    try {
      Invoke-WebRequest -Method Post -Uri "$uploadApi/releases/$releaseId/assets?name=$encoded" `
        -Headers $headers -ContentType 'application/octet-stream' -InFile $file -UseBasicParsing | Out-Null
      $uploaded = $true
    } catch {
      $message = $_.ErrorDetails.Message
      if ($message -notmatch 'already_exists' -or $attempt -eq 4) { throw }
      Write-Host "Asset $name still present after delete; retrying ($attempt/4)"
      Start-Sleep -Seconds (2 * $attempt)
    }
  }
}

Write-Host "Release published: https://github.com/$githubOrg/$githubRepo/releases/tag/$tag"
