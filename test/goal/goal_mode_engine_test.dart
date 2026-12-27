import 'dart:convert';
import 'dart:io';
import 'package:dodroide/engine/goal/auditor.dart';
import 'package:dodroide/engine/goal/curator.dart';
import 'package:dodroide/engine/goal/dispatcher.dart';
import 'package:dodroide/engine/goal/goal_models.dart';
import 'package:dodroide/engine/goal/goal_orchestrator.dart';
import 'package:dodroide/engine/goal/goal_protocols.dart';
import 'package:dodroide/engine/goal/goal_store.dart';
import 'package:dodroide/engine/goal/inbox_classifier.dart';
import 'package:dodroide/engine/goal/locker.dart';
import 'package:dodroide/engine/goal/merge_queue.dart';
import 'package:dodroide/engine/goal/role_model_router.dart';
import 'package:dodroide/engine/goal/supervisor_role.dart';
import 'package:dodroide/engine/goal/unattended_evaluator.dart';
import 'package:dodroide/engine/goal/verifier_role.dart';
import 'package:dodroide/engine/goal/worker_pool.dart';
import 'package:dodroide/engine/llm_router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeMergeExecutor implements MergeExecutor {
  _FakeMergeExecutor({this.conflictFiles = const []});
  final List<String> conflictFiles;
  int concurrentMerges = 0;
  int peakConcurrentMerges = 0;

  @override
  Future<bool> isGitRepo() async => true;

  @override
  Future<({bool clean, List<String> conflictFiles})> rebaseOntoBase({
    required String branch,
    required String baseBranch,
  }) async {
    concurrentMerges++;
    if (concurrentMerges > peakConcurrentMerges) {
      peakConcurrentMerges = concurrentMerges;
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
    concurrentMerges--;
    return (clean: conflictFiles.isEmpty, conflictFiles: conflictFiles);
  }

  @override
  Future<({int exitCode, String output})> runVerify(String command) async =>
      (exitCode: 0, output: 'All tests passed');

  @override
  Future<bool> mergeToBase({
    required String branch,
    required String baseBranch,
  }) async => true;
}

void main() {
  group('P1 · GoalStore atomic writes & strict JSON protocols', () {
    test('round-trips GoalRecord, queues.json, and archives journal', () async {
      final tmp = await Directory.systemTemp.createTemp('goal_store_');
      addTearDown(() => tmp.delete(recursive: true));

      final store = GoalStore(projectRootPath: tmp.path, maxJournalEntries: 3);
      final g = GoalRecord(
        id: 'goal_test_01',
        goal: 'Add dark mode',
        status: GoalStatus.running,
        baseBranch: 'main',
        createdAt: DateTime(2026, 12, 27, 14, 0),
        plan: const [
          GoalTask(
            id: 'T1',
            title: 'Palette',
            acceptance: ['tokens compile'],
            lockedFiles: ['lib/theme.dart'],
          ),
        ],
      );
      await store.save(g);

      final loaded = await store.load('goal_test_01');
      expect(loaded, isNotNull);
      expect(loaded!.goal, 'Add dark mode');
      expect(loaded.plan.single.id, 'T1');
      expect(await store.findInterruptedGoal(), isNotNull);

      await store.appendJournal(
        'goal_test_01',
        actor: 'W1',
        bullets: ['note 1', 'note 2', 'note 3', 'note 4'],
      );
      final archive = await File(store.journalArchivePath('goal_test_01'))
          .readAsString();
      expect(archive, contains('note 1'));
      final journal = await store.readJournal('goal_test_01');
      expect(journal, contains('note 4'));
    });

    test('repairs trailing commas and fenced JSON from Supervisor', () {
      const messy = '```json\n{"decision":"next_task","task_id":"T1","acceptance_met":true,"directive":"go","reason":"ok",}\n```';
      final dec = GoalProtocols.parseDecision(messy);
      expect(dec.decision, SupervisorDecisionKind.nextTask);
      expect(dec.acceptanceMet, isTrue);
    });

    test('invalid Supervisor JSON x3 throws SupervisorJsonBlockedException', () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': 'not json at all'},
              },
            ],
          }),
          200,
        ),
      );
      final roleRouter = RoleModelRouter(
        router: LlmRouter(client: client, maxRetries: 0),
        roleChains: {
          GoalAiRole.supervisor: const [
            ProviderEndpoint(
              name: 's1',
              baseUrl: 'https://s1.example/v1',
              model: 'm1',
            ),
          ],
        },
      );
      final sup = SupervisorRole(roleRouter: roleRouter);
      expect(
        () => sup.planGoal(
          goal: 'test',
          agentsMd: '',
          fileTreeSummary: '',
          readmeTail: '',
        ),
        throwsA(isA<SupervisorJsonBlockedException>()),
      );
    });
  });

  group('P2 · Dispatcher DAG, cycles, implicit deps & priority', () {
    const dispatcher = Dispatcher();

    test('detects dependency cycles with explicit path', () {
      const plan = [
        GoalTask(id: 'T1', title: 'A', deps: ['T2']),
        GoalTask(id: 'T2', title: 'B', deps: ['T1']),
      ];
      final res = dispatcher.buildDag(plan);
      expect(res.validation.isValid, isFalse);
      expect(res.validation.cyclePath, containsAll(['T1', 'T2']));
    });

    test('adds implicit dependency when locked_files intersect', () {
      const plan = [
        GoalTask(id: 'T1', title: 'A', lockedFiles: ['lib/app.dart']),
        GoalTask(id: 'T2', title: 'B', lockedFiles: ['./lib/app.dart']),
        GoalTask(id: 'T3', title: 'C', lockedFiles: ['lib/other.dart']),
      ];
      final res = dispatcher.buildDag(plan);
      expect(res.validation.isValid, isTrue);
      expect(res.validation.implicitDepsAdded.length, 1);
      final t2 = res.plan.firstWhere((t) => t.id == 'T2');
      expect(t2.deps, contains('T1'));
    });

    test('orders readyQ by critical path then pinned then estimate', () {
      const plan = [
        GoalTask(id: 'T1', title: 'Short leaf', estimatedMinutes: 2),
        GoalTask(id: 'T2', title: 'Critical root', estimatedMinutes: 5),
        GoalTask(id: 'T3', title: 'Child of T2', deps: ['T2'], estimatedMinutes: 10),
        GoalTask(id: 'T4', title: 'Pinned', pinned: true, estimatedMinutes: 3),
      ];
      final built = dispatcher.buildDag(plan);
      final readyQ = dispatcher.buildReadyQueue(built.plan);
      expect(readyQ.first, 'T2');
      expect(readyQ[1], 'T4');
    });
  });

  group('P3 · WorkerPool, Locker & MergeQueue 20x stress test', () {
    test('3 independent tasks with 2 workers: zero file races, sequential merges', () async {
      for (var run = 0; run < 20; run++) {
        final locker = Locker();
        final mergeExec = _FakeMergeExecutor();
        final mergeQueue = MergeQueue(locker: locker, executor: mergeExec);
        final activeFiles = <String>{};
        var raceDetected = false;

        final pool = WorkerPool(
          goalId: 'stress_$run',
          locker: locker,
          maxWorkers: 2,
          runner: ({
            required workerId,
            required branch,
            required task,
            required handoffPacket,
            required onStep,
            required pollInboxInjection,
            required isPausedOrCancelled,
          }) async {
            for (final f in task.lockedFiles) {
              if (!activeFiles.add(f)) raceDetected = true;
            }
            await Future<void>.delayed(const Duration(milliseconds: 2));
            for (final f in task.lockedFiles) {
              activeFiles.remove(f);
            }
            return WorkerTaskOutput(
              taskId: task.id,
              workerId: workerId,
              branch: branch,
              success: true,
              summary: 'done ${task.id}',
              filesModified: task.lockedFiles,
            );
          },
        );

        const tasks = [
          GoalTask(id: 'T1', title: 'A', lockedFiles: ['a.dart']),
          GoalTask(id: 'T2', title: 'B', lockedFiles: ['b.dart']),
          GoalTask(id: 'T3', title: 'C', lockedFiles: ['a.dart']),
        ];
        final f1 = pool.dispatch(task: tasks[0], handoffPacket: 'h1');
        final f2 = pool.dispatch(task: tasks[1], handoffPacket: 'h2');
        final f3Blocked = pool.dispatch(task: tasks[2], handoffPacket: 'h3');
        expect(f1, isNotNull);
        expect(f2, isNotNull);
        expect(f3Blocked, isNull); // max_workers=2 & a.dart locked

        final outs = await Future.wait([f1!, f2!]);
        final merges = await Future.wait(
          outs.map(
            (o) => mergeQueue.enqueue(
              MergeRequest(
                goalId: 'stress_$run',
                taskId: o.taskId,
                workerId: o.workerId,
                branch: o.branch,
                baseBranch: 'main',
              ),
            ),
          ),
        );
        expect(raceDetected, isFalse);
        expect(mergeExec.peakConcurrentMerges, 1);
        expect(merges.every((m) => m.merged), isTrue);
        expect(locker.activeLocks, isEmpty);
      }
    });

    test('merge conflict returns merged=false with conflict files', () async {
      final locker = Locker();
      final mq = MergeQueue(
        locker: locker,
        executor: _FakeMergeExecutor(conflictFiles: ['lib/main.dart']),
      );
      final res = await mq.enqueue(
        const MergeRequest(
          goalId: 'g1',
          taskId: 'T1',
          workerId: 'W1',
          branch: 'goal/g1/w1',
          baseBranch: 'main',
        ),
      );
      expect(res.merged, isFalse);
      expect(res.rebaseClean, isFalse);
      expect(res.conflictFiles, ['lib/main.dart']);
    });
  });

  group('P4 · Blind Verifier separation of duties & flaky check', () {
    test('Verifier prompt provably excludes worker self-assessment', () {
      const task = GoalTask(
        id: 'T1',
        title: 'Add mutex',
        detail: 'Guard refresh token with Mutex',
        acceptance: ['Only one refresh runs concurrently'],
      );
      final prompt = GoalProtocols.buildVerifierPrompt(
        task: task,
        diffText: '+ final mutex = Mutex();',
        verifyOutput: 'exit 0',
        journalTail: '- switched to mutex',
      );
      expect(prompt, isNot(contains('worker_summary')));
      expect(prompt, contains('Only one refresh runs concurrently'));
    });
  });

  group('P5 · InboxClassifier & Curator truncation logging', () {
    const classifier = InboxClassifier();

    test('classifies all 4 message classes accurately', () {
      const running = [
        GoalTask(
          id: 'T2',
          title: 'Edit login',
          lockedFiles: ['lib/login_screen.dart'],
          verifyCmd: 'flutter test',
        ),
      ];
      expect(
        classifier.classify('pause now', activeTasks: running),
        InboxMessageClass.control,
      );
      expect(
        classifier.classify('stop editing login_screen.dart', activeTasks: running),
        InboxMessageClass.currentTask,
      );
      expect(
        classifier.classify('also add a settings page', activeTasks: running),
        InboxMessageClass.scope,
      );
      expect(
        classifier.classify('remember we use Riverpod 2', activeTasks: running),
        InboxMessageClass.info,
      );
    });

    test('Curator compacts verify tail and logs truncation', () {
      final truncations = <String>[];
      final curator = Curator(
        maxVerifyLines: 10,
        onTruncation: (field, removed) => truncations.add('$field:$removed'),
      );
      final bigLog = List.generate(50, (i) => 'line $i').join('\n');
      final compacted = curator.compactVerifyOutput(bigLog);
      expect(compacted, contains('elided'));
      expect(truncations, isNotEmpty);
      expect(truncations.first, startsWith('verify_output_tail:'));
    });
  });

  group('P6 & P7 · Unattended Tiers, Hard Stops, Auditor & Role Rotation', () {
    test('rm -rf outside project is Tier-2 hard stop even when Unattended ON', () {
      final eval = UnattendedEvaluator();
      const cfg = UnattendedConfig(
        enabled: true,
        allowlist: ['rm *', './gradlew *'],
        riskThreshold: 100,
      );
      final d = eval.evaluate(
        toolName: 'run_command',
        commandOrPath: 'rm -rf ~/test',
        config: cfg,
      );
      expect(d.tier, ApprovalTier.tier2HardStop);
      expect(d.autoApproved, isFalse);
    });

    test('Tier-1 allowlisted command auto-approves under Unattended', () {
      final eval = UnattendedEvaluator();
      const cfg = UnattendedConfig(
        enabled: true,
        allowlist: ['./gradlew *'],
        riskThreshold: 40,
      );
      final d = eval.evaluate(
        toolName: 'run_command',
        commandOrPath: './gradlew assembleDebug',
        config: cfg,
      );
      expect(d.tier, ApprovalTier.tier1Allowlisted);
      expect(d.autoApproved, isTrue);
    });

    test('RoleModelRouter assigns distinct first-choice providers across roles', () {
      const pool = [
        ProviderEndpoint(name: 'p1', baseUrl: 'https://p1/v1', model: 'm1'),
        ProviderEndpoint(name: 'p2', baseUrl: 'https://p2/v1', model: 'm2'),
        ProviderEndpoint(name: 'p3', baseUrl: 'https://p3/v1', model: 'm3'),
      ];
      final chains = RoleModelRouter.buildDistinctChains(pool);
      expect(chains[GoalAiRole.worker]!.first.name, 'p1');
      expect(chains[GoalAiRole.supervisor]!.first.name, 'p2');
      expect(chains[GoalAiRole.verifier]!.first.name, 'p3');
    });

    test('GoalOrchestrator runs a 2-task goal end-to-end to done', () async {
      final tmp = await Directory.systemTemp.createTemp('goal_orch_');
      addTearDown(() => tmp.delete(recursive: true));

      final client = MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final sys = (body['messages'] as List).first['content'].toString();
        final user = (body['messages'] as List).last['content'].toString();
        String reply;
        if (sys.startsWith('You are the independent Verifier')) {
          reply = jsonEncode({
            'verdict': 'pass',
            'items': [
              {'criterion': 'ok', 'pass': true, 'evidence': 'exit 0'},
            ],
            'adversarial_notes': 'none',
          });
        } else if (user.startsWith('Create a minimal')) {
          reply = jsonEncode({
            'tasks': [
              {
                'id': 'T1',
                'title': 'First',
                'acceptance': ['a'],
                'deps': [],
                'locked_files': ['a.dart'],
              },
              {
                'id': 'T2',
                'title': 'Second',
                'acceptance': ['b'],
                'deps': ['T1'],
                'locked_files': ['b.dart'],
              },
            ],
          });
        } else {
          final taskId = user.contains('"task_id":"T2"') ? 'T2' : 'T1';
          reply = jsonEncode({
            'decision': taskId == 'T2' ? 'done' : 'next_task',
            'task_id': taskId,
            'acceptance_met': true,
            'directive': 'proceed',
            'reason': 'passed',
            'updated_plan': null,
          });
        }
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': reply},
              },
            ],
            'usage': {'prompt_tokens': 10, 'completion_tokens': 10},
          }),
          200,
        );
      });

      final roleRouter = RoleModelRouter(
        router: LlmRouter(client: client, maxRetries: 0),
        roleChains: RoleModelRouter.buildDistinctChains(const [
          ProviderEndpoint(name: 'p1', baseUrl: 'https://p1/v1', model: 'm1'),
          ProviderEndpoint(name: 'p2', baseUrl: 'https://p2/v1', model: 'm2'),
          ProviderEndpoint(name: 'p3', baseUrl: 'https://p3/v1', model: 'm3'),
        ]),
      );

      final store = GoalStore(projectRootPath: tmp.path);
      final auditor = Auditor(projectRootPath: tmp.path);
      final orch = GoalOrchestrator(
        store: store,
        auditor: auditor,
        supervisor: SupervisorRole(roleRouter: roleRouter),
        verifier: VerifierRole(roleRouter: roleRouter),
        roleRouter: roleRouter,
        mergeExecutor: _FakeMergeExecutor(),
        workerRunner: ({
          required workerId,
          required branch,
          required task,
          required handoffPacket,
          required onStep,
          required pollInboxInjection,
          required isPausedOrCancelled,
        }) async {
          onStep(1, 'editing ${task.id}');
          return WorkerTaskOutput(
            taskId: task.id,
            workerId: workerId,
            branch: branch,
            success: true,
            summary: 'completed ${task.id}',
            filesModified: task.lockedFiles,
            tokensUsed: 50,
            stepsDone: 1,
          );
        },
      );

      final finished = await orch.runGoal(
        initial: GoalRecord(
          id: 'goal_e2e_01',
          goal: 'Ship two-task goal',
          status: GoalStatus.running,
          baseBranch: 'main',
          createdAt: DateTime.now(),
        ),
        agentsMd: '',
        fileTreeSummary: 'lib/',
        readmeTail: '',
      );

      expect(finished.status, GoalStatus.done);
      expect(finished.completedTaskCount, 2);
      expect(finished.finalChecklist?.pass, isTrue);
    });
  });
}
