import 'dart:convert';
import 'dart:io';
import 'support/temp_dir.dart';
import 'package:dodroide/app.dart';
import 'package:dodroide/engine/engine_auth.dart';
import 'package:dodroide/engine/engine_controller.dart';
import 'package:dodroide/engine/engine_server.dart';
import 'package:dodroide/engine/session_journal.dart';
import 'package:dodroide/engine/task_scheduler.dart';
import 'package:dodroide/features/projects/projects_controller.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:dodroide/features/storage/storage_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _FakeStorageCtrl extends StorageController {
  @override
  Future<StorageSettingsState> build() async => const StorageSettingsState(
    mode: StorageMode.fastMode,
    fastModeRootPath: '/tmp/dodroide_p3',
    freeSpaceBytes: 4 * 1024 * 1024 * 1024,
  );
}

class _FakeProjectsCtrl extends ProjectsController {
  @override
  Future<ProjectsState> build() async => const ProjectsState();
}

class _FakeEngineCtrl extends EngineController {
  @override
  Future<EngineState> build() async => EngineState(
    health: EngineHealth.healthy,
    port: 4096,
    authToken: 'test-token',
    ignoringBatteryOpt: false,
    queuedTasks: [
      QueuedTask(
        id: 't1',
        title: 'Run unit tests',
        prompt: 'flutter test',
        status: QueuedTaskStatus.pending,
        createdAt: DateTime(2026, 12, 22),
      ),
    ],
    schedules: const [
      ScheduledTask(
        id: 's1',
        title: 'Daily API check',
        prompt: 'Check APIs',
        kind: ScheduleKind.cron,
        expression: '0 9 * * *',
        wifiOnly: true,
      ),
    ],
  );
}

void main() {
  group('EngineServer Auth & Approvals', () {
    HttpOverrides? prevOverrides;
    setUp(() {
      prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
    });
    tearDown(() {
      HttpOverrides.global = prevOverrides;
    });

    test(
      'rejects unauthenticated requests with 401 and accepts valid token',
      () async {
        final auth = EngineAuth.generate();
        final server = EngineServer(auth: auth, preferredPort: 0);
        final port = await server.start();
        addTearDown(server.dispose);

        final uri = Uri.parse('http://127.0.0.1:$port/health');

        final noToken = await http.get(uri);
        expect(noToken.statusCode, 401);

        final badToken = await http.get(
          uri,
          headers: {'X-DoDroide-Token': 'wrong'},
        );
        expect(badToken.statusCode, 401);

        final ok = await http.get(
          uri,
          headers: {'X-DoDroide-Token': auth.token},
        );
        expect(ok.statusCode, 200);
        final body = jsonDecode(ok.body) as Map<String, dynamic>;
        expect(body['status'], 'ok');
      },
    );

    test(
      'resolves pending approval via HTTP POST (simulating notification Approve)',
      () async {
        final auth = EngineAuth.generate();
        final server = EngineServer(auth: auth, preferredPort: 0);
        final port = await server.start();
        addTearDown(server.dispose);

        final pending = server.createApproval(
          id: 'apr_42',
          title: 'Submit form',
          detail: 'Confirm signup submit?',
        );

        final resp = await http.post(
          Uri.parse('http://127.0.0.1:$port/approvals/apr_42'),
          headers: {
            'Content-Type': 'application/json',
            'X-DoDroide-Token': auth.token,
          },
          body: jsonEncode({'approved': true}),
        );
        expect(resp.statusCode, 200);
        expect(await pending.completer.future, isTrue);
      },
    );
  });

  group('SessionJournal', () {
    test('detects incomplete session and clears it once completed', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'dodroide_journal_',
      );
      addTearDown(() async => deleteTempDir(tempDir));

      final backend = LocalFsStorageBackend(rootPath: tempDir.path);
      final journal = SessionJournal(backend);

      await journal.append(
        'projects/demo',
        JournalEvent(
          sessionId: 'sess_1',
          projectName: 'demo',
          type: JournalEventType.runStarted,
          stepIndex: 0,
          summary: 'Started refactor',
          timestamp: DateTime(2026, 12, 22, 10, 0),
        ),
      );
      await journal.append(
        'projects/demo',
        JournalEvent(
          sessionId: 'sess_1',
          projectName: 'demo',
          type: JournalEventType.stepProgress,
          stepIndex: 3,
          summary: 'Edited auth.dart',
          timestamp: DateTime(2026, 12, 22, 10, 2),
        ),
      );

      final incomplete = await journal.findIncompleteSessions('projects/demo');
      expect(incomplete.length, 1);
      expect(incomplete.first.lastStepIndex, 3);

      await journal.append(
        'projects/demo',
        JournalEvent(
          sessionId: 'sess_1',
          projectName: 'demo',
          type: JournalEventType.runCompleted,
          stepIndex: 4,
          summary: 'Done',
          timestamp: DateTime(2026, 12, 22, 10, 5),
        ),
      );
      expect(await journal.findIncompleteSessions('projects/demo'), isEmpty);
    });
  });

  group('CronExpression', () {
    test('computes next occurrence for daily and interval cron', () {
      final daily = CronExpression.parse('0 9 * * *');
      final next = daily.nextOccurrence(DateTime(2026, 12, 22, 8, 30));
      expect(next, DateTime(2026, 12, 22, 9, 0));

      final every15 = CronExpression.parse('*/15 * * * *');
      expect(
        every15.nextOccurrence(DateTime(2026, 12, 22, 10, 4)),
        DateTime(2026, 12, 22, 10, 15),
      );

      expect(
        () => CronExpression.parse('bad cron'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('TasksBackboneScreen Responsive Tests', () {
    testWidgets('renders engine status, queue, and schedule on 1280px tablet', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageControllerProvider.overrideWith(_FakeStorageCtrl.new),
            projectsControllerProvider.overrideWith(_FakeProjectsCtrl.new),
            engineControllerProvider.overrideWith(_FakeEngineCtrl.new),
          ],
          child: const DoDroideApp(),
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.schedule));
      await tester.pumpAndSettle();

      expect(find.text('Token Auth Active'), findsOneWidget);
      expect(find.text('Run unit tests'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Daily API check'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Daily API check'), findsOneWidget);
    });
  });
}
