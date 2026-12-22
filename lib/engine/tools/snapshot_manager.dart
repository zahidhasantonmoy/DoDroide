import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../features/storage/storage_backend.dart';

@immutable
class FileSnapshot {
  const FileSnapshot({
    required this.id,
    required this.relativePath,
    required this.existedBefore,
    required this.previousContent,
    required this.newContent,
    required this.createdAt,
  });

  final String id;
  final String relativePath;
  final bool existedBefore;
  final String? previousContent;
  final String? newContent;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'relativePath': relativePath,
    'existedBefore': existedBefore,
    'previousContent': previousContent,
    'newContent': newContent,
    'createdAt': createdAt.toIso8601String(),
  };
}

/// Captures pre-modification snapshots into `.codingagent/snapshots/` for `/undo` and `/redo`.
class SnapshotManager {
  SnapshotManager(this._backend, {required this.projectRelativeRoot});

  final StorageBackend _backend;
  final String projectRelativeRoot;
  final List<FileSnapshot> _undoStack = [];
  final List<FileSnapshot> _redoStack = [];

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  int get undoCount => _undoStack.length;

  Future<FileSnapshot> recordBeforeWrite(
    String relativePath,
    String newContent,
  ) async {
    final fullPath = projectRelativeRoot.isEmpty
        ? relativePath
        : '$projectRelativeRoot/$relativePath';
    final existed = await _backend.exists(fullPath);
    String? prev;
    if (existed) {
      prev = await _backend.readText(fullPath);
    }

    final snap = FileSnapshot(
      id: 'snap_${DateTime.now().microsecondsSinceEpoch}',
      relativePath: relativePath,
      existedBefore: existed,
      previousContent: prev,
      newContent: newContent,
      createdAt: DateTime.now(),
    );
    _undoStack.add(snap);
    _redoStack.clear();

    final snapDir = projectRelativeRoot.isEmpty
        ? '.codingagent/snapshots'
        : '$projectRelativeRoot/.codingagent/snapshots';
    await _backend.writeText(
      '$snapDir/${snap.id}.json',
      jsonEncode(snap.toJson()),
    );
    return snap;
  }

  Future<String?> undoLast() async {
    if (_undoStack.isEmpty) return null;
    final snap = _undoStack.removeLast();
    final fullPath = projectRelativeRoot.isEmpty
        ? snap.relativePath
        : '$projectRelativeRoot/${snap.relativePath}';
    if (snap.existedBefore && snap.previousContent != null) {
      await _backend.writeText(fullPath, snap.previousContent!);
    } else {
      await _backend.deletePath(fullPath);
    }
    _redoStack.add(snap);
    return snap.relativePath;
  }

  Future<String?> redoLast() async {
    if (_redoStack.isEmpty) return null;
    final snap = _redoStack.removeLast();
    final fullPath = projectRelativeRoot.isEmpty
        ? snap.relativePath
        : '$projectRelativeRoot/${snap.relativePath}';
    if (snap.newContent != null) {
      await _backend.writeText(fullPath, snap.newContent!);
    }
    _undoStack.add(snap);
    return snap.relativePath;
  }
}
