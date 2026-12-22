import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/security/secure_key_store.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../../core/widgets/cadence_widgets.dart';
import 'app_lock_controller.dart';

class AppLockScreen extends ConsumerStatefulWidget {
  const AppLockScreen({super.key, this.onUnlocked});

  final VoidCallback? onUnlocked;

  @override
  ConsumerState<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends ConsumerState<AppLockScreen> {
  static const int _pinLength = 4;
  String _entered = '';
  String? _errorText;
  Timer? _countdownTimer;
  late final FlagSecureController _flagSecure;

  @override
  void initState() {
    super.initState();
    _flagSecure = ref.read(flagSecureControllerProvider);
    _flagSecure.setEnabled(true);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final lockState = ref.read(appLockControllerProvider);
      if (lockState.lockoutUntil != null) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _flagSecure.setEnabled(false);
    super.dispose();
  }

  Future<void> _onDigit(String digit) async {
    final lockState = ref.read(appLockControllerProvider);
    if (lockState.isLockedOutAt(DateTime.now())) return;
    if (_entered.length >= _pinLength) return;

    setState(() {
      _entered += digit;
      _errorText = null;
    });

    if (_entered.length == _pinLength) {
      await _submitPin();
    }
  }

  void _onBackspace() {
    if (_entered.isEmpty) return;
    setState(() {
      _entered = _entered.substring(0, _entered.length - 1);
      _errorText = null;
    });
  }

  Future<void> _submitPin() async {
    final ok = await ref
        .read(appLockControllerProvider.notifier)
        .verifyPin(_entered);
    if (!mounted) return;
    if (ok) {
      if (widget.onUnlocked != null) {
        widget.onUnlocked!();
      } else {
        context.go('/projects');
      }
    } else {
      final after = ref.read(appLockControllerProvider);
      final remaining = after.remainingLockoutSeconds(DateTime.now());
      setState(() {
        _entered = '';
        _errorText = remaining > 0
            ? 'Too many attempts. Locked for ${remaining}s.'
            : 'Incorrect PIN (${after.failedAttempts}/${AppLockController.maxFailedAttempts})';
      });
    }
  }

  Future<void> _onBiometric() async {
    final ok = await ref
        .read(appLockControllerProvider.notifier)
        .authenticateBiometric();
    if (!mounted) return;
    if (ok) {
      if (widget.onUnlocked != null) {
        widget.onUnlocked!();
      } else {
        context.go('/projects');
      }
    } else {
      setState(() => _errorText = 'Biometric authentication unavailable.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final lockState = ref.watch(appLockControllerProvider);
    final lockoutSec = lockState.remainingLockoutSeconds(DateTime.now());
    final isLockedOut = lockoutSec > 0;

    final canLeave = !lockState.enabled || !lockState.isLocked;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !canLeave) return;
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/settings');
        }
      },
      child: Scaffold(
        appBar: canLeave
            ? AppBar(
                leading: IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () {
                    if (context.canPop()) {
                      context.pop();
                    } else {
                      context.go('/settings');
                    }
                  },
                ),
                title: const Text('App Lock'),
              )
            : null,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: c.primaryContainer,
                        borderRadius: BorderRadius.circular(
                          CadenceSpacing.radiusMd,
                        ),
                        border: Border.all(color: c.primary),
                      ),
                      child: Icon(
                        Icons.lock_outline,
                        size: 28,
                        color: c.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'App Lock',
                      style: CadenceTypography.headlineMd.copyWith(
                        color: c.onSurface,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Enter your 4-digit PIN to unlock DoDroide',
                      textAlign: TextAlign.center,
                      style: CadenceTypography.bodyMd.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < _pinLength; i++)
                          Container(
                            margin: const EdgeInsets.symmetric(horizontal: 8),
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: i < _entered.length
                                  ? c.primary
                                  : Colors.transparent,
                              border: Border.all(
                                color: i < _entered.length
                                    ? c.primary
                                    : c.outlineVariant,
                                width: 2,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (isLockedOut)
                      CadenceStatusChip(
                        label: 'Locked out (${lockoutSec}s)',
                        icon: Icons.timer_outlined,
                        tone: CadenceChipTone.error,
                      )
                    else if (_errorText != null)
                      Text(
                        _errorText!,
                        textAlign: TextAlign.center,
                        style: CadenceTypography.bodySm.copyWith(
                          color: c.error,
                        ),
                      ),
                    const SizedBox(height: 20),
                    GridView.count(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisCount: 3,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 1.4,
                      children: [
                        for (final d in [
                          '1',
                          '2',
                          '3',
                          '4',
                          '5',
                          '6',
                          '7',
                          '8',
                          '9',
                        ])
                          _PinKey(
                            label: d,
                            onTap: isLockedOut ? null : () => _onDigit(d),
                          ),
                        _PinKey(
                          icon: Icons.fingerprint,
                          tooltip: 'Biometric unlock',
                          onTap: isLockedOut ? null : _onBiometric,
                        ),
                        _PinKey(
                          label: '0',
                          onTap: isLockedOut ? null : () => _onDigit('0'),
                        ),
                        _PinKey(
                          icon: Icons.backspace_outlined,
                          tooltip: 'Backspace',
                          onTap: _entered.isEmpty ? null : _onBackspace,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PinKey extends StatelessWidget {
  const _PinKey({this.label, this.icon, this.tooltip, this.onTap});

  final String? label;
  final IconData? icon;
  final String? tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final child = Center(
      child: label != null
          ? Text(
              label!,
              style: CadenceTypography.headlineMd.copyWith(
                color: onTap == null ? c.onSurfaceVariant : c.onSurface,
              ),
            )
          : Icon(
              icon,
              size: 22,
              color: onTap == null ? c.onSurfaceVariant : c.primary,
            ),
    );
    final btn = Material(
      color: c.surfaceContainer,
      borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(CadenceSpacing.radiusSm),
            border: Border.all(color: c.outlineVariant),
          ),
          child: child,
        ),
      ),
    );
    return tooltip != null ? Tooltip(message: tooltip!, child: btn) : btn;
  }
}
