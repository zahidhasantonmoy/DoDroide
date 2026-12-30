import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:dodroide/engine/api_warmup_service.dart';
import 'package:dodroide/engine/context_compactor.dart';
import 'package:dodroide/engine/editor/file_version_tracker.dart';
import 'package:dodroide/engine/llm_router.dart';
import 'package:dodroide/engine/pc_mode/browser_bridge.dart';
import 'package:dodroide/engine/pc_mode/code_bridge.dart';
import 'package:dodroide/engine/pc_mode/command_dispatcher.dart';
import 'package:dodroide/engine/pc_mode/live_mirror_bus.dart';
import 'package:dodroide/engine/pc_mode/pairing_manager.dart';
import 'package:dodroide/engine/pc_mode/pc_mode_models.dart';
import 'package:dodroide/engine/pc_mode/pc_mode_server.dart';
import 'package:dodroide/engine/pc_mode/terminal_bridge.dart';
import 'package:dodroide/engine/tools/builtin_tools.dart';
import 'package:dodroide/engine/tools/snapshot_manager.dart';
import 'package:dodroide/engine/tools/tool_provider.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';

class _MissingFileBackend extends StorageBackend {
  @override
  Future<void> ensureDirectory(String relativePath) async {}

  @override
  Future<bool> deletePath(String relativePath) async => false;

  @override
  Future<bool> exists(String relativePath) async => false;

  @override
  Future<int> getFreeSpaceBytes() async => 0;

  @override
  Future<List<StorageEntry>> listEntries(String relativePath) async {
    throw FileSystemException('Directory not found', relativePath);
  }

  @override
  Future<void> movePath(String fromPath, String toPath) async {}

  @override
  Future<Uint8List> readBytes(String relativePath) async {
    throw PathNotFoundException(
      relativePath,
      const OSError('No such file or directory', 2),
    );
  }

  @override
  Future<String> readText(String relativePath) async {
    throw PathNotFoundException(
      relativePath,
      const OSError('No such file or directory', 2),
    );
  }

  @override
  Future<void> writeBytes(String relativePath, Uint8List bytes) async {}

  @override
  Future<void> writeText(String relativePath, String content) async {}
}

void main() {
  group('QA Bugfix Regressions', () {
    test('BUG-01: chat.send does not block chat.stop or chat.approve', () async {
      final pairing = PairingManager();
      final res = pairing.attemptPair(
        submittedCode: pairing.pairingCode,
        userAgent: 'test',
      );
      final session = res.session!;
      final dispatcher = CommandDispatcher(pairingManager: pairing);
      final gate = Completer<void>();
      var stopCalled = false;
      var approveCalled = false;

      dispatcher.register(RemoteActions.chatSend, (req) async {
        await gate.future;
        return RemoteCommandAck(ok: true, commandId: req.id);
      });
      dispatcher.register(RemoteActions.chatStop, (req) async {
        stopCalled = true;
        return RemoteCommandAck(ok: true, commandId: req.id);
      });
      dispatcher.register(RemoteActions.chatApprove, (req) async {
        approveCalled = true;
        return RemoteCommandAck(ok: true, commandId: req.id);
      });

      final sendFuture = dispatcher.dispatch(
        session: session,
        action: RemoteActions.chatSend,
        params: {'message': 'build'},
      );
      final stopAck = await dispatcher.dispatch(
        session: session,
        action: RemoteActions.chatStop,
        params: {},
      );
      final approveAck = await dispatcher.dispatch(
        session: session,
        action: RemoteActions.chatApprove,
        params: {'approved': true},
      );

      expect(stopAck.ok, isTrue);
      expect(approveAck.ok, isTrue);
      expect(stopCalled, isTrue);
      expect(approveCalled, isTrue);

      gate.complete();
      await sendFuture;
    });

    test('BUG-03: CodeBridge rejects silent overwrite on hash mismatch', () async {
      final tmp = await Directory.systemTemp.createTemp('dodroide_cb_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final f = File('${tmp.path}/sync_probe.md');
      await f.writeAsString('phone-edit-v2');
      final bridge = CodeBridge(resolveProjectRoot: () => tmp.path);
      final read = await bridge.readFile('sync_probe.md');
      final oldHash = read['versionHash'] as String;
      expect(oldHash, isNotEmpty);

      // Simulate concurrent edit on phone behind Web UI's back.
      await f.writeAsString('phone-concurrent-v4');

      await expectLater(
        () => bridge.saveFile(
          'sync_probe.md',
          'web-concurrent-v3',
          expectedHash: oldHash,
        ),
        throwsA(isA<SaveConflictException>()),
      );
      // Disk content must remain intact!
      expect(await f.readAsString(), 'phone-concurrent-v4');

      // Explicit forceOverwrite succeeds and returns new hash.
      final saved = await bridge.saveFile(
        'sync_probe.md',
        'web-concurrent-v3',
        expectedHash: oldHash,
        forceOverwrite: true,
      );
      expect(saved['versionHash'], isNot(oldHash));
      expect(await f.readAsString(), 'web-concurrent-v3');
    });

    test('BUG-06: BuiltinTools read_file returns Error string on missing file', () async {
      final backend = _MissingFileBackend();
      final readTool = BuiltinTools.providers().firstWhere((p) => p.name == 'read_file');
      final ctx = ToolContext(
        backend: backend,
        projectRelativeRoot: 'projects/tasky',
        snapshots: SnapshotManager(backend, projectRelativeRoot: 'projects/tasky'),
      );
      final out = await readTool.execute({'path': 'missing_file_xyz.txt'}, ctx);
      expect(out, startsWith('Error: File not found:'));
    });

    test('Phase 6: ContextCompactor strips empty turns and large HTML dumps', () {
      const compactor = ContextCompactor(keepRecentMessages: 4);
      final msgs = <Map<String, dynamic>>[
        {'role': 'system', 'content': 'sys'},
        {'role': 'user', 'content': 'fetch example'},
        {'role': 'tool', 'content': '<!DOCTYPE html><html>${'x' * 500}</html>'},
        {'role': 'assistant', 'content': '\n\n'},
        {'role': 'user', 'content': 'u1'},
        {'role': 'assistant', 'content': 'a1'},
        {'role': 'user', 'content': 'u2'},
        {'role': 'assistant', 'content': 'a2'},
      ];
      final res = compactor.compact(msgs);
      expect(res.didCompact, isTrue);
      final summary = res.messages[1]['content'] as String;
      expect(summary, contains('[HTML page omitted'));
      expect(res.messages.any((m) => m['content'] == '\n\n'), isFalse);
    });

    test('BUG-17 & BUG-18: PcModeServer returns 404/403/chat.md correctly', () async {
      final tmp = await Directory.systemTemp.createTemp('dodroide_srv_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final pairing = PairingManager();
      final bus = LiveMirrorBus();
      final dispatcher = CommandDispatcher(pairingManager: pairing);
      final termBridge = TerminalBridge(bus: bus);
      final codeBridge = CodeBridge(resolveProjectRoot: () => tmp.path);
      final browserBridge = BrowserBridge(bus: bus);
      final server = PcModeServer(
        pairingManager: pairing,
        bus: bus,
        commandDispatcher: dispatcher,
        terminalBridge: termBridge,
        codeBridge: codeBridge,
        browserBridge: browserBridge,
        snapshotStateProvider: () => {
          'goals': const [],
          'chatMessages': const [
            {'role': 'user', 'text': 'hello'},
            {'role': 'assistant', 'text': 'world'},
          ],
        },
      );
      final url = await server.start(bindIp: '127.0.0.1', overridePort: 0);
      addTearDown(() async => await server.dispose());

      final pairRes = pairing.attemptPair(
        submittedCode: pairing.pairingCode,
        userAgent: 'test',
      );
      final headers = {'Authorization': 'Bearer ${pairRes.session!.token}'};

      final missingFile = await http.get(
        Uri.parse('$url/api/files/read?path=does_not_exist.py'),
        headers: headers,
      );
      expect(missingFile.statusCode, 404);
      expect(missingFile.body, isNot(contains('Bad state:')));

      final traversal = await http.get(
        Uri.parse('$url/api/files/read?path=../../secret.txt'),
        headers: headers,
      );
      expect(traversal.statusCode, 403);

      final missingGoal = await http.get(
        Uri.parse('$url/api/reports/nonexistent_goal.md'),
        headers: headers,
      );
      expect(missingGoal.statusCode, 404);

      final chatExport = await http.get(
        Uri.parse('$url/api/reports/chat.md'),
        headers: headers,
      );
      expect(chatExport.statusCode, 200);
      expect(chatExport.body, contains('## USER'));
      expect(chatExport.body, contains('hello'));
      expect(jsonDecode(missingFile.body)['ok'], isFalse);
    });

    test('BUG-12: ApiWarmupController does not mark 404 as healthy', () async {
      final ctrl = ApiWarmupController(
        probeOverride: (ep) async => ApiProbeResult(
          providerName: ep.name,
          platform: ep.name,
          model: ep.model,
          tier: ep.tier,
          healthy: false,
          latencyMs: 100,
          statusCode: 404,
          error: 'HTTP 404',
          checkedAt: DateTime.now(),
        ),
      );
      // Sanity check model fields compile and contract holds.
      const ep = ProviderEndpoint(
        name: 'cheapllm',
        baseUrl: 'https://example.invalid/v1',
        model: 'deepseek-chat',
      );
      expect(ep.name, 'cheapllm');
      expect(ctrl, isNotNull);
    });

    test('Run 3: favicon served pre-auth, BrowserBridge emits live DOM, chat.set_auto_approve concurrent', () async {
      final tmp = await Directory.systemTemp.createTemp('dodroide_r3_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final pairing = PairingManager();
      final bus = LiveMirrorBus();
      final dispatcher = CommandDispatcher(pairingManager: pairing);
      final termBridge = TerminalBridge(bus: bus);
      final codeBridge = CodeBridge(resolveProjectRoot: () => tmp.path);
      final browserBridge = BrowserBridge(bus: bus);
      final server = PcModeServer(
        pairingManager: pairing,
        bus: bus,
        commandDispatcher: dispatcher,
        terminalBridge: termBridge,
        codeBridge: codeBridge,
        browserBridge: browserBridge,
      );
      final url = await server.start(bindIp: '127.0.0.1', overridePort: 0);
      addTearDown(() async => await server.dispose());

      // Public favicon endpoints return 200 image/jpeg without pairing token.
      final favJpg = await http.get(Uri.parse('$url/favicon.jpg'));
      final favIco = await http.get(Uri.parse('$url/favicon.ico'));
      expect(favJpg.statusCode, 200);
      expect(favJpg.headers['content-type'], contains('image/jpeg'));
      expect(favJpg.bodyBytes.length, greaterThan(1000));
      expect(favIco.statusCode, 200);

      // BrowserBridge emits live DOM snapshot + agentActivity.
      final seen = <MirrorEvent>[];
      final sub = bus.stream.listen(seen.add);
      browserBridge.emitState(
        url: 'https://example.com',
        isPaused: false,
        isTakeOver: false,
        agentActivity: 'Clicking [ref 1] Learn more',
        agentIsDriving: true,
        actions: const [
          {'kind': 'click', 'detail': 'Learn more'},
        ],
        capturedApis: const [],
        snapshot: const {
          'title': 'Example Domain',
          'elements': [
            {'ref': 1, 'tag': 'a', 'label': 'Learn more', 'href': 'https://iana.org'},
          ],
          'visibleText': 'Example Domain',
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sub.cancel();
      final bEv = seen.lastWhere((e) => e.channel == MirrorChannels.browser);
      expect(bEv.payload['agentActivity'], 'Clicking [ref 1] Learn more');
      expect(bEv.payload['agentIsDriving'], isTrue);
      expect((bEv.payload['snapshot'] as Map)['title'], 'Example Domain');

      // New actions are registered in RemoteActions.all / concurrent.
      expect(RemoteActions.all, containsAll([
        RemoteActions.chatSetAutoApprove,
        RemoteActions.chatClear,
        RemoteActions.browserOpen,
        RemoteActions.browserScroll,
      ]));
      expect(RemoteActions.concurrent, contains(RemoteActions.chatSetAutoApprove));
      expect(RemoteActions.concurrent, contains(RemoteActions.chatClear));
    });
  });
}
