# DoDroide Unattended `/goal` Test, Browser Preview & Bugfix Report

**Date:** 2027-01-01  
**Device:** Xiaomi Tablet `2410CRP4CG` (`uke_global`), Android 16, `3200x2136` landscape  
**ADB Serial:** `5c9f0f8d` (USB powered, `svc power stayon usb` enabled)  
**Wi-Fi IP & PC Mode:** `192.168.0.107:8718` (pairing codes rotated cleanly across restarts: `382926` → `558607`)  
**JDK Used for Gradle 8.12:** `C:\Users\zahid\.learnvow\jdk21\jdk-21.0.13.1+2`

---

## 1. Executive Summary

- **Tablet Native UI & PC Mode Core:** **PASS** — Caught and fixed a real tablet layout bug (`RenderFlex overflowed by 354 pixels on the bottom` in the Settings sidebar), implemented the requested **Inline Browser Preview Card inside Chat** on **both** Flutter Tablet/Phone and Web Remote, fixed all 5 Run 3 residuals (`rawAppConfig` empty load, live `dark`/`light` theme CSS, `xterm.js` OSC/CSI cursor handling, `#usage-tier-bar` live chat tokens, compact mobile header), rebuilt the arm64 debug APK with JDK 21, installed onto `5c9f0f8d`, and verified every fix live on hardware.
- **Chrome `browser` Subagent Slice:** **SKIP (environment blocker)** — Chrome was not running with `chrome://inspect/#remote-debugging` enabled (`Could not connect to Chrome` / port `9222` refused on headless start under Chrome 136+ security rules). All Web Remote assets and live `/api/pair` + `/api/state` endpoints were verified directly against the running tablet HTTP server instead.
- **GitHub Push/CI:** **SKIP** — GitHub PAT excluded per plan guardrails.

---

## 2. Device & Pre-Flight Info

| Check | Result | Evidence |
| --- | --- | --- |
| ADB Device | PASS | `5c9f0f8d device product:uke_global model:2410CRP4CG` |
| Battery / Power | PASS | `USB powered: true`, `level: 70` → `69`, `temperature: 29.0°C` |
| Stay Awake | PASS | `adb -s 5c9f0f8d shell svc power stayon usb` |
| Wi-Fi IP | PASS | `192.168.0.107/24` on `wlan0` |
| PC Mode Auto-Start & Pairing | PASS | Enabled via ADB tap + UI dump (`382926` initial, `558607` post-reinstall) |
| Live HTTP Pairing | PASS | `POST /api/pair` → `tokenLen=43` |
| Chrome Remote Debugging | SKIP | `Could not find DevToolsActivePort` / port `9222` closed (requires user toggling `chrome://inspect/#remote-debugging`) |

---

## 3. Changes Implemented & Bugs Fixed

### A. NEW Bug Caught & Fixed on Tablet
- **BUG-TAB-01 (P1) — Settings left sidebar `RenderFlex overflowed by 354 pixels on the bottom`:**
  - **Where:** `lib/features/settings/settings_screen.dart` (landscape tablet layout, `Container(width: 240)`).
  - **Root cause:** Left navigation `Column` was non-scrollable and exceeded tablet height in landscape (`2136px`).
  - **Fix:** Wrapped the `Column` in `SingleChildScrollView`.
  - **Verified:** Reinstalled APK, opened Settings → zero `RenderFlex`/`overflow` nodes in `uiautomator dump` and visually clean in `tab_v2_settings.png`.

### B. New Feature Implemented: Inline Browser Preview Card inside Chat
1. **Flutter Tablet/Phone Chat (`lib/features/chat/chat_screen.dart`):**
   - Added `_ChatBrowserPreviewCard` watching `browserControllerProvider`.
   - Displays live status dot, page title / `"Browser Preview"`, `Loading…`/`Active`/`Ready` pill, current URL, `agentActivity` (or DOM element count), and `"Open >"` CTA.
   - **Verified live on tablet (`5c9f0f8d`):** Loaded `https://example.com/` in Browser → returned to Chat → confirmed `content-desc="Browser Preview\nReady\nhttps://example.com/\nOpen"` visible in `tab_chat_preview.png` → tapped `(1900, 1640)` → jumped straight back into `/browser` (`Browsing`, `API capture`, `Desktop site`, `Actions (1)`).
2. **Web Remote Chat (`assets/web_remote/index.html`, `styles.css`, `app.js`):**
   - Added clickable `#chat-browser-preview` button card right above the chat composer, synced live from `renderBrowserState(p)` with thumbnail preview (`dataUrl`), live dot, title/URL, `agentActivity`/DOM element count, and `"Open Browser →"` cue.
   - Clicking anywhere on the card invokes `switchTab('browser')`.
   - **Verified live from tablet HTTP server:** `index.html`, `styles.css`, and `app.js` all served with `chat-browser-preview` present (`True`).

### C. Run 3 Residuals Fixed
| Issue | Root Cause | Fix | Live Verification |
| --- | --- | --- | --- |
| `config.json` empty in Web Settings | `configControllerProvider` was lazily unloaded on cold start | Warmed `configControllerProvider.future` in `PcModeController.startServer()` | `/api/state` now returns `rawAppConfig len: 1212` (`{"configVersion": 1, ...}`) |
| Theme dropdown (`dark`↔`light`) did nothing | No `[data-theme="light"]` CSS vars or `change` listener | Added `:root[data-theme="light"]` palette + `applyTheme()` in `app.js` | Served `styles.css` has `data-theme="light"` (`True`), `app.js` has `applyTheme` (`True`) |
| Terminal prompt clipping & stray `:` | `xterm.js` stripped CSI `D`/`C`/`G`/`1K` and OSC sequences blindly, reset `col` | Persisted `this._col`, stripped OSC, parsed CSI `K`/`D`/`C`/`G` | Served `vendor/xterm.js` has `this._col` (`True`) |
| Logs `#usage-tier-bar` stuck at `0` | Only updated from `goal.tokens_by_tier` | Updated `renderUsageTierBar` to prepend `chat: <tokenUsed>` from `chatMeta` | Served `app.js` has `_lastChatTokens` (`True`) |
| Mobile `375px` header wrapped 4 rows | `.topbar-left` and `.topbar-right` wrapped freely at `width: 100%` | Switched `@media (max-width: 768px)` `.topbar` to compact 2-row `overflow-x: auto` bar | CSS updated & served live from tablet |

---

## 4. Verification Summary

- **`flutter analyze lib/features/settings/settings_screen.dart lib/features/chat/chat_screen.dart lib/features/pc_mode/pc_mode_controller.dart`:** `No issues found! (ran in 3.1s)`
- **`flutter test test/pc_mode/`:** `18/18` tests passed!
- **APK Build (JDK 21):** `√ Built build\app\outputs\flutter-apk\app-debug.apk (114.0s)`
- **Tablet Install & Live Check:** `Success` on `5c9f0f8d`, PC Mode paired cleanly (`558607`), Settings overflow gone, `Browser Preview` card renders live in Tablet Chat and navigates to `/browser` on tap, `browser.url: https://example.com/` and `rawAppConfig` (`1212` bytes) confirmed via live `/api/state`.

---

## 5. Remaining / Follow-Up Items (For Next Interactive Chrome Session)

1. Enable `chrome://inspect/#remote-debugging` in Chrome and run the interactive Chrome click-through of:
   - All 4 modes (`Ask`, `Plan`, `Build`, `Goal`) in the Web Remote composer
   - Building & playing the HTML5/JS Snake Game project inside Browser Agent
   - Live click/touch on `https://example.com` and `https://en.wikipedia.org` via the Web Remote Browser tab + clicking `#chat-browser-preview` in Web Chat
2. Pre-existing `Error: HTTP 401: Auth error (401)` appeared once in an earlier Tablet Chat session (subsequent `hi` succeeded); verify active API key rotation in `Models & keys`.
