# Phone Inventory (`docs/audit/phone-inventory.md`)

Generated from direct source scan of `lib/features/`, `lib/core/router/app_router.dart`, and `lib/engine/` (2026-12-28).

## Registered Routes (`lib/core/router/app_router.dart`)
- `/setup`, `/lock`, `/projects`, `/storage`, `/workspace`, `/diff`, `/chat`, `/terminal`, `/browser`, `/github`, `/plan`, `/tasks`, `/more`
- `/settings`, `/settings/config-editor`, `/settings/models`, `/settings/permissions`, `/settings/extensions`, `/settings/usage`, `/settings/health`, `/settings/general`, `/settings/autopilot`, `/settings/pc-mode`
- `/voice-planner`
- `/goals/:id/activity`, `/goals/:id/approvals`, `/goals/:id/summary`, `/goals/:id/logs`

## Implemented Screens Without Registered Route (Audit Finding)
- `lib/features/settings/diagnostics_screen.dart` (`DiagnosticsScreen`) — **missing route `/settings/diagnostics`**
- `lib/features/settings/notification_settings_screen.dart` (`NotificationSettingsScreen`) — **missing route `/settings/notifications`**
- `lib/features/power/hooks_manager_screen.dart` (`HooksManagerScreen`) — **missing route `/settings/hooks`**
- `lib/features/power/skills_manager_screen.dart` (`SkillsManagerScreen`) — **missing route `/settings/skills`**
- `lib/features/memory/agent_memory_screen.dart` (`AgentMemoryScreen`) — **missing route `/settings/memory`**
- `lib/features/goal/checkpoints_screen.dart` (`CheckpointsScreen`) — **missing route `/goals/:id/checkpoints`**
- `lib/features/github/pr_detail_screen.dart` (`PrDetailScreen`) — **missing route `/github/pr/:number`**

## Settings Sections (`lib/features/settings/settings_screen.dart`)
1. Config Editor (`config-editor`)
2. Storage (`storage`)
3. Models & keys (`models` — includes `RouterV2Section`)
4. Agent & permissions (`permissions`)
5. Autopilot limits (`autopilot` — budgets, Unattended, Safety, Model routing)
6. PC Mode (Web Remote) (`pc-mode`)
7. Usage (`usage` — per-tier `strong`/`mid`/`cheap`/`local`)
8. Health check (`health`)
9. App Lock (`lock`)
10. Setup wizard (`setup`)
11. General & appearance (`general` — theme, language `en`/`bn`)

## Feature Screens Inventory (36 screen files)
- **Projects:** `projects_home_screen.dart`, `storage_status_screen.dart`
- **Chat & Voice:** `chat_screen.dart`, `voice_planner_screen.dart`, `mention_picker_overlay.dart`
- **Goal Mode:** `goal_activity_screen.dart`, `goal_approvals_screen.dart`, `goal_summary_screen.dart`, `goal_log_viewer_screen.dart`, `autopilot_limits_screen.dart`, `checkpoints_screen.dart`, `quality_loop_card.dart`, `diff_gate_card.dart`, `guard_card.dart`, `spend_meter_widget.dart`
- **Editor / IDE:** `ide_workspace_screen.dart`, `code_editor_panel.dart`, `diff_review_screen.dart`, `inline_edit_overlay.dart`
- **Terminal & Browser:** `terminal_screen.dart`, `browser_agent_screen.dart`
- **GitHub:** `github_screen.dart`, `pr_detail_screen.dart`
- **Power & Trust:** `hooks_manager_screen.dart`, `skills_manager_screen.dart`, `agent_memory_screen.dart`
- **Settings & Diagnostics:** `settings_screen.dart`, `models_keys_screen.dart`, `permissions_settings_screen.dart`, `general_settings_screen.dart`, `usage_screen.dart`, `diagnostics_screen.dart`, `notification_settings_screen.dart`, `health_check_screen.dart`, `config_editor_screen.dart`, `extensions_screen.dart`
- **PC Mode:** `pc_mode_screen.dart`
- **Other:** `more_screen.dart`, `plan_screen.dart`, `tasks_backbone_screen.dart`, `setup_wizard_screen.dart`, `app_lock_screen.dart`
