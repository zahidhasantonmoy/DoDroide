import 'package:http/http.dart' as http;
import '../../core/security/path_sandbox.dart';
import '../../features/storage/storage_backend.dart';
import 'snapshot_manager.dart';

typedef CommandExecutorHook = Future<String> Function(String command);

/// Canonical OpenAI-compatible tool definitions and sandboxed executors.
class AgentTools {
  AgentTools({
    required this.backend,
    required this.projectRelativeRoot,
    required this.snapshots,
    this.commandHook,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final StorageBackend backend;
  final String projectRelativeRoot;
  final SnapshotManager snapshots;
  final CommandExecutorHook? commandHook;
  final http.Client _http;

  static const int maxReadBytes = 64 * 1024;
  static const int maxFetchBytes = 32 * 1024;

  static List<Map<String, dynamic>> schemas() => [
    _schema(
      'read_file',
      'Read text contents of a project file.',
      {
        'path': {
          'type': 'string',
          'description': 'Relative path inside the project.',
        },
      },
      ['path'],
    ),
    _schema(
      'write_file',
      'Create or overwrite a file in the project.',
      {
        'path': {'type': 'string'},
        'content': {'type': 'string'},
      },
      ['path', 'content'],
    ),
    _schema(
      'edit_file',
      'Replace an exact text block inside an existing file.',
      {
        'path': {'type': 'string'},
        'target': {'type': 'string'},
        'replacement': {'type': 'string'},
      },
      ['path', 'target', 'replacement'],
    ),
    _schema('list_dir', 'List files and folders inside a project directory.', {
      'path': {'type': 'string'},
    }, const []),
    _schema(
      'search_files',
      'Search text across project files.',
      {
        'query': {'type': 'string'},
      },
      ['query'],
    ),
    _schema(
      'web_fetch',
      'Fetch text content from an HTTPS URL.',
      {
        'url': {'type': 'string'},
      },
      ['url'],
    ),
    _schema(
      'run_command',
      'Run a shell command in the project terminal.',
      {
        'command': {'type': 'string'},
      },
      ['command'],
    ),
  ];

  static Map<String, dynamic> _schema(
    String name,
    String description,
    Map<String, dynamic> properties,
    List<String> required,
  ) {
    return {
      'type': 'function',
      'function': {
        'name': name,
        'description': description,
        'parameters': {
          'type': 'object',
          'properties': properties,
          'required': required,
        },
      },
    };
  }

  String _scoped(String rel) {
    final clean = PathSandbox.normalizeRelative(rel);
    if (projectRelativeRoot.isEmpty) return clean;
    return clean.isEmpty ? projectRelativeRoot : '$projectRelativeRoot/$clean';
  }

  Future<String> execute(String name, Map<String, dynamic> args) async {
    switch (name) {
      case 'read_file':
        final path = (args['path'] as String?) ?? '';
        final content = await backend.readText(_scoped(path));
        return content.length > maxReadBytes
            ? '${content.substring(0, maxReadBytes)}\n...[truncated]'
            : content;

      case 'write_file':
        final rel = PathSandbox.normalizeRelative(
          (args['path'] as String?) ?? '',
        );
        final content = (args['content'] as String?) ?? '';
        await snapshots.recordBeforeWrite(rel, content);
        await backend.writeText(_scoped(rel), content);
        return 'Wrote $rel (${content.length} chars).';

      case 'edit_file':
        final rel = PathSandbox.normalizeRelative(
          (args['path'] as String?) ?? '',
        );
        final target = (args['target'] as String?) ?? '';
        final replacement = (args['replacement'] as String?) ?? '';
        final full = _scoped(rel);
        final original = await backend.readText(full);
        if (!original.contains(target)) {
          return 'Error: target block not found in $rel.';
        }
        final updated = original.replaceFirst(target, replacement);
        await snapshots.recordBeforeWrite(rel, updated);
        await backend.writeText(full, updated);
        return 'Edited $rel successfully.';

      case 'list_dir':
        final rel = (args['path'] as String?) ?? '';
        final entries = await backend.listEntries(_scoped(rel));
        if (entries.isEmpty) return '(empty directory)';
        return entries
            .map((e) => '${e.isDirectory ? '[dir]' : '[file]'} ${e.name}')
            .join('\n');

      case 'search_files':
        final query = ((args['query'] as String?) ?? '').toLowerCase();
        if (query.isEmpty) return 'Error: empty query.';
        final matches = <String>[];
        await _searchRecursive('', query, matches, maxMatches: 30);
        return matches.isEmpty
            ? 'No matches for "$query".'
            : matches.join('\n');

      case 'web_fetch':
        final urlStr = (args['url'] as String?) ?? '';
        final uri = Uri.parse(urlStr);
        if (uri.scheme != 'https') {
          return 'Error: only HTTPS URLs are permitted.';
        }
        final resp = await _http.get(uri).timeout(const Duration(seconds: 15));
        final text = resp.body;
        return text.length > maxFetchBytes
            ? '${text.substring(0, maxFetchBytes)}\n...[truncated]'
            : text;

      case 'run_command':
        final cmd = (args['command'] as String?) ?? '';
        if (commandHook != null) {
          return await commandHook!(cmd);
        }
        return 'Terminal PTY bridge activates in Phase 6 (requested: $cmd).';

      default:
        return 'Unknown tool: $name';
    }
  }

  Future<void> _searchRecursive(
    String relDir,
    String queryLower,
    List<String> out, {
    required int maxMatches,
  }) async {
    if (out.length >= maxMatches) return;
    final entries = await backend.listEntries(_scoped(relDir));
    for (final entry in entries) {
      if (out.length >= maxMatches) return;
      if (entry.name.startsWith('.codingagent') || entry.name == '.git') {
        continue;
      }
      final childRel = relDir.isEmpty ? entry.name : '$relDir/${entry.name}';
      if (entry.isDirectory) {
        await _searchRecursive(
          childRel,
          queryLower,
          out,
          maxMatches: maxMatches,
        );
      } else if (entry.sizeBytes < 256 * 1024) {
        try {
          final text = await backend.readText(_scoped(childRel));
          final lines = text.split('\n');
          for (var i = 0; i < lines.length; i++) {
            if (lines[i].toLowerCase().contains(queryLower)) {
              out.add('$childRel:${i + 1}: ${lines[i].trim()}');
              if (out.length >= maxMatches) return;
            }
          }
        } catch (_) {}
      }
    }
  }
}
