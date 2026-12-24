# Read tma.conf key = value pairs.
function Get-TmaConf {
  param([string]$Path)
  $values = @{}
  foreach ($line in Get-Content -LiteralPath $Path) {
    if ($line -match '^\s*#') { continue }
    if ($line -match '^\s*([a-z_]+)\s*=\s*(.*?)\s*$') {
      $values[$Matches[1]] = $Matches[2]
    }
  }
  return $values
}
