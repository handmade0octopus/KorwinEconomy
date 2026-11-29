# What the add-on is made of, in one place. deploy.ps1 copies it into the game and release.ps1
# zips it. Dot-source it first:   . (Join-Path $PSScriptRoot "tools\files.ps1")

# The lines of the .toc that name a file to load: neither the ## metadata nor blank lines.
function Get-TocFiles {
  param([string]$Source)
  Get-Content (Join-Path $Source "KorwinEconomy.toc") | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*#' }
}

# The files the client reads by path instead of loading them: Media\Logo.tga, which ## IconTexture
# in the .toc and Panel.lua name. They are not in the .toc's list, so they are found on disk.
function Get-MediaFiles {
  param([string]$Source)
  $media = Join-Path $Source "Media"
  if (Test-Path $media -PathType Container) {
    Get-ChildItem $media -Recurse -File | ForEach-Object { $_.FullName.Substring($Source.Length + 1) }
  }
}

# A value from the ## lines of the .toc:   Get-TocValue $source "Version"
function Get-TocValue {
  param([string]$Source, [string]$Key)
  $pattern = "^##\s*" + [regex]::Escape($Key) + ":\s*(.+?)\s*$"
  foreach ($line in Get-Content (Join-Path $Source "KorwinEconomy.toc")) {
    if ($line -match $pattern) {
      return $Matches[1]
    }
  }
}

# Every file of the add-on by its path from the repository's root, the .toc first.
function Get-AddOnFiles {
  param([string]$Source)
  @("KorwinEconomy.toc") + @(Get-TocFiles $Source) + @(Get-MediaFiles $Source)
}
