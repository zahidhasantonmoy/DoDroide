import 'package:flutter/foundation.dart';
import 'live_mirror_bus.dart';
import 'pc_mode_models.dart';

/// Audit record for every `SettingsWrite` with device attribution (§3.2).
@immutable
class SettingsAuditEntry {
  const SettingsAuditEntry({
    required this.ts,
    required this.key,
    required this.oldValue,
    required this.newValue,
    required this.deviceId,
    required this.deviceLabel,
    this.lwwOverwroteDevice,
  });

  final DateTime ts;
  final String key;
  final dynamic oldValue;
  final dynamic newValue;
  final String deviceId;
  final String deviceLabel;
  final String? lwwOverwroteDevice;

  Map<String, dynamic> toJson() => {
    'ts': ts.toIso8601String(),
    'type': 'settings_write',
    'key': key,
    'old': oldValue,
    'new': newValue,
    'device_id': deviceId,
    'device_label': deviceLabel,
    if (lwwOverwroteDevice != null) 'lww_overwrote': lwwOverwroteDevice,
  };
}

/// Write-only masked API key record — raw key material NEVER leaves this class (§1.3, §3.2).
@immutable
class MaskedKeySummary {
  const MaskedKeySummary({
    required this.keyId,
    required this.provider,
    required this.hint,
    required this.healthy,
    required this.updatedAt,
  });

  final String keyId;
  final String provider;
  final String hint; // e.g. "••••k7a2"
  final bool healthy;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    'keyId': keyId,
    'provider': provider,
    'hint': hint,
    'healthy': healthy,
    'updatedAt': updatedAt.toIso8601String(),
  };
}

/// Single authoritative `SettingsWrite` + `settings_changed` live-sync engine (§3.2).
///
/// Guarantees:
/// - Both Phone UI and Web Remote write through [write] (single source of truth).
/// - Every write broadcasts `settings_changed` on [LiveMirrorBus] (`< 1 s`).
/// - Concurrent writes within [lwwConflictWindow] use **last-write-wins** and
///   emit an `lww_conflict` notification naming the winning device & value.
/// - Tracks advisory `"also editing on <device>"` presence (no locking).
/// - Supports write-only `addOrRotateKey` / `removeKey` without ever returning secrets.
class SettingsSyncService {
  SettingsSyncService({
    required this.bus,
    this.lwwConflictWindow = const Duration(seconds: 5),
    this.onPersistKey,
    this.onStoreSecret,
    this.onDeleteSecret,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final LiveMirrorBus bus;
  final Duration lwwConflictWindow;
  final Future<void> Function(String key, dynamic value)? onPersistKey;
  final Future<void> Function(String keyId, String provider, String secret)?
  onStoreSecret;
  final Future<void> Function(String keyId)? onDeleteSecret;
  final DateTime Function() _clock;

  final Map<String, dynamic> _values = {
    'theme': 'dark',
    'language': 'en',
    'editor.fontSize': 14,
    'editor.tabSize': 2,
    'editor.wordWrap': true,
    'editor.fimEnabled': false,
    'autopilot.maxTasks': 15,
    'autopilot.maxWorkers': 2,
    'autopilot.maxRetries': 2,
    'autopilot.tokenBudget': 400000,
    'autopilot.unattended': false,
    'autopilot.riskThreshold': 40,
    'power.lowBatteryPct': 15,
    'power.autoResumeOnCharge': true,
    'power.pauseOnBatterySaver': true,
    'diffgate.autopilotLineThreshold': 200,
    'diffgate.autoApplyTimeoutMin': 0,
    'cost.perGoalCapUsd': 0.50,
    'cost.dailyCapUsd': 2.00,
    'notifications.quietHoursEnabled': true,
    'notifications.quietStartHour': 23,
    'notifications.quietEndHour': 7,
    'voice.language': 'BN + EN',
    'voice.ttsEnabled': true,
    'voice.model': 'gemini-2.5-flash',
    'memory.autoLearn': true,
    'router.localFirst': true,
    'pcMode.stopOnWifiChange': true,
    'pcMode.globalViewOnly': false,
  };

  final Map<String, ({String deviceId, String deviceLabel, DateTime at})>
  _lastWriteByKey = {};
  final Map<String, Set<String>> _editingPresence = {};
  final List<SettingsAuditEntry> _audit = [];
  final Map<String, MaskedKeySummary> _maskedKeys = {};
  final Map<String, String> _vaultOnlyLocal = {};

  Map<String, dynamic> get snapshot => Map.unmodifiable(_values);
  List<SettingsAuditEntry> get auditLog => List.unmodifiable(_audit);
  List<MaskedKeySummary> get maskedKeys => _maskedKeys.values.toList();

  dynamic getValue(String key) => _values[key];

  List<SettingsAuditEntry> auditFilteredByDevice(String? deviceId) {
    if (deviceId == null || deviceId.isEmpty || deviceId == 'all') {
      return auditLog;
    }
    return _audit.where((a) => a.deviceId == deviceId).toList();
  }

  /// Single write path used by BOTH Phone UI and Web Remote (`SettingsWrite`).
  Future<({SettingsAuditEntry entry, bool hadConflict, String? conflictToast})>
  write({
    required String key,
    required dynamic value,
    required String deviceId,
    required String deviceLabel,
  }) async {
    final now = _clock();
    final oldValue = _values[key];
    final prevWriter = _lastWriteByKey[key];
    String? overwroteDevice;
    String? conflictToast;

    if (prevWriter != null &&
        prevWriter.deviceId != deviceId &&
        now.difference(prevWriter.at) <= lwwConflictWindow) {
      overwroteDevice = prevWriter.deviceLabel;
      conflictToast = 'Changed on $deviceLabel: $key → $value';
    }

    _values[key] = value;
    _lastWriteByKey[key] = (
      deviceId: deviceId,
      deviceLabel: deviceLabel,
      at: now,
    );
    await onPersistKey?.call(key, value);

    final entry = SettingsAuditEntry(
      ts: now,
      key: key,
      oldValue: oldValue,
      newValue: value,
      deviceId: deviceId,
      deviceLabel: deviceLabel,
      lwwOverwroteDevice: overwroteDevice,
    );
    _audit.insert(0, entry);

    bus.emit(
      channel: MirrorChannels.settings,
      type: 'settings_changed',
      payload: {
        'key': key,
        'old': oldValue,
        'new': value,
        'deviceId': deviceId,
        'deviceLabel': deviceLabel,
        if (conflictToast != null) 'lwwToast': conflictToast,
        if (overwroteDevice != null) 'lwwOverwrote': overwroteDevice,
      },
    );

    bus.emit(
      channel: MirrorChannels.logs,
      type: 'settings_write',
      payload: entry.toJson(),
    );

    return (
      entry: entry,
      hadConflict: overwroteDevice != null,
      conflictToast: conflictToast,
    );
  }

  /// Tracks advisory `"also editing on <device>"` presence (no locking).
  void setEditingSection({
    required String section,
    required String deviceLabel,
    required bool editing,
  }) {
    final set = _editingPresence.putIfAbsent(section, () => <String>{});
    if (editing) {
      set.add(deviceLabel);
    } else {
      set.remove(deviceLabel);
    }
    bus.emit(
      channel: MirrorChannels.settings,
      type: 'editing_presence',
      payload: {
        'section': section,
        'editors': set.toList(),
      },
    );
  }

  /// Write-only key add/rotate — stores secret locally, NEVER returns raw value.
  Future<MaskedKeySummary> addOrRotateKey({
    required String keyId,
    required String provider,
    required String rawSecret,
    required String deviceId,
    required String deviceLabel,
  }) async {
    final cleaned = rawSecret.trim();
    if (cleaned.length < 4) {
      throw ArgumentError('API key is too short.');
    }
    _vaultOnlyLocal[keyId] = cleaned;
    await onStoreSecret?.call(keyId, provider, cleaned);

    final hint = '••••${cleaned.substring(cleaned.length - 4)}';
    final summary = MaskedKeySummary(
      keyId: keyId,
      provider: provider,
      hint: hint,
      healthy: true,
      updatedAt: _clock(),
    );
    _maskedKeys[keyId] = summary;

    bus.emit(
      channel: MirrorChannels.settings,
      type: 'keys_changed',
      payload: {
        'action': 'upsert',
        'key': summary.toJson(),
        'deviceId': deviceId,
        'deviceLabel': deviceLabel,
      },
    );
    return summary;
  }

  Future<bool> removeKey({
    required String keyId,
    required String deviceId,
    required String deviceLabel,
  }) async {
    final removed = _maskedKeys.remove(keyId);
    _vaultOnlyLocal.remove(keyId);
    await onDeleteSecret?.call(keyId);
    if (removed == null) return false;
    bus.emit(
      channel: MirrorChannels.settings,
      type: 'keys_changed',
      payload: {
        'action': 'remove',
        'keyId': keyId,
        'deviceId': deviceId,
        'deviceLabel': deviceLabel,
      },
    );
    return true;
  }
}
