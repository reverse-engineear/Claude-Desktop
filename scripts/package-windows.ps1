# Package the Windows desktop build into a self-contained zip.
#
# Usage:
#   .\scripts\package-windows.ps1 [-SkipBuild] [-Arch x64]
#
# Options:
#   -SkipBuild  Reuse existing release binaries instead of rebuilding
#   -Arch       Target architecture folder under build\windows (default: x64)
#
# Output: dist\claude-desktop-clone-windows-<arch>\ and
#         dist\claude-desktop-clone-windows-<arch>.zip
#
# Optional installer: build scripts\package-windows.iss with Inno Setup
# (ISCC.exe) after this script has produced the staging folder.
[CmdletBinding()]
param(
    [switch]$SkipBuild,
    [string]$Arch = "x64"
)

$ErrorActionPreference = "Stop"

function Fail([string]$Message) {
    Write-Error $Message
    exit 1
}

$Root = Split-Path -Parent $PSScriptRoot
$Dist = Join-Path $Root "dist"

# Make sure Cargo's default install location is on PATH for this session.
$CargoBin = Join-Path $env:USERPROFILE ".cargo\bin"
if ((Test-Path $CargoBin) -and ($env:Path -notlike "*$CargoBin*")) {
    $env:Path = "$CargoBin;$env:Path"
}

if (-not $SkipBuild) {
    if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
        Fail "cargo not found. Install Rust (https://rustup.rs) and reopen the terminal."
    }
    $Flutter = Get-Command flutter -ErrorAction SilentlyContinue
    if (-not $Flutter) {
        Fail "flutter not found on PATH. Install the Flutter SDK and add its bin folder to PATH."
    }

    Write-Host "==> Building engine (release)..."
    Push-Location (Join-Path $Root "frontend\engine")
    try {
        & cargo build --release
        if ($LASTEXITCODE -ne 0) { Fail "cargo build --release failed with exit code $LASTEXITCODE" }
    } finally {
        Pop-Location
    }

    Write-Host "==> Building Flutter Windows app (release)..."
    Push-Location (Join-Path $Root "frontend")
    try {
        & flutter build windows --release
        if ($LASTEXITCODE -ne 0) { Fail "flutter build windows --release failed with exit code $LASTEXITCODE" }
    } finally {
        Pop-Location
    }
}

$EngineExe = Join-Path $Root "frontend\engine\target\release\claude-desktop-clone.exe"
if (-not (Test-Path $EngineExe)) {
    Fail "engine release binary not found: $EngineExe (build it or rerun without -SkipBuild)"
}

$ReleaseDir = Join-Path $Root "frontend\build\windows\$Arch\runner\Release"
if (-not (Test-Path (Join-Path $ReleaseDir "claude_desktop_clone.exe"))) {
    $Fallback = Join-Path $Root "frontend\build\windows\x64\runner\Release"
    if (($Arch -eq "x64") -and (Test-Path (Join-Path $Fallback "claude_desktop_clone.exe"))) {
        $ReleaseDir = $Fallback
    } else {
        Fail "Flutter Windows release folder not found: $ReleaseDir (expected claude_desktop_clone.exe)"
    }
}

$Name = "claude-desktop-clone-windows-$Arch"
$Stage = Join-Path $Dist $Name
$Zip = Join-Path $Dist "$Name.zip"

Write-Host "==> Assembling $Stage ..."
New-Item -ItemType Directory -Force -Path $Dist | Out-Null
if (Test-Path $Stage) {
    Remove-Item -Recurse -Force $Stage
}
if (Test-Path $Zip) {
    Remove-Item -Force $Zip
}
New-Item -ItemType Directory -Force -Path (Join-Path $Stage "bin"), (Join-Path $Stage "frontend") | Out-Null

Copy-Item -Path $EngineExe -Destination (Join-Path $Stage "bin\claude-desktop-clone-engine.exe") -Force
Copy-Item -Path (Join-Path $ReleaseDir "*") -Destination (Join-Path $Stage "frontend") -Recurse -Force

$Readme = Join-Path $Root "README.md"
if (Test-Path $Readme) {
    Copy-Item -Path $Readme -Destination (Join-Path $Stage "README.md") -Force
}
$License = Join-Path $Root "LICENSE"
if (Test-Path $License) {
    Copy-Item -Path $License -Destination (Join-Path $Stage "LICENSE") -Force
}

$StartPs1 = @'
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$AppArgs
)
$ErrorActionPreference = "Stop"
$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Engine = Join-Path $AppDir "bin\claude-desktop-clone-engine.exe"
$App = Join-Path $AppDir "frontend\claude_desktop_clone.exe"
if (-not (Test-Path $Engine)) { throw "Engine executable not found: $Engine" }
if (-not (Test-Path $App)) { throw "App executable not found: $App" }

$DataDir = $env:CLAUDE_CLONE_DATA_DIR
if ([string]::IsNullOrWhiteSpace($DataDir)) {
    $Base = $env:APPDATA
    if ([string]::IsNullOrWhiteSpace($Base)) {
        $Base = [Environment]::GetFolderPath("ApplicationData")
    }
    $DataDir = Join-Path $Base "claude-desktop-clone"
}
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
$env:CLAUDE_CLONE_DATA_DIR = $DataDir

$EngineOut = Join-Path $DataDir "engine.log"
$EngineErr = Join-Path $DataDir "engine.err.log"
$EngineProc = Start-Process -FilePath $Engine -ArgumentList @("--no-static") -WorkingDirectory $AppDir -WindowStyle Hidden -PassThru -RedirectStandardOutput $EngineOut -RedirectStandardError $EngineErr

$ExitCode = 0
try {
    if ($AppArgs -and $AppArgs.Count -gt 0) {
        & $App @AppArgs
    } else {
        & $App
    }
    $ExitCode = $LASTEXITCODE
} finally {
    if ($EngineProc -and -not $EngineProc.HasExited) {
        try { $EngineProc.Kill() } catch { }
        try { $EngineProc.WaitForExit(3000) | Out-Null } catch { }
    }
}
exit $ExitCode
'@
Set-Content -Path (Join-Path $Stage "start.ps1") -Value $StartPs1 -Encoding UTF8

$StartCmd = @'
@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start.ps1" %*
exit /b %ERRORLEVEL%
'@
Set-Content -Path (Join-Path $Stage "start.cmd") -Value $StartCmd -Encoding ASCII

Write-Host "==> Creating $Zip ..."
Compress-Archive -Path $Stage -DestinationPath $Zip -Force

Write-Host ""
Write-Host "Packaged:"
Write-Host "  $Stage"
Write-Host "  $Zip"
Write-Host "Run with: `"$Stage\start.cmd`""
Write-Host "Optional installer: compile scripts\package-windows.iss with Inno Setup after packaging."
