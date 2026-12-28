import 'package:flutter/foundation.dart';

/// Channel importance categories (§4).
enum NotificationKind {
  goalProgress, // low
  approvals, // high (always breaks quiet hours)
  done, // default (always breaks quiet hours)
  voice, // default
}

@immutable
class NotificationPolicyConfig {
  const NotificationPolicyConfig({
    this.quietHoursEnabled = true,
    this.quietStartHour = 23,
    this.quietEndHour = 7,
    this.enableGoalProgress = true,
    this.enableApprovals = true,
    this.enableDone = true,
    this.enableVoice = true,
  });

  final bool quietHoursEnabled;
  final int quietStartHour;
  final int quietEndHour;
  final bool enableGoalProgress;
  final bool enableApprovals;
  final bool enableDone;
  final bool enableVoice;

  /// Checks whether [at] falls inside the quiet-hours window (handles overnight wrap).
  bool isInQuietHours(DateTime at) {
    if (!quietHoursEnabled) return false;
    final h = at.hour;
    if (quietStartHour == quietEndHour) return false;
    if (quietStartHour > quietEndHour) {
      return h >= quietStartHour || h < quietEndHour;
    }
    return h >= quietStartHour && h < quietEndHour;
  }

  /// Determines whether a phone notification or Web Remote browser toast should fire (§4).
  bool shouldDeliver(NotificationKind kind, {DateTime? at}) {
    final enabled = switch (kind) {
      NotificationKind.goalProgress => enableGoalProgress,
      NotificationKind.approvals => enableApprovals,
      NotificationKind.done => enableDone,
      NotificationKind.voice => enableVoice,
    };
    if (!enabled) return false;

    // Approvals and Done ALWAYS break quiet hours (time-sensitive by design).
    if (kind == NotificationKind.approvals || kind == NotificationKind.done) {
      return true;
    }

    return !isInQuietHours(at ?? DateTime.now());
  }

  NotificationPolicyConfig copyWith({
    bool? quietHoursEnabled,
    int? quietStartHour,
    int? quietEndHour,
    bool? enableGoalProgress,
    bool? enableApprovals,
    bool? enableDone,
    bool? enableVoice,
  }) => NotificationPolicyConfig(
    quietHoursEnabled: quietHoursEnabled ?? this.quietHoursEnabled,
    quietStartHour: (quietStartHour ?? this.quietStartHour).clamp(0, 23),
    quietEndHour: (quietEndHour ?? this.quietEndHour).clamp(0, 23),
    enableGoalProgress: enableGoalProgress ?? this.enableGoalProgress,
    enableApprovals: enableApprovals ?? this.enableApprovals,
    enableDone: enableDone ?? this.enableDone,
    enableVoice: enableVoice ?? this.enableVoice,
  );
}
