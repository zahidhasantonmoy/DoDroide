import 'package:flutter/foundation.dart';
import '../../engine/agent_loop.dart';

enum ChatMessageRole { user, assistant, tool, system }

@immutable
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.timestamp,
    this.toolName,
    this.isDenied = false,
    this.actionUrl,
  });

  final String id;
  final ChatMessageRole role;
  final String text;
  final DateTime timestamp;
  final String? toolName;
  final bool isDenied;
  final String? actionUrl;

  Map<String, dynamic> toLlmJson() => {
    'role': role == ChatMessageRole.user ? 'user' : 'assistant',
    'content': text,
  };
}

@immutable
class ChatApprovalRequest {
  const ChatApprovalRequest({
    required this.id,
    required this.toolName,
    required this.summary,
  });

  final String id;
  final String toolName;
  final String summary;
}

@immutable
class ChatState {
  const ChatState({
    this.sessionId = 'default',
    this.mode = AgentMode.fast,
    this.messages = const [],
    this.isRunning = false,
    this.tokenUsagePct = 0,
    this.pendingApproval,
    this.rateLimitCooldownSec = 0,
    this.undoCount = 0,
    this.activeProviderLabel,
    this.switchingStatus,
    this.waitingCooldownText,
  });

  final String sessionId;
  final AgentMode mode;
  final List<ChatMessage> messages;
  final bool isRunning;
  final int tokenUsagePct;
  final ChatApprovalRequest? pendingApproval;
  final int rateLimitCooldownSec;
  final int undoCount;
  final String? activeProviderLabel;
  final String? switchingStatus;
  final String? waitingCooldownText;

  ChatState copyWith({
    String? sessionId,
    AgentMode? mode,
    List<ChatMessage>? messages,
    bool? isRunning,
    int? tokenUsagePct,
    ChatApprovalRequest? pendingApproval,
    bool clearApproval = false,
    int? rateLimitCooldownSec,
    int? undoCount,
    String? activeProviderLabel,
    String? switchingStatus,
    bool clearSwitching = false,
    String? waitingCooldownText,
    bool clearWaiting = false,
  }) {
    return ChatState(
      sessionId: sessionId ?? this.sessionId,
      mode: mode ?? this.mode,
      messages: messages ?? this.messages,
      isRunning: isRunning ?? this.isRunning,
      tokenUsagePct: tokenUsagePct ?? this.tokenUsagePct,
      pendingApproval: clearApproval
          ? null
          : (pendingApproval ?? this.pendingApproval),
      rateLimitCooldownSec: rateLimitCooldownSec ?? this.rateLimitCooldownSec,
      undoCount: undoCount ?? this.undoCount,
      activeProviderLabel: activeProviderLabel ?? this.activeProviderLabel,
      switchingStatus: clearSwitching
          ? null
          : (switchingStatus ?? this.switchingStatus),
      waitingCooldownText: clearWaiting
          ? null
          : (waitingCooldownText ?? this.waitingCooldownText),
    );
  }
}
