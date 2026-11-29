# Copies the add-on into the game. Nothing else in the game folder is touched.
#
#   powershell -ExecutionPolicy Bypass -File deploy.ps1 [-GameRoot "E:\Games\World of Warcraft\_forever_"]
#
# Only what tools\files.ps1 counts as the add-on is copied: the files the .toc loads and the
# Media folder. The tests, the artwork and the scripts stay out of the game. Safe while WoW runs:
# it writes nothing in WTF, and the game reads the new files at the next /reload or login.
# A picture newly added to a running game may need the game restarted to be found.
param(
  [string]$GameRoot = "E:\Games\World of Warcraft\_forever_"
)

$ErrorActionPreference = "Stop"
$source = $PSScriptRoot
$target = Join-Path $GameRoot "Interface\AddOns\KorwinEconomy"
. (Join-Path $source "tools\files.ps1")

$files = @(Get-AddOnFiles $source)
foreach ($file in $files) {
  $from = Join-Path $source $file
  if (-not (Test-Path $from -PathType Leaf)) {
    throw "the add-on lacks $file"
  }
  $to = Join-Path $target $file
  New-Item -ItemType Directory -Force -Path (Split-Path $to) | Out-Null
  Copy-Item $from $to -Force
}

Write-Output "Deployed KorwinEconomy $(Get-TocValue $source "Version") to $target"
Get-ChildItem $target -Recurse -File | ForEach-Object {
  "{0,-22} {1,8}" -f $_.FullName.Substring($target.Length + 1), $_.Length
}
if (Get-Process Wow -ErrorAction SilentlyContinue) {
  Write-Output "WoW is running: it loads the new files at the next /reload or login."
}
