import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class ToolchainStatus {
  const ToolchainStatus({
    required this.shell,
    required this.hasBash,
    required this.hasGit,
    required this.hasPython,
    required this.hasNode,
    required this.hasBusybox,
    required this.hasSystemSh,
  });

  factory ToolchainStatus.fallback() => const ToolchainStatus(
    shell: '/system/bin/sh',
    hasBash: false,
    hasGit: false,
    hasPython: false,
    hasNode: false,
    hasBusybox: false,
    hasSystemSh: true,
  );

  final String shell;
  final bool hasBash;
  final bool hasGit;
  final bool hasPython;
  final bool hasNode;
  final bool hasBusybox;
  final bool hasSystemSh;
}

class OneShotCommandResult {
  const OneShotCommandResult({
    required this.exitCode,
    required this.output,
    this.timedOut = false,
  });

  final int exitCode;
  final String output;
  final bool timedOut;
}

class PtyChannel {
  const PtyChannel({MethodChannel? methodChannel, EventChannel? outputChannel})
    : _method = methodChannel ?? const MethodChannel('com.dodroide.app/pty'),
      _output =
          outputChannel ?? const EventChannel('com.dodroide.app/pty_output');

  final MethodChannel _method;
  final EventChannel _output;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Stream<({String id, String data})> get outputStream {
    if (!_isAndroid) return const Stream.empty();
    return _output.receiveBroadcastStream().map((event) {
      final map = Map<String, dynamic>.from(event as Map);
      return (
        id: (map['id'] as String?) ?? '',
        data: (map['data'] as String?) ?? '',
      );
    });
  }

  Future<ToolchainStatus> getToolchainStatus() async {
    if (!_isAndroid) return ToolchainStatus.fallback();
    try {
      final raw = await _method.invokeMapMethod<String, dynamic>(
        'getToolchainStatus',
      );
      if (raw == null) return ToolchainStatus.fallback();
      return ToolchainStatus(
        shell: (raw['shell'] as String?) ?? '/system/bin/sh',
        hasBash: (raw['bash'] as bool?) ?? false,
        hasGit: (raw['git'] as bool?) ?? false,
        hasPython: (raw['python'] as bool?) ?? false,
        hasNode: (raw['node'] as bool?) ?? false,
        hasBusybox: (raw['busybox'] as bool?) ?? false,
        hasSystemSh: (raw['systemSh'] as bool?) ?? false,
      );
    } catch (_) {
      return ToolchainStatus.fallback();
    }
  }

  Future<bool> createSession({
    required String id,
    String? cwd,
    int rows = 24,
    int cols = 80,
  }) async {
    if (!_isAndroid) return false;
    try {
      final raw = await _method.invokeMapMethod<String, dynamic>(
        'createSession',
        {'id': id, 'cwd': cwd, 'rows': rows, 'cols': cols},
      );
      return raw != null;
    } catch (_) {
      return false;
    }
  }

  Future<void> writeInput(String id, String data) async {
    if (!_isAndroid) return;
    try {
      await _method.invokeMethod<bool>('writeInput', {'id': id, 'data': data});
    } catch (_) {}
  }

  Future<void> resize(String id, int rows, int cols) async {
    if (!_isAndroid) return;
    try {
      await _method.invokeMethod<bool>('resize', {
        'id': id,
        'rows': rows,
        'cols': cols,
      });
    } catch (_) {}
  }

  Future<void> killSession(String id) async {
    if (!_isAndroid) return;
    try {
      await _method.invokeMethod<bool>('killSession', {'id': id});
    } catch (_) {}
  }

  Future<OneShotCommandResult> runOneShot({
    required String command,
    String? cwd,
    int timeoutSec = 30,
  }) async {
    if (!_isAndroid) {
      return OneShotCommandResult(
        exitCode: 0,
        output: '[desktop/test stub] Executed: $command\n',
      );
    }
    try {
      final raw = await _method.invokeMapMethod<String, dynamic>('runOneShot', {
        'command': command,
        'cwd': cwd,
        'timeoutSec': timeoutSec,
      });
      if (raw == null) {
        return const OneShotCommandResult(
          exitCode: -1,
          output: 'No response from PTY plugin.',
        );
      }
      return OneShotCommandResult(
        exitCode: (raw['exitCode'] as int?) ?? -1,
        output: (raw['output'] as String?) ?? '',
        timedOut: (raw['timedOut'] as bool?) ?? false,
      );
    } catch (e) {
      return OneShotCommandResult(exitCode: -1, output: 'Command error: $e');
    }
  }
}
