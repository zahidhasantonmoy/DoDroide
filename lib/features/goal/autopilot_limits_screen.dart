import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import 'goal_controller.dart';

/// Stitch Screen 5: **Autopilot Limits** (`/settings/autopilot`).
class AutopilotLimitsScreen extends ConsumerStatefulWidget {
  const AutopilotLimitsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<AutopilotLimitsScreen> createState() =>
      _AutopilotLimitsScreenState();
}

class _AutopilotLimitsScreenState extends ConsumerState<AutopilotLimitsScreen> {
  final _patternCtrl = TextEditingController();
  bool _allowlistExpanded = true;

  @override
  void dispose() {
    _patternCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final goalState = ref.watch(goalControllerProvider);
    final notifier = ref.read(goalControllerProvider.notifier);
    final b = goalState.defaultBudget;
    final u = goalState.defaultUnattended;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (!widget.embedded) ...[
          Row(
            children: [
              IconButton(
                onPressed: () => context.go('/settings'),
                icon: Icon(Icons.arrow_back, color: c.onSurface),
              ),
              Expanded(
                child: Text(
                  l10n.t('goalAutopilotLimits'),
                  style: CadenceTypography.headlineMd.copyWith(
                    color: c.onSurface,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],

        const _GroupHeader(title: 'Budgets'),
        _StepperRow(
          label: 'Max tasks',
          value: '${b.maxTasks}',
          onDec: () => notifier.updateDefaults(
            budget: b.copyWith(maxTasks: (b.maxTasks - 1).clamp(1, 50)),
          ),
          onInc: () => notifier.updateDefaults(
            budget: b.copyWith(maxTasks: (b.maxTasks + 1).clamp(1, 50)),
          ),
        ),
        _StepperRow(
          label: 'Max steps per task',
          value: '${b.maxStepsPerTask}',
          onDec: () => notifier.updateDefaults(
            budget: b.copyWith(
              maxStepsPerTask: (b.maxStepsPerTask - 5).clamp(5, 100),
            ),
          ),
          onInc: () => notifier.updateDefaults(
            budget: b.copyWith(
              maxStepsPerTask: (b.maxStepsPerTask + 5).clamp(5, 100),
            ),
          ),
        ),
        _StepperRow(
          label: 'Max retries per task',
          value: '${b.maxRetries}',
          onDec: () => notifier.updateDefaults(
            budget: b.copyWith(maxRetries: (b.maxRetries - 1).clamp(0, 5)),
          ),
          onInc: () => notifier.updateDefaults(
            budget: b.copyWith(maxRetries: (b.maxRetries + 1).clamp(0, 5)),
          ),
        ),
        _StepperRow(
          label: 'Token budget',
          value: '${b.tokenBudget ~/ 1000}k',
          onDec: () => notifier.updateDefaults(
            budget: b.copyWith(
              tokenBudget: (b.tokenBudget - 50000).clamp(50000, 2000000),
            ),
          ),
          onInc: () => notifier.updateDefaults(
            budget: b.copyWith(
              tokenBudget: (b.tokenBudget + 50000).clamp(50000, 2000000),
            ),
          ),
        ),
        _StepperRow(
          label: 'Per-worker budget',
          value: '${b.perWorkerTokenBudget ~/ 1000}k',
          onDec: () => notifier.updateDefaults(
            budget: b.copyWith(
              perWorkerTokenBudget:
                  (b.perWorkerTokenBudget - 25000).clamp(25000, 1000000),
            ),
          ),
          onInc: () => notifier.updateDefaults(
            budget: b.copyWith(
              perWorkerTokenBudget:
                  (b.perWorkerTokenBudget + 25000).clamp(25000, 1000000),
            ),
          ),
        ),
        _StepperRow(
          label: 'Deadline (minutes)',
          value: '${b.deadlineMinutes} min',
          onDec: () => notifier.updateDefaults(
            budget: b.copyWith(
              deadlineMinutes: (b.deadlineMinutes - 15).clamp(15, 480),
            ),
          ),
          onInc: () => notifier.updateDefaults(
            budget: b.copyWith(
              deadlineMinutes: (b.deadlineMinutes + 15).clamp(15, 480),
            ),
          ),
        ),
        _StepperRow(
          label: 'Max parallel workers',
          value: '${goalState.defaultMaxWorkers}',
          onDec: () =>
              notifier.updateDefaults(maxWorkers: goalState.defaultMaxWorkers - 1),
          onInc: () =>
              notifier.updateDefaults(maxWorkers: goalState.defaultMaxWorkers + 1),
        ),
        const SizedBox(height: 16),

        const _GroupHeader(title: 'Unattended Mode'),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
            border: Border.all(
              color: u.enabled ? c.modeGoal : c.outlineVariant,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Enable Unattended Mode',
                          style: CadenceTypography.titleSm.copyWith(
                            color: c.onSurface,
                          ),
                        ),
                        Text(
                          'Auto-approves allowlisted Tier-1 actions within risk threshold.',
                          style: CadenceTypography.bodySm.copyWith(
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: u.enabled,
                    activeColor: c.modeGoal,
                    onChanged: (v) => notifier.toggleUnattended(v),
                  ),
                ],
              ),
              const Divider(height: 20),
              Text(
                'Risk threshold: ${u.riskThreshold}',
                style: CadenceTypography.labelSm.copyWith(color: c.onSurface),
              ),
              Slider(
                value: u.riskThreshold.toDouble(),
                min: 0,
                max: 100,
                divisions: 20,
                activeColor: c.modeGoal,
                onChanged: (v) => notifier.updateDefaults(
                  unattended: u.copyWith(riskThreshold: v.round()),
                ),
              ),
              InkWell(
                onTap: () =>
                    setState(() => _allowlistExpanded = !_allowlistExpanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Text(
                        'Allowlist (${u.allowlist.length} patterns)',
                        style: CadenceTypography.labelSm.copyWith(
                          color: c.onSurface,
                        ),
                      ),
                      const Spacer(),
                      Icon(
                        _allowlistExpanded
                            ? Icons.expand_less
                            : Icons.expand_more,
                        size: 18,
                        color: c.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
              if (_allowlistExpanded) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final pat in u.allowlist)
                      InputChip(
                        label: Text(pat, style: CadenceTypography.monoSm),
                        onDeleted: () => notifier.updateDefaults(
                          unattended: u.copyWith(
                            allowlist:
                                u.allowlist.where((p) => p != pat).toList(),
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
                        controller: _patternCtrl,
                        decoration: const InputDecoration(
                          hintText: 'e.g. dart format *',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    CadenceButton(
                      label: l10n.t('commonAdd'),
                      onPressed: () {
                        final pat = _patternCtrl.text.trim();
                        if (pat.isEmpty) return;
                        _patternCtrl.clear();
                        if (!u.allowlist.contains(pat)) {
                          notifier.updateDefaults(
                            unattended: u.copyWith(
                              allowlist: [...u.allowlist, pat],
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        const _GroupHeader(title: 'Safety'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Pause below 15% battery'),
          value: goalState.defaultPauseOnLowBattery,
          activeColor: c.modeGoal,
          onChanged: (v) => notifier.updateDefaults(pauseOnLowBattery: v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Linear mode if Supervisor fails'),
          subtitle: const Text(
            'Opt-in: advances verified tasks flagged unreviewed.',
          ),
          value: goalState.defaultLinearMode,
          activeColor: c.modeGoal,
          onChanged: (v) => notifier.updateDefaults(linearMode: v),
        ),
        const CadenceStateCard(
          title: 'Hard stops (Tier-2)',
          description:
              'rm -rf outside project, pushes to main/master, SecretGuard hits, credential ops, disabling guards, system installs, and exfiltration are NEVER auto-approved.',
          badgeLabel: 'Locked',
          badgeTone: CadenceChipTone.error,
          icon: Icons.gpp_bad_outlined,
        ),
        const SizedBox(height: 16),

        const _GroupHeader(title: 'Model routing'),
        CadenceStateCard(
          title: 'Role-bound 20-key pool',
          description:
              'Worker pool, Supervisor, and Verifier use distinct first-choice providers with round-robin failover.',
          actions: [
            CadenceButton(
              label: l10n.t('settingsModelsKeys'),
              variant: CadenceButtonVariant.secondary,
              onPressed: () => context.go('/settings/models'),
            ),
          ],
        ),
      ],
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title,
        style: CadenceTypography.titleSm.copyWith(
          color: context.cadence.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _StepperRow extends StatelessWidget {
  const _StepperRow({
    required this.label,
    required this.value,
    required this.onDec,
    required this.onInc,
  });

  final String label;
  final String value;
  final VoidCallback onDec;
  final VoidCallback onInc;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: CadenceTypography.bodyMd.copyWith(color: c.onSurface),
            ),
          ),
          IconButton(
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            padding: EdgeInsets.zero,
            onPressed: onDec,
            icon: Icon(Icons.remove, size: 18, color: c.onSurfaceVariant),
          ),
          SizedBox(
            width: 58,
            child: Text(
              value,
              textAlign: TextAlign.center,
              style: CadenceTypography.monoSm.copyWith(color: c.onSurface),
            ),
          ),
          IconButton(
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            padding: EdgeInsets.zero,
            onPressed: onInc,
            icon: Icon(Icons.add, size: 18, color: c.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
