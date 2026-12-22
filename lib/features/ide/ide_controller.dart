import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../../core/errors/app_error.dart';
import '../../core/errors/error_alert_center.dart';
import '../../core/performance/low_ram_profile.dart';
import '../projects/projects_controller.dart';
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
  Timer? _autoSaveTimer;

  @override
  Future<IdeState> build() async {
    ref.onDispose(() => _autoSaveTimer?.cancel());
    final storage = await ref.watch(storageControllerProvider.future);
    final project = ref.watch(
      projectsControllerProvider.select((s) => s.valueOrNull?.activeProject),
    );
    final root = project != null && !project.isExternal ? project.path : '';
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);

    List<StorageEntry> rootEntries = const [];
    if (root.isNotEmpty) {
      try {
        rootEntries = await backend.listEntries(root);
      } catch (_) {}
    }

    return IdeState(projectRoot: root, dirCache: {'': rootEntries});
  }

  String _fullPath(IdeState s, String rel) {
    if (s.projectRoot.isEmpty) return rel;
    return rel.isEmpty ? s.projectRoot : '${s.projectRoot}/$rel';
  }

  Future<void> refreshTree() async {
    final current = state.valueOrNull;
    if (current == null || current.projectRoot.isEmpty) return;
    final storage = await ref.read(storageControllerProvider.future);
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);
    final rootEntries = await backend.listEntries(current.projectRoot);
    state = AsyncData(
      current.copyWith(dirCache: {...current.dirCache, '': rootEntries}),
    );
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
    final storage = await ref.read(storageControllerProvider.future);
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);
    final entries = await backend.listEntries(_fullPath(current, relPath));
    state = AsyncData(
      current.copyWith(
        expandedDirs: expanded,
        dirCache: {...current.dirCache, relPath: entries},
      ),
    );
  }

  Future<void> openFile(String relPath, {int? sizeBytes}) async {
    final current = state.valueOrNull;
    if (current == null) return;

    if (current.openTabs.any((t) => t.relativePath == relPath)) {
      state = AsyncData(current.copyWith(activeTabPath: relPath));
      return;
    }

    final storage = await ref.read(storageControllerProvider.future);
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);
    final full = _fullPath(current, relPath);
    var text = '';
    var truncated = false;

    if (sizeBytes != null && sizeBytes > kLargeFileThresholdBytes) {
      truncated = true;
      final bytes = await backend.readBytes(full);
      text = String.fromCharCodes(bytes.take(kLargeFilePreviewBytes));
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
    } else {
      text = await backend.readText(full);
    }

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
    if (current == null) return;
    final tabs = current.openTabs
        .map(
          (t) => t.relativePath == relPath && !t.isLargeFileTruncated
              ? t.copyWith(content: newText)
              : t,
        )
        .toList();
    state = AsyncData(current.copyWith(openTabs: tabs));

    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(milliseconds: 800), () {
      saveTab(relPath);
    });
  }

  Future<void> saveTab(String relPath) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final tab = current.openTabs
        .where((t) => t.relativePath == relPath)
        .firstOrNull;
    if (tab == null || tab.isLargeFileTruncated || !tab.isDirty) return;

    final storage = await ref.read(storageControllerProvider.future);
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);
    await backend.writeText(_fullPath(current, relPath), tab.content);

    final tabs = current.openTabs
        .map(
          (t) => t.relativePath == relPath
              ? t.copyWith(savedContent: tab.content)
              : t,
        )
        .toList();
    final diffs = List<FileDiff>.from(current.pendingDiffs)
      ..removeWhere((d) => d.relativePath == relPath);
    diffs.add(
      DiffEngine.compute(
        relativePath: relPath,
        originalContent: tab.savedContent,
        modifiedContent: tab.content,
      ),
    );
    state = AsyncData(current.copyWith(openTabs: tabs, pendingDiffs: diffs));
  }

  Future<void> createFile(String relPath) async {
    final current = state.valueOrNull;
    if (current == null || relPath.trim().isEmpty) return;
    final storage = await ref.read(storageControllerProvider.future);
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);
    await backend.writeText(_fullPath(current, relPath.trim()), '');
    await refreshTree();
    await openFile(relPath.trim());
  }

  Future<void> createFolder(String relPath) async {
    final current = state.valueOrNull;
    if (current == null || relPath.trim().isEmpty) return;
    final storage = await ref.read(storageControllerProvider.future);
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);
    await backend.ensureDirectory(_fullPath(current, relPath.trim()));
    await refreshTree();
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
