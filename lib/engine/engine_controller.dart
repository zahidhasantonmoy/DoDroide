import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../features/projects/projects_controller.dart';
import '../features/storage/storage_repository.dart';
import '../platform/background_channel.dart';
import '../features/config/config_models.dart';
import '../features/config/config_repository.dart';
import 'engine_auth.dart';
import 'engine_server.dart';
import 'mcp/mcp_loopback_server.dart';
import 'mcp/mcp_manager.dart';
import 'mcp/mcp_server_config.dart';
import 'session_journal.dart';
import 'task_scheduler.dart';
import 'tools/builtin_tools.dart';
import 'tools/tool_registry.dart';

enum EngineHealth { starting, healthy, restarting, offline }

@immutable
class EngineState {
  const EngineState({
    required this.health,
    required this.port,
    required this.authToken,
    this.uptimeSec = 0,
    this.ignoringBatteryOpt = true,
    this.queuedTasks = const [],
    this.schedules = const [],
    this.incompleteRuns = const [],
  });

  final EngineHealth health;
  final int port;
  final String authToken;
  final int uptimeSec;
  final bool ignoringBatteryOpt;
  final List<QueuedTask> queuedTasks;
  final List<ScheduledTask> schedules;
  final List<IncompleteRunSummary> incompleteRuns;

  int get activeTaskCount => queuedTasks
      .where(
        (t) =>
            t.status == QueuedTaskStatus.running ||
            t.status == QueuedTaskStatus.waitingApproval,
      )
      .length;

  EngineState copyWith({
    EngineHealth? health,
    int? port,
    String? authToken,
    int? uptimeSec,
    bool? ignoringBatteryOpt,
    List<QueuedTask>? queuedTasks,
    List<ScheduledTask>? schedules,
    List<IncompleteRunSummary>? incompleteRuns,
  }) {
    return EngineState(
      health: health ?? this.health,
      port: port ?? this.port,
      authToken: authToken ?? this.authToken,
      uptimeSec: uptimeSec ?? this.uptimeSec,
      ignoringBatteryOpt: ignoringBatteryOpt ?? this.ignoringBatteryOpt,
      queuedTasks: queuedTasks ?? this.queuedTasks,
      schedules: schedules ?? this.schedules,
      incompleteRuns: incompleteRuns ?? this.incompleteRuns,
    );
  }
}

final backgroundChannelProvider = Provider<BackgroundChannel>(
  (ref) => const BackgroundChannel(),
);

/// Background health-check interval, from `server.healthIntervalSec`.
///
/// This was a fixed 15s that ignored the configured value entirely.
final engineWatchdogIntervalProvider = Provider<Duration>((ref) {
  final bundle = ref.watch(configControllerProvider).valueOrNull;
  final app =
      bundle?.lastGoodMaps[ConfigFileKind.config] ?? ConfigDefaults.appConfig();
  final secs = ((app['server'] as Map?)?['healthIntervalSec'] as num?)?.toInt();
  // Clamped so a bad config cannot spin the watchdog or stall it for hours.
  if (secs == null || secs < 5) return const Duration(seconds: 15);
  return Duration(seconds: secs > 600 ? 600 : secs);
});

/// Whether the loopback engine server starts on its own, from
/// `server.autoStart`. Previously the server always started.
final engineAutoStartProvider = Provider<bool>((ref) {
  final bundle = ref.watch(configControllerProvider).valueOrNull;
  final app =
      bundle?.lastGoodMaps[ConfigFileKind.config] ?? ConfigDefaults.appConfig();
  return (app['server'] as Map?)?['autoStart'] as bool? ?? true;
});

/// The engine-scoped plugin registry holding every agent capability.
///
/// Populated with the built-ins when the engine boots and fully released when
/// it stops, so a stopped engine leaves no registered effects behind.
final toolRegistryProvider = Provider<ToolRegistry>((ref) {
  final registry = ToolRegistry()..registerAll(BuiltinTools.providers(), protected: true);
  ref.onDispose(() {
    unawaited(registry.disposeAll());
  });
  return registry;
});

/// Owns every MCP connection and keeps [toolRegistryProvider] in step with it.
final mcpManagerProvider = Provider<McpManager>((ref) {
  final manager = McpManager(registry: ref.watch(toolRegistryProvider));
  ref.onDispose(() {
    unawaited(manager.dispose());
  });
  return manager;
});

/// Live MCP server states for the UI and the health check.
final mcpServerStatesProvider = StreamProvider<List<McpServerState>>((ref) {
  final manager = ref.watch(mcpManagerProvider);
  return manager.changes;
});

class EngineController extends AsyncNotifier<EngineState> {
  EngineServer? _server;
  Timer? _watchdogTimer;
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  ProviderSubscription<AsyncValue<ConfigBundleState>>? _mcpConfigSub;
  int _consecutiveFailures = 0;
  bool _disposed = false;
  bool _checking = false;

  @override
  Future<EngineState> build() async {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _disposeResources();
      unawaited(_releaseRegistry());
    });

    // server.autoStart: previously the engine always booted, so the setting
    // was decorative. Off, the engine stays idle until the user starts it
    // from Health check, Setup or Tasks, all of which call restartEngine().
    if (!ref.read(engineAutoStartProvider)) {
      return await _idleEngineState();
    }
    return _bootEngine();
  }

  /// A not-yet-started engine, with the interrupted-run scan still performed
  /// so a pending Resume is offered even before the engine comes up.
  Future<EngineState> _idleEngineState() async => EngineState(
    health: EngineHealth.offline,
    port: 0,
    authToken: '',
    incompleteRuns: await _scanIncompleteRunsSafe(),
  );

  void _disposeResources() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _eventSub?.cancel();
    _eventSub = null;
    _mcpConfigSub?.close();
    _mcpConfigSub = null;
    _server?.dispose();
    _server = null;
  }

  /// Reversible cleanup of the capability surface: MCP connections close and
  /// every provider's `onUnload` runs, so stopping the engine releases all
  /// registered effects.
  Future<void> _releaseRegistry() async {
    try {
      for (final server in ref.read(mcpManagerProvider).servers) {
        await ref.read(mcpManagerProvider).disconnect(server.name);
      }
    } catch (_) {}
    try {
      await ref.read(toolRegistryProvider).disposeAll();
    } catch (_) {}
  }

  /// Connects every enabled MCP server from `mcp.json`.
  ///
  /// Deliberately not awaited by the boot path: each handshake runs in its own
  /// future, so a slow or dead server never delays the engine coming up.
  Future<void> _syncMcpServers(int port, String token) async {
    try {
      final manager = ref.read(mcpManagerProvider)
        ..authHeaders = {EngineAuth.tokenHeader: token};

      final bundle = await ref.read(configControllerProvider.future);
      final mcpMap =
          bundle.lastGoodMaps[ConfigFileKind.mcp] ?? ConfigDefaults.mcpConfig();
      final parsed = McpServerConfig.parseAll(mcpMap);
      for (final problem in parsed.errors) {
        debugPrint('mcp: config — $problem');
      }

      // The built-in example server lives on the engine's own loopback port,
      // which is only known once the server has bound.
      final configs = [
        for (final config in parsed.servers)
          if (config.name == McpLoopbackServer.serverName &&
              config.transport == McpTransportKind.http)
            config.copyWith(
              url: 'http://127.0.0.1:$port${McpLoopbackServer.routePath}',
            )
          else
            config,
      ];

      debugPrint('mcp: syncing ${configs.length} server(s), enabled=${configs.where((c) => c.enabled).length}');
      await manager.syncFromConfig(configs);
    } catch (e) {
      debugPrint('mcp: sync failed — $e');
    }
  }

  /// Re-syncs MCP servers whenever `mcp.json` is edited, so adding, enabling or
  /// removing a server takes effect without restarting the app.
  void _watchMcpConfig(int port, String token) {
    _mcpConfigSub?.close();
    _mcpConfigSub = ref.listen<AsyncValue<ConfigBundleState>>(
      configControllerProvider,
      (previous, next) {
        if (_disposed) return;
        final before = previous?.valueOrNull?.rawFiles[ConfigFileKind.mcp];
        final after = next.valueOrNull?.rawFiles[ConfigFileKind.mcp];
        if (after == null || before == after) return;
        unawaited(_syncMcpServers(port, token));
      },
    );
  }

  Future<EngineState> _bootEngine() async {
    final bg = ref.read(backgroundChannelProvider);
    final registry = ref.read(toolRegistryProvider);
    if (registry.isEmpty) {
      // Empty only after a previous disposeAll (engine stop/restart).
      registry
        ..reopen()
        ..registerAll(BuiltinTools.providers(), protected: true);
    }
    debugPrint('registry: ${registry.length} tools registered');
    final auth = EngineAuth.generate();
    final server = EngineServer(
      auth: auth,
      preferredPort: 4096,
      onStopAll: () async {
        _syncQueueFromServer();
      },
      onScheduleTrigger: (taskId) async {
        await triggerSchedule(taskId);
      },
    );

    final boundPort = await server.start();
    if (_disposed) {
      await server.dispose();
      throw StateError('EngineController disposed during boot');
    }
    _server = server;
    _eventSub = server.events.listen((_) {
      if (!_disposed) _syncQueueFromServer();
    });

    final ignoringBattery = await bg.isIgnoringBatteryOptimizations();
    // background.foregroundService / background.keepAlive. Both default to on;
    // until these were read the engine ran a foreground service and armed the
    // watchdog regardless of what the config said.
    final backgroundPrefs = ref.read(backgroundPrefsProvider);
    if (backgroundPrefs.foregroundService) {
      await bg.startService(
        port: boundPort,
        token: auth.token,
        title: 'DoDroide Running',
        body: 'Embedded engine · 127.0.0.1:$boundPort',
        activeCount: 0,
      );
    }
    if (backgroundPrefs.keepAlive) {
      await bg.armWatchdog();
    }

    final schedules = await _loadSchedulesSafe();
    final incomplete = await _scanIncompleteRunsSafe();

    if (!_disposed) {
      if (backgroundPrefs.keepAlive) {
        _startWatchdog(boundPort, auth.token);
      }
      // Fire-and-forget: MCP handshakes must not gate engine readiness.
      unawaited(_syncMcpServers(boundPort, auth.token));
      _watchMcpConfig(boundPort, auth.token);
    }
    return EngineState(
      health: EngineHealth.healthy,
      port: boundPort,
      authToken: auth.token,
      ignoringBatteryOpt: ignoringBattery,
      schedules: schedules,
      incompleteRuns: incomplete,
    );
  }

  Future<bool> _pingHealth(int port, String token) async {
    try {
      final resp = await http
          .get(
            Uri.parse('http://127.0.0.1:$port/health'),
            headers: {'X-DoDroide-Token': token},
          )
          .timeout(const Duration(seconds: 3));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  void _startWatchdog(int port, String token) {
    _watchdogTimer?.cancel();
    final interval = ref.read(engineWatchdogIntervalProvider);
    _watchdogTimer = Timer.periodic(interval, (_) async {
      await _checkHealthAndRecover(port, token);
    });
  }

  Future<void> _checkHealthAndRecover(int port, String token) async {
    if (_disposed || _checking) return;
    _checking = true;
    try {
      final ok = await _pingHealth(port, token);
      if (_disposed) return;

      final current = state.valueOrNull;
      if (ok) {
        _consecutiveFailures = 0;
        if (current != null && current.health != EngineHealth.healthy) {
          state = AsyncData(current.copyWith(health: EngineHealth.healthy));
        }
        // Same cadence as the engine probe: bring back any MCP server that
        // dropped, so a restarted server recovers on its own.
        unawaited(ref.read(mcpManagerProvider).retryUnhealthy());
        return;
      }

      // First ping failed: show amber "Starting…" while retrying with backoff.
      _consecutiveFailures++;
      if (current != null && current.health != EngineHealth.starting) {
        state = AsyncData(current.copyWith(health: EngineHealth.starting));
      }

      final backoffMs = _consecutiveFailures == 1 ? 500 : 1200;
      await Future<void>.delayed(Duration(milliseconds: backoffMs));
      if (_disposed) return;

      // Re-check in case an external/restarted engine is already up.
      final retryOk = await _pingHealth(port, token);
      if (_disposed) return;
      if (retryOk) {
        _consecutiveFailures = 0;
        final latest = state.valueOrNull;
        if (latest != null) {
          state = AsyncData(latest.copyWith(health: EngineHealth.healthy));
        }
        return;
      }

      // Retry failed: transition to red "Engine off", then keep auto-retrying
      // every watchdog interval until recovery succeeds.
      final latest = state.valueOrNull;
      if (latest != null) {
        state = AsyncData(latest.copyWith(health: EngineHealth.offline));
      }
      if (_consecutiveFailures >= 2) {
        await restartEngine();
      }
    } finally {
      _checking = false;
    }
  }

  /// The built-in example MCP server, while the engine is up. The MCP tab uses
  /// it to stop and restart that server and watch the status chip follow.
  McpLoopbackServer? get mcpLoopback => _server?.mcpLoopback;

  /// Explicitly checks engine health right now (used by Health Check & tests).
  Future<void> checkHealthNow() async {
    final current = state.valueOrNull;
    if (current == null || _disposed) return;
    await _checkHealthAndRecover(current.port, current.authToken);
  }

  /// Stops the underlying HTTP server without cancelling the watchdog (simulates kill/crash).
  Future<void> stopServerForRecoveryTest() async {
    final srv = _server;
    if (srv != null) {
      await srv.stop();
    }
  }

  void _syncQueueFromServer() {
    if (_disposed) return;
    final current = state.valueOrNull;
    final srv = _server;
    if (current == null || srv == null) return;
    state = AsyncData(current.copyWith(queuedTasks: srv.queuedTasks));
  }

  Future<void> restartEngine() async {
    if (_disposed) return;
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncData(current.copyWith(health: EngineHealth.starting));
    }
    _disposeResources();
    await _releaseRegistry();
    try {
      final booted = await _bootEngine();
      if (!_disposed) {
        _consecutiveFailures = 0;
        state = AsyncData(booted);
      }
    } catch (e) {
      if (!_disposed && current != null) {
        state = AsyncData(current.copyWith(health: EngineHealth.offline));
        _startWatchdog(current.port, current.authToken);
      }
    }
  }

  Future<void> enqueueTask({
    required String title,
    required String prompt,
  }) async {
    final srv = _server;
    if (srv == null) return;
    final task = QueuedTask(
      id: 'task_${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      prompt: prompt,
      status: QueuedTaskStatus.pending,
      createdAt: DateTime.now(),
    );
    srv.enqueueLocalTask(task);
    _syncQueueFromServer();
  }

  Future<void> cancelTask(String taskId) async {
    _server?.updateTaskStatus(taskId, QueuedTaskStatus.cancelled);
    _syncQueueFromServer();
  }

  Future<void> testApprovalNotification() async {
    final srv = _server;
    final current = state.valueOrNull;
    if (srv == null || current == null) return;
    final approvalId = 'apr_${DateTime.now().millisecondsSinceEpoch}';
    final pending = srv.createApproval(
      id: approvalId,
      title: 'Approval required: Test command',
      detail: 'Tap Approve or Deny directly from this notification.',
    );

    final bg = ref.read(backgroundChannelProvider);
    await bg.showApprovalNotification(
      approvalId: approvalId,
      title: pending.title,
      detail: pending.detail,
    );
  }

  Future<void> addSchedule({
    required String title,
    required String prompt,
    required ScheduleKind kind,
    required String expression,
    bool wifiOnly = false,
    bool chargingOnly = false,
  }) async {
    final current = state.valueOrNull;
    if (current == null) return;
    if (kind == ScheduleKind.cron) {
      CronExpression.parse(expression);
    }

    final task = ScheduledTask(
      id: 'sch_${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      prompt: prompt,
      kind: kind,
      expression: expression,
      wifiOnly: wifiOnly,
      chargingOnly: chargingOnly,
    );
    final updated = [task, ...current.schedules];
    await _saveSchedulesSafe(updated);
    state = AsyncData(current.copyWith(schedules: updated));

    final next = task.nextRunAfter(DateTime.now());
    if (next != null) {
      final delay = next
          .difference(DateTime.now())
          .inSeconds
          .clamp(60, 86400 * 30);
      await ref
          .read(backgroundChannelProvider)
          .scheduleBackgroundTask(
            taskId: task.id,
            title: task.title,
            delaySeconds: delay,
            wifiOnly: task.wifiOnly,
            chargingOnly: task.chargingOnly,
          );
    }
  }

  Future<void> deleteSchedule(String id) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final updated = current.schedules.where((s) => s.id != id).toList();
    await _saveSchedulesSafe(updated);
    await ref.read(backgroundChannelProvider).cancelBackgroundTask(id);
    state = AsyncData(current.copyWith(schedules: updated));
  }

  Future<void> triggerSchedule(String id) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final task = current.schedules.where((s) => s.id == id).firstOrNull;
    if (task == null) return;
    await enqueueTask(title: '[Scheduled] ${task.title}', prompt: task.prompt);
    await ref
        .read(backgroundChannelProvider)
        .showNotification(
          channel: 'dodroide_schedules',
          title: 'Scheduled run queued',
          body: task.title,
        );
  }

  Future<void> requestBatteryOptimizationExemption() async {
    final bg = ref.read(backgroundChannelProvider);
    await bg.requestIgnoreBatteryOptimizations();
    final ignoring = await bg.isIgnoringBatteryOptimizations();
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncData(current.copyWith(ignoringBatteryOpt: ignoring));
    }
  }

  Future<void> dismissIncompleteRun(String sessionId) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final run = current.incompleteRuns
        .where((r) => r.sessionId == sessionId)
        .firstOrNull;

    state = AsyncData(
      current.copyWith(
        incompleteRuns: current.incompleteRuns
            .where((r) => r.sessionId != sessionId)
            .toList(),
      ),
    );

    // Clearing only the in-memory list meant the same interrupted run was
    // offered again at every launch. Close it out in the journal too.
    if (run == null) return;
    try {
      final storage = await ref.read(storageControllerProvider.future);
      final project = ref
          .read(projectsControllerProvider)
          .valueOrNull
          ?.activeProject;
      if (project == null) return;
      final backend = ref
          .read(storageRepositoryProvider)
          .activeBackendFor(storage);
      await SessionJournal(backend).dismissIncomplete(project.path, run);
    } catch (_) {
      // Dismissal is a convenience; a storage failure must not surface here.
    }
  }

  Future<List<ScheduledTask>> _loadSchedulesSafe() async {
    try {
      final storage = await ref.read(storageControllerProvider.future);
      final backend = ref
          .read(storageRepositoryProvider)
          .activeBackendFor(storage);
      return await const ScheduleStore().load(backend);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveSchedulesSafe(List<ScheduledTask> tasks) async {
    try {
      final storage = await ref.read(storageControllerProvider.future);
      final backend = ref
          .read(storageRepositoryProvider)
          .activeBackendFor(storage);
      await const ScheduleStore().save(backend, tasks);
    } catch (_) {}
  }

  Future<List<IncompleteRunSummary>> _scanIncompleteRunsSafe() async {
    try {
      final storage = await ref.read(storageControllerProvider.future);
      final project = ref
          .read(projectsControllerProvider)
          .valueOrNull
          ?.activeProject;
      if (project == null || project.isExternal) return const [];
      final backend = ref
          .read(storageRepositoryProvider)
          .activeBackendFor(storage);
      return await SessionJournal(backend).findIncompleteSessions(project.path);
    } catch (_) {
      return const [];
    }
  }
}

final engineControllerProvider =
    AsyncNotifierProvider<EngineController, EngineState>(EngineController.new);
