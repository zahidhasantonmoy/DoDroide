import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

enum PlatformRole { llm, search, utility }

@immutable
class PlatformSpec {
  const PlatformSpec({
    required this.platform,
    required this.displayName,
    required this.role,
    required this.baseUrl,
    required this.defaultModel,
    this.fallbackModels = const [],
    this.tier = 2,
    this.supportsTools = true,
    this.supportsVision = false,
  });

  final String platform;
  final String displayName;
  final PlatformRole role;
  final String baseUrl;
  final String defaultModel;
  final List<String> fallbackModels;

  /// 1 = top coding/tool-calling models, 2 = secondary/gateway, 3 = experimental
  final int tier;
  final bool supportsTools;
  final bool supportsVision;
}

/// Built-in FreeLLMAPI platform registry covering LLM gateways, search tools,
/// and utility APIs (with live `/v1/models` discovery and user overrides).
class FreeLlmApiRegistry {
  const FreeLlmApiRegistry._();

  static const List<PlatformSpec> allSpecs = [
    // Tier 1 — Strong coding & tool-calling free-tier endpoints
    PlatformSpec(
      platform: 'google',
      displayName: 'Google Gemini',
      role: PlatformRole.llm,
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
      defaultModel: 'gemini-2.5-flash',
      fallbackModels: ['gemini-2.5-pro', 'gemini-2.0-flash'],
      tier: 1,
      supportsVision: true,
    ),
    PlatformSpec(
      platform: 'openrouter',
      displayName: 'OpenRouter',
      role: PlatformRole.llm,
      baseUrl: 'https://openrouter.ai/api/v1',
      defaultModel: 'qwen/qwen3-coder:free',
      fallbackModels: [
        'deepseek/deepseek-r1:free',
        'meta-llama/llama-3.3-70b-instruct:free',
      ],
      tier: 1,
      supportsVision: true,
    ),
    PlatformSpec(
      platform: 'groq',
      displayName: 'Groq',
      role: PlatformRole.llm,
      baseUrl: 'https://api.groq.com/openai/v1',
      defaultModel: 'llama-3.3-70b-versatile',
      fallbackModels: ['qwen-qwq-32b', 'llama-3.1-8b-instant'],
      tier: 1,
    ),
    PlatformSpec(
      platform: 'zhipu',
      displayName: 'Zhipu AI (GLM)',
      role: PlatformRole.llm,
      baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      defaultModel: 'glm-4-flash',
      fallbackModels: ['glm-4-plus'],
      tier: 1,
    ),
    PlatformSpec(
      platform: 'cerebras',
      displayName: 'Cerebras',
      role: PlatformRole.llm,
      baseUrl: 'https://api.cerebras.ai/v1',
      defaultModel: 'llama-3.3-70b',
      tier: 1,
    ),

    // Tier 2 — OpenAI-compatible FreeLLMAPI gateways & providers
    PlatformSpec(
      platform: 'huggingface',
      displayName: 'HuggingFace Router',
      role: PlatformRole.llm,
      baseUrl: 'https://router.huggingface.co/v1',
      defaultModel: 'Qwen/Qwen2.5-Coder-32B-Instruct',
      fallbackModels: ['meta-llama/Llama-3.3-70B-Instruct'],
      tier: 2,
    ),
    PlatformSpec(
      platform: 'typhoon',
      displayName: 'Typhoon',
      role: PlatformRole.llm,
      baseUrl: 'https://api.opentyphoon.ai/v1',
      defaultModel: 'typhoon-v2.1-12b-instruct',
      tier: 2,
    ),
    PlatformSpec(
      platform: 'unorouter',
      displayName: 'UnoRouter',
      role: PlatformRole.llm,
      baseUrl: 'https://api.unorouter.ai/v1',
      defaultModel: 'auto:free',
      tier: 2,
    ),
    PlatformSpec(
      platform: 'agnes',
      displayName: 'Agnes AI',
      role: PlatformRole.llm,
      baseUrl: 'https://api.agnes.ai/v1',
      defaultModel: 'agnes-2.5-flash',
      tier: 2,
    ),
    PlatformSpec(
      platform: 'anyapi',
      displayName: 'AnyAPI',
      role: PlatformRole.llm,
      baseUrl: 'https://api.anyapi.ai/v1',
      defaultModel: 'auto',
      tier: 2,
    ),
    PlatformSpec(
      platform: 'apinex',
      displayName: 'APINex',
      role: PlatformRole.llm,
      baseUrl: 'https://api.apinex.io/v1',
      defaultModel: 'auto',
      tier: 2,
    ),
    PlatformSpec(
      platform: 'cheapllm',
      displayName: 'CheapLLM',
      role: PlatformRole.llm,
      baseUrl: 'https://api.cheapllm.shop/v1',
      defaultModel: 'deepseek-chat',
      tier: 2,
    ),
    PlatformSpec(
      platform: 'dreamprompting',
      displayName: 'DreamPrompting',
      role: PlatformRole.llm,
      baseUrl: 'https://api.dreamprompting.com/v1',
      defaultModel: 'auto',
      tier: 3,
    ),
    PlatformSpec(
      platform: 'freemodel',
      displayName: 'FreeModel',
      role: PlatformRole.llm,
      baseUrl: 'https://api.freemodel.dev/v1',
      defaultModel: 'auto',
      tier: 2,
    ),
    PlatformSpec(
      platform: 'inferbase',
      displayName: 'InferBase',
      role: PlatformRole.llm,
      baseUrl: 'https://api.inferbase.ai/v1',
      defaultModel: 'auto',
      tier: 2,
    ),
    PlatformSpec(
      platform: 'kenari',
      displayName: 'Kenari',
      role: PlatformRole.llm,
      baseUrl: 'https://api.kenari.ai/v1',
      defaultModel: 'auto',
      tier: 3,
    ),
    PlatformSpec(
      platform: 'llmtr',
      displayName: 'LLMTR',
      role: PlatformRole.llm,
      baseUrl: 'https://api.llmtr.com/v1',
      defaultModel: 'auto',
      tier: 3,
    ),
    PlatformSpec(
      platform: 'meldport',
      displayName: 'MeldPort',
      role: PlatformRole.llm,
      baseUrl: 'https://api.meldport.ai/v1',
      defaultModel: 'auto',
      tier: 3,
    ),
    PlatformSpec(
      platform: 'ollama',
      displayName: 'Ollama Cloud / Local',
      role: PlatformRole.llm,
      baseUrl: 'https://ollama.com/v1',
      defaultModel: 'qwen2.5-coder:7b',
      tier: 2,
    ),
    PlatformSpec(
      platform: 'powertokens',
      displayName: 'PowerTokens',
      role: PlatformRole.llm,
      baseUrl: 'https://api.powertokens.ai/v1',
      defaultModel: 'auto',
      tier: 2,
    ),
    PlatformSpec(
      platform: 'simplellm',
      displayName: 'SimpleLLM',
      role: PlatformRole.llm,
      baseUrl: 'https://api.simplellm.ai/v1',
      defaultModel: 'auto',
      tier: 3,
    ),
    PlatformSpec(
      platform: 'tokenreply',
      displayName: 'TokenReply',
      role: PlatformRole.llm,
      baseUrl: 'https://api.tokenreply.ai/v1',
      defaultModel: 'auto',
      tier: 3,
    ),
    PlatformSpec(
      platform: 'xkiro',
      displayName: 'xKiro',
      role: PlatformRole.llm,
      baseUrl: 'https://api.xkiro.ai/v1',
      defaultModel: 'auto',
      tier: 2,
    ),

    // Search providers (auto-wired into AgentTools.web_search)
    PlatformSpec(
      platform: 'tavily',
      displayName: 'Tavily Search',
      role: PlatformRole.search,
      baseUrl: 'https://api.tavily.com/search',
      defaultModel: 'search',
      tier: 1,
      supportsTools: false,
    ),
    PlatformSpec(
      platform: 'exa',
      displayName: 'Exa Search',
      role: PlatformRole.search,
      baseUrl: 'https://api.exa.ai/search',
      defaultModel: 'search',
      tier: 1,
      supportsTools: false,
    ),
    PlatformSpec(
      platform: 'firecrawl',
      displayName: 'Firecrawl Search',
      role: PlatformRole.search,
      baseUrl: 'https://api.firecrawl.dev/v1/search',
      defaultModel: 'search',
      tier: 2,
      supportsTools: false,
    ),
    PlatformSpec(
      platform: 'linkup',
      displayName: 'Linkup Search',
      role: PlatformRole.search,
      baseUrl: 'https://api.linkup.so/v1/search',
      defaultModel: 'search',
      tier: 2,
      supportsTools: false,
    ),

    // Utility / Vision / Document APIs
    PlatformSpec(
      platform: 'moondream',
      displayName: 'Moondream Vision',
      role: PlatformRole.utility,
      baseUrl: 'https://api.moondream.ai/v1',
      defaultModel: 'moondream-2',
      tier: 3,
      supportsTools: false,
    ),
    PlatformSpec(
      platform: 'nutrient',
      displayName: 'Nutrient Document',
      role: PlatformRole.utility,
      baseUrl: 'https://api.nutrient.io',
      defaultModel: 'doc',
      tier: 3,
      supportsTools: false,
    ),
  ];

  static final Map<String, PlatformSpec> _byId = {
    for (final s in allSpecs) s.platform.toLowerCase(): s,
  };

  static PlatformSpec lookup(String platform) {
    final key = platform.trim().toLowerCase();
    return _byId[key] ??
        PlatformSpec(
          platform: key,
          displayName: platform,
          role: PlatformRole.llm,
          baseUrl: 'https://api.$key.com/v1',
          defaultModel: 'auto',
          tier: 3,
        );
  }

  /// Discovers available models from an OpenAI-compatible `/models` endpoint.
  static Future<List<String>> discoverModels({
    required String baseUrl,
    required String apiKey,
    http.Client? client,
  }) async {
    final normalized = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final uri = Uri.parse('$normalized/models');
    final owned = client == null;
    final httpClient = client ?? http.Client();
    try {
      final resp = await httpClient
          .get(uri, headers: {'Authorization': 'Bearer $apiKey'})
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return const [];
      final decoded = jsonDecode(resp.body);
      final list = decoded is Map<String, dynamic>
          ? (decoded['data'] as List<dynamic>? ?? const [])
          : (decoded is List<dynamic> ? decoded : const []);
      final models = <String>[];
      for (final item in list) {
        if (item is Map && item['id'] is String) {
          models.add(item['id'] as String);
        }
      }
      return models;
    } catch (_) {
      return const [];
    } finally {
      if (owned) httpClient.close();
    }
  }
}
