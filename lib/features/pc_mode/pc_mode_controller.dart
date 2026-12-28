import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../engine/agent_mode.dart';
import '../../engine/pc_mode/browser_bridge.dart';
import '../../engine/pc_mode/code_bridge.dart';
import '../../engine/pc_mode/command_dispatcher.dart';
import '../../engine/pc_mode/live_mirror_bus.dart';
import '../../engine/pc_mode/pairing_manager.dart';
import '../../engine/pc_mode/pc_mode_models.dart';
import '../../engine/pc_mode/pc_mode_server.dart';
import '../../engine/pc_mode/settings_sync_service.dart';
import '../../engine/pc_mode/terminal_bridge.dart';
import '../../engine/router/model_router_v2.dart';
import '../../engine/router/provider_health_monitor.dart';
import '../../engine/router/router_v2_models.dart';
import '../../platform/pc_mode_channel.dart';
import '../browser/browser_controller.dart';
import '../chat/chat_controller.dart';
import '../goal/goal_controller.dart';
import '../projects/projects_controller.dart';
import '../terminal/terminal_controller.dart';

@immutable
class PcModeState {
  const PcModeState({
    this.isRunning = false,
    this.isBusy = false,
    this.config = const PcModeConfig(),
    this.wifiInfo = const WifiInterfaceInfo(hasWifi: false),
    this.serverUrl,
    this.pairingCode = '',
    this.pairingUrl,
    this.error,
    this.sessions = const [],
    this.isLocked = false,
    this.lockedUntil,
  });

  final bool isRunning;
  final bool isBusy;
  final PcModeConfig config;
  final WifiInterfaceInfo wifiInfo;
  final String? serverUrl;
  final String pairingCode;
  final String? pairingUrl;
  final String? error;
  final List<PcRemoteSession> sessions;
  final bool isLocked;
  final DateTime? lockedUntil;

  int get connectedCount => sessions.where((s) => s.connected).length;

  PcModeState copyWith({
    bool? isRunning,
    bool? isBusy,
    PcModeConfig? config,
    WifiInterfaceInfo? wifiInfo,
    String? serverUrl,
    bool clearServerUrl = false,
    String? pairingCode,
    String? pairingUrl,
    bool clearPairingUrl = false,
    String? error,
    bool clearError = false,
    List<PcRemoteSession>? sessions,
    bool? isLocked,
    DateTime? lockedUntil,
  }) => PcModeState(
    isRunning: isRunning ?? this.isRunning,
    isBusy: isBusy ?? this.isBusy,
    config: config ?? this.config,
    wifiInfo: wifiInfo ?? this.wifiInfo,
    serverUrl: clearServerUrl ? null : (serverUrl ?? this.serverUrl),
    pairingCode: pairingCode ?? this.pairingCode,
    pairingUrl: clearPairingUrl ? null : (pairingUrl ?? this.pairingUrl),
    error: clearError ? null : (error ?? this.error),
    sessions: sessions ?? this.sessions,
    isLocked: isLocked ?? this.isLocked,
    lockedUntil: lockedUntil ?? this.lockedUntil,
  );
}

final providerHealthMonitorProvider = Provider<ProviderHealthMonitor>((ref) {
  final mon = ProviderHealthMonitor();
  ref.onDispose(mon.dispose);
  return mon;
});

final routerV2ConfigProvider = StateProvider<RouterV2Config>(
  (ref) => RouterV2Config.defaults(),
);

final modelRouterV2Provider = Provider<ModelRouterV2>((ref) {
  final cfg = ref.watch(routerV2ConfigProvider);
  final health = ref.watch(providerHealthMonitorProvider);
  return ModelRouterV2(config: cfg, healthMonitor: health);
});

class PcModeController extends Notifier<PcModeState> {
  final PcModeChannel _channel = const PcModeChannel();
  late final LiveMirrorBus _bus;
  late final PairingManager _pairing;
  late final CommandDispatcher _dispatcher;
  late final TerminalBridge _terminalBridge;
  late final CodeBridge _codeBridge;
  late final BrowserBridge _browserBridge;
  late final SettingsSyncService _settingsSync;
  PcModeServer? _server;

  LiveMirrorBus get bus => _bus;
  PairingManager get pairing => _pairing;
  TerminalBridge get terminalBridge => _terminalBridge;
  BrowserBridge get browserBridge => _browserBridge;
  SettingsSyncService get settingsSync => _settingsSync;

  @override
  PcModeState build() {
    _bus = LiveMirrorBus();
    _pairing = PairingManager(
      onSessionRevoked: (sessionId) {
        unawaited(_server?.disconnectSession(sessionId));
        _syncSessions();
      },
    );
    _dispatcher = CommandDispatcher(pairingManager: _pairing);
    _settingsSync = SettingsSyncService(bus: _bus);
    _terminalBridge = TerminalBridge(
      bus: _bus,
      onListSessions: () {
        final ts = ref.read(terminalControllerProvider);
        return [
          for (final t in ts.tabs) {'id': t.id, 'title': t.title},
        ];
      },
      onCreateSession: ({cwd}) async {
        final ctrl = ref.read(terminalControllerProvider.notifier);
        await ctrl.openNewTab(cwd: cwd);
        return ref.read(terminalControllerProvider).activeTabId ?? 'term_1';
      },
      onWriteInput: (sessionId, data) async {
        ref.read(ptyChannelProvider).writeInput(sessionId, data);
      },
      onResize: (sessionId, cols, rows) async {
        ref.read(ptyChannelProvider).resize(sessionId, rows, cols);
      },
      onCloseSession: (sessionId) async {
        await ref.read(terminalControllerProvider.notifier).closeTab(sessionId);
      },
    );
    _codeBridge = CodeBridge(
      resolveProjectRoot: () =>
          ref.read(projectsControllerProvider).valueOrNull?.activeProject?.path,
      onAskAgentAboutFile: (relPath, snippet) async {
        await ref
            .read(chatControllerProvider.notifier)
            .sendMessage('Please inspect `$relPath`:\n```\n$snippet\n```');
      },
    );
    _browserBridge = BrowserBridge(
      bus: _bus,
      onPauseToggle: () =>
          ref.read(browserControllerProvider.notifier).togglePause(),
      onTakeOverToggle: () =>
          ref.read(browserControllerProvider.notifier).toggleTakeOver(),
      onStop: () => ref.read(browserControllerProvider.notifier).stopSession(),
      onApprove: (ok) =>
          ref.read(browserControllerProvider.notifier).resolveApproval(ok),
      onExportApis: () =>
          ref.read(browserControllerProvider.notifier).exportCapturedApisToProject(),
    );

    _wireCommandHandlers();

    ref.onDispose(() {
      unawaited(_server?.dispose());
      unawaited(_bus.dispose());
    });

    return PcModeState(pairingCode: _pairing.pairingCode);
  }

  void _wireCommandHandlers() {
    _dispatcher.register(RemoteActions.chatSend, (req) async {
      final text = (req.params['message'] as String?) ?? '';
      await ref.read(chatControllerProvider.notifier).sendMessage(text);
      _bus.emit(
        channel: MirrorChannels.chat,
        type: 'message',
        payload: {'role': 'user', 'text': text},
      );
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.chatStop, (req) async {
      ref.read(chatControllerProvider.notifier).stopRun();
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.modeSet, (req) async {
      final raw = (req.params['mode'] as String?) ?? 'build';
      final mode = switch (raw) {
        'planning' || 'plan' => AgentMode.planning,
        'ask' => AgentMode.ask,
        'goal' => AgentMode.goal,
        _ => AgentMode.fast,
      };
      ref.read(chatControllerProvider.notifier).setMode(mode);
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.goalStart, (req) async {
      final goalText = (req.params['goal'] as String?) ?? '';
      final rec = await ref
          .read(goalControllerProvider.notifier)
          .startGoal(goalText);
      _bus.emit(
        channel: MirrorChannels.goal,
        type: 'update',
        payload: {'goal': rec.toJson()},
      );
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: {'goalId': rec.id},
      );
    });

    _dispatcher.register(RemoteActions.goalPause, (req) async {
      final goalId = req.params['goalId'] as String?;
      await ref.read(goalControllerProvider.notifier).pauseGoal(goalId);
      final g = ref.read(goalControllerProvider).activeGoal;
      if (g != null) {
        _bus.emit(
          channel: MirrorChannels.goal,
          type: 'update',
          payload: {'goal': g.toJson()},
        );
      }
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.goalResume, (req) async {
      final goalId = req.params['goalId'] as String?;
      await ref.read(goalControllerProvider.notifier).resumeGoal(goalId);
      final g = ref.read(goalControllerProvider).activeGoal;
      if (g != null) {
        _bus.emit(
          channel: MirrorChannels.goal,
          type: 'update',
          payload: {'goal': g.toJson()},
        );
      }
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.goalStop, (req) async {
      final goalId = req.params['goalId'] as String?;
      await ref.read(goalControllerProvider.notifier).stopGoal(goalId);
      final g = ref.read(goalControllerProvider).activeGoal;
      if (g != null) {
        _bus.emit(
          channel: MirrorChannels.goal,
          type: 'update',
          payload: {'goal': g.toJson()},
        );
      }
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.goalUnattended, (req) async {
      final enabled = req.params['enabled'] == true;
      await ref.read(goalControllerProvider.notifier).toggleUnattended(enabled);
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.goalLimits, (req) async {
      final ctrl = ref.read(goalControllerProvider.notifier);
      final maxWorkers = (req.params['maxWorkers'] as num?)?.toInt();
      ctrl.updateDefaults(maxWorkers: maxWorkers);
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.approvalResolve, (req) async {
      await ref.read(goalControllerProvider.notifier).resolveApproval(
        goalId: (req.params['goalId'] as String?) ?? '',
        approvalId: (req.params['approvalId'] as String?) ?? '',
        approved: req.params['approved'] == true,
        allowSimilar: req.params['allowSimilar'] == true,
      );
      final g = ref.read(goalControllerProvider).activeGoal;
      if (g != null) {
        _bus.emit(
          channel: MirrorChannels.approvals,
          type: 'update',
          payload: {
            'items': g.queues.approval.map((a) => a.toJson()).toList(),
          },
        );
      }
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.inboxSend, (req) async {
      final msg = (req.params['message'] as String?) ?? '';
      final urgent = req.params['urgent'] == true;
      await ref
          .read(goalControllerProvider.notifier)
          .submitInbox(msg, urgent: urgent);
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.terminalInput, (req) async {
      final sid = (req.params['sessionId'] as String?) ?? '';
      final data = (req.params['data'] as String?) ?? '';
      final res = await _terminalBridge.sendInput(
        sid,
        data,
        isPaste: req.params['isPaste'] == true,
      );
      return RemoteCommandAck(
        ok: res.ok,
        commandId: req.id,
        data: {'secretWarning': res.secretWarning},
      );
    });

    _dispatcher.register(RemoteActions.terminalResize, (req) async {
      await _terminalBridge.resize(
        (req.params['sessionId'] as String?) ?? '',
        (req.params['cols'] as num?)?.toInt() ?? 80,
        (req.params['rows'] as num?)?.toInt() ?? 24,
      );
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.terminalCreate, (req) async {
      final sid = await _terminalBridge.createSession(
        cwd: req.params['cwd'] as String?,
      );
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: {'sessionId': sid},
      );
    });

    _dispatcher.register(RemoteActions.terminalClose, (req) async {
      await _terminalBridge.closeSession(
        (req.params['sessionId'] as String?) ?? '',
      );
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.fileSave, (req) async {
      final data = await _codeBridge.saveFile(
        (req.params['path'] as String?) ?? '',
        (req.params['content'] as String?) ?? '',
      );
      return RemoteCommandAck(ok: true, commandId: req.id, data: data);
    });

    _dispatcher.register(RemoteActions.fileUpload, (req) async {
      final data = await _codeBridge.uploadFile(
        relativePath: (req.params['path'] as String?) ?? '',
        base64Bytes: (req.params['base64'] as String?) ?? '',
      );
      return RemoteCommandAck(ok: true, commandId: req.id, data: data);
    });

    _dispatcher.register(RemoteActions.fileAskAgent, (req) async {
      await _codeBridge.askAgentAboutFile((req.params['path'] as String?) ?? '');
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.browserPause, (req) async {
      _browserBridge.onPauseToggle?.call();
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.browserTakeOver, (req) async {
      _browserBridge.onTakeOverToggle?.call();
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.browserStop, (req) async {
      _browserBridge.onStop?.call();
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.browserApprove, (req) async {
      _browserBridge.onApprove?.call(req.params['approved'] == true);
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.browserExportApis, (req) async {
      final out = await _browserBridge.onExportApis?.call();
      return RemoteCommandAck(
        ok: out != null,
        commandId: req.id,
        data: {if (out != null) 'path': out},
      );
    });

    _dispatcher.register(RemoteActions.settingsWrite, (req) async {
      final key = (req.params['key'] as String?) ?? '';
      final value = req.params['value'];
      final res = await _settingsSync.write(
        key: key,
        value: value,
        deviceId: req.sessionId,
        deviceLabel: req.sessionId,
      );
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: {
          'key': key,
          'value': value,
          'hadConflict': res.hadConflict,
          if (res.conflictToast != null) 'lwwToast': res.conflictToast,
        },
      );
    });

    _dispatcher.register(RemoteActions.settingsEditing, (req) async {
      _settingsSync.setEditingSection(
        section: (req.params['section'] as String?) ?? '',
        deviceLabel: req.sessionId,
        editing: req.params['editing'] == true,
      );
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.keysAdd, (req) async {
      final summary = await _settingsSync.addOrRotateKey(
        keyId: (req.params['keyId'] as String?) ?? 'key_${DateTime.now().millisecondsSinceEpoch}',
        provider: (req.params['provider'] as String?) ?? 'custom',
        rawSecret: (req.params['secret'] as String?) ?? '',
        deviceId: req.sessionId,
        deviceLabel: req.sessionId,
      );
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: summary.toJson(),
      );
    });

    _dispatcher.register(RemoteActions.keysRotate, (req) async {
      final summary = await _settingsSync.addOrRotateKey(
        keyId: (req.params['keyId'] as String?) ?? '',
        provider: (req.params['provider'] as String?) ?? 'custom',
        rawSecret: (req.params['secret'] as String?) ?? '',
        deviceId: req.sessionId,
        deviceLabel: req.sessionId,
      );
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: summary.toJson(),
      );
    });

    _dispatcher.register(RemoteActions.keysRemove, (req) async {
      final ok = await _settingsSync.removeKey(
        keyId: (req.params['keyId'] as String?) ?? '',
        deviceId: req.sessionId,
        deviceLabel: req.sessionId,
      );
      return RemoteCommandAck(ok: ok, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.fileCreate, (req) async {
      final data = await _codeBridge.createEntry(
        relativePath: (req.params['path'] as String?) ?? '',
        isDir: req.params['isDir'] == true,
        initialContent: (req.params['content'] as String?) ?? '',
      );
      return RemoteCommandAck(ok: true, commandId: req.id, data: data);
    });

    _dispatcher.register(RemoteActions.fileRename, (req) async {
      final data = await _codeBridge.renameEntry(
        oldPath: (req.params['oldPath'] as String?) ?? '',
        newPath: (req.params['newPath'] as String?) ?? '',
      );
      return RemoteCommandAck(ok: true, commandId: req.id, data: data);
    });

    _dispatcher.register(RemoteActions.fileDelete, (req) async {
      final data = await _codeBridge.deleteEntry(
        (req.params['path'] as String?) ?? '',
      );
      return RemoteCommandAck(ok: true, commandId: req.id, data: data);
    });

    _dispatcher.register(RemoteActions.fileSearch, (req) async {
      final hits = await _codeBridge.search(
        (req.params['query'] as String?) ?? '',
      );
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: {'results': hits},
      );
    });
  }

  Future<void> toggleServer(bool enabled) async {
    if (enabled) {
      await startServer();
    } else {
      await stopServer();
    }
  }

  Future<void> startServer() async {
    state = state.copyWith(isBusy: true, clearError: true);
    final wifi = await _channel.inspectWifi();
    if (!wifi.isReady) {
      state = state.copyWith(
        isBusy: false,
        isRunning: false,
        wifiInfo: wifi,
        error: wifi.error ??
            'No active WiFi IPv4 address. Connect phone and PC to the same WiFi network.',
      );
      return;
    }

    _server ??= PcModeServer(
      pairingManager: _pairing,
      bus: _bus,
      commandDispatcher: _dispatcher,
      terminalBridge: _terminalBridge,
      codeBridge: _codeBridge,
      browserBridge: _browserBridge,
      preferredPort: state.config.port,
      maskedModelsProvider: () =>
          ref.read(modelRouterV2Provider).toMaskedSummary(),
      logsZipProvider: (goalId) async {
        final path = await ref
            .read(goalControllerProvider.notifier)
            .exportLogsZip(goalId);
        return path != null ? File(path) : null;
      },
      onPresenceChanged: _syncSessions,
    );

    try {
      final url = await _server!.start(
        bindIp: wifi.ip!,
        wifiSsid: wifi.ssid,
        overridePort: state.config.port,
      );
      final pairUrl = _pairing.buildPairingUrl(
        ip: wifi.ip!,
        port: _server!.port,
      );
      await _channel.startPcModeService(
        url: url,
        ip: wifi.ip!,
        port: _server!.port,
        ssid: wifi.ssid,
        stopOnWifiChange: state.config.stopOnWifiChange,
      );
      state = state.copyWith(
        isBusy: false,
        isRunning: true,
        config: state.config.copyWith(enabled: true),
        wifiInfo: wifi,
        serverUrl: url,
        pairingCode: _pairing.pairingCode,
        pairingUrl: pairUrl,
        sessions: _pairing.sessions,
      );
    } catch (e) {
      state = state.copyWith(
        isBusy: false,
        isRunning: false,
        wifiInfo: wifi,
        error: 'Failed to start PC Mode server on ${wifi.ip}:${state.config.port}: $e',
      );
    }
  }

  Future<void> stopServer() async {
    state = state.copyWith(isBusy: true);
    await _server?.stop();
    await _channel.stopPcModeService();
    state = state.copyWith(
      isBusy: false,
      isRunning: false,
      config: state.config.copyWith(enabled: false),
      clearServerUrl: true,
      clearPairingUrl: true,
      sessions: _pairing.sessions,
    );
  }

  void regeneratePairingCode() {
    final code = _pairing.regenerateCode();
    final ip = _server?.boundIp;
    final port = _server?.port ?? state.config.port;
    state = state.copyWith(
      pairingCode: code,
      pairingUrl: ip != null ? _pairing.buildPairingUrl(ip: ip, port: port) : null,
    );
  }

  void setStopOnWifiChange(bool value) {
    state = state.copyWith(
      config: state.config.copyWith(stopOnWifiChange: value),
    );
  }

  void setGlobalViewOnly(bool value) {
    _pairing.globalViewOnly = value;
    state = state.copyWith(
      config: state.config.copyWith(globalViewOnly: value),
      sessions: _pairing.sessions,
    );
  }

  void setSessionViewOnly(String sessionId, bool viewOnly) {
    _pairing.setSessionViewOnly(sessionId, viewOnly);
    _syncSessions();
  }

  void revokeSession(String sessionId) {
    _pairing.revokeSession(sessionId);
    _syncSessions();
  }

  void revokeAllSessions() {
    _pairing.revokeAll();
    _syncSessions();
  }

  void _syncSessions() {
    state = state.copyWith(
      sessions: _pairing.sessions,
      isLocked: _pairing.isLocked,
      lockedUntil: _pairing.lockedUntil,
    );
  }
}

final pcModeControllerProvider = NotifierProvider<PcModeController, PcModeState>(
  PcModeController.new,
);
