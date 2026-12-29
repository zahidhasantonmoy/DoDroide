import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xterm/xterm.dart';
import '../../core/performance/low_ram_profile.dart';
import '../../engine/pc_mode/pc_mode_models.dart';
import '../../platform/pty_channel.dart';
import '../pc_mode/pc_mode_controller.dart';
import '../projects/projects_controller.dart';
import '../storage/storage_repository.dart';

class TerminalTabSession {
  TerminalTabSession({
    required this.id,
    required this.title,
    required this.terminal,
  });

  final String id;
  final String title;
  final Terminal terminal;

  final StringBuffer _recentBuffer = StringBuffer();
  static const int _maxRecentChars = 2048;

  void recordOutput(String chunk) {
    _recentBuffer.write(chunk);
    if (_recentBuffer.length > _maxRecentChars) {
      final str = _recentBuffer.toString();
      _recentBuffer
        ..clear()
        ..write(str.substring(str.length - _maxRecentChars));
    }
  }

  String get recentOutput => _recentBuffer.toString();
}

@immutable
class TerminalState {
  const TerminalState({
    this.tabs = const [],
    this.activeTabId,
    this.fontSize = 13,
    this.splitView = false,
    this.toolchain,
  });

  final List<TerminalTabSession> tabs;
  final String? activeTabId;
  final double fontSize;
  final bool splitView;
  final ToolchainStatus? toolchain;

  TerminalTabSession? get activeTab {
    if (activeTabId == null) return null;
    for (final t in tabs) {
      if (t.id == activeTabId) return t;
    }
    return tabs.isNotEmpty ? tabs.first : null;
  }

  TerminalState copyWith({
    List<TerminalTabSession>? tabs,
    String? activeTabId,
    double? fontSize,
    bool? splitView,
    ToolchainStatus? toolchain,
  }) {
    return TerminalState(
      tabs: tabs ?? this.tabs,
      activeTabId: activeTabId ?? this.activeTabId,
      fontSize: fontSize ?? this.fontSize,
      splitView: splitView ?? this.splitView,
      toolchain: toolchain ?? this.toolchain,
    );
  }
}

final ptyChannelProvider = Provider<PtyChannel>((ref) => const PtyChannel());

class TerminalController extends Notifier<TerminalState> {
  StreamSubscription<({String id, String data})>? _outputSub;
  int _seq = 0;
  bool _disposed = false;

  @override
  TerminalState build() {
    _disposed = false;
    final pty = ref.read(ptyChannelProvider);
    ref.onDispose(() {
      _disposed = true;
      _outputSub?.cancel();
      _outputSub = null;
      for (final tab in state.tabs) {
        pty.killSession(tab.id);
      }
    });
    Future.microtask(() {
      if (_disposed) return;
      _init();
    });
    return const TerminalState();
  }

  Future<void> _init() async {
    if (_disposed) return;
    final pty = ref.read(ptyChannelProvider);
    _outputSub ??= pty.outputStream.listen((ev) {
      if (_disposed) return;
      for (final tab in state.tabs) {
        if (tab.id == ev.id) {
          tab.recordOutput(ev.data);
          tab.terminal.write(ev.data);
          break;
        }
      }
      try {
        ref
            .read(pcModeControllerProvider.notifier)
            .terminalBridge
            .emitOutput(ev.id, ev.data);
      } catch (_) {}
    });
    final status = await pty.getToolchainStatus();
    if (_disposed) return;
    state = state.copyWith(toolchain: status);
    if (state.tabs.isEmpty) {
      await openNewTab();
    }
  }

  int get maxTabs => ref.read(deviceProfileProvider).isLowRam ? 3 : 5;

  Future<void> openNewTab({String? cwd}) async {
    if (state.tabs.length >= maxTabs) return;
    _seq++;
    final id = 'term_$_seq';
    final terminal = Terminal(maxLines: 2000);
    final pty = ref.read(ptyChannelProvider);

    terminal.onOutput = (data) {
      pty.writeInput(id, data);
    };
    terminal.onResize = (w, h, pw, ph) {
      pty.resize(id, h, w);
    };

    final session = TerminalTabSession(
      id: id,
      title: 'sh $_seq',
      terminal: terminal,
    );

    final updated = [...state.tabs, session];
    state = state.copyWith(tabs: updated, activeTabId: id);
    try {
      ref.read(pcModeControllerProvider.notifier).bus.emit(
        channel: MirrorChannels.terminal(id),
        type: 'created',
        payload: {
          'sessionId': id,
          'sessions': [
            for (final t in updated) {'id': t.id, 'title': t.title},
          ],
        },
      );
    } catch (_) {}

    String? resolvedCwd = cwd;
    if (resolvedCwd == null || resolvedCwd.isEmpty) {
      final proj = ref
          .read(projectsControllerProvider)
          .valueOrNull
          ?.activeProject;
      final base = ref.read(storageControllerProvider).valueOrNull?.fastModeRootPath;
      if (proj != null && proj.path.isNotEmpty) {
        resolvedCwd = proj.path.startsWith('/')
            ? proj.path
            : (base != null && base.isNotEmpty ? '$base/${proj.path}' : null);
      }
    }
    final spawned = await pty.createSession(id: id, cwd: resolvedCwd);
    if (!spawned) {
      terminal.write(
        'DoDroide PTY ready (connect Android device for live POSIX shell).\r\n',
      );
    }
  }

  void selectTab(String id) {
    state = state.copyWith(activeTabId: id);
  }

  Future<void> closeTab(String id) async {
    await ref.read(ptyChannelProvider).killSession(id);
    final updated = state.tabs.where((t) => t.id != id).toList();
    state = state.copyWith(
      tabs: updated,
      activeTabId: updated.isNotEmpty ? updated.last.id : null,
    );
  }

  void setFontSize(double size) {
    state = state.copyWith(fontSize: size.clamp(11.0, 18.0));
  }

  void toggleSplitView() {
    state = state.copyWith(splitView: !state.splitView);
  }

  void sendExtraKey(String seq) {
    final tab = state.activeTab;
    if (tab == null) return;
    ref.read(ptyChannelProvider).writeInput(tab.id, seq);
  }
}

final terminalControllerProvider =
    NotifierProvider<TerminalController, TerminalState>(TerminalController.new);
