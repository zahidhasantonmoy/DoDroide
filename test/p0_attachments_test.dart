import 'dart:convert';
import 'dart:typed_data';
import 'package:dodroide/engine/llm_router.dart';
import 'package:dodroide/features/chat/chat_controller.dart';
import 'package:dodroide/features/chat/chat_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('P0-5 File & Image Attachments', () {
    test('200 KB JSON file is truncated with summary note', () {
      final bigJson = jsonEncode({
        'items': List.generate(7000, (i) => {'id': i, 'name': 'item_$i'}),
      });
      final bytes = Uint8List.fromList(utf8.encode(bigJson));
      expect(bytes.length, greaterThan(150 * 1024));

      final prepared = ChatAttachment.prepareTextContent('data.json', bytes);
      expect(prepared.truncated, isTrue);
      expect(prepared.text, contains('FILE TRUNCATED: data.json'));
      expect(prepared.text, contains('exceeding the 100 KB context cap'));
    });

    test('image attachment emits multimodal image_url payload', () {
      final imgBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]);
      final msg = ChatMessage(
        id: 'm1',
        role: ChatMessageRole.user,
        text: 'What does this error say?',
        timestamp: DateTime.now(),
        attachments: [
          ChatAttachment(
            id: 'a1',
            name: 'error.png',
            mimeType: 'image/png',
            isImage: true,
            sizeBytes: imgBytes.length,
            bytes: imgBytes,
          ),
        ],
      );

      final llm = msg.toLlmJson();
      expect(llm['role'], 'user');
      final content = llm['content'] as List<dynamic>;
      expect(content.length, 2);
      expect((content[0] as Map)['type'], 'text');
      expect((content[1] as Map)['type'], 'image_url');
      final url = ((content[1] as Map)['image_url'] as Map)['url'] as String;
      expect(url, startsWith('data:image/png;base64,'));
    });

    test('removing a pending attachment excludes it before send', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final ctrl = container.read(chatControllerProvider.notifier);
      await ctrl.addRawAttachment(
        name: 'note.txt',
        mimeType: 'text/plain',
        bytes: Uint8List.fromList(utf8.encode('hello world')),
      );
      final pending = container.read(chatControllerProvider).pendingAttachments;
      expect(pending.length, 1);

      ctrl.removePendingAttachment(pending.first.id);
      expect(
        container.read(chatControllerProvider).pendingAttachments,
        isEmpty,
      );
    });

    test(
      'LlmRouter prioritizes vision-capable provider for image messages',
      () async {
        final requestedHosts = <String>[];
        final client = MockClient((req) async {
          requestedHosts.add(req.url.host);
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'Error says Null check operator.'},
                },
              ],
            }),
            200,
          );
        });

        final router = LlmRouter(client: client);
        final resp = await router.chatCompletion(
          providers: const [
            ProviderEndpoint(
              name: 'text-only',
              baseUrl: 'https://text.example.com/v1',
              model: 'text-1',
              tier: 1,
              supportsVision: false,
            ),
            ProviderEndpoint(
              name: 'vision-ok',
              baseUrl: 'https://vision.example.com/v1',
              model: 'gemini-2.5-flash',
              tier: 2,
              supportsVision: true,
            ),
          ],
          messages: const [
            {
              'role': 'user',
              'content': [
                {'type': 'text', 'text': 'Read error'},
                {
                  'type': 'image_url',
                  'image_url': {'url': 'data:image/png;base64,AAAA'},
                },
              ],
            },
          ],
        );

        expect(requestedHosts.first, 'vision.example.com');
        expect(resp.providerName, 'vision-ok');
      },
    );
  });
}
