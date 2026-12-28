import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:dodroide/engine/testing/mock_llm_server.dart';

void main() {
  test('all 10 Maestro regression flows exist', () {
    const expected = [
      '01_onboarding_project_chat.yaml',
      '02_goal_happy_path.yaml',
      '03_tier2_typed_confirm.yaml',
      '04_rollback.yaml',
      '05_editor_inline_edit.yaml',
      '06_autocomplete_ghost.yaml',
      '07_mention_slash.yaml',
      '08_terminal_loop.yaml',
      '09_github_local.yaml',
      '10_export_report.yaml',
    ];
    for (final name in expected) {
      expect(
        File('maestro/regression/$name').existsSync(),
        isTrue,
        reason: 'Missing flow maestro/regression/$name',
      );
    }
    expect(File('maestro/run_regression.ps1').existsSync(), isTrue);
  });

  test('MockLlmServer serves deterministic OpenAI-compatible responses offline', () async {
    final mock = MockLlmServer();
    await mock.start();
    try {
      final models = await http.get(Uri.parse('${mock.baseUrl}/models'));
      expect(models.statusCode, 200);
      expect(models.body, contains('mock-fast'));

      final chat = await http.post(
        Uri.parse('${mock.baseUrl}/chat/completions'),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({'model': 'mock-fast', 'messages': []}),
      );
      expect(chat.statusCode, 200);
      expect(chat.body, contains('Mock deterministic response OK.'));
    } finally {
      await mock.stop();
    }
  });
}
