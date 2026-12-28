import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

@immutable
class FileVersionInfo {
  const FileVersionInfo({
    required this.contentHash,
    required this.mtime,
    required this.lastWriterDevice,
    required this.lastWriterTs,
  });

  final String contentHash;
  final DateTime mtime;
  final String lastWriterDevice;
  final DateTime lastWriterTs;

  Map<String, dynamic> toJson() => {
    'content_hash': contentHash,
    'mtime': mtime.toIso8601String(),
    'last_writer_device': lastWriterDevice,
    'last_writer_ts': lastWriterTs.toIso8601String(),
  };

  factory FileVersionInfo.fromJson(Map<String, dynamic> json) =>
      FileVersionInfo(
        contentHash: (json['content_hash'] as String?) ?? '',
        mtime: DateTime.tryParse((json['mtime'] as String?) ?? '') ?? DateTime.now(),
        lastWriterDevice: (json['last_writer_device'] as String?) ?? 'unknown',
        lastWriterTs:
            DateTime.tryParse((json['last_writer_ts'] as String?) ?? '') ??
            DateTime.now(),
      );
}

@immutable
class AdvisoryEditLock {
  const AdvisoryEditLock({
    required this.path,
    required this.device,
    required this.updatedAt,
  });

  final String path;
  final String device;
  final DateTime updatedAt;

  bool isExpired({Duration ttl = const Duration(seconds: 60), DateTime? now}) =>
      (now ?? DateTime.now()).difference(updatedAt) > ttl;

  Map<String, dynamic> toJson() => {
    'path': path,
    'device': device,
    'updated_at': updatedAt.toIso8601String(),
  };
}

class SaveConflictException implements Exception {
  const SaveConflictException({
    required this.path,
    required this.expectedBaseHash,
    required this.currentVersion,
    required this.currentContent,
    required this.incomingContent,
  });

  final String path;
  final String expectedBaseHash;
  final FileVersionInfo currentVersion;
  final String currentContent;
  final String incomingContent;

  @override
  String toString() =>
      'SaveConflictException($path): base=$expectedBaseHash != current=${currentVersion.contentHash} (${currentVersion.lastWriterDevice})';
}

@immutable
class MergeHunkResult {
  const MergeHunkResult({
    required this.mergedText,
    required this.conflictCount,
    required this.autoMergedCount,
  });

  final String mergedText;
  final int conflictCount;
  final int autoMergedCount;

  bool get isClean => conflictCount == 0;
}

/// Tracks per-path content hashes, writers, advisory edit locks, and 3-way merges (Feature B).
class FileVersionTracker {
  FileVersionTracker({this.lockTtl = const Duration(seconds: 60)});

  final Duration lockTtl;
  final Map<String, FileVersionInfo> _versions = {};
  final Map<String, AdvisoryEditLock> _locks = {};
  final Map<String, String> _lastContent = {};
  final Set<String> _unsavedBuffers = {};

  static String hashOf(String content) =>
      sha256.convert(utf8.encode(content)).toString().substring(0, 16);

  FileVersionInfo recordRead(
    String path,
    String content, {
    String device = 'phone',
  }) {
    final hash = hashOf(content);
    final now = DateTime.now();
    final existing = _versions[path];
    if (existing != null && existing.contentHash == hash) {
      return existing;
    }
    final info = FileVersionInfo(
      contentHash: hash,
      mtime: now,
      lastWriterDevice: existing?.lastWriterDevice ?? device,
      lastWriterTs: existing?.lastWriterTs ?? now,
    );
    _versions[path] = info;
    _lastContent[path] = content;
    return info;
  }

  FileVersionInfo? versionOf(String path) => _versions[path];

  /// Validates [baseVersionHash] before allowing save. Throws [SaveConflictException]
  /// on mismatch so callers open the Conflict Dialog.
  FileVersionInfo commitSave({
    required String path,
    required String content,
    required String writerDevice,
    String? baseVersionHash,
    bool forceOverwrite = false,
  }) {
    final current = _versions[path];
    if (!forceOverwrite &&
        current != null &&
        baseVersionHash != null &&
        baseVersionHash.isNotEmpty &&
        current.contentHash != baseVersionHash) {
      throw SaveConflictException(
        path: path,
        expectedBaseHash: baseVersionHash,
        currentVersion: current,
        currentContent: _lastContent[path] ?? '',
        incomingContent: content,
      );
    }
    final now = DateTime.now();
    final next = FileVersionInfo(
      contentHash: hashOf(content),
      mtime: now,
      lastWriterDevice: writerDevice,
      lastWriterTs: now,
    );
    _versions[path] = next;
    _lastContent[path] = content;
    releaseLock(path);
    _unsavedBuffers.remove(path);
    return next;
  }

  void touchAdvisoryLock(String path, String device, {bool isDirty = true}) {
    _locks[path] = AdvisoryEditLock(
      path: path,
      device: device,
      updatedAt: DateTime.now(),
    );
    if (isDirty) _unsavedBuffers.add(path);
  }

  void releaseLock(String path) {
    _locks.remove(path);
    _unsavedBuffers.remove(path);
  }

  AdvisoryEditLock? activeLockFor(String path, {DateTime? now}) {
    final lock = _locks[path];
    if (lock == null) return null;
    if (lock.isExpired(ttl: lockTtl, now: now)) {
      _locks.remove(path);
      return null;
    }
    return lock;
  }

  bool hasUnsavedBuffer(String path) => _unsavedBuffers.contains(path);

  /// Line-based 3-way merge: non-overlapping hunks auto-merge cleanly;
  /// overlapping hunks produce inline conflict markers for manual pick.
  static MergeHunkResult threeWayMerge({
    required String base,
    required String ours,
    required String theirs,
  }) {
    final baseLines = base.split('\n');
    final ourLines = ours.split('\n');
    final theirLines = theirs.split('\n');
    final maxLen = [baseLines.length, ourLines.length, theirLines.length]
        .reduce((a, b) => a > b ? a : b);

    final out = <String>[];
    var conflicts = 0;
    var autoMerged = 0;

    for (var i = 0; i < maxLen; i++) {
      final b = i < baseLines.length ? baseLines[i] : null;
      final o = i < ourLines.length ? ourLines[i] : null;
      final t = i < theirLines.length ? theirLines[i] : null;

      if (o == t) {
        if (o != null) out.add(o);
      } else if (o == b) {
        if (t != null) out.add(t);
        autoMerged++;
      } else if (t == b) {
        if (o != null) out.add(o);
        autoMerged++;
      } else {
        conflicts++;
        out
          ..add('<<<<<<< YOURS')
          ..add(o ?? '')
          ..add('=======')
          ..add(t ?? '')
          ..add('>>>>>>> LATEST');
      }
    }

    return MergeHunkResult(
      mergedText: out.join('\n'),
      conflictCount: conflicts,
      autoMergedCount: autoMerged,
    );
  }
}
