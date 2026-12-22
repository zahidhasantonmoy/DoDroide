import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app_error.dart';

@immutable
class ErrorAlertState {
  const ErrorAlertState({this.activeAlert, this.history = const []});

  final AppError? activeAlert;
  final List<AppError> history;

  ErrorAlertState copyWith({
    AppError? activeAlert,
    bool clearActive = false,
    List<AppError>? history,
  }) {
    return ErrorAlertState(
      activeAlert: clearActive ? null : (activeAlert ?? this.activeAlert),
      history: history ?? this.history,
    );
  }
}

/// Centralized Error Alert Center: zero silent failures.
/// Keeps a bounded history (max 100 entries) and surfaces active alerts with recovery actions.
class ErrorAlertCenter extends Notifier<ErrorAlertState> {
  static const int _maxHistory = 100;
  int _counter = 0;

  @override
  ErrorAlertState build() => const ErrorAlertState();

  void report({
    required ErrorCategory category,
    required ErrorSeverity severity,
    required String title,
    required String message,
    String? code,
    String? technicalDetails,
    List<ErrorRecoveryAction> actions = const [],
    bool dismissible = true,
  }) {
    _counter++;
    final error = AppError(
      id: 'err_$_counter',
      category: category,
      severity: severity,
      title: title,
      message: message,
      timestamp: DateTime.now(),
      code: code,
      technicalDetails: technicalDetails,
      actions: actions,
      dismissible: dismissible,
    );

    final updatedHistory = [error, ...state.history];
    if (updatedHistory.length > _maxHistory) {
      updatedHistory.removeRange(_maxHistory, updatedHistory.length);
    }

    state = state.copyWith(activeAlert: error, history: updatedHistory);
  }

  void dismissActive() {
    state = state.copyWith(clearActive: true);
  }

  void clearHistory() {
    state = const ErrorAlertState();
  }
}

final errorAlertCenterProvider =
    NotifierProvider<ErrorAlertCenter, ErrorAlertState>(ErrorAlertCenter.new);
