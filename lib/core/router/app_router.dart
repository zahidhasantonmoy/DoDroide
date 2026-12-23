import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../features/browser/browser_agent_screen.dart';
import '../../features/chat/chat_screen.dart';
import '../../features/config/config_editor_screen.dart';
import '../../features/github/github_screen.dart';
import '../../features/ide/command_palette.dart';
import '../../features/ide/diff_review_screen.dart';
import '../../features/ide/ide_workspace_screen.dart';
import '../../features/more/more_screen.dart';
import '../../features/plan/plan_screen.dart';
import '../../features/projects/projects_home_screen.dart';
import '../../features/settings/general_settings_screen.dart';
import '../../features/settings/models_keys_screen.dart';
import '../../features/settings/permissions_settings_screen.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/setup/app_lock_screen.dart';
import '../../features/setup/health_check_screen.dart';
import '../../features/setup/setup_wizard_screen.dart';
import '../../features/storage/storage_status_screen.dart';
import '../../features/tasks/tasks_backbone_screen.dart';
import '../../features/terminal/terminal_screen.dart';
import '../../engine/engine_controller.dart';
import '../errors/app_error.dart';
import '../errors/error_alert_center.dart';
import '../i18n/app_localizations.dart';
import '../performance/low_ram_profile.dart';
import '../theme/cadence_theme.dart';
import '../theme/cadence_typography.dart';
import '../widgets/cadence_widgets.dart';

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/projects',
    routes: [
      GoRoute(
        path: '/setup',
        builder: (context, state) => const SetupWizardScreen(),
      ),
      GoRoute(
        path: '/lock',
        builder: (context, state) => const AppLockScreen(),
      ),
      ShellRoute(
        builder: (context, state, child) =>
            AdaptiveShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(
            path: '/projects',
            builder: (context, state) => const ProjectsHomeScreen(),
          ),
          GoRoute(
            path: '/storage',
            builder: (context, state) => const StorageStatusScreen(),
          ),
          GoRoute(
            path: '/workspace',
            builder: (context, state) => const IdeWorkspaceScreen(),
          ),
          GoRoute(
            path: '/diff',
            builder: (context, state) => const DiffReviewScreen(),
          ),
          GoRoute(
            path: '/chat',
            builder: (context, state) => const ChatScreen(),
          ),
          GoRoute(
            path: '/terminal',
            builder: (context, state) => const TerminalScreen(),
          ),
          GoRoute(
            path: '/browser',
            builder: (context, state) => const BrowserAgentScreen(),
          ),
          GoRoute(
            path: '/github',
            builder: (context, state) => const GitHubScreen(),
          ),
          GoRoute(
            path: '/plan',
            builder: (context, state) => const PlanScreen(),
          ),
          GoRoute(
            path: '/tasks',
            builder: (context, state) => const TasksBackboneScreen(),
          ),
          GoRoute(
            path: '/settings',
            builder: (context, state) => const SettingsScreen(),
          ),
          GoRoute(
            path: '/settings/config-editor',
            builder: (context, state) => const ConfigEditorScreen(),
          ),
          GoRoute(
            path: '/settings/models',
            builder: (context, state) => const ModelsKeysScreen(),
          ),
          GoRoute(
            path: '/settings/permissions',
            builder: (context, state) => const PermissionsSettingsScreen(),
          ),
          GoRoute(
            path: '/settings/health',
            builder: (context, state) => const HealthCheckScreen(),
          ),
          GoRoute(
            path: '/settings/general',
            builder: (context, state) => const GeneralSettingsScreen(),
          ),
          GoRoute(
            path: '/more',
            builder: (context, state) => const MoreScreen(),
          ),
        ],
      ),
    ],
  );
});

class AdaptiveShell extends ConsumerStatefulWidget {
  const AdaptiveShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  static const double tabletBreakpoint = 600;

  /// Resolves the logical parent route for Android system Back when no pushed
  /// route exists on the GoRouter stack. Returns `null` at the root `/projects`.
  static String? resolveParentRoute(String location, {required bool isTablet}) {
    if (location == '/projects') return null;
    if (location.startsWith('/settings/')) return '/settings';
    if (location == '/diff') return '/workspace';
    if (!isTablet &&
        (location == '/settings' ||
            location == '/tasks' ||
            location == '/storage' ||
            location == '/github' ||
            location == '/plan')) {
      return '/more';
    }
    return '/projects';
  }

  @override
  ConsumerState<AdaptiveShell> createState() => _AdaptiveShellState();
}

class _AdaptiveShellState extends ConsumerState<AdaptiveShell> {
  DateTime? _lastBackPress;

  void _handleSystemBack(bool isTablet) {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
      return;
    }

    final parent = AdaptiveShell.resolveParentRoute(
      widget.location,
      isTablet: isTablet,
    );
    if (parent != null) {
      context.go(parent);
      return;
    }

    final now = DateTime.now();
    if (_lastBackPress != null &&
        now.difference(_lastBackPress!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPress = now;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('Press back again to exit DoDroide'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTablet =
        MediaQuery.sizeOf(context).width >= AdaptiveShell.tabletBreakpoint;
    final activeFatalError = ref.watch(
      errorAlertCenterProvider.select((s) => s.activeFatalAlert),
    );

    ref.listen<AppError?>(
      errorAlertCenterProvider.select((s) => s.activeToast),
      (prev, next) {
        if (next == null || next.id == prev?.id) return;
        if (!mounted) return;
        final messenger = ScaffoldMessenger.maybeOf(context);
        if (messenger == null) return;
        final c = context.cadence;
        final isError =
            next.severity == ErrorSeverity.error ||
            next.severity == ErrorSeverity.critical;
        final retryAction = next.actions.isNotEmpty ? next.actions.first : null;
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              backgroundColor: isError
                  ? c.errorContainer
                  : c.surfaceContainerHigh,
              duration: Duration(seconds: retryAction != null ? 6 : 4),
              content: Text(
                '${next.title}: ${next.message}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: CadenceTypography.bodySm.copyWith(
                  color: isError ? c.onErrorContainer : c.onSurface,
                ),
              ),
              action: retryAction != null
                  ? SnackBarAction(
                      label: retryAction.label,
                      textColor: isError ? c.error : c.primary,
                      onPressed: retryAction.onTap,
                    )
                  : SnackBarAction(
                      label: 'Dismiss',
                      textColor: isError ? c.onErrorContainer : c.primary,
                      onPressed: () {
                        messenger.hideCurrentSnackBar();
                        if (mounted) {
                          ref
                              .read(errorAlertCenterProvider.notifier)
                              .dismissToast();
                        }
                      },
                    ),
            ),
          );
        ref.read(errorAlertCenterProvider.notifier).dismissToast();
      },
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleSystemBack(isTablet);
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
              CommandPaletteDialog.show(context),
          const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
              CommandPaletteDialog.show(context),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            body: SafeArea(
              child: Column(
                children: [
                  _TopBar(isTablet: isTablet),
                  if (activeFatalError != null)
                    ErrorAlertBanner(
                      error: activeFatalError,
                      onDismiss: () => ref
                          .read(errorAlertCenterProvider.notifier)
                          .dismissActive(),
                    ),
                  Expanded(
                    child: isTablet
                        ? Row(
                            children: [
                              _TabletRail(location: widget.location),
                              Expanded(child: widget.child),
                            ],
                          )
                        : widget.child,
                  ),
                ],
              ),
            ),
            bottomNavigationBar: isTablet
                ? null
                : _PhoneBottomNav(location: widget.location),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends ConsumerWidget {
  const _TopBar({required this.isTablet});

  final bool isTablet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final isLowRam = ref.watch(deviceProfileProvider.select((p) => p.isLowRam));
    final themeMode = ref.watch(themeModeProvider);
    final engineAsync = ref.watch(engineControllerProvider);
    final engineState = engineAsync.valueOrNull;
    final (chipLabel, chipTone, chipTarget) = switch (engineState?.health) {
      EngineHealth.healthy => (
        isTablet ? 'Engine · :${engineState!.port}' : 'Engine',
        CadenceChipTone.success,
        '/tasks',
      ),
      EngineHealth.starting || EngineHealth.restarting => (
        'Starting…',
        CadenceChipTone.warning,
        '/settings/health',
      ),
      EngineHealth.offline => (
        'Engine off',
        CadenceChipTone.error,
        '/settings/health',
      ),
      null =>
        engineAsync.hasError
            ? ('Engine off', CadenceChipTone.error, '/settings/health')
            : ('Starting…', CadenceChipTone.warning, '/settings/health'),
    };

    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: c.outlineVariant, width: 1)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: c.primaryContainer,
              borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
              border: Border.all(color: c.primary),
            ),
            child: Icon(Icons.terminal, size: 18, color: c.onPrimaryContainer),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    l10n.t('appName'),
                    style: CadenceTypography.titleLg.copyWith(
                      color: c.onSurface,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (isLowRam && isTablet) ...[
                  const SizedBox(width: 8),
                  CadenceStatusChip(
                    label: l10n.t('lowRamActive'),
                    tone: CadenceChipTone.primary,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Command Palette (Ctrl+K)',
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onPressed: () => CommandPaletteDialog.show(context),
            icon: Icon(Icons.search, size: 20, color: c.onSurfaceVariant),
          ),
          GestureDetector(
            onTap: () => context.go(chipTarget),
            onLongPress: () => context.go('/settings/health'),
            child: CadenceStatusChip(
              label: chipLabel,
              icon: Icons.circle,
              tone: chipTone,
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: l10n.t('darkTheme'),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () {
              ref
                  .read(themeModeProvider.notifier)
                  .state = themeMode == ThemeMode.dark
                  ? ThemeMode.light
                  : ThemeMode.dark;
            },
            icon: Icon(
              themeMode == ThemeMode.dark
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
              size: 20,
              color: c.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _TabletRail extends StatelessWidget {
  const _TabletRail({required this.location});

  final String location;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);

    final items = [
      ('/projects', Icons.folder_outlined, l10n.t('navProjects')),
      ('/workspace', Icons.code, l10n.t('navWorkspace')),
      ('/chat', Icons.smart_toy_outlined, l10n.t('navChat')),
      ('/terminal', Icons.terminal, l10n.t('navTerminal')),
      ('/browser', Icons.public, l10n.t('navBrowser')),
      ('/github', Icons.account_tree_outlined, 'GitHub'),
      ('/tasks', Icons.schedule, l10n.t('navTasks')),
      ('/settings', Icons.settings_outlined, l10n.t('navSettings')),
    ];

    return Container(
      width: 220,
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        border: Border(right: BorderSide(color: c.outlineVariant, width: 1)),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            for (final (route, icon, label) in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: _RailItem(
                  icon: icon,
                  label: label,
                  selected:
                      location == route ||
                      (route == '/settings' &&
                          location.startsWith('/settings/')) ||
                      (route == '/workspace' && location == '/diff'),
                  onTap: () => context.go(route),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return Material(
      color: selected ? c.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: CadenceSpacing.touchTarget,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
            border: Border.all(
              color: selected ? c.primary : Colors.transparent,
              width: 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? c.onPrimaryContainer : c.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: CadenceTypography.labelLg.copyWith(
                    color: selected ? c.onPrimaryContainer : c.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhoneBottomNav extends StatelessWidget {
  const _PhoneBottomNav({required this.location});

  final String location;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final isVeryNarrow = MediaQuery.sizeOf(context).width < 360;

    final routes = isVeryNarrow
        ? const ['/projects', '/chat', '/workspace', '/browser', '/more']
        : const [
            '/projects',
            '/chat',
            '/workspace',
            '/terminal',
            '/browser',
            '/more',
          ];

    int currentIndex;
    if (isVeryNarrow) {
      if (location == '/projects') {
        currentIndex = 0;
      } else if (location == '/chat') {
        currentIndex = 1;
      } else if (location == '/workspace' ||
          location == '/diff' ||
          location == '/terminal') {
        currentIndex = 2;
      } else if (location == '/browser') {
        currentIndex = 3;
      } else {
        currentIndex = 4;
      }
    } else {
      if (location == '/projects') {
        currentIndex = 0;
      } else if (location == '/chat') {
        currentIndex = 1;
      } else if (location == '/workspace' || location == '/diff') {
        currentIndex = 2;
      } else if (location == '/terminal') {
        currentIndex = 3;
      } else if (location == '/browser') {
        currentIndex = 4;
      } else {
        currentIndex = 5;
      }
    }

    final destinations = isVeryNarrow
        ? [
            NavigationDestination(
              icon: const Icon(Icons.folder_outlined, size: 20),
              label: l10n.t('navProjects'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.smart_toy_outlined, size: 20),
              label: l10n.t('navChat'),
            ),
            const NavigationDestination(
              icon: Icon(Icons.developer_mode, size: 20),
              label: 'Work',
            ),
            NavigationDestination(
              icon: const Icon(Icons.public, size: 20),
              label: l10n.t('navBrowser'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.more_horiz, size: 20),
              label: l10n.t('navMore'),
            ),
          ]
        : [
            NavigationDestination(
              icon: const Icon(Icons.folder_outlined, size: 20),
              label: l10n.t('navProjects'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.smart_toy_outlined, size: 20),
              label: l10n.t('navChat'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.code, size: 20),
              label: l10n.t('navCode'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.terminal, size: 20),
              label: l10n.t('navTerminal'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.public, size: 20),
              label: l10n.t('navBrowser'),
            ),
            NavigationDestination(
              icon: const Icon(Icons.more_horiz, size: 20),
              label: l10n.t('navMore'),
            ),
          ];

    return Container(
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        border: Border(top: BorderSide(color: c.outlineVariant, width: 1)),
      ),
      child: NavigationBarTheme(
        data: NavigationBarThemeData(
          height: 62,
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return CadenceTypography.labelSm.copyWith(
              fontSize: 10.5,
              color: selected ? c.onSurface : c.onSurfaceVariant,
            );
          }),
        ),
        child: NavigationBar(
          backgroundColor: c.surfaceContainerLow,
          elevation: 0,
          indicatorColor: c.primaryContainer,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          selectedIndex: currentIndex,
          onDestinationSelected: (idx) => context.go(routes[idx]),
          destinations: destinations,
        ),
      ),
    );
  }
}
