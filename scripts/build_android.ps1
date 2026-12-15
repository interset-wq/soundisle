# One-shot Android build on Windows: embedded Go core + Flutter APK.
#
#   .\scripts\build_android.ps1            # debug APK
#   .\scripts\build_android.ps1 release    # release APK (debug signing by default)
$ErrorActionPreference = 'Stop'

$Root = Split-Path -Parent $PSScriptRoot
$Mode = if ($args.Count -ge 1) { $args[0] } else { 'debug' }

if ($Mode -ne 'debug' -and $Mode -ne 'release') {
    Write-Error 'usage: build_android.ps1 [debug|release]'
}

& (Join-Path $PSScriptRoot 'build_mobile_core.ps1') android
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Set-Location (Join-Path $Root 'app')
if ($Mode -eq 'release') {
    flutter build apk --release
} else {
    flutter build apk --debug
}
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
