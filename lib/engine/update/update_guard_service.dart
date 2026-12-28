import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

@immutable
class AvailableAppUpdate {
  const AvailableAppUpdate({
    required this.version,
    required this.changelog,
    this.downloadUrl,
    this.fromPlayStore = false,
  });

  final String version;
  final String changelog;
  final String? downloadUrl;
  final bool fromPlayStore;
}

@immutable
class UpdateGuardState {
  const UpdateGuardState({
    this.available,
    this.showModal = false,
    this.deferredUntilStepBoundary = false,
    this.snoozedUntil,
    this.activeTaskLabel = '',
  });

  final AvailableAppUpdate? available;
  final bool showModal;
  final bool deferredUntilStepBoundary;
  final DateTime? snoozedUntil;
  final String activeTaskLabel;

  bool get isSnoozed =>
      snoozedUntil != null && snoozedUntil!.isAfter(DateTime.now());

  UpdateGuardState copyWith({
    AvailableAppUpdate? available,
    bool clearAvailable = false,
    bool? showModal,
    bool? deferredUntilStepBoundary,
    DateTime? snoozedUntil,
    bool clearSnooze = false,
    String? activeTaskLabel,
  }) => UpdateGuardState(
    available: clearAvailable ? null : (available ?? this.available),
    showModal: showModal ?? this.showModal,
    deferredUntilStepBoundary:
        deferredUntilStepBoundary ?? this.deferredUntilStepBoundary,
    snoozedUntil: clearSnooze ? null : (snoozedUntil ?? this.snoozedUntil),
    activeTaskLabel: activeTaskLabel ?? this.activeTaskLabel,
  );
}

/// Guards in-app updates so they NEVER interrupt an active tool call (Feature L).
///
/// Supports optional sideload JSON version endpoint (`version_endpoint`);
/// silently inert when absent.
class UpdateGuardService extends Notifier<UpdateGuardState> {
  http.Client _http = http.Client();
  Future<void> Function()? _onApplyUpdate;

  void configure({http.Client? client, Future<void> Function()? onApply}) {
    if (client != null) _http = client;
    if (onApply != null) _onApplyUpdate = onApply;
  }

  @override
  UpdateGuardState build() => const UpdateGuardState();

  /// Checks optional sideload [versionEndpoint] against [currentVersion].
  /// Silently returns `null` when endpoint is absent or unreachable.
  Future<AvailableAppUpdate?> checkVersionEndpoint({
    required String? versionEndpoint,
    required String currentVersion,
    required bool isEngineOrGoalRunning,
    String activeTaskLabel = '',
  }) async {
    if (versionEndpoint == null || versionEndpoint.trim().isEmpty) return null;
    try {
      final resp = await _http
          .get(Uri.parse(versionEndpoint.trim()))
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return null;
      final map = jsonDecode(resp.body) as Map<String, dynamic>;
      final remoteVersion = (map['version'] as String?)?.trim() ?? '';
      if (remoteVersion.isEmpty || remoteVersion == currentVersion.trim()) {
        return null;
      }
      final update = AvailableAppUpdate(
        version: remoteVersion,
        changelog: (map['changelog'] as String?) ?? '· Bug fixes & improvements',
        downloadUrl: map['url'] as String?,
      );
      await offerUpdate(
        update,
        isEngineOrGoalRunning: isEngineOrGoalRunning,
        activeTaskLabel: activeTaskLabel,
      );
      return update;
    } catch (_) {
      return null;
    }
  }

  /// Applies immediately if idle; otherwise opens the Update Guard modal.
  Future<void> offerUpdate(
    AvailableAppUpdate update, {
    required bool isEngineOrGoalRunning,
    String activeTaskLabel = '',
  }) async {
    if (state.isSnoozed) {
      state = state.copyWith(available: update, showModal: false);
      return;
    }
    if (!isEngineOrGoalRunning) {
      state = state.copyWith(available: update, showModal: false);
      await _onApplyUpdate?.call();
      return;
    }
    state = state.copyWith(
      available: update,
      showModal: true,
      activeTaskLabel: activeTaskLabel,
    );
  }

  /// Schedules update for the next clean step boundary (never mid-tool-call).
  void requestSafeUpdateAtBoundary() {
    state = state.copyWith(
      showModal: false,
      deferredUntilStepBoundary: true,
    );
  }

  void dismissLater() {
    state = state.copyWith(showModal: false);
  }

  void snoozeOneHour() {
    state = state.copyWith(
      showModal: false,
      snoozedUntil: DateTime.now().add(const Duration(hours: 1)),
    );
  }

  /// Called by the Goal/Agent loop at a safe step boundary (after checkpoint + WAL flush).
  Future<bool> consumeBoundaryIfReady({
    required bool isMidToolCall,
    Future<void> Function()? onSaveCheckpointAndFlushWal,
  }) async {
    if (isMidToolCall || !state.deferredUntilStepBoundary) return false;
    await onSaveCheckpointAndFlushWal?.call();
    state = state.copyWith(
      deferredUntilStepBoundary: false,
      showModal: false,
    );
    await _onApplyUpdate?.call();
    return true;
  }
}

final updateGuardProvider =
    NotifierProvider<UpdateGuardService, UpdateGuardState>(
      UpdateGuardService.new,
    );
