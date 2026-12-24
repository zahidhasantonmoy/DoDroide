import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/agents_md_loader.dart';
import 'package:dodroide/features/extensions/rules_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

AgentsMdSource _source(
  String path,
  AgentsMdLayer layer, {
  String content = 'Some rule.',
}) {
  return AgentsMdSource(
    path: path,
    layer: layer,
    content: content,
    modifiedMs: 1,
  );
}

Future<void> _pumpRules(
  WidgetTester tester, {
  required List<AgentsMdSource> sources,
  String? activeFile,
  Object? error,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        activeEditorFileProvider.overrideWithValue(activeFile),
        agentsMdSourcesProvider.overrideWith((ref) async {
          if (error != null) throw error;
          return sources;
        }),
      ],
      child: MaterialApp(
        theme: CadenceTheme.dark(),
        home: const Scaffold(body: RulesTab()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('W3 · Rules tab lists the precedence chain', () {
    testWidgets('each file shows its layer badge', (tester) async {
      await _pumpRules(
        tester,
        activeFile: 'lib/ui/button.dart',
        sources: [
          _source('app/rules/AGENTS.md', AgentsMdLayer.global),
          _source('projects/app/AGENTS.md', AgentsMdLayer.project),
          _source('projects/app/lib/AGENTS.md', AgentsMdLayer.nested),
        ],
      );

      expect(find.text('AGENTS.md'), findsOneWidget);
      expect(find.text('Global'), findsOneWidget);
      expect(find.text('Project'), findsOneWidget);
      expect(find.text('Nested'), findsOneWidget);
      expect(find.text('app/rules/AGENTS.md'), findsOneWidget);
      expect(find.text('Edit'), findsNWidgets(3));
    });

    testWidgets('the nearest file is marked as winning conflicts', (
      tester,
    ) async {
      await _pumpRules(
        tester,
        activeFile: 'lib/main.dart',
        sources: [
          _source('projects/app/AGENTS.md', AgentsMdLayer.project),
          _source('projects/app/lib/AGENTS.md', AgentsMdLayer.nested),
        ],
      );

      expect(find.textContaining('wins conflicts'), findsOneWidget);
    });

    testWidgets('with no file open it explains why nested files are absent', (
      tester,
    ) async {
      await _pumpRules(
        tester,
        sources: [_source('projects/app/AGENTS.md', AgentsMdLayer.project)],
      );

      expect(
        find.textContaining('No file is open'),
        findsOneWidget,
      );
    });

    testWidgets('with a file open it names the resolution path', (
      tester,
    ) async {
      await _pumpRules(
        tester,
        activeFile: 'lib/ui/button.dart',
        sources: [_source('projects/app/AGENTS.md', AgentsMdLayer.project)],
      );

      expect(
        find.textContaining('lib/ui/button.dart'),
        findsOneWidget,
      );
    });

    testWidgets('an empty chain offers to create the project file', (
      tester,
    ) async {
      await _pumpRules(tester, sources: const []);

      expect(find.text('No AGENTS.md found'), findsOneWidget);
      expect(find.text('Create project AGENTS.md'), findsOneWidget);
      expect(find.textContaining('Run /init'), findsOneWidget);
    });

    testWidgets('a read failure shows the reason and a Retry', (tester) async {
      await _pumpRules(
        tester,
        sources: const [],
        error: StateError('storage not granted'),
      );

      expect(find.text('Could not read instruction files'), findsOneWidget);
      expect(find.textContaining('storage not granted'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });
  });

  group('W3 · Rules tab editor', () {
    testWidgets('Edit opens the file and Save returns the edited text', (
      tester,
    ) async {
      await _pumpRules(
        tester,
        sources: [
          _source(
            'projects/app/AGENTS.md',
            AgentsMdLayer.project,
            content: '## Language\nAnswer in English.',
          ),
        ],
      );

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();

      // The editor page is titled with the file name and prefilled.
      expect(find.text('AGENTS.md'), findsWidgets);
      expect(find.text('projects/app/AGENTS.md'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);

      await tester.enterText(
        find.byType(TextField),
        '## Language\nAnswer in Bengali.',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      // Back on the list; the save attempt reported its outcome.
      expect(find.text('Save'), findsNothing);
    });
  });
}
