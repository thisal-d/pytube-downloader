<#
.SYNOPSIS
    Automated build and Inno Setup packaging script for PyTube Downloader.

.DESCRIPTION
    1. Reads the version from VERSION (or uses -Version).
    2. Builds the Windows executable with PyInstaller (--onedir).
    3. Copies required runtime folders (assets, data, ffmpeg, history, temp) cleanly,
       excluding any runtime cache or user files.
    4. Compiles "setup build.iss" using Inno Setup (ISCC.exe) to produce the Windows installer.

.EXAMPLE
    .\build_release.ps1
    .\build_release.ps1 -Version 6.4.0
    .\build_release.ps1 -SkipInstaller
#>

[CmdletBinding()]
param(
    [string]$Version = "",
    [switch]$SkipInstaller,
    [switch]$SkipFfmpegCheck
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $ProjectRoot

# 1. Resolve version from VERSION file if not provided
if ([string]::IsNullOrWhiteSpace($Version)) {
    $versionContent = Get-Content -Path (Join-Path $ProjectRoot "VERSION") -Raw
    if ($versionContent -match "VERSION\s*=\s*['""]([^'""]+)['""]") {
        $Version = $Matches[1]
    } else {
        throw "Could not parse version from VERSION file. Pass -Version explicitly."
    }
}

Write-Host "========================================" -ForegroundColor Cyan
Write-Host " Building PyTube Downloader v$Version" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

# 2. Check FFmpeg
$ffmpegExe = Join-Path $ProjectRoot "ffmpeg\ffmpeg.exe"
if (-not (Test-Path $ffmpegExe)) {
    if ($SkipFfmpegCheck) {
        Write-Warning "ffmpeg\ffmpeg.exe not found (continuing because -SkipFfmpegCheck was set)."
    } else {
        Write-Warning "ffmpeg\ffmpeg.exe not found! Place ffmpeg.exe in .\ffmpeg\ before packaging, or pass -SkipFfmpegCheck."
    }
}

# 3. Locate Python / PyInstaller (prefer local .venv)
$venvPyInstaller = Join-Path $ProjectRoot ".venv\Scripts\pyinstaller.exe"
if (Test-Path $venvPyInstaller) {
    $pyinstallerCmd = $venvPyInstaller
} else {
    $pyinstaller = Get-Command pyinstaller -ErrorAction SilentlyContinue
    if ($pyinstaller) {
        $pyinstallerCmd = $pyinstaller.Source
    } else {
        $fallbackPyInstaller = Join-Path $env:LOCALAPPDATA "Python\bin\pyinstaller.exe"
        if (Test-Path $fallbackPyInstaller) {
            $pyinstallerCmd = $fallbackPyInstaller
        } else {
            throw "PyInstaller not found. Install it with: pip install pyinstaller"
        }
    }
}
Write-Host "Using PyInstaller: $pyinstallerCmd" -ForegroundColor Gray

# 4. Clean previous build outputs
Write-Host "`n[1/4] Cleaning previous build/ and dist/..." -ForegroundColor Yellow
if (Test-Path "build") { Remove-Item -Recurse -Force "build" }
if (Test-Path "dist") { Remove-Item -Recurse -Force "dist" }

# 5. Build executable with PyInstaller
Write-Host "`n[2/4] Building executable with PyInstaller..." -ForegroundColor Yellow
$iconPath = Join-Path $ProjectRoot "assets\main icon\512x512.ico"
& $pyinstallerCmd `
    --onedir `
    --windowed `
    --noconfirm `
    --clean `
    --specpath build `
    --name "PyTube Downloader" `
    --icon "$iconPath" `
    --collect-all customtkinter `
    --collect-all ctkchart `
    main.py

if ($LASTEXITCODE -ne 0) {
    throw "PyInstaller build failed with exit code $LASTEXITCODE."
}

$distAppDir = Join-Path $ProjectRoot "dist\PyTube Downloader"

# Copy runtime resource directories alongside PyTube Downloader.exe
Write-Host "Copying runtime assets, data, and folders..." -ForegroundColor Yellow

# assets (excluding downloaded profile images)
$destAssets = Join-Path $distAppDir "assets"
Copy-Item -Path (Join-Path $ProjectRoot "assets") -Destination $destAssets -Recurse -Force
$profileDir = Join-Path $destAssets "profile images"
if (Test-Path $profileDir) {
    Get-ChildItem -Path $profileDir -Filter "*.png" -ErrorAction SilentlyContinue | Remove-Item -Force
}

# data
Copy-Item -Path (Join-Path $ProjectRoot "data") -Destination (Join-Path $distAppDir "data") -Recurse -Force

# ffmpeg
$destFfmpeg = Join-Path $distAppDir "ffmpeg"
New-Item -ItemType Directory -Path $destFfmpeg -Force | Out-Null
if (Test-Path $ffmpegExe) {
    Copy-Item -Path $ffmpegExe -Destination $destFfmpeg -Force
}

# empty runtime directories
New-Item -ItemType Directory -Path (Join-Path $distAppDir "history\thumbnails") -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $distAppDir "temp\thumbnails") -Force | Out-Null

Write-Host "Executable bundle ready at: $distAppDir" -ForegroundColor Green

# 6. Create portable ZIP archive
$installerDir = Join-Path $ProjectRoot "dist\installer"
New-Item -ItemType Directory -Path $installerDir -Force | Out-Null
$zipPath = Join-Path $installerDir "PyTube-Downloader-v$Version-Windows-Portable.zip"
Write-Host "`n[3/4] Creating portable ZIP archive..." -ForegroundColor Yellow
if (Test-Path $zipPath) { Remove-Item -Force $zipPath }
Compress-Archive -Path $distAppDir -DestinationPath $zipPath -CompressionLevel Optimal
Write-Host "Portable ZIP created: $zipPath" -ForegroundColor Green

if ($SkipInstaller) {
    Write-Host "`nSkipping Inno Setup step (-SkipInstaller)." -ForegroundColor Cyan
    exit 0
}

# 7. Locate Inno Setup Compiler (ISCC.exe)
Write-Host "`n[4/4] Compiling Inno Setup installer..." -ForegroundColor Yellow
$isccCandidates = @(
    (Get-Command ISCC.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -ErrorAction SilentlyContinue),
    "C:\Program Files (x86)\Inno Setup 7\ISCC.exe",
    "C:\Program Files\Inno Setup 7\ISCC.exe",
    "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
    "C:\Program Files\Inno Setup 6\ISCC.exe",
    (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 7\ISCC.exe"),
    (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 6\ISCC.exe")
) | Where-Object { $_ -and (Test-Path $_) }

$iscc = $isccCandidates | Select-Object -First 1
if (-not $iscc) {
    Write-Warning "Inno Setup (ISCC.exe) was not found on this machine."
    Write-Host "Install Inno Setup 6 or 7 from https://jrsoftware.org/isdl.php and re-run .\build_release.ps1" -ForegroundColor Yellow
    exit 1
}

$issFile = Join-Path $ProjectRoot "setup build.iss"
& $iscc "/DMyAppVersion=$Version" "$issFile"
if ($LASTEXITCODE -ne 0) {
    throw "Inno Setup compilation failed with exit code $LASTEXITCODE."
}

$installerPath = Join-Path $ProjectRoot "dist\installer\PyTube-Downloader-v$Version-Setup.exe"
Write-Host "`n========================================" -ForegroundColor Green
Write-Host " SUCCESS! Release artifacts created:" -ForegroundColor Green
Write-Host " Setup: $installerPath" -ForegroundColor Green
Write-Host " ZIP:   $zipPath" -ForegroundColor Green
Write-Host "========================================" -ForegroundColor Green
