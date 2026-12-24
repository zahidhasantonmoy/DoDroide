import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/agents_md_loader.dart';
import '../ide/ide_controller.dart';
import '../projects/projects_controller.dart';
import '../storage/project_storage_resolver.dart';
import '../storage/storage_backend.dart';
import '../storage/storage_repository.dart';

/// The file open in the editor, which decides which nested files apply.
final activeEditorFileProvider = Provider.autoDispose<String?>(
  (ref) => ref.watch(ideControllerProvider).valueOrNull?.activeTabPath,
);

/// The AGENTS.md files that currently apply, weakest layer first.
final agentsMdSourcesProvider =
    FutureProvider.autoDispose<List<AgentsMdSource>>((ref) async {
      final storage = await ref.watch(storageControllerProvider.future);
      final projects = await ref.watch(projectsControllerProvider.future);
      final activeFilePath = ref.watch(activeEditorFileProvider);

      final resolved = ProjectStorageResolver.resolve(
        repository: ref.read(storageRepositoryProvider),
        storage: storage,
        activeProject: projects.activeProject,
      );

      return AgentsMdLoader(resolved.backend).discover(
        projectRelativeRoot: resolved.relativeRoot,
        activeFilePath: activeFilePath,
      );
    });

/// The backend the Rules tab reads and writes instruction files through.
final _rulesBackendProvider = FutureProvider.autoDispose<StorageBackend>((
  ref,
) async {
  final storage = await ref.watch(storageControllerProvider.future);
  final projects = await ref.watch(projectsControllerProvider.future);
  return ProjectStorageResolver.resolve(
    repository: ref.read(storageRepositoryProvider),
    storage: storage,
    activeProject: projects.activeProject,
  ).backend;
});

/// Rules tab: the AGENTS.md precedence chain, with an editor per file.
class RulesTab extends ConsumerWidget {
  const RulesTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final sourcesAsync = ref.watch(agentsMdSourcesProvider);
    final activeFile = ref.watch(activeEditorFileProvider);

    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(agentsMdSourcesProvider),
      child: ListView(
        padding: const EdgeInsets.all(CadenceSpacing.lg),
        children: [
          Text(
            'AGENTS.md',
            style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
          ),
          const SizedBox(height: CadenceSpacing.sm),
          Text(
            'Instruction files are merged nearest-wins: the global file first, '
            'then the project root, then any file between the root and the open '
            'file. A section defined twice keeps the nearest version. Your own '
            'message always overrides them.',
            style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
          ),
          const SizedBox(height: CadenceSpacing.md),
          Container(
            padding: const EdgeInsets.all(CadenceSpacing.sm),
            decoration: BoxDecoration(
              color: c.surfaceContainerLow,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
              border: Border.all(color: c.outlineVariant),
            ),
            child: Row(
              children: [
                Icon(
                  activeFile == null
                      ? Icons.info_outline
                      : Icons.description_outlined,
                  size: 16,
                  color: c.onSurfaceVariant,
                ),
                const SizedBox(width: CadenceSpacing.sm),
                Expanded(
                  child: Text(
                    activeFile == null
                        ? 'No file is open, so nested AGENTS.md files do not '
                              'apply yet. Open a file in Code to include them.'
                        : 'Nested files resolved against: $activeFile',
                    style: CadenceTypography.bodySm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: CadenceSpacing.lg),
          sourcesAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(CadenceSpacing.xl),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (error, _) => CadenceStateCard(
              title: 'Could not read instruction files',
              description: '$error',
              badgeLabel: 'Error',
              badgeTone: CadenceChipTone.error,
              icon: Icons.error_outline,
              actions: [
                CadenceButton(
                  label: 'Retry',
                  icon: Icons.refresh,
                  variant: CadenceButtonVariant.secondary,
                  onPressed: () => ref.invalidate(agentsMdSourcesProvider),
                ),
              ],
            ),
            data: (sources) {
              if (sources.isEmpty) {
                return CadenceStateCard(
                  title: 'No AGENTS.md found',
                  description:
                      'Run /init in chat to draft one for this project, or '
                      'create the file yourself.',
                  badgeLabel: 'Empty',
                  badgeTone: CadenceChipTone.neutral,
                  icon: Icons.rule_folder_outlined,
                  actions: [
                    CadenceButton(
                      label: 'Create project AGENTS.md',
                      icon: Icons.add,
                      variant: CadenceButtonVariant.secondary,
                      onPressed: () => _createProjectFile(context, ref),
                    ),
                  ],
                );
              }
              return Column(
                children: [
                  for (var i = 0; i < sources.length; i++) ...[
                    _RuleFileCard(
                      source: sources[i],
                      isStrongest: i == sources.length - 1,
                    ),
                    const SizedBox(height: CadenceSpacing.md),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _createProjectFile(BuildContext context, WidgetRef ref) async {
    final projects = ref.read(projectsControllerProvider).valueOrNull;
    final storage = ref.read(storageControllerProvider).valueOrNull;
    if (storage == null) return;
    final resolved = ProjectStorageResolver.resolve(
      repository: ref.read(storageRepositoryProvider),
      storage: storage,
      activeProject: projects?.activeProject,
    );
    final path = resolved.relativeRoot.isEmpty
        ? 'AGENTS.md'
        : '${resolved.relativeRoot}/AGENTS.md';

    await resolved.backend.writeText(
      path,
      '# ${projects?.activeProject?.name ?? 'Project'} — Agent Rules\n\n'
      '## Project Overview\n\n'
      'Describe what this project is.\n\n'
      '## Build & Test Commands\n\n'
      '- Build: \n- Test: \n\n'
      '## Code Style\n\n'
      '- \n',
    );
    ref.invalidate(agentsMdSourcesProvider);
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('Created $path.')));
  }
}

class _RuleFileCard extends ConsumerWidget {
  const _RuleFileCard({required this.source, required this.isStrongest});

  final AgentsMdSource source;

  /// The nearest file wins conflicts; worth calling out.
  final bool isStrongest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final lineCount = '\n'.allMatches(source.content.trim()).length + 1;

    return Container(
      decoration: BoxDecoration(
        color: c.surfaceContainer,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
        border: Border.all(
          color: isStrongest ? c.primary : c.outlineVariant,
        ),
      ),
      padding: const EdgeInsets.all(CadenceSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  source.path,
                  style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
                ),
              ),
              CadenceStatusChip(
                label: source.layerLabel,
                tone: switch (source.layer) {
                  AgentsMdLayer.global => CadenceChipTone.neutral,
                  AgentsMdLayer.project => CadenceChipTone.primary,
                  AgentsMdLayer.nested => CadenceChipTone.success,
                },
              ),
            ],
          ),
          const SizedBox(height: CadenceSpacing.xs),
          Text(
            isStrongest && source.layer != AgentsMdLayer.global
                ? '$lineCount lines · wins conflicts'
                : '$lineCount lines',
            style: CadenceTypography.bodySm.copyWith(
              color: c.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: CadenceSpacing.sm),
          Text(
            source.content.trim(),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: CadenceTypography.bodySm.copyWith(
              color: c.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: CadenceSpacing.sm),
          Align(
            alignment: Alignment.centerRight,
            // Named after its file: the chain shows one "Edit" per layer, and
            // bare "Edit" buttons are ambiguous to a screen reader and to UI
            // tests alike.
            child: Semantics(
              container: true,
              label: 'Edit ${source.path}',
              child: CadenceButton(
                label: 'Edit',
                icon: Icons.edit_outlined,
                variant: CadenceButtonVariant.secondary,
                onPressed: () => _edit(context, ref),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final updated = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _RuleEditorPage(source: source),
        fullscreenDialog: true,
      ),
    );
    if (updated == null) return;

    final backend = await ref.read(_rulesBackendProvider.future);
    await backend.writeText(source.path, updated);
    ref.invalidate(agentsMdSourcesProvider);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Saved ${source.path} — it applies from your next message.',
        ),
      ),
    );
  }
}

class _RuleEditorPage extends StatefulWidget {
  const _RuleEditorPage({required this.source});

  final AgentsMdSource source;

  @override
  State<_RuleEditorPage> createState() => _RuleEditorPageState();
}

class _RuleEditorPageState extends State<_RuleEditorPage> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.source.content,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Scaffold(
      backgroundColor: c.surface,
      appBar: AppBar(
        title: Text(
          widget.source.path.split('/').last,
          style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
        ),
        backgroundColor: c.surface,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(_controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(CadenceSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.source.path,
              style: CadenceTypography.monoSm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: CadenceSpacing.md),
            Expanded(
              child: TextField(
                controller: _controller,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  alignLabelWithHint: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
