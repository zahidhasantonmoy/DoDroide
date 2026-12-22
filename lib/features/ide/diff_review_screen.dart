import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import 'diff_engine.dart';
import 'ide_controller.dart';

class DiffReviewScreen extends ConsumerStatefulWidget {
  const DiffReviewScreen({super.key});

  @override
  ConsumerState<DiffReviewScreen> createState() => _DiffReviewScreenState();
}

class _DiffReviewScreenState extends ConsumerState<DiffReviewScreen> {
  bool _splitView = false;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final stateAsync = ref.watch(ideControllerProvider);

    return stateAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text(err.toString())),
      data: (state) {
        if (state.pendingDiffs.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CadenceStateCard(
                title: 'No pending diffs',
                description:
                    'Edit a file or let the agent propose a patch to review changes hunk by hunk.',
                badgeLabel: 'Clean',
                badgeTone: CadenceChipTone.success,
                icon: Icons.difference_outlined,
              ),
            ),
          );
        }

        final isTablet = MediaQuery.sizeOf(context).width >= 760;

        return Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                border: Border(bottom: BorderSide(color: c.outlineVariant)),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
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
                            context.go('/workspace');
                          }
                        },
                        icon: Icon(Icons.arrow_back, color: c.onSurface),
                      ),
                      Text(
                        'Code review (${state.pendingDiffs.length})',
                        style: CadenceTypography.titleLg.copyWith(
                          color: c.onSurface,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isTablet)
                        ChoiceChip(
                          label: Text(_splitView ? 'Split' : 'Unified'),
                          selected: _splitView,
                          onSelected: (v) => setState(() => _splitView = v),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: state.pendingDiffs.length,
                itemBuilder: (context, i) {
                  final diff = state.pendingDiffs[i];
                  final rejected =
                      state.rejectedHunks[diff.relativePath] ??
                      const <String>{};
                  return _FileDiffCard(diff: diff, rejectedIds: rejected);
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FileDiffCard extends ConsumerWidget {
  const _FileDiffCard({required this.diff, required this.rejectedIds});

  final FileDiff diff;
  final Set<String> rejectedIds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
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
                Expanded(
                  child: Text(
                    diff.relativePath,
                    style: CadenceTypography.monoMd.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                ),
                CadenceStatusChip(
                  label: '+${diff.addedCount}',
                  tone: CadenceChipTone.success,
                ),
                const SizedBox(width: 4),
                CadenceStatusChip(
                  label: '-${diff.removedCount}',
                  tone: CadenceChipTone.error,
                ),
                const SizedBox(width: 8),
                CadenceButton(
                  label: 'Apply',
                  onPressed: () => ref
                      .read(ideControllerProvider.notifier)
                      .applyDiffResolution(diff.relativePath),
                ),
              ],
            ),
          ),
          for (final hunk in diff.hunks)
            _HunkSection(
              relativePath: diff.relativePath,
              hunk: hunk,
              isRejected: rejectedIds.contains(hunk.id),
            ),
        ],
      ),
    );
  }
}

class _HunkSection extends ConsumerWidget {
  const _HunkSection({
    required this.relativePath,
    required this.hunk,
    required this.isRejected,
  });

  final String relativePath;
  final DiffHunk hunk;
  final bool isRejected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          color: c.surfaceContainerHigh,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  hunk.header,
                  style: CadenceTypography.monoSm.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => ref
                    .read(ideControllerProvider.notifier)
                    .toggleHunkRejection(relativePath, hunk.id, reject: false),
                child: Text(
                  'Accept',
                  style: TextStyle(
                    color: isRejected ? c.onSurfaceVariant : c.success,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => ref
                    .read(ideControllerProvider.notifier)
                    .toggleHunkRejection(relativePath, hunk.id, reject: true),
                child: Text(
                  'Reject',
                  style: TextStyle(
                    color: isRejected ? c.error : c.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        for (final line in hunk.lines)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            color: switch (line.kind) {
              DiffLineKind.added => c.successContainer.withValues(
                alpha: isRejected ? 0.15 : 0.35,
              ),
              DiffLineKind.removed => c.errorContainer.withValues(
                alpha: isRejected ? 0.15 : 0.35,
              ),
              DiffLineKind.context => Colors.transparent,
            },
            child: Text(
              '${switch (line.kind) {
                DiffLineKind.added => '+',
                DiffLineKind.removed => '-',
                DiffLineKind.context => ' ',
              }} ${line.text}',
              style: CadenceTypography.monoSm.copyWith(
                color: c.onSurface,
                decoration: isRejected && line.kind == DiffLineKind.added
                    ? TextDecoration.lineThrough
                    : null,
              ),
            ),
          ),
      ],
    );
  }
}
