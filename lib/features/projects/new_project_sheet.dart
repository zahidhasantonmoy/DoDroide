import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../storage/storage_repository.dart';
import 'project_models.dart';
import 'projects_controller.dart';

class NewProjectBottomSheet extends ConsumerStatefulWidget {
  const NewProjectBottomSheet({
    super.key,
    this.initialSource = ProjectSourceType.empty,
  });

  final ProjectSourceType initialSource;

  static Future<void> show(
    BuildContext context, {
    ProjectSourceType initialSource = ProjectSourceType.empty,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => NewProjectBottomSheet(initialSource: initialSource),
    );
  }

  @override
  ConsumerState<NewProjectBottomSheet> createState() =>
      _NewProjectBottomSheetState();
}

class _NewProjectBottomSheetState extends ConsumerState<NewProjectBottomSheet> {
  late ProjectSourceType _source = widget.initialSource;
  String _selectedTemplateId = ProjectTemplate.builtIn.first.id;
  final _nameCtrl = TextEditingController();
  final _repoCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  bool _creating = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _repoCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  bool get _isNameValid => ProjectNameValidator.isValid(_nameCtrl.text);

  Future<void> _submit() async {
    if (!_isNameValid || _creating) return;
    setState(() => _creating = true);
    final created = await ref
        .read(projectsControllerProvider.notifier)
        .createProject(
          rawName: _nameCtrl.text,
          source: _source,
          templateId: _source == ProjectSourceType.template
              ? _selectedTemplateId
              : null,
        );
    if (!mounted) return;
    setState(() => _creating = false);
    if (created != null || _source == ProjectSourceType.github) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final storagePath = ref.watch(
      storageControllerProvider.select(
        (s) =>
            s.valueOrNull?.activeDisplayPath ?? '/storage/emulated/0/DoDroide',
      ),
    );
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final raw = _nameCtrl.text.trim();
    final valid = _isNameValid;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Container(
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(CadenceSpacing.radiusLg),
              ),
              border: Border.all(color: c.outline, width: 1),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: c.outlineVariant,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.t('newProject'),
                          style: CadenceTypography.headlineMd.copyWith(
                            color: c.onSurface,
                          ),
                        ),
                      ),
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(Icons.close, color: c.onSurfaceVariant),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _SourceCard(
                    title: l10n.t('sourceEmpty'),
                    subtitle: l10n.t('sourceEmptySub'),
                    icon: Icons.folder_open,
                    selected: _source == ProjectSourceType.empty,
                    onTap: () =>
                        setState(() => _source = ProjectSourceType.empty),
                  ),
                  const SizedBox(height: 8),
                  _SourceCard(
                    title: l10n.t('sourceTemplate'),
                    subtitle: l10n.t('sourceTemplateSub'),
                    icon: Icons.layers_outlined,
                    selected: _source == ProjectSourceType.template,
                    onTap: () =>
                        setState(() => _source = ProjectSourceType.template),
                  ),
                  if (_source == ProjectSourceType.template) ...[
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: Column(
                        children: [
                          for (final tpl in ProjectTemplate.builtIn)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: _TemplateItem(
                                template: tpl,
                                selected: _selectedTemplateId == tpl.id,
                                onTap: () => setState(
                                  () => _selectedTemplateId = tpl.id,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  _SourceCard(
                    title: l10n.t('sourceGithub'),
                    subtitle: l10n.t('sourceGithubSub'),
                    icon: Icons.download_outlined,
                    selected: _source == ProjectSourceType.github,
                    onTap: () =>
                        setState(() => _source = ProjectSourceType.github),
                  ),
                  if (_source == ProjectSourceType.github) ...[
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: Column(
                        children: [
                          TextField(
                            controller: _repoCtrl,
                            decoration: const InputDecoration(
                              hintText: 'https://github.com/owner/repo.git',
                              labelText: 'Repository URL',
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _tokenCtrl,
                            obscureText: true,
                            decoration: const InputDecoration(
                              hintText: 'ghp_••••••••••••',
                              labelText: 'Token (optional)',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  const Divider(),
                  const SizedBox(height: 12),
                  Text(
                    l10n.t('projectName'),
                    style: CadenceTypography.labelSm.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _nameCtrl,
                    onChanged: (_) => setState(() {}),
                    style: CadenceTypography.monoMd.copyWith(
                      color: c.onSurface,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'my-dodroide-app',
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(
                        raw.isEmpty
                            ? Icons.info_outline
                            : (valid
                                  ? Icons.check_circle_outline
                                  : Icons.error_outline),
                        size: 16,
                        color: raw.isEmpty
                            ? c.onSurfaceVariant
                            : (valid ? c.success : c.error),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          raw.isEmpty
                              ? l10n.t('nameHintDefault')
                              : (valid
                                    ? 'Valid name · DoDroide/projects/$raw'
                                    : l10n.t('nameHintInvalid')),
                          style: CadenceTypography.bodySm.copyWith(
                            color: raw.isEmpty
                                ? c.onSurfaceVariant
                                : (valid ? c.success : c.error),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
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
                        Icon(
                          Icons.folder_outlined,
                          size: 18,
                          color: c.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            storagePath,
                            style: CadenceTypography.monoSm.copyWith(
                              color: c.onSurface,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  CadenceButton(
                    label: _creating ? '...' : l10n.t('create'),
                    icon: Icons.add,
                    onPressed: valid && !_creating ? _submit : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final fg = selected ? c.onPrimaryContainer : c.onSurface;
    return Material(
      color: selected ? c.primaryContainer : c.surfaceContainerLow,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: CadenceSpacing.touchTarget,
          ),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: selected ? c.primary : c.outlineVariant),
          ),
          child: Row(
            children: [
              Icon(icon, size: 20, color: selected ? fg : c.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: CadenceTypography.titleMd.copyWith(color: fg),
                    ),
                    Text(
                      subtitle,
                      style: CadenceTypography.bodySm.copyWith(
                        color: selected ? fg : c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 20,
                color: selected ? fg : c.outline,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TemplateItem extends StatelessWidget {
  const _TemplateItem({
    required this.template,
    required this.selected,
    required this.onTap,
  });

  final ProjectTemplate template;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Material(
      color: selected ? c.surfaceContainerHigh : c.surfaceContainerLow,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: CadenceSpacing.touchTarget,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
            border: Border.all(color: selected ? c.primary : c.outlineVariant),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  template.title,
                  style: CadenceTypography.labelSm.copyWith(color: c.onSurface),
                ),
              ),
              Text(
                template.subtitle,
                style: CadenceTypography.monoSm.copyWith(
                  color: selected ? c.primary : c.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
