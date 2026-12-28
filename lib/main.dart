import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app.dart';
import 'core/errors/app_error.dart';
import 'core/errors/error_alert_center.dart';
import 'core/logging/crash_reporter.dart';
import 'engine/api_warmup_service.dart';
import 'features/projects/projects_home_screen.dart';

Future<void> main() async {
  final container = ProviderContainer();
  CrashReporter? reporter;

  await runZonedGuarded<Future<void>>(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      reporter = await CrashReporter.create();

      if (reporter!.hadPreviousUncleanExit) {
        container.read(safeModeVisibleProvider.notifier).state = true;
      }

      FlutterError.onError = (details) {
        FlutterError.presentError(details);
        reporter?.recordError(
          details.exception,
          details.stack ?? StackTrace.current,
          context: details.context?.toDescription(),
        );
        container
            .read(errorAlertCenterProvider.notifier)
            .report(
              category: ErrorCategory.unknown,
              severity: ErrorSeverity.warning,
              title: 'Unexpected UI error',
              message: details.exceptionAsString(),
              technicalDetails: details.stack?.toString(),
              isFatal: false,
            );
      };

      PlatformDispatcher.instance.onError = (error, stack) {
        reporter?.recordError(error, stack, context: 'PlatformDispatcher');
        container
            .read(errorAlertCenterProvider.notifier)
            .report(
              category: ErrorCategory.unknown,
              severity: ErrorSeverity.error,
              title: 'Unhandled runtime error',
              message: error.toString(),
              technicalDetails: stack.toString(),
              isFatal: false,
            );
        return true;
      };

      runApp(
        UncontrolledProviderScope(
          container: container,
          child: const DoDroideApp(),
        ),
      );
      unawaited(
        container.read(apiWarmupControllerProvider.notifier).warmupIfNeeded(),
      );
    },
    (error, stack) {
      reporter?.recordError(error, stack, context: 'runZonedGuarded');
      container
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.unknown,
            severity: ErrorSeverity.error,
            title: 'Uncaught zone error',
            message: error.toString(),
            technicalDetails: stack.toString(),
            isFatal: false,
          );
    },
  );
}
