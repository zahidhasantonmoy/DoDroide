import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:dodroide/features/setup/onboarding_state.dart';

void main() {
  test('OnboardingState supports skip, resume, post-backup restore skip, and re-run', () async {
    final tmp = await Directory.systemTemp.createTemp('dd_p7_onb_');
    try {
      final f = File('${tmp.path}/onboarding.json');
      var st = const OnboardingState();
      expect(st.shouldPromptNotificationPermission, isFalse);

      st = st.markStepDone(0).markStepDone(1).markStepDone(2).markStepDone(3);
      expect(st.currentStep, 4);
      expect(st.shouldPromptNotificationPermission, isTrue);

      await st.saveToFile(f);
      final loaded = await OnboardingState.loadFromFile(f);
      expect(loaded.completedSteps, {0, 1, 2, 3});
      expect(loaded.currentStep, 4);

      final afterRestore = loaded.applyPostBackupRestore();
      expect(afterRestore.currentStep, 2); // Project selection only
      expect(afterRestore.restoredFromBackup, isTrue);

      final rerun = afterRestore.resetForRerun();
      expect(rerun.completedSteps, isEmpty);
      expect(rerun.currentStep, 0);
    } finally {
      await tmp.delete(recursive: true);
    }
  });

  test('All 12 hardening Maestro flows exist', () {
    const flows = [
      '01_process_death_resume.yaml',
      '02_oem_guide.yaml',
      '03_conflict_dialog.yaml',
      '04_vault_redaction.yaml',
      '05_backup_restore.yaml',
      '06_storage_repo_health.yaml',
      '07_ci_round_trip.yaml',
      '08_performance_mode.yaml',
      '09_update_guard.yaml',
      '10_network_pause.yaml',
      '11_diagnostics_live.yaml',
      '12_onboarding_wizard.yaml',
    ];
    for (final name in flows) {
      expect(
        File('maestro/hardening/$name').existsSync(),
        isTrue,
        reason: 'Missing maestro/hardening/$name',
      );
    }
  });
}
