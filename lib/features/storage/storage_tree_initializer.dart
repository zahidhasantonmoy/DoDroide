import 'storage_backend.dart';

/// Initializes the exact Master Spec §1.2 DoDroide directory hierarchy.
class StorageTreeInitializer {
  const StorageTreeInitializer._();

  static const List<String> rootDirectories = [
    'app',
    'app/agents',
    'app/skills',
    'app/commands',
    'app/rules',
    'app/themes',
    'app/i18n',
    'app/logs',
    'app/cache',
    'app/backup',
    'projects',
    'shared',
    'shared/templates',
    'shared/snippets',
    'shared/prompts',
  ];

  static const List<String> projectSubdirectories = [
    'skills',
    '.codingagent',
    '.codingagent/sessions',
    '.codingagent/snapshots',
    '.codingagent/artifacts',
    '.codingagent/context',
  ];

  static Future<void> initializeRootTree(StorageBackend backend) async {
    for (final dir in rootDirectories) {
      await backend.ensureDirectory(dir);
    }
  }

  /// Creates `.codingagent/`, `skills/`, and starter `AGENTS.md` inside a project.
  /// Works identically for managed projects (`projects/<name>`) and external SAF roots (``).
  static Future<void> initializeProjectStructure(
    StorageBackend backend, {
    required String projectRelativeRoot,
    required String projectName,
  }) async {
    final prefix = projectRelativeRoot.isEmpty ? '' : '$projectRelativeRoot/';
    if (projectRelativeRoot.isNotEmpty) {
      await backend.ensureDirectory(projectRelativeRoot);
    }
    for (final sub in projectSubdirectories) {
      await backend.ensureDirectory('$prefix$sub');
    }

    final agentsPath = '${prefix}AGENTS.md';
    if (!await backend.exists(agentsPath)) {
      await backend.writeText(
        agentsPath,
        '# $projectName — Agent Rules\n\n'
        '- Follow existing project conventions.\n'
        '- Run tests before finishing changes.\n'
        '- Ask before destructive commands or external network writes.\n',
      );
    }

    final projectJsonPath = '$prefix.codingagent/project.json';
    if (!await backend.exists(projectJsonPath)) {
      await backend.writeText(
        projectJsonPath,
        '{\n'
        '  "configVersion": 1,\n'
        '  "name": "$projectName"\n'
        '}\n',
      );
    }
  }
}
