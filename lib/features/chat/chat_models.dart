import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../engine/agent_loop.dart';

enum ChatMessageRole { user, assistant, tool, system }

@immutable
class ChatAttachment {
  const ChatAttachment({
    required this.id,
    required this.name,
    required this.mimeType,
    required this.isImage,
    required this.sizeBytes,
    this.storedRelativePath,
    this.bytes,
    this.extractedText,
    this.wasTruncated = false,
  });

  static const int maxInjectedTextBytes = 100 * 1024; // 100 KB cap

  final String id;
  final String name;
  final String mimeType;
  final bool isImage;
  final int sizeBytes;
  final String? storedRelativePath;
  final Uint8List? bytes;
  final String? extractedText;
  final bool wasTruncated;

  String get sizeLabel {
    if (sizeBytes < 1024) return '${sizeBytes}B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)}KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)}MB';
  }

  String? get base64DataUri {
    if (!isImage || bytes == null || bytes!.isEmpty) return null;
    final b64 = base64Encode(bytes!);
    return 'data:$mimeType;base64,$b64';
  }

  /// Summarizes oversized text files (>100 KB) with head + structural note + tail.
  static ({String text, bool truncated}) prepareTextContent(
    String fileName,
    Uint8List rawBytes,
  ) {
    final decoded = utf8.decode(rawBytes, allowMalformed: true);
    if (rawBytes.length <= maxInjectedTextBytes) {
      return (text: decoded, truncated: false);
    }
    final lines = decoded.split('\n');
    const headLen = 80 * 1024;
    const tailLen = 16 * 1024;
    final head = decoded.length > headLen
        ? decoded.substring(0, headLen)
        : decoded;
    final tail = decoded.length > headLen + tailLen
        ? decoded.substring(decoded.length - tailLen)
        : '';
    final summary =
        '[FILE TRUNCATED: $fileName is ${(rawBytes.length / 1024).toStringAsFixed(1)} KB '
        '(${lines.length} lines), exceeding the 100 KB context cap. '
        'Showing first 80 KB and last 16 KB below.]\n'
        '$head\n'
        '\n...[truncated ${((rawBytes.length - maxInjectedTextBytes) / 1024).toStringAsFixed(1)} KB]...\n\n'
        '$tail';
    return (text: summary, truncated: true);
  }
}

@immutable
class ChatToolStep {
  const ChatToolStep({
    required this.label,
    required this.toolName,
    this.isDone = false,
    this.isError = false,
  });

  final String label;
  final String toolName;
  final bool isDone;
  final bool isError;
}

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
    this.attachments = const [],
    this.toolSteps = const [],
    this.isInProgress = false,
  });

  final String id;
  final ChatMessageRole role;
  final String text;
  final DateTime timestamp;
  final String? toolName;
  final bool isDenied;
  final String? actionUrl;
  final List<ChatAttachment> attachments;
  final List<ChatToolStep> toolSteps;
  final bool isInProgress;

  Map<String, dynamic> toLlmJson() {
    final llmRole = role == ChatMessageRole.user ? 'user' : 'assistant';
    if (role != ChatMessageRole.user || attachments.isEmpty) {
      return {'role': llmRole, 'content': text};
    }

    final textBuf = StringBuffer(text);
    final imageParts = <Map<String, dynamic>>[];

    for (final att in attachments) {
      if (att.isImage) {
        final uri = att.base64DataUri;
        if (uri != null) {
          imageParts.add({
            'type': 'image_url',
            'image_url': {'url': uri},
          });
        }
      } else if (att.extractedText != null && att.extractedText!.isNotEmpty) {
        textBuf
          ..writeln()
          ..writeln(
            '--- Attached file: ${att.name} (${att.sizeLabel}'
            '${att.wasTruncated ? ', summarized' : ''}) ---',
          )
          ..writeln(att.extractedText);
      } else {
        textBuf
          ..writeln()
          ..writeln('--- Attached file: ${att.name} (${att.sizeLabel}) ---');
      }
    }

    if (imageParts.isEmpty) {
      return {'role': llmRole, 'content': textBuf.toString()};
    }

    return {
      'role': llmRole,
      'content': [
        {'type': 'text', 'text': textBuf.toString()},
        ...imageParts,
      ],
    };
  }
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
    this.autoApprove = false,
    this.messages = const [],
    this.isRunning = false,
    this.tokenUsagePct = 0,
    this.tokenUsed = 0,
    this.tokenBudget = 0,
    this.pendingApproval,
    this.rateLimitCooldownSec = 0,
    this.undoCount = 0,
    this.activeProviderLabel,
    this.switchingStatus,
    this.waitingCooldownText,
    this.pendingAttachments = const [],
    this.agentsMdNotice,
    this.queuedPrompts = const [],
  });

  final String sessionId;
  final AgentMode mode;
  /// When true, `ask`-tier tool calls auto-approve in Build mode.
  /// `deny` rules and `blockedCommands` in permissions.json remain enforced.
  final bool autoApprove;
  final List<ChatMessage> messages;
  final bool isRunning;
  final int tokenUsagePct;

  /// Estimated tokens currently in the context window.
  final int tokenUsed;

  /// The compactor's budget, so the chip can show used/total at a glance.
  final int tokenBudget;
  final ChatApprovalRequest? pendingApproval;
  final int rateLimitCooldownSec;
  final int undoCount;
  final String? activeProviderLabel;
  final String? switchingStatus;
  final String? waitingCooldownText;
  final List<ChatAttachment> pendingAttachments;

  /// Transient "AGENTS.md reloaded" notice shown after instruction files change.
  final String? agentsMdNotice;

  /// Prompts typed while a run was in flight, sent in order once it ends.
  final List<QueuedPrompt> queuedPrompts;

  ChatState copyWith({
    String? sessionId,
    AgentMode? mode,
    bool? autoApprove,
    List<ChatMessage>? messages,
    bool? isRunning,
    int? tokenUsagePct,
    int? tokenUsed,
    int? tokenBudget,
    ChatApprovalRequest? pendingApproval,
    bool clearApproval = false,
    int? rateLimitCooldownSec,
    int? undoCount,
    String? activeProviderLabel,
    String? switchingStatus,
    bool clearSwitching = false,
    String? waitingCooldownText,
    bool clearWaiting = false,
    List<ChatAttachment>? pendingAttachments,
    String? agentsMdNotice,
    bool clearAgentsMdNotice = false,
    List<QueuedPrompt>? queuedPrompts,
  }) {
    return ChatState(
      sessionId: sessionId ?? this.sessionId,
      mode: mode ?? this.mode,
      autoApprove: autoApprove ?? this.autoApprove,
      messages: messages ?? this.messages,
      isRunning: isRunning ?? this.isRunning,
      tokenUsagePct: tokenUsagePct ?? this.tokenUsagePct,
      tokenUsed: tokenUsed ?? this.tokenUsed,
      tokenBudget: tokenBudget ?? this.tokenBudget,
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
      pendingAttachments: pendingAttachments ?? this.pendingAttachments,
      agentsMdNotice: clearAgentsMdNotice
          ? null
          : (agentsMdNotice ?? this.agentsMdNotice),
      queuedPrompts: queuedPrompts ?? this.queuedPrompts,
    );
  }
}

/// A prompt typed while the agent was busy, waiting its turn.
///
/// Attachments are captured with the prompt so a queued message sends exactly
/// what was composed, not whatever happens to be attached when it runs.
@immutable
class QueuedPrompt {
  const QueuedPrompt({
    required this.id,
    required this.text,
    this.attachments = const [],
  });

  final String id;
  final String text;
  final List<ChatAttachment> attachments;

  String get preview {
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return flat.length <= 80 ? flat : '${flat.substring(0, 79)}…';
  }
}
