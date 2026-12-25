# Keep TMA-Windows packed resources uncompressed in content_shell.pak.
# Larger output is intentional: startup and UI avoid gzip/brotli decode.
param(
  [Parameter(Mandatory = $true)][string]$ChromiumSrc
)
$ErrorActionPreference = 'Stop'
$file = Join-Path $ChromiumSrc 'tools\grit\grit\node\base.py'
if (-not (Test-Path -LiteralPath $file)) {
  throw "missing grit source: $file"
}
$text = Get-Content -Raw -LiteralPath $file
$marker = 'TMA: keep all packed resources uncompressed.'
if (-not $text.Contains("# $marker")) {
  $anchor = "  def CompressDataIfNeeded(self, data):`n"
  $newline = "`n"
  if (-not $text.Contains($anchor)) {
    $anchor = "  def CompressDataIfNeeded(self, data):`r`n"
    $newline = "`r`n"
  }
  if (-not $text.Contains($anchor)) {
    throw 'grit CompressDataIfNeeded anchor missing'
  }
  $replacement = $anchor + "    # $marker$newline    return data$newline"
  $text = $text.Replace($anchor, $replacement)
  Set-Content -LiteralPath $file -Value $text -NoNewline
}
if (-not (Get-Content -Raw -LiteralPath $file).Contains("# $marker")) {
  throw 'TMA uncompressed resource patch failed'
}
Write-Host 'TMA-Windows resource packs are uncompressed (faster UI startup).'
