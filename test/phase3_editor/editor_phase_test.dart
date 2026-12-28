import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/chat/mention_resolver.dart';
import 'package:dodroide/engine/editor/fim_autocomplete_service.dart';
import 'package:dodroide/engine/editor/inline_edit_service.dart';
import 'package:dodroide/engine/index/codebase_chunker.dart';
import 'package:dodroide/features/chat/mention_picker_overlay.dart';
import 'package:dodroide/features/ide/inline_edit_overlay.dart';

void main() {
  test('FimAutocompleteService drops late responses >400ms and respects off', () async {
    final slow = FimAutocompleteService(
      latencyBudget: const Duration(milliseconds: 80),
      completer: ({required prefix, required suffix, required language, required isCancelled}) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return 'late()';
      },
    );
    expect(
      await slow.requestCompletion(
        fullText: 'void main() {}',
        cursorOffset: 10,
        language: 'dart',
      ),
      isNull,
    );

    final fast = FimAutocompleteService(
      completer: ({required prefix, required suffix, required language, required isCancelled}) async {
        return 'print(1);';
      },
    );
    final res = await fast.requestCompletion(
      fullText: 'void main() { ',
      cursorOffset: 14,
      language: 'dart',
    );
    expect(res?.text, 'print(1);');
    expect(fast.headerChipLabel, 'AI complete: local');
  });

  test('InlineEditService caps accepted history at 5 per file', () async {
    final svc = InlineEditService(
      llmCall: ({required filePath, required selection, required instruction, required enclosingContext}) async {
        return 'async $selection';
      },
    );
    for (var i = 0; i < 7; i++) {
      final e = await svc.generate(
        filePath: 'a.dart',
        selection: 'fn$i()',
        instruction: 'make async',
      );
      svc.recordAccepted(e);
    }
    expect(svc.historyFor('a.dart').length, 5);
  });

  test('MentionResolver resolves all 5 kinds and extracts clickable path:line refs', () {
    const r = MentionResolver();
    final items = r.suggest(
      query: '',
      files: ['lib/a.dart'],
      folders: ['lib/engine'],
      taskIds: ['T1'],
      symbols: const [
        CodeChunk(
          id: '1',
          filePath: 'lib/a.dart',
          symbol: 'AuthService',
          startLine: 1,
          endLine: 10,
          content: 'class AuthService {}',
        ),
      ],
    );
    expect(items.map((i) => i.kind).toSet().length, 5);

    final refs = MentionResolver.extractCodeRefs(
      'See lib/features/chat/chat_screen.dart:42 for details.',
    );
    expect(refs.length, 1);
    expect(refs.first.filePath, 'lib/features/chat/chat_screen.dart');
    expect(refs.first.line, 42);
  });

  testWidgets('InlineEditOverlay and MentionPickerOverlay render cleanly at 375x812', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: CadenceTheme.dark(),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              InlineEditOverlay(
                entry: InlineEditEntry(
                  id: 'ie1',
                  filePath: 'a.dart',
                  instruction: 'add null check',
                  originalSelection: 'x.foo()',
                  replacement: 'x?.foo()',
                  createdAt: DateTime.now(),
                ),
                onAccept: () {},
                onRetry: () {},
                onReject: () {},
              ),
              const SizedBox(height: 12),
              MentionPickerOverlay(
                items: const [
                  MentionItem(
                    kind: MentionKind.agent,
                    label: '@Supervisor',
                    target: 'Supervisor',
                    detail: 'Inbox scope route',
                  ),
                ],
                onSelect: (_) {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Inline Edit'), findsOneWidget);
    expect(find.text('@Supervisor'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
