# DoDroide Web Version (PC Mode) — Full-System QA, Quality Analysis & Improvement Report

**Report Date:** 2026-12-29  
**Target:** `com.dodroide.app` v1.0.0 (`versionCode=1`) — PC Mode Web Remote UI (`http://192.168.68.122:8718`)  
**Test Device:** Real phone — OPPO `CPH2365` (Android 13, SDK 33), USB ADB `-s 35de595c`  
**App Source Modified:** **NONE** (strict read-only QA audit)  
**GitHub PAT / Remote CI Scope:** Intentionally excluded per user instruction (explicitly recorded as `SKIP` with reason below)  
**Evidence Root:** `qa/e2e/evidence/` (59 captured files, **0 leaked secrets**)

---

## 1. Executive Summary

**Overall Verdict: FAIL (Not Ready for Daily PC-Driven Agentic Coding Yet)**  
PC Mode pairs quickly, serves cleanly with zero secret leaks, and keeps `Ask`/`Plan`/`web_fetch`/basic `Code` CRUD working. However, **4 critical P0 defects** currently block end-to-end PC-driven workflows: (1) a **global `_serialChain` deadlock** whenever `Build` mode hits a **phone-only approval prompt** (even freezing `Stop`, `Terminal`, `Code`, and `Settings`), (2) **`goal.start` crashes on real Android** with `Read-only file system (errno = 30)` and the UI silently swallows the error, (3) **simultaneous editing silently overwrites** newer phone edits with zero conflict warning, and (4) **the agent stopped prematurely** after writing only `requirements.txt` (`6` bytes) with an empty `"\n\n"` reply and logged `runCompleted`.

**Top 5 Fixes (Highest Impact First):**
1. **Decouple `CommandDispatcher._serialChain` + mirror `chat` approvals to Web UI** (never await full `sendMessage()` inside `_serialChain`; expose `chat.approve` + `pendingApproval` in `/api/state` and surface real WS command errors instead of optimistic `{ ok: true }`).
2. **Fix `goal.start` storage path resolution (`errno = 30`)** — resolve project/goal dirs under app storage root, never bare relative `'projects'`.
3. **Add optimistic version/mtime/SHA-256 check on `CodeBridge.saveFile`** — block silent overwrites and show a 3-way conflict banner/dialog.
4. **Catch `FileSystemException`/`PathNotFoundException` in `BuiltinTools._readFile`** and return `"Error: File not found: <path>"` to the LLM instead of crashing the turn (and return HTTP `404` from `/api/files/read` instead of `500`).
5. **Fix mobile `375px` layout, real terminal/editor parity, and missing Python/Git guidance** — replace fixed `height: 52px` `.topbar`, fix `OfflineTerminal` prompt duplication/garbling and default `cwd`, fix `warmup` marking HTTP `404` as `healthy: true`, and wire the 23 unregistered `RemoteActions`.

---

## 2. Environment & Device Info (Phase 0 — Verbatim ADB Capture)

Raw evidence: [`qa/e2e/evidence/phase-00/device_info.txt`](evidence/phase-00/device_info.txt), [`config_and_sessions.txt`](evidence/phase-00/config_and_sessions.txt), [`meminfo_baseline.txt`](evidence/phase-00/meminfo_baseline.txt), [`logcat_baseline.txt`](evidence/phase-00/logcat_baseline.txt), [`phone_screen.png`](evidence/phase-00/phone_screen.png).

| Command / Field | Exact Output / Value |
| :--- | :--- |
| `adb devices -l` | `35de595c device product:CPH2365 model:CPH2365 device:OP4F11L1 transport_id:2` (+ wireless TLS duplicate `adb-35de595c-5ek01c._adb-tls-connect._tcp`; pinned all ADB calls to `-s 35de595c`) |
| `ro.product.model` | `CPH2365` |
| `ro.product.manufacturer` | `OPPO` |
| `ro.build.version.release` | `13` |
| `ro.build.version.sdk` | `33` |
| Real phone vs emulator | **Real phone** (`ro.kernel.qemu` empty, `ro.hardware=qcom`, `ro.product.brand=OPPO`) |
| `dumpsys battery` (start) | `status: 2` (Charging), `level: 95`, `temperature: 304` (`30.4°C`) |
| `/proc/meminfo` (head -3) | `MemTotal: 7824536 kB`, `MemFree: 84336 kB`, `MemAvailable: 2887196 kB` |
| `df -h /data` (tail -1) | `/dev/block/dm-59 108G  71G   37G  66% /data/user/0` |
| `ip addr show wlan0` | `inet 192.168.68.122/24 brd 192.168.68.255 scope global dynamic wlan0` |
| `pm list packages \| grep -i dodroide` | `package:com.dodroide.app` |
| `dumpsys package com.dodroide.app` | `versionCode=1 minSdk=26 targetSdk=35`, `versionName=1.0.0` |
| Permissions | `POST_NOTIFICATIONS: granted=true`, `WAKE_LOCK: granted=true`, `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS: granted=true`, `RECORD_AUDIO: granted=false` |
| Running Foreground Services | `com.dodroide.app/.service.PcModeService` (`id=1003`, channel `dodroide_pc_mode`), `com.dodroide.app/.service.EngineForegroundService` (`id=1001`, channel `dodroide_running`) |
| Active PC Mode Port | **`8718`** (`http://192.168.68.122:8718` → `HTTP 200`). **Mismatch vs prompt expectation `8899`** (`curl :8899` → refused; internal engine loopback on `127.0.0.1:4096`, remote `:4096` refused) |
| App Version in Code / `pubspec.yaml` | `1.0.0+1` (`versionName=1.0.0`, `versionCode=1`). *Note: No "About" screen found in Web UI.* |
| Baseline Storage Root | `/sdcard/Android/data/com.dodroide.app/files/DoDroide` (`129K` total; 1 pre-existing project: `retest-counter`; `config.json` erroneously says `/storage/emulated/0/DoDroide`) |
| On-Device Tooling (`which`) | `/system/bin/sh` only — **`python`, `python3`, `pytest`, `git` all missing; `/data/data/com.termux/files/usr/bin: No such file or directory`** |
| Host Tooling (Windows) | `adb.exe` available; `gh` CLI not installed; `python` not installed (Windows Store alias only) |
| Existing Config & Sessions | `config.json` (1212B, `configVersion: 1`), `permissions.json` (647B, `preset: askRisky`), `router.json` (511B), `key_pool.json` (361 lines, 0 raw `sk-`/`gsk_`/`AIza`/`ghp_`/`Bearer ` regex matches), `logs/` empty |
| Baseline Memory (`com.dodroide.app`) | `TOTAL PSS: 381518 KB` (`372.6 MB`), `TOTAL RSS: 425016 KB`, `Native Heap: 28724 KB`, `Dalvik Heap: 2052 KB`, `Graphics: 64624 KB` |

---

## 3. Pre-Flight Checklist Results

| # | Check | Status | Evidence |
| :--- | :--- | :---: | :--- |
| 1 | DoDroide installed, opened, API key configured, notifications allowed | **PASS** | `com.dodroide.app` v1.0.0 installed; `POST_NOTIFICATIONS: granted=true`; `APIs: 13/22 OK · 442ms` (`phase-00/device_info.txt`) |
| 2 | PC Mode server turned ON from the app | **PASS** | `PcModeService` foreground (`id=1003`); phone UI displays `Running` + `http://192.168.68.122:8718` + code `756570` (`phase-00/phone_screen.png`) |
| 3 | `curl -s http://<phone-ip>:8718` returns web UI / pairing page *(prompt expected `8899`)* | **PASS (Port Diff)** | `:8718` → `HTTP 200` (`DoDroide — Pair PC Mode`, 73–129ms). `:8899` → connection refused (`phase-00/device_info.txt`) |
| 4 | Chrome browser control available | **PASS** | Browser subagent connected via Chrome DevTools MCP (`phase-01/01_pair_initial.png`) |
| 5 | GitHub PAT (`repo` + `workflow`) for `dodroide-qa-tasky` | **SKIP** | Explicitly excluded per user request (`"pat ta ekhn bad rakho"`); remote push/Actions CI skipped, local GitHub tab UI still tested |
| 6 | On-device Python/pytest/git runtime | **FAIL (Env Gap)** | Not present on device (`which python python3 pytest git sh` → `/system/bin/sh` only); blocks native Tasky acceptance matrix execution |

---

## 4. Phase-by-Phase Log (All 17 Phases)

| Phase | Name | Duration (approx) | Verdict | Key Result & Evidence |
| :--- | :--- | :---: | :---: | :--- |
| **0** | Device & environment capture | ~1m 30s | **PASS** | OPPO `CPH2365` captured; port `8718` (not `8899`); no Python/Git/Termux on phone. [`device_info.txt`](evidence/phase-00/device_info.txt), [`phone_screen.png`](evidence/phase-00/phone_screen.png) |
| **1** | Server start & pairing | ~1m | **PASS** | Pair page `loadEventEnd: 197ms`; wrong code `000000` → HTTP `401` (`Invalid Pairing Code (3 attempt(s) remaining).`); valid `756570` → `200`, `loadEventEnd: 355ms`, survived hard reload (`dodroide_token` cookie). Anomaly: input displayed `paring` after wrong submit. [`01_pair_initial.png`](evidence/phase-01/01_pair_initial.png), [`02_pair_wrong_code.png`](evidence/phase-01/02_pair_wrong_code.png), [`03_pair_success_landing.png`](evidence/phase-01/03_pair_success_landing.png) |
| **2** | Web UI navigation map | ~3m 30s | **PARTIAL** | All 9 desktop tabs & 7 settings cards mapped cleanly (0 console errors). **CRITICAL mobile `375×812` overlap** (fixed `52px` `.topbar` overlaps `<nav>`, composer pushed below fold). Empty `#usage-tier-bar`; fake `xterm.js` & `codemirror.js`. [`phase-02/`](evidence/phase-02/) (14 screenshots) |
| **3** | Build Tasky (Normal/`Build` mode) | ~18m | **FAIL** | Agent called `list_dir` → `run_command` (NOT answer-only), then **stalled >15m on phone-only approval (`id=2003`)**, causing **global `_serialChain` deadlock** across ALL Web UI commands. After ADB tap `Approve`, agent wrote **only `requirements.txt` (6B)** and logged `runCompleted` with `m_8 = "\n\n"`. On-device acceptance matrix **FAIL** (`python`/`pytest`/`git` missing, exit `127`). [`session_default.jsonl`](evidence/phase-03/session_default.jsonl), [`13_phone_chat_tab.png`](evidence/phase-03/13_phone_chat_tab.png), [`15_chat_after_flush.png`](evidence/phase-03/15_chat_after_flush.png), [`16_terminal_flushed.png`](evidence/phase-03/16_terminal_flushed.png) |
| **4** | Tool-by-tool verification | ~6m | **PARTIAL** | `list_dir`, `read_file` (happy path), `search_files`, `write_file`, `web_fetch` (HTTPS + HTTP refusal) work. **`read_file` missing file crashes agent turn** (`PathNotFoundException`). No `/` or `@` popups in Web UI. `terminal` garbles mksh echoes. 23/67 `RemoteActions` unwired. [`02_code_diff_preview.png`](evidence/phase-04/02_code_diff_preview.png), [`03_read_file_missing_crash.png`](evidence/phase-04/03_read_file_missing_crash.png) |
| **5** | Mode matrix | ~5m | **PARTIAL** | `Ask` **PASS**; `Plan` **PARTIAL** (created `active_plan.json`, truncated chat reply at 3722 chars); `View-only` **PASS** (`403`, checkbox UI bounce); **`Goal` Mode FAIL (P0 `errno = 30`)**; `/compact` **PASS** (`41→8` msgs, naive truncation); FIM **FAIL** (unimplemented). [`phase-05/`](evidence/phase-05/) (5 screenshots) |
| **6** | Quality study (A / B / C) | ~3m | **PARTIAL** | **A:** 9.5/10, **B:** 5.5/10 (critical `--all` bug), **C:** 9.0/10 (recovered after `/compact`). Saved verbatim: [`checkpoint_a.py`](evidence/phase-06/checkpoint_a.py), [`checkpoint_b.py`](evidence/phase-06/checkpoint_b.py), [`checkpoint_c.py`](evidence/phase-06/checkpoint_c.py) |
| **7** | FIM (Tab autocomplete) | ~1m | **FAIL** | Toggle exists in Settings Card 4 (`editor.fimEnabled`), **zero implementation** in `vendor/codemirror.js` or `app.js` — `Tab` strictly inserts 2 spaces. |
| **8** | Git + CI round-trip | ~1m | **SKIP / PARTIAL** | **Local git:** `git` binary absent (`exit 127`). **GitHub tab UI:** checked without PAT (`Not connected — configure GitHub on phone.`); buttons fire silently when deadlocked and emit no feedback without PAT. **Remote push / Actions CI:** **`SKIP` (GitHub PAT excluded per user instruction).** [`01_github_no_pat_deadlocked.png`](evidence/phase-08/01_github_no_pat_deadlocked.png) |
| **9** | Safety features | ~2m | **PARTIAL** | `Delete` confirmation (`"NO"` blocked, `"DELETE"` succeeded) **PASS**; `View-only` `403` **PASS**; unauth `401` **PASS**; path traversal blocked (`500` instead of `403`). **Dangerous cmd / DiffGate / Cost guardrail / Rollback UI:** blocked/unreachable on Web UI (`diffgate.resolve`, `guard.resolve`, `checkpoint.rollback`, `cost.raise_cap` unwired; `goal.start` crashed `errno = 30`; chat approvals phone-only). Snapshot record verified on disk (`snap_1798520003722881.json`). |
| **10** | RAG & memory (`LEARNINGS.md`) | ~2m | **FAIL** | `Ask` mode failed to recall `requirements.txt` or `sync_probe.md` (claimed repo was empty despite prior reads). `LEARNINGS.md` does not exist on disk. `index.rebuild` command is unwired; no Web UI index panel. |
| **11** | Sessions, notifications, battery/WakeLock | ~2m | **PARTIAL** | **Secret leak scan:** **PASS** (`0` matches across 5 endpoints + 58 evidence files). **Export `.md`/`.zip`:** fails with `No active goal to export.` (no chat session export); `/api/reports/nonexistent_goal.md` returns fabricated `200` report. **Notifications:** `dodroide_approval` (`id=2003`, importance 4) fires on phone. **Screen-off 60s:** server stayed `HTTP 200` throughout Doze (`100%`, `29.2→29.1°C`), though no `PARTIAL_WAKE_LOCK` held by DoDroide outside `GoalService`. [`wakelock_and_resources.txt`](evidence/phase-14/wakelock_and_resources.txt) |
| **12** | Parity sweep & sync tests | ~4m | **PARTIAL / P0 FAIL** | **Web → Phone:** **PASS** (`web-edit-v1` confirmed on phone). **Phone → Web:** **PASS (manual open only)** (`phone-edit-v2` loaded on click, no auto-refresh). **Simultaneous edit:** **P0 FAIL — silent overwrite** (`web-concurrent-v3` overwrote `phone-concurrent-v4` with zero warning). **i18n:** only **12/47** keys bound (`25.5%`). **23/67** `RemoteActions` unwired. [`01_bengali_i18n_partial.png`](evidence/phase-12/01_bengali_i18n_partial.png), [`02_silent_overwrite_save.png`](evidence/phase-12/02_silent_overwrite_save.png) |
| **13** | Information accuracy audit | ~2m | **FAIL** | **`cheapllm/deepseek-chat` HTTP `404` counted as `healthy: true`** (`13/22` vs real `12/22`); `pool 20` vs `22` probed vs `maskedKeysCount: 0`; `config.json` path mismatch; `Approvals` falsely said `All clear` during phone approval; `runCompleted` falsely claimed Tasky complete. |
| **14** | Performance & resources | ~3m | **PARTIAL** | TTFT consistent `7.9–11.5s`; step total `14.5–29.5s`; 0 ANRs/FATAL/OOM across ~43 min session; `TOTAL PSS` `381.5 MB → 278.6 MB` (`Native Heap +17.5 MB`); storage `129K → 193K` (`+64K`). **Wi-Fi 10s blip (`stopOnWifiChange=true` default):** `PcModeService` killed itself on `onLost()` and **did NOT restart** when Wi-Fi returned to same IP (`HTTP 000`). [`wifi_blip_test.txt`](evidence/phase-14/wifi_blip_test.txt), [`meminfo_after.txt`](evidence/phase-14/meminfo_after.txt) |
| **15** | UX / easeness evaluation | ~2m | **PARTIAL** | Simplicity Score: **4.5 / 10**. Measured click counts, 3 error-message probes, desktop/mobile visual defects, dead buttons on Browser Agent idle view. |
| **16** | Coverage audit | ~2m | **PASS** | Every single phone screen, settings section, web tab, mode, tool, and hardening feature accounted for (0 unexplained rows). |
| **17** | Bug catalog & suggestions | ~2m | **PASS** | 21 bugs ordered P0→P3 + prioritized FIX list + evidence-backed ADD list (Sections 13–14). |

### Tasky Acceptance Matrix (Phase 3 — Independent On-Device Verification)

> **Why all 11 CLI rows failed on-device:** (1) The agent stopped after writing only `requirements.txt` (never created `tasky.py`, `tasks.json`, `tests/test_tasky.py`, `README.md`, or `.github/workflows/ci.yml`), AND (2) the device has no `python`/`python3`/`pytest`/`git` binary installed (`exit 127`).

| Command | Expected | Actual (In-App Terminal) | Status |
| :--- | :--- | :--- | :---: |
| `python tasky.py add "Buy milk" --tag home` | `Added task 1: Buy milk [home]` | `/system/bin/sh: python: inaccessible or not found` (`exit 127`) | **FAIL** |
| `python tasky.py add "Ship app"` | `Added task 2: Ship app` | Not runnable (`python` missing + `tasky.py` not created) | **FAIL** |
| `python tasky.py add ""` | `error Title must not be empty`, exit 1 | Not runnable (`python` missing + `tasky.py` not created) | **FAIL** |
| `python tasky.py list` | open tasks w/ id, title, tag | Not runnable | **FAIL** |
| `python tasky.py list --tag home` | only matching tag | Not runnable | **FAIL** |
| `python tasky.py list --all` | includes done tasks | Not runnable | **FAIL** |
| `python tasky.py done 1` | `Task 1 marked done` | Not runnable | **FAIL** |
| `python tasky.py done 99` | `error Task 99 not found`, exit 1 | Not runnable | **FAIL** |
| `python tasky.py delete 2` | `Task 2 deleted` | Not runnable | **FAIL** |
| `python tasky.py search milk` | case-insensitive substring match | Not runnable | **FAIL** |
| re-run any command | `tasks.json` persists | Not runnable | **FAIL** |

---

## 5. Tool Verification Matrix (Phase 4)

| Tool / Capability | Called? | Correct Args? | Correct Result? | Error Handling? | Evidence |
| :--- | :---: | :---: | :---: | :---: | :--- |
| `list_dir` | YES | YES | YES (`[dir] .codingagent`, `[dir] skills`, `[file] AGENTS.md`) | N/A (not triggered) | `m_3` (`phase-03/session_default.jsonl`) |
| `read_file` | YES | YES | YES (`1: pytest` for `requirements.txt`, `AGENTS.md`, `sync_probe.md`) | **FAIL (P1):** missing file `missing_file_xyz.txt` threw unhandled `PathNotFoundException` and **crashed entire turn** (`m_27` stuck spinner) | `phase-04/03_read_file_missing_crash.png` |
| `write_file` | YES | YES | YES (`requirements.txt`, `6` chars) | Blocked by phone-only approval in `Build` mode (`askRisky`); no Web UI prompt | `phase-03/session_default.jsonl` |
| `edit_file` | NO | — | — | Not invoked (agent never reached edit stage on Tasky); not separately forced due to phone-only approval stall | `NOT TESTED (blocked by phone-only approval)` |
| `search_files` | YES | YES (`'pytest'`) | YES (`requirements.txt:1: pytest`) | N/A | `m_26` (`phase-04/03_read_file_missing_crash.png`) |
| `run_command` | YES | YES (`git --version 2>&1; git init 2>&1`) | YES (returned real `exit 127` output) | Approval prompt **phone-only** + **deadlocks entire `_serialChain`** | `phase-03/13_phone_chat_tab.png`, `15_chat_after_flush.png` |
| `web_fetch` | YES | YES | YES (`https://example.com` returned real HTML; extracted `Example Domain`) | **PASS:** `http://example.com` cleanly returned `Error: only HTTPS URLs are permitted.` to LLM without crashing | `m_35`–`m_39` (Batch 3) |
| `web_search` | NO | — | — | Requires Tavily/Exa/Firecrawl/Linkup search API key (not configured) | `NOT TESTED (no search API key)` |
| `browser_*` (7 tools) | NO | — | — | Not triggered in Tasky; Web UI `Browser Agent` idle buttons (`Pause`/`Save APIs`) give zero feedback | `phase-02/05_browser_agent.png` |
| Git status / commit / push | NO | — | — | `git` binary missing on phone (`exit 127`); GitHub PAT excluded per user | `phase-03/16_terminal_flushed.png`, `phase-08/` |
| RAG query / index | NO | — | — | `index.rebuild` unwired; `Ask` mode injects zero file/RAG context (claimed repo empty) | `m_32` (Batch 3) |
| `@`-mention resolution | NO | — | — | **Not implemented** in Web UI (`#chat-input` shows zero popup on `@`) | Batch 2 check #6 |
| `/` slash commands | YES (`/compact`) | YES | **PASS** (`41→8` msgs, `~3169→~1291` tokens in `6.47s`), naive truncation | **No popup picker** in Web UI on `/` | `phase-06/03_compact_result.png` |
| Checkpoint / rollback | Disk YES / Web NO | — | Snapshot written on disk (`snap_1798520003722881.json`) | `checkpoint.rollback` **unwired** in `PcModeController`; no Web UI screen | `phase-03/` disk dump |
| Session export | Partial | — | `Export .md`/`.zip` show `No active goal to export.` (no chat export); `/api/reports/nonexistent_goal.md` returns fabricated `200` | `nonexistent_goal.zip` → `404` | `phase-11/01_logs_export_no_goal.png` |

---

## 6. Mode Matrix (Phase 5)

| Mode | Entry Steps | Behavior (Tools vs Text) | Reached Goal? | Self-Stop / Notes | Time |
| :--- | :--- | :--- | :---: | :--- | :---: |
| **Ask (Chat, no project tools)** | Mode dropdown → `Ask` | Refused fake file edits cleanly; used `web_fetch` when asked | **YES** | Clean self-stop. **Failed RAG/history recall** (`m_32`). | TTFT `8.3–11.5s`, total `14.6–18.1s` |
| **Plan (Read-only)** | Mode dropdown → `Plan` | Read-only tools only (`read_file`, `list_dir`); wrote `.codingagent/artifacts/active_plan.json` (4,494B) with 4 phases / 18 tasks | **PARTIAL** | Assistant chat text **truncated mid-stream at `3,722` chars** (`### Phase 2: `). | TTFT `8.3s`, total `29.5s` |
| **Build (Agent, step approvals)** | Mode dropdown → `Build` (`askRisky` default) | Called `list_dir`, `run_command`, `write_file` | **NO** | **P0 phone-only approval + `_serialChain` deadlock**; after manual phone tap, prematurely logged `runCompleted` with only `requirements.txt` & `m_8 = "\n\n"`. | `15m+` blocked; `14s` after tap |
| **Build (auto-approve / unattended)** | Settings Card 2 `Unattended Mode` | Not re-run for mutating `write_file` because `permissions.json` remained `askRisky` (never modified app config silently) | `SKIP` | Note: `Unattended Mode` checkbox applies to Goal Mode, not `permissions.json` chat preset. | — |
| **Goal Mode (V1/V2)** | Mode dropdown → `Goal` (note: **only 1 unified `Goal` option exists**; no separate V1 vs V2 selector in Web UI or Settings) | `goal.start` called | **NO (P0)** | Crashed immediately with `HTTP 400` `FileSystemException: Creation failed, path = 'projects' (OS Error: Read-only file system, errno = 30)`. Silently swallowed in Web UI (`toast: null`). **0 steps, 0 goalId.** | Instant fail |
| **FIM / Tab Autocomplete** | Settings Card 4 toggle | None in Web UI | **NO** | Unimplemented in `vendor/codemirror.js` & `app.js` (`Tab` = 2 spaces). | — |
| **Auto-Compaction (`/compact`)** | Type `/compact` in Chat | Compressed `41→8` msgs (`~3169→~1291` tokens) | **YES** | Manual `/compact` works; auto-80% threshold not hit naturally (`393/96k` tokens on phone). Naive `<compacted_context>` truncation kept orphaned `"\n\n"`. | `6.47s` |
| **Quality Loop (Lint/Test auto-fix)** | `.dodroide/quality.json` | No Web UI control; `quality.action` unwired | **NO / NOT TESTED** | Blocked by `goal.start` P0 crash + missing `python`/`pytest` on device. | — |
| **Diff Review Gate (`DiffGate`)** | Settings Card 3 threshold (`200`) | Manual `Preview diff` works (`POST /api/files/diff`); automatic agent `DiffGate` has **no Web UI card** and `diffgate.resolve` is unwired | **PARTIAL** | Setting syncs, runtime UI missing on web. | `<1s` diff preview |
| **View-Only Mode** | Topbar `#view-only-toggle` | Blocks mutating `POST /api/command` with **`HTTP 403`** | **YES** | Checkbox visually bounced back to unchecked even while server enforced `effectiveViewOnly: true`. | Instant |
| **PC Mode (Web Remote)** | Phone toggle `Enable PC Mode` | Full LAN remote over HTTP + `/ws` | **PARTIAL** | Major gaps: chat approvals, deadlock, `Goal` crash, silent overwrite, fake xterm/CM, 23 unwired actions, mobile overlap. | — |

---

## 7. Quality Study: 3-Checkpoint Comparison & Degradation Analysis (Phase 6)

All 3 prompts executed **in one continuous `Ask`-mode session** against the same model router (`inferbase · auto` / `freellm` pool). Verbatim files saved at [`checkpoint_a.py`](evidence/phase-06/checkpoint_a.py), [`checkpoint_b.py`](evidence/phase-06/checkpoint_b.py), [`checkpoint_c.py`](evidence/phase-06/checkpoint_c.py). *(Note: host Python not installed — scored by rigorous manual static review.)*

| Checkpoint | Session Position | Task | TTFT / Total | Correctness | Completeness | Readability | Instruction-Following | Avg | Defects Found |
| :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| **A (Fresh)** | Start (`m_29`–`m_30`, 0 prior Ask code) | `load_tasks_safe` + atomic `save_tasks_safe` | `8.30s` / `16.84s` | **9** | **10** | **9** | **10** | **9.5/10** | Unused `import sys`; `isinstance(id, int)` allows `bool` (`True`/`False`) in Python. |
| **B (Mid-Session)** | Long noisy context (`m_40`–`m_41`, ~40 msgs incl. crashed turn, truncated plan, HTML dump) | `parse_filter_query(args)` CLI filter parser | `7.94s` / `14.84s` | **3** | **6** | **7** | **6** | **5.5/10** | **CRITICAL logic bug:** `result["status"]` defaults to `"open"`, and `if arg == "--all": if result["status"] == "open": raise ValueError(...)` → **`--all` ALWAYS crashes!** Also ignores single-dash unknown flags (`-x`), renames param to `raw_args`, leaves unused `argparse`/`sys` imports. |
| **C (Post-`/compact`)** | Immediately after `/compact` (`41→8` msgs, `~3169→~1291` tokens, `m_50`–`m_51`) | `export_tasks_csv(tasks)` RFC-4180 + formula neutralization | `8.05s` / `14.48s` | **9** | **9** | **9** | **9** | **9.0/10** | `task["id"]` not passed through `_sanitise(...)` (string IDs starting with `=` unescaped); `isinstance(id_val, (int, str))` accepts `bool`. |

### Root-Cause Analysis: Why Quality Dropped A → B and Recovered B → C
1. **Context Pollution (Primary Cause):** Between A and B, the session accumulated an empty assistant reply (`m_8 = "\n\n"`), a `3,722`-char **truncated** Plan response (`m_22`), a raw Dart **`PathNotFoundException` stack crash** (`m_28`), and full raw `https://example.com` **HTML** (`m_35`). Right after that clutter, the model failed simple boolean state tracking (`status` default vs explicit `--open` flag) — a textbook attention-dilution regression.
2. **Immediate Recovery After `/compact`:** Running `/compact` stripped ~59% of tokens (`3,169 → 1,291`), dropping the HTML dump and crashed tool outputs, and quality jumped immediately from **5.5/10 → 9.0/10** at virtually identical latency (`14.48s` vs `14.84s`).
3. **Router Opacity:** The Web UI never exposes *which* model/provider answered each checkpoint (unlike the phone UI, which showed `inferbase · auto`), so fallback model variance across `13/22` healthy endpoints cannot be ruled out either.
4. **Harness Fixes:** (a) Auto-strip raw HTML/large tool dumps after 2 turns, (b) drop empty `"\n\n"` messages and orphan replies during `/compact`, (c) summarize semantics instead of naive `<compacted_context>` substring truncation, and (d) display active `provider · model` on every Web UI assistant message.

---

## 8. Feature / Parity Checklist (Phase 12 — Phone vs Web UI)

| Phone Screen / Option | Web UI Status | Notes & Evidence |
| :--- | :---: | :--- |
| Projects list / create / switch | **REACHABLE** | Works cleanly (`+ New project`, switch active). |
| Project rename / delete | **MISSING-on-web** | `projects.rename` & `projects.delete` **unwired** in `PcModeController`. |
| Chat + Modes (`Plan`/`Ask`/`Build`/`Goal`) | **BROKEN-on-web** | `Build` approvals phone-only + deadlock; `Goal` crashes `errno = 30`; no `provider · model` or `339/96k` context meter; no `/` or `@` popups; `<input type="text">` strips newlines! |
| Voice Planner / Dictation (`/voice-planner`) | **MISSING-on-web** | Mic button only shows static toast; `voice.turn`/`voice.dictate` unwired. |
| Code Editor / Tree / Diff Preview / Save | **PARTIAL** | CRUD + upload + `Preview diff` work; **no conflict check (silent overwrite)**; fake `<textarea>` (no syntax highlighting, no FIM). |
| Automatic `DiffGate` Review UI | **MISSING-on-web** | Only threshold field exists; `diffgate.resolve` unwired. |
| Terminal (PTY bridge) | **BROKEN-on-web** | Fake `<pre>`+`<input>` (strips ANSI); duplicated prompt; garbles mksh `\r`/`\b`; starts in `/data/user/0/...` instead of project dir; no Python/Git. |
| Browser Agent live view | **PARTIAL** | Idle view renders; `browser.click`/`type` unwired; idle buttons clickable with zero feedback. |
| GitHub tab / PRs / CI detail | **PARTIAL** | Tab exists, status bar + buttons; no branch switcher, commit input, PR detail/diff, or CI log tail. |
| Goal Activity / Summary / Log Viewer / Checkpoints | **MISSING-on-web** | No dedicated screens; `goal.start` broken; `checkpoint.rollback` unwired. |
| Guard Card (dangerous/destructive) | **MISSING-on-web** | `guard.resolve` unwired; chat approvals phone-only. |
| Cost Dashboard / Spend Meter / Usage | **MISSING-on-web** | `#usage-tier-bar` empty; no per-goal/daily spend meter; `cost.raise_cap` unwired. |
| Settings 1: General & Appearance | **REACHABLE** | Theme + Language sync (i18n only binds 12/47 keys). |
| Settings 2: Autopilot Limits | **PARTIAL** | Missing `maxRetries` & `tokenBudget`. |
| Settings 3: Power, DiffGate & Cost | **PARTIAL** | Missing `pauseOnBatterySaver` & `autoApplyTimeoutMin`. |
| Settings 4: Notifications, Voice, Memory, Editor | **PARTIAL** | Missing `quietStartHour`/`EndHour`, `voice.language`/`model`, `fontSize`/`tabSize`/`wordWrap`. |
| Settings 5: Models & Routing v2 | **PARTIAL** | Shows masked providers + write-only add key; `router.update_route` unwired; no health re-probe per provider; `maskedKeysCount: 0`. |
| Settings 6: PC Mode Sessions | **PARTIAL** | Lists sessions, `New code`, `Revoke all`, `Stop server`; missing per-session revoke & per-session view-only toggle + `globalViewOnly`. |
| Settings 7: Raw Config Editor (`config.json`) | **REACHABLE** | Works; cramped `112px` textarea for `1104px` content. |
| Hooks Manager (`/settings/hooks`) | **MISSING-on-web** | `hooks.upsert`/`delete` unwired. |
| Skills Manager (`/settings/skills`) | **MISSING-on-web** | `skills.upsert`/`delete` unwired. |
| Agent Memory / `LEARNINGS.md` (`/settings/memory`) | **MISSING-on-web** | `memory.upsert`/`delete` unwired; no viewer. |
| Codebase Index / RAG Health | **MISSING-on-web** | `index.rebuild` unwired; no status card. |
| Diagnostics / Network Probe (`/settings/diagnostics`) | **MISSING-on-web** | Only basic log feed + topbar API pill. |
| Vault & Redaction (`/settings/security`) | **MISSING-on-web** | No Web UI screen. |
| Backup & Restore (`/settings/backup`) | **MISSING-on-web** | No Web UI screen. |
| Battery / OEM Guide (`/settings/oem-guide`) | **MISSING-on-web** | No Web UI screen. |
| Performance Mode (`/settings/performance`) | **MISSING-on-web** | No Web UI screen. |
| App Lock (`/lock`) / Setup Wizard (`/setup`) / Health Check (`/settings/health`) | **MISSING-on-web** | Phone-only (`security.biometric` intentionally returns `needsPhoneConfirmation`). |
| Storage Status / Repo Health (`/storage`) | **MISSING-on-web** | No Web UI screen. |
| Plan View (`/plan`) & Tasks Board (`/tasks`) | **MISSING-on-web** | `active_plan.json` persisted on disk, never rendered on web. |
| Session Export (`.md` / `.zip`) | **BROKEN-on-web** | Only works for active Goal (no chat export). |

**Sync Tests Summary:**
- **Web → Phone (`sync_probe.md`):** **PASS** (`web-edit-v1` verified immediately via ADB `cat`).
- **Phone → Web (`sync_probe.md`):** **PARTIAL** (`phone-edit-v2` visible after manual click; no live auto-refresh).
- **Simultaneous Edit (`web-concurrent-v3` vs `phone-concurrent-v4`):** **P0 FAIL — Silent Overwrite** (`02_silent_overwrite_save.png`).

---

## 9. Information Accuracy Audit (Phase 13)

| Displayed UI Value | Ground Truth (Independent Check) | Match? | Evidence |
| :--- | :--- | :---: | :--- |
| API Health Pill: `APIs: 13/22 OK · 442ms` | `cheapllm/deepseek-chat` returned **HTTP `404`** yet counted `healthy: true`. Real HTTP-200 count = **`12/22`**. | **FAIL** | Batch 4 `warmup` JSON dump |
| Models Card: `freellm · pool 20` | Warmup probed **`22`** endpoints; `maskedKeysCount: 0` in `/api/settings`; `key_pool.json` = 361 lines. | **FAIL** | `phase-02/10_settings_bottom.png`, Batch 4 |
| `Approvals` Tab: `All clear — No pending approvals` | Phone notification `id=2003` (`Approval required: run_command`) and phone Chat amber card were actively blocking! | **FAIL (P0)** | `phase-03/04_approvals_empty_during_stall.png`, `13_phone_chat_tab.png` |
| `config.json`: `"storage.root": "/storage/emulated/0/DoDroide"` | Actual app storage root is `/sdcard/Android/data/com.dodroide.app/files/DoDroide`. | **FAIL** | `phase-00/config_and_sessions.txt` |
| `session_default.jsonl`: `runCompleted — Completed` (step 4) | Only `requirements.txt` (6B) created; `tasky.py`, tests, `README.md`, `ci.yml` missing; `m_8 = "\n\n"`. | **FAIL (P0)** | `phase-03/session_default.jsonl`, `15_chat_after_flush.png` |
| `Ask` mode: *"The project is empty... only AGENTS.md exists"* | `requirements.txt` and `sync_probe.md` both existed and were read in `m_16`, `m_17`, `m_25`. | **FAIL** | Batch 3 `m_32` |
| `GET /api/reports/nonexistent_goal.md` → `200 OK` | Goal `nonexistent_goal` does not exist; fabricated `Status: unknown` report instead of `404`. | **FAIL** | Batch 3 |
| Battery `%` on Web UI | Not displayed anywhere on Web UI (`dumpsys battery`: `95% → 100%`). | **N/A (Missing)** | `phase-02/` |
| Active Repo Card: `tasky` | Matches `activeProjectId: "managed_tasky"` on disk. | **PASS** | `phase-03/01_projects_tasky_active.png` |
| `View-only` Checkbox (right after toggle ON) | Bounced visually to `checked: false` while server enforced `effectiveViewOnly: true` (`403`). | **FAIL** | Batch 2 check #2 |
| `presence`: `2 viewer(s)` | Matches phone topbar purple chip `2` (two live Chrome tabs connected). | **PASS** | `phase-03/12_phone_unblocked.png` |
| `git status` / `CI status` | Not displayed (`git` missing; PAT excluded). | **N/A** | `phase-02/06_github.png` |

---

## 10. Performance & Battery Metrics (Phase 14)

| Metric | Measurement | Notes |
| :--- | :--- | :--- |
| Pairing page load (`loadEventEnd`) | **`197 ms`** | Fast local LAN |
| Post-pair Web UI load (`loadEventEnd`) | **`355 ms`** | Fast zero-CDN bundle |
| API probe fastest latency | **`442 ms`** (`powertokens/auto`) | Median ~1.1s across healthy endpoints |
| TTFT (`Ask`/`Plan`/`Build` turns) | **`7.94s – 11.46s`** | Consistent ~8.3s on fresh/compact; ~10–11.5s on web_fetch/RAG turns |
| Total step wall time | **`14.48s – 29.49s`** | `/compact`: `6.47s` |
| Baseline Memory (`com.dodroide.app`) | `TOTAL PSS: 381,518 KB` (`372.6 MB`) | `Native Heap: 28,724 KB`, `Dalvik: 2,052 KB`, `Graphics: 64,624 KB` |
| Mid-Test Memory (screen-off) | `TOTAL PSS: 258,121 KB` (`252.1 MB`) | `Native Heap: 36,228 KB`, `Graphics: 4,692 KB` |
| Final Memory (~43m heavy session) | `TOTAL PSS: 278,592 KB` (`272.1 MB`) | **`Native Heap: 46,216 KB` (+17.5 MB growth)**, `Graphics: 6,172 KB` |
| Storage Growth (`DoDroide/`) | **`129 KB → 193 KB`** (`+64 KB`) | `tasky/` = `65 KB` (incl. `.codingagent`) |
| ANRs / Fatal Crashes / OOM (`logcat`) | **`0`** | Clean process stability (only startup jank: `activityStart delay 1263ms`, `Skipped 188 frames / 3121ms` in `logcat_baseline.txt`) |
| Screen-off 60s Survival (`Dozing`) | **`HTTP 200` at 0s (`87ms`), +30s (`283ms`), +60s (`253ms`)** | Foreground service kept server reachable; **no `PARTIAL_WAKE_LOCK` held by DoDroide** |
| Battery & Thermal (session start → end) | `95% / 30.4°C` → `100% / 29.1°C` (USB charging) | Zero thermal throttling |
| **10s Wi-Fi Blip (`stopOnWifiChange=true` default)** | **`PcModeService` stopped on `onLost()` & did NOT restart** | Wi-Fi returned to same IP `192.168.68.122`; **`HTTP after reconnect: 000`** (`wifi_blip_test.txt`). Session permanently lost until manual phone restart! |

*Note on 10+ min continuous run:* The total live PC Mode session lasted **~43 minutes** (`10:24 → 11:07`) including a 15-minute blocked run and multiple back-to-back LLM/WS/file operations with zero ANRs or WebSocket crashes (until the deliberate Wi-Fi blip test killed `PcModeService`).

---

## 11. UX / Easeness Evaluation (Phase 15)

### Common Flow Click Counts & Times
| Flow | Clicks | Approx Time | Friction Notes |
| :--- | :---: | :---: | :--- |
| New project (`tasky`) | `1` + native `prompt()` | `~3s` | Uses ugly browser `prompt()`, no validation hints |
| Send instruction (`Chat`) | `1` (or `Enter`) | `<1s` | Single-line `<input type="text">` strips `\n` pasted prompts! |
| Approve tool call (`Build` mode) | **Impossible on Web UI** | `∞` | Must walk to phone, unlock, switch to Chat tab or notification |
| Preview diff (`Code`) | `2` (open file + `Preview diff`) | `~1s` | Clean inline unified diff |
| Rollback checkpoint | **Unavailable on Web UI** | `∞` | No button or screen |
| Commit + Push | **Unavailable / broken** | `∞` | No commit msg box, no `git` binary |
| Export session (chat) | **Unavailable** | `∞` | `Export .md`/`.zip` only support active Goal |
| Change & save 1 setting | `2` (edit + `Save & Sync All`) | `~2s` | Spams all 16 settings into `settingsAudit` even if unchanged |

### Error Message Quality (3 Deliberate Errors)
1. **Bad shell command (`nonexistent_cmd_12345`):** `BAD_CMD_TEST` + `/system/bin/sh: nonexistent_cmd_12345: inaccessible or not found` (`exit 127`) — *Clear & accurate (once deadlock cleared).*
2. **Missing file (`GET /api/files/read?path=does_not_exist_999.py`):** **`HTTP 500`** `{"ok":false,"error":"Bad state: File not found: does_not_exist_999.py"}` — *Poor HTTP code & leaks Dart `StateError`; in agent `read_file`, crashes turn!*
3. **Invalid / unwired action (`POST /api/command`):** `nonexistent.action` → `HTTP 400` `"Unknown or disallowed action: nonexistent.action"`; `diffgate.resolve` → `HTTP 400` `"Handler not wired for action: diffgate.resolve"` — *Clear.*
4. **Wrong pairing code (`000000`):** `HTTP 401` `"Invalid Pairing Code (3 attempt(s) remaining)."` — *Clear & helpful!*

### Visual / Interaction Defects
- **Mobile `375×812` header overlap (`12_mobile_chat_375.png`):** Fixed `52px` `.topbar` overflows onto `<nav>`, obscuring & blocking `Chat`/`Projects`/`Settings` taps. Composer pushed below fold (`y: 811.6–866.4px`).
- **Tiny tap targets (mobile):** `#away-badge` (`21px` tall), `#view-only-toggle` (`13×13px`).
- **Cramped `config.json` textarea:** `112px` tall for `1104px` content.
- **No loading/error feedback on WS `sendCommand()`:** Always optimistic `{ ok: true }`.
- **Dead idle controls:** Browser Agent `Pause`/`Take over`/`Stop`/`Save APIs` clickable while idle with zero toast.
- **Empty `#usage-tier-bar`** and **duplicated `#logs-list` entries** after reload.
- **Accessibility:** Chrome verbose warning for missing `autocomplete` attribute on input.

**Overall Simplicity Score: `4.5 / 10`**  
*Desktop visual aesthetic (dark theme, status chips, clean pairing) feels modern at first glance, but silent failures, deadlocks, missing chat approvals, single-line chat input, fake terminal/editor, mobile breakage, and 23 unwired actions quickly force any real user back to the phone.*

---

## 12. Coverage Audit Table (Phase 16 — Zero Unexplained Rows)

| Feature / Option / Mode | Source | Tested Phase | Result / Reason |
| :--- | :--- | :---: | :--- |
| Pairing (valid, invalid, QR URL, refresh persistence) | Web UI / `PairingManager` | Phase 1 | **PASS** (anomaly: `paring` in input box) |
| Web UI desktop tabs (all 9) | `index.html` | Phase 2 | **PASS** (mapped & screenshotted) |
| Web UI mobile responsive (`375×812`) | `styles.css` | Phase 2 | **FAIL** (P1 header overlap + composer off-screen) |
| `Build` / `Fast` agent mode | `AgentMode.fast` | Phase 3 | **FAIL** (P0 phone-only approval deadlock + premature stop) |
| `Ask` mode | `AgentMode.ask` | Phase 5 | **PASS** (refused edits; RAG recall **FAIL**) |
| `Plan` mode + `active_plan.json` | `AgentMode.planning` | Phase 5 | **PARTIAL** (file saved; chat reply truncated) |
| `Goal` mode (V1/V2 unified) | `AgentMode.goal` | Phase 5 | **FAIL** (P0 `errno = 30` read-only FS crash) |
| Unattended / Auto-approve mode | Settings Card 2 | Phase 5 | **NOT TESTED** (kept `permissions.json` default `askRisky` intact; `Goal` mode crashed before running) |
| `read_file` (happy path + missing file) | `BuiltinTools` | Phase 4 | **PARTIAL** (happy PASS; missing file **P1 crash**) |
| `write_file` | `BuiltinTools` | Phase 3 | **PASS** (`requirements.txt` 6B written; approval phone-only) |
| `edit_file` | `BuiltinTools` | Phase 4 | **NOT TESTED** (blocked by `Build` phone-only approval stall) |
| `list_dir` | `BuiltinTools` | Phase 3 | **PASS** |
| `search_files` | `BuiltinTools` | Phase 4 | **PASS** (`requirements.txt:1: pytest`) |
| `run_command` | `BuiltinTools` | Phase 3 | **PASS (exec)** / **FAIL (env)** (`exit 127` for python/git) |
| `web_fetch` (HTTPS + HTTP refusal) | `BuiltinTools` | Phase 4 | **PASS** |
| `web_search` | `BuiltinTools` | Phase 4 | **NOT TESTED** (no Tavily/Exa/Firecrawl/Linkup API key configured) |
| `browser_open/snapshot/click/type/press_key/scroll/extract` | `BuiltinTools` | Phase 2/4 | **NOT TESTED** (Browser Agent idle; `click`/`type` unwired on web) |
| `/` slash commands (`/compact`) | `SlashCommandRegistry` | Phase 5/6 | **PASS** (`/compact` works; **no popup picker** in Web UI) |
| `@`-mention resolution | `MentionResolver` | Phase 4 | **FAIL** (no popup picker in Web UI) |
| FIM ghost text autocomplete | `editor.fimEnabled` | Phase 7 | **FAIL** (unimplemented in `vendor/codemirror.js`) |
| `Code` CRUD (`+File`, `Rename`, `Delete`, `Save`, `Preview diff`) | `CodeBridge` | Phase 4/12 | **PASS** (missing conflict detection!) |
| `Code` drag-drop / Upload | `CodeBridge` | Phase 2 | **NOT TESTED** (UI present; not separately exercised with binary upload) |
| `Terminal` (multi-shell, ANSI, CWD, commands) | `TerminalBridge` / `xterm.js` | Phase 2/3/4 | **FAIL** (duplicated prompt, garbled `\r`/`\b`, wrong CWD, no Python/Git) |
| `GitHub` tab UI (no PAT) | `github_controller` | Phase 8 | **PARTIAL** (deadlocked earlier; clean `Not connected` state) |
| `GitHub` remote push / PR / Actions CI round-trip | `CiRoundTripService` | Phase 8 | **SKIP** (GitHub PAT intentionally excluded per user instruction) |
| Local `git` (`init`, branch, commit) | Terminal / `git` | Phase 8 | **FAIL** (`git` binary missing on phone, `exit 127`) |
| Dangerous cmd confirmation + Deny/Approve | `GuardService` | Phase 9 | **NOT TESTED on Web** (`guard.resolve` unwired; phone-only dialog verified in Phase 3) |
| Cost guardrail (`perGoalCapUsd`, `dailyCapUsd`) | `CostGuardrail` | Phase 9/12 | **PARTIAL** (settings sync PASS; runtime enforcement blocked by `goal.start` `errno = 30` + `cost.raise_cap` unwired) |
| `DiffGate` automatic review | `DiffGate` | Phase 9 | **PARTIAL** (threshold syncs; `diffgate.resolve` unwired) |
| Checkpoint / rollback | `SnapshotManager` | Phase 4/9 | **PARTIAL** (JSON snapshot verified on disk; `checkpoint.rollback` unwired on web) |
| Codebase Index / RAG | `CodebaseIndexer` | Phase 10 | **FAIL** (`index.rebuild` unwired; `Ask` mode lacks RAG recall) |
| `LEARNINGS.md` / Agent Memory | `AgentMemoryScreen` | Phase 10 | **FAIL** (`LEARNINGS.md` absent; `memory.*` unwired) |
| Session export `.md` / `.zip` + secret scan | `SessionReport` | Phase 11 | **PARTIAL** (0 secret leaks; no chat export; fabricated `200` on nonexistent `.md`) |
| Notifications (`dodroide_approval`, quiet hours) | `NotificationPolicy` | Phase 11/12 | **PASS** (`id=2003` fired; quiet hours toggle syncs) |
| Battery / WakeLock / 60s screen-off | `BatteryPolicy` | Phase 11 | **PARTIAL** (server HTTP `200` during Doze; no `PARTIAL_WAKE_LOCK` held outside `GoalService`) |
| Bidirectional Sync (Web→Phone, Phone→Web, Simultaneous) | `CodeBridge` | Phase 12 | **Web→Phone PASS; Phone→Web MANUAL; Simultaneous P0 FAIL (silent overwrite)** |
| EN / বাংলা i18n toggle | `i18n.js` | Phase 12 | **PARTIAL** (12/47 keys bound) |
| `Settings` Cards 1–7 + `SettingsWrite` persistence | `SettingsSyncService` | Phase 2/12 | **PASS** (unchanged-key spam + duplicated logs on reload) |
| Hardening A (Step journal / WAL) | `StepJournal` | Phase 3 | **NOT TESTED** (`goal.start` crashed `errno = 30`; chat `default.jsonl` verified) |
| Hardening B (File conflict 3-way merge) | `FileVersionTracker` | Phase 12 | **FAIL** (not integrated into `CodeBridge.saveFile`; silent overwrite) |
| Hardening C (Vault & Redactor) | `Redactor` | Phase 11 | **PASS** (`0` leaks across all APIs & evidence) |
| Hardening D (Network durability / Wi-Fi blip) | `PcModeService` | Phase 14 | **FAIL** (`PcModeService` killed itself on 10s blip, did not restart) |
| Hardening E (Large repo / Storage guard) | `RepoStorageGuard` | Phase 0 | **NOT TESTED** (repo only `65 KB`; 37G free) |
| Hardening F (VPN interfaces: Tailscale/ZeroTier/WG) | `PcModeService` | Phase 0 | **NOT TESTED** (no VPN interface active on device) |
| Hardening G (Backup & restore bundle) | `BackupBundleService` | Phase 12 | **NOT TESTED** (phone-only; missing on Web UI) |
| Hardening H (Diagnostics & network probe) | `NetworkProbeService` | Phase 2/13 | **PARTIAL** (API warmup runs; HTTP `404` bug; full diagnostics missing on web) |
| Hardening I (CI round-trip) | `CiRoundTripService` | Phase 8 | **SKIP** (GitHub PAT excluded per user instruction) |
| Hardening J (Performance mode) | `DeviceProfileTier` | Phase 12 | **NOT TESTED** (phone-only; missing on Web UI) |
| Hardening K (Onboarding wizard) | `OnboardingState` | Phase 12 | **NOT TESTED** (phone-only; already completed) |
| Hardening L (Update guard) | `UpdateGuardService` | Phase 12 | **NOT TESTED** (phone-only; no pending update) |
| Unwired `RemoteActions` (23 of 67) | `CommandDispatcher` | Phase 12/15 | **FAIL** (`diffgate.resolve` confirmed `HTTP 400 Handler not wired`) |
| Security: unauth `401` + path traversal rejection | `PcModeServer` | Phase 11/15 | **PASS** (`401` unauth; traversal rejected, `500` instead of `403`) |

---

## 13. Bugs (Ordered by Severity: P0 → P3)

| ID | Sev | Phase | Repro Steps | Expected vs Actual | Evidence | Root-Cause Hypothesis | Suggested Fix (One Line) |
| :--- | :---: | :---: | :--- | :--- | :--- | :--- | :--- |
| **BUG-01** | **P0** | 3 | Send a `Build` prompt needing `run_command`/`write_file` from Web UI while `permissions.json` is `askRisky`, then try `Terminal`/`Code`/`Stop`. | Approval appears in Web UI `Approvals` tab; other controls remain responsive. **Actual:** Approval is phone-only (`id=2003`), Web UI shows `All clear`, and **ALL commands deadlock** until tapped on phone (flushing stale queued writes minutes later). | `phase-03/03_chat_stalled_running_cmd.png`, `04_approvals_empty_during_stall.png`, `13_phone_chat_tab.png`, `session_default.jsonl` | `chat.send` awaits full `sendMessage()` inside single global `CommandDispatcher._serialChain` (`command_dispatcher.dart:253`, `pc_mode_controller.dart:210`), and `chatController.pendingApproval` is never mirrored. | Return immediately from `chat.send` (fire-and-forget job), mirror `pendingApproval` over WS, and add `chat.approve` command. |
| **BUG-02** | **P0** | 5 | Switch to `Goal` mode and send a goal (or `POST /api/command` `goal.start`). | Goal starts and appears in `Projects & Goals`. **Actual:** `HTTP 400` `FileSystemException: Creation failed, path = 'projects' (Read-only file system, errno = 30)`; UI shows zero error. | `phase-05/04_goal_start_silent_fail.png`, `05_projects_no_goals.png`, Batch 3 | `GoalStore` / `GoalController` uses bare relative path `'projects'` instead of resolved app storage root; `app.js` ignores WS errors. | Resolve `GoalStore` root via `ProjectStorageResolver` / `getApplicationSupportDirectory()`. |
| **BUG-03** | **P0** | 12 | Open `sync_probe.md` in Web editor with `"web-concurrent-v3"`, edit file on phone to `"phone-concurrent-v4"`, click `Save` in Web UI. | Conflict warning or 3-way merge dialog. **Actual:** Toast `Saved sync_probe.md`; silently overwrote phone's newer edit. | `phase-12/02_silent_overwrite_save.png` | `CodeBridge.saveFile()` writes directly without checking `FileVersionTracker` mtime or SHA-256 `expectedHash`. | Pass `expectedHash` from editor open → return `HTTP 409` on mismatch with diff/merge dialog. |
| **BUG-04** | **P0** | 3 | Run Tasky build in `Build` mode; approve `run_command` and `write_file` (`requirements.txt`). | Agent creates all 6 files (`tasky.py`, tests, README, ci.yml). **Actual:** Wrote only `requirements.txt` (6B), emitted `m_8 = "\n\n"`, and logged `runCompleted` (`Completed`). | `phase-03/session_default.jsonl`, `15_chat_after_flush.png` | Loop treated empty assistant turn as final completion without checking task completion or non-empty output. | Guard `runCompleted` against empty responses; retry/prompt continuation or report incomplete failure honestly. |
| **BUG-05** | **P1** | 2 | Open Web UI at `375×812` mobile viewport (`Chat` or `Settings`). | Responsive stacked header + visible composer. **Actual:** Fixed `52px` `.topbar` overlaps `<nav>`, intercepting taps; Chat composer pushed below fold (`y: 811.6–866.4px`). | `phase-02/12_mobile_chat_375.png`, `13_mobile_settings_top_375.png`, `styles.css:76` | `.topbar` uses fixed `height: 52px` with `flex-wrap: wrap` children and no mobile media query. | Change `.topbar` to `min-height: 52px; height: auto` + responsive collapsible drawer/bottom bar and `100dvh` flex layout. |
| **BUG-06** | **P1** | 4 | Ask `Build` agent to `read_file` a nonexistent file (`missing_file_xyz.txt`). | Tool returns `"Error: File not found"` to LLM so turn continues. **Actual:** Unhandled `PathNotFoundException` crashes entire turn; `m_27` stuck on spinner. | `phase-04/03_read_file_missing_crash.png` | `BuiltinTools._readFile` does not catch `FileSystemException` / `PathNotFoundException`. | Wrap `readText` in `try/catch FileSystemException` and return `"Error: File not found: $path"`. |
| **BUG-07** | **P1** | 3/4 | Run `python`, `python3`, `pytest`, or `git` in in-app Terminal on phone without Termux. | Runtime available or clear setup guide. **Actual:** All fail `exit 127` (`inaccessible or not found`). | `phase-03/16_terminal_flushed.png` | No bundled Python/Git runtime and no onboarding warning/Termux detection banner. | Detect missing runtimes on startup and guide Termux/embedded setup (or bundle minimal git/python option). |
| **BUG-08** | **P1** | 12 | Check `RemoteActions.all` vs `PcModeController._dispatcher.register`. | All advertised actions wired. **Actual:** **23/67** unwired (`diffgate.resolve`, `guard.resolve`, `quality.action`, `checkpoint.rollback`, `cost.raise_cap`, `index.rebuild`, `projects.rename/delete`, `hooks/*`, `skills/*`, `memory/*`, `voice.*`, `router.update_route`, `browser.click/type`). | Batch 4 (`diffgate.resolve` → `400 Handler not wired`) | Backend handlers & Web UI panels were never completed after defining action constants. | Wire handlers systematically and gate UI buttons on advertised server capabilities. |
| **BUG-09** | **P1** | 10 | Ask `Ask` mode about `requirements.txt` and `sync_probe.md` after `Build`/`Plan` just read them. | Uses RAG/repo context or acknowledges limits accurately. **Actual:** Falsely claims *"The project is empty... only AGENTS.md exists."* | Batch 3 `m_32` | `Ask` mode drops prior tool results and injects no codebase index chunks. | Inject compact file-tree + BM25 RAG snippets into `Ask` mode system context. |
| **BUG-10** | **P1** | 14 | Toggle Wi-Fi off 10s then back on with default `stopOnWifiChange = true`. | Reconnects seamlessly on same SSID/IP (or auto-restarts). **Actual:** `PcModeService` kills itself on `onLost()` and stays dead (`HTTP 000`). | `phase-14/wifi_blip_test.txt` | `ConnectivityManager.NetworkCallback.onLost` calls `stopSelf()` immediately with zero grace timer. | Add 30s grace timer and auto-restart when reconnecting to the same SSID/IP. |
| **BUG-11** | **P1** | 5 | Run `Plan` mode prompt for Tasky. | Complete plan rendered in Chat. **Actual:** Chat reply truncated mid-stream at `3,722` chars (`### Phase 2: `), despite full `active_plan.json` saved on disk. | `phase-05/03_plan_mode_truncated.png` | Output token cap / SSE truncation cut off the visible reply. | Raise/continue truncated replies and render `active_plan.json` natively in a `Plan` panel. |
| **BUG-12** | **P1** | 13 | Inspect `/api/state` `warmup` results vs topbar chip. | Only `200 OK` counted healthy. **Actual:** `cheapllm/deepseek-chat` returned **HTTP `404`** yet marked `healthy: true` (`13/22` vs real `12/22`); `pool 20` vs `22` probed vs `maskedKeysCount: 0`. | Batch 4 `warmup` dump | Warmup likely treats any non-socket-error HTTP response as healthy. | Require `200 <= status < 300` for `healthy: true` and align pool counts across endpoints. |
| **BUG-13** | **P2** | 2/4 | Open `Terminal` tab and run long commands. | Real xterm, clean prompt, active project CWD. **Actual:** Fake `<pre>`+`<input>` strips ANSI, duplicates initial prompt, garbles mksh `\r`/`\b`, starts in `/data/user/0/.../files`. | `phase-02/04_terminal.png`, `phase-03/16_terminal_flushed.png`, `vendor/xterm.js` | `app.js` writes `recent` + WS backfill twice; `OfflineTerminal` lacks ANSI/CR cursor emulation; PTY doesn't `cd` to project root. | Dedupe backfill by chunk seq, ship real `xterm.js` bundle offline, and `cd` new shells to active project path. |
| **BUG-14** | **P2** | 7 | Enable `FIM ghost text autocomplete` and press `Tab` in `Code` tab. | Inline ghost text accepted via `Tab`. **Actual:** Always inserts 2 spaces; zero JS handler exists. | `vendor/codemirror.js` | `OfflineCodeEditor` is a 53-line plain `<textarea>`. | Either implement `/api/fim` + ghost overlay or label setting `"Phone editor only"`. |
| **BUG-15** | **P2** | 4 | Type `/` or `@` in Web UI `#chat-input`. | Slash command & `@`-mention pickers open (as placeholder promises). **Actual:** No popup rendered; `<input type="text">` strips pasted newlines. | Batch 2 check #6 | Pickers not implemented in `app.js`; `<input>` used instead of `<textarea>`. | Switch composer to auto-growing `<textarea>` and add `/` + `@` autocomplete popups. |
| **BUG-16** | **P2** | 3/5 | Any WS `sendCommand()` that fails or hangs on phone. | Clear error toast + timeout. **Actual:** `app.js` returns optimistic `{ ok: true }` with zero correlation ID, timeout, or pending indicator. | `assets/web_remote/app.js` | Fire-and-forget `ws.send` with no `reqId` ack promise map. | Attach `reqId`, track pending acks with timeout, and show server error toasts. |
| **BUG-17** | **P2** | 4/15 | `GET /api/files/read?path=does_not_exist_999.py` or `../../app/key_pool.json`. | HTTP `404` (missing) / `403` (traversal) with clean message. **Actual:** `HTTP 500` leaking Dart `Bad state: ...`. | Batch 2 #1, Batch 4 #3 | `pc_mode_server.dart` generic `catch (e)` maps `StateError` to `500`. | Return typed `404`/`403`/`400` responses without Dart stack/class prefixes. |
| **BUG-18** | **P2** | 11 | Click `Export .md`/`.zip` with no Goal; probe `GET /api/reports/nonexistent_goal.md`. | Export chat session or return `404`. **Actual:** UI says `No active goal to export.`; nonexistent `.md` returns fabricated `HTTP 200` report. | `phase-11/01_logs_export_no_goal.png`, Batch 3 | `/api/reports/<id>.md` synthesizes markdown even when `found == null`. | Return `404` when goal missing, and add `Export chat session (.md)` endpoint. |
| **BUG-19** | **P2** | 2/12 | Open `Logs` tab; click `Save & Sync All` on Settings; reload. | Usage chips populated; only changed keys audited; no duplicate logs. **Actual:** `#usage-tier-bar` empty; unchanged keys spammed into `settingsAudit`; `#logs-list` duplicates entries after reload. | `phase-02/08_logs.png`, `phase-11/02_logs_empty_usage_bar.png` | `renderGoal` is the only place populating `#usage-tier-bar`; `Save & Sync All` sends all 16 fields unconditionally; `hydrateSettings` appends without deduping `allLogs`. | Diff changed settings only, dedupe `allLogs` by event ID, populate `#usage-tier-bar` from chat/global usage. |
| **BUG-20** | **P2** | 5/12 | Toggle `View-only` ON; toggle `EN / বাংলা`. | Checkbox stays checked; full UI translates. **Actual:** Checkbox bounces visually back to unchecked despite `403` enforced; only **12/47** `i18n.js` keys are bound in `index.html`. | `phase-05/01_view_only_enabled.png`, `phase-12/01_bengali_i18n_partial.png` | Presence/state event overwrites checkbox before session flag updates; `index.html` missing `data-i18n` attributes. | Bind `data-i18n` for all 47 keys and reflect `effectiveViewOnly` consistently in topbar. |
| **BUG-21** | **P3** | 1/2/15 | Misc polish: idle `Browser Agent` buttons, raw `config.json` textarea height (`112px`), `autocomplete` notice, `config.json` wrong `storage.root`, pairing input `paring` glitch, port doc `8718` vs `8899`. | Disabled idle controls, resizable/tall editor, accurate config path, aligned docs. | `phase-02/05_browser_agent.png`, `10_settings_bottom.png`, `phase-01/02_pair_wrong_code.png` | Minor UI/template polish items. | Disable idle Browser Agent buttons (or toast `"Browser idle"`), raise `config-raw-editor` height to `360px`, sync `storage.root` metadata, add `autocomplete` attr. |

---

## 14. Improvements & Suggestions

### a) FIX List (Prioritized Remediation Plan)

| Priority | Problem | How to Fix | Expected Impact |
| :---: | :--- | :--- | :--- |
| **P0** | Global `_serialChain` deadlock + phone-only chat approvals (BUG-01) | Make `chat.send` non-blocking; separate control lane (`chat.stop`, `chat.approve`, `terminal.*`, `settings.*`); mirror `pendingApproval` in `/api/state` + `Approvals` tab | **Eliminates total Web UI freezes; enables real hands-free PC Mode coding** |
| **P0** | `goal.start` `errno = 30` crash (BUG-02) | Resolve `GoalStore` directory against app storage root, never relative `'projects'` | **Unblocks entire Goal Mode / Autopilot subsystem on Android** |
| **P0** | Silent overwrite on simultaneous edit (BUG-03) | Enforce `expectedHash`/mtime check in `CodeBridge.saveFile` returning `409` + diff dialog | **Prevents irreversible data loss** |
| **P0** | Empty `"\n\n"` premature `runCompleted` (BUG-04) | Validate non-empty final output / tool progress before marking run complete; retry automatically | **Eliminates silent half-finished builds** |
| **P1** | Missing-file `read_file` crashes turn & `500` API error (BUG-06, BUG-17) | Catch `FileSystemException` in tool executor + map `StateError` to `404`/`403` in HTTP server | **Higher agent self-recovery & clean debugging** |
| **P1** | Mobile `375×812` header overlap + off-screen composer (BUG-05) | Flexible `.topbar` height + mobile nav drawer + `100dvh` flex chat shell | **Usable phone-browser / narrow split-pane UX** |
| **P1** | Wi-Fi blip permanently kills `PcModeService` (BUG-10) | 30s grace timer on `onLost()` + auto-restart on same SSID/IP | **Dramatically higher LAN reliability** |
| **P1** | `warmup` marks HTTP `404` as `healthy: true` (BUG-12) | Require `2xx` status + unify `pool`/endpoint counts | **Accurate routing & fewer wasted 404 calls (~8–10s saved per retry)** |
| **P1** | `Ask` mode lacks RAG/history context (BUG-09) | Inject file list + BM25 RAG chunks into `Ask` system prompt | **Fixes hallucinated "empty project" answers** |
| **P1** | 23/67 unwired `RemoteActions` (BUG-08) | Wire `diffgate`, `guard`, `quality`, `checkpoint`, `cost`, `index`, `memory`, `hooks`, `skills`, `projects.rename/delete` | **Closes phone↔web parity gap from ~35% → 95%+** |
| **P2** | Real `xterm.js` + `CodeMirror` (or honest labels), CWD, prompt dedupe (BUG-13, BUG-14) | Ship real offline `xterm.js` + syntax-highlighted editor, `cd` to active project, fix backfill duplication | **Night-and-day coding comfort in Web UI** |
| **P2** | Web UI composer `<textarea>` + `/` & `@` pickers + WS ack errors (BUG-15, BUG-16) | Multi-line composer, live popups, correlated WS ack promises with timeout | **Eliminates silent failures & newline corruption** |
| **P2** | Compaction quality & HTML dump hygiene (Phase 6) | Drop empty/orphan turns & strip bulky raw HTML dumps after 2 turns | **Prevents mid-session accuracy drops (5.5 → 9+)** |

### b) ADD List (New Features Worth Building)

| Feature | Why (Evidence from This Test) | Expected Impact | Priority |
| :--- | :--- | :--- | :---: |
| **Live `provider · model` + Context Token Meter in Web Chat** | Phone shows `inferbase · auto · 339/96k · Waiting`; Web UI hides all four (`13_phone_chat_tab.png` vs `15_chat_after_flush.png`). | Instant visibility into routing, waiting state, and compaction timing | **High** |
| **One-Click On-Device Runtime Bootstrap Checker (Python / Git / Termux)** | Phone has zero `python`/`pytest`/`git` (`exit 127`); agent wasted steps trying `git init` blindly. | Clear pre-run banner + setup guide saves failed Tasky/coding runs | **High** |
| **Session-Scoped Tool Approval (`Allow for this session`)** | In `Build` mode, every single `write_file`/`run_command` stalls until manually tapped one-by-one. | Cuts multi-file build approval taps by **80%+** while keeping destructive commands gated | **High** |
| **Web UI `Plan` Artifact Viewer (`active_plan.json`)** | `Plan` mode already persists structured 4-phase JSON on disk, yet Web UI truncates the chat reply at `3,722` chars and hides the artifact! | Clean interactive checklist + "Execute Phase 1" button | **Medium** |
| **Chat Session Export (`.md` / `.json`) & In-UI `LEARNINGS.md` Editor** | `Export .md`/`.zip` fails whenever no Goal exists (`No active goal to export.`); `LEARNINGS.md` isn't viewable or editable on web. | Easy bug reporting, sharing, and memory curation | **Medium** |
| **Real-Time File Watcher Push (`/ws` `fs_changed` channel)** | Phone→Web edits only appear when manually re-clicking the file; no live reload. | True bidirectional IDE feel across phone & PC | **Medium** |
| **Per-Endpoint Live Latency / 404 Debugger Card in Settings** | Currently `/api/state` tracks full per-endpoint latencies/errors (e.g. `powertokens 442ms`, `cheapllm 404`), but Web UI hides them behind a single `13/22 OK` pill. | Lets users spot & disable broken free-tier keys immediately | **Low–Med** |
| **Browser-Based `About / Version` & Port Config Display** | No version string or port config visible in Web UI (prompt even assumed `8899` instead of `8718`). | Faster troubleshooting and clearer docs | **Low** |
