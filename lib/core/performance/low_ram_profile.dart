import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Device memory & capability profile used to keep DoDroide lightweight on 3-4GB phones.
@immutable
class DeviceProfile {
  const DeviceProfile({
    required this.isLowRam,
    required this.totalRamMb,
    required this.sdkInt,
    required this.manufacturer,
  });

  factory DeviceProfile.fallback() => const DeviceProfile(
    isLowRam: false,
    totalRamMb: 6144,
    sdkInt: 33,
    manufacturer: 'unknown',
  );

  final bool isLowRam;
  final int totalRamMb;
  final int sdkInt;
  final String manufacturer;

  /// Recommended max concurrent open editor tabs.
  int get maxEditorTabs => isLowRam ? 5 : 15;

  /// Recommended max concurrent subagents.
  int get maxSubagents => isLowRam ? 1 : 3;

  /// Whether Browser Subagent should default to image-blocking Light Mode.
  bool get defaultBrowserLightMode => isLowRam;
}

class LowRamProfileController extends Notifier<DeviceProfile> {
  static const MethodChannel _systemChannel = MethodChannel(
    'com.dodroide.app/system',
  );
  static const EventChannel _trimChannel = EventChannel(
    'com.dodroide.app/memory_trim',
  );
  StreamSubscription<dynamic>? _trimSub;
  bool _disposed = false;

  @override
  DeviceProfile build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _trimSub?.cancel();
      _trimSub = null;
    });
    return DeviceProfile.fallback();
  }

  Future<void> initialize() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    try {
      final raw = await _systemChannel.invokeMapMethod<String, dynamic>(
        'getDeviceProfile',
      );
      if (_disposed) return;
      if (raw != null) {
        final profile = DeviceProfile(
          isLowRam: (raw['isLowRam'] as bool?) ?? false,
          totalRamMb: (raw['totalRamMb'] as int?) ?? 4096,
          sdkInt: (raw['sdkInt'] as int?) ?? 26,
          manufacturer: (raw['manufacturer'] as String?) ?? 'unknown',
        );
        state = profile;
        _applyCacheBudgets(profile.isLowRam);
      }
    } catch (_) {
      // Non-fatal on test runners or desktop hosts.
    }

    if (_disposed) return;
    _trimSub ??= _trimChannel.receiveBroadcastStream().listen((_) {
      if (_disposed) return;
      trimMemoryCaches();
    }, onError: (_) {});
  }

  void _applyCacheBudgets(bool isLowRam) {
    final cache = PaintingBinding.instance.imageCache;
    if (isLowRam) {
      cache.maximumSize = 50;
      cache.maximumSizeBytes = 16 * 1024 * 1024;
    } else {
      cache.maximumSize = 150;
      cache.maximumSizeBytes = 48 * 1024 * 1024;
    }
  }

  void trimMemoryCaches() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }
}

final deviceProfileProvider =
    NotifierProvider<LowRamProfileController, DeviceProfile>(
      LowRamProfileController.new,
    );
