import 'dart:convert';
import 'dart:io';
import '../../core/security/path_sandbox.dart';
import 'tool_provider.dart';

/// Adapter turning a plain function into a [ToolProvider], so the fifteen
/// built-in capabilities register through exactly the same door as MCP tools.
class FnToolProvider extends ToolProvider {
  FnToolProvider({
    required this.name,
    required this.description,
    required this.parametersSchema,
    required this.surface,
    required Future<String> Function(Map<String, dynamic> args, ToolContext ctx)
    executor,
    this.availableInAskMode = false,
    Future<void> Function()? unload,
  }) : _executor = executor,
       _unload = unload;

  @override
  final String name;
  @override
  final String description;
  @override
  final Map<String, dynamic> parametersSchema;
  @override
  final ToolSurface surface;
  @override
  final bool availableInAskMode;

  final Future<String> Function(Map<String, dynamic> args, ToolContext ctx)
  _executor;
  final Future<void> Function()? _unload;

  @override
  Future<String> execute(Map<String, dynamic> args, ToolContext ctx) =>
      _executor(args, ctx);

  @override
  Future<void> onUnload() async {
    final fn = _unload;
    if (fn != null) await fn();
  }
}

/// The canonical built-in tool set: sandboxed file access, search, web,
/// multi-step browser automation and the terminal bridge.
class BuiltinTools {
  const BuiltinTools._();

  static const int maxReadBytes = 64 * 1024;
  static const int maxFetchBytes = 32 * 1024;

  static Map<String, dynamic> _params(
    Map<String, dynamic> properties,
    List<String> required,
  ) {
    return {
      'type': 'object',
      'properties': properties,
      'required': required,
    };
  }

  /// Resolves a model-supplied relative path against the project root.
  ///
  /// This is the one chokepoint every path-taking tool goes through, so the
  /// `guard.blockedPaths` check lives here: read, write, edit and list all
  /// inherit it, and a new path tool cannot forget it. The guard runs on the
  /// project-relative path the model asked for, not the storage-scoped one,
  /// so patterns stay independent of where the project is mounted.
  static String _scoped(ToolContext ctx, String rel) {
    final clean = PathSandbox.normalizeRelative(rel);
    ctx.guard.assertPathAllowed(clean);
    if (ctx.projectRelativeRoot.isEmpty) return clean;
    return clean.isEmpty
        ? ctx.projectRelativeRoot
        : '${ctx.projectRelativeRoot}/$clean';
  }

  /// Every built-in provider, in the order their schemas were historically
  /// emitted. Context-free: the [ToolContext] arrives at execution time, which
  /// is what lets the registry be populated once at engine boot.
  static List<ToolProvider> providers() => [
    FnToolProvider(
      name: 'read_file',
      description:
          'Read text contents of a project file with line numbers (optional start_line/end_line).',
      surface: ToolSurface.readOnly,
      parametersSchema: _params({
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
      }, ['path']),
      executor: _readFile,
    ),
    FnToolProvider(
      name: 'write_file',
      description: 'Create or overwrite a file in the project.',
      surface: ToolSurface.mutating,
      parametersSchema: _params({
        'path': {'type': 'string'},
        'content': {'type': 'string'},
      }, ['path', 'content']),
      executor: _writeFile,
    ),
    FnToolProvider(
      name: 'edit_file',
      description:
          'Surgically replace a block inside an existing file (exact match, whitespace-tolerant match, or start_line/end_line range).',
      surface: ToolSurface.mutating,
      parametersSchema: _params({
        'path': {'type': 'string'},
        'target': {'type': 'string'},
        'replacement': {'type': 'string'},
        'start_line': {'type': 'integer'},
        'end_line': {'type': 'integer'},
      }, ['path', 'replacement']),
      executor: _editFile,
    ),
    FnToolProvider(
      name: 'list_dir',
      description: 'List files and folders inside a project directory.',
      surface: ToolSurface.readOnly,
      parametersSchema: _params({
        'path': {'type': 'string'},
      }, const []),
      executor: _listDir,
    ),
    FnToolProvider(
      name: 'search_files',
      description: 'Search text across project files.',
      surface: ToolSurface.readOnly,
      parametersSchema: _params({
        'query': {'type': 'string'},
      }, ['query']),
      executor: _searchFiles,
    ),
    FnToolProvider(
      name: 'web_search',
      description:
          'Search the web using configured Tavily/Exa/Firecrawl/Linkup API keys.',
      surface: ToolSurface.readOnly,
      parametersSchema: _params({
        'query': {'type': 'string'},
      }, ['query']),
      executor: (args, ctx) =>
          executeWebSearch(ctx, (args['query'] as String?) ?? ''),
    ),
    FnToolProvider(
      name: 'web_fetch',
      description: 'Fetch text content from an HTTPS URL.',
      surface: ToolSurface.readOnly,
      availableInAskMode: true,
      parametersSchema: _params({
        'url': {'type': 'string'},
      }, ['url']),
      executor: _webFetch,
    ),
    FnToolProvider(
      name: 'browser_open',
      description:
          'Open an HTTP/HTTPS URL in DoDroide Browser Agent and return a compact interactive DOM snapshot.',
      surface: ToolSurface.readOnly,
      parametersSchema: _params({
        'url': {'type': 'string'},
      }, ['url']),
      executor: _browserOpen,
    ),
    FnToolProvider(
      name: 'browser_snapshot',
      description:
          'Take a compact snapshot of visible interactive elements (with [ref] IDs) on the current browser page.',
      surface: ToolSurface.readOnly,
      parametersSchema: _params(const {}, const []),
      executor: (args, ctx) async {
        if (ctx.browserDriver == null) {
          return 'Error: Browser driver unavailable.';
        }
        return (await ctx.browserDriver!.snapshot()).toCompactText();
      },
    ),
    FnToolProvider(
      name: 'browser_click',
      description:
          'Click an interactive element on the current page by ref number, CSS selector, or visible text, then return a fresh snapshot.',
      surface: ToolSurface.mutating,
      parametersSchema: _params({
        'ref': {
          'type': 'integer',
          'description': 'Element [ref] from snapshot.',
        },
        'selector': {'type': 'string', 'description': 'Optional CSS selector.'},
        'text': {
          'type': 'string',
          'description': 'Optional visible link/button text.',
        },
      }, const []),
      executor: _browserClick,
    ),
    FnToolProvider(
      name: 'browser_type',
      description:
          'Type text into an input/search field by ref or CSS selector. Set submit=true to press Enter/submit immediately.',
      surface: ToolSurface.mutating,
      parametersSchema: _params({
        'ref': {'type': 'integer', 'description': 'Input [ref] from snapshot.'},
        'selector': {'type': 'string', 'description': 'Optional CSS selector.'},
        'text': {'type': 'string', 'description': 'Text to type.'},
        'submit': {
          'type': 'boolean',
          'description': 'Whether to press Enter / submit after typing.',
        },
      }, ['text']),
      executor: _browserType,
    ),
    FnToolProvider(
      name: 'browser_press_key',
      description:
          'Press a keyboard key (e.g. Enter, Tab, Escape) on the active element and return a fresh snapshot.',
      surface: ToolSurface.mutating,
      parametersSchema: _params({
        'key': {'type': 'string'},
      }, ['key']),
      executor: _browserPressKey,
    ),
    FnToolProvider(
      name: 'browser_scroll',
      description:
          'Scroll the current browser page up or down and return a fresh snapshot.',
      surface: ToolSurface.readOnly,
      parametersSchema: _params({
        'direction': {'type': 'string', 'description': 'down or up'},
        'pixels': {'type': 'integer', 'description': 'Scroll distance in px.'},
      }, const []),
      executor: _browserScroll,
    ),
    FnToolProvider(
      name: 'browser_extract',
      description:
          'Extract structured links, search results, product listings, and text from the current browser page.',
      surface: ToolSurface.readOnly,
      parametersSchema: _params({
        'query': {'type': 'string', 'description': 'Optional filter keyword.'},
      }, const []),
      executor: (args, ctx) async {
        if (ctx.browserDriver == null) {
          return 'Error: Browser driver unavailable.';
        }
        return await ctx.browserDriver!.extract(
          query: args['query'] as String?,
        );
      },
    ),
    FnToolProvider(
      name: 'run_command',
      description: 'Run a shell command in the project terminal.',
      surface: ToolSurface.mutating,
      parametersSchema: _params({
        'command': {'type': 'string'},
      }, ['command']),
      executor: (args, ctx) async {
        final cmd = (args['command'] as String?) ?? '';
        if (ctx.commandHook != null) {
          return await ctx.commandHook!(cmd);
        }
        return 'Terminal PTY bridge unavailable (requested: $cmd).';
      },
    ),
  ];

  // ───────────────────────── file tools ─────────────────────────

  static Future<String> _readFile(
    Map<String, dynamic> args,
    ToolContext ctx,
  ) async {
    final path = (args['path'] as String?) ?? '';
    final String content;
    try {
      content = await ctx.backend.readText(_scoped(ctx, path));
    } on FileSystemException {
      return 'Error: File not found: $path';
    } on StateError catch (e) {
      return 'Error: ${e.message}';
    }
    final lines = content.split('\n');
    final startLine = ((args['start_line'] as num?)?.toInt() ?? 1).clamp(
      1,
      lines.isEmpty ? 1 : lines.length,
    );
    final endLine = ((args['end_line'] as num?)?.toInt() ?? lines.length).clamp(
      startLine,
      lines.isEmpty ? 1 : lines.length,
    );
    final buf = StringBuffer();
    for (var i = startLine - 1; i < endLine; i++) {
      buf.writeln('${i + 1}: ${lines[i]}');
      if (buf.length > maxReadBytes) {
        buf.writeln('...[truncated]');
        break;
      }
    }
    return buf.toString();
  }

  static Future<String> _writeFile(
    Map<String, dynamic> args,
    ToolContext ctx,
  ) async {
    final rel = PathSandbox.normalizeRelative((args['path'] as String?) ?? '');
    final content = (args['content'] as String?) ?? '';
    await ctx.snapshots.recordBeforeWrite(rel, content);
    await ctx.backend.writeText(_scoped(ctx, rel), content);
    return 'Wrote $rel (${content.length} chars).';
  }

  static Future<String> _listDir(
    Map<String, dynamic> args,
    ToolContext ctx,
  ) async {
    final rel = (args['path'] as String?) ?? '';
    final List<dynamic> entries;
    try {
      entries = await ctx.backend.listEntries(_scoped(ctx, rel));
    } on FileSystemException {
      return 'Error: Directory not found: $rel';
    }
    if (entries.isEmpty) return '(empty directory)';
    return entries
        .map((e) => '${e.isDirectory ? '[dir]' : '[file]'} ${e.name}')
        .join('\n');
  }

  static Future<String> _searchFiles(
    Map<String, dynamic> args,
    ToolContext ctx,
  ) async {
    final query = ((args['query'] as String?) ?? '').toLowerCase();
    if (query.isEmpty) return 'Error: empty query.';
    final matches = <String>[];
    await searchRecursive(ctx, '', query, matches, maxMatches: 30);
    return matches.isEmpty ? 'No matches for "$query".' : matches.join('\n');
  }

  static Future<String> _editFile(
    Map<String, dynamic> args,
    ToolContext ctx,
  ) async {
    final rel = PathSandbox.normalizeRelative((args['path'] as String?) ?? '');
    final target = (args['target'] as String?) ?? '';
    final replacement = (args['replacement'] as String?) ?? '';
    final startLine = (args['start_line'] as num?)?.toInt();
    final endLine = (args['end_line'] as num?)?.toInt();
    final full = _scoped(ctx, rel);
    final String original;
    try {
      original = await ctx.backend.readText(full);
    } on FileSystemException {
      return 'Error: File not found: $rel';
    }

    // Tier 1: Exact match
    if (target.isNotEmpty && original.contains(target)) {
      final updated = original.replaceFirst(target, replacement);
      await ctx.snapshots.recordBeforeWrite(rel, updated);
      await ctx.backend.writeText(full, updated);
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
          await ctx.snapshots.recordBeforeWrite(rel, updated);
          await ctx.backend.writeText(full, updated);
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
        await ctx.snapshots.recordBeforeWrite(rel, updated);
        await ctx.backend.writeText(full, updated);
        return 'Edited $rel (lines $startLine–$safeEnd).';
      }
    }

    // Helpful diagnostic for self-correction
    final hint = target.isNotEmpty
        ? findClosestLineHint(original, target)
        : 'Provide target text or valid start_line/end_line.';
    return 'Error: target block not found in $rel. $hint';
  }

  static String findClosestLineHint(String original, String target) {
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

  static Future<void> searchRecursive(
    ToolContext ctx,
    String relDir,
    String queryLower,
    List<String> out, {
    required int maxMatches,
  }) async {
    if (out.length >= maxMatches) return;
    final entries = await ctx.backend.listEntries(_scoped(ctx, relDir));
    for (final entry in entries) {
      if (out.length >= maxMatches) return;
      if (entry.name.startsWith('.codingagent') || entry.name == '.git') {
        continue;
      }
      final childRel = relDir.isEmpty ? entry.name : '$relDir/${entry.name}';
      // Guarded paths are skipped rather than fatal: one `.env` in the tree
      // must not abort an otherwise good search.
      if (ctx.guard.isPathBlocked(childRel)) continue;
      if (entry.isDirectory) {
        await searchRecursive(
          ctx,
          childRel,
          queryLower,
          out,
          maxMatches: maxMatches,
        );
      } else if (entry.sizeBytes < 256 * 1024) {
        try {
          final text = await ctx.backend.readText(_scoped(ctx, childRel));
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

  // ───────────────────────── web tools ─────────────────────────

  static Future<String> _webFetch(
    Map<String, dynamic> args,
    ToolContext ctx,
  ) async {
    final urlStr = (args['url'] as String?) ?? '';
    final uri = Uri.parse(urlStr);
    if (uri.scheme != 'https') {
      return 'Error: only HTTPS URLs are permitted.';
    }
    final resp = await ctx.httpClient
        .get(uri)
        .timeout(const Duration(seconds: 15));
    final text = resp.body;
    return text.length > maxFetchBytes
        ? '${text.substring(0, maxFetchBytes)}\n...[truncated]'
        : text;
  }

  static Future<String> executeWebSearch(ToolContext ctx, String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return 'Error: empty search query.';
    if (ctx.searchEndpoints.isEmpty) {
      return 'No search API keys configured (import Tavily/Exa/Firecrawl/Linkup via FreeLLMAPI JSON).';
    }

    for (final ep in ctx.searchEndpoints) {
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

        final resp = await ctx.httpClient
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
          final snippet = (r['content'] ?? r['snippet'] ?? r['description'] ?? '')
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

  // ─────────────────────── browser tools ───────────────────────

  static Future<String> _browserOpen(
    Map<String, dynamic> args,
    ToolContext ctx,
  ) async {
    final rawUrl = ((args['url'] as String?) ?? '').trim();
    if (rawUrl.isEmpty) return 'Error: empty URL.';
    final normalized = rawUrl.contains('://') ? rawUrl : 'https://$rawUrl';
    final uri = Uri.tryParse(normalized);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return 'Error: only http:// or https:// URLs can be opened.';
    }
    if (ctx.browserDriver != null) {
      final snap = await ctx.browserDriver!.open(normalized);
      return snap.toCompactText();
    }
    if (ctx.browserOpenHook != null) {
      await ctx.browserOpenHook!(normalized);
      return 'Opened $normalized in DoDroide Browser Agent.';
    }
    return 'Browser Agent hook unavailable (requested: $normalized).';
  }

  static Future<String> _browserClick(
    Map<String, dynamic> args,
    ToolContext ctx,
  ) async {
    if (ctx.browserDriver == null) return 'Error: Browser driver unavailable.';
    try {
      final snap = await ctx.browserDriver!.click(
        ref: (args['ref'] as num?)?.toInt(),
        selector: args['selector'] as String?,
        text: args['text'] as String?,
      );
      return snap.toCompactText();
    } catch (e) {
      return 'Error: browser_click failed ($e). Try an alternative ref, selector, text, or direct URL.';
    }
  }

  static Future<String> _browserType(
    Map<String, dynamic> args,
    ToolContext ctx,
  ) async {
    if (ctx.browserDriver == null) return 'Error: Browser driver unavailable.';
    try {
      final snap = await ctx.browserDriver!.type(
        ref: (args['ref'] as num?)?.toInt(),
        selector: args['selector'] as String?,
        text: (args['text'] as String?) ?? '',
        submit: args['submit'] == true,
      );
      return snap.toCompactText();
    } catch (e) {
      return 'Error: browser_type failed ($e). Try taking a fresh browser_snapshot or using a CSS selector.';
    }
  }

  static Future<String> _browserPressKey(
    Map<String, dynamic> args,
    ToolContext ctx,
  ) async {
    if (ctx.browserDriver == null) return 'Error: Browser driver unavailable.';
    try {
      final snap = await ctx.browserDriver!.pressKey(
        (args['key'] as String?) ?? 'Enter',
      );
      return snap.toCompactText();
    } catch (e) {
      return 'Error: browser_press_key failed ($e).';
    }
  }

  static Future<String> _browserScroll(
    Map<String, dynamic> args,
    ToolContext ctx,
  ) async {
    if (ctx.browserDriver == null) return 'Error: Browser driver unavailable.';
    try {
      final snap = await ctx.browserDriver!.scroll(
        direction: (args['direction'] as String?) ?? 'down',
        pixels: (args['pixels'] as num?)?.toInt() ?? 600,
      );
      return snap.toCompactText();
    } catch (e) {
      return 'Error: browser_scroll failed ($e).';
    }
  }
}
