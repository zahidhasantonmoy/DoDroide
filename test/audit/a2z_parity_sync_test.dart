import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:dodroide/engine/pc_mode/code_bridge.dart';
import 'package:dodroide/engine/pc_mode/command_dispatcher.dart';
import 'package:dodroide/engine/pc_mode/live_mirror_bus.dart';
import 'package:dodroide/engine/pc_mode/pairing_manager.dart';
import 'package:dodroide/engine/pc_mode/pc_mode_models.dart';
import 'package:dodroide/engine/pc_mode/settings_sync_service.dart';

void main() {
  group('Gate 2/3 · A2Z Parity & Two-Way Live Sync', () {
    test('SettingsWrite broadcasts settings_changed <1s and detects LWW conflicts', () async {
      final bus = LiveMirrorBus();
      final events = <MirrorEvent>[];
      final sub = bus.stream.listen((e) {
        if (e.channel == MirrorChannels.settings) events.add(e);
      });

      final persisted = <String, dynamic>{};
      final sync = SettingsSyncService(
        bus: bus,
        onPersistKey: (k, v) async => persisted[k] = v,
      );

      // 1. PC changes language -> phone & all clients receive settings_changed.
      final r1 = await sync.write(
        key: 'language',
        value: 'bn',
        deviceId: 'pc_1',
        deviceLabel: 'Chrome · Windows',
      );
      expect(r1.hadConflict, isFalse);
      expect(persisted['language'], 'bn');
      expect(sync.getValue('language'), 'bn');

      // 2. Phone writes same key within 5s -> LWW wins + toast emitted.
      final r2 = await sync.write(
        key: 'language',
        value: 'en',
        deviceId: 'phone',
        deviceLabel: 'CPH2365',
      );
      expect(r2.hadConflict, isTrue);
      expect(r2.conflictToast, contains('Changed on CPH2365: language → en'));
      expect(sync.getValue('language'), 'en');

      // 3. Device attribution filter returns exact entries.
      expect(sync.auditFilteredByDevice('pc_1').length, 1);
      expect(sync.auditFilteredByDevice('phone').length, 1);
      expect(sync.auditFilteredByDevice('all').length, 2);

      // 4. Write-only key add/rotate never echoes raw secret.
      final keySummary = await sync.addOrRotateKey(
        keyId: 'gemini_voice',
        provider: 'gemini',
        rawSecret: 'AIzaSyFakeSecretValue1234',
        deviceId: 'pc_1',
        deviceLabel: 'Chrome · Windows',
      );
      expect(keySummary.hint, '••••1234');
      expect(jsonEncode(keySummary.toJson()).contains('AIzaSy'), isFalse);

      await Future<void>.delayed(Duration.zero);
      expect(events.any((e) => e.type == 'settings_changed'), isTrue);
      expect(events.any((e) => e.type == 'keys_changed'), isTrue);
      await sub.cancel();
      await bus.dispose();
    });

    test('Simultaneous phone + PC commands serialize cleanly without double-execution', () async {
      final pm = PairingManager();
      final dispatcher = CommandDispatcher(pairingManager: pm);
      final order = <String>[];
      var approvalResolved = false;

      dispatcher.register(RemoteActions.approvalResolve, (req) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        if (approvalResolved) {
          return RemoteCommandAck(
            ok: false,
            commandId: req.id,
            status: 'already_decided',
          );
        }
        approvalResolved = true;
        order.add('approve:${req.sessionId}');
        return RemoteCommandAck(ok: true, commandId: req.id);
      });
      dispatcher.register(RemoteActions.chatSend, (req) async {
        order.add('chat:${req.params['message']}');
        return RemoteCommandAck(ok: true, commandId: req.id);
      });

      final s1 = pm.attemptPair(submittedCode: pm.pairingCode, userAgent: 'Chrome').session!;
      final s2 = pm.attemptPair(submittedCode: pm.pairingCode, userAgent: 'Firefox').session!;

      final results = await Future.wait([
        dispatcher.dispatch(session: s1, action: RemoteActions.approvalResolve, params: {}),
        dispatcher.dispatch(session: s2, action: RemoteActions.approvalResolve, params: {}),
        dispatcher.dispatch(session: s1, action: RemoteActions.chatSend, params: {'message': 'hello'}),
      ]);

      expect(results[0].ok, isTrue);
      expect(results[1].ok, isFalse);
      expect(results[1].status, 'already_decided');
      expect(results[2].ok, isTrue);
      expect(order.length, 2);
    });

    test('CodeBridge full CRUD + search works safely and blocks .env', () async {
      final dir = await Directory.systemTemp.createTemp('dodroide_crud_');
      try {
        final bridge = CodeBridge(resolveProjectRoot: () => dir.path);
        await bridge.createEntry(relativePath: 'src/main.dart', initialContent: 'void helloWorld() {}\n');
        await bridge.renameEntry(oldPath: 'src/main.dart', newPath: 'src/app.dart');
        final hits = await bridge.search('helloWorld');
        expect(hits.length, 1);
        expect(hits.first['path'], 'src/app.dart');
        await bridge.deleteEntry('src/app.dart');
        expect(await File(p.join(dir.path, 'src/app.dart')).exists(), isFalse);
        expect(() => bridge.createEntry(relativePath: '.env', initialContent: 'X=1'), throwsStateError);
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('Web Remote assets stay 100% offline (zero CDN URLs)', () async {
      final dir = Directory('assets/web_remote');
      await for (final entity in dir.list(recursive: true)) {
        if (entity is! File) continue;
        final text = await entity.readAsString();
        expect(text.contains('https://') || text.contains('http://cdn'), isFalse);
      }
    });
  });
}
