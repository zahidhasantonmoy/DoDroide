import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Device memory & capability tier (Feature J).
enum DeviceProfileTier { high, mid, low }

/// User-selectable Performance Mode (`Auto` follows device tier).
enum PerformanceMode { auto, full, saver }

enum FimPolicy { full, localOnly, off }

enum RagIndexingPolicy { continuous, batched, manual }

@immutable
class EffectivePerformanceLimits {
  const EffectivePerformanceLimits({
    required this.effectiveTier,
    required this.isSaverActive,
    required this.maxWorkers,
    required this.fimPolicy,
    required this.ragIndexing,
    required this.browserFps,
    required this.browserJpegQuality,
    required this.compactionThresholdPct,
    required this.downscaleImages,
  });

  final DeviceProfileTier effectiveTier;
  final bool isSaverActive;
  final int maxWorkers;
  final FimPolicy fimPolicy;
  final RagIndexingPolicy ragIndexing;
  final double browserFps;
  final int browserJpegQuality;
  final int compactionThresholdPct;
  final bool downscaleImages;
}

/// Device memory & capability profile used to keep DoDroide lightweight on 3-4GB phones.
@immutable
class DeviceProfile {
  const DeviceProfile({
    required this.isLowRam,
    required this.totalRamMb,
    required this.sdkInt,
    required this.manufacturer,
    this.mode = PerformanceMode.auto,
    this.debugTierOverride,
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
  final PerformanceMode mode;
  final DeviceProfileTier? debugTierOverride;

  DeviceProfileTier get hardwareTier {
    if (debugTierOverride != null) return debugTierOverride!;
    if (isLowRam || totalRamMb < 4096) return DeviceProfileTier.low;
    if (totalRamMb >= 8192) return DeviceProfileTier.high;
    return DeviceProfileTier.mid;
  }

  EffectivePerformanceLimits get limits {
    final targetTier = switch (mode) {
      PerformanceMode.full => DeviceProfileTier.high,
      PerformanceMode.saver => DeviceProfileTier.low,
      PerformanceMode.auto => hardwareTier,
    };
    return switch (targetTier) {
      DeviceProfileTier.high => const EffectivePerformanceLimits(
        effectiveTier: DeviceProfileTier.high,
        isSaverActive: false,
        maxWorkers: 4,
        fimPolicy: FimPolicy.full,
        ragIndexing: RagIndexingPolicy.continuous,
        browserFps: 1.0,
        browserJpegQuality: 60,
        compactionThresholdPct: 80,
        downscaleImages: false,
      ),
      DeviceProfileTier.mid => const EffectivePerformanceLimits(
        effectiveTier: DeviceProfileTier.mid,
        isSaverActive: false,
        maxWorkers: 2,
        fimPolicy: FimPolicy.localOnly,
        ragIndexing: RagIndexingPolicy.batched,
        browserFps: 1.0,
        browserJpegQuality: 60,
        compactionThresholdPct: 80,
        downscaleImages: false,
      ),
      DeviceProfileTier.low => const EffectivePerformanceLimits(
        effectiveTier: DeviceProfileTier.low,
        isSaverActive: true,
        maxWorkers: 1,
        fimPolicy: FimPolicy.off,
        ragIndexing: RagIndexingPolicy.batched,
        browserFps: 0.5,
        browserJpegQuality: 50,
        compactionThresholdPct: 70,
        downscaleImages: true,
      ),
    };
  }

  DeviceProfile copyWith({
    PerformanceMode? mode,
    DeviceProfileTier? debugTierOverride,
    bool clearOverride = false,
  }) => DeviceProfile(
    isLowRam: isLowRam,
    totalRamMb: totalRamMb,
    sdkInt: sdkInt,
    manufacturer: manufacturer,
    mode: mode ?? this.mode,
    debugTierOverride: clearOverride
        ? null
        : (debugTierOverride ?? this.debugTierOverride),
  );

  /// Recommended max concurrent open editor tabs.
  int get maxEditorTabs => limits.isSaverActive ? 5 : 15;

  /// Recommended max concurrent subagents.
  int get maxSubagents => limits.maxWorkers;

  /// Whether Browser Subagent should default to image-blocking Light Mode.
  bool get defaultBrowserLightMode => limits.isSaverActive;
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

  void setPerformanceMode(PerformanceMode mode) {
    state = state.copyWith(mode: mode);
    _applyCacheBudgets(state.limits.isSaverActive);
  }

  void setDebugTierOverride(DeviceProfileTier? tier) {
    state = tier == null
        ? state.copyWith(clearOverride: true)
        : state.copyWith(debugTierOverride: tier);
    _applyCacheBudgets(state.limits.isSaverActive);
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
