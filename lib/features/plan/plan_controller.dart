import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../projects/projects_controller.dart';
import '../storage/project_storage_resolver.dart';
import '../storage/storage_backend.dart';
import '../storage/storage_repository.dart';
import 'plan_models.dart';

typedef PhaseRunner =
    Future<({bool passed, String report})> Function(
      PlanPhase phase, {
      String? failureContext,
    });

class PlanController extends Notifier<PlanArtifact?> {
  static const String artifactPath = '.codingagent/artifacts/active_plan.json';
  bool _disposed = false;
  bool _pauseRequested = false;

  @override
  PlanArtifact? build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    Future.microtask(() {
      if (!_disposed) loadActivePlan();
    });
    return null;
  }

  Future<({StorageBackend backend, String root})> _resolve() async {
    final storage = await ref.read(storageControllerProvider.future);
    final projects = await ref.read(projectsControllerProvider.future);
    final resolved = ProjectStorageResolver.resolve(
      repository: ref.read(storageRepositoryProvider),
      storage: storage,
      activeProject: projects.activeProject,
    );
    return (backend: resolved.backend, root: resolved.relativeRoot);
  }

  String _scoped(String root, String rel) => root.isEmpty ? rel : '$root/$rel';

  Future<void> loadActivePlan() async {
    try {
      final proj = await _resolve();
      final path = _scoped(proj.root, artifactPath);
      if (!await proj.backend.exists(path)) return;
      final raw = await proj.backend.readText(path);
      if (_disposed) return;
      final loaded = PlanArtifact.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      // If the app was killed mid-build, keep progress and mark paused for Resume.
      state = loaded.isBuilding
          ? loaded.copyWith(isBuilding: false, isPaused: true)
          : loaded;
    } catch (_) {}
  }

  Future<void> setPlan(PlanArtifact artifact) async {
    state = artifact;
    await _persist(artifact);
  }

  Future<void> _persist(PlanArtifact artifact) async {
    try {
      final proj = await _resolve();
      await proj.backend.writeText(
        _scoped(proj.root, artifactPath),
        const JsonEncoder.withIndent('  ').convert(artifact.toJson()),
      );
    } catch (_) {}
  }

  Future<void> toggleTask(String phaseId, String taskId) async {
    final current = state;
    if (current == null) return;
    final phases = [
      for (final p in current.phases)
        if (p.id == phaseId)
          p.copyWith(
            tasks: [
              for (final t in p.tasks)
                if (t.id == taskId) t.copyWith(done: !t.done) else t,
            ],
          )
        else
          p,
    ];
    final updated = current.copyWith(phases: phases);
    state = updated;
    await _persist(updated);
  }

  void pauseBuild() {
    _pauseRequested = true;
    final current = state;
    if (current != null) {
      final updated = current.copyWith(isPaused: true);
      state = updated;
      _persist(updated);
    }
  }

  Future<void> stopBuild() async {
    _pauseRequested = true;
    final current = state;
    if (current == null) return;
    final updated = current.copyWith(isBuilding: false, isPaused: false);
    state = updated;
    await _persist(updated);
  }

  Future<void> skipFailedPhase({PhaseRunner? runner}) async {
    final current = state;
    if (current == null) return;
    final idx = current.currentPhaseIndex;
    if (idx < 0 || idx >= current.phases.length) return;
    final phases = List<PlanPhase>.from(current.phases);
    phases[idx] = phases[idx].copyWith(
      status: PlanPhaseStatus.skipped,
      report: 'Skipped by user.',
    );
    final updated = current.copyWith(
      phases: phases,
      currentPhaseIndex: (idx + 1).clamp(0, phases.length),
      isPaused: false,
    );
    state = updated;
    await _persist(updated);
    if (runner != null && updated.currentPhaseIndex < phases.length) {
      await runBuild(runner: runner);
    }
  }

  Future<void> retryFixPhase({required PhaseRunner runner}) async {
    final current = state;
    if (current == null) return;
    final idx = current.currentPhaseIndex;
    if (idx < 0 || idx >= current.phases.length) return;
    final failureContext = current.phases[idx].report;
    await runBuild(runner: runner, initialFailureContext: failureContext);
  }

  /// Executes phases sequentially from `currentPhaseIndex`, persisting after
  /// every transition so killing the app resumes at the exact right phase.
  Future<void> runBuild({
    required PhaseRunner runner,
    String? initialFailureContext,
  }) async {
    var current = state;
    if (current == null) return;
    _pauseRequested = false;

    final startArtifact = current.copyWith(isBuilding: true, isPaused: false);
    state = startArtifact;
    await _persist(startArtifact);

    PlanArtifact active = startArtifact;
    var failCtx = initialFailureContext;
    for (var i = active.currentPhaseIndex; i < active.phases.length; i++) {
      if (_disposed || _pauseRequested) {
        active = active.copyWith(
          currentPhaseIndex: i,
          isBuilding: false,
          isPaused: true,
        );
        if (!_disposed) state = active;
        await _persist(active);
        return;
      }

      final phases = List<PlanPhase>.from(active.phases);
      final activePhase = phases[i].copyWith(status: PlanPhaseStatus.running);
      phases[i] = activePhase;
      active = active.copyWith(phases: phases, currentPhaseIndex: i);
      state = active;
      await _persist(active);

      final result = await runner(activePhase, failureContext: failCtx);
      failCtx = null;
      if (_disposed) return;

      final afterPhases = List<PlanPhase>.from(active.phases);
      if (result.passed) {
        afterPhases[i] = afterPhases[i].copyWith(
          status: PlanPhaseStatus.passed,
          report: result.report,
          tasks: [for (final t in afterPhases[i].tasks) t.copyWith(done: true)],
        );
        active = active.copyWith(phases: afterPhases, currentPhaseIndex: i + 1);
        state = active;
        await _persist(active);
      } else {
        afterPhases[i] = afterPhases[i].copyWith(
          status: PlanPhaseStatus.failed,
          report: result.report,
        );
        active = active.copyWith(
          phases: afterPhases,
          currentPhaseIndex: i,
          isBuilding: false,
          isPaused: true,
        );
        state = active;
        await _persist(active);
        return;
      }
    }

    active = active.copyWith(isBuilding: false, isPaused: false);
    if (!_disposed) state = active;
    await _persist(active);
  }
}

final planControllerProvider = NotifierProvider<PlanController, PlanArtifact?>(
  PlanController.new,
);
