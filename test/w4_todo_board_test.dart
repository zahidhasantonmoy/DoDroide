import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:dodroide/features/tasks/todo_board_controller.dart';

void main() {
  group('W4 · TodoBoard survives a restart', () {
    test('a board round-trips through JSON with status and order intact', () {
      const board = TodoBoard(
        seq: 3,
        items: [
          TodoItem(id: 'todo_1', title: 'first', status: TodoStatus.done),
          TodoItem(id: 'todo_2', title: 'second', status: TodoStatus.doing),
          TodoItem(id: 'todo_3', title: 'third', status: TodoStatus.todo),
        ],
      );

      // Exactly what the controller writes and reads back.
      final restored = TodoBoard.fromJson(
        jsonDecode(jsonEncode(board.toJson())) as Map<String, dynamic>,
      );

      expect(restored.length, 3);
      expect(restored.seq, 3);
      expect([for (final i in restored.items) i.title], [
        'first',
        'second',
        'third',
      ]);
      expect([for (final i in restored.items) i.status], [
        TodoStatus.done,
        TodoStatus.doing,
        TodoStatus.todo,
      ]);
    });

    test('createdAt survives the round-trip', () {
      final now = DateTime.parse('2026-12-24T15:51:00.000');
      final restored = TodoBoard.fromJson(
        jsonDecode(
              jsonEncode(
                TodoBoard(
                  seq: 1,
                  items: [
                    TodoItem(
                      id: 'todo_1',
                      title: 'x',
                      status: TodoStatus.todo,
                      createdAt: now,
                    ),
                  ],
                ).toJson(),
              ),
            )
            as Map<String, dynamic>,
      );
      expect(restored.items.single.createdAt, now);
    });

    test('an empty board round-trips', () {
      final restored = TodoBoard.fromJson(
        jsonDecode(jsonEncode(const TodoBoard().toJson()))
            as Map<String, dynamic>,
      );
      expect(restored.isEmpty, isTrue);
      expect(restored.seq, 0);
    });

    test('seq is repaired so restored ids cannot collide', () {
      // A file whose seq counter lags its ids (hand-edited, or written by an
      // older build) must not hand out an id that already exists.
      final restored = TodoBoard.fromJson({
        'seq': 0,
        'items': [
          {'id': 'todo_7', 'title': 'seven', 'status': 'todo'},
        ],
      });
      expect(restored.seq, 7);
    });

    test('unparseable entries are dropped, the rest of the board survives', () {
      final restored = TodoBoard.fromJson({
        'seq': 2,
        'items': [
          {'id': 'todo_1', 'title': 'keep me', 'status': 'doing'},
          {'title': 'no id'},
          'not a map',
          {'id': 'todo_2', 'title': 'keep me too', 'status': 'nonsense'},
        ],
      });
      expect([for (final i in restored.items) i.title], [
        'keep me',
        'keep me too',
      ]);
      // An unknown status falls back rather than throwing.
      expect(restored.items.last.status, TodoStatus.todo);
    });

    test('a malformed file yields an empty board, not an exception', () {
      expect(TodoBoard.fromJson(const {}).isEmpty, isTrue);
      expect(TodoBoard.fromJson(const {'items': 'nope'}).isEmpty, isTrue);
    });
  });

  group('W4 · TodoBoard behaviour', () {
    test('cycled walks todo → doing → done → todo', () {
      var item = const TodoItem(
        id: 'todo_1',
        title: 'x',
        status: TodoStatus.todo,
      );
      item = item.cycled();
      expect(item.status, TodoStatus.doing);
      item = item.cycled();
      expect(item.status, TodoStatus.done);
      item = item.cycled();
      expect(item.status, TodoStatus.todo);
    });

    test('cycled keeps identity and title', () {
      final item = const TodoItem(
        id: 'todo_9',
        title: 'keep',
        status: TodoStatus.todo,
      ).cycled();
      expect(item.id, 'todo_9');
      expect(item.title, 'keep');
    });

    test('countOf reports per-column totals', () {
      const board = TodoBoard(
        items: [
          TodoItem(id: 'a', title: 'a', status: TodoStatus.done),
          TodoItem(id: 'b', title: 'b', status: TodoStatus.done),
          TodoItem(id: 'c', title: 'c', status: TodoStatus.todo),
        ],
      );
      expect(board.countOf(TodoStatus.done), 2);
      expect(board.countOf(TodoStatus.todo), 1);
      expect(board.countOf(TodoStatus.doing), 0);
    });

    test('the board file lives under the project, not app-private state', () {
      // The roadmap requires work-in-progress inside `.codingagent/`.
      expect(TodoBoardController.boardPath, startsWith('.codingagent/'));
      expect(TodoBoardController.boardPath, endsWith('.json'));
    });
  });
}
