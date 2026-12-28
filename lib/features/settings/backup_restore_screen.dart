import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../core/widgets/hardening_widgets.dart';

/// Stitch Screen: **Backup & restore** (Feature G).
class BackupRestoreScreen extends StatefulWidget {
  const BackupRestoreScreen({
    super.key,
    this.embedded = false,
    this.onBackupNow,
    this.onPickRestoreFile,
    this.onShare,
    this.lastBackupLabel = '3 days ago · weekly reminder: on',
    this.estimatedSizeLabel = '≈ 2.1 MB',
  });

  final bool embedded;
  final ValueChanged<String?>? onBackupNow;
  final VoidCallback? onPickRestoreFile;
  final VoidCallback? onShare;
  final String lastBackupLabel;
  final String estimatedSizeLabel;

  @override
  State<BackupRestoreScreen> createState() => _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends State<BackupRestoreScreen> {
  bool _encrypt = true;
  final _passphraseCtrl = TextEditingController();
  String _settingsPolicy = 'Merge';

  @override
  void dispose() {
    _passphraseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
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
                'Backup & restore',
                style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Create Backup Card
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
                'Create backup',
                style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Encrypt with passphrase'),
                value: _encrypt,
                onChanged: (v) => setState(() => _encrypt = v),
              ),
              if (_encrypt) ...[
                TextField(
                  controller: _passphraseCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    hintText: 'Enter encryption passphrase',
                  ),
                ),
                const SizedBox(height: 8),
              ],
              const BackupManifestRow(groupName: 'Settings', itemCountLabel: '42'),
              const BackupManifestRow(groupName: 'Router config', itemCountLabel: '1'),
              const BackupManifestRow(groupName: 'Skills · Hooks', itemCountLabel: '5 · 3'),
              const BackupManifestRow(groupName: 'LEARNINGS', itemCountLabel: '34'),
              const BackupManifestRow(groupName: 'Sessions', itemCountLabel: '12 goals'),
              const BackupManifestRow(groupName: 'Audit tail', itemCountLabel: '500'),
              const BackupManifestRow(
                groupName: 'Project code (in git)',
                itemCountLabel: 'excluded',
                dimmed: true,
              ),
              const BackupManifestRow(
                groupName: 'Checkpoints · RAG Index',
                itemCountLabel: 'excluded',
                dimmed: true,
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: CadenceButton(
                      label: 'Back up now',
                      icon: Icons.backup_outlined,
                      onPressed: () => widget.onBackupNow?.call(
                        _encrypt ? _passphraseCtrl.text : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  CadenceStatusChip(
                    label: widget.estimatedSizeLabel,
                    tone: CadenceChipTone.neutral,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Restore Card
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
                'Restore',
                style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 8),
              CadenceButton(
                label: 'Pick backup file',
                icon: Icons.folder_open_outlined,
                variant: CadenceButtonVariant.secondary,
                onPressed: widget.onPickRestoreFile,
              ),
              const SizedBox(height: 8),
              BackupManifestRow(
                groupName: 'Settings',
                itemCountLabel: 'preview',
                policyLabel: _settingsPolicy,
                onTogglePolicy: () => setState(
                  () => _settingsPolicy =
                      _settingsPolicy == 'Merge' ? 'Replace' : 'Merge',
                ),
              ),
              const BackupManifestRow(
                groupName: 'Sessions',
                itemCountLabel: 'as-is',
                policyLabel: 'as-is',
              ),
              const SizedBox(height: 6),
              Text(
                'Project code is not restored — pull it from git after.',
                style: CadenceTypography.bodySm.copyWith(
                  color: c.onWarningContainer,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                'Last backup: ${widget.lastBackupLabel}',
                style: CadenceTypography.bodySm.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ),
            if (widget.onShare != null)
              TextButton.icon(
                onPressed: widget.onShare,
                icon: const Icon(Icons.share_outlined, size: 16),
                label: const Text('Share'),
              ),
          ],
        ),
      ],
    );
  }
}
