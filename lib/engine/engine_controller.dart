import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../features/projects/projects_controller.dart';
import '../features/storage/storage_repository.dart';
import '../platform/background_channel.dart';
import 'engine_auth.dart';
import 'engine_server.dart';
import 'session_journal.dart';
import 'task_scheduler.dart';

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

/// Configurable background health-check interval (defaults to 15s).
final engineWatchdogIntervalProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 15),
);

class EngineController extends AsyncNotifier<EngineState> {
  EngineServer? _server;
  Timer? _watchdogTimer;
  StreamSubscription<Map<String, dynamic>>? _eventSub;
  int _consecutiveFailures = 0;
  bool _disposed = false;
  bool _checking = false;

  @override
  Future<EngineState> build() async {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _disposeResources();
    });
    return _bootEngine();
  }

  void _disposeResources() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _eventSub?.cancel();
    _eventSub = null;
    _server?.dispose();
    _server = null;
  }

  Future<EngineState> _bootEngine() async {
    final bg = ref.read(backgroundChannelProvider);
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
    await bg.startService(
      port: boundPort,
      token: auth.token,
      title: 'DoDroide Running',
      body: 'Embedded engine · 127.0.0.1:$boundPort',
      activeCount: 0,
    );
    await bg.armWatchdog();

    final schedules = await _loadSchedulesSafe();
    final incomplete = await _scanIncompleteRunsSafe();

    if (!_disposed) {
      _startWatchdog(boundPort, auth.token);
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
    state = AsyncData(
      current.copyWith(
        incompleteRuns: current.incompleteRuns
            .where((r) => r.sessionId != sessionId)
            .toList(),
      ),
    );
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
