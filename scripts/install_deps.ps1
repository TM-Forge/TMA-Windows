# Verify the tools available on Windows / GitHub windows-latest.
$ErrorActionPreference = 'Stop'
foreach ($tool in @('git', 'python')) {
  if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
    throw "required tool missing: $tool"
  }
}
$dbgHelp = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\Debuggers\x64\dbghelp.dll'
if (-not (Test-Path $dbgHelp)) {
  throw "Windows SDK Debugging Tools missing (expected $dbgHelp); install OptionId.WindowsDesktopDebuggers"
}
Write-Host 'TMA-Windows build prerequisites are ready.'
