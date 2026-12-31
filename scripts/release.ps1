# Builds a new signed APK and publishes it to the PRIVATE builds repo, where signed-in phones find it through the Worker.
# Usage (from the repo root):  .\scripts\release.ps1 -Name 2.1.3 -Notes "What changed"
# Needs: Flutter, the GitHub CLI (gh) signed in. It stops if the repo is public: the app is not for others to download.
param(
  [Parameter(Mandatory = $true)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Name,
  [Parameter(Mandatory = $true)][string]$Notes,
  [string]$Repo = 'your-name/your-private-builds-repo',
  [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$env:Path += ';C:\src\flutter\bin'
$root = Split-Path -Parent $PSScriptRoot
$utf8 = New-Object System.Text.UTF8Encoding($false)

# 1. Never a public repo.
$visibility = gh repo view $Repo --json visibility --jq .visibility
if ($LASTEXITCODE -ne 0) { throw "Could not look up $Repo. Is gh signed in?" }
if ($visibility -ne 'PRIVATE') { throw "$Repo is $visibility. Builds only go to a private repo. Nothing was published." }

# 2. The version in pubspec.yaml: the new name, and the next build number.
$pubspec = Join-Path $root 'app\pubspec.yaml'
$text = [IO.File]::ReadAllText($pubspec, $utf8)
$m = [regex]::Match($text, '(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)')
if (-not $m.Success) { throw 'Could not read version: from pubspec.yaml' }
$build = [int]$m.Groups[2].Value
if ($m.Groups[1].Value -ne $Name) {
  $build++
  if (-not $DryRun) { [IO.File]::WriteAllText($pubspec, $text.Replace($m.Value, "version: $Name+$build"), $utf8) }
}
Write-Host "Cukup $Name (build $build) to $Repo"
if ($DryRun) { Write-Host 'Dry run: nothing built or published.'; return }

# 3. Build.
Push-Location (Join-Path $root 'app')
cmd /c "flutter build apk --release --target-platform android-arm64"
$ok = $LASTEXITCODE -eq 0
Pop-Location
if (-not $ok) { throw 'Build failed. Nothing was published.' }
$built = Join-Path $root 'app\build\app\outputs\flutter-apk\app-release.apk'

# 4. The same signing key as the last build, or phones would refuse the update.
$apk = Join-Path $root 'dist\cukup.apk'
$signer = Get-ChildItem "$env:LOCALAPPDATA\Android\Sdk\build-tools" -Recurse -Filter apksigner.bat | Select-Object -Last 1 -ExpandProperty FullName
function CertOf([string]$file) { (cmd /c "`"$signer`" verify --print-certs `"$file`" 2>nul" | Select-String 'certificate SHA-256 digest: (\S+)').Matches[0].Groups[1].Value }
if ((Test-Path $apk) -and (CertOf $apk) -ne (CertOf $built)) { throw 'This build is signed with a different key. Nothing was published.' }
Copy-Item $built $apk -Force

# 5. Publish: the APK plus the version.json the Worker reads.
$api = [regex]::Match([IO.File]::ReadAllText((Join-Path $root 'app\lib\core\config.dart'), $utf8), "apiBase = '([^']+)'").Groups[1].Value
$json = [ordered]@{ build = $build; name = $Name; apk = "$api/update/apk"; notes = $Notes } | ConvertTo-Json
$feed = Join-Path $root 'dist\version.json'
[IO.File]::WriteAllText($feed, $json, $utf8)
$notesFile = Join-Path $root 'dist\notes.md'
[IO.File]::WriteAllText($notesFile, $Notes, $utf8)
gh release create "v$Name" $apk $feed --repo $Repo --title "Cukup $Name ($build)" --notes-file $notesFile --latest
if ($LASTEXITCODE -ne 0) { throw 'Publishing failed.' }
Write-Host "Published v$Name. Open Cukup, Settings, Check. Then commit, and run scripts\export-public.ps1."
