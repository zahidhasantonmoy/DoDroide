import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';

/// Persisted state for the 7-step skippable, resumable **Onboarding wizard** (Feature K).
@immutable
class OnboardingState {
  const OnboardingState({
    this.completedSteps = const {},
    this.currentStep = 0,
    this.finished = false,
    this.restoredFromBackup = false,
  });

  static const int totalSteps = 7;
  static const List<String> stepLabels = [
    'Welcome',
    'Language',
    'Project',
    'Model setup',
    'Permissions',
    'PC Mode intro',
    'First goal',
  ];

  final Set<int> completedSteps;
  final int currentStep;
  final bool finished;
  final bool restoredFromBackup;

  bool get shouldPromptNotificationPermission =>
      finished || completedSteps.contains(4) || currentStep >= 4;

  OnboardingState markStepDone(int step, {bool advance = true}) {
    final nextDone = {...completedSteps, step};
    final nextStep = advance
        ? (step + 1).clamp(0, totalSteps - 1)
        : currentStep;
    return OnboardingState(
      completedSteps: nextDone,
      currentStep: nextStep,
      finished: nextDone.length >= totalSteps,
      restoredFromBackup: restoredFromBackup,
    );
  }

  /// After restoring from a Backup bundle, skip every step except Project (step 2).
  OnboardingState applyPostBackupRestore() => const OnboardingState(
    completedSteps: {0, 1, 3, 4, 5, 6},
    currentStep: 2,
    finished: false,
    restoredFromBackup: true,
  );

  OnboardingState resetForRerun() => const OnboardingState();

  Map<String, dynamic> toJson() => {
    'completedSteps': completedSteps.toList()..sort(),
    'currentStep': currentStep,
    'finished': finished,
    'restoredFromBackup': restoredFromBackup,
  };

  factory OnboardingState.fromJson(Map<String, dynamic> json) =>
      OnboardingState(
        completedSteps: ((json['completedSteps'] as List?) ?? const [])
            .map((e) => (e as num).toInt())
            .toSet(),
        currentStep: (json['currentStep'] as num?)?.toInt() ?? 0,
        finished: json['finished'] == true,
        restoredFromBackup: json['restoredFromBackup'] == true,
      );

  Future<void> saveToFile(File file) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(toJson()), flush: true);
  }

  static Future<OnboardingState> loadFromFile(File file) async {
    if (!await file.exists()) return const OnboardingState();
    try {
      return OnboardingState.fromJson(
        jsonDecode(await file.readAsString()) as Map<String, dynamic>,
      );
    } catch (_) {
      return const OnboardingState();
    }
  }
}
