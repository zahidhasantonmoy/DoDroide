import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';
import 'engine_auth.dart';
import 'mcp/mcp_loopback_server.dart';
import 'task_scheduler.dart';

class PendingApproval {
  PendingApproval({
    required this.id,
    required this.title,
    required this.detail,
    required this.createdAt,
  });

  final String id;
  final String title;
  final String detail;
  final DateTime createdAt;
  final Completer<bool> completer = Completer<bool>();

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'detail': detail,
    'createdAt': createdAt.toIso8601String(),
  };
}

/// Authenticated pure-Dart HTTP server running strictly on loopback 127.0.0.1.
class EngineServer {
  EngineServer({
    required this.auth,
    this.preferredPort = 4096,
    this.onStopAll,
    this.onScheduleTrigger,
    this.onGoalPause,
    this.onGoalStop,
    this.onPcModeStop,
  });

  final EngineAuth auth;
  final int preferredPort;
  final Future<void> Function()? onStopAll;
  final Future<void> Function(String taskId)? onScheduleTrigger;
  final Future<void> Function(String goalId)? onGoalPause;
  final Future<void> Function(String goalId)? onGoalStop;
  final Future<void> Function()? onPcModeStop;

  HttpServer? _server;
  int? _boundPort;
  DateTime? _startedAt;

  /// The built-in example MCP server, reachable at `POST /mcp` on loopback.
  final McpLoopbackServer mcpLoopback = McpLoopbackServer();

  final Map<String, PendingApproval> _pendingApprovals = {};
  final List<QueuedTask> _queuedTasks = [];
  final StreamController<Map<String, dynamic>> _eventBus =
      StreamController.broadcast();

  bool get isRunning => _server != null;
  int get port => _boundPort ?? preferredPort;
  DateTime? get startedAt => _startedAt;
  List<PendingApproval> get pendingApprovals =>
      _pendingApprovals.values.toList();
  List<QueuedTask> get queuedTasks => List.unmodifiable(_queuedTasks);
  Stream<Map<String, dynamic>> get events => _eventBus.stream;

  Future<int> start() async {
    if (_server != null) return _boundPort!;
    final router = Router()
      ..get('/health', _handleHealth)
      ..post('/sessions/stop-all', _handleStopAll)
      ..get('/approvals/pending', _handlePendingApprovals)
      ..post('/approvals/<id>', _handleResolveApproval)
      ..get('/tasks', _handleListTasks)
      ..post('/tasks', _handleEnqueueTask)
      ..post('/tasks/<id>/cancel', _handleCancelTask)
      ..post('/schedules/<id>/trigger', _handleTriggerSchedule)
      ..post('/goals/<id>/pause', _handleGoalPause)
      ..post('/goals/<id>/stop', _handleGoalStop)
      ..post('/pc-mode/stop', _handlePcModeStop)
      ..post(McpLoopbackServer.routePath, mcpLoopback.handle);

    final handler = const Pipeline()
        .addMiddleware(auth.middleware())
        .addHandler(router.call);

    try {
      _server = await shelf_io.serve(
        handler,
        InternetAddress.loopbackIPv4,
        preferredPort,
      );
    } on SocketException {
      // Fallback to ephemeral loopback port if 4096 is already occupied.
      _server = await shelf_io.serve(handler, InternetAddress.loopbackIPv4, 0);
    }
    _boundPort = _server!.port;
    _startedAt = DateTime.now();
    return _boundPort!;
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _boundPort = null;
    await s?.close(force: true);
  }

  Future<void> dispose() async {
    await stop();
    await _eventBus.close();
  }

  PendingApproval createApproval({
    required String id,
    required String title,
    required String detail,
  }) {
    final approval = PendingApproval(
      id: id,
      title: title,
      detail: detail,
      createdAt: DateTime.now(),
    );
    _pendingApprovals[id] = approval;
    _eventBus.add({'type': 'approval_created', 'id': id, 'title': title});
    return approval;
  }

  bool resolveApproval(String id, bool approved) {
    final pending = _pendingApprovals.remove(id);
    if (pending == null) return false;
    if (!pending.completer.isCompleted) {
      pending.completer.complete(approved);
    }
    _eventBus.add({
      'type': 'approval_resolved',
      'id': id,
      'approved': approved,
    });
    return true;
  }

  void enqueueLocalTask(QueuedTask task) {
    _queuedTasks.insert(0, task);
    _eventBus.add({
      'type': 'task_enqueued',
      'taskId': task.id,
      'title': task.title,
    });
  }

  void updateTaskStatus(
    String taskId,
    QueuedTaskStatus status, {
    String? resultMessage,
  }) {
    final idx = _queuedTasks.indexWhere((t) => t.id == taskId);
    if (idx < 0) return;
    _queuedTasks[idx] = _queuedTasks[idx].copyWith(
      status: status,
      resultMessage: resultMessage,
    );
    _eventBus.add({
      'type': 'task_updated',
      'taskId': taskId,
      'status': status.name,
    });
  }

  Response _json(int status, Object body) => Response(
    status,
    body: jsonEncode(body),
    headers: const {'content-type': 'application/json'},
  );

  Response _handleHealth(Request req) {
    return _json(200, {
      'status': 'ok',
      'port': port,
      'uptimeSec': _startedAt == null
          ? 0
          : DateTime.now().difference(_startedAt!).inSeconds,
      'pendingApprovals': _pendingApprovals.length,
      'queuedTasks': _queuedTasks.length,
    });
  }

  Future<Response> _handleGoalPause(Request req, String id) async {
    await onGoalPause?.call(id);
    _eventBus.add({'type': 'goal_pause', 'goalId': id});
    return _json(200, {'ok': true, 'goalId': id});
  }

  Future<Response> _handleGoalStop(Request req, String id) async {
    await onGoalStop?.call(id);
    _eventBus.add({'type': 'goal_stop', 'goalId': id});
    return _json(200, {'ok': true, 'goalId': id});
  }

  Future<Response> _handlePcModeStop(Request req) async {
    await onPcModeStop?.call();
    _eventBus.add({'type': 'pc_mode_stop'});
    return _json(200, {'ok': true});
  }

  Future<Response> _handleStopAll(Request req) async {
    await onStopAll?.call();
    for (final key in _pendingApprovals.keys.toList()) {
      resolveApproval(key, false);
    }
    _eventBus.add({'type': 'stop_all'});
    return _json(200, {'stopped': true});
  }

  Response _handlePendingApprovals(Request req) {
    return _json(200, {
      'approvals': _pendingApprovals.values.map((a) => a.toJson()).toList(),
    });
  }

  Future<Response> _handleResolveApproval(Request req, String id) async {
    final body = await req.readAsString();
    final decoded = body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(body) as Map<String, dynamic>;
    final approved = decoded['approved'] == true;
    final ok = resolveApproval(id, approved);
    return _json(ok ? 200 : 404, {'resolved': ok, 'approved': approved});
  }

  Response _handleListTasks(Request req) {
    return _json(200, {'tasks': _queuedTasks.map((t) => t.toJson()).toList()});
  }

  Future<Response> _handleEnqueueTask(Request req) async {
    final body = jsonDecode(await req.readAsString()) as Map<String, dynamic>;
    final task = QueuedTask(
      id: 'task_${DateTime.now().millisecondsSinceEpoch}',
      title: (body['title'] as String?) ?? 'Task',
      prompt: (body['prompt'] as String?) ?? '',
      status: QueuedTaskStatus.pending,
      createdAt: DateTime.now(),
    );
    enqueueLocalTask(task);
    return _json(201, task.toJson());
  }

  Response _handleCancelTask(Request req, String id) {
    updateTaskStatus(id, QueuedTaskStatus.cancelled);
    return _json(200, {'cancelled': true});
  }

  Future<Response> _handleTriggerSchedule(Request req, String id) async {
    await onScheduleTrigger?.call(id);
    _eventBus.add({'type': 'schedule_triggered', 'id': id});
    return _json(200, {'triggered': true, 'id': id});
  }
}
