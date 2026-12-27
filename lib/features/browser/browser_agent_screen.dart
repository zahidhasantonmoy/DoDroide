import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import 'browser_controller.dart';
import 'browser_engine.dart';
import 'browser_models.dart';

class BrowserAgentScreen extends ConsumerStatefulWidget {
  const BrowserAgentScreen({super.key});

  @override
  ConsumerState<BrowserAgentScreen> createState() => _BrowserAgentScreenState();
}

class _BrowserAgentScreenState extends ConsumerState<BrowserAgentScreen> {
  final _urlCtrl = TextEditingController(text: 'https://example.com');
  String _rightTab = 'apis'; // actions | apis
  String? _exportStatus;
  String? _lastLoadedUrl;
  bool _actionLogExpanded = false;
  bool _toolsExpanded = false;

  bool get _supportsNativeWebView =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  WebViewController? get _webCtrl => _supportsNativeWebView
      ? ref.read(browserEngineProvider).controller
      : null;

  @override
  void initState() {
    super.initState();
    final current = ref.read(browserControllerProvider).currentUrl;
    if (current.isNotEmpty) {
      _urlCtrl.text = current;
      _lastLoadedUrl = current;
    }
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  void _loadUrlInWebView(String url) {
    if (!_supportsNativeWebView) return;
    if (_lastLoadedUrl == url) return;
    _lastLoadedUrl = url;
    _webCtrl?.loadRequest(Uri.parse(url));
  }

  void _navigate() {
    final raw = _urlCtrl.text.trim();
    if (raw.isEmpty) return;
    final notifier = ref.read(browserControllerProvider.notifier);
    notifier.openUrl(raw);
    if (_supportsNativeWebView) {
      final url = notifier.normalizeUrl(raw);
      _lastLoadedUrl = url;
      _webCtrl?.loadRequest(Uri.parse(url));
    }
  }

  Future<void> _handleBackPressed() async {
    if (_webCtrl != null && await _webCtrl!.canGoBack()) {
      await _webCtrl!.goBack();
      return;
    }
    if (!mounted) return;
    final isTablet = MediaQuery.sizeOf(context).width >= 600;
    context.go(isTablet ? '/projects' : '/more');
  }

  void _openCapturedApisSheet(BrowserState state) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
        child: BottomSheetShell(
          title: 'Captured APIs (${state.capturedApis.length})',
          maxHeightFactor: 0.75,
          onClose: () => Navigator.of(ctx).pop(),
          child: SizedBox(
            height: 360,
            child: _buildApisPanel(state),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(browserControllerProvider);
    final isTablet = MediaQuery.sizeOf(context).width >= 760;

    ref.listen<BrowserState>(browserControllerProvider, (prev, next) {
      if (next.currentUrl.isNotEmpty && next.currentUrl != prev?.currentUrl) {
        if (_urlCtrl.text != next.currentUrl) {
          _urlCtrl.text = next.currentUrl;
        }
        if (next.webViewSpawned && _supportsNativeWebView) {
          _loadUrlInWebView(next.currentUrl);
        }
      }
      if (next.desktopMode != prev?.desktopMode && _supportsNativeWebView) {
        ref.read(browserEngineProvider).applyDesktopMode(next.desktopMode);
      }
    });

    final (statusLabel, statusTone) = state.pendingApproval != null
        ? ('Waiting', CadenceChipTone.warning)
        : (state.webViewSpawned && !state.isPaused)
        ? ('Browsing', CadenceChipTone.success)
        : ('Ready', CadenceChipTone.neutral);

    final isHttps = _urlCtrl.text.trim().toLowerCase().startsWith('https://');

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBackPressed();
      },
      child: Column(
        children: [
          // Stitch Compact Pill URL Bar + Lock + Reload + Agent Status Chip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              border: Border(bottom: BorderSide(color: c.outlineVariant)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 38,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: c.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(
                            CadenceSpacing.radiusFull,
                          ),
                          border: Border.all(color: c.outlineVariant),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isHttps ? Icons.lock : Icons.public,
                              size: 14,
                              color: isHttps
                                  ? c.onSuccessContainer
                                  : c.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextField(
                                controller: _urlCtrl,
                                onSubmitted: (_) => _navigate(),
                                style: CadenceTypography.monoSm.copyWith(
                                  color: c.onSurface,
                                ),
                                decoration: const InputDecoration(
                                  hintText: 'https://example.com',
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  filled: false,
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            ),
                            InkWell(
                              onTap: _webCtrl == null
                                  ? _navigate
                                  : () => _webCtrl!.reload(),
                              borderRadius: BorderRadius.circular(
                                CadenceSpacing.radiusFull,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(
                                  Icons.refresh,
                                  size: 16,
                                  color: c.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    CadenceStatusChip(
                      label: statusLabel,
                      showDot: true,
                      tone: statusTone,
                    ),
                  ],
                ),
                if (isTablet || _toolsExpanded) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      FilterChip(
                        label: const Text('Light mode'),
                        selected: state.lightMode,
                        onSelected: (_) => ref
                            .read(browserControllerProvider.notifier)
                            .toggleLightMode(),
                      ),
                      FilterChip(
                        label: const Text('API capture'),
                        selected: state.apiCaptureEnabled,
                        onSelected: (_) => ref
                            .read(browserControllerProvider.notifier)
                            .toggleApiCapture(),
                      ),
                      FilterChip(
                        label: const Text('Desktop site'),
                        selected: state.desktopMode,
                        onSelected: (_) => ref
                            .read(browserControllerProvider.notifier)
                            .toggleDesktopMode(),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          // Live agent activity: what the AI is doing in the page, right now.
          // The matching visual is the highlight the engine draws on the
          // element itself before it acts.
          if (state.agentActivity != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 7,
              ),
              decoration: BoxDecoration(
                color: c.primary.withValues(alpha: 0.13),
                border: Border(bottom: BorderSide(color: c.primary)),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(c.primary),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      state.agentActivity!,
                      overflow: TextOverflow.ellipsis,
                      style: CadenceTypography.bodySm.copyWith(
                        color: c.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (!state.isTakeOver)
                    TextButton(
                      onPressed: () => ref
                          .read(browserControllerProvider.notifier)
                          .toggleTakeOver(),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 32),
                      ),
                      child: Text(
                        l10n.t('browserTakeOver'),
                        style: CadenceTypography.bodySm.copyWith(
                          color: c.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
            ),

          // Main Area (~70%): Preview + Floating Amber Approval Card
          Expanded(
            child: isTablet
                ? Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: _buildPreviewWithApproval(state),
                      ),
                      Container(width: 1, color: c.outlineVariant),
                      Expanded(
                        flex: 2,
                        child: Column(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: c.surfaceContainerLow,
                                border: Border(
                                  bottom: BorderSide(color: c.outlineVariant),
                                ),
                              ),
                              child: Row(
                                children: [
                                  _TabBtn(
                                    label:
                                        'APIs (${state.capturedApis.length})',
                                    selected: _rightTab == 'apis',
                                    onTap: () =>
                                        setState(() => _rightTab = 'apis'),
                                  ),
                                  const SizedBox(width: 6),
                                  _TabBtn(
                                    label: 'Actions (${state.actions.length})',
                                    selected: _rightTab == 'actions',
                                    onTap: () =>
                                        setState(() => _rightTab = 'actions'),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              child: _rightTab == 'apis'
                                  ? _buildApisPanel(state)
                                  : _buildActionsPanel(state),
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                : _buildPreviewWithApproval(state),
          ),

          // Collapsible Action Log Strip / Drawer (phone)
          if (!isTablet)
            Container(
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                border: Border(top: BorderSide(color: c.outlineVariant)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: () => setState(
                      () => _actionLogExpanded = !_actionLogExpanded,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.keyboard_outlined,
                            size: 16,
                            color: c.onModeAskContainer,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              state.actions.isNotEmpty
                                  ? '${state.actions.last.kind.name} ${state.actions.last.target}'
                                  : 'No browser actions recorded yet',
                              style: CadenceTypography.monoSm.copyWith(
                                color: c.onSurface,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Icon(
                            _actionLogExpanded
                                ? Icons.expand_more
                                : Icons.expand_less,
                            size: 20,
                            color: c.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_actionLogExpanded)
                    Container(
                      height: 160,
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(color: c.outlineVariant),
                        ),
                      ),
                      child: _buildActionsPanel(state),
                    ),
                ],
              ),
            ),

          // Fixed 5-Item Browser Control Bar (Stitch Spec)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              border: Border(top: BorderSide(color: c.outlineVariant)),
            ),
            child: Row(
              children: [
                _BrowserBarItem(
                  icon: state.isPaused ? Icons.play_arrow : Icons.pause,
                  label: state.isPaused ? 'Resume' : 'Pause',
                  onTap: () => ref
                      .read(browserControllerProvider.notifier)
                      .togglePause(),
                ),
                _BrowserBarItem(
                  icon: Icons.touch_app_outlined,
                  label: state.isTakeOver ? 'Hand back' : 'Take over',
                  selected: state.isTakeOver,
                  onTap: () => ref
                      .read(browserControllerProvider.notifier)
                      .toggleTakeOver(),
                ),
                _BrowserBarItem(
                  icon: Icons.bolt,
                  label: 'Tools',
                  selected: _toolsExpanded,
                  onTap: () =>
                      setState(() => _toolsExpanded = !_toolsExpanded),
                ),
                _BrowserBarItem(
                  icon: Icons.http,
                  label: 'Captured',
                  badgeCount: state.capturedApis.length,
                  onTap: () => _openCapturedApisSheet(state),
                ),
                _BrowserBarItem(
                  icon: Icons.stop_circle_outlined,
                  label: 'Stop',
                  isDanger: true,
                  onTap: () => ref
                      .read(browserControllerProvider.notifier)
                      .stopSession(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewWithApproval(BrowserState state) {
    final c = context.cadence;
    return Container(
      color: c.surfaceContainerLowest,
      child: Stack(
        children: [
          Positioned.fill(child: _buildPreviewPane(state)),
          if (state.pendingApproval != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 10,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: c.warningContainer,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                  border: Border.all(color: c.warning),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.verified_user_outlined,
                          size: 20,
                          color: c.onWarningContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Approval required before ${state.pendingApproval!.kind.name}',
                                style: CadenceTypography.titleSm.copyWith(
                                  color: c.onWarningContainer,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Password fields are masked',
                                style: CadenceTypography.bodySm.copyWith(
                                  color: c.onWarningContainer,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: CadenceButton(
                            label: 'Deny',
                            variant: CadenceButtonVariant.secondary,
                            onPressed: () => ref
                                .read(browserControllerProvider.notifier)
                                .resolveApproval(false),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: CadenceButton(
                            label: 'Approve',
                            icon: Icons.check,
                            onPressed: () => ref
                                .read(browserControllerProvider.notifier)
                                .resolveApproval(true),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPreviewPane(BrowserState state) {
    if (state.rendererCrashed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: CadenceStateCard(
            title: 'WebView process restarted',
            description:
                'The browser renderer crashed safely without closing DoDroide.',
            badgeLabel: 'Recovered',
            badgeTone: CadenceChipTone.warning,
            icon: Icons.refresh,
            actions: [
              CadenceButton(
                label: 'Reload',
                icon: Icons.refresh,
                onPressed: _navigate,
              ),
            ],
          ),
        ),
      );
    }

    if (!state.webViewSpawned || !_supportsNativeWebView || _webCtrl == null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: CadenceStateCard(
              title: 'Browser agent ready (Lazy WebView)',
              description:
                  'WebView stays unloaded until you open a URL to save RAM. Password fields are masked; submit & login require approval.',
              badgeLabel: state.lightMode ? 'Light mode ON' : 'Standard',
              badgeTone: CadenceChipTone.primary,
              icon: Icons.public,
              actions: [
                CadenceButton(
                  label: 'Open URL',
                  icon: Icons.open_in_browser,
                  onPressed: _navigate,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return RepaintBoundary(child: WebViewWidget(controller: _webCtrl!));
  }

  Widget _buildActionsPanel(BrowserState state) {
    final c = context.cadence;
    if (state.actions.isEmpty) {
      return Center(
        child: Text(
          'No browser actions recorded yet.',
          style: CadenceTypography.bodySm.copyWith(color: c.onSurfaceVariant),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(10),
      itemCount: state.actions.length,
      itemBuilder: (context, idx) {
        final step = state.actions[idx];
        return Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
            border: Border.all(color: c.outlineVariant),
          ),
          child: Row(
            children: [
              CadenceStatusChip(
                label: step.kind.name,
                tone: CadenceChipTone.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      step.target,
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (step.displayValue.isNotEmpty)
                      Text(
                        step.displayValue,
                        style: CadenceTypography.monoSm.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildApisPanel(BrowserState state) {
    final c = context.cadence;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              CadenceButton(
                label: 'Save api-doc.json',
                icon: Icons.save_outlined,
                onPressed: state.capturedApis.isEmpty
                    ? null
                    : () async {
                        final path = await ref
                            .read(browserControllerProvider.notifier)
                            .exportCapturedApisToProject();
                        if (mounted) {
                          setState(
                            () => _exportStatus = path != null
                                ? 'Saved: $path'
                                : 'Export failed',
                          );
                        }
                      },
              ),
              CadenceButton(
                label: 'Clear',
                variant: CadenceButtonVariant.secondary,
                onPressed: state.capturedApis.isEmpty
                    ? null
                    : () => ref
                          .read(browserControllerProvider.notifier)
                          .clearCapturedApis(),
              ),
              if (_exportStatus != null)
                Text(
                  _exportStatus!,
                  style: CadenceTypography.monoSm.copyWith(
                    color: c.onSuccessContainer,
                  ),
                ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: state.capturedApis.isEmpty
              ? Center(
                  child: Text(
                    'Browse a site to capture XHR/fetch API endpoints.',
                    style: CadenceTypography.bodySm.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(10),
                  itemCount: state.capturedApis.length,
                  itemBuilder: (context, idx) {
                    final api = state.capturedApis[idx];
                    final ok = api.status >= 200 && api.status < 300;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: c.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(
                          CadenceSpacing.radiusMd,
                        ),
                        border: Border.all(color: c.outlineVariant),
                      ),
                      child: Row(
                        children: [
                          CadenceStatusChip(
                            label: '${api.method} ${api.status}',
                            tone: ok
                                ? CadenceChipTone.success
                                : CadenceChipTone.warning,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              api.url,
                              style: CadenceTypography.monoSm.copyWith(
                                color: c.onSurface,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _BrowserBarItem extends StatelessWidget {
  const _BrowserBarItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.isDanger = false,
    this.badgeCount = 0,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;
  final bool isDanger;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final fg = isDanger
        ? c.onErrorContainer
        : (selected ? c.onPrimaryContainer : c.onSurfaceVariant);

    return Expanded(
      child: Material(
        color: selected ? c.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 19, color: fg),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      style: CadenceTypography.labelSm.copyWith(
                        fontSize: 10.5,
                        color: fg,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
                if (badgeCount > 0)
                  Positioned(
                    top: -2,
                    right: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: c.accent,
                        borderRadius: BorderRadius.circular(
                          CadenceSpacing.radiusFull,
                        ),
                      ),
                      child: Text(
                        '$badgeCount',
                        style: CadenceTypography.labelSm.copyWith(
                          fontSize: 9.5,
                          color: c.onAccent,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabBtn extends StatelessWidget {
  const _TabBtn({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
      child: Container(
        constraints: const BoxConstraints(minHeight: 32),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? c.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusDefault),
          border: Border.all(color: selected ? c.primary : c.outlineVariant),
        ),
        child: Text(
          label,
          style: CadenceTypography.labelSm.copyWith(
            color: selected ? c.onPrimaryContainer : c.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
