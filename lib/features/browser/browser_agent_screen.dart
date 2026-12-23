import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import 'browser_controller.dart';
import 'browser_models.dart';
import 'browser_scripts.dart';

class BrowserAgentScreen extends ConsumerStatefulWidget {
  const BrowserAgentScreen({super.key});

  @override
  ConsumerState<BrowserAgentScreen> createState() => _BrowserAgentScreenState();
}

class _BrowserAgentScreenState extends ConsumerState<BrowserAgentScreen> {
  static const String _mobileChromeUa =
      'Mozilla/5.0 (Linux; Android 14; K) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.6778.135 Mobile Safari/537.36';
  static const String _desktopChromeUa =
      'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.6778.135 Safari/537.36';

  final _urlCtrl = TextEditingController(text: 'https://example.com');
  WebViewController? _webCtrl;
  String _phoneTab = 'preview'; // preview | actions | apis
  String _rightTab = 'apis'; // actions | apis
  String? _exportStatus;
  String? _lastLoadedUrl;
  bool _toolsExpanded = false;

  bool get _supportsNativeWebView =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    final current = ref.read(browserControllerProvider).currentUrl;
    if (current.isNotEmpty) {
      _urlCtrl.text = current;
      if (_supportsNativeWebView) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _loadUrlInWebView(current);
        });
      }
    }
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  void _ensureWebView() {
    if (!_supportsNativeWebView || _webCtrl != null) return;
    final state = ref.read(browserControllerProvider);
    late final WebViewController ctrl;
    try {
      ctrl = WebViewController();
    } catch (_) {
      return; // No WebViewPlatform registered (e.g. headless widget tests).
    }
    ctrl
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(state.desktopMode ? _desktopChromeUa : _mobileChromeUa)
      ..addJavaScriptChannel(
        'DoDroideApiChannel',
        onMessageReceived: (msg) {
          if (!mounted) return;
          ref
              .read(browserControllerProvider.notifier)
              .ingestApiJson(msg.message);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (!mounted) return;
            ref.read(browserControllerProvider.notifier).setLoading(true);
          },
          onUrlChange: (change) {
            final url = change.url;
            if (url != null && url.isNotEmpty && mounted) {
              if (_urlCtrl.text != url) {
                _urlCtrl.text = url;
              }
              ref.read(browserControllerProvider.notifier).syncPageUrl(url);
            }
          },
          onPageFinished: (url) async {
            if (!mounted) return;
            final notifier = ref.read(browserControllerProvider.notifier);
            notifier.setLoading(false);
            notifier.syncPageUrl(url);
            if (_urlCtrl.text != url) {
              _urlCtrl.text = url;
            }
            if (notifier.shouldInjectApiCapture(url)) {
              await _webCtrl?.runJavaScript(BrowserScripts.apiInterceptorJs);
            }
            if (!mounted) return;
            if (ref.read(browserControllerProvider).lightMode) {
              await _webCtrl?.runJavaScript(BrowserScripts.lightModeCssJs);
            }
          },
          onNavigationRequest: (req) {
            if (!mounted) return NavigationDecision.navigate;
            if (!ref
                .read(browserControllerProvider.notifier)
                .isUrlAllowed(req.url)) {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onWebResourceError: (_) {
            if (!mounted) return;
            ref.read(browserControllerProvider.notifier).setLoading(false);
          },
        ),
      );

    final platformCtrl = ctrl.platform;
    if (platformCtrl is AndroidWebViewController) {
      platformCtrl.setMediaPlaybackRequiresUserGesture(false);
      final cookieManager = AndroidWebViewCookieManager(
        const PlatformWebViewCookieManagerCreationParams(),
      );
      cookieManager.setAcceptThirdPartyCookies(platformCtrl, true);
    }

    _webCtrl = ctrl;
  }

  void _loadUrlInWebView(String url) {
    if (!_supportsNativeWebView) return;
    _ensureWebView();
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
      _ensureWebView();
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

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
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
      if (next.desktopMode != prev?.desktopMode && _webCtrl != null) {
        _webCtrl!.setUserAgent(
          next.desktopMode ? _desktopChromeUa : _mobileChromeUa,
        );
        _webCtrl!.reload();
      }
    });

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBackPressed();
      },
      child: Column(
        children: [
          // Compact Chrome-style top bar (keeps ~85% of screen for the webpage on phone)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              color: c.surfaceContainerLow,
              border: Border(bottom: BorderSide(color: c.outlineVariant)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: _webCtrl == null
                          ? null
                          : () async {
                              if (await _webCtrl!.canGoBack()) {
                                await _webCtrl!.goBack();
                              }
                            },
                      icon: Icon(
                        Icons.arrow_back,
                        size: 18,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Reload',
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: _webCtrl == null
                          ? null
                          : () => _webCtrl!.reload(),
                      icon: Icon(
                        Icons.refresh,
                        size: 18,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _urlCtrl,
                        onSubmitted: (_) => _navigate(),
                        style: CadenceTypography.monoSm.copyWith(
                          color: c.onSurface,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'https://example.com',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Go',
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: _navigate,
                      icon: Icon(
                        Icons.arrow_forward,
                        size: 20,
                        color: c.primary,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Browser tools',
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: () =>
                          setState(() => _toolsExpanded = !_toolsExpanded),
                      icon: Icon(
                        _toolsExpanded ? Icons.expand_less : Icons.tune,
                        size: 20,
                        color: _toolsExpanded ? c.primary : c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                if (isTablet || _toolsExpanded) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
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
                      ChoiceChip(
                        label: Text(
                          state.isTakeOver ? 'Hand back' : 'Take over',
                        ),
                        selected: state.isTakeOver,
                        onSelected: (_) => ref
                            .read(browserControllerProvider.notifier)
                            .toggleTakeOver(),
                      ),
                      ActionChip(
                        label: Text(state.isPaused ? 'Resume' : 'Pause'),
                        onPressed: () => ref
                            .read(browserControllerProvider.notifier)
                            .togglePause(),
                      ),
                      ActionChip(
                        label: const Text('Stop'),
                        onPressed: () => ref
                            .read(browserControllerProvider.notifier)
                            .stopSession(),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          // Amber Approval Card (shown before form submit / login)
          if (state.pendingApproval != null)
            Padding(
              padding: const EdgeInsets.all(10),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.warningContainer,
                  borderRadius: BorderRadius.circular(CadenceSpacing.radiusMd),
                  border: Border.all(color: c.warning),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Approval required before ${state.pendingApproval!.kind.name}',
                      style: CadenceTypography.titleMd.copyWith(
                        color: c.onWarningContainer,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      state.pendingApproval!.summary,
                      style: CadenceTypography.monoSm.copyWith(
                        color: c.onWarningContainer,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Password fields are masked in UI, logs, and recordings.',
                      style: CadenceTypography.bodySm.copyWith(
                        color: c.onWarningContainer,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        CadenceButton(
                          label: 'Deny',
                          variant: CadenceButtonVariant.destructive,
                          onPressed: () => ref
                              .read(browserControllerProvider.notifier)
                              .resolveApproval(false),
                        ),
                        const SizedBox(width: 8),
                        CadenceButton(
                          label: 'Approve',
                          icon: Icons.check,
                          onPressed: () => ref
                              .read(browserControllerProvider.notifier)
                              .resolveApproval(true),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

          // Phone pane switcher (shown when Tools drawer is expanded)
          if (!isTablet && _toolsExpanded)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                border: Border(bottom: BorderSide(color: c.outlineVariant)),
              ),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _TabBtn(
                    label: 'Preview',
                    selected: _phoneTab == 'preview',
                    onTap: () => setState(() => _phoneTab = 'preview'),
                  ),
                  _TabBtn(
                    label: 'Actions (${state.actions.length})',
                    selected: _phoneTab == 'actions',
                    onTap: () => setState(() => _phoneTab = 'actions'),
                  ),
                  _TabBtn(
                    label: 'APIs (${state.capturedApis.length})',
                    selected: _phoneTab == 'apis',
                    onTap: () => setState(() => _phoneTab = 'apis'),
                  ),
                ],
              ),
            ),

          // Ensure body shows live preview when Tools drawer is collapsed on phone
          Expanded(
            child: isTablet
                ? Row(
                    children: [
                      Expanded(flex: 3, child: _buildPreviewPane(state)),
                      Container(width: 1, color: c.outlineVariant),
                      Expanded(
                        flex: 2,
                        child: Column(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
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
                : switch (_phoneTab) {
                    'actions' => _buildActionsPanel(state),
                    'apis' => _buildApisPanel(state),
                    _ => _buildPreviewPane(state),
                  },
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
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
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
          padding: const EdgeInsets.all(8),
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
                  style: CadenceTypography.monoSm.copyWith(color: c.success),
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
                  padding: const EdgeInsets.all(8),
                  itemCount: state.capturedApis.length,
                  itemBuilder: (context, idx) {
                    final api = state.capturedApis[idx];
                    final ok = api.status >= 200 && api.status < 300;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: c.surfaceContainer,
                        borderRadius: BorderRadius.circular(
                          CadenceSpacing.radiusSm,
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
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
      child: Container(
        constraints: const BoxConstraints(minHeight: 34),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? c.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(CadenceSpacing.radiusXs),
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
