import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../projects/projects_controller.dart';
import '../storage/project_storage_resolver.dart';
import '../storage/storage_backend.dart';
import '../storage/storage_repository.dart';

/// Where a card sits on the board.
enum TodoStatus { todo, doing, done }

/// One card on the Plan TODO board.
///
/// Lives in the project tree rather than in widget state, because the
/// background iron-rule requires work-in-progress to survive process death.
class TodoItem {
  const TodoItem({
    required this.id,
    required this.title,
    required this.status,
    this.createdAt,
  });

  final String id;
  final String title;
  final TodoStatus status;
  final DateTime? createdAt;

  TodoItem copyWith({String? title, TodoStatus? status}) => TodoItem(
    id: id,
    title: title ?? this.title,
    status: status ?? this.status,
    createdAt: createdAt,
  );

  /// Next status in the todo → doing → done → todo cycle.
  TodoItem cycled() => copyWith(
    status: switch (status) {
      TodoStatus.todo => TodoStatus.doing,
      TodoStatus.doing => TodoStatus.done,
      TodoStatus.done => TodoStatus.todo,
    },
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'status': status.name,
    if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
  };

  /// Tolerant of hand-edited and older files: anything unparseable falls back
  /// rather than throwing away the rest of the board.
  static TodoItem? fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String?;
    final title = json['title'] as String?;
    if (id == null || id.isEmpty || title == null) return null;
    final rawStatus = json['status'] as String?;
    final status = TodoStatus.values.firstWhere(
      (s) => s.name == rawStatus,
      orElse: () => TodoStatus.todo,
    );
    final rawCreated = json['createdAt'] as String?;
    return TodoItem(
      id: id,
      title: title,
      status: status,
      createdAt: rawCreated == null ? null : DateTime.tryParse(rawCreated),
    );
  }
}

/// The persisted board: cards plus the id counter that names the next one.
class TodoBoard {
  const TodoBoard({this.items = const [], this.seq = 0});

  final List<TodoItem> items;

  /// Monotonic counter so ids stay unique across restarts.
  final int seq;

  bool get isEmpty => items.isEmpty;
  int get length => items.length;

  int countOf(TodoStatus status) =>
      items.where((i) => i.status == status).length;

  TodoBoard copyWith({List<TodoItem>? items, int? seq}) =>
      TodoBoard(items: items ?? this.items, seq: seq ?? this.seq);

  Map<String, dynamic> toJson() => {
    'version': 1,
    'seq': seq,
    'items': [for (final i in items) i.toJson()],
  };

  static TodoBoard fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <TodoItem>[];
    if (rawItems is List) {
      for (final entry in rawItems) {
        if (entry is! Map) continue;
        final item = TodoItem.fromJson(entry.cast<String, dynamic>());
        if (item != null) items.add(item);
      }
    }
    // Never hand back a seq that would collide with a restored id.
    var seq = json['seq'] as int? ?? 0;
    for (final item in items) {
      final n = int.tryParse(item.id.replaceFirst('todo_', ''));
      if (n != null && n > seq) seq = n;
    }
    return TodoBoard(items: items, seq: seq);
  }
}

/// Loads and saves the Plan TODO board under the active project.
class TodoBoardController extends AsyncNotifier<TodoBoard> {
  static const String boardPath = '.codingagent/artifacts/todo_board.json';

  bool _disposed = false;

  @override
  Future<TodoBoard> build() async {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    // Rebuilds when the active project changes, so each project keeps its
    // own board instead of sharing one global list.
    ref.watch(projectsControllerProvider);
    return _load();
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

  Future<TodoBoard> _load() async {
    try {
      final proj = await _resolve();
      final path = _scoped(proj.root, boardPath);
      if (!await proj.backend.exists(path)) return const TodoBoard();
      final raw = await proj.backend.readText(path);
      return TodoBoard.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      // A corrupt or unreadable board must not break the Tasks screen; an
      // empty board is recoverable, a thrown error on every open is not.
      return const TodoBoard();
    }
  }

  Future<void> _save(TodoBoard board) async {
    state = AsyncData(board);
    try {
      final proj = await _resolve();
      final path = _scoped(proj.root, boardPath);
      final dir = path.contains('/')
          ? path.substring(0, path.lastIndexOf('/'))
          : '';
      if (dir.isNotEmpty) await proj.backend.ensureDirectory(dir);
      await proj.backend.writeText(
        path,
        const JsonEncoder.withIndent('  ').convert(board.toJson()),
      );
    } catch (_) {}
  }

  TodoBoard? get _current => state.valueOrNull;

  Future<void> add(String title) async {
    final clean = title.trim();
    if (clean.isEmpty || _disposed) return;
    final board = _current ?? const TodoBoard();
    final seq = board.seq + 1;
    await _save(
      board.copyWith(
        seq: seq,
        items: [
          ...board.items,
          TodoItem(
            id: 'todo_$seq',
            title: clean,
            status: TodoStatus.todo,
            createdAt: DateTime.now(),
          ),
        ],
      ),
    );
  }

  Future<void> cycleStatus(String id) async {
    final board = _current;
    if (board == null || _disposed) return;
    await _save(
      board.copyWith(
        items: [
          for (final item in board.items)
            if (item.id == id) item.cycled() else item,
        ],
      ),
    );
  }

  Future<void> remove(String id) async {
    final board = _current;
    if (board == null || _disposed) return;
    await _save(
      board.copyWith(
        items: [
          for (final item in board.items)
            if (item.id != id) item,
        ],
      ),
    );
  }

  Future<void> clearCompleted() async {
    final board = _current;
    if (board == null || _disposed) return;
    await _save(
      board.copyWith(
        items: [
          for (final item in board.items)
            if (item.status != TodoStatus.done) item,
        ],
      ),
    );
  }

  /// Re-reads the board from disk, for pull-to-refresh and after an external
  /// edit to the JSON file.
  Future<void> reload() async {
    state = const AsyncLoading();
    state = AsyncData(await _load());
  }
}

final todoBoardControllerProvider =
    AsyncNotifierProvider<TodoBoardController, TodoBoard>(
      TodoBoardController.new,
    );
