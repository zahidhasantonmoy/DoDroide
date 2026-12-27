import 'dart:async';

import '../tools/tool_provider.dart';
import 'mcp_protocol.dart';

/// Resolves a call to `toolName` on an MCP server, or explains why it cannot.
typedef McpToolInvoker =
    Future<String> Function(String toolName, Map<String, dynamic> args);

/// A tool borrowed from an MCP server, mounted in the same registry as the
/// built-ins.
///
/// Registered under `mcp__<server>__<tool>` because OpenAI-compatible function
/// names allow only `[A-Za-z0-9_-]`; the UI and approval cards show
/// `<server>:<tool>` instead.
class McpToolProvider extends ToolProvider {
  McpToolProvider({
    required this.serverName,
    required this.descriptor,
    required McpToolInvoker invoker,
  }) : _invoker = invoker,
       name = qualifiedName(serverName, descriptor.name);

  final String serverName;
  final McpToolDescriptor descriptor;
  final McpToolInvoker _invoker;

  @override
  final String name;

  /// The tool's name as the server knows it.
  String get remoteName => descriptor.name;

  @override
  String get displayName => '$serverName:${descriptor.name}';

  @override
  String get description => descriptor.description.isEmpty
      ? 'Tool "${descriptor.name}" provided by MCP server "$serverName".'
      : '[$serverName] ${descriptor.description}';

  @override
  Map<String, dynamic> get parametersSchema => descriptor.inputSchema;

  /// Conservative by design: an MCP server does not declare whether a tool
  /// mutates anything, so these stay out of Plan and Ask mode.
  @override
  ToolSurface get surface => ToolSurface.mutating;

  @override
  Future<String> execute(Map<String, dynamic> args, ToolContext ctx) async {
    // The chat loop must only ever receive a string, never an exception.
    try {
      return await _invoker(descriptor.name, args);
    } on TimeoutException catch (e) {
      return 'Error: MCP tool "$displayName" timed out (${e.message ?? 'no response'}). '
          'The server may be busy — try again.';
    } on McpRpcException catch (e) {
      return 'Error: MCP server "$serverName" rejected ${descriptor.name} — ${e.message}';
    } catch (e) {
      return 'Error: MCP tool "$displayName" failed ($e).';
    }
  }

  /// Builds the registry name for a server/tool pair, replacing any character
  /// an OpenAI-compatible API would reject.
  static String qualifiedName(String serverName, String toolName) {
    final safeServer = _sanitize(serverName);
    final safeTool = _sanitize(toolName);
    final full = 'mcp__${safeServer}__$safeTool';
    if (full.length <= 64) return full;
    // A blind substring made two long names collide, and the registry would
    // then have one server's tool quietly standing in for another's. Keep a
    // short digest of the full name so distinct tools stay distinct.
    final digest = full.hashCode.toUnsigned(32).toRadixString(36);
    return '${full.substring(0, 63 - digest.length)}_$digest';
  }

  static String _sanitize(String value) =>
      value.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
}
