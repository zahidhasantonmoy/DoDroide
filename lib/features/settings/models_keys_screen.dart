import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/security/secure_key_store.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../config/config_models.dart';
import '../config/config_repository.dart';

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
}
