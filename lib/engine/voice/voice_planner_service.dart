import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

enum VoiceMode { planner, dictation }

@immutable
class VoiceTurn {
  const VoiceTurn({
    required this.isUser,
    required this.text,
    required this.ts,
  });

  final bool isUser;
  final String text;
  final DateTime ts;
}

@immutable
class DraftGoalState {
  const DraftGoalState({
    this.goalText = '',
    this.constraints = const [],
    this.pagesOrFiles = const [],
    this.definitionOfDone = '',
    this.isPlanReady = false,
  });

  final String goalText;
  final List<String> constraints;
  final List<String> pagesOrFiles;
  final String definitionOfDone;
  final bool isPlanReady;

  /// Formats the enriched goal string handed to the Goal Mode Planner.
  String buildEnrichedGoalPrompt() {
    final buf = StringBuffer(goalText.trim());
    if (constraints.isNotEmpty) {
      buf.write('\nConstraints: ${constraints.join('; ')}');
    }
    if (pagesOrFiles.isNotEmpty) {
      buf.write('\nPages/Files: ${pagesOrFiles.join(', ')}');
    }
    if (definitionOfDone.trim().isNotEmpty) {
      buf.write('\nDefinition of done: ${definitionOfDone.trim()}');
    }
    return buf.toString().trim();
  }

  DraftGoalState copyWith({
    String? goalText,
    List<String>? constraints,
    List<String>? pagesOrFiles,
    String? definitionOfDone,
    bool? isPlanReady,
  }) => DraftGoalState(
    goalText: goalText ?? this.goalText,
    constraints: constraints ?? this.constraints,
    pagesOrFiles: pagesOrFiles ?? this.pagesOrFiles,
    definitionOfDone: definitionOfDone ?? this.definitionOfDone,
    isPlanReady: isPlanReady ?? this.isPlanReady,
  );
}

@immutable
class VoicePlannerReply {
  const VoicePlannerReply({
    required this.ok,
    required this.replyText,
    this.transcript,
    this.isPlanReady = false,
    this.quotaExhausted = false,
    this.offline = false,
    this.missingKey = false,
    this.error,
  });

  final bool ok;
  final String replyText;
  final String? transcript;
  final bool isPlanReady;
  final bool quotaExhausted;
  final bool offline;
  final bool missingKey;
  final String? error;

  bool get shouldOfferOfflineFallback => quotaExhausted || offline;
}

/// Conversational **Voice Planner** & **dictation** client backed by Gemini's
/// free-tier multimodal endpoint (§C).
///
/// Audio is sent **only** to the configured Gemini endpoint; turns stay in the
/// local session and are never written to the goal journal until the user
/// clicks `"Start goal with this plan"`.
class VoicePlannerService {
  VoicePlannerService({
    http.Client? client,
    this.model = 'gemini-2.5-flash',
    this.languagePreference = 'BN + EN',
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final String model;
  final String languagePreference;

  /// Verbatim system prompt (§C).
  static const String systemPrompt =
      'You are the Voice Planner for DoDroide. Transcribe and reply in the '
      "user's language (Banglish ok). Ask short clarifying questions. Track "
      'goal text, constraints, pages/files, and definition of done. When the '
      'goal is clear, end your reply with the marker PLAN_READY.';

  static const String planReadyMarker = 'PLAN_READY';

  /// Sends one audio turn (base64 WAV/AAC) to Gemini for STT + conversational reply.
  Future<VoicePlannerReply> sendAudioTurn({
    required String? apiKey,
    required String audioBase64,
    String mimeType = 'audio/wav',
    VoiceMode mode = VoiceMode.planner,
    List<VoiceTurn> history = const [],
  }) async {
    if (apiKey == null || apiKey.trim().isEmpty) {
      return const VoicePlannerReply(
        ok: false,
        replyText: '',
        missingKey: true,
        error: 'Add a free Gemini API key in Settings → Voice.',
      );
    }

    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=${Uri.encodeQueryComponent(apiKey.trim())}',
    );

    final promptText = mode == VoiceMode.dictation
        ? 'Transcribe this audio verbatim in the speaker language ($languagePreference). Return only the transcript.'
        : systemPrompt;

    final contents = <Map<String, dynamic>>[
      if (mode == VoiceMode.planner)
        for (final turn in history)
          {
            'role': turn.isUser ? 'user' : 'model',
            'parts': [
              {'text': turn.text},
            ],
          },
      {
        'role': 'user',
        'parts': [
          {'text': promptText},
          {
            'inlineData': {
              'mimeType': mimeType,
              'data': audioBase64,
            },
          },
        ],
      },
    ];

    try {
      final resp = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'contents': contents}),
          )
          .timeout(const Duration(seconds: 30));

      if (resp.statusCode == 429) {
        return const VoicePlannerReply(
          ok: false,
          replyText: '',
          quotaExhausted: true,
          error: 'Free quota reached — try again later or use offline recognizer',
        );
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return VoicePlannerReply(
          ok: false,
          replyText: '',
          error: 'Gemini error (${resp.statusCode})',
        );
      }

      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final candidates = (decoded['candidates'] as List?) ?? const [];
      if (candidates.isEmpty) {
        return const VoicePlannerReply(
          ok: false,
          replyText: '',
          error: 'Empty response from Gemini.',
        );
      }
      final parts =
          (((candidates.first as Map)['content'] as Map?)?['parts'] as List?) ??
          const [];
      final rawText = parts
          .whereType<Map>()
          .map((p) => (p['text'] as String?) ?? '')
          .join('\n')
          .trim();

      final ready =
          mode == VoiceMode.planner && rawText.contains(planReadyMarker);
      final cleaned = rawText.replaceAll(planReadyMarker, '').trim();

      return VoicePlannerReply(
        ok: true,
        replyText: cleaned,
        transcript: mode == VoiceMode.dictation ? cleaned : null,
        isPlanReady: ready,
      );
    } catch (e) {
      return const VoicePlannerReply(
        ok: false,
        replyText: '',
        offline: true,
        error: 'Free quota reached — try again later or use offline recognizer',
      );
    }
  }

  void dispose() => _client.close();
}
