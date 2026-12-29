import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Platform bridge to Android `VoicePlugin` for offline TTS and SpeechRecognizer fallback.
class VoiceChannel {
  const VoiceChannel({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('com.dodroide.app/voice');

  final MethodChannel _channel;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> speak(String text) async {
    if (!_isAndroid || text.trim().isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('speak', {'text': text}) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopSpeaking() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('stopSpeaking');
    } catch (_) {}
  }

  Future<String> listenOffline() async {
    if (!_isAndroid) return '';
    try {
      return await _channel.invokeMethod<String>('listenOffline') ?? '';
    } catch (_) {
      return '';
    }
  }
}
