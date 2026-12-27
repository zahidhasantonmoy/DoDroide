import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_alert_center.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import '../../engine/engine_controller.dart';
import '../../engine/task_scheduler.dart';
import 'todo_board_controller.dart';

class TasksBackboneScreen extends ConsumerStatefulWidget {
  const TasksBackboneScreen({super.key});

  @override
  ConsumerState<TasksBackboneScreen> createState() =>
      _TasksBackboneScreenState();
}

class _TasksBackboneScreenState extends ConsumerState<TasksBackboneScreen> {
  final _taskTitleCtrl = TextEditingController();
  final _todoCtrl = TextEditingController();
  final _schedTitleCtrl = TextEditingController();
  final _cronCtrl = TextEditingController(text: '0 9 * * *');
  bool _wifiOnly = true;
  bool _chargingOnly = false;

  @override
  void dispose() {
    _taskTitleCtrl.dispose();
    _todoCtrl.dispose();
    _schedTitleCtrl.dispose();
    _cronCtrl.dispose();
    super.dispose();
  }

  void _addTodo() {
    final title = _todoCtrl.text.trim();
    if (title.isEmpty) return;
    ref.read(todoBoardControllerProvider.notifier).add(title);
    _todoCtrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final engineAsync = ref.watch(engineControllerProvider);
    // An unreadable board degrades to an empty one rather than taking the
    // whole Tasks screen down with it.
    final board =
        ref.watch(todoBoardControllerProvider).valueOrNull ?? const TodoBoard();

    return engineAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: CadenceStateCard(
          title: 'Engine error',
          description: err.toString(),
          badgeLabel: 'Offline',
          badgeTone: CadenceChipTone.error,
          icon: Icons.error_outline,
        ),
      ),
      data: (engine) {
        final healthTone = switch (engine.health) {
          EngineHealth.healthy => CadenceChipTone.success,
          EngineHealth.starting ||
          EngineHealth.restarting => CadenceChipTone.warning,
          EngineHealth.offline => CadenceChipTone.error,
        };

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Engine, Tasks & Scheduler',
              style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: c.surfaceContainer,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(color: c.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      CadenceStatusChip(
                        label: '127.0.0.1:${engine.port}',
                        icon: Icons.circle,
                        tone: healthTone,
                      ),
                      const CadenceStatusChip(
                        label: 'Token Auth Active',
                        icon: Icons.lock_outline,
                        tone: CadenceChipTone.primary,
                      ),
                      CadenceStatusChip(
                        label: engine.ignoringBatteryOpt
                            ? 'Battery: Unrestricted'
                            : 'Battery: Restricted',
                        tone: engine.ignoringBatteryOpt
                            ? CadenceChipTone.success
                            : CadenceChipTone.warning,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      CadenceButton(
                        label: 'Restart engine',
                        icon: Icons.refresh,
                        variant: CadenceButtonVariant.secondary,
                        onPressed: () => ref
                            .read(engineControllerProvider.notifier)
                            .restartEngine(),
                      ),
                      CadenceButton(
                        label: 'Test approval notif',
                        icon: Icons.notifications_active_outlined,
                        variant: CadenceButtonVariant.secondary,
                        onPressed: () => ref
                            .read(engineControllerProvider.notifier)
                            .testApprovalNotification(),
                      ),
                      if (!engine.ignoringBatteryOpt)
                        CadenceButton(
                          label: 'Disable battery limit',
                          icon: Icons.battery_saver_outlined,
                          onPressed: () => ref
                              .read(engineControllerProvider.notifier)
                              .requestBatteryOptimizationExemption(),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Task Queue (${engine.queuedTasks.length})',
              style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _taskTitleCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Quick task title…',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                CadenceButton(
                  label: 'Queue',
                  icon: Icons.add,
                  onPressed: () {
                    final title = _taskTitleCtrl.text.trim();
                    if (title.isEmpty) return;
                    ref
                        .read(engineControllerProvider.notifier)
                        .enqueueTask(title: title, prompt: title);
                    _taskTitleCtrl.clear();
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final task in engine.queuedTasks)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Container(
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
                      Expanded(
                        child: Text(
                          task.title,
                          style: CadenceTypography.bodyMd.copyWith(
                            color: c.onSurface,
                          ),
                        ),
                      ),
                      CadenceStatusChip(
                        label: task.status.name,
                        tone: CadenceChipTone.neutral,
                      ),
                      if (task.status == QueuedTaskStatus.pending)
                        IconButton(
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          onPressed: () => ref
                              .read(engineControllerProvider.notifier)
                              .cancelTask(task.id),
                          icon: Icon(Icons.close, size: 18, color: c.error),
                        ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${l10n.t('tasksTodoBoard')} (${board.length})',
                    style: CadenceTypography.titleLg.copyWith(
                      color: c.onSurface,
                    ),
                  ),
                ),
                if (board.countOf(TodoStatus.done) > 0)
                  TextButton(
                    onPressed: () => ref
                        .read(todoBoardControllerProvider.notifier)
                        .clearCompleted(),
                    child: Text(
                      l10n.t('tasksClearDone'),
                      style: CadenceTypography.bodySm.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _todoCtrl,
                    decoration: InputDecoration(
                      hintText: l10n.t('tasksAddItem'),
                    ),
                    onSubmitted: (_) => _addTodo(),
                  ),
                ),
                const SizedBox(width: 8),
                CadenceButton(
                  label: l10n.t('commonAdd'),
                  icon: Icons.check_box_outlined,
                  onPressed: _addTodo,
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final todo in board.items)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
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
                      Expanded(
                        child: Text(
                          todo.title,
                          style: CadenceTypography.bodyMd.copyWith(
                            color: todo.status == TodoStatus.done
                                ? c.onSurfaceVariant
                                : c.onSurface,
                            decoration: todo.status == TodoStatus.done
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: () => ref
                            .read(todoBoardControllerProvider.notifier)
                            .cycleStatus(todo.id),
                        child: CadenceStatusChip(
                          label: switch (todo.status) {
                            TodoStatus.todo => l10n.t('tasksStatusTodo'),
                            TodoStatus.doing => l10n.t('tasksStatusDoing'),
                            TodoStatus.done => l10n.t('tasksStatusDone'),
                          },
                          tone: switch (todo.status) {
                            TodoStatus.todo => CadenceChipTone.neutral,
                            TodoStatus.doing => CadenceChipTone.warning,
                            TodoStatus.done => CadenceChipTone.success,
                          },
                        ),
                      ),
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: 44,
                          minHeight: 44,
                        ),
                        onPressed: () => ref
                            .read(todoBoardControllerProvider.notifier)
                            .remove(todo.id),
                        icon: Icon(
                          Icons.delete_outline,
                          size: 18,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Text(
              'Schedules (${engine.schedules.length})',
              style: CadenceTypography.titleLg.copyWith(color: c.onSurface),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                border: Border.all(color: c.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _schedTitleCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Schedule title (e.g. Daily API check)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _cronCtrl,
                    style: CadenceTypography.monoMd.copyWith(
                      color: c.onSurface,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Cron (min hour dom mon dow)',
                      hintText: '0 9 * * *',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    children: [
                      FilterChip(
                        label: const Text('Wi-Fi only'),
                        selected: _wifiOnly,
                        onSelected: (v) => setState(() => _wifiOnly = v),
                      ),
                      FilterChip(
                        label: const Text('Charging only'),
                        selected: _chargingOnly,
                        onSelected: (v) => setState(() => _chargingOnly = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: CadenceButton(
                      label: 'Add schedule',
                      icon: Icons.schedule,
                      onPressed: () async {
                        final title = _schedTitleCtrl.text.trim();
                        final expr = _cronCtrl.text.trim();
                        if (title.isEmpty || expr.isEmpty) return;
                        try {
                          await ref
                              .read(engineControllerProvider.notifier)
                              .addSchedule(
                                title: title,
                                prompt: title,
                                kind: ScheduleKind.cron,
                                expression: expr,
                                wifiOnly: _wifiOnly,
                                chargingOnly: _chargingOnly,
                              );
                          _schedTitleCtrl.clear();
                        } catch (e) {
                          ref
                              .read(errorAlertCenterProvider.notifier)
                              .report(
                                category: ErrorCategory.unknown,
                                severity: ErrorSeverity.warning,
                                title: 'Invalid schedule',
                                message: e.toString(),
                              );
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            for (final s in engine.schedules)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: c.surfaceContainer,
                    borderRadius: BorderRadius.circular(
                      CadenceSpacing.radiusSm,
                    ),
                    border: Border.all(color: c.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.title,
                              style: CadenceTypography.titleMd.copyWith(
                                color: c.onSurface,
                              ),
                            ),
                            Text(
                              '${s.expression}${s.wifiOnly ? ' · Wi-Fi' : ''}${s.chargingOnly ? ' · Charging' : ''}',
                              style: CadenceTypography.monoSm.copyWith(
                                color: c.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Run now',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: () => ref
                            .read(engineControllerProvider.notifier)
                            .triggerSchedule(s.id),
                        icon: Icon(Icons.play_arrow, color: c.primary),
                      ),
                      IconButton(
                        tooltip: 'Delete',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: () => ref
                            .read(engineControllerProvider.notifier)
                            .deleteSchedule(s.id),
                        icon: Icon(Icons.delete_outline, color: c.error),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
