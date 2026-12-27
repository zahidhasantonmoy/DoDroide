import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Platform bridge to Android's foreground `GoalService` (§15).
class GoalChannel {
  const GoalChannel([
    this._channel = const MethodChannel('com.dodroide.app/background'),
  ]);

  final MethodChannel _channel;

  bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> startGoalService({
    required String goalId,
    required String title,
    required String body,
    bool activeWork = true,
    int port = 4096,
    String token = '',
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('startGoalService', {
        'goalId': goalId,
        'title': title,
        'body': body,
        'activeWork': activeWork,
        'port': port,
        'token': token,
      });
    } catch (_) {}
  }

  Future<void> stopGoalService() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('stopGoalService');
    } catch (_) {}
  }

  Future<bool> zipGoalLogs({
    required String sourceDir,
    required String destZip,
  }) async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('zipGoalLogs', {
            'sourceDir': sourceDir,
            'destZip': destZip,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
