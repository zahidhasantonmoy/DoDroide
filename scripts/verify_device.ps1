param(
    [int]$MonkeyEvents = 0,
    [string]$ApkPath = "build/app/outputs/flutter-apk/app-arm64-v8a-release.apk"
)

$ErrorActionPreference = "Stop"

$devices = (adb devices) | Select-String "\tdevice$"
if (-not $devices) {
    Write-Error "No Android device or emulator connected. Connect via USB or start an AVD and re-run."
    exit 1
}

if (-not (Test-Path $ApkPath)) {
    $ApkPath = "build/app/outputs/flutter-apk/app-debug.apk"
}
if (-not (Test-Path $ApkPath)) {
    Write-Error "APK not found. Build with 'flutter build apk --release --split-per-abi' first."
    exit 1
}

Write-Host "==> Installing $ApkPath"
adb install -r $ApkPath

Write-Host "==> Measuring cold start"
adb shell am force-stop com.dodroide.app
adb shell am start -W com.dodroide.app/.MainActivity

Start-Sleep -Seconds 3
Write-Host "==> Dumping memory info"
adb shell dumpsys meminfo com.dodroide.app | Select-Object -First 35

if ($MonkeyEvents -gt 0) {
    Write-Host "==> Running Monkey stress test ($MonkeyEvents events)"
    adb shell monkey -p com.dodroide.app --pct-touch 50 --pct-motion 25 --throttle 100 -v $MonkeyEvents
}
