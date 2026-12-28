import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dodroide/core/security/redactor.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/engine/backup/backup_bundle_service.dart';
import 'package:dodroide/engine/diagnostics/network_probe_service.dart';
import 'package:dodroide/features/settings/backup_restore_screen.dart';
import 'package:dodroide/features/settings/diagnostics_screen.dart';

void main() {
  test('BackupBundleService round-trips plain & encrypted bundles with manifest exclusions', () {
    final svc = BackupBundleService(redactor: Redactor());
    final groups = {
      'settings': {'theme': 'dark', 'language': 'bn'},
      'sessions': ['goal_1', 'goal_2'],
      'audit': ['token=ghp_1234567890abcdef12345'],
    };

    // Encrypted round-trip
    final enc = svc.exportBundle(groups: groups, passphrase: 'strong-passphrase');
    expect(enc, isNot(contains('ghp_1234567890')));

    expect(
      () => svc.parseBundle(enc, passphrase: 'wrong'),
      throwsA(isA<FormatException>()),
    );

    final parsed = svc.parseBundle(enc, passphrase: 'strong-passphrase');
    expect(parsed.manifest.encrypted, isTrue);
    expect(parsed.manifest.exclusions, contains('project code (in git)'));
    expect(parsed.manifest.groupCounts['sessions'], 2);

    // Merge restore policy preserves existing unrelated keys
    final restored = svc.applyRestore(
      currentState: {'settings': {'existing': true, 'theme': 'light'}},
      bundle: parsed,
      policies: {'settings': RestorePolicy.merge, 'sessions': RestorePolicy.asIs},
    );
    expect((restored['settings'] as Map)['existing'], isTrue);
    expect((restored['settings'] as Map)['theme'], 'dark');
    expect(restored['sessions'], ['goal_1', 'goal_2']);
  });

  testWidgets('BackupRestoreScreen renders manifest rows and exclusions', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: CadenceTheme.dark(),
        home: const Scaffold(body: BackupRestoreScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Backup & restore'), findsOneWidget);
    expect(find.text('Project code (in git)'), findsOneWidget);
    expect(find.text('Back up now'), findsOneWidget);
  });

  testWidgets('DiagnosticsScreen redacts live logs and renders probe results', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: CadenceTheme.dark(),
          home: const Scaffold(
            body: DiagnosticsScreen(
              liveLogs: [
                (
                  level: 'error',
                  area: 'router',
                  device: 'phone',
                  summary: 'Failed with sk-1234567890abcdef12345',
                  detail: 'header Bearer abcdef1234567890',
                ),
              ],
              probeResults: [
                ProbeResult(name: 'GitHub', statusLabel: 'reachable · 0.4s', reachable: true),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('sk-1234567890'), findsNothing);
    expect(find.textContaining('[REDACTED:api_key]'), findsOneWidget);
    expect(find.text('GitHub'), findsOneWidget);
  });
}
