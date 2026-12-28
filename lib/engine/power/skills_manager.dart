import 'package:flutter/foundation.dart';

@immutable
class SkillDefinition {
  const SkillDefinition({
    required this.name,
    required this.description,
    required this.template,
    this.allowedTools = const [],
    this.isBuiltIn = false,
    this.enabled = true,
  });

  final String name; // e.g. fix-lint
  final String description;
  final String template; // supports $ARGUMENTS & @-mentions
  final List<String> allowedTools;
  final bool isBuiltIn;
  final bool enabled;

  String get slashCommand => '/$name';

  String expand(String arguments) =>
      template.replaceAll(r'$ARGUMENTS', arguments.trim());

  /// Parses `.dodroide/skills/<name>.md` YAML frontmatter + prompt body (§11).
  static SkillDefinition parseMarkdown(
    String raw, {
    required String fallbackName,
    bool isBuiltIn = false,
  }) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('---')) {
      return SkillDefinition(
        name: fallbackName,
        description: 'Custom skill',
        template: trimmed,
        isBuiltIn: isBuiltIn,
      );
    }
    final endIdx = trimmed.indexOf('---', 3);
    if (endIdx < 0) {
      return SkillDefinition(
        name: fallbackName,
        description: 'Custom skill',
        template: trimmed,
        isBuiltIn: isBuiltIn,
      );
    }

    final front = trimmed.substring(3, endIdx).trim();
    final body = trimmed.substring(endIdx + 3).trim();
    var name = fallbackName;
    var desc = '';
    var tools = <String>[];

    for (final line in front.split('\n')) {
      final idx = line.indexOf(':');
      if (idx <= 0) continue;
      final k = line.substring(0, idx).trim().toLowerCase();
      final v = line.substring(idx + 1).trim();
      if (k == 'name' && v.isNotEmpty) name = v;
      if (k == 'description') desc = v;
      if (k == 'tools') {
        tools = v
            .replaceAll('[', '')
            .replaceAll(']', '')
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    }

    return SkillDefinition(
      name: name,
      description: desc,
      template: body,
      allowedTools: tools,
      isBuiltIn: isBuiltIn,
    );
  }
}

/// Manages built-in (`/fix-lint`, `/add-test`, `/explain`) and custom project
/// **Skills** with fuzzy slash-picker search & recently-used tracking (§11).
class SkillsManager {
  SkillsManager({List<SkillDefinition>? customSkills})
    : _skills = [
        ...builtInSkills,
        ...?customSkills,
      ];

  final List<SkillDefinition> _skills;
  final List<String> _recentNames = [];

  static const List<SkillDefinition> builtInSkills = [
    SkillDefinition(
      name: 'fix-lint',
      description: 'Run linter and fix all reported issues',
      template: 'Fix all lint issues in the project. Focus: \$ARGUMENTS',
      allowedTools: ['read_file', 'edit_file', 'run_command'],
      isBuiltIn: true,
    ),
    SkillDefinition(
      name: 'add-test',
      description: 'Generate unit/widget tests for a target file',
      template: 'Write focused tests covering edge cases for: \$ARGUMENTS',
      allowedTools: ['read_file', 'write_file', 'run_command'],
      isBuiltIn: true,
    ),
    SkillDefinition(
      name: 'explain',
      description: 'Explain selected code or architecture concisely',
      template: 'Explain how this works step by step: \$ARGUMENTS',
      allowedTools: ['read_file', 'search_files'],
      isBuiltIn: true,
    ),
  ];

  List<SkillDefinition> get skills => List.unmodifiable(_skills);
  List<String> get recentNames => List.unmodifiable(_recentNames);

  void upsert(SkillDefinition skill) {
    final idx = _skills.indexWhere((s) => s.name == skill.name);
    if (idx >= 0) {
      _skills[idx] = skill;
    } else {
      _skills.add(skill);
    }
  }

  void delete(String name) =>
      _skills.removeWhere((s) => s.name == name && !s.isBuiltIn);

  void markUsed(String name) {
    _recentNames.remove(name);
    _recentNames.insert(0, name);
    if (_recentNames.length > 5) {
      _recentNames.removeRange(5, _recentNames.length);
    }
  }

  List<SkillDefinition> fuzzySearch(String query) {
    final q = query.trim().toLowerCase().replaceFirst(RegExp(r'^/+'), '');
    final enabled = _skills.where((s) => s.enabled).toList();
    if (q.isEmpty) return enabled;
    return enabled
        .where(
          (s) =>
              s.name.toLowerCase().contains(q) ||
              s.description.toLowerCase().contains(q),
        )
        .toList();
  }
}
