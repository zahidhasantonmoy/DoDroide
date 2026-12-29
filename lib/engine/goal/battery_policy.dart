import 'package:flutter/foundation.dart';

/// User-configurable power & thermal policy (`Settings → Autopilot → Power`).
@immutable
class BatteryPolicyConfig {
  const BatteryPolicyConfig({
    this.lowBatteryThresholdPct = 15,
    this.autoResumeOnCharge = true,
    this.pauseOnBatterySaver = true,
    this.thermalRecoverMinutes = 5,
    this.dozePromptDismissed = false,
  });

  final int lowBatteryThresholdPct;
  final bool autoResumeOnCharge;
  final bool pauseOnBatterySaver;
  final int thermalRecoverMinutes;
  final bool dozePromptDismissed;

  BatteryPolicyConfig copyWith({
    int? lowBatteryThresholdPct,
    bool? autoResumeOnCharge,
    bool? pauseOnBatterySaver,
    int? thermalRecoverMinutes,
    bool? dozePromptDismissed,
  }) => BatteryPolicyConfig(
    lowBatteryThresholdPct:
        (lowBatteryThresholdPct ?? this.lowBatteryThresholdPct).clamp(5, 50),
    autoResumeOnCharge: autoResumeOnCharge ?? this.autoResumeOnCharge,
    pauseOnBatterySaver: pauseOnBatterySaver ?? this.pauseOnBatterySaver,
    thermalRecoverMinutes:
        (thermalRecoverMinutes ?? this.thermalRecoverMinutes).clamp(1, 30),
    dozePromptDismissed: dozePromptDismissed ?? this.dozePromptDismissed,
  );

  Map<String, dynamic> toJson() => {
    'low_battery_threshold_pct': lowBatteryThresholdPct,
    'auto_resume_on_charge': autoResumeOnCharge,
    'pause_on_battery_saver': pauseOnBatterySaver,
    'thermal_recover_minutes': thermalRecoverMinutes,
    'doze_prompt_dismissed': dozePromptDismissed,
  };

  factory BatteryPolicyConfig.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const BatteryPolicyConfig();
    return BatteryPolicyConfig(
      lowBatteryThresholdPct:
          ((json['low_battery_threshold_pct'] as num?)?.toInt() ?? 15).clamp(
            5,
            50,
          ),
      autoResumeOnCharge: json['auto_resume_on_charge'] != false,
      pauseOnBatterySaver: json['pause_on_battery_saver'] != false,
      thermalRecoverMinutes:
          ((json['thermal_recover_minutes'] as num?)?.toInt() ?? 5).clamp(
            1,
            30,
          ),
      dozePromptDismissed: json['doze_prompt_dismissed'] == true,
    );
  }
}

/// Android PowerManager thermal status values mapped cleanly for Dart logic.
enum DeviceThermalStatus {
  none(0),
  light(1),
  moderate(2),
  severe(3),
  critical(4),
  emergency(5),
  shutdown(6);

  const DeviceThermalStatus(this.code);
  final int code;

  bool get isCool => this == none || this == light;
  bool get isSevere => this == severe;
  bool get isCriticalOrWorse => code >= critical.code;

  static DeviceThermalStatus fromCode(int code) {
    for (final v in values) {
      if (v.code == code) return v;
    }
    return code > shutdown.code ? shutdown : none;
  }
}

/// Power & wake-lock telemetry persisted on `GoalRecord` and shown on summary.
@immutable
class PowerTelemetry {
  const PowerTelemetry({
    this.wakeLockMs = 0,
    this.longestRunMs = 0,
    this.throttleEventsCount = 0,
    this.lastBatteryPct,
    this.lastThermalStatus = DeviceThermalStatus.none,
    this.isCharging = false,
    this.isBatterySaver = false,
    this.wakeLockLog = const [],
  });

  final int wakeLockMs;
  final int longestRunMs;
  final int throttleEventsCount;
  final int? lastBatteryPct;
  final DeviceThermalStatus lastThermalStatus;
  final bool isCharging;
  final bool isBatterySaver;
  final List<String> wakeLockLog;

  double get wakeLockMinutes => wakeLockMs / 60000.0;
  double get longestRunMinutes => longestRunMs / 60000.0;

  bool showWarningChip(BatteryPolicyConfig cfg) =>
      (lastBatteryPct != null && lastBatteryPct! < cfg.lowBatteryThresholdPct) ||
      isBatterySaver ||
      lastThermalStatus.code >= DeviceThermalStatus.severe.code;

  PowerTelemetry recordWakeLock({
    required bool acquired,
    required String reason,
    int deltaHeldMs = 0,
    DateTime? at,
  }) {
    final ts = (at ?? DateTime.now()).toIso8601String();
    final line =
        '[$ts] wakelock: ${acquired ? 'acquire' : 'release'} ($reason)';
    final nextLog = [...wakeLockLog, line];
    if (nextLog.length > 100) {
      nextLog.removeRange(0, nextLog.length - 100);
    }
    final nextWakeMs = acquired ? wakeLockMs : (wakeLockMs + deltaHeldMs);
    final nextLongest = deltaHeldMs > longestRunMs ? deltaHeldMs : longestRunMs;
    return copyWith(
      wakeLockMs: nextWakeMs,
      longestRunMs: nextLongest,
      wakeLockLog: nextLog,
    );
  }

  PowerTelemetry copyWith({
    int? wakeLockMs,
    int? longestRunMs,
    int? throttleEventsCount,
    int? lastBatteryPct,
    DeviceThermalStatus? lastThermalStatus,
    bool? isCharging,
    bool? isBatterySaver,
    List<String>? wakeLockLog,
  }) => PowerTelemetry(
    wakeLockMs: wakeLockMs ?? this.wakeLockMs,
    longestRunMs: longestRunMs ?? this.longestRunMs,
    throttleEventsCount: throttleEventsCount ?? this.throttleEventsCount,
    lastBatteryPct: lastBatteryPct ?? this.lastBatteryPct,
    lastThermalStatus: lastThermalStatus ?? this.lastThermalStatus,
    isCharging: isCharging ?? this.isCharging,
    isBatterySaver: isBatterySaver ?? this.isBatterySaver,
    wakeLockLog: wakeLockLog ?? this.wakeLockLog,
  );

  Map<String, dynamic> toJson() => {
    'wake_lock_ms': wakeLockMs,
    'longest_run_ms': longestRunMs,
    'throttle_events_count': throttleEventsCount,
    if (lastBatteryPct != null) 'last_battery_pct': lastBatteryPct,
    'last_thermal_status': lastThermalStatus.code,
    'is_charging': isCharging,
    'is_battery_saver': isBatterySaver,
    'wake_lock_log': wakeLockLog,
  };

  factory PowerTelemetry.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const PowerTelemetry();
    return PowerTelemetry(
      wakeLockMs: (json['wake_lock_ms'] as num?)?.toInt() ?? 0,
      longestRunMs: (json['longest_run_ms'] as num?)?.toInt() ?? 0,
      throttleEventsCount:
          (json['throttle_events_count'] as num?)?.toInt() ?? 0,
      lastBatteryPct: (json['last_battery_pct'] as num?)?.toInt(),
      lastThermalStatus: DeviceThermalStatus.fromCode(
        (json['last_thermal_status'] as num?)?.toInt() ?? 0,
      ),
      isCharging: json['is_charging'] == true,
      isBatterySaver: json['is_battery_saver'] == true,
      wakeLockLog: ((json['wake_lock_log'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }
}

/// Result produced by [BatteryPolicyEvaluator] for each OS signal update.
@immutable
class BatteryPolicyDecision {
  const BatteryPolicyDecision({
    this.shouldPause = false,
    this.shouldResume = false,
    this.throttleToOneWorker = false,
    this.clearThrottle = false,
    this.reason,
  });

  final bool shouldPause;
  final bool shouldResume;
  final bool throttleToOneWorker;
  final bool clearThrottle;
  final String? reason;
}

/// Deterministic state machine for `BatteryPolicy` (§A).
class BatteryPolicyEvaluator {
  BatteryPolicyEvaluator({this.config = const BatteryPolicyConfig()});

  BatteryPolicyConfig config;
  DateTime? _coolSince;

  BatteryPolicyDecision evaluate({
    required bool isRunning,
    required bool isPausedForPower,
    required bool isPausedForThermal,
    required int batteryPct,
    required bool isCharging,
    required bool isBatterySaver,
    required DeviceThermalStatus thermalStatus,
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();

    // 1. Track continuous cool window for thermal auto-resume (5 min).
    if (thermalStatus.isCool) {
      _coolSince ??= ts;
    } else {
      _coolSince = null;
    }

    // 2. Thermal CRITICAL -> pause immediately.
    if (thermalStatus.isCriticalOrWorse && isRunning) {
      return BatteryPolicyDecision(
        shouldPause: true,
        throttleToOneWorker: true,
        reason: 'Thermal critical (${thermalStatus.name}) — paused safely',
      );
    }

    // 3. Auto-resume from thermal pause once cool for thermalRecoverMinutes.
    if (isPausedForThermal && _coolSince != null) {
      final elapsed = ts.difference(_coolSince!);
      if (elapsed >= Duration(minutes: config.thermalRecoverMinutes)) {
        return const BatteryPolicyDecision(
          shouldResume: true,
          clearThrottle: true,
          reason: 'Thermal status recovered — auto-resumed',
        );
      }
    }

    // 4. Thermal SEVERE -> drop max_workers to 1 (keep running).
    if (thermalStatus.isSevere) {
      return const BatteryPolicyDecision(
        throttleToOneWorker: true,
        reason: 'Thermal severe — max_workers reduced to 1',
      );
    }

    // 5. Battery saver mode -> pause (default) or continue.
    if (isBatterySaver && config.pauseOnBatterySaver && isRunning) {
      return const BatteryPolicyDecision(
        shouldPause: true,
        reason: 'Battery Saver enabled',
      );
    }

    // 6. Low battery (unplugged below threshold) -> graceful pause.
    if (!isCharging &&
        batteryPct < config.lowBatteryThresholdPct &&
        isRunning) {
      return BatteryPolicyDecision(
        shouldPause: true,
        reason: 'Low battery ($batteryPct% < ${config.lowBatteryThresholdPct}%)',
      );
    }

    // 7. Auto-resume when charging resumes.
    if (isPausedForPower &&
        isCharging &&
        config.autoResumeOnCharge &&
        !isBatterySaver) {
      return const BatteryPolicyDecision(
        shouldResume: true,
        reason: 'Charging connected — auto-resumed',
      );
    }

    if (thermalStatus.isCool) {
      return const BatteryPolicyDecision(clearThrottle: true);
    }
    return const BatteryPolicyDecision();
  }
}
