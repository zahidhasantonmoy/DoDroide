import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/i18n/app_localizations.dart';
import 'features/config/config_repository.dart';
import 'core/logging/crash_reporter.dart';
import 'core/performance/low_ram_profile.dart';
import 'core/router/app_router.dart';
import 'core/theme/cadence_theme.dart';
import 'features/ide/ide_controller.dart';
import 'features/setup/app_lock_controller.dart';

class DoDroideApp extends ConsumerStatefulWidget {
  const DoDroideApp({super.key});

  @override
  ConsumerState<DoDroideApp> createState() => _DoDroideAppState();
}

class _DoDroideAppState extends ConsumerState<DoDroideApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(() {
      if (!mounted) return;
      ref.read(deviceProfileProvider.notifier).initialize();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      // Flush dirty editor tabs immediately so killing the app never loses edits.
      ref.read(ideControllerProvider.notifier).flushAllDirtyTabs();
      CrashReporter.setSentinelActive(false);
    }
    if (state == AppLifecycleState.paused) {
      final lockState = ref.read(appLockControllerProvider);
      if (lockState.enabled && lockState.hasPin) {
        ref.read(appLockControllerProvider.notifier).lock();
      }
    } else if (state == AppLifecycleState.resumed) {
      CrashReporter.setSentinelActive(true);
      final lockState = ref.read(appLockControllerProvider);
      if (lockState.enabled && lockState.isLocked) {
        ref.read(routerProvider).go('/lock');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    final themeMode = ref.watch(themeModeProvider);
    final locale = ref.watch(localeProvider);
    final fontScale = ref.watch(fontScaleProvider);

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
      // app.fontScale, previously ignored. Composed with the device's own
      // accessibility scale rather than replacing it.
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: fontScale,
        maxScaleFactor: fontScale * 1.3,
        child: child ?? const SizedBox.shrink(),
      ),
    );
  }
}
