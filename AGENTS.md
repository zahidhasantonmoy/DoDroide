# DoDroide — Repository Guide (`AGENTS.md`)

## Architecture

DoDroide is an offline-first Android AI coding agent built with **Flutter/Dart** (`lib/`) and an **Android Kotlin platform layer** (`android/app/src/main/kotlin/`).

- **Design System:** DoDroide Dark Design System (`lib/core/theme/` & `lib/core/widgets/`), near-black tonal surfaces (`#0D1117` / `#090C10`), Electric Indigo (`#4F46E5`), and violet Goal Mode (`#7C3AED`).
- **Agent Harness (`lib/engine/`):** `AgentLoop`, `LlmRouter`, `KeyPoolStore`, `ToolRegistry`, `PermissionEvaluator`, `ContextCompactor`, `SecretGuard`, `EngineServer`.
- **Goal Mode / Autopilot (`lib/engine/goal/` + `lib/features/goal/` + `GoalService.kt`):**
  - **AI Roles (3):** `SupervisorRole` (planner/batched reviewer, temp 0.2, strict JSON), `WorkerPool` (W1..W3 wrapping `AgentLoop` on isolated branches), `VerifierRole` (blind independent QA + final checklist).
  - **Non-AI Core:** `Dispatcher` (DAG, cycle detection, implicit file-lock deps, priority `readyQ`, 4 persistent queues), `Locker` (per-file write locks), `MergeQueue` (strictly sequential rebase -> verify -> merge), `Curator` (handoff packets, compaction, truncation logs), `InboxClassifier` (rule-based mid-run routing), `UnattendedEvaluator` (Tier 0/1/2 hard stops & risk score), `Auditor` (`logs/goals/<id>/`), `GoalStore` (atomic JSON persistence under `.dodroide/goals/`).
  - **Android Foreground Service:** `GoalService.kt` (`START_STICKY`, `dataSync`, `"Goal progress"` notification channel, Pause/Stop/Approve/Deny actions, WakeLock, thermal >40°C / battery <15% / connectivity monitors, ZIP export).
- **PC Mode (Web Remote) (`lib/engine/pc_mode/` + `lib/features/pc_mode/` + `PcModeService.kt` + `assets/web_remote/`):**
  - **Single-engine LAN remote:** Pure-Dart WiFi-only HTTP+WebSocket server on port `8718` (never `0.0.0.0`), paired with a 6-digit `Pairing Code` & QR URL (`10/min` rate limit, 5 failures → 5-min lockout). Zero API keys or credentialed URLs ever leave the phone.
  - **Offline Web Remote UI:** Bundled in `assets/web_remote/` (HTML/CSS/JS, offline CodeMirror-compatible editor & diff preview, offline xterm.js-compatible terminal, `en`/`bn` strings — zero CDN).
  - **Live Mirror & Command Channel:** Multiplexed `/ws` (`chat`, `goal`, `workers`, `terminal:<session>`, `approvals`, `browser`, `logs`, `presence`) with backfill & `"While you were away"`, `SecretGuard` payload redaction, serialized commands, and `view-only mode` enforcement.
  - **Terminal Bridge & Browser Live View:** Persistent phone-owned PTY sessions (`32 KB` chunks, 200-line replay) and JPEG q60 `≤ 200 KB` browser frames with phone-side password-field masking before streaming.
- **Model Router v2 (`lib/engine/router/` + `router_v2_section.dart`):**
  - OpenAI-compatible cloud + PC-local servers (`ollama-pc`, `lmstudio-pc`, llama.cpp, Jan, LocalAI) + Termux phone-local (`127.0.0.1:8080/v1`), 60s health checks, `task_routes`, `TaskComplexityClassifier` (`code_hard`/`code_simple`), `local-first`, single-shot `escalation cascade` (`max_escalations: 1`), and per-tier usage (`strong`/`mid`/`cheap`/`local`).
- **7 Power & Safety Features:**
  - `BatteryPolicy` (`lib/engine/goal/battery_policy.dart` + `GoalService.kt`): logged `PARTIAL_WAKE_LOCK` acquire/release, low-battery/charging/battery-saver policy, `SEVERE` (1 worker) / `CRITICAL` (pause + 5-min cool auto-resume), Doze prompt.
  - `GuardService` (`lib/engine/security/guard_service.dart` + `guard_card.dart`): single guard across all 6 entry points (amber dangerous w/ session exact allowlist; red destructive w/ typed `DELETE`).
  - `DiffGate` (`lib/engine/goal/diff_gate.dart` + `diff_gate_card.dart`): interactive always gated, Autopilot gated on delete/binary/outside/`>200` lines/high-risk, hunk nav, SHA-256 audit.
  - `CostGuardrail` + `spend meter` (`lib/engine/router/cost_guardrail.dart` + `spend_meter_widget.dart`): editable price table, per-goal (`\$0.50`) & daily (`\$2.00`) caps, 80% warning tick, budget-aware escalation gate, pause-on-exceed.
  - `Voice Planner` + `dictation` (`lib/engine/voice/voice_planner_service.dart` + `VoicePlugin.kt` + `voice_planner_screen.dart`): Gemini free-tier multimodal STT/chat, `PLAN_READY` draft goal card, offline TTS & `SpeechRecognizer` fallback.
  - `Codebase Index` (`lib/engine/index/`): incremental language-aware chunking + zero-cost on-device BM25 + optional embeddings; feeds `Curator.buildHandoffPacket` and Planner project map.
  - `Session Report` (`lib/engine/goal/session_report.dart`): secret-scanned Markdown/ZIP export, PR description format, Android Sharesheet via `FileProvider`.
- **Real-World Hardening Pack (Features A–L + Stitch Modern Chat):**
  - **Step journal & recovery (A):** `StepJournal` (`.dodroide/goals/<id>/journal.wal` with fsync), `GoalResumeBanner`, `CheckpointManager.loadFromDisk` partial-write hash rollback, and `OemGuideScreen` (`/settings/oem-guide`, Xiaomi/Samsung/Vivo/Oppo/Realme/Huawei/Pixel deep-links).
  - **Concurrent edit conflict (B):** `FileVersionTracker` (60s TTL advisory lock + 3-way merge), `ConflictDialogCard` (`showFileConflictDialog`), and `DiffGateEvaluator.hasUnsavedUserBuffer` agent-vs-human guard.
  - **Vault & Redactor (C):** `VaultMigrationService` (Android Keystore `EncryptedSharedPreferences`, fail-closed), central `Redactor` (`██[REDACTED:<type>]██`, 10 normative rules, fail-closed `redactOrThrowForExport`), `VaultRedactionScreen` (`/settings/security`).
  - **Network durability & audio focus (D):** 5s debounced `paused: network` auto-resume in `GoalOrchestrator`, `GoalService.eventListener` EventChannel bridge, and `AudioFocusRequest` call-pause guard in `VoicePlugin.kt`.
  - **Large repo & storage guard (E):** `RepoStorageGuard` (`>1 GB` or `>50%` pre-clone warning, `<200 MB` runtime pause), `PreCloneStorageSheet`, `RepoHealthScreen`.
  - **Remote access over VPN (F):** `PcModeService.findVpnInterfaces()` detects Tailscale/ZeroTier/WireGuard/`tun*` interfaces alongside LAN WiFi IPv4 (never `0.0.0.0`, no custom relay server). Setup: install Tailscale/ZeroTier on phone & PC on the same private tailnet, then select the VPN IP in PC Mode.
  - **Backup bundle (G):** `BackupBundleService` (plain or passphrase-encrypted HMAC-SHA256 authenticated bundle; excludes project code in git, checkpoints, and rebuildable RAG index; fail-closed redaction), `BackupRestoreScreen` (`/settings/backup`).
  - **Diagnostics & probe (H):** `NetworkProbeService` + upgraded `DiagnosticsScreen` (redacted live logs, quick fixes, network probe, device tier chip).
  - **CI round-trip (I):** `CiRoundTripService` (30s poll / 30 min max, 429 pause, redacted last-200-lines failing log tail, Fix-with-agent + auto-fix toggle), upgraded `PrDetailScreen`.
  - **Performance mode (J):** `DeviceProfileTier` (`HIGH`/`MID`/`LOW`), `PerformanceMode` (`Auto`/`Full`/`Saver`), `PerformanceSettingsScreen` (`/settings/performance`).
  - **Onboarding wizard (K) & Update guard (L):** `OnboardingState` (7-step skippable/resumable/post-restore skip), `UpdateGuardService` + `UpdateModalOverlay` (step-boundary deferral, never mid-tool-call) + `UpdatePlugin.kt`.

## Verification

- `flutter analyze`
- `flutter test`
- `cd android && ./gradlew testDebugUnitTest`
