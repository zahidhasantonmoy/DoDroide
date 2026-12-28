import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

@immutable
class ProbeResult {
  const ProbeResult({
    required this.name,
    required this.statusLabel,
    required this.reachable,
    this.latencyMs,
    this.isRateLimited = false,
  });

  final String name;
  final String statusLabel;
  final bool reachable;
  final int? latencyMs;
  final bool isRateLimited;
}

/// One-tap **Network Probe** across router providers, GitHub, and PC session (Feature H).
class NetworkProbeService {
  NetworkProbeService({http.Client? client}) : _http = client ?? http.Client();

  final http.Client _http;

  Future<List<ProbeResult>> probeAll(
    List<({String name, String url})> targets,
  ) async {
    return Future.wait(targets.map((t) => _probeOne(t.name, t.url)));
  }

  Future<ProbeResult> _probeOne(String name, String url) async {
    final sw = Stopwatch()..start();
    try {
      final resp = await _http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 5));
      sw.stop();
      if (resp.statusCode == 429) {
        return ProbeResult(
          name: name,
          statusLabel: '429 quota',
          reachable: false,
          latencyMs: sw.elapsedMilliseconds,
          isRateLimited: true,
        );
      }
      final secs = (sw.elapsedMilliseconds / 1000).toStringAsFixed(1);
      final ok = resp.statusCode >= 200 && resp.statusCode < 500;
      return ProbeResult(
        name: name,
        statusLabel: ok ? 'reachable · ${secs}s' : 'HTTP ${resp.statusCode}',
        reachable: ok,
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      final msg = e.toString().toLowerCase().contains('host lookup')
          ? 'DNS fail'
          : 'offline';
      return ProbeResult(
        name: name,
        statusLabel: msg,
        reachable: false,
        latencyMs: sw.elapsedMilliseconds,
      );
    }
  }
}
