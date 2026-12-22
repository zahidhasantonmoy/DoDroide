import 'dart:async';
import 'dart:io';
import 'package:path/path.dart' as p;

/// Lightweight async rotating file logger for app/logs/ without blocking the UI isolate.
class RotatingLogger {
  RotatingLogger({
    required this.logDirectoryPath,
    this.maxFileBytes = 5 * 1024 * 1024,
    this.maxTotalBytes = 50 * 1024 * 1024,
  });

  final String logDirectoryPath;
  final int maxFileBytes;
  final int maxTotalBytes;

  Future<void> writeCrashReport(
    Object error,
    StackTrace stack, {
    String? context,
  }) async {
    final now = DateTime.now();
    final dateTag = _formatDate(now);
    final fileName = 'crash-$dateTag.txt';
    final entry = StringBuffer()
      ..writeln('=== DoDroide Crash Report (${now.toIso8601String()}) ===')
      ..writeln('Context: ${context ?? 'uncaught'}')
      ..writeln('Error: $error')
      ..writeln('Stack:')
      ..writeln(stack.toString())
      ..writeln('==================================================')
      ..writeln();

    await _appendSafe(fileName, entry.toString());
  }

  Future<void> writeInfo(String category, String message) async {
    final now = DateTime.now();
    final dateTag = _formatDate(now);
    final line = '[${now.toIso8601String()}] [$category] $message\n';
    await _appendSafe('app-$dateTag.log', line);
  }

  Future<void> _appendSafe(String fileName, String content) async {
    try {
      final dir = Directory(logDirectoryPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final file = File(p.join(dir.path, fileName));
      await file.writeAsString(content, mode: FileMode.append, flush: true);

      final length = await file.length();
      if (length > maxFileBytes) {
        final rotated = File(
          p.join(
            dir.path,
            '${fileName}_${DateTime.now().millisecondsSinceEpoch}.bak',
          ),
        );
        await file.rename(rotated.path);
      }
      await _enforceCap(dir);
    } catch (_) {
      // Never throw from logger.
    }
  }

  Future<void> _enforceCap(Directory dir) async {
    final entities = await dir
        .list()
        .where((e) => e is File)
        .cast<File>()
        .toList();
    if (entities.length <= 3) return;
    final stats = <MapEntry<File, FileStat>>[];
    var total = 0;
    for (final f in entities) {
      final st = await f.stat();
      total += st.size;
      stats.add(MapEntry(f, st));
    }
    if (total <= maxTotalBytes) return;
    stats.sort((a, b) => a.value.modified.compareTo(b.value.modified));
    for (final item in stats) {
      if (total <= maxTotalBytes) break;
      total -= item.value.size;
      await item.key.delete();
    }
  }

  String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y$m$d';
  }
}
