import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_alert_center.dart';
import '../../platform/saf_channel.dart';
import 'fast_mode_sync.dart';
import 'storage_backend.dart';
import 'storage_models.dart';
import 'storage_tree_initializer.dart';

/// Unified Storage Repository — single access point for all file operations.
class StorageRepository {
  StorageRepository({required this.safChannel});

  final SafChannel safChannel;

  Future<String> resolveFastModeRoot() async {
    try {
      final base =
          await getExternalStorageDirectory() ??
          await getApplicationSupportDirectory();
      return p.join(base.path, 'DoDroide');
    } catch (_) {
      return p.join(Directory.systemTemp.path, 'DoDroide');
    }
  }

  Future<File> _metaFile() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'DoDroide', 'meta'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, 'storage.json'));
  }

  Future<StorageSettingsState> loadSettings() async {
    final fastRoot = await resolveFastModeRoot();
    try {
      final file = await _metaFile();
      if (await file.exists()) {
        final decoded =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        final loaded = StorageSettingsState.fromJson(decoded, fastRoot);
        final hasPerm = loaded.safRootUri != null
            ? await safChannel.hasPersistedPermission(loaded.safRootUri!)
            : false;
        final freeBytes = await safChannel.getFreeSpaceBytes(path: fastRoot);
        return loaded.copyWith(
          safPermissionGranted: hasPerm,
          freeSpaceBytes: freeBytes,
        );
      }
    } catch (_) {}

    final freeBytes = await safChannel.getFreeSpaceBytes(path: fastRoot);
    return StorageSettingsState(
      mode: StorageMode.fastMode,
      fastModeRootPath: fastRoot,
      freeSpaceBytes: freeBytes,
    );
  }

  Future<void> saveSettings(StorageSettingsState settings) async {
    try {
      final file = await _metaFile();
      await file.writeAsString(jsonEncode(settings.toJson()), flush: true);
    } catch (_) {}
  }

  StorageBackend activeBackendFor(StorageSettingsState settings) {
    if (settings.mode == StorageMode.saf &&
        settings.safRootUri != null &&
        settings.safPermissionGranted) {
      return SafStorageBackend(
        treeUri: settings.safRootUri!,
        safChannel: safChannel,
      );
    }
    return LocalFsStorageBackend(
      rootPath: settings.fastModeRootPath,
      safChannel: safChannel,
    );
  }

  StorageBackend fastModeBackendFor(StorageSettingsState settings) {
    return LocalFsStorageBackend(
      rootPath: settings.fastModeRootPath,
      safChannel: safChannel,
    );
  }

  StorageBackend? safBackendFor(StorageSettingsState settings) {
    if (settings.safRootUri == null) return null;
    return SafStorageBackend(
      treeUri: settings.safRootUri!,
      safChannel: safChannel,
    );
  }

  Future<bool> runWriteTest(StorageBackend backend) async {
    const probePath = 'app/cache/.write_probe';
    try {
      await backend.writeText(probePath, 'dodroide-ok');
      final read = await backend.readText(probePath);
      await backend.deletePath(probePath);
      return read == 'dodroide-ok';
    } catch (_) {
      return false;
    }
  }
}

final safChannelProvider = Provider<SafChannel>((ref) => const SafChannel());

final storageRepositoryProvider = Provider<StorageRepository>((ref) {
  return StorageRepository(safChannel: ref.watch(safChannelProvider));
});

class StorageController extends AsyncNotifier<StorageSettingsState> {
  @override
  Future<StorageSettingsState> build() async {
    final repo = ref.read(storageRepositoryProvider);
    final settings = await repo.loadSettings();
    final backend = repo.activeBackendFor(settings);
    await StorageTreeInitializer.initializeRootTree(backend);

    if (settings.isLowDisk) {
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.storage,
            severity: ErrorSeverity.warning,
            title: 'Low storage space',
            message:
                'Less than 200 MB free (${settings.freeSpaceLabel}). Clear cache before big builds.',
            code: 'LOW_DISK',
          );
    }
    if (settings.mode == StorageMode.saf && !settings.safPermissionGranted) {
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.storage,
            severity: ErrorSeverity.error,
            title: 'SAF permission missing',
            message:
                'Access to the DoDroide folder was revoked. Re-grant folder access in Storage Status.',
            code: 'SAF_REVOKED',
          );
    }
    return settings;
  }

  Future<void> grantSafRoot() async {
    final current = state.valueOrNull;
    if (current == null) return;
    final repo = ref.read(storageRepositoryProvider);
    try {
      final pick = await repo.safChannel.pickDirectory(allowRoot: true);
      final safBackend = SafStorageBackend(
        treeUri: pick.uri,
        safChannel: repo.safChannel,
      );
      await StorageTreeInitializer.initializeRootTree(safBackend);
      final ok = await repo.runWriteTest(safBackend);
      final updated = current.copyWith(
        mode: StorageMode.saf,
        safRootUri: pick.uri,
        safDisplayName: pick.displayName,
        safPermissionGranted: true,
        lastWriteTestOk: ok,
      );
      await repo.saveSettings(updated);
      state = AsyncData(updated);
    } on SafException catch (e) {
      if (e.code == 'SAF_CANCELLED') return;
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.storage,
            severity: ErrorSeverity.error,
            title: 'Folder access failed',
            message: e.message,
            code: e.code,
          );
    }
  }

  Future<void> setFastMode(bool enabled) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final repo = ref.read(storageRepositoryProvider);
    final nextMode = enabled ? StorageMode.fastMode : StorageMode.saf;
    if (!enabled &&
        (current.safRootUri == null || !current.safPermissionGranted)) {
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.storage,
            severity: ErrorSeverity.warning,
            title: 'SAF folder not granted',
            message:
                'Select a DoDroide folder first before switching back to SAF mode.',
          );
      return;
    }

    state = AsyncData(current.copyWith(isBusy: true));
    final safBackend = repo.safBackendFor(current);
    final fastBackend = repo.fastModeBackendFor(current);
    await StorageTreeInitializer.initializeRootTree(fastBackend);

    if (safBackend != null && current.safPermissionGranted) {
      final source = enabled ? safBackend : fastBackend;
      final dest = enabled ? fastBackend : safBackend;
      await for (final progress in FastModeSync.syncDirectory(
        source: source,
        destination: dest,
      )) {
        state = AsyncData(
          current.copyWith(
            isBusy: !progress.isComplete,
            migrationProgress: progress,
          ),
        );
      }
    }

    final updated = current.copyWith(
      mode: nextMode,
      isBusy: false,
      clearMigration: true,
      lastSyncAt: DateTime.now(),
    );
    await repo.saveSettings(updated);
    state = AsyncData(updated);
  }

  Future<void> syncFastModeToSaf() async {
    final current = state.valueOrNull;
    if (current == null) return;
    final repo = ref.read(storageRepositoryProvider);
    final safBackend = repo.safBackendFor(current);
    if (safBackend == null || !current.safPermissionGranted) {
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.storage,
            severity: ErrorSeverity.warning,
            title: 'SAF folder required',
            message: 'Grant access to your DoDroide SAF folder before syncing.',
          );
      return;
    }
    final fastBackend = repo.fastModeBackendFor(current);
    state = AsyncData(current.copyWith(isBusy: true));
    try {
      await for (final progress in FastModeSync.syncDirectory(
        source: fastBackend,
        destination: safBackend,
      )) {
        state = AsyncData(
          current.copyWith(
            isBusy: !progress.isComplete,
            migrationProgress: progress,
          ),
        );
      }
      final updated = current.copyWith(
        isBusy: false,
        clearMigration: true,
        lastSyncAt: DateTime.now(),
      );
      await repo.saveSettings(updated);
      state = AsyncData(updated);
    } catch (e, st) {
      state = AsyncData(current.copyWith(isBusy: false, clearMigration: true));
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.storage,
            severity: ErrorSeverity.error,
            title: 'Sync failed',
            message: e.toString(),
            technicalDetails: st.toString(),
          );
    }
  }

  Future<bool> runWriteTest() async {
    final current = state.valueOrNull;
    if (current == null) return false;
    final repo = ref.read(storageRepositoryProvider);
    final ok = await repo.runWriteTest(repo.activeBackendFor(current));
    state = AsyncData(current.copyWith(lastWriteTestOk: ok));
    if (!ok) {
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.storage,
            severity: ErrorSeverity.error,
            title: 'Storage not writable',
            message:
                'Write/delete probe failed for ${current.activeDisplayPath}.',
            code: 'EACCES',
          );
    }
    return ok;
  }
}

final storageControllerProvider =
    AsyncNotifierProvider<StorageController, StorageSettingsState>(
      StorageController.new,
    );
