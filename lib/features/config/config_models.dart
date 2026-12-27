import 'dart:convert';
import 'package:flutter/foundation.dart';

enum ConfigLayer { systemDefault, app, project, session }

enum ConfigFileKind {
  config('config.json', 'app/config.json'),
  router('router.json', 'app/router.json'),
  permissions('permissions.json', 'app/permissions.json'),
  mcp('mcp.json', 'app/mcp.json'),
  schedules('schedules.json', 'app/schedules.json'),
  project('project.json', '.codingagent/project.json');

  const ConfigFileKind(this.fileName, this.appRelativePath);

  final String fileName;
  final String appRelativePath;

  String resolvePath({String? activeProjectRoot}) {
    if (this == ConfigFileKind.project) {
      if (activeProjectRoot == null || activeProjectRoot.isEmpty) {
        return '.codingagent/project.json';
      }
      return '$activeProjectRoot/.codingagent/project.json';
    }
    return appRelativePath;
  }

  Map<String, dynamic> defaultMap({String projectName = 'project'}) {
    return switch (this) {
      ConfigFileKind.config => ConfigDefaults.appConfig(),
      ConfigFileKind.router => ConfigDefaults.routerConfig(),
      ConfigFileKind.permissions => ConfigDefaults.permissionsConfig(),
      ConfigFileKind.mcp => ConfigDefaults.mcpConfig(),
      ConfigFileKind.schedules => ConfigDefaults.schedulesConfig(),
      ConfigFileKind.project => ConfigDefaults.projectConfig(name: projectName),
    };
  }

  String defaultJson({String projectName = 'project'}) {
    return const JsonEncoder.withIndent(
      '  ',
    ).convert(defaultMap(projectName: projectName));
  }
}

class ConfigDefaults {
  const ConfigDefaults._();

  static Map<String, dynamic> appConfig() => {
    'configVersion': 1,
    'app': {
      'theme': 'dark',
      'language': 'en',
      'fontScale': 1.0,
      'appLock': {'enabled': false, 'method': 'biometric'},
    },
    'server': {
      'engine': 'embedded',
      'host': '127.0.0.1',
      'port': 4096,
      'autoStart': true,
      'healthIntervalSec': 30,
    },
    'storage': {
      'mode': 'fastMode',
      'root': '/storage/emulated/0/DoDroide',
      'fastMode': true,
    },
    'editor': {
      'fontSize': 14,
      'tabSize': 2,
      'wordWrap': true,
      'autoSave': true,
    },
    'router': {
      'configFile': 'router.json',
      'defaultModel': 'auto',
      'retryBackoffSec': [2, 5, 15],
    },
    'permissions': {'configFile': 'permissions.json', 'preset': 'askRisky'},
    'background': {
      'keepAlive': true,
      'foregroundService': true,
      'notifyOnDone': true,
      'notifyOnApproval': true,
    },
    'guard': {
      'secretScan': true,
      'blockedPaths': ['.env', '**/secrets/**', '**/*.pem', '**/id_rsa'],
      'redactSecretsInChat': true,
    },
    'sync': {
      'autoPullOnOpen': false,
      'autoPushOnFinish': false,
      'deviceName': 'phone',
    },
    'privacy': {'sendTelemetry': false},
  };

  static Map<String, dynamic> routerConfig() => {
    'configVersion': 1,
    'baseUrl': 'https://api.openai.com/v1',
    'unifiedKeyRef': 'app-secure-store:unified',
    'providers': [
      {'name': 'provider-a', 'model': 'auto', 'status': 'active'},
      {'name': 'provider-b', 'model': 'fallback', 'status': 'backup'},
    ],
    'fallbackOrder': ['provider-a', 'provider-b'],
    'planningModel': 'auto',
    // The model's total context window, in tokens. The compactor reserves a
    // margin for the reply and compacts against the rest.
    'contextWindowTokens': 128000,
    'limits': {'maxRetries': 3, 'cooldownOnRateLimitSec': 60},
  };

  /// Model Router v2 configuration default (§8).
  static Map<String, dynamic> routerV2Config() => {
    'configVersion': 2,
    'providers': [
      {
        'id': 'freellm',
        'kind': 'openai_compat',
        'base_url': 'https://api.openai.com/v1',
        'keys_pool': 20,
      },
      {
        'id': 'ollama-pc',
        'kind': 'openai_compat',
        'base_url': 'http://192.168.1.20:11434/v1',
        'health': '60s',
      },
      {
        'id': 'lmstudio-pc',
        'kind': 'openai_compat',
        'base_url': 'http://192.168.1.20:1234/v1',
        'health': '60s',
      },
      {
        'id': 'termux-local',
        'kind': 'openai_compat',
        'base_url': 'http://127.0.0.1:8080/v1',
        'health': '60s',
        'is_phone_local': true,
      },
    ],
    'models': [
      {
        'id': 'plan-strong',
        'provider': 'freellm',
        'model': 'deepseek-chat',
        'tier': 'strong',
        'context_limit': 128000,
      },
      {
        'id': 'code-cheap',
        'provider': 'freellm',
        'model': 'deepseek-coder',
        'tier': 'cheap',
        'context_limit': 128000,
      },
      {
        'id': 'mid-review',
        'provider': 'freellm',
        'model': 'deepseek-chat',
        'tier': 'mid',
        'context_limit': 128000,
      },
      {
        'id': 'local-qwen',
        'provider': 'ollama-pc',
        'model': 'qwen2.5-coder:14b',
        'tier': 'local',
        'context_limit': 32768,
      },
      {
        'id': 'local-tiny',
        'provider': 'lmstudio-pc',
        'model': 'qwen2.5:3b',
        'tier': 'local',
        'context_limit': 16384,
      },
    ],
    'roles': {
      'supervisor': {'chain': ['plan-strong']},
      'verifier': {'chain': ['mid-review']},
      'worker': {'chain': ['code-cheap', 'local-qwen']},
    },
    'task_routes': {
      'plan': {'model': 'plan-strong'},
      'code_simple': {'model': 'code-cheap'},
      'code_hard': {'model': 'plan-strong'},
      'summarize': {'model': 'local-tiny', 'fallback': 'code-cheap'},
      'classify_inbox': {'model': 'local-tiny', 'fallback': 'rules'},
      'diff_review': {'model': 'mid-review'},
    },
    'policy': {
      'local_first_when_pc_on_same_wifi': true,
      'escalate_on': [
        'invalid_json_x2',
        'verify_fail_after_repair',
        'timeout',
        'verdict_quality_fail',
      ],
      'max_escalations': 1,
      'fallback_when_pc_offline': ['code-cheap'],
    },
  };

  static Map<String, dynamic> permissionsConfig() => {
    // v2 added the 'mcp' section.
    'configVersion': 2,
    'preset': 'askRisky',
    'tools': {
      'read_file': 'allow',
      'list_dir': 'allow',
      'search_files': 'allow',
      'write_file': 'ask',
      'edit_file': 'ask',
      'run_command': 'ask',
      'web_fetch': 'allow',
      'browser_open': 'allow',
      'browser_type': 'ask',
      'browser_submit': 'ask',
      'browser_login': 'ask',
      'browser_payment': 'deny',
      'browser_delete_account': 'deny',
    },
    'allowedCommands': ['ls', 'cat', 'pwd', 'git status', 'git diff'],
    'blockedCommands': ['rm -rf /', 'mkfs', 'dd if='],
    'mcp': {'default': 'ask', 'servers': <String, dynamic>{}},
  };

  static Map<String, dynamic> mcpConfig() => {
    // v2 added the built-in loopback test server.
    'configVersion': 2,
    'servers': <Map<String, dynamic>>[
      {
        'name': 'dodroide-test',
        'transport': 'http',
        'url': 'http://127.0.0.1:4096/mcp',
        'enabled': false,
      },
    ],
  };

  static Map<String, dynamic> schedulesConfig() => {
    'configVersion': 1,
    'tasks': <Map<String, dynamic>>[],
  };

  static Map<String, dynamic> projectConfig({required String name}) => {
    'configVersion': 1,
    'name': name,
    'overrides': <String, dynamic>{},
  };
}

enum ConfigDiagnosticSeverity { warning, error }

@immutable
class ConfigDiagnostic {
  const ConfigDiagnostic({
    required this.line,
    required this.column,
    required this.severity,
    required this.message,
    this.secretFieldKey,
    this.secretValue,
  });

  final int line;
  final int column;
  final ConfigDiagnosticSeverity severity;
  final String message;

  /// Non-null when a plaintext secret was detected and can be migrated to Keystore.
  final String? secretFieldKey;
  final String? secretValue;

  bool get isPlaintextSecret => secretFieldKey != null && secretValue != null;
}

@immutable
class ConfigValidationResult {
  const ConfigValidationResult({
    required this.isValid,
    this.parsed,
    this.diagnostics = const [],
  });

  final bool isValid;
  final Map<String, dynamic>? parsed;
  final List<ConfigDiagnostic> diagnostics;

  bool get hasErrors =>
      diagnostics.any((d) => d.severity == ConfigDiagnosticSeverity.error);
  bool get hasWarnings =>
      diagnostics.any((d) => d.severity == ConfigDiagnosticSeverity.warning);
  int get errorCount => diagnostics
      .where((d) => d.severity == ConfigDiagnosticSeverity.error)
      .length;
}
