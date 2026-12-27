import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../../core/errors/app_error.dart';
import '../../core/errors/error_alert_center.dart';
import '../../core/performance/low_ram_profile.dart';
import '../config/config_repository.dart';
import '../projects/projects_controller.dart';
import '../storage/project_storage_resolver.dart';
import '../storage/storage_backend.dart';
import '../storage/storage_models.dart';
import '../storage/storage_repository.dart';
import 'diff_engine.dart';

const int kLargeFileThresholdBytes = 10 * 1024 * 1024; // 10 MB guard
const int kLargeFilePreviewBytes = 128 * 1024;

@immutable
class EditorTab {
  const EditorTab({
    required this.relativePath,
    required this.fileName,
    required this.content,
    required this.savedContent,
    this.isLargeFileTruncated = false,
  });

  final String relativePath;
  final String fileName;
  final String content;
  final String savedContent;
  final bool isLargeFileTruncated;

  bool get isDirty => content != savedContent;

  EditorTab copyWith({String? content, String? savedContent}) {
    return EditorTab(
      relativePath: relativePath,
      fileName: fileName,
      content: content ?? this.content,
      savedContent: savedContent ?? this.savedContent,
      isLargeFileTruncated: isLargeFileTruncated,
    );
  }
}

@immutable
class SearchMatch {
  const SearchMatch({
    required this.relativePath,
    required this.lineNumber,
    required this.preview,
  });

  final String relativePath;
  final int lineNumber;
  final String preview;
}

@immutable
class IdeState {
  const IdeState({
    this.projectRoot = '',
    this.dirCache = const {},
    this.expandedDirs = const {},
    this.openTabs = const [],
    this.activeTabPath,
    this.searchQuery = '',
    this.searchResults = const [],
    this.pendingDiffs = const [],
    this.rejectedHunks = const {},
    this.showChatDrawer = false,
  });

  final String projectRoot;
  final Map<String, List<StorageEntry>> dirCache;
  final Set<String> expandedDirs;
  final List<EditorTab> openTabs;
  final String? activeTabPath;
  final String searchQuery;
  final List<SearchMatch> searchResults;
  final List<FileDiff> pendingDiffs;
  final Map<String, Set<String>> rejectedHunks;
  final bool showChatDrawer;

  EditorTab? get activeTab {
    if (activeTabPath == null) return null;
    for (final t in openTabs) {
      if (t.relativePath == activeTabPath) return t;
    }
    return null;
  }

  IdeState copyWith({
    String? projectRoot,
    Map<String, List<StorageEntry>>? dirCache,
    Set<String>? expandedDirs,
    List<EditorTab>? openTabs,
    String? activeTabPath,
    bool clearActiveTab = false,
    String? searchQuery,
    List<SearchMatch>? searchResults,
    List<FileDiff>? pendingDiffs,
    Map<String, Set<String>>? rejectedHunks,
    bool? showChatDrawer,
  }) {
    return IdeState(
      projectRoot: projectRoot ?? this.projectRoot,
      dirCache: dirCache ?? this.dirCache,
      expandedDirs: expandedDirs ?? this.expandedDirs,
      openTabs: openTabs ?? this.openTabs,
      activeTabPath: clearActiveTab
          ? null
          : (activeTabPath ?? this.activeTabPath),
      searchQuery: searchQuery ?? this.searchQuery,
      searchResults: searchResults ?? this.searchResults,
      pendingDiffs: pendingDiffs ?? this.pendingDiffs,
      rejectedHunks: rejectedHunks ?? this.rejectedHunks,
      showChatDrawer: showChatDrawer ?? this.showChatDrawer,
    );
  }
}

class IdeController extends AsyncNotifier<IdeState> {
  static const String _draftsCachePath = 'app/cache/unsaved_drafts.json';
  Timer? _autoSaveTimer;
  bool _disposed = false;
  int _externalReloadSeq = 0;

  int get externalReloadSeq => _externalReloadSeq;

  @override
  Future<IdeState> build() async {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _autoSaveTimer?.cancel();
      _autoSaveTimer = null;
    });
    final resolved = await _resolveActiveBackend();
    List<StorageEntry> rootEntries = const [];
    if (resolved.relativeRoot.isNotEmpty || resolved.isExternal) {
      try {
        rootEntries = await resolved.backend.listEntries(resolved.relativeRoot);
      } catch (_) {}
    }

    return IdeState(
      projectRoot: resolved.relativeRoot,
      dirCache: {'': rootEntries},
    );
  }

  Future<({StorageBackend backend, String relativeRoot, bool isExternal})>
  _resolveActiveBackend() async {
    final storage = await ref.watch(storageControllerProvider.future);
    final projectsState = await ref.watch(projectsControllerProvider.future);
    final project = projectsState.activeProject;
    final repo = ref.read(storageRepositoryProvider);
    final resolved = ProjectStorageResolver.resolve(
      repository: repo,
      storage: storage,
      activeProject: project,
    );
    return (
      backend: resolved.backend,
      relativeRoot: resolved.relativeRoot,
      isExternal: project?.isExternal ?? false,
    );
  }

  Future<({StorageBackend backend, String relativeRoot, bool isExternal})>
  _readActiveBackend() async {
    final storage = await ref.read(storageControllerProvider.future);
    final projectsState = await ref.read(projectsControllerProvider.future);
    final project = projectsState.activeProject;
    final repo = ref.read(storageRepositoryProvider);
    final resolved = ProjectStorageResolver.resolve(
      repository: repo,
      storage: storage,
      activeProject: project,
    );
    return (
      backend: resolved.backend,
      relativeRoot: resolved.relativeRoot,
      isExternal: project?.isExternal ?? false,
    );
  }

  String _fullPath(IdeState s, String rel) {
    final clean = rel.replaceAll('\\', '/').trim();
    if (s.projectRoot.isEmpty) return clean;
    return clean.isEmpty ? s.projectRoot : '${s.projectRoot}/$clean';
  }

  Future<void> refreshTree({Set<String> extraDirs = const {}}) async {
    final current = state.valueOrNull;
    if (current == null || _disposed) return;
    final resolved = await _readActiveBackend();
    if (current.projectRoot.isEmpty && !resolved.isExternal) return;

    final updatedCache = Map<String, List<StorageEntry>>.from(current.dirCache);
    final dirsToRefresh = <String>{'', ...current.expandedDirs, ...extraDirs};
    for (final dir in dirsToRefresh) {
      try {
        final entries = await resolved.backend.listEntries(
          _fullPath(current, dir),
        );
        updatedCache[dir] = entries;
      } catch (_) {}
    }
    if (_disposed) return;
    final latest = state.valueOrNull ?? current;
    state = AsyncData(latest.copyWith(dirCache: updatedCache));
  }

  Future<void> onExternalFileChanged(String relPath) async {
    if (_disposed) return;
    final clean = relPath.replaceAll('\\', '/').trim();
    final parentDirs = <String>{};
    final segments = clean.split('/')..removeLast();
    var acc = '';
    for (final seg in segments) {
      if (seg.isEmpty) continue;
      acc = acc.isEmpty ? seg : '$acc/$seg';
      parentDirs.add(acc);
    }

    final current = state.valueOrNull;
    if (current != null && parentDirs.isNotEmpty) {
      final expanded = {...current.expandedDirs, ...parentDirs};
      state = AsyncData(current.copyWith(expandedDirs: expanded));
    }

    await refreshTree(extraDirs: parentDirs);
    if (_disposed) return;

    final latest = state.valueOrNull;
    if (latest == null) return;
    final openTab = latest.openTabs
        .where((t) => t.relativePath == clean)
        .firstOrNull;
    if (openTab != null && !openTab.isDirty) {
      try {
        final resolved = await _readActiveBackend();
        final fresh = await resolved.backend.readText(_fullPath(latest, clean));
        if (_disposed) return;
        _externalReloadSeq++;
        final cur = state.valueOrNull ?? latest;
        final tabs = cur.openTabs
            .map(
              (t) => t.relativePath == clean
                  ? t.copyWith(content: fresh, savedContent: fresh)
                  : t,
            )
            .toList();
        state = AsyncData(cur.copyWith(openTabs: tabs));
      } catch (_) {}
    }
  }

  Future<void> toggleDirectory(String relPath) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final expanded = Set<String>.from(current.expandedDirs);
    if (expanded.contains(relPath)) {
      expanded.remove(relPath);
      state = AsyncData(current.copyWith(expandedDirs: expanded));
      return;
    }

    expanded.add(relPath);
    final resolved = await _readActiveBackend();
    final entries = await resolved.backend.listEntries(
      _fullPath(current, relPath),
    );
    if (_disposed) return;
    state = AsyncData(
      current.copyWith(
        expandedDirs: expanded,
        dirCache: {...current.dirCache, relPath: entries},
      ),
    );
  }

  Future<void> openFile(String relPath, {int? sizeBytes}) async {
    final current = state.valueOrNull;
    if (current == null || _disposed) return;

    if (current.openTabs.any((t) => t.relativePath == relPath)) {
      state = AsyncData(current.copyWith(activeTabPath: relPath));
      return;
    }

    final resolved = await _readActiveBackend();
    final full = _fullPath(current, relPath);
    var text = '';
    var truncated = false;

    if (sizeBytes != null && sizeBytes > kLargeFileThresholdBytes) {
      truncated = true;
      final bytes = await resolved.backend.readBytes(full);
      text = String.fromCharCodes(bytes.take(kLargeFilePreviewBytes));
      if (!_disposed) {
        ref
            .read(errorAlertCenterProvider.notifier)
            .report(
              category: ErrorCategory.storage,
              severity: ErrorSeverity.warning,
              title: 'Large file (>10 MB)',
              message:
                  'Opened read-only preview of ${p.basename(relPath)} to protect phone memory.',
              code: 'LARGE_FILE_GUARD',
            );
      }
    } else {
      text = await resolved.backend.readText(full);
    }
    if (_disposed) return;

    final maxTabs = ref.read(deviceProfileProvider).maxEditorTabs;
    final tabs = List<EditorTab>.from(current.openTabs);
    if (tabs.length >= maxTabs) {
      final evictIdx = tabs.indexWhere((t) => !t.isDirty);
      if (evictIdx >= 0) {
        tabs.removeAt(evictIdx);
      } else {
        tabs.removeAt(0);
      }
    }

    tabs.add(
      EditorTab(
        relativePath: relPath,
        fileName: p.basename(relPath),
        content: text,
        savedContent: text,
        isLargeFileTruncated: truncated,
      ),
    );
    state = AsyncData(current.copyWith(openTabs: tabs, activeTabPath: relPath));
  }

  void closeTab(String relPath) {
    final current = state.valueOrNull;
    if (current == null) return;
    final tabs = current.openTabs
        .where((t) => t.relativePath != relPath)
        .toList();
    final nextActive = current.activeTabPath == relPath
        ? (tabs.isNotEmpty ? tabs.last.relativePath : null)
        : current.activeTabPath;
    state = AsyncData(
      current.copyWith(
        openTabs: tabs,
        activeTabPath: nextActive,
        clearActiveTab: nextActive == null,
      ),
    );
  }

  void updateTabContent(String relPath, String newText) {
    final current = state.valueOrNull;
    if (current == null || _disposed) return;
    final tabs = current.openTabs
        .map(
          (t) => t.relativePath == relPath && !t.isLargeFileTruncated
              ? t.copyWith(content: newText)
              : t,
        )
        .toList();
    state = AsyncData(current.copyWith(openTabs: tabs));

    // Persist unsaved draft immediately for crash/Safe Mode recovery.
    unawaited(_persistUnsavedDrafts(tabs));

    _autoSaveTimer?.cancel();
    // editor.autoSave: previously the timer always armed, so turning the
    // setting off in config.json changed nothing. The draft write above still
    // happens either way, so crash recovery is unaffected.
    if (!ref.read(editorPrefsProvider).autoSave) return;
    _autoSaveTimer = Timer(const Duration(milliseconds: 1500), () {
      if (_disposed) return;
      saveTab(relPath);
    });
  }

  Future<void> flushAllDirtyTabs() async {
    _autoSaveTimer?.cancel();
    final current = state.valueOrNull;
    if (current == null || _disposed) return;
    for (final tab in current.openTabs) {
      if (tab.isDirty && !tab.isLargeFileTruncated) {
        await saveTab(tab.relativePath);
      }
    }
  }

  Future<bool> saveTab(String relPath) async {
    final current = state.valueOrNull;
    if (current == null || _disposed) return false;
    final tab = current.openTabs
        .where((t) => t.relativePath == relPath)
        .firstOrNull;
    if (tab == null || tab.isLargeFileTruncated || !tab.isDirty) return true;

    try {
      final resolved = await _readActiveBackend();
      final full = _fullPath(current, relPath);
      await resolved.backend.writeText(full, tab.content);
      // Verify the write actually persisted to storage.
      final readBack = await resolved.backend.readText(full);
      if (readBack != tab.content) {
        throw StateError('Write verification mismatch for $relPath');
      }
      if (_disposed) return true;

      final latest = state.valueOrNull ?? current;
      final tabs = latest.openTabs
          .map(
            (t) => t.relativePath == relPath
                ? t.copyWith(savedContent: tab.content)
                : t,
          )
          .toList();
      final diffs = List<FileDiff>.from(latest.pendingDiffs)
        ..removeWhere((d) => d.relativePath == relPath);
      diffs.add(
        DiffEngine.compute(
          relativePath: relPath,
          originalContent: tab.savedContent,
          modifiedContent: tab.content,
        ),
      );
      state = AsyncData(latest.copyWith(openTabs: tabs, pendingDiffs: diffs));
      unawaited(_persistUnsavedDrafts(tabs));
      return true;
    } catch (e, st) {
      if (!_disposed) {
        ref
            .read(errorAlertCenterProvider.notifier)
            .report(
              category: ErrorCategory.storage,
              severity: ErrorSeverity.error,
              title: 'Save failed: ${tab.fileName}',
              message: e.toString(),
              technicalDetails: st.toString(),
              actions: [
                ErrorRecoveryAction(
                  label: 'Retry',
                  isPrimary: true,
                  onTap: () => saveTab(relPath),
                ),
              ],
            );
      }
      return false;
    }
  }

  Future<void> _persistUnsavedDrafts(List<EditorTab> tabs) async {
    try {
      final storage = await ref.read(storageControllerProvider.future);
      final appBackend = ref
          .read(storageRepositoryProvider)
          .activeBackendFor(storage);
      final dirty = tabs
          .where((t) => t.isDirty)
          .map((t) => {'path': t.relativePath, 'content': t.content})
          .toList();
      if (dirty.isEmpty) {
        await appBackend.deletePath(_draftsCachePath);
      } else {
        await appBackend.writeText(_draftsCachePath, jsonEncode(dirty));
      }
    } catch (_) {}
  }

  /// Restores any unsaved drafts saved before an unclean exit (Safe Mode Restore).
  Future<int> restoreUnsavedDrafts() async {
    try {
      final storage = await ref.read(storageControllerProvider.future);
      final appBackend = ref
          .read(storageRepositoryProvider)
          .activeBackendFor(storage);
      if (!await appBackend.exists(_draftsCachePath)) return 0;
      final raw = await appBackend.readText(_draftsCachePath);
      final decoded = jsonDecode(raw) as List<dynamic>;
      var restored = 0;
      for (final item in decoded) {
        if (item is! Map) continue;
        final path = item['path'] as String?;
        final content = item['content'] as String?;
        if (path == null || content == null) continue;
        final current = state.valueOrNull ?? const IdeState();
        final tabs = List<EditorTab>.from(current.openTabs)
          ..removeWhere((t) => t.relativePath == path);
        tabs.add(
          EditorTab(
            relativePath: path,
            fileName: p.basename(path),
            content: content,
            savedContent: '',
          ),
        );
        state = AsyncData(
          current.copyWith(openTabs: tabs, activeTabPath: path),
        );
        restored++;
      }
      return restored;
    } catch (_) {
      return 0;
    }
  }

  Future<void> createFile(String relPath) async {
    final current = state.valueOrNull;
    final clean = relPath.replaceAll('\\', '/').trim();
    if (current == null || clean.isEmpty || _disposed) return;
    try {
      final resolved = await _readActiveBackend();
      await resolved.backend.writeText(_fullPath(current, clean), '');
      final exists = await resolved.backend.exists(_fullPath(current, clean));
      if (!exists) {
        throw StateError('Created file did not appear on disk: $clean');
      }
      await onExternalFileChanged(clean);
      await openFile(clean);
    } catch (e, st) {
      if (!_disposed) {
        ref
            .read(errorAlertCenterProvider.notifier)
            .report(
              category: ErrorCategory.storage,
              severity: ErrorSeverity.error,
              title: 'Could not create file',
              message: e.toString(),
              technicalDetails: st.toString(),
              actions: [
                ErrorRecoveryAction(
                  label: 'Retry',
                  isPrimary: true,
                  onTap: () => createFile(clean),
                ),
              ],
            );
      }
    }
  }

  Future<void> createFolder(String relPath) async {
    final current = state.valueOrNull;
    final clean = relPath.replaceAll('\\', '/').trim();
    if (current == null || clean.isEmpty || _disposed) return;
    try {
      final resolved = await _readActiveBackend();
      await resolved.backend.ensureDirectory(_fullPath(current, clean));
      await refreshTree(extraDirs: {clean});
    } catch (e, st) {
      if (!_disposed) {
        ref
            .read(errorAlertCenterProvider.notifier)
            .report(
              category: ErrorCategory.storage,
              severity: ErrorSeverity.error,
              title: 'Could not create folder',
              message: e.toString(),
              technicalDetails: st.toString(),
              actions: [
                ErrorRecoveryAction(
                  label: 'Retry',
                  isPrimary: true,
                  onTap: () => createFolder(clean),
                ),
              ],
            );
      }
    }
  }

  Future<void> searchProject(String query) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final q = query.trim().toLowerCase();
    if (q.isEmpty || current.projectRoot.isEmpty) {
      state = AsyncData(
        current.copyWith(searchQuery: query, searchResults: const []),
      );
      return;
    }

    final storage = await ref.read(storageControllerProvider.future);
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);
    final matches = <SearchMatch>[];
    await _scanSearch(backend, current.projectRoot, '', q, matches);
    state = AsyncData(
      current.copyWith(searchQuery: query, searchResults: matches),
    );
  }

  Future<void> _scanSearch(
    dynamic backend,
    String projectRoot,
    String relDir,
    String q,
    List<SearchMatch> out,
  ) async {
    if (out.length >= 40) return;
    final dirPath = relDir.isEmpty ? projectRoot : '$projectRoot/$relDir';
    final entries = await backend.listEntries(dirPath) as List<StorageEntry>;
    for (final entry in entries) {
      if (out.length >= 40) return;
      if (entry.name == '.git' || entry.name == '.codingagent') continue;
      final rel = relDir.isEmpty ? entry.name : '$relDir/${entry.name}';
      if (entry.isDirectory) {
        await _scanSearch(backend, projectRoot, rel, q, out);
      } else if (entry.sizeBytes < 256 * 1024) {
        try {
          final text = await backend.readText('$projectRoot/$rel') as String;
          final lines = text.split('\n');
          for (var i = 0; i < lines.length; i++) {
            if (lines[i].toLowerCase().contains(q)) {
              out.add(
                SearchMatch(
                  relativePath: rel,
                  lineNumber: i + 1,
                  preview: lines[i].trim(),
                ),
              );
              if (out.length >= 40) return;
            }
          }
        } catch (_) {}
      }
    }
  }

  void toggleHunkRejection(
    String relativePath,
    String hunkId, {
    required bool reject,
  }) {
    final current = state.valueOrNull;
    if (current == null) return;
    final map = Map<String, Set<String>>.from(current.rejectedHunks);
    final set = Set<String>.from(map[relativePath] ?? const {});
    if (reject) {
      set.add(hunkId);
    } else {
      set.remove(hunkId);
    }
    map[relativePath] = set;
    state = AsyncData(current.copyWith(rejectedHunks: map));
  }

  Future<void> applyDiffResolution(String relativePath) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final diff = current.pendingDiffs
        .where((d) => d.relativePath == relativePath)
        .firstOrNull;
    if (diff == null) return;
    final rejected = current.rejectedHunks[relativePath] ?? const <String>{};
    final finalContent = DiffEngine.applyHunks(diff, rejectedHunkIds: rejected);

    final storage = await ref.read(storageControllerProvider.future);
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);
    await backend.writeText(_fullPath(current, relativePath), finalContent);

    final diffs = current.pendingDiffs
        .where((d) => d.relativePath != relativePath)
        .toList();
    final tabs = current.openTabs
        .map(
          (t) => t.relativePath == relativePath
              ? t.copyWith(content: finalContent, savedContent: finalContent)
              : t,
        )
        .toList();
    state = AsyncData(current.copyWith(pendingDiffs: diffs, openTabs: tabs));
  }

  void toggleChatDrawer() {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(
      current.copyWith(showChatDrawer: !current.showChatDrawer),
    );
  }
}

final ideControllerProvider = AsyncNotifierProvider<IdeController, IdeState>(
  IdeController.new,
);
