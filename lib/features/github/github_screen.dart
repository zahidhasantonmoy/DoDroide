import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/security/secure_key_store.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../browser/browser_controller.dart';
import 'github_controller.dart';
import 'github_models.dart';

class GitHubScreen extends ConsumerStatefulWidget {
  const GitHubScreen({super.key});

  @override
  ConsumerState<GitHubScreen> createState() => _GitHubScreenState();
}

class _GitHubScreenState extends ConsumerState<GitHubScreen> {
  final _tokenCtrl = TextEditingController();
  final _commitMsgCtrl = TextEditingController();
  late final FlagSecureController _flagSecure;
  bool _generatingMsg = false;

  @override
  void initState() {
    super.initState();
    _flagSecure = ref.read(flagSecureControllerProvider);
    _flagSecure.setEnabled(true);
  }

  @override
  void dispose() {
    _flagSecure.setEnabled(false);
    _tokenCtrl.dispose();
    _commitMsgCtrl.dispose();
    super.dispose();
  }

  /// GitHub's "new token" page with the `repo` scope and a name prefilled, so
  /// the user does not have to find the setting or guess the scope.
  static final Uri tokenPageUri = Uri.parse(
    'https://github.com/settings/tokens/new'
    '?scopes=repo&description=DoDroide',
  );

  Future<void> _openTokenPage(BuildContext context) async {
    // Opens in DoDroide's own browser so the token can be copied and pasted
    // without leaving the app.
    ref.read(browserControllerProvider.notifier).openUrl(tokenPageUri.toString());
    if (!context.mounted) return;
    context.go('/browser');
  }

  Future<void> _pasteToken() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Clipboard is empty.')),
      );
      return;
    }
    _tokenCtrl.text = text;
    if (!mounted) return;
    final looksRight =
        text.startsWith('ghp_') || text.startsWith('github_pat_');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          looksRight
              ? 'Token pasted. Tap Connect.'
              : 'Pasted, but this does not look like a GitHub token.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(githubControllerProvider);

    ref.listen<GitHubState>(githubControllerProvider, (prev, next) {
      if (next.commitMessage != prev?.commitMessage &&
          _commitMsgCtrl.text != next.commitMessage) {
        _commitMsgCtrl.text = next.commitMessage;
      }
    });

    final (statusLabel, statusTone) = switch (state.status) {
      GitSyncStatus.upToDate => ('Up to date', CadenceChipTone.success),
      GitSyncStatus.localChanges => (
        'Local changes (${state.changes.length})',
        CadenceChipTone.warning,
      ),
      GitSyncStatus.behind => ('Behind', CadenceChipTone.warning),
      GitSyncStatus.conflict => ('Conflict', CadenceChipTone.error),
      GitSyncStatus.unlinked => ('Not linked', CadenceChipTone.neutral),
    };

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Back',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: () {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go('/more');
                }
              },
              icon: Icon(Icons.arrow_back, color: c.onSurface),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                'GitHub',
                style: CadenceTypography.headlineMd.copyWith(
                  color: c.onSurface,
                ),
              ),
            ),
            CadenceStatusChip(label: statusLabel, tone: statusTone),
          ],
        ),
        if (state.isBusy) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
        if (state.lastMessage != null) ...[
          const SizedBox(height: 8),
          Text(
            state.lastMessage!,
            style: CadenceTypography.monoSm.copyWith(color: c.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 12),

        // Token connection card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(color: c.outlineVariant),
          ),
          child: state.isConnected
              ? Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.verified_user_outlined, color: c.success),
                        const SizedBox(width: 8),
                        Text(
                          'Connected as @${state.connectedUser}',
                          style: CadenceTypography.titleMd.copyWith(
                            color: c.onSurface,
                          ),
                        ),
                      ],
                    ),
                    CadenceButton(
                      label: 'Disconnect',
                      variant: CadenceButtonVariant.secondary,
                      onPressed: () => ref
                          .read(githubControllerProvider.notifier)
                          .disconnect(),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      l10n.t('githubConnectTitle'),
                      style: CadenceTypography.titleMd.copyWith(
                        color: c.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.t('githubTokenStored'),
                      style: CadenceTypography.bodySm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),

                    // How to get a token. Without this the field above is a
                    // dead end for anyone who has not made a PAT before.
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: c.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(
                          CadenceSpacing.radiusSm,
                        ),
                        border: Border.all(color: c.outlineVariant),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            l10n.t('githubHowToTitle'),
                            style: CadenceTypography.bodyMd.copyWith(
                              color: c.onSurface,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 7),
                          for (final (n, step) in const [
                            (
                              1,
                              'Tap "Open GitHub token page" below — it opens '
                                  'in the DoDroide browser, already filled in.',
                            ),
                            (
                              2,
                              'Sign in to GitHub if asked, then scroll down '
                                  'and tap "Generate token".',
                            ),
                            (
                              3,
                              'Copy the token (it starts with ghp_ and is '
                                  'shown only once).',
                            ),
                            (
                              4,
                              'Come back here, paste it below, and tap '
                                  'Connect.',
                            ),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(bottom: 5),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 18,
                                    child: Text(
                                      '$n.',
                                      style: CadenceTypography.bodySm.copyWith(
                                        color: c.primary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      step,
                                      style: CadenceTypography.bodySm.copyWith(
                                        color: c.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 4),
                          Text(
                            l10n.t('githubScopeNote'),
                            style: CadenceTypography.bodySm.copyWith(
                              color: c.onSurfaceVariant,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              CadenceButton(
                                label: l10n.t('githubOpenTokenPage'),
                                icon: Icons.open_in_new,
                                onPressed: () => _openTokenPage(context),
                              ),
                              CadenceButton(
                                label: l10n.t('githubPasteFromClipboard'),
                                icon: Icons.content_paste,
                                variant: CadenceButtonVariant.secondary,
                                onPressed: _pasteToken,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 12),
                    TextField(
                      controller: _tokenCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: 'GitHub PAT',
                        hintText: 'ghp_••••••••••••',
                        helperText: l10n.t('githubTokenHelper'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerRight,
                      child: CadenceButton(
                        label: 'Connect',
                        icon: Icons.link,
                        onPressed: state.isBusy
                            ? null
                            : () => ref
                                  .read(githubControllerProvider.notifier)
                                  .connectWithToken(_tokenCtrl.text),
                      ),
                    ),
                  ],
                ),
        ),

        if (state.isConnected) ...[
          const SizedBox(height: 14),
          // Repository & branch picker
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
              border: Border.all(color: c.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Repository & Branch',
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value:
                      state.repos.any((r) => r.fullName == state.link?.fullName)
                      ? state.link?.fullName
                      : null,
                  hint: const Text('Select repository'),
                  isExpanded: true,
                  items: [
                    for (final r in state.repos)
                      DropdownMenuItem(
                        value: r.fullName,
                        child: Text(
                          r.fullName,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (fullName) {
                    final repo = state.repos
                        .where((r) => r.fullName == fullName)
                        .firstOrNull;
                    if (repo != null) {
                      ref
                          .read(githubControllerProvider.notifier)
                          .selectRepo(repo);
                    }
                  },
                ),
                if (state.branches.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: state.branches.contains(state.link?.branch)
                        ? state.link?.branch
                        : null,
                    hint: const Text('Select branch'),
                    items: [
                      for (final b in state.branches)
                        DropdownMenuItem(value: b, child: Text(b)),
                    ],
                    onChanged: (b) {
                      if (b != null) {
                        ref
                            .read(githubControllerProvider.notifier)
                            .selectBranch(b);
                      }
                    },
                  ),
                ],
                if (state.link != null) ...[
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-sync'),
                    subtitle: const Text(
                      'Check remote status automatically for this project',
                    ),
                    value: state.link!.autoSync,
                    onChanged: (v) => ref
                        .read(githubControllerProvider.notifier)
                        .setAutoSync(v),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      CadenceButton(
                        label: 'Refresh',
                        icon: Icons.refresh,
                        variant: CadenceButtonVariant.secondary,
                        onPressed: state.isBusy
                            ? null
                            : () => ref
                                  .read(githubControllerProvider.notifier)
                                  .refreshStatus(),
                      ),
                      CadenceButton(
                        label: 'Pull',
                        icon: Icons.download_outlined,
                        variant: CadenceButtonVariant.secondary,
                        onPressed: state.isBusy
                            ? null
                            : () => ref
                                  .read(githubControllerProvider.notifier)
                                  .pull(),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          if (state.link != null) ...[
            const SizedBox(height: 14),
            // Commit & Push
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: c.surfaceContainer,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(color: c.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Commit & Push (${state.changes.length} changed)',
                          style: CadenceTypography.titleMd.copyWith(
                            color: c.onSurface,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _generatingMsg
                            ? null
                            : () async {
                                setState(() => _generatingMsg = true);
                                try {
                                  await ref
                                      .read(githubControllerProvider.notifier)
                                      .generateCommitMessage();
                                } finally {
                                  if (mounted) {
                                    setState(() => _generatingMsg = false);
                                  }
                                }
                              },
                        icon: const Icon(Icons.auto_awesome, size: 16),
                        label: Text(
                          _generatingMsg ? 'Generating…' : 'Generate message',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _commitMsgCtrl,
                    minLines: 2,
                    maxLines: 5,
                    onChanged: (v) => ref
                        .read(githubControllerProvider.notifier)
                        .setCommitMessage(v),
                    decoration: const InputDecoration(
                      labelText: 'Commit message',
                      hintText: 'feat(scope): short summary',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: CadenceButton(
                      label: 'Commit & Push',
                      icon: Icons.upload_outlined,
                      onPressed: state.isBusy
                          ? null
                          : () => ref
                                .read(githubControllerProvider.notifier)
                                .commitAndPush(
                                  overrideMessage: _commitMsgCtrl.text,
                                ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),
            Text(
              'Recent Commits (${state.commits.length})',
              style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
            ),
            const SizedBox(height: 8),
            if (state.commits.isEmpty)
              const CadenceStateCard(
                title: 'No commits yet',
                description:
                    'Pull or push your first commit to see history here.',
                icon: Icons.history,
              )
            else
              for (final commit in state.commits)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: c.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(
                      CadenceSpacing.radiusSm,
                    ),
                    border: Border.all(color: c.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CadenceStatusChip(
                            label: commit.shortSha,
                            tone: CadenceChipTone.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              commit.summary,
                              style: CadenceTypography.titleMd.copyWith(
                                color: c.onSurface,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${commit.author} · ${commit.date.toLocal().toString().split('.').first}',
                        style: CadenceTypography.monoSm.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
          ],
        ],
      ],
    );
  }
}
