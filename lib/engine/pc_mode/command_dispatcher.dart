import 'dart:async';
import 'pairing_manager.dart';
import 'pc_mode_models.dart';

/// Allowed remote actions accepted on the Command Channel (§5).
class RemoteActions {
  const RemoteActions._();

  static const String chatSend = 'chat.send';
  static const String chatStop = 'chat.stop';
  static const String chatApprove = 'chat.approve';
  static const String chatSetAutoApprove = 'chat.set_auto_approve';
  static const String chatClear = 'chat.clear';
  static const String modeSet = 'mode.set';
  static const String goalStart = 'goal.start';
  static const String goalPause = 'goal.pause';
  static const String goalResume = 'goal.resume';
  static const String goalStop = 'goal.stop';
  static const String goalUnattended = 'goal.unattended';
  static const String goalLimits = 'goal.limits';
  static const String approvalResolve = 'approval.resolve';
  static const String inboxSend = 'inbox.send';
  static const String terminalInput = 'terminal.input';
  static const String terminalResize = 'terminal.resize';
  static const String terminalCreate = 'terminal.create';
  static const String terminalClose = 'terminal.close';
  static const String fileOpen = 'file.open';
  static const String fileDiff = 'file.diff';
  static const String fileSave = 'file.save';
  static const String fileUpload = 'file.upload';
  static const String fileAskAgent = 'file.ask_agent';
  static const String browserPause = 'browser.pause';
  static const String browserTakeOver = 'browser.take_over';
  static const String browserStop = 'browser.stop';
  static const String browserClick = 'browser.click';
  static const String browserType = 'browser.type';
  static const String browserOpen = 'browser.open';
  static const String browserScroll = 'browser.scroll';
  static const String browserApprove = 'browser.approve';
  static const String browserExportApis = 'browser.export_apis';
  static const String phoneOnlyBiometric = 'security.biometric';
  static const String settingsWrite = 'settings.write';
  static const String settingsEditing = 'settings.editing';
  static const String keysAdd = 'keys.add';
  static const String keysRotate = 'keys.rotate';
  static const String keysRemove = 'keys.remove';
  static const String diffgateResolve = 'diffgate.resolve';
  static const String guardResolve = 'guard.resolve';
  static const String qualityAction = 'quality.action';
  static const String checkpointRollback = 'checkpoint.rollback';
  static const String costRaiseCap = 'cost.raise_cap';
  static const String voiceTurn = 'voice.turn';
  static const String voiceDictate = 'voice.dictate';
  static const String fileCreate = 'file.create';
  static const String fileDelete = 'file.delete';
  static const String fileRename = 'file.rename';
  static const String fileSearch = 'file.search';
  static const String indexRebuild = 'index.rebuild';
  static const String githubAction = 'github.action';
  static const String reportExport = 'report.export';
  static const String projectsCreate = 'projects.create';
  static const String projectsSwitch = 'projects.switch';
  static const String projectsRename = 'projects.rename';
  static const String projectsDelete = 'projects.delete';
  static const String pcModeSetViewOnly = 'pc_mode.set_view_only';
  static const String pcModeRevokeSession = 'pc_mode.revoke_session';
  static const String pcModeRevokeAll = 'pc_mode.revoke_all';
  static const String pcModeRegenerateCode = 'pc_mode.regenerate_code';
  static const String pcModeStopServer = 'pc_mode.stop_server';
  static const String pcModeSetStopOnWifi = 'pc_mode.set_stop_on_wifi';
  static const String configSaveRaw = 'config.save_raw';
  static const String hooksUpsert = 'hooks.upsert';
  static const String hooksDelete = 'hooks.delete';
  static const String skillsUpsert = 'skills.upsert';
  static const String skillsDelete = 'skills.delete';
  static const String memoryUpsert = 'memory.upsert';
  static const String memoryDelete = 'memory.delete';
  static const String routerUpdatePolicy = 'router.update_policy';
  static const String routerUpdateRoute = 'router.update_route';
  static const String apiRecheck = 'api.recheck';

  static const Set<String> all = {
    chatSend,
    chatStop,
    chatApprove,
    chatSetAutoApprove,
    chatClear,
    modeSet,
    goalStart,
    goalPause,
    goalResume,
    goalStop,
    goalUnattended,
    goalLimits,
    approvalResolve,
    inboxSend,
    terminalInput,
    terminalResize,
    terminalCreate,
    terminalClose,
    fileOpen,
    fileDiff,
    fileSave,
    fileUpload,
    fileAskAgent,
    browserPause,
    browserTakeOver,
    browserStop,
    browserClick,
    browserType,
    browserOpen,
    browserScroll,
    browserApprove,
    browserExportApis,
    phoneOnlyBiometric,
    settingsWrite,
    settingsEditing,
    keysAdd,
    keysRotate,
    keysRemove,
    diffgateResolve,
    guardResolve,
    qualityAction,
    checkpointRollback,
    costRaiseCap,
    voiceTurn,
    voiceDictate,
    fileCreate,
    fileDelete,
    fileRename,
    fileSearch,
    indexRebuild,
    githubAction,
    reportExport,
    projectsCreate,
    projectsSwitch,
    projectsRename,
    projectsDelete,
    pcModeSetViewOnly,
    pcModeRevokeSession,
    pcModeRevokeAll,
    pcModeRegenerateCode,
    pcModeStopServer,
    pcModeSetStopOnWifi,
    configSaveRaw,
    hooksUpsert,
    hooksDelete,
    skillsUpsert,
    skillsDelete,
    memoryUpsert,
    memoryDelete,
    routerUpdatePolicy,
    routerUpdateRoute,
    apiRecheck,
  };

  /// Actions that are strictly read-only and permitted even in view-only mode.
  static const Set<String> readOnly = {
    fileOpen,
    fileDiff,
  };

  /// Control/interactive actions that must NEVER block behind `_serialChain`
  /// so a long-running agent turn cannot deadlock Stop, Approve, Terminal, or Settings.
  static const Set<String> concurrent = {
    chatSend,
    chatStop,
    chatApprove,
    chatSetAutoApprove,
    chatClear,
    approvalResolve,
    terminalInput,
    terminalResize,
    pcModeSetViewOnly,
    pcModeStopServer,
    apiRecheck,
  };

  /// Actions that require confirmation directly on the phone (§5).
  static const Set<String> requiresPhoneConfirmation = {
    phoneOnlyBiometric,
  };
}

typedef RemoteCommandHandler = Future<RemoteCommandAck> Function(
  RemoteCommandRequest request,
);

/// Validates and serializes every remote command from N browser viewers (§5).
///
/// Guarantees:
/// - Auth token & session check performed before enqueueing.
/// - `view-only mode` (global or per-session) blocks all mutating commands.
/// - Commands execute strictly sequentially (last command wins, zero races).
/// - Phone-only / biometric commands return `needsPhoneConfirmation: true`.
class CommandDispatcher {
  CommandDispatcher({
    required this.pairingManager,
    this.onNotifyPhone,
  });

  final PairingManager pairingManager;
  final void Function(String title, String body)? onNotifyPhone;

  final Map<String, RemoteCommandHandler> _handlers = {};
  Future<void> _serialChain = Future.value();
  int _seq = 0;

  void register(String action, RemoteCommandHandler handler) {
    _handlers[action] = handler;
  }

  /// Validates and runs [action] on the phone's serialized command queue.
  Future<RemoteCommandAck> dispatch({
    required PcRemoteSession session,
    required String action,
    required Map<String, dynamic> params,
  }) async {
    _seq++;
    final cmdId = 'cmd_${DateTime.now().millisecondsSinceEpoch}_$_seq';

    if (!RemoteActions.all.contains(action)) {
      return RemoteCommandAck(
        ok: false,
        commandId: cmdId,
        status: 'rejected',
        message: 'Unknown or disallowed action: $action',
      );
    }

    if (RemoteActions.requiresPhoneConfirmation.contains(action)) {
      onNotifyPhone?.call(
        'Phone confirmation required',
        'A remote session requested "$action". Confirm on this device.',
      );
      return RemoteCommandAck(
        ok: false,
        commandId: cmdId,
        status: 'needs_phone_confirmation',
        needsPhoneConfirmation: true,
        message: 'needs phone confirmation',
      );
    }

    final isReadOnlyAction = RemoteActions.readOnly.contains(action);
    final isSelfViewOnlyToggle =
        action == RemoteActions.pcModeSetViewOnly &&
        params['global'] != true &&
        !pairingManager.globalViewOnly;
    if (!isReadOnlyAction &&
        !isSelfViewOnlyToggle &&
        pairingManager.isEffectiveViewOnly(session)) {
      return RemoteCommandAck(
        ok: false,
        commandId: cmdId,
        status: 'forbidden',
        message: 'Session is in view-only mode; commands are blocked.',
      );
    }

    final handler = _handlers[action];
    if (handler == null) {
      return RemoteCommandAck(
        ok: false,
        commandId: cmdId,
        status: 'unavailable',
        message: 'Handler not wired for action: $action',
      );
    }

    final req = RemoteCommandRequest(
      id: cmdId,
      action: action,
      params: params,
      sessionId: session.id,
      receivedAt: DateTime.now(),
    );

    if (RemoteActions.concurrent.contains(action)) {
      try {
        return await handler(req);
      } catch (e) {
        return RemoteCommandAck(
          ok: false,
          commandId: cmdId,
          status: 'error',
          message: e.toString(),
        );
      }
    }

    final completer = Completer<RemoteCommandAck>();
    _serialChain = _serialChain.then((_) async {
      try {
        final ack = await handler(req);
        if (!completer.isCompleted) completer.complete(ack);
      } catch (e) {
        if (!completer.isCompleted) {
          completer.complete(
            RemoteCommandAck(
              ok: false,
              commandId: cmdId,
              status: 'error',
              message: e.toString(),
            ),
          );
        }
      }
    });
    return completer.future;
  }
}
