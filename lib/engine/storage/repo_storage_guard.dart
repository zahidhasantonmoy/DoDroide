import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

enum GitCloneMode { shallow, partial, full }

@immutable
class PreCloneCheckResult {
  const PreCloneCheckResult({
    required this.repoSizeBytes,
    required this.freeSpaceBytes,
    required this.needsWarning,
    required this.freeSpaceFraction,
    required this.recommendedMode,
  });

  final int repoSizeBytes;
  final int freeSpaceBytes;
  final bool needsWarning;
  final double freeSpaceFraction;
  final GitCloneMode recommendedMode;

  String get repoSizeLabel => formatBytes(repoSizeBytes);
  String get pctLabel => '${(freeSpaceFraction * 100).round()}%';

  static String formatBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).round()} MB';
    }
    return '${(bytes / 1024).round()} KB';
  }
}

@immutable
class RepoHealthReport {
  const RepoHealthReport({
    required this.repoBytes,
    required this.checkpointsBytes,
    required this.indexBytes,
    required this.freeBytes,
    required this.topDirectories,
    required this.isOnSafSdCard,
  });

  final int repoBytes;
  final int checkpointsBytes;
  final int indexBytes;
  final int freeBytes;
  final List<({String name, int bytes})> topDirectories;
  final bool isOnSafSdCard;

  bool get isLowStorage => freeBytes < RepoStorageGuard.lowStoragePauseBytes;
}

/// Large Repo & Storage Reality evaluator (Feature E).
class RepoStorageGuard {
  static const int oneGbBytes = 1024 * 1024 * 1024;
  static const int lowStoragePauseBytes = 200 * 1024 * 1024; // 200 MB

  static PreCloneCheckResult evaluatePreClone({
    required int repoSizeBytes,
    required int freeSpaceBytes,
  }) {
    final safeFree = freeSpaceBytes <= 0 ? 1 : freeSpaceBytes;
    final fraction = (repoSizeBytes / safeFree).clamp(0.0, 1.0);
    final warn = repoSizeBytes > oneGbBytes || fraction > 0.5;
    return PreCloneCheckResult(
      repoSizeBytes: repoSizeBytes,
      freeSpaceBytes: freeSpaceBytes,
      needsWarning: warn,
      freeSpaceFraction: fraction,
      recommendedMode: warn ? GitCloneMode.partial : GitCloneMode.full,
    );
  }

  static bool shouldPauseForStorage(int freeSpaceBytes) =>
      freeSpaceBytes >= 0 && freeSpaceBytes < lowStoragePauseBytes;

  static Future<RepoHealthReport> scanRepo(
    String projectRootPath, {
    required int freeBytes,
    bool isOnSafSdCard = false,
  }) async {
    final root = Directory(projectRootPath);
    if (!await root.exists()) {
      return RepoHealthReport(
        repoBytes: 0,
        checkpointsBytes: 0,
        indexBytes: 0,
        freeBytes: freeBytes,
        topDirectories: const [],
        isOnSafSdCard: isOnSafSdCard,
      );
    }

    var totalBytes = 0;
    var cpBytes = 0;
    var idxBytes = 0;
    final dirTotals = <String, int>{};

    await for (final entity in root.list(followLinks: false)) {
      final name = p.basename(entity.path);
      final size = await _sizeOf(entity);
      totalBytes += size;
      if (entity is Directory) {
        if (name == '.dodroide') {
          cpBytes = await _sizeOf(Directory(p.join(entity.path, 'checkpoints')));
          idxBytes = await _sizeOf(Directory(p.join(entity.path, 'index')));
        }
        dirTotals[name] = size;
      }
    }

    final sorted = dirTotals.entries
        .map((e) => (name: e.key, bytes: e.value))
        .toList()
      ..sort((a, b) => b.bytes.compareTo(a.bytes));

    return RepoHealthReport(
      repoBytes: totalBytes,
      checkpointsBytes: cpBytes,
      indexBytes: idxBytes,
      freeBytes: freeBytes,
      topDirectories: sorted.take(5).toList(),
      isOnSafSdCard: isOnSafSdCard,
    );
  }

  static Future<int> _sizeOf(FileSystemEntity entity) async {
    try {
      if (entity is File) return await entity.length();
      if (entity is Directory && await entity.exists()) {
        var sum = 0;
        await for (final child in entity.list(recursive: true, followLinks: false)) {
          if (child is File) {
            sum += await child.length();
          }
        }
        return sum;
      }
    } catch (_) {}
    return 0;
  }
}
