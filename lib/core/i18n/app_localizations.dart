import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class AppLocalizations {
  AppLocalizations(this.locale, this._strings);

  final Locale locale;
  final Map<String, String> _strings;

  /// Languages the app ships. Bengali is first-class, not a fallback: the
  /// roadmap's Definition of Done requires both.
  static const supportedLocales = [Locale('en'), Locale('bn')];

  static const List<String> supportedCodes = ['en', 'bn'];

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations) ??
        AppLocalizations(const Locale('en'), _fallbackEn);
  }

  String t(String key) => _strings[key] ?? _fallbackEn[key] ?? key;

  static const Map<String, String> _fallbackEn = {
    'appName': 'DoDroide',
    'navProjects': 'Projects',
    'navWorkspace': 'Workspace',
    'navChat': 'Chat',
    'navFiles': 'Files',
    'navCode': 'Code',
    'navTerminal': 'Terminal',
    'navBrowser': 'Browser',
    'navTasks': 'Tasks',
    'navHistory': 'History',
    'navSettings': 'Settings',
    'navMore': 'More',
    'engineLocal': '127.0.0.1:4096',
    'engineReady': 'Engine ready',
    'engineOffline': 'Engine offline',
    'projectsTitle': 'Projects',
    'newProject': 'New project',
    'openFolder': 'Open folder',
    'cloneGit': 'Clone from Git',
    'searchProjectsHint': 'Filter by name, path, or branch…',
    'filterAll': 'All',
    'filterRecent': 'Recent',
    'filterExternal': 'External',
    'noProjectsTitle': 'No projects yet',
    'noProjectsBody':
        'Create a new project, open a local folder, or clone a Git repository to start coding with DoDroide.',
    'safeModeTitle': 'Safe mode after a crash',
    'safeModeBody':
        'Extensions were paused after an unexpected exit. Unsaved editor files and crash logs are recoverable.',
    'safeModeRestore': 'Restore',
    'darkTheme': 'Dark theme',
    'errorAlertDismiss': 'Dismiss',
    'errorAlertDetails': 'Details',
    'errorAlertRetry': 'Retry',
    'copyDiagnostics': 'Copy diagnostics',
    'diagnosticsCopied': 'Diagnostics copied',
    'lowRamActive': 'Low-RAM profile',
  };

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  static final Map<String, AppLocalizations> _cache = {};

  @override
  bool isSupported(Locale locale) =>
      AppLocalizations.supportedCodes.contains(locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) {
    // Previously this hardcoded 'en' and discarded the requested locale, so
    // selecting any other language silently did nothing.
    final code = AppLocalizations.supportedCodes.contains(locale.languageCode)
        ? locale.languageCode
        : 'en';
    final cached = _cache[code];
    if (cached != null) {
      return SynchronousFuture<AppLocalizations>(cached);
    }
    return _loadAsync(Locale(code), code);
  }

  Future<AppLocalizations> _loadAsync(Locale locale, String code) async {
    try {
      final raw = await rootBundle.loadString('assets/i18n/$code.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final l10n = AppLocalizations(
        locale,
        decoded.map((k, v) => MapEntry(k, v.toString())),
      );
      _cache[code] = l10n;
      return l10n;
    } catch (_) {
      return AppLocalizations(locale, AppLocalizations._fallbackEn);
    }
  }

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

final localeProvider = StateProvider<Locale>((ref) => const Locale('en'));
