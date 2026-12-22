import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class BackgroundChannel {
  const BackgroundChannel([
    this._channel = const MethodChannel('com.dodroide.app/background'),
  ]);

  final MethodChannel _channel;

  bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> startService({
    required int port,
    required String token,
    required String title,
    required String body,
    int activeCount = 0,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('startService', {
        'port': port,
        'token': token,
        'title': title,
        'body': body,
        'activeCount': activeCount,
      });
    } catch (_) {}
  }

  Future<void> stopService() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('stopService');
    } catch (_) {}
  }

  Future<void> showApprovalNotification({
    required String approvalId,
    required String title,
    required String detail,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('showApprovalNotification', {
        'approvalId': approvalId,
        'title': title,
        'detail': detail,
      });
    } catch (_) {}
  }

  Future<void> showNotification({
    required String channel,
    required String title,
    required String body,
    bool highPriority = false,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('showNotification', {
        'channel': channel,
        'title': title,
        'body': body,
        'highPriority': highPriority,
      });
    } catch (_) {}
  }

  Future<void> armWatchdog() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('armWatchdog');
    } catch (_) {}
  }

  Future<void> scheduleBackgroundTask({
    required String taskId,
    required String title,
    required int delaySeconds,
    bool wifiOnly = false,
    bool chargingOnly = false,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('scheduleBackgroundTask', {
        'taskId': taskId,
        'title': title,
        'delaySeconds': delaySeconds,
        'wifiOnly': wifiOnly,
        'chargingOnly': chargingOnly,
      });
    } catch (_) {}
  }

  Future<void> cancelBackgroundTask(String taskId) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('cancelBackgroundTask', {
        'taskId': taskId,
      });
    } catch (_) {}
  }

  Future<bool> isIgnoringBatteryOptimizations() async {
    if (!_supported) return true;
    try {
      return await _channel.invokeMethod<bool>(
            'isIgnoringBatteryOptimizations',
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestIgnoreBatteryOptimizations() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('requestIgnoreBatteryOptimizations');
    } catch (_) {}
  }
}
