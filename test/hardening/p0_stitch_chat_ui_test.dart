import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/core/widgets/hardening_widgets.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: CadenceTheme.dark(),
  home: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: child))),
);

void main() {
  testWidgets('all 11 Real-World Hardening components render cleanly at 375px', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      _wrap(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OemInstructionCard(
              stepNumber: 1,
              title: 'Autostart — allow DoDroide',
              brandChip: 'Xiaomi · HyperOS',
              passed: false,
              onAction: () {},
            ),
            const SizedBox(height: 8),
            ConflictDialogCard(
              title: 'File changed on PC',
              subtitle: 'Theme.kt edited on Lenovo',
              leftLabel: 'Your copy (14:20)',
              leftExcerpt: 'val bg = Color(0xFF000)',
              rightLabel: 'Latest PC (14:22)',
              rightExcerpt: 'val bg = Color(0xFF111)',
              overlapNote: 'Overlapping lines highlighted amber',
              resultBanner: 'Merged — 0 remaining',
              onMergeAttempt: () {},
              onLoadLatest: () {},
              onOverwrite: () {},
              onCancel: () {},
            ),
            const SizedBox(height: 8),
            const RedactionMaskChip(type: 'api_key'),
            const SizedBox(height: 8),
            const StorageMeterBar(
              repoBytes: 1400,
              checkpointsBytes: 180,
              indexBytes: 96,
              freeBytes: 900,
              freeLabel: '900 MB free',
            ),
            const SizedBox(height: 8),
            const CiLogBlock(logText: 'ContrastError: Theme.kt:88 3.2 < 4.5'),
            const SizedBox(height: 8),
            WizardProgressDots(totalSteps: 7, currentStep: 3, onSkip: () {}),
            const SizedBox(height: 8),
            PausedNetworkBanner(
              title: 'Network lost at 14:31',
              subtitle: 'auto-resumes when back online (stable 5s)',
              onResumeNow: () {},
              onWhyPaused: () {},
            ),
            const SizedBox(height: 8),
            const LogViewerRow(
              level: 'error',
              area: 'worker',
              device: 'phone',
              summary: 'Timeout calling provider',
              detail: 'key=██[REDACTED:api_key]██',
            ),
            const SizedBox(height: 8),
            BackupManifestRow(
              groupName: 'Settings',
              itemCountLabel: '42',
              policyLabel: 'Merge',
              onTogglePolicy: () {},
            ),
            const SizedBox(height: 8),
            const PerformanceProfileChip(tier: 'MID', ramLabel: '6 GB RAM'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Autostart — allow DoDroide'), findsOneWidget);
    expect(find.text('File changed on PC'), findsOneWidget);
    expect(find.text('██[REDACTED:api_key]██'), findsOneWidget);
    expect(find.text('failing log — last 200 lines · redacted'), findsOneWidget);
    expect(find.text('Skip, add later'), findsOneWidget);
    expect(find.text('MID · 6 GB RAM'), findsOneWidget);
  });

  testWidgets('UpdateModalOverlay renders safely', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: CadenceTheme.dark(),
        home: UpdateModalOverlay(
          version: '1.9.0',
          changelog: '· CI auto-fix · faster autocomplete',
          taskChipLabel: 'T3 4/7 · W1 editing Theme.kt',
          onUpdateNow: () {},
          onLater: () {},
          onSnooze: () {},
        ),
      ),
    );
    expect(find.text('Update ready — 1.9.0'), findsOneWidget);
    expect(find.text('Update now (safe)'), findsOneWidget);
    expect(find.text('Never updates mid-tool-call.'), findsOneWidget);
  });

  test('Web Remote Modern Chat assets are offline and include Stitch modern selectors', () {
    final html = File('assets/web_remote/index.html').readAsStringSync();
    final css = File('assets/web_remote/styles.css').readAsStringSync();
    final js = File('assets/web_remote/app.js').readAsStringSync();

    expect(html, contains('sidebar-active-repo'));
    expect(html, isNot(contains('cdn.tailwindcss.com')));
    expect(css, contains('#tab-chat .composer'));
    expect(css, contains('@media (max-width: 900px)'));
    expect(js, contains('renderedMsgNodes'));
  });
}
