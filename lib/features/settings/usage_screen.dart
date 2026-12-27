import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../usage/usage_controller.dart';
import '../usage/usage_models.dart';

/// Settings → Usage: token totals per day and per model.
class UsageScreen extends ConsumerWidget {
  const UsageScreen({super.key, this.embedded = false});

  final bool embedded;

  /// Thousands separators, so six-figure token counts stay readable.
  static String formatTokens(int value) {
    final digits = value.abs().toString();
    final buffer = StringBuffer(value < 0 ? '-' : '');
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
      buffer.write(digits[i]);
    }
    return buffer.toString();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final usageAsync = ref.watch(usageControllerProvider);

    return usageAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: CadenceStateCard(
          title: l10n.t('commonError'),
          description: err.toString(),
          badgeTone: CadenceChipTone.error,
        ),
      ),
      data: (log) {
        final today = UsageLog.dateKey(DateTime.now());
        final byModel = log.byModel;

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                if (!embedded) ...[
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
                    l10n.t('usageTitle'),
                    style: CadenceTypography.headlineMd.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                ),
                if (!log.isEmpty)
                  IconButton(
                    tooltip: l10n.t('usageResetTitle'),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () => _confirmReset(context, ref, l10n),
                    icon: Icon(Icons.delete_outline, color: c.onSurfaceVariant),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Token counts reported by each provider, stored in app/usage.json. '
              'Kept for the last ${UsageLog.retainedDays} days.',
              style: CadenceTypography.bodySm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),

            if (log.isEmpty)
              CadenceStateCard(
                title: l10n.t('usageNoneTitle'),
                description: l10n.t('usageNoneBody'),
                badgeTone: CadenceChipTone.neutral,
              )
            else ...[
              Row(
                children: [
                  Expanded(
                    child: _StatTile(
                      label: l10n.t('usageToday'),
                      value: formatTokens(log.dayFor(today).totalTokens),
                      caption:
                          '${log.dayFor(today).calls} ${l10n.t('usageCalls')}',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _StatTile(
                      label: l10n.t('usageLast7Days'),
                      value: formatTokens(log.tokensInLastDays(7)),
                      caption: l10n.t('usageTokens'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _StatTile(
                      label: l10n.t('usageAllTime'),
                      value: formatTokens(log.totalTokens),
                      caption: '${log.totalCalls} ${l10n.t('usageCalls')}',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final entry in log.byTier.entries)
                    CadenceStatusChip(
                      label: '${entry.key}: ${formatTokens(entry.value)}',
                      tone: entry.key == 'local'
                          ? CadenceChipTone.success
                          : (entry.key == 'strong'
                                ? CadenceChipTone.warning
                                : CadenceChipTone.neutral),
                    ),
                ],
              ),
              const SizedBox(height: 20),

              Text(
                l10n.t('usageByModel'),
                style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 8),
              for (final entry in byModel)
                _UsageRow(
                  title: entry.model,
                  subtitle: entry.provider,
                  total: entry.totalTokens,
                  maxTotal: byModel.first.totalTokens,
                  detail:
                      '${formatTokens(entry.promptTokens)} in · '
                      '${formatTokens(entry.completionTokens)} out · '
                      '${entry.calls} calls',
                ),

              const SizedBox(height: 20),
              Text(
                l10n.t('usageByDay'),
                style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
              ),
              const SizedBox(height: 8),
              for (final day in log.recent)
                if (day.entries.isNotEmpty)
                  _UsageRow(
                    title: day.date == today ? '${day.date} (today)' : day.date,
                    subtitle:
                        '${day.entries.length} model'
                        '${day.entries.length == 1 ? '' : 's'}',
                    total: day.totalTokens,
                    maxTotal: log.recent
                        .map((d) => d.totalTokens)
                        .fold(1, (a, b) => a > b ? a : b),
                    detail:
                        '${formatTokens(day.promptTokens)} in · '
                        '${formatTokens(day.completionTokens)} out · '
                        '${day.calls} calls',
                  ),
            ],
          ],
        );
      },
    );
  }

  Future<void> _confirmReset(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.t('usageResetTitle')),
        content: Text(l10n.t('usageResetBody')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.t('commonReset')),
          ),
        ],
      ),
    );
    if (confirmed ?? false) {
      await ref.read(usageControllerProvider.notifier).reset();
    }
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.value,
    required this.caption,
  });

  final String label;
  final String value;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: c.surfaceContainer,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: CadenceTypography.bodySm.copyWith(
              color: c.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            caption,
            style: CadenceTypography.bodySm.copyWith(
              color: c.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _UsageRow extends StatelessWidget {
  const _UsageRow({
    required this.title,
    required this.subtitle,
    required this.total,
    required this.maxTotal,
    required this.detail,
  });

  final String title;
  final String subtitle;
  final int total;
  final int maxTotal;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final fraction = maxTotal <= 0 ? 0.0 : (total / maxTotal).clamp(0.0, 1.0);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: c.surfaceContainerLow,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
          border: Border.all(color: c.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    overflow: TextOverflow.ellipsis,
                    style: CadenceTypography.bodyMd.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  UsageScreen.formatTokens(total),
                  style: CadenceTypography.bodyMd.copyWith(color: c.onSurface),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 4,
                backgroundColor: c.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation<Color>(c.primary),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '$subtitle · $detail',
              style: CadenceTypography.bodySm.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
