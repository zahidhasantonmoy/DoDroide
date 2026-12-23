import 'package:dodroide/app.dart';
import 'package:dodroide/core/theme/cadence_colors.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/features/ide/diff_engine.dart';
import 'package:dodroide/features/ide/ide_controller.dart';
import 'package:dodroide/features/ide/syntax_highlight_controller.dart';
import 'package:dodroide/features/projects/projects_controller.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStorageCtrl extends StorageController {
  @override
  Future<StorageSettingsState> build() async => const StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: '/tmp/dodroide_p5',
    freeSpaceBytes: 4 * 1024 * 1024 * 1024,
  );
}

class _FakeProjectsCtrl extends ProjectsController {
  @override
  Future<ProjectsState> build() async => const ProjectsState();
}

class _FakeEngineCtrl extends EngineController {
  @override
  Future<EngineState> build() async => const EngineState(
    health: EngineHealth.healthy,
    port: 4096,
    authToken: 'test-token',
  );
}

class _FakeIdeCtrl extends IdeController {
  @override
  Future<IdeState> build() async {
    final diff = DiffEngine.compute(
      relativePath: 'lib/main.dart',
      originalContent: 'void main() {\n  print("old");\n}',
      modifiedContent: 'void main() {\n  print("new");\n}',
    );
    return IdeState(
      projectRoot: 'projects/demo',
      dirCache: const {
        '': [
          StorageEntry(
            name: 'lib',
            relativePath: 'projects/demo/lib',
            isDirectory: true,
            sizeBytes: 0,
            modifiedMs: 0,
          ),
          StorageEntry(
            name: 'README.md',
            relativePath: 'projects/demo/README.md',
            isDirectory: false,
            sizeBytes: 24,
            modifiedMs: 0,
          ),
        ],
      },
      openTabs: const [
        EditorTab(
          relativePath: 'README.md',
          fileName: 'README.md',
          content: '# Demo\nHello DoDroide',
          savedContent: '# Demo\nHello DoDroide',
        ),
      ],
      activeTabPath: 'README.md',
      pendingDiffs: [diff],
    );
  }
}

void main() {
  group('DiffEngine Per-Hunk Accept / Reject', () {
    test('reverts rejected hunk while preserving accepted hunk', () {
      const original =
          'line1\nline2\nline3\nline4\nline5\nline6\nline7\nline8\nline9\nline10';
      const modified =
          'LINE1\nline2\nline3\nline4\nline5\nline6\nline7\nline8\nline9\nLINE10';

      final diff = DiffEngine.compute(
        relativePath: 'test.txt',
        originalContent: original,
        modifiedContent: modified,
        contextLines: 1,
      );
      expect(diff.hunks.length, 2);

      // Reject first hunk only -> line1 reverts, line10 stays modified.
      final result = DiffEngine.applyHunks(
        diff,
        rejectedHunkIds: {diff.hunks.first.id},
      );
      expect(result.startsWith('line1\n'), isTrue);
      expect(result.endsWith('LINE10'), isTrue);

      // Reject both -> exact original string.
      final fullRevert = DiffEngine.applyHunks(
        diff,
        rejectedHunkIds: diff.hunks.map((h) => h.id).toSet(),
      );
      expect(fullRevert, original);
    });
  });

  group('SyntaxHighlightController', () {
    testWidgets('produces highlighted spans without errors', (tester) async {
      final ctrl = SyntaxHighlightController(
        text: 'final x = 42; // comment\nfinal s = "hello";',
        colors: CadenceColors.dark,
      );
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TextField(controller: ctrl)),
        ),
      );
      expect(find.byType(TextField), findsOneWidget);
    });
  });

  group('IdeWorkspace & CommandPalette Responsive Tests', () {
    List<Override> overrides() => [
      storageControllerProvider.overrideWith(_FakeStorageCtrl.new),
      projectsControllerProvider.overrideWith(_FakeProjectsCtrl.new),
      engineControllerProvider.overrideWith(_FakeEngineCtrl.new),
      ideControllerProvider.overrideWith(_FakeIdeCtrl.new),
    ];

    testWidgets('renders IDE split view and Command Palette on 1280px tablet', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(overrides: overrides(), child: const DoDroideApp()),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.code));
      await tester.pumpAndSettle();

      expect(find.text('README.md'), findsWidgets);

      // Open Command Palette via TopBar search icon.
      await tester.tap(find.byIcon(Icons.search).first);
      await tester.pumpAndSettle();
      expect(find.text('Open Config Editor'), findsOneWidget);
    });

    testWidgets('renders single-pane switcher on 375px phone and opens Diff', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(overrides: overrides(), child: const DoDroideApp()),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.code));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Files drawer'), findsOneWidget);
      expect(find.text('Editor'), findsOneWidget);
      await tester.tap(find.textContaining('Diff'));
      await tester.pumpAndSettle();
      expect(find.text('lib/main.dart'), findsOneWidget);
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Reject'), findsOneWidget);
    });
  });
}
