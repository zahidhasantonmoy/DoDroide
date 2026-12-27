import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:dodroide/core/security/secret_guard.dart';
import 'package:dodroide/engine/session_journal.dart';

void main() {
  group('W7 · a journaled prompt carries no secrets', () {
    // The journal is written into the project tree, which on the default
    // shared-storage root is readable by any app on the device. Resume needs
    // the prompt; it does not need the key inside it.
    final guard = SecretGuard();

    test('an API key pasted into a prompt is redacted', () {
      const prompt = 'put sk-ant-api03-AAAABBBBCCCCDDDDEEEEFFFF into .env';
      final out = guard.redact(prompt);
      expect(out, isNot(contains('sk-ant-api03')));
      expect(out, contains(SecretGuard.mask));
    });

    test('the surrounding instruction survives redaction', () {
      const prompt = 'add AKIAIOSFODNN7EXAMPLE to the deploy script';
      final out = guard.redact(prompt);
      expect(out, contains('deploy script'));
      expect(out, isNot(contains('AKIAIOSFODNN7EXAMPLE')));
    });

    test('an ordinary prompt is passed through unchanged', () {
      const prompt = 'rename the build step and update the README';
      expect(guard.redact(prompt), prompt);
    });

    test('a redacted prompt still round-trips through the journal', () {
      final event = JournalEvent(
        sessionId: 's1',
        projectName: 'demo',
        type: JournalEventType.runStarted,
        stepIndex: 0,
        summary: 'started',
        timestamp: DateTime(2026, 2, 2),
        payload: {'prompt': guard.redact('token ghp_${'a' * 36} here')},
      );
      final back = JournalEvent.fromJson(
        jsonDecode(jsonEncode(event.toJson())) as Map<String, dynamic>,
      );
      final prompt = back.payload['prompt'] as String;
      expect(prompt, isNot(contains('ghp_')));
      expect(prompt, contains('here'));
    });

    test('a run is still resumable after redaction', () {
      final run = IncompleteRunSummary(
        sessionId: 's1',
        projectName: 'demo',
        lastStepIndex: 2,
        lastSummary: 'step 2',
        lastUpdatedAt: DateTime(2026, 2, 2),
        journalPath: 'demo/.codingagent/sessions/s1.jsonl',
        prompt: guard.redact('deploy with key AKIAIOSFODNN7EXAMPLE'),
      );
      expect(run.canResume, isTrue);
      expect(run.prompt, contains(SecretGuard.mask));
    });
  });
}
