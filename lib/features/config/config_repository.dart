import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../../core/errors/app_error.dart';
import '../../core/errors/error_alert_center.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../projects/projects_controller.dart';
import '../storage/storage_backend.dart';
import '../storage/storage_models.dart';
import '../storage/storage_repository.dart';
import 'config_layer_merger.dart';
import 'config_models.dart';
import 'config_validator.dart';

@immutable
class ConfigBundleState {
  const ConfigBundleState({
    required this.rawFiles,
    required this.lastGoodMaps,
    required this.diagnostics,
    required this.mergedAppConfig,
    this.sessionOverrides = const {},
    this.lastReloadAt,
  });

  final Map<ConfigFileKind, String> rawFiles;
  final Map<ConfigFileKind, Map<String, dynamic>> lastGoodMaps;
  final Map<ConfigFileKind, List<ConfigDiagnostic>> diagnostics;
  final MergedConfig mergedAppConfig;
  final Map<String, dynamic> sessionOverrides;
  final DateTime? lastReloadAt;

  int errorCountFor(ConfigFileKind kind) {
    return (diagnostics[kind] ?? const [])
        .where((d) => d.severity == ConfigDiagnosticSeverity.error)
        .length;
  }

  int get totalErrors {
    var count = 0;
    for (final list in diagnostics.values) {
      count += list
          .where((d) => d.severity == ConfigDiagnosticSeverity.error)
          .length;
    }
    return count;
  }

  bool get hasAnyError => totalErrors > 0;

  ConfigBundleState copyWith({
    Map<ConfigFileKind, String>? rawFiles,
    Map<ConfigFileKind, Map<String, dynamic>>? lastGoodMaps,
    Map<ConfigFileKind, List<ConfigDiagnostic>>? diagnostics,
    MergedConfig? mergedAppConfig,
    Map<String, dynamic>? sessionOverrides,
    DateTime? lastReloadAt,
  }) {
    return ConfigBundleState(
      rawFiles: rawFiles ?? this.rawFiles,
      lastGoodMaps: lastGoodMaps ?? this.lastGoodMaps,
      diagnostics: diagnostics ?? this.diagnostics,
      mergedAppConfig: mergedAppConfig ?? this.mergedAppConfig,
      sessionOverrides: sessionOverrides ?? this.sessionOverrides,
      lastReloadAt: lastReloadAt ?? this.lastReloadAt,
    );
  }
}

class ConfigRepository {
  const ConfigRepository();

  Future<void> seedDefaultsIfMissing(StorageBackend backend) async {
    for (final kind in ConfigFileKind.values) {
      if (kind == ConfigFileKind.project) continue;
      final path = kind.resolvePath();
      if (!await backend.exists(path)) {
        await backend.writeText(path, '${kind.defaultJson()}\n');
      }
    }
  }

  Future<ConfigBundleState> loadBundle({
    required StorageBackend backend,
    String? activeProjectRoot,
    String activeProjectName = 'project',
    Map<ConfigFileKind, Map<String, dynamic>>? previousGood,
    Map<String, dynamic> sessionOverrides = const {},
  }) async {
    await seedDefaultsIfMissing(backend);

    final rawFiles = <ConfigFileKind, String>{};
    final lastGood = <ConfigFileKind, Map<String, dynamic>>{};
    final diagnostics = <ConfigFileKind, List<ConfigDiagnostic>>{};

    for (final kind in ConfigFileKind.values) {
      final path = kind.resolvePath(activeProjectRoot: activeProjectRoot);
      String raw;
      try {
        if (await backend.exists(path)) {
          raw = await backend.readText(path);
        } else {
          raw = kind.defaultJson(projectName: activeProjectName);
        }
      } catch (_) {
        raw = kind.defaultJson(projectName: activeProjectName);
      }

      rawFiles[kind] = raw;
      final validation = ConfigValidator.validate(kind, raw);
      diagnostics[kind] = validation.diagnostics;

      if (validation.isValid && validation.parsed != null) {
        lastGood[kind] = validation.parsed!;
      } else {
        // Last-known-good fallback: never break active config on malformed JSON.
        lastGood[kind] =
            previousGood?[kind] ??
            kind.defaultMap(projectName: activeProjectName);
      }
    }

    final merged = ConfigLayerMerger.merge(
      systemDefault: ConfigDefaults.appConfig(),
      appLayer: lastGood[ConfigFileKind.config],
      projectLayer: lastGood[ConfigFileKind.project],
      sessionLayer: sessionOverrides,
    );

    return ConfigBundleState(
      rawFiles: rawFiles,
      lastGoodMaps: lastGood,
      diagnostics: diagnostics,
      mergedAppConfig: merged,
      sessionOverrides: sessionOverrides,
      lastReloadAt: DateTime.now(),
    );
  }

  Future<ConfigValidationResult> saveFile({
    required StorageBackend backend,
    required ConfigFileKind kind,
    required String rawJson,
    String? activeProjectRoot,
  }) async {
    final validation = ConfigValidator.validate(kind, rawJson);
    if (!validation.isValid) {
      return validation;
    }
    final path = kind.resolvePath(activeProjectRoot: activeProjectRoot);
    await backend.writeText(
      path,
      rawJson.endsWith('\n') ? rawJson : '$rawJson\n',
    );
    return validation;
  }

  String formatPretty(String rawJson) {
    final decoded = jsonDecode(rawJson);
    return const JsonEncoder.withIndent('  ').convert(decoded);
  }
}

final configRepositoryProvider = Provider<ConfigRepository>(
  (ref) => const ConfigRepository(),
);

class ConfigController extends AsyncNotifier<ConfigBundleState> {
  StreamSubscription<FileSystemEvent>? _fsWatchSub;
  Timer? _pollTimer;
  Timer? _debounceTimer;
  String? _lastPollSignature;

  @override
  Future<ConfigBundleState> build() async {
    ref.onDispose(_stopWatchers);
    final storage = await ref.watch(storageControllerProvider.future);
    final project = ref.watch(
      projectsControllerProvider.select((s) => s.valueOrNull?.activeProject),
    );
    final repo = ref.read(configRepositoryProvider);
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);

    final bundle = await repo.loadBundle(
      backend: backend,
      activeProjectRoot: project != null && !project.isExternal
          ? project.path
          : null,
      activeProjectName: project?.name ?? 'project',
    );

    _applyRuntimeSideEffects(bundle);
    _reportAnyErrors(bundle);
    _startHotReloadWatcher(storage);
    return bundle;
  }

  void _stopWatchers() {
    _fsWatchSub?.cancel();
    _fsWatchSub = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  void _startHotReloadWatcher(StorageSettingsState storage) {
    _stopWatchers();
    if (storage.mode == StorageMode.fastMode) {
      final appDir = Directory(p.join(storage.fastModeRootPath, 'app'));
      if (appDir.existsSync()) {
        try {
          _fsWatchSub = appDir.watch().listen((event) {
            if (!event.path.endsWith('.json')) return;
            _debounceTimer?.cancel();
            _debounceTimer = Timer(const Duration(milliseconds: 300), () {
              reload();
            });
          }, onError: (_) {});
        } catch (_) {}
      }
    } else {
      // SAF mode lightweight foreground polling (< 2s hot reload)
      _pollTimer = Timer.periodic(const Duration(milliseconds: 1500), (
        _,
      ) async {
        await _checkSafSignature();
      });
    }
  }

  Future<void> _checkSafSignature() async {
    final storage = ref.read(storageControllerProvider).valueOrNull;
    if (storage == null) return;
    try {
      final backend = ref
          .read(storageRepositoryProvider)
          .activeBackendFor(storage);
      final entries = await backend.listEntries('app');
      final sig = entries
          .where((e) => e.name.endsWith('.json'))
          .map((e) => '${e.name}:${e.sizeBytes}:${e.modifiedMs}')
          .join('|');
      if (_lastPollSignature != null && sig != _lastPollSignature) {
        await reload();
      }
      _lastPollSignature = sig;
    } catch (_) {}
  }

  Future<void> reload() async {
    final storage = ref.read(storageControllerProvider).valueOrNull;
    if (storage == null) return;
    final current = state.valueOrNull;
    final project = ref
        .read(projectsControllerProvider)
        .valueOrNull
        ?.activeProject;
    final repo = ref.read(configRepositoryProvider);
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);

    final bundle = await repo.loadBundle(
      backend: backend,
      activeProjectRoot: project != null && !project.isExternal
          ? project.path
          : null,
      activeProjectName: project?.name ?? 'project',
      previousGood: current?.lastGoodMaps,
      sessionOverrides: current?.sessionOverrides ?? const {},
    );
    _applyRuntimeSideEffects(bundle);
    _reportAnyErrors(bundle);
    state = AsyncData(bundle);
  }

  Future<ConfigValidationResult> saveConfigFile(
    ConfigFileKind kind,
    String rawJson,
  ) async {
    final storage = await ref.read(storageControllerProvider.future);
    final project = ref
        .read(projectsControllerProvider)
        .valueOrNull
        ?.activeProject;
    final repo = ref.read(configRepositoryProvider);
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);

    final result = await repo.saveFile(
      backend: backend,
      kind: kind,
      rawJson: rawJson,
      activeProjectRoot: project != null && !project.isExternal
          ? project.path
          : null,
    );
    if (result.isValid) {
      await reload();
    }
    return result;
  }

  Future<void> resetToDefault(ConfigFileKind kind) async {
    final project = ref
        .read(projectsControllerProvider)
        .valueOrNull
        ?.activeProject;
    await saveConfigFile(
      kind,
      kind.defaultJson(projectName: project?.name ?? 'project'),
    );
  }

  void _applyRuntimeSideEffects(ConfigBundleState bundle) {
    final theme = bundle.mergedAppConfig.getPath('app.theme');
    if (theme == 'dark') {
      ref.read(themeModeProvider.notifier).state = ThemeMode.dark;
    } else if (theme == 'light') {
      ref.read(themeModeProvider.notifier).state = ThemeMode.light;
    } else if (theme == 'system') {
      ref.read(themeModeProvider.notifier).state = ThemeMode.system;
    }

    final lang = bundle.mergedAppConfig.getPath('app.language');
    if (lang == 'bn' || lang == 'en') {
      ref.read(localeProvider.notifier).state = Locale(lang as String);
    }
  }

  void _reportAnyErrors(ConfigBundleState bundle) {
    for (final entry in bundle.diagnostics.entries) {
      final firstErr = entry.value
          .where((d) => d.severity == ConfigDiagnosticSeverity.error)
          .firstOrNull;
      if (firstErr != null) {
        ref
            .read(errorAlertCenterProvider.notifier)
            .report(
              category: ErrorCategory.config,
              severity: ErrorSeverity.warning,
              title: 'Config error in ${entry.key.fileName}',
              message:
                  'Line ${firstErr.line}, Col ${firstErr.column}: ${firstErr.message} (keeping last good config)',
              code: 'CONFIG_INVALID',
            );
        break;
      }
    }
  }
}

final configControllerProvider =
    AsyncNotifierProvider<ConfigController, ConfigBundleState>(
      ConfigController.new,
    );
