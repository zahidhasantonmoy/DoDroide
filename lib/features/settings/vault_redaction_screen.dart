import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/security/redactor.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';

/// Stitch Screen: **Vault & redaction** (`Settings → Security`, Feature C).
class VaultRedactionScreen extends ConsumerStatefulWidget {
  const VaultRedactionScreen({
    super.key,
    this.embedded = false,
    this.routerKeyCount = 0,
    this.hasGithubToken = false,
    this.hasGeminiKey = false,
    this.vaultSecured = true,
  });

  final bool embedded;
  final int routerKeyCount;
  final bool hasGithubToken;
  final bool hasGeminiKey;
  final bool vaultSecured;

  @override
  ConsumerState<VaultRedactionScreen> createState() => _VaultRedactionScreenState();
}

class _VaultRedactionScreenState extends ConsumerState<VaultRedactionScreen> {
  final _testInputCtrl = TextEditingController(
    text: 'my key is ghp_AbC1234567890123456',
  );

  @override
  void dispose() {
    _testInputCtrl.dispose();
    super.dispose();
  }

  void _showAddPatternDialog() {
    final labelCtrl = TextEditingController();
    final typeCtrl = TextEditingController(text: 'custom_secret');
    final patternCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add redaction pattern'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: labelCtrl,
              decoration: const InputDecoration(labelText: 'Label'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: typeCtrl,
              decoration: const InputDecoration(labelText: 'Mask type'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: patternCtrl,
              decoration: const InputDecoration(labelText: 'Regex pattern'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final pat = patternCtrl.text.trim();
              if (pat.isNotEmpty) {
                ref.read(redactorProvider.notifier).addCustomPattern(
                  label: labelCtrl.text,
                  type: typeCtrl.text,
                  pattern: pat,
                );
              }
              Navigator.of(ctx).pop();
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final redactor = ref.watch(redactorProvider);
    final preview = redactor.redactDetailed(_testInputCtrl.text).text;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            if (!widget.embedded) ...[
              IconButton(
                tooltip: 'Back',
                onPressed: () =>
                    context.canPop() ? context.pop() : context.go('/settings'),
                icon: Icon(Icons.arrow_back, color: c.onSurface),
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Text(
                'Vault & redaction',
                style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Vault Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(
              color: widget.vaultSecured ? c.success : c.error,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Vault', style: CadenceTypography.titleMd.copyWith(color: c.onSurface)),
              const SizedBox(height: 8),
              _VaultRow(label: 'Router keys — ${widget.routerKeyCount} stored'),
              _VaultRow(label: 'GitHub token — ${widget.hasGithubToken ? 1 : 0}'),
              _VaultRow(label: 'Gemini key — ${widget.hasGeminiKey ? 1 : 0}'),
              const SizedBox(height: 8),
              CadenceStatusChip(
                label: widget.vaultSecured
                    ? 'Vault: secured ✓ · Android Keystore'
                    : 'Vault: unavailable — runs blocked',
                showDot: true,
                tone: widget.vaultSecured
                    ? CadenceChipTone.success
                    : CadenceChipTone.error,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Redaction Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Redaction',
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                ),
                subtitle: Text(
                  redactor.enabled
                      ? 'Active on logs, chat, exports, notifications & Web Remote.'
                      : 'Off = secrets may appear in logs and exports',
                  style: CadenceTypography.bodySm.copyWith(
                    color: redactor.enabled
                        ? c.onSurfaceVariant
                        : c.onWarningContainer,
                  ),
                ),
                value: redactor.enabled,
                onChanged: (v) =>
                    ref.read(redactorProvider.notifier).setEnabled(v),
              ),
              const Divider(height: 12),
              for (final rule in redactor.rules)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          rule.label,
                          style: CadenceTypography.bodyMd.copyWith(
                            color: c.onSurface,
                          ),
                        ),
                      ),
                      CadenceStatusChip(
                        label: '${rule.hitsToday} hits today',
                        tone: rule.hitsToday > 0
                            ? CadenceChipTone.warning
                            : CadenceChipTone.neutral,
                      ),
                      const SizedBox(width: 6),
                      Switch(
                        value: rule.enabled,
                        onChanged: (v) => ref
                            .read(redactorProvider.notifier)
                            .toggleRule(rule.id, v),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 6),
              CadenceButton(
                label: 'Add pattern',
                icon: Icons.add,
                variant: CadenceButtonVariant.secondary,
                onPressed: _showAddPatternDialog,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Test Redaction Playground
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Test redaction',
                style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _testInputCtrl,
                maxLines: 2,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: 'Paste text containing a fake key…',
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: c.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
                  border: Border.all(color: c.outlineVariant),
                ),
                child: SelectableText(
                  preview,
                  style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: CadenceButton(
                  label: 'Copy result',
                  icon: Icons.content_copy,
                  variant: CadenceButtonVariant.secondary,
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: preview)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Redaction runs on logs, chat, exports, notifications and the PC Web Remote — everywhere.',
          style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _VaultRow extends StatelessWidget {
  const _VaultRow({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(Icons.key_outlined, size: 16, color: c.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: CadenceTypography.bodyMd.copyWith(color: c.onSurface),
            ),
          ),
          Text(
            '••••••',
            style: CadenceTypography.monoSm.copyWith(color: c.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
