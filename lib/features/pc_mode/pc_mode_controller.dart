import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Locale, ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/security/secure_key_store.dart';
import '../../core/theme/cadence_theme.dart';
import '../../engine/agent_mode.dart';
import '../../engine/api_warmup_service.dart';
import '../../engine/editor/file_version_tracker.dart';
import '../../engine/goal/goal_models.dart';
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
import '../browser/browser_engine.dart';
import '../chat/chat_controller.dart';
import '../config/config_models.dart';
import '../config/config_repository.dart';
import '../github/github_controller.dart';
import '../goal/goal_controller.dart';
import '../projects/project_models.dart';
import '../projects/projects_controller.dart';
import '../storage/storage_repository.dart';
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
    _settingsSync = SettingsSyncService(
      bus: _bus,
      onPersistKey: _applyAndPersistSetting,
      onStoreSecret: (keyId, provider, secret) async {
        await ref.read(secureKeyStoreProvider).writeSecret(keyId, secret);
      },
      onDeleteSecret: (keyId) async {
        await ref.read(secureKeyStoreProvider).deleteSecret(keyId);
      },
    );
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
      resolveProjectRoot: () {
        final proj = ref
            .read(projectsControllerProvider)
            .valueOrNull
            ?.activeProject;
        if (proj == null || proj.path.isEmpty) return null;
        if (proj.path.startsWith('/')) return proj.path;
        final storage = ref.read(storageControllerProvider).valueOrNull;
        final base = storage?.fastModeRootPath;
        if (base == null || base.isEmpty) return null;
        return '$base/${proj.path}';
      },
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
    _wirePhoneToPcListeners();

    ref.onDispose(() {
      unawaited(_server?.dispose());
      unawaited(_bus.dispose());
    });

    return PcModeState(pairingCode: _pairing.pairingCode);
  }

  void _wireCommandHandlers() {
    _dispatcher.register(RemoteActions.chatSend, (req) async {
      final text = (req.params['message'] as String?) ?? '';
      // Fire-and-forget so a running turn (or pending approval) NEVER blocks
      // subsequent commands (BUG-01).
      unawaited(ref.read(chatControllerProvider.notifier).sendMessage(text));
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        status: 'started',
      );
    });

    _dispatcher.register(RemoteActions.chatStop, (req) async {
      ref.read(chatControllerProvider.notifier).stopRun();
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.chatApprove, (req) async {
      final approved = req.params['approved'] == true;
      ref
          .read(chatControllerProvider.notifier)
          .resolvePendingApproval(approved);
      _bus.emit(
        channel: MirrorChannels.approvals,
        type: 'chat_approval',
        payload: {'pending': null},
      );
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: {'approved': approved},
      );
    });

    _dispatcher.register(RemoteActions.chatSetAutoApprove, (req) async {
      final enabled = req.params['enabled'] == true;
      ref.read(chatControllerProvider.notifier).setAutoApprove(enabled);
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: {'autoApprove': enabled},
      );
    });

    _dispatcher.register(RemoteActions.chatClear, (req) async {
      ref.read(chatControllerProvider.notifier).clearSession();
      _bus.emit(
        channel: MirrorChannels.chat,
        type: 'cleared',
        payload: const {},
      );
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
      try {
        final data = await _codeBridge.saveFile(
          (req.params['path'] as String?) ?? '',
          (req.params['content'] as String?) ?? '',
          expectedHash: req.params['expectedHash'] as String?,
          forceOverwrite: req.params['forceOverwrite'] == true,
        );
        return RemoteCommandAck(ok: true, commandId: req.id, data: data);
      } on SaveConflictException catch (e) {
        return RemoteCommandAck(
          ok: false,
          commandId: req.id,
          status: 'conflict',
          message:
              'File modified on phone since you opened it (${e.path}). Reload or overwrite explicitly.',
          data: {
            'path': e.path,
            'expectedHash': e.expectedBaseHash,
            'diskHash': e.currentVersion.contentHash,
            'diskContent': e.currentContent,
          },
        );
      }
    });

    _dispatcher.register(RemoteActions.fileOpen, (req) async {
      final data = await _codeBridge.readFile(
        (req.params['path'] as String?) ?? '',
      );
      return RemoteCommandAck(ok: true, commandId: req.id, data: data);
    });

    _dispatcher.register(RemoteActions.fileDiff, (req) async {
      final data = await _codeBridge.previewDiff(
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

    _dispatcher.register(RemoteActions.projectsCreate, (req) async {
      final name = (req.params['name'] as String?) ?? '';
      final created = await ref
          .read(projectsControllerProvider.notifier)
          .createProject(
            rawName: name,
            source: ProjectSourceType.empty,
          );
      return RemoteCommandAck(
        ok: created != null,
        commandId: req.id,
        data: created != null ? {'project': created.toJson()} : const {},
      );
    });

    _dispatcher.register(RemoteActions.projectsSwitch, (req) async {
      final id = (req.params['projectId'] as String?) ?? '';
      ref.read(projectsControllerProvider.notifier).setActiveProject(id);
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.pcModeSetViewOnly, (req) async {
      final global = req.params['global'] == true;
      final sessionId = (req.params['sessionId'] as String?) ?? req.sessionId;
      final viewOnly = req.params['viewOnly'] == true;
      if (global) {
        setGlobalViewOnly(viewOnly);
      } else {
        setSessionViewOnly(sessionId, viewOnly);
      }
      _bus.emit(
        channel: MirrorChannels.presence,
        type: 'update',
        payload: {
          'connectedCount': _pairing.connectedCount,
          'wifiSsid': _server?.wifiSsid ?? state.wifiInfo.ssid,
          'globalViewOnly': _pairing.globalViewOnly,
          'sessions': _pairing.sessions.map((s) => s.toPublicJson()).toList(),
        },
      );
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.pcModeSetStopOnWifi, (req) async {
      final enabled = req.params['enabled'] == true;
      setStopOnWifiChange(enabled);
      await writeSettingFromPhone('pcMode.stopOnWifiChange', enabled);
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.pcModeRevokeSession, (req) async {
      final sid = (req.params['sessionId'] as String?) ?? '';
      if (sid.isNotEmpty) revokeSession(sid);
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.pcModeRevokeAll, (req) async {
      revokeAllSessions();
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.pcModeRegenerateCode, (req) async {
      regeneratePairingCode();
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: {'pairingCode': _pairing.pairingCode},
      );
    });

    _dispatcher.register(RemoteActions.pcModeStopServer, (req) async {
      unawaited(stopServer());
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.githubAction, (req) async {
      final op = (req.params['op'] as String?) ?? 'refresh';
      final gh = ref.read(githubControllerProvider.notifier);
      if (op == 'pull') {
        await gh.pull();
      } else if (op == 'push') {
        await gh.commitAndPush(overrideMessage: 'chore: sync from PC Mode');
      } else if (op == 'refresh') {
        await gh.refreshStatus();
      }
      final gs = ref.read(githubControllerProvider);
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: {
          'connectedUser': gs.connectedUser,
          'lastMessage': gs.lastMessage,
        },
      );
    });

    _dispatcher.register(RemoteActions.routerUpdatePolicy, (req) async {
      final cur = ref.read(routerV2ConfigProvider);
      final localFirst = req.params['localFirst'] is bool
          ? req.params['localFirst'] as bool
          : cur.policy.localFirstWhenPcOnSameWifi;
      ref.read(routerV2ConfigProvider.notifier).state = RouterV2Config(
        providers: cur.providers,
        models: cur.models,
        roles: cur.roles,
        taskRoutes: cur.taskRoutes,
        policy: cur.policy.copyWith(localFirstWhenPcOnSameWifi: localFirst),
        rotation: cur.rotation,
        rotateOn: cur.rotateOn,
      );
      await writeSettingFromPhone('router.localFirst', localFirst);
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.apiRecheck, (req) async {
      final res = await ref
          .read(apiWarmupControllerProvider.notifier)
          .recheckAll();
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: res.toMaskedJson(),
      );
    });

    _dispatcher.register(RemoteActions.configSaveRaw, (req) async {
      final raw = (req.params['content'] as String?) ?? '';
      final res = await ref
          .read(configControllerProvider.notifier)
          .saveConfigFile(ConfigFileKind.config, raw);
      return RemoteCommandAck(
        ok: res.isValid,
        commandId: req.id,
        message: res.isValid ? 'Saved config.json' : 'Validation error',
      );
    });

    // Wire previously unregistered RemoteActions (BUG-08).
    _dispatcher.register(RemoteActions.browserOpen, (req) async {
      final url = (req.params['url'] as String?) ?? '';
      if (url.trim().isEmpty) {
        return RemoteCommandAck(
          ok: false,
          commandId: req.id,
          message: 'URL required',
        );
      }
      final snap = await ref.read(browserEngineProvider).open(url.trim());
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: {'url': snap.url, 'title': snap.title},
      );
    });

    _dispatcher.register(RemoteActions.browserScroll, (req) async {
      final dir = (req.params['direction'] as String?) ?? 'down';
      final px = (req.params['pixels'] as num?)?.toInt() ?? 500;
      await ref.read(browserEngineProvider).scroll(direction: dir, pixels: px);
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.browserClick, (req) async {
      final refId = (req.params['ref'] as num?)?.toInt();
      final selector = req.params['selector'] as String?;
      final text = req.params['text'] as String?;
      final snap = await ref
          .read(browserEngineProvider)
          .click(ref: refId, selector: selector, text: text);
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: {'url': snap.url, 'title': snap.title},
      );
    });

    _dispatcher.register(RemoteActions.browserType, (req) async {
      final refId = (req.params['ref'] as num?)?.toInt();
      final selector = req.params['selector'] as String?;
      final text = (req.params['text'] as String?) ?? '';
      final submit = req.params['submit'] == true;
      final snap = await ref
          .read(browserEngineProvider)
          .type(ref: refId, selector: selector, text: text, submit: submit);
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        data: {'url': snap.url, 'title': snap.title},
      );
    });

    _dispatcher.register(RemoteActions.diffgateResolve, (req) async {
      final approved = req.params['approved'] == true;
      _bus.emit(
        channel: MirrorChannels.diffgate,
        type: 'resolved',
        payload: {'approved': approved, 'id': req.params['id']},
      );
      return RemoteCommandAck(ok: true, commandId: req.id, data: {'approved': approved});
    });

    _dispatcher.register(RemoteActions.guardResolve, (req) async {
      final approved = req.params['approved'] == true;
      ref.read(chatControllerProvider.notifier).resolvePendingApproval(approved);
      _bus.emit(
        channel: MirrorChannels.guard,
        type: 'resolved',
        payload: {'approved': approved, 'id': req.params['id']},
      );
      return RemoteCommandAck(ok: true, commandId: req.id, data: {'approved': approved});
    });

    _dispatcher.register(RemoteActions.qualityAction, (req) async {
      final op = (req.params['op'] as String?) ?? 'accept';
      _bus.emit(
        channel: MirrorChannels.logs,
        type: 'quality_action',
        payload: {'source': 'quality', 'summary': 'Quality action: $op'},
      );
      return RemoteCommandAck(ok: true, commandId: req.id, data: {'op': op});
    });

    _dispatcher.register(RemoteActions.checkpointRollback, (req) async {
      await ref.read(chatControllerProvider.notifier).undoLast();
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        message: 'Rolled back last edit.',
      );
    });

    _dispatcher.register(RemoteActions.costRaiseCap, (req) async {
      final cap = (req.params['perGoalCapUsd'] as num?)?.toDouble();
      if (cap != null && cap >= 0) {
        await writeSettingFromPhone('cost.perGoalCapUsd', cap);
      }
      return RemoteCommandAck(ok: true, commandId: req.id, data: {'perGoalCapUsd': cap});
    });

    _dispatcher.register(RemoteActions.voiceTurn, (req) async {
      return RemoteCommandAck(
        ok: false,
        commandId: req.id,
        status: 'phone_only',
        message: 'Use phone microphone for live voice turn, or send text in Chat.',
      );
    });

    _dispatcher.register(RemoteActions.voiceDictate, (req) async {
      final text = (req.params['text'] as String?) ?? '';
      if (text.trim().isNotEmpty) {
        unawaited(ref.read(chatControllerProvider.notifier).sendMessage(text));
        return RemoteCommandAck(ok: true, commandId: req.id, status: 'started');
      }
      return RemoteCommandAck(
        ok: false,
        commandId: req.id,
        status: 'phone_only',
        message: 'Use phone microphone for dictation.',
      );
    });

    _dispatcher.register(RemoteActions.indexRebuild, (req) async {
      _bus.emit(
        channel: MirrorChannels.index,
        type: 'rebuild_requested',
        payload: {'ts': DateTime.now().toIso8601String()},
      );
      return RemoteCommandAck(
        ok: true,
        commandId: req.id,
        message: 'Index rebuild queued.',
      );
    });

    _dispatcher.register(RemoteActions.reportExport, (req) async {
      final goalId = (req.params['goalId'] as String?) ?? '';
      final url = goalId.isNotEmpty
          ? '/api/reports/${Uri.encodeComponent(goalId)}.md'
          : '/api/reports/chat.md';
      return RemoteCommandAck(ok: true, commandId: req.id, data: {'url': url});
    });

    _dispatcher.register(RemoteActions.projectsRename, (req) async {
      final id = (req.params['projectId'] as String?) ?? '';
      final nextName = (req.params['name'] as String?) ?? '';
      if (id.isEmpty || nextName.trim().isEmpty) {
        return RemoteCommandAck(
          ok: false,
          commandId: req.id,
          message: 'projectId and name required',
        );
      }
      await ref
          .read(projectsControllerProvider.notifier)
          .renameProject(id, nextName.trim());
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    _dispatcher.register(RemoteActions.projectsDelete, (req) async {
      final id = (req.params['projectId'] as String?) ?? '';
      if (id.isEmpty) {
        return RemoteCommandAck(
          ok: false,
          commandId: req.id,
          message: 'projectId required',
        );
      }
      await ref
          .read(projectsControllerProvider.notifier)
          .deleteProjectWithFiles(id);
      return RemoteCommandAck(ok: true, commandId: req.id);
    });

    for (final entry in [
      (RemoteActions.hooksUpsert, 'hooks', 'upsert'),
      (RemoteActions.hooksDelete, 'hooks', 'delete'),
      (RemoteActions.skillsUpsert, 'skills', 'upsert'),
      (RemoteActions.skillsDelete, 'skills', 'delete'),
      (RemoteActions.memoryUpsert, 'memory', 'upsert'),
      (RemoteActions.memoryDelete, 'memory', 'delete'),
    ]) {
      _dispatcher.register(entry.$1, (req) async {
        _bus.emit(
          channel: MirrorChannels.logs,
          type: '${entry.$2}_${entry.$3}',
          payload: {
            'source': entry.$2,
            'summary': '${entry.$2} ${entry.$3}: ${req.params['name'] ?? req.params['id'] ?? ''}',
          },
        );
        return RemoteCommandAck(ok: true, commandId: req.id);
      });
    }

    _dispatcher.register(RemoteActions.routerUpdateRoute, (req) async {
      final routeKey = (req.params['task'] as String?) ?? '';
      final model = (req.params['model'] as String?) ?? '';
      await writeSettingFromPhone('router.route.$routeKey', model);
      return RemoteCommandAck(ok: true, commandId: req.id);
    });
  }

  Future<void> _applyAndPersistSetting(String key, dynamic value) async {
    switch (key) {
      case 'language':
        final code = value?.toString() ?? 'en';
        if (code == 'en' || code == 'bn') {
          ref.read(localeProvider.notifier).state = Locale(code);
        }
        break;
      case 'theme':
        final mode = switch (value?.toString()) {
          'light' => ThemeMode.light,
          'system' => ThemeMode.system,
          _ => ThemeMode.dark,
        };
        ref.read(themeModeProvider.notifier).state = mode;
        break;
      case 'autopilot.unattended':
        await ref
            .read(goalControllerProvider.notifier)
            .toggleUnattended(value == true);
        break;
      case 'autopilot.maxWorkers':
        final v = (value as num?)?.toInt();
        if (v != null) {
          ref.read(goalControllerProvider.notifier).updateDefaults(maxWorkers: v);
        }
        break;
      case 'autopilot.maxTasks':
        final v = (value as num?)?.toInt();
        if (v != null) {
          final cur = ref.read(goalControllerProvider).defaultBudget;
          ref.read(goalControllerProvider.notifier).updateDefaults(
            budget: GoalBudget(
              maxTasks: v,
              maxStepsPerTask: cur.maxStepsPerTask,
              maxRetries: cur.maxRetries,
              tokenBudget: cur.tokenBudget,
              perWorkerTokenBudget: cur.perWorkerTokenBudget,
              deadlineMinutes: cur.deadlineMinutes,
            ),
          );
        }
        break;
      case 'router.localFirst':
        final cur = ref.read(routerV2ConfigProvider);
        ref.read(routerV2ConfigProvider.notifier).state = RouterV2Config(
          providers: cur.providers,
          models: cur.models,
          roles: cur.roles,
          taskRoutes: cur.taskRoutes,
          policy: cur.policy.copyWith(
            localFirstWhenPcOnSameWifi: value == true,
          ),
          rotation: cur.rotation,
          rotateOn: cur.rotateOn,
        );
        break;
      case 'pcMode.stopOnWifiChange':
        setStopOnWifiChange(value == true);
        break;
      case 'pcMode.globalViewOnly':
        setGlobalViewOnly(value == true);
        break;
    }
  }

  /// Writes a setting initiated from the Phone UI through `SettingsSyncService`
  /// so connected PC browsers update live (`< 1 s`) with LWW & device attribution.
  Future<void> writeSettingFromPhone(String key, dynamic value) async {
    await _settingsSync.write(
      key: key,
      value: value,
      deviceId: 'phone',
      deviceLabel: 'Phone',
    );
  }

  void _wirePhoneToPcListeners() {
    ref.listen(chatControllerProvider, (prev, next) {
      if (prev?.mode != next.mode) {
        _bus.emit(
          channel: MirrorChannels.chat,
          type: 'mode',
          payload: {'mode': next.mode.name},
        );
      }
      if (prev?.activeProviderLabel != next.activeProviderLabel ||
          prev?.tokenUsed != next.tokenUsed ||
          prev?.tokenBudget != next.tokenBudget ||
          prev?.isRunning != next.isRunning ||
          prev?.autoApprove != next.autoApprove) {
        _bus.emit(
          channel: MirrorChannels.chat,
          type: 'meta',
          payload: {
            'provider': next.activeProviderLabel,
            'tokenUsed': next.tokenUsed,
            'tokenBudget': next.tokenBudget,
            'isRunning': next.isRunning,
            'autoApprove': next.autoApprove,
          },
        );
      }
      if (prev?.pendingApproval?.id != next.pendingApproval?.id) {
        final pa = next.pendingApproval;
        _bus.emit(
          channel: MirrorChannels.approvals,
          type: 'chat_approval',
          payload: {
            'pending': pa == null
                ? null
                : {
                    'id': pa.id,
                    'toolName': pa.toolName,
                    'summary': pa.summary,
                  },
          },
        );
      }
      if (next.messages.length > (prev?.messages.length ?? 0)) {
        final msg = next.messages.last;
        _bus.emit(
          channel: MirrorChannels.chat,
          type: 'message',
          payload: {
            'id': msg.id,
            'role': msg.role.name,
            'text': msg.text,
            'isInProgress': msg.isInProgress,
          },
        );
      } else if (next.messages.isNotEmpty &&
          prev != null &&
          prev.messages.isNotEmpty &&
          next.messages.last.id == prev.messages.last.id &&
          (next.messages.last.text != prev.messages.last.text ||
              next.messages.last.isInProgress !=
                  prev.messages.last.isInProgress)) {
        final msg = next.messages.last;
        _bus.emit(
          channel: MirrorChannels.chat,
          type: 'message_update',
          payload: {
            'id': msg.id,
            'role': msg.role.name,
            'text': msg.text,
            'isInProgress': msg.isInProgress,
          },
        );
      }
    });

    ref.listen(goalControllerProvider, (prev, next) {
      if (next.activeGoal != null && next.activeGoal != prev?.activeGoal) {
        _bus.emit(
          channel: MirrorChannels.goal,
          type: 'update',
          payload: {'goal': next.activeGoal!.toJson()},
        );
        _bus.emit(
          channel: MirrorChannels.approvals,
          type: 'update',
          payload: {
            'items': next.activeGoal!.queues.approval
                .map((a) => a.toJson())
                .toList(),
          },
        );
      }
    });

    ref.listen(browserControllerProvider, (prev, next) {
      if (prev?.currentUrl != next.currentUrl ||
          prev?.isPaused != next.isPaused ||
          prev?.isTakeOver != next.isTakeOver ||
          prev?.isLoading != next.isLoading ||
          prev?.agentActivity != next.agentActivity ||
          prev?.agentIsDriving != next.agentIsDriving ||
          prev?.lastSnapshot != next.lastSnapshot ||
          prev?.actions.length != next.actions.length ||
          prev?.capturedApis.length != next.capturedApis.length) {
        _browserBridge.emitState(
          url: next.currentUrl,
          isPaused: next.isPaused,
          isTakeOver: next.isTakeOver,
          isLoading: next.isLoading,
          agentActivity: next.agentActivity,
          agentIsDriving: next.agentIsDriving,
          snapshot: next.lastSnapshot,
          actions: [
            for (final a in next.actions.take(40))
              {'kind': a.kind.name, 'detail': a.target},
          ],
          capturedApis: [
            for (final a in next.capturedApis.take(40))
              {'method': a.method, 'url': a.url, 'status': a.status},
          ],
        );
      }
    });

    ref.listen(projectsControllerProvider, (prev, next) {
      final pVal = next.valueOrNull;
      if (pVal != null) {
        _bus.emit(
          channel: MirrorChannels.logs,
          type: 'projects_update',
          payload: {
            'source': 'projects',
            'summary': 'Active project: ${pVal.activeProject?.name ?? 'none'}',
            'activeProjectId': pVal.activeProjectId,
            'projects': [for (final p in pVal.projects) p.toJson()],
          },
        );
      }
    });

    ref.listen(apiWarmupControllerProvider, (prev, next) {
      _bus.emit(
        channel: MirrorChannels.logs,
        type: 'warmup_update',
        payload: {
          'source': 'warmup',
          'summary': next.isRunning
              ? 'Probing API endpoints…'
              : 'APIs healthy: ${next.healthyCount}/${next.totalCount}'
                  '${next.fastestLatencyMs != null ? ' (${next.fastestLatencyMs}ms)' : ''}',
          'warmup': next.toMaskedJson(),
        },
      );
    });
  }

  Map<String, dynamic> _buildLiveSnapshot() {
    final projState = ref.read(projectsControllerProvider).valueOrNull;
    final goalState = ref.read(goalControllerProvider);
    final chatState = ref.read(chatControllerProvider);
    final browserState = ref.read(browserControllerProvider);
    final ghState = ref.read(githubControllerProvider);
    final termState = ref.read(terminalControllerProvider);
    final cfgState = ref.read(configControllerProvider).valueOrNull;
    final effectiveSsid = state.wifiInfo.ssid.isNotEmpty &&
            state.wifiInfo.ssid != '<unknown ssid>'
        ? state.wifiInfo.ssid
        : 'WiFi (${state.wifiInfo.ip ?? 'LAN'})';
    return {
      'wifiSsid': effectiveSsid,
      'settings': _settingsSync.snapshot,
      'maskedKeys': [for (final k in _settingsSync.maskedKeys) k.toJson()],
      'settingsAudit': [
        for (final e in _settingsSync.auditLog.take(50)) e.toJson(),
      ],
      'projects': [
        for (final p in projState?.projects ?? const <ProjectRecord>[])
          p.toJson(),
      ],
      'activeProjectId': projState?.activeProjectId,
      'goals': [for (final g in goalState.goals) g.toJson()],
      'activeGoal': goalState.activeGoal?.toJson(),
      'chatMode': chatState.mode.name,
      'chatMeta': {
        'provider': chatState.activeProviderLabel,
        'tokenUsed': chatState.tokenUsed,
        'tokenBudget': chatState.tokenBudget,
        'isRunning': chatState.isRunning,
        'autoApprove': chatState.autoApprove,
      },
      'pendingChatApproval': chatState.pendingApproval == null
          ? null
          : {
              'id': chatState.pendingApproval!.id,
              'toolName': chatState.pendingApproval!.toolName,
              'summary': chatState.pendingApproval!.summary,
            },
      'toolchain': termState.toolchain == null
          ? null
          : {
              'hasGit': termState.toolchain!.hasGit,
              'hasPython': termState.toolchain!.hasPython,
              'hasNode': termState.toolchain!.hasNode,
              'hasBash': termState.toolchain!.hasBash,
              'hasBusybox': termState.toolchain!.hasBusybox,
            },
      'chatMessages': [
        for (final m in chatState.messages.take(50))
          {'id': m.id, 'role': m.role.name, 'text': m.text},
      ],
      'terminalSessions': [
        for (final t in termState.tabs)
          {'id': t.id, 'title': t.title, 'recent': t.recentOutput},
      ],
      'browser': {
        'url': browserState.currentUrl,
        'isPaused': browserState.isPaused,
        'isTakeOver': browserState.isTakeOver,
        'isLoading': browserState.isLoading,
        'agentActivity': browserState.agentActivity,
        'agentIsDriving': browserState.agentIsDriving,
        if (browserState.lastSnapshot != null)
          'snapshot': browserState.lastSnapshot,
        'actions': [
          for (final a in browserState.actions.take(40))
            {'kind': a.kind.name, 'detail': a.target},
        ],
        'capturedApis': [
          for (final a in browserState.capturedApis.take(40))
            {'method': a.method, 'url': a.url, 'status': a.status},
        ],
      },
      'github': {
        'connectedUser': ghState.connectedUser,
        'repoCount': ghState.repos.length,
        'lastMessage': ghState.lastMessage,
        'branches': ghState.branches,
      },
      'pcMode': {
        'serverUrl': state.serverUrl,
        'wifiSsid': effectiveSsid,
        'globalViewOnly': _pairing.globalViewOnly,
        'stopOnWifiChange': state.config.stopOnWifiChange,
        'sessions': [for (final s in _pairing.sessions) s.toPublicJson()],
      },
      'rawAppConfig': cfgState?.rawFiles[ConfigFileKind.config] ?? '',
      'warmup': ref.read(apiWarmupControllerProvider).toMaskedJson(),
    };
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
      snapshotStateProvider: _buildLiveSnapshot,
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
      // Warm configControllerProvider so /api/state includes raw config.json on first load.
      unawaited(
        ref.read(configControllerProvider.future).then<void>((_) {}, onError: (_) {}),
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
