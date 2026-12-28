import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/index/codebase_chunker.dart';
import 'package:dodroide/engine/index/codebase_indexer.dart';
import 'package:dodroide/engine/power/hooks_engine.dart';
import 'package:dodroide/engine/power/skills_manager.dart';
import 'package:dodroide/features/power/hooks_manager_screen.dart';
import 'package:dodroide/features/power/skills_manager_screen.dart';
import 'package:dodroide/features/settings/index_health_card.dart';

void main() {
  test('HooksEngine rejects destructive shell hooks and blocks pre_tool_use on exit 2 / HTTP 403', () async {
    final engine = HooksEngine(
      shellExecutor: (_, __, ___) async => (exitCode: 2, output: 'generated file'),
      httpExecutor: (_, __, ___) async => (statusCode: 403, body: 'policy denied'),
    );

    final bad = engine.addOrUpdateHook(
      const HookConfig(
        id: 'bad',
        name: 'Bad',
        event: HookEvent.postApply,
        kind: HookKind.shell,
        target: 'rm -rf ~/oops',
        enabled: true,
      ),
    );
    expect(bad.ok, isFalse);

    engine.addOrUpdateHook(
      const HookConfig(
        id: 'sh_block',
        name: 'Shell Block',
        event: HookEvent.preToolUse,
        kind: HookKind.shell,
        target: 'echo check',
        enabled: true,
        canBlock: true,
      ),
    );
    engine.addOrUpdateHook(
      const HookConfig(
        id: 'http_block',
        name: 'HTTP Block',
        event: HookEvent.preToolUse,
        kind: HookKind.http,
        target: 'http://127.0.0.1:9999/check',
        enabled: true,
        canBlock: true,
      ),
    );

    final res = await engine.runForEvent(
      event: HookEvent.preToolUse,
      projectDir: '/tmp',
      tool: 'edit_file',
    );
    expect(res.length, 2);
    expect(res.every((r) => r.blocked), isTrue);
  });

  test('SkillsManager ships built-ins, parses frontmatter, and expands \$ARGUMENTS', () {
    final mgr = SkillsManager();
    expect(mgr.fuzzySearch('fix').first.slashCommand, '/fix-lint');
    final parsed = SkillDefinition.parseMarkdown(
      '---\nname: review-pr\ndescription: Review PR\ntools: [read_file, git_diff]\n---\nReview \$ARGUMENTS carefully.',
      fallbackName: 'fallback',
    );
    expect(parsed.name, 'review-pr');
    expect(parsed.allowedTools, ['read_file', 'git_diff']);
    expect(parsed.expand('#42'), 'Review #42 carefully.');
  });

  test('CodebaseIndexer skips unchanged hash on re-index', () async {
    final dir = await Directory.systemTemp.createTemp('dodroide_rag_');
    try {
      await File(p.join(dir.path, 'worker.kt')).writeAsString(
        'class WorkerEngine {\n  fun runTask() {}\n}\n',
      );
      final idx = CodebaseIndexer(projectRootPath: dir.path);
      expect(await idx.indexSingleFile('worker.kt'), isTrue);
      // Same content hash -> skipped!
      expect(await idx.indexSingleFile('worker.kt'), isFalse);
      idx.dispose();
    } finally {
      await dir.delete(recursive: true);
    }
  });

  testWidgets('Phase 4 manager screens and IndexHealthCard render cleanly at 375x812', (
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
            children: const [
              SizedBox(
                height: 280,
                child: HooksManagerScreen(hooks: HooksEngine.shippedExamples),
              ),
              SizedBox(
                height: 260,
                child: SkillsManagerScreen(skills: SkillsManager.builtInSkills),
              ),
              Padding(
                padding: EdgeInsets.all(16),
                child: IndexHealthCard(
                  stats: CodebaseIndexStats(filesIndexed: 12, chunkCount: 44, storageBytes: 8192),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Hooks Manager'), findsOneWidget);
    expect(find.text('Skills Manager'), findsOneWidget);
    expect(find.text('Codebase Index'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
