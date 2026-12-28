import 'package:flutter/material.dart';
import '../theme/cadence_theme.dart';
import '../theme/cadence_typography.dart';

/// Pulsing live status dot for active Engine / PC Mode / Autopilot chips.
/// Respects [MediaQuery.disableAnimationsOf] automatically.
class CadencePulseDot extends StatefulWidget {
  const CadencePulseDot({
    super.key,
    required this.color,
    this.size = 7,
    this.active = true,
  });

  final Color color;
  final double size;
  final bool active;

  @override
  State<CadencePulseDot> createState() => _CadencePulseDotState();
}

class _CadencePulseDotState extends State<CadencePulseDot>
    with SingleTickerProviderStateMixin {
  AnimationController? _ctrl;

  @override
  void initState() {
    super.initState();
    _syncController();
  }

  @override
  void didUpdateWidget(covariant CadencePulseDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _syncController();
    }
  }

  void _syncController() {
    if (widget.active) {
      _ctrl ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1400),
      );
      if (!_ctrl!.isAnimating) _ctrl!.repeat();
    } else {
      _ctrl?.stop();
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!widget.active || reduceMotion || _ctrl == null) {
      return Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          color: widget.color,
          shape: BoxShape.circle,
        ),
      );
    }

    return SizedBox(
      width: widget.size * 2,
      height: widget.size * 2,
      child: AnimatedBuilder(
        animation: _ctrl!,
        builder: (context, _) {
          final t = _ctrl!.value;
          final ringScale = 1.0 + (t * 1.15);
          final ringOpacity = (1.0 - t) * 0.55;
          return Stack(
            alignment: Alignment.center,
            children: [
              Transform.scale(
                scale: ringScale,
                child: Container(
                  width: widget.size,
                  height: widget.size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withValues(alpha: ringOpacity),
                  ),
                ),
              ),
              Container(
                width: widget.size,
                height: widget.size,
                decoration: BoxDecoration(
                  color: widget.color,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: widget.color.withValues(alpha: 0.45),
                      blurRadius: 6,
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Animated 3-dot wave indicator showing the agent or sync is actively working.
class CadenceThinkingIndicator extends StatefulWidget {
  const CadenceThinkingIndicator({
    super.key,
    this.label = 'Working…',
    this.color,
  });

  final String label;
  final Color? color;

  @override
  State<CadenceThinkingIndicator> createState() =>
      _CadenceThinkingIndicatorState();
}

class _CadenceThinkingIndicatorState extends State<CadenceThinkingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final dotColor = widget.color ?? c.primary;
    final reduce = MediaQuery.disableAnimationsOf(context);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: reduce
                ? Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  )
                : AnimatedBuilder(
                    animation: _ctrl,
                    builder: (context, _) {
                      final phase = (_ctrl.value - (i * 0.18)) % 1.0;
                      final bounce = phase < 0.5
                          ? (phase * 2)
                          : ((1.0 - phase) * 2);
                      return Transform.translate(
                        offset: Offset(0, -3.5 * bounce),
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: dotColor.withValues(
                              alpha: 0.45 + (0.55 * bounce),
                            ),
                            shape: BoxShape.circle,
                          ),
                        ),
                      );
                    },
                  ),
          ),
        const SizedBox(width: 4),
        Text(
          widget.label,
          style: CadenceTypography.labelSm.copyWith(color: c.onSurfaceVariant),
        ),
      ],
    );
  }
}

enum CadenceToastTone { info, success, warning, error, sync }

/// Displays a floating, severity-coded toast with an icon and smooth entry.
void showCadenceToast(
  BuildContext context,
  String message, {
  CadenceToastTone tone = CadenceToastTone.info,
  IconData? icon,
  Duration duration = const Duration(seconds: 3),
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final c = context.cadence;
  final (accent, defaultIcon) = switch (tone) {
    CadenceToastTone.success => (c.success, Icons.check_circle_outline),
    CadenceToastTone.warning => (c.warning, Icons.warning_amber_rounded),
    CadenceToastTone.error => (c.error, Icons.error_outline),
    CadenceToastTone.sync => (c.modeGoal, Icons.sync_rounded),
    CadenceToastTone.info => (c.primary, Icons.info_outline),
  };

  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: duration,
        backgroundColor: c.surfaceContainerHigh,
        elevation: 6,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
          side: BorderSide(color: accent.withValues(alpha: 0.65), width: 1.2),
        ),
        content: Row(
          children: [
            Icon(icon ?? defaultIcon, size: 18, color: accent),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: CadenceTypography.bodyMd.copyWith(color: c.onSurface),
              ),
            ),
          ],
        ),
      ),
    );
}

/// Polished empty state with a glowing icon badge, title, subtitle, and optional CTA.
class CadenceEmptyState extends StatelessWidget {
  const CadenceEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.accentColor,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? accentColor;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final accent = accentColor ?? c.primary;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent.withValues(alpha: 0.14),
                border: Border.all(color: accent.withValues(alpha: 0.35)),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.18),
                    blurRadius: 18,
                  ),
                ],
              ),
              child: Icon(icon, size: 26, color: accent),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: CadenceTypography.titleMd.copyWith(color: c.onSurface),
            ),
            if (subtitle != null && subtitle!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: CadenceTypography.bodySm.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: 14),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
