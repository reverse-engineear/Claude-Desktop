# Build the Flutter desktop app on Windows (PowerShell).
#   .\scripts\build-frontend.ps1             # Windows desktop
#   .\scripts\build-frontend.ps1 -Target linux
#
# Requirements: Flutter SDK on PATH and Visual Studio 2022 with the
# "Desktop development with C++" workload (Windows 10/11 SDK included).
param(
    [ValidateSet("windows", "linux")]
    [string]$Target = "windows"
)
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Push-Location (Join-Path $Root "frontend")
try {
    flutter pub get
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    flutter analyze
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    flutter test
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    flutter build $Target --release
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} finally {
    Pop-Location
}
if ($Target -eq "windows") {
    Write-Host ""
    Write-Host "Built Windows app: $Root\frontend\build\windows\x64\runner\Release\claude_desktop_clone.exe"
} else {
    Write-Host ""
    Write-Host "Built Linux app under $Root\frontend\build\linux\"
}
Write-Host "Start the Rust backend first; the app connects to http://127.0.0.1:8787 by default."
