# DoDroide Play Store Release Checklist

## 1. Release Signing Setup (Never Commit Keys)

Generate an upload keystore outside the repository or in a git-ignored path:

```powershell
keytool -genkey -v -keystore android/upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

Configure signing via `android/key.properties` (git-ignored) **or** CI environment variables:

- `storeFile` / `DODROIDE_STORE_FILE`
- `storePassword` / `DODROIDE_STORE_PASSWORD`
- `keyAlias` / `DODROIDE_KEY_ALIAS`
- `keyPassword` / `DODROIDE_KEY_PASSWORD`

## 2. Build Verification & Size Gate

Target: **Base APK `< 25 MB` per ABI**.

```powershell
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test -j 1
flutter build apk --release --split-per-abi
flutter build appbundle --release
```

Inspect generated artifacts:
- `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`
- `build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk`
- `build/app/outputs/bundle/release/app-release.aab`

## 3. Play Console Compliance Checklist

- **Target SDK:** `35` (configured in `android/app/build.gradle.kts`)
- **Min SDK:** `26` (Android 8.0+)
- **Backup Policy:** `android:allowBackup="false"` (prevents unencrypted secret extraction)
- **Cleartext Network:** Disabled globally in `network_security_config.xml` (loopback `127.0.0.1` / `localhost` only for the token-authenticated embedded engine)
- **Foreground Service Justification (`FOREGROUND_SERVICE_DATA_SYNC`):** Required to keep long-running coding agent sessions, tool execution, and interactive notification approvals active when the user switches apps.
- **Data Safety & Privacy Policy:** Disclose user-configured LLM API endpoints, local-only Android Hardware Keystore secret storage, and zero third-party ad/analytics SDKs.
- **Biometric & `FLAG_SECURE`:** Enabled on `AppLockScreen` and `ModelsKeysScreen`.

## 4. Device Stress & Performance QA (Pre-Promotion)

Verify on a physical Android device or 3–4 GB RAM emulator:

```powershell
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
adb shell dumpsys meminfo com.dodroide.app
```

- Cold start `< 2.5 s`
- Steady RAM `< 200 MB` (max `< 300 MB` with WebView + Terminal active)
- 1-hour Monkey stress test (0 unhandled crashes):

```powershell
adb shell monkey -p com.dodroide.app --pct-touch 50 --pct-motion 25 --throttle 100 -v 36000
```

- 24-hour background Doze + reboot recovery soak test
- Mid-run force-kill → reopen → verify session journal Resume
