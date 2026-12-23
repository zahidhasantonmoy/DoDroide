import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/security/secure_key_store.dart';
import '../features/storage/storage_repository.dart';
import 'freellmapi_registry.dart';
import 'llm_router.dart';

enum KeyHealthStatus { ready, cooldown, authError, error, disabled }

@immutable
class SearchEndpoint {
  const SearchEndpoint({
    required this.platform,
    required this.baseUrl,
    required this.apiKey,
  });

  final String platform;
  final String baseUrl;
  final String apiKey;
}

@immutable
class KeyPoolEntry {
  const KeyPoolEntry({
    required this.id,
    required this.platform,
    required this.keyRef,
    required this.keyHash,
    required this.role,
    this.label = '',
    this.enabled = true,
    this.pinnedPriority = 0,
    this.baseUrlOverride,
    this.modelOverride,
    this.lastStatus = KeyHealthStatus.ready,
    this.cooldownUntil,
    this.failCount = 0,
    this.lastError,
    this.discoveredModels = const [],
  });

  final String id;
  final String platform;
  final String keyRef;
  final String keyHash;
  final PlatformRole role;
  final String label;
  final bool enabled;

  /// Higher number = tried earlier (0 = default registry tier sorting).
  final int pinnedPriority;
  final String? baseUrlOverride;
  final String? modelOverride;
  final KeyHealthStatus lastStatus;
  final DateTime? cooldownUntil;
  final int failCount;
  final String? lastError;
  final List<String> discoveredModels;

  PlatformSpec get spec => FreeLlmApiRegistry.lookup(platform);
  String get effectiveBaseUrl =>
      (baseUrlOverride != null && baseUrlOverride!.trim().isNotEmpty)
      ? baseUrlOverride!.trim()
      : spec.baseUrl;
  String get effectiveModel =>
      (modelOverride != null && modelOverride!.trim().isNotEmpty)
      ? modelOverride!.trim()
      : (discoveredModels.isNotEmpty
            ? discoveredModels.first
            : spec.defaultModel);

  KeyPoolEntry copyWith({
    String? label,
    bool? enabled,
    int? pinnedPriority,
    String? baseUrlOverride,
    String? modelOverride,
    bool clearOverrides = false,
    KeyHealthStatus? lastStatus,
    DateTime? cooldownUntil,
    bool clearCooldown = false,
    int? failCount,
    String? lastError,
    bool clearError = false,
    List<String>? discoveredModels,
  }) {
    return KeyPoolEntry(
      id: id,
      platform: platform,
      keyRef: keyRef,
      keyHash: keyHash,
      role: role,
      label: label ?? this.label,
      enabled: enabled ?? this.enabled,
      pinnedPriority: pinnedPriority ?? this.pinnedPriority,
      baseUrlOverride: clearOverrides
          ? null
          : (baseUrlOverride ?? this.baseUrlOverride),
      modelOverride: clearOverrides
          ? null
          : (modelOverride ?? this.modelOverride),
      lastStatus: lastStatus ?? this.lastStatus,
      cooldownUntil: clearCooldown
          ? null
          : (cooldownUntil ?? this.cooldownUntil),
      failCount: failCount ?? this.failCount,
      lastError: clearError ? null : (lastError ?? this.lastError),
      discoveredModels: discoveredModels ?? this.discoveredModels,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'platform': platform,
    'keyRef': keyRef,
    'keyHash': keyHash,
    'role': role.name,
    'label': label,
    'enabled': enabled,
    'pinnedPriority': pinnedPriority,
    if (baseUrlOverride != null) 'baseUrlOverride': baseUrlOverride,
    if (modelOverride != null) 'modelOverride': modelOverride,
    'lastStatus': lastStatus.name,
    if (cooldownUntil != null)
      'cooldownUntil': cooldownUntil!.toIso8601String(),
    'failCount': failCount,
    if (lastError != null) 'lastError': lastError,
    if (discoveredModels.isNotEmpty) 'discoveredModels': discoveredModels,
  };

  factory KeyPoolEntry.fromJson(Map<String, dynamic> map) {
    final roleName = (map['role'] as String?) ?? 'llm';
    final statusName = (map['lastStatus'] as String?) ?? 'ready';
    return KeyPoolEntry(
      id: (map['id'] as String?) ?? '',
      platform: (map['platform'] as String?) ?? 'unknown',
      keyRef: (map['keyRef'] as String?) ?? '',
      keyHash: (map['keyHash'] as String?) ?? '',
      role: PlatformRole.values.firstWhere(
        (r) => r.name == roleName,
        orElse: () => PlatformRole.llm,
      ),
      label: (map['label'] as String?) ?? '',
      enabled: (map['enabled'] as bool?) ?? true,
      pinnedPriority: (map['pinnedPriority'] as int?) ?? 0,
      baseUrlOverride: map['baseUrlOverride'] as String?,
      modelOverride: map['modelOverride'] as String?,
      lastStatus: KeyHealthStatus.values.firstWhere(
        (s) => s.name == statusName,
        orElse: () => KeyHealthStatus.ready,
      ),
      cooldownUntil: map['cooldownUntil'] != null
          ? DateTime.tryParse(map['cooldownUntil'] as String)
          : null,
      failCount: (map['failCount'] as int?) ?? 0,
      lastError: map['lastError'] as String?,
      discoveredModels:
          ((map['discoveredModels'] as List<dynamic>?) ?? const [])
              .map((e) => e.toString())
              .toList(),
    );
  }
}

@immutable
class ParsedKeyItem {
  const ParsedKeyItem({
    required this.platform,
    required this.rawKey,
    this.label = '',
    this.baseUrlOverride,
    this.modelOverride,
  });

  final String platform;
  final String rawKey;
  final String label;
  final String? baseUrlOverride;
  final String? modelOverride;
}

class FreeLlmApiImporter {
  const FreeLlmApiImporter._();

  static List<ParsedKeyItem> parse(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return const [];

    if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) {
      // Single raw API key fallback
      return [ParsedKeyItem(platform: 'openrouter', rawKey: trimmed)];
    }

    final decoded = jsonDecode(trimmed);
    final items = <ParsedKeyItem>[];

    void addFromMap(Map<String, dynamic> map) {
      final platform = ((map['platform'] ?? map['provider'] ?? map['name'])
          ?.toString()
          .trim()
          .toLowerCase());
      final key = (map['key'] ?? map['apiKey'] ?? map['api_key'])
          ?.toString()
          .trim();
      if (platform == null || platform.isEmpty || key == null || key.isEmpty) {
        return;
      }
      items.add(
        ParsedKeyItem(
          platform: platform,
          rawKey: key,
          label: (map['label'] ?? '').toString().trim(),
          baseUrlOverride: map['baseUrl']?.toString(),
          modelOverride: map['model']?.toString(),
        ),
      );
    }

    if (decoded is Map<String, dynamic>) {
      final keys = decoded['keys'];
      if (keys is List) {
        for (final entry in keys) {
          if (entry is Map) addFromMap(Map<String, dynamic>.from(entry));
        }
      }
      final customProviders = decoded['customProviders'];
      if (customProviders is List) {
        for (final entry in customProviders) {
          if (entry is Map) addFromMap(Map<String, dynamic>.from(entry));
        }
      }
      if (items.isEmpty) {
        addFromMap(decoded);
      }
    } else if (decoded is List) {
      for (final entry in decoded) {
        if (entry is Map) addFromMap(Map<String, dynamic>.from(entry));
      }
    }

    // Deduplicate by (platform, keyHash)
    final seen = <String>{};
    final deduped = <ParsedKeyItem>[];
    for (final item in items) {
      final sig = '${item.platform}::${hashKey(item.rawKey)}';
      if (seen.add(sig)) {
        deduped.add(item);
      }
    }
    return deduped;
  }

  static String hashKey(String rawKey) =>
      sha256.convert(utf8.encode(rawKey)).toString().substring(0, 16);
}

@immutable
class ImportSummary {
  const ImportSummary({
    required this.addedCount,
    required this.skippedDuplicates,
    required this.llmCount,
    required this.searchCount,
    required this.utilityCount,
  });

  final int addedCount;
  final int skippedDuplicates;
  final int llmCount;
  final int searchCount;
  final int utilityCount;
}

class KeyPoolState {
  const KeyPoolState({this.entries = const [], this.isBusy = false});

  final List<KeyPoolEntry> entries;
  final bool isBusy;

  int get llmCount => entries.where((e) => e.role == PlatformRole.llm).length;
  int get searchCount =>
      entries.where((e) => e.role == PlatformRole.search).length;
  int get utilityCount =>
      entries.where((e) => e.role == PlatformRole.utility).length;

  List<KeyPoolEntry> get sortedLlmEntries {
    final list = entries
        .where((e) => e.enabled && e.role == PlatformRole.llm)
        .toList();
    list.sort((a, b) {
      final pinCmp = b.pinnedPriority.compareTo(a.pinnedPriority);
      if (pinCmp != 0) return pinCmp;
      final tierCmp = a.spec.tier.compareTo(b.spec.tier);
      if (tierCmp != 0) return tierCmp;
      return a.failCount.compareTo(b.failCount);
    });
    return list;
  }

  KeyPoolState copyWith({List<KeyPoolEntry>? entries, bool? isBusy}) =>
      KeyPoolState(
        entries: entries ?? this.entries,
        isBusy: isBusy ?? this.isBusy,
      );
}

class KeyPoolController extends AsyncNotifier<KeyPoolState> {
  static const String _metaPath = 'app/key_pool.json';

  @override
  Future<KeyPoolState> build() async => _load();

  Future<KeyPoolState> _load() async {
    try {
      final storage = await ref.read(storageControllerProvider.future);
      final backend = ref
          .read(storageRepositoryProvider)
          .activeBackendFor(storage);
      if (!await backend.exists(_metaPath)) return const KeyPoolState();
      final raw = await backend.readText(_metaPath);
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final list = (decoded['entries'] as List<dynamic>? ?? const [])
          .map(
            (e) => KeyPoolEntry.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
      return KeyPoolState(entries: list);
    } catch (_) {
      return const KeyPoolState();
    }
  }

  Future<void> _save(List<KeyPoolEntry> entries) async {
    final storage = await ref.read(storageControllerProvider.future);
    final backend = ref
        .read(storageRepositoryProvider)
        .activeBackendFor(storage);
    final payload = const JsonEncoder.withIndent('  ').convert({
      'schema': 'dodroide-key-pool-v1',
      'updatedAt': DateTime.now().toIso8601String(),
      'entries': entries.map((e) => e.toJson()).toList(),
    });
    await backend.writeText(_metaPath, payload);
  }

  Future<ImportSummary> importJson(
    String rawInput, {
    bool replace = false,
  }) async {
    final parsed = FreeLlmApiImporter.parse(rawInput);
    final store = ref.read(secureKeyStoreProvider);
    final current = replace
        ? <KeyPoolEntry>[]
        : List<KeyPoolEntry>.from(state.valueOrNull?.entries ?? const []);

    if (replace) {
      for (final old
          in (state.valueOrNull?.entries ?? const <KeyPoolEntry>[])) {
        await store.deleteSecret('pool_key_${old.id}');
      }
    }

    final existingHashes = {
      for (final e in current) '${e.platform}::${e.keyHash}',
    };

    var added = 0;
    var skipped = 0;
    var llm = 0;
    var search = 0;
    var utility = 0;
    final seqBase = DateTime.now().millisecondsSinceEpoch;

    for (var i = 0; i < parsed.length; i++) {
      final item = parsed[i];
      final keyHash = FreeLlmApiImporter.hashKey(item.rawKey);
      final sig = '${item.platform}::$keyHash';
      if (existingHashes.contains(sig)) {
        skipped++;
        continue;
      }

      final spec = FreeLlmApiRegistry.lookup(item.platform);
      final id = '${item.platform}_${seqBase}_$i';
      final secretId = 'pool_key_$id';
      await store.writeSecret(secretId, item.rawKey);

      final entry = KeyPoolEntry(
        id: id,
        platform: item.platform,
        keyRef: store.makeReference(secretId),
        keyHash: keyHash,
        role: spec.role,
        label: item.label,
        baseUrlOverride: item.baseUrlOverride,
        modelOverride: item.modelOverride,
      );
      current.add(entry);
      existingHashes.add(sig);
      added++;
      switch (spec.role) {
        case PlatformRole.llm:
          llm++;
        case PlatformRole.search:
          search++;
        case PlatformRole.utility:
          utility++;
      }
    }

    await _save(current);
    state = AsyncData(KeyPoolState(entries: current));
    return ImportSummary(
      addedCount: added,
      skippedDuplicates: skipped,
      llmCount: llm,
      searchCount: search,
      utilityCount: utility,
    );
  }

  Future<List<ProviderEndpoint>> buildActiveLlmEndpoints() async {
    final pool = await future;
    final store = ref.read(secureKeyStoreProvider);
    final now = DateTime.now();
    final readyEntries = pool.sortedLlmEntries
        .where((e) => e.cooldownUntil == null || !e.cooldownUntil!.isAfter(now))
        .toList();
    final candidates = readyEntries.isNotEmpty
        ? readyEntries
        : (List<KeyPoolEntry>.from(pool.sortedLlmEntries)..sort(
            (a, b) =>
                (a.cooldownUntil ?? now).compareTo(b.cooldownUntil ?? now),
          ));
    final endpoints = <ProviderEndpoint>[];
    for (final entry in candidates) {
      final key = await store.resolveReferenceOrNull(entry.keyRef);
      if (key == null || key.isEmpty) continue;
      endpoints.add(
        ProviderEndpoint(
          name: entry.platform,
          baseUrl: entry.effectiveBaseUrl,
          model: entry.effectiveModel,
          apiKey: key,
          tier: entry.spec.tier,
          fallbackModels: entry.spec.fallbackModels,
          supportsTools: entry.spec.supportsTools,
          supportsVision: entry.spec.supportsVision,
        ),
      );
    }
    return endpoints;
  }

  Future<List<SearchEndpoint>> buildActiveSearchEndpoints() async {
    final pool = await future;
    final store = ref.read(secureKeyStoreProvider);
    final endpoints = <SearchEndpoint>[];
    for (final entry in pool.entries) {
      if (!entry.enabled || entry.role != PlatformRole.search) continue;
      final key = await store.resolveReferenceOrNull(entry.keyRef);
      if (key == null || key.isEmpty) continue;
      endpoints.add(
        SearchEndpoint(
          platform: entry.platform,
          baseUrl: entry.effectiveBaseUrl,
          apiKey: key,
        ),
      );
    }
    return endpoints;
  }

  Future<void> toggleEnabled(String id) async {
    final current = List<KeyPoolEntry>.from(
      state.valueOrNull?.entries ?? const [],
    );
    final idx = current.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    final next = !current[idx].enabled;
    current[idx] = current[idx].copyWith(
      enabled: next,
      lastStatus: next ? KeyHealthStatus.ready : KeyHealthStatus.disabled,
    );
    await _save(current);
    state = AsyncData(KeyPoolState(entries: current));
  }

  Future<void> pinToTop(String id) async {
    final current = List<KeyPoolEntry>.from(
      state.valueOrNull?.entries ?? const [],
    );
    final maxPin = current.fold<int>(
      0,
      (prev, e) => e.pinnedPriority > prev ? e.pinnedPriority : prev,
    );
    final idx = current.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    current[idx] = current[idx].copyWith(pinnedPriority: maxPin + 1);
    await _save(current);
    state = AsyncData(KeyPoolState(entries: current));
  }

  Future<void> updateOverrides(
    String id, {
    String? baseUrl,
    String? model,
  }) async {
    final current = List<KeyPoolEntry>.from(
      state.valueOrNull?.entries ?? const [],
    );
    final idx = current.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    current[idx] = current[idx].copyWith(
      baseUrlOverride: (baseUrl != null && baseUrl.trim().isNotEmpty)
          ? baseUrl.trim()
          : null,
      modelOverride: (model != null && model.trim().isNotEmpty)
          ? model.trim()
          : null,
    );
    await _save(current);
    state = AsyncData(KeyPoolState(entries: current));
  }

  Future<void> removeEntry(String id) async {
    final store = ref.read(secureKeyStoreProvider);
    await store.deleteSecret('pool_key_$id');
    final current = (state.valueOrNull?.entries ?? const <KeyPoolEntry>[])
        .where((e) => e.id != id)
        .toList();
    await _save(current);
    state = AsyncData(KeyPoolState(entries: current));
  }

  Future<void> markStatus(
    String platform,
    KeyHealthStatus status, {
    DateTime? cooldownUntil,
    String? lastError,
  }) async {
    final current = List<KeyPoolEntry>.from(
      state.valueOrNull?.entries ?? const [],
    );
    var changed = false;
    for (var i = 0; i < current.length; i++) {
      if (current[i].platform == platform) {
        current[i] = current[i].copyWith(
          lastStatus: status,
          cooldownUntil: cooldownUntil,
          clearCooldown: cooldownUntil == null,
          lastError: lastError,
          clearError: status == KeyHealthStatus.ready,
          failCount: status == KeyHealthStatus.ready
              ? 0
              : current[i].failCount + 1,
        );
        changed = true;
      }
    }
    if (!changed) return;
    await _save(current);
    state = AsyncData(KeyPoolState(entries: current));
  }

  Future<int> testAndSyncModels() async {
    final current = List<KeyPoolEntry>.from(
      state.valueOrNull?.entries ?? const [],
    );
    state = AsyncData(KeyPoolState(entries: current, isBusy: true));
    final store = ref.read(secureKeyStoreProvider);
    var healthy = 0;
    for (var i = 0; i < current.length; i++) {
      final entry = current[i];
      if (!entry.enabled || entry.role != PlatformRole.llm) continue;
      final key = await store.resolveReferenceOrNull(entry.keyRef);
      if (key == null || key.isEmpty) {
        current[i] = entry.copyWith(lastStatus: KeyHealthStatus.authError);
        continue;
      }
      final models = await FreeLlmApiRegistry.discoverModels(
        baseUrl: entry.effectiveBaseUrl,
        apiKey: key,
      );
      if (models.isNotEmpty) {
        healthy++;
        current[i] = entry.copyWith(
          lastStatus: KeyHealthStatus.ready,
          clearCooldown: true,
          failCount: 0,
          discoveredModels: models.take(8).toList(),
        );
      } else {
        current[i] = entry.copyWith(lastStatus: KeyHealthStatus.error);
      }
    }
    await _save(current);
    state = AsyncData(KeyPoolState(entries: current, isBusy: false));
    return healthy;
  }
}

final keyPoolControllerProvider =
    AsyncNotifierProvider<KeyPoolController, KeyPoolState>(
      KeyPoolController.new,
    );
