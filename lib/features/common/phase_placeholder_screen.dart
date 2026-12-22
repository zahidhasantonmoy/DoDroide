import 'package:flutter/material.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/widgets/cadence_widgets.dart';

class PhasePlaceholderScreen extends StatelessWidget {
  const PhasePlaceholderScreen({
    super.key,
    required this.titleKey,
    required this.phaseLabel,
    required this.icon,
  });

  final String titleKey;
  final String phaseLabel;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: CadenceStateCard(
            title: l10n.t(titleKey),
            description:
                'Scheduled in $phaseLabel of the DoDroide build roadmap.',
            badgeLabel: phaseLabel,
            badgeTone: CadenceChipTone.primary,
            icon: icon,
          ),
        ),
      ),
    );
  }
}
