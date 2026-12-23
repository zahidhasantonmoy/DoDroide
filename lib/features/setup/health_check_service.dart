import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/security/secure_key_store.dart';
import '../../engine/engine_controller.dart';
import '../../engine/freellmapi_registry.dart';
import '../../engine/key_pool_store.dart';
import '../storage/storage_repository.dart';
import '../terminal/terminal_controller.dart';

enum HealthStatus { green, amber, red }

@immutable
class HealthCheckItem {
  const HealthCheckItem({
    required this.id,
    required this.title,
    required this.status,
    required this.detail,
    this.actionLabel,
  });

  final String id;
  final String title;
  final HealthStatus status;
  final String detail;
  final String? actionLabel;
}

@immutable
class HealthCheckReport {
  const HealthCheckReport({required this.items, required this.checkedAt});

  final List<HealthCheckItem> items;
  final DateTime checkedAt;

  int get redCount =>
      items.where((item) => item.status == HealthStatus.red).length;
  int get amberCount =>
      items.where((item) => item.status == HealthStatus.amber).length;
  int get greenCount =>
      items.where((item) => item.status == HealthStatus.green).length;
  bool get isAllGreen => redCount == 0 && amberCount == 0;
  int get issueCount => redCount + amberCount;
}

/// Runs the 6 core runtime & security probes for DoDroide.
class HealthCheckService {
  const HealthCheckService({
    required this.storageWriteOk,
    required this.freeSpaceBytes,
    required this.engineHealth,
    required this.enginePort,
    required this.hasRouterKey,
    required this.toolchainShell,
    required this.hasToolchainExtras,
    required this.ignoringBatteryOpt,
  });

  static const int minFreeBytes = 200 * 1024 * 1024; // 200 MB

  final bool storageWriteOk;
  final int freeSpaceBytes;
  final EngineHealth engineHealth;
  final int enginePort;
  final bool hasRouterKey;
  final String toolchainShell;
  final bool hasToolchainExtras;
  final bool ignoringBatteryOpt;

  HealthCheckReport evaluate() {
    final storageItem = HealthCheckItem(
      id: 'storage',
      title: 'Storage write test',
      status: storageWriteOk ? HealthStatus.green : HealthStatus.red,
      detail: storageWriteOk
          ? 'Read/write probe succeeded on active workspace.'
          : 'Unable to write probe file. Check SAF permission or storage.',
      actionLabel: storageWriteOk ? null : 'Enable',
    );

    final engineStatus = switch (engineHealth) {
      EngineHealth.healthy => HealthStatus.green,
      EngineHealth.starting || EngineHealth.restarting => HealthStatus.amber,
      EngineHealth.offline => HealthStatus.red,
    };
    final engineItem = HealthCheckItem(
      id: 'engine',
      title: 'Embedded engine',
      status: engineStatus,
      detail: '127.0.0.1:$enginePort — ${engineHealth.name}',
      actionLabel: engineStatus == HealthStatus.green ? null : 'Restart',
    );

    final keyItem = HealthCheckItem(
      id: 'router_key',
      title: 'Model router key',
      status: hasRouterKey ? HealthStatus.green : HealthStatus.amber,
      detail: hasRouterKey
          ? 'Unified key stored in Android Hardware Keystore.'
          : 'No API key found in Keystore. Add one in Models & keys.',
      actionLabel: hasRouterKey ? null : 'Enable',
    );

    final toolchainItem = HealthCheckItem(
      id: 'toolchain',
      title: 'Terminal toolchain',
      status: hasToolchainExtras ? HealthStatus.green : HealthStatus.amber,
      detail: hasToolchainExtras
          ? 'Bundled toolchain active ($toolchainShell).'
          : 'Using fallback shell ($toolchainShell).',
    );

    final batteryItem = HealthCheckItem(
      id: 'battery',
      title: 'Battery optimization',
      status: ignoringBatteryOpt ? HealthStatus.green : HealthStatus.amber,
      detail: ignoringBatteryOpt
          ? 'Unrestricted background execution allowed.'
          : 'Restricted by system battery saver. Exempt for reliable runs.',
      actionLabel: ignoringBatteryOpt ? null : 'Enable',
    );

    final freeMb = (freeSpaceBytes / (1024 * 1024)).round();
    final diskStatus = freeSpaceBytes <= 0
        ? HealthStatus.amber
        : (freeSpaceBytes >= minFreeBytes
              ? HealthStatus.green
              : HealthStatus.red);
    final diskItem = HealthCheckItem(
      id: 'disk',
      title: 'Free disk space',
      status: diskStatus,
      detail: freeSpaceBytes <= 0
          ? 'Free space unavailable on this platform.'
          : '$freeMb MB free (minimum 200 MB recommended).',
    );

    return HealthCheckReport(
      items: [
        storageItem,
        engineItem,
        keyItem,
        toolchainItem,
        batteryItem,
        diskItem,
      ],
      checkedAt: DateTime.now(),
    );
  }
}

class HealthCheckController extends AsyncNotifier<HealthCheckReport> {
  @override
  Future<HealthCheckReport> build() => runCheck();

  Future<HealthCheckReport> runCheck() async {
    final storageRepo = ref.read(storageRepositoryProvider);
    final storageState = await ref.read(storageControllerProvider.future);
    final backend = storageRepo.activeBackendFor(storageState);
    final writeOk = await storageRepo.runWriteTest(backend);
    final freeBytes = storageState.freeSpaceBytes;

    final engineState = ref.read(engineControllerProvider).valueOrNull;
    final engineHealth = engineState?.health ?? EngineHealth.offline;
    final enginePort = engineState?.port ?? 4096;

    final keyStore = ref.read(secureKeyStoreProvider);
    final unifiedKey = await keyStore.readSecret('unified');
    var hasKey = unifiedKey != null && unifiedKey.trim().isNotEmpty;
    if (!hasKey) {
      try {
        final pool = await ref.read(keyPoolControllerProvider.future);
        hasKey = pool.entries.any(
          (e) => e.enabled && e.role == PlatformRole.llm,
        );
      } catch (_) {}
    }

    final toolchain = await ref.read(ptyChannelProvider).getToolchainStatus();
    final hasExtras =
        toolchain.hasBash ||
        toolchain.hasGit ||
        toolchain.hasPython ||
        toolchain.hasNode ||
        toolchain.hasBusybox;

    final ignoringBattery = await ref
        .read(backgroundChannelProvider)
        .isIgnoringBatteryOptimizations();

    final report = HealthCheckService(
      storageWriteOk: writeOk,
      freeSpaceBytes: freeBytes,
      engineHealth: engineHealth,
      enginePort: enginePort,
      hasRouterKey: hasKey,
      toolchainShell: toolchain.shell,
      hasToolchainExtras: hasExtras,
      ignoringBatteryOpt: ignoringBattery,
    ).evaluate();

    state = AsyncData(report);
    return report;
  }
}

final healthCheckControllerProvider =
    AsyncNotifierProvider<HealthCheckController, HealthCheckReport>(
      HealthCheckController.new,
    );
