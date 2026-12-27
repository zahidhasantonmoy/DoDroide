import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../engine/pc_mode/pc_mode_models.dart';

/// Platform bridge to Android [PcModeService] for active WiFi IPv4 inspection,
/// persistent foreground notification, and Tap-to-stop / WiFi-change events.
class PcModeChannel {
  const PcModeChannel({
    MethodChannel? methodChannel,
  }) : _method = methodChannel ?? const MethodChannel('com.dodroide.app/background');

  final MethodChannel _method;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<WifiInterfaceInfo> inspectWifi() async {
    if (!_isAndroid) {
      return const WifiInterfaceInfo(
        hasWifi: true,
        ip: '127.0.0.1',
        ssid: 'Desktop/Test LAN',
      );
    }
    try {
      final raw = await _method.invokeMapMethod<String, dynamic>('getWifiInfo');
      if (raw == null) {
        return const WifiInterfaceInfo(
          hasWifi: false,
          error: 'Could not inspect WiFi interface.',
        );
      }
      return WifiInterfaceInfo(
        hasWifi: raw['hasWifi'] == true,
        ip: raw['ip'] as String?,
        ssid: (raw['ssid'] as String?) ?? '',
        error: raw['error'] as String?,
      );
    } catch (e) {
      return WifiInterfaceInfo(
        hasWifi: false,
        error: 'WiFi inspection error: $e',
      );
    }
  }

  Future<bool> startPcModeService({
    required String url,
    required String ip,
    required int port,
    String ssid = '',
    bool stopOnWifiChange = true,
  }) async {
    if (!_isAndroid) return true;
    try {
      final ok = await _method.invokeMethod<bool>('startPcModeService', {
        'url': url,
        'ip': ip,
        'port': port,
        'ssid': ssid,
        'stopOnWifiChange': stopOnWifiChange,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> stopPcModeService() async {
    if (!_isAndroid) return true;
    try {
      final ok = await _method.invokeMethod<bool>('stopPcModeService');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}
