import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../core/security/path_sandbox.dart';
import '../../features/browser/browser_engine.dart';
import '../../features/storage/storage_backend.dart';
import '../key_pool_store.dart';
import 'snapshot_manager.dart';

typedef CommandExecutorHook = Future<String> Function(String command);
typedef BrowserOpenHook = Future<void> Function(String url);

/// Canonical OpenAI-compatible tool definitions and sandboxed executors
/// featuring line-numbered `read_file`, 3-tier precision `edit_file`,
/// interactive multi-step `browser_*` automation tools, and auto-wired `web_search`.
class AgentTools {
  AgentTools({
    required this.backend,
    required this.projectRelativeRoot,
    required this.snapshots,
    this.commandHook,
    this.browserOpenHook,
    this.browserDriver,
    this.searchEndpoints = const [],
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final StorageBackend backend;
  final String projectRelativeRoot;
  final SnapshotManager snapshots;
  final CommandExecutorHook? commandHook;
  final BrowserOpenHook? browserOpenHook;
  final BrowserAutomationDriver? browserDriver;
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
      'Open an HTTP/HTTPS URL in DoDroide Browser Agent and return a compact interactive DOM snapshot.',
      {
        'url': {'type': 'string'},
      },
      ['url'],
    ),
    _schema(
      'browser_snapshot',
      'Take a compact snapshot of visible interactive elements (with [ref] IDs) on the current browser page.',
      const {},
      const [],
    ),
    _schema(
      'browser_click',
      'Click an interactive element on the current page by ref number, CSS selector, or visible text, then return a fresh snapshot.',
      {
        'ref': {
          'type': 'integer',
          'description': 'Element [ref] from snapshot.',
        },
        'selector': {'type': 'string', 'description': 'Optional CSS selector.'},
        'text': {
          'type': 'string',
          'description': 'Optional visible link/button text.',
        },
      },
      const [],
    ),
    _schema(
      'browser_type',
      'Type text into an input/search field by ref or CSS selector. Set submit=true to press Enter/submit immediately.',
      {
        'ref': {'type': 'integer', 'description': 'Input [ref] from snapshot.'},
        'selector': {'type': 'string', 'description': 'Optional CSS selector.'},
        'text': {'type': 'string', 'description': 'Text to type.'},
        'submit': {
          'type': 'boolean',
          'description': 'Whether to press Enter / submit after typing.',
        },
      },
      ['text'],
    ),
    _schema(
      'browser_press_key',
      'Press a keyboard key (e.g. Enter, Tab, Escape) on the active element and return a fresh snapshot.',
      {
        'key': {'type': 'string'},
      },
      ['key'],
    ),
    _schema(
      'browser_scroll',
      'Scroll the current browser page up or down and return a fresh snapshot.',
      {
        'direction': {'type': 'string', 'description': 'down or up'},
        'pixels': {'type': 'integer', 'description': 'Scroll distance in px.'},
      },
      const [],
    ),
    _schema(
      'browser_extract',
      'Extract structured links, search results, product listings, and text from the current browser page.',
      {
        'query': {'type': 'string', 'description': 'Optional filter keyword.'},
      },
      const [],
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
        if (browserDriver != null) {
          final snap = await browserDriver!.open(normalized);
          return snap.toCompactText();
        }
        if (browserOpenHook != null) {
          await browserOpenHook!(normalized);
          return 'Opened $normalized in DoDroide Browser Agent.';
        }
        return 'Browser Agent hook unavailable (requested: $normalized).';

      case 'browser_snapshot':
        if (browserDriver == null) return 'Error: Browser driver unavailable.';
        return (await browserDriver!.snapshot()).toCompactText();

      case 'browser_click':
        if (browserDriver == null) return 'Error: Browser driver unavailable.';
        try {
          final snap = await browserDriver!.click(
            ref: (args['ref'] as num?)?.toInt(),
            selector: args['selector'] as String?,
            text: args['text'] as String?,
          );
          return snap.toCompactText();
        } catch (e) {
          return 'Error: browser_click failed ($e). Try an alternative ref, selector, text, or direct URL.';
        }

      case 'browser_type':
        if (browserDriver == null) return 'Error: Browser driver unavailable.';
        try {
          final snap = await browserDriver!.type(
            ref: (args['ref'] as num?)?.toInt(),
            selector: args['selector'] as String?,
            text: (args['text'] as String?) ?? '',
            submit: args['submit'] == true,
          );
          return snap.toCompactText();
        } catch (e) {
          return 'Error: browser_type failed ($e). Try taking a fresh browser_snapshot or using a CSS selector.';
        }

      case 'browser_press_key':
        if (browserDriver == null) return 'Error: Browser driver unavailable.';
        try {
          final snap = await browserDriver!.pressKey(
            (args['key'] as String?) ?? 'Enter',
          );
          return snap.toCompactText();
        } catch (e) {
          return 'Error: browser_press_key failed ($e).';
        }

      case 'browser_scroll':
        if (browserDriver == null) return 'Error: Browser driver unavailable.';
        try {
          final snap = await browserDriver!.scroll(
            direction: (args['direction'] as String?) ?? 'down',
            pixels: (args['pixels'] as num?)?.toInt() ?? 600,
          );
          return snap.toCompactText();
        } catch (e) {
          return 'Error: browser_scroll failed ($e).';
        }

      case 'browser_extract':
        if (browserDriver == null) return 'Error: Browser driver unavailable.';
        return await browserDriver!.extract(query: args['query'] as String?);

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
