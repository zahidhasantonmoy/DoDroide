import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart';

enum SubagentRole { research, coder, reviewer, browser }

@immutable
class SubagentTask {
  const SubagentTask({
    required this.id,
    required this.role,
    required this.prompt,
    required this.status,
    this.result,
  });

  final String id;
  final SubagentRole role;
  final String prompt;
  final String status;
  final String? result;
}

/// RAM-aware subagent concurrency limiter (1 concurrent on low-RAM phones, up to 3 on tablets).
class SubagentManager {
  SubagentManager({this.maxConcurrent = 1});

  final int maxConcurrent;
  int _running = 0;
  final Queue<Completer<void>> _waiters = Queue();

  int get activeCount => _running;
  int get queuedCount => _waiters.length;

  Future<T> run<T>(Future<T> Function() work) async {
    if (_running >= maxConcurrent) {
      final gate = Completer<void>();
      _waiters.addLast(gate);
      await gate.future;
    }
    _running++;
    try {
      return await work();
    } finally {
      _running--;
      if (_waiters.isNotEmpty) {
        _waiters.removeFirst().complete();
      }
    }
  }
}
