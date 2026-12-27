import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dodroide/core/i18n/app_localizations.dart';
import 'package:dodroide/core/theme/cadence_theme.dart';
import 'package:dodroide/features/pc_mode/pc_mode_screen.dart';
import 'package:dodroide/features/settings/router_v2_section.dart';

Widget _wrap(Widget child, Size size) => ProviderScope(
  child: MaterialApp(
    theme: CadenceTheme.dark(),
    locale: const Locale('en'),
    supportedLocales: const [Locale('en'), Locale('bn')],
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: Scaffold(
      body: SizedBox(width: size.width, height: size.height, child: child),
    ),
  ),
);

void main() {
  testWidgets('PcModeScreen renders cleanly at 375x812 and 1280x800', (
    tester,
  ) async {
    for (final size in [const Size(375, 812), const Size(1280, 800)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(_wrap(const PcModeScreen(embedded: true), size));
      await tester.pumpAndSettle();
      expect(find.text('PC Mode (Web Remote)'), findsOneWidget);
      expect(find.text('Enable PC Mode'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('RouterV2Section renders providers and task_routes cleanly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      _wrap(
        const SingleChildScrollView(child: RouterV2Section()),
        const Size(375, 812),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Model Router v2'), findsOneWidget);
    expect(find.text('task_routes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
