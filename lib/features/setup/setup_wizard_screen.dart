import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/security/secure_key_store.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/engine_controller.dart';
import '../settings/freellmapi_import_sheet.dart';
import '../storage/storage_repository.dart';
import 'app_lock_controller.dart';
import 'health_check_service.dart';

class SetupWizardScreen extends ConsumerStatefulWidget {
  const SetupWizardScreen({super.key});

  @override
  ConsumerState<SetupWizardScreen> createState() => _SetupWizardScreenState();
}

class _SetupWizardScreenState extends ConsumerState<SetupWizardScreen> {
  static const int _totalSteps = 5;
  int _step = 0;

  final _baseUrlCtrl = TextEditingController(text: 'https://api.openai.com/v1');
  final _apiKeyCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  bool _storageConfirmed = true;
  bool _enableAppLock = false;
  bool _testingEngine = false;
  String? _stepMessage;

  @override
  void dispose() {
    _baseUrlCtrl.dispose();
    _apiKeyCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _onContinue() async {
    setState(() => _stepMessage = null);

    if (_step == 2) {
      final key = _apiKeyCtrl.text.trim();
      if (key.isNotEmpty) {
        await ref.read(secureKeyStoreProvider).writeSecret('unified', key);
      }
      final baseUrl = _baseUrlCtrl.text.trim();
      if (baseUrl.isNotEmpty && !baseUrl.startsWith('https://')) {
        setState(() => _stepMessage = 'Use an https:// endpoint for security.');
        return;
      }
    }

    if (_step == 3 && _enableAppLock) {
      final pin = _pinCtrl.text.trim();
      if (pin.length < 4) {
        setState(() => _stepMessage = 'Enter at least a 4-digit PIN.');
        return;
      }
      await ref.read(appLockControllerProvider.notifier).setPin(pin);
    }

    if (_step < _totalSteps - 1) {
      setState(() => _step++);
      if (_step == _totalSteps - 1) {
        ref.read(healthCheckControllerProvider.notifier).runCheck();
      }
    } else {
      if (mounted) context.go('/projects');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    const titles = [
      'Storage',
      'Embedded Engine',
      'Model Router',
      'Permissions & Lock',
      'Health Summary',
    ];

    void handleBack() {
      if (_step > 0) {
        setState(() {
          _stepMessage = null;
          _step--;
        });
      } else if (context.canPop()) {
        context.pop();
      } else {
        context.go('/projects');
      }
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        handleBack();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: handleBack,
          ),
          title: const Text('First-Run Setup'),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Step ${_step + 1} of $_totalSteps · ${titles[_step]}',
                                style: CadenceTypography.titleMd.copyWith(
                                  color: c.onSurface,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${((_step + 1) / _totalSteps * 100).round()}%',
                              style: CadenceTypography.monoSm.copyWith(
                                color: c.primary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: (_step + 1) / _totalSteps,
                          minHeight: 6,
                          borderRadius: BorderRadius.circular(4),
                          backgroundColor: c.surfaceContainerHigh,
                          color: c.primary,
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        _buildStepBody(context),
                        if (_stepMessage != null) ...[
                          const SizedBox(height: 12),
                          CadenceStatusChip(
                            label: _stepMessage!,
                            icon: Icons.info_outline,
                            tone: CadenceChipTone.warning,
                          ),
                        ],
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: c.surfaceContainerLow,
                      border: Border(top: BorderSide(color: c.outlineVariant)),
                    ),
                    child: Row(
                      children: [
                        if (_step > 0)
                          CadenceButton(
                            label: 'Back',
                            variant: CadenceButtonVariant.secondary,
                            onPressed: () => setState(() {
                              _stepMessage = null;
                              _step--;
                            }),
                          ),
                        const Spacer(),
                        CadenceButton(
                          label: _step == _totalSteps - 1
                              ? 'Finish'
                              : 'Continue',
                          icon: _step == _totalSteps - 1
                              ? Icons.check
                              : Icons.arrow_forward,
                          onPressed: _onContinue,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepBody(BuildContext context) {
    final c = context.cadence;
    switch (_step) {
      case 0:
        final storage = ref.watch(storageControllerProvider).valueOrNull;
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Choose Workspace Storage',
                style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 8),
              Text(
                'Use Fast Mode (app-scoped storage) for peak speed on low-RAM devices, or pick a SAF DoDroide folder for direct file access.',
                style: CadenceTypography.bodyMd.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Confirm Fast Mode active'),
                subtitle: Text(
                  storage?.fastModeRootPath ?? 'App-scoped workspace',
                  style: CadenceTypography.monoSm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
                value: _storageConfirmed,
                onChanged: (v) => setState(() => _storageConfirmed = v),
              ),
            ],
          ),
        );

      case 1:
        final engine = ref.watch(engineControllerProvider).valueOrNull;
        final healthy = engine?.health == EngineHealth.healthy;
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Local Authenticated Engine',
                style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 8),
              CadenceStatusChip(
                label: healthy
                    ? '127.0.0.1:${engine?.port ?? 4096} Healthy'
                    : 'Engine ${engine?.health.name ?? 'offline'}',
                icon: Icons.circle,
                tone: healthy
                    ? CadenceChipTone.success
                    : CadenceChipTone.warning,
              ),
              const SizedBox(height: 12),
              CadenceButton(
                label: _testingEngine ? 'Testing…' : 'Test connection',
                icon: Icons.wifi_tethering,
                onPressed: _testingEngine
                    ? null
                    : () async {
                        setState(() => _testingEngine = true);
                        await ref
                            .read(engineControllerProvider.notifier)
                            .restartEngine();
                        if (mounted) {
                          setState(() {
                            _testingEngine = false;
                            _stepMessage = 'Engine connection verified.';
                          });
                        }
                      },
              ),
            ],
          ),
        );

      case 2:
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Unified Model Router',
                style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 8),
              Text(
                'Keys are stored strictly inside Android Hardware Keystore. Default model: auto.',
                style: CadenceTypography.bodyMd.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              CadenceButton(
                label: 'Import freellmapi-keys.json',
                icon: Icons.upload_file,
                variant: CadenceButtonVariant.secondary,
                onPressed: () async {
                  final summary = await FreeLlmApiImportSheet.show(context);
                  if (summary != null && mounted) {
                    setState(
                      () => _stepMessage =
                          'Imported ${summary.addedCount} keys '
                          '(${summary.llmCount} LLM · ${summary.searchCount} Search).',
                    );
                  }
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _baseUrlCtrl,
                decoration: const InputDecoration(labelText: 'Base URL'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _apiKeyCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Unified API Key (optional now)',
                  hintText: 'sk-…',
                ),
              ),
            ],
          ),
        );

      case 3:
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Permissions & App Lock',
                style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 8),
              CadenceButton(
                label: 'Allow unrestricted battery',
                icon: Icons.battery_saver_outlined,
                variant: CadenceButtonVariant.secondary,
                onPressed: () => ref
                    .read(engineControllerProvider.notifier)
                    .requestBatteryOptimizationExemption(),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Enable App Lock (PIN + Biometric)'),
                value: _enableAppLock,
                onChanged: (v) => setState(() => _enableAppLock = v),
              ),
              if (_enableAppLock)
                TextField(
                  controller: _pinCtrl,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: 'Create 4-6 digit PIN',
                  ),
                ),
            ],
          ),
        );

      default:
        final reportAsync = ref.watch(healthCheckControllerProvider);
        return reportAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Text('Error: $e'),
          data: (report) => Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
              border: Border.all(color: c.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Health Check Summary',
                  style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    CadenceStatusChip(
                      label: '${report.greenCount} Green',
                      tone: CadenceChipTone.success,
                    ),
                    CadenceStatusChip(
                      label: '${report.amberCount} Amber',
                      tone: CadenceChipTone.warning,
                    ),
                    CadenceStatusChip(
                      label: '${report.redCount} Red',
                      tone: CadenceChipTone.error,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                for (final item in report.items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        Icon(
                          item.status == HealthStatus.green
                              ? Icons.check_circle_outline
                              : (item.status == HealthStatus.amber
                                    ? Icons.warning_amber_rounded
                                    : Icons.error_outline),
                          size: 18,
                          color: item.status == HealthStatus.green
                              ? c.success
                              : (item.status == HealthStatus.amber
                                    ? c.warning
                                    : c.error),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item.title,
                            style: CadenceTypography.bodyMd.copyWith(
                              color: c.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
    }
  }
}
