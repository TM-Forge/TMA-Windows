# Verify the tools available on Windows / GitHub windows-latest.
$ErrorActionPreference = 'Stop'
foreach ($tool in @('git', 'python')) {
  if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
    throw "required tool missing: $tool"
  }
}
Write-Host 'TMA-Windows build prerequisites are ready.'
