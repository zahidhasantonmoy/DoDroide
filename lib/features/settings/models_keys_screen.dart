import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/security/secure_key_store.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/freellmapi_registry.dart';
import '../../engine/key_pool_store.dart';
import '../config/config_models.dart';
import '../config/config_repository.dart';
import 'freellmapi_import_sheet.dart';
import 'router_v2_section.dart';

class ModelsKeysScreen extends ConsumerStatefulWidget {
  const ModelsKeysScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<ModelsKeysScreen> createState() => _ModelsKeysScreenState();
}

class _ModelsKeysScreenState extends ConsumerState<ModelsKeysScreen> {
  final _baseUrlCtrl = TextEditingController();
  final _apiKeyCtrl = TextEditingController();
  final _defaultModelCtrl = TextEditingController();
  final _planningModelCtrl = TextEditingController();
  final _cooldownCtrl = TextEditingController();
  late final FlagSecureController _flagSecure;
  bool _obscureKey = true;
  bool _loaded = false;
  String? _status;
  String _poolFilter = 'all'; // all | llm | search | utility

  @override
  void initState() {
    super.initState();
    // Security: block screenshots and Recents thumbnail leaks while viewing API keys.
    _flagSecure = ref.read(flagSecureControllerProvider);
    _flagSecure.setEnabled(true);
  }

  @override
  void dispose() {
    _flagSecure.setEnabled(false);
    _baseUrlCtrl.dispose();
    _apiKeyCtrl.dispose();
    _defaultModelCtrl.dispose();
    _planningModelCtrl.dispose();
    _cooldownCtrl.dispose();
    super.dispose();
  }

  Future<void> _hydrate(ConfigBundleState bundle) async {
    if (_loaded) return;
    _loaded = true;
    final router =
        bundle.lastGoodMaps[ConfigFileKind.router] ??
        ConfigDefaults.routerConfig();
    _baseUrlCtrl.text =
        (router['baseUrl'] as String?) ?? 'https://api.openai.com/v1';
    final providers = (router['providers'] as List?) ?? const [];
    _defaultModelCtrl.text = providers.isNotEmpty
        ? (((providers.first as Map)['model'] as String?) ?? 'auto')
        : 'auto';
    _planningModelCtrl.text = (router['planningModel'] as String?) ?? 'auto';
    final limits = (router['limits'] as Map?) ?? const {};
    _cooldownCtrl.text = ((limits['cooldownOnRateLimitSec'] as int?) ?? 60)
        .toString();

    final key = await ref.read(secureKeyStoreProvider).readSecret('unified');
    if (mounted && key != null) {
      _apiKeyCtrl.text = key;
    }
  }

  Future<void> _save() async {
    final key = _apiKeyCtrl.text.trim();
    if (key.isNotEmpty) {
      await ref.read(secureKeyStoreProvider).writeSecret('unified', key);
    }

    final cooldown = int.tryParse(_cooldownCtrl.text.trim()) ?? 60;
    final model = _defaultModelCtrl.text.trim().isEmpty
        ? 'auto'
        : _defaultModelCtrl.text.trim();
    final planning = _planningModelCtrl.text.trim().isEmpty
        ? model
        : _planningModelCtrl.text.trim();
    final updated = {
      'configVersion': 1,
      'baseUrl': _baseUrlCtrl.text.trim(),
      'unifiedKeyRef': 'app-secure-store:unified',
      'providers': [
        {'name': 'provider-a', 'model': model, 'status': 'active'},
        {'name': 'provider-b', 'model': planning, 'status': 'backup'},
      ],
      'fallbackOrder': ['provider-a', 'provider-b'],
      'planningModel': planning,
      'limits': {'maxRetries': 3, 'cooldownOnRateLimitSec': cooldown},
    };

    final res = await ref
        .read(configControllerProvider.notifier)
        .saveConfigFile(
          ConfigFileKind.router,
          const JsonEncoder.withIndent('  ').convert(updated),
        );
    if (!mounted) return;
    setState(
      () => _status = res.isValid
          ? 'Saved securely to Keystore & router.json'
          : 'Validation error',
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final bundleAsync = ref.watch(configControllerProvider);

    return bundleAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: CadenceStateCard(
          title: 'Error',
          description: err.toString(),
          badgeTone: CadenceChipTone.error,
        ),
      ),
      data: (bundle) {
        _hydrate(bundle);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                if (!widget.embedded) ...[
                  IconButton(
                    tooltip: 'Back',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/settings');
                      }
                    },
                    icon: Icon(Icons.arrow_back, color: c.onSurface),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    'Models & API keys',
                    style: CadenceTypography.headlineMd.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                ),
                const CadenceStatusChip(
                  label: 'FLAG_SECURE',
                  icon: Icons.security,
                  tone: CadenceChipTone.success,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Keys are encrypted inside Android Hardware Keystore. router.json stores only app-secure-store:unified.',
              style: CadenceTypography.bodySm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            _buildKeyPoolSection(context),
            const SizedBox(height: 16),
            const RouterV2Section(),
            const SizedBox(height: 16),
            Text(
              'Manual Unified Fallback Key',
              style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _baseUrlCtrl,
              style: CadenceTypography.monoMd.copyWith(color: c.onSurface),
              decoration: const InputDecoration(
                labelText: 'Router base URL (OpenAI-compatible)',
                hintText: 'https://api.openai.com/v1',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _apiKeyCtrl,
              obscureText: _obscureKey,
              style: CadenceTypography.monoMd.copyWith(color: c.onSurface),
              decoration: InputDecoration(
                labelText: 'Unified API key',
                hintText: 'sk-…',
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _obscureKey = !_obscureKey),
                  icon: Icon(
                    _obscureKey
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _defaultModelCtrl,
              style: CadenceTypography.monoMd.copyWith(color: c.onSurface),
              decoration: const InputDecoration(
                labelText: 'Default model',
                hintText: 'auto',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _planningModelCtrl,
              style: CadenceTypography.monoMd.copyWith(color: c.onSurface),
              decoration: const InputDecoration(
                labelText: 'Planning / fallback model',
                hintText: 'auto',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _cooldownCtrl,
              keyboardType: TextInputType.number,
              style: CadenceTypography.monoMd.copyWith(color: c.onSurface),
              decoration: const InputDecoration(
                labelText: '429 Cooldown (seconds)',
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                CadenceButton(
                  label: 'Save securely',
                  icon: Icons.save_outlined,
                  onPressed: _save,
                ),
                if (_status != null)
                  Text(
                    _status!,
                    style: CadenceTypography.monoSm.copyWith(color: c.success),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildKeyPoolSection(BuildContext context) {
    final c = context.cadence;
    final poolAsync = ref.watch(keyPoolControllerProvider);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceContainer,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'FreeLLMAPI Key Pool',
            style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
          ),
          const SizedBox(height: 4),
          Text(
            'Import freellmapi-keys.json for automatic never-stop failover across free-tier LLM and web-search providers.',
            style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              CadenceButton(
                label: 'Import JSON',
                icon: Icons.upload_file,
                onPressed: () async {
                  final summary = await FreeLlmApiImportSheet.show(context);
                  if (summary != null && mounted) {
                    setState(
                      () => _status =
                          'Imported ${summary.addedCount} keys '
                          '(${summary.llmCount} LLM · ${summary.searchCount} Search · ${summary.utilityCount} Utility)',
                    );
                  }
                },
              ),
              CadenceButton(
                label: 'Test & sync models',
                icon: Icons.sync,
                variant: CadenceButtonVariant.secondary,
                onPressed: poolAsync.valueOrNull?.isBusy == true
                    ? null
                    : () async {
                        final ok = await ref
                            .read(keyPoolControllerProvider.notifier)
                            .testAndSyncModels();
                        if (mounted) {
                          setState(
                            () => _status = '$ok LLM provider(s) responded OK.',
                          );
                        }
                      },
              ),
            ],
          ),
          const SizedBox(height: 10),
          poolAsync.when(
            loading: () => Text(
              'Loading key pool…',
              style: CadenceTypography.bodySm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
            error: (e, _) => Text('Pool error: $e'),
            data: (pool) {
              final filtered = pool.entries.where((e) {
                if (_poolFilter == 'all') return true;
                return e.role.name == _poolFilter;
              }).toList();

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final (id, label) in [
                        ('all', 'All (${pool.entries.length})'),
                        ('llm', 'LLM (${pool.llmCount})'),
                        ('search', 'Search (${pool.searchCount})'),
                        ('utility', 'Utility (${pool.utilityCount})'),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: _poolFilter == id,
                          onSelected: (_) => setState(() => _poolFilter = id),
                        ),
                    ],
                  ),
                  if (pool.isBusy) ...[
                    const SizedBox(height: 8),
                    const LinearProgressIndicator(),
                  ],
                  const SizedBox(height: 8),
                  if (filtered.isEmpty)
                    Text(
                      'No keys in this category yet. Tap "Import JSON" to upload or paste freellmapi-keys.json.',
                      style: CadenceTypography.bodySm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    )
                  else
                    for (final entry in filtered)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(
                            CadenceSpacing.radiusSm,
                          ),
                          onTap: () => _showEditEntryDialog(context, entry),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: c.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(
                                CadenceSpacing.radiusSm,
                              ),
                              border: Border.all(color: c.outlineVariant),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        entry.spec.displayName,
                                        style: CadenceTypography.titleMd
                                            .copyWith(color: c.onSurface),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        '${entry.platform} · ${entry.effectiveModel}',
                                        style: CadenceTypography.monoSm
                                            .copyWith(
                                              color: c.onSurfaceVariant,
                                            ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                CadenceStatusChip(
                                  label: switch (entry.lastStatus) {
                                    KeyHealthStatus.ready => 'Ready',
                                    KeyHealthStatus.cooldown => 'Cooldown',
                                    KeyHealthStatus.authError => 'Auth Err',
                                    KeyHealthStatus.error => 'Err',
                                    KeyHealthStatus.disabled => 'Off',
                                  },
                                  tone: switch (entry.lastStatus) {
                                    KeyHealthStatus.ready =>
                                      CadenceChipTone.success,
                                    KeyHealthStatus.cooldown =>
                                      CadenceChipTone.warning,
                                    KeyHealthStatus.authError ||
                                    KeyHealthStatus.error =>
                                      CadenceChipTone.error,
                                    KeyHealthStatus.disabled =>
                                      CadenceChipTone.neutral,
                                  },
                                ),
                                if (entry.role == PlatformRole.llm)
                                  IconButton(
                                    tooltip: 'Pin as primary',
                                    constraints: const BoxConstraints(
                                      minWidth: 36,
                                      minHeight: 36,
                                    ),
                                    onPressed: () => ref
                                        .read(
                                          keyPoolControllerProvider.notifier,
                                        )
                                        .pinToTop(entry.id),
                                    icon: Icon(
                                      entry.pinnedPriority > 0
                                          ? Icons.push_pin
                                          : Icons.push_pin_outlined,
                                      size: 18,
                                      color: entry.pinnedPriority > 0
                                          ? c.primary
                                          : c.onSurfaceVariant,
                                    ),
                                  ),
                                Switch(
                                  value: entry.enabled,
                                  onChanged: (_) => ref
                                      .read(keyPoolControllerProvider.notifier)
                                      .toggleEnabled(entry.id),
                                ),
                                IconButton(
                                  tooltip: 'Remove key',
                                  constraints: const BoxConstraints(
                                    minWidth: 36,
                                    minHeight: 36,
                                  ),
                                  onPressed: () => ref
                                      .read(keyPoolControllerProvider.notifier)
                                      .removeEntry(entry.id),
                                  icon: Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                    color: c.error,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _showEditEntryDialog(
    BuildContext context,
    KeyPoolEntry entry,
  ) async {
    final baseCtrl = TextEditingController(text: entry.effectiveBaseUrl);
    final modelCtrl = TextEditingController(text: entry.effectiveModel);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(entry.spec.displayName),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Platform: ${entry.platform} · Status: ${entry.lastStatus.name}',
                style: CadenceTypography.monoSm,
              ),
              if (entry.lastError != null && entry.lastError!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'Last error: ${entry.lastError}',
                  style: CadenceTypography.monoSm.copyWith(
                    color: Theme.of(ctx).colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: baseCtrl,
                decoration: const InputDecoration(labelText: 'Base URL'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: modelCtrl,
                decoration: const InputDecoration(labelText: 'Model ID'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true && mounted) {
      await ref
          .read(keyPoolControllerProvider.notifier)
          .updateOverrides(
            entry.id,
            baseUrl: baseCtrl.text.trim(),
            model: modelCtrl.text.trim(),
          );
    }
    baseCtrl.dispose();
    modelCtrl.dispose();
  }
}
