import 'package:flutter/foundation.dart';

enum ProjectSourceType { empty, template, github }

@immutable
class ProjectTemplate {
  const ProjectTemplate({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.files,
  });

  final String id;
  final String title;
  final String subtitle;
  final Map<String, String> files;

  static const List<ProjectTemplate> builtIn = [
    ProjectTemplate(
      id: 'nextjs',
      title: 'Next.js + Tailwind',
      subtitle: 'TypeScript',
      files: {
        'package.json':
            '{\n  "name": "starter-nextjs",\n  "private": true,\n  "scripts": {\n    "dev": "next dev",\n    "build": "next build"\n  }\n}\n',
        'src/app/page.tsx':
            'export default function Home() {\n  return <main className="p-6">Hello from DoDroide</main>;\n}\n',
        'README.md': '# Next.js + Tailwind Starter\n\nCreated with DoDroide.\n',
      },
    ),
    ProjectTemplate(
      id: 'fastapi',
      title: 'FastAPI + uv',
      subtitle: 'Python 3.12',
      files: {
        'pyproject.toml':
            '[project]\nname = "starter-fastapi"\nversion = "0.1.0"\nrequires-python = ">=3.11"\n',
        'app/main.py':
            'from fastapi import FastAPI\n\napp = FastAPI()\n\n@app.get("/health")\ndef health():\n    return {"status": "ok"}\n',
        'README.md': '# FastAPI Starter\n\nCreated with DoDroide.\n',
      },
    ),
    ProjectTemplate(
      id: 'nodecli',
      title: 'Node CLI starter',
      subtitle: 'ESM + Vitest',
      files: {
        'package.json':
            '{\n  "name": "starter-node-cli",\n  "type": "module",\n  "scripts": {\n    "start": "node src/index.js"\n  }\n}\n',
        'src/index.js': 'console.log("Hello from DoDroide CLI");\n',
        'README.md': '# Node CLI Starter\n\nCreated with DoDroide.\n',
      },
    ),
  ];
}

class ProjectNameValidator {
  const ProjectNameValidator._();

  static final RegExp _validRegex = RegExp(
    r'^[a-z0-9][a-z0-9-]{1,38}[a-z0-9]$',
  );

  static bool isValid(String raw) => _validRegex.hasMatch(raw.trim());

  static String sanitize(String raw) {
    var cleaned = raw.trim().toLowerCase();
    cleaned = cleaned.replaceAll(RegExp(r'[^a-z0-9-]+'), '-');
    cleaned = cleaned.replaceAll(RegExp(r'-+'), '-');
    cleaned = cleaned.replaceAll(RegExp(r'^-+|-+$'), '');
    if (cleaned.length > 40) {
      cleaned = cleaned.substring(0, 40).replaceAll(RegExp(r'-+$'), '');
    }
    return cleaned;
  }
}

@immutable
class ProjectRecord {
  const ProjectRecord({
    required this.id,
    required this.name,
    required this.path,
    required this.isExternal,
    required this.branch,
    required this.createdAt,
    required this.lastOpenedAt,
    this.safUri,
    this.templateId,
  });

  final String id;
  final String name;
  final String path;
  final bool isExternal;
  final String branch;
  final DateTime createdAt;
  final DateTime lastOpenedAt;
  final String? safUri;
  final String? templateId;

  ProjectRecord copyWith({
    String? name,
    String? path,
    String? branch,
    DateTime? lastOpenedAt,
  }) {
    return ProjectRecord(
      id: id,
      name: name ?? this.name,
      path: path ?? this.path,
      isExternal: isExternal,
      branch: branch ?? this.branch,
      createdAt: createdAt,
      lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
      safUri: safUri,
      templateId: templateId,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'path': path,
    'isExternal': isExternal,
    'branch': branch,
    'createdAt': createdAt.toIso8601String(),
    'lastOpenedAt': lastOpenedAt.toIso8601String(),
    'safUri': safUri,
    'templateId': templateId,
  };

  factory ProjectRecord.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now();
    return ProjectRecord(
      id: json['id'] as String,
      name: json['name'] as String,
      path: json['path'] as String,
      isExternal: (json['isExternal'] as bool?) ?? false,
      branch: (json['branch'] as String?) ?? 'main',
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ?? now,
      lastOpenedAt:
          DateTime.tryParse((json['lastOpenedAt'] as String?) ?? '') ?? now,
      safUri: json['safUri'] as String?,
      templateId: json['templateId'] as String?,
    );
  }
}
