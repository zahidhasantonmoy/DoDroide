import 'package:dodroide/app.dart';
import 'package:dodroide/core/theme/cadence_colors.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/core/theme/cadence_typography.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/features/browser/browser_agent_screen.dart';
import 'package:dodroide/features/chat/chat_screen.dart';
import 'package:dodroide/features/ide/ide_workspace_screen.dart';
import 'package:dodroide/features/projects/project_models.dart';
import 'package:dodroide/features/projects/projects_controller.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:dodroide/features/terminal/terminal_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestStorageController extends StorageController {
  @override
  Future<StorageSettingsState> build() async => const StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: '/data/DoDroide',
    freeSpaceBytes: 4 * 1024 * 1024 * 1024,
  );
}

class _TestProjectsController extends ProjectsController {
  @override
  Future<ProjectsState> build() async => ProjectsState(
    activeProjectId: 'p1',
    projects: [
      ProjectRecord(
        id: 'p1',
        name: 'dodroide-app',
        path: '/data/DoDroide/dodroide-app',
        isExternal: false,
        branch: 'main',
        createdAt: DateTime.now().subtract(const Duration(days: 2)),
        lastOpenedAt: DateTime.now().subtract(const Duration(minutes: 4)),
      ),
    ],
  );
}

class _TestEngineController extends EngineController {
  @override
  Future<EngineState> build() async => const EngineState(
    health: EngineHealth.healthy,
    port: 4096,
    authToken: 'test-token',
  );
}

void main() {
  List<Override> overrides() => [
    storageControllerProvider.overrideWith(_TestStorageController.new),
    projectsControllerProvider.overrideWith(_TestProjectsController.new),
    engineControllerProvider.overrideWith(_TestEngineController.new),
  ];

  group('DoDroide Dark Design System Tokens', () {
    test('dark palette matches Stitch hex specifications exactly', () {
      const c = CadenceColors.dark;
      expect(c.surface, const Color(0xFF0D1117));
      expect(c.surfaceContainerLowest, const Color(0xFF090C10));
      expect(c.surfaceContainerLow, const Color(0xFF161B22));
      expect(c.surfaceContainer, const Color(0xFF1C2128));
      expect(c.surfaceContainerHigh, const Color(0xFF22272E));
      expect(c.surfaceContainerHighest, const Color(0xFF2D333B));
      expect(c.outlineVariant, const Color(0xFF30363D));
      expect(c.primary, const Color(0xFF4F46E5));
      expect(c.accent, const Color(0xFF6366F1));
      expect(c.modePlan, const Color(0xFF1F6FEB));
      expect(c.modeAsk, const Color(0xFF0891B2));
      expect(c.modeBuild, const Color(0xFF4F46E5));
    });

    test('typography uses Stitch font families', () {
      expect(CadenceTypography.headlineFamily, 'RedHatText');
      expect(CadenceTypography.bodyFamily, 'InstrumentSans');
      expect(CadenceTypography.monoFamily, 'SplineSansMono');
    });

    test('dark ThemeData uses near-black scaffold and flat cards', () {
      final theme = CadenceTheme.dark();
      expect(theme.scaffoldBackgroundColor, const Color(0xFF0D1117));
      expect(theme.cardTheme.elevation, 0);
      expect(theme.cardTheme.color, const Color(0xFF161B22));
    });
  });

  group('Adapted Mobile Screens (375x812)', () {
    testWidgets('Projects Home renders segmented filter, Extensions card, FAB, and 5-item nav', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(overrides: overrides(), child: const DoDroideApp()),
      );
      await tester.pumpAndSettle();

      // 5-item phone bottom nav
      final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(nav.destinations.length, 5);

      // Stitch Extensions summary card & project card
      expect(find.text('Extensions'), findsOneWidget);
      expect(find.text('AGENTS.md'), findsOneWidget);
      expect(find.text('dodroide-app'), findsOneWidget);
      expect(find.text('Resume'), findsOneWidget);
      expect(find.text('GitHub'), findsOneWidget);

      // Navigate to Chat
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(find.text('What are we building?'), findsOneWidget);
      expect(find.text('Build'), findsOneWidget);

      // Open Mode Picker sheet
      await tester.tap(find.text('Build'));
      await tester.pumpAndSettle();
      expect(find.text('Select agent mode'), findsOneWidget);
      expect(find.text('Plan'), findsOneWidget);
      expect(find.text('Ask'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();

      // Navigate to Code Editor
      await tester.tap(find.text('Code'));
      await tester.pumpAndSettle();
      expect(find.byType(IdeWorkspaceScreen), findsOneWidget);
      expect(find.text('Files'), findsOneWidget);
      expect(find.text('Problems'), findsOneWidget);

      // Navigate to Terminal (via bottom NavigationBar, not the editor's bottom panel tab)
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Terminal'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TerminalScreen), findsOneWidget);
      expect(find.text('Ctrl'), findsOneWidget);
      expect(find.text('Alt'), findsOneWidget);

      // Navigate to Browser Agent
      await tester.tap(find.text('Browser'));
      await tester.pumpAndSettle();
      expect(find.byType(BrowserAgentScreen), findsOneWidget);
      expect(find.text('Captured'), findsOneWidget);
      expect(find.text('Pause'), findsOneWidget);
    });
  });

  group('Adapted Desktop/Tablet Viewport (1280x800)', () {
    testWidgets('renders left rail and switches cleanly without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(overrides: overrides(), child: const DoDroideApp()),
      );
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('dodroide-app'), findsOneWidget);
      expect(find.text('Extensions'), findsOneWidget);
    });
  });
}
