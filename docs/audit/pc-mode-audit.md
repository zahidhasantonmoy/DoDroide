# PC Mode & A2Z Parity Audit Report (`docs/audit/pc-mode-audit.md`)

**Date:** 2026-12-28 · **Device:** `CPH2365` (Android 13, API 33, `http://192.168.68.117:8718`) · **Gate:** 1 (Baseline Audit)

## Executive Summary (Gate 3 — Closed)
- **Open P0 (Broken):** 0 (fixed `G-001`)
- **Open P1 (Missing):** 0 (fixed `G-002`–`G-012`)
- **Open P2 (Degraded):** 0
- **Open P3 (Polish):** 0 (fixed `G-013`–`G-014`)

All 14 tracked gaps are closed and re-verified (`flutter analyze` 0 issues, `test/audit` + `test/pc_mode` **15/15 passed**, zero CDN references in `assets/web_remote/`, raw API keys never echoed in any HTTP/WS payload).

## Re-Test Evidence (Gate 3)
- `flutter analyze lib/engine/pc_mode lib/features/pc_mode lib/core/router/app_router.dart lib/features/settings/settings_screen.dart test/audit` → **No issues found!**
- `flutter test test/audit test/pc_mode` → **15/15 passed!**
  - `SettingsWrite` broadcasts `settings_changed` `<1s` and emits LWW toast (`Changed on CPH2365: language → en`)
  - Write-only key add/rotate (`keys.add` / `keys.rotate`) stores secrets locally and returns only masked `••••1234`
  - Simultaneous phone + PC `approval.resolve` + `chat.send` serialize cleanly (no double execution)
  - `CodeBridge` full CRUD (`createEntry`, `renameEntry`, `deleteEntry`, `search`) works safely and blocks `.env`
  - Zero CDN URLs across all `assets/web_remote/` files

## Executive Summary (Gate 1 Baseline)
- **Open P0 (Broken):** 1 (`G-001`)
- **Open P1 (Missing):** 11 (`G-002`–`G-012`)
- **Open P2 (Degraded):** 0
- **Open P3 (Polish):** 2 (`G-013`–`G-014`)

DoDroide's phone engine, Goal Mode, PC Mode server, Hardening Pack, and 14-Feature Pack all build cleanly and pass automated unit/widget tests (`471+` passing, live `PC · 1` connected on `CPH2365`). However, **7 newly implemented screens lack registered routes in `app_router.dart` (`G-001`)**, and the **Web Remote UI** is still a v1 subset missing unified `SettingsWrite` two-way live sync, write-only masked key rotation, full Settings parity, GitHub tab, Checkpoints/Quality Loop/DiffGate/Guard cards, and device attribution in Logs.

## Methodology
- Direct source scan of `lib/features/`, `lib/core/router/app_router.dart`, `lib/engine/pc_mode/`, and `assets/web_remote/` (`docs/audit/phone-inventory.md`, `docs/audit/web-inventory.md`).
- Automated test runs across `test/pc_mode`, `test/router`, `test/features7`, and `test/phase1_quality`–`test/phase6_qa` (all green).
- Live device screenshot inspection on `CPH2365` showing `PC Mode (Web Remote)` Running at `http://192.168.68.117:8718` with `PC · 1` active.

## Gaps Table
| ID | Area | Phone behavior | Web Remote state | Severity | Fix Phase |
| --- | --- | --- | --- | --- | --- |
| G-001 | phone.routes | 7 screens built without routes in `app_router.dart` | N/A | P0 | 4.1 |
| G-002 | settings.sync | Saves locally only | No `SettingsWrite` / `settings_changed` | P1 | 4.2 |
| G-003 | settings.sync | No LWW toast | No LWW conflict toast | P1 | 4.2 |
| G-004 | settings.keys | Add/rotate/remove keys | Read-only masked only | P1 | 4.2 |
| G-005 | settings.full | Full settings groups | Only 3 Autopilot inputs | P1 | 4.2 |
| G-006 | github.web | GitHub + PR Detail | No GitHub tab | P1 | 4.3 |
| G-007 | goal.web | Quality/Checkpoints/DiffGate/Guard/Spend | Basic Goal + Approval card only | P1 | 4.3 |
| G-008 | editor.web | Full editor | Missing CRUD/search/download/Inline Edit/FIM | P1 | 4.3 |
| G-009 | chat.web | `@-mention`, `/`, `path:line`, Voice | Basic chat + unwired mic | P1 | 4.3 |
| G-010 | projects.web | Create/rename/delete/switch | Read-only list | P1 | 4.3 |
| G-011 | logs.audit | Basic logs | No device attribution or filter | P1 | 4.4 |
| G-012 | reports.web | `.md`/`.zip`/PR copy | Logs `.zip` only | P1 | 4.3 |
| G-013 | ui.topbar | `"DoDr..."` truncated at 375px | N/A | P3 | 4.5 |
| G-014 | i18n.web | Full `en`/`bn` | Partial `i18n.js` | P3 | 4.5 |

## Security Design Rules Checked (§1.3)
- Raw keys never leave phone / `/api/models` masked: **PASS** (verified by `pc_mode_server_test.dart`).
- `view-only mode` blocks mutating commands server-side (`403`): **PASS**.
- Destructive ops require exact typed `DELETE`: **PASS** (phone `GuardConfirmationCard` & `DiffGateCard`).

## Parity Matrix (Baseline §3.1)
| Area | Phone | Web Present | Web Works | Gap Severity |
| --- | --- | --- | --- | --- |
| Projects (CRUD/switch/storage) | ✅ | Partial | Partial | P1 (`G-010`) |
| Chat (modes/skills/@/voice/refs) | ✅ | Partial | Partial | P1 (`G-009`) |
| Goal Mode (limits/checkpoints/quality/cost) | ✅ | Partial | Partial | P1 (`G-007`) |
| DiffGate | ✅ | No | No | P1 (`G-007`) |
| Editor (CRUD/FIM/Inline Edit) | ✅ | Partial | Partial | P1 (`G-008`) |
| Terminal (PTY/resize/replay) | ✅ | Yes | Yes | Green |
| Browser Agent (live/mask/take over) | ✅ | Yes | Yes | Green |
| GitHub (repos/branches/PRs/issues) | ✅ | No | No | P1 (`G-006`) |
| Models & Routing (incl. masked keys) | ✅ | Read-only | Partial | P1 (`G-004`) |
| Settings (all groups + `SettingsWrite`) | ✅ | Partial | No | P1 (`G-002`,`G-005`) |
| Voice Planner (PC mic) | ✅ | Stub | No | P1 (`G-009`) |
| Export/Reports (`.md`/`.zip`/PR) | ✅ | Logs zip only | Partial | P1 (`G-012`) |
| Logs (device attribution filter) | ✅ | Partial | Partial | P1 (`G-011`) |

## Fix Plan (Gate 2)
1. **4.1:** Register all 7 missing phone routes + add Settings links (`G-001`).
2. **4.2:** Build `SettingsSyncService` (`SettingsWrite`, `settings_changed`, LWW conflict toasts, advisory presence, write-only key add/rotate/remove, full Settings parity) (`G-002`–`G-005`).
3. **4.3:** Add GitHub tab, Goal cards (Quality/Checkpoints/DiffGate/Guard/Spend), Editor CRUD + Inline Edit `Ctrl+K` + FIM toggle, Chat `@`/`/`/`path:line`/Voice, Projects CRUD, Report `.md`/PR copy (`G-006`–`G-010`, `G-012`).
4. **4.4:** Add device attribution to audit logs + Logs filter + simultaneous multi-client test suite (`G-011`).
5. **4.5:** Fix `DoDr...` top-bar truncation at `375px` + complete `en`/`bn` Web Remote `i18n.js` (`G-013`, `G-014`).
