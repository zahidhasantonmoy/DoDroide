# Live Re-Test Audit Report — DoDroide Web Remote (`build 291b736`)

**Date:** 2026-12-28 · **Target:** `http://192.168.68.117:8718/` (`CPH2365`, `192.168.68.117:37837`) · **Viewport:** `1280×800`

## Executive Summary
- **HTTP Health:** **PASS** — `0` HTTP `4xx`/`5xx` across 40 requests (`/favicon.ico` `204`, `/api/state` `200`, `/api/settings` `200`, `/api/models` `200`, `/api/files?dir=` `200` with `noActiveProject: true`).
- **JS Console / WS:** **PASS** — `0` runtime errors, `0` WS errors, `0` warnings. (2 minor DOM lint notices: missing `id`/`name` on offline editor/terminal inputs, missing `autocomplete` on `#key-secret-input`.)
- **Real Phone Hydration:** **PASS** — Real chat history, real terminal prompt (`:/data/user/0/com.dodroide.app/files $`), real `sh 1` tab, real masked providers (`freellm` pool `20`, `ollama-pc`, `lmstudio-pc`, `termux-local`), real `config.json`, zero raw API keys.
- **EN ↔ বাংলা i18n:** **PASS** — All 9 sidebar tabs translate cleanly both ways.
- **Gaps Found Live:**
  - **P0 (1):** `View-only` one-way lockout trap (`pc_mode.set_view_only` sent `global: true` and then got blocked from toggling back OFF by `effectiveViewOnly === true`).
  - **P2 (1):** Offline `vendor/xterm.js` renders raw `\r` / `\b` characters.
  - **P3 (1):** 2 minor DOM `id`/`name`/`autocomplete` lint notices + optimistic `#mode-pill` update before server ack.

## Before (`c558a75`) vs After (`291b736`)
| Check | Before (`c558a75`) | After (`291b736`) |
| --- | --- | --- |
| `/favicon.ico` | `404` | `204` ✅ |
| `/api/settings` | `404` | `200` ✅ |
| `/api/state` snapshot | `{}` empty | Full live phone state ✅ |
| `/api/files?dir=` (no project) | `500` silent error | `200` + clear banner ✅ |
| `#status-chip` | Static `"Running"` | Dynamic `"Connected"` ✅ |
| `#wifi-chip` | Empty `""` | `"WiFi (192.168.68.117)"` ✅ |
| `#lang-toggle` | 1 label only | All 9 sidebar tabs EN ↔ বাংলা ✅ |
| `#terminal-tabs` | Empty | Renders `sh 1` + live prompt ✅ |
| Browser Agent idle `<img>` | Broken image icon | Clean idle placeholder ✅ |
| GitHub tab | Static dead buttons | Wired status bar + actions ✅ |
| Masked keys & zero secrets | PASS | PASS ✅ |
| `#view-only-toggle` | Dead no-op | Blocked commands, but caught P0 one-way lockout trap (fixed next) |

## Open Gaps (Being Fixed Immediately)
- **LG-001 (P0):** `pc_mode.set_view_only` one-way lockout trap when toggled from browser.
- **LG-002 (P2):** Offline `vendor/xterm.js` raw `\r`/`\b` escape handling.
- **LG-003 (P3):** Offline editor/terminal input `id`/`name` + `#key-secret-input` `autocomplete="current-password"`.
