# Builds the add-on as a zip, to look inside before a release and to upload by hand. CurseForge's
# packager builds the same thing from a Git tag, by .pkgmeta; this checks that the two agree.
#
#   powershell -ExecutionPolicy Bypass -File release.ps1 [-Output dist]
#
#   dist\KorwinEconomy-v<version>.zip holds one folder, KorwinEconomy: the .toc, the files it
#   loads, Media, the licence and the changelog. A player unpacks it into Interface\AddOns.
param(
  [string]$Output = "dist"
)

$ErrorActionPreference = "Stop"
$source = $PSScriptRoot
. (Join-Path $source "tools\files.ps1")
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$version = Get-TocValue $source "Version"
if (-not $version) {
  throw "KorwinEconomy.toc names no ## Version"
}

# what a player receives, by its path inside the KorwinEconomy folder
$shipped = @(Get-AddOnFiles $source) + @("LICENSE", "CHANGELOG.md")
foreach ($file in $shipped) {
  if (-not (Test-Path (Join-Path $source $file) -PathType Leaf)) {
    throw "the repository lacks $file"
  }
}
# the same paths the way git and the zip write them
$shippedNames = @($shipped | ForEach-Object { $_.Replace("\", "/") })

# what the packager leaves out: the list under "ignore:" in .pkgmeta
$ignored = @()
$listing = $false
foreach ($line in Get-Content (Join-Path $source ".pkgmeta")) {
  if ($line -match '^([A-Za-z][\w-]*):') {
    $listing = $Matches[1] -eq "ignore"
  } elseif ($listing -and $line -match '^\s+-\s*(.+?)\s*$') {
    $ignored += ($Matches[1] -replace '\s+#.*$', '').Trim("'", '"')
  }
}

function Test-Packaged($path) {
  if ($shippedNames -contains $path) {
    return $true
  }
  foreach ($entry in $ignored) {
    if ($path -eq $entry -or $path.StartsWith($entry + "/", [StringComparison]::OrdinalIgnoreCase)) {
      return $true
    }
  }
  return $false
}

# The packager takes the whole repository but what .pkgmeta ignores, so anything else that is
# tracked here would reach players. Untracked files are no concern: they are in no tag.
if (Test-Path (Join-Path $source ".git")) {
  $tracked = @(git -C $source ls-files | ForEach-Object { $_.Replace("\", "/") })
  if ($LASTEXITCODE -ne 0) {
    throw "git ls-files failed"
  }
} else {
  $tracked = @(Get-ChildItem $source -Recurse -File |
    ForEach-Object { $_.FullName.Substring($source.Length + 1).Replace("\", "/") } |
    Where-Object { $_ -notmatch '^(\.git|dist)/' })
}
$strays = @($tracked | Where-Object { -not (Test-Packaged $_) })
if ($strays.Count -gt 0) {
  throw ("Neither in the package nor in .pkgmeta's ignore list, so CurseForge's packager would ship them:`n  " +
    ($strays -join "`n  "))
}

$outputDir = Join-Path $source $Output
New-Item -ItemType Directory -Force -Path $outputDir | Out-Null
$zip = Join-Path $outputDir "KorwinEconomy-v$version.zip"
$partial = "$zip.part"
try {
  # Entry by entry, with "/" between folders: .NET's own folder zipper writes "\" on some
  # systems, which is no legal path in a zip and unpacks badly elsewhere.
  $stream = [IO.File]::Open($partial, [IO.FileMode]::Create)
  try {
    $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create, $true)
    try {
      foreach ($name in $shippedNames) {
        $entry = $archive.CreateEntry("KorwinEconomy/$name", [IO.Compression.CompressionLevel]::Optimal)
        $into = $entry.Open()
        try {
          $bytes = [IO.File]::ReadAllBytes((Join-Path $source $name))
          $into.Write($bytes, 0, $bytes.Length)
        } finally {
          $into.Dispose()
        }
      }
    } finally {
      $archive.Dispose()
    }
  } finally {
    $stream.Dispose()
  }

  # read back: one folder, forward slashes, as many files as were put in
  $archive = [IO.Compression.ZipFile]::OpenRead($partial)
  try {
    $entries = @($archive.Entries | ForEach-Object { $_.FullName })
  } finally {
    $archive.Dispose()
  }
  $wrong = @($entries | Where-Object { $_ -notmatch '^KorwinEconomy/' -or $_ -match '\\' })
  if ($wrong.Count -gt 0 -or $entries.Count -ne $shippedNames.Count) {
    throw ("the zip did not come out as meant to be: " + ($entries -join ", "))
  }

  if (Test-Path $zip) {
    Remove-Item $zip
  }
  Move-Item $partial $zip
} finally {
  if (Test-Path $partial) {
    Remove-Item $partial
  }
}

Write-Output "Built $zip  ($([Math]::Round((Get-Item $zip).Length / 1KB)) KB, KorwinEconomy $version)"
$entries | Sort-Object | ForEach-Object { "  $_" }
Write-Output "Upload it on CurseForge by hand, or push the tag v$version and let the packager build it (RELEASING.md)."
