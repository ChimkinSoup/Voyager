# Release build for Android with the version, commit and date baked in
# (Settings -> About), installed over the release Voyager on the phone in
# qa\harness\phone_serial.txt. Keeps its data: adb install -r replaces the app
# only. Debug builds are the separate "Voyager QA" app and are left alone.
#   .\scripts\build_release_android.ps1
$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $repoRoot

$version = ((Select-String -Path pubspec.yaml -Pattern '^version:\s*(.+)$').Matches[0].Groups[1].Value).Trim()
$sha = (git rev-parse --short HEAD).Trim()
# Uncommitted changes mean the build doesn't match the commit.
if (git status --porcelain) { $sha = "$sha-dirty" }
$date = Get-Date -Format "yyyy-MM-dd"

Write-Host "Building $version · $sha · $date"
flutter build apk --release `
    --dart-define-from-file=dart_defines.json `
    --dart-define=BUILD_VERSION=$version `
    --dart-define=BUILD_SHA=$sha `
    --dart-define=BUILD_DATE=$date
if ($LASTEXITCODE -ne 0) { throw "flutter build failed ($LASTEXITCODE)" }

$adb = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe"
$serial = (Get-Content -LiteralPath "qa\harness\phone_serial.txt" -TotalCount 1).Trim()
Write-Host "Installing to $serial"
& $adb -s $serial install -r "build\app\outputs\flutter-apk\app-release.apk"
if ($LASTEXITCODE -ne 0) { throw "adb install failed ($LASTEXITCODE): is the phone plugged in, with USB debugging on?" }
Write-Host "Installed $version · $sha"
exit 0
