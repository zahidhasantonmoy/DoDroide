import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/engine/mcp/mcp_manager.dart';
import 'package:dodroide/engine/mcp/mcp_protocol.dart';
import 'package:dodroide/engine/mcp/mcp_server_config.dart';
import 'package:dodroide/engine/tools/tool_registry.dart';
import 'package:dodroide/features/extensions/extensions_screen.dart';
import 'package:dodroide/features/extensions/rules_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeEngineController extends EngineController {
  @override
  Future<EngineState> build() async => const EngineState(
    health: EngineHealth.healthy,
    port: 4096,
    authToken: 'test-token',
  );
}

McpServerState _state({
  required String name,
  required McpServerStatus status,
  String? lastError,
  List<McpToolDescriptor> tools = const [],
  bool enabled = true,
  McpTransportKind transport = McpTransportKind.http,
}) {
  return McpServerState(
    config: McpServerConfig(
      name: name,
      transport: transport,
      url: 'https://example.test/mcp',
      enabled: enabled,
    ),
    status: status,
    lastError: lastError,
    tools: tools,
  );
}

Future<void> _pumpExtensions(
  WidgetTester tester,
  List<McpServerState> states,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        engineControllerProvider.overrideWith(_FakeEngineController.new),
        toolRegistryProvider.overrideWithValue(ToolRegistry(onLog: (_) {})),
        mcpServerStatesProvider.overrideWith((ref) => Stream.value(states)),
        // The Rules tab shares this screen; stub its inputs so the MCP tab can
        // be exercised without a storage backend.
        activeEditorFileProvider.overrideWithValue(null),
        agentsMdSourcesProvider.overrideWith((ref) async => const []),
      ],
      child: MaterialApp(
        theme: CadenceTheme.dark(),
        // Index 1 is the MCP tab; index 0 is Rules.
        home: const Scaffold(body: ExtensionsScreen(initialTab: 1)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('W2 · MCP tab renders live server status', () {
    testWidgets('an empty config explains what to do', (tester) async {
      await _pumpExtensions(tester, const []);

      expect(find.text('MCP servers'), findsOneWidget);
      expect(find.text('No MCP servers configured'), findsOneWidget);
      expect(find.text('Add server'), findsOneWidget);
    });

    testWidgets('a connected server shows a green chip and its tools', (
      tester,
    ) async {
      await _pumpExtensions(tester, [
        _state(
          name: 'dodroide-test',
          status: McpServerStatus.connected,
          tools: const [
            McpToolDescriptor(
              name: 'echo',
              description: 'Echo text straight back.',
              inputSchema: {'type': 'object'},
            ),
            McpToolDescriptor(
              name: 'get_time',
              description: 'Return the current date and time.',
              inputSchema: {'type': 'object'},
            ),
          ],
        ),
      ]);

      expect(find.text('dodroide-test'), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('2 tool(s)'), findsOneWidget);

      await tester.tap(find.text('2 tool(s)'));
      await tester.pumpAndSettle();

      expect(find.text('dodroide-test:echo'), findsOneWidget);
      expect(find.text('dodroide-test:get_time'), findsOneWidget);
      expect(find.text('Echo text straight back.'), findsOneWidget);
    });

    testWidgets('an errored server shows the chip, reason and Retry', (
      tester,
    ) async {
      await _pumpExtensions(tester, [
        _state(
          name: 'broken',
          status: McpServerStatus.error,
          lastError: 'process exited with code 1',
        ),
      ]);

      expect(find.text('Error'), findsOneWidget);
      expect(find.text('process exited with code 1'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('a starting server shows the amber transitional chip', (
      tester,
    ) async {
      await _pumpExtensions(tester, [
        _state(name: 'slow', status: McpServerStatus.starting),
      ]);

      expect(find.text('Starting…'), findsOneWidget);
    });

    testWidgets('a disabled server offers no reconnect', (tester) async {
      await _pumpExtensions(tester, [
        _state(
          name: 'off',
          status: McpServerStatus.disabled,
          enabled: false,
        ),
      ]);

      expect(find.text('Disabled'), findsOneWidget);
      expect(find.text('Reconnect'), findsNothing);
      expect(find.text('Retry'), findsNothing);
      expect(
        tester.widget<Switch>(find.byType(Switch)).value,
        isFalse,
      );
    });

    testWidgets('the built-in test server exposes a stop control', (
      tester,
    ) async {
      await _pumpExtensions(tester, [
        _state(name: 'dodroide-test', status: McpServerStatus.connected),
      ]);

      // The engine is faked, so no live loopback exists behind the control.
      expect(find.text('Engine offline'), findsOneWidget);
      expect(find.text('Remove'), findsNothing);
    });

    testWidgets('a user server can be removed, the built-in one cannot', (
      tester,
    ) async {
      await _pumpExtensions(tester, [
        _state(name: 'mine', status: McpServerStatus.connected),
      ]);

      expect(find.text('Remove'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text('Remove "mine"?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Remove "mine"?'), findsNothing);
    });
  });

  group('W2 · Add server sheet', () {
    testWidgets('switches fields with the chosen transport', (tester) async {
      await _pumpExtensions(tester, const []);

      await tester.tap(find.text('Add server'));
      await tester.pumpAndSettle();

      expect(find.text('Add MCP server'), findsOneWidget);
      // stdio is the default, so command and arguments are asked for.
      expect(find.text('Command'), findsOneWidget);
      expect(find.text('Arguments'), findsOneWidget);
      expect(find.text('URL'), findsNothing);

      await tester.tap(find.byType(DropdownButtonFormField<McpTransportKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('websocket').last);
      await tester.pumpAndSettle();

      expect(find.text('URL'), findsOneWidget);
      expect(find.text('ws:// or wss://'), findsOneWidget);
      expect(find.text('Command'), findsNothing);
    });

    testWidgets('an invalid entry reports the reason instead of saving', (
      tester,
    ) async {
      await _pumpExtensions(tester, const []);

      await tester.tap(find.text('Add server'));
      await tester.pumpAndSettle();

      // No name and no command: submitting must explain, not close.
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(find.text('Add MCP server'), findsOneWidget);
      expect(find.textContaining('missing "name"'), findsOneWidget);
    });

    testWidgets('a stdio entry without a command is rejected', (tester) async {
      await _pumpExtensions(tester, const []);

      await tester.tap(find.text('Add server'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'my-server');
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(find.textContaining('requires "command"'), findsOneWidget);
    });

    testWidgets('environment rows can be added and removed', (tester) async {
      await _pumpExtensions(tester, const []);

      await tester.tap(find.text('Add server'));
      await tester.pumpAndSettle();

      expect(find.text('Environment variables'), findsOneWidget);
      expect(find.text('Key'), findsNothing);

      await tester.tap(find.byTooltip('Add entry'));
      await tester.pumpAndSettle();
      expect(find.text('Key'), findsOneWidget);
      expect(find.text('Value'), findsOneWidget);

      await tester.tap(find.byTooltip('Remove entry'));
      await tester.pumpAndSettle();
      expect(find.text('Key'), findsNothing);
    });
  });
}
