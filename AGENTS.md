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

## Verification

- `flutter analyze`
- `flutter test`
- `cd android && ./gradlew testDebugUnitTest`
