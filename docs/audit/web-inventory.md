# Web Remote Inventory (`docs/audit/web-inventory.md`)

Generated from direct source scan of `assets/web_remote/`, `lib/engine/pc_mode/pc_mode_server.dart`, and `lib/engine/pc_mode/command_dispatcher.dart` (2026-12-28).

## HTML Tabs (`assets/web_remote/index.html`)
1. `chat` — messages, mode dropdown (`Plan`/`Ask`/`Build`/`Goal`), Goal card slot, mic button (placeholder), send/stop
2. `projects` — projects list, goals list, new goal button, resume banner slot
3. `code` — file tree, upload/drop-zone, `OfflineCodeEditor`, diff preview, save, ask agent
4. `terminal` — session tabs, new shell button, `OfflineTerminal` (Ctrl+C, Tab, resize)
5. `browser` — live frame `<img>`, action log, captured APIs, pause/take over/stop/save APIs
6. `approvals` — pending approval cards (basic Approve/Deny)
7. `logs` — search box, per-tier token chips, log feed, export `.zip`
8. `settings` — basic Autopilot limits (`unattended`, `maxTasks`, `maxWorkers`), masked read-only models list

*(Missing tab: `github`)*

## HTTP Endpoints (`lib/engine/pc_mode/pc_mode_server.dart`)
- `GET /pair`, `POST /api/pair` (public pairing)
- `GET /`, `GET /index.html`, `GET /styles.css`, `GET /app.js`, `GET /i18n.js`, `GET /vendor/*`
- `GET /ws` (Live Mirror multiplexed WebSocket with backfill & `last_seen_seq`)
- `GET /api/state`
- `GET /api/models` (masked read-only)
- `POST /api/command`
- `GET /api/files`, `GET /api/files/read`, `POST /api/files/diff`
- `GET /api/logs/<goalId>/export.zip`

## Registered Command Actions (`lib/engine/pc_mode/command_dispatcher.dart` — 28)
- Chat: `chat.send`, `chat.stop`, `mode.set`
- Goal: `goal.start`, `goal.pause`, `goal.resume`, `goal.stop`, `goal.unattended`, `goal.limits`, `approval.resolve`, `inbox.send`
- Terminal: `terminal.input`, `terminal.resize`, `terminal.create`, `terminal.close`
- Files: `file.open`, `file.diff`, `file.save`, `file.upload`, `file.ask_agent`
- Browser: `browser.pause`, `browser.take_over`, `browser.stop`, `browser.click`, `browser.type`, `browser.approve`, `browser.export_apis`
- Security: `security.biometric` (returns `needsPhoneConfirmation: true`)

## Live Mirror Channels (`MirrorChannels`)
- `chat`, `goal`, `workers`, `terminal:<session>`, `approvals`, `browser`, `logs`, `presence`
- *(Missing: `settings` for `settings_changed`, `diffgate`, `guard`, `cost`, `voice`, `index`, `checkpoints`, `github`)*
