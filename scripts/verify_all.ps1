$ErrorActionPreference = "Stop"

Write-Host "==> 1/5 Dart format check"
dart format --output=none --set-exit-if-changed lib test
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "==> 2/5 Flutter analyze"
flutter analyze
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "==> 3/5 Flutter test suite + coverage"
flutter test -j 1 --coverage
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "==> 4/5 Android Kotlin JVM unit tests"
$flutterJdk = (flutter config --list | Select-String "jdk-dir:\s*(.+)$")
if ($flutterJdk) {
    $env:JAVA_HOME = $flutterJdk.Matches[0].Groups[1].Value.Trim()
} elseif (Test-Path "C:\Program Files\Android\Android Studio\jbr") {
    $env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"
}
Push-Location android
.\gradlew.bat :app:testDebugUnitTest
$gradleExit = $LASTEXITCODE
Pop-Location
if ($gradleExit -ne 0) { exit $gradleExit }

Write-Host "==> 5/5 Release split-ABI APK size gate (< 25 MB)"
$apks = Get-ChildItem "build/app/outputs/flutter-apk/*release.apk" -ErrorAction SilentlyContinue
if ($apks) {
    foreach ($apk in $apks) {
        $mb = [math]::Round($apk.Length / 1MB, 2)
        Write-Host ("  {0}: {1} MB" -f $apk.Name, $mb)
        if ($mb -ge 25) {
            Write-Error ("APK exceeds 25 MB budget: {0} ({1} MB)" -f $apk.Name, $mb)
            exit 1
        }
    }
} else {
    Write-Host "  (No release APKs found — run 'flutter build apk --release --split-per-abi' to check sizes.)"
}

Write-Host "==> All automated verification gates passed!"
