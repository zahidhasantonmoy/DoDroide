import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

@immutable
class LlmToolCall {
  const LlmToolCall({
    required this.id,
    required this.name,
    required this.argumentsJson,
  });

  final String id;
  final String name;
  final String argumentsJson;

  Map<String, dynamic> get parsedArguments {
    try {
      final decoded = jsonDecode(argumentsJson);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return const {};
    }
  }
}

@immutable
class LlmResponse {
  const LlmResponse({
    required this.providerName,
    required this.model,
    required this.content,
    this.toolCalls = const [],
    this.promptTokens = 0,
    this.completionTokens = 0,
  });

  final String providerName;
  final String model;
  final String content;
  final List<LlmToolCall> toolCalls;
  final int promptTokens;
  final int completionTokens;
}

class RateLimitExhaustedException implements Exception {
  const RateLimitExhaustedException(this.retryAfterSeconds);

  final int retryAfterSeconds;

  @override
  String toString() =>
      'All providers are rate-limited. Retry in ${retryAfterSeconds}s.';
}

@immutable
class ProviderEndpoint {
  const ProviderEndpoint({
    required this.name,
    required this.baseUrl,
    required this.model,
    this.apiKey,
  });

  final String name;
  final String baseUrl;
  final String model;
  final String? apiKey;
}

/// Multi-provider OpenAI-compatible router with fallback chain, retry backoff, and 429 cooldown.
class LlmRouter {
  LlmRouter({
    http.Client? client,
    this.cooldownOnRateLimitSec = 60,
    this.maxRetries = 2,
    this.retryBackoffSec = const [1, 2, 5],
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final int cooldownOnRateLimitSec;
  final int maxRetries;
  final List<int> retryBackoffSec;

  final Map<String, DateTime> _cooldownUntil = {};

  bool isInCooldown(String providerName, [DateTime? now]) {
    final until = _cooldownUntil[providerName];
    if (until == null) return false;
    return until.isAfter(now ?? DateTime.now());
  }

  int remainingCooldownSec(String providerName, [DateTime? now]) {
    final until = _cooldownUntil[providerName];
    if (until == null) return 0;
    final diff = until.difference(now ?? DateTime.now()).inSeconds;
    return diff > 0 ? diff : 0;
  }

  Future<LlmResponse> chatCompletion({
    required List<ProviderEndpoint> providers,
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>> tools = const [],
    void Function(String deltaText)? onDelta,
    void Function(String providerName, int cooldownSec)? onRateLimit,
  }) async {
    if (providers.isEmpty) {
      throw StateError('No LLM providers configured in app/router.json.');
    }

    Object? lastError;
    var allRateLimited = true;
    var minRemainingSec = cooldownOnRateLimitSec;

    for (final provider in providers) {
      if (isInCooldown(provider.name)) {
        final rem = remainingCooldownSec(provider.name);
        if (rem < minRemainingSec) minRemainingSec = rem;
        continue;
      }
      allRateLimited = false;

      for (var attempt = 0; attempt <= maxRetries; attempt++) {
        try {
          final resp = await _callSingle(
            provider: provider,
            messages: messages,
            tools: tools,
            onDelta: onDelta,
          );
          return resp;
        } on _RateLimitSignal catch (rl) {
          final cd = rl.retryAfterSec ?? cooldownOnRateLimitSec;
          _cooldownUntil[provider.name] = DateTime.now().add(
            Duration(seconds: cd),
          );
          if (cd < minRemainingSec) minRemainingSec = cd;
          onRateLimit?.call(provider.name, cd);
          lastError = RateLimitExhaustedException(cd);
          allRateLimited = true;
          break; // Immediately fail over to next provider
        } catch (e) {
          lastError = e;
          if (attempt < maxRetries) {
            final delaySec =
                retryBackoffSec[attempt.clamp(0, retryBackoffSec.length - 1)];
            await Future<void>.delayed(Duration(milliseconds: delaySec * 200));
          }
        }
      }
    }

    if (allRateLimited) {
      throw RateLimitExhaustedException(minRemainingSec);
    }
    throw lastError ?? StateError('All LLM providers failed.');
  }

  Future<LlmResponse> _callSingle({
    required ProviderEndpoint provider,
    required List<Map<String, dynamic>> messages,
    required List<Map<String, dynamic>> tools,
    void Function(String deltaText)? onDelta,
  }) async {
    final normalizedBase = provider.baseUrl.endsWith('/')
        ? provider.baseUrl.substring(0, provider.baseUrl.length - 1)
        : provider.baseUrl;
    final uri = Uri.parse('$normalizedBase/chat/completions');

    final body = <String, dynamic>{
      'model': provider.model,
      'messages': messages,
      'stream': false,
      if (tools.isNotEmpty) 'tools': tools,
    };

    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (provider.apiKey != null && provider.apiKey!.isNotEmpty)
        'Authorization': 'Bearer ${provider.apiKey}',
    };

    final response = await _client
        .post(uri, headers: headers, body: jsonEncode(body))
        .timeout(const Duration(seconds: 45));

    if (response.statusCode == 429) {
      final retryHeader = int.tryParse(response.headers['retry-after'] ?? '');
      throw _RateLimitSignal(retryHeader);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpExceptionLike(response.statusCode, response.body);
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = (decoded['choices'] as List<dynamic>?) ?? const [];
    final firstChoice = choices.isNotEmpty
        ? choices.first as Map<String, dynamic>
        : const <String, dynamic>{};
    final message =
        (firstChoice['message'] as Map<String, dynamic>?) ??
        const <String, dynamic>{};
    final content = (message['content'] as String?) ?? '';
    if (content.isNotEmpty) {
      onDelta?.call(content);
    }

    final rawToolCalls = (message['tool_calls'] as List<dynamic>?) ?? const [];
    final toolCalls = <LlmToolCall>[];
    for (final tc in rawToolCalls) {
      final map = tc as Map<String, dynamic>;
      final fn =
          (map['function'] as Map<String, dynamic>?) ??
          const <String, dynamic>{};
      toolCalls.add(
        LlmToolCall(
          id: (map['id'] as String?) ?? 'call_${toolCalls.length}',
          name: (fn['name'] as String?) ?? '',
          argumentsJson: (fn['arguments'] as String?) ?? '{}',
        ),
      );
    }

    final usage =
        (decoded['usage'] as Map<String, dynamic>?) ??
        const <String, dynamic>{};
    return LlmResponse(
      providerName: provider.name,
      model: provider.model,
      content: content,
      toolCalls: toolCalls,
      promptTokens: (usage['prompt_tokens'] as int?) ?? 0,
      completionTokens: (usage['completion_tokens'] as int?) ?? 0,
    );
  }

  void dispose() => _client.close();
}

class _RateLimitSignal implements Exception {
  const _RateLimitSignal(this.retryAfterSec);
  final int? retryAfterSec;
}

class HttpExceptionLike implements Exception {
  const HttpExceptionLike(this.statusCode, this.body);
  final int statusCode;
  final String body;

  @override
  String toString() =>
      'HTTP $statusCode: ${body.length > 200 ? body.substring(0, 200) : body}';
}
