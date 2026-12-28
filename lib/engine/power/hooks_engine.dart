import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../security/guard_service.dart';

enum HookEvent {
  sessionStart('session_start'),
  goalStart('goal_start'),
  taskStart('task_start'),
  preToolUse('pre_tool_use'),
  postToolUse('post_tool_use'),
  postApply('post_apply'),
  taskEnd('task_end'),
  goalEnd('goal_end');

  const HookEvent(this.wireName);
  final String wireName;
}

enum HookKind { shell, http, internal }

@immutable
class HookConfig {
  const HookConfig({
    required this.id,
    required this.name,
    required this.event,
    required this.kind,
    required this.target,
    this.enabled = false, // Disabled by default (§10)
    this.timeoutSec = 30,
    this.canBlock = false,
  });

  final String id;
  final String name;
  final HookEvent event;
  final HookKind kind;
  final String target; // shell cmd, HTTP URL, or internal action
  final bool enabled;
  final int timeoutSec;
  final bool canBlock;

  HookConfig copyWith({bool? enabled}) => HookConfig(
    id: id,
    name: name,
    event: event,
    kind: kind,
    target: target,
    enabled: enabled ?? this.enabled,
    timeoutSec: timeoutSec,
    canBlock: canBlock,
  );
}

@immutable
class HookRunResult {
  const HookRunResult({
    required this.hookId,
    required this.blocked,
    required this.durationMs,
    this.statusCode = 0,
    this.output = '',
    this.reason,
  });

  final String hookId;
  final bool blocked;
  final int durationMs;
  final int statusCode;
  final String output;
  final String? reason;
}

typedef ShellHookExecutor = Future<({int exitCode, String output})> Function(
  String command,
  String stdinJson,
  Duration timeout,
);

typedef HttpHookExecutor = Future<({int statusCode, String body})> Function(
  String url,
  String bodyJson,
  Duration timeout,
);

/// Manages `.dodroide/hooks.json` **Lifecycle Hooks** with GuardService vetting (§10).
///
/// - Disabled by default.
/// - Destructive shell commands are rejected at save time via [GuardService].
/// - `pre_tool_use` blocks when shell returns exit code `2` or HTTP returns `403`.
class HooksEngine {
  HooksEngine({
    GuardService? guardService,
    this.shellExecutor,
    this.httpExecutor,
    List<HookConfig>? hooks,
  }) : _guard = guardService ?? GuardService(),
       _hooks = List<HookConfig>.from(hooks ?? shippedExamples);

  final GuardService _guard;
  final ShellHookExecutor? shellExecutor;
  final HttpHookExecutor? httpExecutor;
  final List<HookConfig> _hooks;

  List<HookConfig> get hooks => List.unmodifiable(_hooks);

  /// Shipped one-tap example hooks (§10).
  static const List<HookConfig> shippedExamples = [
    HookConfig(
      id: 'ex_lint_apply',
      name: 'Lint after apply',
      event: HookEvent.postApply,
      kind: HookKind.internal,
      target: 'quality_loop.lint',
      enabled: false,
    ),
    HookConfig(
      id: 'ex_block_generated',
      name: 'Block edits to generated files',
      event: HookEvent.preToolUse,
      kind: HookKind.shell,
      target: 'grep -q ".g.dart" && exit 2 || exit 0',
      enabled: false,
      canBlock: true,
    ),
    HookConfig(
      id: 'ex_http_notify',
      name: 'HTTP notify on approval',
      event: HookEvent.taskStart,
      kind: HookKind.http,
      target: 'http://127.0.0.1:9000/hook',
      enabled: false,
    ),
  ];

  /// Validates and saves a hook (rejects destructive shell commands via GuardService).
  ({bool ok, String? error}) addOrUpdateHook(HookConfig hook) {
    if (hook.kind == HookKind.shell) {
      final eval = _guard.evaluate(
        command: hook.target,
        origin: GuardOrigin.commandChannel,
      );
      if (eval.level == GuardLevel.destructive) {
        return (
          ok: false,
          error: 'Shell hook rejected by GuardService: ${eval.reason}',
        );
      }
    }
    final idx = _hooks.indexWhere((h) => h.id == hook.id);
    if (idx >= 0) {
      _hooks[idx] = hook;
    } else {
      _hooks.add(hook);
    }
    return (ok: true, error: null);
  }

  /// Dispatches enabled hooks for [event] with standard JSON input payload.
  Future<List<HookRunResult>> runForEvent({
    required HookEvent event,
    required String projectDir,
    String tool = '',
    String args = '',
    String taskId = '',
    String goalId = '',
  }) async {
    final payload = jsonEncode({
      'event': event.wireName,
      'tool': tool,
      'args': args,
      'task_id': taskId,
      'goal_id': goalId,
      'project_dir': projectDir,
    });

    final results = <HookRunResult>[];
    for (final h in _hooks.where((x) => x.enabled && x.event == event)) {
      final started = DateTime.now();
      final timeout = Duration(seconds: h.timeoutSec);
      if (h.kind == HookKind.shell && shellExecutor != null) {
        final r = await shellExecutor!(h.target, payload, timeout);
        final blocked = event == HookEvent.preToolUse && r.exitCode == 2;
        results.add(
          HookRunResult(
            hookId: h.id,
            blocked: blocked,
            durationMs: DateTime.now().difference(started).inMilliseconds,
            statusCode: r.exitCode,
            output: r.output,
            reason: blocked
                ? (r.output.trim().isEmpty
                      ? 'Blocked by shell hook ${h.name} (exit 2)'
                      : r.output.trim())
                : null,
          ),
        );
      } else if (h.kind == HookKind.http && httpExecutor != null) {
        final r = await httpExecutor!(h.target, payload, timeout);
        final blocked = event == HookEvent.preToolUse && r.statusCode == 403;
        results.add(
          HookRunResult(
            hookId: h.id,
            blocked: blocked,
            durationMs: DateTime.now().difference(started).inMilliseconds,
            statusCode: r.statusCode,
            output: r.body,
            reason: blocked
                ? (r.body.trim().isEmpty
                      ? 'Blocked by HTTP hook ${h.name} (403)'
                      : r.body.trim())
                : null,
          ),
        );
      } else if (h.kind == HookKind.internal) {
        results.add(
          HookRunResult(
            hookId: h.id,
            blocked: false,
            durationMs: 0,
            statusCode: 0,
            output: 'Dispatched internal hook: ${h.target}',
          ),
        );
      }
    }
    return results;
  }
}
