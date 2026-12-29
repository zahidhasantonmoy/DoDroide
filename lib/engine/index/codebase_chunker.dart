import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// Language-aware code chunk stored in `.dodroide/index/` (§D).
@immutable
class CodeChunk {
  const CodeChunk({
    required this.id,
    required this.filePath,
    required this.symbol,
    required this.startLine,
    required this.endLine,
    required this.content,
    this.embedding = const [],
  });

  final String id;
  final String filePath;
  final String symbol;
  final int startLine;
  final int endLine;
  final String content;
  final List<double> embedding;

  String get citation => '$filePath:$startLine-$endLine';

  Map<String, dynamic> toJson() => {
    'id': id,
    'file_path': filePath,
    'symbol': symbol,
    'start_line': startLine,
    'end_line': endLine,
    'content': content,
    if (embedding.isNotEmpty) 'embedding_json': jsonEncode(embedding),
  };

  factory CodeChunk.fromJson(Map<String, dynamic> json) {
    final embRaw = json['embedding_json'];
    List<double> emb = const [];
    if (embRaw is String && embRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(embRaw);
        if (decoded is List) {
          emb = decoded.whereType<num>().map((n) => n.toDouble()).toList();
        }
      } catch (_) {}
    }
    return CodeChunk(
      id: (json['id'] ?? '').toString(),
      filePath: (json['file_path'] ?? '').toString(),
      symbol: (json['symbol'] ?? '').toString(),
      startLine: (json['start_line'] as num?)?.toInt() ?? 1,
      endLine: (json['end_line'] as num?)?.toInt() ?? 1,
      content: (json['content'] ?? '').toString(),
      embedding: emb,
    );
  }
}

/// Language-aware chunker: functions/classes first, fallback 80-line windows
/// with 20% overlap (64-line stride) (§D).
class CodebaseChunker {
  const CodebaseChunker({
    this.windowLines = 80,
    this.overlapRatio = 0.20,
  });

  final int windowLines;
  final double overlapRatio;

  static final RegExp _symbolRe = RegExp(
    r'^\s*(?:export\s+)?(?:abstract\s+)?(?:class|enum|mixin|interface|struct|object|fun|def|function|Future<[^>]+>\s+|void\s+)\s*([A-Za-z_][A-Za-z0-9_]*)',
  );

  static String detectLanguage(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.dart')) return 'dart';
    if (lower.endsWith('.kt') || lower.endsWith('.kts')) return 'kotlin';
    if (lower.endsWith('.ts') || lower.endsWith('.tsx')) return 'typescript';
    if (lower.endsWith('.js') || lower.endsWith('.jsx')) return 'javascript';
    if (lower.endsWith('.py')) return 'python';
    if (lower.endsWith('.md')) return 'markdown';
    if (lower.endsWith('.json')) return 'json';
    return 'text';
  }

  static String contentHash(String content) =>
      sha256.convert(utf8.encode(content)).toString().substring(0, 16);

  List<CodeChunk> chunkFile({
    required String filePath,
    required String content,
  }) {
    final lines = content.split('\n');
    if (lines.isEmpty || content.trim().isEmpty) return const [];

    // 1. Identify symbol anchor lines.
    final anchors = <({int lineIdx, String name})>[];
    for (var i = 0; i < lines.length; i++) {
      final m = _symbolRe.firstMatch(lines[i]);
      if (m != null) {
        anchors.add((lineIdx: i, name: m.group(1) ?? 'symbol'));
      }
    }

    final chunks = <CodeChunk>[];
    if (anchors.length >= 2) {
      for (var i = 0; i < anchors.length; i++) {
        final start = anchors[i].lineIdx;
        final end = i + 1 < anchors.length
            ? anchors[i + 1].lineIdx - 1
            : lines.length - 1;
        final slice = lines.sublist(start, end + 1).join('\n');
        chunks.add(
          CodeChunk(
            id: '$filePath::${anchors[i].name}::${start + 1}',
            filePath: filePath,
            symbol: anchors[i].name,
            startLine: start + 1,
            endLine: end + 1,
            content: slice,
          ),
        );
      }
      return chunks;
    }

    // 2. Fallback: 80-line windows with 20% overlap.
    final overlapLines = (windowLines * overlapRatio).round().clamp(1, windowLines - 1);
    final stride = (windowLines - overlapLines).clamp(1, windowLines);
    var start = 0;
    var idx = 0;
    while (start < lines.length) {
      final end = min(start + windowLines, lines.length);
      final slice = lines.sublist(start, end).join('\n');
      chunks.add(
        CodeChunk(
          id: '$filePath::win_$idx::${start + 1}',
          filePath: filePath,
          symbol: 'window_${idx + 1}',
          startLine: start + 1,
          endLine: end,
          content: slice,
        ),
      );
      if (end >= lines.length) break;
      start += stride;
      idx++;
    }
    return chunks;
  }
}

/// Zero-cost on-device BM25 retriever with optional cosine-similarity embeddings blend (§D).
class Bm25Retriever {
  const Bm25Retriever({this.k1 = 1.5, this.b = 0.75});

  final double k1;
  final double b;

  static final RegExp _tokenRe = RegExp(r'[A-Za-z0-9_]{2,}');

  List<String> _tokenize(String text) =>
      _tokenRe.allMatches(text.toLowerCase()).map((m) => m.group(0)!).toList();

  /// Returns top-K chunks (default 12) deduped by file path.
  List<CodeChunk> search({
    required List<CodeChunk> corpus,
    required String query,
    int topK = 12,
    List<double>? queryEmbedding,
  }) {
    if (corpus.isEmpty || query.trim().isEmpty) return const [];
    final qTokens = _tokenize(query);
    if (qTokens.isEmpty) return const [];

    final docs = corpus.map((c) => _tokenize('${c.filePath} ${c.symbol} ${c.content}')).toList();
    final avgLen = docs.fold<int>(0, (s, d) => s + d.length) / docs.length;
    final df = <String, int>{};
    for (final tok in qTokens.toSet()) {
      df[tok] = docs.where((d) => d.contains(tok)).length;
    }

    final scored = <({CodeChunk chunk, double score})>[];
    final n = docs.length;
    for (var i = 0; i < n; i++) {
      final doc = docs[i];
      if (doc.isEmpty) continue;
      final freq = <String, int>{};
      for (final t in doc) {
        freq[t] = (freq[t] ?? 0) + 1;
      }
      var bm25 = 0.0;
      for (final qt in qTokens) {
        final f = freq[qt] ?? 0;
        if (f == 0) continue;
        final docFreq = df[qt] ?? 0;
        final idf = log((n - docFreq + 0.5) / (docFreq + 0.5) + 1.0);
        final denom = f + k1 * (1 - b + b * (doc.length / (avgLen == 0 ? 1 : avgLen)));
        bm25 += idf * ((f * (k1 + 1)) / denom);
      }

      if (queryEmbedding != null &&
          queryEmbedding.isNotEmpty &&
          corpus[i].embedding.length == queryEmbedding.length) {
        final cos = _cosine(queryEmbedding, corpus[i].embedding);
        bm25 += max(0.0, cos) * 3.0;
      }

      if (bm25 > 0) {
        scored.add((chunk: corpus[i], score: bm25));
      }
    }

    scored.sort((a, b) => b.score.compareTo(a.score));

    // Deduplicate by file path so top-K covers diverse relevant files.
    final seenFiles = <String>{};
    final results = <CodeChunk>[];
    for (final item in scored) {
      if (seenFiles.add(item.chunk.filePath)) {
        results.add(item.chunk);
        if (results.length >= topK) break;
      }
    }
    return results;
  }

  /// Concise ≤150-line project map (files + symbols) for Supervisor Planner.
  String buildProjectMap(List<CodeChunk> corpus, {int maxLines = 150}) {
    final byFile = <String, List<String>>{};
    for (final c in corpus) {
      byFile.putIfAbsent(c.filePath, () => <String>[]);
      if (c.symbol.isNotEmpty && !c.symbol.startsWith('window_')) {
        byFile[c.filePath]!.add(c.symbol);
      }
    }
    final lines = <String>[];
    final sortedKeys = byFile.keys.toList()..sort();
    for (final file in sortedKeys) {
      final syms = byFile[file]!;
      lines.add(syms.isEmpty ? '- $file' : '- $file (${syms.take(6).join(', ')})');
      if (lines.length >= maxLines) break;
    }
    return lines.join('\n');
  }

  double _cosine(List<double> a, List<double> b) {
    var dot = 0.0, na = 0.0, nb = 0.0;
    for (var i = 0; i < a.length; i++) {
      dot += a[i] * b[i];
      na += a[i] * a[i];
      nb += b[i] * b[i];
    }
    if (na == 0 || nb == 0) return 0.0;
    return dot / (sqrt(na) * sqrt(nb));
  }
}

/// On-device index stats displayed in `Settings → Autopilot → Index`.
@immutable
class CodebaseIndexStats {
  const CodebaseIndexStats({
    this.filesIndexed = 0,
    this.chunkCount = 0,
    this.storageBytes = 0,
    this.lastRefresh,
    this.mode = 'BM25',
    this.isPausedForAutopilot = false,
  });

  final int filesIndexed;
  final int chunkCount;
  final int storageBytes;
  final DateTime? lastRefresh;
  final String mode;
  final bool isPausedForAutopilot;
}
