# Hands the values in .env to the GitHub repository, where .github\workflows\release.yml reads
# them: CF_API_KEY as an encrypted secret, CURSEFORGE_PROJECT_ID as a plain variable.
#
#   powershell -ExecutionPolicy Bypass -File tools\set_secrets.ps1 [-Repo owner/name]
#
# Needs gh, logged in with access to the repository. A secret is passed to gh on its standard
# input, never on the command line, and is never printed. Empty values are skipped, so the file
# can be filled in one value at a time.
param(
  [string]$Repo = "handmade0octopus/KorwinEconomy"
)

$ErrorActionPreference = "Stop"
$envFile = Join-Path (Split-Path $PSScriptRoot) ".env"
if (-not (Test-Path $envFile)) {
  throw "There is no .env next to KorwinEconomy.toc. Make one with CF_API_KEY= and CURSEFORGE_PROJECT_ID= lines."
}

$values = @{}
foreach ($line in Get-Content $envFile) {
  if ($line -match '^\s*([A-Z_][A-Z0-9_]*)\s*=\s*(.*?)\s*$') {
    $values[$Matches[1]] = $Matches[2].Trim('"', "'")
  }
}

# name -> how GitHub keeps it
$wanted = [ordered]@{ CF_API_KEY = "secret"; CURSEFORGE_PROJECT_ID = "variable" }
$done = 0
foreach ($name in $wanted.Keys) {
  $value = $values[$name]
  if (-not $value) {
    Write-Output "$name is empty in .env: skipped."
    continue
  }
  if ($name -eq "CURSEFORGE_PROJECT_ID" -and $value -notmatch '^\d+$') {
    throw "CURSEFORGE_PROJECT_ID should be the project's number, not '$value'."
  }
  if ($wanted[$name] -eq "secret") {
    $value | gh secret set $name --repo $Repo
  } else {
    gh variable set $name --repo $Repo --body $value
  }
  if ($LASTEXITCODE -ne 0) {
    throw "gh could not set $name on $Repo."
  }
  Write-Output "$name set on $Repo as a $($wanted[$name])."
  $done++
}

if ($done -gt 0) {
  Write-Output ""
  # Run on the newest tag: from an untagged commit the packager would make an alpha build.
  $tag = git -C (Split-Path $PSScriptRoot) describe --tags --abbrev=0 2>$null
  Write-Output "Now upload the current release ($tag) to CurseForge:"
  Write-Output "  gh workflow run release.yml --repo $Repo --ref $tag"
  Write-Output "or on GitHub: Actions > Package and release > Run workflow, choosing the tag $tag."
}
