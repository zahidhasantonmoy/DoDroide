/// Security exception raised when a relative path attempts to escape its root sandbox.
class PathTraversalException implements Exception {
  const PathTraversalException(this.rawPath, this.reason);

  final String rawPath;
  final String reason;

  @override
  String toString() => 'PathTraversalException("$rawPath"): $reason';
}

/// Validates and normalizes relative paths inside a storage or project root.
class PathSandbox {
  const PathSandbox._();

  static String normalizeRelative(String rawPath) {
    if (rawPath.contains('\u0000')) {
      throw PathTraversalException(rawPath, 'Null byte is not allowed.');
    }

    final unified = rawPath.replaceAll('\\', '/').trim();
    if (unified.isEmpty || unified == '.') {
      return '';
    }

    if (unified.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(unified)) {
      throw PathTraversalException(rawPath, 'Absolute paths are not allowed.');
    }

    final segments = <String>[];
    for (final part in unified.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        throw PathTraversalException(
          rawPath,
          'Parent traversal (..) is blocked.',
        );
      }
      segments.add(part);
    }
    return segments.join('/');
  }
}
