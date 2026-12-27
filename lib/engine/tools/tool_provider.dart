import 'package:http/http.dart' as http;
import '../../core/security/secret_guard.dart';
import '../../features/browser/browser_engine.dart';
import '../../features/storage/storage_backend.dart';
import '../key_pool_store.dart';
import 'snapshot_manager.dart';

typedef CommandExecutorHook = Future<String> Function(String command);
typedef BrowserOpenHook = Future<void> Function(String url);

/// Reports what the agent is doing in the browser, for the live view.
/// A null message means the agent has finished and the banner should clear.
typedef BrowserActivityHook = void Function(String? activity);

/// Capability class of a tool, used to derive the per-mode surface.
///
/// `readOnly` tools never mutate the project, the device, or remote state.
/// `mutating` tools write files, run commands, or drive page interactions.
enum ToolSurface { readOnly, mutating }

/// Everything a [ToolProvider] needs at execution time.
///
/// These are exactly the collaborators the legacy `AgentTools` constructor took,
/// so built-in tool bodies move across unchanged.
class ToolContext {
  ToolContext({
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
  }) : guard = guard ?? SecretGuard.fromConfig(null),
       httpClient = httpClient ?? http.Client();

  final StorageBackend backend;
  final String projectRelativeRoot;
  final SnapshotManager snapshots;
  final CommandExecutorHook? commandHook;
  final BrowserOpenHook? browserOpenHook;
  final BrowserAutomationDriver? browserDriver;

  /// Optional live-activity reporter for browser tools.
  final BrowserActivityHook? browserActivityHook;
  final List<SearchEndpoint> searchEndpoints;

  /// Enforces `guard.blockedPaths` for every path-taking tool. Defaults to the
  /// shipped guard config, so a context built without one is still protected.
  final SecretGuard guard;

  final http.Client httpClient;
}

/// A single capability the model can call — the dsh-style plugin unit.
///
/// Built-in tools, MCP tools and future skill-scoped tools all join the
/// [ToolRegistry] through this one interface.
abstract class ToolProvider {
  /// Model-visible identifier. Must match `^[A-Za-z0-9_-]{1,64}$` because
  /// OpenAI-compatible APIs reject anything else (notably `:`).
  String get name;

  /// Human/model-readable description sent in the tool schema.
  String get description;

  /// JSON Schema `object` describing the arguments.
  Map<String, dynamic> get parametersSchema;

  /// Capability class, used by [ToolRegistry] to derive Plan-mode visibility.
  ToolSurface get surface;

  /// Whether Ask mode (no project tools) may still call this tool.
  bool get availableInAskMode => false;

  /// A display label for approval cards; defaults to [name].
  String get displayName => name;

  Future<String> execute(Map<String, dynamic> args, ToolContext ctx);

  /// Reversible cleanup, called by [ToolRegistry.disposeAll] when the engine
  /// stops. Must not throw; the registry logs and continues regardless.
  Future<void> onUnload() async {}

  /// The OpenAI-compatible function schema for this tool.
  Map<String, dynamic> toSchema() => {
    'type': 'function',
    'function': {
      'name': name,
      'description': description,
      'parameters': parametersSchema,
    },
  };

  static final RegExp namePattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
}
