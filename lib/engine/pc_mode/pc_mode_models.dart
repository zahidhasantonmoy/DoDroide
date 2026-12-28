import 'package:flutter/foundation.dart';

/// Normative Live Mirror WebSocket channels (§4).
class MirrorChannels {
  const MirrorChannels._();

  static const String chat = 'chat';
  static const String goal = 'goal';
  static const String workers = 'workers';
  static const String approvals = 'approvals';
  static const String browser = 'browser';
  static const String logs = 'logs';
  static const String presence = 'presence';
  static const String settings = 'settings';
  static const String diffgate = 'diffgate';
  static const String guard = 'guard';
  static const String cost = 'cost';
  static const String voice = 'voice';
  static const String index = 'index';
  static const String checkpoints = 'checkpoints';
  static const String github = 'github';

  static String terminal(String sessionId) => 'terminal:$sessionId';
}

/// Active WiFi interface information used to bind PC Mode strictly on LAN (§2).
@immutable
class WifiInterfaceInfo {
  const WifiInterfaceInfo({
    required this.hasWifi,
    this.ip,
    this.ssid = '',
    this.error,
  });

  final bool hasWifi;
  final String? ip;
  final String ssid;
  final String? error;

  bool get isReady => hasWifi && ip != null && ip!.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'hasWifi': hasWifi,
    'ip': ip,
    'ssid': ssid,
    if (error != null) 'error': error,
  };
}

/// Persisted PC Mode configuration (§1, §2).
@immutable
class PcModeConfig {
  const PcModeConfig({
    this.enabled = false,
    this.port = 8718,
    this.stopOnWifiChange = true,
    this.globalViewOnly = false,
  });

  final bool enabled;
  final int port;
  final bool stopOnWifiChange;
  final bool globalViewOnly;

  PcModeConfig copyWith({
    bool? enabled,
    int? port,
    bool? stopOnWifiChange,
    bool? globalViewOnly,
  }) => PcModeConfig(
    enabled: enabled ?? this.enabled,
    port: port ?? this.port,
    stopOnWifiChange: stopOnWifiChange ?? this.stopOnWifiChange,
    globalViewOnly: globalViewOnly ?? this.globalViewOnly,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'port': port,
    'stopOnWifiChange': stopOnWifiChange,
    'globalViewOnly': globalViewOnly,
  };

  static PcModeConfig fromJson(Map<String, dynamic> json) => PcModeConfig(
    enabled: json['enabled'] == true,
    port: (json['port'] as num?)?.toInt() ?? 8718,
    stopOnWifiChange: json['stopOnWifiChange'] != false,
    globalViewOnly: json['globalViewOnly'] == true,
  );
}

/// Authenticated browser session connected via Pairing Code (§2).
@immutable
class PcRemoteSession {
  const PcRemoteSession({
    required this.id,
    required this.token,
    required this.deviceLabel,
    required this.userAgent,
    required this.createdAt,
    required this.lastSeenAt,
    this.viewOnly = false,
    this.connected = false,
    this.lastSeenSeq = 0,
  });

  final String id;
  final String token;
  final String deviceLabel;
  final String userAgent;
  final DateTime createdAt;
  final DateTime lastSeenAt;
  final bool viewOnly;
  final bool connected;
  final int lastSeenSeq;

  PcRemoteSession copyWith({
    DateTime? lastSeenAt,
    bool? viewOnly,
    bool? connected,
    int? lastSeenSeq,
  }) => PcRemoteSession(
    id: id,
    token: token,
    deviceLabel: deviceLabel,
    userAgent: userAgent,
    createdAt: createdAt,
    lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    viewOnly: viewOnly ?? this.viewOnly,
    connected: connected ?? this.connected,
    lastSeenSeq: lastSeenSeq ?? this.lastSeenSeq,
  );

  /// Public summary sent to phone UI and presence channel (token is NEVER included).
  Map<String, dynamic> toPublicJson() => {
    'id': id,
    'deviceLabel': deviceLabel,
    'userAgent': userAgent,
    'createdAt': createdAt.toIso8601String(),
    'lastSeenAt': lastSeenAt.toIso8601String(),
    'viewOnly': viewOnly,
    'connected': connected,
  };

  Map<String, dynamic> toStorageJson() => {
    ...toPublicJson(),
    'token': token,
    'lastSeenSeq': lastSeenSeq,
  };

  static PcRemoteSession fromStorageJson(Map<String, dynamic> json) =>
      PcRemoteSession(
        id: (json['id'] as String?) ?? '',
        token: (json['token'] as String?) ?? '',
        deviceLabel: (json['deviceLabel'] as String?) ?? 'Browser',
        userAgent: (json['userAgent'] as String?) ?? '',
        createdAt:
            DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
            DateTime.now(),
        lastSeenAt:
            DateTime.tryParse((json['lastSeenAt'] as String?) ?? '') ??
            DateTime.now(),
        viewOnly: json['viewOnly'] == true,
        connected: false,
        lastSeenSeq: (json['lastSeenSeq'] as num?)?.toInt() ?? 0,
      );
}

/// Multiplexed event emitted over `/ws` Live Mirror (§4).
@immutable
class MirrorEvent {
  const MirrorEvent({
    required this.seq,
    required this.channel,
    required this.type,
    required this.payload,
    required this.ts,
  });

  final int seq;
  final String channel;
  final String type;
  final Map<String, dynamic> payload;
  final DateTime ts;

  Map<String, dynamic> toJson() => {
    'seq': seq,
    'channel': channel,
    'type': type,
    'ts': ts.toIso8601String(),
    'payload': payload,
  };
}

/// Result of a pairing attempt (§2).
@immutable
class PairingResult {
  const PairingResult({
    required this.ok,
    this.session,
    this.error,
    this.lockedUntil,
    this.rateLimited = false,
  });

  final bool ok;
  final PcRemoteSession? session;
  final String? error;
  final DateTime? lockedUntil;
  final bool rateLimited;
}

/// Validated remote command submitted via `POST /api/command` or WS (§5).
@immutable
class RemoteCommandRequest {
  const RemoteCommandRequest({
    required this.id,
    required this.action,
    required this.params,
    required this.sessionId,
    required this.receivedAt,
  });

  final String id;
  final String action;
  final Map<String, dynamic> params;
  final String sessionId;
  final DateTime receivedAt;
}

/// Immediate acknowledgement returned by Command Channel (§5).
@immutable
class RemoteCommandAck {
  const RemoteCommandAck({
    required this.ok,
    required this.commandId,
    this.status = 'queued',
    this.message,
    this.needsPhoneConfirmation = false,
    this.data,
  });

  final bool ok;
  final String commandId;
  final String status;
  final String? message;
  final bool needsPhoneConfirmation;
  final Map<String, dynamic>? data;

  Map<String, dynamic> toJson() => {
    'ok': ok,
    'commandId': commandId,
    'status': status,
    if (message != null) 'message': message,
    if (needsPhoneConfirmation) 'needsPhoneConfirmation': true,
    if (data != null) 'data': data,
  };
}
