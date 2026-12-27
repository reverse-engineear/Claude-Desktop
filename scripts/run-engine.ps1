# Start the Rust engine on http://127.0.0.1:8787 (defaults) for the Windows desktop app.
# Extra arguments are passed through, e.g.:
#   .\scripts\run-engine.ps1 --data-dir C:\temp\claude-data --port 8787
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$Exe = Join-Path $Root "frontend\engine\target\release\claude-desktop-clone.exe"
if (-not (Test-Path $Exe)) {
    $Exe = Join-Path $Root "frontend\engine\target\debug\claude-desktop-clone.exe"
}
if (-not (Test-Path $Exe)) {
    Write-Host "Engine binary not found; building debug binary..."
    & (Join-Path $PSScriptRoot "build-engine.ps1")
    $Exe = Join-Path $Root "frontend\engine\target\debug\claude-desktop-clone.exe"
}
& $Exe @args
