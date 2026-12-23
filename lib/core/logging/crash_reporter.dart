import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'rotating_logger.dart';

/// Manages the unclean-exit sentinel (Safe Mode trigger) and crash log persistence.
class CrashReporter {
  CrashReporter._(this._logger, this._sentinelFile);

  final RotatingLogger _logger;
  final File _sentinelFile;
  bool _hadPreviousUncleanExit = false;

  bool get hadPreviousUncleanExit => _hadPreviousUncleanExit;

  static Future<CrashReporter> create() async {
    String basePath;
    try {
      final dir = await getApplicationSupportDirectory();
      basePath = dir.path;
    } catch (_) {
      basePath = Directory.systemTemp.path;
    }

    final logsPath = p.join(basePath, 'DoDroide', 'app', 'logs');
    final cacheDir = Directory(p.join(basePath, 'DoDroide', 'app', 'cache'));
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }

    final sentinel = File(p.join(cacheDir.path, '.running_sentinel'));
    final reporter = CrashReporter._(
      RotatingLogger(logDirectoryPath: logsPath),
      sentinel,
    );
    reporter._hadPreviousUncleanExit = await sentinel.exists();

    if (!kDebugMode) {
      // Mark session active in release/profile; in debug hot-restart skips dispose.
      await sentinel.writeAsString(
        DateTime.now().toIso8601String(),
        flush: true,
      );
    }
    return reporter;
  }

  Future<void> clearSafeModeFlag() async {
    _hadPreviousUncleanExit = false;
    try {
      if (await _sentinelFile.exists()) {
        await _sentinelFile.delete();
      }
    } catch (_) {}
  }

  Future<void> markCleanExit() async {
    await clearSafeModeFlag();
  }

  /// Marks the running sentinel clean when backgrounded or active when resumed.
  static Future<void> setSentinelActive(bool active) async {
    if (kDebugMode) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final cacheDir = Directory(p.join(dir.path, 'DoDroide', 'app', 'cache'));
      final sentinel = File(p.join(cacheDir.path, '.running_sentinel'));
      if (active) {
        if (!await cacheDir.exists()) await cacheDir.create(recursive: true);
        await sentinel.writeAsString(
          DateTime.now().toIso8601String(),
          flush: true,
        );
      } else if (await sentinel.exists()) {
        await sentinel.delete();
      }
    } catch (_) {}
  }

  Future<void> recordError(
    Object error,
    StackTrace stack, {
    String? context,
  }) async {
    await _logger.writeCrashReport(error, stack, context: context);
  }
}
