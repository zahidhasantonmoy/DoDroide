import 'dart:typed_data';

import 'package:dodroide/engine/agents_md_loader.dart';
import 'package:dodroide/engine/rules_skills_loader.dart';
import 'package:dodroide/features/storage/storage_backend.dart';
import 'package:dodroide/features/storage/storage_models.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory backend with directory listing, so modification times and the
/// nearest-file walk can both be exercised.
class _MemoryBackend extends StorageBackend {
  final Map<String, String> files = {};
  final Map<String, int> modified = {};

  void put(String path, String content, {int modifiedMs = 1000}) {
    files[path] = content;
    modified[path] = modifiedMs;
  }

  void remove(String path) {
    files.remove(path);
    modified.remove(path);
  }

  @override
  Future<void> ensureDirectory(String relativePath) async {}

  @override
  Future<List<StorageEntry>> listEntries(String relativePath) async {
    final prefix = relativePath.isEmpty ? '' : '$relativePath/';
    final names = <String, StorageEntry>{};
    for (final path in files.keys) {
      if (!path.startsWith(prefix)) continue;
      final rest = path.substring(prefix.length);
      if (rest.contains('/')) continue;
      names[rest] = StorageEntry(
        name: rest,
        relativePath: path,
        isDirectory: false,
        sizeBytes: files[path]!.length,
        modifiedMs: modified[path] ?? 0,
      );
    }
    return names.values.toList();
  }

  @override
  Future<Uint8List> readBytes(String relativePath) async {
    final text = files[relativePath];
    if (text == null) throw StateError('missing $relativePath');
    return Uint8List.fromList(text.codeUnits);
  }

  @override
  Future<void> writeBytes(String relativePath, Uint8List bytes) async {
    files[relativePath] = String.fromCharCodes(bytes);
  }

  @override
  Future<bool> deletePath(String relativePath) async =>
      files.remove(relativePath) != null;

  @override
  Future<void> movePath(String fromPath, String toPath) async {}

  @override
  Future<bool> exists(String relativePath) async =>
      files.containsKey(relativePath);

  @override
  Future<int> getFreeSpaceBytes() async => 1 << 30;
}

void main() {
  group('W3 · discovery follows the spec precedence chain', () {
    late _MemoryBackend backend;
    late AgentsMdLoader loader;

    setUp(() {
      backend = _MemoryBackend();
      loader = AgentsMdLoader(backend);
    });

    test('global, project and nested files are ordered weakest first', () async {
      backend
        ..put('app/rules/AGENTS.md', '# Global\nGlobal rule.')
        ..put('projects/app/AGENTS.md', '# Project\nProject rule.')
        ..put('projects/app/lib/AGENTS.md', '# Lib\nLib rule.')
        ..put('projects/app/lib/ui/AGENTS.md', '# UI\nUI rule.');

      final sources = await loader.discover(
        projectRelativeRoot: 'projects/app',
        activeFilePath: 'lib/ui/button.dart',
      );

      expect(sources.map((s) => s.path), equals([
        'app/rules/AGENTS.md',
        'projects/app/AGENTS.md',
        'projects/app/lib/AGENTS.md',
        'projects/app/lib/ui/AGENTS.md',
      ]));
      expect(sources.map((s) => s.layer), equals([
        AgentsMdLayer.global,
        AgentsMdLayer.project,
        AgentsMdLayer.nested,
        AgentsMdLayer.nested,
      ]));
    });

    test('with no file open only global and project apply', () async {
      backend
        ..put('app/rules/AGENTS.md', 'Global rule.')
        ..put('projects/app/AGENTS.md', 'Project rule.')
        ..put('projects/app/lib/AGENTS.md', 'Lib rule.');

      final sources = await loader.discover(projectRelativeRoot: 'projects/app');

      expect(
        sources.map((s) => s.path),
        equals(['app/rules/AGENTS.md', 'projects/app/AGENTS.md']),
      );
    });

    test('a file at the project root pulls in no nested files', () async {
      backend
        ..put('projects/app/AGENTS.md', 'Project rule.')
        ..put('projects/app/lib/AGENTS.md', 'Lib rule.');

      final sources = await loader.discover(
        projectRelativeRoot: 'projects/app',
        activeFilePath: 'main.dart',
      );

      expect(sources.map((s) => s.path), equals(['projects/app/AGENTS.md']));
    });

    test('an external project with an empty root still resolves', () async {
      backend
        ..put('AGENTS.md', 'Root rule.')
        ..put('src/AGENTS.md', 'Src rule.');

      final sources = await loader.discover(
        projectRelativeRoot: '',
        activeFilePath: 'src/main.dart',
      );

      expect(sources.map((s) => s.path), equals(['AGENTS.md', 'src/AGENTS.md']));
    });

    test('blank and missing files are skipped', () async {
      backend
        ..put('app/rules/AGENTS.md', '   \n\n  ')
        ..put('projects/app/AGENTS.md', 'Real rule.');

      final sources = await loader.discover(
        projectRelativeRoot: 'projects/app',
        activeFilePath: 'lib/main.dart',
      );

      expect(sources.map((s) => s.path), equals(['projects/app/AGENTS.md']));
    });

    test('path traversal segments are ignored in the walk', () async {
      backend.put('projects/app/AGENTS.md', 'Project rule.');

      final sources = await loader.discover(
        projectRelativeRoot: 'projects/app',
        activeFilePath: '../../etc/passwd',
      );

      expect(sources.map((s) => s.path), equals(['projects/app/AGENTS.md']));
    });
  });

  group('W3 · nearest-wins section merge', () {
    AgentsMdSource source(String path, String content) => AgentsMdSource(
      path: path,
      layer: AgentsMdLayer.nested,
      content: content,
      modifiedMs: 1,
    );

    test('a nearer file replaces a section of the same name', () {
      final merged = AgentsMdLoader.mergeSections([
        source('root', '## Style\nUse tabs.\n\n## Testing\nRun all tests.'),
        source('nested', '## Style\nUse two spaces.'),
      ]);

      expect(merged, contains('Use two spaces.'));
      expect(merged, isNot(contains('Use tabs.')));
      expect(
        merged,
        contains('Run all tests.'),
        reason: 'sections the nearer file does not define must survive',
      );
    });

    test('a nearer file appends sections the outer file lacks', () {
      final merged = AgentsMdLoader.mergeSections([
        source('root', '## Style\nUse tabs.'),
        source('nested', '## Extra\nNested only.'),
      ]);

      expect(merged, contains('Use tabs.'));
      expect(merged, contains('Nested only.'));
      expect(merged.indexOf('## Style'), lessThan(merged.indexOf('## Extra')));
    });

    test('heading matching ignores case and surrounding space', () {
      final merged = AgentsMdLoader.mergeSections([
        source('root', '## Build & Test Commands\nmake all'),
        source('nested', '##   build & test commands  \nnpm test'),
      ]);

      expect(merged, contains('npm test'));
      expect(merged, isNot(contains('make all')));
    });

    test('preambles are kept in order, nearest last', () {
      final merged = AgentsMdLoader.mergeSections([
        source('root', 'Root intro.\n\n## Style\nA'),
        source('nested', 'Nested intro.\n\n## Other\nB'),
      ]);

      expect(merged, contains('Root intro.'));
      expect(merged, contains('Nested intro.'));
      expect(
        merged.indexOf('Root intro.'),
        lessThan(merged.indexOf('Nested intro.')),
      );
    });

    test('a ## inside a fenced block is not treated as a heading', () {
      final merged = AgentsMdLoader.mergeSections([
        source('root', '## Style\n```md\n## Not A Heading\nfenced body\n```'),
        source('nested', '## Not A Heading\nshould not replace anything'),
      ]);

      expect(merged, contains('fenced body'));
      expect(merged, contains('should not replace anything'));
      // The fenced text stayed inside the Style section.
      expect(
        merged.indexOf('fenced body'),
        lessThan(merged.indexOf('should not replace anything')),
      );
    });

    test('### subsections stay attached to their parent section', () {
      final merged = AgentsMdLoader.mergeSections([
        source('root', '## Style\n### Dart\nA\n### Kotlin\nB'),
        source('nested', '## Style\n### Dart\nOverridden'),
      ]);

      expect(merged, contains('Overridden'));
      expect(merged, isNot(contains('### Kotlin')));
    });
  });

  group('W3 · injection block', () {
    late _MemoryBackend backend;

    setUp(() => backend = _MemoryBackend());

    test('the block is labelled and states that the user overrides it', () async {
      backend.put('projects/app/AGENTS.md', 'Always answer in Bengali.');

      final bundle = await AgentsMdLoader(
        backend,
      ).load(projectRelativeRoot: 'projects/app');

      expect(bundle.merged, contains('## AGENTS.md Instructions'));
      expect(bundle.merged, contains('always takes precedence'));
      expect(bundle.merged, contains('Always answer in Bengali.'));
      expect(bundle.wasTruncated, isFalse);
    });

    test('an oversized chain is capped at 12 KB with a note', () async {
      backend.put('projects/app/AGENTS.md', 'x' * (20 * 1024));

      final bundle = await AgentsMdLoader(
        backend,
      ).load(projectRelativeRoot: 'projects/app');

      expect(bundle.wasTruncated, isTrue);
      expect(bundle.merged, contains('truncated at 12 KB'));
      expect(
        bundle.merged.length,
        lessThan(AgentsMdLoader.maxInjectedBytes + 400),
      );
    });

    test('no instruction files means an empty bundle', () async {
      final bundle = await AgentsMdLoader(
        backend,
      ).load(projectRelativeRoot: 'projects/app');

      expect(bundle.isEmpty, isTrue);
      expect(bundle.merged, isEmpty);
    });
  });

  group('W3 · cache and hot reload', () {
    late _MemoryBackend backend;
    late AgentsMdCache cache;

    setUp(() {
      backend = _MemoryBackend();
      cache = AgentsMdCache(AgentsMdLoader(backend));
    });

    test('the first load does not report a reload', () async {
      backend.put('projects/app/AGENTS.md', 'Rule one.');

      final first = await cache.resolve(projectRelativeRoot: 'projects/app');

      expect(first.didReload, isFalse);
      expect(cache.reloadedAt, isNull);
    });

    test('an unchanged second load does not report a reload', () async {
      backend.put('projects/app/AGENTS.md', 'Rule one.');
      await cache.resolve(projectRelativeRoot: 'projects/app');

      final second = await cache.resolve(projectRelativeRoot: 'projects/app');

      expect(second.didReload, isFalse);
      expect(cache.reloadedAt, isNull);
    });

    test('editing a file reports a reload on the next turn', () async {
      backend.put('projects/app/AGENTS.md', 'Rule one.');
      await cache.resolve(projectRelativeRoot: 'projects/app');

      backend.put('projects/app/AGENTS.md', 'Rule two.', modifiedMs: 2000);
      final next = await cache.resolve(projectRelativeRoot: 'projects/app');

      expect(next.didReload, isTrue);
      expect(next.bundle.merged, contains('Rule two.'));
      expect(cache.reloadedAt, isNotNull);
    });

    test('deleting the file clears its instructions next turn', () async {
      backend.put('projects/app/AGENTS.md', 'Rule one.');
      await cache.resolve(projectRelativeRoot: 'projects/app');

      backend.remove('projects/app/AGENTS.md');
      final next = await cache.resolve(projectRelativeRoot: 'projects/app');

      expect(next.didReload, isTrue);
      expect(next.bundle.isEmpty, isTrue);
      expect(next.bundle.sources, isEmpty);
    });

    test('switching the open file re-resolves the nested chain', () async {
      backend
        ..put('projects/app/AGENTS.md', '## Style\nRoot style.')
        ..put('projects/app/lib/AGENTS.md', '## Style\nLib style.');

      final atRoot = await cache.resolve(
        projectRelativeRoot: 'projects/app',
        activeFilePath: 'main.dart',
      );
      expect(atRoot.bundle.merged, contains('Root style.'));

      final inLib = await cache.resolve(
        projectRelativeRoot: 'projects/app',
        activeFilePath: 'lib/widget.dart',
      );

      expect(inLib.didReload, isTrue);
      expect(inLib.bundle.merged, contains('Lib style.'));
      expect(inLib.bundle.merged, isNot(contains('Root style.')));
    });
  });

  group('W3 · system context assembly', () {
    late _MemoryBackend backend;

    setUp(() => backend = _MemoryBackend());

    test('AGENTS.md, /init context and /learn memory all appear', () async {
      backend
        ..put('projects/app/AGENTS.md', 'Answer in Bengali.')
        ..put(
          'projects/app/.codingagent/context/summary.md',
          '# Project Context Summary',
        )
        ..put('projects/app/.codingagent/memory.md', '- Remembered note');

      final context = await RulesSkillsLoader(
        backend,
      ).buildSystemContext(projectRelativeRoot: 'projects/app');

      expect(context.text, contains('You are DoDroide'));
      expect(context.text, contains('## AGENTS.md Instructions'));
      expect(context.text, contains('Answer in Bengali.'));
      expect(context.text, contains('## Project Context'));
      expect(context.text, contains('## Agent Memory'));
      expect(context.text, contains('- Remembered note'));
    });

    test('a nested override reaches the prompt for a file in that folder', () async {
      backend
        ..put('projects/app/AGENTS.md', '## Language\nAnswer in English.')
        ..put('projects/app/docs/AGENTS.md', '## Language\nAnswer in Bengali.');

      final loader = RulesSkillsLoader(backend);

      final atRoot = await loader.buildSystemContext(
        projectRelativeRoot: 'projects/app',
        activeFilePath: 'main.dart',
      );
      expect(atRoot.text, contains('Answer in English.'));
      expect(atRoot.text, isNot(contains('Answer in Bengali.')));

      final inDocs = await loader.buildSystemContext(
        projectRelativeRoot: 'projects/app',
        activeFilePath: 'docs/readme.md',
      );
      expect(inDocs.text, contains('Answer in Bengali.'));
      expect(inDocs.text, isNot(contains('Answer in English.')));
    });

    test('deleting AGENTS.md drops it from the built prompt', () async {
      backend.put('projects/app/AGENTS.md', 'Answer in Bengali.');
      final loader = RulesSkillsLoader(backend);
      final cache = AgentsMdCache(AgentsMdLoader(backend));

      final before = await loader.buildSystemContext(
        projectRelativeRoot: 'projects/app',
        agentsCache: cache,
      );
      expect(before.text, contains('Answer in Bengali.'));

      backend.remove('projects/app/AGENTS.md');
      final after = await loader.buildSystemContext(
        projectRelativeRoot: 'projects/app',
        agentsCache: cache,
      );

      expect(after.text, isNot(contains('Answer in Bengali.')));
      expect(after.text, isNot(contains('## AGENTS.md Instructions')));
      expect(after.agentsMdReloaded, isTrue);
    });

    test('with no instruction files the prompt keeps its other sections', () async {
      backend.put('projects/app/.codingagent/memory.md', '- Only memory');

      final context = await RulesSkillsLoader(
        backend,
      ).buildSystemContext(projectRelativeRoot: 'projects/app');

      expect(context.text, isNot(contains('## AGENTS.md Instructions')));
      expect(context.text, contains('- Only memory'));
      expect(context.agentsMd.isEmpty, isTrue);
    });
  });
}
