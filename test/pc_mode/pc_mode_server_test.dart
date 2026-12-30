import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:dodroide/engine/pc_mode/browser_bridge.dart';
import 'package:dodroide/engine/pc_mode/code_bridge.dart';
import 'package:dodroide/engine/pc_mode/command_dispatcher.dart';
import 'package:dodroide/engine/pc_mode/live_mirror_bus.dart';
import 'package:dodroide/engine/pc_mode/pairing_manager.dart';
import 'package:dodroide/engine/pc_mode/pc_mode_models.dart';
import 'package:dodroide/engine/pc_mode/pc_mode_server.dart';
import 'package:dodroide/engine/pc_mode/terminal_bridge.dart';
import 'package:dodroide/engine/router/model_router_v2.dart';
import 'package:dodroide/engine/router/provider_health_monitor.dart';
import 'package:dodroide/engine/router/router_v2_models.dart';

void main() {
  group('PairingManager security', () {
    test('locks for 5 minutes after 5 failed attempts', () {
      var now = DateTime(2026, 12, 27, 17, 0);
      final pm = PairingManager(clock: () => now);
      for (var i = 0; i < 4; i++) {
        final r = pm.attemptPair(submittedCode: '000000', userAgent: 'Chrome Windows');
        expect(r.ok, isFalse);
        expect(r.lockedUntil, isNull);
      }
      final fifth = pm.attemptPair(submittedCode: '000000', userAgent: 'Chrome Windows');
      expect(fifth.ok, isFalse);
      expect(fifth.lockedUntil, isNotNull);
      expect(pm.isLocked, isTrue);

      // Even correct code fails during lockout.
      final during = pm.attemptPair(submittedCode: pm.pairingCode, userAgent: 'Chrome Windows');
      expect(during.ok, isFalse);

      // Unlocks after 5 minutes.
      now = now.add(const Duration(minutes: 5, seconds: 1));
      final after = pm.attemptPair(submittedCode: pm.pairingCode, userAgent: 'Chrome Windows');
      expect(after.ok, isTrue);
      expect(after.session, isNotNull);
    });

    test('rate-limits above 10 attempts/min', () {
      final now = DateTime(2026, 12, 27, 17, 0);
      final pm = PairingManager(
        maxFailuresBeforeLock: 99,
        maxAttemptsPerMinute: 10,
        clock: () => now,
      );
      for (var i = 0; i < 10; i++) {
        pm.attemptPair(submittedCode: '111111', userAgent: 'UA');
      }
      final eleventh = pm.attemptPair(submittedCode: '111111', userAgent: 'UA');
      expect(eleventh.rateLimited, isTrue);
    });
  });

  group('PcModeServer end-to-end integration', () {
    late Directory tempProject;
    late LiveMirrorBus bus;
    late PairingManager pm;
    late CommandDispatcher dispatcher;
    late TerminalBridge terminalBridge;
    late CodeBridge codeBridge;
    late BrowserBridge browserBridge;
    late PcModeServer server;
    late String baseUrl;
    final List<String> logCalls = [];

    setUp(() async {
      tempProject = await Directory.systemTemp.createTemp('dodroide_pcmode_');
      await File(p.join(tempProject.path, 'hello.dart'))
          .writeAsString('void main() {}\n');
      await File(p.join(tempProject.path, '.env'))
          .writeAsString('OPENAI_API_KEY=sk-supersecret1234567890\n');

      bus = LiveMirrorBus();
      pm = PairingManager();
      dispatcher = CommandDispatcher(pairingManager: pm);
      dispatcher.register(RemoteActions.chatSend, (req) async {
        logCalls.add('chat:${req.params['message']}');
        bus.emit(
          channel: MirrorChannels.chat,
          type: 'message',
          payload: {'role': 'user', 'text': req.params['message']},
        );
        return RemoteCommandAck(ok: true, commandId: req.id);
      });
      dispatcher.register(RemoteActions.goalStart, (req) async {
        logCalls.add('goal:${req.params['goal']}');
        bus.emit(
          channel: MirrorChannels.goal,
          type: 'update',
          payload: {'goal': {'id': 'goal_1', 'goal': req.params['goal'], 'status': 'running'}},
        );
        return RemoteCommandAck(ok: true, commandId: req.id);
      });
      dispatcher.register(RemoteActions.fileSave, (req) async {
        final res = await codeBridge.saveFile(
          req.params['path'] as String,
          req.params['content'] as String,
        );
        return RemoteCommandAck(ok: true, commandId: req.id, data: res);
      });

      terminalBridge = TerminalBridge(bus: bus);
      codeBridge = CodeBridge(resolveProjectRoot: () => tempProject.path);
      browserBridge = BrowserBridge(bus: bus);

      final routerV2 = ModelRouterV2(
        config: RouterV2Config.defaults(),
        healthMonitor: ProviderHealthMonitor(),
      );

      server = PcModeServer(
        pairingManager: pm,
        bus: bus,
        commandDispatcher: dispatcher,
        terminalBridge: terminalBridge,
        codeBridge: codeBridge,
        browserBridge: browserBridge,
        preferredPort: 0,
        maskedModelsProvider: routerV2.toMaskedSummary,
      );
      baseUrl = await server.start(bindIp: '127.0.0.1', wifiSsid: 'TestWiFi');
    });

    tearDown(() async {
      await server.dispose();
      await bus.dispose();
      if (await tempProject.exists()) {
        await tempProject.delete(recursive: true);
      }
    });

    test('refuses binding to 0.0.0.0', () async {
      final s2 = PcModeServer(
        pairingManager: pm,
        bus: bus,
        commandDispatcher: dispatcher,
        terminalBridge: terminalBridge,
        codeBridge: codeBridge,
        browserBridge: browserBridge,
      );
      expect(
        () => s2.start(bindIp: '0.0.0.0'),
        throwsArgumentError,
      );
      await s2.dispose();
    });

    test('unauthenticated request receives pairing page / 401 only', () async {
      final root = await http.get(Uri.parse('$baseUrl/'));
      expect(root.statusCode, 200);
      expect(root.body, contains('Pairing Code'));

      final api = await http.get(Uri.parse('$baseUrl/api/models'));
      expect(api.statusCode, 401);
    });

    test('pairs, enforces view-only, redacts secrets, and computes missed events', () async {
      final pairRes = await http.post(
        Uri.parse('$baseUrl/api/pair'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'code': pm.pairingCode, 'deviceLabel': 'PC Chrome'}),
      );
      expect(pairRes.statusCode, 200);
      final pairJson = jsonDecode(pairRes.body) as Map<String, dynamic>;
      final token = pairJson['token'] as String;
      final sessionId = (pairJson['session'] as Map)['id'] as String;

      // Masked models contain zero secret keys.
      final modelsRes = await http.get(
        Uri.parse('$baseUrl/api/models'),
        headers: {'Authorization': 'Bearer $token'},
      );
      expect(modelsRes.statusCode, 200);
      expect(modelsRes.body.contains('sk-'), isFalse);
      expect(modelsRes.body.contains('api.openai.com'), isFalse);

      // Command succeeds normally.
      final cmdOk = await http.post(
        Uri.parse('$baseUrl/api/command'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'action': RemoteActions.chatSend,
          'params': {'message': 'hi from PC'},
        }),
      );
      expect(cmdOk.statusCode, 200);
      expect(logCalls, contains('chat:hi from PC'));

      // View-only blocks mutating commands server-side.
      pm.setSessionViewOnly(sessionId, true);
      final cmdBlocked = await http.post(
        Uri.parse('$baseUrl/api/command'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'action': RemoteActions.chatSend,
          'params': {'message': 'should fail'},
        }),
      );
      expect(cmdBlocked.statusCode, 403);

      // Phone-only biometric returns needsPhoneConfirmation.
      pm.setSessionViewOnly(sessionId, false);
      final bio = await http.post(
        Uri.parse('$baseUrl/api/command'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'action': RemoteActions.phoneOnlyBiometric,
          'params': {},
        }),
      );
      expect(bio.statusCode, 202);
      expect(jsonDecode(bio.body)['needsPhoneConfirmation'], isTrue);

      // SecretGuard redacts secret tokens emitted onto Live Mirror.
      bus.emit(
        channel: MirrorChannels.chat,
        type: 'message',
        payload: {'role': 'assistant', 'apiKey': 'sk-1234567890abcdef', 'text': 'ok'},
      );

      // Connect WebSocket with old cursor and verify backfill + missed events.
      final wsUrl = baseUrl.replaceFirst('http://', 'ws://');
      final ws = await WebSocket.connect('$wsUrl/ws?token=$token&last_seen_seq=1');
      final helloRaw = await ws.first as String;
      final hello = jsonDecode(helloRaw) as Map<String, dynamic>;
      expect(hello['type'], 'hello');
      expect((hello['missedCount'] as int) > 0, isTrue);
      expect(helloRaw.contains('sk-1234567890abcdef'), isFalse);

      // Revoking session kills access immediately.
      pm.revokeSession(sessionId);
      final afterRevoke = await http.get(
        Uri.parse('$baseUrl/api/state'),
        headers: {'Authorization': 'Bearer $token'},
      );
      expect(afterRevoke.statusCode, 401);
      await ws.close();
    });

    test('TerminalBridge chunks at 32KB and retains last 200 lines', () async {
      final big = 'a' * (70 * 1024);
      final events = <MirrorEvent>[];
      final sub = bus.stream.listen((e) {
        if (e.channel == 'terminal:term_9') events.add(e);
      });
      terminalBridge.emitOutput('term_9', big);
      await Future<void>.delayed(Duration.zero);
      expect(events.length, 3);
      expect(events[0].payload['chunkSeq'], 1);
      expect(events[1].payload['chunkSeq'], 2);
      expect(events[2].payload['chunkSeq'], 3);
      await sub.cancel();

      for (var i = 0; i < 250; i++) {
        terminalBridge.emitOutput('term_lines', 'line_$i\n');
      }
      final replay = terminalBridge.getReplayLines('term_lines');
      expect(replay.length, 200);
      expect(replay.last, 'line_249');
    });

    test('CodeBridge blocks .env and supports diff preview + save + upload', () async {
      final list = await codeBridge.listTree();
      expect(list.any((e) => e['path'] == '.env'), isFalse);
      expect(() => codeBridge.readFile('.env'), throwsStateError);

      final diff = await codeBridge.previewDiff('hello.dart', 'void main() { print(1); }\n');
      expect(diff['hasChanges'], isTrue);
      expect(diff['unified'].toString(), contains('+void main() { print(1); }'));

      await codeBridge.saveFile('hello.dart', 'void main() { print(1); }\n');
      final read = await codeBridge.readFile('hello.dart');
      expect(read['content'], contains('print(1)'));

      final up = await codeBridge.uploadFile(
        relativePath: 'uploaded.txt',
        base64Bytes: base64Encode(utf8.encode('lan-upload')),
      );
      expect(up['ok'], isTrue);
    });

    test('BrowserBridge drops oversized and unmasked password frames', () {
      final big = Uint8List(205 * 1024);
      expect(
        browserBridge.emitFrame(jpegBytes: big, url: 'https://example.com'),
        isFalse,
      );

      final small = Uint8List(1024);
      expect(
        browserBridge.emitFrame(
          jpegBytes: small,
          url: 'https://example.com/login',
          hasPasswordField: true,
          passwordMasked: false,
        ),
        isFalse,
      );

      expect(
        browserBridge.emitFrame(
          jpegBytes: small,
          url: 'https://example.com/login',
          hasPasswordField: true,
          passwordMasked: true,
        ),
        isTrue,
      );
    });
  });

  test('Offline LAN Web Remote assets contain zero CDN URLs', () async {
    final dir = Directory('assets/web_remote');
    expect(await dir.exists(), isTrue);
    await for (final entity in dir.list(recursive: true)) {
      if (entity is! File) continue;
      final lower = entity.path.toLowerCase();
      if (lower.endsWith('.jpg') ||
          lower.endsWith('.jpeg') ||
          lower.endsWith('.png') ||
          lower.endsWith('.ico') ||
          lower.endsWith('.webp')) {
        continue;
      }
      final content = await entity.readAsString();
      expect(
        content.contains('https://') || content.contains('http://cdn'),
        isFalse,
        reason: 'CDN reference found in ${entity.path}',
      );
    }
  });
}
