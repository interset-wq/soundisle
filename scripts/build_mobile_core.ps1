# Build the embedded Go music core for mobile platforms with gomobile.
#
#   .\scripts\build_mobile_core.ps1 android   # -> app/android/app/libs/musiccore.aar (all ABIs)
#   .\scripts\build_mobile_core.ps1 android x86_64
#   .\scripts\build_mobile_core.ps1 ios       # not supported on Windows
#
# Requirements:
#   * Go >= 1.26
#   * gomobile + gobind on PATH (go install golang.org/x/mobile/cmd/...@latest)
#   * ANDROID_HOME (and optionally ANDROID_NDK_HOME) for Android
#
# gomobile needs golang.org/x/mobile in the module graph. The backend go.mod
# keeps it as a tool dependency, so no extra setup is required.
$ErrorActionPreference = 'Stop'

$Root = Split-Path -Parent $PSScriptRoot
$Target = if ($args.Count -ge 1) { $args[0] } else { 'android' }

function Need($cmd) {
    if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
        Write-Error "missing required command: $cmd"
    }
}

Need 'go'
Need 'gomobile'
Need 'gobind'

Set-Location (Join-Path $Root 'backend')

switch ($Target) {
    'android' {
        if (-not $env:ANDROID_HOME) { Write-Error 'ANDROID_HOME is not set' }
        if (-not $env:ANDROID_NDK_HOME) {
            # Pick the newest NDK installed under ANDROID_HOME\ndk.
            $ndks = Get-ChildItem (Join-Path $env:ANDROID_HOME 'ndk') -Directory |
                Sort-Object Name
            if (-not $ndks) { Write-Error 'no NDK found under ANDROID_HOME\ndk' }
            $env:ANDROID_NDK_HOME = $ndks[-1].FullName
            Write-Host "using ANDROID_NDK_HOME=$env:ANDROID_NDK_HOME"
        }
        $Abis = @($args | Select-Object -Skip 1)
        if ($Abis.Count -eq 0) {
            $Abis = @('arm64-v8a', 'armeabi-v7a', 'x86_64')
        }
        $Goarches = @()
        foreach ($Abi in $Abis) {
            switch ($Abi) {
                'arm64-v8a' { $Goarches += 'android/arm64' }
                'x86_64' { $Goarches += 'android/amd64' }
                'armeabi-v7a' { $Goarches += 'android/arm' }
                default {
                    Write-Error "unknown android ABI: $Abi (expected arm64-v8a|x86_64|armeabi-v7a)"
                }
            }
        }
        $Target = $Goarches -join ','
        $Out = Join-Path $Root 'app\android\app\libs\musiccore.aar'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Out) | Out-Null
        gomobile bind `
            "-target=$Target" `
            '-androidapi' '24' `
            '-javapkg=app.soundisle.core' `
            '-ldflags' '-s -w' `
            '-o' "$Out" `
            './mobile'
        Write-Host "built $Out ($Target)"
    }
    'ios' {
        Write-Error 'ios target is not supported on Windows; run build_mobile_core.sh on macOS'
    }
    default {
        Write-Error 'usage: build_mobile_core.ps1 [android|ios]'
    }
}
