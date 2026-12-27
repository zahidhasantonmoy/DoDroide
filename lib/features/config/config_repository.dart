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

  /// Fills in keys that a newer DoDroide added to a config file's defaults
  /// without touching anything the user already set.
  ///
  /// `seedDefaultsIfMissing` only writes a file that is absent, so on an
  /// upgraded install an existing `mcp.json` or `permissions.json` would never
  /// gain a newly shipped section — the built-in MCP test server, for one,
  /// would be unreachable. A file is rewritten only when its stored
  /// `configVersion` is older than the default's, and only to add what it
  /// lacks: existing values, including ones the user edited to differ from the
  /// default, are left exactly as they are.
  Future<List<ConfigFileKind>> migrateDefaults(StorageBackend backend) async {
    final migrated = <ConfigFileKind>[];
    for (final kind in ConfigFileKind.values) {
      if (kind == ConfigFileKind.project) continue;
      final path = kind.resolvePath();
      if (!await backend.exists(path)) continue;

      Map<String, dynamic> current;
      Map<String, dynamic> defaults;
      try {
        final decoded = jsonDecode(await backend.readText(path));
        if (decoded is! Map<String, dynamic>) continue;
        current = decoded;
        defaults = jsonDecode(kind.defaultJson()) as Map<String, dynamic>;
      } catch (_) {
        // A malformed file is the validator's problem, not the migrator's;
        // rewriting it here would destroy whatever the user was editing.
        continue;
      }

      final currentVersion = current['configVersion'];
      final defaultVersion = defaults['configVersion'];
      if (currentVersion is! int ||
          defaultVersion is! int ||
          currentVersion >= defaultVersion) {
        continue;
      }

      final merged = _addMissing(current, defaults);
      merged['configVersion'] = defaultVersion;
      if (kind == ConfigFileKind.mcp) {
        _addMissingServers(merged, defaults);
      }

      await backend.writeText(
        path,
        '${const JsonEncoder.withIndent('  ').convert(merged)}\n',
      );
      migrated.add(kind);
    }
    return migrated;
  }

  /// Copies keys of [defaults] that [current] lacks, recursing into maps.
  Map<String, dynamic> _addMissing(
    Map<String, dynamic> current,
    Map<String, dynamic> defaults,
  ) {
    final out = Map<String, dynamic>.from(current);
    defaults.forEach((key, value) {
      final existing = out[key];
      if (existing == null) {
        out[key] = value;
      } else if (existing is Map<String, dynamic> &&
          value is Map<String, dynamic>) {
        out[key] = _addMissing(existing, value);
      }
    });
    return out;
  }

  /// Appends default MCP servers the file does not already name.
  ///
  /// Matching is by name, so a user who renamed or deleted the built-in entry
  /// gets it back once, and a user who edited its URL keeps their edit.
  void _addMissingServers(
    Map<String, dynamic> merged,
    Map<String, dynamic> defaults,
  ) {
    final existing = merged['servers'];
    final fromDefaults = defaults['servers'];
    if (existing is! List || fromDefaults is! List) return;

    final names = existing
        .whereType<Map>()
        .map((s) => s['name'])
        .whereType<String>()
        .toSet();
    for (final server in fromDefaults.whereType<Map>()) {
      final name = server['name'];
      if (name is String && !names.contains(name)) {
        existing.add(server);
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
    await migrateDefaults(backend);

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
    // Any shipped language, not just 'en': the previous version only ever set
    // English, so changing app.language had no effect.
    if (lang is String && AppLocalizations.supportedCodes.contains(lang)) {
      ref.read(localeProvider.notifier).state = Locale(lang);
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

/// The `background` service switches from `config.json`.
///
/// `keepAlive` and `foregroundService` shipped as defaults that nothing read,
/// so the engine always ran a foreground service and always armed the watchdog
/// no matter what the config said.
class BackgroundPrefs {
  const BackgroundPrefs({this.keepAlive = true, this.foregroundService = true});

  /// Arm the watchdog and the WorkManager health check.
  final bool keepAlive;

  /// Run the engine inside a foreground service with its persistent
  /// notification. With this off the engine stops when Android reclaims the
  /// process, which is the trade the user is choosing.
  final bool foregroundService;

  factory BackgroundPrefs.fromConfig(Map<String, dynamic>? background) {
    final map = background ?? const <String, dynamic>{};
    return BackgroundPrefs(
      keepAlive: map['keepAlive'] as bool? ?? true,
      foregroundService: map['foregroundService'] as bool? ?? true,
    );
  }
}

/// `config.json` → `background`, as service switches.
final backgroundPrefsProvider = Provider<BackgroundPrefs>((ref) {
  final bundle = ref.watch(configControllerProvider).valueOrNull;
  final app =
      bundle?.lastGoodMaps[ConfigFileKind.config] ?? ConfigDefaults.appConfig();
  return BackgroundPrefs.fromConfig(
    (app['background'] as Map?)?.cast<String, dynamic>(),
  );
});

/// The `background` notification switches from `config.json`.
///
/// These keys shipped as defaults that nothing read, so the agent notified on
/// approval regardless of the setting and never notified on completion at all.
class NotificationPrefs {
  const NotificationPrefs({
    this.notifyOnDone = true,
    this.notifyOnApproval = true,
  });

  final bool notifyOnDone;
  final bool notifyOnApproval;

  factory NotificationPrefs.fromConfig(Map<String, dynamic>? background) {
    final map = background ?? const <String, dynamic>{};
    return NotificationPrefs(
      notifyOnDone: map['notifyOnDone'] as bool? ?? true,
      notifyOnApproval: map['notifyOnApproval'] as bool? ?? true,
    );
  }
}

/// `config.json` → `background`, as notification switches.
final notificationPrefsProvider = Provider<NotificationPrefs>((ref) {
  final bundle = ref.watch(configControllerProvider).valueOrNull;
  final app =
      bundle?.lastGoodMaps[ConfigFileKind.config] ?? ConfigDefaults.appConfig();
  return NotificationPrefs.fromConfig(
    (app['background'] as Map?)?.cast<String, dynamic>(),
  );
});

/// The `sync` section: GitHub automation switches.
class SyncPrefs {
  const SyncPrefs({
    this.autoPullOnOpen = false,
    this.autoPushOnFinish = false,
    this.deviceName = 'phone',
  });

  final bool autoPullOnOpen;
  final bool autoPushOnFinish;
  final String deviceName;

  factory SyncPrefs.fromConfig(Map<String, dynamic>? sync) {
    final map = sync ?? const <String, dynamic>{};
    return SyncPrefs(
      autoPullOnOpen: map['autoPullOnOpen'] as bool? ?? false,
      autoPushOnFinish: map['autoPushOnFinish'] as bool? ?? false,
      deviceName: map['deviceName'] as String? ?? 'phone',
    );
  }
}

/// `config.json` → `sync`.
final syncPrefsProvider = Provider<SyncPrefs>((ref) {
  final bundle = ref.watch(configControllerProvider).valueOrNull;
  final app =
      bundle?.lastGoodMaps[ConfigFileKind.config] ?? ConfigDefaults.appConfig();
  return SyncPrefs.fromConfig((app['sync'] as Map?)?.cast<String, dynamic>());
});

/// The `editor` section of `config.json`.
///
/// All four keys shipped as defaults that nothing read, so the editor used
/// fixed values and auto-save could not be turned off.
class EditorPrefs {
  const EditorPrefs({
    this.fontSize = 14,
    this.tabSize = 2,
    this.wordWrap = true,
    this.autoSave = true,
  });

  final double fontSize;
  final int tabSize;
  final bool wordWrap;
  final bool autoSave;

  factory EditorPrefs.fromConfig(Map<String, dynamic>? editor) {
    final map = editor ?? const <String, dynamic>{};
    final size = (map['fontSize'] as num?)?.toDouble() ?? 14;
    final tabs = (map['tabSize'] as num?)?.toInt() ?? 2;
    return EditorPrefs(
      // Clamped: a hand-edited config must not make the editor unusable.
      fontSize: size.clamp(8, 32).toDouble(),
      tabSize: tabs.clamp(1, 8),
      wordWrap: map['wordWrap'] as bool? ?? true,
      autoSave: map['autoSave'] as bool? ?? true,
    );
  }

  /// One indent level, for the editor's Tab key.
  String get indent => ' ' * tabSize;
}

/// `config.json` → `editor`.
final editorPrefsProvider = Provider<EditorPrefs>((ref) {
  final bundle = ref.watch(configControllerProvider).valueOrNull;
  final app =
      bundle?.lastGoodMaps[ConfigFileKind.config] ?? ConfigDefaults.appConfig();
  return EditorPrefs.fromConfig(
    (app['editor'] as Map?)?.cast<String, dynamic>(),
  );
});

/// `config.json` → `app.fontScale`, applied at the app root.
///
/// Shipped as a default that nothing read, so the setting could be changed
/// with no effect on text size anywhere.
final fontScaleProvider = Provider<double>((ref) {
  final bundle = ref.watch(configControllerProvider).valueOrNull;
  final app =
      bundle?.lastGoodMaps[ConfigFileKind.config] ?? ConfigDefaults.appConfig();
  final raw = ((app['app'] as Map?)?['fontScale'] as num?)?.toDouble() ?? 1.0;
  // Clamped: beyond this range the layout breaks rather than adapts.
  return raw.clamp(0.8, 1.6).toDouble();
});
