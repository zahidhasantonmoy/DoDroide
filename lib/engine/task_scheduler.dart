import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../features/storage/storage_backend.dart';

/// Pure-Dart 5-field cron expression parser (`min hour dom month dow`).
class CronExpression {
  CronExpression._(
    this.minutes,
    this.hours,
    this.daysOfMonth,
    this.months,
    this.daysOfWeek,
    this.raw,
  );

  final Set<int> minutes;
  final Set<int> hours;
  final Set<int> daysOfMonth;
  final Set<int> months;
  final Set<int> daysOfWeek;
  final String raw;

  factory CronExpression.parse(String expr) {
    final parts = expr.trim().split(RegExp(r'\s+'));
    if (parts.length != 5) {
      throw FormatException('Cron expression must have 5 fields: "$expr"');
    }
    return CronExpression._(
      _parseField(parts[0], 0, 59),
      _parseField(parts[1], 0, 23),
      _parseField(parts[2], 1, 31),
      _parseField(parts[3], 1, 12),
      _parseField(parts[4], 0, 6),
      expr.trim(),
    );
  }

  static Set<int> _parseField(String field, int min, int max) {
    final out = <int>{};
    for (final segment in field.split(',')) {
      if (segment == '*') {
        for (var i = min; i <= max; i++) {
          out.add(i);
        }
      } else if (segment.startsWith('*/')) {
        final step = int.parse(segment.substring(2));
        if (step <= 0) throw FormatException('Invalid cron step: $segment');
        for (var i = min; i <= max; i += step) {
          out.add(i);
        }
      } else if (segment.contains('-')) {
        final bounds = segment.split('-');
        final start = int.parse(bounds[0]);
        final end = int.parse(bounds[1]);
        if (start < min || end > max || start > end) {
          throw FormatException('Cron range out of bounds: $segment');
        }
        for (var i = start; i <= end; i++) {
          out.add(i);
        }
      } else {
        final val = int.parse(segment);
        if (val < min || val > max) {
          throw FormatException('Cron value out of bounds: $segment');
        }
        out.add(val);
      }
    }
    return out;
  }

  DateTime? nextOccurrence(DateTime after) {
    var candidate = DateTime(
      after.year,
      after.month,
      after.day,
      after.hour,
      after.minute,
    ).add(const Duration(minutes: 1));
    final limit = after.add(const Duration(days: 366));
    while (candidate.isBefore(limit)) {
      final dow = candidate.weekday % 7; // Sunday = 0
      if (months.contains(candidate.month) &&
          daysOfMonth.contains(candidate.day) &&
          daysOfWeek.contains(dow) &&
          hours.contains(candidate.hour) &&
          minutes.contains(candidate.minute)) {
        return candidate;
      }
      candidate = candidate.add(const Duration(minutes: 1));
    }
    return null;
  }
}

enum QueuedTaskStatus {
  pending,
  running,
  waitingApproval,
  done,
  failed,
  cancelled,
}

@immutable
class QueuedTask {
  const QueuedTask({
    required this.id,
    required this.title,
    required this.prompt,
    required this.status,
    required this.createdAt,
    this.projectName = 'default',
    this.resultMessage,
  });

  final String id;
  final String title;
  final String prompt;
  final QueuedTaskStatus status;
  final DateTime createdAt;
  final String projectName;
  final String? resultMessage;

  QueuedTask copyWith({QueuedTaskStatus? status, String? resultMessage}) {
    return QueuedTask(
      id: id,
      title: title,
      prompt: prompt,
      status: status ?? this.status,
      createdAt: createdAt,
      projectName: projectName,
      resultMessage: resultMessage ?? this.resultMessage,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'prompt': prompt,
    'status': status.name,
    'createdAt': createdAt.toIso8601String(),
    'projectName': projectName,
    'resultMessage': resultMessage,
  };
}

enum ScheduleKind { oneTime, cron }

@immutable
class ScheduledTask {
  const ScheduledTask({
    required this.id,
    required this.title,
    required this.prompt,
    required this.kind,
    required this.expression,
    this.wifiOnly = false,
    this.chargingOnly = false,
    this.minBatteryPct = 25,
    this.enabled = true,
    this.lastRunAt,
  });

  final String id;
  final String title;
  final String prompt;
  final ScheduleKind kind;

  /// Cron expression (`0 9 * * *`) for `cron`, or ISO-8601 timestamp for `oneTime`.
  final String expression;
  final bool wifiOnly;
  final bool chargingOnly;
  final int minBatteryPct;
  final bool enabled;
  final DateTime? lastRunAt;

  DateTime? nextRunAfter(DateTime now) {
    if (!enabled) return null;
    if (kind == ScheduleKind.oneTime) {
      final dt = DateTime.tryParse(expression);
      return dt != null && dt.isAfter(now) ? dt : null;
    }
    return CronExpression.parse(expression).nextOccurrence(now);
  }

  ScheduledTask copyWith({bool? enabled, DateTime? lastRunAt}) {
    return ScheduledTask(
      id: id,
      title: title,
      prompt: prompt,
      kind: kind,
      expression: expression,
      wifiOnly: wifiOnly,
      chargingOnly: chargingOnly,
      minBatteryPct: minBatteryPct,
      enabled: enabled ?? this.enabled,
      lastRunAt: lastRunAt ?? this.lastRunAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'prompt': prompt,
    'kind': kind.name,
    'expression': expression,
    'wifiOnly': wifiOnly,
    'chargingOnly': chargingOnly,
    'minBatteryPct': minBatteryPct,
    'enabled': enabled,
    'lastRunAt': lastRunAt?.toIso8601String(),
  };

  factory ScheduledTask.fromJson(Map<String, dynamic> json) {
    return ScheduledTask(
      id: json['id'] as String,
      title: json['title'] as String,
      prompt: (json['prompt'] as String?) ?? '',
      kind: json['kind'] == ScheduleKind.cron.name
          ? ScheduleKind.cron
          : ScheduleKind.oneTime,
      expression: (json['expression'] as String?) ?? '',
      wifiOnly: (json['wifiOnly'] as bool?) ?? false,
      chargingOnly: (json['chargingOnly'] as bool?) ?? false,
      minBatteryPct: (json['minBatteryPct'] as int?) ?? 25,
      enabled: (json['enabled'] as bool?) ?? true,
      lastRunAt: json['lastRunAt'] != null
          ? DateTime.tryParse(json['lastRunAt'] as String)
          : null,
    );
  }
}

class ScheduleStore {
  const ScheduleStore();

  static const String _path = 'app/schedules.json';

  Future<List<ScheduledTask>> load(StorageBackend backend) async {
    try {
      if (!await backend.exists(_path)) return const [];
      final decoded =
          jsonDecode(await backend.readText(_path)) as Map<String, dynamic>;
      final raw = (decoded['tasks'] as List<dynamic>?) ?? const [];
      return raw
          .map(
            (e) => ScheduledTask.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(StorageBackend backend, List<ScheduledTask> tasks) async {
    final payload = {
      'configVersion': 1,
      'tasks': tasks.map((t) => t.toJson()).toList(),
    };
    await backend.writeText(
      _path,
      '${const JsonEncoder.withIndent('  ').convert(payload)}\n',
    );
  }
}
