import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/errors/error_alert_center.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/engine_controller.dart';
import 'health_check_service.dart';

class HealthCheckScreen extends ConsumerWidget {
  const HealthCheckScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final reportAsync = ref.watch(healthCheckControllerProvider);
    final alertHistory = ref.watch(
      errorAlertCenterProvider.select((s) => s.history),
    );

    final body = reportAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: CadenceStateCard(
          title: 'Health check failed',
          description: err.toString(),
          badgeLabel: 'Error',
          badgeTone: CadenceChipTone.error,
          icon: Icons.error_outline,
        ),
      ),
      data: (report) {
        final bannerTone = report.redCount > 0
            ? CadenceChipTone.error
            : (report.amberCount > 0
                  ? CadenceChipTone.warning
                  : CadenceChipTone.success);
        final bannerTitle = report.isAllGreen
            ? 'All good'
            : '${report.issueCount} ${report.issueCount == 1 ? 'issue' : 'issues'}';

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!embedded) ...[
              Row(
                children: [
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
                  Expanded(
                    child: Text(
                      'Permission Health Check',
                      style: CadenceTypography.headlineMd.copyWith(
                        color: c.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: c.surfaceContainer,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(color: c.outlineVariant),
              ),
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      CadenceStatusChip(
                        label: bannerTitle,
                        icon: report.isAllGreen
                            ? Icons.check_circle_outline
                            : Icons.warning_amber_rounded,
                        tone: bannerTone,
                      ),
                      Text(
                        '${report.greenCount}/${report.items.length} OK',
                        style: CadenceTypography.bodyMd.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  CadenceButton(
                    label: 'Check now',
                    icon: Icons.refresh,
                    onPressed: () => ref
                        .read(healthCheckControllerProvider.notifier)
                        .runCheck(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            for (final item in report.items)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _HealthItemCard(item: item),
              ),
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(color: c.outlineVariant),
              ),
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                title: Text(
                  'Recent Alert History (${alertHistory.length})',
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                ),
                children: [
                  if (alertHistory.isEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'No recorded alerts.',
                        style: CadenceTypography.bodyMd.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    for (final alert in alertHistory.take(10))
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.error_outline, size: 16, color: c.error),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    alert.title,
                                    style: CadenceTypography.labelLg.copyWith(
                                      color: c.onSurface,
                                    ),
                                  ),
                                  Text(
                                    alert.message,
                                    style: CadenceTypography.bodySm.copyWith(
                                      color: c.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                ],
              ),
            ),
          ],
        );
      },
    );

    return Material(type: MaterialType.transparency, child: body);
  }
}

class _HealthItemCard extends ConsumerWidget {
  const _HealthItemCard({required this.item});

  final HealthCheckItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final (tone, statusLabel) = switch (item.status) {
      HealthStatus.green => (CadenceChipTone.success, 'Green'),
      HealthStatus.amber => (CadenceChipTone.warning, 'Amber'),
      HealthStatus.red => (CadenceChipTone.error, 'Red'),
    };

    Future<void> handleAction() async {
      final engineNotifier = ref.read(engineControllerProvider.notifier);
      final healthNotifier = ref.read(healthCheckControllerProvider.notifier);
      switch (item.id) {
        case 'storage':
          context.go('/storage');
          return;
        case 'engine':
          await engineNotifier.restartEngine();
        case 'router_key':
          context.go('/settings/models');
          return;
        case 'battery':
          await engineNotifier.requestBatteryOptimizationExemption();
      }
      if (!context.mounted) return;
      await healthNotifier.runCheck();
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceContainer,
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
                  item.title,
                  style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
                ),
              ),
              CadenceStatusChip(label: statusLabel, tone: tone),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            item.detail,
            style: CadenceTypography.bodyMd.copyWith(color: c.onSurfaceVariant),
          ),
          if (item.actionLabel != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                CadenceButton(
                  label: item.actionLabel!,
                  onPressed: handleAction,
                ),
                CadenceButton(
                  label: 'Re-check',
                  variant: CadenceButtonVariant.secondary,
                  onPressed: () => ref
                      .read(healthCheckControllerProvider.notifier)
                      .runCheck(),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
