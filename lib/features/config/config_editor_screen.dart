import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/security/secure_key_store.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import 'config_models.dart';
import 'config_repository.dart';
import 'config_validator.dart';

class ConfigEditorScreen extends ConsumerStatefulWidget {
  const ConfigEditorScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<ConfigEditorScreen> createState() => _ConfigEditorScreenState();
}

class _ConfigEditorScreenState extends ConsumerState<ConfigEditorScreen> {
  ConfigFileKind _selectedKind = ConfigFileKind.config;
  ConfigLayer _selectedLayer = ConfigLayer.app;
  final _editorCtrl = TextEditingController();
  ConfigValidationResult? _validation;
  String? _statusMessage;
  bool _isSaving = false;
  bool _dirty = false;

  @override
  void dispose() {
    _editorCtrl.dispose();
    super.dispose();
  }

  void _loadTextFromBundle(ConfigBundleState bundle, {bool force = false}) {
    if (_dirty && !force) return;
    final text = _selectedLayer == ConfigLayer.systemDefault
        ? _selectedKind.defaultJson()
        : (bundle.rawFiles[_selectedKind] ?? _selectedKind.defaultJson());
    if (_editorCtrl.text != text) {
      _editorCtrl.text = text;
    }
    _validation = ConfigValidator.validate(_selectedKind, text);
  }

  void _selectFile(ConfigFileKind kind, ConfigBundleState bundle) {
    setState(() {
      _selectedKind = kind;
      if (kind == ConfigFileKind.project) {
        _selectedLayer = ConfigLayer.project;
      } else if (_selectedLayer == ConfigLayer.project) {
        _selectedLayer = ConfigLayer.app;
      }
      _dirty = false;
      _statusMessage = null;
      _loadTextFromBundle(bundle, force: true);
    });
  }

  void _validateNow() {
    setState(() {
      _validation = ConfigValidator.validate(_selectedKind, _editorCtrl.text);
      _statusMessage = _validation!.isValid
          ? 'Schema valid'
          : '${_validation!.errorCount} error(s) found';
    });
  }

  void _formatNow() {
    try {
      final pretty = ref
          .read(configRepositoryProvider)
          .formatPretty(_editorCtrl.text);
      setState(() {
        _editorCtrl.text = pretty;
        _dirty = true;
        _validation = ConfigValidator.validate(_selectedKind, pretty);
        _statusMessage = 'Formatted';
      });
    } catch (_) {
      _validateNow();
    }
  }

  Future<void> _moveSecretToKeystore(ConfigDiagnostic diagnostic) async {
    final field = diagnostic.secretFieldKey;
    final value = diagnostic.secretValue;
    if (field == null || value == null) return;

    final store = ref.read(secureKeyStoreProvider);
    final keyId = field == 'unifiedKeyRef' ? 'unified' : field.toLowerCase();
    await store.writeSecret(keyId, value);
    final refToken = store.makeReference(keyId);

    try {
      final decoded = jsonDecode(_editorCtrl.text) as Map<String, dynamic>;
      _replaceKeyDeep(decoded, field, refToken);
      final updated = const JsonEncoder.withIndent('  ').convert(decoded);
      setState(() {
        _editorCtrl.text = updated;
        _dirty = true;
        _validation = ConfigValidator.validate(_selectedKind, updated);
        _statusMessage = 'Secret moved to Android Keystore ($refToken)';
      });
    } catch (_) {}
  }

  void _replaceKeyDeep(
    Map<String, dynamic> map,
    String key,
    String replacement,
  ) {
    if (map.containsKey(key) && map[key] is String) {
      map[key] = replacement;
    }
    for (final v in map.values) {
      if (v is Map<String, dynamic>) {
        _replaceKeyDeep(v, key, replacement);
      }
    }
  }

  Future<void> _saveAndReload() async {
    if (_selectedLayer == ConfigLayer.systemDefault) return;
    final result = ConfigValidator.validate(_selectedKind, _editorCtrl.text);
    setState(() {
      _validation = result;
    });
    if (!result.isValid) {
      setState(() => _statusMessage = 'Fix syntax/schema errors before saving');
      return;
    }
    setState(() => _isSaving = true);
    final saved = await ref
        .read(configControllerProvider.notifier)
        .saveConfigFile(_selectedKind, _editorCtrl.text);
    if (!mounted) return;
    setState(() {
      _isSaving = false;
      _dirty = false;
      _validation = saved;
      _statusMessage = saved.isValid ? 'Saved & reloaded' : 'Save failed';
    });
  }

  Future<void> _resetToDefault() async {
    setState(() => _isSaving = true);
    await ref
        .read(configControllerProvider.notifier)
        .resetToDefault(_selectedKind);
    if (!mounted) return;
    final bundle = ref.read(configControllerProvider).valueOrNull;
    setState(() {
      _isSaving = false;
      _dirty = false;
      if (bundle != null) {
        _loadTextFromBundle(bundle, force: true);
      }
      _statusMessage = 'Reset to default';
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final isWide = MediaQuery.sizeOf(context).width >= 900;
    final bundleAsync = ref.watch(configControllerProvider);

    return bundleAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: CadenceStateCard(
          title: 'Config load error',
          description: err.toString(),
          badgeLabel: 'Error',
          badgeTone: CadenceChipTone.error,
          icon: Icons.data_object,
        ),
      ),
      data: (bundle) {
        if (_editorCtrl.text.isEmpty && !_dirty) {
          _loadTextFromBundle(bundle, force: true);
        }
        final validation =
            _validation ??
            ConfigValidator.validate(_selectedKind, _editorCtrl.text);
        final secretDiag = validation.diagnostics
            .where((d) => d.isPlaintextSecret)
            .firstOrNull;
        final isReadOnly = _selectedLayer == ConfigLayer.systemDefault;

        final fileList = _buildFileList(context, bundle, isWide);
        final editorPane = _buildEditorPane(
          context,
          l10n,
          validation,
          secretDiag,
          isReadOnly,
        );

        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!widget.embedded) ...[
                        IconButton(
                          tooltip: 'Back',
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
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
                      Flexible(
                        child: Text(
                          l10n.t('configEditorTitle'),
                          style: CadenceTypography.headlineMd.copyWith(
                            color: c.onSurface,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      CadenceStatusChip(
                        label: 'Layer: ${_layerLabel(_selectedLayer)}',
                        icon: Icons.layers_outlined,
                        tone: CadenceChipTone.primary,
                      ),
                    ],
                  ),
                  _LayerSwitcher(
                    selected: _selectedLayer,
                    onSelect: (layer) {
                      setState(() {
                        _selectedLayer = layer;
                        if (layer == ConfigLayer.project) {
                          _selectedKind = ConfigFileKind.project;
                        } else if (_selectedKind == ConfigFileKind.project) {
                          _selectedKind = ConfigFileKind.config;
                        }
                        _dirty = false;
                        _loadTextFromBundle(bundle, force: true);
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: isWide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(width: 240, child: fileList),
                          const SizedBox(width: 12),
                          Expanded(child: editorPane),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(height: 56, child: fileList),
                          const SizedBox(height: 12),
                          Expanded(child: editorPane),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFileList(
    BuildContext context,
    ConfigBundleState bundle,
    bool vertical,
  ) {
    final c = context.cadence;
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.outlineVariant),
      ),
      child: ListView(
        scrollDirection: vertical ? Axis.vertical : Axis.horizontal,
        children: [
          for (final kind in ConfigFileKind.values)
            Padding(
              padding: EdgeInsets.only(
                bottom: vertical ? 4 : 0,
                right: vertical ? 0 : 6,
              ),
              child: _ConfigFileTile(
                kind: kind,
                selected: _selectedKind == kind,
                errorCount: bundle.errorCountFor(kind),
                onTap: () => _selectFile(kind, bundle),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEditorPane(
    BuildContext context,
    AppLocalizations l10n,
    ConfigValidationResult validation,
    ConfigDiagnostic? secretDiag,
    bool isReadOnly,
  ) {
    final c = context.cadence;
    return Container(
      decoration: BoxDecoration(
        color: c.surfaceContainer,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: c.surfaceContainerLow,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(CadenceSpacing.radiusMd),
              ),
              border: Border(bottom: BorderSide(color: c.outlineVariant)),
            ),
            child: Row(
              children: [
                Icon(Icons.code, size: 18, color: c.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _selectedKind.fileName,
                    style: CadenceTypography.monoMd.copyWith(
                      color: c.onSurface,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                CadenceStatusChip(
                  label: validation.isValid
                      ? 'Valid'
                      : '${validation.errorCount} error${validation.errorCount == 1 ? '' : 's'}',
                  icon: validation.isValid
                      ? Icons.check_circle_outline
                      : Icons.error_outline,
                  tone: validation.isValid
                      ? CadenceChipTone.success
                      : CadenceChipTone.error,
                ),
              ],
            ),
          ),
          if (secretDiag != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: c.warningContainer,
              child: Row(
                children: [
                  Icon(Icons.security, size: 18, color: c.onWarningContainer),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      secretDiag.message,
                      style: CadenceTypography.bodySm.copyWith(
                        color: c.onWarningContainer,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _moveSecretToKeystore(secretDiag),
                    style: TextButton.styleFrom(
                      foregroundColor: c.onWarningContainer,
                    ),
                    child: Text(l10n.t('moveToKeystore')),
                  ),
                ],
              ),
            ),
          if (validation.hasErrors)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: c.errorContainer,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final d
                      in validation.diagnostics
                          .where(
                            (d) => d.severity == ConfigDiagnosticSeverity.error,
                          )
                          .take(3))
                    Text(
                      'Ln ${d.line}, Col ${d.column}: ${d.message}',
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onErrorContainer,
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _editorCtrl,
                readOnly: isReadOnly,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                onChanged: (_) => setState(() => _dirty = true),
                style: CadenceTypography.monoMd.copyWith(color: c.onSurface),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: c.surfaceContainerLow,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(
                      CadenceSpacing.radiusSm,
                    ),
                    borderSide: BorderSide(color: c.outlineVariant),
                  ),
                  hintText: '{ ... }',
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: c.surfaceContainerHigh,
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(CadenceSpacing.radiusMd),
              ),
              border: Border(top: BorderSide(color: c.outlineVariant)),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_statusMessage != null)
                  Text(
                    _statusMessage!,
                    style: CadenceTypography.monoSm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  )
                else
                  const SizedBox.shrink(),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    CadenceButton(
                      label: l10n.t('validate'),
                      icon: Icons.fact_check_outlined,
                      variant: CadenceButtonVariant.secondary,
                      onPressed: _validateNow,
                    ),
                    CadenceButton(
                      label: l10n.t('formatJson'),
                      icon: Icons.auto_fix_high_outlined,
                      variant: CadenceButtonVariant.secondary,
                      onPressed: isReadOnly ? null : _formatNow,
                    ),
                    CadenceButton(
                      label: l10n.t('resetDefault'),
                      icon: Icons.restart_alt,
                      variant: CadenceButtonVariant.secondary,
                      onPressed: isReadOnly || _isSaving
                          ? null
                          : _resetToDefault,
                    ),
                    CadenceButton(
                      label: l10n.t('saveAndReload'),
                      icon: Icons.save_outlined,
                      onPressed: isReadOnly || _isSaving
                          ? null
                          : _saveAndReload,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _layerLabel(ConfigLayer layer) => switch (layer) {
    ConfigLayer.systemDefault => 'Default',
    ConfigLayer.app => 'App',
    ConfigLayer.project => 'Project',
    ConfigLayer.session => 'Session',
  };
}

class _LayerSwitcher extends StatelessWidget {
  const _LayerSwitcher({required this.selected, required this.onSelect});

  final ConfigLayer selected;
  final ValueChanged<ConfigLayer> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final options = [
      (ConfigLayer.app, 'App'),
      (ConfigLayer.project, 'Project'),
      (ConfigLayer.systemDefault, 'Default'),
    ];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (layer, label) in options)
            InkWell(
              onTap: () => onSelect(layer),
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
              child: Container(
                constraints: const BoxConstraints(minHeight: 40),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected == layer
                      ? c.primaryContainer
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
                  border: Border.all(
                    color: selected == layer ? c.primary : Colors.transparent,
                  ),
                ),
                child: Text(
                  label,
                  style: CadenceTypography.labelSm.copyWith(
                    color: selected == layer
                        ? c.onPrimaryContainer
                        : c.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ConfigFileTile extends StatelessWidget {
  const _ConfigFileTile({
    required this.kind,
    required this.selected,
    required this.errorCount,
    required this.onTap,
  });

  final ConfigFileKind kind;
  final bool selected;
  final int errorCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final fg = selected ? c.onPrimaryContainer : c.onSurface;
    return Material(
      color: selected ? c.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
            border: Border.all(
              color: selected ? c.primary : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.data_object,
                size: 16,
                color: selected ? fg : c.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  kind.fileName,
                  style: CadenceTypography.monoSm.copyWith(color: fg),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (errorCount > 0) ...[
                const SizedBox(width: 6),
                CadenceStatusChip(
                  label: '$errorCount',
                  tone: CadenceChipTone.error,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
