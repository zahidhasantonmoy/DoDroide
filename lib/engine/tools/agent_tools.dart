import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../core/security/path_sandbox.dart';
import '../../features/storage/storage_backend.dart';
import '../key_pool_store.dart';
import 'snapshot_manager.dart';

typedef CommandExecutorHook = Future<String> Function(String command);
typedef BrowserOpenHook = Future<void> Function(String url);

/// Canonical OpenAI-compatible tool definitions and sandboxed executors
/// featuring line-numbered `read_file`, 3-tier precision `edit_file`,
/// `browser_open`, and auto-wired `web_search` (Tavily -> Exa -> Firecrawl -> Linkup).
class AgentTools {
  AgentTools({
    required this.backend,
    required this.projectRelativeRoot,
    required this.snapshots,
    this.commandHook,
    this.browserOpenHook,
    this.searchEndpoints = const [],
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final StorageBackend backend;
  final String projectRelativeRoot;
  final SnapshotManager snapshots;
  final CommandExecutorHook? commandHook;
  final BrowserOpenHook? browserOpenHook;
  final List<SearchEndpoint> searchEndpoints;
  final http.Client _http;

  static const int maxReadBytes = 64 * 1024;
  static const int maxFetchBytes = 32 * 1024;

  static List<Map<String, dynamic>> schemas() => [
    _schema(
      'read_file',
      'Read text contents of a project file with line numbers (optional start_line/end_line).',
      {
        'path': {
          'type': 'string',
          'description': 'Relative path inside the project.',
        },
        'start_line': {
          'type': 'integer',
          'description': 'Optional 1-based start line.',
        },
        'end_line': {
          'type': 'integer',
          'description': 'Optional 1-based end line (inclusive).',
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
      'Surgically replace a block inside an existing file (exact match, whitespace-tolerant match, or start_line/end_line range).',
      {
        'path': {'type': 'string'},
        'target': {'type': 'string'},
        'replacement': {'type': 'string'},
        'start_line': {'type': 'integer'},
        'end_line': {'type': 'integer'},
      },
      ['path', 'replacement'],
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
      'web_search',
      'Search the web using configured Tavily/Exa/Firecrawl/Linkup API keys.',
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
      'browser_open',
      'Open an HTTP/HTTPS URL inside DoDroide\'s in-app Browser Agent for live viewing and API capture.',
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
        final lines = content.split('\n');
        final startLine = ((args['start_line'] as num?)?.toInt() ?? 1).clamp(
          1,
          lines.isEmpty ? 1 : lines.length,
        );
        final endLine = ((args['end_line'] as num?)?.toInt() ?? lines.length)
            .clamp(startLine, lines.isEmpty ? 1 : lines.length);
        final buf = StringBuffer();
        for (var i = startLine - 1; i < endLine; i++) {
          buf.writeln('${i + 1}: ${lines[i]}');
          if (buf.length > maxReadBytes) {
            buf.writeln('...[truncated]');
            break;
          }
        }
        return buf.toString();

      case 'write_file':
        final rel = PathSandbox.normalizeRelative(
          (args['path'] as String?) ?? '',
        );
        final content = (args['content'] as String?) ?? '';
        await snapshots.recordBeforeWrite(rel, content);
        await backend.writeText(_scoped(rel), content);
        return 'Wrote $rel (${content.length} chars).';

      case 'edit_file':
        return _executeEditFile(args);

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

      case 'web_search':
        return _executeWebSearch((args['query'] as String?) ?? '');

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

      case 'browser_open':
        final rawUrl = ((args['url'] as String?) ?? '').trim();
        if (rawUrl.isEmpty) return 'Error: empty URL.';
        final normalized = rawUrl.contains('://') ? rawUrl : 'https://$rawUrl';
        final uri = Uri.tryParse(normalized);
        if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
          return 'Error: only http:// or https:// URLs can be opened.';
        }
        if (browserOpenHook != null) {
          await browserOpenHook!(normalized);
          return 'Opened $normalized in DoDroide Browser Agent.';
        }
        return 'Browser Agent hook unavailable (requested: $normalized).';

      case 'run_command':
        final cmd = (args['command'] as String?) ?? '';
        if (commandHook != null) {
          return await commandHook!(cmd);
        }
        return 'Terminal PTY bridge unavailable (requested: $cmd).';

      default:
        return 'Unknown tool: $name';
    }
  }

  Future<String> _executeEditFile(Map<String, dynamic> args) async {
    final rel = PathSandbox.normalizeRelative((args['path'] as String?) ?? '');
    final target = (args['target'] as String?) ?? '';
    final replacement = (args['replacement'] as String?) ?? '';
    final startLine = (args['start_line'] as num?)?.toInt();
    final endLine = (args['end_line'] as num?)?.toInt();
    final full = _scoped(rel);
    final original = await backend.readText(full);

    // Tier 1: Exact match
    if (target.isNotEmpty && original.contains(target)) {
      final updated = original.replaceFirst(target, replacement);
      await snapshots.recordBeforeWrite(rel, updated);
      await backend.writeText(full, updated);
      return 'Edited $rel (exact match).';
    }

    // Tier 2: Line-ending (\r\n vs \n) & trailing-whitespace tolerant match
    if (target.isNotEmpty) {
      final normOrigLines = original
          .replaceAll('\r\n', '\n')
          .split('\n')
          .map((l) => l.trimRight())
          .toList();
      final normTargetLines = target
          .replaceAll('\r\n', '\n')
          .split('\n')
          .map((l) => l.trimRight())
          .toList();
      final origLines = original.replaceAll('\r\n', '\n').split('\n');
      for (var i = 0; i <= normOrigLines.length - normTargetLines.length; i++) {
        var matched = true;
        for (var j = 0; j < normTargetLines.length; j++) {
          if (normOrigLines[i + j] != normTargetLines[j]) {
            matched = false;
            break;
          }
        }
        if (matched) {
          final updatedLines = [
            ...origLines.sublist(0, i),
            ...replacement.replaceAll('\r\n', '\n').split('\n'),
            ...origLines.sublist(i + normTargetLines.length),
          ];
          final updated = updatedLines.join('\n');
          await snapshots.recordBeforeWrite(rel, updated);
          await backend.writeText(full, updated);
          return 'Edited $rel (normalized match at line ${i + 1}).';
        }
      }
    }

    // Tier 3: Line-range replacement
    if (startLine != null && endLine != null && startLine >= 1) {
      final origLines = original.replaceAll('\r\n', '\n').split('\n');
      if (startLine <= origLines.length && endLine >= startLine) {
        final safeEnd = endLine.clamp(startLine, origLines.length);
        final updatedLines = [
          ...origLines.sublist(0, startLine - 1),
          ...replacement.replaceAll('\r\n', '\n').split('\n'),
          ...origLines.sublist(safeEnd),
        ];
        final updated = updatedLines.join('\n');
        await snapshots.recordBeforeWrite(rel, updated);
        await backend.writeText(full, updated);
        return 'Edited $rel (lines $startLine–$safeEnd).';
      }
    }

    // Helpful diagnostic for self-correction
    final hint = target.isNotEmpty
        ? _findClosestLineHint(original, target)
        : 'Provide target text or valid start_line/end_line.';
    return 'Error: target block not found in $rel. $hint';
  }

  String _findClosestLineHint(String original, String target) {
    final firstLine = target
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    if (firstLine.isEmpty) return 'Read the file first with read_file.';
    final lines = original.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].contains(
        firstLine.substring(0, firstLine.length.clamp(1, 24)),
      )) {
        return 'Closest match near line ${i + 1}: "${lines[i].trim()}"';
      }
    }
    return 'File has ${lines.length} lines. Call read_file to inspect exact text.';
  }

  Future<String> _executeWebSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return 'Error: empty search query.';
    if (searchEndpoints.isEmpty) {
      return 'No search API keys configured (import Tavily/Exa/Firecrawl/Linkup via FreeLLMAPI JSON).';
    }

    for (final ep in searchEndpoints) {
      try {
        final uri = Uri.parse(ep.baseUrl);
        final Map<String, String> headers;
        final Map<String, dynamic> body;

        switch (ep.platform) {
          case 'tavily':
            headers = {'Content-Type': 'application/json'};
            body = {'api_key': ep.apiKey, 'query': trimmed, 'max_results': 5};
          case 'exa':
            headers = {
              'Content-Type': 'application/json',
              'x-api-key': ep.apiKey,
            };
            body = {'query': trimmed, 'numResults': 5};
          case 'firecrawl':
            headers = {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${ep.apiKey}',
            };
            body = {'query': trimmed, 'limit': 5};
          default:
            headers = {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${ep.apiKey}',
            };
            body = {'q': trimmed, 'query': trimmed};
        }

        final resp = await _http
            .post(uri, headers: headers, body: jsonEncode(body))
            .timeout(const Duration(seconds: 15));
        if (resp.statusCode < 200 || resp.statusCode >= 300) continue;

        final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
        final rawResults =
            (decoded['results'] ?? decoded['data'] ?? const []) as List;
        if (rawResults.isEmpty) continue;

        final buf = StringBuffer('Search results (${ep.platform}):\n');
        for (final r in rawResults.take(5)) {
          if (r is! Map) continue;
          final title = (r['title'] ?? '').toString();
          final url = (r['url'] ?? '').toString();
          final snippet =
              (r['content'] ?? r['snippet'] ?? r['description'] ?? '')
                  .toString();
          buf.writeln('- $title\n  $url\n  $snippet');
        }
        return buf.toString();
      } catch (_) {
        continue; // Fail over to next search key
      }
    }
    return 'All configured search providers failed for "$trimmed".';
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
