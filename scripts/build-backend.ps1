# Build the Rust backend on Windows (PowerShell).
#   .\scripts\build-backend.ps1            # debug build
#   .\scripts\build-backend.ps1 --release  # optimized build
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Push-Location (Join-Path $Root "backend")
try {
    cargo build @args
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
    Pop-Location
}
