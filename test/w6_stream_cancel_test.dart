import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:dodroide/engine/llm_router.dart';

/// Emits SSE chunks slowly, so a test can cancel partway through.
class _SlowSseClient extends http.BaseClient {
  _SlowSseClient({required this.chunks, this.perChunk = Duration.zero});

  final List<String> chunks;
  final Duration perChunk;
  int sent = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final controller = StreamController<List<int>>();
    unawaited(() async {
      for (final chunk in chunks) {
        await Future<void>.delayed(perChunk);
        if (controller.isClosed) break;
        sent++;
        controller.add(utf8.encode('data: $chunk\n\n'));
      }
      await controller.close();
    }());
    return http.StreamedResponse(
      controller.stream,
      200,
      headers: {'content-type': 'text/event-stream'},
    );
  }
}

String _delta(String text) =>
    jsonEncode({
      'choices': [
        {
          'delta': {'content': text},
        },
      ],
    });

void main() {
  const provider = ProviderEndpoint(
    name: 'test',
    baseUrl: 'https://example.invalid/v1',
    model: 'test-model',
  );

  group('W6 · Stop actually stops a streaming response', () {
    test('cancelling mid-stream stops delivering deltas', () async {
      final client = _SlowSseClient(
        chunks: [for (var i = 0; i < 40; i++) _delta('tok$i ')],
        perChunk: const Duration(milliseconds: 2),
      );
      final router = LlmRouter(client: client);

      var cancelled = false;
      final seen = <String>[];

      await expectLater(
        router.chatCompletion(
          providers: [provider],
          messages: const [
            {'role': 'user', 'content': 'hi'},
          ],
          isCancelled: () => cancelled,
          onDelta: (d) {
            seen.add(d);
            // Pull the Stop lever after a few tokens.
            if (seen.length == 3) cancelled = true;
          },
        ),
        throwsA(isA<StateError>()),
      );

      // Before the fix the stream ran to completion and every token arrived,
      // billed and appended, after the user had pressed Stop.
      expect(
        seen.length,
        lessThan(40),
        reason: 'deltas kept arriving after cancellation',
      );
      expect(seen.length, lessThanOrEqualTo(5));
    });

    test('an uncancelled stream still delivers everything', () async {
      final client = _SlowSseClient(
        chunks: [for (var i = 0; i < 10; i++) _delta('t$i')],
      );
      final router = LlmRouter(client: client);
      final seen = <String>[];

      final res = await router.chatCompletion(
        providers: [provider],
        messages: const [
          {'role': 'user', 'content': 'hi'},
        ],
        isCancelled: () => false,
        onDelta: seen.add,
      );

      expect(seen.length, 10);
      expect(res.content, 't0t1t2t3t4t5t6t7t8t9');
    });

    test('a run cancelled before it starts does no provider work', () async {
      final client = _SlowSseClient(chunks: [_delta('should not appear')]);
      final router = LlmRouter(client: client);

      await expectLater(
        router.chatCompletion(
          providers: [provider],
          messages: const [
            {'role': 'user', 'content': 'hi'},
          ],
          isCancelled: () => true,
          onDelta: (_) => fail('no delta should be delivered'),
        ),
        throwsA(isA<Object>()),
      );
    });
  });
}
