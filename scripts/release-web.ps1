# Builds the website and puts it on your Worker, together with the Worker's own code. Then refresh the page on your laptop.
# Usage (from the repo root):  .\scripts\release-web.ps1 [-BuildOnly]
# Needs: Flutter, and wrangler signed in (npx wrangler login).
param([switch]$BuildOnly)
$ErrorActionPreference = 'Stop'
$env:Path += ';C:\src\flutter\bin'
$root = Split-Path -Parent $PSScriptRoot

Push-Location (Join-Path $root 'app')
cmd /c "flutter build web --release --no-web-resources-cdn --no-wasm-dry-run"
$ok = $LASTEXITCODE -eq 0
Pop-Location
if (-not $ok) { throw 'Build failed. Nothing was put online.' }
foreach ($f in 'index.html', 'sqlite3.wasm', 'drift_worker.js', '_headers') {
  if (-not (Test-Path (Join-Path $root "app\build\web\$f"))) { throw "$f is missing from the build. Nothing was put online." }
}
if ($BuildOnly) { Write-Host 'Built in app\build\web. Nothing was put online.'; return }

Push-Location (Join-Path $root 'worker')
cmd /c "npx wrangler deploy"
$ok = $LASTEXITCODE -eq 0
Pop-Location
if (-not $ok) { throw 'Deploying failed.' }
Write-Host 'The website is live at your Worker address.'
