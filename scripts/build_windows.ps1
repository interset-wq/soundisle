# Build the Windows desktop release bundle with the Go sidecar included.
#
#   .\scripts\build_windows.ps1
#
# Produces dist/soundisle-windows-x64.zip, which can be unpacked
# and run directly. The Flutter bundle itself lands in
# app\build\windows\x64\runner\Release.
#
# Runtime requirement: Visual Studio 2022 build tools, Go, Flutter.

param()

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir = Split-Path -Parent $ScriptDir
$AppDir = Join-Path $RootDir "app"

function Write-Step {
    param([string]$Message)
    Write-Host "==> $Message"
}

# Check prerequisites
Write-Step "Checking prerequisites..."
$flutterPath = Get-Command flutter -ErrorAction SilentlyContinue
if (-not $flutterPath) {
    Write-Error "flutter not found in PATH"
    exit 1
}

$goPath = Get-Command go -ErrorAction SilentlyContinue
if (-not $goPath) {
    Write-Error "go not found in PATH"
    exit 1
}

$pythonPath = Get-Command python -ErrorAction SilentlyContinue
if (-not $pythonPath) {
    $pythonPath = Get-Command python3 -ErrorAction SilentlyContinue
}
if (-not $pythonPath) {
    Write-Error "python not found in PATH (required to fetch bundled ffmpeg)"
    exit 1
}
$PythonExe = $pythonPath.Source

# Read version from pubspec.yaml
$pubspecPath = Join-Path $AppDir "pubspec.yaml"
$pubspecContent = Get-Content $pubspecPath -Raw
if ($pubspecContent -match "version:\s*([^+\s]+)") {
    $VERSION = $matches[1]
} else {
    Write-Error "Cannot read version from app/pubspec.yaml"
    exit 1
}
Write-Step "Version: $VERSION"

# Build Go sidecar and CLI
Write-Step "Building Go sidecar..."
$BackendDir = Join-Path $RootDir "backend"
$BinDir = Join-Path $BackendDir "bin"
if (-not (Test-Path $BinDir)) {
    New-Item -ItemType Directory -Path $BinDir -Force | Out-Null
}

Push-Location $BackendDir
try {
    $env:GOOS = "windows"
    $env:GOARCH = "amd64"
    $env:CGO_ENABLED = "0"
    
    Write-Host "  Building soundisle-core.exe..."
    go build -trimpath -ldflags "-s -w" -o "$BinDir\soundisle-core.exe" .
    if ($LASTEXITCODE -ne 0) { throw "Failed to build soundisle-core.exe" }
    
    Write-Host "  Building soundisle-cli.exe..."
    go build -trimpath -ldflags "-s -w" -o "$BinDir\soundisle-cli.exe" .\cmd\soundisle-cli
    if ($LASTEXITCODE -ne 0) { throw "Failed to build soundisle-cli.exe" }
    
    Write-Host "  Built: $BinDir\soundisle-core.exe"
    Write-Host "  Built: $BinDir\soundisle-cli.exe"
} finally {
    Pop-Location
}

# Fetch the pinned LGPL ffmpeg/ffprobe pair into backend/bin/ffmpeg.
Write-Step "Fetching bundled LGPL ffmpeg..."
& $PythonExe (Join-Path $ScriptDir "fetch_ffmpeg.py") windows-x64
if ($LASTEXITCODE -ne 0) { throw "Failed to fetch bundled ffmpeg" }

# Build Flutter Windows release
Write-Step "Building Flutter Windows bundle..."
Push-Location $AppDir
try {
    flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw "Flutter build failed" }
} finally {
    Pop-Location
}

$BuildDir = Join-Path $AppDir "build\windows\x64\runner\Release"
if (-not (Test-Path (Join-Path $BuildDir "soundisle.exe"))) {
    Write-Error "Flutter bundle not found at $BuildDir"
    exit 1
}

# Copy Go binaries to Flutter bundle
Write-Step "Bundling soundisle-core and soundisle-cli..."
Copy-Item "$BinDir\soundisle-core.exe" "$BuildDir\soundisle-core.exe" -Force
Copy-Item "$BinDir\soundisle-cli.exe" "$BuildDir\soundisle-cli.exe" -Force
Write-Host "  Copied soundisle-core.exe"
Write-Host "  Copied soundisle-cli.exe"

# Bundle the pinned LGPL ffmpeg/ffprobe next to the core sidecar.
Write-Step "Bundling LGPL ffmpeg..."
$FfmpegBundle = Join-Path $BuildDir "ffmpeg"
if (Test-Path $FfmpegBundle) { Remove-Item $FfmpegBundle -Recurse -Force }
Copy-Item "$RootDir\backend\bin\ffmpeg" $FfmpegBundle -Recurse -Force
Write-Host "  Copied ffmpeg/ (bin, licenses, provenance)"

# Bundle agent skill
Write-Step "Bundling agent skill..."
$SkillSrc = Join-Path $RootDir "backend\cmd\soundisle-cli\skilldata\SKILL.md"
$SkillDest = Join-Path $BuildDir "data\skills\soundisle"
if (-not (Test-Path $SkillDest)) {
    New-Item -ItemType Directory -Path $SkillDest -Force | Out-Null
}
Copy-Item $SkillSrc "$SkillDest\SKILL.md" -Force
Write-Host "  Copied SKILL.md"

# Create release archive
Write-Step "Packing release archive..."
$DistDir = Join-Path $RootDir "dist"
if (-not (Test-Path $DistDir)) {
    New-Item -ItemType Directory -Path $DistDir -Force | Out-Null
}

$ArchiveName = "soundisle-windows-x64.zip"
$ArchivePath = Join-Path $DistDir $ArchiveName

# Remove old archive if exists
if (Test-Path $ArchivePath) {
    Remove-Item $ArchivePath -Force
}

# Use PowerShell's built-in zip (requires .NET compression)
Compress-Archive -Path "$BuildDir\*" -DestinationPath $ArchivePath -CompressionLevel Optimal
if ($LASTEXITCODE -ne 0 -and -not $?) { throw "Failed to create archive" }

$archiveSize = (Get-Item $ArchivePath).Length / 1MB
Write-Step "Built: $ArchivePath ($([math]::Round($archiveSize, 2)) MB)"

# Hand the exact file name to the workflow so later steps never have to guess it.
if ($env:GITHUB_OUTPUT) {
    [System.IO.File]::AppendAllText($env:GITHUB_OUTPUT, "archive=$ArchiveName`n")
}

Write-Host ""
Write-Host "Build complete!"
Write-Host "Distribution: $ArchivePath"
