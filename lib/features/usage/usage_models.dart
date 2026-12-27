/// Token accounting for model calls.
///
/// `LlmResponse` has always carried `promptTokens`/`completionTokens`, but
/// nothing consumed them, so the roadmap's usage tracker had no data behind it.
/// These models are the persisted shape of that data.
library;

/// Totals for one provider+model pair on one day.
class UsageEntry {
  const UsageEntry({
    required this.provider,
    required this.model,
    this.tier = 'cheap',
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.calls = 0,
  });

  final String provider;
  final String model;
  final String tier;
  final int promptTokens;
  final int completionTokens;

  /// How many model responses rolled into this entry.
  final int calls;

  int get totalTokens => promptTokens + completionTokens;

  /// Stable identity for grouping: one row per provider+model.
  String get key => '$provider::$model';

  UsageEntry plus({
    int promptTokens = 0,
    int completionTokens = 0,
    int calls = 1,
  }) => UsageEntry(
    provider: provider,
    model: model,
    tier: tier,
    promptTokens: this.promptTokens + promptTokens,
    completionTokens: this.completionTokens + completionTokens,
    calls: this.calls + calls,
  );

  Map<String, dynamic> toJson() => {
    'provider': provider,
    'model': model,
    'tier': tier,
    'promptTokens': promptTokens,
    'completionTokens': completionTokens,
    'calls': calls,
  };

  static UsageEntry? fromJson(Map<String, dynamic> json) {
    final provider = json['provider'] as String?;
    final model = json['model'] as String?;
    if (provider == null || model == null) return null;
    return UsageEntry(
      provider: provider,
      model: model,
      tier: (json['tier'] as String?) ?? 'cheap',
      promptTokens: json['promptTokens'] as int? ?? 0,
      completionTokens: json['completionTokens'] as int? ?? 0,
      calls: json['calls'] as int? ?? 0,
    );
  }
}

/// One calendar day of usage, keyed `YYYY-MM-DD` in local time.
class UsageDay {
  const UsageDay({required this.date, this.entries = const []});

  final String date;
  final List<UsageEntry> entries;

  int get promptTokens =>
      entries.fold(0, (sum, e) => sum + e.promptTokens);
  int get completionTokens =>
      entries.fold(0, (sum, e) => sum + e.completionTokens);
  int get totalTokens => promptTokens + completionTokens;
  int get calls => entries.fold(0, (sum, e) => sum + e.calls);

  /// Entries heaviest first, for display.
  List<UsageEntry> get ranked =>
      [...entries]..sort((a, b) => b.totalTokens.compareTo(a.totalTokens));

  UsageDay record({
    required String provider,
    required String model,
    String tier = 'cheap',
    required int promptTokens,
    required int completionTokens,
  }) {
    final key = '$provider::$model';
    final index = entries.indexWhere((e) => e.key == key);
    if (index < 0) {
      return UsageDay(
        date: date,
        entries: [
          ...entries,
          UsageEntry(
            provider: provider,
            model: model,
            tier: tier,
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            calls: 1,
          ),
        ],
      );
    }
    final updated = [...entries];
    updated[index] = updated[index].plus(
      promptTokens: promptTokens,
      completionTokens: completionTokens,
    );
    return UsageDay(date: date, entries: updated);
  }

  Map<String, dynamic> toJson() => {
    'date': date,
    'entries': [for (final e in entries) e.toJson()],
  };

  static UsageDay? fromJson(Map<String, dynamic> json) {
    final date = json['date'] as String?;
    if (date == null) return null;
    final raw = json['entries'];
    final entries = <UsageEntry>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final entry = UsageEntry.fromJson(item.cast<String, dynamic>());
        if (entry != null) entries.add(entry);
      }
    }
    return UsageDay(date: date, entries: entries);
  }
}

/// The whole usage log: a bounded window of recent days.
class UsageLog {
  const UsageLog({this.days = const []});

  /// Days kept on disk. Older days are dropped so the file cannot grow without
  /// bound on a device that is tight on space.
  static const int retainedDays = 60;

  final List<UsageDay> days;

  bool get isEmpty => days.every((d) => d.entries.isEmpty);

  /// Most recent day first.
  List<UsageDay> get recent =>
      [...days]..sort((a, b) => b.date.compareTo(a.date));

  static String dateKey(DateTime at) {
    final y = at.year.toString().padLeft(4, '0');
    final m = at.month.toString().padLeft(2, '0');
    final d = at.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  UsageDay dayFor(String date) => days.firstWhere(
    (d) => d.date == date,
    orElse: () => UsageDay(date: date),
  );

  int get totalTokens => days.fold(0, (sum, d) => sum + d.totalTokens);
  int get totalCalls => days.fold(0, (sum, d) => sum + d.calls);

  /// Tokens over the last [window] days, today included.
  int tokensInLastDays(int window, {DateTime? now}) {
    final today = now ?? DateTime.now();
    var sum = 0;
    for (var i = 0; i < window; i++) {
      sum += dayFor(
        dateKey(today.subtract(Duration(days: i))),
      ).totalTokens;
    }
    return sum;
  }

  /// Totals per provider+model across every retained day, heaviest first.
  List<UsageEntry> get byModel {
    final merged = <String, UsageEntry>{};
    for (final day in days) {
      for (final entry in day.entries) {
        final existing = merged[entry.key];
        merged[entry.key] = existing == null
            ? entry
            : existing.plus(
                promptTokens: entry.promptTokens,
                completionTokens: entry.completionTokens,
                calls: entry.calls,
              );
      }
    }
    return merged.values.toList()
      ..sort((a, b) => b.totalTokens.compareTo(a.totalTokens));
  }

  /// Totals grouped by Model Router v2 tier (`strong`, `mid`, `cheap`, `local`).
  Map<String, int> get byTier {
    final map = <String, int>{
      'strong': 0,
      'mid': 0,
      'cheap': 0,
      'local': 0,
    };
    for (final day in days) {
      for (final entry in day.entries) {
        final t = map.containsKey(entry.tier) ? entry.tier : 'cheap';
        map[t] = (map[t] ?? 0) + entry.totalTokens;
      }
    }
    return map;
  }

  UsageLog record({
    required String provider,
    required String model,
    String tier = 'cheap',
    required int promptTokens,
    required int completionTokens,
    DateTime? at,
  }) {
    final date = dateKey(at ?? DateTime.now());
    final existing = days.indexWhere((d) => d.date == date);
    final updatedDay = (existing < 0 ? UsageDay(date: date) : days[existing])
        .record(
          provider: provider,
          model: model,
          tier: tier,
          promptTokens: promptTokens,
          completionTokens: completionTokens,
        );
    final updated = existing < 0
        ? [...days, updatedDay]
        : ([...days]..[existing] = updatedDay);
    // Keep the newest `retainedDays` and drop the rest.
    updated.sort((a, b) => b.date.compareTo(a.date));
    return UsageLog(
      days: updated.take(retainedDays).toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'days': [for (final d in days) d.toJson()],
  };

  static UsageLog fromJson(Map<String, dynamic> json) {
    final raw = json['days'];
    final days = <UsageDay>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final day = UsageDay.fromJson(item.cast<String, dynamic>());
        if (day != null) days.add(day);
      }
    }
    return UsageLog(days: days);
  }
}
