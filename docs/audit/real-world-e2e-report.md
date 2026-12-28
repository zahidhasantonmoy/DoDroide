# DoDroide Real-World Live E2E Audit & Usability Report (`build 7a306ba`)

**Date:** 2026-12-28 · **Device:** `CPH2365` (Android 13, API 33, `192.168.68.117:37837`) · **Web Remote:** `http://192.168.68.117:8718/` (paired with `506634`)

---

## Real-World Scorecard (Ratings `/10`)

| Area | Rating | Evidence / Notes |
| --- | :---: | --- |
| **Network, Gzip & Console Health** | **9.5 / 10** | All 7 endpoints returned `HTTP 200` + `Content-Encoding: gzip` (`/api/state` 7.5 KB, `/app.js` 33 KB, `/styles.css` 13 KB). `0` JS errors, `0` warnings, `0` WS errors. `LG-003` fixed. |
| **Terminal & Live Stdout (`LG-002`)** | **10 / 10** | Flawless! Clean prompt (`:/data/user/0/com.dodroide.app/files $`), zero raw `\r`/`\b`, fast real stdout for `echo live_e2e_ok && pwd && ls`. |
| **Settings Sync, Persistence & EN/বাংলা** | **9.5 / 10** | `Save & Sync All` persisted across reload; `settingsAudit` recorded 18 attributed entries with `old`/`new` values; all 9 sidebar tabs translate EN ↔ বাংলা. |
| **Startup API Warmup & Health Pill** | **9 / 10** | Live pill showed `APIs: 13/22 OK · 638ms`, clicked re-check → `APIs: probing…` → **`APIs: 13/22 OK · 226ms`**. |
| **Desktop UI, Icons & Motion** | **8.5 / 10** | All 9/9 sidebar tabs + topbar + cards 1–6 have crisp offline SVG icons, glassmorphic topbar (`backdrop-filter: blur(10px)`), 3-dot `Working on phone…` indicator, crisp bubbles. *(Minor: chip icon gap + card 7 icon fixed in follow-up.)* |
| **Chat & Agent Modes (`Ask`/`Plan`/`Build`/`Goal`)** | **5 / 10** | Bubbles & 3-dot wave look great, and `Ask` returned `Hi there! 👋`, **but** took `>30s` on first call, duplicated bubbles on reload (fixed via ID dedup), and mode chip desynced from `<select>` (fixed). |
| **Projects & Code Workflow** | **4 / 10** | Created `retest-counter` and persisted across reload ✅, **but** `file.create` failed with `errno = 30` read-only `/projects` because `CodeBridge` received a relative path instead of `${storage.appRootPath}/projects/...` (fixed in follow-up). |
| **View-Only Toggle (`LG-001`)** | **3 → 9 / 10** | Blocking worked, **but** WS toggle-OFF got stuck while HTTP `POST /api/command` unlocked instantly. Fixed by switching toggle to atomic HTTP `POST /api/command` + reverting checkbox on `403`. |
| **Overall Daily-Driver Ease of Use** | **7.2 / 10** | Solid foundation and fast LAN transfer; fixing `CodeBridge` path resolution + Ask latency + in-page modals will push this straight into `9+/10`. |

---

## Bugs Found Live (with Evidence)
1. **`[P0]` `CodeBridge` Read-Only Filesystem (`errno = 30`):**
   - `file.create` attempted `/projects/retest-counter/README.md` instead of `${storage.appRootPath}/projects/retest-counter/README.md`.
   - **Fix applied:** Resolve relative `activeProject.path` against `storageControllerProvider.valueOrNull?.appRootPath` in `pc_mode_controller.dart`.
2. **`[P0]` View-Only Unlock Stuck Over WS:**
   - Unchecking `#view-only-toggle` over WS failed to flip `effectiveViewOnly` back to `false`, whereas HTTP `POST /api/command` succeeded instantly.
   - **Fix applied:** Route `#view-only-toggle` through atomic HTTP `POST /api/command` with automatic UI rollback if locked by phone.
3. **`[P1]` Duplicate Chat Bubbles on Reload:**
   - `/api/state` had 2 messages, DOM rendered 5 due to un-deduplicated replay.
   - **Fix applied:** Added `renderedMsgIds` `Set` deduplication in `assets/web_remote/app.js`.
4. **`[P1]` Mode Pill / `<select>` Desync on Reload:**
   - Topbar chip showed `Goal` while `<select>` defaulted to `Build`.
   - **Fix applied:** Hydrate `#mode-select` & `#mode-pill` from `snap.chatMode` on load.
5. **`[P1]` Slow First-Turn `Ask` Response (`>30s`):**
   - Likely caused by a slow/rate-limited free-tier key or tool-schema overhead on simple `Ask` turns; needs tighter `LlmRouter` per-request timeout (`8–12s`) before failover to the next pre-warmed healthy key.
6. **`[P2]` Minor UI Polish:**
   - Added `gap: 5px` inside `#wifi-chip`, `#presence-chip`, `#away-badge`.
   - Added `code` SVG icon to Settings card `7. Config Editor (config.json)`.

---

## Real-World Gaps & How to Level Up to `10/10`
1. **Replace native `prompt()` dialogs** (`New project`, `New goal`, `New file`, `Rename`, `Delete`) with clean in-page glassmorphic modals.
2. **Add Chat Empty-State Starter Prompts** (e.g., `"Explain this project"`, `"Create a counter app"`, `"Fix lint errors"`) so a fresh chat feels welcoming.
3. **Add Faster Failover Timeout (`10s` first-token)** in `LlmRouter` so a sluggish free-tier provider never stalls `Ask`/`Plan` for `>30s`.
4. **Upgrade Offline Editor & Terminal** with lightweight syntax highlighting / `Ctrl+K` inline edit modal and ANSI color support.
5. **Complete Sub-Tabs in Web Remote Settings** for Hooks CRUD, Skills CRUD, `LEARNINGS.md` Memory viewer, Diagnostics zip download, and Codebase Index stats.
6. **Add `autocomplete="username"`** on `/pair` page input to clear the last remaining verbose browser console hint.
