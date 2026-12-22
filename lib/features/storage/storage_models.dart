import 'package:flutter/foundation.dart';

enum StorageMode { saf, fastMode }

@immutable
class StorageEntry {
  const StorageEntry({
    required this.name,
    required this.relativePath,
    required this.isDirectory,
    required this.sizeBytes,
    required this.modifiedMs,
  });

  final String name;
  final String relativePath;
  final bool isDirectory;
  final int sizeBytes;
  final int modifiedMs;
}

@immutable
class MigrationProgress {
  const MigrationProgress({
    required this.copiedFiles,
    required this.skippedFiles,
    required this.totalFiles,
    required this.currentFile,
    this.isComplete = false,
  });

  final int copiedFiles;
  final int skippedFiles;
  final int totalFiles;
  final String currentFile;
  final bool isComplete;

  double get fraction => totalFiles == 0
      ? 1.0
      : ((copiedFiles + skippedFiles) / totalFiles).clamp(0.0, 1.0);
}

@immutable
class StorageSettingsState {
  const StorageSettingsState({
    required this.mode,
    required this.fastModeRootPath,
    this.safRootUri,
    this.safDisplayName,
    this.safPermissionGranted = false,
    this.freeSpaceBytes = -1,
    this.lastSyncAt,
    this.isBusy = false,
    this.migrationProgress,
    this.lastWriteTestOk,
  });

  final StorageMode mode;
  final String fastModeRootPath;
  final String? safRootUri;
  final String? safDisplayName;
  final bool safPermissionGranted;
  final int freeSpaceBytes;
  final DateTime? lastSyncAt;
  final bool isBusy;
  final MigrationProgress? migrationProgress;
  final bool? lastWriteTestOk;

  bool get isLowDisk =>
      freeSpaceBytes >= 0 && freeSpaceBytes < 200 * 1024 * 1024;

  String get activeDisplayPath => mode == StorageMode.saf && safRootUri != null
      ? (safDisplayName ?? safRootUri!)
      : fastModeRootPath;

  String get freeSpaceLabel {
    if (freeSpaceBytes < 0) return '—';
    const mb = 1024 * 1024;
    const gb = 1024 * mb;
    if (freeSpaceBytes >= gb) {
      return '${(freeSpaceBytes / gb).toStringAsFixed(1)} GB';
    }
    return '${(freeSpaceBytes / mb).toStringAsFixed(0)} MB';
  }

  StorageSettingsState copyWith({
    StorageMode? mode,
    String? fastModeRootPath,
    String? safRootUri,
    String? safDisplayName,
    bool? safPermissionGranted,
    int? freeSpaceBytes,
    DateTime? lastSyncAt,
    bool? isBusy,
    MigrationProgress? migrationProgress,
    bool clearMigration = false,
    bool? lastWriteTestOk,
  }) {
    return StorageSettingsState(
      mode: mode ?? this.mode,
      fastModeRootPath: fastModeRootPath ?? this.fastModeRootPath,
      safRootUri: safRootUri ?? this.safRootUri,
      safDisplayName: safDisplayName ?? this.safDisplayName,
      safPermissionGranted: safPermissionGranted ?? this.safPermissionGranted,
      freeSpaceBytes: freeSpaceBytes ?? this.freeSpaceBytes,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      isBusy: isBusy ?? this.isBusy,
      migrationProgress: clearMigration
          ? null
          : (migrationProgress ?? this.migrationProgress),
      lastWriteTestOk: lastWriteTestOk ?? this.lastWriteTestOk,
    );
  }

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'fastModeRootPath': fastModeRootPath,
    'safRootUri': safRootUri,
    'safDisplayName': safDisplayName,
    'lastSyncAt': lastSyncAt?.toIso8601String(),
  };

  factory StorageSettingsState.fromJson(
    Map<String, dynamic> json,
    String fallbackFastRoot,
  ) {
    final modeStr = json['mode'] as String?;
    return StorageSettingsState(
      mode: modeStr == StorageMode.saf.name
          ? StorageMode.saf
          : StorageMode.fastMode,
      fastModeRootPath:
          (json['fastModeRootPath'] as String?) ?? fallbackFastRoot,
      safRootUri: json['safRootUri'] as String?,
      safDisplayName: json['safDisplayName'] as String?,
      lastSyncAt: json['lastSyncAt'] != null
          ? DateTime.tryParse(json['lastSyncAt'] as String)
          : null,
    );
  }
}
