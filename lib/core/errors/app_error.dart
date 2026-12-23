import 'package:flutter/foundation.dart';

enum ErrorCategory {
  network,
  storage,
  config,
  engine,
  terminal,
  browser,
  git,
  background,
  security,
  unknown,
}

enum ErrorSeverity { info, warning, error, critical }

@immutable
class ErrorRecoveryAction {
  const ErrorRecoveryAction({
    required this.label,
    required this.onTap,
    this.isPrimary = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool isPrimary;
}

@immutable
class AppError {
  const AppError({
    required this.id,
    required this.category,
    required this.severity,
    required this.title,
    required this.message,
    required this.timestamp,
    this.code,
    this.technicalDetails,
    this.actions = const [],
    this.dismissible = true,
    this.isFatal = false,
  });

  final String id;
  final ErrorCategory category;
  final ErrorSeverity severity;
  final String title;
  final String message;
  final DateTime timestamp;
  final String? code;
  final String? technicalDetails;
  final List<ErrorRecoveryAction> actions;
  final bool dismissible;
  final bool isFatal;

  String toDiagnosticText() {
    final buf = StringBuffer()
      ..writeln(
        '[${timestamp.toIso8601String()}] ${severity.name.toUpperCase()} (${category.name})',
      )
      ..writeln('Title: $title')
      ..writeln('Message: $message');
    if (code != null) buf.writeln('Code: $code');
    if (technicalDetails != null) buf.writeln('Details:\n$technicalDetails');
    return buf.toString();
  }
}
