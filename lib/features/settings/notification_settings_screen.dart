import 'package:flutter/material.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../engine/notifications/notification_policy.dart';

/// Stitch Screen: **Notifications** (`Settings → Notifications`, §4).
class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key, this.initial});

  final NotificationPolicyConfig? initial;

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState
    extends State<NotificationSettingsScreen> {
  late NotificationPolicyConfig _cfg =
      widget.initial ?? const NotificationPolicyConfig();

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Notifications',
          style: CadenceTypography.headlineMd.copyWith(color: c.onSurface),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          title: const Text('Goal progress (low)'),
          value: _cfg.enableGoalProgress,
          onChanged: (v) =>
              setState(() => _cfg = _cfg.copyWith(enableGoalProgress: v)),
        ),
        SwitchListTile(
          title: const Text('Approvals (high)'),
          subtitle: const Text('Always breaks quiet hours'),
          value: _cfg.enableApprovals,
          onChanged: (v) =>
              setState(() => _cfg = _cfg.copyWith(enableApprovals: v)),
        ),
        SwitchListTile(
          title: const Text('Done (default)'),
          subtitle: const Text('Always breaks quiet hours'),
          value: _cfg.enableDone,
          onChanged: (v) => setState(() => _cfg = _cfg.copyWith(enableDone: v)),
        ),
        SwitchListTile(
          title: const Text('Voice (default)'),
          value: _cfg.enableVoice,
          onChanged: (v) =>
              setState(() => _cfg = _cfg.copyWith(enableVoice: v)),
        ),
        const Divider(),
        SwitchListTile(
          title: Text(
            'Quiet hours (${_cfg.quietStartHour}:00–0${_cfg.quietEndHour}:00)',
          ),
          subtitle: const Text(
            'Suppresses non-critical alerts & Web Remote toasts overnight.',
          ),
          value: _cfg.quietHoursEnabled,
          onChanged: (v) =>
              setState(() => _cfg = _cfg.copyWith(quietHoursEnabled: v)),
        ),
      ],
    );
  }
}
