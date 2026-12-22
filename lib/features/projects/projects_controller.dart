import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_alert_center.dart';
import '../../platform/saf_channel.dart';
import '../storage/storage_backend.dart';
import '../storage/storage_repository.dart';
import '../storage/storage_tree_initializer.dart';
import 'project_models.dart';

@immutable
class ProjectsState {
  const ProjectsState({
    this.projects = const [],
    this.activeProjectId,
    this.searchQuery = '',
    this.filter = 'all',
  });

  final List<ProjectRecord> projects;
  final String? activeProjectId;
  final String searchQuery;
  final String filter;

  ProjectRecord? get activeProject {
    if (activeProjectId == null) return null;
    for (final proj in projects) {
      if (proj.id == activeProjectId) return proj;
    }
    return null;
  }

  List<ProjectRecord> get filteredProjects {
    final q = searchQuery.trim().toLowerCase();
    final list = projects.where((proj) {
      if (filter == 'external' && !proj.isExternal) return false;
      if (q.isEmpty) return true;
      return proj.name.toLowerCase().contains(q) ||
          proj.path.toLowerCase().contains(q) ||
          proj.branch.toLowerCase().contains(q);
    }).toList();

    list.sort((a, b) => b.lastOpenedAt.compareTo(a.lastOpenedAt));
    if (filter == 'recent') {
      return list.take(5).toList();
    }
    return list;
  }

  ProjectsState copyWith({
    List<ProjectRecord>? projects,
    String? activeProjectId,
    bool clearActive = false,
    String? searchQuery,
    String? filter,
  }) {
    return ProjectsState(
      projects: projects ?? this.projects,
      activeProjectId: clearActive
          ? null
          : (activeProjectId ?? this.activeProjectId),
      searchQuery: searchQuery ?? this.searchQuery,
      filter: filter ?? this.filter,
    );
  }
}

class ProjectsController extends AsyncNotifier<ProjectsState> {
  Future<File> _registryFile() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'DoDroide', 'meta'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, 'projects.json'));
  }

  @override
  Future<ProjectsState> build() async {
    final storage = await ref.watch(storageControllerProvider.future);
    final repo = ref.read(storageRepositoryProvider);
    final backend = repo.activeBackendFor(storage);

    final registered = await _loadRegistry();
    final byName = <String, ProjectRecord>{
      for (final proj in registered) proj.name: proj,
    };

    // Discover any managed folders already inside DoDroide/projects/
    try {
      final entries = await backend.listEntries('projects');
      for (final entry in entries) {
        if (!entry.isDirectory) continue;
        byName.putIfAbsent(
          entry.name,
          () => ProjectRecord(
            id: 'managed_${entry.name}',
            name: entry.name,
            path: entry.relativePath,
            isExternal: false,
            branch: 'main',
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              entry.modifiedMs > 0
                  ? entry.modifiedMs
                  : DateTime.now().millisecondsSinceEpoch,
            ),
            lastOpenedAt: DateTime.now(),
          ),
        );
      }
    } catch (_) {}

    final all = byName.values.toList()
      ..sort((a, b) => b.lastOpenedAt.compareTo(a.lastOpenedAt));
    return ProjectsState(
      projects: all,
      activeProjectId: all.isNotEmpty ? all.first.id : null,
    );
  }

  Future<List<ProjectRecord>> _loadRegistry() async {
    try {
      final file = await _registryFile();
      if (!await file.exists()) return const [];
      final decoded = jsonDecode(await file.readAsString()) as List<dynamic>;
      return decoded
          .map(
            (e) => ProjectRecord.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveRegistry(List<ProjectRecord> projects) async {
    try {
      final file = await _registryFile();
      await file.writeAsString(
        jsonEncode(projects.map((p) => p.toJson()).toList()),
        flush: true,
      );
    } catch (_) {}
  }

  void setSearchQuery(String query) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(searchQuery: query));
  }

  void setFilter(String filter) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(filter: filter));
  }

  void setActiveProject(String projectId) {
    final current = state.valueOrNull;
    if (current == null) return;
    final updated = current.projects
        .map(
          (p) =>
              p.id == projectId ? p.copyWith(lastOpenedAt: DateTime.now()) : p,
        )
        .toList();
    _saveRegistry(updated);
    state = AsyncData(
      current.copyWith(projects: updated, activeProjectId: projectId),
    );
  }

  Future<ProjectRecord?> createProject({
    required String rawName,
    required ProjectSourceType source,
    String? templateId,
  }) async {
    final name = ProjectNameValidator.sanitize(rawName);
    if (!ProjectNameValidator.isValid(name)) {
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.storage,
            severity: ErrorSeverity.warning,
            title: 'Invalid project name',
            message: 'Use 3–40 lowercase letters, numbers, or hyphens.',
          );
      return null;
    }

    if (source == ProjectSourceType.github) {
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.git,
            severity: ErrorSeverity.info,
            title: 'Git clone arrives in Phase 6',
            message:
                'Bundled git toolchain will be added in Phase 6. Create an Empty or Template project for now.',
          );
      return null;
    }

    final current = state.valueOrNull ?? const ProjectsState();
    final storage = await ref.read(storageControllerProvider.future);
    final repo = ref.read(storageRepositoryProvider);
    final backend = repo.activeBackendFor(storage);
    final relPath = 'projects/$name';

    try {
      await StorageTreeInitializer.initializeProjectStructure(
        backend,
        projectRelativeRoot: relPath,
        projectName: name,
      );

      if (source == ProjectSourceType.template && templateId != null) {
        final tpl = ProjectTemplate.builtIn.firstWhere(
          (t) => t.id == templateId,
          orElse: () => ProjectTemplate.builtIn.first,
        );
        for (final entry in tpl.files.entries) {
          await backend.writeText('$relPath/${entry.key}', entry.value);
        }
      }

      final now = DateTime.now();
      final record = ProjectRecord(
        id: 'managed_$name',
        name: name,
        path: relPath,
        isExternal: false,
        branch: 'main',
        createdAt: now,
        lastOpenedAt: now,
        templateId: templateId,
      );

      final updated = [
        record,
        ...current.projects.where((p) => p.id != record.id),
      ];
      await _saveRegistry(updated);
      state = AsyncData(
        current.copyWith(projects: updated, activeProjectId: record.id),
      );
      return record;
    } catch (e, st) {
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.storage,
            severity: ErrorSeverity.error,
            title: 'Could not create project',
            message: e.toString(),
            technicalDetails: st.toString(),
          );
      return null;
    }
  }

  Future<ProjectRecord?> attachExternalProject() async {
    final current = state.valueOrNull ?? const ProjectsState();
    final repo = ref.read(storageRepositoryProvider);
    try {
      // Spec §1.6: Reject root storage (/sdcard) for external projects.
      final pick = await repo.safChannel.pickDirectory(allowRoot: false);
      final safBackend = SafStorageBackend(
        treeUri: pick.uri,
        safChannel: repo.safChannel,
      );
      final sanitized = ProjectNameValidator.sanitize(pick.displayName);
      final name = sanitized.length >= 3 ? sanitized : 'external-project';

      await StorageTreeInitializer.initializeProjectStructure(
        safBackend,
        projectRelativeRoot: '',
        projectName: name,
      );

      final now = DateTime.now();
      final record = ProjectRecord(
        id: 'ext_${pick.uri.hashCode}',
        name: pick.displayName,
        path: pick.uri,
        safUri: pick.uri,
        isExternal: true,
        branch: 'local',
        createdAt: now,
        lastOpenedAt: now,
      );

      final updated = [
        record,
        ...current.projects.where((p) => p.id != record.id),
      ];
      await _saveRegistry(updated);
      state = AsyncData(
        current.copyWith(projects: updated, activeProjectId: record.id),
      );
      return record;
    } on SafException catch (e) {
      if (e.code == 'SAF_CANCELLED') return null;
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.storage,
            severity: ErrorSeverity.error,
            title: 'Cannot open external folder',
            message: e.message,
            code: e.code,
          );
      return null;
    }
  }

  Future<void> renameProject(String projectId, String newRawName) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final target = current.projects.firstWhere((p) => p.id == projectId);
    final sanitized = ProjectNameValidator.sanitize(newRawName);
    if (!ProjectNameValidator.isValid(sanitized)) return;

    if (!target.isExternal) {
      final storage = await ref.read(storageControllerProvider.future);
      final backend = ref
          .read(storageRepositoryProvider)
          .activeBackendFor(storage);
      await backend.movePath(target.path, 'projects/$sanitized');
    }

    final updated = current.projects.map((p) {
      if (p.id != projectId) return p;
      return p.copyWith(
        name: sanitized,
        path: p.isExternal ? p.path : 'projects/$sanitized',
      );
    }).toList();
    await _saveRegistry(updated);
    state = AsyncData(current.copyWith(projects: updated));
  }

  Future<void> removeFromList(String projectId) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final updated = current.projects.where((p) => p.id != projectId).toList();
    await _saveRegistry(updated);
    state = AsyncData(
      current.copyWith(
        projects: updated,
        activeProjectId: current.activeProjectId == projectId
            ? (updated.isNotEmpty ? updated.first.id : null)
            : current.activeProjectId,
        clearActive: current.activeProjectId == projectId && updated.isEmpty,
      ),
    );
  }

  Future<void> deleteProjectWithFiles(String projectId) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final target = current.projects.firstWhere((p) => p.id == projectId);
    if (!target.isExternal) {
      final storage = await ref.read(storageControllerProvider.future);
      final backend = ref
          .read(storageRepositoryProvider)
          .activeBackendFor(storage);
      await backend.deletePath(target.path);
    }
    await removeFromList(projectId);
  }
}

final projectsControllerProvider =
    AsyncNotifierProvider<ProjectsController, ProjectsState>(
      ProjectsController.new,
    );
