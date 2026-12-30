import 'package:flutter/foundation.dart';

enum BrowserActionKind { open, click, type, extract, submit, login, wait }

@immutable
class BrowserActionStep {
  const BrowserActionStep({
    required this.id,
    required this.kind,
    required this.target,
    required this.timestamp,
    this.value,
    this.isPassword = false,
    this.status = 'done',
  });

  final String id;
  final BrowserActionKind kind;
  final String target;
  final String? value;
  final bool isPassword;
  final DateTime timestamp;
  final String status;

  String get displayValue => isPassword ? '••••••••' : (value ?? '');

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'target': target,
    'value': isPassword ? '••••••••' : value,
    'isPassword': isPassword,
    'timestamp': timestamp.toIso8601String(),
    'status': status,
  };
}

@immutable
class CapturedApiEntry {
  const CapturedApiEntry({
    required this.id,
    required this.method,
    required this.url,
    required this.status,
    required this.durationMs,
    required this.capturedAt,
    this.contentType = 'application/json',
    this.requestPreview,
    this.responsePreview,
  });

  final String id;
  final String method;
  final String url;
  final int status;
  final int durationMs;
  final DateTime capturedAt;
  final String contentType;
  final String? requestPreview;
  final String? responsePreview;

  Map<String, dynamic> toJson() => {
    'id': id,
    'method': method,
    'url': url,
    'status': status,
    'durationMs': durationMs,
    'contentType': contentType,
    'requestPreview': requestPreview,
    'responsePreview': responsePreview,
    'capturedAt': capturedAt.toIso8601String(),
  };
}

@immutable
class BrowserApprovalRequest {
  const BrowserApprovalRequest({
    required this.id,
    required this.kind,
    required this.url,
    required this.summary,
  });

  final String id;
  final BrowserActionKind kind;
  final String url;
  final String summary;
}

@immutable
class BrowserState {
  const BrowserState({
    this.currentUrl = '',
    this.isLoading = false,
    this.lightMode = false,
    this.desktopMode = false,
    this.apiCaptureEnabled = false,
    this.isPaused = false,
    this.isTakeOver = false,
    this.projectIsolatedCookies = true,
    this.actions = const [],
    this.capturedApis = const [],
    this.pendingApproval,
    this.rendererCrashed = false,
    this.webViewSpawned = false,
    this.agentActivity,
    this.agentIsDriving = false,
    this.lastSnapshot,
  });

  final String currentUrl;
  final bool isLoading;
  final bool lightMode;
  final bool desktopMode;
  final bool apiCaptureEnabled;
  final bool isPaused;
  final bool isTakeOver;
  final bool projectIsolatedCookies;
  final List<BrowserActionStep> actions;
  final List<CapturedApiEntry> capturedApis;
  final BrowserApprovalRequest? pendingApproval;
  final bool rendererCrashed;
  final bool webViewSpawned;

  /// What the agent is doing right now, for the live activity banner.
  /// Null when the agent is idle.
  final String? agentActivity;

  /// True while a browser tool is mid-flight, so the UI can show the agent is
  /// in control and offer Take over.
  final bool agentIsDriving;

  /// Latest distilled DOM snapshot (`url`, `title`, `blocker`, `elements`,
  /// `visibleText`, `lastInteraction`) streamed live to PC Mode Web Desktop.
  final Map<String, dynamic>? lastSnapshot;

  BrowserState copyWith({
    String? currentUrl,
    bool? isLoading,
    bool? lightMode,
    bool? desktopMode,
    bool? apiCaptureEnabled,
    bool? isPaused,
    bool? isTakeOver,
    bool? projectIsolatedCookies,
    List<BrowserActionStep>? actions,
    List<CapturedApiEntry>? capturedApis,
    BrowserApprovalRequest? pendingApproval,
    bool clearApproval = false,
    bool? rendererCrashed,
    bool? webViewSpawned,
    String? agentActivity,
    bool clearAgentActivity = false,
    bool? agentIsDriving,
    Map<String, dynamic>? lastSnapshot,
  }) {
    return BrowserState(
      currentUrl: currentUrl ?? this.currentUrl,
      isLoading: isLoading ?? this.isLoading,
      lightMode: lightMode ?? this.lightMode,
      desktopMode: desktopMode ?? this.desktopMode,
      apiCaptureEnabled: apiCaptureEnabled ?? this.apiCaptureEnabled,
      isPaused: isPaused ?? this.isPaused,
      isTakeOver: isTakeOver ?? this.isTakeOver,
      projectIsolatedCookies:
          projectIsolatedCookies ?? this.projectIsolatedCookies,
      actions: actions ?? this.actions,
      capturedApis: capturedApis ?? this.capturedApis,
      pendingApproval: clearApproval
          ? null
          : (pendingApproval ?? this.pendingApproval),
      rendererCrashed: rendererCrashed ?? this.rendererCrashed,
      webViewSpawned: webViewSpawned ?? this.webViewSpawned,
      agentActivity: clearAgentActivity
          ? null
          : (agentActivity ?? this.agentActivity),
      agentIsDriving: agentIsDriving ?? this.agentIsDriving,
      lastSnapshot: lastSnapshot ?? this.lastSnapshot,
    );
  }
}
