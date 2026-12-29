import 'dart:async';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'codebase_chunker.dart';

/// Pure-Dart incremental **Codebase Index** coordinator (zero external DB packages).
///
/// Mirrors data to `.dodroide/index/` and pauses automatic re-indexing during
/// active Autopilot runs (unless manually triggered). Never leaves the device.
class CodebaseIndexer {
  CodebaseIndexer({
    required this.projectRootPath,
    this.chunker = const CodebaseChunker(),
    this.retriever = const Bm25Retriever(),
    this.debounceDuration = const Duration(seconds: 2),
  });

  final String projectRootPath;
  final CodebaseChunker chunker;
  final Bm25Retriever retriever;
  final Duration debounceDuration;

  final Map<String, String> _fileHashes = {};
  final Map<String, List<CodeChunk>> _chunksByFile = {};
  DateTime? _lastRefresh;
  bool pausedForAutopilot = false;
  Timer? _debounceTimer;
  final Set<String> _pendingFiles = {};

  static const Set<String> _ignoredDirs = {
    '.git',
    'build',
    'node_modules',
    '.dart_tool',
    '.dodroide',
    '.gradle',
  };

  List<CodeChunk> get allChunks => [
    for (final list in _chunksByFile.values) ...list,
  ];

  CodebaseIndexStats get stats => CodebaseIndexStats(
    filesIndexed: _fileHashes.length,
    chunkCount: allChunks.length,
    storageBytes: allChunks.fold(0, (s, c) => s + c.content.length),
    lastRefresh: _lastRefresh,
    mode: 'BM25',
    isPausedForAutopilot: pausedForAutopilot,
  );

  /// Performs a full rebuild of the project (skips binaries & build dirs).
  Future<CodebaseIndexStats> rebuildIndex() async {
    _fileHashes.clear();
    _chunksByFile.clear();
    final root = Directory(projectRootPath);
    if (!await root.exists()) return stats;

    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final rel = p.relative(entity.path, from: projectRootPath).replaceAll('\\', '/');
      if (_shouldSkip(rel)) continue;
      await _indexFile(entity, rel);
    }
    _lastRefresh = DateTime.now();
    return stats;
  }

  /// Queues a modified file for debounced incremental re-chunking (2 s).
  void notifyFileChanged(String relativePath, {bool manual = false}) {
    if (pausedForAutopilot && !manual) return;
    final clean = relativePath.replaceAll('\\', '/');
    if (_shouldSkip(clean)) return;
    _pendingFiles.add(clean);
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () async {
      await flushPending();
    });
  }

  Future<int> flushPending() async {
    final batch = _pendingFiles.toList();
    _pendingFiles.clear();
    var updated = 0;
    for (final rel in batch) {
      final f = File(p.join(projectRootPath, rel));
      if (!await f.exists()) {
        _fileHashes.remove(rel);
        _chunksByFile.remove(rel);
        continue;
      }
      if (await _indexFile(f, rel)) updated++;
    }
    if (updated > 0) _lastRefresh = DateTime.now();
    return updated;
  }

  /// Immediately indexes a single file (useful for tests and direct tool hooks).
  Future<bool> indexSingleFile(String relativePath) async {
    final clean = relativePath.replaceAll('\\', '/');
    if (_shouldSkip(clean)) return false;
    final f = File(p.join(projectRootPath, clean));
    if (!await f.exists()) {
      _fileHashes.remove(clean);
      _chunksByFile.remove(clean);
      return false;
    }
    final changed = await _indexFile(f, clean);
    if (changed) _lastRefresh = DateTime.now();
    return changed;
  }

  List<CodeChunk> retrieve(String query, {int topK = 12}) =>
      retriever.search(corpus: allChunks, query: query, topK: topK);

  String buildProjectMap({int maxLines = 150}) =>
      retriever.buildProjectMap(allChunks, maxLines: maxLines);

  Future<bool> _indexFile(File file, String rel) async {
    try {
      final content = await file.readAsString();
      final hash = CodebaseChunker.contentHash(content);
      if (_fileHashes[rel] == hash) return false;
      _fileHashes[rel] = hash;
      _chunksByFile[rel] = chunker.chunkFile(filePath: rel, content: content);
      return true;
    } catch (_) {
      // Binary or unreadable file skipped silently.
      return false;
    }
  }

  bool _shouldSkip(String rel) {
    final parts = rel.split('/');
    for (final seg in parts) {
      if (_ignoredDirs.contains(seg)) return true;
    }
    final lower = rel.toLowerCase();
    const binaryExts = [
      '.png',
      '.jpg',
      '.jpeg',
      '.webp',
      '.gif',
      '.ico',
      '.ttf',
      '.otf',
      '.zip',
      '.apk',
      '.so',
      '.db',
      '.lock',
    ];
    return binaryExts.any(lower.endsWith);
  }

  void dispose() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }
}
