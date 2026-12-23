import '../features/storage/storage_backend.dart';
import '../features/storage/storage_models.dart';

/// Builds a compact architectural map of the active project (tree + top-level symbols)
/// so coding models understand the repository structure on Turn 1 without burning tokens.
class RepoMapBuilder {
  const RepoMapBuilder._();

  static final Map<String, String> _cache = {};
  static int cacheBuildCount = 0;

  static void invalidate([String? projectRelativeRoot]) {
    if (projectRelativeRoot == null) {
      _cache.clear();
    } else {
      _cache.remove(projectRelativeRoot);
    }
  }

  static const Set<String> _ignoredDirs = {
    '.git',
    '.dart_tool',
    '.gradle',
    '.codingagent',
    'build',
    'node_modules',
    '__pycache__',
    'vendor',
    '.idea',
  };

  static const Set<String> _codeExtensions = {
    'dart',
    'ts',
    'tsx',
    'js',
    'jsx',
    'py',
    'kt',
    'java',
    'go',
    'rs',
  };

  static final RegExp _symbolRe = RegExp(
    r'^\s*(?:export\s+)?(?:abstract\s+|final\s+|sealed\s+|open\s+|data\s+)?'
    r'(?:class|interface|enum|struct|def|fun|function|fn)\s+([A-Za-z_][A-Za-z0-9_]*)',
    multiLine: true,
  );

  static Future<String> build(
    StorageBackend backend, {
    String projectRelativeRoot = '',
    int maxChars = 2000,
    int maxFiles = 60,
    bool forceRefresh = false,
  }) async {
    final backendId = switch (backend) {
      LocalFsStorageBackend b => b.rootPath,
      SafStorageBackend b => b.treeUri,
      _ => identityHashCode(backend).toString(),
    };
    final cacheKey = '$backendId::$projectRelativeRoot';
    if (!forceRefresh && _cache.containsKey(cacheKey)) {
      return _cache[cacheKey]!;
    }
    cacheBuildCount++;
    final buf = StringBuffer();
    final files = <String>[];

    Future<void> walk(String dirPath, int depth) async {
      if (depth > 3 || files.length >= maxFiles) return;
      List<StorageEntry> entries;
      try {
        entries = await backend.listEntries(dirPath);
      } catch (_) {
        return;
      }
      for (final entry in entries) {
        if (files.length >= maxFiles) return;
        if (entry.isDirectory) {
          if (_ignoredDirs.contains(entry.name)) continue;
          if (projectRelativeRoot.isEmpty &&
              depth == 0 &&
              (entry.name == 'app' || entry.name == 'projects')) {
            continue;
          }
          await walk(entry.relativePath, depth + 1);
        } else {
          files.add(entry.relativePath);
        }
      }
    }

    await walk(projectRelativeRoot, 0);
    if (files.isEmpty) return '';

    final prefix = projectRelativeRoot.isEmpty ? '' : '$projectRelativeRoot/';
    for (final path in files) {
      if (buf.length >= maxChars) break;
      final rel = path.startsWith(prefix)
          ? path.substring(prefix.length)
          : path;
      final ext = rel.contains('.') ? rel.split('.').last.toLowerCase() : '';
      if (_codeExtensions.contains(ext)) {
        try {
          final text = await backend.readText(path);
          final symbols = _symbolRe
              .allMatches(text)
              .map((m) => m.group(1)!)
              .toSet()
              .take(6)
              .toList();
          if (symbols.isNotEmpty) {
            buf.writeln('- $rel [${symbols.join(', ')}]');
          } else {
            buf.writeln('- $rel');
          }
        } catch (_) {
          buf.writeln('- $rel');
        }
      } else {
        buf.writeln('- $rel');
      }
    }

    final result = buf.toString().trim();
    final bounded = result.length > maxChars
        ? result.substring(0, maxChars)
        : result;
    _cache[cacheKey] = bounded;
    return bounded;
  }
}
