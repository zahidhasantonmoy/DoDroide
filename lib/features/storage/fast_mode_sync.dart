import 'storage_backend.dart';
import 'storage_models.dart';

/// Incrementally mirrors files between App-Private Fast Mode (Path C) and SAF (Path B).
class FastModeSync {
  const FastModeSync._();

  static Stream<MigrationProgress> syncDirectory({
    required StorageBackend source,
    required StorageBackend destination,
    String relativeRoot = '',
  }) async* {
    final files = <StorageEntry>[];
    await _collectFiles(source, relativeRoot, files);

    final total = files.length;
    var copied = 0;
    var skipped = 0;

    if (total == 0) {
      yield const MigrationProgress(
        copiedFiles: 0,
        skippedFiles: 0,
        totalFiles: 0,
        currentFile: '',
        isComplete: true,
      );
      return;
    }

    final destIndexCache = <String, Map<String, StorageEntry>>{};

    for (final file in files) {
      final parent = file.relativePath.contains('/')
          ? file.relativePath.substring(0, file.relativePath.lastIndexOf('/'))
          : '';
      if (parent.isNotEmpty) {
        await destination.ensureDirectory(parent);
      }

      final siblings = destIndexCache[parent] ??= {
        for (final entry in await destination.listEntries(parent))
          entry.name: entry,
      };
      final existing = siblings[file.name];
      final unchanged =
          existing != null &&
          !existing.isDirectory &&
          existing.sizeBytes == file.sizeBytes &&
          existing.modifiedMs >= file.modifiedMs;

      if (unchanged) {
        skipped++;
      } else {
        final bytes = await source.readBytes(file.relativePath);
        await destination.writeBytes(file.relativePath, bytes);
        copied++;
      }

      yield MigrationProgress(
        copiedFiles: copied,
        skippedFiles: skipped,
        totalFiles: total,
        currentFile: file.relativePath,
      );
    }

    yield MigrationProgress(
      copiedFiles: copied,
      skippedFiles: skipped,
      totalFiles: total,
      currentFile: '',
      isComplete: true,
    );
  }

  static Future<void> _collectFiles(
    StorageBackend backend,
    String relativeDir,
    List<StorageEntry> out,
  ) async {
    final entries = await backend.listEntries(relativeDir);
    for (final entry in entries) {
      if (entry.isDirectory) {
        await _collectFiles(backend, entry.relativePath, out);
      } else {
        out.add(entry);
      }
    }
  }
}
