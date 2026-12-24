import 'package:flutter/foundation.dart';

import '../features/storage/storage_backend.dart';

/// Which precedence layer an instruction file came from.
enum AgentsMdLayer { global, project, nested }

/// One discovered `AGENTS.md`, with enough metadata to detect an edit.
@immutable
class AgentsMdSource {
  const AgentsMdSource({
    required this.path,
    required this.layer,
    required this.content,
    required this.modifiedMs,
  });

  /// Backend-relative path, e.g. `projects/app/lib/AGENTS.md`.
  final String path;
  final AgentsMdLayer layer;
  final String content;
  final int modifiedMs;

  String get layerLabel => switch (layer) {
    AgentsMdLayer.global => 'Global',
    AgentsMdLayer.project => 'Project',
    AgentsMdLayer.nested => 'Nested',
  };
}

/// The merged instruction block plus the sources it was built from.
@immutable
class AgentsMdBundle {
  const AgentsMdBundle({
    required this.sources,
    required this.merged,
    required this.wasTruncated,
  });

  static const AgentsMdBundle empty = AgentsMdBundle(
    sources: [],
    merged: '',
    wasTruncated: false,
  );

  final List<AgentsMdSource> sources;
  final String merged;
  final bool wasTruncated;

  bool get isEmpty => merged.trim().isEmpty;

  /// Identity of the inputs: changes whenever a file is added, removed, edited
  /// or replaced, which is what triggers a rebuild on the next turn.
  String get fingerprint =>
      sources.map((s) => '${s.path}@${s.modifiedMs}:${s.content.length}').join('|');
}

/// Implements the AGENTS.md open spec (agents.md) for DoDroide.
///
/// Precedence, lowest first:
///   1. `app/rules/AGENTS.md` — applies to every project
///   2. `<project>/AGENTS.md` — the project root file
///   3. every `AGENTS.md` between the project root and the active file's own
///      directory, nearest last (monorepo support)
///
/// Merging is per `##` section: a nearer file replaces a section of the same
/// name and appends sections the outer files do not define. An explicit user
/// message always outranks the merged block, which the injected header states.
class AgentsMdLoader {
  const AgentsMdLoader(this._backend);

  final StorageBackend _backend;

  static const String fileName = 'AGENTS.md';
  static const String globalPath = 'app/rules/AGENTS.md';

  /// Maximum size of the injected block.
  static const int maxInjectedBytes = 12 * 1024;

  static const String truncationNote =
      '\n\n...[AGENTS.md truncated at 12 KB — trim your instruction files]';

  static const String blockHeader =
      '## AGENTS.md Instructions\n'
      'Project instruction files, merged nearest-wins. Follow them unless the '
      "user's own message in this conversation says otherwise — an explicit "
      'user instruction always takes precedence over this block.\n';

  /// Walks the precedence chain and returns the merged instruction block.
  ///
  /// [activeFilePath] is project-relative (as `IdeState.activeTabPath` is);
  /// with no file open only layers 1 and 2 apply.
  Future<AgentsMdBundle> load({
    required String projectRelativeRoot,
    String? activeFilePath,
  }) async {
    final sources = await discover(
      projectRelativeRoot: projectRelativeRoot,
      activeFilePath: activeFilePath,
    );
    if (sources.isEmpty) return AgentsMdBundle.empty;

    final body = mergeSections(sources);
    if (body.trim().isEmpty) return AgentsMdBundle.empty;

    final truncated = body.length > maxInjectedBytes;
    final bounded = truncated
        ? body.substring(0, maxInjectedBytes) + truncationNote
        : body;

    return AgentsMdBundle(
      sources: sources,
      merged: '$blockHeader\n$bounded',
      wasTruncated: truncated,
    );
  }

  /// Every instruction file that applies, ordered weakest to strongest.
  Future<List<AgentsMdSource>> discover({
    required String projectRelativeRoot,
    String? activeFilePath,
  }) async {
    final prefix = projectRelativeRoot.isEmpty ? '' : '$projectRelativeRoot/';
    final found = <AgentsMdSource>[];

    final global = await _read(globalPath, AgentsMdLayer.global);
    if (global != null) found.add(global);

    final project = await _read('$prefix$fileName', AgentsMdLayer.project);
    if (project != null) found.add(project);

    // Nested files, outermost directory first so the nearest ends up last.
    for (final dir in _ancestorDirectories(activeFilePath)) {
      final nested = await _read(
        '$prefix$dir/$fileName',
        AgentsMdLayer.nested,
      );
      if (nested != null) found.add(nested);
    }

    return found;
  }

  /// Project-relative directories between the project root (exclusive) and the
  /// active file's own directory (inclusive), outermost first.
  static List<String> _ancestorDirectories(String? activeFilePath) {
    final clean = (activeFilePath ?? '').replaceAll('\\', '/').trim();
    if (clean.isEmpty) return const [];

    final segments = clean.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.length < 2) return const []; // file sits at the project root.
    segments.removeLast(); // drop the file name

    final dirs = <String>[];
    final walked = <String>[];
    for (final segment in segments) {
      if (segment == '.' || segment == '..') continue;
      walked.add(segment);
      dirs.add(walked.join('/'));
    }
    return dirs;
  }

  Future<AgentsMdSource?> _read(String path, AgentsMdLayer layer) async {
    try {
      if (!await _backend.exists(path)) return null;
      final content = await _backend.readText(path);
      if (content.trim().isEmpty) return null;
      return AgentsMdSource(
        path: path,
        layer: layer,
        content: content,
        modifiedMs: await _modifiedMs(path),
      );
    } catch (_) {
      // A file that cannot be read is simply not applied; never fail a turn.
      return null;
    }
  }

  /// Best-effort modification time, used only for change detection.
  Future<int> _modifiedMs(String path) async {
    try {
      final slash = path.lastIndexOf('/');
      final dir = slash < 0 ? '' : path.substring(0, slash);
      final name = slash < 0 ? path : path.substring(slash + 1);
      final entries = await _backend.listEntries(dir);
      for (final entry in entries) {
        if (entry.name == name) return entry.modifiedMs;
      }
    } catch (_) {}
    return 0;
  }

  /// Merges markdown documents nearest-wins, section by section.
  ///
  /// Text before the first `##` heading is preamble: every file's preamble is
  /// kept, in precedence order, so a nested file adds to rather than erases the
  /// project's intro. A `##` section defined more than once keeps the position
  /// of its first appearance and the body of the nearest file.
  static String mergeSections(List<AgentsMdSource> sources) {
    final preambles = <String>[];
    final order = <String>[];
    final bodies = <String, String>{};

    for (final source in sources) {
      final parsed = _parse(source.content);
      if (parsed.preamble.trim().isNotEmpty) {
        preambles.add(parsed.preamble.trim());
      }
      parsed.sections.forEach((key, value) {
        if (!bodies.containsKey(key)) order.add(key);
        bodies[key] = value;
      });
    }

    final buffer = StringBuffer();
    if (preambles.isNotEmpty) {
      buffer.writeln(preambles.join('\n\n'));
    }
    for (final key in order) {
      if (buffer.isNotEmpty) buffer.writeln();
      buffer.writeln(bodies[key]!.trimRight());
    }
    return buffer.toString().trim();
  }

  /// Splits a document into its preamble and its `##` sections, keyed by a
  /// normalized heading so `## Build` and `##  build ` are the same section.
  static ({String preamble, Map<String, String> sections}) _parse(String raw) {
    final lines = raw.replaceAll('\r\n', '\n').split('\n');
    final preamble = StringBuffer();
    final sections = <String, String>{};

    String? currentKey;
    var current = StringBuffer();
    var inFence = false;

    void flush() {
      final key = currentKey;
      if (key != null) {
        sections[key] = current.toString();
      }
      current = StringBuffer();
    }

    for (final line in lines) {
      final trimmed = line.trimLeft();
      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        inFence = !inFence;
      }

      final isHeading =
          !inFence &&
          trimmed.startsWith('## ') &&
          !trimmed.startsWith('### ');

      if (isHeading) {
        flush();
        currentKey = trimmed.substring(3).trim().toLowerCase();
        current.writeln(line);
        continue;
      }

      if (currentKey == null) {
        preamble.writeln(line);
      } else {
        current.writeln(line);
      }
    }
    flush();

    return (preamble: preamble.toString(), sections: sections);
  }
}

/// Caches the merged block per (project, active file) and rebuilds only when a
/// source file actually changed.
class AgentsMdCache {
  AgentsMdCache(this._loader);

  final AgentsMdLoader _loader;

  String? _key;
  AgentsMdBundle _bundle = AgentsMdBundle.empty;
  DateTime? _reloadedAt;

  AgentsMdBundle get current => _bundle;

  /// When the block last changed — drives the "AGENTS.md reloaded" indicator.
  DateTime? get reloadedAt => _reloadedAt;

  /// Returns the merged block, reloading if the inputs moved.
  ///
  /// `didReload` is true only when the merged text actually differs, so an
  /// unchanged touch of a file does not flash the indicator.
  Future<({AgentsMdBundle bundle, bool didReload})> resolve({
    required String projectRelativeRoot,
    String? activeFilePath,
  }) async {
    final key = '$projectRelativeRoot::${activeFilePath ?? ''}';
    final next = await _loader.load(
      projectRelativeRoot: projectRelativeRoot,
      activeFilePath: activeFilePath,
    );

    final changed =
        _key != key ||
        next.fingerprint != _bundle.fingerprint ||
        next.merged != _bundle.merged;

    final isFirstLoad = _key == null;
    _key = key;
    _bundle = next;
    if (changed && !isFirstLoad) {
      _reloadedAt = DateTime.now();
    }

    return (bundle: next, didReload: changed && !isFirstLoad);
  }

  void invalidate() {
    _key = null;
    _bundle = AgentsMdBundle.empty;
  }
}
