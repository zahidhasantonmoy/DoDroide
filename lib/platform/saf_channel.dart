import 'package:flutter/services.dart';

class SafException implements Exception {
  const SafException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'SafException($code): $message';
}

class SafAttachmentPickResult {
  const SafAttachmentPickResult({
    required this.name,
    required this.mimeType,
    required this.bytes,
  });

  final String name;
  final String mimeType;
  final Uint8List bytes;
}

class SafPickResult {
  const SafPickResult({required this.uri, required this.displayName});

  final String uri;
  final String displayName;
}

class SafChannel {
  const SafChannel([
    this._channel = const MethodChannel('com.dodroide.app/saf'),
  ]);

  final MethodChannel _channel;

  Future<SafPickResult> pickDirectory({bool allowRoot = false}) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'pickDirectory',
        {'allowRoot': allowRoot},
      );
      if (raw == null || raw['uri'] == null) {
        throw const SafException('SAF_CANCELLED', 'No directory selected.');
      }
      return SafPickResult(
        uri: raw['uri'] as String,
        displayName: (raw['displayName'] as String?) ?? 'folder',
      );
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'SAF picker failed.');
    }
  }

  Future<bool> hasPersistedPermission(String uri) async {
    try {
      return await _channel.invokeMethod<bool>('hasPersistedPermission', {
            'uri': uri,
          }) ??
          false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> ensureDirectory(String treeUri, String relativePath) async {
    try {
      await _channel.invokeMethod<bool>('ensureDirectory', {
        'treeUri': treeUri,
        'relativePath': relativePath,
      });
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'Failed to create directory.');
    }
  }

  Future<List<Map<String, dynamic>>> listEntries(
    String treeUri,
    String relativePath,
  ) async {
    try {
      final raw = await _channel.invokeListMethod<dynamic>('listEntries', {
        'treeUri': treeUri,
        'relativePath': relativePath,
      });
      if (raw == null) return const [];
      return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'Failed to list directory.');
    }
  }

  Future<Uint8List> readFileBytes(String treeUri, String relativePath) async {
    try {
      final bytes = await _channel.invokeMethod<Uint8List>('readFileBytes', {
        'treeUri': treeUri,
        'relativePath': relativePath,
      });
      return bytes ?? Uint8List(0);
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'Failed to read file.');
    }
  }

  Future<void> writeFileBytes(
    String treeUri,
    String relativePath,
    Uint8List bytes,
  ) async {
    try {
      await _channel.invokeMethod<bool>('writeFileBytes', {
        'treeUri': treeUri,
        'relativePath': relativePath,
        'bytes': bytes,
      });
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'Failed to write file.');
    }
  }

  Future<bool> deletePath(String treeUri, String relativePath) async {
    try {
      return await _channel.invokeMethod<bool>('deletePath', {
            'treeUri': treeUri,
            'relativePath': relativePath,
          }) ??
          false;
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'Failed to delete path.');
    }
  }

  Future<void> movePath(String treeUri, String fromPath, String toPath) async {
    try {
      await _channel.invokeMethod<void>('movePath', {
        'treeUri': treeUri,
        'fromPath': fromPath,
        'toPath': toPath,
      });
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'Failed to move path.');
    }
  }

  Future<bool> exists(String treeUri, String relativePath) async {
    try {
      return await _channel.invokeMethod<bool>('exists', {
            'treeUri': treeUri,
            'relativePath': relativePath,
          }) ??
          false;
    } on PlatformException {
      return false;
    }
  }

  Future<String?> pickJsonFileText() async {
    try {
      return await _channel.invokeMethod<String>('pickJsonFile');
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'JSON file picker failed.');
    }
  }

  Future<SafAttachmentPickResult?> pickAttachmentFile() =>
      _pickAttachment('pickAttachmentFile');

  Future<SafAttachmentPickResult?> pickImageFromGallery() =>
      _pickAttachment('pickImageFromGallery');

  Future<SafAttachmentPickResult?> captureCameraPhoto() =>
      _pickAttachment('captureCameraPhoto');

  Future<SafAttachmentPickResult?> _pickAttachment(String method) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(method);
      if (raw == null || raw['bytes'] == null) return null;
      return SafAttachmentPickResult(
        name: (raw['name'] as String?) ?? 'attachment',
        mimeType: (raw['mimeType'] as String?) ?? 'application/octet-stream',
        bytes: raw['bytes'] as Uint8List,
      );
    } on PlatformException catch (e) {
      throw SafException(e.code, e.message ?? 'Attachment selection failed.');
    }
  }

  Future<int> getFreeSpaceBytes({String? path}) async {
    try {
      return await _channel.invokeMethod<int>('getFreeSpaceBytes', {
            'path': path,
          }) ??
          -1;
    } on PlatformException {
      return -1;
    }
  }
}
