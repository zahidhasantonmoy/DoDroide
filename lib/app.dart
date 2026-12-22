import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/i18n/app_localizations.dart';
import 'core/performance/low_ram_profile.dart';
import 'core/router/app_router.dart';
import 'core/theme/cadence_theme.dart';

class DoDroideApp extends ConsumerStatefulWidget {
  const DoDroideApp({super.key});

  @override
  ConsumerState<DoDroideApp> createState() => _DoDroideAppState();
}

class _DoDroideAppState extends ConsumerState<DoDroideApp> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(deviceProfileProvider.notifier).initialize();
    });
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    final themeMode = ref.watch(themeModeProvider);
    final locale = ref.watch(localeProvider);

    return MaterialApp.router(
      title: 'DoDroide',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: CadenceTheme.light(),
      darkTheme: CadenceTheme.dark(),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: router,
    );
  }
}
