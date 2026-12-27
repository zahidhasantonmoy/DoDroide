import 'package:http/http.dart' as http;
import '../../core/security/secret_guard.dart';
import '../../features/browser/browser_engine.dart';
import '../../features/storage/storage_backend.dart';
import '../key_pool_store.dart';
import 'builtin_tools.dart';
import 'snapshot_manager.dart';
import 'tool_provider.dart';
import 'tool_registry.dart';

export 'tool_provider.dart'
    show CommandExecutorHook, BrowserOpenHook, BrowserActivityHook;

/// Binds a [ToolRegistry] and a [ToolContext] together for one agent run.
///
/// The fifteen canonical capabilities now live in [BuiltinTools] as
/// [ToolProvider]s; this class is the compatibility surface that keeps the
/// pre-registry constructor and `execute(name, args)` call shape working. Pass
/// an existing [registry] (the engine-owned one, which also carries MCP tools)
/// or let it build a private registry holding just the built-ins.
class AgentTools {
  AgentTools({
    required this.backend,
    required this.projectRelativeRoot,
    required this.snapshots,
    this.commandHook,
    this.browserOpenHook,
    this.browserDriver,
    this.searchEndpoints = const [],
    this.browserActivityHook,
    SecretGuard? guard,
    http.Client? httpClient,
    ToolRegistry? registry,
  }) : _ownsRegistry = registry == null,
       registry = registry ?? (ToolRegistry()..registerAll(BuiltinTools.providers(), protected: true)) {
    context = ToolContext(
      backend: backend,
      projectRelativeRoot: projectRelativeRoot,
      snapshots: snapshots,
      commandHook: commandHook,
      browserOpenHook: browserOpenHook,
      browserDriver: browserDriver,
      searchEndpoints: searchEndpoints,
      browserActivityHook: browserActivityHook,
      guard: guard,
      httpClient: httpClient,
    );
  }

  final StorageBackend backend;
  final String projectRelativeRoot;
  final SnapshotManager snapshots;
  final CommandExecutorHook? commandHook;
  final BrowserOpenHook? browserOpenHook;
  final BrowserAutomationDriver? browserDriver;
  final List<SearchEndpoint> searchEndpoints;
  final BrowserActivityHook? browserActivityHook;

  /// The capability registry backing this run.
  final ToolRegistry registry;

  /// Collaborators handed to each provider at execution time.
  late final ToolContext context;

  final bool _ownsRegistry;

  /// True when this instance created its own registry and may dispose it.
  bool get ownsRegistry => _ownsRegistry;

  static const int maxReadBytes = BuiltinTools.maxReadBytes;
  static const int maxFetchBytes = BuiltinTools.maxFetchBytes;

  /// OpenAI-compatible schemas for the built-in tool set, in their historical
  /// order. MCP and skill tools are listed through the registry instead.
  static List<Map<String, dynamic>> schemas() =>
      BuiltinTools.providers().map((p) => p.toSchema()).toList();

  Future<String> execute(String name, Map<String, dynamic> args) async {
    final provider = registry.lookup(name);
    if (provider == null) return 'Unknown tool: $name';
    // Live view: report browser work as it happens, so the user can watch the
    // agent drive the page instead of reading the log afterwards.
    final isBrowserTool = name.startsWith('browser_');
    if (isBrowserTool) {
      context.browserActivityHook?.call(describeBrowserActivity(name, args));
    }
    try {
      return await provider.execute(args, context);
    } on BlockedPathException catch (e) {
      // Surfaced as a normal tool error, not a thrown exception: the agent
      // loop keys its retry logic off the `Error:` prefix, and a guard hit is
      // a refusal the model should see and route around, not a crash.
      return 'Error: "${e.path}" is protected by guard.blockedPaths '
          '("${e.pattern}") in config.json. Ask the user to edit that list if '
          'this file genuinely needs to be read or written.';
    } finally {
      if (isBrowserTool) context.browserActivityHook?.call(null);
    }
  }

  /// A short, human sentence for the browser live-activity banner.
  static String describeBrowserActivity(
    String name,
    Map<String, dynamic> args,
  ) {
    final target =
        (args['text'] as String?) ??
        (args['selector'] as String?) ??
        (args['ref'] != null ? 'ref #${args['ref']}' : null);
    return switch (name) {
      'browser_open' => 'Opening ${args['url'] ?? 'page'}',
      'browser_snapshot' => 'Reading the page',
      'browser_click' => 'Clicking ${target ?? 'an element'}',
      'browser_type' =>
        args['submit'] == true
            ? 'Filling ${target ?? 'a field'} and submitting'
            : 'Typing into ${target ?? 'a field'}',
      'browser_press_key' => 'Pressing ${args['key'] ?? 'a key'}',
      'browser_scroll' => 'Scrolling ${args['direction'] ?? 'down'}',
      'browser_extract' => 'Extracting page content',
      _ => 'Working in the browser',
    };
  }

  /// Releases a privately-owned registry. A shared (engine-owned) registry is
  /// left untouched, since its lifetime belongs to the engine service.
  Future<void> dispose() async {
    if (_ownsRegistry) await registry.disposeAll();
  }
}
