# DoDroide — Maestro UI Tests

## Setup (one-time)

1. **Maestro CLI** — already installed at `C:\Users\zahid\.maestro\bin\maestro.bat` (added to user PATH; open a new terminal to use `maestro` directly).
   ```powershell
   maestro --version   # should print 2.14.0+
   ```
2. **Phone (OPPO A95)** must be connected over USB with:
   - USB debugging enabled (Settings → About phone → Build number ×7 → Developer options → USB debugging)
   - Authorized on this PC ("Allow USB debugging from this computer")
   - Screen timeout set to the maximum (e.g. 10 min) — OPPO blocks `adb shell svc power stayon`,
     so the test suite will fail with black screens if the display sleeps mid-run.
3. **App installed on phone**:
   ```powershell
   flutter build apk --debug
   adb -s 35de595c install -r build\app\outputs\apk\debug\app-debug.apk
   ```
   Or just `flutter run -d 35de595c` once.

> Note: this physical OPPO denies `pm clear` / `pm grant` to adb shell,
> so flows must not use `launchApp: { clearState: true }` on real devices.

## Run tests

From the repo root (`E:\My_Projects\DoDroide`):

```powershell
# single flow
C:\Users\zahid\.maestro\bin\maestro.bat test test\maestro\01-smoke-launch.yaml --device 35de595c

# whole suite
C:\Users\zahid\.maestro\bin\maestro.bat test test\maestro --device 35de595c
```

- Keep the phone **unlocked and in front of you** during the run.
- Debug artifacts (screenshots, UI hierarchies, logs): `C:\Users\zahid\.maestro\tests\<timestamp>\`

## Flows

| File | What it checks |
| --- | --- |
| `01-smoke-launch.yaml` | App launches, top bar + bottom nav render, projects home visible |
| `02-navigation.yaml` | Every bottom tab (Projects/Chat/Code/Terminal/More) opens without crashing |

## Writing new flows

- `appId: com.dodroide.app`, package = `com.dodroide.app`
- Use current Maestro 2.x syntax: `tapOn`, `assertVisible`, `assertNotVisible`,
  `extendedWaitUntil: { visible: "...", timeout: ms }`, `launchApp: { clearState: true }` (emulator only)
- Text labels come from `assets/i18n/en.json` (the app runs with the phone's locale —
  if the phone is set to Bengali, labels will be Bengali; test on an English-locale phone or add locale handling)
- Screens: `/projects` (initial), `/chat`, `/workspace`, `/diff`, `/terminal`, `/browser`,
  `/tasks`, `/settings`, `/more` — see `lib/core/router/app_router.dart`
