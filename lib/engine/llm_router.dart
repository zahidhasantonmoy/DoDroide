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
    this.keyAlias,
    this.contextLimit,
    this.tier = 2,
    this.fallbackModels = const [],
    this.supportsTools = true,
    this.supportsVision = false,
  });

  final String name;
  final String baseUrl;
  final String model;
  final String? apiKey;
  final String? keyAlias;
  final int? contextLimit;
  final int tier;
  final List<String> fallbackModels;
  final bool supportsTools;
  final bool supportsVision;
}

/// Never-stop multi-provider OpenAI-compatible router with SSE streaming,
/// instant mid-turn failover (429/402/401/403/5xx/timeout), per-key cooldowns,
/// fallback model lists, and cancellable auto-wait countdown (up to 60s).
class LlmRouter {
  LlmRouter({
    http.Client? client,
    this.cooldownOnRateLimitSec = 60,
    this.maxRetries = 1,
    this.retryBackoffSec = const [1, 2],
    this.autoWaitMaxSec = 60,
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final int cooldownOnRateLimitSec;
  final int maxRetries;
  final List<int> retryBackoffSec;
  final int autoWaitMaxSec;

  final Map<String, DateTime> _cooldownUntil = {};
  final Map<String, String> _lastErrorByProvider = {};
  String? lastHealthyProvider;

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

  String? lastErrorOf(String providerName) =>
      _lastErrorByProvider[providerName];

  void _setCooldown(String providerName, int seconds, String reason) {
    _cooldownUntil[providerName] = DateTime.now().add(
      Duration(seconds: seconds),
    );
    _lastErrorByProvider[providerName] = reason;
  }

  Future<LlmResponse> chatCompletion({
    required List<ProviderEndpoint> providers,
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>> tools = const [],
    void Function(String deltaText)? onDelta,
    void Function(String providerName, String model)? onProviderActive,
    void Function(String providerName, int cooldownSec)? onRateLimit,
    void Function(String providerName, int statusCode, String reason)?
    onFailover,
    void Function(int secondsRemaining)? onWaitingCooldown,
    bool Function()? isCancelled,
    bool enableStreaming = true,
    double? temperature,
  }) async {
    if (providers.isEmpty) {
      throw StateError('No LLM providers configured.');
    }

    final hasImages = messages.any((m) {
      final c = m['content'];
      return c is List &&
          c.any((part) => part is Map && part['type'] == 'image_url');
    });

    // Sticky routing: try lastHealthyProvider first if still enabled & ready
    final ordered = List<ProviderEndpoint>.from(providers);
    if (hasImages) {
      ordered.sort((a, b) {
        if (a.supportsVision != b.supportsVision) {
          return a.supportsVision ? -1 : 1;
        }
        return a.tier.compareTo(b.tier);
      });
    } else if (lastHealthyProvider != null) {
      final stickyIdx = ordered.indexWhere(
        (p) => p.name == lastHealthyProvider && !isInCooldown(p.name),
      );
      if (stickyIdx > 0) {
        final sticky = ordered.removeAt(stickyIdx);
        ordered.insert(0, sticky);
      }
    }

    // Try up to 2 full passes (second pass runs after optional auto-wait).
    for (var pass = 0; pass < 2; pass++) {
      Object? lastError;
      var allRateLimited = true;
      var minRemainingSec = 1 << 30;

      for (final provider in ordered) {
        if (isCancelled?.call() == true) {
          throw StateError('Run cancelled by user.');
        }

        if (isInCooldown(provider.name)) {
          final rem = remainingCooldownSec(provider.name);
          if (rem < minRemainingSec) minRemainingSec = rem;
          continue;
        }
        allRateLimited = false;

        final modelsToTry = <String>[
          provider.model,
          ...provider.fallbackModels.where((m) => m != provider.model),
        ];

        var providerExhausted = false;
        for (final model in modelsToTry) {
          if (providerExhausted || isCancelled?.call() == true) break;

          onProviderActive?.call(provider.name, model);

          for (var attempt = 0; attempt <= maxRetries; attempt++) {
            try {
              final resp = await _callSingle(
                provider: provider,
                model: model,
                messages: messages,
                tools: provider.supportsTools ? tools : const [],
                onDelta: onDelta,
                enableStreaming: enableStreaming,
                isCancelled: isCancelled,
                temperature: temperature,
              );
              if (isCancelled?.call() == true) {
                throw StateError('Run cancelled by user.');
              }
              _lastErrorByProvider.remove(provider.name);
              lastHealthyProvider = provider.name;
              return resp;
            } on _RateLimitSignal catch (rl) {
              final cd = rl.retryAfterSec ?? cooldownOnRateLimitSec;
              _setCooldown(provider.name, cd, 'HTTP 429');
              if (cd < minRemainingSec) minRemainingSec = cd;
              onFailover?.call(provider.name, 429, '429 · cooldown ${cd}s');
              lastError = RateLimitExhaustedException(cd);
              allRateLimited = true;
              providerExhausted = true;
              break;
            } on _ProviderCooldownSignal catch (sig) {
              _setCooldown(provider.name, sig.cooldownSec, sig.reason);
              if (sig.cooldownSec < minRemainingSec) {
                minRemainingSec = sig.cooldownSec;
              }
              onFailover?.call(provider.name, sig.statusCode, sig.reason);
              lastError = HttpExceptionLike(sig.statusCode, sig.reason);
              providerExhausted = true;
              break;
            } on _TryNextModelSignal catch (e) {
              lastError = e;
              break; // Move to next fallback model for this provider
            } catch (e) {
              lastError = e;
              if (attempt < maxRetries) {
                final delaySec =
                    retryBackoffSec[attempt.clamp(
                      0,
                      retryBackoffSec.length - 1,
                    )];
                await Future<void>.delayed(
                  Duration(milliseconds: delaySec * 200),
                );
              } else {
                _setCooldown(provider.name, 30, e.toString());
                onFailover?.call(
                  provider.name,
                  0,
                  'Transient error — switching',
                );
              }
            }
          }
        }
      }

      if (minRemainingSec == (1 << 30)) {
        minRemainingSec = cooldownOnRateLimitSec;
      }

      if (allRateLimited &&
          pass == 0 &&
          minRemainingSec > 0 &&
          minRemainingSec <= autoWaitMaxSec &&
          onWaitingCooldown != null) {
        for (var sec = minRemainingSec; sec > 0; sec--) {
          if (isCancelled?.call() == true) {
            throw StateError('Run cancelled by user.');
          }
          onWaitingCooldown(sec);
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        continue; // Retry all providers cleanly!
      }

      if (allRateLimited) {
        throw RateLimitExhaustedException(minRemainingSec);
      }
      throw lastError ?? StateError('All LLM providers failed.');
    }

    throw RateLimitExhaustedException(cooldownOnRateLimitSec);
  }

  Future<LlmResponse> _callSingle({
    required ProviderEndpoint provider,
    required String model,
    required List<Map<String, dynamic>> messages,
    required List<Map<String, dynamic>> tools,
    void Function(String deltaText)? onDelta,
    required bool enableStreaming,
    bool Function()? isCancelled,
    double? temperature,
  }) async {
    final normalizedBase = provider.baseUrl.endsWith('/')
        ? provider.baseUrl.substring(0, provider.baseUrl.length - 1)
        : provider.baseUrl;
    final uri = Uri.parse('$normalizedBase/chat/completions');

    final body = <String, dynamic>{
      'model': model,
      'messages': messages,
      'stream': enableStreaming && onDelta != null,
      if (temperature != null) 'temperature': temperature,
      if (tools.isNotEmpty) 'tools': tools,
    };

    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (provider.apiKey != null && provider.apiKey!.isNotEmpty)
        'Authorization': 'Bearer ${provider.apiKey}',
    };

    if (enableStreaming && onDelta != null) {
      try {
        final request = http.Request('POST', uri)
          ..headers.addAll(headers)
          ..body = jsonEncode(body);
        final streamed = await _client
            .send(request)
            .timeout(const Duration(seconds: 45));

        _checkStatusCode(
          streamed.statusCode,
          streamed.headers,
          streamed.statusCode >= 200 && streamed.statusCode < 300
              ? ''
              : await streamed.stream.bytesToString(),
        );

        final contentType = streamed.headers['content-type'] ?? '';
        if (contentType.contains('text/event-stream')) {
          return await _parseSseStream(
            stream: streamed.stream,
            providerName: provider.name,
            model: model,
            onDelta: onDelta,
            isCancelled: isCancelled,
          );
        }
        final rawBody = await streamed.stream.bytesToString();
        return _parseJsonResponse(
          rawBody: rawBody,
          providerName: provider.name,
          model: model,
          onDelta: onDelta,
        );
      } on _RateLimitSignal {
        rethrow;
      } on _ProviderCooldownSignal {
        rethrow;
      } on _TryNextModelSignal {
        rethrow;
      } catch (_) {
        // Fallback cleanly to stream: false when free gateways reject SSE+tools
      }
    }

    final fallbackBody = Map<String, dynamic>.from(body)..['stream'] = false;
    final response = await _client
        .post(uri, headers: headers, body: jsonEncode(fallbackBody))
        .timeout(const Duration(seconds: 45));
    _checkStatusCode(response.statusCode, response.headers, response.body);

    return _parseJsonResponse(
      rawBody: response.body,
      providerName: provider.name,
      model: model,
      onDelta: onDelta,
    );
  }

  void _checkStatusCode(
    int statusCode,
    Map<String, String> headers,
    String body,
  ) {
    if (statusCode == 429) {
      final retryHeader = int.tryParse(headers['retry-after'] ?? '');
      throw _RateLimitSignal(retryHeader);
    }
    if (statusCode == 402) {
      throw const _ProviderCooldownSignal(402, 1800, 'Quota exhausted (402)');
    }
    if (statusCode == 401 || statusCode == 403) {
      throw _ProviderCooldownSignal(
        statusCode,
        3600,
        'Auth error ($statusCode)',
      );
    }
    if (statusCode == 404 ||
        (statusCode == 400 &&
            body.toLowerCase().contains('model') &&
            (body.toLowerCase().contains('not found') ||
                body.toLowerCase().contains('does not exist')))) {
      throw _TryNextModelSignal('Model unavailable ($statusCode)');
    }
    if (statusCode >= 500) {
      throw _ProviderCooldownSignal(
        statusCode,
        30,
        'Server error ($statusCode)',
      );
    }
    if (statusCode < 200 || statusCode >= 300) {
      throw HttpExceptionLike(statusCode, body);
    }
  }

  Future<LlmResponse> _parseSseStream({
    required http.ByteStream stream,
    required String providerName,
    required String model,
    required void Function(String deltaText) onDelta,
    bool Function()? isCancelled,
  }) async {
    final contentBuf = StringBuffer();
    final toolBuilders = <int, _ToolCallAccumulator>{};
    var promptTokens = 0;
    var completionTokens = 0;

    final lines = stream
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      // Stop must actually stop. Without this check the stream ran to
      // completion after the user cancelled: tokens kept arriving, kept being
      // billed, and kept appending to the message.
      if (isCancelled?.call() == true) break;
      final trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final data = trimmed.substring(5).trim();
      if (data == '[DONE]' || data.isEmpty) continue;
      try {
        final decoded = jsonDecode(data) as Map<String, dynamic>;
        final usage = decoded['usage'] as Map<String, dynamic>?;
        if (usage != null) {
          promptTokens = (usage['prompt_tokens'] as int?) ?? promptTokens;
          completionTokens =
              (usage['completion_tokens'] as int?) ?? completionTokens;
        }
        final choices = (decoded['choices'] as List<dynamic>?) ?? const [];
        if (choices.isEmpty) continue;
        final delta =
            ((choices.first as Map<String, dynamic>)['delta']
                as Map<String, dynamic>?) ??
            const {};
        final text = delta['content'] as String?;
        if (text != null && text.isNotEmpty) {
          contentBuf.write(text);
          onDelta(text);
        }
        final rawTcs = delta['tool_calls'] as List<dynamic>?;
        if (rawTcs != null) {
          for (final tc in rawTcs) {
            final map = tc as Map<String, dynamic>;
            final idx = (map['index'] as int?) ?? 0;
            final acc = toolBuilders.putIfAbsent(idx, _ToolCallAccumulator.new);
            if (map['id'] is String) acc.id = map['id'] as String;
            final fn = map['function'] as Map<String, dynamic>?;
            if (fn != null) {
              if (fn['name'] is String) acc.name += fn['name'] as String;
              if (fn['arguments'] is String) {
                acc.arguments += fn['arguments'] as String;
              }
            }
          }
        }
      } catch (_) {}
    }

    final sortedKeys = toolBuilders.keys.toList()..sort();
    final toolCalls = [
      for (final k in sortedKeys)
        LlmToolCall(
          id: toolBuilders[k]!.id.isEmpty ? 'call_$k' : toolBuilders[k]!.id,
          name: toolBuilders[k]!.name,
          argumentsJson: toolBuilders[k]!.arguments.isEmpty
              ? '{}'
              : toolBuilders[k]!.arguments,
        ),
    ];

    return LlmResponse(
      providerName: providerName,
      model: model,
      content: contentBuf.toString(),
      toolCalls: toolCalls,
      promptTokens: promptTokens,
      completionTokens: completionTokens,
    );
  }

  LlmResponse _parseJsonResponse({
    required String rawBody,
    required String providerName,
    required String model,
    void Function(String deltaText)? onDelta,
  }) {
    final decoded = jsonDecode(rawBody) as Map<String, dynamic>;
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
      providerName: providerName,
      model: model,
      content: content,
      toolCalls: toolCalls,
      promptTokens: (usage['prompt_tokens'] as int?) ?? 0,
      completionTokens: (usage['completion_tokens'] as int?) ?? 0,
    );
  }

  void dispose() => _client.close();
}

class _ToolCallAccumulator {
  String id = '';
  String name = '';
  String arguments = '';
}

class _RateLimitSignal implements Exception {
  const _RateLimitSignal(this.retryAfterSec);
  final int? retryAfterSec;
}

class _ProviderCooldownSignal implements Exception {
  const _ProviderCooldownSignal(this.statusCode, this.cooldownSec, this.reason);
  final int statusCode;
  final int cooldownSec;
  final String reason;
}

class _TryNextModelSignal implements Exception {
  const _TryNextModelSignal(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

class HttpExceptionLike implements Exception {
  const HttpExceptionLike(this.statusCode, this.body);
  final int statusCode;
  final String body;

  @override
  String toString() =>
      'HTTP $statusCode: ${body.length > 200 ? body.substring(0, 200) : body}';
}
