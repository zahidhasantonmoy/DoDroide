import 'package:flutter_test/flutter_test.dart';

import 'package:dodroide/engine/context_compactor.dart';
import 'package:dodroide/engine/session_journal.dart';
import 'package:dodroide/features/chat/chat_models.dart';
import 'package:dodroide/features/config/config_models.dart';
import 'package:dodroide/features/config/config_repository.dart';

void main() {
  group('W6 · context budget follows the model window', () {
    test('a null window keeps the conservative default', () {
      final c = ContextCompactor.forContextWindow(null);
      expect(c.tokenBudget, ContextCompactor.defaultTokenBudget);
    });

    test('a large window is no longer capped at 16k', () {
      final c = ContextCompactor.forContextWindow(128000);
      expect(c.tokenBudget, greaterThan(ContextCompactor.defaultTokenBudget));
      // 25% held back for the reply.
      expect(c.tokenBudget, 96000);
    });

    test('a tiny window is floored, never zero', () {
      final c = ContextCompactor.forContextWindow(1000);
      expect(c.tokenBudget, ContextCompactor.minTokenBudget);
    });

    test('the shipped default declares a real window', () {
      final router = ConfigDefaults.routerConfig();
      expect(router['contextWindowTokens'], isA<int>());
      expect(router['contextWindowTokens'], greaterThanOrEqualTo(16000));
    });

    test('compaction now triggers far later than it used to', () {
      const old = ContextCompactor();
      final now = ContextCompactor.forContextWindow(128000);
      final msgs = [
        {'role': 'user', 'content': 'x' * 60000},
      ];
      expect(old.needsAutoCompact(msgs), isTrue);
      expect(now.needsAutoCompact(msgs), isFalse);
    });
  });

  group('W6 · queued prompts', () {
    test('a fresh state has an empty queue', () {
      expect(const ChatState().queuedPrompts, isEmpty);
    });

    test('copyWith carries the queue', () {
      const q = QueuedPrompt(id: 'q_1', text: 'run the tests');
      final s = const ChatState().copyWith(queuedPrompts: const [q]);
      expect(s.queuedPrompts.single.text, 'run the tests');
    });

    test('preview collapses whitespace', () {
      const q = QueuedPrompt(id: 'q_1', text: '  fix   the\n\n build  ');
      expect(q.preview, 'fix the build');
    });

    test('preview truncates long prompts', () {
      final q = QueuedPrompt(id: 'q_1', text: 'y' * 300);
      expect(q.preview.length, lessThanOrEqualTo(80));
      expect(q.preview, endsWith('…'));
    });

    test('a short prompt is not truncated', () {
      const q = QueuedPrompt(id: 'q_1', text: 'short');
      expect(q.preview, 'short');
      expect(q.preview, isNot(contains('…')));
    });
  });

  group('W6 · resume carries enough to re-run', () {
    IncompleteRunSummary make({String? prompt}) => IncompleteRunSummary(
      sessionId: 's1',
      projectName: 'demo',
      lastStepIndex: 3,
      lastSummary: 'step 3',
      lastUpdatedAt: DateTime(2026, 1, 1),
      journalPath: 'demo/.codingagent/sessions/s1.jsonl',
      prompt: prompt,
    );

    test('a run without a prompt cannot be resumed', () {
      expect(make().canResume, isFalse);
    });

    test('a blank prompt cannot be resumed', () {
      expect(make(prompt: '   ').canResume, isFalse);
    });

    test('a real prompt can be resumed', () {
      expect(make(prompt: 'add logging').canResume, isTrue);
    });
  });

  group('W6 · editor preferences are honoured', () {
    test('defaults match the shipped config', () {
      final editor = (ConfigDefaults.appConfig()['editor'] as Map)
          .cast<String, dynamic>();
      final prefs = EditorPrefs.fromConfig(editor);
      expect(prefs.fontSize, (editor['fontSize'] as num).toDouble());
      expect(prefs.tabSize, editor['tabSize']);
      expect(prefs.wordWrap, editor['wordWrap']);
      expect(prefs.autoSave, editor['autoSave']);
    });

    test('an absurd font size is clamped rather than obeyed', () {
      expect(EditorPrefs.fromConfig({'fontSize': 900}).fontSize, 32);
      expect(EditorPrefs.fromConfig({'fontSize': 1}).fontSize, 8);
    });

    test('tab size is clamped and drives the indent string', () {
      expect(EditorPrefs.fromConfig({'tabSize': 4}).indent, '    ');
      expect(EditorPrefs.fromConfig({'tabSize': 99}).tabSize, 8);
    });

    test('autoSave off is honoured, not ignored', () {
      expect(EditorPrefs.fromConfig({'autoSave': false}).autoSave, isFalse);
    });

    test('a missing section falls back to working defaults', () {
      const prefs = EditorPrefs();
      expect(prefs.wordWrap, isTrue);
      expect(prefs.autoSave, isTrue);
    });
  });
}
