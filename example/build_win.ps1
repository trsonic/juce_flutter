# ============================================================================
# build_win.ps1 - Build and run the Flutter Plugin Example on Windows.
#
# Prerequisites:
#   - Visual Studio 2022 with C++ desktop workload
#   - Flutter SDK with Windows desktop support
#   - CMake 3.22+
#
# Usage:
#   .\build_win.ps1 build            Build only (default)
#   .\build_win.ps1 run standalone   Build + run standalone
#   .\build_win.ps1 install          Build + install VST3
#   .\build_win.ps1 clean            Clean build directory
# ============================================================================

param(
    [string]$Action = "build",
    [string]$RunTarget = ""
)

$ErrorActionPreference = "Stop"
$BuildDir = "build_win"
$BuildType = "Release"
$FlutterUIProject = Join-Path $PSScriptRoot "flutter_ui"

function Log($msg) { Write-Host "[*] $msg" -ForegroundColor Cyan }
function Err($msg) { Write-Host "[!] $msg" -ForegroundColor Red; exit 1 }

# ── Locate Flutter SDK ────────────────────────────────────────────────────────

$FlutterRoot = $env:FLUTTER_ROOT
if (-not $FlutterRoot) {
    $flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
    if ($flutterCmd) {
        $FlutterRoot = (Split-Path (Split-Path $flutterCmd.Source)) 
    }
}
if (-not $FlutterRoot) {
    foreach ($p in @("C:\flutter", "C:\src\flutter", "$env:USERPROFILE\flutter")) {
        if (Test-Path "$p\bin\flutter.bat") { $FlutterRoot = $p; break }
    }
}
if (-not $FlutterRoot -or -not (Test-Path $FlutterRoot)) {
    Err "Flutter SDK not found. Set `$env:FLUTTER_ROOT or add flutter to PATH."
}

Log "Flutter SDK: $FlutterRoot"

$FlutterEngine = Join-Path $FlutterRoot "bin\cache\artifacts\engine\windows-x64-release"
if (-not (Test-Path "$FlutterEngine\flutter_windows.dll")) {
    Err "Flutter Windows engine not found at $FlutterEngine"
}

# icudtl.dat may be in windows-x64 (not the release dir).
$IcuDataDir = $FlutterEngine
if (-not (Test-Path "$IcuDataDir\icudtl.dat")) {
    $IcuDataDir = Join-Path $FlutterRoot "bin\cache\artifacts\engine\windows-x64"
}

# ── Clean ─────────────────────────────────────────────────────────────────────

if ($Action -eq "clean") {
    Log "Cleaning..."
    if (Test-Path $BuildDir) { Remove-Item -Recurse -Force $BuildDir }
    Log "Done"
    exit 0
}

# ── Build Flutter UI ──────────────────────────────────────────────────────────

Log "Building Flutter UI..."
Push-Location $FlutterUIProject
try {
    # Ensure Windows platform scaffold exists (gitignored, regenerated per SDK version)
    if (-not (Test-Path "windows")) {
        Log "Creating Windows platform scaffold..."
        & flutter create --platforms=windows .
    }
    & flutter build windows --release
    if ($LASTEXITCODE -ne 0) { Err "Flutter build failed" }
} finally {
    Pop-Location
}

$FlutterUIBuild = Join-Path $FlutterUIProject "build\windows\x64\runner\Release"
# Flutter 3.41+ places assets in data/ subdirectory.
if (Test-Path "$FlutterUIBuild\data\flutter_assets") {
    $FlutterUIData = "$FlutterUIBuild\data"
} elseif (Test-Path "$FlutterUIBuild\flutter_assets") {
    $FlutterUIData = $FlutterUIBuild
} else {
    Err "Flutter UI build failed - flutter_assets not found"
}

Log "Flutter UI built: $FlutterUIBuild"

# ── Configure CMake ───────────────────────────────────────────────────────────

if (-not (Test-Path "$BuildDir\CMakeCache.txt")) {
    Log "Configuring CMake..."
    & cmake -B $BuildDir -G "Visual Studio 17 2022" -A x64 `
        -DCMAKE_BUILD_TYPE=$BuildType `
        -DFLUTTER_ENGINE_PATH="$FlutterEngine"
    if ($LASTEXITCODE -ne 0) { Err "CMake configure failed" }
}

# ── Build C++ ─────────────────────────────────────────────────────────────────

Log "Building C++ plugin..."
& cmake --build $BuildDir --config $BuildType -j
if ($LASTEXITCODE -ne 0) { Err "C++ build failed" }
Log "Build OK"

# ── Find artifacts ────────────────────────────────────────────────────────────

$ArtifactsBase = "$BuildDir\FlutterPluginExample_artefacts\$BuildType"
$Standalone = "$ArtifactsBase\Standalone\Flutter Plugin Example.exe"
$StandaloneDir = "$ArtifactsBase\Standalone"
$VST3 = "$ArtifactsBase\VST3\Flutter Plugin Example.vst3"

# ── Embed Flutter in Standalone ───────────────────────────────────────────────

function Embed-Flutter($TargetDir, $Label) {
    Log "Embedding Flutter in $Label..."

    # flutter_assets (Flutter 3.41+ uses data/ subdirectory)
    $destAssets = Join-Path $TargetDir "flutter_assets"
    if (Test-Path $destAssets) { Remove-Item -Recurse -Force $destAssets }
    Copy-Item -Recurse "$FlutterUIData\flutter_assets" $destAssets

    # app.so (AOT snapshot)
    $appSo = Join-Path $FlutterUIData "app.so"
    if (Test-Path $appSo) { Copy-Item $appSo $TargetDir }

    # flutter_windows.dll
    Copy-Item "$FlutterEngine\flutter_windows.dll" $TargetDir -Force

    # icudtl.dat
    Copy-Item "$IcuDataDir\icudtl.dat" $TargetDir -Force

    Log "Embedded Flutter in $Label"
}

if (Test-Path $Standalone) {
    Embed-Flutter $StandaloneDir "standalone"
}

if (Test-Path $VST3) {
    $VST3Resources = "$VST3\Contents\Resources"
    New-Item -ItemType Directory -Force -Path $VST3Resources | Out-Null
    Embed-Flutter $VST3Resources "VST3"

    # Also copy flutter_windows.dll next to the VST3 DLL.
    $VST3Bin = "$VST3\Contents\x86_64-win"
    if (Test-Path $VST3Bin) {
        Copy-Item "$FlutterEngine\flutter_windows.dll" $VST3Bin -Force
    }
}

# ── Actions ───────────────────────────────────────────────────────────────────

# ── Install VST3 ─────────────────────────────────────────────────────────────

function Install-VST3 {
    if (-not (Test-Path $VST3)) { return }
    $VST3Dest = Join-Path $env:LOCALAPPDATA "Programs\Common Files\VST3\Flutter Plugin Example.vst3"
    Log "Installing VST3 to $VST3Dest..."
    if (Test-Path $VST3Dest) { Remove-Item -Recurse -Force $VST3Dest }
    Copy-Item -Recurse $VST3 $VST3Dest
    Log "VST3 installed"
}

Install-VST3

# ── Actions ───────────────────────────────────────────────────────────────────

switch ($Action) {
    "build" {
        Log "Done"
    }
    "run" {
        if ($RunTarget -eq "standalone") {
            Log "Launching standalone..."
            Start-Process $Standalone
        } else {
            Write-Host "Usage: .\build_win.ps1 run standalone"
            exit 1
        }
        Log "Done"
    }
    default {
        Write-Host @"
Usage: .\build_win.ps1 [Action] [RunTarget]
  build                Build only (default)
  run standalone       Build + run standalone
  clean                Clean build directory
"@
    }
}
