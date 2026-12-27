# Build the Rust engine on Windows (PowerShell).
#   .\scripts\build-engine.ps1            # debug build
#   .\scripts\build-engine.ps1 --release  # optimized build
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Push-Location (Join-Path $Root "frontend\engine")
try {
    cargo build @args
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
    Pop-Location
}
